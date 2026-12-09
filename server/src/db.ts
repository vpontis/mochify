import type {
  CardDTO,
  CardPayload,
  CardSRSDTO,
  CardSRSPayload,
  DeckDTO,
  DeckPayload,
  Example,
  ReviewLogPayload,
  SyncResponse,
} from "./types";

interface DeckRow {
  id: string;
  user_id: string;
  name: string;
  daily_new_limit: number;
  auto_play_audio: number;
  sort_order: number;
  archived: number;
  created_at: number;
  updated_at: number;
  deleted_at: number | null;
  sync_seq: number;
}

interface CardRow {
  id: string;
  user_id: string;
  deck_id: string;
  front: string;
  back: string;
  examples_json: string | null;
  notes: string | null;
  audio_text: string | null;
  audio_key: string | null;
  image_key: string | null;
  tags_json: string;
  suspended: number;
  created_at: number;
  updated_at: number;
  deleted_at: number | null;
  sync_seq: number;
}

interface CardSRSRow {
  card_id: string;
  direction: "forward" | "reverse";
  user_id: string;
  state: "new" | "learning" | "review" | "relearning";
  due_at: number | null;
  stability: number;
  difficulty: number;
  elapsed_days: number;
  scheduled_days: number;
  reps: number;
  lapses: number;
  last_review_at: number | null;
  buried_until: number | null;
  updated_at: number;
  sync_seq: number;
}

function mapDeckRow(row: DeckRow): DeckDTO {
  return {
    id: row.id,
    name: row.name,
    dailyNewLimit: row.daily_new_limit,
    autoPlayAudio: row.auto_play_audio === 1,
    sortOrder: row.sort_order,
    archived: row.archived === 1,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
    deletedAt: row.deleted_at,
    syncSeq: row.sync_seq,
  };
}

function mapCardRow(row: CardRow): CardDTO {
  let examples: Example[] | null = null;
  if (row.examples_json) {
    try {
      examples = JSON.parse(row.examples_json) as Example[];
    } catch {
      examples = null;
    }
  }
  let tags: string[] = [];
  try {
    tags = JSON.parse(row.tags_json) as string[];
  } catch {
    tags = [];
  }
  return {
    id: row.id,
    deckId: row.deck_id,
    front: row.front,
    back: row.back,
    examples,
    notes: row.notes,
    audioText: row.audio_text,
    audioKey: row.audio_key,
    imageKey: row.image_key,
    tags,
    suspended: row.suspended === 1,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
    deletedAt: row.deleted_at,
    syncSeq: row.sync_seq,
  };
}

function mapCardSRSRow(row: CardSRSRow): CardSRSDTO {
  return {
    cardId: row.card_id,
    direction: row.direction,
    state: row.state,
    dueAt: row.due_at,
    stability: row.stability,
    difficulty: row.difficulty,
    elapsedDays: row.elapsed_days,
    scheduledDays: row.scheduled_days,
    reps: row.reps,
    lapses: row.lapses,
    lastReviewAt: row.last_review_at,
    buriedUntil: row.buried_until,
    updatedAt: row.updated_at,
    syncSeq: row.sync_seq,
  };
}

/**
 * Atomically reserves a contiguous range of monotonic sync_seq values for a user.
 * Returns the starting sequence number for the reserved block.
 */
async function reserveSeqBlock(
  db: D1Database,
  userId: string,
  count: number,
): Promise<number> {
  await db
    .prepare(
      "INSERT OR IGNORE INTO sync_meta (user_id, last_seq) VALUES (?1, 0)",
    )
    .bind(userId)
    .run();

  if (count <= 0) {
    const row = await db
      .prepare("SELECT last_seq FROM sync_meta WHERE user_id = ?1")
      .bind(userId)
      .first<{ last_seq: number }>();
    return row?.last_seq ?? 0;
  }

  const row = await db
    .prepare(
      "UPDATE sync_meta SET last_seq = last_seq + ?1 WHERE user_id = ?2 RETURNING last_seq",
    )
    .bind(count, userId)
    .first<{ last_seq: number }>();

  const endSeq = row?.last_seq ?? count;
  return endSeq - count + 1;
}

