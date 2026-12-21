import Foundation
import HubAPI
import HubCore
import HubDesign
import SwiftUI

extension String {
    fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}

/// The Bank accounts screen's words (`Banking.xcstrings`).
enum BankingCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "Banking", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func amount(_ value: Double, currency: String?) -> String {
        value.formatted(.currency(code: currency?.nonEmpty ?? "EUR").locale(.hub))
    }

    static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated).year().locale(.hub)) }

    /// "+2 450,00 €" for money in, "−62,40 €" for money out.
    static func signed(_ value: Double, currency: String?) -> String {
        value.formatted(.currency(code: currency?.nonEmpty ?? "EUR").sign(strategy: .always()).locale(.hub))
    }

    /// A bank's or Qonto's `YYYY-MM-DD`, as the app says a day; `nil` for anything else.
    static func day(iso: String) -> String? {
        guard let day = LocalDay(iso) else { return nil }
        return day.noon(in: .current).formatted(.dateTime.day().month(.abbreviated).locale(.hub))
    }

    /// "Consentement jusqu'au 24 févr. 2027", "Expire dans 5 j · 2 déc. 2026", "Consentement expiré"…
    static func consent(_ connection: BankConnection) -> String {
        let until = connection.validUntil.map(day) ?? ""
        switch connection.status {
        case .authorized where connection.expiringSoon && connection.daysLeft == 0: return string("banking.consent.today")
        case .authorized where connection.expiringSoon: return string("banking.consent.expiring \(connection.daysLeft) \(until)")
        case .authorized: return string("banking.consent.authorized \(until)")
        case .expired: return string("banking.consent.expired")
        case .revoked: return string("banking.consent.revoked")
        case .unknown: return string("banking.consent.unknown")
        }
    }

    /// A consent that needs a new sign-in soon, or now.
    static func consentTone(_ connection: BankConnection) -> Color {
        switch connection.status {
        case .authorized where connection.expiringSoon: .hub.statusPendingText
        case .authorized: .hub.statusOkText
        case .expired, .revoked, .unknown: .hub.statusAttentionText
        }
    }

    static func consentSymbol(_ connection: BankConnection) -> String {
        switch connection.status {
        case .authorized where connection.expiringSoon: "clock.badge.exclamationmark"
        case .authorized: "checkmark.seal.fill"
        case .expired, .revoked, .unknown: "exclamationmark.triangle.fill"
        }
    }

    /// An alert as one sentence: what it watches, on which account, for which words.
    static func alert(_ alert: BankAlert) -> String {
        let account = alert.account?.nonEmpty ?? string("banking.alert.any_account")
        let amount = alert.amount.map { self.amount($0, currency: alert.currency) } ?? ""
        switch alert.kind {
        case .balanceBelow: return string("banking.alert.balance_below \(amount) \(account)")
        case .balanceAbove: return string("banking.alert.balance_above \(amount) \(account)")
        case .incomingTransfer:
            if let match = alert.match?.nonEmpty { return string("banking.alert.incoming \(match) \(account)") }
            return string("banking.alert.incoming.any \(account)")
        case .expenseAbove: return string("banking.alert.expense \(amount) \(account)")
        case .unknown: return string("banking.alert.unknown \(alert.kind.rawValue)")
        }
    }

    static func flowEnded(_ flow: BankFlow) -> String {
        switch flow.status {
        case .declined: string("banking.flow.declined")
        case .expired: string("banking.flow.expired")
        default: flow.error?.nonEmpty ?? string("banking.flow.failed")
        }
    }

    /// What the hub refused, said for the user; `nil` for an error the shared row explains.
    static func message(_ error: APIError) -> String? {
        switch error {
        case .notFound, .disabled: string("banking.error.off")
        case .upstream(let detail): detail.isEmpty ? string("banking.error.upstream") : string("banking.error.upstream.detail \(detail)")
        case .invalid(_, let detail): detail.isEmpty ? string("banking.error.invalid") : detail
        case .badRequest(let detail): detail.isEmpty ? string("banking.error.invalid") : detail
        default: nil
        }
    }

    /// "Production", "Sandbox", or the aggregator's own word.
    static func environment(_ application: BankingApplication) -> String {
        switch application.environment {
        case "production": string("banking.setup.env.production")
        case "sandbox": string("banking.setup.env.sandbox")
        default: application.environment
        }
    }

    /// What the setup's routes refused (§41.1): the server's own words when it has them in the
    /// app's language, the app's for the codes it answers in English only.
    @MainActor static func setupMessage(_ error: APIError) -> String {
        switch error {
        case .server(_, "no_key"?, _): string("banking.setup.error.no_key")
        case .server(_, "bad_key"?, _): string("banking.setup.error.bad_key")
        case .upstream(let detail): detail.isEmpty ? string("banking.error.upstream") : string("banking.error.upstream.detail \(detail)")
        default: FeatureConfigureSheet.message(for: error)
        }
    }
}

/// A notice for what the hub refused, or the shared error row with its retry.
struct BankingErrorRow: View {
    let error: APIError
    let retry: @MainActor () -> Void

    var body: some View {
        if let text = BankingCopy.message(error) {
            SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: text)
        } else {
            SettingsErrorRow(error: error, retry: retry)
        }
    }
}
