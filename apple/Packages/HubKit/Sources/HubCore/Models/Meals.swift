import Foundation

// The food journal (docs/hub-api.md §9.2).

public enum MealMoment: String, LenientEnum, CaseIterable {
    case breakfast
    case lunch
    case snack
    case aperitif
    case dinner
    case unknown

    public static let unknownValue = MealMoment.unknown
}

public enum EstimateAuthor: String, LenientEnum, CaseIterable {
    case assistant
    case user
    case unknown

    public static let unknownValue = EstimateAuthor.unknown
}

public struct MealEstimate: Codable, Hashable, Sendable {
    public var proteinG: Double
    public var kcal: Double
    public var fatG: Double?
    public var carbsG: Double?
    /// One short French line: what was counted.
    public var comment: String
    public var at: Date?
    /// The assistant, or the user's own correction.
    public var by: EstimateAuthor?
    /// `true` when the last new estimate failed: these are the previous figures.
    public var failed: Bool?

    public init(
        proteinG: Double, kcal: Double, fatG: Double? = nil, carbsG: Double? = nil, comment: String = "",
        at: Date? = nil, by: EstimateAuthor? = nil, failed: Bool? = nil
    ) {
        self.proteinG = proteinG
        self.kcal = kcal
        self.fatG = fatG
        self.carbsG = carbsG
        self.comment = comment
        self.at = at
        self.by = by
        self.failed = failed
    }

    enum CodingKeys: String, CodingKey {
        case kcal, comment, at, by, failed
        case proteinG = "protein_g"
        case fatG = "fat_g"
        case carbsG = "carbs_g"
    }

    public var lastAttemptFailed: Bool { failed == true }
}

extension MealEstimate {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        proteinG = try c.decode(Double.self, forKey: .proteinG)
        kcal = try c.decode(Double.self, forKey: .kcal)
        fatG = try c.decodeIfPresent(Double.self, forKey: .fatG)
        carbsG = try c.decodeIfPresent(Double.self, forKey: .carbsG)
        comment = try c.text(.comment)
        at = try c.decodeIfPresent(Date.self, forKey: .at)
        by = try c.decodeIfPresent(EstimateAuthor.self, forKey: .by)
        failed = try c.decodeIfPresent(Bool.self, forKey: .failed)
    }
}

/// The recipe a meal is portions of, as it was when the meal was noted (API §9.2): the
/// estimate counts the share eaten, and the meal reads whole once the recipe changes or goes.
public struct MealRecipe: Codable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var servings: String
    public var portions: Double
    public var ingredients: [Ingredient]

    public init(id: String, title: String, servings: String = "", portions: Double = 1, ingredients: [Ingredient] = []) {
        self.id = id
        self.title = title
        self.servings = servings
        self.portions = portions
        self.ingredients = ingredients
    }

    enum CodingKeys: String, CodingKey {
        case id, title, servings, portions, ingredients
    }
}

extension MealRecipe {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.text(.title)
        servings = try c.text(.servings)
        portions = try c.decodeIfPresent(Double.self, forKey: .portions) ?? 1
        ingredients = try c.list([Ingredient].self, .ingredients)
    }
}

/// `POST /meals`'s `recipe`: which recipe, and how many of its portions were eaten.
public struct RecipePortion: Codable, Hashable, Sendable {
    public static let range: ClosedRange<Double> = 0.25...50

    public var id: String
    public var portions: Double

    public init(id: String, portions: Double = 1) {
        self.id = id
        self.portions = portions
    }
}

public struct Meal: Codable, Hashable, Sendable, Identifiable, SpaceScoped {
    /// 12 hex characters.
    public var id: String
    public var date: LocalDay
    public var time: String
    public var moment: MealMoment
    public var text: String
    /// `<sha256>.jpg` for `GET /meal-photos/<name>`, empty for none.
    public var photo: String
    public var tz: String?
    public var estimate: MealEstimate?
    public var createdAt: Date?
    public var updatedAt: Date?
    public var space: Space
    /// Set when the meal was noted from a recipe ("Ajouter comme repas").
    public var recipe: MealRecipe?

