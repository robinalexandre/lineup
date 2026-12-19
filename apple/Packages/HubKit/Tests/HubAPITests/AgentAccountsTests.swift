import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("A computer's accounts per agent")
struct AgentAccountsTests {
    private static let json = #"""
        {"machine": "mac", "runner": "ready", "reported_at": "2026-12-19T10:00:00Z", "auto": true,
         "agents": [
           {"agent": "claude", "accounts": [
             {"id": "default", "label": null, "active": true, "signed_in": true, "limited_until": null},
             {"id": "work", "label": "Work", "active": false, "signed_in": false,
              "limited_until": "2026-12-19T15:00:00Z", "path": "/Users/me/.claude-work", "email": "me@example.com"},
             {"label": "no id"}, 7]},
           {"agent": "codex", "accounts": [{"id": "default", "active": true}]},
           {"agent": "gemini", "accounts": []}, {"accounts": [{"id": "x"}]}],
         "events": [{"at": "2026-12-19T09:00:00Z", "kind": "auto_switch", "agent": "claude", "from": "default",
                     "to": "work", "resets_at": "2026-12-19T14:00:00Z"},
                    {"at": "2026-12-19T09:30:00Z", "kind": "later"}, {"kind": "auto_switch"}],
         "requests": [{"id": "ac_1", "kind": "switch", "target": "claude:work", "state": "refused", "code": "not_found"},
                      {"id": "ac_2", "kind": "scan", "state": "sent"}]}
        """#

    private func decoded() throws -> AgentAccounts {
        try HubJSON.decode(AgentAccounts.self, from: Data(Self.json.utf8))
    }

    @Test("A view reads each agent's accounts, ids and labels only; a bad item or agent is dropped")
    func view() throws {
        let view = try decoded()
        #expect(view.canAsk && view.auto == true)
        #expect(view.agents.map(\.agent) == ["claude", "codex"])
        let claude = try #require(view.agents.first)
        #expect(claude.accounts.map(\.id) == ["default", "work"])
        #expect(claude.accounts[0].label == nil && claude.accounts[0].active && claude.accounts[0].signedIn == true)
        #expect(claude.accounts[1].label == "Work" && claude.accounts[1].signedIn == false && claude.accounts[1].limitedUntil != nil)
        #expect(view.hasSeveral && !claude.isSingle && view.agents[1].isSingle)
        #expect(view.accounts(of: "claude").count == 2 && view.accounts(of: "none").isEmpty)
    }

    @Test("Nothing the hub never sends is kept: no path, no email")
    func nothingPrivate() throws {
        let data = try HubJSON.encoder().encode(try decoded())
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("/Users") && !text.contains("example.com"))
    }

    @Test("Events say what the runner did by itself, and an unknown kind is read as other")
    func events() throws {
        let view = try decoded()
        #expect(view.events.count == 2)
        #expect(view.events[0].kind == .autoSwitch && view.events[0].from == "default" && view.events[0].to == "work")
        #expect(view.events[0].resetsAt != nil)
        #expect(view.events[1].kind == .other)
    }

    @Test("Requests are found by kind and target, and a waiting one is seen")
    func requests() throws {
        let view = try decoded()
        #expect(view.hasWaitingRequest)
        #expect(view.request("switch", target: AccountRequest.switchTarget(agent: "claude", account: "work"))?.code == "not_found")
        #expect(view.request("switch", target: AccountRequest.switchTarget(agent: "claude", account: "other")) == nil)
        #expect(view.request("scan")?.state.isWaiting == true)
    }

    @Test("A runner that cannot be asked, or an old hub's empty answer, reads as nothing to switch")
    func lenient() throws {
        #expect(!AgentAccounts(machine: "mac", runner: .offline).canAsk)
        let empty = try HubJSON.decode(AgentAccounts.self, from: Data(#"{"runner": "later"}"#.utf8))
        #expect(!empty.canAsk && empty.agents.isEmpty && !empty.hasSeveral && empty.auto == nil && empty.events.isEmpty)
    }

    @Test("The routes name a computer and the switch sends the agent and the account")
    func routes() throws {
        #expect(Routes.AgentAccountsRoutes.view(machine: "mac").path == "/sessions/computers/mac/agent-accounts")
        #expect(Routes.AgentAccountsRoutes.refresh(machine: "mac").path == "/sessions/computers/mac/agent-accounts/refresh")
        let switched = Routes.AgentAccountsRoutes.switchAccount(machine: "my mac", agent: "claude", account: "work")
        #expect(switched.path == "/sessions/computers/my%20mac/agent-accounts/switch")
        #expect(String(decoding: try #require(switched.body), as: UTF8.self) == #"{"account":"work","agent":"claude"}"#)
    }

    @Test("A key given by the caller is kept for a retry; without one the route makes its own")
    func idempotency() {
        let kept = Routes.AgentAccountsRoutes.switchAccount(machine: "mac", agent: "claude", account: "work", idempotencyKey: "k-1")
        #expect(kept.idempotencyKey == "k-1")
        let fresh = Routes.AgentAccountsRoutes.switchAccount(machine: "mac", agent: "claude", account: "work")
        #expect(fresh.idempotencyKey?.isEmpty == false && fresh.idempotencyKey != "k-1")
    }

    @Test("A device that is not trusted is a 403, an account not listed a 404, and a computer offline a 409")
    func refusals() async throws {
        let transport = StubTransport([
            .init(status: 403, json: #"{"detail": "Not a trusted device.", "code": "untrusted_pairing"}"#),
            .init(status: 404, json: #"{"detail": "No such account.", "code": "not_found"}"#),
            .init(status: 409, json: #"{"detail": "mac is not online.", "code": "runner_offline"}"#),
        ])
        let client = makeClient(transport)
        let route = Routes.AgentAccountsRoutes.switchAccount(machine: "mac", agent: "claude", account: "work")
        await #expect(throws: APIError.server(status: 403, code: "untrusted_pairing", detail: "Not a trusted device.")) {
            _ = try await client.send(route)
        }
        await #expect(throws: APIError.notFound) { _ = try await client.send(route) }
        await #expect(throws: APIError.server(status: 409, code: "runner_offline", detail: "mac is not online.")) {
            _ = try await client.send(Routes.AgentAccountsRoutes.refresh(machine: "mac"))
        }
    }

    @Test("A plan reading names the account it was read for, absent for the computer's own")
    func planAccount() throws {
        let usage = try HubJSON.decode(
            PlanUsage.self,
            from: Data(
                #"""
                {"warn_at": 80, "machines": [
                  {"machine": "mac", "observed_at": "2026-12-19T10:00:00Z", "source": "stream", "windows": [], "account": "work"},
                  {"machine": "pc", "observed_at": "2026-12-19T10:00:00Z", "windows": []}]}
                """#.utf8))
        #expect(usage.machines.map(\.account) == ["work", nil])
    }

    @Test("The demo hub lists the accounts, switches one for a trusted device only, and keeps the choice")
    func demo() async throws {
        let client = MockHubClient()
        let machine = try #require(try await client.send(Routes.Sessions.computers()).computers.first?.machine)
        let first = try await client.send(Routes.AgentAccountsRoutes.view(machine: machine))
        #expect(first.hasSeveral && first.agents.first?.accounts.first(where: \.active)?.id == "default")
        let answer = try await client.send(Routes.AgentAccountsRoutes.switchAccount(machine: machine, agent: "claude", account: "work"))
        #expect(answer.request.target == "claude:work")
        let after = try await client.send(Routes.AgentAccountsRoutes.view(machine: machine))
        #expect(after.agents.first?.accounts.first(where: \.active)?.id == "work")
        await #expect(throws: APIError.notFound) {
            _ = try await client.send(Routes.AgentAccountsRoutes.switchAccount(machine: machine, agent: "claude", account: "nowhere"))
        }
        await #expect(throws: APIError.notFound) { _ = try await client.send(Routes.AgentAccountsRoutes.view(machine: "ghost")) }
    }

    @Test("Everything needs computers_accounts; an older hub lists none")
    func feature() {
        #expect(HubAbout(features: ["sessions", "computers_accounts"]).readsAgentAccounts)
        #expect(!HubAbout(features: ["sessions", "computers_mcp"]).readsAgentAccounts)
        #expect(HubFeature(rawValue: "computers_accounts") == .computersAccounts)
    }
}
