import Foundation
import HubAPI
import HubCore
import HubDesign
#if os(iOS)
    import HubHealth
#endif
import HubIntents
import HubStore
import Network
import Observation
import SwiftUI

/// The app's one model (ARCHITECTURE §4): scope, router, pairing, every domain store and the
/// local engines. Created by `AppSession`, injected with `lineupEnvironment(_:)`. A7 owns this
/// file; features read what they need from the environment and never create a store.
@Observable @MainActor
final class AppModel {
    enum Pairing: Hashable, Sendable {
        case unpaired
        case paired(host: String)
        /// A `401`: the banner shows, background work stops (DESIGN §9.2).
        case revoked

        var host: String? {
            if case .paired(let host) = self { return host }
            return nil
        }

        /// Unpaired or revoked: the banner shows and writes are refused.
        var needsPairing: Bool { host == nil }
    }

    /// The scope of Aujourd'hui, Recherche, the palette and the menu bar (DESIGN §2.2),
    /// remembered per device.
    var scope: Scope = .all {
        didSet {
            guard scope != oldValue else { return }
            let scope = scope
            let preferences = repository.stores.preferences
            Task { await Self.remember(scope, in: preferences) }
        }
    }

    private nonisolated static func remember(_ scope: Scope, in preferences: PreferencesStore) async {
        try? await preferences.update { $0.scope = scope }
    }

    var pairing: Pairing
    let mode: HubMode
    let router = Router()
    let toasts = ToastCenter()

    let repository: Repository
    /// What the app tells its own hub of its use (hub-api.md §35): nothing unless the hub lists
    /// `usage_analytics`; `nil` in the demo and in previews.
    let usage: UsageTracker?
    let images: ImageStore
    /// The assistant's name and the features the paired hub serves.
    let capabilities: HubCapabilities

    let overview: OverviewStore
    /// The overview of both spaces, behind the hubs' rows while the scope is Pro or Perso: the
    /// places never change with the scope (DESIGN §2.2). Not in the environment.
    let placesOverview: OverviewStore
    let dev: DevStore
    let reminders: RemindersStore
    let handoffs: HandoffsStore
    let tasks: TasksStore
    let sessions: SessionsStore
    /// Talking to a session and starting one from the app, and the prompts waiting (§8.4).
    let sessionsRemote: SessionsRemoteStore
    /// A session's changes on its computer and the notes on them (§8.12).
    let sessionChanges: SessionChangesStore
    /// A session's files, read on its computer (§8.21), the paths picked to mention in its next
    /// message, and commit, push and pull request from its folder (§8.19).
    let sessionFiles: SessionFilesStore
    let sessionMentions: SessionMentionsStore
    let sessionRewind: SessionRewindStore
    let sessionWorkers: SessionWorkersStore
    /// The message box's menus: a session's commands and skills, and the saved prompts (§8.26).
    let sessionAids: SessionAidsStore
    let sessionGit: SessionGitStore
    let worktrees: WorktreesStore
    /// A computer's agent programs, checks and log (§8.18).
    let agentClis: AgentClisStore
    /// A computer's MCP servers and skills, and the off switch for the app's runs (§8.23).
    let agentMcp: AgentMcpStore
    let agentAccounts: AgentAccountsStore
    let sessionStats: SessionStatsStore
    /// Linear and Jira accounts, what they follow and the open issues (§37).
    let trackers: TrackersStore
    let githubProjects: GithubProjectsStore
    /// The programs that read the hub over MCP, and what they ask to send (§39).
    let connectedTools: ConnectedToolsStore
    /// One animal's sounds and the guesses made of new ones (§40).
    let animalTranslation: AnimalTranslationStore
    /// The banks of each space and Qonto, for the hubs' Comptes bancaires entries (§41).
    let bankHub: BankHubStore
    /// A PR linked to a session, or unlinked, by hand (§8.8).
    let prLinks: PrLinksStore
    /// Rename, pin, archive, note and delete a session (§8.3).
    let sessionManage: SessionManageStore
    let guides: GuidesStore
    let logs: LogsStore
    let meals: MealsStore
    let devices: DevicesStore
    let settings: SettingsStore
    let knowledge: KnowledgeStore
    let chat: ChatStore
    /// This device's Face ID / Touch ID key, for the cards that need the user's proof (§2.12).
    let proof: DeviceProof
    /// What the assistant's card says under each of its screens, and the chat title's dot.
    let assistantCard: AssistantCardStore
    /// The server's updates: Réglages › Mises à jour and the offer of a new release.
    let serverUpdates: ServerUpdatesStore

