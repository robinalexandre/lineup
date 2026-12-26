import Foundation

// Handoffs (docs/hub-api.md §6.2).

public enum HandoffState: String, LenientEnum, CaseIterable {
    case open
    case done
    case canceled
    case unknown

    public static let unknownValue = HandoffState.unknown
}

/// Where a self-running note is: `needs-you` waits for an answer.
public enum HandoffRunStatus: String, LenientEnum, CaseIterable {
    /// A computer's reply queued the run again; it has not started yet (as `nil`).
    case queued
    case running
    case done
    case needsYou = "needs-you"
    case failed
    case unknown

    public static let unknownValue = HandoffRunStatus.unknown

    /// It came back and waits for the person who reads it (`CAME_BACK`).
    public var cameBack: Bool {
        self == .done || self == .needsYou || self == .failed
    }
}

/// What the computer that picks a note up may do (`read`, `review`, `edit`, `push`, `ops`).
/// `review` posts one review on the PR: its blocker and major problems, else an approval.
/// `ops` carries out the production actions the note names (a secret, a deploy, a restart)
/// with only the commands that computer allows; no code change, no push.
public enum HandoffScope: String, LenientEnum, CaseIterable {
    case read
    case review
    case edit
    case push
    case ops
    case unknown

    public static let unknownValue = HandoffScope.unknown
}

public struct Handoff: Codable, Hashable, Sendable, Identifiable, SpaceScoped {
    public var id: String
    public var rev: String
    public var space: Space
    public var state: HandoffState
    public var title: String
    /// The computer that wrote it (`mac`, `windows`), or `iphone`.
    public var from: String?
    /// `YYYY-MM-DD HH:MM`, local.
    public var date: String?
    /// `owner/name`.
    public var repo: String?
    public var branch: String?
    /// The computer it is meant for.
    public var `for`: String?
    /// `now` or `YYYY-MM-DD HH:MM`: a note that runs by itself.
    public var run: String?
    public var scope: HandoffScope?
    public var status: HandoffRunStatus?
    public var runBy: String?
    public var started: String?
    public var ended: String?
    public var closed: String?
    /// `false` for a note that runs by itself or has no front matter.
    public var editable: Bool
    /// Its computer and when it runs by itself may still be chosen (`POST /handoffs/{id}/launch`):
    /// a plain open note, or one set to run later that has not started.
    public var launchable: Bool
    /// Carries a computer's signature (server field beyond the contract).
    public var signed: Bool
    /// A run the hub signed that came back asking or failed: it may run again with another
    /// scope (`POST /handoffs/{id}/scope`), which a reply never changes.
    public var rescopable: Bool
    /// It may be copied for another repo (`POST /handoffs/{id}/copy`): a plain note, or a run
    /// the hub signed; never a review.
    public var copyable: Bool
    public var waitsForYou: Bool
    /// The coding job the assistant started on it (`POST /handoffs/{id}/assistant`).
    public var assistantJob: String?
    /// The coding session started from it (`POST /handoffs/{id}/session`).
    public var codingSession: String?
    /// Markdown, in its original language.
    public var body: String

    public init(
        id: String, rev: String = "", space: Space = .pro, state: HandoffState = .open, title: String,
        from: String? = nil, date: String? = nil, repo: String? = nil, branch: String? = nil,
        for computer: String? = nil, run: String? = nil, scope: HandoffScope? = nil,
        status: HandoffRunStatus? = nil, runBy: String? = nil, started: String? = nil, ended: String? = nil,
        closed: String? = nil, editable: Bool = true, signed: Bool = false, waitsForYou: Bool = false,
        assistantJob: String? = nil, body: String = "", launchable: Bool = false, rescopable: Bool = false,
        copyable: Bool = false, codingSession: String? = nil
    ) {
        self.codingSession = codingSession
        self.id = id
        self.rev = rev
        self.space = space
        self.state = state
        self.title = title
        self.from = from
        self.date = date
        self.repo = repo
        self.branch = branch
        self.for = computer
        self.run = run
        self.scope = scope
        self.status = status
        self.runBy = runBy
        self.started = started
        self.ended = ended
        self.closed = closed
        self.editable = editable
        self.launchable = launchable
        self.signed = signed
        self.rescopable = rescopable
        self.copyable = copyable
        self.waitsForYou = waitsForYou
        self.assistantJob = assistantJob
        self.body = body
    }

    enum CodingKeys: String, CodingKey {
        case id, rev, space, state, title, from, date, repo, branch, `for`, run, scope, status
        case started, ended, closed, editable, launchable, signed, rescopable, copyable, body
        case runBy = "run_by"
        case waitsForYou = "waits_for_you"
        case assistantJob = "assistant_job"
        case codingSession = "coding_session"
    }

