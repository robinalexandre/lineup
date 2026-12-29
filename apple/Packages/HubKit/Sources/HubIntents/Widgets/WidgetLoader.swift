import Foundation
import HubAPI
import HubCore
import HubDesign
import HubStore

/// Builds the widget models from the hub, or from the App Group cache when the hub is slow or
/// out of reach. Shared by the widget timelines, the snippets and the snapshot tests.
public struct WidgetLoader: Sendable {
    public let runtime: IntentRuntime
    public var timeZone: TimeZone

    public init(runtime: IntentRuntime, timeZone: TimeZone = .current) {
        self.runtime = runtime
        self.timeZone = timeZone
    }

    // MARK: À traiter

    public func attention(scope: Scope) async -> AttentionModel {
        let now = runtime.now
        guard runtime.isConnected else { return AttentionModel(availability: .unpaired, scope: scope, now: now) }
        guard let snapshot = await runtime.freshest(.overview(scope), Routes.overview(space: scope)) else {
            return AttentionModel(availability: .unavailable, scope: scope, now: now)
        }
        let hideWork = await runtime.preferences.hideWorkTitles
        await runtime.deliverPendingWrites()
        let done = runtime.completedReminders(at: now)
        let overview = snapshot.value.offered(runtime.offers)
        let attention = overview.attention.filter { !($0.kind == .reminder && done.contains($0.itemID)) }
        let removed = overview.attention.filter { $0.kind == .reminder && done.contains($0.itemID) }
        return AttentionModel(
            scope: scope,
            count: max(0, overview.counts.attention - removed.count),
            proCount: max(0, overview.counts.proAttention - removed.filter { $0.space == .pro }.count),
            persoCount: max(0, overview.counts.persoAttention - removed.filter { $0.space == .perso }.count),
            rows: attention.prefix(6).map { row($0, hideWork: hideWork) },
            upcoming: upcoming(in: overview.today.remindersLater, excluding: done, now: now),
            dataTime: snapshot.checkedAt,
            sources: stamps(overview.sources, now: now),
            pullRequestCount: attention.filter { $0.kind == .pr }.count,
            now: now
        )
    }

    func row(_ item: AttentionItem, hideWork: Bool) -> WidgetItem {
        let work = hideWork && item.host == .ado
        return WidgetItem(
            id: item.id,
            title: work ? Self.workTitle(item.kind) : item.title,
            ref: work ? WidgetCopy.string("widgets.work.ref") : item.ref,
            reason: WidgetCopy.reason(item.reason),
            status: Self.status(item),
            space: item.space,
            at: item.at,
            isUnread: item.unread,
            reminderID: item.kind == .reminder ? item.itemID : nil,
            link: HubLinks.item(item)
        )
    }

    /// What stands for a hidden Azure DevOps title: "PR Azure DevOps", "Pipeline Azure DevOps", "Ticket Azure DevOps".
    static func workTitle(_ kind: AttentionKind) -> String {
        switch kind {
        case .pr, .review: WidgetCopy.string("widgets.work.title")
        case .build: WidgetCopy.string("widgets.work.title.build")
        case .issue: WidgetCopy.string("widgets.work.title.issue")
        default: WidgetCopy.string("widgets.work.title.other")
        }
    }

    static func status(_ item: AttentionItem) -> ItemStatus {
        ItemStatus(item.workStatus)
    }

    private func upcoming(in reminders: [Reminder], excluding done: Set<String>, now: Date) -> UpcomingReminder? {
        reminders
            .filter { !done.contains($0.id) }
            .compactMap { reminder -> UpcomingReminder? in
                guard let at = (reminder.nextMoment ?? reminder.onMoment)?.date(in: timeZone), at > now else { return nil }
                return UpcomingReminder(id: reminder.id, title: reminder.title, at: at, space: reminder.space)
            }
            .min { $0.at < $1.at }
    }

    private func stamps(_ sources: Sources, now: Date) -> [SourceStamp] {
        [Source.github, .ado, .notes].compactMap { source in
            guard let freshness = sources[source], let at = freshness.refreshedAt else { return nil }
            return SourceStamp(source: source, at: at, level: freshness.level(for: source, at: now))
        }
    }

    // MARK: Rappels du jour

    public func reminders(scope: Scope) async -> RemindersModel {
        let now = runtime.now
        guard runtime.isConnected else { return RemindersModel(availability: .unpaired, scope: scope, now: now) }
        guard runtime.offers(.reminders) else { return RemindersModel(availability: .turnedOff, scope: scope, now: now) }
        guard let snapshot = await runtime.freshest(.reminders, Routes.Reminders.list()) else {
            return RemindersModel(availability: .unavailable, scope: scope, now: now)
        }
        await runtime.deliverPendingWrites()
        let done = runtime.completedReminders(at: now)
        let today = LocalDay(now, in: timeZone)
        let inScope = snapshot.value.reminders.inScope(scope)
        let open = inScope.filter { !done.contains($0.id) }
        var rows: [RemindersModel.Row] = []
        var later: [UpcomingReminder] = []
        for reminder in open {
            let moment = reminder.state == .due ? reminder.onMoment : (reminder.nextMoment ?? reminder.onMoment)
            let at = moment.flatMap { $0.time == nil ? nil : $0.date(in: timeZone) }
            switch reminder.state {
            case .due:
                let overdue = (moment?.day).map { $0 < today } ?? false
                rows.append(.init(
                    id: reminder.id, title: reminder.title, at: overdue ? nil : at, isOverdue: overdue, isDue: true,
                    space: reminder.space, repeats: reminder.repeats))
            case .later:
                guard let moment else { continue }
                if moment.day == today {
                    rows.append(.init(
                        id: reminder.id, title: reminder.title, at: at, isOverdue: false, isDue: false,
                        space: reminder.space, repeats: reminder.repeats))
                } else if let date = moment.date(in: timeZone) {
                    later.append(UpcomingReminder(id: reminder.id, title: reminder.title, at: date, space: reminder.space))
                }
            case .expired, .past, .unknown:
                continue
            }
        }
        return RemindersModel(
            scope: scope, rows: rows, next: later.min { $0.at < $1.at }, hasCompleted: open.count < inScope.count,
            dataTime: snapshot.checkedAt, now: now)
    }

