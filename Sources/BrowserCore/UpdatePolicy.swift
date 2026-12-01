import Foundation

/// Pure parts of the update check: version comparison, the once-a-day
/// schedule, and reading GitHub's "latest release" JSON.
public enum UpdatePolicy {
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/arjsenani-blip/vane/releases/latest")!
    public static let interval: TimeInterval = 24 * 3600
    public static let enabledKey = "checkForUpdates"
    public static let lastCheckKey = "lastUpdateCheck"

    public struct Release: Equatable, Sendable {
        public let version: String
        public let pageURL: URL
        public let dmgURL: URL?
    }

    /// Numeric components of "v1.2.3" / "1.2" / "1.2.3-beta" (pre-release suffix ignored).
    static func components(_ version: String) -> [Int]? {
        var v = Substring(version.trimmingCharacters(in: .whitespaces))
        if v.first == "v" || v.first == "V" { v = v.dropFirst() }
        let core = v.split(separator: "-", maxSplits: 1).first ?? ""
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        return parts.map { $0! }
    }

    /// True when `latest` is a strictly higher version than `current`. Unparseable input is never newer.
    public static func isNewer(_ latest: String, than current: String) -> Bool {
        guard let a = components(latest), let b = components(current) else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Whether an automatic check is due. A last check in the future (clock moved back) counts as due.
    public static func isDue(lastCheck: Date?, now: Date, interval: TimeInterval = interval) -> Bool {
        guard let lastCheck else { return true }
        let elapsed = now.timeIntervalSince(lastCheck)
        return elapsed >= interval || elapsed < 0
    }

    /// Whether to run an automatic (not user-requested) check at all.
    public static func shouldAutoCheck(enabled: Bool, bundleID: String?, forced: Bool) -> Bool {
        if forced { return true }
        return enabled && !(bundleID ?? "").hasSuffix(".dev")
    }

    /// Parses GitHub's `releases/latest` response. Drafts and pre-releases are ignored;
    /// a DMG asset is only accepted from GitHub's own https hosts.
    public static func parseRelease(_ data: Data) -> Release? {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        struct Payload: Decodable {
            let tag_name: String; let html_url: URL; let assets: [Asset]
            let draft: Bool?; let prerelease: Bool?
        }
        guard let p = try? JSONDecoder().decode(Payload.self, from: data),
              p.draft != true, p.prerelease != true,
              components(p.tag_name) != nil,
              p.html_url.scheme == "https", p.html_url.host == "github.com" else { return nil }
        let dmg = p.assets.first { asset in
            let url = asset.browser_download_url
            return asset.name.lowercased().hasSuffix(".dmg") && url.scheme == "https" && url.host == "github.com"
        }?.browser_download_url
        let version = p.tag_name.hasPrefix("v") || p.tag_name.hasPrefix("V") ? String(p.tag_name.dropFirst()) : p.tag_name
        return Release(version: version, pageURL: p.html_url, dmgURL: dmg)
    }
}
