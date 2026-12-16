import Foundation
import Observation
import UIKit
import KomariKit

/// App 级别的状态：面板列表、当前面板、每个面板的实时数据。
@Observable
@MainActor
final class AppModel {
    private(set) var instances: [Instance] = []
    private(set) var selectedID: UUID?
    /// 刚删除、还可以撤销的面板。
    private(set) var pendingDeletion: Instance?
    /// 每台服务器在本机的个性化（置顶、图标），键是“面板 id.服务器 uuid”。
    private(set) var serverStyles: [String: ServerStyle] = [:]

    let isDemo: Bool
    /// 检查 GitHub 上的新版。
    let updates: UpdateModel

    @ObservationIgnored private var dashboards: [UUID: DashboardModel] = [:]
    @ObservationIgnored private var admins: [UUID: AdminModel] = [:]
    @ObservationIgnored private var purgeTask: Task<Void, Never>?
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored var lastSnapshotAt = Date.distantPast

    private static let instancesKey = "instances.v1"
    private static let selectedKey = "selectedInstance.v1"
    /// 删了、还没清钥匙串的面板 id。撤销窗口里 App 被划掉的话，下次启动接着清，不留孤儿凭据。
    private static let purgeKey = "pendingPurge.v1"

    init(launch: LaunchOptions = .current) {
        isDemo = launch.isDemo
        updates = UpdateModel(isDemo: launch.isDemo)
        if launch.isDemo {
            Keychain.isDisabled = true
            if launch.screen != .empty {
                instances = [DemoData.instance]
                // 设置页截图多放一个面板，看得到“其他面板”那一组
                if launch.screen == .settings { instances.append(DemoData.secondInstance) }
                selectedID = DemoData.instance.id
                serverStyles = DemoData.serverStyles
            }
        } else {
            load()
        }
    }

    var selected: Instance? {
        instances.first { $0.id == selectedID } ?? instances.first
    }

    func instance(_ id: UUID) -> Instance? {
        instances.first { $0.id == id }
    }

    func dashboard(for instance: Instance) -> DashboardModel {
        if let existing = dashboards[instance.id] { return existing }
        let model = DashboardModel(instance: instance, isDemo: isDemo)
        dashboards[instance.id] = model
        return model
    }

    /// 管理后台。
    func admin(for instance: Instance) -> AdminModel {
        if let existing = admins[instance.id] { return existing }
        let model = AdminModel(dashboard: dashboard(for: instance))
        admins[instance.id] = model
        return model
    }

    // MARK: - 修改

    func select(_ id: UUID) {
        guard instances.contains(where: { $0.id == id }) else { return }
        selectedID = id
        save()
    }

    func add(_ instance: Instance) {
        instances.append(instance)
        selectedID = instance.id
        save()
    }

    /// 改名字、地址、登录方式。已经在跑的实时数据会用新配置重新拉一次。
    ///
    /// 钥匙串里的凭据只按面板 id 存，不认地址：换成另一个面板地址时，旧凭据一律作废，
    /// 不然下一轮刷新就会把原面板的 API Key、会话、密码发给新地址（输错一个域名也一样）。
    /// 只有刚用新地址验证过、凭据也是刚存进去的（`verified`）才保留。
    /// 换了登录方式时，旧方式的凭据也删掉。
    func update(_ instance: Instance, verified: Bool = false) {
        guard let index = instances.firstIndex(where: { $0.id == instance.id }) else { return }
        guard instances[index] != instance else { return }
        let original = instances[index]
        if !verified, !KomariAddress.isSamePanel(original.url, instance.url) {
            instance.removeSecrets()
        } else if original.auth != instance.auth {
            instance.removeSecrets(except: instance.auth.secretKinds)
        }
        instances[index] = instance
        dashboards[instance.id]?.apply(instance)
        // 换了地址或登录方式，管理数据下次打开时重新拉
        if original.url != instance.url || original.auth != instance.auth { admins[instance.id] = nil }
        // 网页后台里存的 Cookie 属于旧地址、旧账号，丢掉
        if original.url != instance.url || original.auth != instance.auth || original.username != instance.username {
            PanelWebSession.forget(instance.id)
        }
        save()
    }

    /// 密钥变了：实时数据清掉重拉，管理数据（包括之前的登录失败）也丢掉，下次打开重新加载。
    func credentialsChanged(for instance: Instance) {
        dashboard(for: instance).credentialsChanged()
        admins[instance.id] = nil
        PanelWebSession.forget(instance.id)
    }

