import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// GitHub 上最新的一次发版。CI 每次合并到 main 都会发一个 `v<版本>-build.<构建号>` 的 Release，
/// 里面有未签名的 IPA 和给 SideStore / AltStore 用的软件源 `apps.json`。
public struct AppRelease: Equatable, Sendable {
    public var version: String
    public var build: Int?
    /// 未签名的 IPA。
    public var ipaURL: URL
    /// Release 页面，浏览器里打开下载。
    public var pageURL: URL
    public var publishedAt: Date?

    public init(version: String, build: Int?, ipaURL: URL, pageURL: URL, publishedAt: Date? = nil) {
        self.version = version
        self.build = build
        self.ipaURL = ipaURL
        self.pageURL = pageURL
        self.publishedAt = publishedAt
    }

    public static let repository = "awe0io/komari-ios"
    public static let latestAPI = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    /// 软件源地址：总是指向最新一次 Release 里的 apps.json，加一次以后 SideStore / AltStore 自己会跟着更新。
    public static let sourceURL = URL(string: "https://github.com/\(repository)/releases/latest/download/apps.json")!

    /// 从 tag 里拆出版本和构建号：`v0.1.6-build.42` → (`0.1.6`, 42)。认不出来返回 nil。
    public static func parseTag(_ tag: String) -> (version: String, build: Int?)? {
        var rest = Substring(tag.trimmingCharacters(in: .whitespaces))
        if rest.first == "v" || rest.first == "V" { rest = rest.dropFirst() }
        var build: Int?
        if let range = rest.range(of: "-build.") {
            build = Int(rest[range.upperBound...])
            rest = rest[..<range.lowerBound]
        }
        let parts = rest.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && Int($0) != nil }) else { return nil }
        return (String(rest), build)
    }

    /// 比当前装着的版本新吗。版本号逐位比较，版本一样再比构建号。
    public func isNewer(than version: String, build: Int?) -> Bool {
        let order = Self.compare(self.version, version)
        if order != .orderedSame { return order == .orderedDescending }
        guard let mine = self.build, let theirs = build else { return false }
        return mine > theirs
    }

    /// 按数字逐位比较版本号，位数不同时缺的当 0（1.0 == 1.0.0）。
    public static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let lhs = a.split(separator: ".").map { Int($0) ?? 0 }
        let rhs = b.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(lhs.count, rhs.count) {
            let x = index < lhs.count ? lhs[index] : 0
            let y = index < rhs.count ? rhs[index] : 0
            if x != y { return x < y ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    /// 解析 GitHub `releases/latest` 接口的返回。没有 IPA 的 Release 当作没有新版。
    public init?(github data: Data) {
        struct Payload: Decodable {
            struct Asset: Decodable {
                var name: String
                var browser_download_url: URL
            }
            var tag_name: String
            var html_url: URL
            var published_at: String?
            var draft: Bool?
            var prerelease: Bool?
            var assets: [Asset]
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              payload.draft != true, payload.prerelease != true,
              let tag = Self.parseTag(payload.tag_name),
              let ipa = payload.assets.first(where: { $0.name.lowercased().hasSuffix(".ipa") })
        else { return nil }
        self.init(
            version: tag.version,
            build: tag.build,
            ipaURL: ipa.browser_download_url,
            pageURL: payload.html_url,
            publishedAt: payload.published_at.flatMap { ISO8601DateFormatter().date(from: $0) }
        )
    }

    /// 查最新的 Release。还没发过版（404）时返回 nil。
    public static func latest(session: URLSession = .shared) async throws -> AppRelease? {
        var request = URLRequest(url: latestAPI, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Komari-iOS", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        guard let release = AppRelease(github: data) else { throw URLError(.cannotParseResponse) }
        return release
    }
}

/// 把 IPA 交给自签工具安装、把软件源加进去的链接。
public enum SideloadStore: String, CaseIterable, Sendable, Identifiable {
    case sideStore, altStore, trollStore

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .sideStore: "SideStore"
        case .altStore: "AltStore"
        case .trollStore: "TrollStore"
        }
    }

    /// 用来判断装没装（Info.plist 的 LSApplicationQueriesSchemes 要列出来）。
    public var scheme: String {
        switch self {
        case .sideStore: "sidestore"
        case .altStore: "altstore"
        case .trollStore: "apple-magnifier"
        }
    }

    /// 直接下载并安装这个 IPA。
    public func installURL(ipa: URL) -> URL? {
        link(host: "install", url: ipa)
    }

    /// 添加软件源。TrollStore 没有软件源，返回 nil。
    public func addSourceURL(_ source: URL) -> URL? {
        self == .trollStore ? nil : link(host: "source", url: source)
    }

    private func link(host: String, url: URL) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.queryItems = [URLQueryItem(name: "url", value: url.absoluteString)]
        // URLComponents 不转义 query 里的 : / ? & =，自签工具读到的 url 会被截断，这里自己转
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        components.percentEncodedQuery = "url=\(encoded)"
        return components.url
    }
}
