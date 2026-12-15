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

    /// 写入（nil 或空字符串是删除），返回成没成。
    /// 已有的条目原地更新，没有才新增：先删后加的话，删掉了却没加上，新旧凭据会一起丢。
    @discardableResult
    static func set(_ value: String?, for account: String) -> Bool {
        guard !isDisabled else { return true }
        let query = baseQuery(account)
        guard let value, !value.isEmpty else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let changes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(changes) { _, new in new } as CFDictionary, nil)
        }
        return status == errSecSuccess
    }

    private static func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
