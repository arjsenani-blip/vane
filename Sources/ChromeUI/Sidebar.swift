import AppKit
import BrowserCore

/// What the sidebar draws, computed by the window controller from the store.
/// Every space is a page, so the swipe can show real neighbours side by side.
public struct SidebarState: Equatable {
    public struct Row: Equatable {
        public var id: TabID
        public var title: String
        public var url: URL?
        public var sleeping: Bool
        public var loading: Bool
        public var playing: Bool
        /// Set on the row that stands for a split view: every pane's tab, in pane order
        /// (the row's own `id` is the first). The other members get no row of their own.
        public var split: [Row]?
        /// Today neighbours with the same trail were opened from one another's links.
        public var trail: TabID?
        public init(id: TabID, title: String, url: URL?, sleeping: Bool, loading: Bool, playing: Bool, split: [Row]? = nil, trail: TabID? = nil) {
            self.id = id; self.title = title; self.url = url; self.sleeping = sleeping; self.loading = loading; self.playing = playing
            self.split = split; self.trail = trail
        }
        /// Every tab this row shows.
        public var members: [TabID] { split?.map(\.id) ?? [id] }
    }

    public struct Page: Equatable {
        public var id: UUID
        public var name: String
        public var theme: SpaceTheme
        public var icon: String = "🏠"
        /// Pinned section in display order: loose tabs and folders.
        public var pinnedEntries: [PinnedItem] = []
        public var favorites: [Row] = []
        public var pinned: [Row] = []
        public var today: [Row] = []
        /// Today in runs: a tab followed by the ones its links opened.
        var trails: [[Row]] {
            today.reduce(into: []) { runs, r in
                if let t = r.trail, runs.last?.last?.trail == t { runs[runs.count - 1].append(r) } else { runs.append([r]) }
            }
        }
        public var selected: TabID?
        public init(id: UUID, name: String, theme: SpaceTheme) { self.id = id; self.name = name; self.theme = theme }
        /// There's something to clear besides the tab you're on: a group, or another Today tab.
        public var hasClearableTabs: Bool {
            pinnedEntries.contains { if case .folder = $0 { true } else { false } } || today.contains { $0.id != selected }
        }
    }

    public var pages: [Page] = []
    public var currentIndex = 0
    public var host: String = ""
    public var isSecure = false
    public var blockerOn = true
    /// The page has an article Reader can show (book button in the address pill).
    public var readerAvailable = false
    public var canGoBack = false
    public var canGoForward = false
    public var isLoading = false
    public var nowPlaying: NowPlaying?
    /// The toolbar downloads button is on screen (a download is running or just finished, or its list is open).
    public var downloadsShown = false
    /// nil = nothing in flight; 0 = in flight, size unknown; else the overall fraction.
    public var downloadsProgress: Double?
    /// What's on the shelf, newest first; nil where there's no shelf (private windows).
    public var shelf: [ShelfItem]?
    public var style = SidebarStyle()
    public init() {}

    // Current-page conveniences (the top tab bar and older callers use these).
    var current: Page? { pages.indices.contains(currentIndex) ? pages[currentIndex] : nil }
    public var favorites: [Row] { current?.favorites ?? [] }
    public var pinned: [Row] { current?.pinned ?? [] }
    public var today: [Row] { current?.today ?? [] }
    public var selected: TabID? { current?.selected }
    public var spaceName: String { current?.name ?? "" }
    public var accentHue: Double { Tokens.accentHue }
}

public struct FolderRow: Equatable {
    public var id: UUID
    public var name: String
    public var icon: String?
    public var expanded: Bool
    public var children: [SidebarState.Row]
    public init(id: UUID, name: String, icon: String?, expanded: Bool, children: [SidebarState.Row]) {
        self.id = id; self.name = name; self.icon = icon; self.expanded = expanded; self.children = children
    }
}

public enum PinnedItem: Equatable {
    case tab(SidebarState.Row)
    case folder(FolderRow)
}

/// How the sidebar should read over the current background.
public struct SidebarStyle: Equatable {
    /// Text and fills tuned for a dark background.
    public var onDark = false
    /// Drawn over the space gradient (white-based fills) rather than the plain system sidebar.
    public var tinted = true
    public var fontSize: CGFloat = 13.5
    public var rowHeight: CGFloat = 34
    public var hue: Double = 0.48
    public init() {}

    // The frame is cream / warm charcoal whether or not the space colour shows,
    // so the same quiet surfaces work for both.
    /// The current tab: a soft white card, or a lift on dark.
    var selectionFill: NSColor { Tokens.Surface.raised(onDark: onDark) }
    /// Text strength marks drawn as layers (the space dots).
    var ink: NSColor { onDark ? NSColor(white: 1, alpha: 0.94) : NSColor(srgbRed: 0.149, green: 0.141, blue: 0.173, alpha: 1) }
    var quietFill: NSColor { Tokens.Surface.quiet(onDark: onDark) }
    var pillFill: NSColor { Tokens.Surface.pill(onDark: onDark) }
    var hoverFill: NSColor { Tokens.Surface.quiet(onDark: onDark) }
    var tileFill: NSColor { Tokens.Surface.tile(onDark: onDark) }
    var hairline: NSColor { Tokens.Surface.hairline(onDark: onDark) }
}

/// Media playing in a tab you're not looking at.
public struct NowPlaying: Equatable {
    public var tab: TabID
    public var title: String
    public var url: URL?
    public var playing: Bool
    public var hasVideo: Bool
    public var artist: String = ""
    public var artwork: URL?
    /// Seconds into the media at `stamp`; `duration` 0 means unknown or live.
    public var elapsed: Double = 0
    public var duration: Double = 0
    public var rate: Double = 1
    public var stamp = Date()
    public init(tab: TabID, title: String, url: URL?, playing: Bool, hasVideo: Bool, artist: String = "", artwork: URL? = nil,
                elapsed: Double = 0, duration: Double = 0, rate: Double = 1, stamp: Date = Date()) {
        self.tab = tab; self.title = title; self.url = url; self.playing = playing; self.hasVideo = hasVideo
        self.artist = artist; self.artwork = artwork
        self.elapsed = elapsed; self.duration = duration; self.rate = rate; self.stamp = stamp
    }
    /// Where playback is now, extrapolated from the last report.
    public func position(at now: Date = Date()) -> Double {
        let t = playing ? elapsed + now.timeIntervalSince(stamp) * rate : elapsed
        return duration > 0 ? min(max(t, 0), duration) : max(t, 0)
    }
}

@MainActor
public protocol SidebarDelegate: AnyObject {
    func sidebarSelect(_ id: TabID)
    func sidebarClose(_ id: TabID)
    func sidebarNewTab()
    func sidebarOpenPalette()
    func sidebarBack()
    func sidebarForward()
    func sidebarReload()
    func sidebarMove(_ id: TabID, to tier: TabTier, index: Int)
    func sidebarSwitchSpace(_ index: Int)
    func sidebarContextMenu(for id: TabID) -> NSMenu?
    func sidebarToggleMedia(_ id: TabID)
    func sidebarPictureInPicture(_ id: TabID)
    func sidebarSeekMedia(_ id: TabID, by seconds: Double)
    /// The swipe is about to show this space; warm its content.
    func sidebarWillSwipe(toSpace index: Int)
    func sidebarSpaceMenu() -> NSMenu?
    func sidebarClearToday()
    /// Items for the footer "+" menu (New Tab, New Folder, New Space…).
    func sidebarNewMenu() -> NSMenu?
    func sidebarToggleFolder(_ id: UUID)
    func sidebarFolderMenu(_ id: UUID) -> NSMenu?
    func sidebarMoveTab(_ tab: TabID, toFolder folder: UUID, index: Int?)
    func sidebarRenameFolder(_ id: UUID, to name: String)
    /// The folder row's ×: close every tab in it and remove the folder.
    func sidebarCloseFolder(_ id: UUID)
    /// Live position between two spaces (0 = `from`, 1 = `to`) for the background cross-fade;
    /// a negative fraction means "animate from `from` to `to`" (keyboard or dot switch).
    func sidebarSwipeProgress(from: Int, to: Int, fraction: Double)
    /// ⌥-click: open this tab in a split with the one on screen.
    func sidebarOpenInSplit(_ id: TabID)
    /// A tab drag from the sidebar started / ended (`screenPoint`, and whether anything took it).
    func sidebarTabDragBegan(_ id: TabID)
    func sidebarTabDragEnded(_ id: TabID, at screenPoint: NSPoint, accepted: Bool)
    /// The unsplit button on a split row's hover (or ⌥-click on the row).
    func sidebarSeparateSplit(_ id: TabID)
    /// The button beside the traffic lights.
    func sidebarToggleSidebar()
    /// The toolbar downloads button (left of Back).
    func sidebarOpenDownloads(from view: NSView)
    /// The shield in the address pill: per-site settings.
    func sidebarSiteSettings()
    func sidebarToggleReader()
    /// The last picture of a tab that isn't on screen, for the hover preview; nil for none.
    func sidebarPreviewImage(for id: TabID) -> NSImage?
    /// Something was dropped on the sidebar; `fromPage` when it was dragged from inside Vane.
    func sidebarShelfDrop(_ drops: [ShelfDrop], fromPage: Bool)
    func sidebarShelfOpen(_ item: ShelfItem)
    func sidebarShelfRemove(_ id: UUID)
    /// nil: the tray itself.
    func sidebarShelfMenu(for item: ShelfItem?) -> NSMenu?
}

/// The vertical sidebar: space name, navigation and address on top, a strip of
/// live space pages in the middle (what the swipe moves), the player, then the
/// space dots and "+" at the bottom. Plain AppKit, frame-based paging, rows reused.
@MainActor
public final class SidebarViewController: NSViewController {
    public weak var delegate: SidebarDelegate?
    private(set) var state = SidebarState()

    private let backButton = SidebarViewController.iconButton("chevron.left", "Back")
    private let forwardButton = SidebarViewController.iconButton("chevron.right", "Forward")
    private let sidebarButton = SidebarViewController.iconButton("sidebar.left", "Hide Sidebar (⌘S)")
    /// Left of Back; only present while there is a download to show.
    public let downloadsButton = DownloadsButton()
    /// The floating copy shown while peeking at a hidden sidebar: its button docks it again.
    public var isPeek = false {
        didSet { sidebarButton.toolTip = isPeek ? "Keep Sidebar Open (⌘S)" : "Hide Sidebar (⌘S)" }
    }
    private let urlPill = URLPill()
    private var nameLeading: NSLayoutConstraint!
    /// Docked on the window's right: no traffic lights to clear at the top left.
    public var onRight = false {
        didSet {
            loadViewIfNeeded()
            nameLeading.constant = onRight ? Tokens.Space.sidebarPadding : 82
            sidebarButton.image = NSImage(systemSymbolName: onRight ? "sidebar.right" : "sidebar.left", accessibilityDescription: "Hide Sidebar")
        }
    }
    /// Anchor for popovers that belong to the address (site settings).
    public var addressPill: NSView { urlPill }
    private let pager = PagerClipView()
    private let strip = NSView()
    private var pages: [SpacePageView] = []
    private let nowPlayingView = NowPlayingStrip()
    private var pagerToFooter: NSLayoutConstraint!, pagerToPlayer: NSLayoutConstraint!
    private let spaceName = NSTextField(labelWithString: "")
    private let spaceDots = SpaceDots()
    private let shelf = ShelfView()

    // Paging
    private var displayedIndex = 0
    private var swiping = false
    private var pendingState: SidebarState?
    private var committedBySwipe = false

