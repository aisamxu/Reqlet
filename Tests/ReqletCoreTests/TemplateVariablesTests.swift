import Foundation
import Testing
@testable import ReqletCore

@Suite struct TemplateVariablesTests {
    @Test func findsReferencesInOrder() {
        let text = "https://{{host}}/users/{{ user.id }}?q={{q}}"
        let refs = TemplateVariables.references(in: text)
        #expect(refs.map(\.name) == ["host", "user.id", "q"])
        // 范围包含 {{ }}，可以直接整段替换。
        #expect(String(text[refs[0].range]) == "{{host}}")
        #expect(String(text[refs[1].range]) == "{{ user.id }}")
    }

    @Test func ignoresEmptyUnclosedAndNestedOpeners() {
        #expect(TemplateVariables.references(in: "{{}} {{ }} {{unclosed").isEmpty)
        // 名称里出现新的 `{{` 说明这不是一个合法变量，整段忽略。
        #expect(TemplateVariables.references(in: "{{a{{b}} c}}").isEmpty)
        #expect(TemplateVariables.references(in: "plain text").isEmpty)
    }

    @Test func completionOnlyWhileTypingInsideBraces() throws {
        let text = "https://{{ho"
        let context = try #require(TemplateVariables.completionContext(in: text, cursor: text.endIndex))
        #expect(context.query == "ho")
        #expect(String(text[context.replaceRange]) == "{{ho")

        let closed = "https://{{host}}/x"
        #expect(TemplateVariables.completionContext(in: closed, cursor: closed.endIndex) == nil)

        let multiline = "{{\nfoo"
        #expect(TemplateVariables.completionContext(in: multiline, cursor: multiline.endIndex) == nil)

        let nested = "{{a{{b"
        let nestedContext = try #require(TemplateVariables.completionContext(in: nested, cursor: nested.endIndex))
        #expect(nestedContext.query == "b")
    }

    @Test func completionQueryIsTrimmed() throws {
        let text = "{{  host  "
        let context = try #require(TemplateVariables.completionContext(in: text, cursor: text.endIndex))
        #expect(context.query == "host")
    }

    @Test func matchingNamesPrefersPrefixAndIgnoresCase() {
        let names = ["token", "TOKEN_SECRET", "host", "myToken"]
        #expect(TemplateVariables.matchingNames(names, query: "TO") == ["token", "TOKEN_SECRET", "myToken"])
        #expect(TemplateVariables.matchingNames(names, query: "").count == 4)
        #expect(TemplateVariables.matchingNames(names, query: "zzz").isEmpty)
        #expect(TemplateVariables.matchingNames(names, query: "", limit: 2) == ["host", "myToken"])
    }
}
