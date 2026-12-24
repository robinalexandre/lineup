import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of a session's workers (`SessionWorkers.xcstrings`).
enum SessionWorkersCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "SessionWorkers", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func named(_ key: String) -> String { string(String.LocalizationValue(key)) }

    static func title(_ text: String?) -> String {
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? SessionsCopy.string("sessions.session.untitled") : text
    }

    /// "3 workers · 1 au travail".
    static func line(running: Int, total: Int) -> String {
        let count = string("count \(total)")
        return running > 0 ? "\(count) · \(string("working \(running)"))" : count
    }

    /// Where a worker stands, and why when it ended without a report.
    static func state(_ worker: SessionWorker) -> String {
        if worker.state == .running, worker.isQueued { return string("state.queued") }
        if worker.state == .silent || worker.state == .stopped, let ended = worker.ended, ended != .ended, ended != .unknown {
            return named("ended.\(ended.rawValue)")
        }
        return named("state.\(worker.state == .unknown ? WorkerState.stopped.rawValue : worker.state.rawValue)")
    }

    static func runner(_ machine: WorkersSettings.Machine) -> String? {
        switch machine.runner {
        case .none: string("settings.none")
        case .needsUpdate: string("settings.needs_update")
        case .offline where machine.allowed != false: string("settings.offline")
        case .ready, .offline, .unknown: machine.allowed == false ? string("settings.denied") : nil
        }
    }
}

/// The worker dock above a session's transcript (DESIGN §6.7), built like the sub-agents strip:
/// the session that started this one, then one line that says how many workers it started, opening
/// in place each with its state, its report and a way to stop it. A report is another agent's
/// text: shown as plain text.
struct SessionWorkersStrip: View {
    let sessionID: String
    /// What the list says of it: a change reads the dock again.
    let count: SessionWorkerCount?

    @Environment(SessionWorkersStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = SessionsLaunch.workers
    @State private var stopping = false

    private struct Reading: Hashable {
        let session: String
        let count: SessionWorkerCount?
    }

    var body: some View {
        Group {
            if let dock = store.dock(sessionID), !dock.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    if let coordinator = dock.coordinator { from(coordinator) }
                    if !dock.workers.isEmpty {
                        head(dock)
                        if expanded { list(dock).transition(.opacity) }
                    }
                }
                .frame(maxWidth: HubSize.readingWidth + 2 * Spacing.l, alignment: .leading)
                .frame(maxWidth: .infinity)
                .background(.bar)
                .overlay(alignment: .bottom) { Divider() }
            }
        }
        .task(id: Reading(session: sessionID, count: count)) { await store.follow(sessionID) }
    }

    private func from(_ coordinator: WorkersDock.Coordinator) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Text(SessionWorkersCopy.string("from"))
                .foregroundStyle(Color.hub.rowSecondary)
            Button(SessionWorkersCopy.title(coordinator.title)) {
                router.open(TranscriptTarget.session(coordinator.id).route)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .lineLimit(1)
        }
        .font(.hub.meta)
        .padding(.horizontal, Spacing.l)
        .frame(minHeight: HubSize.touchTarget)
        .accessibilityIdentifier("SessionWorkerCoordinator")
    }

    private func head(_ dock: WorkersDock) -> some View {
        let line = SessionWorkersCopy.line(running: dock.running, total: dock.total)
        return Button {
            withAnimation(HubMotion.adapted(.easeOut(duration: 0.2), reduceMotion: reduceMotion)) { expanded.toggle() }
        } label: {
            HStack(spacing: Spacing.s) {
                StatusGlyph(dock.workers.map(\.state.workStatus).min() ?? .idle)
                    .accessibilityHidden(true)
                Text(SessionWorkersCopy.string("title"))
                    .font(.hub.rowTitle)
                Text(line)
                    .font(.hub.meta)
                    .monospacedDigit()
                    .foregroundStyle(Color.hub.rowSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.hub.rowSecondary)
                    .rotationEffect(.degrees(expanded ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.s)
            .frame(minHeight: HubSize.touchTarget)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(SessionWorkersCopy.string("title")), \(line)"))
        .accessibilityHint(Text(SessionWorkersCopy.string(expanded ? "hide" : "show")))
        .accessibilityIdentifier("SessionWorkersStrip")
    }

    private func list(_ dock: WorkersDock) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(dock.workers) { worker in
                    SessionWorkerRow(worker: worker, isStopping: stopping) {
                        router.open(TranscriptTarget.session(worker.id).route)
                    } stop: {
                        stop(worker.id)
                    }
                }
                if dock.workers.count(where: { $0.state.isAtWork }) > 1 {
                    Button(SessionWorkersCopy.string("stop.all"), role: .destructive) { stop(nil) }
                        .buttonStyle(.borderless)
                        .font(.hub.rowContext)
                        .disabled(stopping)
                        .frame(minHeight: HubSize.touchTarget)
                }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, Spacing.s)
        }
        .frame(maxHeight: 260)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func stop(_ worker: String?) {
        stopping = true
        Task {
            defer { stopping = false }
            do throws(APIError) {
                try await store.stop(sessionID, worker: worker)
                toasts.show(
                    ToastItem(SessionWorkersCopy.string(worker == nil ? "stopped.all" : "stopped"), symbol: "stop.circle", duration: 3))
            } catch {
                toasts.show(ToastItem(SessionsRemoteCopy.message(for: error), symbol: "exclamationmark.triangle", duration: 4))
            }
        }
    }
}

