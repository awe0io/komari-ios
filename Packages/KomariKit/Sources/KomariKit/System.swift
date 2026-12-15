import Foundation

// 面板本身的管理：站点设置、主题、插件、数据库，以及每台服务器的流量周期。

// MARK: - 站点设置

/// 面板设置里和站点有关的几项。通知相关的在 `NotificationSettings`。
public struct SiteSettings: Hashable, Sendable {
    public var sitename = ""
    public var description = ""
    /// 私有站点：访客要登录才能看
    public var privateSite = false
    /// 访客页面显示服务器 IP
    public var sendIpToGuest = false
    public var geoIpEnabled = true
    /// ipinfo、mmdb、ip-api、geojs
    public var geoIpProvider = "ipinfo"
    /// 当前主题的短名称
    public var theme = "default"

    public init() {}

    init(_ raw: RawSiteSettings) {
        sitename = raw.sitename ?? ""
        description = raw.description ?? ""
        privateSite = raw.privateSite ?? false
        sendIpToGuest = raw.sendIpAddrToGuest ?? false
        geoIpEnabled = raw.geoIpEnabled ?? true
        geoIpProvider = raw.geoIpProvider ?? "ipinfo"
        theme = raw.theme ?? "default"
    }

    /// 只返回改过的字段（面板的字段名）。主题单独用 `setTheme` 切换。
    public func changes(from original: SiteSettings) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        if sitename != original.sitename { out["sitename"] = .string(sitename) }
        if description != original.description { out["description"] = .string(description) }
        if privateSite != original.privateSite { out["private_site"] = .bool(privateSite) }
        if sendIpToGuest != original.sendIpToGuest { out["send_ip_addr_to_guest"] = .bool(sendIpToGuest) }
        if geoIpEnabled != original.geoIpEnabled { out["geo_ip_enabled"] = .bool(geoIpEnabled) }
        if geoIpProvider != original.geoIpProvider { out["geo_ip_provider"] = .string(geoIpProvider) }
        return out
    }

    public static let geoIpProviders: [GeoIpProvider] = [
        GeoIpProvider(id: "ipinfo", name: "IPinfo"),
        GeoIpProvider(id: "mmdb", name: "本地数据库（MaxMind）"),
        GeoIpProvider(id: "ip-api", name: "ip-api.com"),
        GeoIpProvider(id: "geojs", name: "GeoJS"),
    ]
}

public struct GeoIpProvider: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

struct RawSiteSettings: Decodable {
    var sitename: String?
    var description: String?
    var privateSite: Bool?
    var sendIpAddrToGuest: Bool?
    var geoIpEnabled: Bool?
    var geoIpProvider: String?
    var theme: String?
}

// MARK: - 主题

public struct PanelTheme: Decodable, Identifiable, Hashable, Sendable {
    public var id: String { short }
    public var short: String
    public var name: LocalizedText?
    public var description: LocalizedText?
    public var author: LocalizedText?
    public var version: String?

    public init(short: String, name: String, description: String? = nil, author: String? = nil, version: String? = nil) {
        self.short = short
        self.name = LocalizedText(name)
        self.description = description.map { LocalizedText($0) }
        self.author = author.map { LocalizedText($0) }
        self.version = version
    }

    public var displayName: String {
        let text = name?.text.trimmingCharacters(in: .whitespaces) ?? ""
        return text.isEmpty ? short : text
    }
}

// MARK: - 插件

public struct PanelPlugin: Decodable, Identifiable, Hashable, Sendable {
    public var id: String { short }
    public var short: String
    public var name: LocalizedText?
    public var description: LocalizedText?
    public var author: LocalizedText?
    public var version: String?
    public var url: String?
    public var enabled: Bool
    public var running: Bool
    public var lastError: String?
    /// 插件自带的页面（后台侧栏里那些）
    public var pages: [PluginPage] = []
    /// 插件声明了能在表单里改的设置
    public var hasSettings = false

    public init(short: String, name: String, description: String? = nil, author: String? = nil, version: String? = nil,
                enabled: Bool, running: Bool, lastError: String? = nil, pages: [PluginPage] = [], hasSettings: Bool = false) {
        self.short = short
        self.name = LocalizedText(name)
        self.description = description.map { LocalizedText($0) }
        self.author = author.map { LocalizedText($0) }
        self.version = version
        self.enabled = enabled
        self.running = running
        self.lastError = lastError
        self.pages = pages
        self.hasSettings = hasSettings
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        short = try c.decode(String.self, forKey: .short)
        name = try? c.decodeIfPresent(LocalizedText.self, forKey: .name)
        description = try? c.decodeIfPresent(LocalizedText.self, forKey: .description)
        author = try? c.decodeIfPresent(LocalizedText.self, forKey: .author)
        version = try? c.decodeIfPresent(String.self, forKey: .version)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        running = (try? c.decodeIfPresent(Bool.self, forKey: .running)) ?? false
        lastError = try? c.decodeIfPresent(String.self, forKey: .lastError)
        pages = ((try? c.decodeIfPresent([PluginPage].self, forKey: .pages)) ?? nil)?
            .filter { $0.visibility == "admin" || $0.visibility == "public" } ?? []
        hasSettings = ((try? c.decodeIfPresent(ManagedConfigDeclaration.self, forKey: .configuration)) ?? nil)?.hasFields ?? false
    }

