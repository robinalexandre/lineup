import Foundation

// Automations (docs/hub-api.md §34): a prompt of the user's, sent by the server on a schedule or
// when something happens, to a coding session on one of their computers or to a coding job.
// Every answer is read leniently: a target, trigger, cause or state a later hub adds reads as
// `unknown`, a field of an unexpected shape falls back to its default, and one bad item never
// costs a list the others.

public enum AutomationTargetKind: String, LenientEnum, CaseIterable {
    case session
    /// A message into a session that exists (a hub with the `continue` capability).
    case continueSession = "continue"
    case job
    case unknown

    public static let unknownValue = AutomationTargetKind.unknown
    public static let offered: [AutomationTargetKind] = [.session, .continueSession, .job]
}

public enum AutomationTriggerKind: String, LenientEnum, CaseIterable {
    case schedule
    case checkFailed = "check_failed"
    case issueLabeled = "issue_labeled"
    case webhook
    /// One of the `AutomationGithubEvent`s; the wire names the event itself.
    case github
    case unknown

    public static let unknownValue = AutomationTriggerKind.unknown
    public static let offered: [AutomationTriggerKind] = [.schedule, .checkFailed, .issueLabeled, .webhook, .github]
}

/// The GitHub events a trigger may wait for, each with optional filters (docs/hub-api.md §34).
public enum AutomationGithubEvent: String, CaseIterable, Hashable, Sendable {
    case prOpened = "pr_opened"
    case prReady = "pr_ready"
    case prMerged = "pr_merged"
    case prClosed = "pr_closed"
    case prConflicted = "pr_conflicted"
    case checkPassed = "check_passed"
    case reviewSubmitted = "review_submitted"
    case reviewRequested = "review_requested"
    case issueOpened = "issue_opened"
    case issueAssigned = "issue_assigned"
    case issueMentioned = "issue_mentioned"
    case deploymentFinished = "deployment_finished"
}

/// Where a run goes: a new session in a folder of one computer, or a coding job on a repository.
public enum AutomationTarget: Hashable, Sendable {
    /// `mode` is `default`, `acceptEdits` or `plan`, or one a later hub adds, kept as named.
    case session(machine: String, repo: String, branch: String?, mode: String)
    /// A message into the session `sessionID`, in `mode`.
    case continueSession(sessionID: String, mode: String)
    /// `repo` is `owner/name`; `complexity` is `simple`, `normal` or `complex`.
    case job(repo: String, complexity: String)
    /// A kind this build does not know, kept as named; never sent back.
    case unknown(kind: String)

    public var kind: AutomationTargetKind {
        switch self {
        case .session: .session
        case .continueSession: .continueSession
        case .job: .job
        case .unknown: .unknown
        }
    }
}

extension AutomationTarget: Codable {
    enum CodingKeys: String, CodingKey {
        case kind, machine, repo, branch, mode, complexity, precheck, agent
        case sessionID = "session_id"
        case precheckDigest = "precheck_digest"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        func text(_ key: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: key)) ?? "" }
        switch AutomationTargetKind(rawValue: raw) ?? .unknown {
        case .session:
            let branch = text(.branch)
            let mode = text(.mode)
            self = .session(
                machine: text(.machine), repo: text(.repo), branch: branch.isEmpty ? nil : branch,
                mode: mode.isEmpty ? "default" : mode)
        case .continueSession:
            let mode = text(.mode)
            self = .continueSession(sessionID: text(.sessionID), mode: mode.isEmpty ? "default" : mode)
        case .job:
            let complexity = text(.complexity)
            self = .job(repo: text(.repo), complexity: complexity.isEmpty ? "normal" : complexity)
        case .unknown:
            self = .unknown(kind: raw)
        }
    }

    /// What `POST` and `PATCH` take: the kind and its own fields, nothing the hub adds.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .session(let machine, let repo, let branch, let mode):
            try c.encode("session", forKey: .kind)
            try c.encode(machine, forKey: .machine)
            try c.encode(repo, forKey: .repo)
            try c.encodeIfPresent(branch, forKey: .branch)
            try c.encode(mode, forKey: .mode)
        case .continueSession(let sessionID, let mode):
            try c.encode("continue", forKey: .kind)
            try c.encode(sessionID, forKey: .sessionID)
            try c.encode(mode, forKey: .mode)
        case .job(let repo, let complexity):
            try c.encode("job", forKey: .kind)
            try c.encode(repo, forKey: .repo)
            try c.encode(complexity, forKey: .complexity)
        case .unknown(let kind):
            try c.encode(kind, forKey: .kind)
        }
    }
}

