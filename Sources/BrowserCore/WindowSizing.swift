import CoreGraphics

/// Keeps the window looking the same on any Mac: sized as a share of the screen,
/// and scaled (not just clipped) when it lands on a screen of another size.
public enum WindowSizing {
    /// Share of the screen's visible area a new window takes.
    public static let defaultShare: CGFloat = 0.86
    /// Share of the window's width the sidebar starts at.
    public static let sidebarShare: CGFloat = 0.19

    public static func defaultFrame(in screen: CGRect) -> CGRect {
        let size = CGSize(width: (screen.width * defaultShare).rounded(), height: (screen.height * defaultShare).rounded())
        return CGRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// `frame` moved from `old` to `new` screen: same relative size and position.
    public static func scale(_ frame: CGRect, from old: CGRect, to new: CGRect) -> CGRect {
        guard old.width > 0, old.height > 0 else { return fit(frame, in: new) }
        let sx = new.width / old.width, sy = new.height / old.height
        let r = CGRect(x: new.minX + (frame.minX - old.minX) * sx, y: new.minY + (frame.minY - old.minY) * sy,
                       width: frame.width * sx, height: frame.height * sy).integral
        return fit(r, in: new)
    }

    /// A restored frame that is bigger than this screen or off it, pulled back inside.
    public static func fit(_ frame: CGRect, in screen: CGRect) -> CGRect {
        var r = frame
        r.size.width = min(r.width, screen.width)
        r.size.height = min(r.height, screen.height)
        r.origin.x = min(max(r.minX, screen.minX), screen.maxX - r.width)
        r.origin.y = min(max(r.minY, screen.minY), screen.maxY - r.height)
        return r
    }

    public static func sidebarWidth(forWindowWidth w: CGFloat, min lo: CGFloat, max hi: CGFloat) -> CGFloat {
        Swift.min(hi, Swift.max(lo, (w * sidebarShare).rounded()))
    }
}
