import Foundation
import Security

/// What only this phone may have: it is in no backup, and never on another one.
enum Kept {
    struct Failed: LocalizedError { var status: OSStatus; var errorDescription: String? { String(localized: "The phone didn’t keep the sign-in (\(status)).") } }

    private static func item(_ name: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.milim.fenir", kSecAttrAccount: name] }

    static func write(_ data: Data, as name: String) throws {
        remove(name)
        let new = item(name).merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        let status = SecItemAdd(new as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failed(status: status) }
    }

    static func read(_ name: String) -> Data? {
        var found: CFTypeRef?
        let asked = item(name).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        return SecItemCopyMatching(asked as CFDictionary, &found) == errSecSuccess ? found as? Data : nil
    }

    static func remove(_ name: String) { SecItemDelete(item(name) as CFDictionary) }
}