/// What starts a run.
public enum AutomationTrigger: Hashable, Sendable {
    /// A cron line in the server's time zone; `nextAt` is null while the automation is off or
    /// no scheduler runs there.
    case schedule(cron: String, nextAt: Date?)
    /// A required check newly failing on a pull request, or a workflow run newly failed; `check`
    /// narrows it to one name.
    case checkFailed(repo: String, check: String?)
    case issueLabeled(repo: String, label: String)
    /// `url` is where the sender posts; its secret is shown once, when it is made.
    case webhook(url: String?)
    /// A GitHub event; a `nil` filter is any, `authorMe` limits it to what the user wrote.
    case github(event: AutomationGithubEvent, repo: String?, branch: String?, label: String?, authorMe: Bool)
    case unknown(kind: String)

    public var kind: AutomationTriggerKind {
        switch self {
        case .schedule: .schedule
        case .checkFailed: .checkFailed
        case .issueLabeled: .issueLabeled
        case .webhook: .webhook
        case .github: .github
        case .unknown: .unknown
        }
    }

    /// Runs it starts come from outside: their facts are data, and a session runs asking first.
    public var isEvent: Bool {
        switch self {
        case .checkFailed, .issueLabeled, .webhook, .github: true
        case .schedule, .unknown: false
        }
    }

    public var nextAt: Date? {
        if case .schedule(_, let nextAt) = self { return nextAt }
        return nil
    }
}

extension AutomationTrigger: Codable {
    enum CodingKeys: String, CodingKey {
        case kind, cron, repo, check, label, url, branch
        case nextAt = "next_at"
        case authorMe = "author_me"
        case graceMinutes = "grace_minutes"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        func text(_ key: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: key)) ?? "" }
        if let event = AutomationGithubEvent(rawValue: raw) {
            func filter(_ key: CodingKeys) -> String? { text(key).isEmpty ? nil : text(key) }
            self = .github(
                event: event, repo: filter(.repo), branch: filter(.branch), label: filter(.label),
                authorMe: (try? c.decodeIfPresent(Bool.self, forKey: .authorMe)) ?? false)
            return
        }
        switch AutomationTriggerKind(rawValue: raw) ?? .unknown {
        case .github:
            self = .unknown(kind: raw)
        case .schedule:
            self = .schedule(cron: text(.cron), nextAt: (try? c.decodeIfPresent(Date.self, forKey: .nextAt)))
        case .checkFailed:
            let check = text(.check)
            self = .checkFailed(repo: text(.repo), check: check.isEmpty ? nil : check)
        case .issueLabeled:
            self = .issueLabeled(repo: text(.repo), label: text(.label))
        case .webhook:
            let url = text(.url)
            self = .webhook(url: url.isEmpty ? nil : url)
        case .unknown:
            self = .unknown(kind: raw)
        }
    }

    /// What `POST` and `PATCH` take. `next_at` and `url` are the hub's: a trigger the app builds
    /// has neither, so they are only written back when they were read.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .schedule(let cron, let nextAt):
            try c.encode("schedule", forKey: .kind)
            try c.encode(cron, forKey: .cron)
            try c.encodeIfPresent(nextAt, forKey: .nextAt)
        case .checkFailed(let repo, let check):
            try c.encode("check_failed", forKey: .kind)
            try c.encode(repo, forKey: .repo)
            try c.encodeIfPresent(check, forKey: .check)
        case .issueLabeled(let repo, let label):
            try c.encode("issue_labeled", forKey: .kind)
            try c.encode(repo, forKey: .repo)
            try c.encode(label, forKey: .label)
        case .webhook(let url):
            try c.encode("webhook", forKey: .kind)
            try c.encodeIfPresent(url, forKey: .url)
        case .github(let event, let repo, let branch, let label, let authorMe):
            try c.encode(event.rawValue, forKey: .kind)
            try c.encodeIfPresent(repo, forKey: .repo)
            try c.encodeIfPresent(branch, forKey: .branch)
            try c.encodeIfPresent(label, forKey: .label)
            try c.encode(authorMe, forKey: .authorMe)
        case .unknown(let kind):
            try c.encode(kind, forKey: .kind)
        }
    }
}

