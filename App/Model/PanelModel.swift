import Foundation
import Observation
import UIKit
import ActivityKit
import KomariKit

/// 面板级别的管理：通知设置、登录设备、远程执行命令、日志。和 `AdminModel` 一样，改动先在本机生效再提交。
@Observable
@MainActor
final class PanelModel {
    let dashboard: DashboardModel
    /// 创建时连的是哪个面板。面板换了地址或登录方式，这个模型里排队的操作就不再带凭据发出去。
    let connection: Int
    /// 执行命令时灵动岛和锁屏上的实时活动。
    @ObservationIgnored private var activity: Activity<ExecActivityAttributes>?
    /// 切到后台后再多跑一会儿，把结果收完、更新实时活动。
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    /// 用户操作失败的说明，用顶部提示显示。
    var toast: String?

    // 通知
    private(set) var notification: NotificationSettings?
    private(set) var channels: [NotificationChannel] = []
    private(set) var notificationError: KomariError?
    private(set) var isSendingTest = false
    private(set) var testSentAt: Date?

    // 登录设备
    private(set) var sessions: LoginSessions?
    private(set) var sessionsError: KomariError?
    private(set) var pendingSessionRemoval: LoginSession?

    // 日志
    private(set) var logs: [PanelLog] = []
    private(set) var logTotal = 0
    private(set) var logsError: KomariError?
    private(set) var hasLoadedLogs = false
    private(set) var isLoadingLogs = false

    // 执行命令
    private(set) var history: [ExecTask] = []
    private(set) var run: ExecRun?

    @ObservationIgnored private var logPage = 0
    @ObservationIgnored private var logQuery = ""
    @ObservationIgnored private var sessionRemovalTimer: Task<Void, Never>?
    @ObservationIgnored private var notificationQueue: Task<Void, Never>?
    /// 面板上确认保存过的通知设置；排队的保存都和它比，失败也退回它。
    @ObservationIgnored private var confirmedNotification: NotificationSettings?
    /// 本机改过几次通知设置；重新加载期间改过，就不拿旧快照盖掉。
    @ObservationIgnored private var notificationEdits = 0
    /// 每次从第一页重新加载日志加一，旧的翻页请求回来就丢掉。
    @ObservationIgnored private var logGeneration = 0
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    init(dashboard: DashboardModel) {
        self.dashboard = dashboard
        self.connection = dashboard.connection
        if dashboard.isDemo { applyDemo() }
    }

    var isDemo: Bool { dashboard.isDemo }

    /// 一次执行：命令、目标服务器和各自的结果。
    struct ExecRun: Equatable {
        var command: String
        var clients: [String]
        var taskId: String?
        var results: [String: ExecResult] = [:]
        var isPolling = false

        var isFinished: Bool { clients.allSatisfy { results[$0]?.isFinished == true } }
    }

    enum ExecOutcome {
        case started
        /// 账号开了两步验证，要输入验证码
        case needsCode
        case failed
    }

    // MARK: - 通知

    func loadNotification() async {
        guard !isDemo else { return }
        let edits = notificationEdits
        let api = await dashboard.authorizedClient(connection: connection)
        do {
            async let settingsTask = api.notificationSettings()
            async let channelsTask = api.notificationChannels()
            let settings = try await settingsTask
            channels = (try? await channelsTask) ?? channels
            if edits == notificationEdits, notificationQueue == nil {
                notification = settings
                confirmedNotification = settings
            }
            notificationError = nil
        } catch is CancellationError {
            return
        } catch {
            notificationError = (error as? KomariError) ?? .transport(error.localizedDescription)
        }
    }

    var channelName: String? {
        guard let method = notification?.method, !method.isEmpty else { return nil }
        return channels.first { $0.id == method }?.name ?? method
    }

