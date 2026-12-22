import Foundation

// `GET /overview` (docs/hub-api.md §5): what Today, the widgets and the menu bar need in
// one call.

/// One row of the overview; the full object comes from its resource route.
public struct AttentionItem: Codable, Hashable, Sendable, Identifiable, SpaceScoped {
    public var kind: AttentionKind
    /// The item's id in its resource route (the server's `id`). Two kinds may share one: a
    /// reminder and a handoff can have the same file stem.
    public var itemID: String
    public var space: Space
    public var title: String
    /// `widgets #412`, `widgets · main`, a reminder's group…
    public var ref: String?
    public var reason: AttentionReason
    /// 1 to 6 in "À traiter" (`Severity`), 0 elsewhere.
    public var severity: Int
    public var tone: Tone
    public var host: DevHost?
    public var at: Date?
    public var unread: Bool
    /// The other statuses of the same item, after `reason`: a review request the user also
    /// follows says "Revue demandée · CI en échec" on one row.
    public var also: [AttentionReason]
    /// The repository the item is about, for "Couper les notifications de widgets" (§5).
    public var repo: String?
    /// The computer it waits on (a session's prompt, a run note).
    public var machine: String?
    /// It waits for an answer (a session's prompt, a run that asked, a deployment): no action
    /// dismisses it, only answering it does (hub-api.md §5).
    public var needsAnswer: Bool
    /// What the row says now, sent back by "seen" (§5.1); `nil` from a hub without "Needs you".
    public var version: String?
    /// Opened at this version on one of the user's devices (§5.1); `nil` outside "À traiter" or
    /// from an older hub.
    public var seen: Bool?
    /// Its repository or computer is muted: it pushes nothing but stays here (§5.1).
    public var muted: Bool
    /// A session's prompt: the session it opens.
    public var sessionID: String?
    /// A deployment: its run on GitHub.
    public var url: URL?
    /// Shown, never answered from the app: a terminal session waiting in its terminal (§5.1).
    public var informational: Bool
    /// A terminal session's row: the tool it asks about (`Bash`).
    public var tool: String?

    public init(
        kind: AttentionKind, itemID: String, space: Space, title: String, ref: String? = nil,
        reason: AttentionReason, severity: Int = 0, tone: Tone, host: DevHost? = nil, at: Date? = nil,
        unread: Bool = false, also: [AttentionReason] = [], repo: String? = nil, machine: String? = nil,
        needsAnswer: Bool = false, version: String? = nil, seen: Bool? = nil, muted: Bool = false,
        sessionID: String? = nil, url: URL? = nil, informational: Bool = false, tool: String? = nil
    ) {
        self.informational = informational
        self.tool = tool
        self.kind = kind
        self.itemID = itemID
        self.space = space
        self.title = title
        self.ref = ref
        self.reason = reason
        self.severity = severity
        self.tone = tone
        self.host = host
        self.at = at
        self.unread = unread
        self.also = also
        self.repo = repo
        self.machine = machine
        self.needsAnswer = needsAnswer
        self.version = version
        self.seen = seen
        self.muted = muted
        self.sessionID = sessionID
        self.url = url
    }

    enum CodingKeys: String, CodingKey {
        case kind, space, title, ref, reason, severity, tone, host, at, unread, also
        case repo, machine, version, seen, muted, url, informational, tool
        case itemID = "id"
        case needsAnswer = "needs_answer"
        case sessionID = "session_id"
    }

    /// `kind:id`, unique within a list.
    public var id: String { "\(kind.rawValue):\(itemID)" }
}

