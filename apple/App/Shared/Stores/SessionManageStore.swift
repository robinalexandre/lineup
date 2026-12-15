import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// Renaming, pinning, archiving, annotating and deleting a session (DESIGN §4.5, hub-api.md §8.3,
/// feature `sessions_manage`). Optimistic: the row changes at once, the hub's answer replaces what
/// was shown, and a refusal puts back the session as it was, with a toast. Not queued: a rename
/// and a delete need the trusted device that is in the user's hand.
@Observable @MainActor
final class SessionManageStore {
    private let repository: Repository
    private let sessions: SessionsStore

    init(repository: Repository, sessions: SessionsStore) {
        self.repository = repository
        self.sessions = sessions
    }

    @discardableResult
    func change(_ changes: SessionChanges, of session: SessionSummary, label: String) async -> OptimisticOutcome<SessionDetail> {
        let before = session
        return await repository.mutate(
            label, Routes.Sessions.manage(session.id, changes), queues: false,
            apply: { self.sessions.change(session.id) { $0 = changes.applied(to: $0) } },
            rollback: { self.sessions.change(session.id) { $0 = before } },
            settle: { answer in self.sessions.change(session.id) { $0 = answer.session } })
    }

    func pin(_ session: SessionSummary, _ pinned: Bool) async {
        await change(
            SessionChanges(pinned: pinned), of: session, label: SessionsCopy.string("sessions.manage.label.pin"))
    }

    func archive(_ session: SessionSummary, _ archived: Bool) async {
        await change(
            SessionChanges(archived: archived), of: session, label: SessionsCopy.string("sessions.manage.label.archive"))
        await sessions.refresh()
    }

    /// Forgets the hub's copy of the session; its transcript on the computer stays.
    func delete(_ session: SessionSummary) async {
        let outcome = await repository.mutate(
            SessionsCopy.string("sessions.manage.label.delete"), Routes.Sessions.delete(session.id), queues: false,
            apply: {},
            rollback: {},
            settle: { _ in })
        if outcome.isRolledBack { return }
        await sessions.forget(session.id)
    }
}
