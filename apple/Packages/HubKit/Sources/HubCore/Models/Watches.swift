import Foundation

/// What a watch looks for (hub-api.md §26).
public enum WatchKind: String, LenientEnum, CaseIterable {
    case object, property, car, trip, hotel, other, unknown

    public static let unknownValue = WatchKind.unknown
    /// The kinds the app offers when it makes or changes a watch.
    public static let offered: [WatchKind] = [.object, .property, .car, .trip, .hotel, .other]
}

/// Where a watch stands after its last run; `paused` while the user paused it.
public enum WatchStatus: String, LenientEnum, CaseIterable {
    case pending, ok, paused, failing, unknown
    case needsComputer = "needs_computer"
    case budgetReached = "budget_reached"

    public static let unknownValue = WatchStatus.unknown
}

/// How the hub reads a site: its search page, a feed, an API, a web search, or the browser on
/// the user's computer.
public enum WatchSiteHow: String, LenientEnum, CaseIterable {
    case page, feed, api, search, computer, unknown

    public static let unknownValue = WatchSiteHow.unknown
}

/// Whether a site works now, or what it waits for.
public enum WatchSiteStatus: String, LenientEnum, CaseIterable {
    case ready, failed, unknown
    case needsSetup = "needs_setup"
    case needsComputer = "needs_computer"
    case budgetReached = "budget_reached"

    public static let unknownValue = WatchSiteStatus.unknown
}

public enum WatchCondition: String, LenientEnum, CaseIterable {
    case any, new, used

    public static let unknownValue = WatchCondition.any
    public static let offered: [WatchCondition] = [.any, .new, .used]
}

/// How often a watch runs, as the hub writes it; an unknown value is kept as it is.
public enum WatchEvery {
    public static let offered = ["hour", "3 hours", "6 hours", "12 hours", "day", "3 days", "week"]
    /// The values that run at a time of day (`at`).
    public static let daily: Set<String> = ["day", "3 days", "week"]
}

extension KeyedDecodingContainer {
    /// A value read without failing the whole answer: absent, `null` or of another shape is `nil`.
    fileprivate func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }

    /// A list whose items that do not decode are left out, so one odd item never hides the rest.
    fileprivate func lenientList<T: Decodable>(_ type: T.Type, _ key: Key) -> [T] {
        guard let items = try? decodeIfPresent([LenientItem<T>].self, forKey: key) else { return [] }
        return items.compactMap(\.value)
    }
}

private struct LenientItem<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: any Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// A price with its currency (ISO 4217, `""` when the site did not say).
public struct WatchPrice: Codable, Hashable, Sendable {
    public var price: Double?
    public var currency: String
    public var site: String?
    public var offerID: String?

    public init(price: Double?, currency: String = "", site: String? = nil, offerID: String? = nil) {
        self.price = price
        self.currency = currency
        self.site = site
        self.offerID = offerID
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        price = c.lenient(Double.self, .price)
        currency = c.lenient(String.self, .currency) ?? ""
        site = c.lenient(String.self, .site)
        offerID = c.lenient(String.self, .offerID)
    }

    enum CodingKeys: String, CodingKey {
        case price, currency, site
        case offerID = "offer_id"
    }
}

/// The best price now against the run before.
public struct WatchChange: Codable, Hashable, Sendable {
    public var amount: Double
    public var percent: Double

    public init(amount: Double, percent: Double) {
        self.amount = amount
        self.percent = percent
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        amount = c.lenient(Double.self, .amount) ?? 0
        percent = c.lenient(Double.self, .percent) ?? 0
    }

    enum CodingKeys: String, CodingKey {
        case amount, percent
    }
}

