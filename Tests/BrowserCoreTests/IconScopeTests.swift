import Foundation
import Testing
@testable import BrowserCore

@Suite struct IconScopeTests {
    @Test func googleAppsGetTheirOwnScope() {
        let sheet = URL(string: "https://docs.google.com/spreadsheets/d/abc/edit#gid=0")!
        let doc = URL(string: "https://docs.google.com/document/d/xyz/edit")!
        #expect(IconScope.key(for: sheet) == "docs.google.com~spreadsheets")
        #expect(IconScope.key(for: doc) == "docs.google.com~document")
        #expect(IconScope.key(for: URL(string: "https://docs.google.com/")!) == nil)
        #expect(IconScope.key(for: URL(string: "file:///tmp/a/b")!) == nil)
    }

    @Test func hostFaviconAndDataIconsAreNotDistinct() {
        let page = URL(string: "https://docs.google.com/document/d/x")!
        #expect(!IconScope.isDistinct(icon: URL(string: "https://docs.google.com/favicon.ico")!, page: page))
        #expect(!IconScope.isDistinct(icon: URL(string: "data:image/png;base64,AAAA")!, page: page))
        #expect(IconScope.isDistinct(icon: URL(string: "https://ssl.gstatic.com/docs/documents/images/kix-favicon7.ico")!, page: page))
    }

    @Test func fileNameIsStableAndDiffers() {
        let a = URL(string: "https://x.example/a.png")!, b = URL(string: "https://x.example/b.png")!
        #expect(IconScope.fileName(for: a) == IconScope.fileName(for: a))
        #expect(IconScope.fileName(for: a) != IconScope.fileName(for: b))
    }
}
