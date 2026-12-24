import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of a computer's MCP servers and skills (`AgentMcp.xcstrings`), shared with the
/// session's rights page.
enum AgentMcpCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "AgentMcp", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func named(_ key: String) -> String { string(String.LocalizationValue(key)) }

    static func scope(_ key: McpGroupKey) -> String {
        switch key.scope {
        case .user: string("agentmcp.scope.user")
        case .plugin: string("agentmcp.scope.plugin")
        case .project: string("agentmcp.scope.project \(key.folder ?? "")")
        }
    }

    static func scope(_ scope: McpScope) -> String {
        switch scope {
        case .user: string("agentmcp.scope.user")
        case .plugin: string("agentmcp.scope.plugin")
        case .project: named("agentmcp.scope.project.short")
        }
    }

    static func health(_ health: McpHealth) -> String {
        switch health {
        case .ok: string("agentmcp.health.ok")
        case .missingProgram: string("agentmcp.health.missing_program")
        case .unknown: string("agentmcp.health.unknown")
        }
    }

    /// "stdio · Program found · from ~/.claude.json".
    static func facts(_ server: McpServer) -> String {
        var parts: [String] = []
        if let transport = server.transport { parts.append(transport) }
        parts.append(health(server.health))
        if let origin = server.origin { parts.append(string("agentmcp.origin \(origin)")) }
        return parts.joined(separator: " · ")
    }

    /// A request that did not end well, in words; a code this app does not know reads as a generic line.
    static func failure(_ request: McpRequest) -> String? {
        guard request.state.isFailure else { return nil }
        let code = request.state == .expired ? "expired" : (request.code ?? "")
        let known = ["set_off", "not_found", "unsupported_name", "error", "expired", "probe_off", "untrusted", "not_approved"]
        return named("agentmcp.failure.\(known.contains(code) ? code : "other")")
    }

    /// The word a real check came back with.
    static func checked(_ checked: McpChecked) -> String {
        switch checked {
        case .ok: string("agentmcp.checked.ok")
        case .signIn: string("agentmcp.checked.sign_in")
        case .failed: string("agentmcp.checked.failed")
        case .unknown: string("agentmcp.checked.unknown")
        }
    }

    /// What a refused change means: the computer's own switch, a server no longer listed, or the
    /// app's usual words (a device that is not trusted, no network...).
    static func message(for error: APIError) -> String {
        if case .server(409, "mcp_set_off"?, _) = error { return named("agentmcp.failure.set_off") }
        if case .server(409, "health_off"?, _) = error { return named("agentmcp.failure.probe_off") }
        if case .notFound = error { return named("agentmcp.failure.not_found") }
        return SessionsRemoteCopy.message(for: error)
    }

    /// A sentence of the app's that names a command in backticks, shown as code.
    static func markdown(_ text: String) -> AttributedString { SessionsRemoteCopy.markdown(text) }
}

/// A computer's page › MCP servers and skills (hub-api.md §8.23): what Claude Code and Codex would
/// load there, with where each comes from, its transport and a static health, and "Turn off" for
/// the runs the app starts (a trusted device, a computer that allows it), asked first. Nothing
/// starts and no command, address or path is shown: the hub never has them.
struct AgentMcpSections: View {
    let machine: String
    @Environment(AgentMcpStore.self) private var store
    @State private var asking: Change?
    @State private var problem: String?
    private let ages = RelativeAge()

    /// A server and the switch the user is about to flip.
    struct Change: Identifiable {
        let server: McpServer
        let off: Bool
        var id: String { server.id }
    }

    var body: some View {
        Group {
            if let view = store.view(for: machine) {
                overview(view)
                ForEach(view.agents, id: \.self) { agent in
                    agentSection(agent, view: view)
                }
            } else if let error = store.failure(for: machine) {
                Section(AgentMcpCopy.string("agentmcp.title")) {
                    Text(SessionsRemoteCopy.message(for: error)).font(.hub.rowContext).foregroundStyle(Color.hub.rowSecondary)
                }
            }
        }
        .task { await store.open(machine: machine) }
        .confirmationDialog(
            asking.map { AgentMcpCopy.confirmTitle($0) } ?? "",
            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible, presenting: asking
        ) { change in
            Button(AgentMcpCopy.string(change.off ? "agentmcp.turn_off" : "agentmcp.turn_on")) { set(change) }
        } message: { change in
            Text(AgentMcpCopy.string(change.off ? "agentmcp.confirm.off.message" : "agentmcp.confirm.on.message"))
        }
    }

