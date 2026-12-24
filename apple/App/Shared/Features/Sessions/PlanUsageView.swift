import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of the Claude plan's gauges and a session's cost (`Sessions.xcstrings`,
/// `sessions.usage.*`). The hub sends numbers only: every sentence is the app's.
enum UsageCopy {
    static func string(_ key: String.LocalizationValue) -> String { SessionsCopy.string(key) }

    /// "5 h", "Semaine"; the long names say "Fenêtre de 5 heures". A kind added later shows as sent.
    static func window(_ kind: String, long: Bool = false) -> String {
        guard kind == "five_hour" || kind == "seven_day" else { return kind }
        return SessionsCopy.named(long ? "sessions.usage.window_long.\(kind)" : "sessions.usage.window.\(kind)")
    }

    static func percent(_ value: Double) -> String {
        (min(max(value, 0), 999) / 100).formatted(.percent.precision(.fractionLength(0)).locale(.hub))
    }

    /// "repart à 16:00" today, "repart lun. à 09:00" later.
    static func resets(_ date: Date, now: Date, ages: RelativeAge = RelativeAge()) -> String {
        let clock = ages.clock(date)
        if ages.calendar.isDate(date, inSameDayAs: now) { return string("sessions.usage.resets_today \(clock)") }
        let day = date.formatted(.dateTime.weekday(.abbreviated).locale(.hub))
        return string("sessions.usage.resets_on \(day) \(clock)")
    }

    static func gauge(_ window: PlanWindow, now: Date) -> String {
        let name = self.window(window.kind, long: true)
        return string("sessions.usage.gauge \(name) \(percent(window.usedPercentage)) \(resets(window.resetsAt, now: now))")
    }

    /// "≈ 2,31 $US équivalent API", "≈ 0,004 $US équivalent API" under a cent: never a bill.
    static func cost(_ usd: Double) -> String {
        let digits = usd > 0 && usd < 0.01 ? 3 : 2
        let amount = usd.formatted(.currency(code: "USD").precision(.fractionLength(digits)).locale(.hub))
        return string("sessions.usage.cost \(amount)")
    }

    /// "≈ 4 %", "≈ 0,4 %", "< 0,1 %": a share of a window, never more precise than it is.
    static func share(_ value: Double) -> String {
        if value > 0, value < 0.1 {
            return string("sessions.usage.share.below \(0.001.formatted(.percent.precision(.fractionLength(1)).locale(.hub)))")
        }
        let digits = value < 10 ? 0...1 : 0...0
        let shown = (min(value, 999) / 100).formatted(.percent.precision(.fractionLength(digits)).locale(.hub))
        return string("sessions.usage.share.about \(shown)")
    }

    /// "≈ 4 % du quota hebdo".
    static func quota(_ kind: String, _ share: QuotaShare) -> String {
        let value = self.share(share.share)
        return kind == "five_hour"
            ? string("sessions.usage.quota.five_hour \(value)")
            : string("sessions.usage.quota.seven_day \(value)")
    }

    static func count(_ n: Int) -> String { n.formatted(.number.notation(.compactName).locale(.hub)) }

    /// The API equivalent as a row shows it, or "équivalent API inconnu"; `nil` when none.
    static func costLine(_ usage: SessionUsage) -> String? {
        if let usd = usage.costUSD { return cost(usd) }
        return usage.unpriced ? string("sessions.usage.cost.unknown") : nil
    }

    static func linesLine(_ usage: SessionUsage) -> String? {
        guard usage.linesAdded > 0 || usage.linesRemoved > 0 else { return nil }
        return string("sessions.usage.lines \(count(usage.linesAdded)) \(count(usage.linesRemoved))")
    }

    /// A row's line: the plan share first, then the API equivalent (left to the session's info
    /// when `withCost` is false) and "+120 −40"; `nil` when not counted.
    static func line(_ usage: SessionUsage?, tightest: String? = nil, withCost: Bool = true) -> String? {
        guard let usage, usage.isShown else { return nil }
        var parts = usage.quotaShown(tightest: tightest).map { quota($0.kind, $0.share) }
        if withCost || parts.isEmpty, let cost = costLine(usage) { parts.append(cost) }
        if let lines = linesLine(usage) { parts.append(lines) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func linesSpoken(_ usage: SessionUsage) -> String {
        string("sessions.usage.lines.spoken \(usage.linesAdded) \(usage.linesRemoved)")
    }

    /// What VoiceOver reads of a session's usage: each figure, then how it was estimated.
    static func spoken(_ usage: SessionUsage?, tightest: String? = nil) -> String? {
        guard let usage, usage.isShown else { return nil }
        let shares = usage.quotaShown(tightest: tightest)
        var parts = shares.map { quota($0.kind, $0.share) }
        if let usd = usage.costUSD { parts.append(cost(usd)) }
        if usage.linesAdded > 0 || usage.linesRemoved > 0 { parts.append(linesSpoken(usage)) }
        if !shares.isEmpty { parts.append(string("sessions.usage.quota.estimated")) }
        if usage.costUSD != nil { parts.append(string("sessions.usage.cost.estimated")) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    static func tokens(_ usage: SessionUsage) -> String {
        string("sessions.usage.info.tokens \(count(usage.inputTokens)) \(count(usage.outputTokens))")
    }

    static func cache(_ usage: SessionUsage) -> String {
        string("sessions.usage.info.cache \(count(usage.cacheReadTokens)) \(count(usage.cacheWriteTokens))")
    }
}

/// The Claude plan above the Sessions list (API §8.6, DESIGN §6.7): the tightest window first
/// with its reset, « Limite proche » from 80 %, each computer on demand. Nothing on a hub
/// without it or where no computer ever reported; « Usage indisponible » when no window is
/// running, never 0. The Codex plan's gauges (same shape) come under Claude's, only when the
/// hub sends them.
struct PlanUsageRow: View {
    @Environment(SessionsStore.self) private var store

    var body: some View {
        if store.showsPlanUsage {
            TimelineView(.periodic(from: .now, by: 60)) { timeline in
                content(now: HubClock.now(after: timeline.date))
            }
            .listRowInsets(EdgeInsets(top: Spacing.xs, leading: Spacing.m, bottom: Spacing.xs, trailing: Spacing.m))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if let usage = store.planUsage {
            VStack(alignment: .leading, spacing: Spacing.s) {
                PlanUsageSection(usage: usage, title: UsageCopy.string("sessions.usage.title"), now: now)
                if let codex = usage.codex {
                    PlanUsageSection(usage: codex.plan, title: UsageCopy.string("sessions.usage.codex_title"), now: now)
                }
            }
        } else if store.planUsageError != nil {
            HStack(spacing: Spacing.s) {
                Text(UsageCopy.string("sessions.usage.failed"))
                    .foregroundStyle(Color.hub.rowSecondary)
                Button(CommonCopy.retry) { Task { await store.refreshPlanUsage() } }
                    .buttonStyle(.borderless)
            }
            .font(.hub.footnote)
        }
    }
}

/// One plan's gauges (Claude's, or Codex's): its title, the tightest windows, each computer
/// on demand.
private struct PlanUsageSection: View {
    let usage: PlanUsage
    let title: String
    let now: Date
    @State private var showsComputers = false

    var body: some View {
        switch usage.state(now: now) {
        case .off:
            EmptyView()
        case .unavailable:
            HStack(spacing: Spacing.s) {
                titleText
                Text(UsageCopy.string("sessions.usage.unavailable"))
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            .font(.hub.footnote)
            .help(UsageCopy.string("sessions.usage.unavailable.detail"))
            .accessibilityElement(children: .combine)
            .accessibilityHint(UsageCopy.string("sessions.usage.unavailable.detail"))
        case .windows(let windows, let warning):
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Button {
                    withAnimation(.snappy) { showsComputers.toggle() }
                } label: {
                    summary(windows, warning: warning, now: now)
                }
                .buttonStyle(.plain)
                .accessibilityHint(UsageCopy.string("sessions.usage.show_computers"))
                .accessibilityValue(showsComputers ? Text(UsageCopy.string("sessions.usage.computers")) : Text(""))
                if showsComputers {
                    ForEach(usage.machines) { machine in
                        MachineUsageLine(machine: machine, now: now)
                    }
                }
            }
        }
    }

    private var titleText: some View {
        Text(title)
            .font(.hub.footnote.weight(.semibold))
    }

    private func summary(_ windows: [PlanWindow], warning: Bool, now: Date) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.s) {
                titleText
                if warning {
                    Chip(UsageCopy.string("sessions.usage.near_limit"), symbol: "exclamationmark.triangle.fill",
                         tone: .status(.waiting), size: .small)
                }
                Spacer(minLength: 0)
                Image(systemName: showsComputers ? "chevron.up" : "chevron.down")
                    .font(.hub.meta)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .accessibilityHidden(true)
            }
            ForEach(windows) { window in
                WindowGauge(window: window, now: now)
            }
        }
        .contentShape(.rect)
    }
}

/// One window: its name, a bar, the share used and when it resets.
private struct WindowGauge: View {
    let window: PlanWindow
    let now: Date

    var body: some View {
        HStack(spacing: Spacing.s) {
            Text(UsageCopy.window(window.kind))
                .frame(minWidth: 52, alignment: .leading)
            ProgressView(value: min(max(window.usedPercentage, 0), 100), total: 100)
                .tint(window.usedPercentage >= PlanUsage.defaultWarnAt ? Color.hub.statusPending : Color.secondary)
                .frame(maxWidth: 120)
            Text(UsageCopy.percent(window.usedPercentage))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .frame(minWidth: 40, alignment: .trailing)
            Text(UsageCopy.resets(window.resetsAt, now: now))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(.hub.meta)
        .foregroundStyle(Color.hub.rowSecondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(UsageCopy.gauge(window, now: now))
    }
}

/// A computer under the summary: its windows, or « Usage indisponible », and when it was seen.
private struct MachineUsageLine: View {
    let machine: MachinePlanUsage
    let now: Date
    private let ages = RelativeAge()

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.s) {
                Label(
                    machine.account.map { "\(machine.machine) · \($0)" } ?? machine.machine,
                    systemImage: SessionsCopy.machineSymbol(machine.machine)
                )
                .font(.hub.meta.weight(.medium))
                Spacer(minLength: 0)
                if let seen = machine.observedAt {
                    Text(seenText(seen))
                        .font(.hub.meta)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .lineLimit(1)
                }
            }
            let windows = PlanUsage.running(machine.windows, now: now)
            if windows.isEmpty {
                Text(UsageCopy.string("sessions.usage.unavailable"))
                    .font(.hub.meta)
                    .foregroundStyle(Color.hub.rowSecondary)
            } else {
                ForEach(windows) { window in
                    WindowGauge(window: window, now: now)
                }
            }
        }
        .padding(.leading, Spacing.s)
        .accessibilityElement(children: .combine)
    }

    private func seenText(_ seen: Date) -> String {
        let text = UsageCopy.string("sessions.usage.seen \(ages.ago(seen, now: now))")
        return machine.source == "stream" ? "\(text) · \(UsageCopy.string("sessions.usage.from_stream"))" : text
    }
}
