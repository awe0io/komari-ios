import Foundation

// App 和小组件、灵动岛共用的数据。小组件进程拿不到钥匙串里的登录信息，
// 所以由 App 在刷新时把一份“快照”写进 App Group，小组件只读快照。

/// 一台服务器此刻的样子，够首页状态句和小组件用。
struct ServerSummary: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    /// 国旗 emoji
    var region: String?
    var isOnline: Bool
    /// 0...1
    var cpu: Double?
    var ram: Double?
    var disk: Double?
    var netIn: Double?
    var netOut: Double?
    var uptime: Double?
    var lastSeen: Date?
    var expiresAt: Date?
    var style: ServerStyle?
}

/// 首页和小组件顶上那句话。
struct Headline: Codable, Hashable {
    /// `stale`：快照太久没更新，不知道现在怎样，用中性色
    enum Tone: String, Codable { case good, warning, bad, stale }

    var text: String
    var detail: String?
    var tone: Tone

    /// 离线 → 用量过高 → 快到期 → 一切正常。
    static func make(_ servers: [ServerSummary], now: Date = Date()) -> Headline? {
        guard !servers.isEmpty else { return nil }
        let offline = servers.filter { !$0.isOnline }
        if offline.count == 1, let server = offline.first {
            var detail: String?
            if let seen = server.lastSeen, seen.timeIntervalSince1970 > 0 {
                let gap = now.timeIntervalSince(seen)
                detail = gap < 60 ? "刚刚断开" : "已经 \(Self.duration(gap)) 没有消息"
            }
            return Headline(text: "\(server.name) 离线了", detail: detail, tone: .bad)
        }
        if offline.count > 1 {
            let names = offline.prefix(3).map(\.name).joined(separator: "、")
            return Headline(text: "\(offline.count) 台服务器离线", detail: offline.count > 3 ? "\(names) 等" : names, tone: .bad)
        }
        let hot: [(ServerSummary, String, Double)] = servers.flatMap { server in
            [("CPU", server.cpu), ("内存", server.ram), ("硬盘", server.disk)].compactMap { title, value in
                guard let value, value >= 0.9 else { return nil }
                return (server, title, value)
            }
        }
        if let (server, title, value) = hot.max(by: { $0.2 < $1.2 }) {
            let others = Set(hot.map { $0.0.id }).subtracting([server.id]).count
            let detail = others == 0 ? "其他服务器都正常" : "另外还有 \(others) 台用量过高"
            return Headline(text: "\(server.name) \(title)用到 \(safeInt((value * 100).rounded()))%", detail: detail, tone: .bad)
        }
        let soon = servers
            .compactMap { server in server.expiresAt.map { (server, $0) } }
            .filter { $0.1 > now && $0.1.timeIntervalSince(now) < 7 * 86_400 }
            .min { $0.1 < $1.1 }
        if let (server, date) = soon {
            let days = max(1, safeInt(ceil(date.timeIntervalSince(now) / 86_400)))
            return Headline(text: "\(server.name) \(days) 天后到期", detail: "记得续费", tone: .warning)
        }
        let text = servers.count == 1 ? "服务器一切正常" : "\(servers.count) 台服务器都在线"
        var detail: String?
        if let longest = servers.compactMap(\.uptime).max(), longest >= 86_400 {
            detail = "最久的已经连续运行 \(safeInt(longest / 86_400)) 天"
        } else {
            detail = "负载都不高"
        }
        return Headline(text: text, detail: detail, tone: .good)
    }

    /// 只留最大的单位：12 分钟、3 小时、2 天。
    private static func duration(_ seconds: Double) -> String {
        let total = safeInt(max(seconds, 0))
        if total >= 86_400 { return "\(total / 86_400) 天" }
        if total >= 3600 { return "\(total / 3600) 小时" }
        return "\(max(total / 60, 1)) 分钟"
    }
}

/// 写给小组件的快照：一个面板的名字和各台服务器。
struct PanelSnapshot: Codable, Hashable {
    var panelName: String
    var updatedAt: Date
    var servers: [ServerSummary]
    /// App 里面板的 ID，小组件点进来时用它切到这个面板
    var panelID: String? = nil

    /// 小组件显示这份快照的时刻（时间线条目的时间）。不存进快照。
    var asOf: Date?

    private enum CodingKeys: String, CodingKey {
        case panelName, updatedAt, servers, panelID
    }

    /// 快照超过这么久没更新就不再当成现状：后台刷新没被系统调度、面板连不上几天时，
    /// 小组件不能一直显示“全部在线”。
    static let staleAfter: TimeInterval = 3 * 3600

    var onlineCount: Int { servers.filter(\.isOnline).count }

    /// 在 `asOf` 时快照是不是已经过期。
    var isStale: Bool {
        guard let asOf else { return false }
        return asOf.timeIntervalSince(updatedAt) > Self.staleAfter
    }

    var headline: Headline? {
        if isStale {
            return Headline(text: "数据没有更新", detail: "打开 App 刷新一下", tone: .stale)
        }
        return Headline.make(servers, now: asOf ?? updatedAt)
    }
    var totalIn: Double { servers.filter(\.isOnline).compactMap(\.netIn).reduce(0, +) }
    var totalOut: Double { servers.filter(\.isOnline).compactMap(\.netOut).reduce(0, +) }

    /// 置顶的在前，然后在线的在前。
    var sortedServers: [ServerSummary] {
        servers.enumerated().sorted { a, b in
            let pa = a.element.style?.pinned == true, pb = b.element.style?.pinned == true
            if pa != pb { return pa }
            if a.element.isOnline != b.element.isOnline { return a.element.isOnline }
            return a.offset < b.offset
        }.map(\.element)
    }
}

