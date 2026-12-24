import Foundation
import HubCore
import HubDesign

/// The words of Savoir (`Knowledge.xcstrings`, DESIGN §7.12).
enum KnowledgeCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "Knowledge", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func key(_ key: String) -> String {
        string(String.LocalizationValue(key))
    }

    static var title: String { key("knowledge.title") }

    static func notes(_ count: Int) -> String { string("knowledge.count.notes \(count)") }
    static func groups(_ count: Int) -> String { string("knowledge.count.groups \(count)") }
    static func links(_ count: Int) -> String { string("knowledge.count.links \(count)") }
    static func similar(_ count: Int) -> String { string("knowledge.count.similar \(count)") }

    /// "262 fiches · 11 groupes": the summary line of the hub rows and the map's label.
    static func summary(notes: Int, groups: Int) -> String {
        "\(self.notes(notes)) · \(self.groups(groups))"
    }

    static func typeWord(_ type: String) -> String {
        switch type {
        case "project", "feedback", "fact", "reference", "decision", "howto", "event", "person", "user":
            key("knowledge.type.\(type)")
        default:
            key("knowledge.type.unknown")
        }
    }

    static func categoryWord(_ category: KBCategory) -> String {
        key("knowledge.type.\(category.rawValue)")
    }

    static func spaceWord(_ space: Space) -> String {
        SpaceKind(kbSpace: space).name
    }

    static func rootWord(_ root: KBRoot) -> String {
        key("knowledge.root.\(root.rawValue)")
    }

    /// "Connaissances", "Dépôts › widgets".
    static func folderWord(_ folder: KBFolderKey) -> String {
        folder.project.isEmpty ? rootWord(folder.root) : "\(rootWord(folder.root)) › \(folder.project)"
    }

    /// The folder chip and the list context: the project, or the root's name.
    static func shortFolder(_ node: KBNode) -> String {
        node.root.isFlat ? rootWord(node.root) : node.project
    }

    static func sortWord(_ sort: KBSort) -> String { key("knowledge.sort.\(sort.rawValue)") }

    static func colorModeWord(_ mode: KBColorMode) -> String {
        mode == .type ? key("knowledge.color.type") : key("knowledge.color.space")
    }

    static func linkModeWord(_ mode: KBLinkMode) -> String {
        mode == .links ? key("knowledge.links_mode.links") : key("knowledge.links_mode.links_similar")
    }

    static func relation(_ relation: KBNeighbour.Relation) -> String {
        switch relation {
        case .cites: key("knowledge.relation.cites")
        case .citedBy: key("knowledge.relation.cited_by")
        case .both: key("knowledge.relation.both")
        case .similar(let score): closeness(score)
        }
    }

    static func closeness(_ score: Double) -> String {
        switch KBCloseness(score: score) {
        case .veryClose: key("knowledge.closeness.very_close")
        case .close: key("knowledge.closeness.close")
        case .near: key("knowledge.closeness.near")
        }
    }

    /// "0,72".
    static func score(_ score: Double) -> String {
        score.formatted(.number.precision(.fractionLength(2)).locale(.hub))
    }

    /// "2 mars 2026" from a server day "2026-03-02".
    static func longDate(_ day: String?) -> String? {
        guard let date = KnowledgeDates.date(day) else { return nil }
        var style = Date.FormatStyle(locale: .hub, calendar: .hub).day().month(.wide).year()
        style.timeZone = TimeZone(identifier: "UTC")!
        return date.formatted(style)
    }

    /// "1 janv. 2027".
    static func shortDate(_ day: String?) -> String? {
        guard let date = KnowledgeDates.date(day) else { return nil }
        var style = Date.FormatStyle(locale: .hub, calendar: .hub).day().month(.abbreviated).year()
        style.timeZone = TimeZone(identifier: "UTC")!
        return date.formatted(style)
    }

    /// "session", "PR acme/widgets#12", "curation"; nil for the person's own notes.
    static func source(_ source: String?) -> String? {
        guard let source, source != "user" else { return nil }
        if source.hasPrefix("session:") || source == "session" { return key("knowledge.fiche.source.session") }
        if source.hasPrefix("pr:") { return string("knowledge.fiche.source.pr \(String(source.dropFirst(3)))") }
        switch source {
        case "curator": return key("knowledge.fiche.source.curator")
        case "mail": return key("knowledge.fiche.source.mail")
        case "web": return key("knowledge.fiche.source.web")
        default: return source
        }
    }

    /// "Acme deploys only on Tuesdays, décision, Pro, 2 liens, 4 proches, créée le 2 mars 2026."
    static func rowAccessibility(_ node: KBNode, links: Int, similar: Int) -> String {
        var parts = [node.title, typeWord(node.type).lowercased(with: .hub), spaceWord(node.space), self.links(links), self.similar(similar)]
        if let media = mediaWord(node) { parts.append(media) }
        if let created = longDate(node.created) { parts.append(string("knowledge.row.created \(created)")) }
        if node.expired { parts.append(key("knowledge.row.expired")) }
        return parts.joined(separator: ", ") + "."
    }

    /// "avec image", "avec vidéo", "avec image et vidéo"; nil for a fiche with neither.
    static func mediaWord(_ node: KBNode) -> String? {
        let media = node.media ?? []
        switch (media.contains(.image), media.contains(.video)) {
        case (true, true): return key("knowledge.media.with_both")
        case (true, false): return key("knowledge.media.with_image")
        case (false, true): return key("knowledge.media.with_video")
        case (false, false): return nil
        }
    }

    /// "lineup, sécurité, 41 fiches".
    static func groupAccessibility(_ label: String, count: Int) -> String {
        string("knowledge.map.a11y.group \(label.replacingOccurrences(of: " · ", with: ", ")) \(count)")
    }

    static func groupsModeWord(_ mode: KBGroupsMode) -> String {
        mode == .byTopic ? key("knowledge.groups.mode.by_topic") : key("knowledge.groups.mode.by_source")
    }

    /// "Dépôts, lineup, 41 fiches, 3 groupes".
    static func sourceAccessibility(_ source: KBFolderKey, count: Int, groups: Int) -> String {
        let name = folderWord(source).replacingOccurrences(of: " › ", with: ", ")
        return "\(name), \(notes(count)), \(self.groups(groups))"
    }

    static func noResult(_ query: String) -> String { string("knowledge.search.none \(query)") }

    static func updated(newNotes: Int) -> String {
        newNotes > 0 ? string("knowledge.state.updated.new \(newNotes)") : key("knowledge.state.updated")
    }
}

/// The server's days ("2026-03-02") as dates at midnight UTC.
enum KnowledgeDates {
    static func date(_ day: String?) -> Date? {
        guard let day else { return nil }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}

// Named for Savoir so they never collide with another feature's own helpers at merge time.
extension SpaceKind {
    init(kbSpace space: Space) {
        self = space == .pro ? .pro : .perso
    }
}

extension ScopeKind {
    init(kbScope scope: Scope) {
        switch scope {
        case .all: self = .all
        case .pro: self = .pro
        case .perso: self = .perso
        }
    }

    var kbScope: Scope {
        switch self {
        case .all: .all
        case .pro: .pro
        case .perso: .perso
        }
    }
}
