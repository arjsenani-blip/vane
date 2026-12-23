import AppKit
import BrowserCore
import ImageIO
import UniformTypeIdentifiers

/// What a drag carries that the shelf can keep. Only what's in the drag: nothing is fetched.
public enum ShelfDrop {
    case picture(Data), file(URL, isImage: Bool), link(URL, title: String?), text(String)

    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff, .URL, .string]

    /// Cheap check while the drag moves; reading a picture's bytes waits for the drop.
    @MainActor static func accepts(_ info: NSDraggingInfo) -> Bool {
        let pb = info.draggingPasteboard
        return !(info.draggingSource is ShelfCell) && pb.availableType(from: [.vaneTab]) == nil && pb.availableType(from: types) != nil
    }

    static func read(_ pb: NSPasteboard) -> [ShelfDrop] {
        if let files = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            return files.map { .file($0, isImage: UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) ?? false) }
        }
        // Formatted text from some apps also carries a picture of itself.
        if pb.availableType(from: [.rtf]) == nil, let data = pb.data(forType: .png) ?? pb.data(forType: .tiff) { return [.picture(data)] }
        if let raw = pb.string(forType: .URL), let url = URL(string: raw), ["http", "https"].contains(url.scheme?.lowercased()) {
            return [.link(url, title: pb.string(forType: .init("public.url-name")))]
        }
        return pb.string(forType: .string).map { [.text($0)] } ?? []
    }
}

/// The tray at the bottom of the sidebar. Has no height, no subviews and no work while it's
/// empty. Every change is one layout plus springs handed to the window server.
final class ShelfView: NSView {
    weak var owner: SidebarViewController?
    /// How far the views above just moved, so they can glide along.
    var onHeightChange: ((CGFloat) -> Void)?

