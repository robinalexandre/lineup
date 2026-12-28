import Foundation

// Connected tools (docs/hub-api.md §39, feature `mcp_server`): other programs of the user's (a
// coding agent, another AI client) that read a few things of the hub over MCP with a token of their
// own, and ask for a message to be sent to a coding session. Nothing is sent before the user read
// the exact text here and allowed it. A token's secret comes once, in the answer that creates it.
// A tool's name and a request's text are third-party words, shown as they come.

/// Where a tool's token stands.
public enum ConnectedToolState: String, LenientEnum, CaseIterable {
    case live
    case expired
    /// The device that created it is no longer paired.
    case deviceUnpaired = "device_unpaired"
    case unknown

    public static let unknownValue = ConnectedToolState.unknown
}

/// One connected tool: what its token allows, never the token itself.
public struct ConnectedTool: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Names of `ConnectedToolScope`; a later hub may add more.
    public var scopes: [String]
    public var state: ConnectedToolState
    public var createdAt: Date?
    public var expiresAt: Date?
    public var lastUsedAt: Date?

    public init(
        id: String, name: String, scopes: [String], state: ConnectedToolState = .live, createdAt: Date? = nil,
        expiresAt: Date? = nil, lastUsedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.scopes = scopes
        self.state = state
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.lastUsedAt = lastUsedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, scopes, state
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case lastUsedAt = "last_used_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? id
        scopes = c.lossy(String.self, .scopes)
        state = (try? c.decodeIfPresent(ConnectedToolState.self, forKey: .state)) ?? .unknown
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        expiresAt = try? c.decodeIfPresent(Date.self, forKey: .expiresAt)
        lastUsedAt = try? c.decodeIfPresent(Date.self, forKey: .lastUsedAt)
    }
}

/// Something a tool may be allowed to do (`agenda`, `sessions_send`…).
public struct ConnectedToolScope: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    /// It asks for something to be sent, or writes, rather than reads.
    public var writes: Bool
    /// The hub serves what it is about.
    public var available: Bool

    public init(name: String, writes: Bool = false, available: Bool = true) {
        self.name = name
        self.writes = writes
        self.available = available
    }

    public var id: String { name }

    enum CodingKeys: String, CodingKey { case name, writes, available }

    /// A hub that does not say whether a scope writes is read as if it did: it is then listed
    /// with what asks, never among the plain reads.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        writes = (try? c.decodeIfPresent(Bool.self, forKey: .writes)) ?? true
        available = (try? c.decodeIfPresent(Bool.self, forKey: .available)) ?? false
    }
}

/// How long a token may live, in days.
public struct ConnectedToolDays: Codable, Hashable, Sendable {
    public var standard: Int
    public var max: Int

    public init(standard: Int = 90, max: Int = 365) {
        self.standard = standard
        self.max = max
    }

    enum CodingKeys: String, CodingKey {
        case max
        case standard = "default"
    }

    /// The choices to offer, the hub's own default among them.
    public var choices: [Int] {
        Set([7, 30, 90, 180, 365, standard]).filter { (1...Swift.max(1, max)).contains($0) }.sorted()
    }

    /// The choice a form starts on.
    public var initial: Int { choices.contains(standard) ? standard : choices.first ?? 1 }
}

/// `GET /mcp/tokens`.
public struct ConnectedToolsPage: Codable, Hashable, Sendable {
    /// The address a tool is given.
    public var endpoint: String
    public var tokens: [ConnectedTool]
    public var scopes: [ConnectedToolScope]
    public var days: ConnectedToolDays

    public init(
        endpoint: String, tokens: [ConnectedTool] = [], scopes: [ConnectedToolScope] = [], days: ConnectedToolDays = ConnectedToolDays()
    ) {
        self.endpoint = endpoint
        self.tokens = tokens
        self.scopes = scopes
        self.days = days
    }

    enum CodingKeys: String, CodingKey { case endpoint, tokens, scopes, days }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        endpoint = try c.decode(String.self, forKey: .endpoint)
        tokens = c.lossy(ConnectedTool.self, .tokens)
        scopes = c.lossy(ConnectedToolScope.self, .scopes)
        days = (try? c.decodeIfPresent(ConnectedToolDays.self, forKey: .days)) ?? ConnectedToolDays()
    }
}

/// `POST /mcp/tokens`.
public struct NewConnectedTool: Codable, Hashable, Sendable {
    public static let nameLimit = 60

    public var name: String
    public var scopes: [String]
    public var expiresInDays: Int

    public init(name: String, scopes: [String], expiresInDays: Int) {
        self.name = name
        self.scopes = scopes
        self.expiresInDays = expiresInDays
    }

    enum CodingKeys: String, CodingKey {
        case name, scopes
        case expiresInDays = "expires_in_days"
    }
}

