import Foundation
import HubCore

extension Routes {
    /// A computer's MCP servers and skills (hub-api.md §8.23, feature `computers_mcp`). The hub
    /// keeps names, scopes, origins and transports only: never a command, an address or a path.
    public enum AgentMcpRoutes {
        /// What the runner last read, and the latest requests with how they went. `404` for an
        /// unknown computer or a hub without the feature.
        public static func view(machine: String) -> Endpoint<AgentMcp> {
            .get("/sessions/computers/\(segment(machine))/agent-mcp")
        }

        /// Asks the runner to read the agents' files again (`202`). `409 runner_too_old`, `409 runner_offline`.
        public static func refresh(machine: String) -> Endpoint<McpRequestAnswer> {
            .send(.post, "/sessions/computers/\(segment(machine))/agent-mcp/refresh")
        }

        /// Starts one listed server for a few seconds to check it (runner 1.23): a trusted device
        /// only (`403`), `404` for a server the last scan did not list, `409 health_off` while the
        /// computer's own switch is off, `runner_too_old`. The answer is one word on the request.
        public static func check(machine: String, server: McpCheckServer) -> Endpoint<McpRequestAnswer> {
            .send(.post, "/sessions/computers/\(segment(machine))/agent-mcp/health", body: server)
        }

        /// Turns a server off for the runs the app starts, or back on. A trusted device only (`403`
        /// otherwise); `404` for a server the last scan did not list; `409 mcp_set_off` while the
        /// computer's own switch is off.
        public static func setOff(machine: String, agent: String, name: String, off: Bool) -> Endpoint<McpRequestAnswer> {
            .send(
                .post, "/sessions/computers/\(segment(machine))/agent-mcp/servers",
                body: McpSetOff(agent: agent, name: name, off: off))
        }
    }
}
