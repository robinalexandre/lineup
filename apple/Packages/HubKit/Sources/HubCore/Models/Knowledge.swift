import Foundation
import Synchronization

// The knowledge base behind Savoir (`docs/hub-api.md` §14.4).

public enum KBTrust: String, LenientEnum {
    case user, agent
    case thirdParty = "third-party"
    case unknown

    public static let unknownValue = KBTrust.unknown
}

public enum KBRoot: String, LenientEnum {
    case knowledge, memory, assistant
    case memoryRepos = "memory-repos"
    case memoryFolders = "memory-folders"
    case unknown

    public static let unknownValue = KBRoot.unknown

    /// A hub may name the assistant's root after the assistant: a root equal to its
    /// `assistant_name` (`GET /about`, case ignored) is read as `.assistant`. The app sets it
    /// from the saved `/about` before any cached graph is decoded, and again on each `/about`.
    public static var assistantName: String? {
        get { alias.withLock { $0 } }
        set {
            let name = newValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            alias.withLock { $0 = name?.isEmpty == false ? name : nil }
        }
    }

    private static let alias = Mutex<String?>(nil)

    public init(root raw: String) {
        if let known = KBRoot(rawValue: raw), known != .unknown {
            self = known
        } else if let name = Self.assistantName, raw.lowercased() == name {
            self = .assistant
        } else {
            self = .unknown
        }
    }

    public init(from decoder: any Decoder) throws {
        self.init(root: try decoder.singleValueContainer().decode(String.self))
    }
}

public struct KBPoint: Codable, Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        x = try container.decode(Double.self)
        y = try container.decode(Double.self)
        z = try container.decode(Double.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(x)
        try container.encode(y)
        try container.encode(z)
    }
}

/// What a picture or a video kept beside a fiche is (`docs/hub-api.md` §14.7).
public enum KBMediaKind: String, LenientEnum {
    case image, video
    case unknown

    public static let unknownValue = KBMediaKind.unknown
}

/// One picture or video of a fiche. Its bytes are `GET /kb/notes/{id}/media/{n}`.
public struct KBMedia: Codable, Sendable, Hashable, Identifiable {
    /// Its number in the fiche, from 0, which the route takes. Numbers may skip.
    public var n: Int
    public var kind: KBMediaKind
    public var mime: String
    public var bytes: Int
    /// Changes when the file does.
    public var rev: String
    /// The file's name, to show and to read aloud.
    public var name: String

    public var id: Int { n }

    public init(n: Int, kind: KBMediaKind, mime: String, bytes: Int, rev: String, name: String) {
        self.n = n
        self.kind = kind
        self.mime = mime
        self.bytes = bytes
        self.rev = rev
        self.name = name
    }
}

public struct KBNode: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var type: String
    public var space: Space
    public var trust: KBTrust
    public var root: KBRoot
    public var folder: String
    public var project: String
    public var topics: [String]
    public var created: String?
    public var validUntil: String?
    public var expired: Bool
    public var chars: Int
    public var rev: String
    public var degree: Int
    public var weight: Double
    public var cluster: String?
    /// `nil` while the layout is building.
    public var pos: KBPoint?
    /// The kinds of media the fiche holds, each once; `nil` from a hub that does not send them.
    public var media: [KBMediaKind]?

    enum CodingKeys: String, CodingKey {
        case id, title, type, space, trust, root, folder, project, topics, created, expired, chars, rev, degree, weight, cluster, pos, media
        case validUntil = "valid_until"
    }

    /// Whether it holds a picture or a video this build can show.
    public var hasMedia: Bool { media?.contains { $0 != .unknown } ?? false }
}

/// An index pair into `nodes` of the same response.
public struct KBLink: Codable, Sendable, Hashable {
    public var from: Int
    public var to: Int

    public init(from: Int, to: Int) {
        self.from = from
        self.to = to
    }

    public init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        from = try container.decode(Int.self)
        to = try container.decode(Int.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(from)
        try container.encode(to)
    }
}

public struct KBSimilarity: Codable, Sendable, Hashable {
    public var a: Int
    public var b: Int
    public var score: Double

    public init(a: Int, b: Int, score: Double) {
        self.a = a
        self.b = b
        self.score = score
    }

    public init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        a = try container.decode(Int.self)
        b = try container.decode(Int.self)
        score = try container.decode(Double.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(a)
        try container.encode(b)
        try container.encode(score)
    }
}

