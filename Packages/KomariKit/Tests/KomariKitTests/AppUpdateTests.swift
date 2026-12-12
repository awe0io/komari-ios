import XCTest
@testable import KomariKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class AppUpdateTests: XCTestCase {
    func testParsesTag() throws {
        let tag = try XCTUnwrap(AppRelease.parseTag("v0.1.6-build.42"))
        XCTAssertEqual(tag.version, "0.1.6")
        XCTAssertEqual(tag.build, 42)

        let plain = try XCTUnwrap(AppRelease.parseTag("1.2.3"))
        XCTAssertEqual(plain.version, "1.2.3")
        XCTAssertNil(plain.build)

        XCTAssertNil(AppRelease.parseTag("nightly"))
        XCTAssertNil(AppRelease.parseTag("v1..2"))
    }

    func testComparesVersions() {
        XCTAssertEqual(AppRelease.compare("0.1.10", "0.1.9"), .orderedDescending)
        XCTAssertEqual(AppRelease.compare("1.0", "1.0.0"), .orderedSame)
        XCTAssertEqual(AppRelease.compare("0.9.9", "1.0.0"), .orderedAscending)

        let release = AppRelease(version: "0.2.0", build: 50, ipaURL: URL(string: "https://a/k.ipa")!,
                                 pageURL: URL(string: "https://a")!)
        XCTAssertTrue(release.isNewer(than: "0.1.9", build: 60))
        XCTAssertFalse(release.isNewer(than: "0.2.1", build: 10))
        XCTAssertTrue(release.isNewer(than: "0.2.0", build: 49))
        XCTAssertFalse(release.isNewer(than: "0.2.0", build: 50))
        XCTAssertFalse(release.isNewer(than: "0.2.0", build: nil))
    }

    func testParsesGitHubRelease() throws {
        let json = #"""
        {"tag_name":"v0.1.6-build.42","html_url":"https://github.com/awe0io/komari-ios/releases/tag/v0.1.6-build.42",
         "published_at":"2026-12-12T08:00:00Z","draft":false,"prerelease":false,
         "assets":[{"name":"komari-app-plugin.zip","browser_download_url":"https://github.com/x/plugin.zip"},
                   {"name":"Komari-0.1.6-42-unsigned.ipa","browser_download_url":"https://github.com/x/Komari.ipa"}]}
        """#
        let release = try XCTUnwrap(AppRelease(github: Data(json.utf8)))
        XCTAssertEqual(release.version, "0.1.6")
        XCTAssertEqual(release.build, 42)
        XCTAssertEqual(release.ipaURL.absoluteString, "https://github.com/x/Komari.ipa")
        XCTAssertNotNil(release.publishedAt)

        // 存起来下次启动还原
        let saved = try JSONDecoder().decode(AppRelease.self, from: JSONEncoder().encode(release))
        XCTAssertEqual(saved, release)

        let noIPA = #"{"tag_name":"v0.1.6","html_url":"https://a","assets":[]}"#
        XCTAssertNil(AppRelease(github: Data(noIPA.utf8)))
    }

    func testFetchLatest() async throws {
        let session = MockURLProtocol.makeSession()
        MockURLProtocol.reset(["/repos/awe0io/komari-ios/releases/latest": .json(200, #"""
        {"tag_name":"v1.0.0-build.7","html_url":"https://a","assets":[{"name":"K.ipa","browser_download_url":"https://a/K.ipa"}]}
        """#)])
        let release = try await AppRelease.latest(session: session)
        XCTAssertEqual(release?.version, "1.0.0")

        MockURLProtocol.reset(["/repos/awe0io/komari-ios/releases/latest": .json(404, #"{"message":"Not Found"}"#)])
        let none = try await AppRelease.latest(session: session)
        XCTAssertNil(none)
    }

    func testSideloadLinks() throws {
        let ipa = URL(string: "https://github.com/x/download/v1/K.ipa?a=1&b=2")!
        let install = try XCTUnwrap(SideloadStore.sideStore.installURL(ipa: ipa))
        XCTAssertTrue(install.absoluteString.hasPrefix("sidestore://install?url=https%3A%2F%2Fgithub.com"))
        let components = try XCTUnwrap(URLComponents(url: install, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.queryItems?.first?.value, ipa.absoluteString)

        XCTAssertEqual(SideloadStore.allCases, [.sideStore, .altStore])
        XCTAssertEqual(SideloadStore.altStore.addSourceURL(AppRelease.sourceURL)?.host, "source")
    }
}
