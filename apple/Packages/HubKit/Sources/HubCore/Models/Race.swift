import Foundation

// Racing agents on one task (docs/hub-api.md §8.10, feature `sessions_race`): one prompt to 2
// to 4 runs on one computer, each a session in a worktree of its own, compared side by side,
// one kept. Read leniently, as the rest of §8.4: a field of an unexpected shape falls back to
// nil or its default, one bad run never costs the race the others.

/// A race's run kept, or stopped once another was kept.
public enum RaceOutcome: String, LenientEnum, CaseIterable {
    case kept
    case discarded
    case unknown

    public static let unknownValue = RaceOutcome.unknown
}

/// What the latest test command of a run's transcript gave: a guess from its label.
public struct RaceTestResult: Codable, Hashable, Sendable {
    public var label: String
    /// `nil` while the command has no result.
    public var ok: Bool?
    public var at: Date?

    public init(label: String, ok: Bool? = nil, at: Date? = nil) {
        self.label = label
        self.ok = ok
        self.at = at
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = try c.decode(String.self, forKey: .label)
        ok = try? c.decodeIfPresent(Bool.self, forKey: .ok)
        at = try? c.decodeIfPresent(Date.self, forKey: .at)
    }
}

/// What a run's worktree changed since it was made, as its runner reported it, in the shape of
/// a pull request's files (§7.1). `files` is `nil` in the list of races.
public struct RaceDiff: Codable, Hashable, Sendable {
    public var base: String?
    public var reportedAt: Date?
    public var additions: Int
    public var deletions: Int
    public var changedFiles: Int
    /// More files or lines changed than are listed.
    public var truncated: Bool
    public var files: [PullRequestFile]?

    public init(
        base: String? = nil, reportedAt: Date? = nil, additions: Int = 0, deletions: Int = 0, changedFiles: Int = 0,
        truncated: Bool = false, files: [PullRequestFile]? = nil
    ) {
        self.base = base
        self.reportedAt = reportedAt
        self.additions = additions
        self.deletions = deletions
        self.changedFiles = changedFiles
        self.truncated = truncated
        self.files = files
    }

    enum CodingKeys: String, CodingKey {
        case base, additions, deletions, truncated, files
        case reportedAt = "reported_at"
        case changedFiles = "changed_files"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        base = try? c.decodeIfPresent(String.self, forKey: .base)
        reportedAt = try? c.decodeIfPresent(Date.self, forKey: .reportedAt)
        additions = (try? c.decodeIfPresent(Int.self, forKey: .additions)) ?? 0
        deletions = (try? c.decodeIfPresent(Int.self, forKey: .deletions)) ?? 0
        truncated = (try? c.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
        let listed = (try? c.decodeIfPresent([Lenient<PullRequestFile>].self, forKey: .files)) ?? nil
        files = listed?.compactMap(\.value)
        changedFiles = (try? c.decodeIfPresent(Int.self, forKey: .changedFiles)) ?? files?.count ?? 0
    }
}

/// One run of a race: its agent and model, its branch, its session and its latest message.
public struct RaceRun: Codable, Hashable, Sendable, Identifiable {
    public var index: Int
    public var agent: String
    /// `nil`: the agent's default.
    public var model: String?
    public var branch: String?
    public var sessionID: String
    /// With its usage (quota share, API-price equivalent); `nil` once a start that never ran is gone.
    public var session: SessionSummary?
    public var command: RemoteCommand?
    public var state: RemoteCommandState?
    public var outcome: RaceOutcome?
    public var diff: RaceDiff?
    public var tests: RaceTestResult?

    public var id: String { sessionID }

    public init(
        index: Int, agent: String = MachineAgent.claude, model: String? = nil, branch: String? = nil, sessionID: String,
        session: SessionSummary? = nil, command: RemoteCommand? = nil, state: RemoteCommandState? = nil,
        outcome: RaceOutcome? = nil, diff: RaceDiff? = nil, tests: RaceTestResult? = nil
    ) {
        self.index = index
        self.agent = agent
        self.model = model
        self.branch = branch
        self.sessionID = sessionID
        self.session = session
        self.command = command
        self.state = state
        self.outcome = outcome
        self.diff = diff
        self.tests = tests
    }