public enum AutomationCause: String, LenientEnum, CaseIterable {
    case schedule
    case event
    case webhook
    case manual
    case unknown

    public static let unknownValue = AutomationCause.unknown
}

public enum AutomationRunStatus: String, LenientEnum, CaseIterable {
    case started
    case refused
    case skipped
    case unknown

    public static let unknownValue = AutomationRunStatus.unknown
}

/// Where a run's session or job stands now, as the hub reads it on each answer.
public enum AutomationResultState: String, LenientEnum, CaseIterable {
    case queued
    case running
    case idle
    case done
    case failed
    case canceled
    case expired
    case stopped
    case refused
    case skipped
    /// The computer's precheck said no, or has not been accepted there yet.
    case skippedPrecheck = "skipped_precheck"
    case precheckNotAccepted = "precheck_not_accepted"
    case unknown

    public static let unknownValue = AutomationResultState.unknown

    /// Still to come or under way.
    public var isActive: Bool { self == .queued || self == .running || self == .idle }
}

/// The facts an event gave a run, all checked by the hub's code: never an issue's or a PR's
/// text, never a webhook's body.
public struct AutomationEvent: Codable, Hashable, Sendable {
    public var kind: String
    public var repo: String?
    public var number: Int?
    public var check: String?
    public var label: String?
    public var branch: String?
    public var author: String?
    public var labels: [String]
    public var environment: String?
    /// An outcome the event carries: `approved`, `changes_requested`, `success`, `failure`…
    public var result: String?

    public init(
        kind: String, repo: String? = nil, number: Int? = nil, check: String? = nil, label: String? = nil,
        branch: String? = nil, author: String? = nil, labels: [String] = [], environment: String? = nil,
        result: String? = nil
    ) {
        self.kind = kind
        self.repo = repo
        self.number = number
        self.check = check
        self.label = label
        self.branch = branch
        self.author = author
        self.labels = labels
        self.environment = environment
        self.result = result
    }

    enum CodingKeys: String, CodingKey {
        case kind, repo, number, check, label, branch, author, labels, environment, result
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        repo = (try? c.decodeIfPresent(String.self, forKey: .repo))
        number = (try? c.decodeIfPresent(Int.self, forKey: .number))
        check = (try? c.decodeIfPresent(String.self, forKey: .check))
        label = (try? c.decodeIfPresent(String.self, forKey: .label))
        branch = (try? c.decodeIfPresent(String.self, forKey: .branch))
        author = (try? c.decodeIfPresent(String.self, forKey: .author))
        labels = (try? c.decodeIfPresent([String].self, forKey: .labels)) ?? []
        environment = (try? c.decodeIfPresent(String.self, forKey: .environment))
        result = (try? c.decodeIfPresent(String.self, forKey: .result))
    }
}

/// A run's tokens and what they would cost at the API's prices: an estimate, for the whole session.
public struct AutomationRunUsage: Hashable, Sendable {
    public var tokens: Int
    public var costUSD: Double?

    public init(tokens: Int, costUSD: Double? = nil) {
        self.tokens = tokens
        self.costUSD = costUSD
    }

    /// The session's `usage` (§8.3): its four token counts summed, and its estimated cost.
    init?(json: [String: JSONValue]) {
        func count(_ key: String) -> Int {
            if case .number(let value)? = json[key] { return Int(value) }
            return 0
        }
        tokens = ["input_tokens", "output_tokens", "cache_read_tokens", "cache_write_tokens"].reduce(0) { $0 + count($1) }
        if case .number(let cost)? = json["cost_usd"] { costUSD = cost }
    }
}

