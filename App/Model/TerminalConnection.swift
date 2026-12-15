import Foundation
import KomariKit

/// 一条网页终端连接：WebSocket 收发字节，外加面板的几种控制消息。
///
/// 协议（和网页后台一样）：
/// - 输入用二进制帧发给面板，面板转给 agent 写进 PTY；
/// - 输出是二进制帧；
/// - 控制消息是 JSON 文本帧：`resize`（cols、rows）、`heartbeat`、`terminate`，面板会发 `assigned`、`ready`、`abort`、`terminate`。
///
/// 断线重连（面板 `web/api/terminal/control.go`）：`assigned` 带会话编号 `request_id`，任何一方意外掉线后面板把会话留 5 分钟，
/// 用同一个编号（加上同一个 `client_id`）重连就接回原来的 shell。`terminate` 是终态，收到就不再重连。
@MainActor
final class TerminalConnection {
    enum State: Equatable {
        case connecting
        case ready
        /// 结束了。带说明的是出错，nil 是正常退出
        case closed(String?)
    }

    private(set) var state: State = .connecting {
        didSet { if state != oldValue { onState?(state) } }
    }
    var onState: ((State) -> Void)?
    var onOutput: ((ArraySlice<UInt8>) -> Void)?

    /// 断线后接回原会话用：拿面板给的会话编号做一个新请求（会话可能续过期，所以每次现做）。
    var makeReattachRequest: ((_ requestID: String) async -> URLRequest?)?
    /// 这次打开终端的标识，重连时面板凭它认出是同一个“浏览器”。
    let clientID = UUID().uuidString

    private var task: URLSessionWebSocketTask?
    private var heartbeat: Task<Void, Never>?
    private var reattach: Task<Void, Never>?
    private var size: (cols: Int, rows: Int)?
    /// 面板 `assigned` 给的会话编号，有它才能断线重连。
    private var requestID: String?
    /// 当前这条连接是不是在接回原会话。
    private var isReattaching = false
    private var reattachAttempts = 0
    /// 还没连上（或断线重连中）时敲的键，连上再发：面板在 agent 就绪前收到的输入会直接丢掉。
    private var pendingInput = Data()

    private static let maxReattachAttempts = 3
    private static let maxPendingInput = 64 * 1024

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    deinit {
        reattach?.cancel()
        heartbeat?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
    }

    /// 开一个新终端。
    func connect(_ request: URLRequest) {
        requestID = nil
        reattachAttempts = 0
        pendingInput = Data()
        open(request, reattaching: false)
    }