    /// 扫码绑定：向面板领取这台手机专属的会话，保存面板并切换过去。
    /// 同一个面板已经添加过时，改成扫码绑定并换上新会话，不重复添加。
    func pair(with link: PairingLink) async throws -> Instance {
        if isDemo {
            try await Task.sleep(for: .seconds(0.8))
            return instances.first ?? DemoData.instance
        }
        let claim = try await KomariClient.claimPairing(link, device: Self.deviceName)
        let site = (claim.sitename ?? link.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // 没改过站点名的面板都叫 Komari，用地址区分更清楚
        let name = site.isEmpty || site == "Komari" ? KomariAddress.display(link.url) : site

        if var existing = instances.first(where: { Self.samePanel($0.url, link.url) }) {
            // 先确认会话写进了钥匙串，再改面板配置（一次性的绑定码已经用掉了，写不进去也要说清楚）
            try existing.storeSecrets([.session: claim.sessionToken])
            existing.url = link.url
            existing.auth = .app
            existing.removeSecrets(except: AuthMode.app.secretKinds)
            update(existing, verified: true)
            credentialsChanged(for: existing)
            select(existing.id)
            return existing
        }
        let instance = Instance(name: name, url: link.url, auth: .app)
        do {
            try instance.storeSecrets([.session: claim.sessionToken])
        } catch {
            instance.removeSecrets()
            throw error
        }
        add(instance)
        return instance
    }

    /// 这个地址的面板已经添加过了吗（扫码绑定会改用新会话，不重复添加）。
    func hasPanel(at url: URL) -> Bool {
        instances.contains { Self.samePanel($0.url, url) }
    }

    /// `existing` 是已经添加的面板地址。http 可以升级成 https，反过来不行：
    /// 不能凭一个 http 链接把已有的 https 面板改成明文连接。
    /// 默认端口写没写、IPv6 方括号、末尾斜杠都不影响。
    private static func samePanel(_ existing: URL, _ link: URL) -> Bool {
        KomariAddress.isSamePanel(existing, link, allowingUpgrade: true)
    }

    /// 在面板“已绑定的手机”里显示的名字。
    private static var deviceName: String {
        let device = UIDevice.current
        let name = device.name.trimmingCharacters(in: .whitespacesAndNewlines)
        // iOS 16 以后大多数 App 拿到的名字只是“iPhone”，补上系统版本好区分
        if name.isEmpty || name == device.model {
            return "\(device.model) · \(device.systemName) \(device.systemVersion)"
        }
        return name
    }

    /// 直接删除，4 秒内可以撤销；过了时间才清掉钥匙串里的密钥。
    func remove(_ id: UUID) {
        guard let index = instances.firstIndex(where: { $0.id == id }) else { return }
        finishPendingDeletion()
        let removed = instances.remove(at: index)
        dashboards[id] = nil
        admins[id] = nil
        PanelWebSession.forget(id)
        if selectedID == id { selectedID = instances.first?.id }
        pendingDeletion = removed
        setPendingPurge(removed.id, pending: true)
        save()

        purgeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.finishPendingDeletion()
        }
    }

    func undoRemove() {
        guard let instance = pendingDeletion else { return }
        purgeTask?.cancel()
        pendingDeletion = nil
        setPendingPurge(instance.id, pending: false)
        instances.append(instance)
        if selectedID == nil { selectedID = instance.id }
        save()
    }

    private func finishPendingDeletion() {
        purgeTask?.cancel()
        purgeTask = nil
        if let deleted = pendingDeletion {
            purge(deleted.id)
        }
        pendingDeletion = nil
    }

    /// 清掉一个已删除面板留下的东西：钥匙串里的凭据、服务器图标和置顶。
    private func purge(_ id: UUID) {
        Instance.removeSecrets(id: id)
        let prefix = "\(id.uuidString)."
        let kept = serverStyles.filter { !$0.key.hasPrefix(prefix) }
        if kept.count != serverStyles.count {
            serverStyles = kept
            saveStyles()
        }
        setPendingPurge(id, pending: false)
    }

    private func setPendingPurge(_ id: UUID, pending: Bool) {
        guard !isDemo else { return }
        var ids = Set(defaults.stringArray(forKey: Self.purgeKey) ?? [])
        if pending { ids.insert(id.uuidString) } else { ids.remove(id.uuidString) }
        defaults.set(Array(ids), forKey: Self.purgeKey)
    }

    // MARK: - 存储

