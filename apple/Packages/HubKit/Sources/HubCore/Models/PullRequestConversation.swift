import Foundation

/// The reactions GitHub offers, by the name the API takes (hub-api.md §7.4).
public enum PullRequestReaction: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case thumbsUp = "+1"
    case thumbsDown = "-1"
    case laugh, confused, heart, hooray, rocket, eyes

    public var id: String { rawValue }

    public var emoji: String {
        switch self {
        case .thumbsUp: "👍"
        case .thumbsDown: "👎"
        case .laugh: "😄"
        case .confused: "😕"
        case .heart: "❤️"
        case .hooray: "🎉"
        case .rocket: "🚀"
        case .eyes: "👀"
        }
    }
}

/// The side of the diff a line comment sits on: the new lines (`RIGHT`) or the removed ones (`LEFT`).
public enum DiffSide: String, Codable, Hashable, Sendable {
    case right = "RIGHT"
    case left = "LEFT"
}

/// One comment of a pull request's conversation: in the conversation itself (`issue/<n>`) or
/// in a review thread, on a line of the diff (`review/<n>`). Someone else's words: plain text.
public struct PullRequestComment: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, LenientEnum {
        case issue, review, unknown

        public static let unknownValue = Kind.unknown
    }

    public var id: String
    public var kind: Kind
    public var author: String
    public var bot: Bool
    public var text: String
    public var at: Date?
    public var url: String?
    public var file: String?
    public var line: Int?
    public var startLine: Int?
    public var side: DiffSide?
    /// The review comment this one answers: the first of its thread.
    public var replyTo: String?
    /// Its line is no longer in the diff.
    public var outdated: Bool
    /// By reaction name, also the ones this build does not know.
    public var reactions: [String: Int]

    public init(
        id: String, kind: Kind = .issue, author: String = "", bot: Bool = false, text: String = "", at: Date? = nil,
        url: String? = nil, file: String? = nil, line: Int? = nil, startLine: Int? = nil, side: DiffSide? = nil,
        replyTo: String? = nil, outdated: Bool = false, reactions: [String: Int] = [:]
    ) {
        self.id = id
        self.kind = kind
        self.author = author
        self.bot = bot
        self.text = text
        self.at = at
        self.url = url
        self.file = file
        self.line = line
        self.startLine = startLine
        self.side = side
        self.replyTo = replyTo
        self.outdated = outdated
        self.reactions = reactions
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, author, bot, text, at, url, file, line, side, outdated, reactions
        case startLine = "start_line"
        case replyTo = "reply_to"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        kind = (try? values.decodeIfPresent(Kind.self, forKey: .kind)) ?? (id.hasPrefix("review/") ? .review : .issue)
        author = (try? values.decodeIfPresent(String.self, forKey: .author)) ?? ""
        bot = (try? values.decodeIfPresent(Bool.self, forKey: .bot)) ?? false
        text = (try? values.decodeIfPresent(String.self, forKey: .text)) ?? ""
        at = try? values.decodeIfPresent(Date.self, forKey: .at)
        url = (try? values.decodeIfPresent(String.self, forKey: .url))?.flatMap { $0.isEmpty ? nil : $0 }
        file = (try? values.decodeIfPresent(String.self, forKey: .file))?.flatMap { $0.isEmpty ? nil : $0 }
        line = try? values.decodeIfPresent(Int.self, forKey: .line)
        startLine = try? values.decodeIfPresent(Int.self, forKey: .startLine)
        side = try? values.decodeIfPresent(DiffSide.self, forKey: .side)
        replyTo = (try? values.decodeIfPresent(String.self, forKey: .replyTo))?.flatMap { $0.isEmpty ? nil : $0 }
        outdated = (try? values.decodeIfPresent(Bool.self, forKey: .outdated)) ?? false
        reactions = ((try? values.decodeIfPresent([String: Int].self, forKey: .reactions)) ?? [:]).filter { $0.value > 0 }
    }

    public func count(_ reaction: PullRequestReaction) -> Int { reactions[reaction.rawValue] ?? 0 }

    public struct ReactionCount: Hashable, Sendable, Identifiable {
        public var reaction: PullRequestReaction
        public var count: Int

        public var id: PullRequestReaction { reaction }
    }

    /// The known reactions it has, in GitHub's order.
    public var shownReactions: [ReactionCount] {
        PullRequestReaction.allCases.compactMap { reaction in
            let count = count(reaction)
            return count > 0 ? ReactionCount(reaction: reaction, count: count) : nil
        }
    }
}

