import Foundation

/// The logic of the message box's menus (hub-api.md §8.26, the web app's `aids/model.ts`): when `@` or
/// the command sign opens one and when it must not (an email address, a path), how a path is filtered
/// quickly and written the way each agent expects, and where a saved prompt goes. Nothing here sends.
public enum ComposerMenus {
    public enum Kind: Hashable, Sendable {
        case file
        case command
    }

    /// The word under the caret that opens a menu: its range in the box and what follows its sign.
    public struct Trigger: Hashable, Sendable {
        public var kind: Kind
        /// Offsets in characters of the box's text.
        public var start: Int
        public var end: Int
        public var query: String
    }

    // MARK: Opening

    /// A command or skill name is typed after its sign: no space and no slash.
    public static func isCommandName(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, text.count <= 80, isAlphanumeric(first) else { return false }
        return text.unicodeScalars.allSatisfy { isAlphanumeric($0) || "_.:@-".unicodeScalars.contains($0) }
    }

    private static func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar))
    }

    /// The menu the caret is in, if any. `@` opens the files menu on a word that starts with it (so an
    /// email address never does); the command sign opens the commands menu only at the very start of
    /// the message and only while what follows could still be a name (so `/usr/bin` or `$5` never
    /// does). The caret must end the word.
    public static func trigger(in text: String, caret: Int, files: Bool, command: Character?) -> Trigger? {
        let chars = Array(text)
        guard caret >= 1, caret <= chars.count else { return nil }
        if caret < chars.count, !chars[caret].isWhitespace { return nil }
        var start = caret
        while start > 0, !chars[start - 1].isWhitespace { start -= 1 }
        let word = Array(chars[start..<caret])
        guard let sign = word.first else { return nil }
        if files, sign == "@" {
            var query = String(word.dropFirst())
            if query.hasPrefix("\"") { query.removeFirst() }
            return Trigger(kind: .file, start: start, end: caret, query: query)
        }
        if let command, sign == command, String(chars[0..<start]).allSatisfy(\.isWhitespace) {
            let query = String(word.dropFirst())
            if query.allSatisfy({ $0.isASCII && ("_.:@-".contains($0) || $0.isLetter || $0.isNumber) }) {
                return Trigger(kind: .command, start: start, end: caret, query: query)
            }
        }
        return nil
    }

    /// The box with the word the menu was opened on replaced by what was picked; the caret after it.
    public static func replace(_ trigger: Trigger, in text: String, with insert: String) -> (text: String, caret: Int) {
        let chars = Array(text)
        let end = min(trigger.end, chars.count)
        let start = min(trigger.start, end)
        let next = String(chars[0..<start]) + insert + String(chars[end...])
        return (next, start + insert.count)
    }

    // MARK: Files and folders

    public struct PathHit: Hashable, Sendable, Identifiable {
        public var path: String
        public var isFolder: Bool
        public var id: String { (isFolder ? "d:" : "f:") + path }

        public init(path: String, isFolder: Bool) {
            self.path = path
            self.isFolder = isFolder
        }
    }

    /// Every folder that holds a listed file, shortest first, the top not included.
    public static func folders(of paths: [String], limit: Int = 3000) -> [String] {
        var found = Set<String>()
        for path in paths {
            let parts = path.split(separator: "/", omittingEmptySubsequences: true).dropLast()
            var built = ""
            for part in parts {
                built = built.isEmpty ? String(part) : built + "/" + part
                found.insert(built)
            }
        }
        return Array(found.sorted { ($0.count, $0) < ($1.count, $1) }.prefix(limit))
    }

    private static func isSubsequence(_ needle: [UInt8], of haystack: [UInt8]) -> Bool {
        var at = 0
        for byte in haystack where at < needle.count && byte == needle[at] { at += 1 }
        return at == needle.count
    }

    /// The best paths for what was typed after `@`, files and folders together: a name that starts
    /// with it, a name that holds it, a path that holds it, then the letters in order. With nothing
    /// typed, the top of the folder. One pass over the list, so a large repository stays quick.
    public static func search(files: [String], folders: [String], query: String, limit: Int = 40) -> [PathHit] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        let bytes = Array(needle.utf8)
        var scored: [(hit: PathHit, score: Int)] = []
        func consider(_ path: String, folder: Bool) {
            let plain = path.lowercased()
            let name = plain.split(separator: "/", omittingEmptySubsequences: true).last.map(String.init) ?? plain
            let lower = folder ? plain + "/" : plain
            let score: Int
            if needle.isEmpty {
                guard !path.contains("/") else { return }
                score = folder ? 0 : 1
            } else if name.hasPrefix(needle) {
                score = 0
            } else if name.contains(needle) {
                score = 1
            } else if lower.contains(needle) {
                score = 2
            } else if bytes.count > 1, isSubsequence(bytes, of: Array(lower.utf8)) {
                score = 3
            } else {
                return
            }
            scored.append((PathHit(path: path, isFolder: folder), score * 2 + (folder ? 0 : 1)))
        }
        for path in folders.prefix(20_000) { consider(path, folder: true) }
        for path in files.prefix(20_000) { consider(path, folder: false) }
        scored.sort {
            if $0.score != $1.score { return $0.score < $1.score }
            if !needle.isEmpty, $0.hit.path.count != $1.hit.path.count { return $0.hit.path.count < $1.hit.path.count }
            return $0.hit.path < $1.hit.path
        }
        return scored.prefix(limit).map(\.hit)
    }

    /// Agents that take a file written `@path`; Codex takes the path alone.
    public static let atAgents: Set<String> = ["claude", "gemini", "opencode", "copilot", "cursor"]

    private static let plainPath: Set<Character> = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_./+@%=,:~#-")

    /// A path as the session's agent expects it: `@path` for Claude Code, Gemini CLI, OpenCode, Copilot
    /// CLI and Cursor CLI, the path alone for Codex, in double quotes when it holds a space or an odd
    /// character, a folder with its closing slash. `nil` for a path that cannot be quoted (a double
    /// quote, a backslash or a control character): it is not offered.
    public static func mention(agent: String, path: String, isFolder: Bool) -> String? {
        let target = isFolder ? path + "/" : path
        for scalar in target.unicodeScalars where scalar == "\"" || scalar == "\\" || scalar.value < 32 || scalar.value == 127 {
            return nil
        }
        let written = target.allSatisfy { plainPath.contains($0) } ? target : "\"\(target)\""
        return atAgents.contains(agent) ? "@" + written : written
    }

    /// What replaces the typed word for a hit: the mention and a space, except for a plain folder,
    /// which stays open so the next letters narrow the search inside it.
    public static func insertion(agent: String, hit: PathHit) -> String? {
        guard let token = mention(agent: agent, path: hit.path, isFolder: hit.isFolder) else { return nil }
        return hit.isFolder && !token.hasSuffix("\"") ? token : token + " "
    }

    // MARK: Commands and skills

    /// The commands and skills that fit what was typed after the sign: names first, then descriptions.
    public static func filter(_ items: [SlashItem], query: String, limit: Int = 50) -> [SlashItem] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return Array(items.prefix(limit)) }
        let order: [SlashScope: Int] = [.builtin: 0, .project: 1, .user: 2, .plugin: 3]
        var scored: [(item: SlashItem, score: Int)] = []
        for item in items {
            let name = item.name.lowercased()
            let bare = name.split(separator: ":", omittingEmptySubsequences: false).last.map(String.init) ?? name
            if name.hasPrefix(needle) || bare.hasPrefix(needle) {
                scored.append((item, 0))
            } else if name.contains(needle) {
                scored.append((item, 1))
            } else if item.description?.lowercased().contains(needle) == true {
                scored.append((item, 2))
            }
        }
        scored.sort { ($0.score, order[$0.item.scope] ?? 9) < ($1.score, order[$1.item.scope] ?? 9) }
        return scored.prefix(limit).map(\.item)
    }

    /// What replaces the typed word for a command or skill: its sign and name, and a space.
    public static func insertion(sign: Character, item: SlashItem) -> String {
        "\(sign)\(item.name) "
    }

    /// The sign an agent takes before its commands and skills, `nil` for an agent without any.
    public static func commandSign(agent: String) -> Character? {
        switch agent {
        case "claude": "/"
        case "codex": "$"
        default: nil
        }
    }

    // MARK: Saved prompts

    /// The prompts to offer a session: its repository's first, then the ones for all.
    public static func prompts(in page: SavedPromptsPage?, repo: String?) -> (repo: [SavedPrompt], all: [SavedPrompt]) {
        guard let page else { return ([], []) }
        let own = repo.map { page.prompts(for: $0) } ?? []
        return (own, page.all)
    }

    /// The box with a saved prompt put at the caret, on a line of its own; never sent.
    public static func inserting(_ prompt: String, into text: String, caret: Int) -> (text: String, caret: Int) {
        let chars = Array(text)
        let at = min(max(caret, 0), chars.count)
        var before = String(chars[0..<at])
        while let last = before.last, last.isWhitespace { before.removeLast() }
        var after = String(chars[at...])
        while let first = after.first, first.isWhitespace { after.removeFirst() }
        let head = before.isEmpty ? "" : before + "\n\n"
        let tail = after.isEmpty ? "" : "\n\n" + after
        return (head + prompt + tail, head.count + prompt.count)
    }
}
