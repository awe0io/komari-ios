import Foundation
import Observation
import KomariKit

/// 一个面板的实时数据：节点列表 + 每个节点最新的状态。前台时按间隔轮询。
@Observable
@MainActor
final class DashboardModel {
    private(set) var instance: Instance
    let isDemo: Bool

    private(set) var nodes: [Node] = []
    private(set) var statuses: [String: NodeStatus] = [:]
    private(set) var settings: PublicSettings?
    private(set) var version: VersionInfo?
    private(set) var lastUpdated: Date?
    private(set) var hasLoaded = false
    /// 后台刷新失败的原因，在原地安静地显示。
    private(set) var error: KomariError?
    /// 账号密码方式下自动登录失败的原因（比如需要两步验证码）。
    private(set) var authIssue: KomariError?

    /// 节点信息变化不频繁，隔一阵子才完整拉一次。
    @ObservationIgnored private var lastFullRefresh = Date.distantPast
    /// 配置变了以后，丢掉还在路上的旧请求结果。
    @ObservationIgnored private var generation = 0
    /// 刷新的序号：轮询、下拉、管理操作后的刷新会并行跑，晚发出的结果先到了，早发出的就丢掉，免得旧状态盖掉新状态。
    @ObservationIgnored private var refreshSequence = 0
    /// 最后写进来的状态（任何刷新都带）和节点信息（只有完整刷新带）各自的序号：
    /// 快刷新先回来只说明状态更新了，晚到的完整刷新里的节点名、站点设置照样要写
    @ObservationIgnored private var appliedStatus = 0
    @ObservationIgnored private var appliedFull = 0
    /// 正在进行的续登。首页和后台会同时要客户端，会话过期时只登录一次，大家等同一个结果。
    @ObservationIgnored private var sessionTask: (generation: Int, task: Task<Void, Never>)?
    /// 连到哪个面板：换了地址或登录方式就加一。后台模型创建时记下它，
    /// 排队中的管理操作轮到时对不上就不带凭据，不会落到换过的新面板上。
    @ObservationIgnored private(set) var connection = 0

    init(instance: Instance, isDemo: Bool = false) {
        self.instance = instance
        self.isDemo = isDemo
        // 演示数据不用等轮询，截图时页面一打开就有内容
        if isDemo { applyDemo() }
    }

    // MARK: - 配置

    func apply(_ newValue: Instance) {
        // 只改用户名不算换连接：后台改用户名时会话还有效；编辑面板改了用户名会另外走 credentialsChanged
        let connectionChanged = newValue.url != instance.url || newValue.auth != instance.auth
        instance = newValue
        if connectionChanged {
            connection += 1
            reset()
        }
    }

    /// 密钥变了：清掉旧数据，下次轮询完整重拉。
    func credentialsChanged() {
        reset()
    }

    private func reset() {
        generation += 1
        lastFullRefresh = .distantPast
        nodes = []
        statuses = [:]
        settings = nil
        version = nil
        hasLoaded = false
        error = nil
        authIssue = nil
    }

    var title: String {
        let name = instance.name.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { return name }
        return settings?.sitename ?? "Komari"
    }

    var client: KomariClient {
        KomariClient(baseURL: instance.url, credential: instance.credential)
    }

    /// 管理操作用：账号密码方式先确认会话还有效，过期了自动重新登录。
    /// 等登录的时候用户可能改了面板地址，所以先记下当前面板，返回的客户端始终连它，
    /// 不会把旧面板的操作（比如按编号删任务）发到新地址上。
    /// 期间连接换了（钥匙串里的会话可能已经是新面板的），就不带凭据，让这个过期的操作直接失败，
    /// 免得把新面板的会话发给旧地址。
    func authorizedClient() async -> KomariClient {
        await authorizedClient(connection: connection)
    }

    /// 给某一次连接用的客户端：后台模型创建时记下 `connection`，排队的保存、延迟删除轮到时面板已经换了
    /// （改了地址或登录方式），就返回不带凭据的客户端让它失败，不把旧面板的操作发给新面板。
    func authorizedClient(connection: Int) async -> KomariClient {
        let instance = self.instance
        let generation = self.generation
        guard connection == self.connection else {
            return KomariClient(baseURL: instance.url, credential: .none)
        }
        if instance.auth == .password {
            await ensureSession(for: instance)
        }
        guard generation == self.generation, connection == self.connection else {
            return KomariClient(baseURL: instance.url, credential: .none)
        }
        return KomariClient(baseURL: instance.url, credential: instance.credential)
    }

    // MARK: - 刷新

