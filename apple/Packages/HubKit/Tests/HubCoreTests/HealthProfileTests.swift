import Foundation
import HubCore
import Testing

@Suite struct HealthProfileTests {
    private func json(_ value: some Encodable) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    @Test func onlyWhatChangedIsSentAndAnEmptiedFieldIsNull() throws {
        let old = HealthProfile(weightKg: 80, heightCm: 180, birthYear: 1990, goal: .gain, kcal: Band(low: 2600, high: 2800))
        var new = old
        new.weightKg = 79.5
        new.goal = nil
        new.weightUnasked = false
        let sent = try json(new.changes(from: old))
        #expect(Set(sent.keys) == ["weight_kg", "goal", "weight_unasked"])
        #expect(sent["weight_kg"] as? Double == 79.5)
        #expect(sent["goal"] is NSNull)
        #expect(sent["weight_unasked"] as? Bool == false)
        #expect(old.changes(from: old).isEmpty)
    }

    @Test func aBandIsSentAsTwoNumbers() throws {
        let sent = try json(HealthProfile(proteinG: Band(low: 95, high: 130)).changes(from: HealthProfile()))
        #expect(sent["protein_g"] as? [Double] == [95, 130])
    }

    @Test func aPageOfTheHubDecodesWithWhatANewerOneAdds() throws {
        let page = try JSONDecoder().decode(
            HealthProfilePage.self,
            from: Data(
                #"""
                {"profile": {"weight_kg": 80, "height_cm": null, "birth_year": null, "sex": null, "activity": "extreme",
                             "goal": "gain", "goal_words": null, "kcal": null, "protein_g": [95, 130],
                             "weight_unasked": null, "updated_at": null, "shoe_size": 43},
                 "weight": {"value": 78.2, "source": "measured"},
                 "targets": {"protein_g": {"band": [95, 130], "source": "profile"}},
                 "suggested": {"kcal": null, "protein_g": [125, 170], "missing": ["height_cm"], "held": null},
                 "weight_unasked": true, "choices": {}}
                """#.utf8))
        #expect(page.profile.activity == .unknown && page.profile.goal == .gain)
        #expect(page.weight.isMeasured && page.targets.kcal == nil)
        #expect(page.targets.proteinG?.isFromServer == false)
        #expect(page.suggested.missing == ["height_cm"])
    }

    @Test func aTargetNobodySetHasNoGauge() throws {
        func meals(_ set: String) throws -> MealsToday {
            try JSONDecoder().decode(
                MealsToday.self,
                from: Data(
                    #"{"date": "2026-12-22", "meals": 1, "protein_g": 40, "kcal": 600, "targets": {"protein_g": [60, 100], "kcal": [2000, 2500]}\#(set)}"#.utf8))
        }
        let older = try meals("")
        #expect(older.proteinGauge != nil && older.kcalGauge != nil)
        let one = try meals(#", "targets_set": ["kcal"]"#)
        #expect(one.proteinGauge == nil && one.kcalGauge?.state == .under)
    }
}
