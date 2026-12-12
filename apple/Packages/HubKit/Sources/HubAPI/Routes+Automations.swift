import Foundation
import HubCore

extension Routes {
    /// Automations (hub-api.md §34), feature `automations`. Creating, changing, running by hand,
    /// turning on and a new webhook secret need a trusted app (`403 untrusted_pairing`,
    /// `no_passkey`, `passkey_required` otherwise); reading, pausing and deleting take any app.
    /// `POST /automations/{id}/webhook` is the sender's, never the app's: its address comes in
    /// the trigger's `url`.
    public enum Automations {
        public static func list() -> Endpoint<AutomationsPage> { .get("/automations") }

        /// The automation and its last 20 runs, newest first; `404` once it is gone.
        public static func detail(_ id: String) -> Endpoint<AutomationDetail> { .get("/automations/\(segment(id))") }

        public static func runs(_ id: String) -> Endpoint<AutomationRunsPage> { .get("/automations/\(segment(id))/runs") }

        /// `201`, made off. One key per sheet, kept across a retry, so the hub makes it once.
        /// `422` names its `field`; `409 too_many` past `limits.automations`.
        public static func create(_ input: AutomationInput, idempotencyKey: String? = nil) -> Endpoint<AutomationResponse> {
            let endpoint = Endpoint<AutomationResponse>.send(.post, "/automations", body: input, creating: true)
            return idempotencyKey.map(endpoint.idempotencyKey) ?? endpoint
        }

        /// Only the fields sent change; on or off stays as it was. A trigger that becomes
        /// `webhook` comes back with its secret.
        public static func update(_ id: String, _ input: AutomationInput) -> Endpoint<AutomationResponse> {
            .send(.patch, "/automations/\(segment(id))", body: input)
        }

        /// Off takes any app; on, a trusted one.
        public static func setEnabled(_ id: String, _ enabled: Bool) -> Endpoint<AutomationResponse> {
            .send(.put, "/automations/\(segment(id))/enabled", body: AutomationSwitch(enabled: enabled))
        }

        /// Gone with its runs; `204`, also when it is gone already.
        public static func delete(_ id: String) -> Endpoint<NoContent> { .send(.delete, "/automations/\(segment(id))") }

        /// `202`: a run now, `cause: manual`, paused or not, never tainted.
        public static func run(_ id: String, idempotencyKey: String? = nil) -> Endpoint<AutomationRunResponse> {
            let endpoint = Endpoint<AutomationRunResponse>.send(
                .post, "/automations/\(segment(id))/run", body: [String: String](), creating: true)
            return idempotencyKey.map(endpoint.idempotencyKey) ?? endpoint
        }

        /// The old secret stops working; `404` without a webhook trigger.
        public static func newWebhookSecret(_ id: String) -> Endpoint<AutomationWebhookSecret> {
            .send(.post, "/automations/\(segment(id))/webhook-secret", body: [String: String]())
        }
    }
}

extension APIError {
    /// `409 too_many`: as many automations as the hub keeps.
    public var isTooManyAutomations: Bool {
        if case .server(409, "too_many"?, _) = self { return true }
        return false
    }
}
