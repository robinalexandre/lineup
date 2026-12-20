import Foundation
import HubCore
import HubDesign

/// What the stores hold when a search runs. Local types answer from it at once (DESIGN §8).
struct SearchCorpus: Sendable, Equatable {
    var overview: Overview?
    var dev: DevActivity?
    var reminders: RemindersResponse?
    var handoffs: HandoffsResponse?
    var tasks: TasksResponse?
    var guides: GuidesResponse?
    var sessions: SessionsPage?
    var knowledge: KBGraph?
    var meals: [MealsDay] = []
    var today: LocalDay = HubClock.today(in: .current)

    @MainActor
    init(model: AppModel) {
        overview = model.overview.state.value
        dev = model.dev.state.value
        reminders = model.reminders.state.value
        handoffs = model.handoffs.state.value
        tasks = model.tasks.state.value
        guides = model.guides.state.value
        sessions = model.sessions.state.value
        knowledge = model.knowledge.state.value?.graph
        let today = HubClock.today(in: .current)
        self.today = today
        meals = (0..<7).compactMap { model.meals.state(day: today.adding(days: -$0)).value }
    }

    init(
        overview: Overview? = nil, dev: DevActivity? = nil, reminders: RemindersResponse? = nil,
        handoffs: HandoffsResponse? = nil, tasks: TasksResponse? = nil, guides: GuidesResponse? = nil,
        sessions: SessionsPage? = nil, knowledge: KBGraph? = nil, meals: [MealsDay] = [],
        today: LocalDay = HubClock.today(in: .current)
    ) {
        self.overview = overview
        self.dev = dev
        self.reminders = reminders
        self.handoffs = handoffs
        self.tasks = tasks
        self.guides = guides
        self.sessions = sessions
        self.knowledge = knowledge
        self.meals = meals
        self.today = today
    }

    /// Whether nothing at all is cached yet: the first launch, offline.
    var isEmpty: Bool {
        overview == nil && dev == nil && reminders == nil && handoffs == nil && guides == nil && sessions == nil
    }
}

/// The index of the last corpus seen. A body pass of the palette or Recherche (every key, every
/// hover) compares the corpus instead of rebuilding and normalizing every item.
@MainActor
final class SearchIndexCache {
    struct Index {
        var items: [SearchItem]
        var inbox: [SearchItem]
        var programmes: [GuideSummary]
    }

    static let shared = SearchIndexCache()

    private var corpus: SearchCorpus?
    private var cached: Index?

    func index(for corpus: SearchCorpus) -> Index {
        if let cached, corpus == self.corpus { return cached }
        let items = SearchIndex.items(from: corpus)
        let index = Index(
            items: items, inbox: SearchIndex.inbox(from: corpus, items: items),
            programmes: corpus.guides?.guides.filter { $0.kind == .workout } ?? []
        )
        self.corpus = corpus
        cached = index
        return index
    }
}

/// Builds the searchable items from the corpus, one mapping per resource.
enum SearchIndex {
    static func items(from corpus: SearchCorpus) -> [SearchItem] {
        rawItems(from: corpus).map { $0.indexed() }
    }

    private static func rawItems(from corpus: SearchCorpus) -> [SearchItem] {
        var items: [SearchItem] = []
        items += corpus.reminders?.reminders.map { reminder($0, today: corpus.today) } ?? []
        items += corpus.handoffs?.handoffs.map(handoff) ?? []
        items += corpus.tasks?.tasks.map(task) ?? []
        if let dev = corpus.dev {
            items += dev.prs.map(pullRequest)
            items += dev.reviews.map(review)
            items += dev.builds.map(build)
            items += dev.issues.map(issue)
        }
        items += corpus.guides?.guides.compactMap(guide) ?? []
        items += corpus.knowledge?.nodes.map(note) ?? []
        items += corpus.meals.flatMap { day in day.meals.map { meal($0, today: corpus.today) } }
        items += corpus.sessions?.sessions.map { session($0) } ?? []
        return items
    }

    /// "À traiter" of the overview as items: the five first rows of an empty palette.
    static func inbox(from corpus: SearchCorpus, items: [SearchItem], limit: Int = 5) -> [SearchItem] {
        guard let overview = corpus.overview else { return [] }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return overview.attention.prefix(limit).compactMap { row in
            let key = itemKey(row.kind, row.itemID)
            if var item = key.flatMap({ byID[$0] }) {
                item.status = ItemStatus(row.workStatus)
                return item
            }
            return attention(row)
        }
    }

    static func itemKey(_ kind: AttentionKind, _ id: String) -> String? {
        switch kind {
        case .pr: "pr:\(id)"
        case .review: "review:\(id)"
        case .build: "build:\(id)"
        case .issue: "issue:\(id)"
        case .reminder: "reminder:\(id)"
        case .handoff: "handoff:\(id)"
        case .task: "task:\(id)"
        // Prompts and deployments waiting are answered from Today or their session, never searched;
        // a terminal session waiting is found as its session.
        case .prompt, .deployment, .terminal, .channel, .tool, .unknown: nil
        }
    }

