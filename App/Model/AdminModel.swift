import Foundation
import Observation
import KomariKit

/// 一个面板的管理后台：服务器、延迟监测、离线通知。
///
/// 改动先在本机生效，再提交到面板；提交失败就退回原样并用顶部提示说明。
/// 删除直接生效，4 秒内可以撤销，过了时间才真正从面板里删掉。
@Observable
@MainActor
final class AdminModel {
    private(set) var clients: [ManagedClient] = []
    private(set) var pingTasks: [PingTaskConfig] = []
    private(set) var notifications: [String: OfflineNotificationConfig] = [:]
    private(set) var hasLoaded = false
    private(set) var isLoading = false
    /// 加载失败的原因，在页面里原地显示。
    private(set) var loadError: KomariError?
    /// 用户操作失败的说明，用顶部提示显示。
    var toast: String?

    /// 刚删除、还可以撤销的服务器和延迟任务。
    private(set) var pendingClientRemoval: ManagedClient?
    private(set) var pendingTaskRemoval: PingTaskConfig?

    let dashboard: DashboardModel
    /// 通知、登录设备、执行命令、日志
    let panel: PanelModel
    /// 站点、插件、数据、流量周期
    let system: SystemModel

    @ObservationIgnored private var scriptDomain: String?
    @ObservationIgnored private var hasScriptDomain = false
    @ObservationIgnored private var clientRemovalTimer: Task<Void, Never>?
    @ObservationIgnored private var taskRemovalTimer: Task<Void, Never>?
    @ObservationIgnored private var queues: [String: Task<Void, Never>] = [:]

    init(dashboard: DashboardModel) {
        self.dashboard = dashboard
        self.panel = PanelModel(dashboard: dashboard)
        self.system = SystemModel(dashboard: dashboard)
        if dashboard.isDemo { applyDemo() }
    }

    var isDemo: Bool { dashboard.isDemo }

    func client(_ uuid: String) -> ManagedClient? {
        clients.first { $0.uuid == uuid }
    }

    func task(_ id: Int) -> PingTaskConfig? {
        pingTasks.first { $0.id == id }
    }

    // MARK: - 加载

    func loadIfNeeded() async {
        guard !hasLoaded, !isLoading else { return }
        await load()
    }

    func load() async {
        guard !isDemo else { return }
        isLoading = true
        defer { isLoading = false }
        let api = await dashboard.authorizedClient()
        do {
            async let clientsTask = api.managedClients()
            async let tasksTask = api.pingTasks()
            async let notificationsTask = api.offlineNotifications()
            let (clients, tasks) = try await (clientsTask, tasksTask)
            let notifications = try? await notificationsTask
            // 列表接口会带上 agent 令牌，用不到，不留在内存里；等着撤销的那一项先别显示回来
            self.clients = clients
                .filter { $0.uuid != pendingClientRemoval?.uuid }
                .map { client in
                    var client = client
                    client.token = nil
                    return client
                }
            self.pingTasks = tasks.filter { $0.id != pendingTaskRemoval?.id }.sorted(by: Self.taskOrder)
            if let notifications {
                self.notifications = Dictionary(notifications.map { ($0.client, $0) }, uniquingKeysWith: { _, new in new })
            }
            loadError = nil
        } catch is CancellationError {
            return
        } catch {
            loadError = (error as? KomariError) ?? .transport(error.localizedDescription)
        }
        hasLoaded = true
    }

    // MARK: - 服务器

    /// 添加一台服务器，返回面板分配的 UUID 和 agent 令牌。
    func addClient(name: String) async throws -> NewClient {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextWeight = (clients.compactMap(\.weight).max() ?? -1) + 1
        if isDemo {
            let new = NewClient(uuid: "demo-new-\(clients.count)", token: "demo-token")
            var client = ManagedClient(uuid: new.uuid, name: trimmed)
            client.weight = nextWeight
            clients.append(client)
            return new
        }
        let api = await dashboard.authorizedClient()
        let new = try await api.addClient(name: trimmed)
        var added = (try? await api.managedClient(new.uuid)) ?? ManagedClient(uuid: new.uuid, name: trimmed)
        added.token = nil
        if !clients.contains(where: { $0.uuid == added.uuid }) {
            clients.append(added)
        }
        refreshDashboard()
        return new
    }

