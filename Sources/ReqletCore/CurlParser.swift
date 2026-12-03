import Foundation

public enum CurlParseError: Error, Equatable, LocalizedError {
    case notACurlCommand
    case unterminatedQuote
    case missingURL
    case missingValue(String)
    case dataFileUnreadable(String)
    case dataFileTooLarge(String)
    case dataFileNotUTF8(String)
    case stdinDataUnsupported

    public var errorDescription: String? {
        switch self {
        case .notACurlCommand: "The text doesn't start with `curl`."
        case .unterminatedQuote: "The command has an unterminated quote."
        case .missingURL: "No URL was found in the command."
        case .missingValue(let flag): "The option \(flag) is missing its value."
        case .dataFileUnreadable(let path): "Couldn't read data from \(path)."
        case .dataFileTooLarge(let path): "\(path) is larger than \(CurlParser.maxDataFileBytes / 1024 / 1024) MiB."
        case .dataFileNotUTF8(let path): "\(path) isn't valid UTF-8 text."
        case .stdinDataUnsupported: "Reading data from stdin (`@-`) isn't supported in the app."
        }
    }
}

public enum CurlParser {
    public static func looksLikeCurl(_ text: String) -> Bool {
        var trimmed = text.trimmed
        if trimmed.hasPrefix("$ ") { trimmed = String(trimmed.dropFirst(2)) }
        return trimmed.lowercased().hasPrefix("curl ")
    }

    /// `-d @file` 等数据文件的上限，避免一次粘贴读入超大文件。
    public static let maxDataFileBytes = 10 * 1024 * 1024

    // Short flags that take a value and may have it attached, e.g. -XPOST.
    private static let shortWithValue: Set<String> = [
        "-X", "-H", "-d", "-u", "-b", "-A", "-e", "-F", "-o", "-m", "-x", "-E",
        "-w", "-T", "-r", "-c", "-K", "-y", "-Y", "-U", "-z", "-Q", "-P", "-t", "-D",
    ]

    // Options whose value we consume but don't use.
    private static let ignoredWithValue: Set<String> = [
        "-o", "--output", "-m", "--max-time", "--connect-timeout", "-x", "--proxy",
        "--cacert", "--capath", "--cert", "-E", "--key", "-w", "--write-out", "--retry",
        "--retry-delay", "--retry-max-time", "-T", "--upload-file", "-r", "--range",
        "--resolve", "-c", "--cookie-jar", "-K", "--config", "--limit-rate", "-y",
        "--speed-time", "-Y", "--speed-limit", "-U", "--proxy-user", "--interface",
        "--dns-servers", "--max-redirs", "--trace", "--trace-ascii", "--stderr",
        "--cert-type", "--key-type", "--pass", "--ciphers", "--local-port", "-z",
        "--time-cond", "-Q", "--quote", "--max-filesize", "--unix-socket",
        "--abstract-unix-socket", "--connect-to", "--noproxy", "--preproxy",
        "--proxy-header", "--request-target", "-P", "--ftp-port", "-t", "--telnet-option",
        "--tls-max", "--variable", "--expect100-timeout", "--keepalive-time",
        "-D", "--dump-header", "--proto", "--proto-redir", "--proto-default", "--aws-sigv4",
    ]

