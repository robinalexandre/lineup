import HubCore
import HubDesign
import SwiftUI
import WidgetKit

/// "À traiter" (DESIGN §11.3): the count and the sentence, then as many rows as the tile holds
/// (up to 3 or 6), and on the Lock Screen the count with its tone ring, "2 PR à traiter" and
/// the inline line.
public struct AttentionWidgetView: View {
    let model: AttentionModel
    let family: WidgetFamily

    public init(model: AttentionModel, family: WidgetFamily) {
        self.model = model
        self.family = family
    }

    public var body: some View {
        Group {
            if model.availability != .ready {
                WidgetUnavailableView(availability: model.availability, family: family)
            } else {
                content
            }
        }
        .widgetURL(HubLinks.today)
        .widgetTypeCap(family)
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .systemSmall: small
        case .systemMedium: list(upTo: 3)
        case .systemLarge, .systemExtraLarge: list(upTo: 6)
        #if os(iOS)
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        #endif
        default: small
        }
    }

    private var stamp: DataTimeStamp { DataTimeStamp(dataTime: model.dataTime, now: model.now) }

    // MARK: System families

    /// Richest first: the header, the count, its caption and the footnote; then without the
    /// footnote; then without the header.
    private var small: some View {
        FittingStack(count: 3) { variant in
            VStack(alignment: .leading, spacing: 0) {
                if variant < 2 {
                    WidgetHeader(symbol: "tray.full", title: WidgetCopy.string("widgets.attention.name"), color: .hub.tint, stale: stamp) {
                        ScopeBadge(scope: model.scope)
                    }
                }
                Spacer(minLength: Spacing.s)
                if model.count == 0 {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.hub.number(.largeTitle, weight: .bold))
                        .foregroundStyle(Color.hub.statusOk)
                        .widgetAccentable()
                        .accessibilityHidden(true)
                    Text(WidgetCopy.sentence(0))
                        .font(.system(.headline, design: .rounded, weight: .bold))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Spacing.xs)
                } else {
                    Text(model.count, format: .number)
                        .font(.hub.number(.largeTitle, weight: .bold))
                        .contentTransition(.numericText(value: Double(model.count)))
                        .widgetAccentable()
                    Text(WidgetCopy.countCaption(model.count))
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if variant == 0 {
                    footnote
                        .padding(.top, Spacing.xs)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(smallAccessibilityLabel)
    }

    /// Under the count: the split by space in Tout ("■ 10 Pro ● 3 Perso", or "■ 10 ● 3" when
    /// the words do not fit), else the next reminder.
    @ViewBuilder
    private var footnote: some View {
        if model.count > 0, model.scope == .all, model.proCount > 0, model.persoCount > 0 {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.s) {
                    spaceCount(.pro, model.proCount, named: true)
                    spaceCount(.perso, model.persoCount, named: true)
                }
                HStack(spacing: Spacing.s) {
                    spaceCount(.pro, model.proCount, named: false)
                    spaceCount(.perso, model.persoCount, named: false)
                }
            }
            .font(.hub.meta)
            .foregroundStyle(.secondary)
        } else if let upcoming = model.upcoming {
            Text(WidgetCopy.string("widgets.next_reminder \(WidgetCopy.when(upcoming.at, now: model.now))"))
                .font(.hub.meta)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func spaceCount(_ space: SpaceKind, _ count: Int, named: Bool) -> some View {
        HStack(spacing: Spacing.xs) {
            SpaceMarker(space, style: .shape)
            Text(named ? WidgetCopy.string("widgets.space_count \(count) \(space.name)") : "\(count)")
                .lineLimit(1)
                .fixedSize()
        }
    }

    private func list(upTo limit: Int) -> some View {
        let counts = WidgetRows.candidates(upTo: limit, available: model.rows.count)
        return FittingStack(count: counts.count) { variant in
            listBody(rows: counts[variant])
        }
    }

    private func listBody(rows limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                if family != .systemMedium, model.count > 0 {
                    Text(model.count, format: .number)
                        .font(.hub.number(.title, weight: .bold))
                        .widgetAccentable()
                }
                Text(family == .systemMedium ? WidgetCopy.headline(model.count) : WidgetCopy.countSentenceTail(model.count))
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: Spacing.xs)
                if stamp.isStale {
                    stamp.fixedSize()
                } else {
                    ScopeBadge(scope: model.scope).fixedSize()
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .padding(.bottom, family == .systemMedium ? Spacing.s : Spacing.m)

            if model.rows.isEmpty {
                clear
            } else {
                VStack(alignment: .leading, spacing: family == .systemMedium ? Spacing.s : Spacing.m) {
                    ForEach(model.rows.prefix(limit)) { item in
                        WidgetItemRow(item: item, showsSpace: model.scope == .all, now: model.now)
                    }
                }
                Spacer(minLength: family == .systemMedium ? 0 : Spacing.s)
                if family != .systemMedium {
                    largeFooter(hidden: model.count - min(limit, model.rows.count))
                }
            }
        }
    }

    private var clear: some View {
        VStack(spacing: Spacing.s) {
            Spacer(minLength: 0)
            Image(systemName: "checkmark.circle.fill")
                .font(.title.weight(.semibold))
                .foregroundStyle(Color.hub.statusOk)
                .widgetAccentable()
                .accessibilityHidden(true)
            if let upcoming = model.upcoming {
                Text(WidgetCopy.string("widgets.next_reminder \(WidgetCopy.when(upcoming.at, now: model.now))"))
                    .font(.hub.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else if let dataTime = model.dataTime {
                Text(WidgetCopy.string("widgets.checked_at \(RelativeAge().clock(dataTime))"))
                    .font(.hub.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }

    /// The large widget's foot: how many more, then one freshness stamp per source, side by
    /// side or stacked when they do not fit on one line.
    private func largeFooter(hidden: Int) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if hidden > 0 {
                Text(WidgetCopy.string("widgets.more \(hidden)"))
                    .font(.hub.footnote.weight(.semibold))
                    .foregroundStyle(Color.hub.tint)
                    .widgetAccentable()
            }
            if !model.sources.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.s) { sourceStamps }
                    VStack(alignment: .leading, spacing: Spacing.xxs) { sourceStamps }
                }
                .font(.hub.meta)
            }
        }
    }

    private var sourceStamps: some View {
        ForEach(model.sources) { stamp in
            HStack(spacing: Spacing.xxs) {
                if stamp.level == .aging || stamp.level == .stale {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.hub.statusPendingText)
                }
                Text(WidgetCopy.string("widgets.source_stamp \(WidgetCopy.sourceName(stamp.source)) \(RelativeAge().clock(stamp.at))"))
                    .foregroundStyle(stamp.level == .fresh ? Color.secondary : Color.hub.statusPendingText)
            }
            .lineLimit(1)
            .fixedSize()
        }
    }

    private var smallAccessibilityLabel: String {
        var parts = [WidgetCopy.sentence(model.count)]
        if let space = model.scope.space { parts.append(space == .pro ? CommonCopy.string("scope.pro") : CommonCopy.string("scope.perso")) }
        if model.count == 0, let upcoming = model.upcoming {
            parts.append(WidgetCopy.string("widgets.next_reminder \(WidgetCopy.when(upcoming.at, now: model.now))"))
        }
        if stamp.isStale, let dataTime = model.dataTime {
            parts.append(WidgetCopy.string("widgets.data_time \(RelativeAge().clock(dataTime))"))
        }
        return parts.joined(separator: ", ")
    }

    // MARK: Lock Screen

    #if os(iOS)
    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            Circle()
                .trim(from: 0, to: model.count == 0 ? 0 : 1)
                .stroke(style: StrokeStyle(lineWidth: Spacing.xs, lineCap: .round))
                .foregroundStyle(model.tone?.color ?? .secondary)
                .widgetAccentable()
                .padding(Spacing.xxs)
            VStack(spacing: 0) {
                Image(systemName: model.count == 0 ? "checkmark" : "tray.full")
                    .font(.caption.weight(.semibold))
                if model.count > 0 {
                    Text(model.count, format: .number)
                        .font(.hub.number(.title3, weight: .bold))
                        .minimumScaleFactor(0.6)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WidgetCopy.sentence(model.count))
    }

    /// The count, then the first row; when the data is older than an hour its time replaces
    /// the row's second line.
    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label {
                Text(model.scope == .pro && model.pullRequestCount == model.count
                    ? WidgetCopy.string("widgets.prs_to_handle \(model.pullRequestCount)")
                    : WidgetCopy.string("widgets.to_handle \(model.count)"))
            } icon: {
                Image(systemName: "tray.full")
            }
            .font(.headline)
            .widgetAccentable()
            if let first = model.rows.first {
                Text(first.title)
                    .font(.caption)
                    .lineLimit(1)
                    .privacySensitive(first.isPrivate)
                if stamp.isStale {
                    stamp.font(.caption)
                } else {
                    Text([first.ref, first.reason].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                Text(WidgetCopy.sentence(0))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                stamp.font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inline: some View {
        var text = WidgetCopy.string("widgets.to_handle \(model.count)")
        if let upcoming = model.upcoming {
            text += WidgetCopy.string("widgets.inline.next \(WidgetCopy.hour(upcoming.at))")
        }
        return Label(text, systemImage: "tray.full")
    }
    #endif
}

extension WidgetCopy {
    /// The large widget's header after its count: "choses t'attendent".
    static func countSentenceTail(_ count: Int) -> String {
        count == 0 ? headline(0) : countCaption(count)
    }

    /// The sentence as a header, without its full stop: "10 choses t'attendent".
    static func headline(_ count: Int) -> String {
        let text = sentence(count)
        return text.hasSuffix(".") ? String(text.dropLast()) : text
    }
}
