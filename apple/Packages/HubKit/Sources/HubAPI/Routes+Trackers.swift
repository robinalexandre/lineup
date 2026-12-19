import Foundation
import HubCore

extension Routes {
    /// Linear and Jira Cloud (hub-api.md §37, served with `dev`; every route answers `404` while the
    /// dev activity is off). A token is in a request body only, once, and never comes back.
    public enum Trackers {
        /// The trackers the hub knows and the accounts added.
        public static func accounts() -> Endpoint<TrackersPage> { .get("/dev/trackers") }

        /// The token is checked with the tracker first: `422 invalid` (field `token`, `site` or `email`),
        /// `409 exists`, `409 too_many`, `502 upstream`. A retry passes the same key.
        public static func add(_ account: NewTrackerAccount, idempotencyKey: String? = nil) -> Endpoint<TrackerAccountResponse> {
            let endpoint = Endpoint<TrackerAccountResponse>.send(.post, "/dev/trackers", body: account, creating: true)
            guard let idempotencyKey else { return endpoint }
            return endpoint.idempotencyKey(idempotencyKey)
        }

        /// Pause or resume, allow actions, or a new token.
        public static func update(_ id: String, _ update: TrackerAccountUpdate) -> Endpoint<TrackerAccountResponse> {
            .send(.put, "/dev/trackers/\(segment(id))", body: update)
        }

        /// The account and its token go.
        public static func remove(_ id: String) -> Endpoint<NoContent> { .send(.delete, "/dev/trackers/\(segment(id))") }

        /// What the account reaches, with what it follows. `409 signed_out`, `409 token_refused`, `502 upstream`.
        public static func scopes(account id: String) -> Endpoint<TrackerScopesPage> {
            .get("/dev/trackers/\(segment(id))/scopes", timeout: .seconds(30))
        }

        /// Replaces what the account follows; an id it does not reach is `422` (field `scopes`).
        public static func follow(account id: String, scopes: [String]) -> Endpoint<TrackerAccountResponse> {
            .send(.put, "/dev/trackers/\(segment(id))/follow", body: TrackerFollow(scopes: scopes))
        }

        /// The open issues of everything followed, last changed first.
        public static func issues() -> Endpoint<TrackerIssuesPage> { .get("/dev/trackers/issues", timeout: .seconds(30)) }

        /// What the issue may move to.
        public static func states(account id: String, ref: String) -> Endpoint<TrackerStatesPage> {
            .get("/dev/trackers/\(segment(id))/issues/\(segment(ref))/states", timeout: .seconds(30))
        }

        /// What "Start a session" from the issue begins with (§37.2): the issue as it is now and the
        /// `source` for `POST /sessions/remote/start`, its `body` the issue's text. Needs no `write`.
        /// `409 no_number` for a key with no number.
        public static func start(account id: String, ref: String) -> Endpoint<TrackerStart> {
            .get("/dev/trackers/\(segment(id))/issues/\(segment(ref))/start", timeout: .seconds(30))
        }

        /// `409 write_off` while the account's `write` is off, `422` (field `state`) for a status the issue cannot move to.
        public static func setStatus(account id: String, ref: String, state: String) -> Endpoint<TrackerIssueResponse> {
            .send(.put, "/dev/trackers/\(segment(id))/issues/\(segment(ref))/status", body: TrackerStatusChange(state: state))
        }
    }
}
