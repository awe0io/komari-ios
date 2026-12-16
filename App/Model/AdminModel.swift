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
    /// 离线通知没取到：编辑页不显示假的“已关闭”，也不让改，免得盖掉面板上的设置。
    private(set) var notificationsUnavailable = false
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
    /// 创建时连的是哪个面板。面板换了地址或登录方式，这个模型里排队的操作就不再带凭据发出去。
    let connection: Int
    /// 通知、登录设备、执行命令、日志
    let panel: PanelModel
    /// 站点、插件、数据、流量周期
    let system: SystemModel

    @ObservationIgnored private var scriptDomain: String?
    @ObservationIgnored private var hasScriptDomain = false
    @ObservationIgnored private var clientRemovalTimer: Task<Void, Never>?
    @ObservationIgnored private var taskRemovalTimer: Task<Void, Never>?
    @ObservationIgnored private var queues: [String: Task<Void, Never>] = [:]
    /// 撤销时间已过、删除请求还没回来的；刷新列表时也别让它们冒回来。
    @ObservationIgnored private var deletingClients: Set<String> = []
    @ObservationIgnored private var deletingTasks: Set<Int> = []
    /// 面板上确认保存过的离线通知；失败时退回它，而不是退回还没确认的上一次改动。
    @ObservationIgnored private var confirmedNotifications: [String: OfflineNotificationConfig] = [:]

    init(dashboard: DashboardModel) {
        self.dashboard = dashboard
        self.connection = dashboard.connection
        self.panel = PanelModel(dashboard: dashboard)
        self.system = SystemModel(dashboard: dashboard)
        if dashboard.isDemo { applyDemo() }
    }

    var isDemo: Bool { dashboard.isDemo }

    /// 带登录状态的客户端，只给创建这个模型时的那个面板用。
    func authorizedClient() async -> KomariClient {
        await dashboard.authorizedClient(connection: connection)
    }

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
        let api = await dashboard.authorizedClient(connection: connection)
        do {
            async let clientsTask = api.managedClients()
            async let tasksTask = api.pingTasks()
            async let notificationsTask = api.offlineNotifications()
            let (clients, tasks) = try await (clientsTask, tasksTask)
            let notifications = try? await notificationsTask
            // 列表接口会带上 agent 令牌，用不到，不留在内存里；等着撤销的那一项先别显示回来
            self.clients = clients
                .filter { $0.uuid != pendingClientRemoval?.uuid && !deletingClients.contains($0.uuid) }
                .map { client in
                    var client = client
                    client.token = nil
                    return client
                }
            self.pingTasks = tasks
                .filter { $0.id != pendingTaskRemoval?.id && !deletingTasks.contains($0.id) }
                .sorted(by: Self.taskOrder)
            if let notifications {
                let loaded = Dictionary(notifications.map { ($0.client, $0) }, uniquingKeysWith: { _, new in new })
                // 正在提交的那几台保留本机的改动
                let saving = Set(queues.keys.filter { $0.hasPrefix("notify-") }.map { String($0.dropFirst(7)) })
                var merged = loaded
                for client in saving { merged[client] = self.notifications[client] }
                self.notifications = merged
                confirmedNotifications = loaded
                notificationsUnavailable = false
            } else if !hasLoaded || notificationsUnavailable {
                notificationsUnavailable = true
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
        let api = await dashboard.authorizedClient(connection: connection)
        let new = try await api.addClient(name: trimmed)
        var added = (try? await api.managedClient(new.uuid)) ?? ManagedClient(uuid: new.uuid, name: trimmed)
        added.token = nil
        if !clients.contains(where: { $0.uuid == added.uuid }) {
            clients.append(added)
        }
        refreshDashboard()
        return new
    }

    /// 提交服务器设置。只提交编辑页相对它打开时（`original`）改过的字段，
    /// 再和本机记录的最新设置比较，只发真正变了的；同一台的提交依次进行。成功返回 true。
    @discardableResult
    func save(_ uuid: String, settings edited: ClientSettings, original: ClientSettings) async -> Bool {
        await enqueue("client-\(uuid)") { [self] in
            guard let current = client(uuid) else { return false }
            let base = ClientSettings(current)
            var settings = base.merging(edited, since: original)
            // 名字不能清空，清空了就保持原来的
            if settings.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                settings.name = current.name ?? ""
            }
            let changes = settings.changes(from: base)
            guard !changes.isEmpty else { return true }
            do {
                if !isDemo {
                    try await dashboard.authorizedClient(connection: connection).editClient(uuid, changes: changes)
                }
                apply(settings, to: uuid)
                refreshDashboard()
                return true
            } catch is CancellationError {
                return false
            } catch {
                toast = "没能保存“\(current.displayName)”：\(Self.message(error))"
                return false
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
        deletingClients.insert(removed.uuid)
        Task {
            defer { deletingClients.remove(removed.uuid) }
            do {
                try await dashboard.authorizedClient(connection: connection).removeClient(removed.uuid)
                // 期间的刷新可能把它带回来了
                clients.removeAll { $0.uuid == removed.uuid }
                refreshDashboard()
            } catch {
                guard !clients.contains(where: { $0.uuid == removed.uuid }) else { return }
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
                    try await dashboard.authorizedClient(connection: connection).orderClients(order)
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
        // 没取到不算取过：下次拷贝命令时再试，免得这一整次运行都用错地址
        guard let domain = try? await dashboard.authorizedClient(connection: connection).scriptDomain() else { return }
        scriptDomain = domain
        hasScriptDomain = true
    }

    private func token(for uuid: String) async throws -> String {
        if isDemo { return "demo-token" }
        await prepareInstallCommand()
        return try await dashboard.authorizedClient(connection: connection).clientToken(uuid)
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

    /// 开关和宽限期立即生效，依次提交（每次都是完整的设置）；失败时退回面板上确认过的设置。
    func setNotification(_ config: OfflineNotificationConfig) {
        guard !notificationsUnavailable, notifications[config.client] != config else { return }
        if confirmedNotifications[config.client] == nil {
            confirmedNotifications[config.client] = notifications[config.client]
        }
        notifications[config.client] = config
        guard !isDemo else { return }
        let key = "notify-\(config.client)"
        Task {
            await enqueue(key) { [self] in
                // 后面又改过：交给最新那一次提交
                guard notifications[config.client] == config else { return }
                do {
                    try await dashboard.authorizedClient(connection: connection).setOfflineNotification(config)
                    confirmedNotifications[config.client] = config
                } catch {
                    if notifications[config.client] == config {
                        notifications[config.client] = confirmedNotifications[config.client]
                    }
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
            task.id = try await dashboard.authorizedClient(connection: connection).addPingTask(task)
        }
        pingTasks.append(task)
        refreshDashboard()
    }

    /// 提交延迟任务的改动：只把编辑页相对它打开时（`original`）改过的字段叠到最新的任务上，
    /// 免得旧快照把已经保存的改动盖回去。同一个任务的提交依次进行。成功返回 true。
    @discardableResult
    func saveTask(_ edited: PingTaskConfig, original: PingTaskConfig) async -> Bool {
        let edited = Self.cleaned(edited)
        let original = Self.cleaned(original)
        return await enqueue("task-\(edited.id)") { [self] in
            guard let current = pingTasks.first(where: { $0.id == edited.id }) else { return false }
            var task = current
            func take<T: Equatable>(_ key: WritableKeyPath<PingTaskConfig, T>) {
                if edited[keyPath: key] != original[keyPath: key] { task[keyPath: key] = edited[keyPath: key] }
            }
            take(\.name); take(\.clients); take(\.defaultOn); take(\.type); take(\.target); take(\.interval)
            guard task.isValid else { return false }
            guard task != current else { return true }
            do {
                if !isDemo {
                    try await dashboard.authorizedClient(connection: connection).editPingTask(task)
                }
                if let index = pingTasks.firstIndex(where: { $0.id == task.id }) {
                    pingTasks[index] = task
                }
                refreshDashboard()
                return true
            } catch is CancellationError {
                return false
            } catch {
                toast = "没能保存“\(task.name)”：\(Self.message(error))"
                return false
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
        deletingTasks.insert(removed.id)
        Task {
            defer { deletingTasks.remove(removed.id) }
            do {
                try await dashboard.authorizedClient(connection: connection).deletePingTasks([removed.id])
                pingTasks.removeAll { $0.id == removed.id }
                refreshDashboard()
            } catch {
                guard !pingTasks.contains(where: { $0.id == removed.id }) else { return }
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
    @discardableResult
    private func enqueue<T: Sendable>(_ key: String, _ operation: @escaping @MainActor () async -> T) async -> T {
        let previous = queues[key]
        let task = Task { @MainActor in
            await previous?.value
            return await operation()
        }
        let marker = Task { @MainActor in _ = await task.value }
        queues[key] = marker
        let result = await task.value
        if queues[key] == marker { queues[key] = nil }
        return result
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
