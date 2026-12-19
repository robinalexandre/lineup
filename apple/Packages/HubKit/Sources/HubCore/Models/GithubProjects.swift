import Foundation

// GitHub Projects (docs/hub-api.md §38, served with `dev`): the projects the hub's GitHub token
// reaches, one as a table or as a board by its Status field, and a card moved to another status,
// written back to GitHub. What GitHub holds (titles, names) is third-party text. Read leniently:
// a field a hub leaves out is unknown, one bad item never costs the list the others.

public struct GithubProject: Codable, Hashable, Sendable, Identifiable {
    /// A GitHub node id.
    public var id: String
    public var number: Int
    public var title: String
    public var url: String?
    public var closed: Bool
    public var summary: String?
    public var owner: String

    public init(
        id: String, number: Int, title: String, url: String? = nil, closed: Bool = false, summary: String? = nil, owner: String = ""
    ) {
        self.id = id
        self.number = number
        self.title = title
        self.url = url
        self.closed = closed
        self.summary = summary
        self.owner = owner
    }

    enum CodingKeys: String, CodingKey {
        case id, number, title, url, closed, owner
        case summary = "description"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        number = (try? c.decodeIfPresent(Int.self, forKey: .number)) ?? 0
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        closed = (try? c.decodeIfPresent(Bool.self, forKey: .closed)) ?? false
        summary = try? c.decodeIfPresent(String.self, forKey: .summary)
        owner = (try? c.decodeIfPresent(String.self, forKey: .owner)) ?? ""
    }

    /// The project's page, only when it is an https address.
    public var page: URL? { GithubProject.https(url) }

    static func https(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), url.scheme?.lowercased() == "https", url.host() != nil else { return nil }
        return url
    }
}

public struct ProjectOption: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    enum CodingKeys: String, CodingKey { case id, name }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? id
    }
}

public struct ProjectField: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// `single_select`, `text`, `number`, `date`, `iteration` or `other` (a later hub may add more).
    public var type: String
    /// Only for a single-select field.
    public var options: [ProjectOption]

    public init(id: String, name: String, type: String = "text", options: [ProjectOption] = []) {
        self.id = id
        self.name = name
        self.type = type
        self.options = options
    }

    enum CodingKeys: String, CodingKey { case id, name, type, options }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? id
        type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? "other"
        options = c.lossy(ProjectOption.self, .options)
    }

    public var isSingleSelect: Bool { type == "single_select" }
}

public struct ProjectCard: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// `issue`, `pull_request` or `draft`.
    public var kind: String
    public var number: Int?
    public var url: String?
    /// `owner/name`.
    public var repo: String?
    /// `open`, `closed` or `merged`.
    public var state: String?
    /// When GitHub last changed the card, as GitHub wrote it: sent back untouched with a move, so
    /// the hub can tell the card changed since it was shown. Never parsed.
    public var updated: String?
    /// The id of the card's option of the board's field; nil for none.
    public var status: String?
    /// The text of each other field, by field id.
    public var values: [String: String]

    public init(
        id: String, title: String, kind: String = "issue", number: Int? = nil, url: String? = nil, repo: String? = nil,
        state: String? = nil, updated: String? = nil, status: String? = nil, values: [String: String] = [:]
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.number = number
        self.url = url
        self.repo = repo
        self.state = state
        self.updated = updated
        self.status = status
        self.values = values
    }

    enum CodingKeys: String, CodingKey { case id, title, kind, number, url, repo, state, updated, status, values }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "draft"
        number = try? c.decodeIfPresent(Int.self, forKey: .number)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        repo = try? c.decodeIfPresent(String.self, forKey: .repo)
        state = try? c.decodeIfPresent(String.self, forKey: .state)
        updated = try? c.decodeIfPresent(String.self, forKey: .updated)
        status = try? c.decodeIfPresent(String.self, forKey: .status)
        values = (try? c.decodeIfPresent([String: String].self, forKey: .values)) ?? [:]
    }

    public var page: URL? { GithubProject.https(url) }

    /// `acme/api#7`, or nothing for a draft.
    public var reference: String? {
        guard let repo, let number else { return nil }
        return "\(repo)#\(number)"
    }
}

