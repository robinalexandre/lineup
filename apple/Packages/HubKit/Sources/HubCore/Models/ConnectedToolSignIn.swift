import Foundation

// A tool that signs in through a page of the user's browser (docs/hub-api.md §39.3), as claude.ai's
// connectors do, and the notes tools saved in the knowledge base (§39.4). An older hub answers `404`.
// The name a tool gives itself and a note's title are third-party words, shown as they come.

/// `GET` and `POST /mcp/sign-in`: whether a tool may ask now, and the address to give it.
public struct ToolSignIn: Codable, Hashable, Sendable {
    public var endpoint: String
    public var openUntil: Date?

    public init(endpoint: String, openUntil: Date? = nil) {
        self.endpoint = endpoint
        self.openUntil = openUntil
    }

    enum CodingKeys: String, CodingKey {
        case endpoint
        case openUntil = "open_until"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        endpoint = try c.decode(String.self, forKey: .endpoint)
        openUntil = try? c.decodeIfPresent(Date.self, forKey: .openUntil)
    }
}

public struct ToolSignInCode: Codable, Hashable, Sendable {
    /// Longer than a code, for the spaces and dashes a person may type.
    public static let limit = 20

    public var code: String

    public init(code: String) { self.code = code }
}

/// `POST /mcp/sign-in/code`: who shows this code. Strict on where the access goes: the user must
/// read it before they allow.
public struct ToolSignInAsk: Codable, Hashable, Sendable {
    /// The name the tool gives itself; empty when it gave none.
    public var client: String
    public var redirectHost: String
    /// A program of the computer where the page is open.
    public var local: Bool

    public init(client: String, redirectHost: String, local: Bool = false) {
        self.client = client
        self.redirectHost = redirectHost
        self.local = local
    }

    enum CodingKeys: String, CodingKey {
        case client, local
        case redirectHost = "redirect_host"
    }
}

/// `POST /mcp/sign-in/answer`: allowed with what a token is made of, or refused.
public struct ToolSignInAnswer: Codable, Hashable, Sendable {
    public var code: String
    public var decision: ToolRequestAnswer.Decision
    public var name: String?
    public var scopes: [String]?
    public var expiresInDays: Int?

    public static func allow(_ code: String, as tool: NewConnectedTool) -> ToolSignInAnswer {
        ToolSignInAnswer(code: code, decision: .allow, name: tool.name, scopes: tool.scopes, expiresInDays: tool.expiresInDays)
    }

    public static func deny(_ code: String) -> ToolSignInAnswer { ToolSignInAnswer(code: code, decision: .deny) }

    enum CodingKeys: String, CodingKey {
        case code, decision, name, scopes
        case expiresInDays = "expires_in_days"
    }
}

public struct ToolSignInState: Codable, Hashable, Sendable {
    public var state: String

    public init(state: String) { self.state = state }
}

/// A note a tool saved.
public struct ToolNote: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// The tool's name, as the user gave it.
    public var tool: String
    public var title: String
    public var at: Date?

    public init(id: String, tool: String, title: String, at: Date? = nil) {
        self.id = id
        self.tool = tool
        self.title = title
        self.at = at
    }

    enum CodingKeys: String, CodingKey { case id, tool, title, at }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        tool = (try? c.decodeIfPresent(String.self, forKey: .tool)) ?? ""
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? id
        at = try? c.decodeIfPresent(Date.self, forKey: .at)
    }
}

/// `GET /mcp/notes`, the latest first.
public struct ToolNotesPage: Codable, Hashable, Sendable {
    public var notes: [ToolNote]

    public init(notes: [ToolNote] = []) { self.notes = notes }

    enum CodingKeys: String, CodingKey { case notes }

    public init(from decoder: any Decoder) throws {
        notes = try decoder.container(keyedBy: CodingKeys.self).lossy(ToolNote.self, .notes)
    }
}
