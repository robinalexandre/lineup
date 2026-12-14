import Foundation
import Testing
@testable import HubCore

@Suite("A watch's listing hidden for good, and brought back")
struct WatchHideTests {
    private static let detail = #"""
        {"id": "w_13a8c044", "name": "Gravel", "query": "gravel", "offer_count": 1, "hidden_count": 1,
         "groups": [{"id": "g_1", "title": "Bike", "offers": [
            {"id": "o_a", "site": "a.example.com", "title": "Bike M", "price": 1200, "currency": "EUR"},
            {"id": "o_b", "site": "b.example.com", "title": "Bike M", "price": 1250, "currency": "EUR"}]}],
         "hidden": [{"id": "o_c", "site": "c.example.com", "title": "Bike L", "price": 990, "currency": "EUR",
                     "hidden_at": "2026-12-09T10:00:00Z"}, {"title": "no id: left out"}]}
        """#

    @Test("The hidden listings and their count are read; an older hub's watch has none")
    func reads() throws {
        let watch = try HubJSON.decoder().decode(WatchDetail.self, from: Data(Self.detail.utf8))
        #expect(watch.summary.hiddenCount == 1)
        #expect(watch.hidden.map(\.id) == ["o_c"])
        #expect(watch.hidden.first?.hiddenAt != nil)
        let older = try HubJSON.decoder().decode(WatchDetail.self, from: Data(#"{"id": "w_13a8c044"}"#.utf8))
        #expect(older.hidden.isEmpty && older.summary.hiddenCount == 0)
    }

    @Test("Hide takes the listing out of its group and keeps the others; Show again takes it back out of the hidden ones")
    func hiding() throws {
        let watch = try HubJSON.decoder().decode(WatchDetail.self, from: Data(Self.detail.utf8))
        let offer = try #require(watch.groups.first?.offers.first)
        let hidden = watch.hiding(offer, true)
        #expect(hidden.groups.first?.offers.map(\.id) == ["o_b"])
        #expect(hidden.hidden.map(\.id) == ["o_a", "o_c"])
        #expect(hidden.summary.hiddenCount == 2 && hidden.summary.offerCount == 1)
        let alone = hidden.hiding(try #require(hidden.groups.first?.offers.first), true)
        #expect(alone.groups.isEmpty && alone.summary.offerCount == 0)
        let back = hidden.hiding(try #require(watch.hidden.first), false)
        #expect(back.hidden.map(\.id) == ["o_a"] && back.summary.hiddenCount == 1)
    }

    @Test("Hide is offered only where the hub lists watches_hide with watches")
    func feature() {
        #expect(HubAbout(features: ["watches", "watches_hide"]).hidesWatchOffers)
        #expect(!HubAbout(features: ["watches"]).hidesWatchOffers)
        #expect(!HubAbout(features: ["watches_hide"]).hidesWatchOffers)
        #expect(!HubAbout().hidesWatchOffers)
    }
}
