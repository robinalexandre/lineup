import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Nouvelle session" (DESIGN §6.7): a computer that is ready, a repository it allows, an
/// optional branch, the mode and the first message. The session is listed at once and opens.
struct NewSessionSheet: View {
    /// Set when the sheet is opened from an issue or a pull request page.
    var prefill: StartPrefill?

    @Environment(DevStore.self) private var dev
    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(SessionsStore.self) private var sessions
    @Environment(Router.self) private var router
    @Environment(ToastCenter.self) private var toasts
    @Environment(HubCapabilities.self) private var capabilities
    @Environment(\.dismiss) private var dismiss

    @State private var machine = ""
    @State private var agent = MachineAgent.claude
    @State private var repo = ""
    @State private var branch = ""
    @State private var mode = "default"
    /// The hub's starting mode (`auto` on a hub that offers it) is applied once, never over a pick.
    @State private var modeApplied = false
    /// Empty is the agent's default.
    @State private var model = ""
    @State private var effort = ""
    /// An ACP agent's own mode; empty is its own default. A mode that approves everything by itself is
    /// confirmed for this start alone (`skipApproval`), never remembered, and dropped by "Create another".
    @State private var agentMode = ""
    @State private var skipApproval: SkipApproval?
    @State private var text = ""
    @State private var isStarting = false
    @State private var problem: String?
    /// One key for the sheet: a start whose answer was lost and is tapped again starts once.
    @State private var key = UUID().uuidString.lowercased()
    /// What the source field holds as typed, and what it was understood as.
    @State private var sourceText = ""
    @State private var source: StartSource?
    /// The branch the sheet proposed from the source: a branch still equal to it is replaced by
    /// the next proposal, one the user changed is never touched.
    @State private var proposedBranch = ""
    @State private var prefillApplied = false
    @State private var baseChoice = BaseChoice.checkout
    @State private var baseRef = ""
    /// A sparse-checkout preset of the folder's approved setup file; empty is the whole repository.
    @State private var sparse = ""
    /// "Create another" keeps the sheet open after a start.
    @State private var another = false
    @State private var editingTemplate = false

    enum BaseChoice: Hashable, CaseIterable {
        case checkout, `default`, branch, commit
    }
    /// "Course entre agents" (§8.10): the same message to 2 to 4 runs, each an agent and a model.
    @State private var racing = false
    @State private var raceRuns = [RaceChoice(), RaceChoice()]

    /// One run of a race being set up: `model` empty is the agent's default.
    struct RaceChoice: Identifiable, Hashable {
        let id = UUID()
        var agent = MachineAgent.claude
        var model = ""
    }

    private var ready: [RemoteMachine] { remote.overview?.ready ?? [] }
    private var chosen: RemoteMachine? { ready.first { $0.machine == machine } }
    private var trimmedBranch: String { branch.trimmingCharacters(in: .whitespaces) }
    private var branchIsValid: Bool { trimmedBranch.isEmpty || RemoteStart.isPlainBranch(trimmedBranch) }
    private var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: Source and base (hub-api.md §8.4, "Starting from an issue")

