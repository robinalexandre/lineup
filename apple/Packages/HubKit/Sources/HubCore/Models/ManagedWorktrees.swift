import Foundation

// A computer's worktrees managed from the app (docs/hub-api.md §8.13, feature
// `sessions_worktrees`, runner 1.14): the list with size and git state, Remove now, and the
// branches the runner kept with Delete branch. Read leniently: a value this app does not know
// is `other`, one bad worktree never costs the list the others.

public enum WorktreesRunnerState: String, LenientEnum, CaseIterable {
    case ready
    case needsUpdate = "needs_update"
    case offline
    /// No runner is paired on that computer.
    case none
    case other

    public static let unknownValue = WorktreesRunnerState.other
}

public enum WorktreeLocalState: String, LenientEnum, CaseIterable {
    /// Nothing would be lost.
    case clean
    case uncommitted
    case ignoredFiles = "ignored_files"
    case unpushed
    case openSession = "open_session"
    case otherBranch = "other_branch"
    case locked
    case unknown
    case other

    public static let unknownValue = WorktreeLocalState.other

    /// A session works in it, it is locked or on another branch: the runner never removes it.
    public var blocksRemoval: Bool {
        switch self {
        case .openSession, .otherBranch, .locked, .unknown, .other: true
        case .clean, .uncommitted, .ignoredFiles, .unpushed: false
        }
    }
}

public enum WorktreeRequestState: String, LenientEnum, CaseIterable {
    case queued
    case sent
    case done
    case failed
    case refused
    case expired
    case other

    public static let unknownValue = WorktreeRequestState.other

    public var isWaiting: Bool { self == .queued || self == .sent }

    public var isFailure: Bool { self == .failed || self == .refused || self == .expired }
}

/// What a removal would lose, as the runner counted it.
public struct WorktreeLost: Codable, Hashable, Sendable {
    public var uncommitted: Int
    public var unpushed: Int
    public var ignoredFiles: Int

    public init(uncommitted: Int = 0, unpushed: Int = 0, ignoredFiles: Int = 0) {
        self.uncommitted = uncommitted
        self.unpushed = unpushed
        self.ignoredFiles = ignoredFiles
    }

    enum CodingKeys: String, CodingKey {
        case uncommitted, unpushed
        case ignoredFiles = "ignored_files"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uncommitted = (try? c.decodeIfPresent(Int.self, forKey: .uncommitted)) ?? 0
        unpushed = (try? c.decodeIfPresent(Int.self, forKey: .unpushed)) ?? 0
        ignoredFiles = (try? c.decodeIfPresent(Int.self, forKey: .ignoredFiles)) ?? 0
    }

    public var isEmpty: Bool { uncommitted == 0 && unpushed == 0 && ignoredFiles == 0 }
}

public struct ManagedWorktree: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var repo: String
    public var branch: String
    public var sessions: [String]
    public var sizeBytes: Int?
    /// `false` when the size walk stopped at its time limit: the size is a lower bound.
    public var sizeComplete: Bool
    public var lastActivity: Date?
    public var local: WorktreeLocalState
    public var lost: WorktreeLost

    public init(
        id: String, repo: String, branch: String, sessions: [String] = [], sizeBytes: Int? = nil, sizeComplete: Bool = true,
        lastActivity: Date? = nil, local: WorktreeLocalState = .clean, lost: WorktreeLost = WorktreeLost()
    ) {
        self.id = id
        self.repo = repo
        self.branch = branch
        self.sessions = sessions
        self.sizeBytes = sizeBytes
        self.sizeComplete = sizeComplete
        self.lastActivity = lastActivity
        self.local = local
        self.lost = lost
    }

    enum CodingKeys: String, CodingKey {
        case id, repo, branch, sessions, local, uncommitted, unpushed
        case sizeBytes = "size_bytes"
        case sizeComplete = "size_complete"
        case lastActivity = "last_activity"
        case ignoredFiles = "ignored_files"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        repo = (try? c.decodeIfPresent(String.self, forKey: .repo)) ?? ""
        branch = (try? c.decodeIfPresent(String.self, forKey: .branch)) ?? ""
        sessions = c.lossy(String.self, .sessions)
        sizeBytes = try? c.decodeIfPresent(Int.self, forKey: .sizeBytes)
        sizeComplete = (try? c.decodeIfPresent(Bool.self, forKey: .sizeComplete)) ?? false
        lastActivity = try? c.decodeIfPresent(Date.self, forKey: .lastActivity)
        local = (try? c.decodeIfPresent(WorktreeLocalState.self, forKey: .local)) ?? .unknown
        lost = WorktreeLost(
            uncommitted: (try? c.decodeIfPresent(Int.self, forKey: .uncommitted)) ?? 0,
            unpushed: (try? c.decodeIfPresent(Int.self, forKey: .unpushed)) ?? 0,
            ignoredFiles: (try? c.decodeIfPresent(Int.self, forKey: .ignoredFiles)) ?? 0)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(repo, forKey: .repo)
        try c.encode(branch, forKey: .branch)
        try c.encode(sessions, forKey: .sessions)
        try c.encodeIfPresent(sizeBytes, forKey: .sizeBytes)
        try c.encode(sizeComplete, forKey: .sizeComplete)
        try c.encodeIfPresent(lastActivity, forKey: .lastActivity)
        try c.encode(local, forKey: .local)
        try c.encode(lost.uncommitted, forKey: .uncommitted)
        try c.encode(lost.unpushed, forKey: .unpushed)
        try c.encode(lost.ignoredFiles, forKey: .ignoredFiles)
    }
}

