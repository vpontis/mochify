import Foundation

/// Clean FSRS-5 spaced repetition scheduler supporting binary (Forgotten/Remembered)
/// as well as 4-point grading.
struct FSRSScheduler: Sendable {
    /// Official FSRS-5 default weights (19 parameters).
    static let defaultWeights: [Double] = [
        0.40255, 1.18385, 3.173, 15.69105,
        7.1949, 0.5345, 1.4604, 0.0046,
        1.54575, 0.1192, 1.01925, 1.9395,
        0.11, 0.29605, 2.2698, 0.2315,
        2.9898, 0.51655, 0.6621
    ]

    let w: [Double]
    let desiredRetention: Double
    let maximumIntervalDays: Int

    private let factor: Double = 19.0 / 81.0
    private let decay: Double = -0.5

    init(
        weights: [Double] = FSRSScheduler.defaultWeights,
        desiredRetention: Double = 0.9,
        maximumIntervalDays: Int = 36500
    ) {
        self.w = weights
        self.desiredRetention = desiredRetention
        self.maximumIntervalDays = maximumIntervalDays
    }

    struct ScheduleOutcome: Sendable {
        let srs: CardSRS
        let log: ReviewLog
    }

    func schedule(
        current: CardSRS?,
        cardId: String,
        direction: CardDirection = .forward,
        rating: ReviewRating,
        now: Date = Date()
    ) -> ScheduleOutcome {
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        var card = current ?? CardSRS.initial(cardId: cardId, direction: direction, nowMs: nowMs)

        let elapsedDays: Int
        if let lastReviewMs = card.lastReviewAt, card.state != .new {
            let deltaSec = max(0, Double(nowMs - lastReviewMs) / 1000.0)
            elapsedDays = Int(floor(deltaSec / 86_400.0))
        } else {
            elapsedDays = 0
        }

        let newStability: Double
        let newDifficulty: Double
        let newState: SRSState
        let scheduledDays: Int
        let dueMs: Int64
        var lapses = card.lapses

        switch card.state {
        case .new:
            let s0 = initialStability(for: rating)
            let d0 = initialDifficulty(for: rating)
            newStability = s0
            newDifficulty = d0

            switch rating {
            case .forgotten:
                newState = .learning
                scheduledDays = 0
                dueMs = nowMs + 60_000 // 1 min (re-queued in session)
            case .hard:
                newState = .learning
                scheduledDays = 0
                dueMs = nowMs + 5 * 60_000
            case .remembered:
                newState = .review
                let interval = nextInterval(stability: s0)
                scheduledDays = interval
                dueMs = nowMs + Int64(interval) * 86_400_000
            case .easy:
                newState = .review
                let interval = max(2, nextInterval(stability: s0))
                scheduledDays = interval
                dueMs = nowMs + Int64(interval) * 86_400_000
            }

        case .learning, .relearning:
            let s = max(0.1, card.stability)
            let d = card.difficulty > 0 ? card.difficulty : initialDifficulty(for: rating)
            let updatedS = shortTermStability(stability: s, rating: rating)
            let updatedD = nextDifficulty(difficulty: d, rating: rating)
            newStability = updatedS
            newDifficulty = updatedD

            switch rating {
            case .forgotten:
                newState = card.state
                scheduledDays = 0
                dueMs = nowMs + 60_000
            case .hard:
                newState = card.state
                scheduledDays = 0
                dueMs = nowMs + 10 * 60_000
            case .remembered, .easy:
                newState = .review
                let interval = max(1, nextInterval(stability: updatedS))
                scheduledDays = interval
                dueMs = nowMs + Int64(interval) * 86_400_000
            }

        case .review:
            let s = max(0.1, card.stability)
            let d = clampDifficulty(card.difficulty)
            let r = retrievability(elapsedDays: Double(elapsedDays), stability: s)
            let updatedD = nextDifficulty(difficulty: d, rating: rating)
            newDifficulty = updatedD

            if rating == .forgotten {
                lapses += 1
                let forgetS = nextForgetStability(difficulty: updatedD, stability: s, retrievability: r)
                newStability = min(forgetS, s)
                newState = .relearning
                scheduledDays = 0
                dueMs = nowMs + 60_000
            } else {
                let recallS = nextRecallStability(
                    difficulty: updatedD,
                    stability: s,
                    retrievability: r,
                    rating: rating
                )
                newStability = recallS
                newState = .review
                let interval = max(1, nextInterval(stability: recallS))
                scheduledDays = interval
                dueMs = nowMs + Int64(interval) * 86_400_000
            }
        }

        card.state = newState
        card.dueAt = dueMs
        card.stability = newStability
        card.difficulty = newDifficulty
        card.elapsedDays = elapsedDays
        card.scheduledDays = scheduledDays
        card.reps += 1
        card.lapses = lapses
        card.lastReviewAt = nowMs
        card.buriedUntil = nil
        card.updatedAt = nowMs
        card.dirty = true

        let log = ReviewLog(
            id: UUID().uuidString.lowercased(),
            cardId: cardId,
            direction: direction,
            rating: rating,
            reviewedAt: nowMs,
            elapsedDays: elapsedDays,
            scheduledDays: scheduledDays,
            stability: newStability,
            difficulty: newDifficulty,
            state: newState,
            synced: false
        )

        return ScheduleOutcome(srs: card, log: log)
    }

