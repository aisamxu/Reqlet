import SwiftUI

/// 顶部居中的短暂提示，用于“cURL 已导入”这类不需要打断操作的反馈。
struct ToastView: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Theme.success)
            Text(text)
                .font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(Theme.separator))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .accessibilityAddTraits(.isStaticText)
    }
}
