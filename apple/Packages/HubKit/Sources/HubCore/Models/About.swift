import Foundation

/// `GET /about`, answered without a token: what the hub says about itself before and after
/// pairing. Every field is optional, so an older hub (or one that has no such route) still pairs:
/// the app then calls the assistant "Assistant" and finds the features by asking for them.
public struct HubAbout: Codable, Hashable, Sendable {
    /// The name the user gave the assistant on the hub ("Assistant" when unset).
    public var assistantName: String?
    /// The languages the hub speaks, most preferred first (`["en", "fr"]`).
    public var languages: [String]?
    /// The feature groups the hub serves (`HubFeature` raw values), when it lists them.
    public var features: [String]?
    /// The hub's id at the push relay, when it pushes through one (hub-api.md §11.4).
    public var relayHub: String?
    /// What the hub's API may be relied on for (docs/compat.md); absent on 1.3.0 and before.
    public var apiLevel: Int?
    /// The hub's release ("1.4.0"), told to a paired app only.
    public var version: String?
    /// The picture chosen for the assistant (`FaceVersion.image`, hub-api.md §44), told to a
    /// paired app only; `nil` for its initial.
    public var assistantFace: String?
    /// The chosen face's expressions, each one's picture (hub-api.md §44.1); `nil` for a face
    /// that is one picture, and from a hub before level 9.
    public var assistantExpressions: [String: String]?
    /// How the face moves as it takes one of these expressions, for those that move only
    /// (`FaceMotion`); `nil` without any, and from a hub before level 10.
    public var assistantExpressionMotions: [String: String]?

    public init(
        assistantName: String? = nil,
        languages: [String]? = nil,
        features: [String]? = nil,
        relayHub: String? = nil,
        apiLevel: Int? = nil,
        version: String? = nil,
        assistantFace: String? = nil,
        assistantExpressions: [String: String]? = nil,
        assistantExpressionMotions: [String: String]? = nil
    ) {
        self.assistantName = assistantName
        self.languages = languages
        self.features = features
        self.relayHub = relayHub
        self.apiLevel = apiLevel
        self.version = version
        self.assistantFace = assistantFace
        self.assistantExpressions = assistantExpressions
        self.assistantExpressionMotions = assistantExpressionMotions
    }

    enum CodingKeys: String, CodingKey {
        case assistantName = "assistant_name"
        case languages, features
        case relayHub = "relay_hub"
        case apiLevel = "api_level"
        case version
        case assistantFace = "assistant_face"
        case assistantExpressions = "assistant_expressions"
        case assistantExpressionMotions = "assistant_expression_motions"
    }

