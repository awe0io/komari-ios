import Foundation
import Observation
import KomariKit

/// 面板本身的管理：站点设置、主题、插件、数据，以及每台服务器的流量周期。
/// 和 `AdminModel` 一样，改动先在本机生效再提交，失败就退回并用顶部提示说明。
@Observable
@MainActor
final class SystemModel {
    let dashboard: DashboardModel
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

    @ObservationIgnored private var siteQueue: Task<Void, Never>?

    init(dashboard: DashboardModel) {
        self.dashboard = dashboard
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
        let api = await dashboard.authorizedClient()
        do {
            async let settingsTask = api.siteSettings()
            async let themesTask = api.themes()
            let settings = try await settingsTask
            themes = (try? await themesTask) ?? themes
            site = settings
            siteError = nil
        } catch is CancellationError {
            return
        } catch {
            siteError = (error as? KomariError) ?? .transport(error.localizedDescription)
        }
    }

    /// 改了立即生效，依次提交；失败就退回上一次成功的设置。
    func saveSite(_ settings: SiteSettings) {
        guard let previous = site, previous != settings else { return }
        site = settings
        guard !isDemo else { return }
        let earlier = siteQueue
        siteQueue = Task { [weak self] in
            await earlier?.value
            guard let self else { return }
            do {
                try await self.dashboard.authorizedClient().editSettings(settings.changes(from: previous))
            } catch {
                if self.site == settings { self.site = previous }
                self.toast = "没能保存站点设置：\(AdminModel.message(error))"
            }
        }
    }

    func setTheme(_ short: String) {
        guard var settings = site, settings.theme != short else { return }
        let previous = settings.theme
        settings.theme = short
        site = settings
        guard !isDemo else { return }
        Task {
            do {
                await siteQueue?.value
                try await dashboard.authorizedClient().setTheme(short)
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
            plugins = try await dashboard.authorizedClient().plugins()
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
        Task {
            do {
                let result = try await dashboard.authorizedClient().setPlugin(plugin.short, enabled: enabled, approved: approved)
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
                try await dashboard.authorizedClient().deletePlugin(plugin.short)
            } catch {
                plugins.insert(plugin, at: min(index, plugins.count))
                toast = "没能删除“\(plugin.displayName)”：\(AdminModel.message(error))"
            }
        }
    }

    func pluginLogs(_ plugin: PanelPlugin) async throws -> String {
        if isDemo { return DemoData.pluginLogs }
        return try await dashboard.authorizedClient().pluginLogs(plugin.short)
    }

    // MARK: - 数据

    func loadDatabase() async {
        guard !isDemo else { return }
        do {
            database = try await dashboard.authorizedClient().databaseUsage()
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
            let result = try await dashboard.authorizedClient().vacuumDatabase()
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
                let api = await dashboard.authorizedClient()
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
            traffic[uuid] = try await dashboard.authorizedClient().traffic(uuid)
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
            try await dashboard.authorizedClient().updateTrafficCycle(uuid, update)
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
            try await dashboard.authorizedClient().resetTrafficCycle(uuid)
            await loadTraffic(uuid)
        } catch {
            toast = "没能重置流量：\(AdminModel.message(error))"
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
