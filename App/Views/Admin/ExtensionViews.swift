import SwiftUI
import KomariKit

// 网页后台里插件、通知渠道的设置，在 App 里画成原生表单；插件自带的页面在 App 内嵌的网页里打开。

extension View {
    /// 设置表单保存失败时的顶部提示。
    @MainActor
    func configToast(_ model: ManagedConfigModel) -> some View {
        overlay(alignment: .top) {
            if let message = model.toast {
                ErrorToast(message: message) { model.toast = nil }
            }
        }
        .motion(Motion.spring, value: model.toast)
    }
}

// MARK: - 表单

/// 照面板的声明画出的表单分组。可以直接放进别的列表（插件详情），也可以单独成页（通知渠道）。
/// 声明里的“小标题”项把表单分成几组。
struct ManagedConfigSections: View {
    let model: ManagedConfigModel
    /// 第一组没有小标题时用的标题
    var title: String?

    private struct FieldGroup: Identifiable {
        var id: Int
        var title: String?
        var items: [ManagedConfigItem]
    }

    var body: some View {
        if let config = model.config {
            let sections = fieldGroups(config)
            ForEach(sections) { group in
                Section {
                    ForEach(group.items) { item in
                        ManagedFieldRow(model: model, item: item)
                    }
                } header: {
                    if let title = group.title { Text(title) }
                } footer: {
                    if group.id == sections.last?.id { footer(config) }
                }
            }
        } else if let error = model.loadError {
            Section {
                Button {
                    Task { await model.load() }
                } label: {
                    Label("重新加载设置", systemImage: "arrow.clockwise")
                }
            } header: {
                if let title { Text(title) }
            } footer: {
                Text("没能读取设置：\(AdminModel.message(error))")
                    .foregroundStyle(Palette.dangerText)
            }
        } else {
            Section {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
            } header: {
                if let title { Text(title) }
            }
        }
    }

    @ViewBuilder
    private func footer(_ config: ManagedConfig) -> some View {
        let missing = config.missingRequired
        let invalid = config.invalidNumbers
        if !missing.isEmpty {
            Text("还要填：\(missing.map(\.name).joined(separator: "、"))。填好后自动保存。")
                .foregroundStyle(Palette.dangerText)
        } else if !invalid.isEmpty {
            Text("\(invalid.map(\.name).joined(separator: "、"))要填数字。改好后自动保存。")
                .foregroundStyle(Palette.dangerText)
        } else if model.isSaving {
            Text("正在保存…")
        } else if model.savedAt != nil {
            Text("已保存。")
        } else {
            Text("改了自动保存。")
        }
    }

    private func fieldGroups(_ config: ManagedConfig) -> [FieldGroup] {
        var result: [FieldGroup] = []
        var current = FieldGroup(id: 0, title: title, items: [])
        for item in config.items {
            if item.kind == .title {
                if !current.items.isEmpty { result.append(current) }
                current = FieldGroup(id: result.count + 1, title: item.name, items: [])
            } else if !item.key.isEmpty {
                current.items.append(item)
            }
        }
        if !current.items.isEmpty { result.append(current) }
        return result
    }
}

