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
    enum Tone: String, Codable { case good, warning, bad }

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
            return Headline(text: "\(server.name) \(title)用到 \(Int((value * 100).rounded()))%", detail: detail, tone: .warning)
        }
        let soon = servers
            .compactMap { server in server.expiresAt.map { (server, $0) } }
            .filter { $0.1 > now && $0.1.timeIntervalSince(now) < 7 * 86_400 }
            .min { $0.1 < $1.1 }
        if let (server, date) = soon {
            let days = max(1, Int(ceil(date.timeIntervalSince(now) / 86_400)))
            return Headline(text: "\(server.name) \(days) 天后到期", detail: "记得续费", tone: .warning)
        }
        let text = servers.count == 1 ? "服务器一切正常" : "\(servers.count) 台服务器都在线"
        var detail: String?
        if let longest = servers.compactMap(\.uptime).max(), longest >= 86_400 {
            detail = "最久的已经连续运行 \(Int(longest / 86_400)) 天"
        } else {
            detail = "负载都不高"
        }
        return Headline(text: text, detail: detail, tone: .good)
    }

    /// 只留最大的单位：12 分钟、3 小时、2 天。
    private static func duration(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0))
        if total >= 86_400 { return "\(total / 86_400) 天" }
        if total >= 3600 { return "\(total / 3600) 小时" }
        return "\(max(total / 60, 1)) 分钟"
    }
}

/// 写给小组件的快照：当前面板的名字和各台服务器。
struct PanelSnapshot: Codable, Hashable {
    var panelName: String
    var updatedAt: Date
    var servers: [ServerSummary]

    var onlineCount: Int { servers.filter(\.isOnline).count }
    var headline: Headline? { Headline.make(servers, now: updatedAt) }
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

/// App Group 里的快照文件。没有 App Group 权限（比如自签时没带上）就什么也不做，小组件提示打开 App。
enum SnapshotStore {
    static let fileName = "panel-snapshot.json"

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

    static func load() -> PanelSnapshot? {
        guard let url = containerURL?.appendingPathComponent(fileName),
              let data = try? Data(contentsOf: url)
        else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(PanelSnapshot.self, from: data)
    }

    static func save(_ snapshot: PanelSnapshot?) {
        guard let url = containerURL?.appendingPathComponent(fileName) else { return }
        guard let snapshot else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
