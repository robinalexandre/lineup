import Foundation

// Talking to a Claude Code session from the app, and starting one (docs/hub-api.md §8.4).
// Every answer is read leniently: a field of an unexpected shape falls back to its default,
// an unknown value to `unknown`, and one bad item never costs a list the others. An older hub
// leaves out the later fields (images, "send now", the risk flag, "always for this session"):
// each falls back to what the screens showed before it.

public struct RemoteRepo: Codable, Hashable, Sendable, Identifiable {
    /// The folder's name, never its path.
    public var id: String
    public var isDefault: Bool
    /// The sparse-checkout presets of the repository's approved setup file (runner 1.16).
    public var sparse: [String]

    public init(id: String, isDefault: Bool = false, sparse: [String] = []) {
        self.id = id
        self.isDefault = isDefault
        self.sparse = sparse
    }

    enum CodingKeys: String, CodingKey {
        case id, sparse
        case isDefault = "default"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        isDefault = (try? c.decodeIfPresent(Bool.self, forKey: .isDefault)) ?? false
        sparse = (try? c.decodeIfPresent([String].self, forKey: .sparse)) ?? []
    }
}

/// The computer's own switch (`session_remote.py on`), as its runner last said.
public enum ComputerSwitch: String, LenientEnum, CaseIterable {
    case on
    case off
    case unknown

    public static let unknownValue = ComputerSwitch.unknown
}

/// What a coding agent can do from the app on one computer, as its runner reports it
/// (feature `sessions_agents`). A field left out reads as `false`.
public struct AgentSupports: Codable, Hashable, Sendable {
    public var prompts: Bool
    public var questions: Bool
    public var sessionRules: Bool
    public var images: Bool
    public var sendNow: Bool
    public var shell: Bool
    /// Runner 1.12: starts a new branch from a base, and checks out a pull request's head.
    public var startSource: Bool
    /// The agent compacts its context when sent `/compact`; left out reads as `false`.
    public var compact: Bool
    /// Runner 1.19: one sub-agent or task of a running session can be stopped on its own.
    public var stopTask: Bool
    /// Runner 1.20: a session open in a terminal can be closed there and continued from the app.
    public var takeOver: Bool
    /// Runner 1.16: a repository's setup file, sparse presets and per-folder variables.
    public var repoSetup: Bool
    /// Runner 1.23: the conversation can continue from before one of its messages, and fork
    /// (hub-api.md §8.25). Claude Code only; `everything` leaves it out, as an older runner does.
    public var rewind: Bool
    /// Runner 1.23: reads the commands and skills of a session's folder for the `/` menu (§8.26).
    public var slash: Bool

    public static let everything = AgentSupports(
        prompts: true, questions: true, sessionRules: true, images: true, sendNow: true, shell: true,
        startSource: true)
    public static let nothing = AgentSupports()

    public init(
        prompts: Bool = false, questions: Bool = false, sessionRules: Bool = false, images: Bool = false,
        sendNow: Bool = false, shell: Bool = false, startSource: Bool = false, compact: Bool = false,
        stopTask: Bool = false, takeOver: Bool = false, repoSetup: Bool = false, rewind: Bool = false,
        slash: Bool = false
    ) {
        self.slash = slash
        self.rewind = rewind
        self.repoSetup = repoSetup
        self.takeOver = takeOver
        self.stopTask = stopTask
        self.compact = compact
        self.startSource = startSource
        self.prompts = prompts
        self.questions = questions
        self.sessionRules = sessionRules
        self.images = images
        self.sendNow = sendNow
        self.shell = shell
    }

    enum CodingKeys: String, CodingKey {
        case prompts, questions, images, shell, compact, rewind, slash
        case stopTask = "stop_task"
        case takeOver = "take_over"
        case repoSetup = "repo_setup"
        case startSource = "start_source"
        case sessionRules = "session_rules"
        case sendNow = "send_now"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        prompts = (try? c.decodeIfPresent(Bool.self, forKey: .prompts)) ?? false
        questions = (try? c.decodeIfPresent(Bool.self, forKey: .questions)) ?? false
        sessionRules = (try? c.decodeIfPresent(Bool.self, forKey: .sessionRules)) ?? false
        images = (try? c.decodeIfPresent(Bool.self, forKey: .images)) ?? false
        sendNow = (try? c.decodeIfPresent(Bool.self, forKey: .sendNow)) ?? false
        shell = (try? c.decodeIfPresent(Bool.self, forKey: .shell)) ?? false
        startSource = (try? c.decodeIfPresent(Bool.self, forKey: .startSource)) ?? false
        compact = (try? c.decodeIfPresent(Bool.self, forKey: .compact)) ?? false
        stopTask = (try? c.decodeIfPresent(Bool.self, forKey: .stopTask)) ?? false
        takeOver = (try? c.decodeIfPresent(Bool.self, forKey: .takeOver)) ?? false
        repoSetup = (try? c.decodeIfPresent(Bool.self, forKey: .repoSetup)) ?? false
        rewind = (try? c.decodeIfPresent(Bool.self, forKey: .rewind)) ?? false
        slash = (try? c.decodeIfPresent(Bool.self, forKey: .slash)) ?? false
    }
}

/// What an agent's own mode lets it do without asking (runner 1.23, hub-api.md §8.4 "ACP agents'
/// models and modes"). A kind this app does not know is never offered: the hub only lists the four.
public enum AgentModeKind: String, Codable, Hashable, Sendable {
    /// It asks before it acts.
    case ask
    /// Read only.
    case plan
    /// It edits unasked: goes with "accept edits" (or auto).
    case edits
    /// It approves everything by itself and nothing reviews it: never what auto means, only an explicit
    /// choice, confirmed for that one message, on a computer that allowed it (`allowed`).
    case skip
}

/// A mode an agent reached through ACP offers and whose meaning its runner knows.
public struct AgentMode: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var kind: AgentModeKind
    /// Always true for a mode that asks; a `skip` one only while the computer's own switch allows it
    /// (`session_remote.py skip-all allow`). A runner that does not say allows none.
    public var allowed: Bool

    public init(id: String, name: String? = nil, kind: AgentModeKind, allowed: Bool = true) {
        self.id = id
        self.name = name ?? id
        self.kind = kind
        self.allowed = allowed
    }

    enum CodingKeys: String, CodingKey { case id, name, kind, allowed }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        let named = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        name = named.isEmpty ? id : named
        kind = try c.decode(AgentModeKind.self, forKey: .kind)
        let said = (try? c.decodeIfPresent(Bool.self, forKey: .allowed)) ?? nil
        allowed = kind != .skip || said == true
    }

    /// A mode that approves everything by itself: confirmed by the user for each message, never
    /// remembered, never what a permission mode stands for.
    public var skipsEverything: Bool { kind == .skip }

    /// Whether the picker offers this mode with `permission` (`default`, `acceptEdits`, `plan`, `auto`): one
    /// that edits unasked only with accept edits, one that asks nothing only where the computer allows it,
    /// the others with any. `auto` never stands for a mode that asks nothing.
    public func goes(with permission: String) -> Bool {
        switch kind {
        case .skip: allowed
        case .edits: permission == "acceptEdits"
        case .ask, .plan: permission != "plan" || kind == .plan
        }
    }
}

/// A coding agent a computer's runner found: `claude` (Claude Code) or `codex`; an id this app
/// does not know is kept and shown as the hub names it.
public struct MachineAgent: Codable, Hashable, Sendable, Identifiable {
    public static let claude = "claude"
    public static let codex = "codex"
    /// Claude Code alone, with everything: what an older hub or runner means.
    public static let claudeOnly = [MachineAgent(id: claude, supports: .everything)]

    public var id: String
    public var supports: AgentSupports
    /// The models its runner offers for it (feature `sessions_race`, runner 1.6); `[]` means the
    /// agent's own default only, and is what an older hub or runner says.
    public var models: [String]
    /// The reasoning efforts its runner offers; `[]` means the agent takes none.
    public var efforts: [String]
    /// The modes of an agent reached through ACP that its runner knows the meaning of (runner 1.23);
    /// `[]` means none is offered, and is what an older hub or runner says.
    public var modes: [AgentMode]

    public init(
        id: String, supports: AgentSupports = .nothing, models: [String] = [], efforts: [String] = [],
        modes: [AgentMode] = []
    ) {
        self.id = id
        self.supports = supports
        self.models = models
        self.efforts = efforts
        self.modes = modes
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        supports = (try? c.decodeIfPresent(AgentSupports.self, forKey: .supports)) ?? .nothing
        models = c.lossy(String.self, .models).filter { !$0.isEmpty }
        efforts = c.lossy(String.self, .efforts).filter { !$0.isEmpty }
        modes = c.lossy(AgentMode.self, .modes)
    }

