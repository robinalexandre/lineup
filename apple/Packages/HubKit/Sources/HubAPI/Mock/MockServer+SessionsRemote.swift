import Foundation
import HubCore

// Talking to a session from the app (`docs/hub-api.md` §8.4): the computers' switches, the
// queue, the prompts, the live activity and the rights. The demo's computer "mac" is ready; a
// message runs a moment later, says what it does, asks one prompt (a permission, risky when the
// message speaks of a push, a question for a new session, a plan in plan mode), and once
// answered its reply lands in the transcript. "mac" runs shell commands (`shell: on`), "windows"
// does not: a `!` command runs a moment later, ends with its exit, and its output joins the
// transcript; one that installs packages asks the shared-folder prompt first.

struct MockSessionsRemote: Sendable {
    struct Machine: Sendable {
        var name: String
        var enabled: Bool
        var computer: ComputerSwitch?
        var runner: Bool
        var repos: [RemoteRepo]
        var coder = false
        /// The runner's own shell switch; `nil` for a runner older than 1.3.
        var shell: ComputerSwitch?
        /// The clean-up preview its runner reports; its `reportedAt` is the mock's clock minus two minutes.
        var cleanup: CleanupPreview?

        var ready: Bool { enabled && runner && computer == .on }
    }

    /// What the demo's runner does with a command, in wall time: the fixed clock of tests and
    /// screenshots never moves, the run still goes on.
    struct Run: Sendable {
        var queuedAt: Date
        var startedAt: Date?
        var promptID: String?
        var answeredAt: Date?
    }

    var machines: [Machine] = []
    var commands: [RemoteCommand] = []
    var runs: [String: Run] = [:]
    var prompts: [RemotePrompt] = []
    var rights: [String: SessionRightsReport] = [:]
    /// What the runs said they do, oldest first.
    var activity: [RemoteActivityItem] = []
    var activitySeq = 0
    /// The rules "always for this session" allowed, per session.
    var sessionRules: [String: [String]] = [:]
    /// Messages each run added to its session's transcript: role, kind, text, and a shell
    /// output's exit status.
    var replies: [String: [MockTranscriptLine]] = [:]
    /// Seconds between the steps of a run.
    var step: TimeInterval = 1.5
    /// This app was paired with a trusted code: send and shell commands are allowed.
    var trusted = true
    /// The commands saved per repo for the `!` mode.
    var quickCommands: [String: [QuickCommand]] = [:]
    var quickLimits = QuickCommandLimits()
    var issueTemplates: [String: String] = [:]
    /// The races started (§8.10), newest last; each run's state is read from its command.
    var races: [Race] = []
    /// The computers' own switch for the modes of ACP agents that ask nothing (`skip-all allow`): off by default.
    var skipAllowed = false

    static func demo(machines names: [String]) -> MockSessionsRemote {
        var remote = MockSessionsRemote()
        remote.quickCommands["widgets"] = [
            QuickCommand(serverID: "qc_1a2b3c4d", label: "Tests", command: "npm test"),
            QuickCommand(serverID: "qc_5e6f7a8b", label: "Lint", command: "npm run lint"),
            QuickCommand(serverID: "qc_9c0d1e2f", command: "git status --short"),
        ]
        let known = names.isEmpty ? ["mac"] : names
        remote.machines = known.map { name in
            name == "mac"
                ? Machine(
                    name: name, enabled: true, computer: .on, runner: true,
                    repos: [RemoteRepo(id: "widgets", isDefault: true), RemoteRepo(id: "lineup")], shell: .on,
                    cleanup: demoCleanup)
                : Machine(name: name, enabled: false, computer: nil, runner: false, repos: [], shell: .off)
        }
        return remote
    }

    /// The demo's preview: two worktrees go (one after its archive script), four stay for different reasons.
    static let demoCleanup = CleanupPreview(
        removal: .on, reportedAt: nil,
        worktrees: [
            CleanupWorktree(id: "wt_1", repo: "widgets", branch: "fix/cart-total", willRemove: true, archive: .pending),
            CleanupWorktree(id: "wt_2", repo: "widgets", branch: "feat/old-banner", willRemove: true),
            CleanupWorktree(id: "wt_3", repo: "lineup", branch: "feat/sessions/wip", keptReason: .uncommitted),
            CleanupWorktree(id: "wt_4", repo: "lineup", branch: "feat/auth", keptReason: .prOpen),
            CleanupWorktree(id: "wt_5", repo: "widgets", branch: "chore/deps", keptReason: .archiveFailed, archive: .failed),
            CleanupWorktree(id: "wt_6", repo: "lineup", branch: "spike/graph", keptReason: .noPR),
        ])

    static let shellTimeouts = ShellRights.Timeouts(default: RemoteShell.defaultTimeout, max: 600)

    /// A shell command run earlier from the app in `session`, ended with its exit, and its lines
    /// in the transcript: what the sent list and the transcript show of one.
    mutating func seedShell(in session: SessionSummary, at now: Date) {
        commands.append(
            RemoteCommand(
                id: "rc_5e11c0ffee000001", machine: session.machine, kind: "shell", sessionID: session.id, repo: session.repo,
                branch: session.branch, permissionMode: "default", text: nil, state: .failed,
                createdAt: now.addingTimeInterval(-70), expiresAt: now.addingTimeInterval(3530),
                startedAt: now.addingTimeInterval(-68), finishedAt: now.addingTimeInterval(-65), detail: "exit 1 in 3 s",
                attempts: 1, timeoutSeconds: 60))
        replies[session.id, default: []] += [
            MockTranscriptLine(role: "user", kind: "shell", text: "git status --short"),
            MockTranscriptLine(role: "user", kind: "shell_output", text: " M src/cart.ts\n?? e2e/cart.spec.ts", ok: true),
            MockTranscriptLine(role: "user", kind: "shell", text: "npm test -- cart"),
            MockTranscriptLine(
                role: "user", kind: "shell_output",
                text: "> widgets@1.0.0 test\n> vitest run cart\n\n FAIL  e2e/cart.spec.ts > cart > keeps the total\n"
                    + "AssertionError: expected 41.9 to be 42\n\n Test Files  1 failed (1)\n      Tests  1 failed | 11 passed (12)",
                ok: false),
        ]
    }

