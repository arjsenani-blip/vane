import AppKit
import WebKit
import BrowserCore
import BrowserImport
import Credentials
import Persistence
import WebEngine

/// What the user ticked in the import sheet.
struct BrowserImportChoices: Sendable {
    var spaces = true
    var today = true
    var history = true
    var passwords = true
    var cookies = true
    var extensions = true
    var separateProfiles = true
    var otherSources: [ImportSource] = []

    var needsSafeStorage: Bool { passwords || cookies }
}

/// Everything Vane found in Arc before asking, so the sheet can show counts.
struct ArcPreview {
    var arc: ArcBrowser
    var plan: ImportPlan?
    var planError: String?
    var profiles: [ArcBrowser.Profile]
    var extensions: [ChromiumExtension]

    var tabCount: Int { plan?.spaces.reduce(0) { $0 + $1.pinned.count + $1.favorites.count } ?? 0 }
    var todayCount: Int { plan?.spaces.reduce(0) { $0 + $1.today.count } ?? 0 }

    /// `home` comes from `--arc-home` in dev builds so the flow can be tested
    /// without Arc installed.
    static func load(home: URL) -> ArcPreview? {
        let arc = ArcBrowser(home: home)
        guard arc.isInstalled else { return nil }
        var plan: ImportPlan?
        var planError: String?
        if FileManager.default.isReadableFile(atPath: arc.sidebarURL.path) {
            do { plan = try ArcImporter(options: .init(includeUnpinned: true)).load(from: arc.sidebarURL) }
            catch { planError = "\(error)" }
        }
        let profiles = arc.profiles()
        var seen = Set<String>()
        var extensions: [ChromiumExtension] = []
        for p in profiles {
            for e in ChromiumProfileReader(directory: p.url).readExtensions() where seen.insert(e.id).inserted {
                extensions.append(e)
            }
        }
        return ArcPreview(arc: arc, plan: plan, planError: planError, profiles: profiles, extensions: extensions)
    }
}

/// The sheet's body: one grouped list of Arc data, a Keychain note, the
/// profile option, and other browsers' bookmarks below.
@MainActor
final class BrowserImportOptionsView: NSStackView {
    private var arcBoxes: [String: NSButton] = [:]
    private var separate: NSButton?
    private var otherBoxes: [(NSButton, ImportSource)] = []
    static let width: CGFloat = 440

