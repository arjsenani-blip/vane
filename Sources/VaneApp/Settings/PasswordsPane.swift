import AppKit
import SwiftUI
import Credentials

struct PasswordsPane: View {
    @Bindable var model: SettingsModel
    @State private var credentials: [Credential] = []
    @State private var loaded = false
    @State private var loadError: String?
    @State private var query = ""
    @State private var confirmDelete: Credential?
    @State private var legacyCount = 0
    @State private var moveResult: String?
    @State private var keyCopied = false
    @State private var neverSave: [String] = []

    private var filtered: [Credential] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let sorted = credentials.sorted { $0.host < $1.host }
        guard !q.isEmpty else { return sorted }
        return sorted.filter { $0.host.lowercased().contains(q) || $0.username.lowercased().contains(q) }
    }

    var body: some View {
        SettingsPageHeader(title: "Vane Pass", subtitle: "Your passwords in one encrypted KeePass file (Argon2 + ChaCha20) on this Mac. Vane offers to fill them on matching sites after Touch ID.")

        HStack(spacing: 12) {
            SettingsStat(value: loaded ? "\(credentials.count)" : "…", label: "Saved passwords", systemImage: "key.fill", tint: SettingsPane.passwords.tint)
            SettingsStat(value: model.passkeysReady ? "On" : "Unavailable", label: "Passkeys", systemImage: "person.badge.key.fill", tint: model.passkeysReady ? .green : Color(red: 0.55, green: 0.56, blue: 0.60))
        }

        if legacyCount > 0 || moveResult != nil {
            SettingsCard(title: "Move Old Passwords", help: "Passwords saved before Vane Pass are still in the Keychain. macOS may ask once for each; choose Always Allow.") {
                HStack(spacing: 10) {
                    if legacyCount > 0 {
                        Button {
                            Task {
                                let r = await model.services.passwords.moveLegacyKeychain()
                                moveResult = r.failed == 0 ? "Moved \(r.moved) passwords into Vane Pass." : "Moved \(r.moved); \(r.failed) couldn’t be read and stay in the Keychain."
                                legacyCount = PasswordStore.legacyKeychainCount()
                                await load()
                            }
                        } label: { Label("Move \(legacyCount) Passwords into Vane Pass", systemImage: "arrow.down.doc") }
                    }
                    if let moveResult { Text(moveResult).font(.system(size: 12)).foregroundStyle(.secondary) }
                    Spacer()
                }
            }
        }

        SettingsCard(title: "Vault File", help: "Opens in KeePassXC or Strongbox too. Its password stays in your login keychain; copying it asks for Touch ID.") {
            HStack(spacing: 10) {
                Button {
                    if let url = model.services.passwords.vaultURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                } label: { Label("Show in Finder", systemImage: "folder") }
                Button {
                    Task {
                        guard let key = try? await model.services.passwords.vaultPassword() else { return }
                        SecretClipboard.copy(key)
                        keyCopied = true
                    }
                } label: { Label(keyCopied ? "Copied" : "Copy Vault Password", systemImage: "key.viewfinder") }
                Spacer()
            }
        }

        SettingsCard(title: "Import", help: "Bring passwords from the Passwords app, Safari or Chrome, or everything from another browser.") {
            HStack(spacing: 10) {
                Button {
                    (NSApp.delegate as? AppDelegate)?.importPasswords()
                    Task { try? await Task.sleep(for: .seconds(2)); await load() }
                } label: { Label("Import Passwords from CSV…", systemImage: "doc.badge.arrow.up") }
                Button {
                    (NSApp.delegate as? AppDelegate)?.importBrowserData()
                } label: { Label("Import from Other Browsers…", systemImage: "square.and.arrow.down.on.square") }
                Spacer()
            }
            .controlSize(.regular)
        }

        SettingsCard(title: "Saved", help: "Showing or copying a password asks for Touch ID. A copied password leaves the clipboard after a minute.") {
            searchField
        } content: {
            if let loadError {
                Label(loadError, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(.secondary)
            } else if !loaded {
                HStack { ProgressView().controlSize(.small); Text("Opening Vane Pass…").foregroundStyle(.secondary) }
                    .font(.system(size: 12))
            } else if filtered.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "key.horizontal").font(.system(size: 22)).foregroundStyle(.tertiary)
                    Text(credentials.isEmpty ? "No saved passwords yet" : "No matches for “\(query)”")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(filtered.enumerated()), id: \.element.id) { i, c in
                        if i > 0 { Divider().padding(.leading, 40) }
                        CredentialRow(credential: c, store: model.services.passwords) { confirmDelete = c }
                    }
                }
            }
        }

        if !neverSave.isEmpty {
            SettingsCard(title: "Never Saved", help: "Vane doesn’t offer to save passwords on these sites.") {
                VStack(spacing: 0) {
                    ForEach(neverSave, id: \.self) { host in
                        HStack {
                            Text(host).font(.system(size: 13)).lineLimit(1)
                            Spacer()
                            Button("Ask Again") {
                                neverSave.removeAll { $0 == host }
                                UserDefaults.standard.set(neverSave, forKey: AppServices.neverSaveKey)
                                Task { [neverSave] in await model.services.credentials.setNeverSaveDomains(Set(neverSave)) }
                            }
                            .controlSize(.small)
                            .accessibilityLabel("Ask again to save passwords on \(host)")
                        }
                        .padding(.vertical, 5)
                    }
                }
            }
        }

        SettingsCard(title: "Passkeys", help: "Passkeys from iCloud Keychain need an entitlement Apple grants to browsers.") {
            SettingsRow(title: model.passkeyStatus, systemImage: model.passkeysReady ? "checkmark.seal.fill" : "exclamationmark.circle") { EmptyView() }
        }
        .task { await load() }
        .alert("Delete the password for \(confirmDelete?.host ?? "")?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), presenting: confirmDelete) { c in
            Button("Delete", role: .destructive) {
                Task {
                    try? await model.services.passwords.delete(id: c.id)
                    await load()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { c in
            Text("“\(c.username.isEmpty ? "(no username)" : c.username)” is removed from Vane Pass.")
        }
    }

    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
            TextField("Search", text: $query).textFieldStyle(.plain).font(.system(size: 12))
        }
        .padding(.horizontal, 8)
        .frame(width: 190, height: 24)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
        .accessibilityLabel("Search passwords")
    }

    private func load() async {
        legacyCount = PasswordStore.legacyKeychainCount()
        neverSave = await model.services.credentials.neverSaveDomains.sorted()
        do {
            credentials = try await model.services.passwords.allCredentials()
            loadError = nil
        } catch {
            loadError = "Couldn't open Vane Pass: \(error)"
        }
        loaded = true
    }
}

