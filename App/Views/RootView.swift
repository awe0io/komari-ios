import SwiftUI
import KomariKit

/// 顶层：底栏三个标签，首页（当前面板的服务器列表）、后台（管理当前面板）和设置。前台时轮询实时数据。
struct RootView: View {
    enum TabKey: Hashable { case home, admin, settings }

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage(PrefKey.refreshInterval) private var interval = RefreshInterval.defaultValue

    /// 演示模式要截详情页时，一启动就停在详情页，不走推入动画（动画期间的滚动会被吞掉）。
    @State private var path: [String] = LaunchOptions.current.opensDetail ? [DemoData.nodes[1].uuid] : []
    @State private var tab: TabKey = LaunchOptions.current.opensAdmin ? .admin
        : LaunchOptions.current.opensSettings ? .settings : .home
    @State private var addingInstance = false
    /// 只有演示截图会从这里直接打开“添加服务器”。
    @State private var addingServer = false
    /// 从列表里的“需要重新登录”提示打开的编辑页。
    @State private var reloginInstance: Instance?
    /// 用系统相机扫了绑定二维码，从 komari://pair 链接打开的。
    @State private var openedLink: PairingLink?
    /// 小组件点了另一个面板的服务器：等切完面板再推入它的详情
    @State private var pendingNode: String?
    @State private var demoScanning = false
    @State private var demoWidgets = false
    @State private var demoStyling = false

