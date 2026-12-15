import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 访问面板时带的身份。
public enum Credential: Sendable, Equatable {
    /// 游客，只能看到公开的节点
    case none
    /// 面板后台设置里生成的 API Key，作为 `Authorization: Bearer` 发送
    case apiKey(String)
    /// 账号密码登录后拿到的 `session_token`
    case session(String)
}

/// Komari 面板的只读客户端。
///
/// 实时数据用 `POST /api/rpc2` 轮询，不走 WebSocket：
/// 面板的 WebSocket 会校验 Origin，而且只认 Cookie 不认 API Key；普通 HTTP 请求两种身份都认。
public struct KomariClient: Sendable {
    public let baseURL: URL
    public var credential: Credential
    let session: URLSession

    public init(baseURL: URL, credential: Credential = .none, session: URLSession = KomariClient.sharedSession) {
        self.baseURL = baseURL
        self.credential = credential
        self.session = session
    }

    /// 不存 Cookie、不走缓存：登录态由调用方自己保存，每次请求显式带上。
    public static let sharedSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        #if !canImport(FoundationNetworking)
        configuration.waitsForConnectivity = false  // Linux 上是只读的
        return URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
        #else
        return URLSession(configuration: configuration)
        #endif
    }()

    // MARK: - 接口

    public func version() async throws -> VersionInfo {
        try await rest(VersionInfo.self, path: "api/version")
    }

    public func publicSettings() async throws -> PublicSettings {
        try await rest(PublicSettings.self, path: "api/public")
    }

    public func me() async throws -> Me {
        try await rpc(Me.self, method: "common:getMe")
    }

    /// 所有节点（登录后包含隐藏节点），按网页端的顺序排好。
    public func nodes() async throws -> [Node] {
        let map = try await rpc([String: Node].self, method: "common:getNodes")
        return map.map { key, node in
            var node = node
            if node.uuid.isEmpty { node.uuid = key }
            return node
        }
        .sorted(by: Node.displayOrder)
    }

    /// 每个节点最新一次上报的状态，键是节点 uuid。
    public func latestStatus() async throws -> [String: NodeStatus] {
        let map = try await rpc([String: NodeStatus].self, method: "common:getNodesLatestStatus")
        var result: [String: NodeStatus] = [:]
        for (key, status) in map {
            result[status.client ?? key] = status
        }
        return result
    }

    /// 最近若干小时的负载记录，按时间排好。
    public func loadHistory(uuid: String, hours: Int) async throws -> [LoadRecord] {
        let history = try await rest(
            LoadHistory.self,
            path: "api/records/load",
            query: [URLQueryItem(name: "uuid", value: uuid), URLQueryItem(name: "hours", value: String(hours))]
        )
        return (history.records ?? []).sorted { $0.time < $1.time }
    }

    /// 最近若干小时的延迟记录。
    public func pingHistory(uuid: String, hours: Int) async throws -> PingHistory {
        var history = try await rest(
            PingHistory.self,
            path: "api/records/ping",
            query: [URLQueryItem(name: "uuid", value: uuid), URLQueryItem(name: "hours", value: String(hours))]
        )
        history.records = (history.records ?? []).sorted { $0.time < $1.time }
        history.tasks = (history.tasks ?? []).sorted { $0.id < $1.id }
        return history
    }

    /// 账号密码登录，返回 `session_token`。
    public static func login(
        baseURL: URL,
        username: String,
        password: String,
        twoFactorCode: String? = nil,
        session: URLSession = KomariClient.sharedSession
    ) async throws -> String {
        let client = KomariClient(baseURL: baseURL, credential: .none, session: session)
        var body: [String: String] = ["username": username, "password": password]
        if let code = twoFactorCode?.trimmingCharacters(in: .whitespaces), !code.isEmpty {
            body["2fa_code"] = code
        }
        let request = client.makeRequest(
            client.endpoint("api/login"),
            method: "POST",
            body: try JSONEncoder().encode(body)
        )
        let (data, response) = try await client.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw client.errorFromBody(status: response.statusCode, data: data)
        }
        // 解码器的 snake_case 转换也会作用在字典的键上，所以两种写法都查一下
        if let result = try? JSONDecoder.komari().decode(RestEnvelope<LoginResult>.self, from: data),
           let cookies = result.data?.setCookie,
           let token = cookies["session_token"] ?? cookies["sessionToken"], !token.isEmpty {
            return token
        }
        if let header = response.value(forHTTPHeaderField: "Set-Cookie"),
           let token = Self.sessionToken(fromSetCookie: header) {
            return token
        }
        throw KomariError.decoding("登录成功但没有拿到会话")
    }

    /// 根据用户输入的地址找到面板：写了协议就只试这一个；没写就先试 https，再试 http。
    public static func probe(
        _ input: String,
        session: URLSession = KomariClient.sharedSession
    ) async throws -> (url: URL, version: VersionInfo) {
        let candidates = KomariAddress.candidates(from: input)
        guard !candidates.isEmpty else { throw KomariError.invalidAddress }
        var firstError: Error?
        for url in candidates {
            do {
                let version = try await KomariClient(baseURL: url, session: session).version()
                return (url, version)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // 能连上但不是 Komari，比连不上更有参考价值
                if case KomariError.notKomari = error { firstError = error }
                if firstError == nil { firstError = error }
            }
        }
        throw firstError ?? KomariError.notKomari
    }

    // MARK: - 请求

    func endpoint(_ path: String, query: [URLQueryItem] = []) -> URL {
        var url = baseURL
        for component in path.split(separator: "/") {
            url.appendPathComponent(String(component))
        }
        guard !query.isEmpty, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        components.queryItems = query
        // URLComponents 会留着字面的 +，面板（Gin 的 c.Query）按表单语义把它解成空格：
        // 下载 C++.txt 会变成请求 "C  .txt"。空格已经编码成 %20，剩下的 + 都来自参数本身
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url ?? url
    }

    func makeRequest(_ url: URL, method: String = "GET", body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        switch credential {
        case .none:
            break
        case .apiKey(let key):
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .session(let token):
            request.setValue("session_token=\(token)", forHTTPHeaderField: "Cookie")
        }
        return request
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw KomariError.transport("服务器的响应无法识别")
            }
            return (data, http)
        } catch let error as KomariError {
            throw error
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw KomariError.from(error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw KomariError.transport("连接失败：\(error.localizedDescription)")
        }
    }

    func rest<T: Decodable>(_ type: T.Type, path: String, query: [URLQueryItem] = []) async throws -> T {
        let (data, response) = try await send(makeRequest(endpoint(path, query: query)))
        guard (200..<300).contains(response.statusCode) else {
            throw errorFromBody(status: response.statusCode, data: data)
        }
        let envelope: RestEnvelope<T>
        do {
            envelope = try JSONDecoder.komari().decode(RestEnvelope<T>.self, from: data)
        } catch {
            throw Self.decodingFailure(error, data: data)
        }
        if let status = envelope.status, status != "success" {
            throw KomariError.fromResponse(status: response.statusCode, message: envelope.message)
        }
        guard let value = envelope.data else {
            throw KomariError.decoding("响应里没有 data")
        }
        return value
    }

    /// REST 写操作：只看是否成功，不要返回内容。
    func restVoid(path: String, query: [URLQueryItem] = [], method: String = "GET", body: JSONValue? = nil) async throws {
        let data = try body.map { try JSONEncoder().encode($0) }
        let (raw, response) = try await send(makeRequest(endpoint(path, query: query), method: method, body: data))
        guard (200..<300).contains(response.statusCode) else {
            throw errorFromBody(status: response.statusCode, data: raw)
        }
        // 空响应算成功；有内容就必须是面板的 JSON。反向代理、登录网关返回 200 的网页时不能当成“成功”
        guard !raw.allSatisfy({ [0x20, 0x09, 0x0A, 0x0D].contains($0) }) else { return }
        let envelope: RestStatus
        do {
            envelope = try JSONDecoder.komari().decode(RestStatus.self, from: raw)
        } catch {
            throw Self.decodingFailure(error, data: raw)
        }
        if let status = envelope.status, status != "success" {
            throw KomariError.fromResponse(status: response.statusCode, message: envelope.message)
        }
    }

    func rpc<T: Decodable>(_ type: T.Type, method: String, params: JSONValue = .object([:])) async throws -> T {
        let data = try await rpcCall(method: method, params: params)
        let decoder = JSONDecoder.komari()
        do {
            let envelope = try decoder.decode(RPCSuccess<T>.self, from: data)
            return envelope.result
        } catch {
            throw Self.decodingFailure(error, data: data)
        }
    }

    /// 不转换键名的读取：结果里有面板原样保存的键（比如插件设置的 `session_days`），不能改成驼峰。
    func rpcPlain<T: Decodable>(_ type: T.Type, method: String, params: JSONValue = .object([:])) async throws -> T {
        let data = try await rpcCall(method: method, params: params)
        do {
            return try JSONDecoder().decode(RPCSuccess<T>.self, from: data).result
        } catch {
            throw Self.decodingFailure(error, data: data)
        }
    }

    /// 写操作：成功时面板不返回内容。
    func rpcVoid(method: String, params: JSONValue = .object([:])) async throws {
        let data = try await rpcCall(method: method, params: params)
        // 必须是 JSON-RPC 的回应。代理、登录网关返回 200 的网页时不能当成“成功”
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["jsonrpc"] != nil || object.keys.contains("result")
        else {
            throw Self.decodingFailure(KomariError.decoding("不是 JSON-RPC 的回应"), data: data)
        }
    }

    /// 发请求并把 JSON-RPC 错误转成 `KomariError`，返回原始响应体。
    private func rpcCall(method: String, params: JSONValue) async throws -> Data {
        let body = try JSONEncoder().encode(RPCRequest(method: method, params: params))
        let (data, response) = try await send(makeRequest(endpoint("api/rpc2"), method: "POST", body: body))

        if let failure = try? JSONDecoder().decode(RPCFailure.self, from: data), let error = failure.error {
            switch error.code {
            case -32601:
                throw KomariError.unsupported("这个接口（\(method)）")
            // -32040 没登录，-32041 没权限（比如游客调管理接口）
            case 401, 403, -32040, -32041:
                throw KomariError.unauthorized(error.message)
            default:
                throw KomariError.server(error.message ?? "面板返回了错误（\(error.code ?? 0)）")
            }
        }
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 404 { throw KomariError.unsupported("实时数据接口") }
            throw errorFromBody(status: response.statusCode, data: data)
        }
        return data
    }

    func errorFromBody(status: Int, data: Data) -> KomariError {
        let body = try? JSONDecoder().decode(ErrorBody.self, from: data)
        return KomariError.fromResponse(status: status, message: body?.message ?? body?.error)
    }

    static func decodingFailure(_ error: Error, data: Data) -> KomariError {
        // 返回的是网页而不是 JSON，说明地址不是 Komari 的接口
        let head = String(decoding: data.prefix(64), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if head.hasPrefix("<") { return .notKomari }
        if let decodingError = error as? DecodingError {
            switch decodingError {
            case .keyNotFound(let key, _):
                return .decoding("缺少字段 \(key.stringValue)")
            case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
                let path = context.codingPath.map(\.stringValue).joined(separator: ".")
                return .decoding(path.isEmpty ? context.debugDescription : "字段 \(path)")
            @unknown default:
                break
            }
        }
        return .decoding(error.localizedDescription)
    }

    static func sessionToken(fromSetCookie header: String) -> String? {
        for part in header.split(whereSeparator: { $0 == ";" || $0 == "," }) {
            let pair = part.trimmingCharacters(in: .whitespaces)
            if pair.hasPrefix("session_token=") {
                let token = String(pair.dropFirst("session_token=".count))
                return token.isEmpty ? nil : token
            }
        }
        return nil
    }
}