    /// The agents the runner drives through the Agent Client Protocol (runner 1.22): Gemini CLI,
    /// OpenCode, GitHub Copilot CLI and Cursor CLI. They take text only (the web app's `acpLimits`).
    public static let acp = ["gemini", "opencode", "copilot", "cursor"]

    /// Whether `agent` is one of those.
    public static func isACP(_ agent: String?) -> Bool {
        guard let agent else { return false }
        return acp.contains(agent)
    }

    /// Whether `agent` may edit and run commands without asking, whatever the mode (the hub's
    /// `ACTS_UNASKED`): OpenCode by default, Cursor CLI as unconfirmed.
    public static func actsUnasked(_ agent: String) -> Bool { ["opencode", "cursor"].contains(agent) }

    /// Whether Lineup can hold it to reading: plan mode, or a read-only mode of its own.
    public var canReadOnly: Bool { !Self.isACP(id) || modes.contains { $0.kind == .plan } }

    /// Who speaks in a session: "Claude" for Claude Code, the agent's own name otherwise.
    public static func speaker(_ agent: String?) -> String {
        agent == nil || agent == claude ? "Claude" : name(of: agent)
    }

    /// The product name people know: Claude Code, Codex, Gemini CLI, OpenCode, GitHub Copilot CLI,
    /// Cursor CLI, else the hub's id.
    public static func name(of agent: String?) -> String {
        switch agent {
        case nil, claude: "Claude Code"
        case codex: "Codex"
        // Driven through the Agent Client Protocol (runner 1.22).
        case "gemini": "Gemini CLI"
        case "opencode": "OpenCode"
        case "copilot": "GitHub Copilot CLI"
        case "cursor": "Cursor CLI"
        case let other?: other
        }
    }
}

/// One computer, as the app's switch and its runner see it.
public struct RemoteMachine: Codable, Hashable, Sendable, Identifiable {
    public var machine: String
    /// The app's switch for this computer.
    public var enabled: Bool
    /// `nil` while no runner ever reported.
    public var computer: ComputerSwitch?
    /// A live runner token is paired for it.
    public var runner: Bool
    /// Its runner asked within 90 seconds.
    public var online: Bool
    public var lastPollAt: Date?
    /// The folders it allows a new session in.
    public var repos: [RemoteRepo]
    /// The coder container.
    public var coder: Bool
    public var runnerVersion: String?
    /// Enabled, computer on and a runner: sending and starting work.
    public var ready: Bool
    /// Shell commands from the app, the computer's own switch (`session_remote.py shell on`) as
    /// its runner last said; `nil` from a runner older than 1.3 or an older hub.
    public var shell: ComputerSwitch?
    /// Interactive terminals (§8.22, `sessions_terminal`), the computer's own switch
    /// (`session_remote.py terminal on`) as its runner last said; `nil` from an older hub or runner.
    public var terminal: ComputerSwitch?
    /// Its runner is behind the hub's expected version; `false` from an older hub.
    public var runnerNeedsUpdate: Bool
    /// The worktree clean-up preview its runner reported; `nil` from an older hub or runner.
    public var cleanup: CleanupPreview?
    /// The coding agents its runner found; Claude Code alone from an older hub or runner.
    public var agents: [MachineAgent]

    public init(
        machine: String, enabled: Bool = false, computer: ComputerSwitch? = nil, runner: Bool = false,
        online: Bool = false, lastPollAt: Date? = nil, repos: [RemoteRepo] = [], coder: Bool = false,
        runnerVersion: String? = nil, ready: Bool = false, shell: ComputerSwitch? = nil, runnerNeedsUpdate: Bool = false,
        cleanup: CleanupPreview? = nil, agents: [MachineAgent] = MachineAgent.claudeOnly,
        terminal: ComputerSwitch? = nil
    ) {
        self.terminal = terminal
        self.agents = agents
        self.cleanup = cleanup
        self.runnerNeedsUpdate = runnerNeedsUpdate
        self.shell = shell
        self.machine = machine
        self.enabled = enabled
        self.computer = computer
        self.runner = runner
        self.online = online
        self.lastPollAt = lastPollAt
        self.repos = repos
        self.coder = coder
        self.runnerVersion = runnerVersion
        self.ready = ready
    }

    enum CodingKeys: String, CodingKey {
        case machine, enabled, computer, runner, online, repos, coder, ready, shell, cleanup, agents, terminal
        case lastPollAt = "last_poll_at"
        case runnerVersion = "runner_version"
        case runnerNeedsUpdate = "runner_needs_update"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        runnerNeedsUpdate = (try? c.decodeIfPresent(Bool.self, forKey: .runnerNeedsUpdate)) ?? false
        machine = try c.decode(String.self, forKey: .machine)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        computer = try? c.decodeIfPresent(ComputerSwitch.self, forKey: .computer)
        runner = (try? c.decodeIfPresent(Bool.self, forKey: .runner)) ?? false
        online = (try? c.decodeIfPresent(Bool.self, forKey: .online)) ?? false
        lastPollAt = try? c.decodeIfPresent(Date.self, forKey: .lastPollAt)
        repos = c.lossy(RemoteRepo.self, .repos)
        coder = (try? c.decodeIfPresent(Bool.self, forKey: .coder)) ?? false
        runnerVersion = try? c.decodeIfPresent(String.self, forKey: .runnerVersion)
        ready = (try? c.decodeIfPresent(Bool.self, forKey: .ready)) ?? false
        shell = try? c.decodeIfPresent(ComputerSwitch.self, forKey: .shell)
        terminal = try? c.decodeIfPresent(ComputerSwitch.self, forKey: .terminal)
        cleanup = try? c.decodeIfPresent(CleanupPreview.self, forKey: .cleanup)
        agents = c.contains(.agents) ? c.lossy(MachineAgent.self, .agents) : MachineAgent.claudeOnly
    }

    public var id: String { machine }

    /// What `agent` can do from the app here: as the runner reports it, everything for Claude
    /// Code when it names no agent, and nothing for an agent it does not report.
    public func supports(_ agent: String) -> AgentSupports {
        if let found = agents.first(where: { $0.id == agent }) { return found.supports }
        return agent == MachineAgent.claude ? .everything : .nothing
    }

    /// The models this computer offers for `agent` (a race picks among them); `[]` is its default only.
    public func models(for agent: String) -> [String] {
        agents.first(where: { $0.id == agent })?.models ?? []
    }

    /// The efforts this computer offers for `agent`; `[]` means it takes none.
    public func efforts(for agent: String) -> [String] {
        agents.first(where: { $0.id == agent })?.efforts ?? []
    }

    /// The modes `agent` offers here that go with `permission`: the hub refuses the others, so the
    /// pickers never offer them. `[]` means the agent offers none.
    public func agentModes(for agent: String, permission: String) -> [AgentMode] {
        (agents.first(where: { $0.id == agent })?.modes ?? []).filter { $0.goes(with: permission) }
    }

    /// The agents a new session may start with here, Claude Code first; Claude Code alone on a
    /// hub without `sessions_agents`.
    public func startAgents(offered: Bool) -> [MachineAgent] {
        guard offered else { return MachineAgent.claudeOnly }
        return agents.filter { $0.id == MachineAgent.claude } + agents.filter { $0.id != MachineAgent.claude }
    }

    /// The computer runs shell commands from the app: its runner said `on`. Off, unknown or not
    /// said (a runner older than 1.3) all read as off.
    public var runsShell: Bool { shell == .on }

    /// The computer takes terminals from the app (§8.22): its runner said `on`.
    public var runsTerminal: Bool { terminal == .on }

    /// Why a terminal cannot open on this computer now; `nil` when it can. `.off` is the switch
    /// (`session_remote.py terminal on`), `.unsaid` a runner older than 1.22 or a hub without it.
    public var terminalBlocker: TerminalBlocker? {
        switch terminal {
        case .on: nil
        case .off: .off
        case .unknown, nil: .unsaid
        }
    }

    /// The repository a new session starts in when none is chosen.
    public var defaultRepo: RemoteRepo? { repos.first(where: \.isDefault) ?? repos.first }