    /// `-d @file` 读取文件内容；`-d` 会去掉 CR/LF，`--data-binary` 原样保留，`--data-raw` 不处理 `@`。
    /// `fileReader` 可注入用于测试。
    public static func parse(
        _ command: String,
        fileReader: (URL) throws -> Data = { url in
            // 先看文件大小，避免为超大文件分配内存。
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               size > CurlParser.maxDataFileBytes {
                throw CurlParseError.dataFileTooLarge(url.path)
            }
            return try Data(contentsOf: url)
        }
    ) throws -> RequestSpec {
        var tokens = try tokenize(command)
        if tokens.first == "$" { tokens.removeFirst() }
        guard let first = tokens.first, first.lowercased() == "curl" || first.hasSuffix("/curl") else {
            throw CurlParseError.notACurlCommand
        }
        let args = Array(tokens.dropFirst())

        var method: String?
        var url: String?
        var headers: [KeyValue] = []
        var cookies: [CookiePair] = []
        var dataParts: [String] = []
        var multipartParts: [MultipartField] = []
        /// 只有 `--data-binary @file` 单独出现时才作为 File body；与其它数据混用时仍读取内容。
        var binaryFilePath: String?
        var urlQueryParts: [String] = []
        var forceGet = false
        var jsonFlag = false

        var index = 0
        func takeValue(_ flag: String, inline: String?) throws -> String {
            if let inline { return inline }
            index += 1
            guard index < args.count else { throw CurlParseError.missingValue(flag) }
            return args[index]
        }
        func flushBinaryFile() throws {
            guard let path = binaryFilePath else { return }
            dataParts.append(try dataArgument("@" + path, fileReader: fileReader, stripNewlines: false))
            binaryFilePath = nil
        }

        while index < args.count {
            var flag = args[index]
            var inline: String?
            if flag.hasPrefix("-"), !flag.hasPrefix("--"), flag.count > 2 {
                let short = String(flag.prefix(2))
                if shortWithValue.contains(short) {
                    inline = String(flag.dropFirst(2))
                    flag = short
                }
            }

            switch flag {
            case "-X", "--request":
                method = try takeValue(flag, inline: inline)
            case "-H", "--header":
                if let header = parseHeader(try takeValue(flag, inline: inline)) {
                    headers.append(header)
                }
            case "-d", "--data", "--data-ascii":
                // curl 读取 @file 后会去掉 CR/LF。
                try flushBinaryFile()
                let value = try takeValue(flag, inline: inline)
                dataParts.append(try dataArgument(value, fileReader: fileReader, stripNewlines: true))
            case "--data-binary":
                // --data-binary 保留文件原样（包括换行）。
                let value = try takeValue(flag, inline: inline)
                if value.hasPrefix("@"), !value.hasPrefix("@@"), value.count > 1 {
                    let path = String(value.dropFirst())
                    guard path != "-" else { throw CurlParseError.stdinDataUnsupported }
                    if dataParts.isEmpty, binaryFilePath == nil {
                        // 单独出现时保留为文件路径，发送时再读取，和 File/Binary body 一致。
                        binaryFilePath = path
                    } else {
                        dataParts.append(try dataArgument(value, fileReader: fileReader, stripNewlines: false))
                    }
                } else {
                    try flushBinaryFile()
                    dataParts.append(try dataArgument(value, fileReader: fileReader, stripNewlines: false))
                }
            case "--data-raw":
                // --data-raw 明确不把 @ 当文件路径。
                try flushBinaryFile()
                dataParts.append(try takeValue(flag, inline: inline))
            case "--data-urlencode":
                try flushBinaryFile()
                dataParts.append(urlencodeData(try takeValue(flag, inline: inline)))
            case "--json":
                jsonFlag = true
                try flushBinaryFile()
                let value = try takeValue(flag, inline: inline)
                dataParts.append(try dataArgument(value, fileReader: fileReader, stripNewlines: false))
            case "-F", "--form", "--form-string":
                let value = try takeValue(flag, inline: inline)
                if let field = multipartField(from: value, allowFile: flag != "--form-string") {
                    multipartParts.append(field)
                }
            case "-u", "--user":
                let credentials = try takeValue(flag, inline: inline)
                headers.append(KeyValue("Authorization", "Basic " + Data(credentials.utf8).base64EncodedString()))
            case "--oauth2-bearer":
                headers.append(KeyValue("Authorization", "Bearer " + (try takeValue(flag, inline: inline))))
            case "-b", "--cookie":
                let cookie = try takeValue(flag, inline: inline)
                // Without `=` the value is a cookie file path, which we can't use.
                if cookie.contains("=") { cookies += CookiePair.parse(cookie) }
            case "-A", "--user-agent":
                headers.append(KeyValue("User-Agent", try takeValue(flag, inline: inline)))
            case "-e", "--referer":
                headers.append(KeyValue("Referer", try takeValue(flag, inline: inline)))
            case "--url":
                url = try takeValue(flag, inline: inline)
            case "--url-query":
                urlQueryParts.append(urlencodeData(try takeValue(flag, inline: inline)))
            case "-G", "--get":
                forceGet = true
            case "-I", "--head":
                method = "HEAD"
            default:
                if flag.hasPrefix("-"), flag.count > 1 {
                    if ignoredWithValue.contains(flag) { _ = try takeValue(flag, inline: inline) }
                    // Any other flag (--compressed, -k, -L, -s, -v, ...) is a no-op for us.
                } else if url == nil {
                    url = flag
                }
            }
            index += 1
        }

        guard var rawURL = url?.trimmed, !rawURL.isEmpty else { throw CurlParseError.missingURL }

        // 单独的 --data-binary @file 没被其它数据项打断时，保留路径作为 File body。
        let fileBodyPath: String?
        if let path = binaryFilePath, dataParts.isEmpty {
            fileBodyPath = path
            binaryFilePath = nil
        } else {
            try flushBinaryFile()
            fileBodyPath = nil
        }

        if forceGet, !dataParts.isEmpty {
            urlQueryParts.append(contentsOf: dataParts)
            dataParts = []
        }
        if !urlQueryParts.isEmpty {
            let (base, query, fragment) = URLQuery.split(rawURL)
            let combined = ([query].compactMap { $0 }.filter { !$0.isEmpty } + urlQueryParts).joined(separator: "&")
            rawURL = base + "?" + combined + (fragment.map { "#" + $0 } ?? "")
        }

        if jsonFlag {
            if !headers.contains(where: { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }) {
                headers.append(KeyValue("Content-Type", "application/json"))
            }
            if !headers.contains(where: { $0.key.caseInsensitiveCompare("Accept") == .orderedSame }) {
                headers.append(KeyValue("Accept", "application/json"))
            }
        }

        let hasBody = !dataParts.isEmpty || !multipartParts.isEmpty || fileBodyPath != nil
        // Cookies go to the Cookies tab, whether they came from -b or a Cookie header.
        let isCookie = { (header: KeyValue) in header.key.caseInsensitiveCompare("Cookie") == .orderedSame }
        cookies = headers.filter(isCookie).flatMap { CookiePair.parse($0.value) } + cookies
        var spec = RequestSpec(
            method: HTTPMethod(rawValue: method ?? (forceGet || !hasBody ? "GET" : "POST")),
            headers: headers.filter { !isCookie($0) },
            cookies: CookiePair.merged(cookies).map { KeyValue($0.name, $0.value) }
        )
        spec.setURL(rawURL)

        if !multipartParts.isEmpty {
            spec.bodyKind = .multipart
            spec.multipartFields = multipartParts
        } else if let fileBodyPath {
            spec.bodyKind = .file
            spec.bodyFilePath = fileBodyPath
        } else if !dataParts.isEmpty {
            let data = dataParts.joined(separator: jsonFlag ? "" : "&")
            let contentType = headers
                .first { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }?
                .value.lowercased()
            if let pretty = JSONFormatter.prettyPrinted(data), contentType.map({ $0.contains("json") }) ?? true {
                spec.bodyKind = .json
                spec.bodyText = pretty
            } else if contentType.map({ $0.contains("x-www-form-urlencoded") }) ?? true,
                      let fields = URLQuery.formFields(fromEncoded: data) {
                spec.bodyKind = .form
                spec.formFields = fields
            } else if contentType?.contains("json") == true {
                spec.bodyKind = .json
                spec.bodyText = data
            } else {
                spec.bodyKind = .text
                spec.bodyText = data
            }
        }
        return spec
    }

