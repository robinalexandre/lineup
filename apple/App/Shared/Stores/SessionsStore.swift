import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// Sessions (DESIGN §6.7, API §8.3): the filtered list with its pages, the facets behind the
/// filter chips and the footer, each session's header and outline, transcript pages, and
/// search. The default list and every transcript page (main stream and sub-agents) are
/// cached; a filtered list and search results always come from the server.
@Observable @MainActor
final class SessionsStore {
    private(set) var state: Loadable<SessionsPage> = .empty
    private(set) var facets: Loadable<SessionFacets> = .empty
    private(set) var filter = SessionFilter()
    private(set) var isLoadingMore = false
    /// The last `loadMore` failed: the list shows "Réessayer" in place of its skeleton rows.
    private(set) var loadMoreFailed = false
    /// When the list on screen was last read from the server or the cache, for the offline banner.
    private(set) var listCheckedAt: Date?
    private(set) var details: [String: Loadable<SessionDetail>] = [:]
    private(set) var recentSearches: [String]
    /// The transcript each Sessions screen has open on iPhone, by screen (the list, a search
    /// route), so two screens alive at once never push or pop each other's. It belongs in the
    /// router's pane selection (DESIGN §19.3), which the shell does not have yet; held here so
    /// it outlives the screen meanwhile.
    private(set) var selections: [String: TranscriptTarget] = [:]
    /// The Claude plan's windows (API §8.6), read while Sessions is shown; never cached, a
    /// share of the plan is only worth what the hub says now.
    private(set) var planUsage: PlanUsage?
    /// The last read failed; the strip says so with Réessayer.
    private(set) var planUsageError: APIError?
    /// The hub answered `404`: not on this server.
    private(set) var isPlanUsageAbsent = false
    /// Whether the paired hub may serve it (`/about` lists `sessions_usage`).
    @ObservationIgnored var offersPlanUsage: @MainActor () -> Bool = { false }
    @ObservationIgnored var onPlanUsageAbsent: (@MainActor () -> Void)?
    /// Each computer's battery, CPU, memory and disk (API §8.9), read while Sessions is shown.
    private(set) var computers: [ComputerStatus] = []
    private(set) var computersError: APIError?
    private(set) var isComputersAbsent = false
    /// Whether the paired hub may serve it (`/about` lists `computers_status`).
    @ObservationIgnored var offersComputers: @MainActor () -> Bool = { false }
    @ObservationIgnored var onComputersAbsent: (@MainActor () -> Void)?
    /// Whether the paired hub wakes computers and asks them to sleep (`/about` lists `computers_power`).
    @ObservationIgnored var offersComputerPower: @MainActor () -> Bool = { false }
    /// Whether the paired hub serves the computer installer and its codes (`/about` lists
    /// `computers_setup`), for "Ajouter un ordinateur" and "Installer"; the demo too.
    @ObservationIgnored var offersComputerSetup: @MainActor () -> Bool = { false }

    /// Messages per transcript page. Pages sit on fixed bounds (page `k` holds the indexes
    /// `k × size` to `(k + 1) × size − 1`), so each one has a stable cache key.
    let messagePageSize: Int
    /// Sessions per list page.
    let listPageSize: Int

    private let repository: Repository
    private let defaults: UserDefaults
    private var listGeneration = 0
    @ObservationIgnored private var readings: [String: TranscriptReading] = [:]
    @ObservationIgnored private var readingOrder: [String] = []
    private var lastSearches: [String: SessionSearch] = [:]
    private var lastMatches: [String: SessionsPage] = [:]

    static let pageSize = 50
    static let defaultMessagePageSize = 100
    /// The largest page the API gives, used to read a whole stream for find and share.
    static let wholeStreamPageSize = 500
    static let searchPageSize = 20
    private static let recentSearchesKey = "sessions.recentSearches"
    private static let recentSearchesLimit = 8
    private static let readingsLimit = 12

    init(
        repository: Repository, defaults: UserDefaults = .standard, messagePageSize: Int? = nil,
        listPageSize: Int = SessionsStore.pageSize
    ) {
        self.repository = repository
        self.defaults = defaults
        self.messagePageSize = max(1, messagePageSize ?? SessionsLaunch.pageSize ?? Self.defaultMessagePageSize)
        self.listPageSize = max(1, listPageSize)
        recentSearches = defaults.stringArray(forKey: Self.recentSearchesKey) ?? []
    }

    // MARK: List

