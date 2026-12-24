import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI
#if DEBUG
import HubFixtures
#endif

/// Aujourd'hui (DESIGN §5): the scope, the sentence, then the sections that have something, in
/// a plain list, in the order this device chose ("Réorganiser les sections"); a failing source shows one quiet row and the rest renders as usual. On the
/// unfolded iPhone Duo held in landscape the selected row opens beside the inbox (§19.4); on the
/// Mac the selection drives the detail column.
struct TodayScreen: View {
    @Environment(Router.self) private var router
    /// The selected row, by row id, so two rows that open the same route (the assistant's tasks of the
    /// day) stay distinct in the highlight, the menus and the keys.
    @State private var selectedRow: String?

    #if os(iOS)
    /// The tab's panes, which hold the inbox as their root.
    @Environment(\.paneContext) private var tabPanes
    #endif

    var body: some View {
        #if os(iOS)
        // The inbox opens its rows in the tab's own panes: beside it on the unfolded Duo,
        // pushed otherwise. Never a second pair of panes inside the tab's: two navigation
        // stacks one inside the other fought over their bars and froze the app.
        TodayInbox(selection: $selectedRow)
            .environment(\.paneContext, inboxContext)
        #else
        TodayInbox(selection: $selectedRow)
        #endif
    }

    #if os(iOS)
    /// The tab's context, speaking in the inbox's rows: a row opens its route in the tab's
    /// path and stays highlighted while that route is open beside the inbox.
    private var inboxContext: PaneContext {
        let outer = tabPanes
        let open = (outer.selected?.base as? Route).map { TodayPaneSelection(rowID: selectedRow, route: $0) }
        return PaneContext(isSplit: outer.isSplit, selected: open.map(AnyHashable.init)) { value in
            guard let row = value.base as? TodayPaneSelection else { return }
            selectedRow = row.rowID
            outer.select(row.route)
        }
    }
    #endif
}

/// What the iPhone's detail shows: the route, and the row it was opened from.
struct TodayPaneSelection: Hashable, Sendable {
    var rowID: String?
    var route: Route
}

