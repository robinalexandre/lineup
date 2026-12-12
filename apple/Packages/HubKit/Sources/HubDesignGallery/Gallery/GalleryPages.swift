import HubDesign
import SwiftUI

/// A scrolling page of the gallery with titled groups.
struct GalleryPage<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.galleryAnchor) private var anchor

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xxxl) {
                    content
                    // A capture opened on a late group scrolls it to the top instead of
                    // stopping at the end of the page, so each group gets its own picture.
                    if anchor != nil {
                        Color.clear.frame(height: 1200)
                    }
                }
                .padding(.horizontal, margin)
                .padding(.vertical, Spacing.xl)
                .frame(maxWidth: 920, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Color.hubGroupedBackground)
            .task { await GalleryScroll.to(anchor, with: proxy) }
        }
    }

    private var margin: CGFloat {
        #if os(macOS)
        Spacing.macDetailMargin + Spacing.s
        #else
        Spacing.screenMargin
        #endif
    }
}

/// Opens a page on the group a capture asked for (`-GalleryAnchor`).
@MainActor
enum GalleryScroll {
    static func to(_ anchor: String?, with proxy: ScrollViewProxy) async {
        guard let anchor else { return }
        try? await Task.sleep(for: .milliseconds(300))
        proxy.scrollTo(anchor, anchor: .top)
    }
}

struct GalleryGroup<Content: View>: View {
    let title: String
    var note: String?
    var anchor: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: title).hubSectionHeaderStyle()
                if let note {
                    Text(verbatim: note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, Spacing.xs)
            content
        }
        .id(anchor ?? title)
    }
}

// MARK: - Identity

struct BrandPage: View {
    var body: some View {
        GalleryPage {
            BrandHero()
            GalleryGroup(title: "Brand", note: "Taken from the icon in apple/Branding. Brand colours dress the mark only; the tint carries the interface.") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Spacing.m, alignment: .top)], spacing: Spacing.m) {
                    BrandSwatch(name: "Tile", detail: "brandIndigoTop → Bottom · near black in dark", fill: AnyShapeStyle(LinearGradient(gradient: Color.hub.brandTile, startPoint: .top, endPoint: .bottom)))
                    BrandSwatch(name: "Line", detail: "brandLine → End · lavender in dark", fill: AnyShapeStyle(LinearGradient(gradient: Color.hub.brandLineGradient, startPoint: .top, endPoint: .bottom)), outlined: true)
                    BrandSwatch(name: "Apex", detail: "brandApexHighlight → brandApex", fill: AnyShapeStyle(LinearGradient(gradient: Color.hub.brandApexGradient, startPoint: .top, endPoint: .bottom)))
                    BrandSwatch(name: "Tint", detail: "#5856D6 · #7D7AFF · the interface", fill: AnyShapeStyle(Color.hub.tint))
                }
            }
            GalleryGroup(title: "Mark", note: "The tile follows the icon: indigo with a white line in light, near black with a lavender line in dark.", anchor: "mark") {
                FlowLayout(spacing: Spacing.xxl, lineSpacing: Spacing.l) {
                    LineupMark(style: .tile).frame(width: 88, height: 88)
                        .shadow(color: .black.opacity(0.22), radius: 12, y: 6)
                    LineupMark(style: .glyph).frame(width: 88, height: 88)
                    LineupMark(style: .tile).frame(width: 44, height: 44)
                    LineupMark(style: .glyph).frame(width: 44, height: 44)
                    LineupMark(style: .tile).frame(width: 28, height: 28)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .hubCard(radius: Radius.hero, padding: Spacing.xl)
            }
            GalleryGroup(title: "Principles", anchor: "principles") {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    principle("1", "Deux secondes pour la réponse.", "Aujourd'hui s'ouvre sur une phrase et cinq lignes au plus.")
                    principle("2", "Chaque chose a un état et une suite.", "Une seule grammaire de ligne, partout.")
                    principle("3", "Jamais la couleur seule.", "Un symbole et un mot pour chaque état.")
                    principle("4", "Les écritures sont instantanées.", "Une file d'envoi hors ligne et un toast pour annuler.")
                }
                .hubCard()
            }
        }
    }

    private func principle(_ number: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            Text(verbatim: number)
                .font(.hub.number(.headline))
                .foregroundStyle(Color.hub.tint)
                .frame(width: 22, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.hub.cardTitle)
                Text(verbatim: detail).font(.hub.rowContext).foregroundStyle(.secondary)
            }
        }
    }
}

