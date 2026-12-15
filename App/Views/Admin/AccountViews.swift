import SwiftUI
import UIKit
import KomariKit

// 后台里的账号、主题和插件市场、备份分享。

// MARK: - 账号

struct AccountView: View {
    @Environment(AppModel.self) private var app
    let admin: AdminModel
    private var system: SystemModel { admin.system }

    @State private var editingName = false
    @State private var newName = ""
    @State private var savingName = false
    @State private var toast: String?
    @State private var savedName = 0

    var body: some View {
        List {
            Section {
                LabeledContent("用户名") {
                    if savingName {
                        ProgressView()
                    } else {
                        Text(system.me?.username ?? "—")
                    }
                }
                Button("修改用户名") {
                    newName = system.me?.username ?? ""
                    editingName = true
                }
                .disabled(system.me?.uuid == nil || savingName)
                NavigationLink("修改密码") {
                    ChangePasswordView(admin: admin)
                        .secondaryPage()
                }
                .disabled(system.me?.uuid == nil)
            } footer: {
                if let error = system.meError {
                    Text(AdminModel.message(error))
                } else if system.me != nil, system.me?.uuid == nil {
                    Text("用 API Key 登录时不能改账号密码。")
                } else {
                    Text("改密码后，所有登录过面板的设备都要重新登录。")
                }
            }

            Section {
                LabeledContent("两步验证", value: system.me?.hasTwoFactor == true ? "已开启" : "未开启")
            } footer: {
                Text("两步验证在网页后台开启或关闭。开启后，改密码、打开终端、执行命令都要输入验证码。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("账号")
        .navigationBarTitleDisplayMode(.inline)
        .task { await system.loadMe() }
        .refreshable { await system.loadMe() }
        .alert("修改用户名", isPresented: $editingName) {
            TextField("至少 3 个字符", text: $newName)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("修改") { Task { await saveName() } }
            Button("取消", role: .cancel) {}
        }
        .sensoryFeedback(.success, trigger: savedName)
        .overlay(alignment: .top) {
            if let toast {
                ErrorToast(message: toast) { self.toast = nil }
            }
        }
        .motion(Motion.spring, value: toast)
        .onAppear { if admin.isDemo { LaunchOptions.signalReady() } }
    }

    private func saveName() async {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != system.me?.username else { return }
        guard name.count >= 3 else {
            toast = "用户名至少要 3 个字符"
            return
        }
        savingName = true
        defer { savingName = false }
        switch await system.updateAccount(username: name) {
        case .done:
            savedName += 1
            // 用账号密码登录的，本机保存的用户名也跟着改，下次自动登录才不会失败
            var instance = admin.dashboard.instance
            if instance.auth == .password {
                instance.username = name
                app.update(instance)
            }
        case .needsCode:
            toast = "要先输入两步验证码"
        case .failed(let message):
            toast = "没能修改用户名：\(message)"
        }
    }
}

struct ChangePasswordView: View {
    @Environment(\.dismiss) private var dismiss
    let admin: AdminModel
    private var system: SystemModel { admin.system }

    @State private var password = ""
    @State private var confirm = ""
    @State private var code = ""
    @State private var needsCode = false
    @State private var isSaving = false
    @State private var toast: String?
    @State private var finished: String?
    @FocusState private var focus: Field?

    private enum Field { case password, confirm, code }

    private var problem: String? {
        if password.isEmpty { return nil }
        if password.count < 6 { return "至少 6 个字符" }
        if !confirm.isEmpty, confirm != password { return "两次输入的不一样" }
        return nil
    }

    private var canSave: Bool {
        password.count >= 6 && confirm == password && (!showsCode || code.count >= 6) && !isSaving
    }

    private var showsCode: Bool { needsCode || system.me?.hasTwoFactor == true }

    var body: some View {
        List {
            Section {
                SecureField("新密码", text: $password)
                    .textContentType(.newPassword)
                    .focused($focus, equals: .password)
                    .submitLabel(.next)
                    .onSubmit { focus = .confirm }
                SecureField("再输一次", text: $confirm)
                    .textContentType(.newPassword)
                    .focused($focus, equals: .confirm)
                    .submitLabel(showsCode ? .next : .done)
                    .onSubmit { focus = showsCode ? .code : nil }
            } footer: {
                Text(problem ?? "至少 6 个字符。")
                    .foregroundStyle(problem == nil ? Palette.secondary : Palette.dangerText)
            }

            if showsCode {
                Section {
                    TextField("6 位验证码", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .focused($focus, equals: .code)
                } header: {
                    Text("两步验证")
                }
            }

            Section {
                Button("修改密码") { Task { await save() } }
                    .buttonStyle(PrimaryButtonStyle(isWorking: isSaving))
                    .disabled(!canSave)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } footer: {
                Text(footer)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("修改密码")
        .navigationBarTitleDisplayMode(.inline)
        .motion(Motion.standard, value: showsCode)
        .task { if system.me == nil { await system.loadMe() } }
        .onAppear { focus = .password }
        .alert("密码已修改", isPresented: finishedBinding) {
            Button("好") { dismiss() }
        } message: {
            Text(finished ?? "")
        }
        .overlay(alignment: .top) {
            if let toast {
                ErrorToast(message: toast) { self.toast = nil }
            }
        }
        .motion(Motion.spring, value: toast)
    }

    private var footer: String {
        switch admin.dashboard.instance.auth {
        case .password: "所有设备都会退出登录。这台手机会用新密码自动重新登录。"
        case .app: "所有设备都会退出登录，包括这台手机的扫码绑定；改完要在网页后台重新扫码。"
        case .apiKey: "所有设备都会退出登录。API Key 不受影响。"
        }
    }

    private var finishedBinding: Binding<Bool> {
        Binding(get: { finished != nil }, set: { if !$0 { finished = nil } })
    }

    private func save() async {
        focus = nil
        isSaving = true
        defer { isSaving = false }
        switch await system.updateAccount(password: password, code: showsCode ? code : nil) {
        case .done:
            let instance = admin.dashboard.instance
            // 内嵌网页后台里还是旧会话的 Cookie，已经失效了
            PanelWebSession.forget(instance.id)
            switch instance.auth {
            case .password:
                // 换上新密码，旧会话已经失效，下次请求时自动重新登录
                instance.setSecret(password, .password)
                instance.setSecret(nil, .session)
                finished = "其他设备都要用新密码重新登录。"
            case .app:
                // 绑定的会话也失效了：丢掉它，首页下一轮就会提示重新扫码
                instance.setSecret(nil, .session)
                finished = "这台手机的扫码绑定也失效了，请在网页后台重新扫码。"
            case .apiKey:
                finished = "其他设备都要用新密码重新登录。"
            }
        case .needsCode:
            withMotion { needsCode = true }
            focus = .code
            toast = "账号开了两步验证，请输入验证码"
        case .failed(let message):
            toast = "没能修改密码：\(message)"
        }
    }
}

// MARK: - 市场

struct MarketView: View {
    let system: SystemModel
    let kind: SystemModel.MarketKind

    @State private var query = ""

    private var items: [MarketItem]? {
        guard let all = system.market(kind) else { return nil }
        let keyword = query.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else { return all }
        return all.filter { item in
            [item.displayName, item.short, item.description?.text, item.author?.text]
                .contains { $0?.localizedCaseInsensitiveContains(keyword) == true }
        }
    }

    var body: some View {
        Group {
            if let items {
                List {
                    if items.isEmpty {
                        ContentUnavailableView.search(text: query)
                            .listRowBackground(Color.clear)
                    } else {
                        Section {
                            ForEach(items) { item in
                                MarketRow(item: item,
                                          isInstalled: system.isInstalled(item, kind: kind),
                                          isInstalling: system.installing.contains(item.id)) {
                                    Task { await system.install(item, kind: kind) }
                                }
                            }
                        } footer: {
                            Text(kind == .theme
                                 ? "装好后在“站点和主题”里切换。市场源在网页后台管理。"
                                 : "装好后默认停用，在“插件”里打开。市场源在网页后台管理。")
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .searchable(text: $query, prompt: kind == .theme ? "搜索主题" : "搜索插件")
            } else if let error = system.marketError {
                AdminLoadFailed(error: error) { Task { await system.loadMarket(kind) } }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(kind == .theme ? "主题市场" : "插件市场")
        .navigationBarTitleDisplayMode(.inline)
        .task { await system.loadMarket(kind) }
        .refreshable { await system.loadMarket(kind, refresh: true) }
        .systemToast(system)
        .onAppear { if system.isDemo { LaunchOptions.signalReady() } }
    }
}

private struct MarketRow: View {
    var item: MarketItem
    var isInstalled: Bool
    var isInstalling: Bool
    var install: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.displayName)
                    .foregroundStyle(Palette.text)
                if let description = item.description?.text, !description.isEmpty {
                    Text(description)
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(2)
                }
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Palette.tertiary)
                }
            }
            Spacer(minLength: 8)
            if isInstalling {
                ProgressView()
            } else if isInstalled {
                Text("已安装")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
            } else if item.installable {
                Button("安装", action: install)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
        .motion(Motion.quick, value: isInstalled)
        .sensoryFeedback(.success, trigger: isInstalled) { _, new in new }
    }

    private var subtitle: String {
        [item.author?.text, item.version.map { "v\($0)" }, item.sourceName]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

// MARK: - 分享

/// 系统分享面板：存到“文件”、隔空投送、发给别的 App。
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// 能放进 `.sheet(item:)` 的本地文件。
struct SharedFile: Identifiable {
    let url: URL
    var id: String { url.path }
}
