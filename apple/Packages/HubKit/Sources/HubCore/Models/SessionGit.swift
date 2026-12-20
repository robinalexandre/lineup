import Foundation

// Commit, push and open a pull request from a session's folder (hub-api.md §8.19, feature
// `sessions_git`). The hub never sends a command, a path or a branch name: a request names a
// session and what the user read, and the runner reads the folder again before it acts.

/// Whether the session's computer can read its folder now.
public enum GitRunner: String, LenientEnum {
    case ready
    /// The runner is older than 1.21: the computer needs an update.
    case needsUpdate = "needs_update"
    case offline
    case none
    case unknown

    public static let unknownValue = GitRunner.unknown
}

/// The computer's own switch (`session_remote.py git on`), as its runner says it with each poll.
public enum GitWrites: String, LenientEnum {
    case on
    case off
    case unknown

    public static let unknownValue = GitWrites.unknown
}

/// One file a commit would take.
public struct GitChangedFile: Codable, Hashable, Sendable, Identifiable {
    public var path: String
    /// `modified`, `added`, `deleted`, `renamed`, `untracked`… as the runner words it.
    public var status: String

    public var id: String { path }

    public init(path: String, status: String = "modified") {
        self.path = path
        self.status = status
    }

    enum CodingKeys: String, CodingKey { case path, status }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        path = try values.decode(String.self, forKey: .path)
        guard !path.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .path, in: values, debugDescription: "path is empty")
        }
        status = (try? values.decodeIfPresent(String.self, forKey: .status)) ?? ""
    }
}

/// What the runner read in the session's folder: the state a commit, a push or a pull request is
/// written against. `fingerprint` (a hash of the head, the status and the edits) and `head` go
/// back with a write: the runner refuses it when the folder is no longer what the screen read.
public struct SessionGitState: Codable, Hashable, Sendable {
    public var branch: String?
    public var upstream: String?
    public var ahead: Int
    public var behind: Int
    public var head: String
    public var fingerprint: String
    public var files: [GitChangedFile]
    /// More files than are listed.
    public var truncated: Bool
    /// `owner/name` of a github.com `origin`; never its credentials.
    public var repo: String?
    public var defaultBranch: String?
    /// The commits not on the default branch, one line each.
    public var commits: [String]

    public init(
        branch: String? = nil, upstream: String? = nil, ahead: Int = 0, behind: Int = 0, head: String = "", fingerprint: String = "",
        files: [GitChangedFile] = [], truncated: Bool = false, repo: String? = nil, defaultBranch: String? = nil, commits: [String] = []
    ) {
        self.branch = branch
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
        self.head = head
        self.fingerprint = fingerprint
        self.files = files
        self.truncated = truncated
        self.repo = repo
        self.defaultBranch = defaultBranch
        self.commits = commits
    }

    enum CodingKeys: String, CodingKey {
        case branch, upstream, ahead, behind, head, fingerprint, files, truncated, repo, commits
        case defaultBranch = "default_branch"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            (try? values.decodeIfPresent(String.self, forKey: key))?.flatMap { $0.isEmpty ? nil : $0 }
        }
        branch = text(.branch)
        upstream = text(.upstream)
        ahead = max(0, (try? values.decodeIfPresent(Int.self, forKey: .ahead)) ?? 0)
        behind = max(0, (try? values.decodeIfPresent(Int.self, forKey: .behind)) ?? 0)
        head = text(.head) ?? ""
        fingerprint = text(.fingerprint) ?? ""
        files = ((try? values.decodeIfPresent([Lenient<GitChangedFile>].self, forKey: .files)) ?? []).compactMap(\.value)
        truncated = (try? values.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
        repo = text(.repo)
        defaultBranch = text(.defaultBranch)
        commits = (try? values.decodeIfPresent([String].self, forKey: .commits)) ?? []
    }

    public var shortHead: String { String(head.prefix(7)) }

    /// A commit has something to take.
    public var canCommit: Bool { !files.isEmpty && !fingerprint.isEmpty }

    /// A push has something to send: commits the upstream lacks, or a branch with no upstream
    /// yet. Never from a detached head.
    public var canPush: Bool {
        guard branch != nil, !head.isEmpty else { return false }
        return upstream == nil || ahead > 0
    }

