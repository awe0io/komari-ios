import SwiftUI
import UniformTypeIdentifiers
import UIKit
import KomariKit

/// “后台”标签里的导航目标。
enum AdminRoute: Hashable {
    case servers
    case server(String)
    case pingTasks
    case pingTask(Int)
    case exec
    case notifications
    case sessions
    case logs
    case site
    case plugins
    case data
    case traffic(String)
    case remote(RemoteTool)
    case terminal(String)
    case files(String)
    case account
    case themeMarket
    case pluginMarket
    case plugin(String)
    case channel(String)
    /// 面板自己的网页：网页后台、插件自带的页面
    case web(PanelWebLink)

    /// 演示模式截图时一打开后台就停在这些页面。
    static var demoPath: [AdminRoute] {
        let launch = LaunchOptions.current
        guard launch.isDemo else { return [] }
        switch launch.screen {
        case .adminServers: return [.servers]
        case .adminServer, .adminServerBottom: return [.servers, .server("demo-hongkong")]
        case .adminPing: return [.pingTasks]
        case .adminPingTask: return [.pingTasks, .pingTask(4)]
        case .adminExec: return [.exec]
        case .adminNotify: return [.notifications]
        case .adminSessions: return [.sessions]
        case .adminLogs: return [.logs]
        case .adminSite: return [.site]
        case .adminPlugins: return [.plugins]
        case .adminData: return [.data]
        case .adminTraffic: return [.servers, .server("demo-hongkong"), .traffic("demo-hongkong")]
        case .adminTerminal: return [.remote(.terminal), .terminal("demo-hongkong")]
        case .adminFiles: return [.remote(.files), .files("demo-hongkong")]
        case .adminAccount: return [.account]
        case .adminThemeMarket: return [.site, .themeMarket]
        case .adminPluginMarket: return [.plugins, .pluginMarket]
        case .adminPlugin: return [.plugins, .plugin("tg-bot")]
        case .adminChannel: return [.notifications, .channel("bark")]
        default: return []
        }
    }
}

/// 管理后台的服务器列表：点进去编辑，左滑删除（可撤销），“排序”后拖动调整顺序，右上角添加。
struct AdminServersView: View {
    let admin: AdminModel

    @State private var adding = false
    @State private var editMode: EditMode = .inactive

    private var isSorting: Bool { editMode.isEditing }

