import Foundation
import Testing
@testable import ReqletCore

@Suite struct CurlParserTests {
    @Test func simpleGet() throws {
        let spec = try CurlParser.parse("curl https://api.example.com/users?page=2&q=hello%20world")
        #expect(spec.method == .get)
        #expect(spec.url == "https://api.example.com/users?page=2&q=hello%20world")
        #expect(spec.params.map(\.key) == ["page", "q"])
        #expect(spec.params.map(\.value) == ["2", "hello world"])
        #expect(spec.bodyKind == .none)
    }

    @Test func multilinePostWithJSONBody() throws {
        let command = """
        curl -X POST 'https://api.example.com/items' \\
          -H 'Content-Type: application/json' \\
          -H "Authorization: Bearer abc123" \\
          --data-raw '{"name":"Widget","tags":["a","b"],"price":9.5}'
        """
        let spec = try CurlParser.parse(command)
        #expect(spec.method == .post)
        #expect(spec.url == "https://api.example.com/items")
        #expect(spec.headers.map(\.key) == ["Content-Type", "Authorization"])
        #expect(spec.headers[1].value == "Bearer abc123")
        #expect(spec.bodyKind == .json)
        // Key order is preserved when pretty-printing.
        let nameIndex = try #require(spec.bodyText.range(of: "\"name\""))
        let priceIndex = try #require(spec.bodyText.range(of: "\"price\""))
        #expect(nameIndex.lowerBound < priceIndex.lowerBound)
        #expect(spec.bodyText.contains("\n"))
    }

    @Test func dataImpliesPostAndFormBody() throws {
        let spec = try CurlParser.parse("curl https://example.com/login -d 'user=jo&pass=s%26cret'")
        #expect(spec.method == .post)
        #expect(spec.bodyKind == .form)
        #expect(spec.formFields.map(\.key) == ["user", "pass"])
        #expect(spec.formFields[1].value == "s&cret")
    }

    @Test func attachedShortOptionValue() throws {
        let spec = try CurlParser.parse("curl -XPUT -HAccept:text/plain example.com")
        #expect(spec.method == .put)
        #expect(spec.headers.first?.key == "Accept")
        #expect(spec.headers.first?.value == "text/plain")
        #expect(spec.url == "example.com")
    }

    @Test func basicAuthBecomesHeader() throws {
        let spec = try CurlParser.parse("curl -u admin:secret https://example.com")
        #expect(spec.headers.first?.key == "Authorization")
        #expect(spec.headers.first?.value == "Basic " + Data("admin:secret".utf8).base64EncodedString())
    }

