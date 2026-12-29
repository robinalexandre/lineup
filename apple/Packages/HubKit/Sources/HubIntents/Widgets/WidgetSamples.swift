import Foundation
import HubCore
import HubDesign

/// The models of the widget gallery's placeholders, drawn redacted by the system.
public enum WidgetSamples {
    public static func attention(scope: Scope = .all, now: Date = .now) -> AttentionModel {
        let rows = [
            WidgetItem(
                id: "sample-1", title: "Fix the statement importer", ref: "widgets", reason: WidgetCopy.reason(.needsYou),
                status: .attention, space: .pro, at: now.addingTimeInterval(-3600), link: HubLinks.today),
            WidgetItem(
                id: "sample-2", title: "Paginate the order history", ref: "shop-api #77", reason: WidgetCopy.reason(.ciRequeue),
                status: .attention, space: .pro, at: now.addingTimeInterval(-7200), link: HubLinks.today),
            WidgetItem(
                id: "sample-3", title: "Prendre les vitamines", reason: WidgetCopy.reason(.due), status: .attention,
                space: .perso, at: now.addingTimeInterval(-600), link: HubLinks.today),
        ]
        return AttentionModel(scope: scope, count: 3, proCount: 2, persoCount: 1, rows: rows, pullRequestCount: 1, now: now)
    }

    public static func reminders(now: Date = .now) -> RemindersModel {
        RemindersModel(
            rows: [
                .init(id: "sample-1", title: "Prendre les vitamines", at: now, isOverdue: false, isDue: true, space: .perso, repeats: true),
                .init(id: "sample-2", title: "Sortir les poubelles", at: now.addingTimeInterval(3 * 3600), isOverdue: false, isDue: false, space: .perso, repeats: false),
            ],
            now: now)
    }

    public static func meals(now: Date = .now) -> MealsModel {
        MealsModel(day: LocalDay(now, in: .current), meals: 2, proteinG: 64, kcal: 1480, now: now)
    }

    public static func workout(now: Date = .now) -> WorkoutModel {
        WorkoutModel(
            week: [true, false, true, false, false, false, false], todayIndex: 3, sessions: 2, programme: "Programme",
            next: .start(guideID: "sample", session: 1, name: "Séance B"), now: now)
    }

    public static func assistant() -> AssistantWidgetModel {
        AssistantWidgetModel(name: AssistantName.given)
    }
}