    /// The branch is one nothing is forced onto (`main`, `master`, `trunk`, `develop`).
    public var branchIsProtected: Bool { branch.map(GitBranch.isProtected) ?? true }

    /// A force push (`--force-with-lease`) is offered only for a branch already pushed and not
    /// protected: the history it rewrites is the branch's own.
    public var canForcePush: Bool { branch != nil && upstream != nil && !head.isEmpty && !branchIsProtected }

    /// The hub opens the pull request from a branch the runner reported pushed (an upstream,
    /// nothing ahead), when it is not the default or a protected one.
    public var canOpenPullRequest: Bool {
        guard let branch, upstream != nil, ahead == 0, repo != nil, !head.isEmpty else { return false }
        return !GitBranch.isProtected(branch) && branch != defaultBranch
    }
}

/// The branches a force push is never made to, as the hub refuses them (`protected`).
public enum GitBranch {
    public static let protected: Set<String> = ["main", "master", "trunk", "develop"]

    public static func isProtected(_ name: String) -> Bool {
        protected.contains(name.trimmingCharacters(in: .whitespaces).lowercased())
    }
}

/// A text the server's model drafted from the folder's diff (runner 1.23): a commit message, or a
/// pull request's title and description. A suggestion for an editable field, applied to nothing.
public struct GitDraftedText: Codable, Hashable, Sendable {
    public var message: String?
    public var title: String?
    public var body: String?

    public init(message: String? = nil, title: String? = nil, body: String? = nil) {
        self.message = message
        self.title = title
        self.body = body
    }

    enum CodingKeys: String, CodingKey { case message, title, body }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            (try? values.decodeIfPresent(String.self, forKey: key))?.flatMap { $0.isEmpty ? nil : $0 }
        }
        message = text(.message)
        title = text(.title)
        body = text(.body)
    }
}

/// A request the app made of the runner: a read, a commit, a push or a drafted text.
public struct GitRequest: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, LenientEnum {
        case state, commit, push, draft, unknown

        public static let unknownValue = Kind.unknown
    }

    public enum State: String, LenientEnum {
        case queued, sent, done, refused, failed, expired, unknown

        public static let unknownValue = State.unknown
    }

    public var id: String
    public var kind: Kind
    public var state: State
    /// `off`, `not_found`, `invalid`, `changed`, `nothing`, `detached`, `protected`, `no_remote`,
    /// `hook_failed`, `push_rejected` or `failed`; `nil` while it has not failed.
    public var code: String?
    /// A failed hook's output (`hook_failed`) or a rejected push's (`push_rejected`), redacted
    /// and cut to its last 2000 characters; shown, and sent to the session on request.
    public var detail: String?
    public var createdAt: Date?
    /// For a `draft`: `commit` or `pull_request`.
    public var scope: String?
    /// For a `draft` that is done: what the model wrote.
    public var drafted: GitDraftedText?

    public init(
        id: String, kind: Kind = .state, state: State = .queued, code: String? = nil, detail: String? = nil, createdAt: Date? = nil,
        scope: String? = nil, drafted: GitDraftedText? = nil
    ) {
        self.id = id
        self.kind = kind
        self.state = state
        self.code = code
        self.detail = detail
        self.createdAt = createdAt
        self.scope = scope
        self.drafted = drafted
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, state, code, detail, scope
        case createdAt = "created_at"
        case drafted = "draft"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? values.decodeIfPresent(String.self, forKey: .id)) ?? ""
        kind = (try? values.decodeIfPresent(Kind.self, forKey: .kind)) ?? .unknown
        state = (try? values.decodeIfPresent(State.self, forKey: .state)) ?? .unknown
        code = (try? values.decodeIfPresent(String.self, forKey: .code))?.flatMap { $0.isEmpty ? nil : $0 }
        detail = (try? values.decodeIfPresent(String.self, forKey: .detail))?.flatMap { $0.isEmpty ? nil : $0 }
        createdAt = try? values.decodeIfPresent(Date.self, forKey: .createdAt)
        scope = (try? values.decodeIfPresent(String.self, forKey: .scope))?.flatMap { $0.isEmpty ? nil : $0 }
        drafted = try? values.decodeIfPresent(GitDraftedText.self, forKey: .drafted)
    }

    /// Still on its way to the runner or back.
    public var isPending: Bool { state == .queued || state == .sent }
    /// The runner did not do it.
    public var isRefused: Bool { state == .refused || state == .failed || state == .expired }
    /// It has an answer, whichever.
    public var isSettled: Bool { !isPending && state != .unknown }
}

