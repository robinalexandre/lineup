import Foundation
import HubCore

extension MockServer {
    /// `/models` (hub-api.md §36): the demo keeps the list and the one picked; a test answers
    /// at once, a ChatGPT plan's sign-in gives a fixed code.
    func modelsRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        switch (request.method, parts.count) {
        case ("GET", 1):
            return .json(db.models)
        case ("POST", 1):
            let wanted = try request.decode(NewModel.self)
            guard let provider = db.models.providers.first(where: { $0.id == wanted.provider }) else {
                throw .invalid(field: "provider", detail: "provider is not one this server knows.")
            }
            if wanted.engine == .api, provider.needsKey, (wanted.apiKey ?? "").isEmpty {
                throw .invalid(field: "api_key", detail: "api_key is required.")
            }
            let model = AssistantModel(
                id: "mdl_\(String(format: "%08x", db.models.models.count + 0xA0))",
                label: wanted.label ?? "\(provider.name) \(wanted.model ?? "")".trimmingCharacters(in: .whitespaces),
                provider: provider.id, providerName: provider.name, engine: wanted.engine, model: wanted.model,
                baseURL: wanted.baseURL, hasAPIKey: !(wanted.apiKey ?? "").isEmpty,
                signedIn: wanted.engine == .api ? nil : wanted.engine == .claudePlan)
            db.models.models.append(model)
            return .json(ModelResponse(model: model), status: 201)
        case ("POST", 2) where parts[1] == "test":
            _ = try request.decode(NewModel.self)
            return .json(ModelTestResponse(test: ModelTest(ok: true)))
        case ("PUT", 2) where parts[1] == "active":
            let id = try request.decode(ModelPick.self).id
            guard db.models.models.contains(where: { $0.id == id }) else { throw .notFound }
            db.models.active = id
            for index in db.models.models.indices { db.models.models[index].active = db.models.models[index].id == id }
            return .json(db.models)
        case ("POST", 3) where parts[2] == "test":
            guard db.models.models.contains(where: { $0.id == parts[1] }) else { throw .notFound }
            return .json(ModelTestResponse(test: ModelTest(ok: true)))
        case ("POST", 3) where parts[2] == "sign-in":
            guard let model = db.models.models.first(where: { $0.id == parts[1] }) else { throw .notFound }
            guard model.engine == .chatGPTPlan else {
                throw .server(status: 409, code: "not_available", detail: "Only a ChatGPT plan signs in here.")
            }
            return .json(
                ModelSignInResponse(
                    signIn: ModelSignIn(signedIn: false, url: URL(string: "https://auth.openai.com/codex/device"), code: "K7QX-4MPA")))
        case ("DELETE", 2):
            guard parts[1] != "server" else {
                throw .server(status: 409, code: "not_removable", detail: "The server's own model stays listed.")
            }
            db.models.models.removeAll { $0.id == parts[1] }
            if db.models.active == parts[1] {
                db.models.active = "server"
                for index in db.models.models.indices { db.models.models[index].active = db.models.models[index].id == "server" }
            }
            return .noContent
        default:
            throw .notFound
        }
    }
}
