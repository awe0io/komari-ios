import SwiftUI
import KomariKit

// 后台里面板级别的几页：通知、登录设备、执行命令、日志。

extension View {
    /// 面板管理操作失败时的顶部提示。
    @MainActor
    func panelToast(_ panel: PanelModel) -> some View {
        overlay(alignment: .top) {
            if let message = panel.toast {
                ErrorToast(message: message) { panel.toast = nil }
            }
        }
        .motion(Motion.spring, value: panel.toast)
    }
}

// MARK: - 通知

struct NotificationSettingsView: View {
    let panel: PanelModel

    @State private var composing = false
    @State private var draftTitle = ""
    @State private var draftMessage = ""

    private static let leadDays = [1, 3, 5, 7, 14, 30]
    private static let percentages = [50, 60, 70, 80, 90, 95, 100]

    var body: some View {
        Group {
            if let settings = panel.notification {
                form(settings)
            } else if let error = panel.notificationError {
                AdminLoadFailed(error: error) { Task { await panel.loadNotification() } }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("通知")
        .navigationBarTitleDisplayMode(.inline)
        .task { await panel.loadNotification() }
        .panelToast(panel)
        .onAppear { if panel.isDemo { LaunchOptions.signalReady() } }
    }

    private func form(_ settings: NotificationSettings) -> some View {
        List {
            Section {
                Toggle("发送通知", isOn: binding(\.enabled))
                    .tint(Palette.success)
                Picker("通知方式", selection: binding(\.method)) {
                    ForEach(channelOptions(current: settings.method)) { channel in
                        Text(channel.name).tag(channel.id)
                    }
                }
                .disabled(!settings.enabled)
                if let channel = panel.channels.first(where: { $0.id == settings.method }), channel.hasSettings {
                    NavigationLink(value: AdminRoute.channel(channel.id)) {
                        Text("\(channel.name) 设置")
                    }
                    .disabled(!settings.enabled)
                }
            } footer: {
                Text("通知发到哪里。渠道的地址、密钥在下面一行里填。")
            }

            Section {
                Toggle("登录提醒", isOn: binding(\.loginNotification))
                    .tint(Palette.success)
                Toggle("到期提醒", isOn: binding(\.expireEnabled))
                    .tint(Palette.success)
                if settings.expireEnabled {
                    Picker("提前", selection: binding(\.expireLeadDays)) {
                        ForEach(options(Self.leadDays, current: settings.expireLeadDays), id: \.self) { days in
                            Text("\(days) 天").tag(days)
                        }
                    }
                }
                Picker("流量提醒", selection: binding(\.trafficLimitPercentage)) {
                    ForEach(options(Self.percentages, current: settings.trafficLimitPercentage), id: \.self) { value in
                        Text("用到 \(value)%").tag(value)
                    }
                }
            } header: {
                Text("提醒")
            } footer: {
                Text("有人登录后台时提醒；服务器快到期、流量快用完时提醒。到期日和流量限额在每台服务器的设置里。")
            }
            .disabled(!settings.enabled)

            Section {
                Button {
                    Task { await panel.sendTestNotification() }
                } label: {
                    HStack {
                        Label("发送测试通知", systemImage: "paperplane")
                        Spacer()
                        if panel.isSendingTest {
                            ProgressView()
                        } else if panel.testSentAt != nil {
                            Image(systemName: "checkmark")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Palette.success)
                        }
                    }
                }
                .disabled(panel.isSendingTest || !settings.enabled)
                .sensoryFeedback(.success, trigger: panel.testSentAt) { _, new in new != nil }
                .motion(Motion.quick, value: panel.testSentAt)

                Button {
                    composing = true
                } label: {
                    Label("发一条通知", systemImage: "square.and.pencil")
                }
                .disabled(panel.isSendingTest || !settings.enabled)
            } footer: {
                Text(panel.testSentAt != nil ? "已发送，看看有没有收到。" : "发一条测试通知，或者自己写一条（比如维护提醒）。")
            }
        }
        .listStyle(.insetGrouped)
        .pickerStyle(.menu)
        .motion(Motion.standard, value: settings.expireEnabled)
        .alert("发一条通知", isPresented: $composing) {
            TextField("标题", text: $draftTitle)
            TextField("内容", text: $draftMessage, axis: .vertical)
            Button("发送") {
                let title = draftTitle, message = draftMessage
                Task {
                    if await panel.sendNotification(title: title, message: message) {
                        draftTitle = ""
                        draftMessage = ""
                    }
                }
            }
            .disabled(draftTitle.trimmingCharacters(in: .whitespaces).isEmpty
                      && draftMessage.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("取消", role: .cancel) {}
        } message: {
            Text("用\(panel.channelName ?? "当前的通知方式")发出去。")
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<NotificationSettings, T>) -> Binding<T> {
        Binding(
            get: { (panel.notification ?? NotificationSettings())[keyPath: keyPath] },
            set: { value in
                guard var settings = panel.notification else { return }
                settings[keyPath: keyPath] = value
                panel.saveNotification(settings)
            }
        )
    }

    /// 面板上现在用的渠道不在列表里时（比如插件停用了），也要能显示出来。
    private func channelOptions(current: String) -> [NotificationChannel] {
        var list = panel.channels
        if !current.isEmpty, !list.contains(where: { $0.id == current }) {
            list.insert(NotificationChannel(id: current, name: current), at: 0)
        }
        if current.isEmpty {
            list.insert(NotificationChannel(id: "", name: "未选择"), at: 0)
        }
        return list
    }

    private func options(_ values: [Int], current: Int) -> [Int] {
        values.contains(current) ? values : (values + [current]).sorted()
    }
}

// MARK: - 登录设备

struct LoginSessionsView: View {
    let panel: PanelModel
    @State private var confirmingAll = false

    var body: some View {
        Group {
            if panel.sessions != nil {
                list
            } else if let error = panel.sessionsError {
                AdminLoadFailed(error: error) { Task { await panel.loadSessions() } }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("登录设备")
        .navigationBarTitleDisplayMode(.inline)
        .task { await panel.loadSessions() }
        .panelToast(panel)
        .safeAreaInset(edge: .bottom) {
            if let pending = panel.pendingSessionRemoval {
                UndoBar(text: "“\(pending.device)”将下线") {
                    withMotion(Motion.standard) { panel.undoSessionRemoval() }
                }
            }
        }
        .motion(Motion.standard, value: panel.pendingSessionRemoval?.session)
        .onAppear { if panel.isDemo { LaunchOptions.signalReady() } }
    }

    private var list: some View {
        List {
            Section {
                ForEach(panel.sortedSessions) { session in
                    SessionRow(session: session, isCurrent: panel.isCurrent(session))
                        .swipeActions {
                            if !panel.isCurrent(session) {
                                Button("下线", role: .destructive) {
                                    withMotion(Motion.standard) { panel.removeSession(session) }
                                }
                            }
                        }
                }
            } footer: {
                Text("左滑让设备下线，它下次要重新登录。")
            }

            if panel.sortedSessions.contains(where: { !panel.isCurrent($0) }) {
                Section {
                    Button("让其他设备全部下线", role: .destructive) { confirmingAll = true }
                } footer: {
                    Text("这台手机保持登录，其他设备都要重新登录。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if panel.sortedSessions.isEmpty {
                ContentUnavailableView {
                    Label("没有登录设备", systemImage: "iphone.slash")
                } description: {
                    Text("用账号密码或扫码登录过的设备会显示在这里。")
                }
            }
        }
        .refreshable { await panel.loadSessions() }
        .confirmationDialog("让其他设备全部下线？", isPresented: $confirmingAll, titleVisibility: .visible) {
            Button("全部下线", role: .destructive) {
                Task { await panel.removeOtherSessions() }
            }
        }
    }
}

private struct SessionRow: View {
    var session: LoginSession
    var isCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(Palette.secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.device)
                    .font(Typo.body)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Text(subtitle)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if isCurrent {
                TagCapsule(text: "这台设备")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        var parts: [String] = []
        if !session.lastIP.isEmpty { parts.append(session.lastIP) }
        if isCurrent {
            parts.append("正在使用")
        } else if let seen = session.lastSeen {
            parts.append(seen.formatted(.relative(presentation: .named)))
        }
        if !session.methodTitle.isEmpty { parts.append(session.methodTitle) }
        return parts.joined(separator: " · ")
    }

    private var symbol: String {
        let device = session.device
        if device.hasPrefix("iPhone") || device == "iOS App" { return "iphone" }
        if device.hasPrefix("iPad") { return "ipad" }
        if device.hasPrefix("Mac") { return "laptopcomputer" }
        if device.hasPrefix("Windows") || device.hasPrefix("Linux") { return "desktopcomputer" }
        if device.hasPrefix("Android") { return "smartphone" }
        if device == "curl" { return "terminal" }
        return "globe"
    }
}

// MARK: - 执行命令

struct ExecView: View {
    let admin: AdminModel
    /// 从首页某台服务器进来时只选中它。
    var preselected: Set<String>? = nil
    private var panel: PanelModel { admin.panel }

    @State private var command = LaunchOptions.current.screen == .adminExec ? "uptime" : ""
    @State private var selected: Set<String> = []
    @State private var didPreselect = false
    @State private var confirming = false
    @State private var askingCode = false
    @State private var code = ""
    @State private var isStarting = false
    @FocusState private var editorFocused: Bool

    private var trimmed: String { command.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isRunning: Bool { panel.run?.isPolling == true }

    var body: some View {
        List {
            Section {
                TextField("例如 uptime", text: $command, axis: .vertical)
                    .font(.system(size: 15, design: .monospaced))
                    .lineLimit(1...6)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($editorFocused)
            } header: {
                Text("命令")
            } footer: {
                if !panel.recentCommands.isEmpty {
                    recentCommands
                }
            }

            Section {
                ForEach(admin.clients) { client in
                    serverRow(client)
                }
                if admin.clients.isEmpty {
                    if !admin.hasLoaded {
                        HStack {
                            Text("正在加载服务器…")
                                .foregroundStyle(Palette.secondary)
                            Spacer()
                            ProgressView()
                        }
                    } else if let error = admin.loadError {
                        Button {
                            Task { await admin.load() }
                        } label: {
                            Label("没加载出服务器：\(AdminModel.message(error))。点一下重试", systemImage: "arrow.clockwise")
                        }
                    } else {
                        Text("还没有服务器")
                            .foregroundStyle(Palette.secondary)
                    }
                }
            } header: {
                Text("服务器（已选 \(selected.count) 台）")
            } footer: {
                Text("以 agent 的身份执行（一般是 root），离线的服务器收不到。")
            }

            Section {
                Button("执行") {
                    editorFocused = false
                    confirming = true
                }
                .buttonStyle(PrimaryButtonStyle(isWorking: isStarting))
                .disabled(trimmed.isEmpty || selected.isEmpty || isStarting || isRunning)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            if let run = panel.run {
                Section {
                    ForEach(run.clients, id: \.self) { uuid in
                        ExecResultRow(
                            name: admin.client(uuid)?.displayName ?? String(uuid.prefix(8)),
                            region: admin.client(uuid)?.region,
                            result: run.results[uuid],
                            isPolling: run.isPolling
                        )
                    }
                } header: {
                    Text("结果")
                } footer: {
                    Text(run.command)
                        .font(.system(size: 13, design: .monospaced))
                        .lineLimit(2)
                }
            }
        }
        .listStyle(.insetGrouped)
        // 结果逐台回来时，行高的变化和状态文字都平滑过渡；全部跑完震一下
        .motion(Motion.standard, value: panel.run)
        .sensoryFeedback(trigger: panel.run?.isFinished) { old, new in
            old == false && new == true ? .success : nil
        }
        .navigationTitle("执行命令")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .confirmationDialog("在 \(selected.count) 台服务器上执行？", isPresented: $confirming, titleVisibility: .visible) {
            Button("执行", role: .destructive) { start(code: nil) }
        } message: {
            Text(trimmed)
        }
        .alert("输入两步验证码", isPresented: $askingCode) {
            TextField("6 位验证码", text: $code)
                .keyboardType(.numberPad)
            Button("执行") { start(code: code) }
            Button("取消", role: .cancel) { code = "" }
        } message: {
            Text("这个账号开了两步验证，执行命令前要输入验证码。")
        }
        .panelToast(panel)
        .task {
            await admin.loadIfNeeded()
            preselect()
            await panel.loadHistory()
        }
        .onAppear {
            preselect()
            if panel.isDemo { LaunchOptions.signalReady() }
        }
    }

    /// 点一下把最近执行过的命令填回去。
    private var recentCommands: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(panel.recentCommands.prefix(8), id: \.self) { item in
                    Button {
                        command = item
                    } label: {
                        Text(item)
                            .font(.system(size: 13, design: .monospaced))
                            .lineLimit(1)
                            .foregroundStyle(item == trimmed ? Palette.accent : Palette.text)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(item == trimmed ? Palette.accentSoft : Palette.surface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("填入 \(item)")
                }
            }
            .padding(.top, 4)
        }
        .scrollClipDisabled()
    }

    private func serverRow(_ client: ManagedClient) -> some View {
        let online = isOnline(client.uuid)
        let isSelected = selected.contains(client.uuid)
        return Button {
            if isSelected { selected.remove(client.uuid) } else { selected.insert(client.uuid) }
        } label: {
            HStack(spacing: 12) {
                RegionBadge(region: client.region)
                Text(client.displayName)
                    .foregroundStyle(online ? Palette.text : Palette.secondary)
                    .lineLimit(1)
                if !online {
                    TagCapsule(text: "离线")
                }
                Spacer(minLength: 8)
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .opacity(isSelected ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func isOnline(_ uuid: String) -> Bool {
        admin.dashboard.status(uuid)?.isOnline ?? false
    }

    /// 第一次进来默认选中在线的服务器。
    private func preselect() {
        guard !didPreselect, !admin.clients.isEmpty else { return }
        didPreselect = true
        selected = preselected ?? Set(admin.clients.map(\.uuid).filter(isOnline))
    }

    private func start(code: String?) {
        let clients = admin.clients.map(\.uuid).filter(selected.contains)
        let command = trimmed
        isStarting = true
        Task {
            let outcome = await panel.exec(command: command, clients: clients, twoFactorCode: code)
            isStarting = false
            self.code = ""
            if case .needsCode = outcome { askingCode = true }
        }
    }
}

private struct ExecResultRow: View {
    var name: String
    var region: String?
    var result: ExecResult?
    var isPolling: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                RegionBadge(region: region)
                Text(name)
                    .font(Typo.body)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                status
            }
            if let output = result?.result?.trimmingCharacters(in: .newlines), !output.isEmpty {
                Text(output)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Palette.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Palette.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var status: some View {
        if let result, result.isFinished {
            let code = result.exitCode ?? 0
            Text(code == 0 ? "完成" : "退出码 \(code)")
                .font(Typo.captionStrong)
                .foregroundStyle(code == 0 ? Palette.successText : Palette.dangerText)
        } else if isPolling {
            ProgressView()
        } else {
            Text("没有返回")
                .font(Typo.caption)
                .foregroundStyle(Palette.secondary)
        }
    }
}

// MARK: - 日志

struct PanelLogsView: View {
    let panel: PanelModel

    @State private var query = ""
    @State private var expanded: Set<Int> = []

    var body: some View {
        List {
            Section {
                ForEach(panel.logs) { log in
                    LogRow(log: log, isExpanded: expanded.contains(log.id))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withMotion(Motion.standard) {
                                if expanded.contains(log.id) { expanded.remove(log.id) } else { expanded.insert(log.id) }
                            }
                        }
                        .task { await panel.loadMoreLogsIfNeeded(after: log) }
                }
                if panel.isLoadingLogs, !panel.logs.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
            } footer: {
                if let error = panel.logsError {
                    Text("刷新失败：\(AdminModel.message(error))")
                } else if panel.logTotal > 0 {
                    Text("共 \(panel.logTotal) 条，点一下展开全文。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay { placeholder }
        .navigationTitle("日志")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜索内容或 IP")
        .refreshable { await panel.reloadLogs(query: query) }
        .task(id: query) {
            // 打字时停一下再搜
            if !query.isEmpty { try? await Task.sleep(for: .seconds(0.4)) }
            guard !Task.isCancelled else { return }
            await panel.reloadLogs(query: query)
        }
        .onAppear { if panel.isDemo { LaunchOptions.signalReady() } }
    }

    @ViewBuilder
    private var placeholder: some View {
        if panel.logs.isEmpty {
            if !panel.hasLoadedLogs {
                ProgressView()
            } else if let error = panel.logsError {
                AdminLoadFailed(error: error) { Task { await panel.reloadLogs(query: query) } }
            } else if !query.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ContentUnavailableView("还没有日志", systemImage: "doc.text", description: Text("登录、改设置、发通知都会记在这里。"))
            }
        }
    }
}

private struct LogRow: View {
    var log: PanelLog
    var isExpanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(log.message.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(Typo.secondaryBody)
                .foregroundStyle(Palette.text)
                .lineLimit(isExpanded ? nil : 2)
                .textSelection(.enabled)
            HStack(spacing: 6) {
                if let level {
                    Text(level.title)
                        .font(Typo.captionStrong)
                        .foregroundStyle(level.color)
                }
                Text(detail)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var level: (title: String, color: Color)? {
        switch log.msgType {
        case "warn": return ("提醒", Palette.warningText)
        case "error": return ("错误", Palette.dangerText)
        default: return nil
        }
    }

    private var detail: String {
        var parts: [String] = []
        if let time = log.time { parts.append(time.formatted(.relative(presentation: .named))) }
        if let ip = log.ip, !ip.isEmpty { parts.append(ip) }
        return parts.joined(separator: " · ")
    }
}