/// One worker: its state, what it was asked, its branch, and its report on demand.
struct SessionWorkerRow: View {
    let worker: SessionWorker
    let isStopping: Bool
    let open: () -> Void
    let stop: () -> Void

    @ScaledMetric(relativeTo: .body) private var capHalf: CGFloat = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.s) {
                openButton
                if worker.state.isAtWork {
                    Button(SessionWorkersCopy.string("stop"), role: .destructive, action: stop)
                        .buttonStyle(.borderless)
                        .font(.hub.rowContext)
                        .disabled(isStopping)
                        .accessibilityLabel(Text(SessionWorkersCopy.string("stop \(SessionWorkersCopy.title(worker.title))")))
                        .accessibilityIdentifier("SessionWorkerStop")
                }
            }
            if let report = worker.report {
                DisclosureGroup(SessionWorkersCopy.string(worker.isQuestion ? "question" : "report")) {
                    Text(SessionsCopy.redacted(report))
                        .font(.hub.rowContext)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, Spacing.xs)
                }
                .font(.hub.rowContext)
                .foregroundStyle(Color.hub.rowSecondary)
                .padding(.leading, SessionsMetrics.treeIndent + Spacing.s)
                .padding(.bottom, Spacing.s)
            }
        }
    }

    private var openButton: some View {
        let title = SessionWorkersCopy.title(worker.title)
        return Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                StatusGlyph(worker.state.workStatus)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + capHalf }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(SessionsCopy.redacted(title))
                        .font(.hub.rowTitle)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(meta)
                        .font(.hub.meta)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if worker.there {
                    Image(systemName: "chevron.forward")
                        .font(.hub.kicker)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, Spacing.s)
            .frame(minHeight: HubSize.touchTarget)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!worker.there)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(SessionWorkersCopy.string("open \(title)")))
        .accessibilityValue(Text(meta))
        .accessibilityIdentifier("SessionWorkerRow")
    }

    /// "Au travail · Codex · worker/9c1e0000".
    private var meta: String {
        var parts = [SessionWorkersCopy.state(worker)]
        if let agent = worker.agent, agent != MachineAgent.claude { parts.append(MachineAgent.name(of: agent)) }
        if let branch = worker.branch { parts.append(branch) }
        if !worker.there { parts.append(SessionWorkersCopy.string("gone")) }
        return parts.joined(separator: " · ")
    }
}

