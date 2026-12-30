import Foundation
import HubAPI
import HubCore
import HubDesign

/// The words of the assistant's name, character and face (`Identity.xcstrings`).
enum IdentityCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "Identity", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    /// "Version 2, un renard calme, visage actuel".
    static func version(_ version: FaceVersion, number: Int, isFace: Bool) -> String {
        [string("identity.version \(number)"), version.description, isFace ? string("identity.version.current") : ""]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    /// The hub's own sentence when it has one, else the message of DESIGN §10.
    static func problem(_ cause: IdentityStore.Cause) -> String {
        switch cause {
        case .unreadable: string("identity.import.unreadable")
        case .hub(.tooLarge): string("identity.import.too_big")
        case .hub(.notFound): string("identity.failed")
        case .hub(.invalid(_, let detail)) where !detail.isEmpty: detail
        case .hub(.upstream(let detail)) where !detail.isEmpty: detail
        case .hub(.server(409, "not_available"?, let detail?)), .hub(.server(409, "conflict"?, let detail?)): detail
        case .hub(let error): ErrorCopy.message(for: error.settingsErrorCase())
        }
    }
}