public struct KBCluster: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var label: String
    public var topics: [String]
    public var size: Int
    public var centroid: KBPoint
    public var radius: Double
    public var spaces: [String: Int]?
}

public struct KBLayout: Codable, Sendable, Hashable {
    public enum Status: String, LenientEnum {
        case ready, building
        case unknown

        public static let unknownValue = Status.unknown
    }

    public var method: String
    public var version: Int
    public var status: Status
    public var computedAt: Date?

    enum CodingKeys: String, CodingKey {
        case method, version, status
        case computedAt = "computed_at"
    }
}

public struct KBFacets: Codable, Sendable, Hashable {
    public struct Folder: Codable, Sendable, Hashable {
        public var root: KBRoot
        public var folder: String
        public var project: String
        public var notes: Int
    }

    public struct Topic: Codable, Sendable, Hashable {
        public var topic: String
        public var notes: Int
    }

    public var types: [String: Int]
    public var spaces: [String: Int]
    public var folders: [Folder]
    public var topics: [Topic]
}

public struct KBCounts: Codable, Sendable, Hashable {
    public var notes: Int
    public var links: Int
    public var similar: Int
    public var dangling: Int
    public var skipped: Int

    public init(notes: Int, links: Int, similar: Int, dangling: Int, skipped: Int) {
        self.notes = notes
        self.links = links
        self.similar = similar
        self.dangling = dangling
        self.skipped = skipped
    }
}

public struct KBGraph: Codable, Sendable, Hashable {
    public var rev: String
    public var layout: KBLayout
    public var nodes: [KBNode]
    public var links: [KBLink]
    public var similar: [KBSimilarity]
    public var clusters: [KBCluster]
    public var facets: KBFacets
    public var counts: KBCounts
}

public struct KBGraphResponse: Codable, Sendable, Hashable {
    public var graph: KBGraph
    public var sources: Sources?
}

public struct NoteRef: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var type: String
    public var space: Space
    public var expired: Bool
}

public struct KBNote: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var type: String
    public var space: Space
    public var trust: KBTrust
    public var source: String?
    public var root: KBRoot
    public var folder: String
    public var project: String
    public var topics: [String]
    public var created: String?
    public var validFrom: String?
    public var validUntil: String?
    public var expired: Bool
    public var rev: String
    public var body: String
    public var truncated: Bool
    /// The pictures and videos beside the fiche; `nil` from a hub that does not send them.
    public var media: [KBMedia]?

    enum CodingKeys: String, CodingKey {
        case id, title, type, space, trust, source, root, folder, project, topics, created, expired, rev, body, truncated, media
        case validFrom = "valid_from"
        case validUntil = "valid_until"
    }
}

public struct KBNoteDetail: Codable, Sendable, Hashable {
    public struct Links: Codable, Sendable, Hashable {
        public var out: [NoteRef]
        public var `in`: [NoteRef]
        public var missing: [String]
    }

    public struct Similar: Codable, Sendable, Hashable {
        public var note: NoteRef
        public var score: Double
    }

    public struct SameTopic: Codable, Sendable, Hashable {
        public var topic: String
        public var notes: [NoteRef]
    }

    public var note: KBNote
    public var links: Links
    public var similar: [Similar]
    public var sameTopic: [SameTopic]

    enum CodingKeys: String, CodingKey {
        case note, links, similar
        case sameTopic = "same_topic"
    }
}

public struct KBSearchHit: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var type: String
    public var space: Space
    public var expired: Bool
    public var score: Double
    /// Matches are marked with `«` and `»`, or plain text.
    public var snippet: String
}

public struct KBSearchResults: Codable, Sendable, Hashable {
    public var q: String
    public var hits: [KBSearchHit]
}

/// Notes on one subject the night brought together (`GET /kb/merges`, hub-api.md §14.9).
public struct KBNoteMerge: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var at: Date?
    /// The note that stayed.
    public var name: String
    public var title: String
    /// The titles of all the notes it was made of.
    public var notes: [String]
}

public struct KBNoteMerges: Codable, Sendable, Hashable {
    public var merges: [KBNoteMerge]
}

