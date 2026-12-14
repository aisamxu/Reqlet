import AppKit
import ReqletCore
import Observation

/// URL 栏编辑的结果：普通输入、粘贴 cURL 成功或失败。
enum URLUpdateResult {
    case unchanged
    case edited
    case importedCurl
    case failed(Error)
}

@MainActor
@Observable
final class RequestTab: Identifiable {
    let id: UUID
    var spec: RequestSpec
    var response: HTTPResponse?
    var errorMessage: String?
    var isLoading = false
    /// 最近一次发送时未定义的 `{{变量}}` 名称，用于 URL 栏下方的提示。
    var unresolvedVariables: [String] = []

    /// The saved request this tab edits, if any; ⌘S updates it.
    var savedRequestID: UUID?
    /// Name and contents of that saved request, to show the name and detect unsaved changes.
    var savedName: String?
    var savedSpec: RequestSpec?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var requestToken = UUID()

    init(id: UUID = UUID(), spec: RequestSpec = RequestSpec()) {
        self.id = id
        self.spec = spec
    }

    /// Linked to a saved request and edited since it was saved or opened.
    var hasUnsavedChanges: Bool {
        guard savedRequestID != nil, let savedSpec else { return false }
        return !spec.hasSameContent(as: savedSpec)
    }

    /// 关闭标签页前是否需要确认：已保存的看是否有改动，未保存的只要不再空白就算有内容。
    var isDirty: Bool {
        if savedRequestID != nil { return hasUnsavedChanges }
        return !isPristine
    }

    func link(to request: SavedRequest) {
        savedRequestID = request.id
        savedName = request.name
        savedSpec = request.spec
    }

    func unlink() {
        savedRequestID = nil
        savedName = nil
        savedSpec = nil
    }

    var title: String {
        if let savedName { return savedName }
        let summary = spec.urlSummary
        if spec.url.trimmingCharacters(in: .whitespaces).isEmpty { return "New Request" }
        if summary.path.isEmpty || summary.path == "/" { return summary.host ?? spec.url }
        return summary.path
    }

    /// A fresh tab that can be reused instead of opening another one.
    var isPristine: Bool {
        spec == RequestSpec()
            && response == nil
            && errorMessage == nil
            && !isLoading
            && savedRequestID == nil
    }

    /// URL edits from the address field. A pasted cURL command replaces the whole request.
    /// Returns a parse error when the text looked like cURL but couldn't be parsed; the caller
    /// shows it, and the text is still used as a URL so the user can fix it in place.
    @discardableResult
    func updateURL(_ newValue: String) -> URLUpdateResult {
        // Text fields write their value back when they lose focus; that's not an edit.
        guard newValue != spec.url else { return .unchanged }
        // 编辑后上一次发送的未定义变量提示可能已经过期。
        unresolvedVariables = []
        let isPaste = newValue.count - spec.url.count > 1
        if isPaste, CurlParser.looksLikeCurl(newValue) {
            do {
                spec = try CurlParser.parse(newValue)
                return .importedCurl
            } catch {
                spec.setURL(newValue)
                return .failed(error)
            }
        }
        spec.setURL(newValue)
        return .edited
    }