    // MARK: Mappings

    static func pullRequest(_ pr: PullRequest) -> SearchItem {
        SearchItem(
            id: "pr:\(pr.id)", group: .pullRequests, title: pr.title, ref: pr.ref,
            context: [waiting(pr)], keywords: [pr.repo, pr.source, pr.target],
            space: pr.space, status: pr.devStatus, date: pr.updated, isUnread: pr.isUnread, isEnglish: true,
            route: .dev(.pullRequest(id: pr.id)), webURL: pr.url, link: "hub://pr/\(pr.id)", repo: pr.repo,
            number: pr.number, delegate: .init(kind: .pr, id: pr.id),
            ackRoute: pr.attention ? .dev(.ackPullRequest(id: pr.id)) : nil,
            parkRoute: pr.parked == nil ? .dev(.park(pullRequest: pr.id)) : nil
        )
    }

    static func review(_ review: ReviewRequest) -> SearchItem {
        SearchItem(
            id: "review:\(review.id)", group: .pullRequests, title: review.title, ref: review.ref,
            context: [SearchCopy.format("search.context.review \(review.author)")], keywords: [review.repo, review.author],
            space: review.space, status: .attention, date: review.updated, isEnglish: true,
            route: .dev(.review(id: review.id)), webURL: review.url, repo: review.repo, number: review.number,
            delegate: .init(kind: .review, id: review.id)
        )
    }

    static func build(_ build: Build) -> SearchItem {
        SearchItem(
            id: "build:\(build.id)", group: .pipelines, title: build.pipeline, ref: "\(build.repo) · \(build.branch)",
            context: [SearchCopy.string("search.build.\(build.status.rawValue.replacingOccurrences(of: " ", with: "_"))")],
            keywords: [build.repo, build.number, build.commit, build.requestedBy],
            space: build.space, status: build.devStatus, date: build.ended ?? build.started ?? build.queued,
            route: .dev(.run(id: build.id)), webURL: build.url, link: "hub://run/\(build.id)", repo: build.repo,
            delegate: .init(kind: .build, id: build.id),
            ackRoute: build.attention ? .dev(.ackRun(id: build.id)) : nil
        )
    }

    static func issue(_ issue: TrackedIssue) -> SearchItem {
        let state = issue.state == .closed ? SearchCopy.string("search.issue.closed") : SearchCopy.string("search.issue.open")
        return SearchItem(
            id: "issue:\(issue.id)", group: .issues, title: issue.title, ref: issue.ref,
            context: [state, issue.author], keywords: [issue.repo, issue.owner] + issue.labels,
            space: issue.space, status: issue.unread > 0 ? .waiting : .quiet, date: issue.updated,
            isUnread: issue.unread > 0, isEnglish: true, route: .dev(.issue(id: issue.id)), webURL: issue.url,
            link: "hub://issue/\(issue.id)", repo: issue.repo, number: issue.number
        )
    }

    static func reminder(_ reminder: Reminder, today: LocalDay) -> SearchItem {
        let status: ItemStatus = switch reminder.state {
        case .due: .attention
        case .past: .ready
        default: .quiet
        }
        var context: [String] = []
        if let moment = reminder.nextMoment ?? reminder.onMoment { context.append(when(moment, today: today)) }
        if let group = reminder.group { context.append(group) }
        if reminder.repeats { context.append(SearchCopy.string("search.context.repeats")) }
        let isOpen = reminder.state == .due || reminder.state == .later || reminder.state == .expired
        return SearchItem(
            id: "reminder:\(reminder.id)", group: .reminders, title: reminder.title, context: context,
            keywords: [reminder.details, reminder.where, reminder.machine].compactMap { $0 },
            space: reminder.space, status: status, route: .reminders(.detail(id: reminder.id)),
            link: "hub://reminder/\(reminder.id)", delegate: .init(kind: .reminder, id: reminder.id),
            reminderID: isOpen ? reminder.id : nil
        )
    }

    static func handoff(_ handoff: Handoff) -> SearchItem {
        let status = handoff.itemStatus
        var context: [String] = []
        if let repo = handoff.repoName { context.append(repo) }
        if let target = handoff.for { context.append(SearchCopy.format("search.context.for \(target)")) }
        return SearchItem(
            id: "handoff:\(handoff.id)", group: .handoffs, title: handoff.title, context: context,
            keywords: [handoff.branch, handoff.from, handoff.repo].compactMap { $0 },
            space: handoff.space, status: status, date: handoff.dateMoment?.date(in: .current),
            route: .handoffs(.detail(id: handoff.id)), link: "hub://handoff/\(handoff.id)"
        )
    }

    static func task(_ task: AssistantTask) -> SearchItem {
        var context = [task.agent.capitalized]
        if let next = task.nextMoment { context.append(when(next, today: HubClock.today(in: .current))) }
        return SearchItem(
            id: "task:\(task.id)", group: .tasks, title: task.title, context: context,
            keywords: [task.details], space: task.space, status: task.state == .due ? .waiting : .quiet,
            route: .tasks(.list)
        )
    }

