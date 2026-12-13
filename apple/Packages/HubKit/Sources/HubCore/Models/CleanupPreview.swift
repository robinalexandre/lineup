import Foundation

// The worktree clean-up preview each runner reports (docs/hub-api.md §8.4, "Worktrees"): which
// worktrees the next pass removes and why the others are kept. Read leniently: a reason this app
// does not know is `other`, one bad worktree never costs the list the others, and a hub or runner
// that says nothing leaves `RemoteMachine.cleanup` empty.

public enum CleanupKeptReason: String, LenientEnum, CaseIterable {
    case uncommitted
    case ignoredFiles = "ignored_files"
    case unpushed
    case openSession = "open_session"
    case otherBranch = "other_branch"
    case locked
    /// The computer could not tell.
    case unknown
    case running
    case prOpen = "pr_open"
    case prUnknown = "pr_unknown"
    case noPR = "no_pr"
    case archiveFailed = "archive_failed"
    /// A reason a later hub adds.
    case other

    public static let unknownValue = CleanupKeptReason.other
}

public enum CleanupArchiveState: String, LenientEnum, CaseIterable {
    /// The folder's archive script runs before the removal.
    case pending
    case failed
    case timeout
    case other

    public static let unknownValue = CleanupArchiveState.other

    public var isFailure: Bool { self == .failed || self == .timeout }
}

public struct CleanupWorktree: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var repo: String
    public var branch: String
    public var willRemove: Bool
    /// Why it stays; `nil` when it goes, or when the hub gave no reason.
    public var keptReason: CleanupKeptReason?
    public var archive: CleanupArchiveState?
    public var sessions: [String]

    public init(
        id: String, repo: String, branch: String, willRemove: Bool = false, keptReason: CleanupKeptReason? = nil,
        archive: CleanupArchiveState? = nil, sessions: [String] = []
    ) {
        self.id = id
        self.repo = repo
        self.branch = branch
        self.willRemove = willRemove
        self.keptReason = keptReason
        self.archive = archive
        self.sessions = sessions
    }

    enum CodingKeys: String, CodingKey {
        case id, repo, branch, archive, sessions
        case willRemove = "remove"
        case keptReason = "kept"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        repo = (try? c.decodeIfPresent(String.self, forKey: .repo)) ?? ""
        branch = (try? c.decodeIfPresent(String.self, forKey: .branch)) ?? ""
        willRemove = (try? c.decodeIfPresent(Bool.self, forKey: .willRemove)) ?? false
        keptReason = try? c.decodeIfPresent(CleanupKeptReason.self, forKey: .keptReason)
        archive = try? c.decodeIfPresent(CleanupArchiveState.self, forKey: .archive)
        sessions = c.lossy(String.self, .sessions)
    }
}

public struct CleanupPreview: Codable, Hashable, Sendable {
    /// The computer's own switch (`session_remote.py cleanup on`); `nil` when it did not say.
    public var removal: ComputerSwitch?
    public var reportedAt: Date?
    public var worktrees: [CleanupWorktree]

    public init(removal: ComputerSwitch? = nil, reportedAt: Date? = nil, worktrees: [CleanupWorktree] = []) {
        self.removal = removal
        self.reportedAt = reportedAt
        self.worktrees = worktrees
    }

    enum CodingKeys: String, CodingKey {
        case removal, worktrees
        case reportedAt = "reported_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        removal = try? c.decodeIfPresent(ComputerSwitch.self, forKey: .removal)
        reportedAt = try? c.decodeIfPresent(Date.self, forKey: .reportedAt)
        worktrees = c.lossy(CleanupWorktree.self, .worktrees)
    }

    /// What the next pass removes.
    public var toRemove: [CleanupWorktree] { worktrees.filter(\.willRemove) }

    /// What stays.
    public var kept: [CleanupWorktree] { worktrees.filter { !$0.willRemove } }

    /// The computer's switch is off: nothing is removed, the list is a preview.
    public var isPreviewOnly: Bool { removal == .off }
}
