import Foundation

/// How a model answers (hub-api.md §36): the provider's API, a Claude plan, a ChatGPT plan, a
/// GitHub Copilot plan.
public enum ModelEngine: String, LenientEnum, CaseIterable {
    case api
    case claudePlan = "subscription"
    case chatGPTPlan = "chatgpt-subscription"
    case copilotPlan = "copilot-subscription"
    case unknown

    public static var unknownValue: ModelEngine { .unknown }

    /// The account a plan signs in to with a code, one login per server; `nil` for the others.
    public var signInAccount: String? {
        switch self {
        case .chatGPTPlan: "ChatGPT"
        case .copilotPlan: "GitHub"
        case .api, .claudePlan, .unknown: nil
        }
    }

    /// GitHub Copilot has no API: no key could take over from the plan.
    public var takesAPIKey: Bool { self != .copilotPlan }
}

/// A provider a model may be added for, as this hub can run it.
public struct ModelProvider: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// What this hub can run for it; never empty.
    public var engines: [ModelEngine]
    public var needsKey: Bool
    /// A server of the user's own: the form asks its address.
    public var local: Bool
    public var defaultURL: String?
    public var modelRequired: Bool
    public var defaultModel: String?

    public init(
        id: String, name: String, engines: [ModelEngine] = [.api], needsKey: Bool = true, local: Bool = false,
        defaultURL: String? = nil, modelRequired: Bool = true, defaultModel: String? = nil
    ) {
        self.id = id
        self.name = name
        self.engines = engines
        self.needsKey = needsKey
        self.local = local
        self.defaultURL = defaultURL
        self.modelRequired = modelRequired
        self.defaultModel = defaultModel
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil ?? id
        let listed = (try? c.decodeIfPresent([ModelEngine].self, forKey: .engines)) ?? nil ?? []
        let engines = listed.filter { $0 != .unknown }
        guard listed.isEmpty || !engines.isEmpty else {
            throw DecodingError.dataCorruptedError(
                forKey: .engines, in: c, debugDescription: "Answers only in ways a later version of the app knows.")
        }
        self.engines = engines.isEmpty ? [.api] : engines
        needsKey = (try? c.decodeIfPresent(Bool.self, forKey: .needsKey)) ?? nil ?? false
        local = (try? c.decodeIfPresent(Bool.self, forKey: .local)) ?? nil ?? false
        defaultURL = (try? c.decodeIfPresent(String.self, forKey: .defaultURL)) ?? nil
        modelRequired = (try? c.decodeIfPresent(Bool.self, forKey: .modelRequired)) ?? nil ?? true
        defaultModel = (try? c.decodeIfPresent(String.self, forKey: .defaultModel)) ?? nil
    }

    enum CodingKeys: String, CodingKey {
        case id, name, engines, local
        case needsKey = "needs_key"
        case defaultURL = "default_url"
        case modelRequired = "model_required"
        case defaultModel = "default_model"
    }
}

/// A model the assistant may answer with: the server's own (`.env`) or one added in the app. No
/// key or token ever comes back: `hasAPIKey` and `signedIn` say whether there is one.
public struct AssistantModel: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var provider: String
    public var providerName: String
    public var engine: ModelEngine
    /// `nil`: the plan's own default model.
    public var model: String?
    public var baseURL: String?
    /// `server` (set in `.env`: turned off and on here, never removed) or `app`.
    public var source: String
    public var active: Bool
    public var hasAPIKey: Bool
    /// A plan's sign-in; `nil` for an API model.
    public var signedIn: Bool?
    public var removable: Bool
    /// The server's model turned off: listed, not offered, not pickable.
    public var off: Bool

    public init(
        id: String, label: String, provider: String, providerName: String, engine: ModelEngine = .api, model: String? = nil,
        baseURL: String? = nil, source: String = "app", active: Bool = false, hasAPIKey: Bool = false, signedIn: Bool? = nil,
        removable: Bool = true, off: Bool = false
    ) {
        self.off = off
        self.id = id
        self.label = label
        self.provider = provider
        self.providerName = providerName
        self.engine = engine
        self.model = model
        self.baseURL = baseURL
        self.source = source
        self.active = active
        self.hasAPIKey = hasAPIKey
        self.signedIn = signedIn
        self.removable = removable
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        provider = (try? c.decodeIfPresent(String.self, forKey: .provider)) ?? nil ?? ""
        model = (try? c.decodeIfPresent(String.self, forKey: .model)) ?? nil
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? nil ?? model ?? provider
        providerName = (try? c.decodeIfPresent(String.self, forKey: .providerName)) ?? nil ?? provider
        engine = (try? c.decodeIfPresent(ModelEngine.self, forKey: .engine)) ?? nil ?? .unknown
        baseURL = (try? c.decodeIfPresent(String.self, forKey: .baseURL)) ?? nil
        source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? nil ?? "app"
        active = (try? c.decodeIfPresent(Bool.self, forKey: .active)) ?? nil ?? false
        hasAPIKey = (try? c.decodeIfPresent(Bool.self, forKey: .hasAPIKey)) ?? nil ?? false
        signedIn = (try? c.decodeIfPresent(Bool.self, forKey: .signedIn)) ?? nil
        removable = (try? c.decodeIfPresent(Bool.self, forKey: .removable)) ?? nil ?? false
        off = (try? c.decodeIfPresent(Bool.self, forKey: .off)) ?? nil ?? false
    }

    enum CodingKeys: String, CodingKey {
        case id, label, provider, engine, model, source, active, removable, off
        case providerName = "provider_name"
        case baseURL = "base_url"
        case hasAPIKey = "has_api_key"
        case signedIn = "signed_in"
    }

    public var isServers: Bool { source == "server" }

    /// A ChatGPT or GitHub Copilot plan whose login the server does not have yet.
    public var needsSignIn: Bool { engine.signInAccount != nil && signedIn == false }
}

