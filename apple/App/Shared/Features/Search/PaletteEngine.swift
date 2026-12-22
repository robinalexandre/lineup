import Foundation
import HubCore
import HubDesign

/// What a result of the palette or Recherche does when chosen.
enum PaletteCommand: Hashable, Sendable {
    case open(Route)
    case scope(Scope)
    case refresh
    /// The shortcuts help sheet, shown over the sessions list.
    case showShortcuts
    case createReminder(PaletteReminder)
    case startTimer(PaletteTimer)
    case searchSessions(String)
    case openWeb(String)
    case copyLink(String)
    case copyCommand(String)
    case reminderDone(id: String, title: String)
    case reminderSnooze(id: String, title: String)
    /// "Copier le prompt": the prompt of the handoff draft about the item, copied.
    case copyPrompt(HandoffDraftRequest.About, mode: HandoffDraftRequest.Mode)
    /// ⌘↩ in the palette: the item's own actions replace the results.
    case showActions(itemID: String)
}

/// One line of the palette or of Recherche: an item, or a verb.
struct PaletteEntry: Identifiable, Sendable {
    let id: String
    let title: String
    var context: [String] = []
    var ref: String?
    var group: SearchGroup
    var symbol: String?
    var status: ItemStatus?
    var space: Space?
    var date: Date?
    var isUnread = false
    var isEnglish = false
    /// The line under a parsed command: "Rappel · demain 9 h 00 · Appeler le comptable".
    var preview: String?
    /// The key that runs it, drawn as a key cap: "↩", "⌘↩".
    var keyHint: String?
    let command: PaletteCommand
    var item: SearchItem?
    var score = 0

    init(item: SearchItem, score: Int = 0) {
        id = item.id
        title = item.title
        context = item.context
        ref = item.ref
        group = item.group
        status = item.status
        space = item.space
        date = item.date
        isUnread = item.isUnread
        isEnglish = item.isEnglish
        command = .open(item.route)
        self.item = item
        self.score = score
    }

    init(
        id: String, title: String, symbol: String, group: SearchGroup = .actions, context: [String] = [],
        preview: String? = nil, keyHint: String? = nil, command: PaletteCommand, score: Int = 0
    ) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.group = group
        self.context = context
        self.preview = preview
        self.keyHint = keyHint
        self.command = command
        self.score = score
    }
}

struct PaletteSection: Identifiable, Sendable {
    enum Kind: Hashable, Sendable {
        case inbox
        case recents
        case group(SearchGroup)
        case itemActions
        /// "Chercher « q » dans les sessions", after every group so it is never the default.
        case fallback
    }

    let kind: Kind
    var entries: [PaletteEntry]
    /// How many matched in all, when more than the entries shown.
    var total: Int

    var id: Kind { kind }

    var title: String {
        switch kind {
        case .inbox: SearchCopy.string("search.section.inbox")
        case .recents: SearchCopy.string("search.section.recents")
        case .group(let group): group.title
        case .itemActions: SearchCopy.string("search.section.item_actions")
        case .fallback: ""
        }
    }

    /// Item groups say how many matched; verbs, recents and the fallback do not.
    var showsCount: Bool {
        guard case .group(let group) = kind else { return false }
        return group != .actions
    }
}

/// The palette's engine (DESIGN §3.5), shared by the Mac panel and Recherche on iPhone: an empty
/// query lists "À traiter", "Récents" and "Actions"; a typed one matches the cached items and the
/// verbs, reads a reminder or a timer typed in one line, and takes `#412`, `>` and `@repo`.
struct PaletteEngine: Sendable {
    var items: [SearchItem]
    var inbox: [SearchItem]
    var recents: [String]
    var scope: Scope
    var programmes: [GuideSummary]
    var now: Date
    /// Rows per group before "Voir les n résultats".
    var limit = 5
    /// The features the hub does not serve (turned off there): neither their items nor their
    /// places are offered.
    var missing: Set<HubFeature> = []

