import Foundation

enum SyncError: LocalizedError {
    case notConfigured
    case invalidURL
    case serverError(Int, String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Configure your server URL and API token in Settings."
        case .invalidURL:
            return "Invalid server URL."
        case .serverError(let code, let body):
            return "Sync failed (\(code)): \(body)"
        }
    }
}

final class SyncEngine {
    private let database: AppDatabase
    private let settings: SettingsStore
    private let audioStore: AudioStore
    private let session: URLSession
    private let lock = NSLock()
    private var isSyncing = false

    init(
        database: AppDatabase,
        settings: SettingsStore,
        audioStore: AudioStore,
        session: URLSession = .shared
    ) {
        self.database = database
        self.settings = settings
        self.audioStore = audioStore
        self.session = session
    }

    struct SyncSummary {
        let pushedCount: Int
        let pulledDecks: Int
        let pulledCards: Int
        let pulledSRS: Int
        let latestSeq: Int64

        var hasChanges: Bool {
            pushedCount > 0 || pulledDecks > 0 || pulledCards > 0 || pulledSRS > 0
        }
    }

    func sync() async throws -> SyncSummary {
        guard settings.isConfigured else { throw SyncError.notConfigured }

        let shouldProceed: Bool = lock.withLock {
            if isSyncing { return false }
            isSyncing = true
            return true
        }
        guard shouldProceed else {
            return SyncSummary(
                pushedCount: 0,
                pulledDecks: 0,
                pulledCards: 0,
                pulledSRS: 0,
                latestSeq: settings.lastSyncSeq
            )
        }
        defer {
            lock.withLock { isSyncing = false }
        }

        let base = settings.serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/sync") else { throw SyncError.invalidURL }

        let pending = try database.fetchPendingMutations()
        let requestBody = WireSyncRequest(
            sinceSeq: settings.lastSyncSeq,
            mutations: WireMutations(
                decks: pending.decks.map(WireDeck.init),
                cards: pending.cards.map(WireCard.init),
                cardSrs: pending.cardSrs.map(WireCardSRS.init),
                reviewLogs: pending.reviewLogs.map(WireReviewLog.init)
            )
        )

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(settings.apiToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(requestBody)

        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw SyncError.serverError(http.statusCode, text)
        }

        let decoded = try JSONDecoder().decode(WireSyncResponse.self, from: data)

        try database.applySyncResult(
            pushedDeckIds: pending.decks.map(\.id),
            pushedCardIds: pending.cards.map(\.id),
            pushedSRSKeys: pending.cardSrs.map { ($0.cardId, $0.direction) },
            pushedLogIds: pending.reviewLogs.map(\.id),
            incomingDecks: decoded.changes.decks.map { $0.toModel() },
            incomingCards: decoded.changes.cards.map { $0.toModel() },
            incomingSRS: decoded.changes.cardSrs.map { $0.toModel() }
        )

        settings.lastSyncSeq = decoded.latestSeq
        settings.lastSyncDate = Date()

        // Prefetch upcoming ElevenLabs audio clips in the background
        if let keys = try? database.fetchUpcomingAudioKeys(limitPerDeck: 20), !keys.isEmpty {
            let store = audioStore
            Task.detached(priority: .utility) {
                await store.prefetch(keys: keys)
            }
        }

        let pushed = pending.decks.count + pending.cards.count + pending.cardSrs.count + pending.reviewLogs.count
        return SyncSummary(
            pushedCount: pushed,
            pulledDecks: decoded.changes.decks.count,
            pulledCards: decoded.changes.cards.count,
            pulledSRS: decoded.changes.cardSrs.count,
            latestSeq: decoded.latestSeq
        )
    }
}

// MARK: - Wire DTOs (matching server/src/types.ts)

private struct WireSyncRequest: Encodable {
    let sinceSeq: Int64
    let mutations: WireMutations
}

private struct WireMutations: Encodable {
    let decks: [WireDeck]
    let cards: [WireCard]
    let cardSrs: [WireCardSRS]
    let reviewLogs: [WireReviewLog]
}

private struct WireSyncResponse: Decodable {
    let latestSeq: Int64
    let changes: WireChanges
}

private struct WireChanges: Decodable {
    let decks: [WireDeck]
    let cards: [WireCard]
    let cardSrs: [WireCardSRS]
}

private struct WireDeck: Codable {
    let id: String
    let name: String
    let dailyNewLimit: Int
    let autoPlayAudio: Bool
    let sortOrder: Int
    let archived: Bool
    let createdAt: Int64
    let updatedAt: Int64
    let deletedAt: Int64?
    let syncSeq: Int64?

