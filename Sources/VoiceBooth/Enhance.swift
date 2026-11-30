import Accelerate
import Foundation

/// Recording enhancement applied when a take is saved: spectral noise reduction
/// and a "far from the mic" boost (rumble filter, presence EQ, voice-levelling AGC, limiter).
enum Enhance {
    enum NoiseLevel: Int, CaseIterable, Identifiable {
        case off = 0, light, strong
        var id: Int { rawValue }
        var label: String { ["Off", "Light", "Strong"][rawValue] }
    }

    struct Options {
        var noise: NoiseLevel = .light
        var boost = true
    }

    static func process(_ input: [Float], rate: Double, _ o: Options) -> [Float] {
        guard !input.isEmpty else { return input }
        var x = input
        let mean = x.reduce(0, +) / Float(x.count)
        for i in x.indices { x[i] -= mean }
        x = biquad(x, highPass(80, rate))
        if o.noise != .off { x = denoise(x, rate: rate, strength: o.noise == .strong ? 1 : 0.6) }
        if o.boost {
            x = biquad(x, peaking(3200, gainDB: 4, q: 0.9, rate))   // presence: consonants cut through
            x = biquad(x, peaking(220, gainDB: -2, q: 1.0, rate))   // less boomy room sound
            x = level(x, rate: rate)
            x = maximize(x)
        }
        return limit(x)
    }

    // MARK: spectral noise reduction (STFT, minimum-statistics noise floor, smoothed Wiener gain)

    static func denoise(_ x: [Float], rate: Double, strength: Float) -> [Float] {
        let n = rate > 32000 ? 2048 : 1024
        let hop = n / 4
        let half = n / 2
        guard x.count > n * 2 else { return x }
        let log2n = vDSP_Length(log2(Double(n)))
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return x }
        defer { vDSP_destroy_fftsetup(setup) }

        var win = [Float](repeating: 0, count: n)
        vDSP_hann_window(&win, vDSP_Length(n), Int32(vDSP_HANN_DENORM))
        let pad = n
        var src = [Float](repeating: 0, count: pad) + x + [Float](repeating: 0, count: pad + n)
        let frames = (x.count + pad) / hop + 1