    public override func loadView() {
        let host = SwipeHostView()
        host.onSwipeBegan = { [weak self] event in self?.trackSwipe(event) ?? false }

        let nav = NSStackView(views: [downloadsButton, backButton, forwardButton])
        nav.spacing = 4
        nav.detachesHiddenViews = true
        downloadsButton.isHidden = true
        downloadsButton.onClick = { [weak self] in
            guard let self else { return }
            self.delegate?.sidebarOpenDownloads(from: self.downloadsButton)
        }
        backButton.target = self; backButton.action = #selector(back)
        forwardButton.target = self; forwardButton.action = #selector(forward)
        sidebarButton.target = self; sidebarButton.action = #selector(toggleSidebarClicked)
        sidebarButton.setAccessibilityLabel("Hide or show the sidebar")
        urlPill.onClick = { [weak self] in self?.delegate?.sidebarOpenPalette() }
        urlPill.onShieldClick = { [weak self] in self?.delegate?.sidebarSiteSettings() }
        urlPill.onReload = { [weak self] in self?.delegate?.sidebarReload() }
        urlPill.onReader = { [weak self] in self?.delegate?.sidebarToggleReader() }

        pager.wantsLayer = true
        pager.layer?.masksToBounds = true
        pager.onLayout = { [weak self] in self?.layoutPages(); self?.schedulePlayerFit() }
        strip.wantsLayer = true
        pager.addSubview(strip)

        // Right-click the name or the dots for the space's own menu.
        spaceName.font = .systemFont(ofSize: 13, weight: .medium)
        spaceName.textColor = .labelColor
        spaceName.lineBreakMode = .byTruncatingTail
        spaceName.allowsExpansionToolTips = true   // long names truncate; hover reads the whole thing
        spaceName.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        spaceName.wantsLayer = true
        spaceDots.onSelect = { [weak self] i in self?.delegate?.sidebarSwitchSpace(i) }
        func menuHost(_ v: NSView) -> MenuHostView {
            let h = MenuHostView()
            h.menuProvider = { [weak self] in self?.delegate?.sidebarSpaceMenu() }
            h.toolTip = "Swipe with two fingers to switch spaces. Right-click to rename or recolour."
            v.translatesAutoresizingMaskIntoConstraints = false
            h.addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: h.leadingAnchor), v.trailingAnchor.constraint(equalTo: h.trailingAnchor),
                v.centerYAnchor.constraint(equalTo: h.centerYAnchor), h.heightAnchor.constraint(equalToConstant: 24),
            ])
            return h
        }
        let nameHost = menuHost(spaceName), dotsHost = menuHost(spaceDots)
        let newTab = SidebarViewController.iconButton("plus", "New…")
        newTab.turn = .pi / 2
        backButton.lean = -3
        forwardButton.lean = 3
        newTab.target = self; newTab.action = #selector(newMenuClicked(_:))
        newTab.setAccessibilityLabel("New tab, folder or space")
        nowPlayingView.onToggle = { [weak self] in if let id = self?.state.nowPlaying?.tab { self?.delegate?.sidebarToggleMedia(id) } }
        nowPlayingView.onSeek = { [weak self] by in if let id = self?.state.nowPlaying?.tab { self?.delegate?.sidebarSeekMedia(id, by: by) } }
        nowPlayingView.onPiP = { [weak self] in if let id = self?.state.nowPlaying?.tab { self?.delegate?.sidebarPictureInPicture(id) } }
        nowPlayingView.onOpen = { [weak self] in if let id = self?.state.nowPlaying?.tab { self?.delegate?.sidebarSelect(id) } }
        nowPlayingView.onArtworkLoaded = { [weak self] in self?.schedulePlayerFit() }
        nowPlayingView.isHidden = true
        shelf.owner = self
        shelf.onHeightChange = { [weak self] grew in
            guard let self else { return }
            // The player rides on top of the shelf.
            Motion.glide(self.nowPlayingView.layer, "position.y", from: -grew)
            self.schedulePlayerFit()
        }
        host.shelf = shelf

        for v in [nameHost, nav, urlPill, pager, shelf, nowPlayingView, sidebarButton, dotsHost, newTab] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(v)
        }
        let pad = Tokens.Space.sidebarPadding
        // The bottom row and player follow the safe area so they stay clear of the
        // screen's rounded corners in full screen.
        let safe = host.safeAreaLayoutGuide
        let dotsCentre = dotsHost.centerXAnchor.constraint(equalTo: host.centerXAnchor)
        dotsCentre.priority = .defaultHigh   // many spaces in a narrow sidebar: stay between the buttons
        // With nothing playing the tabs get the player's room too.
        pagerToFooter = pager.bottomAnchor.constraint(equalTo: shelf.topAnchor, constant: -6)
        pagerToPlayer = pager.bottomAnchor.constraint(equalTo: nowPlayingView.topAnchor, constant: -6)
        nameLeading = nameHost.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 82)
        NSLayoutConstraint.activate([
            nav.topAnchor.constraint(equalTo: host.topAnchor, constant: 11),
            nav.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -pad),
            // Right after the traffic lights (they end near x = 74), on their centre line.
            nameLeading,
            nameHost.centerYAnchor.constraint(equalTo: nav.centerYAnchor),
            nameHost.trailingAnchor.constraint(lessThanOrEqualTo: nav.leadingAnchor, constant: -6),
            urlPill.topAnchor.constraint(equalTo: host.topAnchor, constant: 44),
            urlPill.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: pad),
            urlPill.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -pad),
            urlPill.heightAnchor.constraint(equalToConstant: Tokens.Size.urlPill),
            pager.topAnchor.constraint(equalTo: urlPill.bottomAnchor, constant: Tokens.Space.sectionGap),
            pager.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            pager.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            pagerToFooter,
            nowPlayingView.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: pad),
            nowPlayingView.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -pad),
            nowPlayingView.bottomAnchor.constraint(equalTo: shelf.topAnchor, constant: -8),
            shelf.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: pad),
            shelf.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -pad),
            // Right on the footer while it's empty, so nothing above moves.
            shelf.bottomAnchor.constraint(equalTo: dotsHost.topAnchor),
            sidebarButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: pad),
            sidebarButton.centerYAnchor.constraint(equalTo: dotsHost.centerYAnchor),
            dotsCentre,
            dotsHost.leadingAnchor.constraint(greaterThanOrEqualTo: sidebarButton.trailingAnchor, constant: 4),
            dotsHost.trailingAnchor.constraint(lessThanOrEqualTo: newTab.leadingAnchor, constant: -4),
            dotsHost.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -10),
            newTab.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -pad),
            newTab.centerYAnchor.constraint(equalTo: dotsHost.centerYAnchor),
        ])
        view = host
    }

    // MARK: State

    public func apply(_ new: SidebarState) {
        // Never rebuild mid-gesture: hold the latest state until the swipe ends.
        if swiping { pendingState = new; return }
        let old = state
        state = new
        let style = new.style
        // Setting the appearance or an SF Symbol re-resolves the whole subtree / glyph, even
        // when nothing changed; refresh runs many times a second while pages load.
        let appearanceName: NSAppearance.Name? = style.tinted ? (style.onDark ? .darkAqua : .aqua) : nil
        if view.appearance?.name != appearanceName {
            view.appearance = appearanceName.map { NSAppearance(named: $0) } ?? nil
        }

        if backButton.isEnabled != new.canGoBack { backButton.isEnabled = new.canGoBack }
        if forwardButton.isEnabled != new.canGoForward { forwardButton.isEnabled = new.canGoForward }
        urlPill.update(host: new.host, secure: new.isSecure, blocker: new.blockerOn, loading: new.isLoading, style: style)
        urlPill.setReaderAvailable(new.readerAvailable)

        if old.nowPlaying != new.nowPlaying || old.style != new.style {
            if let np = new.nowPlaying { nowPlayingView.update(np, style: style) }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Tokens.Motion.duration(0.2)
                nowPlayingView.animator().isHidden = new.nowPlaying == nil
                let from = new.nowPlaying == nil ? pagerToPlayer : pagerToFooter, to = new.nowPlaying == nil ? pagerToFooter : pagerToPlayer
                from?.isActive = false
                to?.isActive = true
            }
        }
        shelf.apply(new.shelf ?? [], style: style)
        (view as? SwipeHostView)?.takesDrops = new.shelf != nil
        downloadsButton.update(progress: new.downloadsProgress, neon: Tokens.downloadIndicator)
        if downloadsButton.isHidden == new.downloadsShown {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Tokens.Motion.duration(0.2)
                ctx.allowsImplicitAnimation = true
                downloadsButton.isHidden = !new.downloadsShown
                downloadsButton.superview?.layoutSubtreeIfNeeded()
            }
        }
        // Pages: one live view per space, reused by position.
        let pagesChanged = old.pages.map(\.id) != new.pages.map(\.id)
        while pages.count < new.pages.count {
            let page = SpacePageView()
            page.owner = self
            page.onSwipeBegan = { [weak self] event in self?.trackSwipe(event) ?? false }
            strip.addSubview(page)
            pages.append(page)
        }
        while pages.count > new.pages.count { pages.removeLast().removeFromSuperview() }
        for (i, page) in pages.enumerated() {
            page.apply(new.pages[i], style: style)
        }
        if pagesChanged { layoutPages() }
        predrawNeighbours()

        rebuildSpaceIndicator()

        // Move to the current space. After a swipe the strip is already there.
        let target = min(max(0, new.currentIndex), max(0, new.pages.count - 1))
        if target != displayedIndex {
            let from = displayedIndex
            displayedIndex = target
            if committedBySwipe || pagesChanged || old.pages.isEmpty {
                placeStrip(at: target)
            } else {
                animateStrip(from: from, to: target)
            }
        }
        committedBySwipe = false
        schedulePlayerFit()
    }

    // MARK: Player size

    private var playerFitPending = false

    private func schedulePlayerFit() {
        guard !playerFitPending else { return }
        playerFitPending = true
        DispatchQueue.main.async { [weak self] in
            self?.playerFitPending = false
            self?.fitPlayer()
        }
    }

    /// Big album art while the tabs leave room for it, a small row once they don't.
    private func fitPlayer() {
        guard !swiping, !nowPlayingView.isHidden, pages.indices.contains(displayedIndex) else { return }
        let free = pager.bounds.height - pages[displayedIndex].contentHeight
        let art = nowPlayingView.artHeight(forWidth: nowPlayingView.bounds.width)
        // Needs more room to grow than to stay, so it never flips back and forth.
        let expand = art > 0 && (nowPlayingView.isExpanded ? free >= 8 : free - art >= 40)
        guard expand != nowPlayingView.isExpanded else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Tokens.Motion.duration(0.28)
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            ctx.allowsImplicitAnimation = true
            nowPlayingView.setExpanded(expand)
            view.layoutSubtreeIfNeeded()
        }
    }

    /// Starts inline renaming of a folder on the current page (new folders).
    public func beginRenamingFolder(_ id: UUID) {
        guard pages.indices.contains(displayedIndex) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pages[self.displayedIndex].beginRenaming(id)
        }
    }

    /// Extension toolbar buttons, shown inside the address pill.
    public func setExtensionButtons(_ buttons: [NSView]) {
        urlPill.setAccessories(buttons)
    }

    /// Kept for callers; pages are live now, so there's nothing to cache.
    public func cacheCurrentSpaceSnapshot() {}

    private var indicatorSignature: [String] = []

    private func rebuildSpaceIndicator() {
        // Only names and colours show here; don't redo them on every tab change.
        let signature = state.pages.map { "\($0.id)|\($0.name)|\($0.theme)" } + ["\(state.currentIndex)", "\(state.style)"]
        guard signature != indicatorSignature else { return }
        indicatorSignature = signature
        spaceDots.set(names: state.pages.map(\.name), current: state.currentIndex, style: state.style)
        if state.pages.indices.contains(state.currentIndex) { spaceName.stringValue = state.pages[state.currentIndex].name }
    }

    /// One place for everything that follows a move between spaces: dots, name, background.
    /// `fraction` is 0…1 under the fingers; `settling` runs the rest by itself.
    private func progress(from: Int, to: Int, fraction: Double, settling: Bool = false) {
        guard state.pages.indices.contains(from), state.pages.indices.contains(to) else { return }
        if settling { spaceDots.settle(from: from, to: to) } else { spaceDots.track(from: from, to: to, fraction: fraction) }
        let shown = settling || fraction >= 0.5 ? to : from
        if spaceName.stringValue != state.pages[shown].name {
            spaceName.stringValue = state.pages[shown].name
            if settling { Motion.fadeIn(spaceName, from: 0) }
        }
        spaceName.alphaValue = settling || from == to ? 1 : abs(1 - 2 * fraction)
        delegate?.sidebarSwipeProgress(from: from, to: to, fraction: fraction)
    }

    // MARK: Paging geometry

    private var pageWidth: CGFloat { max(1, pager.bounds.width) }

    private func layoutPages() {
        let w = pageWidth, h = pager.bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, page) in pages.enumerated() {
            page.frame = NSRect(x: CGFloat(i) * w, y: 0, width: w, height: h)
        }
        strip.frame = NSRect(x: -CGFloat(displayedIndex) * w, y: 0, width: w * CGFloat(max(1, pages.count)), height: h)
        CATransaction.commit()
    }

    /// Draws the pages either side of the current one ahead of time (they're
    /// clipped, so AppKit wouldn't draw them until they slide into view, which
    /// cost ~15 ms in the first frame of a swipe). Idle-time work.
    private func predrawNeighbours() {
        let i = displayedIndex
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.swiping else { return }
            for n in [i - 1, i + 1] where self.pages.indices.contains(n) {
                let page = self.pages[n]
                page.layoutSubtreeIfNeeded()
                page.display()
            }
        }
    }

    private func setStripX(_ x: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strip.layer?.removeAnimation(forKey: "page")
        pager.layer?.removeAnimation(forKey: "settle")
        pager.layer?.sublayerTransform = CATransform3DIdentity
        if strip.frame.origin.x != x { strip.setFrameOrigin(NSPoint(x: x, y: 0)) }
        CATransaction.commit()
    }

    /// Mid-gesture movement: a render-server-only translation of the pager's
    /// sublayers. Moving the strip's AppKit frame cost 20+ ms on the first frame
    /// of a drag (AppKit re-derives geometry for every view inside); the frame
    /// is set once at release instead, hidden under the settle spring.
    private func setDragOffset(_ dx: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pager.layer?.sublayerTransform = CATransform3DMakeTranslation(dx, 0, 0)
        CATransaction.commit()
    }

    private func placeStrip(at index: Int) {
        setStripX(-CGFloat(index) * pageWidth)
        progress(from: index, to: index, fraction: 0)
    }

    /// Keyboard, dot or palette switch: the same page strip slides with a
    /// critically damped spring (Reduce Motion: a quick cross-fade instead).
    private func animateStrip(from: Int, to: Int) {
        let w = pageWidth
        let startX = strip.layer?.presentation()?.position.x ?? strip.frame.origin.x
        let endX = -CGFloat(to) * w
        setStripX(endX)
        progress(from: from, to: to, fraction: -1, settling: true)   // negative: animate the change
        guard let layer = strip.layer else { return }
        if Tokens.Motion.reduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.3; fade.toValue = 1; fade.duration = 0.18
            layer.add(fade, forKey: "page")
            return
        }
        let spring = CASpringAnimation(keyPath: "position.x")
        let response = Tokens.Motion.pageResponse, damping = 1.0
        spring.mass = 1
        spring.stiffness = pow(2 * .pi / response, 2)
        spring.damping = 4 * .pi * damping / response
        spring.fromValue = startX
        spring.toValue = endX
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: "page")
    }

    // MARK: Swipe between spaces

    /// Interactive two-finger swipe, tracked by the system (rubber-banding and
    /// the commit decision match Safari). Only the strip's position changes per
    /// event: no layout, no snapshots, no table reloads.
    private func trackSwipe(_ event: NSEvent) -> Bool {
        guard state.pages.count > 1, !swiping else { return false }
        if !SwipeHostView.isSwipeStart(event) { return wheelSwipe(event) }
        let index = displayedIndex, count = state.pages.count
        let w = pageWidth
        strip.layer?.removeAnimation(forKey: "page")
        swiping = true
        var warmed = false
        var detentArmed = true
        var samples: [(t: CFTimeInterval, amount: CGFloat)] = []
        // gestureAmount > 0 is a swipe to the right, which reveals the space on the left.
        event.trackSwipeEvent(options: [.lockDirection, .clampGestureAmount],
                              dampenAmountThresholdMin: -CGFloat(count - 1 - index), max: CGFloat(index)) { [weak self] amount, phase, complete, stop in
            MainActor.assumeIsolated {
                guard let self, self.swiping else { return }
                self.setDragOffset(amount * w)
                let neighbour = amount > 0 ? index - 1 : index + 1
                if neighbour >= 0, neighbour < count {
                    self.progress(from: index, to: neighbour, fraction: min(1, Double(abs(amount))))
                }
                // Buzz while the fingers are still on the glass, as the drag crosses the commit point
                // (the release decides with the same 0.35); re-arms if dragged back, like a detent.
                if phase != .ended, phase != .cancelled {
                    if detentArmed, abs(amount) >= 0.35, neighbour >= 0, neighbour < count {
                        detentArmed = false
                        TrackpadHaptics.spaceChanged()
                    } else if abs(amount) < 0.25 {
                        detentArmed = true
                    }
                }
                if !warmed, abs(amount) > 0.3, neighbour >= 0, neighbour < count {
                    warmed = true
                    self.delegate?.sidebarWillSwipe(toSpace: neighbour)
                }
                let now = CACurrentMediaTime()
                samples.append((now, amount))
                samples.removeAll { now - $0.t > 0.08 }
                if phase == .ended || phase == .cancelled {
                    // Fingers lifted: take over from the system's (slower) settle
                    // with our own snappy spring, carrying the flick's velocity.
                    stop.pointee = true
                    let velocity = samples.count > 1
                        ? (samples.last!.amount - samples.first!.amount) / CGFloat(max(0.008, samples.last!.t - samples.first!.t))
                        : 0                                   // pages per second
                    let projected = amount + velocity * 0.12  // where a flick would carry it
                    var target = index
                    if projected > 0.35 || velocity > 1.2 { target = index - 1 }
                    if projected < -0.35 || velocity < -1.2 { target = index + 1 }
                    target = min(max(0, target), count - 1)
                    if phase == .cancelled { target = index }
                    self.settleSwipe(from: amount, index: index, to: target, velocity: velocity)
                } else if complete {
                    let target = amount > 0.5 ? index - 1 : (amount < -0.5 ? index + 1 : index)
                    self.finishSwipe(to: target)
                }
            }
        }
        return true
    }

    private var wheelAccum: CGFloat = 0
    private var wheelLast: CFTimeInterval = 0
    private var wheelSwitchedAt: CFTimeInterval = 0

    /// Mice have no swipe gesture: a horizontal wheel switches one space per
    /// flick. Smooth-scrolling wheels send many small deltas, so they add up
    /// to a threshold; one spin of the wheel moves one space, not several.
    private func wheelSwipe(_ event: NSEvent) -> Bool {
        let now = CACurrentMediaTime()
        if now - wheelLast > 0.3 { wheelAccum = 0 }
        wheelLast = now
        let dx = event.scrollingDeltaX
        if (dx > 0) != (wheelAccum > 0) && wheelAccum != 0 { wheelAccum = 0 }
        wheelAccum += event.hasPreciseScrollingDeltas ? dx : (dx > 0 ? 24 : -24)   // a notch is a full step
        guard abs(wheelAccum) >= 24, now - wheelSwitchedAt > 0.35 else { return true }
        // Scrolling "right" (content moves left, dx < 0) goes to the next space.
        let target = state.currentIndex + (wheelAccum < 0 ? 1 : -1)
        wheelAccum = 0
        guard target >= 0, target < state.pages.count else { return true }
        wheelSwitchedAt = now
        delegate?.sidebarSwitchSpace(target)
        return true
    }

    /// The release: a fast, critically damped spring from where the finger
    /// left the strip, starting at the finger's speed, then commit.
    private func settleSwipe(from amount: CGFloat, index: Int, to target: Int, velocity: CGFloat) {
        let w = pageWidth
        let startDX = amount * w                       // current visual offset from rest
        let endDX = CGFloat(index - target) * w        // offset that shows the target page
        if target != index { progress(from: index, to: target, fraction: 1, settling: true) }
        else { progress(from: index, to: index, fraction: 0, settling: true) }
        swiping = false
        displayedIndex = target
        // The motion is a render-server-only spring on the pager's sublayer
        // translation; the strip's AppKit frame (the costly part) is moved only
        // once the motion has finished, when a brief main-thread pause can't show.
        let landed = { [weak self] in
            guard let self else { return }
            self.setStripX(-CGFloat(target) * w)       // resets the translation too
            self.predrawNeighbours()
        }
        guard !Tokens.Motion.reduceMotion, let layer = pager.layer, abs(endDX - startDX) > 0.5 else {
            landed(); commitSwipe(to: target); return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { landed() } }
        let response = Tokens.Motion.pageResponse
        let spring = CASpringAnimation(keyPath: "sublayerTransform.translation.x")
        spring.mass = 1
        spring.stiffness = pow(2 * .pi / response, 2)
        spring.damping = 4 * .pi * 0.92 / response
        let distance = endDX - startDX
        spring.initialVelocity = distance != 0 ? (velocity * w) / distance : 0   // in "distances per second"
        spring.fromValue = startDX
        spring.toValue = endDX
        spring.duration = spring.settlingDuration
        layer.sublayerTransform = CATransform3DMakeTranslation(endDX, 0, 0)
        layer.add(spring, forKey: "settle")
        CATransaction.commit()
        commitSwipe(to: target)
    }

    /// Tells the store about the new space and applies anything held back during the gesture.
    private func commitSwipe(to target: Int) {
        if target != state.currentIndex {
            committedBySwipe = true
            delegate?.sidebarSwitchSpace(target)
        }
        if let pending = pendingState {
            pendingState = nil
            apply(pending)
        }
    }

    private func finishSwipe(to target: Int, placing: Bool = true) {
        swiping = false
        displayedIndex = target
        if placing { placeStrip(at: target) }
        predrawNeighbours()
        if target != state.currentIndex {
            committedBySwipe = true
            delegate?.sidebarSwitchSpace(target)
        }
        if let pending = pendingState {
            pendingState = nil
            apply(pending)
        }
    }

    // MARK: Debug driving (benchmarks only)

    /// Drives the same code path as a real swipe, without an NSEvent: begin,
    /// per-frame amounts, then finish. Used by the swipe benchmark.
    public func debugSwipeBegin() -> Bool {
        guard state.pages.count > 1, !swiping else { return false }
        strip.layer?.removeAnimation(forKey: "page")
        swiping = true
        return true
    }

    public func debugSwipe(amount: CGFloat) {
        let index = displayedIndex, count = state.pages.count, w = pageWidth
        _ = w
        setDragOffset(amount * pageWidth)
        let neighbour = amount > 0 ? index - 1 : index + 1
        if neighbour >= 0, neighbour < count {
            progress(from: index, to: neighbour, fraction: min(1, Double(abs(amount))))
        }
    }

    /// Releases like real fingers: the snappy settle spring with this velocity (pages/s).
    public func debugSwipeEnd(amount: CGFloat, velocity: CGFloat = 0) {
        let index = displayedIndex, count = state.pages.count
        let projected = amount + velocity * 0.12
        var target = index
        if projected > 0.35 || velocity > 1.2 { target = index - 1 }
        if projected < -0.35 || velocity < -1.2 { target = index + 1 }
        settleSwipe(from: amount, index: index, to: min(max(0, target), count - 1), velocity: velocity)
    }

    public var debugCurrentIndex: Int { displayedIndex }

    // MARK: Actions

    @objc private func back() { delegate?.sidebarBack() }
    @objc private func forward() { delegate?.sidebarForward() }
    @objc private func toggleSidebarClicked() { delegate?.sidebarToggleSidebar() }

    /// The footer "+" opens a small "New…" menu (Arc-style) above the button.
    @objc private func newMenuClicked(_ sender: NSButton) {
        guard let menu = delegate?.sidebarNewMenu() else { delegate?.sidebarNewTab(); return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    static func iconButton(_ symbol: String, _ label: String) -> PressButton {
        let b = PressButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage(), target: nil, action: nil)
        b.isBordered = false
        b.bezelStyle = .accessoryBarAction
        b.imageScaling = .scaleProportionallyDown
        b.contentTintColor = Tokens.secondaryInk
        b.toolTip = label
        b.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        b.widthAnchor.constraint(equalToConstant: 24).isActive = true
        b.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return b
    }
}