/// Copies a secret so clipboard managers skip it, and clears it after a minute if nothing else was copied.
@MainActor
enum SecretClipboard {
    static func copy(_ secret: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(secret, forType: .string)
        board.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        let change = board.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
            if board.changeCount == change { board.clearContents() }
        }
    }
}

private struct CredentialRow: View {
    let credential: Credential
    let store: PasswordStore
    let onDelete: () -> Void
    @State private var hovering = false
    @State private var shown: String?
    @State private var copied = false

    var body: some View {
        HStack(spacing: 12) {
            Text(String(credential.host.prefix(1)).uppercased())
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(color.gradient))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(credential.host).font(.system(size: 13)).lineLimit(1)
                Text(credential.username.isEmpty ? "No username" : credential.username)
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                if let shown {
                    Text(shown).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                }
            }
            Spacer()
            if let used = credential.lastUsed {
                Text("Used \(used.formatted(.relative(presentation: .named)))")
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            Button {
                if shown != nil { shown = nil } else { unlock("show the password for \(credential.host)") { shown = $0 } }
            } label: { Image(systemName: shown == nil ? "eye" : "eye.slash") }
                .buttonStyle(.borderless)
                .opacity(hovering || shown != nil ? 1 : 0.35)
                .help(shown == nil ? "Show Password" : "Hide Password")
                .accessibilityLabel("\(shown == nil ? "Show" : "Hide") password for \(credential.host)")
            Button {
                unlock("copy the password for \(credential.host)") { SecretClipboard.copy($0); copied = true }
            } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc") }
                .buttonStyle(.borderless)
                .opacity(hovering || copied ? 1 : 0.35)
                .help("Copy Password")
                .accessibilityLabel("Copy password for \(credential.host)")
            Button(action: onDelete) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .opacity(hovering ? 1 : 0.35)
                .help("Delete")
                .accessibilityLabel("Delete password for \(credential.host)")
        }
        .padding(.vertical, 7)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        // Don't leave a password on screen, or a stale tick.
        .task(id: shown) { if shown != nil, (try? await Task.sleep(for: .seconds(30))) != nil { shown = nil } }
        .task(id: copied) { if copied, (try? await Task.sleep(for: .seconds(2))) != nil { copied = false } }
    }

    private func unlock(_ reason: String, then use: @escaping (String) -> Void) {
        Task {
            if let password = try? await store.revealPassword(for: credential, reason: reason).password { use(password) }
        }
    }

    private var color: Color {
        let hue = Double(credential.host.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
        return Color(hue: hue, saturation: 0.45, brightness: 0.75)
    }
}
