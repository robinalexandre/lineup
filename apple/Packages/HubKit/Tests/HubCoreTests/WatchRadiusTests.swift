import Foundation
import Testing
@testable import HubCore

@Suite("A watch's radius in metres, whole kilometres for an older hub")
struct WatchRadiusTests {
    @Test("The metres are read; an older hub's kilometres read as metres")
    func readsMetres() throws {
        let newer = #"{"place": "Maison", "radius_km": 1, "radius_m": 500}"#
        let criteria = try JSONDecoder().decode(WatchCriteria.self, from: Data(newer.utf8))
        #expect(criteria.radiusM == 500 && criteria.radiusKm == 1 && criteria.radiusMetres == 500)
        let older = try JSONDecoder().decode(WatchCriteria.self, from: Data(#"{"place": "Lyon", "radius_km": 3}"#.utf8))
        #expect(older.radiusM == nil && older.radiusMetres == 3000)
        let none = try JSONDecoder().decode(WatchCriteria.self, from: Data(#"{"place": "Lyon", "radius_m": null}"#.utf8))
        #expect(none.radiusMetres == nil)
    }

    @Test("Metres go to a hub that keeps them, whole kilometres rounded up to one that does not")
    func sendsWhatTheHubKeeps() throws {
        var criteria = WatchCriteria(place: "Maison")
        criteria.setRadius(metres: 500, keepsMetres: true)
        var sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(criteria)) as? [String: Any]
        #expect(sent?["radius_m"] as? Int == 500 && sent?["radius_km"] == nil)
        criteria.setRadius(metres: 7300, keepsMetres: false)
        sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(criteria)) as? [String: Any]
        #expect(sent?["radius_km"] as? Int == 8 && sent?["radius_m"] == nil)
        #expect(WatchRadius.wholeKilometres(100) == 1 && WatchRadius.wholeKilometres(2000) == 2)
    }

    @Test("The steps: 100 m to 1 km, then 1 km to 20 km, then 5 and 10 km to 100 km")
    func steps() {
        let steps = WatchRadius.steps(metres: true)
        #expect(Array(steps.prefix(10)) == [100, 200, 300, 400, 500, 600, 700, 800, 900, 1000])
        #expect(steps.contains(20_000) && !steps.contains(21_000))
        #expect(steps.filter { $0 > 20_000 } == [25, 30, 35, 40, 45, 50, 60, 70, 80, 90, 100].map { $0 * 1000 })
        #expect(WatchRadius.steps(metres: false).first == 1000)
        #expect(WatchRadius.steps(metres: true, keeping: 7300).contains(7300))
        #expect(WatchRadius.steps(metres: true, keeping: 500).filter { $0 == 500 }.count == 1)
    }

    @Test("The hub says it keeps metres by listing watches_radius_m")
    func featureDetected() {
        #expect(HubAbout(features: ["watches", "watches_radius_m"]).keepsWatchRadiusMetres)
        #expect(!HubAbout(features: ["watches"]).keepsWatchRadiusMetres)
        #expect(HubFeature(rawValue: "watches_radius_m") == .watchesRadiusM)
    }
}
