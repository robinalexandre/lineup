import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The calls the search results make, built by the screen from the store.
struct SessionSearching {
    /// The kind the list is filtered on, which a search follows unless it includes automations.
    let kind: SessionKindFilter
    let search: @MainActor (SessionSearchQuery, Bool) async throws(APIError) -> SessionSearch
    let searchMore: @MainActor (SessionSearchQuery, Bool, SessionSearch) async throws(APIError) -> SessionSearch
    let lastSearch: @MainActor (SessionSearchQuery, Bool) -> SessionSearch?
    let lastMatching: @MainActor (SessionSearchQuery, Bool) -> SessionsPage?
    let matching: @MainActor (SessionSearchQuery, Bool, String?) async throws(APIError) -> SessionsPage

    @MainActor init(store: SessionsStore) {
        kind = store.filter.kind
        search = { (query, all) async throws(APIError) in try await store.search(query, includeAutomations: all) }
        searchMore = { (query, all, shown) async throws(APIError) in
            try await store.searchMore(query, includeAutomations: all, after: shown)
        }
        lastSearch = { query, all in store.lastSearch(query, includeAutomations: all) }
        lastMatching = { query, all in store.lastMatching(query, includeAutomations: all) }
        matching = { (query, all, cursor) async throws(APIError) in
            try await store.sessions(matching: query, includeAutomations: all, cursor: cursor)
        }
    }
}

/// Results of a search over every session (DESIGN §6.7): "12 résultats dans 5 sessions", then
/// each session with up to three snippets, the hit in a tinted semibold run. Later pages load
/// when the last result shows. A query of tokens only lists the sessions those tokens name.
struct SessionSearchResults: View {
    let query: SessionSearchQuery
    @Binding var scope: SessionSearchQuery.Scope
    @Binding var selection: TranscriptTarget?
    let searching: SessionSearching
    var onPick: () -> Void = {}

    @State private var phase: Phase = .loading
    @State private var includeAutomations = false
    @State private var isLoadingMore = false
    @State private var loadMoreFailed = false

    enum Phase {
        case loading
        case loaded(SessionSearch)
        case matching(SessionsPage)
        case failed(APIError)
    }

    private struct Key: Hashable {
        var query: SessionSearchQuery
        var includeAutomations: Bool
        var kind: SessionKindFilter
    }

