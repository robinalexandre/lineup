import Foundation

/// Handing a session over, and continuing it after a usage limit resets (hub-api.md §8.16,
/// feature `sessions_handoff`). `GET /sessions/{id}/handover` and the continuation routes answer
/// the same object.
public struct HandoverState: Codable, Hashable, Sendable {
    /// The session this one took over from; `nil` when it was started by hand.
    public var continuedFrom: LinkedSession?
    /// The sessions started from this one.
    public var continuedIn: [LinkedSession]
    /// What waits for the reset of a plan window, or how the last one ended; `nil` when the
    /// session never stopped on a limit.
    public var continuation: Continuation?
    /// The setting: continue by itself after a reset (on by default).
    public var continueAfterReset: Bool

    public init(
        continuedFrom: LinkedSession? = nil, continuedIn: [LinkedSession] = [],
        continuation: Continuation? = nil, continueAfterReset: Bool = true
    ) {
        self.continuedFrom = continuedFrom
        self.continuedIn = continuedIn
        self.continuation = continuation
        self.continueAfterReset = continueAfterReset
    }

    enum CodingKeys: String, CodingKey {
        case continuation
        case continuedFrom = "continued_from"
        case continuedIn = "continued_in"
        case continueAfterReset = "continue_after_reset"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        continuedFrom = try? c.decodeIfPresent(LinkedSession.self, forKey: .continuedFrom)
        continuedIn = (try? c.decodeIfPresent([LinkedSession].self, forKey: .continuedIn)) ?? []
        continuation = try? c.decodeIfPresent(Continuation.self, forKey: .continuation)
        continueAfterReset = (try? c.decodeIfPresent(Bool.self, forKey: .continueAfterReset)) ?? true
    }

    /// Whether anything is worth showing above the transcript.
    public var isEmpty: Bool { continuedFrom == nil && continuedIn.isEmpty && continuation == nil }
}

public struct LinkedSession: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String?
    public var agent: String?

    public init(id: String, title: String? = nil, agent: String? = nil) {
        self.id = id
        self.title = title
        self.agent = agent
    }
}

public struct Continuation: Codable, Hashable, Sendable {
    /// `offered` (waits for a trusted app's choice), `queued`, `sent`, `skipped` (the user wrote
    /// meanwhile) or `failed`; a state this app does not know is not shown.
    public var state: String
    /// `five_hour` or `seven_day`.
    public var window: String?
    public var resetsAt: Date?
    public var runAt: Date?
    public var detail: String?

    public init(
        state: String, window: String? = nil, resetsAt: Date? = nil, runAt: Date? = nil,
        detail: String? = nil
    ) {
        self.state = state
        self.window = window
        self.resetsAt = resetsAt
        self.runAt = runAt
        self.detail = detail
    }

    enum CodingKeys: String, CodingKey {
        case state, window, detail
        case resetsAt = "resets_at"
        case runAt = "run_at"
    }

    public var isWaiting: Bool { state == "queued" || state == "offered" }
}

/// The body of `POST /sessions/{id}/handoff`; `POST` answers `RemoteCommandAnswer`, the queued
/// start of the new session.
public struct HandoffRequest: Codable, Hashable, Sendable {
    public var agent: String
    public var model: String?
    public var effort: String?
    public var text: String?
    /// An ACP agent's own mode (runner 1.23); the request names no permission mode, so only a mode
    /// that goes with `default` is sent.
    public var agentMode: String?

    public init(
        agent: String, model: String? = nil, effort: String? = nil, text: String? = nil, agentMode: String? = nil
    ) {
        self.agent = agent
        self.model = model
        self.effort = effort
        self.text = text
        self.agentMode = agentMode.flatMap { $0.isEmpty ? nil : $0 }
    }

    enum CodingKeys: String, CodingKey {
        case agent, model, effort, text
        case agentMode = "agent_mode"
    }
}

/// Body of `PUT /sessions/handover/settings`.
public struct HandoverSettings: Codable, Hashable, Sendable {
    public var continueAfterReset: Bool

    public init(continueAfterReset: Bool) { self.continueAfterReset = continueAfterReset }

    enum CodingKeys: String, CodingKey { case continueAfterReset = "continue_after_reset" }
}
