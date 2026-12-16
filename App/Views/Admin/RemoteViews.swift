import SwiftUI
import UIKit
import QuickLook
import UniformTypeIdentifiers
import KomariKit

// 远程管理：网页终端和文件管理。

/// 从后台的“终端”“文件”进来时先选一台服务器。
enum RemoteTool: Hashable {
    case terminal
    case files

    var title: String {
        switch self {
        case .terminal: "终端"
        case .files: "文件"
        }
    }
}

struct RemoteServerPicker: View {
    let admin: AdminModel
    let tool: RemoteTool

    var body: some View {
        List {
            Section {
                ForEach(admin.clients) { client in
                    let online = admin.dashboard.statuses[client.uuid]?.isOnline == true
                    NavigationLink(value: tool == .terminal ? AdminRoute.terminal(client.uuid) : AdminRoute.files(client.uuid)) {
                        HStack(spacing: 10) {
                            Text(client.region?.isEmpty == false ? client.region! : "🏳️")
                                .accessibilityHidden(true)
                            Text(client.displayName)
                                .foregroundStyle(online ? Palette.text : Palette.secondary)
                            Spacer(minLength: 8)
                            if !online {
                                Text("离线")
                                    .font(.footnote)
                                    .foregroundStyle(Palette.secondary)
                            }
                        }
                    }
                    .disabled(!online)
                }
            } footer: {
                Text(tool == .terminal
                     ? "以 agent 的身份登录（一般是 root）。离线的服务器连不上。"
                     : "浏览、上传、下载服务器上的文件。离线的服务器打不开。")
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if admin.clients.isEmpty {
                if !admin.hasLoaded {
                    ProgressView()
                } else if let error = admin.loadError {
                    AdminLoadFailed(error: error) { Task { await admin.load() } }
                } else {
                    ContentUnavailableView {
                        Label("还没有服务器", systemImage: "server.rack")
                    } description: {
                        Text("先在“服务器”里添加一台，装好 agent 后就能用了。")
                    }
                }
            }
        }
        .navigationTitle(tool.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await admin.loadIfNeeded() }
    }
}

// MARK: - 终端

struct TerminalScreen: View {
    let admin: AdminModel
    let uuid: String
    /// 全屏打开时给一个“完成”按钮
    var onClose: (() -> Void)? = nil

    @State private var connection = TerminalConnection()
    @State private var state: TerminalConnection.State = .connecting
    @State private var askingCode = false
    @State private var code = ""
    /// 页面还在不在。登录、查两步验证都要等网络，期间用户可能已经关掉了终端，回来就不能再连
    @State private var isActive = false
    @Namespace private var glass

    private var name: String {
        admin.client(uuid)?.displayName ?? admin.dashboard.node(uuid)?.displayName ?? "终端"
    }

    var body: some View {
        TerminalSurface(connection: connection)
            .background(Color.black)
            .overlay { overlay }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                if let onClose {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("完成") {
                            connection.close()
                            onClose()
                        }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    if state == .ready {
                        Button("断开", role: .destructive) { connection.close() }
                    } else if case .closed = state {
                        Button("重新连接") { Task { await start() } }
                    }
                }
            }
            .alert("两步验证", isPresented: $askingCode) {
                TextField("6 位验证码", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                Button("连接") { Task { await start() } }
                Button("取消", role: .cancel) { state = .closed("要输入两步验证码才能打开终端。") }
            } message: {
                Text("账号开了两步验证，打开终端前要输入验证码。")
            }
            .task {
                isActive = true
                connection.onState = { state = $0 }
                // 意外断线时接回原来的 shell：会话可能续过期，每次重新拿一次带登录状态的客户端
                connection.makeReattachRequest = { [admin, uuid, clientID = connection.clientID] requestID in
                    let api = await admin.dashboard.authorizedClient()
                    return api.terminalRequest(uuid, clientID: clientID, requestID: requestID)
                }
                await start()
            }
            .onAppear { isActive = true }
            .onDisappear {
                isActive = false
                connection.close()
            }
            .motion(Motion.standard, value: state)
            .sensoryFeedback(.success, trigger: state == .ready) { _, ready in ready }
    }

