#if os(macOS)
import AppKit
import ScreenCaptureKit
import CoreImage
import CoreMedia
import ImageIO
import UniformTypeIdentifiers
import ApplicationServices
import FreefallCore

struct Frame {
    let jpeg: Data
    let time: TimeInterval
    let display: CGDirectDisplayID
    let bounds: CGRect
}

final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "freefall.capture")
    private let context = CIContext()
    private var frame: Frame?
    private var stream: SCStream?
    private var display = CGMainDisplayID()
    private var bounds = CGRect.zero
    private var lastEncoding: TimeInterval = 0

    @MainActor func start() async throws {
        if stream != nil { return }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else { throw FreefallError.permission }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let id = CGMainDisplayID()
        guard let screen = content.displays.first(where: { $0.displayID == id }) else { throw FreefallError.noFrame }
        let excluded = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: screen, excludingApplications: excluded, exceptingWindows: [])
        let config = SCStreamConfiguration()
        let width = min(1600, screen.width)
        config.width = width
        config.height = max(1, Int(Double(screen.height) * Double(width) / Double(screen.width)))
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 3
        config.showsCursor = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        lock.lock(); display = id; bounds = CGDisplayBounds(id); frame = nil; lock.unlock()
        let next = SCStream(filter: filter, configuration: config, delegate: self)
        try next.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        stream = next
        do { try await next.startCapture() } catch { stream = nil; throw error }
    }

    @MainActor func stop() async {
        guard let old = stream else { return }
        stream = nil
        try? await old.stopCapture()
        lock.lock(); frame = nil; lock.unlock()
    }

    func latest() -> Frame? { lock.lock(); defer { lock.unlock() }; return frame }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        lock.lock(); frame = nil; lock.unlock()
        DispatchQueue.main.async { [weak self] in if self?.stream === stream { self?.stream = nil } }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid, let buffer = sampleBuffer.imageBuffer else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // Encode at most 8 JPEGs/s; ScreenCaptureKit itself runs at up to 30 FPS.
        guard now - lastEncoding >= 0.125 else { return }
        lastEncoding = now
        let image = CIImage(cvPixelBuffer: buffer)
        guard let jpeg = context.jpegRepresentation(of: image, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: [:]) else { return }
        lock.lock(); frame = Frame(jpeg: jpeg, time: now, display: display, bounds: bounds); lock.unlock()
    }
}

@MainActor enum Desktop {
    static func point(_ action: Action, in frame: Frame) throws -> CGPoint {
        let p = try NormalizedPoint(action: action, width: frame.bounds.width, height: frame.bounds.height)
        return CGPoint(x: frame.bounds.minX + p.x, y: frame.bounds.minY + p.y)
    }
    static let syntheticMarker: Int64 = 0x46524545
    static func perform(_ action: Action, in frame: Frame, speed: ActionSpeed, validate: () throws -> Void) async throws {
        func check() throws {
            try Task.checkCancellation()
            try validate()
        }
        func post(_ event: CGEvent) {
            event.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
            event.post(tap: .cghidEventTap)
        }
        try check()
        guard action.valid, action.mutatesDesktop else { throw FreefallError.invalidAction }
        guard AXIsProcessTrusted() else { throw FreefallError.permission }
        guard frame.display == CGMainDisplayID(), frame.bounds == CGDisplayBounds(frame.display) else { throw FreefallError.changedScreen }
        let source = CGEventSource(stateID: .hidSystemState)
        switch action.kind {
        case .click:
            let p = try point(action, in: frame)
            guard let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left),
                  let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: p, mouseButton: .left),
                  let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left) else { throw FreefallError.permission }
            guard let start = CGEvent(source: source)?.location else { throw FreefallError.permission }
            let path = try CursorPath(from: .init(x: start.x, y: start.y), to: .init(x: p.x, y: p.y), steps: speed.cursorSteps)
            for step in path.points {
                try check()
                move.location = CGPoint(x: step.x, y: step.y)
                post(move)
                if speed.cursorDelay != .zero { try await Task.sleep(for: speed.cursorDelay) }
            }
            try check()
            // No suspension between mouse down and up.
            post(down); post(up)
        case .type:
            // Never use clipboard or shell. Reject control characters, including Return.
            guard !action.text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw FreefallError.invalidAction }
            for character in action.text {
                try check()
                let units = Array(String(character).utf16)
                guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { throw FreefallError.permission }
                units.withUnsafeBufferPointer { ptr in
                    down.keyboardSetUnicodeString(stringLength: ptr.count, unicodeString: ptr.baseAddress)
                    up.keyboardSetUnicodeString(stringLength: ptr.count, unicodeString: ptr.baseAddress)
                }
                post(down); post(up)
                if speed.characterDelay != .zero { try await Task.sleep(for: speed.characterDelay) }
            }
        case .scroll:
            let p = try point(action, in: frame)
            guard let event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1, wheel1: Int32(action.amount), wheel2: 0, wheel3: 0) else { throw FreefallError.permission }
            try check()
            event.location = p; post(event)
        case .key:
            guard let key = NavigationKey(rawValue: action.text) else { throw FreefallError.invalidAction }
            let code: CGKeyCode
            switch key {
            case .tab, .shiftTab: code = 48
            case .escape: code = 53
            case .up: code = 126
            case .down: code = 125
            case .left: code = 123
            case .right: code = 124
            case .home: code = 115
            case .end: code = 119
            case .pageUp: code = 116
            case .pageDown: code = 121
            }
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { throw FreefallError.permission }
            if key == .shiftTab { down.flags = .maskShift; up.flags = .maskShift }
            try check()
            post(down); post(up)
        default: throw FreefallError.invalidAction
        }
    }
}
#endif
