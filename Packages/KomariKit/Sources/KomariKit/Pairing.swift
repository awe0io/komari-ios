import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 面板后台“绑定 App”页面上的二维码：`komari://pair?v=1&url=<面板地址>&code=<绑定码>&name=<站点名>`。
///
/// 绑定码 5 分钟有效、只能用一次，由面板上的“Komari App 扫码绑定”插件签发。
public struct PairingLink: Hashable, Sendable, Identifiable {
    public var id: String { code }
    public var url: URL
    public var code: String
    public var name: String?

    public init(url: URL, code: String, name: String? = nil) {
        self.url = url
        self.code = code
        self.name = name
    }

    /// 认不出来就返回 nil。
    public init?(_ string: String) {
        guard let components = URLComponents(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "komari",
              (components.host ?? "").lowercased() == "pair" || components.path.lowercased().hasSuffix("pair")
        else { return nil }
        func value(_ name: String) -> String? {
            components.queryItems?.first { $0.name == name }?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let address = value("url"), let code = value("code"), !code.isEmpty,
              var url = URL(string: address), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil
        else { return nil }
        // 面板地址只保留到路径：去掉查询、片段、账号密码和末尾的斜杠
        if var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.query = nil
            parts.fragment = nil
            parts.user = nil
            parts.password = nil
            var path = parts.percentEncodedPath
            while path.hasSuffix("/") { path.removeLast() }
            parts.percentEncodedPath = path
            if let cleaned = parts.url { url = cleaned }
        }
        self.url = url
        self.code = code
        let name = value("name") ?? ""
        self.name = name.isEmpty ? nil : name
    }
}

/// 领取成功：这台手机专属的面板会话。
public struct PairingClaim: Decodable, Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var sessionToken: String
    public var expiresAt: Date?
    public var sitename: String?

    public var description: String { "PairingClaim(\(sitename ?? "-"))" }
    /// `debugPrint`、`String(reflecting:)` 也不能带出会话令牌
    public var debugDescription: String { description }
}

private struct PairingFailure: Decodable {
    var ok: Bool?
    var code: String?
    var message: String?
}

public extension KomariClient {
    /// 拿绑定码向插件领取会话。`device` 是在面板上显示的设备名。
    static func claimPairing(
        _ link: PairingLink,
        device: String,
        session: URLSession = KomariClient.sharedSession
    ) async throws -> PairingClaim {
        let client = KomariClient(baseURL: link.url, credential: .none, session: session)
        let body = try JSONEncoder().encode(["code": link.code, "device": device])
        let (data, response) = try await client.send(
            client.makeRequest(client.endpoint("api/komari-app/claim"), method: "POST", body: body)
        )
        if (200..<300).contains(response.statusCode) {
            do {
                return try JSONDecoder.komari().decode(PairingClaim.self, from: data)
            } catch {
                throw decodingFailure(error, data: data)
            }
        }
        if let failure = try? JSONDecoder().decode(PairingFailure.self, from: data), failure.ok == false {
            throw KomariError.server(failure.message ?? "绑定失败（\(failure.code ?? "\(response.statusCode)")）")
        }
        if response.statusCode == 404 {
            throw KomariError.server("面板上没有启用“Komari App 扫码绑定”插件")
        }
        throw client.errorFromBody(status: response.statusCode, data: data)
    }
}
