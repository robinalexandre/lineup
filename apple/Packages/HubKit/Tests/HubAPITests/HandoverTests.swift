import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Handing a session over and continuing after a reset (hub-api.md §8.16)")
struct HandoverTests {
    @Test("The routes name the session; a hand-off carries an idempotency key")
    func routes() throws {
        #expect(Routes.Sessions.handover("s 1").routeDescription == "GET /sessions/s%201/handover")
        #expect(Routes.Sessions.chooseContinuation("s1").routeDescription == "POST /sessions/s1/continuation")
        #expect(Routes.Sessions.cancelContinuation("s1").routeDescription == "DELETE /sessions/s1/continuation")
        let handOff = Routes.Sessions.handOff("s1", HandoffRequest(agent: "codex", model: "gpt-5"))
        #expect(handOff.routeDescription == "POST /sessions/s1/handoff")
        let body = try #require(handOff.body)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["agent"] as? String == "codex" && json["model"] as? String == "gpt-5")
        let setting = Routes.Sessions.setContinueAfterReset(false)
        #expect(setting.routeDescription == "PUT /sessions/handover/settings")
    }

    @Test("The answer reads, and what is missing takes its default")
    func answer() throws {
        let json = #"""
            {"continued_from": {"id": "a", "title": "Export", "agent": "claude", "kind": "handoff"},
             "continued_in": [{"id": "b", "title": null, "agent": "codex"}],
             "continuation": {"state": "queued", "origin": "setting", "window": "five_hour",
                              "resets_at": "2026-12-15T15:00:00Z", "run_at": "2026-12-15T15:01:00Z", "detail": null},
             "continue_after_reset": false, "something_new": 1}
            """#
        let state = try HubJSON.decode(HandoverState.self, from: Data(json.utf8))
        #expect(state.continuedFrom?.id == "a" && state.continuedIn.map(\.id) == ["b"])
        #expect(state.continuation?.isWaiting == true && state.continuation?.runAt != nil)
        #expect(!state.continueAfterReset && !state.isEmpty)
        let bare = try HubJSON.decode(HandoverState.self, from: Data("{}".utf8))
        #expect(bare.isEmpty && bare.continueAfterReset)
    }

    @Test("A hub that lists the feature is told apart from one that does not")
    func feature() throws {
        #expect(HubFeature(rawValue: "sessions_handoff") == .sessionsHandoff)
    }
}
