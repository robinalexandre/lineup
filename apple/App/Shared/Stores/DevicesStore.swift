import Foundation
import HubAPI
import HubCore
import HubStore
import Observation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Paired devices, for Réglages › Appareils and Sécurité (DESIGN §9.3). Not cached.
@Observable @MainActor
final class DevicesStore {
    private(set) var state: Loadable<DevicesResponse> = .empty
    /// Devices being revoked: hidden at once, back if the server refuses.
    private(set) var revoking: Set<String> = []
    private let repository: Repository

    init(repository: Repository) {
        self.repository = repository
    }

    func refresh() async {
        await repository.load(Routes.Devices.list(), current: state) { self.state = $0 }
    }

    private var live: [Device] {
        (state.value?.devices ?? []).filter { !$0.isRevoked && !revoking.contains($0.id) }
    }

    /// Phones, tablets, Macs and browsers: this device first, then the others by last seen.
    /// A computer's uploader and runner are listed under its computer instead.
    var apps: [Device] {
        live.filter { $0.kind == .app }
            .sorted { lhs, rhs in
                if lhs.isMe != rhs.isMe { return lhs.isMe }
                return (lhs.lastSeenAt ?? lhs.createdAt) > (rhs.lastSeenAt ?? rhs.createdAt)
            }
    }

    /// Every computer once: the computers' status (`statuses`) and their paired devices together.
    func computers(_ statuses: [ComputerStatus]) -> [ComputerEntry] {
        ComputerEntry.entries(statuses: statuses, devices: live)
    }

    /// Every device once, for Réglages › Appareils: the computers (`statuses`) each with the app
    /// that runs on it, the other phones and apps by themselves, this device first then by last seen.
    func rows(_ statuses: [ComputerStatus]) -> [DeviceRow] {
        DeviceRow.rows(statuses: statuses, devices: live)
    }

    var me: Device? { state.value?.devices.first(where: \.isMe) }

    /// `PATCH /devices/me` with the new name. Empty names are refused before sending.
    func rename(to name: String) async throws(APIError) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 60, trimmed != me?.name else { return }
        try await updateMe(DeviceUpdate(name: trimmed), label: SettingsCopy.string("settings.outbox.label.rename")) {
            $0.name = trimmed
        }
    }

    /// "Cet ordinateur est": the computer's sync name (`mac`, `windows`), or none.
    func setMachine(_ machine: String?) async throws(APIError) {
        guard machine != me?.machine else { return }
        let change: FieldChange<String> = machine.map { .set($0) } ?? .clear
        try await updateMe(DeviceUpdate(machine: change), label: SettingsCopy.string("settings.outbox.label.machine")) {
            $0.machine = machine
        }
    }

    private func updateMe(
        _ update: DeviceUpdate, label: String, optimistic: (inout Device) -> Void
    ) async throws(APIError) {
        guard let before = state.value, let index = before.devices.firstIndex(where: \.isMe) else { return }
        var after = before
        optimistic(&after.devices[index])
        state = .fresh(after, at: HubClock.now)
        do {
            if case .sent(let response) = try await repository.send(Routes.Devices.updateMe(update), label: label) {
                var saved = after
                saved.devices[index] = response.device
                state = .fresh(saved, at: HubClock.now)
            }
        } catch {
            state = .fresh(before, at: HubClock.now)
            throw error
        }
    }

    /// "Révoquer": the device's token stops working at once.
    /// `cascade` also revokes the devices it paired, and the ones those paired.
    func revoke(_ device: Device, cascade: Bool = false) async throws(APIError) {
        revoking.insert(device.id)
        do {
            _ = try await repository.client.send(Routes.Devices.delete(id: device.id, cascade: cascade))
            revoking.remove(device.id)
            await refresh()
        } catch {
            revoking.remove(device.id)
            throw error
        }
    }

    /// Takes back one part of a computer (what sends its sessions, or what lets the app drive
    /// them): each of its devices revoked; the list read again.
    func revoke(_ devices: [Device]) async throws(APIError) {
        let ids = Set(devices.map(\.id))
        revoking.formUnion(ids)
        defer { revoking.subtract(ids) }
        for device in devices {
            _ = try await repository.client.send(Routes.Devices.delete(id: device.id))
        }
        await refresh()
    }

    /// "Appairer un appareil": a code valid 10 minutes, for a QR code and a link.
    func newPairingCode() async throws(APIError) -> PairingCode {
        try await repository.client.send(Routes.Devices.pairingCode(kind: .app))
    }

    /// "Ajouter un ordinateur" (hub-api.md §8.11): a setup code valid 10 minutes and once, and
    /// the line the hub wrote for it. `drive` needs a trusted app (`403 untrusted_pairing`).
    func setUpComputer(machine: String, drive: Bool, folder: String?, thisDevice: Bool = false) async throws(APIError) -> ComputerSetupCode {
        try await repository.client.send(
            Routes.Computers.setup(ComputerSetupBody(machine: machine, drive: drive, folder: folder, thisDevice: thisDevice)))
    }

    /// "Désappairer cet appareil": tells the server (best effort: an unreachable server must not
    /// keep the device paired), gives the APNs token back so nothing reaches an unpaired device
    /// even when the server never heard of the unpairing, then clears the Keychain token, the
    /// cache, the outbox and the local state.
    func unpairThisDevice() async throws {
        let id = me?.id ?? (try? repository.stores.keychain.pairing())?.deviceID
        if let id {
            _ = try? await repository.client.send(Routes.Devices.delete(id: id))
        }
        #if os(iOS)
        UIApplication.shared.unregisterForRemoteNotifications()
        #else
        NSApplication.shared.unregisterForRemoteNotifications()
        #endif
        try await repository.stores.unpair()
        state = .empty
    }
}