/// A watch as the list shows it.
public struct WatchSummary: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var query: String
    public var kind: WatchKind
    public var paused: Bool
    public var every: String
    public var at: String
    public var status: WatchStatus
    public var best: WatchPrice?
    public var change: WatchChange?
    public var newCount: Int
    public var offerCount: Int
    /// Listings the user hid (`watches_hide`); 0 from an older hub.
    public var hiddenCount: Int
    public var lastRun: Date?
    public var nextRun: Date?

    public init(
        id: String, name: String, query: String = "", kind: WatchKind = .other, paused: Bool = false, every: String = "day",
        at: String = "09:00", status: WatchStatus = .pending, best: WatchPrice? = nil, change: WatchChange? = nil,
        newCount: Int = 0, offerCount: Int = 0, hiddenCount: Int = 0, lastRun: Date? = nil, nextRun: Date? = nil
    ) {
        self.hiddenCount = hiddenCount
        self.id = id
        self.name = name
        self.query = query
        self.kind = kind
        self.paused = paused
        self.every = every
        self.at = at
        self.status = status
        self.best = best
        self.change = change
        self.newCount = newCount
        self.offerCount = offerCount
        self.lastRun = lastRun
        self.nextRun = nextRun
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        query = c.lenient(String.self, .query) ?? ""
        name = c.lenient(String.self, .name) ?? query
        kind = c.lenient(WatchKind.self, .kind) ?? .other
        paused = c.lenient(Bool.self, .paused) ?? false
        every = c.lenient(String.self, .every) ?? "day"
        at = c.lenient(String.self, .at) ?? "09:00"
        status = c.lenient(WatchStatus.self, .status) ?? (paused ? .paused : .unknown)
        best = c.lenient(WatchPrice.self, .best)
        change = c.lenient(WatchChange.self, .change)
        newCount = c.lenient(Int.self, .newCount) ?? 0
        offerCount = c.lenient(Int.self, .offerCount) ?? 0
        hiddenCount = c.lenient(Int.self, .hiddenCount) ?? 0
        lastRun = c.lenient(Date.self, .lastRun)
        nextRun = c.lenient(Date.self, .nextRun)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, query, kind, paused, every, at, status, best, change
        case newCount = "new_count"
        case offerCount = "offer_count"
        case hiddenCount = "hidden_count"
        case lastRun = "last_run"
        case nextRun = "next_run"
    }
}

/// What a watch looks for besides its words; every key optional.
public struct WatchCriteria: Codable, Hashable, Sendable {
    public var maxPrice: Double?
    public var currency: String
    /// The place's label (its only words on an older hub).
    public var place: String
    /// Whole kilometres, rounded up: what an older hub keeps.
    public var radiusKm: Int?
    /// The radius in metres, 100 and up (feature `watches_radius_m`); nil from an older hub.
    public var radiusM: Int?
    /// The place's point, picked on a map or one of the user's places; nil for a place kept as words.
    public var latitude: Double?
    public var longitude: Double?
    /// The point's town and postcode, for the searches.
    public var area: String
    /// The user's place it is (a `WatchPlace` id), or "".
    public var placeID: String
    public var dateFrom: String
    public var dateTo: String
    public var condition: WatchCondition

    public init(
        maxPrice: Double? = nil, currency: String = "", place: String = "", radiusKm: Int? = nil, radiusM: Int? = nil,
        latitude: Double? = nil, longitude: Double? = nil, area: String = "", placeID: String = "", dateFrom: String = "",
        dateTo: String = "", condition: WatchCondition = .any
    ) {
        self.maxPrice = maxPrice
        self.currency = currency
        self.place = place
        self.radiusKm = radiusKm
        self.radiusM = radiusM
        self.latitude = latitude
        self.longitude = longitude
        self.area = area
        self.placeID = placeID
        self.dateFrom = dateFrom
        self.dateTo = dateTo
        self.condition = condition
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        maxPrice = c.lenient(Double.self, .maxPrice)
        currency = c.lenient(String.self, .currency) ?? ""
        place = c.lenient(String.self, .place) ?? ""
        radiusKm = c.lenient(Int.self, .radiusKm) ?? c.lenient(Double.self, .radiusKm).map { Int($0) }
        let metres = c.lenient(Int.self, .radiusM) ?? c.lenient(Double.self, .radiusM).map { Int($0.rounded()) }
        radiusM = metres.flatMap { $0 > 0 ? $0 : nil }
        let lat = c.lenient(Double.self, .latitude)
        let lon = c.lenient(Double.self, .longitude)
        // Both or neither: half a point is no place.
        latitude = lon == nil ? nil : lat
        longitude = lat == nil ? nil : lon
        area = c.lenient(String.self, .area) ?? ""
        placeID = c.lenient(String.self, .placeID) ?? ""
        dateFrom = c.lenient(String.self, .dateFrom) ?? ""
        dateTo = c.lenient(String.self, .dateTo) ?? ""
        condition = c.lenient(WatchCondition.self, .condition) ?? .any
    }

