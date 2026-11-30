import Foundation

/// Per-character voice transformation: pitch, formant ("body"), auto-tune.
/// Applied offline to a copy of the take — recorded takes are never changed.
struct VoiceFX: Codable, Hashable {
    /// Pitch shift in semitones (−12…+12). Formants are preserved, so it stays a human voice.
    var pitch: Double = 0
    /// Formant shift in semitones (−8…+8). Negative = bigger body / masculine, positive = smaller / feminine.
    var formant: Double = 0
    var autoTune = false
    /// 0 = C … 11 = B
    var key = 0
    var scale: TuneScale = .major
    /// 0 = instant, robotic snap · 1 = slow, natural correction.
    var retune: Double = 0.2
    /// Name of the preset it came from (display only).
    var preset: String = "Original"

    var isActive: Bool { abs(pitch) > 0.01 || abs(formant) > 0.01 || autoTune }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VoiceFX()
        pitch = try c.decodeIfPresent(Double.self, forKey: .pitch) ?? d.pitch
        formant = try c.decodeIfPresent(Double.self, forKey: .formant) ?? d.formant
        autoTune = try c.decodeIfPresent(Bool.self, forKey: .autoTune) ?? d.autoTune
        key = try c.decodeIfPresent(Int.self, forKey: .key) ?? d.key
        scale = try c.decodeIfPresent(TuneScale.self, forKey: .scale) ?? d.scale
        retune = try c.decodeIfPresent(Double.self, forKey: .retune) ?? d.retune
        preset = try c.decodeIfPresent(String.self, forKey: .preset) ?? d.preset
    }

    var summary: String {
        guard isActive else { return "Original" }
        var parts: [String] = []
        if abs(pitch) > 0.01 { parts.append(String(format: "pitch %+.0f", pitch)) }
        if abs(formant) > 0.01 { parts.append(formant < 0 ? "bigger" : "smaller") }
        if autoTune { parts.append("auto-tune") }
        return preset == "Custom" ? parts.joined(separator: " · ") : preset
    }

    struct Preset: Identifiable {
        var id: String { name }
        let name: String
        let icon: String
        let blurb: String
        let fx: VoiceFX
    }

    static func make(_ name: String, pitch: Double, formant: Double, tune: Bool = false, retune: Double = 0.2) -> VoiceFX {
        var f = VoiceFX()
        f.pitch = pitch; f.formant = formant; f.autoTune = tune; f.retune = retune; f.preset = name
        return f
    }

    static let presets: [Preset] = [
        .init(name: "Original", icon: "person.wave.2", blurb: "Your voice, untouched", fx: make("Original", pitch: 0, formant: 0)),
        .init(name: "Deeper", icon: "arrow.down", blurb: "Same person, lower", fx: make("Deeper", pitch: -4, formant: -1)),
        .init(name: "Higher", icon: "arrow.up", blurb: "Same person, higher", fx: make("Higher", pitch: 4, formant: 1)),
        .init(name: "Feminine", icon: "sparkles", blurb: "Lighter, smaller voice", fx: make("Feminine", pitch: 5, formant: 2.5)),
        .init(name: "Masculine", icon: "figure.stand", blurb: "Lower, bigger voice", fx: make("Masculine", pitch: -6, formant: -2.5)),
        .init(name: "Muscular", icon: "figure.strengthtraining.traditional", blurb: "Heavy, broad-chested brute", fx: make("Muscular", pitch: -8, formant: -4)),
        .init(name: "Kid", icon: "figure.child", blurb: "Small and young", fx: make("Kid", pitch: 6, formant: 4)),
        .init(name: "Giant", icon: "mountain.2", blurb: "Huge and slow-sounding", fx: make("Giant", pitch: -10, formant: -6)),
        .init(name: "Monster", icon: "flame", blurb: "Low growl, huge body", fx: make("Monster", pitch: -12, formant: -8)),
        .init(name: "Chipmunk", icon: "hare", blurb: "Tiny cartoon critter", fx: make("Chipmunk", pitch: 10, formant: 8)),
        .init(name: "Robo-Tune", icon: "waveform.path", blurb: "Hard auto-tune snap", fx: make("Robo-Tune", pitch: 0, formant: 0, tune: true, retune: 0)),
        .init(name: "Smooth Tune", icon: "music.note", blurb: "Gentle pitch correction", fx: make("Smooth Tune", pitch: 0, formant: 0, tune: true, retune: 0.35)),
    ]
}

