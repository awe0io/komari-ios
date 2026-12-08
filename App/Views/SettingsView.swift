import SwiftUI
import KomariKit

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PrefKey.refreshInterval) private var interval = RefreshInterval.defaultValue
    @AppStorage(PrefKey.appearance) private var appearance: Appearance = .system

    @State private var adding = false
    @State private var editing: UUID?
    @State private var path: [SettingsRoute] = SettingsRoute.demoPath

    private var admin: AdminModel? {
        app.selected.flatMap { app.admin(for: $0) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(app.instances) { instance in
                        InstanceRow(
                            instance: instance,
                            isSelected: instance.id == app.selected?.id,
                            onSelect: { app.select(instance.id) },
                            onEdit: { editing = instance.id }
                        )
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { app.instances[$0].id }
                        withAnimation(.easeInOut(duration: 0.22)) {
                            for id in ids { app.remove(id) }
                        }
                    }

                    Button {
                        adding = true
                    } label: {
                        Label("添加面板", systemImage: "plus")
                    }
                } header: {
                    Text("面板")
                } footer: {
                    if app.instances.count > 1 {
                        Text("点一下切换当前面板，左滑删除。")
                    }
                }

                if let admin, let instance = app.selected {
                    manageSection(admin: admin, instance: instance)
                }

                Section("显示") {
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

                Section("关于") {
                    LabeledContent("App 版本", value: appVersion)
                    if let instance = app.selected, let version = app.dashboard(for: instance).version?.version {
                        LabeledContent("面板版本", value: "Komari \(version)")
                    }
                    Link(destination: URL(string: "https://github.com/komari-monitor/komari")!) {
                        HStack {
                            Text("Komari 项目主页")
                                .foregroundStyle(Palette.text)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Palette.tertiary)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .navigationDestination(item: $editing) { id in
                InstanceEditorView(mode: .edit(id), allowsDelete: true)
            }
            .navigationDestination(for: SettingsRoute.self) { route in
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
            .task(id: app.selected?.id) {
                await admin?.loadIfNeeded()
            }
            .onChange(of: app.selected?.id) {
                path = []
            }
            .sheet(isPresented: $adding) {
                NavigationStack {
                    InstanceEditorView(mode: .add)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let pending = app.pendingDeletion {
                    UndoBar(text: "已删除“\(pending.name)”") {
                        withAnimation(.easeInOut(duration: 0.22)) { app.undoRemove() }
                    }
                }
            }
            .animation(.easeInOut(duration: 0.22), value: app.pendingDeletion?.id)
        }
    }

    /// 当前面板的管理后台入口。游客登录的面板不显示。
    private func manageSection(admin: AdminModel, instance: Instance) -> some View {
        Section {
            NavigationLink(value: SettingsRoute.servers) {
                LabeledContent("服务器") {
                    if admin.hasLoaded, admin.loadError == nil {
                        Text("\(admin.clients.count)")
                            .monospacedDigit()
                    }
                }
            }
            NavigationLink(value: SettingsRoute.pingTasks) {
                LabeledContent("延迟监测") {
                    if admin.hasLoaded, admin.loadError == nil {
                        Text("\(admin.pingTasks.count)")
                            .monospacedDigit()
                    }
                }
            }
        } header: {
            Text("管理")
        } footer: {
            Text("管理的是“\(instance.name)”，改动直接保存到面板。")
        }
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(version)（\(build)）"
    }
}

/// Wi‑Fi 列表式的一行：点整行切换，点右边的 ⓘ 编辑。
private struct InstanceRow: View {
    var instance: Instance
    var isSelected: Bool
    var onSelect: () -> Void
    var onEdit: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onSelect) {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                        .opacity(isSelected ? 1 : 0)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(instance.name)
                            .font(Typo.body)
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                        Text("\(instance.address) · \(instance.auth.title)")
                            .font(Typo.caption)
                            .foregroundStyle(Palette.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(instance.name)
            .accessibilityValue(isSelected ? "当前面板" : "")
            .accessibilityHint("切换到这个面板")

            Button(action: onEdit) {
                Image(systemName: "info.circle")
                    .font(.system(size: 20))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("编辑“\(instance.name)”")
        }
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
        .transition(.move(edge: .bottom).combined(with: .opacity))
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
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            onDismiss()
        }
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("点一下关闭")
    }
}