        // pass 1: magnitude spectra
        var re = [[Float]](), im = [[Float]](), mag = [[Float]]()
        re.reserveCapacity(frames); im.reserveCapacity(frames); mag.reserveCapacity(frames)
        var buf = [Float](repeating: 0, count: n)
        var r = [Float](repeating: 0, count: half), q = [Float](repeating: 0, count: half)
        for f in 0..<frames {
            let s = f * hop
            src.withUnsafeBufferPointer { p in vDSP_vmul(p.baseAddress! + s, 1, win, 1, &buf, 1, vDSP_Length(n)) }
            r.withUnsafeMutableBufferPointer { rp in q.withUnsafeMutableBufferPointer { qp in
                var sp = DSPSplitComplex(realp: rp.baseAddress!, imagp: qp.baseAddress!)
                buf.withUnsafeBufferPointer { $0.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                    vDSP_ctoz($0, 2, &sp, 1, vDSP_Length(half)) } }
                vDSP_fft_zrip(setup, &sp, 1, log2n, FFTDirection(FFT_FORWARD))
            } }
            var m = [Float](repeating: 0, count: half)
            for b in 0..<half { m[b] = sqrt(r[b] * r[b] + q[b] * q[b]) }
            re.append(r); im.append(q); mag.append(m)
        }

        // noise floor per bin: 10th percentile over time (works without a silent lead-in)
        var noise = [Float](repeating: 0, count: half)
        var col = [Float](repeating: 0, count: frames)
        for b in 0..<half {
            for f in 0..<frames { col[f] = mag[f][b] }
            col.sort()
            noise[b] = col[max(0, frames / 10)] * 1.3
        }

        // pass 2: gains → resynthesis
        let over: Float = 1.5 + 1.5 * strength          // over-subtraction
        let floorGain: Float = strength >= 1 ? 0.06 : 0.15 // −24 / −16 dB residual, avoids "musical noise"
        var prev = [Float](repeating: 1, count: half)
        var out = [Float](repeating: 0, count: src.count)
        var norm = [Float](repeating: 0, count: src.count)
        var g = [Float](repeating: 1, count: half)
        for f in 0..<frames {
            for b in 0..<half {
                let snr = mag[f][b] / max(noise[b], 1e-9)
                var v = 1 - over / max(snr * snr, 1e-6)
                v = max(v, floorGain)
                // fast attack, slower release over time keeps speech tails natural
                g[b] = v > prev[b] ? v : max(v, prev[b] * 0.7)
            }
            // smooth across frequency (3 bins)
            var sg = g
            for b in 1..<(half - 1) { sg[b] = (g[b - 1] + 2 * g[b] + g[b + 1]) / 4 }
            prev = g
            r = re[f]; q = im[f]
            for b in 0..<half { r[b] *= sg[b]; q[b] *= sg[b] }
            r.withUnsafeMutableBufferPointer { rp in q.withUnsafeMutableBufferPointer { qp in
                var sp = DSPSplitComplex(realp: rp.baseAddress!, imagp: qp.baseAddress!)
                vDSP_fft_zrip(setup, &sp, 1, log2n, FFTDirection(FFT_INVERSE))
                buf.withUnsafeMutableBufferPointer { $0.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                    vDSP_ztoc(&sp, 1, $0, 2, vDSP_Length(half)) } }
            } }
            let s = f * hop
            for i in 0..<n {
                out[s + i] += buf[i] * win[i]
                norm[s + i] += win[i] * win[i]
            }
        }
        // vDSP real FFT round trip scales by 2n
        let scale = 1 / Float(2 * n)
        var y = [Float](repeating: 0, count: x.count)
        for i in 0..<x.count {
            let k = i + pad
            y[i] = norm[k] > 1e-6 ? out[k] * scale / norm[k] : 0
        }
        _ = src.count
        src.removeAll()
        return y
    }

    // MARK: voice levelling (brings a far/quiet voice up to a strong, even level)

    static func level(_ x: [Float], rate: Double, targetDB: Float = -16, maxBoostDB: Float = 30) -> [Float] {
        let w = max(1, Int(rate * 0.02))
        var env = [Float](repeating: 0, count: x.count / w + 1)
        for b in env.indices {
            let s = b * w, e = min(x.count, s + w)
            guard s < e else { continue }
            var acc: Float = 0
            for i in s..<e { acc += x[i] * x[i] }
            env[b] = sqrt(acc / Float(e - s))
        }
        // speech threshold: well above the (now low) noise floor
        let sorted = env.sorted()
        let floorE = sorted[sorted.count / 10]
        let loud = sorted[min(sorted.count - 1, sorted.count * 95 / 100)]
        let gate = max(floorE * 4, loud * 0.1, 1e-5)
        let speech = env.filter { $0 >= gate }.sorted()
        guard !speech.isEmpty else { return x }
        let target = pow(10, targetDB / 20)
        let maxG = pow(10, maxBoostDB / 20)
        // one overall gain brings the typical speech level to target…
        let main = min(maxG, target / speech[speech.count / 2])
        // …then ride ±6 dB so soft words come up and loud ones go down; pauses are pulled down, not boosted
        var gain = [Float](repeating: 1, count: env.count)
        for b in env.indices {
            if env[b] >= gate {
                gain[b] = min(main * 2, max(main / 2, target / env[b]))
            } else {
                gain[b] = main * max(0.25, env[b] / gate)
            }
        }
        // smooth: fast attack (gain going down), slow release (gain going up)
        var gs = gain
        var cur = gain.first ?? 1
        let down: Float = 0.6, up: Float = 0.06
        for b in gs.indices {
            cur += (gain[b] < cur ? down : up) * (gain[b] - cur)
            gs[b] = cur
        }
        // look-ahead: never let a loud block arrive before its gain has dropped
        for b in stride(from: gs.count - 2, through: 0, by: -1) { gs[b] = min(gs[b], gs[b + 1] / (1 - down * 0.5)) }
        var y = x
        for i in y.indices {
            let p = Float(i) / Float(w) - 0.5
            let b0 = max(0, min(gs.count - 1, Int(floor(p))))
            let b1 = min(gs.count - 1, b0 + 1)
            let t = max(0, min(1, p - Float(b0)))
            y[i] *= gs[b0] * (1 - t) + gs[b1] * t
        }
        return y
    }

    // MARK: helpers

    /// As loud as possible without clipping: the 99.9th-percentile sample goes to −1.5 dBFS, the limiter catches the rest.
    static func maximize(_ x: [Float]) -> [Float] {
        guard x.count > 100 else { return x }
        var a = x.map { abs($0) }
        let k = min(a.count - 1, a.count * 999 / 1000)
        let p = a.withUnsafeMutableBufferPointer { buf -> Float in
            var lo = 0, hi = buf.count - 1
            // quickselect
            while lo < hi {
                let pivot = buf[(lo + hi) / 2]
                var i = lo, j = hi
                while i <= j {
                    while buf[i] < pivot { i += 1 }
                    while buf[j] > pivot { j -= 1 }
                    if i <= j { buf.swapAt(i, j); i += 1; j -= 1 }
                }
                if k <= j { hi = j } else if k >= i { lo = i } else { break }
            }
            return buf[k]
        }
        a.removeAll()
        guard p > 1e-5 else { return x }
        let g = min(0.84 / p, 30)
        return x.map { $0 * g }
    }

    /// Soft limiter, ceiling ≈ −1 dBFS.
    static func limit(_ x: [Float]) -> [Float] {
        let knee: Float = 0.7, ceil: Float = 0.89
        return x.map { v in
            let a = abs(v)
            guard a > knee else { return v }
            return (v < 0 ? -1 : 1) * (knee + (ceil - knee) * tanh((a - knee) / (ceil - knee)))
        }
    }

    typealias Coeffs = (b0: Float, b1: Float, b2: Float, a1: Float, a2: Float)

    static func highPass(_ f: Double, _ rate: Double) -> Coeffs {
        let w0 = 2 * Double.pi * f / rate, alpha = sin(w0) / (2 * 0.7071), cw = cos(w0), a0 = 1 + alpha
        return (Float((1 + cw) / 2 / a0), Float(-(1 + cw) / a0), Float((1 + cw) / 2 / a0), Float(-2 * cw / a0), Float((1 - alpha) / a0))
    }

    static func peaking(_ f: Double, gainDB: Double, q: Double, _ rate: Double) -> Coeffs {
        let A = pow(10, gainDB / 40), w0 = 2 * Double.pi * f / rate, alpha = sin(w0) / (2 * q), cw = cos(w0)
        let a0 = 1 + alpha / A
        return (Float((1 + alpha * A) / a0), Float(-2 * cw / a0), Float((1 - alpha * A) / a0), Float(-2 * cw / a0), Float((1 - alpha / A) / a0))
    }

    static func biquad(_ x: [Float], _ c: Coeffs) -> [Float] {
        var y = x
        var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0
        for i in x.indices {
            let v = x[i]
            let o = c.b0 * v + c.b1 * x1 + c.b2 * x2 - c.a1 * y1 - c.a2 * y2
            x2 = x1; x1 = v; y2 = y1; y1 = o
            y[i] = o
        }
        return y
    }
}