/// The notes the server writes each morning from the coding sessions, and where they stand
/// (`GET /kb/session-notes`, hub-api.md §14.8).
public struct KBSessionNotes: Codable, Sendable, Hashable {
    public struct Day: Codable, Sendable, Hashable {
        public var day: String
        public var created: Int
        public var completed: Int
    }

    public struct Professional: Codable, Sendable, Hashable {
        public var include: Bool
        public var leftOut: Int

        enum CodingKeys: String, CodingKey {
            case include
            case leftOut = "left_out"
        }
    }

    public struct Computer: Codable, Sendable, Hashable, Identifiable {
        public var machine: String
        /// `server` or `computer`: who writes this computer's notes now.
        public var writer: String
        /// `auto`, `server` or `computer`.
        public var choice: String

        public var id: String { machine }
    }

    public struct Limit<Value: Codable & Sendable & Hashable>: Codable, Sendable, Hashable {
        public var value: Value
        public var standard: Value
        public var min: Value
        public var max: Value

        enum CodingKeys: String, CodingKey {
            case value, min, max
            case standard = "default"
        }

        public var isChanged: Bool { value != standard }
    }

    /// What the user may set, each with its bounds; one the app cannot read is left out.
    public struct Limits: Codable, Sendable, Hashable {
        public var calls: Limit<Int>?
        public var daysBack: Limit<Int>?
        /// Hours as `05:00`, in the server's time zone.
        public var at: Limit<String>?

        enum CodingKeys: String, CodingKey {
            case calls, at
            case daysBack = "days_back"
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            calls = try? c.decodeIfPresent(Limit<Int>.self, forKey: .calls)
            daysBack = try? c.decodeIfPresent(Limit<Int>.self, forKey: .daysBack)
            at = try? c.decodeIfPresent(Limit<String>.self, forKey: .at)
        }

        public var isChanged: Bool {
            calls?.isChanged == true || daysBack?.isChanged == true || at?.isChanged == true
        }
    }

    /// `on`, `off`, `no_sessions` or `not_ready`; an unknown one reads as `off`.
    public var state: String
    public var at: String
    public var lastDay: String?
    public var error: String?
    public var days: [Day]
    public var professional: Professional
    public var computers: [Computer]
    /// `nil` on an older hub, which has neither limits to set nor runs to ask for.
    public var limits: Limits?
    public var running: Bool?

    enum CodingKeys: String, CodingKey {
        case state, at, error, days, professional, computers, limits, running
        case lastDay = "last_day"
    }

    public var created: Int { days.reduce(0) { $0 + $1.created } }
    public var completed: Int { days.reduce(0) { $0 + $1.completed } }
}

/// `PUT /kb/session-notes`: who writes a computer's notes, whether Pro sessions are read, and
/// the limits. What is left out stays as it is.
public struct KBSessionNotesChoice: Encodable, Sendable, Hashable {
    public enum Limits: Encodable, Sendable, Hashable {
        case set(LimitValues)
        /// Every limit back to the server's own: a `null` for each.
        case defaults

        public func encode(to encoder: any Encoder) throws {
            switch self {
            case .set(let values):
                try values.encode(to: encoder)
            case .defaults:
                var c = encoder.container(keyedBy: LimitValues.CodingKeys.self)
                for key in LimitValues.CodingKeys.allCases { try c.encodeNil(forKey: key) }
            }
        }
    }

    public struct LimitValues: Encodable, Sendable, Hashable {
        public var calls: Int?
        public var daysBack: Int?
        public var at: String?

        public init(calls: Int? = nil, daysBack: Int? = nil, at: String? = nil) {
            self.calls = calls
            self.daysBack = daysBack
            self.at = at
        }

        enum CodingKeys: String, CodingKey, CaseIterable {
            case calls, at
            case daysBack = "days_back"
        }

        /// These values, with `newer`'s over them.
        public func merging(_ newer: LimitValues) -> LimitValues {
            LimitValues(calls: newer.calls ?? calls, daysBack: newer.daysBack ?? daysBack, at: newer.at ?? at)
        }
    }

    public var computers: [String: String]
    public var professional: Bool?
    public var limits: Limits?

    public init(computers: [String: String] = [:], professional: Bool? = nil, limits: Limits? = nil) {
        self.computers = computers
        self.professional = professional
        self.limits = limits
    }
}

public enum KBSearchMode: String, Codable, Sendable, Hashable, CaseIterable {
    case auto, text, hybrid
}
