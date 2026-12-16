import Foundation
import Observation
import KomariKit

/// 面板本身的管理：站点设置、主题、插件、数据，以及每台服务器的流量周期。
/// 和 `AdminModel` 一样，改动先在本机生效再提交，失败就退回并用顶部提示说明。
@Observable
@MainActor
final class SystemModel {
    let dashboard: DashboardModel
    /// 创建时连的是哪个面板。面板换了地址或登录方式，这个模型里排队的操作就不再带凭据发出去。
    let connection: Int
    var toast: String?

    // 站点
    private(set) var site: SiteSettings?
    private(set) var themes: [PanelTheme] = []
    private(set) var siteError: KomariError?

    // 插件
    private(set) var plugins: [PanelPlugin] = []
    private(set) var hasLoadedPlugins = false
    private(set) var pluginsError: KomariError?
    /// 权限变了、要确认才能启用的插件
    var pluginNeedingApproval: PanelPlugin?

    // 数据
    private(set) var database: DatabaseUsage?
    private(set) var databaseError: KomariError?
    private(set) var isVacuuming = false
    private(set) var isClearing = false
    /// 刚做完的维护操作，页面上给一行结果
    private(set) var lastMaintenance: String?

    // 流量周期，键是服务器 uuid
    private(set) var traffic: [String: ClientTraffic] = [:]
    private(set) var trafficErrors: [String: KomariError] = [:]

    // 账号
    private(set) var me: Me?
    private(set) var meError: KomariError?

    // 市场
    private(set) var themeMarket: [MarketItem]?
    private(set) var pluginMarket: [MarketItem]?
    private(set) var themeMarketError: KomariError?
    private(set) var pluginMarketError: KomariError?
    private(set) var installing: Set<String> = []

    // 备份
    private(set) var isBackingUp = false

    @ObservationIgnored private var siteQueue: Task<Void, Never>?
    /// 插件开关依次提交，连着点几下也按点的顺序生效、失败按顺序退回
    @ObservationIgnored private var pluginQueue: Task<Void, Never>?
    /// 面板上确认保存过的站点设置；排队的保存都和它比，失败也退回它。
    @ObservationIgnored private var confirmedSite: SiteSettings?
    /// 本机改过几次站点设置；重新加载期间改过，就不拿旧快照盖掉。
    @ObservationIgnored private var siteEdits = 0

    init(dashboard: DashboardModel) {
        self.dashboard = dashboard
        self.connection = dashboard.connection
        if dashboard.isDemo { applyDemo() }
    }

    var isDemo: Bool { dashboard.isDemo }

    var currentThemeName: String? {
        guard let short = site?.theme else { return nil }
        return themes.first { $0.short == short }?.displayName ?? short
    }

    var enabledPluginCount: Int { plugins.filter(\.enabled).count }

    // MARK: - 站点

    func loadSite() async {
        guard !isDemo else { return }
        let edits = siteEdits
        let api = await dashboard.authorizedClient(connection: connection)
        do {
            async let settingsTask = api.siteSettings()
            async let themesTask = api.themes()
            let settings = try await settingsTask
            themes = (try? await themesTask) ?? themes
            if edits == siteEdits, siteQueue == nil {
                site = settings
                confirmedSite = settings
            }
            siteError = nil
        } catch is CancellationError {
            return
        } catch {
            siteError = (error as? KomariError) ?? .transport(error.localizedDescription)
        }
    }