/// The tool just created and its secret, which the hub gives this once. Shown until the user says
/// they copied it, never stored: its description hides it, so no log or failure can hold it.
public struct CreatedConnectedTool: Codable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var token: ConnectedTool
    public var secret: String

    public init(token: ConnectedTool, secret: String) {
        self.token = token
        self.secret = secret
    }

    public var description: String { "CreatedConnectedTool(\(token.id), secret: hidden)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["token": token.id]) }

    /// The coding agents `command(endpoint:agent:)` knows the line of.
    public static let agents = [MachineAgent.claude, MachineAgent.codex, "gemini", "opencode", "copilot"]

    /// The line that connects a coding agent, as its own CLI takes it.
    public func command(endpoint: String, agent: String = MachineAgent.claude) -> String {
        let bearer = "Bearer \(secret)"
        switch agent {
        case MachineAgent.codex: return "codex mcp add lineup --url \(endpoint) --bearer-token-env-var LINEUP_TOKEN"
        case "gemini": return "gemini mcp add --scope user --transport http --header \"Authorization: \(bearer)\" lineup \(endpoint)"
        case "opencode": return "opencode mcp add lineup --url \(endpoint) --header \"Authorization=\(bearer)\""
        case "copilot": return "copilot mcp add --transport http --header \"Authorization: \(bearer)\" lineup \(endpoint)"
        default: return "claude mcp add --transport http lineup \(endpoint) --header \"Authorization: \(bearer)\""
        }
    }

    /// Codex takes no header: it reads the token from this variable each time it starts.
    public func variable(agent: String) -> String? {
        agent == MachineAgent.codex ? "LINEUP_TOKEN=\(secret)" : nil
    }
}

public struct ConnectedToolCall: Codable, Hashable, Sendable {
    /// `ok`, `asked`, `saved`, `refused` or `failed`; a later hub may add more.
    public var outcome: String
    public var tool: String
    public var at: Date?

    public init(tool: String, outcome: String, at: Date? = nil) {
        self.tool = tool
        self.outcome = outcome
        self.at = at
    }

    enum CodingKeys: String, CodingKey { case tool, outcome, at }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tool = try c.decode(String.self, forKey: .tool)
        outcome = (try? c.decodeIfPresent(String.self, forKey: .outcome)) ?? ""
        at = try? c.decodeIfPresent(Date.self, forKey: .at)
    }
}

/// `GET /mcp/tokens/{id}/calls`: the latest calls, newest first, never what they read or sent.
public struct ConnectedToolCalls: Codable, Hashable, Sendable {
    public var calls: [ConnectedToolCall]

    public init(calls: [ConnectedToolCall] = []) { self.calls = calls }

    enum CodingKeys: String, CodingKey { case calls }

    public init(from decoder: any Decoder) throws {
        calls = try decoder.container(keyedBy: CodingKeys.self).lossy(ConnectedToolCall.self, .calls)
    }
}

public enum ToolRequestState: String, LenientEnum, CaseIterable {
    case pending
    case sending
    case sent
    case denied
    case expired
    case canceled
    case failed
    case unknown

    public static let unknownValue = ToolRequestState.unknown
}

/// The session a message would reach; no title once no tool may reach it any more.
public struct ToolRequestSession: Codable, Hashable, Sendable {
    public var id: String
    public var title: String?
    public var machine: String?

    public init(id: String, title: String? = nil, machine: String? = nil) {
        self.id = id
        self.title = title
        self.machine = machine
    }
}

/// A message a tool asks to send. `text` is exactly what would leave, and `digest` names it: the
/// hub sends nothing for a digest that is not the one of the text it holds.
public struct ToolRequest: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var tokenID: String
    /// The tool that asks.
    public var name: String
    public var session: ToolRequestSession
    public var text: String
    public var digest: String
    public var state: ToolRequestState
    public var detail: String?
    public var createdAt: Date?
    public var expiresAt: Date?

    public init(
        id: String, tokenID: String, name: String, session: ToolRequestSession, text: String, digest: String,
        state: ToolRequestState = .pending, detail: String? = nil, createdAt: Date? = nil, expiresAt: Date? = nil
    ) {
        self.id = id
        self.tokenID = tokenID
        self.name = name
        self.session = session
        self.text = text
        self.digest = digest
        self.state = state
        self.detail = detail
        self.createdAt = createdAt
        self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, session, text, digest, state, detail
        case tokenID = "token_id"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
    }

    /// Strict on what the user reads before allowing (who asks, where it goes, the text and its
    /// digest): a request missing one of them is not shown at all.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        tokenID = (try? c.decodeIfPresent(String.self, forKey: .tokenID)) ?? ""
        name = try c.decode(String.self, forKey: .name)
        session = try c.decode(ToolRequestSession.self, forKey: .session)
        text = try c.decode(String.self, forKey: .text)
        digest = try c.decode(String.self, forKey: .digest)
        state = try c.decode(ToolRequestState.self, forKey: .state)
        detail = try? c.decodeIfPresent(String.self, forKey: .detail)
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        expiresAt = try? c.decodeIfPresent(Date.self, forKey: .expiresAt)
    }

    public func isWaiting(at now: Date) -> Bool {
        state == .pending && (expiresAt.map { $0 > now } ?? true)
    }

    /// Its session can still be reached: with none, the request can only be refused.
    public var canBeAllowed: Bool { session.title != nil }
}

/// `GET /mcp/requests`.
public struct ToolRequestsPage: Codable, Hashable, Sendable {
    public var requests: [ToolRequest]

    public init(requests: [ToolRequest] = []) { self.requests = requests }

    enum CodingKeys: String, CodingKey { case requests }

    public init(from decoder: any Decoder) throws {
        requests = try decoder.container(keyedBy: CodingKeys.self).lossy(ToolRequest.self, .requests)
    }
}

/// `POST /mcp/requests/{id}/answer`: the digest is the one of the text that was on screen.
public struct ToolRequestAnswer: Codable, Hashable, Sendable {
    public enum Decision: String, Codable, Hashable, Sendable {
        case allow
        case deny
    }

    public var decision: Decision
    public var digest: String

    public init(decision: Decision, digest: String) {
        self.decision = decision
        self.digest = digest
    }
}

/// `{"request": …}`: the request as its answer left it.
public struct ToolRequestResponse: Codable, Hashable, Sendable {
    public var request: ToolRequest

    public init(request: ToolRequest) { self.request = request }
}
