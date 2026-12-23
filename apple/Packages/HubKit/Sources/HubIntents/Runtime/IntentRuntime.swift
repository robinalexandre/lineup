import Foundation
import HubAPI
import HubCore
import HubStore

/// What the intents, widgets, controls and Spotlight run on outside the app's model: the App
/// Group cache, the shared Keychain pairing and the hub, or the fixtures in demo mode.
///
/// The widget extension never sees the app's launch arguments, so the app records its mode in
/// the App Group (`recordAppLaunch`): a TestFlight build started with `-HubMock 1` shows the
/// fixtures in its widgets too (ARCHITECTURE §6, demo mode).
public struct IntentRuntime: Sendable {
    public enum Connection: Sendable, Hashable {
        case paired
        case unpaired
        /// The fixtures of `MockHubClient`.
        case demo
    }

    public let repository: Repository
    public let connection: Connection
    /// Where intents queue the writes they could not deliver. Never the app's `Outbox`: see
    /// `PendingWrites`.
    public let pendingWrites: PendingWrites

    /// Read-only here: the cache and the preferences are read from the App Group files, and
    /// nothing in this process writes to `stores.outbox` or `stores.preferences`, whose
    /// in-memory copies would overwrite the app's.
    public var stores: HubStores { repository.stores }

    public init(repository: Repository, connection: Connection, pendingWrites: PendingWrites) {
        self.repository = repository
        self.connection = connection
        self.pendingWrites = pendingWrites
    }

    /// The runtime of this process: the app's mock when it runs with `-HubMock 1`, the demo
    /// mode the app recorded, or the pairing in the shared Keychain.
    public static func current(arguments: [String] = ProcessInfo.processInfo.arguments) -> IntentRuntime {
        if case .mock(let options) = HubMode.from(arguments: arguments) {
            return demo(options)
        }
        if let scenario = RecordedMode.demoScenario {
            var options = MockOptions(latency: .zero)
            options.scenario = scenario
            return demo(options)
        }
        let location = StorageLocation.shared()
            ?? StorageLocation(root: URL.applicationSupportDirectory.appending(path: "Lineup", directoryHint: .isDirectory))
        let keychain = KeychainStore.shared()
        let stores = HubStores(location: location, keychain: keychain)
        let pending = PendingWrites(directory: location.root)
        guard let saved = try? keychain.pairing(), let configuration = HubClient.Configuration(host: saved.host) else {
            return IntentRuntime(
                repository: Repository(client: NotPairedClient(), stores: stores), connection: .unpaired, pendingWrites: pending)
        }
        let client = HubClient(configuration: configuration, token: { keychain.token() })
        return IntentRuntime(repository: Repository(client: client, stores: stores), connection: .paired, pendingWrites: pending)
    }

    /// Tests, snapshots and demo mode: the fixtures. Each call gets its own stores, but a
    /// process makes one folder for all of them, so a widget in demo mode does not leave a new
    /// folder behind at every timeline.
    public static func demo(_ options: MockOptions = .fixed, location: StorageLocation? = nil) -> IntentRuntime {
        let location = location ?? DemoFolder.location(for: options.scenario)
        let stores = HubStores(location: location, keychain: KeychainStore(storage: MemorySecretStorage()))
        let connection: Connection = options.scenario == .unpaired ? .unpaired : .demo
        let clock = options.clock
        let now: @Sendable () -> Date = {
            if case .fixed(let date) = clock { return date }
            return Date()
        }
        let repository = Repository(client: MockHubClient(options: options), stores: stores, now: now)
        return IntentRuntime(repository: repository, connection: connection, pendingWrites: PendingWrites(directory: location.root))
    }

    /// Hidden from the widgets: ticked off a moment ago, or ticked off and still waiting to
    /// reach the hub.
    public func completedReminders(at now: Date) -> Set<String> {
        CompletedReminders.ids(at: now).union(pendingWrites.completedReminders)
    }

    /// Retries the writes intents left waiting, at each widget reload.
    public func deliverPendingWrites() async {
        guard connection == .paired, !pendingWrites.entries.isEmpty else { return }
        await pendingWrites.flush(using: repository.client)
    }

    /// A write from an intent: straight to the hub, else queued in `pendingWrites`.
    public func write<Response: Sendable>(
        _ endpoint: Endpoint<Response>, label: String, completesReminder: String? = nil
    ) async throws(APIError) -> PendingWrites.Delivery<Response> {
        try await pendingWrites.send(
            endpoint, label: label, completesReminder: completesReminder, client: repository.client, now: now)
    }

