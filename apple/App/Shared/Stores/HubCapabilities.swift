import Foundation
import HubAPI
import HubCore
import HubIntents
import Observation

/// What the paired hub says about itself (`GET /about`) and which of its feature groups it
/// serves. A feature is hidden once the hub answered its list `404 not_found`, or when `/about`
/// lists the features and leaves it out; it shows again as soon as its list answers. Kept in the
/// app's defaults so a hidden tab does not flash at launch.
@Observable @MainActor
final class HubCapabilities {
    private(set) var about: HubAbout?
    private(set) var missing: Set<HubFeature>

    @ObservationIgnored private let defaults: UserDefaults?
    /// The missing features the App Group and `onChange` were last told about.
    @ObservationIgnored private var announced: Set<HubFeature>?
    nonisolated private static let key = "lineup.hub-capabilities"

    /// The name last saved, for copy built outside the views (titles of places and sections).
    nonisolated static var savedAssistantName: String {
        let saved = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        return (saved?.about ?? HubAbout()).displayName
    }

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        let saved = defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        about = saved?.about
        missing = saved?.missing ?? []
        KBRoot.assistantName = saved?.about?.assistantName
    }

    /// The assistant's name as the hub gives it, else "Assistant".
    var assistantName: String { (about ?? HubAbout()).displayName }

    /// The picture chosen for the assistant (`AssistantAvatar`); `nil` for its initial.
    var assistantFace: String? { about?.assistantFace }
    /// The chosen face's expressions, each one's picture; empty for a face that is one picture.
    var assistantExpressions: [String: String] { about?.assistantExpressions ?? [:] }
    var assistantExpressionMotions: [String: String] { about?.assistantExpressionMotions ?? [:] }

    /// "Nom, caractère et visage" on the assistant's card (hub-api.md §44): the hub is at API
    /// level 8, or this is the demo.
    var changesIdentity: Bool { servesEverything || about?.changesIdentity == true }

    /// Called when the features served change: the notification buttons and the widgets follow.
    @ObservationIgnored var onChange: (@MainActor () -> Void)?

    /// The live model's, for the action builders that hold no model (a row's menu).
    static weak var current: HubCapabilities?

    /// Whether the live model's hub serves a feature; everything before a model exists.
    static func offering(_ feature: HubFeature) -> Bool {
        current?.offers(feature) ?? true
    }

    func offers(_ feature: HubFeature) -> Bool { !missing.contains(feature) }

    /// Whether a place has something to show on this hub.
    func offers(_ place: Place) -> Bool {
        if place == .repos { return followsRepositories }
        // Under test (hub-api.md §40): only where the hub lists it, so never in the demo either.
        if place == .animalTranslation { return about?.features?.contains(HubFeature.animalTranslation.rawValue) == true }
        if place == .healthProfile { return servesHealthProfile }
        if place == .health { return Place.healthPlaces.contains(where: offers) }
        return place.features.isEmpty || place.features.contains(where: offers)
    }

    /// The hub lets the user choose the repositories its dev activity follows (API level 4,
    /// `dev` on). An older hub shows nothing of it.
    var followsRepositories: Bool {
        (about?.followsRepositories ?? false) && offers(.dev)
    }

    /// "Envoyer à la session" on a failed run, a review comment or a conflict: the hub lists
    /// `dev_to_session` (hub-api.md §8.4) and serves the dev activity and the sessions.
    var sendsToSessions: Bool {
        (about?.sendsDevToSessions ?? false) && offers(HubFeature.dev) && offers(HubFeature.sessions)
    }

    /// The live model's, for the action builders that hold no model (a row's menu).
    static var sendingToSessions: Bool { current?.sendsToSessions ?? false }

    /// "Fichiers modifiés" on a GitHub PR: the hub lists `dev_pr_files` (hub-api.md §7.1).
    var readsPullRequestFiles: Bool {
        (about?.readsPullRequestFiles ?? false) && offers(HubFeature.dev)
    }

    /// "Expliquer" and "Demander…" on a hunk: the files, and the sessions to send to.
    var asksAboutHunks: Bool { sendsToSessions && readsPullRequestFiles }

    /// "Lier une PR" and "Délier" (hub-api.md §8.8): the hub lists `sessions_pr_links_manual`.
    /// An older hub, or one that lists no features, shows nothing of it.
    /// A session's PR news as lines and the switch that fixes failed checks by itself (§8.14).
    var watchesSessionPullRequests: Bool {
        servesEverything
            || (about?.features?.contains(HubFeature.sessionsCiWatch.rawValue) ?? false) && offers(HubFeature.sessions)
    }

    /// "Passer à…", "Reprise de" and "Continuer après la réinitialisation" (§8.16).
    var handsSessionsOver: Bool {
        servesEverything
            || (about?.features?.contains(HubFeature.sessionsHandoff.rawValue) ?? false) && offers(HubFeature.sessions)
    }

    /// "Démarrer une session" on an open handoff (§6.2).
    var startsHandoffSessions: Bool {
        servesEverything
            || (about?.features?.contains(HubFeature.handoffSessions.rawValue) ?? false) && offers(HubFeature.sessionsRemote)
    }

    /// The strip of a session's dev servers (§8.15).
    var showsDevServers: Bool {
        servesEverything
            || (about?.features?.contains(HubFeature.sessionsDevServers.rawValue) ?? false) && offers(HubFeature.sessions)
    }

    /// "Terminal" on a session (§8.22): the hub lists `sessions_terminal`. Never in the demo, which
    /// has no shell to open: it lists no features and would otherwise serve them all.
    var opensTerminals: Bool {
        !servesEverything
            && (about?.features?.contains(HubFeature.sessionsTerminal.rawValue) ?? false) && offers(HubFeature.sessions)
    }

    var linksPullRequestsByHand: Bool {
        servesEverything
            || (about?.features?.contains(HubFeature.sessionsPrLinksManual.rawValue) ?? false) && offers(HubFeature.sessions)
    }

    /// Rename, pin, archive, note and delete a session (hub-api.md §8.3): the hub lists
    /// `sessions_manage`. An older hub, or one that lists no features, shows nothing of it.
    var managesSessions: Bool {
        servesEverything
            || (about?.features?.contains(HubFeature.sessionsManage.rawValue) ?? false) && offers(HubFeature.sessions)
    }

    /// The composer's `!` mode (hub-api.md §8.4 "Shell commands"): the hub lists `sessions_shell`
    /// with `sessions_remote`. An older hub, or one that lists no features, shows nothing of it.
    var runsShellCommands: Bool {
        servesEverything
            || (about?.runsShellCommands ?? false) && offers(HubFeature.sessions) && offers(HubFeature.sessionsRemote)
    }

    /// Commands saved per repo for the `!` mode (hub-api.md §8.4 "Quick commands"): the hub lists
    /// `sessions_quick_commands` with the `!` mode. An older hub shows nothing of it.
    var keepsQuickCommands: Bool {
        servesEverything
            || (about?.keepsQuickCommands ?? false) && offers(HubFeature.sessions) && offers(HubFeature.sessionsRemote)
    }

    /// Each session's coding agent and new sessions with another agent (hub-api.md §8.4 "Other
    /// coding agents"): the hub lists `sessions_agents`. An older hub shows Claude Code alone.
    var drivesOtherAgents: Bool {
        servesEverything || (about?.drivesOtherAgents ?? false) && offers(HubFeature.sessions)
    }

    /// One prompt raced by several agents or models, compared, one kept (hub-api.md §8.10): the
    /// hub lists `sessions_race`. An older hub offers no race.
    var raceOffered: Bool {
        servesEverything || (about?.racesAgents ?? false) && offers(HubFeature.sessions)
    }

    /// "Modifications" on a session: what it changed on its computer, with notes sent back to
    /// it (hub-api.md §8.12): the hub lists `sessions_changes`. An older hub shows none of it.
    var readsSessionChanges: Bool {
        servesEverything || (about?.readsSessionChanges ?? false) && offers(HubFeature.sessions)
    }

    /// "Fichiers": a session's folder listed, a file opened read-only and added to (hub-api.md
    /// §8.21): the hub lists `sessions_files`. An older hub shows none of it.
    var readsSessionFiles: Bool {
        servesEverything || (about?.readsSessionFiles ?? false) && offers(HubFeature.sessions)
    }

    /// "Revenir ici" and "Bifurquer d'ici" on a session's messages (hub-api.md §8.25): the hub
    /// lists `sessions_rewind`. An older hub shows neither.
    var rewindsSessions: Bool {
        servesEverything || (about?.rewindsSessions ?? false) && offers(HubFeature.sessions)
    }

    /// A session's workers, above its transcript and under it in the list (hub-api.md §8.24): the
    /// hub lists `sessions_workers`. An older hub shows none of it.
    var runsSessionWorkers: Bool {
        servesEverything || (about?.runsSessionWorkers ?? false) && offers(HubFeature.sessions)
    }

    /// The `/` and `$` menu of a session's commands and skills (hub-api.md §8.26): the hub lists
    /// `sessions_slash`. An older hub shows no such menu.
    var readsSlashCommands: Bool {
        servesEverything || (about?.readsSlashCommands ?? false) && offers(HubFeature.sessions)
    }

    /// Prompts saved per repository or for all (§8.26): the hub lists `sessions_saved_prompts`.
    var keepsSavedPrompts: Bool {
        servesEverything || (about?.keepsSavedPrompts ?? false) && offers(HubFeature.sessions) && offers(HubFeature.sessionsRemote)
    }

    /// "Commit…", "Push" and "Ouvrir une pull request…" from a session's folder (hub-api.md
    /// §8.19): the hub lists `sessions_git`. An older hub shows none of it.
    var runsSessionGit: Bool {
        servesEverything || (about?.runsSessionGit ?? false) && offers(HubFeature.sessions)
    }

    /// A session's own status line and phase on its row (hub-api.md §8.20): the hub lists
    /// `sessions_status`. An older hub shows none of it.
    var showsSessionStatus: Bool {
        servesEverything || (about?.showsSessionStatus ?? false) && offers(HubFeature.sessions)
    }

    /// A computer's worktrees listed and removed on request (hub-api.md §8.13): the hub lists
    /// `sessions_worktrees`. An older hub shows none of it.
    var managesWorktrees: Bool {
        servesEverything || (about?.managesWorktrees ?? false) && offers(HubFeature.sessions)
    }

    /// A computer's agent programs, checks and log (hub-api.md §8.18): the hub lists
    /// `computers_clis`. An older hub shows none of it.
    var readsAgentClis: Bool {
        servesEverything || (about?.readsAgentClis ?? false) && offers(HubFeature.sessions)
    }

    /// A computer's MCP servers and skills, and the off switch for the app's runs (hub-api.md
    /// §8.23): the hub lists `computers_mcp`. An older hub shows none of it.
    var readsAgentMcp: Bool {
        servesEverything || (about?.readsAgentMcp ?? false) && offers(HubFeature.sessions)
    }

    /// A computer's accounts per agent, switched from a trusted device (hub-api.md §8.27): the hub
    /// lists `computers_accounts`. An older hub shows none of it.
    var readsAgentAccounts: Bool {
        servesEverything || (about?.readsAgentAccounts ?? false) && offers(HubFeature.sessions)
    }

    /// The agents' time, sessions started and pull requests per week (hub-api.md §8.27): the hub
    /// lists `sessions_stats`. An older hub shows none of it.
    var readsSessionStats: Bool {
        servesEverything || (about?.readsSessionStats ?? false) && offers(HubFeature.sessions)
    }

    /// A session's queue edited, a failed message retried, a reply continued and a task stopped
    /// (hub-api.md §8.17): the hub lists `sessions_queue`. An older hub shows none of it.
    var controlsSessionQueue: Bool {
        servesEverything || (about?.controlsSessionQueue ?? false) && offers(HubFeature.sessions)
    }

    /// A message may close the terminal its session is open in, once the user agreed.
    var takesSessionsOver: Bool {
        servesEverything || (about?.takesSessionsOver ?? false) && offers(HubFeature.sessions)
    }

    /// A session started from an issue or a pull request, on a chosen base (hub-api.md §8.4): the
    /// hub lists `sessions_from_issue`. An older hub offers neither.
    var startsFromIssue: Bool {
        servesEverything || (about?.startsFromIssue ?? false) && offers(HubFeature.sessions)
    }

    /// The demo lists no features and serves them all (`AppModel` sets it).
    @ObservationIgnored var servesEverything = false

    static var linkingPullRequestsByHand: Bool { current?.linksPullRequestsByHand ?? false }

    static var readingPullRequestFiles: Bool { current?.readsPullRequestFiles ?? false }
    static var askingAboutHunks: Bool { current?.asksAboutHunks ?? false }

    /// Review notes pinned on the files, kept on the hub per PR (hub-api.md §7.6, `dev_pr_notes`).
    var keepsPullRequestNotes: Bool {
        (about?.keepsPullRequestNotes ?? false) && offers(HubFeature.dev)
    }

    /// "Envoyer les notes…": the notes, and the sessions to send them to.
    var sendsPullRequestNotes: Bool { keepsPullRequestNotes && sendsToSessions }

    static var keepingPullRequestNotes: Bool { current?.keepsPullRequestNotes ?? false }
    static var sendingPullRequestNotes: Bool { current?.sendsPullRequestNotes ?? false }

    /// A GitHub PR's conversation, and reply, comment, react, ready or draft, close and reopen:
    /// the hub lists `dev_pr_actions` (hub-api.md §7.4).
    var actsOnPullRequests: Bool {
        (about?.actsOnPullRequests ?? false) && offers(HubFeature.dev)
    }

    static var actingOnPullRequests: Bool { current?.actsOnPullRequests ?? false }

    /// "Envoyer N à la session": several items of a PR in one message (hub-api.md §8.5, `dev_batch_send`).
    var batchesSessionMessages: Bool {
        (about?.batchesSessionMessages ?? false) && sendsToSessions
    }

    /// Auto-merge on a GitHub PR (hub-api.md §7.4, `dev_auto_merge`).
    var togglesAutoMerge: Bool {
        (about?.togglesAutoMerge ?? false) && actsOnPullRequests
    }

    /// Edit a GitHub PR's title and description, ask or remove reviewers, re-run a run's failed
    /// jobs alone (hub-api.md §7.4, `dev_pr_manage`).
    var managesPullRequests: Bool {
        (about?.managesPullRequests ?? false) && actsOnPullRequests
    }

    /// Files marked viewed, synced with GitHub (hub-api.md §7.4, `dev_pr_viewed`).
    var marksFilesViewed: Bool {
        (about?.marksFilesViewed ?? false) && actsOnPullRequests
    }

    /// Adding a PR to the repository's merge queue (hub-api.md §7.4, `dev_merge_queue`).
    var queuesPullRequests: Bool {
        (about?.queuesPullRequests ?? false) && actsOnPullRequests
    }

    /// The stack a PR is in, and a PR opened on top of it (hub-api.md §7.4, `dev_pr_stacks`).
    var stacksPullRequests: Bool {
        (about?.stacksPullRequests ?? false) && actsOnPullRequests
    }

    /// Review threads resolved once a new commit follows (hub-api.md §7.4, `dev_thread_resolve`).
    var resolvesThreadsAfterPush: Bool {
        (about?.resolvesThreadsAfterPush ?? false) && actsOnPullRequests
    }

    /// A PR merged before its branch rules are met, where GitHub lets the user (hub-api.md §7.4,
    /// `dev_force_merge`).
    var forcesMerges: Bool {
        (about?.forcesMerges ?? false) && actsOnPullRequests
    }

    static var forcingMerges: Bool { current?.forcesMerges ?? false }
    static var markingFilesViewed: Bool { current?.marksFilesViewed ?? false }
    static var queueingPullRequests: Bool { current?.queuesPullRequests ?? false }
    static var stackingPullRequests: Bool { current?.stacksPullRequests ?? false }
    static var resolvingThreadsAfterPush: Bool { current?.resolvesThreadsAfterPush ?? false }
    static var managingPullRequests: Bool { current?.managesPullRequests ?? false }
    static var batchingSessionMessages: Bool { current?.batchesSessionMessages ?? false }
    static var togglingAutoMerge: Bool { current?.togglesAutoMerge ?? false }

    /// The GitHub deployments waiting for a review, at the top of Pipelines: the hub lists
    /// `dev_deployments` (hub-api.md §7.5).
    var reviewsDeployments: Bool {
        (about?.reviewsDeployments ?? false) && offers(HubFeature.dev)
    }

    /// The runs GitHub holds until someone approves them, listed with the deployments: the hub
    /// lists `dev_run_approvals` (hub-api.md §7.5).
    var approvesRuns: Bool {
        (about?.approvesRuns ?? false) && reviewsDeployments
    }

    static var approvingRuns: Bool { current?.approvesRuns ?? false }

    /// A watch's radius under a kilometre, sent in metres (hub-api.md §26, `watches_radius_m`).
    var keepsWatchRadiusMetres: Bool {
        (about?.keepsWatchRadiusMetres ?? false) && offers(HubFeature.watches)
    }

    /// Automatisations behind Sessions (hub-api.md §34): the hub lists `automations`, and has
    /// not answered `404` on them since. An older hub hides them.
    var runsAutomations: Bool {
        (about?.runsAutomations ?? true) && offers(HubFeature.automations) && offers(HubFeature.sessions)
    }

    /// Today's one "Needs you" inbox (hub-api.md §5.1): the hub lists `needs_you`. An older hub
    /// keeps Today as it was: no prompts in it, no read state shared, no mutes.
    var servesNeedsYou: Bool { about?.listsNeedsYou ?? false }

    /// "Mark as handled" on any row of "À traiter" (hub-api.md §5.1, `needs_you_handled`).
    var servesNeedsYouHandled: Bool { about?.listsNeedsYouHandled ?? false }

    /// Hide on a watch's listings and Hidden listings (hub-api.md §26, `watches_hide`). An older
    /// hub offers neither.
    var hidesWatchOffers: Bool { (about?.hidesWatchOffers ?? false) && offers(HubFeature.watches) }

    /// Sites visited in a watch's menu (hub-api.md §26, `watches_visited`). An older hub lists none.
    var listsWatchSitesVisited: Bool { (about?.listsWatchSitesVisited ?? false) && offers(HubFeature.watches) }

    /// Terminal sessions' live state and their "Needs you" rows (hub-api.md §8.3 `live`).
    var listsLiveSessions: Bool { about?.listsLiveSessions ?? false }

    /// What the notification buttons may offer: `dev_to_session` only where it is listed.
    func offersButton(_ feature: HubFeature) -> Bool {
        feature == .devToSession ? sendsToSessions : offers(feature)
    }

    /// The hub follows releases and can say so: the server's updates came with API level 2
    /// (hub-api.md §24). An older hub shows nothing of them.
    var offersUpdates: Bool { (about?.level ?? 0) >= 2 }

    /// Whether the hub serves anything of a space: one of the places of its hub.
    func offers(_ space: Space) -> Bool {
        Place.hub(space).contains(where: offers)
    }

    /// The spaces the hub serves nothing of: no tab on iPhone, no sidebar section on Mac.
    var hiddenSpaces: Set<Space> {
        Set([Space.pro, .perso].filter { !offers($0) })
    }

    /// Left out by a hub that lists its features: not worth asking for. A hub that does not
    /// list them is asked, so a feature found missing by a `404` shows again once it answers.
    func isTurnedOff(_ feature: HubFeature) -> Bool {
        about?.features != nil && !offers(feature)
    }

    /// The first feature a screen needs that the hub does not serve (turned off there, or
    /// never set up), if any.
    func missingFeature(for route: Route) -> HubFeature? {
        route.features.first { !offers($0) }
    }

    func record(_ feature: HubFeature, served: Bool) {
        let changed = served ? missing.remove(feature) != nil : missing.insert(feature).inserted
        if changed { save() }
    }

    func update(_ about: HubAbout) {
        self.about = about
        KBRoot.assistantName = about.assistantName
        if let listed = about.features {
            let known = Set(listed.compactMap(HubFeature.init(rawValue:)))
            missing = Set(HubFeature.allCases).subtracting(known)
        }
        save()
        onAbout?()
    }

    /// Told after every `/about` read (Santé's first offer).
    @ObservationIgnored var onAbout: (@MainActor () -> Void)?

    /// The hub lists Apple Health in `/about`: a hub that lists no features is not taken for one that serves it.
    var listsAppleHealth: Bool { about?.features?.contains(HubFeature.appleHealth.rawValue) == true }

    /// The hub lists local usage analytics in `/about` (§35): a hub that lists no features is not
    /// taken for one that serves it, so the app sends nothing to it.
    var listsUsageAnalytics: Bool { about?.features?.contains(HubFeature.usageAnalytics.rawValue) == true }

    /// Mon profil: the hub lists it, or this is the demo. An older hub, or one that lists no
    /// features, keeps its screens as they were.
    var servesHealthProfile: Bool {
        servesEverything || about?.features?.contains(HubFeature.healthProfile.rawValue) == true
    }

    /// The door, the car and a transfer proved on their own card, and Face ID or Touch ID in
    /// Sécurité (hub-api.md §2.12): only where the hub lists it, so never in the demo.
    var takesProofCards: Bool { mocksProofCards || (about?.takesProofCards ?? false) && offers(HubFeature.chat) }

    /// Emoji reactions in the chat (hub-api.md §20.9): the hub lists them, or this is the demo.
    var takesChatReactions: Bool { servesEverything || about?.takesChatReactions == true }
    /// Whether the hub reads the screen a chat message is written from (API §20.10).
    var sendsChatContext: Bool { servesEverything || about?.sendsChatContext == true }

    /// `-HubMockProof` (`AppModel` sets it).
    @ObservationIgnored var mocksProofCards = false

    /// A purchase approved on its own card with the saved card's security code (hub-api.md §45):
    /// only where the hub lists `payments`, off by default there, so never in the demo.
    var takesPaymentCards: Bool { servesPayments && offers(HubFeature.chat) }

    /// Paiements is listed by the hub. A hub that lists no features, or the demo, is never taken
    /// for one that pays.
    var servesPayments: Bool { mocksPayments || (about?.takesPaymentCards ?? false) && offers(HubFeature.payments) }

    /// `-HubMockProof payment` (`AppModel` sets it).
    @ObservationIgnored var mocksPayments = false

    /// The Bilan d'usage screen has something to show: the hub lists it, or this is the demo.
    var servesUsageAnalytics: Bool { servesEverything || listsUsageAnalytics }

    /// Asks the hub for `/about`: at launch, back in the foreground, after a switch and on a
    /// push naming `features` (hub-api.md §2.5) or `about` (§44). A hub without the route keeps
    /// the defaults. Sent with the device's token: the assistant's face is told to a paired app only.
    func refresh(using client: any HubClientProtocol) async {
        guard let about = try? await client.send(Routes.Hub.aboutAsDevice()) else { return }
        update(about)
    }

    func forget() {
        about = nil
        KBRoot.assistantName = nil
        missing = []
        defaults?.removeObject(forKey: Self.key)
        announced = nil
        if defaults != nil {
            FeatureAvailability.missing = []
            FeatureAvailability.takesProofCards = false
            AssistantName.forget()
        }
    }

    private struct Saved: Codable, Sendable {
        var about: HubAbout?
        var missing: Set<HubFeature>
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(Saved(about: about, missing: missing)) else { return }
        defaults?.set(data, forKey: Self.key)
        // Siri, the controls and the Shortcuts sheet say the assistant's name.
        if defaults != nil {
            AssistantName.saved = about?.assistantName ?? ""
            FeatureAvailability.takesProofCards = takesProofCards
        }
        guard missing != announced else { return }
        announced = missing
        // The widgets, controls and intents read it from the App Group; the mock and the
        // previews (no defaults) never write it.
        if defaults != nil { FeatureAvailability.missing = missing }
        onChange?()
    }
}

