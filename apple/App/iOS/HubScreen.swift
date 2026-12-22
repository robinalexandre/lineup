import HubCore
import HubDesign
import HubStore
import SwiftUI

/// The Pro and Perso tab roots (DESIGN §6.1, §7.1): an inset grouped list, each row a place
/// with its live summary and what needs you. Unfolded in landscape the hub is the list pane and
/// the place it opened is the detail pane.
struct HubScreen: View {
    let space: Space
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        List {
            if space == .perso {
                Section {
                    PersoHero()
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(places, id: \.self) { place in
                    HubRow(place: place, hub: space, summary: model.summary(of: place))
                }
            } footer: {
                footer
            }
        }
        .listStyle(.insetGrouped)
        .persoWash(space == .perso)
        .navigationTitle(ShellCopy.hub(space))
        .toolbar {
            if space == .perso {
                // Perso titles are SF Rounded (DESIGN §2.3).
                ToolbarItem(placement: .largeTitle) {
                    Text(ShellCopy.hub(space))
                        .font(.largeTitle.bold())
                        .fontDesign(.rounded)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                ComposeMenu(space: space)
            }
        }
        .safeAreaBar(edge: .top) { offlineBanner }
        .refreshable { await model.userRefresh(space) }
        .task(id: model.pairing) { await model.refreshHub(space, ifOlderThan: AppModel.freshFor) }
        .animation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion), value: places)
        .toolbarTitleDisplayMode(.large)
    }

    private var places: [Place] {
        Place.hub(space).filter { !model.summary(of: $0).isHidden }
    }

    /// The hub's sources, as chips under the list (DESIGN §6.1), or the Perso offline note.
    @ViewBuilder private var footer: some View {
        switch space {
        case .pro:
            let sources = model.dev.state.value?.sources
            let chips = [
                sources?.github.map { Freshness(.github, $0) },
                sources?.ado.map { Freshness(.work, $0) },
            ].compactMap { $0 }
            if !chips.isEmpty {
                FlowLayout(spacing: Spacing.s, lineSpacing: Spacing.s) {
                    ForEach(chips, id: \.source) { FreshnessChip($0) }
                }
                .padding(.top, Spacing.s)
                .textCase(nil)
            }
        case .perso:
            if model.guides.state.error?.isConnectivity == true, model.guides.state.value != nil {
                Text(ShellCopy.string("shell.hub.offline_perso"))
                    .font(.hub.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, Spacing.xs)
            }
        }
    }

    /// The hub's main source is offline: the banner with the time of the data kept.
    @ViewBuilder private var offlineBanner: some View {
        let state: (error: Bool, at: Date?) =
            space == .pro
            ? (model.dev.state.error?.isConnectivity == true, model.dev.state.fetchedAt ?? model.dev.state.value?.sources.github?.refreshedAt)
            : (model.guides.state.error?.isConnectivity == true, model.guides.state.fetchedAt)
        if state.error, !model.pairing.needsPairing {
            Group {
                if let at = state.at {
                    SourceBanner.offline(dataFrom: at)
                } else {
                    SourceBanner(CommonCopy.offlineShort, symbol: "wifi.slash")
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.s)
        }
    }
}

/// One place of a hub: a tinted symbol, the place's name, its live summary, what needs you.
/// It opens the place in the detail pane, or pushes it when there is one pane.
struct HubRow: View {
    let place: Place
    let hub: Space
    let summary: PlaceSummary
    @Environment(Router.self) private var router
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.paneContext) private var pane
    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 32

    private var route: Route { place.route(from: hub) }

    /// A meal's photo stays one tap away from Perso, where Santé stands for the journal.
    private var hasCamera: Bool {
        place == .meals || (place == .health && HubCapabilities.offering(.meals))
    }

    /// The place shown in the detail pane beside the hub.
    private var isSelected: Bool { pane.isSelected(route) }

    var body: some View {
        HStack(spacing: Spacing.s) {
            PaneLink(value: route, showsChevron: !hasCamera) {
                label
            }
            if hasCamera {
                // The camera sits before the chevron, which stays at the trailing edge.
                Button(ShellCopy.string("shell.compose.meal_photo"), systemImage: "camera.fill") {
                    router.open(.meals(.new(day: nil, capture: .photo)))
                }
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.hub.tint)
                .buttonStyle(.borderless)
                .hubTouchTarget()
                if !pane.opensBeside(route) {
                    Button { pane.select(route) } label: { PaneChevron() }
                        .buttonStyle(.plain)
                        .accessibilityHidden(true)
                }
            }
        }
        .listRowBackground(isSelected ? Color.hub.tint.opacity(0.14) : Color.hubSecondaryGroupedBackground)
        .accessibilityElement(children: .contain)
    }

    private var label: some View {
        HStack(spacing: Spacing.m) {
            tile
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(place.title)
                    .font(.hub.rowTitle)
                    .foregroundStyle(.primary)
                summaryLine
                if !summary.gauges.isEmpty {
                    HStack(spacing: Spacing.s) {
                        ForEach(Array(summary.gauges.enumerated()), id: \.offset) { _, gauge in
                            BandGauge(gauge, style: .mini)
                                .frame(maxWidth: 56)
                        }
                    }
                    .padding(.top, Spacing.xxs)
                    .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if summary.count > 0 {
                Text(summary.count, format: .number)
                    .font(.hub.number(.subheadline))
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: Double(summary.count)))
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .frame(minHeight: HubSize.touchTarget)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(place.title)
        .accessibilityValue([summaryText, summary.spokenCount].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }

    private var tile: some View {
        Image(systemName: place.symbol)
            .font(.system(.subheadline, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(place.tint)
            .frame(width: min(tileSize, 48), height: min(tileSize, 48))
            .background(place.tint.opacity(0.14), in: .rect(cornerRadius: Radius.nested(in: Radius.control, padding: 3), style: .continuous))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var summaryLine: some View {
        switch summary.line {
        case .loading:
            Text(verbatim: "0000 · 00000 000000")
                .font(.hub.rowContext)
                .redacted(reason: .placeholder)
                .shimmering()
        case .text, .about:
            if let short = summary.short, !typeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    summaryLabel(summaryText ?? "")
                    summaryLabel(short)
                }
            } else {
                summaryLabel(summaryText ?? "")
            }
        }
    }

    private func summaryLabel(_ text: String) -> some View {
        Text(text)
            .font(.hub.rowContext)
            .foregroundStyle(.secondary)
            .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
            .truncationMode(.tail)
            .contentTransition(.opacity)
    }

    private var summaryText: String? {
        switch summary.line {
        case .loading: nil
        case .text(let text): text
        case .about: place.fallback
        }
    }
}

extension Freshness {
    /// What a resource's `sources` says about one source.
    init(_ source: FreshnessSource, _ freshness: SourceFreshness) {
        self.init(
            source: source, refreshedAt: freshness.refreshedAt, refreshedBy: freshness.refreshedBy,
            lowPower: freshness.isLowPower, errors: freshness.errors)
    }
}

#Preview("Pro") {
    NavigationStack { HubScreen(space: .pro) }
        .previewEnvironment()
}

#Preview("Perso") {
    NavigationStack { HubScreen(space: .perso) }
        .previewEnvironment()
}
