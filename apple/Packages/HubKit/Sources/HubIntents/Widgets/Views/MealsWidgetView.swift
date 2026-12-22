import HubCore
import HubDesign
import SwiftUI
import WidgetKit

/// "Repas" (DESIGN §11.3): the two band gauges of the day, "68 / 100 à 125 g", a "Photo"
/// button on medium, and the protein gauge on the Lock Screen.
public struct MealsWidgetView: View {
    let model: MealsModel
    let family: WidgetFamily

    public init(model: MealsModel, family: WidgetFamily) {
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
                case .accessoryCircular: circular
                case .accessoryInline: Label(proteinLine, systemImage: "fork.knife")
                #endif
                case .systemSmall: small
                default: medium
                }
            }
        }
        .widgetURL(HubLinks.meals(model.day))
        .widgetTypeCap(family)
    }

    private var header: some View {
        WidgetHeader(
            symbol: "fork.knife", title: WidgetCopy.string("widgets.meals.name"), color: .hub.domainMeals,
            stale: DataTimeStamp(dataTime: model.dataTime, now: model.now)
        ) {
            if model.meals > 0 || family != .systemSmall {
                Text(model.meals == 0 ? WidgetCopy.string("widgets.meals.none") : WidgetCopy.string("widgets.meals.count \(model.meals)"))
                    .font(.hub.meta)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    /// Richest first: both gauges under their names; the same closer together; both without
    /// the names (the units tell them apart); the protein gauge alone.
    private var column: some View {
        FittingStack(count: 4) { variant in
            VStack(alignment: .leading, spacing: 0) {
                header
                Spacer(minLength: variant == 0 ? Spacing.s : Spacing.xs)
                gauges(spacing: variant == 0 ? Spacing.m : Spacing.s, labels: variant < 2, energy: variant < 3)
            }
        }
    }

    private var small: some View { column }

    private var medium: some View {
        HStack(alignment: .top, spacing: Spacing.l) {
            column
            RowLink(destination: HubLinks.meals(model.day, new: .photo)) {
                VStack(spacing: Spacing.xs) {
                    Image(systemName: "camera.fill")
                        .font(.title2.weight(.semibold))
                    Text(WidgetCopy.string("widgets.meals.photo"))
                        .font(.hub.footnote.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: Spacing.jumbo * 2, maxHeight: .infinity)
                .callToAction(in: .rect(cornerRadius: Radius.card))
            }
            .accessibilityLabel(WidgetCopy.string("widgets.meals.photo.label"))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func gauges(spacing: CGFloat, labels: Bool, energy: Bool) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            GaugeLine(
                label: WidgetCopy.string("widgets.meals.protein"),
                value: WidgetCopy.string("widgets.meals.protein.value \(Int(model.proteinG.rounded()))"),
                target: model.proteinBand.map { WidgetCopy.string("widgets.meals.protein.band \(Int($0.low)) \(Int($0.high))") },
                shortTarget: model.proteinBand.map { WidgetCopy.string("widgets.meals.protein.band.short \(Int($0.low)) \(Int($0.high))") },
                gauge: model.protein,
                showsLabel: labels
            )
            if energy {
                GaugeLine(
                    label: WidgetCopy.string("widgets.meals.energy"),
                    value: WidgetCopy.string("widgets.meals.kcal.value \(Int(model.kcal.rounded()))"),
                    target: model.kcalBand.map { WidgetCopy.string("widgets.meals.kcal.band \(Int($0.low)) \(Int($0.high))") },
                    shortTarget: model.kcalBand.map { WidgetCopy.string("widgets.meals.kcal.band.short \(Int($0.low)) \(Int($0.high))") },
                    gauge: model.energy,
                    showsLabel: labels
                )
            }
        }
    }

    private var proteinLine: String {
        guard let band = model.proteinBand else { return WidgetCopy.string("widgets.meals.protein.value \(Int(model.proteinG.rounded()))") }
        return WidgetCopy.string("widgets.meals.protein.inline \(Int(model.proteinG.rounded())) \(Int(band.low)) \(Int(band.high))")
    }

    #if os(iOS)
    private var circular: some View {
        // No target: a full ring around the figure.
        let top = model.proteinBand.map { $0.high * HubCore.Gauge.headroom } ?? max(model.proteinG, 1)
        return SwiftUI.Gauge(value: min(model.proteinG, top), in: 0...top) {
            Image(systemName: "fork.knife")
        } currentValueLabel: {
            Text(Int(model.proteinG.rounded()), format: .number)
                .font(.hub.number(.body, weight: .bold))
        }
        .gaugeStyle(.accessoryCircular)
        .widgetAccentable()
        .accessibilityLabel(proteinLine)
    }
    #endif
}

/// "Protéines  64 / 100 à 125 g" over its band gauge. When the line does not fit, the target
/// shortens to "100–125 g", then goes under the value.
struct GaugeLine: View {
    let label: String
    let value: String
    let target: String?
    let shortTarget: String?
    let gauge: HubCore.Gauge?
    var showsLabel = true

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if showsLabel {
                Text(label)
                    .font(.hub.meta)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xxs) {
                    valueText
                    targetText(target)
                }
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                    valueText
                    targetText(shortTarget)
                }
                VStack(alignment: .leading, spacing: 0) {
                    valueText
                    targetText(shortTarget)
                }
            }
            if let gauge {
                BandGauge(gauge, style: .mini)
                    .widgetAccentable()
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["\(label), \(value)", target, gauge?.state.label].compactMap { $0 }.joined(separator: ", "))
    }

    private var valueText: some View {
        Text(value)
            .font(.hub.number(.headline, weight: .bold))
            .foregroundStyle(gauge?.state == .within ? Color.hub.statusOkText : Color.primary)
            .lineLimit(1)
            .fixedSize()
    }

    @ViewBuilder private func targetText(_ text: String?) -> some View {
        if let text {
            Text(text)
                .font(.hub.meta)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}