    /// Sends `resolvedSpec` when the environment variables have been expanded; history and the
    /// saved tab keep the original `spec` so secret values never land on disk.
    /// `onFinish` gets the history entry and the cookies the response set.
    func send(
        resolvedSpec: RequestSpec? = nil,
        jar: CookieJar?,
        onFinish: @escaping (HistoryEntry, [StoredCookie]) -> Void
    ) {
        task?.cancel()
        let token = UUID()
        requestToken = token
        let original = spec
        let outgoing = resolvedSpec ?? original
        isLoading = true
        errorMessage = nil

        task = Task { [weak self] in
            let started = Date()
            do {
                let response = try await HTTPClient.send(outgoing, jar: jar)
                guard let self, self.requestToken == token else { return }
                self.response = response
                self.isLoading = false
                onFinish(
                    HistoryEntry(date: started, spec: original, statusCode: response.statusCode, durationMs: response.durationMs),
                    response.receivedCookies
                )
            } catch {
                guard let self, self.requestToken == token else { return }
                self.isLoading = false
                guard !Self.isCancellation(error) else { return }
                self.response = nil
                self.errorMessage = error.localizedDescription
                onFinish(HistoryEntry(date: started, spec: original, errorMessage: error.localizedDescription), [])
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        requestToken = UUID()
        isLoading = false
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        return (error as? URLError)?.code == .cancelled
    }
}

/// A pending "save to collection" sheet for a tab.
struct SaveRequestTarget: Identifiable {
    let tabID: UUID
    var id: UUID { tabID }
}

struct AppAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// 顶部 toast 的内容；id 用来判断延迟隐藏时是否已被新提示替换。
nonisolated struct ToastMessage: Identifiable, Equatable, Sendable {
    let id = UUID()
    let text: String
}

@MainActor
@Observable
final class AppStore {
    var tabs: [RequestTab]
    var selectedTabID: UUID?
    var history: [HistoryEntry]
    var library: CollectionLibrary
    /// Cookies remembered from responses (when "Remember cookies" is on in Settings).
    var cookieJar: CookieJar
    /// Environments and which one is active. Variables are expanded only when sending or
    /// copying as cURL; tabs, history and collections keep the `{{name}}` placeholders.
    var environments: EnvironmentStore
    var alert: AppAlert?
    var saveRequestTarget: SaveRequestTarget?
    /// 环境管理改为独立 sheet，不再占用请求标签页。
    var isManagingEnvironments = false
    /// Preselected in the save sheet: the collection used last.
    var lastCollectionID: UUID?
    /// Shared by the sidebar menu and the History menu bar item.
    var isConfirmingClearHistory = false
    /// 等待用户决定是否保存的标签页；非 nil 时显示关闭确认。
    var pendingCloseTabID: UUID?
    /// 关闭确认里选了 Save：保存 sheet 成功关闭目标标签页，取消则保留。
    var pendingCloseAfterSave = false
    /// 顶部短暂提示；新的提示会覆盖旧的。
    var toast: ToastMessage?

    private static let groupingKey = "historyGrouping"
    var historyGrouping: HistoryGrouping = HistoryGrouping(
        rawValue: UserDefaults.standard.string(forKey: AppStore.groupingKey) ?? ""
    ) ?? .date {
        didSet { UserDefaults.standard.set(historyGrouping.rawValue, forKey: Self.groupingKey) }
    }

    /// Internal (not private) so CollectionFiles.swift can save imports.
    @ObservationIgnored let persistence: Persistence
    /// 本会话是否已经提示过保存失败，避免每次编辑都弹窗。
    @ObservationIgnored private var hasReportedSaveFailure = false
    static let historyLimit = 500

    init(persistence: Persistence = Persistence()) {
        self.persistence = persistence
        environments = persistence.loadEnvironments()
        history = persistence.loadHistory()
        let library = persistence.loadCollections()
        self.library = library
        var jar = persistence.loadCookies()
        jar.removeExpired()
        cookieJar = jar
        let snapshot = persistence.loadTabs()
        tabs = snapshot?.tabs.map { saved in
            let tab = RequestTab(id: saved.id, spec: saved.spec)
            if let id = saved.savedRequestID, let request = library.request(id)?.request {
                // Keep the tab's own (possibly unsaved) edits; compare against the saved version.
                tab.savedRequestID = id
                tab.savedName = request.name
                tab.savedSpec = request.spec
            }
            return tab
        } ?? []
        if tabs.isEmpty { tabs = [RequestTab()] }
        selectedTabID = tabs.contains { $0.id == snapshot?.selectedID } ? snapshot?.selectedID : tabs.first?.id
    }

    var selectedTab: RequestTab? {
        tabs.first { $0.id == selectedTabID }
    }

    /// 现在所有标签页都是请求标签页；保留这个别名，调用点语义更清楚。
    var selectedRequestTab: RequestTab? { selectedTab }

    // MARK: Tabs

    func newTab(spec: RequestSpec = RequestSpec()) {
        let tab = RequestTab(spec: spec)
        tabs.append(tab)
        selectedTabID = tab.id
        saveTabs()
    }

    /// 打开环境管理 sheet；同一时间只有一个。
    func openEnvironmentManager() {
        isManagingEnvironments = true
    }

    /// Recently closed tabs, newest last, for Reopen Closed Tab (⇧⌘T). Kept for this session only.
    private(set) var closedTabs: [ClosedTab] = []
    static let closedTabsLimit = 25

    struct ClosedTab {
        let spec: RequestSpec
        let index: Int
        let savedRequestID: UUID?
    }

    func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let closing = tabs[index]
        closing.cancel()
        if !closing.isPristine {
            closedTabs.append(ClosedTab(spec: closing.spec, index: index, savedRequestID: closing.savedRequestID))
            if closedTabs.count > Self.closedTabsLimit { closedTabs.removeFirst() }
        }
        tabs.remove(at: index)
        if pendingCloseTabID == id {
            pendingCloseTabID = nil
            pendingCloseAfterSave = false
        }
        if tabs.isEmpty {
            newTab()
            return
        }
        if selectedTabID == id {
            selectedTabID = tabs[min(index, tabs.count - 1)].id
        }
        saveTabs()
    }

    /// 关闭入口统一走这里：有未保存内容时先弹确认，而不是直接丢弃。
    func requestCloseTab(_ id: UUID) {
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        guard tab.isDirty else {
            closeTab(id)
            return
        }
        pendingCloseTabID = id
        pendingCloseAfterSave = false
    }

    /// 关闭确认里选“Save”：已关联集合的直接更新并关闭，未保存的打开保存 sheet。
    func savePendingTabAndClose() {
        guard let id = pendingCloseTabID, let tab = tabs.first(where: { $0.id == id }) else {
            cancelPendingClose()
            return
        }
        if let requestID = tab.savedRequestID, library.request(requestID) != nil {
            library.updateRequest(requestID, spec: tab.spec)
            tab.savedSpec = tab.spec
            persist(persistence.saveCollections(library))
            closeTab(id)
        } else {
            // 保存成功后由 saveTab 负责关闭；取消保存则由 ContentView 的 onDismiss 清理。
            pendingCloseAfterSave = true
            tab.unlink()
            saveRequestTarget = SaveRequestTarget(tabID: id)
        }
    }

    func closePendingTabWithoutSaving() {
        guard let id = pendingCloseTabID else { return }
        pendingCloseTabID = nil
        pendingCloseAfterSave = false
        closeTab(id)
    }

    func cancelPendingClose() {
        pendingCloseAfterSave = false
        pendingCloseTabID = nil
    }

    /// Reopens the most recently closed tab where it was. Replaces the tab
    /// if it's the only one and still blank (e.g. after closing the last tab).
    func reopenClosedTab() {
        guard let closed = closedTabs.popLast() else { return }
        let tab = RequestTab(spec: closed.spec)
        if let id = closed.savedRequestID, let request = library.request(id)?.request {
            tab.link(to: request)
            tab.spec = closed.spec // keep edits that weren't saved before closing
        }
        if tabs.count == 1, tabs[0].isPristine {
            tabs = [tab]
        } else {
            tabs.insert(tab, at: min(closed.index, tabs.count))
        }
        selectedTabID = tab.id
        saveTabs()
    }

    func closeSelectedTab() {
        if let selectedTabID { requestCloseTab(selectedTabID) }
    }

    // MARK: Collections

    /// ⌘S: updates the linked saved request, or asks where to save a new one.
    func saveSelected() {
        guard let tab = selectedRequestTab else { return }
        if let id = tab.savedRequestID, library.request(id) != nil {
            library.updateRequest(id, spec: tab.spec)
            tab.savedSpec = tab.spec
            persist(persistence.saveCollections(library))
            finishPendingClose(afterSaving: tab.id)
        } else {
            tab.unlink()
            saveRequestTarget = SaveRequestTarget(tabID: tab.id)
        }
    }

    /// ⇧⌘S: always saves a new copy.
    func saveSelectedAs() {
        guard let tab = selectedRequestTab else { return }
        saveRequestTarget = SaveRequestTarget(tabID: tab.id)
    }

    /// Saves a tab as a new request, into an existing collection or a new one, and links the tab to it.
    func saveTab(_ tabID: UUID, name: String, collectionID: UUID?, newCollectionName: String) {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return }
        let target = collectionID.flatMap { library.collection($0)?.id } ?? library.addCollection(named: newCollectionName)
        guard let id = library.saveRequest(tab.spec, named: name, in: target),
              let request = library.request(id)?.request
        else { return }
        tab.link(to: request)
        lastCollectionID = target
        persist(persistence.saveCollections(library))
        saveTabs()
        finishPendingClose(afterSaving: tabID)
    }

