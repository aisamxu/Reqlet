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
    @AppStorage(WorkspaceLayout.storageKey) private var layout = WorkspaceLayout.defaultLayout
    // 横、纵布局各记一份分割比例，切换时互不覆盖。
    @AppStorage("workspaceSplitRatio.horizontal") private var horizontalRatio = 0.5
    @AppStorage("workspaceSplitRatio.vertical") private var verticalRatio = 0.45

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
        VStack(spacing: 0) {
            // URL 栏放在分栏外：切换横/纵布局时始终通栏，也不会被重建。
            URLBar(tab: tab, store: store)
                .padding(.horizontal, Metrics.contentPadding)
                .padding(.top, Metrics.spacingXL)

            if !tab.unresolvedVariables.isEmpty {
                warningBanner
                    .padding(.horizontal, Metrics.contentPadding)
                    .padding(.top, Metrics.spacingS)
            }

            ResizableSplit(
                axis: layout == .horizontal ? .horizontal : .vertical,
                ratio: splitRatio,
                minFirst: layout == .horizontal ? 380 : 180,
                minSecond: layout == .horizontal ? 300 : 200
            ) {
                editorPane
            } second: {
                ResponsePanel(tab: tab)
            }
            .padding(.top, Metrics.spacingM)
        }
        // Persisting is a side effect of editing, so it can't be a computed value.
        .onChange(of: tab.spec) { store.scheduleTabsSave() }
    }

    private var splitRatio: Binding<Double> {
        layout == .horizontal
            ? Binding(get: { horizontalRatio }, set: { horizontalRatio = $0 })
            : Binding(get: { verticalRatio }, set: { verticalRatio = $0 })
    }

    private var warningBanner: some View {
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
        .help("Define these names in the active environment, or they are sent as written.")
    }

    private var editorPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader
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
        .padding(.horizontal, Metrics.contentPadding)
        .padding(.bottom, Metrics.contentPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.content)
    }

    /// 分区切换行固定 42pt 高，和响应头部对齐；窄宽度下自动折成两行。
    private var sectionHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.spacingM) {
                sectionSwitcher
                Spacer(minLength: Metrics.spacingXS)
                bodyActions
            }
            VStack(alignment: .leading, spacing: Metrics.spacingS) {
                sectionSwitcher
                HStack {
                    Spacer(minLength: 0)
                    bodyActions
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Metrics.sectionHeaderHeight)
    }

    private var sectionSwitcher: some View {
        TabSwitcher(
            selection: $section,
            items: RequestSection.allCases.map {
                TabSwitcher.Item(
                    value: $0,
                    title: title(for: $0),
                    showsDot: showsDot(for: $0)
                )
            }
        )
        .accessibilityLabel("Request section")
    }

    /// Body 格式菜单和 JSON 美化按钮；美化只在 JSON 格式下出现。
    private var bodyActions: some View {
        HStack(spacing: Metrics.spacingS) {
            bodyKindMenu
            if tab.spec.bodyKind == .json {
                beautifyButton
            }
        }
    }

    private var bodyKindMenu: some View {
        BodyKindMenu(kind: $tab.spec.bodyKind) {
            section = .body
        }
    }

    /// 美化按钮放在格式菜单右侧，不再浮在文本编辑器上，避免 I-beam 光标盖住按钮。
    private var beautifyButton: some View {
        Button {
            if let pretty = JSONFormatter.prettyPrinted(tab.spec.bodyText) {
                tab.spec.bodyText = pretty
            }
        } label: {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 14))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedbackButtonStyle())
        .disabled(jsonIsInvalid || tab.spec.bodyText.isEmpty)
        .tooltip(jsonIsInvalid ? "Fix the JSON before formatting it" : "Beautify JSON")
        .accessibilityLabel("Beautify JSON")
    }

    private var jsonIsInvalid: Bool {
        tab.spec.bodyKind == .json
            && !tab.spec.bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !JSONFormatter.isValid(tab.spec.bodyText)
    }

    private func title(for item: RequestSection) -> String {
        switch item {
        case .params:
            // 数量改用圆点提示，标签保持固定宽度。
            return "Params"
        case .headers:
            let count = tab.spec.enabledHeaders.count
            return count > 0 ? "Headers (\(count))" : "Headers"
        case .cookies:
            let count = CookiesEditor.sentCount(spec: tab.spec, store: store)
            return count > 0 ? "Cookies (\(count))" : "Cookies"
        case .body:
            // 具体格式由右侧的 BodyKindMenu 显示，标签保持简短，窄窗口下也不挤。
            return "Body"
        }
    }

    /// Params / Body 有内容时显示小圆点，让用户不用点进去就知道哪里有内容。
    private func showsDot(for item: RequestSection) -> Bool {
        switch item {
        case .params:
            return tab.spec.params.contains {
                $0.isEnabled && !$0.key.trimmingCharacters(in: .whitespaces).isEmpty
            }
        case .body:
            return bodyHasContent
        case .headers, .cookies:
            return false
        }
    }

    private var bodyHasContent: Bool {
        switch tab.spec.bodyKind {
        case .none:
            return false
        case .json, .xml, .text, .sparql:
            return !tab.spec.bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .form:
            return tab.spec.formFields.contains {
                $0.isEnabled && !$0.key.trimmingCharacters(in: .whitespaces).isEmpty
            }
        case .multipart:
            return tab.spec.multipartFields.contains {
                $0.isEnabled && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty
            }
        case .file:
            return !tab.spec.bodyFilePath.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }
}

