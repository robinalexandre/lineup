import HubCore
import HubDesign
import MapKit
import SwiftUI

/// A watch's place as the form edits it: a label, a point, a radius, the town for the searches and
/// the user's place it is, if any.
struct WatchPlaceDraft: Hashable {
    var label: String
    var latitude: Double
    var longitude: Double
    /// The radius in metres.
    var radiusM: Int
    var area: String
    var placeID: String

    var center: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    init(label: String, latitude: Double, longitude: Double, radiusM: Int = 5000, area: String = "", placeID: String = "") {
        self.label = label
        self.latitude = latitude
        self.longitude = longitude
        self.radiusM = radiusM
        self.area = area
        self.placeID = placeID
    }

    /// The watch's kept point, if it has one.
    init?(_ criteria: WatchCriteria) {
        guard let latitude = criteria.latitude, let longitude = criteria.longitude else { return nil }
        self.init(
            label: criteria.place, latitude: latitude, longitude: longitude, radiusM: criteria.radiusMetres ?? 5000, area: criteria.area,
            placeID: criteria.placeID)
    }

    /// A new place starts at the user's first place (home), else in Paris, as Settings › Places does.
    static func new(near places: [WatchPlace]) -> WatchPlaceDraft {
        let first = places.first
        return WatchPlaceDraft(label: "", latitude: first?.latitude ?? 48.8566, longitude: first?.longitude ?? 2.3522)
    }
}

/// Where a watch looks, picked as in Settings › Places: one of the user's places, an address
/// searched, or the map moved under the pin, with the radius around it.
struct WatchPlacePicker: View {
    @Binding var spot: WatchPlaceDraft?
    let places: [WatchPlace]
    /// The radius's steps, in metres: under a kilometre only where the hub keeps metres.
    let steps: [Int]
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WatchPlaceDraft
    @State private var camera: MapCameraPosition
    @State private var search = ""
    @State private var found: [MKMapItem] = []
    @State private var searching = false

    init(spot: Binding<WatchPlaceDraft?>, places: [WatchPlace], metres: Bool) {
        _spot = spot
        self.places = places
        var start = spot.wrappedValue ?? .new(near: places)
        if !metres { start.radiusM = WatchRadius.wholeKilometres(start.radiusM) * 1000 }
        steps = WatchRadius.steps(metres: metres, keeping: start.radiusM)
        _draft = State(initialValue: start)
        _camera = State(initialValue: Self.region(start))
    }

    /// The slider moves through the steps, not through every metre.
    private var step: Binding<Double> {
        Binding(
            get: { Double(steps.firstIndex(of: draft.radiusM) ?? 0) },
            set: { draft.radiusM = steps[min(max(Int($0.rounded()), 0), steps.count - 1)] })
    }

    var body: some View {
        Form {
            if !places.isEmpty {
                Section(WatchesCopy.string("watches.place.yours")) {
                    ForEach(places) { place in
                        Button { choose(place) } label: {
                            HStack {
                                Label(place.name, systemImage: place.isHome ? "house" : "mappin.circle")
                                Spacer()
                                if draft.placeID == place.id { Image(systemName: "checkmark").foregroundStyle(Color.hub.tint) }
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                }
            }
            Section {
                HStack {
                    TextField(WatchesCopy.string("watches.place.search"), text: $search)
                        .autocorrectionDisabled()
                        .onSubmit { Task { await find() } }
                    if searching { ProgressView().controlSize(.small) }
                }
                ForEach(found, id: \.self) { item in
                    Button { choose(item) } label: {
                        VStack(alignment: .leading) {
                            Text(verbatim: item.name ?? "")
                            if let city = item.addressRepresentations?.cityName, city != item.name {
                                Text(verbatim: city).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
            Section {
                TextField(WatchesCopy.string("watches.place.label"), text: $draft.label)
                Map(position: $camera) {
                    MapCircle(center: draft.center, radius: Double(draft.radiusM))
                        .foregroundStyle(Color.hub.tint.opacity(0.2))
                        .stroke(Color.hub.tint, lineWidth: 2)
                    UserAnnotation()
                }
                .mapControls { MapUserLocationButton() }
                .overlay {
                    Image(systemName: "plus")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.hub.tint)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .onMapCameraChange(frequency: .onEnd) { context in moved(to: context.region.center) }
                .frame(height: 300)
                .listRowInsets(EdgeInsets())
                LabeledContent(WatchesCopy.string("watches.place.radius"), value: WatchesCopy.radius(draft.radiusM))
                Slider(value: step, in: 0...Double(max(steps.count - 1, 1)), step: 1)
                    .accessibilityLabel(WatchesCopy.string("watches.place.radius"))
                    .accessibilityValue(WatchesCopy.radius(draft.radiusM))
            } footer: {
                SettingsFooter(WatchesCopy.string("watches.place.footer"))
            }
            if spot != nil {
                Section {
                    Button(WatchesCopy.string("watches.place.remove"), role: .destructive) {
                        spot = nil
                        dismiss()
                    }
                }
            }
        }
        .settingsForm()
        .navigationTitle(WatchesCopy.string("watches.form.place"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onChange(of: draft) { _, now in spot = now }
        .task(id: draft.center.latitude + draft.center.longitude) { await nameTheTown() }
    }

    private static func region(_ draft: WatchPlaceDraft) -> MapCameraPosition {
        let span = max(Double(draft.radiusM) * 3, 1500)
        return .region(MKCoordinateRegion(center: draft.center, latitudinalMeters: span, longitudinalMeters: span))
    }

    private func choose(_ place: WatchPlace) {
        draft = WatchPlaceDraft(
            label: place.name, latitude: place.latitude, longitude: place.longitude, radiusM: draft.radiusM, placeID: place.id)
        withAnimation { camera = Self.region(draft) }
    }

    private func choose(_ item: MKMapItem) {
        let point = item.location.coordinate
        draft = WatchPlaceDraft(
            label: item.name ?? search, latitude: point.latitude, longitude: point.longitude, radiusM: draft.radiusM,
            area: item.addressRepresentations?.cityName ?? "")
        found = []
        withAnimation { camera = Self.region(draft) }
    }

    /// The map moved under the pin: a new point, no longer one of the user's places once it left it.
    private func moved(to center: CLLocationCoordinate2D) {
        let here = CLLocation(latitude: center.latitude, longitude: center.longitude)
        let before = CLLocation(latitude: draft.latitude, longitude: draft.longitude)
        guard here.distance(from: before) > 50 else { return }
        draft.latitude = center.latitude
        draft.longitude = center.longitude
        draft.placeID = ""
        draft.area = ""
    }

    private func find() async {
        let words = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        searching = true
        defer { searching = false }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = words
        request.resultTypes = [.address, .pointOfInterest]
        found = (try? await MKLocalSearch(request: request).start().mapItems.prefix(5).map { $0 }) ?? []
    }

    /// The point's town, for the sites' searches: asked of the device's maps, never of the hub.
    private func nameTheTown() async {
        guard draft.area.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(400))
        let location = CLLocation(latitude: draft.latitude, longitude: draft.longitude)
        guard let request = MKReverseGeocodingRequest(location: location),
            let city = try? await request.mapItems.first?.addressRepresentations?.cityName, !Task.isCancelled
        else { return }
        draft.area = city
    }
}