    /// 保存 sheet 成功后，如果这个标签页正是等待关闭的那个，就完成关闭。
    private func finishPendingClose(afterSaving tabID: UUID) {
        guard pendingCloseAfterSave, pendingCloseTabID == tabID else { return }
        pendingCloseAfterSave = false
        pendingCloseTabID = nil
        closeTab(tabID)
    }

    /// Opens a saved request: switches to a tab that already has it, else reuses a blank tab or opens one.
    func openSaved(_ id: UUID, inNewTab: Bool = false) {
        guard let request = library.request(id)?.request else { return }
        if !inNewTab, let existing = tabs.first(where: { $0.savedRequestID == id }) {
            selectedTabID = existing.id
            scheduleTabsSave()
            return
        }
        let tab: RequestTab
        if !inNewTab, let current = selectedTab, current.isPristine {
            tab = current
            tab.spec = request.spec
        } else {
            tab = RequestTab(spec: request.spec)
            tabs.append(tab)
            selectedTabID = tab.id
        }
        tab.link(to: request)
        saveTabs()
    }

    @discardableResult
    func addCollection(named name: String) -> UUID {
        let id = library.addCollection(named: name)
        lastCollectionID = id
        persist(persistence.saveCollections(library))
        return id
    }

    /// 在集合中创建空白请求，并立即打开一个已关联的标签页。
    /// 新建条目会马上落盘，后续请求内容仍沿用 ⌘S 的显式保存规则。
    @discardableResult
    func createRequest(in collectionID: UUID, named name: String) -> RequestTab? {
        guard let requestID = library.saveRequest(RequestSpec(), named: name, in: collectionID),
              let request = library.request(requestID)?.request
        else { return nil }

        let tab = RequestTab(spec: request.spec)
        tab.link(to: request)
        tabs.append(tab)
        selectedTabID = tab.id
        lastCollectionID = collectionID
        persist(persistence.saveCollections(library))
        saveTabs()
        return tab
    }

