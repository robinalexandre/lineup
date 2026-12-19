import Foundation

// A computer's MCP servers and skills seen from the app (docs/hub-api.md §8.23, feature
// `computers_mcp`, runner 1.22): what Claude Code and Codex would load there (the user's, each
// allowed folder's and the plugins'), with a short origin, a transport and a static health, and
// an off switch for the runs the app starts. The hub never sends a command, an argument, an
// address, a variable or an absolute path. Read leniently: a field a hub leaves out is unknown,
// one bad item never costs the list the others.

public enum McpScope: String, LenientEnum, CaseIterable {
    case user
    case project
    case plugin

    public static let unknownValue = McpScope.user
}

public enum McpHealth: String, LenientEnum, CaseIterable {
    case ok
    case missingProgram = "missing_program"
    case unknown

    public static let unknownValue = McpHealth.unknown
}

/// The word a real check of one server came back with (runner 1.23): its program answered the
/// protocol's `initialize`, it needs a sign-in, or it did not answer. Nothing else leaves the computer.
public enum McpChecked: String, LenientEnum, CaseIterable {
    case ok
    case signIn = "sign_in"
    case failed
    case unknown

    public static let unknownValue = McpChecked.unknown
}

/// The last check of a server and when it ran.
public struct McpCheck: Codable, Hashable, Sendable {
    public var state: McpChecked
    public var at: Date?

    public init(state: McpChecked, at: Date? = nil) {
        self.state = state
        self.at = at
    }

    enum CodingKeys: String, CodingKey { case state, at }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = (try? c.decodeIfPresent(McpChecked.self, forKey: .state)) ?? .unknown
        at = try? c.decodeIfPresent(Date.self, forKey: .at)
    }
}

public struct McpServer: Codable, Hashable, Sendable, Identifiable {
    /// `claude` or `codex`; a later hub may add more.
    public var agent: String
    /// A plugin's server is `plugin:<plugin>:<server>`.
    public var name: String
    public var scope: McpScope
    /// The allowed folder's id, for a project server.
    public var folder: String?
    /// The kind of file it comes from (`~/.claude.json`, `.mcp.json`, `plugin <name>`), never a path.
    public var origin: String?
    /// `stdio`, `http` or `sse`; `nil` when the runner could not tell.
    public var transport: String?
    public var health: McpHealth
    /// Off for the runs the app starts.
    public var off: Bool
    /// The last real check, asked from an app (runner 1.23); `nil` until one ran.
    public var checked: McpCheck?

    public init(
        agent: String, name: String, scope: McpScope = .user, folder: String? = nil, origin: String? = nil,
        transport: String? = nil, health: McpHealth = .unknown, off: Bool = false, checked: McpCheck? = nil
    ) {
        self.checked = checked
        self.agent = agent
        self.name = name
        self.scope = scope
        self.folder = folder
        self.origin = origin
        self.transport = transport
        self.health = health
        self.off = off
    }

    public var id: String { "\(agent):\(scope.rawValue):\(folder ?? ""):\(name)" }

    enum CodingKeys: String, CodingKey { case agent, name, scope, folder, origin, transport, health, off, checked }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        agent = try c.decode(String.self, forKey: .agent)
        name = try c.decode(String.self, forKey: .name)
        scope = (try? c.decodeIfPresent(McpScope.self, forKey: .scope)) ?? .user
        folder = try? c.decodeIfPresent(String.self, forKey: .folder)
        origin = try? c.decodeIfPresent(String.self, forKey: .origin)
        transport = try? c.decodeIfPresent(String.self, forKey: .transport)
        health = (try? c.decodeIfPresent(McpHealth.self, forKey: .health)) ?? .unknown
        off = (try? c.decodeIfPresent(Bool.self, forKey: .off)) ?? false
        checked = try? c.decodeIfPresent(McpCheck.self, forKey: .checked)
    }
}

public struct McpSkill: Codable, Hashable, Sendable, Identifiable {
    public var agent: String
    public var name: String
    public var scope: McpScope
    public var folder: String?
    public var origin: String?

    public init(agent: String, name: String, scope: McpScope = .user, folder: String? = nil, origin: String? = nil) {
        self.agent = agent
        self.name = name
        self.scope = scope
        self.folder = folder
        self.origin = origin
    }

    public var id: String { "\(agent):\(scope.rawValue):\(folder ?? ""):\(name)" }

    enum CodingKeys: String, CodingKey { case agent, name, scope, folder, origin }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        agent = try c.decode(String.self, forKey: .agent)
        name = try c.decode(String.self, forKey: .name)
        scope = (try? c.decodeIfPresent(McpScope.self, forKey: .scope)) ?? .user
        folder = try? c.decodeIfPresent(String.self, forKey: .folder)
        origin = try? c.decodeIfPresent(String.self, forKey: .origin)
    }
}

