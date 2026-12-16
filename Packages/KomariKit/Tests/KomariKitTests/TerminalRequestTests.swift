import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import KomariKit

final class TerminalRequestTests: XCTestCase {
    private func query(_ request: URLRequest) -> [String: String] {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    func testNewTerminalCarriesCodeAndClientID() {
        let client = KomariClient(baseURL: URL(string: "https://panel.test/komari")!, credential: .apiKey("key"))
        let request = client.terminalRequest("abc", twoFactorCode: " 123456 ", clientID: "phone")
        XCTAssertEqual(request.url?.scheme, "wss")
        XCTAssertEqual(request.url?.path, "/komari/api/admin/client/abc/terminal")
        XCTAssertEqual(query(request), ["2fa_code": "123456", "client_id": "phone"])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://panel.test")
    }

    func testReattachSkipsCode() {
        let client = KomariClient(baseURL: URL(string: "http://panel.test:25774")!, credential: .apiKey("key"))
        let request = client.terminalRequest("abc", twoFactorCode: "123456", clientID: "phone", requestID: "r1")
        XCTAssertEqual(request.url?.scheme, "ws")
        XCTAssertEqual(query(request), ["request_id": "r1", "client_id": "phone"])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "http://panel.test:25774")
    }

    func testIPv6OriginHasBrackets() {
        let client = KomariClient(baseURL: URL(string: "http://[::1]:25774")!, credential: .apiKey("key"))
        XCTAssertEqual(client.terminalRequest("abc").value(forHTTPHeaderField: "Origin"), "http://[::1]:25774")
    }
}
