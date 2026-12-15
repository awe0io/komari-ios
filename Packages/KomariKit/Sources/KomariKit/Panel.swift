import Foundation

// 面板级别的管理功能：通知设置、登录设备、远程执行命令、日志。

// MARK: - 多语言文本

/// 面板里有的名字是纯字符串，有的是 {"en": ..., "zh_CN": ...}。
public struct LocalizedText: Decodable, Hashable, Sendable {
    public var text: String

    public init(_ text: String) { self.text = text }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let plain = try? container.decode(String.self) {
            text = plain
            return
        }
        let table = (try? container.decode([String: String].self)) ?? [:]
        // 解码器会把 zh_CN 转成 zhCN；zh-CN 原样保留
        text = table["zhCN"] ?? table["zh_CN"] ?? table["zh-CN"] ?? table["zh"] ?? table["en"] ?? table.values.first ?? ""
    }
}

// MARK: - 通知设置

/// 面板设置里和通知有关的几项。渠道的地址、密钥在各渠道自己的设置表单里（`channelConfiguration`）。
public struct NotificationSettings: Hashable, Sendable {
    public var enabled = false
    /// 通知渠道的 ID，例如 bark、telegram
    public var method = ""
    public var expireEnabled = false
    /// 到期前几天提醒
    public var expireLeadDays = 7
    public var loginNotification = false
    /// 流量用到百分之多少时提醒
    public var trafficLimitPercentage = 80

    public init() {}

    init(_ raw: RawSettings) {
        enabled = raw.notificationEnabled ?? false
        method = raw.notificationMethod ?? ""
        expireEnabled = raw.expireNotificationEnabled ?? false
        expireLeadDays = raw.expireNotificationLeadDays ?? 7
        loginNotification = raw.loginNotification ?? false
        trafficLimitPercentage = Int((raw.trafficLimitPercentage ?? 80).rounded())
    }

    /// 只返回改过的字段（面板的字段名）。
    public func changes(from original: NotificationSettings) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        if enabled != original.enabled { out["notification_enabled"] = .bool(enabled) }
        if method != original.method { out["notification_method"] = .string(method) }
        if expireEnabled != original.expireEnabled { out["expire_notification_enabled"] = .bool(expireEnabled) }
        if expireLeadDays != original.expireLeadDays { out["expire_notification_lead_days"] = .int(Int64(expireLeadDays)) }
        if loginNotification != original.loginNotification { out["login_notification"] = .bool(loginNotification) }
        if trafficLimitPercentage != original.trafficLimitPercentage {
            out["traffic_limit_percentage"] = .int(Int64(trafficLimitPercentage))
        }
        return out
    }
}

struct RawSettings: Decodable {
    var notificationEnabled: Bool?
    var notificationMethod: String?
    var expireNotificationEnabled: Bool?
    var expireNotificationLeadDays: Int?
    var loginNotification: Bool?
    var trafficLimitPercentage: Double?
}

/// 面板支持的一种通知渠道（Bark、Telegram、邮件……）。
public struct NotificationChannel: Decodable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    /// 渠道有地址、密钥这类能在表单里填的设置
    public var hasSettings: Bool

    public init(id: String, name: String, hasSettings: Bool = false) {
        self.id = id
        self.name = name
        self.hasSettings = hasSettings
    }

    private enum CodingKeys: String, CodingKey { case id, configuration }
    private struct Configuration: Decodable { var name: LocalizedText? }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        let configuration = try? c.decodeIfPresent(Configuration.self, forKey: .configuration)
        let text = configuration?.name?.text ?? ""
        name = text.isEmpty ? id : text
        let declaration = (try? c.decodeIfPresent(ManagedConfigDeclaration.self, forKey: .configuration)) ?? nil
        hasSettings = declaration?.hasFields ?? false
    }
}

// MARK: - 登录设备

