import Foundation

// A GitHub PR's viewed files, merge queue, stack and the review threads resolved after a push
// (hub-api.md §7.4, features `dev_pr_viewed`, `dev_merge_queue`, `dev_pr_stacks`,
// `dev_thread_resolve`). Every write names the head commit the app showed.

// MARK: - Files viewed

/// `GET /dev/prs/{id}/viewed`: the files the hub's GitHub user marked viewed there.
public struct PullRequestViewedFiles: Codable, Hashable, Sendable {
    public var head: String
    public var viewed: Set<String>
    /// More files than the hub reads (300): the others are on GitHub.
    public var truncated: Bool

    public init(head: String = "", viewed: Set<String> = [], truncated: Bool = false) {
        self.head = head
        self.viewed = viewed
        self.truncated = truncated
    }

    enum CodingKeys: String, CodingKey { case head, viewed, truncated }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        head = (try? values.decodeIfPresent(String.self, forKey: .head)) ?? ""
        viewed = Set((try? values.decodeIfPresent([String].self, forKey: .viewed)) ?? [])
        truncated = (try? values.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
    }

    public func contains(_ path: String) -> Bool { viewed.contains(path) }
}

/// `POST /dev/prs/{id}/viewed`: up to 100 paths marked (or unmarked) viewed at the head shown.
public struct PullRequestViewedRequest: Codable, Hashable, Sendable {
    public static let perRequest = 100

    public var head: String
    public var paths: [String]
    public var viewed: Bool

    public init(head: String, paths: [String], viewed: Bool) {
        self.head = head
        self.paths = paths
        self.viewed = viewed
    }
}

/// What a viewed write answers: the files viewed now.
public struct PullRequestViewedResponse: Decodable, Hashable, Sendable {
    public var head: String
    public var viewed: Set<String>
    public var changed: Int

    public init(head: String = "", viewed: Set<String> = [], changed: Int = 0) {
        self.head = head
        self.viewed = viewed
        self.changed = changed
    }

    enum CodingKeys: String, CodingKey { case head, viewed, changed }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        head = (try? values.decodeIfPresent(String.self, forKey: .head)) ?? ""
        viewed = Set((try? values.decodeIfPresent([String].self, forKey: .viewed)) ?? [])
        changed = (try? values.decodeIfPresent(Int.self, forKey: .changed)) ?? 0
    }
}

// MARK: - Merge queue

/// `GET /dev/prs/{id}/merge-queue`: whether the PR's base branch has a merge queue, and where the
/// PR is in it.
public struct PullRequestMergeQueue: Codable, Hashable, Sendable {
    public var head: String
    public var base: String
    /// The repository has a merge queue for the base branch.
    public var available: Bool
    public var inQueue: Bool
    public var position: Int?
    /// GitHub's entry state (`QUEUED`, `AWAITING_CHECKS`, `MERGEABLE`, `UNMERGEABLE`, `LOCKED`).
    public var state: String?

    public init(
        head: String = "", base: String = "", available: Bool = false, inQueue: Bool = false, position: Int? = nil,
        state: String? = nil
    ) {
        self.head = head
        self.base = base
        self.available = available
        self.inQueue = inQueue
        self.position = position
        self.state = state
    }

    enum CodingKeys: String, CodingKey {
        case head, base, available, position, state
        case inQueue = "in_queue"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        head = (try? values.decodeIfPresent(String.self, forKey: .head)) ?? ""
        base = (try? values.decodeIfPresent(String.self, forKey: .base)) ?? ""
        available = (try? values.decodeIfPresent(Bool.self, forKey: .available)) ?? false
        inQueue = (try? values.decodeIfPresent(Bool.self, forKey: .inQueue)) ?? false
        position = try? values.decodeIfPresent(Int.self, forKey: .position)
        state = try? values.decodeIfPresent(String.self, forKey: .state)
    }