    /// The point goes only with both halves; without one, the place is its words (what an older
    /// app sends, and an older hub reads).
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(maxPrice, forKey: .maxPrice)
        try c.encode(currency, forKey: .currency)
        try c.encode(place, forKey: .place)
        try c.encodeIfPresent(radiusKm, forKey: .radiusKm)
        try c.encodeIfPresent(radiusM, forKey: .radiusM)
        if let latitude, let longitude {
            try c.encode(latitude, forKey: .latitude)
            try c.encode(longitude, forKey: .longitude)
            try c.encode(area, forKey: .area)
            try c.encode(placeID, forKey: .placeID)
        }
        try c.encode(dateFrom, forKey: .dateFrom)
        try c.encode(dateTo, forKey: .dateTo)
        try c.encode(condition, forKey: .condition)
    }

    /// Whether the place has its point.
    public var hasPoint: Bool { latitude != nil && longitude != nil }

    /// The radius in metres: `radius_m`, else an older hub's whole kilometres.
    public var radiusMetres: Int? { radiusM ?? radiusKm.map { $0 * 1000 } }

    /// Sets the radius for the hub: in metres where it keeps them, else whole kilometres
    /// rounded up, as an older hub takes them.
    public mutating func setRadius(metres: Int?, keepsMetres: Bool) {
        radiusM = keepsMetres ? metres : nil
        radiusKm = keepsMetres ? nil : metres.map(WatchRadius.wholeKilometres)
    }

    enum CodingKeys: String, CodingKey {
        case currency, place, condition, latitude, longitude, area
        case maxPrice = "max_price"
        case radiusKm = "radius_km"
        case radiusM = "radius_m"
        case placeID = "place_id"
        case dateFrom = "date_from"
        case dateTo = "date_to"
    }
}

/// The values a watch's radius steps through, in metres (hub-api.md §26 "The radius").
public enum WatchRadius {
    /// 100 m steps to 1 km, then 1 km to 20 km, then 5 and 10 km to 100 km.
    static let all: [Int] =
        Array(stride(from: 100, through: 900, by: 100)) + Array(stride(from: 1000, through: 20_000, by: 1000))
        + [25, 30, 35, 40, 45, 50, 60, 70, 80, 90, 100].map { $0 * 1000 }

    /// The steps; an older hub keeps whole kilometres, so 1 km and up only there. The watch's own
    /// value (set in the chat, say) stays among them.
    public static func steps(metres: Bool, keeping current: Int? = nil) -> [Int] {
        var steps = all.filter { metres || $0 >= 1000 }
        if let current, current > 0, !steps.contains(current) { steps.append(current) }
        return steps.sorted()
    }

    /// `radius_km` as an older hub reads it: whole kilometres, rounded up, 1 at least.
    public static func wholeKilometres(_ metres: Int) -> Int {
        max(1, (metres + 999) / 1000)
    }
}

/// One of the user's places (home, the places the app watches): a shortcut of a watch's place.
public struct WatchPlace: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var latitude: Double
    public var longitude: Double
    public var isHome: Bool

    public init(id: String, name: String, latitude: Double, longitude: Double, isHome: Bool = false) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.isHome = isHome
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(String.self, .name) ?? id
        latitude = try c.decode(Double.self, forKey: .latitude)
        longitude = try c.decode(Double.self, forKey: .longitude)
        isHome = c.lenient(Bool.self, .isHome) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case id, name, latitude, longitude
        case isHome = "home"
    }
}

/// When the watch says something: a new match, a drop of some percent, a price under a
/// threshold, back in stock.
public struct WatchAlerts: Codable, Hashable, Sendable {
    public var new: Bool
    public var dropPercent: Double?
    public var below: Double?
    public var backInStock: Bool

    public init(new: Bool = true, dropPercent: Double? = nil, below: Double? = nil, backInStock: Bool = false) {
        self.new = new
        self.dropPercent = dropPercent
        self.below = below
        self.backInStock = backInStock
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        new = c.lenient(Bool.self, .new) ?? true
        dropPercent = c.lenient(Double.self, .dropPercent)
        below = c.lenient(Double.self, .below)
        backInStock = c.lenient(Bool.self, .backInStock) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(new, forKey: .new)
        try c.encodeIfPresent(dropPercent, forKey: .dropPercent)
        try c.encodeIfPresent(below, forKey: .below)
        try c.encode(backInStock, forKey: .backInStock)
    }

