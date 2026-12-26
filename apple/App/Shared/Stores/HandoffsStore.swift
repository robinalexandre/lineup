import Foundation
import HubAPI
import HubCore
import HubDesign
import HubStore
import Observation

/// Handoffs (DESIGN §6.6, API §6.2): the list with the closed notes of the last 60 days, one
/// note fetched alone when a link names one the list does not hold, and every write. Writes are
/// optimistic; the reversible ones wait behind the undo toast before they are sent.
@Observable @MainActor
final class HandoffsStore {
    enum Change: Hashable, Sendable {
        case done
        case cancel
        case restore
        case delete
    }

    /// What a write became once it left the device.
    enum Outcome: Sendable {
        case sent
        case queued
        case failed(APIError)
    }

    /// The optimistic change of one note, kept so undo and a failed send put it back exactly.
    struct Applied: Sendable {
        let id: String
        let previous: Handoff
        let index: Int
        let stamp: String
        /// Tells this change from a newer one on the same note made within the same minute.
        let token: UUID
    }

    /// A change the server does not hold yet: behind its undo toast, on its way, or in the
    /// outbox. Every list the server publishes gets it again on top, so a refresh in between
    /// never brings the old note back.
    private struct Overlay {
        let change: Change
        let stamp: String
        let token: UUID
        var isQueued = false
    }

    private(set) var state: Loadable<HandoffsResponse> = .empty
    /// Notes whose last write waits in the outbox: their rows say "En attente d'envoi".
    private(set) var pendingIDs: Set<String> = []
    /// Notes fetched one by one: a link to a note older than the list's 60 days.
    private(set) var loose: [String: Handoff] = [:]
    /// Notes removed on this device, so their detail says so instead of fetching them again.
    private(set) var deletedIDs: Set<String> = []
    private(set) var isRefreshing = false
    /// Notes whose "Envoyer à l’assistant" is on its way.
    private(set) var sendingToAssistant: Set<String> = []
    /// The reply being typed under each note, kept here so folding the phone or leaving the
    /// screen never loses it (DESIGN §19.5).
    var replyDrafts: [String: String] = [:]
    /// The note being edited, title and body as typed; editing ends when it is cleared.
    var editDrafts: [String: HandoffEdit] = [:]
    /// The body part each note was last read at, so folding or coming back lands on it (§19.5).
    var readingPositions: [String: String] = [:]

    private var overlays: [String: Overlay] = [:]
    /// Notes written offline, shown under a temporary id until their create leaves the outbox.
    private var localNotes: [String: Handoff] = [:]
    /// A note written offline, once sent: its temporary id and the id the server gave it.
    private var sentLocalIDs: [String: String] = [:]
    /// The `rev` each draft started from, so a save never overwrites a change it has not seen.
    private var editRevisions: [String: String] = [:]
    /// The `Idempotency-Key` of a send to the assistant whose answer was lost, reused by the next tap.
    private var assistantKeys: [String: String] = [:]
    /// The `Idempotency-Key` of a copy whose answer was lost, by note and repo.
    private var copyKeys: [String: String] = [:]
    /// A run given another repo or branch goes on under a new id: a detail open on the old
    /// one moves to it.
    private var continuedIDs: [String: String] = [:]
    /// The repos a handoff may work in (`GET /repos`): the user's GitHub ones first.
    private(set) var workRepos: [String] = []

    /// This computer's sync name (`mac`, `windows`), from `GET /devices/me`; nil on the iPhone.
    private(set) var machine: String? = UserDefaults.standard.string(forKey: HandoffsStore.machineKey)
    private var askedMachine = false
    private nonisolated static let machineKey = "handoffs.machine"

    private let repository: Repository
    private var now: Date { repository.now() }

    init(repository: Repository) {
        self.repository = repository
    }

    // MARK: Reading

    var handoffs: [Handoff] { state.value?.handoffs ?? [] }
    var repos: [String] { state.value?.repos ?? [] }

