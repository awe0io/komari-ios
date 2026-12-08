import SwiftUI
import BackgroundTasks

@main
struct KomariApp: App {
    @State private var app = AppModel()
    @AppStorage(PrefKey.appearance) private var appearance: Appearance = .system
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .tint(Palette.accent)
                .preferredColorScheme(appearance.colorScheme)
        }
        .onChange(of: scenePhase) { _, phase in
            // 退到后台时写一次快照，再约一次后台刷新，小组件就不会一直停在旧数据
            if phase == .background {
                app.writeSnapshot(force: true)
                Self.scheduleRefresh()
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
