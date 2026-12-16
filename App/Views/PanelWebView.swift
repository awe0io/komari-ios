import SwiftUI
import UIKit
import WebKit
import KomariKit

// 在 App 里打开面板自己的网页：网页后台、插件自带的页面。
//
// - 登录态：账号密码、扫码绑定的面板直接带上 App 的会话 Cookie，打开就是登录好的；
//   Cookie 只放在内存里（不落盘），退出 App 就没了。API Key 添加的面板网页认不了 Key，要在网页里再登录一次。
// - 只有面板自己的页面留在 App 里，点了指向别的网站的链接交给系统浏览器。
// - 网页里点“退出登录”只清掉网页这边的 Cookie，不让面板删掉 App 自己在用的会话。
// - 网页能通过 `window.KomariApp` 调用一些原生能力：触感、拷贝、分享、关闭页面。只对面板自己的页面开放。
// - 网页铺满整屏，从系统的液态玻璃导航栏和底部工具栏下面透出来。

/// 要在 App 里打开的一个面板网页。
struct PanelWebLink: Hashable {
    var url: URL
    var title: String
}

/// 网页的状态，工具栏和标题跟着变。
@Observable
@MainActor
final class PanelWebState {
    var title = ""
    var progress = 0.0
    var isLoading = false
    var canGoBack = false
    var canGoForward = false
    var url: URL?
    var error: String?
    /// 顶部悬浮的说明（没登录、下载失败、已退出网页登录这些）
    var hint: WebHint?
    /// 网页请求分享的东西（文字、链接或下载好的文件）
    var sharing: SharedItems?
    /// 网页调用了 `KomariApp.close()`
    var closeRequested = false
    @ObservationIgnored weak var webView: WKWebView?

    func reload() {
        error = nil
        if webView?.url == nil, let url {
            webView?.load(URLRequest(url: url))
        } else {
            webView?.reload()
        }
    }
}

struct WebHint: Equatable {
    var symbol: String
    var message: String
}

/// 能放进 `.sheet(item:)` 的分享内容。
struct SharedItems: Identifiable {
    let id = UUID()
    var items: [Any]
    /// 下载来的文件，分享面板关掉后删掉
    var file: URL? = nil
}

private struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - 登录态

/// 每个面板一份只在内存里的网页数据（Cookie、缓存），App 退出就清掉。
@MainActor
enum PanelWebSession {
    static let cookieName = "session_token"
    private static var stores: [UUID: WKWebsiteDataStore] = [:]
    /// 按面板地址编译好的拦截规则。
    private static var rules: [String: WKContentRuleList] = [:]

    /// Cookie 不分端口：同一台主机上别的端口的服务也会收到面板的会话 Cookie。
    /// 页面跳转和框已经在导航策略里拦了，图片、脚本、fetch 这些子资源请求只能靠内容规则拦：
    /// 先拦下这台主机的所有请求，再放行面板自己的协议和端口。
    static func blockingRules(for panel: URL) -> WKContentRuleList? {
        rules[panel.absoluteString]
    }

