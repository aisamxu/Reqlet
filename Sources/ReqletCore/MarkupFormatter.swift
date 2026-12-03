import Foundation

/// Re-indents XML/HTML by changing only the whitespace between tags.
/// Tag text, attributes, entities and the contents of script/style/pre/textarea are kept verbatim.
public enum MarkupFormatter {
    private static let voidElements: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr",
    ]
    private static let rawTextElements: Set<String> = ["script", "style", "pre", "textarea"]

    /// 缩进层级封顶，避免深层嵌套生成超长行；层级本身继续计数，闭合标签仍能对齐。
    private static let maxIndentLevel = 64
    /// 超大输入直接返回原文，避免 token 数组和输出耗尽内存。
    private static let maxInputBytes = 8 * 1024 * 1024

    // 预先转成 UTF-16 常量：原实现每次 hasPrefix 都构造一次数组，在文本扫描中是 O(n²)。
    private static let commentOpen = Array("<!--".utf16)
    private static let commentClose = Array("-->".utf16)
    private static let cdataOpen = Array("<![CDATA[".utf16)
    private static let cdataClose = Array("]]>".utf16)

    private enum Token {
        case open(text: String, name: String, selfClosing: Bool)
        case close(text: String, name: String)
        case other(String)  // comment, CDATA, doctype, processing instruction
        case text(String)
        case raw(String)    // a whole raw-text element, kept as-is
    }

    public static func prettyPrinted(
        _ markup: String,
        isHTML: Bool,
        indent: String = "  ",
        maxOutputBytes: Int = 8 * 1024 * 1024,
        maxLines: Int = 200_000
    ) -> String {
        guard markup.utf8.count <= maxInputBytes else { return markup }

        let tokens = tokenize(Array(markup.utf16), isHTML: isHTML)
        var lines: [String] = []
        var level = 0
        var index = 0
        var outputBytes = 0

        /// 超出行数/字节上限时返回 false，调用方整体退回原始文本。
        /// 这样 Pretty 仍然可用（显示未格式化的原文），不会被当成解析失败。
        func emit(_ text: String) -> Bool {
            guard lines.count < maxLines else { return false }
            let line = String(repeating: indent, count: min(max(level, 0), maxIndentLevel)) + text
            outputBytes += line.utf8.count + 1
            guard outputBytes <= maxOutputBytes else { return false }
            lines.append(line)
            return true
        }

        while index < tokens.count {
            switch tokens[index] {
            case let .open(text, name, selfClosing):
                let isVoid = isHTML && voidElements.contains(name.lowercased())
                if selfClosing || isVoid {
                    guard emit(text) else { return markup }
                } else if index + 2 < tokens.count,
                          case let .text(inner) = tokens[index + 1],
                          case let .close(closeText, closeName) = tokens[index + 2],
                          closeName.caseInsensitiveCompare(name) == .orderedSame,
                          !inner.contains("\n"), inner.count <= 100 {
                    // Short text-only element stays on one line: <p>Hello</p>
                    guard emit(text + inner + closeText) else { return markup }
                    index += 2
                } else {
                    guard emit(text) else { return markup }
                    level += 1
                }
            case let .close(text, _):
                level -= 1
                guard emit(text) else { return markup }
            case let .other(text), let .raw(text):
                guard emit(text) else { return markup }
            case let .text(text):
                for line in text.split(separator: "\n") {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty {
                        guard emit(trimmed) else { return markup }
                    }
                }
            }
            index += 1
        }
        return lines.joined(separator: "\n")
    }

    private static func tokenize(_ u: [UInt16], isHTML: Bool) -> [Token] {
        var tokens: [Token] = []
        var i = 0

        func string(_ range: Range<Int>) -> String { String(decoding: u[range], as: UTF16.self) }
        func matches(_ pattern: [UInt16], at index: Int, caseInsensitive: Bool = false) -> Bool {
            guard index >= 0, index + pattern.count <= u.count else { return false }
            for k in 0..<pattern.count {
                var a = u[index + k]
                if caseInsensitive, a >= 0x41, a <= 0x5A { a += 0x20 }
                if a != pattern[k] { return false }
            }
            return true
        }
        func find(_ pattern: [UInt16], from index: Int, caseInsensitive: Bool = false) -> Int? {
            var j = index
            while j + pattern.count <= u.count {
                if matches(pattern, at: j, caseInsensitive: caseInsensitive) { return j }
                j += 1
            }
            return nil
        }
        func isTagStart(_ index: Int) -> Bool {
            guard index + 1 < u.count, u[index] == 0x3C else { return false }
            let c = u[index + 1]
            return (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || c == 0x2F || c == 0x21 || c == 0x3F
        }
        /// End of a tag (index after `>`), skipping `>` inside quoted attribute values.
        func tagEnd(from index: Int) -> Int {
            var j = index
            var quote: UInt16?
            while j < u.count {
                let c = u[j]
                if let q = quote {
                    if c == q { quote = nil }
                } else if c == 0x22 || c == 0x27 {
                    quote = c
                } else if c == 0x3E {
                    return j + 1
                }
                j += 1
            }
            return u.count
        }
        func tagName(in range: Range<Int>) -> String {
            var j = range.lowerBound + 1
            if j < range.upperBound, u[j] == 0x2F { j += 1 }
            let start = j
            while j < range.upperBound {
                let c = u[j]
                if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x2F || c == 0x3E { break }
                j += 1
            }
            return string(start..<j)
        }

        while i < u.count {
            if matches(commentOpen, at: i) {
                let end = find(commentClose, from: i + 4).map { $0 + 3 } ?? u.count
                tokens.append(.other(string(i..<end)))
                i = end
            } else if matches(cdataOpen, at: i) {
                let end = find(cdataClose, from: i + 9).map { $0 + 3 } ?? u.count
                tokens.append(.other(string(i..<end)))
                i = end
            } else if isTagStart(i) {
                let end = tagEnd(from: i)
                let text = string(i..<end)
                let second = u[i + 1]
                if second == 0x21 || second == 0x3F {
                    tokens.append(.other(text))
                } else if second == 0x2F {
                    tokens.append(.close(text: text, name: tagName(in: i..<end)))
                } else {
                    let name = tagName(in: i..<end)
                    let selfClosing = text.hasSuffix("/>")
                    if isHTML, !selfClosing, rawTextElements.contains(name.lowercased()),
                       let closeStart = find(Array(("</" + name.lowercased()).utf16), from: end, caseInsensitive: true) {
                        let closeEnd = tagEnd(from: closeStart)
                        tokens.append(.raw(string(i..<closeEnd)))
                        i = closeEnd
                        continue
                    }
                    tokens.append(.open(text: text, name: name, selfClosing: selfClosing))
                }
                i = end
            } else {
                var j = i + 1
                while j < u.count, !isTagStart(j), !matches(commentOpen, at: j) { j += 1 }
                let text = string(i..<j).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { tokens.append(.text(text)) }
                i = j
            }
        }
        return tokens
    }
}
