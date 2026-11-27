import Foundation

/// Where a page's own declared icon applies. Google keeps Docs, Sheets, Slides
/// and Forms on one host (docs.google.com) with one /favicon.ico, so a
/// host-only cache shows the same icon for all of them. The page's
/// `<link rel=icon>` is remembered per host + first path segment instead.
public enum IconScope {
    /// "docs.google.com~spreadsheets" for docs.google.com/spreadsheets/d/…; nil for a bare host or non-web URL.
    public static func key(for page: URL) -> String? {
        guard page.scheme == "http" || page.scheme == "https", let host = page.host(), !host.isEmpty,
              let first = page.pathComponents.dropFirst().first, !first.isEmpty else { return nil }
        let safe = first.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return safe.isEmpty ? nil : host + "~" + safe.prefix(40)
    }

    /// True when the declared icon is worth keeping: a web URL that isn't just the host's own /favicon.ico
    /// (that one the host cache already has). shortcut: data: icons are skipped; inline them if a site needs it.
    public static func isDistinct(icon: URL, page: URL) -> Bool {
        guard icon.scheme == "http" || icon.scheme == "https" else { return false }
        return !(icon.host() == page.host() && icon.path == "/favicon.ico" && icon.query == nil)
    }

    /// A stable file name for an icon URL (FNV-1a; Swift's hashValue changes per launch).
    public static func fileName(for icon: URL) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in icon.absoluteString.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return "i-" + String(h, radix: 16)
    }
}