/// `GET /models`: the server's model first, the one answering, the providers this hub runs.
public struct ModelsPage: Codable, Hashable, Sendable {
    public var active: String
    /// Who does what; `nil` from a server without roles (its background work follows the chat's model).
    public var roles: ModelRoles?
    public var providers: [ModelProvider]
    public var models: [AssistantModel]

    public init(
        active: String = "server", roles: ModelRoles? = nil, providers: [ModelProvider] = [], models: [AssistantModel] = []
    ) {
        self.active = active
        self.roles = roles
        self.providers = providers
        self.models = models
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        providers = (try? c.decodeIfPresent([Lenient<ModelProvider>].self, forKey: .providers))?.compactMap(\.value) ?? []
        let models = (try? c.decodeIfPresent([Lenient<AssistantModel>].self, forKey: .models))?.compactMap(\.value) ?? []
        roles = (try? c.decodeIfPresent(ModelRoles.self, forKey: .roles)) ?? nil
        let listed = (try? c.decodeIfPresent(String.self, forKey: .active)) ?? nil
        let active = listed ?? models.first(where: \.active)?.id ?? "server"
        self.active = active
        self.models = models.map { model in
            var copy = model
            copy.active = model.id == active
            return copy
        }
    }

    enum CodingKeys: String, CodingKey {
        case active, roles, providers, models
    }

    public var activeModel: AssistantModel? { models.first { $0.id == active } }

    /// What the chat's switch offers: the server's own drops out once turned off.
    public var choices: [AssistantModel] { models.filter { !$0.off || $0.active } }

    /// Two choices at least: with one, there is nothing to switch.
    public var hasChoice: Bool { choices.count >= 2 }

    /// What the background work may be given: every model that is on.
    public var backgroundChoices: [AssistantModel] { models.filter { !$0.off } }
}

public struct ModelResponse: Codable, Hashable, Sendable {
    public var model: AssistantModel

    public init(model: AssistantModel) {
        self.model = model
    }
}

/// `POST /models` and `POST /models/test`: a model as the form describes it. The key and the
/// token go to the hub once and are forgotten here.
public struct NewModel: Codable, Hashable, Sendable {
    public var provider: String
    public var engine: ModelEngine
    public var model: String?
    public var label: String?
    public var apiKey: String?
    public var token: String?
    public var baseURL: String?

    public init(
        provider: String, engine: ModelEngine = .api, model: String? = nil, label: String? = nil, apiKey: String? = nil,
        token: String? = nil, baseURL: String? = nil
    ) {
        self.provider = provider
        self.engine = engine
        self.model = model
        self.label = label
        self.apiKey = apiKey
        self.token = token
        self.baseURL = baseURL
    }

    enum CodingKeys: String, CodingKey {
        case provider, engine, model, label, token
        case apiKey = "api_key"
        case baseURL = "base_url"
    }
}

/// What one short question to a model found.
public struct ModelTest: Codable, Hashable, Sendable {
    public var ok: Bool
    /// `refused`, `timeout`, `sign_in`, `installing`, `unavailable`, or one a later hub adds.
    public var error: String?
    /// The provider's own reason, as the hub got it (English).
    public var detail: String?

    public init(ok: Bool, error: String? = nil, detail: String? = nil) {
        self.ok = ok
        self.error = error
        self.detail = detail
    }
}

public struct ModelTestResponse: Codable, Hashable, Sendable {
    public var test: ModelTest

    public init(test: ModelTest) {
        self.test = test
    }
}

/// A ChatGPT or GitHub Copilot plan's device code: the page to open and the code to type there, or that the server is
/// signed in already.
public struct ModelSignIn: Codable, Hashable, Sendable {
    public var signedIn: Bool
    public var url: URL?
    public var code: String?

    public init(signedIn: Bool, url: URL? = nil, code: String? = nil) {
        self.signedIn = signedIn
        self.url = url
        self.code = code
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        signedIn = (try? c.decodeIfPresent(Bool.self, forKey: .signedIn)) ?? nil ?? false
        let raw = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? nil
        url = raw.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
        code = (try? c.decodeIfPresent(String.self, forKey: .code)) ?? nil
    }

    enum CodingKeys: String, CodingKey {
        case url, code
        case signedIn = "signed_in"
    }
}

public struct ModelSignInResponse: Codable, Hashable, Sendable {
    public var signIn: ModelSignIn

    public init(signIn: ModelSignIn) {
        self.signIn = signIn
    }

    enum CodingKeys: String, CodingKey {
        case signIn = "sign_in"
    }
}

/// `PUT /models/active`.
public struct ModelPick: Codable, Hashable, Sendable {
    public var id: String

    public init(id: String) {
        self.id = id
    }
}

/// Who does what (hub-api.md §36): the chat answers with the model picked; the background work
/// (the server's own model calls) follows it while `background` is `nil`, or goes to the model named.
public struct ModelRoles: Codable, Hashable, Sendable {
    public var background: String?

    public init(background: String? = nil) {
        self.background = background
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        background = (try? c.decodeIfPresent(String.self, forKey: .background)) ?? nil
    }

    /// `null` is sent as such: it sets the background back to the chat's model.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let background {
            try c.encode(background, forKey: .background)
        } else {
            try c.encodeNil(forKey: .background)
        }
    }

    enum CodingKeys: String, CodingKey {
        case background
    }
}

/// `PUT /models/server`: the server's own model turned off or on again.
public struct ModelSwitch: Codable, Hashable, Sendable {
    public var on: Bool

    public init(on: Bool) {
        self.on = on
    }
}
