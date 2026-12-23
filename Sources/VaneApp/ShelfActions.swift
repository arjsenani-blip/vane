import AppKit
import BrowserCore
import ChromeUI
import ImageIO
import UniformTypeIdentifiers

/// What the shelf does when things are dropped on it, clicked or removed.
extension BrowserWindowController {
    func sidebarShelfDrop(_ drops: [ShelfDrop], fromPage: Bool) {
        guard !isPrivateWindow else { return }
        let page = fromPage ? store.selectedTab?.url : nil
        let shelf = app.shelf
        for drop in drops {
            guard !shelf.isFull else { return Toast.show("The shelf is full. Remove something first.", in: window) }
            switch drop {
            case .file(let url, let isImage):
                // An image file shows as a picture but stays where it is.
                shelf.add(ShelfItem(kind: isImage ? .image : .file, text: url.lastPathComponent, file: url))
            case .link(let url, let title):
                let name = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                shelf.add(ShelfItem(kind: .link, text: name.isEmpty ? url.host() ?? url.absoluteString : name, url: url))
            case .text(let raw):
                if let item = ShelfItem.fromText(raw, page: page) { shelf.add(item) }
            case .picture(let data):
                let id = UUID()
                guard let file = try? shelf.newPictureFile(id: id, ext: "png").deletingPathExtension() else { continue }
                Task { [weak self] in
                    guard let saved = await Task.detached(priority: .userInitiated, operation: { ShelfPicture.save(data, to: file) }).value else {
                        return Toast.show("That picture couldn't be saved to the shelf.", in: self?.window)
                    }
                    shelf.add(ShelfItem(id: id, kind: .image, text: "Picture", url: page, file: saved))
                }
            }
        }
    }

    func sidebarShelfOpen(_ item: ShelfItem) {
        if let url = item.url { store.openTab(url, select: true) } else if let file = item.file { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    }

    func sidebarShelfRemove(_ id: UUID) { app.shelf.remove(id) }

    func sidebarShelfMenu(for item: ShelfItem?) -> NSMenu? {
        let menu = NSMenu()
        if let item {
            if item.url != nil {
                menu.addItem(ClosureMenuItem(title: item.kind == .link ? "Open Link" : "Open Its Page") { [weak self] in self?.sidebarShelfOpen(item) })
            }
            if let file = item.file {
                menu.addItem(ClosureMenuItem(title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) })
            }
            menu.addItem(ClosureMenuItem(title: "Copy") {
                let pb = NSPasteboard.general
                pb.clearContents()
                switch item.kind {
                case .text: pb.setString(item.text, forType: .string)
                case .link: if let u = item.url { pb.writeObjects([u as NSURL]); pb.setString(u.absoluteString, forType: .string) }
                case .image: if let f = item.file, let image = NSImage(contentsOf: f) { pb.writeObjects([image]) }
                case .file: if let f = item.file { pb.writeObjects([f as NSURL]) }
                }
            })
            menu.addItem(ClosureMenuItem(title: "Remove from Shelf") { [weak self] in self?.sidebarShelfRemove(item.id) })
            menu.addItem(.separator())
        }
        menu.addItem(ClosureMenuItem(title: "Empty Shelf") { [weak self] in self?.app.shelf.removeAll() })
        return menu
    }
}

enum ShelfPicture {
    /// Writes a copy no larger than 2400 px: PNG when it has see-through parts, JPEG otherwise.
    nonisolated static func save(_ data: Data, to base: URL) -> URL? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 2400,
              ] as CFDictionary) else { return nil }
        let opaque = [.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo)
        let file = base.appendingPathExtension(opaque ? "jpg" : "png")
        guard let out = CGImageDestinationCreateWithURL(file as CFURL, (opaque ? UTType.jpeg : .png).identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(out) ? file : nil
    }
}
