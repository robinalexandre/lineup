import Foundation

/// One row of Settings › Devices, which is one list: a phone or an app, a computer, or a computer
/// together with the Lineup app that runs on it.
///
/// A computer and an app are one row only when the hub says so: the app's `machine` (the name the
/// person gave "Cet ordinateur est", or the one the Mac app took when it set the Mac up) is the
/// computer's name. Never a guess from the device's own name.
public struct DeviceRow: Hashable, Sendable, Identifiable {
    /// What the device does for Lineup, as the chips of its row say.
    public enum Capability: String, Hashable, Sendable, CaseIterable {
        /// The Lineup app is on it: a phone, a tablet or a Mac app.
        case app
        /// The app can start and drive sessions there (its runner).
        case runs
        /// It sends its Claude Code sessions to Lineup (its uploader).
        case uploads
        /// It keeps itself awake while a session runs.
        case awake
    }

    /// What the device is, for its icon.
    public enum Kind: Hashable, Sendable {
        case phone
        case laptop
        case desktop
    }

    public var id: String
    public var name: String
    public var kind: Kind
    /// The Lineup app on it; `nil` for a computer that has none.
    public var app: Device?
    /// The computer it is, when it is one.
    public var computer: ComputerEntry?
    public var capabilities: [Capability]
    /// The latest sign of life of anything that makes it up.
    public var lastSeen: Date?

    public var isMe: Bool { app?.isMe == true }

    /// The app that runs on `machine`: a live app whose `machine` is that name. When two claim it,
    /// the one seen last.
    public static func app(on machine: String, among apps: [Device]) -> Device? {
        apps.filter { $0.machine == machine }
            .max { ($0.lastSeenAt ?? $0.createdAt) < ($1.lastSeenAt ?? $1.createdAt) }
    }

    /// The other apps `app` paired: revoking it can take them too.
    public static func paired(by app: Device, among apps: [Device]) -> [Device] {
        apps.filter { $0.pairedBy == app.id && !$0.isMe }
    }

    /// Every device once: each computer with the app that runs on it, each other phone or app by
    /// itself; this device first, then the last seen first. `devices` are the live ones (§2.3);
    /// `statuses` the computers' status (§8.9), none from a hub without it.
    public static func rows(statuses: [ComputerStatus], devices: [Device]) -> [DeviceRow] {
        let live = devices.filter { !$0.isRevoked }
        let apps = live.filter { $0.kind == .app }
        var taken: Set<String> = []
        var rows: [DeviceRow] = ComputerEntry.entries(statuses: statuses, devices: live).map { entry in
            let app = Self.app(on: entry.machine, among: apps)
            if let app { taken.insert(app.id) }
            var capabilities: [Capability] = []
            if app != nil { capabilities.append(.app) }
            if entry.driven { capabilities.append(.runs) }
            if entry.sends { capabilities.append(.uploads) }
            if entry.status?.awake == "on" { capabilities.append(.awake) }
            let platform = (entry.status?.os).flatMap(DevicePlatform.init(rawValue:)) ?? entry.platform ?? app?.platform
            return DeviceRow(
                id: "computer:\(entry.machine)", name: entry.machine, kind: kind(of: platform), app: app, computer: entry,
                capabilities: capabilities, lastSeen: [entry.lastSeen, app.map { $0.lastSeenAt ?? $0.createdAt }].compactMap { $0 }.max())
        }
        rows += apps.filter { !taken.contains($0.id) }.map { app in
            DeviceRow(
                id: "app:\(app.id)", name: app.name, kind: kind(of: app.platform), app: app, computer: nil, capabilities: [.app],
                lastSeen: app.lastSeenAt ?? app.createdAt)
        }
        return rows.sorted { lhs, rhs in
            if lhs.isMe != rhs.isMe { return lhs.isMe }
            let (a, b) = (lhs.lastSeen ?? .distantPast, rhs.lastSeen ?? .distantPast)
            return a == b ? lhs.id < rhs.id : a > b
        }
    }

    private static func kind(of platform: DevicePlatform?) -> Kind {
        switch platform {
        case .ios: .phone
        case .windows, .linux: .desktop
        default: .laptop
        }
    }
}
