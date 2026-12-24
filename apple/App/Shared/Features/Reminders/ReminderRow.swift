import HubCore
import HubDesign
import SwiftUI

/// One reminder in the list (DESIGN §6.5): a round checkbox with a 44 pt hit area, the title,
/// the context line ("ven. · 9 h 00 · jusqu'au 5 déc.") and the folder and computer badges.
/// It takes values, not the store, so it can be previewed and reused.
struct ReminderRow: View {
    let reminder: Reminder
    let text: ReminderText
    /// In Tout (the Mac's Rappels), each row says its space with the 6 pt marker.
    let showsSpace: Bool
    let isQueued: Bool
    /// The config repo answers `502`: the checkbox is off with the rest (DESIGN §10).
    var isReadOnly = false
    /// The group id shown just above (`folder:shop-api`, `machine:mac`): its badge would repeat it.
    var groupHeader: String?
    let onToggle: @MainActor () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(macOS)
    @ScaledMetric(relativeTo: .body) private var titleLine: CGFloat = 16
    #else
    @ScaledMetric(relativeTo: .body) private var titleLine: CGFloat = 22
    #endif

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            RoundCheckbox(isOn: isChecked, label: checkboxLabel, action: onToggle)
                .frame(minHeight: titleLine)
                .disabled(isQueued || isReadOnly || text.isDoneToday(reminder))
            VStack(alignment: .leading, spacing: lineSpacing) {
                if typeSize.isAccessibilitySize {
                    title
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                        title
                        Spacer(minLength: Spacing.xs)
                        trailing
                    }
                }
                if !context.isEmpty {
                    contextLine
                }
                if typeSize.isAccessibilitySize, isQueued || showsSpace {
                    trailing
                }
                if !badges.isEmpty {
                    FlowLayout(spacing: Spacing.xs, lineSpacing: Spacing.xs) {
                        ForEach(badges, id: \.text) { badge in
                            Chip(badge.text, symbol: badge.symbol, size: .small, monospaced: badge.monospaced)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(.vertical, verticalPadding)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
        .accessibilityAddTraits(.isButton)
    }

    private var title: some View {
        Text(reminder.title)
            .font(.hub.rowTitle)
            .foregroundStyle(isDimmed ? .secondary : .primary)
            .lineLimit(typeSize.isAccessibilitySize ? 4 : titleLines)
            .truncationMode(.tail)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }

    @ViewBuilder
    private var trailing: some View {
        HStack(spacing: Spacing.s) {
            if isQueued {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.hub.meta)
                    .foregroundStyle(Color.hub.statusPendingText)
                    .accessibilityHidden(true)
            }
            if showsSpace {
                SpaceMarker(reminder.space == .pro ? .pro : .perso)
            }
        }
        .fixedSize()
    }

    private var contextLine: some View {
        Text(contextString)
            .font(.hub.rowContext)
            .foregroundStyle(Color.hub.rowSecondary)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            .truncationMode(.tail)
    }

    // MARK: Values

    private var isChecked: Bool { reminder.state == .past || text.isDoneToday(reminder) }

    private var isDimmed: Bool { reminder.state == .past || reminder.state == .expired }

    private var checkboxLabel: String {
        if reminder.state == .past { return RemindersCopy.string("reminders.action.restore") }
        return reminder.repeats
            ? RemindersCopy.string("reminders.action.done_today")
            : RemindersCopy.string("reminders.action.done")
    }

    private var context: [String] {
        var parts = text.context(for: reminder)
        if isQueued { parts.append(CommonCopy.pendingSend) }
        return parts
    }

    /// The first part of a due reminder ("hier", "aujourd'hui") takes the "needs you" text tone;
    /// "En attente d'envoi" the pending one.
    private var contextString: AttributedString {
        var result = AttributedString()
        for (index, part) in context.enumerated() {
            if index > 0 { result += AttributedString("\u{00A0}· ") }
            var piece = AttributedString(part)
            if index == 0, reminder.state == .due {
                piece.foregroundColor = Color.hub.statusAttentionText
            } else if isQueued, index == context.count - 1 {
                piece.foregroundColor = Color.hub.statusPendingText
            }
            result += piece
        }
        return result
    }

    private struct Badge {
        let text: String
        let symbol: String
        let monospaced: Bool
    }

    /// "folder shop-api", "laptopcomputer mac": shown, never restricting (DESIGN §6.5).
    private var badges: [Badge] {
        var result: [Badge] = []
        if let folder = reminder.folderName, groupHeader != "folder:\(folder)" {
            result.append(Badge(text: folder, symbol: "folder", monospaced: true))
        }
        if let machine = reminder.machine, groupHeader != "machine:\(machine)" {
            result.append(Badge(text: machine, symbol: "laptopcomputer", monospaced: true))
        }
        return result
    }

    private var accessibilityText: String {
        var parts: [String] = []
        if reminder.state == .due { parts.append(RemindersCopy.string("reminders.section.now")) }
        parts.append(reminder.title)
        parts += context
        if let folder = reminder.folderName { parts.append(RemindersCopy.string("reminders.a11y.folder \(folder)")) }
        if let machine = reminder.machine { parts.append(RemindersCopy.string("reminders.a11y.machine \(machine)")) }
        if showsSpace { parts.append(reminder.space == .pro ? SpaceKind.pro.name : SpaceKind.perso.name) }
        if reminder.state == .past { parts.append(RemindersCopy.string("reminders.detail.state.past")) }
        return parts.joined(separator: ", ")
    }

    // MARK: Metrics

    private var titleLines: Int {
        #if os(macOS)
        1
        #else
        2
        #endif
    }

    private var lineSpacing: CGFloat {
        #if os(macOS)
        1
        #else
        3
        #endif
    }

    private var verticalPadding: CGFloat {
        #if os(macOS)
        Spacing.rowVerticalCompact
        #else
        Spacing.rowVerticalRegular
        #endif
    }

    private var minHeight: CGFloat {
        #if os(macOS)
        HubSize.macRowComfortable
        #else
        HubSize.iPhoneRowMinimum
        #endif
    }
}

#Preview("Rows") {
    let text = ReminderText(today: LocalDay(year: 2026, month: 11, day: 26))
    List {
        ReminderRow(
            reminder: Reminder(id: "a", state: .due, title: "Appeler le comptable", on: "2026-11-26 09:00"),
            text: text, showsSpace: false, isQueued: false, onToggle: {})
        ReminderRow(
            reminder: Reminder(
                id: "b", space: .pro, state: .later, title: "Préparer le point d'équipe", on: "2026-11-02 09:15",
                every: "weekday", next: "2026-11-27 09:15", done: "2026-11-26", where: "dev/shop-api"),
            text: text, showsSpace: true, isQueued: true, onToggle: {})
    }
}
