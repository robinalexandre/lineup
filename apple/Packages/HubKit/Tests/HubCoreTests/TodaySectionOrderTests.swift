import Foundation
import HubFixtures
import Testing
@testable import HubCore

@Suite("Aujourd'hui: the order of the sections")
struct TodaySectionOrderTests {
    typealias Section = TodayLayout.Section

    @Test func eachScopeListsTheSectionsItCanShow() {
        #expect(Section.defaultOrder(for: .all) == Section.allCases)
        #expect(Section.defaultOrder(for: .pro) == [.attention, .running, .news, .sinceYesterday, .today, .resume, .ready])
        #expect(Section.defaultOrder(for: .perso) == [.attention, .running, .hero, .news, .today, .ready])
        #expect(TodaySectionOrder().sections(in: .pro) == Section.defaultOrder(for: .pro))
        #expect(TodaySectionOrder().isDefault(in: .all))
    }

    @Test func aSectionTheSavedOrderLacksGoesAfterItsDefaultNeighbour() {
        let defaults: [Section] = [.running, .hero, .attention, .news, .today]
        #expect(TodaySectionOrder.merged([.news, .running, .today], into: defaults) == [.news, .running, .hero, .attention, .today])
        #expect(TodaySectionOrder.merged([.today, .news], into: [.running, .news, .today]) == [.running, .today, .news])
        #expect(TodaySectionOrder.merged([], into: defaults) == defaults)
    }

    @Test func sectionsTheScopeCannotShowOrRepeatsAreDropped() {
        #expect(TodaySectionOrder.merged([.resume, .news, .news, .running], into: [.running, .news, .today]) == [.news, .today, .running])
    }

    @Test func unknownIdsAreDroppedWhenRead() throws {
        let json = Data(#"{"pro": {"order": ["ready", "widgets", "attention"], "hidden": ["news", "later"]}, "maison": {"order": ["ready"]}}"#.utf8)
        let order = try JSONDecoder().decode(TodaySectionOrder.self, from: json)
        #expect(order.sections(in: .pro) == [.ready, .attention, .running, .news, .sinceYesterday, .today, .resume])
        #expect(order.isHidden(.news, in: .pro))
        #expect(order.isDefault(in: .all))
        #expect(try JSONDecoder().decode(TodaySectionOrder.self, from: Data("[]".utf8)) == TodaySectionOrder())
    }

    @Test func eachScopeKeepsItsOwnOrder() throws {
        var order = TodaySectionOrder()
        order.move(fromOffsets: [4], toOffset: 0, in: .perso)
        #expect(order.sections(in: .perso) == [.today, .attention, .running, .hero, .news, .ready])
        #expect(order.isDefault(in: .all))
        #expect(order.isDefault(in: .pro))
        order.setHidden(true, .news, in: .pro)
        #expect(order.isHidden(.news, in: .pro))
        #expect(!order.isHidden(.news, in: .perso))

        let read = try JSONDecoder().decode(TodaySectionOrder.self, from: JSONEncoder().encode(order))
        #expect(read == order)
        #expect(read.sections(in: .perso).first == .today)
    }

    @Test func movesFollowListOnMove() {
        var order = TodaySectionOrder()
        order.move(fromOffsets: [0], toOffset: 3, in: .perso)
        #expect(order.sections(in: .perso) == [.running, .hero, .attention, .news, .today, .ready])
        order.move(.attention, by: -1, in: .perso)
        #expect(order.sections(in: .perso) == [.running, .attention, .hero, .news, .today, .ready])
        order.move(.running, by: -1, in: .perso)
        #expect(order.sections(in: .perso).first == .running)
        order.move(fromOffsets: [1], toOffset: 0, in: .perso)
        #expect(order.isDefault(in: .perso))
    }

    @Test func attentionCannotBeHiddenAndResetShowsEverything() {
        var order = TodaySectionOrder()
        order.setHidden(true, .attention, in: .all)
        #expect(order.isDefault(in: .all))
        order.setHidden(true, .ready, in: .all)
        order.move(.ready, by: -7, in: .all)
        #expect(!order.isDefault(in: .all))
        order.reset(.all)
        #expect(order.isDefault(in: .all))
        #expect(!order.isHidden(.ready, in: .all))
    }

    @Test func theLayoutFollowsTheOrderAndLeavesHiddenSectionsOut() throws {
        let overview = try Fixtures.overview
        var order = TodaySectionOrder()
        order.move(.ready, by: -7, in: .all)
        order.setHidden(true, .news, in: .all)
        let layout = TodayLayout(overview: overview, scope: .all, now: Fixtures.now, timeZone: Fixtures.timeZone, hasHero: true, order: order)
        #expect(layout.sections == [.ready, .attention, .running, .hero, .today, .resume])
    }

    @Test func anEmptySectionKeepsItsPlace() {
        var order = TodaySectionOrder()
        order.move(.today, by: -5, in: .all)
        #expect(order.arrange([.attention, .news], in: .all) == [.attention, .news])
        #expect(order.arrange([.attention, .today], in: .all) == [.today, .attention])
        #expect(order.sections(in: .all).first == .today)
    }
}
