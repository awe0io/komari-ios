import SwiftUI
import UIKit
import KomariKit

/// 底栏“后台”标签：管理当前面板。顶部是面板状态，常用的四项是磁贴，其余是导航列表。还没有面板时给出“添加面板”。
struct AdminView: View {
    @Environment(AppModel.self) private var app

    @State private var path: [AdminRoute] = AdminRoute.demoPath
    @State private var addingInstance = false
    @State private var addingServer = false

    private var admin: AdminModel? {
        app.selected.map { app.admin(for: $0) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("后台")
                .toolbarTitleDisplayMode(.inlineLarge)
                .panelSwitcher()
                .navigationDestination(for: AdminRoute.self) { route in
                    Group {
                        if let admin {
                            switch route {
                            case .servers: AdminServersView(admin: admin)
                            case .server(let uuid): ServerEditorView(admin: admin, uuid: uuid, allowsDelete: true)
                            case .pingTasks: PingTasksView(admin: admin)
                            case .pingTask(let id): PingTaskEditorView(admin: admin, mode: .edit(id))
                            case .exec: ExecView(admin: admin)
                            case .notifications: NotificationSettingsView(panel: admin.panel)
                            case .sessions: LoginSessionsView(panel: admin.panel)
                            case .logs: PanelLogsView(panel: admin.panel)
                            case .site: SiteSettingsView(system: admin.system)
                            case .plugins: PluginsView(system: admin.system)
                            case .data: DataManagementView(system: admin.system)
                            case .traffic(let uuid): TrafficCycleView(system: admin.system, uuid: uuid)
                            case .remote(let tool): RemoteServerPicker(admin: admin, tool: tool)
                            case .terminal(let uuid): TerminalScreen(admin: admin, uuid: uuid)
                            case .files(let uuid): FileBrowserView(admin: admin, uuid: uuid)
                            case .account: AccountView(admin: admin)
                            case .themeMarket: MarketView(system: admin.system, kind: .theme)
                            case .pluginMarket: MarketView(system: admin.system, kind: .plugin)
                            case .plugin(let short): PluginDetailView(admin: admin, short: short)
                            case .channel(let id): ChannelSettingsView(admin: admin, channel: id)
                            case .web(let link): PanelWebView(dashboard: admin.dashboard, link: link)
                            }
                        } else {
                            ContentUnavailableView("还没有添加面板", systemImage: "server.rack")
                        }
                    }
                    .secondaryPage()
                }
                .tabBar(hiddenWhen: !path.isEmpty)
        }
        .pluginApproval(admin?.system)
        // 改了地址、登录方式或密钥，管理数据会换成新的一份；跟着它重新加载，不能只看面板 ID
        .task(id: admin.map { ObjectIdentifier($0) }) {
            guard let admin else { return }
            async let clients: Void = admin.loadIfNeeded()
            async let notification: Void = admin.panel.loadNotification()
            async let sessions: Void = admin.panel.loadSessions()
            async let site: Void = admin.system.loadSite()
            async let plugins: Void = admin.system.loadPlugins()
            async let database: Void = admin.system.loadDatabase()
            async let me: Void = admin.system.loadMe()
            _ = await (clients, notification, sessions, site, plugins, database, me)
        }
        .onChange(of: app.selected?.id) {
            path = []
        }
        .sheet(isPresented: $addingInstance) {
            NavigationStack {
                InstanceEditorView(mode: .add)
            }
        }
        .sheet(isPresented: $addingServer) {
            if let admin {
                NavigationStack {
                    AddServerView(admin: admin)
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let instance = app.selected, let admin {
            manageList(admin: admin, instance: instance)
        } else {
            ContentUnavailableView {
                Label("还没有添加面板", systemImage: "server.rack")
            } description: {
                Text("添加你的 Komari 面板后，就能在这里管理服务器。")
            } actions: {
                Button("添加面板") { addingInstance = true }
                    .glassButton(prominent: true)
                    .controlSize(.large)
            }
        }
    }

    private func manageList(admin: AdminModel, instance: Instance) -> some View {
        List {
            Section {
                AdminStatusCard(admin: admin, instance: instance)
            } footer: {
                if app.instances.count > 1 {
                    Text("改动直接保存到这个面板。点标题切换面板。")
                }
            }

            // 常用的四项做成磁贴，一眼看到数量，也和“设置”的列表区分开
            Section {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    AdminTile(title: "服务器", symbol: "server.rack", color: Color(uiColor: .systemBlue),
                              value: admin.hasLoaded ? admin.clients.count : nil) { path.append(.servers) }
                    AdminTile(title: "延迟监测", symbol: "stopwatch", color: Color(uiColor: .systemIndigo),
                              value: admin.hasLoaded ? admin.pingTasks.count : nil) { path.append(.pingTasks) }
                    AdminTile(title: "登录设备", symbol: "laptopcomputer.and.iphone", color: Color(uiColor: .systemGreen),
                              value: admin.panel.sessions?.data.count) { path.append(.sessions) }
                    AdminTile(title: "插件", symbol: "puzzlepiece.extension", color: Color(uiColor: .systemPurple),
                              value: admin.system.hasLoadedPlugins ? admin.system.enabledPluginCount : nil) { path.append(.plugins) }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section {
                NavigationLink(value: AdminRoute.remote(.terminal)) {
                    AdminEntryRow(title: "终端", symbol: "terminal", color: Color(uiColor: .darkGray))
                }
                NavigationLink(value: AdminRoute.remote(.files)) {
                    AdminEntryRow(title: "文件", symbol: "folder", color: Color(uiColor: .systemCyan))
                }
                NavigationLink(value: AdminRoute.exec) {
                    AdminEntryRow(title: "执行命令", symbol: "apple.terminal", color: Color(uiColor: .systemGray))
                }
                NavigationLink(value: AdminRoute.notifications) {
                    AdminEntryRow(title: "通知", symbol: "bell.badge", color: Color(uiColor: .systemRed),
                                  value: notificationSummary(admin.panel))
                }
                NavigationLink(value: AdminRoute.logs) {
                    AdminEntryRow(title: "日志", symbol: "doc.text", color: Color(uiColor: .systemOrange))
                }
            } header: {
                Text("工具")
            }

            Section {
                NavigationLink(value: AdminRoute.site) {
                    AdminEntryRow(title: "站点和主题", symbol: "globe", color: Color(uiColor: .systemTeal),
                                  value: admin.system.currentThemeName)
                }
                NavigationLink(value: AdminRoute.account) {
                    AdminEntryRow(title: "账号", symbol: "person.crop.circle", color: Color(uiColor: .systemPink),
                                  value: admin.system.me?.username)
                }
                NavigationLink(value: AdminRoute.data) {
                    AdminEntryRow(title: "数据", symbol: "internaldrive", color: Color(uiColor: .systemBrown),
                                  value: admin.system.database?.total.map { KomariFormat.bytes(Double($0)) })
                }
                NavigationLink(value: AdminRoute.web(PanelWebLink(url: PanelWeb.admin(instance.url), title: "网页后台"))) {
                    AdminEntryRow(title: "网页后台", symbol: "safari", color: Color(uiColor: .systemBlue))
                }
            } header: {
                Text("面板")
            } footer: {
                Text("App 里没有的功能，在网页后台里用，已经登录好了。")
            }

            Section {
                Button {
                    addingServer = true
                } label: {
                    Label("添加服务器", systemImage: "plus")
                }
            } footer: {
                Text("添加后会给出一行安装命令，在服务器上运行就能接入。")
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(20)
        .contentMargins(.top, 8, for: .scrollContent)
        .refreshable { await reload(admin) }
    }

    private func reload(_ admin: AdminModel) async {
        async let clients: Void = admin.load()
        async let notification: Void = admin.panel.loadNotification()
        async let sessions: Void = admin.panel.loadSessions()
        async let site: Void = admin.system.loadSite()
        async let plugins: Void = admin.system.loadPlugins()
        async let database: Void = admin.system.loadDatabase()
        _ = await (clients, notification, sessions, site, plugins, database)
    }

    private func notificationSummary(_ panel: PanelModel) -> String? {
        guard let settings = panel.notification else { return nil }
        guard settings.enabled else { return "已关闭" }
        return panel.channelName ?? "已开启"
    }
}

/// 后台首页的一行：彩色图标块 + 名字，行尾是数量或当前值（加载出来以后才显示）。
private struct AdminEntryRow: View {
    var title: String
    var symbol: String
    var color: Color
    var count: Int?
    var value: String?

    var body: some View {
        HStack(spacing: 12) {
            IconBlock(symbol: symbol, color: color)
            LabeledContent(title) {
                if let count {
                    Text("\(count)")
                        .liveNumber(count)
                        .monospacedDigit()
                } else if let value {
                    Text(value)
                        .lineLimit(1)
                }
            }
        }
    }
}

/// 后台顶部的状态卡片：面板连得上吗、有没有服务器离线，下面一行是地址和版本。
private struct AdminStatusCard: View {
    let admin: AdminModel
    let instance: Instance

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle()
                    .fill(tone)
                    .frame(width: 8, height: 8)
                Text(status)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tone == Palette.success ? Palette.text : tone)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                Spacer(minLength: 8)
                if admin.isLoading && !admin.hasLoaded {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            Text(detail)
                .font(Typo.secondaryBody)
                .foregroundStyle(Palette.secondary)
                .lineLimit(2)
                .padding(.leading, 16)
        }
        .padding(.vertical, 4)
        .motion(Motion.standard, value: status)
        .accessibilityElement(children: .combine)
    }

    private var offline: Int {
        admin.dashboard.nodes.count - admin.dashboard.onlineCount
    }

    private var status: String {
        if let error = admin.loadError {
            return error.isAuthProblem ? "没有管理权限" : "连不上面板"
        }
        if !admin.hasLoaded { return "正在连接…" }
        if offline > 0 { return "\(offline) 台服务器离线" }
        return "面板运行正常"
    }

    private var tone: Color {
        if admin.loadError != nil { return Palette.dangerText }
        if !admin.hasLoaded { return Palette.tertiary }
        return offline > 0 ? Palette.dangerText : Palette.success
    }

    private var detail: String {
        if let error = admin.loadError { return AdminModel.message(error) }
        var parts = [instance.address]
        if let version = admin.dashboard.version?.version, !version.isEmpty {
            parts.append("Komari \(version)")
        }
        return parts.joined(separator: " · ")
    }
}

/// 后台的磁贴：彩色圆形图标、右上角的数量、下面是名字。点了进入对应页面。
private struct AdminTile: View {
    var title: String
    var symbol: String
    var color: Color
    var value: Int?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(color, in: Circle())
                    Spacer(minLength: 4)
                    Text(value.map { "\($0)" } ?? "–")
                        .font(.system(size: 26, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(value == nil ? Palette.tertiary : Palette.text)
                        .liveNumber(value ?? -1)
                }
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityLabel(value.map { "\(title)，\($0)" } ?? title)
    }
}

/// 按下时轻轻缩一下、变淡，松手回弹。
struct TileButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}
