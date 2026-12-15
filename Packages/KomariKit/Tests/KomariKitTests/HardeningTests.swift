import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import KomariKit

final class HardeningTests: XCTestCase {
    func testSecretsStayOutOfDebugDescriptions() {
        let client = NewClient(uuid: "u-1", token: "agent-secret")
        XCTAssertFalse(String(reflecting: client).contains("agent-secret"))
        let session = LoginSession(session: "session-secret")
        XCTAssertFalse(String(reflecting: session).contains("session-secret"))
    }

    func testPairingLinkKeepsOnlyThePath() throws {
        let link = try XCTUnwrap(PairingLink("komari://pair?v=1&url=https%3A%2F%2Fpanel.test%2Fmon%2F%2F%3Fx%3D1%23top&code=abc"))
        XCTAssertEqual(link.url.absoluteString, "https://panel.test/mon")
        let root = try XCTUnwrap(PairingLink("komari://pair?v=1&url=https%3A%2F%2Fpanel.test%2F&code=abc"))
        XCTAssertEqual(root.url.absoluteString, "https://panel.test")
    }

    func testPluginPathEscapes() {
        XCTAssertTrue(PluginPage.escapes("../x"))
        XCTAssertTrue(PluginPage.escapes("a/%2e%2e/b"))
        XCTAssertTrue(PluginPage.escapes("a/%2E%2E%2Fb"))
        XCTAssertTrue(PluginPage.escapes("a/%252e%252e/b"))
        XCTAssertTrue(PluginPage.escapes("a%5c..%5cb"))
        XCTAssertFalse(PluginPage.escapes("pages/index.html"))
        XCTAssertFalse(PluginPage.escapes("/admin/plugin/a%20b"))
    }

    func testRedirectStripsCredentialsAcrossHosts() {
        var request = URLRequest(url: URL(string: "https://evil.test/api")!)
        request.setValue("session_token=x", forHTTPHeaderField: "Cookie")
        request.setValue("Bearer k", forHTTPHeaderField: "Authorization")
        let other = RedirectPolicy.sanitize(request, from: URL(string: "https://panel.test/api"))
        XCTAssertNil(other.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(other.value(forHTTPHeaderField: "Authorization"))

        let same = RedirectPolicy.sanitize(request, from: URL(string: "http://EVIL.test/api"))
        XCTAssertEqual(same.value(forHTTPHeaderField: "Cookie"), "session_token=x")

        var downgrade = URLRequest(url: URL(string: "http://panel.test/api")!)
        downgrade.setValue("Bearer k", forHTTPHeaderField: "Authorization")
        XCTAssertNil(RedirectPolicy.sanitize(downgrade, from: URL(string: "https://panel.test/api"))
            .value(forHTTPHeaderField: "Authorization"))
    }

    func testHTMLFromAProxyIsNotSuccess() async {
        let session = MockURLProtocol.makeSession()
        let client = KomariClient(baseURL: URL(string: "https://panel.test")!, credential: .apiKey("k"), session: session)
        MockURLProtocol.reset([
            "/api/rpc2": .json(200, "<html>sign in</html>"),
            "/api/admin/update/user": .json(200, "<html>sign in</html>"),
        ])
        do {
            try await client.rpcVoid(method: "admin:anything")
            XCTFail("网页不能算成功")
        } catch {}
        do {
            try await client.restVoid(path: "api/admin/update/user", method: "POST", body: .object([:]))
            XCTFail("网页不能算成功")
        } catch {}
    }

    func testEmptyAndJSONVoidResponsesSucceed() async throws {
        let session = MockURLProtocol.makeSession()
        let client = KomariClient(baseURL: URL(string: "https://panel.test")!, credential: .apiKey("k"), session: session)
        MockURLProtocol.reset([
            "/api/rpc2": .json(200, #"{"jsonrpc":"2.0","id":1}"#),
            "/api/a": .json(200, ""),
            "/api/b": .json(200, #"{"status":"success"}"#),
        ])
        try await client.rpcVoid(method: "admin:anything")
        try await client.restVoid(path: "api/a", method: "POST")
        try await client.restVoid(path: "api/b", method: "POST")
    }
}
