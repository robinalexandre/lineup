import Foundation

// Linear and Jira Cloud beside the code hosts (docs/hub-api.md §37, served with `dev`): an account
// added with a token, the teams (Linear) or projects (Jira) followed on it, their open issues with
// status, assignee and priority, and a status changed. A token reaches the hub once, in a request
// body, and never comes back: an account says only `has_token`. What a tracker holds (titles, names)
// is third-party text. Read leniently: a field a hub leaves out is unknown, one bad item never
// costs the list the others.

/// Where an issue stands, as the tracker's own states fall into four.
public enum TrackerCategory: String, LenientEnum, CaseIterable {
    case todo
    case doing
    case done
    case other

    public static let unknownValue = TrackerCategory.other
}

public enum TrackerPriority: String, LenientEnum, CaseIterable {
    case urgent
    case high
    case medium
    case low
    case none
    case other

    public static let unknownValue = TrackerPriority.other
}

/// A tracker the hub can read: Linear, Jira.
public struct TrackerProvider: Codable, Hashable, Sendable, Identifiable {
    /// `linear` or `jira`; a later hub may add more.
    public var kind: String
    public var label: String
    public var defaultHost: String?
    /// `team` (Linear) or `project` (Jira): what an account follows.
    public var scopeWord: String
    /// Jira: the site (`acme` or `acme.atlassian.net`) is asked.
    public var needsSite: Bool
    /// Jira: the Atlassian e-mail is asked.
    public var needsEmail: Bool
    /// Where the user creates a token; only an https address is ever opened.
    public var tokenURL: String?

    public init(
        kind: String, label: String, defaultHost: String? = nil, scopeWord: String = "team", needsSite: Bool = false,
        needsEmail: Bool = false, tokenURL: String? = nil
    ) {
        self.kind = kind
        self.label = label
        self.defaultHost = defaultHost
        self.scopeWord = scopeWord
        self.needsSite = needsSite
        self.needsEmail = needsEmail
        self.tokenURL = tokenURL
    }

    public var id: String { kind }

    enum CodingKeys: String, CodingKey {
        case kind, label
        case defaultHost = "default_host"
        case scopeWord = "scope_word"
        case needsSite = "needs_site"
        case needsEmail = "needs_email"
        case tokenURL = "token_url"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? kind
        defaultHost = try? c.decodeIfPresent(String.self, forKey: .defaultHost)
        scopeWord = (try? c.decodeIfPresent(String.self, forKey: .scopeWord)) ?? "team"
        needsSite = (try? c.decodeIfPresent(Bool.self, forKey: .needsSite)) ?? false
        needsEmail = (try? c.decodeIfPresent(Bool.self, forKey: .needsEmail)) ?? false
        tokenURL = try? c.decodeIfPresent(String.self, forKey: .tokenURL)
    }

    /// The token page, when it is an https address.
    public var tokenPage: URL? {
        guard let tokenURL, let url = URL(string: tokenURL), url.scheme?.lowercased() == "https" else { return nil }
        return url
    }
}

/// A Linear team (its id is a uuid) or a Jira project (its id is its key), and whether the
/// account follows it.
public struct TrackerScope: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var key: String
    public var name: String
    /// Only in `GET …/scopes`.
    public var followed: Bool

    public init(id: String, key: String = "", name: String, followed: Bool = false) {
        self.id = id
        self.key = key
        self.name = name
        self.followed = followed
    }

    enum CodingKeys: String, CodingKey { case id, key, name, followed }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        key = (try? c.decodeIfPresent(String.self, forKey: .key)) ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? id
        followed = (try? c.decodeIfPresent(Bool.self, forKey: .followed)) ?? false
    }

    /// "Backend (ENG)" when the key adds something to the name.
    public var title: String { !key.isEmpty && key != name ? "\(name) (\(key))" : name }
}

public struct TrackerAccount: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var provider: String
    public var host: String?
    public var email: String?
    public var label: String
    /// Who the token signs in as, once the tracker said.
    public var login: String?
    /// Yes or no only: the token itself never comes back.
    public var hasToken: Bool
    public var paused: Bool
    /// Acting on the tracker (changing a status) is allowed; off by default.
    public var write: Bool
    public var scopes: [TrackerScope]
    /// `token_refused` once the tracker turned the token down.
    public var error: String?
    public var added: Date?

    public init(
        id: String, provider: String, host: String? = nil, email: String? = nil, label: String, login: String? = nil,
        hasToken: Bool = true, paused: Bool = false, write: Bool = false, scopes: [TrackerScope] = [], error: String? = nil,
        added: Date? = nil
    ) {
        self.id = id
        self.provider = provider
        self.host = host
        self.email = email
        self.label = label
        self.login = login
        self.hasToken = hasToken
        self.paused = paused
        self.write = write
        self.scopes = scopes
        self.error = error
        self.added = added
    }

    enum CodingKeys: String, CodingKey {
        case id, provider, host, email, label, login, paused, write, scopes, error, added
        case hasToken = "has_token"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        provider = (try? c.decodeIfPresent(String.self, forKey: .provider)) ?? ""
        host = try? c.decodeIfPresent(String.self, forKey: .host)
        email = try? c.decodeIfPresent(String.self, forKey: .email)
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? id
        login = try? c.decodeIfPresent(String.self, forKey: .login)
        hasToken = (try? c.decodeIfPresent(Bool.self, forKey: .hasToken)) ?? false
        paused = (try? c.decodeIfPresent(Bool.self, forKey: .paused)) ?? false
        write = (try? c.decodeIfPresent(Bool.self, forKey: .write)) ?? false
        scopes = c.lossy(TrackerScope.self, .scopes)
        error = try? c.decodeIfPresent(String.self, forKey: .error)
        added = try? c.decodeIfPresent(Date.self, forKey: .added)
    }

    public var tokenRefused: Bool { error == "token_refused" }
}