    static func demoRights(permissionMode: String = "default") -> SessionRights {
        SessionRights(
            permissionMode: permissionMode,
            defaultMode: RightsDefaultMode(value: "acceptEdits", source: "project"),
            permissions: [
                RightsRule(kind: .allow, rule: "Bash(npm test:*)", source: "project"),
                RightsRule(kind: .allow, rule: "Read(./**)", source: "project"),
                RightsRule(kind: .ask, rule: "Bash(git push:*)", source: "project"),
                RightsRule(kind: .deny, rule: "Read(./.env)", source: "project"),
                RightsRule(kind: .allow, rule: "Bash(npm run lint)", source: "local"),
            ],
            hooks: [
                RightsHook(event: "PostToolUse", matcher: "Edit|Write", command: "npx prettier --write \"$FILE\"", source: "project"),
                RightsHook(event: "PermissionRequest", matcher: nil, command: "python3 -I session_remote.py hook", source: "runner"),
            ],
            files: [
                RightsFile(source: "project", path: ".claude/settings.json", found: true),
                RightsFile(source: "local", path: ".claude/settings.local.json", found: true),
                RightsFile(source: "runner", path: "this run's settings", found: true),
            ])
    }
}

/// A line a run from the app added to its session's transcript.
struct MockTranscriptLine: Sendable {
    var role: String
    var kind: String
    var text: String
    /// A `shell_output`'s exit status was 0.
    var ok: Bool? = nil
    /// When a run from the app wrote it.
    var at: Date? = nil
}

