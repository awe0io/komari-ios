import XCTest
@testable import KomariKit

final class DateTests: XCTestCase {
    func testNanosecondFraction() throws {
        let date = try XCTUnwrap(KomariDate.parse("2026-12-07T17:42:40.767691648Z"))
        XCTAssertEqual(date.timeIntervalSince1970, 1_796_665_360.767_691_648, accuracy: 0.000_01)
    }

    func testWithoutFraction() {
        XCTAssertEqual(KomariDate.parse("1970-01-01T00:00:00Z")?.timeIntervalSince1970, 0)
        XCTAssertEqual(KomariDate.parse("2000-03-01T00:00:00Z")?.timeIntervalSince1970, 951_868_800)
    }

    func testOffsets() {
        XCTAssertEqual(KomariDate.parse("2026-12-08T01:42:40+08:00"), KomariDate.parse("2026-12-07T17:42:40Z"))
        XCTAssertEqual(KomariDate.parse("2026-12-07T12:42:40-0500"), KomariDate.parse("2026-12-07T17:42:40Z"))
        XCTAssertEqual(KomariDate.parse("2026-12-07 17:42:40"), KomariDate.parse("2026-12-07T17:42:40Z"))
    }

    func testZeroTimeIsNotMeaningful() throws {
        let zero = try XCTUnwrap(KomariDate.parse("0001-01-01T00:00:00Z"))
        XCTAssertFalse(zero.isMeaningful)
        XCTAssertTrue(try XCTUnwrap(KomariDate.parse("2027-01-01T00:00:00Z")).isMeaningful)
    }

    func testGarbage() {
        XCTAssertNil(KomariDate.parse(""))
        XCTAssertNil(KomariDate.parse("yesterday"))
        XCTAssertNil(KomariDate.parse("2026-13-01T00:00:00Z"))
        XCTAssertNil(KomariDate.parse("2026-12-07T17:42:40Q"))
        XCTAssertNil(KomariDate.parse("2026-02-31T00:00:00Z"))
        XCTAssertNil(KomariDate.parse("2026-12-07T17:42:40+08:x0"))
        XCTAssertNil(KomariDate.parse("2026-12-07T17:42:40Zjunk"))
        XCTAssertNil(KomariDate.parse("2026-12-07T17:42:40+0800 UTC"))
    }

    func testLeapDayAndShortOffset() {
        XCTAssertNotNil(KomariDate.parse("2028-02-29T00:00:00Z"))
        XCTAssertNil(KomariDate.parse("2026-02-29T00:00:00Z"))
        XCTAssertEqual(KomariDate.parse("2026-12-08T01:42:40+08"), KomariDate.parse("2026-12-07T17:42:40Z"))
    }
}

final class FormatTests: XCTestCase {
    func testBytes() {
        XCTAssertEqual(KomariFormat.bytes(0), "0 B")
        XCTAssertEqual(KomariFormat.bytes(512), "512 B")
        XCTAssertEqual(KomariFormat.bytes(1536), "1.50 KB")
        XCTAssertEqual(KomariFormat.bytes(13_709), "13.4 KB")
        XCTAssertEqual(KomariFormat.bytes(25_137_184_768), "23.4 GB")
        XCTAssertEqual(KomariFormat.bytes(155_929_832_448), "145 GB")
        XCTAssertEqual(KomariFormat.bytes(10_995_116_277_760), "10.0 TB")
        XCTAssertEqual(KomariFormat.bytes(-5), "0 B")
        XCTAssertEqual(KomariFormat.speed(8511), "8.31 KB/s")
    }

    func testPercent() {
        XCTAssertEqual(KomariFormat.percent(6.407), "6.4%")
        XCTAssertEqual(KomariFormat.percent(45.24), "45.2%")
        XCTAssertEqual(KomariFormat.percent(99.97), "100%")
        XCTAssertEqual(KomariFormat.percent(130), "100%")
        XCTAssertEqual(KomariFormat.percent(fraction: 0.5), "50.0%")
        XCTAssertEqual(KomariFormat.percent(.nan), "–")
    }

