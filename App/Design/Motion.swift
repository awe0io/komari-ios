import SwiftUI
import UIKit

/// 全 App 共用的动画取值，见 DESIGN.md“动效”。
///
/// - quick：按下、勾选这类轻反馈，120ms
/// - standard：增删、展开、切换，220ms
/// - spring：出现、消失、状态切换的强调过渡（约 360ms 的弹簧）
/// - data：实时数据变化（数字滚动、进度条），350ms
///
/// 系统开了“减弱动态效果”时，位移和缩放一律不做，只保留淡入淡出。
enum Motion {
    static let quick = Animation.easeOut(duration: 0.12)
    static let standard = Animation.easeInOut(duration: 0.22)
    static let spring = Animation.spring(response: 0.36, dampingFraction: 0.86)
    static let data = Animation.easeInOut(duration: 0.35)

    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    /// 减弱动态效果时换成短淡入淡出。
    static func resolved(_ animation: Animation) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : animation
    }
}

/// `withAnimation` 的替代：遵守“减弱动态效果”。
@discardableResult
func withMotion<Result>(_ animation: Animation = Motion.standard, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(Motion.resolved(animation), body)
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    var animation: Animation
    var value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? .easeInOut(duration: 0.15) : animation, value: value)
    }
}

extension View {
    /// `.animation(_:value:)` 的替代：遵守“减弱动态效果”。
    func motion<Value: Equatable>(_ animation: Animation = Motion.standard, value: Value) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }

    /// 实时数字：数值变化时逐位滚动，而不是整段闪一下。
    func liveNumber<Value: Equatable>(_ value: Value) -> some View {
        contentTransition(.numericText())
            .motion(Motion.data, value: value)
    }

    /// 放在每个标签页的根视图上：一进入二级页面（导航栈不为空）底栏就跟着推入动画收起，
    /// 回到根页面再放出来。只在二级页面上隐藏的话，系统要等页面推完才藏、返回后才猛地出现。
    func tabBar(hiddenWhen hidden: Bool) -> some View {
        toolbar(hidden ? .hidden : .visible, for: .tabBar)
            .motion(Motion.standard, value: hidden)
    }

    /// 二级页面统一用这个，从哪个入口进来底栏都是藏着的。
    func secondaryPage() -> some View {
        toolbar(.hidden, for: .tabBar)
    }
}

extension AnyTransition {
    /// 从底部浮上来的提示（撤销条）。减弱动态效果时只淡入。
    static var floatUp: AnyTransition {
        Motion.reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }

    /// 从顶部落下的提示（错误提示）。
    static var dropDown: AnyTransition {
        Motion.reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)
    }

    /// 出现时轻轻放大（成功的对勾）。
    static var pop: AnyTransition {
        Motion.reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity)
    }
}
