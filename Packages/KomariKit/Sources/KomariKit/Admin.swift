import Foundation

// MARK: - 任意 JSON

/// JSON-RPC 的参数。管理接口要发数组、数字、null 这些，字典装不下。
public enum JSONValue: Encodable, Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

// MARK: - 服务器

/// 管理后台里的一台服务器。比公开的 `Node` 多了备注、IP 和 agent 令牌。
public struct ManagedClient: Codable, Identifiable, Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var id: String { uuid }

    public var uuid: String
    /// agent 令牌。只用来拼安装命令：不显示、不存、不打日志。
    public var token: String?
    public var name: String?
    public var cpuName: String?
    public var virtualization: String?
    public var arch: String?
    public var cpuCores: Int?
    public var os: String?
    public var kernelVersion: String?
    public var gpuName: String?
    public var ipv4: String?
    public var ipv6: String?
    public var region: String?
    public var remark: String?
    public var publicRemark: String?
    public var memTotal: Double?
    public var swapTotal: Double?
    public var diskTotal: Double?
    public var version: String?
    public var weight: Int?
    public var price: Double?
    public var billingCycle: Int?
    public var autoRenewal: Bool?
    public var currency: String?
    public var expiredAt: Date?
    public var group: String?
    public var tags: String?
    public var hidden: Bool?
    public var trafficLimit: Double?
    public var trafficLimitType: String?
    public var createdAt: Date?
    public var updatedAt: Date?

    public init(uuid: String, name: String? = nil) {
        self.uuid = uuid
        self.name = name
    }

    // 打印时不带令牌
    public var description: String { "ManagedClient(\(uuid), \(name ?? "-"))" }
    public var debugDescription: String { description }

    public var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { return name }
        return String(uuid.prefix(8))
    }

    /// 刚添加、还没装 agent 的服务器没有系统信息。
    public var hasReported: Bool {
        !(os ?? "").isEmpty || (cpuCores ?? 0) > 0
    }

    public static func displayOrder(_ a: ManagedClient, _ b: ManagedClient) -> Bool {
        let wa = a.weight ?? 0, wb = b.weight ?? 0
        if wa != wb { return wa < wb }
        return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
    }
}

/// 刚添加的服务器：面板分配的 UUID 和 agent 令牌。
public struct NewClient: Codable, Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var uuid: String
    public var token: String

    public init(uuid: String, token: String) {
        self.uuid = uuid
        self.token = token
    }

    public var description: String { "NewClient(\(uuid))" }
    /// `debugPrint`、`String(reflecting:)` 也不能带出令牌
    public var debugDescription: String { description }
}

/// 服务器上可以在 App 里改的那些设置。
public struct ClientSettings: Hashable, Sendable {
    public var name = ""
    public var region = ""
    public var group = ""
    /// 分号分隔，和网页后台一样
    public var tags = ""
    public var hidden = false
    public var remark = ""
    public var publicRemark = ""
    /// 0 不显示，-1 免费
    public var price: Double = 0
    public var currency = "$"
    /// 天数；-1 一次性
    public var billingCycle = 30
    public var expiredAt: Date?
    public var autoRenewal = false
    /// 字节；0 不限
    public var trafficLimit: Double = 0
    public var trafficLimitType = "max"

    public init() {}

    public init(_ client: ManagedClient) {
        name = client.name ?? ""
        region = client.region ?? ""
        group = client.group ?? ""
        tags = client.tags ?? ""
        hidden = client.hidden ?? false
        remark = client.remark ?? ""
        publicRemark = client.publicRemark ?? ""
        price = client.price ?? 0
        currency = (client.currency ?? "").isEmpty ? "$" : client.currency!
        billingCycle = client.billingCycle ?? 0
        expiredAt = client.expiredAt.flatMap { $0.isMeaningful ? $0 : nil }
        autoRenewal = client.autoRenewal ?? false
        trafficLimit = client.trafficLimit ?? 0
        trafficLimitType = (client.trafficLimitType ?? "").isEmpty ? "max" : client.trafficLimitType!
    }