    private enum CodingKeys: String, CodingKey {
        case short, name, description, author, version, url, enabled, running, lastError, pages, configuration
    }

    public var displayName: String {
        let text = name?.text.trimmingCharacters(in: .whitespaces) ?? ""
        return text.isEmpty ? short : text
    }

    /// 启用了但没跑起来，或者上次出过错。
    public var hasProblem: Bool {
        (enabled && !running) || !(lastError ?? "").isEmpty
    }
}

/// 启用插件的结果：插件申请的权限变了，要先确认。
public enum PluginToggleResult: Sendable {
    case done
    case needsApproval
}

struct PluginToggleResponse: Decodable {
    var requiresApproval: Bool?
}

struct RestStatus: Decodable {
    var status: String?
    var message: String?
}

struct PluginLogsResponse: Decodable {
    var logs: String?
}

// MARK: - 数据库

public struct DatabaseUsage: Decodable, Hashable, Sendable {
    public struct Part: Decodable, Hashable, Sendable {
        public var driver: String?
        public var size: Int64?

        public init(driver: String?, size: Int64?) {
            self.driver = driver
            self.size = size
        }
    }

    public var size: Int64?
    public var main: Part?
    public var monitoring: Part?
    public var localTotal: Int64?

    public init(size: Int64?, main: Part?, monitoring: Part?) {
        self.size = size
        self.main = main
        self.monitoring = monitoring
        self.localTotal = nil
    }

    /// 能算出来的总大小。
    public var total: Int64? {
        if let localTotal { return localTotal }
        let parts = [main?.size, monitoring?.size].compactMap { $0 }
        return parts.isEmpty ? size : parts.reduce(0, +)
    }
}

public struct VacuumResult: Decodable, Hashable, Sendable {
    public var before: Int64?
    public var after: Int64?
    public var allSucceeded: Bool?

    public init(before: Int64?, after: Int64?, allSucceeded: Bool?) {
        self.before = before
        self.after = after
        self.allSucceeded = allSucceeded
    }

    /// 腾出来的空间，算不出来就是 nil。
    public var reclaimed: Int64? {
        guard let before, let after else { return nil }
        return max(before - after, 0)
    }
}

// MARK: - 流量周期

/// 一台服务器的流量统计周期和本周期用量。
public struct ClientTraffic: Decodable, Hashable, Sendable {
    public enum Mode: String, CaseIterable, Identifiable, Sendable {
        /// 跟着 agent 自己的统计（agent 重启或换月时归零）
        case agent
        /// 每月固定一天重置
        case monthly
        /// 每隔固定天数重置
        case fixedDays = "fixed_days"
        /// 不自动重置，手动清零
        case manual

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .agent: "跟随探针"
            case .monthly: "每月重置"
            case .fixedDays: "按天数重置"
            case .manual: "手动重置"
            }
        }

        public var explanation: String {
            switch self {
            case .agent: "用探针自己统计的流量，探针重启后会从零开始。"
            case .monthly: "每月在选定的那天零点重新统计。"
            case .fixedDays: "从起始日开始，每隔固定天数重新统计。"
            case .manual: "一直累计，直到你手动重置。"
            }
        }
    }

    public var mode: String?
    public var resetDay: Int?
    public var intervalDays: Int?
    public var anchorDate: String?
    public var timezone: String?
    public var cycleStartAt: String?
    public var cycleEndAt: String?
    public var effectiveUp: Int64?
    public var effectiveDown: Int64?
    public var trafficLimit: Int64?
    public var trafficLimitType: String?

    public init(mode: Mode, resetDay: Int = 1, intervalDays: Int = 30, anchorDate: String? = nil,
                cycleStart: Date? = nil, cycleEnd: Date? = nil, up: Int64, down: Int64,
                limit: Int64 = 0, limitType: String = "sum") {
        self.mode = mode.rawValue
        self.resetDay = resetDay
        self.intervalDays = intervalDays
        self.anchorDate = anchorDate
        self.cycleStartAt = cycleStart.map { ISO8601DateFormatter().string(from: $0) }
        self.cycleEndAt = cycleEnd.map { ISO8601DateFormatter().string(from: $0) }
        self.effectiveUp = up
        self.effectiveDown = down
        self.trafficLimit = limit
        self.trafficLimitType = limitType
    }

    public var cycleMode: Mode { Mode(rawValue: mode ?? "") ?? .agent }
    public var cycleStart: Date? { cycleStartAt.flatMap(KomariDate.parse) }
    public var cycleEnd: Date? { cycleEndAt.flatMap(KomariDate.parse) }
    public var up: Int64 { max(effectiveUp ?? 0, 0) }
    public var down: Int64 { max(effectiveDown ?? 0, 0) }

    /// 按限额的计算方式算出来的已用量。没写计算方式时按面板的默认值“取大”算，和详情页一致。
    public var used: Int64 {
        switch (trafficLimitType ?? "max").lowercased() {
        case "sum": up + down
        case "min": min(up, down)
        case "up": up
        case "down": down
        default: max(up, down)
        }
    }

    public var usedFraction: Double? {
        guard let limit = trafficLimit, limit > 0 else { return nil }
        return Double(used) / Double(limit)
    }
}

