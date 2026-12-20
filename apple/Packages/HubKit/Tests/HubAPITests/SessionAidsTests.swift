import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("The message box's menus: commands and skills, saved prompts")
struct SessionAidsTests {
    private let session = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"

    private func json(_ data: Data?) -> [String: Any] {
        guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    @Test("The routes name the session, one segment, and send what the hub reads")
    func routes() {
        #expect(Routes.SessionAids.slashCommands(session: "s/1").routeDescription == "GET /sessions/s%2F1/slash-commands")
        #expect(Routes.SessionAids.savedPrompts().routeDescription == "GET /sessions/remote/saved-prompts")
        let all = Routes.SessionAids.saveSavedPrompts(SavedPromptsSave(repo: nil, prompts: [SavedPrompt(label: " Fr ", text: " Réponds en français. ")]))
        #expect(all.routeDescription == "PUT /sessions/remote/saved-prompts")
        let body = json(all.body)
        #expect(body["repo"] is NSNull)
        let prompts = body["prompts"] as? [[String: Any]]
        #expect(prompts?.first as NSDictionary? == ["label": "Fr", "text": "Réponds en français."])
        let kept = SavedPrompt(serverID: "sp_00000001", text: "Hi")
        let repo = Routes.SessionAids.saveSavedPrompts(SavedPromptsSave(repo: "widgets", prompts: [kept]))
        #expect(json(repo.body)["repo"] as? String == "widgets")
        #expect(((json(repo.body)["prompts"] as? [[String: Any]])?.first?["id"]) as? String == "sp_00000001")
    }

    @Test("A menu is read leniently: a bad name or a kind this app does not know is skipped, a description is one plain line")
    func decodingMenu() throws {
        let body = #"""
            {"session_id": "s", "agent": "claude", "token": "/", "reported_at": "2026-12-19T10:00:00Z", "later": 1,
             "items": [{"name": "ship", "kind": "skill", "scope": "project", "description": "Open the\n<b>pull</b>\trequest"},
                       {"name": "has space", "kind": "skill", "scope": "user"},
                       {"name": "$(x)", "kind": "command", "scope": "user"},
                       {"name": "later", "kind": "macro", "scope": "user"},
                       {"name": "tools:lint", "kind": "skill", "scope": "plugin"},
                       {"kind": "skill"}]}
            """#
        let menu = try HubJSON.decode(SlashMenu.self, from: Data(body.utf8))
        #expect(menu.token == "/" && menu.items.map(\.name) == ["ship", "tools:lint"])
        #expect(menu.items[0].description == "Open the <b>pull</b> request")
        let long = try HubJSON.decode(SlashItem.self, from: Data(#"{"name": "a", "kind": "command", "scope": "user", "description": "\#(String(repeating: "x", count: 500))"}"#.utf8))
        #expect(long.description?.count == 200)
        let none = try HubJSON.decode(SlashMenu.self, from: Data(#"{"token": "!"}"#.utf8))
        #expect(none.token == nil && none.items.isEmpty)
    }

    @Test("Saved prompts are read with their limits, and a page replaces one list at a time")
    func decodingPrompts() throws {
        let body = #"""
            {"all": [{"id": "sp_1", "label": "Fr", "text": "Réponds en français.", "space": "perso"}, {"id": "", "text": "x"}, {"label": "no id", "text": "x"}],
             "repos": [{"repo": "widgets", "prompts": [{"id": "sp_2", "label": "", "text": "Review\nthe diff", "space": "pro"}]}, {"prompts": []}],
             "limits": {"per_scope": 3, "repos": 5, "text": 100, "label": 10}}
            """#
        let page = try HubJSON.decode(SavedPromptsPage.self, from: Data(body.utf8))
        #expect(page.all.map(\.id) == ["sp_1"] && page.repos.map(\.repo) == ["widgets"])
        #expect(page.limits == SavedPromptLimits(perScope: 3, repos: 5, text: 100, label: 10))
        #expect(page.prompts(for: "widgets").first?.title == "Review")
        #expect(page.prompts(for: "other").isEmpty)
        let replaced = page.replacing(repo: "gadgets", with: [SavedPrompt(text: "New")]).replacing(repo: "widgets", with: [])
        #expect(replaced.repos.map(\.repo) == ["gadgets"] && replaced.all == page.all)
        #expect(page.replacing(repo: nil, with: []).all.isEmpty)
        #expect(!SavedPrompt(label: String(repeating: "l", count: 11), text: "x").isValid(limits: page.limits))
        #expect(!SavedPrompt(text: "  ").isValid() && SavedPrompt(text: "ok").isValid())
        let older = try HubJSON.decode(SavedPromptsPage.self, from: Data("{}".utf8))
        #expect(older.limits == SavedPromptLimits())
    }

    @Test("The menus need their features, and the runner has to say it reads commands")
    func gating() {
        #expect(HubAbout(features: ["sessions", "sessions_slash"]).readsSlashCommands)
        #expect(!HubAbout(features: ["sessions"]).readsSlashCommands && !HubAbout().readsSlashCommands)
        #expect(HubAbout(features: ["sessions", "sessions_saved_prompts"]).keepsSavedPrompts)
        #expect(!HubAbout().keepsSavedPrompts)
        #expect(HubFeature(rawValue: "sessions_slash") == .sessionsSlash)
        #expect(HubFeature(rawValue: "sessions_saved_prompts") == .sessionsSavedPrompts)
        #expect(!AgentSupports.everything.slash)
        let supports = try? HubJSON.decode(AgentSupports.self, from: Data(#"{"prompts": true, "slash": true}"#.utf8))
        #expect(supports?.slash == true)
    }

    // MARK: The mock hub

    @Test("The mock hub lists the commands for Claude Code, and its description stays text")
    func mockMenu() async throws {
        let mock = MockHubClient()
        let menu = try await mock.send(Routes.SessionAids.slashCommands(session: session))
        #expect(menu.token == "/" && menu.items.first?.scope == .builtin)
        #expect(menu.items.contains { $0.name == "ship" && $0.description?.contains("<b>") == true })
        await #expect(throws: APIError.self) { try await mock.send(Routes.SessionAids.slashCommands(session: "nope")) }
    }

    @Test("The mock hub keeps saved prompts per repository and for all, and refuses a key")
    func mockSaved() async throws {
        let mock = MockHubClient()
        let page = try await mock.send(Routes.SessionAids.savedPrompts())
        #expect(page.all.count == 1 && page.repos.first?.repo == "importer")
        let saved = try await mock.send(
            Routes.SessionAids.saveSavedPrompts(SavedPromptsSave(repo: "importer", prompts: page.prompts(for: "importer") + [SavedPrompt(label: "", text: "Write the tests first")])))
        #expect(saved.prompts.count == 2 && saved.prompts.allSatisfy { $0.serverID != nil })
        #expect(saved.prompts.last?.title == "Write the tests first")
        do {
            _ = try await mock.send(Routes.SessionAids.saveSavedPrompts(SavedPromptsSave(repo: nil, prompts: [SavedPrompt(text: "token ghp_abc")])))
            Issue.record("the key was kept")
        } catch {
            #expect(error.code == "secret")
        }
        do {
            _ = try await mock.send(Routes.SessionAids.saveSavedPrompts(SavedPromptsSave(repo: nil, prompts: [SavedPrompt(text: "")])))
            Issue.record("an empty prompt was kept")
        } catch {
            #expect(error.code == "invalid")
        }
        let again = try await mock.send(Routes.SessionAids.savedPrompts())
        #expect(again.prompts(for: "importer").count == 2)
        _ = try await mock.send(Routes.SessionAids.saveSavedPrompts(SavedPromptsSave(repo: "importer", prompts: [])))
        #expect(try await mock.send(Routes.SessionAids.savedPrompts()).repos.isEmpty)
    }
}
