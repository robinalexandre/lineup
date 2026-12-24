import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// Aujourd'hui, the hubs' counts, the badge. The quick actions of Today's rows (Fait, Lu,
/// Acquitter, Passer, Terminer, Annuler, Ne plus suivre…) take the row away at once, wait behind
/// the undo toast, then send the write the item's own resource route takes (DESIGN §4.3, §4.4).
///
/// The rows taken away are remembered by item (`kind:id`), not as a copy of the overview: every
/// value published, refreshes included, goes through the same filter, so a refresh during the
/// toast, a second clear or a scope switch never brings a cleared row back. A row stays away
/// until its write is confirmed by the refresh that follows it, or, for a write waiting in the
/// outbox, until the outbox no longer holds it.
@Observable @MainActor
final class OverviewStore {
    /// A write a row of Today can send without opening its screen.
    enum QuickAction: Hashable, Sendable {
        /// A reminder: done (for today, when it repeats).
        case reminderDone
        /// A repeating reminder: stopped for good (after its confirmation dialog).
        case reminderStop
        /// "Reporter": to `on` (`YYYY-MM-DD HH:MM`).
        case reminderSnooze(on: String)
        case reminderDelete
        /// A PR, an issue or a finished run of "Nouveautés": read. A run is read by its ack, which
        /// takes a succeeded run out of "Nouveautés".
        case markRead
        /// A failed pipeline run.
        case acknowledgeRun
        /// An assistant task: skip today's run.
        case skipTask
        case cancelTask
        case handoffDone
        case handoffCancel
        /// "Ne plus suivre" a PR or an issue.
        case unfollow
        /// "Marquer comme traité": any row of "À traiter" leaves on every device until something
        /// new happens on it (hub-api.md §5.1, `needs_you_handled`). Separate from the row's own
        /// action (a reminder's done, a prompt's answer).
        case markHandled

        /// Reading only leaves "Nouveautés"; every other write takes the row out of Today.
        var onlyMarksRead: Bool { self == .markRead }
    }

    enum WriteOutcome: Hashable, Sendable {
        case sent
        /// In the outbox: "En attente d'envoi".
        case queued
    }

    private struct Pending {
        enum Phase: Equatable {
            /// Behind the undo toast.
            case waiting
            case sending
            case queued(entryID: String)
            /// Sent; removed once a refresh started at `clearsAfter` or later has answered.
            case sent(clearsAfter: Int)
        }

        let item: AttentionItem
        let action: QuickAction
        /// It counted in "À traiter" when it was taken away.
        let wasAttention: Bool
        var phase: Phase
    }

    /// What the screens read: the server's overview with the rows taken away.
    private(set) var state: Loadable<Overview> = .empty
    private(set) var scope: Scope = .all
    /// `POST /refresh` is under way (pull to refresh, the Mac's refresh button).
    private(set) var isRefreshingSources = false

    private var loaded: Loadable<Overview> = .empty {
        didSet { republish() }
    }
    /// Keyed by row and write: a second action on a row still shown (after "Lu") waits behind
    /// its own toast and sends its own write.
    private struct PendingKey: Hashable {
        let itemID: String
        let action: QuickAction
    }

    private var pending: [PendingKey: Pending] = [:] {
        didSet { republish() }
    }
    private var refreshes = 0
    private let repository: Repository

    /// The hub serves "Needs you" (hub-api.md §5.1): the sessions' prompts and the deployments
    /// waiting join "À traiter", what was opened is read on every device, and the mutes apply.
    /// False for an older hub, which is asked for the overview as before.
    @ObservationIgnored var servesNeedsYou: @MainActor () -> Bool = { false }

    /// The hub lists terminal sessions waiting in their terminal when asked (`live=1`,
    /// `sessions_live_state`): rows shown, answered there.
    @ObservationIgnored var listsLiveSessions: @MainActor () -> Bool = { false }

