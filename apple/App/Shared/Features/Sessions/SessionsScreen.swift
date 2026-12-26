import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Sessions: the list with its filters and search (DESIGN §6.7, §19.4). The transcript is never
/// drawn here: on iPhone it is pushed on the shell's path, which shows it beside the list when
/// there are two panes; on the Mac it is the shell's detail column (DESIGN §3.3), so the window
/// shows one list and one transcript. The selection is the router's detail on the Mac; on
/// iPhone it waits in the store, per screen, for the router's pane selection.
struct SessionsScreen: View {
    var initialQuery: String?
    @State private var query = ""
    @State private var scope: SessionSearchQuery.Scope = .all
    @AppStorage(SessionFolds.storageKey) private var folds = SessionFolds()
    @AppStorage(SessionOrder.groupedKey) private var grouped = false
    @FocusState private var searchFocused: Bool

    @Environment(SessionsStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(SessionsRemoteStore.self) private var remote
    #if os(iOS)
    /// The tab's panes, which hold this list.
    @Environment(\.paneContext) private var tabPanes
    #endif

    init(initialQuery: String? = nil) {
        self.initialQuery = initialQuery
        _query = State(initialValue: initialQuery ?? SessionsLaunch.query ?? "")
    }

    /// The list and a search route each keep their own open transcript.
    private var screenKey: String { initialQuery.map { "search:\($0)" } ?? "list" }

    /// The transcript the detail shows, opened at its message.
    private var detailTarget: TranscriptTarget? {
        #if os(macOS)
        TranscriptTarget(route: router.detail)
        #else
        store.selection(for: screenKey)
        #endif
    }

    /// On the Mac the list highlights the session's row whatever message or sub-agent the detail
    /// shows. A search hit inside a sub-agent shows the sub-agent in the detail column, at the
    /// message, its session's row selected.
    private var selection: Binding<TranscriptTarget?> {
        #if os(macOS)
        Binding {
            detailTarget.map { .session($0.sessionID) }
        } set: { target in
            if let target, target.isAgent { store.select(target, for: SessionsMacSelection.agentKey(target)) }
            router.showDetail(target?.route)
        }
        #else
        // The shell's panes hold the path: a chosen session is pushed on it (the detail pane
        // when there are two), as a stack cannot hold another stack of this screen's own.
        Binding { store.selection(for: screenKey) } set: { target in
            store.select(target, for: screenKey)
            if let target { router.open(target.route) }
        }
        #endif
    }

    private var newSession: (@MainActor () -> Void)? {
        guard remote.isAvailable, remote.overview != nil else { return nil }
        return { router.open(.sessions(.newSession)) }
    }

    var body: some View {
        panes
            .modifier(SectionActionsWhen(isPublished: publishesActions, newItem: newSession, find: { searchFocused = true }, refresh: { await refresh() }))
            .modifier(SessionShortcutKeys(step: stepSession, openSearch: searchOpener))
            .onAppear(perform: applyLaunch)
    }

    private var searchOpener: (() -> Void)? {
        #if os(iOS)
        { router.open(.search(.home(query: nil))) }
        #else
        nil
        #endif
    }

    private func stepSession(_ direction: Int) {
        guard let page = store.state.value else { return }
        let ids = SessionOrder.visibleIDs(
            page, archivedOnly: store.filter.archivedOnly, folds: folds, grouped: grouped, status: remote.workStatus(of:))
        guard let id = SessionStepper.step(ids, from: detailTarget?.sessionID, by: direction) else { return }
        selection.wrappedValue = .session(id)
    }

    /// ⌘F and ⌘R belong to the open transcript on the Mac, which publishes its own from the
    /// detail column; the list has them while nothing is open (DESIGN §3.4). On iPhone the
    /// pushed transcript covers the list and publishes its own.
    private var publishesActions: Bool {
        #if os(macOS)
        detailTarget == nil
        #else
        true
        #endif
    }

    @ViewBuilder
    private var panes: some View {
        #if os(iOS)
        browser
            .environment(\.paneContext, listContext)
        #else
        browser
            .background {
                if detailTarget == nil {
                    Button(SessionsCopy.string("sessions.search.prompt")) { searchFocused = true }
                        .keyboardShortcut("f", modifiers: .command)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
            }
        #endif
    }

    #if os(iOS)
    /// The tab's panes speak in routes, the rows in transcripts: a row opens its transcript's
    /// route one level below this list (beside it on the unfolded Duo, pushed otherwise), and
    /// stays highlighted while that transcript is open.
    private var listContext: PaneContext {
        let outer = tabPanes
        let open = (outer.selected?.base as? Route).flatMap { TranscriptTarget(route: $0) }
        return PaneContext(isSplit: outer.isSplit, selected: open.map(AnyHashable.init)) { value in
            guard let target = value.base as? TranscriptTarget else { return }
            store.select(target, for: screenKey)
            outer.select(target.route)
        }
    }
    #endif

    private var browser: some View {
        SessionsBrowser(query: $query, scope: $scope, selection: selection, searchFocused: $searchFocused)
    }

    private func refresh() async {
        await store.refresh()
        await store.refreshFacets()
        await store.refreshPlanUsage()
    }

    private func applyLaunch() {
        guard !SessionsLaunch.applied, let target = SessionsLaunch.selection else { return }
        SessionsLaunch.applied = true
        selection.wrappedValue = target
    }
}

/// A search hit inside a sub-agent on the Mac: the detail column shows the sub-agent, and the
/// message of the hit, which a route does not carry, waits in the store under this key.
enum SessionsMacSelection {
    static func agentKey(_ target: TranscriptTarget) -> String { "agent:\(target.sessionID)/\(target.stream)" }
}

/// ⌘F and ⌘R of a screen, published only while it holds them: two screens side by side on the
/// Mac never both publish.
struct SectionActionsWhen: ViewModifier {
    let isPublished: Bool
    var newItem: (@MainActor () -> Void)?
    let find: @MainActor () -> Void
    let refresh: @MainActor () async -> Void

    func body(content: Content) -> some View {
        if isPublished {
            content.menuBarActions(\.sectionActions, SectionActions(newItem: newItem, find: find, refresh: refresh))
        } else {
            content
        }
    }
}

/// The list column: filters, day groups, footer, and search over it.
struct SessionsBrowser: View {
    @Binding var query: String
    @Binding var scope: SessionSearchQuery.Scope
    @Binding var selection: TranscriptTarget?
    var searchFocused: FocusState<Bool>.Binding

    @Environment(SessionsStore.self) private var store
    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(Router.self) private var router
    @Environment(HubCapabilities.self) private var capabilities
    @State private var searchPresented = SessionsLaunch.searchPresented

    var body: some View {
        content
            .navigationTitle(SessionsCopy.title)
            .toolbar {
                if capabilities.runsAutomations {
                    ToolbarItem(placement: .secondaryAction) {
                        Button {
                            router.open(.sessions(.automations))
                        } label: {
                            Label(AutomationsCopy.title, systemImage: AutomationsCopy.symbol)
                        }
                        .accessibilityIdentifier("Automations")
                    }
                }
                if remote.isAvailable, remote.overview != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            router.open(.sessions(.newSession))
                        } label: {
                            Label(SessionsRemoteCopy.string("sessions.remote.new.title"), systemImage: SessionsMetrics.newSessionSymbol)
                        }
                        .help(SessionsRemoteCopy.string("sessions.remote.new.title"))
                        #if os(iOS)
                        // On the Mac ⇧⌘N is the menu's, and ⌘N this list's new item.
                        .keyboardShortcut("n", modifiers: [.command, .shift])
                        #endif
                        .accessibilityIdentifier("NewSession")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    SessionsFilterMenu(control: store.filterControl)
                }
            }
            .task {
                if store.state.value == nil || !store.state.isFresh { await store.refresh() }
                if store.facets.value == nil { await store.refreshFacets() }
            }
            .task {
                await remote.refreshOverview()
                await remote.refreshRaces(offered: capabilities.raceOffered)
                while !Task.isCancelled, remote.isAvailable {
                    await remote.refreshPending()
                    try? await Task.sleep(for: .seconds(15))
                }
            }
            .task {
                while !Task.isCancelled, store.showsPlanUsage {
                    await store.refreshPlanUsage()
                    try? await Task.sleep(for: .seconds(60))
                }
            }
            .task {
                while !Task.isCancelled, store.showsComputers {
                    await store.refreshComputers()
                    try? await Task.sleep(for: .seconds(60))
                }
            }
            .refreshable {
                await store.refresh()
                await store.refreshFacets()
                await store.refreshPlanUsage()
                await store.refreshComputers()
            }
    }

