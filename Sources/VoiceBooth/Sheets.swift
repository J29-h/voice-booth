import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SheetFrame<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(Theme.title(26)).foregroundStyle(.white)
            content
        }
        .padding(24)
        .background(Theme.night2)
    }
}

// MARK: - New project

struct NewProjectSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var location = Store.defaultLibrary
    @State private var sample = false

    var body: some View {
        SheetFrame(title: "NEW PROJECT") {
            TextField("Project name (e.g. the game's title)", text: $name)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 15))
            HStack {
                Text("Saved in").foregroundStyle(.secondary)
                Text(location.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Choose…") {
                    let p = NSOpenPanel()
                    p.canChooseDirectories = true
                    p.canChooseFiles = false
                    p.canCreateDirectories = true
                    p.directoryURL = location
                    p.message = "Where should the project folder go? (Your game's folder works great.)"
                    if p.runModal() == .OK, let u = p.url { location = u }
                }
            }
            .font(.callout)
            Toggle("Start with sample characters and lines", isOn: $sample)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("CREATE") {
                    let n = name.trimmingCharacters(in: .whitespaces)
                    dismiss()
                    model.createProject(name: n.isEmpty ? "Untitled" : n, in: location, sample: sample)
                }
                .buttonStyle(ComicButtonStyle(fill: Theme.pink, text: .white, size: 16))
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 520)
    }
}

struct RenameProjectSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        SheetFrame(title: "RENAME PROJECT") {
            TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            Text("Only the display name changes; the folder on disk stays where it is.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("RENAME") { model.renameProject(name); dismiss() }
                    .buttonStyle(ComicButtonStyle(fill: Theme.yellow, size: 15))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 420)
        .onAppear { name = model.project?.name ?? "" }
    }
}

// MARK: - Character

struct CharacterSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let characterID: UUID
    @State private var draft = VoiceCharacter(name: "", color: Theme.palette[0])
    @State private var confirmDelete = false

    var body: some View {
        SheetFrame(title: "CHARACTER") {
            TextField("Name", text: $draft.name)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 15))
            HStack(spacing: 10) {
                ForEach(Theme.palette, id: \.self) { hex in
                    Circle().fill(Color(hex: hex))
                        .frame(width: 26, height: 26)
                        .overlay(Circle().stroke(.white, lineWidth: draft.color == hex ? 3 : 0))
                        .overlay(Circle().stroke(Theme.ink, lineWidth: 1.5))
                        .onTapGesture { draft.color = hex }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Voice notes").font(.callout).foregroundStyle(.secondary)
                TextEditor(text: $draft.notes)
                    .font(.system(size: 13))
                    .frame(height: 80)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.25)))
                Text("How they sound, so every session matches: age, pitch, accent, energy, catchphrases…")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Delete…", role: .destructive) { confirmDelete = true }
                    .buttonStyle(.borderless).foregroundStyle(.red)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("SAVE") {
                    var c = draft
                    c.name = c.name.trimmingCharacters(in: .whitespaces)
                    if c.name.isEmpty { c.name = "Character" }
                    model.updateCharacter(c)
                    dismiss()
                }
                .buttonStyle(ComicButtonStyle(fill: Theme.yellow, size: 15))
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 460)
        .onAppear { if let c = model.character(characterID) { draft = c } }
        .confirmationDialog("Delete \(draft.name)?", isPresented: $confirmDelete) {
            Button("Delete character and its lines", role: .destructive) {
                dismiss()
                model.deleteCharacter(characterID)
            }
        } message: {
            Text("Its lines are removed and their takes are moved to the Trash.")
        }
    }
}

// MARK: - Import script

