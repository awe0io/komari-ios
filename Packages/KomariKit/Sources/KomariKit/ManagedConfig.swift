import Foundation

// 面板网页后台里“由声明生成的设置表单”：插件设置、通知渠道（Telegram、Bark……）的地址和密钥都是这一种。
// 面板给出一组声明（键、名字、类型、选项、默认值）和已保存的值，App 照着声明画原生表单，改完整份存回去。

// MARK: - 任意 JSON 的读取

extension JSONValue: Decodable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }
}

public extension JSONValue {
    /// 当成文字显示：数字去掉多余的 .0，布尔写成 true / false。
    var text: String {
        switch self {
        case .null: ""
        case .bool(let value): value ? "true" : "false"
        case .int(let value): String(value)
        case .double(let value): KomariFormat.plainNumber(value)
        case .string(let value): value
        case .array, .object:
            (try? String(decoding: JSONEncoder().encode(self), as: UTF8.self)) ?? ""
        }
    }

    var bool: Bool {
        switch self {
        case .bool(let value): value
        case .int(let value): value != 0
        case .double(let value): value != 0
        case .string(let value): ["true", "1", "yes", "on"].contains(value.lowercased())
        default: false
        }
    }

    /// 能当数字用的值。NaN、无穷大不算（JSON 里写不出来）；文字允许用逗号当小数点。
    var number: Double? {
        let value: Double?
        switch self {
        case .int(let int): value = Double(int)
        case .double(let double): value = double
        case .string(let text):
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            value = Double(trimmed) ?? Double(trimmed.replacingOccurrences(of: ",", with: "."))
        case .bool(let flag): value = flag ? 1 : 0
        default: value = nil
        }
        guard let value, value.isFinite else { return nil }
        return value
    }

    /// 选服务器、选延迟任务的值：面板读出来是数组，存的时候是 JSON 文本，两种都认。
    var stringList: [String] {
        switch self {
        case .array(let items): return items.map(\.text).filter { !$0.isEmpty }
        case .string(let raw):
            guard let data = raw.data(using: .utf8),
                  let items = try? JSONDecoder().decode([JSONValue].self, from: data) else { return [] }
            return items.map(\.text).filter { !$0.isEmpty }
        default: return []
        }
    }
}

// MARK: - 声明

/// 表单里的一项。
public struct ManagedConfigItem: Decodable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case string, number, select, toggle = "switch", title, textbox, richtext
        case nodes, pingTasks = "pingtasks"
        case unknown
    }

    public var id: String { key.isEmpty ? "title-\(name)" : key }
    public var key: String
    public var name: String
    public var kind: Kind
    public var required: Bool
    public var options: [String]
    public var defaultValue: JSONValue?
    public var help: String?

    public init(key: String, name: String, kind: Kind, required: Bool = false, options: [String] = [],
                defaultValue: JSONValue? = nil, help: String? = nil) {
        self.key = key
        self.name = name
        self.kind = kind
        self.required = required
        self.options = options
        self.defaultValue = defaultValue
        self.help = help
    }

    private enum CodingKeys: String, CodingKey { case key, name, type, required, options, `default`, help }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = (try? c.decodeIfPresent(String.self, forKey: .key)) ?? ""
        let title = (try? c.decodeIfPresent(LocalizedText.self, forKey: .name))?.text ?? ""
        name = title.isEmpty ? key : title
        let raw = ((try? c.decodeIfPresent(String.self, forKey: .type)) ?? "string").lowercased()
        kind = Kind(rawValue: raw) ?? .unknown
        required = (try? c.decodeIfPresent(Bool.self, forKey: .required)) ?? false
        let optionText = (try? c.decodeIfPresent(String.self, forKey: .options)) ?? ""
        options = optionText.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        defaultValue = try? c.decodeIfPresent(JSONValue.self, forKey: .default)
        let helpText = (try? c.decodeIfPresent(LocalizedText.self, forKey: .help))?.text ?? ""
        help = helpText.isEmpty ? nil : helpText
    }

    /// 和面板一样的默认值：下拉框没写默认就取第一个选项。
    public var fallback: JSONValue {
        if let defaultValue, defaultValue != .null {
            if kind == .select, defaultValue.text.isEmpty, let first = options.first { return .string(first) }
            return defaultValue
        }
        switch kind {
        case .number: return .int(0)
        case .toggle: return .bool(false)
        case .select: return .string(options.first ?? "")
        case .nodes, .pingTasks: return .array([])
        default: return .string("")
        }
    }

    /// 看起来是密钥的项，输入时打点隐藏。
    public var isSecret: Bool {
        let lower = key.lowercased()
        return ["password", "secret", "token", "apikey", "api_key", "key"].contains { lower.hasSuffix($0) }
            && kind == .string
    }
}