    /// A runner that takes images and "send now" (1.1, docs/hub-api.md §8.4); an older one
    /// would run the text alone.
    public var takesImagesAndSendNow: Bool {
        guard let runnerVersion else { return false }
        let parts = runnerVersion.split(separator: ".").map { Int($0) ?? 0 }
        let major = parts.first ?? 0
        let minor = parts.count > 1 ? parts[1] : 0
        return major > 1 || (major == 1 && minor >= 1)
    }

    /// What stands between this computer and a message, first missing first.
    public var blocker: RemoteBlocker? {
        if ready { return nil }
        if !enabled { return .appSwitchOff }
        if !runner { return .noRunner }
        if computer != .on { return .computerOff }
        return .notReady
    }
}

/// Why a computer cannot take a message now.
public enum RemoteBlocker: String, Hashable, Sendable, CaseIterable {
    /// The app's switch is off.
    case appSwitchOff = "app_off"
    /// No runner is paired for it.
    case noRunner = "no_runner"
    /// Its own switch is off, or its runner never said (`session_remote.py on`).
    case computerOff = "computer_off"
    /// Anything else the hub reports as not ready.
    case notReady = "not_ready"
}

/// `GET /sessions/remote`
public struct RemoteOverview: Codable, Hashable, Sendable {
    public struct QueueHours: Codable, Hashable, Sendable {
        public var `default`: Int
        public var max: Int

        public init(default: Int = 48, max: Int = 168) {
            self.default = `default`
            self.max = max
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.default = (try? c.decodeIfPresent(Int.self, forKey: .default)) ?? 48
            max = (try? c.decodeIfPresent(Int.self, forKey: .max)) ?? 168
        }

        enum CodingKeys: String, CodingKey {
            case `default`, max
        }
    }

    public var machines: [RemoteMachine]
    public var queueHours: QueueHours
    public var promptMinutes: Int
    /// The modes a message may run in (`default`, `acceptEdits`, `plan`, `auto`), as the hub lists them.
    public var permissionModes: [String]
    /// The mode the pickers start on (`auto` since the agents' auto mode); nil from an older hub.
    public var defaultPermissionMode: String?

    public static let knownModes = ["default", "acceptEdits", "plan"]

    public init(
        machines: [RemoteMachine] = [], queueHours: QueueHours = QueueHours(), promptMinutes: Int = 30,
        permissionModes: [String] = RemoteOverview.knownModes, defaultPermissionMode: String? = nil
    ) {
        self.machines = machines
        self.queueHours = queueHours
        self.promptMinutes = promptMinutes
        self.permissionModes = permissionModes
        self.defaultPermissionMode = defaultPermissionMode
    }

    enum CodingKeys: String, CodingKey {
        case machines
        case queueHours = "queue_hours"
        case promptMinutes = "prompt_minutes"
        case permissionModes = "permission_modes"
        case defaultPermissionMode = "default_permission_mode"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        machines = c.lossy(RemoteMachine.self, .machines)
        queueHours = (try? c.decodeIfPresent(QueueHours.self, forKey: .queueHours)) ?? QueueHours()
        promptMinutes = (try? c.decodeIfPresent(Int.self, forKey: .promptMinutes)) ?? 30
        let modes = (try? c.decodeIfPresent([String].self, forKey: .permissionModes)) ?? []
        permissionModes = modes.isEmpty ? Self.knownModes : modes
        defaultPermissionMode = try? c.decodeIfPresent(String.self, forKey: .defaultPermissionMode)
    }

    /// The mode a picker starts on: the hub's own default when it offers it, else `default`.
    public var startingMode: String {
        Self.startingMode(permissionModes, preferred: defaultPermissionMode)
    }

    public static func startingMode(_ modes: [String], preferred: String?) -> String {
        if let preferred, modes.contains(preferred) { return preferred }
        return modes.contains("default") ? "default" : (modes.first ?? "default")
    }

    public func machine(_ name: String) -> RemoteMachine? {
        machines.first { $0.machine == name }
    }

    /// The computers a new session can start on now.
    public var ready: [RemoteMachine] { machines.filter(\.ready) }
}

/// `PUT /sessions/remote/machines/{machine}`
public struct RemoteMachineSwitch: Codable, Hashable, Sendable {
    public var enabled: Bool

    public init(enabled: Bool) {
        self.enabled = enabled
    }
}

public struct RemoteMachineAnswer: Codable, Hashable, Sendable {
    public var machine: RemoteMachine

    public init(machine: RemoteMachine) {
        self.machine = machine
    }
}

public enum RemoteCommandState: String, LenientEnum, CaseIterable {
    case queued
    case running
    case done
    case failed
    case canceled
    case expired
    case unknown

    public static let unknownValue = RemoteCommandState.unknown

    /// Waiting or running: the message can still be canceled.
    public var isActive: Bool { self == .queued || self == .running }
}

/// Why a queued message waits on its computer.
public enum RemoteCommandHeld: String, LenientEnum, CaseIterable {
    /// The session is open in a terminal there: it runs once that one ends.
    case openInTerminal = "open_in_terminal"
    /// Another message to the session runs, or the computer runs as many as it takes.
    case busy
    /// The message may close that terminal (§8.17): once its turn there is over.
    case terminalBusy = "terminal_busy"
    /// Claude Code was asked to close there and did not.
    case terminalStays = "terminal_stays"
    case unknown

    public static let unknownValue = RemoteCommandHeld.unknown

    /// A terminal holds the message back: "send now" closes it.
    public var isTerminal: Bool { self == .openInTerminal || self == .terminalBusy || self == .terminalStays }
}

