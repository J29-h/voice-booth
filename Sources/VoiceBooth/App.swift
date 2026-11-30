import AppKit
import SwiftUI

@main
struct VoiceBoothApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Voice Booth", id: "main") {
            RootView()
                .environmentObject(model)
                .environmentObject(model.recorder)
                .environmentObject(model.player)
                .frame(minWidth: 960, minHeight: 620)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1280, height: 820)
        .commands { BoothCommands(model: model) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct BoothCommands: Commands {
    @ObservedObject var model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Project…") { model.sheet = .newProject }
                .keyboardShortcut("n")
            Button("Open Project…") { model.openPanel() }
                .keyboardShortcut("o")
            Menu("Open Recent") {
                ForEach(model.recents, id: \.self) { url in
                    Button(url.lastPathComponent) { model.open(url) }
                }
            }
            .disabled(model.recents.isEmpty)
            Divider()
            Button("Import Script…") { model.sheet = .importScript }
                .keyboardShortcut("i")
                .disabled(model.project == nil)
            Button("Import Audio as Takes…") { model.importAudioPanel() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(model.selectedLine == nil)
            Button("Export Voice Lines…") { model.sheet = .export }
                .keyboardShortcut("e")
                .disabled(model.project == nil)
            Divider()
            Button("Show Project in Finder") { model.reveal() }
                .disabled(model.project == nil)
            Button("Close Project") { model.closeProject() }
                .disabled(model.project == nil)
        }
        CommandMenu("Booth") {
            Button(model.phase == .idle ? "Record" : "Stop") { model.toggleRecord() }
                .keyboardShortcut("r")
                .disabled(model.selectedLine == nil)
            Button("Play Best Take") { model.playBest() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
            Divider()
            Button("Next Line") { model.next() }
                .keyboardShortcut(.downArrow)
            Button("Previous Line") { model.previous() }
                .keyboardShortcut(.upArrow)
            Divider()
            Button("New Line") { model.addLine() }
                .keyboardShortcut("l")
                .disabled(model.project == nil)
            Button("New Character") { model.addCharacter() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(model.project == nil)
            Divider()
            Button("Microphone Privacy Settings…") { model.openMicSettings() }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            if model.project != nil {
                MainSplit()
            } else {
                WelcomeView()
            }
        }
        .sheet(item: $model.sheet) { kind in
            switch kind {
            case .newProject: NewProjectSheet()
            case .importScript: ImportSheet()
            case .export: ExportSheet()
            case .character(let id): CharacterSheet(characterID: id)
            case .renameProject: RenameProjectSheet()
            case .voiceFX(let id): VoiceFXSheet(characterID: id)
            }
        }
        .overlay(alignment: .bottom) {
            if let t = model.toast {
                Text(t)
                    .font(Theme.title(16))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .inkCard(Theme.yellow, radius: 8, offset: 4, line: 2.5)
                    .padding(.bottom, 26)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(duration: 0.3), value: model.toast)
        .alert("Voice Booth", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            if model.errorMessage?.contains("Privacy") == true {
                Button("Open Settings") { model.openMicSettings() }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}
