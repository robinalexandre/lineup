import Foundation

// What the assistant learned about the user and what it thought about at night
// (docs/hub-api.md §21 Portrait, §22 Dreams). Every word in here was written by the
// assistant at night, or by the user: shown as plain text only.

/// `GET /portrait` and the answer to every write of §21.
public struct PortraitPage: Codable, Hashable, Sendable {
    /// `nil` without foresight on the hub.
    public var portrait: Portrait?
    /// `nil` with the memory off.
    public var memory: MemoryFacts?
    /// The facts the last nights would keep, not answered yet; empty while `dreams` is not served.
    public var toKeep: [KeepFact]
    /// `nil` without foresight running.
    public var guesses: Guesses?

    public init(portrait: Portrait? = nil, memory: MemoryFacts? = nil, toKeep: [KeepFact] = [], guesses: Guesses? = nil) {
        self.portrait = portrait
        self.memory = memory
        self.toKeep = toKeep
        self.guesses = guesses
    }

    enum CodingKeys: String, CodingKey {
        case portrait, memory, guesses
        case toKeep = "to_keep"
    }
}

/// The portrait the night writes once a week: the one adopted, and the one that waits for the user.
public struct Portrait: Codable, Hashable, Sendable {
    public var adopted: AdoptedPortrait?
    public var waiting: WaitingPortrait?

    public init(adopted: AdoptedPortrait? = nil, waiting: WaitingPortrait? = nil) {
        self.adopted = adopted
        self.waiting = waiting
    }
}

public struct AdoptedPortrait: Codable, Hashable, Sendable {
    /// The local day it was adopted.
    public var since: LocalDay?
    public var rev: String
    public var sections: [PortraitSection]

    public init(since: LocalDay? = nil, rev: String, sections: [PortraitSection]) {
        self.since = since
        self.rev = rev
        self.sections = sections
    }
}

public struct WaitingPortrait: Codable, Hashable, Sendable {
    /// The night that wrote it.
    public var night: LocalDay?
    /// One or two lines on what moved since the adopted one.
    public var whatMoved: String?
    /// Sent back to adopt or drop it: proof the app showed this very text.
    public var rev: String
    public var sections: [PortraitSection]

    public init(night: LocalDay? = nil, whatMoved: String? = nil, rev: String, sections: [PortraitSection]) {
        self.night = night
        self.whatMoved = whatMoved
        self.rev = rev
        self.sections = sections
    }

    enum CodingKeys: String, CodingKey {
        case night, rev, sections
        case whatMoved = "what_moved"
    }
}

/// One heading of a portrait ("Comment tu travailles"), `nil` for lines before any heading.
public struct PortraitSection: Codable, Hashable, Sendable {
    public var title: String?
    public var items: [PortraitItem]

    public init(title: String? = nil, items: [PortraitItem]) {
        self.title = title
        self.items = items
    }
}

/// A line of a portrait. Its id comes from its words: reworded, it gets a new one.
public struct PortraitItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var text: String

    public init(id: String, text: String) {
        self.id = id
        self.text = text
    }
}

public struct MemoryFacts: Codable, Hashable, Sendable {
    public var facts: [MemoryFact]
    /// The memory could not be read (its repository down): the list is empty, not the memory.
    public var unavailable: Bool

    public init(facts: [MemoryFact], unavailable: Bool = false) {
        self.facts = facts
        self.unavailable = unavailable
    }
}

/// A fact of the memory, read at every request.
public struct MemoryFact: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var text: String
    /// The day it was written down.
    public var since: LocalDay?
    /// Its last day, for a fact true only for a while.
    public var until: LocalDay?

    public init(id: String, text: String, since: LocalDay? = nil, until: LocalDay? = nil) {
        self.id = id
        self.text = text
        self.since = since
        self.until = until
    }
}

/// A fact a night would keep, waiting for the user's yes (`POST /dreams/{night}/facts/{id}`).
public struct KeepFact: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var night: LocalDay
    public var text: String

    public init(id: String, night: LocalDay, text: String) {
        self.id = id
        self.night = night
        self.text = text
    }
}

/// How well the night guesses the user's days: each night it writes what they will ask, and the
/// night after checks it against the journal.
public struct Guesses: Codable, Hashable, Sendable {
    public var days: Int
    public var checked: Int
    public var cameTrue: Int
    public var sureChecked: Int
    public var sureCameTrue: Int
    /// From this confidence a guess is "sure".
    public var sureFrom: Double
    /// Sure guesses proved right often enough: the morning briefing tells them.
    public var toldInTheBriefing: Bool
    public var today: [Guess]
    /// The last days' guesses, newest first.
    public var recent: [Guess]

    public init(
        days: Int, checked: Int, cameTrue: Int, sureChecked: Int, sureCameTrue: Int, sureFrom: Double,
        toldInTheBriefing: Bool, today: [Guess] = [], recent: [Guess] = []
    ) {
        self.days = days
        self.checked = checked
        self.cameTrue = cameTrue
        self.sureChecked = sureChecked
        self.sureCameTrue = sureCameTrue
        self.sureFrom = sureFrom
        self.toldInTheBriefing = toldInTheBriefing
        self.today = today
        self.recent = recent
    }

    enum CodingKeys: String, CodingKey {
        case days, checked, today, recent
        case cameTrue = "came_true"
        case sureChecked = "sure_checked"
        case sureCameTrue = "sure_came_true"
        case sureFrom = "sure_from"
        case toldInTheBriefing = "told_in_the_briefing"
    }
}

public struct Guess: Codable, Hashable, Sendable {
    /// The day it was a guess for; only in `recent`.
    public var day: LocalDay?
    public var what: String
    public var confidence: Double
    /// `nil` until the night after checks it; never there in `today`.
    public var cameTrue: Bool?

