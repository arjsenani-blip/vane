import Foundation

/// What the user changed for one site. Everything defaults to "same as everywhere else".
public struct SiteSettings: Codable, Equatable, Sendable {
    public var fingerprintProtection = true
    public var zoom: Double?
    public var camera: Bool?
    public var microphone: Bool?
    public init() {}
    var isDefault: Bool { self == SiteSettings() }
}

/// Per-site settings keyed by host without "www.", kept in UserDefaults (`siteSettings`).
@MainActor
public final class SiteSettingsStore {
    public static let shared = SiteSettingsStore()
    private let defaults: UserDefaults
    private let key = "siteSettings"
    private var all: [String: SiteSettings]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        all = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: SiteSettings].self, from: $0) } ?? [:]
    }

    public static func key(for host: String) -> String {
        let h = host.lowercased()
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    public subscript(host: String) -> SiteSettings {
        get { all[Self.key(for: host)] ?? SiteSettings() }
        set {
            let k = Self.key(for: host)
            all[k] = newValue.isDefault ? nil : newValue
            defaults.set(try? JSONEncoder().encode(all), forKey: key)
        }
    }

    /// Hosts where fingerprint protection is off.
    public var fingerprintExempt: Set<String> { Set(all.filter { !$0.value.fingerprintProtection }.keys) }
}

