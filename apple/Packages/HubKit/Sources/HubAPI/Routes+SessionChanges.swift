import Foundation
import HubCore

extension Routes {
    /// A session's changes on its computer, and the notes pinned on them (hub-api.md §8.11,
    /// feature `sessions_changes`). The runner only reads; the notes reach the session as one
    /// message, sent through `POST /sessions/remote/send` on the user's tap only.
    public enum SessionChanges {
        /// The latest changes the runner sent, the last refresh asked, the runner's state and
        /// the notes. `404` for a session the hub does not know, or a hub without the feature.
        public static func changes(session id: String) -> Endpoint<SessionChangesAnswer> {
            .get("/sessions/\(segment(id))/changes")
        }

        /// Asks the runner to read them again; answers once it did or `wait` ran out.
        /// `409 runner_too_old`, `409 runner_offline`.
        public static func refresh(session id: String, wait: Int? = nil) -> Endpoint<SessionChangesAnswer> {
            .send(.post, "/sessions/\(segment(id))/changes/refresh", body: ChangesRefresh(wait: wait), timeout: .seconds(35))
        }

        /// One key per note: a retry after a lost answer adds it once. `409 changes_moved` when
        /// the changes it was written on are no longer the latest.
        public static func addNote(session id: String, _ note: NewChangeNote, idempotencyKey: String) -> Endpoint<ChangeNoteResponse> {
            Endpoint.send(.post, "/sessions/\(segment(id))/changes/notes", body: note, creating: true).idempotencyKey(idempotencyKey)
        }

        public static func editNote(session id: String, note noteID: String, _ edit: PullRequestNoteEdit) -> Endpoint<ChangeNoteResponse> {
            .send(.put, "/sessions/\(segment(id))/changes/notes/\(segment(noteID))", body: edit)
        }

        public static func deleteNote(session id: String, note noteID: String) -> Endpoint<NoContent> {
            .send(.delete, "/sessions/\(segment(id))/changes/notes/\(segment(noteID))")
        }

        /// Reads only: the one message the unresolved notes make. `409 nothing_to_send`.
        public static func draft(session id: String) -> Endpoint<ChangeNotesDraft> {
            .send(.post, "/sessions/\(segment(id))/changes/notes/draft")
        }

        /// The notes a message the user sent held (the draft's `notes`). Sends nothing.
        public static func sent(session id: String, ids: [String]) -> Endpoint<ChangeNotesSentAnswer> {
            .send(.post, "/sessions/\(segment(id))/changes/notes/sent", body: PullRequestNotesSent(ids: ids))
        }
    }
}
