import Foundation

/// Which sections of Aujourd'hui show, in which order, and what "À traiter" holds (DESIGN §5).
/// A section shows only when it has something and is not hidden; "Depuis hier" only before
/// 11:00. The order is the device's own (`TodaySectionOrder`).
public struct TodayLayout: Hashable, Sendable {
    /// In the default order: what the sentence counts comes right under it.
    public enum Section: String, CaseIterable, Hashable, Sendable {
        case attention
        case running
        case hero
        case news
        case sinceYesterday
        case today
        case resume
        case ready
    }

    public static let attentionLimit = 5
    /// "Depuis hier" is a morning section.
    public static let sinceYesterdayUntilHour = 11

    public let sections: [Section]
    /// The first rows of "À traiter".
    public let attention: [AttentionItem]
    /// Every row of "À traiter", for "Tout voir (8)".
    public let attentionTotal: Int
    /// Sources that could not be read, each shown as one quiet row in "À traiter".
    public let failures: [SourceFailure]

    /// - Parameters:
    ///   - hasLocalActivity: a workout, a cooking stepper or a timer runs on this device.
    ///   - hasHero: `PersoHero` has something to show.
    ///   - order: the order this device chose and the sections it hides.
    public init(
        overview: Overview, scope: Scope, now: Date = HubClock.now, timeZone: TimeZone = .current,
        hasLocalActivity: Bool = false, hasHero: Bool = false, order: TodaySectionOrder = TodaySectionOrder()
    ) {
        let attention = overview.attention.inScope(scope)
        self.attention = Self.preview(attention)
        attentionTotal = attention.count
        failures = SourceFailure.allCases.filter { $0.applies(to: scope) && $0.isFailing(in: overview, now: now) }

        let hour = Calendar.gregorian(timeZone).component(.hour, from: now)
        let today = overview.today
        var sections: [Section] = []
        if !attention.isEmpty || !failures.isEmpty { sections.append(.attention) }
        if hasLocalActivity || !overview.running.inScope(scope).isEmpty { sections.append(.running) }
        if hasHero && scope != .pro { sections.append(.hero) }
        if !overview.news.inScope(scope).isEmpty { sections.append(.news) }
        if scope != .perso && hour < Self.sinceYesterdayUntilHour && !overview.sinceYesterday.inScope(scope).isEmpty {
            sections.append(.sinceYesterday)
        }
        let hasToday = !today.remindersLater.inScope(scope).isEmpty || !today.tasks.inScope(scope).isEmpty
            || (scope != .pro && (today.meals != nil || today.lastWorkout != nil))
        if hasToday { sections.append(.today) }
        if scope != .perso && !overview.recentSessions.inScope(scope).isEmpty { sections.append(.resume) }
        if !overview.ready.inScope(scope).isEmpty { sections.append(.ready) }
        self.sections = order.arrange(sections, in: scope)
    }

    /// The first rows of "À traiter", in the hub's order, never leaving behind "Tout voir" a row
    /// that waits for the user's answer (a prompt, a deployment): nothing else makes it leave.
    static func preview(_ rows: [AttentionItem]) -> [AttentionItem] {
        guard rows.count > attentionLimit else { return rows }
        let waits = { (row: AttentionItem) in row.needsAnswer && !row.informational }
        let answers = rows.filter(waits).prefix(attentionLimit)
        let kept = Set(answers.map(\.id))
            .union(rows.filter { !waits($0) }.prefix(attentionLimit - answers.count).map(\.id))
        return rows.filter { kept.contains($0.id) }
    }

    /// Nothing at all to show: the sentence alone says it.
    public var isEmpty: Bool { sections.isEmpty }
}

/// A source the overview could not read (`docs/hub-api.md` §4): it reports errors and has no
/// usable data, never refreshed or stale with no row left from it. Today shows "Pull requests
/// indisponibles · Réessayer" for it, and renders the other sections as usual. A stale source
/// that still lists rows is not "unavailable": the stale banner and the "as last seen" glyphs
/// say it.
public enum SourceFailure: String, CaseIterable, Hashable, Sendable {
    case github
    case work
    case notes

    public var source: Source {
        switch self {
        case .github: .github
        case .work: .ado
        case .notes: .notes
        }
    }

    /// "Pull requests indisponibles", "PR Azure DevOps indisponibles", "Rappels et handoffs indisponibles".
    public var message: String {
        switch self {
        case .github: TodayText.string("today.failure.github")
        case .work: TodayText.string("today.failure.work")
        case .notes: TodayText.string("today.failure.notes")
        }
    }

    /// Azure DevOps is read by the Windows PC only: the app never asks for it again.
    public var canRetry: Bool { self != .work }

    func applies(to scope: Scope) -> Bool {
        self == .notes || scope != .perso
    }

    func isFailing(in overview: Overview, now: Date) -> Bool {
        guard let freshness = overview.sources[source], freshness.hasErrors else { return false }
        if freshness.refreshedAt == nil { return true }
        return freshness.level(for: source, at: now) == .stale && !hasRows(in: overview)
    }

    private func hasRows(in overview: Overview) -> Bool {
        let items = overview.attention + overview.running + overview.news + overview.sinceYesterday + overview.ready
        switch self {
        case .github: return items.contains { $0.host == .github }
        case .work: return items.contains { $0.host == .ado }
        case .notes:
            return items.contains { [.reminder, .handoff, .task].contains($0.kind) }
                || !overview.today.remindersLater.isEmpty || !overview.today.tasks.isEmpty
        }
    }
}
