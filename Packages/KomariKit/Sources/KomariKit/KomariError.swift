import Foundation

public enum KomariError: Error, Equatable, Sendable {
    case invalidAddress
    case notKomari
    case invalidCredentials
    case twoFactorRequired
    case invalidTwoFactorCode
    case passwordLoginDisabled
    case unauthorized(String?)
    case unsupported(String)
    case http(Int, String?)
    case server(String)
    case decoding(String)
    case transport(String)

    /// 登录信息有问题，需要用户重新填写。
    public var isAuthProblem: Bool {
        switch self {
        case .invalidCredentials, .twoFactorRequired, .invalidTwoFactorCode,
             .passwordLoginDisabled, .unauthorized:
            return true
        default:
            return false
        }
    }
}

extension KomariError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidAddress:
            return "地址格式不对，请填写打开面板网页时用的地址"
        case .notKomari:
            return "这个地址没有找到 Komari 面板"
        case .invalidCredentials:
            return "用户名或密码不对"
        case .twoFactorRequired:
            return "这个账号开启了两步验证，请填写验证码"
        case .invalidTwoFactorCode:
            return "两步验证码不对或已过期"
        case .passwordLoginDisabled:
            return "面板关闭了密码登录，请改用 API Key"
        case .unauthorized(let message):
            if let message, !message.isEmpty { return "没有权限：\(message)" }
            return "没有权限，请检查登录信息"
        case .unsupported(let what):
            return "面板版本过旧，不支持\(what)，请升级 Komari"
        case .http(let code, let message):
            if let message, !message.isEmpty { return "服务器返回 \(code)：\(message)" }
            return "服务器返回 \(code)"
        case .server(let message):
            return message
        case .decoding(let message):
            return "数据格式无法识别（\(message)）"
        case .transport(let message):
            return message
        }
    }
}

extension KomariError {
    /// 把服务端 `{"status":"error","message":"..."}` 里的英文消息翻译成具体的错误。
    static func fromResponse(status: Int, message: String?) -> KomariError {
        let lower = (message ?? "").lowercased()
        if lower.contains("2fa code is required") { return .twoFactorRequired }
        if lower.contains("invalid 2fa") { return .invalidTwoFactorCode }
        if lower.contains("invalid credentials") { return .invalidCredentials }
        if lower.contains("password login is disabled") { return .passwordLoginDisabled }
        switch status {
        case 401, 403:
            return .unauthorized(message)
        case 404:
            return .notKomari
        default:
            return .http(status, message)
        }
    }

    static func from(_ urlError: URLError) -> KomariError {
        switch urlError.code {
        case .timedOut:
            return .transport("连接超时，服务器没有回应")
        case .cannotFindHost, .dnsLookupFailed:
            return .transport("找不到这个地址的服务器")
        case .cannotConnectToHost:
            return .transport("无法连接到服务器，请检查地址和端口")
        case .notConnectedToInternet, .dataNotAllowed:
            return .transport("没有网络连接")
        case .networkConnectionLost:
            return .transport("网络连接中断")
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected:
            return .transport("HTTPS 证书有问题，无法建立安全连接")
        case .appTransportSecurityRequiresSecureConnection:
            return .transport("系统要求使用 HTTPS 连接")
        case .badURL, .unsupportedURL:
            return .invalidAddress
        default:
            return .transport("连接失败：\(urlError.localizedDescription)")
        }
    }
}
