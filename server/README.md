# Mochify Server (Cloudflare Workers + D1 + R2)

Sync backend and audio storage for the native UIKit iOS app (`pontis.learn`) and Bun CLI tools.

## Local Development

```bash
cd server
bun install
bun run db:migrate:local

# Create a local .dev.vars file for wrangler dev:
echo 'API_TOKEN=dev-secret-token' > .dev.vars

bun run dev
```

## Testing & Typecheck

```bash
cd server
bun test
bun run typecheck
```

## First-Time Cloudflare Deploy

```bash
cd server
bunx wrangler login

# 1. Create D1 database and paste the returned database_id into wrangler.toml
bunx wrangler d1 create mochify-db

# 2. Create R2 bucket for ElevenLabs audio clips
bunx wrangler r2 bucket create mochify-audio

# 3. Apply D1 schema migration
bun run db:migrate:remote

# 4. Set your bearer API token secret
bunx wrangler secret put API_TOKEN

# 5. Deploy Worker
bun run deploy
```

## Endpoints
- `GET /health` — health check (public)
- `POST /api/sync` — push local mutations & pull changes since `sinceSeq`
- `GET /api/decks`, `POST /api/decks` — list or upsert decks
- `GET /api/cards?deckId=&missingAudio=1`, `POST /api/cards/batch` — list or bulk upsert cards
- `HEAD|PUT|GET /api/audio/:key` — R2 audio storage (`<sha256>.mp3`)
