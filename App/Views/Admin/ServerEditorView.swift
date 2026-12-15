import SwiftUI
import UIKit
import KomariKit

/// 编辑一台服务器。改动停顿片刻后自动提交，离开页面时补交；离线通知的开关立即生效。
struct ServerEditorView: View {
    let admin: AdminModel
    let uuid: String
    /// 从管理列表进来时可以删除；从详情页进来时不行（删了以后详情页就空了）。
    var allowsDelete = false

    @Environment(\.dismiss) private var dismiss
    @State private var draft: ServerDraft?
    /// 打开时（和每次保存成功后）的设置；只提交相对它改过的字段
    @State private var original: ClientSettings?
    @State private var debounce: Task<Void, Never>?
    @State private var copyingCommand = false
    @State private var copied = false
    @State private var didDelete = false

    var body: some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .task {
                await admin.loadIfNeeded()
                loadDraft()
                await admin.system.loadTraffic(uuid)
            }
            .onChange(of: admin.hasLoaded) { loadDraft() }
            .onChange(of: draft) { old, new in
                // 第一次填进表单不算改动
                guard old != nil, new != nil else { return }
                scheduleSave()
            }
            .onDisappear(perform: flush)
            .adminToast(admin)
    }

    @ViewBuilder
    private var content: some View {
        if let client = admin.client(uuid), let binding = Binding($draft) {
            form(client: client, draft: binding)
        } else if !admin.hasLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.background)
        } else if let error = admin.loadError {
            AdminLoadFailed(error: error) { Task { await admin.load(); loadDraft() } }
        } else {
            ContentUnavailableView {
                Label("找不到这台服务器", systemImage: "server.rack")
            } description: {
                Text("它可能已经从面板里删除了。")
            }
        }
    }

    private var title: String {
        let name = draft?.base.name.trimmed ?? ""
        if !name.isEmpty { return name }
        return admin.client(uuid)?.displayName ?? "服务器"
    }

    // MARK: - 表单

    private static let bottomID = "bottom"

    private func form(client: ManagedClient, draft d: Binding<ServerDraft>) -> some View {
        ScrollViewReader { proxy in
            fields(client: client, draft: d)
                .task {
                    // 演示截图用：滚到底部，再通知截图脚本
                    guard admin.isDemo, LaunchOptions.current.screen == .adminServerBottom else { return }
                    try? await Task.sleep(for: .seconds(1))
                    for _ in 0..<4 {
                        proxy.scrollTo(Self.bottomID, anchor: .bottom)
                        try? await Task.sleep(for: .seconds(0.5))
                    }
                    LaunchOptions.signalReady()
                }
        }
    }

    private func fields(client: ManagedClient, draft d: Binding<ServerDraft>) -> some View {
        Form {
            if !client.hasReported {
                installSection(waiting: true)
            } else {
                // 远程管理：终端和文件
                Section {
                    NavigationLink {
                        TerminalScreen(admin: admin, uuid: uuid)
                            .secondaryPage()
                    } label: {
                        Label("终端", systemImage: "terminal")
                    }
                    NavigationLink {
                        FileBrowserView(admin: admin, uuid: uuid)
                            .secondaryPage()
                    } label: {
                        Label("文件", systemImage: "folder")
                    }
                }
            }

            Section {
                textRow("名称", text: d.base.name, prompt: "必填")
                textRow("地区", text: d.base.region, prompt: "🇭🇰")
                textRow("分组", text: d.base.group, prompt: "不分组")
                textRow("标签", text: d.base.tags, prompt: "用分号分隔")
                Toggle("不在公开页面显示", isOn: d.base.hidden)
                    .tint(Palette.success)
            }

            Section("备注") {
                noteRow("公开备注", text: d.base.publicRemark, prompt: "所有人都能看到")
                noteRow("私有备注", text: d.base.remark, prompt: "只有管理员能看到")
            }

            billingSection(d)
            trafficSection(d)
            notificationSection

            if client.hasReported {
                installSection(waiting: false)
                infoSection(client)
            }

            if allowsDelete {
                Section {
                    Button("删除服务器", role: .destructive, action: delete)
                        .id(Self.bottomID)
                } footer: {
                    Text("这台服务器的历史数据会一起删除。删除后几秒内可以撤销。")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func textRow(_ label: String, text: Binding<String>, prompt: String) -> some View {
        LabeledContent(label) {
            TextField(prompt, text: text)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
        }
    }

    private func noteRow(_ label: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(Typo.caption)
                .foregroundStyle(Palette.secondary)
            TextField(prompt, text: text, axis: .vertical)
                .lineLimit(1...6)
        }
        .padding(.vertical, 2)
    }

    // MARK: 账单

    private func billingSection(_ d: Binding<ServerDraft>) -> some View {
        let draft = d.wrappedValue
        return Section("账单") {
            Picker("价格", selection: d.pricing) {
                ForEach(ServerDraft.Pricing.allCases) { Text($0.title).tag($0) }
            }
            if draft.pricing == .paid {
                LabeledContent("金额") {
                    TextField("0.00", text: d.priceText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(draft.isPriceInvalid ? Palette.dangerText : Palette.text)
                }
                Picker("货币", selection: d.base.currency) {
                    let symbols = AdminOptions.options(AdminOptions.currencies.map(\.symbol), including: draft.base.currency)
                    ForEach(symbols, id: \.self) { Text(AdminOptions.currencyTitle($0)).tag($0) }
                }
                Picker("计费周期", selection: d.base.billingCycle) {
                    ForEach(AdminOptions.options(AdminOptions.billingCycles, including: draft.base.billingCycle), id: \.self) {
                        Text(AdminOptions.cycleTitle($0)).tag($0)
                    }
                }
            }
            Picker("到期", selection: d.expiry) {
                ForEach(ServerDraft.Expiry.allCases) { Text($0.title).tag($0) }
            }
            if draft.expiry == .date {
                DatePicker("到期日", selection: d.expiryDate, displayedComponents: .date)
            }
            if draft.pricing == .paid || draft.expiry == .date {
                Toggle("自动续费", isOn: d.base.autoRenewal)
                    .tint(Palette.success)
            }
        }
        .pickerStyle(.menu)
        .onChange(of: draft.pricing) { _, pricing in
            // 第一次设成收费时给个常用的周期
            if pricing == .paid, d.wrappedValue.base.billingCycle == 0 {
                d.wrappedValue.base.billingCycle = 30
            }
        }
    }

    // MARK: 流量

    private func trafficSection(_ d: Binding<ServerDraft>) -> some View {
        Section {
            LabeledContent("流量限额") {
                HStack(spacing: 4) {
                    TextField("不限", text: d.trafficText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(d.wrappedValue.isTrafficInvalid ? Palette.dangerText : Palette.text)
                    Picker("单位", selection: d.trafficUnit) {
                        ForEach(ServerDraft.TrafficUnit.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            if d.wrappedValue.hasTrafficLimit {
                Picker("计算方式", selection: d.base.trafficLimitType) {
                    ForEach(AdminOptions.options(AdminOptions.trafficTypes, including: d.wrappedValue.base.trafficLimitType), id: \.self) {
                        Text(AdminOptions.trafficTypeTitle($0)).tag($0)
                    }
                }
            }
            NavigationLink {
                TrafficCycleView(system: admin.system, uuid: uuid)
                    .secondaryPage()
            } label: {
                LabeledContent("统计周期", value: admin.system.traffic[uuid]?.cycleMode.title ?? "")
            }
        } header: {
            Text("流量")
        } footer: {
            if d.wrappedValue.isTrafficInvalid {
                Text("流量限额要填数字，改好之前不会保存。")
                    .foregroundStyle(Palette.dangerText)
            } else {
                Text("留空表示不限。统计周期决定用量什么时候清零。")
            }
        }
        .pickerStyle(.menu)
    }

    // MARK: 离线通知

    private var notificationSection: some View {
        let config = admin.notification(for: uuid)
        return Section {
            Toggle("离线通知", isOn: Binding(
                get: { config.enable },
                set: { enable in
                    var next = admin.notification(for: uuid)
                    next.enable = enable
                    admin.setNotification(next)
                }
            ))
            .tint(Palette.success)
            .disabled(admin.notificationsUnavailable)
            if config.enable && !admin.notificationsUnavailable {
                Picker("宽限期", selection: Binding(
                    get: { config.gracePeriod },
                    set: { seconds in
                        var next = admin.notification(for: uuid)
                        next.gracePeriod = seconds
                        admin.setNotification(next)
                    }
                )) {
                    ForEach(AdminOptions.options(AdminOptions.gracePeriods, including: config.gracePeriod), id: \.self) {
                        Text(AdminOptions.duration($0)).tag($0)
                    }
                }
                .pickerStyle(.menu)
            }
        } header: {
            Text("通知")
        } footer: {
            if admin.notificationsUnavailable {
                Text("没能取到这台的离线通知设置，下拉管理页刷新后再改。")
            } else {
                Text("掉线超过宽限期才通知，通知渠道在“后台 → 通知”里设置。")
            }
        }
    }

    // MARK: 安装

    private func installSection(waiting: Bool) -> some View {
        Section {
            CopyRow(title: "拷贝安装命令", copied: copied, isWorking: copyingCommand, action: copyCommand)
        } header: {
            Text("安装")
        } footer: {
            Text(waiting
                 ? "还没收到这台服务器的数据。在服务器上用 root 运行安装命令（适用于 Linux），命令里带有它的令牌，不要发给别人。"
                 : "重装或迁移 agent 时用。命令里带有这台服务器的令牌，不要发给别人。")
        }
    }

    // MARK: 信息

    @ViewBuilder
    private func infoSection(_ client: ManagedClient) -> some View {
        let shown = infoItems(client)
        if !shown.isEmpty {
            Section("信息") {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, item in
                    LabeledContent(item.0) {
                        Text(item.1)
                            .font(Typo.body.monospacedDigit())
                            .foregroundStyle(Palette.secondary)
                            .multilineTextAlignment(.trailing)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func infoItems(_ client: ManagedClient) -> [(String, String)] {
        let items: [(String, String?)] = [
            ("IPv4", client.ipv4),
            ("IPv6", client.ipv6),
            ("系统", client.os),
            ("Agent 版本", client.version),
        ]
        var shown: [(String, String)] = []
        for (label, value) in items {
            if let value = value?.trimmed, !value.isEmpty { shown.append((label, value)) }
        }
        return shown
    }

    // MARK: - 动作

    private func loadDraft() {
        guard draft == nil, let client = admin.client(uuid) else { return }
        let settings = ClientSettings(client)
        original = settings
        draft = ServerDraft(settings)
    }

    private func scheduleSave() {
        debounce?.cancel()
        debounce = Task {
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            submit()
        }
    }

    /// 离开页面时把还没提交的改动交掉（点进终端、文件、流量周期这些子页也算）。
    private func flush() {
        debounce?.cancel()
        guard !didDelete else { return }
        submit()
    }

    /// 提交当前表单。基准马上推进到这次提交的内容：在它回来之前（或从子页回来后）又改回原值，
    /// 下一次提交也认得出是改动。金额、流量不是数字时先不交。
    private func submit() {
        guard let draft, draft.isValid, let original else { return }
        let settings = draft.settings()
        guard settings != original else { return }
        self.original = settings
        let admin = self.admin
        let uuid = self.uuid
        Task {
            let ok = await admin.save(uuid, settings: settings, original: original)
            // 失败：这次改过、之后也没有更新的提交再改过的字段，在基准里退回旧值，
            // 之后的保存和离开页面时的补交都会带上它们
            if !ok, let current = self.original {
                self.original = current.restoring(failed: settings, original: original)
            }
        }
    }

    private func copyCommand() {
        copyingCommand = true
        Task {
            do {
                let command = try await admin.installCommand(for: uuid)
                copyingCommand = false
                UIPasteboard.general.string = command
                copied = true
                try? await Task.sleep(for: .seconds(2))
                copied = false
            } catch {
                copyingCommand = false
                if !(error is CancellationError) {
                    admin.toast = "没能取到安装命令：\(AdminModel.message(error))"
                }
            }
        }
    }

    private func delete() {
        didDelete = true
        debounce?.cancel()
        admin.removeClient(uuid)
        dismiss()
    }
}
