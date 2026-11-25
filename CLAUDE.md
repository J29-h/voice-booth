# Voice Booth (native macOS app)

## Working rules
- Reply to the user in Arabic, very concise. Never paste full code/logs in chat.
- Read PROGRESS.md first each session; update it after major changes and before ending.
- Git checkpoint before risky changes. Plain commit messages (no co-author lines).
- Never claim something works without testing.

## Conventions
- SwiftUI, SwiftPM only (no Xcode project). Swift 5 language mode; no `@MainActor` annotations on models.
- Theme: navy #101020, purple #7928CA, pink #FF2D95, cyan #00E5FF, paper #FFF4DF, yellow #FFD84D; Impact headings, Marker Felt notes (`Theme.swift`).
- Project on disk = folder with `project.json`, `takes/<lineKey>/take-NN.wav`, `Exports/<date>/`.
- Deleting takes/lines moves files to the Trash, never hard-deletes.

## Commands
- Build + install: `./scripts/build-app.sh --install` → `/Applications/Voice Booth.app` (ad-hoc signed, bundle id `local.voicebooth.app`).
- Headless checks: compile sources except `App.swift` with a test `main.swift` via `swiftc`; render views with `ImageRenderer` (AppKit controls show as placeholders).
