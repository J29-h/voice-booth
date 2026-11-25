# Progress — Voice Booth

## Architecture
`Sources/VoiceBooth/`: App (window, menus), AppModel (state, projects, recording flow, key monitor, export), Audio (Recorder via AVAudioEngine + CoreAudio device picker, Player, DSP clean-up/resample/WAV), Models (Codable project, Store file helpers), ScriptImport (NAME: line, screenplay, CSV/TSV, JSON incl. Jana voiceover-script.json), MainViews (welcome, split, sidebar), BoothView (header, teleprompter, controls, takes), Sheets (new/rename project, character, import, export).

## Done (2026-11-25)
- App built, icon, Info.plist with mic usage text, installed to /Applications.
- Verified headlessly: script parser, DSP clean-up, export (WAV + manifest.json + lines.csv), off-screen renders of welcome/booth/recording/countdown.

## Pending
- Real mic take and live-window check (user is trying it; mic permission prompt on first Record).

## Known issues
- None reported yet.
