import HubAPI
import HubCore
import HubDesign
import HubStore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The foot of a session's transcript when its computer can be talked to (DESIGN §6.7): the
/// prompts it waits on, what the run does live, the messages sent from the app and where each
/// stands, and the composer (images and "send now" where the hub and the runner take them; a `!`
/// mode for a shell command where the hub runs them, sent only after a confirmation).
/// Read again every few seconds while shown, the live activity by a long poll; a prompt nobody
/// looks at also comes as a push.
struct SessionRemotePanel: View {
    let session: SessionSummary
    /// Reads the transcript's new messages: a reply arrives through the uploader.
    let refreshTranscript: @MainActor () async -> Void
    /// The user sent something: the transcript goes to its end, where the run shows.
    var onSend: @MainActor () -> Void = {}

    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(HubCapabilities.self) private var capabilities
    @Environment(Router.self) private var router
    @Environment(ToastCenter.self) private var toasts
    @Environment(SessionMentionsStore.self) private var mentions
    @Environment(SessionRewindStore.self) private var rewinds
    #if os(iOS)
        @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif
    @State private var draft = ""
    @State private var draftLoaded = false
    @State private var mode = "default"
    /// The hub's starting mode (`auto` on a hub that offers it) is applied once, never over a pick.
    @State private var modeApplied = false
    @State private var draftKey = UUID().uuidString.lowercased()
    @State private var problem: String?
    @State private var images: [ChatStore.Attachment] = []
    @State private var showsLibrary = false
    @State private var libraryItems: [PhotosPickerItem] = []
    @State private var showsFiles = false
    /// The images marked up, by attachment: the image as picked and its marks. The attachment
    /// itself then holds the flattened image.
    @State private var markups: [UUID: ImageMarkup] = [:]
    @State private var markupTarget: MarkupTarget?
    @FocusState private var composerFocused: Bool
    /// The `!` mode: what is typed is a shell command, kept apart from the message's draft and
    /// never saved on the device.
    @State private var shellMode = false
    @State private var shellCommand = ""
    @State private var shellTimeout = RemoteShell.defaultTimeout
    /// One key per command as typed: a send whose answer was lost and is run again runs once.
    @State private var shellKey = UUID().uuidString.lowercased()
    @State private var confirmsShell = false
    @State private var sendingShell = false
    /// Why the `!` mode is not offered on this computer, shown once asked for.
    @State private var showsShellOff = false
    @FocusState private var shellFocused: Bool
    @State private var editsQuick = false
    /// What the user picked for the next message; `nil` keeps what the session's last message ran
    /// with, `""` is the agent's default.
    @State private var modelPick: String?
    @State private var effortPick: String?
    /// An ACP agent's own mode for the next message; `nil` keeps what the last one used, except a mode
    /// that approves everything by itself: that one is chosen and confirmed again for each message.
    @State private var agentModePick = AgentModePick.none
    /// The confirmation of a mode that approves everything by itself is a value bound to one message
    /// (`SkipApproval`), never a flag: `pendingApproval` while the dialog asks, `skipApproval` once the
    /// user said yes, both dropped on a cancel, a change of session or of the draft, and after the send.
    @State private var confirmsSkip = false
    @State private var pendingApproval: SkipApproval?
    @State private var skipApproval: SkipApproval?
    @State private var showsCompact = false
    /// The user agreed, on this device, that a message closes the terminal its session is open in at
    /// the end of the turn there.
    @AppStorage("sessions.takeOver.agreed") private var agreesToTakeOver = false
    @State private var confirmsEnd = false
    @State private var confirmsNow = false
    /// The composer's aids (#570): dictation, and the last messages sent from this device.
    @State private var dictation = Dictation()
    @State private var recalled: [String] = []
    /// The `@` and `/` menus (#570): where the caret is, the row the keys are on, and the menu the
    /// user closed with Escape (it stays closed for that word).
    @State private var selection: TextSelection?
    @State private var menuActive = 0
    @State private var dismissedMenu: DismissedMenu?
    @Environment(SessionAidsStore.self) private var aids
    @Environment(SessionFilesStore.self) private var fileTrees

    private struct DismissedMenu: Equatable {
        var kind: ComposerMenus.Kind
        var start: Int
    }

    private struct ImageMarkup {
        var original: Data
        var originalType: String
        var marks: [MarkupMark]
    }

    private struct MarkupTarget: Identifiable {
        let id: UUID
    }

    /// What was typed is kept on the device this long after the last key.
    static let draftSavedAfter: Duration = .milliseconds(800)

    private struct DraftKey: Hashable {
        var session: String
        var text: String
    }

    static let pollEvery: Duration = .seconds(4)
    /// A finished message stays under the transcript this long, so its outcome is seen.
    static let finishedShownFor: TimeInterval = 15 * 60

    private var machine: RemoteMachine? { remote.machine(session.machine) }
    private var prompts: [RemotePrompt] { remote.pending(for: session.id) }

    /// The messages waiting in the outbox: shown with their own actions, not as messages sent.
    private var queuedMessages: [QueuedSessionMessage] { remote.queued(for: session.id) }

    private var shownCommands: [RemoteCommand] {
        let now = HubClock.now
        let waiting = Set(waitingMessages.map(\.id))
        let all = remote.commands(for: session.id).filter { !remote.isQueued(shownID: $0.id) && !waiting.contains($0.id) }
        let active = all.filter(\.state.isActive)
        let lastFinished = all.first { !$0.state.isActive }
            .flatMap { command -> RemoteCommand? in
                guard let at = command.finishedAt ?? command.createdAt, now.timeIntervalSince(at) < Self.finishedShownFor else { return nil }
                return command
            }
        // A failed message that holds its queue stays until Retry or Discard, however old.
        let paused = all.filter { $0.paused && $0.id != lastFinished?.id }
        return active + paused + (lastFinished.map { [$0] } ?? [])
    }

    /// The messages the computer has not taken yet, in the order it will: one short row each.
    private var waitingMessages: [RemoteCommand] {
        capabilities.controlsSessionQueue ? RemoteCommand.waiting(in: remote.commands(for: session.id)) : []
    }

