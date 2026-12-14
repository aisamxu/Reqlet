import ReqletCore
import SwiftUI

enum CollectionSortOrder: String, CaseIterable, Identifiable {
    case added, name

    var id: String { rawValue }
    var title: String {
        switch self {
        case .added: "Order Added"
        case .name: "Name (A–Z)"
        }
    }
}

/// 记录行点击时间。用引用类型存放，写入时不会触发 SwiftUI 视图更新。
private final class ClickTracker {
    var lastClick = Date.distantPast
}

/// 无按压视觉反馈的按钮样式：按下时保持 label 原样，
/// 避免整行图标和文字瞬间变淡再恢复。
private struct NoPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

/// Saved requests, grouped by collection.
struct CollectionsList: View {
    let store: AppStore
    let search: String
    let sortOrder: CollectionSortOrder
    /// 已展开的集合；默认为空，即启动时所有集合都是收起状态。
    @Binding var expanded: Set<UUID>
    @State private var renaming: RenameTarget?
    @State private var renameText = ""
    @State private var collectionForNewRequest: RequestCollection?
    @State private var collectionToDelete: RequestCollection?
    // hover 状态放在列表这一层：行插入/删除时行视图可能重建，
    // 若状态留在行内会被重置成 false，行背景短暂变透明就会闪一下。
    @State private var hoveredCollectionID: UUID?
    @State private var hoveredRequestID: UUID?
    /// 最近一次点击行的时间。点击会让 List 重排并补发一次 onHover(false)，
    /// 靠它短暂忽略这个假事件，避免 hover 背景“变浅再恢复”。
    /// 用引用类型存放：写时间戳不能触发 SwiftUI 更新，否则自身又会闪一帧。
    @State private var clickTracker = ClickTracker()

    private enum RenameTarget: Equatable {
        case collection(UUID)
        case request(UUID)
    }

