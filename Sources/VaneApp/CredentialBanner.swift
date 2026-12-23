import AppKit
import Credentials

/// A small glass banner at the top of the window for "Fill password?" and
/// "Save password?". Never modal, never blocks typing; dismisses itself.
@MainActor
enum CredentialBanner {
    private static weak var current: NSView?

    /// Shown in front of a password field on a plain-http page: whatever is
    /// typed or filled there crosses the network unencrypted.
    static let insecureNote = " This page isn\u{2019}t secure: it\u{2019}s sent unencrypted."

    static func offerFill(suggestion: CredentialSuggestion, count: Int, insecure: Bool = false, in window: NSWindow?, fill: @escaping () -> Void) {
        let c = suggestion.credential
        let text = count > 1 ? "Fill one of \(count) saved logins for \(c.host)?" : "Fill password for \(c.username.isEmpty ? c.host : c.username)?"
        show(in: window, symbol: insecure ? "exclamationmark.triangle.fill" : "key.fill",
             text: text + (insecure ? insecureNote : ""),
             primary: count > 1 ? "Choose…" : insecure ? "Fill Anyway" : "Fill", secondary: "Not Now", timeout: insecure ? 20 : 12, primaryAction: fill)
    }

    static func offerSave(_ decision: SubmitDecision, insecure: Bool = false, in window: NSWindow?, credentials: CredentialsCoordinator, password: String) {
        func store(_ done: String, _ work: @escaping @Sendable () async throws -> Void) {
            Task {
                do { try await work(); Toast.show(done, in: window) } catch {
                    let alert = NSAlert()
                    alert.messageText = "The password wasn\u{2019}t saved"
                    alert.informativeText = "Vane Pass couldn\u{2019}t write to its vault: \(error)"
                    if let window { alert.beginSheetModal(for: window, completionHandler: nil) } else { alert.runModal() }
                }
            }
        }
        func who(_ username: String, _ host: String) -> String { username.isEmpty ? host : "\(username) on \(host)" }
        let note = insecure ? insecureNote : ""
        let symbol = insecure ? "exclamationmark.triangle.fill" : "key"
        switch decision {
        case .nothing:
            return
        case .offerSave(let host, let username):
            show(in: window, symbol: symbol,
                 text: "Save password for \(who(username, host))?" + note,
                 primary: "Save", secondary: "Never for This Site", timeout: 20,
                 primaryAction: { store("Password saved") { try await credentials.confirmSave(host: host, username: username, password: password) } },
                 secondaryAction: {
                     Task {
                         await credentials.neverSave(host: host)
                         let domains = await Array(credentials.neverSaveDomains)
                         UserDefaults.standard.set(domains, forKey: AppServices.neverSaveKey)
                     }
                 })
        case .offerUpdate(let id, let host, let username):
            show(in: window, symbol: symbol,
                 text: "Update saved password for \(who(username, host))?" + note,
                 primary: "Update", secondary: "Not Now", timeout: 20,
                 primaryAction: { store("Password updated") { try await credentials.confirmUpdate(credentialID: id, password: password) } })
        }
    }

    static func show(in window: NSWindow?, symbol: String, text: String, primary: String, secondary: String,
                             timeout: TimeInterval, primaryAction: @escaping () -> Void, secondaryAction: (() -> Void)? = nil) {
        guard let content = window?.contentView else { return }
        current?.removeFromSuperview()
        let banner = NSVisualEffectView()
        banner.material = .popover
        banner.state = .active
        banner.wantsLayer = true
        banner.layer?.cornerRadius = 14
        banner.layer?.cornerCurve = .continuous
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = symbol.hasPrefix("exclamationmark") ? .systemOrange : .secondaryLabelColor
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13)
        label.lineBreakMode = .byTruncatingMiddle
        let close = { [weak banner] in banner?.removeFromSuperview() }
        let yes = ActionButton(title: primary) { primaryAction(); close() }
        yes.keyEquivalent = ""
        yes.bezelStyle = .push
        yes.controlSize = .small
        let no = ActionButton(title: secondary) { secondaryAction?(); close() }
        no.bezelStyle = .push
        no.controlSize = .small
        let stack = NSStackView(views: [icon, label, no, yes])
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        banner.addSubview(stack)
        banner.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(banner)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: banner.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: banner.trailingAnchor),
            stack.topAnchor.constraint(equalTo: banner.topAnchor),
            stack.bottomAnchor.constraint(equalTo: banner.bottomAnchor),
            banner.topAnchor.constraint(equalTo: content.topAnchor, constant: 44),   // below the address pill, which 18 pt covered
            banner.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            banner.widthAnchor.constraint(lessThanOrEqualToConstant: 680),
        ])
        current = banner
        NSAccessibility.post(element: window as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak banner] in banner?.removeFromSuperview() }
    }
}

final class ActionButton: NSButton {
    private let handler: () -> Void
    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        self.title = title
        target = self
        action = #selector(fire)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}
