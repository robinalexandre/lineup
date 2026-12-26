import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("The models that may answer, and the one that does (§36)")
struct ModelsTests {
    @Test("Each route, the key only in the body that adds or tests a model")
    func endpoints() throws {
        #expect(Routes.Models.list().method == .get)
        #expect(Routes.Models.list().path == "/models")
        let form = NewModel(provider: "openai", model: "gpt-test", apiKey: "sk-test-0123456789")
        let add = Routes.Models.add(form)
        #expect(add.method == .post && add.path == "/models" && add.idempotencyKey != nil)
        let sent = bodyObject(add.body) as? [String: String]
        #expect(sent == ["provider": "openai", "engine": "api", "model": "gpt-test", "api_key": "sk-test-0123456789"])
        #expect(Routes.Models.test(form).path == "/models/test")
        #expect(Routes.Models.test(id: "mdl_1a2b3c4d").path == "/models/mdl_1a2b3c4d/test")
        let pick = Routes.Models.pick("server")
        #expect(pick.method == .put && pick.path == "/models/active")
        #expect(bodyObject(pick.body) as? [String: String] == ["id": "server"])
        #expect(Routes.Models.signIn("mdl_1a2b3c4d").path == "/models/mdl_1a2b3c4d/sign-in")
        #expect(Routes.Models.remove("mdl_1a2b3c4d").method == .delete)
        let turn = Routes.Models.turnServer(on: false)
        #expect(turn.method == .put && turn.path == "/models/server")
        #expect(bodyObject(turn.body) as? [String: Bool] == ["on": false])
    }

