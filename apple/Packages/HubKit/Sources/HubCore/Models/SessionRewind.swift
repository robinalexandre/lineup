import Foundation

// Rewind to a message and fork a session (hub-api.md §8.25, feature `sessions_rewind`, runner 1.23).
// Every answer is read on the session's computer; the hub keeps nothing of a list.

/// Why a session cannot be touched now, as the computer says it.
public enum RewindBusy: String, LenientEnum, CaseIterable {
    /// A message is queued or running, or a turn is open.
    case running
    /// The session is open in a terminal.
    case openElsewhere = "open_elsewhere"
    /// A reason a later hub adds: treated as busy, never as free.
    case unknown

    public static let unknownValue = RewindBusy.unknown
}

/// Whether a list of files to put back is given.
public enum RewindFiles: String, LenientEnum, CaseIterable {
    /// A list, with the digest the confirmation carries.
    case ok
    /// No copy of the files was kept before this message.
    case noCopy = "none"
    /// The computer does not put files back (its own second switch).
    case off
    case unknown

    public static let unknownValue = RewindFiles.unknown
}

/// One file that putting the files back changes: written again, or removed.
public struct RewindFileChange: Codable, Hashable, Sendable, Identifiable {
    public enum Action: String, LenientEnum, CaseIterable {
        case restore
        case delete
        case unknown

        public static let unknownValue = Action.unknown
    }

    public var path: String
    public var action: Action

    public var id: String { path }

    public init(path: String, action: Action) {
        self.path = path
        self.action = action
    }

    enum CodingKeys: String, CodingKey { case path, action }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try c.decode(String.self, forKey: .path)
        guard !path.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .path, in: c, debugDescription: "path is empty")
        }
        action = (try? c.decodeIfPresent(Action.self, forKey: .action)) ?? .unknown
    }
}

/// `POST /sessions/{id}/rewind/preview`: what rewinding to a message would do now; nothing changes.
public struct RewindPreview: Decodable, Hashable, Sendable {
    public var sessionID: String
    public var messageUUID: String
    /// `nil` when the session can be touched.
    public var busy: RewindBusy?
    public var files: RewindFiles
    /// The copy of the files kept before the message (its number and when), if any.
    public var checkpointNumber: Int?
    /// The first changes, at most 300; `total` says how many there are.
    public var changes: [RewindFileChange]
    public var total: Int
    /// What the confirmation carries so the computer can check the list is the one shown.
    public var digest: String?

    public init(
        sessionID: String = "", messageUUID: String = "", busy: RewindBusy? = nil, files: RewindFiles = .noCopy,
        checkpointNumber: Int? = nil, changes: [RewindFileChange] = [], total: Int = 0, digest: String? = nil
    ) {
        self.sessionID = sessionID
        self.messageUUID = messageUUID
        self.busy = busy
        self.files = files
        self.checkpointNumber = checkpointNumber
        self.changes = changes
        self.total = total
        self.digest = digest
    }

    enum CodingKeys: String, CodingKey {
        case busy, files, checkpoint, changes, total, digest
        case sessionID = "session_id"
        case messageUUID = "message_uuid"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = (try? c.decodeIfPresent(String.self, forKey: .sessionID)) ?? ""
        messageUUID = (try? c.decodeIfPresent(String.self, forKey: .messageUUID)) ?? ""
        busy = try? c.decodeIfPresent(RewindBusy.self, forKey: .busy)
        files = (try? c.decodeIfPresent(RewindFiles.self, forKey: .files)) ?? RewindFiles.noCopy
        checkpointNumber = (try? c.decodeIfPresent(Checkpoint.self, forKey: .checkpoint))?.n
        changes = c.lossy(RewindFileChange.self, .changes)
        total = max(0, (try? c.decodeIfPresent(Int.self, forKey: .total)) ?? 0)
        digest = try? c.decodeIfPresent(String.self, forKey: .digest)
    }

    struct Checkpoint: Decodable, Hashable, Sendable {
        var n: Int?
    }

    /// A list to show and confirm: the computer gave one, with its digest, and something changes.
    public var hasList: Bool { files == .ok && digest != nil && total > 0 }

    /// Changes the list leaves out.
    public var hiddenCount: Int { max(0, total - changes.count) }
}

/// The way back from a restore: the copy of the files as they were just before it, and the list
/// putting them back would change.
public struct RewindUndo: Decodable, Hashable, Sendable {
    /// The checkpoint's number, what the undo names.
    public var n: Int
    public var changes: [RewindFileChange]
    public var total: Int
    public var digest: String?

    public init(n: Int, changes: [RewindFileChange] = [], total: Int = 0, digest: String? = nil) {
        self.n = n
        self.changes = changes
        self.total = total
        self.digest = digest
    }

    enum CodingKeys: String, CodingKey { case n, changes, total, digest }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        n = try c.decode(Int.self, forKey: .n)
        changes = c.lossy(RewindFileChange.self, .changes)
        total = max(0, (try? c.decodeIfPresent(Int.self, forKey: .total)) ?? 0)
        digest = try? c.decodeIfPresent(String.self, forKey: .digest)
    }

    public var hiddenCount: Int { max(0, total - changes.count) }
}

/// `POST /sessions/{id}/rewind` and `…/rewind/undo`: how many files were put back and, if any,
/// the undo.
public struct RewindResult: Decodable, Hashable, Sendable {
    public var restored: Int
    public var undo: RewindUndo?

