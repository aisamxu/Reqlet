import ReqletCore
import SwiftUI

private enum RequestSection: String, CaseIterable, Identifiable {
    case params, headers, cookies, body
    var id: String { rawValue }
}

struct RequestWorkspace: View {
    @Bindable var tab: RequestTab
    let store: AppStore
    @State private var section: RequestSection
    @AppStorage("workspaceLayout") private var layout = WorkspaceLayout.vertical

    init(tab: RequestTab, store: AppStore) {
        self.tab = tab
        self.store = store
        _section = State(initialValue: tab.spec.bodyKind == .none ? .params : .body)
    }

    private var paramsBinding: Binding<[KeyValue]> {
        Binding(get: { tab.spec.params }, set: { tab.spec.setParams($0) })
    }

    /// Built-in headers plus the ones you've used in history and collections.
    private var headerSuggestions: HeaderSuggestions {
        HeaderSuggestions(
            learnedFrom: store.history.map(\.spec)
                + store.library.collections.flatMap { $0.requests.map(\.spec) }
        )
    }

    var body: some View {
        Group {
            switch layout {
            case .vertical:
                VSplitView {
                    editorPane
                        .frame(minHeight: 200, idealHeight: 300)
                    ResponsePanel(tab: tab)
                        .frame(minHeight: 200)
                }
            case .horizontal:
                HSplitView {
                    editorPane
                        .frame(minWidth: 380, idealWidth: 520)
                    ResponsePanel(tab: tab)
                        .frame(minWidth: 380)
                }
            }
        }
        // Persisting is a side effect of editing, so it can't be a computed value.
        .onChange(of: tab.spec) { store.scheduleTabsSave() }
    }

    private var editorPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            URLBar(tab: tab, store: store)
            if !tab.unresolvedVariables.isEmpty {
                // 不阻塞发送：变量原样保留，请求可能仍然有效（例如服务端自己处理占位符）。
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                    Text("Undefined environment variable\(tab.unresolvedVariables.count == 1 ? "" : "s"): \(tab.unresolvedVariables.map { "{{\($0)}}" }.joined(separator: ", "))")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .padding(.horizontal, 4)
                .help("Define these names in the active environment, or they are sent as written.")
            }
            TabSwitcher(
                selection: $section,
                items: RequestSection.allCases.map { TabSwitcher.Item(value: $0, title: label(for: $0)) }
            )
            .accessibilityLabel("Request section")

            Group {
                switch section {
                case .params:
                    KeyValueEditor(title: "Query Params", items: paramsBinding)
                case .headers:
                    KeyValueEditor(
                        title: "Headers",
                        items: $tab.spec.headers,
                        note: "Content-Type is added automatically for bodies",
                        masksSecrets: true,
                        suggestions: headerSuggestions
                    )
                case .cookies:
                    CookiesEditor(tab: tab, store: store)
                case .body:
                    BodyEditor(spec: $tab.spec)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.content)
    }

    private func label(for item: RequestSection) -> String {
        switch item {
        case .params:
            let count = tab.spec.params.filter { $0.isEnabled && !$0.key.isEmpty }.count
            return count > 0 ? "Params (\(count))" : "Params"
        case .headers:
            let count = tab.spec.enabledHeaders.count
            return count > 0 ? "Headers (\(count))" : "Headers"
        case .cookies:
            let count = CookiesEditor.sentCount(spec: tab.spec, store: store)
            return count > 0 ? "Cookies (\(count))" : "Cookies"
        case .body:
            return tab.spec.bodyKind == .none ? "Body" : "Body · \(tab.spec.bodyKind.title)"
        }
    }
}

private struct URLBar: View {
    @Bindable var tab: RequestTab
    let store: AppStore
    @FocusState private var isURLFocused: Bool
    @State private var didCopy = false

    private var isURLEmpty: Bool { tab.spec.url.trimmingCharacters(in: .whitespaces).isEmpty }

    private var methods: [HTTPMethod] {
        HTTPMethod.common.contains(tab.spec.method) ? HTTPMethod.common : HTTPMethod.common + [tab.spec.method]
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                Menu {
                    ForEach(methods) { method in
                        Button(method.rawValue) { tab.spec.method = method }
                    }
                } label: {
                    MethodLabel(method: tab.spec.method, size: 13)
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .fixedSize()
                .padding(.leading, 12)
                .tooltip("HTTP method")
                .accessibilityLabel("HTTP method \(tab.spec.method.rawValue)")

                Divider()
                    .frame(height: 18)
                    .padding(.horizontal, 10)

                TextField(
                    "Enter a URL or paste a cURL command",
                    text: Binding(
                        get: { tab.spec.url },
                        set: { newValue in
                            if let error = tab.updateURL(newValue) {
                                store.alert = AppAlert(
                                    title: "Couldn't import cURL",
                                    message: error.localizedDescription
                                )
                            }
                        }
                    )
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13, design: .monospaced))
                .focused($isURLFocused)
                // The whole bar draws the focus ring; without this the field adds a second one.
                .focusEffectDisabled()
                .onSubmit { store.send(tab) }
                .padding(.trailing, 10)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
            .background(Capsule().fill(Color(nsColor: .textBackgroundColor)))
            .overlay(
                Capsule().strokeBorder(isURLFocused ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: 1)
            )
            // Soft outer ring like the system focus ring.
            .background(
                Capsule()
                    .stroke(Color.accentColor.opacity(isURLFocused ? 0.3 : 0), lineWidth: 3.5)
                    .padding(-1.5)
            )
            .animation(.easeOut(duration: 0.15), value: isURLFocused)

            if tab.isLoading {
                Button("Cancel", role: .cancel) { tab.cancel() }
                    .controlSize(.large)
                    .tooltip("Cancel request (⌘.)")
            } else {
                Button {
                    store.send(tab)
                } label: {
                    Label("Send", systemImage: "paperplane.fill")
                        .frame(minWidth: 60)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isURLEmpty)
                .tooltip(isURLEmpty ? "Enter a URL to send" : "Send request (⌘↩)")
            }

            Button {
                store.copyAsCurl(tab.spec)
                didCopy = true
            } label: {
                Image(systemName: didCopy ? "checkmark" : "terminal")
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 20)
            }
            .controlSize(.large)
            .disabled(isURLEmpty)
            .tooltip(didCopy ? "Copied as cURL ✓" : "Copy as cURL (⇧⌘C)")
            .accessibilityLabel(didCopy ? "Copied as cURL" : "Copy as cURL")
            // Reverts the checkmark; cancelled automatically if the view goes away.
            .task(id: didCopy) {
                guard didCopy else { return }
                try? await Task.sleep(for: .seconds(1.5))
                didCopy = false
            }
        }
        .onAppear {
            if tab.spec.url.isEmpty { isURLFocused = true }
        }
    }
}
