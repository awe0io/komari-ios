import XCTest
@testable import KomariKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class AdminTests: XCTestCase {
    private let base = URL(string: "https://panel.test")!
    private var session: URLSession!

    override func setUp() {
        super.setUp()
        session = MockURLProtocol.makeSession()
    }

    private func client() -> KomariClient {
        KomariClient(baseURL: base, credential: .apiKey("key"), session: session)
    }

    /// 最近一次请求的 JSON-RPC 方法名和参数。
    private func lastCall() throws -> (method: String, params: Any?) {
        let body = try XCTUnwrap(MockURLProtocol.requests.last?.httpBody)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        return (try XCTUnwrap(json["method"] as? String), json["params"])
    }

    // MARK: - 服务器

    func testManagedClientsAreSortedAndKeepPrivateFields() async throws {
        MockURLProtocol.reset(["/api/rpc2": .json(200, AdminFixtures.clients)])
        let clients = try await client().managedClients()

        XCTAssertEqual(clients.map(\.displayName), ["Tokyo-ARM", "new-box"])
        let tokyo = clients[0]
        XCTAssertEqual(tokyo.ipv4, "192.0.2.10")
        XCTAssertEqual(tokyo.remark, "主力机")
        XCTAssertEqual(tokyo.publicRemark, "")
        XCTAssertEqual(tokyo.hidden, false)
        XCTAssertTrue(tokyo.hasReported)
        XCTAssertFalse(clients[1].hasReported)
        XCTAssertNil(clients[1].expiredAt.flatMap { $0.isMeaningful ? $0 : nil })

        // 打印出来不带令牌
        XCTAssertFalse(String(describing: tokyo).contains("secret-token-a"))
        XCTAssertFalse(String(reflecting: tokyo).contains("secret-token-a"))
        XCTAssertEqual(tokyo.token, "secret-token-a")

        XCTAssertEqual(try lastCall().method, "admin:listClients")
    }

    func testAddClient() async throws {
        MockURLProtocol.reset(["/api/rpc2": .json(200, #"{"jsonrpc":"2.0","id":1,"result":{"uuid":"u-1","token":"t-1"}}"#)])
        let created = try await client().addClient(name: "  web-01 ")
        XCTAssertEqual(created, NewClient(uuid: "u-1", token: "t-1"))
        XCTAssertFalse(created.description.contains("t-1"))

        let call = try lastCall()
        XCTAssertEqual(call.method, "admin:addClient")
        XCTAssertEqual((call.params as? [String: Any])?["name"] as? String, "web-01")
    }

    func testEditClientSendsOnlyChangesAndHandlesEmptyResult() async throws {
        // 写操作成功时面板不返回 result
        MockURLProtocol.reset(["/api/rpc2": .json(200, #"{"jsonrpc":"2.0","id":1}"#)])
        let original = ClientSettings(ManagedClient(uuid: "u-1", name: "old"))
        var edited = original
        edited.name = " new name "
        edited.hidden = true
        edited.tags = "web; db ,,cache"
        edited.trafficLimit = 1_099_511_627_776
        edited.expiredAt = Date(timeIntervalSince1970: 1_798_761_600) // 2027-01-01

        try await client().editClient("u-1", changes: edited.changes(from: original))
        let call = try lastCall()
        XCTAssertEqual(call.method, "admin:editClient")
        let params = try XCTUnwrap(call.params as? [String: Any])
        XCTAssertEqual(params["uuid"] as? String, "u-1")
        XCTAssertEqual(params["name"] as? String, "new name")
        XCTAssertEqual(params["hidden"] as? Bool, true)
        XCTAssertEqual(params["tags"] as? String, "web;db;cache")
        XCTAssertEqual((params["traffic_limit"] as? NSNumber)?.int64Value, 1_099_511_627_776)
        XCTAssertEqual(params["expired_at"] as? String, "2027-01-01T00:00:00Z")
        XCTAssertEqual(Set(params.keys), ["uuid", "name", "hidden", "tags", "traffic_limit", "expired_at"])
    }

    func testHugeTrafficLimitDoesNotCrash() {
        var original = ClientSettings()
        original.trafficLimit = 0
        var edited = original
        edited.trafficLimit = 10_000_000 * 1024 * 1024 * 1024 * 1024
        XCTAssertEqual(edited.changes(from: original)["traffic_limit"], .int(Int64.max))
        XCTAssertEqual(ClientSettings.bytes(Double(Int64.max)), Int64.max)
        XCTAssertEqual(ClientSettings.bytes(-5), 0)
        XCTAssertEqual(ClientSettings.bytes(.infinity), Int64.max)
        XCTAssertEqual(ClientSettings.bytes(1536.4), 1536)
    }

    func testMergingOnlyTakesFieldsTheEditorChanged() {
        var original = ClientSettings()
        original.name = "old"
        original.remark = "r"
        // 别处已经把名字改成了 new
        var current = original
        current.name = "new"
        // 编辑页拿的是旧快照，只改了备注
        var edited = original
        edited.remark = "r2"
        let merged = current.merging(edited, since: original)
        XCTAssertEqual(merged.name, "new")
        XCTAssertEqual(merged.remark, "r2")
        XCTAssertEqual(merged.changes(from: current), ["remark": .string("r2")])
    }

    func testRestoringOnlyRollsBackFieldsNoNewerSubmissionChanged() {
        var a = ClientSettings()
        a.name = "A"
        a.remark = "x"
        var b = a
        b.name = "B"
        // 基准已经被更新的提交推进：名字到了 C，备注还是失败那次的值
        var baseline = b
        baseline.name = "C"
        b.remark = "y"
        baseline.remark = "y"
        let restored = baseline.restoring(failed: b, original: a)
        XCTAssertEqual(restored.name, "C")
        XCTAssertEqual(restored.remark, "x")
    }

    func testClearingExpirySendsNull() throws {
        var original = ClientSettings()
        original.expiredAt = Date(timeIntervalSince1970: 1_798_761_600)
        var edited = original
        edited.expiredAt = nil
        XCTAssertEqual(edited.changes(from: original), ["expired_at": .null])
        XCTAssertTrue(original.changes(from: original).isEmpty)
    }

    func testUnchangedEditDoesNotSendRequest() async throws {
        MockURLProtocol.reset([:])
        try await client().editClient("u-1", changes: [:])
        XCTAssertTrue(MockURLProtocol.requests.isEmpty)
    }

    func testOrderClientsUsesIndexAsWeight() async throws {
        MockURLProtocol.reset(["/api/rpc2": .json(200, #"{"jsonrpc":"2.0","id":1,"result":null}"#)])
        try await client().orderClients(["b", "a", "c"])
        let call = try lastCall()
        XCTAssertEqual(call.method, "admin:orderClients")
        let params = try XCTUnwrap(call.params as? [String: Int])
        XCTAssertEqual(params, ["b": 0, "a": 1, "c": 2])
    }

    func testPermissionDeniedMapsToUnauthorized() async throws {
        MockURLProtocol.reset(["/api/rpc2": .json(200, #"{"jsonrpc":"2.0","id":1,"error":{"code":-32041,"message":"Permission denied"}}"#)])
        do {
            _ = try await client().managedClients()
            XCTFail("应该抛出错误")
        } catch let error as KomariError {
            XCTAssertTrue(error.isAuthProblem)
        }
    }

    func testScriptDomainAndToken() async throws {
        MockURLProtocol.reset(["/api/rpc2": .json(200, #"{"jsonrpc":"2.0","id":1,"result":{"sitename":"x","api_key":"hidden","script_domain":"agent.example.com"}}"#)])
        let domain = try await client().scriptDomain()
        XCTAssertEqual(domain, "agent.example.com")

        MockURLProtocol.reset(["/api/rpc2": .json(200, #"{"jsonrpc":"2.0","id":1,"result":{"token":"t-9"}}"#)])
        let token = try await client().clientToken("u-9")
        XCTAssertEqual(token, "t-9")
        XCTAssertEqual(try lastCall().method, "admin:getClientToken")
    }

    // MARK: - 延迟监测

    func testPingTasks() async throws {
        MockURLProtocol.reset(["/api/rpc2": .json(200, AdminFixtures.pingTasks)])
        let tasks = try await client().pingTasks()
        XCTAssertEqual(tasks.count, 2)
        XCTAssertEqual(tasks[0], PingTaskConfig(id: 1, weight: 0, name: "电信", clients: ["u-1"], defaultOn: true,
                                                type: "icmp", target: "1.1.1.1", interval: 60))
        // 旧数据里 clients 可能是 null
        XCTAssertEqual(tasks[1].clients, [])

        MockURLProtocol.reset(["/api/rpc2": .json(200, #"{"jsonrpc":"2.0","id":1,"result":null}"#)])
        let empty = try await client().pingTasks()
        XCTAssertEqual(empty, [])
    }

    func testAddEditDeletePingTask() async throws {
        MockURLProtocol.reset(["/api/rpc2": .json(200, #"{"jsonrpc":"2.0","id":1,"result":{"task_id":7}}"#)])
        var task = PingTaskConfig(name: " 移动 ", clients: ["u-1", "u-2"], type: "tcp", target: "1.1.1.1:443", interval: 30)
        let id = try await client().addPingTask(task)
        XCTAssertEqual(id, 7)
        var params = try XCTUnwrap(try lastCall().params as? [String: Any])
        XCTAssertEqual(params["name"] as? String, "移动")
        XCTAssertEqual(params["type"] as? String, "tcp")
        XCTAssertEqual(params["clients"] as? [String], ["u-1", "u-2"])
        XCTAssertEqual(params["default_on"] as? Bool, false)

        MockURLProtocol.reset(["/api/rpc2": .json(200, #"{"jsonrpc":"2.0","id":1}"#)])
        task.id = 7
        task.defaultOn = true
        try await client().editPingTask(task)
        var call = try lastCall()
        XCTAssertEqual(call.method, "admin:editPingTask")
        params = try XCTUnwrap(call.params as? [String: Any])
        let sent = try XCTUnwrap((params["tasks"] as? [[String: Any]])?.first)
        XCTAssertEqual(sent["id"] as? Int, 7)
        XCTAssertEqual(sent["default_on"] as? Bool, true)
        XCTAssertEqual(sent["interval"] as? Int, 30)

        try await client().deletePingTasks([7])
        call = try lastCall()
        XCTAssertEqual(call.method, "admin:deletePingTask")
        XCTAssertEqual((call.params as? [String: Any])?["id"] as? [Int], [7])
    }

    // MARK: - 离线通知

    func testOfflineNotifications() async throws {
        MockURLProtocol.reset(["/api/rpc2": .json(200, AdminFixtures.offline)])
        let list = try await client().offlineNotifications()
        XCTAssertEqual(list.first, OfflineNotificationConfig(client: "u-1", enable: true, gracePeriod: 300, lastNotified: nil))

        MockURLProtocol.reset(["/api/rpc2": .json(200, #"{"jsonrpc":"2.0","id":1}"#)])
        try await client().setOfflineNotification(OfflineNotificationConfig(client: "u-2", enable: true, gracePeriod: 0))
        let call = try lastCall()
        XCTAssertEqual(call.method, "admin:editOfflineNotification")
        // 参数是数组；宽限期至少 1 秒，面板不接受 0
        let sent = try XCTUnwrap((call.params as? [[String: Any]])?.first)
        XCTAssertEqual(sent["client"] as? String, "u-2")
        XCTAssertEqual(sent["grace_period"] as? Int, 1)
    }

    // MARK: - 安装命令

    func testInstallCommand() {
        let panel = URL(string: "https://status.example.com/")!
        XCTAssertEqual(AgentInstall.endpoint(scriptDomain: nil, panel: panel), "https://status.example.com")
        XCTAssertEqual(AgentInstall.endpoint(scriptDomain: " agent.example.com/ ", panel: panel), "http://agent.example.com")
        XCTAssertEqual(AgentInstall.endpoint(scriptDomain: "https://a.example.com//", panel: panel), "https://a.example.com")

        XCTAssertEqual(
            AgentInstall.linuxCommand(endpoint: "https://status.example.com", token: "abcDEF123"),
            "wget -qO- https://raw.githubusercontent.com/komari-monitor/komari-agent/refs/heads/main/install.sh | sudo bash -s -- -e https://status.example.com -t abcDEF123"
        )
        XCTAssertEqual(AgentInstall.quote("a b"), "'a b'")
        XCTAssertEqual(AgentInstall.quote("it's"), #"'it'\''s'"#)
        XCTAssertEqual(AgentInstall.quote(""), "''")
    }

    func testCopyAddress() {
        var client = ManagedClient(uuid: "u-1")
        XCTAssertNil(client.address)
        client.ipv4 = " "
        client.ipv6 = "2001:db8::1"
        XCTAssertEqual(client.address, "2001:db8::1", "只有 IPv6 的机器用 IPv6")
        client.ipv4 = "203.0.113.5"
        XCTAssertEqual(client.address, "203.0.113.5")
    }
}

enum AdminFixtures {
    static let clients = #"""
    {"jsonrpc":"2.0","id":1,"result":[
      {"uuid":"22222222-2222-4333-8444-555555555555","token":"secret-token-b","name":"new-box","cpu_name":"","os":"","cpu_cores":0,
       "region":"","weight":5,"price":0,"billing_cycle":0,"currency":"$","expired_at":"0001-01-01T00:00:00Z",
       "group":"","tags":"","hidden":true,"traffic_limit":0,"traffic_limit_type":"max",
       "created_at":"2026-12-07T10:00:00.123456789Z","updated_at":"2026-12-07T10:00:00Z"},
      {"uuid":"11111111-2222-4333-8444-555555555555","token":"secret-token-a","name":"Tokyo-ARM","cpu_name":"Neoverse-N1",
       "virtualization":"kvm","arch":"arm64","cpu_cores":4,"os":"Ubuntu 24.04.5 LTS","kernel_version":"6.8.0","gpu_name":"",
       "ipv4":"192.0.2.10","ipv6":"2001:db8::10","region":"🇯🇵","remark":"主力机","public_remark":"","mem_total":25165824000,
       "swap_total":0,"disk_total":202000000000,"version":"1.1.0","weight":0,"price":4.5,"billing_cycle":30,"auto_renewal":true,
       "currency":"$","expired_at":"2027-01-01T00:00:00Z","group":"生产","tags":"web;db","hidden":false,
       "traffic_limit":1099511627776,"traffic_limit_type":"sum",
       "created_at":"2026-01-01T00:00:00Z","updated_at":"2026-12-01T00:00:00Z"}
    ]}
    """#

    static let pingTasks = #"""
    {"jsonrpc":"2.0","id":1,"result":[
      {"id":1,"weight":0,"name":"电信","clients":["u-1"],"default_on":true,"type":"icmp","target":"1.1.1.1","interval":60},
      {"id":2,"weight":1,"name":"HTTP","clients":null,"default_on":false,"type":"http","target":"https://example.com","interval":300}
    ]}
    """#

    static let offline = #"""
    {"jsonrpc":"2.0","id":1,"result":[
      {"client":"u-1","client_info":{"uuid":"","name":"","cpu_name":""},"enable":true,"grace_period":300,"last_notified":null}
    ]}
    """#
}
