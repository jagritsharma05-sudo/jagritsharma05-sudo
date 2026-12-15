import AppKit
import SwiftUI

enum PillState: Equatable { case idle, listening(handsFree: Bool), thinking }

final class PillModel: ObservableObject {
    @Published var state: PillState = .idle
    @Published var levels: [CGFloat] = Array(repeating: 0.08, count: 11)
    @Published var hovering = false
    @Published var toast: String?
    @Published var hotkeyLabel = "fn"
    private var toastWork: DispatchWorkItem?

    func push(level: Float) {
        var l = levels
        l.removeFirst()
        l.append(max(0.08, CGFloat(level)))
        levels = l
    }

    func show(_ text: String, seconds: Double = 2.2) {
        toastWork?.cancel()
        toast = text
        let w = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }
}

/// Brand colours (same as the app icon).
enum Brand {
    static let green = Color(red: 0.09, green: 0.78, blue: 0.50)     // #18C77F
    static let teal = Color(red: 0.06, green: 0.60, blue: 0.45)      // #0F9A74
    static let purple = Color(red: 0.49, green: 0.30, blue: 0.94)    // #7C4DF0
    static let gradient = LinearGradient(colors: [green, teal, purple], startPoint: .leading, endPoint: .trailing)
}

struct PillView: View {
    @ObservedObject var model: PillModel
    var onClick: () -> Void

    private var size: CGSize {
        if model.toast != nil && model.state == .idle { return CGSize(width: 250, height: 34) }
        switch model.state {
        case .idle: return model.hovering ? CGSize(width: 214, height: 34) : CGSize(width: 46, height: 10)
        case .listening: return CGSize(width: 132, height: 36)
        case .thinking: return CGSize(width: 76, height: 36)
        }
    }

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            ZStack {
                Capsule()
                    .fill(Color.black.opacity(model.state == .idle && !model.hovering && model.toast == nil ? 0.78 : 0.94))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                content
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Capsule())
            .onHover { h in withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { model.hovering = h } }
            .onTapGesture { onClick() }
            .help("Bolo · click to dictate · right-click for menu")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 6)
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: model.state)
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: model.toast)
    }

    @ViewBuilder private var content: some View {
        if let toast = model.toast, model.state == .idle {
            Text(toast)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white.opacity(0.85))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .transition(.opacity)
        } else {
            switch model.state {
            case .idle:
                if model.hovering {
                    HStack(spacing: 7) {
                        Circle().fill(Brand.gradient).frame(width: 7, height: 7)
                        Text("Click or hold \(model.hotkeyLabel) to dictate")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.9))
                    }
                    .transition(.opacity)
                }
            case .listening(let handsFree):
                HStack(spacing: 10) {
                    Waveform(levels: model.levels)
                        .frame(width: 70, height: 20)
                    if handsFree {
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(Color.white.opacity(0.9))
                            .frame(width: 9, height: 9)
                            .help("Click to stop")
                    } else {
                        Circle().fill(Brand.green).frame(width: 7, height: 7)
                    }
                }
                .transition(.opacity)
            case .thinking:
                ThinkingDots().transition(.opacity)
            }
        }
    }
}

struct Waveform: View {
    var levels: [CGFloat]
    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(levels.indices, id: \.self) { i in
                Capsule()
                    .fill(Brand.gradient)
                    .frame(width: 3.2, height: max(3, levels[i] * 20))
                    .animation(.easeOut(duration: 0.12), value: levels[i])
            }
        }
    }
}

struct ThinkingDots: View {
    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3) { i in
                    let p = (sin(t * 2 * .pi - Double(i) * 0.9) + 1) / 2
                    Circle()
                        .fill(Brand.gradient)
                        .frame(width: 6, height: 6)
                        .scaleEffect(0.45 + 0.55 * p)
                        .opacity(0.4 + 0.6 * p)
                }
            }
        }
    }
}

/// Borderless, see-through, always-on-top panel that never takes focus away from the app you're typing in.
final class PillPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class PillHostingView<V: View>: NSHostingView<V> {
    var menuProvider: (() -> NSMenu)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) {
        if let menu = menuProvider?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
}

final class PillController {
    let model = PillModel()
    let panel: PillPanel
    private let host: PillHostingView<PillView>
    static let size = NSSize(width: 280, height: 56)

    init(onClick: @escaping () -> Void, menu: @escaping () -> NSMenu) {
        panel = PillPanel(contentRect: NSRect(origin: .zero, size: PillController.size),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        host = PillHostingView(rootView: PillView(model: model, onClick: onClick))
        host.menuProvider = menu
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = true
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.place() }
        place()
    }

    /// Bottom centre of the screen, just above the Dock.
    func place() {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let vf = screen?.visibleFrame else { return }
        let s = PillController.size
        panel.setFrame(NSRect(x: vf.midX - s.width / 2, y: vf.minY + 4, width: s.width, height: s.height), display: true)
    }

    func show() { place(); panel.orderFrontRegardless() }
    func hide() { panel.orderOut(nil) }
}