    init(arc: ArcPreview?, others: [ImportSource]) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 10
        if let arc {
            let tabs = arc.tabCount, today = arc.todayCount, spaces = arc.plan?.spaces.count ?? 0
            var rows: [(String, String, String, String, Bool)] = []
            if arc.plan != nil {
                rows.append(("spaces", "square.grid.2x2", "Spaces & pinned tabs", "\(spaces) \(spaces == 1 ? "space" : "spaces") · \(tabs) tabs", true))
                rows.append(("today", "sun.max", "Today tabs", "\(today) tabs", today > 0))
            }
            let hasProfiles = !arc.profiles.isEmpty
            rows.append(("history", "clock.arrow.circlepath", "History", "Up to 100,000 pages", hasProfiles))
            rows.append(("passwords", "key", "Passwords", "Saved to Vane’s Keychain", hasProfiles))
            rows.append(("cookies", "circle.hexagongrid", "Cookies", "Stay signed in to sites", hasProfiles))
            let n = arc.extensions.count
            rows.append(("extensions", "puzzlepiece.extension", "Extensions", n == 0 ? "None from the Web Store" : "\(n) from the Chrome Web Store", n > 0))
            let group = Self.group(rows.map { key, symbol, title, detail, enabled in
                let (row, box) = Self.row(symbol: symbol, title: title, detail: detail, on: enabled, enabled: enabled)
                arcBoxes[key] = box
                return row
            })
            addArrangedSubview(group)
            arcBoxes["spaces"]?.target = self
            arcBoxes["spaces"]?.action = #selector(spacesToggled)

            let note = Self.label("macOS will ask before Vane reads Arc’s passwords and cookies.", size: 11, color: .secondaryLabelColor)
            let key = NSImageView(image: NSImage(systemSymbolName: "key", accessibilityDescription: nil)!)
            key.symbolConfiguration = .init(pointSize: 10, weight: .medium)
            key.contentTintColor = .secondaryLabelColor
            addArrangedSubview(Self.hstack([key, note], spacing: 5))

            if arc.profiles.count > 1 {
                let box = NSButton(checkboxWithTitle: "Keep each Arc profile’s logins separate", target: nil, action: nil)
                box.state = .on
                separate = box
                addArrangedSubview(box)
            }
        }
        if !others.isEmpty {
            if arc != nil {
                let header = Self.label("Other browsers", size: 11, color: .secondaryLabelColor, weight: .semibold)
                addArrangedSubview(header)
                setCustomSpacing(14, after: arrangedSubviews[arrangedSubviews.count - 2])
            }
            addArrangedSubview(Self.group(others.map { source in
                let readable = source.status == .readable
                let detail = readable ? "" : "Needs Full Disk Access"
                let (row, box) = Self.row(symbol: "bookmark", title: source.displayName, detail: detail, on: readable && arc == nil, enabled: readable)
                otherBoxes.append((box, source))
                return row
            }))
        }
        for v in arrangedSubviews { v.widthAnchor.constraint(lessThanOrEqualToConstant: Self.width).isActive = true }
        for v in arrangedSubviews where v is NSBox { v.widthAnchor.constraint(equalToConstant: Self.width).isActive = true }
        layoutSubtreeIfNeeded()
        frame.size = fittingSize
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func spacesToggled() {
        let on = arcBoxes["spaces"]?.state == .on
        arcBoxes["today"]?.isEnabled = on && (arcBoxes["today"]?.tag ?? 0) == 1
        if !on { arcBoxes["today"]?.state = .off }
    }

    var choices: BrowserImportChoices {
        func on(_ k: String) -> Bool { arcBoxes[k].map { $0.state == .on && $0.isEnabled } ?? false }
        var c = BrowserImportChoices()
        c.spaces = on("spaces"); c.today = on("today") && c.spaces
        c.history = on("history"); c.passwords = on("passwords"); c.cookies = on("cookies"); c.extensions = on("extensions")
        c.separateProfiles = separate?.state == .on
        c.otherSources = otherBoxes.filter { $0.0.state == .on }.map(\.1)
        return c
    }

    var isEmpty: Bool { arcBoxes.values.allSatisfy { !$0.isEnabled } && otherBoxes.allSatisfy { !$0.0.isEnabled } }

    // MARK: Building blocks

    private static func group(_ rows: [NSView]) -> NSView {
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.borderWidth = 1
        box.borderColor = .separatorColor
        box.fillColor = .controlBackgroundColor
        box.contentViewMargins = .zero
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 0
        for (i, row) in rows.enumerated() {
            if i > 0 {
                let line = NSBox()
                line.boxType = .separator
                stack.addArrangedSubview(line)
                line.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 12).isActive = true
                line.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
            }
            stack.addArrangedSubview(row)
            row.leadingAnchor.constraint(equalTo: stack.leadingAnchor).isActive = true
            row.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
        }
        box.contentView = stack
        return box
    }

    private static func row(symbol: String, title: String, detail: String, on: Bool, enabled: Bool) -> (NSView, NSButton) {
        let box = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        box.state = on ? .on : .off
        box.isEnabled = enabled
        box.tag = enabled ? 1 : 0
        box.setAccessibilityLabel(title)

        let tile = NSView()
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 5
        tile.layer?.backgroundColor = (enabled ? NSColor.controlAccentColor : NSColor.tertiaryLabelColor).cgColor
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        icon.contentTintColor = .white
        icon.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(icon)
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: 20), tile.heightAnchor.constraint(equalToConstant: 20),
            icon.centerXAnchor.constraint(equalTo: tile.centerXAnchor), icon.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
        ])

        let name = label(title, size: 13, color: enabled ? .labelColor : .secondaryLabelColor)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let info = label(detail, size: 12, color: .secondaryLabelColor)
        info.alignment = .right
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = hstack([box, tile, name, spacer, info], spacing: 8)
        row.setCustomSpacing(6, after: box)
        row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        row.heightAnchor.constraint(equalToConstant: 34).isActive = true
        // The whole row toggles the checkbox.
        let click = NSClickGestureRecognizer(target: box, action: #selector(NSButton.performClick(_:)))
        row.addGestureRecognizer(click)
        return (row, box)
    }

    private static func hstack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.alignment = .centerY
        s.spacing = spacing
        return s
    }

    private static func label(_ text: String, size: CGFloat, color: NSColor, weight: NSFont.Weight = .regular) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = color
        return l
    }
}