    func run(interval: Double) async {
        while !Task.isCancelled {
            await refresh(full: Date().timeIntervalSince(lastFullRefresh) > 60)
            try? await Task.sleep(for: .seconds(max(interval, 1)))
        }
    }

    func refresh(full: Bool) async {
        if isDemo {
            applyDemo()
            return
        }
        let generation = self.generation
        let instance = self.instance
        refreshSequence += 1
        let sequence = refreshSequence
        /// 这一轮的状态还能不能用：配置没变，也没有更晚发出的刷新已经写进状态
        func isCurrent() -> Bool { generation == self.generation && sequence > appliedStatus }
        do {
            if full || nodes.isEmpty {
                if instance.auth == .password {
                    await ensureSession(for: instance)
                } else if instance.auth == .app {
                    await checkPairing(for: instance)
                } else if instance.secret(.apiKey) == nil {
                    // 换了面板地址后旧 API Key 已经作废，要重新填
                    authIssue = .unauthorized("还没有填写 API Key")
                }
                // 等登录期间换了面板：钥匙串里的会话可能已经是新面板的，别带着它去请求旧地址
                guard generation == self.generation else { return }
                let client = KomariClient(baseURL: instance.url, credential: instance.credential)
                async let nodesTask = client.nodes()
                async let statusTask = client.latestStatus()
                async let settingsTask = client.publicSettings()
                async let versionTask = client.version()
                let (nodes, statuses) = try await (nodesTask, statusTask)
                let settings = try? await settingsTask
                let version = try? await versionTask
                guard generation == self.generation else { return }
                // 节点信息只和别的完整刷新比
                if sequence > appliedFull {
                    appliedFull = sequence
                    self.nodes = nodes
                    if let settings { self.settings = settings }
                    if let version { self.version = version }
                    lastFullRefresh = Date()
                }
                guard isCurrent() else { return }
                appliedStatus = sequence
                self.statuses = statuses
            } else {
                let statuses = try await KomariClient(baseURL: instance.url, credential: instance.credential).latestStatus()
                guard isCurrent() else { return }
                appliedStatus = sequence
                self.statuses = statuses
                // 有新节点上线了，下一轮把节点信息也拉一遍
                if statuses.keys.contains(where: { key in !nodes.contains { $0.uuid == key } }) {
                    lastFullRefresh = .distantPast
                }
            }
            lastUpdated = Date()
            error = nil
            hasLoaded = true
        } catch is CancellationError {
            return
        } catch {
            // 更晚发出的刷新已经成功了，旧的失败不算数
            guard isCurrent() else { return }
            appliedStatus = sequence
            let failure = (error as? KomariError) ?? .transport(error.localizedDescription)
            self.error = failure
            // 扫码绑定的会话被解绑或过期了，只能重新扫码
            if instance.auth == .app, failure.isAuthProblem {
                authIssue = .unauthorized("绑定已失效，请在面板后台重新扫码")
            }
            hasLoaded = true
        }
    }

    /// 扫码绑定：会话被解绑或过期就只能重新扫码。公开接口照样能用，所以单独问一下还算不算登录。
    private func checkPairing(for instance: Instance) async {
        guard let token = instance.secret(.session) else {
            authIssue = .unauthorized("绑定已失效，请在面板后台重新扫码")
            return
        }
        let generation = self.generation
        guard let me = try? await KomariClient(baseURL: instance.url, credential: .session(token)).me() else { return }
        guard generation == self.generation else { return }
        authIssue = me.isLoggedIn ? nil : .unauthorized("绑定已失效")
    }

    /// 账号密码方式：会话失效时用保存的密码自动重新登录。需要两步验证码时只能等用户来填。
    /// 同时有好几处要用时合并成一次，免得并发发出好几个登录请求（多出会话、撞上登录限流）。
    private func ensureSession(for instance: Instance) async {
        if let running = sessionTask, running.generation == generation {
            await running.task.value
            return
        }
        let generation = self.generation
        let task = Task { await self.renewSession(for: instance, generation: generation) }
        sessionTask = (generation, task)
        await task.value
        if sessionTask?.task == task { sessionTask = nil }
    }

