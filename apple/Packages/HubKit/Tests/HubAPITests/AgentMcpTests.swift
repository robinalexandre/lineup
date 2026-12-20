import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("A computer's MCP servers and skills")
struct AgentMcpTests {
    private static let json = #"""
        {"machine": "mac", "runner": "ready", "runner_version": "1.22.0", "allow": "on",
         "reported_at": "2026-12-15T10:00:00Z", "truncated": false,
         "servers": [
           {"agent": "claude", "name": "notes", "scope": "user", "folder": null, "origin": "~/.claude.json",
            "transport": "stdio", "health": "ok", "off": false},
           {"agent": "claude", "name": "plugin:ship:deploy", "scope": "plugin", "origin": "plugin ship",
            "transport": "http", "health": "unknown", "off": true},
           {"agent": "claude", "name": "db", "scope": "project", "folder": "lineup", "origin": ".mcp.json",
            "transport": null, "health": "missing_program"},
           {"agent": "codex", "name": "search", "scope": "mystery", "health": "later"},
           {"agent": "codex"}, 7],
         "skills": [{"agent": "claude", "name": "review", "scope": "project", "folder": "lineup", "origin": ".claude/skills"},
                    {"agent": "claude", "name": "ship", "scope": "user"}, {"name": "x"}],
         "requests": [{"id": "m_1", "kind": "set", "target": "claude:notes:off", "state": "refused", "code": "set_off"},
                      {"id": "m_2", "kind": "scan", "state": "sent"}]}
        """#

    private func decoded() throws -> AgentMcp {
        try HubJSON.decode(AgentMcp.self, from: Data(Self.json.utf8))
    }

    @Test("A view reads each server's scope, origin, transport and health; a bad item is dropped")
    func view() throws {
        let view = try decoded()
        #expect(view.canAsk && view.canSet && view.allow == .on)
        #expect(view.servers.map(\.name) == ["notes", "plugin:ship:deploy", "db", "search"])
        let notes = try #require(view.servers.first)
        #expect(notes.scope == .user && notes.transport == "stdio" && notes.health == .ok && !notes.off)
        #expect(view.servers[1].off && view.servers[1].scope == .plugin)
        #expect(view.servers[2].health == .missingProgram && view.servers[2].transport == nil && view.servers[2].folder == "lineup")
        #expect(view.servers[3].scope == .user && view.servers[3].health == .unknown)
        #expect(view.skills.map(\.name) == ["review", "ship"])
        #expect(view.agents == ["claude", "codex"])
    }

    @Test("Servers are grouped yours first, then each folder, then the plugins")
    func groups() throws {
        let view = try decoded()
        let groups = view.serverGroups(agent: "claude")
        #expect(groups.map(\.key.scope) == [.user, .project, .plugin])
        #expect(groups[1].key.folder == "lineup" && groups[1].items.map(\.name) == ["db"])
        #expect(view.skillGroups(agent: "claude").map(\.key.scope) == [.user, .project])
        #expect(view.serverGroups(agent: "none").isEmpty)
    }

    @Test("Requests are found by kind and target, and a waiting one is seen")
    func requests() throws {
        let view = try decoded()
        #expect(view.hasWaitingRequest)
        #expect(view.request("set", target: McpRequest.setTarget(agent: "claude", name: "notes", off: true))?.code == "set_off")
        #expect(view.request("set", target: McpRequest.setTarget(agent: "claude", name: "notes", off: false)) == nil)
        #expect(view.request("scan")?.state.isWaiting == true)
    }

    @Test("A switch off on the computer, or a runner that cannot be asked, keeps a server from being turned off")
    func canSet() throws {
        #expect(!AgentMcp(machine: "mac", allow: .off).canSet)
        #expect(AgentMcp(machine: "mac", allow: nil).canSet)
        #expect(!AgentMcp(machine: "mac", runner: .offline).canSet)
        let lenient = try HubJSON.decode(AgentMcp.self, from: Data(#"{"runner": "later", "allow": "x"}"#.utf8))
        #expect(!lenient.canAsk && lenient.servers.isEmpty && lenient.allow == .unknown && lenient.agents.isEmpty)
    }

    @Test("The routes name a computer and a server, and turning one off sends the agent, the name and the switch")
    func routes() throws {
        #expect(Routes.AgentMcpRoutes.view(machine: "mac").path == "/sessions/computers/mac/agent-mcp")
        #expect(Routes.AgentMcpRoutes.refresh(machine: "mac").path == "/sessions/computers/mac/agent-mcp/refresh")
        let off = Routes.AgentMcpRoutes.setOff(machine: "my mac", agent: "claude", name: "plugin:ship:deploy", off: true)
        #expect(off.path == "/sessions/computers/my%20mac/agent-mcp/servers")
        #expect(
            String(decoding: try #require(off.body), as: UTF8.self) == #"{"agent":"claude","name":"plugin:ship:deploy","off":true}"#)
    }

    @Test("A real check names only the server and its folder, and comes back as one word")
    func checking() throws {
        let check = Routes.AgentMcpRoutes.check(machine: "my mac", server: McpCheckServer(agent: "claude", name: "tracker", folder: "widgets"))
        #expect(check.path == "/sessions/computers/my%20mac/agent-mcp/health")
        let sent = String(decoding: try #require(check.body), as: UTF8.self)
        #expect(sent.contains(#""folder":"widgets""#) && sent.contains(#""name":"tracker""#) && sent.contains(#""agent":"claude""#))
        let user = Routes.AgentMcpRoutes.check(machine: "mac", server: McpCheckServer(agent: "codex", name: "search"))
        let userBody = String(decoding: try #require(user.body), as: UTF8.self)
        #expect(!userBody.contains("folder"))

        let view = try HubJSON.decode(
            AgentMcp.self,
            from: Data(
                #"""
                {"machine": "mac", "runner": "ready", "allow": "on", "probe": "on",
                 "servers": [{"agent": "claude", "name": "db", "scope": "project", "folder": "lineup",
                              "checked": {"state": "sign_in", "at": "2026-12-19T10:00:00Z"}},
                             {"agent": "claude", "name": "notes", "checked": {"state": "teapot"}},
                             {"agent": "claude", "name": "plain"}],
                 "requests": [{"id": "m_9", "kind": "health", "target": "claude:lineup:db", "state": "done", "health": "sign_in"},
                              {"id": "m_8", "kind": "health", "target": "claude:-:notes", "state": "refused", "code": "untrusted"}]}
                """#.utf8))
        #expect(view.canCheck && view.probe == .on)
        #expect(view.servers[0].checked?.state == .signIn && view.servers[0].checked?.at != nil)
        #expect(view.servers[1].checked?.state == .unknown && view.servers[2].checked == nil)
        let target = McpRequest.checkTarget(agent: "claude", folder: "lineup", name: "db")
        #expect(view.request("health", target: target)?.health == .signIn)
        #expect(view.request("health", target: McpRequest.checkTarget(agent: "claude", folder: nil, name: "notes"))?.code == "untrusted")
        #expect(!AgentMcp(machine: "mac", probe: .off).canCheck && AgentMcp(machine: "mac", probe: nil).canCheck)
        #expect(!AgentMcp(machine: "mac", runner: .offline).canCheck)
    }

    @Test("A computer that refuses is a 409 mcp_set_off, and a server not listed a 404")
    func refusals() async throws {
        let transport = StubTransport([
            .init(status: 409, json: #"{"detail": "The computer denies it.", "code": "mcp_set_off"}"#),
            .init(status: 404, json: #"{"detail": "No such server.", "code": "not_found"}"#),
        ])
        let client = makeClient(transport)
        await #expect(throws: APIError.server(status: 409, code: "mcp_set_off", detail: "The computer denies it.")) {
            _ = try await client.send(Routes.AgentMcpRoutes.setOff(machine: "mac", agent: "claude", name: "notes", off: true))
        }
        await #expect(throws: APIError.notFound) {
            _ = try await client.send(Routes.AgentMcpRoutes.setOff(machine: "mac", agent: "claude", name: "gone", off: true))
        }
    }

    @Test("The rights page's mcp is read when a runner sends it and absent before")
    func rights() throws {
        let json = #"""
            {"permission_mode": "default",
             "mcp": {"servers": [{"name": "notes", "scope": "user", "origin": "~/.claude.json", "off": false},
                                 {"name": "db", "scope": "project", "off": true}, {"scope": "user"}],
                     "skills": [{"name": "review", "scope": "project", "origin": ".claude/skills"}],
                     "truncated": true}}
            """#
        let rights = try HubJSON.decode(SessionRights.self, from: Data(json.utf8))
        let mcp = try #require(rights.mcp)
        #expect(mcp.servers.map(\.name) == ["notes", "db"])
        #expect(mcp.servers[1].off && mcp.servers[1].origin == nil)
        #expect(mcp.skills == [RightsMcp.Skill(name: "review", scope: .project, origin: ".claude/skills")])
        #expect(mcp.truncated)
        let older = try HubJSON.decode(SessionRights.self, from: Data(#"{"permission_mode": "default"}"#.utf8))
        #expect(older.mcp == nil)
    }

    @Test("Everything needs computers_mcp; an older hub lists none")
    func feature() {
        #expect(HubAbout(features: ["sessions", "computers_mcp"]).readsAgentMcp)
        #expect(!HubAbout(features: ["sessions", "computers_clis"]).readsAgentMcp)
        #expect(HubFeature(rawValue: "computers_mcp") == .computersMcp)
    }
}