    static func guide(_ guide: GuideSummary) -> SearchItem? {
        let group: SearchGroup
        let route: Route
        var context: [String] = []
        switch guide.kind {
        case .workout:
            group = .programmes
            route = .sport(.programme(guideID: guide.id))
            if let sessions = guide.sessions { context.append(SearchCopy.format("search.context.sessions \(sessions.count)")) }
        case .recipe, .guide:
            group = guide.kind == .recipe ? .recipes : .guides
            route = .recipes(.overview(guideID: guide.id))
            if let minutes = guide.durationMinutes { context.append(Formatters.duration(minutes * 60)) }
            if let steps = guide.steps { context.append(SearchCopy.format("search.context.steps \(steps)")) }
        case .unknown:
            return nil
        }
        return SearchItem(
            id: "guide:\(guide.id)", group: group, title: guide.title, context: context,
            keywords: [guide.description] + (guide.sessions ?? []), space: guide.space, date: guide.updatedAt,
            route: route, link: "hub://guide/\(guide.id)"
        )
    }

    static func note(_ node: KBNode) -> SearchItem {
        let folder = node.folder.split(separator: "/").last.map(String.init) ?? node.folder
        return SearchItem(
            id: "note:\(node.id)", group: .notes, title: node.title, ref: node.id,
            context: [folder].filter { !$0.isEmpty } + node.topics.prefix(2),
            keywords: node.topics + [node.folder, node.project, node.type],
            space: node.space, status: node.expired ? .quiet : nil, route: .knowledge(.note(id: node.id)),
            link: "hub://note/\(node.id)"
        )
    }

    static func meal(_ meal: Meal, today: LocalDay) -> SearchItem {
        let day = meal.date == today ? SearchCopy.string("search.day.today") : Formatters.shortDay(meal.date, withMonth: true)
        return SearchItem(
            id: "meal:\(meal.id)", group: .meals, title: meal.text,
            context: [SearchCopy.format("search.context.meal \(meal.time)"), day],
            space: meal.space, route: .meals(.day(meal.date)), link: "hub://meals/\(meal.date)"
        )
    }

    /// A session; `message` opens its transcript on a full-text hit.
    static func session(_ session: SessionSummary, message: Int? = nil) -> SearchItem {
        SearchItem(
            id: "session:\(session.id)", group: .sessions,
            title: session.displayTitle ?? SearchCopy.string("search.session.untitled"),
            context: [session.place, session.machine].compactMap { $0 },
            keywords: [session.branch, session.lastPrompt].compactMap { $0 } + session.prs.map(\.label),
            space: session.space, date: session.lastAt, route: .sessions(.transcript(id: session.id, message: message)),
            link: "hub://session/\(session.id)", repo: session.repo, delegate: .init(kind: .session, id: session.id),
            resumeCommand: session.resumeCommand
        )
    }

    /// An overview row whose item is not cached (its list was never opened).
    private static func attention(_ row: AttentionItem) -> SearchItem? {
        let group: SearchGroup
        let route: Route
        switch row.kind {
        case .pr: (group, route) = (.pullRequests, .dev(.pullRequest(id: row.itemID)))
        case .review: (group, route) = (.pullRequests, .dev(.review(id: row.itemID)))
        case .build: (group, route) = (.pipelines, .dev(.run(id: row.itemID)))
        case .issue: (group, route) = (.issues, .dev(.issue(id: row.itemID)))
        case .reminder: (group, route) = (.reminders, .reminders(.detail(id: row.itemID)))
        case .handoff: (group, route) = (.handoffs, .handoffs(.detail(id: row.itemID)))
        case .task: (group, route) = (.tasks, .tasks(.list))
        case .prompt, .deployment, .terminal, .channel, .tool, .unknown: return nil
        }
        return SearchItem(
            id: itemKey(row.kind, row.itemID) ?? row.id, group: group, title: row.title, ref: row.ref,
            space: row.space, status: ItemStatus(row.workStatus), date: row.at, isUnread: row.unread,
            route: route
        )
    }

    private static func waiting(_ pr: PullRequest) -> String {
        if pr.waitingCode == .unknown { return pr.waiting }
        if pr.waitingCode == .mergeFirst, let after = pr.after {
            return SearchCopy.format("search.waiting.merge_first \(after)")
        }
        return SearchCopy.string("search.\(pr.waitingCode.copyKey)")
    }

    /// "aujourd'hui 9 h 00", "demain", "jeu. 3 déc. 18 h 00".
    static func when(_ moment: LocalMoment, today: LocalDay) -> String {
        let day: String = switch today.days(until: moment.day) {
        case 0: SearchCopy.string("search.day.today")
        case 1: SearchCopy.string("search.day.tomorrow")
        case -1: SearchCopy.string("search.day.yesterday")
        default: Formatters.shortDay(moment.day, withMonth: true)
        }
        guard let time = moment.time else { return day }
        return "\(day) \(Formatters.time(time))"
    }
}