/// 一次登录。`session` 是会话令牌，只用来让它下线：不显示、不打日志。
public struct LoginSession: Decodable, Identifiable, Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var id: String { session }

    public var session: String
    public var userAgent: String?
    public var ip: String?
    public var loginMethod: String?
    public var latestOnline: Date?
    public var latestUserAgent: String?
    public var latestIp: String?
    public var expires: Date?
    public var createdAt: Date?

    public init(session: String, userAgent: String? = nil, ip: String? = nil, loginMethod: String? = nil,
                latestOnline: Date? = nil, createdAt: Date? = nil) {
        self.session = session
        self.userAgent = userAgent
        self.ip = ip
        self.loginMethod = loginMethod
        self.latestOnline = latestOnline
        self.createdAt = createdAt
    }

    public var description: String { "LoginSession(\(device), \(lastIP))" }
    /// `debugPrint`、`String(reflecting:)` 也不能带出会话令牌
    public var debugDescription: String { description }

    public var lastIP: String {
        let latest = (latestIp ?? "").trimmingCharacters(in: .whitespaces)
        return latest.isEmpty ? (ip ?? "") : latest
    }

    public var lastSeen: Date? {
        if let latestOnline, latestOnline.isMeaningful { return latestOnline }
        if let createdAt, createdAt.isMeaningful { return createdAt }
        return nil
    }

    /// 从 User-Agent 猜设备和浏览器，例如“iPhone · Safari”“Windows · Chrome”。
    public var device: String {
        Self.device(from: latestUserAgent?.isEmpty == false ? latestUserAgent! : (userAgent ?? ""))
    }

    public var methodTitle: String {
        switch loginMethod ?? "" {
        case "password": return "密码登录"
        case "": return ""
        case let other where other.lowercased().contains("passkey"): return "通行密钥"
        case let other: return "\(other) 登录"
        }
    }

    static func device(from agent: String) -> String {
        if agent.isEmpty { return "未知设备" }
        if agent.hasPrefix("curl/") { return "curl" }
        if agent.contains("CFNetwork") && !agent.contains("Mozilla") { return "iOS App" }
        let system: String? = {
            if agent.contains("iPhone") { return "iPhone" }
            if agent.contains("iPad") { return "iPad" }
            if agent.contains("Android") { return "Android" }
            if agent.contains("Windows") { return "Windows" }
            if agent.contains("Macintosh") || agent.contains("Mac OS X") { return "Mac" }
            if agent.contains("Linux") { return "Linux" }
            return nil
        }()
        let browser: String? = {
            if agent.contains("Edg/") { return "Edge" }
            if agent.contains("Firefox/") || agent.contains("FxiOS") { return "Firefox" }
            if agent.contains("Chrome/") || agent.contains("CriOS") { return "Chrome" }
            if agent.contains("Safari/") { return "Safari" }
            return nil
        }()
        let parts = [system, browser].compactMap { $0 }
        if parts.isEmpty {
            return String(agent.split(separator: " ").first ?? Substring(agent))
        }
        return parts.joined(separator: " · ")
    }
}

public struct LoginSessions: Decodable, Hashable, Sendable {
    /// 当前这次请求用的会话（API Key 登录时为空）
    public var current: String
    public var data: [LoginSession]

    public init(current: String = "", data: [LoginSession] = []) {
        self.current = current
        self.data = data
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        current = try c.decodeIfPresent(String.self, forKey: .current) ?? ""
        data = try c.decodeIfPresent([LoginSession].self, forKey: .data) ?? []
    }

    private enum CodingKeys: String, CodingKey { case current, data }
}

// MARK: - 远程执行命令

public struct ExecStarted: Decodable, Hashable, Sendable {
    public var taskId: String
    public var clients: [String]?
    public var queuedClients: [String]?
}

/// 一台服务器上的执行结果。还没跑完时 `finishedAt` 为空。
public struct ExecResult: Decodable, Hashable, Sendable {
    public var client: String
    public var result: String?
    public var exitCode: Int?
    public var finishedAt: Date?

    public init(client: String, result: String? = nil, exitCode: Int? = nil, finishedAt: Date? = nil) {
        self.client = client
        self.result = result
        self.exitCode = exitCode
        self.finishedAt = finishedAt
    }