    /// 改了立即生效，依次提交；每次都和面板上确认过的设置比，失败就退回它。
    func saveSite(_ settings: SiteSettings) {
        guard let current = site, current != settings else { return }
        if confirmedSite == nil { confirmedSite = current }
        site = settings
        siteEdits += 1
        guard !isDemo else { return }
        let earlier = siteQueue
        let queue = Task {
            await earlier?.value
            // 后面又改过：那一次会把所有改动一起提交。主题走单独的接口，换主题不算
            guard Self.sameIgnoringTheme(self.site, settings), let base = self.confirmedSite else { return }
            do {
                let changes = settings.changes(from: base)
                if !changes.isEmpty { try await self.dashboard.authorizedClient(connection: connection).editSettings(changes) }
                self.confirmedSite = settings
            } catch {
                if Self.sameIgnoringTheme(self.site, settings) {
                    var restored = base
                    // 主题走单独的接口，不跟着退
                    restored.theme = self.site?.theme ?? settings.theme
                    self.site = restored
                }
                self.toast = "没能保存站点设置：\(AdminModel.message(error))"
            }
        }
        siteQueue = queue
        Task {
            await queue.value
            if self.siteQueue == queue { self.siteQueue = nil }
        }
    }

    private static func sameIgnoringTheme(_ current: SiteSettings?, _ settings: SiteSettings) -> Bool {
        guard var current else { return false }
        current.theme = settings.theme
        return current == settings
    }

    func setTheme(_ short: String) {
        guard var settings = site, settings.theme != short else { return }
        let previous = settings.theme
        settings.theme = short
        site = settings
        // 算一次本机改动：同时在重新加载的话，别拿加载回来的旧主题盖掉
        siteEdits += 1
        guard !isDemo else { return }
        Task {
            do {
                await siteQueue?.value
                try await dashboard.authorizedClient(connection: connection).setTheme(short)
                confirmedSite?.theme = short
            } catch {
                if site?.theme == short { site?.theme = previous }
                toast = "没能切换主题：\(AdminModel.message(error))"
            }
        }
    }

    // MARK: - 插件

    func loadPlugins() async {
        guard !isDemo else { return }
        do {
            plugins = try await dashboard.authorizedClient(connection: connection).plugins()
                .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
            pluginsError = nil
            hasLoadedPlugins = true
        } catch is CancellationError {
            return
        } catch {
            pluginsError = (error as? KomariError) ?? .transport(error.localizedDescription)
        }
    }

    func setPlugin(_ plugin: PanelPlugin, enabled: Bool, approved: Bool = false) {
        guard let index = plugins.firstIndex(where: { $0.short == plugin.short }) else { return }
        let previous = plugins[index]
        plugins[index].enabled = enabled
        plugins[index].running = enabled
        guard !isDemo else { return }
        let earlier = pluginQueue
        pluginQueue = Task {
            await earlier?.value
            do {
                let result = try await dashboard.authorizedClient(connection: connection).setPlugin(plugin.short, enabled: enabled, approved: approved)
                if result == .needsApproval {
                    restore(previous)
                    pluginNeedingApproval = previous
                    return
                }
                await loadPlugins()
            } catch {
                restore(previous)
                toast = "没能\(enabled ? "启用" : "停用")“\(plugin.displayName)”：\(AdminModel.message(error))"
            }
        }
    }

    private func restore(_ plugin: PanelPlugin) {
        if let index = plugins.firstIndex(where: { $0.short == plugin.short }) {
            plugins[index] = plugin
        }
    }

    func deletePlugin(_ plugin: PanelPlugin) {
        guard let index = plugins.firstIndex(where: { $0.short == plugin.short }) else { return }
        plugins.remove(at: index)
        guard !isDemo else { return }
        Task {
            do {
                try await dashboard.authorizedClient(connection: connection).deletePlugin(plugin.short)
            } catch {
                plugins.insert(plugin, at: min(index, plugins.count))
                toast = "没能删除“\(plugin.displayName)”：\(AdminModel.message(error))"
            }
        }
    }

    func pluginLogs(_ plugin: PanelPlugin) async throws -> String {
        if isDemo { return DemoData.pluginLogs }
        return try await dashboard.authorizedClient(connection: connection).pluginLogs(plugin.short)
    }

    // MARK: - 数据

    func loadDatabase() async {
        guard !isDemo else { return }
        do {
            database = try await dashboard.authorizedClient(connection: connection).databaseUsage()
            databaseError = nil
        } catch is CancellationError {
            return
        } catch {
            databaseError = (error as? KomariError) ?? .transport(error.localizedDescription)
        }
    }