    /// A field of a shape this app does not know is left out, never a failure: an older app
    /// keeps reading a newer hub (docs/compat.md).
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        assistantName = try? values.decodeIfPresent(String.self, forKey: .assistantName)
        languages = try? values.decodeIfPresent([String].self, forKey: .languages)
        features = try? values.decodeIfPresent([String].self, forKey: .features)
        relayHub = try? values.decodeIfPresent(String.self, forKey: .relayHub)
        apiLevel = try? values.decodeIfPresent(Int.self, forKey: .apiLevel)
        version = try? values.decodeIfPresent(String.self, forKey: .version)
        assistantFace = (try? values.decodeIfPresent(String.self, forKey: .assistantFace)).flatMap { FaceVersion.isImageName($0) ? $0 : nil }
        let looks = FaceVersion.looks(try? values.decodeIfPresent([String: LooseString].self, forKey: .assistantExpressions))
        assistantExpressions = assistantFace == nil || looks.isEmpty ? nil : looks
        let told = (try? values.decodeIfPresent([String: LooseString].self, forKey: .assistantExpressionMotions)) ?? [:]
        let moves = told.compactMapValues(\.text).filter { looks[$0.key] != nil }
        assistantExpressionMotions = assistantFace == nil || moves.isEmpty ? nil : moves
    }

    public static let defaultAssistantName = "Assistant"

    /// The API level to check before calling what a level brought: 0 for a hub that does not
    /// say (1.3.0 and before). A route still answering `404 not_found` means "not on this hub".
    public var level: Int { max(apiLevel ?? 0, 0) }

    /// The hub serves "Needs you" (hub-api.md §5.1): it lists `needs_you`. An older hub, or one
    /// that lists no features, gets Today as before: no read state, no mutes.
    public var listsNeedsYou: Bool {
        features?.contains(HubFeature.needsYou.rawValue) == true
    }

    /// The hub keeps rows of "À traiter" marked handled (hub-api.md §5.1): it lists
    /// `needs_you_handled` with `needs_you`. An older hub offers no such action.
    public var listsNeedsYouHandled: Bool {
        guard let features else { return false }
        return [HubFeature.needsYou, .needsYouHandled].allSatisfy { features.contains($0.rawValue) }
    }

    /// The hub hides one listing of a watch for good and brings it back (hub-api.md §26): it
    /// lists `watches_hide` with `watches`. An older hub, or one that lists no features, offers
    /// no Hide.
    public var hidesWatchOffers: Bool {
        guard let features else { return false }
        return [HubFeature.watchesHide, .watches].allSatisfy { features.contains($0.rawValue) }
    }

    /// The hub tells where terminal sessions stand (hub-api.md §8.3 `live`) and lists those
    /// waiting in their terminal in "Needs you" when asked (`live=1`, §5.1).
    public var listsLiveSessions: Bool {
        features?.contains(HubFeature.sessionsLiveState.rawValue) == true
    }

    /// The hub runs `!` shell commands from the composer (hub-api.md §8.4): it lists
    /// `sessions_shell` with `sessions_remote`. An older hub, or one that lists no features, has
    /// no `!` mode.
    public var runsShellCommands: Bool {
        guard let features else { return false }
        return features.contains(HubFeature.sessionsShell.rawValue) && features.contains(HubFeature.sessionsRemote.rawValue)
    }

    /// The hub keeps commands saved per repo for the `!` mode: it lists `sessions_quick_commands`
    /// with `sessions_remote` and `sessions_shell`. An older hub, or one that lists no features,
    /// offers none.
    public var keepsQuickCommands: Bool {
        guard let features else { return false }
        return features.contains(HubFeature.sessionsQuickCommands.rawValue) && runsShellCommands
    }

    /// The hub names each session's coding agent and starts sessions with another agent than
    /// Claude Code (hub-api.md §8.4): it lists `sessions_agents`. An older hub, or one that
    /// lists no features, shows Claude Code alone, as before.
    public var drivesOtherAgents: Bool {
        features?.contains(HubFeature.sessionsAgents.rawValue) == true
    }

    /// One prompt raced by several agents or models, compared, one kept (hub-api.md §8.10): it
    /// lists `sessions_race`. An older hub offers no race.
    public var racesAgents: Bool {
        features?.contains(HubFeature.sessionsRace.rawValue) == true
    }

    /// The hub reads a session's changes on its computer and keeps notes on them (hub-api.md
    /// §8.12): it lists `sessions_changes`. An older hub shows no "Modifications".
    public var readsSessionChanges: Bool {
        features?.contains(HubFeature.sessionsChanges.rawValue) == true
    }

    /// The hub keeps each session's own status line and phase (hub-api.md §8.20): it lists
    /// `sessions_status`. An older hub shows none of it.
    public var showsSessionStatus: Bool {
        features?.contains(HubFeature.sessionsStatus.rawValue) == true
    }

    /// The hub lists, opens and adds files of a session's folder (hub-api.md §8.21): it lists
    /// `sessions_files`. An older hub shows no "Fichiers".
    public var readsSessionFiles: Bool {
        features?.contains(HubFeature.sessionsFiles.rawValue) == true
    }

    /// The hub rewinds a session to one of its messages, files included, and forks it from there
    /// (hub-api.md §8.25): it lists `sessions_rewind`. An older hub shows neither action.
    public var rewindsSessions: Bool {
        features?.contains(HubFeature.sessionsRewind.rawValue) == true
    }

    /// The hub runs a session's workers (hub-api.md §8.24): it lists `sessions_workers`. An older
    /// hub shows neither the dock nor the settings.
    public var runsSessionWorkers: Bool {
        features?.contains(HubFeature.sessionsWorkers.rawValue) == true
    }

    /// The hub lists a session's commands and skills for the `/` menu (hub-api.md §8.26): it lists
    /// `sessions_slash`. An older hub shows no such menu.
    public var readsSlashCommands: Bool {
        features?.contains(HubFeature.sessionsSlash.rawValue) == true
    }

    /// The hub keeps prompts saved per repository or for all (§8.26): it lists `sessions_saved_prompts`.
    public var keepsSavedPrompts: Bool {
        features?.contains(HubFeature.sessionsSavedPrompts.rawValue) == true
    }

    /// The hub commits, pushes and opens a pull request from a session's folder (hub-api.md
    /// §8.19): it lists `sessions_git`. An older hub shows none of it.
    public var runsSessionGit: Bool {
        features?.contains(HubFeature.sessionsGit.rawValue) == true
    }

    /// The hub lists a computer's worktrees and removes them on request (hub-api.md §8.13): it
    /// lists `sessions_worktrees`. An older hub shows none of it.
    public var managesWorktrees: Bool {
        features?.contains(HubFeature.sessionsWorktrees.rawValue) == true
    }

    /// The hub starts a session from an issue or a pull request, on a chosen base, with a prompt
    /// template per repo (hub-api.md §8.4): it lists `sessions_from_issue`. An older hub offers none.
    public var startsFromIssue: Bool {
        features?.contains(HubFeature.sessionsFromIssue.rawValue) == true
    }

    /// The hub wakes computers and asks their runners to put them to sleep, and says each one's
    /// state (hub-api.md §8.9): it lists `computers_power`. An older hub offers neither button.
    public var powersComputers: Bool {
        features?.contains(HubFeature.computersPower.rawValue) == true
    }

    /// The hub serves the one-line computer installer (`GET /computers/install`) and its codes
    /// (hub-api.md §8.9): it lists `computers_setup`. An older hub offers no "Ajouter un ordinateur".
    public var setsUpComputers: Bool {
        features?.contains(HubFeature.computersSetup.rawValue) == true
    }

    /// The hub shows a computer's agent programs, their sign-in and update, its checks and its
    /// connection log (hub-api.md §8.18): it lists `computers_clis`. An older hub shows none of it.
    public var readsAgentClis: Bool {
        features?.contains(HubFeature.computersClis.rawValue) == true
    }

    /// The hub shows a computer's MCP servers and skills and turns a server off for the runs the
    /// app starts (hub-api.md §8.23): it lists `computers_mcp`. An older hub shows none of it.
    public var readsAgentMcp: Bool {
        features?.contains(HubFeature.computersMcp.rawValue) == true
    }

    /// The hub shows a computer's accounts per agent and switches the one the next runs use
    /// (hub-api.md §8.27): it lists `computers_accounts`. An older hub shows none of it.
    public var readsAgentAccounts: Bool {
        features?.contains(HubFeature.computersAccounts.rawValue) == true
    }

    /// The hub counts the agents' time, the sessions started and the pull requests per week,
    /// computer and repository (hub-api.md §8.27): it lists `sessions_stats`.
    public var readsSessionStats: Bool {
        features?.contains(HubFeature.sessionsStats.rawValue) == true
    }

    /// The hub lets a session's queue be edited, a failed message be retried and a task be stopped
    /// (hub-api.md §8.17): it lists `sessions_queue`. An older hub offers none of it.
    public var controlsSessionQueue: Bool {
        features?.contains(HubFeature.sessionsQueue.rawValue) == true
    }

    /// A message may close the terminal its session is open in (hub-api.md §8.17): the hub lists
    /// `sessions_take_over`. With an older one such a message waits until the terminal is closed.
    public var takesSessionsOver: Bool {
        features?.contains(HubFeature.sessionsTakeOver.rawValue) == true
    }

    /// The hub keeps a watch's radius in metres (hub-api.md §26): it lists `watches_radius_m`.
    /// An older hub keeps whole kilometres, and gets them.
    public var keepsWatchRadiusMetres: Bool {
        features?.contains(HubFeature.watchesRadiusM.rawValue) == true
    }

    /// The hub lists the sites a watch's runs reached (hub-api.md §26, `visited`): it lists
    /// `watches_visited` with `watches`. An older hub offers no Sites visited.
    public var listsWatchSitesVisited: Bool {
        guard let features else { return false }
        return [HubFeature.watchesVisited, .watches].allSatisfy { features.contains($0.rawValue) }
    }

    /// The hub runs automations (hub-api.md §34): it lists `automations`. An older hub never
    /// has them; one that lists no features is left to its `GET /automations` answer.
    public var runsAutomations: Bool {
        features.map { $0.contains(HubFeature.automations.rawValue) } ?? true
    }

    /// The hub takes the user's proof on an action's own card, and Face ID or Touch ID (hub-api.md
    /// §2.12): it lists `proof_cards`. An older hub refuses the `cards` field with `422`.
    public var takesProofCards: Bool {
        features?.contains(HubFeature.proofCards.rawValue) == true
    }

    /// The hub pays on a shop's site with a saved card, each purchase approved on its own card
    /// (hub-api.md §45): it lists `payments`. Off by default there; an older hub never has it.
    public var takesPaymentCards: Bool {
        features?.contains(HubFeature.payments.rawValue) == true
    }

    /// The hub takes and keeps emoji reactions in the chat (hub-api.md §20.9): it lists
    /// `chat_reactions`. An older hub refuses the `reactions` field with `422`.
    public var takesChatReactions: Bool {
        features?.contains(HubFeature.chatReactions.rawValue) == true
    }

    /// The hub reads the screen a chat message is written from (hub-api.md §20.10): it lists
    /// `chat_context`. An older hub refuses the `context` field with `422`.
    public var sendsChatContext: Bool {
        features?.contains(HubFeature.chatContext.rawValue) == true
    }

    /// The name to show: the hub's, trimmed and at most 40 characters, else "Assistant".
    public var displayName: String {
        let trimmed = (assistantName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.defaultAssistantName : String(trimmed.prefix(40))
    }
}

