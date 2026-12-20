import Foundation

// A computer's agent programs seen from the app (docs/hub-api.md §8.18, feature `computers_clis`,
// runner 1.15): which of Claude Code and Codex are installed, their version and the latest one,
// whether each is signed in (yes or no, never an account or a token), what each can do from the
// app, an update started from a trusted app, the computer's checks and the runner's redacted
// connection log. Read leniently: a field a hub leaves out is unknown, one bad item never costs
// the list the others.

public struct AgentCli: Codable, Hashable, Sendable, Identifiable {
    /// `claude` or `codex`; a later hub may add more.
    public var id: String
    public var installed: Bool
    public var version: String?
    public var latest: String?
    /// `true` when a newer release exists, `nil` when it cannot be told.
    public var outdated: Bool?
    /// Yes or no only; `nil` when the program could not say.
    public var signedIn: Bool?
    public var canUpdate: Bool
    public var supports: [String]
    /// The oldest release Lineup drives for an agent reached through ACP, that of the installed
    /// version's release line (runner 1.23); `nil` for Claude Code and Codex and from an older runner.
    public var minimum: String?
    /// Whether the installed release is at or above `minimum`; `nil` when it cannot be told.
    public var meetsMinimum: Bool?

    public init(
        id: String, installed: Bool = true, version: String? = nil, latest: String? = nil, outdated: Bool? = nil,
        signedIn: Bool? = nil, canUpdate: Bool = false, supports: [String] = [], minimum: String? = nil,
        meetsMinimum: Bool? = nil
    ) {
        self.minimum = minimum
        self.meetsMinimum = meetsMinimum
        self.id = id
        self.installed = installed
        self.version = version
        self.latest = latest
        self.outdated = outdated
        self.signedIn = signedIn
        self.canUpdate = canUpdate
        self.supports = supports
    }

    enum CodingKeys: String, CodingKey {
        case id, installed, version, latest, outdated, supports, minimum
        case signedIn = "signed_in"
        case canUpdate = "can_update"
        case meetsMinimum = "meets_minimum"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        installed = (try? c.decodeIfPresent(Bool.self, forKey: .installed)) ?? false
        version = try? c.decodeIfPresent(String.self, forKey: .version)
        latest = try? c.decodeIfPresent(String.self, forKey: .latest)
        outdated = try? c.decodeIfPresent(Bool.self, forKey: .outdated)
        signedIn = try? c.decodeIfPresent(Bool.self, forKey: .signedIn)
        canUpdate = (try? c.decodeIfPresent(Bool.self, forKey: .canUpdate)) ?? false
        supports = c.lossy(String.self, .supports)
        minimum = try? c.decodeIfPresent(String.self, forKey: .minimum)
        meetsMinimum = try? c.decodeIfPresent(Bool.self, forKey: .meetsMinimum)
    }
}

public enum DoctorStatus: String, LenientEnum, CaseIterable {
    case ok
    case warn
    case fail
    case other

    public static let unknownValue = DoctorStatus.warn
}

public struct DoctorCheck: Codable, Hashable, Sendable, Identifiable {
    /// `git`, `disk`, `agent_signed_in`, `tool` or `setup_script`.
    public var kind: String
    public var status: DoctorStatus
    /// The agent, the folder (`repo`) or `repo:tool` the check is about.
    public var subject: String?
    /// The free disk space in MB for `disk`.
    public var value: Int?

    public var id: String { kind + ":" + (subject ?? "") }

    public init(kind: String, status: DoctorStatus, subject: String? = nil, value: Int? = nil) {
        self.kind = kind
        self.status = status
        self.subject = subject
        self.value = value
    }

    enum CodingKeys: String, CodingKey {
        case kind = "id"
        case status, subject, value
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        status = (try? c.decodeIfPresent(DoctorStatus.self, forKey: .status)) ?? .warn
        subject = try? c.decodeIfPresent(String.self, forKey: .subject)
        value = try? c.decodeIfPresent(Int.self, forKey: .value)
    }
}

