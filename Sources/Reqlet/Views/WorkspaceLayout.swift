import SwiftUI

/// 请求区与响应区的排列方式，顶部品牌栏和响应头部共用同一份设置。
enum WorkspaceLayout: String, CaseIterable, Identifiable {
    case vertical
    case horizontal

    static let storageKey = "workspaceLayout"
    /// 左右并排是默认布局：请求在左、响应在右。
    static let defaultLayout: WorkspaceLayout = .horizontal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .vertical: "Vertical"
        case .horizontal: "Horizontal"
        }
    }

    var toggled: WorkspaceLayout {
        self == .vertical ? .horizontal : .vertical
    }

    /// 图标显示点击后会切换到的布局，而不是当前布局。
    var toggleIcon: String {
        toggled == .horizontal ? "rectangle.split.2x1" : "rectangle.split.1x2"
    }

    var toggleHelp: String { "Switch to \(toggled.title.lowercased()) layout" }
}

/// 22×22 的图标按钮，放在顶部工具栏和响应头部。
struct LayoutToggle: View {
    @AppStorage(WorkspaceLayout.storageKey) private var layout = WorkspaceLayout.defaultLayout

    var body: some View {
        Button {
            layout = layout.toggled
        } label: {
            Image(systemName: layout.toggleIcon)
                .font(.system(size: 12))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(layout.toggleHelp)
        .accessibilityLabel(layout.toggleHelp)
    }
}
