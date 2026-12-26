import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// One automation (hub-api.md §34): what it does, where and when, its switch, its webhook, and
/// its last runs newest first, each opening its session or its pull request. Run now, change,
/// pause or resume, and delete after a confirmation.
struct AutomationDetailScreen: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var detail: AutomationDetail?
    @State private var page: AutomationsPage?
    @State private var error: APIError?
    @State private var problem: String?
    @State private var editing = false
    @State private var deleting = false
    @State private var renewing = false
    @State private var running = false
    @State private var working = false
    @State private var newSecretPending = false
    @State private var gone = false
    @State private var secret: String?
    /// One key per tap of "Run now" until it went through, so a retry starts one run.
    @State private var runKey = UUID().uuidString.lowercased()

    var body: some View {
        Form {
            if let error {
                Section {
                    if let words = AutomationsCopy.refusal(error) {
                        SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: words)
                    } else {
                        SettingsErrorRow(error: error) {
                            self.error = nil
                            Task { await load() }
                        }
                    }
                }
            }
            if gone {
                Section { Text(AutomationsCopy.string("automations.gone")).foregroundStyle(.secondary) }
            } else if let detail {
                if let problem {
                    Section {
                        SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusAttention, text: problem)
                    }
                }
                headerSection(detail.automation)
                if case .webhook = detail.automation.trigger { webhookSection(detail.automation) }
                promptSection(detail.automation)
                runsSection(detail)
            } else if error == nil {
                Section {
                    ForEach(0..<3, id: \.self) { SkeletonRow(seed: $0, density: .compact).shimmering() }
                }
            }
        }
        .settingsForm()
        .navigationTitle(detail?.automation.name ?? AutomationsCopy.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { if let detail, !gone { toolbar(detail.automation) } }
        .task(id: id) { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $editing) {
            if let automation = detail?.automation {
                NavigationStack {
                    AutomationFormView(automation: automation, page: page ?? AutomationsPage()) { saved in
                        detail?.automation = saved
                        AutomationsChanges.shared.changed()
                        Task { await load() }
                    }
                }
            }
        }
        .sheet(isPresented: showsSecret) {
            NavigationStack {
                WebhookSecretView(url: webhookURL, secret: secret ?? "") { secret = nil }
            }
            #if os(macOS)
            .frame(minWidth: 480, minHeight: 420)
            #endif
        }
        .confirmationDialog(
            AutomationsCopy.string("automations.delete.title \(detail?.automation.name ?? "")"), isPresented: $deleting,
            titleVisibility: .visible
        ) {
            Button(CommonCopy.delete, role: .destructive) { Task { await delete() } }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: {
            Text(AutomationsCopy.string("automations.delete.message"))
        }
        .confirmationDialog(
            AutomationsCopy.string("automations.secret.renew.title \(detail?.automation.name ?? "")"), isPresented: $renewing,
            titleVisibility: .visible
        ) {
            Button(AutomationsCopy.string("automations.secret.renew"), role: .destructive) { Task { await renewSecret() } }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: {
            Text(AutomationsCopy.string("automations.secret.renew.message"))
        }
    }

    // MARK: Sections

    private func headerSection(_ automation: Automation) -> some View {
        Section {
            Toggle(isOn: enabledBinding) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(AutomationsCopy.string(automation.enabled ? "automations.detail.on" : "automations.detail.off"))
                        .font(.hub.rowTitle)
                    if automation.enabled, let next = automation.trigger.nextAt {
                        Text(AutomationsCopy.string("automations.row.next \(AutomationsCopy.moment(next))"))
                            .font(.hub.rowContext)
                            .foregroundStyle(.secondary)
                    } else if !automation.enabled {
                        Text(AutomationsCopy.string("automations.detail.off.text"))
                            .font(.hub.rowContext)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .tint(Color.hub.tint)
            LabeledContent {
                Text(AutomationsCopy.target(automation.target)).multilineTextAlignment(.trailing)
            } label: {
                Label(AutomationsCopy.string("automations.form.target.header"), systemImage: AutomationsCopy.targetSymbol(automation.target))
            }
            if let agent = automation.agent {
                LabeledContent(SessionsRemoteCopy.string("sessions.remote.agent.label"), value: MachineAgent.name(of: agent))
            }
            if case .session(_, _, _, let mode) = automation.target {
                LabeledContent(AutomationsCopy.string("automations.form.mode"), value: AutomationsCopy.mode(mode))
            }
            if case .continueSession(_, let mode) = automation.target {
                LabeledContent(AutomationsCopy.string("automations.form.mode"), value: AutomationsCopy.mode(mode))
            }
            if case .job(_, let complexity) = automation.target {
                LabeledContent(AutomationsCopy.string("automations.form.complexity"), value: AutomationsCopy.complexity(complexity))
            }
            if let precheck = automation.precheck {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(AutomationsMoreCopy.string(.precheckIn)).font(.hub.rowTitle)
                    Text(verbatim: precheck).font(.hub.rowContext.monospaced()).textSelection(.enabled)
                    if let digest = automation.precheckDigest, case .session(_, let repo, _, _) = automation.target {
                        Text(AutomationsMoreCopy.string(.precheckAccept, repo, digest))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if case .schedule = automation.trigger, let grace = AutomationsCopy.grace(automation.graceMinutes) {
                Text(grace).foregroundStyle(.secondary)
            }
            LabeledContent {
                Text(AutomationsCopy.trigger(automation.trigger)).multilineTextAlignment(.trailing)
            } label: {
                Label(
                    AutomationsCopy.string("automations.form.trigger.header"),
                    systemImage: AutomationsCopy.triggerSymbol(automation.trigger.kind))
            }
        } footer: {
            if automation.trigger.isEvent {
                SettingsFooter(AutomationsCopy.string("automations.form.event_asks"))
            } else if case .schedule = automation.trigger, let zone = page?.timezone {
                SettingsFooter(AutomationsCopy.string("automations.form.schedule.footer \(zone)"))
            }
        }
        .font(.hub.rowContext)
    }

    private func webhookSection(_ automation: Automation) -> some View {
        Section {
            if let url = webhookURL {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Text(verbatim: url)
                        .font(.hub.rowContext.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(CommonCopy.copy, systemImage: "doc.on.doc") { Clipboard.copy(url) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .accessibilityLabel(AutomationsCopy.string("automations.secret.copy.url"))
                }
            }
            Button(AutomationsCopy.string("automations.secret.renew"), systemImage: "key") { renewing = true }
                .disabled(working && !newSecretPending)
                .showsProgress(newSecretPending, expecting: .quick)
        } header: {
            Text(AutomationsCopy.string("automations.secret.url"))
        } footer: {
            SettingsFooter(AutomationsCopy.string("automations.detail.webhook.footer"))
        }
    }

    private func promptSection(_ automation: Automation) -> some View {
        Section {
            Text(automation.prompt)
                .font(.hub.rowContext)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text(AutomationsCopy.string("automations.form.prompt"))
        }
    }

    private func runsSection(_ detail: AutomationDetail) -> some View {
        Section {
            if detail.runs.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(AutomationsCopy.string("automations.runs.empty"))
                        .font(.hub.rowContext)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    runNowButton.buttonStyle(.bordered)
                }
                .padding(.vertical, Spacing.xxs)
            }
            ForEach(detail.runs) { run in
                AutomationRunRow(
                    run: run, target: detail.automation.target,
                    openSession: { model.router.push(.sessions(.transcript(id: $0, message: nil))) },
                    openLink: { openURL($0) })
            }
        } header: {
            Text(AutomationsCopy.string("automations.runs"))
        } footer: {
            if !detail.runs.isEmpty { SettingsFooter(AutomationsCopy.string("automations.runs.footer")) }
        }
    }

    private var runNowButton: some View {
        Button { Task { await runNow() } } label: {
            PendingLabel(AutomationsCopy.string("automations.run_now"), systemImage: "play.fill")
        }
        .disabled(running || working)
        .pendingFeedback(running, expecting: .quick)
        .accessibilityIdentifier("RunAutomationNow")
    }

    @ToolbarContentBuilder
    private func toolbar(_ automation: Automation) -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) { runNowButton }
        ToolbarItem(placement: .secondaryAction) {
            Menu {
                Button(CommonCopy.edit, systemImage: "pencil") { editing = true }
                if automation.enabled {
                    Button(AutomationsCopy.string("automations.pause"), systemImage: "pause") { Task { await setEnabled(false) } }
                } else {
                    Button(AutomationsCopy.string("automations.resume"), systemImage: "play") { Task { await setEnabled(true) } }
                }
                Button(CommonCopy.delete, systemImage: "trash", role: .destructive) { deleting = true }
            } label: {
                Label(CommonCopy.more, systemImage: "ellipsis.circle")
            }
            .disabled(working)
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding { detail?.automation.enabled ?? false } set: { on in Task { await setEnabled(on) } }
    }

    private var showsSecret: Binding<Bool> {
        Binding { secret != nil } set: { if !$0 { secret = nil } }
    }

    private var webhookURL: String? {
        if case .webhook(let url) = detail?.automation.trigger { return url }
        return nil
    }

    // MARK: Hub

    private var client: any HubClientProtocol { model.repository.client }

    private func load() async {
        do throws(APIError) {
            detail = try await client.send(Routes.Automations.detail(id))
            error = nil
        } catch {
            if case .notFound = error, detail != nil { gone = true } else { self.error = error }
        }
        if page == nil, let list = try? await client.send(Routes.Automations.list()) { page = list }
    }

    /// On and off show at once; a refusal puts the switch back and the toast says why.
    private func setEnabled(_ on: Bool) async {
        guard let before = detail?.automation, before.enabled != on else { return }
        var wanted = before
        wanted.enabled = on
        let outcome = await model.repository.mutate(
            before.name, Routes.Automations.setEnabled(id, on), queues: false,
            apply: { detail?.automation = wanted }, rollback: { detail?.automation = before },
            settle: { detail?.automation = $0.automation }, reason: { AutomationsCopy.refusal($0) })
        if !outcome.isRolledBack { AutomationsChanges.shared.changed() }
    }

    private func runNow() async {
        running = true
        problem = nil
        defer { running = false }
        do throws(APIError) {
            let run = try await client.send(Routes.Automations.run(id, idempotencyKey: runKey)).run
            runKey = UUID().uuidString.lowercased()
            withAnimation {
                detail?.runs.insert(run, at: 0)
                detail?.automation.lastRun = run
            }
            AutomationsChanges.shared.changed()
            model.toasts.show(ToastItem(AutomationsCopy.string("automations.run_now.done"), symbol: "play.circle", symbolColor: .hub.statusOk))
        } catch {
            withAnimation { problem = AutomationsCopy.message(error) }
        }
    }

    private func renewSecret() async {
        working = true
        newSecretPending = true
        problem = nil
        defer {
            working = false
            newSecretPending = false
        }
        do throws(APIError) {
            secret = try await client.send(Routes.Automations.newWebhookSecret(id)).webhookSecret
        } catch {
            withAnimation { problem = AutomationsCopy.message(error) }
        }
    }

    private func delete() async {
        working = true
        problem = nil
        defer { working = false }
        do throws(APIError) {
            _ = try await client.send(Routes.Automations.delete(id))
        } catch {
            withAnimation { problem = AutomationsCopy.message(error) }
            return
        }
        gone = true
        AutomationsChanges.shared.changed()
        model.toasts.show(ToastItem(AutomationsCopy.string("automations.deleted"), symbol: "trash", symbolColor: .hub.statusOk))
    }
}

/// A run: when and why it started, the "event" mark when what started it came from outside,
/// the facts it was given, where it stands, and the way to its session or pull request.
struct AutomationRunRow: View {
    let run: AutomationRun
    let target: AutomationTarget
    let openSession: (String) -> Void
    let openLink: (URL) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            StatusGlyph(AutomationsCopy.status(run.state))
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                    Text(run.at.map(AutomationsCopy.moment) ?? AutomationsCopy.cause(run.cause))
                        .font(.hub.rowTitle)
                    if run.tainted {
                        Text(AutomationsCopy.string("automations.run.event"))
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, Spacing.xs)
                            .background(Capsule().fill(Color.hub.statusPending.opacity(0.16)))
                            .foregroundStyle(Color.hub.statusPendingText)
                            .accessibilityLabel(AutomationsCopy.string("automations.run.event.a11y"))
                    }
                    Spacer(minLength: Spacing.s)
                    Text(AutomationsCopy.state(run.state))
                        .font(.hub.rowContext.weight(.semibold))
                        .foregroundStyle(AutomationsCopy.status(run.state).textColor)
                }
                Text(causeLine)
                    .font(.hub.rowContext)
                    .foregroundStyle(.secondary)
                if let facts = run.event.flatMap(AutomationsCopy.facts) {
                    Text(verbatim: facts)
                        .font(.hub.rowContext.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(run.status == .refused ? Color.hub.statusAttentionText : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let extra = run.note {
                    Text(extra).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let usage = run.result.usage {
                    Text(AutomationsMoreCopy.usage(usage))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityHint(AutomationsMoreCopy.string(.usageHelp))
                }
                if let reply = run.result.lastReply {
                    DisclosureGroup(AutomationsMoreCopy.string(.lastReply)) {
                        Text(reply)
                            .font(.footnote)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.footnote)
                }
                actions
            }
        }
        .padding(.vertical, Spacing.xxs)
    }

    /// "Event · asks before acting", "Schedule · Accept edits".
    private var causeLine: String {
        var parts = [AutomationsCopy.cause(run.cause)]
        if let mode = run.mode { parts.append(AutomationsCopy.mode(mode)) }
        return parts.joined(separator: " · ")
    }

    private var note: String? {
        if run.status == .refused || run.status == .skipped { return AutomationsCopy.refusal(run) }
        if let held = run.result.held, run.state == .queued, let words = AutomationsCopy.held(held) { return words }
        return run.result.detail ?? run.detail
    }

    @ViewBuilder private var actions: some View {
        let session = run.result.sessionID
        let link = run.result.pullRequest
        if session != nil || link != nil {
            HStack(spacing: Spacing.m) {
                if let session {
                    Button(AutomationsCopy.string("automations.run.open_session"), systemImage: "text.bubble") { openSession(session) }
                }
                if let link {
                    Button(AutomationsCopy.string("automations.run.open_pr"), systemImage: "arrow.up.right.square") { openLink(link) }
                }
            }
            .font(.hub.rowContext.weight(.semibold))
            .buttonStyle(.borderless)
            .padding(.top, Spacing.xxs)
        }
    }
}