/// A branch the runner made and kept when it removed the worktree: commits no remote has.
public struct KeptBranch: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var repo: String
    public var branch: String
    public var commits: Int

    public init(id: String, repo: String, branch: String, commits: Int) {
        self.id = id
        self.repo = repo
        self.branch = branch
        self.commits = commits
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        repo = (try? c.decodeIfPresent(String.self, forKey: .repo)) ?? ""
        branch = (try? c.decodeIfPresent(String.self, forKey: .branch)) ?? ""
        commits = (try? c.decodeIfPresent(Int.self, forKey: .commits)) ?? 0
    }

    enum CodingKeys: String, CodingKey { case id, repo, branch, commits }
}

public struct WorktreeRequest: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// `list`, `remove` or `delete_branch`; a later hub may add more.
    public var kind: String
    public var target: String?
    public var state: WorktreeRequestState
    /// The runner's reason when it refused or failed (`needs_force`, `archive_failed`, …).
    public var code: String?
    public var freedBytes: Int?
    public var lost: WorktreeLost?
    public var createdAt: Date?

    public init(
        id: String, kind: String, target: String? = nil, state: WorktreeRequestState, code: String? = nil, freedBytes: Int? = nil,
        lost: WorktreeLost? = nil, createdAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.target = target
        self.state = state
        self.code = code
        self.freedBytes = freedBytes
        self.lost = lost
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, target, state, code, lost
        case freedBytes = "freed_bytes"
        case createdAt = "created_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "list"
        target = try? c.decodeIfPresent(String.self, forKey: .target)
        state = (try? c.decodeIfPresent(WorktreeRequestState.self, forKey: .state)) ?? .other
        code = try? c.decodeIfPresent(String.self, forKey: .code)
        freedBytes = try? c.decodeIfPresent(Int.self, forKey: .freedBytes)
        lost = try? c.decodeIfPresent(WorktreeLost.self, forKey: .lost)
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
    }
}

public struct ManagedWorktrees: Codable, Hashable, Sendable {
    public var machine: String
    public var runner: WorktreesRunnerState
    /// The computer's own switch for removal from the app (`session_remote.py manage`); `nil`
    /// until its runner said it.
    public var manage: ComputerSwitch?
    public var reportedAt: Date?
    public var worktrees: [ManagedWorktree]
    public var branches: [KeptBranch]
    public var requests: [WorktreeRequest]

    public init(
        machine: String, runner: WorktreesRunnerState = .ready, manage: ComputerSwitch? = .on, reportedAt: Date? = nil,
        worktrees: [ManagedWorktree] = [], branches: [KeptBranch] = [], requests: [WorktreeRequest] = []
    ) {
        self.machine = machine
        self.runner = runner
        self.manage = manage
        self.reportedAt = reportedAt
        self.worktrees = worktrees
        self.branches = branches
        self.requests = requests
    }

    enum CodingKeys: String, CodingKey {
        case machine, runner, manage, worktrees, branches, requests
        case reportedAt = "reported_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        machine = (try? c.decodeIfPresent(String.self, forKey: .machine)) ?? ""
        runner = (try? c.decodeIfPresent(WorktreesRunnerState.self, forKey: .runner)) ?? .none
        manage = try? c.decodeIfPresent(ComputerSwitch.self, forKey: .manage)
        reportedAt = try? c.decodeIfPresent(Date.self, forKey: .reportedAt)
        worktrees = c.lossy(ManagedWorktree.self, .worktrees)
        branches = c.lossy(KeptBranch.self, .branches)
        requests = c.lossy(WorktreeRequest.self, .requests)
    }

    /// The latest request for a worktree or a branch, newest first as the hub lists them.
    public func request(for target: String) -> WorktreeRequest? {
        requests.first { $0.target == target }
    }

    /// The runner is there, online and recent enough to be asked.
    public var canAsk: Bool { runner == .ready }

    /// A list or a removal is waiting for the computer.
    public var hasWaitingRequest: Bool { requests.contains { $0.state.isWaiting } }

    /// The disk space the removals this hub remembers freed.
    public var freedBytes: Int {
        requests.filter { $0.kind == "remove" && $0.state == .done }.reduce(0) { $0 + ($1.freedBytes ?? 0) }
    }
}

/// What the app asks of a runner about one worktree or branch.
public struct WorktreeRemoval: Codable, Hashable, Sendable {
    public var confirmed = true
    public var force: Bool?

    public init(force: Bool) {
        self.force = force ? true : nil
    }
}

public struct WorktreeRequestAnswer: Codable, Hashable, Sendable {
    public var request: WorktreeRequest
}

public struct BranchDeletion: Codable, Hashable, Sendable {
    public var confirmed = true

    public init() {}
}
