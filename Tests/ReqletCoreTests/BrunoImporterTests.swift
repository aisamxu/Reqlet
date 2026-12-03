import Foundation
import Testing
@testable import ReqletCore

@Suite struct BrunoImporterTests {
    private func makeCollectionDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BrunoImporterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func write(_ text: String, to directory: URL, path: String) throws {
        let file = directory.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    @Test func importsRequestsHeadersAuthAndEnvironments() throws {
        let directory = try makeCollectionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        try write(#"{"version":"1","name":"Shop API","type":"collection"}"#, to: directory, path: "bruno.json")
        try write("""
        headers {
          X-Client: reqlet
        }

        auth:bearer {
          token: {{token}}
        }
        """, to: directory, path: "collection.bru")

        try write("""
        meta {
          name: Team
        }
        """, to: directory, path: "Users/folder.bru")

        try write("""
        meta {
          name: Get user
          type: http
          seq: 1
        }

        get {
          url: {{baseUrl}}/users/:id
          body: none
          auth: inherit
        }

        params:path {
          id: 42
        }

        params:query {
          expand: orders
          ~fields: id
        }

        headers {
          Accept: application/json
          ~X-Debug: 1
        }
        """, to: directory, path: "Users/Get user.bru")

        try write("""
        meta {
          name: Upload
          type: http
        }

        post {
          url: {{baseUrl}}/upload
          body: multipart-form
          auth: none
        }

        body:multipart-form {
          name: Ada
          avatar: @file(/tmp/a.png) @contentType(image/png)
        }
        """, to: directory, path: "Upload.bru")

        try write("""
        vars {
          baseUrl: https://shop.test
          apiKey: abc123
        }

        vars:secret [
          token,
          apiKey
        ]
        """, to: directory, path: "environments/Dev.bru")

        let result = try BrunoImporter.importCollection(at: directory)
        #expect(result.collection.name == "Shop API")
        #expect(result.collection.requests.map(\.name) == ["Team / Get user", "Upload"])

        let get = try #require(result.collection.requests.first).spec
        #expect(get.method == .get)
        #expect(get.url == "{{baseUrl}}/users/42?expand=orders")
        #expect(get.params.map(\.key) == ["expand", "fields"])
        #expect(get.params.last?.isEnabled == false)
        // 继承的 collection.bru 头在前，请求自己覆盖/追加。
        #expect(get.headers.map(\.key) == ["X-Client", "Accept", "X-Debug", "Authorization"])
        #expect(get.headers[0].value == "reqlet")
        #expect(get.headers[2].isEnabled == false)
        #expect(get.headers[3].value == "Bearer {{token}}")

        let upload = result.collection.requests[1].spec
        #expect(upload.method == .post)
        #expect(upload.bodyKind == .multipart)
        #expect(upload.multipartFields.map(\.name) == ["name", "avatar"])
        #expect(upload.multipartFields[0].value == "Ada")
        #expect(!upload.multipartFields[0].isFile)
        #expect(upload.multipartFields[1].isFile)
        #expect(upload.multipartFields[1].value == "/tmp/a.png")

        let environment = try #require(result.environments.first)
        #expect(environment.name == "Dev")
        #expect(environment.variables.map(\.name) == ["baseUrl", "apiKey", "token"])
        #expect(environment.variables[0].value == "https://shop.test")
        #expect(environment.variables[1].isSecret)
        #expect(environment.variables[1].value == "abc123")
        #expect(environment.variables[2].isSecret)
        #expect(environment.variables[2].value.isEmpty)
        #expect(result.notes.contains { $0.contains("secret") })
    }

    @Test func parsesJSONBodyWithBracesInsideStrings() throws {
        let directory = try makeCollectionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        try write(#"{"name":"Braces","version":"1"}"#, to: directory, path: "bruno.json")
        try write("""
        meta {
          name: Create user
        }

        post {
          url: https://example.com/users
          body: json
          auth: none
        }

        body:json {
          {
            "user": {"name": "Ada"},
            "note": "a}b"
          }
        }
        """, to: directory, path: "Create user.bru")

        let result = try BrunoImporter.importCollection(at: directory)
        let spec = try #require(result.collection.requests.first).spec
        #expect(spec.bodyKind == .json)
        #expect(spec.bodyText.hasPrefix("{"))
        #expect(spec.bodyText.contains(#""user": {"name": "Ada"}"#))
        #expect(spec.bodyText.contains(#""note": "a}b""#))
    }

    @Test func importsFormAndAPIKeyQuery() throws {
        let directory = try makeCollectionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        try write(#"{"name":"Forms","version":"1"}"#, to: directory, path: "bruno.json")
        try write("""
        meta {
          name: Login
        }

        post {
          url: https://example.com/login
          body: form-urlencoded
          auth: apikey
        }

        body:form-urlencoded {
          user: ada
          ~remember: true
        }

        auth:apikey {
          key: api_key
          value: k1
          placement: query
        }
        """, to: directory, path: "Login.bru")

        let result = try BrunoImporter.importCollection(at: directory)
        let spec = try #require(result.collection.requests.first).spec
        #expect(spec.bodyKind == .form)
        #expect(spec.formFields.map(\.key) == ["user", "remember"])
        #expect(spec.formFields.last?.isEnabled == false)
        #expect(spec.url == "https://example.com/login?api_key=k1")
    }

    @Test func skipsScriptsWithANote() throws {
        let directory = try makeCollectionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        try write(#"{"name":"Scripted","version":"1"}"#, to: directory, path: "bruno.json")
        try write("""
        meta {
          name: Ping
        }

        get {
          url: https://example.com/ping
          body: none
          auth: none
        }

        script:pre-request {
          console.log("hi")
        }

        tests {
          expect(res.status).to.equal(200)
        }
        """, to: directory, path: "Ping.bru")

        let result = try BrunoImporter.importCollection(at: directory)
        #expect(result.collection.requests.count == 1)
        #expect(result.notes.contains { $0.contains("scripts, tests") })
    }

    @Test func errorsForMissingManifestAndEmptyCollection() throws {
        let directory = try makeCollectionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(throws: BrunoImporter.ImportError.self) {
            try BrunoImporter.importCollection(at: directory)
        }

        try write(#"{"name":"Empty","version":"1"}"#, to: directory, path: "bruno.json")
        #expect(throws: BrunoImporter.ImportError.empty) {
            try BrunoImporter.importCollection(at: directory)
        }
    }

    @Test func importsASingleBruFile() throws {
        let directory = try makeCollectionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        try write("""
        meta {
          name: Health check
        }

        get {
          url: https://example.com/health
          body: none
          auth: none
        }
        """, to: directory, path: "Health.bru")

        let result = try BrunoImporter.importRequest(at: directory.appendingPathComponent("Health.bru"))
        #expect(result.collection.name == "Health")
        #expect(result.collection.requests.count == 1)
        #expect(result.collection.requests[0].spec.method == .get)
        #expect(result.collection.requests[0].spec.url == "https://example.com/health")
        #expect(result.environments.isEmpty)
    }
}