    public var runsByItself: Bool { run != nil }
    /// An open plain note a coding session can start from: not handed to a job or a session yet.
    public var canStartSession: Bool {
        state == .open && !runsByItself && assistantJob == nil && codingSession == nil && scope != .ops
    }
    /// The note as a message for any coding agent.
    public var prompt: String {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix("# ") ? text : "# \(title)\n\n\(text)"
    }
    /// What to type on a computer to pick the note up: Claude Code finds it by its id, with the
    /// handoff skill. `nil` where the computers are known and none has Claude Code.
    public func resumeCommand(on machines: [RemoteMachine]) -> String? {
        // A computer without a runner does not say what it has.
        let paired = machines.filter(\.runner)
        let there = paired.filter { $0.machine == self.for }
        let seen = there.isEmpty ? paired : there
        guard seen.isEmpty || seen.contains(where: { $0.agents.contains { $0.id == MachineAgent.claude } }) else { return nil }
        return "claude \"pick up the handoff \(id)\""
    }
    /// An open note with a repo that no computer runs by itself, that no job or coding session has:
    /// the assistant can start a coding job on it (the server says `needs_repo` or `runs_by_itself`
    /// otherwise). Never an `ops` note: production work runs on a computer, not in a coding job
    /// (`ops_scope`).
    public var canSendToAssistant: Bool {
        state == .open && !runsByItself && assistantJob == nil && codingSession == nil && repo?.contains("/") == true
            && scope != .ops
    }
    public var dateMoment: LocalMoment? { date.flatMap { LocalMoment($0) } }
    /// The last part of `repo` (`acme/widgets` → `widgets`), the list's group.
    public var repoName: String? {
        repo.flatMap { $0.split(separator: "/").last.map(String.init) }
    }
    /// A run note that came back waiting for an answer or failed: the reply composer shows.
    public var takesReply: Bool {
        runsByItself && (status == .needsYou || status == .failed)
    }
}

extension Handoff {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        rev = try c.decode(String.self, forKey: .rev)
        space = try c.decode(Space.self, forKey: .space)
        state = try c.decode(HandoffState.self, forKey: .state)
        title = try c.decode(String.self, forKey: .title)
        from = try c.decodeIfPresent(String.self, forKey: .from)
        date = try c.decodeIfPresent(String.self, forKey: .date)
        repo = try c.decodeIfPresent(String.self, forKey: .repo)
        branch = try c.decodeIfPresent(String.self, forKey: .branch)
        self.for = try c.decodeIfPresent(String.self, forKey: .for)
        run = try c.decodeIfPresent(String.self, forKey: .run)
        scope = try c.decodeIfPresent(HandoffScope.self, forKey: .scope)
        status = try c.decodeIfPresent(HandoffRunStatus.self, forKey: .status)
        runBy = try c.decodeIfPresent(String.self, forKey: .runBy)
        started = try c.decodeIfPresent(String.self, forKey: .started)
        ended = try c.decodeIfPresent(String.self, forKey: .ended)
        closed = try c.decodeIfPresent(String.self, forKey: .closed)
        editable = try c.decode(Bool.self, forKey: .editable)
        launchable = try c.decodeIfPresent(Bool.self, forKey: .launchable) ?? false
        signed = try c.decodeIfPresent(Bool.self, forKey: .signed) ?? false
        rescopable = try c.decodeIfPresent(Bool.self, forKey: .rescopable) ?? false
        copyable = try c.decodeIfPresent(Bool.self, forKey: .copyable) ?? false
        waitsForYou = try c.decode(Bool.self, forKey: .waitsForYou)
        assistantJob = try c.decodeIfPresent(String.self, forKey: .assistantJob)
        codingSession = try c.decodeIfPresent(String.self, forKey: .codingSession)
        body = try c.text(.body)
    }
}

/// `POST /handoffs/{id}/assistant`: the note with `assistant_job` set, and the job. `started` is false
/// when the note had been sent already: that job is answered and none is started.
public struct HandoffAssistantResponse: Codable, Hashable, Sendable {
    public var handoff: Handoff
    public var job: String
    public var started: Bool

    public init(handoff: Handoff, job: String, started: Bool) {
        self.handoff = handoff
        self.job = job
        self.started = started
    }
}

/// `POST /handoffs/{id}/session`: the computer, the agent, the folder and what the session may do.
public struct HandoffSessionStart: Codable, Hashable, Sendable {
    public var `for`: String
    public var agent: String
    public var folder: String
    public var scope: HandoffScope
    /// The user accepted that this agent may act without asking (`MachineAgent.actsUnasked`).
    public var confirmUnasked: Bool?

