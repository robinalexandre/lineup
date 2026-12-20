import Foundation

// What helps to write a message to a session (hub-api.md §8.26, features `sessions_slash` and
// `sessions_saved_prompts`): the commands and skills of the `/` (Claude Code) or `$` (Codex) menu,
// and the prompts saved per repository or for all. None of it sends anything.

/// What a menu item is.
public enum SlashKind: String, LenientEnum, CaseIterable {
    case command
    case skill
    case unknown

    public static let unknownValue = SlashKind.unknown
}

/// Where a command or skill comes from.
public enum SlashScope: String, LenientEnum, CaseIterable {
    /// The agent's own, which makes sense in a session run from the app.
    case builtin
    /// The session's folder (and its git top).
    case project
    /// The user's.
    case user
    case plugin
    case unknown

    public static let unknownValue = SlashScope.unknown
}

/// One command or skill of `GET /sessions/{id}/slash-commands`: a name and one line of description,
/// written by whoever made it. A description is shown as plain text and never sent by itself.
public struct SlashItem: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var kind: SlashKind
    public var scope: SlashScope
    public var description: String?

    public var id: String { "\(scope.rawValue):\(kind.rawValue):\(name)" }

    public init(name: String, kind: SlashKind = .command, scope: SlashScope = .user, description: String? = nil) {
        self.name = name
        self.kind = kind
        self.scope = scope
        self.description = description
    }

    enum CodingKeys: String, CodingKey { case name, kind, scope, description }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let name = try c.decode(String.self, forKey: .name)
        guard ComposerMenus.isCommandName(name) else {
            throw DecodingError.dataCorruptedError(forKey: .name, in: c, debugDescription: "not a command name")
        }
        self.name = name
        kind = (try? c.decodeIfPresent(SlashKind.self, forKey: .kind)) ?? .unknown
        scope = (try? c.decodeIfPresent(SlashScope.self, forKey: .scope)) ?? .unknown
        guard kind != .unknown, scope != .unknown else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "an item this app does not know")
        }
        description = Self.line((try? c.decodeIfPresent(String.self, forKey: .description)) ?? nil)
    }

    /// A description as a single plain line, cut: line breaks and control characters folded.
    static func line(_ text: String?) -> String? {
        guard let text else { return nil }
        let folded = text.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }.joined()
        let line = folded.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        guard !line.isEmpty else { return nil }
        return line.count > 200 ? String(line.prefix(200)) : line
    }
}

/// `GET /sessions/{id}/slash-commands`: built-ins first, then the folder's, the user's and the plugins'.
public struct SlashMenu: Codable, Hashable, Sendable {
    public var sessionID: String
    public var agent: String?
    /// `"/"` for Claude Code, `"$"` for Codex, `nil` for an agent without commands.
    public var token: String?
    public var items: [SlashItem]

    public init(sessionID: String = "", agent: String? = nil, token: String? = "/", items: [SlashItem] = []) {
        self.sessionID = sessionID
        self.agent = agent
        self.token = token
        self.items = items
    }

    enum CodingKeys: String, CodingKey {
        case agent, token, items
        case sessionID = "session_id"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = (try? c.decodeIfPresent(String.self, forKey: .sessionID)) ?? ""
        agent = (try? c.decodeIfPresent(String.self, forKey: .agent)) ?? nil
        let sign = (try? c.decodeIfPresent(String.self, forKey: .token)) ?? nil
        token = sign == "/" || sign == "$" ? sign : nil
        items = c.lossy(SlashItem.self, .items)
    }
}

/// One saved prompt: text that only fills the message box.
public struct SavedPrompt: Codable, Hashable, Sendable, Identifiable {
    /// A stable identity for lists: the hub's id once saved, a local one before.
    public var id: String
    /// The hub's `sp_…` id; `nil` for a prompt not saved yet.
    public var serverID: String?
    public var label: String
    public var text: String
    /// The rule set's verdict on the repository and the words (hub-api.md §3): `pro` or `perso`.
    public var space: String

    public init(serverID: String? = nil, label: String = "", text: String, space: String = "pro") {
        self.id = serverID ?? "new-" + UUID().uuidString.lowercased()
        self.serverID = serverID
        self.label = label
        self.text = text
        self.space = space
    }

