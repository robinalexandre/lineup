import HubCore
import HubDesign
import SwiftUI

/// A result of Recherche or the palette on the one row grammar (`ItemRow`, DESIGN §4.1): an
/// item with its status, or a verb with its symbol and what it understood.
struct SearchResultRow: View {
    let entry: PaletteEntry
    var density: RowDensity = .regular
    /// In Tout, each item says its space with the marker.
    var showsSpace = true

    @ScaledMetric(relativeTo: .body) private var symbolSlot = HubSize.statusGlyph + 4
    /// The Mac's age column, kept when a row has no date so the space markers line up.
    @ScaledMetric(relativeTo: .caption) private var ageColumn: CGFloat = 40

    var body: some View {
        if entry.item == nil, let preview = entry.preview {
            verbWithPreview(preview)
        } else if reservesAgeColumn {
            HStack(spacing: Spacing.s) {
                row(context: context, trailing: .none, space: nil)
                if let space = shownSpace { SpaceMarker(space) }
                Text(entry.date.map { RelativeAge().compact($0) } ?? "")
                    .font(.hub.meta)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .lineLimit(1)
                    .frame(minWidth: ageColumn, alignment: .trailing)
            }
            .accessibilityElement(children: .combine)
        } else {
            row(context: context, trailing: entry.date.map { .age($0) } ?? .none, space: shownSpace)
        }
    }

    private var shownSpace: SpaceKind? { showsSpace ? entry.space?.searchKind : nil }

    private var reservesAgeColumn: Bool {
        #if os(macOS)
        density == .compact
        #else
        false
        #endif
    }

    /// A verb's preview says what was understood; it sits right under the title and is never cut.
    private func verbWithPreview(_ preview: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            Image(systemName: entry.symbol ?? entry.group.symbol)
                .symbolRenderingMode(.hierarchical)
                .font(.body.weight(.medium))
                .foregroundStyle(entry.group.color)
                .frame(width: symbolSlot)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(entry.title)
                    .font(.hub.rowTitle)
                    .foregroundStyle(.primary)
                Text(preview)
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, density == .compact ? Spacing.rowVerticalCompact : Spacing.rowVerticalRegular)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func row(context: [ItemRow<EmptyView>.Part], trailing: ItemRow<EmptyView>.Trailing, space: SpaceKind?) -> some View {
        ItemRow(
            entry.title,
            titleLanguage: entry.isEnglish ? Locale.Language(identifier: "en") : nil,
            leading: leading,
            context: context,
            trailing: trailing,
            space: space,
            isUnread: entry.isUnread,
            density: density
        )
    }

    private var leading: ItemRow<EmptyView>.Leading {
        if let status = entry.status { return .status(status) }
        return .symbol(entry.symbol ?? entry.group.symbol, entry.group.color)
    }

    private var context: [ItemRow<EmptyView>.Part] {
        if let preview = entry.preview { return [.text(preview)] }
        var parts: [ItemRow<EmptyView>.Part] = []
        if let ref = entry.ref { parts.append(.ref(ref)) }
        parts += entry.context.map { .text($0) }
        return parts
    }
}

/// A session found in its transcript: the row, then the snippet with the matched words in bold
/// (the server's `«` `»` marks are never shown, DESIGN §6.7).
struct SessionHitRow: View {
    let result: SessionSearchResult
    var density: RowDensity = .regular
    var showsSpace = true
    @ScaledMetric(relativeTo: .body) private var glyphColumn = HubSize.statusGlyph + 4 + Spacing.m

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            ItemRow(
                result.session.displayTitle ?? SearchCopy.string("search.session.untitled"),
                leading: .symbol(SearchGroup.sessions.symbol, SearchGroup.sessions.color),
                context: context,
                trailing: result.session.lastAt.map { .age($0) } ?? .none,
                space: showsSpace ? result.session.space.searchKind : nil,
                density: density
            )
            if let hit = result.hits.first {
                Text(Self.highlighted(hit.snippet))
                    .font(.hub.rowContext)
                    .lineLimit(density == .compact ? 1 : 2)
                    .padding(.leading, glyphColumn)
                    .padding(.bottom, Spacing.xs)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var context: [ItemRow<EmptyView>.Part] {
        var parts: [ItemRow<EmptyView>.Part] = []
        if let place = result.session.place { parts.append(.ref(place)) }
        parts.append(.text(result.session.machine))
        if result.hits.count > 1 { parts.append(.text(SearchCopy.format("search.session.hits \(result.hits.count)"))) }
        return parts
    }

    static func highlighted(_ snippet: String) -> AttributedString {
        var text = AttributedString()
        for run in HighlightedText(marked: snippet).runs {
            var piece = AttributedString(run.text.replacingOccurrences(of: "\n", with: " "))
            if run.isMatch {
                piece.swiftUI.font = .hub.rowContext.weight(.semibold)
                piece.foregroundColor = .primary
            } else {
                piece.foregroundColor = .secondary
            }
            text += piece
        }
        return text
    }
}

/// A section header: the group's symbol in its colour, then its name and count.
struct SearchSectionHeader: View {
    let title: String
    var symbol: String?
    var color: Color = .secondary
    var count: Int?

    var body: some View {
        HStack(spacing: Spacing.xs + 2) {
            if let symbol {
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(color)
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            Text(title)
            if let count {
                Text(count, format: .number)
                    .font(.hub.number(.footnote))
                    .foregroundStyle(.tertiary)
            }
        }
        .hubSectionHeaderStyle()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