/// 修改流量周期时提交的内容。
public struct TrafficCycleUpdate: Hashable, Sendable {
    public var mode: ClientTraffic.Mode
    public var resetDay: Int
    public var intervalDays: Int
    /// yyyy-MM-dd，按天数重置时的起始日
    public var anchorDate: String?

    public init(mode: ClientTraffic.Mode, resetDay: Int, intervalDays: Int, anchorDate: String?) {
        self.mode = mode
        self.resetDay = resetDay
        self.intervalDays = intervalDays
        self.anchorDate = anchorDate
    }

    public init(_ traffic: ClientTraffic) {
        mode = traffic.cycleMode
        resetDay = min(max(traffic.resetDay ?? 1, 1), 31)
        intervalDays = max(traffic.intervalDays ?? 30, 1)
        anchorDate = traffic.anchorDate
    }
}

// MARK: - 接口

public extension KomariClient {
    func siteSettings() async throws -> SiteSettings {
        SiteSettings(try await rpc(RawSiteSettings.self, method: "admin:getSettings"))
    }

    func themes() async throws -> [PanelTheme] {
        try await rest([PanelTheme]?.self, path: "api/admin/theme/list") ?? []
    }

    func setTheme(_ short: String) async throws {
        try await restVoid(path: "api/admin/theme/set", query: [URLQueryItem(name: "theme", value: short)])
    }

    func plugins() async throws -> [PanelPlugin] {
        try await rpc([PanelPlugin]?.self, method: "admin:listPlugins") ?? []
    }

    /// 启用或停用插件。插件申请的权限和上次批准的不一样时，要用 `approved: true` 再调一次。
    func setPlugin(_ short: String, enabled: Bool, approved: Bool = false) async throws -> PluginToggleResult {
        var params: [String: JSONValue] = ["short": .string(short), "enabled": .bool(enabled)]
        if approved { params["approved"] = .bool(true) }
        let response = try await rpc(PluginToggleResponse?.self, method: "admin:setPluginEnabled", params: .object(params))
        return response?.requiresApproval == true ? .needsApproval : .done
    }

    func deletePlugin(_ short: String) async throws {
        try await rpcVoid(method: "admin:deletePlugin", params: .object(["short": .string(short)]))
    }

    func pluginLogs(_ short: String) async throws -> String {
        try await rpc(PluginLogsResponse.self, method: "admin:getPluginLogs", params: .object(["short": .string(short)])).logs ?? ""
    }

    func databaseUsage() async throws -> DatabaseUsage {
        try await rpc(DatabaseUsage.self, method: "admin:getDatabaseSize")
    }

    func vacuumDatabase() async throws -> VacuumResult {
        try await rpc(VacuumResult.self, method: "admin:vacuumDatabase")
    }

    /// 清空所有服务器的负载记录（图表里的历史）。
    func clearLoadRecords() async throws {
        try await rpcVoid(method: "admin:clearRecords")
    }

    /// 清空所有负载和延迟记录。
    func clearAllRecords() async throws {
        try await rpcVoid(method: "admin:clearAllRecords")
    }

    /// 批量开关离线通知。
    func setOfflineNotifications(_ uuids: [String], enabled: Bool) async throws {
        guard !uuids.isEmpty else { return }
        try await rpcVoid(method: enabled ? "admin:enableOfflineNotification" : "admin:disableOfflineNotification",
                          params: .array(uuids.map { .string($0) }))
    }

    func traffic(_ uuid: String) async throws -> ClientTraffic {
        try await rpc(ClientTraffic.self, method: "admin:getClientTraffic", params: .object(["uuid": .string(uuid)]))
    }

    func updateTrafficCycle(_ uuid: String, _ update: TrafficCycleUpdate) async throws {
        var params: [String: JSONValue] = [
            "uuid": .string(uuid),
            "mode": .string(update.mode.rawValue),
            "reset_day": .int(Int64(update.resetDay)),
            "interval_days": .int(Int64(update.intervalDays)),
            "timezone": .string(TimeZone.current.identifier),
            "preserve_current_usage": .bool(true),
        ]
        if update.mode == .fixedDays, let anchor = update.anchorDate, !anchor.isEmpty {
            params["anchor_date"] = .string(anchor)
        }
        try await rpcVoid(method: "admin:updateClientTrafficConfig", params: .object(params))
    }

    /// 从现在开始重新统计本周期的流量。
    func resetTrafficCycle(_ uuid: String) async throws {
        try await rpcVoid(method: "admin:resetClientTrafficCycle", params: .object(["uuid": .string(uuid)]))
    }
}
