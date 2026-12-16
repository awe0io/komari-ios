import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// 远程管理：网页终端、文件管理、修改账号密码、主题和插件市场、备份下载。

// MARK: - 文件

/// 服务器上的一个文件或目录，由 agent 返回。
public struct RemoteFile: Decodable, Identifiable, Hashable, Sendable {
    public var id: String { path }
    public var name: String
    public var path: String
    public var isDir: Bool
    public var isSymlink: Bool
    public var size: Int64
    /// 例如 -rw-r--r--
    public var mode: String?
    /// 例如 0644
    public var modeOctal: String?
    public var owner: String?
    public var group: String?
    public var modifiedAt: Date?
    /// 软链接指向的路径
    public var target: String?

    public init(name: String, path: String, isDir: Bool, size: Int64 = 0, mode: String? = nil,
                owner: String? = nil, modifiedAt: Date? = nil) {
        self.name = name
        self.path = path
        self.isDir = isDir
        self.isSymlink = false
        self.size = size
        self.mode = mode
        self.modeOctal = nil
        self.owner = owner
        self.group = owner
        self.modifiedAt = modifiedAt
        self.target = nil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try c.decode(String.self, forKey: .path)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? (path as NSString).lastPathComponent
        isDir = (try? c.decodeIfPresent(Bool.self, forKey: .isDir)) ?? false
        isSymlink = (try? c.decodeIfPresent(Bool.self, forKey: .isSymlink)) ?? false
        size = (try? c.decodeIfPresent(Int64.self, forKey: .size)) ?? 0
        mode = try? c.decodeIfPresent(String.self, forKey: .mode)
        modeOctal = try? c.decodeIfPresent(String.self, forKey: .modeOctal)
        owner = try? c.decodeIfPresent(String.self, forKey: .owner)
        group = try? c.decodeIfPresent(String.self, forKey: .group)
        modifiedAt = try? c.decodeIfPresent(Date.self, forKey: .modifiedAt)
        target = try? c.decodeIfPresent(String.self, forKey: .target)
    }

    private enum CodingKeys: String, CodingKey {
        case name, path, isDir, isSymlink, size, mode, modeOctal, owner, group, modifiedAt, target
    }

    /// 父目录。根目录的父目录还是自己。
    public static func parent(of path: String) -> String {
        let trimmed = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        guard let slash = trimmed.lastIndex(of: "/") else { return "/" }
        let parent = String(trimmed[..<slash])
        return parent.isEmpty ? "/" : parent
    }

    /// 把名字拼到目录后面。
    public static func join(_ directory: String, _ name: String) -> String {
        directory.hasSuffix("/") ? directory + name : directory + "/" + name
    }
}

struct UploadStart: Decodable {
    var uploadId: String?
    var chunkSize: Int64?
    var chunkCount: Int64?
    var complete: Bool?
}

// MARK: - 市场

/// 主题或插件市场里的一项。
public struct MarketItem: Decodable, Identifiable, Hashable, Sendable {
    public var id: String { "\(sourceId ?? "")/\(short)" }
    public var short: String
    public var name: LocalizedText?
    public var description: LocalizedText?
    public var author: LocalizedText?
    public var version: String?
    public var category: String?
    public var url: String?
    public var preview: String?
    public var installable: Bool
    public var sourceId: String?
    public var sourceName: String?

    public init(short: String, name: String, description: String? = nil, author: String? = nil,
                version: String? = nil, sourceId: String = "official", sourceName: String? = nil) {
        self.short = short
        self.name = LocalizedText(name)
        self.description = description.map { LocalizedText($0) }
        self.author = author.map { LocalizedText($0) }
        self.version = version
        self.installable = true
        self.sourceId = sourceId
        self.sourceName = sourceName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        short = try c.decode(String.self, forKey: .short)
        name = try? c.decodeIfPresent(LocalizedText.self, forKey: .name)
        description = try? c.decodeIfPresent(LocalizedText.self, forKey: .description)
        author = try? c.decodeIfPresent(LocalizedText.self, forKey: .author)
        version = try? c.decodeIfPresent(String.self, forKey: .version)
        category = try? c.decodeIfPresent(String.self, forKey: .category)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        preview = try? c.decodeIfPresent(String.self, forKey: .preview)
        installable = (try? c.decodeIfPresent(Bool.self, forKey: .installable)) ?? true
        sourceId = try? c.decodeIfPresent(String.self, forKey: .sourceId)
        sourceName = try? c.decodeIfPresent(String.self, forKey: .sourceName)
    }

    private enum CodingKeys: String, CodingKey {
        case short, name, description, author, version, category, url, preview, installable, sourceId, sourceName
    }

