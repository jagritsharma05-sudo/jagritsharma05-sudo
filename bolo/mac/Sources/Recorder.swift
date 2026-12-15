import AVFoundation

/// Records 16 kHz mono audio into memory. The mic is opened only by start() and closed by stop().
final class Recorder {
    struct HandsFree { var silence: Double; var startTimeout: Double }

    private var engine: AVAudioEngine?
    private var samples: [Float] = []
    private let lock = NSLock()
    private(set) var isRecording = false
    private var startedAt = Date()
    private var maxSeconds = 120.0
    private var handsFree: HandsFree?
    private var noise: Float = -1
    private var heardSpeech = false
    private var lastVoice = Date()
    private var autoStopped = false
    var onLevel: ((Float) -> Void)?
    var onAutoStop: (() -> Void)?

    func start(maxSeconds: Double) throws {
        guard !isRecording else { return }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0,
              let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat) else {
            throw NSError(domain: "Bolo", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone found"])
        }
        lock.lock()
        samples = []; samples.reserveCapacity(16000 * 30)
        handsFree = nil; noise = -1; heardSpeech = false; autoStopped = false
        startedAt = Date(); lastVoice = Date()
        self.maxSeconds = maxSeconds
        lock.unlock()

        input.installTap(onBus: 0, bufferSize: 2048, format: inFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let ratio = 16000.0 / inFormat.sampleRate
            let cap = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: cap) else { return }
            var consumed = false
            var err: NSError?
            converter.convert(to: out, error: &err) { _, status in
                if consumed { status.pointee = .noDataNow; return nil }
                consumed = true; status.pointee = .haveData; return buffer
            }
            guard let ch = out.floatChannelData?[0], out.frameLength > 0 else { return }
            let block = Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
            self.process(block)
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
        isRecording = true
    }

    /// Switch an ongoing recording into hands-free mode (stops by itself when you go quiet).
    func enableHandsFree(_ hf: HandsFree) {
        lock.lock(); handsFree = hf; startedAt = Date(); lastVoice = Date(); lock.unlock()
    }

    private func process(_ block: [Float]) {
        var sum: Float = 0
        var peak: Float = 0
        for s in block { sum += s * s; peak = max(peak, abs(s)) }
        let rms = sqrt(sum / Float(max(block.count, 1))) + 1e-9
        lock.lock()
        samples.append(contentsOf: block)
        let now = Date()
        var stop = Double(samples.count) / 16000 > maxSeconds   // hard safety limit
        if let hf = handsFree {
            if noise < 0 { noise = rms }
            let threshold = max(noise * 3, 0.01)
            if rms > threshold { heardSpeech = true; lastVoice = now }
            else { noise = 0.95 * noise + 0.05 * rms }
            if !heardSpeech { stop = stop || now.timeIntervalSince(startedAt) > hf.startTimeout }
            else { stop = stop || now.timeIntervalSince(lastVoice) > hf.silence }
        }
        let fire = stop && !autoStopped
        if fire { autoStopped = true }
        lock.unlock()
        let level = min(1, peak * 2.5)
        DispatchQueue.main.async { self.onLevel?(level) }
        if fire { DispatchQueue.main.async { self.onAutoStop?() } }
    }

    func stop() -> [Float] {
        guard isRecording, let engine else { return [] }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        isRecording = false
        lock.lock(); let out = samples; samples = []; lock.unlock()
        return out
    }
}
