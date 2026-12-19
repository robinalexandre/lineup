import Foundation

// A computer's accounts per agent seen from the app (docs/hub-api.md §8.27, feature
// `computers_accounts`, runner 1.23): each Claude Code or Codex account is its own config home,
// declared on the computer itself. The app sees an id, the label the user chose and whether the
// account is signed in: never a path, an email or a token. Read leniently: a field a hub leaves
// out is unknown, one bad item never costs the list the others.

public enum AccountEventKind: String, LenientEnum, CaseIterable {
    case autoSwitch = "auto_switch"
    case noAccount = "no_account"
    case other

    public static let unknownValue = AccountEventKind.other
}

public struct AgentAccount: Codable, Hashable, Sendable, Identifiable {
    /// `default` is the computer's own account.
    public var id: String
    /// The label the user chose; `nil` for the computer's own account.
    public var label: String?
    public var active: Bool
    /// Yes or no, `nil` when the agent could not say.
    public var signedIn: Bool?
    /// Until when a limit the agent reported holds the account.
    public var limitedUntil: Date?

    public init(id: String, label: String? = nil, active: Bool = false, signedIn: Bool? = nil, limitedUntil: Date? = nil) {
        self.id = id
        self.label = label
        self.active = active
        self.signedIn = signedIn
        self.limitedUntil = limitedUntil
    }

    enum CodingKeys: String, CodingKey {
        case id, label, active
        case signedIn = "signed_in"
        case limitedUntil = "limited_until"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try? c.decodeIfPresent(String.self, forKey: .label)
        active = (try? c.decodeIfPresent(Bool.self, forKey: .active)) ?? false
        signedIn = try? c.decodeIfPresent(Bool.self, forKey: .signedIn)
        limitedUntil = try? c.decodeIfPresent(Date.self, forKey: .limitedUntil)
    }
}

public struct AgentAccountsOfAgent: Codable, Hashable, Sendable, Identifiable {
    /// `claude` or `codex`; a later hub may add more.
    public var agent: String
    public var accounts: [AgentAccount]

    public init(agent: String, accounts: [AgentAccount] = []) {
        self.agent = agent
        self.accounts = accounts
    }

    public var id: String { agent }

    enum CodingKeys: String, CodingKey { case agent, accounts }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        agent = try c.decode(String.self, forKey: .agent)
        accounts = c.lossy(AgentAccount.self, .accounts)
    }

    /// Only one account is declared: nothing to switch.
    public var isSingle: Bool { accounts.count < 2 }
}

/// What the runner did by itself: moved to the next account when the agent reported its limit, or
/// found none free.
public struct AccountEvent: Codable, Hashable, Sendable, Identifiable {
    public var at: Date
    public var kind: AccountEventKind
    public var agent: String?
    public var from: String?
    public var to: String?
    public var resetsAt: Date?

    public init(
        at: Date, kind: AccountEventKind, agent: String? = nil, from: String? = nil, to: String? = nil, resetsAt: Date? = nil
    ) {
        self.at = at
        self.kind = kind
        self.agent = agent
        self.from = from
        self.to = to
        self.resetsAt = resetsAt
    }

    public var id: String { "\(at.timeIntervalSince1970):\(agent ?? ""):\(from ?? ""):\(to ?? "")" }

    enum CodingKeys: String, CodingKey {
        case at, kind, agent, from, to
        case resetsAt = "resets_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = try c.decode(Date.self, forKey: .at)
        kind = (try? c.decodeIfPresent(AccountEventKind.self, forKey: .kind)) ?? .other
        agent = try? c.decodeIfPresent(String.self, forKey: .agent)
        from = try? c.decodeIfPresent(String.self, forKey: .from)
        to = try? c.decodeIfPresent(String.self, forKey: .to)
        resetsAt = try? c.decodeIfPresent(Date.self, forKey: .resetsAt)
    }
}

/// A scan of the accounts (`scan`) or a switch (`switch`, target `agent:id`).
public struct AccountRequest: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var kind: String
    public var target: String?
    public var state: WorktreeRequestState
    /// `not_found`, `error` or `invalid`.
    public var code: String?

    public init(id: String, kind: String = "scan", target: String? = nil, state: WorktreeRequestState, code: String? = nil) {
        self.id = id
        self.kind = kind
        self.target = target
        self.state = state
        self.code = code
    }

    enum CodingKeys: String, CodingKey { case id, kind, target, state, code }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "scan"
        target = try? c.decodeIfPresent(String.self, forKey: .target)
        state = (try? c.decodeIfPresent(WorktreeRequestState.self, forKey: .state)) ?? .other
        code = try? c.decodeIfPresent(String.self, forKey: .code)
    }

    /// The target a `switch` request carries.
    public static func switchTarget(agent: String, account: String) -> String { "\(agent):\(account)" }
}

/// `GET /sessions/computers/{machine}/agent-accounts`.
public struct AgentAccounts: Codable, Hashable, Sendable {
    public var machine: String
    public var runner: WorktreesRunnerState
    public var reportedAt: Date?
    /// The computer's own automatic switch (`session_remote.py accounts auto`, off by default);
    /// `nil` until its runner reported. Never set from the app.
    public var auto: Bool?
    public var agents: [AgentAccountsOfAgent]
    public var events: [AccountEvent]
    public var requests: [AccountRequest]

    public init(
        machine: String, runner: WorktreesRunnerState = .ready, reportedAt: Date? = nil, auto: Bool? = nil,
        agents: [AgentAccountsOfAgent] = [], events: [AccountEvent] = [], requests: [AccountRequest] = []
    ) {
        self.machine = machine
        self.runner = runner
        self.reportedAt = reportedAt
        self.auto = auto
        self.agents = agents
        self.events = events
        self.requests = requests
    }

    enum CodingKeys: String, CodingKey {
        case machine, runner, auto, agents, events, requests
        case reportedAt = "reported_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        machine = (try? c.decodeIfPresent(String.self, forKey: .machine)) ?? ""
        runner = (try? c.decodeIfPresent(WorktreesRunnerState.self, forKey: .runner)) ?? .none
        reportedAt = try? c.decodeIfPresent(Date.self, forKey: .reportedAt)
        auto = try? c.decodeIfPresent(Bool.self, forKey: .auto)
        agents = c.lossy(AgentAccountsOfAgent.self, .agents).filter { !$0.accounts.isEmpty }
        events = c.lossy(AccountEvent.self, .events)
        requests = c.lossy(AccountRequest.self, .requests)
    }

    /// The runner is there, online and recent enough to be asked.
    public var canAsk: Bool { runner == .ready }

    public var hasWaitingRequest: Bool { requests.contains { $0.state.isWaiting } }

    /// At least one agent has several accounts: otherwise there is nothing to switch.
    public var hasSeveral: Bool { agents.contains { !$0.isSingle } }

    /// The latest request of a kind (and for a target), newest first as the hub lists them.
    public func request(_ kind: String, target: String? = nil) -> AccountRequest? {
        requests.first { $0.kind == kind && (target == nil || $0.target == target) }
    }

    /// The accounts of an agent, to name the ids an event carries.
    public func accounts(of agent: String?) -> [AgentAccount] {
        agents.first { $0.agent == agent }?.accounts ?? []
    }
}

public struct AccountRequestAnswer: Codable, Hashable, Sendable {
    public var request: AccountRequest
}

/// What the app sends to make an account the one the next runs use.
public struct AccountSwitch: Codable, Hashable, Sendable {
    public var agent: String
    public var account: String

    public init(agent: String, account: String) {
        self.agent = agent
        self.account = account
    }
}
