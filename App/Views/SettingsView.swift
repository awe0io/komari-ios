import SwiftUI
import UIKit
import KomariKit

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @AppStorage(PrefKey.refreshInterval) private var interval = RefreshInterval.defaultValue
    @AppStorage(PrefKey.appearance) private var appearance: Appearance = .system

    @State private var adding = false
    @State private var editing: UUID?

    var body: some View {
        NavigationStack {
            List {
                // 面板：一行一个，点一下编辑；切换和删除在左滑、长按里（首页点标题也能切换）
                Section {
                    ForEach(app.instances) { instance in
                        let isCurrent = instance.id == app.selected?.id
                        Button { editing = instance.id } label: {
                            PanelRow(instance: instance, current: isCurrent ? app.dashboard(for: instance) : nil)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(isCurrent ? "当前面板" : "")
                        .accessibilityHint("编辑面板")
                        .swipeActions {
                            deleteButton(instance)
                            if !isCurrent {
                                Button("切换") { select(instance) }
                                    .tint(Palette.accent)
                            }
                        }
                        .contextMenu {
                            if !isCurrent {
                                Button("切换到这个面板", systemImage: "checkmark.circle") { select(instance) }
                            }
                            Button("编辑", systemImage: "pencil") { editing = instance.id }
                            Button("删除", systemImage: "trash", role: .destructive) {
                                withMotion(Motion.standard) { app.remove(instance.id) }
                            }
                        }
                    }
                }

                Section {
                    Picker("刷新间隔", selection: $interval) {
                        ForEach(RefreshInterval.options, id: \.self) { seconds in
                            Text(RefreshInterval.title(seconds)).tag(seconds)
                        }
                    }
                    Picker("外观", selection: $appearance) {
                        ForEach(Appearance.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                }
                .pickerStyle(.menu)
                // 和系统设置一样，当前值用灰字，不用强调色
                .tint(Palette.secondary)

                Section {
                    LabeledContent("版本", value: appVersion)
                        .monospacedDigit()
                    UpdateRows(updates: app.updates)
                    Link(destination: URL(string: "https://github.com/komari-monitor/komari")!) {
                        HStack {
                            Text("Komari 项目主页")
                                .foregroundStyle(Palette.text)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Palette.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(20)
            .contentMargins(.top, 8, for: .scrollContent)
            .navigationTitle("设置")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                // 系统工具栏按钮，iOS 26 下自动是液态玻璃
                ToolbarItem(placement: .topBarTrailing) {
                    Button { adding = true } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("添加面板")
                }
            }
            .navigationDestination(item: $editing) { id in
                InstanceEditorView(mode: .edit(id), allowsDelete: true)
                    .secondaryPage()
            }
            .tabBar(hiddenWhen: editing != nil)
            .sheet(isPresented: $adding) {
                NavigationStack {
                    InstanceEditorView(mode: .add)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let pending = app.pendingDeletion {
                    UndoBar(text: "已删除“\(pending.name)”") {
                        withMotion(Motion.standard) { app.undoRemove() }
                    }
                }
            }
            .motion(Motion.standard, value: app.pendingDeletion?.id)
        }
    }

    private func select(_ instance: Instance) {
        withMotion(Motion.standard) { app.select(instance.id) }
    }

    private func deleteButton(_ instance: Instance) -> some View {
        Button("删除", role: .destructive) {
            withMotion(Motion.standard) { app.remove(instance.id) }
        }
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(version)（\(build)）"
    }
}

/// 检查更新和软件源两行。有新版时第一行变成“有新版本 1.0.0 ›”，点了选用哪个自签工具安装。
private struct UpdateRows: View {
    var updates: UpdateModel
    @Environment(\.openURL) private var openURL
    @State private var installing = false
    @State private var addingSource = false
    @State private var copied = false

    var body: some View {
        Group {
            if let release = updates.available {
                Button { installing = true } label: {
                    row("有新版本") {
                        Text(release.version)
                            .font(Typo.body.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Palette.accent)
                    }
                }
                .confirmationDialog("安装 \(release.version)", isPresented: $installing, titleVisibility: .visible) {
                    ForEach(updates.installedStores) { store in
                        if let url = store.installURL(ipa: release.ipaURL) {
                            Button("用 \(store.name) 安装") { openURL(url) }
                        }
                    }
                    Button("在浏览器里下载") { openURL(release.pageURL) }
                } message: {
                    Text("新版是未签名的 IPA，交给自签工具安装后，面板和设置都会保留。")
                }
            } else {
                Button {
                    Task { await updates.check() }
                } label: {
                    row("检查更新", chevron: false) {
                        switch updates.state {
                        case .checking: ProgressView().controlSize(.small)
                        case .upToDate: Text("已是最新").foregroundStyle(Palette.secondary)
                        case .failed: Text("检查失败").foregroundStyle(Palette.dangerText)
                        case .idle: EmptyView()
                        }
                    }
                }
                .disabled(updates.state == .checking)
            }

            Button { addingSource = true } label: {
                row("自动更新") {
                    Text(copied ? "已拷贝地址" : "添加软件源")
                        .foregroundStyle(Palette.secondary)
                }
            }
            .confirmationDialog("添加软件源", isPresented: $addingSource, titleVisibility: .visible) {
                ForEach(updates.installedStores) { store in
                    if let url = store.addSourceURL(AppRelease.sourceURL) {
                        Button("添加到 \(store.name)") { openURL(url) }
                    }
                }
                Button("拷贝软件源地址") {
                    UIPasteboard.general.url = AppRelease.sourceURL
                    copied = true
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
            } message: {
                Text("在 SideStore 或 AltStore 里加上这个软件源，有新版时它会提醒你，点一下就能更新。")
            }
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        }
    }

    private func row<Value: View>(_ title: String, chevron: Bool = true, @ViewBuilder value: () -> Value) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(Palette.text)
            Spacer(minLength: 8)
            value()
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.tertiary.opacity(0.6))
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }
}

/// 面板的一行：名字，下面一行地址（和名字一样时不重复写）；当前面板前面加状态圆点并写在线数。
private struct PanelRow: View {
    var instance: Instance
    /// 只有当前面板传进来，用来显示在线情况。
    var current: DashboardModel?

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(instance.name)
                    .font(Typo.body)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                if !details.isEmpty {
                    HStack(spacing: 6) {
                        if current != nil {
                            Circle().fill(tone).frame(width: 7, height: 7)
                        }
                        Text(details)
                            .font(Typo.caption.monospacedDigit())
                            .foregroundStyle(Palette.secondary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.tertiary.opacity(0.6))
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        var parts: [String] = []
        if instance.address != instance.name { parts.append(instance.address) }
        if let current {
            if current.error != nil {
                parts.append("连不上")
            } else if current.hasLoaded {
                parts.append("当前 · \(current.onlineCount)/\(current.nodes.count) 在线")
            } else {
                parts.append("当前 · 连接中")
            }
        }
        return parts.joined(separator: " · ")
    }

    private var tone: Color {
        guard let current else { return .clear }
        if current.error != nil { return Palette.danger }
        guard current.hasLoaded else { return Palette.surfaceMuted }
        return current.onlineCount < current.nodes.count ? Palette.danger : Palette.success
    }
}

// MARK: - 悬浮提示

/// 底部的撤销条，4 秒后自动消失（由 AppModel 控制）。
struct UndoBar: View {
    var text: String
    var onUndo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(text)
                .font(Typo.secondaryBody)
                .foregroundStyle(Palette.text)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("撤销", action: onUndo)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.accent)
                .padding(.horizontal, 16)
                .frame(minHeight: 36)
                .background(Palette.accentSoft, in: Capsule())
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .frame(minHeight: 52)
        .floatingGlass(in: Capsule())
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .transition(.floatUp)
    }
}

/// 顶部的错误提示：用户主动操作失败时出现，5 秒后自动消失，也可以点掉。
struct ErrorToast: View {
    var message: String
    var onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Palette.danger)
            Text(message)
                .font(Typo.secondaryBody)
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .floatingGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .contentShape(Rectangle())
        .onTapGesture(perform: onDismiss)
        .task(id: message) {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            onDismiss()
        }
        .transition(.dropDown)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("点一下关闭")
    }
}
