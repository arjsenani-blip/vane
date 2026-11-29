import AppKit
import BrowserCore

/// Favicons fetched from the site itself (never a third-party favicon
/// service), cached in memory and on disk by host.
@MainActor
public final class Favicons {
    public static let shared = Favicons()
    private var memory: [String: NSImage] = [:]
    private var inflight: Set<String> = []
    private var waiters: [String: [(NSImage?) -> Void]] = [:]
    private let folder: URL
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 8
        return URLSession(configuration: config)
    }()

    init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        folder = base.appending(path: "Vane/Favicons", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Scope ("docs.google.com~spreadsheets") → icon file name, for pages whose
    /// declared icon differs from the host's. Loaded once; written only when it changes.
    private lazy var scopes: [String: String] = {
        guard let data = try? Data(contentsOf: scopesFile) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }()
    private var scopesFile: URL { folder.appending(path: "scopes.json") }

    public func cached(for url: URL?) -> NSImage? {
        guard let url, let host = url.host() else { return nil }
        if let key = IconScope.key(for: url), let name = scopes[key] {
            if let image = memory[name] { return image }
            if let image = NSImage(contentsOf: folder.appending(path: name + ".png")) { memory[name] = image; return image }
        }
        if let image = memory[host] { return image }
        let file = folder.appending(path: host + ".png")
        if let image = NSImage(contentsOf: file) { memory[host] = image; return image }
        return nil
    }

    public func load(for url: URL?, completion: @escaping (NSImage?) -> Void) {
        guard let url, let host = url.host(), let scheme = url.scheme, scheme.hasPrefix("http") else { return completion(nil) }
        if let image = cached(for: url) { return completion(image) }
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = host
        parts.port = url.port
        parts.path = "/favicon.ico"
        // A host that can't form a URL (malformed or odd IPv6) gets no icon rather than a crash.
        guard let icon = parts.url else { return completion(nil) }
        fetch(icon, as: host, completion: completion)
    }

    /// Remembers the icon a page declares (`<link rel=icon>`) for its scope, when it
    /// isn't just the host's /favicon.ico. Calls `changed` only when a new icon is
    /// in place, so the caller refreshes rows once; a known icon costs one lookup.
    public func learn(page: URL, icon: URL, changed: @escaping () -> Void) {
        guard let key = IconScope.key(for: page), IconScope.isDistinct(icon: icon, page: page) else { return }
        let name = IconScope.fileName(for: icon)
        if scopes[key] == name { return }
        let assign = { [weak self] in
            guard let self else { return }
            self.scopes[key] = name
            if let data = try? JSONEncoder().encode(self.scopes) { try? data.write(to: self.scopesFile, options: .atomic) }
            changed()
        }
        if memory[name] != nil || FileManager.default.fileExists(atPath: folder.appending(path: name + ".png").path) { return assign() }
        fetch(icon, as: name) { image in if image != nil { assign() } }
    }

    /// One cookieless fetch per key at a time; the PNG lands at <key>.png.
    private func fetch(_ icon: URL, as key: String, completion: @escaping (NSImage?) -> Void) {
        waiters[key, default: []].append(completion)
        guard !inflight.contains(key) else { return }
        inflight.insert(key)
        let file = folder.appending(path: key + ".png")
        let session = self.session
        Task.detached(priority: .utility) {
            var image: NSImage?
            if let (data, response) = try? await session.data(from: icon),
               (response as? HTTPURLResponse)?.statusCode == 200,
               let decoded = NSImage(data: data), decoded.isValid {
                image = decoded
                if let tiff = decoded.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: file)
                }
            }
            await MainActor.run { [image] in
                self.inflight.remove(key)
                if let image { self.memory[key] = image }
                self.waiters.removeValue(forKey: key)?.forEach { $0(image) }
            }
        }
    }

    /// Weakly keyed by the image: an ObjectIdentifier key outlives its image,
    /// grows without bound, and hands a freed icon's answer to whichever new
    /// image reuses the address. Value: bit 0 = dark ink, bit 1 = a grey glyph on transparency.
    private static let darkness = NSMapTable<NSImage, NSNumber>.weakToStrongObjects()
    private static let lightened = NSMapTable<NSImage, NSImage>.weakToStrongObjects()

    /// True for icons that are mostly dark ink (they vanish on dark themes).
    /// The globe placeholder is tinted for both and never counts.
    public static func isDark(_ image: NSImage) -> Bool { tone(image) & 1 != 0 }

    /// How a favicon should sit on a dark surface: dark grey glyphs (GitHub, X,
    /// Notion…) are redrawn in light ink like a symbol; dark full-colour or
    /// opaque icons keep a small light plate.
    public static func onDark(_ image: NSImage) -> (image: NSImage, plate: Bool) {
        let t = tone(image)
        guard t & 1 != 0 else { return (image, false) }
        guard t & 2 != 0 else { return (image, true) }
        if let done = lightened.object(forKey: image) { return (done, false) }
        let ink = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            NSColor(white: 0.9, alpha: 1).set()
            rect.fill(using: .sourceAtop)
            return true
        }
        lightened.setObject(ink, forKey: image)
        return (ink, false)
    }

    private static func tone(_ image: NSImage) -> Int {
        if image === placeholderImage { return 0 }
        if let known = darkness.object(forKey: image) { return known.intValue }
        var result = 0
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let w = 16, h = 16
            var px = [UInt8](repeating: 0, count: w * h * 4)
            if let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                var lum = 0.0, weight = 0.0, chroma = 0.0
                for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] > 40 {
                    let a = Double(px[i + 3]) / 255
                    let r = Double(px[i]) / 255 / a, g = Double(px[i + 1]) / 255 / a, b = Double(px[i + 2]) / 255 / a
                    lum += 0.2126 * r + 0.7152 * g + 0.0722 * b
                    chroma += max(r, g, b) - min(r, g, b)
                    weight += 1
                }
                if weight > 8 && lum / weight < 0.22 {
                    result = 1
                    // Grey ink that leaves at least a fifth of the square clear: safe to recolour.
                    if chroma / weight < 0.08 && weight < Double(w * h) * 0.8 { result |= 2 }
                }
            }
        }
        darkness.setObject(NSNumber(value: result), forKey: image)
        return result
    }

    /// A neutral placeholder for sites without an icon: the system globe,
    /// tinted secondary so it reads in light and dark. One shared instance.
    public static func placeholder(hue: Double? = nil) -> NSImage { placeholderImage }

    private static let placeholderImage: NSImage = {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            .applying(.init(paletteColors: [NSColor.secondaryLabelColor]))
        return NSImage(systemSymbolName: "globe", accessibilityDescription: nil)?.withSymbolConfiguration(config) ?? NSImage()
    }()
}
