import HubCore
import HubDesign
import SwiftUI

/// "Reporter" from a swipe, S or VoiceOver: "Demain" and "Lundi prochain" at the top, each
/// applied at once, then the calendar and the time when the reminder has one (DESIGN §6.5).
/// The new moment rewrites `on`.
struct ReminderSnoozeSheet: View {
    let reminder: Reminder
    let onChoose: (LocalMoment) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var day: Date
    @State private var hasTime: Bool
    @State private var time: Date
    @ScaledMetric(relativeTo: .body) private var symbolWidth: CGFloat = 22
    private let text = ReminderText()

    init(reminder: Reminder, onChoose: @escaping (LocalMoment) -> Void) {
        self.reminder = reminder
        self.onChoose = onChoose
        let today = ReminderText().today
        let start = max(reminder.onMoment?.day ?? today, today.adding(days: 1))
        _day = State(initialValue: start.noon(in: .current))
        let time = reminder.onMoment?.time
        _hasTime = State(initialValue: time != nil)
        _time = State(initialValue: (start.instant(at: time ?? LocalTime(hour: 9, minute: 0), in: .current)))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    quickChoice("reminders.action.snooze.tomorrow", symbol: "sunrise", target: text.tomorrow(keeping: reminder))
                    quickChoice(
                        "reminders.action.snooze.next_monday", symbol: "calendar.badge.clock",
                        target: text.nextMonday(keeping: reminder))
                }
                Section(RemindersCopy.string("reminders.snooze.other")) {
                    DatePicker(
                        RemindersCopy.string("reminders.snooze.day"), selection: $day,
                        in: text.today.noon(in: .current)..., displayedComponents: .date
                    )
                    .datePickerStyle(.graphical)
                    .environment(\.locale, .hub)
                    #if os(macOS)
                    // The section header names it; the Mac's calendar is small, so it is centred.
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .center)
                    #endif
                }
                Section {
                    Toggle(
                        RemindersCopy.string("reminders.form.time"),
                        isOn: $hasTime.animation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion)))
                    if hasTime {
                        DatePicker(RemindersCopy.string("reminders.form.time"), selection: $time, displayedComponents: .hourAndMinute)
                            .environment(\.locale, .hub)
                    }
                } footer: {
                    Text(verbatim: summary)
                        .contentTransition(.numericText())
                }
            }
            .formStyle(.grouped)
            .modifier(SheetTitle(RemindersCopy.string("reminders.action.snooze")))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label(CommonCopy.cancel, systemImage: "xmark") }
                        .modifier(SheetButtonLabel())
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { onChoose(target) } label: {
                        Label(RemindersCopy.string("reminders.snooze.confirm"), systemImage: "checkmark")
                    }
                    .modifier(SheetButtonLabel())
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .presentationDetents([.large])
        #if os(macOS)
        .frame(minWidth: 380, idealWidth: 420, minHeight: 440, idealHeight: 480)
        #endif
    }

    private func quickChoice(_ key: String.LocalizationValue, symbol: String, target: LocalMoment) -> some View {
        Button { onChoose(target) } label: {
            LabeledContent {
                Text(verbatim: target.time.map { "\(text.longDay(target.day)) \(text.time($0))" } ?? text.longDay(target.day))
                    .foregroundStyle(Color.hub.rowSecondary)
            } label: {
                // A fixed symbol width, so both titles share one leading edge.
                Label {
                    Text(RemindersCopy.string(key))
                } icon: {
                    Image(systemName: symbol).frame(width: symbolWidth)
                }
                .foregroundStyle(Color.hub.tint)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hubTouchTarget(width: false)
    }

    private var target: LocalMoment {
        LocalMoment(day: LocalDay(day, in: .current), time: hasTime ? LocalTime(time, in: .current) : nil)
    }

    private var summary: String {
        RemindersCopy.string("reminders.snooze.preview \(text.moment(target))")
    }
}
