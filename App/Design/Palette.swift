import SwiftUI
import UIKit

/// 颜色角色，取值见 DESIGN.md。深浅两套。
enum Palette {
    static let background = dynamic(0xF2F2F7, 0x000000)
    static let surface = dynamic(0xFFFFFF, 0x1C1C1E)
    static let surfaceElevated = dynamic(0xFFFFFF, 0x2C2C2E)
    static let surfaceMuted = dynamic(0xDADADA, 0x282828)
    static let text = dynamic(0x0B0B0B, 0xE4E4E4)
    static let secondary = dynamic(0x535353, 0xA5A5A5)
    static let tertiary = dynamic(0x5C5C5C, 0x969696)
    static let separator = dynamic(0xE7E7E8, 0x38383A)
    static let accent = dynamic(0x007AFF, 0x0A84FF)
    static let accentSoft = dynamic(0xE5F1FF, 0x0B1D33)
    static let success = dynamic(0x34C759, 0x30D158)
    static let warning = dynamic(0xFF9500, 0xFF9F0A)
    static let danger = dynamic(0xFF3B30, 0xFF453A)

    /// 用量的颜色：正常用强调色，偏高提醒，快满了用危险色。
    static func usage(_ fraction: Double) -> Color {
        if fraction >= 0.9 { return danger }
        if fraction >= 0.7 { return warning }
        return accent
    }

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// 字号只取这几档（DESIGN.md）。
enum Typo {
    static let tileValue = Font.system(size: 24, weight: .bold).monospacedDigit()
    static let statValue = Font.system(size: 26, weight: .bold).monospacedDigit()
    static let body = Font.system(size: 17)
    static let secondaryBody = Font.system(size: 15)
    static let secondaryStrong = Font.system(size: 15, weight: .semibold).monospacedDigit()
    static let caption = Font.system(size: 13)
    static let captionStrong = Font.system(size: 13, weight: .medium).monospacedDigit()
    static let axis = Font.system(size: 11)
    static let small = Font.system(size: 12).monospacedDigit()
}
