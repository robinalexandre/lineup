import Foundation
import HubCore

/// The profile as it is being typed: the figures as text, so an unfinished one is not lost.
struct HealthProfileDraft: Equatable {
    var weight = ""
    var height = ""
    var birthYear = ""
    var sex: ProfileSex?
    var activity: ProfileActivity?
    var goal: ProfileGoal?
    var goalWords = ""
    var kcalLow = ""
    var kcalHigh = ""
    var proteinLow = ""
    var proteinHigh = ""
    var weightUnasked = true

    static let wordsLimit = 200

    init(_ page: HealthProfilePage) {
        let profile = page.profile
        weight = Self.text(profile.weightKg)
        height = Self.text(profile.heightCm)
        birthYear = profile.birthYear.map(String.init) ?? ""
        sex = profile.sex == .unknown ? nil : profile.sex
        activity = profile.activity == .unknown ? nil : profile.activity
        goal = profile.goal == .unknown ? nil : profile.goal
        goalWords = profile.goalWords ?? ""
        kcalLow = Self.text(profile.kcal?.low)
        kcalHigh = Self.text(profile.kcal?.high)
        proteinLow = Self.text(profile.proteinG?.low)
        proteinHigh = Self.text(profile.proteinG?.high)
        weightUnasked = page.weightUnasked
    }

    /// What to send, or `nil` while a figure can't be read or a target has only one end.
    func changes(from page: HealthProfilePage) -> HealthProfilePatch? {
        guard let weight = Self.figure(weight), let height = Self.figure(height), let year = Self.figure(birthYear),
            let kcal = Self.band(kcalLow, kcalHigh), let protein = Self.band(proteinLow, proteinHigh)
        else { return nil }
        let words = goalWords.trimmingCharacters(in: .whitespacesAndNewlines)
        // A value this version doesn't know shows as empty; left alone, it is not erased.
        let old = page.profile
        let new = HealthProfile(
            weightKg: weight.value, heightCm: height.value, birthYear: year.value.map { Int($0) },
            sex: sex ?? (old.sex == .unknown ? .unknown : nil),
            activity: activity ?? (old.activity == .unknown ? .unknown : nil),
            goal: goal ?? (old.goal == .unknown ? .unknown : nil),
            goalWords: words.isEmpty ? nil : words, kcal: kcal.value, proteinG: protein.value,
            weightUnasked: weightUnasked)
        var before = old
        before.weightUnasked = page.weightUnasked
        return new.changes(from: before)
    }

    mutating func use(_ suggestion: HealthProfilePage.Suggestion) {
        if let kcal = suggestion.kcal {
            kcalLow = Self.text(kcal.low)
            kcalHigh = Self.text(kcal.high)
        }
        if let protein = suggestion.proteinG {
            proteinLow = Self.text(protein.low)
            proteinHigh = Self.text(protein.high)
        }
    }

    private struct Read<Value> { var value: Value? }

    private static func figure(_ text: String) -> Read<Double>? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if cleaned.isEmpty { return Read(value: nil) }
        guard let value = Double(cleaned), value.isFinite, (0...100_000).contains(value) else { return nil }
        return Read(value: value)
    }

    private static func band(_ low: String, _ high: String) -> Read<Band>? {
        guard let low = figure(low), let high = figure(high) else { return nil }
        switch (low.value, high.value) {
        case (nil, nil): return Read(value: nil)
        case (let low?, let high?) where low <= high: return Read(value: Band(low: low, high: high))
        default: return nil
        }
    }

    /// No grouping: the text is edited and read back.
    private static func text(_ value: Double?) -> String {
        value.map { $0.formatted(.number.locale(.hub).grouping(.never).precision(.fractionLength(0...1))) } ?? ""
    }
}
