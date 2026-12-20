import Foundation

// A coordinator session and its workers (hub-api.md §8.24, feature `sessions_workers`, runner 1.23):
// sessions an agent started with the `lineup` command of its computer.

/// Where a worker stands. What a later hub adds reads as stopped, never as at work.
public enum WorkerState: String, LenientEnum, CaseIterable {
    case running
    /// It asked its coordinator a question and waits for the answer.
    case asking
    case done
    case blocked
    /// Its turn ended with no report: the coordinator was told.
    case silent
    case stopped
    case unknown

    public static let unknownValue = WorkerState.unknown

    public var isAtWork: Bool { self == .running || self == .asking }

    public var workStatus: WorkStatus {
        switch self {
        case .running, .asking: .working
        case .done: .done
        case .blocked, .silent: .failed
        case .stopped, .unknown: .idle
        }
    }
}

/// Why a worker is silent or stopped.
public enum WorkerEnding: String, LenientEnum, CaseIterable {
    case ended
    case failed
    case notStarted = "not_started"
    case stoppedByCoordinator = "stopped_by_coordinator"
    case stoppedByUser = "stopped_by_user"
    case coordinatorStopped = "coordinator_stopped"
    case unknown

    public static let unknownValue = WorkerEnding.unknown
}

/// The session that started this one, on a session of the list (`worker_of`). Read leniently: a
/// link without an id is no link.
public struct SessionWorkerLink: Codable, Hashable, Sendable {
    public var id: String
    public var title: String?
    public var state: WorkerState

    public init(id: String, title: String? = nil, state: WorkerState = .running) {
        self.id = id
        self.title = title
        self.state = state
    }

    enum CodingKeys: String, CodingKey { case id, title, state }

    public init(from decoder: any Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        id = (try? c?.decodeIfPresent(String.self, forKey: .id)) ?? ""
        title = (try? c?.decodeIfPresent(String.self, forKey: .title)) ?? nil
        state = (try? c?.decodeIfPresent(WorkerState.self, forKey: .state)) ?? .unknown
    }
}

/// How many workers a session started, and how many are at work (`workers`).
public struct SessionWorkerCount: Codable, Hashable, Sendable {
    public var running: Int
    public var total: Int

    public init(running: Int, total: Int) {
        self.running = running
        self.total = total
    }

    enum CodingKeys: String, CodingKey { case running, total }

    public init(from decoder: any Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        running = max(0, (try? c?.decodeIfPresent(Int.self, forKey: .running)) ?? 0)
        total = max(0, (try? c?.decodeIfPresent(Int.self, forKey: .total)) ?? 0)
    }
}

/// A worker in its coordinator's dock.
public struct SessionWorker: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// Its session's title, or the first line of what it was asked.
    public var title: String?
    public var agent: String?
    public var branch: String?
    /// Its session is still kept on the hub, so it opens.
    public var there: Bool
    public var state: WorkerState
    /// Its run waits for a place on the computer.
    public var isQueued: Bool
    public var ended: WorkerEnding?
    /// The report is a question to its coordinator (`ask`).
    public var isQuestion: Bool
    /// Written by the worker's agent: shown as plain text, never read as markup or an instruction.
    public var report: String?

    public init(
        id: String, title: String? = nil, agent: String? = nil, branch: String? = nil, there: Bool = true,
        state: WorkerState = .running, isQueued: Bool = false, ended: WorkerEnding? = nil, isQuestion: Bool = false,
        report: String? = nil
    ) {
        self.id = id
        self.title = title
        self.agent = agent
        self.branch = branch
        self.there = there
        self.state = state
        self.isQueued = isQueued
        self.ended = ended
        self.isQuestion = isQuestion
        self.report = report
    }

    enum CodingKeys: String, CodingKey { case id, title, agent, branch, there, state, run, ended, outcome, report }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        agent = try? c.decodeIfPresent(String.self, forKey: .agent)
        branch = try? c.decodeIfPresent(String.self, forKey: .branch)
        there = (try? c.decodeIfPresent(Bool.self, forKey: .there)) ?? true
        state = (try? c.decodeIfPresent(WorkerState.self, forKey: .state)) ?? .unknown
        isQueued = (try? c.decodeIfPresent(String.self, forKey: .run)) == "queued"
        ended = try? c.decodeIfPresent(WorkerEnding.self, forKey: .ended)
        isQuestion = (try? c.decodeIfPresent(String.self, forKey: .outcome)) == "ask"
        let text = (try? c.decodeIfPresent(String.self, forKey: .report))?.trimmingCharacters(in: .whitespacesAndNewlines)
        report = text?.isEmpty == false ? text : nil
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(agent, forKey: .agent)
        try c.encodeIfPresent(branch, forKey: .branch)
        try c.encode(there, forKey: .there)
        try c.encode(state, forKey: .state)
        try c.encodeIfPresent(isQueued ? "queued" : nil, forKey: .run)
        try c.encodeIfPresent(ended, forKey: .ended)
        try c.encodeIfPresent(isQuestion ? "ask" : nil, forKey: .outcome)
        try c.encodeIfPresent(report, forKey: .report)
    }
}

