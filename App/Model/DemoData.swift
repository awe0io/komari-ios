import Foundation
import KomariKit

/// 演示模式的示例数据（`-demo` 启动参数），用来在没有面板的环境里截图和预览。
enum DemoData {
    static let instance = Instance(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
        name: "我的面板",
        url: URL(string: "https://status.example.com")!,
        auth: .apiKey
    )

    static let secondInstance = Instance(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!,
        name: "家里的面板",
        url: URL(string: "https://monitor.example.org")!,
        auth: .app
    )

    /// 演示用的个性化：东京置顶并换了图标，香港换了图标。
    static var serverStyles: [String: ServerStyle] {
        let id = instance.id.uuidString
        return [
            "\(id).demo-tokyo": ServerStyle(pinned: true, symbol: "house", color: .green),
            "\(id).demo-hongkong": ServerStyle(pinned: false, symbol: "bolt", color: .orange),
        ]
    }

    static let settings = PublicSettings(sitename: "Komari", recordPreserveTime: 720, pingRecordPreserveTime: 24)
    static let version = VersionInfo(version: "1.6.2")

    private struct Spec {
        var id: String
        var name: String
        var region: String
        var group: String
        var arch: String
        var cpuName: String
        var cores: Int
        var memGB: Double
        var diskGB: Double
        var cpu: Double
        var mem: Double
        var disk: Double
        var online: Bool
        var uptimeDays: Double
        var speed: Double
        var trafficLimitTB: Double = 0
        var trafficType = "max"
        var price: Double = 0
        var expiresInDays: Double?
    }

    private static let specs: [Spec] = [
        Spec(id: "demo-tokyo", name: "东京 ARM", region: "🇯🇵", group: "生产", arch: "arm64",
             cpuName: "Neoverse-N1", cores: 4, memGB: 24, diskGB: 145, cpu: 12, mem: 0.38, disk: 0.43,
             online: true, uptimeDays: 18.4, speed: 180_000, trafficLimitTB: 10, trafficType: "up"),
        Spec(id: "demo-hongkong", name: "香港 CN2", region: "🇭🇰", group: "生产", arch: "amd64",
             cpuName: "AMD EPYC 7551 32-Core Processor", cores: 2, memGB: 2, diskGB: 40, cpu: 34, mem: 0.74, disk: 0.58,
             online: true, uptimeDays: 41.2, speed: 1_400_000, trafficLimitTB: 1, trafficType: "sum",
             price: 7.99, expiresInDays: 23),
        Spec(id: "demo-la", name: "洛杉矶", region: "🇺🇸", group: "备用", arch: "amd64",
             cpuName: "Intel Xeon E5-2680 v4", cores: 1, memGB: 1, diskGB: 20, cpu: 6, mem: 0.93, disk: 0.31,
             online: true, uptimeDays: 2.1, speed: 24_000),
        Spec(id: "demo-frankfurt", name: "法兰克福", region: "🇩🇪", group: "备用", arch: "amd64",
             cpuName: "AMD Ryzen 9 7950X3D", cores: 8, memGB: 16, diskGB: 480, cpu: 3, mem: 0.21, disk: 0.12,
             online: true, uptimeDays: 96.7, speed: 9_000),
        Spec(id: "demo-singapore", name: "新加坡", region: "🇸🇬", group: "备用", arch: "arm64",
             cpuName: "Ampere Altra", cores: 2, memGB: 12, diskGB: 50, cpu: 0, mem: 0.2, disk: 0.4,
             online: false, uptimeDays: 0, speed: 0),
    ]

    private static let gb = 1024.0 * 1024 * 1024
    private static let tb = gb * 1024

    static let nodes: [Node] = specs.enumerated().map { index, spec in
        var node = Node(uuid: spec.id, name: spec.name)
        node.region = spec.region
        node.group = spec.group
        node.arch = spec.arch
        node.cpuName = spec.cpuName
        node.cpuCores = spec.cores
        node.os = spec.arch == "arm64" ? "Ubuntu 24.04.5 LTS" : "Debian GNU/Linux 12 (bookworm)"
        node.kernelVersion = spec.arch == "arm64" ? "6.8.0-1017-oracle" : "6.1.0-28-amd64"
        node.virtualization = "kvm"
        node.gpuName = "None"
        node.memTotal = spec.memGB * gb
        node.diskTotal = spec.diskGB * gb
        node.swapTotal = 0
        node.weight = index
        node.trafficLimit = spec.trafficLimitTB * tb
        node.trafficLimitType = spec.trafficType
        node.price = spec.price
        node.currency = "$"
        node.billingCycle = spec.price > 0 ? 30 : 0
        node.autoRenewal = spec.price > 0
        node.expiredAt = spec.expiresInDays.map { Date().addingTimeInterval($0 * 86_400) }
        return node
    }

