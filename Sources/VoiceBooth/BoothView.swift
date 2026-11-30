import AppKit
import SwiftUI

struct BoothView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            BoothHeader()
            if let line = model.selectedLine, let c = model.character(line.characterID) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        CharacterStrip(character: c, line: line)
                        if model.editingLineID == line.id {
                            LineEditor(line: line)
                        } else {
                            PromptCard(line: line, character: c)
                        }
                        RecordControls()
                        TakesPanel(line: line)
                        KeyHints()
                    }
                    .padding(.horizontal, 32)
                    .padding(.vertical, 24)
                    .frame(maxWidth: 1000)
                    .frame(maxWidth: .infinity)
                }
                .dropDestination(for: URL.self) { urls, _ in
                    model.importAudio(urls)
                    return true
                }
            } else {
                EmptyBooth()
            }
        }
        .background(DotBackground().ignoresSafeArea())
        .overlay { CountdownOverlay() }
    }
}

struct BoothHeader: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var rec: Recorder

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                Text("VOICE BOOTH").font(Theme.title(28)).foregroundStyle(Theme.pink).offset(x: 3, y: 3)
                Text("VOICE BOOTH").font(Theme.title(28)).foregroundStyle(.white)
            }
            .rotationEffect(.degrees(-2))
            Text((model.project?.name ?? "").uppercased())
                .font(Theme.title(15))
                .foregroundStyle(Theme.yellow)
                .lineLimit(1)
            Spacer(minLength: 8)
            Picker(selection: $rec.selectedUID) {
                Text("System default mic").tag(String?.none)
                ForEach(rec.devices) { d in Text(d.name).tag(String?.some(d.uid)) }
            } label: {
                Image(systemName: "mic")
            }
            .frame(maxWidth: 230)
            .help("Microphone")
            Menu {
                Picker("Noise cancellation", selection: $model.noiseLevel) {
                    ForEach(Enhance.NoiseLevel.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                Divider()
                Toggle("Far-from-mic boost (as loud as possible)", isOn: $model.farBoost)
                Divider()
                Text("Applied to each new take when it's saved.\nThe untouched recording is kept in the take's raw folder.")
            } label: {
                Label(model.noiseLevel == .off && !model.farBoost ? "RAW MIC" : "CLEAN MIC", systemImage: "waveform.badge.minus")
            }
            .fixedSize()
            .help("Noise cancellation and boost for quiet / far-away voices")
            LevelMeter()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Theme.purple)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.ink).frame(height: 4) }
    }
}

struct LevelMeter: View {
    @EnvironmentObject var rec: Recorder
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            Button { rec.running ? rec.stop() : model.startMic() } label: {
                Image(systemName: rec.running ? "waveform" : "mic.slash.fill")
                    .foregroundStyle(rec.running ? .white : Theme.yellow)
                    .frame(width: 18)
            }
            .buttonStyle(.plain)
            .help(rec.running ? "Mic is live" : (rec.lastError ?? "Mic is off — click to turn on"))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.45))
                LinearGradient(colors: [Theme.cyan, Theme.green, Theme.yellow, Theme.pink], startPoint: .leading, endPoint: .trailing)
                    .mask(alignment: .leading) {
                        GeometryReader { g in
                            Rectangle().frame(width: g.size.width * CGFloat(rec.level))
                        }
                    }
                    .clipShape(Capsule())
            }
            .frame(width: 150, height: 14)
            .overlay(Capsule().stroke(Theme.ink, lineWidth: 2))
            .animation(.linear(duration: 0.08), value: rec.level)
            Text("CLIP")
                .font(Theme.title(12))
                .foregroundStyle(rec.clipped ? Theme.pink : .white.opacity(0.2))
                .help("Lights up when the input is too loud")
        }
    }
}

struct CharacterStrip: View {
    @EnvironmentObject var model: AppModel
    let character: VoiceCharacter
    let line: VoiceLine

