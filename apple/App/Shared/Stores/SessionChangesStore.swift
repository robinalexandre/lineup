import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// A session's changes on its computer and the notes pinned on them (hub-api.md §8.11,
/// feature `sessions_changes`): read on the hub, refreshed by the computer's runner on request,
/// the notes written, resolved, edited and deleted from here and sent to the session as one
/// message.
@MainActor
@Observable
final class SessionChangesStore {
    @ObservationIgnored let repository: Repository

    private(set) var answers: [String: Loadable<SessionChangesAnswer>] = [:]
    /// The sessions whose runner is asked to read the changes again.
    private(set) var refreshing: Set<String> = []
    /// Why the last refresh could not be asked (`409 runner_offline`, a lost connection), by session.
    private(set) var refreshFailures: [String: APIError] = [:]
    /// Notes being added, by session, each with the list it goes in.
    private(set) var noteDrafts: [String: [DevStore.NoteDraft]] = [:]
    private(set) var draftLists: [String: ChangeListKind] = [:]
    private(set) var savingNotes: Set<String> = []

    init(repository: Repository) {
        self.repository = repository
    }

    func answer(_ session: String) -> Loadable<SessionChangesAnswer> { answers[session] ?? .empty }

    func isRefreshing(_ session: String) -> Bool { refreshing.contains(session) }

    func refreshFailure(_ session: String) -> APIError? { refreshFailures[session] }

    /// Previews and snapshots: an answer shown as if the hub had sent it.
    func show(_ answer: SessionChangesAnswer, session id: String) {
        answers[id] = .fresh(answer, at: HubClock.now)
    }

    func load(session id: String) async {
        await repository.load(Routes.SessionChanges.changes(session: id), current: answer(id)) { self.answers[id] = $0 }
    }

    /// Opening the screen: what the hub has, then one read on the computer when its runner can.
    func open(session id: String) async {
        await load(session: id)
        if answer(id).value?.runner == .ready { await refresh(session: id) }
    }

    /// Asks the runner to read the changes again; answers once it did or the hub stopped waiting.
    func refresh(session id: String) async {
        guard !refreshing.contains(id) else { return }
        refreshing.insert(id)
        refreshFailures[id] = nil
        defer { refreshing.remove(id) }
        do throws(APIError) {
            let answer = try await repository.client.send(Routes.SessionChanges.refresh(session: id))
            answers[id] = .fresh(answer, at: HubClock.now)
        } catch {
            guard error != .cancelled else { return }
            refreshFailures[id] = error
            // The runner's state changed under the screen: what the hub says now shows it.
            if Self.runnerCode(error) != nil { await load(session: id) }
        }
    }

    /// `409 runner_offline` or `409 runner_too_old`.
    static func runnerCode(_ error: APIError) -> String? {
        if case .server(409, let code?, _) = error, code == "runner_offline" || code == "runner_too_old" { return code }
        return nil
    }

    /// `409 changes_moved`: the changes a note was written on are no longer the latest.
    static func isChangesMoved(_ error: APIError) -> Bool {
        if case .server(_, "changes_moved"?, _) = error { return true }
        return false
    }

    static func noteFailure(_ error: APIError) -> String? {
        isChangesMoved(error) ? SessionsCopy.string("sessions.changes.notes.moved") : nil
    }

    // MARK: Notes

    func noteDrafts(session id: String) -> [DevStore.NoteDraft] { noteDrafts[id] ?? [] }

    func drafts(session id: String, in list: ChangeListKind) -> [DevStore.NoteDraft] {
        noteDrafts(session: id).filter { draftLists[$0.id] == list }
    }

    /// Shown pinned at once; the hub's note replaces it, or it stays on its card, failed, with
    /// Réessayer and its reason. Changes that moved meanwhile are read again.
    func addNote(session id: String, list: ChangeListKind, _ note: NewPullRequestNote) async {
        let draft = DevStore.NoteDraft(
            id: "draft-" + UUID().uuidString.lowercased(), pr: id, note: note, key: UUID().uuidString.lowercased())
        draftLists[draft.id] = list
        noteDrafts[id, default: []].append(draft)
        await send(draft)
    }

    func retry(_ draft: DevStore.NoteDraft) async {
        await send(draft)
    }

    func discard(_ draft: DevStore.NoteDraft) {
        noteDrafts[draft.pr]?.removeAll { $0.id == draft.id }
        draftLists[draft.id] = nil
    }