/// A message to a session, a new session or a shell command, queued for a computer.
public struct RemoteCommand: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var machine: String
    /// `send`, `start` or `shell`; a kind a later hub adds is kept as it is named.
    public var kind: String
    public var sessionID: String
    public var repo: String?
    public var branch: String?
    public var permissionMode: String?
    /// The message; `nil` once the command ended.
    public var text: String?
    public var state: RemoteCommandState
    public var held: RemoteCommandHeld?
    public var stopRequested: Bool
    public var createdAt: Date?
    public var expiresAt: Date?
    public var startedAt: Date?
    public var finishedAt: Date?
    /// Why it failed, or the last news.
    public var detail: String?
    /// The prompt waiting for the user, if any.
    public var prompt: RemotePrompt?
    /// Sent with "send now": it interrupted the turn under way.
    public var now: Bool
    /// The images sent with it, listed without their data; `[]` on an older hub.
    public var attachments: [RemoteAttachment]
    /// Claims so far: above 1 once its computer's runner restarted. `nil` on an older hub.
    public var attempts: Int?
    /// A shell command's time limit; `nil` for the other kinds.
    public var timeoutSeconds: Int?
    /// The model asked for (feature `sessions_race`); `nil` is the agent's default, or an older hub.
    public var model: String?
    /// The effort asked for; `nil` is the agent's default, or an older hub.
    public var effort: String?
    /// The mode an ACP agent was asked to work in (runner 1.23); `nil` is the agent's own, or an older hub.
    public var agentMode: String?
    /// Feature `sessions_queue` (hub-api.md §8.17): still waiting and not taken by its computer, so it
    /// can be edited, moved and merged. `false` on an older hub.
    public var editable: Bool
    /// Its place among the session's waiting messages, 1 first.
    public var position: Int?
    /// A failed message that holds back the ones behind it until Retry or Discard.
    public var paused: Bool
    public var retryable: Bool
    /// How the reply was cut short: `max_tokens`, `max_turns` or `interrupted`.
    public var cutOff: String?

    public init(
        id: String, machine: String, kind: String = "send", sessionID: String, repo: String? = nil,
        branch: String? = nil, permissionMode: String? = "default", text: String? = nil,
        state: RemoteCommandState = .queued, held: RemoteCommandHeld? = nil, stopRequested: Bool = false,
        createdAt: Date? = nil, expiresAt: Date? = nil, startedAt: Date? = nil, finishedAt: Date? = nil,
        detail: String? = nil, prompt: RemotePrompt? = nil, now: Bool = false, attachments: [RemoteAttachment] = [],
        attempts: Int? = nil, timeoutSeconds: Int? = nil, model: String? = nil,
        effort: String? = nil, editable: Bool = false, position: Int? = nil, paused: Bool = false,
        retryable: Bool = false, cutOff: String? = nil, agentMode: String? = nil
    ) {
        self.agentMode = agentMode
        self.editable = editable
        self.position = position
        self.paused = paused
        self.retryable = retryable
        self.cutOff = cutOff
        self.effort = effort
        self.model = model
        self.timeoutSeconds = timeoutSeconds
        self.now = now
        self.attachments = attachments
        self.attempts = attempts
        self.id = id
        self.machine = machine
        self.kind = kind
        self.sessionID = sessionID
        self.repo = repo
        self.branch = branch
        self.permissionMode = permissionMode
        self.text = text
        self.state = state
        self.held = held
        self.stopRequested = stopRequested
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.detail = detail
        self.prompt = prompt
    }

    enum CodingKeys: String, CodingKey {
        case id, machine, kind, repo, branch, text, state, held, detail, prompt, now, attachments, attempts, model, effort
        case editable, position, paused, retryable
        case agentMode = "agent_mode"
        case cutOff = "cut_off"
        case sessionID = "session_id"
        case permissionMode = "permission_mode"
        case stopRequested = "stop_requested"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case timeoutSeconds = "timeout_seconds"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        machine = (try? c.decodeIfPresent(String.self, forKey: .machine)) ?? ""
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "send"
        sessionID = (try? c.decodeIfPresent(String.self, forKey: .sessionID)) ?? ""
        repo = try? c.decodeIfPresent(String.self, forKey: .repo)
        branch = try? c.decodeIfPresent(String.self, forKey: .branch)
        permissionMode = try? c.decodeIfPresent(String.self, forKey: .permissionMode)
        text = try? c.decodeIfPresent(String.self, forKey: .text)
        state = (try? c.decodeIfPresent(RemoteCommandState.self, forKey: .state)) ?? .unknown
        held = try? c.decodeIfPresent(RemoteCommandHeld.self, forKey: .held)
        stopRequested = (try? c.decodeIfPresent(Bool.self, forKey: .stopRequested)) ?? false
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        expiresAt = try? c.decodeIfPresent(Date.self, forKey: .expiresAt)
        startedAt = try? c.decodeIfPresent(Date.self, forKey: .startedAt)
        finishedAt = try? c.decodeIfPresent(Date.self, forKey: .finishedAt)
        detail = try? c.decodeIfPresent(String.self, forKey: .detail)
        prompt = try? c.decodeIfPresent(RemotePrompt.self, forKey: .prompt)
        now = (try? c.decodeIfPresent(Bool.self, forKey: .now)) ?? false
        attachments = c.lossy(RemoteAttachment.self, .attachments)
        attempts = try? c.decodeIfPresent(Int.self, forKey: .attempts)
        timeoutSeconds = try? c.decodeIfPresent(Int.self, forKey: .timeoutSeconds)
        model = try? c.decodeIfPresent(String.self, forKey: .model)
        effort = try? c.decodeIfPresent(String.self, forKey: .effort)
        agentMode = try? c.decodeIfPresent(String.self, forKey: .agentMode)
        editable = (try? c.decodeIfPresent(Bool.self, forKey: .editable)) ?? false
        position = try? c.decodeIfPresent(Int.self, forKey: .position)
        paused = (try? c.decodeIfPresent(Bool.self, forKey: .paused)) ?? false
        retryable = (try? c.decodeIfPresent(Bool.self, forKey: .retryable)) ?? false
        cutOff = try? c.decodeIfPresent(String.self, forKey: .cutOff)
    }

    public var startsSession: Bool { kind == "start" }

    /// A `!` command run in the session's folder, never a message to Claude.
    public var isShell: Bool { kind == "shell" }

    /// The id a message shown before the hub answered carries: its idempotency key.
    public static func localID(key: String) -> String { "local-\(key)" }

    /// Shown here before the hub answered: it has no id there yet, so nothing can be done to it.
    public var isShownOnly: Bool { id.hasPrefix("local-") }

    /// A message shown the moment it is sent, queued, until the hub's copy replaces it.
    public static func shown(_ message: RemoteSend, machine: String, key: String, at date: Date) -> RemoteCommand {
        RemoteCommand(
            id: localID(key: key), machine: machine, sessionID: message.sessionID, permissionMode: message.permissionMode ?? "default",
            text: message.text, state: .queued, createdAt: date, now: message.now ?? false,
            attachments: (message.attachments ?? []).map { RemoteAttachment(type: $0.type, mediaType: $0.mediaType) },
            model: message.model.name, effort: message.effort.name, agentMode: message.agentMode.name)
    }

    /// Shown before the hub's answer to a cancel: a queued message is canceled, a running one
    /// asked to stop, as the hub does it.
    public func cancelling(at date: Date) -> RemoteCommand {
        var next = self
        switch state {
        case .queued:
            next.state = .canceled
            next.finishedAt = date
        case .running:
            next.stopRequested = true
        default:
            break
        }
        return next
    }
}

extension [RemoteCommand] {
    /// `command` in place of the one with `id` (its own id by default), or first, newest first.
    public func upserting(_ command: RemoteCommand, replacing id: String? = nil) -> [RemoteCommand] {
        var list = self
        let target = id ?? command.id
        list.removeAll { $0.id == command.id && $0.id != target }
        if let index = list.firstIndex(where: { $0.id == target }) {
            list[index] = command
        } else {
            list.insert(command, at: 0)
        }
        return list
    }
}

extension [RemotePrompt] {
    /// `prompt` back among the others, newest first, once.
    public func restoring(_ prompt: RemotePrompt) -> [RemotePrompt] {
        (filter { $0.id != prompt.id } + [prompt]).sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    }
}

/// An image sent with a message, as the app gets it back: its type and size, never its data.
public struct RemoteAttachment: Codable, Hashable, Sendable {
    public var type: String
    public var mediaType: String?
    public var bytes: Int?

    public init(type: String = "image", mediaType: String? = nil, bytes: Int? = nil) {
        self.type = type
        self.mediaType = mediaType
        self.bytes = bytes
    }

    enum CodingKeys: String, CodingKey {
        case type, bytes
        case mediaType = "media_type"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? "image"
        mediaType = try? c.decodeIfPresent(String.self, forKey: .mediaType)
        bytes = try? c.decodeIfPresent(Int.self, forKey: .bytes)
    }
}

/// An image attached to a message (`attachments` of send): PNG, JPEG, GIF or WebP, checked on
/// its own bytes by the hub and again on the computer.
public struct RemoteImage: Codable, Hashable, Sendable {
    public static let maxCount = 4
    /// Decoded, what Claude takes.
    public static let maxBytes = 3_750_000
    public static let mediaTypes = ["image/png", "image/jpeg", "image/gif", "image/webp"]

    public var type: String
    public var mediaType: String
    /// Base64.
    public var data: String

    enum CodingKeys: String, CodingKey {
        case type, data
        case mediaType = "media_type"
    }

    /// `nil` for bytes that are not one of the four types, or too large: the hub would refuse them.
    public init?(data: Data) {
        guard data.count <= Self.maxBytes, let mediaType = Self.mediaType(of: data) else { return nil }
        self.type = "image"
        self.mediaType = mediaType
        self.data = data.base64EncodedString()
    }

    /// The type read from the first bytes, as the hub reads it.
    public static func mediaType(of data: Data) -> String? {
        let head = [UInt8](data.prefix(12))
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return "image/png" }
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if head.starts(with: Array("GIF87a".utf8)) || head.starts(with: Array("GIF89a".utf8)) { return "image/gif" }
        if head.count == 12, head.starts(with: Array("RIFF".utf8)), Array(head[8..<12]) == Array("WEBP".utf8) { return "image/webp" }
        return nil
    }
}

public struct RemoteCommandAnswer: Codable, Hashable, Sendable {
    public var command: RemoteCommand

    public init(command: RemoteCommand) {
        self.command = command
    }
}

public struct RemoteCommandsPage: Codable, Hashable, Sendable {
    public var commands: [RemoteCommand]

    public init(commands: [RemoteCommand] = []) {
        self.commands = commands
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        commands = c.lossy(RemoteCommand.self, .commands)
    }
}

public enum RemotePromptKind: String, LenientEnum, CaseIterable {
    /// A permission prompt: Claude Code asks to run a tool.
    case permission
    /// `AskUserQuestion`: questions with choices.
    case question
    /// `ExitPlanMode`: a plan to approve.
    case plan
    case unknown

    public static let unknownValue = RemotePromptKind.unknown
}

public enum RemotePromptState: String, LenientEnum, CaseIterable {
    case pending
    case answered
    case expired
    case canceled
    case unknown

    public static let unknownValue = RemotePromptState.unknown
}

public enum RemoteDecision: String, LenientEnum, CaseIterable {
    case allow
    case deny
    case unknown

    public static let unknownValue = RemoteDecision.unknown
}

public struct RemoteQuestionOption: Codable, Hashable, Sendable, Identifiable {
    public var label: String
    public var description: String?