    private var offersSource: Bool { capabilities.startsFromIssue && !racing }
    private var isPullRequest: Bool { source?.kind == .pr }
    /// A pull request is checked out on its own head branch; the other branch is the field's.
    private var effectiveBranch: String { source?.kind == .pr ? (source?.head ?? "") : trimmedBranch }
    private var runnerTakesBase: Bool { chosen?.supports(agent).startSource == true }
    private var trimmedBaseRef: String { baseRef.trimmingCharacters(in: .whitespaces) }
    private var base: StartBase? {
        switch baseChoice {
        case .checkout: nil
        case .default: StartBase(kind: .default)
        case .branch: StartBase(kind: .branch, ref: trimmedBaseRef)
        case .commit: StartBase(kind: .commit, ref: trimmedBaseRef.lowercased())
        }
    }
    /// The sparse presets of the chosen folder's approved setup file (runner 1.16); none for an older
    /// hub or runner, a folder without a file, a pull request, a race or a start with no new branch.
    private var presets: [String] {
        guard !racing, !isPullRequest, !effectiveBranch.isEmpty, chosen?.supports(agent).repoSetup == true else { return [] }
        return chosen?.repos.first { $0.id == repo }?.sparse ?? []
    }
    private var shownSparse: String? { presets.contains(sparse) ? sparse : nil }
    /// The base to send: the one picked, and the preset chosen; a preset alone leaves the branch
    /// starting where it always did.
    private var startBase: StartBase? {
        let picked = offersSource && !isPullRequest ? base : nil
        guard let shownSparse else { return picked }
        return StartBase(kind: picked?.kind, ref: picked?.ref, sparse: shownSparse)
    }
    /// A base needs the branch to make from it, a valid ref, and a runner that can start from one.
    private var baseProblem: String? {
        guard offersSource, !isPullRequest, let base else { return nil }
        if !runnerTakesBase { return SessionsRemoteCopy.string("sessions.remote.new.base.old") }
        if effectiveBranch.isEmpty { return SessionsRemoteCopy.string("sessions.remote.new.base.needs_branch") }
        if !base.isValid { return SessionsRemoteCopy.string("sessions.remote.new.base.invalid") }
        return nil
    }
    private var sourceProblem: String? {
        if sourceText.trimmingCharacters(in: .whitespaces).isEmpty || source != nil { return nil }
        switch StartSourceParser.parse(sourceText) {
        case nil: return SessionsRemoteCopy.string("sessions.remote.new.source.unknown")
        default: return SessionsRemoteCopy.string("sessions.remote.new.source.notfollowed")
        }
    }
    private var followedChoices: [StartSource] {
        let issues = (dev.activity?.issues ?? []).filter { $0.state == .open }.compactMap { StartSource(issue: $0) }
        let prs = (dev.activity?.prs ?? []).filter { $0.status == .open || $0.status == .active }.compactMap { StartSource(pullRequest: $0) }
        return Array((issues + prs).prefix(40))
    }

    /// What a typed `#123` or address is among the followed issues and pull requests; an address
    /// alone is an issue (its title unknown), never a pull request (its head branch is unknown).
    private func resolve(_ typed: String) -> StartSource? {
        let choices = followedChoices
        switch StartSourceParser.parse(typed) {
        case nil: return nil
        case .number(let number)?:
            let here = choices.filter { $0.number == number && repoMatches($0) }
            return here.first ?? choices.first { $0.number == number }
        case .url(let kind, let number, let url, let host)?:
            if let known = choices.first(where: { $0.url == url }) { return known }
            return kind == .issue ? StartSource(kind: .issue, number: number, url: url, title: "", host: host) : nil
        }
    }

    private func repoMatches(_ item: StartSource) -> Bool {
        guard let url = URL(string: item.url) else { return false }
        return url.path.split(separator: "/").contains { $0 == Substring(repo) }
    }

    private func setSource(_ picked: StartSource?) {
        source = picked
        if let picked {
            sourceText = picked.url
            if let name = picked.repoName, let match = chosen?.repos.first(where: { $0.id == name }) { repo = match.id }
            if picked.kind == .issue {
                let proposal = StartSourceParser.proposedBranch(number: picked.number, title: picked.title, key: picked.key)
                if branch.isEmpty || branch == proposedBranch { branch = proposal }
                proposedBranch = proposal
                if baseChoice == .checkout, runnerTakesBase { baseChoice = .default }
            } else {
                if branch == proposedBranch { branch = "" }
                proposedBranch = ""
            }
        } else {
            if branch == proposedBranch { branch = "" }
            proposedBranch = ""
        }
    }

    private func applyPrefill() {
        guard !prefillApplied, let prefill, chosen != nil else { return }
        prefillApplied = true
        sourceText = prefill.source.url
        if let repo = prefill.repo, let match = chosen?.repos.first(where: { $0.id == repo }) { self.repo = match.id }
        setSource(prefill.source)
    }

    private var forkNote: Bool { isPullRequest && (mode == "auto") }
    /// Only the agents the computer's runner found, on a hub that names them.
    private var agents: [MachineAgent] { chosen?.startAgents(offered: capabilities.drivesOtherAgents) ?? MachineAgent.claudeOnly }

