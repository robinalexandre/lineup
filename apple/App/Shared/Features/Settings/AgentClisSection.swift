import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of a computer's agents (`AgentClis.xcstrings`).
enum AgentClisCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "AgentClis", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func named(_ key: String) -> String { string(String.LocalizationValue(key)) }

    static func name(_ agent: String) -> String {
        switch agent {
        case "claude": "Claude Code"
        case "codex": "Codex"
        // Gemini CLI, OpenCode, GitHub Copilot CLI and Cursor CLI (runner 1.23); else the hub's id.
        default: MachineAgent.name(of: agent)
        }
    }

    private static let abilities = ["live", "plan", "auto", "images", "shell", "questions", "prompts", "remote_control", "compact"]

    static func abilityLine(_ supports: [String]) -> String? {
        let labels = abilities.filter(supports.contains).map { named("agentclis.ability.\($0)") }
        return labels.isEmpty ? nil : string("agentclis.can \(labels.joined(separator: ", "))")
    }

    /// An update that did not happen, in words; a code this app does not know reads as a generic line.
    static func failure(_ request: AgentCliRequest) -> String? {
        guard request.state.isFailure else { return nil }
        let code = request.state == .expired ? "expired" : (request.code ?? "")
        let known = ["update_off", "unsupported", "not_installed", "busy", "timeout", "failed", "error", "expired"]
        return named("agentclis.failure.\(known.contains(code) ? code : "other")")
    }

    static func checkLine(_ check: DoctorCheck) -> String {
        let subject = check.subject ?? ""
        let parts = subject.split(separator: ":", maxSplits: 1).map(String.init)
        switch check.kind {
        case "git": return string("agentclis.check.git")
        case "disk":
            guard let mb = check.value else { return string("agentclis.check.disk.unknown") }
            return string("agentclis.check.disk \(ByteCountFormatter.string(fromByteCount: Int64(mb) * 1_048_576, countStyle: .file))")
        case "agent_signed_in": return string("agentclis.check.agent \(name(subject))")
        case "tool": return string("agentclis.check.tool \(parts.last ?? subject) \(parts.first ?? "")")
        default: return string("agentclis.check.setup \(subject)")
        }
    }

    /// How to fix a check that is not ok; `nil` for one that is.
    static func fixLine(_ check: DoctorCheck) -> String? {
        guard check.status != .ok else { return nil }
        let subject = check.subject ?? ""
        switch check.kind {
        case "git": return string("agentclis.fix.git")
        case "disk": return string("agentclis.fix.disk")
        case "agent_signed_in": return named(subject == "claude" ? "agentclis.fix.agent.claude" : "agentclis.fix.agent.codex")
        case "tool": return string("agentclis.fix.tool \(subject.split(separator: ":").last.map(String.init) ?? subject)")
        case "setup_script": return string("agentclis.fix.setup")
        default: return nil
        }
    }
}

/// A computer's page › Agents (hub-api.md §8.18): the programs its runner found with their
/// version, the latest one, whether each is signed in and what each can do from the app; "Update"
/// runs the agent's own update command (a trusted app, a computer that allows it); "Run checks";
/// and the runner's redacted connection log.
struct AgentClisSections: View {
    let machine: String
    @Environment(AgentClisStore.self) private var store
    @State private var asking: AgentCli?
    @State private var showsLog = false
    @State private var problem: String?
    private let ages = RelativeAge()

    var body: some View {
        Group {
            if let view = store.view(for: machine) {
                agents(view)
                if !view.checks.isEmpty { checks(view) }
                log(view)
            } else if let error = store.failure(for: machine) {
                Section(AgentClisCopy.string("agentclis.title")) {
                    Text(SessionsRemoteCopy.message(for: error)).font(.hub.rowContext).foregroundStyle(Color.hub.rowSecondary)
                }
            }
        }
        .task { await store.open(machine: machine) }
        .confirmationDialog(
            asking.map { AgentClisCopy.string("agentclis.update.title \(AgentClisCopy.name($0.id))") } ?? "",
            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible, presenting: asking
        ) { agent in
            Button(AgentClisCopy.string("agentclis.update")) { update(agent) }
        } message: { _ in
            Text(AgentClisCopy.string("agentclis.update.message"))
        }
    }