extension MockServer {
    func sessionsRemoteRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        let id = parts.count > 1 ? parts[1] : ""
        switch (request.method, Self.shape(parts, words: ["machines", "send", "start", "shell", "commands", "cancel", "prompts", "answer", "activity", "quick-commands", "issue-templates", "races", "keep"])) {
        case ("POST", "races"):
            try checkTrusted()
            return try startRace(request)

        case ("GET", "races"):
            return .json(RacesPage(races: db.sessionsRemote.races.reversed().map { shownRace($0, files: false) }))

        case ("GET", "races/*"):
            guard let race = db.sessionsRemote.races.first(where: { $0.id == id }) else { throw .notFound }
            return .json(RaceAnswer(race: shownRace(race, files: true)))

        case ("POST", "races/*/keep"):
            try checkTrusted()
            return try keepRaceRun(id, request)

        case ("GET", ""):
            return .json(remoteOverview())

        case ("GET", "quick-commands"):
            let repos = db.sessionsRemote.quickCommands.keys.sorted().map {
                RepoQuickCommands(repo: $0, commands: db.sessionsRemote.quickCommands[$0] ?? [])
            }
            return .json(QuickCommandsPage(repos: repos, limits: db.sessionsRemote.quickLimits))

        case ("PUT", "quick-commands"):
            try checkTrusted()
            return try saveQuickCommands(request)

        case ("GET", "issue-templates"):
            let repos = db.sessionsRemote.issueTemplates.keys.sorted().map {
                IssueTemplatesPage.Repo(repo: $0, template: db.sessionsRemote.issueTemplates[$0] ?? "")
            }
            return .json(IssueTemplatesPage(repos: repos))

        case ("PUT", "issue-templates"):
            try checkTrusted()
            struct Body: Decodable {
                var repo: String?
                var template: String?
            }
            let body = try request.decode(Body.self)
            guard let repo = body.repo?.trimmingCharacters(in: .whitespacesAndNewlines), !repo.isEmpty else {
                throw .invalid(field: "repo", detail: "repo is the repository's name.")
            }
            let template = (body.template ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard template.count <= 2_000 else { throw .invalid(field: "template", detail: "template is at most 2000 characters.") }
            db.sessionsRemote.issueTemplates[repo] = template.isEmpty ? nil : template
            return .json(IssueTemplateAnswer(repo: repo, template: template))

        case ("GET", "activity"):
            guard let session = request.value("session_id"), db.sessions.contains(where: { $0.id == session }) else {
                throw .notFound
            }
            guard let after = Int(request.value("after") ?? "0"), after >= 0 else { throw .badRequest(detail: "after is a number.") }
            let commands = Set(db.sessionsRemote.commands.filter { $0.sessionID == session }.map(\.id))
            let mine = db.sessionsRemote.activity.filter { commands.contains($0.commandID) }
            let items = after == 0 ? Array(mine.suffix(200)) : Array(mine.filter { $0.seq > after }.prefix(200))
            let active = db.sessionsRemote.commands.contains { $0.sessionID == session && $0.state.isActive }
            return .json(RemoteActivityPage(items: items, last: items.last?.seq ?? after, active: active))

        case ("PUT", "machines/*"):
            struct Body: Decodable { var enabled: Bool? }
            guard let enabled = try request.decode(Body.self).enabled else {
                throw .invalid(field: "enabled", detail: "enabled is true or false.")
            }
            if let index = db.sessionsRemote.machines.firstIndex(where: { $0.name == id }) {
                db.sessionsRemote.machines[index].enabled = enabled
            } else {
                guard db.sessions.contains(where: { $0.machine == id }) else { throw .notFound }
                db.sessionsRemote.machines.append(.init(name: id, enabled: enabled, computer: nil, runner: false, repos: []))
            }
            if !enabled { stopAll(on: id) }
            return .json(RemoteMachineAnswer(machine: remoteMachine(id)))

        case ("POST", "send"):
            try checkTrusted()
            let body = try request.decode(RemoteSend.self)
            let text = try remoteText(body.text)
            guard let session = db.sessions.first(where: { $0.id == body.sessionID }) else { throw .notFound }
            try checkReady(session.machine)
            let attachments = try remoteImages(body.attachments ?? [])
            let now = body.now == true
            if now {
                for index in db.sessionsRemote.commands.indices
                where db.sessionsRemote.commands[index].sessionID == session.id && db.sessionsRemote.commands[index].state == .running {
                    db.sessionsRemote.commands[index].detail = "Interrupted by a newer message."
                    db.addActivity(.turnEnd, for: db.sessionsRemote.commands[index].id)
                    finish(index, as: .done)
                }
            }
            try checkAgentMode(
                machine: session.machine, agent: session.agent, mode: body.agentMode.name, permission: body.permissionMode,
                confirmed: body.confirmSkipAll)
            var command = newCommand(
                machine: session.machine, kind: "send", sessionID: session.id, repo: session.repo, branch: session.branch,
                text: text, mode: body.permissionMode, hours: body.expiresInHours, now: now, attachments: attachments)
            command.agentMode = body.agentMode.name
            if let index = db.sessionsRemote.commands.indices.last { db.sessionsRemote.commands[index].agentMode = command.agentMode }
            return .json(RemoteCommandAnswer(command: command), status: 201)

        case ("POST", "shell"):
            try checkTrusted()
            struct Body: Decodable {
                var sessionID: String?
                var command: String?
                var confirmed: Bool?
                var timeoutSeconds: Int?
                var expiresInHours: Int?

                enum CodingKeys: String, CodingKey {
                    case command, confirmed
                    case sessionID = "session_id"
                    case timeoutSeconds = "timeout_seconds"
                    case expiresInHours = "expires_in_hours"
                }
            }
            let body = try request.decode(Body.self)
            guard body.confirmed == true else {
                throw .invalid(field: "confirmed", detail: "confirmed is true once the user saw the exact command and confirmed it.")
            }
            guard let text = body.command, RemoteShell.isSendable(text) else {
                throw .invalid(field: "command", detail: "command is 1 to \(RemoteShell.maxLength) characters.")
            }
            let timeout = body.timeoutSeconds ?? RemoteShell.defaultTimeout
            guard (1...600).contains(timeout) else { throw .invalid(field: "timeout_seconds", detail: "timeout_seconds is 1 to 600.") }
            let hours = body.expiresInHours ?? 1
            guard (1...24).contains(hours) else { throw .invalid(field: "expires_in_hours", detail: "expires_in_hours is 1 to 24.") }
            guard let session = db.sessions.first(where: { $0.id == body.sessionID }) else { throw .notFound }
            try checkReady(session.machine)
            guard db.sessionsRemote.machines.first(where: { $0.name == session.machine })?.shell == .on else {
                throw .server(
                    status: 409, code: "shell_off", detail: "Shell commands are off on \(session.machine): run session_remote.py shell on there.")
            }
            let command = newCommand(
                machine: session.machine, kind: "shell", sessionID: session.id, repo: session.repo, branch: session.branch,
                text: text, mode: nil, hours: hours, timeoutSeconds: timeout)
            return .json(RemoteCommandAnswer(command: command), status: 201)

        case ("POST", "start"):
            let body = try request.decode(RemoteStart.self)
            let text: String
            if let source = body.source, body.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                text = "Work on \(source.kind == .pr ? "pull request" : "issue") #\(source.number): \(source.title)"
            } else {
                text = try remoteText(body.text)
            }
            try checkReady(body.machine)
            let machine = db.sessionsRemote.machines.first { $0.name == body.machine }
            if let base = body.base, !base.isValid || body.branch == nil {
                throw .invalid(field: body.branch == nil ? "branch" : "base", detail: "base is a default, branch or commit.")
            }
            guard let repos = machine?.repos, !repos.isEmpty else {
                throw .server(status: 409, code: "no_repo", detail: "This computer allows no folder.")
            }
            let repo = body.repo ?? (repos.first(where: \.isDefault) ?? repos[0]).id
            guard repos.contains(where: { $0.id == repo }) else {
                throw .invalid(field: "repo", detail: "repo is one of the folders the computer offers.")
            }
            if let branch = body.branch, !RemoteStart.isPlainBranch(branch) {
                throw .invalid(field: "branch", detail: "branch is a plain branch name (letters, digits, . _ / -).")
            }
            try checkAgentMode(
                machine: body.machine, agent: body.agent, mode: body.agentMode, permission: body.permissionMode,
                confirmed: body.confirmSkipAll)
            let sessionID = newSessionID()
            let firstLine = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? text
            let branch = body.source?.kind == .pr ? body.source?.head : body.branch
            db.sessions.insert(
                SessionSummary(
                    id: sessionID, space: db.sessions.first?.space ?? .pro, kind: .interactive, machine: body.machine,
                    repo: repo, branch: branch, title: String(firstLine.prefix(120)), lastPrompt: String(text.prefix(140)),
                    entrypoint: "sdk-cli", startedAt: db.clock.now, lastAt: db.clock.now, messages: 0, prompts: 0, open: true,
                    source: body.source.map {
                        SessionSource(kind: $0.kind, number: $0.number, url: $0.url, title: $0.title)
                    }),
                at: 0)
            var command = newCommand(
                machine: body.machine, kind: "start", sessionID: sessionID, repo: repo, branch: branch, text: text,
                mode: body.permissionMode, hours: body.expiresInHours)
            command.agentMode = body.agentMode
            if let index = db.sessionsRemote.commands.indices.last { db.sessionsRemote.commands[index].agentMode = body.agentMode }
            return .json(RemoteCommandAnswer(command: command), status: 201)

        case ("GET", "commands"):
            let active = request.value("active") == "true"
            let limit = min(max(Int(request.value("limit") ?? "") ?? 50, 1), 200)
            let found = db.sessionsRemote.commands
                .filter { command in
                    (request.value("session_id").map { $0 == command.sessionID } ?? true)
                        && (request.value("machine").map { $0 == command.machine } ?? true)
                        && (!active || command.state.isActive)
                }
                .reversed()
                .prefix(limit)
                .map(withPrompt)
            return .json(RemoteCommandsPage(commands: Array(found)))

        case ("GET", "commands/*"):
            guard let command = db.sessionsRemote.commands.first(where: { $0.id == id }) else { throw .notFound }
            return .json(RemoteCommandAnswer(command: withPrompt(command)))

        case ("POST", "commands/*/cancel"):
            guard let index = db.sessionsRemote.commands.firstIndex(where: { $0.id == id }) else { throw .notFound }
            switch db.sessionsRemote.commands[index].state {
            case .queued: finish(index, as: .canceled)
            case .running: db.sessionsRemote.commands[index].stopRequested = true
            default: throw .server(status: 409, code: "finished", detail: "This message already ended.")
            }
            return .json(RemoteCommandAnswer(command: withPrompt(db.sessionsRemote.commands[index])))

        case ("GET", "prompts"):
            if let state = request.value("state"), RemotePromptState(rawValue: state) == nil {
                throw .badRequest(detail: "unknown state")
            }
            let found = db.sessionsRemote.prompts
                .filter { prompt in
                    (request.value("state").map { $0 == prompt.state.rawValue } ?? true)
                        && (request.value("session_id").map { $0 == prompt.sessionID } ?? true)
                }
                .reversed()
                .prefix(200)
            return .json(RemotePromptsPage(prompts: Array(found)))

        case ("POST", "prompts/*/answer"):
            guard let index = db.sessionsRemote.prompts.firstIndex(where: { $0.id == id }) else { throw .notFound }
            let answer = try request.decode(RemoteAnswer.self)
            guard let decision = RemoteDecision(rawValue: answer.decision), decision != .unknown else {
                throw .invalid(field: "decision", detail: "decision is allow or deny.")
            }
            var prompt = db.sessionsRemote.prompts[index]
            guard prompt.state == .pending else {
                throw .server(status: 409, code: prompt.state.rawValue, detail: "This prompt is no longer pending.")
            }
            let scope = answer.scope ?? "once"
            guard scope == "once" || scope == "session" else { throw .invalid(field: "scope", detail: "scope is once or session.") }
            if scope == "session" {
                guard decision == .allow, !prompt.sessionRules.isEmpty else {
                    throw .invalid(field: "scope", detail: "Always for this session is an allow on a prompt that offers it.")
                }
                guard let digest = answer.sessionDigest, digest == prompt.sessionDigest else {
                    throw .invalid(field: "session_digest", detail: "session_digest is the prompt's own.")
                }
                db.sessionsRemote.sessionRules[prompt.sessionID, default: []].append(contentsOf: prompt.sessionRules)
            }
            prompt.scope = decision == .allow ? scope : nil
            if decision == .allow, prompt.kind == .question {
                let asked = Set((prompt.questions ?? []).map(\.question))
                guard let answers = answer.answers, Set(answers.keys) == asked,
                    answers.values.allSatisfy({ !$0.labels.isEmpty && $0.labels.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty } })
                else { throw .invalid(field: "answers", detail: "answers holds one answer per question.") }
                prompt.answers = answers
            }
            prompt.state = .answered
            prompt.decision = decision
            prompt.message = decision == .deny ? answer.message : nil
            prompt.answeredAt = db.clock.now
            db.sessionsRemote.prompts[index] = prompt
            if let command = prompt.commandID { db.sessionsRemote.runs[command]?.answeredAt = Date() }
            return .json(RemotePromptAnswer(prompt: prompt))