    var body: some View {
        SessionsSelectableList(selection: $selection) {
            SessionsScopeRow(scope: $scope)
            content
        }
        .onAppear {
            if query.hasWords, let last = searching.lastSearch(query, includeAutomations) {
                phase = .loaded(last)
            } else if !query.hasWords, let last = searching.lastMatching(query, includeAutomations) {
                phase = .matching(last)
            }
        }
        .task(id: Key(query: query, includeAutomations: includeAutomations, kind: searching.kind)) {
            await run()
        }
        .onChange(of: selection) { _, new in if new != nil { onPick() } }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            SessionsSkeletonRows(count: 4)
        case .failed(let error):
            let errorCase = SessionsCopy.errorCase(error)
            EmptyState(
                ErrorCopy.message(for: errorCase), symbol: ErrorCopy.symbol(for: errorCase),
                actionTitle: ErrorCopy.isRetryable(errorCase) ? CommonCopy.retry : nil, actionSymbol: "arrow.clockwise"
            ) { Task { await run(debounce: false) } }
            .sessionsPlainRow()
        case .loaded(let search):
            if search.results.isEmpty {
                noResult
            } else {
                Section {
                    ForEach(search.results) { result in
                        resultRows(result, isLast: result.id == search.results.last?.id, in: search)
                    }
                    if search.nextCursor != nil {
                        if loadMoreFailed {
                            SessionsRetryRow { Task { await loadMore(after: search) } }
                        } else {
                            SessionsSkeletonRows(count: 2)
                        }
                    }
                } header: {
                    resultsHeader(header(search))
                        .contentTransition(.numericText())
                }
            }
        case .matching(let page):
            if page.sessions.isEmpty {
                noResult
            } else {
                Section {
                    ForEach(page.sessions) { session in
                        SessionLinkRow(session: session)
                            .onAppear {
                                if session.id == page.sessions.last?.id, page.nextCursor != nil, !loadMoreFailed {
                                    Task { await loadMoreMatching(after: page) }
                                }
                            }
                    }
                    if page.nextCursor != nil {
                        if loadMoreFailed {
                            SessionsRetryRow { Task { await loadMoreMatching(after: page) } }
                        } else {
                            SessionsSkeletonRows(count: 2)
                        }
                    }
                } header: {
                    resultsHeader(SessionsCopy.string("sessions.search.matching"))
                }
            }
        }
    }

    /// An explicit colour: a section header fades a hierarchical `.secondary` a second time.
    private func resultsHeader(_ text: String) -> some View {
        Text(text)
            .font(Font.hub.footnote.weight(.semibold))
            .foregroundStyle(Color.secondary)
            .textCase(nil)
    }

    @ViewBuilder
    private func resultRows(_ result: SessionSearchResult, isLast: Bool, in search: SessionSearch) -> some View {
        SessionLinkRow(session: result.session, showsLastPrompt: false)
            .onAppear {
                if isLast, search.nextCursor != nil, !loadMoreFailed { Task { await loadMore(after: search) } }
            }
        ForEach(result.hits) { hit in
            SessionListLink(target: target(for: hit, in: result.session)) {
                SearchHitRow(hit: hit, agent: result.session.agent)
            }
            .listRowSeparator(.hidden, edges: .top)
        }
    }

    private func target(for hit: SearchHit, in session: SessionSummary) -> TranscriptTarget {
        hit.stream == "main"
            ? .session(session.id, message: hit.index)
            : TranscriptTarget(sessionID: session.id, stream: hit.stream, message: hit.index)
    }

    private var noResult: some View {
        let key: String.LocalizationValue = !query.hasWords
            ? "sessions.empty.filtered"
            : query.scope == .titles ? "sessions.search.no_result.titles \(query.text)" : "sessions.search.no_result \(query.text)"
        return EmptyState(
            SessionsCopy.string(key),
            symbol: "magnifyingglass",
            actionTitle: !includeAutomations && searching.kind == .interactive
                ? SessionsCopy.string("sessions.search.include_automations") : nil,
            actionSymbol: "gearshape.2"
        ) { includeAutomations = true }
        .sessionsPlainRow()
    }

    private func header(_ search: SessionSearch) -> String {
        if search.totalMessages == 0 {
            return SessionsCopy.string("sessions.search.title_matches \(search.totalSessions)")
        }
        let results = SessionsCopy.string("sessions.search.results \(search.totalMessages)")
        let sessions = SessionsCopy.string("sessions.search.in_sessions \(search.totalSessions)")
        return "\(results) \(sessions)"
    }

    private func run(debounce: Bool = true) async {
        switch phase {
        case .loaded where query.hasWords, .matching where !query.hasWords: break
        default: phase = .loading
        }
        if debounce {
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        }
        do {
            let next: Phase
            if query.hasWords {
                next = .loaded(try await searching.search(query, includeAutomations))
            } else {
                next = .matching(try await searching.matching(query, includeAutomations, nil))
            }
            guard !Task.isCancelled else { return }
            loadMoreFailed = false
            withAnimation(.default) { phase = next }
        } catch {
            guard !Task.isCancelled, error != .cancelled else { return }
            phase = .failed(error)
        }
    }

    private func loadMore(after shown: SessionSearch) async {
        guard !isLoadingMore else { return }
        isLoadingMore = true
        loadMoreFailed = false
        defer { isLoadingMore = false }
        do {
            let merged = try await searching.searchMore(query, includeAutomations, shown)
            guard case .loaded(let current) = phase, current.q == shown.q else { return }
            phase = .loaded(merged)
        } catch {
            loadMoreFailed = true
        }
    }

    private func loadMoreMatching(after shown: SessionsPage) async {
        guard !isLoadingMore, let cursor = shown.nextCursor else { return }
        isLoadingMore = true
        loadMoreFailed = false
        defer { isLoadingMore = false }
        do {
            let next = try await searching.matching(query, includeAutomations, cursor)
            guard case .matching(let current) = phase, current.nextCursor == cursor else { return }
            var merged = current
            let known = Set(current.sessions.map(\.id))
            merged.sessions += next.sessions.filter { !known.contains($0.id) }
            merged.nextCursor = next.nextCursor
            phase = .matching(merged)
        } catch {
            loadMoreFailed = true
        }
    }
}

/// "Tout · Titres · Messages" as the first row of the search content, full width: on iPhone the
/// bar's own scope bar floats over the results (DESIGN §19.2 rule 4), and on the Mac the
/// toolbar's hides as soon as the field loses the focus, so the list column draws its own.
struct SessionsScopeRow: View {
    @Binding var scope: SessionSearchQuery.Scope

    var body: some View {
        Picker(selection: $scope) {
            ForEach(SessionSearchQuery.Scope.allCases, id: \.self) { scope in
                Text(SessionsCopy.scope(scope)).tag(scope)
            }
        } label: {
            Text(SessionsCopy.string("sessions.search.scope"))
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: .infinity)
        .sensoryFeedback(.selection, trigger: scope)
        .listRowInsets(EdgeInsets(top: Spacing.xs, leading: Spacing.screenMargin, bottom: Spacing.s, trailing: Spacing.screenMargin))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        #if os(macOS)
        .selectionDisabled()
        #endif
    }
}

