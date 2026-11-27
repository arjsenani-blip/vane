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
    }

    public enum Space {
        public static let cardInset: CGFloat = 8
        public static let sidebarPadding: CGFloat = 10
        public static let tabGap: CGFloat = 2
        public static let sectionGap: CGFloat = 16
    }

    public enum Size {
        public static let tabRow: CGFloat = 28
        public static let favicon: CGFloat = 16
        public static let favoriteTile: CGFloat = 44
        public static let urlPill: CGFloat = 32
        public static let sidebarDefault: CGFloat = 248
        public static let sidebarMin: CGFloat = 200
        public static let sidebarMax: CGFloat = 400
        public static let paletteWidth: CGFloat = 620
    }

    /// Soft, airy elevation: surfaces float on the frame with wide, faint
    /// shadows instead of borders. Increase Contrast drops shadows for hairlines.
    public enum Elevation {
        public struct Shadow: Sendable { public let opacity: Float; public let radius: CGFloat; public let y: CGFloat }
        /// The page card: a wide ambient lift.
        public static let card = Shadow(opacity: 0.12, radius: 22, y: -6)
        /// A selected tab: a white sheet resting just above the sidebar.
        public static let raisedRow = Shadow(opacity: 0.09, radius: 5, y: -1.5)
        @MainActor public static func apply(_ s: Shadow, to layer: CALayer?, visible: Bool = true) {
            let on = visible && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            layer?.shadowOpacity = on ? s.opacity : 0
            layer?.shadowRadius = s.radius
            layer?.shadowOffset = CGSize(width: 0, height: s.y)
        }
    }

    /// White-based fills over the space gradient (the tinted sidebar).
    public enum Surface {
        /// A selected tab or tile: near-opaque white on light frames.
        public static func raised(onDark: Bool) -> NSColor { .white.withAlphaComponent(onDark ? 0.16 : 0.88) }
        /// Hover and resting tiles.
        public static func quiet(onDark: Bool) -> NSColor { .white.withAlphaComponent(onDark ? 0.08 : 0.40) }
        /// The address pill.
        public static func pill(onDark: Bool) -> NSColor { .white.withAlphaComponent(onDark ? 0.10 : 0.66) }
        public static func hairline(onDark: Bool) -> NSColor { .white.withAlphaComponent(onDark ? 0.10 : 0.55) }
        /// Light mode: how far the frame leans toward its pastel theme (1 = full colour).
        /// Below 1 keeps the window airy; dark mode is unaffected.
        public static let lightThemeStrength: Double = 0.72
        /// Warm paper the light frame is mixed toward.
        public static let lightBackdrop = ThemeColor(r: 0.975, g: 0.972, b: 0.966)
        /// Film grain over the frame: barely there in light mode.
        public static func grain(dark: Bool) -> Float { dark ? 0.10 : 0.09 }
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

    public static func accent(hue: Double) -> NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(calibratedHue: hue, saturation: dark ? 0.55 : 0.85, brightness: dark ? 0.85 : 0.55, alpha: 1)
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