    func renameCollection(_ id: UUID, to name: String) {
        library.renameCollection(id, to: name)
        persist(persistence.saveCollections(library))
    }

    /// Deletes a collection and its requests. Open tabs keep their contents but are no longer linked.
    func setCollectionColor(_ color: CollectionColor?, for id: UUID) {
        library.setColor(color, for: id)
        persist(persistence.saveCollections(library))
    }

    /// The collection a tab's saved request belongs to, if it's linked.
    func collection(for tab: RequestTab) -> RequestCollection? {
        tab.savedRequestID.flatMap { library.request($0)?.collection }
    }

    func deleteCollection(_ id: UUID) {
        let requestIDs = Set(library.collection(id)?.requests.map(\.id) ?? [])
        library.deleteCollection(id)
        for tab in tabs where tab.savedRequestID.map(requestIDs.contains) == true { tab.unlink() }
        if lastCollectionID == id { lastCollectionID = nil }
        persist(persistence.saveCollections(library))
        saveTabs()
    }

    func renameSavedRequest(_ id: UUID, to name: String) {
        library.renameRequest(id, to: name)
        let newName = library.request(id)?.request.name
        for tab in tabs where tab.savedRequestID == id { tab.savedName = newName }
        persist(persistence.saveCollections(library))
    }

    func duplicateSavedRequest(_ id: UUID) {
        library.duplicateRequest(id)
        persist(persistence.saveCollections(library))
    }

    func deleteSavedRequest(_ id: UUID) {
        library.deleteRequest(id)
        for tab in tabs where tab.savedRequestID == id { tab.unlink() }
        persist(persistence.saveCollections(library))
        saveTabs()
    }

    func selectTab(offset: Int) {
        guard let index = tabs.firstIndex(where: { $0.id == selectedTabID }), !tabs.isEmpty else { return }
        selectedTabID = tabs[(index + offset + tabs.count) % tabs.count].id
        scheduleTabsSave()
    }