    public var isFinished: Bool {
        if let finishedAt, finishedAt.isMeaningful { return true }
        return exitCode != nil
    }
}

/// 执行过的一条命令。
public struct ExecTask: Decodable, Identifiable, Hashable, Sendable {
    public var id: String { taskId }
    public var taskId: String
    public var clients: [String]
    public var command: String
    public var results: [ExecResult]

    public init(taskId: String, clients: [String], command: String, results: [ExecResult] = []) {
        self.taskId = taskId
        self.clients = clients
        self.command = command
        self.results = results
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        taskId = try c.decode(String.self, forKey: .taskId)
        clients = try c.decodeIfPresent([String].self, forKey: .clients) ?? []
        command = try c.decodeIfPresent(String.self, forKey: .command) ?? ""
        results = try c.decodeIfPresent([ExecResult].self, forKey: .results) ?? []
    }

    private enum CodingKeys: String, CodingKey { case taskId, clients, command, results }
}

// MARK: - 日志

public struct PanelLog: Decodable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var ip: String?
    public var message: String
    /// info / warn / error
    public var msgType: String?
    public var time: Date?

    public init(id: Int, ip: String? = nil, message: String, msgType: String? = "info", time: Date? = nil) {
        self.id = id
        self.ip = ip
        self.message = message
        self.msgType = msgType
        self.time = time
    }
}

public struct PanelLogPage: Decodable, Hashable, Sendable {
    public var logs: [PanelLog]
    public var total: Int

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        logs = try c.decodeIfPresent([PanelLog].self, forKey: .logs) ?? []
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? logs.count
    }

    private enum CodingKeys: String, CodingKey { case logs, total }
}

// MARK: - 接口

public extension KomariClient {
    func notificationSettings() async throws -> NotificationSettings {
        NotificationSettings(try await rpc(RawSettings.self, method: "admin:getSettings"))
    }

    /// 只提交改过的字段。
    func editSettings(_ changes: [String: JSONValue]) async throws {
        guard !changes.isEmpty else { return }
        try await rpcVoid(method: "admin:editSettings", params: .object(changes))
    }

    func notificationChannels() async throws -> [NotificationChannel] {
        try await rpc([NotificationChannel]?.self, method: "admin:listNotificationChannels") ?? []
    }

    /// 用当前的通知设置发一条测试通知。
    func sendTestNotification() async throws {
        try await rpcVoid(method: "admin:testSendMessage")
    }

    func loginSessions() async throws -> LoginSessions {
        try await rpc(LoginSessions.self, method: "admin:getSessions")
    }

    func deleteSession(_ session: String) async throws {
        try await rpcVoid(method: "admin:deleteSession", params: .object(["session": .string(session)]))
    }

    /// 在这些服务器上执行命令。账号开了两步验证时要带验证码。
    func exec(command: String, clients: [String], twoFactorCode: String? = nil) async throws -> ExecStarted {
        var params: [String: JSONValue] = [
            "command": .string(command),
            "clients": .array(clients.map { .string($0) }),
        ]
        if let code = twoFactorCode?.trimmingCharacters(in: .whitespaces), !code.isEmpty {
            params["2fa_code"] = .string(code)
        }
        return try await rpc(ExecStarted.self, method: "admin:exec", params: .object(params))
    }

    func execResults(taskId: String) async throws -> [ExecResult] {
        try await rpc([ExecResult]?.self, method: "admin:getTaskResultsByTaskId",
                      params: .object(["task_id": .string(taskId)])) ?? []
    }

    func execHistory() async throws -> [ExecTask] {
        try await rpc([ExecTask]?.self, method: "admin:getTasks") ?? []
    }

    /// 日志，新的在前。`page` 从 1 开始。
    func logs(page: Int = 1, limit: Int = 50, query: String = "") async throws -> PanelLogPage {
        var params: [String: JSONValue] = ["page": .string(String(page)), "limit": .string(String(limit))]
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { params["q"] = .string(q) }
        return try await rpc(PanelLogPage.self, method: "admin:getLogs", params: .object(params))
    }
}
