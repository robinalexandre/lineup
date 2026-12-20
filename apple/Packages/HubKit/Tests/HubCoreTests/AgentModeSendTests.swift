import Foundation
import Testing

@testable import HubCore

/// The composer's one decision about an ACP agent's mode (`AgentModeSend`): what it sends, when it asks
/// to confirm a mode that approves everything by itself, and when it refuses to send.
@Suite("The composer's decision about an agent's mode")
struct AgentModeSendTests {
    private let offered = [
        AgentMode(id: "default", kind: .ask),
        AgentMode(id: "plan", kind: .plan),
        AgentMode(id: "yolo", name: "YOLO", kind: .skip, allowed: true),
    ]

    private func decide(
        _ pick: AgentModePick, approval: SkipApproval? = nil, session: String = "s1", text: String = "Fix it",
        images: [String] = [], permission: String = "default", offered: [AgentMode]? = nil
    ) -> AgentModeDecision {
        AgentModeSend.decide(
            offered: offered ?? self.offered, pick: pick, approval: approval, sessionID: session, text: text,
            attachments: images, permission: permission)
    }

    private func isConfirm(_ decision: AgentModeDecision) -> Bool {
        if case .confirm = decision { return true }
        return false
    }

    private func approval(
        session: String = "s1", text: String = "Fix it", images: [String] = [], permission: String = "default"
    ) -> SkipApproval {
        SkipApproval(sessionID: session, modeID: "yolo", permission: permission, text: text, attachments: images)
    }

    @Test("No pick sends nothing about the mode, so a kept plan mode is the hub's to keep or refuse")
    func noPick() throws {
        #expect(decide(.none) == .send(.unchanged, confirmSkipAll: false))
        let body = try HubJSON.encode(RemoteSend(sessionID: "s1", text: "a", agentMode: .unchanged))
        #expect(!String(decoding: body, as: UTF8.self).contains("agent_mode"))
        // Even with the kept mode gone from the offer: nothing picked, nothing blocked.
        #expect(decide(.none, offered: []) == .send(.unchanged, confirmSkipAll: false))
    }

    @Test("Only an actual pick of the default sends the null")
    func standard() throws {
        #expect(decide(.standard) == .send(.standard, confirmSkipAll: false))
        let body = try HubJSON.encode(RemoteSend(sessionID: "s1", text: "a", agentMode: .standard))
        #expect(String(decoding: body, as: UTF8.self).contains(#""agent_mode":null"#))
    }

    @Test("A mode that asks is sent by name, without any confirmation")
    func named() {
        #expect(decide(.mode("plan")) == .send(.value("plan"), confirmSkipAll: false))
        #expect(decide(.mode("default"), approval: approval()) == .send(.value("default"), confirmSkipAll: false))
    }

    @Test("A picked mode that is no longer offered blocks the send")
    func gone() {
        #expect(decide(.mode("plan"), offered: [offered[0]]) == .chooseAgain)
        #expect(decide(.mode("yolo"), approval: approval(), offered: [offered[0]]) == .chooseAgain)
        #expect(decide(.mode("nope")) == .chooseAgain)
    }

    @Test("A mode that approves everything asks for a confirmation, and only a confirmation bound to this message counts")
    func confirmation() {
        let asked = decide(.mode("yolo"))
        guard case .confirm(let mode, let bound) = asked else {
            Issue.record("no confirmation asked")
            return
        }
        #expect(mode.id == "yolo" && bound == approval())
        #expect(decide(.mode("yolo"), approval: bound) == .send(.value("yolo"), confirmSkipAll: true))
        // `confirmSkipAll` comes from the approval alone, never from the mode being picked.
        #expect(decide(.mode("yolo"), approval: nil) != .send(.value("yolo"), confirmSkipAll: true))
    }

    @Test("A cancel drops the confirmation: the next message asks again")
    func cancelThenAnother() {
        // Confirmed for a first text, the user cancels at the take-over dialog (the app drops it), then types another.
        let first = approval(text: "First")
        #expect(decide(.mode("yolo"), approval: first, text: "First") == .send(.value("yolo"), confirmSkipAll: true))
        let cancelled: SkipApproval? = nil
        #expect(isConfirm(decide(.mode("yolo"), approval: cancelled, text: "First")))
        // Even if the app forgot to drop it, another text is never covered.
        #expect(isConfirm(decide(.mode("yolo"), approval: first, text: "Another one")))
    }

    @Test("A take-over dialog in between keeps the confirmation for the same message, and for nothing else")
    func takeOverInBetween() {
        let kept = approval(text: "Run it", images: ["i1"])
        let again = decide(.mode("yolo"), approval: kept, text: "Run it", images: ["i1"])
        #expect(again == .send(.value("yolo"), confirmSkipAll: true))
        for changed in [
            decide(.mode("yolo"), approval: kept, text: "Run it", images: ["i1", "i2"]),
            decide(.mode("yolo"), approval: kept, text: "Run it", images: []),
            decide(.mode("yolo"), approval: kept, text: "Run it", images: ["i1"], permission: "acceptEdits"),
        ] {
            #expect(isConfirm(changed), "a changed message was covered")
        }
    }

    @Test("A confirmation never follows the user to another session")
    func otherSession() {
        let here = approval(session: "s1")
        #expect(decide(.mode("yolo"), approval: here, session: "s1") == .send(.value("yolo"), confirmSkipAll: true))
        #expect(isConfirm(decide(.mode("yolo"), approval: here, session: "s2")), "another session was covered")
    }

    @Test("A mode that approves everything is never offered where the computer does not allow it")
    func notAllowed() {
        let off = [AgentMode(id: "yolo", kind: .skip, allowed: false)]
        #expect(Set(RemoteMachine(machine: "m", agents: [MachineAgent(id: "gemini", modes: off)]).agentModes(for: "gemini", permission: "default").map(\.id)).isEmpty)
        #expect(decide(.mode("yolo"), offered: []) == .chooseAgain)
    }
}
