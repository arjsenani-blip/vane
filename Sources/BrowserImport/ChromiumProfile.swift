import Foundation
import CryptoKit
import Persistence
import Credentials

/// A cookie read from a Chromium `Cookies` database, already decrypted.
/// Contains secrets (session tokens): never log `value`.
public struct ChromiumCookie: Sendable, Equatable, CustomStringConvertible {
    public enum SameSite: Sendable, Equatable { case unspecified, none, lax, strict }
    public var domain: String
    public var name: String
    public var value: String
    public var path: String
    /// nil for session cookies.
    public var expires: Date?
    public var secure: Bool
    public var httpOnly: Bool
    public var sameSite: SameSite

    public var description: String { "ChromiumCookie(\(domain) \(name))" }

    public var httpCookie: HTTPCookie? {
        var props: [HTTPCookiePropertyKey: Any] = [
            .domain: domain, .name: name, .value: value, .path: path.isEmpty ? "/" : path,
        ]
        if let expires { props[.expires] = expires } else { props[.discard] = "TRUE" }
        if secure { props[.secure] = "TRUE" }
        if httpOnly { props[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        switch sameSite {
        case .lax: props[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax.rawValue
        case .strict: props[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict.rawValue
        case .none, .unspecified: break
        }
        return HTTPCookie(properties: props)
    }
}

/// An extension installed in a Chromium profile from the Chrome Web Store.
public struct ChromiumExtension: Sendable, Equatable, Hashable {
    public var id: String
    public var name: String
}

/// What one profile's import produced, before it is written into Vane.
public struct ChromiumProfileData: Sendable {
    public var history: [ImportedHistoryEntry] = []
    public var passwords: [ImportedPassword] = []
    public var cookies: [ChromiumCookie] = []
    public var extensions: [ChromiumExtension] = []
    /// Passwords/cookies that wouldn't decrypt with the Safe Storage key.
    public var undecryptable = 0
    public var warnings: [String] = []
    public init() {}
}

/// Reads one Chromium profile directory (`…/User Data/Default`). Databases are
/// copied to a private temporary folder first, so a running browser's locks
/// don't matter and its files are never written.
public struct ChromiumProfileReader: Sendable {
    public var directory: URL
    /// Most recent URLs to import from History.
    public var historyLimit = 100_000
    /// Visits kept per URL (frecency only samples the newest few).
    public var visitsPerURL = 10

    public init(directory: URL) { self.directory = directory }

    // MARK: History

    /// Chromium timestamps: microseconds since 1601-01-01 UTC.
    static func date(chromium micros: Int64) -> Date? {
        guard micros > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(micros) / 1_000_000 - 11_644_473_600)
    }

    static func chromiumMicros(_ date: Date) -> Int64 {
        Int64(((date.timeIntervalSince1970 + 11_644_473_600) * 1_000_000).rounded())
    }

    /// `ui::PageTransition`: core type in the low byte, redirect qualifiers in the top bits.
    static func visitKind(transition: Int64) -> VisitKind? {
        let t = UInt32(truncatingIfNeeded: transition)
        let core = t & 0xFF
        if core == 3 || core == 4 { return nil }               // subframes
        if t & 0xC000_0000 != 0, t & 0x2000_0000 == 0 { return .redirect }   // redirect, not chain end
        switch core {
        case 1, 5, 9, 10: return .typed                          // typed, generated, keyword
        case 2: return .bookmark
        case 8: return .reload
        default: return .link
        }
    }

    public func readHistory() throws -> [ImportedHistoryEntry] {
        try withSnapshot("History") { db in
            let urls = try db.query("""
                SELECT id, url, title, visit_count, typed_count, last_visit_time FROM urls
                WHERE hidden = 0 AND (url LIKE 'http://%' OR url LIKE 'https://%')
                ORDER BY last_visit_time DESC LIMIT ?
                """, [.int(Int64(historyLimit))]) { row in
                (row.int64(0), row.string(1) ?? "", row.string(2), row.int(3), row.int(4), row.int64(5))
            }
            var visitsByURL: [Int64: [ImportedHistoryEntry.Visit]] = [:]
            let visits = try db.query("""
                SELECT url, visit_time, transition FROM (
                  SELECT url, visit_time, transition,
                         ROW_NUMBER() OVER (PARTITION BY url ORDER BY visit_time DESC) AS rn FROM visits)
                WHERE rn <= ?
                """, [.int(Int64(visitsPerURL))]) { ($0.int64(0), $0.int64(1), $0.int64(2)) }
            for (urlID, time, transition) in visits {
                guard let date = Self.date(chromium: time), let kind = Self.visitKind(transition: transition) else { continue }
                visitsByURL[urlID, default: []].append(.init(date: date, kind: kind))
            }
            return urls.compactMap { id, raw, title, count, typed, last in
                guard let url = URL(string: raw), url.host() != nil else { return nil }
                let visits = (visitsByURL[id] ?? []).sorted { $0.date > $1.date }
                let lastVisit = Self.date(chromium: last) ?? visits.first?.date ?? .distantPast
                return ImportedHistoryEntry(url: url, title: title.flatMap { $0.isEmpty ? nil : $0 },
                                            visitCount: count, typedCount: typed, lastVisit: lastVisit,
                                            visits: visits.isEmpty ? [.init(date: lastVisit, kind: typed > 0 ? .typed : .link)] : visits)
            }
        }
    }

    // MARK: Passwords

    public func readPasswords(storage: ChromiumSafeStorage) throws -> (passwords: [ImportedPassword], undecryptable: Int) {
        var undecryptable = 0
        let passwords = try withSnapshot("Login Data") { db in
            try db.query("""
                SELECT origin_url, username_value, password_value, signon_realm FROM logins
                WHERE blacklisted_by_user = 0 ORDER BY date_last_used DESC
                """) { ($0.string(0) ?? "", $0.string(1) ?? "", $0.data(2) ?? Data(), $0.string(3) ?? "") }
        }.enumerated().compactMap { (i, row) -> ImportedPassword? in
            let (origin, username, blob, realm) = row
            guard !blob.isEmpty else { return nil }
            guard let host = PasswordCSVImporter.host(fromURLString: origin.isEmpty ? realm : origin) else { return nil }
            guard let plain = storage.decrypt(blob), let password = String(data: plain, encoding: .utf8) else {
                undecryptable += 1
                return nil
            }
            guard !password.isEmpty else { return nil }
            return ImportedPassword(title: host, url: origin, host: host, username: username, password: password,
                                    notes: nil, otpAuth: nil, line: i + 1)
        }
        return (passwords, undecryptable)
    }

    // MARK: Cookies

    public func readCookies(storage: ChromiumSafeStorage, now: Date = Date()) throws -> (cookies: [ChromiumCookie], undecryptable: Int) {
        var undecryptable = 0
        // Newer profiles keep Cookies under Network/.
        let file = FileManager.default.fileExists(atPath: directory.appending(path: "Network/Cookies").path) ? "Network/Cookies" : "Cookies"
        let cookies = try withSnapshot(file) { db -> [ChromiumCookie] in
            let version = (try? db.queryOne("SELECT value FROM meta WHERE key = 'version'") { Int($0.string(0) ?? "") ?? 0 }) ?? 0
            let nowMicros = Self.chromiumMicros(now)
            return try db.query("""
                SELECT host_key, name, value, encrypted_value, path, expires_utc, is_secure, is_httponly, samesite, has_expires
                FROM cookies WHERE has_expires = 0 OR expires_utc > ?
                """, [.int(nowMicros)]) { row -> ChromiumCookie? in
                let host = row.string(0) ?? ""
                var value = row.string(2) ?? ""
                if let blob = row.data(3), !blob.isEmpty {
                    guard var plain = storage.decrypt(blob) else { undecryptable += 1; return nil }
                    // Version 24+: the plaintext starts with SHA-256(host_key).
                    if version >= 24, plain.count >= 32, plain.prefix(32) == Data(SHA256.hash(data: Data(host.utf8))) {
                        plain = plain.dropFirst(32)
                    }
                    guard let s = String(data: plain, encoding: .utf8) else { undecryptable += 1; return nil }
                    value = s
                }
                let sameSite: ChromiumCookie.SameSite = switch row.int(8) { case 0: .none; case 1: .lax; case 2: .strict; default: .unspecified }
                return ChromiumCookie(domain: host, name: row.string(1) ?? "", value: value, path: row.string(4) ?? "/",
                                      expires: row.int(9) != 0 ? Self.date(chromium: row.int64(5)) : nil,
                                      secure: row.int(6) != 0, httpOnly: row.int(7) != 0, sameSite: sameSite)
            }.compactMap { $0 }
        }
        return (cookies, undecryptable)
    }

    // MARK: Extensions

    /// Web Store extensions in `Extensions/<id>/<version>/`, named from their
    /// manifest (resolving `__MSG_name__`). Component and unpacked extensions
    /// (no Web Store update URL, not marked from_webstore) are skipped.
    public func readExtensions() -> [ChromiumExtension] {
        let fm = FileManager.default
        let root = directory.appending(path: "Extensions")
        guard let ids = try? fm.contentsOfDirectory(atPath: root.path) else { return [] }
        let settings = Self.extensionSettings(directory)
        var result: [ChromiumExtension] = []
        for id in ids.sorted() where Self.isExtensionID(id) {
            let versions = ((try? fm.contentsOfDirectory(atPath: root.appending(path: id).path)) ?? [])
                .filter { !$0.hasPrefix(".") }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            guard let version = versions.last else { continue }
            let dir = root.appending(path: id).appending(path: version)
            guard let data = try? Data(contentsOf: dir.appending(path: "manifest.json")),
                  let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let setting = settings[id]
            if (setting?["state"] as? Int) == 0 { continue }   // disabled in the source browser
            let fromStore = (setting?["from_webstore"] as? Bool) == true
                || ((manifest["update_url"] as? String)?.contains("clients2.google.com") ?? false)
            guard fromStore else { continue }
            if manifest["theme"] != nil { continue }   // Chrome themes do nothing in Vane
            result.append(ChromiumExtension(id: id, name: Self.localizedName(manifest, in: dir) ?? id))
        }
        return result
    }

    static func isExtensionID(_ s: String) -> Bool {
        s.count == 32 && s.allSatisfy { ("a"..."p").contains($0) }
    }

    static func extensionSettings(_ profile: URL) -> [String: [String: Any]] {
        var merged: [String: [String: Any]] = [:]
        for file in ["Preferences", "Secure Preferences"] {
            guard let data = try? Data(contentsOf: profile.appending(path: file)),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let settings = (root["extensions"] as? [String: Any])?["settings"] as? [String: Any] else { continue }
            for (id, value) in settings {
                guard let dict = value as? [String: Any] else { continue }
                merged[id, default: [:]].merge(dict) { a, _ in a }
            }
        }
        return merged
    }

    static func localizedName(_ manifest: [String: Any], in dir: URL) -> String? {
        guard let name = manifest["name"] as? String else { return nil }
        guard name.hasPrefix("__MSG_"), name.hasSuffix("__") else { return name }
        let key = String(name.dropFirst(6).dropLast(2)).lowercased()
        let locales = ["en", "en_US", manifest["default_locale"] as? String].compactMap { $0 }
        for locale in locales {
            guard let data = try? Data(contentsOf: dir.appending(path: "_locales/\(locale)/messages.json")),
                  let messages = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            for (k, v) in messages where k.lowercased() == key {
                if let message = (v as? [String: Any])?["message"] as? String, !message.isEmpty { return message }
            }
        }
        return nil
    }

    // MARK: Snapshot

    /// Copies a database (with its -wal/-journal) to a private temp folder,
    /// opens the copy, runs `body`, and deletes the copy.
    func withSnapshot<T>(_ relativePath: String, _ body: (Database) throws -> T) throws -> T {
        let fm = FileManager.default
        let source = directory.appending(path: relativePath)
        guard fm.fileExists(atPath: source.path) else { throw ChromiumImportError.missing(relativePath) }
        let temp = fm.temporaryDirectory.appending(path: "vane-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: temp) }
        let copy = temp.appending(path: "db.sqlite")
        do {
            try fm.copyItem(at: source, to: copy)
        } catch {
            let ns = error as NSError
            if ns.domain == NSCocoaErrorDomain, ns.code == NSFileReadNoPermissionError { throw ChromiumImportError.needsFullDiskAccess(relativePath) }
            throw error
        }
        for suffix in ["-wal", "-journal"] {
            let side = URL(fileURLWithPath: source.path + suffix)
            if fm.fileExists(atPath: side.path) { try? fm.copyItem(at: side, to: URL(fileURLWithPath: copy.path + suffix)) }
        }
        let db = try Database(path: copy.path)
        return try body(db)
    }
}

public enum ChromiumImportError: Error, Equatable, LocalizedError {
    case missing(String)
    case needsFullDiskAccess(String)

    public var errorDescription: String? {
        switch self {
        case .missing(let file): "\(file) isn't there."
        case .needsFullDiskAccess(let file): "Vane needs Full Disk Access to read \(file)."
        }
    }
}
