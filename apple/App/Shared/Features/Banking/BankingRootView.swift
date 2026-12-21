import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Comptes bancaires (docs/hub-api.md §41): one screen for both hubs, given the space. Perso
/// lists the personal banks; Pro the business ones, then Qonto when the hub has it. Adding,
/// renewing and removing a bank stay in Réglages › Comptes bancaires, behind the gear.
struct BankingRootView: View {
    let route: BankingRoute

    var body: some View {
        switch route {
        case .accounts(let space): BankAccountsScreen(space: space)
        case .account(let id, let space): BankAccountScreen(accountID: id, space: space)
        }
    }
}

struct BankAccountsScreen: View {
    let space: Space
    @Environment(AppModel.self) private var model
    @Environment(HubCapabilities.self) private var capabilities
    @State private var invoice: QontoInvoice?
    private let ages = RelativeAge()

    private var store: BankHubStore { model.bankHub }
    private var showsBanks: Bool { capabilities.offers(HubFeature.banking) }
    private var showsQonto: Bool { space == .pro && capabilities.offers(HubFeature.qonto) }

    var body: some View {
        Form {
            if let error = store.error, showsBanks {
                Section { BankingErrorRow(error: error) { Task { await reload() } } }
            }
            if store.fetchedAt == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }
            } else {
                if showsBanks { banks }
                if showsQonto { QontoSections(store: store, open: { invoice = $0 }) }
            }
        }
        .settingsForm()
        .navigationTitle(space == .pro ? Place.proBanking.title : Place.persoBanking.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.automatic)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) { BankSettingsButton() }
        }
        .task { if store.fetchedAt == nil { await reload() } }
        .refreshable { await reload() }
        .sheet(item: $invoice) { QontoInvoiceSheet(invoice: $0) }
    }

    @ViewBuilder private var banks: some View {
        let accounts = store.accounts(in: space)
        if accounts.isEmpty {
            if !(showsQonto && !store.organisations(in: space).isEmpty) {
                Section { BankEmptyRow(space: space) }
            }
        } else {
            Section { BankTotalsHeader(totals: store.totals(in: space)) }
            Section {
                ForEach(accounts, id: \.account.id) { pair in
                    PaneLink(value: Route.banking(.account(id: pair.account.id, space: space))) {
                        BankAccountLine(bank: pair.connection.bank, account: pair.account, consent: pair.connection, ages: ages)
                    }
                }
            } header: {
                Text(BankingCopy.string("banking.hub.accounts"))
            }
        }
    }

    private func reload() async {
        await store.refresh(space: space, capabilities: capabilities)
    }
}

/// The gear of the toolbar: Réglages › Comptes bancaires, to add, renew or remove a bank.
struct BankSettingsButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button(BankingCopy.string("banking.hub.settings"), systemImage: "gearshape") {
            model.router.open(.settings(.section(.banking)))
        }
    }
}

/// A space without a bank: says so, and leads to Réglages to connect one.
struct BankEmptyRow: View {
    let space: Space
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(BankingCopy.string(space == .pro ? "banking.hub.empty.pro" : "banking.hub.empty.perso"))
                .font(.hub.rowTitle.weight(.semibold))
            Text(BankingCopy.string("banking.hub.empty.text"))
                .font(.hub.rowContext)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Spacing.xxs)
        Button(BankingCopy.string("banking.add"), systemImage: "plus.circle.fill") {
            model.router.open(.settings(.section(.banking)))
        }
    }
}

/// The balances added up, one line per currency.
struct BankTotalsHeader: View {
    let totals: [BankTotal]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(BankingCopy.string("banking.hub.total"))
                .font(.hub.footnote)
                .foregroundStyle(.secondary)
            if totals.isEmpty {
                Text(verbatim: "—").font(.hub.value).foregroundStyle(.secondary)
            }
            ForEach(totals) { total in
                Text(total.formatted).font(.hub.value)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }
}