    /// "Ajouter à la file de fusion" is offered only where the repository has one.
    public var canJoin: Bool { available && !inQueue }
}

/// `POST /dev/prs/{id}/merge-queue`: add the PR (`enqueued` true) or take it out.
public struct PullRequestMergeQueueRequest: Codable, Hashable, Sendable {
    public var head: String
    public var enqueued: Bool

    public init(head: String, enqueued: Bool) {
        self.head = head
        self.enqueued = enqueued
    }
}

/// The answer of a merge queue write: the PR, and its place in the queue now.
public struct PullRequestMergeQueueResponse: Decodable, Hashable, Sendable {
    public var pr: PullRequest
    public var mergeQueue: PullRequestMergeQueue?

    enum CodingKeys: String, CodingKey {
        case pr
        case mergeQueue = "merge_queue"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        pr = try values.decode(PullRequest.self, forKey: .pr)
        mergeQueue = try? values.decodeIfPresent(PullRequestMergeQueue.self, forKey: .mergeQueue)
    }
}

// MARK: - Merging before the branch rules are met

/// `GET /dev/prs/{id}/force-merge`: whether GitHub lets the user merge the PR as it is, and what
/// it still waits for.
public struct PullRequestForceMerge: Codable, Hashable, Sendable {
    /// Something the merge would skip.
    public struct Unmet: Codable, Hashable, Sendable {
        /// `checks_failed`, `checks_running`, `changes_requested`, `review_missing`, `behind`,
        /// `base_first`, `rules`; sent back as it came, known to this build or not.
        public var code: String
        /// The first checks or people concerned.
        public var names: [String]
        /// How many there are.
        public var count: Int

        public init(code: String, names: [String] = [], count: Int = 0) {
            self.code = code
            self.names = names
            self.count = count
        }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            code = try values.decode(String.self, forKey: .code)
            names = (try? values.decodeIfPresent([String].self, forKey: .names)) ?? []
            count = max(names.count, (try? values.decodeIfPresent(Int.self, forKey: .count)) ?? 0)
        }

        /// How many are not named.
        public var unnamed: Int { max(0, count - names.count) }
    }

    public var head: String
    public var base: String
    public var available: Bool
    /// Why it is not offered (`ended`, `draft`, `conflicts`, `ready`, `no_right`).
    public var reason: String?
    /// A rule of the branch is bypassed; false when GitHub's own rules let the PR through.
    public var bypass: Bool
    public var unmet: [Unmet]

    public init(
        head: String = "", base: String = "", available: Bool = false, reason: String? = nil, bypass: Bool = false,
        unmet: [Unmet] = []
    ) {
        self.head = head
        self.base = base
        self.available = available
        self.reason = reason
        self.bypass = bypass
        self.unmet = unmet
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        head = (try? values.decodeIfPresent(String.self, forKey: .head)) ?? ""
        base = (try? values.decodeIfPresent(String.self, forKey: .base)) ?? ""
        reason = try? values.decodeIfPresent(String.self, forKey: .reason)
        bypass = (try? values.decodeIfPresent(Bool.self, forKey: .bypass)) ?? false
        // Read strictly: what the merge skips is never shown in part.
        unmet = (try values.decodeIfPresent([Unmet].self, forKey: .unmet)) ?? []
        // Without a head nothing can be sent back.
        available = ((try? values.decodeIfPresent(Bool.self, forKey: .available)) ?? false) && !head.isEmpty
    }
}

/// `POST /dev/prs/{id}/force-merge`: the head and the missing things the confirmation showed.
public struct PullRequestForceMergeRequest: Codable, Hashable, Sendable {
    public var head: String
    public var unmet: [String]
    public var confirmed: Bool

    public init(_ shown: PullRequestForceMerge) {
        head = shown.head
        unmet = shown.unmet.map(\.code)
        confirmed = true
    }
}

// MARK: - Stacked PRs

