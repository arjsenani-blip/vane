import AppKit
import BrowserCore

/// The horizontal layout: navigation, a compact address pill and a strip of
/// tab chips above the page. Driven by the same SidebarState as the sidebar.
@MainActor
public final class TopTabBar: NSView {
    public weak var delegate: SidebarDelegate?
    public let downloadsButton = DownloadsButton()
    private let back = SidebarViewController.iconButton("chevron.left", "Back")
    private let forward = SidebarViewController.iconButton("chevron.right", "Forward")
    private let reload = SidebarViewController.iconButton("arrow.clockwise", "Reload")
    private let pill = URLPill()
    private let strip = NSStackView()
    private let scroll = NSView()
    private var stripLead: NSLayoutConstraint!
    private var stripFit: NSLayoutConstraint!
    private var offset: CGFloat = 0
    private let newTab = SidebarViewController.iconButton("plus", "New Tab (⌘T)")
    private var state = SidebarState()

    public override init(frame: NSRect) {
        super.init(frame: frame)
        back.target = self; back.action = #selector(goBack)
        forward.target = self; forward.action = #selector(goForward)
        newTab.turn = .pi / 2; back.lean = -3; forward.lean = 3
        reload.target = self; reload.action = #selector(doReload)
        newTab.target = self; newTab.action = #selector(addTab)
        pill.onClick = { [weak self] in self?.delegate?.sidebarOpenPalette() }
        // A clipped row (no scroll view): chips shrink to fit, like Safari's tab bar.
        strip.orientation = .horizontal
        strip.spacing = 4
        strip.alignment = .centerY
        strip.distribution = .fill
        strip.translatesAutoresizingMaskIntoConstraints = false
        stripLead = strip.leadingAnchor.constraint(equalTo: scroll.leadingAnchor)
        // Below window-size priority: 70 tabs clip and pan instead of widening the window to 11,000 pt.
        stripFit = strip.trailingAnchor.constraint(lessThanOrEqualTo: scroll.trailingAnchor)
        stripFit.priority = NSLayoutConstraint.Priority(490)
        scroll.wantsLayer = true
        scroll.layer?.masksToBounds = true
        scroll.addSubview(strip)
        let nav = NSStackView(views: [downloadsButton, back, forward, reload])
        nav.spacing = 4
        nav.detachesHiddenViews = true
        downloadsButton.isHidden = true
        downloadsButton.onClick = { [weak self] in
            guard let self else { return }
            self.delegate?.sidebarOpenDownloads(from: self.downloadsButton)
        }
        for v in [nav, pill, scroll, newTab] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            // Room for the traffic lights.
            nav.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 78),
            nav.centerYAnchor.constraint(equalTo: centerYAnchor),
            pill.leadingAnchor.constraint(equalTo: nav.trailingAnchor, constant: 10),
            pill.centerYAnchor.constraint(equalTo: centerYAnchor),
            pill.widthAnchor.constraint(equalToConstant: 240),
            pill.heightAnchor.constraint(equalToConstant: 28),
            scroll.leadingAnchor.constraint(equalTo: pill.trailingAnchor, constant: 10),
            scroll.trailingAnchor.constraint(equalTo: newTab.leadingAnchor, constant: -6),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            newTab.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            newTab.centerYAnchor.constraint(equalTo: centerYAnchor),
            stripLead,
            stripFit,
            strip.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        setAccessibilityRole(.toolbar)
    }

    required init?(coder: NSCoder) { fatalError() }

    public func apply(_ new: SidebarState) {
        let old = state
        state = new
        back.isEnabled = new.canGoBack
        downloadsButton.update(progress: new.downloadsProgress, neon: Tokens.downloadIndicator)
        if downloadsButton.isHidden == new.downloadsShown { downloadsButton.isHidden = !new.downloadsShown }
        forward.isEnabled = new.canGoForward
        reload.image = NSImage(systemSymbolName: new.isLoading ? "xmark" : "arrow.clockwise", accessibilityDescription: new.isLoading ? "Stop" : "Reload")
        reload.toolTip = new.isLoading ? "Stop" : "Reload (⌘R)"
        pill.update(host: new.host, secure: new.isSecure, blocker: new.blockerOn, loading: new.isLoading, style: new.style)
        guard old.favorites != new.favorites || old.pinned != new.pinned || old.today != new.today
                || old.selected != new.selected || old.accentHue != new.accentHue || strip.arrangedSubviews.isEmpty else { return }
        strip.arrangedSubviews.forEach { $0.removeFromSuperview() }
        // Favorites and pinned as icon-only chips, then today's tabs, oldest first like a classic tab bar
        // (a trail already runs oldest to newest).
        for row in new.favorites + new.pinned {
            strip.addArrangedSubview(chip(row, compact: true))
        }
        for row in (new.current?.trails ?? []).reversed().joined() {
            strip.addArrangedSubview(chip(row, compact: false))
        }
        // When the row overflows, pan so the selected tab is on screen.
        layoutSubtreeIfNeeded()
        if let sel = strip.arrangedSubviews.first(where: { ($0 as? TabChip)?.id == new.selected }) {
            let width = scroll.bounds.width
            if sel.frame.maxX - offset > width { offset = sel.frame.maxX - width + 4 }
            if sel.frame.minX - offset < 0 { offset = sel.frame.minX }
            clampOffset()
        }
    }

    override public func layout() {
        super.layout()
        clampOffset()
    }

    private func clampOffset() {
        offset = min(max(offset, 0), max(strip.frame.width - scroll.bounds.width, 0))
        if stripLead.constant != -offset { stripLead.constant = -offset }
    }

    override public func scrollWheel(with event: NSEvent) {
        guard strip.frame.width > scroll.bounds.width else { return super.scrollWheel(with: event) }
        offset -= abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        clampOffset()
    }

    private func chip(_ row: SidebarState.Row, compact: Bool) -> TabChip {
        let c = TabChip(row: row, selected: row.id == state.selected, compact: compact, style: state.style)
        c.onSelect = { [weak self] in self?.delegate?.sidebarSelect(row.id) }
        c.onClose = { [weak self] in self?.delegate?.sidebarClose(row.id) }
        c.menuProvider = { [weak self] in self?.delegate?.sidebarContextMenu(for: row.id) }
        return c
    }

    @objc private func goBack() { delegate?.sidebarBack() }
    @objc private func goForward() { delegate?.sidebarForward() }
    @objc private func doReload() { if !state.isLoading { Motion.spin(reload, by: -2 * .pi) }; delegate?.sidebarReload() }
    @objc private func addTab() { delegate?.sidebarNewTab() }
}


