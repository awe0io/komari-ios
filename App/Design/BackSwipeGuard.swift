import SwiftUI
import UIKit

extension View {
    /// 可以按住拖动看数值的图表用：iOS 26 起二级页面在任何位置右滑都能返回，
    /// 手指在图表上横着拖就会被当成返回。
    ///
    /// 临界点按起手位置分：
    /// - 从屏幕左边缘 `BackSwipeGuard.edgeWidth` 以内起手：照常返回，和系统的边缘返回一样；
    /// - 从图表里面起手：全屏右滑返回让给图表，拖动只用来看各个时刻的数值。
    ///
    /// 不影响页面其他地方的右滑返回，也不影响上下滚动。
    func guardsBackSwipe() -> some View {
        modifier(BackSwipeGuardModifier())
    }
}

enum BackSwipeGuard {
    /// 系统边缘返回大约认屏幕最左边 20pt，这里稍微放宽一点。
    static let edgeWidth: CGFloat = 24
}

private struct BackSwipeGuardModifier: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.gesture(BackSwipeBlocker())
        } else {
            content
        }
        #else
        // 老系统只有边缘返回，图表里起手本来就不会触发
        content
        #endif
    }
}

#if compiler(>=6.2)
/// 一个只用来“占位”的拖动识别器：图表里起手的拖动由它先认下，导航栏的全屏返回手势要等它失败才能开始。
/// 它不吃掉触摸（图表的选中照常工作），也和其他手势同时识别（页面照常滚动）。
@available(iOS 26.0, *)
private struct BackSwipeBlocker: UIGestureRecognizerRepresentable {
    func makeUIGestureRecognizer(context: Context) -> BlockerRecognizer {
        let recognizer = BlockerRecognizer()
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}

@available(iOS 26.0, *)
final class BlockerRecognizer: UIPanGestureRecognizer {
    /// 已经挂到哪个导航控制器的返回手势上了（只挂一次）。
    private weak var linked: UIGestureRecognizer?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        linkToContentPop()
        // 从屏幕左边缘起手：直接放弃，让返回手势接管
        if let touch = touches.first, let window = view?.window,
           touch.location(in: window).x < BackSwipeGuard.edgeWidth {
            state = .failed
            return
        }
        super.touchesBegan(touches, with: event)
    }

    /// 让所在导航控制器的全屏返回手势等这个识别器失败后才能开始。
    private func linkToContentPop() {
        guard linked == nil else { return }
        var responder: UIResponder? = view
        while let current = responder {
            if let navigation = current as? UINavigationController,
               let pop = navigation.interactiveContentPopGestureRecognizer {
                pop.require(toFail: self)
                linked = pop
                return
            }
            responder = current.next
        }
    }
}
#endif
