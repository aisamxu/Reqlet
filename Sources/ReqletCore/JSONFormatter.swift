import Foundation

public enum JSONFormatter {
    public static func isValid(_ text: String) -> Bool {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])) != nil
    }

    /// Re-indents valid JSON without reordering keys or touching values. Returns nil for invalid JSON.
    /// With `unescapeUnicode`, `\uXXXX` escapes inside strings (including surrogate pairs) become real
    /// characters; the raw view keeps them escaped.
    public static func prettyPrinted(_ text: String, indent: String = "  ", unescapeUnicode: Bool = false) -> String? {
        guard isValid(text) else { return nil }
        let formatted = reformat(Array(text.utf8), indent: Array(indent.utf8))
        return unescapeUnicode ? unescapingUnicode(in: formatted) : formatted
    }

    /// 把 JSON 字符串里的 `\uXXXX` 转义解码成实际字符（含 UTF-16 代理对，如 emoji）。
    /// 只处理字符串内部：`\\uXXXX` 是转义反斜杠 + 字面量，保持原样；其他转义（`\n` 等）也不动。
    public static func unescapingUnicode(in text: String) -> String {
        guard text.contains("\\u") else { return text }
        let bytes = Array(text.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var inString = false
        var i = 0

        func hexValue(_ byte: UInt8) -> UInt32? {
            switch byte {
            case 0x30...0x39: return UInt32(byte - 0x30)
            case 0x41...0x46: return UInt32(byte - 0x41 + 10)
            case 0x61...0x66: return UInt32(byte - 0x61 + 10)
            default: return nil
            }
        }

        /// 读取 index 处的 `\uXXXX`，返回 16 位码元；格式不完整时返回 nil。
        func readCodeUnit(at index: Int) -> UInt32? {
            guard index + 5 < bytes.count, bytes[index] == 0x5C, bytes[index + 1] == 0x75 else { return nil }
            var value: UInt32 = 0
            for offset in 2...5 {
                guard let digit = hexValue(bytes[index + offset]) else { return nil }
                value = value << 4 | digit
            }
            return value
        }

        while i < bytes.count {
            let byte = bytes[i]
            if !inString {
                if byte == 0x22 { inString = true }
                out.append(byte)
                i += 1
                continue
            }
            switch byte {
            case 0x22:
                inString = false
                out.append(byte)
                i += 1
            case 0x5C: // 反斜杠
                if let unit = readCodeUnit(at: i) {
                    if (0xD800...0xDBFF).contains(unit) {
                        // 高位代理：必须紧跟低位代理才能组成合法字符，否则保持原样。
                        if let low = readCodeUnit(at: i + 6), (0xDC00...0xDFFF).contains(low),
                           let scalar = Unicode.Scalar(0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)) {
                            out.append(contentsOf: String(scalar).utf8)
                            i += 12
                        } else {
                            out.append(contentsOf: bytes[i..<i + 6])
                            i += 6
                        }
                    } else if (0xDC00...0xDFFF).contains(unit) {
                        // 孤立低位代理无法单独显示，保持原样。
                        out.append(contentsOf: bytes[i..<i + 6])
                        i += 6
                    } else if let scalar = Unicode.Scalar(unit) {
                        out.append(contentsOf: String(scalar).utf8)
                        i += 6
                    } else {
                        out.append(contentsOf: bytes[i..<i + 6])
                        i += 6
                    }
                } else {
                    // 普通转义（如 \" \\ \n）或残缺的 \u：连同下一个字节原样复制。
                    out.append(byte)
                    if i + 1 < bytes.count {
                        out.append(bytes[i + 1])
                        i += 2
                    } else {
                        i += 1
                    }
                }
            default:
                out.append(byte)
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    private static func reformat(_ bytes: [UInt8], indent: [UInt8]) -> String {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count * 2)
        var level = 0
        var inString = false
        var escaped = false

        func newline() {
            out.append(0x0A)
            for _ in 0..<max(level, 0) { out.append(contentsOf: indent) }
        }

        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if inString {
                out.append(b)
                if escaped {
                    escaped = false
                } else if b == 0x5C {
                    escaped = true
                } else if b == 0x22 {
                    inString = false
                }
                i += 1
                continue
            }
            switch b {
            case 0x22:
                inString = true
                out.append(b)
            case 0x7B, 0x5B: // { [
                out.append(b)
                var j = i + 1
                while j < bytes.count, isWhitespace(bytes[j]) { j += 1 }
                let closer: UInt8 = b == 0x7B ? 0x7D : 0x5D
                if j < bytes.count, bytes[j] == closer {
                    out.append(closer)
                    i = j
                } else {
                    level += 1
                    newline()
                }
            case 0x7D, 0x5D: // } ]
                level -= 1
                newline()
                out.append(b)
            case 0x2C: // ,
                out.append(b)
                newline()
            case 0x3A: // :
                out.append(b)
                out.append(0x20)
            case _ where isWhitespace(b):
                break
            default:
                out.append(b)
            }
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }
}

public enum SyntaxKind: Sendable {
    case key, string, number, literal, punctuation, tag, attribute, comment
}

public struct SyntaxToken: Equatable, Sendable {
    public let kind: SyntaxKind
    public let range: NSRange
}

/// A forgiving tokenizer for syntax highlighting; works on partially-typed JSON too.
public enum JSONHighlighter {
    public static func tokens(in text: String) -> [SyntaxToken] {
        let units = Array(text.utf16)
        var tokens: [SyntaxToken] = []
        var i = 0

        func isSpace(_ u: UInt16) -> Bool { u == 0x20 || u == 0x09 || u == 0x0A || u == 0x0D }
        func isDigit(_ u: UInt16) -> Bool { u >= 0x30 && u <= 0x39 }
        func isLetter(_ u: UInt16) -> Bool { (u >= 0x61 && u <= 0x7A) || (u >= 0x41 && u <= 0x5A) }

        while i < units.count {
            let c = units[i]
            let start = i
            if c == 0x22 {
                i += 1
                while i < units.count {
                    if units[i] == 0x5C { i += 2; continue }
                    if units[i] == 0x22 { i += 1; break }
                    i += 1
                }
                let end = min(i, units.count)
                var j = end
                while j < units.count, isSpace(units[j]) { j += 1 }
                let kind: SyntaxKind = j < units.count && units[j] == 0x3A ? .key : .string
                tokens.append(SyntaxToken(kind: kind, range: NSRange(location: start, length: end - start)))
            } else if c == 0x2D || isDigit(c) {
                i += 1
                while i < units.count, isDigit(units[i]) || [0x2E, 0x65, 0x45, 0x2B, 0x2D].contains(units[i]) { i += 1 }
                tokens.append(SyntaxToken(kind: .number, range: NSRange(location: start, length: i - start)))
            } else if isLetter(c) {
                while i < units.count, isLetter(units[i]) { i += 1 }
                let word = String(decoding: units[start..<i], as: UTF16.self)
                if word == "true" || word == "false" || word == "null" {
                    tokens.append(SyntaxToken(kind: .literal, range: NSRange(location: start, length: i - start)))
                }
            } else if [0x7B, 0x7D, 0x5B, 0x5D, 0x2C, 0x3A].contains(c) {
                i += 1
                tokens.append(SyntaxToken(kind: .punctuation, range: NSRange(location: start, length: 1)))
            } else {
                i += 1
            }
        }
        return tokens
    }
}
