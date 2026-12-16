import Foundation
import HubCore

extension Routes {
    /// A session's queue under the user's hand (hub-api.md §8.17, feature `sessions_queue`). Every one
    /// takes the trust sending takes (`403 untrusted_pairing`, `no_passkey`, `passkey_required`).
    public enum SessionQueueRoutes {
        /// The text of a message its computer has not taken yet. `409 not_queued`, `claimed`.
        public static func edit(_ id: String, text: String) -> Endpoint<RemoteCommandAnswer> {
            .send(.post, "/sessions/remote/commands/\(segment(id))/edit", body: RemoteEdit(text: text))
        }

        /// The order the computer takes a session's waiting messages in: all of them, first first.
        /// `409 changed` when the queue moved meanwhile.
        public static func reorder(sessionID: String, ids: [String]) -> Endpoint<RemoteReordered> {
            .send(.post, "/sessions/remote/reorder", body: RemoteReorder(sessionID: sessionID, ids: ids))
        }

        /// Two or more waiting messages as one, at the place of the first. `409 mixed`; `422 too_long`,
        /// `too_many_images`.
        public static func merge(_ ids: [String]) -> Endpoint<RemoteCommandAnswer> {
            .send(.post, "/sessions/remote/merge", body: RemoteMerge(ids: ids))
        }

        /// A waiting message first and at once: its session closes in the terminal it is open in.
        /// `409 unsupported` where the computer's runner cannot.
        public static func sendNow(_ id: String) -> Endpoint<RemoteCommandAnswer> {
            .send(.post, "/sessions/remote/commands/\(segment(id))/send-now", body: RemoteSendNow())
        }

        /// The failed message that paused its queue, sent again from the front. `409 not_paused`.
        public static func retry(_ id: String) -> Endpoint<RemoteCommandAnswer> {
            .send(.post, "/sessions/remote/commands/\(segment(id))/retry", body: RemoteEmptyBody())
        }

        /// That failed message dropped; the queue behind it goes on.
        public static func discard(_ id: String) -> Endpoint<RemoteCommandAnswer> {
            .send(.post, "/sessions/remote/commands/\(segment(id))/discard", body: RemoteEmptyBody())
        }

        /// Stops one sub-agent or task of a running session. `409 unsupported`, `not_running`.
        public static func stopTask(sessionID: String, taskID: String) -> Endpoint<RemoteTaskStopAnswer> {
            .send(.post, "/sessions/remote/stop-task", body: RemoteTaskStop(sessionID: sessionID, taskID: taskID))
        }
    }
}

public struct RemoteEmptyBody: Codable, Hashable, Sendable {
    public init() {}
}
