import UIKit

final class AppContainer {
    let settings: SettingsStore
    let database: AppDatabase
    let audioStore: AudioStore
    let syncEngine: SyncEngine

    init() throws {
        self.settings = SettingsStore()
        self.database = try AppDatabase.openDefault()
        self.audioStore = AudioStore(settings: settings)
        self.syncEngine = SyncEngine(database: database, settings: settings, audioStore: audioStore)

        if settings.isConfigured {
            try? database.removeDemoData()
        } else {
            try? database.seedDemoDeckIfEmpty()
        }
    }
}
