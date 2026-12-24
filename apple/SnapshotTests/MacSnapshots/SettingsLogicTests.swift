import Foundation
import HubAPI
import HubCore
import HubStore
import XCTest

@testable import Lineup

/// Réglages' logic on the mock: the Pro groups, the device settings file, this device's name
/// and revocation, the outbox screen's actions, the Pro lock's re-arming.
@MainActor
final class SettingsLogicTests: XCTestCase {
    func testGroupsAreCleanedOnce() {
        XCTAssertEqual(SettingsStore.cleanGroups([" Work ", "work", "", "Maison", "MAISON"]), ["work", "maison"])
    }

    func testProGroupsAreSaved() async throws {
        let model = AppModel.preview()
        await model.settings.refresh()
        XCTAssertEqual(model.settings.state.value?.proGroups, ["work"])
        try await model.settings.setProGroups(["work", " Bureau "])
        XCTAssertEqual(model.settings.state.value?.proGroups, ["work", "bureau"])
    }

    func testRefusedGroupsRevert() async {
        let model = AppModel.preview(MockOptions(clock: .fixed(Date()), failures: [MockFailure("PUT /settings", .invalid(field: nil, detail: "no"))]))
        await model.settings.refresh()
        do {
            try await model.settings.setProGroups(["autre"])
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(model.settings.state.value?.proGroups, ["work"])
        }
    }