    var body: some View {
        let recorded = (model.takeCounts[line.key] ?? 0) > 0
        HStack(alignment: .center, spacing: 14) {
            Button { model.sheet = .character(character.id) } label: {
                Sticker(text: character.name.uppercased(), fill: Color(hex: character.color), angle: -3)
            }
            .buttonStyle(.plain)
            .help("Edit character")
            if !character.notes.isEmpty {
                Text("“\(character.notes)”")
                    .font(Theme.hand(15))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
            }
            Spacer()
            Button { model.sheet = .voiceFX(character.id) } label: {
                Label(character.fx.isActive ? "FX: \(character.fx.summary)" : "VOICE FX", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(ComicButtonStyle(fill: character.fx.isActive ? Theme.pink : Theme.cyan, text: character.fx.isActive ? .white : Theme.ink, size: 13))
            .help("Change how \(character.name) sounds: deeper, higher, feminine, masculine, auto-tune…")
            Text(line.key)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.white.opacity(0.5))
                .textSelection(.enabled)
            Sticker(text: recorded ? "RECORDED" : "NOT RECORDED",
                    fill: recorded ? Theme.green : Theme.paper, angle: 3)
        }
    }
}

struct PromptCard: View {
    @EnvironmentObject var model: AppModel
    let line: VoiceLine
    let character: VoiceCharacter

    var body: some View {
        let isRecording: Bool = { if case .recording = model.phase { return true }; return false }()
        VStack(alignment: .leading, spacing: 14) {
            if !line.direction.isEmpty {
                Text("(\(line.direction))")
                    .font(Theme.hand(22))
                    .foregroundStyle(Theme.purple)
            }
            Text(line.text.isEmpty ? "Empty line — press Return or ✎ to write it." : line.text)
                .font(.system(size: fontSize(line.text), weight: .bold, design: .rounded))
                .foregroundStyle(line.text.isEmpty ? Theme.ink.opacity(0.35) : Theme.ink)
                .lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            HStack {
                if isRecording {
                    RecTimer()
                }
                Spacer()
                Button { model.editingLineID = line.id } label: { Label("Edit", systemImage: "pencil") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.ink.opacity(0.6))
                    .disabled(model.isBusy)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
        .inkCard(Theme.paper, shadow: isRecording ? Theme.pink : Theme.ink, radius: 16, offset: 8, line: 4)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Theme.pink, lineWidth: isRecording ? 5 : 0)
                .padding(-6)
                .opacity(isRecording ? 1 : 0)
        )
        .animation(.easeOut(duration: 0.2), value: isRecording)
    }

    private func fontSize(_ s: String) -> CGFloat {
        switch s.count {
        case ..<60: 40
        case ..<140: 32
        case ..<260: 26
        default: 21
        }
    }
}

struct RecTimer: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
            let start: Date = { if case .recording(let d) = model.phase { return d }; return ctx.date }()
            let t = max(0, ctx.date.timeIntervalSince(start))
            HStack(spacing: 6) {
                Circle().fill(Theme.pink).frame(width: 12, height: 12)
                    .opacity(Int(t * 2).isMultiple(of: 2) ? 1 : 0.3)
                Text(String(format: "REC  %02d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)))
                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                    .foregroundStyle(Theme.pink)
            }
        }
    }
}

struct LineEditor: View {
    @EnvironmentObject var model: AppModel
    let line: VoiceLine
    @State private var draft: VoiceLine
    @FocusState private var focus: Bool

    init(line: VoiceLine) {
        self.line = line
        _draft = State(initialValue: line)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("EDIT LINE").font(Theme.title(16)).foregroundStyle(Theme.purple)
            TextField("What the character says", text: $draft.text, axis: .vertical)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .lineLimit(2...8)
                .textFieldStyle(.plain)
                .foregroundStyle(Theme.ink)
                .focused($focus)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(.white))
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("DIRECTION").font(Theme.title(11)).foregroundStyle(Theme.ink.opacity(0.6))
                    TextField("e.g. whispering, scared", text: $draft.direction)
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("FILE ID").font(Theme.title(11)).foregroundStyle(Theme.ink.opacity(0.6))
                    TextField("hero_001", text: $draft.key)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(width: 180)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("CHARACTER").font(Theme.title(11)).foregroundStyle(Theme.ink.opacity(0.6))
                    Picker("", selection: $draft.characterID) {
                        ForEach(model.project?.characters ?? []) { c in Text(c.name).tag(c.id) }
                    }
                    .labelsHidden()
                    .frame(width: 160)
                }
            }
            .environment(\.colorScheme, .light)
            HStack {
                Button("Delete line", role: .destructive) { model.deleteLine(line.id) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
                Spacer()
                Button("Cancel") { model.editingLineID = nil }
                    .keyboardShortcut(.cancelAction)
                Button("SAVE") {
                    model.updateLine(draft)
                    model.editingLineID = nil
                }
                .buttonStyle(ComicButtonStyle(fill: Theme.yellow, size: 15))
                .keyboardShortcut(.return, modifiers: .command)
            }
            Text("⌘Return saves · Esc cancels · the file ID names the exported WAV")
                .font(.caption).foregroundStyle(Theme.ink.opacity(0.5))
        }
        .padding(24)
        .inkCard(Theme.paper, radius: 16, offset: 8, line: 4)
        .onAppear { focus = true }
    }
}