    /// 处理以 `@` 开头的文件参数；非 `@` 开头时原样返回。
    private static func dataArgument(
        _ raw: String,
        fileReader: (URL) throws -> Data,
        stripNewlines: Bool
    ) throws -> String {
        guard raw.hasPrefix("@") else { return raw }
        let path = String(raw.dropFirst())
        guard path != "-" else { throw CurlParseError.stdinDataUnsupported }
        guard !path.isEmpty else { throw CurlParseError.dataFileUnreadable(raw) }

        let data: Data
        do {
            data = try fileReader(URL(fileURLWithPath: path))
        } catch let error as CurlParseError {
            throw error
        } catch {
            throw CurlParseError.dataFileUnreadable(path)
        }

        guard data.count <= maxDataFileBytes else { throw CurlParseError.dataFileTooLarge(path) }
        guard let text = String(data: data, encoding: .utf8) else { throw CurlParseError.dataFileNotUTF8(path) }
        guard stripNewlines else { return text }
        return text.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
    }

    /// `-F name=value` / `-F name=@path;type=...`；`--form-string` 不允许文件。
    private static func multipartField(from raw: String, allowFile: Bool) -> MultipartField? {
        guard let eq = raw.firstIndex(of: "=") else { return nil }
        let name = String(raw[..<eq])
        guard !name.trimmed.isEmpty else { return nil }
        var value = String(raw[raw.index(after: eq)...])
        if allowFile, value.hasPrefix("@") {
            value.removeFirst()
            // 文件字段后面的 ;type= / ;filename= 属于 curl 选项，当前模型不保存。
            if let semicolon = value.firstIndex(of: ";") {
                value = String(value[..<semicolon])
            }
            let path = value.trimmed
            guard !path.isEmpty else { return nil }
            return MultipartField(name: name, value: path, isFile: true)
        }
        return MultipartField(name: name, value: value)
    }

