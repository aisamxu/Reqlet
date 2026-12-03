import Foundation
import ReqletCore
import os

nonisolated struct TabsSnapshot: Codable {
    struct Tab: Codable {
        var id: UUID
        var kind: TabKind
        var spec: RequestSpec
        var savedRequestID: UUID?
    }

    var tabs: [Tab]
    var selectedID: UUID?
}

/// 把历史、标签页、集合、Cookie 和环境以明文 JSON 保存在
/// `~/Library/Application Support/Reqlet/Store/`。
///
/// 这是全新产品的存储位置：旧版本的 `.sealed` / `.json` 文件留在上层目录，
/// 不读取也不改名，避免任何兼容或误覆盖行为。
nonisolated struct Persistence {
    private let store: JSONFileStore
    private let logger = Logger(subsystem: "dev.reqlet.app", category: "persistence")

    /// `REQLET_DATA_DIR` 指向另一个根目录，例如演示或截图时不想碰真实数据。
    init(directory: URL? = nil) {
        let base: URL
        if let directory {
            base = directory
        } else if let override = ProcessInfo.processInfo.environment["REQLET_DATA_DIR"], !override.isEmpty {
            base = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            base = URL.applicationSupportDirectory.appending(path: "Reqlet", directoryHint: .isDirectory)
        }
        store = JSONFileStore(directory: base.appending(path: "Store", directoryHint: .isDirectory))
    }

    func loadHistory() -> [HistoryEntry] { load([HistoryEntry].self, "history") ?? [] }
    @discardableResult
    func saveHistory(_ history: [HistoryEntry]) -> Result<Void, Error> { save(history, "history") }

    func loadTabs() -> TabsSnapshot? { load(TabsSnapshot.self, "tabs") }
    @discardableResult
    func saveTabs(_ snapshot: TabsSnapshot) -> Result<Void, Error> { save(snapshot, "tabs") }

    func loadCollections() -> CollectionLibrary { load(CollectionLibrary.self, "collections") ?? CollectionLibrary() }
    @discardableResult
    func saveCollections(_ library: CollectionLibrary) -> Result<Void, Error> { save(library, "collections") }

    func loadCookies() -> CookieJar { load(CookieJar.self, "cookies") ?? CookieJar() }
    @discardableResult
    func saveCookies(_ jar: CookieJar) -> Result<Void, Error> { save(jar, "cookies") }

    func loadEnvironments() -> EnvironmentStore { load(EnvironmentStore.self, "environments") ?? EnvironmentStore() }
    @discardableResult
    func saveEnvironments(_ environments: EnvironmentStore) -> Result<Void, Error> { save(environments, "environments") }

    private func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        do {
            return try store.load(type, name: name)
        } catch {
            logger.error("Failed to load \(name): \(String(describing: error))")
            return nil
        }
    }

    /// 返回失败而不是静默吞掉：AppStore 会据此提示用户，避免以为改动已保存。
    private func save<T: Encodable>(_ value: T, _ name: String) -> Result<Void, Error> {
        do {
            try store.save(value, name: name)
            return .success(())
        } catch {
            logger.error("Failed to save \(name): \(String(describing: error))")
            return .failure(error)
        }
    }
}