    /// ⌘1…⌘9：按标签栏顺序直接切换。
    func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        selectedTabID = tabs[index].id
        scheduleTabsSave()
    }

    /// Opens a request, reusing the current tab if it's still blank.
    func open(_ spec: RequestSpec) {
        if let current = selectedTab, current.isPristine {
            current.spec = spec
            saveTabs()
        } else {
            newTab(spec: spec)
        }
    }

    // MARK: Requests

    func send(_ tab: RequestTab) {
        guard !tab.spec.url.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        // 发送用展开后的副本；历史与 tab 持久化保留含 {{变量}} 的原始 spec。
        let (resolved, missing) = tab.spec.resolvingVariables(activeVariables)
        tab.unresolvedVariables = missing
        let remember = rememberCookies
        tab.send(resolvedSpec: resolved, jar: remember ? cookieJar : nil) { [weak self] entry, cookies in
            self?.record(entry)
            if remember { self?.storeCookies(cookies) }
        }
        saveTabs()
    }

    // MARK: Cookies

    /// On unless turned off in Settings.
    var rememberCookies: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.rememberCookies) as? Bool ?? true
    }

    private func storeCookies(_ cookies: [StoredCookie]) {
        guard !cookies.isEmpty else { return }
        cookieJar.store(cookies)
        persist(persistence.saveCookies(cookieJar))
    }

    func setCookieValue(_ value: String, for id: StoredCookie.ID) {
        cookieJar.setValue(value, for: id)
        persist(persistence.saveCookies(cookieJar))
    }

    func deleteCookie(_ id: StoredCookie.ID) {
        cookieJar.remove(id)
        persist(persistence.saveCookies(cookieJar))
    }

    func clearCookies(domain: String) {
        cookieJar.removeAll(domain: domain)
        persist(persistence.saveCookies(cookieJar))
    }

    func clearAllCookies() {
        cookieJar.removeAll()
        persist(persistence.saveCookies(cookieJar))
    }

    func sendSelected() {
        if let selectedRequestTab { send(selectedRequestTab) }
    }

    func importCurl(_ text: String) {
        do {
            open(try CurlParser.parse(text))
            showToast("cURL imported")
        } catch {
            alert = AppAlert(title: "Couldn't import cURL", message: error.localizedDescription)
        }
    }

    /// 显示 2 秒后自动消失；如果期间出现了新 toast，旧任务不会把它关掉。
    func showToast(_ text: String) {
        let message = ToastMessage(text: text)
        toast = message
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.toast?.id == message.id else { return }
            self.toast = nil
        }
    }

    func importCurlFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            alert = AppAlert(title: "Clipboard is empty", message: "Copy a cURL command first, then try again.")
            return
        }
        importCurl(text)
    }

    func copyAsCurl(_ spec: RequestSpec) {
        // cURL 不认识 {{变量}}，复制时按当前激活环境展开；未定义变量保留原文。
        let (resolved, _) = spec.resolvingVariables(activeVariables)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(CurlExporter.command(for: resolved), forType: .string)
    }

    // MARK: Environments

    var activeVariables: [String: String] { environments.activeVariables }

    var activeEnvironmentName: String {
        environments.active?.name ?? "No Environment"
    }

    func selectEnvironment(_ id: UUID?) {
        guard environments.activeID != id else { return }
        environments.activeID = id
        // 环境变了，之前的未定义变量提示不再代表下一次发送。
        for tab in tabs { tab.unresolvedVariables = [] }
        scheduleEnvironmentsSave()
    }

    @discardableResult
    func addEnvironment() -> UUID {
        let environment = RequestEnvironment(name: "New Environment")
        environments.environments.append(environment)
        environments.activeID = environment.id
        scheduleEnvironmentsSave()
        return environment.id
    }

    func deleteEnvironment(_ id: UUID) {
        environments.environments.removeAll { $0.id == id }
        if environments.activeID == id { environments.activeID = nil }
        scheduleEnvironmentsSave()
    }

    func renameEnvironment(_ id: UUID, to name: String) {
        guard let index = environments.environments.firstIndex(where: { $0.id == id }) else { return }
        environments.environments[index].name = name
        scheduleEnvironmentsSave()
    }

    // MARK: History

    private func record(_ entry: HistoryEntry) {
        history.insert(entry, at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
        persist(persistence.saveHistory(history))
    }

    func deleteHistory(_ id: UUID) {
        history.removeAll { $0.id == id }
        persist(persistence.saveHistory(history))
    }

    func deleteHistory(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        history.removeAll { ids.contains($0.id) }
        persist(persistence.saveHistory(history))
    }

    func clearHistory() {
        history = []
        persist(persistence.saveHistory(history))
    }

    // MARK: Persistence

    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var pendingEnvironmentsSave: Task<Void, Never>?

    /// 环境编辑（变量表格逐字输入）同样做 1 秒防抖，避免每次按键都写盘。
    func scheduleEnvironmentsSave() {
        pendingEnvironmentsSave?.cancel()
        pendingEnvironmentsSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            self.persist(self.persistence.saveEnvironments(self.environments))
        }
    }

    /// Debounced save for edits, so typing doesn't write to disk on every keystroke
    /// but a crash or force-quit loses at most about a second of changes.
    func scheduleTabsSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.saveTabs()
        }
    }

    func saveTabs() {
        pendingSave?.cancel()
        pendingSave = nil
        persist(persistence.saveTabs(TabsSnapshot(
            tabs: tabs.map {
                TabsSnapshot.Tab(id: $0.id, spec: $0.spec, savedRequestID: $0.savedRequestID)
            },
            selectedID: selectedTabID
        )))
    }

    /// 统一处理保存结果：每个会话只在首次失败时提示一次（避免连续弹窗），之后仅写日志。
    /// Internal 供 CollectionFiles.swift 的导入保存复用。
    func persist(_ result: Result<Void, Error>) {
        guard case .failure(let error) = result, !hasReportedSaveFailure else { return }
        hasReportedSaveFailure = true
        alert = AppAlert(
            title: "Couldn't save changes",
            message: "\(error.localizedDescription) Changes stay in this window, but they won't survive quitting Reqlet."
        )
    }
}