    static func formatInterval(days: Int) -> String {
        if days <= 0 { return "Again soon" }
        if days == 1 { return "1 day" }
        if days < 14 { return "\(days) days" }
        if days < 60 { return "\(days / 7)w" }
        if days < 365 { return "\(days / 30)mo" }
        let years = Double(days) / 365.0
        return String(format: "%.1fy", years)
    }

    // MARK: - FSRS-5 Core Equations

    private func initialStability(for rating: ReviewRating) -> Double {
        max(0.1, w[rating.rawValue - 1])
    }

    private func initialDifficulty(for rating: ReviewRating) -> Double {
        let g = Double(rating.rawValue)
        let d0 = w[4] - exp(w[5] * (g - 1.0)) + 1.0
        return clampDifficulty(d0)
    }

    private func clampDifficulty(_ d: Double) -> Double {
        min(max(d, 1.0), 10.0)
    }

    private func retrievability(elapsedDays: Double, stability: Double) -> Double {
        pow(1.0 + factor * elapsedDays / stability, decay)
    }

    private func nextInterval(stability: Double) -> Int {
        let raw = (stability / factor) * (pow(desiredRetention, 1.0 / decay) - 1.0)
        return min(max(1, Int(round(raw))), maximumIntervalDays)
    }

    private func shortTermStability(stability: Double, rating: ReviewRating) -> Double {
        let g = Double(rating.rawValue)
        return max(0.1, stability * exp(w[17] * (g - 3.0 + w[18])))
    }

    private func nextDifficulty(difficulty: Double, rating: ReviewRating) -> Double {
        let g = Double(rating.rawValue)
        let deltaD = -w[6] * (g - 3.0)
        let linearDamping = deltaD * ((10.0 - difficulty) / 9.0)
        let nextD = difficulty + linearDamping
        // Mean reversion toward initial difficulty for Easy (g = 4)
        let d0Easy = initialDifficulty(for: .easy)
        return clampDifficulty(w[7] * d0Easy + (1.0 - w[7]) * nextD)
    }

    private func nextRecallStability(
        difficulty: Double,
        stability: Double,
        retrievability: Double,
        rating: ReviewRating
    ) -> Double {
        let hardPenalty = (rating == .hard) ? w[15] : 1.0
        let easyBonus = (rating == .easy) ? w[16] : 1.0
        let multiplier = exp(w[8])
            * (11.0 - difficulty)
            * pow(stability, -w[9])
            * (exp((1.0 - retrievability) * w[10]) - 1.0)
            * hardPenalty
            * easyBonus
        return max(0.1, stability * (1.0 + multiplier))
    }

    private func nextForgetStability(
        difficulty: Double,
        stability: Double,
        retrievability: Double
    ) -> Double {
        let s = w[11]
            * pow(difficulty, -w[12])
            * (pow(stability + 1.0, w[13]) - 1.0)
            * exp((1.0 - retrievability) * w[14])
        return max(0.1, s)
    }
}