    func vacuum() async {
        isVacuuming = true
        defer { isVacuuming = false }
        do {
            if isDemo {
                try await Task.sleep(for: .seconds(1))
                lastMaintenance = "压缩完成，腾出了 12.4 MB"
                return
            }
            let result = try await dashboard.authorizedClient(connection: connection).vacuumDatabase()
            if let reclaimed = result.reclaimed {
                lastMaintenance = reclaimed > 0 ? "压缩完成，腾出了 \(KomariFormat.bytes(Double(reclaimed)))" : "压缩完成，已经很紧凑了"
            } else {
                lastMaintenance = "压缩完成"
            }
            await loadDatabase()
        } catch is CancellationError {
            return
        } catch {
            toast = "没能压缩数据库：\(AdminModel.message(error))"
        }
    }

    enum RecordScope {
        case load
        case all
    }

    func clearRecords(_ scope: RecordScope) async {
        isClearing = true
        defer { isClearing = false }
        do {
            if isDemo {
                try await Task.sleep(for: .seconds(0.6))
            } else {
                let api = await dashboard.authorizedClient(connection: connection)
                switch scope {
                case .load: try await api.clearLoadRecords()
                case .all: try await api.clearAllRecords()
                }
            }
            lastMaintenance = scope == .load ? "负载记录已清空" : "负载和延迟记录都已清空"
            await loadDatabase()
        } catch is CancellationError {
            return
        } catch {
            toast = "没能清空记录：\(AdminModel.message(error))"
        }
    }

    // MARK: - 流量周期

    func loadTraffic(_ uuid: String) async {
        guard !isDemo else { return }
        do {
            traffic[uuid] = try await dashboard.authorizedClient(connection: connection).traffic(uuid)
            trafficErrors[uuid] = nil
        } catch is CancellationError {
            return
        } catch {
            trafficErrors[uuid] = (error as? KomariError) ?? .transport(error.localizedDescription)
        }
    }

    /// 保存流量周期。成功返回 true。
    func saveTraffic(_ uuid: String, _ update: TrafficCycleUpdate) async -> Bool {
        if isDemo {
            traffic[uuid]?.mode = update.mode.rawValue
            traffic[uuid]?.resetDay = update.resetDay
            traffic[uuid]?.intervalDays = update.intervalDays
            return true
        }
        do {
            try await dashboard.authorizedClient(connection: connection).updateTrafficCycle(uuid, update)
            await loadTraffic(uuid)
            return true
        } catch {
            toast = "没能保存流量周期：\(AdminModel.message(error))"
            return false
        }
    }

    func resetTraffic(_ uuid: String) async {
        if isDemo {
            traffic[uuid]?.effectiveUp = 0
            traffic[uuid]?.effectiveDown = 0
            return
        }
        do {
            try await dashboard.authorizedClient(connection: connection).resetTrafficCycle(uuid)
            await loadTraffic(uuid)
        } catch {
            toast = "没能重置流量：\(AdminModel.message(error))"
        }
    }

    // MARK: - 账号

    func loadMe() async {
        if isDemo {
            me = Me(loggedIn: true, username: "admin", uuid: "demo", twoFactorEnabled: false)
            return
        }
        do {
            me = try await dashboard.authorizedClient(connection: connection).me()
            meError = nil
        } catch is CancellationError {
            return
        } catch {
            meError = (error as? KomariError) ?? .transport(error.localizedDescription)
        }
    }

    enum AccountOutcome {
        case done
        case needsCode
        case failed(String)
    }

