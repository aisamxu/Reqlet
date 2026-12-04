import AppKit
import SwiftUI

/// 顶部品牌：应用图标 + 名称。
private struct BrandTitle: View {
    /// 优先使用随包携带的品牌 logo；找不到时退回系统应用图标。
    private static let logo: NSImage? = {
        if let url = Bundle.module.url(forResource: "Logo", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSApp.applicationIconImage
    }()

    var body: some View {
        HStack(spacing: 6) {
            if let logo = Self.logo {
                Image(nsImage: logo)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 17, height: 17)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            Text("Reqlet")
                .font(.system(size: 12, weight: .semibold))
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// 把品牌挂到窗口标题栏的覆盖层上，水平居中于整个窗口。
/// NavigationSplitView 的 `.principal` 工具项会跟随详情列居中，侧边栏展开时会偏右，
/// 因此这里直接按窗口中心定位，不受侧边栏宽度影响。
struct WindowBrandOverlay: NSViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let anchor = AnchorView()
        anchor.onMoveToWindow = { [weak coordinator = context.coordinator] window in
            coordinator?.installIfNeeded(in: window)
        }
        return anchor
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let anchor = nsView as? AnchorView else { return }
        anchor.onMoveToWindow?(anchor.window)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    private final class AnchorView: NSView {
        var onMoveToWindow: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onMoveToWindow?(window)
        }

        // 这个视图只用来感知窗口，不能拦截背景点击。
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    @MainActor
    final class Coordinator {
        private weak var window: NSWindow?
        private var host: BrandHostingView?
        private var observers: [NSObjectProtocol] = []

        func installIfNeeded(in window: NSWindow?) {
            guard host == nil, let window, let frameView = window.contentView?.superview else { return }

            let hosting = BrandHostingView(rootView: BrandTitle())
            hosting.translatesAutoresizingMaskIntoConstraints = false
            hosting.sizingOptions = .intrinsicContentSize
            frameView.addSubview(hosting, positioned: .above, relativeTo: nil)
            NSLayoutConstraint.activate([
                hosting.centerXAnchor.constraint(equalTo: frameView.centerXAnchor),
            ])
            // 标题栏高度会随系统版本和工具栏样式变化，对齐红绿灯中心最稳。
            if let closeButton = window.standardWindowButton(.closeButton) {
                NSLayoutConstraint.activate([
                    hosting.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
                ])
            }

            self.host = hosting
            self.window = window
            // 隐藏系统标题文字，避免和居中品牌重复。
            window.titleVisibility = .hidden
            observe(window)
            updateVisibility()
        }

        private func observe(_ window: NSWindow) {
            let center = NotificationCenter.default
            observers = [
                center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.updateVisibility() }
                },
                center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        self?.updateVisibility()
                        self?.raiseAboveToolbar()
                    }
                },
            ]
        }

        private func updateVisibility() {
            guard let window, let host else { return }
            // 全屏时系统会隐藏工具栏，覆盖层也跟着隐藏。
            host.isHidden = window.styleMask.contains(.fullScreen)
        }

        /// 工具栏刷新时可能重排标题栏子视图，重新置顶避免品牌被盖住。
        private func raiseAboveToolbar() {
            guard let frameView = window?.contentView?.superview, let host else { return }
            frameView.addSubview(host, positioned: .above, relativeTo: nil)
        }

        func detach() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            host?.removeFromSuperview()
            host = nil
            window = nil
        }
    }
}

/// 纯展示覆盖层：点击要穿透给标题栏，否则会挡住窗口拖拽。
private final class BrandHostingView: NSHostingView<BrandTitle> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
