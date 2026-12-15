import AppKit
import Combine
import SwiftUI

final class SettingsModel: ObservableObject {
    @Published var config: [String: Any] = [:]
    @Published var mic = Permissions.microphone
    @Published var accessibility = Permissions.accessibility
    @Published var input = Permissions.inputMonitoring
    @Published var engineStatus = "Starting…"
    @Published var hotkeysRunning = false
    var set: (String, Any) -> Void = { _, _ in }
    var restart: () -> Void = {}

    func refreshPermissions() {
        mic = Permissions.microphone
        accessibility = Permissions.accessibility
        input = Permissions.inputMonitoring
    }

    func value(_ path: String) -> Any? {
        var node: Any? = config
        for part in path.split(separator: ".") { node = (node as? [String: Any])?[String(part)] }
        return node
    }

    func binding(_ path: String, _ fallback: String) -> Binding<String> {
        Binding(get: { (self.value(path) as? String) ?? (self.value(path).map { "\($0)" } ?? fallback) },
                set: { v in self.setLocal(path, v); self.set(path, v) })
    }

    func bool(_ path: String, _ fallback: Bool) -> Binding<Bool> {
        Binding(get: { (self.value(path) as? Bool) ?? fallback },
                set: { v in self.setLocal(path, v); self.set(path, v) })
    }

