import Foundation
import WidgetKit
import KomariKit

// 首页状态句、小组件快照、后台刷新。

extension DashboardModel {
    /// 每台服务器此刻的样子，状态句和小组件都用它。
    func summaries(style: (String) -> ServerStyle?) -> [ServerSummary] {
        nodes.map { node in
            let status = statuses[node.uuid]
            let online = status?.isOnline ?? false
            return ServerSummary(
                id: node.uuid,
                name: node.displayName,
                region: node.region,
                isOnline: online,
                cpu: online ? (status?.cpu).map { $0 / 100 } : nil,
                ram: online ? status?.ramFraction : nil,
                disk: online ? status?.diskFraction : nil,
                netIn: online ? status?.netIn : nil,
                netOut: online ? status?.netOut : nil,
                uptime: online ? status?.uptime : nil,
                lastSeen: status?.time,
                expiresAt: node.expiredAt,
                style: style(node.uuid)
            )
        }
    }
}

extension AppModel {
    func summaries(for instance: Instance) -> [ServerSummary] {
        let model = dashboard(for: instance)
        return model.summaries { self.style($0, in: instance) }
    }

    func headline(for instance: Instance) -> Headline? {
        let model = dashboard(for: instance)
        guard model.hasLoaded, model.error == nil || !model.nodes.isEmpty else { return nil }
        return Headline.make(summaries(for: instance))
    }

    /// 把当前面板写成小组件快照（顺带更新面板列表和当前面板）。前台每 30 秒最多写一次，个性化改了立刻写。
    func writeSnapshot(force: Bool = false) {
        guard !isDemo else { return }
        guard let instance = selected else {
            if !SnapshotStore.isEmpty {
                SnapshotStore.clear()
                WidgetCenter.shared.reloadAllTimelines()
            }
            return
        }
        guard force || Date().timeIntervalSince(lastSnapshotAt) > 30 else { return }
        lastSnapshotAt = Date()
        storeSnapshots([snapshot(for: instance)].compactMap { $0 })
    }

    /// 系统给的后台刷新时间：每个面板都拉一次（小组件可能选了不是当前的面板），更新小组件。
    func refreshInBackground() async {
        guard !isDemo, !instances.isEmpty else { return }
        let models = instances.map { dashboard(for: $0) }
        await withTaskGroup(of: Void.self) { group in
            for model in models {
                group.addTask { await model.refresh(full: true) }
            }
        }
        lastSnapshotAt = Date()
        storeSnapshots(instances.compactMap { snapshot(for: $0) })
    }

    /// 拉取成功就写，服务器全删了也写（空列表）；出错又没有数据时保留上一次的。
    private func snapshot(for instance: Instance) -> PanelSnapshot? {
        let model = dashboard(for: instance)
        guard model.hasLoaded, model.error == nil || !model.nodes.isEmpty else { return nil }
        return PanelSnapshot(
            panelName: model.title,
            updatedAt: model.lastUpdated ?? Date(),
            servers: summaries(for: instance),
            panelID: instance.id.uuidString
        )
    }

    private func storeSnapshots(_ snapshots: [PanelSnapshot]) {
        SnapshotStore.update(
            current: selected?.id.uuidString,
            panels: instances.map { PanelRef(id: $0.id.uuidString, name: dashboard(for: $0).title) },
            snapshots: snapshots
        )
        WidgetCenter.shared.reloadAllTimelines()
    }
}

enum BackgroundRefresh {
    static let identifier = "io.awe0.komari.refresh"
}
