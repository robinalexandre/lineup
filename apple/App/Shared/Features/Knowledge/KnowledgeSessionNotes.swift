import HubCore
import HubDesign
import SwiftUI

/// "Notes de tes sessions de code" (hub-api.md §14.8): where the server's own notes from the
/// coding sessions stand, who writes them for each computer, and what to do when the sessions
/// do not reach the server; then the limits and a run asked for now, on a hub that has them.
/// Sections of a `List` or a `Form`; nothing on a hub without them.
struct KnowledgeSessionNotes: View {
    @Environment(KnowledgeStore.self) private var store
    @Environment(ToastCenter.self) private var toasts

    private static let kit = URL(string: "https://github.com/robinalexandre/claude-code-kit/tree/main/skills/kb#readme")
    private static let reach = URL(string: "https://lineup-agent.tech/docs/knowledge/#when-the-sessions-stay-on-the-computer")

    var body: some View {
        if let notes = store.sessionNotes {
            Section {
                switch notes.state {
                case "on": standing(notes)
                case "no_sessions": recommendation("knowledge.session_notes.no_sessions")
                case "not_ready": recommendation("knowledge.session_notes.not_ready")
                default: caption(KnowledgeCopy.key("knowledge.session_notes.off"))
                }
            } header: {
                Text(KnowledgeCopy.key("knowledge.session_notes.title"))
                    .hubSectionHeaderStyle()
            } footer: {
                if notes.state == "on" {
                    footer(notes.professional.include ? "knowledge.session_notes.professional.on" : "knowledge.session_notes.professional.hint")
                }
            }
            if notes.state == "on" {
                if let limits = notes.limits { limitsSection(limits) }
                if let running = notes.running { runSection(running) }
            }
        }
    }

    @ViewBuilder
    private func standing(_ notes: KBSessionNotes) -> some View {
        caption(KnowledgeCopy.string("knowledge.session_notes.on \(notes.at)"))
        if let day = KnowledgeCopy.longDate(notes.lastDay) {
            caption(KnowledgeCopy.string("knowledge.session_notes.last_day \(day)"))
        } else {
            caption(KnowledgeCopy.key("knowledge.session_notes.not_yet"))
        }
        if !notes.days.isEmpty {
            caption(KnowledgeCopy.string("knowledge.session_notes.written \(notes.created) \(notes.completed)"))
        }
        if let error = notes.error {
            Label(KnowledgeCopy.string("knowledge.session_notes.failed \(error)"), systemImage: "exclamationmark.triangle")
                .font(.hub.footnote)
        }
        ForEach(notes.computers) { computer in
            Picker(computer.machine, selection: writer(of: computer)) {
                Text(auto(computer)).tag("auto")
                Text(KnowledgeCopy.key("knowledge.session_notes.server")).tag("server")
                Text(KnowledgeCopy.key("knowledge.session_notes.computer")).tag("computer")
            }
            .pickerStyle(.menu)
        }
        Toggle(KnowledgeCopy.key("knowledge.session_notes.professional"), isOn: professional(notes))
        if !notes.professional.include, notes.professional.leftOut > 0 {
            caption(KnowledgeCopy.string("knowledge.session_notes.left_out \(notes.professional.leftOut)"))
        }
    }

    private func limitsSection(_ limits: KBSessionNotes.Limits) -> some View {
        Section {
            if let at = limits.at {
                DatePicker(KnowledgeCopy.key("knowledge.session_notes.hour"), selection: hour(at), displayedComponents: .hourAndMinute)
            }
            if let days = limits.daysBack {
                stepper("knowledge.session_notes.days_back", days, moved: store.movedLimits.daysBack) { move(.init(daysBack: $0)) }
            }
            if let calls = limits.calls {
                stepper("knowledge.session_notes.calls", calls, moved: store.movedLimits.calls) { move(.init(calls: $0)) }
            }
            if limits.isChanged {
                Button(KnowledgeCopy.key("knowledge.session_notes.reset")) {
                    Task { if await !store.resetLimits() { sayNotSaved() } }
                }
                .tint(Color.hub.tint)
            }
        } header: {
            Text(KnowledgeCopy.key("knowledge.session_notes.limits"))
                .hubSectionHeaderStyle()
        } footer: {
            if limits.calls != nil { footer("knowledge.session_notes.calls.hint") }
        }
    }

