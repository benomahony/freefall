import Foundation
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