public struct TrackerIssue: Codable, Hashable, Sendable, Identifiable {
    /// `<account>/<ref>`.
    public var id: String
    public var account: String
    public var ref: String
    /// `ENG-12`.
    public var key: String
    public var title: String
    public var url: String?
    public var status: String
    public var category: TrackerCategory
    public var assignee: String?
    public var priority: TrackerPriority
    /// The tracker's own word for a priority this app does not know.
    public var priorityLabel: String?
    public var updated: Date?
    public var scope: String?
    /// Its account allows acting: the status menu is offered.
    public var write: Bool

    public init(
        id: String, account: String, ref: String, key: String, title: String, url: String? = nil, status: String = "",
        category: TrackerCategory = .other, assignee: String? = nil, priority: TrackerPriority = .none,
        priorityLabel: String? = nil, updated: Date? = nil, scope: String? = nil, write: Bool = false
    ) {
        self.id = id
        self.account = account
        self.ref = ref
        self.key = key
        self.title = title
        self.url = url
        self.status = status
        self.category = category
        self.assignee = assignee
        self.priority = priority
        self.priorityLabel = priorityLabel
        self.updated = updated
        self.scope = scope
        self.write = write
    }

    enum CodingKeys: String, CodingKey {
        case id, account, ref, key, title, url, status, category, assignee, priority, updated, scope, write
        case priorityLabel = "priority_label"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        account = (try? c.decodeIfPresent(String.self, forKey: .account)) ?? ""
        ref = (try? c.decodeIfPresent(String.self, forKey: .ref)) ?? ""
        key = (try? c.decodeIfPresent(String.self, forKey: .key)) ?? ref
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? ""
        category = (try? c.decodeIfPresent(TrackerCategory.self, forKey: .category)) ?? .other
        assignee = try? c.decodeIfPresent(String.self, forKey: .assignee)
        priority = (try? c.decodeIfPresent(TrackerPriority.self, forKey: .priority)) ?? .none
        priorityLabel = try? c.decodeIfPresent(String.self, forKey: .priorityLabel)
        updated = try? c.decodeIfPresent(Date.self, forKey: .updated)
        scope = try? c.decodeIfPresent(String.self, forKey: .scope)
        write = (try? c.decodeIfPresent(Bool.self, forKey: .write)) ?? false
    }

    /// The issue's page, only when it is an https address.
    public var page: URL? {
        guard let url, let parsed = URL(string: url), parsed.scheme?.lowercased() == "https" else { return nil }
        return parsed
    }
}

/// What an issue may move to (Linear: its team's states; Jira: its transitions).
public struct TrackerState: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var category: TrackerCategory

    public init(id: String, name: String, category: TrackerCategory = .other) {
        self.id = id
        self.name = name
        self.category = category
    }

    enum CodingKeys: String, CodingKey { case id, name, category }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? id
        category = (try? c.decodeIfPresent(TrackerCategory.self, forKey: .category)) ?? .other
    }
}

/// `GET /dev/trackers`.
public struct TrackersPage: Codable, Hashable, Sendable {
    public var providers: [TrackerProvider]
    public var accounts: [TrackerAccount]

    public init(providers: [TrackerProvider] = [], accounts: [TrackerAccount] = []) {
        self.providers = providers
        self.accounts = accounts
    }

    enum CodingKeys: String, CodingKey { case providers, accounts }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        providers = c.lossy(TrackerProvider.self, .providers)
        accounts = c.lossy(TrackerAccount.self, .accounts)
    }
}

/// An account whose issues could not be read, named in `GET /dev/trackers/issues`.
public struct TrackerIssueFailure: Codable, Hashable, Sendable {
    public var account: String
    public var code: String

    public init(account: String, code: String = "") {
        self.account = account
        self.code = code
    }

    enum CodingKeys: String, CodingKey { case account, code }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        account = try c.decode(String.self, forKey: .account)
        code = (try? c.decodeIfPresent(String.self, forKey: .code)) ?? ""
    }
}