        default:
            throw .notFound
        }
    }

    func sessionRightsRoute(_ id: String) throws(APIError) -> MockResponse {
        guard let session = db.sessions.first(where: { $0.id == id }) else { throw .notFound }
        var report = db.sessionsRemote.rights[id] ?? SessionRightsReport(sessionID: id)
        report.shell = ShellRights(
            computer: db.sessionsRemote.machines.first { $0.name == session.machine }?.shell,
            timeoutSeconds: MockSessionsRemote.shellTimeouts, outputChars: 30_000, sharedConfirm: true)
        return .json(report)
    }

    // MARK: Helpers

    private func remoteOverview() -> RemoteOverview {
        let names = Set(db.sessionsRemote.machines.map(\.name)).union(db.sessions.map(\.machine))
        return RemoteOverview(machines: names.sorted().map(remoteMachine))
    }

    private func remoteMachine(_ name: String) -> RemoteMachine {
        guard let machine = db.sessionsRemote.machines.first(where: { $0.name == name }) else {
            return RemoteMachine(machine: name)
        }
        return RemoteMachine(
            machine: name, enabled: machine.enabled, computer: machine.computer, runner: machine.runner,
            online: machine.runner && machine.computer == .on, lastPollAt: machine.runner ? db.clock.now : nil,
            repos: machine.repos, coder: machine.coder, runnerVersion: machine.runner ? (machine.shell == nil ? "1.1" : "1.3") : nil,
            ready: machine.ready, shell: machine.runner ? machine.shell : nil,
            runnerNeedsUpdate: machine.runner && machine.shell == nil,
            cleanup: machine.runner ? machine.cleanup.map { preview in
                var preview = preview
                preview.reportedAt = db.clock.now.addingTimeInterval(-120)
                return preview
            } : nil,
            agents: [MachineAgent(id: MachineAgent.claude, supports: Self.demoSupports, models: machine.runner ? Self.demoModels : [])]
                + (machine.runner ? [demoGemini] : []))
    }

    func allowSkipAll(_ on: Bool) { db.sessionsRemote.skipAllowed = on }

    /// Gemini CLI as a runner 1.23 reports it: the models it offered, the modes whose meaning is known.
    var demoGemini: MachineAgent {
        MachineAgent(
            id: "gemini", supports: AgentSupports(prompts: true), models: ["auto-gemini-3", "gemini-2.5-pro"],
            modes: [
                AgentMode(id: "default", name: "Default", kind: .ask),
                AgentMode(id: "autoEdit", name: "Auto edit", kind: .edits),
                AgentMode(id: "plan", name: "Plan", kind: .plan),
                AgentMode(id: "yolo", name: "YOLO", kind: .skip, allowed: db.sessionsRemote.skipAllowed),
            ])
    }

    /// The hub's rules for an agent's own mode (§8.4 "ACP agents' models and modes"): one the computer reports,
    /// an edits mode only with accept edits, and a mode that approves everything by itself only where the
    /// computer allows it and the app confirmed it for this message. `auto` never stands for it.
    func checkAgentMode(machine: String, agent: String?, mode: String?, permission: String?, confirmed: Bool?) throws(APIError) {
        guard let mode, !mode.isEmpty else { return }
        guard agent == "gemini", let found = demoGemini.modes.first(where: { $0.id == mode }) else {
            throw .invalid(field: "agent_mode", detail: "\(machine) offers no mode \(mode).")
        }
        if found.kind == .edits, permission != "acceptEdits" {
            throw .invalid(field: "agent_mode", detail: "This mode edits without asking: it goes with acceptEdits.")
        }
        if found.kind == .skip {
            guard found.allowed else {
                throw .server(status: 409, code: "skip_mode_off", detail: "\(machine) does not allow this mode (session_remote.py skip-all allow).")
            }
            guard confirmed == true else {
                throw .server(
                    status: 422, code: "confirmation_needed", detail: "This mode approves everything by itself and nothing reviews it: confirm it.")
            }
        }
    }

    /// Claude Code's aliases, the models a runner offers by default (§8.10).
    static let demoModels = ["opus", "sonnet", "haiku"]

    // MARK: Races (§8.10)

    /// Every run a start of its own, on `<prefix>-<n>`; all queued or none.
    private func startRace(_ request: MockRequest) throws(APIError) -> MockResponse {
        let body = try request.decode(RaceStart.self)
        let text = try remoteText(body.text)
        try checkReady(body.machine)
        guard Race.runs.contains(body.runs.count) else { throw .invalid(field: "runs", detail: "runs lists 2 to 4 runs.") }
        for (index, run) in body.runs.enumerated() {
            guard run.agent == MachineAgent.claude else {
                throw .server(status: 409, code: "agent_unavailable", detail: "\(MachineAgent.name(of: run.agent)) is not installed.")
            }
            if let model = run.model, !Self.demoModels.contains(model) {
                throw .invalid(field: "runs[\(index)].model", detail: "This computer offers no model \(model).")
            }
        }
        let repos = db.sessionsRemote.machines.first { $0.name == body.machine }?.repos ?? []
        guard !repos.isEmpty else { throw .server(status: 409, code: "no_repo", detail: "This computer allows no folder.") }
        let repo = body.repo ?? (repos.first(where: \.isDefault) ?? repos[0]).id
        let raceID = "race_" + db.nextHex(16)
        let prefix = body.branch ?? "race/" + String(raceID.dropFirst(5).prefix(6))
        let firstLine = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? text
        var runs: [RaceRun] = []
        for (offset, run) in body.runs.enumerated() {
            let branch = "\(prefix)-\(offset + 1)"
            let sessionID = newSessionID()
            db.sessions.insert(
                SessionSummary(
                    id: sessionID, space: db.sessions.first?.space ?? .pro, kind: .interactive, machine: body.machine,
                    repo: repo, branch: branch, title: String(firstLine.prefix(120)), lastPrompt: String(text.prefix(140)),
                    entrypoint: "sdk-cli", startedAt: db.clock.now, lastAt: db.clock.now, messages: 0, prompts: 0, open: true),
                at: 0)
            var command = newCommand(
                machine: body.machine, kind: "start", sessionID: sessionID, repo: repo, branch: branch, text: text,
                mode: body.permissionMode, hours: nil)
            command.model = run.model
            if let index = db.sessionsRemote.commands.firstIndex(where: { $0.id == command.id }) {
                db.sessionsRemote.commands[index].model = run.model
            }
            runs.append(RaceRun(index: offset + 1, agent: run.agent, model: run.model, branch: branch, sessionID: sessionID))
        }
        let race = Race(
            id: raceID, machine: body.machine, repo: repo, title: String(firstLine.prefix(120)),
            permissionMode: body.permissionMode ?? "default", createdAt: db.clock.now, runs: runs)
        db.sessionsRemote.races.append(race)
        return .json(RaceAnswer(race: shownRace(race, files: true)), status: 201)
    }

    private func keepRaceRun(_ id: String, _ request: MockRequest) throws(APIError) -> MockResponse {
        guard let at = db.sessionsRemote.races.firstIndex(where: { $0.id == id }) else { throw .notFound }
        let kept = try request.decode(RaceKeep.self).sessionID
        var race = db.sessionsRemote.races[at]
        guard race.runs.contains(where: { $0.sessionID == kept }) else {
            throw .invalid(field: "session_id", detail: "session_id is one of the race's runs.")
        }
        if let already = race.kept, already != kept {
            throw .server(status: 409, code: "kept", detail: "Another run of this race was kept already.")
        }
        if race.kept == nil {
            race.kept = kept
            race.keptAt = db.clock.now
            for index in race.runs.indices {
                let mine = race.runs[index].sessionID == kept
                race.runs[index].outcome = mine ? .kept : .discarded
                guard !mine else { continue }
                for command in db.sessionsRemote.commands.indices where db.sessionsRemote.commands[command].sessionID == race.runs[index].sessionID {
                    switch db.sessionsRemote.commands[command].state {
                    case .queued: finish(command, as: .canceled)
                    case .running: db.sessionsRemote.commands[command].stopRequested = true
                    default: break
                    }
                }
            }
            db.sessionsRemote.races[at] = race
        }
        return .json(RaceAnswer(race: shownRace(race, files: true)))
    }

    /// A race as the hub shows it now: each run's session, latest command and state, and a demo
    /// diff and test line once its run is done.
    private func shownRace(_ race: Race, files: Bool) -> Race {
        var shown = race
        for index in shown.runs.indices {
            let run = shown.runs[index]
            let command = db.sessionsRemote.commands.last { $0.sessionID == run.sessionID && !$0.isShell }
            shown.runs[index].session = db.sessions.first { $0.id == run.sessionID }
            shown.runs[index].command = command.map(withPrompt)
            shown.runs[index].state = command?.state
            if command?.state == .done || command?.state == .failed {
                var diff = Self.demoDiff(run.index, at: command?.finishedAt ?? db.clock.now)
                if !files { diff.files = nil }
                shown.runs[index].diff = diff
                shown.runs[index].tests = RaceTestResult(label: "npm test", ok: run.index % 2 == 1, at: command?.finishedAt)
            }
        }
        return shown
    }

    static func demoDiff(_ index: Int, at date: Date) -> RaceDiff {
        let lines = ["+export function toCSV(rows: Row[]): string {", "+  return rows.map((r) => r.join(\",\")).join(\"\\n\")", "+}"]
        let file = PullRequestFile(
            path: "src/export.ts", status: .added, additions: lines.count + index - 1, deletions: 0,
            hunks: [DiffHunk(index: 0, oldStart: 0, oldLines: 0, newStart: 1, newLines: lines.count, lines: lines)])
        let test = PullRequestFile(
            path: "src/export.test.ts", status: .modified, additions: 4 * index, deletions: 1,
            hunks: [DiffHunk(index: 0, oldStart: 1, oldLines: 2, newStart: 1, newLines: 2, lines: [" import { toCSV } from './export'", "-it.todo('csv')", "+it('csv', () => expect(toCSV([['a']])).toBe('a'))"])])
        let changed = [file, test]
        return RaceDiff(
            base: "3f9c2b1", reportedAt: date, additions: changed.reduce(0) { $0 + $1.additions },
            deletions: changed.reduce(0) { $0 + $1.deletions }, changedFiles: changed.count, files: changed)
    }

    /// `PUT /sessions/remote/quick-commands`: the repo's whole list replaced, ids kept for the
    /// commands that carry one; an empty list forgets the repo.
    private func saveQuickCommands(_ request: MockRequest) throws(APIError) -> MockResponse {
        struct Body: Decodable {
            var repo: String?
            var commands: [QuickCommand]?
        }
        let body = try request.decode(Body.self)
        let limits = db.sessionsRemote.quickLimits
        guard let repo = body.repo?.trimmingCharacters(in: .whitespacesAndNewlines), !repo.isEmpty else {
            throw .invalid(field: "repo", detail: "repo is the repository's name.")
        }
        guard let commands = body.commands else { throw .invalid(field: "commands", detail: "commands is a list.") }
        for (index, item) in commands.enumerated() where !item.isValid(limits: limits) {
            let field = item.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || item.command.count > limits.command
                ? "command" : "label"
            throw .invalid(field: "commands[\(index)].\(field)", detail: "\(field) is out of bounds.")
        }
        let isNew = db.sessionsRemote.quickCommands[repo] == nil
        let tooManyRepos = isNew && !commands.isEmpty && db.sessionsRemote.quickCommands.count >= limits.repos
        guard commands.count <= limits.perRepo, !tooManyRepos else {
            throw .server(status: 409, code: "too_many", detail: "Too many quick commands.")
        }
        var kept: [QuickCommand] = []
        for item in commands {
            let id = item.serverID ?? "qc_" + db.nextHex(8)
            kept.append(QuickCommand(serverID: id, label: item.trimmedLabel, command: item.command))
        }
        db.sessionsRemote.quickCommands[repo] = kept.isEmpty ? nil : kept
        return .json(QuickCommandsAnswer(repo: repo, commands: kept))
    }

    /// Send and shell commands need a trusted app (§8.4): a native app paired with a trusted code.
    private func checkTrusted() throws(APIError) {
        guard db.sessionsRemote.trusted else {
            throw .server(status: 403, code: "untrusted_pairing", detail: "This device was paired with a browser's code.")
        }
    }

    /// The hub's checks of §8.4: at most four, each a PNG, JPEG, GIF or WebP by its own bytes,
    /// of the type it says, at most 3 750 000 bytes once decoded.
    private func remoteImages(_ images: [RemoteImage]) throws(APIError) -> [RemoteAttachment] {
        guard images.count <= RemoteImage.maxCount else {
            throw .invalid(field: "attachments", detail: "At most \(RemoteImage.maxCount) images.")
        }
        var kept: [RemoteAttachment] = []
        for (index, image) in images.enumerated() {
            guard let data = Data(base64Encoded: image.data), data.count <= RemoteImage.maxBytes,
                image.type == "image", RemoteImage.mediaType(of: data) == image.mediaType
            else { throw .invalid(field: "attachments[\(index)]", detail: "A PNG, JPEG, GIF or WebP image of the type given.") }
            kept.append(RemoteAttachment(type: "image", mediaType: image.mediaType, bytes: data.count))
        }
        return kept
    }

    func checkReady(_ name: String) throws(APIError) {
        guard let machine = db.sessionsRemote.machines.first(where: { $0.name == name }), machine.enabled else {
            throw .server(status: 409, code: "remote_off", detail: "Turn this computer on in the app first.")
        }
        guard machine.runner else {
            throw .server(status: 409, code: "no_runner", detail: "No runner is paired for this computer.")
        }
        guard machine.computer == .on else {
            throw .server(status: 409, code: "computer_off", detail: "This computer has not turned it on.")
        }
    }

    private func remoteText(_ text: String) throws(APIError) -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= 20_000 else {
            throw .invalid(field: "text", detail: "text is 1 to 20000 characters.")
        }
        return text
    }

    func newSessionID() -> String {
        let hex = Array(db.nextHex(32))
        func part(_ range: Range<Int>) -> String { String(hex[range]) }
        return [part(0..<8), part(8..<12), "4" + part(13..<16), "8" + part(17..<20), part(20..<32)].joined(separator: "-")
    }

    func newCommand(
        machine: String, kind: String, sessionID: String, repo: String?, branch: String?, text: String, mode: String?,
        hours: Int?, now sendNow: Bool = false, attachments: [RemoteAttachment] = [], timeoutSeconds: Int? = nil
    ) -> RemoteCommand {
        let now = db.clock.now
        let command = RemoteCommand(
            id: "rc_" + db.nextHex(16), machine: machine, kind: kind, sessionID: sessionID, repo: repo, branch: branch,
            permissionMode: mode ?? "default", text: text, state: .queued, createdAt: now,
            expiresAt: now.addingTimeInterval(Double(min(max(hours ?? 48, 1), 168)) * 3600), now: sendNow,
            attachments: attachments, attempts: 0, timeoutSeconds: timeoutSeconds)
        db.sessionsRemote.commands.append(command)
        db.sessionsRemote.runs[command.id] = MockSessionsRemote.Run(queuedAt: Date())
        return command
    }

    private func withPrompt(_ command: RemoteCommand) -> RemoteCommand {
        var copy = command
        copy.prompt = db.sessionsRemote.prompts.first { $0.commandID == command.id && $0.state == .pending }
        return copy
    }

    private func finish(_ index: Int, as state: RemoteCommandState) {
        db.finishRemote(index, as: state)
    }

    private func stopAll(on machine: String) {
        for index in db.sessionsRemote.commands.indices where db.sessionsRemote.commands[index].machine == machine {
            switch db.sessionsRemote.commands[index].state {
            case .queued: finish(index, as: .canceled)
            case .running: db.sessionsRemote.commands[index].stopRequested = true
            default: break
            }
        }
    }
}