    private var collections: [RequestCollection] {
        let filtered = store.library.filtered(by: search)
        switch sortOrder {
        case .added:
            return filtered
        case .name:
            // 只调整集合顺序，集合内的请求保持保存时的顺序。
            return filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }
    private var openRequestID: UUID? { store.selectedTab?.savedRequestID }

    private var isSearching: Bool {
        !search.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func isExpanded(_ id: UUID) -> Bool {
        // 搜索时强制展开，保证匹配到的请求始终可见。
        isSearching || expanded.contains(id)
    }

    private func toggleExpansion(_ id: UUID) {
        // 展开/收起时显式禁用动画事务：List 对行的插入/删除自带隐式过渡，
        // 动画期间整行会重绘一遍，看起来就是闪烁。
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if expanded.contains(id) {
                expanded.remove(id)
            } else {
                expanded.insert(id)
            }
        }
    }

    private func noteRowClick() {
        clickTracker.lastClick = Date()
    }

    /// 点击后 0.3 秒内忽略 onHover(false)：List 重排会补发一次假离开事件，
    /// 若照常清除 hover 状态，行背景就会先变浅再恢复。
    private func handleRowHover(
        _ hovering: Bool,
        collectionID: UUID? = nil,
        requestID: UUID? = nil
    ) {
        if hovering {
            if let collectionID { hoveredCollectionID = collectionID }
            if let requestID { hoveredRequestID = requestID }
            return
        }
        guard Date().timeIntervalSince(clickTracker.lastClick) > 0.3 else { return }
        if let collectionID, hoveredCollectionID == collectionID { hoveredCollectionID = nil }
        if let requestID, hoveredRequestID == requestID { hoveredRequestID = nil }
    }

    var body: some View {
        Group {
            if store.library.isEmpty {
                ContentUnavailableView {
                    Label("No Saved Requests", systemImage: "folder")
                } description: {
                    Text("Save a request with ⌘S to keep it here. Saved requests are never removed automatically.")
                } actions: {
                    // Stacked: side by side they're wider than the sidebar and the text gets clipped.
                    VStack(spacing: 8) {
                        Button("Save Current Request…") { store.saveSelectedAs() }
                            .disabled(store.selectedRequestTab?.spec.url.isEmpty ?? true)
                        Button("Import Collections…") { store.importCollections() }
                            .buttonStyle(.link)
                    }
                }
            } else if collections.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                // 不使用可折叠 Section：系统自带的展开控件和计数都被去掉，
                // 集合标题就是普通行，整行点击负责展开/收起。
                List {
                    ForEach(Array(collections.enumerated()), id: \.element.id) { index, collection in
                        CollectionHeaderRow(
                            collection: collection,
                            isExpanded: isExpanded(collection.id),
                            isFirst: index == 0,
                            isHovering: hoveredCollectionID == collection.id,
                            onHover: { hovering in
                                handleRowHover(hovering, collectionID: collection.id)
                            },
                            menuContent: { collectionMenu(collection) }
                        ) {
                            noteRowClick()
                            toggleExpansion(collection.id)
                        }
                        .contextMenu { collectionMenu(collection) }

                        if isExpanded(collection.id) {
                            if collection.requests.isEmpty {
                                Text("Empty. Save a request here with ⌘S.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                                    .padding(.leading, 26)
                                    .padding(.vertical, 2)
                            }
                            ForEach(collection.requests) { request in
                                requestRow(request)
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
            }
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                switch renaming {
                case .collection(let id): store.renameCollection(id, to: renameText)
                case .request(let id): store.renameSavedRequest(id, to: renameText)
                case nil: break
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog(
            "Delete “\(collectionToDelete?.name ?? "")”?",
            isPresented: Binding(get: { collectionToDelete != nil }, set: { if !$0 { collectionToDelete = nil } }),
            presenting: collectionToDelete
        ) { collection in
            Button("Delete Collection", role: .destructive) { store.deleteCollection(collection.id) }
        } message: { collection in
            Text("This deletes the collection and its \(collection.requests.count) saved requests. It can't be undone. Open tabs keep their contents.")
        }
        .sheet(item: $collectionForNewRequest, content: newRequestSheet)
    }

    private func newRequestSheet(for collection: RequestCollection) -> some View {
        NameInputSheet(
            title: "New Request",
            fieldLabel: "Name",
            prompt: "New Request",
            confirmTitle: "Create"
        ) { name in
            _expanded.wrappedValue.insert(collection.id)
            store.createRequest(in: collection.id, named: name)
        }
    }

    private func requestRow(_ request: SavedRequest) -> some View {
        SavedRequestRow(
            request: request,
            isOpen: request.id == openRequestID,
            isHovering: hoveredRequestID == request.id,
            onHover: { hovering in
                handleRowHover(hovering, requestID: request.id)
            },
            menuContent: { requestMenu(request) }
        ) {
            noteRowClick()
            store.openSaved(request.id)
        }
        .contextMenu { requestMenu(request) }
    }

    /// 右键菜单与悬停时右侧 “...” 菜单共用同一份内容。
    @ViewBuilder
    private func collectionMenu(_ collection: RequestCollection) -> some View {
        Button("New Request…") { collectionForNewRequest = collection }
        Divider()
        Button("Rename…") { startRename(.collection(collection.id), current: collection.name) }
        Button("Export…") { store.exportCollections([collection.id]) }
        Picker("Color", selection: Binding(
            get: { collection.color },
            set: { store.setCollectionColor($0, for: collection.id) }
        )) {
            Text("None").tag(CollectionColor?.none)
            Divider()
            ForEach(CollectionColor.allCases) { color in
                Label { Text(color.title) } icon: { Image(nsImage: color.swatch) }
                    .tag(Optional(color))
            }
        }
        Divider()
        Button("Delete Collection…", role: .destructive) {
            if collection.requests.isEmpty {
                store.deleteCollection(collection.id)
            } else {
                collectionToDelete = collection
            }
        }
    }

    @ViewBuilder
    private func requestMenu(_ request: SavedRequest) -> some View {
        Button("Open in New Tab") { store.openSaved(request.id, inNewTab: true) }
        Button("Rename…") { startRename(.request(request.id), current: request.name) }
        Button("Duplicate") { store.duplicateSavedRequest(request.id) }
        Button("Copy as cURL") { store.copyAsCurl(request.spec) }
        Divider()
        Button("Delete", role: .destructive) { store.deleteSavedRequest(request.id) }
    }

    private func startRename(_ target: RenameTarget, current: String) {
        renameText = current
        renaming = target
    }
}

/// 集合标题行：整行点击展开/收起，文件夹图标随状态切换，悬停时右侧出现 “...”。
private struct CollectionHeaderRow<MenuContent: View>: View {
    let collection: RequestCollection
    let isExpanded: Bool
    let isFirst: Bool
    let isHovering: Bool
    let onHover: (Bool) -> Void
    @ViewBuilder let menuContent: MenuContent
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            // 用 Button 保证点击走原生事件路径、响应及时；自定义样式去掉
            // 系统按压变淡，避免点击瞬间整行闪一下。
            Button(action: onToggle) {
                HStack(spacing: 6) {
                    CollectionMark(color: collection.color, isOpen: isExpanded)
                    Text(collection.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(NoPressButtonStyle())
            .help(collection.name)

            Menu {
                menuContent
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 20, height: 18)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            // 始终占位，只切换透明度，避免出现时挤压集合名称。
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
            .help("Collection options")
            .accessibilityLabel("Collection options")
        }
        .padding(.vertical, 2)
        .padding(.top, isFirst ? 0 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover(perform: onHover)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovering ? Color.primary.opacity(0.06) : Color.clear)
                .padding(.horizontal, 8)
                // 集合之间的 8pt 间距在行内顶部，背景如果把它包进去，
                // 内容就会显得偏下；让背景从间距之后开始，上下内边距一致。
                .padding(.top, isFirst ? 0 : 8)
        )
    }
}

/// 请求行：悬停变色并显示 “...”，点击打开请求，右键与 “...” 菜单一致。
private struct SavedRequestRow<MenuContent: View>: View {
    let request: SavedRequest
    let isOpen: Bool
    let isHovering: Bool
    let onHover: (Bool) -> Void
    @ViewBuilder let menuContent: MenuContent
    let onOpen: () -> Void

    private var backgroundFill: Color {
        if isOpen { return Color.accentColor.opacity(0.14) }
        return isHovering ? Color.primary.opacity(0.05) : Color.clear
    }

    var body: some View {
        HStack(spacing: 2) {
            Button(action: onOpen) {
                HStack(spacing: 8) {
                    MethodLabel(method: request.spec.method)
                        .frame(width: 50, alignment: .leading)
                    // 只显示名称：同样高度能多放一倍条目；完整 URL 放进 tooltip。
                    Text(request.name)
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(NoPressButtonStyle())
            .help("\(request.spec.method.rawValue) \(request.spec.url)\nClick to open · Right-click for more")

            Menu {
                menuContent
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 20, height: 18)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
            .help("Request options")
            .accessibilityLabel("Request options")
        }
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        .onHover(perform: onHover)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(backgroundFill)
                .padding(.horizontal, 8)
        )
    }
}
