import SwiftUI
import UIKit
import WebKit
import KomariKit

// 在 App 里打开面板自己的网页：网页后台、插件自带的页面。
//
// - 登录态：账号密码、扫码绑定的面板直接带上 App 的会话 Cookie，打开就是登录好的；
//   Cookie 只放在内存里（不落盘），退出 App 就没了。API Key 添加的面板网页认不了 Key，要在网页里再登录一次。
// - 只有面板自己的页面留在 App 里，指向别的网站的链接交给系统浏览器。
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

/// 能放进 `.sheet(item:)` 的分享内容。
struct SharedItems: Identifiable {
    let id = UUID()
    var items: [Any]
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
    private static var stores: [UUID: WKWebsiteDataStore] = [:]

    /// 准备好带登录态的网页数据。返回值表示网页那边是不是已经登录好了。
    static func prepare(_ dashboard: DashboardModel) async -> (WKWebsiteDataStore, signedIn: Bool) {
        let instance = dashboard.instance
        let store = stores[instance.id] ?? .nonPersistent()
        stores[instance.id] = store
        var credential = Credential.none
        if !dashboard.isDemo {
            credential = await dashboard.authorizedClient().credential
        }
        guard case .session(let token) = credential, let host = instance.url.host else {
            return (store, false)
        }
        var properties: [HTTPCookiePropertyKey: Any] = [
            .domain: host,
            .path: "/",
            .name: "session_token",
            .value: token,
        ]
        if instance.url.scheme?.lowercased() == "https" {
            properties[.secure] = "TRUE"
        }
        if let cookie = HTTPCookie(properties: properties) {
            await store.httpCookieStore.setCookie(cookie)
        }
        return (store, true)
    }
}

// MARK: - 页面

struct PanelWebView: View {
    let dashboard: DashboardModel
    let link: PanelWebLink

    @Environment(\.dismiss) private var dismiss
    @State private var state = PanelWebState()
    @State private var store: WKWebsiteDataStore?
    @State private var hint: String?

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
            if let hint {
                GlassHint(symbol: "person.badge.key", message: hint) { self.hint = nil }
            }
        }
        .motion(Motion.standard, value: state.isLoading)
        .motion(Motion.spring, value: hint)
        .navigationTitle(state.title.isEmpty ? link.title : state.title)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(WebToolbar(state: state))
        .sheet(item: $state.sharing) { shared in
            ActivitySheet(items: shared.items)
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
                hint = dashboard.instance.auth == .apiKey
                    ? "这个面板是用 API Key 添加的，网页后台要再登录一次。"
                    : "还没登录面板，网页里要先登录。"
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
        .floatingGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
        PanelWebCoordinator(panel: panel, state: state)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        configuration.allowsInlineMediaPlayback = true
        configuration.applicationNameForUserAgent = "Mobile/15E148 Safari/604.1 KomariApp/\(Bundle.main.shortVersion)"
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: KomariAppBridge.script, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false))
        controller.add(WeakScriptHandler(context.coordinator), name: KomariAppBridge.name)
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

    static var script: String {
        """
        (function () {
          if (window.KomariApp) return;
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
          document.documentElement.setAttribute("data-komari-app", "ios");
          window.dispatchEvent(new Event("komariappready"));
        })();
        """
    }
}

@MainActor
final class PanelWebCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKDownloadDelegate {
    private let panel: URL
    private let state: PanelWebState
    private var observations: [NSKeyValueObservation] = []
    private var downloads: [ObjectIdentifier: URL] = [:]

    init(panel: URL, state: PanelWebState) {
        self.panel = panel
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
    }

    @objc func pullToRefresh(_ control: UIRefreshControl) {
        state.reload()
    }

    private func isPanel(_ url: URL?) -> Bool {
        guard let url else { return false }
        return PanelWeb.isSameSite(url, as: panel)
    }

    private func openOutside(_ url: URL) {
        UIApplication.shared.open(url)
    }

    // MARK: 导航

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        let scheme = url.scheme?.lowercased() ?? ""
        if ["about", "blob", "data"].contains(scheme) { return .allow }
        guard scheme == "http" || scheme == "https" else {
            // mailto:、tel: 这些交给系统
            openOutside(url)
            return .cancel
        }
        // 网页里嵌的别的网站（比如统计脚本的 iframe）照常加载；只有主页面要跳到别的网站时才交给浏览器
        if action.targetFrame?.isMainFrame != false, !isPanel(url) {
            openOutside(url)
            return .cancel
        }
        if action.shouldPerformDownload { return .download }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if !response.canShowMIMEType { return .download }
        if let http = response.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased(),
           disposition.hasPrefix("attachment") {
            return .download
        }
        return .allow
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
        // target=_blank 和 window.open：面板自己的页面就在当前页打开，别的交给浏览器
        if let url = action.request.url {
            if isPanel(url) {
                webView.load(action.request)
            } else {
                openOutside(url)
            }
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async {
        await present(message: message, actions: [("好", .cancel, ())])
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await present(message: message, actions: [("取消", .cancel, false), ("好", .default, true)])
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo) async -> String? {
        guard let presenter = topController() else { return nil }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in continuation.resume(returning: nil) })
            alert.addAction(UIAlertAction(title: "好", style: .default) { _ in
                continuation.resume(returning: alert.textFields?.first?.text ?? "")
            })
            presenter.present(alert, animated: true)
        }
    }

    private func present<T>(message: String, actions: [(String, UIAlertAction.Style, T)]) async -> T {
        guard let presenter = topController() else { return actions[0].2 }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            for (title, style, value) in actions {
                alert.addAction(UIAlertAction(title: title, style: style) { _ in continuation.resume(returning: value) })
            }
            presenter.present(alert, animated: true)
        }
    }

    private func topController() -> UIViewController? {
        var controller = state.webView?.window?.rootViewController
        while let presented = controller?.presentedViewController { controller = presented }
        return controller
    }

    // MARK: 下载（备份、日志导出这类）

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("web-downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = suggestedFilename.isEmpty ? "download" : suggestedFilename
        let url = folder.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)
        downloads[ObjectIdentifier(download)] = url
        return url
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        state.sharing = SharedItems(items: [url])
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloads.removeValue(forKey: ObjectIdentifier(download))
        state.error = "下载失败：\(error.localizedDescription)"
    }

    // MARK: window.KomariApp

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // 只听面板自己页面的：协议、主机、端口都要一样（同主机别的端口上的服务是另一个站）
        let origin = message.frameInfo.securityOrigin
        var source = URLComponents()
        source.scheme = origin.protocol.lowercased()
        source.host = origin.host.lowercased()
        // WKSecurityOrigin 用 0 表示默认端口
        source.port = origin.port == 0 ? nil : origin.port
        guard let sourceURL = source.url, PanelWeb.isSameSite(sourceURL, as: panel),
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
            let item: Any = URL(string: text).flatMap { $0.scheme?.hasPrefix("http") == true ? $0 : nil } ?? text
            state.sharing = SharedItems(items: [item])
        case "close":
            state.closeRequested = true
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
