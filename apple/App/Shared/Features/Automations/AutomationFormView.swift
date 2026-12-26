import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Makes an automation, or changes one: its name and prompt, where it runs (a ready computer
/// and one of its folders, or a coding job) and what starts it. A new one is made off. The form
/// waits for the hub's answer: creating needs a trusted device and a webhook's secret comes
/// back only then, so typed text is never lost to a refusal. The hub checks every value again
/// and its refusals show under their section.
struct AutomationFormView: View {
    let automation: Automation?
    let page: AutomationsPage
    let saved: (Automation) -> Void

    @Environment(AppModel.self) private var model
    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(HubCapabilities.self) private var capabilities
    @Environment(\.dismiss) private var dismiss

    enum Preset: Hashable, CaseIterable {
        case daily, weekdays, weekly, custom
    }

    @State private var name = ""
    @State private var prompt = ""
    @State private var targetKind: AutomationTargetKind = .session
    @State private var machine = ""
    @State private var folder = ""
    @State private var branch = ""
    /// The agent picked; empty until then, and for an automation that leaves it to the computer.
    @State private var pickedAgent = ""
    @State private var mode = "default"
    @State private var jobRepo = ""
    @State private var complexity = "normal"
    @State private var triggerKind: AutomationTriggerKind = .schedule
    @State private var preset: Preset = .daily
    @State private var weekday = 1
    @State private var time = AutomationFormView.clock(hour: 3, minute: 0)
    @State private var cron = ""
    @State private var triggerRepo = ""
    @State private var check = ""
    @State private var label = ""
    @State private var githubEvent: AutomationGithubEvent = .prOpened
    @State private var githubRepo = ""
    @State private var githubBranch = ""
    @State private var githubLabel = ""
    @State private var githubMine = false
    @State private var grace = ""
    @State private var precheck = ""
    @State private var sessionID = ""
    @State private var pickedTemplate = ""

    @State private var error: APIError?
    @State private var saving = false
    @State private var asksDiscard = false
    @State private var shownSecret: (automation: Automation, secret: String)?
    /// One key per sheet, kept across a retry, so the hub makes the automation once.
    @State private var key = UUID().uuidString.lowercased()

    init(automation: Automation?, page: AutomationsPage, saved: @escaping (Automation) -> Void) {
        self.automation = automation
        self.page = page
        self.saved = saved
        _grace = State(initialValue: String(page.limits.defaultGraceMinutes))
        _githubEvent = State(initialValue: AutomationGithubEvent.allCases.first(where: { page.offers($0) }) ?? .prOpened)
        if automation == nil {
            _mode = State(initialValue: page.startingSessionMode)
            if !page.offers(.session), page.offers(.job) { _targetKind = State(initialValue: .job) }
            if !page.offers(.schedule), let first = AutomationTriggerKind.offered.first(where: { page.offers($0) }) {
                _triggerKind = State(initialValue: first)
            }
            return
        }
        guard let automation else { return }
        _name = State(initialValue: automation.name)
        _prompt = State(initialValue: automation.prompt)
        _targetKind = State(initialValue: automation.target.kind)
        _precheck = State(initialValue: automation.precheck ?? "")
        _pickedAgent = State(initialValue: automation.agent ?? "")
        if let minutes = automation.graceMinutes { _grace = State(initialValue: String(minutes)) }
        switch automation.target {
        case .session(let machine, let repo, let branch, let mode):
            _machine = State(initialValue: machine)
            _folder = State(initialValue: repo)
            _branch = State(initialValue: branch ?? "")
            _mode = State(initialValue: mode)
        case .continueSession(let id, let mode):
            _sessionID = State(initialValue: id)
            _mode = State(initialValue: mode)
        case .job(let repo, let complexity):
            _jobRepo = State(initialValue: repo)
            _complexity = State(initialValue: complexity)
        case .unknown: break
        }
        _triggerKind = State(initialValue: automation.trigger.kind)
        switch automation.trigger {
        case .schedule(let line, _):
            let schedule = AutomationSchedule(cron: line)
            _cron = State(initialValue: line)
            switch schedule {
            case .daily(let hour, let minute):
                _time = State(initialValue: Self.clock(hour: hour, minute: minute))
            case .weekdays(let hour, let minute):
                _preset = State(initialValue: .weekdays)
                _time = State(initialValue: Self.clock(hour: hour, minute: minute))
            case .weekly(let day, let hour, let minute):
                _preset = State(initialValue: .weekly)
                _weekday = State(initialValue: day)
                _time = State(initialValue: Self.clock(hour: hour, minute: minute))
            case .hourly, .custom:
                _preset = State(initialValue: .custom)
            }
        case .checkFailed(let repo, let check):
            _triggerRepo = State(initialValue: repo)
            _check = State(initialValue: check ?? "")
        case .issueLabeled(let repo, let label):
            _triggerRepo = State(initialValue: repo)
            _label = State(initialValue: label)
        case .github(let event, let repo, let branch, let label, let mine):
            _githubEvent = State(initialValue: event)
            _githubRepo = State(initialValue: repo ?? "")
            _githubBranch = State(initialValue: branch ?? "")
            _githubLabel = State(initialValue: label ?? "")
            _githubMine = State(initialValue: mine)
        case .webhook, .unknown: break
        }
    }

    var body: some View {
        Group {
            if let shownSecret {
                WebhookSecretView(url: webhookURL(shownSecret.automation), secret: shownSecret.secret) {
                    saved(shownSecret.automation)
                    dismiss()
                }
            } else {
                form
            }
        }
        #if os(macOS)
        .frame(minWidth: 500, idealWidth: 560, minHeight: 560, idealHeight: 720)
        #endif
    }

    private var form: some View {
        Form {
            if let problem = problem(.other) {
                Section {
                    SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusAttention, text: problem)
                }
            }
            if automation == nil, page.has("templates"), !page.templates.isEmpty {
                Section {
                    Picker(AutomationsMoreCopy.string(.template), selection: templateBinding) {
                        Text(AutomationsMoreCopy.string(.templateNone)).tag("")
                        ForEach(page.templates) { Text(AutomationsMoreCopy.templateName($0)).tag($0.id) }
                    }
                }
            }
            Section {
                TextField(AutomationsCopy.string("automations.form.name"), text: $name, prompt: Text(verbatim: "Nightly dependency bump"))
                    .accessibilityIdentifier("AutomationName")
                if let problem = problem(.name) { fieldProblem(problem) }
            }
            Section {
                TextField("", text: $prompt, prompt: Text(AutomationsCopy.string("automations.form.prompt.placeholder")), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(5...14)
                    .accessibilityLabel(AutomationsCopy.string("automations.form.prompt"))
                    .accessibilityIdentifier("AutomationPrompt")
                if let problem = problem(.prompt) { fieldProblem(problem) }
            } header: {
                Text(AutomationsCopy.string("automations.form.prompt"))
            }
            targetSection
            triggerSection
            Section {
                if automation == nil {
                    Label(AutomationsCopy.string("automations.form.created_off"), systemImage: "power")
                }
                if triggerKind == .checkFailed || triggerKind == .issueLabeled || triggerKind == .webhook
                    || triggerKind == .github
                {
                    Label(AutomationsCopy.string("automations.form.event_asks"), systemImage: "hand.raised")
                }
            }
            .font(.hub.rowContext)
            .foregroundStyle(.secondary)
        }
        .settingsForm()
        .disabled(saving)
        .navigationTitle(AutomationsCopy.string(automation == nil ? "automations.form.title.new" : "automations.form.title.edit"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CommonCopy.cancel) {
                    if isDirty { asksDiscard = true } else { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button { Task { await save() } } label: {
                    PendingLabel(
                        automation == nil ? AutomationsCopy.string("automations.form.create") : CommonCopy.save,
                        systemImage: "checkmark")
                }
                .disabled(!canSave && !saving)
                .pendingFeedback(saving, expecting: .quick)
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityIdentifier("SaveAutomation")
            }
        }
        .interactiveDismissDisabled(isDirty || saving)
        .confirmationDialog(CommonCopy.discardTitle, isPresented: $asksDiscard, titleVisibility: .visible) {
            Button(CommonCopy.discardConfirm, role: .destructive) { dismiss() }
            Button(CommonCopy.discardKeep, role: .cancel) {}
        }
        .task {
            await remote.refreshOverview()
            pickDefaults()
        }
        .onChange(of: machine) { _, _ in
            pickFolder()
            pickMode()
        }
        .onChange(of: targetKind) { _, _ in pickMode() }
    }

    // MARK: Target

    private var targetSection: some View {
        Section {
            Picker(AutomationsCopy.string("automations.form.target"), selection: $targetKind) {
                if targetKind == .unknown {
                    Text(AutomationsCopy.targetKind(.unknown)).tag(AutomationTargetKind.unknown)
                }
                ForEach(targetKinds, id: \.self) { kind in
                    Text(AutomationsCopy.targetKind(kind)).tag(kind)
                        .disabled(!page.offers(kind) && automation?.target.kind != kind)
                }
            }
            switch targetKind {
            case .session: sessionFields
            case .continueSession: continueFields
            case .job: jobFields
            case .unknown: EmptyView()
            }
            if let problem = problem(.target) { fieldProblem(problem) }
        } header: {
            Text(AutomationsCopy.string("automations.form.target.header"))
        } footer: {
            let off = targetKinds.filter { !page.offers($0) }
            if !off.isEmpty {
                SettingsFooter(off.map(AutomationsCopy.targetOff).joined(separator: " "))
            } else if targetKind == .unknown {
                SettingsFooter(AutomationsCopy.string("automations.form.kept"))
            }
        }
    }

    @ViewBuilder private var sessionFields: some View {
        if machines.isEmpty {
            if remote.overview == nil {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                SettingsNotice(
                    symbol: "laptopcomputer.slash", tone: .hub.statusPending,
                    text: AutomationsCopy.string("automations.form.no_computer"),
                    action: (AutomationsCopy.string("automations.form.sessions_settings"), {
                        dismiss()
                        model.router.open(.settings(.section(.sessions)))
                    }))
            }
        } else {
            Picker(AutomationsCopy.string("automations.form.computer"), selection: $machine) {
                ForEach(machines, id: \.self) { name in
                    Label(name, systemImage: SessionsCopy.machineSymbol(name)).tag(name)
                }
            }
            Picker(AutomationsCopy.string("automations.form.folder"), selection: $folder) {
                ForEach(folders, id: \.self) { Text(verbatim: $0).tag($0) }
            }
            .disabled(folders.isEmpty)
            TextField(AutomationsCopy.string("automations.form.branch"), text: $branch, prompt: Text(verbatim: "chore/deps"))
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            if !branchIsValid {
                fieldProblem(AutomationsCopy.string("automations.form.branch.invalid"))
            }
            if agents.count > 1 || (agents.first.map { $0 != MachineAgent.claude } ?? false) {
                Picker(SessionsRemoteCopy.string("sessions.remote.agent.label"), selection: agentBinding) {
                    ForEach(agents, id: \.self) { Text(verbatim: MachineAgent.name(of: $0)).tag($0) }
                }
                .accessibilityIdentifier("AutomationAgent")
            }
            Picker(AutomationsCopy.string("automations.form.mode"), selection: $mode) {
                ForEach(sessionModes, id: \.self) { Text(AutomationsCopy.mode($0)).tag($0) }
            }
            if page.has("precheck") {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    TextField(
                        AutomationsMoreCopy.string(.precheck), text: $precheck, prompt: Text(verbatim: "git diff --quiet"),
                        axis: .vertical
                    )
                    .font(.hub.rowContext.monospaced())
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    Text(AutomationsMoreCopy.string(.precheckHelp))
                        .font(.hub.footnote)
                        .foregroundStyle(.secondary)
                    if let digest = automation?.precheckDigest, automation?.precheck == trimmedPrecheck {
                        Text(AutomationsMoreCopy.string(.precheckAccept, folder, digest))
                            .font(.hub.footnote.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder private var continueFields: some View {
        TextField(AutomationsMoreCopy.string(.sessionID), text: $sessionID, prompt: Text(verbatim: "3f2a9c1e-…"))
            .font(.hub.rowContext.monospaced())
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
        Picker(AutomationsCopy.string("automations.form.mode"), selection: $mode) {
            ForEach(modes, id: \.self) { Text(AutomationsCopy.mode($0)).tag($0) }
        }
        Text(AutomationsMoreCopy.string(.sessionIDHelp)).font(.hub.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder private var jobFields: some View {
        TextField(AutomationsCopy.string("automations.form.repo"), text: $jobRepo, prompt: Text(verbatim: "owner/name"))
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
        Picker(AutomationsCopy.string("automations.form.complexity"), selection: $complexity) {
            ForEach(complexities, id: \.self) { Text(AutomationsCopy.complexity($0)).tag($0) }
        }
    }

    // MARK: Trigger

    private var triggerSection: some View {
        Section {
            Picker(AutomationsCopy.string("automations.form.trigger"), selection: $triggerKind) {
                if triggerKind == .unknown {
                    Text(AutomationsCopy.triggerKind(.unknown)).tag(AutomationTriggerKind.unknown)
                }
                ForEach(triggerKinds, id: \.self) { kind in
                    Text(AutomationsCopy.triggerKind(kind)).tag(kind)
                        .disabled(!page.offers(kind) && automation?.trigger.kind != kind)
                }
            }
            switch triggerKind {
            case .schedule: scheduleFields
            case .github: githubFields
            case .checkFailed:
                repoField
                TextField(AutomationsCopy.string("automations.form.check"), text: $check, prompt: Text(verbatim: "test"))
                    .autocorrectionDisabled()
            case .issueLabeled:
                repoField
                TextField(AutomationsCopy.string("automations.form.label"), text: $label, prompt: Text(verbatim: "agent"))
                    .autocorrectionDisabled()
            case .webhook:
                Text(AutomationsCopy.string("automations.form.webhook"))
                    .font(.hub.rowContext)
                    .foregroundStyle(.secondary)
            case .unknown: EmptyView()
            }
            if let problem = problem(.trigger) { fieldProblem(problem) }
        } header: {
            Text(AutomationsCopy.string("automations.form.trigger.header"))
        } footer: {
            SettingsFooter(triggerFooter)
        }
    }

    @ViewBuilder private var scheduleFields: some View {
        Picker(AutomationsCopy.string("automations.form.schedule"), selection: $preset) {
            Text(AutomationsCopy.string("automations.form.preset.daily")).tag(Preset.daily)
            Text(AutomationsCopy.string("automations.form.preset.weekdays")).tag(Preset.weekdays)
            Text(AutomationsCopy.string("automations.form.preset.weekly")).tag(Preset.weekly)
            Text(AutomationsCopy.string("automations.form.preset.custom")).tag(Preset.custom)
        }
        if preset == .weekly {
            Picker(AutomationsCopy.string("automations.form.weekday"), selection: $weekday) {
                ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { Text(AutomationsCopy.weekday($0)).tag($0) }
            }
        }
        if preset == .custom {
            TextField(AutomationsCopy.string("automations.form.cron"), text: $cron, prompt: Text(verbatim: "0 3 * * *"))
                .font(.hub.rowContext.monospaced())
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            if !cron.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(AutomationsCopy.schedule(AutomationSchedule(cron: cron)))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } else {
            DatePicker(AutomationsCopy.string("automations.form.time"), selection: $time, displayedComponents: .hourAndMinute)
        }
        if page.has("grace") {
            TextField(AutomationsMoreCopy.string(.grace), text: $grace)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            Text(AutomationsMoreCopy.string(.graceHelp, page.limits.defaultGraceMinutes, page.limits.graceMinutes))
                .font(.hub.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var githubFields: some View {
        Picker(AutomationsMoreCopy.string(.event), selection: $githubEvent) {
            ForEach(AutomationGithubEvent.allCases, id: \.self) { event in
                Text(AutomationsMoreCopy.event(event)).tag(event)
                    .disabled(!page.offers(event) && githubEvent != event)
            }
        }
        githubFilter(.filterRepo, text: $githubRepo, prompt: "owner/name")
        githubFilter(.filterBranch, text: $githubBranch, prompt: "main")
        githubFilter(.filterLabel, text: $githubLabel, prompt: "agent")
        Toggle(AutomationsMoreCopy.string(.filterMine), isOn: $githubMine)
        Text(AutomationsMoreCopy.string(.filtersHelp)).font(.hub.footnote).foregroundStyle(.secondary)
    }

    private func githubFilter(_ key: AutomationsMoreCopy.Key, text: Binding<String>, prompt: String) -> some View {
        TextField(AutomationsMoreCopy.string(key), text: text, prompt: Text(verbatim: prompt))
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
    }

    /// What the target and trigger pickers offer: what the hub adds only when it says it has it.
    private var targetKinds: [AutomationTargetKind] {
        AutomationTargetKind.offered.filter { $0 != .continueSession || page.has("continue") || targetKind == $0 }
    }

    private var triggerKinds: [AutomationTriggerKind] {
        AutomationTriggerKind.offered.filter { $0 != .github || page.has("triggers") || triggerKind == $0 }
    }

    /// Picking a template fills the name, the prompt and the schedule; the target stays the user's to pick.
    private var templateBinding: Binding<String> {
        Binding(
            get: { pickedTemplate },
            set: { id in
                pickedTemplate = id
                guard let template = page.templates.first(where: { $0.id == id }) else { return }
                name = AutomationsMoreCopy.templateName(template)
                prompt = template.prompt
                triggerKind = .schedule
                switch AutomationSchedule(cron: template.cron) {
                case .daily(let hour, let minute):
                    preset = .daily
                    time = Self.clock(hour: hour, minute: minute)
                case .weekdays(let hour, let minute):
                    preset = .weekdays
                    time = Self.clock(hour: hour, minute: minute)
                case .weekly(let day, let hour, let minute):
                    preset = .weekly
                    weekday = day
                    time = Self.clock(hour: hour, minute: minute)
                case .hourly, .custom:
                    preset = .custom
                    cron = template.cron
                }
            })
    }

    private var repoField: some View {
        TextField(AutomationsCopy.string("automations.form.repo"), text: $triggerRepo, prompt: Text(verbatim: "owner/name"))
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
    }

    private var triggerFooter: String {
        var lines: [String] = []
        let off = triggerKinds.filter { !page.offers($0) }
        if off.contains(.schedule) { lines.append(AutomationsCopy.triggerOff(.schedule)) }
        if off.contains(where: { $0 != .schedule }) { lines.append(AutomationsCopy.triggerOff(.checkFailed)) }
        switch triggerKind {
        case .github: lines.append(AutomationsMoreCopy.string(.githubHelp))
        case .schedule:
            if let zone = page.timezone { lines.append(AutomationsCopy.string("automations.form.schedule.footer \(zone)")) }
            lines.append(AutomationsCopy.string("automations.form.schedule.limit \(page.limits.runsPerHour)"))
        case .checkFailed: lines.append(AutomationsCopy.string("automations.form.check_failed.footer"))
        case .issueLabeled: lines.append(AutomationsCopy.string("automations.form.issue_labeled.footer"))
        case .webhook: lines.append(AutomationsCopy.string("automations.form.webhook.footer"))
        case .unknown: lines.append(AutomationsCopy.string("automations.form.kept"))
        }
        return lines.joined(separator: " ")
    }

    private func fieldProblem(_ text: String) -> some View {
        Text(text)
            .font(.hub.footnote)
            .foregroundStyle(Color.hub.statusAttentionText)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Values

    /// The ready computers, and the one this automation names even when it is not ready now.
    private var machines: [String] {
        var names = (remote.overview?.ready ?? []).map(\.machine)
        if case .session(let current, _, _, _) = automation?.target, !current.isEmpty, !names.contains(current) {
            names.append(current)
        }
        return names
    }

    private var folders: [String] {
        var names = remote.overview?.machine(machine)?.repos.map(\.id) ?? []
        if case .session(let current, let repo, _, _) = automation?.target, current == machine, !names.contains(repo) {
            names.append(repo)
        }
        return names
    }

    private var modes: [String] { page.sessionModes.contains(mode) ? page.sessionModes : page.sessionModes + [mode] }

    /// The agents the computer has, and the one this automation names while the computer is away;
    /// none on a hub that takes no agent here.
    private var agents: [String] {
        guard page.has("agent"), capabilities.drivesOtherAgents else { return [] }
        guard let ready = remote.overview?.ready.first(where: { $0.machine == machine }) else {
            return pickedAgent.isEmpty ? [] : [pickedAgent]
        }
        return ready.startAgents(offered: true).map(\.id)
    }

    private var agent: String { agents.contains(pickedAgent) ? pickedAgent : (agents.first ?? "") }
    private var agentBinding: Binding<String> { Binding(get: { agent }, set: { pickedAgent = $0; pickMode() }) }

    /// The agent sent: none for an automation made before agents could be picked, until one is.
    private var sentAgent: String? {
        guard targetKind == .session, !agent.isEmpty, automation == nil || !pickedAgent.isEmpty else { return nil }
        return agent
    }

    /// An agent driven over ACP has no "plan" mode from Lineup.
    private var sessionModes: [String] { MachineAgent.isACP(agent) ? modes.filter { $0 != "plan" } : modes }

    private func pickMode() {
        if targetKind == .session, mode == "plan", MachineAgent.isACP(agent) { mode = "default" }
    }

    private var complexities: [String] {
        page.complexities.contains(complexity) ? page.complexities : page.complexities + [complexity]
    }

    private var trimmedBranch: String { branch.trimmingCharacters(in: .whitespaces) }
    private var branchIsValid: Bool { trimmedBranch.isEmpty || RemoteStart.isPlainBranch(trimmedBranch) }

    private var schedule: AutomationSchedule {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        switch preset {
        case .daily: return .daily(hour: hour, minute: minute)
        case .weekdays: return .weekdays(hour: hour, minute: minute)
        case .weekly: return .weekly(weekday: weekday, hour: hour, minute: minute)
        case .custom: return .custom(cron)
        }
    }

    private var target: AutomationTarget? {
        switch targetKind {
        case .session:
            guard !machine.isEmpty, !folder.isEmpty, branchIsValid else { return nil }
            return .session(machine: machine, repo: folder, branch: trimmedBranch.isEmpty ? nil : trimmedBranch, mode: mode)
        case .continueSession:
            let id = sessionID.trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty, !id.contains(where: \.isWhitespace) else { return nil }
            return .continueSession(sessionID: id, mode: mode)
        case .job:
            let repo = jobRepo.trimmingCharacters(in: .whitespaces)
            guard Self.looksLikeRepo(repo) else { return nil }
            return .job(repo: repo, complexity: complexity)
        case .unknown:
            return nil
        }
    }

    private var trimmedPrecheck: String? {
        let text = precheck.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Whether the precheck is sent: a session target on a hub that has it.
    private var sendsPrecheck: Bool { targetKind == .session && page.has("precheck") }

    private var graceValue: Int? {
        guard page.has("grace"), triggerKind == .schedule else { return nil }
        guard let minutes = Int(grace.trimmingCharacters(in: .whitespaces)), (0...page.limits.graceMinutes).contains(minutes)
        else { return nil }
        return minutes
    }

    /// A grace typed that is not a whole number of minutes in range blocks saving.
    private var graceIsValid: Bool {
        guard page.has("grace"), triggerKind == .schedule else { return true }
        return graceValue != nil
    }

    private var trigger: AutomationTrigger? {
        let repo = triggerRepo.trimmingCharacters(in: .whitespaces)
        switch triggerKind {
        case .schedule:
            let line = schedule.cron
            return line.isEmpty ? nil : .schedule(cron: line, nextAt: nil)
        case .checkFailed:
            guard Self.looksLikeRepo(repo) else { return nil }
            let name = check.trimmingCharacters(in: .whitespaces)
            return .checkFailed(repo: repo, check: name.isEmpty ? nil : name)
        case .issueLabeled:
            let name = label.trimmingCharacters(in: .whitespaces)
            guard Self.looksLikeRepo(repo), !name.isEmpty else { return nil }
            return .issueLabeled(repo: repo, label: name)
        case .webhook:
            return .webhook(url: nil)
        case .github:
            let repo = githubRepo.trimmingCharacters(in: .whitespaces)
            let branch = githubBranch.trimmingCharacters(in: .whitespaces)
            let label = githubLabel.trimmingCharacters(in: .whitespaces)
            guard repo.isEmpty || Self.looksLikeRepo(repo), branch.isEmpty || RemoteStart.isPlainBranch(branch) else {
                return nil
            }
            return .github(
                event: githubEvent, repo: repo.isEmpty ? nil : repo, branch: branch.isEmpty ? nil : branch,
                label: label.isEmpty ? nil : label, authorMe: githubMine)
        case .unknown:
            return nil
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedPrompt: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canSave: Bool {
        guard !saving, !trimmedName.isEmpty, !trimmedPrompt.isEmpty else { return false }
        if trimmedName.count > page.limits.name || trimmedPrompt.count > page.limits.prompt { return false }
        let targetOK = target != nil || (targetKind == .unknown && automation != nil)
        let triggerOK = trigger != nil || (triggerKind == .unknown && automation != nil)
        guard targetOK, triggerOK, graceIsValid else { return false }
        if sendsPrecheck, (trimmedPrecheck?.count ?? 0) > page.limits.precheck { return false }
        if automation == nil { return page.offers(targetKind) && page.offers(triggerKind) }
        return true
    }

    /// For a change, only what differs from the automation: a target or trigger a later hub
    /// added and left alone is never sent back.
    private var input: AutomationInput {
        guard let automation else {
            return AutomationInput(
                name: trimmedName, prompt: trimmedPrompt, target: target, trigger: trigger,
                precheck: sendsPrecheck ? trimmedPrecheck : nil, graceMinutes: graceValue, agent: sentAgent)
        }
        var input = AutomationInput()
        if trimmedName != automation.name { input.name = trimmedName }
        if trimmedPrompt != automation.prompt { input.prompt = trimmedPrompt }
        let agentChanged = page.has("agent") && targetKind == .session && sentAgent != automation.agent
        if let target, target != automation.target || agentChanged || (sendsPrecheck && trimmedPrecheck != automation.precheck) {
            input.target = target
            input.agent = sentAgent
            input.precheck = sendsPrecheck ? trimmedPrecheck : nil
        }
        if let trigger, trigger != Self.asSent(automation.trigger) || (graceValue != nil && graceValue != automation.graceMinutes) {
            input.trigger = trigger
            input.graceMinutes = graceValue
        }
        return input
    }

    private var isDirty: Bool {
        if automation == nil { return !trimmedName.isEmpty || !trimmedPrompt.isEmpty }
        return !input.isEmpty
    }

    private static func asSent(_ trigger: AutomationTrigger) -> AutomationTrigger {
        switch trigger {
        case .schedule(let cron, _): .schedule(cron: cron, nextAt: nil)
        case .webhook: .webhook(url: nil)
        default: trigger
        }
    }

    private static func looksLikeRepo(_ text: String) -> Bool {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && !$0.contains(where: \.isWhitespace) }
    }

    private static func clock(hour: Int, minute: Int) -> Date {
        var parts = Calendar.current.dateComponents([.year, .month, .day], from: HubClock.now)
        parts.hour = hour
        parts.minute = minute
        return Calendar.current.date(from: parts) ?? HubClock.now
    }

    private func webhookURL(_ automation: Automation) -> String? {
        if case .webhook(let url) = automation.trigger { return url }
        return nil
    }

    private func pickDefaults() {
        if machine.isEmpty { machine = machines.first ?? "" }
        pickFolder()
        pickMode()
    }

    private func pickFolder() {
        guard !folders.contains(folder) else { return }
        let ready = remote.overview?.machine(machine)
        folder = ready?.defaultRepo?.id ?? folders.first ?? ""
    }

    // MARK: Errors

    private func problem(_ field: AutomationsCopy.Field) -> String? {
        guard let error else { return nil }
        if let refused = AutomationsCopy.field(of: error) { return refused.0 == field ? refused.1 : nil }
        return field == .other ? AutomationsCopy.message(error) : nil
    }

    // MARK: Saving

    private func save() async {
        guard canSave else { return }
        let input = input
        guard automation == nil || !input.isEmpty else {
            dismiss()
            return
        }
        saving = true
        defer { saving = false }
        do throws(APIError) {
            let client = model.repository.client
            let answer: AutomationResponse =
                if let automation {
                    try await client.send(Routes.Automations.update(automation.id, input))
                } else {
                    try await client.send(Routes.Automations.create(input, idempotencyKey: key))
                }
            error = nil
            if let secret = answer.webhookSecret {
                withAnimation { shownSecret = (answer.automation, secret) }
                return
            }
            saved(answer.automation)
            dismiss()
            if automation == nil {
                model.toasts.show(ToastItem(AutomationsCopy.string("automations.made"), symbol: "power", symbolColor: .hub.statusOk))
            }
        } catch {
            withAnimation { self.error = error }
        }
    }
}
