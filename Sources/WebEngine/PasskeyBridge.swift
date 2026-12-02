import AppKit
import Credentials
import WebKit

/// Answers `navigator.credentials.create/get` for passkeys with Vane's own authenticator
/// (`SoftwarePasskeys`) when the app lacks Apple's browser-passkey entitlement.
///
/// The page's request is untrusted: the origin comes from WebKit's frame info, not the page,
/// the RP ID is checked against it, and nothing is made or signed without Touch ID.
@MainActor
final class PasskeyBridge: NSObject, WKScriptMessageHandlerWithReply {
    static let name = "vaneWebAuthn"
    private let passkeys = SoftwarePasskeys()
    private var busy = false

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        func fail(_ f: SoftwarePasskeys.Failure) -> (Any?, String?) { (["error": f.domName, "message": f.message], nil) }
        // shortcut: main frame only; sign-in pages that ask from a cross-origin iframe still fail.
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any], let op = body["op"] as? String,
              let challenge = (body["challenge"] as? String).flatMap(Data.init(base64URL:)) else {
            return fail(.notAllowed("Vane can only use passkeys on the page itself."))
        }
        let so = message.frameInfo.securityOrigin
        var parts = URLComponents()
        parts.scheme = so.protocol
        parts.host = so.host
        if so.port != 0 { parts.port = so.port }
        guard let origin = parts.url else { return fail(.security("No origin.")) }
        guard !busy else { return fail(.notAllowed("Another passkey request is open.")) }
        busy = true
        defer { busy = false }
        do {
            let rp = try SoftwarePasskeys.validatedRPID(body["rpId"] as? String, origin: origin)
            return op == "create"
                ? try await create(body, rp: rp, origin: origin, challenge: challenge, window: message.webView?.window)
                : try await get(body, rp: rp, origin: origin, challenge: challenge, window: message.webView?.window)
        } catch let f as SoftwarePasskeys.Failure {
            return fail(f)
        } catch {
            return fail(.notAllowed("\(error)"))
        }
    }

    private func create(_ body: [String: Any], rp: String, origin: URL, challenge: Data, window: NSWindow?) async throws -> (Any?, String?) {
        let user = body["user"] as? [String: Any] ?? [:]
        guard let handle = (user["id"] as? String).flatMap(Data.init(base64URL:)) else { throw SoftwarePasskeys.Failure.notAllowed("No user ID.") }
        let name = user["name"] as? String ?? ""
        let display = user["displayName"] as? String ?? name
        // Fail unsupported requests before asking for Touch ID (empty list means the ES256 default).
        let algs = body["algs"] as? [Int] ?? []
        guard algs.isEmpty || algs.contains(-7) else { throw SoftwarePasskeys.Failure.notSupported("Vane passkeys use ES256.") }
        guard await LocalAuthenticationAuthenticator().authenticate(reason: "save a passkey for \(name.isEmpty ? rp : name) on \(rp)") else {
            throw SoftwarePasskeys.Failure.notAllowed("Cancelled.")
        }
        let r = try passkeys.register(rpID: rp, origin: origin, challenge: challenge, userHandle: handle, userName: name, displayName: display,
                                      algorithms: body["algs"] as? [Int] ?? [], excluded: Self.ids(body["exclude"]))
        return (["kind": "create", "id": r.credentialID.base64URL, "clientDataJSON": r.clientDataJSON.base64URL,
                 "attestationObject": r.attestationObject.base64URL, "authenticatorData": r.authenticatorData.base64URL,
                 "publicKey": r.publicKeyDER.base64URL], nil)
    }

    private func get(_ body: [String: Any], rp: String, origin: URL, challenge: Data, window: NSWindow?) async throws -> (Any?, String?) {
        let allow = Self.ids(body["allow"])
        let candidates = passkeys.passkeys(forRP: rp).filter { allow.isEmpty || allow.contains($0.credentialID) }
        guard !candidates.isEmpty else {
            await sheet(window, "No Vane passkey for \(rp)",
                        "Passkeys in iCloud Keychain or on your phone can't be used in Vane. Sign in another way, then add a passkey from the site's security settings to use one here next time.")
            throw SoftwarePasskeys.Failure.notAllowed("No passkey for \(rp) is saved in Vane.")
        }
        guard let record = await choose(candidates, rp: rp, window: window) else { throw SoftwarePasskeys.Failure.notAllowed("Cancelled.") }
        guard await LocalAuthenticationAuthenticator().authenticate(reason: "sign in to \(rp) as \(record.userName)") else {
            throw SoftwarePasskeys.Failure.notAllowed("Cancelled.")
        }
        let a = try passkeys.assert(record, origin: origin, challenge: challenge)
        return (["kind": "get", "id": a.credentialID.base64URL, "clientDataJSON": a.clientDataJSON.base64URL,
                 "authenticatorData": a.authenticatorData.base64URL, "signature": a.signature.base64URL,
                 "userHandle": a.userHandle.base64URL], nil)
    }

    private static func ids(_ any: Any?) -> [Data] { (any as? [String] ?? []).compactMap(Data.init(base64URL:)) }

    /// One passkey goes straight to Touch ID; several get a picker first.
    private func choose(_ records: [SoftwarePasskeys.Record], rp: String, window: NSWindow?) async -> SoftwarePasskeys.Record? {
        guard records.count > 1 else { return records.first }
        let alert = NSAlert()
        alert.messageText = "Sign in to \(rp)"
        alert.informativeText = "Choose a passkey saved in Vane."
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26))
        popup.addItems(withTitles: records.map { $0.userName.isEmpty ? $0.displayName : $0.userName })
        alert.accessoryView = popup
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        guard await run(alert, window) == .alertFirstButtonReturn else { return nil }
        return records[popup.indexOfSelectedItem]
    }

    private func sheet(_ window: NSWindow?, _ title: String, _ text: String) async {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        _ = await run(alert, window)
    }

    private func run(_ alert: NSAlert, _ window: NSWindow?) async -> NSApplication.ModalResponse {
        guard let window else { return alert.runModal() }
        return await alert.beginSheetModal(for: window)
    }
}