public struct AgentCliRequest: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// `scan`, `doctor`, `log` or `update`.
    public var kind: String
    public var target: String?
    public var state: WorktreeRequestState
    public var code: String?

    public init(id: String, kind: String, target: String? = nil, state: WorktreeRequestState, code: String? = nil) {
        self.id = id
        self.kind = kind
        self.target = target
        self.state = state
        self.code = code
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "scan"
        target = try? c.decodeIfPresent(String.self, forKey: .target)
        state = (try? c.decodeIfPresent(WorktreeRequestState.self, forKey: .state)) ?? .other
        code = try? c.decodeIfPresent(String.self, forKey: .code)
    }

    enum CodingKeys: String, CodingKey { case id, kind, target, state, code }
}

public struct AgentClis: Codable, Hashable, Sendable {
    public var machine: String
    public var runner: WorktreesRunnerState
    /// The computer's own switches for an update from the app (`session_remote.py clis allow`) and
    /// for the daily one; `nil` until its runner said it.
    public var update: ComputerSwitch?
    public var auto: ComputerSwitch?
    public var reportedAt: Date?
    public var clis: [AgentCli]
    public var checkedAt: Date?
    public var checks: [DoctorCheck]
    public var loggedAt: Date?
    public var log: [String]
    public var requests: [AgentCliRequest]

    public init(
        machine: String, runner: WorktreesRunnerState = .ready, update: ComputerSwitch? = .on, auto: ComputerSwitch? = .off,
        reportedAt: Date? = nil, clis: [AgentCli] = [], checkedAt: Date? = nil, checks: [DoctorCheck] = [], loggedAt: Date? = nil,
        log: [String] = [], requests: [AgentCliRequest] = []
    ) {
        self.machine = machine
        self.runner = runner
        self.update = update
        self.auto = auto
        self.reportedAt = reportedAt
        self.clis = clis
        self.checkedAt = checkedAt
        self.checks = checks
        self.loggedAt = loggedAt
        self.log = log
        self.requests = requests
    }

    enum CodingKeys: String, CodingKey {
        case machine, runner, update, auto, clis, checks, log, requests
        case reportedAt = "reported_at"
        case checkedAt = "checked_at"
        case loggedAt = "logged_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        machine = (try? c.decodeIfPresent(String.self, forKey: .machine)) ?? ""
        runner = (try? c.decodeIfPresent(WorktreesRunnerState.self, forKey: .runner)) ?? .none
        update = try? c.decodeIfPresent(ComputerSwitch.self, forKey: .update)
        auto = try? c.decodeIfPresent(ComputerSwitch.self, forKey: .auto)
        reportedAt = try? c.decodeIfPresent(Date.self, forKey: .reportedAt)
        clis = c.lossy(AgentCli.self, .clis)
        checkedAt = try? c.decodeIfPresent(Date.self, forKey: .checkedAt)
        checks = c.lossy(DoctorCheck.self, .checks)
        loggedAt = try? c.decodeIfPresent(Date.self, forKey: .loggedAt)
        log = c.lossy(String.self, .log)
        requests = c.lossy(AgentCliRequest.self, .requests)
    }

    /// The runner is there, online and recent enough to be asked.
    public var canAsk: Bool { runner == .ready }

    public var hasWaitingRequest: Bool { requests.contains { $0.state.isWaiting } }

    /// The latest request of a kind (and for an agent), newest first as the hub lists them.
    public func request(_ kind: String, target: String? = nil) -> AgentCliRequest? {
        requests.first { $0.kind == kind && (target == nil || $0.target == target) }
    }
}

public struct AgentCliRequestAnswer: Codable, Hashable, Sendable {
    public var request: AgentCliRequest
}

/// What the app sends to update an agent: the confirmation the hub asks for.
public struct AgentCliUpdate: Codable, Hashable, Sendable {
    public var confirmed = true

    public init() {}
}
