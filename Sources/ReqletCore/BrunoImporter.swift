import Foundation

/// Bruno 集合导入：读取 `bruno.json`、递归 `.bru` 请求文件和 `environments/*.bru`。
/// 只导入请求内容与环境变量；脚本、测试、断言和文档会跳过并写入 notes。
public enum BrunoImporter {
    public struct ImportResult: Sendable {
        /// Bruno 工作区可能按一级文件夹拆成多个集合，也可能只有一个。
        public var collections: [RequestCollection]
        public var environments: [RequestEnvironment]
        /// 没有完整导入的内容，汇总给用户看。
        public var notes: [String]
    }

    public enum ImportError: Error, Equatable, LocalizedError {
        case notABrunoCollection(String)
        case empty

        public var errorDescription: String? {
            switch self {
            case .notABrunoCollection(let name):
                "“\(name)” isn't a Bruno collection (bruno.json is missing)."
            case .empty:
                "The Bruno collection doesn't contain any requests."
            }
        }
    }

    /// 继承自 collection.bru / folder.bru 的认证配置。
    enum Auth: Equatable {
        case bearer(token: String)
        case basic(username: String, password: String)
        case apiKey(name: String, value: String, placement: String)
    }

    // MARK: - Collection

    /// 导入一个目录。
    /// - 含 `bruno.json` 时按 Bruno 工作区处理：一级子文件夹各自成为一个集合，
    ///   根目录直属的 `.bru` 放进以工作区名命名的集合。
    /// - 不含 `bruno.json` 时兜底为单个集合，名称取目录名。
    public static func importDirectory(at url: URL) throws -> ImportResult {
        let directory = url.standardizedFileURL
        let brunoFile = directory.appendingPathComponent("bruno.json")
        if let data = try? Data(contentsOf: brunoFile),
           let object = try? JSONSerialization.jsonObject(with: data),
           let root = object as? [String: Any] {
            return try importWorkspace(at: directory, manifest: root)
        }
        return try importSingleCollection(at: directory)
    }

    /// 含 bruno.json 的工作区：按一级目录拆分集合。
    private static func importWorkspace(at directory: URL, manifest root: [String: Any]) throws -> ImportResult {
        var notes = Set<String>()
        // bruno.json 的 name 是工作区名；缺失时退回目录名。
        let rawName = (root["name"] as? String)?.trimmed ?? ""
        let workspaceName = rawName.isEmpty ? directory.lastPathComponent : rawName

        // 根 collection.bru 的认证和请求头由所有子集合继承。
        let base = parseConfiguration(at: directory.appendingPathComponent("collection.bru"), notes: &notes)

        var collections: [RequestCollection] = []
        var rootRequests: [SavedRequest] = []

        for item in sortedEntries(in: directory) {
            let entry = item.url
            let filename = entry.lastPathComponent
            if item.isDirectory {
                // environments 是环境变量目录，不是请求文件夹。
                if filename == "environments" { continue }
                let config = parseConfiguration(at: entry.appendingPathComponent("folder.bru"), notes: &notes)
                let name = folderDisplayName(at: entry) ?? filename
                var requests: [SavedRequest] = []
                collectRequests(
                    in: entry,
                    path: [],
                    auth: config.auth ?? base.auth,
                    headers: merge(base.headers, with: config.headers),
                    into: &requests,
                    notes: &notes
                )
                // 空文件夹不生成集合，避免导入后出现一堆空壳。
                if !requests.isEmpty {
                    collections.append(RequestCollection(name: name, requests: requests))
                }
            } else if entry.pathExtension.lowercased() == "bru",
                      filename != "collection.bru",
                      filename != "folder.bru" {
                // 根目录直属请求没有文件夹前缀，统一放进工作区集合。
                guard let text = try? String(contentsOf: entry, encoding: .utf8) else {
                    notes.insert("Couldn't read \(filename).")
                    continue
                }
                if let request = parseRequest(
                    text,
                    fallbackName: entry.deletingPathExtension().lastPathComponent,
                    path: [],
                    inheritedAuth: base.auth,
                    inheritedHeaders: base.headers,
                    notes: &notes
                ) {
                    rootRequests.append(request)
                }
            }
        }

        if !rootRequests.isEmpty {
            collections.append(RequestCollection(name: workspaceName, requests: rootRequests))
        }
        guard !collections.isEmpty else { throw ImportError.empty }

        // 环境变量属于整个工作区，只导入一次。
        let environments = importEnvironments(in: directory, notes: &notes)
        return ImportResult(collections: collections, environments: environments, notes: notes.sorted())
    }

