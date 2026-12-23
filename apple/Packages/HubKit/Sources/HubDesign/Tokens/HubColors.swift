import SwiftUI

/// Every colour token of DESIGN §12.1. Views read `Color.hub.<token>`, never a hex value.
public struct HubColors: Sendable {
    public enum Token: String, CaseIterable, Sendable {
        case tint, onTint
        case rowSecondary
        case statusAttention, statusAttentionText, statusPending, statusPendingText, statusOk, statusOkText
        case phaseWorkStart, phaseWorkEnd, phaseRestStart, phaseRestEnd, phasePrepareStart, phasePrepareEnd
        case runnerBackground, runnerText
        case domainSport, domainMeals, domainRecipes, domainGuides, domainReminders, domainHandoffs
        case assistantFill, assistantText
        case washPerso
        case gaugeBand
        case timerAlarm
        case brandIndigoTop, brandIndigoBottom, brandLine, brandLineEnd, brandApex, brandApexHighlight
    }

    public func color(_ token: Token) -> Color {
        Color(token.rawValue, bundle: .module)
    }

    public var tint: Color { color(.tint) }
    /// Text and symbols on a tint fill: white in light, a deep indigo in dark and increased
    /// contrast, where white on the lighter tint falls under 4.5:1.
    public var onTint: Color { color(.onTint) }

    public var statusAttention: Color { color(.statusAttention) }
    /// Text in a "needs you" state: `#FF3B30` on white is about 3.5:1, this is above 4.5:1.
    public var statusAttentionText: Color { color(.statusAttentionText) }
    public var statusPending: Color { color(.statusPending) }
    public var statusPendingText: Color { color(.statusPendingText) }
    public var statusOk: Color { color(.statusOk) }
    public var statusOkText: Color { color(.statusOkText) }
    public var statusQuiet: Color { .secondary }

    /// The second line of a row. On white the system's secondary label is about 4:1; this is
    /// above 4.5:1 (DESIGN §14). The Mac keeps the system's: it turns white on a selected row.
    public var rowSecondary: Color {
        #if os(iOS)
        color(.rowSecondary)
        #else
        .secondary
        #endif
    }

    public var runnerBackground: Color { color(.runnerBackground) }
    public var runnerText: Color { color(.runnerText) }

    public var domainSport: Color { color(.domainSport) }
    public var domainMeals: Color { color(.domainMeals) }
    public var domainRecipes: Color { color(.domainRecipes) }
    public var domainGuides: Color { color(.domainGuides) }
    public var domainReminders: Color { color(.domainReminders) }
    public var domainHandoffs: Color { color(.domainHandoffs) }

    public var assistantFill: Color { color(.assistantFill) }
    public var assistantText: Color { color(.assistantText) }

    public var washPerso: Color { color(.washPerso) }

    public var gaugeBand: Color { color(.gaugeBand) }
    /// `secondaryLabel`, or `label` under Increase Contrast (DESIGN §12.1).
    public var gaugeUnder: Color { .secondaryUnlessHighContrast }
    public var gaugeOver: Color { statusPending }

    public var timerAlarm: Color { color(.timerAlarm) }

    public var brandIndigoTop: Color { color(.brandIndigoTop) }
    public var brandIndigoBottom: Color { color(.brandIndigoBottom) }
    public var brandLine: Color { color(.brandLine) }
    public var brandLineEnd: Color { color(.brandLineEnd) }
    public var brandApex: Color { color(.brandApex) }
    public var brandApexHighlight: Color { color(.brandApexHighlight) }

    /// The icon's tile, top to bottom: indigo in light, near black in dark.
    public var brandTile: Gradient { Gradient(colors: [brandIndigoTop, brandIndigoBottom]) }
    /// The icon's line: white in light, lavender in dark, lit from the top.
    public var brandLineGradient: Gradient { Gradient(colors: [brandLine, brandLineEnd]) }
    /// The apex dot, lit from the top.
    public var brandApexGradient: Gradient { Gradient(colors: [brandApexHighlight, brandApex]) }

    public var phaseWork: Gradient { Gradient(colors: [color(.phaseWorkStart), color(.phaseWorkEnd)]) }
    public var phaseRest: Gradient { Gradient(colors: [color(.phaseRestStart), color(.phaseRestEnd)]) }
    public var phasePrepare: Gradient { Gradient(colors: [color(.phasePrepareStart), color(.phasePrepareEnd)]) }

    /// The effort scale of DESIGN §12.1: a hue from green (1) to red (10).
    public func effort(_ value: Int) -> Color {
        let palette = EffortPalette(value: value)
        return Color.dynamic(
            light: palette.color(lightness: 0.40),
            dark: palette.color(lightness: 0.52),
            highContrastLight: palette.color(lightness: 0.32),
            highContrastDark: palette.color(lightness: 0.60)
        )
    }

    /// The effort track's gradient, from 1 to 10.
    public var effortTrack: Gradient {
        Gradient(colors: (1...10).map(effort))
    }
}

extension Color {
    public static var hub: HubColors { HubColors() }
}

/// HSL maths behind `effort(n)`, kept apart so it can be tested without a view.
public struct EffortPalette: Sendable, Equatable {
    public let value: Int

    public init(value: Int) {
        self.value = min(max(value, 1), 10)
    }

    /// `h = 140 − (n − 1) × 140 / 9`.
    public var hue: Double { 140 - Double(value - 1) * 140 / 9 }

    public func rgb(lightness: Double, saturation: Double = 0.70) -> (red: Double, green: Double, blue: Double) {
        let chroma = (1 - abs(2 * lightness - 1)) * saturation
        let sector = hue / 60
        let second = chroma * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1))
        let (r, g, b): (Double, Double, Double) = switch sector {
        case ..<1: (chroma, second, 0)
        case ..<2: (second, chroma, 0)
        case ..<3: (0, chroma, second)
        case ..<4: (0, second, chroma)
        case ..<5: (second, 0, chroma)
        default: (chroma, 0, second)
        }
        let match = lightness - chroma / 2
        return (r + match, g + match, b + match)
    }

    func color(lightness: Double) -> PlatformColor {
        let c = rgb(lightness: lightness)
        return PlatformColor(red: c.red, green: c.green, blue: c.blue, alpha: 1)
    }
}
