import Testing
import CoreGraphics
@testable import BrowserCore

@Test func windowKeepsProportionsAcrossScreens() {
    let big = CGRect(x: 0, y: 0, width: 2560, height: 1440), small = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let f = WindowSizing.defaultFrame(in: big)
    #expect(abs(f.width / big.width - 0.86) < 0.01 && abs(f.height / big.height - 0.86) < 0.01)
    let s = WindowSizing.scale(f, from: big, to: small)
    #expect(abs(s.width / small.width - 0.86) < 0.01 && small.contains(s))
    let huge = CGRect(x: -500, y: 2000, width: 4000, height: 3000)
    #expect(small.contains(WindowSizing.fit(huge, in: small)))
    #expect(WindowSizing.sidebarWidth(forWindowWidth: 3000, min: 200, max: 400) == 400)
    #expect(WindowSizing.sidebarWidth(forWindowWidth: 800, min: 200, max: 400) == 200)
}
