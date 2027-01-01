import Foundation
import Testing
import enum HubCore.HubLanguage
import enum HubCore.StatusGroup
import enum HubCore.WorkStatus
@testable import HubDesign

private let nb = "\u{00A0}"
/// Before ? ! : ; in French.
private let narrow = "\u{202F}"

private var paris: RelativeAge {
    var calendar = Calendar.hub
    calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
    return RelativeAge(calendar: calendar)
}

/// 2026-11-26 14:32:00 in Paris.
private let now = Date(timeIntervalSince1970: 1_795_699_920)

@Suite("Relative ages")
struct RelativeAgeTests {
    static let compactCases: [(Double, String)] = [
        (20, "à l’instant"),
        (240, "4\(nb)min"),
        (3540, "59\(nb)min"),
        (7200, "2\(nb)h"),
        (50400, "14\(nb)h"),
        (72000, "hier"),
        (259_200, "3\(nb)j"),
    ]

    @Test("Compact ages for row meta", arguments: compactCases)
    func compact(seconds: Double, expected: String) {
        #expect(paris.compact(now.addingTimeInterval(-seconds), now: now) == expected)
    }

    @Test("Ages past a week show the date")
    func date() {
        #expect(paris.compact(now.addingTimeInterval(-10 * 86400), now: now) == "16 nov.")
    }

    @Test("Freshness reads 'il y a'")
    func ago() {
        #expect(paris.ago(now.addingTimeInterval(-240), now: now) == "il y a 4\(nb)min")
        #expect(paris.ago(now.addingTimeInterval(-3 * 3600), now: now) == "il y a 3\(nb)h")
    }

    @Test("VoiceOver hears full words with plurals")
    func spoken() {
        #expect(paris.spoken(now.addingTimeInterval(-7200), now: now) == "il y a 2 heures")
        #expect(paris.spoken(now.addingTimeInterval(-3600), now: now) == "il y a 1 heure")
        #expect(paris.spoken(now.addingTimeInterval(-60), now: now) == "il y a 1 minute")
    }

    @Test("Spans and clock times")
    func duration() {
        #expect(paris.duration(2 * 3600) == "2\(nb)h")
        #expect(paris.duration(2 * 86400 + 60) == "2 jours")
        #expect(paris.duration(86400) == "1 jour")
        #expect(paris.clock(now) == "14:32")
    }

    @Test("Clock times before 10:00 keep two digits")
    func earlyClock() {
        #expect(paris.clock(now.addingTimeInterval(-(13 * 3600 + 33 * 60))) == "00:59")
        #expect(paris.clock(now.addingTimeInterval(-(13 * 3600 + 29 * 60))) == "01:03")
        #expect(paris.clock(now.addingTimeInterval(-(5 * 3600 + 27 * 60))) == "09:05")
    }

    @Test("A countdown is read in words")
    func spokenRemaining() {
        #expect(paris.spokenRemaining(until: now.addingTimeInterval(252), now: now) == "4 minutes et 12\(nb)secondes")
        #expect(paris.spokenRemaining(until: now.addingTimeInterval(-5), now: now) == "0\(nb)seconde")
    }
}

@Suite("Freshness")
struct FreshnessTests {
    static let levelCases: [(FreshnessSource, Double, FreshnessLevel)] = [
        (.github, 1740, .fresh),
        (.github, 1860, .aging),
        (.github, 7201, .stale),
        (.work, 10800, .fresh),
        (.work, 18000, .aging),
        (.work, 90000, .stale),
        (.notes, 840, .fresh),
        (.notes, 960, .aging),
        (.sessions, 2_592_000, .fresh),
    ]

    @Test("Thresholds per source", arguments: levelCases)
    func levels(source: FreshnessSource, age: Double, expected: FreshnessLevel) {
        let freshness = Freshness(source: source, refreshedAt: now.addingTimeInterval(-age))
        #expect(freshness.level(now: now) == expected)
    }

