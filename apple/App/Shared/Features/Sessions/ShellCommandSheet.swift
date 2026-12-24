import HubCore
import HubDesign
import SwiftUI

/// The confirmation of a `!` command before it goes (hub-api.md §8.4 "Shell commands"): the
/// exact command in full, the computer, the session's folder and the time limit, and what
/// running it does. Never a one-tap send: Run is a tap of its own, never the default action, so
/// Return does not confirm it; Cancel (Escape on a keyboard) goes back to the composer.
struct ShellCommandSheet: View {
    let command: String
    let machine: String
    /// `repo@worktree · branch`, as the session's header shows it; `nil` when the hub said none.
    let folder: String?
    let timeoutSeconds: Int
    let run: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        #if os(iOS)
            NavigationStack {
                content
                    .navigationTitle(SessionsRemoteCopy.string("sessions.remote.shell.confirm.title"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(CommonCopy.cancel) { dismiss() }
                        }
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        runButton
                            .controlSize(.large)
                            .padding(.horizontal, Spacing.l)
                            .padding(.vertical, Spacing.m)
                            .background(.bar)
                    }
            }
            .presentationDetents([.medium, .large])
        #else
            VStack(spacing: 0) {
                Text(SessionsRemoteCopy.string("sessions.remote.shell.confirm.title"))
                    .font(.hub.cardTitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.horizontal, .top], Spacing.l)
                    .accessibilityAddTraits(.isHeader)
                content
                Divider()
                HStack(spacing: Spacing.m) {
                    Spacer()
                    Button(CommonCopy.cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    runButton
                }
                .padding(Spacing.l)
            }
            .frame(minWidth: 460, idealWidth: 540, minHeight: 320, idealHeight: 420)
        #endif
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(SessionsRemoteCopy.string("sessions.remote.shell.confirm.command"))
                        .hubSectionHeaderStyle()
                    // The whole command, as it will run: wrapped, never cut; the sheet scrolls.
                    Text(verbatim: command)
                        .font(.hub.ref(.body))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Spacing.m)
                        .background(Color.secondary.opacity(0.1), in: .rect(cornerRadius: Radius.thumbnail))
                        .accessibilityLabel(SessionsRemoteCopy.string("sessions.remote.shell.confirm.command"))
                        .accessibilityValue(Text(verbatim: command))
                        .accessibilityIdentifier("ShellConfirmCommand")
                }
                VStack(alignment: .leading, spacing: Spacing.s) {
                    LabeledContent(SessionsRemoteCopy.string("sessions.remote.shell.confirm.computer")) {
                        Label(machine, systemImage: SessionsCopy.machineSymbol(machine))
                    }
                    LabeledContent(SessionsRemoteCopy.string("sessions.remote.shell.confirm.folder")) {
                        Text(verbatim: folder ?? SessionsRemoteCopy.string("sessions.remote.shell.confirm.folder.session"))
                            .font(folder == nil ? Font.hub.body : Font.hub.ref(.body))
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent(SessionsRemoteCopy.string("sessions.remote.shell.timeout")) {
                        Text(SessionsRemoteCopy.timeout(timeoutSeconds))
                    }
                }
                .font(.hub.body)
                Label {
                    Text(SessionsRemoteCopy.string("sessions.remote.shell.confirm.footer"))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "terminal")
                }
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
            }
            .padding(Spacing.l)
        }
    }

    /// No keyboard shortcut on purpose: only a tap or a click runs the command.
    private var runButton: some View {
        Button {
            dismiss()
            run()
        } label: {
            Label(SessionsRemoteCopy.string("sessions.remote.shell.confirm.run"), systemImage: "play.fill")
                #if os(iOS)
                .frame(maxWidth: .infinity)
                #endif
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("ShellConfirmRun")
    }
}
