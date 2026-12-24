import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of the agents' stats card (`SessionStats.xcstrings`).
enum SessionStatsCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "SessionStats", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    /// "2 h 05", "45 min": whole minutes, never idle time.
    static func duration(_ seconds: Double) -> String {
        let minutes = Int((max(seconds, 0) / 60).rounded())
        if minutes >= 60 {
            return string("sessionstats.hours \(minutes / 60) \(String(format: "%02d", minutes % 60))")
        }
        return string("sessionstats.minutes \(minutes)")
    }

    /// "Semaine du 7 déc.": the Monday a week starts on, in UTC.
    static func week(_ week: StatWeek) -> String {
        guard let date = week.date else { return week.start }
        let style = Date.FormatStyle(locale: .hub, timeZone: TimeZone(identifier: "UTC") ?? .gmt).day().month(.abbreviated)
        let day = date.formatted(style)
        return string("sessionstats.week_of \(day)")
    }

    /// The row's three figures in the order of the card's totals.
    static func figures(_ value: StatFigures) -> String {
        [duration(value.agentSeconds), "\(value.sessions)", "\(value.prs)"].joined(separator: " · ")
    }

    static func spoken(_ value: StatFigures) -> String {
        string("sessionstats.spoken \(duration(value.agentSeconds)) \(value.sessions) \(value.prs)")
    }
}

/// The agents' activity under the plan gauges on Sessions (hub-api.md §8.27): the agent's time, the
/// sessions started from the app and the pull requests, per week, per computer and per repository,
/// read once the card is opened. It says what is counted; the Pro / Perso scope applies, a
/// confidential repository is left out of Perso.
struct SessionStatsRow: View {
    @Environment(HubCapabilities.self) private var capabilities
    @Environment(SessionStatsStore.self) private var store
    @Environment(AppModel.self) private var model
    @State private var open = false

    var body: some View {
        if capabilities.readsSessionStats {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Button {
                    withAnimation(.snappy) { open.toggle() }
                } label: {
                    HStack(spacing: Spacing.s) {
                        Text(SessionStatsCopy.string("sessionstats.title")).font(.hub.footnote.weight(.semibold))
                        Spacer(minLength: 0)
                        Image(systemName: open ? "chevron.up" : "chevron.down")
                            .font(.hub.meta).foregroundStyle(Color.hub.rowSecondary).accessibilityHidden(true)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(SessionStatsCopy.string(open ? "sessionstats.hide" : "sessionstats.show"))
                .accessibilityIdentifier("SessionStats.toggle")
                if open { content }
            }
            .listRowInsets(EdgeInsets(top: Spacing.xs, leading: Spacing.m, bottom: Spacing.xs, trailing: Spacing.m))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .task(id: open) { if open { await store.load(scope: model.scope) } }
            .onChange(of: model.scope) { _, scope in if open { Task { await store.load(scope: scope) } } }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let stats = store.stats {
            periodPicker
            totals(stats)
            if stats.isEmpty {
                Text(SessionStatsCopy.string("sessionstats.empty")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            } else {
                group(SessionStatsCopy.string("sessionstats.per_week"), rows: stats.weeks.reversed().map {
                    Row(id: $0.start, title: SessionStatsCopy.week($0), figures: $0.figures)
                }, longest: stats.longestWeek)
                if !stats.machines.isEmpty {
                    group(SessionStatsCopy.string("sessionstats.per_computer"), rows: stats.machines.map {
                        Row(id: $0.machine, title: $0.machine, figures: $0.figures)
                    }, longest: stats.machines.map(\.figures.agentSeconds).max() ?? 0)
                }
                if !stats.repos.isEmpty {
                    group(SessionStatsCopy.string("sessionstats.per_repo"), rows: stats.repos.map {
                        Row(
                            id: $0.id, title: $0.repo ?? SessionStatsCopy.string("sessionstats.no_repo"),
                            subtitle: $0.space == .pro && model.scope == .all ? SessionStatsCopy.string("sessionstats.confidential") : nil,
                            figures: $0.figures)
                    }, longest: stats.repos.map(\.figures.agentSeconds).max() ?? 0)
                    if stats.reposLeft > 0 {
                        Text(SessionStatsCopy.string("sessionstats.more \(stats.reposLeft)")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                    }
                }
            }
            Text(SessionStatsCopy.string("sessionstats.what_is_counted \(max(stats.idleGapSeconds / 60, 1))"))
                .font(.hub.meta).foregroundStyle(Color.hub.rowSecondary).fixedSize(horizontal: false, vertical: true)
            if model.scope == .perso {
                Text(SessionStatsCopy.string("sessionstats.scope_note")).font(.hub.meta).foregroundStyle(Color.hub.rowSecondary)
            }
        } else if store.error != nil {
            HStack(spacing: Spacing.s) {
                Text(SessionStatsCopy.string("sessionstats.failed")).foregroundStyle(Color.hub.rowSecondary)
                Button(CommonCopy.retry) { Task { await store.load(scope: model.scope) } }.buttonStyle(.borderless)
            }
            .font(.hub.footnote)
        } else {
            ProgressView().controlSize(.small)
        }
    }

    private var periodPicker: some View {
        Picker(SessionStatsCopy.string("sessionstats.period"), selection: Binding(
            get: { store.weeks }, set: { weeks in Task { await store.load(weeks: weeks, scope: model.scope) } })
        ) {
            ForEach(SessionStatsStore.periods, id: \.self) { weeks in
                Text(SessionStatsCopy.string("sessionstats.weeks \(weeks)")).tag(weeks)
            }
        }
        .pickerStyle(.menu)
        .font(.hub.footnote)
    }

    private func totals(_ stats: SessionStats) -> some View {
        HStack(alignment: .top, spacing: Spacing.l) {
            total(SessionStatsCopy.string("sessionstats.agent_time"), SessionStatsCopy.duration(stats.totals.agentSeconds))
            total(SessionStatsCopy.string("sessionstats.sessions"), "\(stats.totals.sessions)")
            total(SessionStatsCopy.string("sessionstats.prs"), "\(stats.totals.prs)")
        }
    }

    private func total(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(value).font(.hub.rowTitle).monospacedDigit()
            Text(label).font(.hub.meta).foregroundStyle(Color.hub.rowSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private struct Row: Identifiable {
        var id: String
        var title: String
        var subtitle: String?
        var figures: StatFigures
    }

    private func group(_ title: String, rows: [Row], longest: Double) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title).font(.hub.footnote.weight(.semibold))
            ForEach(rows) { row in
                HStack(spacing: Spacing.s) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(row.title).lineLimit(1).truncationMode(.middle)
                        if let subtitle = row.subtitle { Text(subtitle).font(.hub.meta).foregroundStyle(Color.hub.rowSecondary) }
                    }
                    .frame(minWidth: 90, alignment: .leading)
                    ProgressView(value: longest > 0 ? row.figures.agentSeconds : 0, total: max(longest, 1))
                        .tint(Color.secondary).frame(maxWidth: 120)
                    Spacer(minLength: 0)
                    Text(SessionStatsCopy.figures(row.figures)).monospacedDigit().lineLimit(1)
                }
                .font(.hub.meta)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.title), \(SessionStatsCopy.spoken(row.figures))")
            }
        }
    }
}