    func testDuration() {
        XCTAssertEqual(KomariFormat.duration(30), "不到 1 分钟")
        XCTAssertEqual(KomariFormat.duration(12 * 60), "12 分钟")
        XCTAssertEqual(KomariFormat.duration(3600), "1 小时")
        XCTAssertEqual(KomariFormat.duration(44_693), "12 小时 24 分钟")
        XCTAssertEqual(KomariFormat.duration(1_598_603), "18 天 12 小时")
        XCTAssertEqual(KomariFormat.duration(86_400 * 3), "3 天")
        XCTAssertEqual(KomariFormat.shortDuration(1_598_603), "18 天")
        XCTAssertEqual(KomariFormat.shortDuration(44_693), "12 小时")
    }

    func testOthers() {
        XCTAssertEqual(KomariFormat.latency(94.4), "94 ms")
        XCTAssertEqual(KomariFormat.latency(-1), "超时")
        XCTAssertEqual(KomariFormat.load(0.6), "0.60")
        XCTAssertEqual(KomariFormat.count(87), "87")
        XCTAssertEqual(KomariFormat.price(5.5, currency: "¥"), "¥5.50")
        XCTAssertEqual(KomariFormat.price(5.5, currency: ""), "$5.50")
        XCTAssertEqual(KomariFormat.billingCycle(days: 30), "月")
        XCTAssertEqual(KomariFormat.billingCycle(days: 365), "年")
        XCTAssertEqual(KomariFormat.billingCycle(days: 45), "45 天")
        XCTAssertEqual(KomariFormat.billingCycle(days: -1), "一次性")
    }
}

final class AddressTests: XCTestCase {
    private func strings(_ input: String) -> [String] {
        KomariAddress.candidates(from: input).map(\.absoluteString)
    }

    func testSchemeGiven() {
        XCTAssertEqual(strings("https://status.example.com/"), ["https://status.example.com"])
        XCTAssertEqual(strings("HTTP://10.0.0.2:25774"), ["http://10.0.0.2:25774"])
    }

    func testNoScheme() {
        XCTAssertEqual(strings(" status.example.com "), ["https://status.example.com", "http://status.example.com"])
    }

    func testCleansUpPastedWebAddresses() {
        XCTAssertEqual(strings("https://status.example.com/admin/"), ["https://status.example.com"])
        XCTAssertEqual(strings("https://status.example.com/#/instance/abc"), ["https://status.example.com"])
        XCTAssertEqual(strings("https://example.com/komari/?x=1"), ["https://example.com/komari"])
    }

    func testRejects() {
        XCTAssertEqual(strings(""), [])
        XCTAssertEqual(strings("ftp://example.com"), [])
        XCTAssertEqual(strings("not an address"), [])
        XCTAssertEqual(strings("https://"), [])
    }

    func testDisplay() {
        XCTAssertEqual(KomariAddress.display(URL(string: "http://10.0.0.2:25774")!), "10.0.0.2:25774")
        XCTAssertEqual(KomariAddress.display(URL(string: "https://example.com/komari")!), "example.com/komari")
    }
}

final class TrafficTests: XCTestCase {
    private func node(limit: Double?, type: String?) -> Node {
        var node = Node(uuid: "x", name: "x")
        node.trafficLimit = limit
        node.trafficLimitType = type
        return node
    }

    func testKinds() {
        XCTAssertEqual(node(limit: 100, type: "sum").trafficUsage(up: 10, down: 30)?.used, 40)
        XCTAssertEqual(node(limit: 100, type: "max").trafficUsage(up: 10, down: 30)?.used, 30)
        XCTAssertEqual(node(limit: 100, type: "min").trafficUsage(up: 10, down: 30)?.used, 10)
        XCTAssertEqual(node(limit: 100, type: "up").trafficUsage(up: 10, down: 30)?.used, 10)
        XCTAssertEqual(node(limit: 100, type: "down").trafficUsage(up: 10, down: 30)?.used, 30)
        XCTAssertEqual(node(limit: 100, type: nil).trafficUsage(up: 10, down: 30)?.used, 30)
        XCTAssertEqual(node(limit: 100, type: "sum").trafficUsage(up: 100, down: 30)?.fraction, 1)
    }