    /// Called by the app at launch so the widgets and controls follow its mode.
    public static func recordAppLaunch(arguments: [String] = ProcessInfo.processInfo.arguments) {
        if case .mock(let options) = HubMode.from(arguments: arguments) {
            RecordedMode.demoScenario = options.scenario
        } else {
            RecordedMode.demoScenario = nil
        }
    }

    public var isConnected: Bool { connection != .unpaired }

    public var preferences: Preferences {
        get async { await stores.preferences.value }
    }

    /// The scope the app shows: the active Focus's, else the one it was last left in.
    public func shownScope() async -> Scope {
        if let focus = FocusScope.active { return focus }
        return await preferences.scope
    }

    /// The freshest value it can get within `budget`: the hub's, else the cached snapshot.
    /// Widgets get a few seconds per timeline, so a slow hub never leaves them empty.
    public func freshest<Value: Decodable & Sendable>(
        _ key: CacheKey, _ endpoint: Endpoint<Value>, budget: Duration = .seconds(8)
    ) async -> Snapshot<Value>? {
        let repository = repository
        if connection != .unpaired {
            let fetched = await withTaskGroup(of: Snapshot<Value>?.self) { group in
                group.addTask { try? await repository.fetch(key, endpoint) }
                group.addTask {
                    try? await Task.sleep(for: budget)
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
            if let fetched { return fetched }
        }
        return await repository.cached(key, as: Value.self)
    }

    /// The instant the fixtures call now in demo mode, so a demo widget reads like the app.
    public var now: Date { repository.now() }

    /// Whether the hub serves a feature, as the app last read `GET /about` (hub-api.md §2.5);
    /// demo mode shows everything.
    public func offers(_ feature: HubFeature) -> Bool {
        connection == .demo || !FeatureAvailability.missing.contains(feature)
    }

    /// Throws "turned off on your hub" for an intent whose feature the user turned off.
    public func require(_ feature: HubFeature) throws(IntentFailure) {
        guard offers(feature) else { throw .turnedOff }
    }
}

/// The features the paired hub does not serve, written by the app each time it reads
/// `GET /about`, so the widgets, controls and intents hide or refuse them too.
public enum FeatureAvailability {
    private static let key = "lineup.hub-missing-features"

    private static var defaults: UserDefaults? { UserDefaults(suiteName: StorageLocation.appGroup) }

    public static var missing: Set<HubFeature> {
        get { Set((defaults?.stringArray(forKey: key) ?? []).compactMap(HubFeature.init(rawValue:))) }
        set { defaults?.set(newValue.map(\.rawValue).sorted(), forKey: key) }
    }

    private static let proofKey = "lineup.hub-proof-cards"

    /// Whether the hub lists `proof_cards`: said outright, never taken from what is missing, since
    /// a hub that does not refuses the message that names a card.
    public static var takesProofCards: Bool {
        get { defaults?.bool(forKey: proofKey) ?? false }
        set { defaults?.set(newValue, forKey: proofKey) }
    }

    /// The `cards` of a message sent from outside the app (Siri, a notification, the share sheet).
    static var cards: [String]? { takesProofCards ? ChatCards.proof : nil }
}

/// The client after unpairing: every call answers "not paired".
struct NotPairedClient: HubClientProtocol {
    func fetch<Response: Sendable>(_ endpoint: Endpoint<Response>, ifNoneMatch etag: String?) async throws(APIError) -> Fetched<Response> {
        throw .notPaired
    }

    func perform(_ request: RequestDescriptor) async throws(APIError) -> RawResponse {
        throw .notPaired
    }
}

/// The one throwaway folder of the demo runtimes in this process, one subfolder per scenario
/// so a failing scenario never reads the standard one's cache.
public enum DemoFolder {
    private static let root = StorageLocation.temporary().root

    public static func location(for scenario: MockOptions.Scenario) -> StorageLocation {
        StorageLocation(root: root.appending(path: scenario.rawValue, directoryHint: .isDirectory))
    }
}

/// The App Group defaults the app writes for its extensions.
enum RecordedMode {
    private static let key = "lineup.demo-scenario"

    private static var defaults: UserDefaults? { UserDefaults(suiteName: StorageLocation.appGroup) }

    static var demoScenario: MockOptions.Scenario? {
        get { defaults?.string(forKey: key).flatMap(MockOptions.Scenario.init(rawValue:)) }
        set { defaults?.set(newValue?.rawValue, forKey: key) }
    }
}
