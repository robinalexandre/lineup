import Foundation

/// The one status vocabulary (DESIGN §4.2): five states, drawn by the same glyph and read with
/// the same words on sessions, remote commands, pull requests, checks, runs, handoffs and Today.
/// Each screen maps its own model onto it here, so two screens never disagree on a state.
public enum WorkStatus: String, CaseIterable, Hashable, Sendable {
    /// Running now: a turn, a command, a CI, a pipeline, a handoff's run. A spinner.
    case working
    /// The next move is the user's: a question, a prompt, a conflict, a review. An amber "?".
    case needsYou = "needs_you"
    /// Finished well: CI green, a run that succeeded, a merged PR, a command done. Green.
    case done
    /// Failed or interrupted: a red CI, a failed run, a session cut by a restart. Red.
    case failed
    /// Nothing happening and nothing asked: waiting on others, queued, closed. Grey.
    case idle

    /// Most urgent first: what needs a hand, then what broke, then what runs.
    private var rank: Int {
        switch self {
        case .needsYou: 0
        case .failed: 1
        case .working: 2
        case .done: 3
        case .idle: 4
        }
    }

    /// The group a session list puts the state in (DESIGN §6.7). A session that failed waits
    /// for the user to pick it up again; one that is done has nothing more to do.
    public var group: StatusGroup {
        switch self {
        case .needsYou, .failed: .needsYou
        case .working: .working
        case .done, .idle: .idle
        }
    }

    /// Key of the accessibility label and spoken word, `status.work.<value>` (Common table).
    public var copyKey: String { "status.work.\(rawValue)" }
}

extension WorkStatus: Comparable {
    public static func < (lhs: WorkStatus, rhs: WorkStatus) -> Bool {
        lhs.rank < rhs.rank
    }
}

/// The three groups of the sessions list on iPhone, in their order: Needs you, Working, Idle.
public enum StatusGroup: String, CaseIterable, Hashable, Sendable, Identifiable {
    case needsYou = "needs_you"
    case working
    case idle

    public var id: String { rawValue }

    /// Key of the group's title, `status.group.<value>` (Common table).
    public var copyKey: String { "status.group.\(rawValue)" }

    /// Groups `items` in this order, each keeping the order it had; empty groups are left out.
    public static func group<Item>(_ items: [Item], by status: (Item) -> WorkStatus) -> [StatusSection<Item>] {
        var buckets: [StatusGroup: [Item]] = [:]
        for item in items { buckets[status(item).group, default: []].append(item) }
        return allCases.compactMap { group in
            guard let items = buckets[group], !items.isEmpty else { return nil }
            return StatusSection(group: group, items: items)
        }
    }
}

/// One group of a list grouped by status, its items in the order they came.
public struct StatusSection<Item>: Identifiable {
    public let group: StatusGroup
    public let items: [Item]

    public var id: StatusGroup { group }
}

extension StatusSection: Sendable where Item: Sendable {}

// MARK: - Every state the hub sends, mapped once

extension WorkStatus {
    /// A session's state as its computer reports it (`running`, `waiting`, `silent`, `cut`):
    /// `silent` is mid-turn and quiet, still working; `cut` is a turn a restart interrupted. A
    /// session that reports nothing is done once every PR it opened is merged or closed.
    public init(sessionState state: String?, prState: String? = nil) {
        switch state {
        case "running", "silent": self = .working
        case "waiting": self = .needsYou
        case "cut": self = .failed
        default: self = prState == "done" ? .done : .idle
        }
    }

    /// What a terminal session's hooks said last (hub-api.md §8.3 `live`); `nil` for a state
    /// this app does not know, which leaves the session's own mapping.
    public init?(live: SessionLive?) {
        switch live?.state {
        case .working: self = .working
        case .needsYou: self = .needsYou
        case .done: self = .done
        case .failed: self = .failed
        case .unknown, nil: return nil
        }
    }

