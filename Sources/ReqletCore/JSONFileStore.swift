import Foundation

/// 把 Codable 值以明文 JSON 写到 `<directory>/<name>.json`。
///
/// 这是全新产品的存储层：不探测、不迁移、不读取任何旧格式文件。
/// 写入使用原子替换并把权限设为 0600，避免同机其他用户读取。
public struct JSONFileStore: Sendable {
    public enum StoreError: Error, Equatable {
        /// 文件存在但无法解码；原文件已移到 `unreadable-<时间戳>` 后缀，避免下一次保存覆盖。
        case unreadable(movedTo: URL)
    }

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func fileURL(_ name: String) -> URL {
        directory.appending(path: "\(name).json")
    }

    public func load<T: Decodable>(_ type: T.Type, name: String) throws -> T? {
        let url = fileURL(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }

        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            // 损坏文件不能静默覆盖：移到旁边，让用户还有机会恢复。
            throw StoreError.unreadable(movedTo: Self.moveAside(url))
        }
    }

    public func save<T: Encodable>(_ value: T, name: String) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = fileURL(name)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func moveAside(_ url: URL) -> URL {
        let aside = url.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.moveItem(at: url, to: aside)
        return aside
    }
}
