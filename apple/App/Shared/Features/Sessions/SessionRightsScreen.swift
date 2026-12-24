import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// "Droits accordés" (DESIGN §6.7): what the latest run from the app may do in its folder and
/// what runs by itself there, each with the file it comes from. A headless run applies the
/// folder's Claude Code settings with no trust prompt, so this page is where they are seen.
struct SessionRightsScreen: View {
    let sessionID: String

    @Environment(SessionsRemoteStore.self) private var remote
    private let ages = RelativeAge()

    private var state: Loadable<SessionRightsReport> { remote.rights(for: sessionID) }

    var body: some View {
        content
            .navigationTitle(SessionsRemoteCopy.string("sessions.remote.rights.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .task { await remote.refreshRights(sessionID) }
            .refreshable { await remote.refreshRights(sessionID) }
    }

    @ViewBuilder
    private var content: some View {
        if let report = state.value {
            if report.rights != nil || report.shell != nil {
                list(report)
            } else {
                EmptyState(SessionsRemoteCopy.string("sessions.remote.rights.empty"), symbol: "checkmark.shield", placement: .center)
            }
        } else if let error = state.error {
            let failure = SessionsCopy.errorCase(error)
            EmptyState(
                ErrorCopy.message(for: failure), symbol: ErrorCopy.symbol(for: failure), placement: .center,
                actionTitle: ErrorCopy.isRetryable(failure) ? CommonCopy.retry : nil, actionSymbol: "arrow.clockwise"
            ) { Task { await remote.refreshRights(sessionID) } }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func list(_ report: SessionRightsReport) -> some View {
        List {
            if let rights = report.rights {
                runSections(rights, report: report)
            } else {
                Section {
                    Text(SessionsRemoteCopy.string("sessions.remote.rights.empty")).foregroundStyle(Color.hub.rowSecondary)
                }
            }
            if let shell = report.shell {
                shellSection(shell)
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
    }

    /// "Commandes shell depuis Lineup": whether the session's computer runs them, where, for how
    /// long, what is kept of their output, and the second confirmation on shared folders.
    private func shellSection(_ shell: ShellRights) -> some View {
        Section {
            HStack(spacing: Spacing.s) {
                Text(SessionsRemoteCopy.string("sessions.remote.rights.shell.computer"))
                Spacer(minLength: Spacing.s)
                Label(
                    SessionsRemoteCopy.string(shell.isOn ? "sessions.remote.rights.shell.state.on" : "sessions.remote.rights.shell.state.off"),
                    systemImage: shell.isOn ? "checkmark.circle" : "xmark.circle"
                )
                .foregroundStyle(Color.hub.rowSecondary)
            }
            .accessibilityElement(children: .combine)
            if !shell.isOn {
                Text(SessionsRemoteCopy.markdown(SessionsRemoteCopy.string("sessions.remote.rights.shell.off.how")))
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            shellLine(SessionsRemoteCopy.string("sessions.remote.rights.shell.folder"), symbol: "folder")
            shellLine(
                SessionsRemoteCopy.string(
                    "sessions.remote.rights.shell.timeout \(SessionsRemoteCopy.timeout(shell.timeoutSeconds.default)) \(SessionsRemoteCopy.timeout(shell.timeoutSeconds.max))"),
                symbol: "timer")
            if let chars = shell.outputChars {
                shellLine(SessionsRemoteCopy.string("sessions.remote.rights.shell.output \(chars)"), symbol: "text.alignleft")
            }
            if shell.sharedConfirm {
                shellLine(SessionsRemoteCopy.string("sessions.remote.rights.shell.shared"), symbol: "hand.raised")
            }
        } header: {
            Label(SessionsRemoteCopy.string("sessions.remote.rights.shell"), systemImage: "terminal")
        }
    }

    private func shellLine(_ text: String, symbol: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(Color.hub.rowSecondary)
        }
    }

    @ViewBuilder
    private func runSections(_ rights: SessionRights, report: SessionRightsReport) -> some View {
        Section {
            if let mode = rights.permissionMode {
                row(SessionsRemoteCopy.string("sessions.remote.rights.mode.run"), value: SessionsRemoteCopy.mode(mode))
            }
            if let mode = rights.defaultMode {
                row(
                    SessionsRemoteCopy.string("sessions.remote.rights.mode.default"), value: SessionsRemoteCopy.mode(mode.value),
                    source: mode.source)
            }
        } header: {
            Text(SessionsRemoteCopy.string("sessions.remote.rights.mode"))
        } footer: {
            if let at = report.reportedAt {
                Text(SessionsRemoteCopy.string("sessions.remote.rights.reported \(ages.ago(at, now: HubClock.now))"))
            }
        }

        ForEach([RightsRuleKind.allow, .ask, .deny, .unknown], id: \.self) { kind in
            let rules = rights.rules(kind)
            if kind != .unknown || !rules.isEmpty {
                Section {
                    if rules.isEmpty {
                        Text(SessionsRemoteCopy.string("sessions.remote.rights.none")).foregroundStyle(Color.hub.rowSecondary)
                    }
                    ForEach(Self.keyed(rules, "rule-\(kind.rawValue)"), id: \.key) { _, rule in
                        ruleRow(rule)
                    }
                } header: {
                    Label(SessionsRemoteCopy.named("sessions.remote.rights.\(kind == .unknown ? "other" : kind.rawValue)"), systemImage: symbol(kind))
                }
            }
        }

        Section {
            if rights.hooks.isEmpty {
                Text(SessionsRemoteCopy.string("sessions.remote.rights.hooks.none")).foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(Self.keyed(rights.hooks, "hook"), id: \.key) { _, hook in
                hookRow(hook)
            }
        } header: {
            Text(SessionsRemoteCopy.string("sessions.remote.rights.hooks"))
        }

        if let setup = rights.setup {
            setupSection(setup)
        }

        if let mcp = rights.mcp {
            mcpSection(mcp)
        }

        if !rights.files.isEmpty {
            Section {
                ForEach(Self.keyed(rights.files, "file"), id: \.key) { _, file in
                    HStack(spacing: Spacing.s) {
                        Image(systemName: file.found ? "doc.text" : "doc")
                            .foregroundStyle(file.found ? Color.primary : Color.secondary)
                            .accessibilityHidden(true)
                        Text(file.path)
                            .font(.hub.footnote.monospaced())
                            .foregroundStyle(file.found ? .primary : .secondary)
                            .textSelection(.enabled)
                        Spacer(minLength: Spacing.s)
                        if let source = SessionsRemoteCopy.source(file.source) { sourceCapsule(source) }
                        if !file.found {
                            Text(SessionsRemoteCopy.string("sessions.remote.rights.file.missing"))
                                .font(.hub.footnote)
                                .foregroundStyle(Color.hub.rowSecondary)
                        }
                    }
                }
            } header: {
                Text(SessionsRemoteCopy.string("sessions.remote.rights.files"))
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if rights.truncated { Text(SessionsRemoteCopy.string("sessions.remote.rights.truncated")) }
                    Text(SessionsRemoteCopy.string("sessions.remote.rights.footer"))
                }
            }
        }
    }

    /// "Préparation du dépôt": the repository's setup file (approved on the computer, or not), its
    /// sparse preset and the variables' names. A value never reaches the app.
    private func setupSection(_ setup: RightsSetup) -> some View {
        Section {
            if setup.untrusted {
                Text(SessionsRemoteCopy.string("sessions.remote.rights.setup.untrusted")).foregroundStyle(Color.hub.rowSecondary)
            }
            let needsApproval = setup.status != .approved && setup.status != .absent
            Label {
                Text(SessionsRemoteCopy.string(Self.statusKey(setup.status))).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: needsApproval ? "exclamationmark.triangle" : "checkmark.shield")
                    .foregroundStyle(needsApproval ? Color.orange : Color.secondary)
            }
            if let preset = setup.preset {
                Label(SessionsRemoteCopy.string("sessions.remote.rights.setup.preset \(preset)"), systemImage: "folder.badge.gearshape")
            }
            if setup.env.isEmpty {
                Text(SessionsRemoteCopy.string("sessions.remote.rights.setup.env.none")).foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(Self.keyed(setup.env, "env"), id: \.key) { _, name in
                Text(name).font(.hub.footnote.monospaced()).textSelection(.enabled)
            }
        } header: {
            Text(SessionsRemoteCopy.string("sessions.remote.rights.setup"))
        } footer: {
            Text(SessionsRemoteCopy.string("sessions.remote.rights.setup.env.help"))
        }
    }

    /// "Serveurs MCP et skills chargés" (runner 1.22, hub-api.md §8.23): what the run loads in its
    /// folder, each with its scope and where it comes from, and the servers turned off from the app.
    private func mcpSection(_ mcp: RightsMcp) -> some View {
        Section {
            if mcp.servers.isEmpty {
                Text(AgentMcpCopy.string("agentmcp.rights.none_servers")).foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(Self.keyed(mcp.servers, "mcp-server"), id: \.key) { _, server in
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    HStack(spacing: Spacing.s) {
                        Text(server.name).font(.hub.rowTitle)
                        if server.off {
                            sourceCapsule(AgentMcpCopy.string("agentmcp.rights.off"))
                        }
                    }
                    Text(mcpDetail(scope: server.scope, origin: server.origin))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            if mcp.skills.isEmpty {
                Text(AgentMcpCopy.string("agentmcp.rights.none_skills")).foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(Self.keyed(mcp.skills, "mcp-skill"), id: \.key) { _, skill in
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Label(skill.name, systemImage: "wand.and.stars").font(.hub.rowTitle)
                    Text(mcpDetail(scope: skill.scope, origin: skill.origin))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text(AgentMcpCopy.string("agentmcp.rights.title"))
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if mcp.truncated { Text(AgentMcpCopy.string("agentmcp.truncated")) }
                Text(AgentMcpCopy.string("agentmcp.rights.intro"))
            }
        }
    }

    private func mcpDetail(scope: McpScope, origin: String?) -> String {
        let label = AgentMcpCopy.scope(scope)
        guard let origin else { return label }
        return AgentMcpCopy.string("agentmcp.rights.server_line \(label) \(AgentMcpCopy.string("agentmcp.origin \(origin)"))")
    }

    private static func statusKey(_ status: SetupFileStatus) -> String.LocalizationValue {
        switch status {
        case .absent: "sessions.remote.rights.setup.status.none"
        case .approved: "sessions.remote.rights.setup.status.approved"
        case .notApproved: "sessions.remote.rights.setup.status.not_approved"
        case .changed: "sessions.remote.rights.setup.status.changed"
        case .invalid: "sessions.remote.rights.setup.status.invalid"
        }
    }

    /// Rows keyed by their section and place: one `List` holds them all, so an offset alone
    /// would be the same id in two sections and draw one row in the other's place.
    private static func keyed<T>(_ items: [T], _ section: String) -> [(key: String, item: T)] {
        items.enumerated().map { ("\(section)-\($0.offset)", $0.element) }
    }

    private func symbol(_ kind: RightsRuleKind) -> String {
        switch kind {
        case .allow: "checkmark.circle"
        case .ask: "questionmark.circle"
        case .deny: "xmark.octagon"
        case .unknown: "circle.dashed"
        }
    }

    private func row(_ title: String, value: String, source: String? = nil) -> some View {
        HStack(spacing: Spacing.s) {
            Text(title)
            Spacer(minLength: Spacing.s)
            Text(value).foregroundStyle(Color.hub.rowSecondary)
            if let source = SessionsRemoteCopy.source(source) { sourceCapsule(source) }
        }
    }

    private func ruleRow(_ rule: RightsRule) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Text(SessionsCopy.redacted(rule.rule))
                .font(.hub.footnote.monospaced())
                .textSelection(.enabled)
            Spacer(minLength: Spacing.s)
            if let source = SessionsRemoteCopy.source(rule.source) { sourceCapsule(source) }
        }
    }

    private func hookRow(_ hook: RightsHook) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.s) {
                Text(hook.event).font(.hub.rowTitle.weight(.semibold))
                Text(hook.matcher.flatMap { $0.isEmpty ? nil : $0 } ?? SessionsRemoteCopy.string("sessions.remote.rights.matcher.all"))
                    .font(.hub.footnote.monospaced())
                    .foregroundStyle(Color.hub.rowSecondary)
                Spacer(minLength: Spacing.s)
                if let source = SessionsRemoteCopy.source(hook.source) { sourceCapsule(source) }
            }
            if let command = hook.command, !command.isEmpty {
                Text(SessionsCopy.redacted(command))
                    .font(.hub.footnote.monospaced())
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, Spacing.xxs)
    }

    private func sourceCapsule(_ source: String) -> some View {
        Text(source)
            .font(.hub.chip)
            .foregroundStyle(Color.hub.rowSecondary)
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, Spacing.xxs)
            .background(Color.secondary.opacity(0.14), in: .capsule)
    }
}
