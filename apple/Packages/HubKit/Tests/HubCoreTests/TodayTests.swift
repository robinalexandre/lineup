import Foundation
import HubFixtures
import Testing
@testable import HubCore

@Suite("Aujourd'hui: the sentence, the sections, the hero")
struct TodayTests {
    let paris = Fixtures.timeZone
    let now = Fixtures.now

    private func date(_ text: String) -> Date {
        LocalMoment(text)!.date(in: paris)!
    }

    // MARK: Sentence

    @Test func sentenceCountsWhatWaits() {
        #expect(TodaySentence(count: 0, checkedAt: nil, nextReminder: nil, now: now, timeZone: paris).headline == "Rien ne t’attend.")
        #expect(TodaySentence(count: 1, checkedAt: nil, nextReminder: nil, now: now, timeZone: paris).headline == "Une chose t’attend.")
        #expect(TodaySentence(count: 3, checkedAt: nil, nextReminder: nil, now: now, timeZone: paris).headline == "3 choses t’attendent.")
    }

    @Test func secondLineOnlyWhenNothingWaits() {
        let checked = date("2026-11-26 14:32")
        let clear = TodaySentence(count: 0, checkedAt: checked, nextReminder: date("2026-11-27 09:00"), now: now, timeZone: paris)
        #expect(clear.detail == "Dernière vérification à 14:32. Prochain rappel demain à 9 h.")
        let busy = TodaySentence(count: 2, checkedAt: checked, nextReminder: date("2026-11-27 09:00"), now: now, timeZone: paris)
        #expect(busy.detail == nil)
    }

    @Test func nextReminderReadsTheDay() {
        let today = TodaySentence(count: 0, checkedAt: nil, nextReminder: date("2026-11-26 19:30"), now: now, timeZone: paris)
        #expect(today.detail == "Prochain rappel aujourd’hui à 19 h 30.")
        let monday = TodaySentence(count: 0, checkedAt: nil, nextReminder: date("2026-11-30 08:05"), now: now, timeZone: paris)
        #expect(monday.detail == "Prochain rappel lundi à 8 h 05.")
        let later = TodaySentence(count: 0, checkedAt: nil, nextReminder: date("2026-12-10 09:00"), now: now, timeZone: paris)
        #expect(later.detail == "Prochain rappel le 10 déc. à 9 h.")
        let past = TodaySentence(count: 0, checkedAt: nil, nextReminder: date("2026-11-26 08:00"), now: now, timeZone: paris)
        #expect(past.detail == nil)
    }

    @Test func overviewSentenceUsesTheRemindersOfLaterToday() throws {
        var overview = try Fixtures.overview
        overview.attention = []
        let sentence = TodaySentence(overview, checkedAt: date("2026-11-26 15:28"), now: now, timeZone: paris)
        #expect(sentence.headline == "Rien ne t’attend.")
        #expect(sentence.detail == "Dernière vérification à 15:28. Prochain rappel aujourd’hui à 19 h 30.")
    }

    @Test func overviewSentenceCountsOnlyTheScope() throws {
        let overview = try Fixtures.overview
        let pro = overview.attention.filter { $0.space == .pro }.count
        let perso = overview.attention.count - pro
        #expect(pro > 0 && perso > 0)
        let checked = date("2026-11-26 15:28")
        #expect(TodaySentence(overview, scope: .pro, checkedAt: checked, now: now, timeZone: paris).count == pro)
        #expect(TodaySentence(overview, scope: .perso, checkedAt: checked, now: now, timeZone: paris).count == perso)
        #expect(TodaySentence(overview, checkedAt: checked, now: now, timeZone: paris).count == overview.attention.count)
    }

    @Test func overviewSentenceFallsBackOnTheNextReminderOfTheList() throws {
        var overview = try Fixtures.overview
        overview.attention = []
        overview.today.remindersLater = []
        let tomorrow = TodaySentence(overview, checkedAt: date("2026-11-26 15:28"), upcoming: date("2026-11-27 09:00"), now: now, timeZone: paris)
        #expect(tomorrow.detail == "Dernière vérification à 15:28. Prochain rappel demain à 9 h.")
        let none = TodaySentence(overview, checkedAt: date("2026-11-26 15:28"), now: now, timeZone: paris)
        #expect(none.detail == "Dernière vérification à 15:28.")
    }

    // MARK: Layout

    @Test func allScopeShowsEverySectionWithContentInOrder() throws {
        let overview = try Fixtures.overview
        let layout = TodayLayout(overview: overview, scope: .all, now: now, timeZone: paris, hasHero: true)
        #expect(layout.sections == [.running, .hero, .attention, .news, .today, .resume, .ready])
        #expect(layout.attention.count == 5)
        #expect(layout.attentionTotal == overview.attention.count)
        #expect(layout.failures.isEmpty)
    }