/// What became of a run: its session (with `sessionID`) or its job (with `job` and, once it
/// opened one, `pullRequest`).
public struct AutomationResult: Codable, Hashable, Sendable {
    public var state: AutomationResultState
    public var sessionID: String?
    public var held: RemoteCommandHeld?
    public var detail: String?
    public var job: String?
    public var pullRequest: URL?
    public var usage: AutomationRunUsage?
    /// The end of the agent's last reply.
    public var lastReply: String?

    public init(
        state: AutomationResultState = .unknown, sessionID: String? = nil, held: RemoteCommandHeld? = nil,
        detail: String? = nil, job: String? = nil, pullRequest: URL? = nil, usage: AutomationRunUsage? = nil,
        lastReply: String? = nil
    ) {
        self.state = state
        self.sessionID = sessionID
        self.held = held
        self.detail = detail
        self.job = job
        self.pullRequest = pullRequest
        self.usage = usage
        self.lastReply = lastReply
    }

    enum CodingKeys: String, CodingKey {
        case state, held, detail, job, usage
        case sessionID = "session_id"
        case pullRequest = "pull_request"
        case lastReply = "last_reply"
    }

    /// Only the hub writes a result; what the app encodes leaves out the usage it derives.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(state, forKey: .state)
        try c.encodeIfPresent(sessionID, forKey: .sessionID)
        try c.encodeIfPresent(held, forKey: .held)
        try c.encodeIfPresent(detail, forKey: .detail)
        try c.encodeIfPresent(job, forKey: .job)
        try c.encodeIfPresent(pullRequest, forKey: .pullRequest)
        try c.encodeIfPresent(lastReply, forKey: .lastReply)
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = (try? c.decodeIfPresent(AutomationResultState.self, forKey: .state)) ?? .unknown
        sessionID = (try? c.decodeIfPresent(String.self, forKey: .sessionID))
        held = (try? c.decodeIfPresent(RemoteCommandHeld.self, forKey: .held))
        detail = (try? c.decodeIfPresent(String.self, forKey: .detail))
        job = (try? c.decodeIfPresent(String.self, forKey: .job))
        let link = (try? c.decodeIfPresent(String.self, forKey: .pullRequest)) ?? ""
        pullRequest = link.hasPrefix("https://") ? URL(string: link) : nil
        if let raw = (try? c.decodeIfPresent([String: JSONValue].self, forKey: .usage)) {
            usage = AutomationRunUsage(json: raw)
        }
        lastReply = (try? c.decodeIfPresent(String.self, forKey: .lastReply))
    }
}

public struct AutomationRun: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var at: Date?
    public var cause: AutomationCause
    /// Started by an event: its facts are data, and a session runs in `default` mode.
    public var tainted: Bool
    public var event: AutomationEvent?
    public var status: AutomationRunStatus
    /// Why it was refused or skipped (`computer_off`, `rate_limited`, `still_running`…).
    public var code: String?
    public var detail: String?
    public var mode: String?
    /// Said when the run went without something it asked for (a runner too old for its precheck).
    public var note: String?
    public var result: AutomationResult

    public init(
        id: String, at: Date? = nil, cause: AutomationCause, tainted: Bool = false, event: AutomationEvent? = nil,
        status: AutomationRunStatus = .started, code: String? = nil, detail: String? = nil, mode: String? = nil,
        note: String? = nil, result: AutomationResult = AutomationResult()
    ) {
        self.note = note
        self.id = id
        self.at = at
        self.cause = cause
        self.tainted = tainted
        self.event = event
        self.status = status
        self.code = code
        self.detail = detail
        self.mode = mode
        self.result = result
    }

    enum CodingKeys: String, CodingKey {
        case id, at, cause, tainted, event, status, code, detail, mode, result, note
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        at = (try? c.decodeIfPresent(Date.self, forKey: .at))
        cause = (try? c.decodeIfPresent(AutomationCause.self, forKey: .cause)) ?? .unknown
        tainted = (try? c.decodeIfPresent(Bool.self, forKey: .tainted)) ?? (cause == .event || cause == .webhook)
        event = (try? c.decodeIfPresent(AutomationEvent.self, forKey: .event))
        status = (try? c.decodeIfPresent(AutomationRunStatus.self, forKey: .status)) ?? .unknown
        code = (try? c.decodeIfPresent(String.self, forKey: .code))
        detail = (try? c.decodeIfPresent(String.self, forKey: .detail))
        mode = (try? c.decodeIfPresent(String.self, forKey: .mode))
        note = (try? c.decodeIfPresent(String.self, forKey: .note))
        result = (try? c.decodeIfPresent(AutomationResult.self, forKey: .result)) ?? AutomationResult()
    }

    /// The state to show: the run's own when it never started, else its session's or job's.
    public var state: AutomationResultState {
        switch status {
        case .refused: .refused
        case .skipped: .skipped
        case .started, .unknown: result.state
        }
    }
}

