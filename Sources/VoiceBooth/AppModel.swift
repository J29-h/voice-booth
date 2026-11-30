import AppKit
import AVFoundation
import SwiftUI

enum SheetKind: Identifiable {
    case newProject, importScript, export, character(UUID), renameProject, voiceFX(UUID)
    var id: String {
        switch self {
        case .newProject: "new"
        case .importScript: "import"
        case .export: "export"
        case .character(let id): "char-\(id)"
        case .renameProject: "rename"
        case .voiceFX(let id): "fx-\(id)"
        }
    }
}

enum Phase: Equatable {
    case idle
    case countdown(Int)
    case recording(Date)
}

final class AppModel: ObservableObject {
    @Published var projectDir: URL?
    @Published var project: VoiceProject?
    @Published var selection: UUID? {
        didSet { if selection != oldValue { player.stop(); refreshTakes() } }
    }
    @Published var takes: [TakeInfo] = []
    @Published var fxBusy = false
    /// Applied to every new take when it's saved (raw copy kept in takes/<line>/raw/).
    @Published var noiseLevel: Enhance.NoiseLevel = Enhance.NoiseLevel(rawValue: UserDefaults.standard.object(forKey: "noiseLevel") as? Int ?? 1) ?? .light {
        didSet { UserDefaults.standard.set(noiseLevel.rawValue, forKey: "noiseLevel") }
    }
    @Published var farBoost: Bool = UserDefaults.standard.object(forKey: "farBoost") as? Bool ?? true {
        didSet { UserDefaults.standard.set(farBoost, forKey: "farBoost") }
    }
    @Published var takeCounts: [String: Int] = [:]
    @Published var phase: Phase = .idle
    @Published var sheet: SheetKind?
    @Published var editingLineID: UUID?
    @Published var search = ""
    @Published var onlyUnrecorded = false
    @Published var toast: String?
    @Published var errorMessage: String?
    @Published var recents: [URL] = []
    @Published var exportProgress: Double?
    @Published var countIn: Int { didSet { UserDefaults.standard.set(countIn, forKey: "countIn") } }
    @Published var autoAdvance: Bool { didSet { UserDefaults.standard.set(autoAdvance, forKey: "autoAdvance") } }

