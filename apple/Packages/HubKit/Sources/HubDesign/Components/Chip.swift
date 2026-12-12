import HubCore
import SwiftUI

/// A capsule label: metadata, labels, hosts, filters (DESIGN §12.3: capsule, footnote).
public struct Chip: View {
    public enum Tone: Hashable, Sendable {
        /// `quaternarySystemFill` and secondary text: dates, counts, labels.
        case neutral
        /// The tint at low strength: in-app links, the selected filter's twin.
        case tint
        /// A status, with its symbol and its text token.
        case status(ItemStatus)
        /// A domain colour on the symbol only; the text stays secondary.
        case domain(Color)
    }

    public enum Size: Sendable {
        /// Footnote, 6 × 10 pt padding.
        case regular
        /// Caption, for host capsules and PR numbers inside rows.
        case small
    }

    let title: String
    let symbol: String?
    let tone: Tone
    let size: Size
    let monospaced: Bool
    let truncation: Text.TruncationMode
    let wrapsAtAccessibilitySizes: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize

    /// `truncation: .middle` for a branch name or a path (DESIGN §12.2); titles cut at the tail.
    /// `wrapsAtAccessibilitySizes` lets a chip whose whole text matters (a date, a repo) wrap
    /// instead of truncating at the accessibility text sizes.
    public init(
        _ title: String,
        symbol: String? = nil,
        tone: Tone = .neutral,
        size: Size = .regular,
        monospaced: Bool = false,
        truncation: Text.TruncationMode = .tail,
        wrapsAtAccessibilitySizes: Bool = false
    ) {
        self.title = title
        self.symbol = symbol
        self.tone = tone
        self.size = size
        self.monospaced = monospaced
        self.truncation = truncation
        self.wrapsAtAccessibilitySizes = wrapsAtAccessibilitySizes
    }

    private var wraps: Bool { wrapsAtAccessibilitySizes && typeSize.isAccessibilitySize }

    /// A capsule; a wrapped chip keeps rounded corners instead of growing round ends.
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: wraps ? 12 : .greatestFiniteMagnitude, style: .continuous)
    }

    public var body: some View {
        HStack(spacing: size == .small ? 3 : Spacing.xs) {
            if let symbol {
                Image(systemName: symbol)
                    .symbolRenderingMode(isStatus ? .monochrome : .hierarchical)
                    .foregroundStyle(symbolColor)
                    .imageScale(.small)
            }
            Text(title)
                .monospaced(monospaced)
                .lineLimit(wraps ? nil : 1)
                .truncationMode(truncation)
                .fixedSize(horizontal: false, vertical: wraps)
        }
        .font(size == .small ? .caption.weight(.medium) : .hub.chip)
        .foregroundStyle(textColor)
        .padding(.vertical, size == .small ? 2 : 5)
        .padding(.horizontal, size == .small ? 7 : 10)
        .background(fill, in: shape)
        .overlay {
            if contrast == .increased {
                shape.strokeBorder(textColor.opacity(0.6), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var textColor: Color {
        switch tone {
        case .neutral, .domain: .secondary
        case .tint: .hub.tint
        case .status(let status): Self.isQuiet(status) ? Self.quietText : status.textColor
        }
    }

    /// Secondary text on a grey capsule fell to 3:1; a lighter fill and a darker label keep the
    /// quiet states at 4.5:1 (DESIGN §14), checked by `TokenTests`.
    static let quietTextOpacity = 0.72
    static let quietFillOpacity = 0.06
    static var quietText: Color { .primary.opacity(quietTextOpacity) }

    static func isQuiet(_ status: ItemStatus) -> Bool {
        status.work == .idle
    }

    private var isStatus: Bool {
        if case .status = tone { return true }
        return false
    }

    private var symbolColor: Color {
        switch tone {
        case .neutral: .secondary
        case .tint: .hub.tint
        // An amber symbol on an amber-tinted capsule loses its shape: it takes the text tone.
        case .status(let status): status.work == .needsYou ? status.textColor : status.color
        case .domain(let color): color
        }
    }

    private var fill: AnyShapeStyle {
        if contrast == .increased { return AnyShapeStyle(.clear) }
        switch tone {
        case .neutral, .domain: return AnyShapeStyle(.fill.quaternary)
        case .tint: return AnyShapeStyle(Color.hub.tint.opacity(0.12))
        case .status(let status):
            if Self.isQuiet(status) { return AnyShapeStyle(Color.primary.opacity(Self.quietFillOpacity)) }
            return AnyShapeStyle(status.color.opacity(status.work == .needsYou ? 0.18 : 0.12))
        }
    }
}

/// A filter chip that toggles: tint fill when on (the tint is the only colour on controls).
public struct FilterChip: View {
    let title: String
    let symbol: String?
    @Binding var isOn: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    public init(_ title: String, symbol: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.symbol = symbol
        _isOn = isOn
    }

    public var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: Spacing.xs) {
                if let symbol { Image(systemName: symbol).imageScale(.small) }
                Text(title).lineLimit(1)
            }
            .font(.hub.chip.weight(isOn ? .semibold : .regular))
            .foregroundStyle(isOn ? AnyShapeStyle(Color.hub.onTint) : AnyShapeStyle(.primary))
            .padding(.vertical, 7)
            .padding(.horizontal, 12)
            .background(isOn ? AnyShapeStyle(Color.hub.tint) : AnyShapeStyle(.fill.tertiary), in: .capsule)
            .overlay {
                if contrast == .increased && !isOn { Capsule().strokeBorder(.secondary, lineWidth: 1) }
            }
            .frame(minHeight: HubSize.touchTarget)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isOn)
        .animation(HubMotion.spring, value: isOn)
    }
}

/// Lays chips out in lines that wrap, so French never truncates a chip (DESIGN §14).
public struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    public init(spacing: CGFloat = Spacing.s, lineSpacing: CGFloat = Spacing.s) {
        self.spacing = spacing
        self.lineSpacing = lineSpacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = measure(subviews[index], width: bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = measure(subviews[index], width: width)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }

    /// A subview's natural size, clamped to the container so a chip wider than the line
    /// truncates inside it instead of overflowing.
    private func measure(_ subview: LayoutSubview, width: CGFloat) -> CGSize {
        let natural = subview.sizeThatFits(.unspecified)
        guard width.isFinite, natural.width > width else { return natural }
        return subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }
}