    func refresh() async {
        listGeneration += 1
        let generation = listGeneration
        let endpoint = Routes.Sessions.list(filter.endpointFilter(), limit: listPageSize)
        let publish: @MainActor @Sendable (Loadable<SessionsPage>) -> Void = { [weak self] value in
            guard let self, self.listGeneration == generation else { return }
            self.state = Self.keepingLoadedPages(of: self.state.value, in: value)
            if let at = value.fetchedAt { self.listCheckedAt = at }
        }
        if filter.isDefault {
            await repository.load(.sessionsList, endpoint, current: state, publish: publish)
        } else {
            await repository.load(endpoint, current: state, publish: publish)
        }
    }

    /// A refresh brings page 1 back; the rows of the later pages already read stay under it, so
    /// the list and its scroll position do not shrink back to 50 rows.
    static func keepingLoadedPages(of old: SessionsPage?, in value: Loadable<SessionsPage>) -> Loadable<SessionsPage> {
        guard let old, let first = value.value, first.nextCursor != nil, old.sessions.count > first.sessions.count,
              let oldest = first.sessions.last?.lastAt
        else { return value }
        let known = Set(first.sessions.map(\.id))
        return value.map { page in
            var merged = page
            merged.sessions += old.sessions.filter { !known.contains($0.id) && ($0.lastAt ?? .distantPast) < oldest }
            merged.nextCursor = old.nextCursor
            return merged
        }
    }

    /// Changes the filter and reloads; the rows of the previous filter are not kept.
    func apply(_ filter: SessionFilter) async {
        guard filter != self.filter else { return }
        self.filter = filter
        state = .empty
        loadMoreFailed = false
        await refresh()
    }

    func loadMore() async {
        guard !isLoadingMore, let page = state.value, let cursor = page.nextCursor else { return }
        isLoadingMore = true
        loadMoreFailed = false
        defer { isLoadingMore = false }
        let generation = listGeneration
        do {
            let next = try await repository.client.send(
                Routes.Sessions.list(filter.endpointFilter(), limit: listPageSize, cursor: cursor))
            guard generation == listGeneration, var merged = state.value else { return }
            let known = Set(merged.sessions.map(\.id))
            merged.sessions += next.sessions.filter { !known.contains($0.id) }
            merged.nextCursor = next.nextCursor
            state = .fresh(merged, at: repository.now())
        } catch {
            guard generation == listGeneration else { return }
            loadMoreFailed = true
        }
    }

    func refreshFacets() async {
        await repository.load(Routes.Sessions.facets(), current: facets) { [weak self] in self?.facets = $0 }
    }

    // MARK: The Claude plan

    /// Shown at all: offered and not found missing.
    var showsPlanUsage: Bool { offersPlanUsage() && !isPlanUsageAbsent }

    /// The plan window closest to its limit now (`five_hour`, `seven_day`), or nil when none
    /// runs: a session row adds its 5-hour share while that window is the tightest.
    var tightestWindow: String? {
        guard showsPlanUsage, case .windows(let windows, _) = planUsage?.state(now: HubClock.now) else { return nil }
        return windows.first?.kind
    }

    func refreshPlanUsage() async {
        guard showsPlanUsage else { return }
        do throws(APIError) {
            planUsage = try await repository.client.send(Routes.Sessions.usage())
            planUsageError = nil
        } catch {
            if error.isNotOnThisServer {
                isPlanUsageAbsent = true
                planUsage = nil
                onPlanUsageAbsent?()
            } else {
                planUsageError = error
            }
        }
    }

    // MARK: A session's PR news and its fix-by-itself switch (hub-api.md §8.14)

    /// The session's PR news and switch; `nil` when the hub has none for it (an older one).
    func ciWatch(_ id: String) async -> CiWatchState? {
        try? await repository.client.send(Routes.Sessions.ciWatch(id))
    }

    /// Turning it on needs a trusted app; the hub refuses otherwise, and the error says why.
    func setCiWatch(_ id: String, enabled: Bool, maxAttempts: Int) async throws(APIError) -> CiWatchState {
        try await repository.client.send(Routes.Sessions.setCiWatch(id, enabled: enabled, maxAttempts: maxAttempts))
    }

    // MARK: Handing a session over, and continuing after a reset (hub-api.md §8.16)

    /// The session's links and what waits for a reset; `nil` when the hub has none (an older one).
    func handover(_ id: String) async -> HandoverState? {
        try? await repository.client.send(Routes.Sessions.handover(id))
    }

    /// A trusted app's, as a start is; the answer is the queued start of the new session.
    func handOff(_ id: String, _ request: HandoffRequest) async throws(APIError) -> RemoteCommandAnswer {
        try await repository.client.send(Routes.Sessions.handOff(id, request))
    }

