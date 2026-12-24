import Foundation

/// Which groups of the sessions tree are folded, kept on the device as one line per group.
/// Every group is open until the user folds it.
public struct SessionFolds: Hashable, Sendable, RawRepresentable {
    public enum Group: Hashable, Sendable {
        case computer(String)
        case repo(String)
        case branch(String)
        /// The workers under a coordinator session, by its id.
        case workers(String)

        var key: String {
            switch self {
            case .computer(let id): "computer\u{1F}\(id)"
            case .repo(let id): "repo\u{1F}\(id)"
            case .branch(let id): "branch\u{1F}\(id)"
            case .workers(let id): "workers\u{1F}\(id)"
            }
        }
    }

    private var keys: Set<String>

    public init(rawValue: String = "") {
        keys = Set(rawValue.split(separator: "\n").map(String.init))
    }

    public var rawValue: String { keys.sorted().joined(separator: "\n") }

    public func contains(_ group: Group) -> Bool { keys.contains(group.key) }

    public mutating func toggle(_ group: Group) {
        if keys.remove(group.key) == nil { keys.insert(group.key) }
    }
}

/// The sessions list from top to bottom (DESIGN §6.7): what waits for the user, flat and most
/// urgent first, then the pinned ones, then the rest as a tree. A session is in one of them only;
/// the archived ones are the tree alone.
public struct SessionSections: Hashable, Sendable {
    public var waiting: [SessionSummary]
    public var pinned: [SessionSummary]
    /// The others, newest first, for the plain list; `tree` holds the same ones by place.
    public var working: [SessionSummary]
    public var recent: [SessionSummary]
    public var tree: SessionTree

    public init(_ sessions: [SessionSummary], archivedOnly: Bool, status: (SessionSummary) -> WorkStatus) {
        var rest = sessions.filter { $0.isArchived == archivedOnly }
        if archivedOnly {
            waiting = []
            pinned = []
        } else {
            let asking = rest.filter { status($0) == .needsYou }
            waiting = asking + rest.filter { status($0) == .failed }
            rest.removeAll { status($0).group == .needsYou }
            pinned = rest.filter(\.isPinned)
            rest.removeAll(where: \.isPinned)
        }
        working = archivedOnly ? [] : rest.filter { status($0) == .working }
        recent = archivedOnly ? rest : rest.filter { status($0) != .working }
        tree = SessionTree(rest, status: status)
    }

    /// The sessions on screen, in order, without the folded groups.
    public func visibleSessions(_ folds: SessionFolds, grouped: Bool = true) -> [SessionSummary] {
        waiting + pinned + (grouped ? tree.visibleSessions(folds) : working + recent)
    }
}

/// The sessions of a list as a tree: computer, then repository, then worktree or branch
/// (DESIGN §6.7). Every level is ordered by what needs a hand first, then by the latest
/// activity; the sessions of a branch keep the list's order (newest first). A worker is under its
/// coordinator, whatever its own branch, and its state counts where its coordinator is.
public struct SessionTree: Hashable, Sendable {
    public struct Computer: Hashable, Sendable, Identifiable {
        public var machine: String
        public var repos: [Repo]

        public var id: String { machine }
        public var sessions: [SessionSummary] { repos.flatMap(\.sessions) }
        public var status: WorkStatus { repos.map(\.status).min() ?? .idle }
    }

    public struct Repo: Hashable, Sendable, Identifiable {
        public var machine: String
        /// `nil`: the sessions that ran outside a repository.
        public var repo: String?
        public var branches: [Branch]

        public var id: String { "\(machine)\u{1F}\(repo ?? "")" }
        public var sessions: [SessionSummary] { branches.flatMap(\.all) }
        public var status: WorkStatus { branches.map(\.status).min() ?? .idle }
    }

    /// One checkout: a worktree with its branch, or a branch of the main checkout.
    public struct Branch: Hashable, Sendable, Identifiable {
        public var machine: String
        public var repo: String?
        public var worktree: String?
        public var branch: String?
        public var sessions: [SessionSummary]
        /// The workers shown under a session, by its id.
        public var workers: [String: [SessionNesting.Row]] = [:]
        /// The most urgent state of its sessions and their workers: the mark of the checkout.
        public var status: WorkStatus

