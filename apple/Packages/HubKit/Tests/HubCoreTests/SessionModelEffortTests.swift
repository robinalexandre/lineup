import Foundation
import Testing

@testable import HubCore

@Suite("Session model, effort and context")
struct SessionModelEffortTests {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try HubJSON.decode(type, from: Data(json.utf8))
    }

    private func object<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try HubJSON.encoder().encode(value)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test("an agent reports efforts and compact, an older one reports neither")
    func agents() throws {
        let agent = try decode(
            MachineAgent.self,
            #"{"id":"claude","models":["opus","sonnet"],"efforts":["low","high"],"supports":{"compact":true}}"#)
        #expect(agent.models == ["opus", "sonnet"])
        #expect(agent.efforts == ["low", "high"])
        #expect(agent.supports.compact)

        let old = try decode(MachineAgent.self, #"{"id":"codex","models":["gpt"],"supports":{"prompts":true}}"#)
        #expect(old.efforts.isEmpty)
        #expect(!old.supports.compact)

        let odd = try decode(MachineAgent.self, #"{"id":"claude","efforts":"high","supports":{"compact":"yes"}}"#)
        #expect(odd.efforts.isEmpty)
        #expect(!odd.supports.compact)
    }

    @Test("a command carries the model and effort it ran with")
    func command() throws {
        let command = try decode(RemoteCommand.self, #"{"id":"c1","model":"opus","effort":"high"}"#)
        #expect(command.model == "opus")
        #expect(command.effort == "high")
        let old = try decode(RemoteCommand.self, #"{"id":"c1"}"#)
        #expect(old.model == nil && old.effort == nil)
        let bad = try decode(RemoteCommand.self, #"{"id":"c1","model":4,"effort":{}}"#)
        #expect(bad.model == nil && bad.effort == nil)
    }

    @Test("usage reads the context fill and never fails on it")
    func context() throws {
        let usage = try decode(SessionUsage.self, #"{"input_tokens":5,"context":{"tokens":160000,"window":200000}}"#)
        #expect(usage.context == ContextFill(tokens: 160_000, window: 200_000))
        #expect(usage.context?.percent == 80)
        #expect(usage.context?.isWarning == true)
        #expect(ContextFill(tokens: 100_000, window: 1_000_000).isWarning == false)

        let old = try decode(SessionUsage.self, #"{"input_tokens":5}"#)
        #expect(old.context == nil)
        let bad = try decode(SessionUsage.self, #"{"input_tokens":5,"context":{"tokens":3,"window":0}}"#)
        #expect(bad.context == nil)
        #expect(bad.inputTokens == 5)
        let wrong = try decode(SessionUsage.self, #"{"input_tokens":5,"context":"full"}"#)
        #expect(wrong.context == nil)
    }

    @Test("a send leaves model and effort out unless they changed")
    func sendUnchanged() throws {
        let body = try object(RemoteSend(sessionID: "s", text: "hi"))
        #expect(body["model"] == nil)
        #expect(body["effort"] == nil)
    }

    @Test("a send with the default pick says null, a named pick says its name")
    func sendChanged() throws {
        let message = RemoteSend(
            sessionID: "s", text: "hi", model: RemoteChoice(picked: nil, changed: true),
            effort: RemoteChoice(picked: "high", changed: true))
        let body = try object(message)
        #expect(body["model"] is NSNull)
        #expect(body["effort"] as? String == "high")
        #expect(body.keys.contains("model"))
    }

    @Test("a queued send keeps its picks through the outbox")
    func sendRoundTrip() throws {
        let message = RemoteSend(sessionID: "s", text: "hi", model: .standard, effort: .value("low"))
        let again = try HubJSON.decode(RemoteSend.self, from: try HubJSON.encoder().encode(message))
        #expect(again == message)
        let plain = RemoteSend(sessionID: "s", text: "hi")
        #expect(try HubJSON.decode(RemoteSend.self, from: try HubJSON.encoder().encode(plain)) == plain)
    }

    @Test("a start sends model and effort only when picked")
    func start() throws {
        let none = try object(RemoteStart(machine: "m", text: "go"))
        #expect(none["model"] == nil && none["effort"] == nil)
        let blank = try object(RemoteStart(machine: "m", text: "go", model: "", effort: ""))
        #expect(blank["model"] == nil && blank["effort"] == nil)
        let picked = try object(RemoteStart(machine: "m", text: "go", model: "opus", effort: "high"))
        #expect(picked["model"] as? String == "opus")
        #expect(picked["effort"] as? String == "high")
    }
}
