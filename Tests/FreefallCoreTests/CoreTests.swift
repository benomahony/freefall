import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import FreefallCore

@Test func actionBounds() {
    #expect(Action(kind: .click, x: 1000, y: 0).valid)
    #expect(!Action(kind: .click, x: 1001).valid)
    #expect(!Action(kind: .scroll, amount: 0).valid)
    #expect(!Action(kind: .type).valid)
    #expect(!Action(kind: .type, text: String(repeating: "a", count: 2001)).valid)
    #expect(Action(kind: .click).mutatesDesktop)
    #expect(!Action(kind: .circle).mutatesDesktop)
}
@Test func coordinates() throws {
    let p = try NormalizedPoint(action: Action(kind: .click, x: 1000, y: 1000), width: 1440, height: 900)
    #expect(p.x == 1439); #expect(p.y == 899)
    #expect(throws: FreefallError.invalidAction) { try NormalizedPoint(action: Action(kind: .click), width: 0, height: 1) }
}
@Test func cancellationAndLimit() throws {
    var gate = SessionGate(limit: 1)
    let old = gate.reset()
    try gate.takeStep(old)
    #expect(throws: FreefallError.stepLimit) { try gate.takeStep(old) }
    let current = gate.reset()
    #expect(!gate.accepts(old)); #expect(gate.accepts(current))
    #expect(throws: CancellationError.self) { try gate.takeStep(old) }
}
func envelope(_ content: String, reason: String = "stop") throws -> Data {
    try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content], "finish_reason": reason]]])
}
@Test func responseContract() throws {
    let encoded = String(decoding: try JSONEncoder().encode(Action(kind: .point, x: 400, y: 200, text: "Settings")), as: UTF8.self)
    #expect(try Splash.decode(envelope(encoded)).kind == .point)
    #expect(throws: FreefallError.incompleteResponse) { try Splash.decode(envelope(encoded, reason: "length")) }
    #expect(throws: FreefallError.invalidAction) { try Splash.decode(envelope("{\"kind\":\"click\",\"x\":1001,\"y\":0,\"text\":\"\",\"amount\":0}")) }
    #expect(throws: FreefallError.invalidAction) { try Splash.decode(envelope("{\"kind\":\"click\",\"x\":0,\"y\":0,\"text\":\"\",\"amount\":0,\"extra\":1}")) }
}
@Test func requestContract() throws {
    let request = try Splash().request(Turn(instruction: "point to settings", jpeg: Data([1, 2, 3])))
    #expect(request.url?.absoluteString == "http://127.0.0.1:8000/v1/chat/completions")
    let body = try #require(request.httpBody)
    let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(json["model"] as? String == Splash.defaultModel)
    #expect(json["reasoning_effort"] as? String == "none")
    #expect(json["stream"] as? Bool == false)
    #expect(String(decoding: try #require(request.httpBody), as: UTF8.self).contains("AQID"))
}

@Test func exactPrefixAndBoundedHistory() throws {
    let raw = "{\"kind\":\"point\",\"x\":400,\"y\":200,\"text\":\"Settings\",\"amount\":0}"
    let result = try Splash.decodeResult(envelope(raw))
    let exchange = Exchange(instruction: "show settings", jpeg: Data([1, 2, 3]), result: result, outcome: "Guidance displayed.")
    var conversation = Conversation(capacity: 2, byteLimit: 6)
    conversation.append(exchange)
    let first = try Splash().request(Turn(instruction: exchange.instruction, jpeg: exchange.jpeg))
    let second = try Splash().request(Turn(instruction: "click it", jpeg: Data([4, 5, 6]), exchanges: conversation.exchanges))
    func messages(_ request: URLRequest) throws -> [[String: Any]] {
        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        return try #require(json["messages"] as? [[String: Any]])
    }
    let before = try messages(first)
    let after = try messages(second)
    #expect(after.count == 4)
    #expect(NSDictionary(dictionary: after[0]) == NSDictionary(dictionary: before[0]))
    #expect(NSDictionary(dictionary: after[1]) == NSDictionary(dictionary: before[1]))
    #expect(after[2]["content"] as? String == raw)
    conversation.append(exchange); conversation.append(exchange)
    #expect(conversation.exchanges.count == 2)
    conversation.clear()
    #expect(conversation.exchanges.isEmpty)
}

@Test func navigationAndCursorPacing() throws {
    #expect(Action(kind: .key, text: "tab").valid)
    #expect(Action(kind: .key, text: "tab").mutatesDesktop)
    #expect(!Action(kind: .key, text: "command-q").valid)
    #expect(!Action(kind: .note).valid)
    #expect(Action(kind: .rectangle, x: 50, y: 60).hasTarget)
    #expect(!Action(kind: .clear).mutatesDesktop)
    let start = CursorPath.Point(x: 10, y: 20)
    let end = CursorPath.Point(x: 100, y: 200)
    for speed in ActionSpeed.allCases {
        let path = try CursorPath(from: start, to: end, steps: speed.cursorSteps)
        #expect(path.points.count == speed.cursorSteps)
        #expect(path.points.last == end)
        #expect(path.points.allSatisfy { (10...100).contains($0.x) && (20...200).contains($0.y) })
    }
    #expect(ActionSpeed.deliberate.cursorSteps > ActionSpeed.balanced.cursorSteps)
    #expect(ActionSpeed.fast.cursorDelay == .zero)
    #expect(throws: FreefallError.invalidAction) { try CursorPath(from: start, to: end, steps: 0) }
}

@Test func revisedSpeechInvalidatesSpeculation() {
    var voice = VoiceRevision()
    let first = voice.update(" open settings ")
    #expect(first)
    let old = voice.revision
    #expect(voice.accepts(old))
    let unchanged = voice.update("open settings")
    #expect(!unchanged)
    #expect(voice.accepts(old))
    let revised = voice.update("open settings, actually open Notes")
    #expect(revised)
    #expect(!voice.accepts(old))
    let current = voice.revision
    #expect(voice.accepts(current))
    voice.reset()
    #expect(!voice.accepts(current))
    #expect(voice.text.isEmpty)
}