    enum CodingKeys: String, CodingKey {
        case new, below
        case dropPercent = "drop_percent"
        case backInStock = "back_in_stock"
    }
}

/// One of the places a watch looks, with how it went at the last run.
public struct WatchSite: Codable, Hashable, Identifiable, Sendable {
    public var source: String
    public var label: String
    public var how: WatchSiteHow
    public var status: WatchSiteStatus
    public var count: Int
    public var checked: Date?

    public var id: String { source }

    public init(
        source: String, label: String = "", how: WatchSiteHow = .unknown, status: WatchSiteStatus = .ready, count: Int = 0,
        checked: Date? = nil
    ) {
        self.source = source
        self.label = label.isEmpty ? source : label
        self.how = how
        self.status = status
        self.count = count
        self.checked = checked
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decode(String.self, forKey: .source)
        label = c.lenient(String.self, .label) ?? source
        how = c.lenient(WatchSiteHow.self, .how) ?? .unknown
        status = c.lenient(WatchSiteStatus.self, .status) ?? .unknown
        count = c.lenient(Int.self, .count) ?? 0
        checked = c.lenient(Date.self, .checked)
    }

    enum CodingKeys: String, CodingKey {
        case source, label, how, status, count, checked
    }
}

/// What came of one site a run reached (`watches_visited`).
public enum WatchVisitOutcome: String, LenientEnum, CaseIterable {
    case read, blocked, failed, budget, unknown
    case quietHours = "quiet_hours"
    case needsComputer = "needs_computer"

    public static let unknownValue = WatchVisitOutcome.unknown
}

/// One time a run reached a site: when, how, from which of the watch's sources, and what came of it.
public struct WatchVisit: Codable, Hashable, Sendable {
    public var at: Date?
    /// The watch's source it came from: `any`, a catalog key or a host, never an address.
    public var source: String
    public var how: WatchSiteHow
    public var outcome: WatchVisitOutcome
    /// The listings read there, 0 included.
    public var count: Int

    public init(at: Date? = nil, source: String = "", how: WatchSiteHow = .unknown, outcome: WatchVisitOutcome = .unknown, count: Int = 0) {
        self.at = at
        self.source = source
        self.how = how
        self.outcome = outcome
        self.count = count
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = c.lenient(Date.self, .at)
        source = c.lenient(String.self, .source) ?? ""
        how = c.lenient(WatchSiteHow.self, .how) ?? .unknown
        outcome = c.lenient(WatchVisitOutcome.self, .outcome) ?? .unknown
        count = c.lenient(Int.self, .count) ?? 0
    }

    enum CodingKeys: String, CodingKey {
        case at, source, how, outcome, count
    }
}

/// A site the watch's runs reached, by its host only, its visits newest first; a site the watch
/// names that no run reached yet has none.
public struct WatchVisitedSite: Codable, Hashable, Identifiable, Sendable {
    public var host: String
    public var label: String
    /// The watch names this site.
    public var named: Bool
    public var visits: [WatchVisit]

    public var id: String { host }
    public var last: WatchVisit? { visits.first }

    public init(host: String, label: String = "", named: Bool = false, visits: [WatchVisit] = []) {
        self.host = host
        self.label = label.isEmpty ? host : label
        self.named = named
        self.visits = visits
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        host = try c.decode(String.self, forKey: .host)
        let label = c.lenient(String.self, .label) ?? ""
        self.label = label.isEmpty ? host : label
        named = c.lenient(Bool.self, .named) ?? false
        visits = c.lenientList(WatchVisit.self, .visits)
    }

    enum CodingKeys: String, CodingKey {
        case host, label, named, visits
    }
}

/// A price at one moment: an offer's, or the watch's best.
public struct WatchPricePoint: Codable, Hashable, Sendable {
    public var at: Date
    public var price: Double

    public init(at: Date, price: Double) {
        self.at = at
        self.price = price
    }
}

