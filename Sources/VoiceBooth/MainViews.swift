import AppKit
import SwiftUI

// MARK: - Welcome

struct WelcomeView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            DotBackground().ignoresSafeArea()
            HStack(alignment: .top, spacing: 48) {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: -14) {
                        ForEach(["VOICE", "BOOTH"], id: \.self) { word in
                            ZStack(alignment: .topLeading) {
                                Text(word).font(Theme.title(96)).foregroundStyle(Theme.pink).offset(x: 6, y: 6)
                                Text(word).font(Theme.title(96)).foregroundStyle(.white)
                            }
                        }
                    }
                    .rotationEffect(.degrees(-3))
                    Text("Record the voices of your characters — for games, animations and videos. Teleprompter, takes, clean-up and game-ready export.")
                        .font(.system(size: 16, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(maxWidth: 420, alignment: .leading)
                    HStack(spacing: 14) {
                        Button { model.sheet = .newProject } label: { Label("NEW PROJECT", systemImage: "plus") }
                            .buttonStyle(ComicButtonStyle(fill: Theme.pink, text: .white, size: 18))
                        Button { model.openPanel() } label: { Label("OPEN…", systemImage: "folder") }
                            .buttonStyle(ComicButtonStyle(fill: Theme.cyan, size: 18))
                    }
                    Button("Try the sample project") {
                        model.createProject(name: "Sample Quest", in: Store.defaultLibrary, sample: true)
                    }
                    .buttonStyle(.link)
                    .foregroundStyle(Theme.yellow)
                }
                .frame(maxWidth: 480, alignment: .leading)

                VStack(alignment: .leading, spacing: 10) {
                    Text("RECENT PROJECTS").font(Theme.title(18)).foregroundStyle(Theme.yellow)
                    if model.recents.isEmpty {
                        Text("Nothing yet. Projects live in Documents › Voice Booth\n(or any folder you choose — even inside your game's repo).")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    ForEach(model.recents, id: \.self) { url in
                        Button { model.open(url) } label: {
                            HStack {
                                Image(systemName: "waveform").foregroundStyle(Theme.pink)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(url.lastPathComponent).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
                                    Text(url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                        .font(.system(size: 10)).foregroundStyle(Theme.ink.opacity(0.55)).lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(10)
                            .inkCard(Theme.paper, radius: 8, offset: 4, line: 2)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Show in Finder") { NSWorkspace.shared.open(url) }
                            Button("Remove from list") { model.forgetRecent(url) }
                        }
                    }
                }
                .frame(width: 340)
            }
            .padding(48)
        }
    }
}

// MARK: - Main split

