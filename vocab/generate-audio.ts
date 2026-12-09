#!/usr/bin/env bun
/**
 * Generates ElevenLabs phrase TTS audio for cards missing audioKey,
 * uploads content-addressed MP3s to Cloudflare R2 via the Mochify server,
 * and updates each card's audioKey in D1.
 *
 * Usage:
 *   bun vocab/generate-audio.ts --list-voices
 *   bun vocab/generate-audio.ts --dry-run --limit 25
 *   bun vocab/generate-audio.ts --deck deck-rivstart-a1a2 --limit 25
 *   bun vocab/generate-audio.ts --all --model eleven_flash_v2_5
 */

import { Command } from "commander";
import { createHash } from "node:crypto";
import pLimit from "p-limit";
import {
  MochifyServerClient,
  type ServerCard,
} from "../utils/server-client";

const ELEVENLABS_BASE = "https://api.elevenlabs.io/v1";

function audioHashKey({
  voiceId,
  modelId,
  text,
}: {
  voiceId: string;
  modelId: string;
  text: string;
}): string {
  const hash = createHash("sha256")
    .update(`${voiceId}:${modelId}:${text.trim()}`)
    .digest("hex")
    .slice(0, 32);
  return `${hash}.mp3`;
}

async function listElevenLabsVoices(apiKey: string) {
  const res = await fetch(`${ELEVENLABS_BASE}/voices`, {
    headers: { "xi-api-key": apiKey },
  });
  if (!res.ok) {
    throw new Error(`ElevenLabs /voices failed (${res.status}): ${await res.text()}`);
  }
  const data = (await res.json()) as {
    voices: Array<{
      voice_id: string;
      name: string;
      category?: string;
      labels?: Record<string, string>;
    }>;
  };
  return data.voices;
}

async function synthesizeElevenLabs({
  apiKey,
  voiceId,
  modelId,
  text,
}: {
  apiKey: string;
  voiceId: string;
  modelId: string;
  text: string;
}): Promise<ArrayBuffer> {
  const url = `${ELEVENLABS_BASE}/text-to-speech/${encodeURIComponent(voiceId)}?output_format=mp3_44100_128`;
  const res = await fetch(url, {
    method: "POST",
    headers: {
      "xi-api-key": apiKey,
      "Content-Type": "application/json",
      Accept: "audio/mpeg",
    },
    body: JSON.stringify({
      text,
      model_id: modelId,
      voice_settings: {
        stability: 0.55,
        similarity_boost: 0.75,
      },
    }),
  });

  if (!res.ok) {
    throw new Error(
      `ElevenLabs TTS failed (${res.status}): ${await res.text()}`,
    );
  }

  return res.arrayBuffer();
}

