import Foundation
import Testing
@testable import HubCore

@Suite("A watch's place: its point, the user's places, an offer's distance, older hubs")
struct WatchPlaceTests {
    @Test("The criteria read the point, its town and the user's place, and send them back")
    func criteriaKeepThePoint() throws {
        let json = #"""
            {"max_price": 120, "currency": "", "place": "Maison", "radius_km": 1, "latitude": 48.8584,
             "longitude": 2.2945, "area": "75007 Paris", "place_id": "home", "date_from": "", "date_to": "",
             "condition": "any"}
            """#
        let criteria = try JSONDecoder().decode(WatchCriteria.self, from: Data(json.utf8))
        #expect(criteria.hasPoint && criteria.latitude == 48.8584 && criteria.longitude == 2.2945)
        #expect(criteria.area == "75007 Paris" && criteria.placeID == "home" && criteria.radiusKm == 1)
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(criteria)) as? [String: Any]
        #expect(sent?["latitude"] as? Double == 48.8584)
        #expect(sent?["place_id"] as? String == "home")
        #expect(sent?["area"] as? String == "75007 Paris")
    }

    @Test("A place kept as words (an older hub, an older watch) goes out as words only")
    func wordsOnly() throws {
        let json = #"{"place": "À côté de mon domicile", "radius_km": 1, "latitude": 48.85}"#
        let criteria = try JSONDecoder().decode(WatchCriteria.self, from: Data(json.utf8))
        #expect(!criteria.hasPoint && criteria.latitude == nil)
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(criteria)) as? [String: Any]
        #expect(sent?["place"] as? String == "À côté de mon domicile")
        #expect(sent?["latitude"] == nil && sent?["place_id"] == nil && sent?["area"] == nil)
    }

    @Test("The list gives the user's places; an older hub gives none, and the form shows no map")
    func placesAreFeatureDetected() throws {
        let newer = #"""
            {"watches": [], "sites": [], "limits": {}, "places": [
              {"id": "home", "name": "Maison", "latitude": 48.8584, "longitude": 2.2945, "home": true},
              {"id": "broken", "name": "No point"}]}
            """#
        let page = try JSONDecoder().decode(WatchesPage.self, from: Data(newer.utf8))
        #expect(page.places == [WatchPlace(id: "home", name: "Maison", latitude: 48.8584, longitude: 2.2945, isHome: true)])
        let older = try JSONDecoder().decode(WatchesPage.self, from: Data(#"{"watches": [], "sites": []}"#.utf8))
        #expect(older.places == nil)
    }

    @Test("An offer says how far it is, or that its place is unknown; an older hub says neither")
    func offerDistance() throws {
        let json = #"""
            [{"id": "o_1", "title": "Box", "distance_km": 3.2, "place_unknown": false},
             {"id": "o_2", "title": "Box 2", "distance_km": null, "place_unknown": true},
             {"id": "o_3", "title": "Box 3"}]
            """#
        let offers = try JSONDecoder().decode([WatchOffer].self, from: Data(json.utf8))
        #expect(offers.map(\.distanceKm) == [3.2, nil, nil])
        #expect(offers.map(\.placeUnknown) == [false, true, false])
    }
}