/// A review thread (its first comment and the replies naming it), or a conversation comment alone.
public struct PullRequestThread: Hashable, Sendable, Identifiable {
    public var comments: [PullRequestComment]

    public init(comments: [PullRequestComment]) {
        self.comments = comments
    }

    public var root: PullRequestComment { comments[0] }
    public var id: String { root.id }
    /// A reply goes to a review thread only.
    public var isReview: Bool { root.kind == .review }

    /// The place of its last comment in the conversation: what "newest first" sorts by.
    func lastActivity(in order: [String: Int]) -> Int {
        comments.compactMap { order[$0.id] }.max() ?? -1
    }

    /// The threads by their latest comment, the newest first. `comments` is the conversation as
    /// the hub lists it, oldest first, so a thread's place is its last comment's.
    public static func newestFirst(_ threads: [PullRequestThread], of comments: [PullRequestComment]) -> [PullRequestThread] {
        let order = Dictionary(
            comments.enumerated().map { place, comment in (comment.id, place) }, uniquingKeysWith: { _, last in last })
        return threads.enumerated()
            .sorted { lhs, rhs in
                let (a, b) = (lhs.element.lastActivity(in: order), rhs.element.lastActivity(in: order))
                return a == b ? lhs.offset < rhs.offset : a > b
            }
            .map(\.element)
    }

    /// Threads in the order they started, each comment in its thread's order. A reply whose
    /// thread is not in the list stands alone.
    public static func group(_ comments: [PullRequestComment]) -> [PullRequestThread] {
        var threads: [PullRequestThread] = []
        var threadOf: [String: Int] = [:]
        for comment in comments {
            if let parent = comment.replyTo, let index = threadOf[parent] {
                threads[index].comments.append(comment)
                threadOf[comment.id] = index
            } else {
                threadOf[comment.id] = threads.count
                threads.append(PullRequestThread(comments: [comment]))
            }
        }
        return threads
    }
}

/// `GET /dev/prs/{id}/conversation` (hub-api.md §7.4, feature `dev_pr_actions`): a GitHub pull
/// request's comments and review threads as GitHub shows them now, with the head commit every
/// action sends back.
public struct PullRequestConversation: Codable, Hashable, Sendable {
    public enum State: String, LenientEnum {
        case open, closed, merged, unknown

        public static let unknownValue = State.unknown
    }

    public var head: String
    public var state: State
    public var draft: Bool
    /// GitHub's auto-merge is on (feature `dev_auto_merge`); false on an older hub.
    public var autoMerge: Bool
    public var author: String?
    /// The GitHub account the server acts as.
    public var me: String?
    /// The server's actions switch: without it the conversation is read-only.
    public var canAct: Bool
    /// More than 100 comments of a kind: the rest is on GitHub.
    public var truncated: Bool
    public var fetched: Date?
    public var comments: [PullRequestComment]
    /// The PR's title as GitHub has it now (feature `dev_pr_manage`); nil on an older hub.
    public var title: String?
    /// The PR's own text. nil when the hub locks it (longer than 60000 characters, or it looks
    /// like it holds a key): it is edited on GitHub. Also nil on an older hub.
    public var description: String?
    /// The GitHub logins asked to review, in GitHub's spelling; empty on an older hub.
    public var reviewers: [String]

    public init(
        head: String, state: State = .open, draft: Bool = false, autoMerge: Bool = false, author: String? = nil,
        me: String? = nil, canAct: Bool = false, truncated: Bool = false, fetched: Date? = nil,
        comments: [PullRequestComment] = [], title: String? = nil, description: String? = nil, reviewers: [String] = []
    ) {
        self.head = head
        self.state = state
        self.draft = draft
        self.autoMerge = autoMerge
        self.author = author
        self.me = me
        self.canAct = canAct
        self.truncated = truncated
        self.fetched = fetched
        self.comments = comments
        self.title = title
        self.description = description
        self.reviewers = reviewers
    }

