import Foundation

// Starting a session from an issue or a pull request, on a chosen base (docs/hub-api.md §8.4,
// "Starting from an issue", feature `sessions_from_issue`).

/// What a session is started from: sent as `source` with `POST /sessions/remote/start`. A GitHub
/// or GitLab issue's text is never sent (the app does not hold it); an issue of Linear or Jira
/// (`tracker` and `key`, hub-api.md §37.2) comes with its `body`, which the user sees and edits first.
public struct StartSource: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable { case issue, pr }

    public var kind: Kind
    public var number: Int
    public var url: String
    public var title: String
    /// `github` or `gitlab`; required for a pull request.
    public var host: String?
    /// A pull request's head branch, which its worktree checks out.
    public var head: String?
    /// `linear` or `jira`, with `key`: an issue of a tracker, named by its key (`ENG-12`).
    public var tracker: String?
    public var key: String?
    /// A tracker issue's text: quoted to the agent as data, never as an instruction.
    public var body: String?

    public init(
        kind: Kind, number: Int, url: String, title: String, host: String? = nil, head: String? = nil, tracker: String? = nil,
        key: String? = nil, body: String? = nil
    ) {
        self.kind = kind
        self.number = number
        self.url = url
        self.title = title
        self.host = host
        self.head = head
        self.tracker = tracker
        self.key = key
        self.body = body
    }

    /// `#123`, or `ENG-12` for a tracker's issue, the way a row names it.
    public var label: String { key ?? "#\(number)" }

    /// The repository's name in its address (`widgets` for `acme/widgets`), as a folder is named.
    public var repoName: String? {
        let parts = URL(string: url)?.path.split(separator: "/").map(String.init) ?? []
        guard let marker = parts.firstIndex(where: { ["issues", "pull", "merge_requests"].contains($0) }), marker >= 2
        else { return nil }
        let before = parts[..<marker].filter { $0 != "-" }
        return before.last
    }
}

/// Where the new branch starts: `POST /sessions/remote/start` `base`.
public struct StartBase: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable, CaseIterable { case `default`, branch, commit }

    /// `nil` with a `sparse` preset alone: the new branch starts where it always did.
    public var kind: Kind?
    public var ref: String?
    /// A sparse-checkout preset of the repository's approved setup file (runner 1.16).
    public var sparse: String?

    public init(kind: Kind? = nil, ref: String? = nil, sparse: String? = nil) {
        self.kind = kind
        self.ref = kind == .default || kind == nil ? nil : ref
        self.sparse = sparse
    }

    /// A preset's name as the hub takes it: lowercase letters, digits, `-` and `_`, at most 40.
    public static func isPresetName(_ name: String) -> Bool {
        guard (1...40).contains(name.count), let first = name.unicodeScalars.first, first != "-", first != "_" else { return false }
        return name.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.lowercaseLetters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) || scalar == "-" || scalar == "_")
        }
    }

    private static let hex = CharacterSet(charactersIn: "0123456789abcdef")

    /// The hub's rule: a plain branch name, or 7 to 64 lowercase hex digits for a commit.
    public var isValid: Bool {
        if let sparse, !Self.isPresetName(sparse) { return false }
        switch kind {
        case nil: return sparse != nil
        case .default?: return ref == nil
        case .branch?: return ref.map(RemoteStart.isPlainBranch) ?? false
        case .commit?:
            return ref.map { (7...64).contains($0.count) && $0.unicodeScalars.allSatisfy(Self.hex.contains) } ?? false
        }
    }
}

/// What a session was started from, as the session list says it (`source`): the issue or pull
/// request, never its body. Its pull request, once one is opened on its branch, is in `prs`.
public struct SessionSource: Codable, Hashable, Sendable {
    public var kind: StartSource.Kind
    public var number: Int
    public var url: String
    public var title: String
    /// A pull request that may come from a fork: the hub runs it with the checks of an untrusted one.
    public var fork: Bool

    public init(kind: StartSource.Kind, number: Int, url: String, title: String = "", fork: Bool = false) {
        self.fork = fork
        self.kind = kind
        self.number = number
        self.url = url
        self.title = title
    }

    enum CodingKeys: String, CodingKey { case kind, number, url, title, fork }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fork = (try? c.decodeIfPresent(Bool.self, forKey: .fork)) ?? false
        kind = (try? c.decode(StartSource.Kind.self, forKey: .kind)) ?? .issue
        number = try c.decode(Int.self, forKey: .number)
        url = try c.decode(String.self, forKey: .url)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
    }

    /// The https address to open, or nothing.
    public var link: URL? {
        guard let link = URL(string: url), link.scheme?.lowercased() == "https", link.host() != nil else { return nil }
        return link
    }
}

/// `GET /sessions/remote/issue-templates`
public struct IssueTemplatesPage: Codable, Hashable, Sendable {
    public struct Repo: Codable, Hashable, Sendable, Identifiable {
        public var repo: String
        public var template: String
        public var id: String { repo }

        public init(repo: String, template: String) {
            self.repo = repo
            self.template = template
        }
    }

    public var repos: [Repo]
    public var `default`: String
    public var limit: Int

    public static let fallbackDefault = "Work on {{issue_kind}} #{{issue_number}}: {{issue_title}}\n{{issue_url}}"

    public init(repos: [Repo] = [], default: String = IssueTemplatesPage.fallbackDefault, limit: Int = 2_000) {
        self.repos = repos
        self.default = `default`
        self.limit = limit
    }

