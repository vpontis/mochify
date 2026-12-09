#!/usr/bin/env bun
/**
 * Curates a focused ~300-word everyday Swedish deck (A2/B1 sweet spot) from
 * existing local JSONs + Kelly frequency ranks, soft-deletes older unpruned
 * decks on the server, and seeds the clean "Swedish" deck to learn.pont.is.
 */

import { parse } from "csv-parse/sync";
import { createHash } from "node:crypto";
import {
  MochifyServerClient,
  type ServerCard,
  type ServerDeck,
} from "../utils/server-client";
import { parseExamplesString } from "./seed-server";

interface RawEntry {
  word: string;
  english: string;
  examples?: string;
  audio?: string;
  notes?: string;
  tags?: string[];
  mochiId?: string;
}

const SKIP_WORDS = new Set([
  // Basic pronouns / months / numbers / super-basics
  "jag", "du", "han", "hon", "den", "det", "vi", "ni", "de", "dem",
  "mig", "dig", "sig", "oss", "er", "honom", "henne", "hennes", "hans",
  "deras", "vår", "vårt", "våra", "min", "mitt", "mina", "din", "ditt", "dina",
  "sin", "sitt", "sina", "man", "en", "ett", "och", "att", "inte", "som",
  "hej", "ja", "nej", "tack", "bra", "god", "stor", "liten", "gammal", "ung",
  "ny", "lång", "kort", "hög", "låg", "bok", "hus", "bil", "dag", "år", "tid",
  "januari", "februari", "mars", "april", "maj", "juni", "juli", "augusti",
  "september", "oktober", "november", "december",
  "måndag", "tisdag", "onsdag", "torsdag", "fredag", "lördag", "söndag",
  "två", "tre", "fyra", "fem", "sex", "sju", "åtta", "nio", "tio",
  "hundra", "tusen", "miljon", "miljard", "procent", "krona", "euro",
  // Political / institutional / formal outliers
  "regering", "riksdag", "kommission", "medlemsstat", "parti", "socialdemokrat",
  "socialdemokratisk", "centerparti", "kommun", "landsting", "politik", "politiker",
  "politisk", "stat", "statlig", "myndighet", "lagstiftning", "parlament",
  "president", "minister", "departement", "utskott", "konvention", "direktiv",
  "krig", "militär", "armé", "trupp", "polis", "domstol", "advokat",
  "kyrka", "kristen", "religiös", "gud", "helig",
  // Trivial/vague words or awkward entries
  "artikel", "kapitel", "sida", "historia", "jobb", "far", "mor", "man",
  "kvinna", "barn", "folk", "värld", "liv", "sak", "del", "sätt", "fall",
  "plats", "gång", "slut", "början", "fråga", "svar", "namn", "ord", "språk",
]);

function isObviousCognate(word: string, english: string): boolean {
  const w = word.toLowerCase().trim().replace(/^(att|en|ett)\s+/, "");
  if (w.length <= 2) return true;
  if (SKIP_WORDS.has(w)) return true;
  const engTokens = english
    .toLowerCase()
    .split(/[,;()\/\s]+/)
    .filter(Boolean);
  return engTokens.some(
    (t) =>
      t === w ||
      (w.length >= 4 &&
        t.length >= 4 &&
        (t.startsWith(w) || w.startsWith(t)) &&
        Math.abs(t.length - w.length) <= 2),
  );
}