    @Test func chromeStyleAnsiCQuoting() throws {
        let command = #"""
        curl 'https://example.com/api' \
          -H 'accept: */*' \
          --data-raw $'{"msg":"it\'s\\nfine","e":"é"}' \
          --compressed
        """#
        let spec = try CurlParser.parse(command)
        #expect(spec.method == .post)
        #expect(spec.bodyKind == .json)
        #expect(spec.bodyText.contains(#""it's\nfine""#))
        #expect(spec.bodyText.contains("é"))
    }

    @Test func getFlagMovesDataToQuery() throws {
        let spec = try CurlParser.parse("curl -G https://example.com/search -d q=swift --data-urlencode 'tag=a b'")
        #expect(spec.method == .get)
        #expect(spec.bodyKind == .none)
        #expect(spec.url == "https://example.com/search?q=swift&tag=a%20b")
        #expect(spec.params.map(\.value) == ["swift", "a b"])
    }

    @Test func doubleQuotedEscapes() throws {
        let spec = try CurlParser.parse(#"curl "https://example.com" -H "X-Quote: say \"hi\"""#)
        #expect(spec.headers.first?.value == #"say "hi""#)
    }

    @Test func jsonFlagSetsHeaders() throws {
        let spec = try CurlParser.parse(#"curl --json '{"a":1}' https://example.com"#)
        #expect(spec.method == .post)
        #expect(spec.bodyKind == .json)
        #expect(spec.headers.contains { $0.key == "Content-Type" && $0.value == "application/json" })
        #expect(spec.headers.contains { $0.key == "Accept" })
    }

    @Test func headFlag() throws {
        let spec = try CurlParser.parse("curl -I https://example.com")
        #expect(spec.method == .head)
    }

    @Test func ignoredOptionValuesAreNotTakenAsURL() throws {
        let spec = try CurlParser.parse("curl -o out.json -sSL --max-time 10 https://example.com/data")
        #expect(spec.url == "https://example.com/data")
    }

    @Test func rustupStyleProtoValueIsNotTakenAsURL() throws {
        // rustup 安装命令里的 --proto '=https' 是选项值，不能被当成请求 URL。
        let spec = try CurlParser.parse("curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh")
        #expect(spec.url == "https://sh.rustup.rs")
    }

    @Test func ignoresHeaderDumpAndProtocolOptions() throws {
        let spec = try CurlParser.parse(
            "curl -D headers.txt -Dheaders2.txt --dump-header out.txt --proto-redir '=https' --proto-default https --aws-sigv4 'aws:amz:us-east-1:s3' https://example.com"
        )
        #expect(spec.url == "https://example.com")
    }

    @Test func readsDataFromFileAndStripsNewlinesForDashD() throws {
        let spec = try CurlParser.parse(
            "curl -d @payload.txt https://example.com",
            fileReader: { _ in Data("a=1&\nb=2\r\n".utf8) }
        )
        #expect(spec.method == .post)
        #expect(spec.bodyKind == .form)
        #expect(spec.formFields.map(\.key) == ["a", "b"])
        #expect(spec.formFields.map(\.value) == ["1", "2"])
    }

    @Test func dataBinaryKeepsFileContentAsIs() throws {
        let spec = try CurlParser.parse(
            "curl --data-binary @payload.txt -H 'Content-Type: text/plain' https://example.com",
            fileReader: { _ in Data("line1\nline2".utf8) }
        )
        #expect(spec.bodyKind == .text)
        #expect(spec.bodyText == "line1\nline2")
    }

    @Test func dataRawDoesNotReadFiles() throws {
        let spec = try CurlParser.parse(
            "curl --data-raw @not-a-file -H 'Content-Type: text/plain' https://example.com",
            fileReader: { _ in Data("wrong".utf8) }
        )
        #expect(spec.bodyKind == .text)
        #expect(spec.bodyText == "@not-a-file")
    }

    @Test func jsonFlagReadsFiles() throws {
        let spec = try CurlParser.parse(
            "curl --json @payload.json https://example.com",
            fileReader: { _ in Data(#"{"name":"Ada"}"#.utf8) }
        )
        #expect(spec.bodyKind == .json)
        #expect(spec.bodyText.contains("Ada"))
    }

    @Test func dataFileErrors() {
        #expect(throws: CurlParseError.stdinDataUnsupported) {
            try CurlParser.parse("curl -d @- https://example.com")
        }
        #expect(throws: CurlParseError.dataFileUnreadable("missing.txt")) {
            try CurlParser.parse("curl -d @missing.txt https://example.com")
        }
        #expect(throws: CurlParseError.dataFileTooLarge("big.txt")) {
            try CurlParser.parse(
                "curl -d @big.txt https://example.com",
                fileReader: { _ in Data(count: CurlParser.maxDataFileBytes + 1) }
            )
        }
        #expect(throws: CurlParseError.dataFileNotUTF8("bin.dat")) {
            try CurlParser.parse(
                "curl --data-binary @bin.dat https://example.com",
                fileReader: { _ in Data([0xFF, 0xFE]) }
            )
        }
    }

    @Test func leadingPromptAndCustomMethod() throws {
        let spec = try CurlParser.parse("$ curl -X purge https://cdn.example.com/x")
        #expect(spec.method.rawValue == "PURGE")
    }

    @Test func plainTextBody() throws {
        let spec = try CurlParser.parse("curl -H 'Content-Type: text/plain' -d 'hello there' https://example.com")
        #expect(spec.bodyKind == .text)
        #expect(spec.bodyText == "hello there")
    }

    @Test func errors() {
        #expect(throws: CurlParseError.notACurlCommand) { try CurlParser.parse("wget https://example.com") }
        #expect(throws: CurlParseError.missingURL) { try CurlParser.parse("curl -H 'A: b'") }
        #expect(throws: CurlParseError.unterminatedQuote) { try CurlParser.parse("curl 'https://example.com") }
        #expect(throws: CurlParseError.missingValue("-H")) { try CurlParser.parse("curl https://example.com -H") }
    }

    @Test func looksLikeCurl() {
        #expect(CurlParser.looksLikeCurl("  curl https://x.com"))
        #expect(CurlParser.looksLikeCurl("$ curl https://x.com"))
        #expect(!CurlParser.looksLikeCurl("https://x.com/curl"))
    }
}

@Suite struct CurlExporterTests {
    @Test func roundTrip() throws {
        var spec = RequestSpec(method: .patch, headers: [KeyValue("X-Token", "it's"), KeyValue("Off", "x", isEnabled: false)])
        spec.setURL("https://example.com/items/1?verbose=true")
        spec.bodyKind = .json
        spec.bodyText = #"{"name": "O'Brien"}"#

        let command = CurlExporter.command(for: spec)
        #expect(!command.contains("Off: x"))

        let parsed = try CurlParser.parse(command)
        #expect(parsed.method == .patch)
        #expect(parsed.url == spec.url)
        #expect(parsed.headers.map(\.key) == ["X-Token", "Content-Type"])
        #expect(parsed.headers[0].value == "it's")
        #expect(parsed.bodyKind == .json)
        #expect(parsed.bodyText.contains("O'Brien"))
    }

    @Test func getWithoutBodyHasNoMethodFlag() {
        let command = CurlExporter.command(for: RequestSpec(url: "https://example.com"))
        #expect(command == "curl 'https://example.com'")
    }

    @Test func headUsesIFlagWithoutBody() {
        var spec = RequestSpec(method: .head, url: "https://example.com")
        spec.bodyKind = .json
        spec.bodyText = #"{"ignored":true}"#
        let command = CurlExporter.command(for: spec)
        #expect(command.hasPrefix("curl -I 'https://example.com'"))
        #expect(!command.contains("-X HEAD"))
        #expect(!command.contains("--data"))
    }
}
