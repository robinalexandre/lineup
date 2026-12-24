import HubCore
import HubDesign
import SwiftUI

/// One overview row in the grammar of DESIGN §4.1: status glyph, title, "ref · what it waits
/// for", age, the space marker in Tout, an Azure DevOps capsule.
struct TodayItemRow: View {
    let item: AttentionItem
    let showsSpace: Bool
    /// Azure DevOps data past its threshold: drawn "as last seen" (DESIGN §4.2).
    var asLastSeen = false
    var density: RowDensity = .regular
    /// The hub shares what was opened (hub-api.md §5.1): the dot is "not opened yet", on any
    /// device, instead of "something new on the item".
    var readSynced = false
    /// "Marquer comme traité", as a button at the row's end on the Mac (hub-api.md §5.1); iOS has
    /// it as a swipe and in the context menu.
    var handle: (title: String, perform: @MainActor () -> Void)?

    private var isUnread: Bool { item.isUnread(readSynced: readSynced) }

    var body: some View {
        #if os(macOS)
        HStack(spacing: Spacing.s) {
            row
            if let handle {
                Button(action: handle.perform) {
                    Image(systemName: "archivebox")
                }
                .buttonStyle(.borderless)
                .help(handle.title)
                .accessibilityLabel(Text(handle.title))
            }
        }
        #else
        row
        #endif
    }

    private var row: some View {
        let status = TodayMapping.status(for: item)
        return ItemRow(
            item.title,
            titleLanguage: TodayMapping.titleLanguage(for: item),
            leading: .status(status, asLastSeen: asLastSeen && item.host == .ado),
            context: context(status: status),
            trailing: item.at.map { .age($0) } ?? .none,
            space: showsSpace ? TodayMapping.space(item.space) : nil,
            isUnread: isUnread,
            unreadGender: item.kind.isFeminine ? .feminine : .masculine,
            density: density,
            capsules: item.host == .ado ? [FreshnessSource.work.name] : [],
            accessibilityLabel: spokenLabel(status: status),
            mark: item.muted ? "bell.slash" : nil
        )
        .wrappingContext(item.answersInTerminal)
    }

    /// What it is, then what it waits for, then where, so a long place is what gets cut. A pull
    /// request's short number says what it is.
    private func context(status: ItemStatus) -> [ItemRow<EmptyView>.Part] {
        let states = item.phrases.map { item.tone == .quiet ? ItemRow<EmptyView>.Part.text($0) : .status($0, status) }
        // Never answered from the app (hub-api.md §5.1): where it is, which its ref repeats.
        if item.answersInTerminal { return kindPart + states + [.text(item.answerThere)] }
        guard let ref = item.ref, !ref.isEmpty else { return kindPart + states }
        switch item.kind {
        case .pr, .review, .build, .issue: return [.ref(ref)] + states
        default: return kindPart + states + (ref == item.title ? [] : [.text(ref)])
        }
    }

    private var kindPart: [ItemRow<EmptyView>.Part] {
        let word: String? = switch item.kind {
        case .handoff: TodayCopy.string("today.row.kind.handoff")
        case .prompt, .terminal: TodayCopy.string("today.row.kind.session")
        case .reminder: TodayCopy.string("today.row.kind.reminder")
        case .task: TodayCopy.string("today.row.kind.task")
        case .deployment: TodayCopy.string("today.row.kind.deployment")
        case .channel: TodayCopy.string("today.row.kind.channel")
        case .tool: TodayCopy.string("today.row.kind.tool")
        case .pr, .review, .build, .issue, .unknown: nil
        }
        return word.map { [.text($0)] } ?? []
    }

