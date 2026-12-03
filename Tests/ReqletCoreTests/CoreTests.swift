import Foundation
import Testing
@testable import ReqletCore

@Suite struct URLQueryTests {
    @Test func editingParamsRebuildsURL() {
        var spec = RequestSpec()
        spec.setURL("https://example.com/path?a=1#frag")
        var params = spec.params
        params.append(KeyValue("q", "a&b c"))
        spec.setParams(params)
        #expect(spec.url == "https://example.com/path?a=1&q=a%26b%20c#frag")
    }

    @Test func disabledParamsSurviveURLEdits() {
        var spec = RequestSpec()
        spec.setURL("https://example.com?a=1&b=2")
        var params = spec.params
        params[1].isEnabled = false
        spec.setParams(params)
        #expect(spec.url == "https://example.com?a=1")

        spec.setURL("https://example.com?a=5")
        #expect(spec.params.map(\.key) == ["a", "b"])
        #expect(spec.params.map(\.isEnabled) == [true, false])
    }

    @Test func emptyRowsDoNotChangeURL() {
        var spec = RequestSpec()
        spec.setURL("https://example.com")
        spec.setParams([KeyValue()])
        #expect(spec.url == "https://example.com")
        #expect(spec.params.count == 1)
    }
}

@Suite struct JSONFormatterTests {
    @Test func preservesKeyOrderAndStrings() throws {
        let pretty = try #require(JSONFormatter.prettyPrinted(#"{"z":1,"a":{"s":"{not, a: brace}"},"e":[],"o":{}}"#))
        #expect(pretty == """
        {
          "z": 1,
          "a": {
            "s": "{not, a: brace}"
          },
          "e": [],
          "o": {}
        }
        """)
    }

    @Test func escapedQuotesInStrings() throws {
        let pretty = try #require(JSONFormatter.prettyPrinted(#"["a\"b",2]"#))
        #expect(pretty == "[\n  \"a\\\"b\",\n  2\n]")
    }

    @Test func invalidReturnsNil() {
        #expect(JSONFormatter.prettyPrinted("{nope}") == nil)
    }

    @Test func unescapesUnicodeInsideStringsOnly() {
        let input = #"{"msg":"\u4e2d\u6587","emoji":"\ud83d\ude00","literal":"\\u4e2d","kept":"a\nb","hex":"\u4E2D"}"#
        let output = JSONFormatter.unescapingUnicode(in: input)
        #expect(output == #"{"msg":"中文","emoji":"😀","literal":"\\u4e2d","kept":"a\nb","hex":"中"}"#)
        // 孤立代理项无法解码，保持原文。
        #expect(JSONFormatter.unescapingUnicode(in: #""\ud83d""#) == #""\ud83d""#)
        // 字符串外的转义不处理。
        #expect(JSONFormatter.unescapingUnicode(in: #"\u4e2d"#) == #"\u4e2d"#)
        // 没有 `\u` 时原样返回。
        #expect(JSONFormatter.unescapingUnicode(in: #"{"a":"b"}"#) == #"{"a":"b"}"#)
    }

    @Test func prettyPrintedCanDecodeUnicode() throws {
        let text = #"{"name":"\u4e2d\u6587"}"#
        let escaped = try #require(JSONFormatter.prettyPrinted(text))
        #expect(escaped.contains(#"\u4e2d"#))
        let decoded = try #require(JSONFormatter.prettyPrinted(text, unescapeUnicode: true))
        #expect(decoded.contains("中文"))
        #expect(!decoded.contains(#"\u4e2d"#))
    }

    @Test func treeSearchUsesDecodedText() throws {
        let tree = try #require(JSONTree(#"{"name":"\u4e2d\u6587","other":1}"#))
        #expect(tree.matches(for: "中文") == [tree.root.children[0].id])
    }

    @Test func highlighterDistinguishesKeysFromValues() {
        let tokens = JSONHighlighter.tokens(in: #"{"k": "v", "n": -1.5e3, "b": true}"#)
        let kinds = tokens.filter { $0.kind != .punctuation }.map(\.kind)
        #expect(kinds == [.key, .string, .key, .number, .key, .literal])
    }
}

@Suite struct HTTPClientTests {
    @Test func buildsRequestWithDefaults() throws {
        var spec = RequestSpec(method: .post, headers: [KeyValue("X-A", "1"), KeyValue("X-Off", "1", isEnabled: false)])
        spec.setURL("localhost:3000/api")
        spec.bodyKind = .form
        spec.formFields = [KeyValue("name", "Jo Doe"), KeyValue("x", "y", isEnabled: false)]

        let request = try HTTPClient.makeURLRequest(from: spec)
        #expect(request.url?.absoluteString == "http://localhost:3000/api")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "X-A") == "1")
        #expect(request.value(forHTTPHeaderField: "X-Off") == nil)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(request.httpBody.map { String(decoding: $0, as: UTF8.self) } == "name=Jo%20Doe")
    }

    @Test func explicitContentTypeWins() throws {
        let spec = RequestSpec(
            method: .post,
            url: "https://example.com",
            headers: [KeyValue("content-type", "application/vnd.api+json")],
            bodyKind: .json,
            bodyText: "{}"
        )
        let request = try HTTPClient.makeURLRequest(from: spec)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/vnd.api+json")
    }

    @Test func rejectsEmptyAndInvalidURLs() {
        #expect(throws: RequestBuildError.emptyURL) { try HTTPClient.makeURLRequest(from: RequestSpec(url: "  ")) }
        #expect(throws: RequestBuildError.invalidURL("http://")) { try HTTPClient.makeURLRequest(from: RequestSpec(url: "http://")) }
    }
}

@Suite struct BodyEncodingTests {
    private func temporaryFile(_ contents: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReqletBody-\(UUID().uuidString)")
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func multipartEncodesTextAndFileFields() throws {
        let file = try temporaryFile("PNG")
        defer { try? FileManager.default.removeItem(at: file) }

        var spec = RequestSpec(method: .post, url: "https://example.com/upload")
        spec.bodyKind = .multipart
        spec.multipartFields = [
            MultipartField(name: "name", value: "Ada"),
            MultipartField(name: "avatar", value: file.path, isFile: true),
            MultipartField(isEnabled: false, name: "skip", value: "x"),
        ]

        let maybePrepared = try spec.preparedBody(boundary: "B")
        let prepared = try #require(maybePrepared)
        let text = String(decoding: prepared.data, as: UTF8.self)
        #expect(prepared.contentType == "multipart/form-data; boundary=B")
        #expect(text.contains("Content-Disposition: form-data; name=\"name\""))
        #expect(text.contains("Content-Disposition: form-data; name=\"avatar\"; filename=\"\(file.lastPathComponent)\""))
        #expect(text.contains("PNG"))
        #expect(!text.contains("skip"))
        #expect(text.hasSuffix("--B--\r\n"))
    }

    @Test func missingFileThrows() {
        var spec = RequestSpec(method: .post)
        spec.bodyKind = .file
        spec.bodyFilePath = "/definitely/missing-\(UUID().uuidString)"
        #expect(throws: BodyBuildError.self) {
            _ = try spec.preparedBody(boundary: "B")
        }
    }

    @Test func httpClientAddsMatchingMultipartBoundary() throws {
        var spec = RequestSpec(
            method: .post,
            url: "https://example.com/upload",
            headers: [KeyValue("Content-Type", "multipart/form-data")],
            bodyKind: .multipart,
            multipartFields: [MultipartField(name: "a", value: "1")]
        )
        var request = try HTTPClient.makeURLRequest(from: spec)
        let contentType = try #require(request.value(forHTTPHeaderField: "Content-Type"))
        #expect(contentType.hasPrefix("multipart/form-data; boundary="))
        let boundary = String(contentType.dropFirst("multipart/form-data; boundary=".count))
        let body = try #require(request.httpBody)
        #expect(String(decoding: body, as: UTF8.self).hasSuffix("--\(boundary)--\r\n"))

        // 显式 boundary 时沿用，不另外生成。
        spec.headers = [KeyValue("Content-Type", "multipart/form-data; boundary=Fixed")]
        request = try HTTPClient.makeURLRequest(from: spec)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "multipart/form-data; boundary=Fixed")
        let fixedBody = try #require(request.httpBody)
        #expect(String(decoding: fixedBody, as: UTF8.self).hasPrefix("--Fixed\r\n"))
    }
}