struct BrandHero: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(gradient: Color.hub.brandTile, startPoint: .top, endPoint: .bottom)
            HeroLine()
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(verbatim: "Lineup")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .foregroundStyle(.white)
                Text(verbatim: "Tout ce qui t'attend, au même endroit.")
                    .font(.system(.title3, design: .rounded, weight: .medium))
                    .foregroundStyle(colorScheme == .dark ? Color.hub.brandLine : .white.opacity(0.88))
            }
            .padding(Spacing.xxl)
        }
        .frame(minHeight: 240)
        .clipShape(.rect(cornerRadius: Radius.hero, style: .continuous))
        .overlay {
            if colorScheme == .dark {
                RoundedRectangle.hub(Radius.hero).strokeBorder(Color.hub.brandLine.opacity(0.18), lineWidth: 1)
            }
        }
        .shadow(color: colorScheme == .dark ? Color.hub.brandLine.opacity(0.12) : Color.hub.brandIndigoBottom.opacity(0.3), radius: 20, y: 10)
        .accessibilityElement(children: .combine)
    }
}

/// The icon's line running across the hero card, its apex glowing.
struct HeroLine: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            // The flat water runs at mid-height, above the title, and the curl just meets the top edge.
            let side = proxy.size.height * 1.1
            let rect = CGRect(x: proxy.size.width - side * 0.86, y: -side * 0.3, width: side, height: side)
            let scale = side / 1024
            // The flat water starts past the card's leading edge, however wide the card is.
            let start = -rect.minX / scale - LineupLine.lineWidth
            ZStack {
                LineupLine(start: start)
                    .path(in: rect)
                    .stroke(LinearGradient(gradient: Color.hub.brandLineGradient, startPoint: .top, endPoint: .bottom),
                            style: StrokeStyle(lineWidth: LineupLine.lineWidth * scale, lineCap: .round, lineJoin: .round))
                    .mask(LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.5), .black], startPoint: .leading, endPoint: .trailing))
                    .shadow(color: colorScheme == .dark ? Color.hub.brandLine.opacity(0.35) : .black.opacity(0.2), radius: 14, y: colorScheme == .dark ? 0 : 8)
                Circle()
                    .fill(LinearGradient(gradient: Color.hub.brandApexGradient, startPoint: .top, endPoint: .bottom))
                    .frame(width: LineupLine.apexRadius * 2 * scale, height: LineupLine.apexRadius * 2 * scale)
                    .shadow(color: Color.hub.brandApex.opacity(0.7), radius: 14)
                    .position(x: rect.minX + LineupLine.apex.x * scale, y: rect.minY + LineupLine.apex.y * scale)
            }
        }
        .accessibilityHidden(true)
    }
}

struct BrandSwatch: View {
    let name: String
    let detail: String
    let fill: AnyShapeStyle
    var outlined = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            RoundedRectangle.hub(Radius.control)
                .fill(fill)
                .overlay { if outlined { RoundedRectangle.hub(Radius.control).strokeBorder(.separator) } }
                .frame(height: 64)
            Text(verbatim: name).font(.hub.cardTitle)
            Text(verbatim: detail).font(.caption).foregroundStyle(.secondary)
        }
        .hubCard(padding: Spacing.m)
    }
}

// MARK: - Colour

struct ColorPage: View {
    private let columns = [GridItem(.adaptive(minimum: 150), spacing: Spacing.m, alignment: .top)]

