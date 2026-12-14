import SwiftUI

/// 统一的单行命名弹窗，打开后始终把键盘焦点放到名称输入框。
struct NameInputSheet: View {
    let title: String
    let fieldLabel: String
    let prompt: String
    let confirmTitle: String
    let onConfirm: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var nameIsFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.headline)

            TextField(fieldLabel, text: $name, prompt: Text(prompt))
                .textFieldStyle(.roundedBorder)
                .focused($nameIsFocused)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle) {
                    onConfirm(name)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 360)
        .task {
            // 等 sheet 完成首次布局与按钮初始化，避免默认焦点落到 Cancel。
            await Task.yield()
            nameIsFocused = true
        }
    }
}