    private static func compileRules(for panel: URL) async {
        let key = panel.absoluteString
        guard rules[key] == nil, let json = PanelWeb.sameHostBlockingRules(panel) else { return }
        let identifier = "komari-same-host-\(abs(key.hashValue))"
        if let list = try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: identifier, encodedContentRuleList: json) {
            rules[key] = list
        }
    }

    /// 面板地址、登录方式、密钥变了或者删了面板：丢掉旧的网页数据，下次打开重新带登录态。
    static func forget(_ id: UUID) {
        stores[id] = nil
    }

    /// 准备好带登录态的网页数据。返回值表示网页那边是不是已经登录好了。
    static func prepare(_ dashboard: DashboardModel) async -> (WKWebsiteDataStore, signedIn: Bool) {
        let instance = dashboard.instance
        // 记下这次准备的是哪个连接：编译规则、续登期间别的窗口（iPad）可能改了面板地址，
        // 那时取到的会话是新面板的，不能种到旧地址的 Cookie 里
        let connection = dashboard.connection
        let store = stores[instance.id] ?? .nonPersistent()
        stores[instance.id] = store
        await compileRules(for: instance.url)
        var credential = Credential.none
        if !dashboard.isDemo {
            credential = await dashboard.authorizedClient(connection: connection).credential
        }
        guard connection == dashboard.connection else { return (store, false) }
        guard case .session(let token) = credential, let host = instance.url.host else {
            // 没有 App 的会话（比如 API Key 面板）：网页里自己登录的留着。
            // 换地址、换登录方式、换密钥时整份网页数据已经由 forget 丢掉了
            return (store, false)
        }
        // 和面板登录时发的 Cookie 一样：整站有效、脚本读不到、不跟着别的网站的请求走
        var properties: [HTTPCookiePropertyKey: Any] = [
            .domain: host,
            .path: "/",
            .name: cookieName,
            .value: token,
            HTTPCookiePropertyKey("HttpOnly"): "TRUE",
            .sameSitePolicy: HTTPCookieStringPolicy.sameSiteLax.rawValue,
        ]
        if instance.url.scheme?.lowercased() == "https" {
            properties[.secure] = "TRUE"
        }
        if let cookie = HTTPCookie(properties: properties) {
            await store.httpCookieStore.setCookie(cookie)
        }
        return (store, true)
    }

    /// 删掉网页里这个面板的会话 Cookie（App 自己的会话不动）。
    static func clearSession(in store: WKWebsiteDataStore, panel: URL) async {
        guard let host = panel.host?.lowercased() else { return }
        let cookies = await store.httpCookieStore.allCookies()
        for cookie in cookies where cookie.name == cookieName {
            let domain = cookie.domain.lowercased()
            if domain == host || domain == "." + host || domain == "[\(host)]" {
                await store.httpCookieStore.deleteCookie(cookie)
            }
        }
    }
}

// MARK: - 页面

struct PanelWebView: View {
    let dashboard: DashboardModel
    let link: PanelWebLink

    @Environment(\.dismiss) private var dismiss
    @State private var state = PanelWebState()
    @State private var store: WKWebsiteDataStore?

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            if let store {
                PanelWebContainer(link: link, panel: dashboard.instance.url, store: store, state: state)
                    .ignoresSafeArea()
                    .opacity(state.error == nil ? 1 : 0)
            }
            if let error = state.error {
                ContentUnavailableView {
                    Label("打不开这个页面", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("重试") { state.reload() }
                        .glassButton()
                }
            }
        }
        .overlay(alignment: .top) {
            if state.isLoading {
                ProgressView(value: max(state.progress, 0.05))
                    .progressViewStyle(.linear)
                    .tint(Palette.accent)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .top) {
            if let hint = state.hint {
                GlassHint(symbol: hint.symbol, message: hint.message) { state.hint = nil }
            }
        }
        .motion(Motion.standard, value: state.isLoading)
        .motion(Motion.spring, value: state.hint)
        .navigationTitle(state.title.isEmpty ? link.title : state.title)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(WebToolbar(state: state))
        // 例外：底部有自己的工具栏，底栏要真的收起来（透明的底栏还占着位置，工具栏会浮在半空）
        .toolbar(.hidden, for: .tabBar)
        .sheet(item: $state.sharing) { shared in
            ActivitySheet(items: shared.items)
                // 下载的文件分享完就删，别留在手机上
                .onDisappear { Downloads.discard(shared.file) }
                .presentationDetents([.medium, .large])
        }
        .onChange(of: state.closeRequested) { _, close in
            if close { dismiss() }
        }
        .task {
            guard store == nil else { return }
            state.url = link.url
            let (prepared, signedIn) = await PanelWebSession.prepare(dashboard)
            store = prepared
            if !signedIn {
                state.hint = WebHint(symbol: "person.badge.key", message: dashboard.instance.auth == .apiKey
                    ? "这个面板是用 API Key 添加的，网页后台要再登录一次。"
                    : "还没登录面板，网页里要先登录。")
            }
        }
    }
}

