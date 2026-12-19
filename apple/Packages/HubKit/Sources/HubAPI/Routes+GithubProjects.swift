import Foundation
import HubCore

extension Routes {
    /// GitHub Projects (hub-api.md §38, served with `dev`; every route answers `404` while the dev
    /// activity is off or the hub has no GitHub token). Errors for each: `409 scope_missing` (the token
    /// lacks the `project` scope: say so in words), `409 token_refused`, `409 host_refused`, `502 upstream`.
    public enum GithubProjects {
        /// The token's own projects and its organizations'.
        public static func projects() -> Endpoint<GithubProjectsPage> {
            .get("/dev/github-projects", timeout: .seconds(45))
        }

        /// A project's fields and cards (1500 at most). `field` groups the board by another single-select
        /// field than Status; a field that is not one leaves `board` nil, a table only.
        public static func project(_ id: String, field: String? = nil) -> Endpoint<GithubProjectView> {
            .get("/dev/github-projects/\(segment(id))", query: field.map { [QueryItem("field", $0)] } ?? [], timeout: .seconds(60))
        }

        /// Moves a card, sending what the app showed. `409 card_changed` when the card is not as shown
        /// (nothing is written), `503 disabled` while host actions are off, `422` (`option`, `from`, `seen`, `field`).
        public static func move(project: String, card: String, _ move: ProjectCardMove) -> Endpoint<ProjectCardResponse> {
            .send(.put, "/dev/github-projects/\(segment(project))/items/\(segment(card))/status", body: move, timeout: .seconds(30))
        }
    }
}