/// One snippet under its session: "Toi · 14:02", then the text with the hit highlighted.
struct SearchHitRow: View {
    let hit: SearchHit
    var agent: String?
    private let ages = RelativeAge()

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: hit.role == .user ? "person.fill" : "sparkle")
                    .imageScale(.small)
                    .foregroundStyle(.tertiary)
                Text(label)
            }
            .font(Font.hub.meta.weight(.medium))
            .foregroundStyle(Color.hub.rowSecondary)
            Text(snippet)
                .font(.hub.rowContext)
                .foregroundStyle(Color.hub.rowSecondary)
                .lineLimit(3)
        }
        .padding(.leading, Spacing.l)
        .padding(.vertical, Spacing.xs)
        .overlay(alignment: .leading) {
            Capsule()
                .fill(Color.hub.tint.opacity(0.35))
                .frame(width: SessionsMetrics.snippetRule)
                .padding(.vertical, Spacing.xs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(label), \(HighlightedText(marked: SessionsCopy.plainSnippet(hit.snippet)).plain)"))
        .accessibilityHint(Text(SessionsCopy.string("sessions.search.hit.hint")))
    }

    private var label: String {
        let role = SessionsCopy.role(hit.role, inAgent: hit.stream != "main", agent: agent)
        guard let ts = hit.ts else { return role }
        return "\(role) · \(ages.clock(ts))"
    }

    private var snippet: AttributedString {
        var result = AttributedString()
        for run in HighlightedText(marked: SessionsCopy.plainSnippet(hit.snippet)).runs {
            var piece = SessionsCopy.redacted(run.text)
            if run.isMatch {
                piece.foregroundColor = Color.hub.tint
                piece.font = Font.hub.rowContext.weight(.semibold)
            }
            result += piece
        }
        return result
    }
}

/// An active but empty search: recent searches, the search tokens, and the five latest sessions.
struct SessionSearchHome: View {
    @Binding var query: String
    @Binding var scope: SessionSearchQuery.Scope
    @Binding var selection: TranscriptTarget?
    let recents: [String]
    let clearRecents: () -> Void
    let suggestions: [String]
    let latest: [SessionSummary]

    var body: some View {
        SessionsSelectableList(selection: $selection) {
            SessionsScopeRow(scope: $scope)
            if !recents.isEmpty {
                Section {
                    ForEach(recents, id: \.self) { recent in
                        Button {
                            query = recent
                        } label: {
                            Label {
                                Text(recent).foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "clock.arrow.circlepath").foregroundStyle(Color.hub.rowSecondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: HubSize.touchTarget, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    HStack {
                        Text(SessionsCopy.string("sessions.search.recent")).hubSectionHeaderStyle()
                        Spacer()
                        Button(SessionsCopy.string("sessions.search.recent.clear"), action: clearRecents)
                            .font(.hub.footnote)
                            .buttonStyle(.borderless)
                            .tint(Color.hub.tint)
                    }
                }
            }
            Section {
                tokens
                    .sessionsPlainRow()
            } header: {
                Text(SessionsCopy.string("sessions.search.tokens")).hubSectionHeaderStyle()
            }
            if !latest.isEmpty {
                Section {
                    ForEach(latest) { session in
                        SessionLinkRow(session: session)
                    }
                } header: {
                    Text(SessionsCopy.string("sessions.search.latest")).hubSectionHeaderStyle()
                }
            }
        }
    }

    private var tokens: some View {
        FlowLayout(spacing: Spacing.s, lineSpacing: Spacing.s) {
            ForEach(suggestions, id: \.self) { token in
                Button {
                    append(token)
                } label: {
                    Chip(token, symbol: "plus", tone: .tint, monospaced: true)
                        .frame(minHeight: HubSize.touchTarget)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(SessionsCopy.string("sessions.search.token.add \(token)"))
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.xs)
    }

    /// One example of each token, from the facets and the latest sessions.
    static func suggestions(facets: SessionFacets?, sessions: [SessionSummary], today: LocalDay = HubClock.today(in: .current)) -> [String] {
        let repo = facets?.repos.first?.repo ?? "widgets"
        let machine = facets?.machines.first ?? "mac"
        let branch = sessions.compactMap(\.branch).first { $0 != "main" } ?? "feat/x"
        let firstOfMonth = LocalDay(year: today.year, month: today.month, day: 1)
        return ["repo:\(repo)", "branche:\(branch)", "sur:\(machine)", "avant:\(firstOfMonth.description)"]
    }

    private func append(_ token: String) {
        let base = query.trimmingCharacters(in: .whitespaces)
        query = base.isEmpty ? "\(token) " : "\(base) \(token) "
    }
}
