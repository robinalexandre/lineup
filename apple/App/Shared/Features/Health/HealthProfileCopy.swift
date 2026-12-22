import Foundation
import HubCore
import HubDesign

/// The words of Santé and Mon profil (`HealthProfile.xcstrings`).
enum HealthProfileCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "HealthProfile", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.locale(.hub).precision(.fractionLength(0...1)))
    }

    static func kcal(_ value: Double) -> String { string("health.figure.kcal \(number(value.rounded()))") }
    static func grams(_ value: Double) -> String { string("health.figure.grams \(number(value.rounded()))") }
    static func kilos(_ value: Double) -> String { string("health.figure.kilos \(number(value))") }

    static func kcal(_ band: Band) -> String { string("health.band.kcal \(number(band.low)) \(number(band.high))") }
    static func grams(_ band: Band) -> String { string("health.band.grams \(number(band.low)) \(number(band.high))") }

    static func sex(_ sex: ProfileSex) -> String {
        switch sex {
        case .female: string("health.sex.female")
        case .male: string("health.sex.male")
        case .unknown: string("health.unset")
        }
    }

    static func activity(_ activity: ProfileActivity) -> String {
        switch activity {
        case .sedentary: string("health.activity.sedentary")
        case .light: string("health.activity.light")
        case .moderate: string("health.activity.moderate")
        case .high: string("health.activity.high")
        case .unknown: string("health.unset")
        }
    }

    static func goal(_ goal: ProfileGoal) -> String {
        switch goal {
        case .lose: string("health.goal.lose")
        case .maintain: string("health.goal.maintain")
        case .gain: string("health.goal.gain")
        case .unknown: string("health.unset")
        }
    }

    /// What the hub refused, by the name the screen gives it.
    static func refused(_ field: String?) -> String {
        let name: String? =
            switch field {
            case "weight_kg": string("health.weight")
            case "height_cm": string("health.height")
            case "birth_year": string("health.birth_year")
            case "kcal": string("health.calories")
            case "protein_g": string("health.protein")
            case "goal_words": string("health.goal.words")
            default: nil
            }
        return name.map { string("health.invalid \($0)") } ?? string("health.invalid")
    }

    /// "Pour les calories, il manque : la taille, l'année de naissance."; `nil` when nothing is.
    static func missing(_ fields: [String]) -> String? {
        let names = fields.compactMap { field -> String? in
            switch field {
            case "weight_kg": string("health.missing.weight")
            case "height_cm": string("health.missing.height")
            case "birth_year": string("health.missing.birth_year")
            case "activity": string("health.missing.activity")
            default: nil
            }
        }
        return names.isEmpty ? nil : string("health.missing \(names.formatted(.list(type: .and).locale(.hub)))")
    }
}
