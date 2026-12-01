import AppKit

/// Space-switch haptic. AppKit's NSHapticFeedbackManager has three faint patterns and no intensity,
/// so this drives the built-in Force Touch trackpad's actuator through the private MultitouchSupport
/// framework (unsandboxed app, dlopen'd at runtime) and falls back to AppKit if any of it is missing.
/// The Taptic Engine moves the whole glass and is felt only through fingers touching it, so this must fire
/// mid-gesture (see Sidebar.trackSwipe), never after the fingers lift.
@MainActor
public enum TrackpadHaptics {
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias GetID = @convention(c) (UnsafeRawPointer, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias IsBuiltIn = @convention(c) (UnsafeRawPointer) -> Bool
    private typealias ActCreate = @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
    private typealias ActOpen = @convention(c) (CFTypeRef) -> Int32
    private typealias Actuate = @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32

    private static var actuator: CFTypeRef?
    private static var actuate: Actuate?
    private static var tried = false

    /// A firm double thunk: the actuator's strongest click (id 6) twice, 30 ms apart.
    public static func spaceChanged() {
        if fire() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { _ = fire() }
        } else {
            let haptics = NSHapticFeedbackManager.defaultPerformer
            haptics.perform(.levelChange, performanceTime: .now)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { haptics.perform(.levelChange, performanceTime: .now) }
        }
    }

    private static func fire() -> Bool {
        if !tried { tried = true; open() }
        guard let actuator, let actuate else { return false }
        return actuate(actuator, 6, 0, 0, 2) == 0
    }

    private static func open() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
              let pList = dlsym(h, "MTDeviceCreateList"), let pID = dlsym(h, "MTDeviceGetDeviceID"),
              let pBuiltIn = dlsym(h, "MTDeviceIsBuiltIn"), let pCreate = dlsym(h, "MTActuatorCreateFromDeviceID"),
              let pOpen = dlsym(h, "MTActuatorOpen"), let pActuate = dlsym(h, "MTActuatorActuate"),
              let list = unsafeBitCast(pList, to: CreateList.self)()?.takeRetainedValue() as? [AnyObject]
        else { return }
        for device in list {
            let p = UnsafeRawPointer(Unmanaged.passUnretained(device).toOpaque())
            guard unsafeBitCast(pBuiltIn, to: IsBuiltIn.self)(p) else { continue }
            var id: UInt64 = 0
            guard unsafeBitCast(pID, to: GetID.self)(p, &id) == 0,
                  let a = unsafeBitCast(pCreate, to: ActCreate.self)(id)?.takeRetainedValue(),
                  unsafeBitCast(pOpen, to: ActOpen.self)(a) == 0 else { continue }
            actuator = a
            actuate = unsafeBitCast(pActuate, to: Actuate.self)
            return
        }
    }
}