/// 插件、通知渠道清单里的 `configuration`：`{type: "managed", data: [项…]}`。
/// 别的类型（raw、redirect）不是表单，当作没有项。
public struct ManagedConfigDeclaration: Decodable, Hashable, Sendable {
    public var items: [ManagedConfigItem]

    private enum CodingKeys: String, CodingKey { case type, data }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = (((try? c.decodeIfPresent(String.self, forKey: .type)) ?? nil) ?? "managed").lowercased()
        let declared = ((try? c.decodeIfPresent([ManagedConfigItem].self, forKey: .data)) ?? nil) ?? []
        items = (type.isEmpty || type == "managed") ? declared : []
    }

    public var hasFields: Bool {
        items.contains { $0.kind != .title && !$0.key.isEmpty }
    }
}

/// 一份表单：声明加上已保存的值。
public struct ManagedConfig: Decodable, Hashable, Sendable {
    public var items: [ManagedConfigItem]
    public var values: [String: JSONValue]

    public init(items: [ManagedConfigItem], values: [String: JSONValue]) {
        self.items = items
        self.values = values
    }

    private enum CodingKeys: String, CodingKey { case configuration, data }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? c.decodeIfPresent(ManagedConfigDeclaration.self, forKey: .configuration))?.items ?? []
        values = ((try? c.decodeIfPresent([String: JSONValue].self, forKey: .data)) ?? nil) ?? [:]
    }

    /// 有能填的项（不只是小标题）。
    public var hasFields: Bool {
        items.contains { $0.kind != .title && !$0.key.isEmpty }
    }

    public func value(_ item: ManagedConfigItem) -> JSONValue {
        values[item.key] ?? item.fallback
    }

    /// 必填但还空着的项。
    public var missingRequired: [ManagedConfigItem] {
        items.filter { item in
            guard item.required, !item.key.isEmpty, item.kind != .title else { return false }
            switch item.kind {
            case .nodes, .pingTasks: return value(item).stringList.isEmpty
            case .toggle: return false
            case .number: return value(item).text.trimmingCharacters(in: .whitespaces).isEmpty
            default: return value(item).text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
    }

    /// 数字项里填了但不是数字的（比如只输了“-”）。这时先不保存，免得把文字存成数字项的值。
    public var invalidNumbers: [ManagedConfigItem] {
        items.filter { item in
            guard item.kind == .number, !item.key.isEmpty else { return false }
            let current = value(item)
            return !current.text.trimmingCharacters(in: .whitespaces).isEmpty && current.number == nil
        }
    }

    /// 能提交：必填的都填了，数字项都是数字。
    public var isComplete: Bool {
        missingRequired.isEmpty && invalidNumbers.isEmpty
    }

    /// 存回面板的整份数据：面板整份覆盖，所以没改的项也要带上；
    /// 选服务器、选延迟任务的项面板按 JSON 文本存。
    public var payload: [String: JSONValue] {
        var out = values
        for item in items where !item.key.isEmpty && item.kind != .title {
            let current = value(item)
            switch item.kind {
            case .nodes:
                let ids = current.stringList.map { JSONValue.string($0) }
                out[item.key] = .string(JSONValue.array(ids).text)
            case .pingTasks:
                let ids = current.stringList.compactMap { Int64($0) }.map { JSONValue.int($0) }
                out[item.key] = .string(JSONValue.array(ids).text)
            case .number:
                // 清空了的可选数字项用声明里的默认值（没有就是 0，和面板一样），不把空文字存进去
                let number = current.number ?? item.fallback.number ?? 0
                out[item.key] = number.rounded() == number && abs(number) < 1e15 ? .int(Int64(number)) : .double(number)
            case .toggle:
                out[item.key] = .bool(current.bool)
            default:
                out[item.key] = current
            }
        }
        return out
    }
}

// MARK: - 插件自带的页面

/// 插件声明的页面：放在插件目录里的网页，或者跳到面板上的一个路径。
public struct PluginPage: Decodable, Identifiable, Hashable, Sendable {
    public var id: String { (file ?? "") + "|" + (url ?? "") }
    public var file: String?
    public var title: String
    public var type: String
    public var url: String?
    public var visibility: String

    public init(file: String?, title: String, type: String = "iframe", url: String? = nil, visibility: String = "admin") {
        self.file = file
        self.title = title
        self.type = type
        self.url = url
        self.visibility = visibility
    }

    private enum CodingKeys: String, CodingKey { case file, title, type, url, visibility }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        file = try? c.decodeIfPresent(String.self, forKey: .file)
        title = (try? c.decodeIfPresent(LocalizedText.self, forKey: .title))?.text ?? ""
        type = ((try? c.decodeIfPresent(String.self, forKey: .type)) ?? nil)?.lowercased() ?? "iframe"
        if type.isEmpty { type = "iframe" }
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        visibility = ((try? c.decodeIfPresent(String.self, forKey: .visibility)) ?? nil)?.lowercased() ?? "admin"
        if visibility.isEmpty { visibility = "admin" }
    }

    public func displayTitle(fallback: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? fallback : trimmed
    }

    /// 页面的完整地址。插件目录里的文件走 `/api/admin/plugin/<short>/<file>`；
    /// 跳转类只认面板自己的站内路径，指向别的网站的不打开。
    public func address(plugin short: String, panel: URL) -> URL? {
        if type == "redirect" {
            guard let path = url?.trimmingCharacters(in: .whitespaces), path.hasPrefix("/"), !path.hasPrefix("//"),
                  !path.contains("\\") else { return nil }
            // 和面板一样不认“..”：面板装在子路径下时不能借它跳出去。
            // PanelWeb.url 会原样保留“%xx”，所以按解码后的再查一遍（%2e%2e、%2f、%5c）
            let route = path.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? path
            guard !Self.escapes(route) else { return nil }
            return PanelWeb.url(panel, path: path)
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        guard !short.isEmpty, short != ".", short != "..", short.unicodeScalars.allSatisfy(allowed.contains),
              let file = file?.trimmingCharacters(in: .whitespaces), !file.isEmpty,
              !Self.escapes(file) else { return nil }
        let trimmed = file.hasPrefix("/") ? String(file.dropFirst()) : file
        return PanelWeb.url(panel, path: "/api/admin/plugin/\(short)/\(trimmed)")
    }

    /// 路径能不能跑出所在目录：带反斜杠，或者有“..”段。百分号转义一层层解开再看（%252e 解两次才是“.”）。
    static func escapes(_ path: String) -> Bool {
        var current = path
        for _ in 0..<4 {
            if current.contains("\\") || current.split(separator: "/").contains("..") { return true }
            guard let decoded = current.removingPercentEncoding else { return true }
            if decoded == current { return false }
            current = decoded
        }
        // 转义套了太多层，不像正常路径
        return true
    }
}

// MARK: - 面板网页

/// 面板网页上的地址。App 内嵌网页时用来判断哪些链接留在 App 里打开。
public enum PanelWeb {
    /// 网页后台首页。
    public static func admin(_ panel: URL) -> URL {
        url(panel, path: "/admin")
    }

    /// 在面板地址后面接一个站内路径；面板装在子路径下时也对。
    public static func url(_ panel: URL, path: String) -> URL {
        var base = panel.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        let suffix = path.hasPrefix("/") ? path : "/" + path
        // “#”后面是片段（前端路由常用），分开转义，不能把“#”本身转成 %23
        let parts = suffix.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        // 已经转义过的“%xx”原样保留，只转义空格、中文这些还没转义的字符
        let allowed = CharacterSet.urlFragmentAllowed.union(CharacterSet(charactersIn: "%"))
        func encode(_ text: Substring) -> String {
            String(text).addingPercentEncoding(withAllowedCharacters: allowed) ?? String(text)
        }
        var encoded = encode(parts[0])
        if parts.count > 1 { encoded += "#" + encode(parts[1]) }
        return URL(string: base + encoded) ?? panel
    }

    /// 是不是这个面板自己的页面（同协议、同主机、同端口）。
    public static func isSameSite(_ url: URL, as panel: URL) -> Bool {
        guard let scheme = url.scheme, let host = url.host else { return false }
        return isSameOrigin(scheme: scheme, host: host, port: url.port, as: panel)
    }

    /// 按协议、主机、端口判断是不是面板自己（网页里的 `WKSecurityOrigin` 用这个）。
    /// IPv6 地址带不带方括号都认；端口 nil 或 0 表示协议默认端口。
    public static func isSameOrigin(scheme: String, host: String, port: Int?, as panel: URL) -> Bool {
        guard let panelScheme = panel.scheme?.lowercased(), let panelHost = panel.host else { return false }
        let scheme = scheme.lowercased()
        let explicit = port.flatMap { $0 == 0 ? nil : $0 }
        return scheme == panelScheme
            && bare(host) == bare(panelHost)
            && (explicit ?? defaultPort(scheme)) == (panel.port ?? defaultPort(panelScheme))
    }

    /// WebKit 内容规则（JSON）：拦下发往面板这台主机的所有请求，再放行面板自己的协议和端口。
    /// Cookie 不分端口，同主机别的端口上的服务能收到面板的会话 Cookie；页面和框在导航策略里拦，
    /// 图片、脚本、fetch 这些子资源只能用内容规则拦。WebKit 的规则正则不支持“|”和“{n}”，所以拆成几条。
    public static func sameHostBlockingRules(_ panel: URL) -> String? {
        guard let scheme = panel.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let rawHost = panel.host, !rawHost.isEmpty else { return nil }
        var host = bare(rawHost)
        if host.contains(":") { host = "[\(host)]" }
        let escapedHost = escapeRegex(host)
        let socket = scheme == "https" ? "wss" : "ws"
        let port: String
        if let explicit = panel.port, explicit != defaultPort(scheme) {
            port = ":\(explicit)"
        } else {
            port = "(:\(defaultPort(scheme)))?"
        }
        let rules: [[String: Any]] = [
            ["trigger": ["url-filter": "^https?://\(escapedHost)[:/]"], "action": ["type": "block"]],
            ["trigger": ["url-filter": "^wss?://\(escapedHost)[:/]"], "action": ["type": "block"]],
            ["trigger": ["url-filter": "^\(scheme)://\(escapedHost)\(port)/"], "action": ["type": "ignore-previous-rules"]],
            ["trigger": ["url-filter": "^\(socket)://\(escapedHost)\(port)/"], "action": ["type": "ignore-previous-rules"]],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func escapeRegex(_ text: String) -> String {
        let special = Set(".[]()*+?^$\\|{}")
        return String(text.flatMap { special.contains($0) ? ["\\", $0] : [$0] })
    }

    /// 网页里 `location.origin` 的写法：协议://主机[:端口]，默认端口省略，IPv6 加方括号。
    public static func origin(_ panel: URL) -> String {
        let scheme = panel.scheme?.lowercased() ?? "https"
        var host = bare(panel.host ?? "")
        if host.contains(":") { host = "[\(host)]" }
        if let port = panel.port, port != defaultPort(scheme) { return "\(scheme)://\(host):\(port)" }
        return "\(scheme)://\(host)"
    }

    /// 是不是面板的退出登录地址（`GET /api/logout`）。网页后台里点退出会把 App 自己的会话也删掉，要拦下来。
    public static func isLogout(_ url: URL, panel: URL) -> Bool {
        guard isSameSite(url, as: panel) else { return false }
        let target = PanelWeb.url(panel, path: "/api/logout").path
        return url.path == target || url.path == target + "/"
    }

    /// 同一台主机（不管端口）。同主机别的端口上的服务能收到面板的 Cookie，要单独拦。
    public static func isSameHost(_ url: URL, as panel: URL) -> Bool {
        guard let host = url.host, let panelHost = panel.host else { return false }
        return bare(host) == bare(panelHost)
    }

    private static func bare(_ host: String) -> String {
        var text = host.lowercased()
        if text.hasPrefix("["), text.hasSuffix("]") { text = String(text.dropFirst().dropLast()) }
        return text
    }

    private static func defaultPort(_ scheme: String) -> Int {
        scheme == "https" ? 443 : 80
    }
}

// MARK: - 接口

public extension KomariClient {
    /// 插件的设置表单。
    func pluginConfiguration(_ short: String) async throws -> ManagedConfig {
        try await rpcPlain(ManagedConfig.self, method: "admin:getPluginConfiguration",
                           params: .object(["short": .string(short)]))
    }

    /// 存插件设置，面板存完会重新加载插件。
    func setPluginConfiguration(_ short: String, values: [String: JSONValue]) async throws {
        try await rpcVoid(method: "admin:setPluginConfiguration",
                          params: .object(["short": .string(short), "data": .object(values)]))
    }

    /// 通知渠道的设置表单（地址、密钥……）。
    func channelConfiguration(_ id: String) async throws -> ManagedConfig {
        try await rpcPlain(ManagedConfig.self, method: "admin:getNotificationChannelConfiguration",
                           params: .object(["id": .string(id)]))
    }

    func setChannelConfiguration(_ id: String, values: [String: JSONValue]) async throws {
        try await rpcVoid(method: "admin:setNotificationChannelConfiguration",
                          params: .object(["id": .string(id), "data": .object(values)]))
    }

    /// 用面板当前的通知方式发一条自定义通知。
    func sendNotification(title: String, message: String) async throws {
        try await rpcVoid(method: "admin:sendNotification",
                          params: .object(["event": .object([
                              "event": .string(title),
                              "message": .string(message),
                          ])]))
    }
}