async function main() {
  const targetCount = parseInt(process.argv[2] ?? "300", 10);
  const dryRun = process.argv.includes("--dry-run");

  const kellyRaw = await Bun.file("vocab/kelly-swedish.csv").text();
  const kellyRows = parse(kellyRaw, {
    columns: true,
    skip_empty_lines: true,
  }) as Array<Record<string, string>>;

  const rankByWord = new Map<string, number>();
  kellyRows.forEach((r, idx) => {
    const w = r.Word?.toLowerCase().trim();
    if (w && !rankByWord.has(w)) {
      rankByWord.set(w, idx + 1);
    }
  });

  const core = (await Bun.file("vocab/swedish-core.json").json()) as RawEntry[];
  const riv = (await Bun.file("vocab/deck-eGLrOJfM.json").json()) as RawEntry[];

  // Prefer Rivstart entries when duplicated (often have richer grammar notes)
  const byWord = new Map<string, RawEntry>();
  for (const item of [...riv, ...core]) {
    const key = item.word.toLowerCase().trim().replace(/^(att|en|ett)\s+/, "");
    if (!item.word?.trim() || !item.english?.trim() || !item.audio?.trim()) {
      continue;
    }
    if (!byWord.has(key)) {
      byWord.set(key, item);
    }
  }

  const ranked: Array<{ rank: number; item: RawEntry }> = [];
  for (const [key, item] of byWord.entries()) {
    const rank = rankByWord.get(key);
    if (!rank || rank < 150 || rank > 900) continue;
    if (isObviousCognate(item.word, item.english)) continue;
    ranked.push({ rank, item });
  }

  ranked.sort((a, b) => a.rank - b.rank);
  const selected = ranked.slice(0, targetCount).map((r) => r.item);

  await Bun.write(
    "vocab/swedish-starter.json",
    JSON.stringify(selected, null, 2) + "\n",
  );

  const totalChars = selected.reduce(
    (sum, x) => sum + (x.audio?.trim().length ?? 0),
    0,
  );
  console.log(
    `✨ Curated ${selected.length} Swedish words → vocab/swedish-starter.json (${totalChars.toLocaleString()} audio chars)`,
  );
  console.log(
    "   First 25:",
    selected
      .slice(0, 25)
      .map((x) => x.word)
      .join(", "),
  );
  console.log(
    "   Last 25:",
    selected
      .slice(-25)
      .map((x) => x.word)
      .join(", "),
  );

  if (dryRun) return;

  const baseUrl = process.env.MOCHIFY_SERVER_URL || "https://learn.pont.is";
  const apiToken = process.env.MOCHIFY_API_TOKEN;
  if (!apiToken) {
    console.error("❌ MOCHIFY_API_TOKEN missing in .env");
    process.exit(1);
  }

  const client = new MochifyServerClient({ baseUrl, apiToken });
  const now = Date.now();

  // 1. Soft-delete existing unpruned decks + their cards so iOS sync drops them cleanly
  const existingDecks = await client.listDecks();
  for (const d of existingDecks) {
    if (d.id === "deck-swedish") continue;
    console.log(`🧹 Archiving/soft-deleting old deck "${d.name}" (${d.id})...`);
    const oldCards = await client.listCards({ deckId: d.id });
    if (oldCards.length > 0) {
      await client.upsertCardsBatch(
        oldCards.map((c) => ({
          ...c,
          deletedAt: now,
          updatedAt: now,
        })),
      );
    }
    await client.upsertDeck({
      ...d,
      deletedAt: now,
      updatedAt: now,
    });
  }

  // 2. Upsert the clean "Swedish" deck and its curated cards
  const deckId = "deck-swedish";
  const deck: ServerDeck = {
    id: deckId,
    name: "Swedish",
    dailyNewLimit: 10,
    autoPlayAudio: true,
    sortOrder: 0,
    archived: false,
    createdAt: now,
    updatedAt: now,
    deletedAt: null,
  };
  await client.upsertDeck(deck);

  const cards: ServerCard[] = selected.map((entry, idx) => {
    const hash = createHash("sha256")
      .update(`${deckId}:${entry.word.toLowerCase().trim()}`)
      .digest("hex")
      .slice(0, 12);
    return {
      id: `${deckId}_${hash}`,
      deckId,
      front: entry.word.trim(),
      back: entry.english.trim(),
      examples: entry.examples ? parseExamplesString(entry.examples) : null,
      notes: entry.notes?.trim() || null,
      audioText: entry.audio?.trim() || null,
      audioKey: null,
      imageKey: null,
      tags: ["swedish"],
      suspended: false,
      createdAt: now + idx,
      updatedAt: now + idx,
      deletedAt: null,
    };
  });

  const res = await client.upsertCardsBatch(cards);
  console.log(
    `✅ Synced "${deck.name}" (${res.upserted} cards, latestSeq=${res.latestSeq})`,
  );
}

await main();