public struct Automation: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var prompt: String
    /// Every automation is made off; only a turn on from a trusted device runs it.
    public var enabled: Bool
    public var target: AutomationTarget
    public var trigger: AutomationTrigger
    public var createdAt: Date?
    public var updatedAt: Date?
    public var enabledAt: Date?
    public var lastRun: AutomationRun?
    /// The command a session target's computer runs before an automatic run, and what the
    /// computer's owner accepts for it (the digest's first digits).
    public var precheck: String?
    public var precheckDigest: String?
    /// How late a schedule's missed time may still start, in minutes; nil from a hub with no such setting.
    public var graceMinutes: Int?
    /// A new-session target's coding agent; nil leaves it to the computer.
    public var agent: String?

    public init(
        id: String, name: String, prompt: String = "", enabled: Bool = false, target: AutomationTarget,
        trigger: AutomationTrigger, createdAt: Date? = nil, updatedAt: Date? = nil, enabledAt: Date? = nil,
        lastRun: AutomationRun? = nil, precheck: String? = nil, precheckDigest: String? = nil,
        graceMinutes: Int? = nil, agent: String? = nil
    ) {
        self.agent = agent
        self.precheck = precheck
        self.precheckDigest = precheckDigest
        self.graceMinutes = graceMinutes
        self.id = id
        self.name = name
        self.prompt = prompt
        self.enabled = enabled
        self.target = target
        self.trigger = trigger
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.enabledAt = enabledAt
        self.lastRun = lastRun
    }

    enum CodingKeys: String, CodingKey {
        case id, name, prompt, enabled, target, trigger
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case enabledAt = "enabled_at"
        case lastRun = "last_run"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        prompt = (try? c.decodeIfPresent(String.self, forKey: .prompt)) ?? ""
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        target = (try? c.decodeIfPresent(AutomationTarget.self, forKey: .target)) ?? .unknown(kind: "")
        trigger = (try? c.decodeIfPresent(AutomationTrigger.self, forKey: .trigger)) ?? .unknown(kind: "")
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt))
        updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt))
        enabledAt = (try? c.decodeIfPresent(Date.self, forKey: .enabledAt))
        lastRun = (try? c.decodeIfPresent(AutomationRun.self, forKey: .lastRun))
        let targetFields = try? c.nestedContainer(keyedBy: AutomationTarget.CodingKeys.self, forKey: .target)
        let precheckText = (try? targetFields?.decodeIfPresent(String.self, forKey: .precheck)) ?? nil
        precheck = (precheckText?.isEmpty ?? true) ? nil : precheckText
        let digestText = (try? targetFields?.decodeIfPresent(String.self, forKey: .precheckDigest)) ?? nil
        precheckDigest = (digestText?.isEmpty ?? true) ? nil : digestText
        let agentText = (try? targetFields?.decodeIfPresent(String.self, forKey: .agent)) ?? nil
        agent = (agentText?.isEmpty ?? true) ? nil : agentText
        let triggerFields = try? c.nestedContainer(keyedBy: AutomationTrigger.CodingKeys.self, forKey: .trigger)
        graceMinutes = (try? triggerFields?.decodeIfPresent(Int.self, forKey: .graceMinutes)) ?? nil
    }
}