    public init(label: String, description: String? = nil) {
        self.label = label
        self.description = description
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = try c.decode(String.self, forKey: .label)
        description = try? c.decodeIfPresent(String.self, forKey: .description)
    }

    public var id: String { label }
}

public struct RemoteQuestion: Codable, Hashable, Sendable, Identifiable {
    /// The question's text, which its answer is keyed by.
    public var question: String
    public var header: String?
    public var multiSelect: Bool
    public var options: [RemoteQuestionOption]

    public init(question: String, header: String? = nil, multiSelect: Bool = false, options: [RemoteQuestionOption] = []) {
        self.question = question
        self.header = header
        self.multiSelect = multiSelect
        self.options = options
    }

    enum CodingKeys: String, CodingKey {
        case question, header, options
        case multiSelect = "multi_select"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        question = try c.decode(String.self, forKey: .question)
        header = try? c.decodeIfPresent(String.self, forKey: .header)
        multiSelect = (try? c.decodeIfPresent(Bool.self, forKey: .multiSelect)) ?? false
        options = c.lossy(RemoteQuestionOption.self, .options)
    }

    public var id: String { question }
}

/// An answer to one question: a label, several for a multiple choice, or the user's own words.
public enum RemoteAnswerValue: Codable, Hashable, Sendable {
    case one(String)
    case many([String])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let many = try? container.decode([String].self) {
            self = .many(many)
        } else {
            self = .one(try container.decode(String.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .one(let value): try container.encode(value)
        case .many(let values): try container.encode(values)
        }
    }

    public var labels: [String] {
        switch self {
        case .one(let value): [value]
        case .many(let values): values
        }
    }
}

/// A permission prompt, a question or a plan the session waits on.
public struct RemotePrompt: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var commandID: String?
    public var sessionID: String
    public var machine: String
    public var kind: RemotePromptKind
    public var tool: String?
    /// At most 200 characters, redacted.
    public var summary: String?
    /// The command, the edit or the plan: at most 4000 characters, redacted.
    public var detail: String?
    public var questions: [RemoteQuestion]?
    public var state: RemotePromptState
    public var decision: RemoteDecision?
    public var message: String?
    public var answers: [String: RemoteAnswerValue]?
    public var createdAt: Date?
    public var expiresAt: Date?
    public var answeredAt: Date?
    /// The runner's judgment; `nil` on an older hub.
    public var risk: RemoteRisk?
    /// What the app preselects; `nil` on an older hub (then Deny on a risky prompt, else Allow).
    public var defaultDecision: RemoteDecision?
    /// What "Always for this session" allows, one line per rule, folder or mode; `[]` = not offered.
    public var sessionRules: [String]
    /// Sent back with `scope: "session"`: binds the answer to exactly these rules.
    public var sessionDigest: String?
    /// How an allow was given: `once` or `session`.
    public var scope: String?
    /// A push went out for it (nobody was looking).
    public var pushed: Bool

    public init(
        id: String, commandID: String? = nil, sessionID: String, machine: String, kind: RemotePromptKind,
        tool: String? = nil, summary: String? = nil, detail: String? = nil, questions: [RemoteQuestion]? = nil,
        state: RemotePromptState = .pending, decision: RemoteDecision? = nil, message: String? = nil,
        answers: [String: RemoteAnswerValue]? = nil, createdAt: Date? = nil, expiresAt: Date? = nil,
        answeredAt: Date? = nil, risk: RemoteRisk? = nil, defaultDecision: RemoteDecision? = nil,
        sessionRules: [String] = [], sessionDigest: String? = nil, scope: String? = nil, pushed: Bool = false
    ) {
        self.risk = risk
        self.defaultDecision = defaultDecision
        self.sessionRules = sessionRules
        self.sessionDigest = sessionDigest
        self.scope = scope
        self.pushed = pushed
        self.id = id
        self.commandID = commandID
        self.sessionID = sessionID
        self.machine = machine
        self.kind = kind
        self.tool = tool
        self.summary = summary
        self.detail = detail
        self.questions = questions
        self.state = state
        self.decision = decision
        self.message = message
        self.answers = answers
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.answeredAt = answeredAt
    }

    enum CodingKeys: String, CodingKey {
        case id, machine, kind, tool, summary, detail, questions, state, decision, message, answers, risk, scope, pushed
        case commandID = "command_id"
        case sessionID = "session_id"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case answeredAt = "answered_at"
        case defaultDecision = "default_decision"
        case sessionRules = "session_rules"
        case sessionDigest = "session_digest"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        commandID = try? c.decodeIfPresent(String.self, forKey: .commandID)
        sessionID = (try? c.decodeIfPresent(String.self, forKey: .sessionID)) ?? ""
        machine = (try? c.decodeIfPresent(String.self, forKey: .machine)) ?? ""
        kind = (try? c.decodeIfPresent(RemotePromptKind.self, forKey: .kind)) ?? .unknown
        tool = try? c.decodeIfPresent(String.self, forKey: .tool)
        summary = try? c.decodeIfPresent(String.self, forKey: .summary)
        detail = try? c.decodeIfPresent(String.self, forKey: .detail)
        let questions = c.lossy(RemoteQuestion.self, .questions)
        self.questions = questions.isEmpty ? nil : questions
        state = (try? c.decodeIfPresent(RemotePromptState.self, forKey: .state)) ?? .unknown
        decision = try? c.decodeIfPresent(RemoteDecision.self, forKey: .decision)
        message = try? c.decodeIfPresent(String.self, forKey: .message)
        answers = try? c.decodeIfPresent([String: RemoteAnswerValue].self, forKey: .answers)
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        expiresAt = try? c.decodeIfPresent(Date.self, forKey: .expiresAt)
        answeredAt = try? c.decodeIfPresent(Date.self, forKey: .answeredAt)
        risk = try? c.decodeIfPresent(RemoteRisk.self, forKey: .risk)
        defaultDecision = try? c.decodeIfPresent(RemoteDecision.self, forKey: .defaultDecision)
        sessionRules = ((try? c.decodeIfPresent([Lossy<String>].self, forKey: .sessionRules)) ?? nil)?
            .compactMap(\.value).filter { !$0.isEmpty } ?? []
        sessionDigest = try? c.decodeIfPresent(String.self, forKey: .sessionDigest)
        scope = try? c.decodeIfPresent(String.self, forKey: .scope)
        pushed = (try? c.decodeIfPresent(Bool.self, forKey: .pushed)) ?? false
    }

    /// A question card needs choices to tap; a question without any is answered in words.
    public var isQuestion: Bool { kind == .question && !(questions ?? []).isEmpty }

    /// The runner flagged what it would run as hard to undo or reaching past the computer.
    public var isRisky: Bool { risk?.level == .high }

    /// The answer preselected: the hub's, else Deny on a risky prompt and Allow otherwise.
    public var preselected: RemoteDecision {
        if let defaultDecision, defaultDecision != .unknown { return defaultDecision }
        return isRisky ? .deny : .allow
    }

    /// "Always for this session" is offered: a permission prompt with rules and their digest.
    public var offersSessionScope: Bool {
        kind == .permission && !sessionRules.isEmpty && !(sessionDigest ?? "").isEmpty
    }
}

public enum RemoteRiskLevel: String, LenientEnum, CaseIterable {
    case normal
    case high
    case unknown

    public static let unknownValue = RemoteRiskLevel.unknown
}

/// The runner's judgment of a prompt: a hint, never a gate.
public struct RemoteRisk: Codable, Hashable, Sendable {
    public var level: RemoteRiskLevel
    /// At most 5, in words ("force push").
    public var reasons: [String]

    public init(level: RemoteRiskLevel, reasons: [String] = []) {
        self.level = level
        self.reasons = reasons
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        level = (try? c.decodeIfPresent(RemoteRiskLevel.self, forKey: .level)) ?? .unknown
        reasons = ((try? c.decodeIfPresent([Lossy<String>].self, forKey: .reasons)) ?? nil)?
            .compactMap(\.value).filter { !$0.isEmpty } ?? []
    }
}

public struct RemotePromptsPage: Codable, Hashable, Sendable {
    public var prompts: [RemotePrompt]

    public init(prompts: [RemotePrompt] = []) {
        self.prompts = prompts
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        prompts = c.lossy(RemotePrompt.self, .prompts)
    }
}

public struct RemotePromptAnswer: Codable, Hashable, Sendable {
    public var prompt: RemotePrompt

    public init(prompt: RemotePrompt) {
        self.prompt = prompt
    }
}