final class TabChip: NSView {
    let id: TabID
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?
    private let selected: Bool
    private let compact: Bool
    private let close = NSButton()
    private var tracking: NSTrackingArea?

    private let style: SidebarStyle

    init(row: SidebarState.Row, selected: Bool, compact: Bool, style: SidebarStyle) {
        id = row.id
        self.style = style
        self.selected = selected
        self.compact = compact
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Tokens.Radius.tabRow
        layer?.cornerCurve = .continuous
        let icon = NSImageView()
        icon.wantsLayer = true
        icon.layer?.cornerRadius = 3.5
        let setIcon: (NSImage) -> Void = { image in
            let (shown, plate) = style.onDark ? Favicons.onDark(image) : (image, false)
            icon.image = shown
            icon.layer?.backgroundColor = plate ? NSColor.white.withAlphaComponent(0.88).cgColor : nil
        }
        setIcon(Favicons.shared.cached(for: row.url) ?? Favicons.placeholder())
        if Favicons.shared.cached(for: row.url) == nil { Favicons.shared.load(for: row.url) { if let i = $0 { setIcon(i) } } }
        let label = NSTextField(labelWithString: row.title)
        label.font = .systemFont(ofSize: 12, weight: selected ? .medium : .regular)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.isHidden = compact
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Tab")
        close.symbolConfiguration = .init(pointSize: 9, weight: .semibold)
        close.isBordered = false
        close.contentTintColor = Tokens.secondaryInk
        close.target = self
        close.action = #selector(closeTapped)
        close.isHidden = true
        for v in [icon, label, close] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16), icon.heightAnchor.constraint(equalToConstant: 16),
        ])
        if compact {
            // Icon only: the hidden label and close button must not take part in the
            // layout (their constraints overflowed 32 pt and squashed the icon to a dot).
            icon.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
            widthAnchor.constraint(equalToConstant: 32).isActive = true
            close.isHidden = true
        } else {
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
                close.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 4),
                close.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                close.centerYAnchor.constraint(equalTo: centerYAnchor),
                close.widthAnchor.constraint(equalToConstant: 16),
            ])
            widthAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
            widthAnchor.constraint(lessThanOrEqualToConstant: 220).isActive = true
            let preferred = widthAnchor.constraint(equalToConstant: 200)
            preferred.priority = .defaultLow
            preferred.isActive = true
        }
        alphaValue = row.sleeping && !selected ? 0.6 : 1
        toolTip = row.title
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(row.title)
        setAccessibilityValue(selected ? 1 : 0)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = (selected ? style.selectionFill : .clear).cgColor
        Tokens.Elevation.apply(Tokens.Elevation.row, to: layer, visible: selected && !style.onDark)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { if !compact { close.isHidden = false } }
    override func mouseExited(with event: NSEvent) { close.isHidden = true }
    override func mouseDown(with event: NSEvent) { onSelect?() }
    override func otherMouseUp(with event: NSEvent) { if event.buttonNumber == 2 { onClose?() } }
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
    @objc private func closeTapped() { onClose?() }
}
