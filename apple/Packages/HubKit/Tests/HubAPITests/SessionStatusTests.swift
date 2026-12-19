import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("A session's own status and phase")
struct SessionStatusTests {
    private func decoded(_ extra: String = "") throws -> SessionSummary {
        let base = #""id": "s", "space": "pro", "kind": "interactive", "machine": "mac", "messages": 1, "prompts": 1, "prs": [], "open": false, "agents": 0"#
        return try HubJSON.decode(SessionSummary.self, from: Data("{\(base)\(extra)}".utf8))
    }

    @Test("A summary carries the line, the phase and when; an older hub sends none")
    func decoding() throws {
        let row = try decoded(
            #", "status_line": "  Tests green, docs left ", "phase": "in_review", "status_at": "2026-12-12T08:01:00Z""#)
        #expect(row.statusText == "Tests green, docs left" && row.sessionPhase == .inReview && row.statusAt != nil)
        #expect(row.hasStatus)
        let older = try decoded()
        #expect(older.statusLine == nil && older.phase == nil && older.statusAt == nil && !older.hasStatus)
        let blank = try decoded(#", "status_line": "  ", "phase": null"#)
        #expect(blank.statusText == nil && !blank.hasStatus)
    }

    @Test("A phase this build does not know is left out, and the four the hub knows are read")
    func phases() throws {
        let odd = try decoded(#", "phase": "blocked""#)
        #expect(odd.sessionPhase == nil && odd.phase == "blocked" && !odd.hasStatus)
        #expect(SessionPhase.allCases.map(\.rawValue) == ["todo", "in_progress", "in_review", "done"])
        let lineOnly = SessionSummary(id: "s", machine: "mac", statusLine: "Waiting for review")
        #expect(lineOnly.hasStatus && lineOnly.sessionPhase == nil)
    }

    @Test("The row needs sessions_status; an older hub lists none")
    func gating() {
        #expect(HubAbout(features: ["sessions", "sessions_status"]).showsSessionStatus)
        #expect(!HubAbout(features: ["sessions"]).showsSessionStatus)
        #expect(!HubAbout().showsSessionStatus)
        #expect(HubFeature(rawValue: "sessions_status") == .sessionsStatus)
    }
}
