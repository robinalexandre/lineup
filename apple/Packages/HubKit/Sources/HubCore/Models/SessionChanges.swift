import Foundation

/// An image file's two sides, for a file git sees as binary (hub-api.md §8.11): base64 of at
/// most 300 KB each, `nil` for the side it does not exist on.
public struct DiffImage: Codable, Hashable, Sendable {
    /// `image/png`, `image/jpeg`, `image/gif` or `image/webp`.
    public var type: String
    public var before: String?
    public var after: String?

    public init(type: String, before: String? = nil, after: String? = nil) {
        self.type = type
        self.before = before
        self.after = after
    }

    enum CodingKeys: String, CodingKey {
        case type, before, after
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? values.decodeIfPresent(String.self, forKey: .type)) ?? ""
        before = (try? values.decodeIfPresent(String.self, forKey: .before))?.flatMap { $0.isEmpty ? nil : $0 }
        after = (try? values.decodeIfPresent(String.self, forKey: .after))?.flatMap { $0.isEmpty ? nil : $0 }
    }

    public var beforeData: Data? { before.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) } }
    public var afterData: Data? { after.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) } }
}

/// Which of a session's two lists a file or a note is in.
public enum ChangeListKind: String, Codable, Hashable, Sendable, CaseIterable {
    case uncommitted, committed

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = Self(rawValue: raw) ?? .uncommitted
    }
}

/// One list of a session's changes: the files in §7.1's shape, an image file with its two sides.
public struct ChangeList: Codable, Hashable, Sendable {
    public var additions: Int
    public var deletions: Int
    /// Also the files left out of `files`.
    public var changedFiles: Int
    /// More files or lines changed than are listed.
    public var truncated: Bool
    public var files: [PullRequestFile]

    public init(additions: Int? = nil, deletions: Int? = nil, changedFiles: Int? = nil, truncated: Bool = false, files: [PullRequestFile] = []) {
        self.additions = additions ?? files.reduce(0) { $0 + $1.additions }
        self.deletions = deletions ?? files.reduce(0) { $0 + $1.deletions }
        self.changedFiles = changedFiles ?? files.count
        self.truncated = truncated
        self.files = files
    }

    enum CodingKeys: String, CodingKey {
        case additions, deletions, truncated, files
        case changedFiles = "changed_files"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        files = ((try? values.decodeIfPresent([Lenient<PullRequestFile>].self, forKey: .files)) ?? []).compactMap(\.value)
        additions = (try? values.decodeIfPresent(Int.self, forKey: .additions)) ?? files.reduce(0) { $0 + $1.additions }
        deletions = (try? values.decodeIfPresent(Int.self, forKey: .deletions)) ?? files.reduce(0) { $0 + $1.deletions }
        changedFiles = (try? values.decodeIfPresent(Int.self, forKey: .changedFiles)) ?? files.count
        truncated = (try? values.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
    }

    public var isEmpty: Bool { files.isEmpty && changedFiles == 0 }

    public func file(_ path: String) -> PullRequestFile? { files.first { $0.path == path } }

    /// The list as §7.1's files, for the code that places notes on them.
    public var asFiles: PullRequestFiles {
        PullRequestFiles(changedFiles: changedFiles, truncated: truncated, files: files)
    }
}

/// `GET /sessions/{id}/changes`'s `changes`: what a session changed in its folder, as its
/// computer's runner last read it (hub-api.md §8.11, feature `sessions_changes`).
public struct SessionChanges: Codable, Hashable, Sendable {
    /// A digest of the rest: a note names the changes it was written on.
    public var id: String
    /// The commit the changes count from.
    public var base: String?
    /// `start` (the commit the worktree was made from), a branch the merge base was taken
    /// with, or `nil` when none was found and `committed` is empty.
    public var baseRef: String?
    public var head: String
    public var branch: String?
    public var reportedAt: Date?
    public var committed: ChangeList
    public var uncommitted: ChangeList

    public init(
        id: String, base: String? = nil, baseRef: String? = nil, head: String = "", branch: String? = nil, reportedAt: Date? = nil,
        committed: ChangeList = ChangeList(), uncommitted: ChangeList = ChangeList()
    ) {
        self.id = id
        self.base = base
        self.baseRef = baseRef
        self.head = head
        self.branch = branch
        self.reportedAt = reportedAt
        self.committed = committed
        self.uncommitted = uncommitted
    }

    enum CodingKeys: String, CodingKey {
        case id, base, head, branch, committed, uncommitted
        case baseRef = "base_ref"
        case reportedAt = "reported_at"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        base = (try? values.decodeIfPresent(String.self, forKey: .base))?.flatMap { $0.isEmpty ? nil : $0 }
        baseRef = (try? values.decodeIfPresent(String.self, forKey: .baseRef))?.flatMap { $0.isEmpty ? nil : $0 }
        head = (try? values.decodeIfPresent(String.self, forKey: .head)) ?? ""
        branch = (try? values.decodeIfPresent(String.self, forKey: .branch))?.flatMap { $0.isEmpty ? nil : $0 }
        reportedAt = try? values.decodeIfPresent(Date.self, forKey: .reportedAt)
        committed = (try? values.decodeIfPresent(ChangeList.self, forKey: .committed)) ?? ChangeList()
        uncommitted = (try? values.decodeIfPresent(ChangeList.self, forKey: .uncommitted)) ?? ChangeList()
    }

