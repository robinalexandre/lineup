import Foundation
import HubCore

extension Routes {
    /// What helps to write a message to a session (hub-api.md §8.26). Nothing here sends one.
    public enum SessionAids {
        /// What a request waits for the computer (the hub gives up after 12 s).
        static let wait: Duration = .seconds(20)

        /// The commands and skills of the session's agent, read on its computer (feature
        /// `sessions_slash`, runner 1.23). An agent without commands answers an empty list. `409
        /// runner_offline`, `runner_too_old`, `agent_unsupported`, `not_allowed`, `no_folder`; `504
        /// runner_timeout`.
        public static func slashCommands(session id: String) -> Endpoint<SlashMenu> {
            .get("/sessions/\(segment(id))/slash-commands", timeout: wait)
        }

        /// Feature `sessions_saved_prompts`: every list, for all repositories and per repository.
        /// Any paired app reads; `space` leaves out the other space's prompts.
        public static func savedPrompts(space: String? = nil) -> Endpoint<SavedPromptsPage> {
            .get("/sessions/remote/saved-prompts", query: space.map { [QueryItem("space", $0)] } ?? [])
        }

        /// Replaces one list (an empty one forgets it). Trusted app only (`403`); `409 too_many`,
        /// `422 secret` for a text that looks like a key or a token, `422 invalid` with its `field`.
        public static func saveSavedPrompts(_ save: SavedPromptsSave) -> Endpoint<SavedPromptsAnswer> {
            .send(.put, "/sessions/remote/saved-prompts", body: save)
        }
    }
}
