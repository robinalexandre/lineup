import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Relances: whether the assistant follows up the emails at all and how long she waits by default, then
/// every follow-up with where it stands; an open one's day moves, and any open one is dropped.
/// Names and subjects come from the emails: plain text only.
struct FollowUpsSettings: View {
    @Environment(AppModel.self) private var model
    @State private var settings: FollowUpSettings?
    @State private var followUps: [FollowUp] = []
    @State private var loaded = false
    @State private var error: APIError?
    @State private var moving: FollowUp?
    @State private var dropping: FollowUp?

    var body: some View {
        Form {
            if let error {
                Section {
                    AssistantErrorRow(error: error, off: SettingsCopy.string("settings.followups.off")) {
                        self.error = nil
                        Task { await load() }
                    }
                }
            }
            if !loaded && error == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
            if let settings {
                settingsSection(settings)
            }
            if loaded && settings != nil {
                let open = followUps.filter { !$0.status.isClosed }
                let closed = followUps.filter(\.status.isClosed)
                Section {
                    if open.isEmpty {
                        Text(SettingsCopy.string("settings.followups.empty"))
                            .font(.hub.rowContext)
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                    ForEach(open) { row($0) }
                } header: {
                    Text(SettingsCopy.string("settings.followups.open"))
                }
                if !closed.isEmpty {
                    Section {
                        ForEach(closed) { row($0) }
                    } header: {
                        Text(SettingsCopy.string("settings.followups.closed"))
                    } footer: {
                        SettingsFooter(SettingsCopy.string("settings.followups.closed.footer"))
                    }
                }
            }
        }
        .settingsForm()
        .navigationTitle(SettingsCopy.string("settings.followups.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $moving) { item in
            NavigationStack {
                FollowUpDayEditor(followUp: item) { change in Task { await move(item, change) } }
            }
            #if os(macOS)
            .frame(minWidth: 420, minHeight: 360)
            #endif
        }
        .confirmationDialog(
            SettingsCopy.string("settings.followups.drop.title \(dropping?.who ?? "")"), isPresented: isDropping,
            titleVisibility: .visible, presenting: dropping
        ) { item in
            Button(SettingsCopy.string("settings.followups.drop"), role: .destructive) {
                Task { await drop(item) }
            }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: { _ in
            Text(SettingsCopy.string("settings.followups.drop.message"))
        }
    }

    private func settingsSection(_ settings: FollowUpSettings) -> some View {
        Section {
            Toggle(isOn: Binding(get: { settings.enabled }, set: { on in Task { await update(FollowUpSettingsUpdate(enabled: on)) } })) {
                Label(SettingsCopy.string("settings.followups.enabled"), systemImage: "arrowshape.turn.up.left.fill")
            }
            .tint(Color.hub.tint)
            Stepper(
                value: Binding(
                    get: { settings.defaultDays },
                    set: { days in Task { await update(FollowUpSettingsUpdate(defaultDays: days)) } }),
                in: FollowUpSettings.days
            ) {
                LabeledContent(
                    SettingsCopy.string("settings.followups.default_days"),
                    value: SettingsCopy.string("settings.followups.days \(settings.defaultDays)"))
            }
        } footer: {
            SettingsFooter(
                settings.enabled
                    ? SettingsCopy.string("settings.followups.footer") : SettingsCopy.string("settings.followups.footer.off"))
        }
    }

    private func row(_ item: FollowUp) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(item.who)
                    .font(.hub.rowTitle)
                Text(item.subject)
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
                Text(Self.status(item))
                    .font(.footnote)
                    .foregroundStyle(item.status == .asked ? Color.hub.statusPendingText : .secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !item.status.isClosed {
                Menu {
                    Button(SettingsCopy.string("settings.followups.move"), systemImage: "calendar") { moving = item }
                    Button(SettingsCopy.string("settings.followups.drop"), systemImage: "xmark", role: .destructive) { dropping = item }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .accessibilityLabel(SettingsCopy.string("settings.assistant.actions \(item.who)"))
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// Where it stands, in plain French, with the day the user is asked.
    static func status(_ item: FollowUp) -> String {
        let day = item.due.map { Formatters.shortDay($0, withMonth: true) } ?? ""
        switch item.status {
        case .waitingSend: return SettingsCopy.string("settings.followups.status.waiting_send \(item.days)")
        case .waitingReply: return SettingsCopy.string("settings.followups.status.waiting_reply \(day)")
        case .asked: return SettingsCopy.string("settings.followups.status.asked")
        case .answered: return SettingsCopy.string("settings.followups.status.answered")
        case .drafted: return SettingsCopy.string("settings.followups.status.drafted")
        case .dropped: return SettingsCopy.string("settings.followups.status.dropped")
        case .unknown: return SettingsCopy.string("settings.followups.status.unknown")
        }
    }

    private var isDropping: Binding<Bool> {
        Binding { dropping != nil } set: { if !$0 { dropping = nil } }
    }

    // MARK: Hub

    private var client: any HubClientProtocol { model.repository.client }

    private func load() async {
        do throws(APIError) {
            settings = try await client.send(Routes.FollowUps.settings())
            followUps = try await client.send(Routes.FollowUps.list()).followups
            error = nil
        } catch {
            self.error = error
        }
        loaded = true
    }

    /// The switch and the stepper answer at once; a refusal puts them back with its toast.
    private func update(_ update: FollowUpSettingsUpdate) async {
        guard let before = settings else { return }
        await model.repository.mutate(
            SettingsCopy.string("settings.followups.title"), Routes.FollowUps.updateSettings(update), queues: false,
            apply: { settings = before.applying(update) }, rollback: { settings = before }, settle: { settings = $0 })
    }

    /// A new day shows on the row at once; a refusal puts the old one back with its toast.
    private func move(_ item: FollowUp, _ change: FollowUpChange) async {
        func put(_ next: FollowUp) {
            if let index = followUps.firstIndex(where: { $0.id == item.id }) { followUps[index] = next }
        }
        await model.repository.mutate(
            item.who, Routes.FollowUps.change(item.id, change), queues: false,
            apply: { put(item.applying(change)) }, rollback: { put(item) }, settle: { put($0.followup) })
    }

    /// Dropping is confirmed: it waits for the hub's answer.
    private func drop(_ item: FollowUp) async {
        do throws(APIError) {
            let answer = try await client.send(Routes.FollowUps.change(item.id, .drop)).followup
            if let index = followUps.firstIndex(where: { $0.id == item.id }) { followUps[index] = answer }
        } catch {
            withAnimation { self.error = error }
        }
    }
}

/// Moves the day the assistant asks: a day once the email is sent, else the days she waits after it.
/// Enregistrer closes at once; the row shows the new day and takes it back if the hub refuses.
struct FollowUpDayEditor: View {
    let followUp: FollowUp
    let save: (FollowUpChange) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var day: Date
    @State private var days: Int

    init(followUp: FollowUp, save: @escaping (FollowUpChange) -> Void) {
        self.followUp = followUp
        self.save = save
        let today = HubClock.today(in: .current)
        _day = State(initialValue: (followUp.due ?? today).start(in: .current) ?? HubClock.now)
        _days = State(initialValue: followUp.days)
    }

    private var isSent: Bool { followUp.sentAt != nil }

    var body: some View {
        Form {
            Section {
                Text(followUp.who)
                    .font(.hub.rowTitle)
                Text(followUp.subject)
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            Section {
                if isSent {
                    DatePicker(
                        SettingsCopy.string("settings.followups.move.day"), selection: $day,
                        in: (HubClock.today(in: .current).start(in: .current) ?? HubClock.now)..., displayedComponents: .date)
                } else {
                    Stepper(value: $days, in: FollowUpSettings.days) {
                        LabeledContent(
                            SettingsCopy.string("settings.followups.move.wait"), value: SettingsCopy.string("settings.followups.days \(days)"))
                    }
                }
            } footer: {
                SettingsFooter(
                    isSent ? SettingsCopy.string("settings.followups.move.footer") : SettingsCopy.string("settings.followups.move.footer.unsent"))
            }
        }
        .settingsForm()
        .navigationTitle(SettingsCopy.string("settings.followups.move"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CommonCopy.cancel) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(CommonCopy.save) {
                    save(isSent ? .due(LocalDay(day, in: .current)) : .days(days))
                    dismiss()
                }
            }
        }
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .followUps) }
        .previewEnvironment()
}
