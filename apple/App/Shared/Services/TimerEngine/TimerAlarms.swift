import CryptoKit
import Foundation
import HubCore
import HubDesign
import SwiftUI
import UserNotifications

#if canImport(AlarmKit)
import AlarmKit
#endif

/// What rings for a timer while the app is not there to ring it (DESIGN §7.8): an AlarmKit alarm
/// when it is authorised (through silent mode and Focus, until stopped), else a time-sensitive
/// notification in the `timer.done` category, whose "Arrêter" and "+1 min" actions are declared
/// with the other categories (A18). Both are replaced whole each time, one change after the
/// other, under an alarm id derived from the timer's key.
@MainActor
final class TimerAlarms {
    static let notificationPrefix = "timer."
    static let category = "timer.done"
    /// The timer's key in a notification's `userInfo`.
    static let keyInfo = "timer"
    /// The alarm sound the notification plays once the app bundles it (A14); until then the
    /// system sound.
    static let soundFile = "timer-alarm.caf"

    struct Planned {
        let timer: KitchenTimer
        let at: Date
    }

    /// Called when the system's alarms change (one stopped on the Lock Screen, for instance).
    var onChange: (() -> Void)?

    private var queue: Task<Void, Never>?
    private var generation = 0
    /// Whether AlarmKit alarms may be scheduled for the board right now: unknown at launch (the
    /// app may have been ended while they were), false from a disarm until an arm completes.
    private var mayBeArmed = true
    private var updates: Task<Void, Never>?

    init() {
        #if canImport(AlarmKit)
        updates = Task { [weak self] in
            for await _ in AlarmManager.shared.alarmUpdates {
                guard let self else { return }
                self.onChange?()
            }
        }
        #endif
    }

    func requestAuthorization() async -> Bool {
        #if canImport(AlarmKit)
        let manager = AlarmManager.shared
        switch manager.authorizationState {
        case .authorized: return true
        case .denied: return false
        case .notDetermined: return (try? await manager.requestAuthorization()) == .authorized
        @unknown default: return false
        }
        #else
        return false
        #endif
    }

    /// Nothing is armed in a test: its alarms would ring later on the computer that ran it.
    func arm(_ planned: [Planned]) {
        guard !DeviceSettingsStorage.isThrowaway else { return }
        enqueue { [weak self] in
            await self?.clear()
            guard let self, !planned.isEmpty else { return false }
            #if canImport(AlarmKit)
            if AlarmManager.shared.authorizationState == .authorized {
                for item in planned { await self.scheduleAlarm(item) }
                return true
            }
            #endif
            await self.scheduleNotifications(planned)
            return false
        }
    }

    func disarm() {
        enqueue { [weak self] in
            await self?.clear()
            return false
        }
    }

    /// The ended timers whose AlarmKit alarm is gone (stopped by the person) and those whose
    /// alarm is ringing now, among `ended`. Empty unless the alarms are armed.
    func reconcile(ended: Set<String>) -> (stopped: Set<String>, alerting: Set<String>) {
        #if canImport(AlarmKit)
        guard mayBeArmed, !ended.isEmpty, AlarmManager.shared.authorizationState == .authorized,
              let current = try? AlarmManager.shared.alarms else { return ([], []) }
        let states = Dictionary(current.map { ($0.id, $0.state) }, uniquingKeysWith: { a, _ in a })
        var stopped: Set<String> = []
        var alerting: Set<String> = []
        for key in ended {
            switch states[Self.alarmID(for: key)] {
            case nil: stopped.insert(key)
            case .alerting?: alerting.insert(key)
            default: break
            }
        }
        return (stopped, alerting)
        #else
        return ([], [])
        #endif
    }

    /// A stable id per timer key, so a timer always maps to the same alarm.
    static func alarmID(for key: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(key.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return bytes.withUnsafeBufferPointer { NSUUID(uuidBytes: $0.baseAddress!) as UUID }
    }

    /// Runs `work` after every change asked before it; `work` says whether alarms are now armed.
    private func enqueue(_ work: @escaping @MainActor () async -> Bool) {
        let previous = queue
        generation &+= 1
        let mine = generation
        mayBeArmed = false
        queue = Task { [weak self] in
            await previous?.value
            let armed = await work()
            if let self, self.generation == mine { self.mayBeArmed = armed }
        }
    }

    private func clear() async {
        #if canImport(AlarmKit)
        let manager = AlarmManager.shared
        for alarm in (try? manager.alarms) ?? [] {
            try? manager.cancel(id: alarm.id)
        }
        #endif
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.notificationPrefix) }
        if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
    }

    #if canImport(AlarmKit)
    private func scheduleAlarm(_ item: Planned) async {
        let title = LocalizedStringResource(stringLiteral: TimersCopy.expiredToast(item.timer.label))
        let attributes = AlarmAttributes<KitchenAlarm>(
            presentation: AlarmPresentation(alert: .init(title: title)),
            metadata: KitchenAlarm(key: item.timer.key),
            tintColor: Color.hub.timerAlarm
        )
        let configuration = AlarmManager.AlarmConfiguration<KitchenAlarm>.alarm(schedule: .fixed(item.at), attributes: attributes)
        _ = try? await AlarmManager.shared.schedule(id: Self.alarmID(for: item.timer.key), configuration: configuration)
    }
    #endif

    private func scheduleNotifications(_ planned: [Planned]) async {
        let center = UNUserNotificationCenter.current()
        let sound: UNNotificationSound = Bundle.main.url(forResource: Self.soundFile, withExtension: nil) != nil
            ? UNNotificationSound(named: UNNotificationSoundName(Self.soundFile))
            : .default
        for item in planned {
            let content = UNMutableNotificationContent()
            content.title = TimersCopy.expiredToast(item.timer.label)
            content.body = item.timer.guide
            content.sound = sound
            content.interruptionLevel = .timeSensitive
            content.categoryIdentifier = Self.category
            content.threadIdentifier = "timers"
            content.userInfo = [Self.keyInfo: item.timer.key]
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, item.at.timeIntervalSinceNow), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: Self.notificationPrefix + item.timer.key, content: content, trigger: trigger))
        }
    }
}

#if canImport(AlarmKit)
/// What an alarm carries back: the key of its timer.
nonisolated struct KitchenAlarm: AlarmMetadata {
    var key: String
}
#endif
