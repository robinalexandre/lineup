import AppIntents
import HubDesign
import HubIntents
import SwiftUI
import WidgetKit

/// The widget extension (DESIGN §11.2, §11.3): the five widgets with their Lock Screen
/// accessories, the controls, and on iOS the two Live Activities of A20.
@main
struct LineupWidgets: WidgetBundle {
    var body: some Widget {
        AttentionWidget()
        RemindersWidget()
        MealsWidget()
        WorkoutWidget()
        AssistantWidget()
        MealPhotoControl()
        NewReminderControl()
        ResumeWorkoutControl()
        TimerControl()
        TalkControl()
        #if os(iOS)
            WorkoutActivity()
            TimersActivity()
        #endif
    }
}

/// Brings the intents of `HubIntents` into the extension, for the widgets' buttons and controls.
struct LineupWidgetIntents: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [HubIntentsPackage.self] }
}

extension View {
    /// The elevated system background of a widget; tinted and clear Home Screens replace it.
    func lineupWidgetBackground() -> some View {
        containerBackground(for: .widget) { WidgetTileBackground() }
    }
}

/// Widgets reload every 15 minutes, and at once after a write from an intent or the app.
enum WidgetSchedule {
    static func next(after date: Date) -> Date {
        date.addingTimeInterval(15 * 60)
    }

    /// The entry now, one at each of `moments`, and one when the data turns an hour old, each
    /// drawn as the clock will then read, so a skipped reload still shows the data time.
    static func entries<Model: TimedWidgetModel, Entry>(
        _ model: Model, at date: Date, moments: [Date] = [], make: (Date, Model) -> Entry
    ) -> [Entry] {
        var later = Set(moments.filter { $0 > date })
        if let stale = model.staleDate, stale > date { later.insert(stale) }
        return [make(date, model)] + later.sorted().map { make($0, model.at($0)) }
    }
}
