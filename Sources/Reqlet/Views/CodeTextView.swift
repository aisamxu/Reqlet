import AppKit
import ReqletCore
import SwiftUI

enum CodeLanguage {
    case plain, json, markup

    init(_ format: ResponseFormat) {
        switch format {
        case .json: self = .json
        case .xml, .html: self = .markup
        case .text, .binary: self = .plain
        }
    }
}

/// NSTextView wrapper: handles large bodies, has find (⌘F), and no smart-quote substitution.
struct CodeTextView: NSViewRepresentable {
    @Binding var text: String
    var isEditable: Bool
    var language: CodeLanguage
    /// Matches to highlight, and which one is current (scrolled into view).
    var searchRanges: [NSRange] = []
    var currentSearchIndex: Int?
    /// 请求体编辑器显示行号；响应区保持无行号。
    var showsLineNumbers: Bool = false

    static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    /// Above this size, skip highlighting to keep the UI responsive.
    static let highlightLimit = 1_000_000

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = CodeScrollView()
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        let textView = PairingTextView(frame: .zero)
        textView.isAutoPairingEnabled = isEditable && language == .json
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = []
        textView.textContainer?.containerSize = NSSize(
            width: scrollView.contentSize.width,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView

        textView.delegate = context.coordinator
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = Self.font
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        // Read-only views use the response search bar instead of the system find bar.
        textView.usesFindBar = isEditable
        textView.isIncrementalSearchingEnabled = isEditable
        textView.setAccessibilityLabel(isEditable ? "Request body" : "Response body")

        if showsLineNumbers {
            installLineNumberRuler(in: scrollView, textView: textView)
        }
        context.coordinator.apply(text, language: language, to: textView)
        context.coordinator.applySearch(searchRanges, current: currentSearchIndex, to: textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if showsLineNumbers, !(scrollView.verticalRulerView is LineNumberRulerView) {
            installLineNumberRuler(in: scrollView, textView: textView)
        } else if !showsLineNumbers, scrollView.verticalRulerView is LineNumberRulerView {
            scrollView.rulersVisible = false
            scrollView.verticalRulerView = nil
            scrollView.hasVerticalRuler = false
        }
        textView.isEditable = isEditable
        if let pairing = textView as? PairingTextView {
            // 只有可编辑的 JSON 请求体才做括号/引号自动配对。
            pairing.isAutoPairingEnabled = isEditable && language == .json
        }
        if textView.string != text || context.coordinator.language != language {
            context.coordinator.apply(text, language: language, to: textView)
            context.coordinator.applySearch(searchRanges, current: currentSearchIndex, to: textView)
        } else if context.coordinator.searchRanges != searchRanges || context.coordinator.currentSearchIndex != currentSearchIndex {
            context.coordinator.applySearch(searchRanges, current: currentSearchIndex, to: textView)
        }
    }

    private func installLineNumberRuler(in scrollView: NSScrollView, textView: NSTextView) {
        scrollView.hasVerticalRuler = true
        scrollView.hasHorizontalRuler = false
        scrollView.rulersVisible = true
        scrollView.verticalRulerView = LineNumberRulerView(scrollView: scrollView, textView: textView)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeTextView
        private(set) var language: CodeLanguage
        private(set) var searchRanges: [NSRange] = []
        private(set) var currentSearchIndex: Int?

        init(parent: CodeTextView) {
            self.parent = parent
            self.language = parent.language
        }

        func apply(_ text: String, language: CodeLanguage, to textView: NSTextView) {
            self.language = language
            textView.string = text
            // 程序化替换正文不会触发行号标尺的通知，显式让它重建行首索引。
            (textView.enclosingScrollView?.verticalRulerView as? LineNumberRulerView)?.invalidateLineNumbers()
            highlight(textView)
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            highlight(textView)
        }

        /// Marks search matches with a background colour and scrolls the current one into view.
        func applySearch(_ ranges: [NSRange], current: Int?, to textView: NSTextView) {
            searchRanges = ranges
            currentSearchIndex = current
            guard let storage = textView.textStorage else { return }
            let length = storage.length
            storage.beginEditing()
            storage.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: length))
            for (index, range) in ranges.enumerated() where NSMaxRange(range) <= length {
                let color = index == current ? Theme.searchCurrent : Theme.searchMatch
                storage.addAttribute(.backgroundColor, value: color, range: range)
            }
            storage.endEditing()
            if let current, ranges.indices.contains(current), NSMaxRange(ranges[current]) <= length {
                textView.scrollRangeToVisible(ranges[current])
                textView.showFindIndicator(for: ranges[current])
            }
        }

