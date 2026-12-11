import XCTest
@testable import KomariKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class ManagedConfigTests: XCTestCase {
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

    private static let pluginConfig = #"""
    {"jsonrpc":"2.0","id":1,"result":{
      "configuration":{"type":"managed","data":[
        {"key":"","name":{"zh_CN":"基本","en":"Basic"},"type":"title"},
        {"key":"session_days","name":{"zh-CN":"绑定有效期（天）","en":"Days"},"type":"number","default":365},
        {"key":"bot_token","name":"Bot Token","type":"string","required":true},
        {"key":"mode","name":"模式","type":"select","options":"fast, safe ,slow"},
        {"key":"enabled_flag","name":"开关","type":"switch"},
        {"key":"watch_nodes","name":"服务器","type":"nodes"},
        {"key":"tasks","name":"延迟任务","type":"pingtasks"}
      ]},
      "data":{"session_days":30,"watch_nodes":["u-1","u-2"],"tasks":"[3,4]","extra_key":"keep"}
    }}
    """#

    func testDecodesPluginConfigurationWithoutRenamingKeys() async throws {
        MockURLProtocol.reset(["/api/rpc2": .json(200, Self.pluginConfig)])
        let config = try await client().pluginConfiguration("komari-app")

        XCTAssertEqual(try lastCall().method, "admin:getPluginConfiguration")
        XCTAssertEqual(try lastCall().params["short"] as? String, "komari-app")

        XCTAssertEqual(config.items.map(\.kind), [.title, .number, .string, .select, .toggle, .nodes, .pingTasks])
        XCTAssertEqual(config.items[0].name, "基本")
        XCTAssertEqual(config.items[1].name, "绑定有效期（天）")
        XCTAssertEqual(config.items[3].options, ["fast", "safe", "slow"])
        XCTAssertTrue(config.items[2].isSecret)
        XCTAssertTrue(config.hasFields)

        // 键名原样保留，不变成驼峰
        XCTAssertEqual(config.values["session_days"], .int(30))
        XCTAssertEqual(config.value(config.items[1]).text, "30")
        // 没存过的取默认值：下拉框取第一个选项
        XCTAssertEqual(config.value(config.items[3]).text, "fast")
        XCTAssertEqual(config.value(config.items[5]).stringList, ["u-1", "u-2"])
        XCTAssertEqual(config.value(config.items[6]).stringList, ["3", "4"])
        XCTAssertEqual(config.missingRequired.map(\.key), ["bot_token"])
    }

    func testPayloadKeepsEveryKeyAndStoresSelectionsAsJSONText() async throws {
        MockURLProtocol.reset(["/api/rpc2": .json(200, Self.pluginConfig)])
        var config = try await client().pluginConfiguration("komari-app")
        config.values["bot_token"] = .string("abc")
        config.values["session_days"] = .string("90")

        let payload = config.payload
        XCTAssertEqual(payload["session_days"], .int(90))
        XCTAssertEqual(payload["bot_token"], .string("abc"))
        XCTAssertEqual(payload["mode"], .string("fast"))
        XCTAssertEqual(payload["enabled_flag"], .bool(false))
        XCTAssertEqual(payload["watch_nodes"], .string(#"["u-1","u-2"]"#))
        XCTAssertEqual(payload["tasks"], .string("[3,4]"))
        XCTAssertEqual(payload["extra_key"], .string("keep"))
        XCTAssertNil(payload[""])

        MockURLProtocol.reset(["/api/rpc2": .json(200, #"{"jsonrpc":"2.0","id":1,"result":null}"#)])
        try await client().setPluginConfiguration("komari-app", values: payload)
        let call = try lastCall()
        XCTAssertEqual(call.method, "admin:setPluginConfiguration")
        XCTAssertEqual(call.params["short"] as? String, "komari-app")
        let data = try XCTUnwrap(call.params["data"] as? [String: Any])
        XCTAssertEqual(data["session_days"] as? Int, 90)
        XCTAssertEqual(data["watch_nodes"] as? String, #"["u-1","u-2"]"#)
    }

    func testNonManagedConfigurationHasNoFields() throws {
        let json = #"{"configuration":{"type":"raw","data":"<html></html>"},"data":{}}"#
        let config = try JSONDecoder().decode(ManagedConfig.self, from: Data(json.utf8))
        XCTAssertTrue(config.items.isEmpty)
        XCTAssertFalse(config.hasFields)
    }

    func testChannelConfigurationAndSendNotification() async throws {
        MockURLProtocol.reset(["/api/rpc2": .json(200, #"""
        {"jsonrpc":"2.0","id":1,"result":{"configuration":{"data":[{"key":"chat_id","name":"Chat ID","type":"string"}]},"data":{"chat_id":"42"}}}
        """#)])
        let config = try await client().channelConfiguration("telegram")
        XCTAssertEqual(try lastCall().method, "admin:getNotificationChannelConfiguration")
        XCTAssertEqual(try lastCall().params["id"] as? String, "telegram")
        XCTAssertEqual(config.values["chat_id"], .string("42"))

        MockURLProtocol.reset(["/api/rpc2": .json(200, #"{"jsonrpc":"2.0","id":1,"result":null}"#)])
        try await client().sendNotification(title: "维护", message: "今晚 23 点重启")
        let call = try lastCall()
        XCTAssertEqual(call.method, "admin:sendNotification")
        let event = try XCTUnwrap(call.params["event"] as? [String: Any])
        XCTAssertEqual(event["event"] as? String, "维护")
        XCTAssertEqual(event["message"] as? String, "今晚 23 点重启")
    }

    func testPluginListCarriesPagesAndSettings() async throws {
        MockURLProtocol.reset(["/api/rpc2": .json(200, #"""
        {"jsonrpc":"2.0","id":1,"result":[{"short":"komari-app","name":{"zh-CN":"扫码绑定"},"enabled":true,"running":true,
          "configuration":{"type":"managed","data":[{"key":"session_days","type":"number"}]},
          "pages":[{"file":"pages/pair.html","title":{"zh-CN":"绑定 App"},"type":"iframe","visibility":"admin"},
                   {"type":"redirect","url":"/status","title":"状态"}]},
         {"short":"plain","name":"Plain","enabled":false,"running":false}]}
        """#)])
        let plugins = try await client().plugins()
        let app = try XCTUnwrap(plugins.first { $0.short == "komari-app" })
        XCTAssertTrue(app.hasSettings)
        XCTAssertEqual(app.pages.map(\.title), ["绑定 App", "状态"])
        XCTAssertEqual(app.pages[0].address(plugin: app.short, panel: base)?.absoluteString,
                       "https://panel.test/api/admin/plugin/komari-app/pages/pair.html")
        XCTAssertEqual(app.pages[1].address(plugin: app.short, panel: base)?.absoluteString, "https://panel.test/status")

        let plain = try XCTUnwrap(plugins.first { $0.short == "plain" })
        XCTAssertFalse(plain.hasSettings)
        XCTAssertTrue(plain.pages.isEmpty)
    }

    func testPanelWebAddresses() {
        let sub = URL(string: "https://example.com/komari/")!
        XCTAssertEqual(PanelWeb.admin(sub).absoluteString, "https://example.com/komari/admin")
        XCTAssertEqual(PanelWeb.admin(base).absoluteString, "https://panel.test/admin")

        // 跳到别的网站、往上跳目录的页面不打开
        XCTAssertNil(PluginPage(file: nil, title: "x", type: "redirect", url: "https://evil.test").address(plugin: "p", panel: base))
        XCTAssertNil(PluginPage(file: nil, title: "x", type: "redirect", url: "//evil.test/a").address(plugin: "p", panel: base))
        XCTAssertNil(PluginPage(file: "../../etc/passwd", title: "x").address(plugin: "p", panel: base))

        XCTAssertTrue(PanelWeb.isSameSite(URL(string: "https://panel.test:443/admin")!, as: base))
        XCTAssertFalse(PanelWeb.isSameSite(URL(string: "http://panel.test/admin")!, as: base))
        XCTAssertFalse(PanelWeb.isSameSite(URL(string: "https://other.test/admin")!, as: base))
        XCTAssertFalse(PanelWeb.isSameSite(URL(string: "https://panel.test:8443/admin")!, as: base))

        // 片段保留成片段，不转成 %23
        XCTAssertEqual(PanelWeb.url(base, path: "/status#details").absoluteString, "https://panel.test/status#details")
        XCTAssertEqual(PanelWeb.url(base, path: "/app?x=1#/route/a").fragment, "/route/a")
        XCTAssertEqual(PanelWeb.url(base, path: "/a b").absoluteString, "https://panel.test/a%20b")
        // 已经转义过的不再转一遍
        XCTAssertEqual(PanelWeb.url(base, path: "/a%20b?q=%E4%B8%AD").absoluteString, "https://panel.test/a%20b?q=%E4%B8%AD")

        XCTAssertNil(PluginPage(file: nil, title: "x", type: "redirect", url: "/../admin").address(plugin: "p", panel: base))
        XCTAssertNotNil(PluginPage(file: nil, title: "x", type: "redirect", url: "/status?x=..").address(plugin: "p", panel: base))
        XCTAssertNil(PluginPage(file: "a\\b.html", title: "x").address(plugin: "p", panel: base))
        XCTAssertNil(PluginPage(file: "index.html", title: "x").address(plugin: "..", panel: base))
        XCTAssertNil(PluginPage(file: "index.html", title: "x").address(plugin: "a/b", panel: base))
    }

    func testOriginCheckHandlesIPv6AndDefaultPorts() {
        let v6 = URL(string: "http://[fd00::1]:25774/")!
        XCTAssertTrue(PanelWeb.isSameOrigin(scheme: "http", host: "fd00::1", port: 25774, as: v6))
        XCTAssertTrue(PanelWeb.isSameOrigin(scheme: "http", host: "[FD00::1]", port: 25774, as: v6))
        XCTAssertFalse(PanelWeb.isSameOrigin(scheme: "http", host: "fd00::1", port: 80, as: v6))
        XCTAssertTrue(PanelWeb.isSameOrigin(scheme: "https", host: "panel.test", port: 0, as: base))
        XCTAssertTrue(PanelWeb.isSameOrigin(scheme: "HTTPS", host: "Panel.Test", port: 443, as: base))
        XCTAssertFalse(PanelWeb.isSameOrigin(scheme: "https", host: "panel.test", port: 8443, as: base))
        XCTAssertTrue(PanelWeb.isSameHost(URL(string: "http://panel.test:9000/")!, as: base))
        XCTAssertFalse(PanelWeb.isSameHost(URL(string: "https://other.test/")!, as: base))

        XCTAssertEqual(PanelWeb.origin(v6), "http://[fd00::1]:25774")
        XCTAssertEqual(PanelWeb.origin(URL(string: "https://Panel.Test:443/komari/")!), "https://panel.test")
        XCTAssertEqual(PanelWeb.origin(URL(string: "http://panel.test:8080")!), "http://panel.test:8080")

        let sub = URL(string: "https://example.com/komari/")!
        XCTAssertTrue(PanelWeb.isLogout(URL(string: "https://panel.test/api/logout")!, panel: base))
        XCTAssertTrue(PanelWeb.isLogout(URL(string: "https://example.com/komari/api/logout?x=1")!, panel: sub))
        XCTAssertFalse(PanelWeb.isLogout(URL(string: "https://panel.test/api/login")!, panel: base))
        XCTAssertFalse(PanelWeb.isLogout(URL(string: "https://other.test/api/logout")!, panel: base))
    }

    func testNumbersMustBeNumbersBeforeSaving() {
        let items = [
            ManagedConfigItem(key: "days", name: "Days", kind: .number, defaultValue: .int(7)),
            ManagedConfigItem(key: "limit", name: "Limit", kind: .number, required: true),
        ]
        var config = ManagedConfig(items: items, values: ["days": .string("-"), "limit": .int(3)])
        XCTAssertEqual(config.invalidNumbers.map(\.key), ["days"])
        XCTAssertFalse(config.isComplete)

        // 清空可选数字项：存默认值，不存空文字
        config.values["days"] = .string("")
        XCTAssertTrue(config.isComplete)
        XCTAssertEqual(config.payload["days"], .int(7))

        config.values["limit"] = .string(" ")
        XCTAssertEqual(config.missingRequired.map(\.key), ["limit"])

        XCTAssertNil(JSONValue.string("nan").number)
        XCTAssertNil(JSONValue.double(.infinity).number)
        XCTAssertEqual(JSONValue.string("1,5").number, 1.5)
    }

    func testPlainNumber() {
        XCTAssertEqual(KomariFormat.plainNumber(365), "365")
        XCTAssertEqual(KomariFormat.plainNumber(0.5), "0.5")
        XCTAssertEqual(KomariFormat.plainNumber(-2.25), "-2.25")
    }
}
