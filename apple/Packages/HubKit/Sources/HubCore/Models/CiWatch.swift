import Foundation

/// A session's pull request, watched (hub-api.md §8.13, feature `sessions_ci_watch`): the PR's
/// news as lines of the transcript, and the per-session switch that fixes failed checks by
/// itself, capped. `GET` and `PUT /sessions/{id}/ci-watch` answer the same.
public struct CiWatchState: Codable, Hashable, Sendable {
    public var watch: CiWatch
    public var events: [CiWatchEvent]

    public init(watch: CiWatch, events: [CiWatchEvent] = []) {
        self.watch = watch
        self.events = events
    }
}

public struct CiWatch: Codable, Hashable, Sendable {
    public static let defaultAttempts = 2
    public static let maxAttempts = 5

    public var enabled: Bool
    public var maxAttempts: Int
    public var attempts: Int
    /// Why the switch turned itself off: `cap_reached`, `conflict`, `merged`, `closed`,
    /// `send_refused`, `not_trusted`, `no_pr` or `session_gone`; `nil` when it was never on or
    /// the user turned it off.
    public var stopped: String?
    public var hasOpenPR: Bool

    public init(
        enabled: Bool = false, maxAttempts: Int = CiWatch.defaultAttempts, attempts: Int = 0,
        stopped: String? = nil, hasOpenPR: Bool = false
    ) {
        self.enabled = enabled
        self.maxAttempts = maxAttempts
        self.attempts = attempts
        self.stopped = stopped
        self.hasOpenPR = hasOpenPR
    }

    enum CodingKeys: String, CodingKey {
        case enabled, attempts, stopped
        case maxAttempts = "max_attempts"
        case hasOpenPR = "has_open_pr"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        maxAttempts = (try? c.decodeIfPresent(Int.self, forKey: .maxAttempts)) ?? Self.defaultAttempts
        attempts = (try? c.decodeIfPresent(Int.self, forKey: .attempts)) ?? 0
        stopped = try? c.decodeIfPresent(String.self, forKey: .stopped)
        hasOpenPR = (try? c.decodeIfPresent(Bool.self, forKey: .hasOpenPR)) ?? false
    }
}

/// One line of the transcript. Names (a check, a reviewer) come from the host: shown as text.
public struct CiWatchEvent: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var at: String
    /// `check_failed`, `checks_passed`, `review`, `conflict`, `merged`, `closed`, `auto_send`,
    /// `auto_stop`; a kind this app does not know is left out by `CiWatchState`'s readers.
    public var kind: String
    public var check: String?
    public var author: String?
    /// `review` only: `approved`, `changes_requested` or `commented` (with `count`).
    public var verdict: String?
    public var count: Int?
    public var reason: String?
    public var attempt: Int?
    public var maxAttempts: Int?

    public init(
        id: Int, at: String = "", kind: String, check: String? = nil, author: String? = nil,
        verdict: String? = nil, count: Int? = nil, reason: String? = nil, attempt: Int? = nil,
        maxAttempts: Int? = nil
    ) {
        self.id = id
        self.at = at
        self.kind = kind
        self.check = check
        self.author = author
        self.verdict = verdict
        self.count = count
        self.reason = reason
        self.attempt = attempt
        self.maxAttempts = maxAttempts
    }

    enum CodingKeys: String, CodingKey {
        case id, at, kind, check, author, verdict, count, reason, attempt
        case maxAttempts = "max_attempts"
    }
}