/// `GET /dev/trackers/issues`: the open issues of the followed scopes of every account not
/// paused, last changed first. One account failing is named and the others still answer.
public struct TrackerIssuesPage: Codable, Hashable, Sendable {
    public var issues: [TrackerIssue]
    public var errors: [TrackerIssueFailure]
    public var accounts: [TrackerAccount]

    public init(issues: [TrackerIssue] = [], errors: [TrackerIssueFailure] = [], accounts: [TrackerAccount] = []) {
        self.issues = issues
        self.errors = errors
        self.accounts = accounts
    }

    enum CodingKeys: String, CodingKey { case issues, errors, accounts }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        issues = c.lossy(TrackerIssue.self, .issues)
        errors = c.lossy(TrackerIssueFailure.self, .errors)
        accounts = c.lossy(TrackerAccount.self, .accounts)
    }
}

/// `GET /dev/trackers/{id}/scopes`: what the account reaches, with what it follows.
public struct TrackerScopesPage: Codable, Hashable, Sendable {
    public var scopes: [TrackerScope]
    public var account: TrackerAccount?

    public init(scopes: [TrackerScope] = [], account: TrackerAccount? = nil) {
        self.scopes = scopes
        self.account = account
    }

    enum CodingKeys: String, CodingKey { case scopes, account }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scopes = c.lossy(TrackerScope.self, .scopes)
        account = try? c.decodeIfPresent(TrackerAccount.self, forKey: .account)
    }
}

public struct TrackerStatesPage: Codable, Hashable, Sendable {
    public var states: [TrackerState]

    public init(states: [TrackerState] = []) { self.states = states }

    enum CodingKeys: String, CodingKey { case states }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        states = c.lossy(TrackerState.self, .states)
    }
}

/// `GET /dev/trackers/{id}/issues/{ref}/start` (§37.2): the issue and the source of a session
/// started from it, its `body` the issue's text, third-party words the user edits before the start.
public struct TrackerStart: Codable, Hashable, Sendable {
    public var issue: TrackerIssue?
    public var source: StartSource

    public init(issue: TrackerIssue? = nil, source: StartSource) {
        self.issue = issue
        self.source = source
    }

    enum CodingKeys: String, CodingKey { case issue, source }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        issue = try? c.decodeIfPresent(TrackerIssue.self, forKey: .issue)
        source = try c.decode(StartSource.self, forKey: .source)
    }
}

/// `{"account": …}`: an account added, changed or followed.
public struct TrackerAccountResponse: Codable, Hashable, Sendable {
    public var account: TrackerAccount
}

/// `{"issue": …}`: the issue as it is after a status change.
public struct TrackerIssueResponse: Codable, Hashable, Sendable {
    public var issue: TrackerIssue?

    public init(issue: TrackerIssue? = nil) { self.issue = issue }

    enum CodingKeys: String, CodingKey { case issue }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        issue = try? c.decodeIfPresent(TrackerIssue.self, forKey: .issue)
    }
}

/// `POST /dev/trackers`. The token is sent once and never kept: its description never shows it.
public struct NewTrackerAccount: Codable, Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var provider: String
    public var token: String
    /// Jira: `acme` or `acme.atlassian.net`.
    public var site: String?
    /// Jira: the Atlassian account's e-mail.
    public var email: String?
    public var write: Bool?

    public init(provider: String, token: String, site: String? = nil, email: String? = nil, write: Bool? = nil) {
        self.provider = provider
        self.token = token
        self.site = site
        self.email = email
        self.write = write
    }

    public var description: String {
        "NewTrackerAccount(\(provider), site: \(site ?? "-"), email: \(email == nil ? "-" : "set"), token: hidden)"
    }

    public var debugDescription: String { description }
}

/// `PUT /dev/trackers/{id}`: only what changes. A new token is checked with the tracker first.
public struct TrackerAccountUpdate: Codable, Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var paused: Bool?
    public var write: Bool?
    public var token: String?

    public init(paused: Bool? = nil, write: Bool? = nil, token: String? = nil) {
        self.paused = paused
        self.write = write
        self.token = token
    }

    public var description: String {
        "TrackerAccountUpdate(paused: \(paused.map(String.init) ?? "-"), write: \(write.map(String.init) ?? "-"), token: \(token == nil ? "none" : "hidden"))"
    }

    public var debugDescription: String { description }
}

/// `PUT /dev/trackers/{id}/follow`: replaces what the account follows (50 at most).
public struct TrackerFollow: Codable, Hashable, Sendable {
    public var scopes: [String]

    public init(scopes: [String]) { self.scopes = scopes }
}

/// `PUT /dev/trackers/{id}/issues/{ref}/status`.
public struct TrackerStatusChange: Codable, Hashable, Sendable {
    public var state: String

    public init(state: String) { self.state = state }
}
