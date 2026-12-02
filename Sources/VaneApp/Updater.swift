import AppKit
import BrowserCore

/// Daily check of GitHub's latest release, with an in-place install when the
/// app's folder is writable. Builds are ad-hoc signed (no Developer ID), so the
/// downloaded app is checked for our bundle ID, the advertised version and an
/// intact signature; otherwise it falls back to opening the release page.
@MainActor
final class Updater {
    static let shared = Updater()
    private weak var services: AppServices?
    private var timer: Timer?
    private var busy = false

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: UpdatePolicy.enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: UpdatePolicy.enabledKey) }
    }

    func start(services: AppServices) {
        self.services = services
        // First look a minute after launch, then hourly ticks that only fetch once a day.
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in MainActor.assumeIsolated { Updater.shared.tick() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.tick() }
    }

    private func tick() {
        let forced = CommandLine.arguments.contains("--force-update-check")
        guard UpdatePolicy.shouldAutoCheck(enabled: Self.enabled, bundleID: Bundle.main.bundleIdentifier, forced: forced),
              UpdatePolicy.isDue(lastCheck: UserDefaults.standard.object(forKey: UpdatePolicy.lastCheckKey) as? Date, now: .now),
              services?.frontController?.isPrivateWindow != true else { return }
        Task { await check(manual: false) }
    }

    /// "Check for Updates…": always runs, and reports "up to date" or errors.
    func checkNow() { Task { await check(manual: true) } }

    private func check(manual: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        UserDefaults.standard.set(Date.now, forKey: UpdatePolicy.lastCheckKey)
        var request = URLRequest(url: UpdatePolicy.latestReleaseURL, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Vane", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let release = UpdatePolicy.parseRelease(data) else {
            if manual { alert("Couldn't check for updates", "GitHub didn't answer. Try again later.") }
            return
        }
        let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        if UpdatePolicy.isNewer(release.version, than: current) {
            prompt(release, current: current)
        } else if manual {
            alert("Vane is up to date", "You have version \(current), the latest.")
        }
    }

    private func prompt(_ release: UpdatePolicy.Release, current: String) {
        let a = NSAlert()
        a.messageText = "Vane \(release.version) is available"
        a.informativeText = "You have \(current)."
        let canInstall = release.dmgURL != nil && installTarget() != nil
        if canInstall { a.addButton(withTitle: "Install and Relaunch") }
        a.addButton(withTitle: "Open Release Page")
        a.addButton(withTitle: "Later")
        let r = a.runModal()
        if canInstall, r == .alertFirstButtonReturn, let dmg = release.dmgURL {
            Task { await install(dmg: dmg, version: release.version, page: release.pageURL) }
        } else if r == (canInstall ? .alertSecondButtonReturn : .alertFirstButtonReturn) {
            NSWorkspace.shared.open(release.pageURL)
        }
    }

    /// The running bundle, if it can be swapped: a writable folder, not translocated.
    private func installTarget() -> URL? {
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/"),
              FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else { return nil }
        return app
    }

    private func install(dmg: URL, version: String, page: URL) async {
        guard let dest = installTarget() else { return }
        Toast.show("Downloading Vane \(version)…", in: services?.frontController?.window)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("vane-update-\(UUID().uuidString)")
        let mount = work.appendingPathComponent("mnt")
        let stage = dest.deletingLastPathComponent().appendingPathComponent(".Vane-update.app")
        do {
            try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
            let (tmp, response) = try await URLSession(configuration: .ephemeral).download(from: dmg)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("download failed") }
            let image = work.appendingPathComponent("Vane.dmg")
            try FileManager.default.moveItem(at: tmp, to: image)
            try await Self.run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, image.path])
            defer { Task { try? await Self.run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) } }
            let src = mount.appendingPathComponent("Vane.app")
            let info = Bundle(url: src)?.infoDictionary
            guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
                  info?["CFBundleShortVersionString"] as? String == version else { throw Failure("unexpected app in the disk image") }
            try await Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", src.path])
            try? FileManager.default.removeItem(at: stage)
            try await Self.run("/usr/bin/ditto", [src.path, stage.path])
        } catch {
            try? FileManager.default.removeItem(at: stage)
            alert("Couldn't install the update", "\(error). The release page has the disk image.")
            NSWorkspace.shared.open(page)
            return
        }
        // Swap after we quit: rename old aside, move new in, restore old if that fails, relaunch.
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        old="$2.old-$$"
        mv "$2" "$old" || exit 1
        if mv "$3" "$2"; then rm -rf "$old"; else mv "$old" "$2"; fi
        rm -rf "$4"
        open "$2"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "vane-update", "\(ProcessInfo.processInfo.processIdentifier)", dest.path, stage.path, work.path]
        do { try p.run() } catch { alert("Couldn't install the update", "\(error)"); return }
        NSApp.terminate(nil)
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ d: String) { description = d }
    }

    @discardableResult
    private nonisolated static func run(_ tool: String, _ args: [String]) async throws -> Int32 {
        try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { p in
                p.terminationStatus == 0 ? cont.resume(returning: 0)
                    : cont.resume(throwing: Failure("\((tool as NSString).lastPathComponent) failed (\(p.terminationStatus))"))
            }
            do { try p.run() } catch { cont.resume(throwing: error) }
        }
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
}
