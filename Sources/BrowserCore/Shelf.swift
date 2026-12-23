import Foundation

/// Something kept in the sidebar's shelf: a picture, a quote, a link or a file.
public struct ShelfItem: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case image, text, link, file }
    public var id = UUID()
    public var kind: Kind
    /// The quote itself, a link's or file's name; empty for pictures.
    public var text: String
    /// Where a link goes; for pictures and quotes, the page they came from.
    public var url: URL?
    /// The picture's or file's place on disk.
    public var file: URL?

    public init(id: UUID = UUID(), kind: Kind, text: String = "", url: URL? = nil, file: URL? = nil) {
        self.id = id; self.kind = kind; self.text = text; self.url = url; self.file = file
    }

    /// Dropped text: a lone web address is a link, anything else is a quote.
    public static func fromText(_ raw: String, page: URL?) -> ShelfItem? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains(where: \.isWhitespace), let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil {
            return ShelfItem(kind: .link, text: url.host() ?? text, url: url)
        }
        return ShelfItem(kind: .text, text: String(text.prefix(20_000)), url: page)
    }
}

/// The shelf's contents, kept in `Shelf/` beside the other browser data. Reads the disk once.
@MainActor public final class ShelfStore {
    public static let limit = 40
    public private(set) var items: [ShelfItem] = []   // newest first
    public var onChange: (() -> Void)?
    public let folder: URL
    private var list: URL { folder.appending(path: "shelf.json") }

    public init(folder: URL = AppPaths.support.appending(path: "Shelf")) {
        self.folder = folder
        guard let data = try? Data(contentsOf: list), let saved = try? JSONDecoder().decode([ShelfItem].self, from: data) else { return }
        // A file that was moved or deleted since has nothing left to give.
        items = saved.filter { $0.file.map { FileManager.default.fileExists(atPath: $0.path) } ?? true }
    }

    public var isFull: Bool { items.count >= Self.limit }

    /// Where a new picture is written, before `add`.
    public func newPictureFile(id: UUID, ext: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "\(id.uuidString).\(ext)")
    }

    public func add(_ item: ShelfItem) {
        guard !isFull else { return }
        items.insert(item, at: 0)
        save()
    }

    public func remove(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        discard(items.remove(at: i))
        save()
    }

    public func removeAll() {
        items.forEach(discard)
        items = []
        save()
    }

    /// Deletes only pictures the shelf made itself, never a file it points at.
    private func discard(_ item: ShelfItem) {
        guard item.kind == .image, let f = item.file, f.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: f)
    }

    private func save() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(items).write(to: list, options: .atomic)
        onChange?()
    }
}
