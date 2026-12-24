import HubCore
import HubDesign
import SwiftUI

/// "Usage et ordinateurs": the plan's gauges, the agents' activity and the computers, behind one
/// row of the list. Folded, it keeps saying what warns.
struct SessionsOverviewRow: View {
    @Environment(SessionsStore.self) private var store
    @Environment(HubCapabilities.self) private var capabilities
    @AppStorage("sessions.overview.open") private var isOpen = false

    var body: some View {
        if store.showsPlanUsage || capabilities.readsSessionStats || store.showsComputers {
            Button {
                withAnimation(.snappy) { isOpen.toggle() }
            } label: {
                summary
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(Text(SessionQueueCopy.string(isOpen ? "tree.open" : "tree.folded")))
            .accessibilityIdentifier("SessionsOverview")
            .listRowInsets(EdgeInsets(top: Spacing.s, leading: Spacing.m, bottom: Spacing.s, trailing: Spacing.m))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            if isOpen {
                PlanUsageRow()
                SessionStatsRow()
                ComputersRow()
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.s) {
                Text(SessionsCopy.string("sessions.overview.title")).font(.hub.footnote.weight(.semibold))
                Spacer(minLength: 0)
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .font(.hub.meta)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            if !isOpen {
                ForEach(warnings, id: \.self) { text in
                    Chip(text, symbol: "exclamationmark.triangle.fill", tone: .status(.waiting), size: .small)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    private var warnings: [String] {
        var found: [String] = []
        if store.showsPlanUsage, let usage = store.planUsage {
            let plans = [(usage, "sessions.usage.title")] + (usage.codex.map { [($0.plan, "sessions.usage.codex_title")] } ?? [])
            for (plan, title) in plans {
                if case .windows(_, let nearLimit) = plan.state(now: HubClock.now), nearLimit {
                    found.append("\(UsageCopy.string(.init(title))) · \(UsageCopy.string("sessions.usage.near_limit"))")
                }
            }
        }
        if store.showsComputers { found += store.computers.compactMap { ComputersCopy.warnings(of: $0) } }
        return found
    }
}
