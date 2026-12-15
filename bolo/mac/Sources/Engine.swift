import Foundation

/// Runs the local speech engine (Python + faster-whisper, in ~/.bolo/venv) as a hidden helper
/// and talks to it with one JSON object per line. Audio is passed in memory only.
final class Engine {
    static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".bolo")
    private var process: Process?
    private var stdin: FileHandle?
    private var buffer = Data()
    private var nextID = 1
    private var callbacks: [Int: ([String: Any]) -> Void] = [:]
    private let lock = NSLock()
    private var quitting = false
    private var restarts = 0
    var onCrash: ((String) -> Void)?

    var python: URL { Engine.home.appendingPathComponent("venv/bin/python") }
    var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: python.path) }

    func start() {
        guard isInstalled else { onCrash?("Speech engine not installed. Run install.sh again."); return }
        let p = Process()
        p.executableURL = python
        p.arguments = ["-m", "bolo.engine"]
        p.currentDirectoryURL = Bundle.main.resourceURL!.appendingPathComponent("engine")
        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        env["HF_HUB_DISABLE_TELEMETRY"] = "1"
        env["TOKENIZERS_PARALLELISM"] = "false"
        p.environment = env
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = Engine.logHandle()
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { return }
            self?.receive(d)
        }
        p.terminationHandler = { [weak self] _ in
            guard let self, !self.quitting else { return }
            self.lock.lock(); let pending = self.callbacks; self.callbacks = [:]; self.lock.unlock()
            for cb in pending.values { DispatchQueue.main.async { cb(["action": "error", "error": "engine restarted"]) } }
            self.restarts += 1
            if self.restarts <= 5 {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(self.restarts)) { self.start() }
            } else {
                DispatchQueue.main.async { self.onCrash?("Speech engine keeps stopping. See ~/.bolo/bolo.log") }
            }
        }
        do { try p.run() } catch { onCrash?("Could not start speech engine: \(error.localizedDescription)"); return }
        process = p
        stdin = inPipe.fileHandleForWriting
    }

    func stop() {
        quitting = true
        process?.terminate()
    }

    static func logHandle() -> FileHandle {
        let url = home.appendingPathComponent("bolo.log")
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        // keep the log small
        if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, size > 1_000_000 {
            try? FileManager.default.removeItem(at: url)
        }
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        let h = try? FileHandle(forWritingTo: url)
        h?.seekToEndOfFile()
        return h ?? FileHandle.nullDevice
    }

    private func receive(_ d: Data) {
        lock.lock()
        buffer.append(d)
        var lines: [Data] = []
        while let nl = buffer.firstIndex(of: 0x0A) {
            lines.append(buffer.subdata(in: buffer.startIndex..<nl))
            buffer.removeSubrange(buffer.startIndex...nl)
        }
        lock.unlock()
        for line in lines {
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let id = obj["id"] as? Int else { continue }
            lock.lock(); let cb = callbacks.removeValue(forKey: id); lock.unlock()
            if let cb { DispatchQueue.main.async { cb(obj) } }
        }
    }

    func request(_ body: [String: Any], _ done: @escaping ([String: Any]) -> Void) {
        guard let stdin else { done(["action": "error", "error": "engine not running"]); return }
        lock.lock()
        let id = nextID; nextID += 1
        callbacks[id] = done
        lock.unlock()
        var msg = body; msg["id"] = id
        guard var data = try? JSONSerialization.data(withJSONObject: msg) else { return }
        data.append(0x0A)
        DispatchQueue.global(qos: .userInitiated).async { try? stdin.write(contentsOf: data) }
    }

    func config(_ done: @escaping ([String: Any]) -> Void) {
        request(["cmd": "config"]) { done($0["config"] as? [String: Any] ?? [:]) }
    }

    func set(_ key: String, _ value: Any, _ done: @escaping ([String: Any]) -> Void) {
        request(["cmd": "set", "key": key, "value": value]) { done($0["config"] as? [String: Any] ?? [:]) }
    }

    /// Loads the model now; tells you which device really runs it ("mps", "cpu") and whether it fell back.
    func warm(_ done: @escaping (_ device: String, _ fellBack: Bool) -> Void = { _, _ in }) {
        request(["cmd": "warm"]) { r in done(r["device"] as? String ?? "cpu", r["fell_back"] as? Bool ?? false) }
    }

    func transcribe(_ samples: [Float], mode: String, focus: [String: String],
                    _ done: @escaping ([String: Any]) -> Void) {
        var pcm = [Int16](repeating: 0, count: samples.count)
        for i in 0..<samples.count { pcm[i] = Int16(max(-1, min(1, samples[i])) * 32767) }
        let b64 = pcm.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString()
        request(["cmd": "transcribe", "audio": b64, "mode": mode, "focus": focus], done)
    }
}