    public var displayName: String {
        let text = name?.text.trimmingCharacters(in: .whitespaces) ?? ""
        return text.isEmpty ? short : text
    }

    /// 预览图，只认完整的 http(s) 地址。
    public var previewURL: URL? {
        guard let preview, preview.hasPrefix("http://") || preview.hasPrefix("https://") else { return nil }
        return URL(string: preview)
    }
}

struct ThemeCatalog: Decodable {
    var themes: [MarketItem]?
}

struct PluginCatalog: Decodable {
    var plugins: [MarketItem]?
}

// MARK: - 接口

public extension KomariClient {
    /// 上传、下载用的会话：超时放宽到一小时。
    static let transferSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 3600
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        #if !canImport(FoundationNetworking)
        return URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
        #else
        return URLSession(configuration: configuration)
        #endif
    }()

    // MARK: 账号

    /// 改用户名或密码。改密码后面板上所有登录会话都会失效。账号开了两步验证时改密码要带验证码。
    func updateAccount(uuid: String, username: String? = nil, password: String? = nil, twoFactorCode: String? = nil) async throws {
        var body: [String: JSONValue] = ["uuid": .string(uuid)]
        if let username { body["username"] = .string(username) }
        if let password { body["password"] = .string(password) }
        if let code = twoFactorCode?.trimmingCharacters(in: .whitespaces), !code.isEmpty {
            body["2fa_code"] = .string(code)
        }
        try await restVoid(path: "api/admin/update/user", method: "POST", body: .object(body))
    }

    // MARK: 终端

    /// 打开某台服务器终端的 WebSocket 请求。账号开了两步验证时要带验证码。
    ///
    /// - `clientID`：这台手机这次打开终端的标识，重连时面板凭它认出是同一个浏览器，旧连接还没断干净也让接上。
    /// - `requestID`：面板 `assigned` 消息给的会话编号。带上就是接回原来的 shell（面板保留 5 分钟），不用验证码。
    func terminalRequest(_ uuid: String, twoFactorCode: String? = nil,
                      clientID: String? = nil, requestID: String? = nil) -> URLRequest {
        var query: [URLQueryItem] = []
        if let requestID, !requestID.isEmpty {
            query.append(URLQueryItem(name: "request_id", value: requestID))
        } else if let code = twoFactorCode?.trimmingCharacters(in: .whitespaces), !code.isEmpty {
            query.append(URLQueryItem(name: "2fa_code", value: code))
        }
        if let clientID, !clientID.isEmpty {
            query.append(URLQueryItem(name: "client_id", value: clientID))
        }
        let http = endpoint("api/admin/client/\(uuid)/terminal", query: query)
        var components = URLComponents(url: http, resolvingAgainstBaseURL: false)
        let secure = components?.scheme?.lowercased() == "https"
        components?.scheme = secure ? "wss" : "ws"
        var request = makeRequest(components?.url ?? http)
        request.setValue(nil, forHTTPHeaderField: "Accept")
        // 面板会校验 WebSocket 的 Origin，空的不让连。IPv6 地址要加方括号
        if baseURL.host != nil {
            request.setValue(PanelWeb.origin(baseURL), forHTTPHeaderField: "Origin")
        }
        request.timeoutInterval = 30
        return request
    }

    // MARK: 文件

    func fileRoots(_ uuid: String) async throws -> [RemoteFile] {
        try await rpc([RemoteFile]?.self, method: "admin:fileListRoots",
                      params: .object(["uuid": .string(uuid), "path": .string("")])) ?? []
    }

    func listFiles(_ uuid: String, path: String) async throws -> [RemoteFile] {
        try await rpc([RemoteFile]?.self, method: "admin:fileList",
                      params: .object(["uuid": .string(uuid), "path": .string(path)])) ?? []
    }

    func makeDirectory(_ uuid: String, path: String) async throws {
        try await rpcVoid(method: "admin:fileMkdir", params: .object(["uuid": .string(uuid), "path": .string(path)]))
    }

    func deleteFile(_ uuid: String, path: String) async throws {
        try await rpcVoid(method: "admin:fileDelete", params: .object(["uuid": .string(uuid), "path": .string(path)]))
    }

    func moveFile(_ uuid: String, from source: String, to destination: String) async throws {
        try await rpcVoid(method: "admin:fileMove", params: .object([
            "uuid": .string(uuid), "source": .string(source), "destination": .string(destination),
        ]))
    }

    func copyFile(_ uuid: String, from source: String, to destination: String) async throws {
        try await rpcVoid(method: "admin:fileCopy", params: .object([
            "uuid": .string(uuid), "source": .string(source), "destination": .string(destination),
        ]))
    }

    /// `mode` 是八进制，例如 "0644"。
    func changeMode(_ uuid: String, path: String, mode: String) async throws {
        try await rpcVoid(method: "admin:fileChmod", params: .object([
            "uuid": .string(uuid), "path": .string(path), "mode": .string(mode),
        ]))
    }

    /// 把服务器上的文件下载到本机临时目录，返回本地路径。
    /// `progress` 随时回报已经收到的字节数（Linux 上不回报）。取消外面的 Task 就停止下载。
    func downloadFile(_ uuid: String, path: String,
                      progress: (@Sendable (Int64) -> Void)? = nil) async throws -> URL {
        let name = (path as NSString).lastPathComponent
        return try await download(path: "api/admin/client/\(uuid)/file/download",
                                  query: [URLQueryItem(name: "path", value: path)],
                                  fallbackName: name.isEmpty ? "download" : name,
                                  progress: progress)
    }

    /// 分块上传本机文件到服务器上的 `path`。`progress` 在每块传完后回调 0...1。
    func uploadFile(_ uuid: String, to path: String, from fileURL: URL,
                    progress: @escaping @Sendable (Double) -> Void) async throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let endpointPath = "api/admin/client/\(uuid)/file/upload"
        let preferredChunk: Int64 = 4 * 1024 * 1024

        let start = try await restSend(
            UploadStart.self, path: endpointPath,
            query: [URLQueryItem(name: "operation", value: "init")],
            json: .object(["path": .string(path), "size": .int(size), "chunk_size": .int(preferredChunk)])
        )
        if start.complete == true {
            progress(1)
            return
        }
        guard let uploadID = start.uploadId else { throw KomariError.decoding("面板没有返回上传编号") }
        let chunkSize = max(start.chunkSize ?? preferredChunk, 1)
        let count = start.chunkCount ?? (size + chunkSize - 1) / chunkSize

        do {
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }
            for index in 0..<count {
                try Task.checkCancellation()
                try handle.seek(toOffset: UInt64(index * chunkSize))
                let data = try handle.read(upToCount: Int(chunkSize)) ?? Data()
                var request = makeRequest(
                    endpoint(endpointPath, query: [
                        URLQueryItem(name: "operation", value: "chunk"),
                        URLQueryItem(name: "upload_id", value: uploadID),
                        URLQueryItem(name: "chunk_index", value: String(index)),
                    ]),
                    method: "POST",
                    body: data
                )
                request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                let (raw, response) = try await transfer(request)
                guard (200..<300).contains(response.statusCode) else {
                    throw errorFromBody(status: response.statusCode, data: raw)
                }
                progress(Double(index + 1) / Double(max(count, 1)))
            }
            _ = try await restSend(
                RestStatus.self, path: endpointPath,
                query: [URLQueryItem(name: "operation", value: "merge")],
                json: .object(["upload_id": .string(uploadID)])
            )
        } catch {
            // 失败或取消了，告诉面板放弃这次上传，不留半截文件。
            // 取消时当前任务已经是取消状态，在这里直接发请求会立刻抛 CancellationError、根本发不出去，
            // 所以放到不继承取消状态的独立任务里发，不等它
            let client = self
            Task.detached {
                _ = try? await client.restSend(
                    RestStatus.self, path: endpointPath,
                    query: [URLQueryItem(name: "operation", value: "cancel")],
                    json: .object(["upload_id": .string(uploadID)])
                )
            }
            throw error
        }
    }

    // MARK: 备份

    /// 下载面板的备份（zip），返回本地路径。
    func downloadBackup() async throws -> URL {
        let stamp = Date().formatted(.iso8601.year().month().day())
        return try await download(path: "api/admin/download/backup", query: [], fallbackName: "komari-backup-\(stamp).zip")
    }

    // MARK: 市场

    func themeMarket(refresh: Bool = false) async throws -> [MarketItem] {
        let query = refresh ? [URLQueryItem(name: "refresh", value: "true")] : []
        return try await rest(ThemeCatalog.self, path: "api/admin/theme/market/catalog", query: query).themes ?? []
    }

    func installTheme(_ item: MarketItem) async throws {
        try await restVoid(path: "api/admin/theme/market/install", method: "POST", body: .object([
            "source_id": .string(item.sourceId ?? ""), "short": .string(item.short),
        ]))
    }

    func pluginMarket(refresh: Bool = false) async throws -> [MarketItem] {
        let query = refresh ? [URLQueryItem(name: "refresh", value: "true")] : []
        return try await rest(PluginCatalog.self, path: "api/admin/plugin/market/catalog", query: query).plugins ?? []
    }

    func installPlugin(_ item: MarketItem) async throws {
        try await restVoid(path: "api/admin/plugin/market/install", method: "POST", body: .object([
            "source_id": .string(item.sourceId ?? ""), "short": .string(item.short),
        ]))
    }
}