/// 底部工具栏：后退、前进一组，刷新、分享一组。iOS 26 上是系统的液态玻璃，两组分开成两颗胶囊。
private struct WebToolbar: ViewModifier {
    let state: PanelWebState

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.toolbar {
                ToolbarItemGroup(placement: .bottomBar) { navigation }
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItemGroup(placement: .bottomBar) { actions }
            }
        } else {
            legacy(content)
        }
        #else
        legacy(content)
        #endif
    }

    private func legacy(_ content: Content) -> some View {
        content.toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                navigation
                Spacer()
                actions
            }
        }
    }

    @ViewBuilder
    private var navigation: some View {
        Button {
            state.webView?.goBack()
        } label: {
            Image(systemName: "chevron.backward")
        }
        .disabled(!state.canGoBack)
        .accessibilityLabel("后退")

        Button {
            state.webView?.goForward()
        } label: {
            Image(systemName: "chevron.forward")
        }
        .disabled(!state.canGoForward)
        .accessibilityLabel("前进")
    }

    @ViewBuilder
    private var actions: some View {
        Button {
            if state.isLoading {
                state.webView?.stopLoading()
            } else {
                state.reload()
            }
        } label: {
            Image(systemName: state.isLoading ? "xmark" : "arrow.clockwise")
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(state.isLoading ? "停止加载" : "刷新")

        if let url = state.url {
            ShareLink(item: url) {
                Image(systemName: "square.and.arrow.up")
            }
            .accessibilityLabel("分享链接")
        }
    }
}

/// 悬浮的说明卡片（液态玻璃），点一下或过 6 秒消失。
struct GlassHint: View {
    var symbol: String
    var message: String
    var onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(Palette.accent)
            Text(message)
                .font(Typo.secondaryBody)
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .floatingGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: false)
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .contentShape(Rectangle())
        .onTapGesture(perform: onDismiss)
        .task(id: message) {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            onDismiss()
        }
        .transition(.dropDown)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("点一下关闭")
    }
}

// MARK: - WKWebView

private struct PanelWebContainer: UIViewRepresentable {
    let link: PanelWebLink
    let panel: URL
    let store: WKWebsiteDataStore
    let state: PanelWebState

    func makeCoordinator() -> PanelWebCoordinator {
        PanelWebCoordinator(panel: panel, store: store, state: state)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        configuration.allowsInlineMediaPlayback = true
        configuration.applicationNameForUserAgent = "Mobile/15E148 Safari/604.1 KomariApp/\(Bundle.main.shortVersion)"
        let controller = WKUserContentController()
        // 面板页面里嵌的面板自己的 iframe 也要用；脚本里再按来源过滤，别的网站拿不到
        controller.addUserScript(WKUserScript(source: KomariAppBridge.script(panel: panel), injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false))
        controller.add(WeakScriptHandler(context.coordinator), name: KomariAppBridge.name)
        if let rules = PanelWebSession.blockingRules(for: panel) { controller.add(rules) }
        configuration.userContentController = controller

        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .automatic
        #if DEBUG
        if #available(iOS 16.4, *) { web.isInspectable = true }
        #endif
        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator, action: #selector(PanelWebCoordinator.pullToRefresh(_:)), for: .valueChanged)
        web.scrollView.refreshControl = refresh

        context.coordinator.attach(web)
        web.load(URLRequest(url: link.url))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: PanelWebCoordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: KomariAppBridge.name)
        coordinator.detach()
    }
}

/// `WKUserContentController` 会强引用消息处理者，中间隔一层弱引用，页面关掉时协调者能正常释放。
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

/// 网页里的 `window.KomariApp`。
enum KomariAppBridge {
    static let name = "komariApp"

    static func script(panel: URL) -> String {
        """
        (function () {
          if (window.KomariApp) return;
          if (location.origin !== "\(PanelWeb.origin(panel))") return;
          var logout = new URL("\(PanelWeb.url(panel, path: "/api/logout").absoluteString)");
          function isLogout(input) {
            try {
              var target = new URL(input && input.url ? input.url : String(input), location.href);
              return target.origin === logout.origin && target.pathname.replace(/\\/+$/, "") === logout.pathname;
            } catch (e) { return false; }
          }
          var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(name);
          if (!handler) return;
          function post(action, payload) {
            var body = payload || {};
            body.action = action;
            handler.postMessage(body);
          }
          window.KomariApp = Object.freeze({
            platform: "ios",
            version: "\(Bundle.main.shortVersion)",
            haptic: function (style) { post("haptic", { style: String(style || "success") }); },
            copy: function (text) { post("copy", { text: String(text == null ? "" : text) }); },
            share: function (text) { post("share", { text: String(text == null ? "" : text) }); },
            close: function () { post("close"); }
          });
          // 网页里点“退出登录”时只退网页这边：面板的退出接口会删掉 App 正在用的会话
          var quiet = "data:application/json,%7B%22status%22%3A%22success%22%7D";
          if (window.fetch) {
            var fetchOriginal = window.fetch;
            window.fetch = function (input, init) {
              if (isLogout(input)) { post("logout"); return fetchOriginal.call(this, quiet); }
              return fetchOriginal.apply(this, arguments);
            };
          }
          var openOriginal = XMLHttpRequest.prototype.open;
          XMLHttpRequest.prototype.open = function (method, url) {
            var args = Array.prototype.slice.call(arguments);
            if (isLogout(url)) { post("logout"); args[0] = "GET"; args[1] = quiet; }
            return openOriginal.apply(this, args);
          };
          document.documentElement.setAttribute("data-komari-app", "ios");
          window.dispatchEvent(new Event("komariappready"));
        })();
        """
    }
}

