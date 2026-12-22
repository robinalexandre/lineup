import Foundation
import HubCore

/// What the day screen draws, from the server's day and what this device has not sent yet:
/// the cards in time order, the totals the gauges show, the days before for the strip and the
/// rows. A pure value, so it is tested without a view.
struct MealsDayContent {
    enum Delivery: Hashable {
        case synced
        /// The edit uploads: a ring on the photo.
        case saving
        /// "En attente d'envoi".
        case queued
    }

    enum Card: Identifiable {
        case meal(Meal, estimate: EstimateState, delivery: Delivery)
        case pending(MealsStore.PendingMeal)

        var id: String {
            switch self {
            case .meal(let meal, _, _): meal.id
            case .pending(let pending): "pending-\(pending.id)"
            }
        }

        var time: String {
            switch self {
            case .meal(let meal, _, _): meal.time
            case .pending(let pending): pending.input.time.description
            }
        }
    }

    struct StripDay: Identifiable, Hashable {
        var date: LocalDay
        var proteinG: Double
        var meals: Int
        var id: LocalDay { date }
    }

    let date: LocalDay
    let cards: [Card]
    let totals: MealTotals
    /// The totals with the meals still on their way counted in `meals`.
    let shownTotals: MealTotals
    /// `nil` when nobody set the target.
    let proteinTarget: TargetBand?
    let energyTarget: TargetBand?
    /// Days before `date` that have meals, newest first (at most 30).
    let previous: [MealDaySummary]
    /// The seven days that end on `date`, oldest first; a day without meals is zero.
    let strip: [StripDay]
    /// Every day with meals the server knows of, for the calendar's dots.
    let daysWithMeals: Set<LocalDay>
    /// The assistant's word on the day; `.none` while the day shows no meal of the server's.
    let advice: AdviceState
    /// No meal is being estimated, so asking for an advice can start one at once.
    let canAskAdvice: Bool

    /// `knownDaysWithMeals` adds what other loaded days know: this day's own list stops at its date.
    init(
        day: MealsDay, pending: [MealsStore.PendingMeal] = [], hidden: Set<String> = [],
        saving: Set<String> = [], queued: Set<String> = [], knownDaysWithMeals: Set<LocalDay> = []
    ) {
        date = day.date
        proteinTarget = day.proteinTarget.map(TargetBand.init)
        energyTarget = day.kcalTarget.map(TargetBand.init)
        let visible = day.meals.filter { !hidden.contains($0.id) }
        var cards: [Card] = visible.map { meal in
            let delivery: Delivery = queued.contains(meal.id) ? .queued : saving.contains(meal.id) ? .saving : .synced
            return .meal(meal, estimate: day.estimateState(of: meal), delivery: delivery)
        }
        cards += pending.filter { $0.input.date == day.date }.map(Card.pending)
        self.cards = cards.sorted { $0.time < $1.time }

        if hidden.isDisjoint(with: day.meals.map(\.id)) {
            totals = day.totals
        } else {
            totals = MealsDay(date: day.date, meals: visible).withTotals().totals
        }
        let pendingCount = cards.count - visible.count
        var shown = totals
        shown.meals += pendingCount
        shownTotals = shown

        let summaries = Dictionary(day.days.map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
        previous = day.days.filter { $0.date < day.date }.sorted { $0.date > $1.date }
        strip = (0..<7).reversed().map { back in
            let date = day.date.adding(days: -back)
            if date == day.date { return StripDay(date: date, proteinG: shown.proteinG, meals: shown.meals) }
            let summary = summaries[date]
            return StripDay(date: date, proteinG: summary?.proteinG ?? 0, meals: summary?.meals ?? 0)
        }
        var known = Set(day.days.filter { $0.meals > 0 }.map(\.date)).union(knownDaysWithMeals)
        if shown.meals > 0 { known.insert(day.date) } else { known.remove(day.date) }
        daysWithMeals = known
        advice = visible.isEmpty ? .none : day.adviceState
        canAskAdvice = !visible.isEmpty && day.estimating.isEmpty
    }

    var isEmpty: Bool { cards.isEmpty }

    /// Meals whose figures are the person's own, not the assistant's.
    var correctedCount: Int {
        cards.reduce(0) { count, card in
            if case .meal(let meal, _, _) = card, meal.estimate?.by == .user { return count + 1 }
            return count
        }
    }

    var proteinGauge: Gauge? { proteinTarget.map { Gauge(value: shownTotals.proteinG, band: $0) } }
    var energyGauge: Gauge? { energyTarget.map { Gauge(value: shownTotals.kcal, band: $0) } }

    func proteinGauge(for summary: MealDaySummary) -> Gauge? {
        proteinTarget.map { Gauge(value: summary.proteinG, band: $0) }
    }

    func energyGauge(for summary: MealDaySummary) -> Gauge? {
        energyTarget.map { Gauge(value: summary.kcal, band: $0) }
    }
}

extension TargetBand {
    init(_ band: Band) {
        self.init(low: band.low, high: band.high)
    }
}
