import Foundation

// Claude Code sessions uploaded by each computer (docs/hub-api.md §8). Their text is data
// written by people and models: shown, never acted on.

public enum SessionKind: String, LenientEnum, CaseIterable {
    case interactive
    case automation
    case unknown

    public static let unknownValue = SessionKind.unknown
}

public struct SessionPR: Codable, Hashable, Sendable {
    /// `owner/name`; `nil` when the uploader could not tell the PR's repo.
    public var repo: String?
    public var number: Int
    public var url: String?
    /// The PR's id in `GET /dev` and its state (`open`, `merged`, `closed`): `nil` from an
    /// older hub, or for a PR the dev activity does not follow (§8.3).
    public var id: String?
    public var status: String?
    public var title: String?
    /// Linked by hand (§8.8); `false` from an older hub and for the automatic links.
    public var manual: Bool

    public init(
        repo: String?, number: Int, url: String? = nil, id: String? = nil, status: String? = nil,
        title: String? = nil, manual: Bool = false
    ) {
        self.repo = repo
        self.number = number
        self.url = url
        self.id = id
        self.status = status
        self.title = title
        self.manual = manual
    }

    enum CodingKeys: String, CodingKey {
        case repo, number, url, id, status, title, manual
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        repo = try? c.decodeIfPresent(String.self, forKey: .repo)
        number = try c.decode(Int.self, forKey: .number)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        id = try? c.decodeIfPresent(String.self, forKey: .id)
        status = try? c.decodeIfPresent(String.self, forKey: .status)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        manual = (try? c.decodeIfPresent(Bool.self, forKey: .manual)) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(repo, forKey: .repo)
        try c.encode(number, forKey: .number)
        try c.encodeIfPresent(url, forKey: .url)
        try c.encodeIfPresent(id, forKey: .id)
        try c.encodeIfPresent(status, forKey: .status)
        try c.encodeIfPresent(title, forKey: .title)
        if manual { try c.encode(true, forKey: .manual) }
    }

    /// The same PR as another link of the session: by repository (whatever its case) and number.
    public func names(repo other: String?, number otherNumber: Int) -> Bool {
        number == otherNumber && (repo ?? "").caseInsensitiveCompare(other ?? "") == .orderedSame
    }

    /// `acme/widgets #412`, or `#12` alone without a repo.
    public var label: String {
        guard let repo = repo?.trimmingCharacters(in: .whitespaces), !repo.isEmpty else { return "#\(number)" }
        return "\(repo) #\(number)"
    }
}

public struct SessionSummary: Codable, Hashable, Sendable, Identifiable, SpaceScoped {
    public var id: String
    public var space: Space
    public var kind: SessionKind
    public var machine: String
    public var repo: String?
    public var worktree: String?
    public var branch: String?
    /// The custom title, else the AI title, else the first typed prompt; `nil` for a session
    /// whose upload holds none of them (a resumed one, a sub-agent stream sent first).
    public var title: String?
    public var lastPrompt: String?
    /// The start of Claude's latest reply, redacted and cut by the hub (§8.3 `last_reply`,
    /// feature `sessions_last_reply`); `nil` from an older hub or before any reply.
    public var lastReply: String?
    public var entrypoint: String?
    public var version: String?
    public var startedAt: Date?
    public var lastAt: Date?
    public var messages: Int
    public var prompts: Int
    public var prs: [SessionPR]
    /// The latest of `prs`, the one the session is named after; `nil` from an older hub.
    public var pr: SessionPR?
    /// `open` while one of its PRs is open, `done` once every one is merged or closed.
    public var prState: String?
    /// Open now on its computer.
    public var open: Bool
    /// Where it stands, as its computer reports it (the coder: `running`, `waiting`,
    /// `silent`, `cut`); `nil` for a computer that reports none.
    public var state: String?
    /// Sub-agents launched in it.
    public var agents: Int
    /// Those still working (§8.3 `agents_working`); `nil` from an older hub.
    public var agentsWorking: Int?
    /// Where the session opens in the Claude app, once its runner opened it under Remote
    /// Control (§8.3 `remote_control_url`); `nil` otherwise and from an older hub.
    public var remoteControlURL: String?
    /// The issue or pull request it was started from (feature `sessions_from_issue`); `nil` otherwise.
    public var source: SessionSource?
    /// Tokens, estimated cost and edited lines (§8.3); `nil` from an older hub or when its
    /// computer did not count them.
    public var usage: SessionUsage?
    /// What a terminal session's hooks said last (§8.3 `live`, feature `sessions_live_state`);
    /// `nil` from an older hub, or once the hub let it expire.
    public var live: SessionLive?
    /// The session's folder on its computer (§8.3 `cwd`); `nil` from an older hub.
    public var cwd: String?
    /// The coding agent (`claude`, `codex`), feature `sessions_agents`; `nil` from an older hub,
    /// which means Claude Code.
    public var agent: String?
    /// The agent's own id when the hub named the session first (a Codex thread started from
    /// the app); `nil` when it is `id`.
    public var nativeID: String?
    /// Kept on the hub (feature `sessions_manage`, §8.3); `nil` from an older hub.
    public var pinned: Bool?
    public var archived: Bool?
    /// The line the user gave for what done means, shown on the session.
    public var doneMeans: String?
    public var hasNote: Bool?
    /// What the session says of itself (§8.20, feature `sessions_status`): one line of text the
    /// agent wrote, the phase it set (`todo`, `in_progress`, `in_review`, `done`) and when;
    /// `nil` until it says something and from an older hub.
    public var statusLine: String?
    public var phase: String?
    public var statusAt: Date?
    /// The session that started this one, and how many workers it started itself (§8.24, feature
    /// `sessions_workers`); `nil` for neither and from an older hub.
    public var workerOf: SessionWorkerLink?
    public var workers: SessionWorkerCount?

    public var isPinned: Bool { pinned == true }
    public var isArchived: Bool { archived == true }

    public init(
        id: String, space: Space = .pro, kind: SessionKind = .interactive, machine: String, repo: String? = nil,
        worktree: String? = nil, branch: String? = nil, title: String? = nil, lastPrompt: String? = nil,
        entrypoint: String? = nil, version: String? = nil, startedAt: Date? = nil, lastAt: Date? = nil,
        messages: Int = 0, prompts: Int = 0, prs: [SessionPR] = [], pr: SessionPR? = nil, prState: String? = nil,
        open: Bool = false, state: String? = nil, agents: Int = 0, usage: SessionUsage? = nil,
        live: SessionLive? = nil, lastReply: String? = nil, cwd: String? = nil, agent: String? = nil,
        nativeID: String? = nil, agentsWorking: Int? = nil, remoteControlURL: String? = nil,
        pinned: Bool? = nil, archived: Bool? = nil, doneMeans: String? = nil, hasNote: Bool? = nil,
        source: SessionSource? = nil, statusLine: String? = nil, phase: String? = nil, statusAt: Date? = nil,
        workerOf: SessionWorkerLink? = nil, workers: SessionWorkerCount? = nil
    ) {
        self.workerOf = workerOf
        self.workers = workers
        self.statusLine = statusLine
        self.phase = phase
        self.statusAt = statusAt
        self.pinned = pinned
        self.archived = archived
        self.doneMeans = doneMeans
        self.hasNote = hasNote
        self.source = source
        self.remoteControlURL = remoteControlURL
        self.agentsWorking = agentsWorking
        self.agent = agent
        self.nativeID = nativeID
        self.cwd = cwd
        self.lastReply = lastReply
        self.usage = usage
        self.live = live
        self.id = id
        self.space = space
        self.kind = kind
        self.machine = machine
        self.repo = repo
        self.worktree = worktree
        self.branch = branch
        self.title = title
        self.lastPrompt = lastPrompt
        self.entrypoint = entrypoint
        self.version = version
        self.startedAt = startedAt
        self.lastAt = lastAt
        self.messages = messages
        self.prompts = prompts
        self.prs = prs
        self.pr = pr
        self.prState = prState
        self.open = open
        self.state = state
        self.agents = agents
    }