/// A scan of the agents' files (`scan`) or a change of a server's switch (`set`).
public struct McpRequest: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// `scan` or `set`.
    public var kind: String
    /// `agent:name:off` or `agent:name:on` for a `set`.
    public var target: String?
    public var state: WorktreeRequestState
    /// `set_off`, `not_found`, `unsupported_name`, `error`, `invalid`, `probe_off`, `untrusted` or `not_approved`.
    public var code: String?
    /// For a finished `health` request: the word it came back with.
    public var health: McpChecked?

    public init(
        id: String, kind: String = "scan", target: String? = nil, state: WorktreeRequestState, code: String? = nil, health: McpChecked? = nil
    ) {
        self.id = id
        self.kind = kind
        self.target = target
        self.state = state
        self.code = code
        self.health = health
    }

    enum CodingKeys: String, CodingKey { case id, kind, target, state, code, health }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "scan"
        target = try? c.decodeIfPresent(String.self, forKey: .target)
        state = (try? c.decodeIfPresent(WorktreeRequestState.self, forKey: .state)) ?? .other
        code = try? c.decodeIfPresent(String.self, forKey: .code)
        health = try? c.decodeIfPresent(McpChecked.self, forKey: .health)
    }

    /// The target a `health` request carries: `agent:folder-or-dash:name`.
    public static func checkTarget(agent: String, folder: String?, name: String) -> String {
        "\(agent):\(folder ?? "-"):\(name)"
    }

    /// The target a `set` request carries for a server turned off (or back on).
    public static func setTarget(agent: String, name: String, off: Bool) -> String {
        "\(agent):\(name):\(off ? "off" : "on")"
    }
}

/// `GET /sessions/computers/{machine}/agent-mcp`.
public struct AgentMcp: Codable, Hashable, Sendable {
    public var machine: String
    public var runner: WorktreesRunnerState
    /// The computer's own switch for turning a server off from the app (`session_remote.py mcp
    /// deny`, on by default); `nil` until its runner said it.
    public var allow: ComputerSwitch?
    /// The computer's own switch for starting a server to check it (`session_remote.py mcp --health
    /// allow`, off by default); `nil` from a runner older than 1.23.
    public var probe: ComputerSwitch?
    public var reportedAt: Date?
    public var servers: [McpServer]
    public var skills: [McpSkill]
    /// More than the hub keeps: the lists are cut.
    public var truncated: Bool
    public var requests: [McpRequest]

    public init(
        machine: String, runner: WorktreesRunnerState = .ready, allow: ComputerSwitch? = .on, probe: ComputerSwitch? = nil,
        reportedAt: Date? = nil, servers: [McpServer] = [], skills: [McpSkill] = [], truncated: Bool = false,
        requests: [McpRequest] = []
    ) {
        self.probe = probe
        self.machine = machine
        self.runner = runner
        self.allow = allow
        self.reportedAt = reportedAt
        self.servers = servers
        self.skills = skills
        self.truncated = truncated
        self.requests = requests
    }

    enum CodingKeys: String, CodingKey {
        case machine, runner, allow, probe, servers, skills, truncated, requests
        case reportedAt = "reported_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        machine = (try? c.decodeIfPresent(String.self, forKey: .machine)) ?? ""
        runner = (try? c.decodeIfPresent(WorktreesRunnerState.self, forKey: .runner)) ?? .none
        allow = try? c.decodeIfPresent(ComputerSwitch.self, forKey: .allow)
        probe = try? c.decodeIfPresent(ComputerSwitch.self, forKey: .probe)
        reportedAt = try? c.decodeIfPresent(Date.self, forKey: .reportedAt)
        servers = c.lossy(McpServer.self, .servers)
        skills = c.lossy(McpSkill.self, .skills)
        truncated = (try? c.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
        requests = c.lossy(McpRequest.self, .requests)
    }

    /// The runner is there, online and recent enough to be asked.
    public var canAsk: Bool { runner == .ready }

    /// A server may be turned off from here: the runner can be asked and the computer did not deny it.
    public var canSet: Bool { canAsk && allow != .off }

    /// A server may be started to check it: the runner can be asked and the computer did not keep
    /// the switch off (a runner older than 1.23 says nothing, and the hub refuses it in words).
    public var canCheck: Bool { canAsk && probe != .off }

    public var hasWaitingRequest: Bool { requests.contains { $0.state.isWaiting } }

    /// The latest request of a kind (and for a target), newest first as the hub lists them.
    public func request(_ kind: String, target: String? = nil) -> McpRequest? {
        requests.first { $0.kind == kind && (target == nil || $0.target == target) }
    }

    /// The agents that have a server or a skill, sorted by id.
    public var agents: [String] {
        Array(Set(servers.map(\.agent) + skills.map(\.agent))).sorted()
    }