    /// iPhone: the system search field under the title. Mac: a field at the top of the list, since
    /// the window's toolbar already holds the shell's search field and a window takes one only.
    @ViewBuilder private var content: some View {
        #if os(iOS)
        SessionsBrowserContent(query: $query, scope: $scope, selection: $selection)
            .searchable(
                text: $query, isPresented: $searchPresented, placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(SessionsCopy.string("sessions.search.prompt")))
            .searchFocused(searchFocused)
            .onSubmit(of: .search) { store.remember(search: query) }
        #else
        // The list stays until a query is typed: following the field's focus here swapped the
        // list and the search home in a loop whenever the window was not key.
        SessionsBrowserContent(query: $query, scope: $scope, selection: $selection, searchActive: false)
        .safeAreaInset(edge: .top, spacing: 0) {
            TextField(SessionsCopy.string("sessions.search.prompt"), text: $query)
                .textFieldStyle(.roundedBorder)
                .focused(searchFocused)
                .onSubmit { store.remember(search: query) }
                .onExitCommand { searchFocused.wrappedValue = false }
                .padding(.horizontal, Spacing.m)
                .padding(.vertical, Spacing.s)
                .background(.bar)
                .onAppear { if searchPresented { searchFocused.wrappedValue = true } }
        }
        #endif
    }
}