    enum CodingKeys: String, CodingKey {
        case id, space, kind, machine, repo, worktree, branch, title, entrypoint, version
        case messages, prompts, prs, pr, open, state, agents, usage, live, cwd, agent, pinned, archived
        case source, phase, workers
        case workerOf = "worker_of"
        case statusLine = "status_line"
        case statusAt = "status_at"
        case doneMeans = "done_means"
        case hasNote = "has_note"
        case nativeID = "native_id"
        case agentsWorking = "agents_working"
        case remoteControlURL = "remote_control_url"
        case prState = "pr_state"
        case lastPrompt = "last_prompt"
        case lastReply = "last_reply"
        case startedAt = "started_at"
        case lastAt = "last_at"
    }

    /// Key of the French copy shown when `displayTitle` is `nil`.
    public static let untitledKey = "session.untitled"

    /// What a row shows as its title: the title, else the last prompt, else the place.
    /// `nil` only when none is known: the row shows `untitledKey`'s copy.
    public var displayTitle: String? {
        for candidate in [title, lastPrompt, place] {
            if let text = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                return text
            }
        }
        return nil
    }

    /// `cd <folder> && claude --resume <id>` (just `claude --resume <id>` without a folder), for
    /// "Copier la commande de reprise"; `nil` for an agent that reopens no session by its id.
    public var resumeCommand: String? {
        SessionResumeCommand.line(sessionID: resumeID, cwd: cwd, agent: agent)
    }

    /// The id the agent's own program knows the session by.
    public var resumeID: String { codingAgent == MachineAgent.claude ? id : (nativeID ?? id) }

    /// The session's link in the Claude app: an https link on claude.ai, or nothing. The hub
    /// checks it too; a link shown to open is checked where it is shown as well.
    public var claudeAppURL: URL? {
        guard let remoteControlURL, let url = URL(string: remoteControlURL), url.scheme?.lowercased() == "https",
              url.host()?.lowercased() == "claude.ai", url.user == nil
        else { return nil }
        return url
    }

    /// The phase the session set, when it is one of the four the hub knows.
    public var sessionPhase: SessionPhase? { phase.flatMap(SessionPhase.init(rawValue:)) }

    /// The line the session wrote of itself, trimmed; `nil` when blank.
    public var statusText: String? {
        guard let line = statusLine?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty else { return nil }
        return line
    }

    /// Whether the row has a phase or a line to show (§8.20).
    public var hasStatus: Bool { sessionPhase != nil || statusText != nil }

    /// The coding agent, Claude Code when the hub names none.
    public var codingAgent: String { agent ?? MachineAgent.claude }
    public var isCodex: Bool { agent == MachineAgent.codex }

    /// `lineup@hub-app`: the repo, with its worktree when there is one.
    public var place: String? {
        guard let repo else { return nil }
        return worktree.map { "\(repo)@\($0)" } ?? repo
    }
}

/// The phase a session sets for itself (§8.20, feature `sessions_status`). A phase this build
/// does not know is left out of the row rather than shown raw.
public enum SessionPhase: String, CaseIterable, Sendable {
    case todo
    case inProgress = "in_progress"
    case inReview = "in_review"
    case done
}

/// A terminal session's live state, as its computer's hooks report it at once (§8.3 `live`).
public enum SessionLiveState: String, LenientEnum, CaseIterable {
    case working
    case needsYou = "needs_you"
    case done
    case failed
    case unknown

    public static let unknownValue = SessionLiveState.unknown
}

/// Why a terminal session needs the user: a permission, a question, a plan, a sign-in, an
/// answer it waits for.
public enum SessionLiveReason: String, LenientEnum, CaseIterable {
    case permission
    case question
    case plan
    case auth
    case input
    case unknown

    public static let unknownValue = SessionLiveReason.unknown
}

/// What a session's terminal hooks said last (§8.3 `live`). Read leniently: a field of an
/// unexpected shape is left out, and an unknown state falls back on the session's own mapping.
public struct SessionLive: Codable, Hashable, Sendable {
    public var state: SessionLiveState
    public var reason: SessionLiveReason?
    /// The tool it asks about (`Bash`), for a permission.
    public var tool: String?
    /// When its computer saw it, and when this state began.
    public var at: Date?
    public var since: Date?

    public init(
        state: SessionLiveState, reason: SessionLiveReason? = nil, tool: String? = nil, at: Date? = nil,
        since: Date? = nil
    ) {
        self.state = state
        self.reason = reason
        self.tool = tool
        self.at = at
        self.since = since
    }

    enum CodingKeys: String, CodingKey { case state, reason, tool, at, since }

    public init(from decoder: any Decoder) throws {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
            self.init(state: .unknown)
            return
        }
        self.init(
            state: (try? c.decodeIfPresent(SessionLiveState.self, forKey: .state)) ?? .unknown,
            reason: (try? c.decodeIfPresent(SessionLiveReason.self, forKey: .reason)) ?? nil,
            tool: (try? c.decodeIfPresent(String.self, forKey: .tool)) ?? nil,
            at: (try? c.decodeIfPresent(Date.self, forKey: .at)) ?? nil,
            since: (try? c.decodeIfPresent(Date.self, forKey: .since)) ?? nil)
    }
}

/// A session's tokens and edited lines as its computer counted them, and their cost at the
/// API's list price (§8.3): an estimate, a plan is not billed by the token. Read leniently:
/// a field of an unexpected shape is left at its default, never failing the session.
public struct SessionUsage: Codable, Hashable, Sendable {
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheWriteTokens: Int
    /// `nil` when no model of the session has a known price.
    public var costUSD: Double?
    /// Some tokens are of a model without a price.
    public var unpriced: Bool
    /// Part of the session was sent before its computer counted.
    public var partial: Bool
    public var models: [String]
    public var linesAdded: Int
    public var linesRemoved: Int
    /// The session's estimated share of each plan window, by kind (`five_hour`, `seven_day`);
    /// empty when no reading covers it (or the hub predates it): no share is shown, never 0.
    public var quota: [String: QuotaShare]
    /// The prompt size of the last response against its window; `nil` when not reported.
    public var context: ContextFill?

    public init(
        inputTokens: Int = 0, outputTokens: Int = 0, cacheReadTokens: Int = 0, cacheWriteTokens: Int = 0,
        costUSD: Double? = nil, unpriced: Bool = false, partial: Bool = false, models: [String] = [],
        linesAdded: Int = 0, linesRemoved: Int = 0, quota: [String: QuotaShare] = [:], context: ContextFill? = nil
    ) {
        self.context = context
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.costUSD = costUSD
        self.unpriced = unpriced
        self.partial = partial
        self.models = models
        self.linesAdded = linesAdded
        self.linesRemoved = linesRemoved
        self.quota = quota
    }

    enum CodingKeys: String, CodingKey {
        case unpriced, partial, models, quota, context
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case cacheReadTokens = "cache_read_tokens"
        case cacheWriteTokens = "cache_write_tokens"
        case costUSD = "cost_usd"
        case linesAdded = "lines_added"
        case linesRemoved = "lines_removed"
    }