    var body: some View {
        GalleryPage {
            GalleryGroup(title: "Interaction", note: "The tint is the only colour on controls: buttons, links, selection, unread dot.") {
                HStack(spacing: Spacing.m) {
                    Swatch(token: .tint, name: "tint")
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        Button {} label: { Text(verbatim: "Fusionner").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent)
                            .foregroundStyle(Color.hub.onTint)
                        Button {} label: { Text(verbatim: "Acquitter").frame(maxWidth: .infinity) }
                            .buttonStyle(.bordered)
                        HStack(spacing: Spacing.s) {
                            UnreadDot()
                            Text(verbatim: "Non lue").font(.subheadline)
                            Spacer()
                            Text(verbatim: "Lien").font(.subheadline).foregroundStyle(Color.hub.tint).underline()
                        }
                    }
                    .hubCard()
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            GalleryGroup(title: "Status", note: "Five states, always with a symbol and a word. Text uses the darker text tokens, above 4.5:1.", anchor: "status") {
                LazyVGrid(columns: columns, spacing: Spacing.m) {
                    StatusSwatch(status: .attention, token: .statusPending, textToken: .statusPendingText)
                    StatusSwatch(status: .failed, token: .statusAttention, textToken: .statusAttentionText)
                    StatusSwatch(status: .running, token: .tint, textToken: nil)
                    StatusSwatch(status: .ready, token: .statusOk, textToken: .statusOkText)
                    StatusSwatch(status: .quiet, token: nil, textToken: nil)
                }
            }
            GalleryGroup(title: "Phases", note: "Gradients live in the ring, the Live Activity bar and the effort track only.", anchor: "phases") {
                HStack(spacing: Spacing.l) {
                    PhaseSample(name: "Travail", gradient: Color.hub.phaseWork, glow: Color.hub.color(.phaseWorkEnd), progress: 0.72)
                    PhaseSample(name: "Repos", gradient: Color.hub.phaseRest, glow: Color.hub.color(.phaseRestEnd), progress: 0.4)
                    PhaseSample(name: "Prêt ?", gradient: Color.hub.phasePrepare, glow: Color.hub.color(.phasePrepareEnd), progress: 0.9)
                }
                .frame(maxWidth: .infinity)
                .padding(Spacing.xl)
                .background(Color.hub.runnerBackground, in: .rect(cornerRadius: Radius.hero, style: .continuous))
                .environment(\.colorScheme, .dark)
            }
            GalleryGroup(title: "Domains", note: "They tint symbols and data marks, never buttons or body text.", anchor: "domains") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: Spacing.m)], spacing: Spacing.m) {
                    DomainTile(symbol: "figure.strengthtraining.traditional", name: "Sport", color: .hub.domainSport)
                    DomainTile(symbol: "fork.knife", name: "Repas", color: .hub.domainMeals)
                    DomainTile(symbol: "frying.pan", name: "Recettes", color: .hub.domainRecipes)
                    DomainTile(symbol: "list.bullet.clipboard", name: "Guides", color: .hub.domainGuides)
                    DomainTile(symbol: "bell", name: "Rappels", color: .hub.domainReminders)
                    DomainTile(symbol: "arrow.left.arrow.right", name: "Handoffs", color: .hub.domainHandoffs)
                }
            }
            GalleryGroup(title: "Effort", note: "h = 140 − (n − 1) × 140 / 9. The number is always shown.", anchor: "effort") {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    Capsule()
                        .fill(LinearGradient(gradient: Color.hub.effortTrack, startPoint: .leading, endPoint: .trailing))
                        .frame(height: 10)
                    FlowLayout(spacing: Spacing.s, lineSpacing: Spacing.s) {
                        ForEach(1...10, id: \.self) { n in
                            Text(verbatim: "\(n)")
                                .font(.hub.number(.subheadline))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(Color.hub.effort(n), in: .circle)
                                .accessibilityLabel(Text(verbatim: "Effort \(n)"))
                        }
                    }
                }
                .hubCard()
            }
            GalleryGroup(title: "L’assistant and gauges", note: "Under the band the fill is secondaryLabel, label with Increase Contrast.", anchor: "gauges") {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    HStack(spacing: Spacing.s) {
                        Image(systemName: "sparkles")
                        Text(verbatim: "Estimation de l’assistant · 42 g prot · 640 kcal")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.hub.assistantText)
                    .padding(Spacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.hub.assistantFill, in: .rect(cornerRadius: Radius.control, style: .continuous))
                    GaugeSample(title: "Protéines", value: 86, band: 100...125, max: 150, unit: "g")
                    GaugeSample(title: "Énergie", value: 2620, band: 2300...2500, max: 3000, unit: "kcal")
                }
                .hubCard()
            }
            GalleryGroup(title: "Timers and runner", anchor: "timers") {
                HStack(spacing: Spacing.m) {
                    HStack(spacing: Spacing.s) {
                        Image(systemName: "bell.and.waves.left.and.right.fill")
                            .foregroundStyle(Color.hub.timerAlarm)
                            .symbolRenderingMode(.hierarchical)
                        VStack(alignment: .leading) {
                            Text(verbatim: "Pâtes").font(.hub.cardTitle)
                            Text(verbatim: "C'est l'heure !").font(.caption).foregroundStyle(Color.hub.timerAlarm)
                        }
                    }
                    .hubCard()
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: "0:24")
                            .font(.system(size: 44, weight: .light, design: .rounded).monospacedDigit())
                            .foregroundStyle(Color.hub.runnerText)
                        Text(verbatim: "TRAVAIL")
                            .font(.caption.weight(.semibold))
                            .tracking(1)
                            .foregroundStyle(Color.hub.color(.phaseWorkStart))
                    }
                    .padding(Spacing.l)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.hub.runnerBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct Swatch: View {
    let token: HubColors.Token
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            RoundedRectangle.hub(Radius.control)
                .fill(Color.hub.color(token))
                .frame(height: 72)
            Text(verbatim: name).font(.hub.ref(.subheadline, weight: .semibold))
            if let hex = GallerySamples.hexes[token] {
                Text(verbatim: "\(hex.light) · \(hex.dark)")
                    .font(.hub.ref(.caption))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 120)
        .hubCard(padding: Spacing.m)
    }
}

