import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Recherche, on the palette engine (DESIGN §8, §3.5): one field over everything, scope-aware.
/// The iPhone's tab; on the Mac, the list column while the toolbar's field holds a query.
struct SearchRootView: View {
    let route: SearchRoute

    var body: some View {
        SearchScreen(routeQuery: routeQuery)
    }

    private var routeQuery: String? {
        switch route {
        case .home(let query): query
        }
    }
}

struct SearchScreen: View {
    let routeQuery: String?

    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var text = ""
    @State private var filter: SearchGroup?
    @State private var expanded: Set<SearchGroup> = []
    @State private var sessionSearch: SessionSearchModel
    @State private var isLoading = false
    #if os(iOS)
    @FocusState private var searchFocused: Bool
    #endif

    /// `sessionSearch` is given by the snapshots, to show a settled or a loading search.
    init(routeQuery: String?, sessionSearch: SessionSearchModel? = nil) {
        self.routeQuery = routeQuery
        _sessionSearch = State(initialValue: sessionSearch ?? SessionSearchModel())
    }

    var body: some View {
        let engine = PaletteEngine(model: model, recents: recents.items)
        let shown = query.isEmpty ? nil : shownResults(engine)
        List {
            if query.isEmpty || filter != nil {
                quickFilters
            }
            if query.isEmpty {
                emptyQuery(engine)
            } else if let shown, !shown.isEmpty {
                results(shown, engine: engine)
            }
        }
        .overlay {
            if let shown, shown.isEmpty {
                noResults
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(SearchCopy.string("search.field.prompt")))
        .searchFocused($searchFocused)
        .onSubmit(of: .search) { submit(engine) }
        .safeAreaBar(edge: .top) { scopeBar }
        .refreshable { await PalettePerformer.refreshEverything(model) }
        #else
        .listStyle(.inset)
        #endif
        .navigationTitle(SearchCopy.string("search.title"))
        .animation(HubMotion.adapted(.easeOut(duration: 0.2), reduceMotion: reduceMotion), value: sessionSearch.state)
        .task { await start() }
        .onChange(of: text) { _, _ in
            expanded = []
            runSessionSearch()
        }
        .onChange(of: model.scope) { _, _ in runSessionSearch() }
        .onChange(of: routeQuery) { _, new in text = new ?? "" }
    }

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var recents: SearchRecents { SearchRecents.for(model) }
    private var showsSpace: Bool { model.scope == .all }

    private var density: RowDensity {
        #if os(macOS)
        .compact
        #else
        .regular
        #endif
    }

    // MARK: Empty query

    /// The quick filters, one row that scrolls sideways. They stay above the results while one
    /// is on, so a filter is never active out of sight.
    private var quickFilters: some View {
        Section {
            ScrollView(.horizontal) {
                HStack(spacing: Spacing.s) {
                    ForEach(SearchGroup.quickFilters, id: \.self) { group in
                        FilterChip(group.filterTitle, symbol: group.symbol, isOn: Binding {
                            filter == group
                        } set: { isOn in
                            filter = isOn ? group : nil
                        })
                    }
                }
                .padding(.horizontal, Spacing.xs)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: Spacing.xs, leading: 0, bottom: Spacing.xs, trailing: 0))
        }
    }

    @ViewBuilder
    private func emptyQuery(_ engine: PaletteEngine) -> some View {
        let corpus = SearchCorpus(model: model)
        if let filter {
            filtered(filter, engine: engine)
        } else if corpus.isEmpty {
            firstLoad
        } else {
            recentQueries
            ForEach(engine.sections(for: "")) { section in
                entriesSection(section, title: section.kind == .inbox ? SearchCopy.string("search.section.suggestions") : section.title)
            }
        }
    }

    /// A quick filter with nothing typed: everything of that type, newest first.
    @ViewBuilder
    private func filtered(_ group: SearchGroup, engine: PaletteEngine) -> some View {
        let entries = engine.items
            .filter { $0.group == group && model.scope.contains($0.space) }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            .map { PaletteEntry(item: $0) }
        if entries.isEmpty {
            EmptyState(SearchCopy.format("search.filter.empty \(group.filterTitle)"))
                .listRowBackground(Color.clear)
        } else {
            entriesSection(PaletteSection(kind: .group(group), entries: entries, total: entries.count))
        }
    }