    /// One agent's items in the order they read: the user's, then each folder, then the plugins.
    public static func groups<T>(_ items: [T], scope: (T) -> McpScope, folder: (T) -> String?) -> [McpGroup<T>] {
        var keys: [McpGroupKey] = []
        for item in items {
            let key = McpGroupKey(scope: scope(item), folder: scope(item) == .project ? (folder(item) ?? "") : nil)
            if !keys.contains(key) { keys.append(key) }
        }
        let sorted = keys.sorted {
            $0.rank != $1.rank ? $0.rank < $1.rank : ($0.folder ?? "").localizedStandardCompare($1.folder ?? "") == .orderedAscending
        }
        return sorted.map { key in
            McpGroup(
                key: key,
                items: items.filter {
                    scope($0) == key.scope && (key.scope != .project || (folder($0) ?? "") == key.folder)
                })
        }
    }

    public func serverGroups(agent: String) -> [McpGroup<McpServer>] {
        Self.groups(servers.filter { $0.agent == agent }, scope: \.scope, folder: \.folder)
    }

    public func skillGroups(agent: String) -> [McpGroup<McpSkill>] {
        Self.groups(skills.filter { $0.agent == agent }, scope: \.scope, folder: \.folder)
    }
}

public struct McpGroupKey: Hashable, Sendable, Identifiable {
    public var scope: McpScope
    /// The allowed folder's id of a project group.
    public var folder: String?

    public var id: String { "\(scope.rawValue):\(folder ?? "")" }

    /// The user's first, then the folders, then the plugins.
    var rank: Int {
        switch scope {
        case .user: 0
        case .project: 1
        case .plugin: 2
        }
    }
}

public struct McpGroup<Item>: Identifiable {
    public var key: McpGroupKey
    public var items: [Item]

    public var id: String { key.id }
}

extension McpGroup: Sendable where Item: Sendable {}

public struct McpRequestAnswer: Codable, Hashable, Sendable {
    public var request: McpRequest
}

/// What a run's rights page says it loaded (`rights.mcp`, §8.23; runner 1.22 and later).
public struct RightsMcp: Codable, Hashable, Sendable {
    public struct Server: Codable, Hashable, Sendable {
        public var name: String
        public var scope: McpScope
        public var origin: String?
        public var off: Bool

        public init(name: String, scope: McpScope = .user, origin: String? = nil, off: Bool = false) {
            self.name = name
            self.scope = scope
            self.origin = origin
            self.off = off
        }

        enum CodingKeys: String, CodingKey { case name, scope, origin, off }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            scope = (try? c.decodeIfPresent(McpScope.self, forKey: .scope)) ?? .user
            origin = try? c.decodeIfPresent(String.self, forKey: .origin)
            off = (try? c.decodeIfPresent(Bool.self, forKey: .off)) ?? false
        }
    }

    public struct Skill: Codable, Hashable, Sendable {
        public var name: String
        public var scope: McpScope
        public var origin: String?

        public init(name: String, scope: McpScope = .user, origin: String? = nil) {
            self.name = name
            self.scope = scope
            self.origin = origin
        }

        enum CodingKeys: String, CodingKey { case name, scope, origin }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            scope = (try? c.decodeIfPresent(McpScope.self, forKey: .scope)) ?? .user
            origin = try? c.decodeIfPresent(String.self, forKey: .origin)
        }
    }

    public var servers: [Server]
    public var skills: [Skill]
    public var truncated: Bool

    public init(servers: [Server] = [], skills: [Skill] = [], truncated: Bool = false) {
        self.servers = servers
        self.skills = skills
        self.truncated = truncated
    }

    enum CodingKeys: String, CodingKey { case servers, skills, truncated }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        servers = c.lossy(Server.self, .servers)
        skills = c.lossy(Skill.self, .skills)
        truncated = (try? c.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
    }
}

/// What the app sends to check one listed server: its agent, name and, for a project one, the
/// allowed folder's id. The runner finds the entry in its own scan.
public struct McpCheckServer: Codable, Hashable, Sendable {
    public var agent: String
    public var name: String
    public var folder: String?

    public init(agent: String, name: String, folder: String? = nil) {
        self.agent = agent
        self.name = name
        self.folder = folder
    }

    enum CodingKeys: String, CodingKey { case agent, name, folder }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(agent, forKey: .agent)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(folder, forKey: .folder)
    }
}

/// What the app sends to turn a server off, or back on, for the runs it starts.
public struct McpSetOff: Codable, Hashable, Sendable {
    public var agent: String
    public var name: String
    public var off: Bool

    public init(agent: String, name: String, off: Bool) {
        self.agent = agent
        self.name = name
        self.off = off
    }
}
