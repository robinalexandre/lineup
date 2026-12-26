import HubCore
import HubDesign
import SwiftUI

/// "Notes de tes sessions de code" (hub-api.md §14.8): where the server's own notes from the
/// coding sessions stand, who writes them for each computer, and what to do when the sessions
/// do not reach the server. A section of a `List` or a `Form`; nothing on a hub without them.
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
                if notes.state == "on", showsProfessional(notes) {
                    Text(KnowledgeCopy.key("knowledge.session_notes.professional.hint"))
                        .font(.hub.meta)
                        .foregroundStyle(.secondary)
                }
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
        if showsProfessional(notes) {
            Toggle(KnowledgeCopy.key("knowledge.session_notes.professional"), isOn: professional(notes))
        }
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

    private func showsProfessional(_ notes: KBSessionNotes) -> Bool {
        notes.professional.include || notes.professional.leftOut > 0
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
            if await !store.chooseSessionNotes(choice) {
                toasts.show(ToastItem(KnowledgeCopy.key("knowledge.session_notes.save_failed"), symbol: "exclamationmark.triangle", duration: 4))
            }
        }
    }
}