/// A starting point for the form (`templates` of `GET /automations`): the target is the user's to pick.
public struct AutomationTemplate: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var prompt: String
    public var cron: String

    public init(id: String, name: String, prompt: String, cron: String) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.cron = cron
    }

    init?(json: JSONValue) {
        guard case .object(let object) = json, case .string(let id)? = object["id"],
            case .string(let prompt)? = object["prompt"]
        else { return nil }
        self.id = id
        self.prompt = prompt
        if case .string(let name)? = object["name"] { self.name = name } else { self.name = id }
        if case .object(let trigger)? = object["trigger"], case .string(let cron)? = trigger["cron"] {
            self.cron = cron
        } else {
            self.cron = "0 3 * * *"
        }
    }
}

/// The most the hub keeps, and the most each automation runs an hour.
public struct AutomationLimits: Codable, Hashable, Sendable {
    public var automations: Int
    public var name: Int
    public var prompt: Int
    public var runsPerHour: Int
    public var precheck: Int
    public var graceMinutes: Int
    public var defaultGraceMinutes: Int

    public init(
        automations: Int = 50, name: Int = 80, prompt: Int = 8_000, runsPerHour: Int = 6, precheck: Int = 1_000,
        graceMinutes: Int = 1_440, defaultGraceMinutes: Int = 15
    ) {
        self.automations = automations
        self.name = name
        self.prompt = prompt
        self.runsPerHour = runsPerHour
        self.precheck = precheck
        self.graceMinutes = graceMinutes
        self.defaultGraceMinutes = defaultGraceMinutes
    }

    enum CodingKeys: String, CodingKey {
        case automations, name, prompt, precheck
        case runsPerHour = "runs_per_hour"
        case graceMinutes = "grace_minutes"
        case defaultGraceMinutes = "default_grace_minutes"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AutomationLimits()
        automations = (try? c.decodeIfPresent(Int.self, forKey: .automations)) ?? fallback.automations
        name = (try? c.decodeIfPresent(Int.self, forKey: .name)) ?? fallback.name
        prompt = (try? c.decodeIfPresent(Int.self, forKey: .prompt)) ?? fallback.prompt
        runsPerHour = (try? c.decodeIfPresent(Int.self, forKey: .runsPerHour)) ?? fallback.runsPerHour
        precheck = (try? c.decodeIfPresent(Int.self, forKey: .precheck)) ?? fallback.precheck
        graceMinutes = (try? c.decodeIfPresent(Int.self, forKey: .graceMinutes)) ?? fallback.graceMinutes
        defaultGraceMinutes =
            (try? c.decodeIfPresent(Int.self, forKey: .defaultGraceMinutes)) ?? fallback.defaultGraceMinutes
    }
}

/// `GET /automations`: the automations, what can run on this server now, and its rules.
public struct AutomationsPage: Codable, Hashable, Sendable {
    public var automations: [Automation]
    /// `session` and `job`: `false` when nothing here can take one now (no runner, no coding jobs).
    public var targets: [String: Bool]
    /// `false` when nothing here fires it now (no task scheduler, the dev activity off).
    public var triggers: [String: Bool]
    /// The server's zone, which schedules are read in.
    public var timezone: String?
    public var sessionModes: [String]
    /// The mode a new session target starts on (`auto` since the agents' auto mode); nil from an older hub.
    public var defaultSessionMode: String?
    public var complexities: [String]
    public var limits: AutomationLimits
    /// What this hub adds (`triggers`, `precheck`, `continue`, `grace`, `templates`, `outcome`); an
    /// older hub names none, and the app offers none of them.
    public var capabilities: [String]
    public var templates: [AutomationTemplate]

    public static let knownModes = ["default", "acceptEdits", "plan"]
    public static let knownComplexities = ["simple", "normal", "complex"]

