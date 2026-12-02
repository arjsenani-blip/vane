import CryptoKit
import Foundation
import Security

/// Vane's own passkey authenticator, used when the app lacks Apple's browser-passkey entitlement
/// (every ad-hoc build). It speaks plain WebAuthn: ES256 keys made with CryptoKit, kept in the
/// Keychain on this Mac, "none" attestation. The caller (WebEngine's bridge) proves the user is
/// present with Touch ID and supplies the page's real origin; this type checks the relying party
/// against that origin and builds every byte the site verifies.
///
/// Passkeys made here live only in this Mac's Keychain: they are not iCloud Keychain passkeys,
/// so a site sees them as a new, device-bound passkey (backup flags clear).
public final class SoftwarePasskeys: Sendable {
    public struct Record: Codable, Sendable, Equatable {
        public var credentialID: Data
        public var rpID: String
        public var userHandle: Data
        public var userName: String
        public var displayName: String
        public var privateKey: Data      // P-256 raw representation
        public var created: Date
    }

    public enum Failure: Error, Equatable, Sendable {
        case notAllowed(String)        // NotAllowedError
        case security(String)          // SecurityError
        case notSupported(String)      // NotSupportedError
        case invalidState(String)      // InvalidStateError
        case storage(OSStatus)

        public var domName: String {
            switch self {
            case .notAllowed, .storage: "NotAllowedError"
            case .security: "SecurityError"
            case .notSupported: "NotSupportedError"
            case .invalidState: "InvalidStateError"
            }
        }
        public var message: String {
            switch self {
            case .notAllowed(let m), .security(let m), .notSupported(let m), .invalidState(let m): m
            case .storage(let s): "Keychain error \(s)"
            }
        }
    }

    public struct Registration: Sendable {
        public var credentialID: Data
        public var clientDataJSON: Data
        public var attestationObject: Data
        public var authenticatorData: Data
        public var publicKeyDER: Data
    }

    public struct Assertion: Sendable {
        public var credentialID: Data
        public var clientDataJSON: Data
        public var authenticatorData: Data
        public var signature: Data
        public var userHandle: Data
    }

    private let store: any PasskeyStore

    public init() { store = KeychainPasskeyStore() }
    init(store: any PasskeyStore) { self.store = store }

    // MARK: Relying party

    /// The RP ID a page at `origin` may use: `requested` (or the origin's host) when it is that host
    /// or a parent domain of it that is not a public suffix. Only https origins (and localhost) count.
    public static func validatedRPID(_ requested: String?, origin: URL) throws(Failure) -> String {
        guard let host = origin.host()?.lowercased(), !host.isEmpty else { throw .security("This page has no host.") }
        let secure = origin.scheme == "https" || (origin.scheme == "http" && (host == "localhost" || host.hasSuffix(".localhost")))
        guard secure else { throw .security("Passkeys need a secure (https) page.") }
        let rp = (requested ?? host).lowercased()
        guard rp == host || host.hasSuffix("." + rp) else { throw .security("\(rp) is not this site's domain.") }
        guard rp == host || RegistrableDomain.publicSuffix(of: host) != rp, rp.contains(".") || rp == "localhost" else {
            throw .security("\(rp) is a public suffix.")
        }
        return rp
    }

    public func passkeys(forRP rpID: String) -> [Record] {
        ((try? store.all()) ?? []).filter { $0.rpID == rpID }.sorted { $0.created > $1.created }
    }

    // MARK: create()

