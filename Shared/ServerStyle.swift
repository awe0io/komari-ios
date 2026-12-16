import SwiftUI

/// 每台服务器在这台手机上的个性化：置顶、图标和颜色。只存在本机，不改面板。
struct ServerStyle: Codable, Hashable {
    var pinned = false
    /// SF Symbol 名字；为空时显示国旗
    var symbol: String?
    var color: StyleColor = .blue

    var isDefault: Bool { !pinned && symbol == nil }

    enum StyleColor: String, Codable, CaseIterable, Identifiable {
        case blue, green, indigo, orange, red, gray, teal, purple, pink, yellow

        var id: String { rawValue }

        var color: Color {
            switch self {
            case .blue: return Color(red: 0, green: 0.478, blue: 1)
            case .green: return Color(red: 0.204, green: 0.78, blue: 0.349)
            case .indigo: return Color(red: 0.345, green: 0.337, blue: 0.839)
            case .orange: return Color(red: 1, green: 0.584, blue: 0)
            case .red: return Color(red: 1, green: 0.231, blue: 0.188)
            case .gray: return Color(red: 0.557, green: 0.557, blue: 0.576)
            case .teal: return Color(red: 0.188, green: 0.69, blue: 0.78)
            case .purple: return Color(red: 0.686, green: 0.322, blue: 0.871)
            case .pink: return Color(red: 1, green: 0.176, blue: 0.333)
            case .yellow: return Color(red: 0.98, green: 0.75, blue: 0.0)
            }
        }

        var title: String {
            switch self {
            case .blue: return "蓝"
            case .green: return "绿"
            case .indigo: return "靛"
            case .orange: return "橙"
            case .red: return "红"
            case .gray: return "灰"
            case .teal: return "青"
            case .purple: return "紫"
            case .pink: return "粉"
            case .yellow: return "黄"
            }
        }
    }

    /// 图标可选的符号：用途 + 硬件 + 地方。
    static let symbols = [
        "server.rack", "cpu", "memorychip", "externaldrive", "network", "globe.asia.australia",
        "cloud", "bolt", "lock.shield", "house", "building.2", "briefcase",
        "gamecontroller", "film", "music.note", "photo", "message", "envelope",
        "cart", "flask", "hammer", "leaf", "flame", "star",
    ]

    /// 读屏时念的中文名，不念 SF Symbol 的英文内部名。
    static func symbolTitle(_ symbol: String) -> String {
        [
            "server.rack": "机架", "cpu": "处理器", "memorychip": "内存", "externaldrive": "硬盘",
            "network": "网络", "globe.asia.australia": "地球", "cloud": "云", "bolt": "闪电",
            "lock.shield": "盾牌", "house": "房子", "building.2": "大楼", "briefcase": "公文包",
            "gamecontroller": "游戏手柄", "film": "电影", "music.note": "音乐", "photo": "照片",
            "message": "消息", "envelope": "信封", "cart": "购物车", "flask": "烧瓶",
            "hammer": "锤子", "leaf": "叶子", "flame": "火焰", "star": "星星",
        ][symbol] ?? "图标"
    }
}

/// 服务器的小图标：设了符号就是彩色圆角方块，没设就是国旗。
struct ServerIcon: View {
    var region: String?
    var style: ServerStyle?
    var size: CGFloat = 28

    var body: some View {
        if let style, let symbol = style.symbol {
            Image(systemName: symbol)
                .font(.system(size: size * 0.55, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(style.color.color, in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
                .accessibilityHidden(true)
        } else if let region, !region.isEmpty {
            Text(region)
                .font(.system(size: size * 0.72))
                .accessibilityHidden(true)
        }
    }
}
