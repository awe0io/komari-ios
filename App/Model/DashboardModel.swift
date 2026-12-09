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
    /// 最近一段时间的总网速，首页概览画实时曲线用。只存在内存里，最多 60 个点。
    private(set) var throughput: [ThroughputSample] = []

    struct ThroughputSample: Identifiable, Hashable {
        var time: Date
        var up: Double
        var down: Double
        var id: Date { time }
    }

    /// 节点信息变化不频繁，隔一阵子才完整拉一次。
    @ObservationIgnored private var lastFullRefresh = Date.distantPast
    /// 配置变了以后，丢掉还在路上的旧请求结果。
    @ObservationIgnored private var generation = 0

    init(instance: Instance, isDemo: Bool = false) {
        self.instance = instance
        self.isDemo = isDemo
        // 演示数据不用等轮询，截图时页面一打开就有内容；曲线先补上过去两分钟
        if isDemo {
            let now = Date()
            for step in stride(from: 40, to: 0, by: -1) {
                let time = now.addingTimeInterval(-Double(step) * 3)
                recordThroughput(DemoData.statuses(at: time), at: time)
            }
            applyDemo()
        }
    }

    // MARK: - 配置

    func apply(_ newValue: Instance) {
        let connectionChanged = newValue.url != instance.url
            || newValue.auth != instance.auth
            || newValue.username != instance.username
        instance = newValue
        if connectionChanged { reset() }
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
        throughput = []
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
    func authorizedClient() async -> KomariClient {
        if instance.auth == .password {
            await ensureSession(for: instance)
        }
        return client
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
        do {
            if full || nodes.isEmpty {
                if instance.auth == .password {
                    await ensureSession(for: instance)
                } else if instance.auth == .app {
                    await checkPairing(for: instance)
                }
                let client = KomariClient(baseURL: instance.url, credential: instance.credential)
                async let nodesTask = client.nodes()
                async let statusTask = client.latestStatus()
                async let settingsTask = client.publicSettings()
                async let versionTask = client.version()
                let (nodes, statuses) = try await (nodesTask, statusTask)
                let settings = try? await settingsTask
                let version = try? await versionTask
                guard generation == self.generation else { return }
                self.nodes = nodes
                self.statuses = statuses
                if let settings { self.settings = settings }
                if let version { self.version = version }
                lastFullRefresh = Date()
            } else {
                let statuses = try await KomariClient(baseURL: instance.url, credential: instance.credential).latestStatus()
                guard generation == self.generation else { return }
                self.statuses = statuses
                // 有新节点上线了，下一轮把节点信息也拉一遍
                if statuses.keys.contains(where: { key in !nodes.contains { $0.uuid == key } }) {
                    lastFullRefresh = .distantPast
                }
            }
            lastUpdated = Date()
            recordThroughput(statuses, at: Date())
            error = nil
            hasLoaded = true
        } catch is CancellationError {
            return
        } catch {
            guard generation == self.generation else { return }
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
            authIssue = .unauthorized("还没有扫码绑定")
            return
        }
        guard let me = try? await KomariClient(baseURL: instance.url, credential: .session(token)).me() else { return }
        authIssue = me.isLoggedIn ? nil : .unauthorized("绑定已失效")
    }

    /// 账号密码方式：会话失效时用保存的密码自动重新登录。需要两步验证码时只能等用户来填。
    private func ensureSession(for instance: Instance) async {
        if let token = instance.secret(.session) {
            let client = KomariClient(baseURL: instance.url, credential: .session(token))
            if let me = try? await client.me(), me.isLoggedIn {
                authIssue = nil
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
            instance.setSecret(token, .session)
            authIssue = nil
        } catch let error as KomariError where error.isAuthProblem {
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
        recordThroughput(statuses, at: Date())
        hasLoaded = true
        error = nil
    }

    private func recordThroughput(_ statuses: [String: NodeStatus], at time: Date) {
        let online = statuses.values.filter(\.isOnline)
        let sample = ThroughputSample(
            time: time,
            up: online.reduce(0) { $0 + ($1.netOut ?? 0) },
            down: online.reduce(0) { $0 + ($1.netIn ?? 0) }
        )
        throughput.append(sample)
        if throughput.count > 60 { throughput.removeFirst(throughput.count - 60) }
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
        var id: String { title }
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
            return filtered.isEmpty ? [] : [NodeGroup(title: "服务器", entries: filtered)]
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
            result.append(NodeGroup(title: "未分组", entries: ungrouped))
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