/// What a finished import did, for the closing alert.
struct BrowserImportReport {
    var tabs = 0, spaces = 0, folders = 0
    var historyVisits = 0
    var passwords = PasswordImportCounts()
    var cookies = 0
    var extensionsInstalled: [String] = []
    var extensionsSkipped = 0
    var undecryptable = 0
    var warnings: [String] = []

    struct PasswordImportCounts { var imported = 0, duplicates = 0, conflicts = 0 }

    var lines: [String] {
        var out: [String] = []
        if tabs > 0 { out.append("\(tabs) tabs in \(spaces) \(spaces == 1 ? "space" : "spaces")" + (folders > 0 ? ", \(folders) folders" : "")) }
        if historyVisits > 0 { out.append("\(historyVisits.formatted()) visits from history") }
        if passwords.imported + passwords.duplicates + passwords.conflicts > 0 {
            var s = "\(passwords.imported) passwords"
            if passwords.duplicates > 0 { s += " (\(passwords.duplicates) already saved)" }
            if passwords.conflicts > 0 { s += ", \(passwords.conflicts) kept your Vane version" }
            out.append(s)
        }
        if cookies > 0 { out.append("\(cookies.formatted()) cookies") }
        if !extensionsInstalled.isEmpty { out.append("Extensions: " + extensionsInstalled.joined(separator: ", ")) }
        if extensionsSkipped > 0 { out.append("\(extensionsSkipped) extensions were already installed") }
        if undecryptable > 0 { out.append("\(undecryptable) passwords or cookies couldn’t be decrypted") }
        return out
    }
}