/// `GET /dev/github-projects`.
public struct GithubProjectsPage: Codable, Hashable, Sendable {
    public var projects: [GithubProject]
    /// A page of projects was left out.
    public var more: Bool
    /// Host actions are on: a card may be moved.
    public var write: Bool

    public init(projects: [GithubProject] = [], more: Bool = false, write: Bool = false) {
        self.projects = projects
        self.more = more
        self.write = write
    }

    enum CodingKeys: String, CodingKey { case projects, more, write }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projects = c.lossy(GithubProject.self, .projects)
        more = (try? c.decodeIfPresent(Bool.self, forKey: .more)) ?? false
        write = (try? c.decodeIfPresent(Bool.self, forKey: .write)) ?? false
    }
}

/// One column of a board: the cards of an option, or of none.
public struct ProjectColumn: Hashable, Sendable, Identifiable {
    /// The option's id; nil for the cards with none, or one the board no longer lists.
    public var option: String?
    public var name: String
    public var cards: [ProjectCard]

    public var id: String { option ?? "none" }
}

/// `GET /dev/github-projects/{id}`: a project's fields and cards.
public struct GithubProjectView: Codable, Hashable, Sendable {
    public var project: GithubProject
    public var fields: [ProjectField]
    /// The single-select field the board groups by; nil when the project has none (a table only).
    public var board: ProjectField?
    public var items: [ProjectCard]
    /// The project has more cards than were read.
    public var truncated: Bool
    public var write: Bool

    public init(
        project: GithubProject, fields: [ProjectField] = [], board: ProjectField? = nil, items: [ProjectCard] = [],
        truncated: Bool = false, write: Bool = false
    ) {
        self.project = project
        self.fields = fields
        self.board = board
        self.items = items
        self.truncated = truncated
        self.write = write
    }

    enum CodingKeys: String, CodingKey { case project, fields, board, items, truncated, write }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        project = try c.decode(GithubProject.self, forKey: .project)
        fields = c.lossy(ProjectField.self, .fields)
        board = try? c.decodeIfPresent(ProjectField.self, forKey: .board)
        items = c.lossy(ProjectCard.self, .items)
        truncated = (try? c.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
        write = (try? c.decodeIfPresent(Bool.self, forKey: .write)) ?? false
    }

    /// The board's columns: the cards with no option first (when there are any), then each option in order.
    public var columns: [ProjectColumn] {
        guard let board else { return [] }
        let known = Set(board.options.map(\.id))
        let loose = items.filter { $0.status == nil || !known.contains($0.status ?? "") }
        let named = board.options.map { option in
            ProjectColumn(option: option.id, name: option.name, cards: items.filter { $0.status == option.id })
        }
        return loose.isEmpty ? named : [ProjectColumn(option: nil, name: "", cards: loose)] + named
    }

    /// The name of a card's option, nil for none.
    public func statusName(of card: ProjectCard) -> String? {
        board?.options.first { $0.id == card.status }?.name
    }

    /// The fields a table shows after the title and the status.
    public var tableFields: [ProjectField] { fields.filter { $0.id != board?.id } }

    /// The single-select fields a board may group by.
    public var groupings: [ProjectField] { fields.filter(\.isSingleSelect) }
}

/// `{"item": …}`: a card as it is after a move, or as it is now after `409 card_changed`.
public struct ProjectCardResponse: Codable, Hashable, Sendable {
    public var item: ProjectCard

    public init(item: ProjectCard) { self.item = item }
}

/// `PUT /dev/github-projects/{id}/items/{card}/status`: what the app showed (`from`, `seen`) and
/// where the card goes (`option`, nil to clear it). The two nils are sent as `null`, never left out.
public struct ProjectCardMove: Codable, Hashable, Sendable {
    public var option: String?
    public var from: String?
    public var seen: String
    public var field: String?

    public init(option: String?, from: String?, seen: String, field: String? = nil) {
        self.option = option
        self.from = from
        self.seen = seen
        self.field = field
    }

    enum CodingKeys: String, CodingKey { case option, from, seen, field }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(option, forKey: .option)
        try c.encode(from, forKey: .from)
        try c.encode(seen, forKey: .seen)
        try c.encodeIfPresent(field, forKey: .field)
    }
}