    /// 和 `original` 比，只返回改过的字段（用面板的字段名），没改就是空的。
    public func changes(from original: ClientSettings) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        func text(_ key: String, _ new: String, _ old: String) {
            let value = new.trimmingCharacters(in: .whitespacesAndNewlines)
            if value != old.trimmingCharacters(in: .whitespacesAndNewlines) { out[key] = .string(value) }
        }
        text("name", name, original.name)
        text("region", region, original.region)
        text("group", group, original.group)
        text("tags", Self.normalizedTags(tags), Self.normalizedTags(original.tags))
        text("remark", remark, original.remark)
        text("public_remark", publicRemark, original.publicRemark)
        text("currency", currency, original.currency)
        text("traffic_limit_type", trafficLimitType, original.trafficLimitType)
        if hidden != original.hidden { out["hidden"] = .bool(hidden) }
        if autoRenewal != original.autoRenewal { out["auto_renewal"] = .bool(autoRenewal) }
        if price != original.price { out["price"] = .double(price) }
        if billingCycle != original.billingCycle { out["billing_cycle"] = .int(Int64(billingCycle)) }
        if trafficLimit != original.trafficLimit {
            out["traffic_limit"] = .int(Self.bytes(trafficLimit))
        }
        if expiredAt != original.expiredAt {
            out["expired_at"] = expiredAt.map { .string(KomariDate.format($0)) } ?? .null
        }
        return out
    }

    /// 流量限额换成整数字节。填了特别大的数（比如一千万 TB）也不能让 Int64 转换崩溃，封顶到 Int64.max。
    public static func bytes(_ value: Double) -> Int64 {
        guard value.isFinite else { return value > 0 ? .max : 0 }
        let rounded = max(0, value.rounded())
        // Double(Int64.max) 实际是 2^63，等于它也会溢出
        return rounded < Double(Int64.max) ? Int64(rounded) : .max
    }

    /// 只把 `edited` 相对 `original` 改过的字段叠到自己身上。
    /// 编辑页打开时拿的是旧快照，没动过的字段不能把别处已经保存的新值盖回去。
    public func merging(_ edited: ClientSettings, since original: ClientSettings) -> ClientSettings {
        var out = self
        func take<T: Equatable>(_ key: WritableKeyPath<ClientSettings, T>) {
            if edited[keyPath: key] != original[keyPath: key] { out[keyPath: key] = edited[keyPath: key] }
        }
        take(\.name); take(\.region); take(\.group); take(\.tags); take(\.hidden)
        take(\.remark); take(\.publicRemark); take(\.price); take(\.currency)
        take(\.billingCycle); take(\.expiredAt); take(\.autoRenewal)
        take(\.trafficLimit); take(\.trafficLimitType)
        return out
    }

    /// 一次提交（`failed`，相对 `original`）失败了：它改过的字段退回旧值，
    /// 但之后又有更新的提交改过的字段（自己身上已经不是 `failed` 的值）不动。
    public func restoring(failed: ClientSettings, original: ClientSettings) -> ClientSettings {
        var out = self
        func back<T: Equatable>(_ key: WritableKeyPath<ClientSettings, T>) {
            if failed[keyPath: key] != original[keyPath: key], self[keyPath: key] == failed[keyPath: key] {
                out[keyPath: key] = original[keyPath: key]
            }
        }
        back(\.name); back(\.region); back(\.group); back(\.tags); back(\.hidden)
        back(\.remark); back(\.publicRemark); back(\.price); back(\.currency)
        back(\.billingCycle); back(\.expiredAt); back(\.autoRenewal)
        back(\.trafficLimit); back(\.trafficLimitType)
        return out
    }

    /// “web; db ,,cache” → “web;db;cache”
    public static func normalizedTags(_ raw: String) -> String {
        raw.split(whereSeparator: { $0 == ";" || $0 == "," || $0 == "，" || $0 == "；" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ";")
    }
}

// MARK: - 延迟监测任务