/// An account in a hub's list: its name, the bank and the IBAN's last digits, its balance and
/// when the hub read it, or the consent's state when it needs renewing.
struct BankAccountLine: View {
    let bank: String
    let account: BankAccount
    var consent: BankConnection?
    let ages: RelativeAge

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(account.name.isEmpty ? bank : account.name)
                    .font(.hub.rowTitle)
                Text(detail)
                    .font(.hub.rowContext)
                    .foregroundStyle(.secondary)
                if let consent, !consent.isAuthorized || consent.expiringSoon {
                    Label(BankingCopy.consent(consent), systemImage: BankingCopy.consentSymbol(consent))
                        .font(.hub.footnote)
                        .foregroundStyle(BankingCopy.consentTone(consent))
                }
            }
            Spacer(minLength: Spacing.s)
            VStack(alignment: .trailing, spacing: Spacing.xxs) {
                Text(account.balance.map { BankingCopy.amount($0.amount, currency: $0.currency.isEmpty ? account.currency : $0.currency) } ?? "—")
                    .font(.hub.body.monospacedDigit())
                    .foregroundStyle(account.balance == nil ? .secondary : .primary)
                if let read = account.balance.flatMap({ $0.readAt ?? $0.at }) {
                    Text(ages.ago(read, now: HubClock.now))
                        .font(.hub.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts = [bank]
        if let tail = account.ibanTail, !tail.isEmpty { parts.append(BankingCopy.string("banking.account.tail \(tail)")) }
        return parts.joined(separator: " · ")
    }
}

/// One account: its balance, then the last 30 days read at the bank, newest first.
struct BankAccountScreen: View {
    let accountID: String
    let space: Space
    @Environment(AppModel.self) private var model
    @State private var page: BankTransactionsPage?
    @State private var error: APIError?
    @State private var loaded = false
    private let ages = RelativeAge()

    var body: some View {
        let found = model.bankHub.account(id: accountID)
        Form {
            if let found {
                Section {
                    BankAccountLine(bank: found.connection.bank, account: found.account, consent: found.connection, ages: ages)
                }
            }
            if let error {
                Section {
                    if case .server(_, "consent_ended"?, _) = error {
                        SettingsNotice(symbol: "exclamationmark.triangle.fill", tone: .hub.statusPending, text: BankingCopy.string("banking.account.consent_ended"))
                        BankSettingsButton()
                    } else {
                        BankingErrorRow(error: error) { Task { await load() } }
                    }
                }
            }
            if !loaded && error == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
            if let page {
                Section {
                    if page.transactions.isEmpty {
                        Text(BankingCopy.string("banking.account.empty"))
                            .font(.hub.rowContext)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(page.transactions) { BankTransactionRow(transaction: $0) }
                } header: {
                    Text(BankingCopy.string("banking.account.recent"))
                } footer: {
                    if let read = page.readAt { SettingsFooter(BankingCopy.string("banking.hub.read \(ages.ago(read, now: HubClock.now))")) }
                }
            }
        }
        .settingsForm()
        .navigationTitle(found?.account.name ?? (space == .pro ? Place.proBanking.title : Place.persoBanking.title))
        .toolbar {
            ToolbarItem(placement: .primaryAction) { BankSettingsButton() }
        }
        .task(id: accountID) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do throws(APIError) {
            page = try await model.bankHub.transactions(accountID: accountID)
            error = nil
        } catch {
            if error != .cancelled { self.error = error }
        }
        loaded = true
    }
}

/// A movement: its label and counterparty as plain text, its day, and its amount coloured by
/// direction; a pending one says so.
struct BankTransactionRow: View {
    let transaction: BankTransaction

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: transaction.counterparty.flatMap { $0.isEmpty ? nil : $0 } ?? transaction.label)
                    .font(.hub.rowTitle)
                    .lineLimit(2)
                Text(verbatim: context)
                    .font(.hub.rowContext)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: Spacing.s)
            VStack(alignment: .trailing, spacing: Spacing.xxs) {
                Text(BankingCopy.signed(transaction.signedAmount, currency: transaction.currency))
                    .font(.hub.body.monospacedDigit())
                    .foregroundStyle(transaction.direction == .in ? Color.hub.statusOkText : Color.primary)
                if transaction.status == .pending {
                    Text(BankingCopy.string("banking.account.pending"))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.statusPendingText)
                }
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private var context: String {
        var parts: [String] = []
        if let day = transaction.date.flatMap(BankingCopy.day(iso:)) { parts.append(day) }
        if let who = transaction.counterparty, !who.isEmpty, who != transaction.label { parts.append(transaction.label) }
        return parts.joined(separator: " · ")
    }
}

