import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Which computer a note is for and whether it runs there by itself, now or at a later time
/// (API §6.2 "Signed by the hub"): the choices of "Nouveau handoff" and of "Lancer sur un
/// ordinateur".
struct HandoffLaunchChoice: Equatable {
    enum When: Hashable, CaseIterable {
        case never, now, later
    }

    /// The computers a note can name, as their handoff notes do.
    static let computers = ["mac", "windows"]

    /// Nil: no computer, a note anyone picks up.
    var computer: String?
    var when = When.never
    var at: Date
    var scope = HandoffScope.read

    init(computer: String? = nil, when: When = .never, at: Date = HandoffLaunchChoice.nextHour(), scope: HandoffScope = .read) {
        self.computer = computer
        self.when = when
        self.at = at
        self.scope = scope
    }

    /// The note as it stands: its computer, its run, its scope.
    init(_ handoff: Handoff) {
        let later = handoff.run.flatMap { $0 == "now" ? nil : LocalMoment($0)?.date(in: .current) }
        self.init(
            computer: handoff.for.map { $0.lowercased() }.flatMap { Self.computers.contains($0) ? $0 : nil } ?? "mac",
            when: handoff.run == nil ? .never : (handoff.run == "now" ? .now : .later),
            at: later ?? Self.nextHour(),
            scope: Self.scopes.contains(handoff.scope ?? .read) ? (handoff.scope ?? .read) : .read)
    }

    /// `review` posts on a pull request this form does not ask for: "Confier à Claude" offers it.
    static let scopes: [HandoffScope] = [.read, .edit, .push, .ops]

    var runs: Bool { computer != nil && when != .never }

    /// `now`, `YYYY-MM-DD HH:MM`, or nil when it does not run by itself.
    var run: String? {
        guard computer != nil else { return nil }
        switch when {
        case .never: return nil
        case .now: return "now"
        case .later: return HandoffLaunch.run(at: at)
        }
    }

    /// A later run is a time still to come.
    func isValid(now: Date) -> Bool { when != .later || computer == nil || at > now }

    var launch: HandoffLaunch {
        HandoffLaunch(for: computer, run: run, scope: computer == nil ? nil : scope)
    }

    static func nextHour(after date: Date = HubClock.now) -> Date {
        let calendar = Calendar.current
        let hour = calendar.dateInterval(of: .hour, for: date)?.start ?? date
        return calendar.date(byAdding: .hour, value: 1, to: hour) ?? date.addingTimeInterval(3600)
    }
}

/// The rows of those choices, for a grouped form: the computer, then when it runs and what it
/// may do once a computer is chosen.
struct HandoffLaunchFields: View {
    @Binding var choice: HandoffLaunchChoice
    /// "Aucun" is offered: a new note may name no computer.
    var allowsNone = true

