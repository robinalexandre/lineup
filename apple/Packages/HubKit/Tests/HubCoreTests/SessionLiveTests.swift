import Foundation
import Testing
@testable import HubCore

@Suite("Terminal sessions' live state (hub-api.md §8.3 `live`, §5.1 terminal rows)")
struct SessionLiveTests {
    private func summary(live: String?) throws -> SessionSummary {
        let field = live.map { #","live": \#($0)"# } ?? ""
        let json = #"{"id": "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f", "space": "pro", "kind": "interactive", "machine": "mac", "messages": 4, "prompts": 1, "prs": [], "open": true, "state": null, "agents": 0\#(field)}"#
        return try HubJSON.decoder().decode(SessionSummary.self, from: Data(json.utf8))
    }

    @Test("An older hub sends no live state: the session reads as before")
    func olderHub() throws {
        let session = try summary(live: nil)
        #expect(session.live == nil)
        #expect(session.workStatus == .idle)
        #expect(try summary(live: "null").live == nil)
    }

    @Test("Each live state is read, with its reason, tool and times")
    func decodes() throws {
        let session = try summary(
            live: #"{"state": "needs_you", "reason": "permission", "tool": "Bash", "at": "2026-12-12T09:00:05Z", "since": "2026-12-12T09:00:00Z"}"#)
        let live = try #require(session.live)
        #expect(live.state == .needsYou)
        #expect(live.reason == .permission)
        #expect(live.tool == "Bash")
        #expect(live.at == Instant.parse("2026-12-12T09:00:05Z"))
        #expect(live.since == Instant.parse("2026-12-12T09:00:00Z"))
        #expect(session.workStatus == .needsYou)
    }

    @Test("Unknown values and odd shapes never fail the session; the old mapping stays")
    func lenient() throws {
        let later = try summary(live: #"{"state": "paused", "reason": "telepathy", "tool": 3, "at": "yesterday"}"#)
        #expect(later.live?.state == .unknown)
        #expect(later.live?.reason == .unknown)
        #expect(later.live?.tool == nil)
        #expect(later.live?.at == nil)
        #expect(later.workStatus == .idle)
        #expect(try summary(live: #""working""#).live?.state == .unknown)
        #expect(try summary(live: "[]").workStatus == .idle)
    }

    @Test("A known live state wins over what the computer reported; without one the old mapping holds")
    func mapping() {
        func session(_ live: SessionLiveState?, state: String? = nil, prState: String? = nil) -> SessionSummary {
            SessionSummary(
                id: "s", machine: "mac", prState: prState, state: state, live: live.map { SessionLive(state: $0) })
        }
        #expect(session(.working).workStatus == .working)
        #expect(session(.needsYou).workStatus == .needsYou)
        #expect(session(.done).workStatus == .done)
        #expect(session(.failed).workStatus == .failed)
        #expect(session(.working, state: "cut").workStatus == .working)
        #expect(session(.done, prState: "open").workStatus == .done)
        #expect(session(.unknown, state: "waiting").workStatus == .needsYou)
        #expect(session(nil, prState: "done").workStatus == .done)
        // Driving it from the app still sharpens it.
        #expect(session(.working).workStatus(waitingPrompts: 1, commandRunning: false) == .needsYou)
        #expect(session(.needsYou).workStatus(waitingPrompts: 0, commandRunning: true) == .needsYou)
    }

    @Test("The live state survives the cache: encoded and read back the same")
    func roundTrip() throws {
        let session = SessionSummary(
            id: "s", machine: "mac",
            live: SessionLive(state: .needsYou, reason: .question, at: Instant.parse("2026-12-12T09:00:00Z")))
        let data = try HubJSON.encoder().encode(session)
        #expect(try HubJSON.decoder().decode(SessionSummary.self, from: data) == session)
    }

    @Test("A terminal row: needs you, answered in the terminal, its reason in words")
    func terminalRow() throws {
        let json = #"{"kind": "terminal", "id": "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f", "space": "pro", "title": "Fix the importer", "ref": "widgets · mac", "reason": "permission", "severity": 1, "tone": "pending", "at": "2026-12-12T09:00:00Z", "unread": true, "repo": "widgets", "machine": "mac", "needs_answer": false, "informational": true, "answer_in": "terminal", "session_id": "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f", "tool": "Bash", "version": "permission|2026-12-12T09:00:00Z", "seen": false, "muted": false}"#
        let item = try HubJSON.decoder().decode(AttentionItem.self, from: Data(json.utf8))
        #expect(item.kind == .terminal)
        #expect(item.reason == .permission)
        #expect(item.workStatus == .needsYou)
        #expect(!item.needsAnswer)
        #expect(item.informational)
        #expect(item.answeredElsewhere)
        #expect(item.answersInTerminal)
        #expect(item.tool == "Bash")
        #expect(item.sessionID == item.itemID)
        #expect(item.phrases == [AttentionReason.permission.phrase].compactMap { $0 })
        #expect(HubFeature(attention: item) == .sessions)
        let again = try HubJSON.decoder().decode(AttentionItem.self, from: HubJSON.encoder().encode(item))
        #expect(again == item)
    }

    @Test("Every reason of a terminal row needs the user, whatever its tone")
    func reasons() {
        for reason in [AttentionReason.permission, .auth, .input, .question, .plan] {
            let row = AttentionItem(kind: .pr, itemID: "1", space: .pro, title: "x", reason: reason, tone: .quiet)
            #expect(row.workStatus == .needsYou)
            #expect(reason.phrase != nil)
        }
        let unknownReason = AttentionItem(kind: .terminal, itemID: "1", space: .pro, title: "x", reason: .unknown, tone: .quiet)
        #expect(unknownReason.workStatus == .needsYou)
        for reason in SessionLiveReason.allCases where reason != .unknown {
            #expect(reason.phrase != nil)
        }
        #expect(SessionLiveReason.unknown.phrase == nil)
    }

    @Test("A row of an older hub is never informational")
    func olderRow() throws {
        let json = #"{"kind": "prompt", "id": "rp_1", "space": "pro", "title": "Bash: npm test", "reason": "prompt", "severity": 1, "tone": "attention", "unread": true, "needs_answer": true}"#
        let item = try HubJSON.decoder().decode(AttentionItem.self, from: Data(json.utf8))
        #expect(!item.informational)
        #expect(!item.answeredElsewhere)
        #expect(item.tool == nil)
    }

    @Test("The feature is read from /about")
    func feature() throws {
        let newer = try HubJSON.decoder().decode(HubAbout.self, from: Data(#"{"features": ["sessions", "needs_you", "sessions_live_state"]}"#.utf8))
        let older = try HubJSON.decoder().decode(HubAbout.self, from: Data(#"{"features": ["sessions", "needs_you"]}"#.utf8))
        #expect(newer.listsLiveSessions)
        #expect(!older.listsLiveSessions)
    }
}
