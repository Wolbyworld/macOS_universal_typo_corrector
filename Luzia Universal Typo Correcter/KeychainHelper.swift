import CryptoKit
import Foundation
import Security

// The history key stays local. Only a digest of the per-host bearer is displayed for enrollment.
enum LocalKeys {
    enum Failure: Error { case unavailable, invalidItem, conflict }

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "luzia.Luzia-Universal-Typo-Correcter",
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: false
        ]
    }

    private static func read(_ name: String) throws -> Data? {
        var q = query(name)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(q as CFDictionary, &item)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = item as? Data else { throw Failure.unavailable }
        return data
    }

    private static func insert(_ bytes: Data, name: String) throws -> Data {
        var q = query(name)
        q[kSecValueData as String] = bytes
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let result = SecItemAdd(q as CFDictionary, nil)
        guard result == errSecSuccess || result == errSecDuplicateItem,
              let stored = try read(name) else { throw Failure.unavailable }
        return stored
    }

    private static func key(_ name: String, create: Bool) throws -> Data {
        let data: Data
        if let found = try read(name) {
            data = found
        } else {
            guard create else { throw Failure.unavailable }
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess
            else { throw Failure.unavailable }
            data = try insert(Data(bytes), name: name)
        }
        guard data.count == 32 else { throw Failure.invalidItem }
        return data
    }

    // Retire the old preferences only after a verified, non-overwriting migration.
    static func migrateLegacyItems() throws {
        for field in ["apiKey", "proxySecret"] {
            guard let old = UserDefaults.standard.string(forKey: field), !old.isEmpty else { continue }
            let bytes = Data(old.utf8)
            guard try insert(bytes, name: "legacy." + field) == bytes else { throw Failure.conflict }
            UserDefaults.standard.removeObject(forKey: field)
        }
    }

    static func historyKey(create: Bool) throws -> SymmetricKey {
        try SymmetricKey(data: key("history.v1", create: create))
    }

    static func token(host: String, create: Bool = false) throws -> String {
        try key("device.v2." + host, create: create).map { String(format: "%02x", $0) }.joined()
    }

    static func enrollmentID(host: String) throws -> String {
        let token = try token(host: host, create: true)
        return SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
