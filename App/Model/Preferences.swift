import SwiftUI

enum PrefKey {
    static let refreshInterval = "refreshInterval"
    static let appearance = "appearance"
}

enum Appearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// 实时数据的刷新间隔（秒）。
enum RefreshInterval {
    static let options: [Double] = [2, 3, 5, 10, 30]
    static let defaultValue: Double = 3

    static func title(_ seconds: Double) -> String {
        "每 \(Int(seconds)) 秒"
    }
}
