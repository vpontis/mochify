# Mochify iOS (`pontis.learn`)

Native UIKit flashcard app targeting **iOS 26+** with local-first SQLite (`GRDB.swift`), FSRS-5 spaced repetition, Tinder-style swipe reviews, and ElevenLabs phrase audio cached from Cloudflare R2.

## Opening & Building

```bash
open ios/Mochify.xcodeproj
```

Or via CLI:

```bash
xcodebuild -project ios/Mochify.xcodeproj -scheme Mochify -destination 'generic/platform=iOS Simulator' -configuration Debug build
```

## First Launch
- On first launch without a configured server, the app seeds a small sample deck (Swedish + English + general facts) so you can immediately try the swipe review flow.
- Open **Settings** (top-right gear) to enter your Cloudflare Worker URL (`http://127.0.0.1:8787` for local `wrangler dev`, or your deployed `*.workers.dev` URL) and `API_TOKEN`, then tap **Sync Now**.
