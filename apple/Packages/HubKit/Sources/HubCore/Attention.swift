import Foundation

/// The four colours of the status vocabulary (DESIGN §4.2), in the server's words.
public enum Tone: String, LenientEnum, CaseIterable, Comparable {
    case attention
    case pending
    case ok
    case quiet

    public static let unknownValue = Tone.quiet

    /// Most urgent first.
    private var rank: Int {
        switch self {
        case .attention: 0
        case .pending: 1
        case .ok: 2
        case .quiet: 3
        }
    }

    public static func < (lhs: Tone, rhs: Tone) -> Bool {
        lhs.rank < rhs.rank
    }
}

/// What an overview row points to; each kind opens its resource route.
public enum AttentionKind: String, LenientEnum, CaseIterable {
    case pr
    case review
    case build
    case issue
    case reminder
    case handoff
    case task
    /// A session's permission prompt, question or plan waiting for an answer (§5.1).
    case prompt
    /// A GitHub deployment waiting for the user's review (§5.1).
    case deployment
    /// A session in a terminal that waits for the user (§5.1, `live=1`): answered there, never
    /// from the app.
    case terminal
    /// A chat channel that needs the user (§5.1): WhatsApp stuck after the server's restarts,
    /// or waiting for its QR code. Opens Settings, where the channel says the same.
    case channel
    /// A connected tool asks to send a message (§39): read whole, then allowed or refused, in
    /// Connected tools.
    case tool
    case unknown

    public static let unknownValue = AttentionKind.unknown
}

/// Why an item is in the overview (docs/hub-api.md §5 `reason`).
public enum AttentionReason: String, LenientEnum, CaseIterable {
    // À traiter
    case conflictFix = "conflict_fix"
    case ciRequeue = "ci_requeue"
    case ciFix = "ci_fix"
    case changesFromUs = "changes_from_us"
    case unreadComment = "unread_comment"
    case runFailed = "run_failed"
    case reviewRequested = "review_requested"
    /// Never a row's own `reason`: what a review request's row adds when its CI failed.
    case ciFailing = "ci_failing"
    case due
    case needsYou = "needs_you"
    case failed
    case openElsewhere = "open_elsewhere"
    /// A session asks for the user's go on a tool (§5.1).
    case prompt
    /// A session asks the user a question.
    case question
    /// A session's plan waits for the user's approval.
    case plan
    /// A deployment waits for the user's review.
    case deployWaiting = "deploy_waiting"
    /// WhatsApp stays down after the server's restarts (a `channel` row).
    case channelStuck = "channel_stuck"
    /// WhatsApp asks for its QR code: link the phone again.
    case channelRelink = "channel_relink"
    /// WhatsApp's session failed: link the phone again.
    case channelFailed = "channel_failed"
    /// A terminal session waits for the user's go on a tool (a `terminal` row).
    case permission
    /// A terminal session needs the user to sign in again.
    case auth
    /// A terminal session waits for the user's answer.
    case input
    /// A connected tool asks to send a message to a session (a `tool` row).
    case toolRequest = "tool_request"
    // En cours
    case running
    // Nouveautés, depuis hier, prêt
    case voted
    case ciGreen = "ci_green"
    case commented
    case runDone = "run_done"
    case merged
    case closed
    case updated
    case estimated
    case merge
    case unknown

    public static let unknownValue = AttentionReason.unknown

    /// Key of the French context phrase, `reason.<value>`.
    public var copyKey: String { "reason.\(rawValue)" }
}

/// The order of "À traiter" (DESIGN §5): `severity` 1 to 6, then oldest first, an item
/// without a time last within its rank.
public enum Severity {
    public static let handoffWaiting = 1
    public static let prAttention = 2
    public static let runFailed = 3
    public static let reviewRequested = 4
    public static let reminderDue = 5
    public static let handoffElsewhere = 6
}

extension AttentionItem {
    /// Whether this row answers DESIGN §2.2's cross-space dot: something urgent, red.
    public var isUrgent: Bool { tone == .attention }

    public static func attentionOrder(_ lhs: AttentionItem, _ rhs: AttentionItem) -> Bool {
        if lhs.severity != rhs.severity { return lhs.severity < rhs.severity }
        switch (lhs.at, rhs.at) {
        case let (l?, r?): return l < r
        case (_?, nil): return true
        default: return false
        }
    }
}

extension Overview {
    /// The urgent rows the scope hides, for the 6 pt dot on the other segment of the
    /// `ScopePicker` (DESIGN §2.2). Only meaningful on an overview fetched with `all`.
    public func hiddenUrgent(in scope: Scope) -> [Space: Int] {
        var counts: [Space: Int] = [:]
        for item in attention where item.isUrgent && !scope.contains(item.space) {
            counts[item.space, default: 0] += 1
        }
        return counts
    }

    /// The first rows of "À traiter" (five on Today), and how many there are in all.
    public func attentionPreview(limit: Int = 5) -> (shown: [AttentionItem], total: Int) {
        (Array(attention.prefix(limit)), attention.count)
    }
}
