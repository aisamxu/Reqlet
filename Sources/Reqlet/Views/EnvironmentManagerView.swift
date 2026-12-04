import AppKit
import ReqletCore
import SwiftUI

/// 环境管理弹窗：复用左右分栏编辑器，但作为可缩放的独立 sheet 呈现。
struct EnvironmentManagerSheet: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Environments")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Rectangle()
                .fill(Theme.separator)
                .frame(height: 1)

            EnvironmentManagerView(store: store)
        }
        // 变量表格需要更宽：名字列固定上限，多余宽度全部给 Value 列。
        // 实测 sheet 宽度取 minWidth，所以这里直接写 1200。
        .frame(minWidth: 1200, minHeight: 600, idealHeight: 700)
        // 零尺寸的辅助视图，只用来拿到 sheet 的 NSWindow 并打开可缩放。
        .background(
            SheetWindowConfigurator(minSize: NSSize(width: 1200, height: 600))
                .frame(width: 0, height: 0)
        )
    }
}

/// SwiftUI 的 sheet 默认不可调整大小；拿到宿主窗口后补上 resizable 和最小尺寸。
private struct SheetWindowConfigurator: NSViewRepresentable {
    let minSize: NSSize

    func makeNSView(context: Context) -> WindowConfiguringView {
        let view = WindowConfiguringView()
        view.minSize = minSize
        return view
    }

    func updateNSView(_ view: WindowConfiguringView, context: Context) {
        view.minSize = minSize
        view.configureWindow()
    }
}

private final class WindowConfiguringView: NSView {
    var minSize: NSSize = .zero

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureWindow()
    }

    func configureWindow() {
        guard let window else { return }
        window.styleMask.insert(.resizable)
        window.contentMinSize = minSize
    }
}

/// “Environments” 编辑区：左侧环境列表，右侧变量编辑器。
/// Variables are expanded only when sending or copying as cURL, so tabs and history keep `{{name}}`.
struct EnvironmentManagerView: View {
    @Bindable var store: AppStore
    @State private var selection: UUID?
    @State private var isConfirmingDelete = false

    private var selectedEnvironmentID: UUID? {
        guard let selection, store.environments.environments.contains(where: { $0.id == selection }) else { return nil }
        return selection
    }

