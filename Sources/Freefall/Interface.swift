#if os(macOS)
import AppKit
import SwiftUI
import ApplicationServices
import FreefallCore

@MainActor final class Controller: ObservableObject {
    @Published var draft = ""
    @Published var status = "Ready"
    @Published var reply = ""
    @Published var listening = false
    @Published var running = false
    @Published var pending: Action?
    @Published var latency: Int?
    @Published var speed = ActionSpeed(rawValue: UserDefaults.standard.string(forKey: "actionSpeed") ?? "") ?? .balanced {
        didSet { UserDefaults.standard.set(speed.rawValue, forKey: "actionSpeed") }
    }
    @Published var palette = OverlayPalette(rawValue: UserDefaults.standard.string(forKey: "palette") ?? "") ?? .blue {
        didSet { UserDefaults.standard.set(palette.rawValue, forKey: "palette") }
    }
    @Published var shortcut = OpeningShortcut(rawValue: UserDefaults.standard.string(forKey: "shortcut") ?? "") ?? .controlSpace {
        didSet { UserDefaults.standard.set(shortcut.rawValue, forKey: "shortcut") }
    }
    @Published var customInstructions = UserDefaults.standard.string(forKey: "customInstructions") ?? "" {
        didSet { UserDefaults.standard.set(customInstructions, forKey: "customInstructions") }
    }
    private(set) var executing = false
    let capture = Capture()
    private let speech = LocalSpeech()
    private let inference: any Inference = Splash()
    private var gate = SessionGate()
    private var task: Task<Void, Never>?
    private var voiceTask: Task<Void, Never>?
    private var voiceDebounce: Task<Void, Never>?
    private var voiceRevision = VoiceRevision()
    private var previewText: String?
    private var previewExchange: Exchange?
    private var instruction = ""
    private var conversation = Conversation()
    private var proposedResult: InferenceResult?
    private var proposedFrame: Frame?
    private var proposedPID: pid_t?
    private var overlay: NSWindow?