/// 表单里的一行：左边名字，右边就地编辑；有说明时下面一行小字。
private struct ManagedFieldRow: View {
    let model: ManagedConfigModel
    let item: ManagedConfigItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            field
            if let help = item.help {
                Text(help)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var field: some View {
        switch item.kind {
        case .toggle:
            Toggle(item.name, isOn: Binding(
                get: { model.value(item).bool },
                set: { model.set(item, .bool($0)) }
            ))
            .tint(Palette.success)
        case .select:
            Picker(item.name, selection: Binding(
                get: { model.value(item).text },
                set: { model.set(item, .string($0)) }
            )) {
                ForEach(selectOptions, id: \.self) { option in
                    Text(option.isEmpty ? "未选择" : option).tag(option)
                }
            }
            .pickerStyle(.menu)
        case .number:
            LabeledContent(item.name) {
                TextField("0", text: text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
            }
        case .string:
            LabeledContent(item.name) {
                Group {
                    if item.isSecret {
                        SecureField(placeholder, text: text)
                    } else {
                        TextField(placeholder, text: text)
                    }
                }
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            }
        case .textbox, .richtext:
            VStack(alignment: .leading, spacing: 6) {
                Text(item.name)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.secondary)
                TextField(placeholder, text: text, axis: .vertical)
                    .lineLimit(2...8)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(.vertical, 2)
        case .nodes, .pingTasks:
            NavigationLink {
                ManagedSelectionView(model: model, item: item)
                    .secondaryPage()
            } label: {
                LabeledContent(item.name, value: selectionSummary)
            }
        case .title:
            EmptyView()
        case .unknown:
            LabeledContent(item.name, value: model.value(item).text)
        }
    }

    private var text: Binding<String> {
        Binding(get: { model.value(item).text }, set: { model.set(item, .string($0)) })
    }

    private var placeholder: String {
        item.required ? "必填" : "未填"
    }

    /// 当前值不在选项里（面板上的旧值）时也要能显示出来。
    private var selectOptions: [String] {
        let current = model.value(item).text
        return item.options.contains(current) ? item.options : [current] + item.options
    }

    private var selectionSummary: String {
        let count = model.value(item).stringList.count
        if count == 0 { return "未选择" }
        return item.kind == .nodes ? "\(count) 台" : "\(count) 个"
    }
}

/// 选服务器、选延迟任务：勾选行。
private struct ManagedSelectionView: View {
    let model: ManagedConfigModel
    let item: ManagedConfigItem

    private struct Option: Identifiable {
        var id: String
        var name: String
        var detail: String?
    }

    var body: some View {
        List {
            Section {
                if options.isEmpty {
                    Text(item.kind == .nodes ? "面板上还没有服务器" : "面板上还没有延迟监测任务")
                        .foregroundStyle(Palette.secondary)
                }
                ForEach(options) { option in
                    Button {
                        toggle(option.id)
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.name)
                                    .foregroundStyle(Palette.text)
                                if let detail = option.detail, !detail.isEmpty {
                                    Text(detail)
                                        .font(Typo.caption)
                                        .foregroundStyle(Palette.secondary)
                                }
                            }
                            Spacer(minLength: 8)
                            if selected.contains(option.id) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Palette.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected.contains(option.id) ? .isSelected : [])
                }
            } footer: {
                Text(selected.isEmpty ? "一个都没选。" : "已选 \(selected.count) 项，改了自动保存。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: selected)
        .task {
            // 服务器和延迟监测任务都在这里一起取
            await model.admin.loadIfNeeded()
        }
    }

    private var selected: [String] {
        model.value(item).stringList
    }

    private var options: [Option] {
        switch item.kind {
        case .nodes:
            let clients = model.admin.clients
            if clients.isEmpty {
                return model.admin.dashboard.nodes.map { Option(id: $0.uuid, name: $0.displayName, detail: nil) }
            }
            return clients.map { Option(id: $0.uuid, name: $0.displayName, detail: $0.group) }
        default:
            return model.admin.pingTasks.map {
                Option(id: String($0.id), name: $0.name, detail: "\(PingTaskConfig.typeTitle($0.type)) · \($0.target)")
            }
        }
    }

    private func toggle(_ id: String) {
        var list = selected
        if let index = list.firstIndex(of: id) {
            list.remove(at: index)
        } else {
            list.append(id)
        }
        withMotion(Motion.quick) {
            model.set(item, .array(list.map { .string($0) }))
        }
    }
}

// MARK: - 通知渠道

/// 一个通知渠道（Telegram、Bark……）的地址和密钥。
struct ChannelSettingsView: View {
    let admin: AdminModel
    let channel: String

    @State private var model: ManagedConfigModel

    init(admin: AdminModel, channel: String) {
        self.admin = admin
        self.channel = channel
        _model = State(initialValue: ManagedConfigModel(source: .channel(channel), admin: admin))
    }

    var body: some View {
        List {
            ManagedConfigSections(model: model)
        }
        .listStyle(.insetGrouped)
        .pickerStyle(.menu)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await model.load() }
        .configToast(model)
        .onDisappear { model.flush() }
        .navigationTitle(admin.panel.channels.first { $0.id == channel }?.name ?? channel)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await model.load()
            if admin.isDemo { LaunchOptions.signalReady() }
        }
    }
}

// MARK: - 插件详情

/// 一个插件：状态、启用开关、自带的页面、设置表单、日志和删除。
struct PluginDetailView: View {
    let admin: AdminModel
    let short: String

    @Environment(\.dismiss) private var dismiss
    @State private var settings: ManagedConfigModel?
    @State private var showingLogs = false
    @State private var deleting = false

    private var system: SystemModel { admin.system }
    private var plugin: PanelPlugin? { system.plugins.first { $0.short == short } }

