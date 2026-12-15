import SwiftUI
import KomariKit

// 后台里管理面板本身的几页：站点、插件、数据，以及每台服务器的流量周期。

extension View {
    /// 系统管理操作失败时的顶部提示。
    @MainActor
    func systemToast(_ system: SystemModel) -> some View {
        overlay(alignment: .top) {
            if let message = system.toast {
                ErrorToast(message: message) { system.toast = nil }
            }
        }
        .motion(Motion.spring, value: system.toast)
    }
}

// MARK: - 站点

struct SiteSettingsView: View {
    let system: SystemModel

    @State private var name = ""
    @State private var summary = ""
    @FocusState private var focus: Field?

    private enum Field { case name, summary }

    var body: some View {
        Group {
            if let site = system.site {
                form(site)
            } else if let error = system.siteError {
                AdminLoadFailed(error: error) { Task { await system.loadSite() } }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("站点")
        .navigationBarTitleDisplayMode(.inline)
        .task { await system.loadSite() }
        .onChange(of: system.site?.sitename, initial: true) {
            if focus != .name { name = system.site?.sitename ?? "" }
        }
        .onChange(of: system.site?.description, initial: true) {
            if focus != .summary { summary = system.site?.description ?? "" }
        }
        .onChange(of: focus) { old, _ in commit(old) }
        .onDisappear { commit(.name); commit(.summary) }
        .systemToast(system)
        .onAppear { if system.isDemo { LaunchOptions.signalReady() } }
    }

    private func form(_ site: SiteSettings) -> some View {
        List {
            Section {
                TextField("站点名称", text: $name)
                    .focused($focus, equals: .name)
                    .submitLabel(.done)
                    .onSubmit { commit(.name) }
                TextField("一句话介绍", text: $summary, axis: .vertical)
                    .focused($focus, equals: .summary)
                    .lineLimit(1...4)
            } header: {
                Text("名称和介绍")
            } footer: {
                Text("显示在面板首页和浏览器标题上。")
            }

            // 主题列表空着（没拉下来）时也留着“主题市场”入口
            Section {
                ForEach(system.themes) { theme in
                    Button {
                        withMotion(Motion.quick) { system.setTheme(theme.short) }
                    } label: {
                        ThemeRow(theme: theme, isCurrent: theme.short == site.theme)
                    }
                    .buttonStyle(.plain)
                }
                NavigationLink(value: AdminRoute.themeMarket) {
                    Label("主题市场", systemImage: "bag")
                }
            } header: {
                Text("主题")
            } footer: {
                Text(system.themes.isEmpty
                     ? "没取到已安装的主题，下拉刷新再试。主题市场里可以装新的。"
                     : "访客看到的面板外观。主题自己的设置在“网页后台”里。")
            }

            Section {
                Toggle("私有站点", isOn: binding(\.privateSite))
                    .tint(Palette.success)
                Toggle("向访客显示 IP", isOn: binding(\.sendIpToGuest))
                    .tint(Palette.success)
            } header: {
                Text("访客")
            } footer: {
                Text(site.privateSite ? "访客要登录才能看到服务器。" : "不登录也能看到服务器的状态。")
            }

            Section {
                Toggle("查询 IP 归属地", isOn: binding(\.geoIpEnabled))
                    .tint(Palette.success)
                if site.geoIpEnabled {
                    Picker("数据来源", selection: binding(\.geoIpProvider)) {
                        ForEach(providerOptions(current: site.geoIpProvider)) { option in
                            Text(option.name).tag(option.id)
                        }
                    }
                }
            } header: {
                Text("归属地")
            } footer: {
                Text("用来给服务器自动标上国家和地区。")
            }
        }
        .listStyle(.insetGrouped)
        .pickerStyle(.menu)
        .motion(Motion.standard, value: site.geoIpEnabled)
        .sensoryFeedback(.selection, trigger: site.theme)
        .scrollDismissesKeyboard(.interactively)
    }

    private func commit(_ field: Field?) {
        guard var settings = system.site, let field else { return }
        switch field {
        case .name:
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                name = settings.sitename
                return
            }
            settings.sitename = trimmed
        case .summary:
            settings.description = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        system.saveSite(settings)
    }

    private func binding<T>(_ keyPath: WritableKeyPath<SiteSettings, T>) -> Binding<T> {
        Binding(
            get: { (system.site ?? SiteSettings())[keyPath: keyPath] },
            set: { value in
                guard var settings = system.site else { return }
                settings[keyPath: keyPath] = value
                system.saveSite(settings)
            }
        )
    }

    private func providerOptions(current: String) -> [GeoIpProvider] {
        var list = SiteSettings.geoIpProviders
        if !list.contains(where: { $0.id == current }) {
            list.insert(GeoIpProvider(id: current, name: current.isEmpty ? "未选择" : current), at: 0)
        }
        return list
    }
}

private struct ThemeRow: View {
    var theme: PanelTheme
    var isCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(theme.displayName)
                    .foregroundStyle(Palette.text)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                }
            }
            Spacer(minLength: 8)
            if isCurrent {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .transition(.pop)
            }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var subtitle: String {
        [theme.author?.text, theme.version.map { "v\($0)" }]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

// MARK: - 插件

struct PluginsView: View {
    let system: SystemModel

    @State private var deleting: PanelPlugin?
    @State private var showingLogs: PanelPlugin?

    var body: some View {
        Group {
            if system.hasLoadedPlugins {
                list
            } else if let error = system.pluginsError {
                AdminLoadFailed(error: error) { Task { await system.loadPlugins() } }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("插件")
        .navigationBarTitleDisplayMode(.inline)
        .task { await system.loadPlugins() }
        .systemToast(system)
        .sheet(item: $showingLogs) { plugin in
            PluginLogsSheet(system: system, plugin: plugin)
        }
        .confirmationDialog("删除插件", isPresented: deletingBinding, titleVisibility: .visible, presenting: deleting) { plugin in
            Button("删除“\(plugin.displayName)”", role: .destructive) {
                withMotion(Motion.standard) { system.deletePlugin(plugin) }
            }
        } message: { _ in
            Text("插件和它保存的数据都会从面板上删掉。")
        }
        .onAppear { if system.isDemo { LaunchOptions.signalReady() } }
    }

    private var list: some View {
        List {
            if system.plugins.isEmpty {
                ContentUnavailableView("还没有安装插件", systemImage: "puzzlepiece.extension",
                                       description: Text("在下面的插件市场里安装。"))
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(system.plugins) { plugin in
                        NavigationLink(value: AdminRoute.plugin(plugin.short)) {
                            PluginRow(plugin: plugin)
                        }
                        .swipeActions(edge: .leading) {
                            Button(plugin.enabled ? "停用" : "启用") {
                                withMotion(Motion.quick) { system.setPlugin(plugin, enabled: !plugin.enabled) }
                            }
                            .tint(plugin.enabled ? Color(uiColor: .systemGray) : Palette.success)
                        }
                        .swipeActions {
                            Button("删除", role: .destructive) { deleting = plugin }
                            Button("日志") { showingLogs = plugin }
                                .tint(Color(uiColor: .systemGray))
                        }
                        .contextMenu {
                            Button(plugin.enabled ? "停用" : "启用",
                                   systemImage: plugin.enabled ? "pause.circle" : "play.circle") {
                                withMotion(Motion.quick) { system.setPlugin(plugin, enabled: !plugin.enabled) }
                            }
                            Button("查看日志", systemImage: "doc.text") { showingLogs = plugin }
                            Button("删除", systemImage: "trash", role: .destructive) { deleting = plugin }
                        }
                    }
                } footer: {
                    Text("插件运行在面板上，能加页面、通知渠道等功能。点进去改设置、打开它的页面；右滑启用或停用。")
                }
            }

            Section {
                NavigationLink(value: AdminRoute.pluginMarket) {
                    Label("插件市场", systemImage: "bag")
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await system.loadPlugins() }
    }

    private var deletingBinding: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }
}

/// 启用插件时权限变了，要用户确认。挂在管理页的导航栈外面：插件列表和插件详情页都会触发，
/// 放在列表页上的话，从详情页打开时弹框被压在后面。
private struct PluginApprovalAlert: ViewModifier {
    let system: SystemModel?

    func body(content: Content) -> some View {
        content.alert("插件申请的权限变了", isPresented: binding, presenting: system?.pluginNeedingApproval) { plugin in
            Button("允许并启用") {
                system?.setPlugin(plugin, enabled: true, approved: true)
            }
            Button("取消", role: .cancel) {}
        } message: { plugin in
            Text("“\(plugin.displayName)”更新后要的权限和上次不一样。不确定的话，先在网页后台看看它要了哪些权限。")
        }
    }

    private var binding: Binding<Bool> {
        Binding(get: { system?.pluginNeedingApproval != nil }, set: { if !$0 { system?.pluginNeedingApproval = nil } })
    }
}

extension View {
    func pluginApproval(_ system: SystemModel?) -> some View {
        modifier(PluginApprovalAlert(system: system))
    }
}

private struct PluginRow: View {
    var plugin: PanelPlugin

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle()
                    .fill(plugin.hasProblem ? Palette.danger : plugin.enabled ? Palette.success : Palette.surfaceMuted)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(plugin.displayName)
                    .foregroundStyle(Palette.text)
            }
            if let status {
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(plugin.hasProblem ? Palette.dangerText : Palette.secondary)
                    .lineLimit(2)
                    .padding(.leading, 14)
            }
        }
    }

    private var status: String? {
        if let error = plugin.lastError, !error.isEmpty { return error }
        if plugin.enabled && !plugin.running { return "已启用，但没有在运行" }
        if !plugin.enabled { return "已停用" }
        let parts = [plugin.description?.text, plugin.version.map { "v\($0)" }]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

struct PluginLogsSheet: View {
    let system: SystemModel
    let plugin: PanelPlugin

    @Environment(\.dismiss) private var dismiss
    @State private var logs: String?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if let logs {
                    if logs.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ContentUnavailableView("还没有日志", systemImage: "doc.text")
                    } else {
                        ScrollView {
                            Text(logs)
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(Palette.text)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(16)
                        }
                        .defaultScrollAnchor(.bottom)
                    }
                } else if let error {
                    ContentUnavailableView("没能取到日志", systemImage: "exclamationmark.triangle", description: Text(error))
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(plugin.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task { await load() }
            .refreshable { await load() }
        }
        .presentationDetents([.medium, .large])
    }

    private func load() async {
        do {
            logs = try await system.pluginLogs(plugin)
            error = nil
        } catch is CancellationError {
            return
        } catch {
            self.error = AdminModel.message(error)
        }
    }
}

// MARK: - 数据

struct DataManagementView: View {
    let system: SystemModel

    @State private var clearing: SystemModel.RecordScope?
    @State private var backup: SharedFile?
    /// 备份里有所有 agent token：下载中离开页面就取消，下好了也立刻删掉
    @State private var backingUp: Task<Void, Never>?
    @State private var isVisible = false

    var body: some View {
        List {
            Section {
                if let database = system.database {
                    if let main = database.main?.size {
                        LabeledContent("面板数据", value: KomariFormat.bytes(Double(main)))
                    }
                    if let monitoring = database.monitoring?.size {
                        LabeledContent("监控记录", value: KomariFormat.bytes(Double(monitoring)))
                    }
                    if let total = database.total {
                        LabeledContent("合计") {
                            Text(KomariFormat.bytes(Double(total)))
                                .fontWeight(.semibold)
                                .foregroundStyle(Palette.text)
                        }
                    }
                } else if let error = system.databaseError {
                    Text(AdminModel.message(error))
                        .foregroundStyle(Palette.secondary)
                } else {
                    HStack {
                        Text("正在计算…")
                            .foregroundStyle(Palette.secondary)
                        Spacer()
                        ProgressView()
                    }
                }
            } header: {
                Text("占用空间")
            }

            Section {
                Button {
                    backingUp = Task {
                        guard let url = await system.downloadBackup() else { return }
                        guard !Task.isCancelled, isVisible else {
                            Downloads.discard(url)
                            return
                        }
                        backup = SharedFile(url: url)
                    }
                } label: {
                    HStack {
                        Label("下载备份", systemImage: "arrow.down.doc")
                        Spacer()
                        if system.isBackingUp { ProgressView() }
                    }
                }
                .disabled(system.isBackingUp)
            } header: {
                Text("备份")
            } footer: {
                Text("把面板的数据和设置打成一个压缩包，可以存到“文件”或发给别的设备。恢复在网页后台。")
            }

            Section {
                Button {
                    Task { await system.vacuum() }
                } label: {
                    HStack {
                        Label("压缩数据库", systemImage: "arrow.down.right.and.arrow.up.left")
                        Spacer()
                        if system.isVacuuming { ProgressView() }
                    }
                }
                .disabled(system.isVacuuming || system.isClearing)
            } footer: {
                Text(system.lastMaintenance ?? "整理数据库文件，把删掉的记录占着的空间还给磁盘。")
                    .contentTransition(.opacity)
            }

            Section {
                Button("清空负载记录", role: .destructive) { clearing = .load }
                Button("清空负载和延迟记录", role: .destructive) { clearing = .all }
            } header: {
                Text("历史记录")
            } footer: {
                Text("删掉图表里的历史数据，服务器和设置都不受影响。不能撤销。")
            }
            .disabled(system.isVacuuming || system.isClearing)
        }
        .listStyle(.insetGrouped)
        .navigationTitle("数据")
        .navigationBarTitleDisplayMode(.inline)
        .task { await system.loadDatabase() }
        .refreshable { await system.loadDatabase() }
        .motion(Motion.standard, value: system.lastMaintenance)
        .sensoryFeedback(.success, trigger: system.lastMaintenance) { _, new in new != nil }
        .confirmationDialog(clearingTitle, isPresented: clearingBinding, titleVisibility: .visible, presenting: clearing) { scope in
            Button("清空", role: .destructive) {
                Task { await system.clearRecords(scope) }
            }
        } message: { _ in
            Text("所有服务器的历史图表都会从头开始记录。")
        }
        .systemToast(system)
        .sheet(item: $backup) { file in
            ShareSheet(url: file.url)
                .presentationDetents([.medium, .large])
                // 备份里有所有 agent token：分享完就删，别留在手机上
                .onDisappear { Downloads.discard(file.url) }
        }
        .onAppear {
            isVisible = true
            if system.isDemo { LaunchOptions.signalReady() }
        }
        .onDisappear {
            isVisible = false
            backingUp?.cancel()
        }
    }

    private var clearingTitle: String {
        clearing == .all ? "清空负载和延迟记录？" : "清空负载记录？"
    }

    private var clearingBinding: Binding<Bool> {
        Binding(get: { clearing != nil }, set: { if !$0 { clearing = nil } })
    }
}

// MARK: - 流量周期

struct TrafficCycleView: View {
    let system: SystemModel
    let uuid: String

    @State private var draft: TrafficCycleUpdate?
    @State private var anchor = Date()
    /// 只是等停顿的计时，改了就取消；真正的提交放在 `saveQueue` 里，不会被取消
    @State private var debounce: Task<Void, Never>?
    @State private var saveQueue: Task<Void, Never>?
    /// 表单上次和面板对齐时的值（载入或提交时）；之后又改过，面板数据刷新也不覆盖
    @State private var baseline: TrafficCycleUpdate?
    @State private var confirmingReset = false
    @State private var saved = 0

    private static let anchorFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    var body: some View {
        Group {
            if let traffic = system.traffic[uuid], let draft {
                form(traffic, draft: draft)
            } else if let error = system.trafficErrors[uuid] {
                AdminLoadFailed(error: error) { Task { await system.loadTraffic(uuid) } }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("流量周期")
        .navigationBarTitleDisplayMode(.inline)
        .task { await system.loadTraffic(uuid) }
        .onChange(of: system.traffic[uuid], initial: true) {
            if draft == nil || draft == baseline { resetDraft() }
        }
        // 改了就保存：停顿片刻后提交，离开页面时补交
        .onChange(of: draft) {
            debounce?.cancel()
            guard hasChanges else { return }
            debounce = Task {
                try? await Task.sleep(for: .seconds(0.8))
                guard !Task.isCancelled else { return }
                submit()
            }
        }
        .onDisappear {
            debounce?.cancel()
            if hasChanges { submit() }
        }
        .sensoryFeedback(.success, trigger: saved)
        .confirmationDialog("从现在重新统计？", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("重新统计", role: .destructive) {
                Task { await system.resetTraffic(uuid) }
            }
        } message: {
            Text("本周期已经用掉的流量会清零，限额提醒也从零开始算。")
        }
        .systemToast(system)
        .onAppear { if system.isDemo { LaunchOptions.signalReady() } }
    }

    private func form(_ traffic: ClientTraffic, draft: TrafficCycleUpdate) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(KomariFormat.bytes(Double(traffic.used)))
                            .font(.system(size: 28, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(Palette.text)
                            .liveNumber(traffic.used)
                        if let limit = traffic.trafficLimit, limit > 0 {
                            Text("/ \(KomariFormat.bytes(Double(limit)))")
                                .font(.subheadline)
                                .foregroundStyle(Palette.secondary)
                        }
                        Spacer()
                        if let fraction = traffic.usedFraction {
                            Text(KomariFormat.percent(fraction: fraction))
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(Palette.usage(fraction, forText: true))
                        }
                    }
                    if let fraction = traffic.usedFraction {
                        UsageBar(fraction: fraction)
                            .frame(height: 6)
                    }
                }
                .padding(.vertical, 4)
                LabeledContent("上传", value: KomariFormat.bytes(Double(traffic.up)))
                LabeledContent("下载", value: KomariFormat.bytes(Double(traffic.down)))
                if let period = period(traffic) {
                    LabeledContent("本周期", value: period)
                }
            } header: {
                Text("本周期用量")
            }

            Section {
                Picker("统计方式", selection: draftBinding(\.mode)) {
                    ForEach(ClientTraffic.Mode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                switch draft.mode {
                case .monthly:
                    Picker("重置日", selection: draftBinding(\.resetDay)) {
                        ForEach(1...31, id: \.self) { day in
                            Text("每月 \(day) 日").tag(day)
                        }
                    }
                case .fixedDays:
                    Stepper(value: draftBinding(\.intervalDays), in: 1...366) {
                        LabeledContent("周期", value: "\(draft.intervalDays) 天")
                    }
                    DatePicker("起始日", selection: $anchor, displayedComponents: .date)
                        .onChange(of: anchor) {
                            self.draft?.anchorDate = Self.anchorFormat.string(from: anchor)
                        }
                case .agent, .manual:
                    EmptyView()
                }
            } header: {
                Text("统计方式")
            } footer: {
                Text(draft.mode.explanation)
            }

            Section {
                Button("从现在重新统计", role: .destructive) { confirmingReset = true }
            } footer: {
                Text("换了套餐或者服务商重置了流量时用。")
            }
        }
        .listStyle(.insetGrouped)
        .pickerStyle(.menu)
        .motion(Motion.standard, value: draft.mode)
    }

    /// 和上次载入或提交的值比，不和面板数据比：提交还没回来时改回原值，也算一次要提交的改动。
    private var hasChanges: Bool {
        guard system.traffic[uuid] != nil, let draft else { return false }
        return draft != baseline
    }

    private func draftBinding<T>(_ keyPath: WritableKeyPath<TrafficCycleUpdate, T>) -> Binding<T> {
        Binding(
            get: { draft.map { $0[keyPath: keyPath] } ?? TrafficCycleUpdate(mode: .agent, resetDay: 1, intervalDays: 30, anchorDate: nil)[keyPath: keyPath] },
            set: { value in draft?[keyPath: keyPath] = value }
        )
    }

    private func resetDraft() {
        guard let traffic = system.traffic[uuid] else { return }
        let update = TrafficCycleUpdate(traffic)
        draft = update
        baseline = update
        anchor = update.anchorDate.flatMap { Self.anchorFormat.date(from: $0) } ?? traffic.cycleStart ?? Date()
    }

    /// 排在上一次提交后面依次发，免得两次请求打架。
    private func submit() {
        let earlier = saveQueue
        saveQueue = Task {
            await earlier?.value
            await save()
        }
    }

    private func save() async {
        guard let submitted = draft, hasChanges else { return }
        var update = submitted
        if update.mode == .fixedDays, (update.anchorDate ?? "").isEmpty {
            update.anchorDate = Self.anchorFormat.string(from: anchor)
        }
        baseline = submitted
        if await system.saveTraffic(uuid, update) {
            saved += 1
        } else if draft == submitted {
            // 提交期间又改过的话保留新的改动，等下一次提交
            resetDraft()
        }
    }

    private func period(_ traffic: ClientTraffic) -> String? {
        guard let start = traffic.cycleStart else { return nil }
        let style = Date.FormatStyle().month(.abbreviated).day()
        if let end = traffic.cycleEnd {
            return "\(start.formatted(style)) – \(end.formatted(style))"
        }
        return "\(start.formatted(style)) 起"
    }
}