    @Test("A source never refreshed is stale")
    func never() {
        #expect(Freshness(source: .github, refreshedAt: nil).level(now: now) == .stale)
    }

    @Test("Chip text")
    func chip() {
        let github = Freshness(source: .github, refreshedAt: now.addingTimeInterval(-240), refreshedBy: "mac")
        #expect(github.chipText(now: now, ages: paris) == "GitHub\(nb)· il y a 4\(nb)min")
        let work = Freshness(source: .work, refreshedAt: now.addingTimeInterval(-3 * 3600), refreshedBy: "windows")
        #expect(work.chipText(now: now, ages: paris) == "Azure DevOps\(nb)· PC, il y a 3\(nb)h")
        let slow = Freshness(source: .github, refreshedAt: now.addingTimeInterval(-60), lowPower: true)
        #expect(slow.chipText(now: now, ages: paris).hasSuffix("· actualisation ralentie (batterie)"))
    }

    @Test("Banners past the threshold")
    func banner() {
        let github = Freshness(source: .github, refreshedAt: now.addingTimeInterval(-2 * 3600 - 60))
        #expect(github.bannerText(now: now, ages: paris) == "GitHub n’a pas été actualisé depuis 2\(nb)h.")
        let work = Freshness(source: .work, refreshedAt: now.addingTimeInterval(-2 * 86400 - 60))
        #expect(work.bannerText(now: now, ages: paris) == "Le PC n’a pas synchronisé depuis 2 jours. Ces PR ont pu changer.")
        #expect(Freshness(source: .github, refreshedAt: now).bannerText(now: now) == nil)
        let notes = Freshness(source: .notes, refreshedAt: now.addingTimeInterval(-2 * 3600 - 60))
        #expect(notes.bannerText(now: now, ages: paris) == "Rappels et handoffs n’ont pas été actualisés depuis 2\(nb)h.")
    }

    @Test("Stale data is spoken, whatever its age")
    func spoken() {
        let work = Freshness(source: .work, refreshedAt: now.addingTimeInterval(-3 * 3600))
        #expect(work.spokenText(now: now, ages: paris) == "Données Azure DevOps d’il y a 3 heures.")
        let yesterday = Freshness(source: .work, refreshedAt: now.addingTimeInterval(-86400))
        #expect(yesterday.spokenText(now: now, ages: paris) == "Données Azure DevOps d’hier.")
        let older = Freshness(source: .work, refreshedAt: now.addingTimeInterval(-10 * 86400))
        #expect(older.spokenText(now: now, ages: paris) == "Données Azure DevOps du 16 novembre.")
    }

    @Test("Popover detail names the computer")
    func detail() {
        let github = Freshness(source: .github, refreshedAt: now, refreshedBy: "mac")
        #expect(github.detailText(now: now, ages: paris) == "Actualisé le 26 nov. à 14:32 par mac.")
    }
}

@Suite("Error copy")
struct ErrorCopyTests {
    @Test("Every case of DESIGN §10 has its French sentence")
    func messages() {
        #expect(ErrorCopy.message(for: .unauthorized) == "Cet appareil n’est plus appairé.")
        #expect(ErrorCopy.message(for: .notFound) == "Introuvable\(narrow): cet élément a peut-être été fermé sur un ordinateur.")
        #expect(ErrorCopy.message(for: .runsByItself) == "Ce handoff s’exécute seul\(narrow): il se change sur l’ordinateur.")
        #expect(ErrorCopy.message(for: .hostUnreachable) == "Depuis l’ordinateur de travail uniquement.")
        #expect(ErrorCopy.message(for: .hostRefused(detail: "Head branch was modified.")).hasSuffix("Head branch was modified."))
        #expect(!ErrorCopy.isRetryable(.hostRefused(detail: "x")))
        #expect(ErrorCopy.message(for: .changedElsewhere) == "Modifié ailleurs entre-temps. Voici la dernière version.")
        #expect(ErrorCopy.message(for: .tooLarge) == "Trop volumineux. Raccourcis le texte ou réduis la photo.")
        #expect(ErrorCopy.message(for: .rateLimited) == "Trop de tentatives. Réessaie dans une minute.")
        #expect(ErrorCopy.message(for: .offline) == "Hors ligne.")
        #expect(ErrorCopy.message(for: .invalid(field: "title", detail: "Il faut un titre.")) == "Il faut un titre.")
    }