    public init(
        automations: [Automation] = [], targets: [String: Bool] = ["session": true, "job": true],
        triggers: [String: Bool] = ["schedule": true, "check_failed": true, "issue_labeled": true, "webhook": true],
        timezone: String? = nil, sessionModes: [String] = AutomationsPage.knownModes,
        defaultSessionMode: String? = nil,
        complexities: [String] = AutomationsPage.knownComplexities, limits: AutomationLimits = AutomationLimits(),
        capabilities: [String] = [], templates: [AutomationTemplate] = []
    ) {
        self.capabilities = capabilities
        self.templates = templates
        self.automations = automations
        self.targets = targets
        self.triggers = triggers
        self.timezone = timezone
        self.sessionModes = sessionModes
        self.defaultSessionMode = defaultSessionMode
        self.complexities = complexities
        self.limits = limits
    }

    enum CodingKeys: String, CodingKey {
        case automations, targets, triggers, timezone, complexities, limits, capabilities, templates
        case sessionModes = "session_modes"
        case defaultSessionMode = "default_session_mode"
    }

    /// The mode a new session target starts on: the hub's own default when it offers it, else `default`.
    public var startingSessionMode: String {
        RemoteOverview.startingMode(sessionModes, preferred: defaultSessionMode)
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        automations = c.lossy(Automation.self, .automations)
        targets = Self.switches(c, .targets)
        triggers = Self.switches(c, .triggers)
        timezone = (try? c.decodeIfPresent(String.self, forKey: .timezone))
        let modes = (try? c.decodeIfPresent([String].self, forKey: .sessionModes)) ?? []
        sessionModes = modes.isEmpty ? Self.knownModes : modes
        defaultSessionMode = try? c.decodeIfPresent(String.self, forKey: .defaultSessionMode)
        let levels = (try? c.decodeIfPresent([String].self, forKey: .complexities)) ?? []
        complexities = levels.isEmpty ? Self.knownComplexities : levels
        limits = (try? c.decodeIfPresent(AutomationLimits.self, forKey: .limits)) ?? AutomationLimits()
        capabilities = (try? c.decodeIfPresent([String].self, forKey: .capabilities)) ?? []
        let raw = (try? c.decodeIfPresent([JSONValue].self, forKey: .templates)) ?? []
        templates = raw.compactMap(AutomationTemplate.init(json:))
    }

    /// Whether this hub has a capability (`precheck`, `grace`…).
    public func has(_ capability: String) -> Bool { capabilities.contains(capability) }

    /// Whether a GitHub event can fire here now; a hub that does not list it never does.
    public func offers(_ event: AutomationGithubEvent) -> Bool {
        has("triggers") && triggers[event.rawValue] == true
    }

    /// A map of switches, each value that is not a boolean left out.
    private static func switches(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> [String: Bool] {
        guard let raw = (try? c.decodeIfPresent([String: JSONValue].self, forKey: key)) else { return [:] }
        return raw.compactMapValues { if case .bool(let value) = $0 { value } else { nil } }
    }

    /// Whether a target can run here now; one the hub does not mention is taken as available.
    public func offers(_ target: AutomationTargetKind) -> Bool {
        if target == .continueSession { return has("continue") && targets["continue"] == true }
        return target != .unknown && targets[target.rawValue] != false
    }

    public func offers(_ trigger: AutomationTriggerKind) -> Bool {
        if trigger == .github { return AutomationGithubEvent.allCases.contains { offers($0) } }
        return trigger != .unknown && triggers[trigger.rawValue] != false
    }

    public var isFull: Bool { automations.count >= limits.automations }
}

/// `POST /automations`, `PATCH /automations/{id}`: only the fields sent change.
public struct AutomationInput: Codable, Hashable, Sendable {
    public var name: String?
    public var prompt: String?
    public var target: AutomationTarget?
    public var trigger: AutomationTrigger?
    /// The command a new-session target's computer runs first, sent inside `target`; only with a
    /// hub that has the `precheck` capability.
    public var precheck: String? = nil
    /// A schedule's grace in minutes, sent inside `trigger`; only with a hub that has `grace`.
    public var graceMinutes: Int? = nil
    /// A new-session target's coding agent, sent inside `target`; only with a hub that has `agent`.
    public var agent: String? = nil

