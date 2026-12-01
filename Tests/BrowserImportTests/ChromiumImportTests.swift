import Testing
import Foundation
import CryptoKit
@testable import BrowserImport
import Persistence

private func hex(_ s: String) -> Data {
    var d = Data()
    var i = s.startIndex
    while i < s.endIndex {
        let j = s.index(i, offsetBy: 2)
        d.append(UInt8(s[i..<j], radix: 16)!)
        i = j
    }
    return d
}

@Suite struct SafeStorageTests {
    // Vector from Python hashlib + openssl, independent of this code.
    let storage = ChromiumSafeStorage(password: Data("arc-secret".utf8))

    @Test func derivesChromiumKey() {
        #expect(storage.key == hex("119f9c940678339458f6ce9b15a97f83"))
    }

    @Test func decryptsV10() {
        let blob = Data("v10".utf8) + hex("f23f1c01ac39e05640fa115a354bbbb9")
        #expect(storage.decrypt(blob) == Data("hunter2".utf8))
    }

    @Test func roundTripsAndPassesPlaintext() {
        #expect(storage.decrypt(storage.encrypt(Data("é token".utf8))) == Data("é token".utf8))
        #expect(storage.decrypt(Data("plain".utf8)) == Data("plain".utf8))
        let wrong = ChromiumSafeStorage(password: Data("other".utf8))
        #expect(wrong.decrypt(storage.encrypt(Data("secret value".utf8))) != Data("secret value".utf8))
    }
}

/// Builds a fake Chromium profile directory with History, Login Data, Cookies,
/// Preferences and Extensions in Chromium's real schemas (trimmed to the columns read).
struct FakeProfile {
    let dir: URL
    let storage = ChromiumSafeStorage(password: Data("arc-secret".utf8))
    static let now = Date(timeIntervalSince1970: 1_790_000_000)

