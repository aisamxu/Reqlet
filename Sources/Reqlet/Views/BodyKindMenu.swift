import ReqletCore
import SwiftUI

/// 请求体格式下拉，按 FORM / RAW / OTHER 分组，替代原来的分段按钮。
struct BodyKindMenu: View {
    @Binding var kind: BodyKind
    /// 选择格式后切换到 Body 分区。
    var onSelect: () -> Void

    private let formKinds: [BodyKind] = [.form, .multipart]
    private let rawKinds: [BodyKind] = [.json, .xml, .text, .sparql]
    private let otherKinds: [BodyKind] = [.none, .file]

    var body: some View {
        Menu {
            Section("FORM") {
                ForEach(formKinds) { item in
                    itemButton(item)
                }
            }
            Section("RAW") {
                ForEach(rawKinds) { item in
                    itemButton(item)
                }
            }
            Section("OTHER") {
                ForEach(otherKinds) { item in
                    itemButton(item)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: kind.icon)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text(kind.title)
                    .font(.system(size: 11, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Body format. Content-Type is set automatically unless you override it in Headers.")
        .accessibilityLabel("Body format: \(kind.title)")
    }

    private func itemButton(_ item: BodyKind) -> some View {
        Button {
            kind = item
            onSelect()
        } label: {
            // 当前格式用 checkmark 代替图标，菜单里一眼能看出选中项。
            Label(item.title, systemImage: item == kind ? "checkmark" : item.icon)
        }
    }
}
