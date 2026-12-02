import AppKit
import BrowserCore

/// Design tokens from docs/research/05-design-language.md. Window radii come
/// from the system; everything here is the chrome inside it.
public enum Tokens {
    public enum Radius {
        public static let contentCard: CGFloat = 12
        public static let tabRow: CGFloat = 8
        public static let control: CGFloat = 6
        public static let tile: CGFloat = 10
        public static let palette: CGFloat = 18
        /// Top corners of the window in full screen, where macOS draws none (matches a window's own corners).
        public static let fullScreenTop: CGFloat = 16
    }

    public enum Space {
        public static let cardInset: CGFloat = 14
        public static let sidebarPadding: CGFloat = 10
        public static let tabGap: CGFloat = 2
        public static let sectionGap: CGFloat = 16
    }

    public enum Size {
        public static let tabRow: CGFloat = 28
        public static let favicon: CGFloat = 16
        public static let favoriteTile: CGFloat = 36
        public static let urlPill: CGFloat = 32
        public static let sidebarDefault: CGFloat = 232
        public static let sidebarMin: CGFloat = 200
        /// The column of space icons down the sidebar's left edge.
        public static let spaceRail: CGFloat = 44
        /// The slim strip above the page that holds the centred address pill.
        public static let addressStrip: CGFloat = 36
        public static let addressPill: CGFloat = 26
        public static let addressPillMaxWidth: CGFloat = 560
        public static let sidebarMax: CGFloat = 400
        public static let paletteWidth: CGFloat = 620
    }

    /// Flat elevation: the page card sits on the frame with a hairline and the
    /// faintest lift. Increase Contrast drops the shadow.
    public enum Elevation {
        public struct Shadow: Sendable { public let opacity: Float; public let radius: CGFloat; public let y: CGFloat }
        public static let card = Shadow(opacity: 0.07, radius: 6, y: -1)
        /// A selected row or chip on the light frame.
        public static let row = Shadow(opacity: 0.09, radius: 1.5, y: -0.5)
        @MainActor public static func apply(_ s: Shadow, to layer: CALayer?, visible: Bool = true) {
            let on = visible && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            layer?.shadowOpacity = on ? s.opacity : 0
            layer?.shadowRadius = s.radius
            layer?.shadowOffset = CGSize(width: 0, height: s.y)
        }
    }

    /// White-based fills over the space gradient (the tinted sidebar).
    public enum Surface {
        /// A selected tab, tile or space: a white card lifted off the cream frame
        /// (with `Elevation.row`), a neutral lift on dark. No hue: tinted fills
        /// went minty on cream and muddy on charcoal; colour lives in icons.
        public static func raised(onDark: Bool) -> NSColor {
            let hc = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            return onDark ? .white.withAlphaComponent(hc ? 0.18 : 0.10) : .white
        }
        /// Hover and resting tiles: a faint neutral wash.
        public static func quiet(onDark: Bool) -> NSColor { onDark ? .white.withAlphaComponent(0.07) : .black.withAlphaComponent(0.045) }
        /// Favorite tiles: a soft white card on the light frame, a faint lift on dark.
        public static func tile(onDark: Bool) -> NSColor { onDark ? .white.withAlphaComponent(0.06) : .white.withAlphaComponent(0.62) }
        /// The address pill.
        public static func pill(onDark: Bool) -> NSColor { onDark ? .white.withAlphaComponent(0.08) : .white.withAlphaComponent(0.78) }
        public static func hairline(onDark: Bool) -> NSColor { onDark ? .white.withAlphaComponent(0.10) : .black.withAlphaComponent(0.08) }
        /// Light mode: how far the frame leans toward a pastel theme (1 = full colour).
        /// Low keeps the flat cream frame; only a hint of the space's colour shows.
        public static let lightThemeStrength: Double = 0.05
        /// Neutral near-black (Material's #121212 family) for every space in dark mode; the space
        /// theme isn't mixed in, since even a hint of the teal default read as a green cast.
        public static let darkBackdrop = ThemeColor(r: 0.071, g: 0.071, b: 0.071)
        /// Soft warm off-white the light frame is mixed toward (kept only slightly warm; more read as yellow).
        public static let lightBackdrop = ThemeColor(r: 0.978, g: 0.971, b: 0.960)
        /// Film grain over the frame: off; the frame is flat paper.
        public static func grain(dark: Bool) -> Float { 0 }
    }

    public enum Motion {
        public static let select: TimeInterval = 0.25
        public static let sidebarToggle: TimeInterval = 0.35
        public static let reduced: TimeInterval = 0.15
        /// Space paging spring response: quick and snappy, still critically damped.
        public static let pageResponse: Double = 0.24
        public static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        /// Set by the app while on battery or in Low Power Mode. Purely decorative
        /// looping animations (the loading shimmer) skip themselves.
        @MainActor public static var saveEnergy = false
        public static func duration(_ d: TimeInterval) -> TimeInterval { reduceMotion ? reduced : d }
    }

    /// The space accent, from its hue. Dark mode lifts luminance.
    /// A theme colour pushed to full neon: same hue, saturation and brightness
    /// maxed. Near-grey colours (no real hue) become a cool electric white.
    public static func neon(from c: ThemeColor) -> NSColor {
        if c.saturation < 0.12 { return NSColor(srgbRed: 0.86, green: 0.93, blue: 1, alpha: 1) }
        // Crimson and raspberry bottoms read as pink once saturated; pull them to a true neon red.
        let hue = (c.hue > 0.9 || c.hue < 0.03) ? 0.992 : c.hue
        return NSColor(calibratedHue: hue, saturation: 0.95, brightness: 1, alpha: 1)
    }

    /// The page loading bar: the user's colour as picked, else the purple accent at full neon.
    public static func loadingBar(_ chosen: ThemeColor?) -> NSColor {
        guard let c = chosen else { return neon(from: ThemeColor(hue: accentHue, saturation: 1, brightness: 1)) }
        return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
    }

    /// One accent for every space (purple), whatever its background theme.
    public static let accentHue: Double = 0.76

    /// Download ring, check and popover bars: the accent purple, toned down from full neon.
    public static let downloadIndicator = NSColor(calibratedHue: accentHue, saturation: 0.55, brightness: 0.82, alpha: 1)

    public static func accent(hue: Double) -> NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(calibratedHue: hue, saturation: dark ? 0.42 : 0.85, brightness: dark ? 0.90 : 0.55, alpha: 1)
        }
    }

    /// Selected-tab fill: the accent at 14% (22% with Increase Contrast).
    public static func selectionFill(hue: Double) -> NSColor {
        let alpha = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.22 : 0.14
        return accent(hue: hue).withAlphaComponent(alpha)
    }

    public static let secondaryInk = NSColor.secondaryLabelColor
    public static let tertiaryInk = NSColor.tertiaryLabelColor
}
