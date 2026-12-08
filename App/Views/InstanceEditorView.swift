import SwiftUI
import KomariKit

/// 添加或编辑一个面板。
///
/// 添加：填好后点“连接”，验证地址和登录信息都没问题才保存。
/// 编辑：改动在离开页面时自动保存；“测试连接”会立即验证并保存。
struct InstanceEditorView: View {
    enum Mode: Hashable {
        case add
        case edit(UUID)
    }

    let mode: Mode
    var allowsDelete = false

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var address = ""
    @State private var name = ""
    @State private var auth: AuthMode = .guest
    @State private var username = ""
    @State private var apiKey = ""
    @State private var password = ""
    @State private var twoFactor = ""

    @State private var isWorking = false
    @State private var toast: String?
    @State private var testResult: TestResult?
    @State private var didLoad = false
    @State private var didDelete = false
    @State private var scanning = false
    @State private var pairing: PairingLink?
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case address, name, apiKey, username, password, twoFactor
    }

    private enum TestResult: Equatable {
        case ok(String)
        case failed(String)
    }

    private var isAdding: Bool { mode == .add }

    var body: some View {
        Form {
            if isAdding || auth == .app {
                scanSection
            }

            Section {
                LabeledContent("地址") {
                    TextField("status.example.com", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                        .focused($focus, equals: .address)
                        .submitLabel(.next)
                        .onSubmit { focus = .name }
                }
                LabeledContent("名称") {
                    TextField("自动获取", text: $name)
                        .multilineTextAlignment(.trailing)
                        .focused($focus, equals: .name)
                        .submitLabel(.done)
                }
            } header: {
                if isAdding { Text("手动填写") }
            } footer: {
                Text("填打开面板网页时用的地址。没写 http:// 或 https:// 时会先试 https。")
            }

            Section {
                Picker("登录方式", selection: $auth) {
                    ForEach(authOptions) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.menu)

                switch auth {
                case .guest, .app:
                    EmptyView()
                case .apiKey:
                    LabeledContent("API Key") {
                        SecureField("必填", text: $apiKey)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .apiKey)
                    }
                case .password:
                    LabeledContent("用户名") {
                        TextField("必填", text: $username)
                            .multilineTextAlignment(.trailing)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .username)
                    }
                    LabeledContent("密码") {
                        SecureField("必填", text: $password)
                            .multilineTextAlignment(.trailing)
                            .textContentType(.password)
                            .focused($focus, equals: .password)
                    }
                    LabeledContent("两步验证码") {
                        TextField("没开启可不填", text: $twoFactor)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                            .focused($focus, equals: .twoFactor)
                    }
                }
            } header: {
                Text("登录")
            } footer: {
                Text(auth.footer)
            }

            if isAdding {
                Section {
                    Button(action: connect) {
                        Text("连接")
                    }
                    .buttonStyle(PrimaryButtonStyle(isWorking: isWorking))
                    .disabled(!canConnect || isWorking)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    Button(action: test) {
                        HStack {
                            Text(auth == .password && !twoFactor.isEmpty ? "重新登录" : "测试连接")
                                .foregroundStyle(Palette.accent)
                            Spacer()
                            testStatus
                        }
                    }
                    .disabled(isWorking || !canConnect)
                } footer: {
                    if case .failed(let message) = testResult {
                        Text(message).foregroundStyle(Palette.danger)
                    }
                }

                if allowsDelete {
                    Section {
                        Button("删除面板", role: .destructive) {
                            guard case .edit(let id) = mode else { return }
                            didDelete = true
                            app.remove(id)
                            dismiss()
                        }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(isAdding ? "添加面板" : "编辑面板")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isAdding {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            } else if !allowsDelete {
                // 从列表的“重新登录”提示打开时是单独的 Sheet，需要一个关闭按钮
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .overlay(alignment: .top) {
            if let toast {
                ErrorToast(message: toast) { self.toast = nil }
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.86), value: toast)
        .onAppear(perform: loadExisting)
        .onDisappear(perform: saveEdits)
        .onChange(of: auth) { testResult = nil }
        .fullScreenCover(isPresented: $scanning) {
            QRScannerView { value in
                scanning = false
                if let link = PairingLink(value) {
                    pairing = link
                } else {
                    toast = "这不是 Komari 的绑定二维码。请扫面板后台“绑定 App”页面上的二维码。"
                }
            }
        }
        .sheet(item: $pairing) { link in
            PairingView(link: link) {
                if isAdding { dismiss() } else { reloadAfterPairing() }
            }
        }
    }

    /// 最上面的“扫码添加”：装了插件的面板扫一下就好，不用填任何东西。
    private var scanSection: some View {
        Section {
            Button {
                focus = nil
                scanning = true
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Palette.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isAdding ? "扫码添加" : "重新扫码绑定")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Palette.text)
                        Text(isAdding ? "不用填地址和密码" : "绑定失效或换了地址时用")
                            .font(Typo.caption)
                            .foregroundStyle(Palette.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.tertiary)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } footer: {
            if isAdding {
                Text("先在面板后台装好插件“Komari App 扫码绑定”，打开它的“绑定 App”页面，扫上面的二维码。用 iPhone 相机直接扫也可以。")
            }
        }
    }

    /// 登录方式菜单：扫码绑定只能通过扫码得到，不能手动选。
    private var authOptions: [AuthMode] {
        AuthMode.allCases.filter { $0 != .app || auth == .app }
    }

    private func reloadAfterPairing() {
        guard case .edit(let id) = mode, let instance = app.instance(id) else { return }
        address = instance.url.absoluteString
        auth = instance.auth
        testResult = nil
    }

    @ViewBuilder
    private var testStatus: some View {
        if isWorking {
            ProgressView()
        } else {
            switch testResult {
            case .ok(let text)?:
                Label(text, systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .font(Typo.secondaryBody)
                    .foregroundStyle(Palette.success)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            case .failed?:
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(Palette.danger)
                    .accessibilityLabel("连接失败")
            case nil:
                EmptyView()
            }
        }
    }

    private var canConnect: Bool {
        guard !address.trimmed.isEmpty else { return false }
        switch auth {
        case .guest, .app: return true
        case .apiKey: return !apiKey.trimmed.isEmpty
        case .password: return !username.trimmed.isEmpty && !password.isEmpty
        }
    }

    // MARK: - 读取和保存

    private func loadExisting() {
        guard !didLoad else { return }
        didLoad = true
        guard case .edit(let id) = mode, let instance = app.instance(id) else {
            // 演示模式截图时不弹键盘
            if !app.isDemo { focus = .address }
            return
        }
        address = instance.url.absoluteString
        name = instance.name
        auth = instance.auth
        username = instance.username
        apiKey = instance.secret(.apiKey) ?? ""
        password = instance.secret(.password) ?? ""
        if case .twoFactorRequired? = app.dashboard(for: instance).authIssue {
            focus = .twoFactor
        }
    }

    /// 编辑模式离开页面时补存。地址只做本地整理，不联网验证。
    private func saveEdits() {
        guard case .edit(let id) = mode, !didDelete, var instance = app.instance(id) else { return }
        let original = instance

        let trimmedName = name.trimmed
        if !trimmedName.isEmpty { instance.name = trimmedName }
        let candidates = KomariAddress.candidates(from: address)
        if let url = candidates.first(where: { $0.scheme == instance.url.scheme }) ?? candidates.first {
            instance.url = url
        }
        instance.auth = auth
        instance.username = username.trimmed

        var secretsChanged = false
        if auth == .apiKey, apiKey.trimmed != (instance.secret(.apiKey) ?? "") {
            instance.setSecret(apiKey.trimmed, .apiKey)
            secretsChanged = true
        }
        if auth == .password {
            let passwordChanged = password != (instance.secret(.password) ?? "")
            if passwordChanged || instance.username != original.username || instance.url != original.url {
                instance.setSecret(password, .password)
                instance.setSecret(nil, .session)
                secretsChanged = true
            }
        }

        app.update(instance)
        if secretsChanged {
            app.dashboard(for: instance).credentialsChanged()
        }
    }

    // MARK: - 联网操作

    private func connect() {
        focus = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let (url, _) = try await KomariClient.probe(address)
                let verified = try await verify(url: url)
                var instance = Instance(name: "", url: url, auth: auth, username: username.trimmed)
                instance.name = name.trimmed.isEmpty ? defaultName(url: url, settings: verified.settings) : name.trimmed
                for (kind, value) in verified.secrets {
                    instance.setSecret(value, kind)
                }
                app.add(instance)
                dismiss()
            } catch is CancellationError {
                return
            } catch {
                show(error)
            }
        }
    }

    private func test() {
        guard case .edit(let id) = mode, let existing = app.instance(id) else { return }
        focus = nil
        isWorking = true
        testResult = nil
        Task {
            defer { isWorking = false }
            do {
                let (url, version) = try await KomariClient.probe(address)
                let verified = try await verify(url: url)
                var instance = existing
                instance.url = url
                instance.auth = auth
                instance.username = username.trimmed
                if !name.trimmed.isEmpty { instance.name = name.trimmed }
                for (kind, value) in verified.secrets {
                    instance.setSecret(value, kind)
                }
                app.update(instance)
                app.dashboard(for: instance).credentialsChanged()
                address = url.absoluteString
                password = instance.secret(.password) ?? password
                twoFactor = ""

                var text = "Komari \(version.version ?? "")"
                if verified.me.isLoggedIn, auth != .guest { text += " · 已登录" }
                testResult = .ok(text)
            } catch is CancellationError {
                return
            } catch {
                testResult = .failed(message(for: error))
                if case KomariError.twoFactorRequired = error { focus = .twoFactor }
            }
        }
    }

    /// 验证登录信息，返回要存进钥匙串的密钥。
    private func verify(url: URL) async throws -> (secrets: [SecretKind: String], me: Me, settings: PublicSettings?) {
        var secrets: [SecretKind: String] = [:]
        let credential: Credential
        switch auth {
        case .guest:
            credential = .none
        case .app:
            // 扫码绑定的会话已经在钥匙串里，只验证地址和会话还有效
            guard case .edit(let id) = mode, let token = app.instance(id)?.secret(.session) else {
                throw KomariError.unauthorized("请重新扫码绑定")
            }
            credential = .session(token)
        case .apiKey:
            let key = apiKey.trimmed
            credential = .apiKey(key)
            secrets[.apiKey] = key
        case .password:
            let token = try await KomariClient.login(
                baseURL: url,
                username: username.trimmed,
                password: password,
                twoFactorCode: twoFactor
            )
            credential = .session(token)
            secrets[.password] = password
            secrets[.session] = token
        }

        let client = KomariClient(baseURL: url, credential: credential)
        let me = try await client.me()
        if auth == .apiKey, !me.isLoggedIn {
            throw KomariError.unauthorized("API Key 不对")
        }
        if auth == .app, !me.isLoggedIn {
            throw KomariError.unauthorized("绑定已失效，请重新扫码")
        }
        _ = try await client.nodes()
        let settings = try? await client.publicSettings()
        return (secrets, me, settings)
    }

    private func defaultName(url: URL, settings: PublicSettings?) -> String {
        let site = settings?.sitename?.trimmed ?? ""
        // 没改过站点名的面板都叫 Komari，用地址区分更清楚
        if site.isEmpty || site == "Komari" { return KomariAddress.display(url) }
        return site
    }

    private func show(_ error: Error) {
        toast = message(for: error)
        if case KomariError.twoFactorRequired = error { focus = .twoFactor }
    }

    private func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
