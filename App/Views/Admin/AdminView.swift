import SwiftUI
import UIKit
import KomariKit

/// 底栏“后台”标签：管理当前面板的服务器和延迟监测。游客登录或还没有面板时，说明原因并给出下一步。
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
                            }
                        } else {
                            ContentUnavailableView("游客不能管理面板", systemImage: "lock")
                        }
                    }
                    .toolbar(.hidden, for: .tabBar)
                }
        }
        .task(id: app.selected?.id) {
            await admin?.loadIfNeeded()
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
        .refreshable { await admin.load() }
    }
}

/// 后台首页的一行：彩色图标块 + 名字，行尾是数量（加载出来以后才显示）。
private struct AdminEntryRow: View {
    var title: String
    var symbol: String
    var color: Color
    var count: Int?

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
                }
            }
        }
    }
}
