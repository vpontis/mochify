-- Initial Mochify D1 schema (personal now, multi-user & reverse-card ready)

CREATE TABLE IF NOT EXISTS sync_meta (
  user_id TEXT PRIMARY KEY,
  last_seq INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS decks (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  name TEXT NOT NULL,
  daily_new_limit INTEGER NOT NULL DEFAULT 10,
  auto_play_audio INTEGER NOT NULL DEFAULT 1,
  sort_order INTEGER NOT NULL DEFAULT 0,
  archived INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  sync_seq INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_decks_user_seq ON decks (user_id, sync_seq);

CREATE TABLE IF NOT EXISTS cards (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  deck_id TEXT NOT NULL REFERENCES decks(id),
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
  sync_seq INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_cards_user_seq ON cards (user_id, sync_seq);
CREATE INDEX IF NOT EXISTS idx_cards_user_deck ON cards (user_id, deck_id);

CREATE TABLE IF NOT EXISTS card_srs (
  card_id TEXT NOT NULL REFERENCES cards(id),
  direction TEXT NOT NULL DEFAULT 'forward',
  user_id TEXT NOT NULL,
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
  sync_seq INTEGER NOT NULL,
  PRIMARY KEY (card_id, direction)
);

CREATE INDEX IF NOT EXISTS idx_card_srs_user_seq ON card_srs (user_id, sync_seq);

CREATE TABLE IF NOT EXISTS review_logs (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  card_id TEXT NOT NULL,
  direction TEXT NOT NULL DEFAULT 'forward',
  rating INTEGER NOT NULL,
  reviewed_at INTEGER NOT NULL,
  elapsed_days INTEGER NOT NULL,
  scheduled_days INTEGER NOT NULL,
  stability REAL NOT NULL,
  difficulty REAL NOT NULL,
  state TEXT NOT NULL,
  sync_seq INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_review_logs_user_card ON review_logs (user_id, card_id, reviewed_at);
