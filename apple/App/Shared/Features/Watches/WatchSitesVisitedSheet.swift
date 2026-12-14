import HubCore
import HubDesign
import SwiftUI

/// Sites visited (the watch's menu, `watches_visited`): each site its runs reached, by its host
/// only, with the last visit and what came of it, even when it gave nothing; the sites the watch
/// names that no run reached yet say so.
struct WatchSitesVisitedSheet: View {
    let sites: [WatchVisitedSite]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if sites.isEmpty {
                    Section {
                        Text(WatchesCopy.string("watches.visited.empty")).foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        ForEach(sites) { WatchVisitedRow(site: $0) }
                    } footer: {
                        SettingsFooter(WatchesCopy.string("watches.visited.intro"))
                    }
                }
            }
            .settingsForm()
            .navigationTitle(WatchesCopy.string("watches.visited.title"))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(CommonCopy.done) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        #if os(macOS)
            .frame(minWidth: 420, idealWidth: 520, minHeight: 420, idealHeight: 560)
        #endif
    }
}

private struct WatchVisitedRow: View {
    let site: WatchVisitedSite

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Text(site.label).font(.hub.rowTitle)
                if site.named {
                    Text(WatchesCopy.string("watches.visited.named"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if site.label != site.host {
                Text(site.host).font(.footnote).foregroundStyle(.secondary)
            }
            if let last = site.last {
                Text(WatchesCopy.visitOutcome(last))
                    .font(.hub.rowContext)
                    .foregroundStyle(last.outcome == .read || last.outcome == .unknown ? Color.primary : Color.hub.statusPendingText)
                Text(lastLine(last))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if site.visits.count > 1 {
                    Text(WatchesCopy.string("watches.visited.earlier"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, Spacing.xxs)
                }
                ForEach(Array(site.visits.dropFirst().enumerated()), id: \.offset) { _, visit in
                    Text(earlierLine(visit))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(WatchesCopy.string("watches.visited.not_yet"))
                    .font(.hub.rowContext)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private func lastLine(_ visit: WatchVisit) -> String {
        var parts: [String] = []
        if let at = visit.at { parts.append(WatchesCopy.string("watches.visited.last \(RelativeAge().ago(at, now: HubClock.now))")) }
        parts.append(WatchesCopy.visitVia(visit))
        return parts.joined(separator: " · ")
    }

    private func earlierLine(_ visit: WatchVisit) -> String {
        let when = visit.at.map { RelativeAge().ago($0, now: HubClock.now) }
        return ([when].compactMap { $0 } + [WatchesCopy.visitOutcome(visit)]).joined(separator: " · ")
    }
}
