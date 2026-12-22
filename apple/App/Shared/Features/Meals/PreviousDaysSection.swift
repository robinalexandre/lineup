import HubCore
import HubDesign
import SwiftUI

/// "Jours précédents" (DESIGN §7.10): the protein of the last seven days against the band, then
/// one row per earlier day with its two mini gauges. A bar or a row opens that day.
struct PreviousDaysSection: View {
    let content: MealsDayContent
    let today: LocalDay
    let open: (LocalDay) -> Void
    @State private var showsAll = false

    private let collapsedCount = 7

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(MealsCopy.string("meals.previous.title"))
                .hubSectionHeaderStyle()
                .padding(.horizontal, Spacing.xs)
                .accessibilityAddTraits(.isHeader)
            ProteinStrip(content: content, today: today, open: open)
                .hubCard()
            if content.previous.isEmpty {
                Text(MealsCopy.string("meals.previous.empty"))
                    .font(.hub.rowContext)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Spacing.xs)
            } else {
                rows
            }
        }
    }

    private var rows: some View {
        let shown = showsAll ? content.previous : Array(content.previous.prefix(collapsedCount))
        return VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, summary in
                if index > 0 {
                    Divider().padding(.leading, Spacing.cardPadding)
                }
                DaySummaryRow(summary: summary, content: content, today: today) { open(summary.date) }
            }
            if content.previous.count > collapsedCount, !showsAll {
                Divider().padding(.leading, Spacing.cardPadding)
                Button {
                    withAnimation(HubMotion.spring) { showsAll = true }
                } label: {
                    Text(CommonCopy.seeAll(content.previous.count))
                        .font(.hub.rowTitle)
                        .foregroundStyle(Color.hub.tint)
                        .frame(maxWidth: .infinity, minHeight: HubSize.touchTarget, alignment: .leading)
                        .padding(.horizontal, Spacing.cardPadding)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .background(Color.hubSecondaryGroupedBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
    }
}

/// "lun. 23 nov." over "4 repas · 112 g prot · 2 380 kcal", with a mini gauge per target.
private struct DaySummaryRow: View {
    let summary: MealDaySummary
    let content: MealsDayContent
    let today: LocalDay
    let open: () -> Void
    @ScaledMetric(relativeTo: .body) private var gaugeWidth: CGFloat = 44

    var body: some View {
        Button(action: open) {
            HStack(spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title)
                        .font(.hub.rowTitle)
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.hub.rowContext.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Spacing.s)
                VStack(alignment: .trailing, spacing: Spacing.xs + Spacing.xxs) {
                    if let protein = content.proteinGauge(for: summary) { BandGauge(protein, style: .mini) }
                    if let energy = content.energyGauge(for: summary) { BandGauge(energy, style: .mini) }
                }
                .frame(width: gaugeWidth)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, Spacing.cardPadding)
            .padding(.vertical, Spacing.rowVerticalRegular)
            .frame(minHeight: HubSize.touchTarget)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(spokenValue)
        .accessibilityAddTraits(.isButton)
    }

    private var title: String {
        summary.date == today.adding(days: -1)
            ? Formatters.dayTitle(summary.date, today: today)
            : Formatters.shortDay(summary.date, withMonth: true)
    }

    private var detail: String {
        MealsCopy.string(
            "meals.previous.row \(summary.meals) \(MealsCopy.number(summary.proteinG)) \(MealsCopy.number(summary.kcal))")
    }

    private var spokenValue: String {
        guard let protein = content.proteinGauge(for: summary)?.state.label, let energy = content.energyGauge(for: summary)?.state.label
        else { return detail }
        return detail + ". " + MealsCopy.string("meals.a11y.row_states \(protein) \(energy)")
    }
}

/// One bar per day for the seven days that end on the shown day, the band drawn across them.
private struct ProteinStrip: View {
    let content: MealsDayContent
    let today: LocalDay
    let open: (LocalDay) -> Void
    @ScaledMetric(relativeTo: .body) private var barHeight: CGFloat = 76
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(alignment: .firstTextBaseline) {
                Text(MealsCopy.string("meals.previous.strip"))
                    .font(.hub.cardTitle)
                Spacer(minLength: Spacing.s)
                if let band = content.proteinTarget {
                    Text(MealsCopy.band(Band(low: band.low, high: band.high), unit: .grams))
                        .font(.hub.meta)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .bottom, spacing: Spacing.s) {
                ForEach(content.strip) { day in
                    bar(day)
                }
            }
        }
    }

    private func bar(_ day: MealsDayContent.StripDay) -> some View {
        let gauge = content.proteinTarget.map { HubCore.Gauge(value: day.proteinG, band: $0) }
        // No target: the bars are measured against the week's highest.
        let fill = gauge?.fillFraction ?? day.proteinG / max(content.strip.map(\.proteinG).max() ?? 0, 1)
        let isShown = day.date == content.date
        let isFuture = day.date > today
        return Button {
            open(day.date)
        } label: {
            VStack(spacing: Spacing.xs) {
                GeometryReader { proxy in
                    let height = proxy.size.height
                    ZStack(alignment: .bottom) {
                        RoundedRectangle.hub(Radius.thumbnail).fill(.fill.quaternary)
                        if let gauge {
                            Rectangle()
                                .fill(Color.hub.gaugeBand)
                                .frame(height: height * (gauge.bandTo - gauge.bandFrom) / 100)
                                .offset(y: -height * gauge.bandFrom / 100)
                        }
                        if day.meals > 0 {
                            RoundedRectangle.hub(Radius.thumbnail)
                                .fill((gauge?.state.fillColor ?? Color.hub.domainMeals).gradient)
                                .frame(height: max(height * fill, Spacing.xs))
                        }
                    }
                    .clipShape(.rect(cornerRadius: Radius.thumbnail, style: .continuous))
                }
                .frame(height: barHeight)
                .overlay {
                    if isShown {
                        RoundedRectangle.hub(Radius.thumbnail + Spacing.xxs)
                            .strokeBorder(Color.hub.tint, lineWidth: 2)
                            .padding(-Spacing.xxs - 1)
                    }
                }
                Text(weekday(day.date))
                    .font(.caption.weight(isShown ? .bold : .regular))
                    .foregroundStyle(isShown ? Color.hub.tint : .secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
        .accessibilityLabel(Formatters.dayTitle(day.date, today: today))
        .accessibilityValue(
            day.meals > 0
                ? gauge.map { MealsCopy.string("meals.a11y.strip_day \(MealsCopy.grams(day.proteinG)) \($0.state.label)") } ?? MealsCopy.grams(day.proteinG)
                : MealsCopy.string("meals.a11y.strip_empty"))
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }

    private func weekday(_ day: LocalDay) -> String {
        let text = Formatters.shortDay(day)
        return String(text.prefix(1)).uppercased()
    }
}