    public init(
        for computer: String, agent: String, folder: String, scope: HandoffScope = .read, confirmUnasked: Bool? = nil
    ) {
        self.for = computer
        self.agent = agent
        self.folder = folder
        self.scope = scope
        self.confirmUnasked = confirmUnasked
    }

    enum CodingKeys: String, CodingKey {
        case `for`, agent, folder, scope
        case confirmUnasked = "confirm_unasked"
    }
}

/// Its answer: the note with `coding_session` set, and the session. `started` is false when the
/// note had one already.
public struct HandoffSessionResponse: Codable, Hashable, Sendable {
    public var handoff: Handoff
    public var sessionID: String
    public var started: Bool

    public init(handoff: Handoff, sessionID: String, started: Bool) {
        self.handoff = handoff
        self.sessionID = sessionID
        self.started = started
    }

    enum CodingKeys: String, CodingKey {
        case handoff, started
        case sessionID = "session_id"
    }
}

/// `GET /handoffs`
public struct HandoffsResponse: Codable, Hashable, Sendable {
    public var handoffs: [Handoff]
    /// The repos the notes name, for the form's suggestions.
    public var repos: [String]
    public var sources: Sources

    public init(handoffs: [Handoff] = [], repos: [String] = [], sources: Sources = Sources()) {
        self.handoffs = handoffs
        self.repos = repos
        self.sources = sources
    }
}

/// `GET /handoffs/{id}` and every handoff write.
public struct HandoffResponse: Codable, Hashable, Sendable {
    public var handoff: Handoff
    /// `POST /handoffs/{id}/scope` with another repo or branch: the note the run went on from,
    /// now closed, since a computer keeps a run's checkout by its id.
    public var replaces: String?

    public init(handoff: Handoff, replaces: String? = nil) {
        self.handoff = handoff
        self.replaces = replaces
    }
}

/// `GET /repos`: the repos a handoff may work in, the user's GitHub ones first.
public struct ReposResponse: Codable, Hashable, Sendable {
    public var repos: [String]

    public init(repos: [String] = []) {
        self.repos = repos
    }
}

/// `POST /handoffs`: unsigned and never run by itself unless `run` and `for` are given.
public struct NewHandoff: Codable, Hashable, Sendable {
    public var title: String
    public var repo: String?
    public var branch: String?
    public var goal: String
    public var whereItStands: String?
    public var nextSteps: String
    public var `for`: String?
    public var space: Space?
    /// What the computer that picks the note up may do.
    public var scope: HandoffScope?
    /// The pull request a review is posted on.
    public var pr: String?
    /// `now` or a local `YYYY-MM-DD HH:MM` to come: the hub signs the note and its computer
    /// runs it by itself then.
    public var run: String?

    public init(
        title: String, repo: String? = nil, branch: String? = nil, goal: String, whereItStands: String? = nil,
        nextSteps: String, for computer: String? = nil, space: Space? = nil, scope: HandoffScope? = nil,
        pr: String? = nil, run: String? = nil
    ) {
        self.title = title
        self.repo = repo
        self.branch = branch
        self.goal = goal
        self.whereItStands = whereItStands
        self.nextSteps = nextSteps
        self.for = computer
        self.space = space
        self.scope = scope
        self.pr = pr
        self.run = run
    }

    enum CodingKeys: String, CodingKey {
        case title, repo, branch, goal, `for`, space, scope, pr, run
        case whereItStands = "where_it_stands"
        case nextSteps = "next_steps"
    }
}

/// `PUT /handoffs/{id}`
public struct HandoffEdit: Codable, Hashable, Sendable {
    public var title: String
    public var body: String

    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }
}

/// `POST /handoffs/{id}/launch`: the computer a note is for and when it runs there by itself,
/// `now` or a local `YYYY-MM-DD HH:MM` to come (the hub signs it); without `run` it no longer
/// runs by itself, and without `for` it names no computer. With `run`, the note runs with the
/// `scope` sent, or `read` when absent, never one already in the note; without `run`, `scope`
/// absent keeps the note's.
public struct HandoffLaunch: Codable, Hashable, Sendable {
    public var `for`: String?
    public var run: String?
    public var scope: HandoffScope?

    public init(for computer: String?, run: String? = nil, scope: HandoffScope? = nil) {
        self.for = computer
        self.run = run
        self.scope = scope
    }