    public init(
        name: String? = nil, prompt: String? = nil, target: AutomationTarget? = nil,
        trigger: AutomationTrigger? = nil, precheck: String? = nil, graceMinutes: Int? = nil, agent: String? = nil
    ) {
        self.agent = agent
        self.name = name
        self.prompt = prompt
        self.target = target
        self.trigger = trigger
        self.precheck = precheck
        self.graceMinutes = graceMinutes
    }

    public var isEmpty: Bool { name == nil && prompt == nil && target == nil && trigger == nil }

    enum CodingKeys: String, CodingKey {
        case name, prompt, target, trigger
    }

    /// The target and the trigger as the hub takes them, with what rides inside them.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(prompt, forKey: .prompt)
        if let target { try c.encode(TargetBody(target: target, precheck: precheck, agent: agent), forKey: .target) }
        if let trigger { try c.encode(TriggerBody(trigger: trigger, grace: graceMinutes), forKey: .trigger) }
    }

    private struct TargetBody: Encodable {
        var target: AutomationTarget
        var precheck: String?
        var agent: String?

        func encode(to encoder: any Encoder) throws {
            try target.encode(to: encoder)
            guard case .session = target else { return }
            var c = encoder.container(keyedBy: AutomationTarget.CodingKeys.self)
            if let precheck, !precheck.isEmpty { try c.encode(precheck, forKey: .precheck) }
            try c.encodeIfPresent(agent, forKey: .agent)
        }
    }

    private struct TriggerBody: Encodable {
        var trigger: AutomationTrigger
        var grace: Int?

        func encode(to encoder: any Encoder) throws {
            try trigger.encode(to: encoder)
            if case .schedule = trigger, let grace {
                var c = encoder.container(keyedBy: AutomationTrigger.CodingKeys.self)
                try c.encode(grace, forKey: .graceMinutes)
            }
        }
    }
}

/// `PUT /automations/{id}/enabled`
public struct AutomationSwitch: Codable, Hashable, Sendable {
    public var enabled: Bool

    public init(enabled: Bool) { self.enabled = enabled }
}

/// `POST /automations`, `PATCH` and `PUT …/enabled`: the automation, and its webhook's secret
/// the one time it is made.
public struct AutomationResponse: Codable, Hashable, Sendable {
    public var automation: Automation
    public var webhookSecret: String?

    public init(automation: Automation, webhookSecret: String? = nil) {
        self.automation = automation
        self.webhookSecret = webhookSecret
    }

    enum CodingKeys: String, CodingKey {
        case automation
        case webhookSecret = "webhook_secret"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        automation = try c.decode(Automation.self, forKey: .automation)
        webhookSecret = (try? c.decodeIfPresent(String.self, forKey: .webhookSecret))
    }
}

/// `GET /automations/{id}`: the automation and its last runs, newest first.
public struct AutomationDetail: Codable, Hashable, Sendable {
    public var automation: Automation
    public var runs: [AutomationRun]

    public init(automation: Automation, runs: [AutomationRun] = []) {
        self.automation = automation
        self.runs = runs
    }

    enum CodingKeys: String, CodingKey {
        case automation, runs
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        automation = try c.decode(Automation.self, forKey: .automation)
        runs = c.lossy(AutomationRun.self, .runs)
    }
}

/// `GET /automations/{id}/runs`
public struct AutomationRunsPage: Codable, Hashable, Sendable {
    public var runs: [AutomationRun]

    public init(runs: [AutomationRun] = []) { self.runs = runs }

    enum CodingKeys: String, CodingKey {
        case runs
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        runs = c.lossy(AutomationRun.self, .runs)
    }
}

/// `POST /automations/{id}/run`: `202`, the run started by hand.
public struct AutomationRunResponse: Codable, Hashable, Sendable {
    public var run: AutomationRun

    public init(run: AutomationRun) { self.run = run }
}

/// `POST /automations/{id}/webhook-secret`: the new secret, shown once; the old one stops working.
public struct AutomationWebhookSecret: Codable, Hashable, Sendable {
    public var webhookSecret: String

    public init(webhookSecret: String) { self.webhookSecret = webhookSecret }

    enum CodingKeys: String, CodingKey {
        case webhookSecret = "webhook_secret"
    }
}
