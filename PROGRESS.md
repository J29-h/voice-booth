# Progress — Voice Booth

## Architecture
`Sources/VoiceBooth/`: App (window, menus), AppModel (state, projects, recording flow, key monitor, export), Audio (Recorder via AVAudioEngine + CoreAudio device picker, Player, DSP clean-up/resample/WAV), Models (Codable project, Store file helpers), ScriptImport (NAME: line, screenplay, CSV/TSV, JSON incl. Jana voiceover-script.json), MainViews (welcome, split, sidebar), BoothView (header, teleprompter, controls, takes), Sheets (new/rename project, character, import, export).

## Done (2026-11-25)
- App built, icon, Info.plist with mic usage text, installed to /Applications.
- Verified headlessly: script parser, DSP clean-up, export (WAV + manifest.json + lines.csv), off-screen renders of welcome/booth/recording/countdown.

## Voice FX (2026-11-30)
- `VoiceFX.swift`: per-character `VoiceFX` (pitch ±12 st, formant/"body" ±8, auto-tune key/scale/retune, 12 presets) + `VoiceChanger` (YIN pitch on ~12 kHz copy → resample by formant factor → TD-PSOLA back to original length). Takes never modified.
- UI: `FXSheet.swift` (presets grid, sliders, preview on ★ take), "VOICE FX" button in booth character strip, "With FX" button on takes. Export toggle "Apply voice effects" (`ExportSettings.applyFX`), manifest `voiceFX` field. Order: FX → clean-up.
- Tested headlessly on `say` speech: all presets hit target pitch within ~3%, length preserved, no NaN, ~0.1 s per 4 s line; formant shift direction confirmed on synthetic vowel; Robo-Tune raises in-key frames 16%→78%.
- Not tested: live UI of the FX sheet, real mic takes.

## Clean mic (2026-11-30)
- `Enhance.swift`: on save, take is processed: 80 Hz HPF → STFT noise reduction (10th-percentile noise floor, over-subtraction, gain floor, time/frequency smoothing) → presence EQ (+4 dB @3.2k, −2 dB @220) → voice levelling (overall gain + ±6 dB ride, pauses pulled down) → maximize to −1.5 dBFS (99.9th pct) → soft limiter.
- Header "CLEAN MIC" menu: noise Off/Light/Strong, far-from-mic boost toggle (UserDefaults, default Light + boost). Raw original kept at `takes/<line>/raw/take-NN.wav`.
- Tested on simulated far voice (−41 dB speech, fan noise + hum): speech → −13 dB, SNR 9.5 → 22.7 dB, peak −1 dBFS, ~0.04 s per 7 s.
- Not tested: live mic, the header menu on screen. Deleting a take leaves its raw copy.

## Pending
- Real mic take and live-window check (user is trying it; mic permission prompt on first Record).

## Known issues
- None reported yet.

- 2026-12-20: published as a public repo: https://github.com/J29-h/voice-booth (README has install steps; fresh-clone build tested).

- 2026-12-20: README: screenshot + recording-workflow GIF (docs/), "try only, all rights reserved" notice. GIF made from a made-up demo project with synthetic `say` voices.
- 2026-12-20: README: Voice FX GIF (docs/voice-fx.gif).
- 2026-12-20: README visuals are all GIFs now: tour.gif (lines, filter, search, import, export), workflow.gif (record a take), voice-fx.gif.
- 2026-12-20: GitHub release v1.0 with the built app (zip, Apple Silicon, ad-hoc signed — not notarized, README explains "Open Anyway"). `dist/` git-ignored.

## 2026-12-22
- README: added a download link to the latest release at the top.