extension MockDatabase {
    /// The demo's runner, one step per read of the hub: queued, running, a prompt, its answer, done.
    mutating func advanceRemote(now wall: Date = Date()) {
        let step = sessionsRemote.step
        for index in sessionsRemote.commands.indices {
            let command = sessionsRemote.commands[index]
            guard command.state.isActive, var run = sessionsRemote.runs[command.id] else { continue }
            if command.state == .queued, let expires = command.expiresAt, clock.now >= expires {
                finishRemote(index, as: .expired)
                continue
            }
            if command.stopRequested {
                finishRemote(index, as: .canceled)
                continue
            }
            switch command.state {
            case .queued where wall >= run.queuedAt.addingTimeInterval(step):
                run.startedAt = wall
                sessionsRemote.commands[index].state = .running
                sessionsRemote.commands[index].startedAt = clock.now
                sessionsRemote.commands[index].attempts = 1
                // A shell command runs in the folder: no Claude Code run, no rights reported.
                guard !command.isShell else { break }
                sessionsRemote.rights[command.sessionID] = SessionRightsReport(
                    sessionID: command.sessionID, machine: command.machine, commandID: command.id, reportedAt: clock.now,
                    rights: MockSessionsRemote.demoRights(permissionMode: command.permissionMode ?? "default"))
                addActivity(.tool, for: command.id, tool: "Read", text: "Reading package.json")
                addActivity(.text, for: command.id, key: "msg_\(command.id):0", text: words("Je regarde d’abord comment les tests"))
            case .running:
                guard let started = run.startedAt else { break }
                if run.promptID == nil, wall >= started.addingTimeInterval(step) {
                    // No prompt when "always for this session" already allowed it: the run goes on.
                    // A shell command asks only when it would change the shared folders.
                    run.promptID = (command.isShell ? askShellPrompt(for: command) : askPrompt(for: command)) ?? ""
                    if run.promptID == "" { run.answeredAt = wall }
                } else if let promptID = run.promptID, wall >= (run.answeredAt ?? started).addingTimeInterval(step) {
                    let prompt = sessionsRemote.prompts.first { $0.id == promptID }
                    if prompt?.state != .pending, command.isShell {
                        finishShell(index, after: prompt)
                    } else if prompt?.state != .pending {
                        reply(to: command, after: prompt)
                        finishRemote(index, as: .done)
                    }
                }
            default:
                break
            }
            sessionsRemote.runs[command.id] = run
        }
        for index in sessionsRemote.prompts.indices where sessionsRemote.prompts[index].state == .pending {
            if let expires = sessionsRemote.prompts[index].expiresAt, clock.now >= expires {
                sessionsRemote.prompts[index].state = .expired
                if let command = sessionsRemote.prompts[index].commandID { sessionsRemote.runs[command]?.answeredAt = wall }
            }
        }
    }