    // MARK: Repas

    public func meals() async -> MealsModel {
        let now = runtime.now
        let today = LocalDay(now, in: timeZone)
        guard runtime.isConnected else { return MealsModel(availability: .unpaired, day: today, now: now) }
        guard runtime.offers(.meals) else { return MealsModel(availability: .turnedOff, day: today, now: now) }
        guard let snapshot = await runtime.freshest(.meals(day: today), Routes.Meals.day(today.description)) else {
            return MealsModel(availability: .unavailable, day: today, now: now)
        }
        let day = snapshot.value
        return MealsModel(
            day: today,
            meals: day.meals.count,
            proteinG: day.totals.proteinG,
            kcal: day.totals.kcal,
            proteinBand: day.proteinTarget.map { TargetBand(low: $0.low, high: $0.high) },
            kcalBand: day.kcalTarget.map { TargetBand(low: $0.low, high: $0.high) },
            dataTime: snapshot.checkedAt,
            now: now
        )
    }

    // MARK: Séance

    public func workout() async -> WorkoutModel {
        let now = runtime.now
        let today = LocalDay(now, in: timeZone)
        let start = today.weekStart
        guard runtime.isConnected else { return WorkoutModel(availability: .unpaired, todayIndex: today.weekdayFromMonday, now: now) }
        guard runtime.offers(.guides) else {
            return WorkoutModel(availability: .turnedOff, todayIndex: today.weekdayFromMonday, now: now)
        }
        async let guidesFetch = runtime.freshest(.guides, Routes.Guides.list())
        async let logsFetch = runtime.freshest(
            .logs(weekStart: start), Routes.Guides.logs(from: start.description, to: start.adding(days: 6).description))
        let (guides, logs) = await (guidesFetch, logsFetch)
        guard let guides else {
            return WorkoutModel(availability: .unavailable, todayIndex: today.weekdayFromMonday, now: now)
        }
        let week = logs?.value.logs ?? []
        let days = Set(week.map(\.day))
        let programme = programme(guides.value.guides, latest: logs?.value.latest ?? week.max { ($0.startedAt ?? .distantPast) < ($1.startedAt ?? .distantPast) })
        var next = WorkoutModel.Next.none
        if let programme, let names = programme.guide.sessions, !names.isEmpty {
            if let run = await runtime.stores.local.run(for: programme.guide.id, at: now), names.indices.contains(run.session) {
                next = .resume(guideID: programme.guide.id, session: run.session, name: names[run.session])
            } else {
                let index = programme.lastSession.map { ($0 + 1) % names.count } ?? 0
                next = .start(guideID: programme.guide.id, session: index, name: names[index])
            }
        }
        return WorkoutModel(
            week: start.weekDays.map { days.contains($0) },
            todayIndex: today.weekdayFromMonday,
            sessions: week.count,
            programme: programme?.guide.title,
            next: next,
            dataTime: [guides.checkedAt, logs?.checkedAt].compactMap { $0 }.min(),
            now: now
        )
    }

    /// The programme of the latest log, else the first one; with the index of the session
    /// logged last in it.
    private func programme(_ guides: [GuideSummary], latest: WorkoutLog?) -> (guide: GuideSummary, lastSession: Int?)? {
        let workouts = guides.filter { $0.kind == .workout }
        guard let guide = workouts.first(where: { $0.id == latest?.guideID }) ?? workouts.first else { return nil }
        let last = latest.flatMap { log in guide.sessions?.firstIndex(of: log.session) }
        return (guide, latest?.guideID == guide.id ? last : nil)
    }

    // MARK: Assistant

    public func assistant(name: String? = AssistantName.given) -> AssistantWidgetModel {
        guard runtime.isConnected else { return AssistantWidgetModel(availability: .unpaired) }
        guard runtime.offers(.chat) else { return AssistantWidgetModel(availability: .turnedOff) }
        return AssistantWidgetModel(name: name)
    }
}

/// Reminders completed from a widget or an intent, hidden until the hub's answer arrives in
/// the cache, so a tap on "Fait" takes effect at once. A "Fait" still waiting for the network
/// stays hidden through `PendingWrites` instead, for as long as it waits.
public enum CompletedReminders {
    private static let key = "lineup.completed-reminders"
    private static let lifetime: TimeInterval = 15 * 60

    private static var defaults: UserDefaults? { UserDefaults(suiteName: StorageLocation.appGroup) }

    public static func ids(at now: Date) -> Set<String> {
        let stored = defaults?.dictionary(forKey: key) as? [String: Date] ?? [:]
        return Set(stored.filter { now.timeIntervalSince($0.value) < lifetime }.keys)
    }

    public static func insert(_ id: String, at now: Date) {
        var stored = defaults?.dictionary(forKey: key) as? [String: Date] ?? [:]
        stored = stored.filter { now.timeIntervalSince($0.value) < lifetime }
        stored[id] = now
        defaults?.set(stored, forKey: key)
    }

    public static func remove(_ id: String) {
        var stored = defaults?.dictionary(forKey: key) as? [String: Date] ?? [:]
        stored[id] = nil
        defaults?.set(stored, forKey: key)
    }
}