/// Inside `.searchable` on iPhone, so it can tell an empty but active search field from the
/// plain list; the Mac's own field says so with `searchActive`.
private struct SessionsBrowserContent: View {
    @Binding var query: String
    @Binding var scope: SessionSearchQuery.Scope
    @Binding var selection: TranscriptTarget?
    var searchActive: Bool?

    @Environment(\.isSearching) private var isSearching
    @Environment(SessionsStore.self) private var store

    var body: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        Group {
            if !trimmed.isEmpty {
                SessionSearchResults(
                    query: SessionSearchQuery(trimmed, scope: scope), scope: $scope, selection: $selection,
                    searching: SessionSearching(store: store), onPick: { store.remember(search: trimmed) })
            } else if searchActive ?? isSearching {
                let sessions = store.state.value?.sessions ?? []
                SessionSearchHome(
                    query: $query, scope: $scope, selection: $selection, recents: store.recentSearches,
                    clearRecents: { store.clearRecentSearches() },
                    suggestions: SessionSearchHome.suggestions(facets: store.facets.value, sessions: sessions),
                    latest: Array(sessions.prefix(5)))
            } else {
                SessionsList(selection: $selection)
            }
        }
        .animation(.default, value: trimmed.isEmpty)
    }
}

// MARK: - The list

struct SessionsList: View {
    @Binding var selection: TranscriptTarget?