        private func highlight(_ textView: NSTextView) {
            guard let storage = textView.textStorage else { return }
            let full = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.setAttributes([.font: CodeTextView.font, .foregroundColor: NSColor.textColor], range: full)
            if storage.length <= CodeTextView.highlightLimit {
                let tokens: [SyntaxToken] = switch language {
                case .json: JSONHighlighter.tokens(in: storage.string)
                case .markup: MarkupHighlighter.tokens(in: storage.string)
                case .plain: []
                }
                for token in tokens {
                    storage.addAttribute(.foregroundColor, value: Self.color(for: token.kind), range: token.range)
                }
            }
            storage.endEditing()
            textView.typingAttributes = [.font: CodeTextView.font, .foregroundColor: NSColor.textColor]
        }

        private static func color(for kind: SyntaxKind) -> NSColor {
            switch kind {
            case .key: Theme.codeKey
            case .string: Theme.codeString
            case .number: Theme.codeNumber
            case .literal: Theme.codeLiteral
            case .punctuation: .secondaryLabelColor
            case .tag: Theme.codeTag
            case .attribute: Theme.codeAttribute
            case .comment: Theme.codeComment
            }
        }
    }
}

/// 手写 NSScrollView 承载文本视图：保证文档视图至少铺满可视区，
/// 文字变长时由 NSTextView 自行增高，而不是依赖 scrollableTextView 的默认尺寸。
private final class CodeScrollView: NSScrollView {
    override func layout() {
        super.layout()
        guard let textView = documentView as? NSTextView else { return }
        let visible = contentSize
        guard visible.width > 1, visible.height > 1 else { return }
        var frame = textView.frame
        var changed = false
        if abs(frame.width - visible.width) > 0.5 {
            frame.size.width = visible.width
            changed = true
        }
        if frame.height < visible.height {
            frame.size.height = visible.height
            changed = true
        }
        if changed { textView.frame = frame }
    }
}

/// JSON 编辑器用的文本视图：自动补全括号、方括号和引号。
/// 只在 isAutoPairingEnabled 为真时介入，响应正文和普通文本完全走系统行为。
final class PairingTextView: NSTextView {
    var isAutoPairingEnabled = false

    private static let pairs: [String: String] = ["{": "}", "[": "]", "\"": "\""]
    private static let closers: Set<String> = ["}", "]", "\""]

    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard isAutoPairingEnabled,
              !hasMarkedText(),
              let replacement = string as? String,
              replacement.count == 1
        else {
            super.insertText(string, replacementRange: replacementRange)
            return
        }

        let selection = selectedRange()
        let range = replacementRange.location == NSNotFound ? selection : replacementRange
        guard range == selection else {
            super.insertText(string, replacementRange: replacementRange)
            return
        }

        let text = self.string as NSString

        // 选中内容后输入开符号：用配对符号包住选区，光标仍选中中间内容。
        if selection.length > 0 {
            if let close = Self.pairs[replacement] {
                let selectedText = text.substring(with: selection)
                super.insertText(replacement + selectedText + close, replacementRange: selection)
                setSelectedRange(NSRange(location: selection.location + 1, length: selection.length))
            } else {
                super.insertText(string, replacementRange: selection)
            }
            return
        }

        // 右侧已经是同一个闭合符（例如输入 `}` 结束嵌套对象）时直接跳过。
        if Self.closers.contains(replacement),
           selection.location < text.length,
           text.substring(with: NSRange(location: selection.location, length: 1)) == replacement {
            setSelectedRange(NSRange(location: selection.location + 1, length: 0))
            return
        }

        guard let close = Self.pairs[replacement] else {
            super.insertText(string, replacementRange: range)
            return
        }

        // 一次插入一对，再把光标放回中间。
        super.insertText(replacement + close, replacementRange: range)
        setSelectedRange(NSRange(location: selection.location + 1, length: 0))
    }

    /// 光标位于空的 `{}` / `[]` / `""` 中间时，退格一次删掉整对。
    override func deleteBackward(_ sender: Any?) {
        guard isAutoPairingEnabled, !hasMarkedText() else {
            super.deleteBackward(sender)
            return
        }
        let selection = selectedRange()
        let text = string as NSString
        guard selection.length == 0,
              selection.location > 0,
              selection.location < text.length
        else {
            super.deleteBackward(sender)
            return
        }

        let before = text.substring(with: NSRange(location: selection.location - 1, length: 1))
        let after = text.substring(with: NSRange(location: selection.location, length: 1))
        guard let close = Self.pairs[before], close == after else {
            super.deleteBackward(sender)
            return
        }

        let range = NSRange(location: selection.location - 1, length: 2)
        super.insertText("", replacementRange: range)
        setSelectedRange(NSRange(location: selection.location - 1, length: 0))
    }
}