struct StatusSwatch: View {
    let status: ItemStatus
    let token: HubColors.Token?
    let textToken: HubColors.Token?

    private var textLine: String {
        if let textToken, let hex = GallerySamples.hexes[textToken] {
            return "text \(hex.light) · \(hex.dark)"
        }
        return "text secondaryLabel"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.s) {
                StatusGlyph(status)
                Text(status.word)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(status.textColor)
            }
            RoundedRectangle.hub(Radius.thumbnail)
                .fill(status.color)
                .frame(height: 28)
            Text(verbatim: "\(status.work.rawValue) · \(token?.rawValue ?? "statusQuiet")")
                .font(.hub.ref(.caption))
                .foregroundStyle(.secondary)
            Text(verbatim: textLine)
                .font(.hub.ref(.caption2))
                .foregroundStyle(.tertiary)
        }
        .hubCard(padding: Spacing.m)
    }
}

struct PhaseSample: View {
    let name: String
    let gradient: Gradient
    let glow: Color
    let progress: Double

    var body: some View {
        VStack(spacing: Spacing.s) {
            ZStack {
                Circle().stroke(.white.opacity(0.08), lineWidth: HubSize.ringStroke)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(AngularGradient(gradient: gradient, center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * progress)),
                            style: StrokeStyle(lineWidth: HubSize.ringStroke, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .hubGlow(glow)
                Text(verbatim: name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.hub.runnerText)
            }
            .frame(width: 84, height: 84)
        }
        .frame(maxWidth: .infinity)
    }
}

struct DomainTile: View {
    let symbol: String
    let name: String
    let color: Color

    var body: some View {
        VStack(spacing: Spacing.s) {
            Image(systemName: symbol)
                .font(.title2)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(color)
                .frame(height: 30)
            Text(verbatim: name).font(.footnote.weight(.medium))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.l)
        .background(Color.hubSecondaryGroupedBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
    }
}

/// A band gauge as DESIGN §12.1 colours it: the band behind, the fill under, in or over it.
struct GaugeSample: View {
    let title: String
    let value: Double
    let band: ClosedRange<Double>
    let max: Double
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: title).font(.subheadline.weight(.medium))
                Spacer()
                Text(verbatim: "\(Int(value))").font(.hub.value)
                Text(verbatim: "/ \(Int(band.lowerBound)) à \(Int(band.upperBound)) \(unit)")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                let w = proxy.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(.fill.quaternary)
                    Rectangle()
                        .fill(Color.hub.gaugeBand)
                        .frame(width: w * (band.upperBound - band.lowerBound) / max)
                        .offset(x: w * band.lowerBound / max)
                    Capsule()
                        .fill(fillColor)
                        .frame(width: w * min(value, max) / max)
                }
                .clipShape(.capsule)
            }
            .frame(height: 12)
        }
    }

    private var fillColor: Color {
        if value < band.lowerBound { return .hub.gaugeUnder }
        if value > band.upperBound { return .hub.gaugeOver }
        return .hub.domainMeals
    }
}

// MARK: - Typography