    @Test("Upstream and server errors say how old the data is")
    func timed() {
        let earlier = now.addingTimeInterval(-12 * 60)
        #expect(ErrorCopy.message(for: .upstream(dataFrom: now), ages: paris) == "GitHub ne répond pas. Tes données restent celles de 14:32.")
        #expect(ErrorCopy.message(for: .server(lastSync: earlier), now: now, ages: paris) == "Le serveur ne répond pas. Dernière synchro il y a 12\(nb)min.")
    }

    @Test("Only transient errors offer Réessayer")
    func retry() {
        #expect(ErrorCopy.isRetryable(.server(lastSync: nil)))
        #expect(ErrorCopy.isRetryable(.offline))
        #expect(!ErrorCopy.isRetryable(.unauthorized))
        #expect(!ErrorCopy.isRetryable(.changedElsewhere))
    }
}

@Suite("String catalogs")
struct CatalogTests {
    static let catalogs = [
        "Sources/HubDesign/Resources/Common.xcstrings",
        "Sources/HubCore/Resources/Core.xcstrings",
        "../../App/Shared/Navigation/Shell.xcstrings",
        "../../App/Shared/Features/Meals/Meals.xcstrings",
        "../../App/Shared/Features/Settings/Payments.xcstrings",
    ]

    @Test("French values use the typographic apostrophe", arguments: catalogs)
    func apostrophes(_ path: String) throws {
        for (key, value) in try Self.frenchValues(path) {
            #expect(!value.contains("'"), "\(key): \(value)")
        }
    }

    /// "Une photo suffit : l’assistant…": a narrow no-break space before `:`, `?`, `!` and `;`, except
    /// inside a clock time (12:40).
    @Test("French punctuation keeps its narrow no-break space", arguments: catalogs)
    func narrowSpaces(_ path: String) throws {
        for (key, value) in try Self.frenchValues(path) {
            let characters = Array(value)
            for (index, character) in characters.enumerated() where ":?!;".contains(character) {
                let next = index + 1 < characters.count ? characters[index + 1] : " "
                if character == ":", next.isNumber { continue }
                #expect(index > 0 && characters[index - 1] == Character(narrow), "\(key): \(value)")
            }
        }
    }

    /// Every catalog of the app, its extensions and this package (ARCHITECTURE §11).
    static var allCatalogs: [String] {
        let apple = package.deletingLastPathComponent().deletingLastPathComponent()
        let files = FileManager.default.enumerator(at: apple, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "xcstrings" && !$0.path.contains("/.build/") && !$0.path.contains("/build/") } ?? []
        return files.map(\.standardizedFileURL.path).sorted()
    }

    /// Each key speaks every language of `HubLanguage.supported`, with the same arguments as
    /// French: a missing one would show French, or the key, in the middle of another language.
    @Test("Every key has every language", arguments: allCatalogs)
    func everyLanguage(_ path: String) throws {
        let strings = try Self.strings(path)
        #expect(!strings.isEmpty, "\(path)")
        for (key, entry) in strings {
            let localizations = (entry as? [String: Any])?["localizations"] as? [String: Any] ?? [:]
            let french = localizations["fr"].map(Self.values(in:)) ?? [key]
            for language in HubLanguage.supported {
                guard let localization = localizations[language] else {
                    Issue.record("\(path): \(key) has no \(language)")
                    continue
                }
                let values = Self.values(in: localization)
                #expect(Self.arguments(values) == Self.arguments(french), "\(path): \(key) [\(language)] \(values)")
            }
        }
    }

