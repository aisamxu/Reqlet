import Foundation
import Testing
@testable import ReqletCore

@Suite struct JSONFileStoreTests {
    private struct Sample: Codable, Equatable {
        var secret: String
        var date: Date
    }

    private let sample = Sample(secret: "Cookie: session=abc123", date: Date(timeIntervalSince1970: 1_800_000_000))

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "reqlet-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func roundTripsAsPlaintextWithOwnerOnlyPermissions() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = JSONFileStore(directory: dir)

        try store.save(sample, name: "history")
        #expect(try store.load(Sample.self, name: "history") == sample)

        let raw = try Data(contentsOf: store.fileURL("history"))
        #expect(raw.range(of: Data("session=abc123".utf8)) != nil)
        let permissions = try FileManager.default.attributesOfItem(atPath: store.fileURL("history").path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
    }

    @Test func createsMissingDirectory() throws {
        let base = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let store = JSONFileStore(directory: base.appending(path: "Nested/Store"))

        try store.save(sample, name: "tabs")
        #expect(try store.load(Sample.self, name: "tabs") == sample)
    }

    @Test func corruptFileIsMovedAsideInsteadOfOverwritten() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = JSONFileStore(directory: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: store.fileURL("history"))

        #expect(throws: (any Error).self) { try store.load(Sample.self, name: "history") }
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(files.contains { $0.hasPrefix("history.json.unreadable-") })
        #expect(!files.contains("history.json"))
    }

    @Test func onlyReadsItsOwnDirectory() throws {
        let base = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        // 模拟旧版文件：放在上层目录，新的 Store 子目录必须完全忽略它。
        try Data("legacy".utf8).write(to: base.appending(path: "history.json"))
        let store = JSONFileStore(directory: base.appending(path: "Store"))

        #expect(try store.load(Sample.self, name: "history") == nil)
        try store.save(sample, name: "history")
        #expect(try String(contentsOf: base.appending(path: "history.json"), encoding: .utf8) == "legacy")
    }
}