/// 小组件点进 App 的链接：komari://panel/<面板 ID>、komari://node/<服务器 UUID>?panel=<面板 ID>。
enum DeepLink: Equatable {
    case panel(String?)
    case node(String, panel: String?)

    var url: URL {
        var components = URLComponents()
        components.scheme = "komari"
        switch self {
        case .panel(let id):
            components.host = "panel"
            components.path = id.map { "/" + $0 } ?? ""
        case .node(let uuid, let panel):
            components.host = "node"
            components.path = "/" + uuid
            if let panel { components.queryItems = [URLQueryItem(name: "panel", value: panel)] }
        }
        return components.url ?? URL(string: "komari://panel")!
    }

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "komari",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        let id = components.path.split(separator: "/").first.map(String.init)
        switch components.host?.lowercased() {
        case "panel":
            self = .panel(id)
        case "node":
            guard let id else { return nil }
            self = .node(id, panel: components.queryItems?.first { $0.name == "panel" }?.value)
        default:
            return nil
        }
    }
}

/// 小组件编辑时能选的面板。
struct PanelRef: Codable, Hashable, Identifiable {
    var id: String
    var name: String
}

/// App Group 里的快照：每个面板一份，外加 App 里的当前面板和面板列表。
struct SnapshotLibrary: Codable {
    /// App 里当前选中的面板；小组件没选面板时跟着它
    var current: String?
    var panels: [PanelRef] = []
    var snapshots: [String: PanelSnapshot] = [:]
}

/// App Group 里的快照文件。没有 App Group 权限（比如自签时没带上）就什么也不做，小组件提示打开 App。
enum SnapshotStore {
    static let fileName = "panel-snapshots.json"
    /// 只存当前面板的旧版文件：App 更新后第一次写快照前，小组件先读它
    static let legacyFileName = "panel-snapshot.json"

    /// 自签工具常把 App Group 改成带团队后缀的名字，这里挨个试。
    static var containerURL: URL? {
        let manager = FileManager.default
        var candidates = ["group.io.awe0.komari"]
        if let bundle = Bundle.main.bundleIdentifier {
            let app = bundle.replacingOccurrences(of: ".widgets", with: "")
            candidates.append("group." + app)
            if app.hasPrefix("io.awe0.komari.") {
                candidates.append("group.io.awe0.komari." + app.dropFirst("io.awe0.komari.".count))
            }
        }
        for group in candidates {
            if let url = manager.containerURL(forSecurityApplicationGroupIdentifier: group) { return url }
        }
        return nil
    }

    /// 某个面板的快照；`panel` 为空或者那个面板已经删了，就用 App 里的当前面板。
    static func load(panel: String? = nil) -> PanelSnapshot? {
        guard let library = library() else { return legacy() }
        if let panel, let snapshot = library.snapshots[panel] { return snapshot }
        if let panel, library.panels.contains(where: { $0.id == panel }) { return nil }
        return library.current.flatMap { library.snapshots[$0] }
    }

    /// 小组件编辑时列出的面板，顺序和 App 里一样。
    static func panels() -> [PanelRef] {
        library()?.panels ?? []
    }

    static func library() -> SnapshotLibrary? {
        guard let url = containerURL?.appendingPathComponent(fileName),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? decoder.decode(SnapshotLibrary.self, from: data)
    }

    /// 写进新的快照，更新当前面板和面板列表；列表里没有的面板（删掉了）的快照一起丢掉。
    static func update(current: String?, panels: [PanelRef], snapshots: [PanelSnapshot]) {
        guard let url = containerURL?.appendingPathComponent(fileName) else { return }
        var library = library() ?? migratedLibrary(panels: panels)
        library.current = current
        library.panels = panels
        for snapshot in snapshots {
            guard let id = snapshot.panelID else { continue }
            library.snapshots[id] = snapshot
        }
        let ids = Set(panels.map(\.id))
        library.snapshots = library.snapshots.filter { ids.contains($0.key) }
        guard let data = try? encoder.encode(library) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        if let legacy = containerURL?.appendingPathComponent(legacyFileName) {
            try? FileManager.default.removeItem(at: legacy)
        }
    }

    /// 面板都删了：小组件不能一直显示已经删掉的面板。
    static func clear() {
        for name in [fileName, legacyFileName] {
            guard let url = containerURL?.appendingPathComponent(name) else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    static var isEmpty: Bool {
        guard let container = containerURL else { return true }
        return [fileName, legacyFileName].allSatisfy {
            !FileManager.default.fileExists(atPath: container.appendingPathComponent($0).path)
        }
    }

    /// 第一次写新文件：旧文件里那份先搬过来，这次刷新失败也不丢。
    /// 旧文件没记是哪个面板的，按面板名字认领；对不上或者重名就不认，免得把别的面板的服务器挂过去。
    private static func migratedLibrary(panels: [PanelRef]) -> SnapshotLibrary {
        var library = SnapshotLibrary()
        if var snapshot = legacy() {
            let owners = panels.filter { $0.name == snapshot.panelName }
            if owners.count == 1, let owner = owners.first {
                snapshot.panelID = owner.id
                library.snapshots[owner.id] = snapshot
            }
        }
        return library
    }

    private static func legacy() -> PanelSnapshot? {
        guard let url = containerURL?.appendingPathComponent(legacyFileName),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? decoder.decode(PanelSnapshot.self, from: data)
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }
}

/// 转成整数，超出范围的钳到边界、NaN 当 0：快照里的数来自探针，偶尔会离谱，直接 `Int(...)` 会让小组件崩溃。
func safeInt(_ value: Double) -> Int {
    guard !value.isNaN else { return 0 }
    if value >= Double(Int.max) { return .max }
    if value <= Double(Int.min) { return .min }
    return Int(value)
}
