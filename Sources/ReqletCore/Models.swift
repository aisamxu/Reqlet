import Foundation

public struct HTTPMethod: RawRepresentable, Hashable, Codable, Sendable, Identifiable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue.uppercased()
    }

    public var id: String { rawValue }

    public static let get = HTTPMethod(rawValue: "GET")
    public static let post = HTTPMethod(rawValue: "POST")
    public static let put = HTTPMethod(rawValue: "PUT")
    public static let patch = HTTPMethod(rawValue: "PATCH")
    public static let delete = HTTPMethod(rawValue: "DELETE")
    public static let head = HTTPMethod(rawValue: "HEAD")
    public static let options = HTTPMethod(rawValue: "OPTIONS")

    public static let common: [HTTPMethod] = [.get, .post, .put, .patch, .delete, .head, .options]
}

public struct KeyValue: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var isEnabled: Bool
    public var key: String
    public var value: String

    public init(_ key: String = "", _ value: String = "", isEnabled: Bool = true, id: UUID = UUID()) {
        self.id = id
        self.isEnabled = isEnabled
        self.key = key
        self.value = value
    }
}

public enum BodyKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case none, json, xml, text, sparql, form, multipart, file
    public var id: String { rawValue }
}

/// Multipart/form-data 中的一行。`value` 在文本行是文本内容，在文件行是本地文件路径。
public struct MultipartField: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var isEnabled: Bool
    public var name: String
    public var value: String
    public var isFile: Bool

    public init(
        id: UUID = UUID(),
        isEnabled: Bool = true,
        name: String = "",
        value: String = "",
        isFile: Bool = false
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.name = name
        self.value = value
        self.isFile = isFile
    }
}

public enum BodyBuildError: Error, Equatable, LocalizedError {
    case missingFile(path: String)
    case unreadableFile(path: String)
    case fileTooLarge(path: String, limit: Int)

    public var errorDescription: String? {
        switch self {
        case .missingFile(let path):
            "File not found: \(path)"
        case .unreadableFile(let path):
            "Couldn't read the file: \(path)"
        case .fileTooLarge(let path, let limit):
            "\(path) is larger than \(limit / 1024 / 1024) MiB."
        }
    }
}

public struct RequestSpec: Hashable, Codable, Sendable {
    public var method: HTTPMethod
    /// Full URL including the query string built from enabled params.
    public var url: String
    /// All query params, including disabled ones (which are not in `url`).
    public var params: [KeyValue]
    public var headers: [KeyValue]
    public var bodyKind: BodyKind
    public var bodyText: String
    public var formFields: [KeyValue]
    /// Cookies set on this request (the Cookies tab), sent in the Cookie header.
    public var cookies: [KeyValue]
    /// Multipart/form-data rows. Text rows use `value`, file rows store a local path there.
    public var multipartFields: [MultipartField]
    /// File/Binary body: local path, read only when the request is sent.
    public var bodyFilePath: String

    public init(
        method: HTTPMethod = .get,
        url: String = "",
        params: [KeyValue] = [],
        headers: [KeyValue] = [],
        bodyKind: BodyKind = .none,
        bodyText: String = "",
        formFields: [KeyValue] = [],
        cookies: [KeyValue] = [],
        multipartFields: [MultipartField] = [],
        bodyFilePath: String = ""
    ) {
        self.method = method
        self.url = url
        self.params = params
        self.headers = headers
        self.bodyKind = bodyKind
        self.bodyText = bodyText
        self.formFields = formFields
        self.cookies = cookies
        self.multipartFields = multipartFields
        self.bodyFilePath = bodyFilePath
    }

    /// Update the URL and re-derive params from its query, keeping disabled params.
    public mutating func setURL(_ newURL: String) {
        url = newURL
        params = URLQuery.params(from: newURL) + params.filter { !$0.isEnabled }
    }

    /// Update params and rebuild the URL's query string from the enabled ones.
    public mutating func setParams(_ newParams: [KeyValue]) {
        params = newParams
        url = URLQuery.replacingQuery(in: url, with: newParams)
    }

