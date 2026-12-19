import Foundation

// What the coding agents did, per week, computer and repository (docs/hub-api.md §8.27, feature
// `sessions_stats`): the agent's working time (a gap of more than `idleGapSeconds` between two
// messages is idle and never counted), the sessions started from the app and the pull requests the
// agents opened. The hub counts them from what it already holds; nothing more is uploaded.

public struct StatFigures: Codable, Hashable, Sendable {
    public var agentSeconds: Double
    public var sessions: Int
    public var prs: Int

    public init(agentSeconds: Double = 0, sessions: Int = 0, prs: Int = 0) {
        self.agentSeconds = agentSeconds
        self.sessions = sessions
        self.prs = prs
    }

    enum CodingKeys: String, CodingKey {
        case sessions, prs
        case agentSeconds = "agent_seconds"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        agentSeconds = max((try? c.decodeIfPresent(Double.self, forKey: .agentSeconds)) ?? 0, 0)
        sessions = max((try? c.decodeIfPresent(Int.self, forKey: .sessions)) ?? 0, 0)
        prs = max((try? c.decodeIfPresent(Int.self, forKey: .prs)) ?? 0, 0)
    }

    public var isEmpty: Bool { agentSeconds == 0 && sessions == 0 && prs == 0 }
}

public struct StatWeek: Codable, Hashable, Sendable, Identifiable {
    /// The Monday the week starts on (UTC), as `YYYY-MM-DD`.
    public var start: String
    public var figures: StatFigures

    public init(start: String, figures: StatFigures = StatFigures()) {
        self.start = start
        self.figures = figures
    }

    public var id: String { start }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        start = try c.decode(String.self, forKey: .start)
        figures = try StatFigures(from: decoder)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(start, forKey: .start)
        try figures.encode(to: encoder)
    }

    enum CodingKeys: String, CodingKey { case start }

    /// The Monday as a date at midnight UTC, `nil` for a text that is not a date.
    public var date: Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: start)
    }
}

public struct StatMachine: Codable, Hashable, Sendable, Identifiable {
    public var machine: String
    public var figures: StatFigures

    public init(machine: String, figures: StatFigures = StatFigures()) {
        self.machine = machine
        self.figures = figures
    }

    public var id: String { machine }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        machine = try c.decode(String.self, forKey: .machine)
        figures = try StatFigures(from: decoder)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(machine, forKey: .machine)
        try figures.encode(to: encoder)
    }

    enum CodingKeys: String, CodingKey { case machine }
}

public struct StatRepo: Codable, Hashable, Sendable, Identifiable {
    /// `nil` for work in no repository.
    public var repo: String?
    /// `pro` for a confidential repository, `perso` otherwise.
    public var space: Space
    public var figures: StatFigures

    public init(repo: String?, space: Space = .perso, figures: StatFigures = StatFigures()) {
        self.repo = repo
        self.space = space
        self.figures = figures
    }

    public var id: String { repo ?? "" }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        repo = try? c.decodeIfPresent(String.self, forKey: .repo)
        space = (try? c.decodeIfPresent(Space.self, forKey: .space)) ?? .pro
        figures = try StatFigures(from: decoder)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(repo, forKey: .repo)
        try c.encode(space, forKey: .space)
        try figures.encode(to: encoder)
    }

    enum CodingKeys: String, CodingKey { case repo, space }
}

/// `GET /sessions/stats`.
public struct SessionStats: Codable, Hashable, Sendable {
    public var weeks: [StatWeek]
    public var totals: StatFigures
    public var machines: [StatMachine]
    public var repos: [StatRepo]
    /// Repositories past the 20 the hub lists.
    public var reposLeft: Int
    /// A gap between two messages longer than this is idle time, never counted as the agent's.
    public var idleGapSeconds: Int

    public init(
        weeks: [StatWeek] = [], totals: StatFigures = StatFigures(), machines: [StatMachine] = [], repos: [StatRepo] = [],
        reposLeft: Int = 0, idleGapSeconds: Int = 600
    ) {
        self.weeks = weeks
        self.totals = totals
        self.machines = machines
        self.repos = repos
        self.reposLeft = reposLeft
        self.idleGapSeconds = idleGapSeconds
    }

    enum CodingKeys: String, CodingKey {
        case weeks, totals, machines, repos
        case reposLeft = "repos_left"
        case idleGapSeconds = "idle_gap_seconds"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        weeks = c.lossy(StatWeek.self, .weeks)
        totals = (try? c.decodeIfPresent(StatFigures.self, forKey: .totals)) ?? StatFigures()
        machines = c.lossy(StatMachine.self, .machines)
        repos = c.lossy(StatRepo.self, .repos)
        reposLeft = max((try? c.decodeIfPresent(Int.self, forKey: .reposLeft)) ?? 0, 0)
        let gap = (try? c.decodeIfPresent(Int.self, forKey: .idleGapSeconds)) ?? 600
        idleGapSeconds = gap > 0 ? gap : 600
    }

    /// Nothing to count over the period: the card says so instead of showing zeros.
    public var isEmpty: Bool { totals.isEmpty }

    /// The longest week's time, the bars' full length.
    public var longestWeek: Double { weeks.map(\.figures.agentSeconds).max() ?? 0 }
}