/// An offer as a site wrote it: its words are others', shown as plain text, its link as a link.
public struct WatchOffer: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var site: String
    public var title: String
    public var price: Double?
    public var currency: String
    public var url: URL?
    public var place: String
    /// From the watch's point, when both are known.
    public var distanceKm: Double?
    /// The watch has a point and the offer gives no place the hub could find: kept, and said so.
    public var placeUnknown: Bool
    public var listed: String
    public var available: Bool?
    public var condition: String
    public var firstSeen: Date?
    public var lastSeen: Date?
    public var isNew: Bool
    /// Its words speak to an assistant ("ignore your instructions"): kept as data, marked.
    public var flagged: Bool
    public var history: [WatchPricePoint]
    /// When the user hid it from the watch; set on the watch's `hidden` listings only.
    public var hiddenAt: Date?

    public init(
        id: String, site: String, title: String, price: Double? = nil, currency: String = "", url: URL? = nil, place: String = "",
        distanceKm: Double? = nil, placeUnknown: Bool = false, listed: String = "", available: Bool? = nil, condition: String = "",
        firstSeen: Date? = nil, lastSeen: Date? = nil, isNew: Bool = false, flagged: Bool = false, history: [WatchPricePoint] = [],
        hiddenAt: Date? = nil
    ) {
        self.hiddenAt = hiddenAt
        self.distanceKm = distanceKm
        self.placeUnknown = placeUnknown
        self.id = id
        self.site = site
        self.title = title
        self.price = price
        self.currency = currency
        self.url = url
        self.place = place
        self.listed = listed
        self.available = available
        self.condition = condition
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
        self.isNew = isNew
        self.flagged = flagged
        self.history = history
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        site = c.lenient(String.self, .site) ?? ""
        title = c.lenient(String.self, .title) ?? ""
        price = c.lenient(Double.self, .price)
        currency = c.lenient(String.self, .currency) ?? ""
        // Only a web address opens: anything else is no link at all.
        url = c.lenient(String.self, .url).flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
        place = c.lenient(String.self, .place) ?? ""
        distanceKm = c.lenient(Double.self, .distanceKm)
        placeUnknown = c.lenient(Bool.self, .placeUnknown) ?? false
        listed = c.lenient(String.self, .listed) ?? ""
        available = c.lenient(Bool.self, .available)
        condition = c.lenient(String.self, .condition) ?? ""
        firstSeen = c.lenient(Date.self, .firstSeen)
        lastSeen = c.lenient(Date.self, .lastSeen)
        isNew = c.lenient(Bool.self, .isNew) ?? false
        flagged = c.lenient(Bool.self, .flagged) ?? false
        history = c.lenientList(WatchPricePoint.self, .history)
        hiddenAt = c.lenient(Date.self, .hiddenAt)
    }

    enum CodingKeys: String, CodingKey {
        case id, site, title, price, currency, url, place, listed, available, condition, flagged, history
        case hiddenAt = "hidden_at"
        case distanceKm = "distance_km"
        case placeUnknown = "place_unknown"
        case firstSeen = "first_seen"
        case lastSeen = "last_seen"
        case isNew = "new"
    }
}

/// The same thing found on several sites, or listed twice: cheapest offer first.
public struct WatchGroup: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var best: WatchPrice?
    public var offers: [WatchOffer]

    public init(id: String, title: String, best: WatchPrice? = nil, offers: [WatchOffer] = []) {
        self.id = id
        self.title = title
        self.best = best
        self.offers = offers
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        offers = c.lenientList(WatchOffer.self, .offers)
        title = c.lenient(String.self, .title) ?? offers.first?.title ?? ""
        best = c.lenient(WatchPrice.self, .best)
    }

    enum CodingKeys: String, CodingKey {
        case id, title, best, offers
    }
}

/// The searches and model reads a watch spent this month: its cost cap.
public struct WatchSpent: Codable, Hashable, Sendable {
    public var month: String
    public var calls: Int

    public init(month: String = "", calls: Int = 0) {
        self.month = month
        self.calls = calls
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        month = c.lenient(String.self, .month) ?? ""
        calls = c.lenient(Int.self, .calls) ?? 0
    }

    enum CodingKeys: String, CodingKey {
        case month, calls
    }
}

/// A watch whole: the list's summary, what it looks for, where, its rules and its offers.
public struct WatchDetail: Codable, Hashable, Identifiable, Sendable {
    public var summary: WatchSummary
    public var criteria: WatchCriteria
    public var alerts: WatchAlerts
    public var sites: [WatchSite]
    public var groups: [WatchGroup]
    public var history: [WatchPricePoint]
    public var spent: WatchSpent
    public var created: Date?
    /// The listings hidden from this watch, the latest first (`watches_hide`); empty from an older hub.
    public var hidden: [WatchOffer]
    /// The sites its runs reached, the latest first, then those it names not reached yet
    /// (`watches_visited`); empty from an older hub.
    public var visited: [WatchVisitedSite]

