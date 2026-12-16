import Foundation
import KomariKit

/// 登录方式。这个 App 给面板管理员用，没有游客。
enum AuthMode: String, Codable, CaseIterable, Identifiable {
    case password
    case apiKey
    /// 扫面板后台“绑定 App”页面的二维码，领到一个这台手机专属的会话
    case app

    var id: String { rawValue }

    var title: String {
        switch self {
        case .apiKey: return "API Key"
        case .password: return "账号密码"
        case .app: return "扫码绑定"
        }
    }

    var footer: String {
        switch self {
        case .apiKey: return "API Key 在面板后台的设置里生成。"
        case .password: return "用面板后台的管理员账号登录。密码只存在本机钥匙串里。"
        case .app: return "用面板后台“绑定 App”页面的二维码添加，不保存密码。在那个页面解绑后，这里要重新扫码。"
        }
    }

    /// 旧版本存过“游客”（guest）。读到认不出的值就当作还没填账号密码，首页会提示去登录。
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AuthMode(rawValue: raw) ?? .password
    }
}

/// 一个 Komari 面板的配置。密钥不放在这里，放钥匙串。
struct Instance: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var url: URL
    var auth: AuthMode = .password
    var username = ""

    var address: String { KomariAddress.display(url) }
}

extension AuthMode {
    /// 这种登录方式要用到的凭据。换登录方式时，其余的从钥匙串删掉。
    var secretKinds: Set<SecretKind> {
        switch self {
        case .apiKey: [.apiKey]
        case .password: [.password, .session]
        case .app: [.session]
        }
    }
}

enum SecretKind: String, CaseIterable {
    case apiKey
    case password
    case session
}

/// 钥匙串写不进去。
struct KeychainWriteError: LocalizedError {
    var errorDescription: String? { "没能把登录信息存进钥匙串，请再试一次。" }
}

extension Instance {
    func secret(_ kind: SecretKind) -> String? {
        Keychain.get(Self.account(id, kind))
    }

    /// 写入一项凭据（nil 是删除），返回成没成。
    @discardableResult
    func setSecret(_ value: String?, _ kind: SecretKind) -> Bool {
        Keychain.set(value, for: Self.account(id, kind))
    }

    /// 一次写入几项，有一项没写进去就把已写的改回原样再抛错：
    /// 不能留下一半新面板、一半旧面板的凭据（换地址时旧配置会带着新面板的凭据去请求旧地址）。
    func storeSecrets(_ secrets: [SecretKind: String]) throws {
        let previous = Dictionary(uniqueKeysWithValues: secrets.keys.map { ($0, secret($0)) })
        var written: [SecretKind] = []
        for (kind, value) in secrets {
            guard setSecret(value, kind) else {
                for done in written { setSecret(previous[done] ?? nil, done) }
                throw KeychainWriteError()
            }
            written.append(kind)
        }
    }

    func removeSecrets() {
        Self.removeSecrets(id: id)
    }

    /// 删掉不是 `kept` 的凭据：换了登录方式，旧方式的密钥别留在钥匙串里。
    func removeSecrets(except kept: Set<SecretKind>) {
        for kind in SecretKind.allCases where !kept.contains(kind) {
            setSecret(nil, kind)
        }
    }

    static func removeSecrets(id: UUID) {
        for kind in SecretKind.allCases {
            Keychain.set(nil, for: account(id, kind))
        }
    }

    /// 当前保存的凭据。账号密码方式用登录后拿到的会话。
    var credential: Credential {
        switch auth {
        case .apiKey:
            return secret(.apiKey).map(Credential.apiKey) ?? .none
        case .password, .app:
            return secret(.session).map(Credential.session) ?? .none
        }
    }

    private static func account(_ id: UUID, _ kind: SecretKind) -> String {
        "\(id.uuidString).\(kind.rawValue)"
    }
}
