import Foundation
import Security

/// Telegram API 金鑰（api_id / api_hash）。
/// 優先使用編譯時寫入 Info.plist 的值；沒有的話使用者可在 App 內輸入，存到這台 Mac 的 Keychain。
enum ApiKeyStore {
    struct Keys: Codable {
        let apiId: Int
        let apiHash: String
    }

    private static let service = "com.friday.MyTelegram.apikeys"
    private static let account = "telegram"

    static func load() -> Keys? {
        let info = Bundle.main.infoDictionary ?? [:]
        if let id = Int(info["TGApiId"] as? String ?? ""), id != 0,
           let hash = info["TGApiHash"] as? String, !hash.isEmpty {
            return Keys(apiId: id, apiHash: hash)
        }
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(Keys.self, from: data)
    }

    static func save(_ keys: Keys) throws {
        SecItemDelete(query as CFDictionary)
        var q = query
        q[kSecValueData as String] = try JSONEncoder().encode(keys)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw LockError.keychain(status) }
    }

    /// 基本格式檢查：api_id 為正整數、api_hash 為 32 位十六進位
    static func validate(apiId: String, apiHash: String) -> Keys? {
        let hash = apiHash.trimmingCharacters(in: .whitespaces).lowercased()
        guard let id = Int(apiId.trimmingCharacters(in: .whitespaces)), id > 0,
              hash.count == 32, hash.allSatisfy(\.isHexDigit) else { return nil }
        return Keys(apiId: id, apiHash: hash)
    }

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