    private static func parseHeader(_ raw: String) -> KeyValue? {
        if let colon = raw.firstIndex(of: ":") {
            let key = raw[..<colon].trimmed
            guard !key.isEmpty else { return nil }
            return KeyValue(key, raw[raw.index(after: colon)...].trimmed)
        }
        // `-H "X-Empty;"` sends a header with an empty value.
        if raw.hasSuffix(";") {
            let key = String(raw.dropLast()).trimmed
            return key.isEmpty ? nil : KeyValue(key, "")
        }
        return nil
    }

    private static func urlencodeData(_ raw: String) -> String {
        guard let eq = raw.firstIndex(of: "=") else { return URLQuery.encode(raw) }
        let name = String(raw[..<eq])
        let content = URLQuery.encode(String(raw[raw.index(after: eq)...]))
        return name.isEmpty ? content : name + "=" + content
    }

    // MARK: - Shell tokenizer

    static func tokenize(_ input: String) throws -> [String] {
        let chars = Array(input)
        var tokens: [String] = []
        var current = ""
        var inToken = false
        var i = 0

        func finishToken() {
            if inToken { tokens.append(current) }
            current = ""
            inToken = false
        }

        func readHex(maxDigits: Int) -> Character? {
            var hex = ""
            while hex.count < maxDigits, i < chars.count, chars[i].isHexDigit {
                hex.append(chars[i])
                i += 1
            }
            guard let value = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(value) else { return nil }
            return Character(scalar)
        }

        while i < chars.count {
            let c = chars[i]
            if c == "'" {
                inToken = true
                i += 1
                while i < chars.count, chars[i] != "'" {
                    current.append(chars[i])
                    i += 1
                }
                guard i < chars.count else { throw CurlParseError.unterminatedQuote }
                i += 1
            } else if c == "\"" {
                inToken = true
                i += 1
                var closed = false
                while i < chars.count {
                    let d = chars[i]
                    if d == "\"" {
                        closed = true
                        i += 1
                        break
                    }
                    if d == "\\", i + 1 < chars.count {
                        let next = chars[i + 1]
                        if "\"\\$`".contains(next) {
                            current.append(next)
                            i += 2
                            continue
                        }
                        if next.isNewline {
                            i += 2
                            continue
                        }
                    }
                    current.append(d)
                    i += 1
                }
                guard closed else { throw CurlParseError.unterminatedQuote }
            } else if c == "$", i + 1 < chars.count, chars[i + 1] == "'" {
                // ANSI-C quoting: $'...' (used by Chrome's "Copy as cURL").
                inToken = true
                i += 2
                var closed = false
                while i < chars.count {
                    let d = chars[i]
                    if d == "'" {
                        closed = true
                        i += 1
                        break
                    }
                    guard d == "\\", i + 1 < chars.count else {
                        current.append(d)
                        i += 1
                        continue
                    }
                    let next = chars[i + 1]
                    i += 2
                    switch next {
                    case "n": current.append("\n")
                    case "t": current.append("\t")
                    case "r": current.append("\r")
                    case "e", "E": current.append("\u{1B}")
                    case "\\", "'", "\"", "?": current.append(next)
                    case "x": current.append(readHex(maxDigits: 2) ?? "x")
                    case "u": current.append(readHex(maxDigits: 4) ?? "u")
                    case "U": current.append(readHex(maxDigits: 8) ?? "U")
                    default:
                        current.append("\\")
                        current.append(next)
                    }
                }
                guard closed else { throw CurlParseError.unterminatedQuote }
            } else if c == "\\" {
                if i + 1 < chars.count {
                    let next = chars[i + 1]
                    if next.isWhitespace {
                        // Line continuation. Also covers pastes where the newline became a space.
                        finishToken()
                    } else {
                        current.append(next)
                        inToken = true
                    }
                    i += 2
                } else {
                    i += 1
                }
            } else if c.isWhitespace {
                finishToken()
                i += 1
            } else {
                current.append(c)
                inToken = true
                i += 1
            }
        }
        finishToken()
        return tokens
    }
}