    private func runSection(_ running: Bool) -> some View {
        Section {
            Button {
                Task {
                    if await !store.runSessionNotes() {
                        say("knowledge.session_notes.run.failed", symbol: "exclamationmark.triangle")
                    }
                }
            } label: {
                HStack {
                    Text(KnowledgeCopy.key(running ? "knowledge.session_notes.running" : "knowledge.session_notes.run"))
                    Spacer()
                    if running { ProgressView().controlSize(.small) }
                }
            }
            .tint(Color.hub.tint)
            .disabled(running)
            .task(id: running) { await store.followSessionNotes() }
            .onChange(of: running) { _, now in
                if !now, store.sessionNotes?.error == nil { say("knowledge.session_notes.finished", symbol: "checkmark.circle") }
            }
        } footer: {
            footer(running ? "knowledge.session_notes.running.hint" : "knowledge.session_notes.run.hint")
        }
    }

    private func stepper(
        _ key: String, _ limit: KBSessionNotes.Limit<Int>, moved: Int?, set: @escaping @MainActor @Sendable (Int) -> Void
    ) -> some View {
        let value = moved ?? limit.value
        return Stepper(value: Binding(get: { value }, set: set), in: limit.min...max(limit.min, limit.max)) {
            LabeledContent(KnowledgeCopy.key(key), value: value.formatted())
        }
    }

    private func footer(_ key: String) -> some View {
        Text(KnowledgeCopy.key(key))
            .font(.hub.meta)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func recommendation(_ key: String) -> some View {
        caption(KnowledgeCopy.key(key))
        if let kit = Self.kit {
            Link(KnowledgeCopy.key("knowledge.session_notes.how_local"), destination: kit)
        }
        if let reach = Self.reach {
            Link(KnowledgeCopy.key("knowledge.session_notes.how_reach"), destination: reach)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.hub.footnote)
            .foregroundStyle(.secondary)
    }

    /// Automatic, with who it comes to when that is the choice made.
    private func auto(_ computer: KBSessionNotes.Computer) -> String {
        guard computer.choice == "auto" else { return KnowledgeCopy.key("knowledge.session_notes.auto") }
        return KnowledgeCopy.key("knowledge.session_notes.auto.\(computer.writer == "computer" ? "computer" : "server")")
    }

    /// The server's hour on this device's clock face: `05:00` there reads 05:00 here.
    private func hour(_ limit: KBSessionNotes.Limit<String>) -> Binding<Date> {
        Binding {
            let time = LocalTime(store.movedLimits.at ?? limit.value) ?? .midnight
            return LocalDay(year: 2026, month: 1, day: 1).instant(at: time, in: .current)
        } set: { date in
            move(.init(at: LocalTime(date, in: .current).description))
        }
    }

    private func move(_ change: KBSessionNotesChoice.LimitValues) {
        store.moveLimits(change) { sayNotSaved() }
    }

    private func writer(of computer: KBSessionNotes.Computer) -> Binding<String> {
        Binding {
            computer.choice
        } set: { choice in
            choose(KBSessionNotesChoice(computers: [computer.machine: choice]))
        }
    }

    private func professional(_ notes: KBSessionNotes) -> Binding<Bool> {
        Binding {
            notes.professional.include
        } set: { include in
            choose(KBSessionNotesChoice(professional: include))
        }
    }

    private func choose(_ choice: KBSessionNotesChoice) {
        Task {
            if await !store.chooseSessionNotes(choice) { sayNotSaved() }
        }
    }

    private func sayNotSaved() {
        say("knowledge.session_notes.save_failed", symbol: "exclamationmark.triangle")
    }

    private func say(_ key: String, symbol: String) {
        toasts.show(ToastItem(KnowledgeCopy.key(key), symbol: symbol, duration: 4))
    }
}