    enum CodingKeys: String, CodingKey { case id, label, text, space }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let wire = try c.decode(String.self, forKey: .id)
        guard !wire.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "id is empty")
        }
        self.init(
            serverID: wire, label: (try? c.decodeIfPresent(String.self, forKey: .label)) ?? "",
            text: try c.decode(String.self, forKey: .text), space: (try? c.decodeIfPresent(String.self, forKey: .space)) ?? "pro")
    }

    /// What goes to the hub: the id it gave, a label if there is one, the text.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(serverID, forKey: .id)
        if let label = trimmedLabel { try c.encode(label, forKey: .label) }
        try c.encode(text.trimmingCharacters(in: .whitespacesAndNewlines), forKey: .text)
    }

    public var trimmedLabel: String? {
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// What a row says: the label, else the prompt's first line.
    public var title: String {
        if let trimmedLabel { return trimmedLabel }
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        return line.trimmingCharacters(in: .whitespaces)
    }

    /// What the hub takes: a text with something besides blanks, and a label within the limits.
    public func isValid(limits: SavedPromptLimits = SavedPromptLimits()) -> Bool {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !body.isEmpty && body.count <= limits.text && (trimmedLabel?.count ?? 0) <= limits.label
    }
}

public struct SavedPromptLimits: Codable, Hashable, Sendable {
    public var perScope: Int
    public var repos: Int
    public var text: Int
    public var label: Int

    public init(perScope: Int = 30, repos: Int = 100, text: Int = 4000, label: Int = 40) {
        self.perScope = perScope
        self.repos = repos
        self.text = text
        self.label = label
    }

    enum CodingKeys: String, CodingKey {
        case perScope = "per_scope"
        case repos, text, label
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = SavedPromptLimits()
        perScope = (try? c.decodeIfPresent(Int.self, forKey: .perScope)) ?? defaults.perScope
        repos = (try? c.decodeIfPresent(Int.self, forKey: .repos)) ?? defaults.repos
        text = (try? c.decodeIfPresent(Int.self, forKey: .text)) ?? defaults.text
        label = (try? c.decodeIfPresent(Int.self, forKey: .label)) ?? defaults.label
    }
}

public struct RepoSavedPrompts: Codable, Hashable, Sendable, Identifiable {
    public var repo: String
    public var prompts: [SavedPrompt]

    public init(repo: String, prompts: [SavedPrompt] = []) {
        self.repo = repo
        self.prompts = prompts
    }

    public var id: String { repo }

    enum CodingKeys: String, CodingKey { case repo, prompts }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        repo = try c.decode(String.self, forKey: .repo)
        prompts = c.lossy(SavedPrompt.self, .prompts)
    }
}

/// `GET /sessions/remote/saved-prompts`
public struct SavedPromptsPage: Codable, Hashable, Sendable {
    /// The prompts kept for all repositories.
    public var all: [SavedPrompt]
    public var repos: [RepoSavedPrompts]
    public var limits: SavedPromptLimits

    public init(all: [SavedPrompt] = [], repos: [RepoSavedPrompts] = [], limits: SavedPromptLimits = SavedPromptLimits()) {
        self.all = all
        self.repos = repos
        self.limits = limits
    }

    enum CodingKeys: String, CodingKey { case all, repos, limits }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        all = c.lossy(SavedPrompt.self, .all)
        repos = c.lossy(RepoSavedPrompts.self, .repos)
        limits = (try? c.decodeIfPresent(SavedPromptLimits.self, forKey: .limits)) ?? SavedPromptLimits()
    }

    public func prompts(for repo: String) -> [SavedPrompt] {
        repos.first { $0.repo == repo }?.prompts ?? []
    }

    /// The same page with one list replaced (`repo: nil` is the one for all); an empty list forgets
    /// the repository.
    public func replacing(repo: String?, with prompts: [SavedPrompt]) -> SavedPromptsPage {
        var page = self
        guard let repo else {
            page.all = prompts
            return page
        }
        page.repos.removeAll { $0.repo == repo }
        if !prompts.isEmpty { page.repos.append(RepoSavedPrompts(repo: repo, prompts: prompts)) }
        page.repos.sort { $0.repo.localizedCaseInsensitiveCompare($1.repo) == .orderedAscending }
        return page
    }
}

/// `PUT /sessions/remote/saved-prompts`: replaces one list (`repo: nil` is the one for all).
public struct SavedPromptsSave: Encodable, Hashable, Sendable {
    public var repo: String?
    public var prompts: [SavedPrompt]

    public init(repo: String?, prompts: [SavedPrompt]) {
        self.repo = repo
        self.prompts = prompts
    }

    enum CodingKeys: String, CodingKey { case repo, prompts }

    /// `repo` is always written, as `null` for the list kept for all.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(repo, forKey: .repo)
        try c.encode(prompts, forKey: .prompts)
    }
}

/// The hub's answer to a save: the list as kept, with ids.
public struct SavedPromptsAnswer: Codable, Hashable, Sendable {
    public var repo: String?
    public var prompts: [SavedPrompt]

    public init(repo: String? = nil, prompts: [SavedPrompt] = []) {
        self.repo = repo
        self.prompts = prompts
    }

    enum CodingKeys: String, CodingKey { case repo, prompts }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        repo = (try? c.decodeIfPresent(String.self, forKey: .repo)) ?? nil
        prompts = c.lossy(SavedPrompt.self, .prompts)
    }
}