    enum CodingKeys: String, CodingKey {
        case index, agent, model, branch, session, command, state, outcome, diff, tests
        case sessionID = "session_id"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = (try? c.decodeIfPresent(Int.self, forKey: .index)) ?? 0
        agent = (try? c.decodeIfPresent(String.self, forKey: .agent)) ?? MachineAgent.claude
        model = try? c.decodeIfPresent(String.self, forKey: .model)
        branch = try? c.decodeIfPresent(String.self, forKey: .branch)
        sessionID = try c.decode(String.self, forKey: .sessionID)
        session = try? c.decodeIfPresent(SessionSummary.self, forKey: .session)
        command = try? c.decodeIfPresent(RemoteCommand.self, forKey: .command)
        state = try? c.decodeIfPresent(RemoteCommandState.self, forKey: .state)
        outcome = try? c.decodeIfPresent(RaceOutcome.self, forKey: .outcome)
        diff = try? c.decodeIfPresent(RaceDiff.self, forKey: .diff)
        tests = try? c.decodeIfPresent(RaceTestResult.self, forKey: .tests)
    }

    /// "Claude Code · sonnet", the agent alone with its default model.
    public var label: String {
        let agentName = MachineAgent.name(of: agent)
        guard let model, !model.isEmpty else { return agentName }
        return "\(agentName) · \(model)"
    }

    /// The run in the shared status vocabulary: running is working, waiting idle.
    public var workStatus: WorkStatus {
        switch state {
        case .running: command?.prompt != nil ? .needsYou : .working
        case .done: .done
        case .failed, .expired: .failed
        case .canceled, .queued, .unknown, nil: .idle
        }
    }

    public var isActive: Bool { state?.isActive == true }
}

/// The same prompt raced by several runs, as `GET /sessions/remote/races/{id}` gives it.
public struct Race: Codable, Hashable, Sendable, Identifiable {
    public static let runs = 2...4

    public var id: String
    public var machine: String
    public var repo: String?
    public var title: String?
    public var permissionMode: String?
    public var createdAt: Date?
    /// The session kept, once one was.
    public var kept: String?
    public var keptAt: Date?
    public var runs: [RaceRun]

    public init(
        id: String, machine: String, repo: String? = nil, title: String? = nil, permissionMode: String? = nil,
        createdAt: Date? = nil, kept: String? = nil, keptAt: Date? = nil, runs: [RaceRun] = []
    ) {
        self.id = id
        self.machine = machine
        self.repo = repo
        self.title = title
        self.permissionMode = permissionMode
        self.createdAt = createdAt
        self.kept = kept
        self.keptAt = keptAt
        self.runs = runs
    }

    enum CodingKeys: String, CodingKey {
        case id, machine, repo, title, kept, runs
        case permissionMode = "permission_mode"
        case createdAt = "created_at"
        case keptAt = "kept_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        machine = (try? c.decodeIfPresent(String.self, forKey: .machine)) ?? ""
        repo = try? c.decodeIfPresent(String.self, forKey: .repo)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        permissionMode = try? c.decodeIfPresent(String.self, forKey: .permissionMode)
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        kept = try? c.decodeIfPresent(String.self, forKey: .kept)
        keptAt = try? c.decodeIfPresent(Date.self, forKey: .keptAt)
        runs = c.lossy(RaceRun.self, .runs).sorted { $0.index < $1.index }
    }

    /// A run still waits or works: the compare view reads the race again a few seconds later.
    public var isActive: Bool { runs.contains(where: \.isActive) }
}

public struct RaceAnswer: Codable, Hashable, Sendable {
    public var race: Race

    public init(race: Race) {
        self.race = race
    }
}

/// `GET /sessions/remote/races`: newest first, each diff without its files.
public struct RacesPage: Codable, Hashable, Sendable {
    public var races: [Race]

    public init(races: [Race] = []) {
        self.races = races
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        races = c.lossy(Race.self, .races)
    }
}

/// `POST /sessions/remote/races`: the same prompt to each run, on one computer.
public struct RaceStart: Codable, Hashable, Sendable {
    public struct Run: Codable, Hashable, Sendable {
        public var agent: String
        /// Left out for the agent's default.
        public var model: String?

        public init(agent: String = MachineAgent.claude, model: String? = nil) {
            self.agent = agent
            self.model = model?.isEmpty == true ? nil : model
        }
    }

    public var machine: String
    public var repo: String?
    /// The runs' branch prefix; the hub picks `race/<6 hex>` without one.
    public var branch: String?
    public var text: String
    public var permissionMode: String?
    public var runs: [Run]

    public init(
        machine: String, repo: String? = nil, branch: String? = nil, text: String, permissionMode: String? = nil, runs: [Run]
    ) {
        self.machine = machine
        self.repo = repo
        self.branch = branch
        self.text = text
        self.permissionMode = permissionMode
        self.runs = runs
    }

    enum CodingKeys: String, CodingKey {
        case machine, repo, branch, text, runs
        case permissionMode = "permission_mode"
    }
}

/// `POST /sessions/remote/races/{id}/keep`
public struct RaceKeep: Codable, Hashable, Sendable {
    public var sessionID: String

    public init(sessionID: String) {
        self.sessionID = sessionID
    }

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
    }
}
