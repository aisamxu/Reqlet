import AppKit
import ReqletCore
import SwiftUI

/// 环境变量在 URL 栏里的显示信息；secret 的值已经替换成掩码。
struct VariableDisplay: Equatable {
    let value: String
    let isSecret: Bool
}

/// 单行 URL 编辑器：高亮 `{{变量}}`、输入 `{{` 时补全、悬停查看变量值。
/// 基于 NSTextView，以便在文本内部着色并处理 Tab / 方向键。
struct VariableURLField: NSViewRepresentable {
    @Binding var text: String
    var variables: [String: VariableDisplay]
    /// 新建的空请求首次出现时自动聚焦。
    var autoFocus: Bool
    var onSubmit: () -> Void
    var onFocusChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = URLScrollView()
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay

        // 初始 frame 不能是零：documentView 高度为 0 时 NSTextView 不绘制任何文字。
        let textView = HoverTextView(frame: NSRect(x: 0, y: 0, width: 1, height: 22))
        textView.delegate = context.coordinator
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.textColor = .textColor
        textView.textContainerInset = NSSize(width: 0, height: 3)
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = true
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 22)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 22)
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 22)
        textView.textContainer?.lineFragmentPadding = 0
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.usesFindBar = false
        textView.setAccessibilityLabel("URL")
        textView.focusOnAppear = autoFocus && text.isEmpty
        textView.onHoverIndex = { [weak textView, weak coordinator = context.coordinator] index in
            guard let textView else { return }
            coordinator?.hover(at: index, in: textView)
        }
        scrollView.documentView = textView

        context.coordinator.textView = textView
        context.coordinator.apply(text, to: textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? HoverTextView else { return }
        context.coordinator.parent = self
        context.coordinator.textView = textView
        if textView.string != text {
            context.coordinator.apply(text, to: textView)
        } else {
            context.coordinator.refreshHighlightIfNeeded()
        }
        // SwiftUI 改变宽度后，documentView 需要重新铺满可视区；否则文字可能落在裁剪区外。
        (scrollView as? URLScrollView)?.syncDocumentSize()
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        VariableCompletionPanel.shared.hide()
        VariableInfoPanel.shared.hide()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: VariableURLField
        weak var textView: HoverTextView?
        private var completionContext: VariableCompletionContext?
        /// 生成 completionContext 时用的文本副本；String.Index 不能跨副本转换。
        private var completionText = ""
        private var completionNames: [String] = []
        private var completionIndex = 0
        private var definedNames: Set<String> = []
        /// 文本未变时复用上次的变量解析结果。鼠标每次移动都会查询悬停位置，
        /// 不缓存的话同一行 URL 会被反复扫描。
        private var referenceCache: (text: String, references: [VariableReference])?

        init(_ parent: VariableURLField) {
            self.parent = parent
        }

        private func references(in text: String) -> [VariableReference] {
            if let referenceCache, referenceCache.text == text {
                return referenceCache.references
            }
            let references = TemplateVariables.references(in: text)
            referenceCache = (text, references)
            return references
        }

        // MARK: 文本同步与高亮

        func apply(_ text: String, to textView: HoverTextView) {
            if textView.string != text {
                textView.string = text
            }
            highlight(textView)
            updateCompletion(for: textView)
        }

        func refreshHighlightIfNeeded() {
            guard let textView else { return }
            if definedNames != Set(parent.variables.keys) {
                highlight(textView)
            }
        }

        private func highlight(_ textView: NSTextView) {
            guard let storage = textView.textStorage else { return }
            let full = NSRange(location: 0, length: storage.length)
            let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
            storage.beginEditing()
            storage.setAttributes([.font: font, .foregroundColor: NSColor.textColor], range: full)
            let text = storage.string
            definedNames = Set(parent.variables.keys)
            for reference in references(in: text) {
                let range = NSRange(reference.range, in: text)
                // 未定义的变量用橙色提示，已定义的用绿色。
                let color = parent.variables[reference.name] == nil ? NSColor(Theme.post) : NSColor(Theme.success)
                storage.addAttribute(.foregroundColor, value: color, range: range)
            }
            storage.endEditing()
            textView.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
        }

        // MARK: NSTextViewDelegate

        func textDidBeginEditing(_ notification: Notification) {
            parent.onFocusChange(true)
        }

        func textDidEndEditing(_ notification: Notification) {
            parent.onFocusChange(false)
            hideCompletion()
            VariableInfoPanel.shared.hide()
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? HoverTextView else { return }
            parent.text = textView.string
            highlight(textView)
            VariableInfoPanel.shared.hide()
            updateCompletion(for: textView)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? HoverTextView else { return }
            updateCompletion(for: textView)
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.insertTab(_:)):
                return completeSelected(in: textView)
            case #selector(NSResponder.moveUp(_:)):
                return moveCompletion(-1, in: textView)
            case #selector(NSResponder.moveDown(_:)):
                return moveCompletion(1, in: textView)
            case #selector(NSResponder.cancelOperation(_:)):
                guard completionContext != nil else { return false }
                hideCompletion()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                hideCompletion()
                parent.onSubmit()
                return true
            default:
                return false
            }
        }

        // MARK: 补全

        /// 光标前是未闭合的 `{{...` 时显示候选，并在 Tab / 上下键中处理选择。
        private func updateCompletion(for textView: NSTextView) {
            let text = textView.string
            let selection = textView.selectedRange()
            guard textView.window?.firstResponder === textView,
                  selection.length == 0,
                  let cursor = Range(NSRange(location: selection.location, length: 0), in: text)?.lowerBound,
                  let context = TemplateVariables.completionContext(in: text, cursor: cursor)
            else {
                hideCompletion()
                return
            }

            let names = TemplateVariables.matchingNames(Array(parent.variables.keys), query: context.query, limit: 8)
            guard !names.isEmpty else {
                hideCompletion()
                return
            }
            if completionContext?.query != context.query || completionNames != names {
                completionIndex = 0
            }
            completionContext = context
            completionText = text
            completionNames = names
            VariableInfoPanel.shared.hide()
            VariableCompletionPanel.shared.show(names: names, selected: completionIndex, for: textView)
        }

        private func moveCompletion(_ delta: Int, in textView: NSTextView) -> Bool {
            guard completionContext != nil, !completionNames.isEmpty else { return false }
            completionIndex = (completionIndex + delta + completionNames.count) % completionNames.count
            VariableCompletionPanel.shared.show(names: completionNames, selected: completionIndex, for: textView)
            return true
        }

        private func completeSelected(in textView: NSTextView) -> Bool {
            guard let context = completionContext,
                  completionNames.indices.contains(completionIndex)
            else { return false }
            let replacement = "{{\(completionNames[completionIndex])}}"
            let nsRange = NSRange(context.replaceRange, in: completionText)
            textView.insertText(replacement, replacementRange: nsRange)
            textView.setSelectedRange(NSRange(location: nsRange.location + (replacement as NSString).length, length: 0))
            hideCompletion()
            return true
        }

        private func hideCompletion() {
            completionContext = nil
            completionText = ""
            completionNames = []
            completionIndex = 0
            VariableCompletionPanel.shared.hide()
        }

        // MARK: 悬停

        func hover(at index: Int?, in textView: HoverTextView) {
            guard let index, completionContext == nil else {
                VariableInfoPanel.shared.hide()
                return
            }
            let text = textView.string
            guard index >= 0, index <= text.utf16.count else {
                VariableInfoPanel.shared.hide()
                return
            }
            let cursor = text.utf16.index(text.utf16.startIndex, offsetBy: index)
            guard let reference = references(in: text).first(where: { $0.range.contains(cursor) }) else {
                VariableInfoPanel.shared.hide()
                return
            }
            let display = parent.variables[reference.name]
            let info = VariableHoverInfo(
                name: reference.name,
                value: display?.value ?? "Not defined in the active environment",
                isSecret: display?.isSecret ?? false,
                isDefined: display != nil
            )
            VariableInfoPanel.shared.show(info, at: NSRange(reference.range, in: text), in: textView)
        }
    }
}