    /// 提交服务器设置。和本机记录的上一次成功提交比较，只发改过的字段；同一台的提交依次进行。
    func save(_ uuid: String, settings: ClientSettings) async {
        await enqueue("client-\(uuid)") { [self] in
            guard let current = client(uuid) else { return }
            var settings = settings
            // 名字不能清空，清空了就保持原来的
            if settings.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                settings.name = current.name ?? ""
            }
            let changes = settings.changes(from: ClientSettings(current))
            guard !changes.isEmpty else { return }
            do {
                if !isDemo {
                    try await dashboard.authorizedClient().editClient(uuid, changes: changes)
                }
                apply(settings, to: uuid)
                refreshDashboard()
            } catch is CancellationError {
                return
            } catch {
                toast = "没能保存“\(current.displayName)”：\(Self.message(error))"
            }
        }
    }

    /// 直接删除，4 秒内可以撤销；过了时间才从面板里删掉。
    func removeClient(_ uuid: String) {
        guard let index = clients.firstIndex(where: { $0.uuid == uuid }) else { return }
        commitClientRemoval()
        pendingClientRemoval = clients.remove(at: index)
        clientRemovalTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.commitClientRemoval()
        }
    }

    func undoClientRemoval() {
        guard let removed = pendingClientRemoval else { return }
        clientRemovalTimer?.cancel()
        pendingClientRemoval = nil
        clients.append(removed)
        clients.sort(by: ManagedClient.displayOrder)
    }

    private func commitClientRemoval() {
        clientRemovalTimer?.cancel()
        clientRemovalTimer = nil
        guard let removed = pendingClientRemoval else { return }
        pendingClientRemoval = nil
        guard !isDemo else { return }
        Task {
            do {
                try await dashboard.authorizedClient().removeClient(removed.uuid)
                refreshDashboard()
            } catch {
                clients.append(removed)
                clients.sort(by: ManagedClient.displayOrder)
                toast = "没能删除“\(removed.displayName)”：\(Self.message(error))"
            }
        }
    }

    /// 拖动排序：本机先排好，再把新顺序提交到面板。
    func moveClients(from source: IndexSet, to destination: Int) {
        let moving = source.map { clients[$0] }
        var rest = clients.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        let insertAt = destination - source.filter { $0 < destination }.count
        rest.insert(contentsOf: moving, at: max(0, min(insertAt, rest.count)))
        for index in rest.indices { rest[index].weight = index }
        clients = rest
        guard !isDemo else { return }
        let order = clients.map(\.uuid)
        Task {
            await enqueue("order") { [self] in
                do {
                    try await dashboard.authorizedClient().orderClients(order)
                    refreshDashboard()
                } catch {
                    toast = "没能保存顺序：\(Self.message(error))"
                    await load()
                }
            }
        }
    }

    /// 在服务器上安装 agent 的命令。命令里带令牌，只在用户要拷贝时现取。
    func installCommand(for uuid: String) async throws -> String {
        let secret = try await token(for: uuid)
        return installCommand(token: secret)
    }

    func installCommand(token: String) -> String {
        AgentInstall.linuxCommand(
            endpoint: AgentInstall.endpoint(scriptDomain: scriptDomain, panel: dashboard.instance.url),
            token: token
        )
    }

    /// 面板设置了脚本域名时，安装命令用它连接面板。
    func prepareInstallCommand() async {
        guard !isDemo, !hasScriptDomain else { return }
        scriptDomain = try? await dashboard.authorizedClient().scriptDomain()
        hasScriptDomain = true
    }

    private func token(for uuid: String) async throws -> String {
        if isDemo { return "demo-token" }
        await prepareInstallCommand()
        return try await dashboard.authorizedClient().clientToken(uuid)
    }

    private func apply(_ settings: ClientSettings, to uuid: String) {
        guard let index = clients.firstIndex(where: { $0.uuid == uuid }) else { return }
        func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var client = clients[index]
        client.name = clean(settings.name)
        client.region = clean(settings.region)
        client.group = clean(settings.group)
        client.tags = ClientSettings.normalizedTags(settings.tags)
        client.hidden = settings.hidden
        client.remark = clean(settings.remark)
        client.publicRemark = clean(settings.publicRemark)
        client.price = settings.price
        client.currency = clean(settings.currency)
        client.billingCycle = settings.billingCycle
        client.expiredAt = settings.expiredAt
        client.autoRenewal = settings.autoRenewal
        client.trafficLimit = max(0, settings.trafficLimit.rounded())
        client.trafficLimitType = clean(settings.trafficLimitType)
        clients[index] = client
    }

    // MARK: - 离线通知

    func notification(for uuid: String) -> OfflineNotificationConfig {
        notifications[uuid] ?? OfflineNotificationConfig(client: uuid)
    }

    /// 开关和宽限期立即生效，失败时退回。
    func setNotification(_ config: OfflineNotificationConfig) {
        let previous = notifications[config.client]
        guard previous != config else { return }
        notifications[config.client] = config
        guard !isDemo else { return }
        Task {
            await enqueue("notify-\(config.client)") { [self] in
                do {
                    try await dashboard.authorizedClient().setOfflineNotification(config)
                } catch {
                    notifications[config.client] = previous
                    toast = "没能保存离线通知：\(Self.message(error))"
                }
            }
        }
    }

    // MARK: - 延迟监测

    func addTask(_ task: PingTaskConfig) async throws {
        var task = Self.cleaned(task)
        task.weight = (pingTasks.map(\.weight).max() ?? -1) + 1
        if isDemo {
            task.id = (pingTasks.map(\.id).max() ?? 0) + 1
        } else {
            task.id = try await dashboard.authorizedClient().addPingTask(task)
        }
        pingTasks.append(task)
        refreshDashboard()
    }

    /// 提交延迟任务的改动，同一个任务的提交依次进行。
    func saveTask(_ task: PingTaskConfig) async {
        let task = Self.cleaned(task)
        guard task.isValid else { return }
        await enqueue("task-\(task.id)") { [self] in
            guard let index = pingTasks.firstIndex(where: { $0.id == task.id }), pingTasks[index] != task else { return }
            do {
                if !isDemo {
                    try await dashboard.authorizedClient().editPingTask(task)
                }
                if let index = pingTasks.firstIndex(where: { $0.id == task.id }) {
                    pingTasks[index] = task
                }
                refreshDashboard()
            } catch is CancellationError {
                return
            } catch {
                toast = "没能保存“\(task.name)”：\(Self.message(error))"
            }
        }
    }

    func removeTask(_ id: Int) {
        guard let index = pingTasks.firstIndex(where: { $0.id == id }) else { return }
        commitTaskRemoval()
        pendingTaskRemoval = pingTasks.remove(at: index)
        taskRemovalTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.commitTaskRemoval()
        }
    }

    func undoTaskRemoval() {
        guard let removed = pendingTaskRemoval else { return }
        taskRemovalTimer?.cancel()
        pendingTaskRemoval = nil
        pingTasks.append(removed)
        pingTasks.sort(by: Self.taskOrder)
    }

    private func commitTaskRemoval() {
        taskRemovalTimer?.cancel()
        taskRemovalTimer = nil
        guard let removed = pendingTaskRemoval else { return }
        pendingTaskRemoval = nil
        guard !isDemo else { return }
        Task {
            do {
                try await dashboard.authorizedClient().deletePingTasks([removed.id])
                refreshDashboard()
            } catch {
                pingTasks.append(removed)
                pingTasks.sort(by: Self.taskOrder)
                toast = "没能删除“\(removed.name)”：\(Self.message(error))"
            }
        }
    }

    private static func taskOrder(_ a: PingTaskConfig, _ b: PingTaskConfig) -> Bool {
        a.weight != b.weight ? a.weight < b.weight : a.id < b.id
    }

    private static func cleaned(_ task: PingTaskConfig) -> PingTaskConfig {
        var task = task
        task.name = task.name.trimmingCharacters(in: .whitespacesAndNewlines)
        task.target = task.target.trimmingCharacters(in: .whitespacesAndNewlines)
        return task
    }

    // MARK: - 工具

    /// 同一个对象的提交排队依次发，免得先发的请求后到，把新的改动盖掉。
    private func enqueue(_ key: String, _ operation: @escaping @MainActor () async -> Void) async {
        let previous = queues[key]
        let task = Task { @MainActor in
            await previous?.value
            await operation()
        }
        queues[key] = task
        await task.value
    }

    /// 改完让服务器列表马上反映出来。
    private func refreshDashboard() {
        let dashboard = self.dashboard
        Task { await dashboard.refresh(full: true) }
    }

    nonisolated static func message(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    private func applyDemo() {
        clients = DemoData.managedClients
        pingTasks = DemoData.pingTaskConfigs
        notifications = Dictionary(DemoData.offlineNotifications.map { ($0.client, $0) }, uniquingKeysWith: { _, new in new })
        hasLoaded = true
    }
}