    // MARK: - 管理后台

    /// 管理后台里的服务器：比公开列表多一台还没装 agent 的，以及备注、IP。地址都用文档专用网段。
    static let managedClients: [ManagedClient] = {
        let remarks = ["", "CN2 GIA，续费前比一下价格", "", "", "机房维护中"]
        var clients: [ManagedClient] = nodes.enumerated().map { index, node in
            var client = ManagedClient(uuid: node.uuid, name: node.name)
            client.region = node.region
            client.group = node.group
            client.arch = node.arch
            client.cpuName = node.cpuName
            client.cpuCores = node.cpuCores
            client.os = node.os
            client.kernelVersion = node.kernelVersion
            client.virtualization = node.virtualization
            client.memTotal = node.memTotal
            client.diskTotal = node.diskTotal
            client.weight = index
            client.price = node.price
            client.currency = node.currency
            client.billingCycle = node.billingCycle
            client.autoRenewal = node.autoRenewal
            client.expiredAt = node.expiredAt
            client.trafficLimit = node.trafficLimit
            client.trafficLimitType = node.trafficLimitType
            client.ipv4 = "203.0.113.\(11 + index * 17)"
            client.ipv6 = index.isMultiple(of: 2) ? "2001:db8:\(index + 1)::a" : nil
            client.version = "1.1.40"
            client.remark = remarks[index]
            client.publicRemark = index == 1 ? "三网回程 CN2" : ""
            client.tags = index == 0 ? "免费;ARM" : ""
            client.hidden = index == 3
            return client
        }
        var fresh = ManagedClient(uuid: "demo-osaka", name: "大阪")
        fresh.region = "🇯🇵"
        fresh.group = "备用"
        fresh.weight = clients.count
        clients.append(fresh)
        return clients
    }()

    static let pingTaskConfigs: [PingTaskConfig] = {
        let online = specs.filter(\.online).map(\.id)
        return [
            PingTaskConfig(id: 1, weight: 0, name: "电信", clients: online, defaultOn: true,
                           type: "icmp", target: "ct.example.net", interval: 60),
            PingTaskConfig(id: 2, weight: 1, name: "联通", clients: online, defaultOn: true,
                           type: "icmp", target: "cu.example.net", interval: 60),
            PingTaskConfig(id: 3, weight: 2, name: "移动", clients: online, defaultOn: true,
                           type: "icmp", target: "cm.example.net", interval: 60),
            PingTaskConfig(id: 4, weight: 3, name: "Cloudflare", clients: ["demo-tokyo", "demo-hongkong"],
                           type: "tcp", target: "1.1.1.1:443", interval: 30),
            PingTaskConfig(id: 5, weight: 4, name: "官网", clients: ["demo-hongkong"],
                           type: "http", target: "https://example.com", interval: 300),
        ]
    }()

    static let offlineNotifications: [OfflineNotificationConfig] = [
        OfflineNotificationConfig(client: "demo-hongkong", enable: true, gracePeriod: 180),
        OfflineNotificationConfig(client: "demo-tokyo", enable: true, gracePeriod: 300),
    ]

