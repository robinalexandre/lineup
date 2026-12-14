import Foundation
import HubCore

// A session's changes and the notes on them (`docs/hub-api.md` §8.12): the demo session's
// changes (a commit on its importer, a test and a screenshot not committed yet) and its notes
// (one waiting, one resolved, one whose lines are gone), kept in memory and changed by the writes.
// Any other session has no changes until a refresh reads them: nothing changed.

/// What the mock hub keeps of the sessions' changes.
struct MockSessionChanges: Sendable {
    var notes: [String: [ChangeNote]] = [:]
    /// When each session's runner last read its changes.
    var reported: [String: Date] = [:]
}

extension MockServer {
    /// The demo session's changes id: their content never changes in the demo.
    public static let demoChangesID = "c4a1e9b07d3f2a65"

    func sessionChangesRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        // parts: [id, "changes", …]
        let session = parts[0]
        guard db.sessions.contains(where: { $0.id == session }) else { throw .notFound }
        let rest = Array(parts.dropFirst(2))
        let noteID = rest.count > 1 ? rest[1] : ""
        switch (request.method, Self.shape(rest, words: ["refresh", "notes", "draft", "sent"])) {
        case ("GET", ""):
            return .json(changesAnswer(session, request: nil))

        case ("POST", "refresh"):
            let now = db.clock.now
            db.sessionChanges.reported[session] = now
            let asked = ChangeRequest(id: "ch_" + db.nextHex(16), state: .done, createdAt: now)
            return .json(changesAnswer(session, request: asked))

        case ("POST", "notes"):
            let asked = try request.decode(NewChangeNote.self)
            guard let changes = changes(session), asked.changes == changes.id else {
                throw .server(status: 409, code: "changes_moved", detail: "The changes moved since they were read: read them again.")
            }
            let text = asked.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.unicodeScalars.count <= PullRequestNoteLimits.text else {
                throw .invalid(field: "text", detail: "text is the note, 1 to 2000 characters.")
            }
            guard let file = changes.list(asked.list).file(asked.path),
                  let code = Self.lines(in: file, side: asked.side, start: asked.startLine, end: asked.endLine)
            else { throw .notFound }
            let now = db.clock.now
            let note = PullRequestNote(
                id: "sn_" + db.nextHex(16), path: asked.path, side: asked.side, startLine: asked.startLine,
                endLine: asked.endLine, text: text, code: code, head: asked.changes, writtenPath: asked.path,
                writtenStartLine: asked.startLine, createdAt: now, updatedAt: now)
            let added = ChangeNote(note, list: asked.list)
            db.sessionChanges.notes[session] = changeNotes(session) + [added]
            return .json(ChangeNoteResponse(note: added), status: 201)

        case ("PUT", "notes/*"):
            let edit = try request.decode(PullRequestNoteEdit.self)
            var all = changeNotes(session)
            guard let index = all.firstIndex(where: { $0.id == noteID }) else { throw .notFound }
            if let text = edit.text { all[index].note.text = text }
            if let resolved = edit.resolved {
                all[index].note.resolvedAt = resolved ? (all[index].note.resolvedAt ?? db.clock.now) : nil
                all[index].note.resolved = resolved
            }
            all[index].note.updatedAt = db.clock.now
            db.sessionChanges.notes[session] = all
            return .json(ChangeNoteResponse(note: all[index]))

        case ("DELETE", "notes/*"):
            let all = changeNotes(session)
            guard all.contains(where: { $0.id == noteID }) else { throw .notFound }
            db.sessionChanges.notes[session] = all.filter { $0.id != noteID }
            return .noContent

        case ("POST", "notes/draft"):
            let waiting = changeNotes(session).filter(\.note.isWaiting)
            guard !waiting.isEmpty else {
                throw .server(status: 409, code: "nothing_to_send", detail: "No unresolved note to send.")
            }
            return .json(ChangeNotesDraft(sessionID: session, text: Self.draftText(waiting), notes: waiting.map(\.id), canSend: true))

        case ("POST", "notes/sent"):
            let sent = try request.decode(PullRequestNotesSent.self)
            var all = changeNotes(session)
            for index in all.indices where sent.ids.contains(all[index].id) && !all[index].note.resolved {
                all[index].note.sentAt = db.clock.now
                all[index].note.sentCount += 1
            }
            db.sessionChanges.notes[session] = all
            return .json(ChangeNotesSentAnswer(notes: all))

        default:
            throw .notFound
        }
    }

    private func changesAnswer(_ session: String, request: ChangeRequest?) -> SessionChangesAnswer {
        SessionChangesAnswer(changes: changes(session), request: request, runner: .ready, notes: changeNotes(session))
    }

    private func isDemoSession(_ session: String) -> Bool { db.sessionDetail?.session.id == session }

    private func changes(_ session: String) -> SessionChanges? {
        if isDemoSession(session) {
            let reported = db.sessionChanges.reported[session] ?? db.clock.now.addingTimeInterval(-4 * 60)
            return Self.demoChanges(reportedAt: reported)
        }
        guard let reported = db.sessionChanges.reported[session] else { return nil }
        let summary = db.sessions.first { $0.id == session }
        return SessionChanges(
            id: "0000000000000000", base: Self.demoChangesBase, baseRef: "origin/main", head: Self.demoChangesBase,
            branch: summary?.branch, reportedAt: reported)
    }

    private func changeNotes(_ session: String) -> [ChangeNote] {
        if let kept = db.sessionChanges.notes[session] { return kept }
        return isDemoSession(session) ? Self.demoChangeNotes(now: db.clock.now) : []
    }

    /// The lines a note covers in one file, as the hub reads them.
    static func lines(in file: PullRequestFile, side: DiffSide, start: Int, end: Int) -> [String]? {
        guard start <= end else { return nil }
        for hunk in file.hunks {
            let numbered = hunk.numberedLines.filter { $0.kind != .note && side.number(of: $0) != nil }
            let wanted = numbered.filter { (start...end).contains(side.number(of: $0) ?? -1) }
            if wanted.count == end - start + 1 {
                return wanted.map { hunk.lines[$0.id] }
            }
        }
        return nil
    }

    /// The one message, as the hub words it: the user's words first, numbered, the code as data.
    static func draftText(_ notes: [ChangeNote]) -> String {
        var parts = ["Review notes on your changes (\(notes.count)). Address each one:"]
        for (offset, item) in notes.enumerated() {
            let note = item.note
            let lines = note.startLine == note.endLine ? "line \(note.startLine)" : "lines \(note.startLine)-\(note.endLine)"
            var part = "\(offset + 1). \(note.path), \(lines) (\(item.list.rawValue)):\n\(note.text)"
            if !note.code.isEmpty { part += "\n````\n" + note.code.joined(separator: "\n") + "\n````" }
            parts.append(part)
        }
        return parts.joined(separator: "\n\n")
    }

    static let demoChangesBase = "9b8c7d6e5f4a3b2c1d0e9f8a7b6c5d4e3f2a1b0c"
    static let demoChangesHead = "2d4f6a8c0e1b3d5f7a9c2e4b6d8f0a1c3e5b7d9f"

    static let demoImageBefore =
        "iVBORw0KGgoAAAANSUhEUgAAAPAAAACgCAIAAAC9uXYyAAABiUlEQVR42u3cMQ0AIRBFQXSeCJSg5OpzgBkKKhRgAnJkmWQU/Lx2N7U+IIxkAgQNggZBg6ARNAgaBA2CBkEjaBA0CBoEDYJG0CBoEDQIGrYE/eQCywkaQQsaQQsaQYOgEbSgEbSgEbSgETQIGkELGkELGkELGkGDoBG0oBG0oBE0CBoEjaAFjaAFjaBB0CBoBC1oBC1oBA2ChhOCBv+hQdAgaAQNggZBg6BB0AgaBA2CBkGDoBE0CBoEDYIGQSNouCPo96v8TsSCFrSgBS1oQSNoQSNoQQsaQQta0IIWtKARtKARtKAFLWhBC1rQgha0oBG0oBG0oAUtaEELWtB6ErSgEbSgEbQjWQQNggZBg6BB0AgaBA2CBkGDoBE0CBoEDYIGQSNoEDQIGgQNgkbQIGgQNAgaBI2gQdAgaBA0ggZBg6BB0CBoBA2CBkGDoEHQCBoEDYIGQYOgETQIGgQNggZBI2gQNAgaBA2CRtAgaBA0CBoEjaBB0CBoEDSCNgGCBkGDoEHQCBpCmKoCrlI3X7DKAAAAAElFTkSuQmCC"
    static let demoImageAfter =
        "iVBORw0KGgoAAAANSUhEUgAAAPAAAACgCAIAAAC9uXYyAAABq0lEQVR42u3cQQ3AIBREQeSgCSUowQY2EEPSSwVgok2AP8ko2Lzzpvk+cI1kAgQNggZBg6ARNAgaBA2CBkEjaBA0CBoEDYJG0CBoEDQIGn4JOtcCnxM0ghY0ghY0ggZBI2hBI2hBI2hBI2gQNIIWNIIWNIIWNIIGQSNoQSNoQSNoEDQIGkELGkELGkGDoEHQCFrQCFrQCBoEDTsEDf6hQdAgaAQNggZBg6BB0AgaBA2CBkGDoBE0CBoEDYIGQSNoiBF0G52LCRpBCxpBCxpBCxpBC1rQgkbQgkbQgkbQgkbQgha0oBG0oBG0oBG0oBG0oAUtaAQtaAQtaAQtaAQNggZBg6ARNAgaBA2CBkEjaBA0CBoEDYJG0CBoEDQIGgSNoCFW0LmWUOQiaEEjaEEjaEEjaEELWtAIWtAIWtAIWtCCFrSgBS1oBC1oBC1oBC1oQQta0IIWNIIWNIIWNIIWtKAFLWhBCxpBCxpBCxpBC1rQgha0oAWNoAWNoAWNoAUtaEELOk7QIGgQNAgaQYOgQdAgaBA0ggZBg6BB0CBoBA2CBkGDoEHQCBqOsQCZaMiCL7Hn/QAAAABJRU5ErkJggg=="

    public static func demoChanges(reportedAt: Date) -> SessionChanges {
        SessionChanges(
            id: demoChangesID, base: demoChangesBase, baseRef: "start", head: demoChangesHead, branch: "fix/importer/paris-dates",
            reportedAt: reportedAt,
            committed: ChangeList(files: [
                PullRequestFile(
                    path: "src/importer/statements.py", status: .modified, additions: 5, deletions: 1,
                    hunks: [
                        DiffHunk(
                            index: 0, oldStart: 1, oldLines: 2, newStart: 1, newLines: 5,
                            lines: [
                                " import csv",
                                " from datetime import datetime",
                                "+from zoneinfo import ZoneInfo",
                                "+",
                                "+PARIS = ZoneInfo(\"Europe/Paris\")",
                            ]),
                        DiffHunk(
                            index: 1, oldStart: 38, oldLines: 4, newStart: 41, newLines: 5, section: "def parse_date(value):",
                            lines: [
                                "     text = value.strip()",
                                "-    return datetime.strptime(text, \"%d/%m/%Y %H:%M\")",
                                "+    parsed = datetime.strptime(text, \"%d/%m/%Y %H:%M\")",
                                "+    return parsed.replace(tzinfo=PARIS)",
                                " ",
                                " ",
                            ]),
                    ]),
            ]),
            uncommitted: ChangeList(files: [
                PullRequestFile(
                    path: "tests/test_statements.py", status: .modified, additions: 6, deletions: 0,
                    hunks: [
                        DiffHunk(
                            index: 0, oldStart: 20, oldLines: 2, newStart: 20, newLines: 8,
                            lines: [
                                "     assert rows[0].amount == Decimal(\"-12.40\")",
                                " ",
                                "+",
                                "+def test_a_late_evening_line_stays_on_its_day():",
                                "+    rows = parse(\"31/03/2025 23:30;Boulangerie;-4,20\")",
                                "+    assert rows[0].date.day == 31",
                                "+    assert rows[0].date.tzinfo is PARIS",
                                "+",
                            ]),
                    ]),
                PullRequestFile(
                    path: "docs/import-summary.png", status: .modified, noPatch: true,
                    image: DiffImage(type: "image/png", before: demoImageBefore, after: demoImageAfter)),
            ]))
    }

    static func demoChangeNotes(now: Date) -> [ChangeNote] {
        [
            ChangeNote(
                PullRequestNote(
                    id: "sn_demo_naive", path: "src/importer/statements.py", startLine: 42, endLine: 43,
                    text: "Keep a naive datetime for the CSV export: only the import needs the zone.",
                    code: ["+    parsed = datetime.strptime(text, \"%d/%m/%Y %H:%M\")", "+    return parsed.replace(tzinfo=PARIS)"],
                    head: demoChangesID, createdAt: now.addingTimeInterval(-20 * 60), updatedAt: now.addingTimeInterval(-20 * 60)),
                list: .committed),
            ChangeNote(
                PullRequestNote(
                    id: "sn_demo_name", path: "tests/test_statements.py", startLine: 23,
                    text: "Name the test after the bug: a line at 23:30 moved to the next day.",
                    code: ["+def test_a_late_evening_line_stays_on_its_day():"], head: demoChangesID, resolved: true,
                    resolvedAt: now.addingTimeInterval(-5 * 60), sentAt: now.addingTimeInterval(-15 * 60), sentCount: 1,
                    createdAt: now.addingTimeInterval(-30 * 60), updatedAt: now.addingTimeInterval(-5 * 60)),
                list: .uncommitted),
            ChangeNote(
                PullRequestNote(
                    id: "sn_demo_gone", path: "tests/test_statements.py", startLine: 30, endLine: 30,
                    text: "Also check that the hour survives the import.", code: ["+    assert rows[0].date.hour == 23"],
                    head: "0f1e2d3c4b5a6978", outdated: true,
                    createdAt: now.addingTimeInterval(-50 * 60), updatedAt: now.addingTimeInterval(-50 * 60)),
                list: .uncommitted),
        ]
    }
}
