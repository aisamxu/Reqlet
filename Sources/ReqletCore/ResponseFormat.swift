import Foundation

public enum ResponseFormat: String, Sendable {
    case json, xml, html, text, binary

    public var title: String {
        switch self {
        case .json: "JSON"
        case .xml: "XML"
        case .html: "HTML"
        case .text: "Text"
        case .binary: "Binary"
        }
    }

    /// Whether this format has a pretty view distinct from raw.
    public var isFormattable: Bool {
        self == .json || self == .xml || self == .html
    }

    /// File extension for a saved body.
    public var fileExtension: String {
        switch self {
        case .json: "json"
        case .xml: "xml"
        case .html: "html"
        case .text: "txt"
        case .binary: "bin"
        }
    }

    /// Name to suggest when saving a body: the URL's last path segment (without its extension),
    /// or "response" when the URL has none, plus this format's extension.
    public func suggestedFileName(for url: URL?) -> String {
        let segment = url.map { $0.deletingPathExtension().lastPathComponent } ?? ""
        let cleaned = segment
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        let base = cleaned.isEmpty || cleaned == "/" ? "response" : cleaned
        return "\(base).\(fileExtension)"
    }

    /// Picks the format from the Content-Type header, falling back to sniffing the body.
    public static func detect(contentType: String?, text: String?) -> ResponseFormat {
        guard let text else { return .binary }
        if let type = contentType?.lowercased() {
            if type.contains("json") { return .json }
            if type.contains("html") { return .html }
            if type.contains("xml") { return .xml }
        }
        let head = text.drop { $0.isWhitespace }.prefix(64).lowercased()
        if head.hasPrefix("{") || head.hasPrefix("["), JSONFormatter.isValid(text) { return .json }
        if head.hasPrefix("<!doctype html") || head.hasPrefix("<html") { return .html }
        if head.hasPrefix("<?xml") { return .xml }
        return .text
    }

    /// Returns a re-indented version of `text`, or nil if it can't be parsed as this format.
    public func prettyPrinted(_ text: String) -> String? {
        switch self {
        case .json:
            // 响应展示把 `\uXXXX` 转成中文/emoji，和 Bruno 的 Pretty 一致；Raw 仍是原文。
            return JSONFormatter.prettyPrinted(text, unescapeUnicode: true)
        case .xml:
            // 带 DTD/实体声明的文档不交给 XMLDocument：否则外部实体（XXE）会被读取、
            // 内部实体（billion laughs）会指数展开。只做我们自己的缩进，内容保持原样。
            let containsDTD = text.range(of: "<!DOCTYPE", options: .caseInsensitive) != nil
                || text.range(of: "<!ENTITY", options: .caseInsensitive) != nil
            if !containsDTD {
                // Validate with the XML parser, but format ourselves so content isn't rewritten.
                guard (try? XMLDocument(xmlString: text, options: [.nodeLoadExternalEntitiesNever])) != nil else { return nil }
            }
            return MarkupFormatter.prettyPrinted(text, isHTML: false)
        case .html:
            // Real-world HTML is rarely well-formed, so it's never rejected.
            return MarkupFormatter.prettyPrinted(text, isHTML: true)
        case .text, .binary:
            return nil
        }
    }
}