    init(
        items: [SearchItem], inbox: [SearchItem] = [], recents: [String] = [], scope: Scope = .all,
        programmes: [GuideSummary] = [], now: Date = HubClock.now, limit: Int = 5, missing: Set<HubFeature> = []
    ) {
        let offered: (SearchItem) -> Bool = { item in !item.route.features.contains(where: missing.contains) }
        self.items = items.filter(offered)
        self.inbox = inbox.filter(offered)
        self.recents = recents
        self.scope = scope
        self.programmes = missing.contains(.guides) ? [] : programmes
        self.now = now
        self.limit = limit
        self.missing = missing
    }

    /// Built from the stores, the index rebuilt only when what they hold changed.
    @MainActor
    init(model: AppModel, recents: [String], limit: Int = 5) {
        let index = SearchIndexCache.shared.index(for: SearchCorpus(model: model))
        self.init(
            items: index.items, inbox: index.inbox, recents: recents,
            scope: model.scope, programmes: index.programmes, limit: limit, missing: model.capabilities.missing
        )
    }

    /// Whether the line is a command the engine reads (a reminder or a timer): the full-text
    /// session search is not asked for it.
    static func readsCommand(_ text: String, now: Date = HubClock.now) -> Bool {
        PaletteReminder.parse(text, now: now) != nil || PaletteTimer.parse(text) != nil
    }

    struct Query: Equatable, Sendable {
        enum Mode: Equatable, Sendable {
            case everything
            /// `>`: verbs only.
            case actions
            /// `#412`: a PR, review or issue by number.
            case number(String)
        }

        var mode: Mode = .everything
        var repo: String?
        var text: String

        init(_ raw: String) {
            var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix(">") {
                mode = .actions
                text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
            } else if text.hasPrefix("#"), let digits = text.dropFirst().split(separator: " ").first, Int(digits) != nil {
                mode = .number(String(digits))
                text = String(text.dropFirst(digits.count + 1)).trimmingCharacters(in: .whitespaces)
            } else if text.hasPrefix("@") {
                let parts = text.dropFirst().split(separator: " ", maxSplits: 1)
                repo = parts.first.map { SearchMatcher.normalize(String($0)) }
                text = parts.count > 1 ? String(parts[1]) : ""
            }
            self.text = text
        }

        var isEmpty: Bool { mode == .everything && repo == nil && text.isEmpty }

        /// `#412` and `@repo` look for items only.
        var takesVerbs: Bool {
            if case .number = mode { return false }
            return repo == nil
        }
    }

    func sections(for raw: String) -> [PaletteSection] {
        let query = Query(raw)
        if query.isEmpty { return emptySections() }
        var sections: [PaletteSection] = []
        if query.takesVerbs {
            let actions = actionEntries(for: query.text, all: query.mode == .actions)
            if !actions.isEmpty {
                sections.append(PaletteSection(kind: .group(.actions), entries: actions, total: actions.count))
            }
        }
        guard query.mode != .actions else { return sections }
        let matches = matchingItems(query)
        let grouped = Dictionary(grouping: matches, by: \.group)
        for group in SearchGroup.allCases where group != .actions {
            guard let entries = grouped[group], !entries.isEmpty else { continue }
            sections.append(PaletteSection(kind: .group(group), entries: Array(entries.prefix(limit)), total: entries.count))
        }
        let trimmed = query.text.trimmingCharacters(in: .whitespaces)
        if query.takesVerbs, query.mode == .everything, trimmed.count >= 2, !Self.readsCommand(trimmed, now: now) {
            let entry = PaletteEntry(
                id: "verb:sessions.query", title: SearchCopy.format("search.verb.sessions.query \(trimmed)"),
                symbol: "text.magnifyingglass", command: .searchSessions(trimmed)
            )
            sections.append(PaletteSection(kind: .fallback, entries: [entry], total: 1))
        }
        return sections
    }

