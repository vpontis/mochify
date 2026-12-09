import Foundation

final class SettingsStore {
    private let defaults: UserDefaults

    private enum Keys {
        static let lastSyncSeq = "mochify.lastSyncSeq"
        static let lastSyncDate = "mochify.lastSyncDate"
        static let autoPlayAudio = "mochify.autoPlayAudio"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var autoPlayAudio: Bool {
        get {
            if defaults.object(forKey: Keys.autoPlayAudio) == nil { return true }
            return defaults.bool(forKey: Keys.autoPlayAudio)
        }
        set {
            defaults.set(newValue, forKey: Keys.autoPlayAudio)
        }
    }

    var serverURL: String {
        GeneratedConfig.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var apiToken: String {
        GeneratedConfig.apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var lastSyncSeq: Int64 {
        get { Int64(defaults.integer(forKey: Keys.lastSyncSeq)) }
        set { defaults.set(Int(newValue), forKey: Keys.lastSyncSeq) }
    }

    var lastSyncDate: Date? {
        get { defaults.object(forKey: Keys.lastSyncDate) as? Date }
        set { defaults.set(newValue, forKey: Keys.lastSyncDate) }
    }

    var isConfigured: Bool {
        !serverURL.isEmpty && !apiToken.isEmpty && URL(string: serverURL) != nil
    }
}