    /// 不含 bruno.json 的普通目录：保持“一个目录一个集合”的旧行为，名称取目录名。
    private static func importSingleCollection(at directory: URL) throws -> ImportResult {
        var notes = Set<String>()
        let inherited = parseConfiguration(at: directory.appendingPathComponent("collection.bru"), notes: &notes)
        var requests: [SavedRequest] = []
        collectRequests(
            in: directory,
            path: [],
            auth: inherited.auth,
            headers: inherited.headers,
            into: &requests,
            notes: &notes
        )
        guard !requests.isEmpty else { throw ImportError.empty }

        let environments = importEnvironments(in: directory, notes: &notes)
        return ImportResult(
            collections: [RequestCollection(name: directory.lastPathComponent, requests: requests)],
            environments: environments,
            notes: notes.sorted()
        )
    }

    /// 导入单个 `.bru` 请求文件，包装成只含该请求的集合。
    /// 单独选择文件时没有 bruno.json，因此集合名取文件名。
    public static func importRequest(at url: URL) throws -> ImportResult {
        let file = url.standardizedFileURL
        guard file.pathExtension.lowercased() == "bru",
              let text = try? String(contentsOf: file, encoding: .utf8)
        else { throw ImportError.notABrunoCollection(file.lastPathComponent) }

        var notes = Set<String>()
        let name = file.deletingPathExtension().lastPathComponent
        guard let request = parseRequest(text, fallbackName: name, notes: &notes) else {
            throw ImportError.empty
        }
        return ImportResult(
            collections: [RequestCollection(name: name, requests: [request])],
            environments: [],
            notes: notes.sorted()
        )
    }