    /// 改了立即生效，依次提交；每次都和面板上确认过的设置比，失败就退回它。
    func saveNotification(_ settings: NotificationSettings) {
        guard let current = notification, current != settings else { return }
        if confirmedNotification == nil { confirmedNotification = current }
        notification = settings
        notificationEdits += 1
        guard !isDemo else { return }
        let earlier = notificationQueue
        let queue = Task {
            await earlier?.value
            // 后面又改过：那一次会把所有改动一起提交
            guard self.notification == settings, let base = self.confirmedNotification else { return }
            do {
                let changes = settings.changes(from: base)
                if !changes.isEmpty { try await self.dashboard.authorizedClient(connection: connection).editSettings(changes) }
                self.confirmedNotification = settings
            } catch {
                if self.notification == settings { self.notification = base }
                self.toast = "没能保存通知设置：\(AdminModel.message(error))"
            }
        }
        notificationQueue = queue
        Task {
            await queue.value
            if self.notificationQueue == queue { self.notificationQueue = nil }
        }
    }

    func sendTestNotification() async {
        isSendingTest = true
        defer { isSendingTest = false }
        do {
            if isDemo {
                try await Task.sleep(for: .seconds(0.6))
            } else {
                await notificationQueue?.value
                try await dashboard.authorizedClient(connection: connection).sendTestNotification()
            }
            testSentAt = Date()
        } catch is CancellationError {
            return
        } catch {
            toast = "测试通知没发出去：\(AdminModel.message(error))"
        }
    }

    /// 用当前的通知方式发一条自己写的通知（比如“今晚 23 点维护”）。成功返回 true。
    func sendNotification(title: String, message: String) async -> Bool {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty || !message.isEmpty else { return false }
        // 面板没选通知方式时也回“成功”，其实什么都没发。先在这里拦下
        if let notification, notification.method.isEmpty || notification.method == "none" || !notification.enabled {
            toast = "还没开启通知，或者没选通知方式"
            return false
        }
        isSendingTest = true
        defer { isSendingTest = false }
        do {
            if isDemo {
                try await Task.sleep(for: .seconds(0.6))
            } else {
                await notificationQueue?.value
                try await dashboard.authorizedClient(connection: connection).sendNotification(title: title.isEmpty ? "通知" : title,
                                                                        message: message)
            }
            testSentAt = Date()
            return true
        } catch is CancellationError {
            return false
        } catch {
            toast = "通知没发出去：\(AdminModel.message(error))"
            return false
        }
    }

    // MARK: - 登录设备

    func loadSessions() async {
        guard !isDemo else { return }
        do {
            var loaded = try await dashboard.authorizedClient(connection: connection).loginSessions()
            loaded.data.removeAll { $0.session == pendingSessionRemoval?.session }
            sessions = loaded
            sessionsError = nil
        } catch is CancellationError {
            return
        } catch {
            sessionsError = (error as? KomariError) ?? .transport(error.localizedDescription)
        }
    }

    /// 最近活动的在前。
    var sortedSessions: [LoginSession] {
        (sessions?.data ?? []).sorted { ($0.lastSeen ?? .distantPast) > ($1.lastSeen ?? .distantPast) }
    }

    func isCurrent(_ session: LoginSession) -> Bool {
        guard let current = sessions?.current, !current.isEmpty else { return false }
        return session.session == current
    }

