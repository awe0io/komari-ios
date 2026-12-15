import Foundation
import KomariKit

/// 编辑服务器时表单上的状态。价格、到期、流量在面板里是一个数字或日期，
/// 表单上拆成“方式 + 数值”两部分，这里负责来回换算。
struct ServerDraft: Equatable {
    enum Pricing: String, CaseIterable, Identifiable {
        case hidden, free, paid
        var id: String { rawValue }
        var title: String {
            switch self {
            case .hidden: return "不显示"
            case .free: return "免费"
            case .paid: return "收费"
            }
        }
    }

    enum Expiry: String, CaseIterable, Identifiable {
        case none, date, longTerm
        var id: String { rawValue }
        var title: String {
            switch self {
            case .none: return "不设置"
            case .date: return "指定日期"
            case .longTerm: return "长期"
            }
        }
    }

    enum TrafficUnit: String, CaseIterable, Identifiable {
        case gb = "GB"
        case tb = "TB"
        var id: String { rawValue }
        var bytes: Double {
            switch self {
            case .gb: return 1024 * 1024 * 1024
            case .tb: return 1024 * 1024 * 1024 * 1024
            }
        }
    }

    /// 名字、分组、备注、开关、货币、计费周期、流量计算方式直接改这里；
    /// 价格、到期、流量限额保持面板原值，用来判断有没有改过。
    var base: ClientSettings
    var pricing: Pricing
    var priceText: String
    var expiry: Expiry
    /// 本地时区的日期，只用年月日
    var expiryDate: Date
    var trafficText: String
    var trafficUnit: TrafficUnit

    init(_ settings: ClientSettings, now: Date = Date()) {
        base = settings
        pricing = settings.price < 0 ? .free : settings.price > 0 ? .paid : .hidden
        priceText = settings.price > 0 ? Self.plain(settings.price) : ""
        if let date = settings.expiredAt {
            if Self.isLongTerm(date, now: now) {
                expiry = .longTerm
                expiryDate = Self.defaultExpiry(now: now)
            } else {
                expiry = .date
                expiryDate = Self.localDay(fromUTC: date)
            }
        } else {
            expiry = .none
            expiryDate = Self.defaultExpiry(now: now)
        }
        let traffic = Self.trafficParts(settings.trafficLimit)
        trafficText = traffic.text
        trafficUnit = traffic.unit
    }

    /// 要提交的设置。数值没动过就沿用面板原值，避免换算误差变成一次改动。
    func settings(now: Date = Date()) -> ClientSettings {
        var out = base
        switch pricing {
        case .hidden:
            out.price = 0
        case .free:
            out.price = -1
        case .paid:
            if base.price > 0, priceText == Self.plain(base.price) {
                out.price = base.price
            } else {
                out.price = max(0, Self.number(priceText) ?? 0)
            }
        }

        switch expiry {
        case .none:
            out.expiredAt = nil
        case .date:
            let picked = Self.utcMidnight(fromLocal: expiryDate)
            if let original = base.expiredAt, !Self.isLongTerm(original, now: now),
               Self.sameUTCDay(original, picked) {
                out.expiredAt = original
            } else {
                out.expiredAt = picked
            }
        case .longTerm:
            if let original = base.expiredAt, Self.isLongTerm(original, now: now) {
                out.expiredAt = original
            } else {
                // 和网页后台一样：两百年后
                out.expiredAt = Self.utcMidnight(fromLocal: Self.calendar.date(byAdding: .year, value: 200, to: now) ?? now)
            }
        }

        let original = Self.trafficParts(base.trafficLimit)
        if trafficText == original.text, trafficUnit == original.unit {
            out.trafficLimit = base.trafficLimit
        } else {
            out.trafficLimit = max(0, (Self.number(trafficText) ?? 0) * trafficUnit.bytes)
        }
        return out
    }

    var hasTrafficLimit: Bool { (Self.number(trafficText) ?? 0) > 0 }

    /// 金额填了但不是数字（粘贴了带单位的、只输了“.”）。
    var isPriceInvalid: Bool {
        pricing == .paid && Self.isInvalidNumber(priceText)
    }

    /// 流量限额填了但不是数字。
    var isTrafficInvalid: Bool { Self.isInvalidNumber(trafficText) }

    /// 能自动保存：数字项都是数字。不然先不交，免得把限额清成“不限”、价格清成 0。
    var isValid: Bool { !isPriceInvalid && !isTrafficInvalid }