    /// 每次调用略有起伏，看起来像实时数据。
    static func statuses(at date: Date = Date()) -> [String: NodeStatus] {
        var result: [String: NodeStatus] = [:]
        let t = date.timeIntervalSince1970
        for (index, spec) in specs.enumerated() {
            var status = NodeStatus(client: spec.id)
            status.online = spec.online
            status.time = date
            let wobble = sin(t / 7 + Double(index)) * 0.5 + 0.5
            status.cpu = spec.online ? spec.cpu * (0.8 + 0.4 * wobble) : 0
            status.ramTotal = spec.memGB * gb
            status.ram = spec.memGB * gb * spec.mem
            status.diskTotal = spec.diskGB * gb
            status.disk = spec.diskGB * gb * spec.disk
            status.swap = 0
            status.swapTotal = 0
            status.load = spec.online ? Double(spec.cores) * spec.cpu / 100 * (0.9 + 0.2 * wobble) : 0
            status.load5 = (status.load ?? 0) * 0.92
            status.load15 = (status.load ?? 0) * 0.85
            status.netIn = spec.online ? spec.speed * (0.6 + 0.8 * wobble) : 0
            status.netOut = spec.online ? spec.speed * (0.4 + 0.6 * (1 - wobble)) : 0
            status.netTotalUp = spec.trafficLimitTB > 0 ? spec.trafficLimitTB * tb * (index == 1 ? 0.36 : 0.08) : 85 * gb
            status.netTotalDown = spec.trafficLimitTB > 0 ? spec.trafficLimitTB * tb * (index == 1 ? 0.41 : 0.11) : 120 * gb
            status.process = spec.online ? Double(120 + index * 61) : 0
            status.connections = spec.online ? Double(40 + index * 23) : 0
            status.connectionsUdp = spec.online ? Double(6 + index * 3) : 0
            status.uptime = spec.uptimeDays * 86_400
            if spec.online {
                status.ping = [
                    "1": PingSummary(name: "电信", latest: 62 + Double(index) * 31, avg: 60 + Double(index) * 30, loss: index == 1 ? 0.6 : 0),
                    "2": PingSummary(name: "联通", latest: 75 + Double(index) * 28, avg: 74 + Double(index) * 28, loss: 0),
                    "3": PingSummary(name: "移动", latest: 48 + Double(index) * 35, avg: 50 + Double(index) * 34, loss: index == 2 ? 2.4 : 0),
                ]
            }
            result[spec.id] = status
        }
        return result
    }

    static func loadHistory(uuid: String, hours: Int, now: Date = Date()) -> [LoadRecord] {
        guard let index = specs.firstIndex(where: { $0.id == uuid }), specs[index].online else { return [] }
        let spec = specs[index]
        let step: TimeInterval = hours <= 1 ? 60 : hours <= 24 ? 300 : 3600
        let count = Int(Double(hours) * 3600 / step)
        return (0...count).map { i in
            let time = now.addingTimeInterval(-Double(count - i) * step)
            let x = Double(i)
            let wave = sin(x / 9) * 0.5 + sin(x / 3.7) * 0.3 + sin(x / 1.3) * 0.2
            let spike = i % 37 == 19 ? 2.2 : 1
            let cpu = max(0.5, spec.cpu * (1 + 0.45 * wave) * spike)
            let net = max(200, spec.speed * (1 + 0.6 * wave))
            return LoadRecord(
                client: uuid,
                time: time,
                cpu: min(cpu, 100),
                ram: spec.memGB * gb * min(spec.mem * (1 + 0.05 * wave), 0.99),
                load: Double(spec.cores) * cpu / 100,
                disk: spec.diskGB * gb * spec.disk,
                netIn: net,
                netOut: net * (0.55 + 0.2 * sin(x / 5)),
                connections: 40 + Double(index * 23) + 12 * wave,
                connectionsUdp: 6 + Double(index * 3) + 2 * wave
            )
        }
    }

    static func pingHistory(uuid: String, hours: Int, now: Date = Date()) -> PingHistory {
        guard let index = specs.firstIndex(where: { $0.id == uuid }), specs[index].online else { return PingHistory() }
        let tasks = [
            PingTask(id: 1, name: "电信", type: "icmp", interval: 60, avg: 60 + Double(index) * 30, loss: index == 1 ? 0.6 : 0),
            PingTask(id: 2, name: "联通", type: "icmp", interval: 60, avg: 74 + Double(index) * 28, loss: 0),
            PingTask(id: 3, name: "移动", type: "icmp", interval: 60, avg: 50 + Double(index) * 34, loss: index == 2 ? 2.4 : 0),
        ]
        let step: TimeInterval = hours <= 1 ? 60 : 300
        let count = Int(Double(hours) * 3600 / step)
        var points: [PingPoint] = []
        for task in tasks {
            for i in 0...count {
                let x = Double(i)
                let base = task.avg ?? 80
                let value = base + 6 * sin(x / 6 + Double(task.id)) + (i % 23 == 11 ? 35 : 0)
                let lost = (task.loss ?? 0) > 0 && i % 41 == 7
                points.append(PingPoint(
                    taskId: task.id,
                    time: now.addingTimeInterval(-Double(count - i) * step),
                    value: lost ? -1 : value,
                    client: uuid
                ))
            }
        }
        return PingHistory(records: points, tasks: tasks)
    }