    public init(from decoder: any Decoder) throws {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
            self.init()
            return
        }
        func int(_ key: CodingKeys) -> Int { max(0, (try? c.decodeIfPresent(Int.self, forKey: key)) ?? 0) }
        self.init(
            inputTokens: int(.inputTokens), outputTokens: int(.outputTokens), cacheReadTokens: int(.cacheReadTokens),
            cacheWriteTokens: int(.cacheWriteTokens), costUSD: (try? c.decodeIfPresent(Double.self, forKey: .costUSD)) ?? nil,
            unpriced: (try? c.decodeIfPresent(Bool.self, forKey: .unpriced)) ?? false,
            partial: (try? c.decodeIfPresent(Bool.self, forKey: .partial)) ?? false,
            models: (try? c.decodeIfPresent([String].self, forKey: .models)) ?? [],
            linesAdded: int(.linesAdded), linesRemoved: int(.linesRemoved),
            quota: (try? c.decodeIfPresent([String: QuotaShare].self, forKey: .quota)) ?? [:],
            context: (try? c.decodeIfPresent(ContextFill.self, forKey: .context)) ?? nil)
    }

    /// Whether the row has anything to show: a share, an API equivalent, or lines changed.
    public var isShown: Bool { !quota.isEmpty || costUSD != nil || unpriced || linesAdded > 0 || linesRemoved > 0 }

    /// The shares a row shows: the weekly one first, and the 5-hour one while that window is
    /// the tightest (or when it is the only one).
    public func quotaShown(tightest: String?) -> [(kind: String, share: QuotaShare)] {
        let kinds = ["seven_day", "five_hour"].filter { quota[$0] != nil }
        return kinds
            .filter { $0 == "seven_day" || $0 == tightest || !kinds.contains("seven_day") }
            .compactMap { kind in quota[kind].map { (kind, $0) } }
    }

    /// Every share the session has, weekly first.
    public var quotaAll: [(kind: String, share: QuotaShare)] {
        ["seven_day", "five_hour"].compactMap { kind in quota[kind].map { (kind, $0) } }
    }

    /// Some share leaves part of the session out.
    public var quotaPartial: Bool { quota.values.contains { $0.partial } }
}

/// How full a session's context window is (`usage.context`).
public struct ContextFill: Codable, Hashable, Sendable {
    public static let warnAtPercent = 80

    public var tokens: Int
    public var window: Int

    public init(tokens: Int, window: Int) {
        self.tokens = tokens
        self.window = window
    }

    enum CodingKeys: String, CodingKey { case tokens, window }

    /// A window that is not positive fails this one field only: the session's usage drops it.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tokens = max(0, try c.decode(Int.self, forKey: .tokens))
        window = try c.decode(Int.self, forKey: .window)
        guard window > 0 else {
            throw DecodingError.dataCorruptedError(forKey: .window, in: c, debugDescription: "window must be positive")
        }
    }

    /// 0 to 100, as a whole percentage.
    public var percent: Int { min(100, Int((Double(tokens) / Double(window) * 100).rounded())) }

    public var isWarning: Bool { percent >= Self.warnAtPercent }
}

/// A session's estimated share of one plan window (§8.3 `usage.quota`): percentage points
/// of the window, split from its rises by the price-weighted tokens of the sessions then.
public struct QuotaShare: Codable, Hashable, Sendable {
    public var share: Double
    /// Some of the session's responses no reading covers.
    public var partial: Bool

    public init(share: Double, partial: Bool = false) {
        self.share = share
        self.partial = partial
    }

    enum CodingKeys: String, CodingKey { case share, partial }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let share = try c.decode(Double.self, forKey: .share)
        guard share.isFinite, share >= 0 else {
            throw DecodingError.dataCorruptedError(forKey: .share, in: c, debugDescription: "A share is a number from 0.")
        }
        self.init(share: share, partial: (try? c.decodeIfPresent(Bool.self, forKey: .partial)) ?? false)
    }
}

/// A window of the Claude plan (§8.6): the share used and when it resets.
public struct PlanWindow: Codable, Hashable, Sendable, Identifiable {
    /// `five_hour` or `seven_day`; another is shown by its name.
    public var kind: String
    public var usedPercentage: Double
    public var resetsAt: Date
    /// On the overall gauge, the computer it was seen on.
    public var machine: String?

    public init(kind: String, usedPercentage: Double, resetsAt: Date, machine: String? = nil) {
        self.kind = kind
        self.usedPercentage = usedPercentage
        self.resetsAt = resetsAt
        self.machine = machine
    }

    public var id: String { kind }

    enum CodingKeys: String, CodingKey {
        case kind, machine
        case usedPercentage = "used_percentage"
        case resetsAt = "resets_at"
    }
}

/// One computer's windows, tightest first.
public struct MachinePlanUsage: Codable, Hashable, Sendable, Identifiable {
    public var machine: String
    public var observedAt: Date?
    /// `statusline` or `stream` (a session started from Lineup).
    public var source: String?
    public var windows: [PlanWindow]
    /// The account these windows were read for, when it is not the computer's own (runner 1.23,
    /// hub-api.md §8.27): an id, never a label the hub does not have.
    public var account: String?

    public init(
        machine: String, observedAt: Date? = nil, source: String? = nil, windows: [PlanWindow] = [], account: String? = nil
    ) {
        self.machine = machine
        self.observedAt = observedAt
        self.source = source
        self.windows = windows
        self.account = account
    }

    public var id: String { machine }

    enum CodingKeys: String, CodingKey {
        case machine, source, windows, account
        case observedAt = "observed_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        machine = try c.decode(String.self, forKey: .machine)
        account = (try? c.decodeIfPresent(String.self, forKey: .account)) ?? nil
        observedAt = (try? c.decodeIfPresent(Date.self, forKey: .observedAt)) ?? nil
        source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? nil
        let read = (try? c.decodeIfPresent([Lenient<PlanWindow>].self, forKey: .windows)) ?? []
        windows = read.compactMap(\.value)
    }
}

/// `GET /sessions/usage`: each computer's Claude plan, and over all of them the fullest of each window.
public struct PlanUsage: Codable, Hashable, Sendable {
    public struct Overall: Codable, Hashable, Sendable {
        public var windows: [PlanWindow]

        public init(windows: [PlanWindow] = []) { self.windows = windows }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let read = (try? c.decodeIfPresent([Lenient<PlanWindow>].self, forKey: .windows)) ?? []
            windows = read.compactMap(\.value)
        }

        enum CodingKeys: String, CodingKey { case windows }
    }

    public static let defaultWarnAt = 80.0

    public var warnAt: Double
    public var machines: [MachinePlanUsage]
    public var overall: Overall?
    /// The Codex plan's gauges (§8.6): the same object as this one, absent until a computer
    /// reported Codex limits (and from an older hub).
    public var codex: CodexPlanUsage?

    public init(
        warnAt: Double = PlanUsage.defaultWarnAt, machines: [MachinePlanUsage] = [], overall: Overall? = nil,
        codex: CodexPlanUsage? = nil
    ) {
        self.warnAt = warnAt
        self.machines = machines
        self.overall = overall
        self.codex = codex
    }

    enum CodingKeys: String, CodingKey {
        case machines, overall, codex
        case warnAt = "warn_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        warnAt = (try? c.decodeIfPresent(Double.self, forKey: .warnAt)) ?? Self.defaultWarnAt
        let read = (try? c.decodeIfPresent([Lenient<MachinePlanUsage>].self, forKey: .machines)) ?? []
        machines = read.compactMap(\.value)
        overall = (try? c.decodeIfPresent(Overall.self, forKey: .overall)) ?? nil
        codex = (try? c.decodeIfPresent(CodexPlanUsage.self, forKey: .codex)) ?? nil
    }

    /// What Sessions shows: nothing when no computer ever reported, « Usage unavailable »
    /// when no window is running, else the windows, fullest first.
    public enum State: Hashable, Sendable {
        case off
        case unavailable
        case windows([PlanWindow], warning: Bool)
    }

    public func state(now: Date) -> State {
        guard !machines.isEmpty else { return .off }
        let running = Self.running(overall?.windows ?? [], now: now)
        guard let first = running.first else { return .unavailable }
        return .windows(running, warning: first.usedPercentage >= warnAt)
    }

    /// The windows still running by this clock, fullest first (the weekly one first on a tie).
    public static func running(_ windows: [PlanWindow], now: Date) -> [PlanWindow] {
        windows.filter { $0.resetsAt > now }.sorted {
            $0.usedPercentage != $1.usedPercentage
                ? $0.usedPercentage > $1.usedPercentage : ($0.kind == "seven_day" && $1.kind != "seven_day")
        }
    }
}

