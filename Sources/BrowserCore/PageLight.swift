import Foundation

/// The colours a page lends to the window frame, picked from a very small picture of it.
public enum PageLight {
    /// `rgba` is 8-bit, top row first. nil = the page has no colour of its own (a white or grey page).
    public static func theme(rgba: [UInt8], width: Int, height: Int) -> SpaceTheme? {
        guard width > 0, height > 1, rgba.count >= width * height * 4 else { return nil }
        let half = height / 2
        let top = strongest(rgba, width: width, rows: 0..<half), bottom = strongest(rgba, width: width, rows: half..<height)
        let light = (top.light * Double(half) + bottom.light * Double(height - half)) / Double(height)
        // A near-black page darkens the frame, coloured or not.
        let dark = light < 0.06
        guard dark || top.color != nil || bottom.color != nil else { return nil }
        func stop(_ c: ThemeColor?) -> ThemeColor {
            // One brightness for every page, so a dim photo can't flip a light window to dark text rules.
            guard let c else { return ThemeColor(hue: 0.7, saturation: 0.05, brightness: 0.4) }
            return ThemeColor(hue: c.hue, saturation: c.saturation, brightness: dark ? 0.4 : 0.9)
        }
        return SpaceTheme(top: stop(top.color ?? bottom.color), bottom: stop(bottom.color ?? top.color), intensity: 0.9)
    }

    /// The hue covering the most, most vivid, area. Averaging everything instead turns two colours to mud.
    private static func strongest(_ px: [UInt8], width: Int, rows: Range<Int>) -> (color: ThemeColor?, light: Double) {
        let bins = 12
        var sum = [(r: Double, g: Double, b: Double, w: Double)](repeating: (0, 0, 0, 0), count: bins)
        var light = 0.0
        for y in rows {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let c = ThemeColor(r: Double(px[i]) / 255, g: Double(px[i + 1]) / 255, b: Double(px[i + 2]) / 255)
                light += c.luminance
                let vivid = c.saturation * c.brightness
                guard vivid > 0.12 else { continue }   // greys, near-blacks and off-whites say nothing
                let b = min(bins - 1, Int(c.hue * Double(bins)))
                sum[b].r += c.r * vivid; sum[b].g += c.g * vivid; sum[b].b += c.b * vivid; sum[b].w += vivid
            }
        }
        let count = Double(max(1, rows.count * width))
        guard let best = sum.max(by: { $0.w < $1.w }), best.w / count > 0.02 else { return (nil, light / count) }
        return (ThemeColor(r: best.r / best.w, g: best.g / best.w, b: best.b / best.w), light / count)
    }
}
