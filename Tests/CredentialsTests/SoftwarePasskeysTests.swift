import CryptoKit
import Foundation
import Testing
@testable import Credentials

@Test func registerThenAssertVerifiesLikeASite() throws {
    let pk = SoftwarePasskeys(store: InMemoryPasskeyStore())
    let origin = URL(string: "https://accounts.google.com/v3/signin")!
    let rp = try SoftwarePasskeys.validatedRPID("google.com", origin: origin)
    let reg = try pk.register(rpID: rp, origin: origin, challenge: Data([1, 2, 3]), userHandle: Data([9]),
                              userName: "a@example.com", displayName: "A", algorithms: [-7, -257], excluded: [])
    // authData: rpIdHash(32) flags(1) count(4) aaguid(16) len(2) id ...
    let ad = reg.authenticatorData
    #expect(ad.prefix(32) == Data(SHA256.hash(data: Data("google.com".utf8))))
    #expect(ad[32] == 0x45)
    #expect(ad.subdata(in: 55..<71) == reg.credentialID)
    #expect(reg.attestationObject.prefix(4) == Data([0xA3, 0x63, 0x66, 0x6D]))   // map(3) "fm…
    let client = try JSONSerialization.jsonObject(with: reg.clientDataJSON) as! [String: Any]
    #expect(client["origin"] as? String == "https://accounts.google.com")
    #expect(client["challenge"] as? String == "AQID")

    let record = try #require(pk.passkeys(forRP: "google.com").first)
    let a = try pk.assert(record, origin: origin, challenge: Data([7]))
    let key = try P256.Signing.PublicKey(derRepresentation: reg.publicKeyDER)
    let sig = try P256.Signing.ECDSASignature(derRepresentation: a.signature)
    #expect(key.isValidSignature(sig, for: a.authenticatorData + Data(SHA256.hash(data: a.clientDataJSON))))
    #expect(a.userHandle == Data([9]))

    #expect(throws: SoftwarePasskeys.Failure.self) {
        try pk.register(rpID: rp, origin: origin, challenge: Data(), userHandle: Data([2]), userName: "", displayName: "",
                        algorithms: [-7], excluded: [reg.credentialID])
    }
}

@Test func relyingPartyMustBeThePagesDomain() {
    let page = URL(string: "https://login.example.co.uk/x")!
    #expect((try? SoftwarePasskeys.validatedRPID(nil, origin: page)) == "login.example.co.uk")
    #expect((try? SoftwarePasskeys.validatedRPID("example.co.uk", origin: page)) == "example.co.uk")
    #expect((try? SoftwarePasskeys.validatedRPID("co.uk", origin: page)) == nil)
    #expect((try? SoftwarePasskeys.validatedRPID("evil.com", origin: page)) == nil)
    #expect((try? SoftwarePasskeys.validatedRPID(nil, origin: URL(string: "http://example.com")!)) == nil)
}