/// The list itself, inside whatever stack hosts it.
struct TodayInbox: View {
    @Environment(AppModel.self) private var model
    @Environment(OverviewStore.self) private var overview
    @Environment(AppLock.self) private var lock
    @Environment(RemindersStore.self) private var reminders
    @Environment(Router.self) private var router
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.paneContext) private var paneContext
    @State private var saved: LocalSnapshot?
    @State private var showsReady = false
    @State private var writes = 0
    @State private var confirmation: TodayConfirmation?
    @State private var arrangesSections = false
    /// "Tout voir" unfolds its section in the list column on the Mac and beside the detail on
    /// the unfolded Duo, keys and selection included.
    @State private var unfolded: Set<TodaySection> = []
    /// The selected row, by row id (see `TodayScreen`).
    @Binding var selection: String?
    /// A footer chip's capsule: its caption line and its vertical padding.
    @ScaledMetric(relativeTo: .caption) private var footerChipHeight: CGFloat = 24
    #if DEBUG
    @State private var debug = TodayDebug.launch()
    #endif

    var body: some View {
        ScrollViewReader { proxy in
            list
                .listStyle(.plain)
                .animation(HubMotion.adapted(HubMotion.rowClear, reduceMotion: reduceMotion), value: visibleRowIDs)
                .navigationTitle(TodayCopy.title)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .onChange(of: paneContext.isSplit) { _, split in
                    if !split { unfolded = [] }
                }
                // The Mac shell holds the window's scope picker in its toolbar.
                .scopePicker(scopeKind, hiddenAttention: hiddenAttention)
                #endif
                .refreshable { await refreshSources() }
                .task(id: model.scope) { await load() }
                .task { await overview.loadNeedsYouSettings() }
                #if DEBUG
                .task(id: overview.state.value != nil) { await scrollForCapture(proxy) }
                #endif
                .onChange(of: router.detail) { _, route in
                    guard selection.flatMap(self.route(forRow:)) != route else { return }
                    selection = route.flatMap { route in orderedRows.first { $0.route == route }?.id }
                }
                // A row opened (selected on the Mac, tapped on the iPhone) is read on every device.
                .onChange(of: lock.isLocked) { _, locked in
                    guard locked else { return }
                    confirmation = nil
                    selection = nil
                }
                .onChange(of: selection) { _, id in
                    guard let item = id.flatMap(item(forRow:)) else { return }
                    Task { await overview.markSeen(item) }
                }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    let age = overview.state.fetchedAt.map { HubClock.now.timeIntervalSince($0) } ?? .infinity
                    if age > 60 { Task { await overview.refresh(scope: model.scope) } }
                }
                .sensoryFeedback(.impact(weight: .light), trigger: writes)
                .confirmationDialog(
                    TodayActions.confirmationTitle(confirmation), isPresented: confirmationShown, titleVisibility: .visible,
                    presenting: confirmation
                ) { confirmation in
                    actions.confirmationButtons(confirmation)
                }
                .toolbar {
                    // In the bar's overflow menu on the iPhone (DESIGN §5).
                    ToolbarItem(placement: .secondaryAction) {
                        Button(TodayCopy.string("today.sections.reorder"), systemImage: "arrow.up.arrow.down") {
                            arrangesSections = true
                        }
                        .help(TodayCopy.string("today.sections.reorder"))
                    }
                }
                .sheet(isPresented: $arrangesSections) {
                    TodaySectionsSheet(scope: model.scope)
                }
                .menuBarActions(\.sectionActions, SectionActions(newItem: nil, find: nil, refresh: { await refreshSources() }))
                .menuBarActions(\.itemActions, focusedItem.map { actions.itemActions(for: $0) })
        }
    }

    // MARK: List

    @ViewBuilder
    private var list: some View {
        #if os(macOS)
        List(selection: $selection) { rows }
            .itemKeyboard(focused: selection) { id in
                guard let item = item(forRow: id) else { return [] }
                return actions.all(for: item)
            }
            .onChange(of: selection) { _, id in
                let route = id.flatMap(route(forRow:))
                if router.detail != route { router.showDetail(route) }
            }
        #else
        // Tighter than the system's defaults, so "À traiter" starts on the first screen of the
        // cover display (principle 1: two seconds to the answer).
        List { rows }
            .listSectionSpacing(.compact)
            .environment(\.defaultMinListRowHeight, TodayMetrics.compactRowHeight)
            .environment(\.defaultMinListHeaderHeight, Spacing.xxl)
        #endif
    }

    @ViewBuilder
    private var rows: some View {
        // Nothing of a feature turned off on the hub (hub-api.md §2.5).
        let value = overview.state.value?.offered(model.capabilities.offers)
        banners(value)
        if let value {
            content(value)
        } else if let error = overview.state.error {
            errorState(error)
        } else {
            loading
        }
    }

    @ViewBuilder
    private func banners(_ value: Overview?) -> some View {
        let items = bannerViews(value)
        if !items.isEmpty {
            ForEach(items.indices, id: \.self) { index in
                items[index]
                    .listRowSeparator(.hidden)
                    .todayRowInsets(EdgeInsets(top: Spacing.xs, leading: Spacing.screenMargin, bottom: Spacing.xs, trailing: Spacing.screenMargin))
                    .selectionDisabled()
            }
        }
    }

    private func bannerViews(_ value: Overview?) -> [SourceBanner] {
        var banners: [SourceBanner] = []
        let error = overview.state.error
        // The shell shows the unpaired banner over every list, this one included.
        if isUnpaired { return banners }
        guard let value else { return banners }
        let dataFrom = overview.state.fetchedAt ?? value.generatedAt
        if let error {
            if error.isConnectivity {
                banners.append(.offline(dataFrom: dataFrom))
            } else {
                banners.append(.error(TodayMapping.errorCase(error, dataFrom: dataFrom)) { retry() })
            }
        }
        let failing = Set(layout(value).failures.map(\.source))
        let now = HubClock.now
        let stale = TodayMapping.sources(in: model.scope)
            .filter { !failing.contains($0) }
            .compactMap { TodayMapping.freshness($0, in: value.sources) }
            .filter { $0.bannerText(now: now) != nil }
        banners += Self.staleBanners(stale, merged: mergesStaleBanners, now: now, retry: { retry() })
        return banners
    }

    /// Azure DevOps always keeps its own sentence of DESIGN §4.4 ("Le PC n'a pas synchronisé…"): only
    /// the sources the hub reads itself share the merged banner.
    static func staleBanners(
        _ stale: [Freshness], merged: Bool, now: Date, retry: @escaping @MainActor () -> Void
    ) -> [SourceBanner] {
        let work = stale.filter { $0.source == .work }
        let others = stale.filter { $0.source != .work }
        var banners: [SourceBanner] = []
        if merged, others.count > 1 {
            banners.append(mergedStaleBanner(others, retry: retry))
        } else {
            banners += others.compactMap { SourceBanner.stale($0, now: now, retry: retry) }
        }
        banners += work.compactMap { SourceBanner.stale($0, now: now, retry: retry) }
        return banners
    }

    /// One pane of an iPhone (the cover display above all): several stale sources share one
    /// banner, so the sentence stays on the first screen.
    private var mergesStaleBanners: Bool {
        #if os(iOS)
        !paneContext.isSplit
        #else
        false
        #endif
    }

    /// "Données en retard : GitHub, Rappels et handoffs." Each chip of the footer still gives its
    /// own age.
    static func mergedStaleBanner(_ stale: [Freshness], retry: @escaping @MainActor () -> Void) -> SourceBanner {
        let names = stale.map(\.source.name).joined(separator: ", ")
        return SourceBanner(
            TodayCopy.string("today.stale.many \(names)"), symbol: "exclamationmark.triangle.fill", tone: .caution,
            action: SourceBanner.Action(CommonCopy.retry, perform: retry))
    }

    private var isUnpaired: Bool {
        let error = overview.state.error
        guard case .paired = model.pairing else { return true }
        return error == .unauthorized || error == .notPaired
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ value: Overview) -> some View {
        let layout = layout(value)
        TodayHeader(sentence: sentence(value), rounded: model.scope == .perso)
            .listRowSeparator(.hidden)
            .todayRowInsets(headerInsets)
            .selectionDisabled()

        ForEach(layout.sections, id: \.self) { section in
            sectionView(section, value: value, layout: layout)
        }

        footer(value)
    }

    private func sentence(_ value: Overview) -> TodaySentence {
        let now = HubClock.now
        return TodaySentence(
            value, scope: model.scope, checkedAt: overview.state.fetchedAt ?? value.generatedAt,
            upcoming: reminders.nextUpcoming(after: now, in: model.scope), now: now)
    }

    @ViewBuilder
    private func sectionView(_ section: TodayLayout.Section, value: Overview, layout: TodayLayout) -> some View {
        let scope = model.scope
        switch section {
        case .running:
            Section {
                liveRows
                ForEach(value.running.inScope(scope)) { item in
                    link(item.id, TodayMapping.route(for: item)) {
                        TodayRunningRow(item: item, showsSpace: scope == .all)
                    }
                    .itemActions(leading: actions.leading(for: item), trailing: actions.trailing(for: item))
                    .proLockRedacted(space: item.space)
                }
            } header: {
                header("today.section.running")
            }
            .todaySectionSeparatorHidden(edges: .bottom)
        case .hero:
            Section {
                if let choice = heroChoice {
                    PersoHeroCard(choice: choice, open: openDetail)
                        .todayColumn()
                        .listRowSeparator(.hidden)
                        .todayRowInsets(cardInsets)
                        .selectionDisabled()
                }
            }
            .todaySectionSeparatorHidden(edges: .all)
        case .attention:
            Section {
                ForEach(layout.failures, id: \.self) { failure in
                    TodayFailureRow(failure: failure) { retry() }
                        .selectionDisabled()
                        .id(TodayRowID.failure(failure))
                }
                let all = value.attention.inScope(scope)
                ForEach(unfolded.contains(.attention) ? all : layout.attention) { item in itemRow(item, value: value) }
                if layout.attentionTotal > layout.attention.count {
                    seeAll(.attention, count: layout.attentionTotal)
                }
            } header: {
                header("today.section.attention")
            }
        case .news:
            limitedSection(.news, items: value.news.inScope(scope), title: "today.section.news", value: value)
        case .sinceYesterday:
            limitedSection(.sinceYesterday, items: value.sinceYesterday.inScope(scope), title: "today.section.since_yesterday", value: value)
        case .today:
            Section {
                todayRows(value)
            } header: {
                header("today.section.today")
            }
        case .resume:
            Section {
                ForEach(resumeSessions(value), id: \.todayRowID) { session in
                    link(session.todayRowID, .sessions(.transcript(id: session.id, message: nil))) {
                        ItemRow(
                            session.todayTitle,
                            leading: .status(ItemStatus(session.workStatus)),
                            context: sessionContext(session)
                        )
                    }
                    .proLockRedacted(space: .pro)
                }
            } header: {
                header("today.section.resume")
            }
        case .ready:
            Section {
                DisclosureGroup(isExpanded: $showsReady) {
                    ForEach(value.ready.inScope(scope)) { item in itemRow(item, value: value) }
                } label: {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        ForEach(ReadySummary.lines(value.ready.inScope(scope)), id: \.self) { line in
                            Label {
                                Text(line).font(.hub.rowTitle)
                            } icon: {
                                StatusGlyph(.ready)
                            }
                        }
                    }
                    .padding(.vertical, Spacing.xs)
                }
                // No `.selectionDisabled()` here: it would reach the PR rows inside the group.
                .id(TodayRowID.readyAnchor)
            } header: {
                header("today.section.ready")
            }
        }
    }

    private func limitedSection(_ section: TodaySection, items: [AttentionItem], title: String.LocalizationValue, value: Overview) -> some View {
        Section {
            ForEach(shown(items, section: section)) { item in itemRow(item, value: value) }
            if items.count > TodayLayout.attentionLimit {
                seeAll(section, count: items.count)
            }
        } header: {
            if section == .news {
                newsHeader(items)
            } else {
                header(title)
            }
        }
    }

    /// "Nouveautés", with "Tout marquer lu" at its end while a PR, an issue or a run is listed.
    private func newsHeader(_ items: [AttentionItem]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            header("today.section.news")
            Spacer(minLength: 0)
            TodayReadAllButton(items: items, actions: actions)
        }
        .todayColumn()
    }

    private func shown(_ items: [AttentionItem], section: TodaySection) -> [AttentionItem] {
        unfolded.contains(section) ? items : Array(items.prefix(TodayLayout.attentionLimit))
    }

    @ViewBuilder
    private func todayRows(_ value: Overview) -> some View {
        let scope = model.scope
        let today = value.today
        ForEach(today.remindersLater.inScope(scope), id: \.todayRowID) { reminder in
            let item = TodayMapping.item(reminder)
            link(item.id, .reminders(.detail(id: reminder.id))) {
                TodayLineRow(
                    title: reminder.title,
                    context: reminder.group.map { [.text($0)] } ?? [],
                    symbol: "bell", color: .hub.domainReminders,
                    trailing: (reminder.nextMoment ?? reminder.onMoment)?.time.map(Formatters.time)
                )
            }
            .itemActions(leading: actions.leading(for: item), trailing: actions.trailing(for: item))
            .proLockRedacted(space: reminder.space)
        }
        if scope != .pro, let meals = today.meals {
            mealsRow(meals)
        }
        if scope != .pro, let workout = today.lastWorkout {
            link(TodayRowID.workout, .sport(.history(day: workout.day, week: false))) {
                TodayLineRow(
                    title: workout.summary(today: LocalDay.today()),
                    context: workout.guideTitle.isEmpty ? [] : [.text(workout.guideTitle)],
                    symbol: "figure.strengthtraining.traditional", color: .hub.domainSport
                )
            }
        }
        ForEach(today.tasks.inScope(scope), id: \.todayRowID) { task in
            let item = TodayMapping.item(task)
            link(item.id, .tasks(.list)) {
                TodayLineRow(
                    title: task.title,
                    context: [.text(TodayCopy.string("today.task.by \(task.agent.capitalized)"))],
                    symbol: "sparkles", color: .hub.assistantText,
                    trailing: task.nextMoment.flatMap(taskTime)
                )
            }
            .itemActions(leading: actions.leading(for: item), trailing: actions.trailing(for: item))
            .proLockRedacted(space: task.space)
        }
    }

    /// The camera disc sits beside the row's link, not inside its label: a tap on it opens the
    /// photo sheet only.
    @ViewBuilder
    private func mealsRow(_ meals: MealsToday) -> some View {
        let takePhoto: @MainActor () -> Void = { router.open(.meals(.new(day: nil, capture: .photo))) }
        let row = TodayMealsRow(meals: meals, takePhoto: takePhoto)
        #if os(iOS)
        HStack(spacing: Spacing.s) {
            PaneLink(value: TodayPaneSelection(rowID: TodayRowID.meals, route: .meals(.day(nil)))) { row }
                .buttonStyle(.borderless)
            TodayMealsCameraButton(takePhoto: takePhoto)
        }
        .id(TodayRowID.meals)
        #else
        HStack(spacing: Spacing.m) {
            row
            TodayMealsCameraButton(takePhoto: takePhoto)
        }
        .tag(TodayRowID.meals)
        #endif
    }

    /// "18 h 00" for a run of today, "maintenant" for one due within the last few minutes,
    /// nothing for another day.
    private func taskTime(_ moment: LocalMoment) -> String? {
        let now = HubClock.now
        guard moment.day == LocalDay.today(now: now), let time = moment.time, let date = moment.date(in: .current) else {
            return nil
        }
        let late = now.timeIntervalSince(date)
        return late >= 0 && late <= TodayLayout.taskNowWindow ? TodayCopy.string("today.task.now") : Formatters.time(time)
    }

    @ViewBuilder
    private var liveRows: some View {
        if let live = model.workout.live {
            link(TodayRowID.liveWorkout, .runner(.workout(guideID: live.guide.id, session: live.run.session))) {
                TodayLiveRow(
                    symbol: "figure.run", color: .hub.domainSport,
                    title: live.guide.sessions.indices.contains(live.run.session) ? live.guide.sessions[live.run.session].name : live.guide.title,
                    subtitle: TodayCopy.string("hero.step \(live.run.index + 1) \(live.timeline.steps.count)"),
                    countdownTo: live.stepEndsAt
                )
            }
        }
        let board = model.timers.board
        if let timer = liveTimer {
            link(TodayRowID.liveTimer, .timers(.board)) {
                TodayLiveRow(
                    symbol: timer.done ? "bell.fill" : "timer", color: .hub.domainRecipes,
                    title: timer.label,
                    subtitle: board.timers.count > 1 ? TodayCopy.string("hero.timer.others \(board.timers.count - 1)") : nil,
                    countdownTo: timer.done ? nil : timer.end,
                    progress: timer.progress(at: HubClock.now), ringing: timer.done
                )
            }
        }
        if let cooking = savedCooking {
            link(TodayRowID.liveCooking, .recipes(.stepper(guideID: cooking.guideID, step: cooking.step - 1))) {
                TodayLiveRow(
                    symbol: "frying.pan", color: .hub.domainRecipes, title: cooking.title,
                    subtitle: cooking.steps > 0 ? TodayCopy.string("hero.cooking.step \(cooking.step) \(cooking.steps)") : nil
                )
            }
        }
    }

    private func itemRow(_ item: AttentionItem, value: Overview) -> some View {
        link(item.id, TodayMapping.route(for: item)) {
            TodayItemRow(
                item: item, showsSpace: model.scope == .all, asLastSeen: workIsStale(value), readSynced: overview.readsSynced,
                handle: actions.handle(item).map { (actions.handledTitle, $0) })
        }
        .itemActions(leading: actions.leading(for: item), trailing: actions.trailing(for: item))
        .proLockRedacted(space: item.space)
    }

    /// Unfolds in place where the list has a detail beside it (the Mac, the unfolded Duo), so the
    /// rows never show twice; pushes the full section on a single pane.
    @ViewBuilder
    private func seeAll(_ section: TodaySection, count: Int) -> some View {
        #if os(iOS)
        if paneContext.isSplit {
            unfoldButton(section, count: count)
        } else {
            link(TodayRowID.seeAll(section), .today(.section(section))) {
                TodaySeeAllLabel(count: count)
            }
        }
        #else
        unfoldButton(section, count: count)
        #endif
    }

    private func unfoldButton(_ section: TodaySection, count: Int) -> some View {
        Button {
            if unfolded.contains(section) { unfolded.remove(section) } else { unfolded.insert(section) }
        } label: {
            TodaySeeAllLabel(title: unfolded.contains(section) ? TodayCopy.string("today.see_less") : CommonCopy.seeAll(count))
        }
        .buttonStyle(.plain)
        .selectionDisabled()
    }

    private func footer(_ value: Overview) -> some View {
        let chips = TodayMapping.footerChips(TodayMapping.sources(in: model.scope).compactMap { TodayMapping.freshness($0, in: value.sources) })
        return FlowLayout(spacing: Spacing.m, lineSpacing: footerLineSpacing) {
            ForEach(chips, id: \.source) { FreshnessChip($0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Spacing.l)
        .listRowSeparator(.hidden)
        .todayRowInsets(headerInsets)
        .selectionDisabled()
        .id(TodayRowID.footerAnchor)
    }

    /// A chip keeps a 44 pt touch height around a much shorter capsule; when the chips wrap, the
    /// lines overlap by that difference so they read as one group, `Spacing.xs` apart.
    private var footerLineSpacing: CGFloat {
        #if os(iOS)
        Spacing.xs - max(0, HubSize.touchTarget - footerChipHeight)
        #else
        Spacing.xs
        #endif
    }

    // MARK: States

    @ViewBuilder
    private var loading: some View {
        TodayHeaderPlaceholder()
            .listRowSeparator(.hidden)
            .todayRowInsets(headerInsets)
        ForEach(0..<2, id: \.self) { group in
            Section {
                ForEach(0..<(group == 0 ? 4 : 3), id: \.self) { index in
                    SkeletonRow(seed: group * 10 + index)
                }
            } header: {
                Text(TodayCopy.string("today.section.attention"))
                    .hubSectionHeaderStyle()
                    .redacted(reason: .placeholder)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private func errorState(_ error: APIError) -> some View {
        if isUnpaired {
            Text(TodayCopy.string("today.unpaired"))
                .font(.hub.rowContext)
                .foregroundStyle(Color.hub.rowSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .listRowSeparator(.hidden)
                .todayRowInsets(headerInsets)
                .selectionDisabled()
        } else {
            Text(TodayHeader.kicker(HubClock.now))
                .hubKickerStyle()
                .listRowSeparator(.hidden)
                .todayRowInsets(headerInsets)
                .selectionDisabled()
            TodayErrorState(error: error) { retry() }
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets())
                .selectionDisabled()
        }
    }

    // MARK: Pieces

    private func header(_ key: String.LocalizationValue) -> some View {
        Text(TodayCopy.string(key))
            .hubSectionHeaderStyle()
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func link(_ id: String, _ route: Route?, @ViewBuilder label: () -> some View) -> some View {
        #if os(iOS)
        if let route {
            // The row has its own padding; the list's on top of it cost a row per screen.
            PaneLink(value: TodayPaneSelection(rowID: id, route: route), label: label)
                .listRowInsets(.vertical, 0)
                .id(id)
        } else {
            label().id(id)
        }
        #else
        // The plain id: a row tagged `Optional(id)` is not selectable in a `String?` selection.
        label().todayColumn().tag(id)
        #endif
    }

    /// "widgets · il y a 2 h · mac" (DESIGN §5).
    private func sessionContext(_ session: SessionSummary) -> [ItemRow<EmptyView>.Part] {
        var parts: [ItemRow<EmptyView>.Part] = []
        if let repo = session.repo { parts.append(.ref(repo)) }
        if let last = session.lastAt {
            parts.append(.text(TodayCopy.string("today.session.when \(RelativeAge().ago(last)) \(session.machine)")))
        } else {
            parts.append(.text(session.machine))
        }
        return parts
    }

    private func resumeSessions(_ value: Overview) -> [SessionSummary] {
        Array(value.recentSessions.inScope(model.scope).prefix(TodayLayout.resumeLimit))
    }

    private var headerInsets: EdgeInsets {
        EdgeInsets(top: Spacing.s, leading: Spacing.screenMargin, bottom: Spacing.xs, trailing: Spacing.screenMargin)
    }

    private var cardInsets: EdgeInsets {
        EdgeInsets(top: Spacing.xs, leading: Spacing.screenMargin, bottom: Spacing.m, trailing: Spacing.screenMargin)
    }

    private var actions: TodayActions {
        TodayActions(
            router: router, overview: overview, toasts: toasts, isProLocked: { lock.isLocked }, open: openDetail,
            repeats: { item in reminders.todayRepeats(item, in: overview.state.value) },
            reminderTime: { item in reminders.todayTime(item, in: overview.state.value) },
            confirm: { confirmation = $0 },
            willClear: { item in moveSelection(awayFrom: [item]) },
            willClearAll: { items in moveSelection(awayFrom: items) },
            onWrite: { writes += 1 })
    }

    private var resolver: PersoHeroResolver {
        PersoHeroResolver(model: model, saved: saved, leavesLiveToRunning: true)
    }

    private var heroChoice: PersoHeroChoice? {
        resolver.choice().flatMap { choice in choice.feature.map(model.capabilities.offers) == false ? nil : choice }
    }

    private var savedCooking: PersoHeroChoice.SavedCooking? {
        model.scope == .pro || !model.capabilities.offers(HubFeature.guides) ? nil : resolver.cooking
    }

    /// The timer "En cours" shows: one that rings, else the most urgent. The list and the
    /// selection order read this one condition.
    private var liveTimer: KitchenTimer? {
        let board = model.timers.board
        return board.ringing.first ?? board.mostUrgent(at: HubClock.now)
    }

    private func layout(_ value: Overview) -> TodayLayout {
        let local = model.workout.live != nil || liveTimer != nil || savedCooking != nil
        return TodayLayout(
            overview: value, scope: model.scope, now: HubClock.now, hasLocalActivity: local, hasHero: heroChoice != nil,
            order: model.settings.device.todaySections)
    }

    private func workIsStale(_ value: Overview) -> Bool {
        TodayMapping.freshness(.ado, in: value.sources)?.level(now: HubClock.now) == .stale
    }

    // MARK: Rows, in the order they show

    /// Every row a selection can land on, top to bottom, as the list draws them.
    private var orderedRows: [TodayRow] {
        guard let value = overview.state.value?.offered(model.capabilities.offers) else { return [] }
        let scope = model.scope
        let layout = layout(value)
        var rows: [TodayRow] = []
        for section in layout.sections {
            switch section {
            case .running:
                if let live = model.workout.live {
                    rows.append(TodayRow(id: TodayRowID.liveWorkout, route: .runner(.workout(guideID: live.guide.id, session: live.run.session))))
                }
                if liveTimer != nil { rows.append(TodayRow(id: TodayRowID.liveTimer, route: .timers(.board))) }
                if let cooking = savedCooking {
                    rows.append(TodayRow(id: TodayRowID.liveCooking, route: .recipes(.stepper(guideID: cooking.guideID, step: cooking.step - 1))))
                }
                rows += value.running.inScope(scope).map(TodayRow.init)
            case .hero:
                break
            case .attention:
                let all = value.attention.inScope(scope)
                rows += (unfolded.contains(.attention) ? all : layout.attention).map(TodayRow.init)
            case .news:
                rows += shown(value.news.inScope(scope), section: .news).map(TodayRow.init)
            case .sinceYesterday:
                rows += shown(value.sinceYesterday.inScope(scope), section: .sinceYesterday).map(TodayRow.init)
            case .today:
                rows += value.today.remindersLater.inScope(scope).map { TodayRow(TodayMapping.item($0)) }
                if scope != .pro, value.today.meals != nil { rows.append(TodayRow(id: TodayRowID.meals, route: .meals(.day(nil)))) }
                if scope != .pro, let workout = value.today.lastWorkout {
                    rows.append(TodayRow(id: TodayRowID.workout, route: .sport(.history(day: workout.day, week: false))))
                }
                rows += value.today.tasks.inScope(scope).map { TodayRow(TodayMapping.item($0)) }
            case .resume:
                rows += resumeSessions(value).map { TodayRow(id: $0.todayRowID, route: .sessions(.transcript(id: $0.id, message: nil))) }
            case .ready:
                if showsReady { rows += value.ready.inScope(scope).map(TodayRow.init) }
            }
        }
        return rows
    }

    private var visibleRowIDs: [String] { orderedRows.map(\.id) }

    private func route(forRow id: String) -> Route? {
        orderedRows.first { $0.id == id }?.route
    }

    private func item(forRow id: String) -> AttentionItem? {
        orderedRows.first { $0.id == id }?.item
    }

    private var focusedItem: AttentionItem? {
        selection.flatMap(item(forRow:))
    }

    /// Before a selected row leaves, the selection moves to the next row that stays (the previous
    /// one at the end), so the inbox keeps being cleared from the keyboard. On a single iPhone
    /// pane the detail is pushed over the list and stays.
    private func moveSelection(awayFrom items: [AttentionItem]) {
        #if os(iOS)
        guard paneContext.isSplit else { return }
        #endif
        let leaving = Set(items.map(\.id))
        guard let selected = selection, leaving.contains(selected) else { return }
        let rows = orderedRows
        guard let index = rows.firstIndex(where: { $0.id == selected }) else { return }
        let neighbour = rows[(index + 1)...].first { !leaving.contains($0.id) }
            ?? rows[..<index].last { !leaving.contains($0.id) }
        selection = neighbour?.id
        #if os(iOS)
        if let neighbour, let route = neighbour.route {
            paneContext.select(TodayPaneSelection(rowID: neighbour.id, route: route))
        }
        #else
        router.showDetail(neighbour?.route)
        #endif
    }

    /// A pushed route fills the detail (beside the inbox, or pushed on its stack); sheets and
    /// covers go through the router.
    private func openDetail(_ route: Route) {
        guard route.presentation == .push else {
            router.open(route)
            return
        }
        #if os(iOS)
        paneContext.select(TodayPaneSelection(rowID: selection, route: route))
        #else
        router.showDetail(route)
        #endif
    }

    private var scopeKind: Binding<ScopeKind> {
        Binding {
            TodayMapping.scopeKind(model.scope)
        } set: { kind in
            model.scope = TodayMapping.scope(kind)
        }
    }

    private var hiddenAttention: [SpaceKind: Int] {
        guard let counts = overview.state.value?.counts else { return [:] }
        return [.pro: counts.proAttention, .perso: counts.persoAttention]
    }

    // MARK: Dialogs

    private var confirmationShown: Binding<Bool> {
        Binding { confirmation != nil } set: { if !$0 { confirmation = nil } }
    }

    // MARK: Loading

    private func load() async {
        #if DEBUG
        if let scope = debug.takeScope(model.mode) { model.scope = scope }
        if debug.readyExpanded, model.mode.isMock { showsReady = true }
        #endif
        // The hero reads the saved local state and the guides: they load alongside the overview,
        // so the hero is laid out with the first rows instead of pushing them down later.
        async let overviewLoaded: Void = overview.refresh(scope: model.scope)
        // What is turned off on the hub is not asked for (hub-api.md §2.5).
        let offers = model.capabilities
        if model.scope != .pro, offers.offers(HubFeature.guides) {
            saved = await model.repository.stores.local.value
            if model.guides.state.value == nil { await model.guides.refresh() }
            if let id = PersoHeroResolver(model: model, saved: saved).nextSessionGuideID, model.guides.guides[id]?.value == nil {
                await model.guides.load(guide: id)
            }
        }
        await overviewLoaded
        #if DEBUG
        let asked = debug
        debug.clearAfterLoad()
        await asked.apply(model: model, overview: overview, router: router, unfold: { _ = unfolded.insert($0) })
        #endif
        await readWaitingDeployments()
        if reminders.state.value == nil, offers.offers(HubFeature.reminders) { await reminders.refresh() }
        guard model.scope != .pro, offers.offers(HubFeature.meals) else { return }
        let today = LocalDay.today()
        if model.meals.state(day: today).value == nil { await model.meals.refresh(day: today) }
    }

    /// The hub adds the deployments waiting for the user's review to "À traiter" only from a
    /// listing read in the last 30 minutes (hub-api.md §5.1), which its poll keeps only while
    /// pushes are on: Today reads the listing, and the overview again when one was missing.
    private func readWaitingDeployments() async {
        let scope = model.scope
        guard scope != .perso, overview.readsSynced, model.capabilities.reviewsDeployments else { return }
        await model.dev.loadDeployments()
        let shown = Set((overview.state.value?.attention ?? []).filter { $0.kind == .deployment }.map(\.itemID))
        let waiting = (model.dev.deployments.value?.deployments ?? []).filter { $0.canApprove && scope.contains($0.space) }
        guard model.scope == scope, waiting.contains(where: { !shown.contains($0.id) }) else { return }
        await overview.refresh(scope: scope)
    }

    /// Pull to refresh and ⌘R. The toast only speaks when the hub answered and the reload
    /// worked; otherwise the banner or the error toast says what happened (DESIGN §4.4).
    private func refreshSources() async {
        let answered = await overview.refreshSources()
        guard answered else { return }
        if model.scope != .perso {
            toasts.show(ToastItem(CommonCopy.refreshedWorkLater, symbol: "checkmark.circle.fill", symbolColor: .hub.statusOk))
        }
        await readWaitingDeployments()
    }

    private func retry() {
        Task { await overview.refresh(scope: model.scope) }
    }

    #if DEBUG
    /// Mock mode only: `-TodayScroll <section>` brings a lower section to the top, so the
    /// simulator captures reach it without a finger.
    private func scrollForCapture(_ proxy: ScrollViewProxy) async {
        guard let section = debug.scroll, model.mode.isMock, overview.state.value != nil else { return }
        // A lazy list lands near a row it has not laid out yet; the later passes land on it, and
        // read the overview again in case a launch fixture replaced it meanwhile.
        for _ in 0..<4 {
            try? await Task.sleep(for: .milliseconds(600))
            guard let value = overview.state.value, let anchor = anchor(for: section, in: value) else { continue }
            proxy.scrollTo(anchor, anchor: .top)
        }
    }

    private func anchor(for section: String, in value: Overview) -> String? {
        if section == "footer" { return TodayRowID.footerAnchor }
        if section == TodayLayout.Section.ready.rawValue { return TodayRowID.readyAnchor }
        let scope = model.scope
        switch TodayLayout.Section(rawValue: section) {
        case .attention:
            return layout(value).failures.first.map(TodayRowID.failure) ?? value.attention.inScope(scope).first?.id
        case .news: return value.news.inScope(scope).first?.id
        case .sinceYesterday: return value.sinceYesterday.inScope(scope).first?.id
        case .today:
            return value.today.remindersLater.inScope(scope).first?.todayRowID
                ?? (scope != .pro && value.today.meals != nil ? TodayRowID.meals : nil)
        case .resume: return resumeSessions(value).first?.todayRowID
        default: return nil
        }
    }
    #endif
}

/// The failure of a first load, with nothing cached to show (DESIGN §10).
struct TodayErrorState: View {
    let error: APIError
    let retry: @MainActor () -> Void

    var body: some View {
        if error.isConnectivity {
            EmptyState.offline { retry() }
        } else {
            // With nothing on screen, a 502 here is the hub's own, not GitHub's.
            let mapped = TodayMapping.errorCase(error, dataFrom: nil)
            let errorCase: ErrorCase = if case .upstream = mapped { .server(lastSync: nil) } else { mapped }
            EmptyState(
                ErrorCopy.message(for: errorCase),
                symbol: ErrorCopy.symbol(for: errorCase),
                actionTitle: ErrorCopy.isRetryable(errorCase) ? CommonCopy.retry : nil,
                actionSymbol: "arrow.clockwise",
                action: { retry() }
            )
        }
    }
}

/// A row a selection can land on: its id in the list, where it opens, and the overview item
/// behind it, for its actions.
struct TodayRow: Hashable {
    let id: String
    let route: Route?
    var item: AttentionItem?

    init(id: String, route: Route?) {
        self.id = id
        self.route = route
    }

    init(_ item: AttentionItem) {
        id = item.id
        route = TodayMapping.route(for: item)
        self.item = item
    }
}

/// The ids of the rows that are not overview items.
enum TodayRowID {
    static let liveWorkout = "live:workout"
    static let liveTimer = "live:timer"
    static let liveCooking = "live:cooking"
    static let meals = "today:meals"
    static let workout = "today:workout"
    static let readyAnchor = "today:ready"
    static let footerAnchor = "today:footer"

    static func seeAll(_ section: TodaySection) -> String { "see-all:\(section.rawValue)" }
    static func failure(_ failure: SourceFailure) -> String { "failure:\(failure.rawValue)" }
}

extension Reminder {
    var todayRowID: String { AttentionItem.key(.reminder, id) }
}

extension AssistantTask {
    var todayRowID: String { AttentionItem.key(.task, id) }
}

extension SessionSummary {
    var todayRowID: String { "session:\(id)" }
}

extension TodayLayout {
    /// "Reprendre": the three most recent interactive sessions (DESIGN §5).
    static let resumeLimit = 3
    /// An assistant task reads "maintenant" for this long after its run was due.
    static let taskNowWindow: TimeInterval = 15 * 60
}

#if DEBUG
/// The launch arguments that set Aujourd'hui up for the simulator captures, in Debug builds and
/// mock mode only: `-TodayScope all|pro|perso`, `-TodayScroll <section>|footer`,
/// `-TodayReadyExpanded 1`, `-TodayFixture overview-dev-down|overview-stale` (the overview
/// answered from that fixture, the clock pinned where its sources read as meant),
/// `-TodayGoOffline 1` (offline after a first load, so the cache stays on screen) and
/// `-TodayOpen <section>` ("Tout voir" of that section), `-TodayUnfold <section>` (that section
/// unfolded in place) and `-TodayToast 1` (a "Reporter" undo toast that stays up, writing
/// nothing). The scope and the section belong in the shell once it reads `-HubRoute`
/// (reported to A7).
struct TodayDebug {
    var scope: Scope?
    var scroll: String?
    var readyExpanded = false
    var fixture: String?
    var open: TodaySection?
    var goOffline = false
    var unfold: TodaySection?
    var toast = false

    static func launch(_ defaults: UserDefaults = .standard) -> TodayDebug {
        TodayDebug(
            scope: defaults.string(forKey: "TodayScope").flatMap(Scope.init(rawValue:)),
            scroll: defaults.string(forKey: "TodayScroll"),
            readyExpanded: defaults.bool(forKey: "TodayReadyExpanded"),
            fixture: defaults.string(forKey: "TodayFixture"),
            open: defaults.string(forKey: "TodayOpen").flatMap(TodaySection.init(rawValue:)),
            goOffline: defaults.bool(forKey: "TodayGoOffline"),
            unfold: defaults.string(forKey: "TodayUnfold").flatMap(TodaySection.init(rawValue:)),
            toast: defaults.bool(forKey: "TodayToast"))
    }

    /// The scope asked at launch, once.
    mutating func takeScope(_ mode: HubMode) -> Scope? {
        guard mode.isMock, let asked = scope else { return nil }
        scope = nil
        return asked
    }

    /// Applied after the first load only.
    mutating func clearAfterLoad() {
        fixture = nil
        open = nil
        goOffline = false
        unfold = nil
        toast = false
    }

    /// What was asked at launch, after the first load.
    @MainActor
    func apply(
        model: AppModel, overview: OverviewStore, router: Router, unfold unfoldSection: (TodaySection) -> Void = { _ in }
    ) async {
        guard model.mode.isMock else { return }
        if let unfold { unfoldSection(unfold) }
        if toast {
            let moment = TodayActions.snoozeMoment(.tomorrow, keeping: LocalTime(hour: 19, minute: 30))
            model.toasts.show(
                ToastItem(
                    TodayActions.snoozedToast(moment), symbol: "checkmark.circle.fill", symbolColor: .hub.statusOk,
                    duration: 600, action: {}))
        }
        if let name = fixture, let value = try? Fixtures.decode(Overview.self, from: name) {
            HubClock.pin(at: name == "overview-stale" ? Fixtures.staleNow : Fixtures.now)
            overview.showForCapture(value)
        }
        if goOffline, let mock = model.repository.client as? MockHubClient {
            await mock.setOffline(true)
            await overview.refresh()
        }
        if let open { router.showDetail(.today(.section(open))) }
    }
}
#endif

extension View {
    /// The iPhone list lines its header, banners and cards up with the screen margin; the Mac
    /// list keeps its own row insets, so the sentence and the rows share one left edge.
    @ViewBuilder
    func todayRowInsets(_ insets: EdgeInsets) -> some View {
        #if os(iOS)
        listRowInsets(insets)
        #else
        self
        #endif
    }

    /// No separator between "En cours" and the hero card under it (iPhone; the Mac list draws none).
    @ViewBuilder
    func todaySectionSeparatorHidden(edges: VerticalEdge.Set) -> some View {
        #if os(iOS)
        listSectionSeparator(.hidden, edges: edges)
        #else
        self
        #endif
    }
}