    @Environment(SessionsStore.self) private var store
    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SessionFolds.storageKey) private var folds = SessionFolds()
    @AppStorage(SessionOrder.groupedKey) private var grouped = false

    var body: some View {
        let sections = store.state.value.map {
            SessionSections($0.sessions, archivedOnly: store.filter.archivedOnly, status: remote.workStatus(of:))
        }
        SessionsSelectableList(selection: $selection) {
            // What waits for the user before anything else, whatever computer it runs on.
            if let waiting = sections?.waiting, !waiting.isEmpty {
                Section {
                    ForEach(waiting) { session in
                        SessionLinkRow(session: session, isBrief: true)
                            .listRowInsets(.vertical, 0)
                    }
                } header: {
                    Text(StatusGroup.needsYou.title)
                        .hubSectionHeaderStyle()
                        .accessibilityIdentifier("SessionsWaiting")
                }
            }
            Section {
                if !store.filter.isDefault { filterRow }
                if !overviewFollowsWorking(sections) { SessionsOverviewRow() }
                RacesEntry()
                if let banner { banner.sessionsBannerRow() }
            }
            content(sections)
        }
    }

    /// The usage and the computers come after what waits and what runs.
    private func overviewFollowsWorking(_ sections: SessionSections?) -> Bool {
        !grouped && sections?.working.isEmpty == false
    }

    private var filterRow: some View {
        SessionsFilterBar(control: store.filterControl)
            .listRowInsets(EdgeInsets(top: Spacing.xs, leading: 0, bottom: Spacing.xs, trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    private var banner: SourceBanner? {
        guard let error = store.state.error, store.state.value != nil else { return nil }
        if error.isConnectivity, let at = store.listCheckedAt { return .offline(dataFrom: at) }
        return .error(SessionsCopy.errorCase(error, lastSync: store.listCheckedAt)) {
            Task { await store.refresh() }
        }
    }

    @ViewBuilder
    private func content(_ sections: SessionSections?) -> some View {
        switch store.state {
        case .empty:
            SessionsSkeletonRows(count: 6)
        case .failed(let error, nil):
            failure(error)
        default:
            if let page = store.state.value, let sections {
                if page.sessions.isEmpty {
                    emptyRow
                } else {
                    rows(page, sections)
                    footer(page)
                }
            }
        }
    }

    private func failure(_ error: APIError) -> some View {
        Group {
            if error.isConnectivity {
                EmptyState.offline { Task { await store.refresh() } }
            } else {
                let errorCase = SessionsCopy.errorCase(error)
                EmptyState(
                    ErrorCopy.message(for: errorCase), symbol: ErrorCopy.symbol(for: errorCase),
                    actionTitle: ErrorCopy.isRetryable(errorCase) ? CommonCopy.retry : nil, actionSymbol: "arrow.clockwise"
                ) { Task { await store.refresh() } }
            }
        }
        .sessionsPlainRow()
    }

    @ViewBuilder
    private var emptyRow: some View {
        let filter = store.filter
        Group {
            if filter.narrowsBeyondKind || filter.kind != .interactive {
                EmptyState(
                    SessionsCopy.string("sessions.empty.filtered"), actionTitle: SessionsCopy.string("sessions.filter.clear"),
                    actionSymbol: "line.3.horizontal.decrease.circle"
                ) { Task { await store.apply(SessionFilter()) } }
            } else {
                EmptyState(SessionsCopy.string("sessions.empty"), detail: SessionsCopy.string("sessions.empty.detail"))
            }
        }
        .sessionsPlainRow()
    }

    /// What works, then the recent ones; or, when the user groups them, computer, then
    /// repository, then worktree or branch (DESIGN §6.7). The next page is read when the list's end comes in view: in a tree
    /// the oldest session is not the last row.
    @ViewBuilder
    private func rows(_ page: SessionsPage, _ sections: SessionSections) -> some View {
        if !sections.pinned.isEmpty {
            Section {
                ForEach(sections.pinned) { session in
                    SessionLinkRow(session: session)
                        .listRowInsets(.vertical, 0)
                }
            } header: {
                Text(SessionsCopy.string("sessions.manage.pinned.header")).hubSectionHeaderStyle()
            }
        }
        if grouped {
            tree(sections)
        } else {
            plain(sections.working, title: StatusGroup.working.title)
            if overviewFollowsWorking(sections) { Section { SessionsOverviewRow() } }
            plain(sections.recent, title: SessionsCopy.string("sessions.section.recent"))
        }
        nextPage(page)
    }

    @ViewBuilder
    private func plain(_ sessions: [SessionSummary], title: String) -> some View {
        if !sessions.isEmpty {
            Section {
                ForEach(sessions) { session in
                    SessionLinkRow(session: session)
                        .listRowInsets(.vertical, 0)
                }
            } header: {
                Text(title).hubSectionHeaderStyle()
            }
        }
    }

    private func tree(_ sections: SessionSections) -> some View {
        ForEach(sections.tree.computers) { computer in
            Section {
                if !folds.contains(.computer(computer.id)) {
                    ForEach(computer.repos) { repo in
                        SessionRepoHeader(repo: repo, isFolded: folds.contains(.repo(repo.id))) { fold(.repo(repo.id)) }
                        if !folds.contains(.repo(repo.id)) {
                            ForEach(repo.branches) { branch in
                                SessionBranchHeader(branch: branch, isFolded: folds.contains(.branch(branch.id))) {
                                    fold(.branch(branch.id))
                                }
                                if !folds.contains(.branch(branch.id)) {
                                    ForEach(branch.sessions) { session in
                                        SessionLinkRow(session: session, placed: true)
                                            .listRowInsets(SessionsMetrics.treeRowInsets)
                                        workers(of: session, in: branch)
                                    }
                                }
                            }
                        }
                    }
                }
            } header: {
                SessionComputerHeader(computer: computer, isFolded: folds.contains(.computer(computer.id))) {
                    fold(.computer(computer.id))
                }
            }
        }
    }

    @ViewBuilder
    private func nextPage(_ page: SessionsPage) -> some View {
        if page.nextCursor != nil {
            if store.loadMoreFailed {
                SessionsRetryRow { Task { await store.loadMore() } }
            } else {
                // A row of its own per page: with groups folded, the end can still be in view
                // once a page is read, and the next one is then asked for too.
                SessionsSkeletonRows(count: 2)
                    .id(page.nextCursor)
                    .onAppear { Task { await store.loadMore() } }
            }
        }
    }

    /// The workers a session started, under it whatever their own branch (hub-api.md §8.24).
    @ViewBuilder
    private func workers(of session: SessionSummary, in branch: SessionTree.Branch) -> some View {
        if let workers = branch.workers[session.id] {
            let isFolded = folds.contains(.workers(session.id))
            SessionWorkersHeader(
                session: session, shown: workers.count, status: workers.map { remote.workStatus(of: $0.session) }.min() ?? .idle,
                isFolded: isFolded
            ) { fold(.workers(session.id)) }
            if !isFolded {
                ForEach(workers) { row in
                    SessionLinkRow(session: row.session, placed: true, nested: row.level == 1)
                        .listRowInsets(SessionsMetrics.workerRowInsets(level: row.level))
                }
            }
        }
    }

    private func fold(_ group: SessionFolds.Group) {
        withAnimation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion)) { folds.toggle(group) }
    }

    private func footer(_ page: SessionsPage) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if let facets = store.facets.value {
                    let today = HubClock.today(in: .current)
                    let since = facets.indexedSinceDay.map { SessionsCopy.indexedSince($0, today: today) }
                    let count = SessionsCopy.string("sessions.footer.count \(facets.sessions)")
                    Text([since, count].compactMap { $0 }.joined(separator: " · "))
                }
                if let uploads = SessionsCopy.uploads(page.sources.sessions, now: timeline.date) {
                    Label {
                        Text(uploads).monospacedDigit()
                    } icon: {
                        Image(systemName: "arrow.up.circle")
                    }
                    .labelStyle(SessionsFooterLabelStyle())
                    .accessibilityLabel(SessionsCopy.string("sessions.footer.uploads \(uploads)"))
                }
            }
            .font(.hub.footnote)
            .foregroundStyle(Color.hub.rowSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Spacing.l)
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }
}

