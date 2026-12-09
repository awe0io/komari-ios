import Foundation

// 字段名和 Komari 服务端的 JSON 一一对应（解码时把 snake_case 转成 camelCase）。
// 除了 uuid 以外全部是可选的：不同版本的面板字段会有出入，缺一个字段不能让整个列表加载失败。

/// 节点的静态信息，来自 `common:getNodes`。
public struct Node: Codable, Identifiable, Hashable, Sendable {
    public var id: String { uuid }

    public var uuid: String
    public var name: String?
    public var cpuName: String?
    public var virtualization: String?
    public var arch: String?
    public var cpuCores: Int?
    public var cpuPhysicalCores: Int?
    public var os: String?
    public var kernelVersion: String?
    public var gpuName: String?
    public var region: String?
    public var memTotal: Double?
    public var swapTotal: Double?
    public var diskTotal: Double?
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

    public var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { return name }
        return String(uuid.prefix(8))
    }

    /// 和网页端一致：先按权重，再按名字。
    public static func displayOrder(_ a: Node, _ b: Node) -> Bool {
        let wa = a.weight ?? 0, wb = b.weight ?? 0
        if wa != wb { return wa < wb }
        return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
    }

    public var tagList: [String] {
        (tags ?? "")
            .split(whereSeparator: { $0 == ";" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// 节点最新一次上报的状态，来自 `common:getNodesLatestStatus`。
public struct NodeStatus: Codable, Hashable, Sendable {
    public var client: String?
    public var time: Date?
    public var cpu: Double?
    public var gpu: Double?
    public var ram: Double?
    public var ramTotal: Double?
    public var swap: Double?
    public var swapTotal: Double?
    public var load: Double?
    public var load5: Double?
    public var load15: Double?
    public var temp: Double?
    public var disk: Double?
    public var diskTotal: Double?
    /// 下载速度，字节/秒
    public var netIn: Double?
    /// 上传速度，字节/秒
    public var netOut: Double?
    public var netTotalUp: Double?
    public var netTotalDown: Double?
    public var process: Double?
    public var connections: Double?
    public var connectionsUdp: Double?
    public var online: Bool?
    public var uptime: Double?
    public var ping: [String: PingSummary]?

    public init(client: String? = nil) {
        self.client = client
    }

    public var isOnline: Bool { online ?? false }

    public var ramFraction: Double? { fraction(ram, ramTotal) }
    public var diskFraction: Double? { fraction(disk, diskTotal) }
    public var swapFraction: Double? { fraction(swap, swapTotal) }

    private func fraction(_ used: Double?, _ total: Double?) -> Double? {
        guard let used, let total, total > 0 else { return nil }
        return min(max(used / total, 0), 1)
    }
}

/// 某个延迟监测任务在一个节点上的近况。
public struct PingSummary: Codable, Hashable, Sendable {
    public var name: String?
    public var latest: Double?
    public var avg: Double?
    public var tail: Double?
    /// 丢包率，0–100
    public var loss: Double?
    public var min: Double?
    public var max: Double?
}

/// 一条历史负载记录，来自 `/api/records/load`。
public struct LoadRecord: Codable, Hashable, Sendable {
    public var client: String?
    public var time: Date
    public var cpu: Double?
    public var gpu: Double?
    public var ram: Double?
    public var ramTotal: Double?
    public var swap: Double?
    public var swapTotal: Double?
    public var load: Double?
    public var temp: Double?
    public var disk: Double?
    public var diskTotal: Double?
    public var netIn: Double?
    public var netOut: Double?
    public var netTotalUp: Double?
    public var netTotalDown: Double?
    public var trafficUp: Double?
    public var trafficDown: Double?
    public var process: Double?
    public var connections: Double?
    public var connectionsUdp: Double?
}

struct LoadHistory: Codable, Sendable {
    var count: Int?
    var records: [LoadRecord]?
}

/// 延迟历史，来自 `/api/records/ping`。
public struct PingHistory: Codable, Hashable, Sendable {
    public var count: Int?
    public var records: [PingPoint]?
    public var tasks: [PingTask]?

    public init(records: [PingPoint] = [], tasks: [PingTask] = []) {
        self.records = records
        self.tasks = tasks
    }
}

public struct PingPoint: Codable, Hashable, Sendable {
    public var taskId: Int
    public var time: Date
    /// 毫秒；小于 0 表示这次没有收到回应（丢包）
    public var value: Double
    public var client: String?

    public init(taskId: Int, time: Date, value: Double, client: String? = nil) {
        self.taskId = taskId
        self.time = time
        self.value = value
        self.client = client
    }

    public var isLost: Bool { value < 0 }
}

public struct PingTask: Codable, Hashable, Identifiable, Sendable {
    public var id: Int
    public var name: String?
    public var type: String?
    public var interval: Int?
    public var avg: Double?
    public var min: Double?
    public var max: Double?
    /// 丢包率，0–100
    public var loss: Double?
    public var total: Int?
    public var defaultOn: Bool?

    public var displayName: String { name ?? "任务 \(id)" }
}

/// 面板的公开设置，来自 `/api/public`。只取 App 用得到的字段。
public struct PublicSettings: Codable, Hashable, Sendable {
    public var sitename: String?
    public var description: String?
    public var privateSite: Bool?
    public var disablePasswordLogin: Bool?
    public var oauthEnable: Bool?
    public var recordEnabled: Bool?
    /// 负载记录保留的小时数
    public var recordPreserveTime: Int?
    /// 延迟记录保留的小时数
    public var pingRecordPreserveTime: Int?

    public init(sitename: String? = nil, recordPreserveTime: Int? = nil, pingRecordPreserveTime: Int? = nil) {
        self.sitename = sitename
        self.recordPreserveTime = recordPreserveTime
        self.pingRecordPreserveTime = pingRecordPreserveTime
    }
}

public struct VersionInfo: Codable, Hashable, Sendable {
    public var version: String?
    public var hash: String?

    public init(version: String?, hash: String? = nil) {
        self.version = version
        self.hash = hash
    }
}

/// 当前凭据对应的身份，来自 `common:getMe`。
public struct Me: Codable, Hashable, Sendable {
    public var loggedIn: Bool?
    public var username: String?
    /// 账号的 uuid，改账号密码时要用
    public var uuid: String?
    /// 开了两步验证
    public var twoFactorEnabled: Bool?

    public init(loggedIn: Bool? = nil, username: String? = nil, uuid: String? = nil, twoFactorEnabled: Bool? = nil) {
        self.loggedIn = loggedIn
        self.username = username
        self.uuid = uuid
        self.twoFactorEnabled = twoFactorEnabled
    }

    public var isLoggedIn: Bool { loggedIn ?? false }
    public var hasTwoFactor: Bool { twoFactorEnabled ?? false }

    // 解码器会把 2fa_enabled 转成 2faEnabled
    private enum CodingKeys: String, CodingKey {
        case loggedIn, username, uuid
        case twoFactorEnabled = "2faEnabled"
    }
}

// MARK: - 公开构造（App 的演示数据和预览要用）

public extension PingSummary {
    init(name: String? = nil, latest: Double? = nil, avg: Double? = nil, loss: Double? = nil, min: Double? = nil, max: Double? = nil) {
        self.name = name
        self.latest = latest
        self.avg = avg
        self.loss = loss
        self.min = min
        self.max = max
    }
}

public extension LoadRecord {
    init(
        client: String? = nil,
        time: Date,
        cpu: Double? = nil,
        ram: Double? = nil,
        load: Double? = nil,
        disk: Double? = nil,
        netIn: Double? = nil,
        netOut: Double? = nil,
        connections: Double? = nil,
        connectionsUdp: Double? = nil
    ) {
        self.client = client
        self.time = time
        self.cpu = cpu
        self.ram = ram
        self.load = load
        self.disk = disk
        self.netIn = netIn
        self.netOut = netOut
        self.connections = connections
        self.connectionsUdp = connectionsUdp
    }
}

public extension PingTask {
    init(id: Int, name: String? = nil, type: String? = nil, interval: Int? = nil, avg: Double? = nil, loss: Double? = nil) {
        self.id = id
        self.name = name
        self.type = type
        self.interval = interval
        self.avg = avg
        self.loss = loss
    }
}
