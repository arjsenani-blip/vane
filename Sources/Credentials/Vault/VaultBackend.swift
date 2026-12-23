import Foundation
import Security
import os

/// Vane Pass storage: one KDBX 4 file (see `KDBXDatabase`) holding every saved login.
///
/// The file's password is 32 random bytes kept as one generic-password item in the login
/// keychain. One item with a stable code signature means one approval, not one per password
/// per build. Entries are ordinary KeePass entries (Title, UserName, Password, URL, Notes), so
/// the same file opens in KeePassXC or Strongbox; entries without a URL or title are left alone.
final class VaultBackend: CredentialBackend, @unchecked Sendable {
    let url: URL
    private let key: @Sendable () throws -> [UInt8]
    private let lock = NSLock()
    private var db: KDBXDatabase?
    private var loadedStamp: Date?
    private static let logger = Logger(subsystem: "app.aegis.browser", category: "VanePass")

    init(url: URL, key: @escaping @Sendable () throws -> [UInt8]) {
        self.url = url
        self.key = key
    }

    var flavor: KeychainFlavor { .vault }

    // MARK: File

    private func stamp() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// The open database, reloading it if the file changed on disk (e.g. edited in KeePassXC).
    private func open() throws -> KDBXDatabase {
        let now = stamp()
        if let db, now == loadedStamp { return db }
        let opened: KDBXDatabase
        if now == nil {
            opened = KDBXDatabase.create(password: try key(), name: "Vane Pass")
            try write(opened)
        } else {
            opened = try KDBXDatabase.open(try Data(contentsOf: url), password: try key())
            loadedStamp = now
        }
        db = opened
        return opened
    }

    private func write(_ db: KDBXDatabase) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try db.serialize().write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        loadedStamp = stamp()
    }

    private func withDB<T>(_ body: (KDBXDatabase) throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        return try body(open())
    }

    private func mutate(_ body: (KDBXDatabase) throws -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        let db = try open()
        try body(db)
        try write(db)
    }

    // MARK: Entries

    private struct Entry {
        let element: XMLElement
        let credential: Credential
    }

    private func entries(_ db: KDBXDatabase) -> [Entry] {
        let bin = (try? db.xml.nodes(forXPath: "/KeePassFile/Meta/RecycleBinUUID"))?.first?.stringValue
        var out = [Entry]()
        func walk(_ group: XMLElement) {
            if let bin, group.child("UUID") == bin { return }
            for e in group.elements(forName: "Entry") {
                if let c = Self.credential(e) { out.append(Entry(element: e, credential: c)) }
            }
            group.elements(forName: "Group").forEach(walk)
        }
        if let root = (try? db.xml.nodes(forXPath: "/KeePassFile/Root/Group"))?.first as? XMLElement { walk(root) }
        return out
    }

    private static func credential(_ e: XMLElement) -> Credential? {
        let link = e.field("URL") ?? ""
        let host = URL(string: link)?.host() ?? URL(string: "https://" + link)?.host() ?? ""
        let fallback = e.field("Title") ?? ""
        let resolved = RegistrableDomain.normalize(host.isEmpty ? fallback : host)
        guard !resolved.isEmpty, !resolved.contains(" ") else { return nil }
        guard let raw = e.child("UUID").flatMap({ Data(base64Encoded: $0) }), raw.count == 16 else { return nil }
        let id = raw.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        let times = e.elements(forName: "Times").first
        let created = KDBXTime.decode(times?.child("CreationTime")) ?? Date()
        let accessed = KDBXTime.decode(times?.child("LastAccessTime"))
        let note = e.field("Notes")
        return Credential(id: id, host: resolved, username: e.field("UserName") ?? "", created: created,
                          lastUsed: accessed.flatMap { $0 > created.addingTimeInterval(1) ? $0 : nil },
                          note: note?.isEmpty == false ? note : nil)
    }

    private func find(_ db: KDBXDatabase, host: String, account: String) -> Entry? {
        entries(db).first { $0.credential.host == host && $0.credential.username == account }
    }

    private static func fill(_ e: XMLElement, from c: Credential, password: String?) {
        e.setField("Title", c.host)
        e.setField("UserName", c.username)
        if let password { e.setField("Password", password, protected: true) }
        // Keep a URL the user typed in KeePassXC if it still points at the same host.
        if URL(string: e.field("URL") ?? "")?.host().map(RegistrableDomain.normalize) != c.host {
            e.setField("URL", "https://\(c.host)")
        }
        e.setField("Notes", c.note ?? "")
        let times = e.elements(forName: "Times").first ?? {
            let t = XMLElement(name: "Times"); e.insertChild(t, at: 1); return t
        }()
        times.setChild("CreationTime", KDBXTime.encode(c.created))
        times.setChild("LastModificationTime", KDBXTime.encode(Date()))
        times.setChild("LastAccessTime", KDBXTime.encode(c.lastUsed ?? c.created))
    }

    // MARK: CredentialBackend

    func listAll() throws -> [Credential] {
        try withDB { entries($0).map(\.credential) }
    }

    func password(host: String, account: String) throws -> String? {
        try withDB { find($0, host: host, account: account)?.element.field("Password") }
    }

    func add(_ credential: Credential, password: String) throws {
        try mutate { db in
            guard find(db, host: credential.host, account: credential.username) == nil else { throw PasswordStoreError.duplicate }
            guard let root = (try? db.xml.nodes(forXPath: "/KeePassFile/Root/Group"))?.first as? XMLElement else {
                throw PasswordStoreError.notFound
            }
            let e = XMLElement(name: "Entry")
            e.addChild(XMLElement(name: "UUID", stringValue: withUnsafeBytes(of: credential.id.uuid) { Data($0).base64EncodedString() }))
            Self.fill(e, from: credential, password: password)
            root.addChild(e)
        }
    }

    func update(host: String, account: String, to credential: Credential, password: String?) throws {
        try mutate { db in
            guard let entry = find(db, host: host, account: account) else { throw PasswordStoreError.notFound }
            if (credential.host, credential.username) != (host, account),
               find(db, host: credential.host, account: credential.username) != nil {
                throw PasswordStoreError.duplicate
            }
            Self.fill(entry.element, from: credential, password: password)
        }
    }

    func delete(host: String, account: String) throws {
        try mutate { db in
            guard let entry = find(db, host: host, account: account) else { throw PasswordStoreError.notFound }
            entry.element.detach()
        }
    }
}

