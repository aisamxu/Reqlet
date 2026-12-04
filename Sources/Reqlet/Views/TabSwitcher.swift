import SwiftUI

/// Plain text tabs with a soft pill behind the selected one, as in Keychain Access and other
/// macOS 26 apps. Used to switch what's shown below; settings keep standard segmented controls.
struct TabSwitcher<Value: Hashable>: View {
    struct Item {
        let value: Value
        let title: String
        var help: String?
        /// 标题右侧的小圆点，用来提示 Params / Body 是否有内容。
        var showsDot = false
    }

    @Binding var selection: Value
    let items: [Item]
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        // 只要有一项可能显示圆点，就给所有项预留槽位，避免内容出现/消失时标题左右跳动。
        let reservesDotSlot = items.contains(where: \.showsDot)
        HStack(spacing: 2) {
            ForEach(items, id: \.value) { item in
                TabSwitcherButton(
                    title: item.title,
                    isSelected: item.value == selection,
                    isEnabled: isEnabled,
                    showsDot: item.showsDot,
                    reservesDotSlot: reservesDotSlot
                ) {
                    selection = item.value
                }
                .help(item.help ?? "")
            }
        }
        .fixedSize()
    }
}

private struct TabSwitcherButton: View {
    let title: String
    let isSelected: Bool
    let isEnabled: Bool
    let showsDot: Bool
    let reservesDotSlot: Bool
    let action: () -> Void
    @State private var isHovering = false

    private var fill: Color {
        if isSelected { return Color.primary.opacity(isEnabled ? 0.09 : 0.05) }
        return Color.primary.opacity(isHovering && isEnabled ? 0.05 : 0)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Metrics.spacingXS) {
                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isEnabled ? (isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)) : AnyShapeStyle(.tertiary))
                if reservesDotSlot {
                    Circle()
                        .fill(showsDot ? Color.accentColor : Color.clear)
                        .frame(width: 4, height: 4)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule(style: .continuous).fill(fill))
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
