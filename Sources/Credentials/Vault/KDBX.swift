import CommonCrypto
import CryptoKit
import Foundation

/// A KeePass KDBX 4 database: the open format KeePassXC, KeePass and Strongbox read and write.
///
/// Vane writes Argon2id + ChaCha20, uncompressed. It reads what KeePassXC writes by default too:
/// Argon2d or Argon2id, ChaCha20 or AES-256, GZip or none. The XML tree is kept whole, so groups,
/// attachments and fields Vane doesn't use survive a round trip. Protected values (passwords)
/// are held decrypted in `xml` while the vault is open and re-encrypted on `serialize()`.
final class KDBXDatabase {
    enum Failure: Error, Equatable {
        case notKDBX, unsupported(String), corrupt(String), wrongKey
    }

    struct KDF: Equatable {
        var variant: Argon2.Variant
        var salt: [UInt8]
        var iterations: UInt64
        var memoryBytes: UInt64
        var parallelism: UInt32

        /// Vane's default: Argon2id, 64 MiB, 3 passes, 2 lanes (the vault key is random, so this
        /// is defence in depth for when someone swaps in a typed master password).
        static func fresh() -> KDF {
            KDF(variant: .id, salt: random(32), iterations: 3, memoryBytes: 64 << 20, parallelism: 2)
        }
    }

    enum Cipher { case chacha20, aes256 }

    static let chachaUUID: [UInt8] = [0xd6, 0x03, 0x8a, 0x2b, 0x8b, 0x6f, 0x4c, 0xb5, 0xa5, 0x24, 0x33, 0x9a, 0x31, 0xdb, 0xb5, 0x9a]
    static let aesUUID: [UInt8] = [0x31, 0xc1, 0xf2, 0xe6, 0xbf, 0x71, 0x43, 0x50, 0xbe, 0x58, 0x05, 0x21, 0x6a, 0xfc, 0x5a, 0xff]
    static let argon2dUUID: [UInt8] = [0xef, 0x63, 0x6d, 0xdf, 0x8c, 0x29, 0x44, 0x4b, 0x91, 0xf7, 0xa9, 0xa4, 0x03, 0xe3, 0x0a, 0x0c]
    static let argon2idUUID: [UInt8] = [0x9e, 0x29, 0x8b, 0x19, 0x56, 0xdb, 0x47, 0x73, 0xb2, 0x3d, 0xfc, 0x3e, 0xc6, 0xf0, 0xa1, 0xe6]

    var xml: XMLDocument
    private(set) var kdf: KDF
    private var cipher: Cipher
    /// Attachments from the inner header, written back as they came.
    private var binaries: [[UInt8]]
    /// KDF(composite key). Kept so saving doesn't rerun Argon2; the KDF salt stays, the master seed changes.
    private var transformedKey: [UInt8]

    private init(xml: XMLDocument, kdf: KDF, cipher: Cipher, binaries: [[UInt8]], transformedKey: [UInt8]) {
        self.xml = xml; self.kdf = kdf; self.cipher = cipher; self.binaries = binaries; self.transformedKey = transformedKey
    }

