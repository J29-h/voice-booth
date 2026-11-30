import AVFoundation
import Foundation

struct VoiceCharacter: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var color: String
    /// Voice notes: how this character sounds (age, accent, energy…). Shown in the booth.
    var notes: String = ""
    /// Voice changer applied on preview/export (takes stay untouched).
    var fx = VoiceFX()

    init(name: String, color: String, notes: String = "") {
        self.name = name
        self.color = color
        self.notes = notes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Character"
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? Theme.palette[0]
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        fx = try c.decodeIfPresent(VoiceFX.self, forKey: .fx) ?? VoiceFX()
    }
}

struct VoiceLine: Codable, Identifiable, Hashable {
    var id = UUID()
    /// File-safe ID used for take folders and exported file names, e.g. `hero_001`.
    var key: String
    var characterID: UUID
    var text: String
    /// Acting direction, e.g. "whispering, scared".
    var direction: String = ""
    /// File name of the take picked as best (nil → newest take).
    var chosenTake: String?

    init(key: String, characterID: UUID, text: String, direction: String = "") {
        self.key = key
        self.characterID = characterID
        self.text = text
        self.direction = direction
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        key = try c.decode(String.self, forKey: .key)
        characterID = try c.decode(UUID.self, forKey: .characterID)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        direction = try c.decodeIfPresent(String.self, forKey: .direction) ?? ""
        chosenTake = try c.decodeIfPresent(String.self, forKey: .chosenTake)
    }
}

struct ExportSettings: Codable, Hashable {
    var sampleRate: Double = 48000
    var bitDepth: Int = 16
    var cleanup = true
    /// Loudness target for cleaned lines, dBFS RMS of the speech.
    var targetDB: Double = -20
    var folderPerCharacter = true
    /// Apply each character's voice effects on export.
    var applyFX = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ExportSettings()
        sampleRate = try c.decodeIfPresent(Double.self, forKey: .sampleRate) ?? d.sampleRate
        bitDepth = try c.decodeIfPresent(Int.self, forKey: .bitDepth) ?? d.bitDepth
        cleanup = try c.decodeIfPresent(Bool.self, forKey: .cleanup) ?? d.cleanup
        targetDB = try c.decodeIfPresent(Double.self, forKey: .targetDB) ?? d.targetDB
        folderPerCharacter = try c.decodeIfPresent(Bool.self, forKey: .folderPerCharacter) ?? d.folderPerCharacter
        applyFX = try c.decodeIfPresent(Bool.self, forKey: .applyFX) ?? d.applyFX
    }
}

struct VoiceProject: Codable {
    var version = 1
    var name: String
    var characters: [VoiceCharacter] = []
    var lines: [VoiceLine] = []
    var export = ExportSettings()

    init(name: String) { self.name = name }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Untitled"
        characters = try c.decodeIfPresent([VoiceCharacter].self, forKey: .characters) ?? []
        lines = try c.decodeIfPresent([VoiceLine].self, forKey: .lines) ?? []
        export = try c.decodeIfPresent(ExportSettings.self, forKey: .export) ?? ExportSettings()
    }
}

struct TakeInfo: Identifiable, Hashable {
    var id: String { url.lastPathComponent }
    let url: URL
    let number: Int
    let date: Date
    let duration: Double
}

enum Store {
    static let fm = FileManager.default
    static let projectFile = "project.json"
    static let audioExtensions: Set<String> = ["wav", "m4a", "mp3", "aif", "aiff", "caf", "mp4", "mov", "flac"]

    static var defaultLibrary: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Voice Booth", isDirectory: true)
    }

    static func isProject(_ dir: URL) -> Bool {
        fm.fileExists(atPath: dir.appendingPathComponent(projectFile).path)
    }

    static func load(_ dir: URL) throws -> VoiceProject {
        let data = try Data(contentsOf: dir.appendingPathComponent(projectFile))
        return try JSONDecoder().decode(VoiceProject.self, from: data)
    }

    static func save(_ p: VoiceProject, to dir: URL) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try enc.encode(p).write(to: dir.appendingPathComponent(projectFile), options: .atomic)
    }

    static func takesRoot(_ dir: URL) -> URL { dir.appendingPathComponent("takes", isDirectory: true) }

    static func takesDir(_ dir: URL, key: String) -> URL {
        takesRoot(dir).appendingPathComponent(key, isDirectory: true)
    }

    static func listTakes(_ dir: URL, key: String) -> [TakeInfo] {
        let folder = takesDir(dir, key: key)
        guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey],
                                                      options: [.skipsHiddenFiles]) else { return [] }
        return items
            .filter { audioExtensions.contains($0.pathExtension.lowercased()) }
            .map { url in
                let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                var duration = 0.0
                if let f = try? AVAudioFile(forReading: url), f.fileFormat.sampleRate > 0 {
                    duration = Double(f.length) / f.fileFormat.sampleRate
                }
                return TakeInfo(url: url, number: takeNumber(url), date: date, duration: duration)
            }
            .sorted { ($0.number, $0.date) > ($1.number, $1.date) }
    }

    static func takeCount(_ dir: URL, key: String) -> Int {
        let folder = takesDir(dir, key: key)
        let items = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        return items.filter { audioExtensions.contains(($0 as NSString).pathExtension.lowercased()) }.count
    }

    static func takeNumber(_ url: URL) -> Int {
        let name = url.deletingPathExtension().lastPathComponent
        let digits = name.reversed().prefix { $0.isNumber }
        return Int(String(digits.reversed())) ?? 0
    }

    static func nextTakeURL(_ dir: URL, key: String, ext: String = "wav") throws -> URL {
        let folder = takesDir(dir, key: key)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let existing = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let n = (existing.map(takeNumber).max() ?? 0) + 1
        return folder.appendingPathComponent(String(format: "take-%02d.%@", n, ext))
    }

    /// Lowercase, file-safe identifier.
    static func slug(_ s: String) -> String {
        let lowered = s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        var out = ""
        var lastUnderscore = false
        for ch in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(ch) && ch.isASCII {
                out.unicodeScalars.append(ch)
                lastUnderscore = false
            } else if ch == "-" {
                out.append("-")
                lastUnderscore = false
            } else if !lastUnderscore {
                out.append("_")
                lastUnderscore = true
            }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "_-"))
        return trimmed.isEmpty ? "line" : String(trimmed.prefix(48))
    }

    /// Safe for file names but keeps the user's capitalisation (used for export folders).
    static func safeName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines).union(.controlCharacters)
        let cleaned = s.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "Untitled" : cleaned
    }
}
