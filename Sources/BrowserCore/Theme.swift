import Foundation

/// An sRGB colour, stored in the session so a space keeps its look.
public struct ThemeColor: Codable, Sendable, Hashable {
    public var r: Double, g: Double, b: Double
    public init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }

    public init(hue: Double, saturation: Double, brightness: Double) {
        let h = (hue.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1) * 6
        let c = brightness * saturation, x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)), m = brightness - c
        let (r, g, b): (Double, Double, Double) = switch Int(h) {
        case 0: (c, x, 0)
        case 1: (x, c, 0)
        case 2: (0, c, x)
        case 3: (0, x, c)
        case 4: (x, 0, c)
        default: (c, 0, x)
        }
        self.init(r: r + m, g: g + m, b: b + m)
    }

    /// WCAG relative luminance, for picking light or dark text.
    public var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    public func mixed(with other: ThemeColor, _ t: Double) -> ThemeColor {
        ThemeColor(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
    }

    public var saturation: Double {
        let mx = max(r, g, b), mn = min(r, g, b)
        return mx == 0 ? 0 : (mx - mn) / mx
    }
    public var brightness: Double { max(r, g, b) }

    public var hue: Double {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        guard d > 0 else { return 0 }
        var h: Double = mx == r ? (g - b) / d : mx == g ? 2 + (b - r) / d : 4 + (r - g) / d
        h /= 6
        return h < 0 ? h + 1 : h
    }
}

/// A space's look: a two-stop gradient that tints the window frame, like a
/// coloured sheet of glass behind the sidebar and around the page.
public struct SpaceTheme: Codable, Sendable, Hashable {
    public var top: ThemeColor
    public var bottom: ThemeColor
    /// 0 = barely tinted (near the system background), 1 = full colour.
    public var intensity: Double
    /// A fine film-grain texture over the gradient.
    public var grain: Bool

    public init(top: ThemeColor, bottom: ThemeColor, intensity: Double = 0.7, grain: Bool = true) {
        self.top = top; self.bottom = bottom; self.intensity = intensity; self.grain = grain
    }

    /// A pleasant two-tone gradient around one hue (an analogous neighbour below).
    public static func from(hue: Double) -> SpaceTheme {
        SpaceTheme(top: ThemeColor(hue: hue, saturation: 0.42, brightness: 0.96),
                   bottom: ThemeColor(hue: hue + 0.06, saturation: 0.55, brightness: 0.86))
    }

    public static let presets: [(name: String, theme: SpaceTheme)] = [
        ("Lagoon", SpaceTheme(top: ThemeColor(r: 0.62, g: 0.88, b: 0.84), bottom: ThemeColor(r: 0.36, g: 0.70, b: 0.78))),
        ("Dusk", SpaceTheme(top: ThemeColor(r: 0.98, g: 0.74, b: 0.62), bottom: ThemeColor(r: 0.80, g: 0.52, b: 0.74))),
        ("Grape", SpaceTheme(top: ThemeColor(r: 0.78, g: 0.70, b: 0.98), bottom: ThemeColor(r: 0.52, g: 0.46, b: 0.88))),
        ("Meadow", SpaceTheme(top: ThemeColor(r: 0.80, g: 0.92, b: 0.62), bottom: ThemeColor(r: 0.48, g: 0.76, b: 0.50))),
        ("Ember", SpaceTheme(top: ThemeColor(r: 1.00, g: 0.80, b: 0.46), bottom: ThemeColor(r: 0.94, g: 0.46, b: 0.34))),
        ("Ocean", SpaceTheme(top: ThemeColor(r: 0.60, g: 0.78, b: 1.00), bottom: ThemeColor(r: 0.30, g: 0.46, b: 0.86))),
        ("Rose", SpaceTheme(top: ThemeColor(r: 1.00, g: 0.78, b: 0.84), bottom: ThemeColor(r: 0.90, g: 0.50, b: 0.62))),
        ("Graphite", SpaceTheme(top: ThemeColor(r: 0.80, g: 0.81, b: 0.84), bottom: ThemeColor(r: 0.56, g: 0.58, b: 0.63), grain: true)),
        ("Midnight", SpaceTheme(top: ThemeColor(r: 0.20, g: 0.22, b: 0.34), bottom: ThemeColor(r: 0.08, g: 0.09, b: 0.16), intensity: 1)),
        ("Forest", SpaceTheme(top: ThemeColor(r: 0.18, g: 0.34, b: 0.28), bottom: ThemeColor(r: 0.07, g: 0.16, b: 0.13), intensity: 1)),
        ("White", SpaceTheme(top: ThemeColor(r: 0.95, g: 0.71, b: 0.65), bottom: ThemeColor(r: 0.71, g: 0.74, b: 0.95), intensity: 0.5)),
        ("Blush", SpaceTheme(top: ThemeColor(r: 0.96, g: 0.60, b: 0.53), bottom: ThemeColor(r: 0.66, g: 0.58, b: 0.93))),
        ("Sky", SpaceTheme(top: ThemeColor(r: 0.49, g: 0.71, b: 0.94), bottom: ThemeColor(r: 0.71, g: 0.68, b: 0.95))),
        ("Citrus", SpaceTheme(top: ThemeColor(r: 0.91, g: 0.76, b: 0.42), bottom: ThemeColor(r: 0.55, g: 0.78, b: 0.64))),
        ("Black", SpaceTheme(top: ThemeColor(r: 0.27, g: 0.216, b: 0.235), bottom: ThemeColor(r: 0.125, g: 0.20, b: 0.227), intensity: 1)),
    ]