/// The Codex plan (§8.6): `GET /sessions/usage`'s `codex`, the Claude plan's object without
/// `continuations`. `plan` reads it as a `PlanUsage` so one view and one rule serve both.
public struct CodexPlanUsage: Codable, Hashable, Sendable {
    public var warnAt: Double
    public var machines: [MachinePlanUsage]
    public var overall: PlanUsage.Overall?

    public init(warnAt: Double = PlanUsage.defaultWarnAt, machines: [MachinePlanUsage] = [], overall: PlanUsage.Overall? = nil) {
        self.warnAt = warnAt
        self.machines = machines
        self.overall = overall
    }

    enum CodingKeys: String, CodingKey {
        case machines, overall
        case warnAt = "warn_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        warnAt = (try? c.decodeIfPresent(Double.self, forKey: .warnAt)) ?? PlanUsage.defaultWarnAt
        let read = (try? c.decodeIfPresent([Lenient<MachinePlanUsage>].self, forKey: .machines)) ?? []
        machines = read.compactMap(\.value)
        overall = (try? c.decodeIfPresent(PlanUsage.Overall.self, forKey: .overall)) ?? nil
    }

    /// The same figures as a plan with no Codex part of its own.
    public var plan: PlanUsage { PlanUsage(warnAt: warnAt, machines: machines, overall: overall) }

    public func state(now: Date) -> PlanUsage.State { plan.state(now: now) }
}

/// One computer's status (§8.9): each figure is `nil` when its computer could not read it, never 0.
public struct ComputerStatus: Codable, Hashable, Sendable, Identifiable {
    public struct Battery: Codable, Hashable, Sendable {
        public var percent: Int
        public var charging: Bool
        public var plugged: Bool

        public init(percent: Int, charging: Bool = false, plugged: Bool = false) {
            self.percent = percent
            self.charging = charging
            self.plugged = plugged
        }
    }

    public struct Cpu: Codable, Hashable, Sendable {
        public var percent: Double
        public var cores: Int

        public init(percent: Double, cores: Int = 1) {
            self.percent = percent
            self.cores = cores
        }
    }

    /// Bytes: memory (`available`, what a program could take) and the volume holding the home folder (`free`).
    public struct Space: Codable, Hashable, Sendable {
        public var total: Int64
        public var free: Int64

        public init(total: Int64, free: Int64) {
            self.total = total
            self.free = free
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            total = try c.decode(Int64.self, forKey: .total)
            free = try c.decodeIfPresent(Int64.self, forKey: .free) ?? c.decode(Int64.self, forKey: .available)
        }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(total, forKey: .total)
            try c.encode(free, forKey: .free)
        }

        enum CodingKeys: String, CodingKey { case total, free, available }
    }

    public var machine: String
    /// `macos`, `linux`, `windows` or `other`.
    public var os: String
    public var observedAt: Date?
    public var battery: Battery?
    public var cpu: Cpu?
    public var memory: Space?
    public var disk: Space?
    public var uptimeSeconds: Int?
    /// The warnings that hold now (`disk_low`, `battery_low`); one a newer hub adds has no words here.
    public var warnings: [String]
    /// A session is open on that computer.
    public var running: Bool
    /// The client versions this computer runs, as it reported them; `nil` from an older hub or
    /// a client that never said.
    public var uploaderVersion: String?
    public var runnerVersion: String?
    /// What is behind the hub's expected versions: `uploader`, `runner`; empty from an older hub.
    public var needsUpdate: [String]
    /// Feature `computers_power` (§8.9): `running`, `asleep`, `online`, `offline`; `nil` from an older hub.
    public var state: String?
    /// Its latest report or runner poll; `nil` from an older hub.
    public var lastSeenAt: Date?
    /// Its runner asked within 90 s; `nil` from an older hub.
    public var runnerOnline: Bool?
    /// Set up in WAKE_DEVICES: the app offers Wake.
    public var wake: Bool
    /// The computer's own sleep switch (`on`, `off`); `nil` with no runner, one older than 1.8, or an older hub.
    public var sleep: String?
    /// Whether it keeps itself awake while a session runs (`on`, `off`: its own switch); `nil` with no runner,
    /// one older than 1.10, or an older hub.
    public var awake: String?

    public init(
        machine: String, os: String = "other", observedAt: Date? = nil, battery: Battery? = nil, cpu: Cpu? = nil,
        memory: Space? = nil, disk: Space? = nil, uptimeSeconds: Int? = nil, warnings: [String] = [], running: Bool = false,
        uploaderVersion: String? = nil, runnerVersion: String? = nil, needsUpdate: [String] = [],
        state: String? = nil, lastSeenAt: Date? = nil, runnerOnline: Bool? = nil, wake: Bool = false, sleep: String? = nil,
        awake: String? = nil
    ) {
        self.awake = awake
        self.state = state
        self.lastSeenAt = lastSeenAt
        self.runnerOnline = runnerOnline
        self.wake = wake
        self.sleep = sleep
        self.uploaderVersion = uploaderVersion
        self.runnerVersion = runnerVersion
        self.needsUpdate = needsUpdate
        self.machine = machine
        self.os = os
        self.observedAt = observedAt
        self.battery = battery
        self.cpu = cpu
        self.memory = memory
        self.disk = disk
        self.uptimeSeconds = uptimeSeconds
        self.warnings = warnings
        self.running = running
    }

    public var id: String { machine }

    enum CodingKeys: String, CodingKey {
        case machine, os, battery, cpu, memory, disk, warnings, running
        case observedAt = "observed_at"
        case uptimeSeconds = "uptime_seconds"
        case uploaderVersion = "uploader_version"
        case runnerVersion = "runner_version"
        case needsUpdate = "needs_update"
        case state, wake, sleep, awake
        case lastSeenAt = "last_seen_at"
        case runnerOnline = "runner_online"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        machine = try c.decode(String.self, forKey: .machine)
        os = (try? c.decodeIfPresent(String.self, forKey: .os)) ?? "other"
        observedAt = (try? c.decodeIfPresent(Date.self, forKey: .observedAt)) ?? nil
        battery = (try? c.decodeIfPresent(Battery.self, forKey: .battery)) ?? nil
        cpu = (try? c.decodeIfPresent(Cpu.self, forKey: .cpu)) ?? nil
        memory = (try? c.decodeIfPresent(Space.self, forKey: .memory)) ?? nil
        disk = (try? c.decodeIfPresent(Space.self, forKey: .disk)) ?? nil
        uptimeSeconds = (try? c.decodeIfPresent(Int.self, forKey: .uptimeSeconds)) ?? nil
        warnings = (try? c.decodeIfPresent([String].self, forKey: .warnings)) ?? []
        running = (try? c.decodeIfPresent(Bool.self, forKey: .running)) ?? false
        uploaderVersion = Self.version(c, .uploaderVersion)
        runnerVersion = Self.version(c, .runnerVersion)
        needsUpdate = (try? c.decodeIfPresent([String].self, forKey: .needsUpdate)) ?? []
        state = (try? c.decodeIfPresent(String.self, forKey: .state)) ?? nil
        lastSeenAt = (try? c.decodeIfPresent(Date.self, forKey: .lastSeenAt)) ?? nil
        runnerOnline = (try? c.decodeIfPresent(Bool.self, forKey: .runnerOnline)) ?? nil
        wake = (try? c.decodeIfPresent(Bool.self, forKey: .wake)) ?? false
        let switchState = (try? c.decodeIfPresent(String.self, forKey: .sleep)) ?? nil
        sleep = switchState == "on" || switchState == "off" ? switchState : nil
        let awakeState = (try? c.decodeIfPresent(String.self, forKey: .awake)) ?? nil
        awake = awakeState == "on" || awakeState == "off" ? awakeState : nil
    }

    private static func version(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> String? {
        let text = ((try? c.decodeIfPresent(String.self, forKey: key)) ?? nil)?.trimmingCharacters(in: .whitespaces)
        return text?.isEmpty == false ? text : nil
    }

    /// Something on this computer is behind what the hub expects.
    public var needsClientUpdate: Bool { !needsUpdate.isEmpty }

    /// The warnings the app has words for, in the order the hub gave them.
    public var knownWarnings: [Warning] { warnings.compactMap(Warning.init(rawValue:)) }

    public enum Warning: String, Hashable, Sendable {
        case diskLow = "disk_low"
        case batteryLow = "battery_low"
    }

    /// Memory in use as a share of the total, 0 to 100; `nil` when memory is unknown.
    public var memoryUsedPercent: Double? {
        guard let memory, memory.total > 0 else { return nil }
        return min(max(Double(memory.total - memory.free) / Double(memory.total) * 100, 0), 100)
    }

    /// The share of the disk in use, 0 to 100; `nil` when the disk is unknown.
    public var diskUsedPercent: Double? {
        guard let disk, disk.total > 0 else { return nil }
        return min(max(Double(disk.total - disk.free) / Double(disk.total) * 100, 0), 100)
    }
}

