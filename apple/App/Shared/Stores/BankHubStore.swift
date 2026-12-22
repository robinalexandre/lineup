import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// The hubs' Comptes bancaires (hub-api.md §41): the connections split by space (a business
/// consent in Pro, the rest in Perso), and in Pro the Qonto organisations. The bank list itself
/// never asks the bank; an account's movements are read at the bank when its screen opens.
@MainActor
@Observable
final class BankHubStore {
    @ObservationIgnored let repository: Repository

    private(set) var page: BankingPage?
    private(set) var error: APIError?
    private(set) var qonto: QontoPage?
    private(set) var qontoError: APIError?
    private(set) var fetchedAt: Date?

    init(repository: Repository) {
        self.repository = repository
    }

    /// Reads the banks, and Qonto unless only Perso is shown; what the hub does not serve is dropped.
    func refresh(space: Space?, capabilities: HubCapabilities) async {
        if capabilities.isTurnedOff(.banking) {
            page = nil
            error = nil
        } else {
            do throws(APIError) {
                page = try await repository.client.send(Routes.Banking.page())
                error = nil
            } catch {
                if error != .cancelled { self.error = error }
                if error == .notFound { page = nil }
            }
        }
        if capabilities.isTurnedOff(.qonto) {
            qonto = nil
            qontoError = nil
        } else if space != .perso {
            do throws(APIError) {
                qonto = try await repository.client.send(Routes.Qonto.page())
                qontoError = nil
            } catch {
                if error == .notFound {
                    qonto = nil
                    qontoError = nil
                } else if error != .cancelled {
                    qontoError = error
                }
            }
        }
        fetchedAt = HubClock.now
    }

    func connections(in space: Space) -> [BankConnection] {
        (page?.connections ?? []).filter { $0.space == space }
    }

    /// Qonto belongs to Pro.
    func organisations(in space: Space) -> [QontoOrganisation] {
        space == .pro ? qonto?.organisations ?? [] : []
    }

    /// Every account of the space's banks, with its connection.
    func accounts(in space: Space) -> [(connection: BankConnection, account: BankAccount)] {
        connections(in: space).flatMap { connection in connection.accounts.map { (connection, $0) } }
    }

    func account(id: String) -> (connection: BankConnection, account: BankAccount)? {
        for connection in page?.connections ?? [] {
            if let account = connection.accounts.first(where: { $0.id == id }) { return (connection, account) }
        }
        return nil
    }

    /// The space's balances added up per currency, largest first.
    func totals(in space: Space) -> [BankTotal] {
        BankTotal.of(accounts(in: space).compactMap { pair in
            pair.account.balance.map { ($0.currency.isEmpty ? pair.account.currency ?? "EUR" : $0.currency, $0.amount) }
        })
    }

    /// Nothing to show in the space: no bank of it, and in Pro no Qonto.
    func isEmpty(_ space: Space) -> Bool {
        connections(in: space).isEmpty && organisations(in: space).isEmpty
    }

    func transactions(accountID: String, days: Int = 30) async throws(APIError) -> BankTransactionsPage {
        try await repository.client.send(Routes.Banking.transactions(accountID: accountID, days: days))
    }

    func qontoAccount(organisation: String, id: String) -> QontoAccount? {
        qonto?.organisations.first { $0.name == organisation }?.accounts.first { $0.id == id }
    }

    func qontoTransactions(organisation: String, accountID: String, days: Int = 30) async throws(APIError) -> BankTransactionsPage {
        try await repository.client.send(Routes.Qonto.transactions(organisation: organisation, accountID: accountID, days: days))
    }

    func qontoInvoice(organisation: String, id: String) async throws(APIError) -> QontoInvoiceDetail {
        try await repository.client.send(Routes.Qonto.invoice(organisation: organisation, id: id)).invoice
    }

    func qontoInvoicePDF(organisation: String, id: String) async throws(APIError) -> Data {
        try await repository.client.send(Routes.Qonto.invoicePDF(organisation: organisation, id: id))
    }

    /// The hub row's line: the totals, "No bank connected", or a placeholder until read. Pro's
    /// row leaves the hub when it has neither banks nor Qonto; its count is the overdue invoices.
    func summary(of space: Space, unpaired: Bool) -> PlaceSummary {
        guard fetchedAt != nil, page != nil || qonto != nil else {
            if space == .pro { return PlaceSummary(line: .about, isHidden: true) }
            return PlaceSummary(line: error == nil && !unpaired ? .loading : .about)
        }
        let overdue = organisations(in: space).reduce(0) { $0 + $1.unpaidInvoices.filter(\.overdue).count }
        if isEmpty(space) {
            return PlaceSummary(line: .text(BankingCopy.string("banking.empty")), isHidden: space == .pro)
        }
        let totals = totals(in: space) + BankTotal.of(organisations(in: space).flatMap { org in
            org.accounts.compactMap { account in account.balance.map { (account.currency, $0) } }
        })
        let line = BankTotal.of(totals.map { ($0.currency, $0.amount) }).map(\.formatted).joined(separator: " · ")
        return PlaceSummary(line: line.isEmpty ? .about : .text(line), count: overdue)
    }
}

/// A sum of balances in one currency.
struct BankTotal: Hashable, Identifiable {
    var currency: String
    var amount: Double

    var id: String { currency }
    var formatted: String { BankingCopy.amount(amount, currency: currency) }

    static func of(_ balances: [(String, Double)]) -> [BankTotal] {
        var sums: [String: Double] = [:]
        for (currency, amount) in balances { sums[currency.isEmpty ? "EUR" : currency, default: 0] += amount }
        return sums.map { BankTotal(currency: $0.key, amount: $0.value) }
            .sorted { abs($0.amount) == abs($1.amount) ? $0.currency < $1.currency : abs($0.amount) > abs($1.amount) }
    }
}