/// 单行横向滚动容器：保证 documentView 始终至少铺满可视区、高度固定为 22，
/// 内容更长时让 NSTextView 自行横向增长。
private final class URLScrollView: NSScrollView {
    override func layout() {
        super.layout()
        syncDocumentSize()
    }

    /// 同步文档视图尺寸；只在尺寸真的变化时写回，避免触发布局循环。
    func syncDocumentSize() {
        guard let textView = documentView as? NSTextView else { return }
        let visible = contentSize
        guard visible.width > 1 else { return }

        var frame = textView.frame
        var changed = false
        if abs(frame.height - 22) > 0.5 {
            frame.size.height = 22
            changed = true
        }
        if frame.width < visible.width {
            frame.size.width = visible.width
            changed = true
        }
        if changed { textView.frame = frame }
    }
}

/// 接收鼠标移动，用来判断指针是否落在某个 `{{变量}}` 上。
final class HoverTextView: NSTextView {
    var focusOnAppear = false
    var onHoverIndex: ((Int?) -> Void)?
    private var trackingArea: NSTrackingArea?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // 不在这里设置 window?.acceptsMouseMovedEvents = true：该开关是窗口级的，
        // 会让指针在窗口任意位置移动都产生 mouseMoved 事件，实测把鼠标悬停时的
        // CPU 从约 7% 抬到约 13%。变量悬停依赖的 NSTrackingArea 已注册 .mouseMoved，
        // 不打开这个开关也能正常收到事件。
        if focusOnAppear, let window {
            focusOnAppear = false
            window.makeFirstResponder(self)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    /// 上一次回调的字符索引。指针在同一字符内移动时无需重复更新悬停提示。
    private var lastHoverIndex: Int?

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        // 指针重新进入时强制刷新一次，避免沿用离开前的索引而漏掉提示。
        lastHoverIndex = nil
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        guard index != lastHoverIndex else { return }
        lastHoverIndex = index
        onHoverIndex?(index)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        lastHoverIndex = nil
        onHoverIndex?(nil)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            lastHoverIndex = nil
            onHoverIndex?(nil)
        }
    }
}

