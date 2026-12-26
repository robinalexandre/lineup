import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// Talking to a Claude Code session from the app (API §8.4, DESIGN §6.7): the computers'
/// switches, the messages sent to a session and their states, the prompts waiting for the user,
/// and the rights a run had. Nothing is cached: a computer's state and a prompt are only worth
/// what the hub says now. On a hub without `sessions_remote` every read answers `404` and the
/// store says `isAbsent`, which hides all of it.
@Observable @MainActor
final class SessionsRemoteStore {
    private(set) var overview: RemoteOverview?
    private(set) var overviewError: APIError?
    /// Every prompt waiting for the user, newest first: the badge on Sessions.
    private(set) var pending: [RemotePrompt] = []
    private(set) var commands: [String: [RemoteCommand]] = [:]
    private(set) var rights: [String: Loadable<SessionRightsReport>] = [:]
    /// The hub answered `404` on the overview or the prompts: not on this server.
    private(set) var isAbsent = false
    /// Machines whose switch is being changed, so the toggle shows the change at once.
    private(set) var switching: Set<String> = []
    /// What each session's run from the app is doing, as the long poll last read it.
    private(set) var activity: [String: RemoteActivityFeed] = [:]
    /// The hub answered the live activity: it is recent enough for images and "send now" too.
    private(set) var hasLive = false
    /// The hub answered `404` on the live activity: an older one, without it.
    private(set) var isLiveAbsent = false
    /// The messages waiting in the outbox, every session's, read from the queue itself: still
    /// there after the app was closed and opened again.
    private(set) var queued: [QueuedSessionMessage] = []
    private var answerProblems: [String: String] = [:]
    /// Text picked in a transcript ("Citer dans le message") that waits to go into that session's
    /// composer, which takes it as soon as it shows (#570). Never sent anywhere.
    private(set) var quotes: [String: String] = [:]
    /// The commands saved per repo for the `!` mode, as the hub last said (§8.4 "Quick commands").
    private(set) var quickCommands = QuickCommandsPage()
    /// Each repo's prompt template for issue starts, as the hub last said.
    private(set) var issueTemplates = IssueTemplatesPage()
    /// The shell commands sent from this device, by command id, as typed.
    private var shellTexts: [String: String] = [:]
    /// Messages shown before the hub's answer: in flight, or waiting in the outbox under the
    /// entry named here. The poll keeps them until the hub's list holds the message.
    @ObservationIgnored private var sending: Set<String> = []
    @ObservationIgnored private var waiting: [String: String] = [:]

    private let repository: Repository
    /// Whether the paired hub may serve it (`/about` lists it, or does not list its features).
    @ObservationIgnored var isOffered: @MainActor () -> Bool = { true }
    /// Told when a read finds the routes missing, so the capabilities hide the feature.
    @ObservationIgnored var onAbsent: (@MainActor () -> Void)?

    /// The live model's, for the action builders that hold no model (a row's menu).
    static weak var current: SessionsRemoteStore?

    init(repository: Repository) {
        self.repository = repository
    }

    /// Shown at all: offered and not found missing.
    var isAvailable: Bool { isOffered() && !isAbsent }

    /// A session's computer can take a message now, open or not: a closed session is resumed.
    /// One asleep or away gets it at its next poll.
    func canDrive(_ session: SessionSummary?) -> Bool {
        guard isAvailable, let session else { return false }
        return overview?.machine(session.machine)?.ready == true
    }

    func machine(_ name: String) -> RemoteMachine? { overview?.machine(name) }

