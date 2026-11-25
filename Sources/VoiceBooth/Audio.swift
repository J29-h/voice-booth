import AppKit
import AVFoundation
import Combine
import CoreAudio

struct InputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
}

/// Microphone input: live level meter + capturing takes into memory.
final class Recorder: ObservableObject {
    @Published var level: Float = 0
    @Published var clipped = false
    @Published var running = false
    @Published var devices: [InputDevice] = []
    @Published var selectedUID: String? {
        didSet {
            guard selectedUID != oldValue else { return }
            UserDefaults.standard.set(selectedUID, forKey: "inputUID")
            if running { restart() }
        }
    }
    @Published var lastError: String?
    private(set) var sampleRate: Double = 48000

    private var engine = AVAudioEngine()
    private let lock = NSLock()
    private var capturing = false
    private var captured: [Float] = []
    private var clipTimer: Timer?
    private var configObserver: NSObjectProtocol?

    init() {
        selectedUID = UserDefaults.standard.string(forKey: "inputUID")
        refreshDevices()
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main) { [weak self] _, _ in
            guard let self else { return }
            self.refreshDevices()
            if self.running && !self.isCapturing { self.restart() }
        }
    }

    var isCapturing: Bool {
        lock.lock(); defer { lock.unlock() }
        return capturing
    }

    func start() {
        guard !running else { return }
        engine = AVAudioEngine()
        let input = engine.inputNode
        if let uid = selectedUID, let dev = devices.first(where: { $0.uid == uid }), let au = input.audioUnit {
            var id = dev.id
            let st = AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                          &id, UInt32(MemoryLayout<AudioDeviceID>.size))
            if st != noErr { lastError = "Couldn't switch to \(dev.name) (error \(st))." }
        }
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else {
            lastError = "No microphone input found."
            return
        }
        sampleRate = fmt.sampleRate
        input.installTap(onBus: 0, bufferSize: 2048, format: fmt) { [weak self] buf, _ in
            self?.process(buf)
        }
        do {
            engine.prepare()
            try engine.start()
            running = true
            lastError = nil
            configObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
            ) { [weak self] _ in
                guard let self, !self.isCapturing else { return }
                self.restart()
            }
        } catch {
            input.removeTap(onBus: 0)
            lastError = "Microphone didn't start: \(error.localizedDescription)"
        }
    }

    func stop() {
        if let o = configObserver { NotificationCenter.default.removeObserver(o) }
        configObserver = nil
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
        level = 0
    }

    func restart() {
        stop()
        start()
    }

    func beginCapture() {
        lock.lock()
        captured.removeAll(keepingCapacity: true)
        capturing = true
        lock.unlock()
    }

    /// Stops capturing and returns the mono samples recorded since `beginCapture`.
    func endCapture() -> [Float] {
        lock.lock()
        capturing = false
        let data = captured
        captured = []
        lock.unlock()
        return data
    }

    private func process(_ buf: AVAudioPCMBuffer) {
        guard let ch = buf.floatChannelData else { return }
        let n = Int(buf.frameLength)
        guard n > 0 else { return }
        // Channel 1 of the interface (a mic on input 1, or the left side of a stereo USB mic).
        let p = ch[0]
        var sum: Float = 0
        var peak: Float = 0
        for i in 0..<n {
            let v = p[i]
            sum += v * v
            peak = max(peak, abs(v))
        }
        lock.lock()
        if capturing { captured.append(contentsOf: UnsafeBufferPointer(start: p, count: n)) }
        lock.unlock()

        let rms = sqrt(sum / Float(n))
        let db = 20 * log10(max(rms, 1e-6))
        let norm = max(0, min(1, (db + 60) / 54))
        DispatchQueue.main.async {
            self.level = norm > self.level ? norm : self.level * 0.75 + norm * 0.25
            if peak >= 0.985 {
                self.clipped = true
                self.clipTimer?.invalidate()
                self.clipTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
                    self?.clipped = false
                }
            }
        }
    }

    func refreshDevices() {
        devices = Recorder.inputDevices()
    }

    static func inputDevices() -> [InputDevice] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(sys, &addr, 0, nil, &size, &ids) == noErr else { return [] }

        return ids.compactMap { id in
            guard inputChannels(id) > 0 else { return nil }
            let name = stringProperty(id, kAudioObjectPropertyName) ?? "Input \(id)"
            let uid = stringProperty(id, kAudioDevicePropertyDeviceUID) ?? "\(id)"
            return InputDevice(id: id, uid: uid, name: name)
        }
    }

    private static func inputChannels(_ id: AudioDeviceID) -> Int {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                              mScope: kAudioDevicePropertyScopeInput,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func stringProperty(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: selector,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }
}

