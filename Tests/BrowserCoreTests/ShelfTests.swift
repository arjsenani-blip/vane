import Foundation
import Testing
@testable import BrowserCore

@Suite @MainActor struct ShelfTests {
    private func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "shelf-\(UUID().uuidString)") }

    @Test func textBecomesLinkOrQuote() {
        #expect(ShelfItem.fromText(" https://example.com/a \n", page: nil)?.kind == .link)
        #expect(ShelfItem.fromText("see https://example.com", page: nil)?.kind == .text)
        #expect(ShelfItem.fromText("javascript:alert(1)", page: nil)?.kind == .text)
        #expect(ShelfItem.fromText("  \n", page: nil) == nil)
    }

    @Test func survivesRelaunchAndCleansUpOnlyItsOwnPictures() throws {
        let dir = folder(), outside = folder().appendingPathExtension("txt")
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: outside) }
        try Data("mine".utf8).write(to: outside)
        let store = ShelfStore(folder: dir)
        let id = UUID(), picture = try store.newPictureFile(id: id, ext: "png")
        try Data([1]).write(to: picture)
        store.add(ShelfItem(id: id, kind: .image, file: picture))
        store.add(ShelfItem(kind: .file, text: "notes", file: outside))
        #expect(ShelfStore(folder: dir).items == store.items)
        store.removeAll()
        #expect(!FileManager.default.fileExists(atPath: picture.path))
        #expect(FileManager.default.fileExists(atPath: outside.path))
        #expect(ShelfStore(folder: dir).items.isEmpty)
    }

    @Test func stopsAtTheLimitAndDropsMissingFiles() {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ShelfStore(folder: dir)
        store.add(ShelfItem(kind: .file, text: "gone", file: dir.appending(path: "gone.pdf")))
        for i in 0..<60 { store.add(ShelfItem(kind: .text, text: "\(i)")) }
        #expect(store.items.count == ShelfStore.limit)
        #expect(ShelfStore(folder: dir).items.count == ShelfStore.limit - 1)
    }
}