    func handoff(_ id: String) -> Handoff? {
        if let next = continuedIDs[id], next != id, let note = handoff(next) { return note }
        if let note = handoffs.first(where: { $0.id == id }) ?? loose[id] { return note }
        return sentLocalIDs[id].flatMap { sent in handoffs.first { $0.id == sent } ?? loose[sent] }
    }

    /// The name a note or a reply written here carries, as the API writes it: the computer's
    /// sync name, "iphone" on the phone. A Mac that has not learnt its name yet says "mac".
    var author: String {
        #if os(iOS)
        "iphone"
        #else
        machine ?? "mac"
        #endif
    }

    /// GitHub does not answer (`502`): the notes stay readable, and nothing is written until it
    /// does (DESIGN §10).
    var isReadOnly: Bool {
        if case .upstream = state.error { return true }
        return false
    }

    /// A note written offline whose create has not been sent: the server does not know its id.
    nonisolated static func isLocal(_ id: String) -> Bool { id.hasPrefix(localPrefix) }
    private nonisolated static let localPrefix = "local-"

    func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        await repository.load(.handoffs, Routes.Handoffs.list(includeDone: true), current: state) { self.publish($0) }
        await reloadPending()
        await learnMachine()
    }

    #if os(macOS)
    private func learnMachine() async {
        guard machine == nil, !askedMachine, state.error == nil else { return }
        askedMachine = true
        guard let me = try? await repository.client.send(Routes.Devices.me()), let name = me.device.machine, !name.isEmpty else { return }
        machine = name
        UserDefaults.standard.set(name, forKey: Self.machineKey)
    }
    #else
    private func learnMachine() async {}
    #endif

    // MARK: Editing

    /// Opens the editor on a note, remembering the `rev` the draft starts from.
    func beginEditing(_ id: String) {
        guard let note = handoff(id) else { return }
        editDrafts[id] = HandoffEdit(title: note.title, body: note.body)
        editRevisions[id] = note.rev
    }

    func endEditing(_ id: String) {
        editDrafts[id] = nil
        editRevisions[id] = nil
    }

    /// Fetches one note the list does not hold. A `404` means it is gone everywhere.
    func load(id: String) async throws(APIError) {
        let response = try await repository.client.send(Routes.Handoffs.get(id))
        replace(response.handoff)
    }

    // MARK: Reversible writes

    /// Applies `change` on screen at once and returns what undo needs, or nil when the note is
    /// not known or the change makes no sense for it.
    @discardableResult
    func apply(_ change: Change, to id: String) -> Applied? {
        guard let previous = handoff(id) else { return nil }
        switch change {
        case .done, .cancel:
            guard previous.state == .open, !Self.isLocal(id) else { return nil }
        case .restore:
            guard previous.state != .open, !Self.isLocal(id) else { return nil }
        case .delete:
            break
        }
        let applied = Applied(
            id: id, previous: previous, index: handoffs.firstIndex { $0.id == id } ?? 0, stamp: LocalStamp.string(now), token: UUID())
        show(change, on: id, stamp: applied.stamp)
        overlays[id] = Overlay(change: change, stamp: applied.stamp, token: applied.token)
        return applied
    }

    /// Undo: the note as it was, at its place.
    func revert(_ applied: Applied) {
        overlays[applied.id] = nil
        deletedIDs.remove(applied.id)
        if handoffs.contains(where: { $0.id == applied.id }) {
            update(applied.id) { $0 = applied.previous }
        } else if state.value != nil {
            mutate { $0.handoffs.insert(applied.previous, at: min(applied.index, $0.handoffs.count)) }
        } else {
            loose[applied.id] = applied.previous
        }
    }

    /// Sends a change already applied. A failure the server gave reverts it; a network failure
    /// leaves it on screen with the outbox mark.
    func commit(_ change: Change, _ applied: Applied) async -> Outcome {
        let id = applied.id
        if Self.isLocal(id) {
            await discardLocal(id)
            return .sent
        }
        let label = HandoffsCopy.outboxLabel(change, title: applied.previous.title)
        do throws(APIError) {
            let outcome: Outcome = switch change {
            case .delete: outcome(of: try await repository.send(Routes.Handoffs.delete(id), label: label), for: applied)
            case .done: outcome(of: try await repository.send(Routes.Handoffs.done(id), label: label), for: applied)
            case .cancel: outcome(of: try await repository.send(Routes.Handoffs.cancel(id), label: label), for: applied)
            case .restore: outcome(of: try await repository.send(Routes.Handoffs.restore(id), label: label), for: applied)
            }
            // A newer change on the note, made while this one was out, keeps its overlay.
            guard !isSuperseded(applied) else { return outcome }
            switch outcome {
            case .queued:
                overlays[id]?.isQueued = true
            default:
                overlays[id] = nil
                // A refresh while the request was out may have brought the note back.
                if change == .delete { show(.delete, on: id, stamp: applied.stamp) }
            }
            return outcome
        } catch {
            // Already deleted elsewhere: what was asked is true.
            if change == .delete, error == .notFound {
                pendingIDs.remove(id)
                if !isSuperseded(applied) {
                    overlays[id] = nil
                    show(.delete, on: id, stamp: applied.stamp)
                }
                return .sent
            }
            if !isSuperseded(applied) { revert(applied) }
            if error == .notFound { await refresh() }
            return .failed(error)
        }
    }

    private func isSuperseded(_ applied: Applied) -> Bool {
        overlays[applied.id].map { $0.token != applied.token } ?? false
    }

    /// The whole reversible gesture: on screen now, the undo toast, then the send when the toast
    /// goes; a failure brings the note back with "Échec de l'envoi · Réessayer".
    func perform(_ change: Change, on id: String, toasts: ToastCenter) {
        guard !isReadOnly, let applied = apply(change, to: id) else { return }
        toasts.show(ToastItem(
            HandoffsCopy.toast(change),
            symbol: HandoffsCopy.toastSymbol(change),
            symbolColor: change == .delete ? nil : .hub.statusOk,
            action: { [weak self] in self?.revert(applied) },
            onExpire: { [weak self] in
                guard let self else { return }
                Task { await self.finish(change, applied, toasts: toasts) }
            }))
    }

    private func finish(_ change: Change, _ applied: Applied, toasts: ToastCenter) async {
        switch await commit(change, applied) {
        case .sent:
            break
        case .queued:
            toasts.show(ToastItem(CommonCopy.pendingSend, symbol: "arrow.triangle.2.circlepath", duration: 3))
        case .failed(let error):
            toasts.show(NoteErrors.failureToast(error, dataFrom: state.fetchedAt) { [weak self] in
                self?.perform(change, on: applied.id, toasts: toasts)
            })
        }
    }

    // MARK: Writes sent at once

    /// Appends a reply (API §6.2). The hub holds no computer's key: it never queues the run again,
    /// and drops the signature the reply broke, so the note stays where it was, unsigned, until a
    /// computer signs it. Throws what the server refused.
    func reply(to id: String, text: String) async throws(APIError) -> Outcome {
        guard !isReadOnly else { throw .upstream(detail: "read-only") }
        let label = HandoffsCopy.string("handoffs.outbox.reply \(handoff(id)?.title ?? id)")
        switch try await repository.send(Routes.Handoffs.reply(id, text: text), label: label) {
        case .sent(let response):
            replace(response.handoff)
            replyDrafts[id] = nil
            return .sent
        case .queued:
            pendingIDs.insert(id)
            update(id) {
                $0.body = HandoffBodySegment.appendingReply(text, at: LocalStamp.string(self.now), by: self.author, to: $0.body)
                $0.signed = false
            }
            replyDrafts[id] = nil
            return .queued
        }
    }

    /// Saves an edit with the `rev` the draft started from, so a change made on a computer since
    /// then is refused even when a refresh already brought it. A `412` carries the note as it is
    /// now: it is shown beside the draft, and the next save is made against it.
    func save(_ id: String, title: String, body: String) async throws(APIError) -> Outcome {
        guard !isReadOnly else { throw .upstream(detail: "read-only") }
        let rev = editRevisions[id] ?? handoff(id)?.rev
        let label = HandoffsCopy.string("handoffs.outbox.edit \(title)")
        do throws(APIError) {
            let result = try await repository.send(Routes.Handoffs.update(id, HandoffEdit(title: title, body: body), rev: rev), label: label)
            editRevisions[id] = nil
            switch result {
            case .sent(let response):
                replace(response.handoff)
                return .sent
            case .queued:
                pendingIDs.insert(id)
                update(id) {
                    $0.title = title
                    $0.body = body
                }
                return .queued
            }
        } catch {
            if let current = error.currentItem(as: Handoff.self) {
                replace(current)
            } else if case .changedElsewhere = error {
                try? await load(id: id)
            }
            if case .changedElsewhere = error, let current = handoff(id) {
                editRevisions[id] = current.rev
            }
            throw error
        }
    }

    /// Writes a new note, unsigned and without `run` (API §6.2). Offline it shows at once with
    /// the outbox mark, read-only under a temporary id, until the create is sent.
    func create(_ new: NewHandoff, idempotencyKey: String) async throws(APIError) -> Handoff {
        guard !isReadOnly else { throw .upstream(detail: "read-only") }
        let label = HandoffsCopy.string("handoffs.outbox.new \(new.title)")
        switch try await repository.send(Routes.Handoffs.create(new, idempotencyKey: idempotencyKey), label: label) {
        case .sent(let response):
            insert(response.handoff)
            return response.handoff
        case .queued:
            let local = Handoff(
                id: Self.localPrefix + idempotencyKey, space: new.space ?? .pro, title: new.title, from: author,
                date: LocalStamp.string(now), repo: new.repo, branch: new.branch, for: new.for,
                editable: false, body: HandoffsCopy.body(of: new))
            localNotes[local.id] = local
            insert(local)
            pendingIDs.insert(local.id)
            return local
        }
    }

    // MARK: Assistant

    /// Starts a coding job on the note at once (API §6.2 "Sending to the assistant"): never through the
    /// outbox, since a job is wanted now or not at all. The key is kept until an answer comes,
    /// so a tap sent again after a lost answer is replayed instead of starting a second job.
    func sendToAssistant(_ id: String) async throws(APIError) -> HandoffAssistantResponse {
        guard !isReadOnly else { throw .upstream(detail: "read-only") }
        sendingToAssistant.insert(id)
        defer { sendingToAssistant.remove(id) }
        let key = assistantKeys[id] ?? UUID().uuidString.lowercased()
        assistantKeys[id] = key
        do throws(APIError) {
            let response = try await repository.client.send(Routes.Handoffs.sendToAssistant(id, idempotencyKey: key))
            assistantKeys[id] = nil
            replace(response.handoff)
            return response
        } catch {
            if !error.queuesWrite { assistantKeys[id] = nil }
            throw error
        }
    }

    /// Starts a coding session on the note (API §6.2): sent at once, never through the outbox,
    /// against the version shown. A `412` brings the note as it is now. `key` stays the same for
    /// the tap sent again after a lost answer.
    func startSession(_ id: String, _ start: HandoffSessionStart, key: String) async throws(APIError) -> HandoffSessionResponse {
        guard !isReadOnly else { throw .upstream(detail: "read-only") }
        do throws(APIError) {
            let response = try await repository.client.send(
                Routes.Handoffs.startSession(id, start, rev: handoff(id)?.rev, idempotencyKey: key))
            replace(response.handoff)
            return response
        } catch {
            if let current = error.currentItem(as: Handoff.self) {
                replace(current)
            } else if case .changedElsewhere = error {
                try? await load(id: id)
            }
            throw error
        }
    }

    /// The computers whose handoff runner published its key, or `nil` when the hub does not say:
    /// only those run a note by themselves.
    func handoffRunners() async -> Set<String>? {
        guard let trust = try? await repository.client.send(Routes.HandoffTrust.get()) else { return nil }
        return Set(trust.computers.filter(\.published).map(\.computer))
    }

    /// Its computer, and whether it runs there by itself now or later (API §6.2): sent at once,
    /// never through the outbox, against the version shown, so a run a computer started is
    /// never moved. A `412` brings the note as it is now.
    func launch(_ id: String, _ launch: HandoffLaunch) async throws(APIError) -> Handoff {
        guard !isReadOnly else { throw .upstream(detail: "read-only") }
        do throws(APIError) {
            let response = try await repository.client.send(Routes.Handoffs.launch(id, launch, rev: handoff(id)?.rev))
            replace(response.handoff)
            return response.handoff
        } catch {
            if let current = error.currentItem(as: Handoff.self) {
                replace(current)
            } else if case .changedElsewhere = error {
                try? await load(id: id)
            }
            throw error
        }
    }

    /// Runs a note that came back asking again with another scope, repo or branch (API §6.2
    /// "Another scope"): the hub signs it again and queues it, with the reply being typed, if
    /// any. Another repo or branch goes on under a new id, the old note closed. Sent at once,
    /// never through the outbox, against the version shown: the go answers the report read.
    func rescope(
        _ id: String, to scope: HandoffScope? = nil, repo: String? = nil, branch: String? = nil
    ) async throws(APIError) -> Handoff {
        guard !isReadOnly else { throw .upstream(detail: "read-only") }
        let words = replyDrafts[id]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rescope = HandoffRescope(scope: scope, repo: repo, branch: branch, text: words?.isEmpty == false ? words : nil)
        do throws(APIError) {
            let response = try await repository.client.send(Routes.Handoffs.rescope(id, rescope, rev: handoff(id)?.rev))
            if let old = response.replaces {
                update(old) {
                    $0.state = .done
                    $0.closed = LocalStamp.string(now)
                    $0.waitsForYou = false
                    $0.rescopable = false
                }
                insert(response.handoff)
                continuedIDs[old] = response.handoff.id
            } else {
                replace(response.handoff)
            }
            replyDrafts[id] = nil
            return response.handoff
        } catch {
            if let current = error.currentItem(as: Handoff.self) {
                replace(current)
            } else if case .changedElsewhere = error {
                try? await load(id: id)
            }
            throw error
        }
    }

    /// The note again for another repo (API §6.2 "Copies"), written at once: work that spans
    /// two repos is one note, one pull request, each. A copy whose answer was lost is asked
    /// again with the same key, so it is never written twice.
    func copy(_ id: String, to repo: String, branch: String? = nil, scope: HandoffScope? = nil) async throws(APIError) -> Handoff {
        guard !isReadOnly else { throw .upstream(detail: "read-only") }
        let slot = "\(id) \(repo)"
        let key = copyKeys[slot] ?? UUID().uuidString
        copyKeys[slot] = key
        let response = try await repository.client.send(
            Routes.Handoffs.copy(id, HandoffCopy(repo: repo, branch: branch, scope: scope), idempotencyKey: key))
        copyKeys[slot] = nil
        insert(response.handoff)
        return response.handoff
    }

    /// The user's GitHub repos and the notes' (`GET /repos`), for the pickers; the notes' alone
    /// while it has not answered.
    func loadWorkRepos() async {
        guard let response = try? await repository.client.send(Routes.Handoffs.repos()) else { return }
        workRepos = response.repos
    }

    /// The repos to choose from: `GET /repos`, else the ones the notes name.
    var repoChoices: [String] { workRepos.isEmpty ? repos : workRepos }

    /// Writes a new note now, not through the outbox: "Créer et envoyer à l’assistant" needs its id.
    func createNow(_ new: NewHandoff) async throws(APIError) -> Handoff {
        guard !isReadOnly else { throw .upstream(detail: "read-only") }
        let response = try await repository.client.send(Routes.Handoffs.create(new))
        insert(response.handoff)
        return response.handoff
    }

    // MARK: Helpers

    private func publish(_ loaded: Loadable<HandoffsResponse>) {
        state = loaded
        if state.value != nil {
            for note in localNotes.values.sorted(by: { ($0.date ?? "") < ($1.date ?? "") }) where !handoffs.contains(where: { $0.id == note.id }) {
                insert(note)
            }
        }
        for (id, overlay) in overlays {
            show(overlay.change, on: id, stamp: overlay.stamp)
        }
    }

    /// Draws `change` on the note as it is now, whatever it was before.
    private func show(_ change: Change, on id: String, stamp: String) {
        switch change {
        case .done, .cancel:
            update(id) {
                guard $0.state == .open else { return }
                $0.state = change == .done ? .done : .canceled
                $0.closed = stamp
                $0.waitsForYou = false
            }
        case .restore:
            update(id) {
                guard $0.state != .open else { return }
                $0.state = .open
                $0.closed = nil
            }
        case .delete:
            mutate { $0.handoffs.removeAll { $0.id == id } }
            loose[id] = nil
            deletedIDs.insert(id)
        }
    }

    /// Deleting a note that never left the device takes its create out of the outbox.
    private func discardLocal(_ id: String) async {
        let key = String(id.dropFirst(Self.localPrefix.count))
        let outbox = repository.stores.outbox
        for entry in await outbox.all where entry.idempotencyKey == key {
            try? await outbox.abandon(entry.id)
        }
        localNotes[id] = nil
        overlays[id] = nil
        pendingIDs.remove(id)
        show(.delete, on: id, stamp: LocalStamp.string(now))
    }

    private func outcome<Response>(of result: Repository.WriteResult<Response>, for applied: Applied) -> Outcome {
        switch result {
        case .sent(let response):
            if let response = response as? HandoffResponse, !isSuperseded(applied) { replace(response.handoff) }
            pendingIDs.remove(applied.id)
            return .sent
        case .queued:
            pendingIDs.insert(applied.id)
            return .queued
        }
    }

    private func reloadPending() async {
        let entries = await repository.stores.outbox.pending
        let keys = Set(entries.compactMap(\.idempotencyKey))
        for (id, note) in localNotes where !keys.contains(String(id.dropFirst(Self.localPrefix.count))) {
            // Sent or given up: the list holds the real note, or nothing. A detail open on the
            // temporary id moves to the real note.
            localNotes[id] = nil
            mutate { $0.handoffs.removeAll { $0.id == id } }
            let taken = Set(sentLocalIDs.values)
            if let sent = handoffs.first(where: { $0.title == note.title && $0.repo == note.repo && !taken.contains($0.id) }) {
                sentLocalIDs[id] = sent.id
            }
        }
        pendingIDs = Set(entries.compactMap { entry in
            let parts = entry.path.split(separator: "/").map(String.init)
            guard let index = parts.firstIndex(of: "handoffs"), parts.count > index + 1 else { return nil }
            return parts[index + 1].removingPercentEncoding ?? parts[index + 1]
        })
        .union(localNotes.keys)
        for (id, overlay) in overlays where overlay.isQueued && !pendingIDs.contains(id) {
            overlays[id] = nil
        }
    }

    private func replace(_ handoff: Handoff) {
        if handoffs.contains(where: { $0.id == handoff.id }) {
            update(handoff.id) { $0 = handoff }
        } else {
            loose[handoff.id] = handoff
        }
    }

    private func insert(_ handoff: Handoff) {
        if state.value == nil {
            state = .cached(HandoffsResponse(handoffs: [handoff]), at: now)
        } else {
            mutate {
                $0.handoffs.insert(handoff, at: 0)
                if let repo = handoff.repo, !$0.repos.contains(repo) { $0.repos.append(repo) }
            }
        }
    }

    private func update(_ id: String, _ change: (inout Handoff) -> Void) {
        if loose[id] != nil {
            change(&loose[id]!)
        }
        mutate { value in
            if let index = value.handoffs.firstIndex(where: { $0.id == id }) { change(&value.handoffs[index]) }
        }
    }

    private func mutate(_ change: (inout HandoffsResponse) -> Void) {
        switch state {
        case .empty:
            break
        case .cached(var value, let at):
            change(&value)
            state = .cached(value, at: at)
        case .fresh(var value, let at):
            change(&value)
            state = .fresh(value, at: at)
        case .failed(let error, var value?):
            change(&value)
            state = .failed(error, lastValue: value)
        case .failed:
            break
        }
    }
}

/// `YYYY-MM-DD HH:MM` in the device's time zone, the stamps of the notes.
enum LocalStamp {
    static func string(_ date: Date, in timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%04d-%02d-%02d %02d:%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0)
    }
}