extension AttentionItem {
    /// `also` came with the merged review rows: an older hub leaves it out.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(AttentionKind.self, forKey: .kind)
        itemID = try c.decode(String.self, forKey: .itemID)
        space = try c.decode(Space.self, forKey: .space)
        title = try c.decode(String.self, forKey: .title)
        ref = try c.decodeIfPresent(String.self, forKey: .ref)
        reason = try c.decode(AttentionReason.self, forKey: .reason)
        severity = try c.decode(Int.self, forKey: .severity)
        tone = try c.decode(Tone.self, forKey: .tone)
        host = try c.decodeIfPresent(DevHost.self, forKey: .host)
        at = try c.decodeIfPresent(Date.self, forKey: .at)
        unread = try c.decode(Bool.self, forKey: .unread)
        also = try c.decodeIfPresent([AttentionReason].self, forKey: .also) ?? []
        // "Needs you" (hub-api.md §5.1): an older hub sends none of these, and a field of a
        // shape this app does not know is left out rather than failing the overview.
        repo = (try? c.decodeIfPresent(String.self, forKey: .repo)) ?? nil
        machine = (try? c.decodeIfPresent(String.self, forKey: .machine)) ?? nil
        needsAnswer = (try? c.decodeIfPresent(Bool.self, forKey: .needsAnswer)) ?? false
        version = (try? c.decodeIfPresent(String.self, forKey: .version)) ?? nil
        seen = (try? c.decodeIfPresent(Bool.self, forKey: .seen)) ?? nil
        muted = (try? c.decodeIfPresent(Bool.self, forKey: .muted)) ?? false
        sessionID = (try? c.decodeIfPresent(String.self, forKey: .sessionID)) ?? nil
        url = (try? c.decodeIfPresent(URL.self, forKey: .url)) ?? nil
        informational = (try? c.decodeIfPresent(Bool.self, forKey: .informational)) ?? false
        tool = (try? c.decodeIfPresent(String.self, forKey: .tool)) ?? nil
    }

    /// What an older hub sends stays as it came: the "Needs you" fields only when they say
    /// something, so the cache of an older hub's overview reads the same.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(itemID, forKey: .itemID)
        try c.encode(space, forKey: .space)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(ref, forKey: .ref)
        try c.encode(reason, forKey: .reason)
        try c.encode(severity, forKey: .severity)
        try c.encode(tone, forKey: .tone)
        try c.encodeIfPresent(host, forKey: .host)
        try c.encodeIfPresent(at, forKey: .at)
        try c.encode(unread, forKey: .unread)
        try c.encode(also, forKey: .also)
        try c.encodeIfPresent(repo, forKey: .repo)
        try c.encodeIfPresent(machine, forKey: .machine)
        if needsAnswer { try c.encode(needsAnswer, forKey: .needsAnswer) }
        try c.encodeIfPresent(version, forKey: .version)
        try c.encodeIfPresent(seen, forKey: .seen)
        if muted { try c.encode(muted, forKey: .muted) }
        try c.encodeIfPresent(sessionID, forKey: .sessionID)
        try c.encodeIfPresent(url, forKey: .url)
        if informational { try c.encode(informational, forKey: .informational) }
        try c.encodeIfPresent(tool, forKey: .tool)
    }

    /// The unread dot: with "Needs you" on, a row of "À traiter" is unread until it was opened
    /// on one of the user's devices; otherwise the item's own unread changes.
    public func isUnread(readSynced: Bool) -> Bool {
        if readSynced, let seen { return !seen }
        return unread
    }

    /// Every status of the row, `reason` first, each said once: "Revue demandée", "CI en échec".
    public var phrases: [String] {
        var seen = Set<String>()
        return ([reason] + also).compactMap(\.phrase).filter { seen.insert($0).inserted }
    }
}

public struct OverviewCounts: Codable, Hashable, Sendable {
    /// The rows of "À traiter" in the asked scope.
    public var attention: Int
    /// Over both spaces, whatever the scope: the ScopePicker's cross-space dot.
    public var proAttention: Int
    public var persoAttention: Int
    /// The rows of "À traiter" not opened yet on any device, in the asked scope (§5.1); 0 from
    /// an older hub.
    public var unseen: Int
    public var proUnseen: Int
    public var persoUnseen: Int

    public init(
        attention: Int = 0, proAttention: Int = 0, persoAttention: Int = 0, unseen: Int = 0, proUnseen: Int = 0,
        persoUnseen: Int = 0
    ) {
        self.attention = attention
        self.proAttention = proAttention
        self.persoAttention = persoAttention
        self.unseen = unseen
        self.proUnseen = proUnseen
        self.persoUnseen = persoUnseen
    }

    enum CodingKeys: String, CodingKey {
        case attention, unseen
        case proAttention = "pro_attention"
        case persoAttention = "perso_attention"
        case proUnseen = "pro_unseen"
        case persoUnseen = "perso_unseen"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        attention = try c.decode(Int.self, forKey: .attention)
        proAttention = try c.decode(Int.self, forKey: .proAttention)
        persoAttention = try c.decode(Int.self, forKey: .persoAttention)
        unseen = (try? c.decodeIfPresent(Int.self, forKey: .unseen)) ?? 0
        proUnseen = (try? c.decodeIfPresent(Int.self, forKey: .proUnseen)) ?? 0
        persoUnseen = (try? c.decodeIfPresent(Int.self, forKey: .persoUnseen)) ?? 0
    }