    // MARK: - 面板管理

    static let notificationSettings: NotificationSettings = {
        var settings = NotificationSettings()
        settings.enabled = true
        settings.method = "bark"
        settings.expireEnabled = true
        settings.expireLeadDays = 7
        settings.loginNotification = true
        settings.trafficLimitPercentage = 80
        return settings
    }()

    static let notificationChannels = [
        NotificationChannel(id: "bark", name: "Bark", hasSettings: true),
        NotificationChannel(id: "telegram", name: "Telegram", hasSettings: true),
        NotificationChannel(id: "email", name: "邮件", hasSettings: true),
        NotificationChannel(id: "webhook", name: "Webhook", hasSettings: true),
    ]

    /// 插件设置、通知渠道设置的演示表单。密钥都是假的。
    static func managedConfig(for source: ManagedConfigModel.Source) -> ManagedConfig {
        switch source {
        case .channel:
            return ManagedConfig(items: [
                ManagedConfigItem(key: "server", name: "服务器地址", kind: .string, required: true,
                                  defaultValue: .string("https://api.day.app")),
                ManagedConfigItem(key: "device_key", name: "Device Key", kind: .string, required: true,
                                  help: "在 Bark App 首页复制。"),
                ManagedConfigItem(key: "level", name: "提醒级别", kind: .select, options: ["active", "timeSensitive", "passive"]),
                ManagedConfigItem(key: "sound_on", name: "播放提示音", kind: .toggle, defaultValue: .bool(true)),
            ], values: ["device_key": .string("demo-device-key"), "level": .string("timeSensitive")])
        case .plugin(let short) where short == "tg-bot":
            return ManagedConfig(items: [
                ManagedConfigItem(key: "", name: "机器人", kind: .title),
                ManagedConfigItem(key: "bot_token", name: "Bot Token", kind: .string, required: true),
                ManagedConfigItem(key: "chat_id", name: "Chat ID", kind: .string),
                ManagedConfigItem(key: "", name: "推送", kind: .title),
                ManagedConfigItem(key: "watch", name: "关注的服务器", kind: .nodes),
                ManagedConfigItem(key: "interval", name: "汇报间隔（分钟）", kind: .number, defaultValue: .int(60)),
                ManagedConfigItem(key: "daily", name: "每天早上发日报", kind: .toggle, defaultValue: .bool(true)),
                ManagedConfigItem(key: "template", name: "消息模板", kind: .textbox,
                                  defaultValue: .string("{{name}} 现在 CPU {{cpu}}%，内存 {{mem}}%"),
                                  help: "可以用 {{name}}、{{cpu}}、{{mem}}、{{net}}。"),
            ], values: ["bot_token": .string("demo-bot-token"), "chat_id": .string("10086"),
                        "watch": .array(nodes.prefix(3).map { .string($0.uuid) })])
        case .plugin:
            return ManagedConfig(items: [
                ManagedConfigItem(key: "session_days", name: "绑定有效期（天）", kind: .number, defaultValue: .int(365),
                                  help: "过期后手机要重新扫码。随时可以在绑定页面单独解绑。"),
            ], values: [:])
        }
    }

    /// 地址都用文档专用网段。
    static let loginSessions: LoginSessions = {
        let now = Date()
        let iphone = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.1 Mobile/15E148 Safari/604.1"
        let windows = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36"
        let mac = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.1 Safari/605.1.15"
        return LoginSessions(current: "demo-1", data: [
            LoginSession(session: "demo-1", userAgent: "Komari/1 CFNetwork/3860 Darwin/25.1.0", ip: "203.0.113.24",
                         loginMethod: "password", latestOnline: now, createdAt: now.addingTimeInterval(-86_400)),
            LoginSession(session: "demo-2", userAgent: windows, ip: "203.0.113.24", loginMethod: "password",
                         latestOnline: now.addingTimeInterval(-3 * 3600), createdAt: now.addingTimeInterval(-2 * 86_400)),
            LoginSession(session: "demo-3", userAgent: iphone, ip: "198.51.100.7", loginMethod: "password",
                         latestOnline: now.addingTimeInterval(-26 * 3600), createdAt: now.addingTimeInterval(-8 * 86_400)),
            LoginSession(session: "demo-4", userAgent: mac, ip: "192.0.2.80", loginMethod: "passkey",
                         latestOnline: now.addingTimeInterval(-6 * 86_400), createdAt: now.addingTimeInterval(-20 * 86_400)),
        ])
    }()