/// `GET /sessions/{id}/git`: the latest state the runner read, whether writes are allowed on the
/// computer, and the recent requests.
public struct SessionGitAnswer: Codable, Hashable, Sendable {
    public var sessionID: String
    public var machine: String?
    public var runner: GitRunner
    /// `nil` until the runner has said.
    public var writes: GitWrites?
    public var state: SessionGitState?
    public var readAt: Date?
    public var requests: [GitRequest]

    public init(
        sessionID: String = "", machine: String? = nil, runner: GitRunner = .none, writes: GitWrites? = nil, state: SessionGitState? = nil,
        readAt: Date? = nil, requests: [GitRequest] = []
    ) {
        self.sessionID = sessionID
        self.machine = machine
        self.runner = runner
        self.writes = writes
        self.state = state
        self.readAt = readAt
        self.requests = requests
    }

    enum CodingKeys: String, CodingKey {
        case machine, runner, writes, state, requests
        case sessionID = "session_id"
        case readAt = "read_at"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = (try? values.decodeIfPresent(String.self, forKey: .sessionID)) ?? ""
        machine = (try? values.decodeIfPresent(String.self, forKey: .machine))?.flatMap { $0.isEmpty ? nil : $0 }
        runner = (try? values.decodeIfPresent(GitRunner.self, forKey: .runner)) ?? .unknown
        writes = try? values.decodeIfPresent(GitWrites.self, forKey: .writes)
        state = try? values.decodeIfPresent(SessionGitState.self, forKey: .state)
        readAt = try? values.decodeIfPresent(Date.self, forKey: .readAt)
        requests = ((try? values.decodeIfPresent([Lenient<GitRequest>].self, forKey: .requests)) ?? []).compactMap(\.value)
    }

    public func request(_ id: String) -> GitRequest? { requests.first { $0.id == id } }

    /// The computer allows commits, pushes and pull requests (its own switch is on).
    public var writesAllowed: Bool { writes == .on }
}

/// `202 {"request"}`: a refresh, a commit or a push the runner will do.
public struct GitRequestAccepted: Codable, Hashable, Sendable {
    public var request: GitRequest

    public init(request: GitRequest) { self.request = request }

    enum CodingKeys: String, CodingKey { case request }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        request = try values.decode(GitRequest.self, forKey: .request)
    }
}

/// `POST /sessions/{id}/git/commit`: the message the user typed (up to 4000 characters) and the
/// fingerprint of what the screen read. The runner takes everything not ignored (`git add -A`).
public struct GitCommitBody: Codable, Hashable, Sendable {
    public static let maxMessage = 4000

    public var message: String
    public var fingerprint: String
    public var confirmed: Bool

    public init(message: String, fingerprint: String, confirmed: Bool = true) {
        self.message = message
        self.fingerprint = fingerprint
        self.confirmed = confirmed
    }
}

/// `POST /sessions/{id}/git/push`: the head the screen read. `force` is `--force-with-lease`, a
/// request of its own and never the retry of a refused push; it is left out of the body unless
/// it is true.
public struct GitPushBody: Codable, Hashable, Sendable {
    public var head: String
    public var confirmed: Bool
    public var force: Bool

    public init(head: String, force: Bool = false, confirmed: Bool = true) {
        self.head = head
        self.force = force
        self.confirmed = confirmed
    }

    enum CodingKeys: String, CodingKey { case head, confirmed, force }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        head = try values.decode(String.self, forKey: .head)
        confirmed = (try? values.decodeIfPresent(Bool.self, forKey: .confirmed)) ?? false
        force = (try? values.decodeIfPresent(Bool.self, forKey: .force)) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(head, forKey: .head)
        try values.encode(confirmed, forKey: .confirmed)
        if force { try values.encode(true, forKey: .force) }
    }
}

/// `POST /sessions/{id}/git/draft`: asks the server's model for a text written from the folder's
/// diff, once the user agreed to send it. `commit` carries the fingerprint the screen read,
/// `pull_request` its head.
public struct GitDraftBody: Codable, Hashable, Sendable {
    public enum Scope: String, Codable, Sendable { case commit, pullRequest = "pull_request" }

