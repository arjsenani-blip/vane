import Foundation
import Testing
@testable import BrowserCore

@MainActor @Suite struct SiteSettingsTests {
    @Test func savesPerHostAndDropsDefaults() {
        let d = UserDefaults(suiteName: "SiteSettingsTests-\(UUID())")!
        let store = SiteSettingsStore(defaults: d)
        var s = store["www.Example.com"]
        s.fingerprintProtection = false
        s.zoom = 1.25
        store["www.Example.com"] = s
        let reopened = SiteSettingsStore(defaults: d)
        #expect(reopened["example.com"].zoom == 1.25)
        #expect(reopened.fingerprintExempt == ["example.com"])
        reopened["example.com"] = SiteSettings()
        #expect(SiteSettingsStore(defaults: d).fingerprintExempt.isEmpty)
    }
}