private struct SessionsFooterLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

// MARK: - Shared list pieces

/// A plain list that, on the Mac, selects with the keyboard and the mouse; on iPhone the rows
/// are `PaneLink`s and the selection lives in `AdaptivePanes`.
struct SessionsSelectableList<Content: View>: View {
    @Binding var selection: TranscriptTarget?
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        List(selection: $selection) { content }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .background(Color.hubBackground)
        #else
        // The tree's repository and branch headers are short lines, not 44 pt rows; a session
        // row keeps its own minimum height.
        List { content }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 28)
        #endif
    }
}

/// A row that opens a transcript: a `PaneLink` on iPhone, a selectable tag on the Mac.
struct SessionListLink<Label: View>: View {
    let target: TranscriptTarget
    @ViewBuilder var label: Label

    var body: some View {
        #if os(macOS)
        label.tag(target)
        #else
        PaneLink(value: target) { label }
        #endif
    }
}

/// A session row with its actions. Its PR capsules open their PR: inside the row on the Mac,
/// where a list row lets inner buttons through; on iPhone, from buttons laid over the capsules
/// beside the row's link, since a button inside a link's label never gets the tap.
struct SessionLinkRow: View {
    let session: SessionSummary
    var showsLastPrompt = true
    var placed = false
    /// Right under its coordinator: the row does not name it again.
    var nested = false
    var isBrief = false