extension Place {
    /// The hub features a place reads; empty for the places every hub has.
    var features: [HubFeature] {
        switch self {
        case .today, .timers: []
        case .chat: [.chat]
        case .knowledge: [.knowledge]
        case .pullRequests, .reviews, .pipelines, .issues, .repos: [.dev]
        case .proReminders, .persoReminders: [.reminders]
        case .handoffs: [.handoffs]
        case .sessions: [.sessions]
        case .health: [.meals, .guides, .goals, .healthProfile]
        case .healthProfile: [.healthProfile]
        case .sport: [.guides]
        case .recipes, .guides: [.guides]
        case .meals: [.meals]
        case .activity: [.goals]
        case .proProjects, .persoProjects: [.projects]
        case .tasks: [.tasks]
        case .assistant: [.portrait, .dreams, .followups, .sentinel, .autonomy, .mailSend, .payments]
        case .places: [.location]
        case .mails: [.mailAutomations]
        case .animalTranslation: [.animalTranslation]
        case .watches: [.watches]
        case .persoBanking: [.banking]
        // Either is enough: the business banks, or Qonto alone.
        case .proBanking: [.banking, .qonto]
        }
    }
}

extension Route {
    /// The hub features a screen needs, all of them; empty for the screens every hub has. A
    /// screen of a feature the hub does not serve shows "turned off on your hub" instead
    /// (`RouteView`), whatever opened it: a tab, a deep link, a notification, an intent.
    var features: [HubFeature] {
        switch self {
        case .today, .hub, .timers, .search, .onboarding: []
        case .dev(.pullRequestFiles): [.dev, .devPrFiles]
        case .dev(.deployment): [.dev, .devDeployments]
        case .dev: [.dev]
        case .reminders(.sendToAssistant): [.reminders, .requests]
        case .reminders: [.reminders]
        case .handoffs(.sendToAssistant): [.handoffs, .requests]
        case .handoffs: [.handoffs]
        case .tasks: [.tasks]
        case .sessions(.automations), .sessions(.automation): [.sessions, .automations]
        case .sessions(.changes): [.sessions, .sessionsChanges]
        case .sessions(.files): [.sessions, .sessionsFiles]
        case .sessions(.git): [.sessions, .sessionsGit]
        case .sessions: [.sessions]
        case .sport, .runner, .guide: [.guides]
        case .recipes(.addMeal): [.guides, .meals]
        case .recipes(.askAssistant): [.guides, .requests]
        case .recipes: [.guides]
        case .meals: [.meals]
        case .activity: [.goals]
        case .health(.home): []
        case .health(.profile): [.healthProfile]
        case .projects: [.projects]
        case .animalTranslation: [.animalTranslation]
        case .watches: [.watches]
        // Pro's screen stands on the banks or on Qonto alone: it shows what the hub serves.
        case .banking(.accounts(space: .pro)): []
        case .banking(.qontoAccount): [.qonto]
        case .banking: [.banking]
        case .knowledge: [.knowledge]
        case .settings(let route): route.features
        case .chat: [.chat]
        }
    }
}

extension SettingsRoute {
    var features: [HubFeature] {
        switch self {
        case .followUps: [.followups]
        case .sentinel: [.sentinel]
        case .approvals: [.autonomy]
        case .portrait, .portraitFacts, .portraitGuesses: [.portrait]
        case .dreams: [.dreams]
        case .places, .placesHome: [.location]
        case .addComputer: [.computersSetup]
        case .mailsHome: [.mailAutomations]
        case .mailSend: [.mailSend]
        case .payments: [.payments]
        case .repos: [.dev]
        case .tools: [.mcpServer]
        case .section(let section): section.feature.map { [$0] } ?? []
        default: []
        }
    }
}

extension SettingsRoute.Section {
    /// The hub feature a section of Réglages is about; `nil` for this device's own.
    var feature: HubFeature? {
        switch self {
        case .workout: .guides
        case .meals: .meals
        case .health: .appleHealth
        case .usage: .usageAnalytics
        case .sessions: .sessions
        case .accounts: .accounts
        case .models: .models
        case .banking: .banking
        default: nil
        }
    }
}