    init() throws {
        dir = FileManager.default.temporaryDirectory.appending(path: "vane-fake-profile-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let micros = { (d: Date) in SQLValue.int(ChromiumProfileReader.chromiumMicros(d)) }

        let history = try Database(path: dir.appending(path: "History").path)
        try history.execute("""
            CREATE TABLE urls(id INTEGER PRIMARY KEY, url LONGVARCHAR, title LONGVARCHAR, visit_count INTEGER DEFAULT 0 NOT NULL,
              typed_count INTEGER DEFAULT 0 NOT NULL, last_visit_time INTEGER NOT NULL, hidden INTEGER DEFAULT 0 NOT NULL);
            CREATE TABLE visits(id INTEGER PRIMARY KEY, url INTEGER NOT NULL, visit_time INTEGER NOT NULL, from_visit INTEGER,
              transition INTEGER DEFAULT 0 NOT NULL);
            """)
        let t1 = Self.now.addingTimeInterval(-3600), t2 = Self.now.addingTimeInterval(-60)
        _ = try history.run("INSERT INTO urls VALUES (1, 'https://news.example.com/', 'News', 7, 2, ?, 0)", [micros(t2)])
        _ = try history.run("INSERT INTO urls VALUES (2, 'chrome://settings/', 'Settings', 1, 0, ?, 0)", [micros(t1)])
        _ = try history.run("INSERT INTO urls VALUES (3, 'https://hidden.example.com/', 'Hidden', 1, 0, ?, 1)", [micros(t1)])
        _ = try history.run("INSERT INTO visits VALUES (1, 1, ?, 0, 1)", [micros(t1)])                          // typed
        _ = try history.run("INSERT INTO visits VALUES (2, 1, ?, 0, ?)", [micros(t2), .int(0x3000_0000)])       // link, chain start+end
        _ = try history.run("INSERT INTO visits VALUES (3, 1, ?, 0, 3)", [micros(t2.addingTimeInterval(1))])    // subframe: dropped

        let logins = try Database(path: dir.appending(path: "Login Data").path)
        try logins.execute("""
            CREATE TABLE logins(origin_url VARCHAR NOT NULL, username_value VARCHAR, password_value BLOB, signon_realm VARCHAR NOT NULL,
              blacklisted_by_user INTEGER NOT NULL, date_last_used INTEGER NOT NULL DEFAULT 0);
            """)
        _ = try logins.run("INSERT INTO logins VALUES ('https://accounts.example.com/login', 'ana@example.com', ?, 'https://accounts.example.com/', 0, 2)",
                           [.blob(storage.encrypt(Data("hunter2".utf8)))])
        _ = try logins.run("INSERT INTO logins VALUES ('https://never.example.com/', '', ?, 'https://never.example.com/', 1, 1)", [.blob(Data())])
        _ = try logins.run("INSERT INTO logins VALUES ('android://x@com.app/', 'u', ?, 'android://x@com.app/', 0, 1)",
                           [.blob(storage.encrypt(Data("pw".utf8)))])
        _ = try logins.run("INSERT INTO logins VALUES ('https://bad.example.com/', 'u', ?, 'https://bad.example.com/', 0, 0)",
                           [.blob(ChromiumSafeStorage(password: Data("x".utf8)).encrypt(Data("zz".utf8)))])

        try FileManager.default.createDirectory(at: dir.appending(path: "Network"), withIntermediateDirectories: true)
        let cookies = try Database(path: dir.appending(path: "Network/Cookies").path)
        try cookies.execute("""
            CREATE TABLE meta(key LONGVARCHAR NOT NULL UNIQUE PRIMARY KEY, value LONGVARCHAR);
            INSERT INTO meta VALUES ('version', '24');
            CREATE TABLE cookies(host_key TEXT NOT NULL, name TEXT NOT NULL, value TEXT NOT NULL, encrypted_value BLOB NOT NULL,
              path TEXT NOT NULL, expires_utc INTEGER NOT NULL, is_secure INTEGER NOT NULL, is_httponly INTEGER NOT NULL,
              samesite INTEGER NOT NULL DEFAULT -1, has_expires INTEGER NOT NULL DEFAULT 1);
            """)
        let host = ".example.com"
        let hashed = Data(SHA256.hash(data: Data(host.utf8))) + Data("sess-123".utf8)
        _ = try cookies.run("INSERT INTO cookies VALUES (?, 'sid', '', ?, '/', ?, 1, 1, 1, 1)",
                            [.text(host), .blob(storage.encrypt(hashed)), micros(Self.now.addingTimeInterval(86400))])
        _ = try cookies.run("INSERT INTO cookies VALUES ('old.example.com', 'gone', 'x', X'', '/', ?, 0, 0, -1, 1)",
                            [micros(Self.now.addingTimeInterval(-10))])
        _ = try cookies.run("INSERT INTO cookies VALUES ('www.example.org', 'pref', 'dark', X'', '/', 0, 0, 0, 2, 0)")

        // Extensions: one store extension (localized name), one disabled, one unpacked, one theme.
        func ext(_ id: String, _ manifest: String, messages: String? = nil) throws {
            let v = dir.appending(path: "Extensions/\(id)/1.2.0_0")
            try FileManager.default.createDirectory(at: v, withIntermediateDirectories: true)
            try Data(manifest.utf8).write(to: v.appending(path: "manifest.json"))
            if let messages {
                try FileManager.default.createDirectory(at: v.appending(path: "_locales/en"), withIntermediateDirectories: true)
                try Data(messages.utf8).write(to: v.appending(path: "_locales/en/messages.json"))
            }
        }
        let a = String(repeating: "a", count: 32), b = String(repeating: "b", count: 32)
        let c = String(repeating: "c", count: 32), d = String(repeating: "d", count: 32)
        try ext(a, #"{"name":"__MSG_appName__","default_locale":"en","update_url":"https://clients2.google.com/service/update2/crx"}"#,
                messages: #"{"appName":{"message":"uBlock Origin Lite"}}"#)
        try ext(b, #"{"name":"Disabled One","update_url":"https://clients2.google.com/service/update2/crx"}"#)
        try ext(c, #"{"name":"Unpacked"}"#)
        try ext(d, #"{"name":"Dark Theme","theme":{},"update_url":"https://clients2.google.com/service/update2/crx"}"#)
        try Data(#"{"extensions":{"settings":{"\#(b)":{"state":0}}}}"#.utf8).write(to: dir.appending(path: "Preferences"))
    }
}

@Suite struct ChromiumProfileReaderTests {
    let fake = try! FakeProfile()
    var reader: ChromiumProfileReader { ChromiumProfileReader(directory: fake.dir) }

    @Test func history() throws {
        let entries = try reader.readHistory()
        #expect(entries.map(\.url.absoluteString) == ["https://news.example.com/"])
        let e = try #require(entries.first)
        #expect(e.title == "News")
        #expect(e.visitCount == 7 && e.typedCount == 2)
        #expect(e.visits.map(\.kind) == [.link, .typed])
        #expect(abs(e.lastVisit.timeIntervalSince(FakeProfile.now.addingTimeInterval(-60))) < 0.001)
    }

    @Test func historyImportIsIdempotent() async throws {
        let store = try HistoryStore.inMemory()
        let entries = try reader.readHistory()
        #expect(try await store.importHistory(entries) == 2)
        #expect(try await store.importHistory(entries) == 0)
        let hit = try #require(try await store.hit(for: URL(string: "https://news.example.com/")!))
        #expect(hit.visitCount == 7 && hit.typedCount == 2)
        #expect(try await store.search("news").count == 1)
    }

    @Test func passwords() throws {
        let (passwords, undecryptable) = try reader.readPasswords(storage: fake.storage)
        #expect(passwords.count == 1)
        #expect(passwords.first?.host == "accounts.example.com")
        #expect(passwords.first?.username == "ana@example.com")
        #expect(passwords.first?.password == "hunter2")
        #expect(undecryptable == 1)
    }

    @Test func cookies() throws {
        let (cookies, undecryptable) = try reader.readCookies(storage: fake.storage, now: FakeProfile.now)
        #expect(undecryptable == 0)
        let byName = Dictionary(uniqueKeysWithValues: cookies.map { ($0.name, $0) })
        #expect(byName.keys.sorted() == ["pref", "sid"])
        let sid = try #require(byName["sid"])
        #expect(sid.value == "sess-123")   // SHA-256 host prefix stripped
        #expect(sid.secure && sid.httpOnly && sid.sameSite == .lax && sid.expires != nil)
        let pref = try #require(byName["pref"])
        #expect(pref.expires == nil && pref.sameSite == .strict)
        let http = try #require(sid.httpCookie)
        #expect(http.domain == ".example.com" && http.isSecure && http.isHTTPOnly && http.value == "sess-123")
        #expect(pref.httpCookie?.isSessionOnly == true)
    }

    @Test func extensions() {
        #expect(reader.readExtensions() == [ChromiumExtension(id: String(repeating: "a", count: 32), name: "uBlock Origin Lite")])
    }

    @Test func missingDatabase() {
        let empty = ChromiumProfileReader(directory: FileManager.default.temporaryDirectory.appending(path: "nope-\(UUID())"))
        #expect(throws: ChromiumImportError.missing("History")) { try empty.readHistory() }
    }

    @Test func transitions() {
        #expect(ChromiumProfileReader.visitKind(transition: 0) == .link)
        #expect(ChromiumProfileReader.visitKind(transition: 1) == .typed)
        #expect(ChromiumProfileReader.visitKind(transition: 4) == nil)
        #expect(ChromiumProfileReader.visitKind(transition: 0x8000_0000) == .redirect)
        #expect(ChromiumProfileReader.visitKind(transition: Int64(0x8000_0000 | 0x2000_0000)) == .link)
    }
}

@Suite struct ArcBrowserTests {
    @Test func profilesAndNames() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "vane-arc-home-\(UUID())")
        let arc = ArcBrowser(home: home)
        for p in ["Default", "Profile 2", "Profile 10", "System Profile"] {
            try FileManager.default.createDirectory(at: arc.userData.appending(path: p), withIntermediateDirectories: true)
        }
        try Data(#"{"profile":{"info_cache":{"Default":{"name":"Personal"},"Profile 2":{"name":"Work"}}}}"#.utf8)
            .write(to: arc.userData.appending(path: "Local State"))
        #expect(arc.isInstalled)
        #expect(arc.profiles().map(\.directory) == ["Default", "Profile 2", "Profile 10"])
        #expect(arc.profiles().map(\.name) == ["Personal", "Work", "Profile 10"])
    }
}