    private func agents(_ view: AgentClis) -> some View {
        Section {
            ForEach(notices(view), id: \.self) { line in
                Text(SessionsRemoteCopy.markdown(line)).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let reported = view.reportedAt {
                Text(AgentClisCopy.string("agentclis.reported \(ages.ago(reported, now: HubClock.now))"))
                    .font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            } else {
                Text(AgentClisCopy.string("agentclis.never")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(view.clis) { cli in row(cli, view: view) }
            if let problem {
                Text(problem).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
            }
            action("agentclis.refresh", symbol: "arrow.clockwise", view: view, kind: "scan", ask: "refresh")
            action("agentclis.doctor", symbol: "checkmark.shield", view: view, kind: "doctor", ask: "doctor")
        } header: {
            Text(AgentClisCopy.string("agentclis.title"))
        } footer: {
            SettingsFooter(AgentClisCopy.string("agentclis.footer"))
        }
        .accessibilityIdentifier("AgentClis.\(machine)")
    }

    private func notices(_ view: AgentClis) -> [String] {
        var lines: [String] = []
        if view.runner == .needsUpdate { lines.append(AgentClisCopy.named("agentclis.notice.needs_update")) }
        if view.runner == .offline { lines.append(AgentClisCopy.named("agentclis.notice.offline")) }
        if view.update == .off { lines.append(AgentClisCopy.named("agentclis.notice.updates_off")) }
        if view.auto == .on { lines.append(AgentClisCopy.named("agentclis.notice.auto")) }
        return lines
    }

    private func row(_ cli: AgentCli, view: AgentClis) -> some View {
        let request = view.request("update", target: cli.id)
        let working = request?.state.isWaiting == true
        var facts: [String] = []
        if cli.installed {
            facts.append(cli.version.map { AgentClisCopy.string("agentclis.version \($0)") } ?? AgentClisCopy.string("agentclis.version.unknown"))
            if cli.outdated == true, let latest = cli.latest { facts.append(AgentClisCopy.string("agentclis.latest \(latest)")) }
            if let outdated = cli.outdated {
                facts.append(AgentClisCopy.string(outdated ? "agentclis.behind" : "agentclis.up_to_date"))
            }
            // An ACP agent older than the release Lineup drives is not run from the app (runner 1.23).
            if cli.meetsMinimum == false, let minimum = cli.minimum {
                facts.append(AgentClisCopy.string("agentclis.below_minimum \(minimum)"))
            }
            switch cli.signedIn {
            case true?: facts.append(AgentClisCopy.string("agentclis.signed_in"))
            case false?: facts.append(AgentClisCopy.string("agentclis.signed_out"))
            case nil: facts.append(AgentClisCopy.string("agentclis.signin_unknown"))
            }
        } else {
            facts.append(AgentClisCopy.string("agentclis.not_installed"))
        }
        return VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(AgentClisCopy.name(cli.id)).font(.hub.rowTitle)
            Text(facts.joined(separator: " · ")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            if let line = AgentClisCopy.abilityLine(cli.supports) {
                Text(line).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            }
            if cli.installed, !cli.canUpdate {
                Text(AgentClisCopy.string("agentclis.no_update_command")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            }
            if let request, let failed = AgentClisCopy.failure(request) {
                Text(failed).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
            } else if request?.state == .done {
                Text(AgentClisCopy.string("agentclis.updated")).font(.hub.footnote)
            }
            if cli.installed, cli.canUpdate {
                if working {
                    ProgressView().controlSize(.small)
                } else {
                    Button(AgentClisCopy.string("agentclis.update")) { asking = cli }
                        .disabled(!view.canAsk || view.update == .off)
                        .frame(minHeight: 44, alignment: .leading)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func action(_ title: String.LocalizationValue, symbol: String, view: AgentClis, kind: String, ask: String) -> some View {
        let waiting = view.request(kind)?.state.isWaiting == true
        return Button {
            run { () async throws(APIError) in try await store.ask(machine: machine, ask) }
        } label: {
            HStack {
                Label(AgentClisCopy.string(title), systemImage: symbol)
                if waiting {
                    Spacer()
                    ProgressView().controlSize(.small)
                }
            }
        }
        .disabled(!view.canAsk || waiting)
        .frame(minHeight: 44, alignment: .leading)
    }

    private func checks(_ view: AgentClis) -> some View {
        Section {
            ForEach(view.checks) { check in
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Label(
                        AgentClisCopy.checkLine(check),
                        systemImage: check.status == .ok ? "checkmark.circle" : (check.status == .fail ? "xmark.octagon" : "exclamationmark.triangle"))
                    if let fix = AgentClisCopy.fixLine(check) {
                        Text(fix).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if view.checks.allSatisfy({ $0.status == .ok }) {
                Text(AgentClisCopy.string("agentclis.all_good")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            }
        } header: {
            Text(AgentClisCopy.string("agentclis.checks.title"))
        } footer: {
            if let checked = view.checkedAt {
                SettingsFooter(AgentClisCopy.string("agentclis.checked \(ages.ago(checked, now: HubClock.now))"))
            }
        }
    }

    private func log(_ view: AgentClis) -> some View {
        Section {
            Button {
                showsLog.toggle()
                if showsLog { run { () async throws(APIError) in try await store.ask(machine: machine, "log") } }
            } label: {
                Label(AgentClisCopy.string(showsLog ? "agentclis.log.hide" : "agentclis.log.show"), systemImage: "text.alignleft")
            }
            .disabled(!view.canAsk && !showsLog)
            .frame(minHeight: 44, alignment: .leading)
            if showsLog {
                Text(view.log.isEmpty ? AgentClisCopy.string("agentclis.log.empty") : view.log.joined(separator: "\n"))
                    .font(.system(.footnote, design: .monospaced)).foregroundStyle(Color.hub.rowSecondary)
                    .textSelection(.enabled)
                    .accessibilityLabel(AgentClisCopy.string("agentclis.log.title"))
            }
        } footer: {
            if showsLog { SettingsFooter(AgentClisCopy.string("agentclis.log.hint")) }
        }
    }

    private func update(_ agent: AgentCli) {
        run { () async throws(APIError) in try await store.update(machine: machine, agent: agent.id) }
    }

    private func run(_ work: @escaping @MainActor () async throws(APIError) -> Void) {
        problem = nil
        Task {
            do throws(APIError) { try await work() } catch {
                problem = SessionsRemoteCopy.message(for: error)
            }
        }
    }
}