enum TuneScale: String, Codable, CaseIterable, Identifiable {
    case major, minor, chromatic
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var steps: [Int] {
        switch self {
        case .major: [0, 2, 4, 5, 7, 9, 11]
        case .minor: [0, 2, 3, 5, 7, 8, 10]
        case .chromatic: Array(0..<12)
        }
    }
    static let keyNames = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
}

/// Offline voice changer: YIN pitch tracking + TD-PSOLA.
/// Pitch is changed by re-spacing pitch-synchronous grains (formants stay put);
/// formants are moved by resampling each grain; auto-tune varies the pitch ratio per period.
enum VoiceChanger {
    static func process(_ x: [Float], rate: Double, fx: VoiceFX) -> [Float] {
        guard fx.isActive, x.count > Int(rate * 0.05) else { return x }
        let n = x.count
        let hop = 0.01 // seconds per pitch frame
        // 1. Formants: resample so every frequency (formants and pitch) moves by F, length becomes n/F.
        let F = pow(2, min(max(fx.formant, -12), 12) / 12)
        let y = abs(F - 1) < 1e-3 ? x : DSP.resample(x, from: rate, to: rate / F)
        guard y.count > 16 else { return x }
        // 2. PSOLA on y: stretch back to n samples, and move pitch from f0·F to the target.
        let f0 = trackPitch(y, rate: rate, hop: hop)
        let ratios = pitchRatios(f0.map { $0 / F }, fx: fx, hop: hop).map { $0 / F }
        let marks = pitchMarks(y, rate: rate, f0: f0, hop: hop)
        guard !marks.isEmpty else { return x }

        let m = y.count
        var out = [Float](repeating: 0, count: n)
        var wsum = [Float](repeating: 0, count: n)
        var ts = 0.0
        var k = 0
        let frames = ratios.count
        while ts < Double(n) {
            let ta = ts / F
            while k + 1 < marks.count && abs(Double(marks[k + 1].pos) - ta) <= abs(Double(marks[k].pos) - ta) { k += 1 }
            let mk = marks[k]
            let center = Int(ts.rounded())
            let h = max(2, mk.period)
            for j in -h...h {
                let o = center + j, i = mk.pos + j
                if o < 0 || o >= n || i < 0 || i >= m { continue }
                let w = 0.5 + 0.5 * cos(Float.pi * Float(j) / Float(h))
                out[o] += y[i] * w
                wsum[o] += w
            }
            var r = 1.0 / F // unvoiced: keep noise as is, only formants move
            if mk.voiced {
                let fi = min(frames - 1, max(0, Int(Double(mk.pos) / rate / hop)))
                r = ratios[fi]
            }
            ts += max(1, Double(mk.period) / max(r, 0.25))
        }
        for i in 0..<n { out[i] /= max(wsum[i], 0.5) }

        // keep the loudness of the original
        func rms(_ a: [Float]) -> Float {
            var s: Float = 0
            for v in a { s += v * v }
            return sqrt(s / Float(max(a.count, 1)))
        }
        let a = rms(x), b = rms(out)
        if b > 1e-6 {
            let g = min(a / b, 4)
            for i in 0..<n { out[i] *= g }
        }
        return out
    }

    // MARK: pitch tracking (YIN on a ~12 kHz copy)

