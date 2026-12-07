import Foundation
import Observation
import KomariKit

/// 一个节点的历史负载和延迟，进入详情页和切换时间范围时加载。
@Observable
@MainActor
final class NodeHistoryModel {
    private(set) var records: [LoadRecord] = []
    private(set) var ping: PingHistory?
    private(set) var isLoading = false
    private(set) var error: KomariError?
    /// 当前数据对应的范围，切换范围时用来判断是不是旧数据。
    private(set) var loadedRange: HistoryRange?

    func load(uuid: String, range: HistoryRange, dashboard: DashboardModel) async {
        isLoading = true
        defer { isLoading = false }

        if dashboard.isDemo {
            records = DemoData.loadHistory(uuid: uuid, hours: range.hours)
            ping = DemoData.pingHistory(uuid: uuid, hours: min(range.hours, 24))
            loadedRange = range
            error = nil
            return
        }

        let client = dashboard.client
        // 延迟记录通常保留得更短，超出的部分请求了也是空的
        let pingHours = min(range.hours, dashboard.settings?.pingRecordPreserveTime ?? range.hours)
        async let recordsTask = client.loadHistory(uuid: uuid, hours: range.hours)
        async let pingTask = client.pingHistory(uuid: uuid, hours: max(pingHours, 1))
        do {
            let records = try await recordsTask
            let ping = try? await pingTask
            guard !Task.isCancelled else { return }
            self.records = records
            self.ping = ping
            loadedRange = range
            error = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            self.error = (error as? KomariError) ?? .transport(error.localizedDescription)
        }
    }
}
