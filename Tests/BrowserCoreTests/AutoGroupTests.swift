import Foundation
import Testing
@testable import BrowserCore

@Suite @MainActor struct AutoGroupTests {
    @Test func categoriesMatchBySiteKindNotHost() {
        #expect(BrowserStore.category(for: URL(string: "https://www.youtube.com/watch?v=1"))?.name == "Video")
        #expect(BrowserStore.category(for: URL(string: "https://music.youtube.com/"))?.name == "Music")   // most specific wins
        #expect(BrowserStore.category(for: URL(string: "https://en.wikipedia.org/wiki/X"))?.name == "Reference")
        #expect(BrowserStore.category(for: URL(string: "https://www.google.com/maps/place"))?.name == "Maps & Travel")
        #expect(BrowserStore.category(for: URL(string: "https://www.google.com/search?q=a")) == nil)
        #expect(BrowserStore.category(for: URL(string: "https://notgithub.com")) == nil)
        #expect(BrowserStore.category(for: URL(string: "https://example.com")) == nil)
    }

    @Test func groupsCategoriesWithTwoOrMoreTabs() {
        let s = BrowserStore()
        let sid = s.currentSpace.id
        let a = s.openTab(URL(string: "https://www.github.com/a"))
        let b = s.openTab(URL(string: "https://stackoverflow.com/q/1"))
        let lone = s.openTab(URL(string: "https://example.com"))
        #expect(s.groupTodayByCategory(in: sid) == 2)
        let folder = s.currentSpace.folders.first { $0.name == "Code" }
        #expect(Set(folder?.tabs ?? []) == [a, b])
        #expect(folder?.icon == "💻")
        #expect(s.currentSpace.today == [lone])
        #expect(s.groupTodayByCategory(in: sid) == 0)   // nothing left to group
    }

    @Test func autoJoinsExistingFolderAndStartsOneAtThree() {
        let s = BrowserStore()
        let x = s.openTab(URL(string: "https://docs.google.com/document/d/1"))
        #expect(!s.autoGroup(x))
        let y = s.openTab(URL(string: "https://www.notion.so/page"))
        #expect(!s.autoGroup(y))
        let z = s.openTab(URL(string: "https://www.figma.com/file/3"))
        #expect(s.autoGroup(z))
        let folder = s.currentSpace.folders.first { $0.name == "Docs & Work" }
        #expect(Set(folder?.tabs ?? []) == [x, y, z])
        let w = s.openTab(URL(string: "https://linear.app/team/issue/4"))
        #expect(s.autoGroup(w))
        #expect(s.currentSpace.folders.count == 1)
        #expect(s.currentSpace.folders[0].tabs.contains(w))
    }

    @Test func newGroupsGoUnderTheFoldersYouMade() {
        let s = BrowserStore()
        let sid = s.currentSpace.id
        s.newFolder(in: sid, name: "Lisbon trip")
        s.newFolder(in: sid, name: "Recipes")
        for u in ["https://github.com/a", "https://stackoverflow.com/q/1", "https://www.youtube.com/watch?v=1", "https://vimeo.com/2"] { s.openTab(URL(string: u)) }
        #expect(s.groupTodayByCategory(in: sid) == 4)
        let names = s.currentSpace.folders.sorted { $0.position < $1.position }.map(\.name)
        #expect(Set(names.prefix(2)) == ["Lisbon trip", "Recipes"])
        #expect(Set(names.suffix(2)) == ["Code", "Video"])
    }
}
