import Foundation
import HubCore

extension Routes {
    /// Rewind a session to one of its messages and fork it (hub-api.md §8.25, feature
    /// `sessions_rewind`, runner 1.23). Each request goes to the session's computer and waits for
    /// its runner, so each one has a longer timeout than the client's default; the hub keeps
    /// nothing of a list.
    public enum SessionRewind {
        /// What a request waits for the computer (the hub gives up after 55 s).
        static let wait: Duration = .seconds(70)

        /// Whether rewinding to a message can be done now, and what putting its files back would
        /// change. Reads only; any paired app. `409 rewind_off`, `runner_offline`, `runner_too_old`,
        /// `agent_unsupported`; `404 message_not_found`; `409 first_message`; `504 runner_timeout`.
        public static func preview(session id: String, messageUUID: String) -> Endpoint<RewindPreview> {
            Endpoint.send(.post, "/sessions/\(segment(id))/rewind/preview", body: PreviewBody(messageUUID: messageUUID), timeout: wait)
        }

        /// Continues the conversation from before the message. With files, the body carries the
        /// digest of the list the user saw and `confirmed: true`; a trusted device only (`403`).
        /// `409 session_busy`, `open_elsewhere`, `changed`, `files_off`, `no_checkpoint`,
        /// `undo_failed`. One key per attempt: a retry after a lost answer rewinds once.
        public static func rewind(session id: String, _ body: RewindBody, idempotencyKey: String) -> Endpoint<RewindResult> {
            Endpoint.send(.post, "/sessions/\(segment(id))/rewind", body: body, creating: true, timeout: wait)
                .idempotencyKey(idempotencyKey)
        }

        /// Puts the files back to what they were before a restore (its `undo`); a trusted device
        /// only, after a confirmation.
        public static func undo(session id: String, _ body: RewindUndoBody, idempotencyKey: String) -> Endpoint<RewindResult> {
            Endpoint.send(.post, "/sessions/\(segment(id))/rewind/undo", body: body, creating: true, timeout: wait)
                .idempotencyKey(idempotencyKey)
        }

        /// A new session that continues this one up to just before the message, in the same folder
        /// or a new worktree. A start: a trusted device's. `409 fork_untrusted` for code that may
        /// come from a fork.
        public static func fork(session id: String, _ body: ForkBody, idempotencyKey: String) -> Endpoint<ForkAnswer> {
            Endpoint.send(.post, "/sessions/\(segment(id))/fork", body: body, creating: true, timeout: wait)
                .idempotencyKey(idempotencyKey)
        }

        struct PreviewBody: Encodable {
            var messageUUID: String
            enum CodingKeys: String, CodingKey { case messageUUID = "message_uuid" }
        }
    }
}
