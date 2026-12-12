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

    /// "≈ 2,31 $US", "≈ 0,004 $US" under a cent.
    static func cost(_ usd: Double) -> String {
        let digits = usd > 0 && usd < 0.01 ? 3 : 2
        let amount = usd.formatted(.currency(code: "USD").precision(.fractionLength(digits)).locale(.hub))
        return string("sessions.usage.cost \(amount)")
    }

    static func count(_ n: Int) -> String { n.formatted(.number.notation(.compactName).locale(.hub)) }

    /// A row's line: the cost (or "coût inconnu") and "+120 −40"; `nil` when not counted.
    static func line(_ usage: SessionUsage?) -> String? {
        guard let usage, usage.isShown else { return nil }
        var parts: [String] = []
        if let usd = usage.costUSD {
            parts.append(cost(usd))
        } else if usage.unpriced {
            parts.append(string("sessions.usage.cost.unknown"))
        }
        if usage.linesAdded > 0 || usage.linesRemoved > 0 {
            parts.append(string("sessions.usage.lines \(count(usage.linesAdded)) \(count(usage.linesRemoved))"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func linesSpoken(_ usage: SessionUsage) -> String {
        string("sessions.usage.lines.spoken \(usage.linesAdded) \(usage.linesRemoved)")
    }

    /// What VoiceOver reads of a session's usage.
    static func spoken(_ usage: SessionUsage?) -> String? {
        guard let usage, usage.isShown else { return nil }
        var parts: [String] = []
        if let usd = usage.costUSD { parts.append(cost(usd)) }
        if usage.linesAdded > 0 || usage.linesRemoved > 0 { parts.append(linesSpoken(usage)) }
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
/// running, never 0.
struct PlanUsageRow: View {
    @Environment(SessionsStore.self) private var store
    @State private var showsComputers = false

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
            switch usage.state(now: now) {
            case .off:
                EmptyView()
            case .unavailable:
                HStack(spacing: Spacing.s) {
                    title
                    Text(UsageCopy.string("sessions.usage.unavailable"))
                        .foregroundStyle(.secondary)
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
        } else if store.planUsageError != nil {
            HStack(spacing: Spacing.s) {
                Text(UsageCopy.string("sessions.usage.failed"))
                    .foregroundStyle(.secondary)
                Button(CommonCopy.retry) { Task { await store.refreshPlanUsage() } }
                    .buttonStyle(.borderless)
            }
            .font(.hub.footnote)
        }
    }

    private var title: some View {
        Text(UsageCopy.string("sessions.usage.title"))
            .font(.hub.footnote.weight(.semibold))
    }

    private func summary(_ windows: [PlanWindow], warning: Bool, now: Date) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.s) {
                title
                if warning {
                    Chip(UsageCopy.string("sessions.usage.near_limit"), symbol: "exclamationmark.triangle.fill",
                         tone: .status(.waiting), size: .small)
                }
                Spacer(minLength: 0)
                Image(systemName: showsComputers ? "chevron.up" : "chevron.down")
                    .font(.hub.meta)
                    .foregroundStyle(.secondary)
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
        .foregroundStyle(.secondary)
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
                Label(machine.machine, systemImage: SessionsCopy.machineSymbol(machine.machine))
                    .font(.hub.meta.weight(.medium))
                Spacer(minLength: 0)
                if let seen = machine.observedAt {
                    Text(seenText(seen))
                        .font(.hub.meta)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            let windows = PlanUsage.running(machine.windows, now: now)
            if windows.isEmpty {
                Text(UsageCopy.string("sessions.usage.unavailable"))
                    .font(.hub.meta)
                    .foregroundStyle(.secondary)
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
