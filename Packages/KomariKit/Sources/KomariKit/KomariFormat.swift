import Foundation

/// 界面上数字的统一写法。
public enum KomariFormat {
    /// 表单里的数字：整数不带小数点，其他最多六位小数、去掉末尾的 0。
    public static func plainNumber(_ value: Double) -> String {
        guard value.isFinite else { return "" }
        if value.rounded() == value, abs(value) < 1e15 { return String(Int64(value)) }
        var text = String(format: "%.6f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// 1024 进制，和 Komari 网页端一致：`512 B`、`1.50 KB`、`23.4 MB`、`145 GB`。
    public static func bytes(_ value: Double) -> String {
        guard value.isFinite else { return "–" }
        let units = ["B", "KB", "MB", "GB", "TB", "PB", "EB"]
        var amount = max(value, 0)
        var index = 0
        while amount >= 1024, index < units.count - 1 {
            amount /= 1024
            index += 1
        }
        if index == 0 { return "\(Int(amount.rounded())) B" }
        return "\(significant(amount)) \(units[index])"
    }

    public static func speed(_ bytesPerSecond: Double) -> String {
        bytes(bytesPerSecond) + "/s"
    }

    /// 输入 0–100。`6.4%`、`45.2%`、`100%`。
    public static func percent(_ value: Double) -> String {
        guard value.isFinite else { return "–" }
        let clamped = min(max(value, 0), 100)
        if clamped >= 99.95 { return "100%" }
        return String(format: "%.1f%%", clamped)
    }

    /// 输入 0–1。
    public static func percent(fraction: Double) -> String {
        percent(fraction * 100)
    }

    /// 转成整数，超出范围的钳到边界、NaN 当 0。探针偶尔会报离谱的大数，直接 `Int(...)` 会崩溃。
    public static func clampedInt(_ value: Double) -> Int {
        guard value.isFinite else { return value.isNaN ? 0 : (value > 0 ? .max : .min) }
        if value >= Double(Int.max) { return .max }
        if value <= Double(Int.min) { return .min }
        return Int(value)
    }

    /// `12 天 4 小时`、`4 小时 12 分钟`、`12 分钟`。
    public static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "–" }
        let total = clampedInt(seconds)
        let days = total / 86_400
        let hours = (total % 86_400) / 3600
        let minutes = (total % 3600) / 60
        if days > 0 { return hours > 0 ? "\(days) 天 \(hours) 小时" : "\(days) 天" }
        if hours > 0 { return minutes > 0 ? "\(hours) 小时 \(minutes) 分钟" : "\(hours) 小时" }
        if minutes > 0 { return "\(minutes) 分钟" }
        return "不到 1 分钟"
    }

    /// 只保留最大的单位：`12 天`、`4 小时`、`12 分钟`。
    public static func shortDuration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "–" }
        let total = clampedInt(seconds)
        if total >= 86_400 { return "\(total / 86_400) 天" }
        if total >= 3600 { return "\(total / 3600) 小时" }
        if total >= 60 { return "\(total / 60) 分钟" }
        return "不到 1 分钟"
    }

    /// 小于 0 表示丢包。
    public static func latency(_ milliseconds: Double) -> String {
        guard milliseconds.isFinite else { return "–" }
        if milliseconds < 0 { return "超时" }
        return "\(clampedInt(milliseconds.rounded())) ms"
    }

    public static func load(_ value: Double) -> String {
        guard value.isFinite else { return "–" }
        return String(format: "%.2f", value)
    }

    public static func count(_ value: Double) -> String {
        guard value.isFinite else { return "–" }
        return String(clampedInt(value.rounded()))
    }

    /// 1 位到 3 位有效数字：`1.50`、`23.4`、`145`。
    static func significant(_ value: Double) -> String {
        if value < 10 { return String(format: "%.2f", value) }
        if value < 100 { return String(format: "%.1f", value) }
        return String(format: "%.0f", value)
    }

    /// 价格，例如 `$5.00`。
    public static func price(_ value: Double, currency: String?) -> String {
        let symbol = (currency?.isEmpty == false) ? currency! : "$"
        return symbol + String(format: "%.2f", value)
    }

    /// 计费周期（天数）的说法。
    public static func billingCycle(days: Int) -> String {
        switch days {
        case ..<1: return "一次性"
        case 28...31: return "月"
        case 89...92: return "季度"
        case 180...184: return "半年"
        case 360...366: return "年"
        case 730...732: return "两年"
        case 1095...1097: return "三年"
        default: return "\(days) 天"
        }
    }
}
