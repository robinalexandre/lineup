import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("A session's changes and the notes on them")
struct SessionChangesTests {
    private func json(_ data: Data?) -> [String: Any] {
        guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    @Test("The routes name the session and the note, each one segment; adding carries its key")
    func routes() {
        #expect(Routes.SessionChanges.changes(session: "s/1").routeDescription == "GET /sessions/s%2F1/changes")
        let refresh = Routes.SessionChanges.refresh(session: "s", wait: 40)
        #expect(refresh.routeDescription == "POST /sessions/s/changes/refresh")
        #expect(json(refresh.body) as NSDictionary == ["wait": 20])
        #expect(json(Routes.SessionChanges.refresh(session: "s").body).isEmpty)
        let note = NewChangeNote(list: .committed, path: "src/app.py", side: .left, startLine: 3, endLine: 4, changes: "c1", text: "Why?")
        let add = Routes.SessionChanges.addNote(session: "s", note, idempotencyKey: "k-1")
        #expect(add.routeDescription == "POST /sessions/s/changes/notes" && add.idempotencyKey == "k-1")
        #expect(json(add.body) as NSDictionary == [
            "list": "committed", "path": "src/app.py", "side": "LEFT", "start_line": 3, "end_line": 4, "changes": "c1", "text": "Why?",
        ])
        let resolve = Routes.SessionChanges.editNote(session: "s", note: "sn_1", PullRequestNoteEdit(resolved: false))
        #expect(resolve.routeDescription == "PUT /sessions/s/changes/notes/sn_1")
        #expect(json(resolve.body) as NSDictionary == ["resolved": false])
        #expect(Routes.SessionChanges.deleteNote(session: "s", note: "sn_1").routeDescription == "DELETE /sessions/s/changes/notes/sn_1")
        #expect(Routes.SessionChanges.draft(session: "s").routeDescription == "POST /sessions/s/changes/notes/draft")
        let sent = Routes.SessionChanges.sent(session: "s", ids: ["sn_1"])
        #expect(sent.routeDescription == "POST /sessions/s/changes/notes/sent")
        #expect(json(sent.body) as NSDictionary == ["ids": ["sn_1"]])
    }

    @Test("The answer is read leniently: unknown fields skipped, one bad field never fails the rest")
    func decoding() throws {
        let body = #"""
            {"runner": "ready", "unresolved": 1, "later": {"x": 1},
             "request": {"id": "ch_1", "state": "failed", "detail": "The session's folder is not a git repository.",
                         "created_at": "2026-12-12T08:00:00Z"},
             "changes": {"id": "0123456789abcdef", "base": null, "base_ref": "start", "head": "2d4f6a8c0e1b3d5f7a9c",
                         "branch": "feat/x", "reported_at": "2026-12-12T08:01:00Z", "extra": [1],
                         "committed": {"additions": "many", "deletions": 1, "changed_files": 1, "truncated": true,
                                       "files": [{"path": "a.py", "status": "modified", "additions": 2, "deletions": 1,
                                                  "hunks": [{"index": 0, "old_start": 1, "old_lines": 1, "new_start": 1,
                                                             "new_lines": 2, "lines": ["-a", "+b", "+c"]}]},
                                                 {"status": "added"}]},
                         "uncommitted": {"additions": 0, "deletions": 0, "changed_files": 1, "truncated": false,
                                         "files": [{"path": "logo.png", "status": "modified", "no_patch": true,
                                                    "image": {"type": "image/png", "before": null, "after": "aGk="}}]}},
             "notes": [
               {"id": "sn_1", "list": "committed", "path": "a.py", "side": "RIGHT", "start_line": 1, "end_line": 2,
                "text": "Rename", "code": ["+b", "+c"], "head": "0123456789abcdef", "outdated": false, "resolved": false},
               {"id": "sn_2", "list": "elsewhere", "path": "logo.png", "start_line": 1, "text": "x", "resolved": true},
               {"list": "committed"}
             ]}
            """#
        let answer = try HubJSON.decode(SessionChangesAnswer.self, from: Data(body.utf8))
        #expect(answer.runner == .ready && answer.unresolved == 1)
        #expect(answer.request?.state == .failed && answer.request?.isRefused == true && answer.request?.detail?.hasPrefix("The") == true)
        let changes = try #require(answer.changes)
        #expect(changes.countsFromStart && changes.base == nil && changes.shortHead == "2d4f6a8" && changes.branch == "feat/x")
        #expect(changes.reportedAt != nil)
        #expect(changes.committed.additions == 2 && changes.committed.deletions == 1 && changes.committed.truncated)
        #expect(changes.committed.files.map(\.path) == ["a.py"])
        let image = try #require(changes.uncommitted.file("logo.png")?.image)
        #expect(image.type == "image/png" && image.beforeData == nil && image.afterData == Data("hi".utf8))
        #expect(changes.kind(of: "logo.png") == .uncommitted && changes.kind(of: "a.py") == .committed && changes.kind(of: "b") == nil)
        #expect(answer.notes.map(\.id) == ["sn_1", "sn_2"])
        #expect(answer.notes[0].list == .committed && answer.notes[1].list == .uncommitted)
        #expect(answer.notes(in: .committed).notes.map(\.id) == ["sn_1"])
        #expect(answer.notes[0].note.code == ["+b", "+c"] && answer.notes[0].note.head == "0123456789abcdef")

        let bare = try HubJSON.decode(SessionChangesAnswer.self, from: Data(#"{"changes": null, "runner": "warp"}"#.utf8))
        #expect(bare.changes == nil && bare.request == nil && bare.runner == .unknown && bare.notes.isEmpty && bare.unresolved == 0)
        let older = try HubJSON.decode(SessionChangesAnswer.self, from: Data(#"{"changes": {"head": "x"}, "runner": "needs_update"}"#.utf8))
        #expect(older.changes == nil && older.runner == .needsUpdate)
    }

    @Test("A note keeps its list when cached; replacing or removing one keeps the count in step")
    func notes() throws {
        let note = ChangeNote(PullRequestNote(id: "a", path: "p", startLine: 1, text: "x"), list: .committed)
        let data = try HubJSON.encoder().encode(note)
        let back = try HubJSON.decode(ChangeNote.self, from: data)
        #expect(back == note)
        let answer = SessionChangesAnswer(notes: [note])
        #expect(answer.unresolved == 1)
        var resolved = note
        resolved.note.resolved = true
        #expect(answer.replacing(resolved).unresolved == 0)
        #expect(answer.removing("a").notes.isEmpty)
        let draft = try HubJSON.decode(
            ChangeNotesDraft.self,
            from: Data(#"{"session_id": "s", "text": "Notes", "notes": ["a", 2], "can_send": false, "refusal": "no_passkey"}"#.utf8))
        #expect(draft.sessionID == "s" && draft.notes == ["a"] && !draft.canSend && draft.refusal == "no_passkey")
    }

    @Test("Each turn lists the files its Edit, Write, MultiEdit and NotebookEdit calls wrote, once each")
    func turnEdits() {
        func message(_ index: Int, _ kind: MessageKind, tools: [ToolCall]? = nil) -> Message {
            Message(index: index, role: kind == .turn ? .marker : .assistant, kind: kind, tools: tools)
        }
        let messages = [
            message(0, .prompt),
            message(1, .tools, tools: [ToolCall(name: "Read", label: "a.py"), ToolCall(name: "Edit", label: "a.py")]),
            message(2, .tools, tools: [ToolCall(name: "Write", label: "b.md"), ToolCall(name: "MultiEdit", label: "a.py")]),
            message(3, .turn),
            message(4, .prompt),
            message(5, .tools, tools: [ToolCall(name: "Bash", label: "npm test")]),
            message(6, .turn),
            message(7, .tools, tools: [ToolCall(name: "NotebookEdit", label: " c.ipynb "), ToolCall(name: "Edit", label: nil)]),
            message(8, .turn),
        ]
        #expect(TurnEdits.files(in: messages) == [3: ["a.py", "b.md"], 8: ["c.ipynb"]])
    }

    @Test("The screen needs sessions_changes; an older hub lists none")
    func gating() {
        #expect(HubAbout(features: ["sessions", "sessions_remote", "sessions_changes"]).readsSessionChanges)
        #expect(!HubAbout(features: ["sessions", "sessions_remote"]).readsSessionChanges)
        #expect(!HubAbout().readsSessionChanges)
        #expect(HubFeature(rawValue: "sessions_changes") == .sessionsChanges)
    }

    @Test("The mock hub reads the demo session's changes, keeps notes on them and refuses moved ones")
    func mock() async throws {
        let mock = MockHubClient()
        let session = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"
        let answer = try await mock.send(Routes.SessionChanges.changes(session: session))
        #expect(answer.runner == .ready && answer.changes?.id == MockServer.demoChangesID && answer.unresolved == 2)
        let refreshed = try await mock.send(Routes.SessionChanges.refresh(session: session, wait: 0))
        #expect(refreshed.request?.state == .done)

        let new = NewChangeNote(
            list: .committed, path: "src/importer/statements.py", side: .left, startLine: 39, endLine: 39,
            changes: MockServer.demoChangesID, text: "Why drop the format?")
        let added = try await mock.send(Routes.SessionChanges.addNote(session: session, new, idempotencyKey: "k"))
        #expect(added.note.list == .committed && added.note.note.code.count == 1)
        var moved = new
        moved.changes = "0000"
        await #expect(throws: APIError.server(status: 409, code: "changes_moved", detail: "The changes moved since they were read: read them again.")) {
            try await mock.send(Routes.SessionChanges.addNote(session: session, moved, idempotencyKey: "k2"))
        }
        let draft = try await mock.send(Routes.SessionChanges.draft(session: session))
        #expect(draft.canSend && draft.notes.count == 3 && draft.text.contains("Why drop the format?"))
        let sent = try await mock.send(Routes.SessionChanges.sent(session: session, ids: draft.notes))
        #expect(sent.notes.filter { $0.note.sentCount > 0 }.count == 4)
        await #expect(throws: APIError.notFound) { try await mock.send(Routes.SessionChanges.changes(session: "nope")) }
    }
}
