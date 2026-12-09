#!/usr/bin/env bun
/**
 * Seeds the Mochify Cloudflare server from local JSON vocabulary decks.
 *
 * Usage:
 *   bun vocab/seed-server.ts                     # Seeds Swedish Core + Rivstart A1-A2
 *   bun vocab/seed-server.ts --dry-run           # Preview parsed cards without uploading
 *   bun vocab/seed-server.ts --limit 25          # Seed only first 25 cards per deck
 *   bun vocab/seed-server.ts --file vocab/my-facts.json --deck-id deck-facts --deck-name "General Facts"
 */

import { Command } from "commander";
import { createHash } from "node:crypto";
import {
  MochifyServerClient,
  type ExampleItem,
  type ServerCard,
  type ServerDeck,
} from "../utils/server-client";

interface LegacyVocabEntry {
  word?: string;
  english?: string;
  front?: string;
  back?: string;
  examples?: string | ExampleItem[];
  audio?: string;
  audioText?: string;
  notes?: string;
  tags?: string[];
  mochiId?: string;
  id?: string;
}

interface DeckSource {
  id: string;
  name: string;
  file: string;
  sortOrder: number;
  dailyNewLimit: number;
  autoPlayAudio: boolean;
}

const DEFAULT_SOURCES: DeckSource[] = [
  {
    id: "deck-rivstart-a1a2",
    name: "Rivstart A1–A2",
    file: "vocab/deck-eGLrOJfM.json",
    sortOrder: 0,
    dailyNewLimit: 10,
    autoPlayAudio: true,
  },
  {
    id: "deck-swedish-core",
    name: "Swedish Core",
    file: "vocab/swedish-core.json",
    sortOrder: 1,
    dailyNewLimit: 10,
    autoPlayAudio: true,
  },
];

export function parseExamplesString(raw: string): ExampleItem[] {
  const blocks = raw
    .split(/\n\s*\n/)
    .map((b) => b.trim())
    .filter(Boolean);

  const items: ExampleItem[] = [];
  for (const block of blocks) {
    const lines = block
      .split("\n")
      .map((l) => l.trim())
      .filter(Boolean);
    if (lines.length === 0) continue;

    const text = lines[0]!;
    let translation: string | null = null;
    if (lines.length > 1) {
      const joined = lines.slice(1).join(" ").trim();
      translation =
        joined.startsWith("(") && joined.endsWith(")")
          ? joined.slice(1, -1).trim()
          : joined;
    }
    items.push({ text, translation });
  }
  return items;
}

function deterministicCardId(
  deckId: string,
  front: string,
  existingId?: string,
): string {
  if (existingId && existingId.trim().length > 0) {
    return `${deckId}_${existingId.trim()}`;
  }
  const digest = createHash("sha256")
    .update(`${deckId}:${front.toLowerCase().trim()}`)
    .digest("hex")
    .slice(0, 12);
  return `${deckId}_${digest}`;
}

export function transformEntry({
  entry,
  deckId,
  now,
}: {
  entry: LegacyVocabEntry;
  deckId: string;
  now: number;
}): ServerCard | null {
  const front = (entry.front ?? entry.word ?? "").trim();
  const back = (entry.back ?? entry.english ?? "").trim();
  if (!front || !back) return null;

  let examples: ExampleItem[] | null = null;
  if (Array.isArray(entry.examples)) {
    examples = entry.examples;
  } else if (typeof entry.examples === "string" && entry.examples.trim()) {
    examples = parseExamplesString(entry.examples);
  }

  const audioText = (entry.audioText ?? entry.audio ?? "").trim() || null;
  const notes = entry.notes?.trim() || null;
  const tags = Array.isArray(entry.tags) ? entry.tags : [];

  return {
    id: deterministicCardId(deckId, front, entry.id ?? entry.mochiId),
    deckId,
    front,
    back,
    examples,
    notes,
    audioText,
    audioKey: null,
    imageKey: null,
    tags,
    suspended: false,
    createdAt: now,
    updatedAt: now,
    deletedAt: null,
  };
}

async function main() {
  const program = new Command();
  program
    .name("seed-server")
    .description("Seed Mochify Cloudflare server from local JSON decks")
    .option("--file <path>", "Seed a single custom JSON deck file")
    .option("--deck-id <id>", "Deck ID (with --file)")
    .option("--deck-name <name>", "Deck name (with --file)")
    .option("--no-autoplay", "Disable auto-play audio for custom deck")
    .option("-l, --limit <n>", "Limit number of cards seeded per deck")
    .option("--dry-run", "Parse and print summary without calling server")
    .action(async (options) => {
      const sources: DeckSource[] = options.file
        ? [
            {
              id:
                options.deckId ||
                `deck-${createHash("sha256").update(options.file).digest("hex").slice(0, 8)}`,
              name: options.deckName || "Custom Deck",
              file: options.file,
              sortOrder: 10,
              dailyNewLimit: 10,
              autoPlayAudio: options.autoplay !== false,
            },
          ]
        : DEFAULT_SOURCES;

      const limit = options.limit ? parseInt(options.limit, 10) : undefined;
      const now = Date.now();

      let client: MochifyServerClient | null = null;
      if (!options.dryRun) {
        const baseUrl =
          process.env.MOCHIFY_SERVER_URL || "http://127.0.0.1:8787";
        const apiToken = process.env.MOCHIFY_API_TOKEN;
        if (!apiToken) {
          console.error("❌ MOCHIFY_API_TOKEN is required in .env");
          process.exit(1);
        }
        client = new MochifyServerClient({ baseUrl, apiToken });
      }

      for (const source of sources) {
        const file = Bun.file(source.file);
        if (!(await file.exists())) {
          console.warn(`⚠️  Skipping missing file: ${source.file}`);
          continue;
        }

        const raw = (await file.json()) as LegacyVocabEntry[];
        const sliced = limit ? raw.slice(0, limit) : raw;

        const seenIds = new Set<string>();
        const cards: ServerCard[] = [];
        for (let i = 0; i < sliced.length; i++) {
          const card = transformEntry({
            entry: sliced[i]!,
            deckId: source.id,
            now: now + i,
          });
          if (!card || seenIds.has(card.id)) continue;
          seenIds.add(card.id);
          cards.push(card);
        }

        const deck: ServerDeck = {
          id: source.id,
          name: source.name,
          dailyNewLimit: source.dailyNewLimit,
          autoPlayAudio: source.autoPlayAudio,
          sortOrder: source.sortOrder,
          archived: false,
          createdAt: now,
          updatedAt: now,
          deletedAt: null,
        };

        if (options.dryRun) {
          console.log(
            `🧪 [dry-run] ${deck.name} (${deck.id}): ${cards.length} cards parsed from ${source.file}`,
          );
          if (cards[0]) {
            console.log("   Sample:", JSON.stringify(cards[0], null, 2));
          }
          continue;
        }

        console.log(`📚 Upserting deck "${deck.name}" (${deck.id})...`);
        await client!.upsertDeck(deck);

        console.log(`📦 Uploading ${cards.length} cards...`);
        const res = await client!.upsertCardsBatch(cards);
        console.log(
          `✅ Upserted ${res.upserted} cards (latestSeq=${res.latestSeq})\n`,
        );
      }

      console.log("🎉 Done!");
    });

  await program.parseAsync();
}

if (import.meta.main) {
  await main();
}