/// The groups of routes a hub may or may not serve. A hub built without one of them, or where
/// the user turned it off (hub-api.md §2.5), answers its routes `404 not_found` and leaves it out
/// of `/about`, and the app hides what depends on it.
public enum HubFeature: String, CaseIterable, Codable, Hashable, Sendable {
    case dev
    case reminders
    case handoffs
    case tasks
    case sessions
    case guides
    case meals
    case knowledge = "kb"
    case location
    case followups
    case sentinel
    case autonomy
    /// What the assistant learned about the user: the portrait, the memory, the guesses.
    case portrait
    /// What the assistant thought about at night.
    case dreams
    /// "Envoyer à l'assistant", "Demander à l'assistant": a request answered in the chat.
    case requests
    /// A handoff sent to a coding job.
    case jobs
    /// The chat with the assistant inside the app (§20).
    case chat
    /// Choosing the main chats, where the assistant writes by itself (Réglages › Assistant).
    case mainChannels = "main_channels"
    /// The Mails screen: the mail rules, the sender rules offered, and what they did (§25).
    case mailAutomations = "mail_automations"
    /// The Watches screen: searches and prices followed across sites (§26).
    case watches
    /// One listing of a watch hidden for good, and Hidden listings to bring it back (§26). Listed
    /// with `watches`; checked with `HubAbout.hidesWatchOffers`.
    case watchesHide = "watches_hide"
    /// A watch's radius in metres, from 100 m (§26 "The radius"). Listed with `watches`; checked
    /// with `HubAbout.keepsWatchRadiusMetres`.
    case watchesRadiusM = "watches_radius_m"
    /// The sites a watch's runs reached, even those that gave nothing (§26 `visited`). Listed with
    /// `watches`; checked with `HubAbout.listsWatchSitesVisited`.
    case watchesVisited = "watches_visited"
    /// Emails the assistant drafted, sent on the user's tap on each one: the per-mailbox switch,
    /// the sends, the few seconds to cancel (Réglages › Assistant › Envoi des mails).
    case mailSend = "mail_send"
    /// The Accounts screen: every mail, calendar and contacts account, added and paused from here (§28).
    case accounts
    /// The Activity screen: long-term goals and this week at a glance (§30).
    case goals
    /// What the app reads from Apple Health, sent to this hub only (§32). iPhone and iPad.
    case appleHealth = "apple_health"
    /// Projects: long tasks planned in dated steps whose validated ones are reminders (§33).
    case projects
    /// "Envoyer à la session": a failed run, a review comment or a conflict sent to the pull
    /// request's coding session, on the user's tap (§8.4). Checked with `HubAbout.sendsDevToSessions`.
    case devToSession = "dev_to_session"
    /// Talking to a Claude Code session and starting one from the app (§8.4). Only with `sessions`.
    case sessionsRemote = "sessions_remote"
    /// The Claude plan's 5-hour and weekly gauges per computer, and each session's estimated
    /// cost and lines (§8.3, §8.6). Only with `sessions`.
    case sessionsUsage = "sessions_usage"
    /// A GitHub pull request's changed files and their hunks (§7.1); with `dev_to_session`, a hunk
    /// can be explained by the PR's session. Checked with `HubAbout.readsPullRequestFiles`.
    case devPrFiles = "dev_pr_files"
    /// The user's review notes pinned on those files, kept per PR on the hub and sent to the
    /// PR's session as one message (§7.6). Checked with `HubAbout.keepsPullRequestNotes`.
    case devPrNotes = "dev_pr_notes"
    /// A GitHub pull request's conversation, and acting in it: reply, comment, react, ready or
    /// draft, close and reopen (§7.4). Checked with `HubAbout.actsOnPullRequests`.
    case devPrActions = "dev_pr_actions"
    /// Several of a PR's failed checks, review comments and conflict sent to its session as one
    /// message (§8.5, topic `batch`). Checked with `HubAbout.batchesSessionMessages`.
    case devBatchSend = "dev_batch_send"
    /// GitHub's auto-merge turned on or off on a PR (§7.4). Checked with `HubAbout.togglesAutoMerge`.
    case devAutoMerge = "dev_auto_merge"
    /// A PR's title and description edited, reviewers requested or removed (§7.4), and a run's
    /// failed jobs alone re-run (§7.3). Checked with `HubAbout.managesPullRequests`.
    case devPrManage = "dev_pr_manage"
    /// A GitHub PR's files marked viewed, synced with GitHub (§7.4). Checked with
    /// `HubAbout.marksFilesViewed`.
    case devPrViewed = "dev_pr_viewed"
    /// A PR added to, or taken out of, the repository's merge queue (§7.4). Checked with
    /// `HubAbout.queuesPullRequests`.
    case devMergeQueue = "dev_merge_queue"
    /// The stack of PRs a PR is in, and a PR opened on top of another (§7.4). Checked with
    /// `HubAbout.stacksPullRequests`.
    case devPrStacks = "dev_pr_stacks"
    /// Review threads resolved on GitHub once a new commit follows (§7.4). Checked with
    /// `HubAbout.resolvesThreadsAfterPush`.
    case devThreadResolve = "dev_thread_resolve"
    /// GitHub deployments waiting for a review, approved or rejected from the app (§7.5).
    /// Checked with `HubAbout.reviewsDeployments`.
    case devDeployments = "dev_deployments"
    /// A GitHub PR merged before its branch rules are met, when GitHub lets the user (§7.4).
    /// Checked with `HubAbout.forcesMerges`.
    case devForceMerge = "dev_force_merge"
    /// Runs GitHub holds until someone approves them, an outside contributor's PR (§7.5).
    /// Checked with `HubAbout.approvesRuns`.
    case devRunApprovals = "dev_run_approvals"
    /// Today's one "Needs you" inbox: the sessions' prompts and the deployments waiting in "À
    /// traiter", read state synced across devices, mutes and sounds (§5.1). Checked with
    /// `HubAbout.listsNeedsYou`.
    case needsYou = "needs_you"
    /// Any row of "À traiter" marked handled, on every device, until something new happens on
    /// it (§5.1). Checked with `HubAbout.listsNeedsYouHandled`.
    case needsYouHandled = "needs_you_handled"
    /// The live state of terminal sessions (working, needs you, done, failed) from their
    /// computer's hooks, on each session (`live`, §8.3), and "Needs you" rows for those that
    /// wait in their terminal (§5.1, `live=1`). Checked with `HubAbout.listsLiveSessions`.
    case sessionsLiveState = "sessions_live_state"
    /// Automations: a prompt sent on a schedule or on an event to a session or a coding job (§34).
    /// Checked with `HubAbout.runsAutomations`.
    case automations
    /// Claude's plan on a session: its to-do list or its tasks, the steps ticking as it works
    /// (§8.3 `plan`). Only with `sessions`; an older hub sends no plan.
    case sessionsPlan = "sessions_plan"
    /// A PR linked to a session, or unlinked, by hand (§8.8). Only with `sessions`; an older hub
    /// serves neither route and `prs` carries no `manual` mark.
    case sessionsPrLinksManual = "sessions_pr_links_manual"
    /// Rename, pin, archive, note and delete a session, and its "done means" line (§8.3). Only
    /// with `sessions`; an older hub has no `PATCH` or `DELETE /sessions/{id}`.
    case sessionsManage = "sessions_manage"
    /// A session's PR news as lines of its transcript, and the per-session switch that fixes
    /// failed checks by itself, capped (§8.14). Only with `sessions`; an older hub has no route.
    case sessionsCiWatch = "sessions_ci_watch"
    /// Hand a session to another agent or model, and continue one after its usage limit resets
    /// (§8.16). Only with `sessions`; an older hub has none of these routes.
    case sessionsHandoff = "sessions_handoff"
    /// An open handoff started as a coding session, with the agent the user picks (§6.2). Only with
    /// `handoffs` and `sessions_remote`; an older hub has no route for it.
    case handoffSessions = "handoff_sessions"
    /// A session's dev servers, opened at the computer's own address (§8.15). Only with
    /// `sessions`; an older hub has no route for it.
    case sessionsDevServers = "sessions_dev_servers"
    /// An interactive terminal in a session's folder, on a pseudo-terminal the runner owns (§8.22).
    /// Only with `sessions`, a trusted device, and the computer's own switch (`terminal on`); an
    /// older hub has no route for it.
    case sessionsTerminal = "sessions_terminal"
    /// Commit, push and open a pull request from a session's folder (§8.19). Only with
    /// `sessions`; an older hub has no route for it. Checked with `HubAbout.runsSessionGit`.
    case sessionsGit = "sessions_git"
    /// A session's own one-line status and phase on its summaries (§8.20). Only with `sessions`;
    /// an older hub sends none. Checked with `HubAbout.showsSessionStatus`.
    case sessionsStatus = "sessions_status"
    /// A session's files listed, opened read-only and added to (§8.21). Only with `sessions`; an
    /// older hub has no route for it. Checked with `HubAbout.readsSessionFiles`.
    case sessionsFiles = "sessions_files"
    /// A session rewound to one of its messages (its files put back too) and forked from there
    /// (§8.25). Only with `sessions`; an older hub has no route for it. Checked with
    /// `HubAbout.rewindsSessions`.
    case sessionsRewind = "sessions_rewind"
    /// The worker sessions a session started, with their reports, and the computers where one may
    /// (§8.24). Only with `sessions`. Checked with `HubAbout.runsSessionWorkers`.
    case sessionsWorkers = "sessions_workers"
    /// A session's commands and skills for the `/` menu (§8.26). Only with `sessions`. Checked with
    /// `HubAbout.readsSlashCommands`.
    case sessionsSlash = "sessions_slash"
    /// Prompts saved per repository or for all (§8.26). Only with `sessions`. Checked with
    /// `HubAbout.keepsSavedPrompts`.
    case sessionsSavedPrompts = "sessions_saved_prompts"
    /// Each computer's battery, CPU, memory, free disk and uptime, with when it was last seen
    /// (§8.9). Only with `sessions`; an older hub has no route for it.
    case computersStatus = "computers_status"
    /// Each computer's state, Wake (WAKE_DEVICES) and Sleep (allowed on the computer itself) in
    /// Réglages › Appareils (§8.9). Listed with `computers_status`; an older hub lists neither.
    case computersPower = "computers_power"
    /// "Ajouter un ordinateur": the line that installs the uploader, and the runner, on a
    /// computer (`GET /computers/install`, §8.9). Listed with `computers_status`; checked with
    /// `HubAbout.setsUpComputers`.
    case computersSetup = "computers_setup"
    /// A computer's agent programs (Claude Code, Codex) with their version, sign-in and update, its
    /// checks and its connection log (§8.18). Checked with `HubAbout.readsAgentClis`.
    case computersClis = "computers_clis"
    /// A computer's MCP servers and skills, and an off switch for the runs the app starts
    /// (§8.23). Checked with `HubAbout.readsAgentMcp`.
    case computersMcp = "computers_mcp"
    /// Several accounts per agent on a computer, switched for the next runs from a trusted device
    /// (§8.27). Checked with `HubAbout.readsAgentAccounts`.
    case computersAccounts = "computers_accounts"
    /// The agent time, sessions started and pull requests per week, computer and repository
    /// (§8.27). Checked with `HubAbout.readsSessionStats`.
    case sessionsStats = "sessions_stats"
    /// A session's waiting messages edited, moved and merged, a failed one that pauses the queue, a
    /// reply cut off and one sub-agent or task stopped (§8.17). Checked with `HubAbout.controlsSessionQueue`.
    case sessionsQueue = "sessions_queue"
    /// A session open in a terminal closed there and continued from the app (§8.17). Checked with
    /// `HubAbout.takesSessionsOver`.
    case sessionsTakeOver = "sessions_take_over"
    /// The start of Claude's latest reply on each session of the list (§8.3 `last_reply`).
    case sessionsLastReply = "sessions_last_reply"
    /// A push when a run or a terminal session ends, and each device's delivery rules for the
    /// pushes of sessions (§11.3). An older hub lists neither.
    case sessionsAlerts = "sessions_alerts"
    /// Local usage analytics: screens and actions used, kept on this hub only (§35). The app
    /// sends nothing unless the hub lists it (`HubCapabilities.listsUsageAnalytics`).
    case usageAnalytics = "usage_analytics"
    /// A `!` shell command typed in the composer, run once in the session's folder after the
    /// user confirmed it (§8.4 "Shell commands"). Listed with `sessions_remote`; an older hub
    /// lists neither. Checked with `HubAbout.runsShellCommands`.
    case sessionsShell = "sessions_shell"
    /// Commands saved per repo that fill the `!` mode, the session's folder on its computer, and
    /// the computers' client versions (§8.4 "Quick commands", §8.9). Checked with
    /// `HubAbout.keepsQuickCommands`.
    case sessionsQuickCommands = "sessions_quick_commands"