    public init(restored: Int = 0, undo: RewindUndo? = nil) {
        self.restored = restored
        self.undo = undo
    }

    enum CodingKeys: String, CodingKey { case restored, undo }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        restored = max(0, (try? c.decodeIfPresent(Int.self, forKey: .restored)) ?? 0)
        undo = try? c.decodeIfPresent(RewindUndo.self, forKey: .undo)
    }
}

/// The body of `POST /sessions/{id}/rewind`. Putting files back is sent only with the digest of the
/// list the user saw and `confirmed: true`.
public struct RewindBody: Encodable, Hashable, Sendable {
    public var messageUUID: String
    public var restoreFiles: Bool
    public var digest: String?

    /// A rewind of the conversation alone.
    public init(messageUUID: String) {
        self.messageUUID = messageUUID
        self.restoreFiles = false
        self.digest = nil
    }

    /// A rewind that puts the files back, as the preview listed them.
    public init(messageUUID: String, restoringWith digest: String) {
        self.messageUUID = messageUUID
        self.restoreFiles = true
        self.digest = digest
    }

    enum CodingKeys: String, CodingKey {
        case digest, confirmed
        case messageUUID = "message_uuid"
        case restoreFiles = "restore_files"
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(messageUUID, forKey: .messageUUID)
        guard restoreFiles, let digest else { return }
        try c.encode(true, forKey: .restoreFiles)
        try c.encode(digest, forKey: .digest)
        try c.encode(true, forKey: .confirmed)
    }
}

/// The body of `POST /sessions/{id}/rewind/undo`.
public struct RewindUndoBody: Encodable, Hashable, Sendable {
    public var checkpoint: Int
    public var digest: String

    public init(checkpoint: Int, digest: String) {
        self.checkpoint = checkpoint
        self.digest = digest
    }

    enum CodingKeys: String, CodingKey { case checkpoint, digest, confirmed }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(checkpoint, forKey: .checkpoint)
        try c.encode(digest, forKey: .digest)
        try c.encode(true, forKey: .confirmed)
    }
}

/// Where a fork's new session works.
public enum ForkPlace: String, Codable, Hashable, Sendable, CaseIterable {
    case same
    case worktree
}

/// The body of `POST /sessions/{id}/fork`.
public struct ForkBody: Encodable, Hashable, Sendable {
    /// The longest branch name the app sends; the hub refuses a name that is not plain.
    public static let maxBranch = 200

    public var messageUUID: String
    public var place: ForkPlace
    public var branch: String?
    public var text: String

    public init(messageUUID: String, place: ForkPlace, branch: String? = nil, text: String) {
        self.messageUUID = messageUUID
        self.place = place
        self.branch = place == .worktree ? branch : nil
        self.text = text
    }

    enum CodingKeys: String, CodingKey {
        case branch, text
        case messageUUID = "message_uuid"
        case place = "where"
    }

    /// A branch name the hub takes: letters, digits, `. _ / -`, no `..` or `//`, no part that starts
    /// with a dot or ends in `.lock`, not ending in `/`.
    public static func isPlainBranch(_ name: String) -> Bool {
        guard (1...maxBranch).contains(name.count), name.first?.isLetter == true || name.first?.isNumber == true,
            name.unicodeScalars.allSatisfy({ $0.isASCII }),
            !name.contains(".."), !name.contains("//"), !name.hasSuffix("/")
        else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._/-")
        guard name.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        return !name.split(separator: "/", omittingEmptySubsequences: false)
            .contains { $0.isEmpty || $0.hasPrefix(".") || $0.hasSuffix(".lock") }
    }

    /// Whether the sheet may send it: a first message, and a branch for a new worktree.
    public var isSendable: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (place == .same || branch.map(Self.isPlainBranch) == true)
    }
}

/// `POST /sessions/{id}/fork`: the new session's start.
public struct ForkAnswer: Decodable, Hashable, Sendable {
    public var sessionID: String
    public var forkedFrom: String

    public init(sessionID: String, forkedFrom: String) {
        self.sessionID = sessionID
        self.forkedFrom = forkedFrom
    }

    enum CodingKeys: String, CodingKey {
        case command
        case forkedFrom = "forked_from"
    }

    struct Command: Decodable {
        var sessionID: String?
        enum CodingKeys: String, CodingKey { case sessionID = "session_id" }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = (try? c.decodeIfPresent(Command.self, forKey: .command))?.sessionID ?? ""
        forkedFrom = (try? c.decodeIfPresent(String.self, forKey: .forkedFrom)) ?? ""
    }
}

/// What the app can do with "Rewind to here" and "Fork from here" on one session.
public enum RewindAccess: Hashable, Sendable {
    /// Both work.
    case enabled
    /// Shown off, with why.
    case unsupportedAgent(String)
    case runnerTooOld

    public var isEnabled: Bool { self == .enabled }

    /// From what the session's agent reports on its computer: `rewind` is false for another agent than
    /// Claude Code and for a runner older than 1.23.
    public static func of(agent: String, supports: AgentSupports) -> RewindAccess {
        if supports.rewind { return .enabled }
        return agent == MachineAgent.claude ? .runnerTooOld : .unsupportedAgent(agent)
    }
}