    static func trackPitch(_ x: [Float], rate: Double, hop: Double) -> [Double] {
        let factor = max(1, Int(rate / 12000))
        let r = rate / Double(factor)
        // low-pass (two one-pole stages ~3 kHz) then decimate
        let a = Float(exp(-2 * Double.pi * 3000 / rate))
        var y1: Float = 0, y2: Float = 0
        var d: [Float] = []
        d.reserveCapacity(x.count / factor + 1)
        for (i, v) in x.enumerated() {
            y1 = (1 - a) * v + a * y1
            y2 = (1 - a) * y1 + a * y2
            if i % factor == 0 { d.append(y2) }
        }
        let minF = 60.0, maxF = 900.0
        let maxLag = Int(r / minF), minLag = max(2, Int(r / maxF))
        let w = maxLag * 2
        let step = max(1, Int(r * hop))
        let frames = x.count / factor / step + 1
        var f0 = [Double](repeating: 0, count: frames)
        var peak: Float = 0
        for v in d { peak = max(peak, abs(v)) }
        let gate = peak * 0.04
        var diff = [Float](repeating: 0, count: maxLag + 1)
        for f in 0..<frames {
            let s = f * step - w / 2
            if s < 0 || s + w + maxLag >= d.count { continue }
            var e: Float = 0
            for i in s..<(s + w) { e = max(e, abs(d[i])) }
            if e < gate { continue }
            for tau in 1...maxLag {
                var acc: Float = 0
                for i in s..<(s + w) {
                    let q = d[i] - d[i + tau]
                    acc += q * q
                }
                diff[tau] = acc
            }
            // cumulative mean normalised difference
            var run: Float = 0
            var best = -1
            var cmnd = [Float](repeating: 1, count: maxLag + 1)
            for tau in 1...maxLag {
                run += diff[tau]
                cmnd[tau] = run > 0 ? diff[tau] * Float(tau) / run : 1
            }
            var tau = minLag
            while tau <= maxLag {
                if cmnd[tau] < 0.15 {
                    while tau + 1 <= maxLag && cmnd[tau + 1] < cmnd[tau] { tau += 1 }
                    best = tau
                    break
                }
                tau += 1
            }
            guard best > 0 else { continue }
            // parabolic interpolation
            var t = Double(best)
            if best > 1 && best < maxLag {
                let a0 = Double(cmnd[best - 1]), a1 = Double(cmnd[best]), a2 = Double(cmnd[best + 1])
                let den = a0 - 2 * a1 + a2
                if abs(den) > 1e-9 { t += 0.5 * (a0 - a2) / den }
            }
            f0[f] = r / t
        }
        // median of 5 on voiced runs, drop isolated blips
        var sm = f0
        for i in f0.indices where f0[i] > 0 {
            let lo = max(0, i - 2), hi = min(f0.count - 1, i + 2)
            var win: [Double] = []
            for j in lo...hi where f0[j] > 0 { win.append(f0[j]) }
            win.sort()
            sm[i] = win.count >= 3 ? win[win.count / 2] : 0
        }
        return sm
    }

    // MARK: target pitch per frame

    static func pitchRatios(_ f0: [Double], fx: VoiceFX, hop: Double) -> [Double] {
        let base = pow(2, min(max(fx.pitch, -24), 24) / 12)
        guard fx.autoTune else { return [Double](repeating: base, count: f0.count) }
        let notes = Set(fx.scale.steps.map { ($0 + fx.key) % 12 })
        // retune 0 → instant; 1 → ~250 ms glide
        let tc = fx.retune * 0.25
        let alpha = tc <= 0.001 ? 1.0 : 1 - exp(-hop / tc)
        var out = [Double](repeating: base, count: f0.count)
        var cur: Double? = nil
        for i in f0.indices {
            guard f0[i] > 0 else { cur = nil; continue }
            let midi = 69 + 12 * log2(f0[i] / 440) + fx.pitch
            var target = midi.rounded()
            var bestD = Double.infinity
            for c in Int(midi) - 7...Int(midi) + 7 where notes.contains(((c % 12) + 12) % 12) {
                let dd = abs(Double(c) - midi)
                if dd < bestD { bestD = dd; target = Double(c) }
            }
            let corr = target - midi
            let next = cur.map { $0 + alpha * (corr - $0) } ?? corr
            cur = next
            out[i] = base * pow(2, next / 12)
        }
        return out
    }

    // MARK: pitch marks

    struct Mark { let pos: Int; let period: Int; let voiced: Bool }

    static func pitchMarks(_ x: [Float], rate: Double, f0: [Double], hop: Double) -> [Mark] {
        let n = x.count
        let unvoicedPeriod = Int(rate / 110)
        var marks: [Mark] = []
        var t = 0
        var lastVoiced = false
        while t < n {
            let fi = min(f0.count - 1, max(0, Int(Double(t) / rate / hop)))
            let f = f0.isEmpty ? 0 : f0[fi]
            if f > 0 {
                let p = max(8, Int(rate / f))
                var pos = t
                // snap to the strongest peak near the prediction so grains line up
                let lo = lastVoiced ? max(0, t - p / 5) : t
                let hi = min(n - 1, lastVoiced ? t + p / 5 : t + p)
                var best: Float = -1
                if lo <= hi {
                    for i in lo...hi where abs(x[i]) > best { best = abs(x[i]); pos = i }
                }
                if let last = marks.last, pos <= last.pos { pos = last.pos + max(1, p / 2) }
                marks.append(Mark(pos: pos, period: p, voiced: true))
                t = pos + p
                lastVoiced = true
            } else {
                marks.append(Mark(pos: t, period: unvoicedPeriod, voiced: false))
                t += unvoicedPeriod
                lastVoiced = false
            }
        }
        return marks
    }
}
