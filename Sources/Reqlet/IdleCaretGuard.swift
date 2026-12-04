import AppKit

/// 失焦时停掉文本光标动画，避免空闲 CPU 消耗。
///
/// macOS 15 的平滑光标（`NSTextInsertionIndicator`）由 Core Animation 驱动闪烁。
/// 个别情况下窗口失焦后动画仍在后台循环，每秒提交一次 CA 事务；Reqlet 的窗口
/// 图层较多，每次提交约 1–2ms，体现在活动监视器里就是 0.1%–0.2% 的常驻 CPU。
/// 应用失去活跃状态时主动让自定义文本视图放弃第一响应者，并停掉窗口内所有
/// 文本视图的光标指示器；重新激活时恢复原来的焦点和光标位置，用户无感知。
@MainActor
final class IdleCaretGuard: NSObject {
    static let shared = IdleCaretGuard()

    /// 失焦时被放弃的第一响应者，按窗口记录，窗口重新成为 key 时恢复。
    private var savedResponders: [ObjectIdentifier: NSResponder] = [:]
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        // 这两个通知都在主线程发出，用 selector 形式避免跨隔离域传递 Notification。
        center.addObserver(
            self,
            selector: #selector(applicationDidResignActive),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(windowDidBecomeKey(_:)),
            name: NSWindow.didBecomeKeyNotification,
            object: nil
        )
    }

    @objc private func applicationDidResignActive() {
        for window in NSApp.windows {
            guard let content = window.contentView else { continue }
            // 自定义文本视图（URL 输入栏、请求体编辑器）是光标动画的主要来源，
            // 先让它放弃第一响应者，指示器会随之停止并在恢复焦点时重建。
            if let textView = window.firstResponder as? NSTextView, !textView.isFieldEditor {
                savedResponders[ObjectIdentifier(window)] = textView
                window.makeFirstResponder(nil)
            }
            // 兜底停掉窗口内所有文本视图的光标闪烁，包括系统搜索框的字段编辑器。
            for textView in Self.textViews(in: content) {
                textView.updateInsertionPointStateAndRestartTimer(false)
            }
        }
    }

    @objc private func windowDidBecomeKey(_ note: Notification) {
        guard let window = note.object as? NSWindow,
              let responder = savedResponders.removeValue(forKey: ObjectIdentifier(window)),
              let view = responder as? NSView,
              view.window === window
        else { return }
        // 恢复焦点后 AppKit 会重新启动光标闪烁，选择范围和光标位置保持不变。
        window.makeFirstResponder(responder)
    }

    private static func textViews(in view: NSView) -> [NSTextView] {
        var result: [NSTextView] = []
        if let textView = view as? NSTextView { result.append(textView) }
        for subview in view.subviews {
            result.append(contentsOf: textViews(in: subview))
        }
        return result
    }
}