    @ViewBuilder
    private var recentQueries: some View {
        if !recents.queries.isEmpty {
            Section {
                ForEach(recents.queries.prefix(5), id: \.self) { recent in
                    Button {
                        text = recent
                    } label: {
                        Label {
                            Text(recent).foregroundStyle(.primary)
                        } icon: {
                            Image(systemName: "clock.arrow.circlepath").foregroundStyle(Color.hub.rowSecondary)
                        }
                        .font(.hub.body)
                        .frame(maxWidth: .infinity, minHeight: rowMinimum, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .modifier(PlainOnMac())
                    .accessibilityHint(SearchCopy.string("search.recent.hint"))
                }
            } header: {
                HStack {
                    SearchSectionHeader(title: SearchCopy.string("search.section.recent_queries"))
                    Spacer()
                    Button(SearchCopy.string("search.recent.clear")) { recents.clearQueries() }
                        .font(.hub.footnote)
                        .buttonStyle(.borderless)
                        .tint(Color.hub.tint)
                }
            }
        }
    }

    private var rowMinimum: CGFloat {
        #if os(macOS)
        HubSize.macRowCompact
        #else
        HubSize.touchTarget
        #endif
    }

    @ViewBuilder
    private var firstLoad: some View {
        if isLoading {
            Section {
                ForEach(0..<5, id: \.self) { SkeletonRow(seed: $0, density: density) }
            } header: {
                SearchSectionHeader(title: CommonCopy.preparing)
            }
        } else {
            EmptyState.offline { Task { await start(force: true) } }
                .listRowBackground(Color.clear)
        }
    }

    // MARK: Results

    /// What a typed query shows: the local groups and whether the Sessions group is shown.
    private struct Shown {
        var sections: [PaletteSection]
        var showsSessions: Bool
        /// Nothing at all on screen: the no-result state replaces the list.
        var isEmpty: Bool
    }

    private func shownResults(_ engine: PaletteEngine) -> Shown {
        let sections = localSections(engine)
        let showsSessions = filter == nil || filter == .sessions
        return Shown(sections: sections, showsSessions: showsSessions, isEmpty: sections.isEmpty && (!showsSessions || sessionsAreEmpty))
    }

    @ViewBuilder
    private func results(_ shown: Shown, engine: PaletteEngine) -> some View {
        ForEach(shown.sections) { section in
            entriesSection(section, engine: engine)
        }
        if shown.showsSessions {
            sessionsSection(engine)
        }
    }

    /// The local groups, kept to the quick filter (verbs then only a typed reminder or timer);
    /// sessions come from the server unless it cannot answer. The palette's fallback row is left
    /// out: the Sessions group and its "Voir les n résultats" do that job here.
    private func localSections(_ engine: PaletteEngine) -> [PaletteSection] {
        engine.sections(for: text).compactMap { section in
            if section.kind == .fallback { return nil }
            guard case .group(let group) = section.kind else { return section }
            if group == .actions, filter != nil {
                var parsed = section
                parsed.entries = section.entries.filter { $0.id.hasPrefix("parsed:") }
                return parsed.entries.isEmpty ? nil : parsed
            }
            if let filter, group != filter { return nil }
            if group == .sessions, !sessionsFallBack { return nil }
            return section
        }
    }

    private var sessionsFallBack: Bool {
        if case .failed = sessionSearch.state { return true }
        return false
    }

    private var sessionsAreEmpty: Bool {
        switch sessionSearch.state {
        case .loaded(let result): result.results.isEmpty
        case .idle: true
        case .loading, .failed: false
        }
    }

    @ViewBuilder
    private func sessionsSection(_ engine: PaletteEngine) -> some View {
        Group {
            switch sessionSearch.state {
            case .idle:
                EmptyView()
            case .loading:
                Section {
                    ForEach(0..<3, id: \.self) { SkeletonRow(seed: $0 + 2, density: density) }
                } header: {
                    groupHeader(.sessions, count: nil)
                }
            case .loaded(let result):
                if !result.results.isEmpty {
                    Section {
                        ForEach(result.results.prefix(5)) { hit in
                            Button {
                                choose(.open(.sessions(.transcript(id: hit.session.id, message: hit.hits.first?.index))), itemID: "session:\(hit.session.id)")
                            } label: {
                                SessionHitRow(result: hit, density: density, showsSpace: showsSpace)
                            }
                            .modifier(PlainOnMac())
                        }
                        if result.totalSessions > 5 {
                            seeAllButton(result.totalSessions) {
                                choose(.open(.sessions(.search(query: query))), itemID: nil)
                            }
                        }
                    } header: {
                        groupHeader(.sessions, count: result.totalSessions)
                    }
                }
            case .failed(_, let error):
                Section {
                    if error.isConnectivity {
                        Label(SearchCopy.string("search.sessions.offline"), systemImage: "wifi.slash")
                            .font(.hub.footnote)
                            .foregroundStyle(Color.hub.rowSecondary)
                    } else {
                        HStack {
                            Label(SearchCopy.errorMessage(error), systemImage: "exclamationmark.triangle")
                                .font(.hub.footnote)
                                .foregroundStyle(Color.hub.rowSecondary)
                            Spacer()
                            Button(CommonCopy.retry) {
                                sessionSearch.cancel()
                                runSessionSearch()
                            }
                            .buttonStyle(.borderless)
                            .tint(Color.hub.tint)
                        }
                    }
                } header: {
                    groupHeader(.sessions, count: nil)
                }
            }
        }
    }

    /// Centred in the pane. With a quick filter on, it names the filter and offers to drop it;
    /// otherwise it offers the automations the session search leaves out.
    @ViewBuilder
    private var noResults: some View {
        if let filter {
            EmptyState(
                SearchCopy.format("search.empty.filtered \(query) \(filter.filterTitle)"),
                symbol: "line.3.horizontal.decrease.circle",
                placement: .center,
                actionTitle: SearchCopy.string("search.empty.everywhere"),
                action: { self.filter = nil }
            )
        } else {
            EmptyState(
                SearchCopy.format("search.empty \(query)"),
                symbol: "magnifyingglass",
                placement: .center,
                actionTitle: sessionSearch.includesAutomations ? nil : SearchCopy.string("search.empty.automations"),
                action: sessionSearch.includesAutomations ? nil : {
                    sessionSearch.search(text, scope: model.scope, client: model.repository.client, includingAutomations: true)
                }
            )
        }
    }

    // MARK: Sections and rows

    private func entriesSection(_ section: PaletteSection, title: String? = nil, engine: PaletteEngine? = nil) -> some View {
        let group: SearchGroup? = if case .group(let group) = section.kind { group } else { nil }
        let isExpanded = group.map(expanded.contains) ?? false
        let entries = isExpanded ? (engine?.entries(in: group!, for: text) ?? section.entries) : section.entries
        return Section {
            ForEach(entries) { entry in
                row(entry, engine: engine)
            }
            if let group, section.total > section.entries.count, !isExpanded {
                seeAllButton(section.total) {
                    withAnimation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion)) { _ = expanded.insert(group) }
                }
            }
        } header: {
            if let group {
                groupHeader(group, count: group == .actions ? nil : section.total, title: title)
            } else {
                SearchSectionHeader(title: title ?? section.title, symbol: section.kind == .inbox ? "tray.full" : "clock", color: .secondary)
            }
        }
    }