    private func load() {
        if let data = defaults.data(forKey: Self.instancesKey),
           let saved = try? JSONDecoder().decode([Instance].self, from: data) {
            instances = saved
        }
        if let raw = defaults.string(forKey: Self.selectedKey) {
            selectedID = UUID(uuidString: raw)
        }
        if let data = defaults.data(forKey: Self.stylesKey),
           let saved = try? JSONDecoder().decode([String: ServerStyle].self, from: data) {
            serverStyles = saved
        }
        // 上次删了面板、没等到清钥匙串 App 就被划掉了：现在接着清
        let listed = Set(instances.map(\.id))
        for raw in defaults.stringArray(forKey: Self.purgeKey) ?? [] {
            guard let id = UUID(uuidString: raw) else { continue }
            if listed.contains(id) {
                setPendingPurge(id, pending: false)
            } else {
                purge(id)
            }
        }
    }

    static let stylesKey = "serverStyles.v1"

    func style(_ uuid: String, in instance: Instance) -> ServerStyle? {
        serverStyles["\(instance.id.uuidString).\(uuid)"]
    }

    func setStyle(_ style: ServerStyle, for uuid: String, in instance: Instance) {
        let key = "\(instance.id.uuidString).\(uuid)"
        serverStyles[key] = style.isDefault ? nil : style
        saveStyles()
        lastSnapshotAt = .distantPast
    }

    private func saveStyles() {
        guard !isDemo else { return }
        if let data = try? JSONEncoder().encode(serverStyles) {
            defaults.set(data, forKey: Self.stylesKey)
        }
    }

    private func save() {
        guard !isDemo else { return }
        if let data = try? JSONEncoder().encode(instances) {
            defaults.set(data, forKey: Self.instancesKey)
        }
        defaults.set(selectedID?.uuidString, forKey: Self.selectedKey)
    }
}

/// 启动参数。`-demo` 用内置的示例数据，CI 截图用；`-demo-screen <名字>` 直接打开某个页面。
struct LaunchOptions {
    enum Screen: String {
        case list, detail, settings, add, empty, admin, pair, scan, widgets
        case serverStyle = "server-style"
        case detailCharts = "detail-charts"
        case detailBottom = "detail-bottom"
        case detailPing = "detail-ping"
        case adminServers = "admin-servers"
        case adminServer = "admin-server"
        case adminServerBottom = "admin-server-bottom"
        case adminAdd = "admin-add"
        case adminPing = "admin-ping"
        case adminPingTask = "admin-ping-task"
        case adminExec = "admin-exec"
        case adminNotify = "admin-notify"
        case adminSessions = "admin-sessions"
        case adminLogs = "admin-logs"
        case adminSite = "admin-site"
        case adminPlugins = "admin-plugins"
        case adminData = "admin-data"
        case adminTraffic = "admin-traffic"
        case adminTerminal = "admin-terminal"
        case adminFiles = "admin-files"
        case adminAccount = "admin-account"
        case adminThemeMarket = "admin-theme-market"
        case adminPluginMarket = "admin-plugin-market"
        case adminPlugin = "admin-plugin"
        case adminChannel = "admin-channel"
    }

    var isDemo: Bool
    var screen: Screen

    static var current: LaunchOptions {
        let arguments = ProcessInfo.processInfo.arguments
        let isDemo = arguments.contains("-demo")
        var screen = Screen.list
        if let index = arguments.firstIndex(of: "-demo-screen"), index + 1 < arguments.count {
            screen = Screen(rawValue: arguments[index + 1]) ?? .list
        }
        return LaunchOptions(isDemo: isDemo, screen: screen)
    }

    /// 演示模式下一启动就打开详情页。
    var opensDetail: Bool {
        isDemo && [.detail, .detailCharts, .detailPing, .detailBottom].contains(screen)
    }

    /// 演示模式下一启动就停在“后台”标签（后台各页的截图）。
    var opensAdmin: Bool {
        isDemo && [.admin, .adminServers, .adminServer, .adminServerBottom, .adminPing, .adminPingTask,
                    .adminExec, .adminNotify, .adminSessions, .adminLogs, .adminSite, .adminPlugins, .adminData,
                    .adminTraffic, .adminTerminal, .adminFiles, .adminAccount, .adminThemeMarket,
                    .adminPluginMarket, .adminPlugin, .adminChannel].contains(screen)
    }

    /// 演示模式下一启动就停在“设置”标签。
    var opensSettings: Bool {
        isDemo && screen == .settings
    }

    /// 这些页面准备好以后自己写就绪标记（要等滚动或模拟操作完成），其他页面由根视图统一写。
    var signalsReadyItself: Bool {
        opensDetail || (isDemo && [.adminAdd, .adminServerBottom, .pair, .adminTerminal].contains(screen))
    }

    /// 演示页面准备好了（该滚动的也滚完了），写个标记文件，截图脚本看到它再截图。
    /// 构建机快慢差很多，按固定时间截图有时会截到启动画面或还没滚动的页面。
    static func signalReady() {
        guard current.isDemo else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("demo-ready")
        try? Data().write(to: url)
    }
}