    /// 连接状态浮在终端上面：一块液态玻璃，从“正在连接”的小胶囊变形成出错时的卡片，连上就收起。
    private var overlay: some View {
        GlassCluster(spacing: 20) {
            ZStack {
                switch state {
                case .connecting:
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(.white)
                        Text("正在连接…")
                            .font(Typo.secondaryBody)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .floatingGlass(in: Capsule(), interactive: false)
                    .glassMorphID("terminal-status", in: glass)
                    .transition(.opacity)
                case .closed(let message):
                    VStack(spacing: 14) {
                        Image(systemName: message == nil ? "terminal" : "exclamationmark.triangle")
                            .font(.system(size: 28))
                            .foregroundStyle(.white.opacity(0.7))
                        Text(message ?? "会话已结束")
                            .font(Typo.secondaryBody)
                            .foregroundStyle(.white.opacity(0.85))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        // 卡片本身是玻璃，里面的按钮用实色，不叠玻璃
                        Button("重新连接") { Task { await start() } }
                            .solidCapsuleButton()
                    }
                    .padding(.vertical, 24)
                    .padding(.horizontal, 28)
                    .frame(maxWidth: 320)
                    .floatingGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: false)
                    .glassMorphID("terminal-status", in: glass)
                    .transition(.opacity)
                case .ready:
                    EmptyView()
                }
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(isBlocking ? 0.55 : 0).allowsHitTesting(false))
        .environment(\.colorScheme, .dark)
    }

    /// 出错、断开时把后面的终端压暗一点，正在连接时不压。
    private var isBlocking: Bool {
        if case .closed = state { return true }
        return false
    }

    private func start() async {
        if admin.isDemo {
            // 等终端排好版、算出行列数再打字
            try? await Task.sleep(for: .seconds(0.5))
            connection.playDemo(name: "hongkong")
            if LaunchOptions.current.isDemo {
                try? await Task.sleep(for: .seconds(1))
                LaunchOptions.signalReady()
            }
            return
        }
        guard isActive else { return }
        state = .connecting
        let api = await admin.authorizedClient()
        let trimmed = code.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            let me = try? await api.me()
            guard isActive, !Task.isCancelled else { return }
            if me?.hasTwoFactor == true {
                askingCode = true
                return
            }
        }
        // 已经离开页面就别再开一个看不见的远程 shell
        guard isActive, !Task.isCancelled else { return }
        connection.connect(api.terminalRequest(uuid, twoFactorCode: trimmed.isEmpty ? nil : trimmed,
                                               clientID: connection.clientID))
        code = ""
    }
}

/// 终端视图（libghostty-vt）：负责画字、键盘和快捷键栏（Esc、Ctrl、Tab、方向键）。
private struct TerminalSurface: UIViewRepresentable {
    let connection: TerminalConnection

    func makeUIView(context: Context) -> GhosttyTerminalView {
        let view = GhosttyTerminalView(frame: .zero)
        view.onInput = { [weak connection] data in
            connection?.send(ArraySlice(Array(data)))
        }
        view.onResize = { [weak connection] cols, rows in
            connection?.resize(cols: cols, rows: rows)
        }
        connection.onOutput = { [weak view] bytes in
            view?.feed(bytes)
        }
        return view
    }

    func updateUIView(_ uiView: GhosttyTerminalView, context: Context) {}
}

// MARK: - 文件

/// 上传进度，给闭包里更新用。
@Observable
@MainActor
final class TransferProgress {
    var value: Double?
    var name = ""
}

/// 文件页的上级目录：路径和那一页的返回动作，标题菜单靠它一下跳回上级或根目录。
struct FolderStop {
    var path: String
    var dismiss: DismissAction
}

struct FileBrowserView: View {
    let admin: AdminModel
    let uuid: String
    var path = "/"
    /// 从根目录到上一级的每一页（Windows 的根目录列出各个盘，路径是 /C、/D）
    var ancestors: [FolderStop] = []

    /// 超过这个大小的文件，下载前先问一下，下载时显示进度、可以取消
    static let largeFile: Int64 = 20 * 1024 * 1024

    @Environment(\.dismiss) private var dismiss