    private let tray = NSView()
    private let title = NSTextField(labelWithString: "Shelf")
    private let count = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private let content = FlippedView()
    private let slot = CAShapeLayer()
    private var cells: [UUID: ShelfCell] = [:]
    private var items: [ShelfItem] = []
    private var style = SidebarStyle()
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)
    /// A drag is over the sidebar (or its picture is still being saved).
    private var receiving = false
    private var landing: NSPoint?
    private var leaving = false

    private static let inset: CGFloat = 8, header: CGFloat = 24, gap: CGFloat = 6, row: CGFloat = 30, slotHeight: CGFloat = 40

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        isHidden = true
        height.isActive = true
        setAccessibilityRole(.group)
        setAccessibilityLabel("Shelf")
        tray.wantsLayer = true
        tray.layer?.cornerRadius = Tokens.Radius.contentCard
        tray.layer?.cornerCurve = .continuous
        tray.layer?.borderWidth = 1
        title.font = .systemFont(ofSize: 11, weight: .semibold)
        count.font = .systemFont(ofSize: 11)
        count.alignment = .right
        for l in [title, count] { l.textColor = Tokens.secondaryInk; l.wantsLayer = true }
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.wantsLayer = true
        scroll.documentView = content
        content.wantsLayer = true
        slot.fillColor = nil
        slot.lineWidth = 1.5
        slot.lineDashPattern = [5, 4]
        slot.opacity = 0
        content.layer?.addSublayer(slot)
        for v in [tray, title, count, scroll] as [NSView] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Contents

    func apply(_ new: [ShelfItem], style newStyle: SidebarStyle) {
        if style != newStyle {
            style = newStyle
            cells.values.forEach { $0.restyle(newStyle) }
            needsDisplay = true
        }
        guard new != items else { return }
        let added = new.count > items.count
        change { items = new; if added { receiving = false } }
        landing = nil
        if added { content.scroll(.zero) }
    }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        tray.layer?.backgroundColor = style.pillFill.cgColor
        tray.layer?.borderColor = style.hairline.cgColor
        slot.strokeColor = Tokens.secondaryInk.cgColor
    }

    /// Changes the contents, then glides everything from where it was to where it is.
    private func change(_ body: () -> Void) {
        let wasHeight = height.constant, was = cells.mapValues(\.frame), wasReceiving = receiving
        body()
        let empty = items.isEmpty && !receiving
        if empty { return leave(from: wasHeight) }
        if leaving { leaving = false; layer?.removeAnimation(forKey: "leave") }
        let appearing = isHidden || wasHeight == 0
        isHidden = false
        layer?.opacity = 1

        let ids = Set(items.map(\.id))
        for (id, cell) in cells where !ids.contains(id) { cells[id] = nil; dismiss(cell) }
        for item in items where cells[item.id] == nil {
            let cell = ShelfCell(item: item, style: style, shelf: self)
            cells[item.id] = cell
            content.addSubview(cell)
        }
        count.stringValue = items.isEmpty ? "" : items.count == 1 ? "1 thing" : "\(items.count) things"
        superview?.layoutSubtreeIfNeeded()   // width, before measuring
        height.constant = fittingShelfHeight()
        needsLayout = true
        superview?.layoutSubtreeIfNeeded()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        slot.opacity = receiving ? 1 : 0
        CATransaction.commit()
        if wasReceiving != receiving {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = receiving ? 0 : 1; fade.duration = 0.18
            slot.add(fade, forKey: "fade")
        }

        let grew = height.constant - wasHeight
        if grew != 0 { onHeightChange?(grew) }
        if appearing {
            Motion.fadeIn(self, duration: 0.2)
            enter(self, from: CATransform3DConcat(CATransform3DMakeScale(0.94, 0.94, 1), CATransform3DMakeTranslation(0, -24, 0)))
        } else if grew != 0 {
            glide(tray, "bounds.size.height", -grew)
            for v in [title, count] { glide(v, "position.y", -grew) }
            for v in [scroll, scroll.contentView] as [NSView] { glide(v, "bounds.size.height", -grew) }   // so what leaves isn't cut off at once
        }
        for (id, cell) in cells {
            if let old = was[id] {
                glide(cell, "position.x", old.minX - cell.frame.minX)
                glide(cell, "position.y", old.minY - cell.frame.minY)
                cell.glideSize(from: old.size)
            } else if window != nil {
                Motion.fadeIn(cell, duration: 0.15)
                if let landing {   // from under the pointer into its place
                    let p = content.convert(landing, from: nil)
                    glide(cell, "position.x", p.x - cell.frame.midX)
                    glide(cell, "position.y", p.y - cell.frame.midY)
                }
                enter(cell, from: CATransform3DMakeScale(0.6, 0.6, 1))
            }
        }
    }

    /// Empty: sinks away, then costs nothing again.
    private func leave(from old: CGFloat) {
        guard !leaving, old > 0 else { return }
        leaving = true
        height.constant = 0
        onHeightChange?(-old)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer?.presentation()?.opacity ?? 1
        fade.toValue = 0
        let sink = CABasicAnimation(keyPath: "transform")
        sink.toValue = Motion.aboutCentre(CGSize(width: bounds.width, height: old), CATransform3DConcat(CATransform3DMakeScale(0.94, 0.94, 1), CATransform3DMakeTranslation(0, -24, 0)))
        let group = CAAnimationGroup()
        group.animations = Motion.on ? [fade, sink] : [fade]
        group.duration = 0.22
        group.timingFunction = CAMediaTimingFunction(name: .easeIn)
        layer?.opacity = 0
        layer?.add(group, forKey: "leave")
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(230))
            guard let self, self.leaving else { return }
            self.leaving = false
            self.isHidden = true
            self.cells.values.forEach { $0.removeFromSuperview() }
            self.cells = [:]
        }
    }

    private func dismiss(_ cell: ShelfCell) {
        cell.layer?.zPosition = -1
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            cell.animator().alphaValue = 0
        } completionHandler: { MainActor.assumeIsolated { cell.removeFromSuperview() } }
        guard Motion.on else { return }
        let shrink = CABasicAnimation(keyPath: "transform")
        shrink.toValue = Motion.aboutCentre(cell.bounds.size, CATransform3DMakeScale(0.7, 0.7, 1))
        shrink.duration = 0.2; shrink.fillMode = .forwards; shrink.isRemovedOnCompletion = false
        cell.layer?.add(shrink, forKey: "shrink")
    }

    /// Additive, so a change arriving mid-glide bends the motion instead of restarting it.
    private func glide(_ view: NSView, _ key: String, _ from: CGFloat) {
        guard from != 0 else { return }
        Motion.glide(view.layer, key, from: from)
    }

    private func enter(_ view: NSView, from t: CATransform3D) {
        guard Motion.on else { return }
        view.layer?.add(Motion.spring("transform", from: Motion.aboutCentre(view.bounds.size, t), to: CATransform3DIdentity, response: 0.36, damping: 0.72), forKey: "enter")
    }

    // MARK: Layout

    private var contentWidth: CGFloat { max(0, bounds.width - Self.inset * 2) }

    /// Pictures and quotes in two columns, then links and files as rows. Returns the height used.
    @discardableResult private func place(width: CGFloat, apply: Bool) -> CGFloat {
        var y: CGFloat = receiving ? Self.slotHeight + Self.gap : 0
        if apply {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            slot.path = CGPath(roundedRect: CGRect(x: 1, y: 1, width: max(20, width - 2), height: Self.slotHeight - 2), cornerWidth: Tokens.Radius.tile, cornerHeight: Tokens.Radius.tile, transform: nil)
            CATransaction.commit()
        }
        let tiles = items.filter { $0.kind == .image || $0.kind == .text }, rows = items.filter { $0.kind == .link || $0.kind == .file }
        let column = (width - Self.gap) / 2, tall = min(100, (column * 0.8).rounded())
        for (i, item) in tiles.enumerated() {
            let alone = tiles.count % 2 == 1 && i == tiles.count - 1   // the odd one takes the whole line
            let high = alone && item.kind == .text ? min(68, tall) : tall   // a quote needs less height at full width
            if apply { cells[item.id]?.frame = NSRect(x: i % 2 == 0 ? 0 : column + Self.gap, y: y, width: alone ? width : column, height: high) }
            if i % 2 == 1 || alone { y += high + Self.gap }
        }
        for item in rows {
            if apply { cells[item.id]?.frame = NSRect(x: 0, y: y, width: width, height: Self.row) }
            y += Self.row + 4
        }
        return max(0, y - (rows.isEmpty ? Self.gap : 4))
    }

    /// Never more than two fifths of the sidebar; past that it scrolls.
    private func fittingShelfHeight() -> CGFloat {
        let all = Self.header + place(width: contentWidth, apply: false) + Self.inset
        return min(all, max(130, (superview?.bounds.height ?? 700) * 0.4)).rounded()
    }

    override func layout() {
        super.layout()
        guard !leaving, !isHidden, bounds.height > 0 else { return }
        let fit = fittingShelfHeight()   // the sidebar was resized
        if fit != height.constant { DispatchQueue.main.async { [weak self] in guard let self, !self.leaving, !self.isHidden else { return }; self.height.constant = self.fittingShelfHeight() } }
        tray.frame = bounds
        let top = bounds.height - Self.header + 3
        title.frame = NSRect(x: Self.inset + 2, y: top, width: 80, height: 15)
        count.frame = NSRect(x: bounds.width - Self.inset - 92, y: top, width: 90, height: 15)
        scroll.frame = NSRect(x: Self.inset, y: Self.inset, width: contentWidth, height: max(0, bounds.height - Self.header - Self.inset))
        content.frame.size = NSSize(width: contentWidth, height: max(scroll.frame.height, place(width: contentWidth, apply: true)))
    }

    // MARK: Drops (the whole sidebar is the target)

    func dragEntered(_ info: NSDraggingInfo) -> NSDragOperation {
        guard ShelfDrop.accepts(info) else { return [] }
        if !receiving { change { receiving = true } }
        return .copy
    }

    func dragLeft() { if receiving { change { receiving = false } } }

    func drop(_ info: NSDraggingInfo) -> Bool {
        let drops = ShelfDrop.read(info.draggingPasteboard)
        guard !drops.isEmpty else { dragLeft(); return false }
        landing = info.draggingLocation
        owner?.delegate?.sidebarShelfDrop(drops, fromPage: info.draggingSource != nil)
        // The slot waits for a picture that's still being saved, but not forever.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            self?.dragLeft()
        }
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? { owner?.delegate?.sidebarShelfMenu(for: nil) }
}

