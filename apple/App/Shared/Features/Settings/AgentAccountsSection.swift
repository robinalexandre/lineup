import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of a computer's accounts per agent (`AgentAccounts.xcstrings`).
enum AgentAccountsCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "AgentAccounts", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func named(_ key: String) -> String { string(String.LocalizationValue(key)) }

    /// What an account is called: the label the user gave it, the computer's own account's name,
    /// else its id (an id an event names that the list no longer holds).
    static func name(_ id: String?, in accounts: [AgentAccount]) -> String {
        guard let id else { return "" }
        guard let found = accounts.first(where: { $0.id == id }) else { return id }
        return found.label ?? string("agentaccounts.own")
    }

    static func signIn(_ account: AgentAccount) -> String {
        switch account.signedIn {
        case true?: string("agentaccounts.signed_in")
        case false?: string("agentaccounts.signed_out")
        case nil: string("agentaccounts.sign_unknown")
        }
    }

    /// "Connecté · Limite atteinte, repart à 16:00".
    static func facts(_ account: AgentAccount, now: Date) -> String {
        var parts = [signIn(account)]
        if let until = account.limitedUntil, until > now {
            parts.append(string("agentaccounts.limited \(UsageCopy.resets(until, now: now))"))
        }
        return parts.joined(separator: " · ")
    }

    /// One line for what the runner did by itself, with the labels the user gave; `nil` for a kind
    /// this app does not know.
    static func event(_ event: AccountEvent, in view: AgentAccounts, now: Date, ages: RelativeAge = RelativeAge()) -> String? {
        let accounts = view.accounts(of: event.agent)
        let when = ages.ago(event.at, now: now)
        let agent = AgentClisCopy.name(event.agent ?? "")
        switch event.kind {
        case .autoSwitch:
            return string("agentaccounts.event.auto_switch \(when) \(agent) \(name(event.from, in: accounts)) \(name(event.to, in: accounts))")
        case .noAccount:
            return string("agentaccounts.event.no_account \(when) \(agent) \(name(event.from, in: accounts))")
        case .other:
            return nil
        }
    }

    /// A request that did not end well, in words; a code this app does not know reads as a generic line.
    static func failure(_ request: AccountRequest) -> String? {
        guard request.state.isFailure else { return nil }
        let code = request.state == .expired ? "expired" : (request.code ?? "")
        let known = ["not_found", "error", "invalid", "expired"]
        return named("agentaccounts.failure.\(known.contains(code) ? code : "other")")
    }

    /// What a refused change means: an account no longer listed, a runner too old or offline, or
    /// the app's usual words (a device that is not trusted, no network...).
    static func message(for error: APIError) -> String {
        if case .notFound = error { return named("agentaccounts.failure.not_found") }
        if case .server(409, "runner_too_old"?, _) = error { return named("agentaccounts.notice.needs_update") }
        if case .server(409, "runner_offline"?, _) = error { return named("agentaccounts.notice.offline") }
        return SessionsRemoteCopy.message(for: error)
    }

    static func markdown(_ text: String) -> AttributedString { SessionsRemoteCopy.markdown(text) }
}

/// A computer's page › Accounts (hub-api.md §8.27): each agent's accounts with the one the next
/// runs use and whether each is signed in, "Utiliser" from a trusted device (a running session is
/// never touched), and what the computer's automatic switch did. The app sees an id, a label and a
/// yes or no: never a path, an email or a token.
struct AgentAccountsSections: View {
    let machine: String
    @Environment(AgentAccountsStore.self) private var store
    @State private var problem: String?
    /// One key per switch: a retry after a lost answer asks once; it changes only after a definite answer.
    @State private var keys: [String: String] = [:]
    private let ages = RelativeAge()

    var body: some View {
        Group {
            if let view = store.view(for: machine) {
                overview(view)
                if view.hasSeveral {
                    ForEach(view.agents) { agent in agentSection(agent, view: view) }
                }
                if let lines = events(view), !lines.isEmpty { eventsSection(lines) }
            } else if let error = store.failure(for: machine) {
                Section(AgentAccountsCopy.string("agentaccounts.title")) {
                    Text(SessionsRemoteCopy.message(for: error)).font(.hub.rowContext).foregroundStyle(Color.hub.rowSecondary)
                }
            }
        }
        .task { await store.open(machine: machine) }
    }