    static let panelLogs: [PanelLog] = {
        let now = Date()
        let items: [(String, String, String, TimeInterval)] = [
            ("info", "203.0.113.24", "Logged in (password): user=admin", 60),
            ("info", "", "Notification sent: event=Login, channel=bark", 62),
            ("warn", "203.0.113.24", "Remote exec: task_id=demo, targets=4 (online=4, queued=0, offline=0)\nCommand: uptime", 1_800),
            ("info", "203.0.113.24", "Edit client: 香港 CN2\nChanged: price, expired_at", 5_400),
            ("error", "", "Client offline: 新加坡\nNo heartbeat for 180s", 3 * 3600),
            ("info", "", "Notification sent: event=Offline, channel=bark", 3 * 3600 + 5),
            ("info", "198.51.100.7", "Logged in (password): user=admin", 26 * 3600),
            ("info", "203.0.113.24", "Add ping task: Cloudflare (tcp 1.1.1.1:443)", 2 * 86_400),
            ("info", "", "Notification sent: event=Expire, channel=bark\n香港 CN2 expires in 7 days", 3 * 86_400),
        ]
        return items.enumerated().map { index, item in
            PanelLog(id: 900 - index, ip: item.1, message: item.2, msgType: item.0, time: now.addingTimeInterval(-item.3))
        }
    }()

    static let execHistory = [
        ExecTask(taskId: "h1", clients: ["demo-tokyo"], command: "uptime"),
        ExecTask(taskId: "h2", clients: ["demo-tokyo", "demo-hongkong"], command: "df -h /"),
        ExecTask(taskId: "h3", clients: ["demo-hongkong"], command: "systemctl restart nginx"),
    ]

    /// 执行命令截图选中的服务器：在线的全部。
    static var execClients: [String] { specs.filter(\.online).map(\.id) }

    static func execResults(clients: [String]) -> [String: ExecResult] {
        let now = Date()
        var out: [String: ExecResult] = [:]
        for (index, uuid) in clients.enumerated() {
            guard let spec = specs.first(where: { $0.id == uuid }) else { continue }
            let text = spec.online
                ? " 09:41:0\(index)  up \(Int(spec.uptimeDays)) days,  load average: 0.\(index + 1)2, 0.\(index)8, 0.05"
                : "Client offline!"
            out[uuid] = ExecResult(client: uuid, result: text, exitCode: spec.online ? 0 : -1, finishedAt: now)
        }
        return out
    }

    // MARK: - 站点、插件、数据、流量周期

    static let siteSettings: SiteSettings = {
        var settings = SiteSettings()
        settings.sitename = "Komari"
        settings.description = "我的服务器"
        settings.geoIpEnabled = true
        settings.geoIpProvider = "ipinfo"
        settings.theme = "default"
        return settings
    }()

    static let themes = [
        PanelTheme(short: "default", name: "默认", author: "Komari", version: "1.6.2"),
        PanelTheme(short: "PurCarte", name: "PurCarte", author: "Montia37", version: "1.2.0"),
        PanelTheme(short: "kodama", name: "Kodama", author: "kodama", version: "0.4.1"),
    ]

    static let plugins = [
        PanelPlugin(short: "komari-app", name: "Komari App 扫码绑定", description: "用 Komari iOS App 扫码添加面板。",
                    author: "awe0io", version: "1.0.0", enabled: true, running: true,
                    pages: [PluginPage(file: "pages/pair.html", title: "绑定 App")], hasSettings: true),
        PanelPlugin(short: "tg-bot", name: "Telegram 机器人", description: "在 Telegram 里查看服务器状态。",
                    author: "komari", version: "0.3.2", enabled: true, running: true,
                    pages: [PluginPage(file: "index.html", title: "机器人状态")], hasSettings: true),
        PanelPlugin(short: "cf-ddns", name: "Cloudflare DDNS", description: "IP 变了自动更新 DNS 记录。",
                    author: "someone", version: "0.1.0", enabled: false, running: false),
    ]