    var body: some View {
        Group {
            if let plugin {
                list(plugin)
            } else if system.hasLoadedPlugins {
                ContentUnavailableView("插件已经删除", systemImage: "puzzlepiece.extension")
            } else {
                ProgressView()
            }
        }
        .navigationTitle(plugin?.displayName ?? short)
        .navigationBarTitleDisplayMode(.inline)
        .systemToast(system)
        .task {
            if !system.hasLoadedPlugins { await system.loadPlugins() }
            await loadSettings()
            if admin.isDemo { LaunchOptions.signalReady() }
        }
        .onDisappear { settings?.flush() }
        .sheet(isPresented: $showingLogs) {
            if let plugin { PluginLogsSheet(system: system, plugin: plugin) }
        }
        .confirmationDialog("删除插件", isPresented: $deleting, titleVisibility: .visible) {
            Button("删除“\(plugin?.displayName ?? short)”", role: .destructive) {
                guard let plugin else { return }
                dismiss()
                withMotion(Motion.standard) { system.deletePlugin(plugin) }
            }
        } message: {
            Text("插件和它保存的数据都会从面板上删掉。")
        }
    }

    private func list(_ plugin: PanelPlugin) -> some View {
        List {
            Section {
                PluginStatusCard(plugin: plugin)
                Toggle("启用", isOn: Binding(
                    get: { plugin.enabled },
                    set: { value in withMotion(Motion.quick) { system.setPlugin(plugin, enabled: value) } }
                ))
                .tint(Palette.success)
            }

            if plugin.enabled, !pages(plugin).isEmpty {
                Section {
                    ForEach(pages(plugin), id: \.url) { link in
                        NavigationLink(value: AdminRoute.web(link)) {
                            Label(link.title, systemImage: "macwindow")
                        }
                    }
                } header: {
                    Text("页面")
                } footer: {
                    Text("插件自带的页面，在 App 里打开，已经登录好了。")
                }
            }

            if let settings {
                ManagedConfigSections(model: settings, title: "设置")
            }

            Section {
                Button {
                    showingLogs = true
                } label: {
                    Label("查看日志", systemImage: "doc.text")
                }
                Button(role: .destructive) {
                    deleting = true
                } label: {
                    Label("删除插件", systemImage: "trash")
                        .foregroundStyle(Palette.danger)
                }
            }
        }
        .listStyle(.insetGrouped)
        .pickerStyle(.menu)
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            await system.loadPlugins()
            await loadSettings()
        }
        .modifier(OptionalConfigToast(model: settings))
        .motion(Motion.standard, value: plugin.enabled)
    }

    /// 插件有设置项才建表单；第一次没取到插件清单、下拉刷新后才有的也补上。
    private func loadSettings() async {
        guard plugin?.hasSettings == true else { return }
        let model = settings ?? ManagedConfigModel(source: .plugin(short), admin: admin)
        settings = model
        await model.load()
    }

    private func pages(_ plugin: PanelPlugin) -> [PanelWebLink] {
        let panel = admin.dashboard.instance.url
        return plugin.pages.compactMap { page in
            page.address(plugin: plugin.short, panel: panel).map {
                PanelWebLink(url: $0, title: page.displayTitle(fallback: plugin.displayName))
            }
        }
    }
}

private struct OptionalConfigToast: ViewModifier {
    let model: ManagedConfigModel?

    func body(content: Content) -> some View {
        if let model {
            content.configToast(model)
        } else {
            content
        }
    }
}

/// 插件详情顶部：彩色圆点 + 状态，下面一行说明、作者和版本。
private struct PluginStatusCard: View {
    let plugin: PanelPlugin

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle()
                    .fill(tone)
                    .frame(width: 8, height: 8)
                Text(status)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(plugin.hasProblem ? Palette.dangerText : tone == Palette.success ? Palette.text : tone)
                    .contentTransition(.opacity)
            }
            if !detail.isEmpty {
                Text(detail)
                    .font(Typo.secondaryBody)
                    .foregroundStyle(Palette.secondary)
                    .padding(.leading, 16)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .motion(Motion.standard, value: status)
        .accessibilityElement(children: .combine)
    }

    private var tone: Color {
        if plugin.hasProblem { return Palette.danger }
        return plugin.enabled ? Palette.success : Palette.secondary
    }

    private var status: String {
        if let error = plugin.lastError, !error.isEmpty { return "出错了" }
        if plugin.enabled && !plugin.running { return "已启用，但没有在运行" }
        return plugin.enabled ? "正在运行" : "已停用"
    }

    private var detail: String {
        if let error = plugin.lastError, !error.isEmpty { return error }
        let parts = [plugin.description?.text, plugin.author?.text, plugin.version.map { "v\($0)" }]
            .compactMap { $0 }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return parts.joined(separator: " · ")
    }
}
