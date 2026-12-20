import Foundation
import HubCore
import Testing

@testable import HubAPI

/// The models and modes of an agent reached through ACP (hub-api.md §8.4 "ACP agents' models and
/// modes", runner 1.23): what a computer reports, what a start and a message may pick, and the guards
/// of a mode that approves everything by itself: never what auto means, an explicit choice confirmed
/// for one message, on a computer that allowed it.
@Suite("ACP agents' models and modes")
struct AgentModesTests {
    private let machineJSON = #"""
        {"machines": [{"machine": "mac", "enabled": true, "computer": "on", "runner": true, "online": true, "ready": true,
           "repos": [{"id": "widgets", "default": true}],
           "agents": [{"id": "claude", "supports": {"prompts": true}},
             {"id": "gemini", "supports": {"prompts": true}, "models": ["auto-gemini-3", "m[x=1,y]"],
              "modes": [{"id": "default", "name": "Default", "kind": "ask"},
                        {"id": "autoEdit", "name": "Auto edit", "kind": "edits"},
                        {"id": "plan", "name": "Plan", "kind": "plan"},
                        {"id": "yolo", "name": "YOLO", "kind": "skip", "allowed": true},
                        {"id": "off", "kind": "skip"},
                        {"id": "weird", "kind": "everything"}, {"kind": "ask"}, 3]}]}],
         "queue_hours": {"default": 48, "max": 168}, "prompt_minutes": 30, "permission_modes": ["default"]}
        """#

    @Test("A computer lists the modes its runner knows the meaning of; a mode that asks nothing is allowed only if it says so")
    func reads() throws {
        let overview = try HubJSON.decode(RemoteOverview.self, from: Data(machineJSON.utf8))
        let mac = try #require(overview.machine("mac"))
        let gemini = try #require(mac.agents.first { $0.id == "gemini" })
        #expect(gemini.models == ["auto-gemini-3", "m[x=1,y]"])
        #expect(gemini.modes.map(\.id) == ["default", "autoEdit", "plan", "yolo", "off"])
        #expect(gemini.modes.first { $0.id == "yolo" }?.allowed == true)
        #expect(gemini.modes.first { $0.id == "off" }?.allowed == false, "a runner that does not say allows none")
        #expect(gemini.modes.first { $0.id == "off" }?.name == "off")
        #expect(mac.agents.first { $0.id == "claude" }?.modes == [])
        #expect(MachineAgent(id: "codex").modes.isEmpty)
    }

    @Test("The picker offers an edits mode only with accept edits, a mode that asks nothing only where allowed, never by auto")
    func offered() throws {
        let overview = try HubJSON.decode(RemoteOverview.self, from: Data(machineJSON.utf8))
        let mac = try #require(overview.machine("mac"))
        func ids(_ permission: String) -> [String] { mac.agentModes(for: "gemini", permission: permission).map(\.id) }
        #expect(ids("default") == ["default", "plan", "yolo"])
        #expect(ids("acceptEdits") == ["default", "autoEdit", "plan", "yolo"])
        #expect(ids("auto") == ids("default"), "auto neither offers nor hides a mode that asks nothing")
        #expect(mac.agentModes(for: "claude", permission: "default").isEmpty)
        #expect(mac.agentModes(for: "gemini", permission: "default").first { $0.id == "yolo" }?.skipsEverything == true)
    }

    @Test("A start and a message name the mode and say the confirmation only when there is one")
    func bodies() throws {
        let plain = bodyObject(Routes.SessionsRemote.start(RemoteStart(machine: "mac", text: "Go", agent: "gemini")).body)
        #expect(plain["agent_mode"] == nil && plain["confirm_skip_all"] == nil)
        let planned = bodyObject(
            Routes.SessionsRemote.start(RemoteStart(machine: "mac", text: "Go", agent: "gemini", agentMode: "plan")).body)
        #expect(planned["agent_mode"] as? String == "plan" && planned["confirm_skip_all"] == nil)
        let yolo = bodyObject(
            Routes.SessionsRemote.start(
                RemoteStart(machine: "mac", text: "Go", agent: "gemini", agentMode: "yolo", confirmSkipAll: true)
            ).body)
        #expect(yolo["agent_mode"] as? String == "yolo" && yolo["confirm_skip_all"] as? Bool == true)
        // A confirmation with no mode named is never sent.
        let stray = bodyObject(Routes.SessionsRemote.start(RemoteStart(machine: "mac", text: "Go", confirmSkipAll: true)).body)
        #expect(stray["confirm_skip_all"] == nil)

        #expect(bodyObject(Routes.SessionsRemote.send(RemoteSend(sessionID: "s", text: "a")).body)["agent_mode"] == nil)
        let standard = Routes.SessionsRemote.send(RemoteSend(sessionID: "s", text: "a", agentMode: .standard)).body
        #expect(try #require(standard.flatMap { String(data: $0, encoding: .utf8) }).contains(#""agent_mode":null"#))
        let named = bodyObject(
            Routes.SessionsRemote.send(RemoteSend(sessionID: "s", text: "a", agentMode: .value("yolo"), confirmSkipAll: true)).body)
        #expect(named["agent_mode"] as? String == "yolo" && named["confirm_skip_all"] as? Bool == true)
    }

    @Test("A command shows the mode it was asked for; an older hub says none")
    func command() throws {
        let with = try HubJSON.decode(RemoteCommand.self, from: Data(#"{"id": "rc_1", "agent_mode": "plan"}"#.utf8))
        #expect(with.agentMode == "plan")
        let without = try HubJSON.decode(RemoteCommand.self, from: Data(#"{"id": "rc_1"}"#.utf8))
        #expect(without.agentMode == nil)
    }

    @Test("A computer's agent programs show the minimum release and whether it is met; an older runner says nothing")
    func minimum() throws {
        let cli = try HubJSON.decode(
            AgentCli.self,
            from: Data(#"{"id": "gemini", "installed": true, "version": "0.67.0", "minimum": "0.68.0", "meets_minimum": false}"#.utf8))
        #expect(cli.minimum == "0.68.0" && cli.meetsMinimum == false)
        let old = try HubJSON.decode(AgentCli.self, from: Data(#"{"id": "claude", "installed": true}"#.utf8))
        #expect(old.minimum == nil && old.meetsMinimum == nil)
    }

    // MARK: Mock routes: the hub's rules

    private func gemini(_ mock: MockHubClient, mode: String?, confirm: Bool = false, permission: String? = nil) async throws -> RemoteCommand {
        try await mock.send(
            Routes.SessionsRemote.start(
                RemoteStart(
                    machine: "mac", text: "Go", permissionMode: permission, agent: "gemini", agentMode: mode, confirmSkipAll: confirm)
            )
        ).command
    }

    private func refusal(_ work: () async throws -> some Any) async -> String? {
        do {
            _ = try await work()
            return nil
        } catch let error as APIError {
            return error.code
        } catch {
            return "other"
        }
    }

    @Test("The mock lists Gemini with its modes, and a start picks one the computer reports")
    func mockStart() async throws {
        let mock = MockHubClient()
        let overview = try await mock.send(Routes.SessionsRemote.overview())
        let mac = try #require(overview.machines.first { $0.runner })
        let found = try #require(mac.agents.first { $0.id == "gemini" })
        #expect(found.models.contains("gemini-2.5-pro") && found.modes.map(\.kind) == [.ask, .edits, .plan, .skip])
        let planned = try await gemini(mock, mode: "plan")
        #expect(planned.agentMode == "plan")
        #expect(await refusal { try await gemini(mock, mode: "nope") } == "invalid")
        #expect(await refusal { try await gemini(mock, mode: "autoEdit") } == "invalid", "an edits mode needs accept edits")
        _ = try await gemini(mock, mode: "autoEdit", permission: "acceptEdits")
    }

    @Test("A mode that approves everything by itself is refused off, unconfirmed and under auto, and runs only confirmed")
    func mockSkip() async throws {
        let mock = MockHubClient()
        // The computer's own switch is off by default.
        #expect(await refusal { try await gemini(mock, mode: "yolo", confirm: true) } == "skip_mode_off")
        await mock.allowSkipAll(true)
        #expect(await refusal { try await gemini(mock, mode: "yolo") } == "confirmation_needed")
        #expect(await refusal { try await gemini(mock, mode: "yolo", permission: "auto") } == "confirmation_needed")
        let confirmed = try await gemini(mock, mode: "yolo", confirm: true)
        #expect(confirmed.agentMode == "yolo")
        // An older app that sends only auto names no mode: nothing asks nothing.
        let auto = try await gemini(mock, mode: nil, permission: "auto")
        #expect(auto.agentMode == nil)
    }
}
