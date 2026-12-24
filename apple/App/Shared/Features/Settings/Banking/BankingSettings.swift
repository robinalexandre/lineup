import HubAPI
import HubCore
import HubDesign
import Observation
import SwiftUI

extension String {
    fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}

/// What the Bank accounts screen holds: the connections and alerts of the hub's connector
/// (docs/hub-api.md §41), read once it opens and changed by each tap. The app never sees a
/// session or a full IBAN; the consent is given on the bank's own page.
@Observable @MainActor
final class BankingModel {
    private(set) var page: BankingPage?
    var error: APIError?
    private(set) var loaded = false
    private(set) var working: Set<String> = []
    @ObservationIgnored let client: any HubClientProtocol

    init(client: any HubClientProtocol) {
        self.client = client
    }

    var connections: [BankConnection] { page?.connections ?? [] }
    var alerts: [BankAlert] { page?.alerts ?? [] }

    func load() async {
        do throws(APIError) {
            page = try await client.send(Routes.Banking.page())
            error = nil
        } catch {
            self.error = error
        }
        loaded = true
    }

    /// A connection a consent just gave, or renewed.
    func connected(_ connection: BankConnection) {
        guard let index = page?.connections.firstIndex(where: { $0.id == connection.id }) else {
            withAnimation { page?.connections.append(connection) }
            return
        }
        page?.connections[index] = connection
    }

    func refresh(_ connection: BankConnection) async -> APIError? {
        working.insert(connection.id)
        defer { working.remove(connection.id) }
        do throws(APIError) {
            connected(try await client.send(Routes.Banking.refresh(connection.id)).connection)
            page?.lastSync = HubClock.now
            return nil
        } catch {
            return error
        }
    }

    func disconnect(_ connection: BankConnection) async -> APIError? {
        working.insert(connection.id)
        defer { working.remove(connection.id) }
        do throws(APIError) {
            _ = try await client.send(Routes.Banking.disconnect(connection.id))
        } catch {
            return error
        }
        // The hub drops the alerts bound to its accounts with it.
        let gone = Set(connection.accounts.map(\.id))
        withAnimation {
            page?.connections.removeAll { $0.id == connection.id }
            page?.alerts.removeAll { $0.accountID.map(gone.contains) ?? false }
        }
        return nil
    }

    func remove(_ alert: BankAlert) async -> APIError? {
        working.insert(alert.id)
        defer { working.remove(alert.id) }
        do throws(APIError) {
            _ = try await client.send(Routes.Banking.removeAlert(alert.id))
        } catch {
            return error
        }
        withAnimation { page?.alerts.removeAll { $0.id == alert.id } }
        return nil
    }
}

/// Réglages › Comptes bancaires: each bank connected with its consent and accounts, Ajouter une
/// banque, and the standing alerts the assistant set.
struct BankingSettings: View {
    @Environment(AppModel.self) private var model
    @State private var banking: BankingModel?
    @State private var connecting: BankConnectStart?
    @State private var disconnecting: BankConnection?
    @State private var removing: BankAlert?
    @State private var failure: APIError?
    private let ages = RelativeAge()