    public var scope: Scope
    public var fingerprint: String?
    public var head: String?
    public var confirmed: Bool

    public init(scope: Scope, fingerprint: String? = nil, head: String? = nil, confirmed: Bool = true) {
        self.scope = scope
        self.fingerprint = fingerprint
        self.head = head
        self.confirmed = confirmed
    }

    enum CodingKeys: String, CodingKey { case scope, fingerprint, head, confirmed }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(scope, forKey: .scope)
        try values.encodeIfPresent(fingerprint, forKey: .fingerprint)
        try values.encodeIfPresent(head, forKey: .head)
        try values.encode(confirmed, forKey: .confirmed)
    }
}

/// `GET /sessions/{id}/git/fix-draft`: the message "Ask the session to fix" would send for a failed
/// hook or a rejected push, for the user to read and edit first. The runner's output is quoted in
/// it as data; it goes through the usual send route.
public struct GitFixDraft: Codable, Hashable, Sendable {
    public var request: String
    public var kind: String
    public var text: String

    public init(request: String = "", kind: String = "", text: String = "") {
        self.request = request
        self.kind = kind
        self.text = text
    }

    enum CodingKeys: String, CodingKey { case request, kind, text }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        request = (try? values.decodeIfPresent(String.self, forKey: .request)) ?? ""
        kind = (try? values.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        text = (try? values.decodeIfPresent(String.self, forKey: .text)) ?? ""
    }
}

/// `GET /sessions/{id}/git/pull-request/draft`: the pull request the commits suggest, for the
/// user to change. `template` says the body starts from the repository's own template.
public struct PullRequestDraft: Codable, Hashable, Sendable {
    public var repo: String
    public var head: String
    public var base: String
    public var draft: Bool
    public var template: Bool
    public var title: String
    public var body: String

    public init(
        repo: String = "", head: String = "", base: String = "", draft: Bool = false, template: Bool = false, title: String = "", body: String = ""
    ) {
        self.repo = repo
        self.head = head
        self.base = base
        self.draft = draft
        self.template = template
        self.title = title
        self.body = body
    }

    enum CodingKeys: String, CodingKey { case repo, head, base, draft, template, title, body }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        repo = (try? values.decodeIfPresent(String.self, forKey: .repo)) ?? ""
        head = (try? values.decodeIfPresent(String.self, forKey: .head)) ?? ""
        base = (try? values.decodeIfPresent(String.self, forKey: .base)) ?? ""
        draft = (try? values.decodeIfPresent(Bool.self, forKey: .draft)) ?? false
        template = (try? values.decodeIfPresent(Bool.self, forKey: .template)) ?? false
        title = (try? values.decodeIfPresent(String.self, forKey: .title)) ?? ""
        body = (try? values.decodeIfPresent(String.self, forKey: .body)) ?? ""
    }
}

/// `POST /sessions/{id}/git/pull-request`: what the user read and edited.
public struct NewSessionPullRequest: Codable, Hashable, Sendable {
    public var title: String
    public var body: String
    public var base: String
    public var head: String
    public var draft: Bool
    public var confirmed: Bool

    public init(title: String, body: String, base: String, head: String, draft: Bool, confirmed: Bool = true) {
        self.title = title
        self.body = body
        self.base = base
        self.head = head
        self.draft = draft
        self.confirmed = confirmed
    }
}

/// The `201` of opening a pull request, already linked to the session (§8.8).
public struct OpenedSessionPullRequest: Codable, Hashable, Sendable {
    public var repo: String
    public var number: Int
    public var url: String?
    public var draft: Bool

    public init(repo: String = "", number: Int = 0, url: String? = nil, draft: Bool = false) {
        self.repo = repo
        self.number = number
        self.url = url
        self.draft = draft
    }

    enum CodingKeys: String, CodingKey { case repo, number, url, draft }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        repo = (try? values.decodeIfPresent(String.self, forKey: .repo)) ?? ""
        number = (try? values.decodeIfPresent(Int.self, forKey: .number)) ?? 0
        url = (try? values.decodeIfPresent(String.self, forKey: .url))?.flatMap { $0.isEmpty ? nil : $0 }
        draft = (try? values.decodeIfPresent(Bool.self, forKey: .draft)) ?? false
    }

    /// `acme/widgets #412`.
    public var label: String { repo.isEmpty ? "#\(number)" : "\(repo) #\(number)" }
}
