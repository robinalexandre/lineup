import HubCore
import HubDesign
import SwiftUI
import WidgetKit

/// The kicker of every widget: a domain symbol and a name, with an optional trailing word.
///
/// When the data is older than an hour its time takes the trailing slot (DESIGN §11.3). The
/// trailing word is the first thing dropped when the line does not fit.
struct WidgetHeader<Trailing: View>: View {
    let symbol: String
    let title: String
    let color: Color
    let stale: DataTimeStamp?
    let trailing: Trailing

    init(symbol: String, title: String, color: Color, stale: DataTimeStamp? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.symbol = symbol
        self.title = title
        self.color = color
        self.stale = stale?.isStale == true ? stale : nil
        self.trailing = trailing()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(showsTitle: true, showsTrailing: true)
            if stale != nil {
                line(showsTitle: false, showsTrailing: true)
            }
            line(showsTitle: true, showsTrailing: false)
        }
        .font(.hub.kicker)
    }

    private func line(showsTitle: Bool, showsTrailing: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(color)
                .widgetAccentable()
                .accessibilityHidden(true)
            if showsTitle {
                Text(title)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Spacing.xs)
            if showsTrailing {
                if let stale {
                    stale
                } else {
                    trailing
                }
            }
        }
    }
}

extension WidgetHeader where Trailing == EmptyView {
    init(symbol: String, title: String, color: Color, stale: DataTimeStamp? = nil) {
        self.init(symbol: symbol, title: title, color: color, stale: stale) { EmptyView() }
    }
}

/// "14:32": the data time, shown only when it is older than an hour (DESIGN §11.3).
struct DataTimeStamp: View {
    let dataTime: Date?
    let now: Date

    static let staleAfter: TimeInterval = 3600

    var isStale: Bool {
        guard let dataTime else { return false }
        return now.timeIntervalSince(dataTime) > Self.staleAfter
    }

    var body: some View {
        if let dataTime, isStale {
            Label {
                Text(RelativeAge().clock(dataTime))
            } icon: {
                Image(systemName: "clock.arrow.circlepath")
            }
            .labelStyle(.titleAndIcon)
            .font(.hub.meta)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .accessibilityLabel(WidgetCopy.string("widgets.data_time \(RelativeAge().clock(dataTime))"))
        }
    }
}

/// The scope a configured widget shows, as the space marker does: a square for Pro, a circle
/// for Perso, nothing for Tout.
struct ScopeBadge: View {
    let scope: Scope

    var body: some View {
        if let space = scope.space {
            HStack(spacing: Spacing.xs) {
                SpaceMarker(space == .pro ? .pro : .perso, style: .shape)
                Text(space == .pro ? CommonCopy.string("scope.pro") : CommonCopy.string("scope.perso"))
            }
            .font(.hub.meta)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
        }
    }
}

/// "Appaire l'app" and "Données indisponibles" (DESIGN §10, §11.3).
struct WidgetUnavailableView: View {
    let availability: WidgetAvailability
    let family: WidgetFamily

    var body: some View {
        switch family {
        #if os(iOS)
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: availability == .unpaired ? "link" : "icloud.slash")
                    .font(.title3.weight(.semibold))
            }
            .accessibilityLabel(title)
        case .accessoryInline:
            Label(title, systemImage: availability == .unpaired ? "link" : "icloud.slash")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 0) {
                Label(title, systemImage: availability == .unpaired ? "link" : "icloud.slash")
                    .font(.headline)
                    .widgetAccentable()
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        #endif
        default:
            VStack(alignment: family == .systemSmall ? .leading : .center, spacing: Spacing.s) {
                if availability == .unpaired {
                    LineupMark()
                        .frame(width: Spacing.xxxl, height: Spacing.xxxl)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "icloud.slash")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                if family == .systemSmall { Spacer(minLength: 0) }
                Text(title)
                    .font(.hub.cardTitle)
                    .multilineTextAlignment(family == .systemSmall ? .leading : .center)
                Text(detail)
                    .font(.hub.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(family == .systemSmall ? .leading : .center)
                    .lineLimit(3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: family == .systemSmall ? .topLeading : .center)
            .accessibilityElement(children: .combine)
        }
    }

    private var title: String {
        switch availability {
        case .unpaired: WidgetCopy.string("widgets.unpaired.title")
        case .turnedOff: WidgetCopy.string("widgets.turned_off.title")
        case .ready, .unavailable: WidgetCopy.string("widgets.unavailable.title")
        }
    }

    private var detail: String {
        switch availability {
        case .unpaired: WidgetCopy.string("widgets.unpaired.detail")
        case .turnedOff: WidgetCopy.string("widgets.turned_off.detail")
        case .ready, .unavailable: WidgetCopy.string("widgets.unavailable.detail")
        }
    }
}