    /// Rows opened here whose "seen" the hub has not confirmed yet, by row id, at the version
    /// opened: the dot stays off through a refresh that answers before the write.
    private var seenHere: [String: String] = [:] {
        didSet { republish() }
    }

    /// The mutes and sounds every device shares (§5.1), once read; a change shows at once.
    private(set) var needsYouSettings: NeedsYouSettings? {
        didSet { republish() }
    }

    init(repository: Repository) {
        self.repository = repository
    }

    /// The unread dot and the badge follow what was opened on any device.
    var readsSynced: Bool { servesNeedsYou() }

    /// The hub keeps rows marked handled (`needs_you_handled`); the mock hub does.
    @ObservationIgnored var servesNeedsYouHandled: @MainActor () -> Bool = { false }

    /// "Marquer comme traité" is offered on this row: a row of "À traiter" the hub versions. Never
    /// on one that waits for an answer, where a tick reads as an approval.
    func canMarkHandled(_ item: AttentionItem) -> Bool {
        servesNeedsYouHandled() && readsSynced && item.version != nil && !item.needsAnswer && !item.answeredElsewhere
    }

    /// A new scope never blinks to the skeleton: the previous overview stays on screen (the views
    /// filter its rows by scope) while the new scope's cache is read, and when nothing is cached
    /// an overview of Tout keeps standing in for Pro or Perso until the answer arrives.
    func refresh(scope: Scope? = nil) async {
        var current = loaded
        if let scope, scope != self.scope {
            let previous = self.scope
            self.scope = scope
            if let snapshot = await repository.cached(.overview(scope), as: Overview.self) {
                guard self.scope == scope else { return }
                loaded = .cached(snapshot.value, at: snapshot.checkedAt)
                current = loaded
            } else {
                guard self.scope == scope else { return }
                if previous != .all { loaded = .empty }
                // Another scope's overview is never kept as this one's value after a failure.
                current = .empty
            }
        }
        let asked = self.scope
        refreshes += 1
        let generation = refreshes
        await settleQueuedWrites(generation: generation)
        let endpoint = Routes.overview(space: asked, needsYou: servesNeedsYou(), live: listsLiveSessions())
        await repository.load(.overview(asked), endpoint, current: current) { [weak self] result in
            guard let self, self.scope == asked else { return }
            if case .fresh(let value, _) = result {
                self.clearConfirmed(upTo: generation)
                self.settleSeen(in: value)
            }
            self.loaded = result
            #if DEBUG
            if let shown = self.shownForCapture { self.loaded = .fresh(shown, at: HubClock.now) }
            #endif
        }
    }

    /// Asks the server to read the config repo and GitHub again, then reloads. Azure DevOps is never
    /// asked: the PC sends it (DESIGN §4.4). True when both the call and the reload answered.
    @discardableResult
    func refreshSources() async -> Bool {
        isRefreshingSources = true
        defer { isRefreshingSources = false }
        let response = try? await repository.client.send(Routes.refresh([.notes, .github]))
        await refresh()
        return response != nil && loaded.error == nil
    }

    // MARK: Quick actions

    /// Takes the row out of Today until `unhide(_:)` or the end of its write.
    @discardableResult
    func hide(_ item: AttentionItem, for action: QuickAction) -> Bool {
        guard canHide(item, for: action) else { return false }
        let wasAttention = loaded.value?.attention.contains { $0.id == item.id } ?? (item.tone == .attention)
        pending[PendingKey(itemID: item.id, action: action)] = Pending(item: item, action: action, wasAttention: wasAttention, phase: .waiting)
        return true
    }

    #if DEBUG
    /// Simulator captures only (`TodayDebug`): a fixture overview as the loaded one, kept over
    /// every later load.
    private var shownForCapture: Overview?

    func showForCapture(_ value: Overview) {
        shownForCapture = value
        loaded = .fresh(value, at: HubClock.now)
    }
    #endif

