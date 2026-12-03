import Foundation
import Testing
@testable import ReqletCore

@Suite struct VariableResolverTests {
    @Test func replacesNamesAndTrimsWhitespace() {
        let output = VariableResolver.resolve("https://{{ host }}/v1", variables: ["host": "api.example.com"])
        #expect(output.text == "https://api.example.com/v1")
        #expect(output.missing.isEmpty)
    }

    @Test func replacesEveryOccurrence() {
        let output = VariableResolver.resolve("{{a}}-{{a}}-{{b}}", variables: ["a": "1", "b": "2"])
        #expect(output.text == "1-1-2")
    }

    @Test func namesAreCaseSensitive() {
        let output = VariableResolver.resolve("{{Host}}/{{host}}", variables: ["host": "h"])
        #expect(output.text == "{{Host}}/h")
        #expect(output.missing == ["Host"])
    }

    @Test func keepsUndefinedVariablesAndReportsThemOnce() {
        let output = VariableResolver.resolve("{{a}} {{b}} {{a}}", variables: [:])
        #expect(output.text == "{{a}} {{b}} {{a}}")
        #expect(output.missing == ["a", "b"])
    }

    @Test func emptyValueReplacesWithEmptyString() {
        let output = VariableResolver.resolve("x{{empty}}y", variables: ["empty": ""])
        #expect(output.text == "xy")
        #expect(output.missing.isEmpty)
    }

    @Test func resolvesNestedVariables() {
        let output = VariableResolver.resolve("{{base}}/users", variables: ["host": "api.test", "base": "https://{{host}}"])
        #expect(output.text == "https://api.test/users")
    }

    @Test func stopsCyclesWithinTheDepthLimit() {
        let output = VariableResolver.resolve("{{a}}", variables: ["a": "{{b}}", "b": "{{a}}"], maxDepth: 4)
        #expect(output.text.contains("{{"))
        #expect(output.text.count < 20)
    }

    @Test func ignoresEmptyNames() {
        let output = VariableResolver.resolve("{{ }} {{}}", variables: ["": "x"])
        #expect(output.text == "{{ }} {{}}")
        #expect(output.missing.isEmpty)
    }

    @Test func leavesUnclosedPlaceholdersAlone() {
        #expect(VariableResolver.resolve("{{a", variables: ["a": "x"]).text == "{{a")
        #expect(VariableResolver.resolve("a }} b", variables: ["a": "x"]).text == "a }} b")
    }

    @Test func resolvesEveryRequestField() {
        let spec = RequestSpec(
            method: .post,
            url: "https://{{host}}/v1?raw={{token}}",
            params: [KeyValue("{{paramKey}}", "{{paramValue}}")],
            headers: [KeyValue("X-{{headerSuffix}}", "Bearer {{token}}")],
            bodyKind: .json,
            bodyText: #"{"password":"{{password}}"}"#,
            formFields: [KeyValue("{{formKey}}", "{{formValue}}")],
            cookies: [KeyValue("{{cookieKey}}", "{{cookieValue}}")]
        )
        let variables = [
            "host": "api.test", "token": "t1", "paramKey": "q", "paramValue": "v",
            "headerSuffix": "Debug", "password": "pw", "formKey": "f", "formValue": "1",
            "cookieKey": "sid", "cookieValue": "abc",
        ]
        let (resolved, missing) = spec.resolvingVariables(variables)
        #expect(missing.isEmpty)
        #expect(resolved.url == "https://api.test/v1?raw=t1")
        #expect(resolved.params.map(\.key) == ["q"])
        #expect(resolved.params.map(\.value) == ["v"])
        #expect(resolved.headers.map(\.key) == ["X-Debug"])
        #expect(resolved.headers.first?.value == "Bearer t1")
        #expect(resolved.bodyText == #"{"password":"pw"}"#)
        #expect(resolved.formFields.map(\.key) == ["f"])
        #expect(resolved.formFields.map(\.value) == ["1"])
        #expect(resolved.cookies.map(\.key) == ["sid"])
        #expect(resolved.cookies.map(\.value) == ["abc"])
        #expect(resolved.method == .post)
        #expect(resolved != spec)
    }

    @Test func reportsMissingVariablesOnceAcrossFields() {
        let spec = RequestSpec(url: "{{host}}", headers: [KeyValue("X", "{{host}}")])
        let (resolved, missing) = spec.resolvingVariables([:])
        #expect(missing == ["host"])
        #expect(resolved.url == "{{host}}")
    }

    @Test func secretVariablesStillResolve() {
        let environment = RequestEnvironment(name: "Dev", variables: [
            EnvironmentVariable("token", "s3cret", isSecret: true)
        ])
        let store = EnvironmentStore(environments: [environment], activeID: environment.id)
        let (resolved, _) = RequestSpec(url: "https://api.test", headers: [KeyValue("Authorization", "Bearer {{token}}")])
            .resolvingVariables(store.activeVariables)
        #expect(resolved.headers.first?.value == "Bearer s3cret")
    }
}

@Suite struct EnvironmentStoreTests {
    @Test func activeVariablesSkipsDisabledAndEmptyNamesAndLaterWins() {
        let environment = RequestEnvironment(name: "Dev", variables: [
            EnvironmentVariable("host", "dev.test"),
            EnvironmentVariable("token", "a", isSecret: true),
            EnvironmentVariable("token", "b"),
            EnvironmentVariable("off", "x", isEnabled: false),
            EnvironmentVariable(" ", "blank"),
            EnvironmentVariable("apiKey", "k", isSecret: true),
        ])
        let store = EnvironmentStore(environments: [environment], activeID: environment.id)
        #expect(store.activeVariables == ["host": "dev.test", "token": "b", "apiKey": "k"])
        #expect(store.active?.name == "Dev")
    }

    @Test func trimsVariableNames() {
        let environment = RequestEnvironment(name: "Dev", variables: [EnvironmentVariable(" host ", "dev.test")])
        let store = EnvironmentStore(environments: [environment], activeID: environment.id)
        #expect(store.activeVariables == ["host": "dev.test"])
    }

    @Test func noActiveEnvironmentHasNoVariables() {
        let environment = RequestEnvironment(name: "Dev", variables: [EnvironmentVariable("host", "dev.test")])
        let store = EnvironmentStore(environments: [environment], activeID: nil)
        #expect(store.activeVariables.isEmpty)
        #expect(store.active == nil)
    }

    @Test func roundTripsThroughJSON() throws {
        let store = EnvironmentStore(
            environments: [RequestEnvironment(name: "Dev", variables: [
                EnvironmentVariable("token", "s", isSecret: true, isEnabled: false),
            ])],
            activeID: UUID()
        )
        let decoded = try JSONDecoder().decode(EnvironmentStore.self, from: JSONEncoder().encode(store))
        #expect(decoded == store)
    }

    @Test func decodesVariablesWithoutOptionalFlags() throws {
        let json = #"{"environments":[{"id":"00000000-0000-0000-0000-000000000001","name":"Dev","variables":[{"id":"00000000-0000-0000-0000-000000000002","name":"host","value":"dev.test"}]}],"activeID":null}"#
        let decoded = try JSONDecoder().decode(EnvironmentStore.self, from: Data(json.utf8))
        #expect(decoded.environments.first?.variables.first?.isEnabled == true)
        #expect(decoded.environments.first?.variables.first?.isSecret == false)
    }
}
