import CryptoKit
import Foundation
import Security

/// What ties this phone to the person who is signed in: where their Fenir is, and what opens their notifications. It is
/// made at sign-in and gone at sign-out, so whatever is still on its way then can't be opened by the next person.
struct PhoneBinding: Codable, Equatable, Sendable {
    /// How the server knows this phone. A new one each time.
    let device: String
    let server: URL
    /// The session's.
    let secret: String
    let key: Data
    let auth: Data

    init(server: URL, secret: String) {
        device = UUID().uuidString.lowercased()
        self.server = server
        self.secret = secret
        key = P256.KeyAgreement.PrivateKey().rawRepresentation
        auth = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
    }
}

/// Where the binding is kept: in the keychain, for the app and its notification extension, on this phone only. It can be
/// read while the phone is locked, since that is when notifications come, but not before the first unlock after a restart.
enum Keychain {
    struct Refused: Error { let status: OSStatus }

    static let group = "group.com.milim.fenir"
    private static var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.milim.fenir.binding", kSecAttrAccount: "binding",
         kSecAttrAccessGroup: group, kSecUseDataProtectionKeychain: true]
    }

    static func save(_ binding: PhoneBinding) throws {
        try remove()
        var new = item
        new[kSecValueData] = try JSONEncoder().encode(binding)
        new[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(new as CFDictionary, nil)
        guard status == errSecSuccess else { throw Refused(status: status) }
    }

    static func binding() -> PhoneBinding? {
        var query = item, found: CFTypeRef?
        query[kSecReturnData] = true
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(PhoneBinding.self, from: data)
    }

    static func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Refused(status: status) }
    }
}