    private func setLocal(_ path: String, _ v: Any) {
        let parts = path.split(separator: ".").map(String.init)
        func put(_ d: [String: Any], _ i: Int) -> [String: Any] {
            var d = d
            if i == parts.count - 1 { d[parts[i]] = v } else { d[parts[i]] = put(d[parts[i]] as? [String: Any] ?? [:], i + 1) }
            return d
        }
        config = put(config, 0)
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                permissions
                card("Dictation") {
                    row("Language") {
                        Picker("", selection: model.binding("language", "auto")) {
                            Text("Auto").tag("auto"); Text("English").tag("en")
                            Text("Hinglish").tag("hinglish"); Text("Hindi").tag("hi")
                        }.pickerStyle(.segmented).frame(width: 300)
                    }
                    row("Hindi written as") {
                        Picker("", selection: model.binding("hindi_script", "roman")) {
                            Text("Roman · kaise ho").tag("roman"); Text("देवनागरी · कैसे हो").tag("devanagari")
                        }.pickerStyle(.segmented).frame(width: 300)
                    }
                    row("Dictation key") {
                        Picker("", selection: model.binding("hotkeys.hold_to_talk", "fn")) {
                            Text("fn / 🌐").tag("fn"); Text("Right ⌥").tag("alt_r")
                            Text("Right ⌘").tag("cmd_r"); Text("Right ⌃").tag("ctrl_r")
                        }.pickerStyle(.segmented).frame(width: 300)
                    }
                    row("Speed") {
                        Picker("", selection: Binding(
                            get: {
                                let d = (model.value("device") as? String) ?? "auto"
                                return ["cpu", "mps"].contains(d) ? d : "auto"
                            },
                            set: { v in model.binding("device", "auto").wrappedValue = v })) {
                            Text("Auto").tag("auto"); Text("Apple GPU").tag("mps"); Text("CPU").tag("cpu")
                        }.pickerStyle(.segmented).frame(width: 300)
                    }
                    row("Accuracy") {
                        Picker("", selection: model.binding("model", "small")) {
                            Text("Fast").tag("small"); Text("Best Hindi (slower)").tag("large-v3-turbo")
                        }.pickerStyle(.segmented).frame(width: 300)
                    }
                }
                card("Smart filter") {
                    Toggle("Only type when a chat or writing app is in front (hands-free mode)",
                           isOn: model.bool("smart_filter.enabled", true))
                    row("Anywhere else") {
                        Picker("", selection: model.binding("smart_filter.elsewhere", "ignore")) {
                            Text("Ignore").tag("ignore"); Text("Copy only").tag("clipboard"); Text("Type anyway").tag("type")
                        }.pickerStyle(.segmented).frame(width: 300)
                    }
                    Text("Chat apps: ChatGPT, Claude, Gemini, Perplexity, Cursor, VS Code, Notion, Slack, WhatsApp, Gmail… Add more in the settings file.")
                        .font(.caption).foregroundColor(.secondary)
                }
                card("Privacy") {
                    Label("Speech is turned into text on this Mac. Audio is never saved or uploaded.", systemImage: "lock.shield")
                    Label("The mic is on only while the pill is listening (orange dot in the menu bar).", systemImage: "mic")
                    Toggle("Keep a history of what I dictated (~/.bolo/history.txt)", isOn: model.bool("privacy.save_history", false))
                    Toggle("Sounds", isOn: model.bool("ui.sounds", true))
                }
                card("How to use") {
                    tip("Hold \(keyLabel), speak, let go", "text appears where your cursor is")
                    tip("Tap \(keyLabel), or click the pill", "hands-free: stops by itself when you go quiet")
                    tip("End with “send it” or “bhej do”", "also presses Enter")
                    tip("Esc, or start typing", "cancel")
                }
                HStack {
                    Button("Open settings file") { NSWorkspace.shared.open(Engine.home.appendingPathComponent("config.yaml")) }
                    Button("Open Bolo folder") { NSWorkspace.shared.open(Engine.home) }
                    Spacer()
                    Text(model.engineStatus).font(.caption).foregroundColor(.secondary)
                }
            }
            .padding(24)
        }
        .frame(minWidth: 560, idealWidth: 580, minHeight: 560, idealHeight: 760)
        .background(Color(nsColor: NSColor(calibratedRed: 0.07, green: 0.07, blue: 0.09, alpha: 1)))
        .preferredColorScheme(.dark)
        .onReceive(timer) { _ in model.refreshPermissions() }
    }

    private var keyLabel: String {
        Hotkeys.HoldKey(rawValue: (model.value("hotkeys.hold_to_talk") as? String) ?? "fn")?.label ?? "fn"
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text("Bolo").font(.system(size: 26, weight: .bold))
                Text("Private voice typing · English · हिंदी · Hinglish").foregroundColor(.secondary)
            }
        }
    }

    private var allAllowed: Bool { model.mic && model.accessibility && model.input }

    private var permissions: some View {
        card(allAllowed ? "Permissions · all set" : "Permissions · action needed") {
            perm("Microphone", "to hear you while the pill is listening", model.mic, pane: "Privacy_Microphone") {
                if Permissions.micUndecided { Permissions.requestMicrophone { _ in model.refreshPermissions() } }
                else { Permissions.open("Privacy_Microphone") }
            }
            perm("Accessibility", "to paste the text where your cursor is", model.accessibility,
                 pane: "Privacy_Accessibility") { Permissions.requestAccessibility() }
            perm("Input Monitoring", "to notice the \(keyLabel) key", model.input,
                 pane: "Privacy_ListenEvent") { Permissions.requestInputMonitoring() }
            if model.input && !model.hotkeysRunning {
                HStack {
                    Image(systemName: "arrow.clockwise.circle.fill").foregroundColor(.orange)
                    Text("Input Monitoring is on. Restart Bolo so the \(keyLabel) key starts working.")
                    Spacer()
                    Button("Restart Bolo") { model.restart() }
                }
            }
            if !allAllowed {
                Text("Click “Open Settings” and switch Bolo on. If Bolo is already listed and switched on but still shows Missing, select it, remove it with −, then click “Open Settings” again. macOS keeps an old entry from an earlier version.")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func perm(_ name: String, _ why: String, _ ok: Bool, pane: String,
                      _ action: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundColor(ok ? .green : .red)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(name).bold()
                    Text(ok ? "Allowed" : "Missing")
                        .font(.caption.bold())
                        .foregroundColor(ok ? .green : .red)
                }
                Text(why).font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            if !ok { Button("Open Settings…", action: action) }
        }
    }

    private func tip(_ a: String, _ b: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(a).bold().frame(width: 230, alignment: .leading)
            Text(b).foregroundColor(.secondary)
        }
    }

    private func row<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack { Text(title); Spacer(); c() }
    }

    private func card<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
            c()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.08)))
    }
}