struct ImportSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var parsed: [ImportedLine] = []

    private let example = """
    NARRATOR: The tower had been silent for a hundred years.
    HERO (whispering): Is anyone up there?
    [shouting]
    HERO: Hello?!
    GOBLIN: Who dares wake me?
    """

    var body: some View {
        SheetFrame(title: "IMPORT SCRIPT") {
            Text("Paste a script below or open a file. One line per row as **NAME: line**. Add direction with **NAME (angry): line** or a **[whispering]** row before it. CSV (character, text, id, direction) and JSON work too.")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.system(size: 13, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                if text.isEmpty {
                    Text(example)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.25))
                        .padding(.horizontal, 13).padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 200)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.3)))

            if !parsed.isEmpty {
                let names = Array(Set(parsed.map(\.character))).sorted()
                VStack(alignment: .leading, spacing: 6) {
                    Text("PREVIEW — \(parsed.count) lines · \(names.joined(separator: ", "))")
                        .font(Theme.title(13)).foregroundStyle(Theme.yellow)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(parsed.prefix(200).enumerated()), id: \.offset) { _, l in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(l.character).font(.system(size: 12, weight: .bold)).frame(width: 110, alignment: .leading).lineLimit(1)
                                    Text(l.text).font(.system(size: 12)).lineLimit(2)
                                    if !l.direction.isEmpty { Text("(\(l.direction))").font(.system(size: 11)).italic().foregroundStyle(.secondary) }
                                    Spacer()
                                    if let k = l.key { Text(k).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 170)
                }
            }

            HStack {
                Button { openFile() } label: { Label("Open file…", systemImage: "doc") }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(parsed.isEmpty ? "ADD LINES" : "ADD \(parsed.count) LINES") {
                    model.importLines(parsed)
                    dismiss()
                }
                .buttonStyle(ComicButtonStyle(fill: Theme.pink, text: .white, size: 16))
                .disabled(parsed.isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .frame(width: 720)
        .onChange(of: text) { _, new in parsed = ScriptParser.parse(new) }
    }

    private func openFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.plainText, .commaSeparatedText, .tabSeparatedText, .json, .text]
        p.allowsOtherFileTypes = true
        p.message = "Choose a script: .txt, .csv, .tsv, .json or .fountain"
        guard p.runModal() == .OK, let u = p.url else { return }
        if let s = try? String(contentsOf: u, encoding: .utf8) { text = s } else { NSSound.beep() }
    }
}

// MARK: - Export

struct ExportSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var s = ExportSettings()
    @State private var custom: URL?

    var body: some View {
        let total = model.project?.lines.count ?? 0
        let ready = model.recordedCount
        SheetFrame(title: "EXPORT VOICE LINES") {
            Text("\(ready) of \(total) lines have a take. Each exports its ★ best take as one WAV named by its file ID, plus **manifest.json** and **lines.csv** (id, character, file, duration, text) for your game engine or subtitles.")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)

            Form {
                Toggle("Clean up audio (trim silence, remove rumble, match loudness)", isOn: $s.cleanup)
                Toggle("Apply each character's voice effects (pitch, body, auto-tune)", isOn: $s.applyFX)
                Picker("Loudness", selection: $s.targetDB) {
                    Text("Quiet (−24 dB)").tag(-24.0)
                    Text("Standard (−20 dB)").tag(-20.0)
                    Text("Loud (−16 dB)").tag(-16.0)
                }
                .disabled(!s.cleanup)
                Picker("Sample rate", selection: $s.sampleRate) {
                    Text("44.1 kHz").tag(44100.0)
                    Text("48 kHz (games & video)").tag(48000.0)
                }
                Picker("Bit depth", selection: $s.bitDepth) {
                    Text("16-bit").tag(16)
                    Text("24-bit").tag(24)
                }
                Picker("Files", selection: $s.folderPerCharacter) {
                    Text("A folder per character").tag(true)
                    Text("All in one folder").tag(false)
                }
                LabeledContent("Save to") {
                    HStack {
                        Text(custom.map { $0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") } ?? "Project › Exports › (date & time)")
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        if custom != nil { Button("Reset") { custom = nil }.buttonStyle(.borderless) }
                        Button("Choose…") { choose() }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            if custom != nil {
                Text("Files go straight into the chosen folder and replace ones with the same name.")
                    .font(.caption).foregroundStyle(Theme.yellow)
            }

            HStack {
                if let p = model.exportProgress {
                    ProgressView(value: p).frame(width: 200)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("EXPORT") { model.export(to: custom, settings: s) }
                    .buttonStyle(ComicButtonStyle(fill: Theme.pink, text: .white, size: 16))
                    .disabled(ready == 0 || model.exportProgress != nil)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 600)
        .onAppear { s = model.project?.export ?? ExportSettings() }
    }

    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.message = "Export the voice files into this folder (e.g. your game's Audio/Voice folder)."
        if p.runModal() == .OK { custom = p.url }
    }
}