/// `GET /sessions/computers`: every computer that ever reported, by name.
public struct ComputersStatus: Codable, Hashable, Sendable {
    /// The client versions the hub expects; `nil` from an older hub.
    public struct ExpectedVersions: Codable, Hashable, Sendable {
        public var uploader: String?
        public var runner: String?

        public init(uploader: String? = nil, runner: String? = nil) {
            self.uploader = uploader
            self.runner = runner
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uploader = (try? c.decodeIfPresent(String.self, forKey: .uploader)) ?? nil
            runner = (try? c.decodeIfPresent(String.self, forKey: .runner)) ?? nil
        }

        enum CodingKeys: String, CodingKey { case uploader, runner }
    }

    public var computers: [ComputerStatus]
    public var expectedVersions: ExpectedVersions?

    public init(computers: [ComputerStatus] = [], expectedVersions: ExpectedVersions? = nil) {
        self.computers = computers
        self.expectedVersions = expectedVersions
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let read = (try? c.decodeIfPresent([Lenient<ComputerStatus>].self, forKey: .computers)) ?? []
        computers = read.compactMap(\.value)
        expectedVersions = (try? c.decodeIfPresent(ExpectedVersions.self, forKey: .expectedVersions)) ?? nil
    }

    enum CodingKeys: String, CodingKey {
        case computers
        case expectedVersions = "expected_versions"
    }
}

/// `GET /sessions/computers/{machine}` (feature `computers_power`, §8.9).
public struct ComputerAnswer: Codable, Hashable, Sendable {
    public var computer: ComputerStatus

    public init(computer: ComputerStatus) {
        self.computer = computer
    }
}

/// `POST /sessions/computers/{machine}/wake`: whether the computer answered.
public struct WakeResult: Codable, Hashable, Sendable {
    /// `awake` (it answered), `sent` (no address to tell), `silent` (no answer); another from a newer hub.
    public var machine: String
    public var outcome: String
    public var minutes: Int

    public init(machine: String, outcome: String, minutes: Int = 15) {
        self.machine = machine
        self.outcome = outcome
        self.minutes = minutes
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        machine = (try? c.decodeIfPresent(String.self, forKey: .machine)) ?? ""
        outcome = (try? c.decodeIfPresent(String.self, forKey: .outcome)) ?? "sent"
        minutes = (try? c.decodeIfPresent(Int.self, forKey: .minutes)) ?? 15
    }

    enum CodingKeys: String, CodingKey { case machine, outcome, minutes }
}

/// A request to put a computer to sleep, carried by its runner's poll (§8.9).
public struct SleepRequest: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var machine: String
    public var confirmed: Bool
    /// `queued`, `sleeping`, `refused`, `failed`, `expired`; another from a newer hub.
    public var state: String
    /// Why it was refused or failed, in the runner's or the hub's words (English).
    public var detail: String?
    public var createdAt: Date?
    public var endedAt: Date?

    public init(
        id: String, machine: String, confirmed: Bool = false, state: String = "queued", detail: String? = nil,
        createdAt: Date? = nil, endedAt: Date? = nil
    ) {
        self.id = id
        self.machine = machine
        self.confirmed = confirmed
        self.state = state
        self.detail = detail
        self.createdAt = createdAt
        self.endedAt = endedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        machine = (try? c.decodeIfPresent(String.self, forKey: .machine)) ?? ""
        confirmed = (try? c.decodeIfPresent(Bool.self, forKey: .confirmed)) ?? false
        state = (try? c.decodeIfPresent(String.self, forKey: .state)) ?? "queued"
        detail = (try? c.decodeIfPresent(String.self, forKey: .detail)) ?? nil
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
        endedAt = (try? c.decodeIfPresent(Date.self, forKey: .endedAt)) ?? nil
    }

    enum CodingKeys: String, CodingKey {
        case id, machine, confirmed, state, detail
        case createdAt = "created_at"
        case endedAt = "ended_at"
    }
}

/// `POST` and `GET /sessions/computers/{machine}/sleep`.
public struct SleepAnswer: Codable, Hashable, Sendable {
    public var sleep: SleepRequest?

    public init(sleep: SleepRequest?) {
        self.sleep = sleep
    }
}

/// `POST /sessions/computers/{machine}/sleep`'s body.
public struct SleepBody: Codable, Hashable, Sendable {
    /// The user confirmed although a session runs there.
    public var confirmed: Bool

    public init(confirmed: Bool) {
        self.confirmed = confirmed
    }
}

/// `POST /sessions/computers/{machine}/wake`'s body.
public struct WakeBody: Codable, Hashable, Sendable {
    public var minutes: Int?

    public init(minutes: Int? = nil) {
        self.minutes = minutes
    }
}

/// `GET /sessions`
public struct SessionsPage: Codable, Hashable, Sendable {
    public var sessions: [SessionSummary]
    public var nextCursor: String?
    public var sources: Sources

    public init(sessions: [SessionSummary] = [], nextCursor: String? = nil, sources: Sources = Sources()) {
        self.sessions = sessions
        self.nextCursor = nextCursor
        self.sources = sources
    }

    enum CodingKeys: String, CodingKey {
        case sessions, sources
        case nextCursor = "next_cursor"
    }
}

/// `GET /sessions/facets`: the filter chips and the list footer.
public struct SessionFacets: Codable, Hashable, Sendable {
    public struct Repo: Codable, Hashable, Sendable, Identifiable {
        public var repo: String
        public var sessions: Int