    /// Call only after the user approved with Touch ID. `algorithms` are the page's pubKeyCredParams.
    public func register(rpID: String, origin: URL, challenge: Data, userHandle: Data, userName: String, displayName: String,
                         algorithms: [Int], excluded: [Data]) throws(Failure) -> Registration {
        guard algorithms.isEmpty || algorithms.contains(-7) else { throw .notSupported("This site needs a key type Vane can't make (only ES256).") }
        guard !userHandle.isEmpty, userHandle.count <= 64 else { throw .notAllowed("The site sent an invalid user ID.") }
        let existing = passkeys(forRP: rpID)
        if existing.contains(where: { excluded.contains($0.credentialID) }) {
            throw .invalidState("You already have a passkey for this account in Vane.")
        }
        let key = P256.Signing.PrivateKey()
        var id = Data(count: 16)
        _ = id.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        let record = Record(credentialID: id, rpID: rpID, userHandle: userHandle, userName: userName,
                            displayName: displayName, privateKey: key.rawRepresentation, created: Date())
        // One passkey per account per site: a new one replaces the old.
        for old in existing where old.userHandle == userHandle { try? store.delete(old.credentialID) }
        do { try store.add(record) } catch let status as OSStatusError { throw .storage(status.status) } catch { throw .storage(errSecIO) }

        let clientData = Self.clientDataJSON(type: "webauthn.create", challenge: challenge, origin: origin)
        let authData = Self.authenticatorData(rpID: rpID, attested: (id, key.publicKey))
        let attestation = CBOR.map([
            (CBOR.text("fmt"), CBOR.text("none")),
            (CBOR.text("attStmt"), CBOR.map([])),
            (CBOR.text("authData"), CBOR.bytes(authData)),
        ])
        return Registration(credentialID: id, clientDataJSON: clientData, attestationObject: attestation,
                            authenticatorData: authData, publicKeyDER: key.publicKey.derRepresentation)
    }

    // MARK: get()

    /// Call only after the user picked `record` and approved with Touch ID.
    public func assert(_ record: Record, origin: URL, challenge: Data) throws(Failure) -> Assertion {
        guard let key = try? P256.Signing.PrivateKey(rawRepresentation: record.privateKey) else { throw .notAllowed("This passkey is damaged.") }
        let clientData = Self.clientDataJSON(type: "webauthn.get", challenge: challenge, origin: origin)
        let authData = Self.authenticatorData(rpID: record.rpID, attested: nil)
        guard let signature = try? key.signature(for: authData + Data(SHA256.hash(data: clientData))) else {
            throw .notAllowed("Signing failed.")
        }
        return Assertion(credentialID: record.credentialID, clientDataJSON: clientData, authenticatorData: authData,
                         signature: signature.derRepresentation, userHandle: record.userHandle)
    }

    public func delete(_ credentialID: Data) { try? store.delete(credentialID) }

    // MARK: Bytes

    static func clientDataJSON(type: String, challenge: Data, origin: URL) -> Data {
        // Hand-built so the key order matches what browsers send (some servers compare loosely).
        var o = origin.scheme! + "://" + origin.host()!
        if let port = origin.port { o += ":\(port)" }
        return Data("{\"type\":\"\(type)\",\"challenge\":\"\(challenge.base64URL)\",\"origin\":\"\(o)\",\"crossOrigin\":false}".utf8)
    }

    static func authenticatorData(rpID: String, attested: (id: Data, key: P256.Signing.PublicKey)?) -> Data {
        var d = Data(SHA256.hash(data: Data(rpID.utf8)))
        // UP | UV, plus AT when a credential is attested. Backup flags stay clear: the key never leaves this Mac.
        d.append(attested == nil ? 0x05 : 0x45)
        d.append(contentsOf: [0, 0, 0, 0])          // sign count: 0 means "not counted"
        if let (id, key) = attested {
            d.append(Data(count: 16))                // AAGUID: none
            d.append(contentsOf: [UInt8(id.count >> 8), UInt8(id.count & 0xFF)])
            d.append(id)
            let raw = key.rawRepresentation          // x || y
            d.append(CBOR.map([
                (CBOR.int(1), CBOR.int(2)),          // kty: EC2
                (CBOR.int(3), CBOR.int(-7)),         // alg: ES256
                (CBOR.int(-1), CBOR.int(1)),         // crv: P-256
                (CBOR.int(-2), CBOR.bytes(raw.prefix(32))),
                (CBOR.int(-3), CBOR.bytes(raw.suffix(32))),
            ]))
        }
        return d
    }
}

