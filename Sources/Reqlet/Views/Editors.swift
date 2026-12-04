import AppKit
import ReqletCore
import SwiftUI

/// A key/value table with a section title and a trailing empty row.
/// Typing into the empty row turns it into a real row; a new empty row appears below.
struct KeyValueEditor: View {
    let title: String
    @Binding var items: [KeyValue]
    var note: String?
    /// Hides values of secret-looking keys until hovered or edited (if enabled in Settings).
    var masksSecrets = false
    /// With `masksSecrets`, hides every value rather than only those of secret-looking keys (cookies).
    var masksAllValues = false
    /// Autocomplete for keys, and for values based on the key (headers only).
    var suggestions: HeaderSuggestions?

    /// Id of the trailing placeholder row. When it's edited, the new item takes this id,
    /// so SwiftUI keeps the same row (and keyboard focus) while a fresh placeholder appears.
    @State private var placeholderID = UUID()

    private static let checkboxWidth: CGFloat = 34
    private static let deleteWidth: CGFloat = 30

    private var rows: [KeyValue] { items + [KeyValue(id: placeholderID)] }

    private func binding(for id: UUID) -> Binding<KeyValue> {
        Binding(
            get: { items.first { $0.id == id } ?? KeyValue(id: id) },
            set: { newValue in
                if let index = items.firstIndex(where: { $0.id == id }) {
                    items[index] = newValue
                } else if !newValue.key.isEmpty || !newValue.value.isEmpty {
                    items.append(newValue)
                    placeholderID = UUID()
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let note {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }

            ScrollView {
                VStack(spacing: 0) {
                    headerRow
                    ForEach(rows) { row in
                        Divider()
                        KeyValueRow(
                            item: binding(for: row.id),
                            isPlaceholder: row.id == placeholderID,
                            masksSecrets: masksSecrets,
                            masksAllValues: masksAllValues,
                            suggestions: suggestions,
                            usedKeys: Set(items.lazy.filter { $0.id != row.id }.map(\.key)),
                            onDelete: { items.removeAll { $0.id == row.id } }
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
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: Self.checkboxWidth)
            Divider()
            Text("Key").frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
            Divider()
            Text("Value").frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
            Color.clear.frame(width: Self.deleteWidth)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.secondary)
        .frame(height: 30)
        .background(Color.primary.opacity(0.025))
    }

    fileprivate static func columns(checkbox: some View, key: some View, value: some View, delete: some View) -> some View {
        HStack(spacing: 0) {
            checkbox.frame(width: checkboxWidth)
            Divider()
            key.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
            Divider()
            value.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
            delete.frame(width: deleteWidth)
        }
        .frame(height: 30)
    }
}

private struct KeyValueRow: View {
    @Binding var item: KeyValue
    let isPlaceholder: Bool
    let masksSecrets: Bool
    let masksAllValues: Bool
    let suggestions: HeaderSuggestions?
    let usedKeys: Set<String>
    let onDelete: () -> Void
    @State private var isHovering = false
    /// Only hovering the value itself reveals it, not the rest of the row.
    @State private var isHoveringValue = false
    @FocusState private var valueIsFocused: Bool
    @FocusState private var keyIsFocused: Bool
    @AppStorage(SettingsKey.maskSensitiveHeaders) private var maskSetting = true

    private var isMasked: Bool {
        masksSecrets && maskSetting && !isHoveringValue && !valueIsFocused
            && !item.value.isEmpty && (masksAllValues || SensitiveHeaders.isSensitive(item.key))
    }

    private var keySuggestions: [String] {
        guard keyIsFocused, let suggestions else { return [] }
        return suggestions.names(matching: item.key, excluding: usedKeys)
    }

    private var valueSuggestions: [String] {
        guard valueIsFocused, let suggestions else { return [] }
        return suggestions.values(for: item.key, matching: item.value)
    }

    /// macOS 15 才提供 TextField 内联补全；macOS 14 上退化为普通输入框，不影响发送。
    @ViewBuilder
    private var keyField: some View {
        let field = TextField("Key", text: $item.key)
            .textFieldStyle(.plain)
            .focused($keyIsFocused)
        if #available(macOS 15, *) {
            field.textInputSuggestions(keySuggestions, id: \.self) { Text($0).textInputCompletion($0) }
        } else {
            field
        }
    }

    @ViewBuilder
    private var valueField: some View {
        let field = TextField("Value", text: $item.value)
            .textFieldStyle(.plain)
            .focused($valueIsFocused)
        if #available(macOS 15, *) {
            field.textInputSuggestions(valueSuggestions, id: \.self) { Text($0).textInputCompletion($0) }
        } else {
            field
        }
    }

    var body: some View {
        KeyValueEditor.columns(
            checkbox: Group {
                if isPlaceholder {
                    Color.clear
                } else {
                    Toggle("Enabled", isOn: $item.isEnabled)
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .help(item.isEnabled ? "Included. Click to disable." : "Excluded. Click to enable.")
                }
            },
            key: keyField
                .opacity(item.isEnabled || isPlaceholder ? 1 : 0.45),
            value: valueField
                // The field stays in place (keeping layout and focus); the mask just covers it.
                .opacity(isMasked ? 0 : 1)
                .overlay(alignment: .leading) {
                    if isMasked {
                        Text(SensitiveHeaders.mask)
                            .foregroundStyle(.secondary)
                            .allowsHitTesting(false)
                            .accessibilityLabel("Hidden value")
                    }
                }
                .help(isMasked ? (masksAllValues ? "Hidden. Hover to show." : "Hidden because “\(item.key)” looks like a secret. Hover to show.") : "")
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onHover { isHoveringValue = $0 }
                .opacity(item.isEnabled || isPlaceholder ? 1 : 0.45),
            delete: Group {
                if isPlaceholder {
                    Color.clear
                } else {
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .opacity(isHovering ? 1 : 0)
                    .tooltip("Remove \(item.key.isEmpty ? "this row" : "“\(item.key)”")")
                    .accessibilityLabel("Remove \(item.key.isEmpty ? "row" : item.key)")
                }
            }
        )
        .font(.system(size: 12))
        .background(isHovering && !isPlaceholder ? Color.primary.opacity(0.03) : .clear)
        // The whole row counts for hover, including the (transparent, so otherwise ignored) trash column.
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}

struct BodyEditor: View {
    @Binding var spec: RequestSpec

    private var jsonIsInvalid: Bool {
        spec.bodyKind == .json && !spec.bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !JSONFormatter.isValid(spec.bodyText)
    }

    var body: some View {
        Group {
            switch spec.bodyKind {
            case .none:
                VStack(spacing: 6) {
                    Image(systemName: "nosign")
                        .font(.system(size: 22))
                        .foregroundStyle(.tertiary)
                    Text("No Body")
                        .font(.callout)
                    Text("Choose a format from the menu above.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .json, .xml, .text, .sparql:
                CodeTextView(
                    text: $spec.bodyText,
                    isEditable: true,
                    language: spec.bodyKind == .json ? .json : (spec.bodyKind == .xml ? .markup : .plain),
                    showsLineNumbers: true
                )
                // 去掉外框，只保留圆角裁剪，让编辑区与周围画布连成一体。
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                // JSON 的校验与格式化浮在编辑器右上角，不再单独占一行。
                .overlay(alignment: .topTrailing) {
                    if spec.bodyKind == .json {
                        jsonControls
                            .padding(8)
                    }
                }
            case .form:
                KeyValueEditor(title: "Form Fields", items: $spec.formFields)
            case .multipart:
                MultipartEditor(fields: $spec.multipartFields)
            case .file:
                FileBodyEditor(path: $spec.bodyFilePath)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var jsonControls: some View {
        HStack(spacing: 8) {
            if jsonIsInvalid {
                Label("Invalid JSON", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
            // 魔棒图标替代文字按钮：格式化 JSON 更像“整理”，也更省编辑器空间。
            Button {
                if let pretty = JSONFormatter.prettyPrinted(spec.bodyText) { spec.bodyText = pretty }
            } label: {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 12))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(jsonIsInvalid || spec.bodyText.isEmpty)
            .tooltip(jsonIsInvalid ? "Fix the JSON before formatting it" : "Beautify JSON")
            .accessibilityLabel("Beautify JSON")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.regularMaterial, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
    }
}

/// multipart/form-data 字段表：每行可切文本/文件，文件行可选择本地路径。
struct MultipartEditor: View {
    @Binding var fields: [MultipartField]
    @State private var placeholderID = UUID()

    private var rows: [MultipartField] {
        fields + [MultipartField(id: placeholderID, isEnabled: false)]
    }

    private func binding(for id: UUID) -> Binding<MultipartField> {
        Binding(
            get: { fields.first { $0.id == id } ?? MultipartField(id: id, isEnabled: false) },
            set: { newValue in
                if let index = fields.firstIndex(where: { $0.id == id }) {
                    fields[index] = newValue
                } else if !newValue.name.isEmpty || !newValue.value.isEmpty {
                    // 占位行只有真正输入后才生成，并且默认启用。
                    var appended = newValue
                    appended.isEnabled = true
                    fields.append(appended)
                    placeholderID = UUID()
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Multipart Form")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            ScrollView {
                VStack(spacing: 0) {
                    headerRow
                    ForEach(rows) { row in
                        Divider()
                        MultipartFieldRow(
                            field: binding(for: row.id),
                            isPlaceholder: row.id == placeholderID,
                            onDelete: { fields.removeAll { $0.id == row.id } }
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

            Text("File fields upload the chosen file as-is; text fields are sent as UTF-8.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 34)
            Divider()
            Text("Name").frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
            Divider()
            Text("Type").frame(width: 74)
            Divider()
            Text("Value / File").frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
            Divider()
            Color.clear.frame(width: 30)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .frame(height: 26)
        .background(Color.primary.opacity(0.025))
    }
}

private struct MultipartFieldRow: View {
    @Binding var field: MultipartField
    let isPlaceholder: Bool
    let onDelete: () -> Void
    @State private var isHovering = false

    private var fileIsMissing: Bool {
        field.isFile && !field.value.isEmpty && !FileManager.default.fileExists(atPath: field.value)
    }

    var body: some View {
        HStack(spacing: 0) {
            Group {
                if isPlaceholder {
                    Color.clear
                } else {
                    Toggle("Enabled", isOn: $field.isEnabled)
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                }
            }
            .frame(width: 34)

            Divider()

            TextField("Name", text: $field.name)
                .textFieldStyle(.plain)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            Picker("Type", selection: $field.isFile) {
                Text("Text").tag(false)
                Text("File").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .frame(width: 74)
            .disabled(isPlaceholder)

            Divider()

            HStack(spacing: 6) {
                TextField(field.isFile ? "File path" : "Value", text: $field.value)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: field.isFile ? .monospaced : .default))
                if field.isFile && !isPlaceholder {
                    Button("Choose…") { chooseFile() }
                        .controlSize(.small)
                        .buttonStyle(.borderless)
                        .tooltip("Choose a file to upload")
                }
                if fileIsMissing {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .help("File not found. Pick it again before sending.")
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            Group {
                if isPlaceholder {
                    Color.clear
                } else {
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .opacity(isHovering ? 1 : 0)
                    .tooltip("Remove this field")
                    .accessibilityLabel("Remove field")
                }
            }
            .frame(width: 30)
        }
        .font(.system(size: 12))
        .frame(height: 30)
        .opacity(field.isEnabled || isPlaceholder ? 1 : 0.45)
        .background(isHovering && !isPlaceholder ? Color.primary.opacity(0.03) : .clear)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        field.value = url.path(percentEncoded: false)
    }
}

/// File / Binary body：选择一个本地文件，发送时读取原始字节。
struct FileBodyEditor: View {
    @Binding var path: String

    private var fileExists: Bool {
        !path.isEmpty && FileManager.default.fileExists(atPath: path)
    }

    private var fileSizeText: String? {
        guard fileExists,
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attributes[.size] as? NSNumber
        else { return nil }
        return ByteCountFormatter.string(fromByteCount: size.int64Value, countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "doc")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text(path.isEmpty ? "No file selected" : (path as NSString).lastPathComponent)
                        .font(.system(size: 12, weight: .medium))
                    if !path.isEmpty {
                        Text(path)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 8)

                Button("Choose File…") { chooseFile() }
                    .controlSize(.small)
                if !path.isEmpty {
                    Button("Clear") { path = "" }
                        .controlSize(.small)
                        .buttonStyle(.borderless)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.03)))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12))
            )

            if !path.isEmpty {
                if fileExists {
                    Label(
                        "Sent as the raw request body\(fileSizeText.map { " · \($0)" } ?? "").",
                        systemImage: "checkmark.circle.fill"
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                } else {
                    Label("File not found. Pick another file before sending.", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
            } else {
                Text("The selected file's bytes are sent as the request body, with no extra encoding.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 0)
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        path = url.path(percentEncoded: false)
    }
}