public struct PingTaskConfig: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var weight: Int
    public var name: String
    /// 参与监测的服务器 UUID
    public var clients: [String]
    /// 新添加的服务器自动加入
    public var defaultOn: Bool
    /// icmp / tcp / http
    public var type: String
    public var target: String
    /// 秒
    public var interval: Int

    public init(id: Int = 0, weight: Int = 0, name: String = "", clients: [String] = [], defaultOn: Bool = false,
                type: String = "icmp", target: String = "", interval: Int = 60) {
        self.id = id
        self.weight = weight
        self.name = name
        self.clients = clients
        self.defaultOn = defaultOn
        self.type = type
        self.target = target
        self.interval = interval
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int.self, forKey: .id) ?? 0
        weight = try c.decodeIfPresent(Int.self, forKey: .weight) ?? 0
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        clients = try c.decodeIfPresent([String].self, forKey: .clients) ?? []
        defaultOn = try c.decodeIfPresent(Bool.self, forKey: .defaultOn) ?? false
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "icmp"
        target = try c.decodeIfPresent(String.self, forKey: .target) ?? ""
        interval = try c.decodeIfPresent(Int.self, forKey: .interval) ?? 60
    }

    public var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && !target.trimmingCharacters(in: .whitespaces).isEmpty
            && interval > 0
    }

    var json: JSONValue {
        .object([
            "id": .int(Int64(id)),
            "weight": .int(Int64(weight)),
            "name": .string(name.trimmingCharacters(in: .whitespaces)),
            "clients": .array(clients.map { .string($0) }),
            "default_on": .bool(defaultOn),
            "type": .string(type),
            "target": .string(target.trimmingCharacters(in: .whitespaces)),
            "interval": .int(Int64(interval)),
        ])
    }

    public static let types = ["icmp", "tcp", "http"]

    public static func typeTitle(_ type: String) -> String {
        switch type {
        case "icmp": return "ICMP"
        case "tcp": return "TCP"
        case "http": return "HTTP"
        default: return type.uppercased()
        }
    }

    /// 目标的示例写法
    public static func targetPlaceholder(_ type: String) -> String {
        switch type {
        case "tcp": return "1.1.1.1:443"
        case "http": return "https://example.com"
        default: return "1.1.1.1"
        }
    }
}

// MARK: - 离线通知

public struct OfflineNotificationConfig: Codable, Hashable, Sendable {
    public var client: String
    public var enable: Bool
    /// 掉线多少秒后才通知
    public var gracePeriod: Int
    public var lastNotified: Date?

    public init(client: String, enable: Bool = false, gracePeriod: Int = 180, lastNotified: Date? = nil) {
        self.client = client
        self.enable = enable
        self.gracePeriod = gracePeriod
        self.lastNotified = lastNotified
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        client = try c.decode(String.self, forKey: .client)
        enable = try c.decodeIfPresent(Bool.self, forKey: .enable) ?? false
        gracePeriod = try c.decodeIfPresent(Int.self, forKey: .gracePeriod) ?? 180
        lastNotified = try c.decodeIfPresent(Date.self, forKey: .lastNotified)
    }

    var json: JSONValue {
        .object([
            "client": .string(client),
            "enable": .bool(enable),
            "grace_period": .int(Int64(max(1, gracePeriod))),
        ])
    }
}

// MARK: - 安装命令

/// 和网页后台“一键部署”生成的 Linux 安装命令一致。
public enum AgentInstall {
    public static let scriptURL = "https://raw.githubusercontent.com/komari-monitor/komari-agent/refs/heads/main/install.sh"

