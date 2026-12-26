import Foundation
import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The Models screen's words (`Models.xcstrings`), and the switch by the chat's composer.
enum ModelsCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "Models", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func engine(_ engine: ModelEngine) -> String {
        switch engine {
        case .api: string("models.engine.api")
        case .claudePlan: string("models.engine.claude")
        case .chatGPTPlan: string("models.engine.chatgpt")
        case .copilotPlan: string("models.engine.copilot")
        case .unknown: string("models.engine.other")
        }
    }

    /// "OpenAI · API · gpt-5": the provider, how it answers, the model.
    static func line(_ model: AssistantModel) -> String {
        let name = model.model ?? (model.engine == .api ? nil : string("models.plan_default"))
        return [model.providerName, engine(model.engine), name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// "Sign in to GitHub": the account the model's plan signs in to.
    static func signIn(_ model: AssistantModel) -> String {
        string("models.sign_in \(account(model))")
    }

    static func account(_ model: AssistantModel) -> String { model.engine.signInAccount ?? model.providerName }

    /// `added`: the model is in the list already, with its sign-in beside these words.
    static func test(_ result: ModelTest, added: Bool) -> String {
        if result.ok { return string("models.test.ok") }
        switch result.error {
        case "refused": return string("models.test.refused \(result.detail ?? "")")
        case "timeout": return string("models.test.timeout")
        case "sign_in": return string(added ? "models.test.sign_in_added" : "models.test.sign_in")
        case "installing": return string("models.error.installing")
        case "unavailable": return string("models.test.unavailable")
        case "not_available": return string("models.error.not_available")
        default: return result.detail.flatMap { $0.isEmpty ? nil : $0 } ?? string("models.test.other")
        }
    }

    /// What the hub refused, said for the user; `nil` for an error the shared row explains.
    static func message(_ error: APIError) -> String? {
        switch error {
        case .notFound, .disabled: string("models.error.off")
        case .server(409, "exists"?, _): string("models.error.exists")
        case .server(409, "too_many"?, _): string("models.error.too_many")
        case .server(409, "not_available"?, _): string("models.error.not_available")
        case .server(409, "answering"?, _): string("models.error.answering")
        case .server(409, "off"?, _): string("models.error.is_off")
        case .server(409, "installing"?, _): string("models.error.installing")
        case .upstream: string("models.error.upstream")
        // The hub says in the app's language why an address is refused, and what to type instead.
        case .invalid(field: "base_url"?, let detail) where !detail.isEmpty: detail
        case .invalid: string("models.error.invalid")
        default: nil
        }
    }
}

/// A notice for what the hub refused, or the shared error row with its retry.
struct ModelsErrorRow: View {
    let error: APIError
    let retry: @MainActor () -> Void

    var body: some View {
        if let text = ModelsCopy.message(error) {
            SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: text)
        } else {
            SettingsErrorRow(error: error, retry: retry)
        }
    }
}
