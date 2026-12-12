import Foundation
import HubCore

// A GitHub PR's files (`docs/hub-api.md` §7.1) and the review notes pinned on them (§7.6): the
// same small diff for every PR, and the demo PR's notes (one waiting, one resolved, one whose
// lines changed since), kept in memory and changed by the writes.

extension MockServer {
    /// The head every PR's files are read at in the demo.
    public static let demoHead = "3f9c0124a7d5e8b6c1f20934ab7c5d1e8f60b2a4"
    /// The demo PR whose notes are seeded.
    public static let demoNotesPR = "widgets-412-117f2240"

    func pullRequestNotesRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        // parts: ["prs", id, "files"] or ["prs", id, "notes", …]
        let pr = parts[1]
        guard db.dev.prs.contains(where: { $0.id == pr }) else { throw .notFound }
        let rest = Array(parts.dropFirst(2))
        let id = rest.count > 1 ? rest[1] : ""
        switch (request.method, Self.shape(rest, words: ["files", "notes", "sent"])) {
        case ("GET", "files"):
            return .json(Self.demoFiles)

        case ("GET", "notes"):
            return .json(PullRequestNotes(notes: notes(pr), head: Self.demoHead))

        case ("POST", "notes"):
            let asked = try request.decode(NewPullRequestNote.self)
            guard asked.head == Self.demoHead else {
                throw .server(status: 409, code: "head_moved", detail: "The PR's head moved since its files were read: read them again.")
            }
            let text = asked.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.unicodeScalars.count <= PullRequestNoteLimits.text else {
                throw .invalid(field: "text", detail: "text is the note, 1 to 2000 characters.")
            }
            guard let code = Self.lines(asked) else { throw .notFound }
            let now = db.clock.now
            let note = PullRequestNote(
                id: "pn_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased(),
                path: asked.path, side: asked.side, startLine: asked.startLine, endLine: asked.endLine, text: text, code: code,
                head: asked.head, writtenPath: asked.path, writtenStartLine: asked.startLine, createdAt: now, updatedAt: now)
            db.prNotes[pr] = notes(pr) + [note]
            return .json(PullRequestNoteResponse(note: note), status: 201)

        case ("PUT", "notes/*"):
            let edit = try request.decode(PullRequestNoteEdit.self)
            var all = notes(pr)
            guard let index = all.firstIndex(where: { $0.id == id }) else { throw .notFound }
            if let text = edit.text { all[index].text = text }
            if let resolved = edit.resolved {
                all[index].resolvedAt = resolved ? (all[index].resolvedAt ?? db.clock.now) : nil
                all[index].resolved = resolved
            }
            all[index].updatedAt = db.clock.now
            db.prNotes[pr] = all
            return .json(PullRequestNoteResponse(note: all[index]))

        case ("DELETE", "notes/*"):
            let all = notes(pr)
            guard all.contains(where: { $0.id == id }) else { throw .notFound }
            db.prNotes[pr] = all.filter { $0.id != id }
            return .noContent

        case ("POST", "notes/sent"):
            let sent = try request.decode(PullRequestNotesSent.self)
            var all = notes(pr)
            for index in all.indices where sent.ids.contains(all[index].id) && !all[index].resolved {
                all[index].sentAt = db.clock.now
                all[index].sentCount += 1
            }
            db.prNotes[pr] = all
            return .json(PullRequestNotes(notes: all))

        default:
            throw .notFound
        }
    }

    private func notes(_ pr: String) -> [PullRequestNote] {
        if let kept = db.prNotes[pr] { return kept }
        return pr == Self.demoNotesPR ? Self.demoNotes(now: db.clock.now) : []
    }

    /// The lines a note covers, read from the demo's files as the hub reads them.
    static func lines(_ note: NewPullRequestNote) -> [String]? {
        guard let file = demoFiles.file(note.path) else { return nil }
        for hunk in file.hunks {
            let numbered = hunk.numberedLines.filter { $0.kind != .note && note.side.number(of: $0) != nil }
            let wanted = numbered.filter { (note.startLine...note.endLine).contains(note.side.number(of: $0) ?? -1) }
            if wanted.count == note.endLine - note.startLine + 1 {
                return wanted.map { hunk.lines[$0.id] }
            }
        }
        return nil
    }

    static let demoFiles = PullRequestFiles(
        head: demoHead, base: "main", changedFiles: 2, fetched: nil,
        files: [
            PullRequestFile(
                path: "src/widgets/export.py", status: .modified, additions: 5, deletions: 2,
                hunks: [
                    DiffHunk(
                        index: 0, oldStart: 10, oldLines: 6, newStart: 10, newLines: 9, section: "def export(rows):",
                        lines: [
                            "     writer = csv.writer(out)",
                            "-    for row in rows:",
                            "-        writer.writerow(row)",
                            "+    header = [c.title() for c in COLUMNS]",
                            "+    writer.writerow(header)",
                            "+    for row in sorted(rows, key=by_date):",
                            "+        writer.writerow(clean(row))",
                            "+    out.flush()",
                            "     return out.getvalue()",
                            " ",
                            " ",
                        ]),
                ]),
            PullRequestFile(
                path: "tests/test_export.py", status: .added, additions: 4, deletions: 0,
                hunks: [
                    DiffHunk(
                        index: 0, oldStart: 0, oldLines: 0, newStart: 1, newLines: 4,
                        lines: [
                            "+def test_export_has_a_header():",
                            "+    text = export([])",
                            "+    assert text.startswith(\"Date,\")",
                            "+",
                        ]),
                ]),
        ])

    static func demoNotes(now: Date) -> [PullRequestNote] {
        [
            PullRequestNote(
                id: "pn_demo_sorted", path: "src/widgets/export.py", startLine: 12, endLine: 13,
                text: "Sort before writing the header? An empty export should still be sorted by date, and by_date is not defined in this file.",
                code: ["+    writer.writerow(header)", "+    for row in sorted(rows, key=by_date):"], head: demoHead,
                sentAt: now.addingTimeInterval(-2 * 3600), sentCount: 1,
                createdAt: now.addingTimeInterval(-3 * 3600), updatedAt: now.addingTimeInterval(-3 * 3600)),
            PullRequestNote(
                id: "pn_demo_resolved", path: "tests/test_export.py", startLine: 3, text: "Also check the columns' order.",
                code: ["+    assert text.startswith(\"Date,\")"], head: demoHead, resolved: true,
                resolvedAt: now.addingTimeInterval(-1800), sentAt: now.addingTimeInterval(-2 * 3600), sentCount: 1,
                createdAt: now.addingTimeInterval(-3 * 3600), updatedAt: now.addingTimeInterval(-1800)),
            PullRequestNote(
                id: "pn_demo_outdated", path: "src/widgets/export.py", startLine: 18, endLine: 19,
                text: "This flush belongs to the caller.", code: ["+    out.flush()", "+    out.close()"],
                head: "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678", outdated: true,
                createdAt: now.addingTimeInterval(-26 * 3600), updatedAt: now.addingTimeInterval(-26 * 3600)),
        ]
    }
}
