import Foundation
import CommonCrypto
import Security

/// Chromium's "OSCrypt" on macOS: secrets in `Login Data` and `Cookies` are
/// AES-128-CBC encrypted with a key derived from a random password the browser
/// keeps in the login Keychain ("<Browser> Safe Storage").
///
/// - Key: PBKDF2-HMAC-SHA1(password, salt "saltysalt", 1003 rounds, 16 bytes)
/// - Ciphertext: "v10" + AES-128-CBC(key, IV = 16 × 0x20, PKCS#7)
/// - Values without the prefix are stored in the clear (very old profiles).
public struct ChromiumSafeStorage: Sendable {
    public let key: Data

    public init(key: Data) { self.key = key }

    public init(password: Data) { self.key = Self.deriveKey(password: password) }

    public static func deriveKey(password: Data) -> Data {
        let salt = Data("saltysalt".utf8)
        var key = Data(count: kCCKeySizeAES128)
        let keyCount = key.count
        let status = key.withUnsafeMutableBytes { keyBytes in
            password.withUnsafeBytes { pw in
                salt.withUnsafeBytes { s in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                         pw.baseAddress?.assumingMemoryBound(to: Int8.self), password.count,
                                         s.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count,
                                         CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003,
                                         keyBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), keyCount)
                }
            }
        }
        precondition(status == kCCSuccess, "PBKDF2 failed")
        return key
    }

    static let iv = Data(repeating: 0x20, count: kCCBlockSizeAES128)
    static let prefix = Data("v10".utf8)

    /// Decrypts a stored value. nil when it is "v10"-prefixed but doesn't decrypt
    /// with this key (wrong key, or a newer scheme Vane doesn't know).
    public func decrypt(_ blob: Data) -> Data? {
        guard blob.starts(with: Self.prefix) else { return blob }
        return Self.crypt(CCOperation(kCCDecrypt), Data(blob.dropFirst(Self.prefix.count)), key: key)
    }

    /// The inverse of `decrypt`, for test fixtures.
    public func encrypt(_ plain: Data) -> Data {
        Self.prefix + (Self.crypt(CCOperation(kCCEncrypt), plain, key: key) ?? Data())
    }

    private static func crypt(_ op: CCOperation, _ input: Data, key: Data) -> Data? {
        guard !input.isEmpty || op == CCOperation(kCCEncrypt) else { return Data() }
        var out = Data(count: input.count + kCCBlockSizeAES128)
        let outCapacity = out.count
        var moved = 0
        let status = out.withUnsafeMutableBytes { o in
            input.withUnsafeBytes { i in
                key.withUnsafeBytes { k in
                    iv.withUnsafeBytes { v in
                        CCCrypt(op, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                                k.baseAddress, key.count, v.baseAddress,
                                i.baseAddress, input.count, o.baseAddress, outCapacity, &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return out.prefix(moved)
    }

    // MARK: Keychain

    public enum KeychainError: Error, Equatable, Sendable {
        /// No "<Browser> Safe Storage" item: the browser never stored a secret.
        case notFound
        /// The user clicked Deny on the Keychain prompt (or it timed out).
        case denied
        case other(OSStatus)
    }

    /// Reads the browser's Safe Storage password from the login Keychain.
    /// macOS asks the user to allow this ("Vane wants to use your confidential
    /// information stored in “Arc Safe Storage”").
    public static func keychainPassword(service: String, account: String) throws(KeychainError) -> Data {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        switch status {
        case errSecSuccess:
            guard let data = out as? Data else { throw .other(status) }
            return data
        case errSecItemNotFound: throw .notFound
        case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed: throw .denied
        default: throw .other(status)
        }
    }
}
