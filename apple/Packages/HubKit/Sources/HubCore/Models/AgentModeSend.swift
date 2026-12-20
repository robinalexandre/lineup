import Foundation

/// What the user did with an ACP agent's mode picker for the next message (hub-api.md §8.4 "ACP agents'
/// models and modes"): nothing, picked the agent's own default, or picked a mode.
public enum AgentModePick: Hashable, Sendable {
    /// Touched nothing: the message says nothing about the mode, so the session keeps its own.
    case none
    /// Picked "the agent's own mode": the one message that clears what the session kept.
    case standard
    case mode(String)
}

/// The user's confirmation of a mode that approves everything by itself, as a value bound to exactly
/// one message: its session, its text, its images, its permission mode and the mode. It answers a
/// message only if every one of them is still the same, so it can never apply to another text or
/// session, and it is dropped on a cancel, a change of session and after the send.
public struct SkipApproval: Hashable, Sendable {
    public var sessionID: String
    public var modeID: String
    public var permission: String
    public var text: String
    public var attachments: [String]

    public init(sessionID: String, modeID: String, permission: String, text: String, attachments: [String]) {
        self.sessionID = sessionID
        self.modeID = modeID
        self.permission = permission
        self.text = text
        self.attachments = attachments
    }
}

public enum AgentModeDecision: Hashable, Sendable {
    /// Send, with this choice for `agent_mode` (`unchanged` leaves the key out) and the confirmation
    /// only when an approval bound to this very message said so.
    case send(RemoteChoice, confirmSkipAll: Bool)
    /// A mode that approves everything by itself is picked and nothing bound to this message confirmed
    /// it: ask, in plain words, then send with `approval`.
    case confirm(AgentMode, approval: SkipApproval)
    /// The picked mode is not offered any more (the computer stopped reporting it, or the permission
    /// mode no longer goes with it): nothing is sent and the user chooses again.
    case chooseAgain
}

public enum AgentModeSend {
    /// The one decision of the composer about the mode: `offered` is what the computer reports for the
    /// agent and the permission mode now. No pick sends nothing about the mode (a kept plan mode stays
    /// the hub's to keep or refuse); only an actual pick of the default sends the null.
    public static func decide(
        offered: [AgentMode], pick: AgentModePick, approval: SkipApproval?, sessionID: String, text: String,
        attachments: [String], permission: String
    ) -> AgentModeDecision {
        switch pick {
        case .none: return .send(.unchanged, confirmSkipAll: false)
        case .standard: return .send(.standard, confirmSkipAll: false)
        case .mode(let id):
            guard let found = offered.first(where: { $0.id == id }) else { return .chooseAgain }
            guard found.skipsEverything else { return .send(.value(id), confirmSkipAll: false) }
            let bound = SkipApproval(
                sessionID: sessionID, modeID: id, permission: permission, text: text, attachments: attachments)
            return approval == bound ? .send(.value(id), confirmSkipAll: true) : .confirm(found, approval: bound)
        }
    }
}