    /// agent 连接面板用的地址：面板设置了脚本域名就用它，否则用 App 里填的地址。
    public static func endpoint(scriptDomain: String?, panel: URL) -> String {
        let domain = (scriptDomain ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !domain.isEmpty {
            let trimmed = domain.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
            // 只认真正的 http:// 和 https://（不分大小写）：httpbin.org 这种域名不算写了协议
            let lower = trimmed.lowercased()
            return lower.hasPrefix("http://") || lower.hasPrefix("https://") ? trimmed : "http://" + trimmed
        }
        return panel.absoluteString.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
    }

    public static func linuxCommand(endpoint: String, token: String) -> String {
        "wget -qO- \(quote(scriptURL)) | sudo bash -s -- " + ["-e", endpoint, "-t", token].map(quote).joined(separator: " ")
    }

    /// 和网页端的 shellQuote 一样：没有特殊字符就原样，否则用单引号包起来。
    static func quote(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "''" }
        let unsafe = CharacterSet(charactersIn: "\"'\\$`!#&*();<>?[]^{|}~").union(.whitespacesAndNewlines)
        if trimmed.rangeOfCharacter(from: unsafe) == nil { return trimmed }
        return "'" + trimmed.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

// MARK: - 接口

struct TaskIDResult: Decodable {
    var taskId: Int
}

struct TokenResult: Decodable {
    var token: String
}

struct ScriptDomainSettings: Decodable {
    var scriptDomain: String?
}

public extension KomariClient {
    /// 所有服务器，包括隐藏的。需要管理员身份（API Key 或账号登录）。
    func managedClients() async throws -> [ManagedClient] {
        try await rpc([ManagedClient].self, method: "admin:listClients").sorted(by: ManagedClient.displayOrder)
    }

    func managedClient(_ uuid: String) async throws -> ManagedClient {
        try await rpc(ManagedClient.self, method: "admin:getClient", params: .object(["uuid": .string(uuid)]))
    }

    func addClient(name: String) async throws -> NewClient {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await rpc(NewClient.self, method: "admin:addClient", params: .object(["name": .string(trimmed)]))
    }

    /// 只提交改过的字段。
    func editClient(_ uuid: String, changes: [String: JSONValue]) async throws {
        guard !changes.isEmpty else { return }
        var params = changes
        params["uuid"] = .string(uuid)
        try await rpcVoid(method: "admin:editClient", params: .object(params))
    }

    func removeClient(_ uuid: String) async throws {
        try await rpcVoid(method: "admin:removeClient", params: .object(["uuid": .string(uuid)]))
    }

    func clientToken(_ uuid: String) async throws -> String {
        try await rpc(TokenResult.self, method: "admin:getClientToken", params: .object(["uuid": .string(uuid)])).token
    }

    /// 按给定顺序重排：权重从 0 开始依次加一。
    func orderClients(_ uuids: [String]) async throws {
        var weights: [String: JSONValue] = [:]
        for (index, uuid) in uuids.enumerated() { weights[uuid] = .int(Int64(index)) }
        try await rpcVoid(method: "admin:orderClients", params: .object(weights))
    }

    /// 面板设置里的脚本域名（安装命令用）。
    func scriptDomain() async throws -> String? {
        try await rpc(ScriptDomainSettings.self, method: "admin:getSettings").scriptDomain
    }

    func pingTasks() async throws -> [PingTaskConfig] {
        try await rpc([PingTaskConfig]?.self, method: "admin:getAllPingTasks") ?? []
    }

    /// 返回新任务的 ID。
    func addPingTask(_ task: PingTaskConfig) async throws -> Int {
        let params: JSONValue = .object([
            "name": .string(task.name.trimmingCharacters(in: .whitespaces)),
            "target": .string(task.target.trimmingCharacters(in: .whitespaces)),
            "type": .string(task.type),
            "interval": .int(Int64(task.interval)),
            "clients": .array(task.clients.map { .string($0) }),
            "default_on": .bool(task.defaultOn),
        ])
        return try await rpc(TaskIDResult.self, method: "admin:addPingTask", params: params).taskId
    }

    func editPingTask(_ task: PingTaskConfig) async throws {
        try await rpcVoid(method: "admin:editPingTask", params: .object(["tasks": .array([task.json])]))
    }

    func deletePingTasks(_ ids: [Int]) async throws {
        try await rpcVoid(method: "admin:deletePingTask", params: .object(["id": .array(ids.map { .int(Int64($0)) })]))
    }

    func offlineNotifications() async throws -> [OfflineNotificationConfig] {
        try await rpc([OfflineNotificationConfig]?.self, method: "admin:listOfflineNotifications") ?? []
    }

    func setOfflineNotification(_ config: OfflineNotificationConfig) async throws {
        try await rpcVoid(method: "admin:editOfflineNotification", params: .array([config.json]))
    }
}

public extension ManagedClient {
    /// 拷贝用的 IP：有 IPv4 用 IPv4，只有 IPv6 的机器用 IPv6。
    var address: String? {
        [ipv4, ipv6]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }
}