    /// 目录内容：先子目录后文件，同一类型按名称排序。
    /// 既符合 Bruno 侧边栏“文件夹在前”的习惯，也避免文件系统返回顺序不同导致导入结果不稳定。
    private static func sortedEntries(in directory: URL) -> [(url: URL, isDirectory: Bool)] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return entries
            .map { entry in
                (url: entry, isDirectory: (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false)
            }
            .sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent) == .orderedAscending
            }
    }

    /// 递归目录；文件夹名取 folder.bru 的 meta.name，否则用目录名。
    private static func collectRequests(
        in directory: URL,
        path: [String],
        auth: Auth?,
        headers: [KeyValue],
        into requests: inout [SavedRequest],
        notes: inout Set<String>
    ) {
        for item in sortedEntries(in: directory) {
            let entry = item.url
            let isDirectory = item.isDirectory
            let filename = entry.lastPathComponent
            if isDirectory {
                // environments 是环境变量目录，不是请求文件夹。
                if filename == "environments" { continue }
                let config = parseConfiguration(at: entry.appendingPathComponent("folder.bru"), notes: &notes)
                let folderName = folderDisplayName(at: entry) ?? filename
                collectRequests(
                    in: entry,
                    path: path + [folderName],
                    auth: config.auth ?? auth,
                    headers: merge(headers, with: config.headers),
                    into: &requests,
                    notes: &notes
                )
            } else if entry.pathExtension.lowercased() == "bru" {
                // collection.bru / folder.bru 是配置，不是请求。
                if filename == "collection.bru" || filename == "folder.bru" { continue }
                guard let text = try? String(contentsOf: entry, encoding: .utf8) else {
                    notes.insert("Couldn't read \(filename).")
                    continue
                }
                if let request = parseRequest(
                    text,
                    fallbackName: entry.deletingPathExtension().lastPathComponent,
                    path: path,
                    inheritedAuth: auth,
                    inheritedHeaders: headers,
                    notes: &notes
                ) {
                    requests.append(request)
                }
            }
        }
    }

    private static func folderDisplayName(at directory: URL) -> String? {
        guard let text = try? String(contentsOf: directory.appendingPathComponent("folder.bru"), encoding: .utf8) else {
            return nil
        }
        return metaName(in: blocks(in: text))
    }

    /// meta 块里非空的 name。
    private static func metaName(in all: [Block]) -> String? {
        guard let meta = all.last(where: { $0.name == "meta" }),
              let name = value(named: "name", in: meta.content)?.trimmed,
              !name.isEmpty
        else { return nil }
        return name
    }

    // MARK: - Configuration files

    private struct Configuration {
        var auth: Auth?
        var headers: [KeyValue] = []
    }

    private static func parseConfiguration(at url: URL, notes: inout Set<String>) -> Configuration {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return Configuration() }
        let all = blocks(in: text)
        var config = Configuration()
        if let headerBlock = all.last(where: { $0.name == "headers" }) {
            config.headers = keyValuePairs(in: headerBlock.content).map {
                KeyValue($0.key, $0.value, isEnabled: $0.isEnabled)
            }
        }
        config.auth = parseAuth(in: all, notes: &notes)
        return config
    }

    /// 请求头按名称覆盖：请求自己的同名头替换继承来的。
    private static func merge(_ base: [KeyValue], with extra: [KeyValue]) -> [KeyValue] {
        var result = base
        for header in extra {
            result.removeAll { $0.key.caseInsensitiveCompare(header.key) == .orderedSame }
            result.append(header)
        }
        return result
    }

    // MARK: - Requests

    static func parseRequest(
        _ text: String,
        fallbackName: String = "Untitled",
        path: [String] = [],
        inheritedAuth: Auth? = nil,
        inheritedHeaders: [KeyValue] = [],
        notes: inout Set<String>
    ) -> SavedRequest? {
        let all = blocks(in: text)
        guard let methodBlock = all.last(where: { methodNames.contains($0.name) }) else {
            notes.insert("Skipped a .bru file without a request method.")
            return nil
        }
        guard let url = value(named: "url", in: methodBlock.content), !url.isEmpty else {
            notes.insert("Skipped “\(fallbackName)”: it has no URL.")
            return nil
        }

        let name = metaName(in: all) ?? fallbackName

        var spec = RequestSpec(method: HTTPMethod(rawValue: methodBlock.name))
        spec.setURL(url)

        // params:path 替换 URL 里的 :name 占位符；params:query 只把启用的写进 query。
        if let pathBlock = all.last(where: { $0.name == "params:path" }) {
            for pair in keyValuePairs(in: pathBlock.content) {
                spec.url = spec.url.replacingOccurrences(of: ":\(pair.key)", with: pair.value)
            }
        }
        var params = URLQuery.params(from: spec.url)
        if let queryBlock = all.last(where: { $0.name == "params:query" }) {
            params += keyValuePairs(in: queryBlock.content).map {
                KeyValue($0.key, $0.value, isEnabled: $0.isEnabled)
            }
        }
        spec.setParams(params)

        if let headerBlock = all.last(where: { $0.name == "headers" }) {
            let own = keyValuePairs(in: headerBlock.content).map {
                KeyValue($0.key, $0.value, isEnabled: $0.isEnabled)
            }
            spec.headers = merge(inheritedHeaders, with: own)
        } else {
            spec.headers = inheritedHeaders
        }

        applyBody(all, declared: value(named: "body", in: methodBlock.content), to: &spec, notes: &notes)
        applyAuth(
            requestAuth(all, declared: value(named: "auth", in: methodBlock.content), inherited: inheritedAuth, notes: &notes),
            to: &spec,
            notes: &notes
        )

        // 脚本/断言等无法转换，只提示一次，不中断导入。
        if all.contains(where: { skippedBlockNames.contains($0.name) }) {
            notes.insert("Bruno scripts, tests, assertions, and docs weren't imported.")
        }

        let fullName = (path + [name]).joined(separator: " / ")
        return SavedRequest(name: fullName, spec: spec)
    }

    private static let skippedBlockNames: Set<String> = [
        "script:pre-request", "script:post-response", "tests", "assert", "docs",
    ]

    private static let methodNames: Set<String> = [
        "get", "post", "put", "delete", "patch", "head", "options", "trace", "connect",
    ]

    private static func requestAuth(
        _ all: [Block],
        declared: String?,
        inherited: Auth?,
        notes: inout Set<String>
    ) -> Auth? {
        if let explicit = parseAuth(in: all, notes: &notes) { return explicit }
        let kind = declared?.lowercased()
        if kind == nil || kind == "inherit" { return inherited }
        if kind == "none" { return nil }
        notes.insert("Bruno “\(kind ?? "")” auth isn't supported; add the header yourself.")
        return nil
    }

    private static func parseAuth(in all: [Block], notes: inout Set<String>) -> Auth? {
        if let block = all.last(where: { $0.name == "auth:bearer" }) {
            return .bearer(token: value(named: "token", in: block.content) ?? "")
        }
        if let block = all.last(where: { $0.name == "auth:basic" }) {
            return .basic(
                username: value(named: "username", in: block.content) ?? "",
                password: value(named: "password", in: block.content) ?? ""
            )
        }
        if let block = all.last(where: { $0.name == "auth:apikey" }) {
            return .apiKey(
                name: value(named: "key", in: block.content) ?? "X-API-Key",
                value: value(named: "value", in: block.content) ?? "",
                placement: (value(named: "placement", in: block.content) ?? "header").lowercased()
            )
        }
        // 其他认证类型无法转换，给出提示而不是静默丢弃。
        if let unsupported = all.last(where: {
            $0.name.hasPrefix("auth:") && $0.name != "auth:none" && $0.name != "auth:inherit"
        }) {
            notes.insert("Bruno “\(unsupported.name.dropFirst(5))” auth isn't supported; add the header yourself.")
        }
        return nil
    }

    private static func applyAuth(_ auth: Auth?, to spec: inout RequestSpec, notes: inout Set<String>) {
        guard let auth else { return }
        let hasAuthorization = spec.headers.contains {
            $0.key.caseInsensitiveCompare("Authorization") == .orderedSame
        }
        switch auth {
        case .bearer(let token):
            if !hasAuthorization {
                spec.headers.append(KeyValue("Authorization", "Bearer \(token)"))
            }
        case .basic(let username, let password):
            if username.contains("{{") || password.contains("{{") {
                // Basic 头是提前编码的，无法在发送时展开变量，交给用户手动处理。
                notes.insert("Basic auth uses variables, which can't be expanded into a Basic header. Add the Authorization header yourself.")
            } else if !hasAuthorization {
                let credentials = Data("\(username):\(password)".utf8).base64EncodedString()
                spec.headers.append(KeyValue("Authorization", "Basic \(credentials)"))
            }
        case .apiKey(let name, let value, let placement):
            guard !name.trimmed.isEmpty else { return }
            if placement == "query" {
                spec.setParams(spec.params + [KeyValue(name, value)])
            } else {
                spec.headers.append(KeyValue(name, value))
            }
        }
    }

    // MARK: - Bodies

    private static func applyBody(
        _ all: [Block],
        declared: String?,
        to spec: inout RequestSpec,
        notes: inout Set<String>
    ) {
        func block(_ name: String) -> Block? { all.last { $0.name == name } }

        if let json = block("body:json") {
            let text = dedented(json.content)
            if !text.isEmpty {
                spec.bodyKind = .json
                spec.bodyText = text
            }
            return
        }
        if let text = block("body:text") {
            let content = dedented(text.content)
            if !content.isEmpty {
                spec.bodyKind = .text
                spec.bodyText = content
            }
            return
        }
        if let xml = block("body:xml") {
            let content = dedented(xml.content)
            if !content.isEmpty {
                spec.bodyKind = .xml
                spec.bodyText = content
            }
            return
        }
        if let sparql = block("body:sparql") {
            let content = dedented(sparql.content)
            if !content.isEmpty {
                spec.bodyKind = .sparql
                spec.bodyText = content
            }
            return
        }
        if let form = block("body:form-urlencoded") {
            spec.formFields = keyValuePairs(in: form.content).map {
                KeyValue($0.key, $0.value, isEnabled: $0.isEnabled)
            }
            if !spec.formFields.isEmpty { spec.bodyKind = .form }
            return
        }
        if let multipart = block("body:multipart-form") {
            spec.multipartFields = keyValuePairs(in: multipart.content).compactMap { pair in
                if let path = filePath(in: pair.value) {
                    guard !path.isEmpty else {
                        notes.insert("A multipart file field was skipped because its path was empty.")
                        return nil
                    }
                    return MultipartField(isEnabled: pair.isEnabled, name: pair.key, value: path, isFile: true)
                }
                return MultipartField(isEnabled: pair.isEnabled, name: pair.key, value: pair.value, isFile: false)
            }
            if !spec.multipartFields.isEmpty { spec.bodyKind = .multipart }
            return
        }
        if let graphql = block("body:graphql") {
            var payload: [String: Any] = ["query": dedented(graphql.content)]
            if let varsBlock = block("body:graphql:vars") {
                let varsText = dedented(varsBlock.content)
                if !varsText.isEmpty {
                    if let parsed = try? JSONSerialization.jsonObject(with: Data(varsText.utf8)) {
                        payload["variables"] = parsed
                    } else {
                        notes.insert("GraphQL variables weren't valid JSON and were skipped.")
                    }
                }
            }
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
                spec.bodyKind = .json
                spec.bodyText = String(decoding: data, as: UTF8.self)
            }
            return
        }

        if let declared, declared != "none", !declared.isEmpty {
            notes.insert("Bruno body mode “\(declared)” isn't supported and was left out.")
        }
    }

    /// Bruno 的 `@file(/path/to/file)`，同一行可能还跟 `@contentType(...)`。
    private static func filePath(in value: String) -> String? {
        let prefix = "@file("
        guard value.hasPrefix(prefix) else { return nil }
        let rest = value.dropFirst(prefix.count)
        guard let close = rest.firstIndex(of: ")") else { return String(rest).trimmed }
        return String(rest[..<close]).trimmed
    }

    // MARK: - Environments

    private static func importEnvironments(in directory: URL, notes: inout Set<String>) -> [RequestEnvironment] {
        let envDirectory = directory.appendingPathComponent("environments")
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: envDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        return entries
            .filter { $0.pathExtension.lowercased() == "bru" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .compactMap { entry in
                guard let text = try? String(contentsOf: entry, encoding: .utf8) else { return nil }
                return parseEnvironment(
                    text,
                    fallbackName: entry.deletingPathExtension().lastPathComponent,
                    notes: &notes
                )
            }
    }

    static func parseEnvironment(
        _ text: String,
        fallbackName: String,
        notes: inout Set<String>
    ) -> RequestEnvironment? {
        let all = blocks(in: text)
        let name = metaName(in: all) ?? fallbackName

        var variables: [EnvironmentVariable] = []
        var seen = Set<String>()
        if let vars = all.last(where: { $0.name == "vars" }) {
            for pair in keyValuePairs(in: vars.content) where !pair.key.isEmpty {
                variables.append(EnvironmentVariable(pair.key, pair.value, isEnabled: pair.isEnabled))
                seen.insert(pair.key)
            }
        }
        if let secret = all.last(where: { $0.name == "vars:secret" }) {
            // Bruno 的 secret 值存在本机、不在文件里；这里只保留名称并标记为 secret。
            let names = secret.content
                .split(whereSeparator: { $0 == "," || $0 == "\n" })
                .map { String($0).trimmed }
                .filter { !$0.isEmpty && !$0.hasPrefix("//") && !$0.hasPrefix("#") }
            for secretName in names {
                if let index = variables.firstIndex(where: { $0.name == secretName }) {
                    variables[index].isSecret = true
                } else if !seen.contains(secretName) {
                    variables.append(EnvironmentVariable(secretName, "", isSecret: true))
                    seen.insert(secretName)
                }
            }
            if !names.isEmpty {
                notes.insert("Bruno stores secret values outside the collection. Re-enter them in Reqlet.")
            }
        }
        return RequestEnvironment(name: name, variables: variables)
    }

    // MARK: - .bru parsing

    struct Block {
        let name: String
        let content: String
    }

    /// 找出顶层 `name { ... }` 或 `name [ ... ]` 块。用括号配平（并跳过字符串里的括号），
    /// 这样 JSON body 内部的 `}` 不会被误当成块结束。
    static func blocks(in text: String) -> [Block] {
        let chars = Array(text)
        var result: [Block] = []
        var i = 0
        while i < chars.count {
            while i < chars.count, chars[i].isWhitespace { i += 1 }
            guard i < chars.count else { break }

            var header = ""
            while i < chars.count, chars[i] != "{", chars[i] != "[", chars[i] != "\n" {
                header.append(chars[i])
                i += 1
            }
            guard i < chars.count, chars[i] == "{" || chars[i] == "[" else {
                // 没有块开始符号：跳过这一行（注释、空行等）。
                while i < chars.count, chars[i] != "\n" { i += 1 }
                continue
            }

            let name = header.trimmed
            let open = chars[i]
            let close: Character = open == "{" ? "}" : "]"
            i += 1
            let contentStart = i
            var depth = 1
            var inString = false
            var escaped = false
            while i < chars.count, depth > 0 {
                let char = chars[i]
                if inString {
                    if escaped {
                        escaped = false
                    } else if char == "\\" {
                        escaped = true
                    } else if char == "\"" {
                        inString = false
                    }
                } else if char == "\"" {
                    inString = true
                } else if char == open {
                    depth += 1
                } else if char == close {
                    depth -= 1
                }
                if depth > 0 { i += 1 }
            }
            let contentEnd = i
            if !name.isEmpty {
                result.append(Block(name: name, content: String(chars[contentStart..<contentEnd])))
            }
            // 跳过结束括号；未闭合时直接到文件末尾。
            i = min(contentEnd + 1, chars.count)
        }
        return result
    }

    private struct Pair {
        let key: String
        let value: String
        let isEnabled: Bool
    }

    /// 解析 `key: value` 行，`~key: value` 表示禁用。
    private static func keyValuePairs(in content: String) -> [Pair] {
        content.split(separator: "\n", omittingEmptySubsequences: false).compactMap { rawLine in
            var line = String(rawLine).trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("//"), !line.hasPrefix("#") else { return nil }
            var isEnabled = true
            if line.hasPrefix("~") {
                isEnabled = false
                line.removeFirst()
            }
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let key = String(line[..<colon]).trimmed
            let value = String(line[line.index(after: colon)...]).trimmed
            guard !key.isEmpty else { return nil }
            return Pair(key: key, value: value, isEnabled: isEnabled)
        }
    }

    private static func value(named name: String, in content: String) -> String? {
        for rawLine in content.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            guard let colon = line.firstIndex(of: ":") else { continue }
            guard String(line[..<colon]).trimmed == name else { continue }
            return String(line[line.index(after: colon)...]).trimmed
        }
        return nil
    }

    /// 去掉块内容首尾空行和共同的缩进，body 文本保持原有相对缩进。
    private static func dedented(_ content: String) -> String {
        var lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        while let first = lines.first, first.trimmed.isEmpty { lines.removeFirst() }
        while let last = lines.last, last.trimmed.isEmpty { lines.removeLast() }
        guard !lines.isEmpty else { return "" }
        let indents = lines
            .filter { !$0.trimmed.isEmpty }
            .map { line in line.prefix { $0 == " " || $0 == "\t" }.count }
        let common = indents.min() ?? 0
        guard common > 0 else { return lines.joined(separator: "\n") }
        return lines.map { line in
            String(line.dropFirst(min(common, line.prefix { $0 == " " || $0 == "\t" }.count)))
        }.joined(separator: "\n")
    }
}