    static func random(_ n: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: n)
        precondition(SecRandomCopyBytes(kSecRandomDefault, n, &b) == errSecSuccess)
        return b
    }

    private static func transform(password: [UInt8], kdf: KDF) -> [UInt8] {
        let composite = Array(SHA256.hash(data: Array(SHA256.hash(data: password))))
        return Argon2.hash(password: composite, salt: kdf.salt, iterations: Int(kdf.iterations),
                           memoryKiB: Int(kdf.memoryBytes / 1024), lanes: Int(kdf.parallelism), outLen: 32, variant: kdf.variant)
    }

    // MARK: Create

    static func create(password: [UInt8], name: String, kdf: KDF = .fresh()) -> KDBXDatabase {
        let now = KDBXTime.encode(Date())
        let doc = try! XMLDocument(xmlString: """
            <?xml version="1.0" encoding="utf-8" standalone="yes"?>
            <KeePassFile><Meta><Generator>Vane Pass</Generator><DatabaseName></DatabaseName>\
            <MemoryProtection><ProtectTitle>False</ProtectTitle><ProtectUserName>False</ProtectUserName>\
            <ProtectPassword>True</ProtectPassword><ProtectURL>False</ProtectURL><ProtectNotes>False</ProtectNotes></MemoryProtection>\
            </Meta><Root><Group><UUID>\(Data(random(16)).base64EncodedString())</UUID><Name></Name>\
            <Times><CreationTime>\(now)</CreationTime><LastModificationTime>\(now)</LastModificationTime></Times>\
            <IsExpanded>True</IsExpanded></Group></Root></KeePassFile>
            """)
        for path in ["/KeePassFile/Meta/DatabaseName", "/KeePassFile/Root/Group/Name"] {
            (try? doc.nodes(forXPath: path))?.first?.stringValue = name
        }
        return KDBXDatabase(xml: doc, kdf: kdf, cipher: .chacha20, binaries: [], transformedKey: transform(password: password, kdf: kdf))
    }

    // MARK: Open

    static func open(_ data: Data, password: [UInt8]) throws -> KDBXDatabase {
        var r = ByteReader(Array(data))
        guard try r.u32() == 0x9AA2D903, try r.u32() == 0xB54BFB67 else { throw Failure.notKDBX }
        let version = try r.u32()
        guard version >> 16 == 4 else { throw Failure.unsupported("KDBX \(version >> 16) (save it as KDBX 4 in KeePassXC)") }

        var cipher: Cipher?, compressed = false, seed: [UInt8]?, iv: [UInt8]?, kdfParams: [UInt8]?
        while true {
            let id = try r.u8()
            let field = try r.bytes(Int(try r.u32()))
            switch id {
            case 0: break
            case 2:
                if field == chachaUUID { cipher = .chacha20 }
                else if field == aesUUID { cipher = .aes256 }
                else { throw Failure.unsupported("cipher (use ChaCha20 or AES-256)") }
            case 3: compressed = field.first == 1
            case 4: seed = field
            case 7: iv = field
            case 11: kdfParams = field
            default: continue
            }
            if id == 0 { break }
        }
        let headerBytes = Array(r.data[0..<r.pos])
        guard let cipher, let seed, seed.count == 32, let iv, let kdfParams else { throw Failure.corrupt("header") }
        guard try r.bytes(32) == Array(SHA256.hash(data: headerBytes)) else { throw Failure.corrupt("header checksum") }

        let kdf = try parseKDF(kdfParams)
        let transformed = transform(password: password, kdf: kdf)
        let keys = Keys(seed: seed, transformed: transformed)
        guard try r.bytes(32) == keys.hmac(headerBytes, block: .max) else { throw Failure.wrongKey }

        var payload = [UInt8]()
        var index: UInt64 = 0
        while true {
            let mac = try r.bytes(32)
            let size = Int(Int32(bitPattern: try r.u32()))
            guard size >= 0 else { throw Failure.corrupt("block size") }
            let block = try r.bytes(size)
            guard mac == keys.hmac(le64(index) + le32(UInt32(size)) + block, block: index) else { throw Failure.corrupt("block \(index)") }
            if size == 0 { break }
            payload += block
            index += 1
        }

        var plain: [UInt8]
        switch cipher {
        case .chacha20:
            guard iv.count == 12 else { throw Failure.corrupt("nonce") }
            var c = ChaCha20(key: keys.cipher, nonce: iv)
            plain = c.apply(payload)
        case .aes256:
            plain = try aesCBC(decrypt: payload, key: keys.cipher, iv: iv)
        }
        if compressed { plain = try gunzip(plain) }

        var inner = ByteReader(plain)
        var streamID: UInt32 = 0, streamKey = [UInt8](), binaries = [[UInt8]]()
        while true {
            let id = try inner.u8()
            let field = try inner.bytes(Int(try inner.u32()))
            if id == 0 { break }
            if id == 1 { var x = ByteReader(field); streamID = try x.u32() }
            if id == 2 { streamKey = field }
            if id == 3 { binaries.append(field) }
        }
        guard streamID == 3 else { throw Failure.unsupported("inner stream \(streamID)") }
        let doc = try XMLDocument(data: Data(plain[inner.pos...]), options: [.nodePreserveWhitespace])
        var stream = innerStream(streamKey)
        for v in protectedValues(doc) {
            guard let enc = Data(base64Encoded: v.stringValue ?? "") else { v.stringValue = ""; continue }
            v.stringValue = String(decoding: stream.apply(Array(enc)), as: UTF8.self)
        }
        return KDBXDatabase(xml: doc, kdf: kdf, cipher: cipher, binaries: binaries, transformedKey: transformed)
    }

    // MARK: Save

    func serialize() -> Data {
        let seed = Self.random(32)
        let iv = Self.random(cipher == .chacha20 ? 12 : 16)
        let streamKey = Self.random(64)
        let keys = Keys(seed: seed, transformed: transformedKey)

        let out = xml.copy() as! XMLDocument
        var stream = Self.innerStream(streamKey)
        for v in Self.protectedValues(out) {
            v.stringValue = Data(stream.apply(Array((v.stringValue ?? "").utf8))).base64EncodedString()
        }
        var inner = [UInt8]()
        func field(_ id: UInt8, _ b: [UInt8]) { inner += [id] + le32(UInt32(b.count)) + b }
        field(1, le32(3))
        field(2, streamKey)
        for b in binaries { field(3, b) }
        field(0, [])
        inner += Array(out.xmlData(options: [.nodeCompactEmptyElement]))

        let payload: [UInt8]
        switch cipher {
        case .chacha20: var c = ChaCha20(key: keys.cipher, nonce: iv); payload = c.apply(inner)
        case .aes256: payload = try! Self.aesCBC(encrypt: inner, key: keys.cipher, iv: iv)
        }

        var header = le32(0x9AA2D903) + le32(0xB54BFB67) + le32(0x0004_0000)
        func hfield(_ id: UInt8, _ b: [UInt8]) { header += [id] + le32(UInt32(b.count)) + b }
        hfield(2, cipher == .chacha20 ? Self.chachaUUID : Self.aesUUID)
        hfield(3, le32(0))
        hfield(4, seed)
        hfield(7, iv)
        hfield(11, Self.writeKDF(kdf))
        hfield(0, Array("\r\n\r\n".utf8))

        var file = header + Array(SHA256.hash(data: header)) + keys.hmac(header, block: .max)
        var index: UInt64 = 0
        var start = 0
        repeat {
            let chunk = Array(payload[start..<min(start + (1 << 20), payload.count)])
            file += keys.hmac(le64(index) + le32(UInt32(chunk.count)) + chunk, block: index) + le32(UInt32(chunk.count)) + chunk
            start += chunk.count
            index += 1
            if chunk.isEmpty { break }
        } while true
        return Data(file)
    }

    // MARK: Pieces

    private struct Keys {
        let cipher: [UInt8]
        let hmacBase: [UInt8]
        init(seed: [UInt8], transformed: [UInt8]) {
            cipher = Array(SHA256.hash(data: seed + transformed))
            hmacBase = Array(SHA512.hash(data: seed + transformed + [1]))
        }
        func hmac(_ data: [UInt8], block: UInt64) -> [UInt8] {
            let key = SymmetricKey(data: Array(SHA512.hash(data: le64(block) + hmacBase)))
            return Array(HMAC<SHA256>.authenticationCode(for: data, using: key))
        }
    }

    private static func innerStream(_ key: [UInt8]) -> ChaCha20 {
        let h = Array(SHA512.hash(data: key))
        return ChaCha20(key: Array(h[0..<32]), nonce: Array(h[32..<44]))
    }

    /// Every `<Value Protected="True">`, in document order (the inner stream is one keystream across them).
    static func protectedValues(_ doc: XMLDocument) -> [XMLElement] {
        var out = [XMLElement]()
        func walk(_ n: XMLNode) {
            if let e = n as? XMLElement {
                if e.name == "Value", e.attribute(forName: "Protected")?.stringValue?.lowercased() == "true" { out.append(e) }
                e.children?.forEach(walk)
            }
        }
        if let root = doc.rootElement() { walk(root) }
        return out
    }

    private static func parseKDF(_ b: [UInt8]) throws -> KDF {
        var r = ByteReader(b)
        guard try r.u16() >> 8 == 1 else { throw Failure.unsupported("KDF parameters version") }
        var dict = [String: [UInt8]]()
        while true {
            let type = try r.u8()
            if type == 0 { break }
            let name = String(decoding: try r.bytes(Int(try r.u32())), as: UTF8.self)
            dict[name] = try r.bytes(Int(try r.u32()))
        }
        func uint(_ k: String) throws -> UInt64 {
            guard let v = dict[k] else { throw Failure.corrupt("KDF \(k)") }
            return v.enumerated().reduce(0) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) }
        }
        let variant: Argon2.Variant
        switch dict["$UUID"] {
        case argon2dUUID?: variant = .d
        case argon2idUUID?: variant = .id
        default: throw Failure.unsupported("key derivation (use Argon2 in KeePassXC's database settings)")
        }
        guard let salt = dict["S"] else { throw Failure.corrupt("KDF salt") }
        let kdf = KDF(variant: variant, salt: salt, iterations: try uint("I"), memoryBytes: try uint("M"), parallelism: UInt32(try uint("P")))
        // Bounds keep a hostile file from asking for terabytes or hours.
        guard (1...64).contains(kdf.parallelism), kdf.iterations >= 1, kdf.iterations <= 100,
              kdf.memoryBytes >= 8 * 1024 * UInt64(kdf.parallelism), kdf.memoryBytes <= 2 << 30 else {
            throw Failure.unsupported("Argon2 settings out of range")
        }
        return kdf
    }

    private static func writeKDF(_ k: KDF) -> [UInt8] {
        var b: [UInt8] = [0x00, 0x01]
        func entry(_ type: UInt8, _ name: String, _ v: [UInt8]) {
            b += [type] + le32(UInt32(name.utf8.count)) + Array(name.utf8) + le32(UInt32(v.count)) + v
        }
        entry(0x42, "$UUID", k.variant == .id ? argon2idUUID : argon2dUUID)
        entry(0x42, "S", k.salt)
        entry(0x04, "P", le32(k.parallelism))
        entry(0x05, "M", le64(k.memoryBytes))
        entry(0x05, "I", le64(k.iterations))
        entry(0x04, "V", le32(0x13))
        b.append(0)
        return b
    }

    private static func aesCBC(decrypt data: [UInt8], key: [UInt8], iv: [UInt8]) throws -> [UInt8] {
        try aes(CCOperation(kCCDecrypt), data, key, iv)
    }
    private static func aesCBC(encrypt data: [UInt8], key: [UInt8], iv: [UInt8]) throws -> [UInt8] {
        try aes(CCOperation(kCCEncrypt), data, key, iv)
    }
    private static func aes(_ op: CCOperation, _ data: [UInt8], _ key: [UInt8], _ iv: [UInt8]) throws -> [UInt8] {
        guard iv.count == 16 else { throw Failure.corrupt("AES IV") }
        var out = [UInt8](repeating: 0, count: data.count + 16)
        var moved = 0
        let s = CCCrypt(op, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), key, key.count, iv,
                        data, data.count, &out, out.count, &moved)
        guard s == kCCSuccess else { throw Failure.wrongKey }
        return Array(out[0..<moved])
    }

    private static func gunzip(_ b: [UInt8]) throws -> [UInt8] {
        guard b.count > 18, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { throw Failure.corrupt("gzip") }
        let flags = b[3]
        var p = 10
        if flags & 4 != 0 { p += 2 + Int(b[p]) + Int(b[p + 1]) << 8 }
        if flags & 8 != 0 { while p < b.count, b[p] != 0 { p += 1 }; p += 1 }
        if flags & 16 != 0 { while p < b.count, b[p] != 0 { p += 1 }; p += 1 }
        if flags & 2 != 0 { p += 2 }
        guard p < b.count - 8 else { throw Failure.corrupt("gzip") }
        // NSData's .zlib is raw DEFLATE, which is what a gzip member wraps.
        guard let out = try? (Data(b[p..<(b.count - 8)]) as NSData).decompressed(using: .zlib) else { throw Failure.corrupt("gzip") }
        return Array(out as Data)
    }
}