    var body: some View {
        Form {
            if let banking {
                content(banking)
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        .task {
            let banking = banking ?? BankingModel(client: model.repository.client)
            self.banking = banking
            await banking.load()
        }
        .refreshable { await banking?.load() }
        .sheet(item: $connecting) { start in
            if let banking {
                BankConnectSheet(banking: banking, start: start) { connection in
                    connecting = nil
                    model.toasts.show(
                        ToastItem(
                            BankingCopy.string(start.renews == nil ? "banking.connected \(connection.bank)" : "banking.renewed \(connection.bank)"),
                            symbol: "checkmark.circle", symbolColor: .hub.statusOk))
                }
            }
        }
        .confirmationDialog(
            BankingCopy.string("banking.disconnect.title"), isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } }),
            titleVisibility: .visible, presenting: disconnecting
        ) { connection in
            Button(BankingCopy.string("banking.disconnect"), role: .destructive) { Task { await disconnect(connection) } }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: { connection in
            Text(BankingCopy.string("banking.disconnect.message \(connection.bank)"))
        }
        .confirmationDialog(
            BankingCopy.string("banking.alert.remove.title"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing
        ) { alert in
            Button(BankingCopy.string("banking.alert.remove"), role: .destructive) { Task { await remove(alert) } }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: { alert in
            Text(BankingCopy.alert(alert))
        }
    }

    @ViewBuilder
    private func content(_ banking: BankingModel) -> some View {
        Section {
            Text(BankingCopy.string("banking.intro"))
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
                .listRowBackground(Color.clear)
        }
        if let error = banking.error {
            Section { BankingErrorRow(error: error) { Task { await banking.load() } } }
        } else if !banking.loaded {
            Section { ProgressView().frame(maxWidth: .infinity) }
        }
        if let failure {
            Section { BankingErrorRow(error: failure) { self.failure = nil } }
        }
        if let page = banking.page {
            ForEach(banking.connections) { connection in
                BankConnectionSection(
                    connection: connection, working: banking.working.contains(connection.id),
                    renew: { connecting = BankConnectStart(bank: connection.bank, country: connection.country, renews: connection.id) },
                    refresh: { Task { await refresh(connection) } },
                    disconnect: { disconnecting = connection })
            }
            Section {
                if banking.connections.isEmpty {
                    Text(BankingCopy.string("banking.empty"))
                        .font(.hub.rowContext)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                Button {
                    connecting = BankConnectStart(bank: "", country: "")
                } label: {
                    Label(BankingCopy.string("banking.add"), systemImage: "plus.circle.fill")
                }
            } header: {
                if banking.connections.isEmpty { Text(BankingCopy.string("banking.banks")) }
            } footer: {
                SettingsFooter(footer(page))
            }
            Section {
                if banking.alerts.isEmpty {
                    Text(BankingCopy.string("banking.alerts.empty"))
                        .font(.hub.rowContext)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                ForEach(banking.alerts) { alert in
                    BankAlertRow(alert: alert, ages: ages)
                        .swipeActions(edge: .trailing) {
                            Button(BankingCopy.string("banking.alert.remove"), systemImage: "trash", role: .destructive) { removing = alert }
                        }
                        .contextMenu {
                            Button(BankingCopy.string("banking.alert.remove"), systemImage: "trash", role: .destructive) { removing = alert }
                        }
                        .accessibilityAction(named: BankingCopy.string("banking.alert.remove")) { removing = alert }
                        .disabled(banking.working.contains(alert.id))
                }
            } header: {
                Text(BankingCopy.string("banking.alerts"))
            } footer: {
                SettingsFooter(BankingCopy.string("banking.alerts.footer \(model.capabilities.assistantName)"))
            }
        }
    }

    private func footer(_ page: BankingPage) -> String {
        let sync =
            page.lastSync.map { BankingCopy.string("banking.sync \(ages.ago($0, now: HubClock.now))") }
            ?? BankingCopy.string("banking.sync.never")
        return BankingCopy.string("banking.banks.footer \(page.consentDays)") + " " + sync
    }

    private func refresh(_ connection: BankConnection) async {
        guard let banking else { return }
        if let error = await banking.refresh(connection) {
            withAnimation { failure = error }
        } else {
            failure = nil
            model.toasts.show(
                ToastItem(BankingCopy.string("banking.refreshed \(connection.bank)"), symbol: "checkmark.circle", symbolColor: .hub.statusOk))
        }
    }

    private func disconnect(_ connection: BankConnection) async {
        guard let banking else { return }
        if let error = await banking.disconnect(connection) {
            withAnimation { failure = error }
        } else {
            failure = nil
            model.toasts.show(ToastItem(BankingCopy.string("banking.disconnected \(connection.bank)"), symbol: "checkmark.circle", symbolColor: .hub.statusOk))
        }
    }

    private func remove(_ alert: BankAlert) async {
        guard let banking else { return }
        if let error = await banking.remove(alert) { withAnimation { failure = error } } else { failure = nil }
    }
}

/// One bank: its accounts with their last balance, its consent, and Renouveler, Actualiser or
/// Déconnecter. Renewing stands out once the consent runs short; the rest waits in "Plus".
struct BankConnectionSection: View {
    let connection: BankConnection
    let working: Bool
    let renew: @MainActor () -> Void
    let refresh: @MainActor () -> Void
    let disconnect: @MainActor () -> Void

    private var needsRenewal: Bool { !connection.isAuthorized || connection.expiringSoon }

    var body: some View {
        Section {
            ForEach(connection.accounts) { account in
                BankAccountRow(account: account)
            }
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                Label(BankingCopy.consent(connection), systemImage: BankingCopy.consentSymbol(connection))
                    .font(.hub.footnote)
                    .foregroundStyle(BankingCopy.consentTone(connection))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if working {
                    ProgressView().controlSize(.small)
                } else if needsRenewal {
                    Button(BankingCopy.string("banking.renew"), action: renew)
                        .buttonStyle(.borderless)
                        .font(.hub.footnote.weight(.semibold))
                }
                Menu {
                    if !needsRenewal { Button(BankingCopy.string("banking.renew"), systemImage: "arrow.clockwise.circle", action: renew) }
                    Button(BankingCopy.string("banking.refresh"), systemImage: "arrow.triangle.2.circlepath", action: refresh)
                        .disabled(!connection.isAuthorized)
                    Button(BankingCopy.string("banking.disconnect"), systemImage: "xmark.circle", role: .destructive, action: disconnect)
                } label: {
                    Label(BankingCopy.string("banking.more"), systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .disabled(working)
                .accessibilityLabel(BankingCopy.string("banking.more"))
            }
        } header: {
            Text(connection.bank)
        }
    }
}

/// An account: its name and product, the last four digits of its IBAN, its last balance or a dash.
struct BankAccountRow: View {
    let account: BankAccount

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(account.name)
                    .font(.hub.rowTitle)
                Text(detail)
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            Spacer(minLength: Spacing.s)
            Text(account.balance.map { BankingCopy.amount($0.amount, currency: $0.currency.nonEmpty ?? account.currency) } ?? "—")
                .font(.hub.body.monospacedDigit())
                .foregroundStyle(account.balance == nil ? .secondary : .primary)
                .accessibilityLabel(account.balance == nil ? BankingCopy.string("banking.balance.none") : "")
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts: [String] = []
        if let product = account.product?.nonEmpty, product != account.name { parts.append(product) }
        if let tail = account.ibanTail?.nonEmpty { parts.append(BankingCopy.string("banking.account.tail \(tail)")) }
        return parts.joined(separator: " · ")
    }
}

/// A standing alert as one sentence, with how often it fired.
struct BankAlertRow: View {
    let alert: BankAlert
    let ages: RelativeAge

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(BankingCopy.alert(alert))
                .font(.hub.rowTitle)
                .foregroundStyle(alert.muted ? .secondary : .primary)
            if let line {
                Text(line)
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private var line: String? {
        if alert.muted { return BankingCopy.string("banking.alert.muted") }
        guard alert.fired > 0, let last = alert.lastFired else { return nil }
        return BankingCopy.string("banking.alert.fired \(ages.ago(last, now: HubClock.now))")
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .section(.banking)) }
        .previewEnvironment()
}