    func toggleVoice() {
        if listening {
            if previewText != nil { invalidateWork() }
            endVoice(); status = "Ready"; return
        }
        stop()
        listening = true; draft = ""; status = "Listening"
        voiceTask = Task {
            do { try await speech.start(onText: { [weak self] text, final in self?.receiveSpeech(text, final: final) }, onError: { [weak self] error in
                self?.stop(); self?.status = error
            }) } catch is CancellationError {} catch { stop(); status = error.localizedDescription }
        }
    }
    private func receiveSpeech(_ text: String, final: Bool) {
        guard listening else { return }
        if voiceRevision.update(text) {
            draft = voiceRevision.text
            voiceDebounce?.cancel()
            invalidateWork()
            status = "Listening"
            let token = voiceRevision.revision
            let instruction = voiceRevision.text
            voiceDebounce = Task {
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                guard listening, voiceRevision.accepts(token), draft.trimmingCharacters(in: .whitespacesAndNewlines) == instruction else { return }
                previewText = instruction
                self.instruction = instruction
                reply = ""; latency = nil
                advance(gate.generation)
            }
        }
        if final {
            if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { stop() }
            else { submit() }
        }
    }
    private func endVoice() {
        voiceDebounce?.cancel(); voiceDebounce = nil; voiceRevision.reset()
        voiceTask?.cancel(); voiceTask = nil; speech.stop(); listening = false
        if status == "Listening" { status = "Ready" }
    }
    private func invalidateWork() {
        task?.cancel(); task = nil; _ = gate.reset()
        pending = nil; proposedFrame = nil; proposedPID = nil; proposedResult = nil
        previewText = nil; previewExchange = nil
        running = false; executing = false; clearOverlay()
    }
    func stop() {
        invalidateWork(); endVoice(); status = "Ready"
    }
    func hide() { stop(); reply = ""; conversation.clear(); Task { await capture.stop() } }
    func newConversation() { stop(); conversation.clear(); reply = ""; draft = "" }
    func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if previewText == text {
            // Promote an exact speculative result, or allow its in-flight request to finish.
            // Newer speech has already invalidated the previous generation.
            previewText = nil
            if let exchange = previewExchange { conversation.append(exchange) }
            previewExchange = nil
            endVoice(); draft = ""
            return
        }
        stop(); draft = ""; reply = ""; latency = nil; instruction = text
        advance(gate.generation)
    }
    private func advance(_ token: UInt64) {
        running = true; status = "Looking at your screen…"
        task = Task {
            do {
                try gate.takeStep(token)
                try await capture.start()
                var latest: Frame?
                for _ in 0..<30 {
                    try Task.checkCancellation()
                    if let frame = capture.latest(), ProcessInfo.processInfo.systemUptime - frame.time < 5 { latest = frame; break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard let frame = latest else { throw FreefallError.noFrame }
                let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
                let start = ProcessInfo.processInfo.systemUptime
                status = "Thinking…"
                let result = try await inference.next(Turn(instruction: instruction, jpeg: frame.jpeg, exchanges: conversation.exchanges, customInstructions: String(customInstructions.prefix(2000))))
                let action = result.action
                try Task.checkCancellation()
                guard gate.accepts(token) else { return }
                latency = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
                running = false
                guard action.valid else { throw FreefallError.invalidAction }
                if action.mutatesDesktop {
                    guard let pid, pid != ProcessInfo.processInfo.processIdentifier else { throw FreefallError.changedApp }
                    guard pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else { throw FreefallError.changedApp }
                    proposedFrame = frame; proposedPID = pid; proposedResult = result; pending = action
                    if action.hasTarget { try showOverlay(action, frame: frame) }
                    status = "Review action"
                } else {
                    if action.kind == .clear { clearOverlay() }
                    if action.hasTarget { try showOverlay(action, frame: frame) }
                    reply = action.text.isEmpty ? (action.kind == .done ? "Done" : "") : action.text
                    let exchange = Exchange(instruction: instruction, jpeg: frame.jpeg, result: result, outcome: "Guidance or reply displayed.")
                    if previewText != nil { previewExchange = exchange }
                    else { conversation.append(exchange) }
                    status = listening ? "Listening · Preview" : (action.kind == .done ? "Finished" : "Ready")
                }
            } catch is CancellationError { } catch {
                guard gate.accepts(token) else { return }
                running = false; pending = nil; previewText = nil; previewExchange = nil; clearOverlay(); status = error.localizedDescription
            }
        }
    }
    func approve() {
        // Approval also commits the spoken instruction. A changed draft must be inferred anew.
        if previewText != nil {
            submit()
        }
        guard let action = pending, let frame = proposedFrame, let pid = proposedPID, let result = proposedResult else { return }
        pending = nil; proposedFrame = nil; proposedPID = nil; proposedResult = nil; clearOverlay()
        do {
            guard ProcessInfo.processInfo.systemUptime - frame.time < 30 else { throw FreefallError.staleFrame }
            guard pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else { throw FreefallError.changedApp }
            // Exact frame comparison is conservative: even benign changes require a retry.
            guard let current = capture.latest(), ProcessInfo.processInfo.systemUptime - current.time < 5, current.jpeg == frame.jpeg else { throw FreefallError.changedScreen }
            if action.hasTarget, let panel = NSApp.windows.first(where: { $0.identifier?.rawValue == "freefall.control" }) {
                let p = try Desktop.point(action, in: frame)
                let appKitPoint = CGPoint(x: p.x, y: frame.bounds.height - p.y)
                guard !panel.frame.contains(appKitPoint) else { throw FreefallError.invalidAction }
            }
            let token = gate.generation
            let selectedSpeed = speed
            running = true; executing = true; status = "Executing…"
            task = Task {
                do {
                    try await Desktop.perform(action, in: frame, speed: selectedSpeed) {
                        guard self.gate.accepts(token), self.executing else { throw CancellationError() }
                        guard pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else { throw FreefallError.changedApp }
                        guard frame.display == CGMainDisplayID(), frame.bounds == CGDisplayBounds(frame.display) else { throw FreefallError.changedScreen }
                    }
                    guard gate.accepts(token) else { return }
                    executing = false
                    conversation.append(Exchange(instruction: instruction, jpeg: frame.jpeg, result: result, outcome: "User approved and OS events dispatched; verify the visible result."))
                    status = "Checking result…"
                    try await Task.sleep(for: .milliseconds(500))
                    guard gate.accepts(token) else { return }
                    advance(token)
                } catch {
                    guard gate.accepts(token) else { return }
                    executing = false; running = false
                    status = error.localizedDescription
                }
            }
        } catch { status = error.localizedDescription; running = false }
    }
    func humanInput(_ event: NSEvent) {
        if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == Desktop.syntheticMarker { return }
        let movement = event.type == .mouseMoved || event.type == .leftMouseDragged || event.type == .rightMouseDragged || event.type == .otherMouseDragged
        guard executing || (!movement && (running || pending != nil)) else { return }
        stop()
        status = "User took control. Review the desktop before continuing."
    }
    func clearOverlay() { overlay?.orderOut(nil); overlay = nil }
    private func showOverlay(_ action: Action, frame: Frame) throws {
        clearOverlay()
        guard frame.display == CGMainDisplayID(), frame.bounds == CGDisplayBounds(frame.display),
              let screen = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == frame.display }) else { throw FreefallError.changedScreen }
        let p = try NormalizedPoint(action: action, width: frame.bounds.width, height: frame.bounds.height)
        let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false
        window.level = .floating; window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.contentView = NSHostingView(rootView: Marker(action: action, target: CGPoint(x: p.x, y: p.y), palette: palette))
        window.orderFrontRegardless(); overlay = window
    }
}