/// Clips the page strip and reports size changes (pages are laid out by frame).
final class PagerClipView: NSView {
    var onLayout: (() -> Void)?
    private var lastSize: NSSize = .zero
    override func layout() {
        super.layout()
        if bounds.size != lastSize { lastSize = bounds.size; onLayout?() }
    }
}

// MARK: - One space's page

/// A space's favorites grid and tab list. Each space has its own live page,
/// so swiping shows the real neighbouring space, not a picture of it.
@MainActor
final class SpacePageView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    weak var owner: SidebarViewController?
    var onSwipeBegan: ((NSEvent) -> Bool)? {
        didSet { scroll.onSwipeBegan = onSwipeBegan }
    }
    private var delegate: SidebarDelegate? { owner?.delegate }
    private let favoritesGrid = NSStackView()   // vertical stack of rows of 4
    private let table = SidebarTableView()
    private let scroll = SwipeAwareScrollView()
    private var page = SidebarState.Page(id: UUID(), name: "", theme: .from(hue: 0.48))
    private var style = SidebarStyle()
    private var rows: [Item] = []
    private var gridHeight: NSLayoutConstraint!

    enum Item: Equatable {
        case tab(SidebarState.Row, TabTier)
        case folder(FolderRow)
        /// A tab inside a folder (indented).
        case child(SidebarState.Row, folder: UUID)
        /// "Today"; only a bit of space when there are no loose tabs.
        case divider
        /// A breath of space above the entry with this key.
        case gap(String)

        /// Identity for animated diffs (content changes don't count).
        var key: String {
            switch self {
            case .tab(let r, _): "t" + r.id.description
            case .folder(let f): "f" + f.id.uuidString
            case .child(let r, _): "c" + r.id.description
            case .divider: "divider"
            case .gap(let next): "g" + next
            }
        }
    }

    init() {
        super.init(frame: .zero)
        favoritesGrid.orientation = .vertical
        favoritesGrid.spacing = 2
        favoritesGrid.alignment = .leading
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: Tokens.Space.tabGap)
        table.style = .plain
        table.selectionHighlightStyle = .none
        table.addTableColumn(NSTableColumn(identifier: .init("tab")))
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        table.registerForDraggedTypes([.vaneTab])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.menuProvider = { [weak self] row in
            guard let self, row >= 0, row < self.rows.count else { return nil }
            switch self.rows[row] {
            case .tab(let r, _), .child(let r, _): return self.delegate?.sidebarContextMenu(for: self.tabID(in: r, row: row))
            case .folder(let f): return self.delegate?.sidebarFolderMenu(f.id)
            default: return nil
            }
        }
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.horizontalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        // Runs to the page edges, rows inset, so the current tab's shadow isn't cut off.
        scroll.contentInsets = NSEdgeInsets(top: 0, left: Tokens.Space.sidebarPadding, bottom: 0, right: Tokens.Space.sidebarPadding)
        scroll.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: -Tokens.Space.sidebarPadding)
        for v in [favoritesGrid, scroll] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        let pad = Tokens.Space.sidebarPadding
        gridHeight = favoritesGrid.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            favoritesGrid.topAnchor.constraint(equalTo: topAnchor),
            favoritesGrid.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            favoritesGrid.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
            gridHeight,
            scroll.topAnchor.constraint(equalTo: favoritesGrid.bottomAnchor, constant: 0),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Height the favorites and rows actually use (the rest of the page is empty).
    var contentHeight: CGFloat {
        let rowsHeight = table.numberOfRows > 0 ? table.rect(ofRow: table.numberOfRows - 1).maxY : 0
        return gridHeight.constant + rowsHeight
    }

    func apply(_ new: SidebarState.Page, style newStyle: SidebarStyle) {
        let old = page, oldStyle = style
        page = new
        style = newStyle
        let favoriteSelectionChanged = old.selected != new.selected
            && new.favorites.contains { $0.id == old.selected || $0.id == new.selected }
        if old.favorites != new.favorites || favoriteSelectionChanged || oldStyle != newStyle || favoritesGrid.arrangedSubviews.isEmpty != new.favorites.isEmpty {
            favoritesGrid.arrangedSubviews.forEach { $0.removeFromSuperview() }
            let favs = new.favorites   // every favorite: a 13th used to vanish with no way to reach it
            // Six bare icons to a row; a short last row keeps tile size (spacers fill).
            let perRow = 6
            for start in stride(from: 0, to: favs.count, by: perRow) {
                let row = NSStackView()
                row.orientation = .horizontal
                row.distribution = .fillEqually
                row.spacing = 2
                for fav in favs[start..<min(start + perRow, favs.count)] {
                    let tile = FavoriteTile(row: fav, selected: fav.id == new.selected, style: newStyle)
                    tile.onClick = { [weak self] in self?.delegate?.sidebarSelect(fav.id) }
                    tile.menuProvider = { [weak self] in self?.delegate?.sidebarContextMenu(for: fav.id) }
                    row.addArrangedSubview(tile)
                }
                while row.arrangedSubviews.count < perRow { row.addArrangedSubview(NSView()) }
                row.translatesAutoresizingMaskIntoConstraints = false
                favoritesGrid.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: favoritesGrid.widthAnchor).isActive = true
            }
            let rows = CGFloat((favs.count + perRow - 1) / perRow)
            gridHeight.constant = favs.isEmpty ? 0 : rows * Tokens.Size.favoriteTile + (rows - 1) * favoritesGrid.spacing + 10
        }
        var items: [Item] = []
        let pinnedEntries = new.pinnedEntries.isEmpty && !new.pinned.isEmpty ? new.pinned.map { PinnedItem.tab($0) } : new.pinnedEntries
        var inGroups = false
        /// Space after an open folder's tabs, and between the user's folders and the groups.
        func add(_ item: Item, startsGroups: Bool = false) {
            if case .child = items.last { items.append(.gap(item.key)) }
            else if startsGroups, !items.isEmpty { items.append(.gap(item.key)) }
            items.append(item)
        }
        for entry in pinnedEntries {
            switch entry {
            case .tab(let r): add(.tab(r, .pinned))
            case .folder(let f):
                let isGroup = LineIcons.groupName(of: f) != nil
                add(.folder(f), startsGroups: isGroup && !inGroups)
                if isGroup { inGroups = true }
                // Collapsed folders still show their selected tab (Arc).
                let visible = f.expanded ? f.children : f.children.filter { $0.id == new.selected }
                items += visible.map { .child($0, folder: f.id) }
            }
        }
        items.append(.divider)
        items += new.today.map { .tab($0, .today) }
        guard items != rows || old.selected != new.selected || oldStyle != newStyle else { return }
        let oldRows = rows
        rows = items
        table.rowHeight = newStyle.rowHeight
        // A tab picked from the palette or ⌘1–9 can sit far below the fold; bring it into view. Once after
        // row heights settle, and again when a new row has finished sliding in (the list is too short until then).
        if old.selected != new.selected, let row = items.firstIndex(where: {
            switch $0 { case .tab(let r, _), .child(let r, _): return r.id == new.selected; default: return false }
        }) {
            for delay in [0, 0.3] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.page.selected == new.selected, row < self.table.numberOfRows else { return }
                    self.table.scrollRowToVisible(row)
                }
            }
        }
        let oldKeys = oldRows.map(\.key), newKeys = items.map(\.key)
        if oldKeys == newKeys, oldStyle == newStyle {
            // Same rows: touch only the ones whose content or highlight changed, and update their
            // existing cells in place. Reloading every row on each title or progress tick rebuilt
            // all the cell views and their key-view loop: up to 300 ms of main thread per redraw.
            func touchesSelection(_ item: Item) -> Bool {
                switch item {
                case .tab(let r, _), .child(let r, _):
                    return old.selected != new.selected && r.members.contains { $0 == old.selected || $0 == new.selected }
                case .divider: return old.selected != new.selected || old.today.count != new.today.count
                default: return false
                }
            }
            // A tab joining or leaving a trail changes its neighbours' lines too.
            let retrailed = old.today.map(\.trail) != new.today.map(\.trail)
            for i in rows.indices where retrailed || oldRows[i] != rows[i] || touchesSelection(rows[i]) {
                if let v = table.view(atColumn: 0, row: i, makeIfNecessary: false) { configure(v, row: i) }
            }
            return
        }
        // One contiguous insertion or removal (folder expand/collapse, a tab
        // opened or closed): animate just those rows instead of reloading.
        var prefix = 0
        while prefix < min(oldKeys.count, newKeys.count), oldKeys[prefix] == newKeys[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < min(oldKeys.count, newKeys.count) - prefix,
              oldKeys[oldKeys.count - 1 - suffix] == newKeys[newKeys.count - 1 - suffix] { suffix += 1 }
        let removed = prefix..<(oldKeys.count - suffix), inserted = prefix..<(newKeys.count - suffix)
        if oldStyle == newStyle, window != nil, (removed.isEmpty || inserted.isEmpty), removed.count + inserted.count <= 40 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Tokens.Motion.duration(0.22)
                table.beginUpdates()
                if !removed.isEmpty { table.removeRows(at: IndexSet(integersIn: removed), withAnimation: [.slideUp, .effectFade]) }
                if !inserted.isEmpty { table.insertRows(at: IndexSet(integersIn: inserted), withAnimation: [.slideDown, .effectFade]) }
                table.endUpdates()
            }
            let unchanged = IndexSet(integersIn: 0..<rows.count).subtracting(IndexSet(integersIn: inserted))
            table.reloadData(forRowIndexes: unchanged, columnIndexes: [0])
            // The divider's height depends on what's around it; inserting rows doesn't re-ask.
            // Not animated: a second animation over the rows' own could leave "Today" under the first tab.
            if let d = rows.firstIndex(of: .divider) {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0
                    table.noteHeightOfRows(withIndexesChanged: [d])
                }
            }
        } else {
            table.reloadData()
        }
    }

    func beginRenaming(_ folder: UUID) {
        guard let row = rows.firstIndex(where: { if case .folder(let f) = $0 { return f.id == folder }; return false }) else { return }
        table.scrollRowToVisible(row)
        (table.view(atColumn: 0, row: row, makeIfNecessary: true) as? FolderCell)?.beginEditing()
    }

    // Swipes that start over the empty part of a page.
    override func scrollWheel(with event: NSEvent) {
        if SwipeHostView.claims(event), onSwipeBegan?(event) == true { return }
        super.scrollWheel(with: event)
    }

    @objc private func rowClicked() {
        let row = table.clickedRow
        guard row >= 0, row < rows.count else { return }
        switch rows[row] {
        case .tab(let r, _), .child(let r, _):
            let id = tabID(in: r, row: row)
            if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
                if r.split != nil { delegate?.sidebarSeparateSplit(id) } else { delegate?.sidebarOpenInSplit(id) }
            }
            else { TabPreview.hover(nil, from: table, title: "") { _ in nil }; delegate?.sidebarSelect(id) }
        case .folder(let f): delegate?.sidebarToggleFolder(f.id)
        case .divider, .gap: break
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .divider: return page.today.isEmpty ? 12 : rows.first == .divider ? 26 : 38
        case .gap: return 10
        default: return style.rowHeight
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let v: NSView
        switch rows[row] {
        case .divider: v = tableView.makeView(withIdentifier: DividerCell.id, owner: nil) as? DividerCell ?? DividerCell()
        case .gap: return nil
        case .tab, .child: v = tableView.makeView(withIdentifier: TabCell.id, owner: nil) as? TabCell ?? TabCell()
        case .folder: v = tableView.makeView(withIdentifier: FolderCell.id, owner: nil) as? FolderCell ?? FolderCell()
        }
        configure(v, row: row)
        return v
    }

    /// Fills a cell for `rows[row]`; used for new cells and to update visible ones in place.
    private func configure(_ view: NSView, row: Int) {
        switch rows[row] {
        case .divider:
            guard let v = view as? DividerCell else { return }
            // Shown when there's something besides the tab you're on.
            v.configure(visible: !page.today.isEmpty, canClear: page.hasClearableTabs)
            v.onClear = { [weak self] in self?.delegate?.sidebarClearToday() }
        case .gap: break
        case .tab(let r, _), .child(let r, _):
            guard let v = view as? TabCell else { return }
            v.configure(r, selected: r.members.contains { $0 == page.selected }, style: style, tree: treeSlice(row), focused: page.selected)
            v.onClose = { [weak self] in self?.delegate?.sidebarClose(r.id) }
            v.onSeparate = r.split == nil ? nil : { [weak self] in self?.delegate?.sidebarSeparateSplit(r.id) }
            v.onHover = { [weak self, weak v] inside in
                guard let self, let v else { return }
                TabPreview.hover(inside && r.split == nil ? r.id : nil, from: v, title: r.title) { [weak self] in self?.delegate?.sidebarPreviewImage(for: $0) }
            }
        case .folder(let f):
            guard let v = view as? FolderCell else { return }
            v.configure(f, style: style)
            v.onRename = { [weak self] name in self?.delegate?.sidebarRenameFolder(f.id, to: name) }
            v.onClose = { [weak self] in self?.delegate?.sidebarCloseFolder(f.id) }
        }
    }

    private func treeSlice(_ row: Int) -> TreeSlice? {
        if case .tab(let r, .today) = rows[row] {
            // The trail's first tab keeps its icon; the line hangs below it.
            guard let run = page.trails.first(where: { $0.contains { $0.id == r.id } }),
                  let i = run.firstIndex(where: { $0.id == r.id }), i > 0 else { return nil }
            let line = page.theme.lineStops(dark: style.onDark)
            return TreeSlice(index: i - 1, count: run.count - 1, top: line[0], bottom: line[1])
        }
        guard case .child(_, let folder) = rows[row] else { return nil }
        let siblings = rows.indices.filter { if case .child(_, folder) = rows[$0] { true } else { false } }
        var group = false
        for case .folder(let f) in rows where f.id == folder { group = LineIcons.groupName(of: f) != nil }
        let line = page.theme.lineStops(dark: style.onDark)
        return TreeSlice(index: row - (siblings.first ?? row), count: siblings.count, top: line[0], bottom: line[1], faint: !group)
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    /// For a split row, the segment under the pointer; otherwise the row's tab.
    private func tabID(in r: SidebarState.Row, row: Int) -> TabID {
        guard r.split != nil, let event = NSApp.currentEvent,
              let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? TabCell else { return r.id }
        return cell.segment(at: cell.convert(event.locationInWindow, from: nil)) ?? r.id
    }

    private var draggedTab: TabID?
    /// The theme's own hue, a step deeper on the white card so the rings show.
    private var rippleInk: NSColor {
        let c = page.theme.lineStops(dark: style.onDark)[0], k = style.onDark ? 1 : 0.85
        return NSColor(srgbRed: c.r * k, green: c.g * k, blue: c.b * k, alpha: 1)
    }

    /// A dropped tab sends a ripple out from where it landed; in a closed folder, the folder does.
    private func rippleAfterDrop(_ id: TabID, folder: UUID? = nil) {
        // Next turn of the run loop: the move has redrawn the rows by then.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let tab = rows.firstIndex { if case .tab(let r, _) = $0 { r.members.contains(id) } else if case .child(let r, _) = $0 { r.members.contains(id) } else { false } }
            if let folder, let f = rows.firstIndex(where: { if case .folder(let x) = $0 { x.id == folder } else { false } }) {
                (table.view(atColumn: 0, row: f, makeIfNecessary: false) as? FolderCell)?.received()
            }
            if let tab { (table.view(atColumn: 0, row: tab, makeIfNecessary: false) as? TabCell)?.ripple(from: nil, ink: rippleInk) }
        }
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let r: SidebarState.Row
        switch rows[row] {
        case .tab(let x, _), .child(let x, _): r = x
        default: return nil
        }
        let id = tabID(in: r, row: row)
        let url = r.split?.first { $0.id == id }?.url ?? r.url
        let item = NSPasteboardItem()
        item.setString(id.description, forType: .vaneTab)
        if let url { item.setString(url.absoluteString, forType: .string) }
        draggedTab = id
        return item
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        // A drop outside the window tears the tab off: don't fly the image back first.
        session.animatesToStartingPositionsOnCancelOrFail = false
        guard let id = draggedTab else { return }
        if let row = rowIndexes.first, let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? TabCell {
            let ink = rippleInk
            cell.ripple(from: cell.window?.convertPoint(fromScreen: screenPoint), ink: ink)
            cell.rippleDragImage(session, from: screenPoint, ink: ink)
        }
        delegate?.sidebarTabDragBegan(id)
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard let id = draggedTab else { return }
        draggedTab = nil
        delegate?.sidebarTabDragEnded(id, at: screenPoint, accepted: !operation.isEmpty)
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        guard info.draggingPasteboard.string(forType: .vaneTab) != nil else { return [] }
        // Onto a folder row: into the folder (the whole row highlights).
        if op == .on, rows.indices.contains(row), case .folder = rows[row] { return .move }
        tableView.setDropRow(row, dropOperation: .above)
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard let raw = info.draggingPasteboard.string(forType: .vaneTab), let uuid = UUID(uuidString: raw) else { return false }
        let id = TabID(uuid)
        var landedIn: UUID?
        defer { rippleAfterDrop(id, folder: landedIn) }
        if dropOperation == .on, rows.indices.contains(row), case .folder(let f) = rows[row] {
            landedIn = f.id
            delegate?.sidebarMoveTab(id, toFolder: f.id, index: nil)
            return true
        }
        // Between a folder's children: into that folder at that spot.
        if rows.indices.contains(row), case .child(_, let folder) = rows[row] {
            let firstChild = rows.firstIndex { if case .child(_, let f) = $0 { return f == folder }; return false } ?? row
            delegate?.sidebarMoveTab(id, toFolder: folder, index: row - firstChild)
            return true
        }
        // Just under the last tab of an open group: at its end.
        if rows.indices.contains(row), case .gap = rows[row], row > 0, case .child(_, let folder) = rows[row - 1] {
            delegate?.sidebarMoveTab(id, toFolder: folder, index: nil)
            return true
        }
        // Rows above the divider are pinned; below it are today's.
        let dividerRow = rows.firstIndex(of: .divider) ?? 0
        if row <= dividerRow {
            let entries = rows[..<row].filter { switch $0 { case .tab, .folder: true; default: false } }
            delegate?.sidebarMove(id, to: .pinned, index: entries.count)
        } else {
            // The list closes up where the tab leaves, so a move down lands one row higher.
            let from = rows.firstIndex { if case .tab(let r, .today) = $0 { r.id == id } else { false } } ?? row
            delegate?.sidebarMove(id, to: .today, index: row - dividerRow - 1 - (from < row ? 1 : 0))
        }
        return true
    }
}