    /// False while this write of the row (any write, when `action` is nil) is already on its way.
    func canHide(_ item: AttentionItem, for action: QuickAction? = nil) -> Bool {
        !pending.contains { key, value in
            key.itemID == item.id && (action == nil || key.action == action) && value.phase != .waiting
        }
    }

    /// "Annuler" on the toast: the row comes back, nothing is sent. With no action, every write
    /// of the row still behind its toast is dropped.
    func unhide(_ item: AttentionItem, for action: QuickAction? = nil) {
        for (key, value) in pending
        where key.itemID == item.id && (action == nil || key.action == action) && value.phase == .waiting {
            pending[key] = nil
        }
    }

    func isHidden(_ item: AttentionItem) -> Bool { pending.keys.contains { $0.itemID == item.id } }

    /// Sends the write of a hidden row. A write that cannot reach the server waits in the
    /// outbox and the row stays away; any other failure brings the row back and throws.
    @discardableResult
    func send(_ action: QuickAction, for item: AttentionItem) async throws(APIError) -> WriteOutcome {
        let key = PendingKey(itemID: item.id, action: action)
        guard pending[key]?.phase == .waiting else { return .sent }
        pending[key]?.phase = .sending
        let queued: Outbox.Entry?
        do {
            queued = try await write(action, for: item)
        } catch {
            pending[key] = nil
            throw error
        }
        if let queued {
            pending[key]?.phase = .queued(entryID: queued.id)
            return .queued
        }
        pending[key]?.phase = .sent(clearsAfter: refreshes + 1)
        await refresh()
        return .sent
    }

    // MARK: "Tout marquer lu"

    /// The rows of "Nouveautés" that "Tout marquer lu" reads: PRs, issues and runs. A handoff's
    /// run keeps its own "Terminer".
    static func readsInBulk(_ item: AttentionItem) -> Bool {
        [.pr, .issue, .build].contains(item.kind)
    }

    /// Takes the rows away as read, behind one toast. Answers the rows taken: not the ones whose
    /// read is already on its way.
    @discardableResult
    func hideNews(_ items: [AttentionItem]) -> [AttentionItem] {
        let taken = items.filter { Self.readsInBulk($0) && canHide($0, for: .markRead) }
        for item in taken { hide(item, for: .markRead) }
        return taken
    }

    /// "Annuler" on the toast of "Tout marquer lu".
    func unhideNews(_ items: [AttentionItem]) {
        for item in items { unhide(item, for: .markRead) }
    }

    /// Reads the rows still waiting in one write (`POST /dev/news/read`, cut at the server's
    /// limit). Offline, it waits in the outbox with the rows away; any other failure brings
    /// every row back and throws.
    @discardableResult
    func sendNewsRead(_ items: [AttentionItem], label: String) async throws(APIError) -> WriteOutcome {
        let waiting = items.filter { pending[PendingKey(itemID: $0.id, action: .markRead)]?.phase == .waiting }
        guard !waiting.isEmpty else { return .sent }
        let keys = waiting.map { PendingKey(itemID: $0.id, action: .markRead) }
        for key in keys { pending[key]?.phase = .sending }
        let ids = { (kind: AttentionKind) in waiting.filter { $0.kind == kind }.map(\.itemID) }
        var queued: Outbox.Entry?
        do {
            for request in NewsReadRequest.batches(prs: ids(.pr), issues: ids(.issue), builds: ids(.build)) {
                queued = try await repository.send(Routes.Dev.markNewsRead(request), label: label).queuedEntry ?? queued
            }
        } catch {
            for key in keys { pending[key] = nil }
            throw error
        }
        if let queued {
            for key in keys { pending[key]?.phase = .queued(entryID: queued.id) }
            return .queued
        }
        for key in keys { pending[key]?.phase = .sent(clearsAfter: refreshes + 1) }
        await refresh()
        return .sent
    }

    // MARK: "Needs you" (hub-api.md §5.1)