    mutating func finishRemote(_ index: Int, as state: RemoteCommandState) {
        sessionsRemote.commands[index].state = state
        sessionsRemote.commands[index].text = nil
        sessionsRemote.commands[index].finishedAt = clock.now
        sessionsRemote.commands[index].stopRequested = false
        let id = sessionsRemote.commands[index].id
        for prompt in sessionsRemote.prompts.indices where sessionsRemote.prompts[prompt].commandID == id
            && sessionsRemote.prompts[prompt].state == .pending
        {
            sessionsRemote.prompts[prompt].state = .canceled
        }
        if state == .expired, sessionsRemote.commands[index].startsSession {
            let session = sessionsRemote.commands[index].sessionID
            sessions.removeAll { $0.id == session }
        }
    }

    mutating func addActivity(
        _ kind: RemoteActivityKind, for commandID: String, tool: String? = nil, key: String? = nil, text: String? = nil
    ) {
        sessionsRemote.activitySeq += 1
        if kind == .text, let key { sessionsRemote.activity.removeAll { $0.kind == .text && $0.key == key } }
        sessionsRemote.activity.append(
            RemoteActivityItem(seq: sessionsRemote.activitySeq, commandID: commandID, kind: kind, tool: tool, key: key, text: text, at: clock.now))
    }

