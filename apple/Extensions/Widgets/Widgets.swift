import AppIntents
import enum HubCore.HubLanguage
import HubIntents
import SwiftUI
import WidgetKit

// The five widgets of DESIGN §11.3. Views and data live in `HubIntents`, so the snapshot tests
// draw exactly what the Home Screen shows.

// MARK: À traiter

struct AttentionEntry: TimelineEntry {
    let date: Date
    let model: AttentionModel
}

struct AttentionProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> AttentionEntry {
        AttentionEntry(date: .now, model: WidgetSamples.attention())
    }

    func snapshot(for configuration: SpaceWidgetIntent, in context: Context) async -> AttentionEntry {
        if context.isPreview { return AttentionEntry(date: .now, model: WidgetSamples.attention(scope: configuration.space.scope)) }
        return await entry(for: configuration)
    }

    func timeline(for configuration: SpaceWidgetIntent, in context: Context) async -> Timeline<AttentionEntry> {
        let entry = await entry(for: configuration)
        let entries = WidgetSchedule.entries(entry.model, at: entry.date) { AttentionEntry(date: $0, model: $1) }
        return Timeline(entries: entries, policy: .after(WidgetSchedule.next(after: entry.date)))
    }

    private func entry(for configuration: SpaceWidgetIntent) async -> AttentionEntry {
        let model = await WidgetLoader(runtime: .current()).attention(scope: configuration.space.scope)
        return AttentionEntry(date: .now, model: model)
    }
}

struct AttentionWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: HubIntents.Kind.attention, intent: SpaceWidgetIntent.self, provider: AttentionProvider()) { entry in
            AttentionEntryView(entry: entry)
                .environment(\.locale, HubLanguage.locale)
        }
        .configurationDisplayName(WidgetCopy.string("widgets.gallery.attention.name"))
        .description(WidgetCopy.string("widgets.gallery.attention.description"))
        .supportedFamilies(Self.families)
    }

    #if os(iOS)
    static let families: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline]
    #else
    static let families: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge]
    #endif
}

struct AttentionEntryView: View {
    let entry: AttentionEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        AttentionWidgetView(model: entry.model, family: family)
            .lineupWidgetBackground()
    }
}

// MARK: Rappels du jour

struct RemindersEntry: TimelineEntry {
    let date: Date
    let model: RemindersModel
}

struct RemindersProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> RemindersEntry {
        RemindersEntry(date: .now, model: WidgetSamples.reminders())
    }

    func snapshot(for configuration: SpaceWidgetIntent, in context: Context) async -> RemindersEntry {
        if context.isPreview { return RemindersEntry(date: .now, model: WidgetSamples.reminders()) }
        return await entry(for: configuration)
    }

    /// One entry now and one at each reminder time of the day, drawn as of that time
    /// (`RemindersModel.at`): the reminder turns due and moves up without a reload.
    func timeline(for configuration: SpaceWidgetIntent, in context: Context) async -> Timeline<RemindersEntry> {
        let entry = await entry(for: configuration)
        let times = entry.model.rows.filter { !$0.isDue }.compactMap(\.at)
        let entries = WidgetSchedule.entries(entry.model, at: entry.date, moments: times) { RemindersEntry(date: $0, model: $1) }
        return Timeline(entries: entries, policy: .after(WidgetSchedule.next(after: entry.date)))
    }

    private func entry(for configuration: SpaceWidgetIntent) async -> RemindersEntry {
        let model = await WidgetLoader(runtime: .current()).reminders(scope: configuration.space.scope)
        return RemindersEntry(date: .now, model: model)
    }
}

struct RemindersWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: HubIntents.Kind.reminders, intent: SpaceWidgetIntent.self, provider: RemindersProvider()) { entry in
            RemindersEntryView(entry: entry)
                .environment(\.locale, HubLanguage.locale)
        }
        .configurationDisplayName(WidgetCopy.string("widgets.gallery.reminders.name"))
        .description(WidgetCopy.string("widgets.gallery.reminders.description"))
        .supportedFamilies(Self.families)
    }

    #if os(iOS)
    static let families: [WidgetFamily] = [.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline]
    #else
    static let families: [WidgetFamily] = [.systemSmall, .systemMedium]
    #endif
}

struct RemindersEntryView: View {
    let entry: RemindersEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        RemindersWidgetView(model: entry.model, family: family)
            .lineupWidgetBackground()
    }
}

// MARK: Repas

struct MealsEntry: TimelineEntry {
    let date: Date
    let model: MealsModel
}

struct MealsProvider: TimelineProvider {
    func placeholder(in context: Context) -> MealsEntry {
        MealsEntry(date: .now, model: WidgetSamples.meals())
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (MealsEntry) -> Void) {
        if context.isPreview {
            completion(MealsEntry(date: .now, model: WidgetSamples.meals()))
            return
        }
        Task { completion(await Self.entry()) }
    }