private struct URLBar: View {
    @Bindable var tab: RequestTab
    let store: AppStore
    @State private var isURLFocused = false
    @State private var didCopy = false
    @State private var isSendHovering = false

    private var isURLEmpty: Bool { tab.spec.url.trimmingCharacters(in: .whitespaces).isEmpty }

    private var methods: [HTTPMethod] {
        HTTPMethod.common.contains(tab.spec.method) ? HTTPMethod.common : HTTPMethod.common + [tab.spec.method]
    }

    /// 激活环境里的变量名与显示值；secret 只掩码显示，发送仍用真实值。
    private var variableDisplays: [String: VariableDisplay] {
        guard let environment = store.environments.active else { return [:] }
        var result: [String: VariableDisplay] = [:]
        for variable in environment.variables where variable.isEnabled {
            let name = variable.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            result[name] = VariableDisplay(
                value: variable.isSecret ? SensitiveHeaders.mask : variable.value,
                isSecret: variable.isSecret
            )
        }
        return result
    }

    private var saveTooltip: String {
        if isURLEmpty { return "Enter a URL to save" }
        if tab.savedRequestID != nil, !tab.hasUnsavedChanges { return "No changes to save" }
        return "Save request (⌘S)"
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

                ZStack(alignment: .leading) {
                    if tab.spec.url.isEmpty {
                        Text("Enter a URL or paste a cURL command")
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    VariableURLField(
                        text: Binding(
                            get: { tab.spec.url },
                            set: { newValue in
                                switch tab.updateURL(newValue) {
                                case .importedCurl:
                                    store.showToast("cURL imported")
                                case .failed(let error):
                                    store.alert = AppAlert(
                                        title: "Couldn't import cURL",
                                        message: error.localizedDescription
                                    )
                                case .unchanged, .edited:
                                    break
                                }
                            }
                        ),
                        variables: variableDisplays,
                        autoFocus: tab.spec.url.isEmpty,
                        onSubmit: { store.send(tab) },
                        onFocusChange: { isURLFocused = $0 }
                    )
                    .frame(height: 22)
                    .accessibilityLabel("URL")
                }
                .padding(.trailing, 8)

                // 复制 cURL 与保存收进 URL 胶囊最右侧；留出 6pt 间距避免误触。
                HStack(spacing: 6) {
                    Button {
                        store.copyAsCurl(tab.spec)
                        didCopy = true
                    } label: {
                        Image(systemName: didCopy ? "checkmark" : "terminal")
                            .contentTransition(.symbolEffect(.replace))
                            .font(.system(size: 12))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(isURLEmpty)
                    .tooltip(didCopy ? "Copied as cURL ✓" : "Copy as cURL (⇧⌘C)")
                    .accessibilityLabel(didCopy ? "Copied as cURL" : "Copy as cURL")
                    // Reverts the checkmark; cancelled automatically if the view goes away.
                    .task(id: didCopy) {
                        guard didCopy else { return }
                        try? await Task.sleep(for: .seconds(1.5))
                        didCopy = false
                    }

                    Button {
                        store.saveSelected()
                    } label: {
                        // 托盘字形比终端图标高约 1.5pt，上移一点让两者视觉底边对齐。
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 12))
                            .offset(y: -1.5)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(isURLEmpty || (tab.savedRequestID != nil && !tab.hasUnsavedChanges))
                    .tooltip(saveTooltip)
                    .accessibilityLabel("Save request")
                }
                .padding(.trailing, 8)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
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
                // 浅色 tint 胶囊：浅色外观下发丝蓝色底比实心蓝更贴合整体色调。
                Button {
                    store.send(tab)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Send")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(Color.accentColor.opacity(isURLEmpty ? 0.45 : 1))
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.accentColor.opacity(isURLEmpty ? 0.06 : (isSendHovering ? 0.2 : 0.12)))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(isURLEmpty ? 0.12 : 0.28))
                    )
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { isSendHovering = $0 }
                .disabled(isURLEmpty)
                .tooltip(isURLEmpty ? "Enter a URL to send" : "Send request (⌘↩)")
            }
        }
    }
}
