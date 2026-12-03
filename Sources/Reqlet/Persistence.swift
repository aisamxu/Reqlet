import ReqletCore
import CryptoKit
import Foundation
import os
import Security

nonisolated struct TabsSnapshot: Codable {
    struct Tab: Codable {
        var id: UUID
        var spec: RequestSpec
        /// The saved request this tab is linked to (missing in files from older versions).
        var savedRequestID: UUID?
    }

    var tabs: [Tab]
    var selectedID: UUID?
}

/// Stores history and open tabs encrypted (AES-256-GCM) in ~/Library/Application Support/Reqlet.
/// The key lives in the login Keychain. Nothing is ever written in plaintext.
nonisolated struct Persistence {
    private let store: SealedFileStore
    private let logger = Logger(subsystem: "dev.reqlet.app", category: "persistence")
    /// Why tabs and history can't be saved this session, if they can't.
    let unavailableReason: String?

    /// `REQLET_DATA_DIR` points the app at another folder, e.g. for demos and screenshots,
    /// without touching your real tabs and history.
    init(directory: URL? = nil) {
        let resolved: URL
        if let directory {
            resolved = directory
        } else if let override = ProcessInfo.processInfo.environment["REQLET_DATA_DIR"], !override.isEmpty {
            resolved = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            resolved = URL.applicationSupportDirectory.appending(path: "Reqlet", directoryHint: .isDirectory)
        }

        // 先检查已有加密文件：密钥丢失时不能把它当成首次启动而新建密钥。
        let hasExistingData = SealedFileStore.hasAnySealedFile(in: resolved)
        do {
            store = SealedFileStore(directory: resolved, key: try StorageKey.loadOrCreate(hasExistingData: hasExistingData))
            unavailableReason = nil
        } catch {
            store = SealedFileStore(directory: resolved, key: nil)
            unavailableReason = error.localizedDescription
            logger.error("No storage key: \(error.localizedDescription)")
        }
    }

    /// Plaintext files from older versions that should be re-saved encrypted.
    var hasLegacyPlaintext: Bool {
        ["history", "tabs", "collections", "cookies", "environments"].contains { store.hasLegacyPlaintext($0) }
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
        guard store.canSave else {
            return .failure(StoreUnavailableError(reason: unavailableReason))
        }
        do {
            try store.save(value, name: name)
            return .success(())
        } catch {
            logger.error("Failed to save \(name): \(String(describing: error))")
            return .failure(error)
        }
    }
}

private struct StoreUnavailableError: LocalizedError {
    let reason: String?
    var errorDescription: String? {
        reason ?? "Reqlet has no encryption key, so changes can't be saved."
    }
}

/// The 256-bit storage key, kept as a generic password in the login Keychain.
/// It isn't synced via iCloud, but it travels with the login keychain in account
/// backups and migrations, like any other saved password.
nonisolated enum StorageKey {
    private static let service = "dev.reqlet.app.storage"
    private static let account = "storage-encryption-key"

    struct KeychainError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? {
            if status == errSecItemNotFound {
                return "Reqlet couldn't find its encryption key in the Keychain, but encrypted data already exists. The saved data can't be read without that key. Nothing will be overwritten: restore the Keychain item, or move the Reqlet data folder aside to start fresh."
            }
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
            return "Reqlet couldn't access its encryption key in the Keychain (\(message))."
        }
    }

    /// `hasExistingData` 为 true 表示数据目录里已经有加密文件：此时 Keychain 里
    /// 找不到 key 只能判定为密钥丢失，绝不新建，否则旧数据会被新密钥覆盖而永久无法解密。
    static func loadOrCreate(hasExistingData: Bool) throws -> SymmetricKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        // Only create a key when there definitely isn't one. Any other failure (denied,
        // locked keychain) must not replace the existing key, or saved data becomes unreadable.
        guard status == errSecItemNotFound else {
            throw KeychainError(status: status == errSecSuccess ? errSecDecode : status)
        }
        guard !hasExistingData else { throw KeychainError(status: errSecItemNotFound) }

        let key = SymmetricKey(size: .bits256)
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "Reqlet storage key",
            kSecValueData as String: key.withUnsafeBytes { Data($0) },
        ]
        let addStatus = SecItemAdd(attributes as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        return key
    }
}
