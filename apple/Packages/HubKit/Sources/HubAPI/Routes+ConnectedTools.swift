import Foundation
import HubCore

extension Routes {
    /// Other programs reaching the hub over MCP, and what they ask to send (hub-api.md §39).
    public enum ConnectedTools {
        public static func list() -> Endpoint<ConnectedToolsPage> { .get("/mcp/tokens") }

        /// A trusted device only: `403 untrusted_pairing`. `422 invalid` (field `name`, `scopes` or
        /// `expires_in_days`), `409 too_many`. Sent with no idempotency key: the secret is in the
        /// answer, and an answer kept to be given again would be a secret kept. After a lost answer
        /// the list is read again instead.
        public static func create(_ tool: NewConnectedTool) -> Endpoint<CreatedConnectedTool> {
            .send(.post, "/mcp/tokens", body: tool)
        }

        /// The token stops at once and its waiting requests are canceled.
        public static func disconnect(_ id: String) -> Endpoint<NoContent> { .send(.delete, "/mcp/tokens/\(segment(id))") }

        public static func calls(_ id: String) -> Endpoint<ConnectedToolCalls> { .get("/mcp/tokens/\(segment(id))/calls") }

        /// Those waiting first, then those answered lately.
        public static func requests() -> Endpoint<ToolRequestsPage> { .get("/mcp/requests") }

        /// Runs once at most: a request answered, expired or canceled in the meantime is `409`.
        /// Allowing needs a trusted device; refusing, any paired app.
        public static func answer(_ request: ToolRequest, _ decision: ToolRequestAnswer.Decision) -> Endpoint<ToolRequestResponse> {
            .send(
                .post, "/mcp/requests/\(segment(request.id))/answer",
                body: ToolRequestAnswer(decision: decision, digest: request.digest), timeout: .seconds(30))
        }

        /// A tool that signs in through a browser page (§39.3). An older hub answers `404`.
        public static func signIn() -> Endpoint<ToolSignIn> { .get("/mcp/sign-in") }

        /// A trusted device only: tools may ask for a while.
        public static func openSignIn() -> Endpoint<ToolSignIn> { .send(.post, "/mcp/sign-in") }

        public static func closeSignIn() -> Endpoint<NoContent> { .send(.delete, "/mcp/sign-in") }

        /// Who shows this code: `422 invalid` (field `code`) when nobody does.
        public static func readSignIn(_ code: String) -> Endpoint<ToolSignInAsk> {
            .send(.post, "/mcp/sign-in/code", body: ToolSignInCode(code: code))
        }

        /// The first answer counts: `409 answered` after it.
        public static func answerSignIn(_ answer: ToolSignInAnswer) -> Endpoint<ToolSignInState> {
            .send(.post, "/mcp/sign-in/answer", body: answer)
        }

        /// The notes tools saved (§39.4). `404` where none may.
        public static func notes() -> Endpoint<ToolNotesPage> { .get("/mcp/notes") }

        public static func deleteNote(_ id: String) -> Endpoint<NoContent> { .send(.delete, "/mcp/notes/\(segment(id))") }
    }
}
