import Foundation
import HubCore

// Rewind to a message and fork a session (`docs/hub-api.md` §8.25): the demo's prompts carry an id,
// the first one has nothing before it, a session with a message waiting is busy, and the files'
// list is two changes with a digest the confirmation has to send back unchanged. A rewind hides
// the later messages; a fork starts a session like any start.

/// What the mock hub keeps of the rewinds: where each rewound session now stops, and the undo a
/// restore left.
struct MockSessionRewinds: Sendable {
    /// The index of the message each session was rewound to: later messages are no longer listed.
    var cut: [String: Int] = [:]
    /// The session whose files a restore put back, so its undo can be asked for once.
    var undoable: Set<String> = []
}

extension MockServer {
    static let rewindUndoNumber = 7
    static let rewindUndoDigest = String(repeating: "e", count: 64)

    /// A prompt's id: the session's first group, then the message's index.
    static func promptUUID(session: String, index: Int) -> String {
        let head = session.split(separator: "-").first.map(String.init) ?? "00000000"
        return "\(head)-0000-4000-8000-" + String(format: "%012x", index)
    }

    /// The index a prompt id was made from, for this session.
    static func promptIndex(_ uuid: String, session: String) -> Int? {
        guard let tail = uuid.split(separator: "-").last, tail.count == 12, let index = Int(tail, radix: 16) else { return nil }
        return promptUUID(session: session, index: index) == uuid ? index : nil
    }

    static func rewindDigest(index: Int) -> String {
        String(repeating: "d", count: 60) + String(format: "%04x", index)
    }

    static let demoRewindChanges = [
        RewindFileChange(path: "src/importer/statements.py", action: .restore),
        RewindFileChange(path: "notes/scratch.txt", action: .delete),
    ]

    /// The demo agents' supports: everything, and the rewind of a runner of 1.23.
    static var demoSupports: AgentSupports {
        var supports = AgentSupports.everything
        supports.rewind = true
        supports.slash = true
        return supports
    }

    /// The transcript as a rewound session shows it: nothing from the message rewound to on.
    func visible(_ all: [Message], session: String) -> [Message] {
        guard let cut = db.sessionRewinds.cut[session] else { return all }
        return all.filter { $0.index < cut }
    }

