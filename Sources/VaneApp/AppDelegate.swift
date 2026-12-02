import AppKit
import UniformTypeIdentifiers
import BrowserCore
import WebEngine
import ChromeUI
import Credentials

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    var services: AppServices!

    func applicationDidFinishLaunching(_ notification: Notification) {
        services = AppServices()
        // Soft launch chime (earshot startup/rise, felt piano); not for harness runs.
        if !CommandLine.arguments.contains(where: { $0.hasPrefix("--") }) {
            Bundle.main.url(forResource: "launch", withExtension: "m4a").flatMap { NSSound(contentsOf: $0, byReference: true) }?.play()
        }
        NSApp.mainMenu = Menus.build(target: self)
        Task {
            await services.start()
            services.newWindow()
            DebugSnapshot.runIfRequested(services: services)
            SettingsWindow.runDebugSnapshotIfRequested(services: services)
            services.runImportDebugIfRequested()
            EnergyBench.runIfRequested(services: services)
            Updater.shared.start(services: services)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { services.newWindow() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        services.saveSession()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { services.openExternal(url) }
    }

    private var front: BrowserWindowController? { services.frontController }

    // MARK: File
    @objc func newTab() { front?.openPalette(.newTab) ?? services.newWindow() }
    @objc func newWindow() { services.newWindow() }
    @objc func checkForUpdates() { Updater.shared.checkNow() }
    @objc func newPrivateWindow() { services.newPrivateWindow() }
    @objc func openLocation() { front?.openPalette(.navigate) }
    @objc func closeTab() { front?.closeCurrentTab() }
    @objc func reopenClosedTab() { front?.reopenClosedTab() }

    @objc func importPasswords() {
        // Apple gives third-party browsers no live access to iCloud Passwords, so the way in is
        // the Passwords app's own export (File › Export All Passwords…).
        let guide = NSAlert()
        guide.messageText = "Import your passwords"
        guide.informativeText = "From iCloud Passwords: in the Passwords app choose File \u{203A} Export All Passwords\u{2026}, save the file, then choose it here. Chrome, Safari and Firefox exports work too."
        guide.addButton(withTitle: "Choose File\u{2026}")
        guide.addButton(withTitle: "Open Passwords")
        guide.addButton(withTitle: "Cancel")
        switch guide.runModal() {
        case .alertFirstButtonReturn: break
        case .alertSecondButtonReturn:
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Passwords") {
                NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            }
            return
        default: return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.message = "Choose a CSV exported from Passwords, Safari or Chrome."
        guard panel.runModal() == .OK, let url = panel.url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        Task {
            let (summary, errors) = await PasswordCSVImporter.importCSV(text, into: services.passwords, overwriteConflicts: false)
            let alert = NSAlert()
            alert.messageText = "Imported \(summary.imported) passwords"
            alert.informativeText = "Skipped \(summary.skippedDuplicates) duplicates, \(summary.conflicts) conflicts, \(errors.count) unreadable rows. Delete the CSV file now — it contains your passwords in plain text."
            alert.runModal()
        }
    }

    @objc func importBrowserData() { services.presentBrowserImport() }
    @objc func importFromArc() { services.presentBrowserImport(arcOnly: true) }

    @objc func exportPasswords() {
        Task {
            guard let csv = try? await PasswordCSVExporter.exportAll(from: services.passwords, reason: "export your saved passwords") else { return }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "Vane Passwords.csv"
            panel.allowedContentTypes = [.commaSeparatedText]
            if panel.runModal() == .OK, let url = panel.url { try? csv.write(to: url, atomically: true, encoding: .utf8) }
        }
    }

    // MARK: Print
    @objc func printPage() { runPrint(saveTo: nil) }
    @objc func exportPDF() {
        guard let web = currentWebView, let window = web.window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = ((web.title ?? "").isEmpty ? "Page" : web.title!).replacingOccurrences(of: "/", with: "-") + ".pdf"
        panel.beginSheetModal(for: window) { [weak self] in if $0 == .OK, let url = panel.url { self?.runPrint(saveTo: url) } }
    }
    /// Paginated output through WebKit's print path; with a URL it saves a PDF instead of showing the print panel.
    private func runPrint(saveTo url: URL?) {
        guard let web = currentWebView, let window = web.window else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isVerticallyCentered = false
        if let url {
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        }
        let op = web.printOperation(with: info)
        op.showsPrintPanel = url == nil
        op.showsProgressPanel = true
        op.view?.frame = web.bounds   // WebKit prints blank pages without a frame
        op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    // MARK: Edit / View
    @objc func copyURL() { front?.copyURL() }
    @objc func find() { front?.showFind() }
    @objc func findNext() { front?.findAgain(backwards: false) }
    @objc func findPrevious() { front?.findAgain(backwards: true) }
    @objc func commandPalette() { front?.openPalette(.command) }
    @objc func toggleSidebar() { front?.toggleSidebar() }
    @objc func addSplitView() { front?.addSplitView() }
    @objc func removeFromSplit() { front?.removeFromSplit() }
    @objc func separateSplit() { front?.separateSplit() }
    @objc func nextPane() { front?.focusPane(by: 1) }
    @objc func previousPane() { front?.focusPane(by: -1) }
    @objc func focusPane(_ sender: NSMenuItem) { front?.focusPane(at: sender.tag) }
    @objc func showLibrary() { front?.openLibrary() }
    @objc func showDownloads() { front?.toggleDownloads() }
    @objc func toggleTabsOnTop() {
        let on = !(front?.tabsOnTop ?? false)
        services.forEachController { $0.tabsOnTop = on }
    }
    @objc func toggleReader() { front?.toggleReader() }
    @objc func cycleReaderTheme() { front?.cycleReaderTheme() }
    @objc func reload() { front?.sidebarReload() }
    @objc func zoomIn() { if front?.readerZoom(2) != true { zoom(by: 1.1) } }
    @objc func zoomOut() { if front?.readerZoom(-2) != true { zoom(by: 1 / 1.1) } }
    @objc func zoomReset() { if front?.readerZoom(nil) != true, let w = currentWebView { setZoom(1, on: w) } }
    private func zoom(by f: CGFloat) { if let w = currentWebView { setZoom(min(3, max(0.3, w.pageZoom * f)), on: w) } }
    /// Zoom is remembered per site and restored when a page from it loads.
    private func setZoom(_ z: CGFloat, on w: WKWebViewRef) {
        w.pageZoom = z
        guard let host = w.url?.host() else { return }
        SiteSettingsStore.shared[host].zoom = abs(z - 1) < 0.01 ? nil : Double(z)
    }
    private var currentWebView: WKWebViewRef? {
        guard let c = front, let id = c.store.selectedTab?.id else { return nil }
        return c.runtime.tab(id)?.webView
    }

    // MARK: Tabs / Spaces
    @objc func goBack() { front?.sidebarBack() }
    @objc func goForward() { front?.sidebarForward() }
    @objc func nextTab() { front?.cycleTab(1) }
    @objc func previousTab() { front?.cycleTab(-1) }
    @objc func togglePin() { front?.togglePin() }
    @objc func toggleFavorite() { front?.toggleFavorite() }
    @objc func hibernateBackground() { front?.hibernateCurrentSpaceBackground() }
    @objc func selectTabNumber(_ sender: NSMenuItem) { front?.selectTab(at: sender.tag) }
    @objc func newSpace() { front?.newSpace() }
    @objc func newFolder() { front?.newFolder() }
    @objc func groupTabsBySite() { front?.groupTabsBySite() }
    @objc func nextSpace() { front?.switchSpace(1) }
    @objc func previousSpace() { front?.switchSpace(-1) }

    // MARK: Privacy
    @objc func toggleBlocking() { services.privacy.blockContent.toggle(); services.applyPrivacy() }
    @objc func toggleFingerprinting() { services.privacy.fingerprintProtection.toggle(); services.applyPrivacy() }
    @objc func toggleStripping() { services.privacy.stripTrackingParameters.toggle(); services.applyPrivacy() }
    @objc func toggleHTTPSOnly() { services.privacy.httpsOnly.toggle(); services.applyPrivacy() }
    @objc func updateFilters() { services.updateFilters(force: true) }

    @objc func clearSpaceData() {
        guard let c = front else { return }
        let alert = NSAlert()
        alert.messageText = "Clear website data for “\(c.store.currentSpace.name)”?"
        alert.informativeText = "Signs you out of sites in this space and removes their cookies, storage and cache. Tabs stay open."
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let profile = c.store.profile(for: c.store.currentSpace)
        Task { await c.runtime.context(for: profile).clearData() }
    }

    @objc func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "Clear all browsing history?"
        alert.addButton(withTitle: "Clear History")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        services.clearHistory()
    }

    @objc func showSettings() { services.showSettings() }

    @objc func addExtension() {
        let alert = NSAlert()
        alert.messageText = "Add an extension"
        alert.informativeText = "Paste a Chrome Web Store link, or open the store and Vane will offer to add the extension you're viewing."
        let field = NSTextField(string: "")
        field.placeholderString = "https://chromewebstore.google.com/detail/…"
        field.frame = NSRect(x: 0, y: 0, width: 360, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Open Chrome Web Store")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if let url = URL(string: field.stringValue.trimmingCharacters(in: .whitespaces)) { services.installExtension(from: url) }
        case .alertSecondButtonReturn:
            front?.navigate(to: URL(string: "https://chromewebstore.google.com")!, newTab: true)
        default: break
        }
    }

    @objc func makeDefaultBrowser() {
        let url = Bundle.main.bundleURL
        Task {
            try? await NSWorkspace.shared.setDefaultApplication(at: url, toOpenURLsWithScheme: "http")
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleBlocking): item.state = services.privacy.blockContent ? .on : .off
        case #selector(toggleFingerprinting): item.state = services.privacy.fingerprintProtection ? .on : .off
        case #selector(toggleStripping): item.state = services.privacy.stripTrackingParameters ? .on : .off
        case #selector(toggleHTTPSOnly): item.state = services.privacy.httpsOnly ? .on : .off
        case #selector(toggleTabsOnTop): item.state = front?.tabsOnTop == true ? .on : .off
        case #selector(toggleSidebar):
            item.title = front?.sidebarHidden == true ? "Show Sidebar" : "Hide Sidebar"
            return front?.tabsOnTop != true
        case #selector(removeFromSplit), #selector(separateSplit), #selector(nextPane), #selector(previousPane), #selector(focusPane(_:)):
            return front?.isInSplit == true
        case #selector(togglePin):
            item.title = front?.store.selectedTab?.tier == .pinned ? "Unpin Tab" : "Pin Tab"
            return front?.store.selectedTab != nil
        case #selector(toggleFavorite):
            item.title = front?.store.selectedTab?.tier == .favorite ? "Remove from Favorites" : "Add to Favorites"
            return front?.store.selectedTab != nil
        case #selector(goBack): return currentWebView?.canGoBack ?? false
        case #selector(goForward): return currentWebView?.canGoForward ?? false
        default: break
        }
        return true
    }
}

import WebKit
typealias WKWebViewRef = WKWebView