    private func groupHeader(_ group: SearchGroup, count: Int?, title: String? = nil) -> some View {
        SearchSectionHeader(title: title ?? group.title, symbol: group.symbol, color: group.color, count: count)
    }

    private func row(_ entry: PaletteEntry, engine: PaletteEngine?) -> some View {
        Button {
            choose(entry.command, itemID: entry.item?.id)
        } label: {
            SearchResultRow(entry: entry, density: density, showsSpace: showsSpace)
        }
        .modifier(PlainOnMac())
        .itemActions(trailing: rowActions(entry, engine: engine))
        .proLockRedacted(space: entry.item == nil ? nil : entry.space)
    }

    /// The item's actions but "Ouvrir", as swipes, the context menu and VoiceOver actions.
    private func rowActions(_ entry: PaletteEntry, engine: PaletteEngine?) -> [ItemAction] {
        guard let item = entry.item, let engine else { return [] }
        return engine.actions(for: item).dropFirst().compactMap { action in
            guard let symbol = action.symbol else { return nil }
            return ItemAction(action.title, symbol: symbol) { choose(action.command, itemID: item.id) }
        }
    }

    private func seeAllButton(_ count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(SearchCopy.format("search.see_all \(count)"))
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .font(.hub.body)
            .foregroundStyle(Color.hub.tint)
            .frame(minHeight: rowMinimum)
            .contentShape(.rect)
        }
        .modifier(PlainOnMac())
    }

    #if os(iOS)
    private var scopeBar: some View {
        ScopePicker(
            selection: Binding { model.scope.searchKind } set: { model.scope = Scope(searchKind: $0) },
            hiddenAttention: hiddenAttention
        )
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.bottom, Spacing.s)
    }
    #endif

    private var hiddenAttention: [SpaceKind: Int] {
        guard let overview = model.overview.state.value else { return [:] }
        return [.pro: overview.counts.proAttention, .perso: overview.counts.persoAttention]
    }

    // MARK: Behaviour

    private func choose(_ command: PaletteCommand, itemID: String?) {
        if let itemID { recents.opened(itemID) }
        recents.searched(text)
        PalettePerformer.perform(command, model: model, openURL: openURL)
        switch command {
        case .createReminder, .startTimer: text = ""
        default: break
        }
    }

    /// Return in the field: what the first result says (saves a typed reminder).
    /// The keyboard's search key: saves a typed reminder or starts a typed timer; for anything
    /// else it only puts the keyboard away and leaves the results on screen.
    private func submit(_ engine: PaletteEngine) {
        if let first = localSections(engine).first?.entries.first, first.id.hasPrefix("parsed:") {
            choose(first.command, itemID: nil)
        }
        #if os(iOS)
        searchFocused = false
        #endif
    }

    private func runSessionSearch() {
        sessionSearch.search(text, scope: model.scope, client: model.repository.client)
    }

    /// Loads what was never loaded: the index answers from every store's cache.
    private func start(force: Bool = false) async {
        if case .mock = model.mode, text.isEmpty {
            let defaults = UserDefaults.standard
            if let launch = defaults.string(forKey: "HubSearchQuery") { text = launch }
            if let name = defaults.string(forKey: "HubSearchFilter") { filter = SearchGroup(rawValue: name) }
        }
        if let routeQuery, text.isEmpty { text = routeQuery }
        isLoading = true
        defer { isLoading = false }
        await SearchLoader.loadMissing(model, force: force)
        runSessionSearch()
    }
}

