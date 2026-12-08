import SwiftUI
import UIKit
import KomariKit

/// 底栏“后台”标签：管理当前面板的服务器、延迟监测、执行命令、通知、登录设备和日志。游客登录或还没有面板时，说明原因并给出下一步。
struct AdminView: View {
    @Environment(AppModel.self) private var app

    @State private var path: [AdminRoute] = AdminRoute.demoPath
    @State private var addingInstance = false
    @State private var editingInstance: Instance?
    @State private var addingServer = false

    private var admin: AdminModel? {
        app.selected.flatMap { app.admin(for: $0) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("后台")
                .toolbarTitleDisplayMode(.inlineLarge)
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
                            }
                        } else {
                            ContentUnavailableView("游客不能管理面板", systemImage: "lock")
                        }
                    }
                    .toolbar(.hidden, for: .tabBar)
                }
        }
        .task(id: app.selected?.id) {
            guard let admin else { return }
            async let clients: Void = admin.loadIfNeeded()
            async let notification: Void = admin.panel.loadNotification()
            async let sessions: Void = admin.panel.loadSessions()
            _ = await (clients, notification, sessions)
        }
        .onChange(of: app.selected?.id) {
            path = []
        }
        .sheet(isPresented: $addingInstance) {
            NavigationStack {
                InstanceEditorView(mode: .add)
            }
        }
        .sheet(item: $editingInstance) { instance in
            NavigationStack {
                InstanceEditorView(mode: .edit(instance.id))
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
        if let instance = app.selected {
            if let admin {
                manageList(admin: admin, instance: instance)
            } else {
                ContentUnavailableView {
                    Label("游客不能管理面板", systemImage: "lock")
                } description: {
                    Text("“\(instance.name)”现在是游客登录。改用 API Key 或账号密码登录后，就能在这里管理服务器和延迟监测。")
                } actions: {
                    Button("更改登录方式") { editingInstance = instance }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)
                }
            }
        } else {
            ContentUnavailableView {
                Label("还没有添加面板", systemImage: "server.rack")
            } description: {
                Text("添加你的 Komari 面板后，就能在这里管理服务器。")
            } actions: {
                Button("添加面板") { addingInstance = true }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
            }
        }
    }

    private func manageList(admin: AdminModel, instance: Instance) -> some View {
        List {
            Section {
                NavigationLink(value: AdminRoute.servers) {
                    AdminEntryRow(title: "服务器", symbol: "server.rack", color: Color(uiColor: .systemBlue),
                                  count: admin.hasLoaded ? admin.clients.count : nil)
                }
                NavigationLink(value: AdminRoute.pingTasks) {
                    AdminEntryRow(title: "延迟监测", symbol: "stopwatch", color: Color(uiColor: .systemIndigo),
                                  count: admin.hasLoaded ? admin.pingTasks.count : nil)
                }
                NavigationLink(value: AdminRoute.exec) {
                    AdminEntryRow(title: "执行命令", symbol: "apple.terminal", color: Color(uiColor: .systemGray))
                }
            } footer: {
                if let error = admin.loadError {
                    Text("刷新失败：\(AdminModel.message(error))")
                } else if app.instances.count > 1 {
                    Text("管理的是“\(instance.name)”，改动直接保存到面板。在“设置”里切换面板。")
                } else {
                    Text("管理的是“\(instance.name)”，改动直接保存到面板。")
                }
            }

            Section {
                NavigationLink(value: AdminRoute.notifications) {
                    AdminEntryRow(title: "通知", symbol: "bell.badge", color: Color(uiColor: .systemRed),
                                  value: notificationSummary(admin.panel))
                }
                NavigationLink(value: AdminRoute.sessions) {
                    AdminEntryRow(title: "登录设备", symbol: "laptopcomputer.and.iphone", color: Color(uiColor: .systemGreen),
                                  count: admin.panel.sessions?.data.count)
                }
                NavigationLink(value: AdminRoute.logs) {
                    AdminEntryRow(title: "日志", symbol: "doc.text", color: Color(uiColor: .systemOrange))
                }
            } header: {
                Text("面板")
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
        .listSectionSpacing(24)
        .contentMargins(.top, 12, for: .scrollContent)
        .refreshable {
            async let clients: Void = admin.load()
            async let notification: Void = admin.panel.loadNotification()
            async let sessions: Void = admin.panel.loadSessions()
            _ = await (clients, notification, sessions)
        }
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
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            LabeledContent(title) {
                if let count {
                    Text("\(count)")
                        .monospacedDigit()
                } else if let value {
                    Text(value)
                        .lineLimit(1)
                }
            }
        }
    }
}