    /// A message sent to a session from the app (hub-api.md §8.4).
    public init(command state: RemoteCommandState) {
        switch state {
        case .running: self = .working
        case .done: self = .done
        case .failed: self = .failed
        case .queued, .canceled, .expired, .unknown: self = .idle
        }
    }

    /// A step of Claude's plan on a session (hub-api.md §8.3 `plan`): done, the one in
    /// progress working, the ones to come idle.
    public init(planStep status: PlanStepStatus) {
        switch status {
        case .completed: self = .done
        case .inProgress: self = .working
        case .pending, .unknown: self = .idle
        }
    }

    /// A pull request by what it waits for, before acks and parking (which the screens show as
    /// idle with their own mark). A red CI is a failure, whatever else the PR waits for.
    public init(waitingCode code: WaitingCode, ciState: CIState = .unknown) {
        switch code {
        case .ciFix: self = .failed
        case .conflictFix, .ciRequeue, .changesFromUs: self = ciState == .failed ? .failed : .needsYou
        case .ci: self = .working
        case .merge, .merged, .completed: self = .done
        case .mergeFirst, .review, .reviewThenCIRequeue, .closed, .abandoned, .unknown: self = .idle
        }
    }

    /// A check of a PR's CI.
    public init(check state: CheckState) {
        switch state {
        case .passed: self = .done
        case .failed, .broken, .expired: self = .failed
        case .running: self = .working
        case .queued, .skipped, .unknown: self = .idle
        }
    }

    /// A pipeline run. A canceled run was stopped on purpose: idle, not failed.
    public init(build status: BuildStatus) {
        switch status {
        case .running: self = .working
        case .succeeded, .partiallySucceeded: self = .done
        case .failed: self = .failed
        case .queued, .canceled, .unknown: self = .idle
        }
    }

    /// A self-running handoff's status (`running`, `needs-you`, `failed`, `done`, queued).
    public init(handoffRun status: HandoffRunStatus?) {
        switch status {
        case .running: self = .working
        case .needsYou: self = .needsYou
        case .failed: self = .failed
        case .done: self = .done
        case nil, .queued, .unknown: self = .idle
        }
    }

    /// A row of Today, the widgets and the menu bar (hub-api.md §5): its tone, sharpened by its
    /// reason, since a failure and a question share the server's `attention` tone.
    public init(item: AttentionItem) {
        // A terminal session waiting for the user (§5.1): answered in the terminal, still theirs.
        if item.kind == .terminal {
            self = .needsYou
            return
        }
        switch item.reason {
        case .runFailed, .failed, .ciFix:
            self = .failed
            return
        case .running:
            self = .working
            return
        // A session's prompt, question or plan, a deployment to review: always the user's move.
        case .prompt, .question, .plan, .deployWaiting, .permission, .auth, .input:
            self = .needsYou
            return
        default: break
        }
        switch item.tone {
        case .attention: self = .needsYou
        case .pending:
            switch item.reason {
            case .reviewRequested, .openElsewhere: self = .needsYou
            default: self = item.kind == .build ? .working : .idle
            }
        case .ok: self = .done
        case .quiet: self = .idle
        }
    }
}

extension SessionSummary {
    /// Where the session stands in the shared vocabulary (DESIGN §4.2, §6.7), from what its
    /// computer reports: its terminal's live state first, else the state it reports.
    public var workStatus: WorkStatus {
        WorkStatus(live: live) ?? WorkStatus(sessionState: state, prState: prState)
    }

    /// The same, sharpened by what the app knows of driving it (hub-api.md §8.4): a prompt
    /// waiting for an answer needs the user, a message from the app running is working.
    public func workStatus(waitingPrompts: Int, commandRunning: Bool) -> WorkStatus {
        if waitingPrompts > 0 { return .needsYou }
        if commandRunning, workStatus != .needsYou { return .working }
        return workStatus
    }
}

extension AttentionItem {
    public var workStatus: WorkStatus { WorkStatus(item: self) }
}
