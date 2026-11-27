import Foundation
import Testing
@testable import BrowserCore

@Suite @MainActor struct AutoGroupTests {
    @Test func groupsSitesWithTwoOrMoreTabs() {
        let s = BrowserStore()
        let sid = s.currentSpace.id
        let a = s.openTab(URL(string: "https://www.github.com/a"))
        let b = s.openTab(URL(string: "https://github.com/b"))
        let lone = s.openTab(URL(string: "https://example.com"))
        #expect(s.groupTodayBySite(in: sid) == 2)
        let folder = s.currentSpace.folders.first { $0.name == "github.com" }
        #expect(Set(folder?.tabs ?? []) == [a, b])
        #expect(s.currentSpace.today == [lone])
        #expect(s.groupTodayBySite(in: sid) == 0)   // nothing left to group
    }

    @Test func autoJoinsExistingFolderAndStartsOneAtThree() {
        let s = BrowserStore()
        let sid = s.currentSpace.id
        let x = s.openTab(URL(string: "https://docs.google.com/document/d/1"))
        #expect(!s.autoGroup(x))
        let y = s.openTab(URL(string: "https://docs.google.com/spreadsheets/d/2"))
        #expect(!s.autoGroup(y))
        let z = s.openTab(URL(string: "https://docs.google.com/presentation/d/3"))
        #expect(s.autoGroup(z))
        let folder = s.currentSpace.folders.first { $0.name == "docs.google.com" }
        #expect(Set(folder?.tabs ?? []) == [x, y, z])
        let w = s.openTab(URL(string: "https://docs.google.com/forms/d/4"))
        #expect(s.autoGroup(w))
        #expect(s.currentSpace.folders.count == 1)
        #expect(s.currentSpace.folders[0].tabs.contains(w))
        _ = sid
    }
}
