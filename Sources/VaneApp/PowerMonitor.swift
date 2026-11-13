import Foundation
import IOKit.ps
import ChromeUI

/// Watches the power source and Low Power Mode. While either says "save
/// energy", background tabs sleep sooner, neighbour spaces aren't pre-warmed
/// and decorative looping animations stay off. Event-driven: IOKit posts a
/// notification on plug/unplug, so nothing polls.
@MainActor
final class PowerMonitor {
    static let shared = PowerMonitor()

    private(set) var onBattery = false
    private(set) var lowPowerMode = false
    var saveEnergy: Bool { onBattery || lowPowerMode }

    /// Called whenever `saveEnergy` flips.
    var onChange: ((Bool) -> Void)?
    private var runLoopSource: CFRunLoopSource?

    func start() {
        guard runLoopSource == nil else { return }
        let callback: IOPowerSourceCallbackType = { _ in
            MainActor.assumeIsolated { PowerMonitor.shared.refresh() }
        }
        if let source = IOPSNotificationCreateRunLoopSource(callback, nil)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = source
        }
        NotificationCenter.default.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PowerMonitor.shared.refresh() }
        }
        refresh(force: true)
    }

    private func refresh(force: Bool = false) {
        let before = saveEnergy
        onBattery = Self.isOnBattery() || ProcessInfo.processInfo.environment["VANE_SAVE_ENERGY"] == "1"
        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        Tokens.Motion.saveEnergy = saveEnergy
        if force || saveEnergy != before { onChange?(saveEnergy) }
    }

    private static func isOnBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return false }
        return type == kIOPSBatteryPowerValue
    }
}
