import Foundation
import HubCore

/// What only this device knows (ARCHITECTURE §5, `local.json`): a workout in progress, the
/// ingredients ticked and the step reached in a recipe, the kitchen timers, and efforts rated
/// after a log was saved that still have to reach the server. The PWA's keys map here:
/// `run:<guideId>`, `check:<guideId>`, `cook:<guideId>`, `timers`.
public struct LocalSnapshot: Codable, Sendable, Hashable {
    /// Recipe progress: the step on screen.
    public struct Cooking: Codable, Sendable, Hashable {
        public var step: Int
        public var updated: Date

        public init(step: Int, updated: Date) {
            self.step = step
            self.updated = updated
        }
    }

    /// An effort rated from the Bilan's "À noter" queue, waiting for its log's `PUT`.
    public struct PendingEffort: Codable, Sendable, Hashable {
        public var logID: String
        public var exercise: ExerciseRef
        public var round: Int
        public var rpe: Int?
        public var note: String

        public init(logID: String, exercise: ExerciseRef, round: Int, rpe: Int?, note: String = "") {
            self.logID = logID
            self.exercise = exercise
            self.round = round
            self.rpe = rpe
            self.note = note
        }

        enum CodingKeys: String, CodingKey {
            case exercise, round, rpe, note
            case logID = "log_id"
        }
    }

    public var runs: [String: RunState]
    /// Ticked ingredients, by their index in the guide.
    public var checks: [String: Set<Int>]
    public var cooking: [String: Cooking]
    public var timers: TimerBoard
    public var pendingEfforts: [PendingEffort]
    /// What was typed to a session and not sent, by session id (DESIGN §6.7).
    public var sessionDrafts: [String: String]
    /// The last messages sent from this device to each session, newest first (`ComposerAids`): to
    /// recall one in the composer. Never a `!` shell command.
    public var promptHistory: [String: PromptHistory]

    /// One session's recalled messages, and when one was last added (the oldest sessions go first).
    public struct PromptHistory: Codable, Sendable, Hashable {
        public var prompts: [String]
        public var updated: Date

        public init(prompts: [String], updated: Date) {
            self.prompts = prompts
            self.updated = updated
        }
    }

    public init(
        runs: [String: RunState] = [:], checks: [String: Set<Int>] = [:], cooking: [String: Cooking] = [:],
        timers: TimerBoard = TimerBoard(), pendingEfforts: [PendingEffort] = [], sessionDrafts: [String: String] = [:],
        promptHistory: [String: PromptHistory] = [:]
    ) {
        self.promptHistory = promptHistory
        self.runs = runs
        self.checks = checks
        self.cooking = cooking
        self.timers = timers
        self.pendingEfforts = pendingEfforts
        self.sessionDrafts = sessionDrafts
    }

    enum CodingKeys: String, CodingKey {
        case runs, checks, cooking, timers
        case pendingEfforts = "pending_efforts"
        case sessionDrafts = "session_drafts"
        case promptHistory = "prompt_history"
    }

    /// Each part is read on its own: one that no longer decodes is lost, not the whole file.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        runs = (try? c.decodeIfPresent([String: RunState].self, forKey: .runs)) ?? [:]
        checks = (try? c.decodeIfPresent([String: Set<Int>].self, forKey: .checks)) ?? [:]
        cooking = (try? c.decodeIfPresent([String: Cooking].self, forKey: .cooking)) ?? [:]
        timers = (try? c.decodeIfPresent(TimerBoard.self, forKey: .timers)) ?? TimerBoard()
        pendingEfforts = (try? c.decodeIfPresent([PendingEffort].self, forKey: .pendingEfforts)) ?? []
        sessionDrafts = (try? c.decodeIfPresent([String: String].self, forKey: .sessionDrafts)) ?? [:]
        promptHistory = (try? c.decodeIfPresent([String: PromptHistory].self, forKey: .promptHistory)) ?? [:]
    }
}

