import XCTest
@testable import KomariKit

final class EndpointTests: XCTestCase {
    private let client = KomariClient(baseURL: URL(string: "https://panel.test/komari")!)

    private func value(_ url: URL, _ name: String) -> String? {
        // 按表单语义解：+ 当空格，再解百分号，和面板（Gin c.Query）一样
        guard let query = url.query else { return nil }
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.first == name else { continue }
            return parts.count > 1 ? parts[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding : ""
        }
        return nil
    }

    func testPlusSurvivesFormDecoding() {
        let url = client.endpoint("api/admin/client/abc/file/download", query: [URLQueryItem(name: "path", value: "/root/C++.txt")])
        XCTAssertEqual(value(url, "path"), "/root/C++.txt")
        XCTAssertEqual(url.path, "/komari/api/admin/client/abc/file/download")
    }

    func testSpacePercentAndUnicode() {
        for path in ["/root/a b.txt", "/root/100%.log", "/root/中文 文件.md", "/a&b=c?#d"] {
            let url = client.endpoint("x", query: [URLQueryItem(name: "path", value: path)])
            XCTAssertEqual(value(url, "path"), path, path)
        }
    }
}
