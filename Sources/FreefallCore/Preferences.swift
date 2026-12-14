import Foundation

public enum ActionSpeed: String, CaseIterable, Codable, Sendable {
    case deliberate, balanced, fast
    public var cursorSteps: Int {
        switch self { case .deliberate: 24; case .balanced: 12; case .fast: 1 }
    }
    public var cursorDelay: Duration {
        switch self { case .deliberate: .milliseconds(20); case .balanced: .milliseconds(12); case .fast: .zero }
    }
    public var characterDelay: Duration {
        switch self { case .deliberate: .milliseconds(65); case .balanced: .milliseconds(20); case .fast: .zero }
    }
}
public enum OverlayPalette: String, CaseIterable, Codable, Sendable {
    case blue, green, amber, purple
}
public enum OpeningShortcut: String, CaseIterable, Codable, Sendable {
    case controlSpace, controlShiftSpace, controlOptionSpace
    public var title: String {
        switch self {
        case .controlSpace: "⌃ Space"
        case .controlShiftSpace: "⌃ ⇧ Space"
        case .controlOptionSpace: "⌃ ⌥ Space"
        }
    }
}
public enum NavigationKey: String, CaseIterable, Codable, Sendable {
    case tab, shiftTab, escape, up, down, left, right, home, end, pageUp, pageDown
}
public struct CursorPath: Sendable {
    public let points: [Point]
    public struct Point: Sendable, Equatable {
        public let x: Double
        public let y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y }
    }
    public init(from: Point, to: Point, steps: Int) throws {
        guard [from.x, from.y, to.x, to.y].allSatisfy(\.isFinite), (1...120).contains(steps) else { throw FreefallError.invalidAction }
        points = (1...steps).map { index in
            if index == steps { return to }
            let t = Double(index) / Double(steps)
            let eased = t * t * (3 - 2 * t)
            return Point(x: from.x + (to.x - from.x) * eased, y: from.y + (to.y - from.y) * eased)
        }
        assert(points.count == steps)
        assert(points.last == to)
    }
}