async function runInBatches(
  db: D1Database,
  statements: D1PreparedStatement[],
  chunkSize = 100,
): Promise<void> {
  for (let i = 0; i < statements.length; i += chunkSize) {
    const chunk = statements.slice(i, i + chunkSize);
    if (chunk.length > 0) {
      await db.batch(chunk);
    }
  }
}

export async function applyMutations({
  db,
  userId,
  decks = [],
  cards = [],
  cardSrs = [],
  reviewLogs = [],
}: {
  db: D1Database;
  userId: string;
  decks?: DeckPayload[];
  cards?: CardPayload[];
  cardSrs?: CardSRSPayload[];
  reviewLogs?: ReviewLogPayload[];
}): Promise<number> {
  const totalCount =
    decks.length + cards.length + cardSrs.length + reviewLogs.length;

  let nextSeq = await reserveSeqBlock(db, userId, totalCount);
  if (totalCount === 0) {
    return nextSeq;
  }

  const statements: D1PreparedStatement[] = [];

  for (const deck of decks) {
    const seq = nextSeq++;
    statements.push(
      db
        .prepare(
          `INSERT INTO decks (
            id, user_id, name, daily_new_limit, auto_play_audio,
            sort_order, archived, created_at, updated_at, deleted_at, sync_seq
          ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)
          ON CONFLICT(id) DO UPDATE SET
            name = excluded.name,
            daily_new_limit = excluded.daily_new_limit,
            auto_play_audio = excluded.auto_play_audio,
            sort_order = excluded.sort_order,
            archived = excluded.archived,
            updated_at = excluded.updated_at,
            deleted_at = excluded.deleted_at,
            sync_seq = excluded.sync_seq
          WHERE decks.user_id = excluded.user_id
            AND excluded.updated_at >= decks.updated_at`,
        )
        .bind(
          deck.id,
          userId,
          deck.name,
          deck.dailyNewLimit,
          deck.autoPlayAudio ? 1 : 0,
          deck.sortOrder,
          deck.archived ? 1 : 0,
          deck.createdAt,
          deck.updatedAt,
          deck.deletedAt ?? null,
          seq,
        ),
    );
  }

  for (const card of cards) {
    const seq = nextSeq++;
    statements.push(
      db
        .prepare(
          `INSERT INTO cards (
            id, user_id, deck_id, front, back, examples_json, notes,
            audio_text, audio_key, image_key, tags_json, suspended,
            created_at, updated_at, deleted_at, sync_seq
          ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16)
          ON CONFLICT(id) DO UPDATE SET
            deck_id = excluded.deck_id,
            front = excluded.front,
            back = excluded.back,
            examples_json = excluded.examples_json,
            notes = excluded.notes,
            audio_text = excluded.audio_text,
            audio_key = excluded.audio_key,
            image_key = excluded.image_key,
            tags_json = excluded.tags_json,
            suspended = excluded.suspended,
            updated_at = excluded.updated_at,
            deleted_at = excluded.deleted_at,
            sync_seq = excluded.sync_seq
          WHERE cards.user_id = excluded.user_id
            AND excluded.updated_at >= cards.updated_at`,
        )
        .bind(
          card.id,
          userId,
          card.deckId,
          card.front,
          card.back,
          card.examples ? JSON.stringify(card.examples) : null,
          card.notes ?? null,
          card.audioText ?? null,
          card.audioKey ?? null,
          card.imageKey ?? null,
          JSON.stringify(card.tags ?? []),
          card.suspended ? 1 : 0,
          card.createdAt,
          card.updatedAt,
          card.deletedAt ?? null,
          seq,
        ),
    );
  }

  for (const srs of cardSrs) {
    const seq = nextSeq++;
    statements.push(
      db
        .prepare(
          `INSERT INTO card_srs (
            card_id, direction, user_id, state, due_at, stability, difficulty,
            elapsed_days, scheduled_days, reps, lapses, last_review_at,
            buried_until, updated_at, sync_seq
          ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15)
          ON CONFLICT(card_id, direction) DO UPDATE SET
            state = excluded.state,
            due_at = excluded.due_at,
            stability = excluded.stability,
            difficulty = excluded.difficulty,
            elapsed_days = excluded.elapsed_days,
            scheduled_days = excluded.scheduled_days,
            reps = excluded.reps,
            lapses = excluded.lapses,
            last_review_at = excluded.last_review_at,
            buried_until = excluded.buried_until,
            updated_at = excluded.updated_at,
            sync_seq = excluded.sync_seq
          WHERE card_srs.user_id = excluded.user_id
            AND excluded.updated_at >= card_srs.updated_at`,
        )
        .bind(
          srs.cardId,
          srs.direction,
          userId,
          srs.state,
          srs.dueAt ?? null,
          srs.stability,
          srs.difficulty,
          srs.elapsedDays,
          srs.scheduledDays,
          srs.reps,
          srs.lapses,
          srs.lastReviewAt ?? null,
          srs.buriedUntil ?? null,
          srs.updatedAt,
          seq,
        ),
    );
  }

  for (const log of reviewLogs) {
    const seq = nextSeq++;
    statements.push(
      db
        .prepare(
          `INSERT OR IGNORE INTO review_logs (
            id, user_id, card_id, direction, rating, reviewed_at,
            elapsed_days, scheduled_days, stability, difficulty, state, sync_seq
          ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)`,
        )
        .bind(
          log.id,
          userId,
          log.cardId,
          log.direction,
          log.rating,
          log.reviewedAt,
          log.elapsedDays,
          log.scheduledDays,
          log.stability,
          log.difficulty,
          log.state,
          seq,
        ),
    );
  }

  await runInBatches(db, statements);
  return nextSeq - 1;
}

