import Foundation
import HubCore

// The health profile (§43). The suggestion is a fixed pair of bands once the figures it needs are
// there: the formula is the hub's.
extension MockServer {
    func healthProfileRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        guard parts.count == 1 else { throw .notFound }
        switch request.method {
        case "GET":
            return .json(healthProfilePage())
        case "PUT":
            db.healthProfile = try Self.merged(request.body, into: db.healthProfile)
            return .json(healthProfilePage())
        default:
            throw .notFound
        }
    }

    private static func merged(_ body: Data?, into profile: HealthProfile) throws(APIError) -> HealthProfile {
        guard let body, let sent = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
            let old = try? JSONEncoder().encode(profile),
            var fields = try? JSONSerialization.jsonObject(with: old) as? [String: Any]
        else { throw .invalid(field: "body", detail: "A profile is an object.") }
        if let weight = sent["weight_kg"] as? Double, !(20...400).contains(weight) {
            throw .invalid(field: "weight_kg", detail: "weight_kg must be a number between 20 and 400.")
        }
        for (name, value) in sent { fields[name] = value is NSNull ? nil : value }
        guard let data = try? JSONSerialization.data(withJSONObject: fields),
            let merged = try? JSONDecoder().decode(HealthProfile.self, from: data)
        else { throw .invalid(field: "body", detail: "A profile is an object.") }
        return merged
    }

    private func healthProfilePage() -> HealthProfilePage {
        let profile = db.healthProfile
        let missing = [
            profile.weightKg == nil ? "weight_kg" : nil, profile.heightCm == nil ? "height_cm" : nil,
            profile.birthYear == nil ? "birth_year" : nil, profile.activity == nil ? "activity" : nil,
        ].compactMap { $0 }
        return HealthProfilePage(
            profile: profile,
            weight: .init(value: profile.weightKg, source: profile.weightKg == nil ? nil : "typed"),
            targets: .init(
                kcal: .init(band: profile.kcal ?? db.targets.kcal, source: profile.kcal == nil ? "server" : "profile"),
                proteinG: .init(band: profile.proteinG ?? db.targets.proteinG, source: profile.proteinG == nil ? "server" : "profile")),
            suggested: .init(
                kcal: missing.isEmpty ? Band(low: 2600, high: 2850) : nil,
                proteinG: profile.weightKg == nil ? nil : Band(low: 95, high: 130), missing: missing),
            weightUnasked: profile.weightUnasked ?? true)
    }
}
