import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Notes from the coding sessions")
struct SessionNotesTests {
    private func decoded(_ more: String) throws -> KBSessionNotes {
        let json = #"""
            {"state": "on", "at": "05:00", "last_day": "2026-12-09", "last_run_at": null, "error": null,
             "days": [{"day": "2026-12-09", "sessions": 4, "created": 2, "completed": 1}],
             "professional": {"include": false, "left_out": 2},
             "computers": [{"machine": "mac", "writer": "server", "why": "default", "choice": "auto"}]\#(more)}
            """#
        return try HubJSON.decode(KBSessionNotes.self, from: Data(json.utf8))
    }

    private func body(_ choice: KBSessionNotesChoice) throws -> String {
        String(decoding: try #require(Routes.Knowledge.chooseSessionNotes(choice).body), as: UTF8.self)
    }

    @Test("The notes brought together, and the way back")
    func merges() throws {
        let json = #"""
            {"merges": [{"id": "mg_1", "at": "2026-12-29T05:41:00+01:00", "name": "boiler", "title": "Boiler",
             "notes": ["Boiler", "Flue"], "later": 1}]}
            """#
        let found = try HubJSON.decode(KBNoteMerges.self, from: Data(json.utf8))
        #expect(found.merges.first?.notes == ["Boiler", "Flue"] && found.merges.first?.at != nil)
        let undo = Routes.Knowledge.undoMerge("mg_1")
        #expect(undo.path == "/kb/merges/mg_1/undo" && undo.method == .post)
        #expect(HubFeature.noteMerges.rawValue == "kb_merge_notes")
    }

    @Test("The limits come with their bounds; an older hub has none")
    func limits() throws {
        let notes = try decoded(
            #"""
            , "running": true, "limits": {
              "calls": {"value": 40, "default": 10, "min": 2, "max": 100},
              "days_back": {"value": 7, "default": 7, "min": 1, "max": 30},
              "at": {"value": "05:00", "default": "05:00", "min": "00:00", "max": "23:59"}, "later": 3}
            """#)
        let limits = try #require(notes.limits)
        #expect(limits.calls?.value == 40 && limits.calls?.standard == 10 && limits.calls?.max == 100)
        #expect(limits.daysBack?.min == 1 && limits.daysBack?.isChanged == false && limits.isChanged)
        #expect(limits.at?.value == "05:00" && notes.running == true)

        let older = try decoded("")
        #expect(older.limits == nil && older.running == nil && older.professional.leftOut == 2)
    }

    @Test("A limit of another shape is left out, not the whole answer")
    func otherShape() throws {
        let notes = try decoded(#", "limits": {"calls": "many", "days_back": {"value": 3, "default": 7, "min": 1, "max": 30}}"#)
        #expect(notes.limits?.calls == nil && notes.limits?.daysBack?.value == 3)
    }

    @Test("Only what changes is sent, and the defaults as nulls")
    func choices() throws {
        #expect(try body(KBSessionNotesChoice(professional: true)) == #"{"computers":{},"professional":true}"#)
        #expect(try body(KBSessionNotesChoice(limits: .set(.init(calls: 20)))) == #"{"computers":{},"limits":{"calls":20}}"#)
        #expect(
            try body(KBSessionNotesChoice(limits: .defaults))
                == #"{"computers":{},"limits":{"at":null,"calls":null,"days_back":null}}"#)
        let merged = KBSessionNotesChoice.LimitValues(calls: 20, at: "06:00").merging(.init(calls: 30, daysBack: 14))
        #expect(merged == .init(calls: 30, daysBack: 14, at: "06:00"))
    }

    @Test("A run is asked for with a POST, and refused in the hub's words while one is running")
    func run() async throws {
        let route = Routes.Knowledge.runSessionNotes()
        #expect(route.method == .post && route.path == "/kb/session-notes/run")
        let client = makeClient(
            StubTransport([.init(status: 409, json: #"{"detail": "Already.", "code": "already_running"}"#)]))
        await #expect(throws: APIError.server(status: 409, code: "already_running", detail: "Already.")) {
            _ = try await client.send(route)
        }
    }
}