    /// Shown when the computer can take a message, when something waits, or when the user turned
    /// this computer on and something is missing on its side.
    var isVisible: Bool {
        remote.isAvailable
            && (remote.canDrive(session) || hasUpper || machine?.enabled == true)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Keeps the poll alive while nothing shows yet (the overview not read).
            Color.clear.frame(height: 0)
            if isVisible {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    // What waits and runs scrolls past a height, so the transcript keeps its room;
                    // under it, it takes its own height and no more.
                    if hasUpper {
                        CappedHeight(limit: upperMaxHeight) {
                            ScrollView {
                                upper.padding(.top, Spacing.s)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                        }
                    }
                    if remote.canDrive(session) {
                        if let machine, !machine.online {
                            Text(
                                shellMode
                                    ? SessionsRemoteCopy.string("sessions.remote.shell.offline \(machine.machine)")
                                    : SessionsRemoteCopy.string("sessions.remote.composer.offline \(remote.overview?.queueHours.default ?? 48)")
                            )
                            .font(.hub.footnote)
                            .foregroundStyle(Color.hub.rowSecondary)
                        }
                        if shellMode {
                            shellComposer
                        } else {
                            composer
                        }
                        if showsShellOff, !shellMode, let machine, !machine.runsShell {
                            Text(SessionsRemoteCopy.markdown(SessionsRemoteCopy.shellOff(machine)))
                                .font(.hub.footnote)
                                .foregroundStyle(Color.hub.rowSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("SessionShellOff")
                        }
                    } else if let machine {
                        blockedLine(machine)
                    }
                    if let problem {
                        Text(SessionsRemoteCopy.markdown(problem))
                            .font(.hub.footnote)
                            .foregroundStyle(Color.hub.statusAttentionText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.bottom, Spacing.s)
                .padding(.top, hasUpper ? 0 : Spacing.s)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
                .background(.bar)
                .overlay(alignment: .top) { Divider() }
            }
        }
        .task(id: session.id) { await poll() }
        .task(id: session.id) { await remote.followActivity(session: session.id, onTurnEnd: refreshTranscript) }
        .task { await remote.followQueue() }
        .task(id: shellMode) {
            if shellMode, quickRepo != nil { await remote.refreshQuickCommands() }
        }
        .task(id: session.id) {
            draftLoaded = false
            if draft.isEmpty, let saved = await remote.draft(for: session.id) { draft = saved }
            draftLoaded = true
            applyMentions()
            applyRewound()
        }
        // The message a rewind gave back (§8.25) goes before what was already typed.
        .onChange(of: rewinds.draft(for: session.id)) { _, text in
            if text != nil { applyRewound() }
        }
        // Files picked with "Mentionner dans le message" in the session's Files view (§8.21).
        .onChange(of: mentions.paths(for: session.id)) { _, paths in
            if !paths.isEmpty { applyMentions() }
        }
        .task(id: session.id) { recalled = await remote.promptHistory(for: session.id) }
        .onAppear {
            dictation.onSpoken = { spoken in draft = ComposerAids.withSpoken(draft, spoken: spoken) }
        }
        .onDisappear { dictation.cancel() }
        .onChange(of: dictation.problem) { _, found in
            guard let found else { return }
            problem = SessionsRemoteCopy.dictation(found)
        }
        // "Citer dans le message" in the transcript puts the quote here, after what is typed.
        .onChange(of: remote.quotes[session.id]) { _, text in
            guard text != nil, let quote = remote.takeQuote(for: session.id) else { return }
            if shellMode { leaveShell() }
            draft = ComposerAids.withQuote(draft, selected: quote)
            composerFocused = true
        }
        .task(id: DraftKey(session: session.id, text: draft)) {
            guard draftLoaded else { return }
            try? await Task.sleep(for: Self.draftSavedAfter)
            guard !Task.isCancelled else { return }
            await remote.saveDraft(draft, for: session.id)
        }
        .photosPicker(
            isPresented: $showsLibrary, selection: $libraryItems, maxSelectionCount: max(1, RemoteImage.maxCount - images.count),
            matching: .images, preferredItemEncoding: .compatible)
        .onChange(of: libraryItems) { _, items in
            guard !items.isEmpty else { return }
            libraryItems = []
            Task { await addPhotos(items) }
        }
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { await addFiles(urls) } }
        }
        .sheet(item: $markupTarget) { target in
            if let image = images.first(where: { $0.id == target.id }) {
                ScreenshotMarkupSheet(
                    original: markups[target.id]?.original ?? image.data, initial: markups[target.id]?.marks ?? [],
                    onCancel: { markupTarget = nil },
                    onDone: { data, marks in applyMarkup(to: target.id, flattened: data, marks: marks) })
            }
        }
        // "!" typed as the first character of an empty composer enters the `!` mode; the "!" is
        // not part of the command. Only a single typed character does: a pasted or restored
        // text stays a message.
        .onChange(of: draft) { old, new in
            guard old.isEmpty, new == "!", offersShell else { return }
            if machine?.runsShell == true {
                draft = ""
                enterShell()
            } else {
                showsShellOff = true
            }
        }
        .onChange(of: shellAvailable) { _, available in
            if !available, shellMode { leaveShell() }
        }
        .onChange(of: shellCommand) { _, _ in shellKey = UUID().uuidString.lowercased() }
        .onChange(of: shellTimeout) { _, _ in shellKey = UUID().uuidString.lowercased() }
        .onChange(of: session.id) { _, _ in
            shellMode = false
            shellCommand = ""
            showsShellOff = false
            modelPick = nil
            effortPick = nil
            agentModePick = .none
            dropSkipApproval()
            showsCompact = false
        }
        .onChange(of: draft) { _, _ in dropSkipApproval() }
        // A take-over dialog that closes without sending (a cancel) takes the confirmation with it: a
        // send consumes it first, so whatever is left a moment later is dropped.
        .onChange(of: confirmsEnd) { _, open in if !open { Task { @MainActor in dropSkipApproval() } } }
        .onChange(of: confirmsNow) { _, open in if !open { Task { @MainActor in dropSkipApproval() } } }
        .confirmationDialog(
            SessionsRemoteCopy.string("sessions.remote.composer.skip_title"), isPresented: $confirmsSkip,
            titleVisibility: .visible
        ) {
            Button(SessionsRemoteCopy.string("sessions.remote.composer.skip_send"), role: .destructive) {
                skipApproval = pendingApproval
                pendingApproval = nil
                sendDraft()
            }
            Button(SessionsRemoteCopy.string("sessions.remote.composer.skip_cancel"), role: .cancel) {
                dropSkipApproval()
            }
        } message: {
            Text(SessionsRemoteCopy.string("sessions.remote.composer.skip_confirm"))
        }
        .takeOverConfirmation(now: false, machine: session.machine, isPresented: $confirmsEnd) {
            agreesToTakeOver = true
            sendDraft(confirmed: true)
        }
        .takeOverConfirmation(now: true, machine: session.machine, isPresented: $confirmsNow) {
            sendDraft(now: true, confirmed: true)
        }
        .sheet(isPresented: $confirmsShell) {
            ShellCommandSheet(
                command: trimmedShell, machine: session.machine, folder: folderLine, timeoutSeconds: shellTimeout,
                run: runShell)
        }
        .sheet(isPresented: $editsQuick) {
            if let repo = quickRepo {
                QuickCommandsSheet(repo: repo, commands: remote.quickCommands(for: repo), limits: remote.quickCommands.limits)
            }
        }
    }

    // MARK: Parts

    /// What waits and runs stops there and scrolls, so the transcript keeps the larger part. A
    /// prompt gets the room of its answer buttons, except while the keyboard takes that room.
    #if os(macOS)
        private var upperMaxHeight: CGFloat { prompts.isEmpty ? 160 : 300 }
    #else
        private var upperMaxHeight: CGFloat {
            if verticalSizeClass == .compact { return 120 }
            return prompts.isEmpty || composerFocused ? 220 : 320
        }
    #endif

    private var hasUpper: Bool {
        !prompts.isEmpty || !waitingMessages.isEmpty || !shownCommands.isEmpty || !queuedMessages.isEmpty
    }

    /// The prompt waiting, the messages sent.
    private var upper: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            // The oldest first: it expires first. The others follow once it is answered.
            if let first = prompts.first {
                RemotePromptCard(prompt: first)
                    .id(first.id)
                if prompts.count > 1 {
                    Text(SessionsRemoteCopy.string("sessions.remote.prompt.more \(prompts.count - 1)"))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
            }
            ForEach(queuedMessages) { queuedRow($0) }
            if sendableCount > 1 {
                Button {
                    sendAll()
                } label: {
                    Label(SessionsRemoteCopy.string("sessions.remote.queued.send_all \(sendableCount)"), systemImage: "paperplane")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("SessionQueuedSendAll")
            }
            ForEach(shownCommands) { commandRow($0) }
            ForEach(waitingMessages) { command in
                SessionWaitingRow(command: command, waiting: waitingMessages, sessionID: session.id, takesOver: takesOver) { cancel(command) }
            }
            if capabilities.controlsSessionQueue {
                SessionContinueButton(commands: remote.commands(for: session.id), sessionID: session.id)
            }
        }
    }

    /// The queued messages the hub did not refuse: what "Tout envoyer" sends.
    private var sendableCount: Int { queuedMessages.filter { !$0.isFailed }.count }

