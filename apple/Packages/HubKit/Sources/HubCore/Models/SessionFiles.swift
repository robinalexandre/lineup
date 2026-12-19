import Foundation

/// One file of a session's folder in `GET /sessions/{id}/files` (hub-api.md §8.21).
public struct SessionFileEntry: Codable, Hashable, Sendable, Identifiable {
    /// Relative to the folder, with `/`.
    public var path: String
    public var size: Int

    public var id: String { path }

    public init(path: String, size: Int = 0) {
        self.path = path
        self.size = size
    }

    enum CodingKeys: String, CodingKey { case path, size }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        path = try values.decode(String.self, forKey: .path)
        guard !path.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .path, in: values, debugDescription: "path is empty")
        }
        size = max(0, (try? values.decodeIfPresent(Int.self, forKey: .size)) ?? 0)
    }

    /// The last component.
    public var name: String { path.split(separator: "/").last.map(String.init) ?? path }

    /// The lower-cased extension, `""` for none.
    public var fileExtension: String { SessionFileKind.fileExtension(of: path) }
}

/// `GET /sessions/{id}/files?q=`: the paths git lists in a session's folder, sorted, at most
/// 5 000 (`truncated` past that). Read live on the session's computer; the hub keeps nothing.
public struct SessionFileTree: Codable, Hashable, Sendable {
    public var sessionID: String
    /// The folder's name.
    public var name: String?
    public var branch: String?
    public var truncated: Bool
    public var files: [SessionFileEntry]

    public init(sessionID: String = "", name: String? = nil, branch: String? = nil, truncated: Bool = false, files: [SessionFileEntry] = []) {
        self.sessionID = sessionID
        self.name = name
        self.branch = branch
        self.truncated = truncated
        self.files = files
    }

    enum CodingKeys: String, CodingKey {
        case name, branch, truncated, files
        case sessionID = "session_id"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = (try? values.decodeIfPresent(String.self, forKey: .sessionID)) ?? ""
        name = (try? values.decodeIfPresent(String.self, forKey: .name))?.flatMap { $0.isEmpty ? nil : $0 }
        branch = (try? values.decodeIfPresent(String.self, forKey: .branch))?.flatMap { $0.isEmpty ? nil : $0 }
        truncated = (try? values.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
        files = ((try? values.decodeIfPresent([Lenient<SessionFileEntry>].self, forKey: .files)) ?? []).compactMap(\.value)
    }

    public var isEmpty: Bool { files.isEmpty }
}

/// What a file is, as the runner read it.
public enum SessionFileKind: String, LenientEnum, CaseIterable {
    case text
    case image
    case pdf
    case binary
    case tooLarge = "too_large"
    case unknown

    public static let unknownValue = SessionFileKind.unknown

    /// The lower-cased extension of a path (`""` for none or for a dotfile).
    public static func fileExtension(of path: String) -> String {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        return String(name[name.index(after: dot)...]).lowercased()
    }

    /// Extensions drawn as Markdown, with a source view beside.
    public static let markdownExtensions: Set<String> = ["md", "markdown", "mdx"]
}

/// `GET /sessions/{id}/files/content?path=`: one file, read-only. A text is redacted on the
/// computer and again on the hub and cut at 200 000 characters; `data` holds an image
/// (1.5 MB at most) or a PDF (3 MB at most) in base64; `binary` and `too_large` are only named.
public struct SessionFileContent: Codable, Hashable, Sendable {
    public var path: String
    public var size: Int
    public var kind: SessionFileKind
    /// The media type of an image or a PDF.
    public var type: String?
    public var text: String?
    /// Base64.
    public var data: String?
    public var truncated: Bool
    /// Secrets were masked in the text.
    public var redacted: Bool

    public init(
        path: String, size: Int = 0, kind: SessionFileKind = .text, type: String? = nil, text: String? = nil, data: String? = nil,
        truncated: Bool = false, redacted: Bool = false
    ) {
        self.path = path
        self.size = size
        self.kind = kind
        self.type = type
        self.text = text
        self.data = data
        self.truncated = truncated
        self.redacted = redacted
    }

    enum CodingKeys: String, CodingKey { case path, size, kind, type, text, data, truncated, redacted }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        path = (try? values.decodeIfPresent(String.self, forKey: .path)) ?? ""
        size = max(0, (try? values.decodeIfPresent(Int.self, forKey: .size)) ?? 0)
        kind = (try? values.decodeIfPresent(SessionFileKind.self, forKey: .kind)) ?? .unknown
        type = (try? values.decodeIfPresent(String.self, forKey: .type))?.flatMap { $0.isEmpty ? nil : $0 }
        text = try? values.decodeIfPresent(String.self, forKey: .text)
        data = (try? values.decodeIfPresent(String.self, forKey: .data))?.flatMap { $0.isEmpty ? nil : $0 }
        truncated = (try? values.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
        redacted = (try? values.decodeIfPresent(Bool.self, forKey: .redacted)) ?? false
    }

    /// The bytes of an image or a PDF.
    public var bytes: Data? { data.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) } }

    /// A text file drawn as Markdown.
    public var isMarkdown: Bool { kind == .text && SessionFileKind.markdownExtensions.contains(SessionFileKind.fileExtension(of: path)) }
}

/// `POST /sessions/{id}/files/upload`: one file added to a folder of the worktree. A trusted
/// device only, after the user confirmed the exact path; never over an existing file.
public struct SessionFileUpload: Codable, Hashable, Sendable {
    /// The most the hub takes: 4 MB of bytes.
    public static let maxBytes = 4_000_000

    /// The folder in the worktree, `""` for its top.
    public var dir: String
    public var name: String
    /// Base64.
    public var data: String
    public var confirmed: Bool

