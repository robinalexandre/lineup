import Foundation
import HubCore

extension Routes {
    /// A computer's accounts per agent (hub-api.md §8.27, feature `computers_accounts`). The hub
    /// keeps ids, labels and flags only: never a path, an email or a token.
    public enum AgentAccountsRoutes {
        /// What the runner last said, and the latest requests with how they went. `404` for an
        /// unknown computer or a hub without the feature.
        public static func view(machine: String) -> Endpoint<AgentAccounts> {
            .get("/sessions/computers/\(segment(machine))/agent-accounts")
        }

        /// Asks the runner to list its accounts again and ask each agent whether it is signed in
        /// (`202`). `409 runner_too_old`, `409 runner_offline`.
        public static func refresh(machine: String) -> Endpoint<AccountRequestAnswer> {
            .send(.post, "/sessions/computers/\(segment(machine))/agent-accounts/refresh")
        }

        /// Makes an account the one the next runs of an agent use; a running session is never
        /// touched. A trusted device only (`403` otherwise); `404` for an id the runner did not list.
        /// ``idempotencyKey`` is kept by the caller across a retry after a lost answer.
        public static func switchAccount(
            machine: String, agent: String, account: String, idempotencyKey: String? = nil
        ) -> Endpoint<AccountRequestAnswer> {
            let endpoint = Endpoint<AccountRequestAnswer>.send(
                .post, "/sessions/computers/\(segment(machine))/agent-accounts/switch",
                body: AccountSwitch(agent: agent, account: account), creating: idempotencyKey == nil)
            return idempotencyKey.map { endpoint.idempotencyKey($0) } ?? endpoint
        }
    }

    /// The agents' stats (hub-api.md §8.27, feature `sessions_stats`).
    public enum SessionStatsRoutes {
        /// Per week, computer and repository over the last ``weeks`` weeks (1 to 26), in the space
        /// asked: a confidential repository is left out of every figure of `perso`.
        public static func stats(weeks: Int = 8, scope: Scope = .all) -> Endpoint<SessionStats> {
            .get(
                "/sessions/stats",
                query: [QueryItem("weeks", String(min(max(weeks, 1), 26))), QueryItem("space", scope.rawValue)])
        }
    }
}
