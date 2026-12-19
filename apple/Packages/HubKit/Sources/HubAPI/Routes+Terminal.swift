import Foundation
import HubCore

extension Routes {
    /// An interactive terminal in a session's folder (hub-api.md §8.22, feature `sessions_terminal`).
    /// Every route needs the trust a send needs (`403 untrusted_pairing`, `no_passkey`,
    /// `passkey_required`), and a terminal answers only to the device that opened it (`404` for
    /// another). Nothing is sent through the outbox: a key typed must never run later.
    public enum SessionTerminals {
        /// Opens a terminal after the user chose to (`confirmed: true`). `201`, `state: "opening"` until
        /// the runner took it; `409 terminal_off`, `runner_offline`, `runner_too_old`; `429 too_many_terminals`.
        public static func open(_ request: TerminalOpen, idempotencyKey: String) -> Endpoint<TerminalAnswer> {
            Endpoint.send(.post, "/sessions/remote/terminals", body: request, creating: true).idempotencyKey(idempotencyKey)
        }

        /// This device's open terminals of a session, to pick one up again.
        public static func list(sessionID: String) -> Endpoint<TerminalList> {
            .get("/sessions/remote/terminals", query: [QueryItem("session_id", sessionID)])
        }

        /// What the terminal said from character `after` on: at once when there is something, else
        /// after `wait` seconds (0 to 25) with nothing, or at a change of state.
        public static func output(_ id: String, after: Int = 0, wait: Int = 0) -> Endpoint<TerminalOutput> {
            let seconds = min(max(wait, 0), 25)
            return .get(
                "/sessions/remote/terminals/\(segment(id))",
                query: [QueryItem("after", String(max(after, 0))), QueryItem("wait", String(seconds))],
                timeout: .seconds(seconds + 15))
        }

        /// Keys for the shell, 1 to 8192 characters. `409 terminal_closed`. Never keyed, never kept.
        public static func input(_ id: String, data: String) -> Endpoint<TerminalKept> {
            .send(.post, "/sessions/remote/terminals/\(segment(id))/input", body: TerminalInput(data: data))
        }

        public static func resize(_ id: String, cols: Int, rows: Int) -> Endpoint<TerminalKept> {
            .send(.post, "/sessions/remote/terminals/\(segment(id))/resize", body: TerminalResize(cols: cols, rows: rows))
        }

        /// Ends the shell and drops what it showed.
        public static func close(_ id: String) -> Endpoint<TerminalAnswer> {
            .send(.post, "/sessions/remote/terminals/\(segment(id))/close")
        }
    }
}