    @Test("The catalogs are found")
    func found() {
        #expect(Self.allCatalogs.count >= 30)
    }

    private static let package = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func strings(_ path: String) throws -> [String: Any] {
        let url = path.hasPrefix("/") ? URL(filePath: path) : package.appending(path: path)
        let data = try Data(contentsOf: url)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(json["strings"] as? [String: Any])
    }

    private static func frenchValues(_ path: String) throws -> [(String, String)] {
        try strings(path).flatMap { key, entry -> [(String, String)] in
            let french = ((entry as? [String: Any])?["localizations"] as? [String: Any])?["fr"]
            return french.map { values(in: $0).map { (key, $0) } } ?? []
        }
    }

    /// The format arguments a set of values uses, by position: `%@ … %lld` and `%2$lld %1$@`
    /// name the same two; `%#@name@` and `%arg` stand for a substitution's argument.
    private static func arguments(_ values: [String]) -> Set<String> {
        let pattern = try! NSRegularExpression(pattern: #"%(?:(\d+)\$)?[-+ #0]*\d*(?:\.\d+)?(lld|ld|d|@|f|s|u)"#)
        var found = Set<String>()
        for value in values {
            let text = value as NSString
            for (index, match) in pattern.matches(in: value, range: NSRange(location: 0, length: text.length)).enumerated() {
                let position = match.range(at: 1).location == NSNotFound ? String(index + 1) : text.substring(with: match.range(at: 1))
                found.insert("\(position):\(text.substring(with: match.range(at: 2)))")
            }
        }
        return found
    }

    private static func values(in node: Any) -> [String] {
        if let dictionary = node as? [String: Any] {
            return dictionary.flatMap { key, child in
                key == "value" ? [child as? String].compactMap { $0 } : values(in: child)
            }
        }
        if let array = node as? [Any] { return array.flatMap(values(in:)) }
        return []
    }
}

@Suite("Status and scope words")
struct WordTests {
    @Test("Every status has a symbol and a word")
    func statuses() {
        for status in ItemStatus.allCases {
            #expect(!status.word.isEmpty)
            #expect(!status.word.hasPrefix("status."))
            #expect(status.symbol != status.outlineSymbol || status == .running)
        }
    }

    @Test("Five states, each with its own glyph and the shared words")
    func vocabulary() {
        #expect(WorkStatus.allCases.map(\.label) == ["En cours", "À toi", "Terminé", "Échec", "Au repos"])
        #expect(Set(WorkStatus.allCases.map(\.symbol)).count == WorkStatus.allCases.count)
        #expect(StatusGroup.allCases.map(\.title) == ["À toi", "En cours", "Au repos"])
        for status in ItemStatus.allCases where status != .acknowledged && status != .parked {
            #expect(status.word == status.work.label)
            #expect(status.symbol == status.work.symbol)
        }
        #expect(ItemStatus.failed.work == .failed)
        #expect(ItemStatus(.needsYou) == .attention)
    }

    @Test("Cross-space dot is spoken with a plural")
    func hidden() {
        #expect(CommonCopy.string("scope.hidden_attention \(2) \("Pro")") == "Pro, 2 éléments à traiter")
        #expect(CommonCopy.string("scope.hidden_attention \(1) \("Perso")") == "Perso, 1 élément à traiter")
    }

    @Test("Shared words")
    func common() {
        #expect(CommonCopy.cancel == "Annuler")
        #expect(CommonCopy.save == "Enregistrer")
        #expect(CommonCopy.retry == "Réessayer")
        #expect(CommonCopy.seeAll(8) == "Tout voir (8)")
        #expect(ScopeKind.allCases.map(\.name) == ["Tout", "Pro", "Perso"])
    }
}