struct TypePage: View {
    var body: some View {
        GalleryPage {
            GalleryGroup(title: "Roles", note: "System text styles only; Dynamic Type applies everywhere.") {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    role("Today sentence · largeTitle bold") {
                        Text(verbatim: "3 choses t'attendent.").font(.hub.todaySentence(rounded: false))
                    }
                    role("Perso title · largeTitle rounded") {
                        Text(verbatim: "Perso").font(.hub.rootTitle(rounded: true))
                    }
                    role("State sentence · title2 semibold") {
                        Text(verbatim: "CI à réparer.").font(.hub.stateSentence)
                    }
                    role("Section title · title3 semibold") {
                        Text(verbatim: "Dernières séances").font(.hub.sectionTitle)
                    }
                    role("Card title · headline") {
                        Text(verbatim: "Séance A · ~42 min").font(.hub.cardTitle)
                    }
                    role("Row title · body, semibold when unread") {
                        HStack(spacing: Spacing.s) {
                            Text(verbatim: "fix(deps): bump foo").font(.hub.rowTitleUnread)
                            Text(verbatim: "· lue").font(.hub.rowTitle).foregroundStyle(.secondary)
                        }
                    }
                    role("Row context · subheadline secondary") {
                        Text(verbatim: "widgets #412 · CI à réparer · 2 approbations").font(.hub.rowContext).foregroundStyle(.secondary)
                    }
                    role("Section header · footnote semibold uppercase") {
                        Text(verbatim: "À traiter (2)").hubSectionHeaderStyle()
                    }
                    role("Kicker · footnote semibold") {
                        Text(verbatim: "jeudi 26 novembre").hubKickerStyle()
                    }
                    role("Meta · caption, monospaced digits") {
                        Text(verbatim: "il y a 4 min · 14:32").font(.hub.meta).foregroundStyle(.secondary)
                    }
                }
                .hubCard()
            }
            GalleryGroup(title: "Numbers and refs", anchor: "numbers") {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    role("Value · title2 rounded semibold") {
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.xl) {
                            Text(verbatim: "64 g").font(.hub.value)
                            Text(verbatim: "2 380 kcal").font(.hub.value)
                            Text(verbatim: "7").font(.hub.value).foregroundStyle(Color.hub.effort(7))
                        }
                    }
                    role("Runner clock · 28% of the ring, rounded light") {
                        Text(verbatim: "0:24").font(.hub.runnerClock(ringDiameter: 220))
                    }
                    role("Refs · monospaced") {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text(verbatim: "fix/deps → main").font(.hub.ref(.body))
                            Text(verbatim: "claude --resume 3f9a1c2b").font(.hub.ref(.subheadline))
                        }
                    }
                }
                .hubCard()
            }
        }
    }

    private func role(_ name: String, @ViewBuilder sample: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(verbatim: name)
                .font(.hub.ref(.caption2))
                .foregroundStyle(.tertiary)
            sample()
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Spacing and shape

struct LayoutPage: View {
    var body: some View {
        GalleryPage {
            GalleryGroup(title: "Spacing", note: "2, 4, 8, 12, 16, 20, 24, 32, 48 pt. Screen margin 16 (iPhone), 20 (Mac detail).") {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    ForEach(Spacing.scale, id: \.self) { value in
                        HStack(spacing: Spacing.m) {
                            Text(verbatim: "\(Int(value))")
                                .font(.hub.ref(.caption, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, alignment: .trailing)
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(Color.hub.tint.gradient)
                                .frame(width: value * 4, height: 12)
                        }
                    }
                }
                .hubCard()
            }
            GalleryGroup(title: "Radius", note: "Continuous corners. Nested radius = outer radius − padding.", anchor: "radius") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: Spacing.m)], spacing: Spacing.m) {
                    radius(Radius.thumbnail, "8 · thumbnails, code")
                    radius(Radius.control, "12 · controls, fields")
                    radius(Radius.card, "16 · cards, images")
                    radius(Radius.hero, "22 · hero cards")
                }
            }
            GalleryGroup(title: "Elevation", note: "None in lists. One soft shadow for floating elements; the ring's glow is the only decorative light.", anchor: "elevation") {
                HStack(spacing: Spacing.xl) {
                    Text(verbatim: "Carte").font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 72)
                        .background(Color.hubSecondaryGroupedBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
                    Text(verbatim: "Flottant").font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 72)
                        .background(.regularMaterial, in: .capsule)
                        .hubFloatingShadow()
                }
                .padding(Spacing.l)
            }
            GalleryGroup(title: "Sizes", anchor: "sizes") {
                HStack(alignment: .bottom, spacing: Spacing.xl) {
                    size(HubSize.touchTarget, "44 target")
                    size(HubSize.thumbnail, "56 thumbnail")
                    size(HubSize.runnerControl, "60 control")
                    size(HubSize.runnerMainControl, "84 main")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .hubCard()
            }
        }
    }

    private func radius(_ value: CGFloat, _ label: String) -> some View {
        VStack(spacing: Spacing.s) {
            RoundedRectangle.hub(value)
                .fill(Color.hub.tint.opacity(0.14))
                .overlay { RoundedRectangle.hub(value).strokeBorder(Color.hub.tint, lineWidth: 1.5) }
                .frame(height: 72)
            Text(verbatim: label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func size(_ value: CGFloat, _ label: String) -> some View {
        VStack(spacing: Spacing.s) {
            Circle()
                .fill(Color.hub.tint.opacity(0.12))
                .overlay { Circle().strokeBorder(Color.hub.tint.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
                .frame(width: value, height: value)
            Text(verbatim: label).font(.caption2).foregroundStyle(.secondary)
        }
    }
}
