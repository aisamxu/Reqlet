import Foundation
import Testing
@testable import ReqletCore

@Suite struct ResponseFormatTests {
    @Test(arguments: [
        ("application/json; charset=utf-8", "{}", ResponseFormat.json),
        ("application/problem+json", "{}", .json),
        ("text/html; charset=utf-8", "<p>hi</p>", .html),
        ("application/xml", "<a/>", .xml),
        ("application/atom+xml", "<feed/>", .xml),
        ("text/plain", "hello", .text),
    ])
    func detectsFromContentType(contentType: String, body: String, expected: ResponseFormat) {
        #expect(ResponseFormat.detect(contentType: contentType, text: body) == expected)
    }

    @Test func sniffsWhenContentTypeIsMissingOrGeneric() {
        #expect(ResponseFormat.detect(contentType: nil, text: " [1,2]") == .json)
        #expect(ResponseFormat.detect(contentType: "text/plain", text: #"{"a":1}"#) == .json)
        #expect(ResponseFormat.detect(contentType: nil, text: "<!DOCTYPE html><html></html>") == .html)
        #expect(ResponseFormat.detect(contentType: nil, text: "<?xml version=\"1.0\"?><a/>") == .xml)
        #expect(ResponseFormat.detect(contentType: nil, text: "{not json") == .text)
        #expect(ResponseFormat.detect(contentType: "image/png", text: nil) == .binary)
    }

