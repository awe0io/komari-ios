import XCTest
@testable import KomariKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class PairingTests: XCTestCase {
    func testParsesPairingLink() throws {
        let link = try XCTUnwrap(PairingLink(
            "komari://pair?v=1&url=https%3A%2F%2Fstatus.example.com%2F&code=abc_DEF-123&name=%E6%88%91%E7%9A%84%E9%9D%A2%E6%9D%BF"
        ))
        XCTAssertEqual(link.url.absoluteString, "https://status.example.com")
        XCTAssertEqual(link.code, "abc_DEF-123")
        XCTAssertEqual(link.name, "我的面板")

        let port = try XCTUnwrap(PairingLink("komari://pair?url=http%3A%2F%2F10.0.0.2%3A25774&code=x"))
        XCTAssertEqual(port.url.port, 25774)
        XCTAssertNil(port.name)
    }

    func testRejectsOtherCodes() {
        XCTAssertNil(PairingLink("https://example.com"))
        XCTAssertNil(PairingLink("komari://pair?url=https%3A%2F%2Fa.com"))
        XCTAssertNil(PairingLink("komari://pair?code=x"))
        XCTAssertNil(PairingLink("komari://pair?url=javascript%3Aalert(1)&code=x"))
        XCTAssertNil(PairingLink("komari://other?url=https%3A%2F%2Fa.com&code=x"))
        XCTAssertNil(PairingLink("WIFI:S:home;T:WPA;P:secret;;"))
    }

    func testClaim() async throws {
        let session = MockURLProtocol.makeSession()
        MockURLProtocol.reset(["/api/komari-app/claim": .json(200, #"{"ok":true,"session_token":"tok","expires_at":"2027-12-08T08:00:00.000Z","sitename":"我的面板"}"#)])
        let link = PairingLink(url: URL(string: "https://panel.test")!, code: "c1")
        let claim = try await KomariClient.claimPairing(link, device: "iPhone", session: session)
        XCTAssertEqual(claim.sessionToken, "tok")
        XCTAssertEqual(claim.sitename, "我的面板")
        XCTAssertNotNil(claim.expiresAt)
        XCTAssertFalse(claim.description.contains("tok"))

        let request = try XCTUnwrap(MockURLProtocol.requests.last)
        XCTAssertEqual(request.httpMethod, "POST")
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
        XCTAssertEqual(body, ["code": "c1", "device": "iPhone"])
    }

    func testClaimFailures() async throws {
        let session = MockURLProtocol.makeSession()
        let link = PairingLink(url: URL(string: "https://panel.test")!, code: "c1")

        MockURLProtocol.reset(["/api/komari-app/claim": .json(409, #"{"ok":false,"code":"already_claimed","message":"这个二维码已经用过了"}"#)])
        do {
            _ = try await KomariClient.claimPairing(link, device: "iPhone", session: session)
            XCTFail("应该失败")
        } catch {
            XCTAssertEqual(error as? KomariError, .server("这个二维码已经用过了"))
        }

        MockURLProtocol.reset(["/api/komari-app/claim": .json(404, "404 page not found")])
        do {
            _ = try await KomariClient.claimPairing(link, device: "iPhone", session: session)
            XCTFail("应该失败")
        } catch {
            XCTAssertEqual(error as? KomariError, .server("面板上没有启用“Komari App 扫码绑定”插件"))
        }
    }
}
