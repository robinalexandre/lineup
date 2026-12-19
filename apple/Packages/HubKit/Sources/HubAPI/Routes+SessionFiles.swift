import Foundation
import HubCore

extension Routes {
    /// A session's files, read live on its computer by its runner (hub-api.md §8.21, feature
    /// `sessions_files`). The hub keeps nothing; a request waits for the runner, so each one has
    /// a longer timeout than the client's default.
    public enum SessionFiles {
        /// What a request waits for the computer's runner (the hub gives up after 30 s).
        static let wait: Duration = .seconds(40)

        /// The paths git lists in the session's folder; `search` keeps those that hold it,
        /// whatever the case. `409 files_off`, `runner_offline`, `runner_too_old`, `not_allowed`,
        /// `not_git`; `504 runner_timeout`.
        public static func tree(session id: String, search: String? = nil) -> Endpoint<SessionFileTree> {
            let text = search?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .get("/sessions/\(segment(id))/files", query: text.isEmpty ? [] : [QueryItem("q", text)], timeout: wait)
        }

        /// One file, read-only. `403 secret_file`, `404`, `413 too_large`.
        public static func content(session id: String, path: String) -> Endpoint<SessionFileContent> {
            .get("/sessions/\(segment(id))/files/content", query: [QueryItem("path", path)], timeout: wait)
        }

        /// Adds one file to a folder of the worktree: a trusted device only (`403`), after the
        /// user confirmed the exact path. Never over an existing file (`409 exists`); `422
        /// invalid` for a path or a name that is not plain or data over 4 MB. One key per
        /// attempt: a retry after a lost answer adds it once.
        public static func upload(session id: String, _ file: SessionFileUpload, idempotencyKey: String) -> Endpoint<SessionFileUploaded> {
            Endpoint.send(.post, "/sessions/\(segment(id))/files/upload", body: file, creating: true, timeout: wait)
                .idempotencyKey(idempotencyKey)
        }
    }
}
