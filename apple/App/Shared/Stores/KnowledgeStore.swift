import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// Savoir (DESIGN §7.12): the graph, the fiches opened, the selection and the fiches visited,
/// the filters (remembered per device), and the search (local at once, the server's 250 ms later).
@Observable @MainActor
final class KnowledgeStore {
    enum ViewMode: String, Codable, Sendable, CaseIterable {
        case map, list
    }

    /// What the map should do next; the map reads it and moves the camera.
    struct CameraRequest: Equatable, Sendable {
        enum Move: Equatable, Sendable {
            case flyTo(String)
            case frame([String])
            case overview
            case group(String)
        }

        let id = UUID()
        var move: Move
    }

    /// The last graph change worth a toast: "Carte mise à jour · 3 nouvelles fiches".
    struct Update: Equatable, Sendable {
        let id = UUID()
        var newNotes: Int
    }

    private(set) var state: Loadable<KBGraphResponse> = .empty
    private(set) var graph: KnowledgeGraph?
    /// Where the nodes were before the last graph change, for the 600 ms move to their new places.
    private(set) var previousPositions: [String: Vec3] = [:]
    private(set) var graphChangedAt: Date?
    private(set) var lastUpdate: Update?
    private(set) var notes: [String: Loadable<KBNoteDetail>] = [:]
    /// When the graph shown was last confirmed by the server: the offline banner's time.
    private(set) var dataDate: Date?

    var selection: String? {
        didSet {
            guard selection != oldValue, let selection else { return }
            if !isWalkingTrail { trail.visit(selection) }
        }
    }

    private(set) var trail = VisitTrail()
    private var isWalkingTrail = false
    var cameraRequest: CameraRequest?
    /// How tall the iPhone fiche sheet opens: large from "Ouvrir la fiche", medium from a row of
    /// Liste (the peek would only repeat the row's title).
    enum SheetRequest: Equatable, Sendable { case medium, large }
    var sheetRequest: SheetRequest?
    /// The neighbour `]` / `[` moved to, before Return opens it.
    var focusedNeighbour: String?

    var filter = KBFilter() { didSet { persist() } }
    var colorMode: KBColorMode = .type { didSet { persist() } }
    var linkMode: KBLinkMode = .links { didSet { persist() } }
    var sort: KBSort = .byGroup { didSet { persist() } }
    var groupsMode: KBGroupsMode = .byTopic { didSet { persist() } }
    /// Carte or Liste. With VoiceOver or Switch Control running the choice is remembered apart,
    /// Liste first (DESIGN §7.12.13), so one assisted session does not change the ordinary one.
    var viewMode: ViewMode {
        get { isAssistive ? assistiveViewMode : ordinaryViewMode }
        set {
            if isAssistive { assistiveViewMode = newValue } else { ordinaryViewMode = newValue }
        }
    }

    /// Set by the screen while VoiceOver or Switch Control runs.
    var isAssistive = false
    private var ordinaryViewMode: ViewMode = .map { didSet { persist() } }
    private var assistiveViewMode: ViewMode = .list { didSet { persist() } }

    var searchText = "" {
        didSet {
            guard searchText != oldValue else { return }
            scheduleServerSearch()
        }
    }

    private(set) var serverSearch: Loadable<KBSearchResults> = .empty
    private var searchTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var noteGraphRevs: [String: String] = [:]

    private let repository: Repository
    private let defaults: UserDefaults?
    private static let defaultsKey = "knowledge.display"

    init(repository: Repository, defaults: UserDefaults? = KnowledgeStore.defaultStorage) {
        self.repository = repository
        self.defaults = defaults
        restore()
        Self.forgetVideos()
    }

    // MARK: Videos

    /// Where the videos opened from a fiche are written, for the player and the share sheet.
    /// Emptied when the store is made (the app's start) and at an unpairing.
    static let savedVideos = FileManager.default.temporaryDirectory.appending(path: "kb-videos", directoryHint: .isDirectory)

    static func forgetVideos() {
        try? FileManager.default.removeItem(at: savedVideos)
    }

