import Foundation
import HubCore

/// The error cases the app shows to a person (DESIGN §10). `HubAPI.APIError` maps onto these,
/// so the French copy lives here and never in a view.
public enum ErrorCase: Hashable, Sendable {
    case unauthorized
    case notFound
    case runsByItself
    case hostUnreachable
    /// GitHub said no to a host action: its reason is shown, and retrying would not help.
    case hostRefused(detail: String)
    case nameTaken
    case changedElsewhere
    case tooLarge
    /// A 422: the server's `detail` is shown under its field, else as a toast.
    case invalid(field: String?, detail: String?)
    case rateLimited
    /// A 502: GitHub or the config repo did not answer. `dataFrom` is the time of the data kept.
    case upstream(dataFrom: Date?)
    /// A 5xx or a timeout. `lastSync` is the last successful sync.
    case server(lastSync: Date?)
    case offline
    case unknown
}

public enum ErrorCopy {
    public static func message(for error: ErrorCase, now: Date = HubClock.now, ages: RelativeAge = RelativeAge()) -> String {
        switch error {
        case .unauthorized: CommonCopy.string("error.unauthorized")
        case .notFound: CommonCopy.string("error.not_found")
        case .runsByItself: CommonCopy.string("error.runs_by_itself")
        case .hostUnreachable: CommonCopy.string("error.host_unreachable")
        case .hostRefused(let detail):
            detail.isEmpty ? CommonCopy.string("error.host_refused.unknown") : CommonCopy.string("error.host_refused \(detail)")
        case .nameTaken: CommonCopy.string("error.name_taken")
        case .changedElsewhere: CommonCopy.string("error.changed_elsewhere")
        case .tooLarge: CommonCopy.string("error.too_large")
        case .invalid(_, let detail): detail ?? CommonCopy.string("error.unknown")
        case .rateLimited: CommonCopy.string("error.rate_limited")
        case .upstream(let date):
            if let date { CommonCopy.string("error.upstream \(ages.clock(date))") } else { CommonCopy.string("error.upstream.unknown") }
        case .server(let date):
            if let date { CommonCopy.string("error.server \(ages.ago(date, now: now))") } else { CommonCopy.string("error.server.unknown") }
        case .offline: CommonCopy.string("error.offline")
        case .unknown: CommonCopy.string("error.unknown")
        }
    }

    /// The one line of a write taken back (DESIGN §4.5): "Rappel « Pain » : pas enregistré · Hors ligne."
    public static func rollback(_ label: String, _ error: ErrorCase, now: Date = HubClock.now) -> String {
        rollback(label, reason: message(for: error, now: now))
    }

    /// The same line with a screen's own wording of the reason.
    public static func rollback(_ label: String, reason: String) -> String {
        CommonCopy.string("rollback.toast \(label) \(reason)")
    }

    /// Whether the message comes with "Réessayer".
    public static func isRetryable(_ error: ErrorCase) -> Bool {
        switch error {
        case .upstream, .server, .offline, .unknown, .rateLimited: true
        default: false
        }
    }

    /// The SF Symbol that goes with the message in a banner or a toast.
    public static func symbol(for error: ErrorCase) -> String {
        switch error {
        case .offline: "wifi.slash"
        case .unauthorized: "lock.slash"
        case .notFound: "questionmark.folder"
        case .hostRefused: "hand.raised"
        case .changedElsewhere: "arrow.triangle.branch"
        case .upstream, .server: "icloud.slash"
        case .rateLimited: "hourglass"
        default: "exclamationmark.triangle"
        }
    }
}
