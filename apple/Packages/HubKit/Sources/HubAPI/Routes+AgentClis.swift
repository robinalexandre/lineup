import Foundation
import HubCore

extension Routes {
    /// A computer's agent programs (hub-api.md §8.18, feature `computers_clis`). A request names an
    /// agent by its id, never a command or a path: the runner runs only its own fixed commands.
    public enum AgentCliRoutes {
        /// The agents as the runner last described them, its checks and log, and the latest
        /// requests with how they went. `404` for an unknown computer or a hub without the feature.
        public static func view(machine: String) -> Endpoint<AgentClis> {
            .get("/sessions/computers/\(segment(machine))/agent-clis")
        }

        /// Asks the runner to look again (`refresh`), run the computer's checks (`doctor`) or read
        /// its connection log (`log`). `409 runner_too_old`, `409 runner_offline`.
        public static func ask(machine: String, _ what: String) -> Endpoint<AgentCliRequestAnswer> {
            .send(.post, "/sessions/computers/\(segment(machine))/agent-clis/\(segment(what))")
        }

        /// Runs the agent's own update command. A trusted app only (`403` otherwise); `409
        /// cli_update_off` while the computer's switch is off.
        public static func update(machine: String, agent: String) -> Endpoint<AgentCliRequestAnswer> {
            .send(.post, "/sessions/computers/\(segment(machine))/agent-clis/\(segment(agent))/update", body: AgentCliUpdate())
        }
    }
}