    /// The request's own cookies: those in Cookie headers, then the Cookies tab.
    /// A later cookie replaces an earlier one with the same name.
    public var requestCookies: [CookiePair] {
        let fromHeaders = headers
            .filter { $0.isEnabled && $0.key.trimmed.caseInsensitiveCompare("Cookie") == .orderedSame }
            .flatMap { CookiePair.parse($0.value) }
        let fromTab = cookies
            .filter { $0.isEnabled && !$0.key.trimmed.isEmpty }
            .map { CookiePair(name: $0.key.trimmed, value: $0.value) }
        return CookiePair.merged(fromHeaders + fromTab)
    }

    public var enabledHeaders: [KeyValue] {
        headers.filter { $0.isEnabled && !$0.key.trimmed.isEmpty }
    }

    /// 文本类 body（multipart/file 需要走 `preparedBody`）。主要用于 cURL 导出和测试。
    public var encodedBody: String? {
        switch bodyKind {
        case .none, .multipart, .file:
            return nil
        case .json, .xml, .text, .sparql:
            return bodyText.isEmpty ? nil : bodyText
        case .form:
            let encoded = URLQuery.encodeForm(formFields)
            return encoded.isEmpty ? nil : encoded
        }
    }

    /// 是否会实际发送 body。用于决定是否补 Content-Type、cURL 是否带数据。
    public var hasBody: Bool {
        switch bodyKind {
        case .none:
            return false
        case .json, .xml, .text, .sparql:
            return !bodyText.isEmpty
        case .form:
            return !URLQuery.encodeForm(formFields).isEmpty
        case .multipart:
            return multipartFields.contains {
                $0.isEnabled && !$0.name.trimmed.isEmpty && (!$0.isFile || !$0.value.trimmed.isEmpty)
            }
        case .file:
            return !bodyFilePath.trimmed.isEmpty
        }
    }

    /// 不传 boundary 时 multipart 返回 nil：调用方必须用 `contentType(boundary:)` 生成与 body 一致的头部。
    public var defaultContentType: String? { contentType(boundary: nil) }

    public func contentType(boundary: String?) -> String? {
        switch bodyKind {
        case .none: nil
        case .json: "application/json"
        case .xml: "application/xml"
        case .text: "text/plain; charset=utf-8"
        case .sparql: "application/sparql-query"
        case .form: "application/x-www-form-urlencoded"
        case .multipart: boundary.map { "multipart/form-data; boundary=\($0)" }
        case .file: "application/octet-stream"
        }
    }

    /// Headers that will actually be sent, including an implicit Content-Type for the body.
    /// multipart 的 Content-Type 由 HTTPClient 按实际 boundary 补上，避免与 curl 自动 boundary 冲突。
    public var effectiveHeaders: [(name: String, value: String)] {
        var result = enabledHeaders.map { (name: $0.key.trimmed, value: $0.value) }
        let hasContentType = result.contains { $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame }
        if hasBody, !hasContentType, let contentType = defaultContentType {
            result.append((name: "Content-Type", value: contentType))
        }
        return result
    }

    /// Same request content, ignoring the internal ids of params, headers, form and multipart rows.
    public func hasSameContent(as other: RequestSpec) -> Bool {
        func rows(_ items: [KeyValue]) -> [String] { items.map { "\($0.isEnabled)\u{1}\($0.key)\u{1}\($0.value)" } }
        func multipartRows(_ items: [MultipartField]) -> [String] {
            items.map { "\($0.isEnabled)\u{1}\($0.name)\u{1}\($0.value)\u{1}\($0.isFile)" }
        }
        return method == other.method && url == other.url && bodyKind == other.bodyKind && bodyText == other.bodyText
            && bodyFilePath == other.bodyFilePath
            && rows(params) == rows(other.params) && rows(headers) == rows(other.headers)
            && rows(formFields) == rows(other.formFields) && rows(cookies) == rows(other.cookies)
            && multipartRows(multipartFields) == multipartRows(other.multipartFields)
    }

