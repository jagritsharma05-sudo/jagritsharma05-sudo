import AppKit
import Carbon.HIToolbox

/// Global keyboard listener (listen-only event tap: it can see keys but never change or block them).
/// Bolo only looks at which key went down/up. It never records what you type.
final class Hotkeys {
    enum HoldKey: String {
        case fn, alt_r, cmd_r, ctrl_r
        var keyCode: Int64 {
            switch self {
            case .fn: return Int64(kVK_Function)
            case .alt_r: return Int64(kVK_RightOption)
            case .cmd_r: return Int64(kVK_RightCommand)
            case .ctrl_r: return Int64(kVK_RightControl)
            }
        }
        var flag: CGEventFlags {
            switch self {
            case .fn: return .maskSecondaryFn
            case .alt_r: return .maskAlternate
            case .cmd_r: return .maskCommand
            case .ctrl_r: return .maskControl
            }
        }
        var label: String {
            switch self {
            case .fn: return "fn"
            case .alt_r: return "Right ⌥"
            case .cmd_r: return "Right ⌘"
            case .ctrl_r: return "Right ⌃"
            }
        }
    }

    var holdKey: HoldKey = .fn
    var comboKeyCode: Int64 = Int64(kVK_Space)
    var comboFlags: CGEventFlags = [.maskControl, .maskAlternate]

    var onHoldStart: (() -> Void)?
    var onHoldEnd: ((_ wasTap: Bool) -> Void)?
    var onCombo: (() -> Void)?
    var onEscape: (() -> Void)?
    var onOtherKey: (() -> Void)?

    private var tap: CFMachPort?
    private var holdDownAt: Date?
    private static let tapSeconds = 0.35

    func configure(_ cfg: [String: Any]) {
        let hk = cfg["hotkeys"] as? [String: Any] ?? [:]
        let hold = (hk["hold_to_talk"] as? String ?? "fn").lowercased()
        holdKey = HoldKey(rawValue: ["right_option": "alt_r", "option_r": "alt_r", "command_r": "cmd_r",
                                     "right_command": "cmd_r", "control_r": "ctrl_r", "globe": "fn"][hold] ?? hold) ?? .fn
        let combo = (hk["hands_free"] as? String ?? "ctrl+alt+space").lowercased().split(separator: "+").map(String.init)
        var flags: CGEventFlags = []
        var code: Int64 = Int64(kVK_Space)
        for part in combo {
            switch part {
            case "ctrl", "control": flags.insert(.maskControl)
            case "alt", "option", "opt": flags.insert(.maskAlternate)
            case "cmd", "command": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            default: if let c = Hotkeys.keyCodes[part] { code = c }
            }
        }
        comboFlags = flags; comboKeyCode = code
    }

    static let keyCodes: [String: Int64] = [
        "space": Int64(kVK_Space), "return": Int64(kVK_Return), "enter": Int64(kVK_Return),
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38,
        "k": 40, "n": 45, "m": 46, "f5": Int64(kVK_F5), "f6": Int64(kVK_F6), "f7": Int64(kVK_F7), "f8": Int64(kVK_F8),
    ]

    /// Needs "Input Monitoring" permission. Returns false if macOS hasn't granted it yet.
    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: CGEventMask(mask), callback: { _, type, event, refcon in
            let me = Unmanaged<Hotkeys>.fromOpaque(refcon!).takeUnretainedValue()
            me.handle(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }, userInfo: me) else { return false }
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        return true
    }

    var isRunning: Bool { tap != nil }

    private func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        // Ignore the keystrokes Bolo itself sends when pasting.
        if event.getIntegerValueField(.eventSourceUserData) == Output.marker { return }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .flagsChanged {
            guard code == holdKey.keyCode else { return }
            let down = event.flags.contains(holdKey.flag)
            if down, holdDownAt == nil {
                holdDownAt = Date()
                onHoldStart?()
            } else if !down, let t = holdDownAt {
                holdDownAt = nil
                onHoldEnd?(Date().timeIntervalSince(t) < Hotkeys.tapSeconds)
            }
            return
        }
        // keyDown
        if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return }
        let relevant: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand, .maskShift]
        if code == comboKeyCode && event.flags.intersection(relevant) == comboFlags {
            onCombo?(); return
        }
        if code == Int64(kVK_Escape) { onEscape?(); return }
        if holdDownAt != nil {
            // fn + another key is a shortcut (fn+arrow, fn+F1…), not dictation
            holdDownAt = nil
            onEscape?()
            return
        }
        onOtherKey?()
    }
}