    private func queuedRow(_ message: QueuedSessionMessage) -> some View {
        HStack(spacing: Spacing.s) {
            StatusGlyph(message.isFailed ? .attention : .waiting)
            SessionWaitingLine(
                text: message.send.text, images: message.send.attachments?.count ?? 0,
                state: SessionsRemoteCopy.string(message.isFailed ? "sessions.remote.queued.refused" : "sessions.remote.queued.waiting"))
            SessionWaitingMenu {
                Button(SessionsRemoteCopy.string("sessions.remote.queued.edit"), systemImage: "pencil") { edit(message) }
                Button(SessionsRemoteCopy.string("sessions.remote.command.cancel"), systemImage: "xmark", role: .destructive) {
                    drop(message)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("SessionQueuedMessage")
    }

    private func sendAll() {
        Task {
            let emptied = await remote.sendQueuedNow(session: session.id)
            if !emptied { toasts.show(ToastItem(SessionsRemoteCopy.string("sessions.remote.queued.still_offline"), symbol: "wifi.slash", duration: 3)) }
        }
    }

    /// The paths waiting from the Files view go into the message as inline code; nothing is sent.
    private func applyMentions() {
        guard draftLoaded else { return }
        let paths = mentions.take(session: session.id)
        guard !paths.isEmpty else { return }
        draft = SessionMention.apply(paths, to: draft)
    }

    /// A rewound message comes back into the box, before what is typed there; nothing is sent.
    private func applyRewound() {
        guard draftLoaded, let text = rewinds.takeDraft(for: session.id) else { return }
        draft = draft.isEmpty ? text : text + "\n\n" + draft
        composerFocused = true
    }

    private func drop(_ message: QueuedSessionMessage) {
        Task { await remote.dropQueued(message) }
    }

    /// The message goes back to the composer, text, mode and images, to be changed and sent again;
    /// what is already typed there stays under it.
    private func edit(_ message: QueuedSessionMessage) {
        Task {
            let send = await remote.takeBack(message)
            draft = draft.isEmpty ? send.text : send.text + "\n\n" + draft
            mode = send.permissionMode ?? "default"
            modeApplied = true
            let restored = (send.attachments ?? []).enumerated().compactMap { index, image -> ChatStore.Attachment? in
                guard let data = Data(base64Encoded: image.data) else { return nil }
                return ChatStore.Attachment(name: "image-\(index + 1)", mimetype: image.mediaType, data: data)
            }
            images = Array((images + restored).prefix(RemoteImage.maxCount))
            composerFocused = true
        }
    }

    private var feed: RemoteActivityFeed { remote.activity(for: session.id) }

    /// The transcript shows what the run does at its end (`TranscriptLiveTail`).
    private var showsLive: Bool { feed.active && !feed.isEmpty }

    /// The session's agent, Claude Code on a hub that names none or lacks `sessions_agents`.
    private var agent: String { capabilities.drivesOtherAgents ? session.codingAgent : MachineAgent.claude }

    /// What the agent takes from the app on this computer, as its runner reports it.
    private var agentSupports: AgentSupports { machine?.supports(agent) ?? (agent == MachineAgent.claude ? .everything : .nothing) }

    private var takesImages: Bool { remote.takesImagesAndSendNow(session) && agentSupports.images }

    /// "Send now" interrupts the turn under way: only while one runs.
    private var offersSendNow: Bool {
        isInTerminal || remote.takesImagesAndSendNow(session) && agentSupports.sendNow && remote.isRunning(session.id)
    }

    private var takesOver: Bool { capabilities.takesSessionsOver && agentSupports.takeOver }

    /// Open in a terminal now: a message closes it there, which the user agrees to first.
    private var isInTerminal: Bool {
        takesOver
            && RemoteCommand.openInTerminal(session.open, commands: remote.commands(for: session.id), now: HubClock.now)
    }

    /// What a Codex or an ACP agent's session cannot do from here, said once above the composer.
    private var agentNotes: [String] {
        if MachineAgent.isACP(agent) { return [SessionsRemoteCopy.string("sessions.remote.agent.acp.limits")] }
        guard agent == MachineAgent.codex else { return [] }
        var notes = [SessionsRemoteCopy.string("sessions.remote.agent.codex.limits")]
        if !agentSupports.prompts { notes.append(SessionsRemoteCopy.string("sessions.remote.agent.codex.no_prompts")) }
        return notes
    }

    // MARK: Model, effort and context

    /// The newest message the hub knows (not one only shown here yet): what the session runs with.
    private var lastRun: RemoteCommand? {
        remote.commands(for: session.id).first { !$0.isShell && !$0.isShownOnly }
    }

    private var models: [String] { machine?.models(for: agent) ?? [] }
    private var efforts: [String] { machine?.efforts(for: agent) ?? [] }
    private var shownModel: String { modelPick ?? lastRun?.model ?? "" }
    private var shownEffort: String { effortPick ?? lastRun?.effort ?? "" }

    /// The agent's own modes that go with the permission mode picked; the hub refuses the rest.
    private var agentModes: [AgentMode] { machine?.agentModes(for: agent, permission: mode) ?? [] }
    /// Where the picker starts: the last message's mode, never one that approves everything by itself.
    private var rememberedAgentMode: String {
        let last = lastRun?.agentMode ?? ""
        return agentModes.contains { $0.id == last && !$0.skipsEverything } ? last : ""
    }
    /// What the picker shows: the pick, else the mode the last message kept. Showing it sends nothing.
    private var shownAgentMode: AgentMode? {
        switch agentModePick {
        case .none: agentModes.first { $0.id == rememberedAgentMode }
        case .standard: nil
        case .mode(let id): agentModes.first { $0.id == id }
        }
    }
    private var skipping: Bool { shownAgentMode?.skipsEverything == true }

    private func dropSkipApproval() {
        skipApproval = nil
        pendingApproval = nil
    }

    private var modelChoice: RemoteChoice { RemoteChoice(picked: shownModel, changed: shownModel != (lastRun?.model ?? "")) }
    private var effortChoice: RemoteChoice { RemoteChoice(picked: shownEffort, changed: shownEffort != (lastRun?.effort ?? "")) }

    private var context: ContextFill? { session.usage?.context }
    private var offersCompact: Bool { agentSupports.compact && remote.canDrive(session) }

    private func choiceMenu(
        title: String, symbol: String, options: [String], selection: Binding<String>, identifier: String
    ) -> some View {
        let shown = selection.wrappedValue.isEmpty ? SessionsRemoteCopy.string("sessions.remote.composer.default") : selection.wrappedValue
        return Menu {
            Picker(title, selection: selection) {
                Text(SessionsRemoteCopy.string("sessions.remote.composer.default")).tag("")
                ForEach(options, id: \.self) { Text(verbatim: $0).tag($0) }
            }
        } label: {
            Label(shown, systemImage: symbol)
                .labelStyle(.iconOnly)
                .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
        }
        .menuIndicator(.hidden)
        .buttonStyle(.borderless)
        .fixedSize()
        .accessibilityLabel(title)
        .accessibilityValue(shown)
        .help("\(title): \(shown)")
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private var modelEffortMenus: some View {
        if !models.isEmpty {
            choiceMenu(
                title: SessionsRemoteCopy.string("sessions.remote.composer.model"), symbol: "cpu", options: models,
                selection: Binding(get: { shownModel }, set: { modelPick = $0 }), identifier: "SessionComposerModel")
        }
        if !efforts.isEmpty {
            choiceMenu(
                title: SessionsRemoteCopy.string("sessions.remote.composer.effort"), symbol: "brain", options: efforts,
                selection: Binding(get: { shownEffort }, set: { effortPick = $0 }), identifier: "SessionComposerEffort")
        }
        if !agentModes.isEmpty {
            let title = SessionsRemoteCopy.string("sessions.remote.composer.agent_mode")
            let shown = shownAgentMode.map(SessionsRemoteCopy.agentModeLabel)
                ?? SessionsRemoteCopy.string("sessions.remote.composer.agent_mode.default")
            Menu {
                Picker(
                    title,
                    selection: Binding(
                        get: { shownAgentMode?.id ?? "" },
                        set: { agentModePick = $0.isEmpty ? .standard : .mode($0) })
                ) {
                    Text(SessionsRemoteCopy.string("sessions.remote.composer.agent_mode.default")).tag("")
                    ForEach(agentModes) { Text(verbatim: SessionsRemoteCopy.agentModeLabel($0)).tag($0.id) }
                }
            } label: {
                Label(shown, systemImage: skipping ? "exclamationmark.shield" : "slider.horizontal.3")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.borderless)
            .fixedSize()
            .accessibilityLabel(title)
            .accessibilityValue(shown)
            .help("\(title): \(shown)")
            .accessibilityIdentifier("SessionComposerAgentMode")
        }
    }

    /// A small ring of how full the context window is, tinted from 80%; a tap offers Compact.
    @ViewBuilder
    private var contextGauge: some View {
        if let context {
            let tint = context.isWarning ? Color.hub.statusPending : Color.hub.tint
            let label = SessionsRemoteCopy.string("sessions.remote.composer.context \("\(context.percent)%")")
            Button {
                if offersCompact { showsCompact.toggle() }
            } label: {
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: Double(context.percent) / 100)
                        .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 18, height: 18)
                .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
                .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .disabled(!offersCompact)
            #if os(iOS)
            .confirmationDialog(label, isPresented: $showsCompact, titleVisibility: .visible) {
                Button(SessionsRemoteCopy.string("sessions.remote.composer.compact")) { compact() }
                Button(CommonCopy.cancel, role: .cancel) {}
            } message: {
                Text(SessionsRemoteCopy.string("sessions.remote.composer.compact.hint"))
            }
            #endif
            .accessibilityLabel(label)
            .help(label)
            .accessibilityIdentifier("SessionContextGauge")
            #if os(iOS)
                // No room in a phone's row for a capsule the tap would squeeze: the tap asks instead.
                let inline = context.isWarning
            #else
                let inline = context.isWarning || showsCompact
            #endif
            if offersCompact, inline {
                Button(SessionsRemoteCopy.string("sessions.remote.composer.compact")) { compact() }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .fixedSize()
                    .accessibilityHint(SessionsRemoteCopy.string("sessions.remote.composer.compact.hint"))
                    .help(SessionsRemoteCopy.string("sessions.remote.composer.compact.hint"))
                    .accessibilityIdentifier("SessionComposerCompact")
            }
        }
    }

    /// `/compact` through the normal send path: shown at once, queued offline, refused with why.
    private func compact() {
        showsCompact = false
        problem = nil
        let message = RemoteSend(sessionID: session.id, text: "/compact", permissionMode: mode == "default" ? nil : mode)
        let key = UUID().uuidString.lowercased()
        Task {
            let outcome = await remote.send(message, key: key, machine: session.machine, label: SessionsRemoteCopy.messageLabel("/compact"))
            switch outcome {
            case .sent:
                await remote.refresh(session: session.id)
            case .queued:
                toasts.show(ToastItem(CommonCopy.pendingSend, symbol: "arrow.triangle.2.circlepath", duration: 3))
            case .rolledBack(let error):
                guard error != .cancelled else { return }
                problem = SessionsRemoteCopy.message(for: error)
                if error.sessionRemoteRefusal != nil { await remote.refreshOverview() }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(agentNotes, id: \.self) { note in
                Text(note)
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !images.isEmpty {
                AttachmentStrip(
                    attachments: images, removable: true,
                    remove: { id in
                        images.removeAll { $0.id == id }
                        markups[id] = nil
                    },
                    annotate: { id in markupTarget = MarkupTarget(id: id) },
                    annotated: Set(markups.keys))
            }
            composerRow
        }
    }

    /// "Envoyer maintenant", in the composer's toolbar beside Send, only while a turn runs and
    /// something is typed: never a large dimmed button under an empty field.
    @ViewBuilder
    private var sendNowButton: some View {
        if offersSendNow, canSend {
            Button {
                sendDraft(now: true)
            } label: {
                Label(SessionsRemoteCopy.string("sessions.remote.composer.send_now"), systemImage: "bolt.fill")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
            }
            .buttonStyle(.borderless)
            .help(SessionsRemoteCopy.string("sessions.remote.composer.send_now.footer"))
            .accessibilityHint(Text(SessionsRemoteCopy.string("sessions.remote.composer.send_now.footer")))
            .accessibilityIdentifier("SessionComposerSendNow")
            .transition(.opacity)
        }
    }

    private var attachMenu: some View {
        Menu {
            Button(SessionsRemoteCopy.string("sessions.remote.composer.attach.photos"), systemImage: "photo.on.rectangle") {
                showsLibrary = true
            }
            Button(SessionsRemoteCopy.string("sessions.remote.composer.attach.files"), systemImage: "folder") {
                showsFiles = true
            }
        } label: {
            Label(SessionsRemoteCopy.string("sessions.remote.composer.attach"), systemImage: "paperclip")
                .labelStyle(.iconOnly)
                .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
        }
        .menuIndicator(.hidden)
        .buttonStyle(.borderless)
        .fixedSize()
        .disabled(images.count >= RemoteImage.maxCount)
        .help(SessionsRemoteCopy.string("sessions.remote.composer.attach"))
        .accessibilityIdentifier("SessionComposerAttach")
    }

    private func sendNowByKey() { sendDraft(now: true) }

    // MARK: Aids: dictation and the last messages (#570)

    /// The microphone, where the Speech framework takes the app's language: a tap starts and stops
    /// the dictation, a long press lists the last messages sent from this device to the session.
    /// Without dictation, the list alone, once there is one.
    @ViewBuilder
    private var aidsMenu: some View {
        if dictation.isSupported {
            Menu {
                recalledItems
            } label: {
                Label(
                    SessionsRemoteCopy.string(
                        dictation.isListening ? "sessions.remote.composer.dictate.stop" : "sessions.remote.composer.dictate"),
                    systemImage: dictation.isListening ? "mic.fill" : "mic"
                )
                .labelStyle(.iconOnly)
                .foregroundStyle(dictation.isListening ? Color.hub.tint : Color.secondary)
                .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
            } primaryAction: {
                Task { await dictation.toggle() }
            }
            .menuIndicator(.hidden)
            .buttonStyle(.borderless)
            .fixedSize()
            .help(SessionsRemoteCopy.string("sessions.remote.composer.dictate.help"))
            .accessibilityIdentifier("SessionComposerDictate")
        } else if !recalled.isEmpty {
            Menu {
                recalledItems
            } label: {
                Label(SessionsRemoteCopy.string("sessions.remote.composer.history"), systemImage: "clock.arrow.circlepath")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.borderless)
            .fixedSize()
            .help(SessionsRemoteCopy.string("sessions.remote.composer.history.help"))
            .accessibilityIdentifier("SessionComposerHistory")
        }
    }

    @ViewBuilder
    private var recalledItems: some View {
        Section(SessionsRemoteCopy.string("sessions.remote.composer.history")) {
            if recalled.isEmpty {
                Text(SessionsRemoteCopy.string("sessions.remote.composer.history.empty"))
            } else {
                ForEach(recalled, id: \.self) { prompt in
                    Button(Self.preview(of: prompt)) { recall(prompt) }
                }
            }
        }
    }

    /// The first line of a recalled message, short enough for a menu.
    static func preview(of prompt: String) -> String {
        let line = prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? prompt
        return line.count > 80 ? String(line.prefix(80)) + "…" : line
    }

    /// A message to send again: in an empty box it is the box; after what is typed it comes below,
    /// so nothing typed is lost.
    private func recall(_ prompt: String) {
        draft = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? prompt : draft + "\n\n" + prompt
        composerFocused = true
    }

    private var composerRow: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            menuView
            composerFieldContainer
        }
        .task(id: menuLoadKey) { await loadMenuData() }
        .task(id: menuNarrowKey) { await narrowFiles() }
        .onChange(of: menuSignature) { _, _ in menuActive = 0 }
        .onChange(of: rawMenuTrigger) { _, trigger in
            if let dismissedMenu, trigger?.kind != dismissedMenu.kind || trigger?.start != dismissedMenu.start { self.dismissedMenu = nil }
        }
        .onChange(of: menuOptionCount) { _, count in
            guard count > 0 else { return }
            AccessibilityNotification.Announcement(SessionAidsCopy.string("menu.results \(count)")).post()
        }
    }

    private var composerFieldContainer: some View {
        composerContainer {
            TextField(SessionsRemoteCopy.string("sessions.remote.composer.placeholder"), text: $draft, selection: $selection, axis: .vertical)
                .font(.hub.body)
                .lineLimit(1...8)
                .textFieldStyle(.plain)
                .focused($composerFocused)
                .onSubmit {
                    // With a menu open, Return picks its row instead of sending.
                    if !pickMenu() { sendDraft() }
                }
                .onKeyPress(.downArrow) { moveMenu(1) }
                .onKeyPress(.upArrow) { moveMenu(-1) }
                .onKeyPress(.escape) { closeMenu() }
                .onKeyPress(keys: [.return], phases: .down) { press in
                    press.modifiers.isEmpty && pickMenu() ? .handled : .ignored
                }
                .onSessionShortcut(.composer) { composerFocused = true }
                .focusedSceneValue(\.sessionSendNow, offersSendNow ? sendNowByKey : nil)
                .accessibilityIdentifier("SessionComposer")
        } toolbar: {
            Menu {
                Picker(SessionsRemoteCopy.string("sessions.remote.composer.mode"), selection: $mode) {
                    ForEach(remote.overview?.permissionModes ?? RemoteOverview.knownModes, id: \.self) { mode in
                        Text(SessionsRemoteCopy.mode(mode)).tag(mode)
                    }
                }
            } label: {
                Label(SessionsRemoteCopy.mode(mode), systemImage: mode == "plan" ? "list.bullet.clipboard" : "slider.horizontal.3")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.borderless)
            .fixedSize()
            .accessibilityLabel(SessionsRemoteCopy.string("sessions.remote.composer.mode"))
            .accessibilityValue(SessionsRemoteCopy.mode(mode))
            .help(SessionsRemoteCopy.mode(mode))

            modelEffortMenus
            if takesImages { attachMenu }
            aidsMenu
            if capabilities.keepsSavedPrompts {
                SavedPromptsMenu(repo: savedPromptsRepo, draft: draft, insert: insertSaved)
            }
            if offersShell { shellToggle }
            contextGauge
        } trailing: {
            sendNowButton

            Button {
                sendDraft()
            } label: {
                Label(SessionsRemoteCopy.string("sessions.remote.composer.send"), systemImage: "arrow.up.circle.fill")
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
            }
            .buttonStyle(.plain)
            .foregroundStyle(canSend ? Color.hub.tint : .secondary)
            .disabled(!canSend)
            .keyboardShortcut(.return, modifiers: .command)
        }
    }

    /// The field on its own line at full width, the controls on a toolbar under it, in one rounded
    /// container like the chat composer's.
    private func composerContainer<Field: View, Toolbar: View, Trailing: View>(
        @ViewBuilder field: () -> Field, @ViewBuilder toolbar: () -> Toolbar, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Spacing.xs) {
                field()
                    .padding(.top, Spacing.s + 2)
                    .padding(.bottom, Spacing.xs)
                #if os(iOS)
                    if composerFocused || shellFocused { hideKeyboardButton }
                #endif
            }
            .padding(.leading, Spacing.m)
            .padding(.trailing, Spacing.xs)
            HStack(spacing: Spacing.xs) {
                #if os(iOS)
                    // A phone is narrower than every tool together: they scroll, Send stays in place.
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Spacing.xs, content: toolbar)
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                #else
                    HStack(spacing: Spacing.xs, content: toolbar)
                    Spacer(minLength: Spacing.s)
                #endif
                trailing()
            }
            .padding(.horizontal, Spacing.xs)
        }
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    #if os(iOS)
        /// Beside the field while the keyboard is up: Return writes a new line here, so nothing else
        /// on a phone would put the keyboard away without sending.
        private var hideKeyboardButton: some View {
            Button {
                composerFocused = false
                shellFocused = false
            } label: {
                Label(SessionQueueCopy.string("composer.hide_keyboard"), systemImage: "keyboard.chevron.compact.down")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .frame(width: HubSize.touchTarget, height: HubSize.touchTarget)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .padding(.bottom, -Spacing.s)
            .accessibilityIdentifier("SessionHideKeyboard")
        }
    #endif

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: The @ and / menus (#570, hub-api.md §8.26)

    /// What an open menu shows and what each row writes.
    private struct MenuState {
        var trigger: ComposerMenus.Trigger
        var rows: [ComposerSuggestion]
        var inserts: [String]
        var notice: String?
        var title: String
    }

    /// The caret as a character offset; the end of the box before the field says where it is.
    private var caretOffset: Int {
        guard let selection, case .selection(let range) = selection.indices, range.isEmpty, range.upperBound <= draft.endIndex else {
            return draft.count
        }
        return draft.distance(from: draft.startIndex, to: range.upperBound)
    }

    private var commandSign: Character? {
        capabilities.readsSlashCommands ? ComposerMenus.commandSign(agent: agent) : nil
    }

    /// The word under the caret that could open a menu, whether or not the user closed it.
    private var rawMenuTrigger: ComposerMenus.Trigger? {
        guard !shellMode, composerFocused, remote.canDrive(session) else { return nil }
        return ComposerMenus.trigger(in: draft, caret: caretOffset, files: capabilities.readsSessionFiles, command: commandSign)
    }

    private var menuTrigger: ComposerMenus.Trigger? {
        guard let trigger = rawMenuTrigger else { return nil }
        if let dismissedMenu, dismissedMenu.kind == trigger.kind, dismissedMenu.start == trigger.start { return nil }
        return trigger
    }

    private var menu: MenuState? {
        guard let trigger = menuTrigger else { return nil }
        let rows: [ComposerSuggestion]
        let inserts: [String]
        var notice: String?
        let title: String
        switch trigger.kind {
        case .file:
            title = SessionAidsCopy.string("menu.files.label")
            let tree = fileTrees.tree(session.id)
            var paths = tree.value?.files.map(\.path) ?? []
            if tree.value?.truncated == true, let more = fileTrees.searchResult(session.id).value {
                let known = Set(paths)
                paths += more.files.map(\.path).filter { !known.contains($0) }
            }
            let hits = ComposerMenus.search(files: paths, folders: ComposerMenus.folders(of: paths), query: trigger.query)
                .compactMap { hit in ComposerMenus.insertion(agent: agent, hit: hit).map { (hit, $0) } }
            rows = hits.map { hit, _ in
                ComposerSuggestion(
                    id: hit.id, primary: hit.isFolder ? hit.path + "/" : hit.path, secondary: nil,
                    tag: hit.isFolder ? SessionAidsCopy.string("menu.folder") : nil)
            }
            inserts = hits.map(\.1)
            // Only a bare `@` explains what is wrong: `@alice` is probably not a file.
            if trigger.query.isEmpty {
                if let error = tree.error, tree.value == nil {
                    notice = SessionAidsCopy.filesNotice(error)
                } else if tree.value == nil {
                    notice = SessionAidsCopy.string("menu.files.loading")
                } else if rows.isEmpty {
                    notice = SessionAidsCopy.string("menu.files.empty")
                } else if tree.value?.truncated == true {
                    notice = SessionAidsCopy.string("menu.files.cut")
                }
            }

        case .command:
            title = agent == MachineAgent.codex ? SessionAidsCopy.string("menu.skills.label") : SessionAidsCopy.string("menu.commands.label")
            let loaded = aids.menu(session.id)
            let sign = loaded.value?.token?.first ?? commandSign ?? "/"
            let items = ComposerMenus.filter(loaded.value?.items ?? [], query: trigger.query)
            rows = items.map {
                ComposerSuggestion(
                    id: $0.id, primary: "\(sign)\($0.name)", secondary: SessionAidsCopy.description(of: $0),
                    tag: SessionAidsCopy.scope($0.scope))
            }
            inserts = items.map { ComposerMenus.insertion(sign: sign, item: $0) }
            if let error = loaded.error, loaded.value == nil {
                notice = SessionAidsCopy.commandsNotice(error)
            } else if loaded.value == nil {
                notice = SessionAidsCopy.string("menu.commands.loading")
            } else if trigger.query.isEmpty, rows.isEmpty {
                notice = SessionAidsCopy.string("menu.commands.empty")
            }
        }
        guard !rows.isEmpty || notice != nil else { return nil }
        return MenuState(trigger: trigger, rows: rows, inserts: inserts, notice: notice, title: title)
    }

    private var menuOptionCount: Int { menu?.rows.count ?? 0 }

    /// A change of word or of what was typed puts the keys back on the first row.
    private var menuSignature: String { "\(menuTrigger.map { "\($0.kind)" } ?? ""):\(menuTrigger?.query ?? "")" }

    @ViewBuilder
    private var menuView: some View {
        if let menu {
            ComposerSuggestionsView(
                title: menu.title, rows: menu.rows, active: min(menuActive, max(menu.rows.count - 1, 0)), notice: menu.notice
            ) { index in
                menuActive = index
                _ = pickMenu()
            }
            .transition(.opacity)
        }
    }

    /// What loads when a menu opens: the session's files or its commands, once per opening.
    private struct MenuLoadKey: Hashable {
        var session: String
        var kind: ComposerMenus.Kind?
    }

    private var menuLoadKey: MenuLoadKey { MenuLoadKey(session: session.id, kind: menuTrigger?.kind) }

    private func loadMenuData() async {
        switch menuLoadKey.kind {
        case .file:
            if let at = fileTrees.tree(session.id).fetchedAt, HubClock.now.timeIntervalSince(at) < 60 { return }
            await fileTrees.load(session: session.id)
        case .command:
            await aids.loadMenu(session: session.id)
        case nil:
            break
        }
    }

    /// A listing the hub cut is searched there too, for what the first part of it left out.
    private var menuNarrowKey: String {
        guard menuTrigger?.kind == .file, fileTrees.tree(session.id).value?.truncated == true else { return "" }
        return menuTrigger?.query ?? ""
    }

    private func narrowFiles() async {
        let query = menuNarrowKey
        guard !query.isEmpty else {
            fileTrees.clearSearch(session: session.id)
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        await fileTrees.search(session: session.id, text: query)
    }

    private func moveMenu(_ step: Int) -> KeyPress.Result {
        guard let menu, !menu.rows.isEmpty else { return .ignored }
        menuActive = (min(menuActive, menu.rows.count - 1) + step + menu.rows.count) % menu.rows.count
        return .handled
    }

    private func closeMenu() -> KeyPress.Result {
        guard let trigger = menuTrigger else { return .ignored }
        dismissedMenu = DismissedMenu(kind: trigger.kind, start: trigger.start)
        return .handled
    }

    /// Writes the active row into the box in place of the word that opened the menu. Nothing is sent.
    @discardableResult
    private func pickMenu() -> Bool {
        guard let menu, !menu.rows.isEmpty else { return false }
        let index = min(menuActive, menu.rows.count - 1)
        let next = ComposerMenus.replace(menu.trigger, in: draft, with: menu.inserts[index])
        draft = next.text
        selection = TextSelection(insertionPoint: draft.index(draft.startIndex, offsetBy: min(next.caret, draft.count)))
        menuActive = 0
        composerFocused = true
        return true
    }

    /// This session's repository, for its saved prompts.
    private var savedPromptsRepo: String? {
        let repo = session.repo?.trimmingCharacters(in: .whitespaces)
        return repo?.isEmpty == false ? repo : nil
    }

    /// A saved prompt goes into the box at the caret, on a line of its own. It is never sent.
    private func insertSaved(_ prompt: String) {
        let next = ComposerMenus.inserting(prompt, into: draft, caret: caretOffset)
        draft = next.text
        selection = TextSelection(insertionPoint: draft.index(draft.startIndex, offsetBy: min(next.caret, draft.count)))
        composerFocused = true
        toasts.show(ToastItem(SessionAidsCopy.string("saved.inserted"), symbol: "text.badge.star", duration: 2.5))
    }

    // MARK: Shell commands (hub-api.md §8.4)

    /// The hub runs shell commands and the session's computer can take one now.
    private var offersShell: Bool { capabilities.runsShellCommands && agentSupports.shell && remote.canDrive(session) }

    /// The `!` mode can be used: offered, and the computer turned shell commands on.
    private var shellAvailable: Bool { offersShell && machine?.runsShell == true }

    private var trimmedShell: String { shellCommand.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canRunShell: Bool { !sendingShell && RemoteShell.isSendable(trimmedShell) }

    /// `repo@worktree · branch`, as the session's header names its folder.
    private var folderLine: String? {
        let parts = [session.place, session.branch].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "!": enters the `!` mode, or says why it is off on this computer and how to turn it on.
    private var shellToggle: some View {
        let on = machine?.runsShell == true
        return Button {
            if on {
                enterShell()
            } else {
                showsShellOff.toggle()
            }
        } label: {
            Text(verbatim: "!")
                .font(.hub.ref(.title3, weight: .bold))
                .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(on ? HierarchicalShapeStyle.secondary : HierarchicalShapeStyle.tertiary)
        .fixedSize()
        .accessibilityLabel(SessionsRemoteCopy.string("sessions.remote.shell.toggle"))
        .accessibilityValue(on ? "" : (machine.map(SessionsRemoteCopy.shellOff) ?? ""))
        .accessibilityHint(on ? SessionsRemoteCopy.string("sessions.remote.shell.toggle.hint") : "")
        .help(on ? SessionsRemoteCopy.string("sessions.remote.shell.toggle.hint") : (machine.map(SessionsRemoteCopy.shellOff) ?? ""))
        .accessibilityIdentifier("SessionShellToggle")
    }

    /// The `!` mode: the command in a monospaced field, its time limit, and the way back to a
    /// message. No permission mode, images or "send now": a shell command is none of those.
    private var shellComposer: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Label(SessionsRemoteCopy.string("sessions.remote.shell.mode \(session.machine)"), systemImage: "terminal")
                    .font(.hub.kicker)
                    .foregroundStyle(Color.hub.tint)
            }
            if let repo = quickRepo { quickRow(repo) }
            composerContainer {
                TextField(SessionsRemoteCopy.string("sessions.remote.shell.placeholder"), text: $shellCommand, axis: .vertical)
                    .font(.hub.ref(.body).monospaced())
                    .lineLimit(1...8)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.asciiCapable)
                    #endif
                    .focused($shellFocused)
                    .onSubmit(askToRunShell)
                    .onKeyPress(.escape) {
                        leaveShell()
                        return .handled
                    }
                    .disabled(sendingShell)
                    .accessibilityLabel(SessionsRemoteCopy.string("sessions.remote.shell.toggle"))
                    .accessibilityIdentifier("SessionShellComposer")
            } toolbar: {
                timeoutMenu
                Button(action: leaveShell) {
                    Label(SessionsRemoteCopy.string("sessions.remote.shell.back"), systemImage: "arrow.uturn.backward")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .help(SessionsRemoteCopy.string("sessions.remote.shell.back"))
                .accessibilityIdentifier("SessionShellBack")
            } trailing: {
                Button(action: askToRunShell) {
                    ZStack {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                            .opacity(sendingShell ? 0 : 1)
                        if sendingShell { ProgressView().controlSize(.small) }
                    }
                    .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
                }
                .buttonStyle(.plain)
                .foregroundStyle(canRunShell ? Color.hub.tint : .secondary)
                .disabled(!canRunShell)
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityLabel(SessionsRemoteCopy.string("sessions.remote.shell.run"))
                .help(SessionsRemoteCopy.string("sessions.remote.shell.run"))
                .accessibilityIdentifier("SessionShellRun")
            }
            if trimmedShell.count > RemoteShell.maxLength {
                Text(SessionsRemoteCopy.string("sessions.remote.shell.too_long \(RemoteShell.maxLength)"))
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.statusAttentionText)
            }
        }
    }

    // MARK: Quick commands (hub-api.md §8.4)

    /// The repo whose saved commands the `!` mode offers: the hub keeps them and the session
    /// has a repo.
    private var quickRepo: String? {
        guard capabilities.keepsQuickCommands, let repo = session.repo?.trimmingCharacters(in: .whitespaces), !repo.isEmpty else {
            return nil
        }
        return repo
    }

    /// The repo's chips, then Edit; a command typed and not saved yet can be saved from here.
    /// A chip only fills the box and opens the same confirmation as a typed command.
    private func quickRow(_ repo: String) -> some View {
        let saved = remote.quickCommands(for: repo)
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.s) {
                if saved.isEmpty {
                    Text(SessionsRemoteCopy.string("sessions.remote.shell.quick.empty \(repo)"))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                } else {
                    ScrollView(.horizontal) {
                        HStack(spacing: Spacing.s) {
                            ForEach(saved) { quick in
                                quickChip(quick)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
                Button(CommonCopy.edit) { editsQuick = true }
                    .buttonStyle(.borderless)
                    .font(.hub.footnote)
                    .frame(minHeight: HubSize.touchTarget)
                    .disabled(sendingShell)
                    .accessibilityIdentifier("SessionQuickEdit")
            }
            if canSaveQuick(saved) {
                Button { saveCurrentAsQuick(repo, saved) } label: {
                    Label(SessionsRemoteCopy.string("sessions.remote.shell.quick.save"), systemImage: "plus.circle")
                }
                .buttonStyle(.borderless)
                .font(.hub.footnote)
                .accessibilityIdentifier("SessionQuickSave")
            }
        }
    }

    private func quickChip(_ quick: QuickCommand) -> some View {
        Button { runQuick(quick) } label: {
            Text(verbatim: quick.title)
                .font(.hub.ref(.footnote))
                .lineLimit(1)
                .padding(.horizontal, Spacing.xs)
                .frame(minHeight: HubSize.touchTarget)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .disabled(sendingShell)
        .accessibilityLabel(Text(verbatim: quick.title))
        .accessibilityValue(Text(verbatim: quick.command))
        .accessibilityHint(SessionsRemoteCopy.string("sessions.remote.shell.quick.hint"))
        .help(quick.command)
        .accessibilityIdentifier("SessionQuickChip")
    }

    /// One tap fills the box and opens the confirmation with that exact command: nothing runs
    /// before the confirmation's own Run.
    private func runQuick(_ quick: QuickCommand) {
        guard shellAvailable, !sendingShell else { return }
        shellCommand = quick.command
        askToRunShell()
    }

    private func canSaveQuick(_ saved: [QuickCommand]) -> Bool {
        let text = trimmedShell
        return RemoteShell.isSendable(text) && !sendingShell
            && !saved.contains { $0.command.trimmingCharacters(in: .whitespacesAndNewlines) == text }
    }

    private func saveCurrentAsQuick(_ repo: String, _ saved: [QuickCommand]) {
        let limits = remote.quickCommands.limits
        let text = trimmedShell
        guard saved.count < limits.perRepo else {
            problem = SessionsRemoteCopy.string("sessions.remote.shell.quick.full \(limits.perRepo)")
            return
        }
        guard text.count <= limits.command else {
            problem = SessionsRemoteCopy.string("sessions.remote.shell.too_long \(limits.command)")
            return
        }
        problem = nil
        Task {
            do throws(APIError) {
                try await remote.saveQuickCommands(repo: repo, saved + [QuickCommand(command: text)])
                toasts.show(ToastItem(SessionsRemoteCopy.string("sessions.remote.shell.quick.saved \(repo)"), symbol: "terminal", duration: 2.5))
            } catch {
                guard error != .cancelled else { return }
                problem = SessionsRemoteCopy.message(for: error)
            }
        }
    }

    private var timeoutMenu: some View {
        Menu {
            Picker(SessionsRemoteCopy.string("sessions.remote.shell.timeout"), selection: $shellTimeout) {
                ForEach(RemoteShell.timeouts, id: \.self) { seconds in
                    Text(SessionsRemoteCopy.timeout(seconds)).tag(seconds)
                }
            }
        } label: {
            Label(SessionsRemoteCopy.timeout(shellTimeout), systemImage: "timer")
                .labelStyle(.titleAndIcon)
                .font(.hub.footnote.monospacedDigit())
                .frame(minHeight: HubSize.touchTarget)
        }
        .menuIndicator(.hidden)
        .buttonStyle(.borderless)
        .fixedSize()
        .disabled(sendingShell)
        .accessibilityLabel(SessionsRemoteCopy.string("sessions.remote.shell.timeout"))
        .accessibilityValue(SessionsRemoteCopy.timeout(shellTimeout))
        .help(SessionsRemoteCopy.string("sessions.remote.shell.timeout"))
        .accessibilityIdentifier("SessionShellTimeout")
    }

    private func enterShell() {
        problem = nil
        showsShellOff = false
        shellMode = true
        Task { shellFocused = true }
    }

    private func leaveShell() {
        problem = nil
        shellMode = false
        Task { composerFocused = true }
    }

    /// Send never sends: it shows the exact command with its computer and folder first.
    private func askToRunShell() {
        guard canRunShell, shellAvailable else { return }
        problem = nil
        confirmsShell = true
    }

    /// Run in the confirmation: sent once, at once, and never put in the outbox. Refused or
    /// offline, the command stays in the composer with why under it.
    private func runShell() {
        let text = trimmedShell
        guard RemoteShell.isSendable(text), !sendingShell else { return }
        let request = RemoteShell(sessionID: session.id, command: text, timeoutSeconds: shellTimeout)
        let key = shellKey
        sendingShell = true
        problem = nil
        onSend()
        Task {
            defer { sendingShell = false }
            do throws(APIError) {
                _ = try await remote.runShell(request, key: key)
                shellCommand = ""
                shellKey = UUID().uuidString.lowercased()
                await remote.refresh(session: session.id)
            } catch {
                guard error != .cancelled else { return }
                problem = SessionsRemoteCopy.message(for: error)
                if error.sessionRemoteRefusal != nil { await remote.refreshOverview() }
            }
        }
    }

    /// A message's detail under its state: why it failed, or what it runs now when the live
    /// lines above do not already say it.
    private func shownDetail(of command: RemoteCommand) -> String? {
        guard !command.isShell, let detail = command.detail, !detail.isEmpty else { return nil }
        if command.state == .failed { return detail }
        return command.state == .running && !showsLive ? detail : nil
    }

    /// "opus · high": the model and effort a message ran with, `nil` when it ran with defaults.
    static func ranWith(_ command: RemoteCommand) -> String? {
        let parts = [command.model, command.effort].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func commandRow(_ command: RemoteCommand) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            StatusGlyph(SessionsRemoteCopy.tone(of: command))
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                // The state and the message share one line: the transcript keeps the room.
                if !command.isShell, let text = command.text, !text.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                        Text(SessionsRemoteCopy.state(of: command))
                            .font(.hub.rowContext.weight(.medium))
                            .lineLimit(1)
                            .layoutPriority(1)
                        Text(SessionsCopy.redacted(text))
                            .font(.hub.footnote)
                            .foregroundStyle(Color.hub.rowSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                } else {
                    Text(SessionsRemoteCopy.state(of: command))
                        .font(.hub.rowContext.weight(.medium))
                    if command.isShell { shellLines(command) }
                }
                if !command.attachments.isEmpty || command.now {
                    HStack(spacing: Spacing.s) {
                        if !command.attachments.isEmpty {
                            Label(
                                SessionsRemoteCopy.string("sessions.remote.command.images \(command.attachments.count)"),
                                systemImage: "photo.on.rectangle")
                        }
                        if command.now {
                            Label(SessionsRemoteCopy.string("sessions.remote.command.now"), systemImage: "bolt.fill")
                        }
                    }
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                }
                if !command.isShell, let ran = Self.ranWith(command) {
                    Label(ran, systemImage: "cpu")
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .accessibilityIdentifier("SessionCommandModel")
                }
                if let detail = shownDetail(of: command) {
                    Text(SessionsCopy.redacted(detail))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if capabilities.controlsSessionQueue, command.retryable {
                    SessionPausedQueue(command: command, sessionID: session.id)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if command.state.isActive, !command.stopRequested, !command.isShownOnly {
                Button(SessionsRemoteCopy.string("sessions.remote.command.cancel"), role: .destructive) {
                    cancel(command)
                }
                .buttonStyle(.borderless)
                .font(.hub.rowContext)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "! npm test", its time limit, and how it ended ("exit 0 in 2 s", "stopped after 60 s").
    @ViewBuilder
    private func shellLines(_ command: RemoteCommand) -> some View {
        if let text = remote.shellText(of: command), !text.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                Text(verbatim: "!")
                    .fontWeight(.bold)
                    .foregroundStyle(Color.hub.tint)
                    .accessibilityHidden(true)
                Text(SessionsCopy.redacted(text))
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            .font(.hub.ref(.footnote))
            .accessibilityLabel(Text(SessionsRemoteCopy.string("sessions.remote.shell.toggle")) + Text(verbatim: ", ") + Text(SessionsCopy.redacted(text)))
        }
        let limit = command.timeoutSeconds.map { SessionsRemoteCopy.string("sessions.remote.shell.limit \(SessionsRemoteCopy.timeout($0))") }
        let detail = command.detail.flatMap { $0.isEmpty ? nil : $0 }
        if limit != nil || detail != nil {
            HStack(spacing: Spacing.s) {
                if let limit { Label(limit, systemImage: "timer") }
                if let detail { Text(SessionsCopy.redacted(detail)).lineLimit(2) }
            }
            .font(.hub.footnote)
            .foregroundStyle(Color.hub.rowSecondary)
        }
    }

    private func blockedLine(_ machine: RemoteMachine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            StatusGlyph(SessionsRemoteCopy.statusTone(of: machine))
            Text(SessionsRemoteCopy.markdown("\(machine.machine) · \(SessionsRemoteCopy.status(of: machine, now: HubClock.now))"))
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Spacing.s)
            Button(SessionsRemoteCopy.string("sessions.remote.composer.settings")) {
                router.open(.settings(.section(.sessions)))
            }
            .buttonStyle(.borderless)
            .font(.hub.footnote)
        }
    }

    // MARK: Actions

    /// The message shows under the transcript at once and the composer empties (DESIGN §4.5).
    /// Offline, it waits in the outbox. Refused, the composer gets its text and images back with
    /// the same key, and says why under them.
    private func sendDraft(now: Bool = false, confirmed: Bool = false) {
        let typedText = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend, !typedText.isEmpty else { return }
        // One decision about the mode (HubKit `AgentModeSend`): nothing picked sends nothing about it, a
        // picked mode that is gone blocks the send, and a mode that approves everything by itself needs
        // the confirmation bound to this very text, images, session and permission mode.
        let agentChoice: RemoteChoice
        let confirmSkip: Bool
        switch AgentModeSend.decide(
            offered: agentModes, pick: agentModePick, approval: skipApproval, sessionID: session.id, text: typedText,
            attachments: images.map { $0.id.uuidString }, permission: mode)
        {
        case .chooseAgain:
            problem = SessionsRemoteCopy.string("sessions.remote.composer.agent_mode.gone")
            return
        case .confirm(_, let approval):
            pendingApproval = approval
            skipApproval = nil
            confirmsSkip = true
            return
        case .send(let choice, let confirmed):
            agentChoice = choice
            confirmSkip = confirmed
        }
        if isInTerminal, !confirmed, now || !agreesToTakeOver {
            if now { confirmsNow = true } else { confirmsEnd = true }
            return
        }
        let notes = takesImages ? ScreenshotMarkup.notesText(images.map { markups[$0.id]?.marks ?? [] }) : ""
        let text = ScreenshotMarkup.withNotes(typedText, notes)
        guard text.count <= ScreenshotMarkup.maxMessageCharacters else {
            problem = SessionsRemoteCopy.string("sessions.remote.markup.too_long")
            return
        }
        problem = nil
        dictation.cancel()
        let attachments = takesImages ? images.compactMap { RemoteImage(data: $0.data) } : []
        let message = RemoteSend(
            sessionID: session.id, text: String(text.prefix(20_000)), permissionMode: mode == "default" ? nil : mode,
            attachments: attachments, now: now && (confirmed || offersSendNow),
            model: models.isEmpty ? .unchanged : modelChoice, effort: efforts.isEmpty ? .unchanged : effortChoice,
            pausable: capabilities.controlsSessionQueue, takeOver: takesOver && (confirmed || agreesToTakeOver),
            agentMode: agentChoice, confirmSkipAll: confirmSkip)
        let typed = (draft: draft, images: images, markups: markups, key: draftKey)
        let skipSend = confirmSkip
        draft = ""
        images = []
        markups = [:]
        draftKey = UUID().uuidString.lowercased()
        // The confirmation was for this message alone: nothing keeps the mode for the next one.
        dropSkipApproval()
        if skipSend { agentModePick = .none }
        onSend()
        if skipSend {
            sendSkipping(message, typed: typed, label: text)
            return
        }
        Task {
            // Kept on this device for "Derniers messages"; a `!` command never comes through here.
            await remote.rememberPrompt(typedText, for: session.id)
            recalled = await remote.promptHistory(for: session.id)
            let outcome = await remote.send(
                message, key: typed.key, machine: session.machine, label: SessionsRemoteCopy.messageLabel(text))
            switch outcome {
            case .sent:
                await remote.refresh(session: session.id)
            case .queued:
                toasts.show(ToastItem(CommonCopy.pendingSend, symbol: "arrow.triangle.2.circlepath", duration: 3))
            case .rolledBack(let error):
                guard error != .cancelled else { return }
                if draft.isEmpty, images.isEmpty {
                    draft = typed.draft
                    images = typed.images
                    markups = typed.markups
                    draftKey = typed.key
                }
                problem = SessionsRemoteCopy.message(for: error)
                if error.sessionRemoteRefusal != nil { await remote.refreshOverview() }
            }
        }
    }

    /// A message in a mode that approves everything by itself is sent at once and never waits in the
    /// outbox (it must not run later, by surprise). On a lost connection the composer gets its text
    /// back with the same key, so a retry runs once; after a definite refusal it gets a new one.
    private func sendSkipping(
        _ message: RemoteSend,
        typed: (draft: String, images: [ChatStore.Attachment], markups: [UUID: ImageMarkup], key: String),
        label: String
    ) {
        Task {
            await remote.rememberPrompt(typed.draft.trimmingCharacters(in: .whitespacesAndNewlines), for: session.id)
            recalled = await remote.promptHistory(for: session.id)
            do throws(APIError) {
                _ = try await remote.sendConfirmed(message, key: typed.key)
                await remote.refresh(session: session.id)
            } catch {
                if draft.isEmpty, images.isEmpty {
                    draft = typed.draft
                    images = typed.images
                    markups = typed.markups
                    draftKey = error.isConnectivity ? typed.key : UUID().uuidString.lowercased()
                }
                problem = SessionsRemoteCopy.message(for: error)
                if error.sessionRemoteRefusal != nil { await remote.refreshOverview() }
            }
        }
    }

    // MARK: Images

    private func addPhotos(_ items: [PhotosPickerItem]) async {
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            await addImage(data)
        }
    }

    private func addFiles(_ urls: [URL]) async {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            let data = try? Data(contentsOf: url)
            if scoped { url.stopAccessingSecurityScopedResource() }
            if let data { await addImage(data) }
        }
    }

    /// Kept as it is when the hub takes it; a photo in another format (HEIC) or too large is
    /// sent as a JPEG that fits.
    private func addImage(_ data: Data) async {
        guard images.count < RemoteImage.maxCount else {
            problem = SessionsRemoteCopy.string("sessions.remote.composer.image.too_many")
            return
        }
        guard let fitted = await Task.detached(priority: .userInitiated, operation: { Self.fitted(data) }).value,
            let type = RemoteImage.mediaType(of: fitted)
        else {
            problem = SessionsRemoteCopy.string("sessions.remote.composer.image.refused")
            return
        }
        problem = nil
        let name = "image-\(images.count + 1).\(type.split(separator: "/").last ?? "img")"
        images.append(ChatStore.Attachment(name: name, mimetype: type, data: fitted))
    }

    /// The flattened image takes the attachment's place, the picked one kept for the next edit;
    /// nothing marked puts the picked image back.
    private func applyMarkup(to id: UUID, flattened: Data?, marks: [MarkupMark]) {
        defer { markupTarget = nil }
        guard let index = images.firstIndex(where: { $0.id == id }) else { return }
        let saved = markups[id]
        if let flattened, !marks.isEmpty, let type = RemoteImage.mediaType(of: flattened) {
            let original = saved?.original ?? images[index].data
            let originalType = saved?.originalType ?? images[index].mimetype
            markups[id] = ImageMarkup(original: original, originalType: originalType, marks: marks)
            let stem = (images[index].name as NSString).deletingPathExtension
            images[index].name = "\(stem).\(type.split(separator: "/").last ?? "img")"
            images[index].mimetype = type
            images[index].data = flattened
        } else if let saved {
            images[index].data = saved.original
            images[index].mimetype = saved.originalType
            markups[id] = nil
        }
    }

    nonisolated static func fitted(_ data: Data) -> Data? {
        if RemoteImage(data: data) != nil { return data }
        for side: CGFloat in [2048, 1600, 1200] {
            if let jpeg = PhotoProcessing.resized(data, longSide: side), RemoteImage(data: jpeg) != nil { return jpeg }
        }
        return nil
    }

    private func cancel(_ command: RemoteCommand) {
        let label =
            command.isShell
            ? SessionsRemoteCopy.shellLabel(remote.shellText(of: command) ?? "")
            : SessionsRemoteCopy.messageLabel(command.text ?? "")
        Task { await remote.cancel(command, label: label) }
    }

    /// The overview once, then the session's messages and prompts every few seconds; the
    /// transcript too while something runs, and once more when it ended.
    private func poll() async {
        if remote.overview == nil { await remote.refreshOverview() }
        if !modeApplied, let overview = remote.overview {
            mode = overview.startingMode
            modeApplied = true
        }
        var wasBusy = false
        while !Task.isCancelled, remote.isAvailable {
            await remote.refresh(session: session.id)
            let busy = remote.commands(for: session.id).contains(where: \.state.isActive) || !prompts.isEmpty
            if busy || wasBusy { await refreshTranscript() }
            wasBusy = busy
            try? await Task.sleep(for: Self.pollEvery)
        }
    }
}
