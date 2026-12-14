import HubCore
import HubDesign
import SwiftUI

/// A session's title, its "done means" line and its Markdown note (hub-api.md §8.3, feature
/// `sessions_manage`). The title is sent to Claude Code on the computer; the note stays on the hub.
struct SessionDetailsSheet: View {
    let session: SessionSummary

    @Environment(\.dismiss) private var dismiss
    @Environment(SessionsStore.self) private var store
    @Environment(SessionManageStore.self) private var manage

    @State private var title: String
    @State private var done: String
    @State private var note = ""
    @State private var noteLoaded: Bool

    init(session: SessionSummary) {
        self.session = session
        _title = State(initialValue: session.displayTitle ?? "")
        _done = State(initialValue: session.doneMeans ?? "")
        _noteLoaded = State(initialValue: session.hasNote != true)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(SessionsCopy.string("sessions.manage.sheet.name.hint"), text: $title)
                } header: {
                    Text(SessionsCopy.string("sessions.manage.sheet.name"))
                } footer: {
                    Text(SessionsCopy.string("sessions.manage.sheet.name.help"))
                }
                Section {
                    TextField(SessionsCopy.string("sessions.manage.sheet.done.hint"), text: $done)
                } header: {
                    Text(SessionsCopy.string("sessions.manage.sheet.done"))
                } footer: {
                    Text(SessionsCopy.string("sessions.manage.sheet.done.help"))
                }
                Section {
                    TextEditor(text: $note)
                        .frame(minHeight: 160)
                        .disabled(!noteLoaded)
                        .font(.body.monospaced())
                } header: {
                    Text(SessionsCopy.string("sessions.manage.sheet.note"))
                } footer: {
                    Text(SessionsCopy.string("sessions.manage.sheet.note.help"))
                }
            }
            .formStyle(.grouped)
            .navigationTitle(SessionsCopy.string("sessions.manage.sheet.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(SessionsCopy.string("sessions.manage.sheet.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(SessionsCopy.string("sessions.manage.sheet.save"), action: save)
                        .disabled(!noteLoaded)
                }
            }
            .task {
                guard !noteLoaded else { return }
                await store.loadDetail(session.id)
                note = store.detail(session.id).value?.note ?? ""
                noteLoaded = true
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }

    private func save() {
        let kept = session.displayTitle ?? ""
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let changes = SessionChanges(
            title: trimmed.isEmpty || trimmed == kept ? nil : trimmed, note: note,
            doneMeans: done.trimmingCharacters(in: .whitespacesAndNewlines))
        let session = session
        Task { await manage.change(changes, of: session, label: SessionsCopy.string("sessions.manage.label.details")) }
        dismiss()
    }
}