/// A PR of a stack, as the hub reads it on GitHub.
public struct StackedPullRequest: Codable, Hashable, Sendable, Identifiable {
    public enum State: String, LenientEnum {
        case open, merged, closed, unknown

        public static let unknownValue = State.unknown
    }

    public var number: Int
    public var title: String
    public var state: State
    public var draft: Bool
    public var url: String
    public var head: String
    public var base: String
    /// The hub's id for the PR when it follows it: the row opens its detail.
    public var hubID: String?
    public var isCurrent: Bool
    public var parent: Int?
    public var depth: Int

    public var id: Int { number }

    public init(
        number: Int, title: String = "", state: State = .open, draft: Bool = false, url: String = "", head: String = "",
        base: String = "", hubID: String? = nil, isCurrent: Bool = false, parent: Int? = nil, depth: Int = 0
    ) {
        self.number = number
        self.title = title
        self.state = state
        self.draft = draft
        self.url = url
        self.head = head
        self.base = base
        self.hubID = hubID
        self.isCurrent = isCurrent
        self.parent = parent
        self.depth = depth
    }

    enum CodingKeys: String, CodingKey {
        case number, title, state, draft, url, head, base, parent, depth
        case hubID = "id"
        case isCurrent = "current"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        number = try values.decode(Int.self, forKey: .number)
        title = (try? values.decodeIfPresent(String.self, forKey: .title)) ?? ""
        state = (try? values.decodeIfPresent(State.self, forKey: .state)) ?? .unknown
        draft = (try? values.decodeIfPresent(Bool.self, forKey: .draft)) ?? false
        url = (try? values.decodeIfPresent(String.self, forKey: .url)) ?? ""
        head = (try? values.decodeIfPresent(String.self, forKey: .head)) ?? ""
        base = (try? values.decodeIfPresent(String.self, forKey: .base)) ?? ""
        hubID = try? values.decodeIfPresent(String.self, forKey: .hubID)
        isCurrent = (try? values.decodeIfPresent(Bool.self, forKey: .isCurrent)) ?? false
        parent = try? values.decodeIfPresent(Int.self, forKey: .parent)
        depth = max(0, (try? values.decodeIfPresent(Int.self, forKey: .depth)) ?? 0)
    }
}

/// `GET /dev/prs/{id}/stack`: the stack a PR is in, root first, each PR before the ones based on it.
public struct PullRequestStack: Codable, Hashable, Sendable {
    public var members: [StackedPullRequest]
    /// Several PRs are based on one branch.
    public var forks: Bool
    /// The branches loop: the walk was cut.
    public var cycle: Bool
    public var truncated: Bool
    /// The PR above is merged or closed: this one needs a new base on GitHub.
    public var baseGone: Bool

    public init(
        members: [StackedPullRequest] = [], forks: Bool = false, cycle: Bool = false, truncated: Bool = false,
        baseGone: Bool = false
    ) {
        self.members = members
        self.forks = forks
        self.cycle = cycle
        self.truncated = truncated
        self.baseGone = baseGone
    }

    enum CodingKeys: String, CodingKey {
        case forks, cycle, truncated
        case members = "stack"
        case baseGone = "base_gone"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        members = ((try? values.decodeIfPresent([Lenient<StackedPullRequest>].self, forKey: .members)) ?? []).compactMap(\.value)
        forks = (try? values.decodeIfPresent(Bool.self, forKey: .forks)) ?? false
        cycle = (try? values.decodeIfPresent(Bool.self, forKey: .cycle)) ?? false
        truncated = (try? values.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
        baseGone = (try? values.decodeIfPresent(Bool.self, forKey: .baseGone)) ?? false
    }

    /// A stack is worth a section when the PR has company.
    public var isStacked: Bool { members.count > 1 }
}

/// What the hub accepts when opening a PR on top of another.
public enum StackOnTopLimits {
    public static let title = 256
    public static let description = 60_000
    public static let branch = 200

