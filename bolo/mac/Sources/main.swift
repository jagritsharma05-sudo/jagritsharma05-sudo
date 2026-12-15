import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    let engine = Engine()
    let recorder = Recorder()
    let hotkeys = Hotkeys()
    let settings = SettingsModel()
    var pill: PillController!
    var statusItem: NSStatusItem!
    var settingsWindow: NSWindow?

    var config: [String: Any] = [:]
    var state: PillState = .idle { didSet { pill.model.state = state } }
    var handsFree = false
    var focus: [String: String] = [:]
    var configMTime: Date?

    // MARK: launch
    func applicationDidFinishLaunching(_ note: Notification) {
        pill = PillController(onClick: { [weak self] in self?.pillClicked() }, menu: { [weak self] in self?.makeMenu() ?? NSMenu() })
        pill.show()
        setupStatusItem()

        engine.onCrash = { [weak self] msg in self?.pill.model.show(msg, seconds: 6); self?.settings.engineStatus = msg }
        engine.start()
        settings.set = { [weak self] key, value in
            self?.engine.set(key, value) { cfg in
                self?.apply(cfg)
                if key == "device" || key == "model" { self?.warmUp() }   // reload on the new device now
            }
        }
        settings.restart = { [weak self] in self?.restart() }
        reloadConfig()
        warmUp()

        recorder.onLevel = { [weak self] l in self?.pill.model.push(level: l) }
        recorder.onAutoStop = { [weak self] in self?.finish() }

        hotkeys.onHoldStart = { [weak self] in self?.holdStart() }
        hotkeys.onHoldEnd = { [weak self] tap in self?.holdEnd(tap: tap) }
        hotkeys.onCombo = { [weak self] in self?.toggleHandsFree() }
        hotkeys.onEscape = { [weak self] in self?.cancel(nil) }
        hotkeys.onOtherKey = { [weak self] in self?.otherKey() }
        startHotkeysWhenAllowed()

        // pick up hand edits to ~/.bolo/config.yaml
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.checkConfigFile() }

        if !Permissions.allGranted { showSettings() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()   // clicking the Dock icon opens settings
        return true
    }

    func applicationWillTerminate(_ note: Notification) {
        _ = recorder.stop()
        engine.stop()
    }

    private func startHotkeysWhenAllowed() {
        settings.hotkeysRunning = hotkeys.start()
        if settings.hotkeysRunning { return }
        // Input Monitoring not granted yet: keep trying quietly.
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            if self?.hotkeys.start() == true { t.invalidate(); self?.settings.hotkeysRunning = true }
        }
    }

    private func warmUp() {
        settings.engineStatus = "Speech engine: loading…"
        engine.warm { [weak self] device, fellBack in
            let name = device == "mps" ? "Apple GPU" : device.uppercased()
            self?.settings.engineStatus = fellBack
                ? "Speech engine: local · offline · CPU (Apple GPU didn't work here)"
                : "Speech engine: local · offline · \(name)"
        }
    }

    /// Quit and reopen Bolo (macOS only applies Input Monitoring to a freshly started app).
    func restart() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }

    // MARK: config
    func reloadConfig() { engine.config { [weak self] cfg in self?.apply(cfg) } }

    func apply(_ cfg: [String: Any]) {
        guard !cfg.isEmpty else { return }
        config = cfg
        settings.config = cfg
        hotkeys.configure(cfg)
        pill.model.hotkeyLabel = hotkeys.holdKey.label
        statusItem?.menu = makeMenu()
        let showPill = (cfg["ui"] as? [String: Any])?["show_pill"] as? Bool ?? true
        showPill ? pill.show() : pill.hide()
    }

    private func checkConfigFile() {
        let url = Engine.home.appendingPathComponent("config.yaml")
        let m = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if let m, m != configMTime { configMTime = m; reloadConfig() }
    }

    private func section(_ k: String) -> [String: Any] { config[k] as? [String: Any] ?? [:] }
    private func number(_ s: String, _ k: String, _ d: Double) -> Double {
        (section(s)[k] as? NSNumber)?.doubleValue ?? d
    }

    // MARK: controls
    func pillClicked() {
        switch state {
        case .idle: start(handsFree: true)
        case .listening: finish()
        case .thinking: break
        }
    }

    func holdStart() {
        if case .listening = state { return }   // already listening: release/tap will stop it
        start(handsFree: false)
    }

    func holdEnd(tap: Bool) {
        guard case .listening = state else { return }
        if tap && !handsFree && recorderJustStarted {
            // quick tap = hands-free: keep listening until you go quiet
            handsFree = true
            state = .listening(handsFree: true)
            recorder.enableHandsFree(.init(silence: number("hands_free", "silence_seconds", 1.6),
                                           startTimeout: number("hands_free", "start_timeout_seconds", 8)))
        } else {
            finish()
        }
    }

    private var startedAt = Date()
    private var recorderJustStarted: Bool { Date().timeIntervalSince(startedAt) < 0.5 }

    func toggleHandsFree() {
        switch state {
        case .idle: start(handsFree: true)
        case .listening: finish()
        case .thinking: break
        }
    }

    func otherKey() {
        guard case .listening(true) = state else { return }
        if config["cancel_on_typing"] as? Bool ?? true { cancel("You started typing, so I stopped listening") }
    }

    func start(handsFree hf: Bool) {
        guard case .idle = state else { return }
        guard Permissions.microphone else {
            Permissions.requestMicrophone { [weak self] ok in if !ok { self?.showSettings() } }
            return
        }
        focus = Output.frontmost()
        do {
            try recorder.start(maxSeconds: number("hands_free", "max_seconds", 120))
        } catch {
            pill.model.show("Microphone error: \(error.localizedDescription)", seconds: 4)
            sound("Basso")
            return
        }
        startedAt = Date()
        handsFree = hf
        if hf {
            recorder.enableHandsFree(.init(silence: number("hands_free", "silence_seconds", 1.6),
                                           startTimeout: number("hands_free", "start_timeout_seconds", 8)))
        }
        state = .listening(handsFree: hf)
        sound("Tink")
    }

    func cancel(_ reason: String?) {
        guard case .listening = state else { return }
        _ = recorder.stop()
        state = .idle
        if let reason { pill.model.show(reason) }
    }

    func finish() {
        guard case .listening = state else { return }
        let audio = recorder.stop()
        guard audio.count > 16000 * 3 / 10 else { state = .idle; return }   // < 0.3 s: nothing said
        state = .thinking
        sound("Pop")
        let mode = handsFree ? "hands_free" : "hold"
        engine.transcribe(audio, mode: mode, focus: focus) { [weak self] reply in
            self?.deliver(reply)
        }
    }

    private func deliver(_ r: [String: Any]) {
        state = .idle
        let text = r["text"] as? String ?? ""
        let enter = r["enter"] as? Bool ?? false
        let restore = (section("output")["restore_clipboard"] as? Bool) ?? true
        switch r["action"] as? String {
        case "type":
            if Permissions.accessibility {
                Output.paste(text, pressEnter: enter, restoreClipboard: restore)
            } else {
                Output.copy(text)
                pill.model.show("Copied. Allow Accessibility so Bolo can paste for you", seconds: 4)
            }
        case "clipboard":
            Output.copy(text)
            pill.model.show("Not a chat app, so I only copied it")
        case "ignore":
            pill.model.show("You were just talking, so I ignored it")
        case "empty":
            pill.model.show("Didn't catch that")
        default:
            pill.model.show("Something went wrong (see ~/.bolo/bolo.log)", seconds: 4)
            sound("Basso")
        }
    }

    private func sound(_ name: String) {
        guard (section("ui")["sounds"] as? Bool) ?? true else { return }
        let s = NSSound(named: NSSound.Name(name))
        s?.volume = 0.25
        s?.play()
    }

    // MARK: menus & windows
    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let img = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Bolo")
        img?.isTemplate = true
        statusItem.button?.image = img
        statusItem.menu = makeMenu()
    }

    func makeMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: "Start dictation (hands-free)", action: #selector(menuStart), keyEquivalent: "").target = self
        m.addItem(.separator())
        let langs: [(String, String)] = [("auto", "Auto: English / Hindi"), ("en", "English"),
                                         ("hinglish", "Hinglish (Roman letters)"), ("hi", "Hindi")]
        let current = config["language"] as? String ?? "auto"
        for (v, t) in langs {
            let it = NSMenuItem(title: t, action: #selector(menuLanguage(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = v; it.state = v == current ? .on : .off
            m.addItem(it)
        }
        m.addItem(.separator())
        m.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
        m.addItem(withTitle: "Quit Bolo", action: #selector(menuQuit), keyEquivalent: "q").target = self
        return m
    }

    @objc func menuStart() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.start(handsFree: true) } }
    @objc func menuLanguage(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? String else { return }
        engine.set("language", v) { [weak self] cfg in self?.apply(cfg) }
    }
    @objc func menuSettings() { showSettings() }
    @objc func menuQuit() { NSApp.terminate(nil) }

    func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Bolo"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(model: settings))
            w.center()
            settingsWindow = w
        }
        settings.refreshPermissions()
        reloadConfig()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
