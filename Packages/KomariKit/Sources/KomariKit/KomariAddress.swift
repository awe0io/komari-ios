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
        // IPv6 地址带端口时要加方括号，不然分不清哪段是端口
        if url.host != nil, text.contains(":"), !text.hasPrefix("[") { text = "[\(text)]" }
        if let port = url.port { text += ":\(port)" }
        let path = url.path
        if !path.isEmpty, path != "/" { text += path }
        return text
    }

    /// 两个地址是不是同一个面板：协议、主机、端口（没写按协议的默认端口算）、路径（不管末尾斜杠）都一样。
    /// IPv6 带不带方括号、大小写都不影响。
    /// `allowingUpgrade`：`existing` 是 http、`candidate` 是同一台主机的 https 也算（只许升级，不许降级）。
    public static func isSamePanel(_ existing: URL, _ candidate: URL, allowingUpgrade: Bool = false) -> Bool {
        guard let a = Endpoint(existing), let b = Endpoint(candidate), a.host == b.host, a.path == b.path else {
            return false
        }
        if a.scheme == b.scheme { return a.port == b.port }
        guard allowingUpgrade, a.scheme == "http", b.scheme == "https" else { return false }
        // 升级时两边都用默认端口，或者写了同一个端口
        return (a.isDefaultPort && b.isDefaultPort) || existing.port == candidate.port
    }

    private struct Endpoint {
        var scheme: String
        var host: String
        var port: Int
        var path: String
        var isDefaultPort: Bool

        init?(_ url: URL) {
            guard let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty else { return nil }
            let defaultPort = scheme == "https" ? 443 : scheme == "http" ? 80 : nil
            guard let resolved = url.port ?? defaultPort else { return nil }
            var bare = host.lowercased()
            if bare.hasPrefix("["), bare.hasSuffix("]") { bare = String(bare.dropFirst().dropLast()) }
            var path = url.path
            while path.hasSuffix("/") { path.removeLast() }
            self.scheme = scheme
            self.host = bare
            self.port = resolved
            self.path = path
            self.isDefaultPort = resolved == defaultPort
        }
    }
}
