import HubAPI
import HubCore
import HubDesign
import HubStore
import MapKit
import SwiftUI

/// Lieux surveillés (docs/hub-api.md §15): every place the iPhone watches with the tasks
/// the assistant runs on arriving or leaving there. The places added here are changed and
/// deleted here; home, the spots and the configuration's places only take tasks. A task can
/// be started at once, to try it. As the root of the Lieux tab (`isHome`), the iPhone's
/// position comes first, under the tab's own title; the position history opens the last
/// three days on a map, behind Face ID or Touch ID.
struct PlacesSettings: View {
    var isHome = false
    @Environment(AppModel.self) private var model
    @State private var zones: [LocationZone] = []
    @State private var tasks: [ZoneTask] = []
    @State private var loaded = false
    @State private var error: APIError?
    @State private var place: PlaceDraft?
    @State private var task: ZoneTaskDraft?
    @State private var started: String?
    @State private var historyDays: Int?
    @State private var lowering: Int?
    /// Nil from a hub without the lost-phone watch: the picker stays hidden.
    @State private var lostPhoneHours: Int?

    var body: some View {
        Form {
            #if os(iOS)
                if isHome { LocationSharingSection() }
            #endif
            Section {
                NavigationLink {
                    PositionHistoryView()
                } label: {
                    Label(SettingsCopy.string("settings.positions.title"), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                }
                if let historyDays {
                    Picker(SettingsCopy.string("settings.positions.keep"), selection: keptDaysBinding(historyDays)) {
                        ForEach(Self.keptChoices(historyDays), id: \.self) { days in
                            Text(SettingsCopy.keptDays(days)).tag(days)
                        }
                    }
                }
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.positions.link.footer"))
            }
            if let lostPhoneHours {
                Section {
                    Picker(SettingsCopy.string("settings.positions.lostphone"), selection: lostPhoneBinding(lostPhoneHours)) {
                        ForEach(Self.lostPhoneChoices(lostPhoneHours), id: \.self) { hours in
                            Text(SettingsCopy.lostPhoneHours(hours)).tag(hours)
                        }
                    }
                } footer: {
                    SettingsFooter(SettingsCopy.string("settings.positions.lostphone.footer"))
                }
            }
            if let error {
                Section {
                    SettingsErrorRow(error: error) {
                        self.error = nil
                        Task { await load() }
                    }
                }
            }
            if !loaded && error == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
            if let started {
                Section {
                    Label(SettingsCopy.string("settings.places.started \(started)"), systemImage: "paperplane.fill")
                        .foregroundStyle(Color.hub.tint)
                }
            }
            ForEach(zones) { zone in
                zoneSection(zone)
            }
            let lost = tasks.filter { task in !task.placeIDs.contains { id in zones.contains { $0.id == id } } }
            if !lost.isEmpty {
                Section {
                    ForEach(lost) { taskRow($0) }
                } header: {
                    Text(SettingsCopy.string("settings.places.lost"))
                }
            }
            if loaded {
                Section {
                    Button {
                        place = PlaceDraft.new(near: zones.first)
                    } label: {
                        Label(SettingsCopy.string("settings.places.add"), systemImage: "mappin.and.ellipse")
                            .foregroundStyle(Color.hub.tint)
                    }
                    .disabled(zones.count >= 20)
                } footer: {
                    SettingsFooter(SettingsCopy.string("settings.places.footer"))
                }
            }
        }
        .settingsForm()
        .navigationTitle(isHome ? Place.places.title : SettingsCopy.string("settings.places.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(isHome ? .automatic : .inline)
        #endif
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog(
            SettingsCopy.string("settings.positions.keep.confirm"), isPresented: loweringBinding, titleVisibility: .visible
        ) {
            Button(SettingsCopy.string("settings.positions.keep.confirm.action"), role: .destructive) {
                if let lowering { Task { await keep(days: lowering) } }
            }
            Button(CommonCopy.cancel, role: .cancel) { lowering = nil }
        } message: {
            Text(SettingsCopy.string("settings.positions.keep.confirm.detail"))
        }
        .sheet(item: $place) { draft in
            NavigationStack {
                PlaceEditor(draft: draft, save: { await save($0) }, delete: draft.zoneID == nil ? nil : { await deletePlace(draft) })
            }
            #if os(macOS)
            .frame(minWidth: 480, minHeight: 600)
            #endif
        }
        .sheet(item: $task) { draft in
            NavigationStack {
                ZoneTaskEditor(
                    draft: draft, zones: zones, save: { await save($0) },
                    run: draft.taskID == nil ? nil : { await run(draft.taskID ?? "", title: draft.title) },
                    delete: draft.taskID == nil ? nil : { await deleteTask(draft) })
            }
            #if os(macOS)
            .frame(minWidth: 480, minHeight: 560)
            #endif
        }
    }

    private func zoneSection(_ zone: LocationZone) -> some View {
        let own = tasks.filter { $0.placeIDs.contains(zone.id) }
        return Section {
            ForEach(own) { taskRow($0) }
            Button {
                task = ZoneTaskDraft.new(zone: zone.id)
            } label: {
                Label(SettingsCopy.string("settings.places.task.add"), systemImage: "plus")
                    .foregroundStyle(Color.hub.tint)
            }
        } header: {
            HStack {
                Label(zone.name, systemImage: Self.symbol(zone))
                Spacer()
                if zone.editable {
                    Button(CommonCopy.edit) { place = PlaceDraft(zone) }
                        .font(.footnote)
                }
            }
        } footer: {
            Text(Self.origin(zone))
        }
    }

    /// A task with its switch. The hub's departure check opens nothing: it is only turned off.
    @ViewBuilder
    private func taskRow(_ item: ZoneTask) -> some View {
        let toggle = Toggle(item.title, isOn: enabledBinding(item))
            .labelsHidden()
            .tint(Color.hub.tint)
        if item.isBuiltin {
            HStack(spacing: Spacing.s) {
                taskLabel(item)
                Spacer(minLength: Spacing.s)
                toggle
            }
        } else {
            HStack(spacing: Spacing.s) {
                Button {
                    task = ZoneTaskDraft(item)
                } label: {
                    taskLabel(item)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                toggle
            }
            .contextMenu {
                Button(SettingsCopy.string("settings.places.run"), systemImage: "play.fill") {
                    Task { await run(item.id, title: item.title) }
                }
            }
            .swipeActions(edge: .leading) {
                Button(SettingsCopy.string("settings.places.run"), systemImage: "play.fill") {
                    Task { await run(item.id, title: item.title) }
                }
                .tint(Color.hub.tint)
            }
        }
    }

    private func taskLabel(_ item: ZoneTask) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(item.title)
                .font(.hub.rowTitle)
                .foregroundStyle(.primary)
            Text(Self.when(item.kind, place: item.placeNames.formatted(.list(type: .or).locale(.hub))))
                .font(.hub.rowContext)
                .foregroundStyle(.secondary)
            if item.isBuiltin {
                Text(item.request)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(SettingsCopy.string("settings.places.builtin"))
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
        }
        .opacity(item.isEnabled ? 1 : 0.5)
    }

    private func enabledBinding(_ item: ZoneTask) -> Binding<Bool> {
        Binding {
            tasks.first { $0.id == item.id }?.isEnabled ?? item.isEnabled
        } set: { on in
            Task { await setEnabled(item.id, on) }
        }
    }

    static func when(_ kind: ZoneTransitionKind, place: String) -> String {
        kind == .exit
            ? SettingsCopy.string("settings.places.when.exit \(place)")
            : SettingsCopy.string("settings.places.when.enter \(place)")
    }

    static func symbol(_ zone: LocationZone) -> String {
        switch zone.source {
        case .home: "house.fill"
        case .spot: "wind"
        default: "mappin.circle.fill"
        }
    }

    private static func origin(_ zone: LocationZone) -> String {
        let radius = Int(zone.radiusM)
        switch zone.source {
        case .home: return SettingsCopy.string("settings.places.origin.home \(radius)")
        case .spot: return SettingsCopy.string("settings.places.origin.spot \(radius)")
        case .app: return SettingsCopy.string("settings.places.origin.app \(radius)")
        default: return SettingsCopy.string("settings.places.origin.config \(radius)")
        }
    }

    // MARK: Hub

    private var client: any HubClientProtocol { model.repository.client }

    private func load() async {
        do throws(APIError) {
            zones = try await client.send(Routes.Location.zones()).zones
            tasks = try await client.send(Routes.Location.tasks()).tasks
            error = nil
        } catch {
            self.error = error
        }
        loaded = true
        // An older hub has no history setting: the picker stays hidden.
        let settings = try? await client.send(Routes.Location.historySettings())
        historyDays = settings?.historyDays
        lostPhoneHours = settings?.lostPhoneHours
    }

    static func lostPhoneChoices(_ current: Int) -> [Int] {
        Array(Set([0, 3, 6, 12, 24, 48, current])).sorted()
    }

    private func lostPhoneBinding(_ current: Int) -> Binding<Int> {
        Binding {
            lostPhoneHours ?? current
        } set: { hours in
            let before = lostPhoneHours
            Task {
                await model.repository.mutate(
                    SettingsCopy.string("settings.positions.lostphone"), Routes.Location.setLostPhoneHours(hours), queues: false,
                    apply: { lostPhoneHours = hours }, rollback: { lostPhoneHours = before },
                    settle: { lostPhoneHours = $0.lostPhoneHours ?? hours })
            }
        }
    }

    /// The menu's durations, with the hub's own when it is none of them.
    static func keptChoices(_ current: Int) -> [Int] {
        Array(Set([0, 1, 3, 7, 14, 30, 90, 180, 365, current])).sorted()
    }

    /// A shorter time asks first: the hub deletes the older positions at once.
    private func keptDaysBinding(_ current: Int) -> Binding<Int> {
        Binding {
            historyDays ?? current
        } set: { days in
            if days < current {
                lowering = days
            } else {
                Task { await keep(days: days) }
            }
        }
    }

    private var loweringBinding: Binding<Bool> {
        Binding { lowering != nil } set: { if !$0 { lowering = nil } }
    }

    private func keep(days: Int) async {
        lowering = nil
        do throws(APIError) {
            historyDays = try await client.send(Routes.Location.setHistorySettings(days: days)).historyDays
        } catch {
            self.error = error
        }
    }

    /// The iPhone watches the places as they are now.
    private func placesChanged() async {
        await load()
        #if os(iOS)
        await model.location.refreshZones()
        #endif
    }

    private func save(_ draft: PlaceDraft) async -> APIError? {
        let form = LocationPlaceForm(name: draft.name, latitude: draft.latitude, longitude: draft.longitude, radiusM: draft.radius)
        do throws(APIError) {
            if let id = draft.zoneID {
                _ = try await client.send(Routes.Location.updateZone(id, form))
            } else {
                _ = try await client.send(Routes.Location.addZone(form))
            }
        } catch {
            return error
        }
        await placesChanged()
        return nil
    }

    private func deletePlace(_ draft: PlaceDraft) async -> APIError? {
        guard let id = draft.zoneID else { return nil }
        do throws(APIError) {
            _ = try await client.send(Routes.Location.deleteZone(id))
        } catch {
            return error
        }
        await placesChanged()
        return nil
    }

    /// The switch answers at once; the hub's answer replaces the row, a refusal puts it back.
    private func setEnabled(_ id: String, _ on: Bool) async {
        guard let before = tasks.first(where: { $0.id == id }) else { return }
        func put(_ task: ZoneTask) {
            if let index = tasks.firstIndex(where: { $0.id == id }) { tasks[index] = task }
        }
        var wanted = before
        wanted.enabled = on
        await model.repository.mutate(
            before.title, Routes.Location.setTaskEnabled(id, on), queues: false,
            apply: { put(wanted) }, rollback: { put(before) }, settle: { put($0.task) })
    }

    private func save(_ draft: ZoneTaskDraft) async -> APIError? {
        let ordered = zones.map(\.id).filter(draft.zones.contains)
        let form = ZoneTaskForm(
            zones: ordered, kind: draft.kind, title: draft.title, request: draft.request, until: draft.until,
            enabled: draft.enabled)
        do throws(APIError) {
            if let id = draft.taskID {
                _ = try await client.send(Routes.Location.updateTask(id, form, rev: draft.rev))
            } else {
                _ = try await client.send(Routes.Location.addTask(form))
            }
        } catch {
            return error
        }
        await load()
        return nil
    }

    private func deleteTask(_ draft: ZoneTaskDraft) async -> APIError? {
        guard let id = draft.taskID else { return nil }
        do throws(APIError) {
            _ = try await client.send(Routes.Location.deleteTask(id, rev: draft.rev))
        } catch {
            return error
        }
        await load()
        return nil
    }

    @discardableResult
    private func run(_ id: String, title: String) async -> APIError? {
        do throws(APIError) {
            _ = try await client.send(Routes.Location.runTask(id))
        } catch {
            self.error = error
            return error
        }
        withAnimation { started = title }
        return nil
    }
}

/// A place being added or changed: its name, the map's centre and the radius.
struct PlaceDraft: Identifiable, Hashable {
    var id: String
    var zoneID: String?
    var name: String
    var latitude: Double
    var longitude: Double
    var radius: Double

    init(_ zone: LocationZone) {
        id = zone.id
        zoneID = zone.id
        name = zone.name
        latitude = zone.latitude
        longitude = zone.longitude
        radius = zone.radiusM
    }

    private init(latitude: Double, longitude: Double) {
        id = "new"
        zoneID = nil
        name = ""
        self.latitude = latitude
        self.longitude = longitude
        radius = 200
    }

    /// A new place starts where the first one is (home), else in Paris.
    static func new(near zone: LocationZone?) -> PlaceDraft {
        PlaceDraft(latitude: zone?.latitude ?? 48.8566, longitude: zone?.longitude ?? 2.3522)
    }

    var center: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

/// A zone task being added or changed. `until` is kept as it was: the form does not show it.
struct ZoneTaskDraft: Identifiable, Hashable {
    var id: String
    var taskID: String?
    var rev: String?
    var zones: Set<String>
    var kind: ZoneTransitionKind
    var title: String
    var request: String
    var until: String?
    var enabled: Bool

    init(_ task: ZoneTask) {
        id = task.id
        taskID = task.id
        rev = task.rev
        zones = Set(task.placeIDs)
        kind = task.kind
        title = task.title
        request = task.request
        until = task.until
        enabled = task.isEnabled
    }

    private init(zone: String) {
        id = "new-\(zone)"
        zones = [zone]
        kind = .enter
        title = ""
        request = ""
        enabled = true
    }

    static func new(zone: String) -> ZoneTaskDraft { ZoneTaskDraft(zone: zone) }
}

/// The place's form: its name, a map to move under the pin, the radius.
struct PlaceEditor: View {
    @State var draft: PlaceDraft
    let save: (PlaceDraft) async -> APIError?
    let delete: (() async -> APIError?)?
    @Environment(\.dismiss) private var dismiss
    @State private var camera: MapCameraPosition
    @State private var busy = false
    @State private var error: APIError?
    @State private var confirming = false

    init(draft: PlaceDraft, save: @escaping (PlaceDraft) async -> APIError?, delete: (() async -> APIError?)?) {
        _draft = State(initialValue: draft)
        self.save = save
        self.delete = delete
        let span = max(draft.radius * 5, 1000)
        _camera = State(
            initialValue: .region(MKCoordinateRegion(center: draft.center, latitudinalMeters: span, longitudinalMeters: span)))
    }

    var body: some View {
        Form {
            Section {
                TextField(SettingsCopy.string("settings.places.name"), text: $draft.name)
            }
            Section {
                Map(position: $camera) {
                    MapCircle(center: draft.center, radius: draft.radius)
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
                .onMapCameraChange(frequency: .onEnd) { context in
                    draft.latitude = context.region.center.latitude
                    draft.longitude = context.region.center.longitude
                }
                .frame(height: 300)
                .listRowInsets(EdgeInsets())
                LabeledContent(SettingsCopy.string("settings.places.radius"), value: "\(Int(draft.radius)) m")
                Slider(value: $draft.radius, in: 100...5000, step: 50)
                    .accessibilityLabel(SettingsCopy.string("settings.places.radius"))
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.places.map.footer"))
            }
            if let error {
                Section { SettingsErrorRow(error: error) { self.error = nil } }
            }
            if delete != nil {
                Section {
                    Button(SettingsCopy.string("settings.places.delete"), role: .destructive) { confirming = true }
                }
            }
        }
        .settingsForm()
        .navigationTitle(draft.zoneID == nil ? SettingsCopy.string("settings.places.new") : SettingsCopy.string("settings.places.edit"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CommonCopy.cancel) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(CommonCopy.save) { perform { await save(draft) } }
                    .disabled(busy || draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .confirmationDialog(
            SettingsCopy.string("settings.places.delete.title \(draft.name)"), isPresented: $confirming, titleVisibility: .visible
        ) {
            Button(SettingsCopy.string("settings.places.delete"), role: .destructive) {
                if let delete { perform(delete) }
            }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: {
            Text(SettingsCopy.string("settings.places.delete.message"))
        }
    }

    private func perform(_ action: @escaping () async -> APIError?) {
        busy = true
        Task {
            let failed = await action()
            busy = false
            if let failed { withAnimation { error = failed } } else { dismiss() }
        }
    }
}

/// A zone task's form: arriving or leaving, on or off, its places, its title and what the assistant
/// does; for a saved one, "Lancer maintenant" and "Supprimer".
struct ZoneTaskEditor: View {
    @State var draft: ZoneTaskDraft
    let zones: [LocationZone]
    let save: (ZoneTaskDraft) async -> APIError?
    let run: (() async -> APIError?)?
    let delete: (() async -> APIError?)?
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var error: APIError?
    @State private var started = false

    init(
        draft: ZoneTaskDraft, zones: [LocationZone], save: @escaping (ZoneTaskDraft) async -> APIError?,
        run: (() async -> APIError?)?, delete: (() async -> APIError?)?
    ) {
        _draft = State(initialValue: draft)
        self.zones = zones
        self.save = save
        self.run = run
        self.delete = delete
    }

    var body: some View {
        Form {
            Section {
                Picker(SettingsCopy.string("settings.places.task.kind"), selection: $draft.kind) {
                    Text(SettingsCopy.string("settings.places.task.enter")).tag(ZoneTransitionKind.enter)
                    Text(SettingsCopy.string("settings.places.task.exit")).tag(ZoneTransitionKind.exit)
                }
                .pickerStyle(.segmented)
                Toggle(SettingsCopy.string("settings.places.task.enabled"), isOn: $draft.enabled)
                    .tint(Color.hub.tint)
            }
            Section {
                ForEach(zones) { zone in
                    Button {
                        if draft.zones.contains(zone.id) { draft.zones.remove(zone.id) } else { draft.zones.insert(zone.id) }
                    } label: {
                        HStack {
                            Label(zone.name, systemImage: PlacesSettings.symbol(zone))
                                .foregroundStyle(.primary)
                            Spacer()
                            if draft.zones.contains(zone.id) {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Color.hub.tint)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(draft.zones.contains(zone.id) ? .isSelected : [])
                }
                if spots.count > 1 {
                    Button(SettingsCopy.string("settings.places.task.all_spots"), systemImage: "wind") {
                        draft.zones.formUnion(spots)
                    }
                    .foregroundStyle(Color.hub.tint)
                    .disabled(spots.isSubset(of: draft.zones))
                }
            } header: {
                Text(SettingsCopy.string("settings.places.task.places"))
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.places.task.places.footer"))
            }
            Section {
                TextField(SettingsCopy.string("settings.places.task.title"), text: $draft.title)
            }
            Section {
                TextEditor(text: $draft.request)
                    .frame(minHeight: 120)
            } header: {
                Text(SettingsCopy.string("settings.places.task.request"))
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.places.task.request.footer"))
            }
            if let error {
                Section { SettingsErrorRow(error: error) { self.error = nil } }
            }
            if let run {
                Section {
                    Button {
                        Task {
                            busy = true
                            let failed = await run()
                            busy = false
                            withAnimation {
                                error = failed
                                started = failed == nil
                            }
                        }
                    } label: {
                        Label(SettingsCopy.string("settings.places.run"), systemImage: "play.fill")
                            .foregroundStyle(Color.hub.tint)
                    }
                    .disabled(busy)
                } footer: {
                    SettingsFooter(
                        started ? SettingsCopy.string("settings.places.run.started") : SettingsCopy.string("settings.places.run.footer"))
                }
            }
            if let delete {
                Section {
                    Button(SettingsCopy.string("settings.places.task.delete"), role: .destructive) { perform(delete) }
                        .disabled(busy)
                }
            }
        }
        .settingsForm()
        .navigationTitle(
            draft.taskID == nil ? SettingsCopy.string("settings.places.task.new") : SettingsCopy.string("settings.places.task.edit"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CommonCopy.cancel) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(CommonCopy.save) { perform { await save(draft) } }
                    .disabled(busy || !complete)
            }
        }
    }

    private var spots: Set<String> { Set(zones.filter { $0.source == .spot }.map(\.id)) }

    private var complete: Bool {
        !draft.zones.isEmpty && !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func perform(_ action: @escaping () async -> APIError?) {
        busy = true
        Task {
            let failed = await action()
            busy = false
            if let failed { withAnimation { error = failed } } else { dismiss() }
        }
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .places) }
        .previewEnvironment()
}