extension NSPasteboard.PasteboardType {
    static let vaneTab = NSPasteboard.PasteboardType("app.vane.tab")
}

/// Table that asks for a context menu per row.
final class SidebarTableView: NSTableView {
    var menuProvider: ((Int) -> NSMenu?)?
    // Rows are never selected, and by default a table refuses focus for text fields
    // in unselected rows, which ended a folder rename as soon as it began.
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        if let field = responder as? NSTextField, field.isEditable { return true }
        return super.validateProposedFirstResponder(responder, for: event)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        return menuProvider?(row)
    }
}

// MARK: - Cells

/// One row's piece of the line beside an open group's tabs, or beside a trail.
struct TreeSlice: Equatable {
    var index: Int, count: Int
    var top: ThemeColor, bottom: ThemeColor
    /// The user's own folders get a faint line; groups that built up by themselves get the colour.
    var faint = false

    func color(at row: Int) -> NSColor {
        if faint { return NSColor.secondaryLabelColor.withAlphaComponent(0.25) }
        let t = CGFloat(row) / CGFloat(max(count, 1))
        return NSColor(srgbRed: top.r + (bottom.r - top.r) * t, green: top.g + (bottom.g - top.g) * t, blue: top.b + (bottom.b - top.b) * t, alpha: 1)
    }
}

