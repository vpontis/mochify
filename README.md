# Mochify - Mochi Cards Client & Swedish Flashcards

TypeScript tools for creating and managing [Mochi](https://mochi.cards) flashcards programmatically, plus a local-first iOS app backed by a Cloudflare Worker sync server. Focused on Swedish language learning with spaced repetition.

## Features

- 🚀 TypeScript API client and CLI for Mochi Cards
- 🎯 Type-safe API calls with Zod validation
- 📚 AI-powered Swedish vocabulary generation (OpenAI) and bulk sync
- 📋 Template-based card creation with dynamic fields
- 🔄 Incremental sync backend (Cloudflare Workers + D1 + R2)
- 🗣️ ElevenLabs phrase audio generation, stored in R2 and cached by the app
- 📱 Native UIKit iOS app (`ios/`) with GRDB + FTS5 + FSRS-5 scheduling
- ⚡ Built with Bun for fast execution

## What is Mochi?

[Mochi](https://mochi.cards) is a modern spaced repetition app for studying and memorization. It allows you to create digital flashcards and review them at optimal intervals to maximize retention.

## What is Spaced Repetition?

Spaced repetition is a learning technique that involves reviewing information at increasing intervals over time. Instead of cramming, you review cards just before you're likely to forget them. This method has been scientifically proven to improve long-term retention and is particularly effective for language learning, vocabulary acquisition, and memorizing facts.

The algorithm schedules reviews based on your performance:

- Cards you know well are shown less frequently
- Cards you struggle with are shown more often
- Review intervals gradually increase as you demonstrate mastery

## Installation

```bash
bun install
bun install --cwd server   # deps for the Cloudflare Worker
```

## Setup

Copy `.env.template` to `.env` and fill in what you need:

```env
MOCHI_API_KEY=your_mochi_api_key_here             # Legacy Mochi API
OPENAI_API_KEY=your_openai_api_key_here           # AI-generated vocab entries
MOCHIFY_SERVER_URL=http://127.0.0.1:8787          # Cloudflare Worker (local wrangler dev or deployed)
MOCHIFY_API_TOKEN=dev-secret-token                # Bearer token for the server
ELEVENLABS_API_KEY=your_elevenlabs_api_key_here   # Audio generation
ELEVENLABS_VOICE_ID=your_swedish_voice_id_here    # Or ELEVENLABS_VOICE_IDS=a,b,c
```

- Get your Mochi API key from the [Mochi settings](https://app.mochi.cards/settings/api)
- Get your OpenAI API key from the [OpenAI platform](https://platform.openai.com/api-keys)

## Usage

### Mochi CLI

```bash
# List all decks
bun utils/mochi-client.ts list-decks

# Create a deck
bun utils/mochi-client.ts create-deck "My Deck"

# List cards in a deck
bun utils/mochi-client.ts list-cards --deck <deck-id> --limit 20

# Get a card
bun utils/mochi-client.ts get-card <card-id>

# Create a card from markdown content
bun utils/mochi-client.ts create-card <deck-id> "Front content" --tags swedish,vocab

# Create a Q&A card
bun utils/mochi-client.ts create-qa <deck-id> "Question?" "Answer"

# Bulk create from a JSON file (array of {question, answer} or {content} items)
bun utils/mochi-client.ts bulk-create <deck-id> cards.json

# List templates and their field IDs
bun utils/mochi-client.ts list-templates
```

### API Client Usage

```typescript
import { MochiClient } from "./utils/mochi-client";

const client = new MochiClient(process.env.MOCHI_API_KEY!);

// Get all decks
const decks = await client.listDecks();

// Create a card
const card = await client.createCard({
  content: "Front of card",
  "deck-id": "deck-id",
  tags: ["swedish", "vocabulary"],
});
```

## Mochi API Overview

### Core Concepts

- **Decks**: Hierarchical containers for cards
- **Cards**: Markdown-formatted flashcards with multiple sides
- **Templates**: Reusable card structures with dynamic fields
- **Fields**: Structured data placeholders in templates

### Template System

Mochi uses a powerful template system with Mustache-style syntax:

- **Field Embedding**: `<< FieldName >>` embeds field values
- **Conditional Rendering**:
  - `<<# field >>...<</ field >>` - Show if field exists
  - `<<^ field >>...<</ field >>` - Show if field doesn't exist
- **Dynamic Fields**: Support for text-to-speech, translations, image search, etc.

### Card Format

Cards use markdown with `---` as side separators:

```markdown
# Front of card

Some content here

---

# Back of card

Answer or additional information
```

## Swedish Vocabulary Workflow

1. **Add words** — AI generates translations, examples, and grammar notes:
   ```bash
   bun vocab/add-words.ts hej tack fika
   bun vocab/add-words.ts --kelly 20                  # Next 20 from frequency list
   bun vocab/add-words.ts --deck <deck-id> --deck-name "Svenska 1" word1 word2
   echo "hej tack fika" | bun vocab/add-words.ts      # From stdin
   ```
2. **Sync to Mochi** (creates/updates cards from `vocab/swedish-core.json`):
   ```bash
   bun vocab/sync-swedish-vocabulary.ts
   ```
3. **Or seed the Mochify server** (used by the iOS app):
   ```bash
   bun vocab/seed-server.ts --dry-run                 # Preview parsed cards
   bun vocab/seed-server.ts                           # Seed Swedish Core + Rivstart A1–A2
   bun vocab/seed-server.ts --file vocab/my.json --deck-id deck-facts --deck-name "General Facts"
   ```
4. **Curate a starter deck** from local JSON + Kelly ranks:
   ```bash
   bun vocab/curate-starter.ts --dry-run 300
   ```
5. **Generate ElevenLabs phrase audio** and upload to R2:
   ```bash
   bun vocab/generate-audio.ts --list-voices
   bun vocab/generate-audio.ts --dry-run --limit 25
   bun vocab/generate-audio.ts --deck deck-rivstart-a1a2 --limit 25
   bun vocab/generate-audio.ts --all --model eleven_flash_v2_5
   ```

## Cloudflare Server (`server/`)

Sync backend and R2 audio storage for the iOS app and CLI tools. See [`server/README.md`](server/README.md) for full setup and endpoint documentation.

```bash
cd server
bun install
bun run db:migrate:local
echo 'API_TOKEN=dev-secret-token' > .dev.vars
bun run dev                 # http://127.0.0.1:8787
bun test
bun run typecheck
```

Deployed at `https://learn.pont.is` (Hono + Zod + D1 + R2).

## iOS App (`ios/`)

Native UIKit app (`pontis.learn`, iOS 26+) with local-first GRDB SQLite + FTS5, FSRS-5 scheduling, and swipe review. See [`ios/README.md`](ios/README.md).

```bash
bun run ios:sim                          # Build, install & launch on Simulator
bun run ios:device                       # Build, install & launch on connected iPhone
bun bin/ios/run.ts --device "18 Pro"     # Target a specific device
bun bin/ios/run.ts --device --build-only # Build for device without installing
bun bin/ios/run.ts --clean               # Wipe DerivedData before building
```

`bin/ios/run.ts` reads `MOCHIFY_SERVER_URL` / `MOCHIFY_API_TOKEN` from `.env` and writes the gitignored `ios/Mochify/App/GeneratedConfig.swift` at build time.

## Project Structure

```
mochify/
├── utils/
│   ├── mochi-client.ts         # Legacy Mochi API client and CLI
│   ├── server-client.ts        # Client for the Mochify Cloudflare Worker
│   ├── fetch-json.ts           # HTTP utility with Zod validation
│   ├── string.ts               # dedent + formatted JSON writer
│   └── index.ts                # Barrel exports
├── vocab/
│   ├── add-words.ts            # AI-powered vocab generator (OpenAI)
│   ├── sync-swedish-vocabulary.ts # Sync vocabulary to Mochi
│   ├── seed-server.ts          # Seed Cloudflare server from local JSON decks
│   ├── curate-starter.ts       # Curate ~300-word starter deck
│   ├── generate-audio.ts       # ElevenLabs audio -> R2
│   ├── swedish-core.json       # Core Swedish vocabulary
│   ├── deck-eGLrOJfM.json      # Rivstart A1–A2 deck source
│   ├── swedish-starter.json    # Curated starter output
│   └── kelly-swedish.csv       # Swedish frequency list
├── server/                     # Cloudflare Worker (Hono, D1, R2)
│   ├── src/                    # index.ts, db.ts, types.ts, routes/
│   └── migrations/             # D1 schema
├── ios/                        # Native UIKit iOS app (SwiftPM deps via Xcode)
├── bin/ios/                    # Build/install/launch scripts for iOS
├── templates/
│   └── swedish-vocabulary-template.md # Vocabulary card template
├── CLAUDE.md                   # AI assistant instructions
└── .env.template               # Example environment variables
```

## Dependencies

### Core Dependencies

- **[Zod](https://zod.dev/)** - Schema validation and type inference
- **[Commander.js](https://github.com/tj/commander.js)** - CLI framework
- **[OpenAI](https://github.com/openai/openai-node)** - AI vocab entry generation
- **[p-limit](https://github.com/sindresorhus/p-limit)** - Concurrent request limiting
- **[csv-parse](https://csv.js.org/parse/)** - Kelly frequency list parsing

### Development Dependencies

- **[TypeScript](https://typescriptlang.org/)** - Type safety
- **[Prettier](https://prettier.io/)** - Code formatting
- **[Bun](https://bun.sh/)** - Runtime and package manager

## Development

### Running Tests

```bash
bun test --cwd server
bun run --cwd server typecheck
```

### Code Formatting

```bash
bunx prettier --write .
```

### Code Style

This project uses named arguments for functions with multiple parameters:

```typescript
// Good - named arguments for clarity
createCard({
  content: "Card content",
  deckId: "abc123",
  tags: ["swedish", "alphabet"],
});

// Avoid - positional arguments for multiple params
createCard("Card content", "abc123", ["swedish", "alphabet"]);
```

## License

MIT