    /// A video of a fiche on disk: fetched with the token, which the system player cannot send.
    func savedVideo(_ media: KBMedia, note: String) async throws -> URL {
        let ending =
            switch media.mime {
            case "video/quicktime": "mov"
            case "video/webm": "webm"
            default: "mp4"
            }
        let digest = ImageStore.cacheName(for: media, note: note).prefix { $0 != "." }
        let url = Self.savedVideos.appending(path: "\(digest).\(ending)", directoryHint: .notDirectory)
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { return url }
        let data = try await repository.client.send(Routes.Knowledge.media(media, note: note))
        let folder = Self.savedVideos
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }.value
        return url
    }

    /// Mock mode starts from defaults every time, so screenshots do not depend on the last run.
    static var defaultStorage: UserDefaults? {
        ProcessInfo.processInfo.arguments.contains("-HubMock") ? nil : .standard
    }

    // MARK: Loading

    func refresh() async {
        await repository.load(.knowledgeGraph, Routes.Knowledge.graph(), current: state) { value in
            self.publish(value)
        }
    }

    /// Builds the graph again even at the same `rev`: the hub's assistant name, learnt after a
    /// first read, changes which root some notes decode to (`KBRoot.assistantName`).
    func rebuild() async {
        graph = nil
        await refresh()
    }

    // MARK: Notes from the coding sessions (hub-api.md §14.8)

    /// The notes on one subject the night brought together, the latest first.
    private(set) var merges: [KBNoteMerge] = []

    func loadMerges() async {
        guard let found = try? await repository.client.send(Routes.Knowledge.merges()) else { return }
        merges = found.merges
    }

    func undo(_ merge: KBNoteMerge) async throws(APIError) {
        merges = try await repository.client.send(Routes.Knowledge.undoMerge(merge.id)).merges
    }

    /// Where the server's own notes from the coding sessions stand; `nil` on a hub without them.
    private(set) var sessionNotes: KBSessionNotes?

    func loadSessionNotes() async {
        guard let found = try? await repository.client.send(Routes.Knowledge.sessionNotes()) else { return }
        sessionNotes = found
    }

    /// False when the hub did not take the choice: what is shown stays as it was.
    func chooseSessionNotes(_ choice: KBSessionNotesChoice) async -> Bool {
        guard let after = try? await repository.client.send(Routes.Knowledge.chooseSessionNotes(choice)) else { return false }
        sessionNotes = after
        return true
    }

    /// The limits as the user is moving them, shown at once and sent when they settle.
    private(set) var movedLimits = KBSessionNotesChoice.LimitValues()
    private var limitsSend: Task<Void, Never>?

    /// A stepper held down or a wheel turning is one change for the hub. Kept by the store, so
    /// a screen left at once does not lose it. `failed`: the hub did not take them.
    func moveLimits(_ change: KBSessionNotesChoice.LimitValues, failed: @escaping @MainActor () -> Void) {
        movedLimits = movedLimits.merging(change)
        limitsSend?.cancel()
        limitsSend = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            let saved = await chooseSessionNotes(KBSessionNotesChoice(limits: .set(movedLimits)))
            // Moved again meanwhile: the next send carries these too.
            guard !Task.isCancelled else { return }
            movedLimits = .init()
            if !saved { failed() }
        }
    }

    func resetLimits() async -> Bool {
        limitsSend?.cancel()
        movedLimits = .init()
        return await chooseSessionNotes(KBSessionNotesChoice(limits: .defaults))
    }

    /// False when the hub refused. One already running is not a refusal: it is shown running.
    func runSessionNotes() async -> Bool {
        do throws(APIError) {
            sessionNotes = try await repository.client.send(Routes.Knowledge.runSessionNotes())
            return true
        } catch {
            await loadSessionNotes()
            return sessionNotes?.running == true
        }
    }

    /// Reads where the notes stand until the run under way is over.
    func followSessionNotes() async {
        while sessionNotes?.running == true {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            await loadSessionNotes()
        }
    }

    /// Pull to refresh and ⌘R: ask the hub to read kb again, then reload.
    func requestRefresh() async {
        _ = try? await repository.client.send(Routes.refresh([.kb]))
        await refresh()
    }

    private func publish(_ value: Loadable<KBGraphResponse>) {
        let old = graph
        state = value
        if let date = value.fetchedAt { dataDate = date }
        guard let response = value.value else {
            graph = nil
            return
        }
        guard old?.graph.rev != response.graph.rev else { return }
        let next = KnowledgeGraph(response.graph)
        if let old, old.hasLayout {
            previousPositions = Dictionary(old.nodes.indices.map { (old.nodes[$0].id, old.positions[$0]) }, uniquingKeysWith: { a, _ in a })
            let changedAt = Date.now
            graphChangedAt = changedAt
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.6))
                if self?.graphChangedAt == changedAt { self?.graphChangedAt = nil }
            }
            let added = next.newIDs(since: old).count
            lastUpdate = Update(newNotes: added)
        }
        graph = next
        if let selection, next.index(of: selection) == nil {
            self.selection = nil
            trail.remove(selection)
        }
    }

    /// Opens a fiche's text: from the cache when its revision and the graph's are unchanged,
    /// else from the server, then its neighbours quietly (8 at most) so walking stays instant.
    func load(note id: String) async {
        let node = graph?.node(id)
        if let node, let graphRev = graph?.graph.rev, notes[id]?.value == nil,
            let cached = await repository.cached(.knowledgeNote(id: id), as: KBNoteDetail.self),
            cached.value.note.rev == node.rev,
            noteGraphRevs[id] == graphRev || (cached.etag?.contains(graphRev) ?? false)
        {
            notes[id] = .cached(cached.value, at: cached.checkedAt)
            prefetchNeighbours(of: id)
            return
        }
        await repository.load(.knowledgeNote(id: id), Routes.Knowledge.note(id), current: notes[id] ?? .empty) { value in
            self.notes[id] = value
        }
        if notes[id]?.isFresh == true, let rev = graph?.graph.rev { noteGraphRevs[id] = rev }
        if notes[id]?.error == .notFound { await noteGone(id) }
        prefetchNeighbours(of: id)
    }

    private(set) var goneNote: Update?

    private func noteGone(_ id: String) async {
        notes[id] = nil
        if selection == id { selection = nil }
        trail.remove(id)
        goneNote = Update(newNotes: 0)
        await refresh()
    }

    private func prefetchNeighbours(of id: String) {
        guard let graph else { return }
        let ids = graph.prefetchIDs(for: id).filter { notes[$0]?.value == nil }
        guard !ids.isEmpty else { return }
        let repository = self.repository
        prefetchTask?.cancel()
        prefetchTask = Task {
            for neighbour in ids {
                guard !Task.isCancelled else { return }
                if let snapshot = try? await repository.fetch(.knowledgeNote(id: neighbour), Routes.Knowledge.note(neighbour)) {
                    if self.notes[neighbour]?.value == nil {
                        self.notes[neighbour] = .fresh(snapshot.value, at: snapshot.checkedAt)
                    }
                }
            }
        }
    }

    // MARK: Selection and the trail

    func select(_ id: String?, moveCamera: Bool = true) {
        focusedNeighbour = nil
        selection = id
        if let id, moveCamera { cameraRequest = CameraRequest(move: .flyTo(id)) }
    }

    func goBack() {
        isWalkingTrail = true
        defer { isWalkingTrail = false }
        if let id = trail.back() { select(id) }
    }

    func goForward() {
        isWalkingTrail = true
        defer { isWalkingTrail = false }
        if let id = trail.forward() { select(id) }
    }

    /// `]` and `[`: the next or previous neighbour of the selection (links first, then proches).
    func stepNeighbour(forward: Bool) {
        guard let graph, let selection, let i = graph.index(of: selection) else { return }
        let ids = graph.neighbours(of: i).map { graph.nodes[$0.index].id }
        guard !ids.isEmpty else { return }
        let current = focusedNeighbour.flatMap { ids.firstIndex(of: $0) }
        let next: Int = switch current {
        case nil: forward ? 0 : ids.count - 1
        case let index?: (index + (forward ? 1 : -1) + ids.count) % ids.count
        }
        focusedNeighbour = ids[next]
    }

    /// Return: the neighbour reached with `]` / `[` becomes the fiche.
    func openFocusedNeighbour() {
        guard let id = focusedNeighbour else { return }
        select(id)
    }

    func showNeighbours(of id: String) {
        guard let graph, let i = graph.index(of: id) else { return }
        select(id, moveCamera: false)
        cameraRequest = CameraRequest(move: .frame([id] + graph.neighbours(of: i).map { graph.nodes[$0.index].id }))
    }

    func overview() {
        cameraRequest = CameraRequest(move: .overview)
    }

    func flyToGroup(_ id: String) {
        cameraRequest = CameraRequest(move: .group(id))
    }

    /// "Par source": keeps only this source on the map and frames it; tapping it again lifts it.
    func focusSource(_ source: KBSourceGroups) {
        if filter.folders == [source.source] {
            filter.folders = []
            overview()
            return
        }
        filter.folders = [source.source]
        frame(source.members)
    }

    /// "Par source": a group seen through one source, the other sources' fiches set aside.
    func focusSubGroup(_ subGroup: KBSourceGroups.SubGroup, in source: KBSourceGroups) {
        filter.folders = [source.source]
        frame(subGroup.members)
    }

    private func frame(_ indices: [Int]) {
        guard let graph, !indices.isEmpty else { return }
        cameraRequest = CameraRequest(move: .frame(indices.map { graph.nodes[$0].id }))
    }

    // MARK: Filters and search

    /// The node indices that pass the filters.
    var matching: Set<Int> {
        guard let graph else { return [] }
        return Set(graph.matching(filter))
    }

    var textMatch: KBTextMatch { KBTextMatch(searchText) }

    var isSearching: Bool { !textMatch.isEmpty }

    /// Instant local hits, best first.
    var localHits: [Int] {
        guard let graph, isSearching else { return [] }
        let match = textMatch
        return graph.matching(filter, text: match).sorted { match.rank(graph.nodes[$0]) > match.rank(graph.nodes[$1]) }
    }

    /// Server hits not already among the local ones, resolved to the graph.
    var textHits: [KBSearchHit] {
        guard let results = serverSearch.value, results.q == searchText.trimmingCharacters(in: .whitespaces) else { return [] }
        let local = Set(localHits.compactMap { graph?.nodes[$0].id })
        return results.hits.filter { !local.contains($0.id) && graph?.node($0.id).map(filter.matches) != false }
    }

    /// Every hit on the map while a search is active, else nil.
    var hitIndices: Set<Int>? {
        guard isSearching, let graph else { return nil }
        return Set(localHits).union(textHits.compactMap { graph.index(of: $0.id) })
    }

    func resetFilters() {
        let scope = filter.scope
        filter = KBFilter(scope: scope)
    }

    func toggleTopic(_ topic: String) {
        if filter.topics.contains(topic) { filter.topics.remove(topic) } else { filter.topics.insert(topic) }
    }

    func toggleFolder(_ folder: KBFolderKey) {
        if filter.folders.contains(folder) { filter.folders.remove(folder) } else { filter.folders.insert(folder) }
    }

    func toggleCategory(_ category: KBCategory) {
        if filter.categories.contains(category) { filter.categories.remove(category) } else { filter.categories.insert(category) }
    }

    func frameHits() {
        guard let graph, let hits = hitIndices, !hits.isEmpty else { return }
        cameraRequest = CameraRequest(move: .frame(hits.map { graph.nodes[$0].id }))
    }

    private func scheduleServerSearch() {
        searchTask?.cancel()
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            serverSearch = .empty
            isSearchingServer = false
            return
        }
        let filter = self.filter
        let repository = self.repository
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            isSearchingServer = true
            await repository.load(
                Routes.Knowledge.search(String(query.prefix(200)), space: filter.scope, includeExpired: filter.showExpired),
                current: .empty
            ) { value in
                guard !Task.isCancelled else { return }
                self.serverSearch = value
            }
            if !Task.isCancelled { isSearchingServer = false }
        }
    }

    /// True while the server search runs (only "Dans le texte" shows skeleton rows).
    private(set) var isSearchingServer = false

    // MARK: Per-device display settings

    private struct Display: Codable {
        var filter: KBFilter
        var colorMode: KBColorMode
        var linkMode: KBLinkMode
        var sort: KBSort
        var viewMode: ViewMode
        var assistiveViewMode: ViewMode?
        var groupsMode: KBGroupsMode?
    }

    private var isRestoring = false

    private func persist() {
        guard !isRestoring, let defaults else { return }
        let display = Display(
            filter: filter, colorMode: colorMode, linkMode: linkMode, sort: sort, viewMode: ordinaryViewMode,
            assistiveViewMode: assistiveViewMode, groupsMode: groupsMode)
        if let data = try? JSONEncoder().encode(display) { defaults.set(data, forKey: Self.defaultsKey) }
    }

    private func restore() {
        guard let defaults, let data = defaults.data(forKey: Self.defaultsKey),
            let display = try? JSONDecoder().decode(Display.self, from: data)
        else { return }
        isRestoring = true
        defer { isRestoring = false }
        filter = display.filter
        colorMode = display.colorMode
        linkMode = display.linkMode
        sort = display.sort
        ordinaryViewMode = display.viewMode
        assistiveViewMode = display.assistiveViewMode ?? .list
        groupsMode = display.groupsMode ?? .byTopic
    }
}
