import Foundation

/// 展开请求文本中的 `{{变量}}`。
///
/// - 名称会 trim，大小写敏感；空名称按普通文本保留。
/// - 未定义的变量保留原文，并记录到 `missing`（去重保序），不阻塞发送。
/// - 变量值可以再包含变量，最多递归 `maxDepth` 层，防止循环引用无限展开。
public enum VariableResolver {
    public struct Output: Equatable, Sendable {
        public let text: String
        public let missing: [String]

        public init(text: String, missing: [String]) {
            self.text = text
            self.missing = missing
        }
    }

    public static func resolve(
        _ text: String,
        variables: [String: String],
        maxDepth: Int = 10
    ) -> Output {
        // 没有变量语法时直接返回，避免普通请求的扫描开销。
        guard text.contains("{{") else { return Output(text: text, missing: []) }

        var missing: [String] = []
        var seen = Set<String>()
        var current = text
        var depth = 0

        while depth < maxDepth {
            var changed = false
            var output = String()
            output.reserveCapacity(current.count)
            var index = current.startIndex

            while let open = current[index...].range(of: "{{") {
                // 找最近的 "}}"，名称不跨行：避免把正文里两个不相关的 {{ 连起来。
                guard let close = current[open.upperBound...].range(of: "}}")
                else { break }
                let rawName = current[open.upperBound..<close.lowerBound]
                let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)

                output += current[index..<open.lowerBound]
                if name.isEmpty || name.contains("\n") {
                    output += current[open.lowerBound..<close.upperBound]
                } else if let value = variables[name] {
                    let token = current[open.lowerBound..<close.upperBound]
                    if value == String(token) {
                        // 变量值就是它自己（如 a={{a}}），原样保留，停止该处展开。
                        output += token
                    } else {
                        output += value
                        changed = true
                    }
                } else {
                    output += current[open.lowerBound..<close.upperBound]
                    if seen.insert(name).inserted { missing.append(name) }
                }
                index = close.upperBound
            }

            output += current[index...]
            current = output
            // 没有任何替换（全部未定义或自引用）时不必再扫一遍。
            guard changed else { break }
            depth += 1
        }

        return Output(text: current, missing: missing)
    }
}

public extension RequestSpec {
    /// 发送/复制前展开 URL、query params、headers、body、form 字段与 cookies 中的 `{{变量}}`。
    /// 未定义变量保留原文，返回去重后的名称供 UI 提示。
    func resolvingVariables(_ variables: [String: String]) -> (spec: RequestSpec, missing: [String]) {
        var missing: [String] = []
        var seen = Set<String>()

        func resolve(_ text: String) -> String {
            let output = VariableResolver.resolve(text, variables: variables)
            for name in output.missing where seen.insert(name).inserted {
                missing.append(name)
            }
            return output.text
        }

        func resolve(_ items: [KeyValue]) -> [KeyValue] {
            items.map { item in
                var copy = item
                copy.key = resolve(item.key)
                copy.value = resolve(item.value)
                return copy
            }
        }

        var resolved = self
        resolved.url = resolve(url)
        resolved.params = resolve(params)
        resolved.headers = resolve(headers)
        resolved.bodyText = resolve(bodyText)
        resolved.formFields = resolve(formFields)
        resolved.cookies = resolve(cookies)
        return (resolved, missing)
    }
}
