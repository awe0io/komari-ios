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

    /// 把当前面板写成小组件快照。前台每 30 秒最多写一次，个性化改了立刻写。
    func writeSnapshot(force: Bool = false) {
        guard !isDemo else { return }
        guard let instance = selected else {
            // 面板都删了：小组件不能一直显示已经删掉的面板
            if SnapshotStore.load() != nil {
                SnapshotStore.save(nil)
                WidgetCenter.shared.reloadAllTimelines()
            }
            return
        }
        let model = dashboard(for: instance)
        // 拉取成功就写，服务器全删了也写（空列表）；出错又没有数据时保留上一次的
        guard model.hasLoaded, model.error == nil || !model.nodes.isEmpty else { return }
        guard force || Date().timeIntervalSince(lastSnapshotAt) > 30 else { return }
        lastSnapshotAt = Date()
        SnapshotStore.save(PanelSnapshot(
            panelName: model.title,
            updatedAt: model.lastUpdated ?? Date(),
            servers: summaries(for: instance)
        ))
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// 系统给的后台刷新时间：拉一次当前面板，更新小组件。
    func refreshInBackground() async {
        guard !isDemo, let instance = selected else { return }
        await dashboard(for: instance).refresh(full: true)
        writeSnapshot(force: true)
    }
}

enum BackgroundRefresh {
    static let identifier = "io.awe0.komari.refresh"
}