final class TabCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("TabCell")
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    private let audio = NSImageView()
    /// Audio + close; hidden views take no room, so titles use the whole row until hover.
    private let trailingItems = NSStackView()
    private let background = NSView()
    private var tracking: NSTrackingArea?
    private var currentURL: URL?
    private var selected = false
    private var style = SidebarStyle()
    var onClose: (() -> Void)?
    /// Split view: one segment per pane instead of the icon and title.
    private let segments = NSStackView()
    private var segmentViews: [SplitSegmentView] = []
    private var isSplitRow = false
    private let treeLine = CAGradientLayer()
    private var tree: TreeSlice?

    init() {
        super.init(frame: .zero)
        identifier = TabCell.id
        wantsLayer = true
        layer?.masksToBounds = false
        treeLine.cornerRadius = 1
        treeLine.isHidden = true
        treeLine.actions = ["bounds": NSNull(), "position": NSNull(), "colors": NSNull(), "hidden": NSNull()]
        layer?.addSublayer(treeLine)
        segments.orientation = .horizontal
        segments.distribution = .fillEqually
        segments.spacing = 2
        segments.isHidden = true
        background.wantsLayer = true
        background.layer?.cornerRadius = Tokens.Radius.tabRow
        background.layer?.cornerCurve = .continuous
        label.lineBreakMode = .byTruncatingTail
        label.cell?.truncatesLastVisibleLine = true
        icon.imageScaling = .scaleProportionallyUpOrDown
        audio.image = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: "Playing audio")
        audio.contentTintColor = Tokens.secondaryInk
        audio.symbolConfiguration = .init(pointSize: 10, weight: .medium)
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Tab")
        closeButton.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        closeButton.isBordered = false
        closeButton.contentTintColor = Tokens.secondaryInk
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.isHidden = true
        trailingItems.orientation = .horizontal
        trailingItems.spacing = 4
        trailingItems.detachesHiddenViews = true
        trailingItems.addArrangedSubview(audio)
        trailingItems.addArrangedSubview(closeButton)
        for v in [background, icon, label, trailingItems, segments] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            segments.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 3),
            segments.trailingAnchor.constraint(equalTo: trailingItems.leadingAnchor, constant: -2),
            segments.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            segments.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
        ])
        NSLayoutConstraint.activate([
            background.trailingAnchor.constraint(equalTo: trailingAnchor),
            background.topAnchor.constraint(equalTo: topAnchor),
            background.bottomAnchor.constraint(equalTo: bottomAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: Tokens.Size.favicon),
            icon.heightAnchor.constraint(equalToConstant: Tokens.Size.favicon),
            icon.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 12),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingItems.leadingAnchor, constant: -4),
            trailingItems.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            trailingItems.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
        ])
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rowLeading = background.leadingAnchor.constraint(equalTo: leadingAnchor)
        labelLeading = label.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 40)
        NSLayoutConstraint.activate([rowLeading, labelLeading])
    }

    required init?(coder: NSCoder) { fatalError() }

    private var rowLeading: NSLayoutConstraint!, labelLeading: NSLayoutConstraint!
    /// The pointer is over the row; a reconfigure (title or loading change) keeps the hover look.
    private var hovering = false

    func configure(_ row: SidebarState.Row, selected: Bool, style: SidebarStyle, tree: TreeSlice? = nil, focused: TabID? = nil) {
        // In a group the line stands in for the icons: title only, set in from the header.
        self.tree = tree
        rowLeading.constant = tree == nil ? 0 : 30
        labelLeading.constant = tree == nil ? 40 : 10
        treeLine.isHidden = tree == nil
        needsLayout = true
        configureSplit(row, selected: selected, style: style, focused: focused)
        let picked = selected && !self.selected && shownID == row.id && window != nil
        shownID = row.id
        self.selected = selected
        self.style = style
        label.stringValue = row.title
        label.textColor = selected ? .labelColor : Tokens.secondaryInk
        label.font = .systemFont(ofSize: style.fontSize, weight: selected ? .medium : .regular)
        background.layer?.backgroundColor = selected ? style.selectionFill.cgColor
            : hovering ? style.hoverFill.cgColor : NSColor.clear.cgColor
        Tokens.Elevation.apply(Tokens.Elevation.row, to: background.layer, visible: selected)
        if picked { Motion.fadeIn(background, from: 0.3); Motion.pop(background, from: 0.965); Motion.pop(icon, from: 0.8, damping: 0.5) }
        // Sleeping: a quieter icon, but the row itself (hover, close) stays crisp.
        alphaValue = 1
        icon.alphaValue = row.sleeping && !selected ? 0.5 : 1
        audio.isHidden = !row.playing
        toolTip = row.sleeping ? "\(row.title) — sleeping" : row.title
        setAccessibilityLabel([row.title, row.playing ? "playing audio" : nil, row.sleeping ? "sleeping" : nil].compactMap { $0 }.joined(separator: ", "))
        setAccessibilitySelected(selected)
        // VoiceOver can't reach the hover-only close button; offer it as an action on the row.
        setAccessibilityCustomActions([NSAccessibilityCustomAction(name: isSplitRow ? "Separate Split View" : "Close Tab") { [weak self] in
            guard let self else { return false }
            if self.isSplitRow { self.onSeparate?() } else { self.onClose?() }
            return true
        }])
        currentURL = row.url
        setIcon(Favicons.shared.cached(for: row.url) ?? Favicons.placeholder())
        if Favicons.shared.cached(for: row.url) == nil {
            let url = row.url
            Favicons.shared.load(for: url) { [weak self] image in
                guard let self, self.currentURL == url, let image else { return }
                self.setIcon(image)
            }
        }
        closeButton.isHidden = !hovering
        closeButton.image = NSImage(systemSymbolName: isSplitRow ? "rectangle.split.2x1" : "xmark",
                                    accessibilityDescription: isSplitRow ? "Separate Split View" : "Close Tab")
        closeButton.toolTip = isSplitRow ? "Separate Split View" : nil
        if isSplitRow {
            let titles = row.split?.map(\.title).joined(separator: " | ") ?? row.title
            toolTip = "Split View: \(titles)"
            setAccessibilityLabel("Split View: \(titles)")
            alphaValue = 1
        }
    }

    private func configureSplit(_ row: SidebarState.Row, selected: Bool, style: SidebarStyle, focused: TabID?) {
        let peers = row.split ?? []
        isSplitRow = !peers.isEmpty
        segments.isHidden = !isSplitRow
        icon.isHidden = isSplitRow || tree != nil
        label.isHidden = isSplitRow
        guard isSplitRow else { return }
        while segmentViews.count < peers.count {
            let v = SplitSegmentView()
            segmentViews.append(v)
            segments.addArrangedSubview(v)
        }
        while segmentViews.count > peers.count { segmentViews.removeLast().removeFromSuperview() }
        let focusedIndex = selected ? peers.firstIndex { $0.id == focused } : nil
        for (i, (v, peer)) in zip(segmentViews, peers).enumerated() {
            v.configure(peer, focused: i == focusedIndex, style: style)
        }
    }

    private var shownID: TabID?

    /// Rings spread through the row from a point in the window (its middle when nil).
    func ripple(from point: NSPoint?, ink: NSColor) {
        guard let layer = background.layer else { return }
        let p = point.map { background.convert($0, from: nil) } ?? NSPoint(x: background.bounds.midX, y: background.bounds.midY)
        Motion.ripple(in: layer, at: p, cornerRadius: Tokens.Radius.tabRow, ink: ink)
    }

    /// The tab being carried: a card with the ripple running through it.
    func rippleDragImage(_ session: NSDraggingSession, from screenPoint: NSPoint, ink: NSColor) {
        guard let window, let base = bitmap(of: background.frame) else { return }
        let size = background.bounds.size
        let onScreen = window.convertToScreen(background.convert(background.bounds, to: nil))
        let start = NSPoint(x: screenPoint.x - onScreen.minX, y: screenPoint.y - onScreen.minY)
        let card = style.onDark ? NSColor(white: 0.24, alpha: 0.96) : NSColor(white: 1, alpha: 0.96)
        let frames = Motion.rippleFrames(over: base, size: size, from: start, cornerRadius: Tokens.Radius.tabRow, ink: ink, card: card)
        // Plays once (0.75 s), then stops: a drag picture can't be animated by the window server.
        Task {
            for frame in frames {
                let image = NSImage(cgImage: frame, size: size)
                session.enumerateDraggingItems(options: [], for: nil, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, _ in
                    // Where the card is now; only its picture changes.
                    item.setDraggingFrame(NSRect(origin: item.draggingFrame.origin, size: size), contents: image)
                }
                try? await Task.sleep(for: .seconds(Motion.rippleLength / Double(frames.count)))
            }
        }
    }

    private func bitmap(of rect: NSRect) -> CGImage? {
        guard rect.width > 0, let rep = bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        cacheDisplay(in: rect, to: rep)
        return rep.cgImage
    }

    /// The pane's tab under `point` (in this cell), for split rows.
    func segment(at point: NSPoint) -> TabID? {
        guard isSplitRow else { return nil }
        return segmentViews.first { $0.frame.insetBy(dx: -1, dy: -3).contains(segments.convert(point, from: self)) }?.tabID
    }

    private var iconPlate = false
    /// Dark favicons (GitHub, X…) vanish on dark themes: give them a light plate.
    private func setIcon(_ image: NSImage) {
        // Same image and plate: skip (setting an image view's image dirties layout every time).
        let (shown, plate) = style.onDark ? Favicons.onDark(image) : (image, false)
        if icon.image === shown, iconPlate == plate { return }
        iconPlate = plate
        icon.image = shown
        icon.contentTintColor = nil
        icon.wantsLayer = true
        icon.layer?.backgroundColor = plate ? NSColor.white.withAlphaComponent(0.88).cgColor : nil
        icon.layer?.cornerRadius = 3.5
    }

    override func layout() {
        super.layout()
        guard let tree else { return }
        // Runs through the gap to the next row; stops a little short at both ends of the group.
        let top: CGFloat = tree.index == 0 ? 3 : -1, bottom: CGFloat = tree.index == tree.count - 1 ? 10 : -1
        // Round only where the line really starts and ends, or every row shows a seam.
        var ends: CACornerMask = []
        if tree.index == 0 { ends.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
        if tree.index == tree.count - 1 { ends.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
        treeLine.maskedCorners = ends
        treeLine.frame = NSRect(x: 19, y: bottom, width: 2, height: bounds.height - top - bottom)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            treeLine.colors = [tree.color(at: tree.index + 1).cgColor, tree.color(at: tree.index).cgColor]
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    var onHover: ((Bool) -> Void)?
    override func mouseEntered(with event: NSEvent) {
        onHover?(true)
        hovering = true
        closeButton.isHidden = (isSplitRow ? onSeparate : onClose) == nil
        if !selected { background.layer?.backgroundColor = style.hoverFill.cgColor }
    }
    override func mouseExited(with event: NSEvent) {
        onHover?(false)
        hovering = false
        closeButton.isHidden = true
        if !selected { background.layer?.backgroundColor = NSColor.clear.cgColor }
    }
    override func otherMouseUp(with event: NSEvent) { if event.buttonNumber == 2 { onClose?() } }
    var onSeparate: (() -> Void)?
    @objc private func closeClicked() { if isSplitRow { onSeparate?() } else { onClose?() } }
}

/// A group or folder heading: a line icon and its name, editable in place. The user's
/// own folders also get a chevron.
final class FolderCell: NSTableCellView, NSTextFieldDelegate {
    static let id = NSUserInterfaceItemIdentifier("FolderCell")
    private let glyph = NSImageView()
    private let name = NSTextField(string: "")
    private let chevron = NSImageView()
    private let closeButton = NSButton()
    var onRename: ((String) -> Void)?
    var onClose: (() -> Void)?
    private var originalName = ""
    private var isUserFolder = false
    private var expanded: Bool?
    private var hovering = false { didSet { showTrailing() } }

    init() {
        super.init(frame: .zero)
        identifier = FolderCell.id
        glyph.contentTintColor = .labelColor
        glyph.imageScaling = .scaleProportionallyDown
        name.isBordered = false
        name.drawsBackground = false
        name.isEditable = false
        name.isSelectable = false
        name.focusRingType = .none
        name.lineBreakMode = .byTruncatingTail
        name.delegate = self
        name.cell?.usesSingleLineMode = true
        chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
        chevron.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        chevron.contentTintColor = Tokens.secondaryInk
        chevron.alphaValue = 0.7
        chevron.wantsLayer = true
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Group")
        closeButton.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        closeButton.isBordered = false
        closeButton.contentTintColor = Tokens.tertiaryInk
        closeButton.toolTip = "Close the group and its tabs (⇧⌘T reopens them)"
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        for v in [glyph, name, chevron, closeButton] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
            glyph.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
            glyph.widthAnchor.constraint(equalToConstant: 20),
            glyph.heightAnchor.constraint(equalToConstant: 20),
            name.leadingAnchor.constraint(equalTo: glyph.trailingAnchor, constant: 10),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            name.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -4),
            chevron.centerXAnchor.constraint(equalTo: closeButton.centerXAnchor),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: 16),
            chevron.heightAnchor.constraint(equalToConstant: 16),
        ])
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        showTrailing()
    }
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ f: FolderRow, style: SidebarStyle) {
        // A child tab's title or progress tick reconfigures this row; don't wipe a rename in progress.
        if name.currentEditor() == nil { name.stringValue = f.name }
        originalName = f.name
        name.font = .systemFont(ofSize: style.fontSize, weight: .medium)
        name.textColor = .labelColor
        isUserFolder = LineIcons.groupName(of: f) == nil
        glyph.image = LineIcons.icon(for: f)
        turnChevron(open: f.expanded)
        showTrailing()
        let tabs = f.children.count == 1 ? "1 tab" : "\(f.children.count) tabs"
        toolTip = "\(f.name), \(tabs)"
        setAccessibilityLabel("\(f.name) folder, \(tabs), \(f.expanded ? "expanded" : "collapsed")")
        setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "Close Group") { [weak self] in self?.onClose?(); return true }])
    }

    /// A tab was dropped in: the folder gives a small hop.
    func received() { Motion.pop(glyph, from: 1.35, damping: 0.4) }

    /// The picture changes and the turn is only an animation: AppKit resets a transform left on a view's layer.
    private func turnChevron(open: Bool) {
        let old = expanded
        expanded = open
        guard old != open else { return }
        chevron.image = NSImage(systemSymbolName: open ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
        guard old != nil, Motion.on else { return }
        let from = Motion.aboutCentre(CGSize(width: 16, height: 16), CATransform3DMakeRotation(open ? .pi / 2 : -.pi / 2, 0, 0, 1))
        chevron.layer?.add(Motion.spring("transform", from: from, to: CATransform3DIdentity), forKey: "turn")
    }

    private func showTrailing() {
        closeButton.isHidden = !hovering
        chevron.isHidden = hovering || !isUserFolder
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    func beginEditing() {
        name.isEditable = true
        name.isSelectable = true
        window?.makeFirstResponder(name)
        name.currentEditor()?.selectAll(nil)
    }

    @objc private func closeClicked() { onClose?() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        name.stringValue = originalName   // Esc cancels
        window?.makeFirstResponder(nil)
        return true
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard name.isEditable else { return }
        name.isEditable = false
        name.isSelectable = false
        let text = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { name.stringValue = originalName; return }
        if text != originalName { onRename?(text) }
    }
}

/// "Today" over the loose tabs, with Clear at the other end.
final class DividerCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("DividerCell")
    private let label = NSTextField(labelWithString: "Today")
    private let clear = NSButton(title: "Clear", target: nil, action: nil)
    var onClear: (() -> Void)?
    func configure(visible: Bool, canClear: Bool) {
        label.isHidden = !visible
        clear.isHidden = !visible || !canClear
    }
    init() {
        super.init(frame: .zero)
        identifier = DividerCell.id
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = Tokens.secondaryInk
        clear.isBordered = false
        clear.font = .systemFont(ofSize: 12)
        clear.contentTintColor = Tokens.secondaryInk
        clear.target = self
        clear.action = #selector(clearClicked)
        clear.toolTip = "Close every open tab in this space, groups included (undo with ⇧⌘T)"
        clear.setAccessibilityLabel("Clear today's tabs")
        for v in [label, clear] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            clear.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            clear.firstBaselineAnchor.constraint(equalTo: label.firstBaselineAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func clearClicked() { onClear?() }
}

/// The address: just the site's name at rest. Site settings and reload appear on
/// hover; an insecure page keeps its warning.
final class URLPill: NSView {
    var onClick: (() -> Void)?
    var onShieldClick: (() -> Void)?
    var onReader: (() -> Void)?
    var onReload: (() -> Void)?
    private lazy var readerButton = button("book", "Reader (⇧⌘R)", #selector(readerClicked))
    private lazy var shield = button("shield", "Site settings", #selector(shieldClicked))
    private lazy var reload = button("arrow.clockwise", "Reload (⌘R)", #selector(reloadClicked))
    private let host = NSTextField(labelWithString: "")
    private let accessories = NSStackView()
    private var readerAvailable = false
    private var hovering = false { didSet { showButtons() } }

    private struct Shown: Equatable { var host = "", secure = true, blocker = false, loading = false, style = SidebarStyle() }
    private var shown = Shown()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Tokens.Radius.tile
        layer?.cornerCurve = .continuous
        host.font = .systemFont(ofSize: 13)
        host.lineBreakMode = .byTruncatingMiddle
        host.textColor = Tokens.secondaryInk
        accessories.orientation = .horizontal
        accessories.spacing = 2
        for v in [host, accessories] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        host.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            host.trailingAnchor.constraint(lessThanOrEqualTo: accessories.leadingAnchor, constant: -6),
            host.centerYAnchor.constraint(equalTo: centerYAnchor),
            accessories.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            accessories.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Address. Click to search or enter a URL.")
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: "Site settings") { [weak self] in self?.shieldClicked(); return true },
            NSAccessibilityCustomAction(name: "Reload") { [weak self] in self?.reloadClicked(); return true },
        ])
        toolTip = "Search or enter address (⌘L)"
        setAccessories([])
        showButtons()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func button(_ symbol: String, _ tip: String, _ action: Selector) -> NSButton {
        let b = PressButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage(), target: self, action: action)
        b.isBordered = false
        b.symbolConfiguration = .init(pointSize: 12, weight: .regular)
        b.contentTintColor = Tokens.secondaryInk
        b.toolTip = tip
        b.widthAnchor.constraint(equalToConstant: 20).isActive = true
        b.heightAnchor.constraint(equalToConstant: 24).isActive = true
        return b
    }
    @objc private func readerClicked() { onReader?() }
    @objc private func shieldClicked() { if !shown.host.isEmpty { onShieldClick?() } }
    @objc private func reloadClicked() { if !shown.loading { Motion.spin(reload, by: -2 * .pi) }; onReload?() }
    func setReaderAvailable(_ on: Bool) { readerAvailable = on; showButtons() }

    private var insecure: Bool { !shown.secure && !shown.host.isEmpty }
    private func showButtons() {
        readerButton.isHidden = !readerAvailable
        shield.isHidden = !(insecure || hovering && !shown.host.isEmpty)
        reload.isHidden = onReload == nil || !hovering || shown.host.isEmpty
    }

    func update(host text: String, secure: Bool, blocker: Bool, loading: Bool, style: SidebarStyle) {
        let new = Shown(host: text, secure: secure, blocker: blocker, loading: loading, style: style)
        guard new != shown || host.stringValue.isEmpty else { return }
        shown = new
        let name = text.isEmpty ? "Search or enter address" : text
        if host.stringValue != name { Motion.crossfade(host) }
        host.stringValue = name
        let symbol = insecure ? "exclamationmark.shield" : (blocker ? "checkmark.shield" : "shield")
        shield.image = NSImage(systemSymbolName: symbol, accessibilityDescription: insecure ? "Not secure" : "Secure")
        shield.contentTintColor = insecure ? .systemOrange : Tokens.secondaryInk
        shield.toolTip = insecure ? "Not secure. Site settings" : "Site settings"
        reload.image = NSImage(systemSymbolName: loading ? "xmark" : "arrow.clockwise", accessibilityDescription: loading ? "Stop" : "Reload")
        reload.toolTip = loading ? "Stop" : "Reload (⌘R)"
        showButtons()
        needsDisplay = true
    }

    /// Same buttons in the same order stay put (moving an anchor view closes
    /// any popover shown from it).
    func setAccessories(_ views: [NSView]) {
        let views = [readerButton] + views + [shield, reload]
        if accessories.arrangedSubviews.count == views.count,
           zip(accessories.arrangedSubviews, views).allSatisfy({ $0 === $1 }) { return }
        accessories.arrangedSubviews.forEach { $0.removeFromSuperview() }
        views.forEach(accessories.addArrangedSubview)
    }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = shown.style.pillFill.cgColor
        layer?.borderColor = shown.style.hairline.cgColor
        layer?.borderWidth = 0.5
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {
        // Clicks between the buttons don't open the palette.
        let p = convert(event.locationInWindow, from: nil)
        if accessories.frame.contains(p), accessories.arrangedSubviews.contains(where: { !$0.isHidden }) { return }
        onClick?()
    }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
    override func resetCursorRects() {
        var r = bounds
        if accessories.frame.width > 0 { r.size.width = accessories.frame.minX }
        addCursorRect(r, cursor: .iBeam)
    }
}

final class FavoriteTile: NSView {
    var onClick: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?
    private let selected: Bool
    private let style: SidebarStyle

    init(row: SidebarState.Row, selected: Bool, style: SidebarStyle) {
        self.selected = selected
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Tokens.Radius.tile
        layer?.cornerCurve = .continuous
        let icon = NSImageView()
        icon.wantsLayer = true
        icon.layer?.cornerRadius = 4
        let setIcon: (NSImage) -> Void = { image in
            let (shown, plate) = style.onDark ? Favicons.onDark(image) : (image, false)
            icon.image = shown
            icon.layer?.backgroundColor = plate ? NSColor.white.withAlphaComponent(0.88).cgColor : nil
        }
        setIcon(Favicons.shared.cached(for: row.url) ?? Favicons.placeholder())
        Favicons.shared.load(for: row.url) { image in if let image { setIcon(image) } }
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        // A dot under a favorite that's loaded and live (playing media: accent).
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 2
        dot.layer?.backgroundColor = (row.playing ? NSColor.labelColor : NSColor.secondaryLabelColor).cgColor
        dot.isHidden = row.sleeping && !row.playing
        dot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dot)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Tokens.Size.favoriteTile),
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -1),
            icon.widthAnchor.constraint(equalToConstant: 20),
            icon.heightAnchor.constraint(equalToConstant: 20),
            dot.centerXAnchor.constraint(equalTo: centerXAnchor),
            dot.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            dot.widthAnchor.constraint(equalToConstant: 4),
            dot.heightAnchor.constraint(equalToConstant: 4),
        ])
        toolTip = row.title
        setAccessibilityRole(.button)
        setAccessibilityLabel(row.title)
        alphaValue = row.sleeping && !selected ? 0.75 : 1
    }

    required init?(coder: NSCoder) { fatalError() }

    private var hovering = false { didSet { needsDisplay = true } }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        // Bare icons at rest (twelve filled cards read as clutter); a wash on hover, pastel when selected.
        layer?.backgroundColor = (selected ? style.selectionFill : hovering ? style.hoverFill : .clear).cgColor
        Tokens.Elevation.apply(Tokens.Elevation.row, to: layer, visible: selected)
        let edge = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        layer?.borderColor = style.hairline.cgColor
        layer?.borderWidth = edge ? 0.5 : 0
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func mouseDown(with event: NSEvent) { Motion.pop(self, from: 0.86, damping: 0.45); onClick?() }
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
}