    private func overview(_ view: AgentAccounts) -> some View {
        let scanning = view.request("scan")?.state.isWaiting == true
        return Section {
            ForEach(notices(view), id: \.self) { line in
                Text(AgentAccountsCopy.markdown(line)).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let reported = view.reportedAt {
                Text(AgentAccountsCopy.string("agentaccounts.reported \(ages.ago(reported, now: HubClock.now))"))
                    .font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                if !view.hasSeveral {
                    Text(AgentAccountsCopy.markdown(AgentAccountsCopy.named("agentaccounts.single")))
                        .foregroundStyle(Color.hub.rowSecondary).fixedSize(horizontal: false, vertical: true)
                }
                if let auto = view.auto {
                    Text(AgentAccountsCopy.markdown(AgentAccountsCopy.named(auto ? "agentaccounts.auto.on" : "agentaccounts.auto.off")))
                        .font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(AgentAccountsCopy.string("agentaccounts.never")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            }
            if let problem {
                Text(problem).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
            }
            Button {
                run { () async throws(APIError) in try await store.refresh(machine: machine) }
            } label: {
                HStack {
                    Label(AgentAccountsCopy.string("agentaccounts.refresh"), systemImage: "arrow.clockwise")
                    if scanning {
                        Spacer()
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(!view.canAsk || scanning)
            .frame(minHeight: 44, alignment: .leading)
        } header: {
            Text(AgentAccountsCopy.string("agentaccounts.title"))
        } footer: {
            SettingsFooter(AgentAccountsCopy.string("agentaccounts.footer"))
        }
        .accessibilityIdentifier("AgentAccounts.\(machine)")
    }

    private func notices(_ view: AgentAccounts) -> [String] {
        var lines: [String] = []
        if view.runner == .needsUpdate { lines.append(AgentAccountsCopy.named("agentaccounts.notice.needs_update")) }
        if view.runner == .offline { lines.append(AgentAccountsCopy.named("agentaccounts.notice.offline")) }
        return lines
    }

    private func agentSection(_ agent: AgentAccountsOfAgent, view: AgentAccounts) -> some View {
        Section {
            ForEach(agent.accounts) { account in row(account, agent: agent.agent, view: view) }
        } header: {
            Text(AgentAccountsCopy.string("agentaccounts.agent \(AgentClisCopy.name(agent.agent))"))
        }
    }

    private func row(_ account: AgentAccount, agent: String, view: AgentAccounts) -> some View {
        let request = view.request("switch", target: AccountRequest.switchTarget(agent: agent, account: account.id))
        let working = request?.state.isWaiting == true
        return VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(account.label ?? AgentAccountsCopy.string("agentaccounts.own")).font(.hub.rowTitle)
            Text(AgentAccountsCopy.facts(account, now: HubClock.now)).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            if account.active {
                Text(AgentAccountsCopy.string("agentaccounts.active")).font(.hub.footnote.weight(.semibold))
            }
            if let request, !account.active, let failed = AgentAccountsCopy.failure(request) {
                Text(failed).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
            }
            if working {
                ProgressView().controlSize(.small)
            } else if !account.active {
                Button(AgentAccountsCopy.string("agentaccounts.use")) { use(account, agent: agent) }
                    .disabled(!view.canAsk)
                    .frame(minHeight: 44, alignment: .leading)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func events(_ view: AgentAccounts) -> [String]? {
        view.events.sorted { $0.at > $1.at }.compactMap { AgentAccountsCopy.event($0, in: view, now: HubClock.now, ages: ages) }
    }

    private func eventsSection(_ lines: [String]) -> some View {
        Section(AgentAccountsCopy.string("agentaccounts.events")) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.hub.footnote).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func use(_ account: AgentAccount, agent: String) {
        let id = "\(agent):\(account.id)"
        let key = keys[id] ?? UUID().uuidString.lowercased()
        keys[id] = key
        problem = nil
        Task {
            do throws(APIError) {
                try await store.switchAccount(machine: machine, agent: agent, account: account.id, key: key)
                keys[id] = nil
            } catch {
                problem = AgentAccountsCopy.message(for: error)
                // A lost connection keeps the key (the retry asks once); a definite answer changes it.
                if !error.isConnectivity { keys[id] = nil }
            }
        }
    }

    private func run(_ work: @escaping @MainActor () async throws(APIError) -> Void) {
        problem = nil
        Task {
            do throws(APIError) { try await work() } catch {
                problem = AgentAccountsCopy.message(for: error)
            }
        }
    }
}
