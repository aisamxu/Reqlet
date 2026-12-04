import AppKit
import ReqletCore
import SwiftUI

/// Semantic colours (methods, status, syntax). Surfaces and accent come from the system.
enum Theme {
    // Surfaces
    /// 编辑区、请求/响应内容：纯白，和侧边栏拉开一个柔和的层次。
    static let content = Color(nsColor: dynamic(light: 0xFFFFFF, dark: 0x262626))
    /// 侧边栏：浅暖白，和右侧纯白内容区拉开柔和层次。
    static let sidebar = Color(nsColor: dynamic(light: 0xFAFAF9, dark: 0x1F1F1F))
    /// 顶部工具栏、标题栏与标签栏：与内容区同为纯白。
    static let chrome = Color(nsColor: dynamic(light: 0xFFFFFF, dark: 0x232323))
    /// 低对比分隔线，替代系统 Divider 在浅色下的深灰线。
    static let separator = Color(nsColor: dynamicAlpha(
        light: 0x000000, lightAlpha: 0.06,
        dark: 0xFFFFFF, darkAlpha: 0.08
    ))
    /// 侧边栏搜索框 / 紧凑按钮底色。
    static let searchField = Color(nsColor: dynamic(light: 0xEFEDE9, dark: 0x2E2E2E))
    static let success = Color(nsColor: dynamic(light: 0x007F31, dark: 0x4CC38A))
    /// 标签页有未保存改动时的提示色（琥珀色，和 POST 的黄色区分开）。
    static let unsaved = Color(nsColor: dynamic(light: 0xB45309, dark: 0xFBBF24))

    // HTTP methods
    static let get = Color(nsColor: dynamic(light: 0x007F31, dark: 0x4CC38A))
    static let post = Color(nsColor: dynamic(light: 0xAD7A03, dark: 0xF5B83D))
    static let put = Color(nsColor: dynamic(light: 0x0053B8, dark: 0x5EA2FF))
    static let patch = Color(nsColor: dynamic(light: 0x623497, dark: 0xB48EF0))
    static let delete = Color(nsColor: dynamic(light: 0x8E1A10, dark: 0xF26B5B))
    static let options = Color(nsColor: dynamic(light: 0xA61468, dark: 0xF06CB4))
    static let otherMethod = Color(nsColor: dynamic(light: 0x6B6B6B, dark: 0xA0A0A0))

    // Code
    static let codeKey = dynamic(light: 0xA31515, dark: 0x9CDCFE)
    static let codeString = dynamic(light: 0x0451A5, dark: 0xCE9178)
    static let codeNumber = dynamic(light: 0x098658, dark: 0xB5CEA8)
    static let codeLiteral = dynamic(light: 0x0000FF, dark: 0x569CD6)
    static let codeTag = dynamic(light: 0x800000, dark: 0x569CD6)
    static let codeAttribute = dynamic(light: 0xE50000, dark: 0x9CDCFE)
    static let codeComment = dynamic(light: 0x008000, dark: 0x6A9955)

    // Search highlights (the system find colours: yellow for matches, orange for the current one)
    static let searchMatch = NSColor.systemYellow.withAlphaComponent(0.35)
    static let searchCurrent = NSColor.systemOrange.withAlphaComponent(0.6)

    nonisolated private static func dynamic(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return rgb(isDark ? dark : light)
        }
    }

    /// 带透明度的动态颜色，用于低对比分隔线。
    nonisolated private static func dynamicAlpha(
        light: UInt32, lightAlpha: CGFloat,
        dark: UInt32, darkAlpha: CGFloat
    ) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return rgb(isDark ? dark : light).withAlphaComponent(isDark ? darkAlpha : lightAlpha)
        }
    }

    nonisolated private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// 统一圆角、间距和控件高度，避免每个视图各写一套硬编码。
enum Metrics {
    // 圆角
    static let radiusField: CGFloat = 8

    // 控件高度
    static let searchHeight: CGFloat = 26
    static let sectionHeaderHeight: CGFloat = 42

    // 间距
    static let spacingXS: CGFloat = 4
    static let spacingS: CGFloat = 6
    static let spacingM: CGFloat = 8
    static let spacingL: CGFloat = 10
    static let spacingXL: CGFloat = 12
    static let contentPadding: CGFloat = 14

    /// 自定义分栏手柄的命中宽度（视觉上仍是一条细线）。
    static let splitHandle: CGFloat = 8
}

extension HTTPMethod {
    var color: Color {
        switch self {
        case .get: Theme.get
        case .post: Theme.post
        case .put: Theme.put
        case .patch: Theme.patch
        case .delete: Theme.delete
        case .options: Theme.options
        case .head: Theme.get
        default: Theme.otherMethod
        }
    }
}

extension BodyKind {
    var title: String {
        switch self {
        case .none: "No Body"
        case .json: "JSON"
        case .xml: "XML"
        case .text: "TEXT"
        case .sparql: "SPARQL"
        case .form: "Form URL Encoded"
        case .multipart: "Multipart Form"
        case .file: "File / Binary"
        }
    }

    var icon: String {
        switch self {
        case .none: "nosign"
        case .json: "curlybraces"
        case .xml: "chevron.left.forwardslash.chevron.right"
        case .text: "text.alignleft"
        case .sparql: "sparkles"
        case .form: "list.bullet.rectangle"
        case .multipart: "square.stack.3d.up"
        case .file: "doc"
        }
    }
}

enum StatusStyle {
    static func color(for code: Int?) -> Color {
        guard let code else { return Theme.delete }
        switch code {
        case 200..<300: return Theme.success
        case 300..<400: return Theme.put
        case 400..<500: return Theme.post
        default: return Theme.delete
        }
    }
}

struct MethodLabel: View {
    let method: HTTPMethod
    var size: CGFloat = 10

    var body: some View {
        Text(method.rawValue)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(method.color)
    }
}

extension CollectionColor {
    var color: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .teal: .teal
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .gray: .gray
        }
    }

    /// A filled circle for menus, which draw SF Symbols in one color.
    var swatch: NSImage {
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            NSColor(color).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        return image
    }
}

/// The folder mark for a collection: its color, or secondary when it has none.
struct CollectionMark: View {
    let color: CollectionColor?
    /// 展开时用实心文件夹，收起时用描边文件夹，状态一眼可辨。
    var isOpen = true
    var size: CGFloat = 10

    var body: some View {
        Image(systemName: isOpen ? "folder.fill" : "folder")
            .font(.system(size: size))
            .foregroundStyle(color.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.secondary))
            .accessibilityHidden(true)
    }
}

/// 无背景图标按钮的按压反馈：按下时轻微缩小并变淡，松开恢复。
struct PressFeedbackButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.55 : 1) : 0.35)
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