/// `POST /sessions/remote/send`
public struct RemoteSend: Codable, Hashable, Sendable {
    public var sessionID: String
    public var text: String
    public var permissionMode: String?
    public var expiresInHours: Int?
    /// At most `RemoteImage.maxCount`; left out when empty, so an older hub sees the body it knew.
    public var attachments: [RemoteImage]?
    /// "Send now": interrupts the turn under way. Left out unless true.
    public var now: Bool?
    /// `unchanged` leaves the key out, so the session keeps what its last message used;
    /// `standard` is sent as an explicit null (the agent's default).
    public var model: RemoteChoice
    public var effort: RemoteChoice
    /// One of the agent's `modes` (ACP agents, runner 1.23), with the same three states.
    public var agentMode: RemoteChoice
    /// The user confirmed, for this message alone, a mode that approves everything by itself. Left
    /// out unless true; never kept for the next message.
    public var confirmSkipAll: Bool?
    /// Said where the hub lists `sessions_queue`: a failure of this message holds the ones behind it
    /// until Retry or Discard. Left out unless true, so an older hub sees the body it knew.
    public var pausable: Bool?
    /// The user accepted that the session closes in the terminal it is open in (feature
    /// `sessions_take_over`): at the end of its turn, or at once with `now`. Left out unless true.
    public var takeOver: Bool?

    public init(
        sessionID: String, text: String, permissionMode: String? = nil, expiresInHours: Int? = nil,
        attachments: [RemoteImage] = [], now: Bool = false, model: RemoteChoice = .unchanged,
        effort: RemoteChoice = .unchanged, pausable: Bool = false, takeOver: Bool = false,
        agentMode: RemoteChoice = .unchanged, confirmSkipAll: Bool = false
    ) {
        self.confirmSkipAll = confirmSkipAll ? true : nil
        self.agentMode = agentMode
        self.takeOver = takeOver ? true : nil
        self.pausable = pausable ? true : nil
        self.model = model
        self.effort = effort
        self.sessionID = sessionID
        self.text = text
        self.permissionMode = permissionMode
        self.expiresInHours = expiresInHours
        self.attachments = attachments.isEmpty ? nil : attachments
        self.now = now ? true : nil
    }

    enum CodingKeys: String, CodingKey {
        case text, attachments, now, model, effort, pausable
        case agentMode = "agent_mode"
        case confirmSkipAll = "confirm_skip_all"
        case takeOver = "take_over"
        case sessionID = "session_id"
        case permissionMode = "permission_mode"
        case expiresInHours = "expires_in_hours"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try c.decode(String.self, forKey: .sessionID)
        text = try c.decode(String.self, forKey: .text)
        permissionMode = try? c.decodeIfPresent(String.self, forKey: .permissionMode)
        expiresInHours = try? c.decodeIfPresent(Int.self, forKey: .expiresInHours)
        attachments = try? c.decodeIfPresent([RemoteImage].self, forKey: .attachments)
        now = try? c.decodeIfPresent(Bool.self, forKey: .now)
        pausable = try? c.decodeIfPresent(Bool.self, forKey: .pausable)
        takeOver = try? c.decodeIfPresent(Bool.self, forKey: .takeOver)
        model = RemoteChoice(c, .model)
        effort = RemoteChoice(c, .effort)
        agentMode = RemoteChoice(c, .agentMode)
        confirmSkipAll = try? c.decodeIfPresent(Bool.self, forKey: .confirmSkipAll)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(sessionID, forKey: .sessionID)
        try c.encode(text, forKey: .text)
        try c.encodeIfPresent(permissionMode, forKey: .permissionMode)
        try c.encodeIfPresent(expiresInHours, forKey: .expiresInHours)
        try c.encodeIfPresent(attachments, forKey: .attachments)
        try c.encodeIfPresent(now, forKey: .now)
        try c.encodeIfPresent(pausable, forKey: .pausable)
        try c.encodeIfPresent(takeOver, forKey: .takeOver)
        try model.encode(into: &c, key: .model)
        try effort.encode(into: &c, key: .effort)
        try agentMode.encode(into: &c, key: .agentMode)
        try c.encodeIfPresent(confirmSkipAll, forKey: .confirmSkipAll)
    }
}

/// A model or effort pick on a message: absent from the body, the agent's default as an explicit
/// null, or a named value.
public enum RemoteChoice: Hashable, Sendable {
    case unchanged
    case standard
    case value(String)

    /// What a picker holds (`nil` or empty is the agent's default) becomes a choice only when the
    /// user changed it from what the session already runs with.
    public init(picked: String?, changed: Bool) {
        guard changed else { self = .unchanged; return }
        if let picked, !picked.isEmpty { self = .value(picked) } else { self = .standard }
    }

    /// The named pick, `nil` for the default or for no change.
    public var name: String? {
        if case .value(let name) = self { return name }
        return nil
    }

    init<Key: CodingKey>(_ c: KeyedDecodingContainer<Key>, _ key: Key) {
        guard c.contains(key) else { self = .unchanged; return }
        if let value = try? c.decode(String.self, forKey: key), !value.isEmpty {
            self = .value(value)
        } else {
            self = .standard
        }
    }

    func encode<Key: CodingKey>(into c: inout KeyedEncodingContainer<Key>, key: Key) throws {
        switch self {
        case .unchanged: break
        case .standard: try c.encodeNil(forKey: key)
        case .value(let name): try c.encode(name, forKey: key)
        }
    }
}

/// `POST /sessions/remote/start`
public struct RemoteStart: Codable, Hashable, Sendable {
    public var machine: String
    public var repo: String?
    public var branch: String?
    public var text: String
    public var permissionMode: String?
    public var expiresInHours: Int?
    /// Sent only for another agent than Claude Code, so an older hub never sees it.
    public var agent: String?
    /// Feature `sessions_from_issue`: the issue or pull request it starts from, and the base of
    /// its new branch. Left out when `nil`, so an older hub never sees them.
    public var source: StartSource?
    public var base: StartBase?
    /// Left out unless the user picked one, so an older hub never sees them.
    public var model: String?
    public var effort: String?
    /// One of the agent's `modes` (ACP agents, runner 1.23); left out unless the user picked one.
    public var agentMode: String?
    /// The user confirmed, for this start alone, a mode that approves everything by itself.
    public var confirmSkipAll: Bool?

    public init(
        machine: String, repo: String? = nil, branch: String? = nil, text: String, permissionMode: String? = nil,
        expiresInHours: Int? = nil, agent: String? = nil, source: StartSource? = nil, base: StartBase? = nil,
        model: String? = nil, effort: String? = nil, agentMode: String? = nil, confirmSkipAll: Bool = false
    ) {
        self.confirmSkipAll = confirmSkipAll && agentMode.map({ !$0.isEmpty }) == true ? true : nil
        self.agentMode = agentMode.flatMap { $0.isEmpty ? nil : $0 }
        self.model = model.flatMap { $0.isEmpty ? nil : $0 }
        self.effort = effort.flatMap { $0.isEmpty ? nil : $0 }
        self.source = source
        self.base = base
        self.machine = machine
        self.repo = repo
        self.branch = branch
        self.text = text
        self.permissionMode = permissionMode
        self.expiresInHours = expiresInHours
        self.agent = agent == MachineAgent.claude ? nil : agent
    }

    enum CodingKeys: String, CodingKey {
        case machine, repo, branch, text, agent, source, base, model, effort
        case agentMode = "agent_mode"
        case confirmSkipAll = "confirm_skip_all"
        case permissionMode = "permission_mode"
        case expiresInHours = "expires_in_hours"
    }

    /// The hub's rule for a branch (`valid_branch`): ASCII letters, digits and `. _ / -`,
    /// starting with a letter, a digit or `_`, at most 200 characters, no `..` or `//`, and no
    /// part that is empty, starts with a dot or ends with `.lock`.
    public static func isPlainBranch(_ name: String) -> Bool {
        guard (1...200).contains(name.count), let first = name.unicodeScalars.first else { return false }
        func letterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
            scalar.isASCII && CharacterSet.alphanumerics.contains(scalar)
        }
        guard letterOrDigit(first) || first == "_" else { return false }
        guard name.unicodeScalars.allSatisfy({ letterOrDigit($0) || "._/-".unicodeScalars.contains($0) }) else { return false }
        if name.contains("..") || name.contains("//") || name.hasSuffix("/") { return false }
        return !name.split(separator: "/", omittingEmptySubsequences: false).contains { part in
            part.isEmpty || part.hasPrefix(".") || part.hasSuffix(".lock")
        }
    }
}