private final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// One thing on the shelf: a picture or quote card, or a link or file row.
final class ShelfCell: NSView, NSDraggingSource {
    let item: ShelfItem
    private weak var shelf: ShelfView?
    private var style: SidebarStyle
    private let art = CALayer()
    private let label = NSTextField(labelWithString: "")
    private let source = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let remove = NSButton()
    private var hovering = false { didSet { remove.isHidden = !hovering; needsDisplay = true } }
    private var isTile: Bool { item.kind == .image || item.kind == .text }

    init(item: ShelfItem, style: SidebarStyle, shelf: ShelfView) {
        self.item = item; self.style = style; self.shelf = shelf
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = isTile ? Tokens.Radius.tile : Tokens.Radius.control + 2
        layer?.cornerCurve = .continuous
        toolTip = item.kind == .text ? String(item.text.prefix(400)) : item.url?.absoluteString ?? item.file?.lastPathComponent
        switch item.kind {
        case .image:
            art.contentsGravity = .resizeAspectFill
            art.masksToBounds = true
            art.anchorPoint = .zero   // grows from the same corner as the cell
            art.cornerRadius = Tokens.Radius.tile
            art.cornerCurve = .continuous
            art.actions = ["bounds": NSNull(), "position": NSNull()]
            layer?.addSublayer(art)
            if let file = item.file { loadPicture(file) }
        case .text:
            let serif = NSFont.systemFont(ofSize: 12.5).fontDescriptor.withDesign(.serif)
            label.font = serif.flatMap { NSFont(descriptor: $0, size: 12.5) } ?? .systemFont(ofSize: 12.5)
            label.stringValue = "“\(item.text.prefix(300).replacingOccurrences(of: "\n", with: " "))”"
            label.lineBreakMode = .byWordWrapping
            label.cell?.wraps = true
            label.cell?.truncatesLastVisibleLine = true
            source.stringValue = item.url?.host()?.replacingOccurrences(of: "www.", with: "") ?? ""
            source.font = .systemFont(ofSize: 10)
            source.lineBreakMode = .byTruncatingMiddle
        case .link, .file:
            label.stringValue = item.text
            label.font = .systemFont(ofSize: 12)
            label.lineBreakMode = item.kind == .file ? .byTruncatingMiddle : .byTruncatingTail
            icon.imageScaling = .scaleProportionallyUpOrDown
            if item.kind == .file, let f = item.file {
                icon.image = NSWorkspace.shared.icon(forFile: f.path)
            } else {
                icon.image = Favicons.shared.cached(for: item.url) ?? Favicons.placeholder()
            }
            addSubview(icon)
        }
        if item.kind != .image { addSubview(label) }
        if item.kind == .text { addSubview(source) }
        remove.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Remove from Shelf")
        remove.symbolConfiguration = .init(pointSize: 13, weight: .medium).applying(.init(paletteColors: [.white, NSColor(white: 0.15, alpha: 0.75)]))
        remove.isBordered = false
        remove.isHidden = true
        remove.target = self
        remove.action = #selector(removeClicked)
        addSubview(remove)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        let kind = switch item.kind { case .image: "Picture"; case .text: "Quote"; case .link: "Link"; case .file: "File" }
        setAccessibilityLabel([kind, item.kind == .image ? item.url?.host() : String(item.text.prefix(120))].compactMap { $0 }.joined(separator: ", "))
        setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "Remove from Shelf") { [weak self] in self?.removeClicked(); return true }])
        restyle(style)
    }

    required init?(coder: NSCoder) { fatalError() }

    func restyle(_ s: SidebarStyle) {
        style = s
        label.textColor = .labelColor
        source.textColor = Tokens.secondaryInk
        needsDisplay = true
    }

    /// A small copy, decoded off the main thread; the full picture stays on disk.
    private func loadPicture(_ file: URL) {
        Task { [weak self] in
            let small = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let src = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(src, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 480,
                ] as CFDictionary)
            }.value
            self?.art.contents = small
        }
    }

    func glideSize(from old: CGSize) {
        for l in [layer, art] {
            Motion.glide(l, "bounds.size.width", from: old.width - frame.width)
            Motion.glide(l, "bounds.size.height", from: old.height - frame.height)
        }
        if item.kind == .text { Motion.glide(label.layer, "position.y", from: old.height - frame.height) }   // stays at the top
    }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = (hovering && !isTile ? style.selectionFill : style.tileFill).cgColor
        if isTile { layer?.backgroundColor = style.selectionFill.cgColor }
        Tokens.Elevation.apply(Tokens.Elevation.row, to: layer, visible: isTile)
    }

    override func layout() {
        super.layout()
        let b = bounds
        art.frame = b
        switch item.kind {
        case .image: break
        case .text:
            let foot: CGFloat = source.stringValue.isEmpty ? 8 : 22
            label.frame = NSRect(x: 8, y: foot, width: max(0, b.width - 16), height: max(0, b.height - foot - 8))
            source.frame = NSRect(x: 8, y: 6, width: max(0, b.width - 16), height: 13)
        case .link, .file:
            icon.frame = NSRect(x: 8, y: (b.height - 16) / 2, width: 16, height: 16)
            label.frame = NSRect(x: 31, y: (b.height - 16) / 2, width: max(0, b.width - 31 - 26), height: 16)
        }
        remove.frame = NSRect(x: b.width - 23, y: isTile ? b.height - 22 : (b.height - 18) / 2, width: 18, height: 18)
    }

    @objc private func removeClicked() { shelf?.owner?.delegate?.sidebarShelfRemove(item.id) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func menu(for event: NSEvent) -> NSMenu? { shelf?.owner?.delegate?.sidebarShelfMenu(for: item) }
    override func accessibilityPerformPress() -> Bool { shelf?.owner?.delegate?.sidebarShelfOpen(item); return true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === remove ? hit : self
    }

    // MARK: Click or drag out

    private var pressed: NSPoint?
    override func mouseDown(with event: NSEvent) { pressed = event.locationInWindow; Motion.pop(self, from: 0.96) }
    override func mouseUp(with event: NSEvent) {
        if pressed != nil { shelf?.owner?.delegate?.sidebarShelfOpen(item) }
        pressed = nil
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = pressed, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4 else { return }
        pressed = nil
        hovering = false
        let writer: NSPasteboardWriting? = switch item.kind {
        case .image, .file: item.file as NSURL?
        case .link: item.url as NSURL?
        case .text: item.text as NSString
        }
        guard let writer else { return }
        let drag = NSDraggingItem(pasteboardWriter: writer)
        let rep = bitmapImageRepForCachingDisplay(in: bounds)
        if let rep { cacheDisplay(in: bounds, to: rep) }
        let picture = item.kind == .image ? (art.contents.map { NSImage(cgImage: $0 as! CGImage, size: .zero) }) : rep.flatMap { r in r.cgImage.map { NSImage(cgImage: $0, size: bounds.size) } }
        var frame = bounds
        if item.kind == .image, let s = picture?.size, s.width > 0 {   // whole picture, not the crop
            let k = min(140 / s.width, 140 / s.height)
            let p = convert(start, from: nil)
            frame = NSRect(x: p.x - s.width * k / 2, y: p.y - s.height * k / 2, width: s.width * k, height: s.height * k)
        }
        drag.setDraggingFrame(frame, contents: picture)
        beginDraggingSession(with: [drag], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) { animator().alphaValue = 0.35 }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        alphaValue = 1
        Motion.fadeIn(self, from: 0.35)
        Motion.pop(self, from: 0.92)
    }
}