        public init(repo: String, sessions: Int) {
            self.repo = repo
            self.sessions = sessions
        }

        public var id: String { repo }
    }

    public var repos: [Repo]
    public var machines: [String]
    /// "Indexé depuis le 1er oct.": the first day uploaded, `nil` on an empty index.
    public var indexedSince: String?
    public var sessions: Int

    public init(repos: [Repo] = [], machines: [String] = [], indexedSince: String? = nil, sessions: Int = 0) {
        self.repos = repos
        self.machines = machines
        self.indexedSince = indexedSince
        self.sessions = sessions
    }

    enum CodingKeys: String, CodingKey {
        case repos, machines, sessions
        case indexedSince = "indexed_since"
    }

    public var indexedSinceDay: LocalDay? { indexedSince.flatMap { LocalDay($0) } }
}

/// One prompt of the transcript's "Sommaire".
public struct OutlineEntry: Codable, Hashable, Sendable, Identifiable {
    public var index: Int
    public var ts: Date?
    public var text: String

    public init(index: Int, ts: Date? = nil, text: String) {
        self.index = index
        self.ts = ts
        self.text = text
    }

    public var id: Int { index }
}

/// A sub-agent of a session, with its own stream.
public struct SessionAgent: Codable, Hashable, Sendable, Identifiable {
    /// `agent-<id>`, the `stream` of its messages.
    public var stream: String
    public var type: String?
    public var description: String?
    /// The index of the main-stream message that launched it.
    public var launchedAtIndex: Int?
    public var messages: Int
    /// Where it stands, read by the hub from the call that launched it (§8.3 `SessionAgent`);
    /// `nil` from an older hub, or when that call was never uploaded.
    public var state: SessionAgentState?
    /// The sub-agent that launched it; `nil` when the session itself did, and from an older hub.
    public var parent: String?
    public var startedAt: Date?
    public var lastAt: Date?
    /// Its latest tool call in words ("Bash: Run the tests").
    public var activity: String?

    public init(
        stream: String, type: String? = nil, description: String? = nil, launchedAtIndex: Int? = nil,
        messages: Int = 0, state: SessionAgentState? = nil, parent: String? = nil, startedAt: Date? = nil,
        lastAt: Date? = nil, activity: String? = nil
    ) {
        self.stream = stream
        self.type = type
        self.description = description
        self.launchedAtIndex = launchedAtIndex
        self.messages = messages
        self.state = state
        self.parent = parent
        self.startedAt = startedAt
        self.lastAt = lastAt
        self.activity = activity
    }

    enum CodingKeys: String, CodingKey {
        case stream, type, description, messages, state, parent, activity
        case launchedAtIndex = "launched_at_index"
        case startedAt = "started_at"
        case lastAt = "last_at"
    }

    public var id: String { stream }

    /// The state in the shared vocabulary: a sub-agent that stopped with its session, or whose
    /// state the hub does not say, is idle.
    public var workStatus: WorkStatus {
        switch state {
        case .working: .working
        case .done: .done
        case .failed: .failed
        case .stopped, .unknown, nil: .idle
        }
    }
}

/// Where a sub-agent stands (§8.3 `SessionAgent.state`).
public enum SessionAgentState: String, LenientEnum, CaseIterable {
    case working
    case done
    case failed
    /// Its session ended before it answered.
    case stopped
    case unknown

    public static let unknownValue = SessionAgentState.unknown
}

/// A sub-agent with the sub-agents it launched, for the tree a session shows.
public struct SessionAgentNode: Hashable, Sendable, Identifiable {
    public var agent: SessionAgent
    public var children: [SessionAgentNode]
    public var depth: Int

    public var id: String { agent.stream }

    /// The tree of `agents`, in the hub's order. A sub-agent whose parent is not listed (an
    /// older hub, a stream not uploaded yet) sits at the root; a cycle is cut there too.
    public static func tree(_ agents: [SessionAgent]) -> [SessionAgentNode] {
        let known = Set(agents.map(\.stream))
        func nodes(under parent: String?, depth: Int, seen: Set<String>) -> [SessionAgentNode] {
            agents.filter { agent in
                let its = agent.parent.flatMap { known.contains($0) && $0 != agent.stream ? $0 : nil }
                return its == parent && !seen.contains(agent.stream)
            }.map { agent in
                SessionAgentNode(
                    agent: agent, children: nodes(under: agent.stream, depth: depth + 1, seen: seen.union([agent.stream])),
                    depth: depth)
            }
        }
        let rooted = nodes(under: nil, depth: 0, seen: [])
        let placed = Set(rooted.flatMap(\.flattened).map(\.agent.stream))
        let orphans = agents.filter { !placed.contains($0.stream) }.map { SessionAgentNode(agent: $0, children: [], depth: 0) }
        return rooted + orphans
    }

    /// The node, then its descendants, depth first: the rows of the tree in order.
    public var flattened: [SessionAgentNode] { [self] + children.flatMap(\.flattened) }
}

extension [SessionAgent] {
    /// How many sub-agents stand in each state, for "1 en cours · 2 terminés".
    public func count(_ status: WorkStatus) -> Int { count { $0.workStatus == status } }

    /// The glyph of the whole group: working while one works, failed when one failed, done once
    /// all are, else idle.
    public var overallStatus: WorkStatus {
        if contains(where: { $0.workStatus == .working }) { return .working }
        if contains(where: { $0.workStatus == .failed }) { return .failed }
        if !isEmpty, allSatisfy({ $0.workStatus == .done }) { return .done }
        return .idle
    }
}

/// `GET /sessions/{id}`
public struct SessionDetail: Codable, Hashable, Sendable {
    public var session: SessionSummary
    public var outline: [OutlineEntry]
    public var agents: [SessionAgent]
    /// Claude's plan (§8.3 `plan`, feature `sessions_plan`); `nil` from an older hub, before the
    /// session made one, or when it does not read.
    public var plan: ClaudePlan?
    /// The session's Markdown note (feature `sessions_manage`); `nil` from an older hub.
    public var note: String?

    public init(
        session: SessionSummary, outline: [OutlineEntry] = [], agents: [SessionAgent] = [], plan: ClaudePlan? = nil,
        note: String? = nil
    ) {
        self.note = note
        self.session = session
        self.outline = outline
        self.agents = agents
        self.plan = plan
    }

    enum CodingKeys: String, CodingKey {
        case session, outline, agents, plan, note
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        note = try? c.decodeIfPresent(String.self, forKey: .note)
        session = try c.decode(SessionSummary.self, forKey: .session)
        outline = try c.decodeIfPresent([OutlineEntry].self, forKey: .outline) ?? []
        agents = try c.decodeIfPresent([SessionAgent].self, forKey: .agents) ?? []
        plan = (try? c.decodeIfPresent(ClaudePlan.self, forKey: .plan)) ?? nil
    }
}

/// What `PATCH /sessions/{id}` changes (§8.3, feature `sessions_manage`). A field left `nil` stays;
/// a title, note or line given as an empty string is taken back by the hub.
public struct SessionEdit: Codable, Hashable, Sendable {
    public var title: String?
    public var pinned: Bool?
    public var archived: Bool?
    public var note: String?
    public var doneMeans: String?

    public init(
        title: String? = nil, pinned: Bool? = nil, archived: Bool? = nil, note: String? = nil, doneMeans: String? = nil
    ) {
        self.title = title
        self.pinned = pinned
        self.archived = archived
        self.note = note
        self.doneMeans = doneMeans
    }

    enum CodingKeys: String, CodingKey {
        case title, pinned, archived, note
        case doneMeans = "done_means"
    }