    @Environment(\.openURL) private var openURL
    @Environment(Router.self) private var router
    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(SessionsStore.self) private var store

    var body: some View {
        link
            .sessionActions(for: session)
    }

    @ViewBuilder
    private var link: some View {
        #if os(macOS)
        SessionListLink(target: .session(session.id)) {
            SessionRow(
                session: session, status: remote.workStatus(of: session), showsLastPrompt: showsLastPrompt, placed: placed,
                nested: nested, isBrief: isBrief, tightestWindow: store.tightestWindow, openPR: open)
        }
        #else
        SessionListLink(target: .session(session.id)) {
            SessionRow(
                session: session, status: remote.workStatus(of: session), showsLastPrompt: showsLastPrompt, placed: placed,
                nested: nested, isBrief: isBrief, tightestWindow: store.tightestWindow)
        }
        .overlayPreferenceValue(SessionPRBounds.self) { anchors in
            GeometryReader { proxy in
                ForEach(anchors, id: \.pr) { anchor in
                    let rect = proxy[anchor.bounds]
                    Button {
                        open(anchor.pr)
                    } label: {
                        Color.clear
                            .frame(width: max(rect.width, HubSize.touchTarget), height: max(rect.height, HubSize.touchTarget))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .position(x: rect.midX, y: rect.midY)
                    .disabled(!anchor.pr.opens)
                    .accessibilityLabel(SessionsCopy.string("sessions.row.open_pr \(anchor.pr.label)"))
                }
            }
        }
        #endif
    }

    private func open(_ pr: SessionPR) {
        pr.open(router: router, openURL: openURL)
    }
}

extension SessionPR {
    /// It opens somewhere: in the app, or on its host.
    var opens: Bool { id != nil || webURL != nil }

    private var webURL: URL? { url.flatMap(URL.init(string:)) }

    /// The app's own PR screen when the dev activity follows the PR (`id`, hub-api.md §8.3),
    /// else its page on the host.
    @MainActor func open(router: Router, openURL: OpenURLAction) {
        if let id {
            router.open(.dev(.pullRequest(id: id)))
        } else if let webURL {
            openURL(webURL)
        }
    }
}

/// Where each PR capsule of a row is drawn, for the buttons laid over them on iPhone.
struct SessionPRAnchor {
    let pr: SessionPR
    let bounds: Anchor<CGRect>
}

struct SessionPRBounds: PreferenceKey {
    static let defaultValue: [SessionPRAnchor] = []

    static func reduce(value: inout [SessionPRAnchor], nextValue: () -> [SessionPRAnchor]) {
        value += nextValue()
    }
}

struct SessionsSkeletonRows: View {
    let count: Int

    var body: some View {
        ForEach(0..<count, id: \.self) { index in
            SkeletonRow(seed: index)
                .shimmering()
                .listRowSeparator(.hidden)
                .accessibilityHidden(true)
        }
    }
}

/// In place of the skeleton rows when the next page could not be read.
struct SessionsRetryRow: View {
    let retry: () -> Void

