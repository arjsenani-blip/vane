import AppKit

/// One dot per space. The current one is a pill that stretches to the next dot
/// and lets go of the old one, in step with the swipe.
@MainActor
final class SpaceDots: NSView {
    var onSelect: ((Int) -> Void)?
    private nonisolated static let dot: CGFloat = 6
    private nonisolated static let step: CGFloat = 12
    private var dots: [Dot] = []
    private let pill = CALayer()
    /// Where the pill is: between two spaces, 0…1.
    private var at: (from: Int, to: Int, fraction: Double) = (0, 0, 0)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        pill.cornerRadius = Self.dot / 2
        pill.zPosition = 1
        pill.actions = ["bounds": NSNull(), "position": NSNull(), "backgroundColor": NSNull()]
        layer?.addSublayer(pill)
        setContentHuggingPriority(.required, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: Self.step * CGFloat(dots.count), height: 24) }

    /// The pill's left edge and width (x = 0 is the first dot's left edge): the front edge
    /// travels in the first half, the back edge catches up in the second.
    nonisolated static func pill(from: Int, to: Int, fraction: Double) -> (x: CGFloat, width: CGFloat) {
        let f = min(1, max(0, fraction)), d = CGFloat(to - from) * step, start = CGFloat(from) * step
        let front = start + d * min(1, f * 2), back = start + d * max(0, f * 2 - 1)
        return (min(front, back), abs(front - back) + dot)
    }

    func set(names: [String], current: Int, style: SidebarStyle) {
        if dots.count != names.count {
            dots.forEach { $0.removeFromSuperview() }
            dots = names.indices.map { i in
                let d = Dot(frame: NSRect(x: CGFloat(i) * Self.step, y: 0, width: Self.step, height: 24))
                d.onClick = { [weak self] in self?.onSelect?(i) }
                addSubview(d)
                return d
            }
            invalidateIntrinsicContentSize()
        }
        if at.from >= names.count || at.to >= names.count || pill.bounds.isEmpty { place(from: current, to: current, fraction: 0) }
        for (i, d) in dots.enumerated() {
            d.mark.backgroundColor = style.ink.withAlphaComponent(style.onDark ? 0.34 : 0.26).cgColor
            d.toolTip = names[i]
            d.setAccessibilityLabel(i == current ? "Space: \(names[i]), current" : "Switch to space \(names[i])")
        }
        pill.backgroundColor = style.ink.cgColor
        pill.isHidden = names.isEmpty
    }

    /// Follows the fingers.
    func track(from: Int, to: Int, fraction: Double) {
        pill.removeAnimation(forKey: "x")
        pill.removeAnimation(forKey: "w")
        place(from: from, to: to, fraction: fraction)
    }

    /// Finishes the move (or goes back when `to` is where the drag started).
    func settle(from: Int, to: Int) {
        if from == to, at.from != from { return place(from: from, to: from, fraction: 0) }
        // Released early: run the same stretch backwards. Otherwise carry on to the new dot.
        let back = from == to
        let a = back ? at.from : from, b = back ? at.to : to
        let start = at.from == a && at.to == b ? at.fraction : 0, end = back ? 0.0 : 1.0
        place(from: a, to: b, fraction: end)
        guard !Tokens.Motion.reduceMotion, start != end, a != b else { return }
        var xs: [CGFloat] = [], ws: [CGFloat] = []
        for i in 0...16 {
            let t = Double(i) / 16, eased = 1 - pow(1 - t, 3)
            let p = Self.pill(from: a, to: b, fraction: start + (end - start) * eased)
            xs.append(Self.inset + p.x + p.width / 2)
            ws.append(p.width)
        }
        for (key, path, values) in [("x", "position.x", xs), ("w", "bounds.size.width", ws)] {
            let k = CAKeyframeAnimation(keyPath: path)
            k.values = values
            k.duration = 0.32
            pill.add(k, forKey: key)
        }
    }

    private nonisolated static let inset = (step - dot) / 2

    private func place(from: Int, to: Int, fraction: Double) {
        at = (from, to, fraction)
        let p = Self.pill(from: from, to: to, fraction: fraction)
        pill.bounds = CGRect(x: 0, y: 0, width: p.width, height: Self.dot)
        pill.position = CGPoint(x: Self.inset + p.x + p.width / 2, y: 12)
    }

    private final class Dot: NSView {
        var onClick: (() -> Void)?
        let mark = CALayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            mark.frame = CGRect(x: (frame.width - SpaceDots.dot) / 2, y: (frame.height - SpaceDots.dot) / 2, width: SpaceDots.dot, height: SpaceDots.dot)
            mark.cornerRadius = SpaceDots.dot / 2
            layer?.addSublayer(mark)
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func mouseDown(with event: NSEvent) { onClick?() }
        override func accessibilityPerformPress() -> Bool { onClick?(); return true }
    }
}