    @Test func prettyPrintsXML() throws {
        let pretty = try #require(ResponseFormat.xml.prettyPrinted(
            #"<?xml version="1.0"?><root><!-- c --><item id="1">a &amp; b</item><item id="2"/></root>"#
        ))
        #expect(pretty == """
        <?xml version="1.0"?>
        <root>
          <!-- c -->
          <item id="1">a &amp; b</item>
          <item id="2"/>
        </root>
        """)
    }

    @Test func prettyPrintsHTMLWithoutRewritingContent() throws {
        let html = #"<!DOCTYPE html><html><head><meta charset=utf-8><script>if (a < b && c) { x("</p>") }</script></head>"#
            + #"<body><div class="a>b"><p>Hi&nbsp;there</p><br><pre>  keep\n  this</pre></div></body></html>"#
        let pretty = try #require(ResponseFormat.html.prettyPrinted(html))
        #expect(pretty == """
        <!DOCTYPE html>
        <html>
          <head>
            <meta charset=utf-8>
            <script>if (a < b && c) { x("</p>") }</script>
          </head>
          <body>
            <div class="a>b">
              <p>Hi&nbsp;there</p>
              <br>
              <pre>  keep\\n  this</pre>
            </div>
          </body>
        </html>
        """)
    }

    @Test func jsonPrettyDecodesUnicodeEscapes() throws {
        let input = "{\"message\":\"\\u4e2d\\u6587\",\"emoji\":\"\\ud83d\\ude00\"}"
        let pretty = try #require(ResponseFormat.json.prettyPrinted(input))
        #expect(pretty.contains("中文"))
        #expect(pretty.contains("😀"))
        #expect(!pretty.contains("\\u4e2d"))
    }

    @Test func invalidBodiesHaveNoPrettyView() {
        #expect(ResponseFormat.xml.prettyPrinted("<a><b></a>") == nil)
        #expect(ResponseFormat.json.prettyPrinted("{oops") == nil)
        #expect(ResponseFormat.text.prettyPrinted("hello") == nil)
    }

    @Test func responseUsesDetectedFormat() {
        let response = HTTPResponse(
            statusCode: 200,
            headers: [KeyValue("Content-Type", "application/xml")],
            body: Data("<a><b>1</b></a>".utf8),
            duration: .milliseconds(5),
            finalURL: nil
        )
        #expect(response.format == .xml)
        #expect(response.prettyText?.contains("\n") == true)
    }
}

@Suite struct MarkupHighlighterTests {
    private func kinds(_ text: String) -> [SyntaxKind] {
        MarkupHighlighter.tokens(in: text).map(\.kind)
    }

    @Test func tagsAttributesAndValues() {
        #expect(kinds(#"<a href="x">hi</a>"#) == [.tag, .attribute, .string, .tag, .tag, .tag])
    }

    @Test func selfClosingAndComments() {
        #expect(kinds(#"<!-- note --><br/>"#) == [.comment, .tag, .tag])
    }

    @Test func textWithAngleBracketsInAttributeValue() {
        let tokens = MarkupHighlighter.tokens(in: #"<x a="1>2">"#)
        #expect(tokens.map(\.kind) == [.tag, .attribute, .string, .tag])
        #expect(tokens[2].range == NSRange(location: 5, length: 5))
    }

    @Test(arguments: [
        ("https://api.example.com/users/42", ResponseFormat.json, "42.json"),
        ("https://api.example.com/users.json?page=2", .json, "users.json"),
        ("https://api.example.com/", .json, "response.json"),
        ("https://api.example.com", .xml, "response.xml"),
        ("https://example.com/index.html", .html, "index.html"),
        ("https://example.com/a:b", .text, "a-b.txt"),
    ])
    func suggestsFileName(url: String, format: ResponseFormat, expected: String) {
        #expect(format.suggestedFileName(for: URL(string: url)) == expected)
    }

    @Test func suggestsFallbackFileNameWithoutURL() {
        #expect(ResponseFormat.json.suggestedFileName(for: nil) == "response.json")
    }
}

@Suite struct MarkupFormatterSafetyTests {
    @Test func doesNotResolveExternalEntities() throws {
        let xxe = """
        <?xml version="1.0"?>
        <!DOCTYPE foo [<!ENTITY xxe SYSTEM "file:///etc/hosts">]>
        <foo>&xxe;</foo>
        """
        let pretty = try #require(ResponseFormat.xml.prettyPrinted(xxe))
        #expect(!pretty.contains("localhost"))
        #expect(!pretty.contains("127.0.0.1"))
        #expect(pretty.contains("&xxe;"))
    }

    @Test func doesNotExpandEntityBombs() throws {
        var dtd = "<!ENTITY lol \"lol\">\n"
        for level in 1...6 {
            let previous = level == 1 ? "lol" : "lol\(level - 1)"
            dtd += "<!ENTITY lol\(level) \"\(String(repeating: "&\(previous);", count: 10))\">\n"
        }
        let bomb = "<?xml version=\"1.0\"?><!DOCTYPE lolz [\(dtd)]><lolz>&lol6;</lolz>"
        let pretty = try #require(ResponseFormat.xml.prettyPrinted(bomb))
        // 展开后约 300 万字符；不展开时应保持在原始输入的量级。
        #expect(pretty.count < 10_000)
        #expect(pretty.contains("&lol6;"))
    }

    @Test func formatsXMLWithDoctypeWithoutParsingEntities() throws {
        let xml = #"<?xml version="1.0"?><!DOCTYPE note SYSTEM "note.dtd"><note><to>A</to></note>"#
        let pretty = try #require(ResponseFormat.xml.prettyPrinted(xml))
        #expect(pretty.contains(#"<!DOCTYPE note SYSTEM "note.dtd">"#))
        #expect(pretty.contains("<to>A</to>"))
    }

    @Test func capsIndentForDeepNesting() throws {
        let xml = String(repeating: "<a>", count: 200) + String(repeating: "</a>", count: 200)
        let pretty = try #require(ResponseFormat.xml.prettyPrinted(xml))
        // 显式标注 [Substring]，避免 Swift 6.2 下 Sequence/Collection 两个 split 重载的歧义。
        let lines: [Substring] = pretty.split(separator: "\n")
        let maxIndent = lines.map { $0.prefix { $0 == " " }.count }.max() ?? 0
        #expect(maxIndent == 64 * 2)
    }

    @Test func returnsOriginalWhenOutputCapIsHit() {
        let markup = "<a><b>1</b></a>"
        #expect(MarkupFormatter.prettyPrinted(markup, isHTML: false, maxOutputBytes: 5) == markup)
    }
}
