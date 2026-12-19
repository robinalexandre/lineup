import Foundation
import HubCore

extension Routes {
    /// Commit, push and open a pull request from a session's folder (hub-api.md §8.19, feature
    /// `sessions_git`). The runner does the work; every write needs a trusted device (`403`),
    /// carries what the screen read and `confirmed: true`, and answers `202` with a request the
    /// app then reads on `GET …/git` until it settles.
    public enum SessionGit {
        /// The latest state the runner read, the computer's own switch and the recent requests.
        /// `404` for a session the hub does not know, or a hub without the feature.
        public static func state(session id: String) -> Endpoint<SessionGitAnswer> {
            .get("/sessions/\(segment(id))/git")
        }

        /// The runner reads the folder again (any paired app). `409 runner_offline`, `runner_too_old`.
        public static func refresh(session id: String) -> Endpoint<GitRequestAccepted> {
            .send(.post, "/sessions/\(segment(id))/git/refresh")
        }

        /// Takes everything not ignored (`git add -A`), then `git commit`. `409 changed`, `busy`,
        /// `git_off`, `runner_offline`, `runner_too_old`; `422 invalid`.
        public static func commit(session id: String, _ body: GitCommitBody, idempotencyKey: String) -> Endpoint<GitRequestAccepted> {
            Endpoint.send(.post, "/sessions/\(segment(id))/git/commit", body: body, creating: true).idempotencyKey(idempotencyKey)
        }

        /// Sets the upstream. `force` is `--force-with-lease`, a separate request, never to
        /// `main`, `master`, `trunk` or `develop` (`protected`). Same refusals as a commit.
        public static func push(session id: String, _ body: GitPushBody, idempotencyKey: String) -> Endpoint<GitRequestAccepted> {
            Endpoint.send(.post, "/sessions/\(segment(id))/git/push", body: body, creating: true).idempotencyKey(idempotencyKey)
        }

        /// Asks the server's model for a commit message or a pull request's text from the folder's
        /// diff (runner 1.23), after the user agreed to send it. `409 changed`, `runner_too_old`,
        /// `git_off`; `503 no_model`. The answer lands on the request (`draft`).
        public static func draftText(session id: String, _ body: GitDraftBody, idempotencyKey: String) -> Endpoint<GitRequestAccepted> {
            Endpoint.send(.post, "/sessions/\(segment(id))/git/draft", body: body, creating: true).idempotencyKey(idempotencyKey)
        }

        /// The message that asks the session to fix a failed commit or push; `404` for any other request.
        public static func fixDraft(session id: String, request requestID: String) -> Endpoint<GitFixDraft> {
            .get("/sessions/\(segment(id))/git/fix-draft", query: [QueryItem("request_id", requestID)])
        }

        /// The pull request the commits suggest. `409 not_read`, `not_pushed`, `host_unreachable`;
        /// `503 disabled`. It reads GitHub for the repository's template, so it may take a while.
        public static func draft(session id: String) -> Endpoint<PullRequestDraft> {
            .get("/sessions/\(segment(id))/git/pull-request/draft", timeout: .seconds(35))
        }

        /// Opens it with the hub's token and links it to the session. `201`; `409 changed`,
        /// `not_pushed`, `host_refused` (GitHub's own reason); `502 upstream`.
        public static func openPullRequest(
            session id: String, _ body: NewSessionPullRequest, idempotencyKey: String
        ) -> Endpoint<OpenedSessionPullRequest> {
            Endpoint.send(.post, "/sessions/\(segment(id))/git/pull-request", body: body, creating: true, timeout: .seconds(35))
                .idempotencyKey(idempotencyKey)
        }
    }
}
