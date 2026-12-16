import SwiftUI
import KomariKit

/// 延迟监测任务列表：点进去编辑，左滑删除（可撤销），右上角添加。
struct PingTasksView: View {
    let admin: AdminModel

    @State private var adding = false

    var body: some View {
        List {
            if !admin.pingTasks.isEmpty {
                Section {
                    ForEach(admin.pingTasks) { task in
                        NavigationLink(value: AdminRoute.pingTask(task.id)) {
                            PingTaskRow(task: task)
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { admin.pingTasks[$0].id }
                        withMotion(Motion.standard) {
                            for id in ids { admin.removeTask(id) }
                        }
                    }
                } footer: {
                    Text("结果显示在服务器详情页的“延迟”里。左滑删除。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay { placeholder }
        .navigationTitle("延迟监测")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    adding = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加延迟监测")
            }
        }
        .refreshable { await admin.load() }
        .task { await admin.loadIfNeeded() }
        .sheet(isPresented: $adding) {
            NavigationStack {
                PingTaskEditorView(admin: admin, mode: .add)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let pending = admin.pendingTaskRemoval {
                UndoBar(text: "已删除“\(pending.name)”") {
                    withMotion(Motion.standard) { admin.undoTaskRemoval() }
                }
            }
        }
        .motion(Motion.standard, value: admin.pendingTaskRemoval?.id)
        .adminToast(admin)
    }

    @ViewBuilder
    private var placeholder: some View {
        if admin.pingTasks.isEmpty {
            if !admin.hasLoaded {
                ProgressView()
            } else if let error = admin.loadError {
                AdminLoadFailed(error: error) { Task { await admin.load() } }
            } else {
                ContentUnavailableView {
                    Label("还没有延迟监测", systemImage: "waveform.path.ecg")
                } description: {
                    Text("添加一个目标并选好服务器，就能在详情页看到延迟曲线。")
                }
            }
        }
    }
}

private struct PingTaskRow: View {
    var task: PingTaskConfig

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(task.name)
                    .font(Typo.body)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(task.clients.isEmpty ? "未选服务器" : "\(task.clients.count) 台")
                    .font(Typo.caption.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
            }
            Text("\(PingTaskConfig.typeTitle(task.type)) · \(task.target) · \(AdminOptions.every(task.interval))")
                .font(Typo.caption)
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 编辑

/// 添加或编辑一个延迟监测任务。添加要点“添加”；编辑时改动自动提交，离开页面补交。
struct PingTaskEditorView: View {
    enum Mode: Hashable {
        case add
        case edit(Int)
    }

    let admin: AdminModel
    let mode: Mode

    @Environment(\.dismiss) private var dismiss
    @State private var task = PingTaskConfig(defaultOn: true)
    @State private var didLoad = false
    /// 打开时（和每次保存成功后）的任务；只提交相对它改过的字段
    @State private var original = PingTaskConfig()
    @State private var isWorking = false
    @State private var didDelete = false
    @State private var toast: String?
    @State private var debounce: Task<Void, Never>?

    private var isAdding: Bool { mode == .add }

    var body: some View {
        Group {
            if didLoad {
                form
            } else if !admin.hasLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.background)
            } else {
                ContentUnavailableView {
                    Label("找不到这个任务", systemImage: "waveform.path.ecg")
                } description: {
                    Text("它可能已经从面板里删除了。")
                }
            }
        }
        .navigationTitle(isAdding ? "添加延迟监测" : (task.name.trimmed.isEmpty ? "延迟监测" : task.name.trimmed))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isAdding {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .overlay(alignment: .top) {
            if let toast {
                ErrorToast(message: toast) { self.toast = nil }
            }
        }
        .motion(Motion.spring, value: toast)
        .adminToast(admin)
        .task {
            await admin.loadIfNeeded()
            loadTask()
        }
        .onChange(of: admin.hasLoaded) { loadTask() }
        .onChange(of: task) { old, _ in
            guard !isAdding, didLoad, old.id == task.id else { return }
            scheduleSave()
        }
        .onDisappear(perform: flush)
    }

    private var form: some View {
        Form {
            Section {
                LabeledContent("名称") {
                    TextField("例如 电信", text: $task.name)
                        .multilineTextAlignment(.trailing)
                }
                Picker("类型", selection: $task.type) {
                    ForEach(AdminOptions.options(PingTaskConfig.types, including: task.type), id: \.self) {
                        Text(PingTaskConfig.typeTitle($0)).tag($0)
                    }
                }
                LabeledContent("目标") {
                    TextField(PingTaskConfig.targetPlaceholder(task.type), text: $task.target)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Picker("间隔", selection: $task.interval) {
                    ForEach(AdminOptions.options(AdminOptions.pingIntervals, including: task.interval), id: \.self) {
                        Text(AdminOptions.duration($0)).tag($0)
                    }
                }
            } footer: {
                if !isAdding, !task.isValid {
                    Text("名称和目标不能为空，填好之前不会保存。")
                        .foregroundStyle(Palette.dangerText)
                } else {
                    Text(targetHint)
                }
            }
            .pickerStyle(.menu)

            Section {
                Toggle("新服务器自动加入", isOn: $task.defaultOn)
                    .tint(Palette.success)
                ForEach(admin.clients) { client in
                    Button {
                        toggle(client.uuid)
                    } label: {
                        HStack(spacing: 12) {
                            RegionBadge(region: client.region)
                            Text(client.displayName)
                                .foregroundStyle(Palette.text)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Image(systemName: "checkmark")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Palette.accent)
                                .opacity(task.clients.contains(client.uuid) ? 1 : 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(task.clients.contains(client.uuid) ? .isSelected : [])
                }
            } header: {
                Text("服务器（已选 \(selectedCount) 台）")
            } footer: {
                Text("选中的服务器会定时测到目标的延迟。")
            }

            if isAdding {
                Section {
                    Button("添加", action: add)
                        .buttonStyle(PrimaryButtonStyle(isWorking: isWorking))
                        .disabled(!task.isValid || isWorking)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    Button("删除任务", role: .destructive, action: delete)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var selectedCount: Int {
        task.clients.filter { uuid in admin.clients.contains { $0.uuid == uuid } }.count
    }

    private var targetHint: String {
        switch task.type {
        case "tcp": return "填地址和端口，例如 1.1.1.1:443，测的是建立连接的时间。"
        case "http": return "填完整网址，测的是请求响应的时间。"
        default: return "填 IP 或域名。"
        }
    }

    private func toggle(_ uuid: String) {
        if let index = task.clients.firstIndex(of: uuid) {
            task.clients.remove(at: index)
        } else {
            task.clients.append(uuid)
        }
    }

    private func loadTask() {
        guard !didLoad else { return }
        switch mode {
        case .add:
            // 默认所有服务器都参与，取消勾选比一台台勾快
            task.clients = admin.clients.map(\.uuid)
            didLoad = true
        case .edit(let id):
            guard let existing = admin.task(id) else { return }
            task = existing
            original = existing
            didLoad = true
        }
    }

    private func scheduleSave() {
        debounce?.cancel()
        debounce = Task {
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            // 等完再读：等待期间前一次保存失败的话，基准已经被它退回了
            let snapshot = task
            let original = self.original
            // 基准马上推进到这次提交的内容：在它回来之前又改回原值，下一次提交也认得出是改动
            self.original = snapshot
            let ok = await admin.saveTask(snapshot, original: original)
            if !ok { restoreBase(failed: snapshot, original: original) }
        }
    }

    /// 提交失败：这次改过、之后也没有更新的提交再改过的字段，在基准里退回旧值。
    private func restoreBase(failed snapshot: PingTaskConfig, original: PingTaskConfig) {
        var base = self.original
        func restore<T: Equatable>(_ key: WritableKeyPath<PingTaskConfig, T>) {
            if snapshot[keyPath: key] != original[keyPath: key], base[keyPath: key] == snapshot[keyPath: key] {
                base[keyPath: key] = original[keyPath: key]
            }
        }
        restore(\.name); restore(\.clients); restore(\.defaultOn); restore(\.type); restore(\.target); restore(\.interval)
        self.original = base
    }

    /// 离开页面时交掉还没提交的改动，基准一样推进，回到这页再改回原值也认得出是改动。
    private func flush() {
        debounce?.cancel()
        guard !isAdding, didLoad, !didDelete else { return }
        let admin = self.admin
        let snapshot = task
        let original = self.original
        guard snapshot != original else { return }
        self.original = snapshot
        Task {
            let ok = await admin.saveTask(snapshot, original: original)
            if !ok { restoreBase(failed: snapshot, original: original) }
        }
    }

    private func add() {
        guard task.isValid, !isWorking else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await admin.addTask(task)
                dismiss()
            } catch is CancellationError {
                return
            } catch {
                toast = AdminModel.message(error)
            }
        }
    }

    private func delete() {
        guard case .edit(let id) = mode else { return }
        didDelete = true
        debounce?.cancel()
        admin.removeTask(id)
        dismiss()
    }
}
