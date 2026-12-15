import Foundation
import Testing
@testable import Credentials

@Suite struct VaultTests {
    /// Small Argon2 so the suite stays fast; the format path is the same.
    private static let quickKDF = KDBXDatabase.KDF(variant: .id, salt: KDBXDatabase.random(32), iterations: 1, memoryBytes: 64 * 1024, parallelism: 1)

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("vanepass-\(UUID().uuidString).kdbx")
    }

    @Test func roundTripKeepsEntriesAndRejectsWrongKey() throws {
        let db = KDBXDatabase.create(password: Array("secret".utf8), name: "Vane Pass", kdf: Self.quickKDF)
        let root = try #require(try db.xml.nodes(forXPath: "/KeePassFile/Root/Group").first as? XMLElement)
        root.addChild(try XMLElement(xmlString: "<Entry><UUID>AAAAAAAAAAAAAAAAAAAAAA==</UUID><String><Key>Password</Key><Value Protected=\"True\">hunter2 ✓</Value></String></Entry>"))
        let data = db.serialize()
        #expect(!String(decoding: data, as: UTF8.self).contains("hunter2"))

        let back = try KDBXDatabase.open(data, password: Array("secret".utf8))
        #expect(KDBXDatabase.protectedValues(back.xml).map(\.stringValue) == ["hunter2 ✓"])
        #expect(throws: KDBXDatabase.Failure.wrongKey) { try KDBXDatabase.open(data, password: Array("nope".utf8)) }
    }

    @Test func storeOnVaultSavesFindsUpdatesDeletes() async throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = VaultBackend(url: url) { Array("k".utf8) }
        let store = PasswordStore(backend: backend, gate: UserPresenceGate(authenticator: FixedAuthenticator(result: true)))

        let saved = try await store.save(Credential(host: "accounts.example.com", username: "ana", password: "pw1", note: "work"))
        #expect(try await store.credentials(forHost: "accounts.example.com").map(\.username) == ["ana"])
        await #expect(throws: PasswordStoreError.duplicate) { try await store.save(Credential(host: "accounts.example.com", username: "ana", password: "x")) }

        // A fresh backend reads what the first one wrote.
        let reopened = PasswordStore(backend: VaultBackend(url: url) { Array("k".utf8) }, gate: UserPresenceGate(authenticator: FixedAuthenticator(result: true)))
        let found = try #require(try await reopened.credential(id: saved.id))
        #expect(found.note == "work")
        #expect(try await reopened.revealPassword(for: found).password == "pw1")

        var changed = found
        changed.password = "pw2"
        try await reopened.update(changed)
        #expect(try await reopened.revealPassword(for: changed).password == "pw2")
        try await reopened.delete(id: saved.id)
        #expect(try await reopened.allCredentials().isEmpty)
    }
}
