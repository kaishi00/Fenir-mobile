import CryptoKit
import Foundation

/// Opens what Fenir's server sealed for this phone, as RFC 8291 has it (one record of aes128gcm). The relay and Apple
/// carry it and have no key.
enum Sealed {
    struct Broken: Error {}

    static func open(_ body: Data, key: P256.KeyAgreement.PrivateKey, auth: Data) throws -> Data {
        let body = [UInt8](body)
        // The salt, the size of a record, and the key of whoever sealed it, which it made for this one text.
        guard body.count > 86 + 16, body[20] == 65 else { throw Broken() }
        let salt = Data(body[0..<16]), theirs = Data(body[21..<86]), sealed = Data(body[86...])
        let secret = try key.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: theirs))
        let info = Data("WebPush: info\0".utf8) + key.publicKey.x963Representation + theirs
        let both = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: auth, sharedInfo: info, outputByteCount: 32)
        let derive = { (what: String, bytes: Int) in
            HKDF<SHA256>.deriveKey(inputKeyMaterial: both, salt: salt, info: Data("Content-Encoding: \(what)\0".utf8), outputByteCount: bytes)
        }
        let nonce = try AES.GCM.Nonce(data: derive("nonce", 12).withUnsafeBytes { Data($0) })
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: sealed.dropLast(16), tag: sealed.suffix(16))
        let plain = try AES.GCM.open(box, using: derive("aes128gcm", 16))
        // A 2 ends the text. Only zeros may follow.
        guard let end = plain.lastIndex(where: { $0 != 0 }), plain[end] == 2 else { throw Broken() }
        return Data(plain[plain.startIndex..<end])
    }
}