export async function pullChanges({
  db,
  userId,
  sinceSeq,
}: {
  db: D1Database;
  userId: string;
  sinceSeq: number;
}): Promise<SyncResponse> {
  const [metaRow, deckResult, cardResult, srsResult] = await Promise.all([
    db
      .prepare("SELECT last_seq FROM sync_meta WHERE user_id = ?1")
      .bind(userId)
      .first<{ last_seq: number }>(),
    db
      .prepare(
        "SELECT * FROM decks WHERE user_id = ?1 AND sync_seq > ?2 ORDER BY sync_seq ASC",
      )
      .bind(userId, sinceSeq)
      .all<DeckRow>(),
    db
      .prepare(
        "SELECT * FROM cards WHERE user_id = ?1 AND sync_seq > ?2 ORDER BY sync_seq ASC",
      )
      .bind(userId, sinceSeq)
      .all<CardRow>(),
    db
      .prepare(
        "SELECT * FROM card_srs WHERE user_id = ?1 AND sync_seq > ?2 ORDER BY sync_seq ASC",
      )
      .bind(userId, sinceSeq)
      .all<CardSRSRow>(),
  ]);

  return {
    latestSeq: metaRow?.last_seq ?? 0,
    changes: {
      decks: (deckResult.results ?? []).map(mapDeckRow),
      cards: (cardResult.results ?? []).map(mapCardRow),
      cardSrs: (srsResult.results ?? []).map(mapCardSRSRow),
    },
  };
}

export async function listDecks(
  db: D1Database,
  userId: string,
): Promise<DeckDTO[]> {
  const result = await db
    .prepare(
      "SELECT * FROM decks WHERE user_id = ?1 AND deleted_at IS NULL ORDER BY sort_order ASC, created_at ASC",
    )
    .bind(userId)
    .all<DeckRow>();
  return (result.results ?? []).map(mapDeckRow);
}

export async function listCards({
  db,
  userId,
  deckId,
  missingAudioOnly = false,
}: {
  db: D1Database;
  userId: string;
  deckId?: string;
  missingAudioOnly?: boolean;
}): Promise<CardDTO[]> {
  const conditions = ["user_id = ?1", "deleted_at IS NULL"];
  const binds: unknown[] = [userId];

  if (deckId) {
    conditions.push(`deck_id = ?${binds.length + 1}`);
    binds.push(deckId);
  }
  if (missingAudioOnly) {
    conditions.push("audio_text IS NOT NULL", "TRIM(audio_text) != ''");
    conditions.push("(audio_key IS NULL OR TRIM(audio_key) = '')");
  }

  const sql = `SELECT * FROM cards WHERE ${conditions.join(" AND ")} ORDER BY created_at ASC`;
  const result = await db
    .prepare(sql)
    .bind(...binds)
    .all<CardRow>();
  return (result.results ?? []).map(mapCardRow);
}
