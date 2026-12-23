import AppKit

/// The small touches. Every one is a single short Core Animation run handed to the
/// window server: no timers, no per-frame work in the app, nothing left running after.
/// Reduce Motion turns them off (fades stay).
@MainActor
enum Motion {
    static var on: Bool { !Tokens.Motion.reduceMotion }

    static func spring(_ keyPath: String, from: Any?, to: Any?, response: Double = 0.3, damping: Double = 0.7) -> CASpringAnimation {
        let s = CASpringAnimation(keyPath: keyPath)
        s.mass = 1
        s.stiffness = pow(2 * .pi / response, 2)
        s.damping = 4 * .pi * damping / response
        s.fromValue = from
        s.toValue = to
        s.duration = min(s.settlingDuration, 1)
        return s
    }

    /// Slides from an offset to rest. Additive: glides that overlap blend instead of restarting.
    static func glide(_ layer: CALayer?, _ keyPath: String, from offset: CGFloat) {
        guard on, let layer, offset != 0 else { return }
        let s = spring(keyPath, from: offset, to: 0, response: 0.38, damping: 0.8)
        s.isAdditive = true
        layer.add(s, forKey: nil)
    }

    /// AppKit keeps a view layer's anchor at its corner, so scale and turn about the middle by hand.
    static func aboutCentre(_ size: CGSize, _ t: CATransform3D) -> CATransform3D {
        let back = CATransform3DTranslate(CATransform3DIdentity, -size.width / 2, -size.height / 2, 0)
        return CATransform3DConcat(CATransform3DConcat(back, t), CATransform3DMakeTranslation(size.width / 2, size.height / 2, 0))
    }