// MARK: - 报文

struct RestEnvelope<T: Decodable>: Decodable {
    var status: String?
    var message: String?
    var data: T?
}

struct ErrorBody: Decodable {
    var status: String?
    var message: String?
    var error: String?
}

struct LoginResult: Decodable {
    var setCookie: [String: String]?

    enum CodingKeys: String, CodingKey {
        case setCookie = "set-cookie"
    }
}

struct RPCRequest: Encodable {
    var jsonrpc = "2.0"
    var id = 1
    var method: String
    var params: JSONValue
}

struct RPCFailure: Decodable {
    struct Body: Decodable {
        var code: Int?
        var message: String?
    }
    var error: Body?
}

struct RPCSuccess<T: Decodable>: Decodable {
    var result: T
}

// MARK: - 重定向

/// 跟随重定向时的凭据规则：请求里手动加的 `Cookie`、`Authorization` 只发给原来那台主机，
/// 跳到别的主机、或者从 HTTPS 降到 HTTP 时去掉，免得面板被劫持或配错时把登录凭据送出去。
enum RedirectPolicy {
    static func sanitize(_ request: URLRequest, from original: URL?) -> URLRequest {
        guard let original, let target = request.url else { return strip(request) }
        let sameHost = bare(original.host) == bare(target.host) && !bare(target.host).isEmpty
        let downgrade = original.scheme?.lowercased() == "https" && target.scheme?.lowercased() != "https"
        return sameHost && !downgrade ? request : strip(request)
    }

    private static func strip(_ request: URLRequest) -> URLRequest {
        var request = request
        request.setValue(nil, forHTTPHeaderField: "Cookie")
        request.setValue(nil, forHTTPHeaderField: "Authorization")
        return request
    }

    private static func bare(_ host: String?) -> String {
        var text = (host ?? "").lowercased()
        if text.hasPrefix("["), text.hasSuffix("]") { text = String(text.dropFirst().dropLast()) }
        return text
    }
}

#if !canImport(FoundationNetworking)
final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        RedirectPolicy.sanitize(request, from: task.originalRequest?.url ?? response.url)
    }
}
#endif
