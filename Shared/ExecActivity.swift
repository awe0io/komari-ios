#if canImport(ActivityKit)
import ActivityKit
import Foundation

/// 执行命令的实时活动：灵动岛和锁屏上显示几台跑完了。
struct ExecActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var finished: Int
        var failed: Int
        var total: Int
        var isDone: Bool
    }

    var command: String
    var panelName: String
}
#endif
