import Foundation
import CryptoKit
import CommonCrypto
import Security

/// Optional passphrase encryption for backup files.
///
/// Design (reviewed against the swift-security skill):
/// - The passphrase is never stored. PBKDF2-HMAC-SHA256 (600,000 rounds, 16-byte random salt)
///   turns it into a 256-bit key; the key, its salt and round count are kept in the keychain so
///   nightly backups can be encrypted without asking. Like the Gemini key, the keychain item
///   comes back when the phone is restored from its own backup.
/// - Each file is sealed with AES-GCM and a fresh random nonce (CryptoKit picks it), with the
///   format name as authenticated data, so a file can't be altered or relabelled unnoticed.
/// - The encrypted file is still JSON (an envelope), so saving, sharing and restoring work as before.
/// - Opening uses the stored key when the salt matches; otherwise the passphrase is needed.
enum BackupCrypto {
    static let format = "pr-fitness-encrypted"
    static let version = 1
    static let rounds: UInt32 = 600_000
    static let minimumLength = 8
    private static let keychainKey = "backupEncryptionKey"
    private static let aad = Data("pr-fitness-encrypted-v1".utf8)

    enum Failure: LocalizedError {
        case needsPassphrase
        case wrongPassphrase
        case damaged
        case tooShort
        case randomFailed
        case derivationFailed

        var errorDescription: String? {
            switch self {
            case .needsPassphrase: return "This backup is encrypted. Enter its passphrase to open it."
            case .wrongPassphrase: return "That passphrase doesn't open this backup."
            case .damaged: return "The encrypted backup is damaged or incomplete."
            case .tooShort: return "Use a passphrase of at least \(BackupCrypto.minimumLength) characters."
            case .randomFailed: return "The phone couldn't create a secure random value. Try again."
            case .derivationFailed: return "The passphrase couldn't be turned into a key. Try again."
            }
        }
    }

    /// What's kept in the keychain.
    private struct StoredKey: Codable {
        let salt: String     // base64
        let rounds: UInt32
        let key: String      // base64, 32 bytes
    }

    /// The envelope written to the file.
    private struct Envelope: Codable {
        let format: String
        let v: Int
        let kdf: String
        let rounds: UInt32
        let salt: String     // base64
        let box: String      // base64 of AES-GCM combined (nonce + ciphertext + tag)
    }

    // MARK: Turning it on and off

    static var isOn: Bool { storedKey() != nil }

    /// Sets (or changes) the passphrase. Slow by design (about half a second), so call off the main actor.
    static func enable(passphrase: String) throws {
        guard passphrase.count >= minimumLength else { throw Failure.tooShort }
        let salt = try randomBytes(16)
        let key = try deriveKey(passphrase, salt: salt, rounds: rounds)
        let stored = StoredKey(salt: salt.base64EncodedString(), rounds: rounds,
                               key: key.withUnsafeBytes { Data($0) }.base64EncodedString())
        let json = try JSONEncoder().encode(stored)
        Keychain.set(keychainKey, String(decoding: json, as: UTF8.self))
        guard storedKey() != nil else { throw Failure.derivationFailed }
    }

    /// Stops encrypting new backups. Existing encrypted files still need the passphrase.
    static func disable() {
        Keychain.set(keychainKey, "")
    }

    // MARK: Sealing and opening

    /// Encrypts backup data if encryption is on; otherwise returns it unchanged.
    static func sealIfOn(_ plain: Data) throws -> Data {
        guard let stored = storedKey(), let keyData = Data(base64Encoded: stored.key) else { return plain }
        let box = try AES.GCM.seal(plain, using: SymmetricKey(data: keyData), authenticating: aad)
        guard let combined = box.combined else { throw Failure.damaged }
        let env = Envelope(format: format, v: version, kdf: "pbkdf2-sha256", rounds: stored.rounds,
                           salt: stored.salt, box: combined.base64EncodedString())
        return try JSONEncoder().encode(env)
    }

    static func isEncrypted(_ data: Data) -> Bool { envelope(data) != nil }

    /// Decrypts an encrypted backup (plain backups come back unchanged). Uses the stored key when
    /// it matches; otherwise needs `passphrase`. Call off the main actor when a passphrase is given.
    static func open(_ data: Data, passphrase: String? = nil) throws -> Data {
        guard let env = envelope(data) else { return data }
        guard env.v == version, env.kdf == "pbkdf2-sha256",
              let salt = Data(base64Encoded: env.salt), let combined = Data(base64Encoded: env.box),
              env.rounds >= 100_000, env.rounds <= 10_000_000 else { throw Failure.damaged }
        let key: SymmetricKey
        if let stored = storedKey(), stored.salt == env.salt, stored.rounds == env.rounds,
           let keyData = Data(base64Encoded: stored.key), passphrase == nil {
            key = SymmetricKey(data: keyData)
        } else if let passphrase, !passphrase.isEmpty {
            key = try deriveKey(passphrase, salt: salt, rounds: env.rounds)
        } else {
            throw Failure.needsPassphrase
        }
        let box: AES.GCM.SealedBox
        do { box = try AES.GCM.SealedBox(combined: combined) } catch { throw Failure.damaged }
        do {
            return try AES.GCM.open(box, using: key, authenticating: aad)
        } catch {
            throw passphrase == nil ? Failure.needsPassphrase : Failure.wrongPassphrase
        }
    }

    // MARK: Helpers

    private static func envelope(_ data: Data) -> Envelope? {
        guard let env = try? JSONDecoder().decode(Envelope.self, from: data), env.format == format else { return nil }
        return env
    }

    private static func storedKey() -> StoredKey? {
        guard let text = Keychain.get(keychainKey), !text.isEmpty,
              let stored = try? JSONDecoder().decode(StoredKey.self, from: Data(text.utf8)),
              let key = Data(base64Encoded: stored.key), key.count == 32 else { return nil }
        return stored
    }

    private static func randomBytes(_ count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else { throw Failure.randomFailed }
        return Data(bytes)
    }

    /// PBKDF2-HMAC-SHA256 to a 256-bit key. The passphrase is normalised so the same characters
    /// typed on another device give the same key.
    static func deriveKey(_ passphrase: String, salt: Data, rounds: UInt32) throws -> SymmetricKey {
        let password = Array(passphrase.precomposedStringWithCanonicalMapping.utf8)
        var derived = [UInt8](repeating: 0, count: 32)
        let status: Int32 = password.withUnsafeBufferPointer { pw in
            salt.withUnsafeBytes { saltBytes in
                pw.baseAddress!.withMemoryRebound(to: CChar.self, capacity: max(1, password.count)) { pwChars in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                         pwChars, password.count,
                                         saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                         CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
                                         &derived, derived.count)
                }
            }
        }
        guard status == kCCSuccess else { throw Failure.derivationFailed }
        return SymmetricKey(data: Data(derived))
    }
}
