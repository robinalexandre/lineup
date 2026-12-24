import HubDesign
import SwiftUI

/// Under a turn of a transcript that wrote files: "3 fichiers modifiés" and their names, read
/// from the turn's Edit, Write, MultiEdit and NotebookEdit calls. The card opens the session's
/// Modifications; a file's name opens them on that file.
struct TurnChangesCard: View {
    let files: [String]
    let open: (String?) -> Void

    /// The names shown before "+N".
    private static let shown = 5

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Button {
                open(nil)
            } label: {
                HStack(spacing: Spacing.s) {
                    Label(SessionsCopy.string("sessions.changes.turn.files \(files.count)"), systemImage: "plus.forwardslash.minus")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: Spacing.s)
                    Text(SessionsCopy.string("sessions.changes.turn.open"))
                        .font(.footnote)
                        .foregroundStyle(Color.hub.tint)
                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.hub.rowSecondary)
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            FlowLayout(spacing: Spacing.xs, lineSpacing: Spacing.xs) {
                ForEach(files.prefix(Self.shown), id: \.self) { path in
                    Button {
                        open(path)
                    } label: {
                        Text(verbatim: (path as NSString).lastPathComponent)
                            .font(.hub.ref(.caption))
                            .lineLimit(1)
                            .padding(.horizontal, Spacing.s)
                            .padding(.vertical, Spacing.xxs)
                            .background(.fill.quaternary, in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .help(path)
                    .accessibilityLabel(SessionsCopy.string("sessions.changes.turn.file.label \(path)"))
                }
                if files.count > Self.shown {
                    Text(verbatim: "+\(files.count - Self.shown)")
                        .font(.caption)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .padding(.vertical, Spacing.xxs)
                }
            }
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hubSecondaryGroupedBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
    }
}