extension AppServices {
    /// `--arc-home DIR` (dev builds) points the importer at a fake home folder.
    static var arcHome: URL {
        let args = CommandLine.arguments
        if Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true, let i = args.firstIndex(of: "--arc-home"), i + 1 < args.count {
            return URL(fileURLWithPath: args[i + 1], isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// `arcOnly` (Settings → Spaces) offers just Arc, and says so when Arc isn't on this Mac.
    func presentBrowserImport(arcOnly: Bool = false) {
        let home = Self.arcHome
        let arc = ArcPreview.load(home: home)
        let others = arcOnly ? [] : ImportSources.detect(home: home).filter { $0.kind != .arcSidebar }
        if arcOnly, arc == nil {
            let alert = NSAlert()
            alert.messageText = "Arc not found"
            alert.informativeText = "Vane looks for Arc’s data in ~/Library/Application Support/Arc. Open Arc once on this Mac, then try again."
            alert.runModal()
            return
        }
        guard arc != nil || !others.isEmpty else {
            let alert = NSAlert()
            alert.messageText = "No other browsers found"
            alert.informativeText = "Vane looks for Arc, Chrome, Brave, Edge, Vivaldi and Safari data on this Mac."
            alert.runModal()
            return
        }
        let (alert, options) = Self.importAlert(arc: arc, others: others)
        let run: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let choices = options.choices
            Task { await self.runBrowserImport(choices, arc: arc) }
        }
        if let window = NSApp.keyWindow ?? frontController?.window { alert.beginSheetModal(for: window, completionHandler: run) }
        else { run(alert.runModal()) }
    }

    static func importAlert(arc: ArcPreview?, others: [ImportSource]) -> (NSAlert, BrowserImportOptionsView) {
        let options = BrowserImportOptionsView(arc: arc, others: others)
        let alert = NSAlert()
        alert.messageText = arc != nil ? "Import from Arc" : "Import from other browsers"
        alert.informativeText = "Tabs arrive asleep and load when you open them."
        alert.accessoryView = options
        alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Cancel")
        if let error = arc?.planError { alert.informativeText += "\n\nArc’s sidebar couldn’t be read: \(error)" }
        return (alert, options)
    }

    /// Dev harness: `--import-sheet out.png [--import-run]` renders the sheet
    /// and optionally runs the import (no extensions, passwords or cookies:
    /// no network and no Keychain prompt).
    func runImportDebugIfRequested() {
        let args = CommandLine.arguments
        guard Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true,
              let i = args.firstIndex(of: "--import-sheet"), i + 1 < args.count else { return }
        let home = Self.arcHome
        let arc = ArcPreview.load(home: home)
        let (alert, options) = Self.importAlert(arc: arc, others: ImportSources.detect(home: home).filter { $0.kind != .arcSidebar })
        if args.contains("--dark") { alert.window.appearance = NSAppearance(named: .darkAqua) }
        alert.layout()
        let view = alert.window.contentView!.superview ?? alert.window.contentView!
        view.layoutSubtreeIfNeeded()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
            print("IMPORT-SHEET written")
        }
        guard args.contains("--import-run") else { fflush(stdout); return }
        var choices = options.choices
        // No network and no Keychain prompt from the harness.
        choices.extensions = false
        choices.passwords = false
        choices.cookies = false
        Task {
            await runBrowserImport(choices, arc: arc)
            print("IMPORT-RUN spaces=\(store.spaces.map(\.name)) icons=\(store.spaces.map { $0.icon ?? "-" })")
            print("IMPORT-RUN folders=\(store.spaces.map { $0.folders.count })")
            fflush(stdout)
        }
    }

    func runBrowserImport(_ choices: BrowserImportChoices, arc: ArcPreview?) async {
        var report = BrowserImportReport()
        Toast.show(arc != nil ? "Importing from Arc…" : "Importing…", in: frontController?.window)

        // 1. Sidebar and bookmarks: one plan, applied on the main actor.
        var plan = ImportPlan()
        if let arc, choices.spaces, var arcPlan = arc.plan {
            if !choices.today { for i in arcPlan.spaces.indices { arcPlan.spaces[i].today = [] } }
            plan = arcPlan
        }
        for source in choices.otherSources {
            do { plan = plan.merged(with: try await Task.detached { try source.load() }.value) }
            catch { report.warnings.append("\(source.displayName): \(error)") }
        }
        var summary: BrowserCore.ImportSummary?
        if !plan.isEmpty {
            let applied = store.apply(plan, profiles: choices.separateProfiles ? .perSourceProfile : .shared)
            summary = applied
            report.tabs = applied.tabsAdded
            report.spaces = applied.touchedSpaceIDs.count
            report.folders = applied.foldersAdded
            report.warnings += applied.warnings
            saveSession()
        }

        // 2. Per-profile Chromium data, read off the main actor.
        if let arc, choices.history || choices.needsSafeStorage {
            var storage: ChromiumSafeStorage?
            if choices.needsSafeStorage {
                do { storage = try await Task.detached { try arc.arc.safeStorage() }.value }
                catch let error as ChromiumSafeStorage.KeychainError {
                    switch error {
                    case .denied: report.warnings.append("Passwords and cookies were skipped because Keychain access was denied.")
                    case .notFound: report.warnings.append("Arc has no saved passwords or cookies key in the Keychain.")
                    case .other(let status): report.warnings.append("Keychain error \(status); passwords and cookies were skipped.")
                    }
                } catch {}
            }
            for profile in arc.profiles {
                let data = await Task.detached { [storage] in
                    Self.readArcProfile(profile, history: choices.history, passwords: choices.passwords ? storage : nil, cookies: choices.cookies ? storage : nil)
                }.value
                report.warnings += data.warnings
                report.undecryptable += data.undecryptable
                if let history, !data.history.isEmpty {
                    do { report.historyVisits += try await history.importHistory(data.history) }
                    catch { report.warnings.append("History (\(profile.name)): \(error)") }
                }
                if !data.passwords.isEmpty {
                    let s = await PasswordCSVImporter.importItems(data.passwords, into: passwords, overwriteConflicts: false)
                    report.passwords.imported += s.imported
                    report.passwords.duplicates += s.skippedDuplicates
                    report.passwords.conflicts += s.conflicts
                }
                if !data.cookies.isEmpty {
                    let target = summary?.profileIDsBySource[profile.directory].flatMap { id in store.profiles.first { $0.id == id } }
                        ?? store.profile(for: store.currentSpace)
                    let cookieStore = runtime.context(for: target).dataStore.httpCookieStore
                    for cookie in data.cookies {
                        guard let http = cookie.httpCookie else { continue }
                        await cookieStore.setCookie(http)
                        report.cookies += 1
                    }
                }
            }
            if report.historyVisits > 0 { try? await engine.refreshHistoryCache() }
        }

        // 3. Extensions: reinstalled from the Chrome Web Store, each with its own consent.
        if let arc, choices.extensions {
            for ext in arc.extensions {
                if extensions.isInstalled(ext.id) { report.extensionsSkipped += 1; continue }
                do {
                    let installed = try await extensions.install(id: ext.id)
                    if let request = extensions.pendingPermissions(for: installed.id) {
                        let manifest = try? ExtensionManifest.read(from: extensions.installer.directory(for: installed.id))
                        let warnings = (manifest.map { ExtensionCompatibility.unsupported(in: $0) } ?? []).map { "\($0.permission): \($0.note)" }
                        if CommandLine.arguments.contains("--auto-consent") || consentToExtension(name: installed.name, request: request, warnings: warnings) {
                            try extensions.grant(ExtensionPermissionGrant(request))
                        } else {
                            try await extensions.uninstall(id: installed.id)
                            continue
                        }
                    } else {
                        try extensions.grant(ExtensionPermissionGrant(extensionID: installed.id, permissions: [], matchPatterns: []))
                    }
                    report.extensionsInstalled.append(installed.name)
                } catch {
                    report.warnings.append("\(ext.name): \(error.localizedDescription)")
                }
            }
        }

        UserDefaults.standard.set(true, forKey: "importBannerDone")
        if CommandLine.arguments.contains("--import-run") {
            print("IMPORT-REPORT " + (report.lines + report.warnings).joined(separator: " | "))
        }
        let done = NSAlert()
        done.messageText = report.lines.isEmpty ? "Nothing new to import" : (arc != nil ? "Imported from Arc" : "Import finished")
        var text = report.lines.joined(separator: "\n")
        if !report.warnings.isEmpty {
            text += (text.isEmpty ? "" : "\n\n") + report.warnings.prefix(5).joined(separator: "\n")
            if report.warnings.count > 5 { text += "\n…and \(report.warnings.count - 5) more" }
        }
        done.informativeText = text
        if let window = frontController?.window { done.beginSheetModal(for: window, completionHandler: nil) } else { done.runModal() }
    }

    nonisolated private static func readArcProfile(_ profile: ArcBrowser.Profile, history: Bool, passwords: ChromiumSafeStorage?, cookies: ChromiumSafeStorage?) -> ChromiumProfileData {
        let reader = ChromiumProfileReader(directory: profile.url)
        var data = ChromiumProfileData()
        func note(_ what: String, _ error: Error) {
            if case ChromiumImportError.missing = error { return }
            data.warnings.append("\(what) (\(profile.name)): \(error.localizedDescription)")
        }
        if history { do { data.history = try reader.readHistory() } catch { note("History", error) } }
        if let passwords {
            do { let r = try reader.readPasswords(storage: passwords); data.passwords = r.passwords; data.undecryptable += r.undecryptable }
            catch { note("Passwords", error) }
        }
        if let cookies {
            do { let r = try reader.readCookies(storage: cookies); data.cookies = r.cookies; data.undecryptable += r.undecryptable }
            catch { note("Cookies", error) }
        }
        return data
    }
}