    var body: some View {
        TabView(selection: $tab) {
            home
            .tabItem { Label("首页", systemImage: "house") }
            .tag(TabKey.home)

            AdminView()
                .tabItem { Label("后台", systemImage: "wrench.and.screwdriver") }
                .tag(TabKey.admin)

            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(TabKey.settings)
                // 有新版时设置标签上挂个角标，和系统设置一样
                .badge(app.updates.available == nil ? 0 : 1)
        }
        .minimizesTabBarOnScroll()
        .task(id: PollingKey(instanceID: app.selected?.id, isActive: scenePhase == .active, interval: interval)) {
            guard scenePhase == .active, let instance = app.selected else { return }
            await app.dashboard(for: instance).run(interval: interval)
        }
        .onChange(of: app.selected?.id) {
            path = pendingNode.map { [$0] } ?? []
            pendingNode = nil
        }
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            await app.updates.checkIfDue()
        }
        .sheet(isPresented: $addingInstance) {
            NavigationStack {
                InstanceEditorView(mode: .add)
            }
        }
        .sheet(isPresented: $addingServer) {
            if let admin = app.selected.map({ app.admin(for: $0) }) {
                NavigationStack {
                    AddServerView(admin: admin)
                }
            }
        }
        .sheet(item: $reloginInstance) { instance in
            NavigationStack {
                InstanceEditorView(mode: .edit(instance.id))
            }
        }
        .sheet(item: $openedLink) { link in
            // 链接从别的 App、网页打开：先让用户确认地址再领会话
            PairingView(link: link, confirm: !app.isDemo)
        }
        .fullScreenCover(isPresented: $demoScanning) {
            QRScannerView(demo: true) { _ in }
        }
        .fullScreenCover(isPresented: $demoWidgets) {
            WidgetGallery()
        }
        .sheet(isPresented: $demoStyling) {
            ServerStyleSheet(name: "香港 CN2", region: "🇭🇰",
                             style: DemoData.serverStyles.values.first { $0.symbol == "bolt" } ?? ServerStyle()) { _ in }
        }
        .onOpenURL { url in
            if let link = PairingLink(url.absoluteString) {
                tab = .home
                openedLink = link
            } else if let link = DeepLink(url) {
                open(link)
            }
        }
        .onAppear(perform: openDemoScreen)
        // 实时数据更新、换面板、改了个性化时，顺手更新小组件的快照
        .onChange(of: app.selected.flatMap { app.dashboard(for: $0).lastUpdated }) {
            app.writeSnapshot()
        }
        .onChange(of: app.selected?.id) {
            app.writeSnapshot(force: true)
        }
        .onChange(of: app.serverStyles) {
            app.writeSnapshot(force: true)
        }
        .task {
            // 演示模式截图用：详情页、添加服务器准备好了自己通知，其他页面等弹出动画结束
            guard app.isDemo else { return }
            guard !LaunchOptions.current.signalsReadyItself else { return }
            try? await Task.sleep(for: .seconds(1.5))
            LaunchOptions.signalReady()
        }
    }

    /// iPad 等宽屏：左边服务器列表、右边详情；窄屏照常推入详情。两种排法共用 `path`（宽屏只看最后一台）。
    private var splits: Bool { sizeClass == .regular }

    @ViewBuilder
    private var home: some View {
        if splits {
            NavigationSplitView {
                content
                    .navigationSplitViewColumnWidth(min: 340, ideal: 400, max: 480)
            } detail: {
                NavigationStack {
                    if let uuid = path.last, let instance = app.selected {
                        NodeDetailView(model: app.dashboard(for: instance), uuid: uuid, admin: app.admin(for: instance))
                            .id(uuid)
                    } else {
                        ContentUnavailableView("选一台服务器", systemImage: "server.rack",
                                               description: Text("点左边的服务器，在这里看详情。"))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Palette.background)
                    }
                }
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            NavigationStack(path: $path) {
                content
                    .navigationDestination(for: String.self) { uuid in
                        if let instance = app.selected {
                            NodeDetailView(model: app.dashboard(for: instance), uuid: uuid, admin: app.admin(for: instance))
                                .secondaryPage()
                        }
                    }
                    .tabBar(hiddenWhen: !path.isEmpty)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let instance = app.selected {
            ServerListView(model: app.dashboard(for: instance),
                           onOpen: { uuid in if splits { path = [uuid] } else { path.append(uuid) } },
                           onAddServer: { addingServer = true },
                           opensInPlace: splits, selectedID: splits ? path.last : nil) {
                reloginInstance = instance
            }
        } else {
            ContentUnavailableView {
                Label("还没有添加面板", systemImage: "server.rack")
            } description: {
                Text("添加你的 Komari 面板地址，就能在这里看服务器状态。")
            } actions: {
                Button("添加面板") { addingInstance = true }
                    .glassButton(prominent: true)
                    .controlSize(.large)
            }
            .navigationTitle("Komari")
            .toolbarTitleDisplayMode(.inlineLarge)
        }
    }

    /// 小组件点进来：切到它的面板，点的是某台服务器就直接停在它的详情页。
    private func open(_ link: DeepLink) {
        let panelID: String?
        let node: String?
        switch link {
        case .panel(let id): (panelID, node) = (id, nil)
        case .node(let uuid, let panel): (panelID, node) = (panel, uuid)
        }
        tab = .home
        if let panelID, let target = app.instances.first(where: { $0.id.uuidString == panelID }),
           target.id != app.selected?.id {
            pendingNode = node
            app.select(target.id)
        } else {
            path = node.map { [$0] } ?? []
        }
    }

    /// 演示模式下按启动参数直接打开某个页面，CI 截图用。
    private func openDemoScreen() {
        guard app.isDemo else { return }
        switch LaunchOptions.current.screen {
        case .settings:
            tab = .settings
        case .admin, .adminServers, .adminServer, .adminServerBottom, .adminPing, .adminPingTask,
             .adminExec, .adminNotify, .adminSessions, .adminLogs, .adminSite, .adminPlugins, .adminData, .adminTraffic,
             .adminTerminal, .adminFiles, .adminAccount, .adminThemeMarket, .adminPluginMarket, .adminPlugin, .adminChannel:
            tab = .admin
        case .add: addingInstance = true
        case .scan:
            demoScanning = true
        case .widgets:
            demoWidgets = true
        case .serverStyle:
            demoStyling = true
        case .pair:
            openedLink = PairingLink(url: DemoData.instance.url, code: "demo", name: DemoData.instance.name)
        case .adminAdd:
            tab = .admin
            addingServer = true
        case .list, .empty, .detail, .detailCharts, .detailPing, .detailBottom: break
        }
    }
}

private struct PollingKey: Equatable {
    var instanceID: UUID?
    var isActive: Bool
    var interval: Double
}