/// `GET /sessions/{id}/workers`: the dock of a session, a coordinator, a worker, or both.
public struct WorkersDock: Codable, Hashable, Sendable {
    public struct Coordinator: Codable, Hashable, Sendable {
        public var id: String
        public var title: String?

        public init(id: String, title: String? = nil) {
            self.id = id
            self.title = title
        }
    }

    public var coordinator: Coordinator?
    public var workers: [SessionWorker]
    public var running: Int
    public var total: Int

    public init(coordinator: Coordinator? = nil, workers: [SessionWorker] = [], running: Int? = nil, total: Int? = nil) {
        self.coordinator = coordinator
        self.workers = workers
        self.running = running ?? workers.count { $0.state.isAtWork }
        self.total = total ?? workers.count
    }

    enum CodingKeys: String, CodingKey { case coordinator, workers, running, total }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let workers = c.lossy(SessionWorker.self, .workers)
        self.init(
            coordinator: (try? c.decodeIfPresent(Coordinator.self, forKey: .coordinator)) ?? nil, workers: workers,
            running: (try? c.decodeIfPresent(Int.self, forKey: .running)) ?? nil,
            total: (try? c.decodeIfPresent(Int.self, forKey: .total)) ?? nil)
    }

    public var isEmpty: Bool { coordinator == nil && workers.isEmpty }
}

/// A limit of the workers, the same on every computer.
public enum WorkerLimit: String, CaseIterable, Sendable, Hashable {
    /// At work at once under one coordinator.
    case parallel = "max_parallel"
    /// Levels: 2 lets a worker start workers of its own.
    case depth = "max_depth"
    /// In all under one coordinator.
    case total = "max_total"

    var fallback: (value: Int, range: ClosedRange<Int>) {
        switch self {
        case .parallel: (4, 1...16)
        case .depth: (2, 1...4)
        case .total: (12, 1...100)
        }
    }
}

/// `GET`, `PUT /sessions/workers/settings`: the computers where a session may start workers, and
/// the limits.
public struct WorkersSettings: Decodable, Hashable, Sendable {
    public enum Runner: String, LenientEnum, CaseIterable {
        case ready
        case needsUpdate = "needs_update"
        case offline
        case none
        case unknown

        public static let unknownValue = Runner.unknown
    }

    public struct Machine: Decodable, Hashable, Sendable, Identifiable {
        public var machine: String
        public var enabled: Bool
        public var runner: Runner
        /// The computer's own switch; `nil` until its runner said it.
        public var allowed: Bool?

        public var id: String { machine }