/// Plays one take at a time.
final class Player: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playingID: String?
    private var player: AVAudioPlayer?

    func toggle(_ url: URL, id: String? = nil) {
        let key = id ?? url.path
        if playingID == key { stop() } else { play(url, id: key) }
    }

    func play(_ url: URL, id: String? = nil) {
        stop()
        guard let p = try? AVAudioPlayer(contentsOf: url) else { NSSound.beep(); return }
        p.delegate = self
        p.play()
        player = p
        playingID = id ?? url.path
    }

    func stop() {
        player?.stop()
        player = nil
        playingID = nil
    }

    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            if self.player === p {
                self.player = nil
                self.playingID = nil
            }
        }
    }
}

/// Offline processing: decode, clean up, resample, write WAV.
enum DSP {
    struct CleanOptions {
        var trim = true
        var highPass = true
        var level = true
        var targetDB: Double = -20
    }

    static func readMono(_ url: URL) throws -> (samples: [Float], rate: Double) {
        let file = try AVAudioFile(forReading: url)
        let fmt = file.processingFormat
        let n = AVAudioFrameCount(file.length)
        guard n > 0, let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n) else { return ([], fmt.sampleRate) }
        try file.read(into: buf)
        let len = Int(buf.frameLength)
        let chans = Int(fmt.channelCount)
        var out = [Float](repeating: 0, count: len)
        if let ch = buf.floatChannelData {
            for c in 0..<chans {
                let p = ch[c]
                for i in 0..<len { out[i] += p[i] }
            }
            if chans > 1 {
                let k = 1 / Float(chans)
                for i in 0..<len { out[i] *= k }
            }
        }
        return (out, fmt.sampleRate)
    }

    static func writeWav(_ samples: [Float], rate: Double, to url: URL, bits: Int = 24) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: bits,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let fmt = file.processingFormat
        let chunk = 65536
        var i = 0
        while i < samples.count {
            let m = min(chunk, samples.count - i)
            guard let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(m)) else { break }
            b.frameLength = AVAudioFrameCount(m)
            samples.withUnsafeBufferPointer { src in
                b.floatChannelData![0].update(from: src.baseAddress! + i, count: m)
            }
            try file.write(from: b)
            i += m
        }
    }

    static func resample(_ x: [Float], from: Double, to: Double) -> [Float] {
        guard from != to, !x.isEmpty,
              let inFmt = AVAudioFormat(standardFormatWithSampleRate: from, channels: 1),
              let outFmt = AVAudioFormat(standardFormatWithSampleRate: to, channels: 1),
              let conv = AVAudioConverter(from: inFmt, to: outFmt),
              let inBuf = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: AVAudioFrameCount(x.count))
        else { return x }
        conv.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        inBuf.frameLength = AVAudioFrameCount(x.count)
        x.withUnsafeBufferPointer { inBuf.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
        var fed = false
        var out: [Float] = []
        out.reserveCapacity(Int(Double(x.count) * to / from) + 1024)
        while true {
            guard let ob = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: 8192) else { break }
            var err: NSError?
            let status = conv.convert(to: ob, error: &err) { _, st in
                if fed {
                    st.pointee = .endOfStream
                    return nil
                }
                fed = true
                st.pointee = .haveData
                return inBuf
            }
            if ob.frameLength > 0 {
                out.append(contentsOf: UnsafeBufferPointer(start: ob.floatChannelData![0], count: Int(ob.frameLength)))
            }
            if status == .endOfStream || status == .error || (status == .inputRanDry && ob.frameLength == 0) { break }
        }
        return out
    }

    // MARK: clean-up (trim silence, rumble filter, loudness match, soft limit)

    private static func envelope(_ x: [Float], rate: Double) -> (env: [Float], win: Int) {
        let win = max(1, Int(rate * 0.01))
        let count = (x.count + win - 1) / win
        var env = [Float](repeating: 0, count: count)
        for w in 0..<count {
            let a = w * win
            let b = min(x.count, a + win)
            var s: Float = 0
            for i in a..<b { s += x[i] * x[i] }
            env[w] = sqrt(s / Float(max(1, b - a)))
        }
        return (env, win)
    }

    private static func speechThreshold(_ env: [Float]) -> Float {
        guard !env.isEmpty else { return 0.004 }
        let sorted = env.sorted()
        let noise = sorted[Int(Double(sorted.count) * 0.1)]
        let loud = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        return max(noise * 3, loud * 0.08, 0.004)
    }

    static func trim(_ x: [Float], rate: Double) -> [Float] {
        let (env, win) = envelope(x, rate: rate)
        guard !env.isEmpty else { return x }
        let th = speechThreshold(env)
        var a = 0
        var b = env.count - 1
        while a < b && env[a] < th { a += 1 }
        while b > a && env[b] < th { b -= 1 }
        let start = max(0, a * win - Int(rate * 0.08))
        let end = min(x.count, (b + 1) * win + Int(rate * 0.15))
        return start < end ? Array(x[start..<end]) : x
    }

    static func clean(_ input: [Float], rate: Double, _ o: CleanOptions) -> [Float] {
        guard !input.isEmpty else { return input }
        var x = input
        // DC offset
        let mean = x.reduce(0, +) / Float(x.count)
        for i in x.indices { x[i] -= mean }

        if o.highPass {
            // 2nd-order Butterworth high-pass at 80 Hz (removes desk thumps, traffic rumble)
            let w0 = 2 * Double.pi * 80 / rate
            let alpha = sin(w0) / (2 * 0.7071)
            let cw = cos(w0)
            let a0 = 1 + alpha
            let b0 = Float((1 + cw) / 2 / a0), b1 = Float(-(1 + cw) / a0), b2 = b0
            let a1 = Float(-2 * cw / a0), a2 = Float((1 - alpha) / a0)
            var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0
            for i in x.indices {
                let v = x[i]
                let y = b0 * v + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
                x2 = x1; x1 = v; y2 = y1; y1 = y
                x[i] = y
            }
        }

        if o.trim { x = trim(x, rate: rate) }

        if o.level {
            let (env, _) = envelope(x, rate: rate)
            let th = speechThreshold(env)
            var s: Float = 0
            var n = 0
            for e in env where e >= th {
                s += e * e
                n += 1
            }
            let rms = n > 0 ? sqrt(s / Float(n)) : 0
            if rms > 1e-5 {
                let target = Float(pow(10, o.targetDB / 20))
                let g = min(target / rms, 16)
                for i in x.indices { x[i] *= g }
            }
        }

        // soft limiter above -2 dBFS, then short fades
        let knee: Float = 0.8
        let room: Float = 0.19
        let fade = min(x.count / 2, Int(rate * 0.01))
        for i in x.indices {
            var v = x[i]
            let a = abs(v)
            if a > knee { v = (v < 0 ? -1 : 1) * (knee + room * tanh((a - knee) / room)) }
            if i < fade { v *= Float(i) / Float(fade) }
            if i >= x.count - fade { v *= Float(x.count - 1 - i) / Float(fade) }
            x[i] = v
        }
        return x
    }
}
