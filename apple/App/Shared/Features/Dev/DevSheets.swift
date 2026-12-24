import HubAPI
import HubCore
import HubDesign
import SwiftUI

// The sheets of DESIGN §6.3: Acquitter, Mettre de côté. Each sits in the shell's
// NavigationStack, "Annuler" leading and its own confirm trailing (§3.2, §19.2).

/// "Acquitter avec une date, une note ou un rappel…" on a PR, "Acquitter avec une note…" on a
/// pipeline run.
struct AckSheet: View {
    enum Subject: Hashable {
        case pullRequest(String)
        case run(String)
    }

    let subject: Subject
    /// "Reporter": the sheet opens on the date.
    private let asksDate: Bool

    @Environment(DevStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var hasUntil = false
    @State private var until = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
    @State private var note = ""
    @State private var remind = false
    @State private var remindAt = AckSheet.tomorrowMorning
    @State private var confirmsDiscard = false
    @State private var isClosing = false
    @FocusState private var noteFocused: Bool

    private static let noteLimit = 200

    init(subject: Subject, asksDate: Bool = false) {
        self.subject = subject
        self.asksDate = asksDate
        _hasUntil = State(initialValue: asksDate)
    }

    var body: some View {
        Form {
            Section {
                subjectRow
            }
            if case .pullRequest = subject {
                Section {
                    Toggle(DevCopy.string("dev.ack.has_until"), isOn: $hasUntil.animation(HubMotion.spring))
                    if hasUntil {
                        DatePicker(
                            DevCopy.string("dev.ack.until_label"), selection: $until, in: Self.tomorrow...,
                            displayedComponents: .date)
                    }
                } footer: {
                    Text(hasUntil ? DevCopy.string("dev.ack.until_footer") : DevCopy.string("dev.ack.open_footer"))
                }
            }
            Section {
                TextField(DevCopy.string("dev.ack.note"), text: $note, prompt: Text(DevCopy.string("dev.ack.note_placeholder")), axis: .vertical)
                    .lineLimit(2...5)
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .focused($noteFocused)
                    .onChange(of: note) { _, new in
                        if new.count > Self.noteLimit { note = String(new.prefix(Self.noteLimit)) }
                    }
            } header: {
                Text(DevCopy.string("dev.ack.note"))
            } footer: {
                if note.count > Self.noteLimit - 40 {
                    Text(DevCopy.string("dev.form.left \(Self.noteLimit - note.count)")).monospacedDigit()
                }
            }
            if case .pullRequest(let id) = subject {
                Section {
                    Toggle(DevCopy.string("dev.ack.remind"), isOn: $remind.animation(HubMotion.spring))
                    if remind {
                        DatePicker(DevCopy.string("dev.ack.remind_at"), selection: $remindAt, in: Date.now...)
                    }
                } footer: {
                    if remind, let pr = store.pullRequest(id) {
                        Text(DevCopy.string("dev.ack.remind_footer \(pr.repo)"))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(DevCopy.string("dev.ack.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CommonCopy.cancel, systemImage: "xmark") { cancel() }
                    .devSheetButton()
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(DevCopy.string("dev.action.ack"), systemImage: "checkmark") { save() }
                    .devProminent()
                    .devSheetButton()
            }
        }
        .interactiveDismissDisabled(isDirty && !isClosing)
        .confirmationDialog(CommonCopy.discardTitle, isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button(CommonCopy.discardConfirm, role: .destructive) { close() }
            Button(CommonCopy.discardKeep, role: .cancel) {}
        }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(minWidth: DevMetrics.sheetWidth, minHeight: DevMetrics.sheetHeight)
        #endif
    }

    /// Lifts the guard against closing an edited sheet first: on the Mac it also held the
    /// sheet open after "Acquitter".
    private func close() {
        isClosing = true
        Task { @MainActor in dismiss() }
    }

    @ViewBuilder private var subjectRow: some View {
        switch subject {
        case .pullRequest(let id):
            if let pr = store.pullRequest(id) {
                PullRequestRow(pr: pr)
            }
        case .run(let id):
            if let run = store.run(id) {
                RunRow(run: run)
            }
        }
    }

    private var isDirty: Bool { hasUntil != asksDate || remind || !note.isEmpty }

    private func cancel() {
        if isDirty { confirmsDiscard = true } else { close() }
    }

    private func save() {
        let actions = DevActions(store: store, toasts: toasts, router: router, openURL: openURL)
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        switch subject {
        case .pullRequest(let id):
            let ref = store.pullRequest(id)?.ref ?? id
            let day = hasUntil ? LocalDay(until, in: .current) : nil
            let moment = remind ? Self.moment(remindAt) : nil
            actions.undoable(DevCopy.string("dev.toast.acked \(ref)"), symbol: "eye.slash.fill") {
                store.acknowledge(pr: id, until: day, note: text.isEmpty ? nil : text, remindOn: moment)
            }
        case .run(let id):
            let title = store.run(id)?.runTitle ?? id
            actions.undoable(DevCopy.string("dev.toast.run_acked \(title)"), symbol: "eye.slash.fill") {
                store.acknowledge(run: id, note: text.isEmpty ? nil : text)
            }
        }
        close()
    }

    private static var tomorrow: Date {
        Calendar.current.startOfDay(for: Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now)
    }

    private static var tomorrowMorning: Date {
        Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    private static func moment(_ date: Date) -> LocalMoment {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return LocalMoment(day: LocalDay(date, in: .current), time: LocalTime(hour: parts.hour ?? 9, minute: parts.minute ?? 0))
    }
}

/// "Mettre de côté…": one optional field, "Pourquoi ?".
struct ParkSheet: View {
    let id: String

    @Environment(DevStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var why = ""
    @State private var confirmsDiscard = false
    @State private var isClosing = false
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            if let pr = store.pullRequest(id) {
                Section { PullRequestRow(pr: pr) }
            }
            Section {
                TextField(DevCopy.string("dev.park.why"), text: $why, prompt: Text(DevCopy.string("dev.park.placeholder")), axis: .vertical)
                    .lineLimit(2...5)
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .focused($focused)
                    .onChange(of: why) { _, new in
                        if new.count > 200 { why = String(new.prefix(200)) }
                    }
            } header: {
                Text(DevCopy.string("dev.park.why"))
            } footer: {
                Text(DevCopy.string("dev.park.footer"))
            }
        }
        .formStyle(.grouped)
        .navigationTitle(DevCopy.string("dev.park.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CommonCopy.cancel, systemImage: "xmark") {
                    if why.isEmpty { dismiss() } else { confirmsDiscard = true }
                }
                .devSheetButton()
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(DevCopy.string("dev.action.park"), systemImage: "checkmark") { save() }
                    .devProminent()
                    .devSheetButton()
            }
        }
        .interactiveDismissDisabled(!why.isEmpty && !isClosing)
        .confirmationDialog(CommonCopy.discardTitle, isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button(CommonCopy.discardConfirm, role: .destructive) { close() }
            Button(CommonCopy.discardKeep, role: .cancel) {}
        }
        .onAppear { focused = true }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(minWidth: DevMetrics.sheetWidth, minHeight: DevMetrics.shortSheetHeight)
        #endif
    }

    private func save() {
        let text = why.trimmingCharacters(in: .whitespacesAndNewlines)
        let ref = store.pullRequest(id)?.ref ?? id
        DevActions(store: store, toasts: toasts, router: router, openURL: openURL)
            .undoable(DevCopy.string("dev.toast.parked \(ref)"), symbol: "moon.fill") {
                store.park(pr: id, why: text.isEmpty ? nil : text)
            }
        close()
    }

    /// See `AckSheet.close()`.
    private func close() {
        isClosing = true
        Task { @MainActor in dismiss() }
    }
}
