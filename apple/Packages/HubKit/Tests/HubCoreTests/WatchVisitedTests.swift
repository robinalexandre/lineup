import Foundation
import Testing
@testable import HubCore

@Suite("The sites a watch's runs reached")
struct WatchVisitedTests {
    private static let detail = #"""
        {"id": "w_13a8c044", "name": "Flat", "query": "flat",
         "visited": [
            {"host": "leboncoin.fr", "label": "leboncoin", "named": true, "visits": [
                {"at": "2026-12-09T10:00:00Z", "source": "leboncoin", "how": "computer", "outcome": "needs_computer", "count": 0},
                {"at": "2026-12-08T10:00:00Z", "source": "leboncoin", "how": "computer", "outcome": "read", "count": 3}]},
            {"host": "velo.example.com", "visits": [
                {"at": "2026-12-09T10:00:00Z", "source": "any", "how": "teleport", "outcome": "beamed", "count": "x"}]},
            {"host": "pap.fr", "label": "pap.fr", "named": true, "visits": []},
            {"label": "no host: left out"}]}
        """#

    @Test("Each site is read with its visits newest first; unknown values fall back; an older hub's watch has none")
    func reads() throws {
        let watch = try HubJSON.decoder().decode(WatchDetail.self, from: Data(Self.detail.utf8))
        #expect(watch.visited.map(\.host) == ["leboncoin.fr", "velo.example.com", "pap.fr"])
        let lbc = try #require(watch.visited.first)
        #expect(lbc.named && lbc.label == "leboncoin")
        #expect(lbc.last?.outcome == .needsComputer && lbc.last?.how == .computer)
        #expect(lbc.visits.last?.outcome == .read && lbc.visits.last?.count == 3)
        let velo = watch.visited[1]
        #expect(velo.label == "velo.example.com" && !velo.named)
        #expect(velo.last?.outcome == .unknown && velo.last?.how == .unknown && velo.last?.count == 0)
        #expect(watch.visited[2].last == nil)
        let older = try HubJSON.decoder().decode(WatchDetail.self, from: Data(#"{"id": "w_13a8c044"}"#.utf8))
        #expect(older.visited.isEmpty)
    }

    @Test("Sites visited is offered only where the hub lists watches_visited with watches")
    func feature() {
        #expect(HubAbout(features: ["watches", "watches_visited"]).listsWatchSitesVisited)
        #expect(!HubAbout(features: ["watches"]).listsWatchSitesVisited)
        #expect(!HubAbout(features: ["watches_visited"]).listsWatchSitesVisited)
        #expect(!HubAbout().listsWatchSitesVisited)
    }
}
