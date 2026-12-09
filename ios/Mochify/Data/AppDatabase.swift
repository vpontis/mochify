import Foundation
import GRDB

final class AppDatabase {
    let dbQueue: DatabaseQueue
    private let scheduler = FSRSScheduler()

    static func openDefault() throws -> AppDatabase {
        let fm = FileManager.default
        let appSupport = try fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dbURL = appSupport.appendingPathComponent("mochify.sqlite")
        return try AppDatabase(path: dbURL.path)
    }

    init(path: String) throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        dbQueue = try DatabaseQueue(path: path, configuration: config)
        try migrator.migrate(dbQueue)
    }

    private var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1_init") { db in
            try db.execute(sql: """
                CREATE TABLE decks (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL,
                    daily_new_limit INTEGER NOT NULL DEFAULT 10,
                    auto_play_audio INTEGER NOT NULL DEFAULT 1,
                    sort_order INTEGER NOT NULL DEFAULT 0,
                    archived INTEGER NOT NULL DEFAULT 0,
                    created_at INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL,
                    deleted_at INTEGER,
                    sync_seq INTEGER NOT NULL DEFAULT 0,
                    dirty INTEGER NOT NULL DEFAULT 0
                );

                CREATE TABLE cards (
                    id TEXT PRIMARY KEY,
                    deck_id TEXT NOT NULL REFERENCES decks(id) ON DELETE CASCADE,
                    front TEXT NOT NULL,
                    back TEXT NOT NULL,
                    examples_json TEXT,
                    notes TEXT,
                    audio_text TEXT,
                    audio_key TEXT,
                    image_key TEXT,
                    tags_json TEXT NOT NULL DEFAULT '[]',
                    suspended INTEGER NOT NULL DEFAULT 0,
                    created_at INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL,
                    deleted_at INTEGER,
                    sync_seq INTEGER NOT NULL DEFAULT 0,
                    dirty INTEGER NOT NULL DEFAULT 0
                );

                CREATE INDEX idx_cards_deck ON cards (deck_id, deleted_at, suspended);

                CREATE TABLE card_srs (
                    card_id TEXT NOT NULL REFERENCES cards(id) ON DELETE CASCADE,
                    direction TEXT NOT NULL DEFAULT 'forward',
                    state TEXT NOT NULL DEFAULT 'new',
                    due_at INTEGER,
                    stability REAL NOT NULL DEFAULT 0,
                    difficulty REAL NOT NULL DEFAULT 0,
                    elapsed_days INTEGER NOT NULL DEFAULT 0,
                    scheduled_days INTEGER NOT NULL DEFAULT 0,
                    reps INTEGER NOT NULL DEFAULT 0,
                    lapses INTEGER NOT NULL DEFAULT 0,
                    last_review_at INTEGER,
                    buried_until INTEGER,
                    updated_at INTEGER NOT NULL,
                    sync_seq INTEGER NOT NULL DEFAULT 0,
                    dirty INTEGER NOT NULL DEFAULT 0,
                    PRIMARY KEY (card_id, direction)
                );

                CREATE INDEX idx_card_srs_due ON card_srs (direction, state, due_at);

                CREATE TABLE review_logs (
                    id TEXT PRIMARY KEY,
                    card_id TEXT NOT NULL,
                    direction TEXT NOT NULL DEFAULT 'forward',
                    rating INTEGER NOT NULL,
                    reviewed_at INTEGER NOT NULL,
                    elapsed_days INTEGER NOT NULL,
                    scheduled_days INTEGER NOT NULL,
                    stability REAL NOT NULL,
                    difficulty REAL NOT NULL,
                    state TEXT NOT NULL,
                    synced INTEGER NOT NULL DEFAULT 0
                );

                -- FTS5 search index synced automatically via triggers
                CREATE VIRTUAL TABLE cards_fts USING fts5(
                    card_id UNINDEXED,
                    front,
                    back,
                    notes,
                    tags_json
                );

                CREATE TRIGGER cards_ai AFTER INSERT ON cards BEGIN
                    INSERT INTO cards_fts(card_id, front, back, notes, tags_json)
                    VALUES (new.id, new.front, new.back, COALESCE(new.notes, ''), new.tags_json);
                END;

                CREATE TRIGGER cards_ad AFTER DELETE ON cards BEGIN
                    DELETE FROM cards_fts WHERE card_id = old.id;
                END;

                CREATE TRIGGER cards_au AFTER UPDATE ON cards BEGIN
                    DELETE FROM cards_fts WHERE card_id = old.id;
                    INSERT INTO cards_fts(card_id, front, back, notes, tags_json)
                    VALUES (new.id, new.front, new.back, COALESCE(new.notes, ''), new.tags_json);
                END;
            """)
        }

        return migrator
    }

    // MARK: - Queries

    func fetchDeckSummaries(nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) throws -> [DeckSummary] {
        try dbQueue.read { db in
            let decks = try Deck
                .filter(Column("deleted_at") == nil && Column("archived") == false)
                .order(Column("sort_order").asc, Column("created_at").asc)
                .fetchAll(db)

            return try decks.map { deck in
                let totalCount = try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM cards WHERE deck_id = ? AND deleted_at IS NULL",
                    arguments: [deck.id]
                ) ?? 0

                let dueCount = try Int.fetchOne(
                    db,
                    sql: """
                        SELECT COUNT(*) FROM cards c
                        INNER JOIN card_srs s ON s.card_id = c.id AND s.direction = 'forward'
                        WHERE c.deck_id = ?
                          AND c.deleted_at IS NULL
                          AND c.suspended = 0
                          AND s.state != 'new'
                          AND s.due_at IS NOT NULL
                          AND s.due_at <= ?
                          AND (s.buried_until IS NULL OR s.buried_until <= ?)
                    """,
                    arguments: [deck.id, nowMs, nowMs]
                ) ?? 0

                let newCount = try Int.fetchOne(
                    db,
                    sql: """
                        SELECT COUNT(*) FROM cards c
                        LEFT JOIN card_srs s ON s.card_id = c.id AND s.direction = 'forward'
                        WHERE c.deck_id = ?
                          AND c.deleted_at IS NULL
                          AND c.suspended = 0
                          AND (s.card_id IS NULL OR s.state = 'new')
                          AND (s.buried_until IS NULL OR s.buried_until <= ?)
                    """,
                    arguments: [deck.id, nowMs]
                ) ?? 0

                return DeckSummary(
                    deck: deck,
                    dueCount: dueCount,
                    newCount: newCount,
                    totalCount: totalCount
                )
            }
        }
    }

    func fetchDueQueue(
        deckId: String?,
        limit: Int = 100,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> [StudyItem] {
        try dbQueue.read { db in
            var sql = """
                SELECT c.*, d.name AS deck_name, d.auto_play_audio AS deck_auto_play
                FROM cards c
                INNER JOIN decks d ON d.id = c.deck_id
                INNER JOIN card_srs s ON s.card_id = c.id AND s.direction = 'forward'
                WHERE c.deleted_at IS NULL
                  AND c.suspended = 0
                  AND d.deleted_at IS NULL
                  AND d.archived = 0
                  AND s.state != 'new'
                  AND s.due_at IS NOT NULL
                  AND s.due_at <= ?
                  AND (s.buried_until IS NULL OR s.buried_until <= ?)
            """
            var args: [DatabaseValueConvertible] = [nowMs, nowMs]
            if let deckId {
                sql += " AND c.deck_id = ?"
                args.append(deckId)
            }
            sql += " ORDER BY s.due_at ASC LIMIT ?"
            args.append(limit)

            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args))
            return try rows.map { row in
                let card = try Card(row: row)
                let deckName: String = row["deck_name"]
                let autoPlay: Bool = row["deck_auto_play"]
                let srs = try CardSRS
                    .filter(Column("card_id") == card.id && Column("direction") == CardDirection.forward.rawValue)
                    .fetchOne(db)
                return StudyItem(card: card, deckName: deckName, autoPlayAudio: autoPlay, srs: srs)
            }
        }
    }

    /// Returns today's combined review queue: all due cards plus each active deck's
    /// remaining daily new-card allowance (deck.dailyNewLimit - new cards introduced today).
    func fetchTodayQueue(
        deckId: String?,
        now: Date = Date()
    ) throws -> [StudyItem] {
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let startOfTodayMs = Int64(Calendar.current.startOfDay(for: now).timeIntervalSince1970 * 1000)

        let dueItems = try fetchDueQueue(deckId: deckId, limit: 200, nowMs: nowMs)

        let newItems: [StudyItem] = try dbQueue.read { db in
            let decks: [Deck]
            if let deckId {
                decks = try Deck
                    .filter(Column("id") == deckId && Column("deleted_at") == nil && Column("archived") == false)
                    .fetchAll(db)
            } else {
                decks = try Deck
                    .filter(Column("deleted_at") == nil && Column("archived") == false)
                    .order(Column("sort_order").asc, Column("created_at").asc)
                    .fetchAll(db)
            }

            var collected: [StudyItem] = []
            for deck in decks where deck.dailyNewLimit > 0 {
                let introducedToday = try Int.fetchOne(
                    db,
                    sql: """
                        SELECT COUNT(*) FROM (
                            SELECT card_id, MIN(reviewed_at) AS first_review
                            FROM review_logs
                            WHERE direction = 'forward'
                            GROUP BY card_id
                        ) r
                        INNER JOIN cards c ON c.id = r.card_id
                        WHERE c.deck_id = ?
                          AND c.deleted_at IS NULL
                          AND r.first_review >= ?
                    """,
                    arguments: [deck.id, startOfTodayMs]
                ) ?? 0

                let remaining = max(0, deck.dailyNewLimit - introducedToday)
                guard remaining > 0 else { continue }

                let rows = try Row.fetchAll(
                    db,
                    sql: """
                        SELECT c.* FROM cards c
                        LEFT JOIN card_srs s ON s.card_id = c.id AND s.direction = 'forward'
                        WHERE c.deck_id = ?
                          AND c.deleted_at IS NULL
                          AND c.suspended = 0
                          AND (s.card_id IS NULL OR s.state = 'new')
                          AND (s.buried_until IS NULL OR s.buried_until <= ?)
                        ORDER BY c.created_at ASC
                        LIMIT ?
                    """,
                    arguments: [deck.id, nowMs, remaining]
                )

                for row in rows {
                    let card = try Card(row: row)
                    collected.append(StudyItem(
                        card: card,
                        deckName: deck.name,
                        autoPlayAudio: deck.autoPlayAudio,
                        srs: nil
                    ))
                }
            }
            return collected
        }

        return dueItems + newItems
    }

    func fetchNewQueue(
        deckId: String?,
        limit: Int = 10,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> [StudyItem] {
        try dbQueue.read { db in
            var sql = """
                SELECT c.*, d.name AS deck_name, d.auto_play_audio AS deck_auto_play
                FROM cards c
                INNER JOIN decks d ON d.id = c.deck_id
                LEFT JOIN card_srs s ON s.card_id = c.id AND s.direction = 'forward'
                WHERE c.deleted_at IS NULL
                  AND c.suspended = 0
                  AND d.deleted_at IS NULL
                  AND d.archived = 0
                  AND (s.card_id IS NULL OR s.state = 'new')
                  AND (s.buried_until IS NULL OR s.buried_until <= ?)
            """
            var args: [DatabaseValueConvertible] = [nowMs]
            if let deckId {
                sql += " AND c.deck_id = ?"
                args.append(deckId)
            }
            sql += " ORDER BY c.created_at ASC LIMIT ?"
            args.append(limit)

            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args))
            return rows.map { row in
                let card = try! Card(row: row)
                let deckName: String = row["deck_name"]
                let autoPlay: Bool = row["deck_auto_play"]
                return StudyItem(card: card, deckName: deckName, autoPlayAudio: autoPlay, srs: nil)
            }
        }
    }

    func searchCards(
        query: String,
        deckId: String?,
        filter: CardFilter,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> [(card: Card, srs: CardSRS?)] {
        try dbQueue.read { db in
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            var conditions: [String] = ["c.deleted_at IS NULL"]
            var args: [DatabaseValueConvertible] = []

            if let deckId {
                conditions.append("c.deck_id = ?")
                args.append(deckId)
            }

            switch filter {
            case .all:
                break
            case .due:
                conditions.append("c.suspended = 0")
                conditions.append("s.state != 'new' AND s.due_at IS NOT NULL AND s.due_at <= ?")
                args.append(nowMs)
            case .new:
                conditions.append("c.suspended = 0")
                conditions.append("(s.card_id IS NULL OR s.state = 'new')")
            }

            let joinFTS: String
            if !trimmed.isEmpty {
                let sanitized = trimmed
                    .components(separatedBy: CharacterSet.alphanumerics.inverted)
                    .filter { !$0.isEmpty }
                    .map { "\($0)*" }
                    .joined(separator: " ")

                if !sanitized.isEmpty {
                    joinFTS = "INNER JOIN cards_fts fts ON fts.card_id = c.id"
                    conditions.append("cards_fts MATCH ?")
                    args.append(sanitized)
                } else {
                    joinFTS = ""
                }
            } else {
                joinFTS = ""
            }

            let sql = """
                SELECT
                    c.*,
                    s.state AS srs_state,
                    s.due_at AS srs_due_at,
                    s.scheduled_days AS srs_scheduled_days
                FROM cards c
                \(joinFTS)
                LEFT JOIN card_srs s ON s.card_id = c.id AND s.direction = 'forward'
                WHERE \(conditions.joined(separator: " AND "))
                ORDER BY c.created_at ASC
                LIMIT 300
            """

            let fetchedRows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args))
            return try fetchedRows.map { row in
                let card = try Card(row: row)
                let srsStateRaw: String? = row["srs_state"]
                let srs: CardSRS?
                if let raw = srsStateRaw, let state = SRSState(rawValue: raw) {
                    srs = CardSRS(
                        cardId: card.id,
                        direction: .forward,
                        state: state,
                        dueAt: row["srs_due_at"],
                        stability: 0,
                        difficulty: 0,
                        elapsedDays: 0,
                        scheduledDays: row["srs_scheduled_days"] ?? 0,
                        reps: 0,
                        lapses: 0,
                        lastReviewAt: nil,
                        buriedUntil: nil,
                        updatedAt: 0,
                        syncSeq: 0,
                        dirty: false
                    )
                } else {
                    srs = nil
                }
                return (card, srs)
            }
        }
    }

    func fetchUpcomingAudioKeys(limitPerDeck: Int = 20) throws -> [String] {
        try dbQueue.read { db in
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            let dueKeys = try String.fetchAll(
                db,
                sql: """
                    SELECT DISTINCT c.audio_key FROM cards c
                    INNER JOIN card_srs s ON s.card_id = c.id AND s.direction = 'forward'
                    WHERE c.deleted_at IS NULL
                      AND c.suspended = 0
                      AND c.audio_key IS NOT NULL
                      AND s.state != 'new'
                      AND s.due_at <= ?
                    LIMIT 100
                """,
                arguments: [nowMs + 86_400_000]
            )
            let newKeys = try String.fetchAll(
                db,
                sql: """
                    SELECT DISTINCT c.audio_key FROM cards c
                    LEFT JOIN card_srs s ON s.card_id = c.id AND s.direction = 'forward'
                    WHERE c.deleted_at IS NULL
                      AND c.suspended = 0
                      AND c.audio_key IS NOT NULL
                      AND (s.card_id IS NULL OR s.state = 'new')
                    ORDER BY c.created_at ASC
                    LIMIT ?
                """,
                arguments: [limitPerDeck * 2]
            )
            return Array(Set(dueKeys + newKeys))
        }
    }

    // MARK: - Review & Card Mutations

    func recordReview(
        item: StudyItem,
        rating: ReviewRating,
        wasRequeued: Bool,
        now: Date = Date()
    ) throws -> (outcome: FSRSScheduler.ScheduleOutcome, undo: UndoSnapshot) {
        try dbQueue.write { db in
            let existing = try CardSRS
                .filter(Column("card_id") == item.card.id && Column("direction") == CardDirection.forward.rawValue)
                .fetchOne(db)

            let outcome = scheduler.schedule(
                current: existing,
                cardId: item.card.id,
                direction: .forward,
                rating: rating,
                now: now
            )

            try outcome.srs.save(db)
            try outcome.log.insert(db)

            let undo = UndoSnapshot(
                cardId: item.card.id,
                direction: .forward,
                previousSRS: existing,
                reviewLogId: outcome.log.id,
                studyItem: item,
                wasRequeued: wasRequeued
            )
            return (outcome, undo)
        }
    }

    func undoReview(_ snapshot: UndoSnapshot) throws {
        try dbQueue.write { db in
            try ReviewLog
                .filter(Column("id") == snapshot.reviewLogId)
                .deleteAll(db)

            if var previous = snapshot.previousSRS {
                previous.updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
                previous.dirty = true
                try previous.save(db)
            } else {
                // Card was brand-new before this review: reset back to .new state
                let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                var reset = CardSRS.initial(cardId: snapshot.cardId, direction: snapshot.direction, nowMs: nowMs)
                reset.dirty = true
                try reset.save(db)
            }
        }
    }

    func buryCardForToday(cardId: String) throws {
        let now = Date()
        let tomorrow = Calendar.current.startOfDay(for: Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now)
        let tomorrowMs = Int64(tomorrow.timeIntervalSince1970 * 1000)
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)

        try dbQueue.write { db in
            var srs = try CardSRS
                .filter(Column("card_id") == cardId && Column("direction") == CardDirection.forward.rawValue)
                .fetchOne(db) ?? CardSRS.initial(cardId: cardId, direction: .forward, nowMs: nowMs)
            srs.buriedUntil = tomorrowMs
            srs.updatedAt = nowMs
            srs.dirty = true
            try srs.save(db)
        }
    }

    func saveCard(_ card: Card) throws {
        try dbQueue.write { db in
            var mutable = card
            mutable.updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
            mutable.dirty = true
            try mutable.save(db)
        }
    }

    func resetCardSRS(cardId: String) throws {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        try dbQueue.write { db in
            var reset = CardSRS.initial(cardId: cardId, direction: .forward, nowMs: nowMs)
            reset.dirty = true
            try reset.save(db)
        }
    }

    func saveDeck(_ deck: Deck) throws {
        try dbQueue.write { db in
            var mutable = deck
            mutable.updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
            mutable.dirty = true
            try mutable.save(db)
        }
    }

    // MARK: - Sync Support

    func fetchPendingMutations() throws -> (decks: [Deck], cards: [Card], cardSrs: [CardSRS], reviewLogs: [ReviewLog]) {
        try dbQueue.read { db in
            let decks = try Deck.filter(Column("dirty") == true).fetchAll(db)
            let cards = try Card.filter(Column("dirty") == true).fetchAll(db)
            let srs = try CardSRS.filter(Column("dirty") == true).fetchAll(db)
            let logs = try ReviewLog.filter(Column("synced") == false).fetchAll(db)
            return (decks, cards, srs, logs)
        }
    }

    func applySyncResult(
        pushedDeckIds: [String],
        pushedCardIds: [String],
        pushedSRSKeys: [(String, CardDirection)],
        pushedLogIds: [String],
        incomingDecks: [Deck],
        incomingCards: [Card],
        incomingSRS: [CardSRS]
    ) throws {
        try dbQueue.write { db in
            for id in pushedDeckIds {
                try db.execute(sql: "UPDATE decks SET dirty = 0 WHERE id = ?", arguments: [id])
            }
            for id in pushedCardIds {
                try db.execute(sql: "UPDATE cards SET dirty = 0 WHERE id = ?", arguments: [id])
            }
            for (cardId, dir) in pushedSRSKeys {
                try db.execute(
                    sql: "UPDATE card_srs SET dirty = 0 WHERE card_id = ? AND direction = ?",
                    arguments: [cardId, dir.rawValue]
                )
            }
            for id in pushedLogIds {
                try db.execute(sql: "UPDATE review_logs SET synced = 1 WHERE id = ?", arguments: [id])
            }

            for deck in incomingDecks {
                try deck.save(db)
            }
            for card in incomingCards {
                try card.save(db)
            }
            for srs in incomingSRS {
                try srs.save(db)
            }
        }
    }

    func removeDemoData() throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM decks WHERE id LIKE 'demo-%'")
        }
    }

    // MARK: - Demo Seed (for offline UI testing in Simulator)

    func seedDemoDeckIfEmpty() throws {
        let count = try dbQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM decks WHERE deleted_at IS NULL") ?? 0
        }
        guard count == 0 else { return }

        let now = Int64(Date().timeIntervalSince1970 * 1000)
        try dbQueue.write { db in
            let swedishDeck = Deck(
                id: "demo-swedish",
                name: "Swedish (Sample)",
                dailyNewLimit: 10,
                autoPlayAudio: true,
                sortOrder: 0,
                archived: false,
                createdAt: now,
                updatedAt: now,
                deletedAt: nil,
                syncSeq: 0,
                dirty: false
            )
            let factsDeck = Deck(
                id: "demo-facts",
                name: "General Facts (Sample)",
                dailyNewLimit: 10,
                autoPlayAudio: false,
                sortOrder: 1,
                archived: false,
                createdAt: now + 1,
                updatedAt: now + 1,
                deletedAt: nil,
                syncSeq: 0,
                dirty: false
            )
            try swedishDeck.insert(db)
            try factsDeck.insert(db)

            let samples: [(String, String, String, String, [CardExample], String?, String?)] = [
                (
                    "demo-1", "demo-swedish", "rivstart", "flying start; explosive start",
                    [
                        CardExample(text: "Vi fick en rivstart i projektet och höll tidsplanen.", translation: "We got off to a flying start in the project and kept the schedule."),
                        CardExample(text: "Bilen gjorde en rivstart vid grönt och däcken tjöt.", translation: "The car shot off at green and the tires squealed.")
                    ],
                    "en rivstart, rivstarten, rivstarter, rivstarterna",
                    "Vi fick en rivstart i projektet och höll tidsplanen."
                ),
                (
                    "demo-2", "demo-swedish", "kapitel", "chapter",
                    [
                        CardExample(text: "Jag läste tre kapitel innan jag somnade.", translation: "I read three chapters before I fell asleep."),
                        CardExample(text: "Det här kapitlet förklarar grunderna.", translation: "This chapter explains the basics.")
                    ],
                    "ett kapitel, kapitlet, kapitel, kapitlen",
                    "Jag läste tre kapitel innan jag somnade."
                ),
                (
                    "demo-3", "demo-swedish", "att kunna", "can; to be able to",
                    [
                        CardExample(text: "Kan du hjälpa mig med det här?", translation: "Can you help me with this?"),
                        CardExample(text: "Jag kan komma imorgon.", translation: "I can come tomorrow.")
                    ],
                    "kan / kunde / kunnat (modal verb)",
                    "Kan du hjälpa mig med det här? Jag kan komma imorgon."
                ),
                (
                    "demo-4", "demo-facts", "What year was Stockholm officially founded?", "1252",
                    [],
                    "First mentioned in Birger Jarl's protection letter.",
                    nil
                ),
                (
                    "demo-5", "demo-facts", "ephemeral", "lasting for a very short time",
                    [
                        CardExample(text: "Fashions are ephemeral, changing with every season.", translation: nil)
                    ],
                    "From Greek ephēmeros ('lasting only a day').",
                    nil
                ),
            ]

            for (idx, item) in samples.enumerated() {
                var card = Card(
                    id: item.0,
                    deckId: item.1,
                    front: item.2,
                    back: item.3,
                    examplesJson: nil,
                    notes: item.5,
                    audioText: item.6,
                    audioKey: nil,
                    imageKey: nil,
                    tagsJson: "[]",
                    suspended: false,
                    createdAt: now + Int64(idx * 10),
                    updatedAt: now + Int64(idx * 10),
                    deletedAt: nil,
                    syncSeq: 0,
                    dirty: false
                )
                card.setExamples(item.4)
                try card.insert(db)
            }
        }
    }
}