    var body: some View {
        HStack(spacing: Spacing.m) {
            Text(SessionsCopy.string("sessions.list.more_failed"))
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
            Spacer(minLength: Spacing.s)
            Button(action: retry) {
                Label(CommonCopy.retry, systemImage: "arrow.clockwise")
                    .font(Font.hub.footnote.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(Color.hub.tint)
        }
        .padding(.vertical, Spacing.s)
        .listRowSeparator(.hidden)
    }
}

extension View {
    func sessionsPlainRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    /// Copier la commande de reprise (leading), Créer un handoff and the PRs (trailing), in the
    /// swipes, the context menu and VoiceOver (DESIGN §4.3).
    func sessionActions(for session: SessionSummary) -> some View {
        modifier(SessionActionsModifier(session: session))
    }
}

extension SourceBanner {
    func sessionsBannerRow() -> some View {
        self
            .listRowInsets(EdgeInsets(top: Spacing.xs, leading: Spacing.screenMargin, bottom: Spacing.s, trailing: Spacing.screenMargin))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

struct SessionActionsModifier: ViewModifier {
    let session: SessionSummary
    @Environment(Router.self) private var router
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.openURL) private var openURL
    @Environment(HubCapabilities.self) private var capabilities
    @Environment(SessionManageStore.self) private var manage
    @State private var editing = false
    @State private var deleting = false

    func body(content: Content) -> some View {
        content
            .itemActions(leading: leading, trailing: trailing)
            .sheet(isPresented: $editing) { SessionDetailsSheet(session: session) }
            .confirmationDialog(
                SessionsCopy.string("sessions.manage.delete.title"), isPresented: $deleting, titleVisibility: .visible
            ) {
                Button(SessionsCopy.string("sessions.manage.delete.confirm"), role: .destructive) {
                    let session = session
                    Task { await manage.delete(session) }
                }
            } message: {
                Text(SessionsCopy.string("sessions.manage.delete.message"))
            }
    }

    private var leading: [ItemAction] {
        var actions: [ItemAction] = []
        if capabilities.managesSessions {
            let pinned = session.isPinned
            actions.append(
                ItemAction(
                    SessionsCopy.string(pinned ? "sessions.manage.unpin" : "sessions.manage.pin"),
                    symbol: pinned ? "pin.slash" : "pin"
                ) {
                    let session = session
                    Task { await manage.pin(session, !pinned) }
                })
        }
        if let command = ResumeCommand.command(for: session.resumeID, cwd: session.cwd, agent: session.agent) {
            actions.append(
                ItemAction(SessionsCopy.string("sessions.session.action.copy_resume"), symbol: "terminal", role: .primary) {
                    SessionsClipboard.copy(command)
                    toasts.show(ToastItem(SessionsCopy.string("sessions.session.toast.resume_copied"), symbol: "terminal", duration: 2.5))
                })
        }
        return actions
    }

    private var trailing: [ItemAction] {
        var actions = [
            ItemAction(SessionsCopy.string("sessions.session.action.handoff"), symbol: Feature.handoffs.symbol) {
                router.open(.dev(.delegate(.init(kind: .session, id: session.id), mode: .continue)))
            }
        ]
        if capabilities.managesSessions {
            let archived = session.isArchived
            actions.insert(
                ItemAction(
                    SessionsCopy.string(archived ? "sessions.manage.restore" : "sessions.manage.archive"),
                    symbol: archived ? "tray.and.arrow.up" : "archivebox"
                ) {
                    let session = session
                    Task { await manage.archive(session, !archived) }
                }, at: 0)
            actions.append(
                ItemAction(SessionsCopy.string("sessions.manage.details"), symbol: "pencil", swipes: false) { editing = true })
            actions.append(
                ItemAction(SessionsCopy.string("sessions.manage.delete"), symbol: "trash", role: .destructive) {
                    deleting = true
                })
        }
        for pr in session.prs where pr.opens {
            actions.append(ItemAction(SessionsCopy.string("sessions.session.action.open_pr \(SessionsCopy.prLabel(pr))"), symbol: "arrow.triangle.pull") {
                pr.open(router: router, openURL: openURL)
            })
        }
        return actions
    }
}

/// Sizes of Sessions that `HubDesign` has no token for (listed in the item's report).
enum SessionsMetrics {
    /// The Mac list column (DESIGN §3.3 gives the list 320 to 380 pt).
    static let listMinWidth: CGFloat = 320
    static let listIdealWidth: CGFloat = 360
    static let listMaxWidth: CGFloat = 380
    /// The Mac toolbar already holds the shell's compose `plus`: a second one beside it read as
    /// a repeated group.
    #if os(macOS)
    static let newSessionSymbol = "plus.bubble"
    #else
    static let newSessionSymbol = "plus"
    #endif
    /// A session under its branch in the list's tree: indented one step past the branch's mark.
    static let treeIndent: CGFloat = 20
    static var treeRowInsets: EdgeInsets {
        EdgeInsets(top: 0, leading: Spacing.screenMargin + treeIndent, bottom: 0, trailing: Spacing.screenMargin)
    }
    /// A worker under its coordinator, one step further per level; deeper ones stay at the third.
    static func workerRowInsets(level: Int) -> EdgeInsets {
        var insets = treeRowInsets
        insets.leading += CGFloat(min(max(level, 1), 3)) * Spacing.l
        return insets
    }
    /// A header of the tree on a touch screen: shorter than a 44 pt row, its full width a target.
    static let treeHeaderHeight: CGFloat = 36
    /// `FilterChip`'s padding, which `HubDesign` keeps inside the component.
    static let chipVerticalPadding: CGFloat = 7
    static let chipHorizontalPadding: CGFloat = 12
    /// Between the lines of a session row, tighter than `Spacing.xs`.
    static let rowLineSpacing: CGFloat = 3
    static let rowLineSpacingMac: CGFloat = 1
    /// The hairline between the kind chips and the menu chips.
    static let chipDividerHeight: CGFloat = 20
    /// The find field and the info popover.
    static let findFieldHeight: CGFloat = 36
    static let infoMinWidth: CGFloat = 260
    static let infoIdealWidth: CGFloat = 300
    /// The tinted rule in front of a search snippet, and the rule of a labelled answer.
    static let snippetRule: CGFloat = 2
    static let answerRule: CGFloat = 3
}

/// Screenshot aids, in mock mode only: `-SessionsOpen <id>[#<message>|@<stream>]` opens a
/// transcript, `-SessionsQuery <text>` starts with a search, `-SessionsSearch 1` with the empty
/// search field active, `-SessionsOutline 1` with the Sommaire, `-SessionsFind <text>` with the
/// find bar, `-SessionsTools 1` with every tools line unfolded, `-SessionsInfo 1` with the info
/// popover, and `-SessionsPageSize <n>` reads transcripts by pages of n. The shell's
/// `-HubRoute` replaces the first two once it exists.
enum SessionsLaunch {
    static var selection: TranscriptTarget? {
        guard isMock, let raw = UserDefaults.standard.string(forKey: "SessionsOpen"), !raw.isEmpty else { return nil }
        if let at = raw.firstIndex(of: "@") {
            return TranscriptTarget(sessionID: String(raw[..<at]), stream: String(raw[raw.index(after: at)...]))
        }
        if let hash = raw.firstIndex(of: "#") {
            return .session(String(raw[..<hash]), message: Int(raw[raw.index(after: hash)...]))
        }
        return .session(raw)
    }

    @MainActor static var applied = false

    static var query: String? {
        guard isMock else { return nil }
        return UserDefaults.standard.string(forKey: "SessionsQuery")
    }

    /// What the Mac snapshot tests ask for in place of launch arguments, by the same keys.
    @MainActor static var preset: [String: String] = [:]

    @MainActor static var searchPresented: Bool { flag("SessionsSearch") }
    @MainActor static var outline: Bool { flag("SessionsOutline") }
    @MainActor static var toolsUnfolded: Bool { flag("SessionsTools") }
    @MainActor static var info: Bool { flag("SessionsInfo") }
    /// `-SessionsAgents 1`: the sub-agents strip starts unfolded.
    @MainActor static var agents: Bool { flag("SessionsAgents") }
    /// `-SessionsWorkers 1`: the worker dock starts unfolded.
    @MainActor static var workers: Bool { flag("SessionsWorkers") }

    @MainActor static var find: String? {
        if let text = preset["SessionsFind"], !text.isEmpty { return text }
        guard isMock, let text = UserDefaults.standard.string(forKey: "SessionsFind"), !text.isEmpty else { return nil }
        return text
    }

    static var pageSize: Int? {
        guard isMock else { return nil }
        let size = UserDefaults.standard.integer(forKey: "SessionsPageSize")
        return size > 0 ? size : nil
    }

    @MainActor private static func flag(_ key: String) -> Bool {
        preset[key] == "1" || (isMock && UserDefaults.standard.bool(forKey: key))
    }

    private static let isMock = ProcessInfo.processInfo.arguments.contains("-HubMock")
}
