import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Review notes pinned on a pull request's files")
struct PullRequestNotesTests {
    private func json(_ data: Data?) -> [String: Any] {
        guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    @Test("The routes name the PR and the note, each one segment; adding carries its key")
    func routes() {
        #expect(Routes.Dev.notes(pr: "widgets-412-ab12cd34").routeDescription == "GET /dev/prs/widgets-412-ab12cd34/notes")
        let note = NewPullRequestNote(path: "src/app.py", side: .left, startLine: 3, endLine: 4, head: "abc1234", text: "Why?")
        let add = Routes.Dev.addNote(pr: "p", note, idempotencyKey: "k-1")
        #expect(add.routeDescription == "POST /dev/prs/p/notes" && add.idempotencyKey == "k-1")
        #expect(json(add.body) as NSDictionary == [
            "path": "src/app.py", "side": "LEFT", "start_line": 3, "end_line": 4, "head": "abc1234", "text": "Why?",
        ])
        let resolve = Routes.Dev.editNote(pr: "p", note: "pn_1", PullRequestNoteEdit(resolved: true))
        #expect(resolve.routeDescription == "PUT /dev/prs/p/notes/pn_1")
        #expect(json(resolve.body) as NSDictionary == ["resolved": true])
        #expect(json(Routes.Dev.editNote(pr: "p", note: "pn_1", PullRequestNoteEdit(text: "Better")).body) as NSDictionary == ["text": "Better"])
        #expect(Routes.Dev.deleteNote(pr: "p", note: "pn_1").routeDescription == "DELETE /dev/prs/p/notes/pn_1")
        let sent = Routes.Dev.notesSent(pr: "p", ids: ["pn_1", "pn_2"])
        #expect(sent.routeDescription == "POST /dev/prs/p/notes/sent")
        #expect(json(sent.body) as NSDictionary == ["ids": ["pn_1", "pn_2"]])
    }

    @Test("The list is read leniently: an unknown side is the new lines, a broken note is left out")
    func decoding() throws {
        let body = #"""
            {"head": "0123456789abcdef0123456789abcdef01234567", "unresolved": 1, "later": true,
             "notes": [
               {"id": "pn_1", "path": "src/app.py", "side": "RIGHT", "start_line": 2, "end_line": 3, "text": "Rename x",
                "code": ["+x = 2", " print(x)"], "head": "0123456789abcdef0123456789abcdef01234567",
                "written_path": "src/app.py", "written_start_line": 2, "outdated": false, "resolved": false,
                "resolved_at": null, "sent_at": "2026-12-12T09:00:00Z", "sent_count": 1,
                "created_at": "2026-12-12T08:00:00Z", "updated_at": "2026-12-12T08:00:00Z"},
               {"id": "pn_2", "path": "src/old.py", "side": "MIDDLE", "start_line": 9, "text": "Gone?", "outdated": true,
                "resolved": true, "resolved_at": "2026-12-12T10:00:00Z"},
               {"path": "no id"}
             ]}
            """#
        let notes = try HubJSON.decode(PullRequestNotes.self, from: Data(body.utf8))
        #expect(notes.head?.hasPrefix("0123") == true && notes.unresolved == 1)
        #expect(notes.notes.map(\.id) == ["pn_1", "pn_2"])
        let first = try #require(notes.note("pn_1"))
        #expect(first.side == .right && first.lineRange == 2...3 && first.code.count == 2 && first.sentCount == 1)
        #expect(first.sentAt != nil && !first.resolved && first.shortHead == "0123456")
        let second = try #require(notes.note("pn_2"))
        #expect(second.side == .right && second.endLine == 9 && second.outdated && second.resolved && second.code.isEmpty)
        #expect(notes.waiting.map(\.id) == ["pn_1"] && notes.resolvedCount == 1 && notes.waitingFiles == 1)

        let bare = try HubJSON.decode(PullRequestNotes.self, from: Data(#"{"notes": [{"id": "a", "path": "b", "start_line": 1}]}"#.utf8))
        #expect(bare.head == nil && bare.unresolved == 1)
    }

    @Test("A note sits under the last line of its range on its side; the others are off the diff")
    func placing() {
        let hunk = DiffHunk(index: 0, oldStart: 1, oldLines: 3, newStart: 1, newLines: 4, lines: [" import os", "-x = 1", "+x = 2", "+y = 3", " print(x)"])
        let file = PullRequestFile(path: "src/app.py", hunks: [hunk])
        let files = PullRequestFiles(head: "h", files: [file])
        let notes = PullRequestNotes(notes: [
            PullRequestNote(id: "range", path: "src/app.py", startLine: 2, endLine: 3, text: "a"),
            PullRequestNote(id: "removed", path: "src/app.py", side: .left, startLine: 2, text: "b"),
            PullRequestNote(id: "outdated", path: "src/app.py", startLine: 1, text: "c", outdated: true),
            PullRequestNote(id: "elsewhere", path: "src/app.py", startLine: 90, text: "d"),
            PullRequestNote(id: "other-file", path: "README.md", startLine: 1, text: "e"),
        ])
        let placed = notes.placed(in: file, hunk: hunk)
        #expect(placed[3]?.map(\.id) == ["range"])
        #expect(placed[1]?.map(\.id) == ["removed"])
        #expect(Set(notes.offDiff(files).map(\.id)) == ["outdated", "elsewhere", "other-file"])
        #expect(DiffSide(.removed) == .left && DiffSide(.added) == .right && DiffSide(.context) == .right)
    }

    @Test("Replacing or removing a note keeps the count of the unresolved in step")
    func editing() {
        let notes = PullRequestNotes(notes: [PullRequestNote(id: "a", path: "p", startLine: 1, text: "x")])
        var resolved = PullRequestNote(id: "a", path: "p", startLine: 1, text: "x")
        resolved.resolved = true
        #expect(notes.replacing(resolved).unresolved == 0)
        #expect(notes.replacing(PullRequestNote(id: "b", path: "p", startLine: 2, text: "y")).unresolved == 2)
        #expect(notes.removing("a").notes.isEmpty)
        #expect(PullRequestNoteLimits.clip(String(repeating: "é", count: 2_100)).unicodeScalars.count == 2_000)
    }

    @Test("The notes need dev_pr_notes with the files; sending them also needs dev_to_session")
    func gating() {
        #expect(HubAbout(features: ["dev", "dev_pr_files", "dev_pr_notes"]).keepsPullRequestNotes)
        #expect(!HubAbout(features: ["dev", "dev_pr_files", "dev_pr_notes"]).sendsPullRequestNotes)
        #expect(HubAbout(features: ["dev", "dev_pr_files", "dev_pr_notes", "sessions", "dev_to_session"]).sendsPullRequestNotes)
        #expect(!HubAbout(features: ["dev", "dev_pr_files"]).keepsPullRequestNotes)
        #expect(!HubAbout(features: ["dev", "dev_pr_notes"]).keepsPullRequestNotes)
        #expect(!HubAbout().keepsPullRequestNotes)
        #expect(HubFeature(rawValue: "dev_pr_notes") == .devPrNotes)
    }

    @Test("The draft asks for the notes and reads back the ones its message holds")
    func draft() throws {
        let request = json(Routes.SessionMessages.draft(.notes(pr: "p")).body)
        #expect(request["topic"] as? String == "notes")
        #expect((request["about"] as? [String: String]) == ["kind": "pr", "id": "p"])
        let body = #"{"topic": "notes", "text": "Review notes", "session": null, "notes": ["pn_1", 3, "pn_2"]}"#
        let draft = try HubJSON.decode(SessionMessageDraft.self, from: Data(body.utf8))
        #expect(draft.topic == .notes && draft.notes == ["pn_1", "pn_2"] && draft.permissionMode == nil)
        let older = try HubJSON.decode(SessionMessageDraft.self, from: Data(#"{"text": "x"}"#.utf8))
        #expect(older.notes == nil)
    }
}
