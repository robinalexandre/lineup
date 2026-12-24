import HubCore
import HubDesign
import SwiftUI

/// What the run does now, at the transcript's end (DESIGN §6.7, "En direct"): its tool lines and
/// its reply as it streams, drawn as the transcript draws them, then a quiet running line. Each
/// part leaves as the uploader brings its message.
struct TranscriptLiveTail: View {
    let tail: RemoteActivityTail

    #if os(macOS)
        static let toolLines = 6
    #else
        static let toolLines = 3
    #endif

    /// Every reply, and the latest tool lines only.
    private var shown: [RemoteActivityItem] {
        let latest = Set(tail.items.filter { $0.kind == .tool }.suffix(Self.toolLines).map(\.seq))
        return tail.items.filter { $0.kind == .text || latest.contains($0.seq) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ForEach(shown, id: \.stableID) { item in
                if item.kind == .text {
                    ReplyBlock(text: item.text ?? "")
                } else {
                    toolLine(item)
                }
            }
            if let failure = tail.failure {
                Label(SessionsCopy.redactedPlain(failure), systemImage: "exclamationmark.circle")
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            if tail.isRunning {
                HStack(spacing: Spacing.s) {
                    StatusGlyph(.running)
                    Text(SessionsRemoteCopy.string("sessions.remote.live"))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("SessionLiveActivity")
    }

    /// One line high, so a long command never runs into the line under it.
    private func toolLine(_ item: RemoteActivityItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Image(systemName: "wrench.and.screwdriver")
                .symbolRenderingMode(.hierarchical)
                .accessibilityHidden(true)
            Text(SessionsCopy.redacted(item.text ?? item.tool ?? ""))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.hub.footnote)
        .foregroundStyle(Color.hub.rowSecondary)
    }
}

extension RemoteActivityItem {
    /// A reply keeps its identity while it grows: each longer version has a new `seq`.
    fileprivate var stableID: String { kind == .text ? key ?? "\(seq)" : "\(seq)" }
}