    public var shortHead: String { String(head.prefix(7)) }

    /// Counted since the commit the worktree was made from.
    public var countsFromStart: Bool { baseRef == "start" }

    public func list(_ kind: ChangeListKind) -> ChangeList {
        switch kind {
        case .committed: committed
        case .uncommitted: uncommitted
        }
    }

    public var isEmpty: Bool { committed.isEmpty && uncommitted.isEmpty }

    /// The list a file is in, uncommitted first: what the session is still changing.
    public func kind(of path: String) -> ChangeListKind? {
        if uncommitted.file(path) != nil { return .uncommitted }
        if committed.file(path) != nil { return .committed }
        return nil
    }
}

/// The app's request that the runner read the changes again.
public struct ChangeRequest: Codable, Hashable, Sendable, Identifiable {
    public enum State: String, LenientEnum {
        case queued, sent, done, failed, expired, unknown

        public static let unknownValue = State.unknown
    }

    public var id: String
    public var state: State
    /// Why it failed, in the runner's words.
    public var detail: String?
    public var createdAt: Date?

    public init(id: String, state: State, detail: String? = nil, createdAt: Date? = nil) {
        self.id = id
        self.state = state
        self.detail = detail
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, state, detail
        case createdAt = "created_at"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? values.decodeIfPresent(String.self, forKey: .id)) ?? ""
        state = (try? values.decodeIfPresent(State.self, forKey: .state)) ?? .unknown
        detail = (try? values.decodeIfPresent(String.self, forKey: .detail))?.flatMap { $0.isEmpty ? nil : $0 }
        createdAt = try? values.decodeIfPresent(Date.self, forKey: .createdAt)
    }

    /// Still on its way to the runner or back.
    public var isPending: Bool { state == .queued || state == .sent }
    public var isRefused: Bool { state == .failed || state == .expired }
}

/// Whether the session's computer can read its changes now.
public enum ChangeRunner: String, LenientEnum {
    case ready
    /// The runner is older than 1.10: the computer needs an update.
    case needsUpdate = "needs_update"
    case offline
    case none
    case unknown

    public static let unknownValue = ChangeRunner.unknown
}

/// A note on a session's changes: a PR's note (§7.6) and the list it is in. Its `head` is the
/// changes id it was written on.
public struct ChangeNote: Codable, Hashable, Sendable, Identifiable {
    public var note: PullRequestNote
    public var list: ChangeListKind

    public var id: String { note.id }

    public init(_ note: PullRequestNote, list: ChangeListKind) {
        self.note = note
        self.list = list
    }

    enum CodingKeys: String, CodingKey {
        case list
    }

    public init(from decoder: Decoder) throws {
        note = try PullRequestNote(from: decoder)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        list = (try? values.decodeIfPresent(ChangeListKind.self, forKey: .list)) ?? .uncommitted
    }

    public func encode(to encoder: Encoder) throws {
        try note.encode(to: encoder)
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(list, forKey: .list)
    }
}

/// `GET /sessions/{id}/changes`, and the answer of a refresh.
public struct SessionChangesAnswer: Codable, Hashable, Sendable {
    /// The latest the runner sent; `nil` before the first.
    public var changes: SessionChanges?
    public var request: ChangeRequest?
    public var runner: ChangeRunner
    public var notes: [ChangeNote]
    public var unresolved: Int

    public init(
        changes: SessionChanges? = nil, request: ChangeRequest? = nil, runner: ChangeRunner = .none, notes: [ChangeNote] = [],
        unresolved: Int? = nil
    ) {
        self.changes = changes
        self.request = request
        self.runner = runner
        self.notes = notes
        self.unresolved = unresolved ?? notes.filter(\.note.isWaiting).count
    }

    enum CodingKeys: String, CodingKey {
        case changes, request, runner, notes, unresolved
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        changes = try? values.decodeIfPresent(SessionChanges.self, forKey: .changes)
        request = try? values.decodeIfPresent(ChangeRequest.self, forKey: .request)
        runner = (try? values.decodeIfPresent(ChangeRunner.self, forKey: .runner)) ?? .unknown
        notes = ((try? values.decodeIfPresent([Lenient<ChangeNote>].self, forKey: .notes)) ?? []).compactMap(\.value)
        unresolved = (try? values.decodeIfPresent(Int.self, forKey: .unresolved)) ?? notes.filter(\.note.isWaiting).count
    }

    /// One list's notes, in the shape the files' note code places.
    public func notes(in list: ChangeListKind) -> PullRequestNotes {
        PullRequestNotes(notes: notes.filter { $0.list == list }.map(\.note))
    }

    /// Every note, to count and send.
    public var allNotes: PullRequestNotes { PullRequestNotes(notes: notes.map(\.note), unresolved: unresolved) }

