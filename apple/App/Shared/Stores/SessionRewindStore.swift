import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// "Revenir ici" and "Bifurquer d'ici" (hub-api.md §8.25, feature `sessions_rewind`): the calls, and
/// the message a rewind gives back, which waits here, in memory only, for that session's message
/// box. Everything is read or done live on the session's computer: nothing is cached on this device,
/// a list of files is never kept, and nothing is queued for later.
@MainActor
@Observable
final class SessionRewindStore {
    @ObservationIgnored let repository: Repository

    /// The messages given back, by session, until its message box takes them.
    private(set) var drafts: [String: String] = [:]

    init(repository: Repository) {
        self.repository = repository
    }

    func draft(for session: String) -> String? { drafts[session] }

    /// The message waiting for this session's message box, handed over once.
    func takeDraft(for session: String) -> String? {
        drafts.removeValue(forKey: session)
    }

    /// What rewinding to the message would do now; nothing changes.
    func preview(session: String, message uuid: String) async throws(APIError) -> RewindPreview {
        try await repository.client.send(Routes.SessionRewind.preview(session: session, messageUUID: uuid))
    }

    /// Continues the conversation from before the message and gives the message back to the message
    /// box. With `digest`, the files go back too: the digest of the list the user saw.
    func rewind(
        session: String, message uuid: String, text: String, restoringWith digest: String?, key: String
    ) async throws(APIError) -> RewindResult {
        let body = digest.map { RewindBody(messageUUID: uuid, restoringWith: $0) } ?? RewindBody(messageUUID: uuid)
        let result = try await repository.client.send(Routes.SessionRewind.rewind(session: session, body, idempotencyKey: key))
        if !text.isEmpty { drafts[session] = text }
        return result
    }

    /// Puts the files back to what they were before a restore.
    func undo(session: String, _ undo: RewindUndo, key: String) async throws(APIError) -> RewindResult {
        guard let digest = undo.digest else { throw .invalid(field: "digest", detail: "The undo has no list to confirm.") }
        let body = RewindUndoBody(checkpoint: undo.n, digest: digest)
        return try await repository.client.send(Routes.SessionRewind.undo(session: session, body, idempotencyKey: key))
    }

    /// A new session from just before the message; the id of the one that starts.
    func fork(session: String, _ body: ForkBody, key: String) async throws(APIError) -> ForkAnswer {
        try await repository.client.send(Routes.SessionRewind.fork(session: session, body, idempotencyKey: key))
    }
}
