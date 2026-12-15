import SwiftUI
import BackgroundTasks
import KomariKit

@main
struct KomariApp: App {
    @State private var app = AppModel()
    @AppStorage(PrefKey.appearance) private var appearance: Appearance = .system
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // 上次没来得及删的下载（备份、远程文件）
        Downloads.clearAll()
        // 上次被系统杀掉时没收尾的命令实时活动
        PanelModel.endStaleActivities()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .tint(Palette.accent)
                .preferredColorScheme(appearance.colorScheme)
                // 字号跟系统走，但卡片、圆环是按普通字号排的：辅助功能里的超大字号不再往上放
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .onChange(of: scenePhase) { _, phase in
            // 退到后台时写一次快照，再约一次后台刷新，小组件就不会一直停在旧数据
            if phase == .background {
                app.writeSnapshot(force: true)
                // 还没添加面板时没什么可刷新的
                if !app.instances.isEmpty { Self.scheduleRefresh() }
            }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            Self.scheduleRefresh()
            await app.refreshInBackground()
        }
    }

    /// 约下一次后台刷新。系统决定具体时间，一般十几分钟到几小时一次。
    static func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: BackgroundRefresh.identifier)
        request.earliestBeginDate = Date().addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
