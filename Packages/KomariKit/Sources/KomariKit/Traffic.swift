import Foundation

/// 流量限额的用量。
public struct TrafficUsage: Equatable, Sendable {
    public var used: Double
    public var limit: Double
    /// 计算方式：sum、max、min、up、down
    public var kind: String

    public var fraction: Double { limit > 0 ? min(max(used / limit, 0), 1) : 0 }

    /// 计算方式的中文说法。
    public var kindName: String {
        switch kind {
        case "sum": return "上下行合计"
        case "min": return "上下行取小"
        case "up": return "只算上行"
        case "down": return "只算下行"
        default: return "上下行取大"
        }
    }
}

public extension Node {
    /// 按面板里设置的方式计算流量用量；没有设限额时返回 nil。
    func trafficUsage(up: Double, down: Double) -> TrafficUsage? {
        guard let limit = trafficLimit, limit > 0 else { return nil }
        let kind = (trafficLimitType ?? "max").lowercased()
        let used: Double
        switch kind {
        case "sum": used = up + down
        case "min": used = Swift.min(up, down)
        case "up": used = up
        case "down": used = down
        default: used = Swift.max(up, down)
        }
        return TrafficUsage(used: used, limit: limit, kind: kind)
    }
}