    private func open(_ request: URLRequest, reattaching: Bool) {
        stop()
        isReattaching = reattaching
        state = .connecting
        let task = Self.session.webSocketTask(with: request)
        task.maximumMessageSize = 4 * 1024 * 1024
        self.task = task
        task.resume()
        receive(task)
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled else { return }
                self?.sendControl(["type": "heartbeat", "id": UUID().uuidString])
            }
        }
    }

    /// 演示模式：不连网，打一段示例输出。
    func playDemo(name: String) {
        stop()
        state = .ready
        let text = """
        Welcome to Ubuntu 24.04.1 LTS (GNU/Linux 6.8.0-49-generic x86_64)\r
        \r
        Last login: Tue Dec  9 09:38:12 2026 from 203.0.113.7\r
        root@\(name):~# uptime\r
         09:41:07 up 41 days,  3:12,  1 user,  load average: 0.12, 0.08, 0.05\r
        root@\(name):~# df -h /\r
        Filesystem      Size  Used Avail Use% Mounted on\r
        /dev/vda1        40G   23G   17G  58% /\r
        root@\(name):~# \u{1B}[32msystemctl status nginx\u{1B}[0m --no-pager | head -3\r
        \u{1B}[1;32m●\u{1B}[0m nginx.service - A high performance web server\r
             Loaded: loaded (/usr/lib/systemd/system/nginx.service; enabled)\r
             Active: \u{1B}[1;32mactive (running)\u{1B}[0m since Fri 2026-10-30 06:29:41 UTC\r
        root@\(name):~#
        """
        onOutput?(ArraySlice(Array(text.utf8)))
    }

    /// 用户敲的键。连上之前先攒着，连上再发。
    func send(_ bytes: ArraySlice<UInt8>) {
        switch state {
        case .ready:
            guard let task else { return }
            task.send(.data(Data(bytes))) { _ in }
        case .connecting:
            guard pendingInput.count + bytes.count <= Self.maxPendingInput else { return }
            pendingInput.append(contentsOf: bytes)
        case .closed:
            return
        }
    }

    func resize(cols: Int, rows: Int) {
        guard cols > 0, rows > 0 else { return }
        size = (cols, rows)
        if state == .ready {
            sendControl(["type": "resize", "cols": cols, "rows": rows])
        }
    }

    /// 主动结束：告诉面板关掉 shell，等这一帧发出去再断开（同步断开会把它截掉，远端 shell 要等超时才释放）。
    func close() {
        reattach?.cancel()
        reattach = nil
        requestID = nil
        pendingInput = Data()
        defer { state = .closed(nil) }
        guard let task else {
            stop()
            return
        }
        heartbeat?.cancel()
        heartbeat = nil
        // 先摘掉，收消息的循环就不会把随后的断开当成出错
        self.task = nil
        guard let text = Self.text(["type": "terminate"]) else {
            task.cancel(with: .normalClosure, reason: nil)
            return
        }
        task.send(.string(text)) { _ in
            task.cancel(with: .normalClosure, reason: nil)
        }
        // 网不好时发送回调可能迟迟不来，2 秒后无论如何断开
        Task {
            try? await Task.sleep(for: .seconds(2))
            task.cancel(with: .normalClosure, reason: nil)
        }
    }

    private func stop() {
        reattach?.cancel()
        reattach = nil
        heartbeat?.cancel()
        heartbeat = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
    }

    private func sendControl(_ payload: [String: Any]) {
        guard let task, let text = Self.text(payload) else { return }
        task.send(.string(text)) { _ in }
    }

    private static func text(_ payload: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func receive(_ task: URLSessionWebSocketTask) {
        Task { [weak self] in
            while true {
                do {
                    let message = try await task.receive()
                    guard let self, self.task === task else { return }
                    self.handle(message)
                } catch {
                    guard let self, self.task === task else { return }
                    self.fail(task: task, error: error)
                    return
                }
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        switch message {
        case .data(let data):
            becomeReady()
            onOutput?(ArraySlice(data))
        case .string(let text):
            if let control = Self.control(text) {
                switch control.type {
                case "assigned":
                    if let id = control.requestID, !id.isEmpty { requestID = id }
                case "ready":
                    becomeReady()
                case "abort":
                    // 服务器那头的 agent 掉线了，面板在等它回来，回来会再发 ready
                    if state == .ready { state = .connecting }
                case "terminate":
                    requestID = nil
                    pendingInput = Data()
                    stop()
                    state = .closed(nil)
                default:
                    break
                }
            } else {
                becomeReady()
                onOutput?(ArraySlice(Array(text.utf8)))
            }
        @unknown default:
            break
        }
    }

    private func becomeReady() {
        guard state == .connecting else { return }
        state = .ready
        isReattaching = false
        reattachAttempts = 0
        if let size { sendControl(["type": "resize", "cols": size.cols, "rows": size.rows]) }
        if !pendingInput.isEmpty, let task {
            task.send(.data(pendingInput)) { _ in }
            pendingInput = Data()
        }
    }

    private func fail(task: URLSessionWebSocketTask, error: Error) {
        let status = (task.response as? HTTPURLResponse)?.statusCode
        let closeCode = task.closeCode
        let wasReattaching = isReattaching
        // 握手成功后 response 就是 101，所以 101 或者已经 ready 都算“连上过”
        let established = state == .ready || status == 101
        stop()
        guard state != .closed(nil) else { return }
        if closeCode == .normalClosure {
            requestID = nil
            state = .closed(nil)
            return
        }
        if wasReattaching, !established, let status, [400, 404, 409].contains(status) {
            requestID = nil
            state = .closed("这个终端会话已经结束了，点“重新连接”开一个新的。")
            return
        }
        if established || wasReattaching {
            if let requestID, reattachAttempts < Self.maxReattachAttempts, makeReattachRequest != nil {
                scheduleReattach(requestID)
            } else {
                state = .closed("连接断开了")
            }
            return
        }
        switch status {
        case 401, 403:
            state = .closed("没有权限打开终端。两步验证码不对，或者 API Key 没有终端权限。")
        case 400, 404:
            state = .closed("面板找不到这台服务器，或者面板版本太旧，不支持网页终端。")
        case let code?:
            state = .closed("连接失败（HTTP \(code)）")
        case nil:
            state = .closed("连不上面板：\(error.localizedDescription)")
        }
    }

    /// 意外断线：等一会儿用同一个会话编号接回去，1、2、4 秒各试一次。
    private func scheduleReattach(_ requestID: String) {
        reattachAttempts += 1
        let delay = Double(1 << (reattachAttempts - 1))
        isReattaching = true
        state = .connecting
        reattach = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.state == .connecting else { return }
            let request = await self.makeReattachRequest?(requestID)
            guard !Task.isCancelled, self.state == .connecting else { return }
            guard let request else {
                self.state = .closed("连接断开了")
                return
            }
            self.reattach = nil
            self.open(request, reattaching: true)
        }
    }

    /// 是控制消息就返回它的 type（`assigned` 还带会话编号）。
    private static func control(_ text: String) -> (type: String, requestID: String?)? {
        guard text.first == "{",
              let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let type = object["type"] as? String, !type.isEmpty
        else { return nil }
        return (type, object["request_id"] as? String)
    }
}