    /// The summary as the hub will show it: the rename wins, the note's mark follows its text.
    public func applied(to session: SessionSummary) -> SessionSummary {
        var next = session
        if let title { next.title = title.isEmpty ? session.title : title }
        if let pinned { next.pinned = pinned }
        if let archived { next.archived = archived }
        if let note { next.hasNote = !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if let doneMeans { next.doneMeans = doneMeans.isEmpty ? nil : doneMeans }
        return next
    }
}

/// `PUT` / `DELETE /sessions/{id}/pr-links/…` (§8.8): the session's PRs as they now stand.
public struct SessionPrLinks: Codable, Hashable, Sendable {
    public var sessionID: String
    public var prs: [SessionPR]
    public var pr: SessionPR?
    public var prState: String?

    public init(sessionID: String, prs: [SessionPR] = [], pr: SessionPR? = nil, prState: String? = nil) {
        self.sessionID = sessionID
        self.prs = prs
        self.pr = pr
        self.prState = prState
    }

    enum CodingKeys: String, CodingKey {
        case prs, pr
        case sessionID = "session_id"
        case prState = "pr_state"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try c.decode(String.self, forKey: .sessionID)
        prs = try c.decodeIfPresent([SessionPR].self, forKey: .prs) ?? []
        pr = (try? c.decodeIfPresent(SessionPR.self, forKey: .pr)) ?? nil
        prState = try? c.decodeIfPresent(String.self, forKey: .prState)
    }
}

extension SessionSummary {
    /// `open` while one of the PRs is open, `done` once there are some and every one is merged or
    /// closed, else `nil` (none, or one whose state is not known): the hub's rule (§8.3).
    public static func prState(of prs: [SessionPR]) -> String? {
        let statuses = prs.map(\.status)
        if statuses.contains("open") { return "open" }
        if !statuses.isEmpty, statuses.allSatisfy({ $0 == "merged" || $0 == "closed" }) { return "done" }
        return nil
    }

    /// The PR as the hub will show it once linked by hand: after the others, and the one the
    /// session is named after (§8.8).
    public mutating func link(_ link: SessionPR) {
        prs.removeAll { $0.names(repo: link.repo, number: link.number) }
        var added = link
        added.manual = true
        prs.append(added)
        refreshPrs()
    }

    /// Without the PR, whoever linked it (§8.8).
    public mutating func unlink(repo: String?, number: Int) {
        prs.removeAll { $0.names(repo: repo, number: number) }
        refreshPrs()
    }

    /// Puts one PR's link back as it was (`previous` at `place`, or none) when the hub refused
    /// the write that changed it; the other links stay as they are now.
    public mutating func restore(_ previous: SessionPR?, at place: Int?, repo: String?, number: Int) {
        prs.removeAll { $0.names(repo: repo, number: number) }
        if let previous { prs.insert(previous, at: min(place ?? prs.count, prs.count)) }
        refreshPrs()
    }

    /// What the hub said the session's PRs are now.
    public mutating func apply(_ links: SessionPrLinks) {
        prs = links.prs
        pr = links.pr
        prState = links.prState
    }

    private mutating func refreshPrs() {
        pr = prs.last
        prState = Self.prState(of: prs)
    }
}

/// Where a step of Claude's plan stands.
public enum PlanStepStatus: String, LenientEnum, CaseIterable {
    case pending
    case inProgress = "in_progress"
    case completed
    case unknown

    public static let unknownValue = PlanStepStatus.unknown
}

/// One step of Claude's plan: its words, what Claude says while on it, where it stands.
public struct PlanStep: Codable, Hashable, Sendable, Identifiable {
    /// The task's number for a task list; `nil` for a to-do list.
    public var taskID: String?
    public var text: String
    /// "Running the tests": shown in place of the text while the step is in progress.
    public var active: String?
    public var status: PlanStepStatus
    /// Its place in the plan, for identity in a list.
    public var position: Int = 0

    public init(taskID: String? = nil, text: String, active: String? = nil, status: PlanStepStatus, position: Int = 0) {
        self.taskID = taskID
        self.text = text
        self.active = active
        self.status = status
        self.position = position
    }

    enum CodingKeys: String, CodingKey {
        case taskID = "id"
        case text, active, status
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        taskID = try? c.decodeIfPresent(String.self, forKey: .taskID)
        active = (try? c.decodeIfPresent(String.self, forKey: .active)).flatMap { $0 }
        status = (try? c.decodeIfPresent(PlanStepStatus.self, forKey: .status)) ?? .pending
    }

    public var id: String { taskID.map { "task-\($0)" } ?? "step-\(position)" }

    /// What the row says: what Claude does while the step is in progress, else the step.
    public var shownText: String {
        if status == .inProgress, let active, !active.trimmingCharacters(in: .whitespaces).isEmpty { return active }
        return text
    }
}

/// Claude's plan on a coding session (§8.3 `plan`): its to-do list or its tasks, the steps in
/// order. Not a workout's `SessionPlan`.
public struct ClaudePlan: Codable, Hashable, Sendable {
    /// `todo` or `tasks`; another value a later hub adds reads the same.
    public var source: String
    public var steps: [PlanStep]
    /// A run's live activity sent it last, before the uploader's next batch.
    public var live: Bool

    public init(source: String = "todo", steps: [PlanStep], live: Bool = false) {
        self.source = source
        self.steps = steps.enumerated().map { index, step in
            var step = step
            step.position = index
            return step
        }
        self.live = live
    }

    enum CodingKeys: String, CodingKey {
        case source, steps, live, done, total
        case inProgress = "in_progress"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let steps = c.lossy(PlanStep.self, .steps).filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        self.init(
            source: (try? c.decodeIfPresent(String.self, forKey: .source)) ?? "todo",
            steps: steps,
            live: (try? c.decodeIfPresent(Bool.self, forKey: .live)) ?? false
        )
    }

    /// The counts the hub sends are written back from the steps, so a plan round-trips.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(source, forKey: .source)
        try c.encode(steps, forKey: .steps)
        try c.encode(live, forKey: .live)
        try c.encode(done, forKey: .done)
        try c.encode(inProgress, forKey: .inProgress)
        try c.encode(total, forKey: .total)
    }

    public var done: Int { steps.count { $0.status == .completed } }
    public var inProgress: Int { steps.count { $0.status == .inProgress } }
    public var total: Int { steps.count }

    /// The step Claude is on: the first in progress.
    public var current: PlanStep? { steps.first { $0.status == .inProgress } }

    /// The strip's glyph: working while a step is in progress, done once all are, else idle.
    public var workStatus: WorkStatus {
        if inProgress > 0 { return .working }
        return !steps.isEmpty && done == total ? .done : .idle
    }
}

public enum MessageRole: String, LenientEnum, CaseIterable {
    case user
    case assistant
    case marker
    case tool
    case unknown

    public static let unknownValue = MessageRole.unknown
}

public enum MessageKind: String, LenientEnum, CaseIterable {
    case prompt
    case command
    case shell
    /// The output of a shell command sent from the app, right after the command (`ok` says
    /// whether it exited 0). The output of a `!` typed in a terminal is never sent.
    case shellOutput = "shell_output"
    case text
    /// Consecutive tool calls of one turn, folded by the server.
    case tools
    case question
    case plan
    case compact
    case turn
    case away
    case unknown

    public static let unknownValue = MessageKind.unknown
}

public enum MessageOrigin: String, LenientEnum, CaseIterable {
    case human
    case system
    case sdk
    case unknown

    public static let unknownValue = MessageOrigin.unknown
}

/// The sub-agent a tool call launched.
public struct MessageAgent: Codable, Hashable, Sendable {
    public var stream: String
    public var type: String?
    public var description: String?