/// The random password that opens the vault, in the login keychain (one item per app identity).
enum VaultKey {
    static func service() -> String { "\(Bundle.main.bundleIdentifier ?? "app.aegis.browser").vanepass" }

    /// Reads the key, creating it the first time.
    static func loadOrCreate() throws -> [UInt8] {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(),
            kSecAttrAccount as String: "vault",
        ]
        var q = base
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        let s = SecItemCopyMatching(q as CFDictionary, &out)
        if s == errSecSuccess, let d = out as? Data { return Array(d) }
        guard s == errSecItemNotFound else { throw PasswordStoreError.keychain(s) }
        // Printable, so it can be typed into KeePassXC.
        let key = Array(Data(KDBXDatabase.random(32)).base64EncodedString().utf8)
        var add = base
        add[kSecValueData as String] = Data(key)
        add[kSecAttrLabel as String] = "Vane Pass vault key"
        let a = SecItemAdd(add as CFDictionary, nil)
        guard a == errSecSuccess else { throw PasswordStoreError.keychain(a) }
        return key
    }
}

private extension XMLElement {
    func child(_ name: String) -> String? { elements(forName: name).first?.stringValue }

    func setChild(_ name: String, _ value: String) {
        if let c = elements(forName: name).first { c.stringValue = value } else { addChild(XMLElement(name: name, stringValue: value)) }
    }

    private func stringElement(_ key: String) -> XMLElement? {
        elements(forName: "String").first { $0.child("Key") == key }
    }

    func field(_ key: String) -> String? { stringElement(key)?.child("Value") }

    func setField(_ key: String, _ value: String, protected: Bool = false) {
        let s = stringElement(key) ?? {
            let s = XMLElement(name: "String")
            s.addChild(XMLElement(name: "Key", stringValue: key))
            s.addChild(XMLElement(name: "Value"))
            // Strings go after Times/UUID and before AutoType/History, where KeePass puts them.
            let before = children?.firstIndex { ["AutoType", "History"].contains($0.name ?? "") } ?? childCount
            insertChild(s, at: before)
            return s
        }()
        let v = s.elements(forName: "Value").first!
        v.stringValue = value
        if protected { v.addAttribute(XMLNode.attribute(withName: "Protected", stringValue: "True") as! XMLNode) }
    }
}
