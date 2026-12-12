import Foundation

extension DiffSide {
    /// The side a line is numbered on: a removed line on the old side, any other on the new.
    public init(_ kind: DiffLine.Kind) {
        self = kind == .removed ? .left : .right
    }

    /// A line's number on this side.
    public func number(of line: DiffLine) -> Int? {
        switch self {
        case .right: line.kind == .removed ? nil : line.new
        case .left: line.kind == .added ? nil : line.old
        }
    }
}

/// A review note the user pinned on lines of a GitHub PR's diff (hub-api.md §7.6, feature
/// `dev_pr_notes`). Read leniently: a missing field takes its default, an unknown side reads as
/// the new lines.
public struct PullRequestNote: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// Where it sits now (the new path when the file was renamed).
    public var path: String
    public var side: DiffSide
    /// On `side`, at the list's head; the last place found when `outdated`.
    public var startLine: Int
    public var endLine: Int
    /// The user's own words.
    public var text: String
    /// The lines it was written on, with their marks, as they were then.
    public var code: [String]
    /// The head commit it was written at.
    public var head: String
    public var writtenPath: String?
    public var writtenStartLine: Int?
    /// Its lines are no longer in the diff at the list's head.
    public var outdated: Bool
    public var resolved: Bool
    public var resolvedAt: Date?
    /// When it last went to a session, and how often.
    public var sentAt: Date?
    public var sentCount: Int
    public var createdAt: Date?
    public var updatedAt: Date?

    public init(
        id: String, path: String, side: DiffSide = .right, startLine: Int, endLine: Int? = nil, text: String,
        code: [String] = [], head: String = "", writtenPath: String? = nil, writtenStartLine: Int? = nil,
        outdated: Bool = false, resolved: Bool = false, resolvedAt: Date? = nil, sentAt: Date? = nil, sentCount: Int = 0,
        createdAt: Date? = nil, updatedAt: Date? = nil
    ) {
        self.id = id
        self.path = path
        self.side = side
        self.startLine = startLine
        self.endLine = max(endLine ?? startLine, startLine)
        self.text = text
        self.code = code
        self.head = head
        self.writtenPath = writtenPath
        self.writtenStartLine = writtenStartLine
        self.outdated = outdated
        self.resolved = resolved
        self.resolvedAt = resolvedAt
        self.sentAt = sentAt
        self.sentCount = sentCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, path, side, text, code, head, outdated, resolved
        case startLine = "start_line"
        case endLine = "end_line"
        case writtenPath = "written_path"
        case writtenStartLine = "written_start_line"
        case resolvedAt = "resolved_at"
        case sentAt = "sent_at"
        case sentCount = "sent_count"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        path = try values.decode(String.self, forKey: .path)
        let rawSide = (try? values.decodeIfPresent(String.self, forKey: .side)) ?? nil
        side = rawSide.flatMap(DiffSide.init(rawValue:)) ?? .right
        startLine = (try? values.decodeIfPresent(Int.self, forKey: .startLine)) ?? 0
        endLine = max((try? values.decodeIfPresent(Int.self, forKey: .endLine)) ?? startLine, startLine)
        text = (try? values.decodeIfPresent(String.self, forKey: .text)) ?? ""
        code = ((try? values.decodeIfPresent([Lenient<String>].self, forKey: .code)) ?? []).compactMap(\.value)
        head = (try? values.decodeIfPresent(String.self, forKey: .head)) ?? ""
        writtenPath = try? values.decodeIfPresent(String.self, forKey: .writtenPath)
        writtenStartLine = try? values.decodeIfPresent(Int.self, forKey: .writtenStartLine)
        outdated = (try? values.decodeIfPresent(Bool.self, forKey: .outdated)) ?? false
        resolvedAt = try? values.decodeIfPresent(Date.self, forKey: .resolvedAt)
        resolved = (try? values.decodeIfPresent(Bool.self, forKey: .resolved)) ?? (resolvedAt != nil)
        sentAt = try? values.decodeIfPresent(Date.self, forKey: .sentAt)
        sentCount = (try? values.decodeIfPresent(Int.self, forKey: .sentCount)) ?? 0
        createdAt = try? values.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try? values.decodeIfPresent(Date.self, forKey: .updatedAt)
    }

    public var lineRange: ClosedRange<Int> { startLine...max(endLine, startLine) }

    /// The short commit it was written at.
    public var shortHead: String { String(head.prefix(7)) }

    /// It goes with the next send.
    public var isWaiting: Bool { !resolved }
}

/// `GET /dev/prs/{id}/notes`: a PR's notes, placed on its files at `head` (nil when the files
/// could not be read: each note stays where it was last found).
public struct PullRequestNotes: Codable, Hashable, Sendable {
    public var notes: [PullRequestNote]
    public var head: String?
    public var unresolved: Int