    /// All the matches of one group, for "Voir les n résultats".
    func entries(in group: SearchGroup, for raw: String) -> [PaletteEntry] {
        matchingItems(Query(raw)).filter { $0.group == group }
    }

    /// The actions of an item, for ⌘↩ in the palette and the context menu of a result, in the
    /// order of DESIGN §3.5: open, clear, acknowledge, snooze, park, delegate, copy, browser.
    func actions(for item: SearchItem) -> [PaletteEntry] {
        var entries = [
            PaletteEntry(id: "\(item.id)#open", title: SearchCopy.string("search.action.open"), symbol: "arrow.forward.circle", keyHint: "↩", command: .open(item.route)),
        ]
        if let id = item.reminderID {
            entries.append(PaletteEntry(id: "\(item.id)#done", title: SearchCopy.string("search.action.done"), symbol: "checkmark.circle", command: .reminderDone(id: id, title: item.title)))
            entries.append(PaletteEntry(id: "\(item.id)#snooze", title: SearchCopy.string("search.action.snooze"), symbol: "clock.arrow.circlepath", command: .reminderSnooze(id: id, title: item.title)))
        }
        if let ack = item.ackRoute {
            entries.append(PaletteEntry(id: "\(item.id)#ack", title: SearchCopy.string(item.group == .pullRequests ? "search.action.ack" : "search.action.ack_run"), symbol: "bell.slash", command: .open(ack)))
            if item.group == .pullRequests {
                // A PR is snoozed by acknowledging it until a date, in the same sheet.
                entries.append(PaletteEntry(id: "\(item.id)#snooze", title: SearchCopy.string("search.action.snooze_until"), symbol: "clock.arrow.circlepath", command: .open(ack)))
            }
        }
        if let park = item.parkRoute {
            entries.append(PaletteEntry(id: "\(item.id)#park", title: SearchCopy.string("search.action.park"), symbol: "tray.and.arrow.down", command: .open(park)))
        }
        if let about = item.delegate {
            let mode = Self.draftMode(for: item, about: about)
            entries.append(PaletteEntry(id: "\(item.id)#delegate", title: SearchCopy.string("search.action.delegate"), symbol: "sparkles", command: .open(.dev(.delegate(about, mode: mode)))))
            entries.append(PaletteEntry(id: "\(item.id)#prompt", title: SearchCopy.string("search.action.copy_prompt"), symbol: "text.quote", command: .copyPrompt(about, mode: mode)))
        }
        if let command = item.resumeCommand {
            entries.append(PaletteEntry(id: "\(item.id)#resume", title: SearchCopy.string("search.action.copy_resume"), symbol: "terminal", command: .copyCommand(command)))
        }
        if let url = item.webURL {
            entries.append(PaletteEntry(id: "\(item.id)#web", title: SearchCopy.string("search.action.browser"), symbol: "safari", keyHint: "O", command: .openWeb(url)))
        }
        if let link = item.link {
            entries.append(PaletteEntry(id: "\(item.id)#link", title: SearchCopy.string("search.action.copy_link"), symbol: "link", command: .copyLink(link)))
        }
        return entries
    }

    private static func draftMode(for item: SearchItem, about: HandoffDraftRequest.About) -> HandoffDraftRequest.Mode {
        switch about.kind {
        case .pr: item.status == .attention ? .fix : .review
        case .review: .review
        case .build: .diagnose
        case .reminder, .session: .continue
        }
    }

    func item(id: String) -> SearchItem? {
        items.first { $0.id == id } ?? inbox.first { $0.id == id }
    }

    // MARK: Empty query