    let workout: WorkoutEngine
    let timers: TimerEngine
    let liveActivities: LiveActivities
    let audio = AudioCues()
    let speech = Speech()
    let haptics = Haptics()
    let notifications = Notifications()
    let location = LocationService()
    #if os(iOS)
        /// Apple Health, type by type as the person allows it, sent to this hub only.
        let health: HealthSync
    #endif
    let backgroundRefresh = BackgroundRefresh()
    let spotlight = Spotlight()
    let appLock = AppLock()

    /// Swaps the model for a new one after a pairing in live mode, when the client changes.
    @ObservationIgnored weak var session: AppSession?
    @ObservationIgnored private var started = false

    init(
        mode: HubMode, client: any HubClientProtocol, stores: HubStores, pairing: Pairing,
        capabilities: HubCapabilities = HubCapabilities(defaults: nil), usage: UsageTracker? = nil
    ) {
        self.mode = mode
        self.capabilities = capabilities
        HubCapabilities.current = capabilities
        self.pairing = pairing
        self.usage = usage
        repository = Repository(client: client, stores: stores, now: { HubClock.now }, usage: usage)
        images = stores.images(client: client)
        overview = OverviewStore(repository: repository)
        placesOverview = OverviewStore(repository: repository)
        // "Needs you" (hub-api.md §5.1): a hub that lists it, or the demo, which lists no
        // features and serves them all.
        let servesNeedsYou: @MainActor () -> Bool = { mode.isMock || capabilities.servesNeedsYou }
        overview.servesNeedsYou = servesNeedsYou
        placesOverview.servesNeedsYou = servesNeedsYou
        let servesNeedsYouHandled: @MainActor () -> Bool = { mode.isMock || capabilities.servesNeedsYouHandled }
        overview.servesNeedsYouHandled = servesNeedsYouHandled
        placesOverview.servesNeedsYouHandled = servesNeedsYouHandled
        // Terminal sessions waiting in their terminal (`live=1`): a hub that lists
        // `sessions_live_state`, or the demo.
        let listsLiveSessions: @MainActor () -> Bool = { mode.isMock || capabilities.listsLiveSessions }
        overview.listsLiveSessions = listsLiveSessions
        placesOverview.listsLiveSessions = listsLiveSessions
        dev = DevStore(repository: repository)
        reminders = RemindersStore(repository: repository)
        handoffs = HandoffsStore(repository: repository)
        tasks = TasksStore(repository: repository)
        sessions = SessionsStore(repository: repository)
        sessions.offersPlanUsage = { capabilities.offers(HubFeature.sessions) && capabilities.offers(HubFeature.sessionsUsage) }
        sessions.onPlanUsageAbsent = { capabilities.record(.sessionsUsage, served: false) }
        sessions.offersComputers = { capabilities.offers(HubFeature.sessions) && capabilities.offers(HubFeature.computersStatus) }
        sessions.onComputersAbsent = { capabilities.record(.computersStatus, served: false) }
        sessions.offersComputerPower = { capabilities.about?.powersComputers ?? false }
        sessions.offersComputerSetup = {
            mode.isMock || (capabilities.about?.setsUpComputers ?? false) && capabilities.offers(HubFeature.sessions)
        }
        capabilities.servesEverything = mode.isMock
        prLinks = PrLinksStore(repository: repository, sessions: sessions, dev: dev)
        sessionManage = SessionManageStore(repository: repository, sessions: sessions)
        sessionsRemote = SessionsRemoteStore(repository: repository)
        SessionsRemoteStore.current = sessionsRemote
        sessionsRemote.isOffered = { capabilities.offers(HubFeature.sessions) && capabilities.offers(HubFeature.sessionsRemote) }
        sessionsRemote.onAbsent = { capabilities.record(.sessionsRemote, served: false) }
        sessionChanges = SessionChangesStore(repository: repository)
        sessionFiles = SessionFilesStore(repository: repository)
        sessionMentions = SessionMentionsStore()
        sessionRewind = SessionRewindStore(repository: repository)
        sessionWorkers = SessionWorkersStore(repository: repository)
        sessionAids = SessionAidsStore(repository: repository)
        sessionGit = SessionGitStore(repository: repository)
        worktrees = WorktreesStore(repository: repository)
        agentClis = AgentClisStore(repository: repository)
        agentMcp = AgentMcpStore(repository: repository)
        agentAccounts = AgentAccountsStore(repository: repository)
        sessionStats = SessionStatsStore(repository: repository)
        trackers = TrackersStore(repository: repository)
        githubProjects = GithubProjectsStore(repository: repository)
        connectedTools = ConnectedToolsStore(repository: repository)
        animalTranslation = AnimalTranslationStore(repository: repository)
        bankHub = BankHubStore(repository: repository)
        guides = GuidesStore(repository: repository)
        logs = LogsStore(repository: repository)
        meals = MealsStore(repository: repository)
        devices = DevicesStore(repository: repository)
        settings = SettingsStore(repository: repository)
        knowledge = KnowledgeStore(repository: repository)
        let signer: any ProofSigner = mode.isMock ? MemoryProofSigner() : SecureEnclaveProofSigner()
        proof = DeviceProof(client: client, keychain: stores.keychain, signer: signer)
        if case .mock(let options) = mode {
            capabilities.mocksProofCards = options.proof != nil
            capabilities.mocksPayments = options.proof == .payment
        }
        chat = ChatStore(
            repository: repository, proof: proof, drawsProofCards: { capabilities.takesProofCards },
            drawsPaymentCards: { capabilities.takesPaymentCards },
            drawsReactions: { capabilities.takesChatReactions },
            sendsContext: { capabilities.sendsChatContext })
        assistantCard = AssistantCardStore(repository: repository)
        // The demo hub always has a release waiting: it is offered only when a UI test launches with `-UpdateOffer 1`.
        serverUpdates = ServerUpdatesStore(
            client: client, isOffered: { capabilities.offersUpdates },
            proposes: !mode.isMock || UserDefaults.standard.bool(forKey: "UpdateOffer"),
            defaults: DeviceSettingsStorage.defaults)
        #if os(iOS)
            health = HealthSync(client: client)
        #endif
        workout = WorkoutEngine(local: stores.local)
        timers = TimerEngine(local: stores.local)
        let guides = guides
        liveActivities = LiveActivities(workout: workout, timers: timers) { id, session in
            // Without a saved run, opening the session would start a new one.
            await guides.loadSavedRun(for: id)
            guard guides.savedRun(id)?.session == session else { return nil }
            if guides.guide(id) == nil { await guides.load(guide: id) }
            return guides.guide(id)
        }
        timers.connect(audio: audio, speech: speech, haptics: haptics, toasts: toasts)
        serverUpdates.onFinish = { [toasts] status in
            let said = SettingsCopy.updateResult(status)
            let why = SettingsCopy.updateReason(status, now: .now)
            toasts.show(
                ToastItem(
                    why.map { "\(said) \($0)" } ?? said, symbol: status.state == .done ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                    actionTitle: nil, duration: 8))
        }
        // A write `Repository.mutate` took back says so in one line (DESIGN §4.5).
        repository.rollbacks.onRollback = { [toasts] rollback in
            let reason = TodayMapping.errorCase(rollback.error, dataFrom: nil)
            toasts.show(
                ToastItem(
                    ErrorCopy.rollback(rollback.label, reason: rollback.reason ?? ErrorCopy.message(for: reason)),
                    symbol: ErrorCopy.symbol(for: reason),
                    symbolColor: .hub.statusAttention, actionTitle: nil))
        }
    }

