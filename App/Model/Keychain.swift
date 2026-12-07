import Foundation
import Security

/// 存 API Key、密码和会话。只在本机，不随 iCloud 同步。
enum Keychain {
    private static let service = (Bundle.main.bundleIdentifier ?? "komari") + ".credentials"

    /// 演示模式下不碰钥匙串。
    nonisolated(unsafe) static var isDisabled = false

    static func get(_ account: String) -> String? {
        guard !isDisabled else { return nil }
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String?, for account: String) {
        guard !isDisabled else { return }
        let query = baseQuery(account)
        SecItemDelete(query as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var attributes = query
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
    }

    private static func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