// MARK: - Swipe plumbing

/// Claims horizontal two-finger swipes that begin over the sidebar.
final class SwipeHostView: NSView {
    // Anything dragged over the sidebar can go on the shelf.
    weak var shelf: ShelfView?
    var takesDrops = false {
        didSet {
            guard takesDrops != oldValue else { return }
            if takesDrops { registerForDraggedTypes(ShelfDrop.types) } else { unregisterDraggedTypes() }
        }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { shelf?.dragEntered(sender) ?? [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { shelf?.dragEntered(sender) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { shelf?.dragLeft() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { shelf?.drop(sender) ?? false }

    var onSwipeBegan: ((NSEvent) -> Bool)?
    override func scrollWheel(with event: NSEvent) {
        if SwipeHostView.claims(event), onSwipeBegan?(event) == true { return }
        super.scrollWheel(with: event)
    }

    /// A trackpad swipe start, or a sideways tick from a mouse's horizontal
    /// wheel (or Shift + wheel), which arrives with no gesture phase.
    static func claims(_ e: NSEvent) -> Bool { isSwipeStart(e) || isWheelSideways(e) }

    static func isWheelSideways(_ e: NSEvent) -> Bool {
        e.phase == [] && e.momentumPhase == []
            && e.scrollingDeltaX != 0
            && abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) * 1.5
    }

    static func isSwipeStart(_ e: NSEvent) -> Bool {
        e.phase == .began && e.hasPreciseScrollingDeltas
            && abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) * 1.5
            && NSEvent.isSwipeTrackingFromScrollEventsEnabled
    }
}

/// The tab list scrolls vertically but hands horizontal swipes to the space switcher.
final class SwipeAwareScrollView: NSScrollView {
    var onSwipeBegan: ((NSEvent) -> Bool)?
    override func scrollWheel(with event: NSEvent) {
        if SwipeHostView.claims(event), onSwipeBegan?(event) == true { return }
        super.scrollWheel(with: event)
    }
}

/// What's playing. A small row when the tabs need the space; big artwork above the
/// same row when there's room (the sidebar decides, see `fitPlayer`).
final class NowPlayingStrip: NSView {
    var onToggle: (() -> Void)?
    var onPiP: (() -> Void)?
    var onOpen: (() -> Void)?
    var onSeek: ((Double) -> Void)?
    /// Artwork arrives after the strip is shown; the sidebar re-checks the room then.
    var onArtworkLoaded: (() -> Void)?
    private(set) var isExpanded = false

    private let artBox = NSView()         // carries the shadow; `art` inside is clipped
    private let art = NSView()            // artwork, cropped to fill
    private let favicon = NSImageView()   // shown in the art tile until artwork loads
    private let title = NSTextField(labelWithString: "")
    private let host = NSTextField(labelWithString: "")
    private let track = ProgressTrack()
    private let play = NowPlayingStrip.control("pause.fill", "Pause")
    private let back = NowPlayingStrip.control("gobackward.15", "Back 15 Seconds")
    private let forward = NowPlayingStrip.control("goforward.15", "Forward 15 Seconds")
    private let pip = NowPlayingStrip.control("pip.enter", "Picture in Picture")
    private var lastArtwork: URL?
    private var artSize: NSSize?
    private var np: NowPlaying?
    private var style = SidebarStyle()
    private var ticker: Timer?
    private var hovering = false { didSet { showControls() } }
    private var showsProgress: Bool { isExpanded && (np?.duration ?? 0) > 0 }
    private var compact: [NSLayoutConstraint] = [], expanded: [NSLayoutConstraint] = []
    private var artHeightC: NSLayoutConstraint!

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        artBox.wantsLayer = true
        artBox.layer?.masksToBounds = false
        art.wantsLayer = true
        art.layer?.cornerCurve = .continuous
        art.layer?.masksToBounds = true
        art.layer?.contentsGravity = .resizeAspectFill
        favicon.imageScaling = .scaleProportionallyUpOrDown
        title.lineBreakMode = .byTruncatingTail
        title.font = .systemFont(ofSize: 13, weight: .medium)
        host.lineBreakMode = .byTruncatingTail
        host.font = .systemFont(ofSize: 12)
        host.textColor = Tokens.secondaryInk
        let text = NSStackView(views: [title, host])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1
        back.target = self; back.action = #selector(skipBack)
        play.target = self; play.action = #selector(toggle)
        forward.target = self; forward.action = #selector(skipForward)
        pip.target = self; pip.action = #selector(pipTapped)
        // Play sits last so it doesn't move when the others appear on hover.
        let controls = NSStackView(views: [pip, back, forward, play])
        controls.spacing = 2
        controls.setHuggingPriority(.defaultHigh, for: .horizontal)   // a short title must not leave them mid-row
        for v in [artBox, text, track, controls] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v)
        }
        art.translatesAutoresizingMaskIntoConstraints = false
        artBox.addSubview(art)
        favicon.translatesAutoresizingMaskIntoConstraints = false
        art.addSubview(favicon)
        artHeightC = artBox.heightAnchor.constraint(equalToConstant: 100)
        compact = [
            artBox.widthAnchor.constraint(equalToConstant: 34),
            artBox.heightAnchor.constraint(equalToConstant: 34),
            artBox.bottomAnchor.constraint(equalTo: bottomAnchor),
            text.leadingAnchor.constraint(equalTo: artBox.trailingAnchor, constant: 10),
            text.centerYAnchor.constraint(equalTo: artBox.centerYAnchor),
        ]
        expanded = [
            artHeightC,
            artBox.trailingAnchor.constraint(equalTo: trailingAnchor),
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            text.topAnchor.constraint(equalTo: artBox.bottomAnchor, constant: 12),
            track.topAnchor.constraint(equalTo: text.bottomAnchor, constant: 8),
            track.bottomAnchor.constraint(equalTo: bottomAnchor),
        ]
        NSLayoutConstraint.activate(compact + [
            artBox.topAnchor.constraint(equalTo: topAnchor),
            artBox.leadingAnchor.constraint(equalTo: leadingAnchor),
            art.topAnchor.constraint(equalTo: artBox.topAnchor), art.bottomAnchor.constraint(equalTo: artBox.bottomAnchor),
            art.leadingAnchor.constraint(equalTo: artBox.leadingAnchor), art.trailingAnchor.constraint(equalTo: artBox.trailingAnchor),
            favicon.widthAnchor.constraint(equalToConstant: 16),
            favicon.heightAnchor.constraint(equalTo: favicon.widthAnchor),
            favicon.centerXAnchor.constraint(equalTo: art.centerXAnchor),
            favicon.centerYAnchor.constraint(equalTo: art.centerYAnchor),
            controls.leadingAnchor.constraint(equalTo: text.trailingAnchor, constant: 6),
            controls.trailingAnchor.constraint(equalTo: trailingAnchor),
            controls.centerYAnchor.constraint(equalTo: text.centerYAnchor),
            controls.heightAnchor.constraint(equalToConstant: 24),
            track.heightAnchor.constraint(equalToConstant: 3),
            track.leadingAnchor.constraint(equalTo: leadingAnchor),
            track.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        for b in [back, play, forward, pip] { b.widthAnchor.constraint(equalToConstant: 22).isActive = true }
        for v in [text, title, host] as [NSView] { v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        setAccessibilityRole(.group)
        setAccessibilityLabel("Now playing")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        showControls()
        styleArt()
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func control(_ symbol: String, _ label: String) -> NSButton {
        let b = PressButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage(), target: nil, action: nil)
        b.isBordered = false
        b.bezelStyle = .accessoryBarAction
        b.imageScaling = .scaleNone
        b.contentTintColor = .labelColor
        b.symbolConfiguration = .init(pointSize: symbol == "pause.fill" ? 14 : 11, weight: .semibold)
        b.toolTip = label
        b.setAccessibilityLabel(label)
        return b
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    /// Skip and picture in picture wait for the pointer; VoiceOver gets them as actions.
    private func showControls() {
        let video = np?.hasVideo == true
        back.isHidden = !hovering
        forward.isHidden = !hovering
        pip.isHidden = !hovering || !video
        var actions = [
            NSAccessibilityCustomAction(name: "Back 15 Seconds") { [weak self] in self?.skipBack(); return true },
            NSAccessibilityCustomAction(name: "Forward 15 Seconds") { [weak self] in self?.skipForward(); return true },
        ]
        if video { actions.append(NSAccessibilityCustomAction(name: "Picture in Picture") { [weak self] in self?.pipTapped(); return true }) }
        setAccessibilityCustomActions(actions)
    }

    // MARK: Size

    /// Square for music, 16:9 for video; 0 when there's no artwork to show.
    func artHeight(forWidth width: CGFloat) -> CGFloat {
        guard let artSize, width > 0 else { return 0 }
        let wide = np?.hasVideo == true || artSize.width > artSize.height * 1.2
        return (wide ? width * 9 / 16 : width).rounded()
    }

    /// Call inside an animation group; the caller lays out.
    func setExpanded(_ on: Bool) {
        isExpanded = on
        artHeightC.constant = artHeight(forWidth: bounds.width)
        NSLayoutConstraint.deactivate(on ? compact : expanded)
        NSLayoutConstraint.activate(on ? expanded : compact)
        styleArt()
        tick()
        updateTicker()
    }

    private func styleArt() {
        art.layer?.cornerRadius = isExpanded ? Tokens.Radius.contentCard : 7
        track.isHidden = !showsProgress
        Tokens.Elevation.apply(Tokens.Elevation.art, to: artBox.layer, visible: isExpanded)
    }

    override func layout() {
        super.layout()
        if isExpanded { artHeightC.constant = artHeight(forWidth: bounds.width) }   // the sidebar was resized
    }

    // MARK: Content

    func update(_ np: NowPlaying, style: SidebarStyle) {
        self.np = np
        self.style = style
        if np.artwork == nil, artSize != nil {
            artSize = nil
            art.layer?.contents = nil
            onArtworkLoaded?()
        }
        if title.stringValue != np.title { Motion.crossfade(title) }
        title.stringValue = np.title
        host.stringValue = np.artist.isEmpty ? (np.url?.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? "") : np.artist
        favicon.image = Favicons.shared.cached(for: np.url) ?? Favicons.placeholder()
        favicon.isHidden = artSize != nil
        if let url = np.artwork, url != lastArtwork {
            Artwork.load(url) { [weak self] image in
                guard let self, let image, self.lastArtwork == url else { return }
                self.artSize = image.size
                Motion.crossfade(self.art, duration: 0.35)
                self.art.layer?.contents = image
                self.favicon.isHidden = true
                self.needsLayout = true
                self.onArtworkLoaded?()
            }
        }
        lastArtwork = np.artwork
        play.image = NSImage(systemSymbolName: np.playing ? "pause.fill" : "play.fill", accessibilityDescription: np.playing ? "Pause" : "Play")
        play.toolTip = np.playing ? "Pause" : "Play"
        play.setAccessibilityLabel(play.toolTip)
        showControls()
        track.isHidden = !showsProgress
        tick()
        updateTicker()
        needsDisplay = true
    }

    private func tick() {
        guard let np, np.duration > 0 else { return }
        track.fraction = np.position() / np.duration
    }

    /// A one-second tick only while something plays and the bar is on screen.
    private func updateTicker() {
        let wanted = np?.playing == true && showsProgress && window != nil && !isHidden
        if wanted, ticker == nil {
            ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            ticker?.tolerance = 0.2
        } else if !wanted {
            ticker?.invalidate(); ticker = nil
        }
    }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateTicker() }
    override func viewDidHide() { super.viewDidHide(); updateTicker() }
    override func viewDidUnhide() { super.viewDidUnhide(); tick(); updateTicker() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        art.layer?.backgroundColor = style.tileFill.cgColor
        track.trackColor = NSColor.labelColor.withAlphaComponent(0.14)
        track.fillColor = NSColor.labelColor.withAlphaComponent(0.7)
    }

    override func mouseDown(with event: NSEvent) { onOpen?() }
    @objc private func toggle() { Motion.pop(play, from: 0.7, damping: 0.45); onToggle?() }
    @objc private func pipTapped() { onPiP?() }
    @objc private func skipBack() { onSeek?(-15) }
    @objc private func skipForward() { onSeek?(15) }
}

/// A thin rounded bar filled to `fraction`.
final class ProgressTrack: NSView {
    private let fill = CALayer()
    var fraction: Double = 0 { didSet { needsLayout = true } }
    var trackColor: NSColor = .tertiaryLabelColor { didSet { layer?.backgroundColor = trackColor.cgColor } }
    var fillColor: NSColor = .labelColor { didSet { fill.backgroundColor = fillColor.cgColor } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(fill)
        setAccessibilityRole(.progressIndicator)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        fill.cornerRadius = bounds.height / 2
        CATransaction.begin(); CATransaction.setDisableActions(true)
        fill.frame = CGRect(x: 0, y: 0, width: bounds.width * min(max(fraction, 0), 1), height: bounds.height)
        CATransaction.commit()
        setAccessibilityValue(fraction)
    }
}

/// Shows a menu on right-click or Control-click; clicks pass through to children.
final class MenuHostView: NSView {
    var menuProvider: (() -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
}

/// Album art for the now-playing strip: fetched without cookies, cached in memory.
@MainActor
enum Artwork {
    private static var cache: [URL: NSImage] = [:]
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.timeoutIntervalForRequest = 8
        return URLSession(configuration: c)
    }()

    static func load(_ url: URL, completion: @escaping @MainActor (NSImage?) -> Void) {
        if let image = cache[url] { return completion(image) }
        let session = self.session
        Task { @MainActor in
            let data = try? await session.data(from: url).0
            let image = data.flatMap { NSImage(data: $0) }
            if let image { cache[url] = image; if cache.count > 32 { cache.removeAll() } }
            completion(image)
        }
    }
}


/// One pane of a split row: favicon and title; the focused pane's segment is lifted.
final class SplitSegmentView: NSView {
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private(set) var tabID: TabID?
    private var url: URL?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Tokens.Radius.tabRow - 3
        layer?.cornerCurve = .continuous
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        icon.imageScaling = .scaleProportionallyUpOrDown
        for v in [icon, label] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: Tokens.Size.favicon),
            icon.heightAnchor.constraint(equalToConstant: Tokens.Size.favicon),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ row: SidebarState.Row, focused: Bool, style: SidebarStyle) {
        tabID = row.id
        label.stringValue = row.title
        label.font = .systemFont(ofSize: style.fontSize - 0.5, weight: focused ? .medium : .regular)
        label.textColor = .labelColor
        layer?.backgroundColor = focused ? NSColor.white.withAlphaComponent(style.onDark ? 0.16 : 0.85).cgColor : NSColor.clear.cgColor
        layer?.shadowOpacity = focused && !style.onDark ? 0.10 : 0
        layer?.shadowRadius = 1.5
        layer?.shadowOffset = CGSize(width: 0, height: -0.5)
        alphaValue = row.sleeping && !focused ? 0.7 : 1
        url = row.url
        icon.image = Favicons.shared.cached(for: row.url) ?? Favicons.placeholder()
        if Favicons.shared.cached(for: row.url) == nil {
            let u = row.url
            Favicons.shared.load(for: u) { [weak self] image in
                guard let self, self.url == u, let image else { return }
                self.icon.image = image
            }
        }
    }
}

public extension NSImage {
    /// A space's icon: an SF Symbol name, or an emoji (Arc spaces often use
    /// one) drawn as a full-colour image of the same optical size.
    /// SF Symbol names older spaces were given, drawn as emoji like the rest.
    private static let symbolEmoji = [
        "house": "🏠", "briefcase": "💼", "flask": "🧪", "book.closed": "📕", "paintpalette": "🎨",
        "gamecontroller": "🎮", "music.note": "🎵", "airplane": "✈️", "leaf": "🌱", "graduationcap": "🎓",
        "cart": "🛒", "heart": "❤️", "eye.slash": "🕶️",
    ]

