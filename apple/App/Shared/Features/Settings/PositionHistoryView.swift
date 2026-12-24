import Combine
import HubAPI
import HubCore
import HubDesign
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Mes positions (docs/hub-api.md §15): where Lineup reported the user, kept on the hub as
/// many days as they chose, as stays ("Office, 9:02 – 18:10, 212 positions") on a
/// clustered map and in a list, newest first. The first page of a period shows at once; the
/// older pages follow by themselves, and the map takes each one without redrawing the rest.
/// Face ID, Touch ID or the device's passcode is asked each time the screen opens and each
/// time the app comes back to the front, whether or not the Pro lock is on. The stays live
/// in this view's memory only: never in the cache, dropped as soon as the screen locks.
struct PositionHistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var gate = PositionsGate()
    @State private var period = HistoryPeriod.days(3)
    @State private var stays: [LocationStay] = []
    @State private var nextTo: Date?
    @State private var shownFrom: Date?
    @State private var shownTo: Date?
    @State private var pending = 0
    @State private var retentionDays: Int?
    /// « Dernière position connue »: nil until read, and from an older hub.
    @State private var last: LocationState.Last?
    @State private var loaded = false
    @State private var loadingMore = false
    @State private var error: APIError?
    @State private var selection: LocationStay.ID?
    @State private var focus: LocationStay?
    @State private var focusToken = 0
    @State private var fitToken = 0
    @State private var choosingDates = false

    /// Stays per page, and the pages a period loads by itself at most.
    private static let pageSize = 200
    private static let maxPages = 25
    /// Asking again while the hub still names the newest places: a few times, a few seconds apart.
    private static let namingPolls = 10
    private static let namingPause: Duration = .seconds(3)

    private struct LoadKey: Hashable {
        var open: Bool
        var period: HistoryPeriod
    }

    var body: some View {
        Group {
            if gate.isOpen {
                content
            } else {
                PositionsLockView(gate: gate)
            }
        }
        .navigationTitle(SettingsCopy.string("settings.positions.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if gate.isOpen, (retentionDays ?? 1) > 0 {
                ToolbarItem(placement: .primaryAction) { periodMenu }
            }
        }
        .sheet(isPresented: $choosingDates) {
            NavigationStack {
                PeriodPicker(retentionDays: retentionDays ?? 3) { from, to in
                    period = .range(from: from, to: to)
                }
            }
            #if os(macOS)
            .frame(minWidth: 420, minHeight: 320)
            #endif
        }
        .task(id: LoadKey(open: gate.isOpen, period: period)) {
            forget()
            guard gate.isOpen else { return }
            await load()
        }
        .onDisappear {
            gate.close()
            forget()
        }
        .onReceive(NotificationCenter.default.publisher(for: PositionsGate.leftNotification)) { _ in
            gate.appLeft()
        }
        .onReceive(NotificationCenter.default.publisher(for: PositionsGate.backNotification)) { _ in
            Task { await gate.open() }
        }
    }

    private var periodMenu: some View {
        Menu {
            ForEach(HistoryPeriod.presets(keeping: retentionDays ?? 3), id: \.self) { days in
                Button {
                    period = .days(days)
                } label: {
                    if period == .days(days) {
                        Label(SettingsCopy.lastDays(days), systemImage: "checkmark")
                    } else {
                        Text(SettingsCopy.lastDays(days))
                    }
                }
            }
            Divider()
            Button(SettingsCopy.string("settings.positions.period.custom")) { choosingDates = true }
        } label: {
            Label(SettingsCopy.string("settings.positions.period"), systemImage: "calendar")
        }
    }

    @ViewBuilder
    private var content: some View {
        if let error, stays.isEmpty {
            Form {
                Section {
                    SettingsErrorRow(error: error) {
                        self.error = nil
                        Task { await load() }
                    }
                }
            }
            .settingsForm()
        } else if !loaded {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if stays.isEmpty, let last {
            Form {
                lastKnownSection(last)
                Section {
                    EmptyView()
                } footer: {
                    SettingsFooter(
                        SettingsCopy.string(retentionDays == 0 ? "settings.positions.off.detail" : "settings.positions.empty.detail"))
                }
            }
            .settingsForm()
        } else if retentionDays == 0 {
            ContentUnavailableView(
                SettingsCopy.string("settings.positions.off"), systemImage: "location.slash",
                description: Text(SettingsCopy.string("settings.positions.off.detail")))
        } else if stays.isEmpty {
            ContentUnavailableView(
                SettingsCopy.string("settings.positions.empty"), systemImage: "location.slash",
                description: Text(SettingsCopy.string("settings.positions.empty.detail")))
        } else {
            VStack(spacing: 0) {
                StayMapView(
                    stays: stays.reversed(), lastID: stays.first?.id, fitToken: fitToken, focus: focus,
                    focusToken: focusToken, select: { selection = $0 }
                )
                .frame(minHeight: 240, idealHeight: 340, maxHeight: 420)
                list
            }
        }
    }

    private var list: some View {
        let days = Self.days(of: stays)
        return List {
            if let last { lastKnownSection(last) }
            if let shownFrom, let shownTo {
                Section {
                    EmptyView()
                } header: {
                    Text(SettingsCopy.periodLine(from: shownFrom, to: shownTo, stays: stays.count, more: nextTo != nil))
                }
            }
            ForEach(days, id: \.self) { day in
                Section {
                    ForEach(stays.filter { Self.day($0.start) == day }) { stay in
                        row(stay)
                    }
                } header: {
                    Text(day)
                }
            }
            if loadingMore {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
            Section {
                EmptyView()
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.positions.footer"))
            }
        }
        .refreshable { await load() }
    }

    /// Where the phone was last, how long ago, and its battery then: for a phone left somewhere.
    private func lastKnownSection(_ last: LocationState.Last) -> some View {
        Section {
            Button {
                focus = LocationStay(
                    start: last.recordedAt, end: last.recordedAt, latitude: last.latitude, longitude: last.longitude,
                    accuracyM: last.accuracyM)
                focusToken += 1
            } label: {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Label(SettingsCopy.string("settings.positions.lastknown"), systemImage: "location.fill")
                        .foregroundStyle(Color.hub.tint)
                    Text("\(Self.time(last.recordedAt)) · \(SettingsCopy.lastKnown(last))")
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func row(_ stay: LocationStay) -> some View {
        let isLast = stay.id == stays.first?.id
        return Button {
            selection = stay.id
            focus = stay
            focusToken += 1
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                Text(Self.span(stay))
                    .font(.body.monospacedDigit())
                    .foregroundStyle(isLast ? Color.hub.tint : Color.primary)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    if stay.isMove {
                        Label(SettingsCopy.string("settings.positions.move"), systemImage: "arrow.triangle.turn.up.right.diamond")
                            .foregroundStyle(Color.hub.rowSecondary)
                    } else {
                        Text(stay.place ?? placeholder)
                            .foregroundStyle(stay.place == nil ? Color.secondary : Color.primary)
                    }
                    Text(Self.detail(stay))
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                Spacer(minLength: 0)
                if isLast {
                    Image(systemName: "location.fill")
                        .foregroundStyle(Color.hub.tint)
                        .accessibilityLabel(SettingsCopy.string("settings.positions.last"))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(stay.id == selection ? Color.hub.tint.opacity(0.12) : nil)
    }

    private var placeholder: String {
        pending > 0 ? SettingsCopy.string("settings.positions.naming") : SettingsCopy.string("settings.positions.unnamed")
    }

    /// The period's first page, then the older ones by themselves, then the places the hub
    /// was still naming, as long as the screen stays open.
    private func load() async {
        let bounds = period.bounds(now: Date())
        // An older hub has no such route: the line stays hidden.
        let current = try? await model.repository.client.send(Routes.Location.current())
        guard gate.isOpen else { return }
        last = current?.location.last
        guard let first = await page(from: bounds.from, to: bounds.to) else { return }
        stays = first.stays
        nextTo = first.nextTo
        shownFrom = first.from
        shownTo = first.to
        pending = first.pending
        retentionDays = first.retentionDays
        loaded = true
        fitToken += 1
        var pages = 1
        while let to = nextTo, pages < Self.maxPages, gate.isOpen, !Task.isCancelled {
            loadingMore = true
            defer { loadingMore = false }
            guard let older = await page(from: bounds.from, to: to) else { return }
            let known = Set(stays.map(\.id))
            stays += older.stays.filter { !known.contains($0.id) }
            nextTo = older.nextTo
            pending += older.pending
            pages += 1
        }
        loadingMore = false
        for _ in 0..<Self.namingPolls where pending > 0 {
            try? await Task.sleep(for: Self.namingPause)
            guard gate.isOpen, !Task.isCancelled else { return }
            guard let again = await page(from: bounds.from, to: bounds.to) else { return }
            let named = Dictionary(again.stays.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            stays = stays.map { named[$0.id] ?? $0 }
            pending = again.pending
        }
    }

    private func page(from: Date?, to: Date?) async -> LocationHistoryPage? {
        do throws(APIError) {
            let answer = try await model.repository.client.send(
                Routes.Location.history(from: from, to: to, limit: Self.pageSize))
            guard gate.isOpen else { return nil }
            error = nil
            return answer
        } catch {
            self.error = error
            loaded = true
            return nil
        }
    }

    private func forget() {
        stays = []
        last = nil
        nextTo = nil
        pending = 0
        loaded = false
        loadingMore = false
        selection = nil
        focus = nil
    }

    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(.hub))
    }

    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(.hub)).localizedCapitalized
    }

    static func days(of stays: [LocationStay]) -> [String] {
        var seen: [String] = []
        for stay in stays {
            let day = day(stay.start)
            if seen.last != day { seen.append(day) }
        }
        return seen
    }

    /// « 09:02 – 18:10 », or one time for a stay of one position; a stay over midnight says
    /// its start's day under its own.
    static func span(_ stay: LocationStay) -> String {
        if stay.end.timeIntervalSince(stay.start) < 60 { return time(stay.start) }
        return "\(time(stay.start)) – \(time(stay.end))"
    }

    /// « 212 positions · à 65 m près »; a move: « 2,4 km · 31 positions ».
    static func detail(_ stay: LocationStay) -> String {
        var parts = [SettingsCopy.positions(stay.count)]
        if stay.isMove {
            if let metres = stay.distanceM { parts.insert(distance(metres), at: 0) }
        } else if let accuracy = stay.accuracyM {
            parts.append(SettingsCopy.string("settings.positions.accuracy \(distance(accuracy))"))
        }
        return parts.joined(separator: " · ")
    }

    /// « 65 m », « 1,2 km ».
    static func distance(_ metres: Double) -> String {
        if metres < 1000 { return "\(Int(metres.rounded())) m" }
        return "\((metres / 1000).formatted(.number.precision(.fractionLength(1)).locale(.hub))) km"
    }
}

/// The period « Mes positions » shows: the last days, or dates the user chose.
enum HistoryPeriod: Hashable {
    case days(Int)
    case range(from: Date, to: Date)

    func bounds(now: Date) -> (from: Date?, to: Date?) {
        switch self {
        case .days(let days): (now.addingTimeInterval(-Double(days) * 86_400), nil)
        case .range(let from, let to): (from, to)
        }
    }

    /// The choices of the menu, up to the days the hub keeps, that many included.
    static func presets(keeping days: Int) -> [Int] {
        let choices = [1, 3, 7, 30, 90, 365].filter { $0 < days }
        return days > 0 ? choices + [days] : []
    }
}

/// « Choisir les dates… »: a start and an end within the days the hub keeps.
private struct PeriodPicker: View {
    let retentionDays: Int
    let choose: (Date, Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var from = Calendar.current.startOfDay(for: Date())
    @State private var to = Date()

    var body: some View {
        let oldest = Calendar.current.startOfDay(for: Date().addingTimeInterval(-Double(retentionDays) * 86_400))
        Form {
            DatePicker(SettingsCopy.string("settings.positions.period.from"), selection: $from, in: oldest...Date())
            DatePicker(SettingsCopy.string("settings.positions.period.to"), selection: $to, in: from...Date())
        }
        .settingsForm()
        .navigationTitle(SettingsCopy.string("settings.positions.period.custom"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CommonCopy.cancel) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(SettingsCopy.string("settings.positions.period.show")) {
                    choose(from, max(to, from.addingTimeInterval(60)))
                    dismiss()
                }
            }
        }
    }
}

/// The screen's own lock, apart from the Pro lock (AppLock): shut when the screen opens and
/// each time the app leaves the front, opened by the device owner only.
@Observable @MainActor
final class PositionsGate {
    typealias Authenticator = @Sendable (_ reason: String) async -> Bool

    private(set) var isOpen = false
    private(set) var isAuthenticating = false
    private(set) var failed = false
    private let authenticator: Authenticator

    init(authenticator: @escaping Authenticator = PositionsGate.launchAuthenticator) {
        self.authenticator = authenticator
    }

    /// The device owner, except in a demo launched with `-PositionsAuth refuse` (UI tests): it
    /// refuses at once, with no system passcode sheet to take the test's next tap.
    nonisolated static var launchAuthenticator: Authenticator {
        let demo = ProcessInfo.processInfo.arguments.contains("-HubMock")
        guard demo, UserDefaults.standard.string(forKey: "PositionsAuth") == "refuse" else { return AppLock.evaluate }
        return { _ in false }
    }

    var biometry: AppLock.Biometry { AppLock.currentBiometry() }

    /// Face ID, Touch ID or the passcode; the system's own sheet makes the app inactive for a
    /// moment, which must not shut the gate it is opening.
    func open() async {
        guard !isOpen, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }
        let granted = await authenticator(SettingsCopy.string("settings.positions.lock.reason"))
        failed = !granted
        isOpen = granted
    }

    func close() {
        isOpen = false
    }

    func appLeft() {
        guard !isAuthenticating else { return }
        isOpen = false
    }

    #if os(iOS)
    static let leftNotification = UIApplication.didEnterBackgroundNotification
    static let backNotification = UIApplication.willEnterForegroundNotification
    #else
    static let leftNotification = NSApplication.didResignActiveNotification
    static let backNotification = NSApplication.didBecomeActiveNotification
    #endif
}

/// What stands in for « Mes positions » until the owner is recognised.
private struct PositionsLockView: View {
    let gate: PositionsGate

    var body: some View {
        let biometry = gate.biometry
        VStack(spacing: Spacing.l) {
            Image(systemName: "location.slash.fill")
                .font(.system(.largeTitle, weight: .semibold))
                .foregroundStyle(Color.hub.tint)
                .symbolEffect(.bounce, value: gate.failed)
                .accessibilityHidden(true)
            VStack(spacing: Spacing.xs) {
                Text(SettingsCopy.string("settings.positions.lock.title"))
                    .font(.hub.stateSentence)
                Text(detail(biometry))
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: HubSize.readingWidth)
            if biometry != .unavailable {
                Button {
                    Task { await gate.open() }
                } label: {
                    Label(SettingsCopy.unlockTitle(biometry), systemImage: SettingsCopy.biometrySymbol(biometry))
                        .padding(.horizontal, Spacing.s)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(gate.isAuthenticating)
            }
            if gate.failed {
                Text(SettingsCopy.string("settings.positions.lock.failed"))
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.hubBackground)
        .task { await gate.open() }
    }

    /// Without a passcode the device cannot tell its owner: the screen stays shut.
    private func detail(_ biometry: AppLock.Biometry) -> String {
        if biometry == .unavailable { return SettingsCopy.string("settings.positions.lock.unavailable") }
        return SettingsCopy.string("settings.positions.lock.detail")
    }
}