    func testDeviceSettingsReadLeniently() throws {
        let json = Data(#"{"launch_scope": "pro", "voice_rate": 9, "keep_screen_on": "oui", "future": 1}"#.utf8)
        let settings = try JSONDecoder().decode(DeviceSettings.self, from: json)
        XCTAssertEqual(settings.launchScope, .pro)
        XCTAssertEqual(settings.voiceRate, DeviceSettings.voiceRates.upperBound)
        XCTAssertTrue(settings.keepScreenOn)
        XCTAssertEqual(DeviceSettings.LaunchScope.lastUsed.scope(lastUsed: .perso), .perso)
    }

    func testRegularTrackingIsOffByDefaultAndKept() throws {
        XCTAssertFalse(DeviceSettings().regularTracking)
        let older = try JSONDecoder().decode(DeviceSettings.self, from: Data(#"{"share_location": true}"#.utf8))
        XCTAssertTrue(older.shareLocation)
        XCTAssertFalse(older.regularTracking)
        let model = AppModel.preview()
        model.settings.updateDevice { $0.regularTracking = true }
        defer { model.settings.updateDevice { $0.regularTracking = false } }
        let saved = try XCTUnwrap(DeviceSettingsStorage.defaults.data(forKey: DeviceSettingsStorage.settingsKey))
        XCTAssertTrue(String(decoding: saved, as: UTF8.self).contains(#""regular_tracking":true"#))
        XCTAssertTrue(try JSONDecoder().decode(DeviceSettings.self, from: saved).regularTracking)
    }

    func testTodaySectionsAreKeptPerScopeInTheDeviceSettings() throws {
        let model = AppModel.preview()
        model.settings.updateDevice { $0.todaySections.move(.ready, by: -7, in: .all) }
        model.settings.updateDevice { $0.todaySections.setHidden(true, .news, in: .pro) }
        let saved = try XCTUnwrap(DeviceSettingsStorage.defaults.data(forKey: DeviceSettingsStorage.settingsKey))
        let read = try JSONDecoder().decode(DeviceSettings.self, from: saved).todaySections
        XCTAssertEqual(read.sections(in: .all).first, .ready)
        XCTAssertEqual(read.sections(in: .pro).first, .attention)
        XCTAssertTrue(read.isHidden(.news, in: .pro))
        XCTAssertTrue(read.isDefault(in: .perso))

        let old = Data(#"{"launch_scope": "pro", "today_sections": {"all": {"order": ["widgets", "ready", "running"]}}}"#.utf8)
        let lenient = try JSONDecoder().decode(DeviceSettings.self, from: old)
        XCTAssertEqual(lenient.launchScope, .pro)
        XCTAssertEqual(lenient.todaySections.sections(in: .all), [.attention, .ready, .running, .hero, .news, .sinceYesterday, .today, .resume])
        model.settings.updateDevice { $0.todaySections = TodaySectionOrder() }
    }

    func testRenameAndRevoke() async throws {
        let model = AppModel.preview()
        await model.devices.refresh()
        try await model.devices.rename(to: "  iPhone de Sam ")
        XCTAssertEqual(model.devices.me?.name, "iPhone de Sam")
        let mac = try XCTUnwrap(model.devices.apps.first { !$0.isMe })
        try await model.devices.revoke(mac)
        XCTAssertFalse(model.devices.apps.contains { $0.id == mac.id })
        XCTAssertEqual(model.devices.computers([]).filter(\.sends).count, 2)
    }

    func testPairingCode() async throws {
        let code = try await AppModel.preview().devices.newPairingCode()
        XCTAssertTrue(code.pairURL.hasPrefix("hub://pair"))
        XCTAssertEqual(PairDeviceView.spaced("HG3NQ4YBCP"), "HG3N Q4YB CP")
    }

    func testOutboxRetryAndAbandon() async throws {
        let model = AppModel.preview()
        await SettingsDemo.seedOutbox(model.repository.stores.outbox)
        await model.settings.refreshLocal()
        XCTAssertEqual(model.settings.failedCount, 1)
        XCTAssertEqual(model.settings.pendingCount, 1)
        let failed = try XCTUnwrap(model.settings.outbox.first(where: \.isFailed))
        await model.settings.abandon(failed)
        XCTAssertEqual(model.settings.failedCount, 0)
        // The demo's empty body reaches the mock now: sent or refused, it no longer waits.
        await model.settings.flushOutbox()
        XCTAssertEqual(model.settings.pendingCount, 0)
        XCTAssertGreaterThan(model.settings.outbox.first?.attempts ?? 2, 1)
    }

    func testLockRearmsAfterFiveMinutes() async {
        DeviceSettingsStorage.defaults.set(true, forKey: DeviceSettingsStorage.appLockKey)
        defer { DeviceSettingsStorage.defaults.removeObject(forKey: DeviceSettingsStorage.appLockKey) }
        nonisolated(unsafe) var now = Date(timeIntervalSince1970: 0)
        nonisolated(unsafe) var answers = [false, true]
        let lock = AppLock(now: { now }, authenticator: { _ in answers.removeFirst() }, biometry: { .touchID })
        XCTAssertTrue(lock.isLocked)
        let refused = await lock.unlock()
        XCTAssertFalse(refused)
        XCTAssertTrue(lock.isLocked)
        let opened = await lock.unlock()
        XCTAssertTrue(opened)
        XCTAssertFalse(lock.isLocked)

        lock.didEnterBackground()
        now += AppLock.rearmDelay - 1
        lock.willEnterForeground()
        XCTAssertFalse(lock.isLocked, "back within 5 minutes: still open")

        lock.didEnterBackground()
        now += AppLock.rearmDelay
        lock.willEnterForeground()
        XCTAssertTrue(lock.isLocked, "back after 5 minutes: locked again")
    }

    func testLockWithoutPasscodeStandsOpenAndTurnsOff() async {
        DeviceSettingsStorage.defaults.set(true, forKey: DeviceSettingsStorage.appLockKey)
        defer { DeviceSettingsStorage.defaults.removeObject(forKey: DeviceSettingsStorage.appLockKey) }
        nonisolated(unsafe) var asked = 0
        let lock = AppLock(authenticator: { _ in asked += 1; return false }, biometry: { .unavailable })
        XCTAssertTrue(lock.isEnabled)
        XCTAssertFalse(lock.isLocked)
        let opened = await lock.unlock()
        XCTAssertTrue(opened)
        let off = await lock.setEnabled(false)
        XCTAssertTrue(off)
        XCTAssertFalse(lock.isEnabled)
        let on = await lock.setEnabled(true)
        XCTAssertFalse(on, "cannot be turned on without a passcode")
        XCTAssertEqual(asked, 0)
    }

    func testPreferenceChangeKeepsOtherFields() async {
        let model = AppModel.preview()
        await model.settings.refreshLocal()
        let muteSound: @Sendable (inout Preferences) -> Void = { $0.sound = false }
        try? await model.repository.stores.preferences.update(muteSound)
        model.settings.updatePreferences { $0.haptics = false }
        XCTAssertFalse(model.settings.preferences.haptics, "shown at once")
        for _ in 0..<50 where model.settings.preferences.sound { try? await Task.sleep(for: .milliseconds(20)) }
        let saved = await model.repository.stores.preferences.value
        XCTAssertFalse(saved.sound, "a change made elsewhere is kept")
        XCTAssertFalse(saved.haptics)
        XCTAssertFalse(model.settings.preferences.sound)
    }

    func testPushRegistrationAskedOnceAfterABurst() async {
        let sync = PushPreferencesSync()
        nonisolated(unsafe) var registrations = 0
        nonisolated(unsafe) var badges = 0
        sync.connect(register: { registrations += 1 }, updateBadge: { badges += 1 })
        var before = Preferences()
        var after = before
        after.notificationCategories[.prComment] = false
        sync.preferencesChanged(from: before, to: after)
        before = after
        // `.pro` is the default: the badge has to change to count.
        after.badge = .all
        sync.preferencesChanged(from: before, to: after)
        before = after
        after.sound = false
        sync.preferencesChanged(from: before, to: after)
        await sync.settle()
        XCTAssertEqual(registrations, 1)
        XCTAssertEqual(badges, 1)
        XCTAssertFalse(PushPreferencesSync.reachesServer(Preferences(), Preferences(sound: false)))
    }

    func testOutboxFailureWords() {
        func message(_ code: String, _ status: Int? = nil) -> String {
            let json = #"{"code": "\#(code)", "status": \#(status.map(String.init) ?? "null"), "at": 0}"#
            return (try? JSONDecoder().decode(Outbox.Failure.self, from: Data(json.utf8)))?.settingsMessage ?? ""
        }
        let unknown = message("something_new")
        XCTAssertFalse(unknown.isEmpty)
        XCTAssertNotEqual(message("invalid", 422), unknown)
        XCTAssertNotEqual(message("rate_limited", 429), unknown)
        XCTAssertNotEqual(message("forbidden", 403), unknown)
        XCTAssertNotEqual(message("weird", 503), unknown)
    }
}