// MARK: - 传输

extension KomariClient {
    /// 上传下载用的会话：用默认会话的客户端换成超时更长的传输会话；测试传进来的会话照用。
    var transferURLSession: URLSession {
        session === Self.sharedSession ? Self.transferSession : session
    }

    /// 发 JSON，解出面板返回的 data。
    func restSend<T: Decodable>(_ type: T.Type, path: String, query: [URLQueryItem] = [],
                                method: String = "POST", json: JSONValue) async throws -> T {
        let body = try JSONEncoder().encode(json)
        let (data, response) = try await transfer(makeRequest(endpoint(path, query: query), method: method, body: body))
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
        if let value = envelope.data { return value }
        // 有的接口成功时只回 status
        if let empty = try? JSONDecoder.komari().decode(T.self, from: Data("{}".utf8)) { return empty }
        throw KomariError.decoding("响应里没有 data")
    }

    /// 用传输会话发请求，错误统一成 `KomariError`。
    func transfer(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await transferURLSession.data(for: request)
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

    /// 下载到 `Downloads` 下。文件名优先用面板给的。用完调 `Downloads.discard`。
    func download(path: String, query: [URLQueryItem], fallbackName: String,
                  progress: (@Sendable (Int64) -> Void)? = nil) async throws -> URL {
        let request = makeRequest(endpoint(path, query: query))
        let temporary: URL
        let http: HTTPURLResponse
        do {
            #if canImport(FoundationNetworking)
            let (location, response) = try await transferURLSession.download(for: request)
            #else
            let delegate = progress.map(ReceivedBytesObserver.init)
            let (location, response) = try await transferURLSession.download(for: request, delegate: delegate)
            #endif
            guard let response = response as? HTTPURLResponse else {
                throw KomariError.transport("服务器的响应无法识别")
            }
            temporary = location
            http = response
        } catch let error as KomariError {
            throw error
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw KomariError.from(error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw KomariError.transport("下载失败：\(error.localizedDescription)")
        }
        guard (200..<300).contains(http.statusCode) else {
            // 出错时的响应体只用来读错误信息：最多读 64 KB，读完就删
            let data = (try? FileHandle(forReadingFrom: temporary)).flatMap { handle in
                defer { try? handle.close() }
                return try? handle.read(upToCount: 64 * 1024)
            } ?? Data()
            try? FileManager.default.removeItem(at: temporary)
            throw errorFromBody(status: http.statusCode, data: data)
        }
        let name = Self.filename(fromDisposition: http.value(forHTTPHeaderField: "Content-Disposition")) ?? fallbackName
        let destination: URL
        do {
            destination = try Downloads.destination(for: name, fallback: fallbackName)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
        do {
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            // 连同刚建的空文件夹一起删
            try? FileManager.default.removeItem(at: temporary)
            Downloads.discard(destination)
            throw error
        }
        return destination
    }

    /// 从 Content-Disposition 里取文件名，支持 filename*=UTF-8''…
    static func filename(fromDisposition header: String?) -> String? {
        guard let header else { return nil }
        for part in header.split(separator: ";") {
            let item = part.trimmingCharacters(in: .whitespaces)
            if item.lowercased().hasPrefix("filename*=") {
                let value = item.dropFirst("filename*=".count)
                let encoded = value.components(separatedBy: "''").last ?? String(value)
                if let decoded = encoded.removingPercentEncoding, !decoded.isEmpty { return decoded }
            }
        }
        for part in header.split(separator: ";") {
            let item = part.trimmingCharacters(in: .whitespaces)
            if item.lowercased().hasPrefix("filename=") {
                let value = item.dropFirst("filename=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                if !value.isEmpty { return value }
            }
        }
        return nil
    }
}

#if !canImport(FoundationNetworking)
/// 下载时盯着已经收到的字节数。面板转发 agent 的文件流，不一定带 Content-Length，
/// 所以只报字节数，比例由调用方按文件大小算。
private final class ReceivedBytesObserver: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Int64) -> Void
    private let lock = NSLock()
    private var observation: NSKeyValueObservation?

    init(_ report: @escaping @Sendable (Int64) -> Void) {
        self.report = report
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let report = self.report
        let observation = task.observe(\.countOfBytesReceived, options: [.new]) { task, _ in
            report(task.countOfBytesReceived)
        }
        lock.withLock { self.observation = observation }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.withLock {
            observation?.invalidate()
            observation = nil
        }
    }
}
#endif
