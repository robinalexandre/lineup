import Foundation
import HubCore

/// A bank's consent as the Apple app runs it (hub-api.md §41): the bank sends the browser back
/// to the hub's own callback, which answers a `303` to `/lineup/settings/banking?flow=<id>` on
/// the hub's host. `ASWebAuthenticationSession` catches that address before anything loads; the
/// app only reads the flow's id from it and asks the hub how the consent ended.
public enum BankConsent {
    public static let callbackPath = "/lineup/settings/banking"

    /// The host the session waits on: the paired hub's own name, without its port.
    public static func callbackHost(pairedHost: String) -> String? {
        ConnectorSignIn.hostname(pairedHost)?.host
    }

    public enum CallbackError: Error, Equatable, Sendable {
        /// Not the address this consent waits on.
        case wrongAddress
        case noFlow
    }

    /// The flow's id in the address the browser came back to, once the address is the hub's.
    public static func flowID(from callback: URL, host: String) throws(CallbackError) -> String {
        guard callback.scheme?.lowercased() == "https", callback.host()?.lowercased() == host.lowercased(),
            callback.path() == callbackPath
        else { throw .wrongAddress }
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let id = items.first(where: { $0.name == "flow" })?.value, !id.isEmpty else { throw .noFlow }
        return id
    }
}