    init(_ model: Deck) {
        self.id = model.id
        self.name = model.name
        self.dailyNewLimit = model.dailyNewLimit
        self.autoPlayAudio = model.autoPlayAudio
        self.sortOrder = model.sortOrder
        self.archived = model.archived
        self.createdAt = model.createdAt
        self.updatedAt = model.updatedAt
        self.deletedAt = model.deletedAt
        self.syncSeq = model.syncSeq
    }

    func toModel() -> Deck {
        Deck(
            id: id,
            name: name,
            dailyNewLimit: dailyNewLimit,
            autoPlayAudio: autoPlayAudio,
            sortOrder: sortOrder,
            archived: archived,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt,
            syncSeq: syncSeq ?? 0,
            dirty: false
        )
    }
}

private struct WireCard: Codable {
    let id: String
    let deckId: String
    let front: String
    let back: String
    let examples: [CardExample]?
    let notes: String?
    let audioText: String?
    let audioKey: String?
    let imageKey: String?
    let tags: [String]
    let suspended: Bool
    let createdAt: Int64
    let updatedAt: Int64
    let deletedAt: Int64?
    let syncSeq: Int64?

    init(_ model: Card) {
        self.id = model.id
        self.deckId = model.deckId
        self.front = model.front
        self.back = model.back
        let ex = model.examples
        self.examples = ex.isEmpty ? nil : ex
        self.notes = model.notes
        self.audioText = model.audioText
        self.audioKey = model.audioKey
        self.imageKey = model.imageKey
        self.tags = model.tags
        self.suspended = model.suspended
        self.createdAt = model.createdAt
        self.updatedAt = model.updatedAt
        self.deletedAt = model.deletedAt
        self.syncSeq = model.syncSeq
    }

    func toModel() -> Card {
        var card = Card(
            id: id,
            deckId: deckId,
            front: front,
            back: back,
            examplesJson: nil,
            notes: notes,
            audioText: audioText,
            audioKey: audioKey,
            imageKey: imageKey,
            tagsJson: "[]",
            suspended: suspended,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt,
            syncSeq: syncSeq ?? 0,
            dirty: false
        )
        if let examples { card.setExamples(examples) }
        card.setTags(tags)
        return card
    }
}

private struct WireCardSRS: Codable {
    let cardId: String
    let direction: CardDirection
    let state: SRSState
    let dueAt: Int64?
    let stability: Double
    let difficulty: Double
    let elapsedDays: Int
    let scheduledDays: Int
    let reps: Int
    let lapses: Int
    let lastReviewAt: Int64?
    let buriedUntil: Int64?
    let updatedAt: Int64
    let syncSeq: Int64?

    init(_ model: CardSRS) {
        self.cardId = model.cardId
        self.direction = model.direction
        self.state = model.state
        self.dueAt = model.dueAt
        self.stability = model.stability
        self.difficulty = model.difficulty
        self.elapsedDays = model.elapsedDays
        self.scheduledDays = model.scheduledDays
        self.reps = model.reps
        self.lapses = model.lapses
        self.lastReviewAt = model.lastReviewAt
        self.buriedUntil = model.buriedUntil
        self.updatedAt = model.updatedAt
        self.syncSeq = model.syncSeq
    }

    func toModel() -> CardSRS {
        CardSRS(
            cardId: cardId,
            direction: direction,
            state: state,
            dueAt: dueAt,
            stability: stability,
            difficulty: difficulty,
            elapsedDays: elapsedDays,
            scheduledDays: scheduledDays,
            reps: reps,
            lapses: lapses,
            lastReviewAt: lastReviewAt,
            buriedUntil: buriedUntil,
            updatedAt: updatedAt,
            syncSeq: syncSeq ?? 0,
            dirty: false
        )
    }
}

private struct WireReviewLog: Encodable {
    let id: String
    let cardId: String
    let direction: CardDirection
    let rating: Int
    let reviewedAt: Int64
    let elapsedDays: Int
    let scheduledDays: Int
    let stability: Double
    let difficulty: Double
    let state: SRSState

    init(_ model: ReviewLog) {
        self.id = model.id
        self.cardId = model.cardId
        self.direction = model.direction
        self.rating = model.rating.rawValue
        self.reviewedAt = model.reviewedAt
        self.elapsedDays = model.elapsedDays
        self.scheduledDays = model.scheduledDays
        self.stability = model.stability
        self.difficulty = model.difficulty
        self.state = model.state
    }
}
