import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of the issue trackers (`Trackers.xcstrings`). What a tracker holds (a title, a name)
/// is shown as it comes, never as a localized key.
enum TrackersCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "Trackers", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func named(_ key: String) -> String { string(String.LocalizationValue(key)) }

    /// "Choose teams" (Linear) or "Choose projects" (Jira); another word reads as projects.
    static func choose(_ scopeWord: String) -> String {
        named(scopeWord == "team" ? "trackers.choose.team" : "trackers.choose.project")
    }

    static func priority(_ issue: TrackerIssue) -> String {
        issue.priority == .other ? (issue.priorityLabel ?? "") : named("trackers.priority.\(issue.priority.rawValue)")
    }

    /// "ENG-12's line": status, assignee, priority.
    static func line(_ issue: TrackerIssue) -> String {
        let assignee = issue.assignee ?? string("trackers.issues.unassigned")
        return string("trackers.issues.line \(issue.status) \(assignee) \(priority(issue))")
    }

    static func tokenTitle(_ provider: TrackerProvider?) -> String {
        switch provider?.kind {
        case "linear": string("trackers.add.token.linear")
        case "jira": string("trackers.add.token.jira")
        default: string("trackers.add.token")
        }
    }

    /// What the hub or the tracker refused, in words; anything else reads as the app's usual error sentence.
    static func message(for error: APIError) -> String {
        switch error {
        case .server(_, "token_refused"?, _): return string("trackers.token_refused")
        case .server(409, "exists"?, _): return string("trackers.error.exists")
        case .server(409, "too_many"?, _): return string("trackers.error.too_many")
        case .server(409, "write_off"?, _): return string("trackers.error.write_off")
        case .server(409, "signed_out"?, _): return string("trackers.error.signed_out")
        case .upstream: return string("trackers.error.upstream")
        case .invalid(let field?, _) where field == "token": return string("trackers.error.token")
        case .invalid(let field?, _) where field == "site": return string("trackers.error.site")
        case .invalid(let field?, _) where field == "email": return string("trackers.error.email")
        default: return ErrorCopy.message(for: error.settingsErrorCase())
        }
    }
}