    public func note(_ id: String) -> ChangeNote? { notes.first { $0.id == id } }

    /// The answer with one note replaced (or added at the end), its count kept in step.
    public func replacing(_ note: ChangeNote) -> SessionChangesAnswer {
        var copy = self
        if let index = copy.notes.firstIndex(where: { $0.id == note.id }) {
            copy.notes[index] = note
        } else {
            copy.notes.append(note)
        }
        copy.unresolved = copy.notes.filter(\.note.isWaiting).count
        return copy
    }

    public func removing(_ id: String) -> SessionChangesAnswer {
        var copy = self
        copy.notes.removeAll { $0.id == id }
        copy.unresolved = copy.notes.filter(\.note.isWaiting).count
        return copy
    }
}

/// `POST /sessions/{id}/changes/refresh`: how long the hub waits for the runner, 0 to 20 s.
public struct ChangesRefresh: Codable, Hashable, Sendable {
    public var wait: Int?

    public init(wait: Int? = nil) {
        self.wait = wait.map { min(max($0, 0), 20) }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(wait, forKey: .wait)
    }
}

/// `POST /sessions/{id}/changes/notes`: a note on lines of a list's file, on the changes the
/// app showed.
public struct NewChangeNote: Codable, Hashable, Sendable {
    public var list: ChangeListKind
    public var path: String
    public var side: DiffSide
    public var startLine: Int
    public var endLine: Int
    /// The changes id the lines were read on.
    public var changes: String
    public var text: String

    public init(list: ChangeListKind, path: String, side: DiffSide, startLine: Int, endLine: Int, changes: String, text: String) {
        self.list = list
        self.path = path
        self.side = side
        self.startLine = startLine
        self.endLine = endLine
        self.changes = changes
        self.text = text
    }

    enum CodingKeys: String, CodingKey {
        case list, path, side, changes, text
        case startLine = "start_line"
        case endLine = "end_line"
    }
}

public struct ChangeNoteResponse: Codable, Hashable, Sendable {
    public var note: ChangeNote

    public init(note: ChangeNote) {
        self.note = note
    }
}

/// `POST /sessions/{id}/changes/notes/draft`: the one message "Envoyer les notes…" shows, and
/// whether this device may send it.
public struct ChangeNotesDraft: Codable, Hashable, Sendable {
    public var sessionID: String
    public var text: String
    /// The notes it holds, told to the hub once sent.
    public var notes: [String]
    public var canSend: Bool
    public var refusal: String?

    public init(sessionID: String, text: String, notes: [String], canSend: Bool, refusal: String? = nil) {
        self.sessionID = sessionID
        self.text = text
        self.notes = notes
        self.canSend = canSend
        self.refusal = refusal
    }

    enum CodingKeys: String, CodingKey {
        case text, notes, refusal
        case sessionID = "session_id"
        case canSend = "can_send"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = (try? values.decodeIfPresent(String.self, forKey: .sessionID)) ?? ""
        text = (try? values.decodeIfPresent(String.self, forKey: .text)) ?? ""
        notes = ((try? values.decodeIfPresent([Lenient<String>].self, forKey: .notes)) ?? []).compactMap(\.value)
        canSend = (try? values.decodeIfPresent(Bool.self, forKey: .canSend)) ?? false
        refusal = (try? values.decodeIfPresent(String.self, forKey: .refusal))?.flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// `POST /sessions/{id}/changes/notes/sent`'s answer.
public struct ChangeNotesSentAnswer: Codable, Hashable, Sendable {
    public var notes: [ChangeNote]
    public var unresolved: Int

    public init(notes: [ChangeNote] = [], unresolved: Int? = nil) {
        self.notes = notes
        self.unresolved = unresolved ?? notes.filter(\.note.isWaiting).count
    }

    enum CodingKeys: String, CodingKey {
        case notes, unresolved
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        notes = ((try? values.decodeIfPresent([Lenient<ChangeNote>].self, forKey: .notes)) ?? []).compactMap(\.value)
        unresolved = (try? values.decodeIfPresent(Int.self, forKey: .unresolved)) ?? notes.filter(\.note.isWaiting).count
    }
}

/// The files a turn of a transcript wrote, read from its Edit, Write, MultiEdit and
/// NotebookEdit tool calls (their label is the file's path).
public enum TurnEdits {
    public static let editingTools: Set<String> = ["Edit", "Write", "MultiEdit", "NotebookEdit"]

    /// For each turn marker, the files written since the turn before it, in the order first
    /// written. A turn that wrote nothing is left out.
    public static func files(in messages: [Message]) -> [Int: [String]] {
        var result: [Int: [String]] = [:]
        var current: [String] = []
        for message in messages {
            if message.kind == .turn {
                if !current.isEmpty { result[message.index] = current }
                current = []
                continue
            }
            guard message.kind == .tools else { continue }
            for tool in message.tools ?? [] where tool.agent == nil {
                guard let name = tool.name, editingTools.contains(name),
                      let path = tool.label?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty,
                      !current.contains(path)
                else { continue }
                current.append(path)
            }
        }
        return result
    }
}