    func pending(for sessionID: String) -> [RemotePrompt] {
        pending.filter { $0.sessionID == sessionID }.sorted { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
    }

    func commands(for sessionID: String) -> [RemoteCommand] { commands[sessionID] ?? [] }

    /// The session's messages waiting in the outbox, oldest first.
    func queued(for sessionID: String) -> [QueuedSessionMessage] {
        queued.filter { $0.send.sessionID == sessionID }
    }

    /// Whether the message shown under this id is one of those waiting in the outbox: the list
    /// shows it as such, with its own actions.
    func isQueued(shownID: String) -> Bool { queued.contains { $0.shownID == shownID } }

    func rights(for sessionID: String) -> Loadable<SessionRightsReport> { rights[sessionID] ?? .empty }

    func activity(for sessionID: String) -> RemoteActivityFeed { activity[sessionID] ?? RemoteActivityFeed() }

    /// Images and "send now" reach Claude: the hub serves them (it answered the live activity,
    /// which came with them) and the session's computer runs a runner that reads them.
    func takesImagesAndSendNow(_ session: SessionSummary?) -> Bool {
        guard hasLive, let session else { return false }
        return overview?.machine(session.machine)?.takesImagesAndSendNow == true
    }

    /// A turn of the session runs now: "send now" would interrupt it.
    func isRunning(_ sessionID: String) -> Bool {
        commands(for: sessionID).contains { $0.state == .running }
    }

    /// The session's state in the shared vocabulary, with the prompts and messages known here.
    func workStatus(of session: SessionSummary) -> WorkStatus {
        session.workStatus(
            waitingPrompts: pending.count { $0.sessionID == session.id && $0.state == .pending },
            commandRunning: isRunning(session.id))
    }

    // MARK: Reads

    func refreshOverview() async {
        guard isOffered() else { return }
        do throws(APIError) {
            overview = try await repository.client.send(Routes.SessionsRemote.overview())
            overviewError = nil
            isAbsent = false
        } catch {
            if !absent(error) { overviewError = error }
        }
    }

    /// The prompts waiting for the user, on every computer: the badge.
    func refreshPending() async {
        guard isOffered(), !isAbsent else { return }
        do throws(APIError) {
            pending = try await repository.client.send(Routes.SessionsRemote.prompts(state: .pending)).prompts
        } catch {
            _ = absent(error)
        }
    }

    /// Keeps `queued` as the outbox is, from the first read to the end of the caller's task.
    func followQueue() async {
        for await _ in await repository.stores.outbox.updates() {
            if Task.isCancelled { return }
            queued = await repository.stores.outbox.sessionMessages()
        }
    }

    /// A session shown: its messages and its prompts.
    func refresh(session id: String) async {
        queued = await repository.stores.outbox.sessionMessages()
        guard isOffered(), !isAbsent else { return }
        async let commandsRead = try? repository.client.send(Routes.SessionsRemote.commands(sessionID: id, limit: 20))
        async let promptsRead = try? repository.client.send(Routes.SessionsRemote.prompts(state: .pending, sessionID: id))
        let (found, prompts) = await (commandsRead, promptsRead)
        if let found {
            var stillShown: Set<String> = []
            for command in commands(for: id) where command.isShownOnly {
                if sending.contains(command.id) {
                    stillShown.insert(command.id)
                } else if let entry = waiting[command.id], await repository.stores.outbox.entry(id: entry) != nil {
                    stillShown.insert(command.id)
                } else {
                    waiting[command.id] = nil
                }
            }
            commands[id] = commands(for: id).filter { stillShown.contains($0.id) } + found.commands
        }
        if let prompts { replacePending(prompts.prompts, of: id) }
    }

    /// Follows the session's live activity while its screen is shown: a long poll by `seq`,
    /// ended by the caller's task being cancelled. Stops for good on a hub without it (`404`).
    /// `onTurnEnd` runs when a turn ends, so the transcript reads its tail at once.
    func followActivity(session id: String, onTurnEnd: @MainActor () async -> Void = {}) async {
        var wait = 0
        while !Task.isCancelled, isOffered(), !isAbsent, !isLiveAbsent {
            let started = Date()
            var feed = activity(for: id)
            do throws(APIError) {
                let page = try await repository.client.send(Routes.SessionsRemote.activity(sessionID: id, after: feed.last, wait: wait))
                guard !Task.isCancelled else { return }
                hasLive = true
                let ended = page.items.contains { $0.kind == .turnEnd }
                feed.apply(page)
                activity[id] = feed
                if ended { await onTurnEnd() }
                wait = Self.activityWait
                // A hub that answers at once with nothing (the demo's) is read about once a second.
                if page.items.isEmpty, Date().timeIntervalSince(started) < 1 { try? await Task.sleep(for: .seconds(1)) }
            } catch {
                if Task.isCancelled { return }
                if case .cancelled = error { return }
                if error.isNotOnThisServer {
                    isLiveAbsent = true
                    hasLive = false
                    return
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// The seconds a read of the activity waits on the hub for news.
    static let activityWait = 25

    func refreshRights(_ sessionID: String) async {
        do throws(APIError) {
            let report = try await repository.client.send(Routes.Sessions.rights(sessionID))
            rights[sessionID] = .fresh(report, at: repository.now())
        } catch {
            rights[sessionID] = .failed(error, lastValue: rights(for: sessionID).value)
        }
    }

    // MARK: Writes

    /// Turns the app's switch for a computer on: a security setting the hub checks against this
    /// app's pairing, so it waits for the answer; the overview follows it.
    func setEnabled(_ machine: String, _ enabled: Bool) async throws(APIError) {
        guard enabled else {
            if case .rolledBack(let error) = await turnOff(machine) { throw error }
            return
        }
        switching.insert(machine)
        defer { switching.remove(machine) }
        put(try await repository.client.send(Routes.SessionsRemote.setMachine(machine, enabled: true)).machine)
    }

    /// Turning a computer off shows at once (DESIGN §4.5); a refusal turns it back on. It never
    /// waits in the outbox: messages would reach that computer meanwhile.
    private func turnOff(_ machine: String) async -> OptimisticOutcome<RemoteMachineAnswer> {
        let before = overview?.machine(machine)
        return await repository.mutate(
            machine, Routes.SessionsRemote.setMachine(machine, enabled: false), queues: false, reports: false,
            apply: {
                guard var off = before else { return }
                off.enabled = false
                put(off)
            },
            rollback: { if let before { put(before) } },
            settle: { put($0.machine) })
    }

    private func put(_ answer: RemoteMachine) {
        var copy = overview ?? RemoteOverview()
        if let index = copy.machines.firstIndex(where: { $0.machine == answer.machine }) {
            copy.machines[index] = answer
        } else {
            copy.machines.append(answer)
        }
        overview = copy
    }

    /// A message shows under the transcript at once, queued, and the hub's copy replaces it. It
    /// carries its idempotency key, so a write that waits in the outbox reaches the session once.
    /// Refused, it leaves the list; the composer gets its text back and says why (`reports`
    /// stays off: the failure shows where the text was typed).
    func send(_ message: RemoteSend, key: String, machine: String, label: String) async -> OptimisticOutcome<RemoteCommandAnswer> {
        let shown = RemoteCommand.shown(message, machine: machine, key: key, at: repository.now())
        let sessionID = message.sessionID
        sending.insert(shown.id)
        defer { sending.remove(shown.id) }
        return await repository.mutate(
            label, Routes.SessionsRemote.send(message).idempotencyKey(key), reports: false,
            apply: { commands[sessionID] = commands(for: sessionID).upserting(shown) },
            rollback: { commands[sessionID] = commands(for: sessionID).filter { $0.id != shown.id } },
            settle: { commands[sessionID] = commands(for: sessionID).upserting($0.command, replacing: shown.id) },
            queued: { waiting[shown.id] = $0.id })
    }

    /// A queued message dropped before it went: it leaves the outbox and the list. Nothing was
    /// sent, so nothing is canceled on the hub.
    func dropQueued(_ message: QueuedSessionMessage) async {
        try? await repository.stores.outbox.abandon(message.id)
        forget(message)
    }

    /// A queued message taken back to be edited: it leaves the outbox and the list, and the
    /// composer gets what was written. The edited message goes with a key of its own.
    func takeBack(_ message: QueuedSessionMessage) async -> RemoteSend {
        await dropQueued(message)
        return message.send
    }

    /// "Tout envoyer": the whole queue goes now, in order, without waiting for the next network
    /// change; the session's messages are read again after. A refusal stays on its message.
    /// False when the queue could not be emptied for want of a network or a pairing.
    @discardableResult
    func sendQueuedNow(session id: String) async -> Bool {
        let result = await repository.stores.outbox.drain(using: repository.client)
        await refresh(session: id)
        return result.stoppedBy == nil
    }

    /// What was typed to the session and not sent, kept on this device.
    func draft(for sessionID: String) async -> String? {
        await repository.stores.local.sessionDraft(for: sessionID)
    }

    func saveDraft(_ text: String, for sessionID: String) async {
        try? await repository.stores.local.saveSessionDraft(text, for: sessionID)
    }

    private func forget(_ message: QueuedSessionMessage) {
        queued.removeAll { $0.id == message.id }
        waiting[message.shownID] = nil
        let sessionID = message.send.sessionID
        commands[sessionID] = commands(for: sessionID).filter { $0.id != message.shownID }
    }

    /// A message in a mode that approves everything by itself, confirmed by the user for this message
    /// alone: sent at once and shown once the hub answered, never put in the outbox (it must not run
    /// later, by surprise). Refused or offline, it throws and the composer keeps the text; the same key
    /// sends it once, whatever the number of tries after a lost connection.
    func sendConfirmed(_ message: RemoteSend, key: String) async throws(APIError) -> RemoteCommand {
        let command = try await repository.client.send(Routes.SessionsRemote.send(message).idempotencyKey(key)).command
        remember(command)
        return command
    }

    /// A shell command the user typed and confirmed: sent at once and only then shown, never put
    /// in the outbox (a command must not run later, by surprise). Refused or offline, it throws
    /// and the composer keeps the command with why. The same key sends it once, whatever the
    /// number of tries.
    func runShell(_ shell: RemoteShell, key: String) async throws(APIError) -> RemoteCommand {
        let command = try await repository.client.send(Routes.SessionsRemote.shell(shell).idempotencyKey(key)).command
        shellTexts[command.id] = shell.command
        remember(command)
        return command
    }

    /// What a shell command sent from this device ran: the hub drops a command's text once it
    /// ended, the sent list still names it. Kept in memory only.
    func shellText(of command: RemoteCommand) -> String? {
        command.text ?? shellTexts[command.id]
    }

    // MARK: Terminals (hub-api.md §8.22)

    /// Opens a terminal in the session's folder; only called once the user confirmed. Nothing here
    /// is kept, queued or cached: a key typed must never run later.
    func openTerminal(sessionID: String, cols: Int, rows: Int, key: String) async throws(APIError) -> RemoteTerminal {
        try await repository.client.send(
            Routes.SessionTerminals.open(TerminalOpen(sessionID: sessionID, cols: cols, rows: rows), idempotencyKey: key)
        ).terminal
    }

    func readTerminal(_ id: String, after: Int, wait: Int) async throws(APIError) -> TerminalOutput {
        try await repository.client.send(Routes.SessionTerminals.output(id, after: after, wait: wait))
    }

    func typeInTerminal(_ id: String, data: String) async throws(APIError) {
        _ = try await repository.client.send(Routes.SessionTerminals.input(id, data: data))
    }

    func resizeTerminal(_ id: String, cols: Int, rows: Int) async throws(APIError) {
        _ = try await repository.client.send(Routes.SessionTerminals.resize(id, cols: cols, rows: rows))
    }

    func closeTerminal(_ id: String) async throws(APIError) {
        _ = try await repository.client.send(Routes.SessionTerminals.close(id))
    }

    // MARK: Messages recalled in the composer (#570)

    /// The last messages sent from this device to the session, newest first; never a `!` command.
    func promptHistory(for sessionID: String) async -> [String] {
        await repository.stores.local.promptHistory(for: sessionID)
    }

    /// A quote for the session's composer.
    func quote(_ text: String, in sessionID: String) {
        guard !ComposerAids.quote(of: text).isEmpty else { return }
        quotes[sessionID] = text
    }

    /// The composer took it.
    func takeQuote(for sessionID: String) -> String? {
        quotes.removeValue(forKey: sessionID)
    }

    func rememberPrompt(_ text: String, for sessionID: String) async {
        try? await repository.stores.local.rememberPrompt(text, for: sessionID)
    }

    // MARK: Quick commands (hub-api.md §8.4)

    /// The repo's saved commands, in the order the user kept them.
    func quickCommands(for repo: String?) -> [QuickCommand] {
        repo.map { quickCommands.commands(for: $0) } ?? []
    }

    /// A failed read keeps the list as it was: the chips are a convenience, never a blocker.
    func refreshQuickCommands() async {
        guard isOffered(), !isAbsent else { return }
        if let page = try? await repository.client.send(Routes.SessionsRemote.quickCommands()) {
            quickCommands = page
        }
    }

    // MARK: Issue templates (hub-api.md §8.4 "Starting from an issue")

    /// The repo's own prompt template for issue starts; empty means the hub's default.
    func issueTemplate(for repo: String?) -> String {
        repo.map { issueTemplates.template(for: $0) } ?? ""
    }

    func refreshIssueTemplates() async {
        guard isOffered(), !isAbsent else { return }
        if let page = try? await repository.client.send(Routes.SessionsRemote.issueTemplates()) {
            issueTemplates = page
        }
    }

    /// Replaces the repo's template; an empty one goes back to the default. Needs a trusted app.
    func saveIssueTemplate(repo: String, _ template: String) async throws(APIError) {
        let answer = try await repository.client.send(
            Routes.SessionsRemote.saveIssueTemplate(IssueTemplateSave(repo: repo, template: template)))
        var page = issueTemplates
        page.repos.removeAll { $0.repo == answer.repo }
        if !answer.template.isEmpty {
            page.repos.append(IssueTemplatesPage.Repo(repo: answer.repo, template: answer.template))
            page.repos.sort { $0.repo < $1.repo }
        }
        issueTemplates = page
    }

    /// Replaces the repo's whole list; an empty one forgets the repo. Needs a trusted app.
    func saveQuickCommands(repo: String, _ commands: [QuickCommand]) async throws(APIError) {
        let answer = try await repository.client.send(
            Routes.SessionsRemote.saveQuickCommands(QuickCommandsSave(repo: repo, commands: commands)))
        var page = quickCommands
        page.repos.removeAll { $0.repo == answer.repo }
        if !answer.commands.isEmpty {
            page.repos.append(RepoQuickCommands(repo: answer.repo, commands: answer.commands))
            page.repos.sort { $0.repo < $1.repo }
        }
        quickCommands = page
    }

    func start(_ session: RemoteStart, key: String) async throws(APIError) -> RemoteCommand {
        let command = try await repository.client.send(Routes.SessionsRemote.start(session).idempotencyKey(key)).command
        remember(command)
        return command
    }

    // MARK: Races (§8.10)

    /// The latest races, newest first, without their files: the Sessions screen's entry.
    private(set) var races: [Race] = []
    /// Each race opened, with its runs' files, as the hub last said.
    private(set) var raceDetails: [String: Race] = [:]

    func startRace(_ race: RaceStart, key: String) async throws(APIError) -> Race {
        let started = try await repository.client.send(Routes.SessionsRemote.startRace(race).idempotencyKey(key)).race
        raceDetails[started.id] = started
        races.removeAll { $0.id == started.id }
        races.insert(started, at: 0)
        return started
    }

    /// Quiet on failure: an older hub (`404`) or a hub out of reach leaves the list as it was.
    func refreshRaces(offered: Bool) async {
        guard offered, isAvailable else { return }
        if let page = try? await repository.client.send(Routes.SessionsRemote.races()) { races = page.races }
    }

    func refreshRace(_ id: String) async throws(APIError) {
        raceDetails[id] = try await repository.client.send(Routes.SessionsRemote.race(id)).race
    }

    /// The run kept, the others stopped by the hub; nothing is merged or pushed.
    func keep(_ race: Race, run: RaceRun) async throws(APIError) {
        let kept = try await repository.client.send(Routes.SessionsRemote.keepRaceRun(race.id, sessionID: run.sessionID)).race
        raceDetails[kept.id] = kept
        if let index = races.firstIndex(where: { $0.id == kept.id }) { races[index].kept = kept.kept }
    }

    /// Canceling shows at once: a queued message canceled, a running one stopping. A cancel is
    /// the same on a repeat, so it may wait in the outbox. A message already finished is read
    /// again instead of being put back.
    func cancel(_ command: RemoteCommand, label: String) async {
        guard !command.isShownOnly else { return }
        let sessionID = command.sessionID
        let outcome = await repository.mutate(
            label, Routes.SessionsRemote.cancel(command.id),
            apply: { commands[sessionID] = commands(for: sessionID).upserting(command.cancelling(at: repository.now())) },
            rollback: { commands[sessionID] = commands(for: sessionID).upserting(command) },
            settle: { remember($0.command) },
            reason: { $0.sessionRemoteRefusal == nil ? nil : SessionsRemoteCopy.message(for: $0) })
        if case .rolledBack(let error) = outcome, error.sessionRemoteRefusal == .finished { await refresh(session: sessionID) }
    }

    /// A queue control (hub-api.md §8.17: edit, move, merge, Retry, Discard, Stop a task): sent at
    /// once and never kept in the outbox, since the queue may have moved by the time a replay lands.
    /// The session is read again either way; a refusal comes back in words, `nil` when it went through.
    func control<Answer: Sendable>(_ endpoint: Endpoint<Answer>, session id: String) async -> String? {
        let problem: String?
        do {
            _ = try await repository.client.send(endpoint)
            problem = nil
        } catch {
            problem = error == .cancelled ? nil : SessionsRemoteCopy.message(for: error)
        }
        await refresh(session: id)
        return problem
    }

    /// Stops one sub-agent of a running session (hub-api.md §8.17), the words to say how it went.
    func stopTask(_ agent: SessionAgent, session id: String) async -> String {
        let task = agent.stream.hasPrefix("agent-") ? String(agent.stream.dropFirst("agent-".count)) : agent.stream
        do {
            let state = try await repository.client.send(Routes.SessionQueueRoutes.stopTask(sessionID: id, taskID: task)).stop
            await refresh(session: id)
            if state.stopped { return SessionQueueCopy.string("queue.stopped") }
            return SessionQueueCopy.string(state.pending ? "queue.stopping" : "queue.not_stopped")
        } catch {
            return SessionsRemoteCopy.message(for: error)
        }
    }

    /// The prompt leaves the list at once; a refusal puts it back with why on its card
    /// (`answerProblem`), unless it no longer waits (answered elsewhere, expired, canceled). Never
    /// queued: a prompt expires in 30 minutes and Claude waits on this answer now.
    func answer(_ prompt: RemotePrompt, _ answer: RemoteAnswer, label: String) async {
        answerProblems[prompt.id] = nil
        let outcome = await repository.mutate(
            label, Routes.SessionsRemote.answer(prompt.id, answer), queues: false, reports: false,
            apply: { pending.removeAll { $0.id == prompt.id } },
            rollback: { pending = pending.restoring(prompt) })
        guard case .rolledBack(let error) = outcome else {
            await refresh(session: prompt.sessionID)
            return
        }
        if let refusal = error.sessionRemoteRefusal, [.answered, .expired, .canceled].contains(refusal) {
            pending.removeAll { $0.id == prompt.id }
            return
        }
        if error != .cancelled { answerProblems[prompt.id] = SessionsRemoteCopy.message(for: error) }
        // The rules changed meanwhile: read the prompt again before the user decides.
        if case .invalid(let field?, _) = error, field == "scope" || field == "session_digest" {
            await refresh(session: prompt.sessionID)
        }
    }

    /// Why the last answer to a prompt was taken back, shown on its card when it comes back.
    func answerProblem(_ promptID: String) -> String? { answerProblems[promptID] }

    // MARK: Helpers

    private func remember(_ command: RemoteCommand) {
        var list = commands[command.sessionID] ?? []
        if let index = list.firstIndex(where: { $0.id == command.id }) {
            list[index] = command
        } else {
            list.insert(command, at: 0)
        }
        commands[command.sessionID] = list
    }

    private func replacePending(_ prompts: [RemotePrompt], of sessionID: String) {
        pending = (pending.filter { $0.sessionID != sessionID } + prompts)
            .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    }

    /// `404 not_found` from the hub itself: an older server. Everything of it hides.
    private func absent(_ error: APIError) -> Bool {
        guard error.isNotOnThisServer else { return false }
        isAbsent = true
        overview = nil
        pending = []
        onAbsent?()
        return true
    }
}