    let recorder = Recorder()
    let player = Player()
    private var countdownTimer: Timer?
    private var keyMonitor: Any?
    private var toastTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    init() {
        let d = UserDefaults.standard
        countIn = d.object(forKey: "countIn") as? Int ?? 3
        autoAdvance = d.object(forKey: "autoAdvance") as? Bool ?? true
        recents = (d.stringArray(forKey: "recents") ?? [])
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            .filter(Store.isProject)
        installKeyMonitor()
        // Mic only runs while the app is in front (or mid-take), so the orange mic dot isn't always on.
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.project != nil else { return }
            self.startMic()
        })
        observers.append(nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.phase == .idle else { return }
            self.recorder.stop()
        })
        if let last = recents.first { open(last) }
    }

    // MARK: derived

    var selectedLine: VoiceLine? {
        guard let id = selection else { return nil }
        return project?.lines.first { $0.id == id }
    }

    func character(_ id: UUID) -> VoiceCharacter? { project?.characters.first { $0.id == id } }

    func lines(for c: VoiceCharacter) -> [VoiceLine] { project?.lines.filter { $0.characterID == c.id } ?? [] }

    /// Every line, grouped in character order (the order of the sidebar).
    var orderedLines: [VoiceLine] {
        guard let p = project else { return [] }
        return p.characters.flatMap { c in p.lines.filter { $0.characterID == c.id } }
    }

    func isVisible(_ l: VoiceLine) -> Bool {
        if onlyUnrecorded && (takeCounts[l.key] ?? 0) > 0 { return false }
        let q = search.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return true }
        let who = character(l.characterID)?.name ?? ""
        return [l.text, l.key, l.direction, who].contains { $0.localizedCaseInsensitiveContains(q) }
    }

    var recordedCount: Int { project?.lines.filter { (takeCounts[$0.key] ?? 0) > 0 }.count ?? 0 }

    /// The take that will be exported for a line: the starred one, else the newest.
    func bestTake(_ line: VoiceLine, in list: [TakeInfo]) -> TakeInfo? {
        if let c = line.chosenTake, let t = list.first(where: { $0.url.lastPathComponent == c }) { return t }
        return list.first
    }

    // MARK: projects

    func open(_ dir: URL) {
        do {
            let p = try Store.load(dir)
            stopEverything()
            projectDir = dir
            project = p
            editingLineID = nil
            refreshCounts()
            selection = orderedLines.first { (takeCounts[$0.key] ?? 0) == 0 }?.id ?? orderedLines.first?.id
            remember(dir)
            startMic()
        } catch {
            errorMessage = "Couldn't open \(dir.lastPathComponent): \(error.localizedDescription)"
            recents.removeAll { $0 == dir }
            saveRecents()
        }
    }

    func createProject(name: String, in parent: URL, sample: Bool) {
        let clean = Store.safeName(name.trimmingCharacters(in: .whitespaces))
        var dir = parent.appendingPathComponent(clean, isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: dir.path) {
            dir = parent.appendingPathComponent("\(clean) \(n)", isDirectory: true)
            n += 1
        }
        var p = VoiceProject(name: name.isEmpty ? "Untitled" : name)
        if sample { p = Self.sampleProject(name: p.name) }
        do {
            try Store.save(p, to: dir)
            try FileManager.default.createDirectory(at: Store.takesRoot(dir), withIntermediateDirectories: true)
            open(dir)
        } catch {
            errorMessage = "Couldn't create the project: \(error.localizedDescription)"
        }
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open a Voice Booth project"
        panel.message = "Choose a project folder (it contains project.json)."
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = Store.defaultLibrary
        guard panel.runModal() == .OK, var url = panel.url else { return }
        if url.lastPathComponent == Store.projectFile { url.deleteLastPathComponent() }
        guard Store.isProject(url) else {
            errorMessage = "That folder isn't a Voice Booth project (no project.json inside)."
            return
        }
        open(url)
    }

    func closeProject() {
        stopEverything()
        recorder.stop()
        project = nil
        projectDir = nil
        selection = nil
        takes = []
    }

    func renameProject(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        mutate { $0.name = n }
    }

    private func remember(_ dir: URL) {
        recents.removeAll { $0.standardizedFileURL == dir.standardizedFileURL }
        recents.insert(dir, at: 0)
        recents = Array(recents.prefix(12))
        saveRecents()
    }

    private func saveRecents() {
        UserDefaults.standard.set(recents.map(\.path), forKey: "recents")
    }

    func forgetRecent(_ dir: URL) {
        recents.removeAll { $0 == dir }
        saveRecents()
    }

    private func mutate(_ change: (inout VoiceProject) -> Void) {
        guard var p = project, let dir = projectDir else { return }
        change(&p)
        project = p
        do { try Store.save(p, to: dir) } catch { errorMessage = "Couldn't save: \(error.localizedDescription)" }
    }

    func reveal(_ url: URL? = nil) {
        guard let u = url ?? projectDir else { return }
        if url == nil || u.hasDirectoryPath { NSWorkspace.shared.open(u) } else { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    }

    // MARK: characters & lines

    @discardableResult
    func addCharacter(name: String? = nil, edit: Bool = true) -> UUID? {
        guard let p = project else { return nil }
        let color = Theme.palette[p.characters.count % Theme.palette.count]
        let c = VoiceCharacter(name: name ?? "Character \(p.characters.count + 1)", color: color)
        mutate { $0.characters.append(c) }
        if edit { sheet = .character(c.id) }
        return c.id
    }

    func updateCharacter(_ c: VoiceCharacter) {
        mutate { p in
            if let i = p.characters.firstIndex(where: { $0.id == c.id }) { p.characters[i] = c }
        }
    }

    func deleteCharacter(_ id: UUID) {
        guard let p = project else { return }
        for l in p.lines where l.characterID == id { trashTakes(key: l.key) }
        if let s = selectedLine, s.characterID == id { selection = nil }
        mutate { p in
            p.lines.removeAll { $0.characterID == id }
            p.characters.removeAll { $0.id == id }
        }
        refreshCounts()
    }

    func moveCharacter(_ id: UUID, by delta: Int) {
        mutate { p in
            guard let i = p.characters.firstIndex(where: { $0.id == id }) else { return }
            let j = i + delta
            guard p.characters.indices.contains(j) else { return }
            p.characters.swapAt(i, j)
        }
    }

    func uniqueKey(_ wanted: String, ignoring id: UUID? = nil) -> String {
        let base = Store.slug(wanted)
        let taken = Set(project?.lines.filter { $0.id != id }.map(\.key) ?? [])
        if !taken.contains(base) { return base }
        var n = 2
        while taken.contains("\(base)_\(n)") { n += 1 }
        return "\(base)_\(n)"
    }

    /// `hero_001`, `hero_002`…
    func nextKey(for characterName: String, extra taken: Set<String> = []) -> String {
        let base = Store.slug(characterName)
        let all = Set(project?.lines.map(\.key) ?? []).union(taken)
        var n = 1
        while all.contains(String(format: "%@_%03d", base, n)) { n += 1 }
        return String(format: "%@_%03d", base, n)
    }

    func addLine(to characterID: UUID? = nil) {
        guard let p = project else { return }
        var cid = characterID ?? selectedLine?.characterID ?? p.characters.first?.id
        if cid == nil { cid = addCharacter(name: "Narrator", edit: false) }
        guard let cid, let c = character(cid) else { return }
        let line = VoiceLine(key: nextKey(for: c.name), characterID: cid, text: "")
        mutate { p in
            // insert after the last line of this character so it lands at the end of its group
            if let last = p.lines.lastIndex(where: { $0.characterID == cid }) { p.lines.insert(line, at: last + 1) } else { p.lines.append(line) }
        }
        selection = line.id
        editingLineID = line.id
    }

    func updateLine(_ new: VoiceLine) {
        guard let dir = projectDir, let old = project?.lines.first(where: { $0.id == new.id }) else { return }
        var line = new
        line.key = uniqueKey(new.key.isEmpty ? (character(new.characterID)?.name ?? "line") : new.key, ignoring: new.id)
        if line.key != old.key {
            let from = Store.takesDir(dir, key: old.key)
            let to = Store.takesDir(dir, key: line.key)
            if FileManager.default.fileExists(atPath: from.path) {
                do { try FileManager.default.moveItem(at: from, to: to) } catch {
                    errorMessage = "Couldn't rename the takes folder: \(error.localizedDescription)"
                    line.key = old.key
                }
            }
        }
        mutate { p in
            guard let i = p.lines.firstIndex(where: { $0.id == line.id }) else { return }
            p.lines[i] = line
            // moved to another character → move to the end of that character's group
            if old.characterID != line.characterID {
                let l = p.lines.remove(at: i)
                if let last = p.lines.lastIndex(where: { $0.characterID == l.characterID }) { p.lines.insert(l, at: last + 1) } else { p.lines.append(l) }
            }
        }
        refreshCounts()
        refreshTakes()
    }

    func deleteLine(_ id: UUID) {
        guard let p = project, let line = p.lines.first(where: { $0.id == id }) else { return }
        let order = orderedLines
        let idx = order.firstIndex { $0.id == id } ?? 0
        trashTakes(key: line.key)
        mutate { $0.lines.removeAll { $0.id == id } }
        if selection == id {
            let rest = orderedLines
            selection = rest.isEmpty ? nil : rest[min(idx, rest.count - 1)].id
        }
        refreshCounts()
    }

    func duplicateLine(_ id: UUID) {
        guard let line = project?.lines.first(where: { $0.id == id }) else { return }
        var copy = VoiceLine(key: uniqueKey(line.key), characterID: line.characterID, text: line.text, direction: line.direction)
        copy.chosenTake = nil
        mutate { p in
            if let i = p.lines.firstIndex(where: { $0.id == id }) { p.lines.insert(copy, at: i + 1) }
        }
        selection = copy.id
    }

    func moveLine(_ id: UUID, by delta: Int) {
        mutate { p in
            guard let i = p.lines.firstIndex(where: { $0.id == id }) else { return }
            let cid = p.lines[i].characterID
            var j = i + delta
            while p.lines.indices.contains(j) && p.lines[j].characterID != cid { j += delta }
            guard p.lines.indices.contains(j) else { return }
            p.lines.swapAt(i, j)
        }
    }

    func importLines(_ items: [ImportedLine]) {
        guard project != nil, !items.isEmpty else { return }
        var firstNew: UUID?
        var newKeys = Set<String>()
        for item in items {
            let name = item.character.trimmingCharacters(in: .whitespaces)
            let cid = project?.characters.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.id
                ?? addCharacter(name: name.isEmpty ? "Narrator" : name, edit: false)
            guard let cid, let c = character(cid) else { continue }
            var key = item.key.map { uniqueKey($0) } ?? nextKey(for: c.name, extra: newKeys)
            if newKeys.contains(key) { key = nextKey(for: c.name, extra: newKeys) }
            newKeys.insert(key)
            let line = VoiceLine(key: key, characterID: cid, text: item.text, direction: item.direction)
            if firstNew == nil { firstNew = line.id }
            mutate { p in
                if let last = p.lines.lastIndex(where: { $0.characterID == cid }) { p.lines.insert(line, at: last + 1) } else { p.lines.append(line) }
            }
        }
        refreshCounts()
        if let f = firstNew { selection = f }
        showToast("Added \(items.count) line\(items.count == 1 ? "" : "s")")
    }

    // MARK: takes

    func refreshCounts() {
        guard let dir = projectDir, let p = project else { takeCounts = [:]; return }
        var counts: [String: Int] = [:]
        for l in p.lines { counts[l.key] = Store.takeCount(dir, key: l.key) }
        takeCounts = counts
        refreshTakes()
    }

    func refreshTakes() {
        guard let dir = projectDir, let l = selectedLine else { takes = []; return }
        takes = Store.listTakes(dir, key: l.key)
        takeCounts[l.key] = takes.count
    }

    func chooseTake(_ t: TakeInfo) {
        guard let l = selectedLine else { return }
        mutate { p in
            if let i = p.lines.firstIndex(where: { $0.id == l.id }) { p.lines[i].chosenTake = t.url.lastPathComponent }
        }
    }

    func chooseTake(number n: Int) {
        // keys 1–9 pick "Take n" as shown in the list
        if let t = takes.first(where: { $0.number == n }) { chooseTake(t) }
    }

    func deleteTake(_ t: TakeInfo) {
        player.stop()
        do {
            try FileManager.default.trashItem(at: t.url, resultingItemURL: nil)
            showToast("Take moved to the Trash")
        } catch {
            errorMessage = "Couldn't delete: \(error.localizedDescription)"
        }
        if let l = selectedLine, l.chosenTake == t.url.lastPathComponent {
            mutate { p in
                if let i = p.lines.firstIndex(where: { $0.id == l.id }) { p.lines[i].chosenTake = nil }
            }
        }
        refreshTakes()
    }

    private func trashTakes(key: String) {
        guard let dir = projectDir else { return }
        let folder = Store.takesDir(dir, key: key)
        if FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.trashItem(at: folder, resultingItemURL: nil)
        }
    }

    /// Copy audio recorded elsewhere (Voice Memos, GarageBand, a phone…) in as takes.
    func importAudio(_ urls: [URL]) {
        guard let dir = projectDir, let l = selectedLine else { return }
        var added = 0
        for u in urls where Store.audioExtensions.contains(u.pathExtension.lowercased()) {
            do {
                let dest = try Store.nextTakeURL(dir, key: l.key, ext: u.pathExtension.lowercased())
                try FileManager.default.copyItem(at: u, to: dest)
                added += 1
            } catch {
                errorMessage = "Couldn't import \(u.lastPathComponent): \(error.localizedDescription)"
            }
        }
        refreshTakes()
        if added > 0 { showToast("Imported \(added) take\(added == 1 ? "" : "s")") }
    }

    func importAudioPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        panel.message = "Choose recordings to add as takes for this line."
        if panel.runModal() == .OK { importAudio(panel.urls) }
    }

    func playBest() {
        guard let l = selectedLine, let t = bestTake(l, in: takes) else { NSSound.beep(); return }
        player.toggle(t.url)
    }

    /// Plays the take as it will sound after export clean-up.
    func previewCleaned(_ t: TakeInfo) {
        let id = t.url.path + "#clean"
        if player.playingID == id { player.stop(); return }
        guard let settings = project?.export else { return }
        do {
            let (x, rate) = try DSP.readMono(t.url)
            let y = DSP.clean(x, rate: rate, .init(targetDB: settings.targetDB))
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("voicebooth-preview.wav")
            try DSP.writeWav(y, rate: rate, to: tmp, bits: 16)
            player.play(tmp, id: id)
        } catch {
            errorMessage = "Couldn't preview: \(error.localizedDescription)"
        }
    }

    /// Plays a take through a voice effect (and clean-up), processed off the main thread.
    func previewFX(_ t: TakeInfo, fx: VoiceFX, id: String? = nil) {
        let pid = id ?? t.url.path + "#fx"
        if player.playingID == pid { player.stop(); return }
        let target = project?.export.targetDB ?? -20
        player.stop()
        fxBusy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { () -> URL in
                let (x, rate) = try DSP.readMono(t.url)
                let y = DSP.clean(VoiceChanger.process(x, rate: rate, fx: fx), rate: rate, .init(targetDB: target))
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("voicebooth-fx-\(UUID().uuidString).wav")
                try DSP.writeWav(y, rate: rate, to: tmp, bits: 16)
                return tmp
            }
            DispatchQueue.main.async {
                self.fxBusy = false
                switch result {
                case .success(let url): self.player.play(url, id: pid)
                case .failure(let e): self.errorMessage = "Couldn't preview: \(e.localizedDescription)"
                }
            }
        }
    }

    func setFX(_ fx: VoiceFX, for characterID: UUID) {
        guard var c = character(characterID) else { return }
        c.fx = fx
        updateCharacter(c)
    }

    // MARK: recording

    func startMic() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            recorder.start()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async {
                    if ok { self.recorder.start() } else { self.micDenied() }
                }
            }
        default:
            micDenied()
        }
    }

    private func micDenied() {
        errorMessage = "Voice Booth needs the microphone. Turn it on in System Settings → Privacy & Security → Microphone."
    }

    func openMicSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(u)
        }
    }

    var isBusy: Bool { phase != .idle }

    func toggleRecord() {
        switch phase {
        case .idle: startRecording()
        case .countdown: cancelRecording()
        case .recording: stopRecording()
        }
    }

    func startRecording() {
        guard selectedLine != nil, phase == .idle else { NSSound.beep(); return }
        if editingLineID != nil { editingLineID = nil }
        player.stop()
        if !recorder.running { startMic() }
        guard recorder.running else { return }
        if countIn <= 0 {
            beginCapture()
            return
        }
        phase = .countdown(countIn)
        NSSound(named: "Tink")?.play()
        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            guard case .countdown(let n) = self.phase else { timer.invalidate(); return }
            if n <= 1 {
                timer.invalidate()
                self.beginCapture()
            } else {
                self.phase = .countdown(n - 1)
                NSSound(named: "Tink")?.play()
            }
        }
    }

    private func beginCapture() {
        recorder.beginCapture()
        phase = .recording(Date())
    }

    func cancelRecording() {
        countdownTimer?.invalidate()
        if case .recording = phase { _ = recorder.endCapture() }
        phase = .idle
    }

    func stopRecording() {
        guard case .recording = phase else { return }
        let samples = recorder.endCapture()
        phase = .idle
        let rate = recorder.sampleRate
        guard let dir = projectDir, let l = selectedLine else { return }
        guard Double(samples.count) / rate > 0.3 else {
            showToast("Too short — take not saved")
            return
        }
        do {
            let url = try Store.nextTakeURL(dir, key: l.key)
            let enhance = noiseLevel != .off || farBoost
            if enhance {
                let raw = url.deletingLastPathComponent().appendingPathComponent("raw", isDirectory: true)
                try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
                try DSP.writeWav(samples, rate: rate, to: raw.appendingPathComponent(url.lastPathComponent), bits: 24)
                let out = Enhance.process(samples, rate: rate, .init(noise: noiseLevel, boost: farBoost))
                try DSP.writeWav(out, rate: rate, to: url, bits: 24)
            } else {
                try DSP.writeWav(samples, rate: rate, to: url, bits: 24)
            }
            refreshTakes()
            let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
            if peak < 0.003 {
                showToast("Saved — but almost nothing was heard. Check the mic picker.")
            } else if peak < 0.02 && !farBoost {
                showToast("Saved — but it's very quiet. Check the mic picker.")
            } else if peak > 0.985 {
                showToast("Saved — it clipped. Back off the mic a little.")
            } else {
                showToast("Saved take \(Store.takeNumber(url))" + (enhance ? " · cleaned" : ""))
            }
            if autoAdvance { next() }
        } catch {
            errorMessage = "Couldn't save the take: \(error.localizedDescription)"
        }
    }

    private func stopEverything() {
        cancelRecording()
        player.stop()
    }

    // MARK: navigation

    func next() { step(1) }
    func previous() { step(-1) }

    private func step(_ dir: Int) {
        guard !isBusy else { return }
        let all = orderedLines
        guard !all.isEmpty else { return }
        guard let cur = selection, let idx = all.firstIndex(where: { $0.id == cur }) else {
            selection = all.first(where: isVisible)?.id
            return
        }
        var i = idx + dir
        while all.indices.contains(i) {
            if isVisible(all[i]) { selection = all[i].id; return }
            i += dir
        }
        NSSound.beep()
    }

    // MARK: keyboard

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.project != nil else { return e }
            if !e.modifierFlags.intersection([.command, .control, .option]).isEmpty { return e }
            guard let win = NSApp.keyWindow, win.sheetParent == nil, NSApp.modalWindow == nil else { return e }
            let responder = win.firstResponder
            if responder is NSText { return e } // typing in a field
            let inList = responder is NSTableView
            switch e.keyCode {
            case 49, 15: // space, R
                self.toggleRecord(); return nil
            case 53: // esc
                if self.isBusy { self.cancelRecording(); return nil }
                if self.editingLineID != nil { self.editingLineID = nil; return nil }
                return e
            case 35: // P
                self.playBest(); return nil
            case 123: self.previous(); return nil // ←
            case 124: self.next(); return nil // →
            case 126: if inList { return e }; self.previous(); return nil // ↑
            case 125: if inList { return e }; self.next(); return nil // ↓
            case 36, 76: // return → edit the line
                if inList || responder === win || responder == nil, !self.isBusy, let id = self.selection {
                    self.editingLineID = id; return nil
                }
                return e
            default:
                if let ch = e.charactersIgnoringModifiers, let n = Int(ch), (1...9).contains(n), !self.isBusy {
                    self.chooseTake(number: n); return nil
                }
                return e
            }
        }
    }

    // MARK: export

    func export(to custom: URL?, settings: ExportSettings) {
        guard let dir = projectDir, let p = project else { return }
        mutate { $0.export = settings }
        stopEverything()
        var jobs: [Exporter.Item] = []
        var missing = 0
        for l in orderedLines {
            guard let c = character(l.characterID) else { continue }
            if let t = bestTake(l, in: Store.listTakes(dir, key: l.key)) {
                jobs.append(.init(line: l, character: c, take: t.url))
            } else { missing += 1 }
        }
        guard !jobs.isEmpty else {
            errorMessage = "Nothing to export yet — record at least one line."
            return
        }
        let stamp: String = {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HH.mm"
            return f.string(from: Date())
        }()
        let dest = custom ?? dir.appendingPathComponent("Exports", isDirectory: true).appendingPathComponent(stamp, isDirectory: true)
        let name = p.name
        exportProgress = 0
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                try Exporter.run(items: jobs, settings: settings, projectName: name, to: dest) { f in
                    DispatchQueue.main.async { self.exportProgress = f }
                }
            }
            DispatchQueue.main.async {
                self.exportProgress = nil
                switch result {
                case .success(let n):
                    self.sheet = nil
                    self.showToast("Exported \(n) line\(n == 1 ? "" : "s")" + (missing > 0 ? " · \(missing) not recorded yet" : ""))
                    NSWorkspace.shared.open(dest)
                case .failure(let e):
                    self.errorMessage = "Export failed: \(e.localizedDescription)"
                }
            }
        }
    }

    // MARK: misc

    func showToast(_ s: String) {
        toast = s
        toastTimer?.invalidate()
        toastTimer = Timer.scheduledTimer(withTimeInterval: 2.6, repeats: false) { [weak self] _ in
            self?.toast = nil
        }
    }

    static func sampleProject(name: String) -> VoiceProject {
        var p = VoiceProject(name: name)
        let narrator = VoiceCharacter(name: "Narrator", color: Theme.palette[2], notes: "Warm storyteller. Unhurried.")
        let hero = VoiceCharacter(name: "Hero", color: Theme.palette[1], notes: "Young, brave, a little out of breath.")
        let boss = VoiceCharacter(name: "Shadow King", color: Theme.palette[0], notes: "Low, slow, enjoys every word.")
        p.characters = [narrator, hero, boss]
        p.lines = [
            VoiceLine(key: "narrator_001", characterID: narrator.id, text: "Long ago, the lights went out over the city of Glass.", direction: "calm, mysterious"),
            VoiceLine(key: "narrator_002", characterID: narrator.id, text: "Only one kid still believed they could be turned back on.", direction: "hopeful"),
            VoiceLine(key: "hero_001", characterID: hero.id, text: "Okay. Okay. I can do this.", direction: "nervous, to self"),
            VoiceLine(key: "hero_002", characterID: hero.id, text: "Hey! Over here!", direction: "shouting"),
            VoiceLine(key: "hero_003", characterID: hero.id, text: "Ugh!", direction: "effort: taking a hit"),
            VoiceLine(key: "shadow_king_001", characterID: boss.id, text: "You came all this way… for a light switch?", direction: "amused, menacing"),
            VoiceLine(key: "shadow_king_002", characterID: boss.id, text: "Then come and take it.", direction: "whisper"),
        ]
        return p
    }
}

