import Foundation
import Testing
@testable import BrowserCore

@Suite @MainActor struct TrailTests {
    private func url(_ s: String) -> URL? { URL(string: "https://\(s)") }

    @Test func linksLineUpUnderTheTabTheyCameFrom() {
        let s = BrowserStore()
        let root = s.openTab(url("example.com"))
        let loose = s.openTab(url("example.org"))
        let a = s.openTab(url("a.example"), from: root, select: false)!
        let b = s.openTab(url("b.example"), from: a, select: true)!
        #expect(s.currentSpace.today == [loose, root, a, b])
        #expect([root, a, b].allSatisfy { s.tabs[$0]?.trail == root })
        #expect(s.tabs[loose]?.trail == nil)
        // Closing the first tab leaves the rest together; reopening a tab puts it back at the end.
        s.close(root); s.close(a); s.reopenClosed()
        #expect(s.currentSpace.today == [loose, b, a])
    }

    @Test func movingJoinsAndLeaves() {
        let s = BrowserStore()
        let root = s.openTab(url("example.com"))
        let loose = s.openTab(url("example.org"))
        let a = s.openTab(url("a.example"), from: root, select: false)!
        s.move(a, to: .today, at: 0)
        #expect(s.tabs[a]?.trail == nil)
        let b = s.openTab(url("b.example"), from: root, select: false)!
        s.move(loose, to: .today, at: 2)
        #expect(s.currentSpace.today == [a, root, loose, b])
        #expect(s.tabs[loose]?.trail == root)
        s.move(b, to: .pinned)
        #expect(s.tabs[b]?.trail == nil)
        #expect(s.openTab(url("c.example"), from: b, select: false).flatMap { s.tabs[$0]?.trail } == nil)
    }

    @Test func groupsLeaveTrailsAlone() {
        let s = BrowserStore()
        let root = s.openTab(url("example.com"))
        let v = s.openTab(url("www.youtube.com/watch?v=1"), from: root, select: false)!
        let w = s.openTab(url("vimeo.com/2"), from: root, select: false)!
        #expect(!s.autoGroup(v))
        #expect(s.groupTodayByCategory(in: s.currentSpace.id) == 0)
        #expect(s.currentSpace.today == [root, v, w])
    }

    @Test func sessionsSavedBeforeTrailsStillLoad() throws {
        let data = try JSONEncoder().encode(TabRecord(url: url("example.com")))
        #expect(!String(decoding: data, as: UTF8.self).contains("trail"))
        #expect(try JSONDecoder().decode(TabRecord.self, from: data).trail == nil)
    }
}