/// Réglages › Fonctionnalités › Gestionnaires de tickets (hub-api.md §37): the Linear and Jira
/// accounts, each paused or allowed to act, the teams or projects it follows, then the open issues
/// of everything followed with their status, assignee and priority, and a status changed from a
/// list when the account allows it. A token is typed once, in a secure field, and is sent to the
/// hub and cleared: nothing of it is kept on this device.
struct TrackersScreen: View {
    @Environment(TrackersStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var starting: String?
    @State private var adding = false
    @State private var choosing: TrackerAccount?
    @State private var removing: TrackerAccount?
    @State private var moving: TrackerIssue?
    @State private var problem: String?

    var body: some View {
        Form {
            if store.isAbsent {
                Section {
                    SettingsNotice(symbol: "info.circle", tone: .secondary, text: TrackersCopy.string("trackers.off"))
                }
            } else if let error = store.accountsError, !store.isLoaded {
                Section {
                    SettingsErrorRow(error: error) { Task { await store.refresh() } }
                }
            } else if !store.isLoaded {
                Section { ProgressView().frame(maxWidth: .infinity) }
            } else {
                intro
                accounts
                addSection
                issues
            }
        }
        .settingsForm()
        .navigationTitle(TrackersCopy.string("trackers.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await store.refresh() }
        .refreshable { await store.refresh() }
        .sheet(isPresented: $adding) { AddTrackerSheet() }
        .sheet(item: $choosing) { account in ScopePickerSheet(account: account) }
        .sheet(item: $moving) { issue in TrackerStatusSheet(issue: issue) }
        .confirmationDialog(
            removing.map { TrackersCopy.string("trackers.remove.title \($0.label)") } ?? "",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible,
            presenting: removing
        ) { account in
            Button(TrackersCopy.string("trackers.remove"), role: .destructive) { remove(account) }
        } message: { _ in
            Text(TrackersCopy.string("trackers.remove.message"))
        }
    }

    private var intro: some View {
        Section {
            Text(TrackersCopy.string("trackers.subtitle")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            if let problem {
                Text(problem).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
            }
        }
    }

    // MARK: Accounts

    @ViewBuilder
    private var accounts: some View {
        if store.accounts.isEmpty {
            Section {
                Text(TrackersCopy.string("trackers.accounts.empty")).foregroundStyle(Color.hub.rowSecondary)
            } header: {
                Text(TrackersCopy.string("trackers.accounts.title"))
            }
        }
        ForEach(store.accounts) { account in
            Section {
                accountRows(account)
            } header: {
                Text(account.label)
            } footer: {
                SettingsFooter(TrackersCopy.string("trackers.write.help"))
            }
            .accessibilityIdentifier("Tracker.\(account.id)")
        }
    }

    @ViewBuilder
    private func accountRows(_ account: TrackerAccount) -> some View {
        Text(summary(account)).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
        if account.tokenRefused {
            SettingsNotice(symbol: "exclamationmark.triangle.fill", tone: Color.hub.statusAttention, text: TrackersCopy.string("trackers.token_refused"))
        }
        Toggle(
            TrackersCopy.string("trackers.pause"),
            isOn: Binding(get: { account.paused }, set: { change(account, TrackerAccountUpdate(paused: $0)) }))
        Toggle(
            TrackersCopy.string("trackers.write"),
            isOn: Binding(get: { account.write }, set: { change(account, TrackerAccountUpdate(write: $0)) }))
        Button(TrackersCopy.choose(store.provider(of: account)?.scopeWord ?? "team")) { choosing = account }
            .disabled(account.tokenRefused)
            .frame(minHeight: 44, alignment: .leading)
        Button(TrackersCopy.string("trackers.remove"), role: .destructive) { removing = account }
            .frame(minHeight: 44, alignment: .leading)
    }

    private func summary(_ account: TrackerAccount) -> String {
        let followed = account.scopes.isEmpty
            ? TrackersCopy.string("trackers.followed.none") : TrackersCopy.string("trackers.followed \(account.scopes.count)")
        guard let login = account.login else { return followed }
        return "\(TrackersCopy.string("trackers.signed_in_as \(login)")) · \(followed)"
    }

    private var addSection: some View {
        Section {
            Button(TrackersCopy.string("trackers.add.title"), systemImage: "plus.circle") { adding = true }
                .disabled(store.providers.isEmpty)
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityIdentifier("Tracker.add")
        }
    }

    private func change(_ account: TrackerAccount, _ update: TrackerAccountUpdate) {
        problem = nil
        Task {
            do throws(APIError) { try await store.update(account, update) } catch {
                problem = TrackersCopy.message(for: error)
            }
        }
    }

    private func remove(_ account: TrackerAccount) {
        problem = nil
        Task {
            do throws(APIError) { try await store.remove(account) } catch {
                problem = TrackersCopy.message(for: error)
            }
        }
    }

    // MARK: Issues

    @ViewBuilder
    private var issues: some View {
        Section {
            if let error = store.issuesError {
                SettingsErrorRow(error: error) { Task { await store.refresh() } }
            }
            ForEach(store.failedAccounts, id: \.account) { failed in
                SettingsNotice(
                    symbol: "exclamationmark.triangle.fill", tone: Color.hub.statusAttention,
                    text: TrackersCopy.string("trackers.issues.account_failed \(label(of: failed.account))"))
            }
            if store.issues.isEmpty, store.issuesError == nil {
                Text(TrackersCopy.string("trackers.issues.empty")).foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(store.issues) { issue in
                TrackerIssueRow(
                    issue: issue, move: { moving = issue },
                    start: model.capabilities.startsFromIssue ? { startSession(from: issue) } : nil,
                    starting: starting == issue.id)
            }
        } header: {
            Text(TrackersCopy.string("trackers.issues.title"))
        }
        .accessibilityIdentifier("Tracker.issues")
    }

    /// "Lancer une session": the sheet opens with the issue's key, title and text to edit, the
    /// branch proposed and the first message built by the hub. Nothing starts until the user does.
    private func startSession(from issue: TrackerIssue) {
        problem = nil
        starting = issue.id
        Task {
            defer { starting = nil }
            do throws(APIError) {
                let source = try await store.startSource(of: issue)
                router.open(.sessions(.newSessionFrom(StartPrefill(source: source))))
            } catch {
                problem = TrackersCopy.message(for: error)
            }
        }
    }

    private func label(of account: String) -> String {
        store.accounts.first { $0.id == account }?.label ?? account
    }
}

/// One issue: its key and title (opened in the browser when its address is https), then its
/// status, assignee and priority, and "Statut" when its account allows actions.
private struct TrackerIssueRow: View {
    let issue: TrackerIssue
    let move: () -> Void
    /// Nil on a hub that does not start sessions from issues.
    let start: (() -> Void)?
    let starting: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(issue.key).font(.hub.footnote.monospaced()).foregroundStyle(Color.hub.rowSecondary)
            if let page = issue.page {
                Link(destination: page) {
                    Text(issue.title).font(.hub.rowTitle).multilineTextAlignment(.leading)
                }
                .accessibilityLabel(TrackersCopy.string("trackers.issues.open \(issue.key)"))
                .accessibilityValue(issue.title)
            } else {
                Text(issue.title).font(.hub.rowTitle)
            }
            Text(TrackersCopy.line(issue)).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            if issue.write {
                Button(TrackersCopy.string("trackers.issues.status"), action: move)
                    .accessibilityLabel(TrackersCopy.string("trackers.issues.change \(issue.key)"))
                    .frame(minHeight: 44, alignment: .leading)
            }
            if let start {
                Button(TrackersCopy.string("trackers.issues.start"), action: start)
                    .showsProgress(starting)
                    .accessibilityLabel(TrackersCopy.string("trackers.issues.start.for \(issue.key)"))
                    .accessibilityIdentifier("Tracker.start.\(issue.id)")
                    .frame(minHeight: 44, alignment: .leading)
            }
        }
        .accessibilityElement(children: .contain)
    }
}
