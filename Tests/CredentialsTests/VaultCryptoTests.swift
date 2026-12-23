import Foundation
import Testing
@testable import Credentials

private func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }
private func bytes(_ h: String) -> [UInt8] {
    var out = [UInt8](); var i = h.startIndex
    while i < h.endIndex { let j = h.index(i, offsetBy: 2); out.append(UInt8(h[i..<j], radix: 16)!); i = j }
    return out
}

@Suite struct VaultCryptoTests {
    @Test func blake2bMatchesRFC7693() {
        #expect(hex(Blake2b.hash(Array("abc".utf8))) ==
            "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d17d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923")
    }

    @Test func argon2idMatchesRFC9106() {
        let tag = Argon2.hash(password: [UInt8](repeating: 1, count: 32), salt: [UInt8](repeating: 2, count: 16),
                              secret: [UInt8](repeating: 3, count: 8), ad: [UInt8](repeating: 4, count: 12),
                              iterations: 3, memoryKiB: 32, lanes: 4, outLen: 32, variant: .id)
        #expect(hex(tag) == "0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659")
    }

    @Test func argon2dMatchesRFC9106() {
        let tag = Argon2.hash(password: [UInt8](repeating: 1, count: 32), salt: [UInt8](repeating: 2, count: 16),
                              secret: [UInt8](repeating: 3, count: 8), ad: [UInt8](repeating: 4, count: 12),
                              iterations: 3, memoryKiB: 32, lanes: 4, outLen: 32, variant: .d)
        #expect(hex(tag) == "512b391b6f1162975371d30919734294f868e3be3984f3c1a13a4db9fabe4acb")
    }

    @Test func chacha20MatchesRFC8439() {
        var c = ChaCha20(key: Array(0..<32), nonce: bytes("000000090000004a00000000"), counter: 1)
        #expect(hex(Array(c.apply([UInt8](repeating: 0, count: 16)))) == "10f1e7e4d13b5915500fdd1fa32071c4")
    }
}

@Suite struct VaultSpeed {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VANE_BENCH"] != nil)) func defaultKDFTime() {
        let k = KDBXDatabase.KDF.fresh()
        let t = Date()
        _ = Argon2.hash(password: [1], salt: k.salt, iterations: Int(k.iterations), memoryKiB: Int(k.memoryBytes / 1024), lanes: Int(k.parallelism), variant: k.variant)
        print("KDF seconds:", Date().timeIntervalSince(t))
    }
}