    /// Each session's coding agent, and new sessions with Codex where the computer has it
    /// (§8.4 "Other coding agents"). Checked with `HubAbout.drivesOtherAgents`.
    case sessionsAgents = "sessions_agents"

    /// One prompt raced by several runs, compared side by side, one kept (§8.10). Checked with
    /// `HubAbout.racesAgents`.
    case sessionsRace = "sessions_race"
    case sessionsFromIssue = "sessions_from_issue"

    /// A session's changes on its computer (committed and not yet), notes pinned on their lines
    /// and sent to the session as one message (§8.12). Checked with `HubAbout.readsSessionChanges`.
    case sessionsChanges = "sessions_changes"

    /// A computer's worktrees listed with their size and git state, removed on demand, and the
    /// branches its runner kept (§8.13). Checked with `HubAbout.managesWorktrees`.
    case sessionsWorktrees = "sessions_worktrees"

    /// Réglages › Modèles and the switch by the chat's composer: the models that may answer,
    /// added and picked from the app (§36). An older hub never has them.
    case models

    /// Connected tools: other programs reading the hub over MCP, and the messages they ask to send
    /// (§39). An older hub never has them.
    case mcpServer = "mcp_server"

    /// Réglages › Comptes bancaires: the banks connected with the user's consent, read-only, their
    /// accounts and balances, and the standing alerts (§41). An older hub never has them.
    case banking