    private func overview(_ view: AgentMcp) -> some View {
        let scanning = view.request("scan")?.state.isWaiting == true
        return Section {
            ForEach(notices(view), id: \.self) { line in
                Text(AgentMcpCopy.markdown(line)).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let reported = view.reportedAt {
                Text(AgentMcpCopy.string("agentmcp.reported \(ages.ago(reported, now: HubClock.now))"))
                    .font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                if view.agents.isEmpty {
                    Text(AgentMcpCopy.string("agentmcp.none_found")).foregroundStyle(Color.hub.rowSecondary)
                }
            } else {
                Text(AgentMcpCopy.string("agentmcp.never")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            }
            if let problem {
                Text(problem).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
            }
            Button {
                run { () async throws(APIError) in try await store.refresh(machine: machine) }
            } label: {
                HStack {
                    Label(AgentMcpCopy.string("agentmcp.refresh"), systemImage: "arrow.clockwise")
                    if scanning {
                        Spacer()
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(!view.canAsk || scanning)
            .frame(minHeight: 44, alignment: .leading)
        } header: {
            Text(AgentMcpCopy.string("agentmcp.title"))
        } footer: {
            SettingsFooter(AgentMcpCopy.string("agentmcp.footer"))
        }
        .accessibilityIdentifier("AgentMcp.\(machine)")
    }

    private func notices(_ view: AgentMcp) -> [String] {
        var lines: [String] = []
        if view.runner == .needsUpdate { lines.append(AgentMcpCopy.named("agentmcp.notice.needs_update")) }
        if view.runner == .offline { lines.append(AgentMcpCopy.named("agentmcp.notice.offline")) }
        if view.allow == .off { lines.append(AgentMcpCopy.named("agentmcp.notice.switch_off")) }
        if view.probe == .off { lines.append(AgentMcpCopy.named("agentmcp.notice.probe_off")) }
        if view.truncated { lines.append(AgentMcpCopy.named("agentmcp.truncated")) }
        return lines
    }

    private func agentSection(_ agent: String, view: AgentMcp) -> some View {
        let servers = view.serverGroups(agent: agent)
        let skills = view.skillGroups(agent: agent)
        return Section {
            if !servers.isEmpty {
                Text(AgentMcpCopy.string("agentmcp.servers")).font(.hub.footnote.weight(.semibold)).foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(servers) { group in
                Text(AgentMcpCopy.scope(group.key)).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                ForEach(group.items) { server in row(server, view: view) }
            }
            if !skills.isEmpty {
                Text(AgentMcpCopy.string("agentmcp.skills")).font(.hub.footnote.weight(.semibold)).foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(skills) { group in
                Text(AgentMcpCopy.string("agentmcp.skills.line \(AgentMcpCopy.scope(group.key)) \(group.items.map(\.name).joined(separator: ", "))"))
                    .font(.hub.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
            }
        } header: {
            Text(AgentMcpCopy.string("agentmcp.agent \(AgentClisCopy.name(agent))"))
        }
    }

    private func row(_ server: McpServer, view: AgentMcp) -> some View {
        let request = view.request("set", target: McpRequest.setTarget(agent: server.agent, name: server.name, off: !server.off))
        let working = request?.state.isWaiting == true
        let probe = view.request("health", target: McpRequest.checkTarget(agent: server.agent, folder: server.folder, name: server.name))
        let checking = probe?.state.isWaiting == true
        return VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(server.name).font(.hub.rowTitle)
            Text(AgentMcpCopy.facts(server)).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            if server.off {
                Text(AgentMcpCopy.string("agentmcp.off")).font(.hub.footnote.weight(.semibold))
            }
            if let checked = server.checked {
                Text(AgentMcpCopy.checked(checked.state)).font(.hub.footnote.weight(.semibold))
            }
            if let request, let failed = AgentMcpCopy.failure(request) {
                Text(failed).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
            }
            if let probe, let failed = AgentMcpCopy.failure(probe) {
                Text(failed).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
            }
            if working {
                ProgressView().controlSize(.small)
            } else {
                Button(AgentMcpCopy.string(server.off ? "agentmcp.turn_on" : "agentmcp.turn_off")) {
                    asking = Change(server: server, off: !server.off)
                }
                .disabled(!view.canSet)
                .frame(minHeight: 44, alignment: .leading)
            }
            if checking {
                HStack(spacing: Spacing.s) {
                    ProgressView().controlSize(.small)
                    Text(AgentMcpCopy.string("agentmcp.checking")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                }
            } else {
                Button(AgentMcpCopy.string("agentmcp.check")) {
                    run { () async throws(APIError) in try await store.check(machine: machine, server: server) }
                }
                .disabled(!view.canCheck)
                .frame(minHeight: 44, alignment: .leading)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func set(_ change: Change) {
        run { () async throws(APIError) in try await store.setOff(machine: machine, server: change.server, off: change.off) }
    }

    private func run(_ work: @escaping @MainActor () async throws(APIError) -> Void) {
        problem = nil
        Task {
            do throws(APIError) { try await work() } catch {
                problem = AgentMcpCopy.message(for: error)
            }
        }
    }
}

extension AgentMcpCopy {
    /// "Turn off notes for the app's runs?" / "Turn notes back on?".
    static func confirmTitle(_ change: AgentMcpSections.Change) -> String {
        change.off
            ? string("agentmcp.confirm.off.title \(change.server.name)")
            : string("agentmcp.confirm.on.title \(change.server.name)")
    }
}