struct MainSplit: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 250, ideal: 310, max: 420)
        } detail: {
            BoothView()
        }
        .navigationTitle(model.project?.name ?? "Voice Booth")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.sheet = .importScript } label: { Label("Import Script", systemImage: "doc.text") }
                    .help("Paste or open a script (⌘I)")
                Button { model.sheet = .export } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .help("Export game-ready WAVs (⌘E)")
                Menu {
                    Button("New Project…") { model.sheet = .newProject }
                    Button("Open Project…") { model.openPanel() }
                    if model.recents.count > 1 {
                        Divider()
                        ForEach(model.recents.dropFirst(), id: \.self) { url in
                            Button(url.lastPathComponent) { model.open(url) }
                        }
                    }
                    Divider()
                    Button("Rename Project…") { model.sheet = .renameProject }
                    Button("Show in Finder") { model.reveal() }
                    Button("Close Project") { model.closeProject() }
                } label: { Label("Projects", systemImage: "folder") }
            }
        }
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmDelete: VoiceCharacter?

    var body: some View {
        let p = model.project
        List(selection: $model.selection) {
            if let p, p.characters.isEmpty {
                Text("No characters yet.\nAdd one below, or import a script.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(p?.characters ?? []) { c in
                let all = model.lines(for: c)
                let shown = all.filter(model.isVisible)
                Section {
                    ForEach(shown) { line in
                        LineRow(line: line, color: Color(hex: c.color), count: model.takeCounts[line.key] ?? 0)
                            .tag(line.id)
                            .contextMenu { lineMenu(line) }
                    }
                    if shown.isEmpty && model.search.isEmpty && !model.onlyUnrecorded {
                        Button { model.addLine(to: c.id) } label: { Label("Add a line", systemImage: "plus") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                    }
                } header: {
                    CharacterHeader(character: c, done: all.filter { (model.takeCounts[$0.key] ?? 0) > 0 }.count, total: all.count) {
                        confirmDelete = c
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $model.search, placement: .sidebar, prompt: "Search lines")
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                ProgressBar(done: model.recordedCount, total: p?.lines.count ?? 0)
                HStack {
                    Menu {
                        Button("New Character") { model.addCharacter() }
                        Button("New Line") { model.addLine() }
                        Divider()
                        Button("Import Script…") { model.sheet = .importScript }
                    } label: { Label("Add", systemImage: "plus") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    Spacer()
                    Toggle("To do only", isOn: $model.onlyUnrecorded)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                        .help("Hide lines that already have a take")
                }
            }
            .padding(10)
            .background(.bar)
        }
        .confirmationDialog("Delete \(confirmDelete?.name ?? "")?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Delete character and its lines", role: .destructive) {
                if let c = confirmDelete { model.deleteCharacter(c.id) }
            }
        } message: {
            Text("Its lines are removed from the script and their takes are moved to the Trash.")
        }
    }

    @ViewBuilder
    private func lineMenu(_ line: VoiceLine) -> some View {
        Button("Edit Line") { model.selection = line.id; model.editingLineID = line.id }
        Button("Duplicate") { model.duplicateLine(line.id) }
        Button("Move Up") { model.moveLine(line.id, by: -1) }
        Button("Move Down") { model.moveLine(line.id, by: 1) }
        if let dir = model.projectDir {
            Button("Show Takes in Finder") {
                let f = Store.takesDir(dir, key: line.key)
                NSWorkspace.shared.open(FileManager.default.fileExists(atPath: f.path) ? f : Store.takesRoot(dir))
            }
        }
        Divider()
        Button("Delete Line", role: .destructive) { model.deleteLine(line.id) }
    }
}

struct CharacterHeader: View {
    @EnvironmentObject var model: AppModel
    let character: VoiceCharacter
    let done: Int
    let total: Int
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Color(hex: character.color)).frame(width: 10, height: 10)
                .overlay(Circle().stroke(Theme.ink, lineWidth: 1.5))
            Text(character.name.uppercased())
                .font(Theme.title(14))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text("\(done)/\(total)")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(done == total && total > 0 ? Theme.green : .secondary)
            Spacer()
            Menu {
                Button("New Line for \(character.name)") { model.addLine(to: character.id) }
                Button("Edit Character…") { model.sheet = .character(character.id) }
                Button("Move Up") { model.moveCharacter(character.id, by: -1) }
                Button("Move Down") { model.moveCharacter(character.id, by: 1) }
                Divider()
                Button("Delete Character…", role: .destructive, action: onDelete)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.top, 6)
    }
}

struct LineRow: View {
    let line: VoiceLine
    let color: Color
    let count: Int

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: count > 0 ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(count > 0 ? Theme.green : .secondary)
                .font(.system(size: 13))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(line.text.isEmpty ? "(empty line)" : line.text)
                    .font(.system(size: 13))
                    .foregroundStyle(line.text.isEmpty ? .secondary : .primary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(line.key).font(.system(size: 10, design: .monospaced))
                    if !line.direction.isEmpty {
                        Text(line.direction).font(.system(size: 10)).italic().lineLimit(1)
                    }
                }
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(color.opacity(0.35)))
                    .help("\(count) take\(count == 1 ? "" : "s")")
            }
        }
        .padding(.vertical, 2)
    }
}

struct ProgressBar: View {
    let done: Int
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("RECORDED").font(Theme.title(11)).foregroundStyle(.secondary)
                Spacer()
                Text("\(done) / \(total)").font(.system(size: 11, weight: .bold, design: .monospaced))
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule().fill(LinearGradient(colors: [Theme.purple, Theme.pink], startPoint: .leading, endPoint: .trailing))
                        .frame(width: total == 0 ? 0 : g.size.width * CGFloat(done) / CGFloat(total))
                }
            }
            .frame(height: 6)
        }
    }
}