    static let pluginLogs = """
    [09:40:12] plugin loaded
    [09:40:12] route registered: GET /pair
    [09:41:03] paired device iPhone
    """

    static let database = DatabaseUsage(
        size: 86_400_000,
        main: DatabaseUsage.Part(driver: "sqlite", size: 12_600_000),
        monitoring: DatabaseUsage.Part(driver: "sqlite", size: 73_800_000)
    )

    static var traffic: [String: ClientTraffic] {
        let calendar = Calendar.current
        let now = Date()
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        let end = calendar.date(byAdding: .month, value: 1, to: start) ?? now
        var out: [String: ClientTraffic] = [:]
        for spec in specs {
            out[spec.id] = ClientTraffic(
                mode: spec.trafficLimitTB > 0 ? .monthly : .agent,
                resetDay: 1,
                cycleStart: start,
                cycleEnd: end,
                up: Int64(spec.speed * 86_400 * 3),
                down: Int64(spec.speed * 86_400 * 5),
                limit: Int64(spec.trafficLimitTB * tb),
                limitType: spec.trafficType
            )
        }
        return out
    }

    // MARK: - 市场、文件

    static let themeMarket = [
        MarketItem(short: "PurCarte", name: "PurCarte", description: "毛玻璃卡片风格，支持自定义背景。",
                   author: "Montia37", version: "1.2.0", sourceName: "官方"),
        MarketItem(short: "kodama", name: "Kodama", description: "简洁的列表布局，适合服务器多的面板。",
                   author: "kodama", version: "0.4.1", sourceName: "官方"),
        MarketItem(short: "mochi", name: "Mochi", description: "圆润的大卡片和柔和配色。",
                   author: "mochi-dev", version: "2.0.3", sourceName: "官方"),
        MarketItem(short: "terminal", name: "Terminal", description: "黑底绿字，复古终端风格。",
                   author: "retro", version: "0.9.0", sourceName: "官方"),
    ]

    static let pluginMarket = [
        MarketItem(short: "komari-app", name: "Komari App 扫码绑定", description: "用 Komari iOS App 扫码添加面板。",
                   author: "awe0io", version: "1.0.0", sourceName: "官方"),
        MarketItem(short: "tg-bot", name: "Telegram 机器人", description: "在 Telegram 里查看服务器状态。",
                   author: "komari", version: "0.3.2", sourceName: "官方"),
        MarketItem(short: "cf-ddns", name: "Cloudflare DDNS", description: "IP 变了自动更新 DNS 记录。",
                   author: "someone", version: "0.1.0", sourceName: "官方"),
        MarketItem(short: "uptime-badge", name: "状态徽章", description: "生成可以贴在 README 里的在线状态徽章。",
                   author: "badges", version: "1.1.0", sourceName: "官方"),
        MarketItem(short: "discord", name: "Discord 通知", description: "把离线、到期提醒发到 Discord 频道。",
                   author: "notify", version: "0.6.0", sourceName: "官方"),
    ]

    static func files(at path: String) -> [RemoteFile] {
        let now = Date()
        func dir(_ name: String, days: Double) -> RemoteFile {
            RemoteFile(name: name, path: RemoteFile.join(path, name), isDir: true, size: 4096,
                       mode: "drwxr-xr-x", owner: "root", modifiedAt: now.addingTimeInterval(-days * 86_400))
        }
        func file(_ name: String, size: Int64, days: Double) -> RemoteFile {
            RemoteFile(name: name, path: RemoteFile.join(path, name), isDir: false, size: size,
                       mode: "-rw-r--r--", owner: "root", modifiedAt: now.addingTimeInterval(-days * 86_400))
        }
        if path == "/" {
            return [dir("etc", days: 1), dir("home", days: 40), dir("opt", days: 12), dir("root", days: 0.1),
                    dir("srv", days: 30), dir("usr", days: 41), dir("var", days: 0.02)]
        }
        return [dir(".ssh", days: 90), dir("backups", days: 2), dir("komari", days: 7),
                file(".bashrc", size: 3_771, days: 200), file("docker-compose.yml", size: 1_284, days: 6),
                file("komari-backup.tar.gz", size: 186_412_032, days: 1),
                file("install.sh", size: 9_832, days: 41), file("nginx.conf", size: 2_410, days: 3),
                file("notes.md", size: 612, days: 0.3)]
    }
}