enum Exporter {
    struct Item {
        let line: VoiceLine
        let character: VoiceCharacter
        let take: URL
    }

    struct ManifestLine: Codable {
        let id: String
        let character: String
        let file: String
        let text: String
        let direction: String
        let duration: Double
        let take: String
        var voiceFX: String? = nil
    }

    struct Manifest: Codable {
        let project: String
        let exportedAt: String
        let sampleRate: Double
        let bitDepth: Int
        let cleaned: Bool
        let lines: [ManifestLine]
    }

    /// Writes one WAV per line + manifest.json + lines.csv. Returns the number of lines written.
    static func run(items: [Item], settings s: ExportSettings, projectName: String, to dest: URL,
                    progress: (Double) -> Void) throws -> Int {
        let fm = FileManager.default
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        var entries: [ManifestLine] = []
        for (i, item) in items.enumerated() {
            var (x, rate) = try DSP.readMono(item.take)
            if s.applyFX && item.character.fx.isActive { x = VoiceChanger.process(x, rate: rate, fx: item.character.fx) }
            if s.cleanup { x = DSP.clean(x, rate: rate, .init(targetDB: s.targetDB)) }
            x = DSP.resample(x, from: rate, to: s.sampleRate)
            let rel = s.folderPerCharacter ? "\(Store.safeName(item.character.name))/\(item.line.key).wav" : "\(item.line.key).wav"
            let out = dest.appendingPathComponent(rel)
            try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            try DSP.writeWav(x, rate: s.sampleRate, to: out, bits: s.bitDepth)
            entries.append(ManifestLine(id: item.line.key, character: item.character.name, file: rel,
                                        text: item.line.text, direction: item.line.direction,
                                        duration: (Double(x.count) / s.sampleRate * 1000).rounded() / 1000,
                                        take: item.take.lastPathComponent,
                                        voiceFX: s.applyFX && item.character.fx.isActive ? item.character.fx.summary : nil))
            progress(Double(i + 1) / Double(items.count))
        }
        let manifest = Manifest(project: projectName, exportedAt: ISO8601DateFormatter().string(from: Date()),
                                sampleRate: s.sampleRate, bitDepth: s.bitDepth, cleaned: s.cleanup, lines: entries)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(manifest).write(to: dest.appendingPathComponent("manifest.json"), options: .atomic)

        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var csv = "id,character,file,duration,direction,text\n"
        for e in entries {
            csv += [q(e.id), q(e.character), q(e.file), String(e.duration), q(e.direction), q(e.text)].joined(separator: ",") + "\n"
        }
        try csv.write(to: dest.appendingPathComponent("lines.csv"), atomically: true, encoding: .utf8)
        return entries.count
    }
}
