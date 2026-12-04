import SwiftUI

/// 固定在侧边栏顶部的搜索框。
/// 不用 `.searchable`，因为它是列表的一部分，长列表滚动时会被一起带走。
struct SidebarSearchField: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Metrics.spacingS) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($isFocused)
                .onSubmit { isFocused = false }

            if !text.isEmpty {
                Button {
                    text = ""
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Metrics.spacingM)
        .frame(height: Metrics.searchHeight)
        .background(
            RoundedRectangle(cornerRadius: Metrics.radiusField, style: .continuous)
                .fill(Theme.searchField)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.radiusField, style: .continuous)
                .strokeBorder(isFocused ? Color.accentColor.opacity(0.65) : Color.clear, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: Metrics.radiusField, style: .continuous))
        .onTapGesture { isFocused = true }
        // Esc：有内容时先清空，再按一次退出焦点。
        .onExitCommand {
            if text.isEmpty {
                isFocused = false
            } else {
                text = ""
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(prompt)
    }
}