    /// "À traiter, pull request, fix(deps): bump foo, widgets #412, CI à réparer, il y a 2 heures, non lue".
    private func spokenLabel(status: ItemStatus) -> String {
        var parts = [status.word, item.kind.noun, item.title]
        if let ref = item.ref, !ref.isEmpty { parts.append(ref) }
        parts += item.phrases
        if item.answersInTerminal { parts.append(item.answerThere) }
        if let at = item.at { parts.append(RelativeAge().spoken(at)) }
        if item.host == .ado { parts.append(FreshnessSource.work.name) }
        if showsSpace { parts.append(TodayMapping.space(item.space).name) }
        if isUnread { parts.append(CommonCopy.unread(item.kind.isFeminine ? .feminine : .masculine)) }
        if item.muted { parts.append(TodayCopy.string("today.row.muted")) }
        return parts.joined(separator: ", ")
    }
}

/// A pipeline or a handoff running on a computer, in "En cours": one compact line with the
/// time elapsed since it started, counting live (DESIGN §5).
struct TodayRunningRow: View {
    let item: AttentionItem
    let showsSpace: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var slot: CGFloat = TodayMetrics.symbolSlot

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            StatusGlyph(.running)
                .frame(width: slot)
            if typeSize.isAccessibilitySize {
                // Stacked (DESIGN §4.1): the title gets the full width, the meta goes under it.
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    line
                        .lineLimit(4)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                    meta
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                line
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: Spacing.xs)
                meta
            }
        }
        // The list's own row insets and minimum height (44 pt on iPhone) make the touch target.
        .frame(maxWidth: .infinity, minHeight: TodayMetrics.runningRowContent, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spokenLabel))
        .accessibilityAddTraits(.isButton)
    }

    private var meta: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            if showsSpace { SpaceMarker(TodayMapping.space(item.space)) }
            if let start = item.at {
                // The system timer counts against the wall clock; shifting the start by the
                // pinned clock's offset keeps a pinned HubClock (captures, tests) consistent.
                let shifted = start.addingTimeInterval(Date.now.timeIntervalSince(HubClock.now))
                Text(timerInterval: min(shifted, .now)...Date.distantFuture, countsDown: false)
                    .font(.hub.meta)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .contentTransition(.numericText())
            }
        }
    }

    /// "Release 501  widgets" as one line, so a long title truncates the ref with it.
    private var line: Text {
        let title = Text(item.title).font(.hub.rowTitle)
        guard let ref = item.ref, !ref.isEmpty else { return title }
        let refText = Text(ref)
            .font(TodayMapping.isRef(item) ? .hub.ref(.subheadline) : .hub.rowContext)
            .foregroundStyle(Color.hub.rowSecondary)
        return Text("\(title)  \(refText)")
    }

    private var spokenLabel: String {
        var parts = [ItemStatus.running.word, item.kind.noun, item.title]
        if let ref = item.ref, !ref.isEmpty { parts.append(ref) }
        if let at = item.at { parts.append(TodayCopy.string("today.running.since \(RelativeAge().spoken(at))")) }
        if showsSpace { parts.append(TodayMapping.space(item.space).name) }
        return parts.joined(separator: ", ")
    }
}

/// A source that could not be read: one quiet row in its section, with "Réessayer" unless the
/// source is Azure DevOps's (DESIGN §5).
struct TodayFailureRow: View {
    let failure: SourceFailure
    let retry: @MainActor () -> Void
    @ScaledMetric(relativeTo: .body) private var slot: CGFloat = TodayMetrics.symbolSlot

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.m) {
            Image(systemName: "exclamationmark.triangle")
                .font(TodayMetrics.glyphFont)
                .foregroundStyle(Color.hub.rowSecondary)
                .frame(width: slot)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(failure.message)
                    .font(.hub.rowTitle)
                    .foregroundStyle(Color.hub.rowSecondary)
                if !failure.canRetry {
                    Text(CommonCopy.string("freshness.work_note"))
                        .font(.hub.rowContext)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if failure.canRetry {
                Button(CommonCopy.retry, action: retry)
                    .font(TodayMetrics.linkFont)
                    .buttonStyle(.borderless)
                    .tint(Color.hub.tint)
                    #if os(iOS)
                    .hubTouchTarget(width: false)
                    #endif
            }
        }
        .padding(.vertical, TodayMetrics.rowVertical)
        .frame(minHeight: TodayMetrics.rowHeight)
        .accessibilityElement(children: .combine)
    }
}

