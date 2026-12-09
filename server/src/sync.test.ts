import { describe, expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import app from "./index";
import type { Env, SyncResponse } from "./types";

/**
 * Lightweight D1Database adapter backed by bun:sqlite for fast local tests.
 */
function createTestD1(): D1Database {
  const sqlite = new Database(":memory:");
  const migrationSql = readFileSync(
    join(import.meta.dir, "../migrations/0001_init.sql"),
    "utf8",
  );
  sqlite.exec(migrationSql);

  class FakePreparedStatement {
    private params: unknown[] = [];
    constructor(private readonly sql: string) {}

    bind(...values: unknown[]) {
      const next = new FakePreparedStatement(this.sql);
      next.params = values;
      return next;
    }

    async first<T = unknown>(): Promise<T | null> {
      const stmt = sqlite.query(this.sql);
      const row = stmt.get(...(this.params as any[]));
      return (row ?? null) as T | null;
    }

    async all<T = unknown>() {
      const stmt = sqlite.query(this.sql);
      const results = stmt.all(...(this.params as any[])) as T[];
      return { results, success: true, meta: {} };
    }

    async run() {
      const stmt = sqlite.query(this.sql);
      stmt.run(...(this.params as any[]));
      return { results: [], success: true, meta: {} };
    }
  }

  return {
    prepare(sql: string) {
      return new FakePreparedStatement(sql);
    },
    async batch(statements: FakePreparedStatement[]) {
      const results = [];
      sqlite.exec("BEGIN");
      try {
        for (const s of statements) {
          results.push(await s.run());
        }
        sqlite.exec("COMMIT");
      } catch (err) {
        sqlite.exec("ROLLBACK");
        throw err;
      }
      return results;
    },
  } as unknown as D1Database;
}

function createTestR2(): R2Bucket {
  const store = new Map<
    string,
    { bytes: Uint8Array; contentType: string; etag: string }
  >();

  return {
    async head(key: string) {
      const item = store.get(key);
      if (!item) return null;
      return {
        key,
        size: item.bytes.byteLength,
        httpEtag: item.etag,
        httpMetadata: { contentType: item.contentType },
      };
    },
    async put(
      key: string,
      value: ArrayBuffer,
      options?: { httpMetadata?: { contentType?: string } },
    ) {
      const bytes = new Uint8Array(value);
      store.set(key, {
        bytes,
        contentType: options?.httpMetadata?.contentType ?? "audio/mpeg",
        etag: `"etag-${bytes.byteLength}"`,
      });
    },
    async get(key: string) {
      const item = store.get(key);
      if (!item) return null;
      return {
        key,
        size: item.bytes.byteLength,
        httpEtag: item.etag,
        httpMetadata: { contentType: item.contentType },
        body: new Blob([item.bytes]).stream(),
      };
    },
  } as unknown as R2Bucket;
}

function createTestEnv(): Env {
  return {
    DB: createTestD1(),
    AUDIO_BUCKET: createTestR2(),
    API_TOKEN: "secret-token",
    DEFAULT_USER_ID: "victor",
  };
}

const AUTH_HEADERS = {
  Authorization: "Bearer secret-token",
  "Content-Type": "application/json",
};

describe("mochify-server", () => {
  test("health endpoint works without auth and /api rejects missing token", async () => {
    const env = createTestEnv();

    const healthRes = await app.request("/health", {}, env);
    expect(healthRes.status).toBe(200);

    const unauthRes = await app.request("/api/decks", {}, env);
    expect(unauthRes.status).toBe(401);
  });

  test("monotonic sync push + pull + LWW conflict handling + idempotent review logs", async () => {
    const env = createTestEnv();
    const t1 = 1_700_000_000_000;

    // 1. Seed a deck and card via admin endpoints
    const deckRes = await app.request(
      "/api/decks",
      {
        method: "POST",
        headers: AUTH_HEADERS,
        body: JSON.stringify({
          id: "deck-sv",
          name: "Swedish Core",
          dailyNewLimit: 15,
          autoPlayAudio: true,
          sortOrder: 0,
          archived: false,
          createdAt: t1,
          updatedAt: t1,
        }),
      },
      env,
    );
    expect(deckRes.status).toBe(200);

    const batchRes = await app.request(
      "/api/cards/batch",
      {
        method: "POST",
        headers: AUTH_HEADERS,
        body: JSON.stringify({
          cards: [
            {
              id: "card-1",
              deckId: "deck-sv",
              front: "kapitel",
              back: "chapter",
              examples: [
                {
                  text: "Jag läste tre kapitel.",
                  translation: "I read three chapters.",
                },
              ],
              notes: "ett kapitel, kapitlet, kapitel, kapitlen",
              audioText: "Jag läste tre kapitel.",
              audioKey: null,
              tags: ["swedish"],
              suspended: false,
              createdAt: t1,
              updatedAt: t1,
            },
          ],
        }),
      },
      env,
    );
    expect(batchRes.status).toBe(200);

    // 2. Initial client sync from sinceSeq = 0 pulls deck + card
    const pull1Res = await app.request(
      "/api/sync",
      {
        method: "POST",
        headers: AUTH_HEADERS,
        body: JSON.stringify({ sinceSeq: 0 }),
      },
      env,
    );
    expect(pull1Res.status).toBe(200);
    const pull1 = (await pull1Res.json()) as SyncResponse;
    expect(pull1.latestSeq).toBe(2);
    expect(pull1.changes.decks).toHaveLength(1);
    expect(pull1.changes.cards).toHaveLength(1);
    expect(pull1.changes.cards[0].examples?.[0].text).toBe(
      "Jag läste tre kapitel.",
    );

    // 3. Push an FSRS review + review log + stale card edit (should be ignored by LWW)
    const t2 = t1 + 10_000;
    const pushRes = await app.request(
      "/api/sync",
      {
        method: "POST",
        headers: AUTH_HEADERS,
        body: JSON.stringify({
          sinceSeq: pull1.latestSeq,
          mutations: {
            cards: [
              {
                id: "card-1",
                deckId: "deck-sv",
                front: "STALE_TITLE",
                back: "chapter",
                tags: ["swedish"],
                suspended: false,
                createdAt: t1,
                updatedAt: t1 - 5_000, // older than server!
              },
            ],
            cardSrs: [
              {
                cardId: "card-1",
                direction: "forward",
                state: "review",
                dueAt: t2 + 86_400_000,
                stability: 3.2,
                difficulty: 4.5,
                elapsedDays: 0,
                scheduledDays: 1,
                reps: 1,
                lapses: 0,
                lastReviewAt: t2,
                updatedAt: t2,
              },
            ],
            reviewLogs: [
              {
                id: "log-uuid-1",
                cardId: "card-1",
                direction: "forward",
                rating: 3,
                reviewedAt: t2,
                elapsedDays: 0,
                scheduledDays: 1,
                stability: 3.2,
                difficulty: 4.5,
                state: "review",
              },
            ],
          },
        }),
      },
      env,
    );
    expect(pushRes.status).toBe(200);
    const push = (await pushRes.json()) as SyncResponse;
    expect(push.latestSeq).toBeGreaterThan(pull1.latestSeq);
    // Stale card edit was ignored, so card-1 wasn't bumped past pull1.latestSeq
    expect(push.changes.cards).toHaveLength(0);
    expect(push.changes.cardSrs).toHaveLength(1);
    expect(push.changes.cardSrs[0].reps).toBe(1);

    // Confirm card-1 still has original front
    const cardsListRes = await app.request(
      "/api/cards?missingAudio=1",
      { headers: AUTH_HEADERS },
      env,
    );
    const cardsList = (await cardsListRes.json()) as {
      cards: Array<{ front: string }>;
    };
    expect(cardsList.cards).toHaveLength(1);
    expect(cardsList.cards[0].front).toBe("kapitel");
  });

  test("audio HEAD / PUT / GET lifecycle via R2", async () => {
    const env = createTestEnv();
    const key = "0123456789abcdef0123456789abcdef.mp3";

    const missing = await app.request(
      `/api/audio/${key}`,
      { method: "HEAD", headers: { Authorization: "Bearer secret-token" } },
      env,
    );
    expect(missing.status).toBe(404);

    const payload = new Uint8Array([0x49, 0x44, 0x33, 0x04, 0x00]);
    const putRes = await app.request(
      `/api/audio/${key}`,
      {
        method: "PUT",
        headers: {
          Authorization: "Bearer secret-token",
          "Content-Type": "audio/mpeg",
        },
        body: payload,
      },
      env,
    );
    expect(putRes.status).toBe(200);

    const headRes = await app.request(
      `/api/audio/${key}`,
      { method: "HEAD", headers: { Authorization: "Bearer secret-token" } },
      env,
    );
    expect(headRes.status).toBe(200);
    expect(headRes.headers.get("Content-Length")).toBe("5");

    const getRes = await app.request(
      `/api/audio/${key}`,
      { method: "GET", headers: { Authorization: "Bearer secret-token" } },
      env,
    );
    expect(getRes.status).toBe(200);
    expect(getRes.headers.get("Cache-Control")).toContain("immutable");
    const returned = new Uint8Array(await getRes.arrayBuffer());
    expect(Array.from(returned)).toEqual(Array.from(payload));
  });
});