    func testNoLimit() {
        XCTAssertNil(node(limit: 0, type: "sum").trafficUsage(up: 1, down: 1))
        XCTAssertNil(node(limit: nil, type: nil).trafficUsage(up: 1, down: 1))
    }
}

final class HistoryTests: XCTestCase {
    func testAvailableRanges() {
        XCTAssertEqual(HistoryRange.available(preserveHours: 24), [.hour1, .hours6, .hours12, .day1])
        XCTAssertEqual(HistoryRange.available(preserveHours: 720).last, .days30)
        XCTAssertEqual(HistoryRange.available(preserveHours: nil).count, 4)
        XCTAssertEqual(HistoryRange.available(preserveHours: 0).count, 4)
    }

    private func records() -> [LoadRecord] {
        let decoder = JSONDecoder.komari()
        let data = Data(#"""
        [{"time":"2026-12-07T16:47:00Z","cpu":5,"ram":512,"ram_total":0,"disk":25,"disk_total":100,"net_in":10,"net_out":20,"connections":3,"connections_udp":1,"load":0.5},
         {"time":"2026-12-07T16:48:00Z","cpu":7,"ram":256,"ram_total":0,"disk":50,"disk_total":100,"net_in":30,"net_out":40,"connections":4,"connections_udp":2,"load":0.7}]
        """#.utf8)
        return try! decoder.decode([LoadRecord].self, from: data)
    }

    func testMemoryUsesNodeTotalWhenRecordHasNone() {
        var node = Node(uuid: "x")
        node.memTotal = 1024
        let points = LoadMetric.ram.points(from: records(), node: node)
        XCTAssertEqual(points.map(\.value), [50, 25])
        XCTAssertTrue(LoadMetric.ram.points(from: records(), node: nil).isEmpty)
    }

    func testTwoSeriesMetrics() {
        let network = LoadMetric.network.points(from: records(), node: nil)
        XCTAssertEqual(network.filter { $0.series == "下载" }.map(\.value), [10, 30])
        XCTAssertEqual(network.filter { $0.series == "上传" }.map(\.value), [20, 40])

        let connections = LoadMetric.connections.points(from: records(), node: nil)
        XCTAssertEqual(connections.filter { $0.series == "UDP" }.map(\.value), [1, 2])
        XCTAssertEqual(Set(connections.map(\.id)).count, connections.count, "点的 id 不能重复")
    }

    func testDiskAndCPU() {
        XCTAssertEqual(LoadMetric.disk.points(from: records(), node: nil).map(\.value), [25, 50])
        XCTAssertEqual(LoadMetric.cpu.points(from: records(), node: nil).map(\.value), [5, 7])
    }

    func testSummary() {
        let summary = SeriesSummary([1, 2, 6])
        XCTAssertEqual(summary?.average, 3)
        XCTAssertEqual(summary?.maximum, 6)
        XCTAssertNil(SeriesSummary([]))
    }

    func testThin() {
        let items = Array(0..<1000)
        let thinned = thin(items, limit: 100)
        XCTAssertEqual(thinned.count, 100)
        XCTAssertEqual(thinned.first, 0)
        XCTAssertEqual(thinned.last, 999)
        XCTAssertEqual(thin(Array(0..<10), limit: 100).count, 10)
    }

    func testMetricFormatting() {
        XCTAssertEqual(LoadMetric.cpu.format(12.34), "12.3%")
        XCTAssertEqual(LoadMetric.network.format(2048), "2.00 KB/s")
        XCTAssertEqual(LoadMetric.cpu.axisLabel(50), "50%")
    }
}

final class DownloadsTests: XCTestCase {
    func testSafeName() {
        XCTAssertEqual(Downloads.safeName("backup.zip"), "backup.zip")
        XCTAssertEqual(Downloads.safeName("../../etc/passwd"), "passwd")
        XCTAssertEqual(Downloads.safeName("..", fallback: "a.txt"), "a.txt")
        XCTAssertEqual(Downloads.safeName(".", fallback: ".."), "download")
        XCTAssertEqual(Downloads.safeName("C:\\Users\\a\\id_rsa"), "id_rsa")
        XCTAssertEqual(Downloads.safeName("a\u{0}b\nc"), "abc")
        XCTAssertEqual(Downloads.safeName("   "), "download")
    }

    func testDestinationStaysInside() throws {
        for name in ["..", "../x", "/", "a/../../b", "ok.txt"] {
            let url = try Downloads.destination(for: name)
            let folder = url.deletingLastPathComponent()
            XCTAssertEqual(folder.deletingLastPathComponent().standardizedFileURL.path, Downloads.root.standardizedFileURL.path, name)
            Downloads.discard(url)
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), name)
        }
    }

    func testDiscardIgnoresOutside() throws {
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let file = outside.appendingPathComponent("keep.txt")
        try Data("x".utf8).write(to: file)
        Downloads.discard(file)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        try FileManager.default.removeItem(at: outside)
    }
}

final class ChartThinningTests: XCTestCase {
    private func series(_ values: [Double], name: String = "CPU", segment: Int = 0) -> [ChartPoint] {
        values.enumerated().map { ChartPoint(time: Date(timeIntervalSince1970: Double($0.offset)), value: $0.element, series: name, segment: segment) }
    }

    func testKeepsShortPeak() {
        var values = Array(repeating: 5.0, count: 5000)
        values[2_345] = 100
        let thinned = thinPreservingPeaks(series(values), limit: 360)
        XCTAssertLessThanOrEqual(thinned.count, 362)
        XCTAssertEqual(thinned.map(\.value).max(), 100, "短暂的峰值要留着")
        XCTAssertEqual(thinned.first?.time, Date(timeIntervalSince1970: 0))
        XCTAssertEqual(thinned.last?.time, Date(timeIntervalSince1970: 4_999))
        XCTAssertEqual(thinned.map(\.time), thinned.map(\.time).sorted(), "时间顺序不变")
    }

    func testKeepsSeriesTogether() {
        let points = zip(series((0..<1000).map { Double($0 % 7) }, name: "下载"),
                         series((0..<1000).map { Double($0 % 5) }, name: "上传"))
            .flatMap { [$0, $1] }
        let thinned = thinPreservingPeaks(points, limit: 200)
        XCTAssertEqual(Set(thinned.map(\.series)), ["下载", "上传"])
        XCTAssertLessThanOrEqual(Set(thinned.map(\.time)).count, 202)
        // 留下的每个时刻两条线都在，按住图表时两个数值都能看到
        for time in Set(thinned.map(\.time)) {
            XCTAssertEqual(thinned.filter { $0.time == time }.count, 2)
        }
    }

    func testFrequentLossStaysBounded() {
        // 成功、成功、丢包反复出现：上万段也不能超出上限
        var points: [ChartPoint] = []
        var segment = 0
        for i in 0..<30_000 {
            if i % 3 == 2 { segment += 1; continue }
            points.append(ChartPoint(time: Date(timeIntervalSince1970: Double(i)), value: Double(i % 11), series: "延迟", segment: segment))
        }
        let thinned = thinPreservingPeaks(points, limit: 360)
        XCTAssertLessThanOrEqual(thinned.count, 362)
        XCTAssertGreaterThan(Set(thinned.map(\.segment)).count, 1, "段号跟着点走，断开的地方还在")
    }

    func testSmallInputUntouched() {
        let points = series([1, 2, 3])
        XCTAssertEqual(thinPreservingPeaks(points, limit: 360), points)
    }
}

final class SamePanelTests: XCTestCase {
    private func same(_ a: String, _ b: String, upgrade: Bool = false) -> Bool {
        KomariAddress.isSamePanel(URL(string: a)!, URL(string: b)!, allowingUpgrade: upgrade)
    }

    func testDefaultPortsAndSlashes() {
        XCTAssertTrue(same("https://Panel.test", "https://panel.test:443/"))
        XCTAssertTrue(same("http://panel.test:80/mon/", "http://panel.test/mon"))
        XCTAssertTrue(same("http://[::1]:25774", "http://[::1]:25774/"))
        XCTAssertFalse(same("https://panel.test", "https://panel.test:8443"))
        XCTAssertFalse(same("https://panel.test/a", "https://panel.test/b"))
        XCTAssertFalse(same("https://panel.test", "https://panel.test.evil"))
    }

    func testUpgradeOnlyWhenAllowed() {
        XCTAssertFalse(same("http://panel.test", "https://panel.test"))
        XCTAssertTrue(same("http://panel.test", "https://panel.test", upgrade: true))
        XCTAssertTrue(same("http://panel.test:8080", "https://panel.test:8080", upgrade: true))
        XCTAssertFalse(same("https://panel.test", "http://panel.test", upgrade: true))
        XCTAssertFalse(same("http://panel.test:8080", "https://panel.test", upgrade: true))
    }
}

final class SameHostRulesTests: XCTestCase {
    private func filters(_ panel: String) throws -> [String] {
        let json = try XCTUnwrap(PanelWeb.sameHostBlockingRules(URL(string: panel)!))
        let rules = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        return rules.compactMap { ($0["trigger"] as? [String: Any])?["url-filter"] as? String }
    }

    private func matches(_ pattern: String, _ url: String) -> Bool {
        url.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    func testDefaultPortPanel() throws {
        let f = try filters("https://panel.test/mon")
        XCTAssertEqual(f.count, 4)
        XCTAssertTrue(matches(f[0], "https://panel.test:8080/x.png"))
        XCTAssertFalse(matches(f[0], "https://panel.test.evil/x.png"))
        XCTAssertTrue(matches(f[2], "https://panel.test/mon/api"))
        XCTAssertFalse(matches(f[2], "https://panel.test:8080/x"))
        XCTAssertTrue(matches(f[3], "wss://panel.test/api/ws"))
    }

    func testExplicitPortAndIPv6() throws {
        let f = try filters("http://[::1]:25774")
        XCTAssertTrue(matches(f[0], "http://[::1]:8080/a"))
        XCTAssertTrue(matches(f[2], "http://[::1]:25774/a"))
        XCTAssertFalse(matches(f[2], "http://[::1]:8080/a"))
        XCTAssertTrue(matches(f[3], "ws://[::1]:25774/t"))
    }
}

final class BoundaryTests: XCTestCase {
    func testHugeNumbersDoNotCrash() {
        XCTAssertEqual(KomariFormat.clampedInt(1e300), .max)
        XCTAssertEqual(KomariFormat.clampedInt(-1e300), .min)
        XCTAssertEqual(KomariFormat.clampedInt(.nan), 0)
        XCTAssertEqual(KomariFormat.clampedInt(42.9), 42)
        XCTAssertFalse(KomariFormat.duration(1e300).isEmpty)
        XCTAssertFalse(KomariFormat.shortDuration(1e300).isEmpty)
        XCTAssertFalse(KomariFormat.latency(1e300).isEmpty)
        XCTAssertFalse(KomariFormat.count(-1e300).isEmpty)
        XCTAssertFalse(LoadMetric.cpu.axisLabel(1e300).isEmpty)
    }

    func testNonFinitePointsAreDropped() {
        let now = Date()
        let points = [
            ChartPoint(time: now, value: .nan, series: "a"),
            ChartPoint(time: now.addingTimeInterval(1), value: 1, series: "a"),
            ChartPoint(time: now.addingTimeInterval(2), value: .infinity, series: "a"),
        ]
        XCTAssertEqual(thinPreservingPeaks(points, limit: 360).map(\.value), [1])
    }

    func testIPv6Display() {
        XCTAssertEqual(KomariAddress.display(URL(string: "http://[::1]:25774")!), "[::1]:25774")
        XCTAssertEqual(KomariAddress.display(URL(string: "https://panel.test/mon")!), "panel.test/mon")
    }

    func testScriptDomainScheme() {
        let panel = URL(string: "https://panel.test")!
        XCTAssertEqual(AgentInstall.endpoint(scriptDomain: "httpbin.org", panel: panel), "http://httpbin.org")
        XCTAssertEqual(AgentInstall.endpoint(scriptDomain: "HTTPS://a.test/", panel: panel), "HTTPS://a.test")
    }
}