    /// Dark in light mode too (Midnight, Forest, Black).
    public var isDark: Bool { max(top.brightness, bottom.brightness) <= 0.45 }

    /// The window frame's three stops: a pastel of the space's two hues with a
    /// softer middle, or the same idea in near-black.
    public func frameStops(dark: Bool) -> [ThemeColor] {
        if dark || isDark {
            return [ThemeColor(hue: top.hue, saturation: min(0.22, top.saturation * intensity), brightness: 0.265),
                    ThemeColor(r: 0.157, g: 0.153, b: 0.180),
                    ThemeColor(hue: bottom.hue, saturation: min(0.42, bottom.saturation * intensity * 1.5), brightness: 0.225)]
        }
        func pastel(_ c: ThemeColor) -> ThemeColor {
            ThemeColor(hue: c.hue, saturation: min(0.2, c.saturation * intensity * 0.46), brightness: 0.99)
        }
        let a = pastel(top), b = pastel(bottom)
        return [a, a.mixed(with: b, 0.5).mixed(with: ThemeColor(r: 1, g: 1, b: 1), 0.12), b]
    }

    /// The line beside an open tab group: the same two hues, strong enough to see.
    public func lineStops(dark: Bool) -> [ThemeColor] {
        [top, bottom].map {
            ThemeColor(hue: $0.hue, saturation: min(dark || isDark ? 0.3 : 0.45, $0.saturation), brightness: dark || isDark ? 0.9 : 0.94)
        }
    }
}

/// App-wide appearance, edited in Settings → Appearance.
public struct AppearanceSettings: Codable, Sendable, Hashable {
    public enum Mode: String, Codable, Sendable, CaseIterable { case system, light, dark }
    public enum Density: String, Codable, Sendable, CaseIterable { case compact, comfortable, spacious }
    public var mode: Mode = .system
    public var density: Density = .comfortable
    /// Page card corner radius in points.
    public var cornerRadius: Double = 12
    /// Sidebar text size in points.
    public var fontSize: Double = 13.5
    /// Gap around the page card.
    public var cardInset: Double = 8
    /// Show the space's gradient behind the window (off = plain system sidebar).
    public var tintWindow = true
    /// The page loading bar, the same in every space; nil = the purple accent.
    /// Optional so settings saved before it existed still decode.
    public var loadingBarColor: ThemeColor?
    /// The frame takes the shown page's colours. nil = on (same for the two below).
    public var pageLight: Bool?
    /// The current tab opens up with a picture and the page's sections.
    public var unfold: Bool?
    /// Favorites show unread counts and what's playing.
    public var liveFavorites: Bool?
    public init() {}

    public var rowHeight: Double {
        switch density { case .compact: 28; case .comfortable: 34; case .spacious: 40 }
    }
}
