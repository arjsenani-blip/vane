import Foundation
import Testing
@testable import BrowserCore

@Suite struct UpdatePolicyTests {
    @Test func comparesVersions() {
        #expect(UpdatePolicy.isNewer("v1.0.1", than: "1.0.0"))
        #expect(UpdatePolicy.isNewer("1.10.0", than: "1.9.9"))
        #expect(UpdatePolicy.isNewer("2", than: "1.99"))
        #expect(UpdatePolicy.isNewer("1.0.0.1", than: "1.0"))
        #expect(!UpdatePolicy.isNewer("1.0", than: "1.0.0"))
        #expect(!UpdatePolicy.isNewer("v1.0.0", than: "1.0.0"))
        #expect(!UpdatePolicy.isNewer("0.9", than: "1.0"))
        #expect(!UpdatePolicy.isNewer("1.1.0-beta", than: "1.1.0"))
        #expect(!UpdatePolicy.isNewer("garbage", than: "1.0"))
        #expect(!UpdatePolicy.isNewer("2.0", than: "dev"))
        #expect(!UpdatePolicy.isNewer("1..2", than: "1.0"))
    }

    @Test func schedulesDaily() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(UpdatePolicy.isDue(lastCheck: nil, now: now))
        #expect(!UpdatePolicy.isDue(lastCheck: now.addingTimeInterval(-3600), now: now))
        #expect(UpdatePolicy.isDue(lastCheck: now.addingTimeInterval(-24 * 3600), now: now))
        #expect(UpdatePolicy.isDue(lastCheck: now.addingTimeInterval(3600), now: now))
    }

    @Test func skipsDevIdentityUnlessForced() {
        #expect(UpdatePolicy.shouldAutoCheck(enabled: true, bundleID: "app.aegis.browser", forced: false))
        #expect(!UpdatePolicy.shouldAutoCheck(enabled: false, bundleID: "app.aegis.browser", forced: false))
        #expect(!UpdatePolicy.shouldAutoCheck(enabled: true, bundleID: "app.aegis.browser.dev", forced: false))
        #expect(UpdatePolicy.shouldAutoCheck(enabled: false, bundleID: "app.aegis.browser.dev", forced: true))
    }

    @Test func parsesLatestRelease() throws {
        let json = """
        {"tag_name":"v1.2.0","html_url":"https://github.com/arjsenani-blip/vane/releases/tag/v1.2.0","draft":false,"prerelease":false,
         "assets":[{"name":"notes.txt","browser_download_url":"https://github.com/x/notes.txt"},
                   {"name":"Vane-1.2.0.dmg","browser_download_url":"https://github.com/arjsenani-blip/vane/releases/download/v1.2.0/Vane-1.2.0.dmg"}]}
        """
        let r = try #require(UpdatePolicy.parseRelease(Data(json.utf8)))
        #expect(r.version == "1.2.0")
        #expect(r.dmgURL?.lastPathComponent == "Vane-1.2.0.dmg")

        let evilAsset = json.replacingOccurrences(of: "https://github.com/arjsenani-blip/vane/releases/download", with: "http://evil.example")
        #expect(UpdatePolicy.parseRelease(Data(evilAsset.utf8))?.dmgURL == nil)
        let pre = json.replacingOccurrences(of: "\"prerelease\":false", with: "\"prerelease\":true")
        #expect(UpdatePolicy.parseRelease(Data(pre.utf8)) == nil)
        #expect(UpdatePolicy.parseRelease(Data("{}".utf8)) == nil)
    }
}