@MainActor
final class PanelWebCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKDownloadDelegate {
    private let panel: URL
    private let store: WKWebsiteDataStore
    private let state: PanelWebState
    private var observations: [NSKeyValueObservation] = []
    private var downloads: [ObjectIdentifier: URL] = [:]
    /// 进行中的下载：页面关掉时取消，临时文件一起删
    private var activeDownloads: [ObjectIdentifier: WKDownload] = [:]
    private var isDetached = false
    /// 弹着的网页对话框：页面关掉时按默认值回给网页
    private var openDialogs: [ObjectIdentifier: () -> Void] = [:]
    /// 上次网页进程崩了自动重载的时间：短时间里又崩就别再重载，免得一直闪
    private var lastCrashReload: Date?

    init(panel: URL, store: WKWebsiteDataStore, state: PanelWebState) {
        self.panel = panel
        self.store = store
        self.state = state
    }

    func attach(_ web: WKWebView) {
        state.webView = web
        observations = [
            web.observe(\.title) { [weak self] web, _ in
                MainActor.assumeIsolated { self?.state.title = web.title ?? "" }
            },
            web.observe(\.estimatedProgress) { [weak self] web, _ in
                MainActor.assumeIsolated { self?.state.progress = web.estimatedProgress }
            },
            web.observe(\.isLoading) { [weak self] web, _ in
                MainActor.assumeIsolated {
                    self?.state.isLoading = web.isLoading
                    if !web.isLoading { web.scrollView.refreshControl?.endRefreshing() }
                }
            },
            web.observe(\.canGoBack) { [weak self] web, _ in
                MainActor.assumeIsolated { self?.state.canGoBack = web.canGoBack }
            },
            web.observe(\.canGoForward) { [weak self] web, _ in
                MainActor.assumeIsolated { self?.state.canGoForward = web.canGoForward }
            },
            web.observe(\.url) { [weak self] web, _ in
                MainActor.assumeIsolated {
                    if let url = web.url { self?.state.url = url }
                }
            },
        ]
    }

    func detach() {
        observations.removeAll()
        state.webView = nil
        isDetached = true
        // 下载可能是备份（里面有所有 agent token）：页面关了就别留着
        for (id, download) in activeDownloads {
            download.cancel { _ in }
            Downloads.discard(downloads.removeValue(forKey: id))
        }
        activeDownloads.removeAll()
        let dialogs = Array(openDialogs.values)
        openDialogs.removeAll()
        for cancel in dialogs { cancel() }
    }

    @objc func pullToRefresh(_ control: UIRefreshControl) {
        state.reload()
    }

    private func isPanel(_ url: URL?) -> Bool {
        guard let url else { return false }
        return PanelWeb.isSameSite(url, as: panel)
    }

    /// 网页里的某个框是不是面板自己的（协议、主机、端口都一样）。
    private func isPanel(_ frame: WKFrameInfo) -> Bool {
        let origin = frame.securityOrigin
        return PanelWeb.isSameOrigin(scheme: origin.protocol, host: origin.host, port: origin.port, as: panel)
    }

    /// 交给系统打开：网页链接用浏览器，mailto:、tel: 用邮件、电话。别的协议（包括 komari: 这类）一律不开。
    private func openOutside(_ url: URL) {
        guard ["http", "https", "mailto", "tel"].contains(url.scheme?.lowercased() ?? "") else { return }
        UIApplication.shared.open(url)
    }

