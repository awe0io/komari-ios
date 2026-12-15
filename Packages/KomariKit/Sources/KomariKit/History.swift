import Foundation

/// 历史图表的时间范围。
public enum HistoryRange: Int, CaseIterable, Identifiable, Sendable {
    case hour1 = 1
    case hours6 = 6
    case hours12 = 12
    case day1 = 24
    case days3 = 72
    case days7 = 168
    case days30 = 720

    public var id: Int { rawValue }
    public var hours: Int { rawValue }

    public var title: String {
        switch self {
        case .hour1: return "1 小时"
        case .hours6: return "6 小时"
        case .hours12: return "12 小时"
        case .day1: return "24 小时"
        case .days3: return "3 天"
        case .days7: return "7 天"
        case .days30: return "30 天"
        }
    }

    /// 面板只保留 `preserveHours` 小时的记录，超出的范围不提供。
    public static func available(preserveHours: Int?) -> [HistoryRange] {
        guard let preserveHours, preserveHours > 0 else { return [.hour1, .hours6, .hours12, .day1] }
        let ranges = allCases.filter { $0.hours <= preserveHours }
        return ranges.isEmpty ? [.hour1] : ranges
    }

    /// 横轴超过一天时显示日期，否则显示时刻。
    public var showsDate: Bool { hours > 24 }
}

/// 历史图表可以看的指标。
public enum LoadMetric: String, CaseIterable, Identifiable, Sendable {
    case cpu, ram, disk, network, load, connections

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cpu: return "CPU"
        case .ram: return "内存"
        case .disk: return "硬盘"
        case .network: return "网络"
        case .load: return "负载"
        case .connections: return "连接数"
        }
    }

    /// 图例里的系列名，单系列的指标只有一个。
    public var seriesNames: [String] {
        switch self {
        case .network: return ["下载", "上传"]
        case .connections: return ["TCP", "UDP"]
        default: return [title]
        }
    }

    public var isPercentage: Bool {
        switch self {
        case .cpu, .ram, .disk: return true
        default: return false
        }
    }

    /// 纵轴和数值的写法。
    public func format(_ value: Double) -> String {
        switch self {
        case .cpu, .ram, .disk: return KomariFormat.percent(value)
        case .network: return KomariFormat.speed(value)
        case .load: return KomariFormat.load(value)
        case .connections: return KomariFormat.count(value)
        }
    }

    /// 纵轴刻度用的短写法。
    public func axisLabel(_ value: Double) -> String {
        switch self {
        case .cpu, .ram, .disk: return "\(Int(value.rounded()))%"
        case .network: return KomariFormat.speed(value)
        case .load: return value < 10 ? String(format: "%.1f", value) : KomariFormat.count(value)
        case .connections: return KomariFormat.count(value)
        }
    }
}

/// 图表里的一个点。
public struct ChartPoint: Identifiable, Hashable, Sendable {
    public var id: String { "\(series)-\(time.timeIntervalSince1970)" }
    public var time: Date
    public var value: Double
    public var series: String
    /// 同一系列里第几段。段与段之间不连线（比如延迟图里连续丢包的地方）。
    public var segment: Int

    public init(time: Date, value: Double, series: String, segment: Int = 0) {
        self.time = time
        self.value = value
        self.series = series
        self.segment = segment
    }
}

public extension LoadMetric {
    /// 把负载记录换算成图表的点。内存和硬盘的总量在历史记录里经常是 0，用节点信息里的总量补上。
    func points(from records: [LoadRecord], node: Node?) -> [ChartPoint] {
        let names = seriesNames
        var points: [ChartPoint] = []
        points.reserveCapacity(records.count * names.count)
        for record in records {
            switch self {
            case .cpu:
                if let cpu = record.cpu { points.append(.init(time: record.time, value: cpu, series: names[0])) }
            case .ram:
                let total = positive(record.ramTotal) ?? positive(node?.memTotal)
                if let used = record.ram, let total {
                    points.append(.init(time: record.time, value: used / total * 100, series: names[0]))
                }
            case .disk:
                let total = positive(record.diskTotal) ?? positive(node?.diskTotal)
                if let used = record.disk, let total {
                    points.append(.init(time: record.time, value: used / total * 100, series: names[0]))
                }
            case .network:
                if let down = record.netIn { points.append(.init(time: record.time, value: down, series: names[0])) }
                if let up = record.netOut { points.append(.init(time: record.time, value: up, series: names[1])) }
            case .load:
                if let load = record.load { points.append(.init(time: record.time, value: load, series: names[0])) }
            case .connections:
                if let tcp = record.connections { points.append(.init(time: record.time, value: tcp, series: names[0])) }
                if let udp = record.connectionsUdp { points.append(.init(time: record.time, value: udp, series: names[1])) }
            }
        }
        return points
    }

