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

enum SecretKind: String {
    case apiKey
    case password
    case session
}

extension Instance {
    func secret(_ kind: SecretKind) -> String? {
        Keychain.get(account(kind))
    }

    func setSecret(_ value: String?, _ kind: SecretKind) {
        Keychain.set(value, for: account(kind))
    }

    func removeSecrets() {
        for kind in [SecretKind.apiKey, .password, .session] {
            Keychain.set(nil, for: account(kind))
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

    private func account(_ kind: SecretKind) -> String {
        "\(id.uuidString).\(kind.rawValue)"
    }
}
