import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Nouvelle session" (DESIGN §6.7): a computer that is ready, a repository it allows, an
/// optional branch, the mode and the first message. The session is listed at once and opens.
struct NewSessionSheet: View {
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
    @State private var text = ""
    @State private var isStarting = false
    @State private var problem: String?
    /// One key for the sheet: a start whose answer was lost and is tapped again starts once.
    @State private var key = UUID().uuidString.lowercased()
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
    /// Only the agents the computer's runner found, on a hub that names them.
    private var agents: [MachineAgent] { chosen?.startAgents(offered: capabilities.drivesOtherAgents) ?? MachineAgent.claudeOnly }

    private var canStart: Bool {
        guard !isStarting, chosen != nil, !(chosen?.repos.isEmpty ?? true), branchIsValid, !trimmedText.isEmpty else { return false }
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
                .disabled(!canStart)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .onAppear(perform: pickDefaults)
        .task {
            await remote.refreshOverview()
            pickDefaults()
            await sessions.refreshPlanUsage()
        }
        .onChange(of: machine) { _, _ in pickRepo() }
        .interactiveDismissDisabled(!trimmedText.isEmpty)
        .presentationDetents([.large])
        #if os(macOS)
            .frame(minWidth: 480, idealWidth: 560, minHeight: 460, idealHeight: 580)
        #endif
    }

    private var form: some View {
        Form {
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
                        .foregroundStyle(.secondary)
                }
                Picker(SessionsRemoteCopy.string("sessions.remote.new.repo"), selection: $repo) {
                    ForEach(chosen?.repos ?? []) { repo in
                        Text(repo.id).tag(repo.id)
                    }
                }
                .disabled(chosen?.repos.isEmpty ?? true)
                TextField(SessionsRemoteCopy.string("sessions.remote.new.branch"), text: $branch, prompt: Text(verbatim: "feat/export-csv"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .accessibilityIdentifier("NewSessionBranch")
                if !branchIsValid {
                    Text(SessionsRemoteCopy.string("sessions.remote.new.branch.invalid"))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.statusAttentionText)
                }
                Picker(SessionsRemoteCopy.string("sessions.remote.composer.mode"), selection: $mode) {
                    ForEach(remote.overview?.permissionModes ?? RemoteOverview.knownModes, id: \.self) { mode in
                        Text(SessionsRemoteCopy.mode(mode)).tag(mode)
                    }
                }
            } footer: {
                Text(
                    racing
                        ? SessionsRemoteCopy.string("sessions.race.branch.footer")
                        : SessionsRemoteCopy.string("sessions.remote.new.branch.footer"))
            }
            if capabilities.raceOffered {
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
        }
        .formStyle(.grouped)
        .tint(Color.hub.tint)
        .disabled(isStarting)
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
    }

    private func pickRepo() {
        guard let chosen else { return }
        if !chosen.repos.contains(where: { $0.id == repo }) { repo = chosen.defaultRepo?.id ?? "" }
        if !agents.contains(where: { $0.id == agent }) { agent = agents.first?.id ?? MachineAgent.claude }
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
        let request = RemoteStart(
            machine: machine, repo: repo.isEmpty ? nil : repo, branch: trimmedBranch.isEmpty ? nil : trimmedBranch,
            text: String(trimmedText.prefix(20_000)), permissionMode: mode == "default" ? nil : mode, agent: agent)
        Task {
            defer { isStarting = false }
            do throws(APIError) {
                let command = try await remote.start(request, key: key)
                await sessions.refresh()
                dismiss()
                toasts.show(ToastItem(SessionsRemoteCopy.string("sessions.remote.new.waiting"), symbol: "play.circle", duration: 3))
                router.open(.sessions(.transcript(id: command.sessionID, message: nil)))
            } catch {
                problem = SessionsRemoteCopy.message(for: error)
                if error.sessionRemoteRefusal != nil { await remote.refreshOverview() }
            }
        }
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