    /// The agent's own modes that go with the permission mode picked; the hub refuses the rest.
    private var agentModes: [AgentMode] { racing ? [] : (chosen?.agentModes(for: agent, permission: mode) ?? []) }
    private var shownAgentMode: AgentMode? { agentModes.first { $0.id == agentMode } }
    private var skipping: Bool { shownAgentMode?.skipsEverything == true }
    /// What a confirmation would be bound to: this computer, folder, mode, permission mode and text. A
    /// confirmation for anything else (another text, another folder) no longer counts.
    private var skipBound: SkipApproval? {
        guard let shown = shownAgentMode, shown.skipsEverything else { return nil }
        return SkipApproval(
            sessionID: "start:\(machine)/\(repo)", modeID: shown.id, permission: mode, text: trimmedText, attachments: [])
    }
    private var skipConfirmed: Bool { skipBound != nil && skipApproval == skipBound }

    private var canStart: Bool {
        guard !isStarting, chosen != nil, !(chosen?.repos.isEmpty ?? true), branchIsValid, !trimmedText.isEmpty || source != nil,
            baseProblem == nil, !skipping || skipConfirmed
        else { return false }
        if source?.kind == .pr, !runnerTakesBase { return false }
        if racing {
            return Race.runs.contains(raceRuns.count) && raceRuns.allSatisfy { run in agents.contains(where: { $0.id == run.agent }) }
        }
        return agents.contains(where: { $0.id == agent })
    }

    var body: some View {
        Group {
            if remote.overview == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if ready.isEmpty {
                EmptyState(
                    SessionsRemoteCopy.string("sessions.remote.new.none"), symbol: "laptopcomputer.slash", placement: .center,
                    actionTitle: SessionsRemoteCopy.string("sessions.remote.composer.settings"), actionSymbol: "gearshape"
                ) {
                    dismiss()
                    router.open(.settings(.section(.sessions)))
                }
            } else {
                form
            }
        }
        .navigationTitle(SessionsRemoteCopy.string("sessions.remote.new.title"))
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { Label(CommonCopy.cancel, systemImage: "xmark") }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(action: start) {
                    Label(
                        racing ? SessionsRemoteCopy.string("sessions.race.start") : SessionsRemoteCopy.string("sessions.remote.new.start"),
                        systemImage: racing ? "flag.checkered" : "play.fill")
                }
                .disabled(!canStart && !isStarting)
                .showsProgress(isStarting)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .onAppear(perform: pickDefaults)
        .task {
            await remote.refreshOverview()
            pickDefaults()
            await sessions.refreshPlanUsage()
        }
        .task { if capabilities.startsFromIssue { await remote.refreshIssueTemplates() } }
        .onChange(of: machine) { _, _ in pickRepo() }
        .onChange(of: agent) { _, _ in pickRepo() }
        .sheet(isPresented: $editingTemplate) {
            IssueTemplateSheet(repo: repo, template: remote.issueTemplate(for: repo))
        }
        .interactiveDismissDisabled(!trimmedText.isEmpty)
        .presentationDetents([.large])
        #if os(macOS)
            .frame(minWidth: 480, idealWidth: 560, minHeight: 460, idealHeight: 580)
        #endif
    }