    public init(dir: String, name: String, data: Data, confirmed: Bool = true) {
        self.dir = dir
        self.name = name
        self.data = data.base64EncodedString()
        self.confirmed = confirmed
    }

    /// The path the file will have.
    public var path: String { dir.isEmpty ? name : "\(dir)/\(name)" }

    /// Whether a name can be added: one plain component the hub will not refuse. A `.env`-like
    /// file or a key is never written.
    public enum NameCheck: Sendable, Hashable {
        case ok, bad, secret
    }

    public static func check(name: String) -> NameCheck {
        if name.isEmpty || name.count > 200 || name == "." || name == ".." || name.contains("/") || name.contains("\\")
            || name != name.trimmingCharacters(in: .whitespacesAndNewlines)
            || name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f })
        { return .bad }
        let lower = name.lowercased()
        let secretNames: Set<String> = [
            ".envrc", ".netrc", ".npmrc", ".pypirc", ".git-credentials", ".htpasswd", "credentials", "credentials.json",
            "id_rsa", "id_rsa.pub", "id_dsa", "id_dsa.pub", "id_ed25519", "id_ed25519.pub", "id_ecdsa", "id_ecdsa.pub",
        ]
        let secretExtensions: Set<String> = ["pem", "key", "p12", "pfx", "jks", "keystore", "ppk", "kdbx"]
        if lower == ".env" || lower.hasPrefix(".env.") || secretNames.contains(lower)
            || secretExtensions.contains(SessionFileKind.fileExtension(of: lower))
        { return .secret }
        return .ok
    }
}

/// `POST …/files/upload`'s `201`.
public struct SessionFileUploaded: Codable, Hashable, Sendable {
    public var path: String
    public var size: Int

    public init(path: String, size: Int = 0) {
        self.path = path
        self.size = size
    }

    enum CodingKeys: String, CodingKey { case path, size }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        path = (try? values.decodeIfPresent(String.self, forKey: .path)) ?? ""
        size = max(0, (try? values.decodeIfPresent(Int.self, forKey: .size)) ?? 0)
    }
}

/// A flat list of paths as a folder tree.
public struct SessionFileNode: Hashable, Sendable, Identifiable {
    public var name: String
    /// The folder's or the file's full path.
    public var path: String
    public var isFolder: Bool
    public var size: Int
    public var children: [SessionFileNode]

    public var id: String { (isFolder ? "d:" : "f:") + path }

    /// Folders first, then files, each by name.
    public static func tree(_ files: [SessionFileEntry]) -> [SessionFileNode] {
        final class Builder {
            var name: String
            var path: String
            var isFolder: Bool
            var size: Int
            var children: [Builder] = []
            var index: [String: Builder] = [:]

            init(name: String, path: String, isFolder: Bool, size: Int) {
                self.name = name
                self.path = path
                self.isFolder = isFolder
                self.size = size
            }

            func node() -> SessionFileNode {
                let ordered = children.sorted {
                    if $0.isFolder != $1.isFolder { return $0.isFolder }
                    return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
                return SessionFileNode(name: name, path: path, isFolder: isFolder, size: size, children: ordered.map { $0.node() })
            }
        }
        let root = Builder(name: "", path: "", isFolder: true, size: 0)
        for file in files {
            var current = root
            let parts = file.path.split(separator: "/").map(String.init)
            for (offset, part) in parts.enumerated() {
                let last = offset == parts.count - 1
                let key = (last ? "f:" : "d:") + part
                if let found = current.index[key] {
                    current = found
                } else {
                    let child = Builder(
                        name: part, path: parts[...offset].joined(separator: "/"), isFolder: !last, size: last ? file.size : 0)
                    current.children.append(child)
                    current.index[key] = child
                    current = child
                }
            }
        }
        return root.node().children
    }

    /// One visible line of the tree.
    public struct Row: Hashable, Sendable, Identifiable {
        public var node: SessionFileNode
        public var depth: Int

        public var id: String { node.id }
    }

    /// The lines to draw: every folder in `expanded` shows its children below it.
    public static func rows(_ nodes: [SessionFileNode], expanded: Set<String>, depth: Int = 0) -> [Row] {
        var result: [Row] = []
        for node in nodes {
            result.append(Row(node: node, depth: depth))
            if node.isFolder, expanded.contains(node.path) {
                result += rows(node.children, expanded: expanded, depth: depth + 1)
            }
        }
        return result
    }

    /// Every folder that holds a listed file, shortest first, for "Add a file…" (the top, `""`,
    /// is not in the list).
    public static func folders(of files: [SessionFileEntry], limit: Int = 300) -> [String] {
        var found = Set<String>()
        for file in files {
            let parts = file.path.split(separator: "/").dropLast().map(String.init)
            for offset in parts.indices { found.insert(parts[...offset].joined(separator: "/")) }
        }
        let sorted = found.sorted { $0.count != $1.count ? $0.count < $1.count : $0 < $1 }
        return Array(sorted.prefix(limit))
    }
}

/// "Mention in message": a file's path waits, in memory only, for the session's message box, and
/// is written there as inline code when the box next shows. Nothing is sent (hub-api.md §8.21).
public enum SessionMention {
    /// The message with each path appended as inline code, separated from the words before it.
    public static func apply(_ paths: [String], to text: String) -> String {
        guard !paths.isEmpty else { return text }
        let mentions = paths.map { "`" + $0.replacingOccurrences(of: "`", with: "'") + "`" }.joined(separator: " ")
        let gap = text.isEmpty || text.last?.isWhitespace == true ? "" : " "
        return text + gap + mentions + " "
    }
}