    /// 网页里退出登录：只删网页这边的 Cookie，再回到面板首页（和面板退出后跳转的一样）。
    private func signOutOfWeb() {
        Task {
            await PanelWebSession.clearSession(in: store, panel: panel)
            state.hint = WebHint(symbol: "rectangle.portrait.and.arrow.right",
                                 message: "已退出网页登录。App 里的登录不受影响。")
            state.webView?.load(URLRequest(url: PanelWeb.url(panel, path: "/")))
        }
    }

    // MARK: 导航

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        let scheme = url.scheme?.lowercased() ?? ""
        let isMain = action.targetFrame?.isMainFrame ?? true
        switch scheme {
        case "about":
            return .allow
        case "blob", "data":
            if action.shouldPerformDownload { return .download }
            // data: 网页不让占满整页（常被拿来伪装成登录页），嵌在框里的照常
            return scheme == "data" && isMain ? .cancel : .allow
        case "http", "https":
            break
        default:
            // mailto:、tel: 只在用户点了链接时交给系统；框里的、脚本自己跳的都不理
            if isMain, action.navigationType == .linkActivated { openOutside(url) }
            return .cancel
        }
        if isPanel(url) {
            if PanelWeb.isLogout(url, panel: panel) {
                if isMain { signOutOfWeb() }
                return .cancel
            }
            return action.shouldPerformDownload ? .download : .allow
        }
        if isMain {
            // 主页面要跳到别的网站：用户点的链接交给浏览器，脚本自己跳的、重定向的不跟
            if action.navigationType == .linkActivated { openOutside(url) }
            return .cancel
        }
        // 同一台主机上别的端口、协议的服务会收到面板的 Cookie（Cookie 不分端口），不嵌
        if PanelWeb.isSameHost(url, as: panel) { return .cancel }
        // 网页里嵌的别的网站（比如统计脚本的 iframe）照常加载
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let isAttachment = (response.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")?
            .trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment") == true
        guard !response.canShowMIMEType || isAttachment else { return .allow }
        // 只接面板自己的下载。嵌在页面里的第三方框不许借机弹出分享面板
        guard response.isForMainFrame || isPanel(response.response.url) else { return .cancel }
        return .download
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        state.error = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        state.error = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        show(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        show(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if let last = lastCrashReload, Date().timeIntervalSince(last) < 10 {
            state.error = "这个页面反复崩溃，可能占用内存太多。"
            return
        }
        lastCrashReload = Date()
        webView.reload()
    }

    private func show(_ error: Error) {
        let nsError = error as NSError
        // 自己取消的、转成下载的不算出错
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain", nsError.code == 102 { return }
        state.error = nsError.localizedDescription
        state.webView?.scrollView.refreshControl?.endRefreshing()
    }

    // MARK: 新窗口、弹框

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // target=_blank 和 window.open：面板自己的页面就在当前页打开，别的网站交给浏览器。
        // 只认面板自己页面发起的；退出登录、别的协议和上面导航的规矩一样
        guard isPanel(action.sourceFrame), let url = action.request.url else { return nil }
        if isPanel(url) {
            if PanelWeb.isLogout(url, panel: panel) {
                signOutOfWeb()
            } else {
                webView.load(action.request)
            }
        } else {
            openOutside(url)
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async {
        guard isPanel(frame) else { return }
        await runDialog(message: message, fallback: ()) { alert, finish in
            alert.addAction(UIAlertAction(title: "好", style: .cancel) { _ in finish(()) })
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async -> Bool {
        // 嵌进来的别的网站不能借 App 弹框
        guard isPanel(frame) else { return false }
        return await runDialog(message: message, fallback: false) { alert, finish in
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in finish(false) })
            alert.addAction(UIAlertAction(title: "好", style: .default) { _ in finish(true) })
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo) async -> String? {
        guard isPanel(frame) else { return nil }
        return await runDialog(message: prompt, fallback: nil) { alert, finish in
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in finish(nil) })
            alert.addAction(UIAlertAction(title: "好", style: .default) { [weak alert] _ in
                finish(alert?.textFields?.first?.text ?? "")
            })
        }
    }

    /// 弹一个网页要的对话框，保证只回一次：没弹出来、或者弹着的时候页面关了，都按 `fallback` 回给网页，
    /// 不然 WebKit 会一直等着这个回调（网页卡住、对象也放不掉）。
    private func runDialog<T>(message: String?, fallback: T,
                              build: (UIAlertController, @escaping (T) -> Void) -> Void) async -> T {
        guard !isDetached, let presenter = topController() else { return fallback }
        return await withCheckedContinuation { continuation in
            let once = OnceResume(continuation)
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            let id = ObjectIdentifier(alert)
            let finish: (T) -> Void = { [weak self] value in
                self?.openDialogs[id] = nil
                once.resume(value)
            }
            build(alert, finish)
            openDialogs[id] = { [weak alert] in
                alert?.presentingViewController?.dismiss(animated: false)
                finish(fallback)
            }
            presenter.present(alert, animated: true)
            // 没弹出来（页面正在切换之类）就别让网页干等
            DispatchQueue.main.async { [weak alert] in
                guard let alert, alert.presentingViewController == nil, !alert.isBeingPresented else { return }
                finish(fallback)
            }
        }
    }

    /// 能弹框的最上层页面。正在弹出、收起的时候弹不出来（弹了也不会回调，网页会一直卡着），按“取消”处理。
    private func topController() -> UIViewController? {
        guard let web = state.webView, web.window != nil else { return nil }
        var controller = web.window?.rootViewController
        while let presented = controller?.presentedViewController {
            if presented.isBeingDismissed { return nil }
            controller = presented
        }
        guard let controller, !controller.isBeingPresented, !controller.isBeingDismissed,
              controller.viewIfLoaded?.window != nil else { return nil }
        return controller
    }

    // MARK: 下载（备份、日志导出这类）

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        track(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        track(download)
    }

    private func track(_ download: WKDownload) {
        download.delegate = self
        guard !isDetached else {
            download.cancel { _ in }
            return
        }
        activeDownloads[ObjectIdentifier(download)] = download
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        // 每次下载单独一个文件夹，不会盖掉别的；文件名只取最后一段，带“../”的也跑不出这个文件夹
        guard let url = try? Downloads.destination(for: suggestedFilename) else { return nil }
        downloads[ObjectIdentifier(download)] = url
        return url
    }

    func downloadDidFinish(_ download: WKDownload) {
        activeDownloads.removeValue(forKey: ObjectIdentifier(download))
        guard let url = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        guard !isDetached else {
            Downloads.discard(url)
            return
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        state.sharing = SharedItems(items: [url], file: url)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        activeDownloads.removeValue(forKey: ObjectIdentifier(download))
        Downloads.discard(downloads.removeValue(forKey: ObjectIdentifier(download)))
        guard !isDetached else { return }
        // 页面本身还好好的，不盖成出错页，顶上提示一下
        state.hint = WebHint(symbol: "arrow.down.circle", message: "下载失败：\(error.localizedDescription)")
    }

    // MARK: window.KomariApp

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // 只听面板自己页面的：协议、主机、端口都要一样（同主机别的端口上的服务是另一个站）
        guard isPanel(message.frameInfo),
              let body = message.body as? [String: Any],
              let action = body["action"] as? String else { return }
        switch action {
        case "haptic":
            switch body["style"] as? String {
            case "warning": UINotificationFeedbackGenerator().notificationOccurred(.warning)
            case "error": UINotificationFeedbackGenerator().notificationOccurred(.error)
            case "selection": UISelectionFeedbackGenerator().selectionChanged()
            case "light": UIImpactFeedbackGenerator(style: .light).impactOccurred()
            default: UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        case "copy":
            guard let text = body["text"] as? String else { return }
            UIPasteboard.general.string = text
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        case "share":
            guard let text = body["text"] as? String, !text.isEmpty else { return }
            let item: Any = URL(string: text).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil } ?? text
            state.sharing = SharedItems(items: [item])
        case "close":
            state.closeRequested = true
        case "logout":
            signOutOfWeb()
        default:
            break
        }
    }
}

extension Bundle {
    var shortVersion: String {
        (infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0"
    }
}

/// 只能 resume 一次的 continuation 包装：按钮回调、页面关闭、没弹出来，谁先到算谁的。
private final class OnceResume<T> {
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: T) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}
