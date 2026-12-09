---
description: Mochi Cards API client for Swedish vocabulary learning
globs: "utils/*.ts, vocab/*.ts, templates/*.md"
alwaysApply: false
---

# Mochify - Mochi Cards API Client

TypeScript client and CLI for [Mochi](https://mochi.cards) flashcards. Currently focused on Swedish vocabulary learning, but works as a general-purpose Mochi API client.

## Project Structure

**Core API Client:**

- `utils/mochi-client.ts` - Legacy Mochi API client and CLI
- `utils/server-client.ts` - Client for our Cloudflare Worker (`https://learn.pont.is`)
- `utils/fetch-json.ts` - HTTP utility with Zod validation
- `utils.ts` - Utilities (dedent)

**Cloudflare Backend (`server/`):**

- Cloudflare Worker (Hono + Zod + D1 `mochify-db` + R2 `mochify-audio`), deployed at `https://learn.pont.is`
- `bun test --cwd server && bun run --cwd server typecheck`
- `mochify-audio` R2 bucket is managed in `../pont.is/terraform/main.tf`

**Native UIKit iOS App (`ios/`, bundle ID `pontis.learn`, iOS 26+):**

- Local-first SQLite via `GRDB.swift` + FTS5 + FSRS-5 (`FSRSScheduler.swift`)
- Build/install/launch scripts in `bin/ios/` (`bun run ios:device`, `bun bin/ios/run.ts --device "18 Pro"`, `bun run ios:sim`)
- `bin/ios/run.ts` injects `MOCHIFY_SERVER_URL` and `MOCHIFY_API_TOKEN` from `.env` into gitignored `ios/Mochify/App/GeneratedConfig.swift` at build time
- **UI conventions:**
  - Pure UIKit (native iOS 26 `UITabBarController` with `UITab` + `UISearchTab`, `UINavigationController` in every tab so iPhone Duo folded & unfolded layouts work cleanly)
  - For "More" / overflow buttons, always use SF Symbol `"ellipsis"` (three dots without a circle — never `"ellipsis.circle"`, since iOS 26 glass nav buttons already provide the circular chrome)
  - Keep card styling restrained — plain text on the page rather than nested boxes/containers; use reusable `PillView` for status/count pills
  - No in-app card editing or progress reset (cards are authored/curated outside the app via CLI)
  - Audio plays at `0.88×` rate via `AVAudioPlayer` from ElevenLabs clips cached from R2 (`vocab/generate-audio.ts`, mixed Swedish voices in `ELEVENLABS_VOICE_IDS`)

**Swedish Vocabulary:**

- `vocab/add-words.ts` - AI-powered vocab generator (uses OpenAI)
- `vocab/sync-swedish-vocabulary.ts` - Sync to Mochi
- `vocab/swedish-core.json` - Vocabulary data with Mochi IDs
- `vocab/kelly-swedish.csv` - Swedish frequency list

## Swedish Vocabulary Workflow

```bash
# 1. Add words (AI generates translations, examples, grammar notes)
bun vocab/add-words.ts hej tack fika
bun vocab/add-words.ts --kelly 20  # Add next 20 from frequency list

# 2. Sync to Mochi (creates/updates cards)
bun vocab/sync-swedish-vocabulary.ts
```

## General CLI Usage

```bash
# List decks
bun utils/mochi-client.ts list-decks

# Create deck
bun utils/mochi-client.ts create-deck "My Deck"

# Create Q&A card
bun utils/mochi-client.ts create-qa <deck-id> "Question?" "Answer"

# List templates
bun utils/mochi-client.ts list-templates
```

## Mochi API Gotchas

### Template Cards

1. **Content field is required**: Even with templates, always set `content: ""` for template-based cards
2. **Field IDs vs Names**: Templates use field names (`<< Word >>`), but API requires field IDs
3. **Get field IDs**: Call `getTemplate(id)` to see field structure

Example field mapping:

```typescript
const FIELD_IDS = {
  word: "name", // Primary field is usually "name"
  english: "Vj1QoXZ7", // Get these from getTemplate()
  examples: "mknO4gtZ",
};
```

### Common Issues

- **422 errors**: Missing required fields or wrong field IDs
- **Nullable fields**: Use `.nullable().optional()` in Zod schemas for optional fields like `template-id`
- **Field structure**: Template fields can be arrays or objects - use union types

## Runtime

Use Bun (not Node.js):

- `bun <file>` instead of `node` or `ts-node`
- `bun install` instead of `npm install`
- Bun auto-loads `.env` files
- Prefer `Bun.file()` over `node:fs`

## Code Style

**Named arguments for multiple parameters:**

```ts
// Good
function createCard({ content, deckId, tags }: {...}) { ... }
createCard({ content: "...", deckId: "abc", tags: ["swedish"] });

// Bad
function createCard(content: string, deckId: string, tags?: string[]) { ... }
```

Single argument functions can use positional arguments.