    public init(notes: [PullRequestNote] = [], head: String? = nil, unresolved: Int? = nil) {
        self.notes = notes
        self.head = head
        self.unresolved = unresolved ?? notes.filter(\.isWaiting).count
    }

    enum CodingKeys: String, CodingKey {
        case notes, head, unresolved
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        notes = ((try? values.decodeIfPresent([Lenient<PullRequestNote>].self, forKey: .notes)) ?? []).compactMap(\.value)
        head = (try? values.decodeIfPresent(String.self, forKey: .head))?.flatMap { $0.isEmpty ? nil : $0 }
        unresolved = (try? values.decodeIfPresent(Int.self, forKey: .unresolved)) ?? notes.filter(\.isWaiting).count
    }

    /// The notes to send: every unresolved one.
    public var waiting: [PullRequestNote] { notes.filter(\.isWaiting) }
    public var resolvedCount: Int { notes.count - notes.filter(\.isWaiting).count }

    /// The files the waiting notes are on.
    public var waitingFiles: Int { Set(waiting.map(\.path)).count }

    public func note(_ id: String) -> PullRequestNote? { notes.first { $0.id == id } }

    /// The list with one note replaced (or added at the end), its count kept in step.
    public func replacing(_ note: PullRequestNote) -> PullRequestNotes {
        var copy = self
        if let index = copy.notes.firstIndex(where: { $0.id == note.id }) {
            copy.notes[index] = note
        } else {
            copy.notes.append(note)
        }
        copy.unresolved = copy.notes.filter(\.isWaiting).count
        return copy
    }

    public func removing(_ id: String) -> PullRequestNotes {
        var copy = self
        copy.notes.removeAll { $0.id == id }
        copy.unresolved = copy.notes.filter(\.isWaiting).count
        return copy
    }

    /// The notes placed on a hunk of `file` at `head`, each under the last line of its range,
    /// keyed by that line's id in the hunk; the others are off the diff.
    public func placed(in file: PullRequestFile, hunk: DiffHunk) -> [Int: [PullRequestNote]] {
        var result: [Int: [PullRequestNote]] = [:]
        let lines = hunk.numberedLines
        for note in notes where !note.outdated && note.path == file.path {
            guard let last = lines.last(where: { $0.kind != .note && note.side.number(of: $0) == note.endLine }),
                  lines.contains(where: { $0.kind != .note && note.side.number(of: $0) == note.startLine })
            else { continue }
            result[last.id, default: []].append(note)
        }
        return result
    }

    /// The notes no hunk of `files` shows: outdated, or on lines or a file not listed.
    public func offDiff(_ files: PullRequestFiles) -> [PullRequestNote] {
        var shown = Set<String>()
        for file in files.files where notes.contains(where: { $0.path == file.path }) {
            for hunk in file.hunks {
                for placed in placed(in: file, hunk: hunk).values { shown.formUnion(placed.map(\.id)) }
            }
        }
        return notes.filter { !shown.contains($0.id) }
    }
}

/// `POST /dev/prs/{id}/notes`: a note on lines of the files the app showed, at `head`.
public struct NewPullRequestNote: Codable, Hashable, Sendable {
    public var path: String
    public var side: DiffSide
    public var startLine: Int
    public var endLine: Int
    public var head: String
    public var text: String

    public init(path: String, side: DiffSide, startLine: Int, endLine: Int, head: String, text: String) {
        self.path = path
        self.side = side
        self.startLine = startLine
        self.endLine = endLine
        self.head = head
        self.text = text
    }

    enum CodingKeys: String, CodingKey {
        case path, side, head, text
        case startLine = "start_line"
        case endLine = "end_line"
    }
}

/// `PUT /dev/prs/{id}/notes/{note_id}`: what changes, the rest stays.
public struct PullRequestNoteEdit: Codable, Hashable, Sendable {
    public var text: String?
    public var resolved: Bool?

    public init(text: String? = nil, resolved: Bool? = nil) {
        self.text = text
        self.resolved = resolved
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(text, forKey: .text)
        try values.encodeIfPresent(resolved, forKey: .resolved)
    }
}

/// `POST /dev/prs/{id}/notes/sent`: the notes a message the user sent held.
public struct PullRequestNotesSent: Codable, Hashable, Sendable {
    public var ids: [String]

    public init(ids: [String]) {
        self.ids = ids
    }
}

/// The answer of a note added or changed.
public struct PullRequestNoteResponse: Codable, Hashable, Sendable {
    public var note: PullRequestNote

    public init(note: PullRequestNote) {
        self.note = note
    }
}

public enum PullRequestNoteLimits {
    /// The longest note, counted as the hub counts: in Unicode scalars.
    public static let text = 2_000
    /// The most lines one note covers.
    public static let lines = 40

    public static func clip(_ text: String) -> String {
        guard text.unicodeScalars.count > self.text else { return text }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.prefix(self.text))
        return String(scalars)
    }
}