/// A plain row of the "Aujourd'hui" section: a domain symbol, a line, an optional time.
struct TodayLineRow: View {
    let title: String
    var context: [ItemRow<EmptyView>.Part] = []
    let symbol: String
    let color: Color
    var trailing: String?
    var titleLanguage: Locale.Language?

    var body: some View {
        ItemRow(
            title, titleLanguage: titleLanguage, leading: .symbol(symbol, color), context: context,
            trailing: trailing.map { .text($0) } ?? .none
        )
    }
}

/// "3 repas · 68 g prot" with the protein and energy mini gauges (DESIGN §5). The camera button
/// is `TodayMealsCameraButton`, a sibling of the row's link, so a tap on it never opens the
/// journal. VoiceOver reads the gauges as values and bands (§14).
struct TodayMealsRow: View {
    let meals: MealsToday
    let takePhoto: @MainActor () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var slot: CGFloat = TodayMetrics.symbolSlot

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.m) {
            Image(systemName: "fork.knife")
                .symbolRenderingMode(.hierarchical)
                .font(TodayMetrics.glyphFont)
                .foregroundStyle(Color.hub.domainMeals)
                .frame(width: slot)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(meals.summary)
                    .font(.hub.rowTitle)
                    .contentTransition(.numericText())
                if meals.meals > 0 {
                    gauges
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, TodayMetrics.rowVertical)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Self.spoken(meals)))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text(TodayCopy.string("today.meals.photo"))) { takePhoto() }
        .contextMenu {
            Button(action: takePhoto) {
                Label(TodayCopy.string("today.meals.photo"), systemImage: "camera.fill")
            }
        }
    }

    private var gauges: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.s))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Spacing.l))
        return layout {
            if let protein = meals.proteinGauge { gauge(TodayCopy.string("today.meals.protein"), protein) }
            if let energy = meals.kcalGauge { gauge(TodayCopy.string("today.meals.energy"), energy) }
        }
    }

    private func gauge(_ label: String, _ gauge: HubCore.Gauge) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(label)
                .font(.hub.meta)
                .foregroundStyle(Color.hub.rowSecondary)
            BandGauge(gauge, style: .mini)
                .frame(maxWidth: TodayMetrics.miniGaugeWidth)
        }
        .frame(maxWidth: TodayMetrics.miniGaugeWidth + Spacing.xl, alignment: .leading)
    }

    /// "3 repas. Protéines, 68 grammes, sous la cible de 100 à 125. Énergie, 1 180 kilocalories,
    /// sous la cible de 2 300 à 2 500."
    static func spoken(_ meals: MealsToday) -> String {
        guard meals.meals > 0 else { return meals.summary }
        let grams = Int(meals.proteinG.rounded()), kcal = Int(meals.kcal.rounded())
        let protein = meals.proteinTarget.map {
            TodayCopy.string("today.meals.spoken.protein \(grams) \(band(meals.proteinGauge?.state ?? .under)) \(Int($0.low)) \(Int($0.high))")
        } ?? TodayCopy.string("today.meals.spoken.protein.plain \(grams)")
        let energy = meals.kcalTarget.map {
            TodayCopy.string("today.meals.spoken.energy \(kcal) \(band(meals.kcalGauge?.state ?? .under)) \(Int($0.low)) \(Int($0.high))")
        } ?? TodayCopy.string("today.meals.spoken.energy.plain \(kcal)")
        return TodayCopy.string("today.meals.spoken \(TodayCopy.string("today.meals.count \(meals.meals)")) \(protein) \(energy)")
    }

    private static func band(_ state: HubCore.Gauge.State) -> String {
        switch state {
        case .under: TodayCopy.string("today.meals.band.under")
        case .within: TodayCopy.string("today.meals.band.in")
        case .over: TodayCopy.string("today.meals.band.over")
        }
    }
}

