import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// A repo's prompt template for the sessions started from one of its issues (hub-api.md §8.4,
/// "Starting from an issue"): the facts of the first message, with `{{issue_url}}`,
/// `{{issue_title}}` and `{{issue_number}}`. Empty goes back to the default.
struct IssueTemplateSheet: View {
    let repo: String

    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(\.dismiss) private var dismiss
    @State private var template: String
    @State private var saving = false
    @State private var problem: String?

    init(repo: String, template: String) {
        self.repo = repo
        _template = State(initialValue: template)
    }

    private var limit: Int { remote.issueTemplates.limit }
    private var tooLong: Bool { template.count > limit }
    private var canSave: Bool { !saving && !tooLong }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("", text: $template, axis: .vertical)
                        .labelsHidden()
                        .accessibilityLabel(SessionsRemoteCopy.string("sessions.remote.template.edit"))
                        .font(.hub.ref(.body))
                        .lineLimit(4...12)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .accessibilityIdentifier("IssueTemplateText")
                    Button(SessionsRemoteCopy.string("sessions.remote.template.reset")) { template = "" }
                        .disabled(template.isEmpty)
                } footer: {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(SessionsRemoteCopy.string("sessions.remote.template.help"))
                        Text(SessionsRemoteCopy.string("sessions.remote.template.default \(remote.issueTemplates.default)"))
                        if tooLong {
                            Text(SessionsRemoteCopy.string("sessions.remote.template.too_long \(limit)"))
                                .foregroundStyle(Color.hub.statusAttentionText)
                        }
                        if let problem {
                            Text(problem).foregroundStyle(Color.hub.statusAttentionText)
                        }
                    }
                    .font(.hub.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(SessionsRemoteCopy.string("sessions.remote.template.title \(repo)"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CommonCopy.cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(CommonCopy.save, action: save)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(!canSave && !saving)
                        .showsProgress(saving, expecting: .quick)
                        .accessibilityIdentifier("IssueTemplateSave")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 540, minHeight: 320, idealHeight: 400)
        #endif
    }

    private func save() {
        guard canSave else { return }
        saving = true
        problem = nil
        Task {
            defer { saving = false }
            do throws(APIError) {
                try await remote.saveIssueTemplate(repo: repo, template.trimmingCharacters(in: .whitespacesAndNewlines))
                dismiss()
            } catch {
                guard error != .cancelled else { return }
                problem = SessionsRemoteCopy.message(for: error)
            }
        }
    }
}