    enum CodingKeys: String, CodingKey {
        case head, state, draft, author, me, truncated, fetched, comments, title, description, reviewers
        case canAct = "can_act"
        case autoMerge = "auto_merge"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        head = (try? values.decodeIfPresent(String.self, forKey: .head)) ?? ""
        state = (try? values.decodeIfPresent(State.self, forKey: .state)) ?? .unknown
        draft = (try? values.decodeIfPresent(Bool.self, forKey: .draft)) ?? false
        autoMerge = (try? values.decodeIfPresent(Bool.self, forKey: .autoMerge)) ?? false
        author = try? values.decodeIfPresent(String.self, forKey: .author)
        me = try? values.decodeIfPresent(String.self, forKey: .me)
        // Without a head, nothing can be sent back: read-only.
        canAct = ((try? values.decodeIfPresent(Bool.self, forKey: .canAct)) ?? false) && !head.isEmpty
        truncated = (try? values.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
        fetched = try? values.decodeIfPresent(Date.self, forKey: .fetched)
        comments = ((try? values.decodeIfPresent([Lenient<PullRequestComment>].self, forKey: .comments)) ?? []).compactMap(\.value)
        title = try? values.decodeIfPresent(String.self, forKey: .title)
        description = try? values.decodeIfPresent(String.self, forKey: .description)
        reviewers = ((try? values.decodeIfPresent([String].self, forKey: .reviewers)) ?? []).filter { !$0.isEmpty }
    }

    public var threads: [PullRequestThread] { PullRequestThread.group(comments) }

    /// The head as a confirmation names it.
    public var shortHead: String { String(head.prefix(7)) }

    /// Ready, draft and close: an open PR, where the server may act.
    public var actsOnOpenPR: Bool { canAct && state == .open }

    /// Reopen: a PR closed without being merged.
    public var canReopen: Bool { canAct && state == .closed }

    /// Title, description and reviewers change on an open PR only, where the server may act.
    public var managesOpenPR: Bool { actsOnOpenPR }

    /// The hub gave no description to edit: it is too long or looks like it holds a key.
    public var descriptionLocked: Bool { description == nil }
}

/// What the hub accepts when managing a PR (hub-api.md §7.4): up to 15 logins on each side, a title of 1 to 256 characters, a description up to 60000.
public enum PullRequestManageLimits {
    public static let perRequest = 15
    public static let title = 256
    public static let description = 60_000

    /// Logins typed in one line (commas, spaces or new lines), without a leading `@`, a duplicate
    /// (GitHub ignores the case) or an empty one.
    public static func parse(_ text: String) -> [String] {
        var seen = Set<String>()
        var logins: [String] = []
        let separators = CharacterSet(charactersIn: ",;").union(.whitespacesAndNewlines)
        for part in text.components(separatedBy: separators) {
            let login = part.hasPrefix("@") ? String(part.dropFirst()) : part
            guard !login.isEmpty, seen.insert(login.lowercased()).inserted else { continue }
            logins.append(login)
        }
        return logins
    }
}

/// `POST /dev/prs/{id}/reviewers` (feature `dev_pr_manage`): people only, each side up to 15, the
/// PR's author refused by the hub. A login is either added or removed.
public struct PullRequestReviewersRequest: Codable, Hashable, Sendable {
    public var head: String
    public var add: [String]?
    public var remove: [String]?

    public init(head: String, add: [String] = [], remove: [String] = []) {
        self.head = head
        self.add = add.isEmpty ? nil : add
        self.remove = remove.isEmpty ? nil : remove
    }
}

/// `POST /dev/prs/{id}/edit` (feature `dev_pr_manage`): what differs from GitHub's now. A
/// `description` is sent only when the conversation gave one (never when the hub locks it).
public struct PullRequestEditRequest: Codable, Hashable, Sendable {
    public var head: String
    public var title: String?
    public var description: String?