/// Just enough canonical CBOR for WebAuthn attestation objects and COSE keys.
enum CBOR {
    static func head(_ major: UInt8, _ n: UInt64) -> Data {
        let m = major << 5
        switch n {
        case ..<24: return Data([m | UInt8(n)])
        case ..<0x100: return Data([m | 24, UInt8(n)])
        case ..<0x10000: return Data([m | 25, UInt8(n >> 8), UInt8(n & 0xFF)])
        default: return Data([m | 26, UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)])
        }
    }
    static func int(_ v: Int) -> Data { v >= 0 ? head(0, UInt64(v)) : head(1, UInt64(-1 - v)) }
    static func bytes(_ d: Data) -> Data { head(2, UInt64(d.count)) + d }
    static func text(_ s: String) -> Data { head(3, UInt64(s.utf8.count)) + Data(s.utf8) }
    /// Entries must already be in canonical order (shorter encoded key first).
    static func map(_ entries: [(Data, Data)]) -> Data {
        entries.reduce(head(5, UInt64(entries.count))) { $0 + $1.0 + $1.1 }
    }
}

extension Data {
    public var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    public init?(base64URL s: String) {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b += String(repeating: "=", count: (4 - b.count % 4) % 4)
        self.init(base64Encoded: b)
    }
}

// MARK: Storage

struct OSStatusError: Error { let status: OSStatus }

protocol PasskeyStore: Sendable {
    func all() throws -> [SoftwarePasskeys.Record]
    func add(_ record: SoftwarePasskeys.Record) throws
    func delete(_ credentialID: Data) throws
}

/// Generic-password items under our own service name, readable only when the Mac is unlocked,
/// never synced. Same data-protection-then-legacy fallback as the password store.
struct KeychainPasskeyStore: PasskeyStore {
    static let service = (Bundle.main.bundleIdentifier ?? "app.aegis.browser") + ".passkeys"

    private func run(_ q: [String: Any], _ op: (CFDictionary) -> OSStatus) -> OSStatus {
        var dp = q
        dp[kSecUseDataProtectionKeychain as String] = true
        let s = op(dp as CFDictionary)
        return s == errSecMissingEntitlement ? op(q as CFDictionary) : s
    }

    func all() throws -> [SoftwarePasskeys.Record] {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        var out: CFTypeRef?
        let s = run(q) { SecItemCopyMatching($0, &out) }
        if s == errSecItemNotFound { return [] }
        guard s == errSecSuccess else { throw OSStatusError(status: s) }
        return ((out as? [Data]) ?? []).compactMap { try? JSONDecoder().decode(SoftwarePasskeys.Record.self, from: $0) }
    }

    func add(_ r: SoftwarePasskeys.Record) throws {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service,
                                kSecAttrAccount as String: r.credentialID.base64URL,
                                kSecAttrLabel as String: "Vane passkey: \(r.rpID) (\(r.userName))",
                                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                kSecValueData as String: try JSONEncoder().encode(r)]
        let s = run(q) { SecItemAdd($0, nil) }
        guard s == errSecSuccess else { throw OSStatusError(status: s) }
    }

    func delete(_ id: Data) throws {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service,
                                kSecAttrAccount as String: id.base64URL]
        let s = run(q) { SecItemDelete($0) }
        guard s == errSecSuccess || s == errSecItemNotFound else { throw OSStatusError(status: s) }
    }
}

final class InMemoryPasskeyStore: PasskeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var records: [SoftwarePasskeys.Record] = []
    func all() throws -> [SoftwarePasskeys.Record] { lock.withLock { records } }
    func add(_ r: SoftwarePasskeys.Record) throws { lock.withLock { records.append(r) } }
    func delete(_ id: Data) throws { lock.withLock { records.removeAll { $0.credentialID == id } } }
}
