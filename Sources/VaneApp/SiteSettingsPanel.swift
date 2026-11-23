import AppKit
import SwiftUI
import BrowserCore

/// The shield popover: what Vane does differently on this one site.
@MainActor
enum SiteSettingsPanel {
    private static var current: NSPopover?

    static func show(host: String, from anchor: NSView, edge: NSRectEdge, onChange: @escaping (_ needsReload: Bool) -> Void) {
        current?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.contentViewController = NSHostingController(rootView: SiteSettingsView(host: host, onChange: onChange))
        current = popover
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: edge)
    }
}

private struct SiteSettingsView: View {
    let host: String
    let onChange: (Bool) -> Void
    @State private var site: SiteSettings
    @State private var changed = false

    init(host: String, onChange: @escaping (Bool) -> Void) {
        self.host = host
        self.onChange = onChange
        _site = State(initialValue: SiteSettingsStore.shared[host])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(SiteSettingsStore.key(for: host)).font(.headline).lineLimit(1).truncationMode(.middle)
            Toggle("Fingerprint protection", isOn: $site.fingerprintProtection)
                .help("Turn off if this site breaks or keeps asking you to verify you're human.")
            Picker("Camera", selection: $site.camera) { choices }
            Picker("Microphone", selection: $site.microphone) { choices }
            HStack {
                Text("Zoom")
                Spacer()
                Text("\(Int(((site.zoom ?? 1) * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
                Button("Reset") { site.zoom = nil }.disabled(site.zoom == nil)
            }
            if changed {
                Button("Reload to Apply") { onChange(true); changed = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 260)
        .onChange(of: site) { old, new in
            SiteSettingsStore.shared[host] = new
            // Fingerprint changes take effect on the next load; the rest apply now.
            if old.fingerprintProtection != new.fingerprintProtection { changed = true }
            onChange(false)
        }
    }

    @ViewBuilder private var choices: some View {
        Text("Ask").tag(Bool?.none)
        Text("Allow").tag(Bool?.some(true))
        Text("Block").tag(Bool?.some(false))
    }
}