struct Marker: View {
    let action: Action
    let target: CGPoint
    @State private var pulse = false
    let palette: OverlayPalette
    private var accent: Color {
        switch palette {
        case .blue: Color(red: 0.40, green: 0.73, blue: 1)
        case .green: .mint
        case .amber: .orange
        case .purple: .purple
        }
    }
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Circle().stroke(accent.opacity(0.35), lineWidth: 2).frame(width: 64, height: 64)
                    .scaleEffect(pulse ? 1.2 : 0.85).opacity(pulse ? 0.2 : 0.9).position(target)
                if action.kind == .rectangle {
                    RoundedRectangle(cornerRadius: 5).stroke(accent, lineWidth: 2.5).frame(width: 120, height: 64).position(target)
                } else if action.kind != .note {
                    Circle().stroke(accent, lineWidth: 2.5).frame(width: action.kind == .circle ? 54 : 30, height: action.kind == .circle ? 54 : 30).position(target)
                }
                if action.kind == .point || action.kind == .click {
                    Image(systemName: "cursorarrow.rays").font(.system(size: 20, weight: .semibold)).foregroundStyle(accent)
                        .shadow(color: .black.opacity(0.65), radius: 2).position(x: target.x + 17, y: target.y + 19)
                }
                if !action.text.isEmpty {
                    Text(action.text).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                        .lineLimit(2).padding(.horizontal, 12).padding(.vertical, 8)
                        .background(.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 10))
                        .frame(maxWidth: 240).position(x: min(max(target.x, 125), max(125, geo.size.width - 125)), y: target.y < 85 ? target.y + 55 : target.y - 48)
                }
            }.onAppear { withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { pulse = true } }
        }.allowsHitTesting(false)
    }
}