    /// The scope as the design system's picker reads it.
    var scopeKind: ScopeKind {
        get {
            switch scope {
            case .all: .all
            case .pro: .pro
            case .perso: .perso
            }
        }
        set {
            switch newValue {
            case .all: scope = .all
            case .pro: scope = .pro
            case .perso: scope = .perso
            }
        }
    }

    /// Once per model, when its first window appears: the remembered scope, then the overview
    /// behind the badge and the sidebar counts. Never blocks a screen: every store shows its
    /// cached copy first.
    func start() async {
        guard !started else { return }
        started = true
        let remembered = await repository.stores.preferences.value.scope
        if scope == .all, remembered != .all { scope = remembered }
        backgroundRefresh.start(self)
        guard !pairing.needsPairing else { return }
        let capabilities = capabilities
        #if os(iOS)
            capabilities.onAbout = { [weak self] in self?.offerHealthOnboarding() }
        #endif
        let client = repository.client
        let knowledge = knowledge
        let updates = serverUpdates
        Task {
            // A hub that names the assistant's notes root after it is known only from /about:
            // a graph read before that is read again with the name.
            let before = KBRoot.assistantName
            await capabilities.refresh(using: client)
            if KBRoot.assistantName != before, knowledge.state.value != nil { await knowledge.rebuild() }
            await updates.foregroundCheck()
        }
        // `GET /chat` also tells a hub that does not list its features whether it has the chat.
        let chat = chat
        Task { await chat.refreshOverview() }
        // There is no push for a prompt yet (§8.4): the badge on Sessions follows a slow poll.
        Task { [weak sessionsRemote] in
            while let remote = sessionsRemote, !Task.isCancelled {
                await remote.refreshPending()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        await repository.stores.cache.applyRetention(now: repository.now())
        watchNetwork()
        async let replay: Void = flushOutbox()
        await overview.refresh(scope: scope)
        await replay
    }

    // MARK: Write path (ARCHITECTURE §5)

    @ObservationIgnored private var pathWatcher: PathWatcher?
    @ObservationIgnored private var pathSatisfied: Bool?

    /// Replays the writes waiting in the outbox: at launch, when the network comes back and after
    /// a successful read. Nothing is sent while the device is not paired. Once a write went
    /// through, every list already loaded reloads, so none keeps the server's state from before
    /// the replay until the next automatic refresh.
    func flushOutbox() async {
        guard !pairing.needsPairing else { return }
        let outbox = repository.stores.outbox
        guard await !outbox.pending.isEmpty else { return }
        let result = await outbox.flush(using: repository.client, at: repository.now)
        guard !result.sent.isEmpty else { return }
        await reloadLoadedStores()
    }

    private func reloadLoadedStores() async {
        await withTaskGroup(of: Void.self) { group in
            if overview.state.fetchedAt != nil { group.addTask { await self.overview.refresh(scope: self.scope) } }
            if placesOverview.state.fetchedAt != nil { group.addTask { await self.placesOverview.refresh(scope: .all) } }
            if knowledge.state.fetchedAt != nil { group.addTask { await self.knowledge.refresh() } }
            if reminders.state.fetchedAt != nil { group.addTask { await self.reminders.refresh() } }
            if dev.state.fetchedAt != nil { group.addTask { await self.dev.refresh() } }
            if handoffs.state.fetchedAt != nil { group.addTask { await self.handoffs.refresh() } }
            if sessions.state.fetchedAt != nil { group.addTask { await self.sessions.refresh() } }
            if guides.state.fetchedAt != nil { group.addTask { await self.guides.refresh() } }
            if tasks.state.fetchedAt != nil { group.addTask { await self.tasks.refresh() } }
            if devices.state.fetchedAt != nil { group.addTask { await self.devices.refresh() } }
            if settings.state.fetchedAt != nil { group.addTask { await self.settings.refresh() } }
            if chat.isLoaded { group.addTask { await self.chat.load() } }
        }
    }

    /// What `NWPathMonitor` reports: a path that becomes usable flushes the outbox.
    func networkPathChanged(satisfied: Bool) async {
        let previous = pathSatisfied
        pathSatisfied = satisfied
        guard satisfied, previous != true else { return }
        await flushOutbox()
    }

    private func watchNetwork() {
        guard pathWatcher == nil else { return }
        pathWatcher = PathWatcher { [weak self] satisfied in
            Task { @MainActor in await self?.networkPathChanged(satisfied: satisfied) }
        }
    }

    /// A `401` from any request (ARCHITECTURE §6): a device revoked from another one keeps none
    /// of what it showed on disk (the cached lists, delivered notifications, Spotlight).
    func didLoseAuthorization() {
        guard !pairing.needsPairing else { return }
        pairing = .revoked
        chat.forget()
        KnowledgeStore.forgetVideos()
        proof.forget()
        Task {
            await repository.stores.clearCache()
            notifications.removeDelivered()
            await spotlight.removeAll()
        }
    }

    #if os(iOS)
        /// The first time this hub is seen serving Apple Health (turned on from Features, or a hub
        /// that already had it): Réglages › Santé opens by itself, once, with a line saying what
        /// it is. Never in the demo, on the Mac, or over the onboarding.
        func offerHealthOnboarding() {
            guard case .paired(let host) = pairing else { return }
            let onboarding = HealthOnboarding()
            let offered = capabilities.listsAppleHealth && HealthSync.offers(self)
            guard onboarding.shouldOffer(host: host, offered: offered, blocked: router.cover != nil) else { return }
            onboarding.markOffered(host: host)
            health.showsIntro = true
            router.open(.settings(.section(.health)))
        }
    #endif

    /// Before the token goes (unpairing, or pairing with another server): the pushes stop and
    /// what this pairing left outside the stores goes with it, the intents' queued writes
    /// included, so none is flushed to the next server.
    func forgetPairedData() async {
        capabilities.forget()
        serverUpdates.forget()
        chat.forget()
        KnowledgeStore.forgetVideos()
        #if os(iOS)
            await health.forgetPairedData()
        #endif
        await notifications.unregister()
        await spotlight.removeAll()
        PendingWrites.shared?.removeAll()
    }

    /// The server this device was paired with, even while the pairing is revoked: the Keychain
    /// keeps the host until the device is unpaired.
    var savedHost: String? {
        pairing.host ?? (try? repository.stores.keychain.pairing()).flatMap { $0.host.isEmpty ? nil : $0.host }
    }

    // MARK: Links from outside

    /// A link opened from outside the app: a notification, a widget, a QR code, a message, a
    /// universal link (which never pairs, `DeepLink`). A
    /// pairing link only ever leads to the confirmation screen, which shows its host. While
    /// onboarding is on screen any other link waits for it to close (`releaseHeldRoute()`).
    func open(_ url: URL) async {
        switch DeepLink(url, pairedHost: savedHost) {
        case .route(let route):
            if router.cover?.isOnboarding == true {
                heldRoute = route
                return
            }
            await reveal(route)
        case .pair(let link):
            // A real hub's link ends the demo: the pairing needs the real Keychain and stores.
            if mode.isDemo {
                leaveDemo(opening: .onboarding(.pair(host: link.host, code: link.code)))
                return
            }
            if let cover = router.cover, cover.keepsCover, !cover.isOnboarding {
                heldPairing = link
                return
            }
            presentPairing(link)
        case nil:
            break
        }
    }

    /// A notification was tapped: its kind and the screen it leads to go to the local usage summary
    /// (hub-api.md §35), as names. Its text, its id and its link never do.
    func noteNotificationOpened(_ payload: PushPayload) {
        guard let usage, let url = payload.openURL, case .route(let route)? = DeepLink(url, pairedHost: savedHost),
            let target = route.usageName
        else { return }
        usage.notificationOpened(kind: payload.kind.rawValue, target: target)
    }

    /// The last link from outside that arrived during onboarding.
    var heldRoute: Route?

    /// A pairing link that arrived while a workout or a recipe was on screen: it waits for that
    /// cover to close (`releaseHeldPairing()`), like a route waits for onboarding.
    var heldPairing: PairingLink?

    /// Counts the pairing links presented, so onboarding moves to the confirmation again when
    /// the same link is opened twice.
    private(set) var pairingRequests = 0

    private func presentPairing(_ link: PairingLink) {
        router.coverSheet = nil
        if router.cover == nil { router.sheet = nil }
        router.cover = .onboarding(.pair(host: link.host, code: link.code))
        pairingRequests += 1
    }

    /// Once the runner or the stepper has closed: shows the pairing link that waited for it.
    func releaseHeldPairing() {
        guard let link = heldPairing else { return }
        if let cover = router.cover, cover.keepsCover, !cover.isOnboarding { return }
        heldPairing = nil
        presentPairing(link)
    }

    /// Once onboarding has closed: opens the link that waited for it.
    func releaseHeldRoute() async {
        guard router.cover?.isOnboarding != true, let route = heldRoute else { return }
        heldRoute = nil
        await reveal(route)
    }

    /// Puts a route from outside under the list that holds it. A guide's kind and a reminder's
    /// space are not in their links: they come from the cache, or from the server when the item
    /// is not cached yet.
    func reveal(_ route: Route) async {
        let placement = await resolvedPlacement(of: route)
        router.reveal(placement.route, under: placement.place)
    }

    /// A `hub://` link followed inside the app: a guide opens as its kind says, then the router
    /// places it for where the link was (`Router.follow(_:from:)`).
    func follow(_ route: Route, from origin: LinkOrigin) async {
        let resolved = await resolvedPlacement(of: route).route
        router.follow(resolved, from: origin)
    }

    private func resolvedPlacement(of route: Route) async -> (route: Route, place: Place?) {
        if let placement = placement(of: route) { return placement }
        switch route {
        case .guide: await guides.refresh()
        case .reminders: await reminders.refresh()
        default: break
        }
        return placement(of: route) ?? Self.fallback(for: route)
    }

    /// Where `route` lands, or `nil` while what decides it is not loaded.
    private func placement(of route: Route) -> (route: Route, place: Place?)? {
        switch route {
        case .guide(let id):
            guard let guide = guides.state.value?.guides.first(where: { $0.id == id }) else { return nil }
            return Self.placement(ofGuide: id, kind: guide.kind)
        case .reminders(.detail(let id)):
            guard let reminder = reminders.state.value?.reminders.first(where: { $0.id == id }) else { return nil }
            return (route, reminder.space == .perso ? .persoReminders : .proReminders)
        default:
            return (route, nil)
        }
    }

    /// A programme under Sport, a guide under Guides, anything else as a recipe.
    static func placement(ofGuide id: String, kind: GuideKind) -> (route: Route, place: Place) {
        switch kind {
        case .workout: (.sport(.programme(guideID: id)), .sport)
        case .guide: (.recipes(.overview(guideID: id)), .guides)
        case .recipe, .unknown: (.recipes(.overview(guideID: id)), .recipes)
        }
    }

    /// A guide the server does not know opens as a recipe; a reminder it does not know, under
    /// Aujourd'hui.
    private static func fallback(for route: Route) -> (route: Route, place: Place?) {
        switch route {
        case .guide(let id): (.recipes(.overview(guideID: id)), .recipes)
        default: (route, .today)
        }
    }

    // MARK: Demo mode

    /// "Essayer la démo" on the first screen: the app restarts on the fixtures, labelled as a
    /// demo, and stays there across launches until the person leaves it. Under `-HubMock 1` the
    /// app already runs on the fixtures, so the button only closes the onboarding.
    func enterDemo() {
        guard case .live = mode, let session else {
            router.cover = nil
            return
        }
        DemoMode.enter(in: session.defaults)
        DeviceSettingsStorage.resetDemo()
        session.reload()
    }

    /// From Réglages or the demo banner: back to the first screen, to pair a real hub. Nothing
    /// of the demo stays: its stores were throwaway, its device settings are wiped.
    func leaveDemo(opening route: Route = .onboarding(.welcome)) {
        guard mode.isDemo, let session else { return }
        DemoMode.leave(in: session.defaults)
        DeviceSettingsStorage.resetDemo()
        session.reload(opening: route)
    }

    // MARK: Launch

    /// The model the app runs on, from its launch arguments: `-HubMock 1` serves the fixtures on
    /// a throwaway directory (ARCHITECTURE §9.2), and so does the demo the person chose
    /// (`DemoMode`); otherwise the App Group and the Keychain.
    static func launch(
        arguments: [String] = ProcessInfo.processInfo.arguments, defaults: UserDefaults = .standard
    ) -> AppModel {
        var mode = DemoMode.launchMode(arguments: arguments, defaults: defaults)
        if case .mock(let options) = mode { mode = .mock(options.resolvingLanguage()) }
        switch mode {
        case .mock(let options):
            let model = mock(options, mode: mode)
            if !options.isDemo { LaunchOptions.from(arguments: arguments).apply(to: model) }
            return model
        case .live:
            let location = StorageLocation.shared()
                ?? StorageLocation(root: URL.applicationSupportDirectory.appending(path: "Lineup", directoryHint: .isDirectory))
            let keychain = KeychainStore.shared()
            let stores = HubStores(location: location, keychain: keychain)
            guard let saved = savedPairing(in: keychain),
                let configuration = HubClient.Configuration(host: saved.host, appVersion: AppInfo.version)
            else {
                let model = AppModel(mode: mode, client: UnpairedClient(), stores: stores, pairing: .unpaired)
                model.router.cover = .onboarding(.welcome)
                return model
            }
            let relay = AuthorizationRelay()
            let capabilities = HubCapabilities()
            let hub = HubClient(
                configuration: configuration, token: { keychain.token() },
                onUnauthorized: { await relay.revoke() })
            let watching = FeatureWatchingClient(hub) { feature, served in
                await capabilities.record(feature, served: served)
            }
            let usage = UsageTracker(client: watching, isOffered: { capabilities.listsUsageAnalytics })
            let client = UsageTimingClient(watching, tracker: usage)
            let model = AppModel(
                mode: mode, client: client, stores: stores, pairing: .paired(host: saved.host), capabilities: capabilities,
                usage: usage)
            relay.model = model
            return model
        }
    }

    /// The pairing the Keychain holds. An empty host or token is the pairing screen's probe,
    /// left behind when the app stopped between its save and its clear: not a pairing.
    static func savedPairing(in keychain: KeychainStore) -> KeychainStore.Pairing? {
        guard let saved = try? keychain.pairing(), !saved.host.isEmpty, !saved.token.isEmpty,
            HubClient.Configuration(host: saved.host, appVersion: AppInfo.version) != nil
        else { return nil }
        return saved
    }

    /// A launch in the background before the first unlock cannot read the Keychain and takes a
    /// paired device for a new one: true once the Keychain answers with its pairing.
    var missedPairing: Bool {
        guard case .live = mode, pairing == .unpaired else { return false }
        return Self.savedPairing(in: repository.stores.keychain) != nil
    }

    /// Previews and snapshots: the fixtures on the fixed clock.
    static func preview(_ options: MockOptions = .fixed) -> AppModel {
        mock(options, mode: .mock(options))
    }

    private static func mock(_ options: MockOptions, mode: HubMode) -> AppModel {
        if case .fixed(let date) = options.clock { HubClock.pin(at: date) }
        let stores = HubStores(location: .temporary(), keychain: KeychainStore(storage: MemorySecretStorage()))
        let pairing: Pairing = options.scenario == .unpaired ? .revoked : .paired(host: MockServer.host)
        let relay = AuthorizationRelay()
        let client = MockHubClient(options: options, onUnauthorized: { await relay.revoke() })
        let model = AppModel(mode: mode, client: client, stores: stores, pairing: pairing)
        relay.model = model
        return model
    }
}

/// The app's long-lived holder of the model. Pairing in live mode changes the client, and with
/// it every store, so the model is replaced whole; nothing else ever replaces it.
@Observable @MainActor
final class AppSession {
    private(set) var model: AppModel
    /// Where the demo choice is kept (`DemoMode`): the app's own defaults, a throwaway suite in tests.
    @ObservationIgnored let defaults: UserDefaults

    init(model: AppModel? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let model = model ?? .launch(defaults: defaults)
        self.model = model
        model.session = self
    }

    /// Back on the saved pairing, without the welcome screen, when the launch missed it.
    func recoverMissedPairing() {
        if model.missedPairing { reload() }
    }

    /// A new model on what the Keychain now holds, opened on `route` (the next onboarding step).
    func reload(opening route: Route? = nil) {
        let next = AppModel.launch(defaults: defaults)
        next.session = self
        next.heldRoute = model.heldRoute
        next.heldPairing = model.heldPairing
        if let route { next.router.cover = route } else if case .onboarding = next.router.cover { next.router.cover = nil }
        model = next
    }
}

/// Carries a `401` from the client's actor to the model, without the client holding the model.
@MainActor
final class AuthorizationRelay {
    weak var model: AppModel?

    func revoke() {
        model?.didLoseAuthorization()
    }
}

/// The network path as `NWPathMonitor` reports it, for as long as the model lives.
final class PathWatcher: Sendable {
    private let monitor = NWPathMonitor()

    init(onChange: @escaping @Sendable (_ satisfied: Bool) -> Void) {
        monitor.pathUpdateHandler = { path in onChange(path.status == .satisfied) }
        monitor.start(queue: DispatchQueue(label: "lineup.network-path"))
    }

    deinit {
        monitor.cancel()
    }
}

/// The client before pairing: every call answers "not paired".
struct UnpairedClient: HubClientProtocol {
    func fetch<Response: Sendable>(_ endpoint: Endpoint<Response>, ifNoneMatch etag: String?) async throws(APIError) -> Fetched<Response> {
        throw .notPaired
    }

    func perform(_ request: RequestDescriptor) async throws(APIError) -> RawResponse {
        throw .notPaired
    }
}

/// What the app says about itself to the server.
enum AppInfo {
    /// "1.0 (12)".
    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "dev"
        guard let build = info["CFBundleVersion"] as? String else { return short }
        return "\(short) (\(build))"
    }

    static var platform: DevicePlatform {
        #if os(macOS)
            .macos
        #else
            .ios
        #endif
    }
}

extension View {
    /// Puts the model, its router, toasts, stores and engines in the environment. Features read
    /// them with `@Environment(RemindersStore.self)` and the like. Dates, numbers and the
    /// system's own words follow the app's language (`Locale.hub`).
    func lineupEnvironment(_ model: AppModel) -> some View {
        environment(model)
            .environment(\.locale, .hub)
            .environment(model.capabilities)
            .environment(model.router)
            .environment(model.toasts)
            .environment(model.overview)
            .environment(model.dev)
            .environment(model.reminders)
            .environment(model.handoffs)
            .environment(model.tasks)
            .environment(model.sessions)
            .environment(model.sessionsRemote)
            .environment(model.sessionChanges)
            .environment(model.sessionFiles)
            .environment(model.sessionMentions)
            .environment(model.sessionRewind)
            .environment(model.sessionWorkers)
            .environment(model.sessionAids)
            .environment(model.sessionGit)
            .environment(model.worktrees)
            .environment(model.agentClis)
            .environment(model.agentMcp)
            .environment(model.agentAccounts)
            .environment(model.sessionStats)
            .environment(model.trackers)
            .environment(model.githubProjects)
            .environment(model.connectedTools)
            .environment(model.animalTranslation)
            .environment(model.prLinks)
            .environment(model.sessionManage)
            .environment(model.guides)
            .environment(model.logs)
            .environment(model.meals)
            .environment(model.devices)
            .environment(model.settings)
            .environment(model.knowledge)
            .environment(model.chat)
            .environment(model.assistantCard)
            .environment(model.workout)
            .environment(model.timers)
            .environment(model.appLock)
    }

    /// For `#Preview`: the fixtures on the fixed clock.
    func previewEnvironment(_ model: AppModel = .preview()) -> some View {
        lineupEnvironment(model)
    }
}