    public init(
        id: String, date: LocalDay, time: String, moment: MealMoment, text: String = "", photo: String = "",
        tz: String? = nil, estimate: MealEstimate? = nil, createdAt: Date? = nil, updatedAt: Date? = nil,
        space: Space = .perso, recipe: MealRecipe? = nil
    ) {
        self.id = id
        self.date = date
        self.time = time
        self.moment = moment
        self.text = text
        self.photo = photo
        self.tz = tz
        self.estimate = estimate
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.space = space
        self.recipe = recipe
    }

    enum CodingKeys: String, CodingKey {
        case id, date, time, moment, text, photo, tz, estimate, space, recipe
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public var localTime: LocalTime? { LocalTime(time) }
    public var hasPhoto: Bool { !photo.isEmpty }
}

extension Meal {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        date = try c.decode(LocalDay.self, forKey: .date)
        time = try c.text(.time)
        moment = try c.decode(MealMoment.self, forKey: .moment)
        text = try c.text(.text)
        photo = try c.text(.photo)
        tz = try c.decodeIfPresent(String.self, forKey: .tz)
        estimate = try c.decodeIfPresent(MealEstimate.self, forKey: .estimate)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
        space = try c.decodeIfPresent(Space.self, forKey: .space) ?? .perso
        recipe = try c.decodeIfPresent(MealRecipe.self, forKey: .recipe)
    }
}

/// What the app shows of a meal's estimate (§9.2, last paragraph).
public enum EstimateState: Hashable, Sendable {
    case estimating
    case shown(MealEstimate)
    /// "Estimation indisponible · Réessayer".
    case unavailable
}

public struct MealTotals: Codable, Hashable, Sendable {
    public var proteinG: Double
    public var kcal: Double
    public var fatG: Double
    public var carbsG: Double
    public var meals: Int
    /// How many of them have an estimate.
    public var estimated: Int

    public init(proteinG: Double = 0, kcal: Double = 0, fatG: Double = 0, carbsG: Double = 0, meals: Int = 0, estimated: Int = 0) {
        self.proteinG = proteinG
        self.kcal = kcal
        self.fatG = fatG
        self.carbsG = carbsG
        self.meals = meals
        self.estimated = estimated
    }

    enum CodingKeys: String, CodingKey {
        case kcal, meals, estimated
        case proteinG = "protein_g"
        case fatG = "fat_g"
        case carbsG = "carbs_g"
    }
}

/// One of the latest days with meals, for the 7-day strip and the calendar.
public struct MealDaySummary: Codable, Hashable, Sendable, Identifiable {
    public var date: LocalDay
    public var proteinG: Double
    public var kcal: Double
    public var fatG: Double
    public var carbsG: Double
    public var meals: Int
    public var estimated: Int

    public init(
        date: LocalDay, proteinG: Double = 0, kcal: Double = 0, fatG: Double = 0, carbsG: Double = 0,
        meals: Int = 0, estimated: Int = 0
    ) {
        self.date = date
        self.proteinG = proteinG
        self.kcal = kcal
        self.fatG = fatG
        self.carbsG = carbsG
        self.meals = meals
        self.estimated = estimated
    }

    enum CodingKeys: String, CodingKey {
        case date, kcal, meals, estimated
        case proteinG = "protein_g"
        case fatG = "fat_g"
        case carbsG = "carbs_g"
    }

    public var id: LocalDay { date }
}

/// The assistant's word on a whole day (API §9.2, "The day's advice"): balanced or not, and what to add
/// or change. The French text is the model's, shown as it is.
public struct MealAdvice: Codable, Hashable, Sendable {
    public struct Suggestion: Codable, Hashable, Sendable {
        public var text: String
        /// One of the user's recipes that fits; the app opens it.
        public var recipe: RecipeLink?

        public init(text: String, recipe: RecipeLink? = nil) {
            self.text = text
            self.recipe = recipe
        }

        enum CodingKeys: String, CodingKey {
            case text, recipe
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            text = try c.text(.text)
            recipe = try? c.decodeIfPresent(RecipeLink.self, forKey: .recipe)
        }
    }

