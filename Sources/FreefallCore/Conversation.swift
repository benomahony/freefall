import Foundation

/// Exact assistant content is retained so Splash can reuse the generated prefix.
public struct InferenceResult: Sendable, Equatable {
    public let action: Action
    public let content: String
    public init(action: Action, content: String) { self.action = action; self.content = content }
}

public struct Exchange: Sendable, Equatable {
    public let instruction: String
    public let jpeg: Data
    public let result: InferenceResult
    public let outcome: String
    public init(instruction: String, jpeg: Data, result: InferenceResult, outcome: String) {
        self.instruction = instruction; self.jpeg = jpeg; self.result = result; self.outcome = outcome
    }
}

/// Bounded in-memory history. Never persist frames or transcripts.
public struct Conversation: Sendable {
    public private(set) var exchanges: [Exchange] = []
    public let capacity: Int
    public let byteLimit: Int
    public init(capacity: Int = 8, byteLimit: Int = 16 * 1024 * 1024) {
        precondition(capacity > 0 && byteLimit > 0)
        self.capacity = capacity; self.byteLimit = byteLimit
    }
    public mutating func append(_ exchange: Exchange) {
        exchanges.append(exchange)
        while exchanges.count > capacity || exchanges.reduce(0, { $0 + $1.jpeg.count }) > byteLimit {
            exchanges.removeFirst()
        }
        assert(exchanges.count <= capacity)
        assert(exchanges.reduce(0, { $0 + $1.jpeg.count }) <= byteLimit)
    }
    public mutating func clear() { exchanges.removeAll(keepingCapacity: false) }
}