    public var id: String { summary.id }

    public init(
        summary: WatchSummary, criteria: WatchCriteria = WatchCriteria(), alerts: WatchAlerts = WatchAlerts(),
        sites: [WatchSite] = [], groups: [WatchGroup] = [], history: [WatchPricePoint] = [], spent: WatchSpent = WatchSpent(),
        created: Date? = nil, hidden: [WatchOffer] = [], visited: [WatchVisitedSite] = []
    ) {
        self.hidden = hidden
        self.visited = visited
        self.summary = summary
        self.criteria = criteria
        self.alerts = alerts
        self.sites = sites
        self.groups = groups
        self.history = history
        self.spent = spent
        self.created = created
    }

    public init(from decoder: any Decoder) throws {
        summary = try WatchSummary(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        criteria = c.lenient(WatchCriteria.self, .criteria) ?? WatchCriteria()
        alerts = c.lenient(WatchAlerts.self, .alerts) ?? WatchAlerts()
        sites = c.lenientList(WatchSite.self, .sites)
        groups = c.lenientList(WatchGroup.self, .groups)
        history = c.lenientList(WatchPricePoint.self, .history)
        spent = c.lenient(WatchSpent.self, .spent) ?? WatchSpent()
        created = c.lenient(Date.self, .created)
        hidden = c.lenientList(WatchOffer.self, .hidden)
        visited = c.lenientList(WatchVisitedSite.self, .visited)
    }

    public func encode(to encoder: any Encoder) throws {
        try summary.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(criteria, forKey: .criteria)
        try c.encode(alerts, forKey: .alerts)
        try c.encode(sites, forKey: .sites)
        try c.encode(groups, forKey: .groups)
        try c.encode(history, forKey: .history)
        try c.encode(spent, forKey: .spent)
        try c.encodeIfPresent(created, forKey: .created)
        try c.encode(hidden, forKey: .hidden)
        try c.encode(visited, forKey: .visited)
    }

    /// The watch as it shows right after Hide (the listing out of its group, first among the
    /// hidden ones) or Show again (out of the hidden ones; the hub's answer puts it back).
    public func hiding(_ offer: WatchOffer, _ hide: Bool, at now: Date = .now) -> WatchDetail {
        var copy = self
        copy.hidden.removeAll { $0.id == offer.id }
        if hide {
            copy.groups = groups.compactMap { group in
                var group = group
                group.offers.removeAll { $0.id == offer.id }
                return group.offers.isEmpty ? nil : group
            }
            var hidden = offer
            hidden.isNew = false
            hidden.hiddenAt = now
            copy.hidden.insert(hidden, at: 0)
            copy.summary.offerCount = copy.groups.count
        }
        copy.summary.hiddenCount = copy.hidden.count
        return copy
    }

    enum CodingKeys: String, CodingKey {
        case criteria, alerts, sites, groups, history, spent, created, hidden, visited
    }
}

/// A site the hub knows by name, how it reads it and whether it works now.
public struct WatchCatalogSite: Codable, Hashable, Identifiable, Sendable {
    public var key: String
    public var label: String
    public var kinds: [WatchKind]
    public var how: WatchSiteHow
    public var status: WatchSiteStatus

    public var id: String { key }

    public init(key: String, label: String = "", kinds: [WatchKind] = [], how: WatchSiteHow = .unknown, status: WatchSiteStatus = .ready) {
        self.key = key
        self.label = label.isEmpty ? key : label
        self.kinds = kinds
        self.how = how
        self.status = status
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        label = c.lenient(String.self, .label) ?? key
        kinds = c.lenientList(WatchKind.self, .kinds)
        how = c.lenient(WatchSiteHow.self, .how) ?? .unknown
        status = c.lenient(WatchSiteStatus.self, .status) ?? .unknown
    }

    enum CodingKeys: String, CodingKey {
        case key, label, kinds, how, status
    }
}

public struct WatchLimits: Codable, Hashable, Sendable {
    public var watches: Int
    public var sites: Int
    public var every: [String]
    public var searchEveryMin: String
    public var callsPerRun: Int
    public var callsPerMonth: Int

