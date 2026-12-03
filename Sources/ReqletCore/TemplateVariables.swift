import Foundation

/// URL / 文本里的一处 `{{name}}`。`range` 包含两侧大括号，便于替换整段。
public struct VariableReference: Hashable, Sendable {
    public let name: String
    public let range: Range<String.Index>

    public init(name: String, range: Range<String.Index>) {
        self.name = name
        self.range = range
    }
}

/// 正在输入的 `{{前缀`，用于 URL 栏补全。
public struct VariableCompletionContext: Equatable, Sendable {
    public let query: String
    /// 从 `{{` 到光标，补全时整段替换为 `{{name}}`。
    public let replaceRange: Range<String.Index>

    public init(query: String, replaceRange: Range<String.Index>) {
        self.query = query
        self.replaceRange = replaceRange
    }
}

public enum TemplateVariables {
    /// 按出现顺序返回所有合法的 `{{name}}`。未闭合、空名称和嵌套的 `{{` 会被忽略。
    public static func references(in text: String) -> [VariableReference] {
        var result: [VariableReference] = []
        var searchStart = text.startIndex
        while let open = text.range(of: "{{", range: searchStart..<text.endIndex) {
            guard let close = text.range(of: "}}", range: open.upperBound..<text.endIndex) else { break }
            let rawName = text[open.upperBound..<close.lowerBound]
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, !name.contains("{{") {
                result.append(VariableReference(name: name, range: open.lowerBound..<close.upperBound))
            }
            searchStart = close.upperBound
        }
        return result
    }

    /// 光标前是否有一段未闭合的 `{{...`。用于触发变量补全。
    public static func completionContext(in text: String, cursor: String.Index) -> VariableCompletionContext? {
        guard cursor <= text.endIndex else { return nil }
        let prefix = text[..<cursor]
        guard let open = prefix.range(of: "{{", options: .backwards) else { return nil }
        let query = prefix[open.upperBound...]
        // 已经闭合、跨行或出现新的括号时不再补全。
        guard query.range(of: "}}") == nil,
              query.range(of: "\n") == nil,
              query.range(of: "{{") == nil
        else { return nil }
        return VariableCompletionContext(
            query: query.trimmingCharacters(in: .whitespacesAndNewlines),
            replaceRange: open.lowerBound..<cursor
        )
    }

    /// 大小写不敏感的前缀/包含匹配，空 query 返回全部候选。
    public static func matchingNames(_ names: [String], query: String, limit: Int = 12) -> [String] {
        let sorted = names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Array(sorted.prefix(limit)) }
        let prefixMatches = sorted.filter { $0.lowercased().hasPrefix(trimmed.lowercased()) }
        let otherMatches = sorted.filter {
            !$0.lowercased().hasPrefix(trimmed.lowercased())
                && $0.lowercased().contains(trimmed.lowercased())
        }
        return Array((prefixMatches + otherMatches).prefix(limit))
    }
}