    @Test("The server's model turned off stays listed and drops out of the chat's switch")
    func serverOff() throws {
        let json = Data(
            #"""
            {"active": "mdl_1a2b3c4d",
             "models": [{"id": "server", "label": "Anthropic (Claude) claude-sonnet-5-6", "provider": "anthropic",
                         "source": "server", "off": true},
                        {"id": "mdl_1a2b3c4d", "label": "Work", "provider": "openai", "source": "app"},
                        {"id": "mdl_2b3c4d5e", "label": "Home", "provider": "ollama", "source": "app"}]}
            """#.utf8)
        let page = try HubJSON.decoder().decode(ModelsPage.self, from: json)
        #expect(page.models.count == 3 && page.models[0].off && !page.models[1].off)
        #expect(page.choices.map(\.id) == ["mdl_1a2b3c4d", "mdl_2b3c4d5e"] && page.hasChoice)
        var single = page
        single.models.removeLast()
        #expect(!single.hasChoice)
    }

    @Test("The list decodes leniently: an odd model is skipped, an unknown engine kept as unknown")
    func decoding() throws {
        let json = Data(
            #"""
            {"active": "mdl_1a2b3c4d",
             "providers": [{"id": "openai", "name": "OpenAI", "engines": ["api", "chatgpt-subscription", "later"],
                            "needs_key": true, "local": false, "default_url": null, "model_required": true, "default_model": null},
                           {"id": "new"},
                           {"id": "github-copilot", "engines": ["copilot-subscription"], "needs_key": false, "model_required": false},
                           {"id": "later", "engines": ["quantum"]}],
             "models": [{"id": "server", "label": "Anthropic (Claude) claude-sonnet-5-6", "provider": "anthropic",
                         "provider_name": "Anthropic (Claude)", "engine": "api", "model": "claude-sonnet-5-6", "base_url": null,
                         "source": "server", "active": false, "has_api_key": true, "signed_in": null, "removable": false},
                        {"nope": 1},
                        {"id": "mdl_1a2b3c4d", "label": "ChatGPT", "provider": "openai", "provider_name": "OpenAI",
                         "engine": "chatgpt-subscription", "model": null, "source": "app", "active": true,
                         "has_api_key": false, "signed_in": false, "removable": true, "later_field": 3},
                        {"id": "mdl_99999999", "provider": "x", "engine": "quantum"}]}
            """#.utf8)
        let page = try HubJSON.decoder().decode(ModelsPage.self, from: json)
        #expect(page.models.map(\.id) == ["server", "mdl_1a2b3c4d", "mdl_99999999"])
        #expect(page.activeModel?.label == "ChatGPT")
        #expect(page.models[0].isServers && !page.models[0].removable && !page.models[0].active)
        #expect(page.models[1].needsSignIn && page.models[1].model == nil)
        #expect(page.models[2].engine == .unknown)
        // One that answers only in ways this version doesn't know is left out, never offered as an API.
        #expect(page.providers.map(\.id) == ["openai", "new", "github-copilot"])
        #expect(page.providers.map(\.engines) == [[.api, .chatGPTPlan], [.api], [.copilotPlan]])
        #expect(page.hasChoice)
    }

    @Test("A GitHub Copilot plan signs in to GitHub and takes no key")
    func copilot() async throws {
        #expect(ModelEngine.copilotPlan.signInAccount == "GitHub" && !ModelEngine.copilotPlan.takesAPIKey)
        #expect(ModelEngine.chatGPTPlan.signInAccount == "ChatGPT" && ModelEngine.chatGPTPlan.takesAPIKey)
        #expect(ModelEngine.api.signInAccount == nil && ModelEngine.claudePlan.signInAccount == nil)
        let mock = fixedMock()
        let added = try await mock.send(Routes.Models.add(NewModel(provider: "github-copilot", engine: .copilotPlan))).model
        #expect(added.needsSignIn && added.model == nil)
        let signIn = try await mock.send(Routes.Models.signIn(added.id)).signIn
        #expect(signIn.url?.host == "github.com" && signIn.code != nil)
        await #expect(throws: APIError.self) { try await mock.send(Routes.Models.signIn("server")) }
    }

    @Test("Who does what: roles read when the server sends them, null sent as such to follow the chat")
    func roles() async throws {
        let set = Routes.Models.setBackground("mdl_1a2b3c4d")
        #expect(set.method == .put && set.path == "/models/roles")
        #expect(bodyObject(set.body) as? [String: String] == ["background": "mdl_1a2b3c4d"])
        let back = bodyObject(Routes.Models.setBackground(nil).body) as? [String: Any]
        #expect(back?.keys.sorted() == ["background"] && back?["background"] is NSNull)

        let older = try HubJSON.decoder().decode(ModelsPage.self, from: Data(#"{"active": "server", "models": []}"#.utf8))
        #expect(older.roles == nil)
        let newer = try HubJSON.decoder().decode(
            ModelsPage.self,
            from: Data(#"{"active": "server", "roles": {"chat": "server", "background": "mdl_1a2b3c4d"}, "models": []}"#.utf8))
        #expect(newer.roles?.background == "mdl_1a2b3c4d")

        let mock = fixedMock()
        let start = try await mock.send(Routes.Models.list())
        #expect(start.roles == ModelRoles() && start.backgroundChoices.count == start.models.count)
        let local = try #require(start.models.first { !$0.isServers })
        #expect(try await mock.send(Routes.Models.setBackground(local.id)).roles?.background == local.id)
        await #expect(throws: APIError.self) { try await mock.send(Routes.Models.setBackground("mdl_00000000")) }
        _ = try await mock.send(Routes.Models.remove(local.id))
        #expect(try await mock.send(Routes.Models.list()).roles?.background == nil)
    }

    @Test("A sign-in page is taken over https only")
    func signIn() throws {
        let good = Data(#"{"sign_in": {"signed_in": false, "url": "https://auth.openai.com/codex/device", "code": "AB-12"}}"#.utf8)
        #expect(try HubJSON.decoder().decode(ModelSignInResponse.self, from: good).signIn.url?.host == "auth.openai.com")
        let plain = Data(#"{"sign_in": {"signed_in": false, "url": "http://example.com", "code": "AB-12"}}"#.utf8)
        #expect(try HubJSON.decoder().decode(ModelSignInResponse.self, from: plain).signIn.url == nil)
    }

    @Test("The mock hub adds, picks and removes, and turns the server's model off, never while it answers")
    func mock() async throws {
        let mock = fixedMock()
        let start = try await mock.send(Routes.Models.list())
        #expect(start.active == "server" && start.hasChoice)
        await #expect(throws: APIError.self) { try await mock.send(Routes.Models.turnServer(on: false)) }
        let added = try await mock.send(Routes.Models.add(NewModel(provider: "mistral", model: "mistral-large-latest", apiKey: "sk-test-0123456789"))).model
        #expect(added.hasAPIKey)
        let picked = try await mock.send(Routes.Models.pick(added.id))
        #expect(picked.activeModel?.id == added.id)
        let off = try await mock.send(Routes.Models.turnServer(on: false))
        #expect(off.models.first?.off == true && !off.choices.contains { $0.id == "server" })
        await #expect(throws: APIError.self) { try await mock.send(Routes.Models.pick("server")) }
        _ = try await mock.send(Routes.Models.remove(added.id))
        let after = try await mock.send(Routes.Models.list())
        #expect(after.active == "server" && after.models.first?.off == false)
    }

    @Test("The route names its feature, so an older hub's 404 hides the screen")
    func feature() async {
        #expect(HubFeature(rootPath: "/models") == .models)
        #expect(HubFeature(rawValue: "models") == .models)
        let mock = MockHubClient(options: MockOptions(failures: [MockFailure("GET /models", .notFound)]))
        let seen = FeatureEvents()
        let client = FeatureWatchingClient(mock) { feature, served in await seen.add(feature, served) }
        _ = try? await client.send(Routes.Models.list())
        #expect(await seen.events == [FeatureEvents.Event(feature: .models, served: false)])
    }
}