    private func emptySections() -> [PaletteSection] {
        var sections: [PaletteSection] = []
        let inbox = self.inbox.filter { scope.contains($0.space) }
        if !inbox.isEmpty {
            sections.append(PaletteSection(kind: .inbox, entries: inbox.map { PaletteEntry(item: $0) }, total: inbox.count))
        }
        let shown = Set(inbox.map(\.id))
        let recent = recents.compactMap(item(id:)).filter { scope.contains($0.space) && !shown.contains($0.id) }.prefix(limit)
        if !recent.isEmpty {
            sections.append(PaletteSection(kind: .recents, entries: recent.map { PaletteEntry(item: $0) }, total: recent.count))
        }
        let starters = ["reminder.new", "meal.text", "workout.start", "timer.new", "sessions.search", "refresh"]
        let verbs = verbs().filter { starters.contains($0.id) }.sorted { starters.firstIndex(of: $0.id)! < starters.firstIndex(of: $1.id)! }
        sections.append(PaletteSection(kind: .group(.actions), entries: verbs.map(\.entry), total: verbs.count))
        return sections
    }

    // MARK: Items

    private func matchingItems(_ query: Query) -> [PaletteEntry] {
        let tokens = SearchMatcher.tokens(query.text)
        var results: [PaletteEntry] = []
        for item in items where scope.contains(item.space) {
            if let repo = query.repo {
                guard let itemRepo = item.repo.map(SearchMatcher.normalize), itemRepo.hasPrefix(repo) else { continue }
            }
            var score = 0
            if case .number(let digits) = query.mode {
                guard let number = item.number, String(number).hasPrefix(digits) else { continue }
                score = String(number) == digits ? 1000 : 500
            }
            if !tokens.isEmpty {
                guard let matched = SearchMatcher.score(tokens: tokens, fields: item.fields) else { continue }
                score += matched
            }
            if item.status == .attention { score += 5 }
            results.append(PaletteEntry(item: item, score: score))
        }
        return results.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return ($0.date ?? .distantPast) > ($1.date ?? .distantPast)
        }
    }

    // MARK: Verbs

    private struct Verb {
        let id: String
        let title: String
        let symbol: String
        var aliases: [String] = []
        let command: PaletteCommand
        var context: [String] = []

        var entry: PaletteEntry {
            PaletteEntry(id: "verb:\(id)", title: title, symbol: symbol, context: context, command: command)
        }

        var fields: [SearchMatcher.Field] {
            [SearchMatcher.Field(SearchMatcher.normalize(title), weight: 3)]
                + aliases.map { SearchMatcher.Field(SearchMatcher.normalize($0), weight: 2) }
        }
    }

    private func actionEntries(for text: String, all: Bool) -> [PaletteEntry] {
        var entries: [PaletteEntry] = []
        if let reminder = PaletteReminder.parse(text, now: now) {
            let today = LocalDay(now, in: .current)
            let preview = [SearchCopy.string("search.preview.reminder"), reminder.when(today: today), reminder.title].joined(separator: " · ")
            entries.append(PaletteEntry(
                id: "parsed:reminder", title: SearchCopy.string("search.verb.reminder.create"), symbol: "bell.badge",
                preview: preview, keyHint: "↩", command: .createReminder(reminder), score: 10_000
            ))
        }
        if let timer = PaletteTimer.parse(text) {
            let duration = Formatters.duration(timer.seconds)
            let label = timer.label ?? SearchCopy.string("search.timer.default")
            entries.append(PaletteEntry(
                id: "parsed:timer", title: SearchCopy.format("search.verb.timer.start \(duration)"), symbol: "timer",
                preview: [SearchCopy.string("search.preview.timer"), duration, label].joined(separator: " · "),
                keyHint: "↩", command: .startTimer(timer), score: 9_000
            ))
        }
        let tokens = SearchMatcher.tokens(text)
        var matched: [PaletteEntry] = []
        for verb in verbs() + programmeVerbs() {
            if tokens.isEmpty {
                if all, !verb.id.hasPrefix("workout.programme") { matched.append(verb.entry) }
                continue
            }
            guard let score = SearchMatcher.score(tokens: tokens, fields: verb.fields) else { continue }
            var entry = verb.entry
            entry.score = score
            matched.append(entry)
        }
        entries += matched.sorted { $0.score > $1.score }.prefix(all ? 40 : 4)
        return entries
    }

    private func verbs() -> [Verb] {
        var verbs: [Verb] = [
            Verb(id: "reminder.new", title: SearchCopy.string("search.verb.reminder.new"), symbol: "bell.badge",
                 aliases: ["rappel", "rappelle-moi", "nouveau", "ajouter"], command: .open(.reminders(.new(space: scope.space)))),
            Verb(id: "meal.text", title: SearchCopy.string("search.verb.meal.text"), symbol: "fork.knife",
                 aliases: ["repas", "manger", "journal"], command: .open(.meals(.new(day: nil, capture: .text)))),
            Verb(id: "meal.photo", title: SearchCopy.string("search.verb.meal.photo"), symbol: "camera",
                 aliases: ["repas", "photo"], command: .open(.meals(.new(day: nil, capture: .photo)))),
            Verb(id: "workout.start", title: SearchCopy.string("search.verb.workout.start"), symbol: "figure.run",
                 aliases: ["séance", "sport", "entraînement", "démarrer"], command: .open(.sport(.home))),
            Verb(id: "workout.done", title: SearchCopy.string("search.verb.workout.done"), symbol: "checkmark.seal",
                 aliases: ["séance", "sport", "noter"], command: .open(.sport(.newLog(guideID: nil)))),
            Verb(id: "timer.new", title: SearchCopy.string("search.verb.timer.new"), symbol: "timer",
                 aliases: ["minuteur", "timer", "chrono"], command: .open(.timers(.new))),
            Verb(id: "handoff.new", title: SearchCopy.string("search.verb.handoff.new"), symbol: "arrow.left.arrow.right",
                 aliases: ["handoff", "confier"], command: .open(.handoffs(.new))),
            Verb(id: "sessions.search", title: SearchCopy.string("search.verb.sessions.search"), symbol: "text.magnifyingglass",
                 aliases: ["sessions", "chercher", "transcript"], command: .open(.sessions(.list))),
            Verb(id: "session.new", title: SearchCopy.string("search.verb.session.new"), symbol: "plus.bubble",
                 aliases: ["nouvelle", "new", "start", "démarrer", "session"], command: .open(.sessions(.newSession))),
            Verb(id: "computers", title: SearchCopy.string("search.verb.computers"), symbol: "desktopcomputer",
                 aliases: ["ordinateurs", "machines", "computers", "mac"], command: .open(.settings(.section(.devices)))),
            Verb(id: "shortcuts", title: SearchCopy.string("search.verb.shortcuts"), symbol: "keyboard",
                 aliases: ["raccourcis", "clavier", "keyboard", "shortcuts", "aide", "help"], command: .showShortcuts),
            Verb(id: "refresh", title: SearchCopy.string("search.verb.refresh"), symbol: "arrow.clockwise",
                 aliases: ["rafraîchir", "synchroniser", "recharger"], command: .refresh),
            Verb(id: "settings", title: SearchCopy.string("search.verb.settings"), symbol: "gearshape",
                 aliases: ["préférences", "paramètres"], command: .open(.settings(.root))),
        ]
        for target in Scope.allCases where target != scope {
            verbs.append(Verb(
                id: "scope.\(target.rawValue)", title: SearchCopy.string("search.verb.scope.\(target.rawValue)"),
                symbol: target == .pro ? "square.fill" : target == .perso ? "circle.fill" : "square.on.circle",
                aliases: ["espace", "passer"], command: .scope(target)
            ))
        }
        for place in PalettePlace.all(scope: scope, missing: missing) {
            verbs.append(Verb(
                id: "go.\(place.id)", title: SearchCopy.format("search.verb.go \(place.title)"), symbol: place.symbol,
                aliases: [place.title, "aller"] + place.aliases, command: .open(place.route)
            ))
        }
        return verbs
    }

    /// "Démarrer · Séance A", one per session of each programme.
    private func programmeVerbs() -> [Verb] {
        programmes.flatMap { programme in
            (programme.sessions ?? []).enumerated().map { index, session in
                Verb(
                    id: "workout.programme.\(programme.id).\(index)",
                    title: SearchCopy.format("search.verb.workout.session \(session)"), symbol: "play.circle",
                    aliases: [programme.title, "séance", "démarrer"],
                    command: .open(.runner(.workout(guideID: programme.id, session: index))),
                    context: [programme.title]
                )
            }
        }
    }
}