/// `POST /sessions/remote/shell` (feature `sessions_shell`): a `!` command the user typed, sent
/// only once the app showed it with its computer and folder and the user confirmed it. It always
/// says `confirmed: true`, and never waits in the outbox.
public struct RemoteShell: Encodable, Hashable, Sendable {
    public static let maxLength = 4000
    /// The choices the composer offers, in seconds; the hub takes 1 to 600.
    public static let timeouts = [30, 60, 120, 300, 600]
    public static let defaultTimeout = 60

    public var sessionID: String
    /// Exactly as typed, line breaks kept: 1 to 4000 characters.
    public var command: String
    public var timeoutSeconds: Int
    public var expiresInHours: Int?

    public init(sessionID: String, command: String, timeoutSeconds: Int = RemoteShell.defaultTimeout, expiresInHours: Int? = nil) {
        self.sessionID = sessionID
        self.command = command
        self.timeoutSeconds = min(max(timeoutSeconds, 1), 600)
        self.expiresInHours = expiresInHours
    }

    /// What the hub takes: something besides blanks, and at most 4000 characters.
    public static func isSendable(_ command: String) -> Bool {
        !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && command.count <= maxLength
    }

    enum CodingKeys: String, CodingKey {
        case command, confirmed
        case sessionID = "session_id"
        case timeoutSeconds = "timeout_seconds"
        case expiresInHours = "expires_in_hours"
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(sessionID, forKey: .sessionID)
        try c.encode(command, forKey: .command)
        try c.encode(true, forKey: .confirmed)
        try c.encode(timeoutSeconds, forKey: .timeoutSeconds)
        try c.encodeIfPresent(expiresInHours, forKey: .expiresInHours)
    }
}

/// `POST /sessions/remote/prompts/{id}/answer`
public struct RemoteAnswer: Codable, Hashable, Sendable {
    /// `allow` or `deny`; kept as text so a later decision can be sent by a later build.
    public var decision: String
    /// The reason told to Claude on a deny.
    public var message: String?
    /// One answer per question, keyed by its text (a `question` allowed).
    public var answers: [String: RemoteAnswerValue]?
    /// `session` for "Always for this session"; left out for a one-time answer.
    public var scope: String?
    /// The prompt's own `session_digest`, with `scope: "session"`.
    public var sessionDigest: String?

    public init(
        decision: RemoteDecision, message: String? = nil, answers: [String: RemoteAnswerValue]? = nil,
        scope: String? = nil, sessionDigest: String? = nil
    ) {
        self.decision = decision.rawValue
        self.message = message
        self.answers = answers
        self.scope = scope
        self.sessionDigest = sessionDigest
    }

    /// "Always for this session": an allow bound to exactly the rules the prompt lists.
    public static func alwaysForSession(_ prompt: RemotePrompt) -> RemoteAnswer {
        RemoteAnswer(decision: .allow, scope: "session", sessionDigest: prompt.sessionDigest)
    }

    enum CodingKeys: String, CodingKey {
        case decision, message, answers, scope
        case sessionDigest = "session_digest"
    }
}

// MARK: Live activity

public enum RemoteActivityKind: String, LenientEnum, CaseIterable {
    /// One line per tool call ("Running Bash: npm test").
    case tool
    /// The reply as it streams, under the key of its block.
    case text
    /// A turn ended; its text, when there is one, says why it failed.
    case turnEnd = "turn_end"
    case unknown

    public static let unknownValue = RemoteActivityKind.unknown
}

/// What a run from the app is doing, as it happens (`GET /sessions/remote/activity`).
public struct RemoteActivityItem: Codable, Hashable, Sendable, Identifiable {
    public var seq: Int
    public var commandID: String
    public var kind: RemoteActivityKind
    public var tool: String?
    public var key: String?
    public var text: String?
    public var at: Date?

    public init(
        seq: Int, commandID: String, kind: RemoteActivityKind, tool: String? = nil, key: String? = nil, text: String? = nil,
        at: Date? = nil
    ) {
        self.seq = seq
        self.commandID = commandID
        self.kind = kind
        self.tool = tool
        self.key = key
        self.text = text
        self.at = at
    }

    enum CodingKeys: String, CodingKey {
        case seq, kind, tool, key, text, at
        case commandID = "command_id"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seq = try c.decode(Int.self, forKey: .seq)
        commandID = (try? c.decodeIfPresent(String.self, forKey: .commandID)) ?? ""
        kind = (try? c.decodeIfPresent(RemoteActivityKind.self, forKey: .kind)) ?? .unknown
        tool = try? c.decodeIfPresent(String.self, forKey: .tool)
        key = try? c.decodeIfPresent(String.self, forKey: .key)
        text = try? c.decodeIfPresent(String.self, forKey: .text)
        at = try? c.decodeIfPresent(Date.self, forKey: .at)
    }

    public var id: Int { seq }
}

public struct RemoteActivityPage: Codable, Hashable, Sendable {
    public var items: [RemoteActivityItem]
    /// The last `seq` given, to pass as `after`.
    public var last: Int
    /// A command of the session is queued or running.
    public var active: Bool

    public init(items: [RemoteActivityItem] = [], last: Int = 0, active: Bool = false) {
        self.items = items
        self.last = last
        self.active = active
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.lossy(RemoteActivityItem.self, .items)
        last = (try? c.decodeIfPresent(Int.self, forKey: .last)) ?? items.map(\.seq).max() ?? 0
        active = (try? c.decodeIfPresent(Bool.self, forKey: .active)) ?? false
    }
}

/// The activity of a session as shown: the newest command's lines in order, a reply's text
/// replaced by its longer version under the same key, kinds a later hub adds left out.
public struct RemoteActivityFeed: Hashable, Sendable {
    public private(set) var items: [RemoteActivityItem] = []
    /// The `after` of the next read.
    public private(set) var last = 0
    public private(set) var active = false

    public init() {}

    public mutating func apply(_ page: RemoteActivityPage) {
        last = max(last, page.last)
        active = page.active
        for item in page.items.sorted(by: { $0.seq < $1.seq }) where item.kind != .unknown {
            if let newest = items.last?.commandID, newest != item.commandID {
                guard item.seq > (items.last?.seq ?? 0) else { continue }
                items.removeAll()
            }
            if item.kind == .text, let key = item.key {
                items.removeAll { $0.kind == .text && $0.key == key }
            }
            items.removeAll { $0.seq == item.seq }
            items.append(item)
        }
        items.sort { $0.seq < $1.seq }
    }

    /// The last tool lines, at most `limit`.
    public func tools(limit: Int = 6) -> [RemoteActivityItem] {
        Array(items.filter { $0.kind == .tool }.suffix(limit))
    }

    /// The reply as it streams: the latest text.
    public var reply: RemoteActivityItem? {
        items.last { $0.kind == .text && !($0.text ?? "").isEmpty }
    }

    /// The turn ended and nothing came after it.
    public var turnEnded: RemoteActivityItem? {
        items.last?.kind == .turnEnd ? items.last : nil
    }

    public var isEmpty: Bool { items.isEmpty }
}

// MARK: Rights

public enum RightsRuleKind: String, LenientEnum, CaseIterable {
    case allow
    case ask
    case deny
    case unknown

    public static let unknownValue = RightsRuleKind.unknown
}

public struct RightsRule: Codable, Hashable, Sendable {
    public var kind: RightsRuleKind
    public var rule: String
    /// `project`, `local`, `runner`, or a source a later hub adds.
    public var source: String?

    public init(kind: RightsRuleKind, rule: String, source: String? = nil) {
        self.kind = kind
        self.rule = rule
        self.source = source
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decodeIfPresent(RightsRuleKind.self, forKey: .kind)) ?? .unknown
        rule = try c.decode(String.self, forKey: .rule)
        source = try? c.decodeIfPresent(String.self, forKey: .source)
    }
}

public struct RightsHook: Codable, Hashable, Sendable {
    public var event: String
    public var matcher: String?
    public var type: String?
    public var command: String?
    public var source: String?

    public init(event: String, matcher: String? = nil, type: String? = "command", command: String? = nil, source: String? = nil) {
        self.event = event
        self.matcher = matcher
        self.type = type
        self.command = command
        self.source = source
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        event = try c.decode(String.self, forKey: .event)
        matcher = try? c.decodeIfPresent(String.self, forKey: .matcher)
        type = try? c.decodeIfPresent(String.self, forKey: .type)
        command = try? c.decodeIfPresent(String.self, forKey: .command)
        source = try? c.decodeIfPresent(String.self, forKey: .source)
    }
}