    /// The Pro hub's Qonto part: each organisation's accounts, unpaid invoices and drafts, read-only
    /// (`GET /qonto`). Listed when the hub has a Qonto connector.
    case qonto

    /// The notes the server writes from the coding sessions, in Savoir (§14.8). An older hub
    /// never has them.
    case sessionNotes = "session_notes"
    /// The notes on one subject brought together each night, and undone from the app (§14.9).
    case noteMerges = "kb_merge_notes"

    /// The user's health profile and their own daily targets (§43). Checked with
    /// `HubCapabilities.servesHealthProfile`.
    case healthProfile = "health_profile"

    /// One animal's sounds learned from the user's recordings (§40), under test: turned on on the
    /// server alone. An older hub never has it.
    case animalTranslation = "animal_translation"

    /// The door, the car and a transfer proved on their own card, by a code or Face ID / Touch ID
    /// (§2.12, §20.5). Checked with `HubAbout.takesProofCards`.
    case proofCards = "proof_cards"

    /// A purchase on a shop's site with the saved card, approved on its own card with the card's
    /// security code (§45): Réglages › Assistant › Paiements. Checked with `HubAbout.takesPaymentCards`.
    case payments

    /// Emoji reactions in the chat, both ways (§20.9). Checked with `HubAbout.takesChatReactions`.
    case chatReactions = "chat_reactions"
    case chatContext = "chat_context"

