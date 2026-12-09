import Foundation
import GRDB

struct CardExample: Codable, Hashable, Sendable {
    var text: String
    var translation: String?
}

enum SRSState: String, Codable, Sendable {
    case new
    case learning
    case review
    case relearning
}

enum CardDirection: String, Codable, Sendable {
    case forward
    case reverse
}

enum ReviewRating: Int, Codable, Sendable {
    case forgotten = 1  // FSRS Again
    case hard = 2
    case remembered = 3 // FSRS Good
    case easy = 4
}

struct Deck: Codable, FetchableRecord, PersistableRecord, Hashable, Sendable {
    static let databaseTableName = "decks"

    var id: String
    var name: String
    var dailyNewLimit: Int
    var autoPlayAudio: Bool
    var sortOrder: Int
    var archived: Bool
    var createdAt: Int64
    var updatedAt: Int64
    var deletedAt: Int64?
    var syncSeq: Int64
    var dirty: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case dailyNewLimit = "daily_new_limit"
        case autoPlayAudio = "auto_play_audio"
        case sortOrder = "sort_order"
        case archived
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case syncSeq = "sync_seq"
        case dirty
    }
}

struct Card: Codable, FetchableRecord, PersistableRecord, Hashable, Sendable {
    static let databaseTableName = "cards"

    var id: String
    var deckId: String
    var front: String
    var back: String
    var examplesJson: String?
    var notes: String?
    var audioText: String?
    var audioKey: String?
    var imageKey: String?
    var tagsJson: String
    var suspended: Bool
    var createdAt: Int64
    var updatedAt: Int64
    var deletedAt: Int64?
    var syncSeq: Int64
    var dirty: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case deckId = "deck_id"
        case front
        case back
        case examplesJson = "examples_json"
        case notes
        case audioText = "audio_text"
        case audioKey = "audio_key"
        case imageKey = "image_key"
        case tagsJson = "tags_json"
        case suspended
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case syncSeq = "sync_seq"
        case dirty
    }

    var examples: [CardExample] {
        guard let json = examplesJson, let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([CardExample].self, from: data)) ?? []
    }

    var tags: [String] {
        guard let data = tagsJson.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    mutating func setExamples(_ items: [CardExample]) {
        if items.isEmpty {
            examplesJson = nil
        } else if let data = try? JSONEncoder().encode(items),
                  let str = String(data: data, encoding: .utf8) {
            examplesJson = str
        }
    }

    mutating func setTags(_ tags: [String]) {
        if let data = try? JSONEncoder().encode(tags),
           let str = String(data: data, encoding: .utf8) {
            tagsJson = str
        } else {
            tagsJson = "[]"
        }
    }
}

struct CardSRS: Codable, FetchableRecord, PersistableRecord, Hashable, Sendable {
    static let databaseTableName = "card_srs"

    var cardId: String
    var direction: CardDirection
    var state: SRSState
    var dueAt: Int64?
    var stability: Double
    var difficulty: Double
    var elapsedDays: Int
    var scheduledDays: Int
    var reps: Int
    var lapses: Int
    var lastReviewAt: Int64?
    var buriedUntil: Int64?
    var updatedAt: Int64
    var syncSeq: Int64
    var dirty: Bool

    enum CodingKeys: String, CodingKey {
        case cardId = "card_id"
        case direction
        case state
        case dueAt = "due_at"
        case stability
        case difficulty
        case elapsedDays = "elapsed_days"
        case scheduledDays = "scheduled_days"
        case reps
        case lapses
        case lastReviewAt = "last_review_at"
        case buriedUntil = "buried_until"
        case updatedAt = "updated_at"
        case syncSeq = "sync_seq"
        case dirty
    }

    static func initial(cardId: String, direction: CardDirection = .forward, nowMs: Int64) -> CardSRS {
        CardSRS(
            cardId: cardId,
            direction: direction,
            state: .new,
            dueAt: nil,
            stability: 0,
            difficulty: 0,
            elapsedDays: 0,
            scheduledDays: 0,
            reps: 0,
            lapses: 0,
            lastReviewAt: nil,
            buriedUntil: nil,
            updatedAt: nowMs,
            syncSeq: 0,
            dirty: false
        )
    }
}

struct ReviewLog: Codable, FetchableRecord, PersistableRecord, Hashable, Sendable {
    static let databaseTableName = "review_logs"

    var id: String
    var cardId: String
    var direction: CardDirection
    var rating: ReviewRating
    var reviewedAt: Int64
    var elapsedDays: Int
    var scheduledDays: Int
    var stability: Double
    var difficulty: Double
    var state: SRSState
    var synced: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case cardId = "card_id"
        case direction
        case rating
        case reviewedAt = "reviewed_at"
        case elapsedDays = "elapsed_days"
        case scheduledDays = "scheduled_days"
        case stability
        case difficulty
        case state
        case synced
    }
}

struct DeckSummary: Hashable, Sendable {
    let deck: Deck
    let dueCount: Int
    let newCount: Int
    let totalCount: Int
}

struct StudyItem: Hashable, Sendable {
    let card: Card
    let deckName: String
    let autoPlayAudio: Bool
    let srs: CardSRS?
}

struct UndoSnapshot: Sendable {
    let cardId: String
    let direction: CardDirection
    let previousSRS: CardSRS?
    let reviewLogId: String
    let studyItem: StudyItem
    let wasRequeued: Bool
}

enum CardFilter: Int, CaseIterable {
    case all = 0
    case due
    case new

    var title: String {
        switch self {
        case .all: return "All"
        case .due: return "Due"
        case .new: return "New"
        }
    }
}