    static func fadeIn(_ view: NSView, from: Double = 0, duration: Double = 0.18) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.duration = duration
        view.layer?.add(a, forKey: "fadeIn")
    }

    /// New text or picture melts over the old one. Call just before changing the content.
    static func crossfade(_ view: NSView, duration: Double = 0.2) {
        guard view.window != nil else { return }
        let t = CATransition()
        t.type = .fade
        t.duration = duration
        view.layer?.add(t, forKey: "swap")
    }

    /// Starts slightly small (or big) and springs to its real size.
    static func pop(_ view: NSView, from scale: CGFloat = 0.94, damping: Double = 0.6, delay: Double = 0) {
        guard on, let layer = view.layer else { return }
        let a = spring("transform", from: aboutCentre(view.bounds.size, CATransform3DMakeScale(scale, scale, 1)), to: CATransform3DIdentity, response: 0.32, damping: damping)
        if delay > 0 { a.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay; a.fillMode = .backwards }
        layer.add(a, forKey: "pop")
    }

    /// One turn about the middle.
    static func spin(_ view: NSView, by angle: CGFloat, duration: Double = 0.5) {
        guard on, let layer = view.layer else { return }
        let k = CAKeyframeAnimation(keyPath: "transform")
        k.values = (0...12).map { i -> NSValue in
            let t = 1 - pow(1 - Double(i) / 12, 3)
            return NSValue(caTransform3D: aboutCentre(view.bounds.size, CATransform3DMakeRotation(angle * t, 0, 0, 1)))
        }
        k.duration = duration
        layer.add(k, forKey: "spin")
    }

    // MARK: Ripple

    static let rippleRings = 2
    static let rippleLength = 0.75

    /// How far a ring has spread and how strong it still is, `t` seconds in.
    nonisolated static func ring(_ index: Int, at t: Double, reach: CGFloat) -> (radius: CGFloat, strength: CGFloat) {
        let p = (t - Double(index) * 0.13) / 0.62
        guard p > 0, p < 1 else { return (0, 0) }
        let eased = 1 - pow(1 - p, 2.2)
        return (reach * eased, pow(1 - p, 0.8) * (index == 0 ? 1 : 0.6))
    }

    /// Rings spreading from `point` through `layer`, cut to its rounded shape, like a drop on water.
    static func ripple(in layer: CALayer, at point: CGPoint, cornerRadius: CGFloat, ink: NSColor) {
        guard on, layer.bounds.width > 0 else { return }
        let clip = CALayer()
        clip.frame = layer.bounds
        clip.cornerRadius = cornerRadius
        clip.masksToBounds = true
        layer.addSublayer(clip)
        let reach = hypot(max(point.x, layer.bounds.width - point.x), layer.bounds.height)
        CATransaction.begin()
        CATransaction.setCompletionBlock { clip.removeFromSuperlayer() }
        for i in 0..<rippleRings {
            let r = CAGradientLayer()
            r.type = .radial
            r.startPoint = CGPoint(x: 0.5, y: 0.5)
            r.endPoint = CGPoint(x: 1, y: 1)
            r.colors = rippleStops.map { ink.withAlphaComponent($0.alpha).cgColor }
            r.locations = rippleStops.map { NSNumber(value: $0.at) }
            r.bounds = CGRect(x: 0, y: 0, width: reach * 2, height: reach * 2)
            r.position = point
            r.opacity = 0
            clip.addSublayer(r)
            let steps = (0...16).map { ring(i, at: rippleLength * Double($0) / 16, reach: 1) }
            let size = CAKeyframeAnimation(keyPath: "transform.scale")
            size.values = steps.map { max(0.02, $0.radius) }
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = steps.map { $0.strength }
            let g = CAAnimationGroup()
            g.animations = [size, fade]
            g.duration = rippleLength
            r.add(g, forKey: "ripple")
        }
        CATransaction.commit()
    }

    /// A soft ring: clear inside, brightest near the edge, gone at the edge.
    nonisolated static let rippleStops: [(at: Double, alpha: CGFloat)] = [(0, 0.05), (0.55, 0.12), (0.86, 0.60), (1, 0)]

    /// The same ripple as still pictures, for the tab under the pointer: a drag image is a
    /// picture to the system, not a view, so its rings have to be drawn into it.
    static func rippleFrames(over base: CGImage, size: CGSize, from point: CGPoint, cornerRadius: CGFloat, ink: NSColor, card: NSColor) -> [CGImage] {
        let scale = CGFloat(base.width) / size.width
        let reach = hypot(max(point.x, size.width - point.x), size.height)
        let count = on ? 24 : 1
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
        return (0..<count).compactMap { f in
            guard let c = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            c.scaleBy(x: scale, y: scale)
            let rect = CGRect(origin: .zero, size: size)
            c.addPath(CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
            c.clip()
            c.setFillColor(card.cgColor)
            c.fill(rect)
            c.draw(base, in: rect)
            let t = rippleLength * Double(f + 1) / Double(count)
            for i in 0..<rippleRings where count > 1 {
                let r = ring(i, at: t, reach: reach)
                guard r.strength > 0,
                      let g = CGGradient(colorsSpace: space, colors: rippleStops.map { ink.withAlphaComponent($0.alpha * r.strength).cgColor } as CFArray,
                                         locations: rippleStops.map { CGFloat($0.at) }) else { continue }
                c.drawRadialGradient(g, startCenter: point, startRadius: 0, endCenter: point, endRadius: max(1, r.radius), options: [])
            }
            return c.makeImage()
        }
    }
}

/// An icon button that gives a little under the finger and springs back.
final class PressButton: NSButton {
    /// Its own bit of character while held: back leans left, + turns.
    var lean: CGFloat = 0
    var turn: CGFloat = 0
    override func mouseDown(with event: NSEvent) {
        guard isEnabled, Motion.on, let layer else { return super.mouseDown(with: event) }
        let small = Motion.aboutCentre(bounds.size, CATransform3DTranslate(CATransform3DRotate(CATransform3DMakeScale(0.84, 0.84, 1), turn, 0, 0, 1), lean, 0, 0))
        layer.add(Motion.spring("transform", from: CATransform3DIdentity, to: small, response: 0.12, damping: 1), forKey: "press")
        layer.transform = small
        super.mouseDown(with: event)   // returns on release
        layer.transform = CATransform3DIdentity
        guard layer.animation(forKey: "spin") == nil else { return }
        layer.add(Motion.spring("transform", from: small, to: CATransform3DIdentity, damping: 0.45), forKey: "press")
    }
}