/// Reads and writes `local.json`. A run older than `RunState.lifetime` (6 hours) is not given back.
/// A Live Activity or widget button may change the file from another process; every read
/// notices it, every change starts from what is on disk, and `updates()` publishes it as soon
/// as the Darwin notification of that write arrives (`SharedFileObserver`). A suspended app
/// misses the notification: it reads `value` again when its scene becomes active and after an
/// intent ran.
///
/// A file that exists but cannot be read now (before the first unlock) is never taken for an
/// empty one: reads keep the value read last, and changes throw `SharedStateError.unreadable`
/// instead of writing over it.
public actor LocalState {
    private let file: SharedFile
    private let observer: SharedFileObserver
    private var stored: LocalSnapshot
    private var stamp: SharedFile.Stamp?
    private var watchers: [UUID: AsyncStream<LocalSnapshot>.Continuation] = [:]

    public init(location: StorageLocation) {
        file = SharedFile(url: location.localState, in: location)
        observer = SharedFileObserver(name: file.notification)
        let now = file.stamp
        let read = file.read()
        if file.isUnreadable(read) {
            stored = LocalSnapshot()
        } else {
            stamp = now
            stored = Self.decode(read)
        }
        observer.start { [weak self] in
            Task { await self?.reloadIfChanged() }
        }
    }

    public var value: LocalSnapshot {
        reloadIfChanged()
        return stored
    }

    /// The local state now, then after every change, another process's included: a workout
    /// paused or stopped from its Live Activity, a timer cancelled from a widget.
    public func updates() -> AsyncStream<LocalSnapshot> {
        let (stream, continuation) = AsyncStream.makeStream(of: LocalSnapshot.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        watchers[id] = continuation
        continuation.yield(value)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.stopWatching(id) }
        }
        return stream
    }

    private func stopWatching(_ id: UUID) {
        watchers[id] = nil
    }

    private func reloadIfChanged() {
        let now = file.stamp
        guard now != stamp else { return }
        let read = file.read()
        guard !file.isUnreadable(read) else { return }
        stamp = now
        let reread = Self.decode(read)
        guard reread != stored else { return }
        stored = reread
        notify()
    }

    private func notify() {
        for watcher in watchers.values { watcher.yield(stored) }
    }

    public func run(for guideID: String, at now: Date = Date()) -> RunState? {
        guard let run = value.runs[guideID], run.isResumable(at: now) else { return nil }
        return run
    }

    /// Replaces the run. A change made from what is on screen goes through `updateRun`, so a
    /// pause sent from the Live Activity meanwhile is not undone.
    public func saveRun(_ run: RunState?, for guideID: String) throws {
        try update { $0.runs[guideID] = run }
    }

    /// Changes the run as it is on disk now, another process's last write included. Returns
    /// the run left in the file.
    @discardableResult
    public func updateRun(for guideID: String, _ change: (inout RunState?) -> Void) throws -> RunState? {
        try update { change(&$0.runs[guideID]) }.runs[guideID]
    }

    public func checks(for guideID: String) -> Set<Int> {
        value.checks[guideID] ?? []
    }

    public func saveChecks(_ checks: Set<Int>, for guideID: String) throws {
        try update { $0.checks[guideID] = checks.isEmpty ? nil : checks }
    }

    public func cooking(for guideID: String) -> LocalSnapshot.Cooking? {
        value.cooking[guideID]
    }

    public func saveCooking(_ cooking: LocalSnapshot.Cooking?, for guideID: String) throws {
        try update { $0.cooking[guideID] = cooking }
    }

    public var timers: TimerBoard { value.timers }

    /// Replaces the board. A change to one timer goes through `updateTimers`, so a timer
    /// cancelled from a widget meanwhile does not come back.
    public func saveTimers(_ board: TimerBoard) throws {
        try update { $0.timers = board }
    }

    /// Changes the board as it is on disk now, another process's last write included. Returns
    /// the board left in the file.
    @discardableResult
    public func updateTimers(_ change: (inout TimerBoard) -> Void) throws -> TimerBoard {
        try update { change(&$0.timers) }.timers
    }

    public func queueEffort(_ effort: LocalSnapshot.PendingEffort) throws {
        try update { state in
            state.pendingEfforts.removeAll {
                $0.logID == effort.logID && $0.exercise == effort.exercise && $0.round == effort.round
            }
            state.pendingEfforts.append(effort)
        }
    }

    public func pendingEfforts(for logID: String) -> [LocalSnapshot.PendingEffort] {
        value.pendingEfforts.filter { $0.logID == logID }
    }

    public func clearEfforts(for logID: String) throws {
        try update { $0.pendingEfforts.removeAll { $0.logID == logID } }
    }

    public func sessionDraft(for sessionID: String) -> String? {
        value.sessionDrafts[sessionID]
    }

    /// Keeps what was typed to a session; nothing typed removes it.
    public func saveSessionDraft(_ text: String, for sessionID: String) throws {
        let kept = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        guard value.sessionDrafts[sessionID] != kept else { return }
        try update { $0.sessionDrafts[sessionID] = kept }
    }

    /// The last messages sent to a session from this device, newest first.
    public func promptHistory(for sessionID: String) -> [String] {
        value.promptHistory[sessionID]?.prompts ?? []
    }

    /// Remembers one more message sent to a session (`ComposerAids.remembered`): twenty per
    /// session, thirty sessions, the least recently written dropped first.
    public func rememberPrompt(_ prompt: String, for sessionID: String, at now: Date = Date()) throws {
        let current = value.promptHistory[sessionID]?.prompts ?? []
        let next = ComposerAids.remembered(current, adding: prompt)
        guard next != current else { return }
        try update { state in
            state.promptHistory[sessionID] = LocalSnapshot.PromptHistory(prompts: next, updated: now)
            if state.promptHistory.count > ComposerAids.historySessions {
                let oldest = state.promptHistory.sorted { $0.value.updated < $1.value.updated }
                    .prefix(state.promptHistory.count - ComposerAids.historySessions)
                for (id, _) in oldest { state.promptHistory[id] = nil }
            }
        }
    }

    /// Forgets the messages recalled for a session (it was deleted).
    public func forgetPromptHistory(for sessionID: String) throws {
        guard value.promptHistory[sessionID] != nil else { return }
        try update { $0.promptHistory[sessionID] = nil }
    }

    /// Drops the runs past their 6 hours, so the file does not grow with every workout.
    public func prune(at now: Date = Date()) throws {
        try update { $0.runs = $0.runs.filter { $0.value.isResumable(at: now) } }
    }

    /// Unpairing.
    public func removeAll() {
        stamp = (try? file.update { _ in nil }) ?? file.stamp
        guard stored != LocalSnapshot() else { return }
        stored = LocalSnapshot()
        notify()
    }

    @discardableResult
    private func update(_ change: (inout LocalSnapshot) -> Void) throws -> LocalSnapshot {
        var next = LocalSnapshot()
        let file = file
        let written = try file.update { data in
            if file.isUnreadable(data) { throw SharedStateError.unreadable }
            let current = Self.decode(data)
            next = current
            change(&next)
            return next == current ? data : try HubJSON.encoder().encode(next)
        }
        stamp = written
        if next != stored {
            stored = next
            notify()
        }
        return next
    }

    private static func decode(_ data: Data?) -> LocalSnapshot {
        data.flatMap { try? HubJSON.decoder().decode(LocalSnapshot.self, from: $0) } ?? LocalSnapshot()
    }
}