    @State private var files: [RemoteFile]?
    @State private var error: String?
    @State private var opening: String?
    @State private var preview: URL?
    @State private var importing = false
    @State private var creatingFolder = false
    @State private var newName = ""
    @State private var renaming: RemoteFile?
    @State private var deleting: RemoteFile?
    @State private var toast: String?
    @State private var upload = TransferProgress()
    @State private var download = TransferProgress()
    @State private var downloading: Task<Void, Never>?
    @State private var confirmingDownload: RemoteFile?
    /// 页面还在不在：下载中离开了，下完的文件不能再交给一个看不见的预览（远程文件可能是私钥、配置）
    @State private var isVisible = false

    private var title: String { name(of: path) }

    private func name(of path: String) -> String {
        path == "/" ? (admin.client(uuid)?.displayName ?? "/") : (path as NSString).lastPathComponent
    }

    var body: some View {
        Group {
            if let files {
                list(files)
            } else if let error {
                ContentUnavailableView {
                    Label("打不开这个目录", systemImage: "folder.badge.questionmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("重试") { Task { await load() } }
                        .glassButton()
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarTitleMenu { pathMenu }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("上传文件", systemImage: "square.and.arrow.up") { importing = true }
                    Button("新建文件夹", systemImage: "folder.badge.plus") {
                        newName = ""
                        creatingFolder = true
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("上传或新建")
                .disabled(files == nil || upload.value != nil)
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .onAppear { isVisible = true }
        .onDisappear {
            isVisible = false
            downloading?.cancel()
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                Task { await uploadFile(url) }
            }
        }
        .quickLookPreview($preview)
        // 预览关掉就删：远程文件可能是私钥、配置
        .onChange(of: preview) { old, _ in Downloads.discard(old) }
        .alert("新建文件夹", isPresented: $creatingFolder) {
            TextField("名称", text: $newName)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("创建") { Task { await makeFolder() } }
            Button("取消", role: .cancel) {}
        }
        .alert("重命名", isPresented: renamingBinding, presenting: renaming) { file in
            TextField("名称", text: $newName)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("好") { Task { await rename(file) } }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("下载“\(confirmingDownload?.name ?? "")”？", isPresented: confirmingDownloadBinding,
                            titleVisibility: .visible, presenting: confirmingDownload) { file in
            Button("下载") { startDownload(file) }
        } message: { file in
            Text("文件有 \(KomariFormat.bytes(Double(file.size)))，下载完用预览打开。")
        }
        .confirmationDialog("删除“\(deleting?.name ?? "")”？", isPresented: deletingBinding, titleVisibility: .visible,
                            presenting: deleting) { file in
            Button("删除", role: .destructive) { Task { await delete(file) } }
        } message: { file in
            Text(file.isDir ? "文件夹和里面的所有东西都会从服务器上删掉，不能撤销。" : "文件会从服务器上删掉，不能撤销。")
        }
        .overlay(alignment: .top) {
            if let toast {
                ErrorToast(message: toast) { self.toast = nil }
            }
        }
        .motion(Motion.spring, value: toast)
        .motion(Motion.standard, value: upload.value == nil)
        .motion(Motion.standard, value: download.value == nil)
    }

    /// 点标题弹出的菜单：一下跳回任意一级上级目录，或者拷贝当前路径。
    @ViewBuilder
    private var pathMenu: some View {
        ForEach(Array(ancestors.enumerated()).reversed(), id: \.offset) { index, stop in
            Button(name(of: stop.path), systemImage: index == 0 ? "externaldrive" : "folder") {
                // 弹出这一级下面的那一页，后面的跟着一起退掉
                if index + 1 < ancestors.count {
                    ancestors[index + 1].dismiss()
                } else {
                    dismiss()
                }
            }
        }
        Button("复制路径", systemImage: "doc.on.doc") {
            UIPasteboard.general.string = path
        }
    }

    private func list(_ files: [RemoteFile]) -> some View {
        List {
            if let progress = upload.value {
                Section {
                    TransferRow(title: "正在上传 \(upload.name)", progress: progress)
                }
            }
            if let progress = download.value {
                Section {
                    TransferRow(title: "正在下载 \(download.name)", progress: progress) {
                        downloading?.cancel()
                    }
                }
            }

            Section {
                if files.isEmpty {
                    Text("空文件夹")
                        .foregroundStyle(Palette.secondary)
                }
                ForEach(files) { file in
                    row(file)
                        .swipeActions {
                            Button("删除", role: .destructive) { deleting = file }
                            Button("重命名") {
                                newName = file.name
                                renaming = file
                            }
                            .tint(Color(uiColor: .systemBlue))
                        }
                        .contextMenu { menu(for: file) }
                }
            } footer: {
                Text(path)
                    .font(.system(size: 13, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func row(_ file: RemoteFile) -> some View {
        if file.isDir {
            NavigationLink {
                FileBrowserView(admin: admin, uuid: uuid, path: file.path,
                                ancestors: ancestors + [FolderStop(path: path, dismiss: dismiss)])
                    .secondaryPage()
            } label: {
                FileRow(file: file, isBusy: false)
            }
        } else {
            Button {
                open(file)
            } label: {
                FileRow(file: file, isBusy: opening == file.path && download.value == nil)
            }
            .disabled(opening != nil)
        }
    }

    @ViewBuilder
    private func menu(for file: RemoteFile) -> some View {
        if !file.isDir {
            Button("打开", systemImage: "eye") { open(file) }
                .disabled(opening != nil)
        }
        Button("重命名", systemImage: "pencil") {
            newName = file.name
            renaming = file
        }
        Button("复制路径", systemImage: "doc.on.doc") {
            UIPasteboard.general.string = file.path
        }
        Button("删除", systemImage: "trash", role: .destructive) { deleting = file }
    }

    private var renamingBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var confirmingDownloadBinding: Binding<Bool> {
        Binding(get: { confirmingDownload != nil }, set: { if !$0 { confirmingDownload = nil } })
    }

    private var deletingBinding: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    // MARK: 操作

    private func load() async {
        if admin.isDemo {
            files = DemoData.files(at: path)
            if LaunchOptions.current.isDemo { LaunchOptions.signalReady() }
            return
        }
        do {
            files = try await admin.authorizedClient().listFiles(uuid, path: path)
            error = nil
        } catch is CancellationError {
            return
        } catch {
            if files == nil { self.error = AdminModel.message(error) } else { toast = AdminModel.message(error) }
        }
    }

    /// 下载到本机，用系统预览打开（预览里可以分享、存到“文件”）。大文件先问一下。
    private func open(_ file: RemoteFile) {
        guard opening == nil else { return }
        if file.size >= Self.largeFile {
            confirmingDownload = file
        } else {
            startDownload(file)
        }
    }

    private func startDownload(_ file: RemoteFile) {
        guard opening == nil else { return }
        opening = file.path
        downloading = Task { await fetch(file) }
    }

    private func fetch(_ file: RemoteFile) async {
        let progress = download
        let large = file.size >= Self.largeFile
        if large {
            progress.name = file.name
            progress.value = 0
        }
        defer {
            opening = nil
            downloading = nil
            progress.value = nil
        }
        if admin.isDemo {
            guard large else { return }
            for step in 1...20 {
                try? await Task.sleep(for: .seconds(0.1))
                if Task.isCancelled { return }
                progress.value = Double(step) / 20
            }
            return
        }
        do {
            let size = max(file.size, 1)
            let url = try await admin.authorizedClient().downloadFile(uuid, path: file.path) { received in
                guard large else { return }
                let fraction = min(Double(received) / Double(size), 1)
                // 回报来自网络线程，可能乱序到达：只往前走
                Task { @MainActor in
                    if let current = progress.value, fraction > current { progress.value = fraction }
                }
            }
            guard !Task.isCancelled, isVisible else {
                Downloads.discard(url)
                return
            }
            preview = url
        } catch is CancellationError {
            return
        } catch {
            toast = "没能下载“\(file.name)”：\(AdminModel.message(error))"
        }
    }

    /// 新建、重命名时能用的名字：不能是 `.`、`..`，不能带斜杠、反斜杠（会跑到别的目录去）。
    static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\")
    }

    private func makeFolder() async {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidName(name) else {
            if !name.isEmpty { toast = "名称不能是 . 或 ..，也不能带 / 和 \\。" }
            return
        }
        do {
            if !admin.isDemo {
                try await admin.authorizedClient().makeDirectory(uuid, path: RemoteFile.join(path, name))
            }
            await load()
        } catch {
            toast = "没能新建文件夹：\(AdminModel.message(error))"
        }
    }

    private func rename(_ file: RemoteFile) async {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != file.name else { return }
        guard Self.isValidName(name) else {
            if !name.isEmpty { toast = "名称不能是 . 或 ..，也不能带 / 和 \\。" }
            return
        }
        let destination = RemoteFile.join(RemoteFile.parent(of: file.path), name)
        do {
            if !admin.isDemo {
                try await admin.authorizedClient().moveFile(uuid, from: file.path, to: destination)
            }
            await load()
        } catch {
            toast = "没能重命名：\(AdminModel.message(error))"
        }
    }

    private func delete(_ file: RemoteFile) async {
        withMotion { files?.removeAll { $0.path == file.path } }
        do {
            if !admin.isDemo {
                try await admin.authorizedClient().deleteFile(uuid, path: file.path)
            }
        } catch {
            toast = "没能删除“\(file.name)”：\(AdminModel.message(error))"
            await load()
        }
    }

    private func uploadFile(_ picked: URL) async {
        let progress = upload
        progress.name = picked.lastPathComponent
        progress.value = 0
        defer { progress.value = nil }

        // 选来的文件可能在别的 App 的沙盒里，先拷一份到临时目录。
        // 大文件、云端文件拷起来很慢，放到后台线程，别卡住界面；拷完才放开访问权限
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let local = folder.appendingPathComponent(picked.lastPathComponent)
        let staged = await Task.detached(priority: .userInitiated) { () -> String? in
            let accessing = picked.startAccessingSecurityScopedResource()
            defer { if accessing { picked.stopAccessingSecurityScopedResource() } }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: picked, to: local)
                return nil
            } catch {
                return error.localizedDescription
            }
        }.value
        defer { try? FileManager.default.removeItem(at: folder) }
        if let staged {
            toast = "读不了这个文件：\(staged)"
            return
        }

        do {
            if admin.isDemo {
                for step in 1...10 {
                    try await Task.sleep(for: .seconds(0.1))
                    progress.value = Double(step) / 10
                }
            } else {
                try await admin.authorizedClient().uploadFile(
                    uuid, to: RemoteFile.join(path, picked.lastPathComponent), from: local
                ) { value in
                    Task { @MainActor in progress.value = value }
                }
            }
            await load()
        } catch is CancellationError {
            return
        } catch {
            toast = "没能上传：\(AdminModel.message(error))"
        }
    }
}

/// 上传、下载的进度：名字、百分比、细条；能取消的行尾带一个小的“取消”。
private struct TransferRow: View {
    var title: String
    var progress: Double
    var cancel: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Text(KomariFormat.percent(fraction: progress))
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
                if let cancel {
                    Button("取消", action: cancel)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            .font(Typo.secondaryBody)
            UsageBar(fraction: progress, tint: Palette.accent)
                .frame(height: 4)
        }
        .padding(.vertical, 4)
    }
}

private struct FileRow: View {
    var file: RemoteFile
    var isBusy: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .foregroundStyle(file.isDir ? Palette.accent : Palette.secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if isBusy {
                ProgressView()
            }
        }
        .contentShape(Rectangle())
    }

    private var symbol: String {
        if file.isDir { return "folder.fill" }
        if file.isSymlink { return "link" }
        switch (file.name as NSString).pathExtension.lowercased() {
        case "zip", "gz", "tgz", "xz", "bz2", "7z", "rar", "tar": return "doc.zipper"
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg": return "photo"
        case "sh", "py", "js", "ts", "go", "rs", "swift", "c", "cpp", "rb", "php": return "chevron.left.forwardslash.chevron.right"
        case "log", "txt", "md", "conf", "ini", "yml", "yaml", "json", "toml", "env": return "doc.text"
        default: return "doc"
        }
    }

    private var detail: String {
        var parts: [String] = []
        if !file.isDir { parts.append(KomariFormat.bytes(Double(file.size))) }
        if let date = file.modifiedAt, date.isMeaningful {
            parts.append(date.formatted(.relative(presentation: .named)))
        }
        if let mode = file.mode, !mode.isEmpty { parts.append(mode) }
        return parts.joined(separator: " · ")
    }
}
