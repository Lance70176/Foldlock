import CommonCrypto
import Foundation
import Security

/// 密碼類型：4 / 6 / 8 位數字，或不限長度（可含英文、符號）
enum PasscodeKind: String, CaseIterable, Identifiable, Codable {
    case four, six, eight, custom

    var id: String { rawValue }

    /// 固定長度的數字密碼；custom 為 nil
    var digitCount: Int? {
        switch self {
        case .four: return 4
        case .six: return 6
        case .eight: return 8
        case .custom: return nil
        }
    }

    var label: String {
        switch self {
        case .four: return L("4 位數字")
        case .six: return L("6 位數字")
        case .eight: return L("8 位數字")
        case .custom: return L("不限長度")
        }
    }

    func isValid(_ code: String) -> Bool {
        if let n = digitCount {
            return code.count == n && code.allSatisfy(\.isASCIIDigit)
        }
        return !code.isEmpty
    }
}

extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}

/// 密碼欄位：主密碼，以及「自動登出密碼」（輸入後解鎖並登出）
enum PasscodeSlot: String {
    case main = "passcode"
    case duress = "duress-passcode"
}

/// 密碼只存「鹽 + PBKDF2-SHA256 雜湊」到 Keychain，不存明碼
enum PasscodeStore {
    private struct Record: Codable {
        let kind: PasscodeKind
        let salt: Data
        let hash: Data
        let iterations: UInt32
    }

    private static let service = "com.friday.MyTelegram.applock"
    private static let iterations: UInt32 = 100_000

    static func kind(_ slot: PasscodeSlot = .main) -> PasscodeKind? { load(slot)?.kind }

    static func save(_ code: String, kind: PasscodeKind, slot: PasscodeSlot = .main) throws {
        var salt = Data(count: 16)
        let status = salt.withUnsafeMutableBytes {
            SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!)
        }
        guard status == errSecSuccess else { throw LockError.keychain(status) }
        let record = Record(
            kind: kind, salt: salt,
            hash: derive(code, salt: salt, iterations: iterations),
            iterations: iterations
        )
        try write(JSONEncoder().encode(record), slot: slot)
    }

    static func verify(_ code: String, slot: PasscodeSlot = .main) -> Bool {
        guard let r = load(slot) else { return false }
        return constantTimeEqual(derive(code, salt: r.salt, iterations: r.iterations), r.hash)
    }

    static func remove(_ slot: PasscodeSlot = .main) {
        SecItemDelete(query(slot) as CFDictionary)
    }

    // MARK: - Private

    private static func query(_ slot: PasscodeSlot) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: slot.rawValue,
        ]
    }

    private static func load(_ slot: PasscodeSlot) -> Record? {
        var q = query(slot)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    private static func write(_ data: Data, slot: PasscodeSlot) throws {
        SecItemDelete(query(slot) as CFDictionary)
        var q = query(slot)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw LockError.keychain(status) }
    }

    private static func derive(_ code: String, salt: Data, iterations: UInt32) -> Data {
        let password = Array(code.utf8).map { Int8(bitPattern: $0) }
        var out = Data(count: 32)
        out.withUnsafeMutableBytes { outPtr in
            salt.withUnsafeBytes { saltPtr in
                _ = CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    password, password.count,
                    saltPtr.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    iterations,
                    outPtr.bindMemory(to: UInt8.self).baseAddress, 32
                )
            }
        }
        return out
    }

    private static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(a, b) { diff |= x ^ y }
        return diff == 0
    }
}

enum LockError: LocalizedError {
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .keychain(let s):
            let msg = SecCopyErrorMessageString(s, nil) as String? ?? L("未知錯誤")
            return L("Keychain 錯誤：%@（%d）", msg, Int(s))
        }
    }
}