/// The camera disc at the end of the meal line: opens the photo sheet, never the journal.
struct TodayMealsCameraButton: View {
    let takePhoto: @MainActor () -> Void

    var body: some View {
        Button(action: takePhoto) {
            Label(TodayCopy.string("today.meals.photo"), systemImage: "camera.fill")
                .labelStyle(.iconOnly)
                .font(.hub.rowTitle.weight(.semibold))
                .frame(width: TodayMetrics.cameraButton, height: TodayMetrics.cameraButton)
                .background(Color.hub.tint.opacity(TodayMetrics.tintFill), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Color.hub.tint)
        .help(TodayCopy.string("today.meals.photo"))
    }
}

/// "Tout marquer lu" at the end of the header of "Nouveautés" (and in the toolbar of its "Tout
/// voir"), shown only while the section lists a PR, an issue or a run.
struct TodayReadAllButton: View {
    let items: [AttentionItem]
    let actions: TodayActions
    @Environment(AppLock.self) private var lock

    var body: some View {
        // Never what the Pro lock hides.
        let readable = TodayActions.readableNews(lock.isLocked ? items.filter { $0.space != .pro } : items)
        if !readable.isEmpty {
            Button(TodayCopy.string("today.action.read_all")) {
                actions.markAllNewsRead(readable)
            }
            .buttonStyle(.borderless)
            .font(.hub.sectionHeader)
            .textCase(nil)
            .foregroundStyle(Color.hub.tint)
            .hubTouchTarget(width: false)
            .help(TodayCopy.string("today.action.read_all"))
        }
    }
}

/// The tall row of "En cours" for what runs on this device: the workout, the timers, the
/// cooking stepper, with a live countdown (the Now bar's data, DESIGN §5, §7.9).
struct TodayLiveRow: View {
    let symbol: String
    let color: Color
    let title: String
    let subtitle: String?
    var countdownTo: Date?
    var progress: Double?
    var ringing = false

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.m) {
            ZStack {
                if let progress {
                    TimerRing(progress: progress, ringing: ringing, lineWidth: TodayMetrics.miniRingStroke)
                } else {
                    Circle().fill(color.opacity(TodayMetrics.symbolFill))
                }
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .font(.hub.rowTitleUnread)
                    .foregroundStyle(ringing ? Color.hub.timerAlarm : color)
            }
            .frame(width: TodayMetrics.liveBadge, height: TodayMetrics.liveBadge)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title)
                    .font(.hub.rowTitleUnread)
                    .lineLimit(2)
                if let subtitle {
                    Text(subtitle)
                        .font(.hub.rowContext)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let countdownTo {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(timerInterval: context.date...max(context.date, countdownTo), countsDown: true)
                        .font(.hub.value)
                        .foregroundStyle(ringing ? Color.hub.timerAlarm : .primary)
                        .contentTransition(.numericText(countsDown: true))
                }
            }
        }
        .padding(.vertical, Spacing.m)
        .accessibilityElement(children: .combine)
    }
}

/// "Tout voir (8)" under a section (DESIGN §5); "Moins" once a Mac section is unfolded in place.
struct TodaySeeAllLabel: View {
    let title: String

    init(count: Int) {
        title = CommonCopy.seeAll(count)
    }

    init(title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(TodayMetrics.linkFont)
            .foregroundStyle(Color.hub.tint)
            .frame(maxWidth: .infinity, minHeight: TodayMetrics.compactRowHeight, alignment: .leading)
            .contentShape(.rect)
    }
}

extension View {
    /// On a wide Mac window the times stay near their titles, on one right edge.
    @ViewBuilder
    func todayColumn() -> some View {
        #if os(macOS)
        frame(maxWidth: 860).frame(maxWidth: .infinity, alignment: .leading)
        #else
        self
        #endif
    }
}
