import Foundation
import Testing
@testable import WebEngine

@Suite struct SiteQuirksTests {
    @Test func apClassroomSignInGetsDestination() {
        let r = SiteQuirks.redirect(for: URL(string: "https://myap.collegeboard.org/login")!)
        #expect(r?.absoluteString == "https://myap.collegeboard.org/login?DURL=https://apclassroom.collegeboard.org/")
        let q = SiteQuirks.redirect(for: URL(string: "https://myap.collegeboard.org/login?from=x")!)
        #expect(q?.absoluteString == "https://myap.collegeboard.org/login?from=x&DURL=https://apclassroom.collegeboard.org/")
    }

    @Test func leavesOtherURLsAlone() {
        #expect(SiteQuirks.redirect(for: URL(string: "https://myap.collegeboard.org/login?DURL=https://apclassroom.collegeboard.org/")!) == nil)
        #expect(SiteQuirks.redirect(for: URL(string: "https://myap.collegeboard.org/dashboard")!) == nil)
        #expect(SiteQuirks.redirect(for: URL(string: "https://apstudents.collegeboard.org/login")!) == nil)
    }
}