    public struct RecipeLink: Codable, Hashable, Sendable {
        public var id: String
        public var title: String

        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    public var balanced: Bool
    public var headline: String
    /// May be empty.
    public var summary: String
    /// Up to four.
    public var suggestions: [Suggestion]
    public var at: Date?
    /// `false` once the day's meals changed since it was made: a new one is usually under way.
    public var fresh: Bool

    public init(
        balanced: Bool, headline: String, summary: String = "", suggestions: [Suggestion] = [], at: Date? = nil,
        fresh: Bool = true
    ) {
        self.balanced = balanced
        self.headline = headline
        self.summary = summary
        self.suggestions = suggestions
        self.at = at
        self.fresh = fresh
    }

    enum CodingKeys: String, CodingKey {
        case balanced, headline, summary, suggestions, at, fresh
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        balanced = try c.decodeIfPresent(Bool.self, forKey: .balanced) ?? false
        headline = try c.text(.headline)
        summary = try c.text(.summary)
        suggestions = try c.list([Suggestion].self, .suggestions).filter { !$0.text.isEmpty }
        at = try c.decodeIfPresent(Date.self, forKey: .at)
        fresh = try c.decodeIfPresent(Bool.self, forKey: .fresh) ?? true
    }
}

/// What the day screen shows of the day's advice.
public enum AdviceState: Hashable, Sendable {
    /// Nothing to show: no meal, or no advice and none under way.
    case none
    /// No advice yet, the assistant is making one.
    case advising
    /// `stale`: the meals changed since; `updating`: a new one is under way.
    case shown(MealAdvice, stale: Bool, updating: Bool)
}

/// `GET /meals?date=`
public struct MealsDay: Codable, Hashable, Sendable {
    public var date: LocalDay
    public var meals: [Meal]
    public var totals: MealTotals
    /// Meals whose estimate is under way.
    public var estimating: [String]
    /// The assistant's word on the day; `nil` before the first one (or from a server without it).
    public var advice: MealAdvice?
    /// A new advice is being made.
    public var advising: Bool
    public var targets: MealTargets
    /// The targets someone set (`kcal`, `protein_g`): `targets` holds a general figure for the
    /// others, not shown. `nil` from a hub up to 1.22.0, where both are.
    public var targetsSet: [String]?
    /// The French label of each moment, from the server (`breakfast` → `Petit-déj`).
    public var moments: [String: String]
    /// The 30 latest days with meals, up to `date`, newest first.
    public var days: [MealDaySummary]

    public init(
        date: LocalDay, meals: [Meal] = [], totals: MealTotals = MealTotals(), estimating: [String] = [],
        advice: MealAdvice? = nil, advising: Bool = false,
        targets: MealTargets = MealTargets(), moments: [String: String] = [:], days: [MealDaySummary] = [],
        targetsSet: [String]? = nil
    ) {
        self.date = date
        self.meals = meals
        self.totals = totals
        self.estimating = estimating
        self.advice = advice
        self.advising = advising
        self.targets = targets
        self.targetsSet = targetsSet
        self.moments = moments
        self.days = days
    }

    enum CodingKeys: String, CodingKey {
        case date, meals, totals, estimating, advice, advising, targets, moments, days
        case targetsSet = "targets_set"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try c.decode(LocalDay.self, forKey: .date)
        meals = try c.decode([Meal].self, forKey: .meals)
        totals = try c.decode(MealTotals.self, forKey: .totals)
        estimating = try c.decode([String].self, forKey: .estimating)
        advice = try? c.decodeIfPresent(MealAdvice.self, forKey: .advice)
        advising = try c.decodeIfPresent(Bool.self, forKey: .advising) ?? false
        targets = try c.decode(MealTargets.self, forKey: .targets)
        targetsSet = try? c.decodeIfPresent([String].self, forKey: .targetsSet)
        moments = try c.decode([String: String].self, forKey: .moments)
        days = try c.decode([MealDaySummary].self, forKey: .days)
    }

    public var proteinTarget: Band? { targets.shown("protein_g", \.proteinG, set: targetsSet) }
    public var kcalTarget: Band? { targets.shown("kcal", \.kcal, set: targetsSet) }