    @Test func aRowWaitingForAnAnswerIsNeverLeftBehindSeeAll() {
        let failed = (1...5).map {
            AttentionItem(kind: .build, itemID: "b_\($0)", space: .perso, title: "deploy", reason: .runFailed, severity: 3, tone: .attention)
        }
        let deployment = AttentionItem(
            kind: .deployment, itemID: "d_1", space: .perso, title: "Deploy", reason: .deployWaiting, severity: 3, tone: .attention,
            needsAnswer: true)
        let overview = Overview(attention: failed + [deployment])
        let layout = TodayLayout(overview: overview, scope: .all, now: now, timeZone: paris)
        #expect(layout.attention.map(\.itemID) == ["b_1", "b_2", "b_3", "b_4", "d_1"])
        #expect(layout.attentionTotal == 6)
    }

    @Test func sinceYesterdayIsAMorningSection() throws {
        var overview = try Fixtures.overview
        overview.sinceYesterday = overview.news.filter { $0.reason == .merged }
        let morning = date("2026-11-26 09:15")
        #expect(TodayLayout(overview: overview, scope: .pro, now: morning, timeZone: paris).sections.contains(.sinceYesterday))
        #expect(!TodayLayout(overview: overview, scope: .pro, now: now, timeZone: paris).sections.contains(.sinceYesterday))
        #expect(!TodayLayout(overview: overview, scope: .perso, now: morning, timeZone: paris).sections.contains(.sinceYesterday))
    }

    @Test func persoScopeDropsProSections() throws {
        let overview = try Fixtures.overview
        let layout = TodayLayout(overview: overview, scope: .perso, now: now, timeZone: paris, hasHero: true)
        #expect(!layout.sections.contains(.resume))
        #expect(layout.sections.contains(.hero))
        #expect(layout.attention.allSatisfy { $0.space == .perso })
        let pro = TodayLayout(overview: overview, scope: .pro, now: now, timeZone: paris, hasHero: true)
        #expect(!pro.sections.contains(.hero))
        #expect(pro.attention.allSatisfy { $0.space == .pro })
    }

    @Test func emptyOverviewHasNoSection() throws {
        let overview = try Fixtures.decode(Overview.self, from: "overview-empty")
        let layout = TodayLayout(overview: overview, scope: .all, now: now, timeZone: paris)
        #expect(layout.attention.isEmpty)
        #expect(!layout.sections.contains(.attention))
    }

    @Test func aSourceThatCannotBeReadShowsAFailureRow() throws {
        let overview = try Fixtures.decode(Overview.self, from: "overview-dev-down")
        let layout = TodayLayout(overview: overview, scope: .all, now: now, timeZone: paris)
        #expect(layout.failures == [.github, .work])
        #expect(layout.sections.contains(.attention))
        #expect(SourceFailure.github.message == "Pull requests indisponibles")
        #expect(!SourceFailure.work.canRetry)
        #expect(TodayLayout(overview: overview, scope: .perso, now: now, timeZone: paris).failures.isEmpty)
    }

    @Test func aStaleSourceThatStillListsRowsIsNotUnavailable() throws {
        var overview = try Fixtures.decode(Overview.self, from: "overview-stale")
        let late = Fixtures.staleNow
        #expect(TodayLayout(overview: overview, scope: .all, now: late, timeZone: paris).failures.isEmpty)
        let noWork: (AttentionItem) -> Bool = { $0.host == .ado }
        overview.attention.removeAll(where: noWork)
        overview.running.removeAll(where: noWork)
        overview.news.removeAll(where: noWork)
        overview.ready.removeAll(where: noWork)
        #expect(TodayLayout(overview: overview, scope: .all, now: late, timeZone: paris).failures == [.work])
    }

    // MARK: Phrases

    @Test func everyKnownReasonHasAPhrase() {
        for reason in AttentionReason.allCases where reason != .unknown {
            let phrase = reason.phrase
            #expect(phrase?.isEmpty == false, "\(reason)")
            #expect(phrase?.hasPrefix("today.") == false, "\(reason) has no French copy")
        }
        #expect(AttentionReason.ciFix.phrase == "CI à réparer")
        #expect(AttentionKind.pr.noun == "pull request")
    }

