import Foundation

/// Komari 返回的时间是 RFC 3339，秒的小数部分最多有 9 位（Go 的纳秒精度），
/// 系统的 ISO8601 解析器处理不了这么多位，所以这里手写一个只认这一种格式的解析器。
enum KomariDate {
    /// 提交给面板的时间：RFC 3339，UTC，精确到秒。
    static func format(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }

    static func parse(_ string: String) -> Date? {
        let s = Array(string.utf8)

        func digits(_ start: Int, _ count: Int) -> Int? {
            guard start >= 0, start + count <= s.count else { return nil }
            var value = 0
            for i in start..<(start + count) {
                let c = s[i]
                guard c >= 48, c <= 57 else { return nil }
                value = value * 10 + Int(c - 48)
            }
            return value
        }

        func char(_ index: Int, _ expected: Character) -> Bool {
            index < s.count && s[index] == expected.asciiValue
        }

        guard s.count >= 19,
              let year = digits(0, 4), char(4, "-"),
              let month = digits(5, 2), char(7, "-"),
              let day = digits(8, 2), char(10, "T") || char(10, " ") || char(10, "t"),
              let hour = digits(11, 2), char(13, ":"),
              let minute = digits(14, 2), char(16, ":"),
              let second = digits(17, 2),
              (1...12).contains(month), (1...daysIn(month: month, year: year)).contains(day),
              hour < 24, minute < 60, second < 61
        else { return nil }

        var index = 19
        var fraction = 0.0
        if char(index, ".") {
            index += 1
            var scale = 0.1
            while index < s.count, s[index] >= 48, s[index] <= 57 {
                fraction += Double(s[index] - 48) * scale
                scale /= 10
                index += 1
            }
        }

        var offset = 0
        if index < s.count {
            if char(index, "Z") || char(index, "z") {
                index += 1
            } else if char(index, "+") || char(index, "-") {
                let sign = char(index, "-") ? -1 : 1
                guard let offsetHour = digits(index + 1, 2), offsetHour < 24 else { return nil }
                index += 3
                // 时区可以只写小时（+08）；写了分钟就得是完整的两位（+08:00、+0800）
                if index < s.count {
                    if char(index, ":") { index += 1 }
                    guard let offsetMinute = digits(index, 2), offsetMinute < 60 else { return nil }
                    offset = sign * (offsetHour * 3600 + offsetMinute * 60)
                    index += 2
                } else {
                    offset = sign * offsetHour * 3600
                }
            } else {
                return nil
            }
        }
        // 后面不能再有别的东西
        guard index == s.count else { return nil }

        let days = daysFromCivil(year: year, month: month, day: day)
        let seconds = Double(days) * 86_400
            + Double(hour * 3600 + minute * 60 + second)
            - Double(offset)
            + fraction
        return Date(timeIntervalSince1970: seconds)
    }

    /// 公历某月有几天。
    static func daysIn(month: Int, year: Int) -> Int {
        switch month {
        case 2:
            let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
            return leap ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    /// 公历日期距 1970-01-01 的天数（Howard Hinnant 的算法）。
    static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let shiftedMonth = (month + 9) % 12
        let dayOfYear = (153 * shiftedMonth + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }
}

public extension Date {
    /// Go 的零值时间（0001-01-01）和 1970 年之前的时间都视为“没有设置”。
    var isMeaningful: Bool { timeIntervalSince1970 > 0 }
}

extension JSONDecoder {
    static func komari() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            guard let date = KomariDate.parse(string) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "无法识别的时间：\(string)"
                )
            }
            return date
        }
        return decoder
    }
}
