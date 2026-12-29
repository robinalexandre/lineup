import Foundation
import HubAPI
import HubCore
import HubDesign
import HubStore

/// What a widget can show (DESIGN §11.3, §10).
public enum WidgetAvailability: Sendable, Hashable {
    case ready
    /// "Appaire l'app".
    case unpaired
    /// Nothing cached and the hub out of reach.
    case unavailable
    /// The widget's feature is turned off on the hub (hub-api.md §2.5).
    case turnedOff
}

/// A widget model drawn at a given instant, so a later timeline entry can show what the clock
/// says (a reminder now due, the data time once it is an hour old) without a reload.
public protocol TimedWidgetModel: Sendable {
    var dataTime: Date? { get }
    var now: Date { get set }
    func at(_ date: Date) -> Self
}

extension TimedWidgetModel {
    public func at(_ date: Date) -> Self {
        var copy = self
        copy.now = date
        return copy
    }

    /// When the data time starts to show (DESIGN §11.3), if that is still to come.
    public var staleDate: Date? {
        guard let dataTime else { return nil }
        let date = dataTime.addingTimeInterval(DataTimeStamp.staleAfter + 1)
        return date > now ? date : nil
    }
}

/// One row of a widget, in the grammar of `ItemRow` (DESIGN §4.1).
public struct WidgetItem: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    /// "widgets #412 · CI à réparer".
    public var ref: String?
    public var reason: String
    public var status: ItemStatus
    public var space: Space
    public var at: Date?
    public var isUnread: Bool
    /// A reminder row: the "Fait" checkbox completes it.
    public var reminderID: String?
    public var link: URL

    public init(
        id: String, title: String, ref: String? = nil, reason: String, status: ItemStatus, space: Space,
        at: Date? = nil, isUnread: Bool = false, reminderID: String? = nil, link: URL
    ) {
        self.id = id
        self.title = title
        self.ref = ref
        self.reason = reason
        self.status = status
        self.space = space
        self.at = at
        self.isUnread = isUnread
        self.reminderID = reminderID
        self.link = link
    }

    /// Pro titles are redacted on a locked device (ARCHITECTURE §7).
    public var isPrivate: Bool { space == .pro }
}

/// The next reminder still to come: "prochain rappel 14 h".
public struct UpcomingReminder: Sendable, Hashable {
    public var id: String
    public var title: String
    public var at: Date
    public var space: Space

    public init(id: String, title: String, at: Date, space: Space) {
        self.id = id
        self.title = title
        self.at = at
        self.space = space
    }
}

/// A source line of the large widget: "GitHub · 14:32".
public struct SourceStamp: Sendable, Hashable, Identifiable {
    public var source: Source
    public var at: Date
    public var level: HubCore.FreshnessLevel

    public var id: Source { source }

    public init(source: Source, at: Date, level: HubCore.FreshnessLevel) {
        self.source = source
        self.at = at
        self.level = level
    }
}

/// "À traiter" (DESIGN §11.3) and the Lock Screen accessories built on it.
public struct AttentionModel: TimedWidgetModel, Hashable {
    public var availability: WidgetAvailability
    public var scope: Scope
    public var count: Int
    public var proCount: Int
    public var persoCount: Int
    public var rows: [WidgetItem]
    public var upcoming: UpcomingReminder?
    /// When the hub last confirmed the data; shown when older than an hour.
    public var dataTime: Date?
    public var sources: [SourceStamp]
    /// PRs among "À traiter": "2 PR à traiter".
    public var pullRequestCount: Int
    public var now: Date

    public init(
        availability: WidgetAvailability = .ready, scope: Scope = .all, count: Int = 0, proCount: Int = 0,
        persoCount: Int = 0, rows: [WidgetItem] = [], upcoming: UpcomingReminder? = nil, dataTime: Date? = nil,
        sources: [SourceStamp] = [], pullRequestCount: Int = 0, now: Date = .now
    ) {
        self.availability = availability
        self.scope = scope
        self.count = count
        self.proCount = proCount
        self.persoCount = persoCount
        self.rows = rows
        self.upcoming = upcoming
        self.dataTime = dataTime
        self.sources = sources
        self.pullRequestCount = pullRequestCount
        self.now = now
    }

    /// The most urgent tone among the rows, for the Lock Screen ring.
    public var tone: ItemStatus? { rows.first?.status }
}

/// "Rappels du jour".
public struct RemindersModel: TimedWidgetModel, Hashable {
    public struct Row: Sendable, Hashable, Identifiable {
        public var id: String
        public var title: String
        /// Today's time, when it has one.
        public var at: Date?
        /// Due before today: "En retard".
        public var isOverdue: Bool
        public var isDue: Bool
        public var space: Space
        public var repeats: Bool

        public init(id: String, title: String, at: Date?, isOverdue: Bool, isDue: Bool, space: Space, repeats: Bool) {
            self.id = id
            self.title = title
            self.at = at
            self.isOverdue = isOverdue
            self.isDue = isDue
            self.space = space
            self.repeats = repeats
        }

        public var link: URL { HubLinks.reminder(id) }
    }