    /// The unseen counts only from a hub that sent them (any of them above 0).
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(attention, forKey: .attention)
        try c.encode(proAttention, forKey: .proAttention)
        try c.encode(persoAttention, forKey: .persoAttention)
        if unseen + proUnseen + persoUnseen > 0 {
            try c.encode(unseen, forKey: .unseen)
            try c.encode(proUnseen, forKey: .proUnseen)
            try c.encode(persoUnseen, forKey: .persoUnseen)
        }
    }

    public func attention(in space: Space) -> Int {
        space == .pro ? proAttention : persoAttention
    }

    /// The app icon's count (DESIGN §11.1) in the device's badge scope: with "Needs you"
    /// (`unread`, hub-api.md §5.1) the rows not opened yet on any device, as the hub's pushes
    /// count them; from an older hub every row of "À traiter".
    public func iconBadge(_ scope: BadgeCount, unread: Bool) -> Int {
        let pro = unread ? proUnseen : proAttention
        let perso = unread ? persoUnseen : persoAttention
        return switch scope {
        case .pro: pro
        case .all: pro + perso
        case .none: 0
        }
    }
}

/// A low–high band of a day's target (`[100, 125]` g of protein).
public struct Band: Codable, Hashable, Sendable {
    public var low: Double
    public var high: Double

    public init(low: Double, high: Double) {
        self.low = low
        self.high = high
    }

    public init(from decoder: any Decoder) throws {
        var c = try decoder.unkeyedContainer()
        low = try c.decode(Double.self)
        high = try c.decode(Double.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(low)
        try c.encode(high)
    }
}

public struct MealTargets: Codable, Hashable, Sendable {
    public var proteinG: Band
    public var kcal: Band

    public init(proteinG: Band = Band(low: 100, high: 125), kcal: Band = Band(low: 2300, high: 2500)) {
        self.proteinG = proteinG
        self.kcal = kcal
    }

    enum CodingKeys: String, CodingKey {
        case kcal
        case proteinG = "protein_g"
    }
}

extension MealTargets {
    /// The band to draw: `nil` for a target nobody set.
    func shown(_ name: String, _ band: KeyPath<MealTargets, Band>, set: [String]?) -> Band? {
        set?.contains(name) ?? true ? self[keyPath: band] : nil
    }
}

/// The meal line of Today: "2 repas · 64 g prot".
public struct MealsToday: Codable, Hashable, Sendable {
    public var date: LocalDay
    public var meals: Int
    public var proteinG: Double
    public var kcal: Double
    public var targets: MealTargets
    /// As `MealsDay.targetsSet`.
    public var targetsSet: [String]?

    public init(
        date: LocalDay, meals: Int = 0, proteinG: Double = 0, kcal: Double = 0, targets: MealTargets = MealTargets(),
        targetsSet: [String]? = nil
    ) {
        self.date = date
        self.meals = meals
        self.proteinG = proteinG
        self.kcal = kcal
        self.targets = targets
        self.targetsSet = targetsSet
    }

    enum CodingKeys: String, CodingKey {
        case date, meals, kcal, targets
        case targetsSet = "targets_set"
        case proteinG = "protein_g"
    }
}

/// "Dernière séance : mardi · Séance A".
public struct LastWorkout: Codable, Hashable, Sendable {
    public var logID: String?
    public var day: LocalDay?
    public var guideTitle: String
    public var session: String

    public init(logID: String? = nil, day: LocalDay? = nil, guideTitle: String = "", session: String = "") {
        self.logID = logID
        self.day = day
        self.guideTitle = guideTitle
        self.session = session
    }

    enum CodingKeys: String, CodingKey {
        case day, session
        case logID = "log_id"
        case guideTitle = "guide_title"
    }
}

extension LastWorkout {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        logID = try c.decodeIfPresent(String.self, forKey: .logID)
        day = try c.decodeIfPresent(String.self, forKey: .day).flatMap { LocalDay($0) }
        guideTitle = try c.text(.guideTitle)
        session = try c.text(.session)
    }
}