    public init(day: LocalDay? = nil, what: String, confidence: Double, cameTrue: Bool? = nil) {
        self.day = day
        self.what = what
        self.confidence = confidence
        self.cameTrue = cameTrue
    }

    enum CodingKeys: String, CodingKey {
        case day, what, confidence
        case cameTrue = "came_true"
    }
}

/// `POST /portrait/adopt`: the waiting portrait shown whole (`rev`), without the lines `drop`
/// names and with those `edits` names reworded.
public struct PortraitAdoption: Codable, Hashable, Sendable {
    public var rev: String
    public var drop: [String]
    public var edits: [String: String]

    public init(rev: String, drop: [String] = [], edits: [String: String] = [:]) {
        self.rev = rev
        self.drop = drop
        self.edits = edits
    }
}

public struct PortraitRev: Codable, Hashable, Sendable {
    public var rev: String

    public init(rev: String) { self.rev = rev }
}

public struct NightText: Codable, Hashable, Sendable {
    public var text: String

    public init(text: String) { self.text = text }
}

// MARK: Dreams

/// The user's word on a dream, an idea or a fact the night would keep.
public enum NightAnswer: String, LenientEnum, CaseIterable {
    case kept, dropped, unknown

    public static let unknownValue = NightAnswer.unknown
}

public struct NightAnswerForm: Codable, Hashable, Sendable {
    public var answer: NightAnswer

    public init(answer: NightAnswer) { self.answer = answer }
}

/// `GET /dreams`.
public struct DreamsPage: Codable, Hashable, Sendable {
    public var today: LocalDay
    /// The night before `today`, when it left something.
    public var lastNight: Night?
    /// Newest first; `last_night` is among them.
    public var nights: [Night]
    /// Foresight runs: the nights may carry an idea.
    public var ideas: Bool

    public init(today: LocalDay, lastNight: Night? = nil, nights: [Night] = [], ideas: Bool = false) {
        self.today = today
        self.lastNight = lastNight
        self.nights = nights
        self.ideas = ideas
    }

    enum CodingKeys: String, CodingKey {
        case today, nights, ideas
        case lastNight = "last_night"
    }

    /// The page with `night` in its place, last night included.
    public func replacing(_ night: Night) -> DreamsPage {
        var next = self
        if let index = next.nights.firstIndex(where: { $0.night == night.night }) { next.nights[index] = night }
        if next.lastNight?.night == night.night { next.lastNight = night }
        return next
    }

    public func night(_ day: LocalDay) -> Night? {
        nights.first { $0.night == day } ?? (lastNight?.night == day ? lastNight : nil)
    }
}

/// What of a night an answer is about.
public enum NightPart: Hashable, Sendable {
    case dream
    case fact(String)
    case idea
}

/// What a night left: a dream (its proposal apart), facts it would keep, an idea for the morning.
public struct Night: Codable, Hashable, Identifiable, Sendable {
    /// The day the assistant slept on.
    public var night: LocalDay
    public var text: String?
    /// What could follow, worded as a question; nothing here runs it.
    public var proposal: String?
    public var toldAt: Date?
    public var answer: NightAnswer?
    public var facts: [NightFact]
    public var idea: NightIdea?

    public var id: LocalDay { night }

    public init(
        night: LocalDay, text: String? = nil, proposal: String? = nil, toldAt: Date? = nil, answer: NightAnswer? = nil,
        facts: [NightFact] = [], idea: NightIdea? = nil
    ) {
        self.night = night
        self.text = text
        self.proposal = proposal
        self.toldAt = toldAt
        self.answer = answer
        self.facts = facts
        self.idea = idea
    }

    /// A dream there is to keep or drop.
    public var hasDream: Bool { text != nil || proposal != nil }

    public func answer(of part: NightPart) -> NightAnswer? {
        switch part {
        case .dream: answer
        case .fact(let id): facts.first { $0.id == id }?.answer
        case .idea: idea?.answer
        }
    }

    /// The night with one part answered, as the hub will answer it.
    public func answering(_ part: NightPart, with answer: NightAnswer?) -> Night {
        var next = self
        switch part {
        case .dream:
            next.answer = answer
        case .fact(let id):
            if let index = next.facts.firstIndex(where: { $0.id == id }) { next.facts[index].answer = answer }
        case .idea:
            next.idea?.answer = answer
        }
        return next
    }

    enum CodingKeys: String, CodingKey {
        case night, text, proposal, answer, facts, idea
        case toldAt = "told_at"
    }
}

public struct NightFact: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var text: String
    public var answer: NightAnswer?

    public init(id: String, text: String, answer: NightAnswer? = nil) {
        self.id = id
        self.text = text
        self.answer = answer
    }
}

/// The idea foresight proposed for the morning after a night.
public struct NightIdea: Codable, Hashable, Sendable {
    public var morning: LocalDay
    public var text: String
    public var toldAt: Date?
    /// What the next night read in the journal: taken up, or not.
    public var taken: Bool?
    public var answer: NightAnswer?

    public init(morning: LocalDay, text: String, toldAt: Date? = nil, taken: Bool? = nil, answer: NightAnswer? = nil) {
        self.morning = morning
        self.text = text
        self.toldAt = toldAt
        self.taken = taken
        self.answer = answer
    }

    enum CodingKeys: String, CodingKey {
        case morning, text, taken, answer
        case toldAt = "told_at"
    }
}

/// The answer to every write of §22.
public struct NightResponse: Codable, Hashable, Sendable {
    public var night: Night

    public init(night: Night) { self.night = night }
}