/// KDBX 4 timestamps: base64 of little-endian Int64 seconds since 0001-01-01 UTC.
enum KDBXTime {
    private static let offset: Int64 = 62_135_596_800

    static func encode(_ d: Date) -> String {
        Data(le64(UInt64(bitPattern: Int64(d.timeIntervalSince1970) + offset))).base64EncodedString()
    }

    static func decode(_ s: String?) -> Date? {
        guard let s else { return nil }
        if let raw = Data(base64Encoded: s), raw.count == 8 {
            let v = raw.enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) }
            return Date(timeIntervalSince1970: TimeInterval(Int64(bitPattern: v) - offset))
        }
        return ISO8601DateFormatter().date(from: s) // KDBX 3 style
    }
}

struct ByteReader {
    let data: [UInt8]
    var pos = 0
    init(_ data: [UInt8]) { self.data = data }

    mutating func bytes(_ n: Int) throws -> [UInt8] {
        guard n >= 0, pos + n <= data.count else { throw KDBXDatabase.Failure.corrupt("truncated") }
        defer { pos += n }
        return Array(data[pos..<(pos + n)])
    }
    mutating func u8() throws -> UInt8 { try bytes(1)[0] }
    mutating func u16() throws -> UInt16 { let b = try bytes(2); return UInt16(b[0]) | UInt16(b[1]) << 8 }
    mutating func u32() throws -> UInt32 {
        try bytes(4).enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
    }
}
