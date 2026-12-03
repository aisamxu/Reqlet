import Foundation

public enum CurlExporter {
    public static func command(for spec: RequestSpec) -> String {
        var first = "curl"
        if spec.method == .head {
            // -I 本身就是 HEAD，且 curl 不会发送 body；再写 -X HEAD 反而会让 curl 等待响应体。
            first += " -I"
        } else if spec.method != .get || spec.encodedBody != nil {
            // With a body curl defaults to POST, so a GET-with-body still needs an explicit -X.
            first += " -X " + spec.method.rawValue
        }
        first += " " + shellQuote(spec.url.trimmed)

        var lines = [first]
        for header in spec.effectiveHeaders where header.name.caseInsensitiveCompare("Cookie") != .orderedSame {
            lines.append("-H " + shellQuote("\(header.name): \(header.value)"))
        }
        // The request's own cookies (not the cookie jar's, which may hold your sessions).
        let cookies = spec.requestCookies
        if !cookies.isEmpty {
            lines.append("-b " + shellQuote(CookiePair.header(cookies)))
        }
        // HEAD 请求没有 body。
        if spec.method != .head, let body = spec.encodedBody {
            lines.append("--data-raw " + shellQuote(body))
        }
        return lines.joined(separator: " \\\n  ")
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