    func chooseContinuation(_ id: String) async throws(APIError) -> HandoverState {
        try await repository.client.send(Routes.Sessions.chooseContinuation(id))
    }

    func cancelContinuation(_ id: String) async throws(APIError) -> HandoverState {
        try await repository.client.send(Routes.Sessions.cancelContinuation(id))
    }

    func setContinueAfterReset(_ on: Bool) async throws(APIError) {
        _ = try await repository.client.send(Routes.Sessions.setContinueAfterReset(on))
    }

    // MARK: A session's dev servers (hub-api.md §8.15)

    /// The ports the session's programs listen on; `nil` when the hub has none (an older one).
    func devServers(_ id: String) async -> SessionDevServers? {
        try? await repository.client.send(Routes.Sessions.devServers(id))
    }

    /// A trusted app's; the runner ends the process and the next read says so.
    func stopDevServer(_ id: String, port: Int) async throws(APIError) {
        _ = try await repository.client.send(Routes.Sessions.stopDevServer(id, port: port))
    }

    // MARK: The computers

    var showsComputers: Bool { offersComputers() && !isComputersAbsent }

    func refreshComputers() async {
        guard showsComputers else { return }
        do throws(APIError) {
            computers = try await repository.client.send(Routes.Sessions.computers()).computers
            computersError = nil
        } catch {
            if error.isNotOnThisServer {
                isComputersAbsent = true
                computers = []
                onComputersAbsent?()
            } else {
                computersError = error
            }
        }
    }

    /// Wakes the computer the way the `wake_device` tool does (API §8.9); up to 90 s.
    func wake(_ machine: String) async throws(APIError) -> WakeResult {
        let result = try await repository.client.send(Routes.Sessions.wake(machine))
        await refreshComputers()
        return result
    }

    /// Asks the computer's runner to put it to sleep; `confirmed` when the user said yes although
    /// a session runs there.
    func sleep(_ machine: String, confirmed: Bool) async throws(APIError) -> SleepRequest? {
        let answer = try await repository.client.send(Routes.Sessions.sleep(machine, confirmed: confirmed))
        await refreshComputers()
        return answer.sleep
    }

    // MARK: One session

    func detail(_ id: String) -> Loadable<SessionDetail> {
        details[id] ?? .empty
    }

    func loadDetail(_ id: String) async {
        await repository.load(.session(id: id), Routes.Sessions.get(id), current: detail(id)) { [weak self] in
            self?.details[id] = $0
        }
    }

    /// Forgets a session the server no longer has, and reloads the list without it.
    func forget(_ id: String) async {
        details[id] = nil
        readings = readings.filter { !$0.key.hasPrefix("\(id)/") }
        selections = selections.filter { $0.value.sessionID != id }
        await refresh()
    }

    func selection(for screen: String) -> TranscriptTarget? {
        selections[screen]
    }

    func select(_ target: TranscriptTarget?, for screen: String) {
        selections[screen] = target
    }

    /// Changes a session wherever the store shows it: its detail and its row in the list. For a
    /// write shown before the hub answers (`PrLinksStore`).
    func change(_ id: String, _ change: (inout SessionSummary) -> Void) {
        if let detail = details[id] {
            details[id] = detail.updating { change(&$0.session) }
        }
        state = state.updating { page in
            guard let index = page.sessions.firstIndex(where: { $0.id == id }) else { return }
            change(&page.sessions[index])
        }
    }

    /// The summary of a session from whatever is already known: its detail, the list, or nothing.
    func summary(_ id: String) -> SessionSummary? {
        details[id]?.value?.session ?? state.value?.sessions.first { $0.id == id }
    }

    // MARK: Transcript pages

    func page(of index: Int) -> Int { max(0, index) / messagePageSize }

    /// One page of a stream on its fixed bounds, cached under its number so a transcript read
    /// once (to its end, sub-agents included) reads again offline.
    func messages(_ id: String, stream: String = "main", page: Int) async throws(APIError) -> MessagesPage {
        let limit = messagePageSize
        let anchor: Routes.Sessions.Anchor? = page == 0 ? nil : .after(page * limit - 1)
        let endpoint = Routes.Sessions.messages(id, stream: stream, anchor: anchor, limit: limit)
        let key = CacheKey.sessionMessages(id: cacheID(id, stream: stream), page: page)
        do {
            return try await repository.fetch(key, endpoint).value
        } catch where error.isConnectivity {
            guard let cached = await repository.cached(key, as: MessagesPage.self) else { throw error }
            return cached.value
        }
    }

