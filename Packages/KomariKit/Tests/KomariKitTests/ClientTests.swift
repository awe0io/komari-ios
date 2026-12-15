import XCTest
@testable import KomariKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class ClientTests: XCTestCase {
    private let base = URL(string: "https://panel.test")!
    private var session: URLSession!

    override func setUp() {
        super.setUp()
        session = MockURLProtocol.makeSession()
    }

    private func client(_ credential: Credential = .none) -> KomariClient {
        KomariClient(baseURL: base, credential: credential, session: session)
    }

    func testVersionAndSettings() async throws {
        MockURLProtocol.reset([
            "/api/version": .json(200, Fixtures.version),
            "/api/public": .json(200, Fixtures.publicSettings),
        ])
        let version = try await client().version()
        XCTAssertEqual(version.version, "1.6.2")

        let settings = try await client().publicSettings()
        XCTAssertEqual(settings.sitename, "Komari")
        XCTAssertEqual(settings.recordPreserveTime, 720)
        XCTAssertEqual(settings.pingRecordPreserveTime, 24)
        XCTAssertEqual(settings.privateSite, false)
    }

    func testNodesAreDecodedAndSortedByWeight() async throws {
        MockURLProtocol.reset(["/api/rpc2": .json(200, Fixtures.nodes)])
        let nodes = try await client().nodes()
        XCTAssertEqual(nodes.map(\.displayName), ["Osaka-AMD", "Tokyo-ARM"])

        let osaka = nodes[0]
        XCTAssertEqual(osaka.cpuCores, 2)
        XCTAssertEqual(osaka.memTotal, 998_367_232)
        XCTAssertEqual(osaka.billingCycle, 30)
        XCTAssertEqual(osaka.group, "生产")
        XCTAssertEqual(osaka.tagList, ["web", "db"])
        XCTAssertEqual(osaka.expiredAt?.isMeaningful, false)
        XCTAssertNotNil(osaka.updatedAt)

        let tokyo = nodes[1]
        XCTAssertNil(tokyo.expiredAt)
        XCTAssertEqual(tokyo.trafficLimitType, "up")
        XCTAssertEqual(tokyo.region, "🇯🇵")

        let request = try XCTUnwrap(MockURLProtocol.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["method"] as? String, "common:getNodes")
        XCTAssertEqual(json["jsonrpc"] as? String, "2.0")
    }

    func testLatestStatus() async throws {
        MockURLProtocol.reset(["/api/rpc2": .json(200, Fixtures.latestStatus)])
        let statuses = try await client().latestStatus()
        XCTAssertEqual(statuses.count, 2)

        let tokyo = try XCTUnwrap(statuses[Fixtures.nodeA])
        XCTAssertTrue(tokyo.isOnline)
        XCTAssertEqual(tokyo.cpu ?? 0, 4.02, accuracy: 0.01)
        XCTAssertEqual(tokyo.netIn, 3134)
        XCTAssertEqual(tokyo.connectionsUdp, 17)
        XCTAssertEqual(tokyo.load15, 0.39)
        XCTAssertEqual(tokyo.ramFraction ?? 0, 6_156_857_344 / 25_137_184_768, accuracy: 0.0001)
        XCTAssertEqual(tokyo.ping?["2"]?.name, "联通")
        XCTAssertEqual(tokyo.ping?["2"]?.latest, 313)
        XCTAssertNotNil(tokyo.time)

        let osaka = try XCTUnwrap(statuses[Fixtures.nodeB])
        XCTAssertFalse(osaka.isOnline)
        XCTAssertNil(osaka.ping)
    }

    func testLoadHistoryIsSortedByTime() async throws {
        MockURLProtocol.reset(["/api/records/load": .json(200, Fixtures.loadHistory)])
        let records = try await client().loadHistory(uuid: Fixtures.nodeA, hours: 1)
        XCTAssertEqual(records.count, 3)
        XCTAssertEqual(records.map(\.cpu), [5.071302, 5.2, 6.5])
        XCTAssertEqual(records[0].connectionsUdp, 17)

        let url = try XCTUnwrap(MockURLProtocol.requests.first?.url)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first { $0.name == "uuid" }?.value, Fixtures.nodeA)
        XCTAssertEqual(items.first { $0.name == "hours" }?.value, "1")
    }

    func testEmptyLoadHistory() async throws {
        MockURLProtocol.reset(["/api/records/load": .json(200, Fixtures.emptyLoad)])
        let records = try await client().loadHistory(uuid: "missing", hours: 24)
        XCTAssertTrue(records.isEmpty)
    }

    func testPingHistory() async throws {
        MockURLProtocol.reset(["/api/records/ping": .json(200, Fixtures.pingHistory)])
        let history = try await client().pingHistory(uuid: Fixtures.nodeA, hours: 1)
        XCTAssertEqual(history.tasks?.map(\.id), [1, 2])
        XCTAssertEqual(history.records?.first?.time, KomariDate.parse("2026-12-07T17:44:00Z"))

        let telecom = history.points(taskID: 1)
        XCTAssertEqual(telecom.map(\.value), [250, 248], "丢包的点不画")
        XCTAssertEqual(telecom.map(\.segment), [0, 1], "丢包的地方断开折线")
        XCTAssertEqual(history.lossRate(taskID: 1), 0.35)
        XCTAssertEqual(history.points(taskID: 2).count, 1)
        XCTAssertTrue(history.points(taskID: 9).isEmpty)
    }

    func testMe() async throws {
        MockURLProtocol.reset(["/api/rpc2": .json(200, Fixtures.guestMe)])
        let me = try await client().me()
        XCTAssertFalse(me.isLoggedIn)
    }

    func testCredentialsAreSentAsHeaders() async throws {
        MockURLProtocol.reset(["/api/version": .json(200, Fixtures.version)])
        _ = try await client(.apiKey("key-1")).version()
        _ = try await client(.session("token-2")).version()
        _ = try await client(.none).version()

        let requests = MockURLProtocol.requests
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer key-1")
        XCTAssertNil(requests[0].value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(requests[1].value(forHTTPHeaderField: "Cookie"), "session_token=token-2")
        XCTAssertNil(requests[2].value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(requests[2].value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(requests[0].value(forHTTPHeaderField: "Origin"), "带 Origin 会被面板的跨域校验拦下")
    }

    func testSubpathIsKept() async throws {
        MockURLProtocol.reset(["/komari/api/version": .json(200, Fixtures.version)])
        let client = KomariClient(baseURL: URL(string: "https://panel.test/komari")!, session: session)
        let version = try await client.version()
        XCTAssertEqual(version.version, "1.6.2")
    }

    // MARK: - 错误

    func testUnknownRPCMethodMeansOldPanel() async {
        MockURLProtocol.reset(["/api/rpc2": .json(200, Fixtures.rpcMethodNotFound)])
        await assertThrows(KomariError.unsupported("这个接口（common:getNodes）")) {
            _ = try await self.client().nodes()
        }
    }

    func testHTMLMeansNotKomari() async {
        MockURLProtocol.reset(["/api/version": .json(200, Fixtures.html, ["Content-Type": "text/html"])])
        await assertThrows(KomariError.notKomari) {
            _ = try await self.client().version()
        }
    }

    func testMissingEndpointMeansNotKomari() async {
        MockURLProtocol.reset([:])
        await assertThrows(KomariError.notKomari) {
            _ = try await self.client().version()
        }
    }

    func testTransportErrorsAreTranslated() async {
        MockURLProtocol.reset(["/api/version": .failure(.cannotConnectToHost)])
        await assertThrows(KomariError.transport("无法连接到服务器，请检查地址和端口")) {
            _ = try await self.client().version()
        }
    }

    // MARK: - 登录

    func testLoginReturnsSessionToken() async throws {
        MockURLProtocol.reset(["/api/login": .json(200, Fixtures.loginSuccess)])
        let token = try await KomariClient.login(baseURL: base, username: "admin", password: "pw", twoFactorCode: " 123456 ", session: session)
        XCTAssertEqual(token, "abc123")

        let body = try XCTUnwrap(MockURLProtocol.requests.first?.httpBody)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(json["username"], "admin")
        XCTAssertEqual(json["password"], "pw")
        XCTAssertEqual(json["2fa_code"], "123456")
    }

    func testLoginFallsBackToSetCookieHeader() async throws {
        MockURLProtocol.reset([
            "/api/login": .json(200, #"{"data":{},"message":"","status":"success"}"#,
                                ["Set-Cookie": "session_token=from-header; Path=/; HttpOnly"]),
        ])
        let token = try await KomariClient.login(baseURL: base, username: "a", password: "b", session: session)
        XCTAssertEqual(token, "from-header")
    }

    func testLoginErrors() async {
        MockURLProtocol.reset(["/api/login": .json(401, Fixtures.loginNeeds2FA)])
        await assertThrows(KomariError.twoFactorRequired) {
            _ = try await KomariClient.login(baseURL: self.base, username: "a", password: "b", session: self.session)
        }

        MockURLProtocol.reset(["/api/login": .json(401, Fixtures.loginBadPassword)])
        await assertThrows(KomariError.invalidCredentials) {
            _ = try await KomariClient.login(baseURL: self.base, username: "a", password: "b", session: self.session)
        }

        MockURLProtocol.reset(["/api/login": .json(403, #"{"status":"error","message":"Password login is disabled","data":null}"#)])
        await assertThrows(KomariError.passwordLoginDisabled) {
            _ = try await KomariClient.login(baseURL: self.base, username: "a", password: "b", session: self.session)
        }
    }

    // MARK: - 找面板

    func testProbeFallsBackToHTTPWhenNoSchemeGiven() async throws {
        MockURLProtocol.reset([
            "https://10.0.0.2:25774/api/version": .failure(.secureConnectionFailed),
            "http://10.0.0.2:25774/api/version": .json(200, Fixtures.version),
        ])
        let result = try await KomariClient.probe("10.0.0.2:25774/", session: session)
        XCTAssertEqual(result.url.absoluteString, "http://10.0.0.2:25774")
        XCTAssertEqual(result.version.version, "1.6.2")
    }

    func testProbePrefersHTTPS() async throws {
        MockURLProtocol.reset(["/api/version": .json(200, Fixtures.version)])
        let result = try await KomariClient.probe("status.example.com", session: session)
        XCTAssertEqual(result.url.absoluteString, "https://status.example.com")
    }

    func testProbeReportsNotKomari() async {
        MockURLProtocol.reset(["/api/version": .json(200, Fixtures.html)])
        await assertThrows(KomariError.notKomari) {
            _ = try await KomariClient.probe("example.com", session: self.session)
        }
    }

    func testProbeRejectsGarbage() async {
        MockURLProtocol.reset([:])
        await assertThrows(KomariError.invalidAddress) {
            _ = try await KomariClient.probe("   ", session: self.session)
        }
    }

    // MARK: -

    private func assertThrows(
        _ expected: KomariError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ body: () async throws -> Void
    ) async {
        do {
            try await body()
            XCTFail("应该抛出 \(expected)", file: file, line: line)
        } catch let error as KomariError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("抛出了别的错误：\(error)", file: file, line: line)
        }
    }
}
