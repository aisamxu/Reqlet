import AppKit

/// 请求体编辑器的行号标尺：只给逻辑行首编号，自动换行产生的续行不重复。
final class LineNumberRulerView: NSRulerView {
    private weak var textView: NSTextView?
    /// 每个逻辑行首的 UTF-16 偏移，文本变化后按需重建。
    private var lineStarts: [Int] = [0]
    private var cachedLength = -1

    private let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
    private let numberPadding: CGFloat = 8

    init(scrollView: NSScrollView, textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 30

        // 文本、滚动位置和文本视图尺寸变化都要重绘行号。
        NotificationCenter.default.addObserver(
            self, selector: #selector(textDidChange),
            name: NSText.didChangeNotification, object: textView
        )
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(invalidateDisplay),
            name: NSView.boundsDidChangeNotification, object: scrollView.contentView
        )
        textView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(invalidateDisplay),
            name: NSView.frameDidChangeNotification, object: textView
        )
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// 坐标系改成和 NSTextView 一致的“向下为正”，行号定位更直观。
    override var isFlipped: Bool { true }

    /// 程序化替换正文（切换请求/格式化）不会发 NSText.didChangeNotification，
    /// 需要由 Coordinator 显式通知重建行首索引。
    func invalidateLineNumbers() {
        cachedLength = -1
        needsDisplay = true
    }

    @objc private func textDidChange() {
        invalidateLineNumbers()
    }

    @objc private func invalidateDisplay() {
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer,
              let scrollView
        else { return }

        rebuildLineStartsIfNeeded(in: textView.string)

        let visibleRect = scrollView.contentView.bounds
        let containerOrigin = textView.textContainerOrigin
        let visibleInContainer = visibleRect.offsetBy(dx: -containerOrigin.x, dy: -containerOrigin.y)
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleInContainer, in: textContainer)

        let attributes: [NSAttributedString.Key: Any] = [
            .font: numberFont,
            .foregroundColor: NSColor.tertiaryLabelColor,
        ]

        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { fragmentRect, _, _, fragmentGlyphRange, _ in
            let characterIndex = layoutManager.characterIndexForGlyph(at: fragmentGlyphRange.location)
            guard let number = self.lineNumber(at: characterIndex) else { return }
            self.drawNumber(number, fragmentRect: fragmentRect, containerOrigin: containerOrigin, textView: textView, attributes: attributes)
        }

        // 文本为空或以换行结尾时，末尾的空行没有 glyph，单独补一个行号。
        let length = (textView.string as NSString).length
        let extraRect = layoutManager.extraLineFragmentRect
        if lineStarts.last == length, extraRect.height > 0, extraRect.minY.isFinite {
            let lineRect = convert(extraRect.offsetBy(dx: containerOrigin.x, dy: containerOrigin.y), from: textView)
            if lineRect.intersects(bounds) {
                drawNumber(text: "\(lineStarts.count)", atY: lineRect.minY, attributes: attributes)
            }
        }
    }

    private func drawNumber(
        _ number: Int,
        fragmentRect: NSRect,
        containerOrigin: NSPoint,
        textView: NSTextView,
        attributes: [NSAttributedString.Key: Any]
    ) {
        // fragmentRect 在文本容器坐标系，先移到 textView 坐标系，再转换到标尺坐标（含滚动偏移）。
        let lineRect = convert(fragmentRect.offsetBy(dx: containerOrigin.x, dy: containerOrigin.y), from: textView)
        drawNumber(text: "\(number)", atY: lineRect.minY, attributes: attributes)
    }

    private func drawNumber(text: String, atY y: CGFloat, attributes: [NSAttributedString.Key: Any]) {
        let string = text as NSString
        let size = string.size(withAttributes: attributes)
        let point = NSPoint(x: ruleThickness - size.width - numberPadding, y: y + 1)
        string.draw(at: point, withAttributes: attributes)
    }

    private func lineNumber(at characterIndex: Int) -> Int? {
        var low = 0
        var high = lineStarts.count - 1
        while low <= high {
            let mid = (low + high) / 2
            if lineStarts[mid] == characterIndex { return mid + 1 }
            if lineStarts[mid] < characterIndex { low = mid + 1 } else { high = mid - 1 }
        }
        return nil
    }

    private func rebuildLineStartsIfNeeded(in text: String) {
        let nsText = text as NSString
        guard nsText.length != cachedLength else { return }
        cachedLength = nsText.length

        var starts: [Int] = [0]
        var index = 0
        while index < nsText.length {
            let range = nsText.rangeOfCharacter(
                from: .newlines, options: [],
                range: NSRange(location: index, length: nsText.length - index)
            )
            guard range.location != NSNotFound else { break }
            var next = range.location + 1
            // CRLF 只算一次换行。
            if nsText.character(at: range.location) == 13,
               next < nsText.length,
               nsText.character(at: next) == 10 {
                next += 1
            }
            starts.append(next)
            index = next
        }
        lineStarts = starts
        updateThickness()
    }

    private func updateThickness() {
        let digits = max(1, String(max(lineStarts.count, 1)).count)
        let thickness = max(28, min(CGFloat(digits) * 7 + 14, 64))
        guard abs(ruleThickness - thickness) > 0.5 else { return }
        ruleThickness = thickness
    }
}
