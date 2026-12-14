import Foundation

/// A newer partial transcript always invalidates older speculative work.
public struct VoiceRevision: Sendable {
    public private(set) var text = ""
    public private(set) var revision: UInt64 = 0
    public init() {}
    @discardableResult public mutating func update(_ transcript: String) -> Bool {
        let normalized = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized != text else { return false }
        text = normalized
        revision &+= 1
        assert(text == normalized)
        return true
    }
    public mutating func reset() { text = ""; revision &+= 1 }
    public func accepts(_ token: UInt64) -> Bool { token == revision && !text.isEmpty }
}