    private func renewSession(for instance: Instance, generation: Int) async {
        if let token = instance.secret(.session) {
            let client = KomariClient(baseURL: instance.url, credential: .session(token))
            do {
                let me = try await client.me()
                // 等旧面板回话期间换了面板：密码可能已经是新面板的，别拿它去登录旧地址
                guard generation == self.generation else { return }
                if me.isLoggedIn {
                    authIssue = nil
                    return
                }
            } catch let error as KomariError where error.isAuthProblem {
                // 会话确实失效了，往下重新登录
                guard generation == self.generation else { return }
            } catch {
                // 网络抖动、超时：会话多半还有效，下一轮再问。这时去重新登录，开了两步验证的账号会被误判成要验证码
                return
            }
        }
        guard let password = instance.secret(.password), !instance.username.isEmpty else {
            authIssue = .unauthorized("还没有填写账号密码")
            return
        }
        do {
            let token = try await KomariClient.login(
                baseURL: instance.url,
                username: instance.username,
                password: password
            )
            // 登录期间换了面板：这是旧面板的会话，别写进钥匙串盖掉新的
            guard generation == self.generation else { return }
            instance.setSecret(token, .session)
            authIssue = nil
        } catch let error as KomariError where error.isAuthProblem {
            // 旧面板的登录失败不算到新面板头上
            guard generation == self.generation else { return }
            authIssue = error
        } catch {
            // 网络问题，下一轮再试
        }
    }

    private func applyDemo() {
        nodes = DemoData.nodes
        statuses = DemoData.statuses()
        settings = DemoData.settings
        version = DemoData.version
        lastUpdated = Date()
        hasLoaded = true
        error = nil
    }

    // MARK: - 给界面用的整理

    struct Entry: Identifiable, Hashable {
        var node: Node
        var status: NodeStatus?
        var id: String { node.uuid }
        var isOnline: Bool { status?.isOnline ?? false }
    }

    struct NodeGroup: Identifiable {
        var title: String
        var entries: [Entry]
        /// 不能直接用标题：用户自己可能建了叫“置顶”“未分组”的组，和 App 合成的组撞上
        var id: String

        init(title: String, entries: [Entry], id: String? = nil) {
            self.title = title
            self.entries = entries
            self.id = id ?? "group:\(title)"
        }
    }

    func node(_ uuid: String) -> Node? {
        nodes.first { $0.uuid == uuid }
    }

    func status(_ uuid: String) -> NodeStatus? {
        statuses[uuid]
    }

    /// 在线的在前，离线的沉到最后；同一类里保持面板的排序。
    var entries: [Entry] {
        let all = nodes.map { Entry(node: $0, status: statuses[$0.uuid]) }
        return all.filter(\.isOnline) + all.filter { !$0.isOnline }
    }

    /// 按面板里设置的分组排；没有设分组时只有一组。
    func groups(matching query: String) -> [NodeGroup] {
        let keyword = query.trimmingCharacters(in: .whitespaces)
        let filtered = keyword.isEmpty ? entries : entries.filter { entry in
            let node = entry.node
            let fields = [node.displayName, node.region, node.os, node.group, node.tags, node.arch]
            return fields.contains { $0?.localizedCaseInsensitiveContains(keyword) == true }
        }

        func groupName(_ node: Node) -> String {
            node.group?.trimmingCharacters(in: .whitespaces) ?? ""
        }
        var buckets: [String: [Entry]] = [:]
        for entry in filtered {
            buckets[groupName(entry.node), default: []].append(entry)
        }
        if buckets.count <= 1 {
            return filtered.isEmpty ? [] : [NodeGroup(title: "服务器", entries: filtered, id: "all")]
        }
        // 分组的先后跟随面板里的服务器顺序（权重），没分组的放最后
        var order: [String] = []
        for node in nodes where !order.contains(groupName(node)) {
            order.append(groupName(node))
        }
        var result = order
            .filter { !$0.isEmpty && buckets[$0] != nil }
            .map { NodeGroup(title: $0, entries: buckets[$0] ?? []) }
        if let ungrouped = buckets[""] {
            result.append(NodeGroup(title: "未分组", entries: ungrouped, id: "ungrouped"))
        }
        return result
    }

    var onlineCount: Int { nodes.filter { statuses[$0.uuid]?.isOnline == true }.count }

    var totalUploadSpeed: Double { onlineStatuses.reduce(0) { $0 + ($1.netOut ?? 0) } }
    var totalDownloadSpeed: Double { onlineStatuses.reduce(0) { $0 + ($1.netIn ?? 0) } }
    var totalUploaded: Double { listedStatuses.reduce(0) { $0 + ($1.netTotalUp ?? 0) } }
    var totalDownloaded: Double { listedStatuses.reduce(0) { $0 + ($1.netTotalDown ?? 0) } }

    private var listedStatuses: [NodeStatus] { nodes.compactMap { statuses[$0.uuid] } }
    private var onlineStatuses: [NodeStatus] { listedStatuses.filter(\.isOnline) }
}
