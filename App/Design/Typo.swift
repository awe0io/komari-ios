import SwiftUI

/// 字号只取这几档（DESIGN.md）。
///
/// 正文这几档用系统文字样式：默认字号下正好是 17 / 15 / 13 / 12 / 11，
/// 系统“更大字体”调大调小时跟着变。大数字（26）留在固定字号，卡片按它排的版。
/// 整个 App 的字号上限在 `RootView` 里限到 xxxLarge，辅助功能里的超大字号不再往上放。
enum Typo {
    static let statValue = Font.system(size: 26, weight: .bold).monospacedDigit()
    static let body = Font.system(.body)
    static let secondaryBody = Font.system(.subheadline)
    static let secondaryStrong = Font.system(.subheadline, weight: .semibold).monospacedDigit()
    static let caption = Font.system(.footnote)
    static let captionStrong = Font.system(.footnote, weight: .medium).monospacedDigit()
    static let axis = Font.system(.caption2)
    static let small = Font.system(.caption).monospacedDigit()
}