public struct RightsFile: Codable, Hashable, Sendable {
    public var source: String
    public var path: String
    public var found: Bool

    public init(source: String, path: String, found: Bool) {
        self.source = source
        self.path = path
        self.found = found
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? ""
        path = try c.decode(String.self, forKey: .path)
        found = (try? c.decodeIfPresent(Bool.self, forKey: .found)) ?? false
    }
}

public struct RightsDefaultMode: Codable, Hashable, Sendable {
    public var value: String
    public var source: String?

    public init(value: String, source: String? = nil) {
        self.value = value
        self.source = source
    }
}

/// Where the repository's setup file stands on the computer (runner 1.16).
public enum SetupFileStatus: String, LenientEnum, CaseIterable {
    case absent = "none"
    case approved
    case notApproved = "not_approved"
    case changed
    case invalid

    public static let unknownValue = SetupFileStatus.absent
}

/// The repository's setup file, its sparse preset and the names of the variables set for the
/// folder: names only, a value or a source never leaves the computer.
public struct RightsSetup: Codable, Hashable, Sendable {
    public var status: SetupFileStatus
    public var preset: String?
    public var env: [String]
    /// A pull request head that may come from a fork: no setup file and no variable.
    public var untrusted: Bool

    public init(status: SetupFileStatus = .absent, preset: String? = nil, env: [String] = [], untrusted: Bool = false) {
        self.status = status
        self.preset = preset
        self.env = env
        self.untrusted = untrusted
    }

    enum CodingKeys: String, CodingKey { case file, env, untrusted }
    enum FileKeys: String, CodingKey { case status, preset }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let file = try? c.nestedContainer(keyedBy: FileKeys.self, forKey: .file)
        status = (try? file?.decodeIfPresent(SetupFileStatus.self, forKey: .status)) ?? .absent
        preset = try? file?.decodeIfPresent(String.self, forKey: .preset)
        env = (try? c.decodeIfPresent([String].self, forKey: .env)) ?? []
        untrusted = (try? c.decodeIfPresent(Bool.self, forKey: .untrusted)) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        var file = c.nestedContainer(keyedBy: FileKeys.self, forKey: .file)
        try file.encode(status, forKey: .status)
        try file.encodeIfPresent(preset, forKey: .preset)
        try c.encode(env, forKey: .env)
        try c.encode(untrusted, forKey: .untrusted)
    }
}

/// What a run from the app may do and what runs by itself in it, each with its file.
public struct SessionRights: Codable, Hashable, Sendable {
    public var permissionMode: String?
    public var defaultMode: RightsDefaultMode?
    public var permissions: [RightsRule]
    public var hooks: [RightsHook]
    public var files: [RightsFile]
    /// More than 200 rules or 50 hooks: the rest was left out.
    public var truncated: Bool
    /// The repository's setup file and the variables' names (runner 1.16); `nil` from an older runner.
    public var setup: RightsSetup?
    /// The MCP servers and skills the run loads in its folder (runner 1.22, §8.23); `nil` from an older runner.
    public var mcp: RightsMcp?

    public init(
        permissionMode: String? = nil, defaultMode: RightsDefaultMode? = nil, permissions: [RightsRule] = [],
        hooks: [RightsHook] = [], files: [RightsFile] = [], truncated: Bool = false, setup: RightsSetup? = nil,
        mcp: RightsMcp? = nil
    ) {
        self.permissionMode = permissionMode
        self.defaultMode = defaultMode
        self.permissions = permissions
        self.hooks = hooks
        self.files = files
        self.truncated = truncated
        self.setup = setup
        self.mcp = mcp
    }

    enum CodingKeys: String, CodingKey {
        case permissions, hooks, files, truncated, setup, mcp
        case permissionMode = "permission_mode"
        case defaultMode = "default_mode"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        permissionMode = try? c.decodeIfPresent(String.self, forKey: .permissionMode)
        defaultMode = try? c.decodeIfPresent(RightsDefaultMode.self, forKey: .defaultMode)
        permissions = c.lossy(RightsRule.self, .permissions)
        hooks = c.lossy(RightsHook.self, .hooks)
        files = c.lossy(RightsFile.self, .files)
        truncated = (try? c.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
        setup = try? c.decodeIfPresent(RightsSetup.self, forKey: .setup)
        mcp = try? c.decodeIfPresent(RightsMcp.self, forKey: .mcp)
    }

    public func rules(_ kind: RightsRuleKind) -> [RightsRule] {
        permissions.filter { $0.kind == kind }
    }
}

/// What a shell command from the app may do on the session's computer (`shell` of the rights).
public struct ShellRights: Codable, Hashable, Sendable {
    public struct Timeouts: Codable, Hashable, Sendable {
        public var `default`: Int
        public var max: Int

        public init(default: Int = 60, max: Int = 600) {
            self.default = `default`
            self.max = max
        }

        enum CodingKeys: String, CodingKey {
            case `default`, max
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.default = (try? c.decodeIfPresent(Int.self, forKey: .default)) ?? 60
            max = (try? c.decodeIfPresent(Int.self, forKey: .max)) ?? 600
        }
    }

    /// The computer's own switch; `nil` while its runner never said (older than 1.3).
    public var computer: ComputerSwitch?
    public var timeoutSeconds: Timeouts
    /// How much of the output is kept, redacted.
    public var outputChars: Int?
    /// A command changing `node_modules` or `.venv` shared with the main checkout asks again.
    public var sharedConfirm: Bool

    public init(computer: ComputerSwitch? = nil, timeoutSeconds: Timeouts = Timeouts(), outputChars: Int? = nil, sharedConfirm: Bool = false) {
        self.computer = computer
        self.timeoutSeconds = timeoutSeconds
        self.outputChars = outputChars
        self.sharedConfirm = sharedConfirm
    }

    enum CodingKeys: String, CodingKey {
        case computer
        case timeoutSeconds = "timeout_seconds"
        case outputChars = "output_chars"
        case sharedConfirm = "shared_confirm"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        computer = try? c.decodeIfPresent(ComputerSwitch.self, forKey: .computer)
        timeoutSeconds = (try? c.decodeIfPresent(Timeouts.self, forKey: .timeoutSeconds)) ?? Timeouts()
        outputChars = try? c.decodeIfPresent(Int.self, forKey: .outputChars)
        sharedConfirm = (try? c.decodeIfPresent(Bool.self, forKey: .sharedConfirm)) ?? false
    }

    public var isOn: Bool { computer == .on }
}

/// `GET /sessions/{id}/rights`
public struct SessionRightsReport: Codable, Hashable, Sendable {
    public var sessionID: String
    public var machine: String?
    public var commandID: String?
    /// When the latest run from the app started.
    public var reportedAt: Date?
    /// `nil` while no run from the app has reported.
    public var rights: SessionRights?
    /// What a shell command from the app may do there; `nil` from a hub without `sessions_shell`.
    public var shell: ShellRights?

    public init(
        sessionID: String, machine: String? = nil, commandID: String? = nil, reportedAt: Date? = nil,
        rights: SessionRights? = nil, shell: ShellRights? = nil
    ) {
        self.sessionID = sessionID
        self.machine = machine
        self.commandID = commandID
        self.reportedAt = reportedAt
        self.rights = rights
        self.shell = shell
    }

    enum CodingKeys: String, CodingKey {
        case machine, rights, shell
        case sessionID = "session_id"
        case commandID = "command_id"
        case reportedAt = "reported_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = (try? c.decodeIfPresent(String.self, forKey: .sessionID)) ?? ""
        machine = try? c.decodeIfPresent(String.self, forKey: .machine)
        commandID = try? c.decodeIfPresent(String.self, forKey: .commandID)
        reportedAt = try? c.decodeIfPresent(Date.self, forKey: .reportedAt)
        rights = try? c.decodeIfPresent(SessionRights.self, forKey: .rights)
        shell = try? c.decodeIfPresent(ShellRights.self, forKey: .shell)
    }
}

// MARK: Lenient lists

private struct Lossy<T: Decodable>: Decodable {
    var value: T?

    init(from decoder: any Decoder) throws {
        value = try? T(from: decoder)
    }
}

extension KeyedDecodingContainer {
    /// A list of which each item that does not decode is left out; absent, null or not a list is empty.
    func lossy<T: Decodable>(_ type: T.Type, _ key: Key) -> [T] {
        ((try? decodeIfPresent([Lossy<T>].self, forKey: key)) ?? nil)?.compactMap(\.value) ?? []
    }
}