    /// The page that holds `index` (the first page without one).
    func messages(_ id: String, stream: String = "main", around index: Int?) async throws(APIError) -> MessagesPage {
        try await messages(id, stream: stream, page: index.map(page(of:)) ?? 0)
    }

    /// Up to 500 messages before or after an index, uncached: what find and share read to cover
    /// the whole stream.
    func messages(_ id: String, stream: String, span anchor: Routes.Sessions.Anchor) async throws(APIError) -> MessagesPage {
        try await repository.client.send(
            Routes.Sessions.messages(id, stream: stream, anchor: anchor, limit: Self.wholeStreamPageSize))
    }

    /// Main-stream pages keep the session id; a sub-agent's add its stream, and a page size other
    /// than the default (mock runs only) adds the size, so no two layouts share a file.
    private func cacheID(_ id: String, stream: String) -> String {
        var parts = [id]
        if stream != "main" { parts.append(stream) }
        if messagePageSize != Self.defaultMessagePageSize { parts.append("l\(messagePageSize)") }
        return parts.joined(separator: ".")
    }

    // MARK: Reading position

    /// What a transcript showed and where it was read, so a rebuilt detail (the panes merging or
    /// splitting, a return from a sub-agent) comes back at the same message (DESIGN §19.5).
    func reading(for target: TranscriptTarget) -> TranscriptReading? {
        readings[target.id]
    }

    func keep(messages: [Message], total: Int, for target: TranscriptTarget) {
        var reading = readings[target.id] ?? TranscriptReading()
        reading.messages = messages
        reading.total = total
        store(reading, for: target)
    }

    func keep(position: Int?, for target: TranscriptTarget) {
        guard var reading = readings[target.id], reading.position != position else { return }
        reading.position = position
        store(reading, for: target)
    }

    private func store(_ reading: TranscriptReading, for target: TranscriptTarget) {
        readings[target.id] = reading
        readingOrder.removeAll { $0 == target.id }
        readingOrder.append(target.id)
        while readingOrder.count > Self.readingsLimit {
            readings[readingOrder.removeFirst()] = nil
        }
    }

    // MARK: Search

    func search(
        _ query: SessionSearchQuery, includeAutomations: Bool, cursor: String? = nil
    ) async throws(APIError) -> SessionSearch {
        let kind: SessionKindFilter = includeAutomations ? .all : filter.kind
        let endpoint = Routes.Sessions.search(
            query.text, in: query.scope.endpointScope, filter: query.endpointFilter(kind: kind), limit: Self.searchPageSize,
            cursor: cursor)
        let result = try await repository.client.send(endpoint)
        if cursor == nil { lastSearches[Self.searchKey(query, kind: kind)] = result }
        return result
    }

    /// A search of tokens only (`repo:widgets sur:mac`) has nothing to look for in the text: it
    /// is the list under those filters, a page at a time.
    func sessions(
        matching query: SessionSearchQuery, includeAutomations: Bool, cursor: String? = nil
    ) async throws(APIError) -> SessionsPage {
        let kind: SessionKindFilter = includeAutomations ? .all : filter.kind
        let page = try await repository.client.send(
            Routes.Sessions.list(query.endpointFilter(kind: kind), limit: Self.searchPageSize, cursor: cursor))
        if cursor == nil { lastMatches[Self.searchKey(query, kind: kind)] = page }
        return page
    }

    /// The last first page of the same tokens-only search in this run, shown while it is asked again.
    func lastMatching(_ query: SessionSearchQuery, includeAutomations: Bool) -> SessionsPage? {
        lastMatches[Self.searchKey(query, kind: includeAutomations ? .all : filter.kind)]
    }

    /// The next page of results under the ones shown.
    func searchMore(
        _ query: SessionSearchQuery, includeAutomations: Bool, after shown: SessionSearch
    ) async throws(APIError) -> SessionSearch {
        guard let cursor = shown.nextCursor else { return shown }
        let next = try await search(query, includeAutomations: includeAutomations, cursor: cursor)
        var merged = shown
        let known = Set(shown.results.map(\.id))
        merged.results += next.results.filter { !known.contains($0.id) }
        merged.nextCursor = next.nextCursor
        lastSearches[Self.searchKey(query, kind: includeAutomations ? .all : filter.kind)] = merged
        return merged
    }

    /// The last answer to the same search in this run, shown while it is asked again.
    func lastSearch(_ query: SessionSearchQuery, includeAutomations: Bool) -> SessionSearch? {
        lastSearches[Self.searchKey(query, kind: includeAutomations ? .all : filter.kind)]
    }