    /// The prompt a run asks, or `nil` when the session's "always" rules already allow it.
    private mutating func askPrompt(for command: RemoteCommand) -> String? {
        let id = "rp_" + nextHex(16)
        let now = clock.now
        let prompt: RemotePrompt
        let pushes = (command.text ?? "").localizedCaseInsensitiveContains("push")
        if command.permissionMode == "plan" {
            prompt = RemotePrompt(
                id: id, commandID: command.id, sessionID: command.sessionID, machine: command.machine, kind: .plan,
                tool: "ExitPlanMode", summary: words("Plan : exporter les commandes en CSV"),
                detail: words("1. Ajouter une route d’export\n2. Écrire le CSV en flux\n3. Ajouter un test"),
                createdAt: now, expiresAt: now.addingTimeInterval(30 * 60))
        } else if command.startsSession {
            prompt = RemotePrompt(
                id: id, commandID: command.id, sessionID: command.sessionID, machine: command.machine, kind: .question,
                tool: "AskUserQuestion",
                questions: [
                    RemoteQuestion(
                        question: words("Quel format pour l’export ?"), header: words("Format"), multiSelect: false,
                        options: [
                            RemoteQuestionOption(label: "CSV", description: words("Simple, lu par un tableur")),
                            RemoteQuestionOption(label: "JSON", description: words("Pour une autre app")),
                        ]),
                    RemoteQuestion(
                        question: words("Quelles colonnes garder ?"), header: words("Colonnes"), multiSelect: true,
                        options: [
                            RemoteQuestionOption(label: words("Date")), RemoteQuestionOption(label: words("Montant")),
                            RemoteQuestionOption(label: words("Client")),
                        ]),
                ],
                createdAt: now, expiresAt: now.addingTimeInterval(30 * 60))
        } else if pushes {
            let rule = "Bash(git push:*)"
            if sessionsRemote.sessionRules[command.sessionID, default: []].contains(rule) { return nil }
            addActivity(.tool, for: command.id, tool: "Bash", text: "Running Bash: git push --force origin main")
            prompt = RemotePrompt(
                id: id, commandID: command.id, sessionID: command.sessionID, machine: command.machine, kind: .permission,
                tool: "Bash", summary: words("Pousser la branche"), detail: "git push --force origin main", createdAt: now,
                expiresAt: now.addingTimeInterval(30 * 60), risk: RemoteRisk(level: .high, reasons: ["force push", "push to main"]),
                defaultDecision: .deny, sessionRules: [rule], sessionDigest: String(repeating: "b", count: 64))
        } else {
            let rule = "Bash(npm test:*)"
            if sessionsRemote.sessionRules[command.sessionID, default: []].contains(rule) { return nil }
            addActivity(.tool, for: command.id, tool: "Bash", text: "Running Bash: npm test")
            prompt = RemotePrompt(
                id: id, commandID: command.id, sessionID: command.sessionID, machine: command.machine, kind: .permission,
                tool: "Bash", summary: words("Lancer les tests"), detail: "npm test", createdAt: now,
                expiresAt: now.addingTimeInterval(30 * 60), risk: RemoteRisk(level: .normal), defaultDecision: .allow,
                sessionRules: [rule], sessionDigest: String(repeating: "a", count: 64))
        }
        sessionsRemote.prompts.append(prompt)
        return id
    }