    /// The day changes at midnight: a new entry then starts the next day at zero.
    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<MealsEntry>) -> Void) {
        Task {
            let entry = await Self.entry()
            let midnight = Calendar.current.startOfDay(for: entry.date.addingTimeInterval(86_400))
            let entries = WidgetSchedule.entries(entry.model, at: entry.date) { MealsEntry(date: $0, model: $1) }
                .filter { $0.date < midnight }
            completion(Timeline(entries: entries, policy: .after(min(midnight, WidgetSchedule.next(after: entry.date)))))
        }
    }

    private static func entry() async -> MealsEntry {
        MealsEntry(date: .now, model: await WidgetLoader(runtime: .current()).meals())
    }
}

struct MealsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: HubIntents.Kind.meals, provider: MealsProvider()) { entry in
            MealsEntryView(entry: entry)
                .environment(\.locale, HubLanguage.locale)
        }
        .configurationDisplayName(WidgetCopy.string("widgets.gallery.meals.name"))
        .description(WidgetCopy.string("widgets.gallery.meals.description"))
        .supportedFamilies(Self.families)
    }

    #if os(iOS)
    static let families: [WidgetFamily] = [.systemSmall, .systemMedium, .accessoryCircular, .accessoryInline]
    #else
    static let families: [WidgetFamily] = [.systemSmall, .systemMedium]
    #endif
}

struct MealsEntryView: View {
    let entry: MealsEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        MealsWidgetView(model: entry.model, family: family)
            .lineupWidgetBackground()
    }
}

// MARK: Séance

struct WorkoutEntry: TimelineEntry {
    let date: Date
    let model: WorkoutModel
}

struct WorkoutProvider: TimelineProvider {
    func placeholder(in context: Context) -> WorkoutEntry {
        WorkoutEntry(date: .now, model: WidgetSamples.workout())
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (WorkoutEntry) -> Void) {
        if context.isPreview {
            completion(WorkoutEntry(date: .now, model: WidgetSamples.workout()))
            return
        }
        Task { completion(await Self.entry()) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<WorkoutEntry>) -> Void) {
        Task {
            let entry = await Self.entry()
            let entries = WidgetSchedule.entries(entry.model, at: entry.date) { WorkoutEntry(date: $0, model: $1) }
            completion(Timeline(entries: entries, policy: .after(entry.date.addingTimeInterval(3600))))
        }
    }

    private static func entry() async -> WorkoutEntry {
        WorkoutEntry(date: .now, model: await WidgetLoader(runtime: .current()).workout())
    }
}

struct WorkoutWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: HubIntents.Kind.workout, provider: WorkoutProvider()) { entry in
            WorkoutEntryView(entry: entry)
                .environment(\.locale, HubLanguage.locale)
        }
        .configurationDisplayName(WidgetCopy.string("widgets.gallery.workout.name"))
        .description(WidgetCopy.string("widgets.gallery.workout.description"))
        .supportedFamilies([.systemSmall])
    }
}

struct WorkoutEntryView: View {
    let entry: WorkoutEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        WorkoutWidgetView(model: entry.model, family: family)
            .lineupWidgetBackground()
    }
}

// MARK: Assistant

struct AssistantEntry: TimelineEntry {
    let date: Date
    let model: AssistantWidgetModel
}

struct AssistantProvider: TimelineProvider {
    func placeholder(in context: Context) -> AssistantEntry {
        AssistantEntry(date: .now, model: WidgetSamples.assistant())
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (AssistantEntry) -> Void) {
        completion(context.isPreview ? AssistantEntry(date: .now, model: WidgetSamples.assistant()) : Self.entry())
    }

    /// Nothing here ages: the app reloads it when the pairing, the name or the features change.
    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<AssistantEntry>) -> Void) {
        completion(Timeline(entries: [Self.entry()], policy: .never))
    }

    private static func entry() -> AssistantEntry {
        AssistantEntry(date: .now, model: WidgetLoader(runtime: .current()).assistant())
    }
}

struct AssistantWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: HubIntents.Kind.assistant, provider: AssistantProvider()) { entry in
            AssistantEntryView(entry: entry)
                .environment(\.locale, HubLanguage.locale)
        }
        .configurationDisplayName(WidgetCopy.string("widgets.gallery.assistant.name"))
        .description(WidgetCopy.string("widgets.gallery.assistant.description"))
        .supportedFamilies(Self.families)
    }

    #if os(iOS)
    static let families: [WidgetFamily] = [.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular]
    #else
    static let families: [WidgetFamily] = [.systemSmall, .systemMedium]
    #endif
}

struct AssistantEntryView: View {
    let entry: AssistantEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        AssistantWidgetView(model: entry.model, family: family)
            .lineupWidgetBackground()
    }
}