    /// A row of "À traiter" opened (tapped, selected on the Mac): read here at once and on the
    /// user's other devices once the hub has it. Optimistic and queued: offline, the write waits
    /// in the outbox and the dot stays off. A row already read, or from a hub without "Needs
    /// you", sends nothing.
    func markSeen(_ item: AttentionItem) async {
        guard readsSynced, let version = item.version, item.seen == false, seenHere[item.id] != version else { return }
        let id = item.id
        _ = await repository.mutate(
            item.title, Routes.NeedsYou.seen(SeenRequest([item])), action: "needs_you.open",
            apply: { seenHere[id] = version },
            rollback: { if seenHere[id] == version { seenHere[id] = nil } })
    }

    /// Reads the shared mutes and sounds (Réglages, a row's menu). Nothing from an older hub.
    func loadNeedsYouSettings() async {
        guard readsSynced else { return }
        if let value = try? await repository.client.send(Routes.NeedsYou.settings()) { needsYouSettings = value }
    }

    /// "Couper les notifications de widgets" / "Réactiver…": optimistic, rolled back when the
    /// hub refuses or cannot be reached (a mute that waits would push meanwhile).
    func setMuted(repo: String? = nil, machine: String? = nil, _ muted: Bool) async {
        guard readsSynced else { return }
        if needsYouSettings == nil { await loadNeedsYouSettings() }
        guard let current = needsYouSettings else { return }
        var next = current
        var update = NeedsYouSettingsUpdate()
        if let repo {
            next = next.muting(repo: repo, muted)
            update.mutedRepos = next.mutedRepos
        }
        if let machine {
            next = next.muting(machine: machine, muted)
            update.mutedMachines = next.mutedMachines
        }
        let label = repo ?? machine ?? ""
        _ = await repository.mutate(
            label, Routes.NeedsYou.updateSettings(update), queues: false,
            apply: { needsYouSettings = next },
            rollback: { needsYouSettings = current },
            settle: { needsYouSettings = $0 })
    }

    /// A push category's sound (Son / Silencieux), for every device.
    func setSound(_ sound: NotificationSound, for category: PushCategory) async {
        guard let current = needsYouSettings else { return }
        var next = current
        next.sounds[category.rawValue] = sound
        _ = await repository.mutate(
            SettingsCopy.category(category), Routes.NeedsYou.updateSettings(NeedsYouSettingsUpdate(sounds: [category.rawValue: sound])),
            queues: false,
            apply: { needsYouSettings = next },
            rollback: { needsYouSettings = current },
            settle: { needsYouSettings = $0 })
    }

    // MARK: Pushes of sessions (hub-api.md §11.3)

    /// This device's rules for the pushes of sessions, once read from a hub that lists
    /// `sessions_alerts`; `nil` before, on an older hub, or while the device has no push token.
    private(set) var sessionAlerts: SessionAlertDevice?

    func loadSessionAlerts() async {
        guard let list = try? await repository.client.send(Routes.Sessions.alerts()) else { return }
        sessionAlerts = list.devices.first { $0.isMe }
    }

    /// One switch of this device's rules, optimistic and rolled back when the hub refuses or
    /// cannot be reached (a rule that waits would push meanwhile).
    func setSessionAlerts(_ update: SessionAlertsUpdate, label: String) async {
        guard let current = sessionAlerts else { return }
        var next = current
        next.rules.needsYou = update.needsYou ?? next.rules.needsYou
        next.rules.done = update.done ?? next.rules.done
        next.rules.failed = update.failed ?? next.rules.failed
        next.rules.onlyAway = update.onlyAway ?? next.rules.onlyAway
        next.rules.skipViewed = update.skipViewed ?? next.rules.skipViewed
        _ = await repository.mutate(
            label, Routes.Sessions.updateAlerts(current.id, update), queues: false,
            apply: { sessionAlerts = next },
            rollback: { sessionAlerts = current },
            settle: { answer in
                var settled = answer.device
                settled.isMe = true
                sessionAlerts = settled
            })
    }