    /// The shared-folder guard's second confirmation, for a command that installs or removes
    /// packages; `nil` for any other command, which runs at once.
    private mutating func askShellPrompt(for command: RemoteCommand) -> String? {
        let text = command.text ?? ""
        let installs = ["npm install", "npm i ", "npm ci", "pnpm add", "yarn add", "pip install", "uv add"].contains {
            text.localizedCaseInsensitiveContains($0)
        }
        guard installs else { return nil }
        let id = "rp_" + nextHex(16)
        let now = clock.now
        sessionsRemote.prompts.append(
            RemotePrompt(
                id: id, commandID: command.id, sessionID: command.sessionID, machine: command.machine, kind: .permission,
                tool: "Shell", summary: words("Commande shell depuis l’app"), detail: text, createdAt: now,
                expiresAt: now.addingTimeInterval(30 * 60),
                risk: RemoteRisk(level: .high, reasons: ["changes node_modules/.venv shared with your main checkout"]),
                defaultDecision: .deny, sessionRules: []))
        return id
    }

    /// A shell command ends with its exit, its command and output joining the transcript; one
    /// denied or unanswered at its second confirmation ends canceled without running.
    private mutating func finishShell(_ index: Int, after prompt: RemotePrompt?) {
        let command = sessionsRemote.commands[index]
        let text = command.text ?? ""
        switch (prompt?.state, prompt?.decision) {
        case (nil, _), (.answered, .allow):
            break
        default:
            finishRemote(index, as: .canceled)
            return
        }
        let timeout = command.timeoutSeconds ?? RemoteShell.defaultTimeout
        let (state, detail, output, ok): (RemoteCommandState, String, String, Bool) =
            if text.contains("sleep") {
                (.failed, "stopped after \(timeout) s", "", false)
            } else if text.contains("false") || text.contains("exit 1") {
                (.failed, "exit 1 in 1 s", "", false)
            } else if text.contains("git status") {
                (.done, "exit 0 in 1 s", " M src/cart.ts", true)
            } else {
                (.done, "exit 0 in 1 s", "ok", true)
            }
        sessionsRemote.replies[command.sessionID, default: []] += [
            MockTranscriptLine(role: "user", kind: "shell", text: text),
            MockTranscriptLine(role: "user", kind: "shell_output", text: output, ok: ok),
        ]
        sessionsRemote.commands[index].detail = detail
        finishRemote(index, as: state)
        if let session = sessions.firstIndex(where: { $0.id == command.sessionID }) {
            sessions[session].lastAt = clock.now
        }
    }

    private mutating func reply(to command: RemoteCommand, after prompt: RemotePrompt?) {
        var lines = sessionsRemote.replies[command.sessionID] ?? []
        if let text = sessionsRemote.commands.first(where: { $0.id == command.id })?.text {
            lines.append(MockTranscriptLine(role: "user", kind: "prompt", text: text, at: clock.now))
        }
        let answer: String =
            switch (prompt?.state, prompt?.decision) {
            case (nil, _), (.answered, .allow): words("C’est fait : les tests passent.")
            case (.answered, .deny): words("D’accord, je n’ai rien lancé.")
            default: words("Pas de réponse : je n’ai rien lancé.")
            }
        lines.append(MockTranscriptLine(role: "assistant", kind: "text", text: answer, at: clock.now))
        addActivity(.text, for: command.id, key: "msg_\(command.id):0", text: answer)
        addActivity(.turnEnd, for: command.id)
        sessionsRemote.replies[command.sessionID] = lines
        if let index = sessions.firstIndex(where: { $0.id == command.sessionID }) {
            sessions[index].lastAt = clock.now
            sessions[index].open = true
        }
    }
}