    /// 改用户名或密码。成功后由调用方更新本机保存的账号。
    func updateAccount(username: String? = nil, password: String? = nil, code: String? = nil) async -> AccountOutcome {
        if isDemo {
            try? await Task.sleep(for: .seconds(0.6))
            if let username { me?.username = username }
            return .done
        }
        guard let uuid = me?.uuid, !uuid.isEmpty else {
            return .failed("取不到当前账号。用 API Key 登录时不能改账号密码，请改用账号密码或扫码登录。")
        }
        do {
            try await dashboard.authorizedClient(connection: connection).updateAccount(uuid: uuid, username: username, password: password, twoFactorCode: code)
            if let username { me?.username = username }
            return .done
        } catch let error as KomariError {
            if case .twoFactorRequired = error { return .needsCode }
            return .failed(AdminModel.message(error))
        } catch {
            return .failed(AdminModel.message(error))
        }
    }

    // MARK: - 市场

    enum MarketKind {
        case theme
        case plugin
    }

    func market(_ kind: MarketKind) -> [MarketItem]? {
        kind == .theme ? themeMarket : pluginMarket
    }

    func isInstalled(_ item: MarketItem, kind: MarketKind) -> Bool {
        switch kind {
        case .theme: themes.contains { $0.short == item.short }
        case .plugin: plugins.contains { $0.short == item.short }
        }
    }

    func loadMarket(_ kind: MarketKind, refresh: Bool = false) async {
        if isDemo {
            themeMarket = DemoData.themeMarket
            pluginMarket = DemoData.pluginMarket
            return
        }
        do {
            let api = await dashboard.authorizedClient(connection: connection)
            switch kind {
            case .theme:
                async let catalog = api.themeMarket(refresh: refresh)
                async let installed: Void = loadSite()
                themeMarket = try await catalog
                _ = await installed
            case .plugin:
                async let catalog = api.pluginMarket(refresh: refresh)
                async let installed: Void = loadPlugins()
                pluginMarket = try await catalog
                _ = await installed
            }
            setMarketError(nil, kind)
        } catch is CancellationError {
            return
        } catch {
            setMarketError((error as? KomariError) ?? .transport(error.localizedDescription), kind)
        }
    }

    /// 两个市场的出错分开记，一个没拉下来不影响另一个。
    func marketError(_ kind: MarketKind) -> KomariError? {
        kind == .theme ? themeMarketError : pluginMarketError
    }

    private func setMarketError(_ error: KomariError?, _ kind: MarketKind) {
        switch kind {
        case .theme: themeMarketError = error
        case .plugin: pluginMarketError = error
        }
    }

    func install(_ item: MarketItem, kind: MarketKind) async {
        installing.insert(item.id)
        defer { installing.remove(item.id) }
        do {
            if isDemo {
                try await Task.sleep(for: .seconds(1))
                switch kind {
                case .theme: themes.append(PanelTheme(short: item.short, name: item.displayName, version: item.version))
                case .plugin: plugins.append(PanelPlugin(short: item.short, name: item.displayName, version: item.version,
                                                         enabled: false, running: false))
                }
                return
            }
            let api = await dashboard.authorizedClient(connection: connection)
            switch kind {
            case .theme:
                try await api.installTheme(item)
                await loadSite()
            case .plugin:
                try await api.installPlugin(item)
                await loadPlugins()
            }
        } catch is CancellationError {
            return
        } catch {
            toast = "没能安装“\(item.displayName)”：\(AdminModel.message(error))"
        }
    }

    // MARK: - 备份

    /// 下载面板备份到本机临时目录，返回路径。失败时给顶部提示。
    func downloadBackup() async -> URL? {
        isBackingUp = true
        defer { isBackingUp = false }
        do {
            if isDemo {
                try await Task.sleep(for: .seconds(0.8))
                let url = try Downloads.destination(for: "komari-backup-demo.zip")
                try Data("demo".utf8).write(to: url)
                return url
            }
            return try await dashboard.authorizedClient(connection: connection).downloadBackup()
        } catch is CancellationError {
            return nil
        } catch {
            toast = "没能下载备份：\(AdminModel.message(error))"
            return nil
        }
    }

    // MARK: - 演示

    private func applyDemo() {
        site = DemoData.siteSettings
        themes = DemoData.themes
        plugins = DemoData.plugins
        hasLoadedPlugins = true
        database = DemoData.database
        traffic = DemoData.traffic
    }
}