public struct TodayBlock: Codable, Hashable, Sendable {
    /// Reminders due later today, with their time.
    public var remindersLater: [Reminder]
    /// Tasks the assistants run today, by time.
    public var tasks: [AssistantTask]
    /// `nil` in Pro scope or without a food journal.
    public var meals: MealsToday?
    public var lastWorkout: LastWorkout?
    /// The planned sessions; `nil` in Pro scope, without guides, or on an older server.
    public var workoutSchedule: WorkoutSchedule?
    /// Whether the server sent `workout_schedule` at all (even `null`): an older server does
    /// not plan sessions, and the hero keeps offering the next one.
    public var plansSessions: Bool

    public init(
        remindersLater: [Reminder] = [], tasks: [AssistantTask] = [], meals: MealsToday? = nil,
        lastWorkout: LastWorkout? = nil, workoutSchedule: WorkoutSchedule? = nil, plansSessions: Bool = false
    ) {
        self.remindersLater = remindersLater
        self.tasks = tasks
        self.meals = meals
        self.lastWorkout = lastWorkout
        self.workoutSchedule = workoutSchedule
        self.plansSessions = plansSessions || workoutSchedule != nil
    }

    enum CodingKeys: String, CodingKey {
        case tasks, meals
        case remindersLater = "reminders_later"
        case lastWorkout = "last_workout"
        case workoutSchedule = "workout_schedule"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        remindersLater = try c.decode([Reminder].self, forKey: .remindersLater)
        tasks = try c.decode([AssistantTask].self, forKey: .tasks)
        meals = try c.decodeIfPresent(MealsToday.self, forKey: .meals)
        lastWorkout = try c.decodeIfPresent(LastWorkout.self, forKey: .lastWorkout)
        plansSessions = c.contains(.workoutSchedule)
        workoutSchedule = (try? c.decodeIfPresent(WorkoutSchedule.self, forKey: .workoutSchedule)) ?? nil
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(remindersLater, forKey: .remindersLater)
        try c.encode(tasks, forKey: .tasks)
        try c.encodeIfPresent(meals, forKey: .meals)
        try c.encodeIfPresent(lastWorkout, forKey: .lastWorkout)
        if plansSessions {
            try c.encode(workoutSchedule, forKey: .workoutSchedule)
        }
    }

    /// When the hero may offer the next session (`SessionGate`).
    public var sessionGate: SessionGate {
        plansSessions ? .scheduled(workoutSchedule?.window) : .always
    }
}

public struct Overview: Codable, Hashable, Sendable {
    public var space: Scope
    public var generatedAt: Date
    public var counts: OverviewCounts
    /// "À traiter", by severity then oldest first.
    public var attention: [AttentionItem]
    /// "En cours": running pipelines and handoffs, newest first.
    public var running: [AttentionItem]
    /// "Nouveautés": changes that need no action.
    public var news: [AttentionItem]
    /// "Depuis hier": PRs merged or closed since yesterday.
    public var sinceYesterday: [AttentionItem]
    /// "Prêt": PRs ready to merge.
    public var ready: [AttentionItem]
    public var today: TodayBlock
    /// "Reprendre": the latest interactive sessions (Pro and Tout).
    public var recentSessions: [SessionSummary]
    public var sources: Sources

    public init(
        space: Scope = .all, generatedAt: Date = HubClock.now, counts: OverviewCounts = OverviewCounts(),
        attention: [AttentionItem] = [], running: [AttentionItem] = [], news: [AttentionItem] = [],
        sinceYesterday: [AttentionItem] = [], ready: [AttentionItem] = [], today: TodayBlock = TodayBlock(),
        recentSessions: [SessionSummary] = [], sources: Sources = Sources()
    ) {
        self.space = space
        self.generatedAt = generatedAt
        self.counts = counts
        self.attention = attention
        self.running = running
        self.news = news
        self.sinceYesterday = sinceYesterday
        self.ready = ready
        self.today = today
        self.recentSessions = recentSessions
        self.sources = sources
    }

    enum CodingKeys: String, CodingKey {
        case space, counts, attention, running, news, ready, today, sources
        case generatedAt = "generated_at"
        case sinceYesterday = "since_yesterday"
        case recentSessions = "recent_sessions"
    }

    /// Nothing waits: "Rien ne t'attend."
    public var isClear: Bool { attention.isEmpty }
}
