import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Santé, a row of the Perso hub (DESIGN §7.1): today against the person's own targets, then
/// the places about their body. The Mac lists the same places in its sidebar.
struct HealthScreen: View {
    @Environment(AppModel.self) private var model
    @State private var activity: ActivityPage?

    var body: some View {
        List {
            if let meals {
                Section {
                    HealthTodayCard(meals: meals, day: today, setsTargets: model.capabilities.servesHealthProfile)
                }
            }
            Section {
                ForEach(places, id: \.self) { place in
                    HubRow(place: place, hub: .perso, summary: model.summary(of: place))
                }
            }
        }
        .listStyle(.insetGrouped)
        .persoWash(true)
        .navigationTitle(Place.health.title)
        .refreshable {
            await model.userRefresh(.perso)
            await loadActivity()
        }
        .task { await model.refreshHub(.perso, ifOlderThan: AppModel.freshFor) }
        .task { await loadActivity() }
    }

    private var places: [Place] {
        Place.healthPlaces.filter { !model.summary(of: $0).isHidden }
    }

    private var meals: MealsToday? {
        model.capabilities.offers(HubFeature.meals) ? model.bothSpaces.value?.today.meals : nil
    }

    private var today: ActivityDay? {
        activity.flatMap { page in page.week.days.first { $0.date == page.week.today } }
    }

    /// The day's steps are an extra: a failure leaves the card without them.
    private func loadActivity() async {
        guard model.capabilities.offers(HubFeature.goals) else { return }
        activity = (try? await model.repository.client.send(Routes.Goals.activity())) ?? activity
    }
}

private struct HealthTodayCard: View {
    let meals: MealsToday
    let day: ActivityDay?
    let setsTargets: Bool
    @Environment(Router.self) private var router

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            line(HealthProfileCopy.string("health.calories"), HealthProfileCopy.kcal(meals.kcal), meals.kcalGauge)
            line(HealthProfileCopy.string("health.protein"), HealthProfileCopy.grams(meals.proteinG), meals.proteinGauge)
            if let steps = day?.steps {
                line(HealthProfileCopy.string("health.steps"), HealthProfileCopy.number(steps), nil)
            }
            if setsTargets, meals.kcalGauge == nil || meals.proteinGauge == nil {
                Button(HealthProfileCopy.string("health.targets.set")) { router.open(.health(.profile)) }
                    .font(.hub.rowContext.weight(.semibold))
                    .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, Spacing.xs)
    }

    private func line(_ title: String, _ value: String, _ gauge: HubCore.Gauge?) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            LabeledContent(title) {
                Text(value).font(.hub.rowTitle.monospacedDigit().weight(.semibold)).foregroundStyle(.primary)
            }
            if let gauge {
                BandGauge(gauge, style: .mini)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([value, gauge?.state.label].compactMap { $0 }.joined(separator: ", "))
    }
}

#Preview {
    NavigationStack { HealthScreen() }
        .previewEnvironment()
}