    var body: some View {
        List {
            if !admin.clients.isEmpty {
                Section {
                    ForEach(admin.clients) { client in
                        NavigationLink(value: AdminRoute.server(client.uuid)) {
                            ManagedClientRow(client: client)
                        }
                        .deleteDisabled(isSorting)
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { admin.clients[$0].uuid }
                        withMotion(Motion.standard) {
                            for id in ids { admin.removeClient(id) }
                        }
                    }
                    .onMove { source, destination in
                        admin.moveClients(from: source, to: destination)
                    }
                } footer: {
                    if let error = admin.loadError {
                        Text("刷新失败：\(AdminModel.message(error))")
                    } else {
                        Text(isSorting ? "拖动右边的把手调整顺序，服务器列表会按这个顺序显示。" : "左滑删除；点“排序”调整顺序。")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, $editMode)
        .overlay { placeholder }
        .navigationTitle("服务器")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if admin.clients.count > 1 {
                    Button(isSorting ? "完成" : "排序") {
                        withMotion(Motion.standard) {
                            editMode = isSorting ? .inactive : .active
                        }
                    }
                }
                Button {
                    adding = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加服务器")
                .disabled(isSorting)
            }
        }
        .refreshable { await admin.load() }
        .task { await admin.loadIfNeeded() }
        .sheet(isPresented: $adding) {
            NavigationStack {
                AddServerView(admin: admin)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let pending = admin.pendingClientRemoval {
                UndoBar(text: "已删除“\(pending.displayName)”") {
                    withMotion(Motion.standard) { admin.undoClientRemoval() }
                }
            }
        }
        .motion(Motion.standard, value: admin.pendingClientRemoval?.uuid)
        .adminToast(admin)
    }

    @ViewBuilder
    private var placeholder: some View {
        if admin.clients.isEmpty {
            if !admin.hasLoaded {
                ProgressView()
            } else if let error = admin.loadError {
                AdminLoadFailed(error: error) { Task { await admin.load() } }
            } else {
                ContentUnavailableView {
                    Label("还没有服务器", systemImage: "server.rack")
                } description: {
                    Text("点右上角的 + 添加一台，再到服务器上运行安装命令。")
                }
            }
        }
    }
}

/// 管理列表里的一行：旗帜、名字、分组和 IP，隐藏的服务器带一个“已隐藏”胶囊。
struct ManagedClientRow: View {
    var client: ManagedClient

    var body: some View {
        HStack(spacing: 12) {
            RegionBadge(region: client.region)
            VStack(alignment: .leading, spacing: 2) {
                Text(client.displayName)
                    .font(Typo.body)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Text(subtitle)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if client.hidden == true {
                TagCapsule(text: "已隐藏")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        guard client.hasReported else { return "等待安装 agent" }
        let parts = [client.group, client.ipv4 ?? client.ipv6]
            .compactMap { $0?.trimmed }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? (client.os ?? "") : parts.joined(separator: " · ")
    }
}

/// 地区旗帜；没设地区时显示一个服务器图标，保证名字对齐。
struct RegionBadge: View {
    var region: String?

    var body: some View {
        Group {
            if let region, !region.trimmed.isEmpty {
                Text(region)
                    .font(.system(size: 22))
            } else {
                Image(systemName: "server.rack")
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.secondary)
            }
        }
        .frame(width: 28)
        .accessibilityHidden(true)
    }
}

/// 灰色小胶囊，例如“已隐藏”。
struct TagCapsule: View {
    var text: String

    var body: some View {
        Text(text)
            .font(Typo.captionStrong)
            .foregroundStyle(Palette.secondary)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Palette.surfaceMuted, in: Capsule())
    }
}

/// 管理数据加载失败：说明原因，给一个重试按钮。
struct AdminLoadFailed: View {
    var error: KomariError
    var retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(error.isAuthProblem ? "没有管理权限" : "加载失败", systemImage: "exclamationmark.triangle")
        } description: {
            Text(error.isAuthProblem
                 ? "\(AdminModel.message(error))。管理后台需要用 API Key 或管理员账号登录。"
                 : AdminModel.message(error))
        } actions: {
            Button("重试", action: retry)
                .glassButton()
        }
    }
}

extension View {
    /// 管理操作失败时的顶部提示。
    @MainActor
    func adminToast(_ admin: AdminModel) -> some View {
        overlay(alignment: .top) {
            if let message = admin.toast {
                ErrorToast(message: message) { admin.toast = nil }
            }
        }
        .motion(Motion.spring, value: admin.toast)
    }
}

// MARK: - 添加服务器

/// 填名字 → 添加 → 显示这台服务器专用的安装命令。
struct AddServerView: View {
    let admin: AdminModel

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isWorking = false
    @State private var added: Added?
    @State private var copied = false
    @State private var copying = false
    @State private var toast: String?
    @FocusState private var nameFocused: Bool

    /// 只记 uuid 和名字。agent 令牌不放进界面状态：显示的命令里令牌是占位符，拷贝时才现取。
    private struct Added: Equatable {
        var uuid: String
        var name: String
    }

    var body: some View {
        Form {
            if let added {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(Palette.success)
                        Text("已添加“\(added.name)”")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(Palette.text)
                            .multilineTextAlignment(.center)
                        Text("在服务器上用 root 运行下面的命令，装好后它会出现在服务器列表里。")
                            .font(Typo.secondaryBody)
                            .foregroundStyle(Palette.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }

                Section {
                    Text(admin.installCommand(token: "<令牌>"))
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Palette.text)
                        .padding(.vertical, 4)
                    CopyRow(title: copying ? "正在取令牌…" : "拷贝命令", copied: copied) { copy(added.uuid) }
                        .disabled(copying)
                } header: {
                    Text("安装命令")
                } footer: {
                    Text("适用于 Linux。拷贝的命令里带有这台服务器的令牌，不要发给别人；剪贴板 5 分钟后自动清空，也不会同步到别的设备。")
                }

                Section {
                    NavigationLink("设置地区、分组和账单") {
                        ServerEditorView(admin: admin, uuid: added.uuid)
                    }
                }
            } else {
                Section {
                    LabeledContent("名称") {
                        TextField("必填", text: $name)
                            .multilineTextAlignment(.trailing)
                            .focused($nameFocused)
                            .submitLabel(.done)
                            .onSubmit(add)
                    }
                } footer: {
                    Text("添加后会生成这台服务器专用的安装命令。")
                }

                Section {
                    Button("添加", action: add)
                        .buttonStyle(PrimaryButtonStyle(isWorking: isWorking))
                        .disabled(name.trimmed.isEmpty || isWorking)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("添加服务器")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if added == nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            } else {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .overlay(alignment: .top) {
            if let toast {
                ErrorToast(message: toast) { self.toast = nil }
            }
        }
        .motion(Motion.spring, value: toast)
        .motion(Motion.standard, value: added)
        .task {
            await admin.prepareInstallCommand()
            if admin.isDemo, LaunchOptions.current.screen == .adminAdd {
                // 演示截图：模拟添加一台，停在安装命令那一步
                name = "大阪 2 号"
                add()
                try? await Task.sleep(for: .seconds(1.5))
                LaunchOptions.signalReady()
            } else if !admin.isDemo {
                nameFocused = true
            }
        }
    }

    private func add() {
        let trimmed = name.trimmed
        guard !trimmed.isEmpty, !isWorking else { return }
        nameFocused = false
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let new = try await admin.addClient(name: trimmed)
                added = Added(uuid: new.uuid, name: trimmed)
            } catch is CancellationError {
                return
            } catch {
                toast = AdminModel.message(error)
            }
        }
    }

    private func copy(_ uuid: String) {
        guard !copying else { return }
        copying = true
        Task {
            defer { copying = false }
            do {
                SensitivePasteboard.copy(try await admin.installCommand(for: uuid))
                copied = true
                try? await Task.sleep(for: .seconds(2))
                copied = false
            } catch is CancellationError {
                return
            } catch {
                toast = "没能取到安装命令：\(AdminModel.message(error))"
            }
        }
    }
}

/// 拷贝带令牌的内容：只放本机剪贴板（不走“通用剪贴板”同步到别的设备），5 分钟后自动清空。
enum SensitivePasteboard {
    static func copy(_ text: String) {
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: text]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(5 * 60)]
        )
    }
}

/// “拷贝”这一行：整行可点，拷贝后短暂显示“已拷贝”。
struct CopyRow: View {
    var title: String
    var copied: Bool
    var isWorking = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Label(copied ? "已拷贝" : title, systemImage: copied ? "checkmark" : "doc.on.doc")
                    .foregroundStyle(copied ? Palette.success : Palette.accent)
                Spacer()
                if isWorking { ProgressView() }
            }
            .contentShape(Rectangle())
        }
        .disabled(isWorking)
        .motion(Motion.quick, value: copied)
        .sensoryFeedback(.success, trigger: copied) { _, new in new }
    }
}