@MainActor
enum SearchLoader {
    /// Loads what was never loaded, all at once: the index answers from every store's cache.
    static func loadMissing(_ model: AppModel, force: Bool = false) async {
        await withDiscardingTaskGroup { group in
            if force || model.overview.state.value == nil { group.addTask { await model.overview.refresh() } }
            if force || model.dev.state.value == nil { group.addTask { await model.dev.refresh() } }
            if force || model.reminders.state.value == nil { group.addTask { await model.reminders.refresh() } }
            if force || model.handoffs.state.value == nil { group.addTask { await model.handoffs.refresh() } }
            if force || model.tasks.state.value == nil { group.addTask { await model.tasks.refresh() } }
            if force || model.guides.state.value == nil { group.addTask { await model.guides.refresh() } }
            if force || model.sessions.state.value == nil { group.addTask { await model.sessions.refresh() } }
            if force || model.knowledge.state.value == nil { group.addTask { await model.knowledge.refresh() } }
            if force || model.meals.state(day: .today()).value == nil { group.addTask { await model.meals.refresh() } }
        }
    }
}

extension SearchGroup {
    /// The quick filter's word: "PR", "Sessions", "Rappels", "Recettes".
    var filterTitle: String { SearchCopy.string("search.filter.\(rawValue)") }
}

/// List rows are plain buttons on the Mac, where a default button draws a bezel. On iPhone they
/// keep the row highlight but not the tint, which would colour every title.
private struct PlainOnMac: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.buttonStyle(.plain)
        #else
        content.tint(Color.primary)
        #endif
    }
}

#Preview("Recherche") {
    NavigationStack { SearchRootView(route: .home(query: nil)) }
        .previewEnvironment()
}

#Preview("Recherche, résultats") {
    NavigationStack { SearchRootView(route: .home(query: "rappel appeler le comptable demain 9h")) }
        .previewEnvironment()
}

#Preview("Recherche, sombre") {
    NavigationStack { SearchRootView(route: .home(query: "csv")) }
        .previewEnvironment()
        .preferredColorScheme(.dark)
}
