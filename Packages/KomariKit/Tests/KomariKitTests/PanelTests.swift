import XCTest
@testable import KomariKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class PanelTests: XCTestCase {
    private let base = URL(string: "https://panel.test")!
    private var session: URLSession!

    override func setUp() {
        super.setUp()
        session = MockURLProtocol.makeSession()
    }

    private func client() -> KomariClient {
        KomariClient(baseURL: base, credential: .apiKey("key"), session: session)
    }

    private func lastCall() throws -> (method: String, params: [String: Any]) {
        let body = try XCTUnwrap(MockURLProtocol.requests.last?.httpBody)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        return (try XCTUnwrap(json["method"] as? String), (json["params"] as? [String: Any]) ?? [:])
    }

    private func reply(_ result: String) {
        MockURLProtocol.reset(["/api/rpc2": .json(200, #"{"jsonrpc":"2.0","id":1,"result":"# + result + "}")])
    }

    // MARK: - 通知设置

    func testNotificationSettingsAndChanges() async throws {
        reply(#"{"notification_enabled":true,"notification_method":"bark","expire_notification_enabled":true,"expire_notification_lead_days":7,"login_notification":true,"traffic_limit_percentage":80,"api_key":"secret"}"#)
        let settings = try await client().notificationSettings()
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(settings.method, "bark")
        XCTAssertEqual(settings.expireLeadDays, 7)
        XCTAssertTrue(settings.loginNotification)
        XCTAssertEqual(settings.trafficLimitPercentage, 80)

        var changed = settings
        XCTAssertTrue(changed.changes(from: settings).isEmpty)
        changed.loginNotification = false
        changed.trafficLimitPercentage = 90
        let changes = changed.changes(from: settings)
        XCTAssertEqual(changes, ["login_notification": .bool(false), "traffic_limit_percentage": .int(90)])

        reply("null")
        try await client().editSettings(changes)
        let call = try lastCall()
        XCTAssertEqual(call.method, "admin:editSettings")
        XCTAssertEqual(call.params["login_notification"] as? Bool, false)
        XCTAssertEqual(call.params["traffic_limit_percentage"] as? Int, 90)
        XCTAssertNil(call.params["notification_method"])
    }

    func testChannelNamesInBothShapes() async throws {
        reply(#"[{"id":"Javascript","configuration":{"name":"JavaScript"}},{"id":"bark","configuration":{"name":{"en":"Bark Plus","zh_CN":"Bark（增强版）"}}},{"id":"empty","configuration":{}}]"#)
        let channels = try await client().notificationChannels()
        XCTAssertEqual(channels.map(\.name), ["JavaScript", "Bark（增强版）", "empty"])
    }

    // MARK: - 登录设备

    func testSessionsAndDevices() async throws {
        reply(#"{"current":"tok-2","data":[{"uuid":"u","session":"tok-1","user_agent":"Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.3 Mobile/15E148 Safari/604.1","ip":"203.0.113.5","login_method":"password","latest_online":"2026-12-07T05:50:10.162911492Z","latest_ip":"203.0.113.6","expires":"2027-01-06T05:29:12.16056909Z","created_at":"2026-12-07T05:29:12.160635295Z"},{"uuid":"u","session":"tok-2","user_agent":"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/156.0.0.0 Safari/537.36","ip":"203.0.113.5","login_method":"password","latest_online":"0001-01-01T00:00:00Z","created_at":"2026-12-07T05:30:18Z"}]}"#)
        let sessions = try await client().loginSessions()
        XCTAssertEqual(sessions.current, "tok-2")
        XCTAssertEqual(sessions.data.map(\.device), ["iPhone · Safari", "Windows · Chrome"])
        XCTAssertEqual(sessions.data[0].lastIP, "203.0.113.6")
        XCTAssertEqual(sessions.data[1].lastIP, "203.0.113.5")
        XCTAssertNotNil(sessions.data[1].lastSeen)
        XCTAssertEqual(sessions.data[0].methodTitle, "密码登录")
        // 打印出来不带会话令牌
        XCTAssertFalse(String(describing: sessions.data[0]).contains("tok-1"))

        XCTAssertEqual(LoginSession.device(from: "curl/8.5.0"), "curl")
        XCTAssertEqual(LoginSession.device(from: "Komari/1 CFNetwork/3826 Darwin/25.0.0"), "iOS App")
        XCTAssertEqual(LoginSession.device(from: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"), "Mac · Safari")

        reply("null")
        try await client().deleteSession("tok-1")
        let call = try lastCall()
        XCTAssertEqual(call.method, "admin:deleteSession")
        XCTAssertEqual(call.params["session"] as? String, "tok-1")
    }

    // MARK: - 执行命令

    func testExecAndResults() async throws {
        reply(#"{"task_id":"abc","clients":["a"],"queued_clients":[]}"#)
        let started = try await client().exec(command: "uptime", clients: ["a", "b"], twoFactorCode: " 123456 ")
        XCTAssertEqual(started.taskId, "abc")
        var call = try lastCall()
        XCTAssertEqual(call.method, "admin:exec")
        XCTAssertEqual(call.params["command"] as? String, "uptime")
        XCTAssertEqual(call.params["clients"] as? [String], ["a", "b"])
        XCTAssertEqual(call.params["2fa_code"] as? String, "123456")

        _ = try await client().exec(command: "uptime", clients: ["a"])
        call = try lastCall()
        XCTAssertNil(call.params["2fa_code"])

        reply(#"[{"client":"a","result":" 10:00 up 3 days","exit_code":0,"finished_at":"2026-12-08T07:00:00Z"},{"client":"b","result":"","exit_code":null,"finished_at":null}]"#)
        let results = try await client().execResults(taskId: "abc")
        XCTAssertEqual(results.count, 2)
        XCTAssertTrue(results[0].isFinished)
        XCTAssertEqual(results[0].exitCode, 0)
        XCTAssertFalse(results[1].isFinished)
        XCTAssertEqual(try lastCall().params["task_id"] as? String, "abc")
    }

    func testExecHistory() async throws {
        reply(#"[{"task_id":"t1","clients":["a"],"command":"df -h","results":[{"client":"a","result":"ok","exit_code":0,"finished_at":"2026-12-08T07:00:00Z","created_at":"2026-12-08T06:59:59Z"}]}]"#)
        let history = try await client().execHistory()
        XCTAssertEqual(history.first?.command, "df -h")
        XCTAssertEqual(history.first?.results.first?.result, "ok")
    }

    // MARK: - 日志

    func testLogs() async throws {
        reply(#"{"logs":[{"id":873,"ip":"","uuid":"","message":"Notification sent","msg_type":"info","time":"2026-12-08T07:49:44.574955823Z"}],"total":873}"#)
        let page = try await client().logs(page: 2, limit: 50, query: " login ")
        XCTAssertEqual(page.total, 873)
        XCTAssertEqual(page.logs.first?.id, 873)
        XCTAssertEqual(page.logs.first?.msgType, "info")
        XCTAssertNotNil(page.logs.first?.time)
        let call = try lastCall()
        XCTAssertEqual(call.method, "admin:getLogs")
        XCTAssertEqual(call.params["page"] as? String, "2")
        XCTAssertEqual(call.params["limit"] as? String, "50")
        XCTAssertEqual(call.params["q"] as? String, "login")
    }
}
