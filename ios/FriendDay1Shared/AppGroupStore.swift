import Foundation

public final class AppGroupStore: @unchecked Sendable {
    public static let appGroupID = "group.com.friendday1.app"
    public static let defaultBackendURL = "https://day1.richlife.top"
    public static let shared = AppGroupStore()

    private enum Key {
        static let backendURL = "fd1.v04.backend_url"
        static let apiToken = "fd1.v04.api_token"
        static let watchSnapshot = "fd1.v04.watch_snapshot"
        static let advisorProvider = "fd1.v04.advisor_provider"
        static let advisorCustomModel = "fd1.v04.advisor_custom_model"
    }

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults ?? UserDefaults(suiteName: Self.appGroupID) ?? .standard
    }

    public var backendURL: String {
        get {
            let raw = defaults.string(forKey: Key.backendURL)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return raw.isEmpty ? Self.defaultBackendURL : raw
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            defaults.set(trimmed.isEmpty ? Self.defaultBackendURL : trimmed, forKey: Key.backendURL)
        }
    }

    public var apiToken: String {
        get {
            if let saved = defaults.string(forKey: Key.apiToken)?.trimmingCharacters(in: .whitespacesAndNewlines), !saved.isEmpty {
                return saved
            }
            if let bundled = Bundle.main.object(forInfoDictionaryKey: "FriendDay1APIToken") as? String {
                let trimmed = bundled.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty && !trimmed.contains("$(") {
                    return trimmed
                }
            }
            return ""
        }
        set {
            defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Key.apiToken)
        }
    }

    public var advisorProvider: AdvisorProviderOption {
        get {
            guard let raw = defaults.string(forKey: Key.advisorProvider),
                  let option = AdvisorProviderOption(rawValue: raw) else {
                return .builtin
            }
            return option
        }
        set {
            defaults.set(newValue.rawValue, forKey: Key.advisorProvider)
        }
    }

    public var advisorCustomModel: String {
        get { defaults.string(forKey: Key.advisorCustomModel) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Key.advisorCustomModel) }
    }

    public var watchSnapshot: WatchMissionSnapshot {
        get {
            guard let data = defaults.data(forKey: Key.watchSnapshot),
                  let decoded = try? decoder.decode(WatchMissionSnapshot.self, from: data) else {
                return WatchMissionSnapshot()
            }
            return decoded
        }
        set {
            if let data = try? encoder.encode(newValue) {
                defaults.set(data, forKey: Key.watchSnapshot)
            }
        }
    }
}