    func sessionRewindRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        // parts: [id, "rewind" …] or [id, "fork"]
        let session = parts[0]
        guard request.method == "POST", let summary = db.sessions.first(where: { $0.id == session }) else { throw .notFound }
        switch Array(parts.dropFirst()) {
        case ["rewind", "preview"]:
            let target = try rewindTarget(try request.decode(RewindIn.self).messageUUID, session: session)
            let busy = isBusy(session)
            let hasFiles = target.index > 0
            return .json(
                PreviewOut(
                    sessionID: session, messageUUID: target.uuid, busy: busy ? "running" : nil, files: hasFiles ? "ok" : "none",
                    checkpoint: hasFiles ? .init(n: 2, at: 1_766_000_000) : nil,
                    changes: hasFiles ? Self.demoRewindChanges : [], total: hasFiles ? Self.demoRewindChanges.count : 0,
                    digest: hasFiles ? Self.rewindDigest(index: target.index) : nil))

        case ["rewind"]:
            let body = try request.decode(RewindIn.self)
            let target = try rewindTarget(body.messageUUID, session: session)
            guard !isBusy(session) else { throw .server(status: 409, code: "session_busy", detail: "The session is working: stop it first.") }
            var restored = 0
            var undo: UndoOut?
            if body.restoreFiles == true {
                guard body.confirmed == true else { throw .invalid(field: "confirmed", detail: "confirmed must be true.") }
                guard body.digest == Self.rewindDigest(index: target.index) else {
                    throw .server(status: 409, code: "changed", detail: "The files changed since the list was shown.")
                }
                restored = Self.demoRewindChanges.count
                undo = UndoOut(
                    n: Self.rewindUndoNumber, changes: Self.demoRewindChanges.reversed().map { $0 }, total: restored,
                    digest: Self.rewindUndoDigest)
                db.sessionRewinds.undoable.insert(session)
            }
            db.sessionRewinds.cut[session] = target.index
            return .json(ResultOut(restored: restored, undo: undo))

        case ["rewind", "undo"]:
            let body = try request.decode(UndoIn.self)
            guard body.confirmed == true else { throw .invalid(field: "confirmed", detail: "confirmed must be true.") }
            guard !isBusy(session) else { throw .server(status: 409, code: "session_busy", detail: "The session is working: stop it first.") }
            guard db.sessionRewinds.undoable.contains(session), body.checkpoint == Self.rewindUndoNumber else {
                throw .server(status: 409, code: "no_checkpoint", detail: "No copy of the files was kept.")
            }
            guard body.digest == Self.rewindUndoDigest else {
                throw .server(status: 409, code: "changed", detail: "The files changed since the list was shown.")
            }
            db.sessionRewinds.undoable.remove(session)
            return .json(ResultOut(restored: Self.demoRewindChanges.count, undo: nil))

        case ["fork"]:
            let body = try request.decode(ForkIn.self)
            _ = try rewindTarget(body.messageUUID, session: session)
            if summary.branch?.hasPrefix("pr/") == true {
                throw .server(
                    status: 409, code: "fork_untrusted",
                    detail: "This session works on code that may come from a fork: it cannot be forked.")
            }
            let place = body.place ?? "same"
            guard ["same", "worktree"].contains(place) else { throw .invalid(field: "where", detail: "where is same or worktree.") }
            if place == "worktree", body.branch.map(ForkBody.isPlainBranch) != true {
                throw .invalid(field: "branch", detail: "branch is a plain branch name (letters, digits, . _ / -).")
            }
            let text = (body.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw .invalid(field: "text", detail: "text is the new session's first message.") }
            try checkReady(summary.machine)
            let sessionID = newSessionID()
            let branch = place == "worktree" ? body.branch : summary.branch
            db.sessions.insert(
                SessionSummary(
                    id: sessionID, space: summary.space, kind: .interactive, machine: summary.machine, repo: summary.repo,
                    branch: branch, title: String(text.prefix(120)), lastPrompt: String(text.prefix(140)), entrypoint: "sdk-cli",
                    startedAt: db.clock.now, lastAt: db.clock.now, messages: 0, prompts: 0, open: true),
                at: 0)
            let command = newCommand(
                machine: summary.machine, kind: "start", sessionID: sessionID, repo: summary.repo, branch: branch, text: text,
                mode: nil, hours: nil)
            return .json(ForkOut(command: .init(sessionID: command.sessionID), forkedFrom: session), status: 201)

        default:
            throw .notFound
        }
    }

    /// A message of the session that a rewind can go back to: a prompt with an id this mock made,
    /// not the first one.
    private func rewindTarget(_ uuid: String, session: String) throws(APIError) -> (uuid: String, index: Int) {
        guard let index = Self.promptIndex(uuid, session: session),
            let message = promptMessages(session).first(where: { $0.index == index })
        else { throw .server(status: 404, code: "message_not_found", detail: "This message is not in the session's transcript.") }
        guard message.role == .user, message.kind == .prompt else {
            throw .server(status: 422, code: "not_a_prompt", detail: "Only a message you sent can be rewound to.")
        }
        guard let first = promptMessages(session).first, first.index != index else {
            throw .server(status: 409, code: "first_message", detail: "Nothing came before this message.")
        }
        return (uuid, index)
    }

    private func isBusy(_ session: String) -> Bool {
        db.sessionsRemote.commands.contains { $0.sessionID == session && $0.state.isActive }
    }

    private struct RewindIn: Decodable {
        var messageUUID: String
        var restoreFiles: Bool?
        var digest: String?
        var confirmed: Bool?
        enum CodingKeys: String, CodingKey {
            case digest, confirmed
            case messageUUID = "message_uuid"
            case restoreFiles = "restore_files"
        }
    }

    private struct UndoIn: Decodable {
        var checkpoint: Int
        var digest: String
        var confirmed: Bool?
    }

    private struct ForkIn: Decodable {
        var messageUUID: String
        var place: String?
        var branch: String?
        var text: String?
        enum CodingKeys: String, CodingKey {
            case branch, text
            case messageUUID = "message_uuid"
            case place = "where"
        }
    }

    private struct PreviewOut: Encodable {
        struct Checkpoint: Encodable {
            var n: Int
            var at: Int
        }
        var sessionID: String
        var messageUUID: String
        var busy: String?
        var files: String
        var checkpoint: Checkpoint?
        var changes: [RewindFileChange]
        var total: Int
        var digest: String?
        enum CodingKeys: String, CodingKey {
            case busy, files, checkpoint, changes, total, digest
            case sessionID = "session_id"
            case messageUUID = "message_uuid"
        }
        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(sessionID, forKey: .sessionID)
            try c.encode(messageUUID, forKey: .messageUUID)
            try c.encode(busy, forKey: .busy)
            try c.encode(files, forKey: .files)
            try c.encode(checkpoint, forKey: .checkpoint)
            try c.encode(changes, forKey: .changes)
            try c.encode(total, forKey: .total)
            try c.encode(digest, forKey: .digest)
        }
    }

    private struct UndoOut: Encodable {
        var n: Int
        var changes: [RewindFileChange]
        var total: Int
        var digest: String
    }

    private struct ResultOut: Encodable {
        var restored: Int
        var undo: UndoOut?
        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(restored, forKey: .restored)
            try c.encode(undo, forKey: .undo)
        }
        enum CodingKeys: String, CodingKey { case restored, undo }
    }

    private struct ForkOut: Encodable {
        struct Command: Encodable {
            var sessionID: String
            enum CodingKeys: String, CodingKey { case sessionID = "session_id" }
        }
        var command: Command
        var forkedFrom: String
        enum CodingKeys: String, CodingKey {
            case command
            case forkedFrom = "forked_from"
        }
    }
}
