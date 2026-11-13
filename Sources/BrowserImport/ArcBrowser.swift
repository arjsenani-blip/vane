import Foundation

/// Where Arc keeps its data, and the Chromium profiles inside it.
///
/// - `~/Library/Application Support/Arc/StorableSidebar.json`: spaces and tabs.
/// - `~/Library/Application Support/Arc/User Data/<profile>/`: a Chromium
///   profile (History, Login Data, Cookies, Extensions, Preferences).
/// - `User Data/Local State`: `profile.info_cache` maps directories to names.
/// - Keychain: generic password service "Arc Safe Storage", account "Arc".
public struct ArcBrowser: Sendable {
    public static let keychainService = "Arc Safe Storage"
    public static let keychainAccount = "Arc"

    public var support: URL
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        support = home.appending(path: "Library/Application Support/Arc", directoryHint: .isDirectory)
    }

    public var sidebarURL: URL { support.appending(path: "StorableSidebar.json") }
    public var userData: URL { support.appending(path: "User Data", directoryHint: .isDirectory) }

    public var isInstalled: Bool {
        FileManager.default.fileExists(atPath: sidebarURL.path) || FileManager.default.fileExists(atPath: userData.path)
    }

    public struct Profile: Sendable, Equatable, Hashable {
        /// Directory name: "Default", "Profile 1", …
        public var directory: String
        /// The name Arc shows, from Local State; falls back to the directory.
        public var name: String
        public var url: URL
    }

    /// Profiles with a directory on disk, Default first.
    public func profiles() -> [Profile] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: userData.path) else { return [] }
        let names = profileNames()
        return entries
            .filter { $0 == "Default" || $0.hasPrefix("Profile ") }
            .sorted { a, b in a == "Default" ? b != "Default" : b == "Default" ? false : a.localizedStandardCompare(b) == .orderedAscending }
            .map { Profile(directory: $0, name: names[$0] ?? $0, url: userData.appending(path: $0, directoryHint: .isDirectory)) }
    }

    func profileNames() -> [String: String] {
        guard let data = try? Data(contentsOf: userData.appending(path: "Local State")),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cache = (root["profile"] as? [String: Any])?["info_cache"] as? [String: Any] else { return [:] }
        var names: [String: String] = [:]
        for (dir, info) in cache {
            if let name = (info as? [String: Any])?["name"] as? String, !name.isEmpty { names[dir] = name }
        }
        return names
    }

    /// Asks the Keychain for Arc's Safe Storage key (macOS shows a prompt).
    public func safeStorage() throws(ChromiumSafeStorage.KeychainError) -> ChromiumSafeStorage {
        ChromiumSafeStorage(password: try ChromiumSafeStorage.keychainPassword(service: Self.keychainService, account: Self.keychainAccount))
    }
}
