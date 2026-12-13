import Foundation
import HubCore
import HubDesign

/// The words of Réglages › Bilan d'usage (`Usage.xcstrings`), and the readable name of a slug the
/// hub counted (`sessions.list` is "Sessions · list").
enum UsageStatsCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "Usage", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    /// The first word of a name that the app has a word for: `usage.name.<word>` in the catalogue.
    private static func word(_ part: String) -> String? {
        let key = "usage.name.\(part)"
        let found = String(localized: String.LocalizationValue(key), table: "Usage", bundle: Bundle.main.inAppLanguage, locale: .hub)
        return found == key ? nil : found
    }

    /// `pr.attention` → "PR · attention", `api.sessions` → "Sessions", `settings.section.data` →
    /// "Réglages · section data". What the app has no word for is shown as it is, readable.
    static func title(of slug: String) -> String {
        var parts = slug.split(separator: ".").map(String.init)
        if parts.first == "api", parts.count > 1 { parts.removeFirst() }
        guard let first = parts.first else { return slug }
        let head = word(first) ?? first.replacingOccurrences(of: "_", with: " ")
        let rest = parts.dropFirst().map { $0.replacingOccurrences(of: "_", with: " ") }
        return ([head] + rest).joined(separator: " · ")
    }

    /// 1900 → "1,9 s".
    static func seconds(_ ms: Int) -> String {
        let value = (Double(ms) / 1000).formatted(.number.precision(.fractionLength(1)).locale(.hub))
        return string("usage.seconds \(value)")
    }

    static func window(_ days: Int) -> String { string("usage.window.days \(days)") }

    static func retention(_ days: Int) -> String { string("usage.retention.days \(days)") }
}