/// The places "Aller à" reaches: every list of the sidebar and the hubs.
struct PalettePlace: Sendable {
    let id: String
    let title: String
    let symbol: String
    var aliases: [String] = []
    let route: Route

    static func all(scope: Scope, missing: Set<HubFeature> = []) -> [PalettePlace] {
        every(scope: scope).filter { !$0.route.features.contains(where: missing.contains) }
    }

    private static func every(scope: Scope) -> [PalettePlace] {
        [
            PalettePlace(id: "today", title: SearchCopy.string("search.place.today"), symbol: "tray.full", aliases: ["inbox", "accueil"], route: .today(.inbox)),
            PalettePlace(id: "prs", title: SearchCopy.string("search.place.prs"), symbol: "arrow.triangle.pull", aliases: ["pr"], route: .dev(.pullRequests)),
            PalettePlace(id: "reviews", title: SearchCopy.string("search.place.reviews"), symbol: "eye", aliases: ["revue"], route: .dev(.reviews)),
            PalettePlace(id: "pipelines", title: SearchCopy.string("search.place.pipelines"), symbol: "gearshape.2", aliases: ["ci", "build"], route: .dev(.pipelines)),
            PalettePlace(id: "issues", title: SearchCopy.string("search.place.issues"), symbol: "smallcircle.filled.circle", route: .dev(.issues)),
            PalettePlace(id: "reminders", title: SearchCopy.string("search.place.reminders"), symbol: "bell", route: .reminders(.list(space: scope.space))),
            PalettePlace(id: "handoffs", title: SearchCopy.string("search.place.handoffs"), symbol: "arrow.left.arrow.right", route: .handoffs(.list)),
            PalettePlace(id: "sessions", title: SearchCopy.string("search.place.sessions"), symbol: "text.bubble", route: .sessions(.list)),
            PalettePlace(id: "knowledge", title: SearchCopy.string("search.place.knowledge"), symbol: "point.3.connected.trianglepath.dotted", aliases: ["fiches", "carte", "kb"], route: .knowledge(.home(space: scope.space))),
            PalettePlace(id: "sport", title: SearchCopy.string("search.place.sport"), symbol: "figure.strengthtraining.traditional", aliases: ["programme"], route: .sport(.home)),
            PalettePlace(id: "history", title: SearchCopy.string("search.place.history"), symbol: "calendar", aliases: ["séances"], route: .sport(.history(day: nil, week: true))),
            PalettePlace(id: "meals", title: SearchCopy.string("search.place.meals"), symbol: "fork.knife", aliases: ["repas"], route: .meals(.day(nil))),
            PalettePlace(id: "recipes", title: SearchCopy.string("search.place.recipes"), symbol: "frying.pan", aliases: ["cuisine"], route: .recipes(.list(kind: .recipe))),
            PalettePlace(id: "guides", title: SearchCopy.string("search.place.guides"), symbol: "book.pages", route: .recipes(.list(kind: .guide))),
            PalettePlace(id: "activity", title: SearchCopy.string("search.place.activity"), symbol: Place.activity.symbol, route: .activity),
            PalettePlace(id: "health_profile", title: SearchCopy.string("search.place.health_profile"), symbol: Place.healthProfile.symbol, aliases: ["poids", "calories", "weight"], route: .health(.profile)),
            PalettePlace(id: "tasks", title: SearchCopy.string("search.place.tasks"), symbol: "sparkles", aliases: ["assistant"], route: .tasks(.list)),
            PalettePlace(id: "timers", title: SearchCopy.string("search.place.timers"), symbol: "timer", route: .timers(.board)),
        ]
    }
}