    private func positive(_ value: Double?) -> Double? {
        guard let value, value > 0 else { return nil }
        return value
    }
}

/// 一组数的平均值和最大值，用在图表下面的一行小结。
public struct SeriesSummary: Equatable, Sendable {
    public var average: Double
    public var maximum: Double

    public init?(_ values: [Double]) {
        guard !values.isEmpty else { return nil }
        average = values.reduce(0, +) / Double(values.count)
        maximum = values.max() ?? 0
    }
}

public extension PingHistory {
    /// 某个任务的延迟点。丢包的点不画，并在那里断开折线（换下一段），
    /// 免得断网期间被两头的点连成一条看着正常的线。
    func points(taskID: Int) -> [ChartPoint] {
        var points: [ChartPoint] = []
        var segment = 0
        var lostSinceLast = false
        for record in records ?? [] where record.taskId == taskID {
            if record.isLost {
                lostSinceLast = !points.isEmpty
                continue
            }
            if lostSinceLast {
                segment += 1
                lostSinceLast = false
            }
            points.append(ChartPoint(time: record.time, value: record.value, series: "延迟", segment: segment))
        }
        return points
    }

    /// 某个任务的丢包率（0–100）：优先用服务端算好的，没有就自己数。
    func lossRate(taskID: Int) -> Double? {
        if let loss = tasks?.first(where: { $0.id == taskID })?.loss { return loss }
        let all = (records ?? []).filter { $0.taskId == taskID }
        guard !all.isEmpty else { return nil }
        return Double(all.filter(\.isLost).count) / Double(all.count) * 100
    }
}

/// 把点数控制在 `limit` 以内：等间隔抽样，保留首尾。Swift Charts 点太多时滑动会卡。
public func thin<T>(_ items: [T], limit: Int) -> [T] {
    guard limit > 1, items.count > limit else { return items }
    let step = Double(items.count - 1) / Double(limit - 1)
    return (0..<limit).map { items[Int((Double($0) * step).rounded())] }
}

/// 图表点太多时抽稀，保留峰值：每条线（同一系列的同一段）分成若干桶，每桶留最低和最高的点，
/// 首尾都在。等间隔抽样在 7 天、30 天的范围里会把几分钟的 CPU 打满、带宽跑满跳过去。
public func thinPreservingPeaks(_ points: [ChartPoint], limit: Int) -> [ChartPoint] {
    guard limit > 1, points.count > limit else { return points }
    var groups: [[ChartPoint]] = []
    var index: [String: Int] = [:]
    for point in points {
        let key = "\(point.series)\u{1}\(point.segment)"
        if let i = index[key] {
            groups[i].append(point)
        } else {
            index[key] = groups.count
            groups.append([point])
        }
    }
    var result: [ChartPoint] = []
    result.reserveCapacity(limit + groups.count * 2)
    for group in groups {
        // 每条线按点数分到一份名额，至少首尾两个
        let budget = max(2, Int(Double(limit) * Double(group.count) / Double(points.count)))
        result += peaks(group, budget: budget)
    }
    return result
}

private func peaks(_ items: [ChartPoint], budget: Int) -> [ChartPoint] {
    guard items.count > budget, budget >= 2 else { return items }
    let buckets = max(1, budget / 2)
    let size = Double(items.count) / Double(buckets)
    var kept: [Int] = []
    for bucket in 0..<buckets {
        let lower = Int((Double(bucket) * size).rounded(.down))
        let upper = min(items.count, Int((Double(bucket + 1) * size).rounded(.down)))
        guard lower < upper else { continue }
        var low = lower, high = lower
        for i in lower..<upper {
            if items[i].value < items[low].value { low = i }
            if items[i].value > items[high].value { high = i }
        }
        kept.append(min(low, high))
        if low != high { kept.append(max(low, high)) }
    }
    if kept.first != 0 { kept.insert(0, at: 0) }
    if kept.last != items.count - 1 { kept.append(items.count - 1) }
    return kept.map { items[$0] }
}