struct ControlView: View {
    @ObservedObject var model: Controller
    let close: () -> Void
    @FocusState private var focused: Bool
    @State private var showingSettings = false
    private let ink = Color.white.opacity(0.94)
    private let accent = Color(red: 0.48, green: 0.75, blue: 1)
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill(accent.opacity(0.14)).frame(width: 30, height: 30)
                    if model.running { ProgressView().controlSize(.small).tint(accent) }
                    else { Image(systemName: model.listening ? "waveform" : "sparkle").font(.system(size: 15, weight: .medium)).foregroundStyle(accent) }
                }
                Text("Freefall").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                Circle().fill(.green).frame(width: 5, height: 5)
                Text("LOCAL").font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.48))
                Spacer()
                if let latency = model.latency { Text("\(latency) ms").font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.45)) }
                Button { showingSettings.toggle() } label: { Image(systemName: "gearshape").font(.system(size: 13)) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.55)).help("Settings")
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.55)).help("Hide Freefall")
            }
            HStack(spacing: 8) {
                TextField(model.listening ? "Listening…" : "What would you like to do?", text: $model.draft)
                    .textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(ink).focused($focused).onSubmit { model.submit() }
                Button { model.toggleVoice() } label: { Image(systemName: model.listening ? "mic.fill" : "mic").foregroundStyle(model.listening ? accent : ink).frame(width: 26, height: 26) }
                    .buttonStyle(.plain).keyboardShortcut("d", modifiers: .command).help("Toggle microphone")
                Button { model.submit(); focused = false } label: {
                    Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.black).frame(width: 28, height: 28).background(accent, in: Circle())
                }.buttonStyle(.plain).disabled(model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding(8).background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 15))
            if showingSettings {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Action speed", selection: $model.speed) {
                        ForEach(ActionSpeed.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }.pickerStyle(.segmented)
                    Picker("Annotation color", selection: $model.palette) {
                        ForEach(OverlayPalette.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    Picker("Open Freefall", selection: $model.shortcut) {
                        ForEach(OpeningShortcut.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    TextField("Custom instructions (e.g. prefer Apple Mail)", text: $model.customInstructions, axis: .vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(2...4)
                    Button("New conversation") { model.newConversation() }
                }.font(.system(size: 12)).foregroundStyle(ink)
            }
            if let action = model.pending {
                VStack(alignment: .leading, spacing: 8) {
                    Text(action.kind == .type ? "Type: \(action.text)" : "\(action.kind.rawValue.capitalized) · \(action.text) [\(action.x), \(action.y)]" + (action.kind == .scroll ? " · \(action.amount) lines" : ""))
                        .font(.system(size: 12)).foregroundStyle(ink).lineLimit(4)
                    HStack {
                        Button("Cancel") { model.stop() }.buttonStyle(.bordered)
                        Spacer()
                        Button("Approve action") { focused = false; model.approve() }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
                    }
                }
            } else if !model.reply.isEmpty {
                Text(model.reply).font(.system(size: 13)).foregroundStyle(ink).lineLimit(5)
            }
            HStack {
                Text(model.status).font(.system(size: 11)).foregroundStyle(.white.opacity(0.64)).lineLimit(2)
                Spacer()
                if model.running || model.pending != nil || model.listening {
                    Button { model.stop() } label: { Label("Stop", systemImage: "stop.fill").font(.system(size: 11, weight: .medium)) }.buttonStyle(.plain).foregroundStyle(.white)
                } else { Button("Clear") { model.clearOverlay(); model.reply = "" }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)) }
            }
        }.padding(13).frame(width: 400).background {
            RoundedRectangle(cornerRadius: 23).fill(.black.opacity(0.89))
                .overlay { RoundedRectangle(cornerRadius: 23).strokeBorder(.white.opacity(0.14), lineWidth: 1) }
        }.environment(\.colorScheme, .dark)
    }
}

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor final class FreefallDelegate: NSObject, NSApplicationDelegate {
    private let model = Controller()
    private var panel: FloatingPanel?
    private var statusItem: NSStatusItem?
    private var local: Any?
    private var global: Any?
    private var lastEscape: TimeInterval = -10
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "sparkle", accessibilityDescription: "Freefall")
        let menu = NSMenu()
        menu.addItem(withTitle: "Show / Hide Freefall", action: #selector(toggle), keyEquivalent: "")
        menu.addItem(withTitle: "New conversation", action: #selector(newConversation), keyEquivalent: "")
        menu.addItem(withTitle: "Enable computer control", action: #selector(accessibility), keyEquivalent: "")
        menu.addItem(withTitle: "Quit Freefall", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }; item.menu = menu; statusItem = item
        local = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in self?.handle(event) == true ? nil : event }
        global = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]) { [weak self] event in
            DispatchQueue.main.async {
                guard let self else { return }
                if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == Desktop.syntheticMarker { return }
                if event.type == .keyDown && self.handle(event) { return }
                self.model.humanInput(event)
            }
        }
        show()
    }
    private func handle(_ event: NSEvent) -> Bool {
        guard !event.isARepeat else { return false }
        let modifiers: NSEvent.ModifierFlags
        switch model.shortcut {
        case .controlSpace: modifiers = .control
        case .controlShiftSpace: modifiers = [.control, .shift]
        case .controlOptionSpace: modifiers = [.control, .option]
        }
        if event.keyCode == 49 && event.modifierFlags.intersection([.control, .option, .command, .shift]) == modifiers { toggle(); return true }
        if event.keyCode == 53 {
            if event.timestamp - lastEscape < 1 { model.stop(); lastEscape = -10; return true }
            lastEscape = event.timestamp
        }
        return false
    }
    @objc private func newConversation() { model.newConversation() }
    @objc private func accessibility() { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
    @objc private func quit() { model.hide(); NSApp.terminate(nil) }
    @objc private func toggle() { if panel?.isVisible == true { hide() } else { show() } }
    private func hide() { model.hide(); panel?.orderOut(nil) }
    private func show() {
        if let panel { panel.orderFrontRegardless(); return }
        let view = ControlView(model: model, close: { [weak self] in self?.hide() })
        let host = NSHostingController(rootView: view)
        let window = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 140), styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        window.identifier = NSUserInterfaceItemIdentifier("freefall.control")
        window.contentViewController = host
        window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = true
        window.level = .statusBar; window.isFloatingPanel = true; window.hidesOnDeactivate = false
        window.isMovableByWindowBackground = true; window.becomesKeyOnlyIfNeeded = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        if let screen = NSScreen.screens.first { window.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.midX - 200, y: screen.visibleFrame.maxY - 12)) }
        window.orderFrontRegardless(); panel = window
    }
    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
        if let local { NSEvent.removeMonitor(local) }; if let global { NSEvent.removeMonitor(global) }
    }
}
#endif
