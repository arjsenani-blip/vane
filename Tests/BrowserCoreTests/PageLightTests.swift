import Foundation
import Testing
@testable import BrowserCore

struct PageLightTests {
    private func picture(_ rows: [(UInt8, UInt8, UInt8)]) -> [UInt8] {
        rows.flatMap { c in (0..<8).flatMap { _ in [c.0, c.1, c.2, 255] as [UInt8] } }
    }
    private func theme(_ rows: [(UInt8, UInt8, UInt8)]) -> SpaceTheme? { PageLight.theme(rgba: picture(rows), width: 8, height: rows.count) }

    @Test func plainPagesKeepTheSpaceColour() {
        #expect(theme([(255, 255, 255), (250, 250, 248), (120, 120, 120), (255, 255, 255)]) == nil)
        #expect(PageLight.theme(rgba: [], width: 8, height: 4) == nil)
    }
    @Test func topAndBottomGetTheirOwnHue() throws {
        let t = try #require(theme([(60, 120, 230), (60, 120, 230), (240, 130, 40), (240, 130, 40)]))
        #expect(abs(t.top.hue - 0.61) < 0.03)
        #expect(abs(t.bottom.hue - 0.075) < 0.03)
    }
    @Test func dimPhotosStayLightAndBlackPagesGoDark() throws {
        #expect(try #require(theme([(90, 40, 120), (90, 40, 120), (255, 255, 255), (90, 40, 120)])).isDark == false)
        #expect(try #require(theme([(4, 4, 6), (0, 0, 0), (0, 0, 0), (0, 0, 0)])).isDark)
    }
    @Test func olderAppearanceSettingsStillLoad() throws {
        var a = AppearanceSettings()
        a.pageLight = false; a.unfold = false
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(a)) as? [String: Any])
        json["pageLight"] = nil; json["unfold"] = nil; json["liveFavorites"] = nil
        let old = try JSONDecoder().decode(AppearanceSettings.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.pageLight == nil && old.unfold == nil)
    }
}