    public init(head: String, title: String? = nil, description: String? = nil) {
        self.head = head
        self.title = title
        self.description = description
    }
}

/// Where a new comment goes: the conversation, a reply in a review thread, or a line of the diff.
public enum PullRequestCommentTarget: Hashable, Sendable {
    case conversation
    /// The first comment of the review thread (`review/<n>`).
    case reply(to: String)
    /// `line` on the new side, or a removed line's old number on `.left`.
    case line(path: String, line: Int, side: DiffSide)

    public func request(head: String, text: String) -> PullRequestCommentRequest {
        switch self {
        case .conversation:
            PullRequestCommentRequest(head: head, text: text)
        case .reply(let id):
            PullRequestCommentRequest(head: head, text: text, replyTo: id)
        case .line(let path, let line, let side):
            PullRequestCommentRequest(head: head, text: text, path: path, line: line, side: side)
        }
    }

    /// A diff line as the files screen numbers it: its new number, else its old one on the left.
    public static func line(_ line: DiffLine, path: String) -> PullRequestCommentTarget? {
        switch line.kind {
        case .note: nil
        case .removed: line.old.map { .line(path: path, line: $0, side: .left) }
        case .added, .context: line.new.map { .line(path: path, line: $0, side: .right) }
        }
    }
}

/// `POST /dev/prs/{id}/comments`.
public struct PullRequestCommentRequest: Codable, Hashable, Sendable {
    public var head: String
    public var text: String
    public var replyTo: String?
    public var path: String?
    public var line: Int?
    public var side: DiffSide?

    public init(head: String, text: String, replyTo: String? = nil, path: String? = nil, line: Int? = nil, side: DiffSide? = nil) {
        self.head = head
        self.text = text
        self.replyTo = replyTo
        self.path = path
        self.line = line
        self.side = side
    }

    enum CodingKeys: String, CodingKey {
        case head, text, path, line, side
        case replyTo = "reply_to"
    }
}

/// The text a comment may carry, counted as the hub counts: in Unicode scalars.
public enum PullRequestCommentLimits {
    public static let text = 10_000

    public static func clip(_ text: String) -> String {
        guard text.unicodeScalars.count > self.text else { return text }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.prefix(self.text))
        return String(scalars)
    }
}

/// `POST /dev/prs/{id}/comments` answers the comment posted.
public struct PullRequestCommentResponse: Decodable, Hashable, Sendable {
    public var comment: PullRequestComment?

    public init(comment: PullRequestComment? = nil) {
        self.comment = comment
    }

    enum CodingKeys: String, CodingKey { case comment }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        comment = try? values.decodeIfPresent(PullRequestComment.self, forKey: .comment)
    }
}

/// `POST /dev/prs/{id}/reactions`: on the PR itself (`pr`) or on one of its comments (its id).
public struct PullRequestReactionRequest: Codable, Hashable, Sendable {
    /// What `on` names for the pull request itself.
    public static let onPullRequest = "pr"

    public var head: String
    public var on: String
    public var content: PullRequestReaction

    public init(head: String, on: String, content: PullRequestReaction) {
        self.head = head
        self.on = on
        self.content = content
    }
}

/// `POST /dev/prs/{id}/ready`: `draft` false marks it ready for review, true takes it back to draft.
public struct PullRequestReadyRequest: Codable, Hashable, Sendable {
    public var head: String
    public var draft: Bool

    public init(head: String, draft: Bool) {
        self.head = head
        self.draft = draft
    }
}

/// `POST /dev/prs/{id}/auto-merge` (feature `dev_auto_merge`): GitHub merges the PR by itself once
/// the checks and reviews its branch rules ask for pass (`enabled` true), or stops doing so.
public struct PullRequestAutoMergeRequest: Codable, Hashable, Sendable {
    public var head: String
    public var enabled: Bool

    public init(head: String, enabled: Bool) {
        self.head = head
        self.enabled = enabled
    }
}

/// `POST /dev/prs/{id}/state`: close or reopen.
public struct PullRequestStateRequest: Codable, Hashable, Sendable {
    public enum State: String, Codable, Hashable, Sendable {
        case closed, open
    }

    public var head: String
    public var state: State

    public init(head: String, state: State) {
        self.head = head
        self.state = state
    }
}