    /// The feature whose list or root a request path reads (`/dev`, `/kb/graph`), or `nil` for
    /// paths that are not a feature's root (an item, a write, the core routes).
    public init?(rootPath path: String) {
        switch path {
        case "/dev": self = .dev
        case "/reminders": self = .reminders
        case "/handoffs": self = .handoffs
        case "/tasks": self = .tasks
        case "/sessions": self = .sessions
        case "/guides": self = .guides
        case "/meals": self = .meals
        case "/kb/graph": self = .knowledge
        case "/location/zones": self = .location
        case "/followups": self = .followups
        case "/sentinel": self = .sentinel
        case "/autonomy": self = .autonomy
        case "/portrait": self = .portrait
        case "/dreams": self = .dreams
        case "/chat": self = .chat
        case "/main-channels": self = .mainChannels
        case "/mail/automations/rules": self = .mailAutomations
        case "/watches": self = .watches
        case "/mail/send/accounts": self = .mailSend
        case "/payments": self = .payments
        case "/accounts": self = .accounts
        case "/models": self = .models
        case "/mcp/tokens": self = .mcpServer
        case "/animal-translation": self = .animalTranslation
        case "/goals", "/activity": self = .goals
        case "/health": self = .appleHealth
        case "/health-profile": self = .healthProfile
        case "/projects": self = .projects
        case "/sessions/remote": self = .sessionsRemote
        case "/sessions/usage": self = .sessionsUsage
        case "/sessions/computers": self = .computersStatus
        case "/automations": self = .automations
        case "/usage/summary": self = .usageAnalytics
        case "/banking": self = .banking
        case "/qonto": self = .qonto
        default: return nil
        }
    }
}