    private var form: some View {
        Form {
            if offersSource { sourceSection }
            Section {
                Picker(SessionsRemoteCopy.string("sessions.remote.new.computer"), selection: $machine) {
                    ForEach(ready) { machine in
                        Label(machine.machine, systemImage: SessionsCopy.machineSymbol(machine.machine)).tag(machine.machine)
                    }
                }
                if !racing, agents.count > 1 || agent != MachineAgent.claude {
                    Picker(SessionsRemoteCopy.string("sessions.remote.agent.label"), selection: $agent) {
                        ForEach(agents) { item in
                            Text(verbatim: MachineAgent.name(of: item.id)).tag(item.id)
                        }
                    }
                    .accessibilityIdentifier("NewSessionAgent")
                    Text(agentFooter)
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                Picker(SessionsRemoteCopy.string("sessions.remote.new.repo"), selection: $repo) {
                    ForEach(chosen?.repos ?? []) { repo in
                        Text(repo.id).tag(repo.id)
                    }
                }
                .disabled(chosen?.repos.isEmpty ?? true)
                if let head = source?.head, isPullRequest {
                    LabeledContent(SessionsRemoteCopy.string("sessions.remote.new.branch")) {
                        Text(verbatim: head).font(.hub.ref(.body)).textSelection(.enabled)
                    }
                } else {
                    TextField(SessionsRemoteCopy.string("sessions.remote.new.branch"), text: $branch, prompt: Text(verbatim: "feat/export-csv"))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .accessibilityIdentifier("NewSessionBranch")
                }
                if !branchIsValid {
                    Text(SessionsRemoteCopy.string("sessions.remote.new.branch.invalid"))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.statusAttentionText)
                }
                if offersSource, !isPullRequest { baseRows }
                if !presets.isEmpty { sparseRows }
                Picker(SessionsRemoteCopy.string("sessions.remote.composer.mode"), selection: $mode) {
                    ForEach(remote.overview?.permissionModes ?? RemoteOverview.knownModes, id: \.self) { mode in
                        Text(SessionsRemoteCopy.mode(mode)).tag(mode)
                    }
                }
                if !racing, let models = chosen?.models(for: agent), !models.isEmpty {
                    Picker(SessionsRemoteCopy.string("sessions.remote.composer.model"), selection: $model) {
                        Text(SessionsRemoteCopy.string("sessions.remote.composer.default")).tag("")
                        ForEach(models, id: \.self) { Text(verbatim: $0).tag($0) }
                    }
                    .accessibilityIdentifier("NewSessionModel")
                }
                if !racing, let efforts = chosen?.efforts(for: agent), !efforts.isEmpty {
                    Picker(SessionsRemoteCopy.string("sessions.remote.composer.effort"), selection: $effort) {
                        Text(SessionsRemoteCopy.string("sessions.remote.composer.default")).tag("")
                        ForEach(efforts, id: \.self) { Text(verbatim: $0).tag($0) }
                    }
                    .accessibilityIdentifier("NewSessionEffort")
                }
                if !agentModes.isEmpty {
                    Picker(
                        SessionsRemoteCopy.string("sessions.remote.composer.agent_mode"),
                        selection: Binding(get: { shownAgentMode?.id ?? "" }, set: { agentMode = $0; skipApproval = nil })
                    ) {
                        Text(SessionsRemoteCopy.string("sessions.remote.composer.agent_mode.default")).tag("")
                        ForEach(agentModes) { item in
                            Text(verbatim: SessionsRemoteCopy.agentModeLabel(item)).tag(item.id)
                        }
                    }
                    .accessibilityIdentifier("NewSessionAgentMode")
                }
                if skipping {
                    Toggle(
                        SessionsRemoteCopy.string("sessions.remote.composer.skip_confirm"),
                        isOn: Binding(get: { skipConfirmed }, set: { skipApproval = $0 ? skipBound : nil }))
                        .accessibilityIdentifier("NewSessionSkipConfirm")
                }
                if forkNote {
                    Text(SessionsRemoteCopy.string("sessions.remote.new.fork.mode"))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
            } footer: {
                Text(
                    racing
                        ? SessionsRemoteCopy.string("sessions.race.branch.footer")
                        : SessionsRemoteCopy.string("sessions.remote.new.branch.footer"))
            }
            if capabilities.raceOffered, source == nil {
                raceSection
            }
            if chosen?.repos.isEmpty == true {
                Section {
                    Text(SessionsRemoteCopy.named("sessions.remote.refusal.no_repo"))
                        .foregroundStyle(Color.hub.statusAttentionText)
                }
            }
            Section {
                TextField("", text: $text, prompt: Text(SessionsRemoteCopy.string("sessions.remote.composer.placeholder")), axis: .vertical)
                    .labelsHidden()
                    .accessibilityLabel(SessionsRemoteCopy.string("sessions.remote.new.prompt"))
                    .lineLimit(5...16)
                    .accessibilityIdentifier("NewSessionPrompt")
            } header: {
                Text(SessionsRemoteCopy.string("sessions.remote.new.prompt"))
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let problem {
                        Text(SessionsRemoteCopy.markdown(problem)).foregroundStyle(Color.hub.statusAttentionText)
                    }
                    Text(SessionsRemoteCopy.string("sessions.remote.new.footer"))
                }
            }
            if offersSource {
                Section {
                    Toggle(SessionsRemoteCopy.string("sessions.remote.new.another"), isOn: $another)
                        .accessibilityIdentifier("NewSessionAnother")
                } footer: {
                    Text(SessionsRemoteCopy.string("sessions.remote.new.another.help"))
                }
            }
        }
        .formStyle(.grouped)
        .tint(Color.hub.tint)
        .disabled(isStarting)
    }