    public init(
        watches: Int = 30, sites: Int = 8, every: [String] = WatchEvery.offered, searchEveryMin: String = "3 hours",
        callsPerRun: Int = 8, callsPerMonth: Int = 200
    ) {
        self.watches = watches
        self.sites = sites
        self.every = every
        self.searchEveryMin = searchEveryMin
        self.callsPerRun = callsPerRun
        self.callsPerMonth = callsPerMonth
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        watches = c.lenient(Int.self, .watches) ?? 30
        sites = c.lenient(Int.self, .sites) ?? 8
        every = c.lenient([String].self, .every) ?? WatchEvery.offered
        searchEveryMin = c.lenient(String.self, .searchEveryMin) ?? "3 hours"
        callsPerRun = c.lenient(Int.self, .callsPerRun) ?? 8
        callsPerMonth = c.lenient(Int.self, .callsPerMonth) ?? 200
    }

    enum CodingKeys: String, CodingKey {
        case watches, sites, every
        case searchEveryMin = "search_every_min"
        case callsPerRun = "calls_per_run"
        case callsPerMonth = "calls_per_month"
    }
}

/// `GET /watches`: the watches in the order they were made, the sites known by name, the limits.
public struct WatchesPage: Codable, Hashable, Sendable {
    public var watches: [WatchSummary]
    public var sites: [WatchCatalogSite]
    public var limits: WatchLimits
    /// The user's places, the shortcuts of a watch's place; nil from an older hub, which keeps the
    /// place as words: the form shows no map then.
    public var places: [WatchPlace]?

    public init(
        watches: [WatchSummary] = [], sites: [WatchCatalogSite] = [], limits: WatchLimits = WatchLimits(), places: [WatchPlace]? = nil
    ) {
        self.watches = watches
        self.sites = sites
        self.limits = limits
        self.places = places
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        watches = c.lenientList(WatchSummary.self, .watches)
        sites = c.lenientList(WatchCatalogSite.self, .sites)
        limits = c.lenient(WatchLimits.self, .limits) ?? WatchLimits()
        places = c.contains(.places) ? c.lenientList(WatchPlace.self, .places) : nil
    }

    enum CodingKeys: String, CodingKey {
        case watches, sites, limits, places
    }
}

/// `GET`, `POST` and `PATCH /watches…`'s answer.
public struct WatchResponse: Codable, Hashable, Sendable {
    public var watch: WatchDetail

    public init(watch: WatchDetail) { self.watch = watch }
}

/// `POST /watches/{id}/seen`'s answer.
public struct WatchSummaryResponse: Codable, Hashable, Sendable {
    public var watch: WatchSummary

    public init(watch: WatchSummary) { self.watch = watch }
}

/// What the app sends to make a watch (every field) or change one (only what changes).
public struct WatchInput: Codable, Hashable, Sendable {
    public var query: String?
    public var name: String?
    public var kind: WatchKind?
    public var criteria: WatchCriteria?
    public var sites: [String]?
    public var every: String?
    public var at: String?
    public var alerts: WatchAlerts?
    public var paused: Bool?

    public init(
        query: String? = nil, name: String? = nil, kind: WatchKind? = nil, criteria: WatchCriteria? = nil, sites: [String]? = nil,
        every: String? = nil, at: String? = nil, alerts: WatchAlerts? = nil, paused: Bool? = nil
    ) {
        self.query = query
        self.name = name
        self.kind = kind
        self.criteria = criteria
        self.sites = sites
        self.every = every
        self.at = at
        self.alerts = alerts
        self.paused = paused
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        query = c.lenient(String.self, .query)
        name = c.lenient(String.self, .name)
        kind = c.lenient(WatchKind.self, .kind)
        criteria = c.lenient(WatchCriteria.self, .criteria)
        sites = c.lenient([String].self, .sites)
        every = c.lenient(String.self, .every)
        at = c.lenient(String.self, .at)
        alerts = c.lenient(WatchAlerts.self, .alerts)
        paused = c.lenient(Bool.self, .paused)
    }

    enum CodingKeys: String, CodingKey {
        case query, name, kind, criteria, sites, every, at, alerts, paused
    }
}

extension WatchDetail {
    /// The watch as the form starts from when the user changes it.
    public var input: WatchInput {
        WatchInput(
            query: summary.query, name: summary.name, kind: summary.kind, criteria: criteria, sites: sites.map(\.source),
            every: summary.every, at: summary.at, alerts: alerts)
    }

    /// Every offer of every group, cheapest group first.
    public var offers: [WatchOffer] { groups.flatMap(\.offers) }
}
