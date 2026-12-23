import SwiftUI

/// The two places of the app (DESIGN §2). HubCore's `Space` maps onto it one to one.
public enum SpaceKind: String, CaseIterable, Hashable, Sendable {
    case pro, perso

    public var name: String {
        switch self {
        case .pro: CommonCopy.string("scope.pro")
        case .perso: CommonCopy.string("scope.perso")
        }
    }
}

/// The scope of the shared screens: "Tout | Pro | Perso".
public enum ScopeKind: String, CaseIterable, Hashable, Sendable {
    case all, pro, perso

    public var name: String {
        switch self {
        case .all: CommonCopy.string("scope.all")
        case .pro: CommonCopy.string("scope.pro")
        case .perso: CommonCopy.string("scope.perso")
        }
    }

    public var space: SpaceKind? {
        switch self {
        case .all: nil
        case .pro: .pro
        case .perso: .perso
        }
    }

    /// Perso screens get SF Rounded titles and the warm wash.
    public var isPerso: Bool { self == .perso }
}

/// The item's space next to the age, in Tout scope: its name, or in a widget, where a word has no
/// room, a 6 pt filled square (Pro) or circle (Perso).
public struct SpaceMarker: View {
    public enum Style: Sendable {
        case name, shape
    }

    let space: SpaceKind
    let style: Style
    @ScaledMetric(relativeTo: .caption) private var size = HubSize.dot

    public init(_ space: SpaceKind, style: Style = .name) {
        self.space = space
        self.style = style
    }

    public var body: some View {
        switch style {
        case .name:
            Text(space.name)
                .font(.caption)
                .foregroundStyle(Color.hub.rowSecondary)
                .fixedSize()
        case .shape:
            Group {
                switch space {
                case .pro: RoundedRectangle(cornerRadius: size * 0.18, style: .continuous).fill(.secondary)
                case .perso: Circle().fill(.secondary)
                }
            }
            .frame(width: size, height: size)
            .accessibilityElement()
            .accessibilityLabel(space.name)
        }
    }
}
