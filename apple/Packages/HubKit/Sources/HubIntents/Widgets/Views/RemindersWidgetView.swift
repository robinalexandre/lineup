import HubCore
import HubDesign
import SwiftUI
import WidgetKit

/// "Rappels du jour" (DESIGN §11.3): due and later-today reminders with an interactive "Fait",
/// as many as the tile holds, and on the Lock Screen the next reminder.
public struct RemindersWidgetView: View {
    let model: RemindersModel
    let family: WidgetFamily

    public init(model: RemindersModel, family: WidgetFamily) {
        self.model = model
        self.family = family
    }

    public var body: some View {
        Group {
            if model.availability != .ready {
                WidgetUnavailableView(availability: model.availability, family: family)
            } else {
                switch family {
                #if os(iOS)
                case .accessoryRectangular: rectangular
                case .accessoryInline: inline
                #endif
                case .systemSmall: list(upTo: 3)
                default: list(upTo: family == .systemMedium ? 4 : 8)
                }
            }
        }
        .widgetURL(HubLinks.today)
        .widgetTypeCap(family)
    }

    private var stamp: DataTimeStamp { DataTimeStamp(dataTime: model.dataTime, now: model.now) }

    private func list(upTo limit: Int) -> some View {
        let counts = WidgetRows.candidates(upTo: limit, available: model.rows.count)
        return FittingStack(count: counts.count) { variant in
            listBody(rows: counts[variant])
        }
    }

    private func listBody(rows limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(
                symbol: "bell.fill",
                title: family == .systemSmall ? WidgetCopy.string("widgets.reminders.name.short") : WidgetCopy.string("widgets.reminders.name"),
                color: .hub.domainReminders,
                stale: stamp
            ) {
                if model.dueCount > 0 {
                    Text(model.dueCount, format: .number)
                        .font(.hub.number(.footnote, weight: .bold))
                        .foregroundStyle(Color.hub.statusAttentionText)
                        .accessibilityLabel(WidgetCopy.string("widgets.reminders.due_count \(model.dueCount)"))
                } else {
                    ScopeBadge(scope: model.scope)
                }
            }
            .padding(.bottom, Spacing.s)
            if model.rows.isEmpty {
                empty
            } else {
                VStack(alignment: .leading, spacing: family == .systemSmall ? Spacing.s : Spacing.s + Spacing.xxs) {
                    ForEach(model.rows.prefix(limit)) { row in
                        ReminderWidgetRow(row: row, compact: family == .systemSmall, showsSpace: model.scope == .all)
                    }
                }
                let hidden = model.rows.count - min(limit, model.rows.count)
                if hidden > 0 {
                    Spacer(minLength: Spacing.xs)
                    Text(WidgetCopy.string("widgets.more \(hidden)"))
                        .font(.hub.meta.weight(.semibold))
                        .foregroundStyle(Color.hub.tint)
                        .widgetAccentable()
                } else {
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var emptyTitle: String {
        model.hasCompleted ? WidgetCopy.string("widgets.reminders.empty.rest") : WidgetCopy.string("widgets.reminders.empty")
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Spacer(minLength: 0)
            Image(systemName: "checkmark.circle.fill")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color.hub.statusOk)
                .widgetAccentable()
                .accessibilityHidden(true)
            Text(emptyTitle)
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if let next = model.next {
                Text(WidgetCopy.string("widgets.reminders.next \(next.title) \(WidgetCopy.when(next.at, now: model.now))"))
                    .font(.hub.meta)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    #if os(iOS)
    @ViewBuilder
    private var rectangular: some View {
        if let first = model.rows.first {
            VStack(alignment: .leading, spacing: 0) {
                Label {
                    Text(headline(first))
                } icon: {
                    Image(systemName: "bell.fill")
                }
                .font(.headline)
                .widgetAccentable()
                Text(first.title)
                    .font(.body)
                    .lineLimit(stamp.isStale ? 1 : 2)
                    .privacySensitive(first.space == .pro)
                stamp.font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(first.link)
        } else if let next = model.next {
            VStack(alignment: .leading, spacing: 0) {
                Label(WidgetCopy.when(next.at, now: model.now), systemImage: "bell")
                    .font(.headline)
                    .widgetAccentable()
                Text(next.title)
                    .font(.body)
                    .lineLimit(stamp.isStale ? 1 : 2)
                    .privacySensitive(next.space == .pro)
                stamp.font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Label(emptyTitle, systemImage: "bell")
                    .font(.headline)
                stamp.font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// "En retard", "Maintenant", "19 h 30" or "Aujourd'hui", as the Home Screen rows say.
    private func headline(_ row: RemindersModel.Row) -> String {
        if row.isOverdue { return WidgetCopy.string("widgets.reminders.overdue") }
        if row.isDue { return WidgetCopy.string("widgets.reminders.now") }
        return row.at.map { WidgetCopy.hour($0) } ?? WidgetCopy.string("widgets.reminders.today")
    }

    private var inline: some View {
        if let first = model.rows.first {
            Label(first.title, systemImage: "bell.fill")
        } else {
            Label(emptyTitle, systemImage: "bell")
        }
    }
    #endif
}

/// A reminder row: the "Fait" checkbox as its own button, beside the link to the reminder.
struct ReminderWidgetRow: View {
    let row: RemindersModel.Row
    let compact: Bool
    let showsSpace: Bool

    var body: some View {
        HStack(alignment: compact ? .top : .center, spacing: Spacing.s) {
            ReminderCheckbox(reminderID: row.id, title: row.title)
            RowLink(destination: row.link) {
                details
                    .foregroundStyle(Color.primary)
                    .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder
    private var details: some View {
        if compact {
            VStack(alignment: .leading, spacing: 0) {
                Text(row.title)
                    .font(.subheadline)
                    .lineLimit(1)
                    .privacySensitive(row.space == .pro)
                meta
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: Spacing.s) {
                Text(row.title)
                    .font(.subheadline)
                    .lineLimit(1)
                    .privacySensitive(row.space == .pro)
                Spacer(minLength: Spacing.xs)
                meta
                if showsSpace { SpaceMarker(row.space == .pro ? .pro : .perso, style: .shape) }
            }
        }
    }

    @ViewBuilder
    private var meta: some View {
        HStack(spacing: Spacing.xxs) {
            if row.repeats {
                Image(systemName: "repeat")
                    .accessibilityLabel(WidgetCopy.string("widgets.reminders.repeats"))
            }
            if row.isOverdue {
                Text(WidgetCopy.string("widgets.reminders.overdue"))
                    .foregroundStyle(Color.hub.statusAttentionText)
            } else if let at = row.at {
                Text(RelativeAge().clock(at))
                    .foregroundStyle(row.isDue ? Color.hub.statusAttentionText : Color.secondary)
            } else if row.isDue {
                Text(WidgetCopy.string("widgets.reminders.today"))
                    .foregroundStyle(Color.hub.statusAttentionText)
            }
        }
        .font(.hub.meta)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .fixedSize()
    }
}