    private static func isInvalidNumber(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return false }
        guard let value = number(trimmed) else { return true }
        return value < 0
    }

    // MARK: - 换算

    /// 年月日换算一律用公历（本地时区）：系统用佛历、和历时，Calendar.current 的“年”和面板的 UTC 公历对不上。
    /// 日期选择器自己会按用户的历法显示。
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 一百年以后的到期日当作“长期”
    static func isLongTerm(_ date: Date, now: Date = Date()) -> Bool {
        date.timeIntervalSince(now) > 100 * 365 * 86_400
    }

    private static func defaultExpiry(now: Date) -> Date {
        calendar.date(byAdding: .month, value: 1, to: calendar.startOfDay(for: now)) ?? now
    }

    /// 面板按 UTC 零点存到期日；表单用本地日期显示同一个年月日。
    static func localDay(fromUTC date: Date) -> Date {
        let parts = utc.dateComponents([.year, .month, .day], from: date)
        return calendar.date(from: parts) ?? date
    }

    static func utcMidnight(fromLocal date: Date) -> Date {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return utc.date(from: parts) ?? date
    }

    private static func sameUTCDay(_ a: Date, _ b: Date) -> Bool {
        utc.isDate(a, inSameDayAs: b)
    }

    static func trafficParts(_ bytes: Double) -> (text: String, unit: TrafficUnit) {
        guard bytes > 0 else { return ("", .gb) }
        let unit: TrafficUnit = bytes >= TrafficUnit.tb.bytes ? .tb : .gb
        return (plain(bytes / unit.bytes), unit)
    }

    /// 最多两位小数，去掉末尾的 0。不受地区设置影响，小数点总是“.”。
    static func plain(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.contains("."), text.hasSuffix("0") || text.hasSuffix(".") {
            text.removeLast()
        }
        return text
    }

    /// 接受“7.99”“7,99”这两种写法。
    static func number(_ text: String) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty, let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }
}

/// 管理表单里各个菜单的选项，和网页后台一致。
enum AdminOptions {
    static let currencies: [(symbol: String, name: String)] = [
        ("$", "美元"), ("¥", "人民币"), ("€", "欧元"), ("£", "英镑"), ("₽", "卢布"),
        ("₣", "法郎"), ("₹", "卢比"), ("₫", "越南盾"), ("฿", "泰铢"),
    ]

    static func currencyTitle(_ symbol: String) -> String {
        guard let match = currencies.first(where: { $0.symbol == symbol }) else { return symbol }
        return "\(match.symbol) \(match.name)"
    }

    static let billingCycles = [30, 92, 184, 365, 730, 1095, 1825, -1]

    static func cycleTitle(_ days: Int) -> String {
        switch days {
        case 30: return "月付"
        case 92: return "季付"
        case 184: return "半年付"
        case 365: return "年付"
        case 730: return "两年付"
        case 1095: return "三年付"
        case 1825: return "五年付"
        case -1: return "一次性"
        case ..<1: return "未设置"
        default: return "\(days) 天"
        }
    }

    static let trafficTypes = ["sum", "max", "min", "up", "down"]

    static func trafficTypeTitle(_ type: String) -> String {
        switch type {
        case "sum": return "上下行合计"
        case "max": return "上下行取大"
        case "min": return "上下行取小"
        case "up": return "只算上行"
        case "down": return "只算下行"
        default: return type
        }
    }

    /// 离线多久才通知（秒）
    static let gracePeriods = [60, 180, 300, 600, 1800, 3600]

    /// 延迟监测的间隔（秒）
    static let pingIntervals = [10, 30, 60, 120, 300, 600, 1800, 3600]

    static func duration(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) 秒" }
        if seconds < 3600, seconds % 60 == 0 { return "\(seconds / 60) 分钟" }
        if seconds % 3600 == 0 { return "\(seconds / 3600) 小时" }
        return "\(seconds) 秒"
    }

    /// “每分钟”“每 30 秒”“每 5 分钟”
    static func every(_ seconds: Int) -> String {
        switch seconds {
        case 60: return "每分钟"
        case 3600: return "每小时"
        default: return "每 \(duration(seconds))"
        }
    }

    /// 面板里存的值不在预设里时，也放进菜单，免得显示成空白。
    static func options<T: Equatable>(_ presets: [T], including current: T) -> [T] {
        presets.contains(current) ? presets : presets + [current]
    }
}