    /// The advice of a day with meals, in the state the card draws.
    public var adviceState: AdviceState {
        guard !meals.isEmpty else { return .none }
        if let advice, !advice.headline.isEmpty {
            return .shown(advice, stale: !advice.fresh, updating: advising)
        }
        return advising ? .advising : .none
    }

    public func estimateState(of meal: Meal) -> EstimateState {
        if estimating.contains(meal.id) { return .estimating }
        if let estimate = meal.estimate { return .shown(estimate) }
        return .unavailable
    }

    public func label(of moment: MealMoment) -> String? {
        moments[moment.rawValue]
    }
}

/// `POST /meals`, `PUT /meals/{id}`. `photo` is a JPEG data URL; on an edit, `.keep`
/// leaves the field out so the photo stays, `.remove` sends `null`.
public struct MealIn: Encodable, Hashable, Sendable {
    public enum Photo: Hashable, Sendable {
        case keep
        case remove
        case jpeg(Data)
        /// No photo on a new meal: `"photo": ""`.
        case empty
    }

    public var date: LocalDay
    public var time: LocalTime
    public var moment: MealMoment
    public var text: String
    public var photo: Photo
    public var tz: String?
    /// A new meal made of a recipe's portions; a `PUT` keeps the one the meal has.
    public var recipe: RecipePortion?

    public init(
        date: LocalDay, time: LocalTime, moment: MealMoment, text: String, photo: Photo, tz: String? = nil,
        recipe: RecipePortion? = nil
    ) {
        self.date = date
        self.time = time
        self.moment = moment
        self.text = text
        self.photo = photo
        self.tz = tz
        self.recipe = recipe
    }

    enum CodingKeys: String, CodingKey {
        case date, time, moment, text, photo, tz, recipe
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(date, forKey: .date)
        try c.encode(time, forKey: .time)
        try c.encode(moment, forKey: .moment)
        try c.encode(text, forKey: .text)
        switch photo {
        case .keep: break
        case .remove: try c.encodeNil(forKey: .photo)
        case .empty: try c.encode("", forKey: .photo)
        case .jpeg(let data): try c.encode("data:image/jpeg;base64," + data.base64EncodedString(), forKey: .photo)
        }
        try c.encodeIfPresent(tz, forKey: .tz)
        try c.encodeIfPresent(recipe, forKey: .recipe)
    }
}

/// `PUT /meals/{id}/estimate`: the user's own figures.
public struct EstimateCorrection: Codable, Hashable, Sendable {
    public var proteinG: Double
    public var kcal: Double
    public var fatG: Double?
    public var carbsG: Double?
    public var comment: String?

    public init(proteinG: Double, kcal: Double, fatG: Double? = nil, carbsG: Double? = nil, comment: String? = nil) {
        self.proteinG = proteinG
        self.kcal = kcal
        self.fatG = fatG
        self.carbsG = carbsG
        self.comment = comment
    }

    enum CodingKeys: String, CodingKey {
        case kcal, comment
        case proteinG = "protein_g"
        case fatG = "fat_g"
        case carbsG = "carbs_g"
    }
}

/// `POST /meals/advice?date=` (`202`): the advice the day has meanwhile, and whether a new one started.
public struct MealAdviceResponse: Codable, Hashable, Sendable {
    public var advice: MealAdvice?
    public var advising: Bool

    public init(advice: MealAdvice? = nil, advising: Bool = false) {
        self.advice = advice
        self.advising = advising
    }

    enum CodingKeys: String, CodingKey {
        case advice, advising
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        advice = try? c.decodeIfPresent(MealAdvice.self, forKey: .advice)
        advising = try c.decodeIfPresent(Bool.self, forKey: .advising) ?? false
    }
}

/// `POST /meals`, `PUT /meals/{id}`, `PUT /meals/{id}/estimate`; `estimating` is set by
/// `POST /meals/{id}/estimate` (`202`).
public struct MealResponse: Codable, Hashable, Sendable {
    public var meal: Meal
    public var estimating: Bool?

    public init(meal: Meal, estimating: Bool? = nil) {
        self.meal = meal
        self.estimating = estimating
    }
}
