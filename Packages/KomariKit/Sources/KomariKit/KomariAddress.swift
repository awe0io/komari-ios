import Foundation

/// 把用户随手输入的面板地址整理成可以请求的 URL。
public enum KomariAddress {
    /// 写了协议就只返回这一个；没写就依次返回 https 和 http 两个候选。
    /// 会去掉多余的斜杠、网页里的 `#/...` 片段、查询参数和结尾的 `/admin`。
    public static func candidates(from input: String) -> [URL] {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return [] }

        if let hash = text.firstIndex(of: "#") { text = String(text[..<hash]) }
        if let question = text.firstIndex(of: "?") { text = String(text[..<question]) }

        let lower = text.lowercased()
        let schemes: [String]
        if lower.hasPrefix("https://") {
            schemes = ["https"]
            text = String(text.dropFirst("https://".count))
        } else if lower.hasPrefix("http://") {
            schemes = ["http"]
            text = String(text.dropFirst("http://".count))
        } else if lower.contains("://") {
            return []
        } else {
            schemes = ["https", "http"]
        }

        while text.hasSuffix("/") { text.removeLast() }
        for suffix in ["/admin", "/api"] where text.lowercased().hasSuffix(suffix) {
            text.removeLast(suffix.count)
            while text.hasSuffix("/") { text.removeLast() }
        }
        guard !text.isEmpty else { return [] }

        return schemes.compactMap { scheme in
            guard let url = URL(string: "\(scheme)://\(text)"),
                  let host = url.host, !host.isEmpty
            else { return nil }
            return url
        }
    }

    /// 列表里显示用的简短地址，例如 `status.example.com` 或 `10.0.0.2:25774`。
    public static func display(_ url: URL) -> String {
        var text = url.host ?? url.absoluteString
        if let port = url.port { text += ":\(port)" }
        let path = url.path
        if !path.isEmpty, path != "/" { text += path }
        return text
    }
}
