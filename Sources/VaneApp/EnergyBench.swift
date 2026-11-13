import AppKit
import BrowserCore

/// Development aid: `Vane --energy-bench URL…` opens each URL in a new tab,
/// returns to the first one (so the rest sit in the background), opens
/// Settings on the Downloads pane and closes it, then keeps running so an
/// outside tool (`scripts/energy-bench.sh`) can sample CPU, wake-ups and
/// energy impact. `VANE_SAVE_ENERGY=1` simulates running on battery.
@MainActor
enum EnergyBench {
    static func runIfRequested(services: AppServices) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--energy-bench") else { return }
        let urls = args[(i + 1)...].prefix(while: { !$0.hasPrefix("--") }).compactMap(URL.init(string:))
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            guard let c = services.frontController else { return }
            for url in urls { c.navigate(to: url, newTab: true, typed: false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                c.selectTab(at: 0)
                SettingsWindow.shared.show(services: services, pane: .downloads)
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    NSApp.windows.first { $0.title == "Settings" }?.performClose(nil)
                    c.window?.makeKeyAndOrderFront(nil)
                    print("ENERGY-BENCH READY"); fflush(stdout)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 85) {
                        let playing = services.runtime.liveCount
                        print("ENERGY-BENCH LIVE \(playing)"); fflush(stdout)
                    }
                }
            }
        }
    }
}
