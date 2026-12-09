import Foundation
import KomariKit

/// 一条网页终端连接：WebSocket 收发字节，外加面板的几种控制消息。
///
/// 协议（和网页后台一样）：
/// - 输入用二进制帧发给面板，面板转给 agent 写进 PTY；
/// - 输出是二进制帧；
/// - 控制消息是 JSON 文本帧：`resize`（cols、rows）、`heartbeat`、`terminate`，面板会发 `assigned`、`ready`、`terminate`。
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

    private var task: URLSessionWebSocketTask?
    private var heartbeat: Task<Void, Never>?
    private var size: (cols: Int, rows: Int)?

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    func connect(_ request: URLRequest) {
        stop()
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

    /// 用户敲的键。
    func send(_ bytes: ArraySlice<UInt8>) {
        guard let task, state != .closed(nil) else { return }
        task.send(.data(Data(bytes))) { _ in }
    }

    func resize(cols: Int, rows: Int) {
        guard cols > 0, rows > 0 else { return }
        size = (cols, rows)
        if state == .ready {
            sendControl(["type": "resize", "cols": cols, "rows": rows])
        }
    }

    /// 主动结束：告诉面板关掉 shell，再断开。
    func close() {
        if task != nil { sendControl(["type": "terminate"]) }
        stop()
        state = .closed(nil)
    }

    private func stop() {
        heartbeat?.cancel()
        heartbeat = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
    }

    private func sendControl(_ payload: [String: Any]) {
        guard let task,
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8)
        else { return }
        task.send(.string(text)) { _ in }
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
                switch control {
                case "ready":
                    becomeReady()
                case "terminate":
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
        if let size { sendControl(["type": "resize", "cols": size.cols, "rows": size.rows]) }
    }

    private func fail(task: URLSessionWebSocketTask, error: Error) {
        let status = (task.response as? HTTPURLResponse)?.statusCode
        stop()
        guard state != .closed(nil) else { return }
        if state == .ready, status == nil {
            state = .closed("连接断开了")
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

    /// 是控制消息就返回它的 type。
    private static func control(_ text: String) -> String? {
        guard text.first == "{",
              let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let type = object["type"] as? String, !type.isEmpty
        else { return nil }
        return type
    }
}
