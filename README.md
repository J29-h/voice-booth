# Voice Booth

A native Mac app for recording your characters' voices for games, animations and videos. It has a teleprompter, multiple takes per line, one-key recording, audio clean-up, and game-ready export.

**⬇️ [Download Voice Booth for Mac](https://github.com/J29-h/voice-booth/releases/latest)** (Apple Silicon, macOS 14+) · [All releases](https://github.com/J29-h/voice-booth/releases)

![Voice Booth tour](docs/tour.gif)

**A quick tour:** switch between characters and lines, filter what's left to record, search, paste a script, and export game-ready files.

![Recording a line](docs/workflow.gif)

**Recording a line:** press Record, 3-2-1 count-in, read the line, stop. The take is cleaned, saved, and the next line comes up.

## Download

1. Download **Voice-Booth-1.0-mac-apple-silicon.zip** from the [latest release](https://github.com/J29-h/voice-booth/releases/latest).
2. Double-click the zip, then drag **Voice Booth** into your **Applications** folder.
3. The first time you open it, macOS blocks it because the app isn't from the App Store or a registered Apple developer:
   - Click **Done** on the warning.
   - Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to "Voice Booth".
   - Confirm with **Open Anyway** again. After that it opens normally.

You need a Mac with Apple Silicon (M1 or newer) and macOS 14 Sonoma or later.

## Build it yourself

If you'd rather build from source, you need Apple's command-line tools (run `xcode-select --install` once):

```bash
git clone https://github.com/J29-h/voice-booth.git
cd voice-booth
./scripts/build-app.sh --install
```

This builds **Voice Booth.app** and copies it to `/Applications`.

## How it's organised

**Project → Characters → Lines → Takes**

- A **project** is a folder: `project.json`, `takes/` (every recording, never overwritten) and `Exports/`.
  - New projects go to `~/Documents/Voice Booth/` by default.
  - You can choose any folder instead, such as your game's repo.
- Each **character** has a colour and **voice notes** (how they sound). The notes appear in the booth, so the voice stays consistent across sessions.
- Each **line** has:
  - its text;
  - an acting **direction**, e.g. "whispering";
  - a **file ID**, e.g. `hero_001`, which becomes the exported file name.

## Recording

| Key | Action |
|---|---|
| **Space** / R | Record → 3-2-1 → speak → Space again to stop |
| P | Play the best take |
| ← → | Previous / next line |
| 1–9 | Pick take *n* as the best |
| Return | Edit the line |
| Esc | Cancel the count-in / take |

- Every take is kept. The ★ marks the one that gets exported (the newest take, unless you pick another).
- **Cleaned** plays a take the way it will sound after export.
- The level meter and **CLIP** light show if you're too quiet or too loud. Pick another mic from the header menu.
- To use recordings from other apps (Voice Memos, GarageBand, your phone), drag the files onto the window or click **Add a recording…**.
- The mic only runs while the app is in front.

## Writing the script

Use **⌘I Import Script** to paste text or open a file:

```
NARRATOR: The tower had been silent for a hundred years.
HERO (whispering): Is anyone up there?
[shouting]
HERO: Hello?!
```

Screenplay layout also works: a NAME on its own line, then the dialogue. So do CSV files (`character,text,id,direction`) and JSON. You can also add lines by hand with **⌘L**.

## Clean mic

The **CLEAN MIC** menu in the header controls what happens to each new take when it's saved:
- **Noise cancellation**: Off / Light / Strong. Removes fan, AC, hum and room hiss.
- **Far-from-mic boost** makes a quiet or distant voice clear and as loud as possible without clipping.
- The untouched recording is kept in the take's `raw` folder.

## Voice FX

![Voice FX presets](docs/voice-fx.gif)

Click **VOICE FX** next to the character's name to change how they sound:
- Presets: Deeper, Higher, Feminine, Masculine, Muscular, Kid, Giant, Monster, Chipmunk, Robo-Tune, Smooth Tune.
- **Pitch** moves the note; **Body** changes the size of the voice (bigger = masculine, smaller = feminine).
- **Auto-Tune** snaps to a key and scale; **Retune** goes from robotic snap to natural.
- Effects are per character and are applied on preview (**With FX**) and export. Your recordings are never changed.

## Export (⌘E)

Export writes one WAV per line:

- the ★ best take, named by its file ID, in a folder per character or all in one folder;
- optionally cleaned up: silence trimmed, rumble removed, loudness matched;
- at 44.1 or 48 kHz, 16- or 24-bit.

It also writes `manifest.json` and `lines.csv` (id, character, file, duration, direction, text) for your engine or subtitles. For Unity, export straight into `Assets/Audio/Voice`.

**For the JANA video:**
1. Import `jana-origin-story/src/config/voiceover-script.json`. The lines get IDs like `scene-01-introduction-01`.
2. Record the lines.
3. Export with **All in one folder** and **cleanup off**, choosing `jana-origin-story/public/assets/voiceover/takes/` as the folder.
4. Run `npm run voice:build`.

## Rebuilding after code changes

```bash
cd "voice-booth-app" && ./scripts/build-app.sh --install
```

The source is SwiftUI in `Sources/VoiceBooth/`. It needs no Xcode project, only the Swift toolchain. The app is ad-hoc signed, so it runs on this Mac only. To share it, you'd need to sign it with an Apple Developer ID.

## Using this code

You're welcome to download, build and use Voice Booth for your own recordings. The code is **not** open source: all rights are reserved, so please don't copy, modify or redistribute it.
