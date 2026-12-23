import Foundation

// The primitives the KeePass KDBX 4 format needs that Apple's frameworks don't expose:
// BLAKE2b (RFC 7693), Argon2d/Argon2id (RFC 9106) and the raw ChaCha20 stream (RFC 8439).
// Checked against the RFC test vectors in CredentialsTests/VaultTests.swift.

@inline(__always) private func rotr(_ x: UInt64, _ n: UInt64) -> UInt64 { (x >> n) | (x << (64 - n)) }

enum Blake2b {
    static let iv: [UInt64] = [
        0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
        0x510e527fade682d1, 0x9b05688c2b3e6c1f, 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179,
    ]
    static let sigma: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
        [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
        [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
        [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
        [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
        [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
        [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
        [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
        [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0],
    ]

    /// BLAKE2b with an output of `outLen` (1...64) bytes, unkeyed.
    static func hash(_ input: [UInt8], outLen: Int = 64) -> [UInt8] {
        precondition((1...64).contains(outLen))
        var h = iv
        h[0] ^= 0x01010000 ^ UInt64(outLen)
        var m = [UInt64](repeating: 0, count: 16)
        var counter: UInt64 = 0
        let blocks = max(1, (input.count + 127) / 128)
        for b in 0..<blocks {
            let start = b * 128
            let end = min(start + 128, input.count)
            for i in 0..<16 { m[i] = 0 }
            if start < end {
                for j in start..<end { m[(j - start) / 8] |= UInt64(input[j]) << (8 * UInt64((j - start) % 8)) }
            }
            counter += UInt64(end - start)
            compress(&h, m, counter, last: b == blocks - 1)
        }
        var out = [UInt8](repeating: 0, count: outLen)
        for i in 0..<outLen { out[i] = UInt8(truncatingIfNeeded: h[i / 8] >> (8 * UInt64(i % 8))) }
        return out
    }

    private static func compress(_ h: inout [UInt64], _ m: [UInt64], _ t: UInt64, last: Bool) {
        var v = h + iv
        v[12] ^= t
        if last { v[14] = ~v[14] }
        func g(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ x: UInt64, _ y: UInt64) {
            v[a] = v[a] &+ v[b] &+ x; v[d] = rotr(v[d] ^ v[a], 32)
            v[c] = v[c] &+ v[d]; v[b] = rotr(v[b] ^ v[c], 24)
            v[a] = v[a] &+ v[b] &+ y; v[d] = rotr(v[d] ^ v[a], 16)
            v[c] = v[c] &+ v[d]; v[b] = rotr(v[b] ^ v[c], 63)
        }
        for r in 0..<12 {
            let s = sigma[r % 10]
            g(0, 4, 8, 12, m[s[0]], m[s[1]]); g(1, 5, 9, 13, m[s[2]], m[s[3]])
            g(2, 6, 10, 14, m[s[4]], m[s[5]]); g(3, 7, 11, 15, m[s[6]], m[s[7]])
            g(0, 5, 10, 15, m[s[8]], m[s[9]]); g(1, 6, 11, 12, m[s[10]], m[s[11]])
            g(2, 7, 8, 13, m[s[12]], m[s[13]]); g(3, 4, 9, 14, m[s[14]], m[s[15]])
        }
        for i in 0..<8 { h[i] ^= v[i] ^ v[i + 8] }
    }

    /// Argon2's variable-length hash H'.
    static func long(_ input: [UInt8], outLen: Int) -> [UInt8] {
        let prefixed = le32(UInt32(outLen)) + input
        if outLen <= 64 { return hash(prefixed, outLen: outLen) }
        let r = (outLen + 31) / 32 - 2
        var v = hash(prefixed)
        var out = Array(v[0..<32])
        for _ in 1..<r { v = hash(v); out += v[0..<32] }
        out += hash(v, outLen: outLen - 32 * r)
        return out
    }
}

@inline(__always) func le32(_ x: UInt32) -> [UInt8] { withUnsafeBytes(of: x.littleEndian, Array.init) }
@inline(__always) func le64(_ x: UInt64) -> [UInt8] { withUnsafeBytes(of: x.littleEndian, Array.init) }

enum Argon2 {
    enum Variant: UInt32 { case d = 0, id = 2 }

    /// Argon2 version 0x13. `memoryKiB` is the memory cost in KiB (blocks).
    static func hash(password: [UInt8], salt: [UInt8], secret: [UInt8] = [], ad: [UInt8] = [],
                     iterations: Int, memoryKiB: Int, lanes: Int, outLen: Int = 32, variant: Variant) -> [UInt8] {
        precondition(lanes >= 1 && iterations >= 1 && memoryKiB >= 8 * lanes)
        var h0in = le32(UInt32(lanes)) + le32(UInt32(outLen)) + le32(UInt32(memoryKiB)) + le32(UInt32(iterations))
        h0in += le32(0x13) + le32(variant.rawValue)
        h0in += le32(UInt32(password.count)) + password + le32(UInt32(salt.count)) + salt
        h0in += le32(UInt32(secret.count)) + secret + le32(UInt32(ad.count)) + ad
        let h0 = Blake2b.hash(h0in)

        let segment = memoryKiB / (4 * lanes)
        let laneLen = segment * 4
        let blocks = laneLen * lanes
        var mem = [UInt64](repeating: 0, count: blocks * 128)

        mem.withUnsafeMutableBufferPointer { m in
            func load(_ bytes: [UInt8], into block: Int) {
                for w in 0..<128 {
                    var x: UInt64 = 0
                    for k in 0..<8 { x |= UInt64(bytes[w * 8 + k]) << (8 * UInt64(k)) }
                    m[block * 128 + w] = x
                }
            }
            for l in 0..<lanes {
                load(Blake2b.long(h0 + le32(0) + le32(UInt32(l)), outLen: 1024), into: l * laneLen)
                load(Blake2b.long(h0 + le32(1) + le32(UInt32(l)), outLen: 1024), into: l * laneLen + 1)
            }
            var r = [UInt64](repeating: 0, count: 128), tmp = r
            var zero = r, input = r, address = r
            r.withUnsafeMutableBufferPointer { R in
            tmp.withUnsafeMutableBufferPointer { T in
            zero.withUnsafeMutableBufferPointer { Z in
            input.withUnsafeMutableBufferPointer { I in
            address.withUnsafeMutableBufferPointer { A in
                // fill(prev, ref) -> out, optionally XORing into what `out` held.
                func fill(_ prev: UnsafeMutablePointer<UInt64>, _ ref: UnsafeMutablePointer<UInt64>,
                          _ out: UnsafeMutablePointer<UInt64>, xor: Bool) {
                    for i in 0..<128 { R[i] = ref[i] ^ prev[i]; T[i] = R[i] }
                    if xor { for i in 0..<128 { T[i] ^= out[i] } }
                    permute(R.baseAddress!)
                    for i in 0..<128 { out[i] = T[i] ^ R[i] }
                }
                func nextAddresses() {
                    I[6] &+= 1
                    fill(Z.baseAddress!, I.baseAddress!, A.baseAddress!, xor: false)
                    fill(Z.baseAddress!, A.baseAddress!, A.baseAddress!, xor: false)
                }
                let base = m.baseAddress!
                for pass in 0..<iterations {
                    for slice in 0..<4 {
                        for lane in 0..<lanes {
                            let independent = variant == .id && pass == 0 && slice < 2
                            if independent {
                                for i in 0..<128 { I[i] = 0 }
                                I[0] = UInt64(pass); I[1] = UInt64(lane); I[2] = UInt64(slice)
                                I[3] = UInt64(blocks); I[4] = UInt64(iterations); I[5] = UInt64(variant.rawValue)
                            }
                            var startIndex = 0
                            if pass == 0 && slice == 0 {
                                startIndex = 2
                                if independent { nextAddresses() }
                            }
                            var cur = lane * laneLen + slice * segment + startIndex
                            var prev = cur % laneLen == 0 ? cur + laneLen - 1 : cur - 1
                            for i in startIndex..<segment {
                                if cur % laneLen == 1 { prev = cur - 1 }
                                let rand: UInt64
                                if independent {
                                    if i % 128 == 0 { nextAddresses() }
                                    rand = A[i % 128]
                                } else {
                                    rand = base[prev * 128]
                                }
                                var refLane = Int((rand >> 32) % UInt64(lanes))
                                if pass == 0 && slice == 0 { refLane = lane }
                                let same = refLane == lane
                                let area: Int
                                if pass == 0 {
                                    if slice == 0 { area = i - 1 }
                                    else if same { area = slice * segment + i - 1 }
                                    else { area = slice * segment + (i == 0 ? -1 : 0) }
                                } else {
                                    area = same ? laneLen - segment + i - 1 : laneLen - segment + (i == 0 ? -1 : 0)
                                }
                                var rel = rand & 0xFFFF_FFFF
                                rel = (rel &* rel) >> 32
                                let relPos = UInt64(area) - 1 - ((UInt64(area) &* rel) >> 32)
                                let start = pass != 0 && slice != 3 ? UInt64((slice + 1) * segment) : 0
                                let refIndex = Int((start + relPos) % UInt64(laneLen))
                                fill(base + prev * 128, base + (refLane * laneLen + refIndex) * 128, base + cur * 128, xor: pass != 0)
                                cur += 1; prev += 1
                            }
                        }
                    }
                }
            }}}}}
        }
        var c = [UInt64](repeating: 0, count: 128)
        for l in 0..<lanes { for w in 0..<128 { c[w] ^= mem[((l + 1) * laneLen - 1) * 128 + w] } }
        var cb = [UInt8](); cb.reserveCapacity(1024)
        for w in c { cb += le64(w) }
        return Blake2b.long(cb, outLen: outLen)
    }

    @inline(__always) private static func gb(_ v: UnsafeMutablePointer<UInt64>, _ a: Int, _ b: Int, _ c: Int, _ d: Int) {
        @inline(__always) func fm(_ x: UInt64, _ y: UInt64) -> UInt64 { x &+ y &+ 2 &* (x & 0xFFFF_FFFF) &* (y & 0xFFFF_FFFF) }
        v[a] = fm(v[a], v[b]); v[d] = rotr(v[d] ^ v[a], 32)
        v[c] = fm(v[c], v[d]); v[b] = rotr(v[b] ^ v[c], 24)
        v[a] = fm(v[a], v[b]); v[d] = rotr(v[d] ^ v[a], 16)
        v[c] = fm(v[c], v[d]); v[b] = rotr(v[b] ^ v[c], 63)
    }

    /// The BLAKE2b-round permutation P on 16 words given by index list `ix`.
    @inline(__always) private static func p(_ blk: UnsafeMutablePointer<UInt64>, _ ix: (Int) -> Int) {
        withUnsafeTemporaryAllocation(of: UInt64.self, capacity: 16) { t in
            let v = t.baseAddress!
            for k in 0..<16 { v[k] = blk[ix(k)] }
            gb(v, 0, 4, 8, 12); gb(v, 1, 5, 9, 13); gb(v, 2, 6, 10, 14); gb(v, 3, 7, 11, 15)
            gb(v, 0, 5, 10, 15); gb(v, 1, 6, 11, 12); gb(v, 2, 7, 8, 13); gb(v, 3, 4, 9, 14)
            for k in 0..<16 { blk[ix(k)] = v[k] }
        }
    }

    private static func permute(_ blk: UnsafeMutablePointer<UInt64>) {
        for i in 0..<8 { p(blk) { 16 * i + $0 } }
        for i in 0..<8 { p(blk) { 2 * i + ($0 & 1) + 16 * ($0 >> 1) } }
    }
}

/// ChaCha20 stream cipher (RFC 8439: 256-bit key, 96-bit nonce, 32-bit block counter).
struct ChaCha20 {
    private var state = [UInt32](repeating: 0, count: 16)
    private var block = [UInt8](repeating: 0, count: 64)
    private var used = 64

    init(key: [UInt8], nonce: [UInt8], counter: UInt32 = 0) {
        precondition(key.count == 32 && nonce.count == 12)
        func w(_ b: [UInt8], _ i: Int) -> UInt32 {
            UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
        }
        state[0] = 0x61707865; state[1] = 0x3320646e; state[2] = 0x79622d32; state[3] = 0x6b206574
        for i in 0..<8 { state[4 + i] = w(key, 4 * i) }
        state[12] = counter
        for i in 0..<3 { state[13 + i] = w(nonce, 4 * i) }
    }

    private mutating func refill() {
        var x = state
        @inline(__always) func qr(_ a: Int, _ b: Int, _ c: Int, _ d: Int) {
            x[a] = x[a] &+ x[b]; x[d] ^= x[a]; x[d] = (x[d] << 16) | (x[d] >> 16)
            x[c] = x[c] &+ x[d]; x[b] ^= x[c]; x[b] = (x[b] << 12) | (x[b] >> 20)
            x[a] = x[a] &+ x[b]; x[d] ^= x[a]; x[d] = (x[d] << 8) | (x[d] >> 24)
            x[c] = x[c] &+ x[d]; x[b] ^= x[c]; x[b] = (x[b] << 7) | (x[b] >> 25)
        }
        for _ in 0..<10 {
            qr(0, 4, 8, 12); qr(1, 5, 9, 13); qr(2, 6, 10, 14); qr(3, 7, 11, 15)
            qr(0, 5, 10, 15); qr(1, 6, 11, 12); qr(2, 7, 8, 13); qr(3, 4, 9, 14)
        }
        for i in 0..<16 {
            let v = x[i] &+ state[i]
            block[4 * i] = UInt8(truncatingIfNeeded: v); block[4 * i + 1] = UInt8(truncatingIfNeeded: v >> 8)
            block[4 * i + 2] = UInt8(truncatingIfNeeded: v >> 16); block[4 * i + 3] = UInt8(truncatingIfNeeded: v >> 24)
        }
        state[12] &+= 1
        used = 0
    }

    /// XORs the next keystream bytes into `data` (encrypts and decrypts alike).
    mutating func apply(_ data: [UInt8]) -> [UInt8] {
        var out = data
        for i in 0..<out.count {
            if used == 64 { refill() }
            out[i] ^= block[used]; used += 1
        }
        return out
    }
}
