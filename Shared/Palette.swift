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
    static let danger = dynamic(0xFF3B30, 0xFF453A)
    static let successText = dynamic(0x1E7B34, 0x30D158)
    static let warningText = dynamic(0x005FC5, 0x409CFF)
    static let dangerText = dynamic(0xC8251B, 0xFF6961)

    static func headline(_ tone: Headline.Tone?) -> Color {
        switch tone {
        case .good?: return success
        case .warning?: return accent
        case .bad?: return danger
        case .stale?, nil: return tertiary
        }
    }

    /// 用量正常为绿，偏高为蓝，接近满载为红。
    static func usage(_ fraction: Double, forText: Bool = false) -> Color {
        if fraction >= 0.9 { return forText ? dangerText : danger }
        if fraction >= 0.7 { return forText ? warningText : accent }
        return forText ? successText : success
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
