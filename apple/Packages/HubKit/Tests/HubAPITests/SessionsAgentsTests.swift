import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Coding agents other than Claude Code")
struct SessionsAgentsTests {
    @Test("A computer lists the agents its runner found; an older runner means Claude Code alone")
    func machineAgents() throws {
        let json = #"""
            {"machines": [
               {"machine": "mac", "enabled": true, "computer": "on", "runner": true, "online": true, "ready": true,
                "repos": [{"id": "widgets", "default": true}],
                "agents": [{"id": "codex", "supports": {"prompts": true, "images": false, "later": true}},
                           {"id": "claude", "supports": {"prompts": true, "questions": true, "session_rules": true,
                            "images": true, "send_now": true, "shell": true, "start_source": true}},
                           {"supports": {}}]},
               {"machine": "old", "enabled": true, "computer": "on", "runner": true, "online": true, "ready": true}],
             "queue_hours": {"default": 48, "max": 168}, "prompt_minutes": 30, "permission_modes": ["default"]}
            """#
        let overview = try HubJSON.decode(RemoteOverview.self, from: Data(json.utf8))
        let mac = try #require(overview.machine("mac"))
        #expect(mac.agents.map(\.id) == ["codex", "claude"])
        #expect(mac.supports("codex") == AgentSupports(prompts: true))
        #expect(mac.supports("claude") == .everything)
        #expect(mac.supports("gemini") == .nothing)
        #expect(mac.startAgents(offered: true).map(\.id) == ["claude", "codex"])
        #expect(mac.startAgents(offered: false).map(\.id) == ["claude"])

        let old = try #require(overview.machine("old"))
        #expect(old.agents == MachineAgent.claudeOnly)
        #expect(old.supports("claude") == .everything && old.supports("codex") == .nothing)
    }

    @Test("A session says its agent; an older hub's is Claude Code and resumes with claude")
    func sessionAgent() throws {
        let codex = try HubJSON.decode(SessionSummary.self, from: Data(#"""
            {"id": "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f", "space": "pro", "kind": "interactive", "machine": "mac",
             "messages": 2, "prompts": 1, "prs": [], "open": false, "agents": 0, "cwd": "/w",
             "agent": "codex", "native_id": "0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"}
            """#.utf8))
        #expect(codex.isCodex && codex.codingAgent == "codex")
        #expect(codex.resumeCommand == "cd '/w' && codex resume 0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b")

        let older = try HubJSON.decode(SessionSummary.self, from: Data(#"""
            {"id": "x", "space": "pro", "kind": "interactive", "machine": "mac", "messages": 0, "prompts": 0,
             "prs": [], "open": false, "agents": 0}
            """#.utf8))
        #expect(older.agent == nil && older.codingAgent == "claude" && !older.isCodex)
        #expect(older.resumeCommand == "claude --resume x")
        #expect(MachineAgent.name(of: nil) == "Claude Code" && MachineAgent.name(of: "codex") == "Codex")
    }

    @Test("Each agent resumes with its own command, one without a session id with none")
    func resumeLines() {
        #expect(SessionResumeCommand.line(sessionID: "abc", cwd: nil, agent: "gemini") == "gemini --resume abc")
        #expect(SessionResumeCommand.line(sessionID: "abc", cwd: "/w", agent: "copilot") == "cd '/w' && copilot --resume=abc")
        #expect(SessionResumeCommand.line(sessionID: "abc", cwd: "/w", agent: "opencode") == nil)
        #expect(MachineAgent.speaker(nil) == "Claude" && MachineAgent.speaker("gemini") == "Gemini CLI")
    }

    @Test("A handoff's pick-up line needs Claude Code on a computer; the note is a prompt for any agent")
    func handoffPickUp() throws {
        let overview = try HubJSON.decode(RemoteOverview.self, from: Data(#"""
            {"machines": [{"machine": "mac", "runner": true, "agents": [{"id": "codex"}]},
                          {"machine": "windows", "runner": true, "agents": [{"id": "claude"}]}]}
            """#.utf8))
        let note = Handoff(id: "h", title: "Tidy up", for: "mac", body: "Do it.")
        #expect(note.resumeCommand(on: []) == #"claude "pick up the handoff h""#)
        #expect(note.resumeCommand(on: overview.machines) == nil)
        #expect(Handoff(id: "h", title: "Tidy up").resumeCommand(on: overview.machines) != nil)
        #expect(note.prompt == "# Tidy up\n\nDo it." && note.canStartSession)
        #expect(!Handoff(id: "h", title: "Tidy up", codingSession: "s").canStartSession)
    }

    @Test("A note a session works on is not sent to a job")
    func handoffWithASession() {
        #expect(Handoff(id: "h", title: "Tidy up", repo: "acme/widgets").canSendToAssistant)
        #expect(!Handoff(id: "h", title: "Tidy up", repo: "acme/widgets", codingSession: "s").canSendToAssistant)
    }

    @Test("An agent that acts unasked is never read only, and a handoff says the user accepted it")
    func actsUnasked() {
        #expect(MachineAgent.acp.filter { MachineAgent.actsUnasked($0) } == ["opencode", "cursor"])
        #expect(!MachineAgent.actsUnasked("claude") && !MachineAgent.actsUnasked("codex"))
        #expect(MachineAgent(id: "codex").canReadOnly && !MachineAgent(id: "opencode").canReadOnly)
        #expect(MachineAgent(id: "gemini", modes: [AgentMode(id: "plan", kind: .plan)]).canReadOnly)
        #expect(!MachineAgent(id: "gemini", modes: [AgentMode(id: "yolo", kind: .skip)]).canReadOnly)
        let accepted = HandoffSessionStart(for: "mac", agent: "opencode", folder: "w", scope: .edit, confirmUnasked: true)
        #expect(bodyObject(Routes.Handoffs.startSession("h", accepted, rev: "r").body)["confirm_unasked"] as? Bool == true)
        let asks = HandoffSessionStart(for: "mac", agent: "codex", folder: "w", scope: .edit)
        #expect(bodyObject(Routes.Handoffs.startSession("h", asks, rev: "r").body)["confirm_unasked"] == nil)
    }

    @Test("A start names its agent only when it is not Claude Code")
    func startBody() {
        let codex = bodyObject(Routes.SessionsRemote.start(RemoteStart(machine: "mac", text: "Go", agent: "codex")).body)
        #expect(codex["agent"] as? String == "codex")
        let claude = bodyObject(Routes.SessionsRemote.start(RemoteStart(machine: "mac", text: "Go", agent: "claude")).body)
        #expect(claude["agent"] == nil)
    }

    @Test("The feature is read from /about")
    func feature() {
        #expect(HubFeature(rawValue: "sessions_agents") == .sessionsAgents)
        #expect(HubAbout(features: ["sessions", "sessions_agents"]).drivesOtherAgents)
        #expect(!HubAbout(features: ["sessions"]).drivesOtherAgents)
        #expect(!HubAbout().drivesOtherAgents)
    }
}
