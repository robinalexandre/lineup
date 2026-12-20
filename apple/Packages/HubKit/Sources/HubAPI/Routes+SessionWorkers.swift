import Foundation
import HubCore

extension Routes {
    /// The workers of a coordinator session (hub-api.md §8.24, feature `sessions_workers`).
    public enum SessionWorkers {
        public static func dock(session id: String) -> Endpoint<WorkersDock> {
            .get("/sessions/\(segment(id))/workers")
        }

        /// Stops one worker (its coordinator is told once), or every one at work under the session
        /// (nobody is told). Stopping twice stops once, so no key is needed.
        public static func stop(session id: String, worker: String?) -> Endpoint<WorkersDock> {
            .send(.post, "/sessions/\(segment(id))/workers/stop", body: StopBody(worker: worker))
        }

        public static func settings() -> Endpoint<WorkersSettings> { .get("/sessions/workers/settings") }

        /// Turning a computer on and raising a limit need a trusted device (`403`); the rest is any
        /// paired app's.
        public static func change(_ change: WorkersChange) -> Endpoint<WorkersSettings> {
            .send(.put, "/sessions/workers/settings", body: change)
        }

        struct StopBody: Encodable {
            var worker: String?
        }
    }
}
