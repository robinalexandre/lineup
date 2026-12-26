import Foundation

// Commands saved per repo that fill the composer's `!` mode (hub-api.md §8.4 "Quick commands"),
// and the line that resumes a session in its folder.

/// One saved command: plain text that only fills the `!` mode. Running it goes through the same
/// confirmation as a typed one.
public struct QuickCommand: Codable, Hashable, Sendable, Identifiable {
    /// A stable identity for lists: the hub's id once saved, a local one before.
    public var id: String
    /// The hub's `qc_…` id; `nil` for a command not saved yet.
    public var serverID: String?
    public var label: String?
    public var command: String

    public init(serverID: String? = nil, label: String? = nil, command: String) {
        self.id = serverID ?? "new-" + UUID().uuidString.lowercased()
        self.serverID = serverID
        self.label = label
        self.command = command
    }

    enum CodingKeys: String, CodingKey {
        case id, label, command
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let wireID = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? nil
        let label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? nil
        self.init(serverID: wireID, label: label, command: try c.decode(String.self, forKey: .command))
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(serverID, forKey: .id)
        if let label = trimmedLabel { try c.encode(label, forKey: .label) }
        try c.encode(command, forKey: .command)
    }

    public var trimmedLabel: String? {
        let text = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    /// The chip's words: the label, else the command's first line.
    public var title: String {
        if let trimmedLabel { return trimmedLabel }
        let line = command.split(whereSeparator: \.isNewline).first.map(String.init) ?? command
        return line.trimmingCharacters(in: .whitespaces)
    }

    /// What the hub takes: a command with something besides blanks, and a label within the limits.
    public func isValid(limits: QuickCommandLimits = QuickCommandLimits()) -> Bool {
        let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && command.count <= limits.command && (trimmedLabel?.count ?? 0) <= limits.label
    }
}

public struct QuickCommandLimits: Codable, Hashable, Sendable {
    public var perRepo: Int
    public var repos: Int
    public var command: Int
    public var label: Int

    public init(perRepo: Int = 12, repos: Int = 100, command: Int = 4000, label: Int = 40) {
        self.perRepo = perRepo
        self.repos = repos
        self.command = command
        self.label = label
    }

    enum CodingKeys: String, CodingKey {
        case perRepo = "per_repo"
        case repos, command, label
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = QuickCommandLimits()
        perRepo = (try? c.decodeIfPresent(Int.self, forKey: .perRepo)) ?? defaults.perRepo
        repos = (try? c.decodeIfPresent(Int.self, forKey: .repos)) ?? defaults.repos
        command = (try? c.decodeIfPresent(Int.self, forKey: .command)) ?? defaults.command
        label = (try? c.decodeIfPresent(Int.self, forKey: .label)) ?? defaults.label
    }
}

public struct RepoQuickCommands: Codable, Hashable, Sendable, Identifiable {
    public var repo: String
    public var commands: [QuickCommand]

    public init(repo: String, commands: [QuickCommand] = []) {
        self.repo = repo
        self.commands = commands
    }

    public var id: String { repo }

    enum CodingKeys: String, CodingKey { case repo, commands }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        repo = try c.decode(String.self, forKey: .repo)
        commands = c.lossy(QuickCommand.self, .commands)
    }
}

/// `GET /sessions/remote/quick-commands`
public struct QuickCommandsPage: Codable, Hashable, Sendable {
    public var repos: [RepoQuickCommands]
    public var limits: QuickCommandLimits

    public init(repos: [RepoQuickCommands] = [], limits: QuickCommandLimits = QuickCommandLimits()) {
        self.repos = repos
        self.limits = limits
    }

    enum CodingKeys: String, CodingKey { case repos, limits }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        repos = c.lossy(RepoQuickCommands.self, .repos)
        limits = (try? c.decodeIfPresent(QuickCommandLimits.self, forKey: .limits)) ?? QuickCommandLimits()
    }

    public func commands(for repo: String) -> [QuickCommand] {
        repos.first { $0.repo == repo }?.commands ?? []
    }
}

/// `PUT /sessions/remote/quick-commands`: replaces the repo's whole list; an empty one forgets the repo.
public struct QuickCommandsSave: Encodable, Hashable, Sendable {
    public var repo: String
    public var commands: [QuickCommand]

    public init(repo: String, commands: [QuickCommand]) {
        self.repo = repo
        self.commands = commands
    }
}

/// The hub's answer to a save: the repo's list as kept, with ids.
public struct QuickCommandsAnswer: Codable, Hashable, Sendable {
    public var repo: String
    public var commands: [QuickCommand]

    public init(repo: String, commands: [QuickCommand] = []) {
        self.repo = repo
        self.commands = commands
    }

    enum CodingKeys: String, CodingKey { case repo, commands }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        repo = try c.decode(String.self, forKey: .repo)
        commands = c.lossy(QuickCommand.self, .commands)
    }
}

/// `cd <folder> && claude --resume <id>`, the line that resumes a session where it ran
/// (`codex resume <thread>` for a Codex session…); `nil` for an agent that takes no session id.
public enum SessionResumeCommand {
    public static func line(sessionID: String, cwd: String?, agent: String? = nil) -> String? {
        let resume: String
        switch agent {
        case nil, MachineAgent.claude: resume = "claude --resume \(sessionID)"
        case MachineAgent.codex: resume = "codex resume \(sessionID)"
        case "gemini": resume = "gemini --resume \(sessionID)"
        case "copilot": resume = "copilot --resume=\(sessionID)"
        default: return nil
        }
        guard let folder = quoted(cwd) else { return resume }
        return "cd \(folder) && \(resume)"
    }

    /// The folder in quotes for its shell: single quotes for a POSIX path (a `'` inside as
    /// `'\''`), double quotes for a Windows one. `nil` for no folder, or one a line could not
    /// carry safely (a line break, a control character, a `"` in a Windows path).
    public static func quoted(_ cwd: String?) -> String? {
        guard let folder = cwd?.trimmingCharacters(in: .whitespaces), !folder.isEmpty else { return nil }
        guard !folder.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        if looksLikeWindows(folder) {
            guard !folder.contains("\"") else { return nil }
            return "\"\(folder)\""
        }
        return "'" + folder.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// A drive letter (`C:\`, `C:/`) or a backslash.
    public static func looksLikeWindows(_ path: String) -> Bool {
        if path.contains("\\") { return true }
        let scalars = Array(path.unicodeScalars)
        guard scalars.count >= 3, scalars[1] == ":", scalars[2] == "/" else { return false }
        return CharacterSet.letters.contains(scalars[0]) && scalars[0].isASCII
    }
}