/// Pro's Qonto part, per organisation: its accounts, its unpaid invoices, its drafts.
struct QontoSections: View {
    let store: BankHubStore
    let open: (QontoInvoice) -> Void

    var body: some View {
        if let error = store.qontoError {
            Section { BankingErrorRow(error: error) {} }
        }
        ForEach(store.organisations(in: .pro)) { org in
            Section {
                if let error = org.error {
                    SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: error)
                }
                ForEach(org.accounts) { account in
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(account.name).font(.hub.rowTitle)
                            if let tail = account.ibanTail, !tail.isEmpty {
                                Text(BankingCopy.string("banking.account.tail \(tail)")).font(.hub.rowContext).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: Spacing.s)
                        Text(account.balance.map { BankingCopy.amount($0, currency: account.currency) } ?? "—")
                            .font(.hub.body.monospacedDigit())
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text(verbatim: "\(org.title) · Qonto")
            }
            invoices(org.unpaidInvoices, title: "banking.qonto.unpaid", empty: "banking.qonto.unpaid.none")
            invoices(org.draftInvoices, title: "banking.qonto.drafts", empty: "banking.qonto.drafts.none")
        }
    }

    private func invoices(_ list: [QontoInvoice], title: String.LocalizationValue, empty: String.LocalizationValue) -> some View {
        Section {
            if list.isEmpty {
                Text(BankingCopy.string(empty)).font(.hub.rowContext).foregroundStyle(.secondary)
            }
            ForEach(list) { invoice in
                Button { open(invoice) } label: { QontoInvoiceRow(invoice: invoice) }
                    .buttonStyle(.plain)
            }
        } header: {
            Text(BankingCopy.string(title))
        }
    }
}

struct QontoInvoiceRow: View {
    let invoice: QontoInvoice

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: invoice.client ?? "—").font(.hub.rowTitle).lineLimit(1)
                Text(verbatim: context)
                    .font(.hub.rowContext)
                    .foregroundStyle(invoice.overdue ? Color.hub.statusAttentionText : .secondary)
            }
            Spacer(minLength: Spacing.s)
            Text(invoice.amount.map { BankingCopy.amount($0, currency: invoice.currency) } ?? "—")
                .font(.hub.body.monospacedDigit())
        }
        .contentShape(Rectangle())
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private var context: String {
        var parts: [String] = [invoice.number ?? BankingCopy.string("banking.qonto.no_number")]
        if let due = invoice.dueOn.flatMap(BankingCopy.day(iso:)) { parts.append(BankingCopy.string("banking.qonto.due \(due)")) }
        if invoice.overdue { parts.append(BankingCopy.string("banking.qonto.overdue")) }
        return parts.joined(separator: " · ")
    }
}

/// An invoice's details, read-only.
struct QontoInvoiceSheet: View {
    let invoice: QontoInvoice
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent(BankingCopy.string("banking.qonto.client"), value: invoice.client ?? "—")
                    LabeledContent(BankingCopy.string("banking.qonto.number"), value: invoice.number ?? BankingCopy.string("banking.qonto.no_number"))
                    LabeledContent(BankingCopy.string("banking.qonto.amount"), value: invoice.amount.map { BankingCopy.amount($0, currency: invoice.currency) } ?? "—")
                    LabeledContent(BankingCopy.string("banking.qonto.status"), value: invoice.status)
                    if let issued = invoice.issuedOn.flatMap(BankingCopy.day(iso:)) {
                        LabeledContent(BankingCopy.string("banking.qonto.issued"), value: issued)
                    }
                    if let due = invoice.dueOn.flatMap(BankingCopy.day(iso:)) {
                        LabeledContent(BankingCopy.string("banking.qonto.due_on"), value: due)
                            .foregroundStyle(invoice.overdue ? Color.hub.statusAttentionText : .primary)
                    }
                }
            }
            .settingsForm()
            .navigationTitle(invoice.number ?? BankingCopy.string("banking.qonto.invoice"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(CommonCopy.done) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

#Preview {
    NavigationStack { BankingRootView(route: .accounts(space: .pro)) }
        .previewEnvironment()
}
