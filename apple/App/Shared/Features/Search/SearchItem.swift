import Foundation
import HubCore
import HubDesign
import SwiftUI

/// The groups of Recherche and the palette, in the order of DESIGN §8.
enum SearchGroup: String, CaseIterable, Hashable, Sendable {
    case actions
    case reminders
    case handoffs
    case tasks
    case pullRequests
    case pipelines
    case issues
    case programmes
    case recipes
    case guides
    case notes
    case meals
    case sessions

    var title: String { SearchCopy.string("search.group.\(rawValue)") }

    /// The domain symbol and colour of a group's header and of rows without a status.
    var symbol: String {
        switch self {
        case .actions: "command"
        case .reminders: "bell"
        case .handoffs: "arrow.left.arrow.right"
        case .tasks: "sparkles"
        case .pullRequests: "arrow.triangle.pull"
        case .pipelines: "gearshape.2"
        case .issues: "smallcircle.filled.circle"
        case .programmes: "figure.strengthtraining.traditional"
        case .recipes: "frying.pan"
        case .guides: "book.pages"
        case .notes: "point.3.connected.trianglepath.dotted"
        case .meals: "fork.knife"
        case .sessions: "text.bubble"
        }
    }

    var color: Color {
        switch self {
        case .actions, .pullRequests, .pipelines, .issues, .notes, .sessions: .hub.tint
        case .reminders: .hub.domainReminders
        case .handoffs: .hub.domainHandoffs
        case .tasks: .hub.assistantText
        case .programmes: .hub.domainSport
        case .recipes: .hub.domainRecipes
        case .guides: .hub.domainGuides
        case .meals: .hub.domainMeals
        }
    }

    /// The quick filters of an empty Recherche (DESIGN §8).
    static let quickFilters: [SearchGroup] = [.pullRequests, .sessions, .reminders, .recipes]
}

/// One thing Recherche and the palette can find: a cached item with what its row shows, the
/// words it is found by, where it opens and what can be done to it.
struct SearchItem: Identifiable, Hashable, Sendable {
    /// `pr:<id>`, `reminder:<id>`: unique across kinds, kept by the recents.
    let id: String
    let group: SearchGroup
    let title: String
    /// The row's context line: a ref, then words.
    var ref: String?
    var context: [String] = []
    var keywords: [String] = []
    let space: Space
    var status: ItemStatus?
    var date: Date?
    var isUnread = false
    /// A title known to be English (PR titles), for VoiceOver.
    var isEnglish = false
    let route: Route
    /// The web page of a PR, a run, an issue.
    var webURL: String?
    /// `hub://…`, for "Copier le lien".
    var link: String?
    var repo: String?
    var number: Int?
    /// What "Confier à Claude" drafts about.
    var delegate: HandoffDraftRequest.About?
    var resumeCommand: String?
    /// Set when "Fait" or "Reporter" apply (an open reminder).
    var reminderID: String?
    var ackRoute: Route?
    /// "Mettre de côté", for a PR that is not parked yet.
    var parkRoute: Route?
    /// Set by `indexed()`; internal only so the memberwise initializer stays usable.
    var indexedFields: [SearchMatcher.Field]?

    /// The fields the matcher reads, normalized once by `indexed()`.
    var fields: [SearchMatcher.Field] { indexedFields ?? normalizedFields() }

    /// The item with its normalized fields stored, as the index keeps it.
    func indexed() -> SearchItem {
        var copy = self
        copy.indexedFields = normalizedFields()
        return copy
    }

    private func normalizedFields() -> [SearchMatcher.Field] {
        var fields = [SearchMatcher.Field(SearchMatcher.normalize(title), weight: 3)]
        if let ref { fields.append(.init(SearchMatcher.normalize(ref), weight: 3)) }
        if let number { fields.append(.init(String(number), weight: 3)) }
        fields += context.map { .init(SearchMatcher.normalize($0), weight: 2) }
        fields += keywords.map { .init(SearchMatcher.normalize($0), weight: 1) }
        return fields
    }

    var rowContext: [ItemRow<EmptyView>.Part] {
        var parts: [ItemRow<EmptyView>.Part] = []
        if let ref { parts.append(.ref(ref)) }
        parts += context.map { .text($0) }
        return parts
    }

    static func == (lhs: SearchItem, rhs: SearchItem) -> Bool { lhs.id == rhs.id && lhs.title == rhs.title }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension Space {
    var searchKind: SpaceKind { self == .pro ? .pro : .perso }
}

extension Scope {
    var searchKind: ScopeKind { ScopeKind(rawValue: rawValue) ?? .all }

    init(searchKind kind: ScopeKind) {
        self = Scope(rawValue: kind.rawValue) ?? .all
    }
}