        /// Its sessions, each followed by its workers.
        public var all: [SessionSummary] { sessions.flatMap { [$0] + (workers[$0.id] ?? []).map(\.session) } }

        public var id: String { "\(machine)\u{1F}\(repo ?? "")\u{1F}\(worktree ?? "")\u{1F}\(branch ?? "")" }
    }

    public var computers: [Computer]

    public init(_ sessions: [SessionSummary], status: (SessionSummary) -> WorkStatus) {
        var urgency: [String: Int] = [:]
        var statuses: [String: WorkStatus] = [:]
        for session in sessions {
            let its = status(session)
            statuses[session.id] = its
            urgency[session.id] = Self.urgency(of: its)
        }
        func key(_ group: [SessionSummary]) -> (Int, Date) {
            (group.map { urgency[$0.id] ?? 2 }.min() ?? 2, group.compactMap { $0.lastAt ?? $0.startedAt }.max() ?? .distantPast)
        }
        func ordered<Group>(_ groups: [Group], _ sessions: (Group) -> [SessionSummary], _ name: (Group) -> String) -> [Group] {
            groups.sorted { lhs, rhs in
                let (left, right) = (key(sessions(lhs)), key(sessions(rhs)))
                if left.0 != right.0 { return left.0 < right.0 }
                if left.1 != right.1 { return left.1 > right.1 }
                return name(lhs) < name(rhs)
            }
        }

        let nesting = SessionNesting(sessions)
        let byMachine = Dictionary(grouping: nesting.roots, by: \.machine)
        let computers = byMachine.map { machine, sessions in
            let byRepo = Dictionary(grouping: sessions) { Self.trimmed($0.repo) ?? "" }
            let repos = byRepo.map { repo, sessions in
                let byBranch = Dictionary(grouping: sessions) { "\(Self.trimmed($0.worktree) ?? "")\u{1F}\(Self.trimmed($0.branch) ?? "")" }
                let branches = byBranch.values.map { sessions in
                    var branch = Branch(
                        machine: machine, repo: repo.isEmpty ? nil : repo, worktree: Self.trimmed(sessions[0].worktree),
                        branch: Self.trimmed(sessions[0].branch), sessions: sessions, status: .idle)
                    for session in sessions { branch.workers[session.id] = nesting.under[session.id] }
                    branch.status = branch.all.compactMap { statuses[$0.id] }.min { Self.rank($0) < Self.rank($1) } ?? .idle
                    return branch
                }
                return Repo(machine: machine, repo: repo.isEmpty ? nil : repo, branches: ordered(branches, \.all, \.id))
            }
            return Computer(machine: machine, repos: ordered(repos, \.sessions) { $0.repo ?? "\u{10FFFF}" })
        }
        self.computers = ordered(computers, \.sessions, \.machine)
    }

    public var isEmpty: Bool { computers.isEmpty }

    /// The sessions on screen, in order: those under a folded computer, repository, branch or
    /// coordinator are not.
    public func visibleSessions(_ folds: SessionFolds) -> [SessionSummary] {
        computers.filter { !folds.contains(.computer($0.id)) }
            .flatMap(\.repos).filter { !folds.contains(.repo($0.id)) }
            .flatMap(\.branches).filter { !folds.contains(.branch($0.id)) }
            .flatMap { branch in
                branch.sessions.flatMap { session in
                    [session] + (folds.contains(.workers(session.id)) ? [] : (branch.workers[session.id] ?? []).map(\.session))
                }
            }
    }

    /// Needs a hand or broke, then runs, then the rest: the order of the groups.
    private static func urgency(of status: WorkStatus) -> Int {
        switch status {
        case .needsYou, .failed: 0
        case .working: 1
        case .done, .idle: 2
        }
    }

    private static func rank(_ status: WorkStatus) -> Int {
        switch status {
        case .needsYou: 0
        case .failed: 1
        case .working: 2
        case .done: 3
        case .idle: 4
        }
    }

    private static func trimmed(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}
