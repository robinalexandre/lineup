import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("A computer's agent programs")
struct AgentClisTests {
    private static let json = #"""
        {"machine": "mac", "runner": "ready", "update": "on", "auto": "off",
         "reported_at": "2026-12-15T10:00:00Z",
         "clis": [
           {"id": "claude", "installed": true, "version": "2.1.5", "latest": "2.2.0", "outdated": true,
            "signed_in": true, "can_update": true, "supports": ["live", "plan", 3]},
           {"id": "codex", "installed": true, "version": "0.46.0", "outdated": false, "signed_in": false},
           {"nope": 1}],
         "checked_at": "2026-12-15T10:01:00Z",
         "checks": [{"id": "git", "status": "ok"},
                    {"id": "tool", "status": "fail", "subject": "widgets:pnpm"},
                    {"id": "disk", "status": "mystery", "value": 900}, 7],
         "log": ["2026-12-15 started", 4],
         "requests": [{"id": "cl_1", "kind": "update", "target": "claude", "state": "refused", "code": "busy"},
                      {"id": "cl_2", "kind": "doctor", "state": "sent"}]}
        """#

    private func decoded() throws -> AgentClis {
        try HubJSON.decode(AgentClis.self, from: Data(Self.json.utf8))
    }

    @Test("A view reads each program, its yes-or-no sign-in, the checks and the log")
    func view() throws {
        let view = try decoded()
        #expect(view.canAsk && view.update == .on && view.auto == .off)
        #expect(view.clis.map(\.id) == ["claude", "codex"])
        let claude = try #require(view.clis.first)
        #expect(claude.version == "2.1.5" && claude.outdated == true && claude.signedIn == true && claude.canUpdate)
        #expect(claude.supports == ["live", "plan"])
        #expect(view.clis.last?.signedIn == false && view.clis.last?.canUpdate == false)
        #expect(view.checks.map(\.kind) == ["git", "tool", "disk"])
        #expect(view.checks[1].status == .fail && view.checks[1].subject == "widgets:pnpm")
        #expect(view.checks[2].status == .warn && view.checks[2].value == 900)
        #expect(view.log == ["2026-12-15 started"])
    }

    @Test("Requests are found by kind and agent, and a waiting one is seen")
    func requests() throws {
        let view = try decoded()
        #expect(view.hasWaitingRequest)
        #expect(view.request("update", target: "claude")?.code == "busy")
        #expect(view.request("update", target: "codex") == nil)
        #expect(view.request("doctor")?.state.isWaiting == true)
    }

    @Test("A runner or a state this app does not know reads as other, never as a failure")
    func lenient() throws {
        let view = try HubJSON.decode(AgentClis.self, from: Data(#"{"runner": "later", "update": "x"}"#.utf8))
        #expect(!view.canAsk && view.clis.isEmpty && view.update == .unknown)
    }

    @Test("The routes name an agent by id and send only a confirmation")
    func routes() throws {
        let update = Routes.AgentCliRoutes.update(machine: "mac", agent: "claude")
        #expect(update.path == "/sessions/computers/mac/agent-clis/claude/update")
        #expect(String(decoding: try #require(update.body), as: UTF8.self) == #"{"confirmed":true}"#)
        #expect(Routes.AgentCliRoutes.view(machine: "mac").path == "/sessions/computers/mac/agent-clis")
        #expect(Routes.AgentCliRoutes.ask(machine: "mac", "doctor").path.hasSuffix("/agent-clis/doctor"))
    }

    @Test("Everything needs computers_clis; an older hub lists none")
    func feature() {
        #expect(HubAbout(features: ["sessions", "computers_clis"]).readsAgentClis)
        #expect(!HubAbout(features: ["sessions", "computers_setup"]).readsAgentClis)
        #expect(HubFeature(rawValue: "computers_clis") == .computersClis)
    }
}