    private static func searchKey(_ query: SessionSearchQuery, kind: SessionKindFilter) -> String {
        "\(kind.rawValue)|\(query.scope.rawValue)|\(query.text)|\(query.repo ?? "")|\(query.branch ?? "")|\(query.machine ?? "")|\(query.before?.description ?? "")|\(query.after?.description ?? "")"
    }

    func remember(search text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var recents = recentSearches.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        recents.insert(trimmed, at: 0)
        recentSearches = Array(recents.prefix(Self.recentSearchesLimit))
        defaults.set(recentSearches, forKey: Self.recentSearchesKey)
    }

    func clearRecentSearches() {
        recentSearches = []
        defaults.removeObject(forKey: Self.recentSearchesKey)
    }
}

/// The loaded window of a transcript and the message at the top of the screen.
struct TranscriptReading: Sendable {
    var messages: [Message] = []
    var total = 0
    var position: Int?
}

/// The filter chips of the list: kind, repo, computer and period (DESIGN §6.7).
struct SessionFilter: Hashable, Sendable {
    enum Period: String, Hashable, Sendable, CaseIterable {
        case week
        case month
        case all

        var days: Int? {
            switch self {
            case .week: 7
            case .month: 30
            case .all: nil
            }
        }
    }

    var kind: SessionKindFilter = .interactive
    var repo: String?
    var machine: String?
    var period: Period = .all
    /// Only the archived sessions (`sessions_manage`); the list leaves them out otherwise.
    var archivedOnly = false

    var isDefault: Bool { self == SessionFilter() }

    /// Anything narrower than "interactive sessions, all of them".
    var narrowsBeyondKind: Bool { repo != nil || machine != nil || period != .all || archivedOnly }

    func endpointFilter(today: LocalDay = HubClock.today(in: .current)) -> Routes.Sessions.Filter {
        Routes.Sessions.Filter(
            kind: kind, repo: repo, machine: machine,
            from: period.days.map { today.adding(days: -($0 - 1)).description }, archivedOnly: archivedOnly)
    }
}

/// What the search field holds, split into its words and its tokens: `repo:widgets`,
/// `branche:feat/x`, `sur:mac`, `avant:2026-11-01`, `après:2026-10-01` (DESIGN §6.7).
struct SessionSearchQuery: Hashable, Sendable {
    enum Scope: String, Hashable, Sendable, CaseIterable {
        case all
        case titles
        case messages

        var endpointScope: Routes.Sessions.SearchScope {
            switch self {
            case .all: .all
            case .titles: .titles
            case .messages: .messages
            }
        }
    }

    enum Token: String, CaseIterable, Sendable {
        case repo
        case branch = "branche"
        case machine = "sur"
        case before = "avant"
        case after = "après"
    }

    var text: String
    var scope: Scope
    var repo: String?
    var branch: String?
    var machine: String?
    var before: LocalDay?
    var after: LocalDay?

    /// A date token that is not a date (`avant:hier`) stays a word of the search, so it is
    /// visibly searched for instead of silently dropped.
    init(_ raw: String, scope: Scope = .all) {
        self.scope = scope
        var words: [Substring] = []
        for word in raw.split(whereSeparator: \.isWhitespace) {
            guard let colon = word.firstIndex(of: ":"), colon != word.startIndex else {
                words.append(word)
                continue
            }
            let name = word[..<colon].lowercased()
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            let value = String(word[word.index(after: colon)...])
            guard !value.isEmpty else {
                words.append(word)
                continue
            }
            switch name {
            case "repo", "depot": repo = value
            case "branche", "branch": branch = value
            case "sur", "on": machine = value.lowercased()
            case "avant", "before":
                if let day = LocalDay(value) { before = day } else { words.append(word) }
            case "apres", "after":
                if let day = LocalDay(value) { after = day } else { words.append(word) }
            default: words.append(word)
            }
        }
        text = words.joined(separator: " ")
    }

    var hasWords: Bool { !text.isEmpty }
    var hasTokens: Bool { repo != nil || branch != nil || machine != nil || before != nil || after != nil }

    /// Both date tokens are exclusive (`après:2026-10-01` starts on 2 October), the API's
    /// `from` and `to` inclusive.
    func endpointFilter(kind: SessionKindFilter) -> Routes.Sessions.Filter {
        Routes.Sessions.Filter(
            kind: kind, repo: repo, machine: machine, branch: branch, from: after.map { $0.adding(days: 1).description },
            to: before.map { $0.adding(days: -1).description })
    }
}
