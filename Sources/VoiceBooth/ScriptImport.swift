import Foundation

struct ImportedLine: Hashable {
    var character: String
    var text: String
    var direction: String = ""
    var key: String?
}

/// Turns a pasted or opened script into lines. Understands:
/// - `NAME: line` / `NAME (direction): line` (one per row)
/// - screenplay blocks: a CAPITALISED name on its own row, then the dialogue
/// - `[direction]` or `(direction)` on its own row → applies to the next line
/// - CSV/TSV with a header containing `character` and `text` (+ optional `id`, `direction`)
/// - JSON: an array of {character, text, id?, direction?}, {"lines": [...]},
///   or a voiceover-script.json with {"scenes": [{file, phrases:[{text}]}]}
enum ScriptParser {
    static func parse(_ raw: String) -> [ImportedLine] {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("["), let json = parseJSON(trimmed) { return json }
        if let csv = parseCSV(trimmed) { return csv }
        return parsePlain(trimmed)
    }

    // MARK: JSON

    private static func parseJSON(_ s: String) -> [ImportedLine]? {
        guard let data = s.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if let dict = obj as? [String: Any] {
            if let scenes = dict["scenes"] as? [[String: Any]] {
                var out: [ImportedLine] = []
                for scene in scenes {
                    let file = (scene["file"] as? String) ?? (scene["scene"] as? String) ?? "scene"
                    let who = (scene["character"] as? String) ?? "Narrator"
                    let phrases = (scene["phrases"] as? [[String: Any]]) ?? (scene["lines"] as? [[String: Any]]) ?? []
                    for (i, p) in phrases.enumerated() {
                        guard let t = (p["text"] as? String), !t.isEmpty else { continue }
                        out.append(ImportedLine(character: (p["character"] as? String) ?? who, text: t,
                                                direction: (p["direction"] as? String) ?? "",
                                                key: String(format: "%@-%02d", file, i + 1)))
                    }
                }
                return out
            }
            if let lines = dict["lines"] as? [[String: Any]] { return lines.compactMap(fromDict) }
            return nil
        }
        if let arr = obj as? [[String: Any]] { return arr.compactMap(fromDict) }
        return nil
    }

    private static func fromDict(_ d: [String: Any]) -> ImportedLine? {
        func str(_ keys: [String]) -> String? {
            for k in keys {
                if let v = d[k] as? String, !v.isEmpty { return v }
                if let v = d[k.capitalized] as? String, !v.isEmpty { return v }
            }
            return nil
        }
        guard let text = str(["text", "line", "dialogue", "dialog"]) else { return nil }
        return ImportedLine(character: str(["character", "speaker", "name", "actor"]) ?? "Narrator",
                            text: text,
                            direction: str(["direction", "emotion", "note", "notes"]) ?? "",
                            key: str(["id", "key"]))
    }

    // MARK: CSV / TSV

    private static func parseCSV(_ s: String) -> [ImportedLine]? {
        guard let firstLine = s.split(separator: "\n", maxSplits: 1).first else { return nil }
        let sep: Character = firstLine.contains("\t") ? "\t" : ","
        let header = splitRow(String(firstLine), sep).map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        func col(_ names: [String]) -> Int? { header.firstIndex { names.contains($0) } }
        guard let ti = col(["text", "line", "dialogue", "dialog"]) else { return nil }
        let ci = col(["character", "speaker", "name", "actor"])
        let di = col(["direction", "emotion", "note", "notes"])
        let ki = col(["id", "key"])
        var out: [ImportedLine] = []
        for row in rows(s, sep).dropFirst() {
            func at(_ i: Int?) -> String { guard let i, i < row.count else { return "" }; return row[i].trimmingCharacters(in: .whitespaces) }
            let t = at(ti)
            guard !t.isEmpty else { continue }
            let k = at(ki)
            out.append(ImportedLine(character: at(ci).isEmpty ? "Narrator" : at(ci), text: t, direction: at(di), key: k.isEmpty ? nil : k))
        }
        return out
    }

    private static func splitRow(_ line: String, _ sep: Character) -> [String] {
        rows(line, sep).first ?? []
    }

    /// RFC-4180-ish: quotes, doubled quotes, newlines inside quotes.
    private static func rows(_ s: String, _ sep: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var it = Array(s)
        it.append("\n")
        var i = 0
        while i < it.count {
            let c = it[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < it.count && it[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else { field.append(c) }
            } else if c == "\"" && field.isEmpty {
                quoted = true
            } else if c == sep {
                row.append(field); field = ""
            } else if c == "\n" {
                row.append(field); field = ""
                if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                row = []
            } else { field.append(c) }
            i += 1
        }
        return rows
    }

    // MARK: plain text

    private static let speakerLine = try! NSRegularExpression(
        pattern: #"^\s*([\p{L}\p{N}][\p{L}\p{N} _'’.\-]{0,31}?)\s*(?:\(([^)]*)\)|\[([^\]]*)\])?\s*:\s*(.+)$"#)

    private static func parsePlain(_ s: String) -> [ImportedLine] {
        var out: [ImportedLine] = []
        var current: String?
        var pendingDirection = ""
        for rawLine in s.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }

            // a direction on its own: [whispering] or (angry)
            if (line.hasPrefix("[") && line.hasSuffix("]")) || (line.hasPrefix("(") && line.hasSuffix(")")) {
                pendingDirection = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                continue
            }

            let ns = line as NSString
            if let m = speakerLine.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                func g(_ i: Int) -> String {
                    let r = m.range(at: i)
                    return r.location == NSNotFound ? "" : ns.substring(with: r).trimmingCharacters(in: .whitespaces)
                }
                let name = g(1)
                var dir = g(2).isEmpty ? g(3) : g(2)
                var body = g(4)
                // inline direction right after the colon: "HERO: (shouting) Run!"
                if dir.isEmpty, body.hasPrefix("("), let close = body.firstIndex(of: ")") {
                    dir = String(body[body.index(after: body.startIndex)..<close])
                    body = String(body[body.index(after: close)...]).trimmingCharacters(in: .whitespaces)
                }
                if dir.isEmpty { dir = pendingDirection }
                current = name
                pendingDirection = ""
                if !body.isEmpty { out.append(ImportedLine(character: name, text: body, direction: dir)) }
                continue
            }

            // screenplay-style speaker cue: a short ALL-CAPS name on its own line
            let letters = line.unicodeScalars.filter { CharacterSet.letters.contains($0) }
            if !letters.isEmpty, line.count <= 32, line == line.uppercased(), line.rangeOfCharacter(from: CharacterSet(charactersIn: ".!?,;")) == nil {
                current = line.capitalized
                continue
            }

            out.append(ImportedLine(character: current ?? "Narrator", text: line, direction: pendingDirection))
            pendingDirection = ""
        }
        // Speaker names typed in caps ("HERO") become "Hero"
        return out.map { l in
            var l = l
            if l.character == l.character.uppercased() && l.character.count > 1 { l.character = l.character.capitalized }
            return l
        }
    }
}