    /// The overview answered: a row the hub now says is read, or that changed or left, needs no
    /// local stand-in any more.
    private func settleSeen(in value: Overview) {
        guard !seenHere.isEmpty else { return }
        let rows = Dictionary(value.attention.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        seenHere = seenHere.filter { id, version in
            guard let row = rows[id] else { return false }
            return row.version == version && row.seen == false
        }
    }

    /// "Relancer" a run (a host action, after its dialog): never queued, the run then shows in
    /// "En cours".
    func rerun(_ item: AttentionItem) async throws(APIError) {
        _ = try await repository.client.send(Routes.Dev.rerun(build: item.itemID))
        await refresh()
    }

    private func write(_ action: QuickAction, for item: AttentionItem) async throws(APIError) -> Outbox.Entry? {
        let id = item.itemID
        let label = item.title
        switch action {
        case .markHandled:
            return try await repository.send(Routes.NeedsYou.seen(SeenRequest([item], handled: true)), label: label).queuedEntry
        case .reminderDone:
            return try await repository.send(Routes.Reminders.done(id), label: label).queuedEntry
        case .reminderStop:
            return try await repository.send(Routes.Reminders.done(id, stop: true), label: label).queuedEntry
        case .reminderSnooze(let on):
            return try await repository.send(Routes.Reminders.snooze(id, until: on), label: label).queuedEntry
        case .reminderDelete:
            return try await repository.send(Routes.Reminders.delete(id), label: label).queuedEntry
        case .markRead where item.kind == .issue:
            return try await repository.send(Routes.Dev.markRead(issue: id), label: label).queuedEntry
        case .markRead where item.kind == .build, .acknowledgeRun:
            return try await repository.send(Routes.Dev.ack(build: id), label: label).queuedEntry
        case .markRead:
            return try await repository.send(Routes.Dev.markRead(pr: id), label: label).queuedEntry
        case .skipTask:
            return try await repository.send(Routes.Tasks.skip(id), label: label).queuedEntry
        case .cancelTask:
            return try await repository.send(Routes.Tasks.cancel(id), label: label).queuedEntry
        case .handoffDone:
            return try await repository.send(Routes.Handoffs.done(id), label: label).queuedEntry
        case .handoffCancel:
            return try await repository.send(Routes.Handoffs.cancel(id), label: label).queuedEntry
        case .unfollow where item.kind == .issue:
            return try await repository.send(Routes.Dev.dismiss(issue: id), label: label).queuedEntry
        case .unfollow:
            return try await repository.send(Routes.Dev.stopWatching(pr: id), label: label).queuedEntry
        }
    }

    /// A queued write the outbox has sent is confirmed by this refresh; one the server refused
    /// brings its row back (the outbox screen says why).
    private func settleQueuedWrites(generation: Int) async {
        let queued = pending.compactMap { key, value -> (PendingKey, String)? in
            if case .queued(let entryID) = value.phase { return (key, entryID) }
            return nil
        }
        guard !queued.isEmpty else { return }
        let entries = await repository.stores.outbox.all
        for (key, entryID) in queued {
            guard pending[key]?.phase == .queued(entryID: entryID) else { continue }
            if let entry = entries.first(where: { $0.id == entryID }) {
                if entry.isFailed { pending[key] = nil }
            } else {
                pending[key]?.phase = .sent(clearsAfter: generation)
            }
        }
    }

    private func clearConfirmed(upTo generation: Int) {
        let done = pending.filter { _, value in
            if case .sent(let clearsAfter) = value.phase { return clearsAfter <= generation }
            return false
        }
        guard !done.isEmpty else { return }
        for key in done.keys { pending[key] = nil }
    }

    // MARK: Publishing

    private func republish() {
        let pending = pending
        let scope = scope
        let seen = seenHere
        let settings = needsYouSettings
        state = loaded.map { Self.applyNeedsYou(seen: seen, settings: settings, to: Self.apply(pending, to: $0, scope: scope)) }
    }

    /// The rows opened here read at once, and the mutes changed here shown at once, until the hub
    /// says the same.
    private static func applyNeedsYou(seen: [String: String], settings: NeedsYouSettings?, to overview: Overview) -> Overview {
        guard !seen.isEmpty || settings != nil else { return overview }
        var result = overview
        var read: [Space: Int] = [:]
        result.attention = overview.attention.map { item in
            var row = item
            if row.seen == false, let version = row.version, seen[row.id] == version {
                row.seen = true
                read[row.space, default: 0] += 1
            }
            if let settings, row.version != nil {
                row.muted = settings.mutes(repo: row.repo) || settings.mutes(machine: row.machine)
            }
            return row
        }
        let all = read.values.reduce(0, +)
        result.counts.unseen = max(0, result.counts.unseen - all)
        result.counts.proUnseen = max(0, result.counts.proUnseen - (read[.pro] ?? 0))
        result.counts.persoUnseen = max(0, result.counts.persoUnseen - (read[.perso] ?? 0))
        return result
    }

    private static func apply(_ pending: [PendingKey: Pending], to overview: Overview, scope: Scope) -> Overview {
        guard !pending.isEmpty else { return overview }
        var hiddenEntries: [String: Pending] = [:]
        for (key, entry) in pending where !key.action.onlyMarksRead { hiddenEntries[key.itemID] = entry }
        let hidden = Set(hiddenEntries.keys)
        let read = Set(pending.keys.filter(\.action.onlyMarksRead).map(\.itemID))
        var result = overview
        let removed = result.attention.filter { hidden.contains($0.id) }
        result.attention.removeAll { hidden.contains($0.id) }
        result.running.removeAll { hidden.contains($0.id) }
        result.news.removeAll { hidden.contains($0.id) || read.contains($0.id) }
        result.sinceYesterday.removeAll { hidden.contains($0.id) }
        result.ready.removeAll { hidden.contains($0.id) }
        if !read.isEmpty {
            result.attention = result.attention.markingRead(read)
            result.sinceYesterday = result.sinceYesterday.markingRead(read)
            result.ready = result.ready.markingRead(read)
        }
        result.today.tasks.removeAll { hidden.contains(AttentionItem.key(.task, $0.id)) }
        result.today.remindersLater.removeAll { hidden.contains(AttentionItem.key(.reminder, $0.id)) }

        // The counts follow the rows: the ones gone from this list, plus the ones of the other
        // space a scoped overview does not list but still counts.
        var counts = result.counts
        counts.attention = max(0, counts.attention - removed.count)
        let listed = Set(overview.attention.map(\.id))
        for (key, entry) in hiddenEntries where entry.wasAttention {
            let inThisList = listed.contains(key)
            let outOfScope = !scope.contains(entry.item.space)
            guard inThisList || outOfScope else { continue }
            switch entry.item.space {
            case .pro: counts.proAttention = max(0, counts.proAttention - 1)
            case .perso: counts.persoAttention = max(0, counts.persoAttention - 1)
            }
        }
        result.counts = counts
        return result
    }
}

extension AttentionItem {
    /// The key of a row of Today: `kind:id`, as `id`.
    static func key(_ kind: AttentionKind, _ itemID: String) -> String { "\(kind.rawValue):\(itemID)" }
}

extension [AttentionItem] {
    fileprivate func markingRead(_ ids: Set<String>) -> [AttentionItem] {
        map { item in
            guard ids.contains(item.id) else { return item }
            var copy = item
            copy.unread = false
            return copy
        }
    }
}

extension Repository.WriteResult {
    fileprivate var queuedEntry: Outbox.Entry? {
        if case .queued(let entry) = self { return entry }
        return nil
    }
}
