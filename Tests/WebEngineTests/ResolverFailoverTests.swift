import Foundation
import Testing
@testable import WebEngine

@Suite struct ResolverFailoverTests {
    @Test func repeatedConnectFailuresMoveToABackupResolver() {
        let engine = ProxyEngine(resolver: .mullvad, expectedAuthorization: nil)
        engine.queue.sync {
            engine.recordUpstream(success: false)
            engine.recordUpstream(success: true)          // a success resets the run
            engine.recordUpstream(success: false)
            engine.recordUpstream(success: false)
        }
        #expect(engine.queue.sync { engine.usingBackupResolver } == false)
        engine.queue.sync { engine.recordUpstream(success: false) }
        #expect(engine.queue.sync { engine.usingBackupResolver })
    }

    @Test func aBlockedBackupFallsBackToSystemDNSOnce() {
        let engine = ProxyEngine(resolver: .quad9, expectedAuthorization: nil)
        let calls = Counter()
        engine.queue.sync { engine.onSystemDNSFallback = { calls.add() } }
        engine.queue.sync { for _ in 0..<ProxyEngine.failoverThreshold { engine.recordUpstream(success: false) } }
        #expect(engine.queue.sync { engine.usingBackupResolver && !engine.usingSystemDNS })
        engine.queue.sync { for _ in 0..<ProxyEngine.systemFallbackThreshold { engine.recordUpstream(success: false) } }
        #expect(engine.queue.sync { engine.usingSystemDNS })
        engine.queue.sync { for _ in 0..<20 { engine.recordUpstream(success: false) } }
        #expect(calls.value == 1)
        engine.setResolver(.quad9)                         // changing the setting tries encrypted DNS again
        #expect(engine.queue.sync { !engine.usingSystemDNS && !engine.usingBackupResolver })
    }

    @Test func aNewNetworkRetriesTheChosenResolver() {
        let engine = ProxyEngine(resolver: .quad9, expectedAuthorization: nil)
        engine.queue.sync {
            engine.networkChanged(signature: "home")
            for _ in 0..<(ProxyEngine.failoverThreshold + ProxyEngine.systemFallbackThreshold) { engine.recordUpstream(success: false) }
        }
        #expect(engine.queue.sync { engine.usingSystemDNS })
        engine.queue.sync { engine.networkChanged(signature: "home") }   // same network: no reset
        #expect(engine.queue.sync { engine.usingSystemDNS })
        engine.queue.sync { engine.networkChanged(signature: "hotspot") }
        #expect(engine.queue.sync { !engine.usingSystemDNS && !engine.usingBackupResolver })
    }

    @Test func backupsStayEncryptedAndOffHasNone() {
        #expect(ProxyEngine.backup(for: .mullvad) == .quad9)
        #expect(ProxyEngine.backup(for: .quad9) == .cloudflare)
        #expect(ProxyEngine.backup(for: .off) == nil)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func add() { lock.withLock { n += 1 } }
    var value: Int { lock.withLock { n } }
}