async function main() {
  const program = new Command();
  program
    .name("generate-audio")
    .description("Generate ElevenLabs phrase audio and upload to Mochify R2")
    .option("--list-voices", "List voices available in your ElevenLabs account")
    .option("-d, --deck <deckId>", "Filter to a specific deck ID")
    .option("-l, --limit <n>", "Max cards to generate (default: 25)", "25")
    .option("--all", "Generate for all matching cards (ignores --limit)")
    .option(
      "-v, --voice <voiceId>",
      "Single ElevenLabs voice ID or comma-separated list to mix across cards",
    )
    .option(
      "-m, --model <modelId>",
      "ElevenLabs model ID",
      "eleven_multilingual_v2",
    )
    .option("-c, --concurrency <n>", "Parallel requests", "3")
    .option("--dry-run", "Estimate card & character count without generating")
    .action(async (options) => {
      const elevenKey = process.env.ELEVENLABS_API_KEY;

      if (options.listVoices) {
        if (!elevenKey) {
          console.error("❌ ELEVENLABS_API_KEY is required");
          process.exit(1);
        }
        const voices = await listElevenLabsVoices(elevenKey);
        console.log(`\n🎙️  Available ElevenLabs Voices (${voices.length}):`);
        for (const v of voices) {
          const labels = v.labels
            ? Object.entries(v.labels)
                .map(([k, val]) => `${k}=${val}`)
                .join(", ")
            : "";
          console.log(`- ${v.name} (${v.voice_id}) ${labels ? `[${labels}]` : ""}`);
        }
        return;
      }

      const baseUrl =
        process.env.MOCHIFY_SERVER_URL || "http://127.0.0.1:8787";
      const apiToken = process.env.MOCHIFY_API_TOKEN;
      if (!apiToken) {
        console.error("❌ MOCHIFY_API_TOKEN is required");
        process.exit(1);
      }

      const rawVoices =
        options.voice ||
        process.env.ELEVENLABS_VOICE_IDS ||
        process.env.ELEVENLABS_VOICE_ID;
      const voiceIds = (rawVoices ?? "")
        .split(",")
        .map((s: string) => s.trim())
        .filter(Boolean);
      if (voiceIds.length === 0 && !options.dryRun) {
        console.error(
          "❌ ELEVENLABS_VOICE_IDS / ELEVENLABS_VOICE_ID (or --voice) is required.",
        );
        process.exit(1);
      }

      const pickVoiceForCard = (cardId: string): string => {
        if (voiceIds.length === 1) return voiceIds[0]!;
        const digest = createHash("sha256").update(cardId).digest();
        return voiceIds[digest.readUInt32BE(0) % voiceIds.length]!;
      };

      const modelId: string = options.model;
      const client = new MochifyServerClient({ baseUrl, apiToken });

      const allMissing = await client.listCards({
        deckId: options.deck,
        missingAudio: true,
      });

      const limitCount = options.all
        ? allMissing.length
        : Math.min(allMissing.length, parseInt(options.limit, 10) || 25);
      const targets = allMissing.slice(0, limitCount);

      const totalChars = targets.reduce(
        (sum, c) => sum + (c.audioText?.trim().length ?? 0),
        0,
      );

      console.log(`🎧 Model: ${modelId}`);
      console.log(
        `📊 Missing audio: ${allMissing.length} total, processing ${targets.length} cards (${totalChars.toLocaleString()} chars)`,
      );

      if (options.dryRun || targets.length === 0) {
        return;
      }

      if (!elevenKey) {
        console.error("❌ ELEVENLABS_API_KEY is required");
        process.exit(1);
      }

      const concurrency = pLimit(parseInt(options.concurrency, 10) || 3);
      const updatedCards: ServerCard[] = [];
      let generated = 0;
      let cacheHits = 0;
      let failed = 0;

      await Promise.all(
        targets.map((card, index) =>
          concurrency(async () => {
            const text = card.audioText?.trim();
            if (!text) return;

            const voiceId = pickVoiceForCard(card.id);
            const key = audioHashKey({ voiceId, modelId, text });
            try {
              const exists = await client.audioExists(key);
              if (exists) {
                cacheHits++;
                console.log(
                  `♻️  [${index + 1}/${targets.length}] ${card.front} -> cached (${key})`,
                );
              } else {
                const bytes = await synthesizeElevenLabs({
                  apiKey: elevenKey,
                  voiceId,
                  modelId,
                  text,
                });
                await client.uploadAudio({ key, bytes });
                generated++;
                console.log(
                  `🔊 [${index + 1}/${targets.length}] ${card.front} -> generated (${(bytes.byteLength / 1024).toFixed(1)} KB)`,
                );
              }

              updatedCards.push({
                ...card,
                audioKey: key,
                updatedAt: Date.now(),
              });
            } catch (error) {
              failed++;
              console.error(
                `❌ [${index + 1}/${targets.length}] ${card.front}: ${error}`,
              );
            }
          }),
        ),
      );

      if (updatedCards.length > 0) {
        const res = await client.upsertCardsBatch(updatedCards);
        console.log(
          `\n💾 Linked audioKey on ${res.upserted} cards (latestSeq=${res.latestSeq})`,
        );
      }

      console.log(
        `\n📊 Summary: generated=${generated}, cached=${cacheHits}, failed=${failed}`,
      );
    });

  await program.parseAsync();
}

if (import.meta.main) {
  await main();
}
