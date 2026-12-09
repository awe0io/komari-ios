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
                // 面板：当前面板一张大行，下面是其他面板（点一下切换）和“添加面板”
                Section {
                    if let current = app.selected {
                        Button { editing = current.id } label: {
                            CurrentPanelRow(instance: current, dashboard: app.dashboard(for: current))
                        }
                        .buttonStyle(.plain)
                        .swipeActions { deleteButton(current) }
                    }
                    ForEach(app.instances.filter { $0.id != app.selected?.id }) { instance in
                        Button {
                            withMotion(Motion.standard) { app.select(instance.id) }
                        } label: {
                            OtherPanelRow(instance: instance)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("切换到这个面板")
                        .swipeActions {
                            deleteButton(instance)
                            Button("编辑") { editing = instance.id }
                                .tint(Color(uiColor: .systemGray))
                        }
                        .contextMenu {
                            Button("切换到这个面板", systemImage: "checkmark.circle") {
                                withMotion(Motion.standard) { app.select(instance.id) }
                            }
                            Button("编辑", systemImage: "pencil") { editing = instance.id }
                            Button("删除", systemImage: "trash", role: .destructive) {
                                withMotion(Motion.standard) { app.remove(instance.id) }
                            }
                        }
                    }
                    Button("添加面板") { adding = true }
                        .foregroundStyle(Palette.accent)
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

/// 当前面板（像系统设置里的账户那一行）：图标、名字，下面一行地址和在线情况。点一下编辑。
private struct CurrentPanelRow: View {
    var instance: Instance
    var dashboard: DashboardModel

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "server.rack")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(Palette.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(instance.name)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(tone).frame(width: 7, height: 7)
                    Text(subtitle)
                        .font(Typo.secondaryBody.monospacedDigit())
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.tertiary.opacity(0.6))
                .accessibilityHidden(true)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue("当前面板")
        .accessibilityHint("编辑面板")
    }

    private var subtitle: String {
        let state: String
        if dashboard.error != nil {
            state = "连不上"
        } else if dashboard.hasLoaded {
            state = "\(dashboard.onlineCount)/\(dashboard.nodes.count) 在线"
        } else {
            state = "连接中"
        }
        return "\(instance.address) · \(state)"
    }

    private var tone: Color {
        if dashboard.error != nil { return Palette.danger }
        guard dashboard.hasLoaded else { return Palette.surfaceMuted }
        return dashboard.onlineCount < dashboard.nodes.count ? Palette.warning : Palette.success
    }
}

/// 其他面板的一行：名字，下面一行地址。点一下切换过去。
private struct OtherPanelRow: View {
    var instance: Instance

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(instance.name)
                .font(Typo.body)
                .foregroundStyle(Palette.text)
                .lineLimit(1)
            Text(instance.address)
                .font(Typo.caption)
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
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
                .foregroundStyle(Palette.warning)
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