struct RecordControls: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player

    var body: some View {
        let recording: Bool = { if case .recording = model.phase { return true }; return false }()
        HStack(spacing: 14) {
            Button { model.toggleRecord() } label: {
                Label(recording ? "STOP" : (model.phase == .idle ? "RECORD" : "CANCEL"),
                      systemImage: recording ? "stop.fill" : "circle.fill")
                    .frame(minWidth: 130)
            }
            .buttonStyle(ComicButtonStyle(fill: recording ? Theme.yellow : Theme.pink, text: recording ? Theme.ink : .white, size: 22))
            .help("Space or R")

            Button { model.playBest() } label: {
                Label("BEST TAKE", systemImage: playingBest ? "stop.fill" : "play.fill")
            }
            .buttonStyle(ComicButtonStyle(fill: Theme.cyan, size: 15))
            .disabled(model.takes.isEmpty || model.isBusy)
            .help("P")

            Button { model.previous() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(ComicButtonStyle(fill: Theme.paper, size: 15))
                .disabled(model.isBusy)
                .help("Previous line (←)")
            Button { model.next() } label: { Image(systemName: "chevron.right") }
                .buttonStyle(ComicButtonStyle(fill: Theme.paper, size: 15))
                .disabled(model.isBusy)
                .help("Next line (→)")

            Spacer()

            VStack(alignment: .trailing, spacing: 6) {
                Picker("Count-in", selection: $model.countIn) {
                    Text("Off").tag(0)
                    Text("1").tag(1)
                    Text("2").tag(2)
                    Text("3").tag(3)
                }
                .pickerStyle(.segmented)
                .frame(width: 210)
                Toggle("Jump to next line after a take", isOn: $model.autoAdvance)
                    .toggleStyle(.checkbox)
                    .font(.caption)
            }
        }
    }

    private var playingBest: Bool {
        guard let l = model.selectedLine, let t = model.bestTake(l, in: model.takes) else { return false }
        return player.playingID == t.url.path
    }
}

struct TakesPanel: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    let line: VoiceLine
    @State private var confirmDelete: TakeInfo?

    var body: some View {
        let best = model.bestTake(line, in: model.takes)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("TAKES").font(Theme.title(20)).foregroundStyle(.white)
                Text("\(model.takes.count)").font(Theme.title(20)).foregroundStyle(Theme.yellow)
                Spacer()
                Button { model.importAudioPanel() } label: { Label("Add a recording…", systemImage: "square.and.arrow.down") }
                    .buttonStyle(.borderless)
                    .help("Use a file recorded in another app — or just drag it here")
            }
            if model.takes.isEmpty {
                Text("No takes yet. Press **Space**, wait for 3-2-1, read the line, press **Space** again.\nYou can also drag audio files from Finder onto this window.")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.vertical, 6)
            }
            ForEach(model.takes) { t in
                TakeRow(take: t, isBest: t.id == best?.id, starred: line.chosenTake == t.url.lastPathComponent) {
                    confirmDelete = t
                }
            }
        }
        .padding(18)
        .inkCard(Theme.night2, radius: 14, offset: 5, line: 3)
        .confirmationDialog("Delete take \(confirmDelete?.number ?? 0)?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Move to Trash", role: .destructive) { if let t = confirmDelete { model.deleteTake(t) } }
        }
    }
}