    /// The issue or pull request the session starts from: typed (`#123`, an address) or picked
    /// among the followed ones. Its title and number are the first message, never its body.
    @ViewBuilder
    private var sourceSection: some View {
        Section {
            if let source {
                LabeledContent(SessionsRemoteCopy.string("sessions.remote.new.source")) {
                    HStack {
                        Text(verbatim: source.title.isEmpty ? source.label : "\(source.label) \(source.title)")
                            .lineLimit(2)
                        Button { setSource(nil); sourceText = "" } label: {
                            Label(SessionsRemoteCopy.string("sessions.remote.new.source.clear"), systemImage: "xmark.circle.fill")
                                .labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                if let head = source.head {
                    Text(SessionsRemoteCopy.string("sessions.remote.new.source.head \(head)"))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                    Text(SessionsRemoteCopy.string("sessions.remote.new.source.fork"))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                if source.tracker != nil {
                    trackerText
                }
                if source.kind == .issue {
                    Button(SessionsRemoteCopy.string("sessions.remote.template.edit")) { editingTemplate = true }
                        .accessibilityIdentifier("NewSessionTemplate")
                }
            } else {
                TextField(
                    SessionsRemoteCopy.string("sessions.remote.new.source"), text: $sourceText,
                    prompt: Text(SessionsRemoteCopy.string("sessions.remote.new.source.placeholder"))
                )
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                #endif
                .onChange(of: sourceText) { _, typed in
                    if let found = resolve(typed) { setSource(found) }
                }
                .accessibilityIdentifier("NewSessionSource")
                if !followedChoices.isEmpty {
                    Menu(SessionsRemoteCopy.string("sessions.remote.new.source.pick")) {
                        ForEach(followedChoices, id: \.url) { item in
                            Button("\(item.label) \(item.title)") { setSource(item) }
                        }
                    }
                }
                if let sourceProblem {
                    Text(sourceProblem).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
                }
            }
        } footer: {
            if source != nil { Text(SessionsRemoteCopy.string("sessions.remote.new.source.footer")) }
        }
    }

    /// An issue of Linear or Jira (hub-api.md §37.2): its title and its text, both editable before the
    /// start. The hub quotes them in the first message under a line saying they are data, not
    /// instructions; clearing the text sends none.
    @ViewBuilder
    private var trackerText: some View {
        TextField(
            SessionsRemoteCopy.string("sessions.remote.new.source.title"),
            text: Binding(
                get: { source?.title ?? "" },
                set: { title in
                    source?.title = String(title.prefix(200))
                    if let current = source, branch.isEmpty || branch == proposedBranch {
                        let proposal = StartSourceParser.proposedBranch(number: current.number, title: current.title, key: current.key)
                        branch = proposal
                        proposedBranch = proposal
                    }
                })
        )
        .accessibilityIdentifier("NewSessionSourceTitle")
        if source?.body != nil {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(SessionsRemoteCopy.string("sessions.remote.new.source.body")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                TextEditor(
                    text: Binding(
                        get: { source?.body ?? "" },
                        set: { source?.body = String($0.prefix(4_000)) })
                )
                .frame(minHeight: 120)
                .accessibilityIdentifier("NewSessionSourceBody")
                Text(SessionsRemoteCopy.string("sessions.remote.new.source.body.help")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            }
        }
    }

    /// Where a new branch starts: the folder's checkout (as before), the default branch, a local or
    /// remote branch, or a commit.
    @ViewBuilder
    private var baseRows: some View {
        Picker(SessionsRemoteCopy.string("sessions.remote.new.base"), selection: $baseChoice) {
            Text(SessionsRemoteCopy.string("sessions.remote.new.base.checkout")).tag(BaseChoice.checkout)
            Text(SessionsRemoteCopy.string("sessions.remote.new.base.default")).tag(BaseChoice.default)
            Text(SessionsRemoteCopy.string("sessions.remote.new.base.branch")).tag(BaseChoice.branch)
            Text(SessionsRemoteCopy.string("sessions.remote.new.base.commit")).tag(BaseChoice.commit)
        }
        .accessibilityIdentifier("NewSessionBase")
        if baseChoice == .branch || baseChoice == .commit {
            TextField(
                SessionsRemoteCopy.string("sessions.remote.new.base"), text: $baseRef,
                prompt: Text(
                    baseChoice == .branch
                        ? SessionsRemoteCopy.string("sessions.remote.new.base.branch.prompt")
                        : SessionsRemoteCopy.string("sessions.remote.new.base.commit.prompt"))
            )
            .font(.hub.ref(.body))
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .accessibilityIdentifier("NewSessionBaseRef")
        }
        if let baseProblem {
            Text(baseProblem).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
        }
    }

    /// The folder's sparse-checkout presets, offered only when it has some.
    @ViewBuilder
    private var sparseRows: some View {
        Picker(SessionsRemoteCopy.string("sessions.start.sparse"), selection: $sparse) {
            Text(SessionsRemoteCopy.string("sessions.start.sparse.all")).tag("")
            ForEach(presets, id: \.self) { Text(verbatim: $0).tag($0) }
        }
        .accessibilityIdentifier("NewSessionSparse")
        Text(SessionsRemoteCopy.string("sessions.start.sparse.help"))
            .font(.hub.footnote)
            .foregroundStyle(Color.hub.rowSecondary)
    }

    /// The race: a switch, then 2 to 4 runs of an agent and a model the computer offers, what it
    /// costs in quota, and the plan's gauge as it stands.
    @ViewBuilder
    private var raceSection: some View {
        Section {
            Toggle(SessionsRemoteCopy.string("sessions.race.toggle"), isOn: $racing.animation(.snappy))
                .accessibilityIdentifier("NewSessionRace")
            if racing {
                ForEach($raceRuns) { $run in
                    let number = (raceRuns.firstIndex(of: run) ?? 0) + 1
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        HStack {
                            Text(SessionsRemoteCopy.string("sessions.race.run \(number)"))
                                .font(.hub.footnote.weight(.semibold))
                            Spacer(minLength: 0)
                            if raceRuns.count > Race.runs.lowerBound {
                                Button(role: .destructive) {
                                    withAnimation(.snappy) { raceRuns.removeAll { $0.id == run.id } }
                                } label: {
                                    Label(SessionsRemoteCopy.string("sessions.race.remove"), systemImage: "minus.circle")
                                        .labelStyle(.iconOnly)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        if agents.count > 1 {
                            Picker(SessionsRemoteCopy.string("sessions.remote.agent.label"), selection: $run.agent) {
                                ForEach(agents) { item in
                                    Text(verbatim: MachineAgent.name(of: item.id)).tag(item.id)
                                }
                            }
                        }
                        Picker(SessionsRemoteCopy.string("sessions.race.model"), selection: $run.model) {
                            Text(SessionsRemoteCopy.string("sessions.race.model.default")).tag("")
                            ForEach(chosen?.models(for: run.agent) ?? [], id: \.self) { model in
                                Text(verbatim: model).tag(model)
                            }
                        }
                    }
                }
                if raceRuns.count < Race.runs.upperBound {
                    Button {
                        withAnimation(.snappy) { raceRuns.append(RaceChoice()) }
                    } label: {
                        Label(SessionsRemoteCopy.string("sessions.race.add"), systemImage: "plus.circle")
                    }
                }
                PlanUsageRow()
            }
        } footer: {
            Text(
                racing
                    ? SessionsRemoteCopy.string("sessions.race.quota \(raceRuns.count) \(raceRuns.count)")
                    : SessionsRemoteCopy.string("sessions.race.toggle.help"))
        }
    }

    private var agentFooter: String {
        var lines = [SessionsRemoteCopy.string("sessions.remote.agent.help")]
        if agent == MachineAgent.codex {
            lines.append(SessionsRemoteCopy.string("sessions.remote.agent.codex.limits"))
            if chosen?.supports(agent).prompts != true {
                lines.append(SessionsRemoteCopy.string("sessions.remote.agent.codex.no_prompts"))
            }
        } else if MachineAgent.isACP(agent) {
            lines.append(SessionsRemoteCopy.string("sessions.remote.agent.acp.limits"))
        }
        return lines.joined(separator: " ")
    }

    private func pickDefaults() {
        if chosen == nil { machine = ready.first?.machine ?? "" }
        if !modeApplied, let overview = remote.overview {
            mode = overview.startingMode
            modeApplied = true
        }
        pickRepo()
        applyPrefill()
    }

    private func pickRepo() {
        guard let chosen else { return }
        if !chosen.repos.contains(where: { $0.id == repo }) { repo = chosen.defaultRepo?.id ?? "" }
        if !agents.contains(where: { $0.id == agent }) { agent = agents.first?.id ?? MachineAgent.claude }
        if !chosen.models(for: agent).contains(model) { model = "" }
        if !chosen.efforts(for: agent).contains(effort) { effort = "" }
        if !chosen.agentModes(for: agent, permission: mode).contains(where: { $0.id == agentMode }) {
            agentMode = ""
            skipApproval = nil
        }
        for index in raceRuns.indices {
            if !agents.contains(where: { $0.id == raceRuns[index].agent }) { raceRuns[index].agent = agents.first?.id ?? MachineAgent.claude }
            if !chosen.models(for: raceRuns[index].agent).contains(raceRuns[index].model) { raceRuns[index].model = "" }
        }
    }

    private func start() {
        guard canStart else { return }
        isStarting = true
        problem = nil
        if racing {
            startRace()
            return
        }
        let fromSource = offersSource ? source : nil
        let request = RemoteStart(
            machine: machine, repo: repo.isEmpty ? nil : repo,
            branch: fromSource?.kind == .pr || trimmedBranch.isEmpty ? nil : trimmedBranch,
            text: String(trimmedText.prefix(20_000)), permissionMode: mode == "default" ? nil : mode, agent: agent,
            source: fromSource, base: startBase, model: model, effort: effort, agentMode: shownAgentMode?.id,
            confirmSkipAll: skipConfirmed)
        Task {
            defer { isStarting = false }
            do throws(APIError) {
                let command = try await remote.start(request, key: key)
                await sessions.refresh()
                if another {
                    reset()
                    toasts.show(ToastItem(SessionsRemoteCopy.string("sessions.remote.new.another.done"), symbol: "play.circle", duration: 3))
                    return
                }
                dismiss()
                toasts.show(ToastItem(SessionsRemoteCopy.string("sessions.remote.new.waiting"), symbol: "play.circle", duration: 3))
                router.open(.sessions(.transcript(id: command.sessionID, message: nil)))
            } catch {
                problem = SessionsRemoteCopy.message(for: error)
                // The same key on a lost connection (a retry starts once); a new one after a definite refusal.
                if !error.isConnectivity { key = UUID().uuidString.lowercased() }
                if error.sessionRemoteRefusal != nil { await remote.refreshOverview() }
            }
        }
    }

    /// "Create another": the source, branch and message go; the computer, folder, mode and base stay.
    /// A mode that approves everything by itself never stays: it is chosen and confirmed again.
    private func reset() {
        agentMode = ""
        skipApproval = nil
        source = nil
        sourceText = ""
        branch = ""
        proposedBranch = ""
        text = ""
        problem = nil
        key = UUID().uuidString.lowercased()
    }

    /// Every run at once, or none: the hub checks each as a start of its own.
    private func startRace() {
        let request = RaceStart(
            machine: machine, repo: repo.isEmpty ? nil : repo, branch: trimmedBranch.isEmpty ? nil : trimmedBranch,
            text: String(trimmedText.prefix(20_000)), permissionMode: mode == "default" ? nil : mode,
            runs: raceRuns.map { RaceStart.Run(agent: $0.agent, model: $0.model) })
        Task {
            defer { isStarting = false }
            do throws(APIError) {
                let race = try await remote.startRace(request, key: key)
                await sessions.refresh()
                dismiss()
                toasts.show(ToastItem(SessionsRemoteCopy.string("sessions.race.started"), symbol: "flag.checkered", duration: 3))
                router.open(.sessions(.race(id: race.id)))
            } catch {
                problem = SessionsRemoteCopy.message(for: error)
                if error.sessionRemoteRefusal != nil { await remote.refreshOverview() }
            }
        }
    }
}
