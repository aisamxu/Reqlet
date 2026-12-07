import Foundation

public enum CurlExporter {
    public static func command(for spec: RequestSpec) -> String {
        var first = "curl"
        if spec.method == .head {
            // -I 本身就是 HEAD，且 curl 不会发送 body；再写 -X HEAD 反而会让 curl 等待响应体。
            first += " -I"
        } else if spec.method != .get || spec.hasBody {
            // With a body curl defaults to POST, so a GET-with-body still needs an explicit -X.
            first += " -X " + spec.method.rawValue
        }
        first += " " + shellQuote(spec.url.trimmed)

        var lines = [first]
        for header in spec.effectiveHeaders where header.name.caseInsensitiveCompare("Cookie") != .orderedSame {
            // multipart 由 curl 自己生成 boundary，显式 Content-Type 反而会让两者不一致。
            if spec.bodyKind == .multipart, header.name.caseInsensitiveCompare("Content-Type") == .orderedSame {
                continue
            }
            lines.append("-H " + shellQuote("\(header.name): \(header.value)"))
        }
        // The request's own cookies (not the cookie jar's, which may hold your sessions).
        let cookies = spec.requestCookies
        if !cookies.isEmpty {
            lines.append("-b " + shellQuote(CookiePair.header(cookies)))
        }
        // HEAD 请求没有 body。
        if spec.method != .head {
            switch spec.bodyKind {
            case .none:
                break
            case .multipart:
                for field in spec.multipartFields where field.isEnabled && !field.name.trimmed.isEmpty {
                    if field.isFile {
                        let path = field.value.trimmed
                        guard !path.isEmpty else { continue }
                        lines.append("-F " + shellQuote("\(field.name)=@\(path)"))
                    } else {
                        lines.append("-F " + shellQuote("\(field.name)=\(field.value)"))
                    }
                }
            case .file:
                let path = spec.bodyFilePath.trimmed
                if !path.isEmpty { lines.append("--data-binary " + shellQuote("@\(path)")) }
            case .json, .xml, .text, .sparql, .form:
                if let body = spec.encodedBody {
                    // 旧版 curl（< 7.43.0）不认识 --data-raw；非 @ 开头时 --data 发送的字节完全一致。
                    // 只有 @ 开头的 body 会被 --data 误当文件路径，才保留 --data-raw。
                    let flag = body.hasPrefix("@") ? "--data-raw" : "--data"
                    lines.append(flag + " " + shellQuote(body))
                }
            }
        }
        return lines.joined(separator: " \\\n  ")
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