    @Test func aFollowedReviewRequestSaysEveryStatusOnOneRow() throws {
        let fields = """
            "kind": "review", "id": "acme-gadgets-78", "space": "pro", "title": "feat: gizmo",
            "ref": "gadgets #78", "reason": "review_requested", "severity": 4, "tone": "pending",
            "host": "github", "at": "2026-11-26T12:00:00Z", "unread": false
            """
        let also = #""also": ["ci_failing", "review_requested", "from_a_newer_hub"]"#
        let item = try HubJSON.decode(AttentionItem.self, from: Data("{\(fields), \(also)}".utf8))
        #expect(item.also == [.ciFailing, .reviewRequested, .unknown])
        #expect(item.phrases == ["Revue demandée", "CI en échec"])
        // A hub from before `also` still decodes.
        let older = try HubJSON.decode(AttentionItem.self, from: Data("{\(fields)}".utf8))
        #expect(older.also.isEmpty && older.phrases == ["Revue demandée"])
    }

    @Test func aFollowedPRWhoseReviewIsAskedIsOneFullRow() throws {
        let overview = try Fixtures.decode(Overview.self, from: "overview-stale")
        let rows = overview.attention.filter { $0.ref == "gadgets #78" }
        #expect(rows.map(\.kind) == [.pr])
        let row = try #require(rows.first)
        #expect(row.reason == .reviewRequested)
        let dev = try Fixtures.decode(DevActivity.self, from: "dev-stale")
        let pr = try #require(dev.prs.first { $0.id == row.itemID })
        #expect(pr.isReviewAsked)
        #expect(dev.prs.filter(\.isReviewAsked).map(\.id) == [pr.id])
        // A hub that does not say leaves it unknown: no review asked.
        #expect(!PullRequest(id: "x", repo: "widgets", number: 1, title: "t").isReviewAsked)
    }

    @Test func mealsAndWorkoutLines() throws {
        let overview = try Fixtures.overview
        let meals = try #require(overview.today.meals)
        #expect(meals.summary == "3 repas · 68 g prot")
        #expect(MealsToday(date: Fixtures.today).summary == "Rien de noté aujourd’hui")
        #expect(meals.proteinGauge?.state == .under)
        let workout = try #require(overview.today.lastWorkout)
        #expect(workout.summary(today: Fixtures.today) == "Dernière séance\u{202F}: mardi · Séance A")
        #expect(ReadySummary.lines(overview.ready) == ["2 PR prêtes à fusionner"])
    }

    // MARK: Hero

    @Test func heroPriorities() {
        let lunch = LocalTime(hour: 12, minute: 40)
        let run = PersoHeroChoice.SavedRun(guideID: "g", session: 0, sessionName: "Séance A", step: 14, steps: 42, updated: now.addingTimeInterval(-600))
        let next = PersoHeroChoice.NextSession(guideID: "g", guideTitle: "Haut du corps", session: 1, sessionName: "Séance B")
        var board = TimerBoard()
        _ = board.start(key: "free:1", label: "Pâtes", guide: "", seconds: 480, at: now)
        let cooking = PersoHeroChoice.SavedCooking(guideID: "r", title: "Risotto", step: 4, steps: 9)

        #expect(PersoHeroChoice.choose(.init(savedRun: run, timers: board, localTime: lunch, now: now)) == .resumeRun(run))
        var stale = run
        stale.updated = now.addingTimeInterval(-7 * 3600)
        if case .timer(let timer, let others) = PersoHeroChoice.choose(.init(savedRun: stale, timers: board, localTime: lunch, now: now)) {
            #expect(timer.label == "Pâtes")
            #expect(others == 0)
        } else {
            Issue.record("expected the timer")
        }
        #expect(PersoHeroChoice.choose(.init(cooking: cooking, localTime: lunch, mealsLogged: [], now: now)) == .resumeCooking(cooking))
        #expect(PersoHeroChoice.choose(.init(localTime: lunch, mealsLogged: [.breakfast], nextSession: next, now: now)) == .meal(.lunch))
        #expect(PersoHeroChoice.choose(.init(localTime: lunch, mealsLogged: [.lunch], nextSession: next, now: now)) == .nextSession(next))
        #expect(PersoHeroChoice.choose(.init(localTime: lunch, mealsLogged: nil, nextSession: next, now: now)) == .nextSession(next))
        #expect(PersoHeroChoice.choose(.init(localTime: LocalTime(hour: 16, minute: 0), mealsLogged: [], now: now)) == nil)
    }

    @Test func nextSessionCyclesThroughTheProgramme() {
        let sessions = ["Séance A", "Séance B", "Séance C"]
        #expect(PersoHeroChoice.nextSessionIndex(after: nil, in: sessions) == 0)
        #expect(PersoHeroChoice.nextSessionIndex(after: "Séance A", in: sessions) == 1)
        #expect(PersoHeroChoice.nextSessionIndex(after: "Séance C", in: sessions) == 0)
        #expect(PersoHeroChoice.nextSessionIndex(after: "Ancienne", in: sessions) == 0)
        #expect(PersoHeroChoice.nextSessionIndex(after: "Séance A", in: []) == nil)
    }
}