/// 悬停卡片的数据；secret 值在进入这里之前已掩码。
struct VariableHoverInfo: Equatable {
    var name: String = ""
    var value: String = ""
    var isSecret = false
    var isDefined = true
}

/// 与 Tooltip 相同的浮动面板模式，但内容更宽，并且跟随变量位置。
@MainActor
private final class VariableInfoPanel {
    static let shared = VariableInfoPanel()

    private let panel: NSPanel
    private let host: NSHostingView<VariableHoverCard>
    /// 上次展示的内容与字符范围；同一变量上的连续鼠标移动直接复用布局。
    private var lastInfo: VariableHoverInfo?
    private var lastRange: NSRange?
    private var lastSize: NSSize?

    private init() {
        host = NSHostingView(rootView: VariableHoverCard(info: VariableHoverInfo()))
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.contentView = host
    }

    func show(_ info: VariableHoverInfo, at range: NSRange, in textView: NSTextView) {
        guard let window = textView.window, window.isVisible else { return }
        let appearance = window.effectiveAppearance
        let anchor = textView.firstRect(forCharacterRange: NSRange(location: range.location, length: 0), actualRange: nil)
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? .infinite

        // 同一变量、相同内容且面板可见时，卡片尺寸不变；只在窗口移动或滚动
        // 让锚点变化时同步位置，避免鼠标每移动一帧都重设内容并重新布局。
        if panel.isVisible, info == lastInfo, range == lastRange, let size = lastSize {
            panel.appearance = appearance
            let origin = Self.origin(anchor: anchor, size: size, screen: screen)
            if abs(origin.x - panel.frame.origin.x) > 0.5 || abs(origin.y - panel.frame.origin.y) > 0.5 {
                panel.setFrame(NSRect(origin: origin, size: size), display: true)
            }
            return
        }

        host.rootView = VariableHoverCard(info: info)
        let size = host.fittingSize
        panel.appearance = appearance
        let origin = Self.origin(anchor: anchor, size: size, screen: screen)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFront(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 1
            }
        }
        lastInfo = info
        lastRange = range
        lastSize = size
    }

    private static func origin(anchor: NSRect, size: NSSize, screen: NSRect) -> NSPoint {
        var origin = NSPoint(x: anchor.minX, y: anchor.minY - 6 - size.height)
        if origin.y < screen.minY { origin.y = anchor.maxY + 6 }
        origin.x = min(max(origin.x, screen.minX + 4), screen.maxX - size.width - 4)
        return origin
    }

    func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
    }
}

/// 补全列表；只响应键盘（Tab / ↑ / ↓ / Esc），不抢走 URL 栏焦点。
@MainActor
private final class VariableCompletionPanel {
    static let shared = VariableCompletionPanel()

    private let panel: NSPanel
    private let host: NSHostingView<VariableCompletionList>

    private init() {
        host = NSHostingView(rootView: VariableCompletionList(names: [], selected: 0))
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.contentView = host
    }

    func show(names: [String], selected: Int, for textView: NSTextView) {
        guard let window = textView.window, window.isVisible else { return }
        host.rootView = VariableCompletionList(names: names, selected: selected)
        let size = host.fittingSize
        panel.appearance = window.effectiveAppearance
        let caret = textView.firstRect(
            forCharacterRange: NSRange(location: textView.selectedRange().location, length: 0),
            actualRange: nil
        )
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? .infinite

        var origin = NSPoint(x: caret.minX, y: caret.minY - 6 - size.height)
        if origin.y < screen.minY { origin.y = caret.maxY + 6 }
        origin.x = min(max(origin.x, screen.minX + 4), screen.maxX - size.width - 4)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFront(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.1
                panel.animator().alphaValue = 1
            }
        }
    }

    func hide() {
        panel.orderOut(nil)
    }
}

private struct VariableCompletionList: View {
    let names: [String]
    let selected: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                HStack(spacing: 6) {
                    Image(systemName: "curlybraces")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Text(name)
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    if index == selected {
                        Text("Tab")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(index == selected ? Color.accentColor.opacity(0.14) : Color.clear)
            }
        }
        .padding(.vertical, 4)
        .frame(width: 240)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12))
        )
    }
}

private struct VariableHoverCard: View {
    let info: VariableHoverInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: info.isDefined ? "curlybraces" : "exclamationmark.triangle.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(info.isDefined ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.post))
                Text("{{\(info.name)}}")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                if info.isDefined {
                    Text("Environment")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }
            Text(info.isSecret && info.isDefined ? "Secret · value hidden" : info.value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(info.isDefined ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.post))
                .lineLimit(4)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(width: 260, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12))
        )
    }
}