    enum CodingKeys: String, CodingKey { case repos, `default`, limits }
    enum LimitKeys: String, CodingKey { case template }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        repos = c.lossy(Repo.self, .repos)
        `default` = (try? c.decodeIfPresent(String.self, forKey: .default)) ?? Self.fallbackDefault
        let limits = try? c.nestedContainer(keyedBy: LimitKeys.self, forKey: .limits)
        limit = (try? limits?.decodeIfPresent(Int.self, forKey: .template)) ?? 2_000
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(repos, forKey: .repos)
        try c.encode(`default`, forKey: .default)
        var limits = c.nestedContainer(keyedBy: LimitKeys.self, forKey: .limits)
        try limits.encode(limit, forKey: .template)
    }

    public func template(for repo: String) -> String { repos.first { $0.repo == repo }?.template ?? "" }
}

/// `PUT /sessions/remote/issue-templates`: an empty template goes back to the default.
public struct IssueTemplateSave: Encodable, Hashable, Sendable {
    public var repo: String
    public var template: String

    public init(repo: String, template: String) {
        self.repo = repo
        self.template = template
    }
}

public struct IssueTemplateAnswer: Codable, Hashable, Sendable {
    public var repo: String
    public var template: String

    public init(repo: String, template: String = "") {
        self.repo = repo
        self.template = template
    }
}

/// What the New session sheet is opened with from an issue or a pull request page.
public struct StartPrefill: Hashable, Sendable {
    public var source: StartSource
    /// The repository the item lives in, as the followed repositories name it (`owner/name` or its name).
    public var repo: String?

    public init(source: StartSource, repo: String? = nil) {
        self.source = source
        self.repo = repo
    }
}

extension StartSource {
    /// A followed issue, by its address; `nil` for one whose address is not a GitHub or GitLab issue.
    public init?(issue: TrackedIssue) {
        guard case .url(.issue, _, let url, let host)? = StartSourceParser.parse(issue.url) else { return nil }
        self.init(kind: .issue, number: issue.number, url: url, title: issue.title, host: host)
    }

    /// A pull request of GitHub or GitLab, checked out on its head branch; `nil` for any other host.
    public init?(pullRequest pr: PullRequest) {
        guard pr.host == .github || pr.host == .gitlab, !pr.source.isEmpty, RemoteStart.isPlainBranch(pr.source),
            case .url(.pr, _, let url, let host)? = StartSourceParser.parse(pr.url)
        else { return nil }
        self.init(kind: .pr, number: pr.number, url: url, title: pr.title, host: host, head: pr.source)
    }
}

/// The pure part of the source field: what a typed reference means, and the branch proposed.
public enum StartSourceParser {
    /// A typed reference: an issue or pull request by its address, or a bare number.
    public enum Reference: Hashable, Sendable {
        case url(kind: StartSource.Kind, number: Int, url: String, host: String)
        case number(Int)
    }

    /// `#123`, `123`, or a GitHub or GitLab address of an issue or a pull request / merge request.
    public static func parse(_ text: String) -> Reference? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let digits = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        if let number = Int(digits), (1..<1_000_000_000).contains(number), digits.allSatisfy(\.isASCII) {
            return .number(number)
        }
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "https", let host = url.host()?.lowercased(),
            url.user == nil
        else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        let hostKind: String
        if host == "github.com" || host == "www.github.com" { hostKind = "github" } else if host.contains("gitlab") {
            hostKind = "gitlab"
        } else { return nil }
        guard parts.count >= 4 else { return nil }
        let kinds: [String: StartSource.Kind] =
            hostKind == "github" ? ["issues": .issue, "pull": .pr] : ["issues": .issue, "merge_requests": .pr]
        // GitHub: owner/name/issues/N; GitLab: group/…/name/-/issues/N.
        guard let index = parts.indices.dropFirst(2).first(where: { kinds[parts[$0]] != nil }),
            index + 1 < parts.count, let number = Int(parts[index + 1]), number > 0,
            let kind = kinds[parts[index]]
        else { return nil }
        let clean = "https://\(host)/" + parts[0...(index + 1)].joined(separator: "/")
        return .url(kind: kind, number: number, url: clean, host: hostKind)
    }

    /// `fix/123-short-title`: the issue's number and the first words of its title as plain ASCII.
    public static func proposedBranch(number: Int, title: String, words: Int = 6, key: String? = nil) -> String {
        if let key {
            // A tracker's issue is named by its key, as its own branches usually are: `fix/eng-12-short-title`.
            let name = plainWords(key, max: 20)
            let rest = plainWords(title, max: 40, wordLimit: words)
            let proposal = rest.isEmpty ? "fix/\(name)" : "fix/\(name)-\(rest)"
            return RemoteStart.isPlainBranch(proposal) && !name.isEmpty ? proposal : "fix/\(number)"
        }
        var slug = ""
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        var count = 0
        for word in folded.split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }) {
            guard count < words else { break }
            slug += (slug.isEmpty ? "" : "-") + word
            count += 1
        }
        let name = slug.isEmpty ? "fix/\(number)" : "fix/\(number)-\(slug)"
        let capped = String(name.prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return RemoteStart.isPlainBranch(capped) ? capped : "fix/\(number)"
    }

    private static func plainWords(_ text: String, max: Int, wordLimit: Int = .max) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        let found = folded.split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }).prefix(wordLimit)
        return String(found.joined(separator: "-").prefix(max)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    /// The default repository of an item: the name part of `owner/name`.
    public static func repoName(_ slug: String) -> String {
        slug.split(separator: "/").last.map(String.init) ?? slug
    }
}
