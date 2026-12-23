import AppKit
import BrowserCore

/// The window frame's colour: the current space's gradient behind the sidebar
/// and around the page card, with a fine grain. Two gradient layers cross-fade
/// so a swipe between spaces blends their colours in step with the fingers.
/// With `glass` the colours are a see-through tint over the blurred desktop.
@MainActor
public final class ThemeBackgroundView: NSView {
    private let base = CAGradientLayer()
    private let incoming = CAGradientLayer()
    private let grain = CALayer()
    private var themes: [SpaceTheme] = []
    private var shown = 0
    public var enabled = true { didSet { refresh() } }
    /// See-through frame. Reduce Transparency and Increase Contrast turn it solid.
    public var glass = false { didSet { refresh() } }
    private let blur = NSVisualEffectView()
    private let tint = NSView()

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        tint.wantsLayer = true
        for v in [blur, tint] {
            v.frame = bounds
            v.autoresizingMask = [.width, .height]
            addSubview(v)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilityChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        for g in [base, incoming] {
            g.startPoint = CGPoint(x: 0.37, y: 1)   // top, leaning right on the way down (layer y is up)
            g.endPoint = CGPoint(x: 0.63, y: 0)
            g.actions = ["colors": NSNull(), "opacity": NSNull(), "bounds": NSNull(), "position": NSNull()]
            tint.layer?.addSublayer(g)
        }
        incoming.opacity = 0
        grain.actions = ["opacity": NSNull(), "bounds": NSNull(), "position": NSNull()]
        grain.backgroundColor = NSColor(patternImage: ThemeBackgroundView.noise).cgColor
        grain.compositingFilter = "overlayBlendMode"
        tint.layer?.addSublayer(grain)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func accessibilityChanged() { refresh() }

    private func applyGlass(for theme: SpaceTheme) { applyGlass(dark: middle(of: theme).luminance < 0.36) }

    /// The material follows the theme, not the system: Midnight stays dark glass in light mode.
    private func applyGlass(dark: Bool) {
        let ws = NSWorkspace.shared
        let on = glass && !ws.accessibilityDisplayShouldReduceTransparency && !ws.accessibilityDisplayShouldIncreaseContrast
        blur.isHidden = !on
        let name: NSAppearance.Name = dark ? .darkAqua : .aqua
        if blur.appearance?.name != name { blur.appearance = NSAppearance(named: name) }   // called per swipe frame
        tint.alphaValue = on ? Tokens.Surface.glassTint : 1
    }

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [base, incoming, grain] { l.frame = bounds }
        CATransaction.commit()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    /// The window's themes, one per space, and which one is showing.
    public func set(themes: [SpaceTheme], current: Int, keepingAnimation: Bool = false) {
        let changed = themes != self.themes
        let count = self.themes.count
        self.themes = themes
        let index = min(max(0, current), max(0, themes.count - 1))
        if keepingAnimation, changed, enabled, index == shown, count == themes.count, base.colors != nil {
            // Under the fingers mid-swipe: the next `blend` picks the new colours up.
            if incoming.opacity > 0, incoming.opacity < 1 { return }
            recolor(incoming.opacity == 1 ? incoming : base, to: themes[index])
            return
        }
        // A refresh while the cross-fade runs (or right after a swipe) must not snap it.
        if keepingAnimation, !changed, index == shown { return }
        if keepingAnimation, !changed, incoming.animation(forKey: "fade") != nil { shown = index; return }
        shown = index
        refresh()
    }

    /// Live blend from one space's theme to another (0…1). Cheap: two colour
    /// arrays and one opacity, no redraw.
    public func blend(from: Int, to: Int, fraction: Double) {
        guard enabled, themes.indices.contains(from), themes.indices.contains(to) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        base.colors = colors(for: themes[from])
        incoming.colors = colors(for: themes[to])
        incoming.opacity = Float(from == to ? 0 : fraction)
        grain.opacity = grainOpacity(themes[fraction > 0.5 ? to : from])
        applyGlass(for: themes[fraction > 0.5 ? to : from])
        CATransaction.commit()
        if fraction >= 1 || from == to { shown = fraction >= 1 ? to : from }
    }

    /// A programmatic switch: fade to the new theme over the strip's spring.
    public func animate(to index: Int) {
        guard enabled, themes.indices.contains(index), index != shown else { shown = index; refresh(); return }
        let from = shown
        shown = index
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        base.colors = colors(for: themes[from])
        incoming.colors = colors(for: themes[index])
        incoming.opacity = 1
        CATransaction.commit()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = Tokens.Motion.duration(0.24)
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        incoming.add(fade, forKey: "fade")
        grain.opacity = grainOpacity(themes[index])
        applyGlass(for: themes[index])
        // When the fade lands, make the new theme the base again.
        DispatchQueue.main.asyncAfter(deadline: .now() + fade.duration + 0.02) { [weak self] in
            guard let self, self.shown == index, self.incoming.animation(forKey: "fade") == nil else { return }
            let mid = self.incoming.animation(forKey: "light") == nil ? nil : self.incoming.presentation()?.colors
            self.refresh()
            if let mid { self.recolor(self.base, to: self.themes[index], from: mid) }
        }
    }

    /// The page's colours melt in: one animation the window server runs by itself.
    private func recolor(_ layer: CAGradientLayer, to theme: SpaceTheme, from: [Any]? = nil) {
        let old = from ?? layer.presentation()?.colors ?? layer.colors
        let new = colors(for: theme)
        layer.colors = new
        grain.opacity = grainOpacity(theme)
        applyGlass(for: theme)
        let melt = CABasicAnimation(keyPath: "colors")
        melt.fromValue = old
        melt.toValue = new
        melt.duration = Tokens.Motion.duration(0.5)
        melt.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(melt, forKey: "light")
    }

    private func refresh() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard enabled, themes.indices.contains(shown) else {
            // Gradient off: the flat cream (or warm charcoal) frame, not the system grey.
            applyGlass(dark: isDark)
            let c = isDark ? Tokens.Surface.darkBackdrop : Tokens.Surface.lightBackdrop
            let plain = NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1).cgColor
            base.colors = [plain, plain, plain]
            incoming.opacity = 0
            grain.opacity = 0
            return
        }
        applyGlass(for: themes[shown])
        base.colors = colors(for: themes[shown])
        incoming.opacity = 0
        grain.opacity = grainOpacity(themes[shown])
    }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    private func colors(for theme: SpaceTheme) -> [CGColor] {
        theme.frameStops(dark: isDark).map { NSColor(srgbRed: $0.r, green: $0.g, blue: $0.b, alpha: 1).cgColor }
    }

    /// The colour text sits on (the gradient's middle), for choosing light or dark text.
    public func middle(of theme: SpaceTheme) -> ThemeColor { theme.frameStops(dark: isDark)[1] }

    private func grainOpacity(_ theme: SpaceTheme) -> Float {
        theme.grain && enabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? Tokens.Surface.grain(dark: isDark) : 0
    }

    /// 128×128 monochrome noise, tiled. Generated once.
    static let noise: NSImage = {
        let size = 128
        var rng = SystemRandomNumberGenerator()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                   samplesPerPixel: 1, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceWhite,
                                   bytesPerRow: size, bitsPerPixel: 8)!
        if let data = rep.bitmapData {
            for i in 0..<(size * size) { data[i] = UInt8.random(in: 64...192, using: &rng) }
        }
        let image = NSImage(size: NSSize(width: size / 2, height: size / 2))
        image.addRepresentation(rep)
        return image
    }()
}