    /// A branch name of the repository, as the hub reads it: letters, digits, `.`, `_`, `/`, `-`,
    /// no `..`, no leading `/` or `-`, no trailing `/`, `.` or `.lock`, no `//`.
    public static func isValid(branch: String) -> Bool {
        guard (1...Self.branch).contains(branch.count), !branch.contains(".."), !branch.contains("//"),
              !branch.hasPrefix("/"), !branch.hasPrefix("-"), !branch.hasSuffix("/"), !branch.hasSuffix(".lock"),
              !branch.hasSuffix(".")
        else { return false }
        return branch.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "._/-".unicodeScalars.contains(scalar))
        }
    }
}

/// `POST /dev/prs/{id}/stack`: a PR from `branch` onto this PR's branch.
public struct StackOnTopRequest: Codable, Hashable, Sendable {
    public var head: String
    public var branch: String
    public var title: String
    public var description: String?
    public var draft: Bool?

    public init(head: String, branch: String, title: String, description: String? = nil, draft: Bool = false) {
        self.head = head
        self.branch = branch
        self.title = title
        self.description = description?.isEmpty == false ? description : nil
        self.draft = draft ? true : nil
    }
}

/// What opening a PR on top answers: the new PR.
public struct StackOnTopResponse: Decodable, Hashable, Sendable {
    public var pull: StackedPullRequest
}

// MARK: - Review threads resolved after a push

/// One review thread, named by its first comment (`review/<n>`).
public struct PullRequestThreadState: Codable, Hashable, Sendable, Identifiable {
    public var comment: String
    public var resolved: Bool
    /// The user opted in: the hub resolves it once a new commit follows.
    public var afterPush: Bool

    public var id: String { comment }

    public init(comment: String, resolved: Bool = false, afterPush: Bool = false) {
        self.comment = comment
        self.resolved = resolved
        self.afterPush = afterPush
    }

    enum CodingKeys: String, CodingKey {
        case comment, resolved
        case afterPush = "after_push"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        comment = try values.decode(String.self, forKey: .comment)
        resolved = (try? values.decodeIfPresent(Bool.self, forKey: .resolved)) ?? false
        afterPush = (try? values.decodeIfPresent(Bool.self, forKey: .afterPush)) ?? false
    }
}

/// `GET /dev/prs/{id}/threads`.
public struct PullRequestThreadStates: Codable, Hashable, Sendable {
    public var head: String
    public var threads: [PullRequestThreadState]

    public init(head: String = "", threads: [PullRequestThreadState] = []) {
        self.head = head
        self.threads = threads
    }

    enum CodingKeys: String, CodingKey { case head, threads }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        head = (try? values.decodeIfPresent(String.self, forKey: .head)) ?? ""
        threads = ((try? values.decodeIfPresent([Lenient<PullRequestThreadState>].self, forKey: .threads)) ?? []).compactMap(\.value)
    }

    public func state(of thread: String) -> PullRequestThreadState? { threads.first { $0.comment == thread } }
}

/// `POST /dev/prs/{id}/threads/resolve-after-push`: opt threads in (`enabled` true) or out.
public struct ResolveAfterPushRequest: Codable, Hashable, Sendable {
    public static let perRequest = 30

    public var head: String
    public var comments: [String]
    public var enabled: Bool

    public init(head: String, comments: [String], enabled: Bool) {
        self.head = head
        self.comments = comments
        self.enabled = enabled
    }
}

/// What the opt-in answers: the choices kept for the PR.
public struct ResolveAfterPushResponse: Decodable, Hashable, Sendable {
    public struct Pending: Decodable, Hashable, Sendable {
        public var comment: String
        public var head: String
    }

    public var pending: [Pending]

    public init(pending: [Pending] = []) {
        self.pending = pending
    }

    enum CodingKeys: String, CodingKey { case pending }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        pending = ((try? values.decodeIfPresent([Lenient<Pending>].self, forKey: .pending)) ?? []).compactMap(\.value)
    }
}
