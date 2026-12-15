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
    /// 负载历史加载失败的原因。
    private(set) var error: KomariError?
    /// 延迟历史单独记：它失败不影响负载图。
    private(set) var pingError: KomariError?
    /// 当前数据对应的范围，切换范围时用来判断是不是旧数据。
    private(set) var loadedRange: HistoryRange?

    /// 每次加载加一：快速切换范围、和下拉刷新并发时，只认最后一次的结果和加载状态。
    @ObservationIgnored private var generation = 0

    func load(uuid: String, range: HistoryRange, dashboard: DashboardModel) async {
        generation += 1
        let generation = self.generation
        isLoading = true
        defer { if generation == self.generation { isLoading = false } }

        if dashboard.isDemo {
            records = DemoData.loadHistory(uuid: uuid, hours: range.hours)
            ping = DemoData.pingHistory(uuid: uuid, hours: min(range.hours, 24))
            loadedRange = range
            error = nil
            pingError = nil
            return
        }

        // 密码登录的私有面板会话过期时，先自动续上
        let client = await dashboard.authorizedClient()
        guard generation == self.generation, !Task.isCancelled else { return }
        // 延迟记录通常保留得更短，超出的部分请求了也是空的
        let pingHours = min(range.hours, dashboard.settings?.pingRecordPreserveTime ?? range.hours)
        async let recordsTask = client.loadHistory(uuid: uuid, hours: range.hours)
        async let pingTask = client.pingHistory(uuid: uuid, hours: max(pingHours, 1))
        let recordsResult: Result<[LoadRecord], Error>
        do { recordsResult = .success(try await recordsTask) } catch { recordsResult = .failure(error) }
        let pingResult: Result<PingHistory, Error>
        do { pingResult = .success(try await pingTask) } catch { pingResult = .failure(error) }
        guard generation == self.generation, !Task.isCancelled else { return }

        let rangeChanged = loadedRange != range
        switch recordsResult {
        case .success(let records):
            self.records = records
            error = nil
        case .failure(let failure):
            if failure is CancellationError { return }
            error = Self.wrap(failure)
            // 换了范围却没加载出来：别拿旧范围的数据顶着新范围的标题，清掉让图表显示出错
            if rangeChanged { records = [] }
        }
        switch pingResult {
        case .success(let ping):
            self.ping = ping
            pingError = nil
        case .failure(let failure):
            pingError = Self.wrap(failure)
            if rangeChanged { ping = nil }
        }
        loadedRange = range
    }

    private static func wrap(_ error: Error) -> KomariError {
        (error as? KomariError) ?? .transport(error.localizedDescription)
    }
}