    public var availability: WidgetAvailability
    public var scope: Scope
    public var rows: [Row]
    /// After today, for the empty state: "Prochain : demain à 9 h".
    public var next: UpcomingReminder?
    /// A reminder of the day was ticked off: the empty state says "Rien d'autre aujourd'hui."
    /// rather than "Rien à faire aujourd'hui.".
    public var hasCompleted: Bool
    public var dataTime: Date?
    public var now: Date

    public init(
        availability: WidgetAvailability = .ready, scope: Scope = .all, rows: [Row] = [], next: UpcomingReminder? = nil,
        hasCompleted: Bool = false, dataTime: Date? = nil, now: Date = .now
    ) {
        self.availability = availability
        self.scope = scope
        self.rows = Self.sorted(rows)
        self.next = next
        self.hasCompleted = hasCompleted
        self.dataTime = dataTime
        self.now = now
    }

    public var dueCount: Int { rows.filter(\.isDue).count }

    /// The same reminders as seen at `date`: a reminder whose time has come is due and moves up,
    /// so a later timeline entry draws what the clock says without a reload.
    public func at(_ date: Date) -> RemindersModel {
        var copy = self
        copy.now = date
        copy.rows = Self.sorted(rows.map { row in
            var row = row
            if !row.isDue, let at = row.at, at <= date { row.isDue = true }
            return row
        })
        return copy
    }

    /// Due first, overdue first among them, then by time.
    static func sorted(_ rows: [Row]) -> [Row] {
        rows.sorted { lhs, rhs in
            if lhs.isDue != rhs.isDue { return lhs.isDue }
            if lhs.isOverdue != rhs.isOverdue { return lhs.isOverdue }
            return (lhs.at ?? .distantPast) < (rhs.at ?? .distantPast)
        }
    }
}

/// "Repas": the two band gauges of the day.
public struct MealsModel: TimedWidgetModel, Hashable {
    public var availability: WidgetAvailability
    public var day: LocalDay
    public var meals: Int
    public var proteinG: Double
    public var kcal: Double
    /// `nil`: nobody set the target.
    public var proteinBand: TargetBand?
    public var kcalBand: TargetBand?
    public var dataTime: Date?
    public var now: Date

    public init(
        availability: WidgetAvailability = .ready, day: LocalDay, meals: Int = 0, proteinG: Double = 0, kcal: Double = 0,
        proteinBand: TargetBand? = TargetBand(low: 100, high: 125), kcalBand: TargetBand? = TargetBand(low: 2300, high: 2500),
        dataTime: Date? = nil, now: Date = .now
    ) {
        self.availability = availability
        self.day = day
        self.meals = meals
        self.proteinG = proteinG
        self.kcal = kcal
        self.proteinBand = proteinBand
        self.kcalBand = kcalBand
        self.dataTime = dataTime
        self.now = now
    }

    public var protein: Gauge? { proteinBand.map { Gauge(value: proteinG, band: $0) } }
    public var energy: Gauge? { kcalBand.map { Gauge(value: kcal, band: $0) } }
}

/// "Séance": the week and what comes next.
public struct WorkoutModel: TimedWidgetModel, Hashable {
    public enum Next: Sendable, Hashable {
        /// A run left within its 6 hours.
        case resume(guideID: String, session: Int, name: String)
        case start(guideID: String, session: Int, name: String)
        case none
    }

    public var availability: WidgetAvailability
    /// Monday to Sunday: whether a session was logged that day.
    public var week: [Bool]
    /// 0 for Monday.
    public var todayIndex: Int
    public var sessions: Int
    public var programme: String?
    public var next: Next
    /// The older of the programmes' and the week's snapshots.
    public var dataTime: Date?
    public var now: Date

    public init(
        availability: WidgetAvailability = .ready, week: [Bool] = Array(repeating: false, count: 7), todayIndex: Int = 0,
        sessions: Int = 0, programme: String? = nil, next: Next = .none, dataTime: Date? = nil, now: Date = .now
    ) {
        self.availability = availability
        self.week = week
        self.todayIndex = todayIndex
        self.sessions = sessions
        self.programme = programme
        self.next = next
        self.dataTime = dataTime
        self.now = now
    }

    public var link: URL? {
        switch next {
        case .resume(let id, let session, _), .start(let id, let session, _): HubLinks.workout(guideID: id, session: session)
        case .none: nil
        }
    }
}

/// The assistant widget: who to ask. Its buttons only open the app, so it needs nothing from
/// the hub beyond the name the app saved.
public struct AssistantWidgetModel: Sendable, Hashable {
    public var availability: WidgetAvailability
    /// The name set on the hub, nil until the app has read it.
    public var name: String?

    public init(availability: WidgetAvailability = .ready, name: String? = nil) {
        self.availability = availability
        self.name = name
    }

    /// The name above the buttons, as the chat's title writes it.
    public var heading: String { name ?? HubAbout.defaultAssistantName }

    /// The name inside a sentence: "Poser une question à l’assistant" without one.
    public var spokenName: String { name ?? WidgetCopy.string("widgets.assistant.default") }

    /// The letter of the badge, nil without a name.
    public var initial: String? { name?.first.map { String($0).uppercased(with: .hub) } }
}
