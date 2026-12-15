import Foundation

// Automations (docs/hub-api.md §34): a prompt of the user's, sent by the server on a schedule or
// when something happens, to a coding session on one of their computers or to a coding job.
// Every answer is read leniently: a target, trigger, cause or state a later hub adds reads as
// `unknown`, a field of an unexpected shape falls back to its default, and one bad item never
// costs a list the others.

public enum AutomationTargetKind: String, LenientEnum, CaseIterable {
    case session
    case job
    case unknown

    public static let unknownValue = AutomationTargetKind.unknown
    public static let offered: [AutomationTargetKind] = [.session, .job]
}

public enum AutomationTriggerKind: String, LenientEnum, CaseIterable {
    case schedule
    case checkFailed = "check_failed"
    case issueLabeled = "issue_labeled"
    case webhook
    case unknown

    public static let unknownValue = AutomationTriggerKind.unknown
    public static let offered: [AutomationTriggerKind] = [.schedule, .checkFailed, .issueLabeled, .webhook]
}

/// Where a run goes: a new session in a folder of one computer, or a coding job on a repository.
public enum AutomationTarget: Hashable, Sendable {
    /// `mode` is `default`, `acceptEdits` or `plan`, or one a later hub adds, kept as named.
    case session(machine: String, repo: String, branch: String?, mode: String)
    /// `repo` is `owner/name`; `complexity` is `simple`, `normal` or `complex`.
    case job(repo: String, complexity: String)
    /// A kind this build does not know, kept as named; never sent back.
    case unknown(kind: String)

    public var kind: AutomationTargetKind {
        switch self {
        case .session: .session
        case .job: .job
        case .unknown: .unknown
        }
    }
}

extension AutomationTarget: Codable {
    enum CodingKeys: String, CodingKey {
        case kind, machine, repo, branch, mode, complexity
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
    case unknown(kind: String)

    public var kind: AutomationTriggerKind {
        switch self {
        case .schedule: .schedule
        case .checkFailed: .checkFailed
        case .issueLabeled: .issueLabeled
        case .webhook: .webhook
        case .unknown: .unknown
        }
    }

    /// Runs it starts come from outside: their facts are data, and a session runs asking first.
    public var isEvent: Bool {
        switch self {
        case .checkFailed, .issueLabeled, .webhook: true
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
        case kind, cron, repo, check, label, url
        case nextAt = "next_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        func text(_ key: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: key)) ?? "" }
        switch AutomationTriggerKind(rawValue: raw) ?? .unknown {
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

    public init(
        kind: String, repo: String? = nil, number: Int? = nil, check: String? = nil, label: String? = nil,
        branch: String? = nil
    ) {
        self.kind = kind
        self.repo = repo
        self.number = number
        self.check = check
        self.label = label
        self.branch = branch
    }

    enum CodingKeys: String, CodingKey {
        case kind, repo, number, check, label, branch
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        repo = (try? c.decodeIfPresent(String.self, forKey: .repo))
        number = (try? c.decodeIfPresent(Int.self, forKey: .number))
        check = (try? c.decodeIfPresent(String.self, forKey: .check))
        label = (try? c.decodeIfPresent(String.self, forKey: .label))
        branch = (try? c.decodeIfPresent(String.self, forKey: .branch))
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

    public init(
        state: AutomationResultState = .unknown, sessionID: String? = nil, held: RemoteCommandHeld? = nil,
        detail: String? = nil, job: String? = nil, pullRequest: URL? = nil
    ) {
        self.state = state
        self.sessionID = sessionID
        self.held = held
        self.detail = detail
        self.job = job
        self.pullRequest = pullRequest
    }

    enum CodingKeys: String, CodingKey {
        case state, held, detail, job
        case sessionID = "session_id"
        case pullRequest = "pull_request"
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
    public var result: AutomationResult

    public init(
        id: String, at: Date? = nil, cause: AutomationCause, tainted: Bool = false, event: AutomationEvent? = nil,
        status: AutomationRunStatus = .started, code: String? = nil, detail: String? = nil, mode: String? = nil,
        result: AutomationResult = AutomationResult()
    ) {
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
        case id, at, cause, tainted, event, status, code, detail, mode, result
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

    public init(
        id: String, name: String, prompt: String = "", enabled: Bool = false, target: AutomationTarget,
        trigger: AutomationTrigger, createdAt: Date? = nil, updatedAt: Date? = nil, enabledAt: Date? = nil,
        lastRun: AutomationRun? = nil
    ) {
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
    }
}

/// The most the hub keeps, and the most each automation runs an hour.
public struct AutomationLimits: Codable, Hashable, Sendable {
    public var automations: Int
    public var name: Int
    public var prompt: Int
    public var runsPerHour: Int

    public init(automations: Int = 50, name: Int = 80, prompt: Int = 8_000, runsPerHour: Int = 6) {
        self.automations = automations
        self.name = name
        self.prompt = prompt
        self.runsPerHour = runsPerHour
    }

    enum CodingKeys: String, CodingKey {
        case automations, name, prompt
        case runsPerHour = "runs_per_hour"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AutomationLimits()
        automations = (try? c.decodeIfPresent(Int.self, forKey: .automations)) ?? fallback.automations
        name = (try? c.decodeIfPresent(Int.self, forKey: .name)) ?? fallback.name
        prompt = (try? c.decodeIfPresent(Int.self, forKey: .prompt)) ?? fallback.prompt
        runsPerHour = (try? c.decodeIfPresent(Int.self, forKey: .runsPerHour)) ?? fallback.runsPerHour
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

    public static let knownModes = ["default", "acceptEdits", "plan"]
    public static let knownComplexities = ["simple", "normal", "complex"]

    public init(
        automations: [Automation] = [], targets: [String: Bool] = ["session": true, "job": true],
        triggers: [String: Bool] = ["schedule": true, "check_failed": true, "issue_labeled": true, "webhook": true],
        timezone: String? = nil, sessionModes: [String] = AutomationsPage.knownModes,
        defaultSessionMode: String? = nil,
        complexities: [String] = AutomationsPage.knownComplexities, limits: AutomationLimits = AutomationLimits()
    ) {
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
        case automations, targets, triggers, timezone, complexities, limits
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
    }

    /// A map of switches, each value that is not a boolean left out.
    private static func switches(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> [String: Bool] {
        guard let raw = (try? c.decodeIfPresent([String: JSONValue].self, forKey: key)) else { return [:] }
        return raw.compactMapValues { if case .bool(let value) = $0 { value } else { nil } }
    }

    /// Whether a target can run here now; one the hub does not mention is taken as available.
    public func offers(_ target: AutomationTargetKind) -> Bool {
        target != .unknown && targets[target.rawValue] != false
    }

    public func offers(_ trigger: AutomationTriggerKind) -> Bool {
        trigger != .unknown && triggers[trigger.rawValue] != false
    }

    public var isFull: Bool { automations.count >= limits.automations }
}

/// `POST /automations`, `PATCH /automations/{id}`: only the fields sent change.
public struct AutomationInput: Codable, Hashable, Sendable {
    public var name: String?
    public var prompt: String?
    public var target: AutomationTarget?
    public var trigger: AutomationTrigger?

    public init(name: String? = nil, prompt: String? = nil, target: AutomationTarget? = nil, trigger: AutomationTrigger? = nil) {
        self.name = name
        self.prompt = prompt
        self.target = target
        self.trigger = trigger
    }

    public var isEmpty: Bool { name == nil && prompt == nil && target == nil && trigger == nil }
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