    /// The `run` value for a moment: `YYYY-MM-DD HH:MM`, local, as handoff.sh reads it.
    public static func run(at date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(
            format: "%04d-%02d-%02d %02d:%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
            parts.hour ?? 0, parts.minute ?? 0)
    }
}

/// `POST /handoffs/{id}/scope`: the user's go on a run that came back asking for wider rights
/// or another checkout. The hub signs the note again with `scope`, `repo` and `branch` (each
/// `nil` to keep it, one at least; `"none"` for no repo or the default branch) and queues it;
/// `text`, when given, goes under its Replies with the change.
public struct HandoffRescope: Codable, Hashable, Sendable {
    public var scope: HandoffScope?
    public var repo: String?
    public var branch: String?
    public var text: String?

    public init(scope: HandoffScope? = nil, repo: String? = nil, branch: String? = nil, text: String? = nil) {
        self.scope = scope
        self.repo = repo
        self.branch = branch
        self.text = text
    }
}

/// `POST /handoffs/{id}/copy`: the note again for another repo, for work that spans two (one
/// note, one pull request each).
public struct HandoffCopy: Codable, Hashable, Sendable {
    public var repo: String
    public var branch: String?
    public var scope: HandoffScope?

    public init(repo: String, branch: String? = nil, scope: HandoffScope? = nil) {
        self.repo = repo
        self.branch = branch
        self.scope = scope
    }
}

/// `POST /handoffs/{id}/reply`
public struct HandoffReply: Codable, Hashable, Sendable {
    public var text: String

    public init(text: String) {
        self.text = text
    }
}

/// `POST /handoffs/draft`: "Confier à Claude" (DESIGN §6.3).
public struct HandoffDraftRequest: Codable, Hashable, Sendable {
    public enum AboutKind: String, Codable, Sendable, CaseIterable {
        case pr, build, review, reminder, session
    }

    public enum Mode: String, Codable, Sendable, CaseIterable {
        case fix, review, diagnose, `continue`
    }

    public struct About: Codable, Hashable, Sendable {
        public var kind: AboutKind
        public var id: String

        public init(kind: AboutKind, id: String) {
            self.kind = kind
            self.id = id
        }
    }

    public var about: About
    public var mode: Mode
    public var `for`: String?
    public var scope: HandoffScope?

    public init(about: About, mode: Mode, for computer: String? = nil, scope: HandoffScope? = nil) {
        self.about = about
        self.mode = mode
        self.for = computer
        self.scope = scope
    }
}

/// The answer of `POST /handoffs/draft`: nothing is written yet.
public struct HandoffDraft: Codable, Hashable, Sendable {
    public var title: String
    public var repo: String?
    /// The repos it likely works in, likeliest first (`repo` is the first): a reminder's folder
    /// may stand for several, one note each.
    public var repos: [String]
    public var branch: String?
    /// The pull request's link, for a PR or a review request.
    public var pr: String?
    public var goal: String
    public var whereItStands: String
    public var nextSteps: String
    /// The same text as one prompt, for "Copier le prompt".
    public var prompt: String

    public init(
        title: String, repo: String? = nil, branch: String? = nil, pr: String? = nil, goal: String,
        whereItStands: String = "", nextSteps: String = "", prompt: String = "", repos: [String]? = nil
    ) {
        self.title = title
        self.repo = repo
        self.repos = repos ?? (repo.map { [$0] } ?? [])
        self.branch = branch
        self.pr = pr
        self.goal = goal
        self.whereItStands = whereItStands
        self.nextSteps = nextSteps
        self.prompt = prompt
    }

    enum CodingKeys: String, CodingKey {
        case title, repo, repos, branch, pr, goal, prompt
        case whereItStands = "where_it_stands"
        case nextSteps = "next_steps"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title)
        repo = try c.decodeIfPresent(String.self, forKey: .repo)
        repos = try c.decodeIfPresent([String].self, forKey: .repos) ?? (repo.map { [$0] } ?? [])
        branch = try c.decodeIfPresent(String.self, forKey: .branch)
        pr = try c.decodeIfPresent(String.self, forKey: .pr)
        goal = try c.decode(String.self, forKey: .goal)
        whereItStands = try c.decodeIfPresent(String.self, forKey: .whereItStands) ?? ""
        nextSteps = try c.decodeIfPresent(String.self, forKey: .nextSteps) ?? ""
        prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? ""
    }

    /// The draft as the body of `POST /handoffs`.
    public func handoff(for computer: String? = nil, space: Space? = .pro) -> NewHandoff {
        NewHandoff(
            title: title, repo: repo, branch: branch, goal: goal, whereItStands: whereItStands,
            nextSteps: nextSteps, for: computer, space: space)
    }
}
