import Foundation
import HubCore
import XCTest

@testable import Lineup

/// The palette engine's pure logic (it stays app-side, so its tests live in the hosted bundle):
/// the French reminder and timer readers, the matcher, the query prefixes and the section order.
@MainActor
final class SearchLogicTests: XCTestCase {
    private let paris = TimeZone(identifier: "Europe/Paris")!

    /// Thursday 26 November 2026, 15:30 in Paris, the fixtures' fixed clock.
    private var thursday: Date { moment(2026, 11, 26, 15, 30) }

    private func moment(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = paris
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: Reminders

    func testReminderPhrases() {
        struct Case {
            let text: String
            let title: String
            let day: LocalDay
            let time: LocalTime?
            var line: UInt = #line
        }
        let today = LocalDay(year: 2026, month: 11, day: 26)
        let cases: [Case] = [
            Case(text: "rappel appeler le comptable demain 9h", title: "Appeler le comptable", day: today.adding(days: 1), time: LocalTime(hour: 9, minute: 0)),
            Case(text: "rappel dans 1h sortir le linge", title: "Sortir le linge", day: today, time: LocalTime(hour: 16, minute: 30)),
            Case(text: "rappel dans 30min appeler Paul", title: "Appeler Paul", day: today, time: LocalTime(hour: 16, minute: 0)),
            Case(text: "rappel dans 30 min appeler Paul", title: "Appeler Paul", day: today, time: LocalTime(hour: 16, minute: 0)),
            Case(text: "rappel dans 2h30 relancer la CI", title: "Relancer la CI", day: today, time: LocalTime(hour: 18, minute: 0)),
            Case(text: "rappel dans 1 h 30 relancer", title: "Relancer", day: today, time: LocalTime(hour: 17, minute: 0)),
            Case(text: "rappel dans 10h vider le lave-vaisselle", title: "Vider le lave-vaisselle", day: today.adding(days: 1), time: LocalTime(hour: 1, minute: 30)),
            Case(text: "rappel dans 3 jours rendre les clés", title: "Rendre les clés", day: today.adding(days: 3), time: nil),
            Case(text: "rappelle-moi de préparer la réunion du lundi", title: "Préparer la réunion", day: LocalDay(year: 2026, month: 11, day: 30), time: nil),
            Case(text: "rappel payer le loyer le 5", title: "Payer le loyer", day: LocalDay(year: 2026, month: 12, day: 5), time: nil),
            Case(text: "rappel réunion 5 déc 10h", title: "Réunion", day: LocalDay(year: 2026, month: 12, day: 5), time: LocalTime(hour: 10, minute: 0)),
            Case(text: "rappel arroser les plantes à 9h", title: "Arroser les plantes", day: today.adding(days: 1), time: LocalTime(hour: 9, minute: 0)),
            Case(text: "rappel courses ce soir", title: "Courses", day: today, time: LocalTime(hour: 19, minute: 0)),
            Case(text: "me rappeler d'envoyer le devis jeudi prochain", title: "Envoyer le devis", day: LocalDay(year: 2026, month: 12, day: 3), time: nil),
            Case(text: "nouveau rappel : poster le colis après-demain", title: "Poster le colis", day: today.adding(days: 2), time: nil),
        ]
        for test in cases {
            let parsed = PaletteReminder.parse(test.text, now: thursday, timeZone: paris)
            XCTAssertEqual(parsed?.title, test.title, test.text, line: test.line)
            XCTAssertEqual(parsed?.day, test.day, test.text, line: test.line)
            XCTAssertEqual(parsed?.time, test.time, test.text, line: test.line)
        }
    }

    func testReminderDayAloneMovesToTheNextMonthThatHasIt() {
        let parsed = PaletteReminder.parse("rappel facture le 31", now: moment(2026, 11, 28, 10, 0), timeZone: paris)
        XCTAssertEqual(parsed?.day, LocalDay(year: 2026, month: 12, day: 31))
        XCTAssertEqual(parsed?.title, "Facture")
        let today = PaletteReminder.parse("rappel facture le 26", now: thursday, timeZone: paris)
        XCTAssertEqual(today?.day, LocalDay(year: 2026, month: 11, day: 26))
    }

    func testNotAReminder() {
        XCTAssertNil(PaletteReminder.parse("rappel", now: thursday, timeZone: paris))
        XCTAssertNil(PaletteReminder.parse("rappel demain 9h", now: thursday, timeZone: paris))
        XCTAssertNil(PaletteReminder.parse("appeler Paul demain", now: thursday, timeZone: paris))
        XCTAssertNil(PaletteReminder.parse("rappels", now: thursday, timeZone: paris))
    }

    func testReminderOnField() {
        let parsed = PaletteReminder.parse("rappel appeler le comptable demain 9h", now: thursday, timeZone: paris)
        XCTAssertEqual(parsed?.on, "2026-11-27 09:00")
        XCTAssertEqual(PaletteReminder.parse("rappel rendre les clés dans 3 jours", now: thursday, timeZone: paris)?.on, "2026-11-29")
    }

    // MARK: Timers

    func testTimerPhrases() {
        let cases: [(String, Int, String?)] = [
            ("minuteur 8 min pâtes", 480, "Pâtes"),
            ("minuteur 8min", 480, nil),
            ("minuteur 1 h 30", 5400, nil),
            ("minuteur 1 h 30 min rôti", 5400, "Rôti"),
            ("minuteur 1h30 rôti", 5400, "Rôti"),
            ("minuteur 1h 30 rôti", 5400, "Rôti"),
            ("minuteur 2 heures", 7200, nil),
            ("lancer un minuteur 90 s œufs", 90, "Œufs"),
            ("timer 45 secondes", 45, nil),
        ]
        for (text, seconds, label) in cases {
            let timer = PaletteTimer.parse(text)
            XCTAssertEqual(timer?.seconds, seconds, text)
            XCTAssertEqual(timer?.label, label, text)
        }
    }

    func testNotATimer() {
        XCTAssertNil(PaletteTimer.parse("minuteur pâtes"))
        XCTAssertNil(PaletteTimer.parse("minuteur 25 h"))
        XCTAssertNil(PaletteTimer.parse("8 min pâtes"))
    }

    // MARK: Matcher

    func testMatcherQualities() {
        XCTAssertEqual(SearchMatcher.quality(of: "widgets", in: "widgets"), 100)
        XCTAssertEqual(SearchMatcher.quality(of: "fix", in: "fix the importer"), 70)
        XCTAssertEqual(SearchMatcher.quality(of: "importer", in: "fix the importer"), 60)
        XCTAssertEqual(SearchMatcher.quality(of: "port", in: "fix the importer"), 30)
        XCTAssertGreaterThanOrEqual(SearchMatcher.quality(of: "pgin", in: "paginate"), 10)
        XCTAssertEqual(SearchMatcher.quality(of: "pg", in: "paginate"), 0, "letters in order need three letters")
        XCTAssertEqual(SearchMatcher.quality(of: "zz", in: "paginate"), 0)
    }

    func testMatcherScores() {
        let fields = [SearchMatcher.Field("Fix the importer", weight: 3), SearchMatcher.Field("widgets", weight: 1)]
        XCTAssertNil(SearchMatcher.score("importer csv", fields: fields), "every word must be found")
        let one = SearchMatcher.score("importer", fields: fields) ?? 0
        let phrase = SearchMatcher.score("the importer", fields: fields) ?? 0
        XCTAssertGreaterThan(phrase, one, "the words together in the title score higher")
        XCTAssertEqual(SearchMatcher.score("Élève", fields: [.init("eleve", weight: 3)]), 300)
        XCTAssertEqual(SearchMatcher.normalize("L’Élève – À"), "l'eleve - a")
    }

    // MARK: Queries

    func testQueryPrefixes() {
        XCTAssertEqual(PaletteEngine.Query(">min").mode, .actions)
        XCTAssertEqual(PaletteEngine.Query(">min").text, "min")
        XCTAssertEqual(PaletteEngine.Query("#412 fix").mode, .number("412"))
        XCTAssertEqual(PaletteEngine.Query("#412 fix").text, "fix")
        XCTAssertEqual(PaletteEngine.Query("#abc").mode, .everything)
        XCTAssertEqual(PaletteEngine.Query("@Widgets csv").repo, "widgets")
        XCTAssertEqual(PaletteEngine.Query("@Widgets csv").text, "csv")
        XCTAssertFalse(PaletteEngine.Query("@widgets").takesVerbs)
        XCTAssertTrue(PaletteEngine.Query("   ").isEmpty)
    }

    // MARK: Engine

    private var items: [SearchItem] {
        [
            SearchItem(
                id: "pr:1", group: .pullRequests, title: "Fix the importer export", ref: "widgets#412", space: .pro,
                status: .attention, route: .dev(.pullRequest(id: "1")), webURL: "https://example.com/pr/412",
                link: "hub://pr/1", repo: "widgets", number: 412, delegate: .init(kind: .pr, id: "1"),
                ackRoute: .dev(.ackPullRequest(id: "1")), parkRoute: .dev(.park(pullRequest: "1"))
            ),
            SearchItem(id: "reminder:1", group: .reminders, title: "Export des notes de frais", space: .perso, route: .reminders(.detail(id: "1")), reminderID: "1"),
            SearchItem(id: "handoff:1", group: .handoffs, title: "Reprendre l'export CSV", space: .pro, route: .handoffs(.detail(id: "1"))),
        ].map { $0.indexed() }
    }

    private func engine(scope: Scope = .all) -> PaletteEngine {
        PaletteEngine(items: items, scope: scope, now: thursday)
    }

    func testSectionsFollowTheGroupOrderWithTheFallbackLast() {
        let kinds = engine().sections(for: "export").map(\.kind)
        let groups = kinds.filter { if case .group(let group) = $0 { group != .actions } else { false } }
        XCTAssertEqual(groups, [.group(.reminders), .group(.handoffs), .group(.pullRequests)])
        XCTAssertEqual(kinds.last, .fallback)
    }

    func testTheBestHitComesBeforeTheSessionSearch() {
        let entries = engine().sections(for: "importer").flatMap(\.entries)
        XCTAssertEqual(entries.first?.id, "pr:1", "Return opens the top match")
        XCTAssertEqual(entries.last?.id, "verb:sessions.query")
        XCTAssertEqual(engine().sections(for: "412").flatMap(\.entries).first?.id, "pr:1")
    }

    func testTypedCommandsComeFirstWithoutFallback() {
        let reminder = engine().sections(for: "rappel exporter les notes demain 9h")
        XCTAssertEqual(reminder.first?.kind, .group(.actions))
        XCTAssertEqual(reminder.first?.entries.first?.id, "parsed:reminder")
        XCTAssertFalse(reminder.contains { $0.kind == .fallback })
        let timer = engine().sections(for: "minuteur 8 min pâtes")
        XCTAssertEqual(timer.first?.entries.first?.id, "parsed:timer")
        XCTAssertFalse(timer.contains { $0.kind == .fallback })
        XCTAssertTrue(PaletteEngine.readsCommand("rappel exporter les notes demain 9h", now: thursday))
        XCTAssertFalse(PaletteEngine.readsCommand("exporter les notes", now: thursday))
    }

    func testPrefixesRestrictTheSections() {
        let verbs = engine().sections(for: ">")
        XCTAssertEqual(verbs.map(\.kind), [.group(.actions)])
        XCTAssertGreaterThan(verbs[0].entries.count, 10)
        XCTAssertEqual(engine().sections(for: "#412").map(\.kind), [.group(.pullRequests)])
        XCTAssertEqual(engine().sections(for: "#41").first?.entries.first?.id, "pr:1")
        XCTAssertEqual(engine().sections(for: "@widg").map(\.kind), [.group(.pullRequests)])
        XCTAssertTrue(engine().sections(for: "@other").isEmpty)
    }

    func testScopeHidesTheOtherSpace() {
        let kinds = engine(scope: .pro).sections(for: "export").map(\.kind)
        XCTAssertFalse(kinds.contains(.group(.reminders)))
        XCTAssertTrue(kinds.contains(.group(.handoffs)))
    }

    func testEmptyQuerySections() {
        let engine = PaletteEngine(items: items, inbox: [items[0]], recents: ["reminder:1"], now: thursday)
        let sections = engine.sections(for: "")
        XCTAssertEqual(sections.map(\.kind), [.inbox, .recents, .group(.actions)])
        XCTAssertEqual(sections[2].entries.first?.id, "verb:reminder.new")
    }

    func testTheAcknowledgeSheetSaysWhatItAsksFor() {
        let pr = engine().actions(for: items[0]).first { $0.id == "pr:1#ack" }
        XCTAssertEqual(pr?.title, "Masquer avec une date, une note ou un rappel…")
        let run = SearchItem(
            id: "build:1", group: .pipelines, title: "deploy", space: .pro, route: .dev(.run(id: "1")),
            ackRoute: .dev(.ackRun(id: "1"))
        ).indexed()
        XCTAssertEqual(engine().actions(for: run).first { $0.id == "build:1#ack" }?.title, "Masquer avec une note…")
    }

    func testItemActionsFollowTheDesignOrder() {
        let ids = engine().actions(for: items[0]).map { $0.id.split(separator: "#").last.map(String.init) ?? "" }
        XCTAssertEqual(ids, ["open", "ack", "snooze", "park", "delegate", "prompt", "web", "link"])
        let reminder = engine().actions(for: items[1]).map { $0.id.split(separator: "#").last.map(String.init) ?? "" }
        XCTAssertEqual(reminder, ["open", "done", "snooze"])
        guard case .copyPrompt(let about, let mode) = engine().actions(for: items[0])[5].command else {
            return XCTFail("Copier le prompt drafts the handoff")
        }
        XCTAssertEqual(about, .init(kind: .pr, id: "1"))
        XCTAssertEqual(mode, .fix)
    }

    func testIndexedFieldsAreNormalizedOnce() {
        let item = items[2]
        XCTAssertNotNil(item.indexedFields)
        XCTAssertEqual(item.fields.first?.text, "reprendre l'export csv")
    }
}
