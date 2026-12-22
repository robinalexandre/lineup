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
        case .qontoAccount(let organisation, let id): QontoAccountScreen(organisation: organisation, accountID: id)
        }
    }
}

struct BankAccountsScreen: View {
    let space: Space
    @Environment(AppModel.self) private var model
    @Environment(HubCapabilities.self) private var capabilities
    @State private var opened: OpenedInvoice?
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
                if showsQonto { QontoSections(store: store, open: { opened = $0 }) }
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
        .sheet(item: $opened) { QontoInvoiceSheet(opened: $0) }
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
    private let ages = RelativeAge()

    var body: some View {
        let found = model.bankHub.account(id: accountID)
        BankMovementsForm(id: accountID, load: { () async throws(APIError) in try await model.bankHub.transactions(accountID: accountID) }) {
            if let found {
                Section {
                    BankAccountLine(bank: found.connection.bank, account: found.account, consent: found.connection, ages: ages)
                }
            }
        }
        .navigationTitle(found?.account.name ?? (space == .pro ? Place.proBanking.title : Place.persoBanking.title))
        .toolbar {
            ToolbarItem(placement: .primaryAction) { BankSettingsButton() }
        }
    }
}

/// One Qonto account: its balance, then its movements like any other bank's.
struct QontoAccountScreen: View {
    let organisation: String
    let accountID: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let account = model.bankHub.qontoAccount(organisation: organisation, id: accountID)
        BankMovementsForm(
            id: accountID, missing: BankingCopy.string("banking.qonto.movements_missing"),
            load: { () async throws(APIError) in
                try await model.bankHub.qontoTransactions(organisation: organisation, accountID: accountID)
            }
        ) {
            if let account {
                Section { QontoAccountRow(account: account) }
            }
        }
        .navigationTitle(account?.name ?? Place.proBanking.title)
    }
}

/// An account's `header`, then its last 30 days read at the bank when the screen opens, newest first.
struct BankMovementsForm<Header: View>: View {
    let id: String
    /// What a `404` means here, when it is not the shared error's.
    var missing: String?
    let load: () async throws(APIError) -> BankTransactionsPage
    @ViewBuilder let header: Header
    @State private var page: BankTransactionsPage?
    @State private var error: APIError?
    @State private var loaded = false
    private let ages = RelativeAge()

