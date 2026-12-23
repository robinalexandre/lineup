import Foundation

/// The six colours of the map: nine kb types folded so the palette stays readable
/// (DESIGN §7.12.5). `other` holds `howto`, `event`, `person`, `user` and anything newer.
public enum KBCategory: String, Codable, Sendable, Hashable, CaseIterable {
    case project, feedback, fact, reference, decision, other

    public init(type: String) {
        self = KBCategory(rawValue: type) ?? .other
    }
}

/// A folder of the Dossier filter: a root, then a project inside it (DESIGN §7.12.10).
public struct KBFolderKey: Codable, Sendable, Hashable, Comparable {
    public var root: KBRoot
    public var project: String

    public init(root: KBRoot, project: String) {
        self.root = root
        self.project = project
    }

    public init(_ node: KBNode) {
        self.init(root: node.root, project: node.root.isFlat ? "" : node.project)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.root.order, lhs.project) < (rhs.root.order, rhs.project)
    }
}

extension KBRoot {
    /// Knowledge, then the global memory, then the assistant's, then repositories, then folders.
    public var order: Int {
        switch self {
        case .knowledge: 0
        case .memory: 1
        case .assistant: 2
        case .memoryRepos: 3
        case .memoryFolders: 4
        case .unknown: 5
        }
    }

    /// One folder for the whole root: its notes are not split by project.
    public var isFlat: Bool {
        self == .knowledge || self == .memory || self == .assistant
    }
}

/// How edges show: explicit links only, or links and similarity for every fiche.
public enum KBLinkMode: String, Codable, Sendable, Hashable, CaseIterable {
    case links
    case linksAndSimilar
}

/// How "Groupes" lists the groups: by topic (the kb clusters), or by source first, each source
/// holding the clusters its fiches fall in.
public enum KBGroupsMode: String, Codable, Sendable, Hashable, CaseIterable {
    case byTopic
    case bySource
}

/// What colour a node takes.
public enum KBColorMode: String, Codable, Sendable, Hashable, CaseIterable {
    case type
    case space
}

/// The filters of Savoir (DESIGN §7.12.10). Remembered per device; the search text is not
/// part of it. A node that does not match is a ghost on the map and absent from Liste.
public struct KBFilter: Codable, Sendable, Hashable {
    public var scope: Scope
    public var categories: Set<KBCategory>
    public var folders: Set<KBFolderKey>
    public var topics: Set<String>
    public var showExpired: Bool
    /// Only the fiches with a picture or a video.
    public var withMedia: Bool

    public init(
        scope: Scope = .all, categories: Set<KBCategory> = [], folders: Set<KBFolderKey> = [],
        topics: Set<String> = [], showExpired: Bool = false, withMedia: Bool = false
    ) {
        self.scope = scope
        self.categories = categories
        self.folders = folders
        self.topics = topics
        self.showExpired = showExpired
        self.withMedia = withMedia
    }

    /// Filters saved by a build without `withMedia` are kept.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scope = try c.decode(Scope.self, forKey: .scope)
        categories = try c.decode(Set<KBCategory>.self, forKey: .categories)
        folders = try c.decode(Set<KBFolderKey>.self, forKey: .folders)
        topics = try c.decode(Set<String>.self, forKey: .topics)
        showExpired = try c.decode(Bool.self, forKey: .showExpired)
        withMedia = try c.decodeIfPresent(Bool.self, forKey: .withMedia) ?? false
    }

    /// The badge on the filter button: the filters that only the sheet shows (the space is
    /// already on screen).
    public var activeCount: Int {
        categories.count + folders.count + topics.count + (showExpired ? 1 : 0) + (withMedia ? 1 : 0)
    }

    /// Whether "Réinitialiser" has anything to do.
    public var isActive: Bool { activeCount > 0 || scope != .all }

    public func matches(_ node: KBNode) -> Bool {
        guard scope.contains(node.space) else { return false }
        if node.expired && !showExpired { return false }
        if withMedia && !node.hasMedia { return false }
        if !categories.isEmpty && !categories.contains(KBCategory(type: node.type)) { return false }
        if !folders.isEmpty && !folders.contains(KBFolderKey(node)) { return false }
        if !topics.isEmpty && topics.isDisjoint(with: node.topics) { return false }
        return true
    }
}

/// The local, instant search of Savoir (DESIGN §7.12.9): every word must appear in the title,
/// the id, a topic or the folder, ignoring accents and case.
public struct KBTextMatch: Sendable, Hashable {
    public let words: [String]

    public init(_ query: String) {
        words = query.split(whereSeparator: { $0.isWhitespace }).map { Self.fold(String($0)) }.filter { !$0.isEmpty }
    }

    public var isEmpty: Bool { words.isEmpty }

    public func matches(_ node: KBNode) -> Bool {
        guard !words.isEmpty else { return true }
        let haystack = Self.haystack(node)
        return words.allSatisfy { haystack.contains($0) }
    }

    /// A rank for the hits: title prefix first, then title, then the rest; heavier fiches first.
    public func rank(_ node: KBNode) -> Double {
        let title = Self.fold(node.title)
        var score = node.weight
        if let first = words.first, title.hasPrefix(first) { score += 3 }
        score += Double(words.filter { title.contains($0) }.count)
        return score
    }

    public static func haystack(_ node: KBNode) -> String {
        fold(([node.title, node.id.replacingOccurrences(of: "-", with: " "), node.id, node.folder, node.project] + node.topics)
            .joined(separator: " "))
    }

    public static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "fr_FR"))
    }
}