    private func send(_ draft: DevStore.NoteDraft) async {
        let session = draft.pr
        guard let list = draftLists[draft.id] else { return }
        let asked = NewChangeNote(
            list: list, path: draft.note.path, side: draft.note.side, startLine: draft.note.startLine, endLine: draft.note.endLine,
            changes: draft.note.head, text: draft.note.text)
        let outcome = await repository.mutate(
            noteLabel(draft.note.path), Routes.SessionChanges.addNote(session: session, asked, idempotencyKey: draft.key), queues: false,
            apply: { self.setDraft(draft.id, of: session, failure: nil) },
            rollback: {},
            settle: { answer in
                self.discard(draft)
                self.put(answer.note, session: session)
            },
            reason: Self.noteFailure)
        if case .rolledBack(let error) = outcome {
            setDraft(draft.id, of: session, failure: error)
            if Self.isChangesMoved(error) { await load(session: session) }
        }
    }

    private func setDraft(_ draftID: String, of session: String, failure: APIError?) {
        guard let index = noteDrafts[session]?.firstIndex(where: { $0.id == draftID }) else { return }
        noteDrafts[session]?[index].failure = failure
    }

    func setResolved(session id: String, note: PullRequestNote, _ resolved: Bool) async {
        var wanted = note
        wanted.resolved = resolved
        wanted.resolvedAt = resolved ? (note.resolvedAt ?? HubClock.now) : nil
        await change(session: id, from: note, to: wanted, Routes.SessionChanges.editNote(session: id, note: note.id, PullRequestNoteEdit(resolved: resolved)))
    }

    func editNote(session id: String, note: PullRequestNote, text: String) async {
        var wanted = note
        wanted.text = text
        await change(session: id, from: note, to: wanted, Routes.SessionChanges.editNote(session: id, note: note.id, PullRequestNoteEdit(text: text)))
    }

    private func change(
        session id: String, from before: PullRequestNote, to wanted: PullRequestNote, _ endpoint: Endpoint<ChangeNoteResponse>
    ) async {
        guard let list = answer(id).value?.note(before.id)?.list else { return }
        savingNotes.insert(before.id)
        defer { savingNotes.remove(before.id) }
        _ = await repository.mutate(
            noteLabel(before.path), endpoint, queues: false,
            apply: { self.put(ChangeNote(wanted, list: list), session: id) },
            rollback: { self.put(ChangeNote(before, list: list), session: id) },
            settle: { self.put($0.note, session: id) })
    }

    func deleteNote(session id: String, note: PullRequestNote) async {
        guard let kept = answer(id).value?.note(note.id) else { return }
        let index = answer(id).value?.notes.firstIndex { $0.id == note.id }
        _ = await repository.mutate(
            noteLabel(note.path), Routes.SessionChanges.deleteNote(session: id, note: note.id), queues: false,
            action: "session_change_note.delete",
            apply: { self.answers[id] = self.answer(id).updating { $0 = $0.removing(note.id) } },
            rollback: {
                self.answers[id] = self.answer(id).updating { answer in
                    guard answer.note(note.id) == nil else { return }
                    answer.notes.insert(kept, at: min(index ?? answer.notes.count, answer.notes.count))
                    answer = answer.replacing(kept)
                }
            })
    }

    // MARK: Sending

    /// The one message the unresolved notes make, for the user to read before it goes.
    func draft(session id: String) async throws(APIError) -> ChangeNotesDraft {
        try await repository.client.send(Routes.SessionChanges.draft(session: id))
    }

    /// The message to the session, then the hub told which notes it held.
    func send(_ draft: ChangeNotesDraft, session id: String, key: String) async throws(APIError) {
        _ = try await repository.client.send(
            Routes.SessionMessages.send(SessionMessageSend(sessionID: draft.sessionID.isEmpty ? id : draft.sessionID, text: draft.text), idempotencyKey: key))
        guard !draft.notes.isEmpty else { return }
        if let sent = try? await repository.client.send(Routes.SessionChanges.sent(session: id, ids: draft.notes)) {
            answers[id] = answer(id).updating { answer in
                answer.notes = sent.notes
                answer.unresolved = sent.unresolved
            }
        } else {
            await load(session: id)
        }
    }

    private func put(_ note: ChangeNote, session id: String) {
        if answer(id).value == nil {
            answers[id] = .fresh(SessionChangesAnswer(notes: [note]), at: HubClock.now)
        } else {
            answers[id] = answer(id).updating { $0 = $0.replacing(note) }
        }
    }

    private func noteLabel(_ path: String) -> String {
        DevCopy.string("dev.notes.label \((path as NSString).lastPathComponent)")
    }
}
