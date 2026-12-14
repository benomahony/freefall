import Foundation

public enum ActionKind: String, Codable, Sendable, CaseIterable {
    case reply, point, circle, rectangle, note, clear, click, type, scroll, key, done
}

public struct Action: Codable, Sendable, Equatable {
    public let kind: ActionKind
    public let x: Int
    public let y: Int
    public let text: String
    public let amount: Int

    public init(kind: ActionKind, x: Int = 0, y: Int = 0, text: String = "", amount: Int = 0) {
        self.kind = kind; self.x = x; self.y = y; self.text = text; self.amount = amount
    }

    public var mutatesDesktop: Bool { [.click, .type, .scroll, .key].contains(kind) }
    public var hasTarget: Bool { [.point, .circle, .rectangle, .note, .click, .scroll].contains(kind) }
    public var valid: Bool {
        guard (0...1000).contains(x), (0...1000).contains(y), text.utf16.count <= 2000,
              (-12...12).contains(amount) else { return false }
        if kind == .key { return NavigationKey(rawValue: text) != nil }
        if kind == .type || kind == .reply || kind == .note { return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if kind == .scroll { return amount != 0 }
        return true
    }
}

public enum FreefallError: Error, LocalizedError, Equatable {
    case invalidAction, incompleteResponse, invalidResponse, badStatus(Int), noFrame, staleFrame, permission, changedApp, changedScreen, stepLimit
    public var errorDescription: String? {
        switch self {
        case .invalidAction: "Invalid model action"
        case .incompleteResponse: "Model output was incomplete"
        case .invalidResponse: "Unexpected Splash response"
        case .badStatus(let code): "Splash returned HTTP \(code)"
        case .noFrame: "No screen frame yet. Enable screen recording and retry."
        case .staleFrame: "Screen frame expired. Retry the request."
        case .permission: "Required macOS permission is missing"
        case .changedApp: "Frontmost app changed. Retry the request."
        case .changedScreen: "Screen changed. Retry the request."
        case .stepLimit: "Step limit reached. Submit a new instruction to continue."
        }
    }
}

public struct NormalizedPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public init(action: Action, width: Double, height: Double) throws {
        guard action.valid, action.hasTarget, width.isFinite, height.isFinite, width > 0, height > 0 else { throw FreefallError.invalidAction }
        x = Double(action.x) / 1000 * max(0, width - 1)
        y = Double(action.y) / 1000 * max(0, height - 1)
        assert(x >= 0 && x < width); assert(y >= 0 && y < height)
    }
}

public struct SessionGate: Sendable {
    public private(set) var generation: UInt64 = 0
    public private(set) var steps = 0
    public let limit: Int
    public init(limit: Int = 12) { precondition(limit > 0); self.limit = limit }
    public mutating func reset() -> UInt64 { generation &+= 1; steps = 0; return generation }
    public func accepts(_ token: UInt64) -> Bool { token == generation }
    public mutating func takeStep(_ token: UInt64) throws {
        guard accepts(token) else { throw CancellationError() }
        guard steps < limit else { throw FreefallError.stepLimit }
        steps += 1
        assert(steps > 0); assert(steps <= limit)
    }
}
