import SwiftUI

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