struct TakeRow: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    let take: TakeInfo
    let isBest: Bool
    let starred: Bool
    let onDelete: () -> Void

    var body: some View {
        let playing = player.playingID == take.url.path
        let playingClean = player.playingID == take.url.path + "#clean"
        HStack(spacing: 12) {
            Button { model.chooseTake(take) } label: {
                Image(systemName: isBest ? "star.fill" : "star")
                    .font(.system(size: 16))
                    .foregroundStyle(isBest ? Theme.yellow : .white.opacity(0.4))
            }
            .buttonStyle(.plain)
            .help(isBest ? (starred ? "Best take (picked)" : "Best take (newest — click another star to pick)") : "Make this the take that gets exported (or press \(take.number))")

            Button { player.toggle(take.url) } label: {
                Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(Theme.cyan)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Text("TAKE \(take.number)").font(Theme.title(16)).foregroundStyle(.white)
                Text(take.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
            }
            if isBest {
                Text("BEST").font(Theme.title(11)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Theme.yellow))
            }
            Spacer()
            Text(String(format: "%.1fs", take.duration))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.7))
            Button { model.previewCleaned(take) } label: {
                Label(playingClean ? "Stop" : "Cleaned", systemImage: playingClean ? "stop.fill" : "wand.and.stars")
            }
            .buttonStyle(.borderless)
            .help("Hear it cleaned up (trimmed, rumble removed, level matched)")
            if let c = model.character(model.selectedLine?.characterID ?? UUID()), c.fx.isActive {
                let playingFX = player.playingID == take.url.path + "#fx"
                Button { model.previewFX(take, fx: c.fx) } label: {
                    Label(playingFX ? "Stop" : "With FX", systemImage: playingFX ? "stop.fill" : "slider.horizontal.3")
                }
                .buttonStyle(.borderless)
                .disabled(model.fxBusy)
                .help("Hear it with \(c.name)'s voice effects, the way it will be exported")
            }
            Button { model.reveal(take.url) } label: { Image(systemName: "folder") }
                .buttonStyle(.borderless)
                .help("Show in Finder")
            Button(action: onDelete) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("Move to Trash")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isBest ? Theme.purple.opacity(0.45) : Color.white.opacity(0.05))
        )
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(isBest ? Theme.yellow.opacity(0.7) : .clear, lineWidth: 1.5))
    }
}

struct KeyHints: View {
    var body: some View {
        HStack(spacing: 18) {
            hint("Space", "record / stop")
            hint("P", "play best")
            hint("← →", "prev / next")
            hint("1–9", "pick take")
            hint("Return", "edit line")
            hint("Esc", "cancel")
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(.white.opacity(0.5))
    }

    private func hint(_ key: String, _ what: String) -> some View {
        HStack(spacing: 5) {
            Text(key)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.35)))
            Text(what).font(.system(size: 11))
        }
    }
}

struct EmptyBooth: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "text.bubble")
                .font(.system(size: 56))
                .foregroundStyle(Theme.cyan)
            Text(model.project?.lines.isEmpty == true ? "WRITE YOUR FIRST LINE" : "PICK A LINE")
                .font(Theme.title(34)).foregroundStyle(.white)
            Text(model.project?.lines.isEmpty == true
                 ? "Add characters and lines by hand, or paste a whole script."
                 : "Choose a line on the left to start recording.")
                .foregroundStyle(.white.opacity(0.7))
            if model.project?.lines.isEmpty == true {
                HStack(spacing: 14) {
                    Button { model.sheet = .importScript } label: { Label("IMPORT SCRIPT", systemImage: "doc.text") }
                        .buttonStyle(ComicButtonStyle(fill: Theme.yellow, size: 17))
                    Button { model.addLine() } label: { Label("NEW LINE", systemImage: "plus") }
                        .buttonStyle(ComicButtonStyle(fill: Theme.cyan, size: 17))
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

struct CountdownOverlay: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if case .countdown(let n) = model.phase {
            ZStack {
                Color.black.opacity(0.35).ignoresSafeArea()
                ZStack {
                    Text("\(n)").font(Theme.title(200)).foregroundStyle(Theme.ink).offset(x: 8, y: 8)
                    Text("\(n)").font(Theme.title(200)).foregroundStyle(Theme.yellow)
                }
                .id(n)
                .transition(.scale(scale: 1.6).combined(with: .opacity))
            }
            .animation(.spring(duration: 0.25), value: n)
            .allowsHitTesting(false)
        }
    }
}