    var body: some View {
        HStack(spacing: 0) {
            environmentList
                .frame(width: 220)

            Rectangle()
                .fill(Theme.separator)
                .frame(width: 1)

            if let id = selectedEnvironmentID {
                variableEditor(environment: environmentBinding(id))
            } else {
                ContentUnavailableView(
                    "No Environment",
                    systemImage: "globe",
                    description: Text("Add an environment to define variables.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.content)
        .onAppear {
            selection = store.environments.activeID ?? store.environments.environments.first?.id
        }
        .onChange(of: store.environments) {
            // 变量表格直接绑定修改 struct 时也持久化；store 自己的增删方法已单独防抖。
            store.scheduleEnvironmentsSave()
        }
        .confirmationDialog("Delete this environment?", isPresented: $isConfirmingDelete) {
            Button("Delete", role: .destructive) {
                guard let selection else { return }
                store.deleteEnvironment(selection)
                self.selection = store.environments.environments.first?.id
            }
        } message: {
            Text("Its variables will be removed. This can't be undone.")
        }
    }

    private var environmentList: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(store.environments.environments) { environment in
                    HStack(spacing: 6) {
                        Text(environment.name.isEmpty ? "Untitled" : environment.name)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        if environment.id == store.environments.activeID {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.tint)
                                .help("Active environment")
                        }
                    }
                    .tag(environment.id)
                    .contextMenu {
                        Button("Make Active") { store.selectEnvironment(environment.id) }
                        Divider()
                        Button("Delete…", role: .destructive) {
                            selection = environment.id
                            isConfirmingDelete = true
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .background(Theme.chrome)

            Rectangle()
                .fill(Theme.separator)
                .frame(height: 1)

            HStack(spacing: 4) {
                Button {
                    selection = store.addEnvironment()
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .tooltip("New environment")

                Button {
                    isConfirmingDelete = true
                } label: {
                    Image(systemName: "minus")
                }
                .buttonStyle(.borderless)
                .disabled(selection == nil)
                .tooltip("Delete environment")

                Spacer()
            }
            .padding(6)
        }
        .background(Theme.chrome)
    }

    private func environmentBinding(_ id: UUID) -> Binding<RequestEnvironment> {
        Binding(
            get: {
                store.environments.environments.first { $0.id == id } ?? RequestEnvironment(id: id)
            },
            set: { newValue in
                guard let index = store.environments.environments.firstIndex(where: { $0.id == id }) else { return }
                store.environments.environments[index] = newValue
            }
        )
    }

    private func variableEditor(environment: Binding<RequestEnvironment>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                TextField("Environment name", text: environment.name)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, weight: .semibold))

                if store.environments.activeID == environment.wrappedValue.id {
                    Label("Active", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .labelStyle(.titleAndIcon)
                } else {
                    Button("Make Active") {
                        store.selectEnvironment(environment.wrappedValue.id)
                    }
                    .controlSize(.small)
                }
            }

            EnvironmentVariableEditor(environment: environment)

            Text("Use variables as {{name}} in the URL, params, headers, body and cookies. Secrets are masked here; sending and Copy as cURL still use the real value.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Variable table with a trailing placeholder row, in the same spirit as `KeyValueEditor`.
private struct EnvironmentVariableEditor: View {
    @Binding var environment: RequestEnvironment
    @State private var placeholderID = UUID()

    private var rows: [EnvironmentVariable] {
        environment.variables + [EnvironmentVariable(id: placeholderID)]
    }

    private func binding(for id: UUID) -> Binding<EnvironmentVariable> {
        Binding(
            get: { environment.variables.first { $0.id == id } ?? EnvironmentVariable(isEnabled: false, id: id) },
            set: { newValue in
                if let index = environment.variables.firstIndex(where: { $0.id == id }) {
                    environment.variables[index] = newValue
                } else if !newValue.name.isEmpty || !newValue.value.isEmpty {
                    // 占位行只有真正输入后才变成正式行，并且默认启用。
                    var appended = newValue
                    appended.isEnabled = true
                    environment.variables.append(appended)
                    placeholderID = UUID()
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView {
                VStack(spacing: 0) {
                    headerRow
                    ForEach(rows) { row in
                        Divider()
                        EnvironmentVariableRow(
                            variable: binding(for: row.id),
                            isPlaceholder: row.id == placeholderID,
                            onDelete: { environment.variables.removeAll { $0.id == row.id } }
                        )
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12))
                )
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(1)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxHeight: .infinity)
    }

    private static let checkboxWidth: CGFloat = 30
    private static let secretWidth: CGFloat = 44
    private static let deleteWidth: CGFloat = 28

    private var headerRow: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: Self.checkboxWidth)
            Divider()
            // Name 列封顶，剩余宽度全部给 Value 列。
            Text("Name").padding(.horizontal, 8).frame(maxWidth: 260, alignment: .leading)
            Divider()
            Text("Value").frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
            Divider()
            Text("Secret").frame(width: Self.secretWidth)
            Divider()
            Color.clear.frame(width: Self.deleteWidth)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .frame(height: 26)
        .background(Color.primary.opacity(0.025))
    }
}

private struct EnvironmentVariableRow: View {
    @Binding var variable: EnvironmentVariable
    let isPlaceholder: Bool
    let onDelete: () -> Void
    @State private var isHoveringValue = false
    @FocusState private var valueIsFocused: Bool

    /// secret 只影响显示，不影响发送与 Copy as cURL（它们始终用原始值）。
    private var isMasked: Bool {
        variable.isSecret && !isHoveringValue && !valueIsFocused && !variable.value.isEmpty
    }

    var body: some View {
        HStack(spacing: 0) {
            if isPlaceholder {
                Color.clear.frame(width: 30)
            } else {
                Toggle("", isOn: $variable.isEnabled)
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .frame(width: 30)
            }

            Divider()

            TextField("Name", text: $variable.name)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 8)
                .frame(maxWidth: 260, alignment: .leading)

            Divider()

            ZStack(alignment: .leading) {
                TextField("Value", text: $variable.value)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .focused($valueIsFocused)
                    .opacity(isMasked ? 0 : 1)
                if isMasked {
                    Text(SensitiveHeaders.mask)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onHover { isHoveringValue = $0 }
            .help(variable.isSecret ? "Hidden because this variable is secret. Hover to show." : "")

            Divider()

            Toggle("", isOn: $variable.isSecret)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .frame(width: 44)
                .disabled(isPlaceholder)
                .opacity(isPlaceholder ? 0 : 1)
                .help("Hide this value in the editor")

            Divider()

            Button(action: onDelete) {
                Image(systemName: "minus.circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .frame(width: 28)
            .disabled(isPlaceholder)
            .opacity(isPlaceholder ? 0 : 1)
        }
        .frame(height: 30)
    }
}