    // MARK: Body encoding

    public struct PreparedBody {
        public let data: Data
        public let contentType: String?

        public init(data: Data, contentType: String?) {
            self.data = data
            self.contentType = contentType
        }
    }

    /// 文件上传上限：发送时一次性读入内存，超过这个大小直接拒绝。
    public static let maxFileBytes = 50 * 1024 * 1024

    /// 生成真正发给 URLSession 的字节。文件只在发送时读取，导入/保存时只保留路径。
    public func preparedBody(boundary: String) throws -> PreparedBody? {
        switch bodyKind {
        case .none:
            return nil
        case .json, .xml, .text, .sparql:
            guard !bodyText.isEmpty else { return nil }
            return PreparedBody(data: Data(bodyText.utf8), contentType: contentType(boundary: boundary))
        case .form:
            let encoded = URLQuery.encodeForm(formFields)
            guard !encoded.isEmpty else { return nil }
            return PreparedBody(data: Data(encoded.utf8), contentType: contentType(boundary: boundary))
        case .multipart:
            let fields = multipartFields.filter { $0.isEnabled && !$0.name.trimmed.isEmpty }
            guard !fields.isEmpty else { return nil }
            return PreparedBody(
                data: try Self.multipartData(fields: fields, boundary: boundary),
                contentType: contentType(boundary: boundary)
            )
        case .file:
            let path = bodyFilePath.trimmed
            guard !path.isEmpty else { return nil }
            return PreparedBody(data: try Self.readFile(at: path), contentType: contentType(boundary: boundary))
        }
    }

    private static func readFile(at path: String) throws -> Data {
        // 先解析符号链接，再确认是普通文件，避免把目录或设备文件当上传内容。
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values?.isRegularFile == true else { throw BodyBuildError.missingFile(path: path) }
        if let size = values?.fileSize, size > maxFileBytes {
            throw BodyBuildError.fileTooLarge(path: path, limit: maxFileBytes)
        }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw BodyBuildError.unreadableFile(path: path)
        }
    }

    private static func multipartData(fields: [MultipartField], boundary: String) throws -> Data {
        var data = Data()
        let crlf = "\r\n"
        for field in fields {
            data.append(Data("--\(boundary)\(crlf)".utf8))
            let name = multipartName(field.name)
            if field.isFile {
                let path = field.value.trimmed
                let fileURL = URL(fileURLWithPath: path)
                let filename = multipartName(fileURL.lastPathComponent)
                data.append(Data("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\(crlf)".utf8))
                data.append(Data("Content-Type: application/octet-stream\(crlf)\(crlf)".utf8))
                data.append(try readFile(at: path))
                data.append(Data(crlf.utf8))
            } else {
                data.append(Data("Content-Disposition: form-data; name=\"\(name)\"\(crlf)\(crlf)".utf8))
                data.append(Data(field.value.utf8))
                data.append(Data(crlf.utf8))
            }
        }
        data.append(Data("--\(boundary)--\(crlf)".utf8))
        return data
    }

    /// 防止字段名/文件名里的引号、换行破坏 multipart 头部。
    private static func multipartName(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\"", with: "%22")
    }

    /// Host and path for compact display (tab titles, history rows).
    public var urlSummary: (host: String?, path: String) {
        var raw = url.trimmed
        guard !raw.isEmpty else { return (nil, "") }
        if !raw.contains("://") { raw = "http://" + raw }
        guard let parsed = URL(string: raw) else { return (nil, url) }
        return (parsed.host(), parsed.path())
    }
}

public struct HistoryEntry: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var date: Date
    public var spec: RequestSpec
    public var statusCode: Int?
    public var durationMs: Int?
    public var errorMessage: String?

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        spec: RequestSpec,
        statusCode: Int? = nil,
        durationMs: Int? = nil,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.date = date
        self.spec = spec
        self.statusCode = statusCode
        self.durationMs = durationMs
        self.errorMessage = errorMessage
    }
}

extension StringProtocol {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