    /// 直接从列表里去掉，4 秒内可以撤销；过了时间才让它下线。
    func removeSession(_ session: LoginSession) {
        guard !isCurrent(session), let index = sessions?.data.firstIndex(of: session) else { return }
        commitSessionRemoval()
        sessions?.data.remove(at: index)
        pendingSessionRemoval = session
        sessionRemovalTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.commitSessionRemoval()
        }
    }

    /// 除了这台手机，其他登录的设备全部下线。
    func removeOtherSessions() async {
        commitSessionRemoval()
        let others = (sessions?.data ?? []).filter { !isCurrent($0) }
        guard !others.isEmpty else { return }
        // 先算好再删：removeAll 的判断里再读 sessions 会同时访问崩溃
        sessions?.data.removeAll { others.contains($0) }
        guard !isDemo else { return }
        let api = await dashboard.authorizedClient(connection: connection)
        var failed: [LoginSession] = []
        for session in others {
            do {
                try await api.deleteSession(session.session)
            } catch {
                failed.append(session)
            }
        }
        if !failed.isEmpty {
            sessions?.data.append(contentsOf: failed)
            toast = "有 \(failed.count) 台设备没能下线"
        }
    }

    func undoSessionRemoval() {
        guard let removed = pendingSessionRemoval else { return }
        sessionRemovalTimer?.cancel()
        pendingSessionRemoval = nil
        sessions?.data.append(removed)
    }

    private func commitSessionRemoval() {
        sessionRemovalTimer?.cancel()
        sessionRemovalTimer = nil
        guard let removed = pendingSessionRemoval else { return }
        pendingSessionRemoval = nil
        guard !isDemo else { return }
        Task {
            do {
                try await dashboard.authorizedClient(connection: connection).deleteSession(removed.session)
            } catch {
                sessions?.data.append(removed)
                toast = "没能让“\(removed.device)”下线：\(AdminModel.message(error))"
            }
        }
    }

    // MARK: - 日志

    /// 从第一页重新加载；`query` 搜内容、IP。
    func reloadLogs(query: String) async {
        guard !isDemo else { return }
        logGeneration += 1
        logQuery = query
        logPage = 0
        await loadMoreLogs(reset: true)
    }

    func loadMoreLogsIfNeeded(after log: PanelLog) async {
        guard !isDemo, log.id == logs.last?.id, logs.count < logTotal, !isLoadingLogs else { return }
        await loadMoreLogs(reset: false)
    }

    private func loadMoreLogs(reset: Bool) async {
        let generation = logGeneration
        let pageNumber = logPage + 1
        isLoadingLogs = true
        defer { if generation == logGeneration { isLoadingLogs = false } }
        let query = logQuery
        do {
            let page = try await dashboard.authorizedClient(connection: connection).logs(page: pageNumber, limit: 50, query: query)
            guard generation == logGeneration else { return }
            if reset { logs = [] }
            let known = Set(logs.map(\.id))
            logs += page.logs.filter { !known.contains($0.id) }
            logTotal = page.total
            logPage = pageNumber
            logsError = nil
        } catch is CancellationError {
            return
        } catch {
            guard generation == logGeneration else { return }
            logsError = (error as? KomariError) ?? .transport(error.localizedDescription)
        }
        hasLoadedLogs = true
    }

    // MARK: - 执行命令

    func loadHistory() async {
        guard !isDemo else { return }
        if let tasks = try? await dashboard.authorizedClient(connection: connection).execHistory() {
            history = Array(tasks.reversed())
        }
    }

    /// 最近执行过的命令，去掉重复的。
    var recentCommands: [String] {
        var seen = Set<String>()
        return history.map(\.command).filter { seen.insert($0).inserted }
    }

    func exec(command: String, clients: [String], twoFactorCode: String? = nil) async -> ExecOutcome {
        let command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty, !clients.isEmpty else { return .failed }
        if isDemo {
            pollTask?.cancel()
            run = ExecRun(command: command, clients: clients, taskId: "demo", isPolling: true)
            pollTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.8))
                guard let self, !Task.isCancelled else { return }
                self.run?.results = DemoData.execResults(clients: clients)
                self.run?.isPolling = false
            }
            return .started
        }
        do {
            let started = try await dashboard.authorizedClient(connection: connection).exec(command: command, clients: clients, twoFactorCode: twoFactorCode)
            // 新命令确实发出去了才停掉上一条的轮询；发不出去（要验证码、失败）时上一条照常跑完、收尾
            pollTask?.cancel()
            run = ExecRun(command: command, clients: clients, taskId: started.taskId, isPolling: true)
            startActivity(command: command, total: clients.count)
            poll(taskId: started.taskId)
            return .started
        } catch {
            let message = AdminModel.message(error)
            if message.localizedCaseInsensitiveContains("2FA code is required") { return .needsCode }
            if message.localizedCaseInsensitiveContains("Invalid 2FA") {
                toast = "验证码不对，再试一次。"
                return .needsCode
            }
            if message.contains("No clients connected") {
                toast = "选中的服务器都不在线，命令没有发出去。"
            } else {
                toast = "命令没有发出去：\(message)"
            }
            return .failed
        }
    }

    /// 每秒问一次结果，全部跑完或过了 2 分钟就停。
    private func poll(taskId: String) {
        endBackgroundTask()
        // 文档说系统在主线程上调到期回调，但实际有在别的线程调的报告：不能用 MainActor.assumeIsolated 硬断言。
        // 回调是非隔离的闭包，在主线程就当场收尾（系统要求回调返回前结束后台任务），不在就切回主线程。
        let expire: @Sendable () -> Void = { [weak self] in
            let finish: @MainActor @Sendable () -> Void = {
                self?.updateActivity(ending: true)
                self?.endBackgroundTask()
            }
            if Thread.isMainThread {
                MainActor.assumeIsolated(finish)
            } else {
                DispatchQueue.main.async(execute: finish)
            }
        }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "exec", expirationHandler: expire)
        pollTask = Task { [weak self] in
            let deadline = Date().addingTimeInterval(Self.pollLimit)
            while !Task.isCancelled, Date() < deadline {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, self.run?.taskId == taskId else { break }
                if let results = try? await self.dashboard.authorizedClient(connection: connection).execResults(taskId: taskId) {
                    guard self.run?.taskId == taskId else { break }
                    for result in results { self.run?.results[result.client] = result }
                    self.updateActivity()
                }
                if self.run?.isFinished == true { break }
            }
            // 不管怎么退出（跑完、超时、被新命令取消），只要这条还是当前命令就收尾；
            // 被新命令顶掉时，新命令的 startActivity / poll 已经结束了旧的实时活动和后台任务
            guard let self, self.run?.taskId == taskId else { return }
            self.run?.isPolling = false
            self.updateActivity(ending: true)
            self.endBackgroundTask()
            await self.loadHistory()
        }
    }

    /// 最多轮询这么久，实时活动的过期时间也按它定。
    private static let pollLimit: TimeInterval = 120

    /// App 被系统杀掉时来不及收尾，实时活动会一直停在“正在执行”：过了轮询上限再多留一会儿就算过期。
    private static func staleDate() -> Date { Date().addingTimeInterval(pollLimit + 30) }

    // MARK: - 实时活动

    private func activityState(ending: Bool) -> ExecActivityAttributes.ContentState? {
        guard let run else { return nil }
        let results = run.clients.compactMap { run.results[$0] }
        let finished = results.filter(\.isFinished).count
        let failed = results.filter { $0.isFinished && ($0.exitCode ?? 0) != 0 }.count
        return .init(finished: finished, failed: failed, total: run.clients.count, isDone: ending || run.isFinished)
    }

    private func startActivity(command: String, total: Int) {
        if let old = activity {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
            activity = nil
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = ExecActivityAttributes(command: command, panelName: dashboard.title)
        let state = ExecActivityAttributes.ContentState(finished: 0, failed: 0, total: total, isDone: false)
        activity = try? Activity.request(attributes: attributes, content: .init(state: state, staleDate: Self.staleDate()))
    }

    private func updateActivity(ending: Bool = false) {
        guard let activity, let state = activityState(ending: ending) else { return }
        let content = ActivityContent(state: state, staleDate: state.isDone ? nil : Self.staleDate())
        if state.isDone {
            self.activity = nil
            // 跑完在锁屏上留一会儿，让人看到结果
            Task { await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(5 * 60))) }
        } else {
            Task { await activity.update(content) }
        }
    }

    /// 上次 App 被杀掉时残留的“正在执行”实时活动，启动时全部结束掉。
    nonisolated static func endStaleActivities() {
        let stale = Activity<ExecActivityAttributes>.activities
        guard !stale.isEmpty else { return }
        Task {
            for activity in stale { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    // MARK: - 演示

    private func applyDemo() {
        notification = DemoData.notificationSettings
        channels = DemoData.notificationChannels
        sessions = DemoData.loginSessions
        logs = DemoData.panelLogs
        logTotal = logs.count
        hasLoadedLogs = true
        history = DemoData.execHistory
        if LaunchOptions.current.screen == .adminExec {
            let clients = DemoData.execClients
            run = ExecRun(command: "uptime", clients: clients, taskId: "demo",
                          results: DemoData.execResults(clients: clients))
        }
    }
}
