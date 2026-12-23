import Foundation
import Testing
@testable import Credentials

/// Stands in for Touch ID and counts how often it asked.
private actor Finger: UserPresenceAuthenticating {
    let accepts: Bool
    var asked = 0
    init(accepts: Bool = true) { self.accepts = accepts }
    func authenticate(reason: String) async -> Bool { asked += 1; return accepts }
}

private final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 0) }

@Suite struct UnlockTests {
    @Test func fillingAsksOncePerFiveMinutesAndAgainAfterLocking() async throws {
        let finger = Finger(), clock = Clock()
        let store = PasswordStore.inMemory(gate: UserPresenceGate(authenticator: finger, now: { clock.now }))
        let coordinator = CredentialsCoordinator(store: store)
        try await coordinator.confirmSave(host: "example.com", username: "ana", password: "pw")
        let login = try #require(await coordinator.didFindForms(host: "www.example.com").first)
        #expect(await finger.asked == 0)

        #expect(await coordinator.fillValues(for: login)?.password == "pw")
        #expect(await coordinator.fillValues(for: login)?.password == "pw")
        #expect(await finger.asked == 1)
        clock.now += 301
        _ = await coordinator.fillValues(for: login)
        #expect(await finger.asked == 2)
        await store.gate.lock()
        _ = await coordinator.fillValues(for: login)
        #expect(await finger.asked == 3)
        // Showing a password always asks, even inside the five minutes.
        #expect(try await store.revealPassword(for: login.credential).password == "pw")
        #expect(await finger.asked == 4)
    }

    @Test func refusedFingerGivesNothing() async throws {
        let store = PasswordStore.inMemory(gate: UserPresenceGate(authenticator: Finger(accepts: false)))
        let coordinator = CredentialsCoordinator(store: store)
        try await coordinator.confirmSave(host: "example.com", username: "ana", password: "pw")
        let login = try #require(await coordinator.didFindForms(host: "example.com").first)
        #expect(await coordinator.fillValues(for: login) == nil)
        await #expect(throws: PasswordStoreError.userPresenceRequired) { try await store.revealPassword(for: login.credential) }
    }

    @Test func submitOffersSaveUpdateOrNothing() async throws {
        let coordinator = CredentialsCoordinator(store: .inMemory(), neverSaveDomains: ["never.com"])
        #expect(await coordinator.didSubmit(host: "example.com", username: "ana", password: "a") == .offerSave(host: "example.com", username: "ana"))
        try await coordinator.confirmSave(host: "example.com", username: "ana", password: "a")
        #expect(await coordinator.didSubmit(host: "example.com", username: "ana", password: "a") == .nothing)
        guard case .offerUpdate = await coordinator.didSubmit(host: "example.com", username: "ana", password: "b") else { Issue.record("no update offer"); return }
        #expect(await coordinator.didSubmit(host: "login.never.com", username: "ana", password: "a") == .nothing)
        #expect(await coordinator.didFindForms(host: "example.org").isEmpty)
    }
}