        public init(machine: String, enabled: Bool = false, runner: Runner = .ready, allowed: Bool? = nil) {
            self.machine = machine
            self.enabled = enabled
            self.runner = runner
            self.allowed = allowed
        }

        enum CodingKeys: String, CodingKey { case machine, enabled, runner, allowed }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            machine = try c.decode(String.self, forKey: .machine)
            enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
            runner = (try? c.decodeIfPresent(Runner.self, forKey: .runner)) ?? Runner.unknown
            allowed = try? c.decodeIfPresent(Bool.self, forKey: .allowed)
        }
    }

    public var machines: [Machine]
    private var values: [WorkerLimit: Int]
    private var ranges: [WorkerLimit: ClosedRange<Int>]

    public init(machines: [Machine] = [], limits: [WorkerLimit: Int] = [:]) {
        self.machines = machines
        values = limits
        ranges = [:]
    }

    public func range(_ limit: WorkerLimit) -> ClosedRange<Int> { ranges[limit] ?? limit.fallback.range }

    public func value(_ limit: WorkerLimit) -> Int {
        let range = range(limit)
        return min(max(values[limit] ?? limit.fallback.value, range.lowerBound), range.upperBound)
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ text: String) { stringValue = text }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private struct Span: Decodable {
        var min: Int
        var max: Int
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let spans = (try? c.decodeIfPresent([String: Span].self, forKey: Key("ranges"))) ?? [:]
        machines = c.lossy(Machine.self, Key("machines"))
        values = [:]
        ranges = [:]
        for limit in WorkerLimit.allCases {
            values[limit] = try? c.decodeIfPresent(Int.self, forKey: Key(limit.rawValue))
            if let span = spans[limit.rawValue], span.min <= span.max { ranges[limit] = span.min...span.max }
        }
    }
}

/// One change of the settings: a computer, or a limit.
public enum WorkersChange: Encodable, Hashable, Sendable {
    case machine(String, enabled: Bool)
    case limit(WorkerLimit, Int)

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ text: String) { stringValue = text }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case .machine(let name, let enabled):
            try c.encode(name, forKey: Key("machine"))
            try c.encode(enabled, forKey: Key("enabled"))
        case .limit(let limit, let value):
            try c.encode(value, forKey: Key(limit.rawValue))
        }
    }
}

/// The workers of a list under their coordinator: those a worker started come right after it.
public struct SessionNesting: Hashable, Sendable {
    public struct Row: Hashable, Sendable, Identifiable {
        public var session: SessionSummary
        /// 1 for a worker of the session shown, 2 for a worker of that worker.
        public var level: Int

        public var id: String { session.id }
    }

    /// The sessions shown at their own place.
    public var roots: [SessionSummary]
    public var under: [String: [Row]]

    /// A worker keeps its own place when its coordinator is not in the list on the same computer
    /// (another page, pinned, archived) or when the links go round in a circle.
    public init(_ sessions: [SessionSummary]) {
        let machines = Dictionary(sessions.map { ($0.id, $0.machine) }, uniquingKeysWith: { first, _ in first })
        var children: [String: [SessionSummary]] = [:]
        var roots: [SessionSummary] = []
        for session in sessions {
            if let parent = session.workerOf?.id, parent != session.id, machines[parent] == session.machine {
                children[parent, default: []].append(session)
            } else {
                roots.append(session)
            }
        }
        var under: [String: [Row]] = [:]
        var placed = Set(roots.map(\.id))
        func walk(_ id: String, _ level: Int, _ rows: inout [Row]) {
            for session in children[id] ?? [] where placed.insert(session.id).inserted {
                rows.append(Row(session: session, level: level))
                walk(session.id, level + 1, &rows)
            }
        }
        for root in roots {
            var rows: [Row] = []
            walk(root.id, 1, &rows)
            if !rows.isEmpty { under[root.id] = rows }
        }
        self.roots = roots + sessions.filter { !placed.contains($0.id) }
        self.under = under
    }
}
