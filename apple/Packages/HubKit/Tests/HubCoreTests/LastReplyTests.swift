import Foundation
import Testing
@testable import HubCore

@Suite("The latest reply on a session's row")
struct LastReplyTests {
    func session(_ extra: String) throws -> SessionSummary {
        let json = #"{"id": "s1", "space": "pro", "kind": "interactive", "machine": "mac", \#(extra) "messages": 2, "prompts": 1, "prs": [], "open": false, "agents": 0}"#
        return try JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8))
    }

    @Test("A hub that sends it gives the start of the reply; one that does not gives nil")
    func decoding() throws {
        #expect(try session(#""last_reply": "All green.","#).lastReply == "All green.")
        #expect(try session(#""last_reply": null,"#).lastReply == nil)
        #expect(try session("").lastReply == nil)
    }

    @Test("The feature is named sessions_last_reply")
    func feature() {
        #expect(HubFeature(rawValue: "sessions_last_reply") == .sessionsLastReply)
    }
}