    var body: some View {
        Form {
            header
            if let error {
                Section {
                    if error == .notFound, let missing {
                        SettingsNotice(symbol: "arrow.down.circle", tone: .hub.statusPending, text: missing)
                    } else if case .server(_, "consent_ended"?, _) = error {
                        SettingsNotice(symbol: "exclamationmark.triangle.fill", tone: .hub.statusPending, text: BankingCopy.string("banking.account.consent_ended"))
                        BankSettingsButton()
                    } else {
                        BankingErrorRow(error: error) { Task { await read() } }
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
        .task(id: id) { await read() }
        .refreshable { await read() }
    }

    private func read() async {
        do throws(APIError) {
            page = try await load()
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
    let open: (OpenedInvoice) -> Void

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
                    PaneLink(value: Route.banking(.qontoAccount(organisation: org.name, id: account.id))) {
                        QontoAccountRow(account: account)
                    }
                }
            } header: {
                Text(verbatim: "\(org.title) · Qonto")
            }
            invoices(org.unpaidInvoices, of: org, title: "banking.qonto.unpaid", empty: "banking.qonto.unpaid.none")
            invoices(org.draftInvoices, of: org, title: "banking.qonto.drafts", empty: "banking.qonto.drafts.none")
        }
    }

    private func invoices(_ list: [QontoInvoice], of org: QontoOrganisation, title: String.LocalizationValue, empty: String.LocalizationValue) -> some View {
        Section {
            if list.isEmpty {
                Text(BankingCopy.string(empty)).font(.hub.rowContext).foregroundStyle(.secondary)
            }
            ForEach(list) { invoice in
                Button { open(OpenedInvoice(organisation: org.name, invoice: invoice)) } label: { QontoInvoiceRow(invoice: invoice) }
                    .buttonStyle(.plain)
            }
        } header: {
            Text(BankingCopy.string(title))
        }
    }
}

struct QontoAccountRow: View {
    let account: QontoAccount

    var body: some View {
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
}

/// An invoice tapped, with the organisation it is read from.
struct OpenedInvoice: Identifiable {
    let organisation: String
    let invoice: QontoInvoice

    var id: String { "\(organisation)/\(invoice.id)" }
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

/// The invoice itself: its PDF when Qonto has one, a draft's too, else its lines and totals.
struct QontoInvoiceSheet: View {
    let opened: OpenedInvoice
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var detail: QontoInvoiceDetail?
    @State private var pdf: Data?
    @State private var file: URL?
    @State private var error: APIError?
    @State private var pdfFailed = false
    @State private var loading = true

    private var invoice: QontoInvoice { detail?.invoice ?? opened.invoice }
    private var title: String { opened.invoice.number ?? BankingCopy.string("banking.qonto.invoice") }

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let pdf {
                    SessionPDFPreview(data: pdf)
                        .ignoresSafeArea(edges: .bottom)
                } else {
                    details
                }
            }
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if let file {
                    ToolbarItem(placement: .primaryAction) { ShareLink(item: file) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(CommonCopy.done) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 640)
        #endif
        .task { await load() }
        .onDisappear { if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
    }

    private var details: some View {
        Form {
            if let error {
                Section { BankingErrorRow(error: error) { Task { await load() } } }
            }
            if pdfFailed {
                Section { SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: BankingCopy.string("banking.qonto.pdf_failed")) }
            }
            Section {
                LabeledContent(BankingCopy.string("banking.qonto.client"), value: invoice.client ?? "—")
                LabeledContent(BankingCopy.string("banking.qonto.number"), value: invoice.number ?? BankingCopy.string("banking.qonto.no_number"))
                LabeledContent(BankingCopy.string("banking.qonto.status"), value: status)
                if let issued = invoice.issuedOn.flatMap(BankingCopy.day(iso:)) {
                    LabeledContent(BankingCopy.string("banking.qonto.issued"), value: issued)
                }
                if let due = invoice.dueOn.flatMap(BankingCopy.day(iso:)) {
                    LabeledContent(BankingCopy.string("banking.qonto.due_on"), value: due)
                        .foregroundStyle(invoice.overdue ? Color.hub.statusAttentionText : .primary)
                }
                if let header = detail?.header { Text(verbatim: header).font(.hub.rowContext) }
            } footer: {
                if detail?.hasPDF == false, invoice.status == "draft" { SettingsFooter(BankingCopy.string("banking.qonto.draft_note")) }
            }
            if let items = detail?.items, !items.isEmpty {
                Section {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        QontoInvoiceLine(item: item, currency: invoice.currency)
                    }
                }
            }
            Section {
                if let net = detail?.net { LabeledContent(BankingCopy.string("banking.qonto.net"), value: amount(net)) }
                if let vat = detail?.vatAmount { LabeledContent(BankingCopy.string("banking.qonto.vat"), value: amount(vat)) }
                LabeledContent(BankingCopy.string("banking.qonto.amount"), value: invoice.amount.map(amount) ?? "—")
                    .fontWeight(.semibold)
            }
            ForEach([detail?.terms, detail?.footer].compactMap { $0 }, id: \.self) { words in
                Section { Text(verbatim: words).font(.hub.footnote).foregroundStyle(.secondary) }
            }
        }
        .settingsForm()
    }

    private var status: String {
        switch invoice.status {
        case "draft": BankingCopy.string("banking.qonto.status.draft")
        case "unpaid": BankingCopy.string("banking.qonto.status.unpaid")
        default: invoice.status
        }
    }

    private func amount(_ value: Double) -> String { BankingCopy.amount(value, currency: invoice.currency) }

    /// An older server knows no detail (`404`): what the list gave is still shown.
    private func load() async {
        loading = true
        error = nil
        pdfFailed = false
        defer { loading = false }
        do throws(APIError) {
            detail = try await model.bankHub.qontoInvoice(organisation: opened.organisation, id: opened.invoice.id)
        } catch {
            if error != .cancelled, error != .notFound { self.error = error }
            return
        }
        guard detail?.hasPDF == true else { return }
        do throws(APIError) {
            let data = try await model.bankHub.qontoInvoicePDF(organisation: opened.organisation, id: opened.invoice.id)
            file = savedCopy(data)
            pdf = data
        } catch {
            pdfFailed = error != .cancelled
        }
    }

    /// A copy under the invoice's name for the Share button, removed when the sheet closes.
    private func savedCopy(_ data: Data) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appending(path: "invoice-\(UUID().uuidString)", directoryHint: .isDirectory)
        let name = title.map { $0.isLetter || $0.isNumber || "-_ ".contains($0) ? $0 : "_" }
        let url = folder.appending(path: "\(String(name)).pdf", directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

/// A line of an invoice: what, how many at which price, and its sum without VAT.
struct QontoInvoiceLine: View {
    let item: QontoInvoiceItem
    let currency: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: item.title).font(.hub.rowTitle)
                if let description = item.description {
                    Text(verbatim: description).font(.hub.rowContext).foregroundStyle(.secondary)
                }
                if let quantity = item.quantity, let price = item.unitPrice {
                    Text(verbatim: "\(quantity.formatted(.number.locale(.hub))) × \(BankingCopy.amount(price, currency: currency))")
                        .font(.hub.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: Spacing.s)
            Text(item.subtotal.map { BankingCopy.amount($0, currency: currency) } ?? "—")
                .font(.hub.body.monospacedDigit())
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack { BankingRootView(route: .accounts(space: .pro)) }
        .previewEnvironment()
}
