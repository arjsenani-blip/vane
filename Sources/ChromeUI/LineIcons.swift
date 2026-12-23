import AppKit
import BrowserCore

/// The sidebar's own thin line icons (24×24, 1.6 pt round strokes), drawn as
/// template images so they follow the text colour in light and dark.
@MainActor
enum LineIcons {
    static let folder = image(#"<path d="M3 8.5a3 3 0 0 1 3-3h3.2l2.3 2.5H18a3 3 0 0 1 3 3V16a3 3 0 0 1-3 3H6a3 3 0 0 1-3-3z"/>"#)

    /// One icon per automatic tab group, by the group's name in `BrowserStore.categories`.
    static let groups: [String: NSImage] = [
        "Maps & Travel": image(#"<path d="M12 21C8 16.8 5.5 13.6 5.5 10a6.5 6.5 0 0 1 13 0c0 3.6-2.5 6.8-6.5 11z"/><circle cx="12" cy="10" r="1.1" fill="black" stroke="none"/>"#),
        "Video": image(#"<rect x="3" y="5" width="18" height="14" rx="4"/><path d="M10.5 9.5l4 2.5-4 2.5z"/>"#),
        "Code": image(#"<path d="M8.5 6.5L3 12l5.5 5.5M15.5 6.5L21 12l-5.5 5.5"/>"#),
        "Messages": image(#"<path d="M12 4.5c5 0 9 3.2 9 7.2s-4 7.2-9 7.2c-1.2 0-2.3-.2-3.3-.5L4.5 20l.9-3.7C3.9 15.1 3 13.5 3 11.7c0-4 4-7.2 9-7.2z"/>"#),
        "Social": image(#"<circle cx="9" cy="12" r="6"/><circle cx="15" cy="12" r="6"/>"#),
        "Music": image(#"<circle cx="8.5" cy="17" r="3.5"/><path d="M12 17V4c.5 3 2.5 4.5 5.5 5"/>"#),
        "Shopping": image(#"<path d="M5 8.5h14l1 11.5H4zM8.5 8.5V7a3.5 3.5 0 0 1 7 0v1.5"/>"#),
        "Docs & Work": image(#"<rect x="5" y="3" width="14" height="18" rx="3.5"/><path d="M9 9h6M9 13h3.5"/>"#),
        "AI": image(#"<path d="M12 3c.8 5.8 3.2 8.2 9 9-5.8.8-8.2 3.2-9 9-.8-5.8-3.2-8.2-9-9 5.8-.8 8.2-3.2 9-9z"/>"#),
        "News": image(#"<path d="M4 5.5h16M4 11h7M4 15h7M4 19h7"/><rect x="15" y="11" width="5" height="8" rx="1.5"/>"#),
        "Reference": image(#"<path d="M12 7c-2-1.6-5-2-9-2v13c4 0 7 .4 9 2 2-1.6 5-2 9-2V5c-4 0-7 .4-9 2zM12 7v13"/>"#),
        "Money": image(#"<rect x="3" y="5.5" width="18" height="13" rx="3.5"/><path d="M3 10.5h18"/>"#),
    ]

    /// A folder row's icon. Automatic groups get their group's line icon, an emoji or
    /// symbol the user picked stays as picked, everything else is a plain folder.
    static func icon(for f: FolderRow) -> NSImage? {
        if let group = groupName(of: f) { return groups[group] }
        return f.icon.flatMap { NSImage.spaceIcon($0, pointSize: 13) } ?? folder
    }

    /// The automatic group a folder stands for, or nil for one the user made.
    nonisolated static func groupName(of f: FolderRow) -> String? {
        let all = BrowserStore.categories
        // Old by-site groups are named for a domain ("github.com") and carry no icon.
        guard let icon = f.icon else {
            return all.first { $0.name == f.name }?.name ?? BrowserStore.category(for: URL(string: "https://" + f.name))?.name
        }
        return all.first { $0.icon == icon }?.name
    }

    private static func image(_ body: String) -> NSImage {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="black" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round">"# + body + "</svg>"
        let image = NSImage(data: Data(svg.utf8)) ?? NSImage()
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }
}
