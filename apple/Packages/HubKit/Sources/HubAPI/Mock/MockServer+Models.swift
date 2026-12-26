import Foundation
import HubCore

extension MockServer {
    /// `/models` (hub-api.md §36): the demo keeps the list and the one picked; a test answers
    /// at once, a ChatGPT or GitHub Copilot plan's sign-in gives a fixed code.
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
        case ("PUT", 2) where parts[1] == "server":
            try turnServer(on: request.decode(ModelSwitch.self).on)
            return .json(db.models)
        case ("PUT", 2) where parts[1] == "roles":
            let id = try request.decode(ModelRoles.self).background
            if let id {
                guard let model = db.models.models.first(where: { $0.id == id }) else { throw .notFound }
                guard !model.off else {
                    throw .server(status: 409, code: "off", detail: "The server's model is turned off: turn it on first.")
                }
            }
            db.models.roles = ModelRoles(background: id)
            return .json(db.models)
        case ("PUT", 2) where parts[1] == "active":
            let id = try request.decode(ModelPick.self).id
            guard let model = db.models.models.first(where: { $0.id == id }) else { throw .notFound }
            guard !model.off else {
                throw .server(status: 409, code: "off", detail: "The server's model is turned off: turn it on first.")
            }
            db.models.active = id
            for index in db.models.models.indices { db.models.models[index].active = db.models.models[index].id == id }
            return .json(db.models)
        case ("POST", 3) where parts[2] == "test":
            guard db.models.models.contains(where: { $0.id == parts[1] }) else { throw .notFound }
            return .json(ModelTestResponse(test: ModelTest(ok: true)))
        case ("POST", 3) where parts[2] == "sign-in":
            guard let model = db.models.models.first(where: { $0.id == parts[1] }) else { throw .notFound }
            guard model.engine.signInAccount != nil else {
                throw .server(status: 409, code: "not_available", detail: "Only a ChatGPT or GitHub Copilot plan signs in here.")
            }
            let page = model.engine == .copilotPlan ? "https://github.com/login/device" : "https://auth.openai.com/codex/device"
            return .json(
                ModelSignInResponse(signIn: ModelSignIn(signedIn: false, url: URL(string: page), code: "K7QX-4MPA")))
        case ("DELETE", 2):
            guard parts[1] != "server" else {
                try turnServer(on: false)
                return .noContent
            }
            db.models.models.removeAll { $0.id == parts[1] }
            if db.models.roles?.background == parts[1] { db.models.roles = ModelRoles() }
            if db.models.active == parts[1] {
                db.models.active = "server"
                for index in db.models.models.indices {
                    db.models.models[index].active = db.models.models[index].id == "server"
                    if db.models.models[index].id == "server" { db.models.models[index].off = false }
                }
            }
            return .noContent
        default:
            throw .notFound
        }
    }

    /// The server's own model turned off or on again; never while it answers.
    private func turnServer(on: Bool) throws(APIError) {
        guard on || db.models.active != "server" else {
            throw .server(status: 409, code: "answering", detail: "The server's model answers now: pick another model first.")
        }
        for index in db.models.models.indices where db.models.models[index].id == "server" {
            db.models.models[index].off = !on
        }
        if !on, db.models.roles?.background == "server" { db.models.roles = ModelRoles() }
    }
}