    var body: some View {
        Section {
            Picker(selection: $choice.computer) {
                if allowsNone {
                    Text(HandoffsCopy.string("handoffs.launch.computer.none")).tag(String?.none)
                }
                ForEach(HandoffLaunchChoice.computers, id: \.self) { name in
                    Text(Self.title(of: name)).tag(String?.some(name))
                }
            } label: {
                Label(HandoffsCopy.string("handoffs.launch.computer"), systemImage: "laptopcomputer")
            }
            if choice.computer != nil {
                Picker(selection: $choice.when) {
                    Text(HandoffsCopy.string("handoffs.launch.when.never")).tag(HandoffLaunchChoice.When.never)
                    Text(HandoffsCopy.string("handoffs.launch.when.now")).tag(HandoffLaunchChoice.When.now)
                    Text(HandoffsCopy.string("handoffs.launch.when.later")).tag(HandoffLaunchChoice.When.later)
                } label: {
                    Label(HandoffsCopy.string("handoffs.launch.when"), systemImage: "play.circle")
                }
                .pickerStyle(.segmented)
                if choice.when == .later {
                    DatePicker(selection: $choice.at, in: HubClock.now..., displayedComponents: [.date, .hourAndMinute]) {
                        Label(HandoffsCopy.string("handoffs.launch.at"), systemImage: "calendar.badge.clock")
                    }
                    if !choice.isValid(now: HubClock.now) {
                        FieldError(HandoffsCopy.string("handoffs.launch.error.past"))
                    }
                }
                Picker(selection: $choice.scope) {
                    ForEach(HandoffLaunchChoice.scopes, id: \.self) { scope in
                        Text(Self.title(of: scope)).tag(scope)
                    }
                } label: {
                    Label(HandoffsCopy.string("handoffs.launch.scope"), systemImage: "lock.open")
                }
                if let task = DelegateTask(scope: choice.scope) {
                    Text(DelegateTaskCopy.detail(task, pushesToPullRequest: false))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
            }
        } header: {
            Text(HandoffsCopy.string("handoffs.launch.section"))
        } footer: {
            Label(footnote, systemImage: choice.runs ? "signature" : "lock.shield")
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
        }
        .animation(.default, value: choice.computer)
        .animation(.default, value: choice.when)
    }

    private var footnote: String {
        if choice.runs { return HandoffsCopy.string("handoffs.launch.footnote.run") }
        if choice.computer != nil { return HandoffsCopy.string("handoffs.launch.footnote.for") }
        return HandoffsCopy.string("handoffs.form.footnote")
    }

    static func title(of computer: String) -> String {
        switch computer {
        case "mac": HandoffsCopy.string("handoffs.launch.computer.mac")
        case "windows": HandoffsCopy.string("handoffs.launch.computer.pc")
        default: computer
        }
    }

    static func title(of scope: HandoffScope) -> String {
        switch scope {
        case .read: HandoffsCopy.string("handoffs.launch.scope.read")
        case .edit: HandoffsCopy.string("handoffs.launch.scope.edit")
        case .push: HandoffsCopy.string("handoffs.launch.scope.push")
        case .ops: HandoffsCopy.string("handoffs.launch.scope.ops")
        case .review, .unknown: HandoffsCopy.scope(scope)
        }
    }
}

/// "Lancer sur un ordinateur" on an open note (DESIGN §6.6): its computer, and whether it runs
/// there by itself now or later, signed by the hub; or no longer, while its run has not started.
struct HandoffLaunchSheet: View {
    let id: String

    @Environment(HandoffsStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var choice: HandoffLaunchChoice?
    @State private var initial: HandoffLaunchChoice?
    @State private var error: APIError?
    @State private var isSaving = false

    var body: some View {
        Form {
            if let error {
                Section { SourceBanner.error(NoteErrors.errorCase(error, dataFrom: store.state.fetchedAt)) }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if let handoff = store.handoff(id) {
                Section {
                    Text(handoff.title).font(.hub.cardTitle)
                }
                if let binding = Binding($choice) {
                    HandoffLaunchFields(choice: binding, allowsNone: false)
                }
            }
        }
        .formStyle(.grouped)
        .tint(Color.hub.tint)
        .navigationTitle(HandoffsCopy.string("handoffs.launch.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(action: close) {
                    Label(CommonCopy.cancel, systemImage: "xmark")
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(action: save) {
                    Label(CommonCopy.save, systemImage: "checkmark")
                }
                .disabled(!canSave && !isSaving)
                .showsProgress(isSaving, expecting: .quick)
            }
        }
        .onAppear {
            guard choice == nil, let handoff = store.handoff(id) else { return }
            choice = HandoffLaunchChoice(handoff)
            initial = choice
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #else
        .frame(minWidth: 420, idealWidth: 480, minHeight: 360)
        #endif
    }

    private var canSave: Bool {
        guard let choice, !isSaving, !store.isReadOnly, store.handoff(id)?.launchable == true else { return false }
        return choice != initial && choice.isValid(now: HubClock.now)
    }

    private func close() {
        dismiss()
        router.sheet = nil
    }

    private func save() {
        guard let choice, canSave else { return }
        isSaving = true
        error = nil
        Task {
            defer { isSaving = false }
            do throws(APIError) {
                let handoff = try await store.launch(id, choice.launch)
                toasts.show(ToastItem(
                    HandoffsCopy.launched(handoff), symbol: choice.runs ? "play.circle" : "laptopcomputer",
                    symbolColor: .hub.statusOk, duration: 3))
                close()
            } catch {
                self.error = error
            }
        }
    }
}

extension HandoffsCopy {
    /// The toast once a note's computer or run is saved.
    static func launched(_ handoff: Handoff) -> String {
        let computer = HandoffLaunchFields.title(of: handoff.for ?? "")
        switch handoff.run {
        case nil: return string("handoffs.toast.launch_saved \(computer)")
        case "now"?: return string("handoffs.toast.launched_now \(computer)")
        case let run?:
            let when = NoteDates.moment(run) ?? run
            return string("handoffs.toast.launched_later \(computer) \(when)")
        }
    }
}