    public init(stream: String, type: String? = nil, description: String? = nil) {
        self.stream = stream
        self.type = type
        self.description = description
    }
}

public struct ToolCall: Codable, Hashable, Sendable {
    /// `nil` when the uploaded line named no tool.
    public var name: String?
    /// A short safe label: the tool's description, its file, or its command's first line.
    public var label: String?
    /// `nil` while no result came back.
    public var ok: Bool?
    public var agent: MessageAgent?

    public init(name: String?, label: String? = nil, ok: Bool? = nil, agent: MessageAgent? = nil) {
        self.name = name
        self.label = label
        self.ok = ok
        self.agent = agent
    }
}

public struct Message: Codable, Hashable, Sendable, Identifiable {
    /// Position in the folded view of its stream; stable as the stream grows.
    public var index: Int
    public var ts: Date?
    public var role: MessageRole
    public var kind: MessageKind
    public var text: String?
    public var origin: MessageOrigin?
    /// Images pasted with a prompt, dropped on upload.
    public var images: Int
    public var tools: [ToolCall]?
    public var agent: MessageAgent?
    /// A `turn` marker's length.
    public var durationMS: Int?
    /// A `shell_output`'s exit status was 0; `nil` on the other kinds and from an older hub.
    public var ok: Bool?
    /// A prompt's id for a rewind or a fork (hub-api.md §8.25); `nil` on the other kinds and from an
    /// older hub.
    public var uuid: String?

    public init(
        index: Int, ts: Date? = nil, role: MessageRole, kind: MessageKind, text: String? = nil,
        origin: MessageOrigin? = nil, images: Int = 0, tools: [ToolCall]? = nil, agent: MessageAgent? = nil,
        durationMS: Int? = nil, ok: Bool? = nil, uuid: String? = nil
    ) {
        self.uuid = uuid
        self.ok = ok
        self.index = index
        self.ts = ts
        self.role = role
        self.kind = kind
        self.text = text
        self.origin = origin
        self.images = images
        self.tools = tools
        self.agent = agent
        self.durationMS = durationMS
    }

    enum CodingKeys: String, CodingKey {
        case index, ts, role, kind, text, origin, images, tools, agent, ok, uuid
        case durationMS = "duration_ms"
    }

    public var id: Int { index }

    /// "14 outils · Bash 6 · Edit 4 · Read 4": each tool's count, most used first. A call
    /// without a name counts under an empty name.
    public var toolCounts: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for tool in tools ?? [] {
            let name = tool.name ?? ""
            if counts[name] == nil { order.append(name) }
            counts[name, default: 0] += 1
        }
        return order
            .map { ($0, counts[$0] ?? 0) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : order.firstIndex(of: $0.0)! < order.firstIndex(of: $1.0)! }
    }
}

extension Message {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = try c.decode(Int.self, forKey: .index)
        ts = try c.decodeIfPresent(Date.self, forKey: .ts)
        role = try c.decode(MessageRole.self, forKey: .role)
        kind = try c.decode(MessageKind.self, forKey: .kind)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        origin = try c.decodeIfPresent(MessageOrigin.self, forKey: .origin)
        images = try c.decodeIfPresent(Int.self, forKey: .images) ?? 0
        tools = try c.decodeIfPresent([ToolCall].self, forKey: .tools)
        agent = try c.decodeIfPresent(MessageAgent.self, forKey: .agent)
        durationMS = try c.decodeIfPresent(Int.self, forKey: .durationMS)
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? nil
        uuid = (try? c.decodeIfPresent(String.self, forKey: .uuid)) ?? nil
    }
}

/// `GET /sessions/{id}/messages`: one page of a stream.
public struct MessagesPage: Codable, Hashable, Sendable {
    public var messages: [Message]
    /// `nil` on an empty page.
    public var firstIndex: Int?
    public var lastIndex: Int?
    /// Messages in the whole stream.
    public var total: Int

    public init(messages: [Message] = [], firstIndex: Int? = nil, lastIndex: Int? = nil, total: Int? = nil) {
        self.messages = messages
        self.firstIndex = firstIndex ?? messages.first?.index
        self.lastIndex = lastIndex ?? messages.last?.index
        self.total = total ?? messages.count
    }

    enum CodingKeys: String, CodingKey {
        case messages, total
        case firstIndex = "first_index"
        case lastIndex = "last_index"
    }

    public var hasEarlier: Bool { (firstIndex ?? 0) > 0 }
    public var hasLater: Bool { (lastIndex ?? -1) < total - 1 }
}

public struct SearchHit: Codable, Hashable, Sendable, Identifiable {
    public var index: Int
    public var stream: String
    public var role: MessageRole
    public var ts: Date?
    /// The matched words are between `«` and `»`; see `HighlightedText`.
    public var snippet: String

    public init(index: Int, stream: String = "main", role: MessageRole, ts: Date? = nil, snippet: String) {
        self.index = index
        self.stream = stream
        self.role = role
        self.ts = ts
        self.snippet = snippet
    }

    public var id: String { "\(stream):\(index)" }
}

public struct SessionSearchResult: Codable, Hashable, Sendable, Identifiable {
    public var session: SessionSummary
    public var hits: [SearchHit]

    public init(session: SessionSummary, hits: [SearchHit] = []) {
        self.session = session
        self.hits = hits
    }

    public var id: String { session.id }
}

/// `GET /sessions/search`
public struct SessionSearch: Codable, Hashable, Sendable {
    public var q: String
    public var totalMessages: Int
    public var totalSessions: Int
    public var results: [SessionSearchResult]
    public var nextCursor: String?

    public init(
        q: String, totalMessages: Int = 0, totalSessions: Int = 0, results: [SessionSearchResult] = [],
        nextCursor: String? = nil
    ) {
        self.q = q
        self.totalMessages = totalMessages
        self.totalSessions = totalSessions
        self.results = results
        self.nextCursor = nextCursor
    }

    enum CodingKeys: String, CodingKey {
        case q, results
        case totalMessages = "total_messages"
        case totalSessions = "total_sessions"
        case nextCursor = "next_cursor"
    }
}

/// A snippet split at the server's `«` `»` marks, which are never shown (DESIGN §6.7).
public struct HighlightedText: Hashable, Sendable {
    public struct Run: Hashable, Sendable {
        public var text: String
        public var isMatch: Bool

        public init(text: String, isMatch: Bool) {
            self.text = text
            self.isMatch = isMatch
        }
    }

    public var runs: [Run]

    public init(marked: String) {
        var runs: [Run] = []
        var current = ""
        var inMatch = false
        for character in marked {
            if character == "«" || character == "»" {
                if !current.isEmpty { runs.append(Run(text: current, isMatch: inMatch)) }
                current = ""
                inMatch = character == "«"
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { runs.append(Run(text: current, isMatch: inMatch)) }
        self.runs = runs
    }

    public var plain: String { runs.map(\.text).joined() }
}

/// `PUT /sessions/open` answer (uploader).
public struct OpenSessions: Codable, Hashable, Sendable {
    public var machine: String
    public var open: [String]

    public init(machine: String, open: [String]) {
        self.machine = machine
        self.open = open
    }
}

/// `POST /sessions/ingest` answer (uploader).
public struct IngestResult: Codable, Hashable, Sendable {
    public var sessionID: String
    public var stream: String
    public var nextLine: Int
    public var stored: Int

    public init(sessionID: String, stream: String, nextLine: Int, stored: Int) {
        self.sessionID = sessionID
        self.stream = stream
        self.nextLine = nextLine
        self.stored = stored
    }

    enum CodingKeys: String, CodingKey {
        case stream, stored
        case sessionID = "session_id"
        case nextLine = "next_line"
    }
}