    /// The icon as emoji text, or nil when it is an SF Symbol with no emoji twin.
    static func spaceEmoji(_ name: String) -> String? {
        let name = symbolEmoji[name] ?? name
        return name.isEmpty || name.unicodeScalars.allSatisfy(\.isASCII) ? nil : name
    }

    static func spaceIcon(_ name: String, pointSize: CGFloat) -> NSImage? {
        let name = spaceEmoji(name) ?? name
        if spaceEmoji(name) == nil, let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil) { return symbol }
        guard !name.isEmpty else { return nil }
        let font = NSFont.systemFont(ofSize: pointSize)
        let text = NSAttributedString(string: name, attributes: [.font: font])
        let size = text.size()
        let image = NSImage(size: NSSize(width: ceil(size.width), height: ceil(size.height)), flipped: false) { rect in
            text.draw(in: rect)
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = name
        return image
    }
}

/// Hover a background tab for a moment to see its last picture. Uses the snapshot the
/// tab already keeps for waking, so it costs no extra memory.
@MainActor
enum TabPreview {
    private static var popover: NSPopover?
    private static var pending: DispatchWorkItem?
    private static var watchdog: Timer?

    static func hover(_ id: TabID?, from view: NSView, title: String, image: @escaping (TabID) -> NSImage?) {
        pending?.cancel()
        watchdog?.invalidate()
        watchdog = nil
        popover?.close()
        popover = nil
        guard let id else { return }
        let work = DispatchWorkItem { [weak view] in
            guard let view, view.window != nil, let img = image(id), img.size.width > 0 else { return }
            let width: CGFloat = 240
            let size = NSSize(width: width, height: (width * img.size.height / img.size.width).rounded())
            let imageView = NSImageView(frame: NSRect(origin: .zero, size: size))
            imageView.image = img
            imageView.imageScaling = .scaleProportionallyUpOrDown
            imageView.setAccessibilityLabel("Preview of \(title)")
            let vc = NSViewController()
            vc.view = imageView
            let p = NSPopover()
            p.contentViewController = vc
            p.contentSize = size
            p.behavior = .applicationDefined
            p.animates = !Tokens.Motion.reduceMotion
            p.show(relativeTo: view.bounds, of: view, preferredEdge: .maxX)
            popover = p
            // The row's mouse-exit can be lost (row reloaded or scrolled away, app switched): close once the pointer is off it.
            watchdog = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak view] _ in
                MainActor.assumeIsolated {
                    guard let view, let window = view.window, window.isVisible, NSApp.isActive,
                          window.convertToScreen(view.convert(view.bounds, to: nil)).contains(NSEvent.mouseLocation)
                    else { hover(nil, from: NSView(), title: "") { _ in nil }; return }
                }
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
    }
}