extension EnvironmentValues {
    /// Set by the snapshot tests: `ImageRenderer` on the Mac cannot draw a `Link`, so rows are
    /// drawn without theirs.
    @Entry public var widgetSnapshot = false
}

/// A row's link to its item; the plain row in a snapshot.
struct RowLink<Label: View>: View {
    let destination: URL
    @ViewBuilder let label: Label
    @Environment(\.widgetSnapshot) private var snapshot

    var body: some View {
        if snapshot {
            label
        } else {
            Link(destination: destination) { label }
        }
    }
}

extension View {
    /// A widget has a fixed size: text grows up to xxxLarge, xxLarge on the small tile.
    /// Past that, the layouts drop secondary content (`FittingStack`) rather than cut words.
    func widgetTypeCap(_ family: WidgetFamily) -> some View {
        dynamicTypeSize(...(family == .systemSmall ? DynamicTypeSize.xxLarge : .xxxLarge))
    }
}

/// The richest layout that fits the tile's height: `variant(0)` first, then each sparser one
/// down to `variant(count - 1)`, which is shown whatever happens. Lists use it to show as
/// many rows as the tile holds, whatever its size and the text size.
struct FittingStack<Content: View>: View {
    let count: Int
    @ViewBuilder let variant: (Int) -> Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach(0..<max(1, count), id: \.self) { index in
                variant(index)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The row counts a list tries, most first: `[6, 5, …, 1]`, or `[0]` with nothing to show.
enum WidgetRows {
    static func candidates(upTo limit: Int, available: Int) -> [Int] {
        let top = min(limit, available)
        return top <= 0 ? [0] : Array((1...top).reversed())
    }
}

/// The elevated background of a widget tile: the grouped card colour on iOS, the window's on
/// the Mac desktop.
public struct WidgetTileBackground: View {
    public init() {}

    public var body: some View {
        #if os(iOS)
        Color.hubSecondaryGroupedBackground
        #else
        Rectangle().fill(.background)
        #endif
    }
}

/// One row of the À traiter widget, in the grammar of `ItemRow` at widget density.
struct WidgetItemRow: View {
    let item: WidgetItem
    let showsSpace: Bool
    let now: Date

    @Environment(\.widgetRenderingMode) private var renderingMode

    /// A reminder's checkbox sits beside the row's link, as its own button and its own
    /// VoiceOver element; any other row is one link.
    var body: some View {
        if let id = item.reminderID {
            HStack(alignment: .center, spacing: Spacing.s) {
                ReminderCheckbox(reminderID: id, title: item.title)
                RowLink(destination: item.link) { details }
            }
        } else {
            RowLink(destination: item.link) {
                HStack(alignment: .center, spacing: Spacing.s) {
                    StatusGlyph(item.status)
                        .widgetAccentable()
                        .accessibilityHidden(true)
                    details
                }
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                if item.isUnread {
                    UnreadDot().accessibilityHidden(true)
                }
                Text(item.title)
                    .font(.subheadline.weight(item.isUnread ? .semibold : .regular))
                    .lineLimit(1)
                    .privacySensitive(item.isPrivate)
                Spacer(minLength: Spacing.xs)
                if let at = item.at {
                    Text(RelativeAge().compact(at, now: now))
                        .font(.hub.meta)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            HStack(spacing: Spacing.xs) {
                context
                    .font(.caption)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if showsSpace {
                    SpaceMarker(item.space == .pro ? .pro : .perso, style: .shape)
                }
            }
        }
        // A `Link` tints its label; rows keep the text colours of `ItemRow`.
        .foregroundStyle(Color.primary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var context: Text {
        var parts: [Text] = []
        if let ref = item.ref, !ref.isEmpty {
            parts.append(Text(ref).font(.caption.monospaced()).foregroundStyle(.secondary))
        }
        if !item.reason.isEmpty {
            let color: Color = renderingMode == .fullColor ? item.status.textColor : .secondary
            parts.append(Text(item.reason).foregroundStyle(color))
        }
        guard var text = parts.first else { return Text(verbatim: "") }
        for part in parts.dropFirst() {
            text = Text("\(text)\(Text(verbatim: " · ").foregroundStyle(.secondary))\(part)")
        }
        return text
    }

    private var accessibilityText: String {
        [item.status.word, item.title, item.ref ?? "", item.reason, item.at.map { RelativeAge().spoken($0, now: now) } ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}

/// The interactive "Fait" of a reminder row (DESIGN §11.3): runs `CompleteReminderButtonIntent`
/// in the widget's process, without opening the app.
///
/// The circle stays 20 pt, but the button answers on a 44 pt wide band the height of the row,
/// reaching into the tile's margin, so a near miss does not open the app instead.
struct ReminderCheckbox: View {
    let reminderID: String
    let title: String
    @ScaledMetric(relativeTo: .subheadline) private var size: CGFloat = HubSize.statusGlyph

    @Environment(\.widgetSnapshot) private var snapshot

    var body: some View {
        if snapshot {
            circle
        } else {
            Button(intent: CompleteReminderButtonIntent(reminderID: reminderID, title: title)) { circle }
                .buttonStyle(.plain)
                .accessibilityLabel(WidgetCopy.string("widgets.reminder.done \(title)"))
        }
    }

    private var circle: some View {
        let reach = max(0, HubSize.touchTarget - size - Spacing.s)
        return Circle()
            .strokeBorder(Color.hub.domainReminders, lineWidth: 1.5)
            .frame(width: size, height: size)
            .widgetAccentable()
            .padding(.leading, reach)
            .padding(.trailing, Spacing.s)
            .padding(.vertical, Spacing.s)
            .contentShape(.rect)
            .padding(.leading, -reach)
            .padding(.trailing, -Spacing.s)
            .padding(.vertical, -Spacing.s)
    }
}

/// The filled call to action of a widget ("Photo", the round play button). In full colour it
/// is white on the tint; on a tinted or clear Home Screen and on the Mac's vibrant desktop the
/// system flattens each group to one colour, so the glyph takes the accent and the shape
/// becomes a faint plate behind it instead (DESIGN §11.3). A second action beside it, not
/// prominent, is the tint on a pale plate, as the composer's microphone.
struct CallToActionStyle<S: InsettableShape>: ViewModifier {
    let shape: S
    var isProminent = true
    @Environment(\.widgetRenderingMode) private var renderingMode

    func body(content: Content) -> some View {
        if renderingMode == .fullColor {
            content
                .foregroundStyle(isProminent ? Color.hub.onTint : Color.hub.tint)
                .background(isProminent ? Color.hub.tint : Color.hub.tint.opacity(0.14), in: shape)
        } else {
            content
                .foregroundStyle(Color.primary)
                .widgetAccentable()
                .background(shape.fill(Color.primary.opacity(0.16)))
                .overlay(shape.strokeBorder(Color.primary.opacity(0.35), lineWidth: 1))
        }
    }
}

extension View {
    func callToAction(in shape: some InsettableShape, isProminent: Bool = true) -> some View {
        modifier(CallToActionStyle(shape: shape, isProminent: isProminent))
    }
}