/// Réglages › Sessions, "Workers": the computers where a session may start others, and the limits.
struct SessionWorkersSettingsSection: View {
    @Environment(SessionWorkersStore.self) private var store
    @Environment(HubCapabilities.self) private var capabilities
    @State private var problem: String?
    /// What the steppers show until the hub answered.
    @State private var drafts: [WorkerLimit: Int] = [:]

    var body: some View {
        if capabilities.runsSessionWorkers {
            Section {
                if let settings = store.settings {
                    if settings.machines.isEmpty {
                        Text(SessionsRemoteCopy.string("sessions.remote.settings.empty"))
                            .font(.hub.rowContext)
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                    ForEach(settings.machines) { row($0) }
                    if !settings.machines.isEmpty {
                        ForEach(WorkerLimit.allCases, id: \.self) { stepper($0, settings) }
                    }
                } else if let error = store.settingsError {
                    Text(SessionsRemoteCopy.message(for: error))
                        .font(.hub.rowContext)
                        .foregroundStyle(Color.hub.rowSecondary)
                } else {
                    ProgressView()
                }
                if let problem {
                    Text(SessionsRemoteCopy.markdown(problem))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.statusAttentionText)
                        .accessibilityIdentifier("SessionWorkersProblem")
                }
            } header: {
                Text(SessionWorkersCopy.string("settings.header"))
            } footer: {
                Text(SessionWorkersCopy.string("settings.footer"))
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            .task { await store.refreshSettings() }
            .task(id: drafts) { await saveLimits() }
        }
    }

    private func row(_ machine: WorkersSettings.Machine) -> some View {
        Toggle(isOn: Binding(get: { machine.enabled }, set: { change(.machine(machine.machine, enabled: $0)) })) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.s) {
                    Image(systemName: SessionsCopy.machineSymbol(machine.machine))
                        .foregroundStyle(Color.hub.rowSecondary)
                        .accessibilityHidden(true)
                    Text(machine.machine).font(.hub.rowTitle)
                }
                if let why = SessionWorkersCopy.runner(machine) {
                    Text(SessionsRemoteCopy.markdown(why))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                Text([SessionWorkersCopy.string("settings.toggle \(machine.machine)"), SessionWorkersCopy.runner(machine)]
                    .compactMap { $0 }.joined(separator: ", ")))
        }
        .disabled(store.switching.contains(machine.machine))
        .accessibilityIdentifier("SessionWorkers.\(machine.machine)")
    }

    private func stepper(_ limit: WorkerLimit, _ settings: WorkersSettings) -> some View {
        let value = drafts[limit] ?? settings.value(limit)
        return Stepper(value: Binding(get: { value }, set: { drafts[limit] = $0 }), in: settings.range(limit)) {
            HStack {
                Text(SessionWorkersCopy.named("settings.\(limit.rawValue)"))
                Spacer(minLength: Spacing.s)
                Text(value, format: .number).monospacedDigit().foregroundStyle(Color.hub.rowSecondary)
            }
        }
        .accessibilityValue(Text(value, format: .number))
    }

    private func change(_ change: WorkersChange) {
        problem = nil
        Task { await send(change) }
    }

    @discardableResult
    private func send(_ change: WorkersChange) async -> Bool {
        do throws(APIError) {
            try await store.change(change)
            return true
        } catch {
            if error != .cancelled { problem = SessionsRemoteCopy.message(for: error) }
            return false
        }
    }

    /// Once the steppers rest: a limit the hub refuses goes back to what it was.
    private func saveLimits() async {
        guard !drafts.isEmpty else { return }
        do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
        problem = nil
        let waiting = drafts
        // Not this view task: `drafts` changing would cancel the request half way.
        Task {
            for (limit, value) in waiting.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                await send(.limit(limit, value))
                if drafts[limit] == value { drafts[limit] = nil }
            }
        }
    }
}
