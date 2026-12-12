import HubDesign
import SwiftUI

// MARK: - Item rows

struct RowsPage: View {
    @State private var done: Set<String> = ["bins"]
    @State private var unfolded: Set<String> = ["412"]
    @State private var selection: String?
    @Environment(\.galleryToasts) private var toasts
    @Environment(\.galleryAnchor) private var anchor
    private let english = Locale.Language(identifier: "en")

    var body: some View {
        #if os(macOS)
        // The Mac shows its two densities at the width of a list column, beside an empty detail.
        HStack(spacing: 0) {
            column("Comfortable · 36 pt", density: .regular)
            Divider()
            column("Compact · 28 pt", density: .compact)
            Divider()
            EmptyState.nothingSelected
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        #else
        rowList(density: .regular)
        #endif
    }

    #if os(macOS)
    private func column(_ title: String, density: RowDensity) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: title)
                .font(.hub.cardTitle)
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.s)
            rowList(density: density)
        }
        .frame(width: 360)
    }
    #endif

    private func rowList(density: RowDensity) -> some View {
        selectableList {
            sections(density: density)
        }
        #if os(iOS)
        .listStyle(.plain)
        #else
        .listStyle(.inset)
        #endif
        .itemKeyboard(focused: selection, unfolded: $unfolded) { actions(for: $0) }
    }

    /// A capture opened on a group (`-GalleryAnchor`) starts the list at that group: scrolling
    /// a list to an anchor does not take effect reliably before a Mac capture.
    private func shows(_ group: String?) -> Bool {
        let order: [String?] = [nil, "waiting", "reminders", "sessions", "compact"]
        return (order.firstIndex(of: group) ?? 0) >= (order.firstIndex(of: anchor) ?? 0)
    }

    @ViewBuilder
    private func selectableList<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        #if os(macOS)
        List(selection: $selection) { content() }
        #else
        List { content() }
        #endif
    }

    @ViewBuilder
    private func sections(density: RowDensity) -> some View {
        let expanded: RowDensity = density == .regular && !isMac ? .expanded : density
        if shows(nil) {
            Section {
                ItemRow(
                    "fix(deps): bump foo to 2.4 and drop the old shim",
                    titleLanguage: english,
                    leading: .status(.attention),
                    context: [.ref("widgets #412"), .status("CI à réparer", .attention), .text("2 approbations")],
                    trailing: .age(GallerySamples.ago(minutes: 125)),
                    space: .pro,
                    isUnread: true,
                    unreadGender: .feminine,
                    density: density,
                    unfolded: binding("412")
                ) {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        change("xmark.circle.fill", .hub.statusAttention, "build-validation a échoué")
                        change("hand.thumbsup.fill", .secondary, "Jane a approuvé")
                        RowActionButtons([
                            .init("Acquitter", symbol: "bell.slash", prominent: true) { toast("PR acquittée") },
                            .init("Ouvrir", symbol: "safari") {},
                        ])
                        .padding(.top, Spacing.xs)
                    }
                }
                .tag("412")
                .itemActions(leading: actions(for: "412").prefix(1).map { $0 }, trailing: Array(actions(for: "412").dropFirst()))
                ItemRow(
                    "feat(sync): retry once on 409",
                    titleLanguage: english,
                    leading: .status(.attention),
                    context: [.ref("lineup #133"), .status("Conflit à résoudre", .attention)],
                    trailing: .age(GallerySamples.ago(minutes: 35)),
                    space: .pro,
                    isUnread: true,
                    unreadGender: .feminine,
                    density: density
                )
                .tag("133")
                ItemRow(
                    "chore: bump the pipeline agent",
                    titleLanguage: english,
                    leading: .status(.attention, asLastSeen: true),
                    context: [.ref("acme-org #88"), .text("CI à relancer"), .text("vu par le PC il y a 26 h")],
                    trailing: .age(GallerySamples.ago(minutes: 26 * 60)),
                    space: .pro,
                    density: density
                )
                .tag("88")
            } header: {
                header("À traiter (3)")
            }
        }
        if shows("waiting") {
            Section {
                ItemRow(
                    "feat(ui): dark mode toggle",
                    titleLanguage: english,
                    leading: .status(.waiting),
                    context: [.ref("widgets #77"), .text("Jane")],
                    trailing: .age(GallerySamples.ago(minutes: 26 * 60)),
                    space: .pro,
                    density: density
                )
                .tag("77")
                .id("waiting")
                ItemRow(
                    "deploy",
                    leading: .status(.running),
                    context: [.ref("main"), .text("push · 4 min 12"), .text("fix(browser): keep Chrome's restarts")],
                    trailing: .text("en cours"),
                    space: .pro,
                    density: density
                )
                .tag("deploy")
                ItemRow(
                    "feat(x): second half of the split",
                    titleLanguage: english,
                    leading: .status(.quiet),
                    context: [.ref("widgets #399"), .text("après #398"), .text("En attente de revue")],
                    trailing: .age(GallerySamples.ago(minutes: 300)),
                    density: density,
                    indent: 1
                )
                .tag("399")
                ItemRow(
                    "chore(deps): renovate weekly",
                    titleLanguage: english,
                    leading: .status(.acknowledged),
                    context: [.ref("widgets #401"), .text("jusqu'au 28 nov.")],
                    trailing: .age(GallerySamples.ago(minutes: 3 * 1440)),
                    isDimmed: true,
                    density: density
                )
                .tag("401")
                ItemRow(
                    "refactor: split the store in two",
                    titleLanguage: english,
                    leading: .status(.parked),
                    context: [.ref("lineup #120"), .text("en attente d'une décision")],
                    trailing: .age(GallerySamples.ago(minutes: 9 * 1440)),
                    density: density
                )
                .tag("120")
                ItemRow(
                    "fix(guides): open an exercise from the programme",
                    titleLanguage: english,
                    leading: .status(.ready),
                    context: [.ref("lineup #134"), .status("Prête à fusionner", .ready)],
                    trailing: .age(GallerySamples.ago(minutes: 50)),
                    space: .pro,
                    density: density
                )
                .tag("134")
            } header: {
                header("En attente")
            }
        }
        if shows("reminders") {
            Section {
                reminder("comptable", "Appeler le comptable", [.text("ven. · 9 h 00"), .text("chaque vendredi")], space: .perso, density: density)
                    .id("reminders")
                reminder("bins", "Sortir les poubelles", [.text("fait aujourd'hui"), .text("prochain : mardi 19 h 00")], space: .perso, density: density)
                reminder("review", "Relire la PR de Jane", [.text("aujourd'hui · 14 h 00"), .ref("widgets")], space: .pro, density: density)
            } header: {
                header("Rappels")
            }
        }
        if shows("sessions") {
            Section {
                ItemRow(
                    "Design system de Lineup",
                    leading: .status(.quiet),
                    context: [.ref("lineup@hub-app"), .ref("feat/hub/app-a6"), .text("mac")],
                    trailing: .age(GallerySamples.ago(minutes: 130)),
                    density: density,
                    detail: "Construis A6 : jetons, composants, galerie, captures Duo et Mac…",
                    capsules: ["#135", "#136"]
                )
                .tag("session")
                .id("sessions")
                ItemRow(
                    "Handoff de windows",
                    leading: .status(.attention),
                    context: [.text("26 nov."), .text("de windows"), .ref("widgets"), .status("attend ta réponse", .attention)],
                    trailing: .age(GallerySamples.ago(minutes: 12)),
                    space: .pro,
                    isUnread: true,
                    density: expanded
                )
                .tag("handoff")
            } header: {
                header("Sessions et handoffs")
            }
        }
        if !isMac {
            Section {
                ForEach(0..<3, id: \.self) { index in
                    ItemRow(
                        ["fix(deps): bump foo", "Appeler le comptable", "deploy · main"][index],
                        leading: .status([.attention, .waiting, .ready][index]),
                        context: [[.ref("widgets #412")], [.text("ven. · 9 h 00")], [.text("réussi")]][index],
                        trailing: .age(GallerySamples.ago(minutes: Double([5, 90, 1500][index]))),
                        space: [.pro, .perso, .pro][index],
                        density: .compact
                    )
                    .id(index == 0 ? "compact" : "compact-\(index)")
                }
            } header: {
                header("Compact · widgets, Mac lists")
            }
        }
    }

    private var isMac: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { unfolded.contains(id) },
            set: { if $0 { unfolded.insert(id) } else { unfolded.remove(id) } }
        )
    }

    private func actions(for id: String) -> [ItemAction] {
        switch id {
        case "comptable", "bins", "review":
            [
                ItemAction("Fait", symbol: "checkmark", role: .primary, key: "e") { complete(id) },
                ItemAction("Reporter", symbol: "clock.arrow.circlepath", key: "s") {},
                ItemAction("Supprimer", symbol: "trash", role: .destructive) {},
            ]
        default:
            [
                ItemAction("Acquitter", symbol: "bell.slash", role: .primary, key: "a") { toast("PR acquittée") },
                ItemAction("Reporter", symbol: "clock.arrow.circlepath", key: "s") {},
                ItemAction("Mettre de côté", symbol: "moon", key: "p") {},
            ]
        }
    }

    private func header(_ text: String) -> some View {
        Text(verbatim: text).hubSectionHeaderStyle()
    }

    private func change(_ symbol: String, _ color: Color, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Image(systemName: symbol).foregroundStyle(color).font(.footnote)
            Text(verbatim: text).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func reminder(_ id: String, _ title: String, _ context: [ItemRow<EmptyView>.Part], space: SpaceKind, density: RowDensity) -> some View {
        ItemRow(
            title,
            leading: .checkbox(isOn: done.contains(id), label: "Marquer comme fait") {
                if done.contains(id) { done.remove(id) } else { complete(id) }
            },
            context: context,
            space: space,
            isDimmed: done.contains(id),
            density: density
        )
        .tag(id)
        .itemActions(leading: Array(actions(for: id).prefix(1)), trailing: Array(actions(for: id).dropFirst()))
    }

    private func complete(_ id: String) {
        done.insert(id)
        toast("Rappel terminé") { done.remove(id) }
    }

    private func toast(_ message: String, undo: (@MainActor () -> Void)? = nil) {
        toasts?.show(ToastItem(message, symbol: "checkmark", symbolColor: .hub.statusOk, action: undo ?? {}))
    }
}

// MARK: - Status and controls

struct ControlsPage: View {
    @State private var scope: ScopeKind = .pro
    @State private var unread = true
    @State private var work = false
    @State private var week = true
    @State private var checked = true
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GalleryPage {
            GalleryGroup(title: "ScopePicker", note: "The hidden segment carries a dot when it holds something urgent.") {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    ScopePicker(selection: $scope, hiddenAttention: [.perso: 2, .pro: 1])
                    Text(verbatim: "Scope : \(scope.name)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .hubCard()
            }
            GalleryGroup(title: "StatusGlyph", note: "Five states: working spins, the others are solid with the mark knocked out; outlined at 60% as last seen. Acknowledged and parked are idle with their own mark. The chip draws the same symbol.", anchor: "glyphs") {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    let shown = ItemStatus.shownInGallery
                    ForEach(shown, id: \.self) { status in
                        statusLine(status)
                        if status != shown.last { Divider() }
                    }
                }
                .hubCard()
            }
            GalleryGroup(title: "SpaceMarker and unread dot") {
                FlowLayout(spacing: Spacing.xl, lineSpacing: Spacing.m) {
                    HStack(spacing: Spacing.s) { SpaceMarker(.pro); Text(SpaceKind.pro.name).font(.subheadline) }
                    HStack(spacing: Spacing.s) { SpaceMarker(.perso); Text(SpaceKind.perso.name).font(.subheadline) }
                    HStack(spacing: Spacing.s) { UnreadDot(gender: .feminine); Text(verbatim: "non lue").font(.subheadline) }
                }
                .hubCard()
            }
            GalleryGroup(title: "Chip", note: "Chips wrap; a branch name is cut in the middle, never past the line.", anchor: "chips") {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    FlowLayout {
                        Chip("3 séances")
                        Chip("Haltères", symbol: "dumbbell", tone: .domain(.hub.domainSport))
                        Chip("~42 min", symbol: "timer")
                        Chip("Azure DevOps", tone: .tint, size: .small)
                        Chip("#135", tone: .tint, size: .small, monospaced: true)
                        Chip("fix/deps → main", monospaced: true)
                        Chip("feat/hub/a-very-long-branch-name-that-cannot-fit-on-one-line → main", monospaced: true, truncation: .middle)
                    }
                    FlowLayout {
                        Chip("attend ta réponse", symbol: ItemStatus.attention.symbol, tone: .status(.attention))
                        Chip("en échec", symbol: ItemStatus.failed.symbol, tone: .status(.failed))
                        Chip("en attente", symbol: ItemStatus.waiting.symbol, tone: .status(.waiting))
                        Chip("en cours", symbol: ItemStatus.running.symbol, tone: .status(.running))
                        Chip("réussi", symbol: ItemStatus.ready.symbol, tone: .status(.ready))
                        Chip("acquittée", symbol: ItemStatus.acknowledged.symbol, tone: .status(.acknowledged))
                    }
                    Divider()
                    FlowLayout {
                        FilterChip("Non lues", isOn: $unread)
                        FilterChip("Azure DevOps", symbol: "building.2", isOn: $work)
                        FilterChip("7 jours", isOn: $week)
                    }
                }
                .hubCard()
            }
            GalleryGroup(title: "FreshnessChip", note: "Plain while fresh, amber once aging, yellow chip when the source reports errors; tap for the exact time.", anchor: "freshness") {
                VStack(alignment: .leading, spacing: 0) {
                    FreshnessChip(Freshness(source: .github, refreshedAt: GallerySamples.ago(minutes: 4), refreshedBy: "mac"))
                    FreshnessChip(Freshness(source: .work, refreshedAt: GallerySamples.ago(minutes: 180), refreshedBy: "windows"))
                    FreshnessChip(Freshness(source: .github, refreshedAt: GallerySamples.ago(minutes: 50), refreshedBy: "mac"))
                    FreshnessChip(Freshness(source: .work, refreshedAt: GallerySamples.ago(minutes: 600), refreshedBy: "windows"))
                    FreshnessChip(Freshness(source: .notes, refreshedAt: GallerySamples.ago(minutes: 2), refreshedBy: "webhook", lowPower: true))
                    FreshnessChip(Freshness(source: .github, refreshedAt: GallerySamples.ago(minutes: 8), refreshedBy: "mac", errors: ["gh api: HTTP 502 (rate limit)"]))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .hubCard()
            }
            GalleryGroup(title: "RoundCheckbox", note: "24 pt drawn, 44 pt to hit.", anchor: "checkbox") {
                HStack(spacing: Spacing.xl) {
                    RoundCheckbox(isOn: false, label: "Marquer comme fait") {}
                    RoundCheckbox(isOn: checked, label: "Marquer comme fait") { checked.toggle() }
                    Spacer()
                }
                .hubCard()
            }
        }
    }

    /// One state: the live glyph, the "as last seen" outline, the word, its chip.
    @ViewBuilder
    private func statusLine(_ status: ItemStatus) -> some View {
        let glyphs = HStack(spacing: Spacing.m) {
            StatusGlyph(status)
            StatusGlyph(status, asLastSeen: true)
            Text(status.word)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(status.textColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.s) {
                glyphs
                Chip(status.word, symbol: status.symbol, tone: .status(status), size: .small)
            }
        } else {
            HStack(spacing: Spacing.m) {
                glyphs
                Spacer(minLength: Spacing.s)
                Chip(status.word, symbol: status.symbol, tone: .status(status), size: .small)
            }
        }
    }
}

// MARK: - States and feedback

struct FeedbackPage: View {
    @Environment(\.galleryToasts) private var toasts
    @Environment(\.galleryDemo) private var demo
    @State private var showsInspector = false
    @State private var perso = true

    var body: some View {
        GalleryPage {
            GalleryGroup(title: "SourceBanner", note: "One symbol slot and one height, so stacked banners line up.") {
                VStack(spacing: Spacing.s) {
                    SourceBanner.offline(dataFrom: GallerySamples.ago(minutes: 42))
                    if let stale = SourceBanner.stale(Freshness(source: .github, refreshedAt: GallerySamples.ago(minutes: 130)), retry: {}) {
                        stale
                    }
                    if let notes = SourceBanner.stale(Freshness(source: .notes, refreshedAt: GallerySamples.ago(minutes: 150))) {
                        notes
                    }
                    if let work = SourceBanner.stale(Freshness(source: .work, refreshedAt: GallerySamples.ago(minutes: 2 * 1440 + 30))) {
                        work
                    }
                    SourceBanner.unpaired {}
                    SourceBanner.error(.server(lastSync: GallerySamples.ago(minutes: 12)), retry: {})
                    SourceBanner.externalContent
                }
            }
            GalleryGroup(title: "UndoToast", note: "5 s, the write waits behind it and is sent when the toast expires, is replaced or leaves. ⌘Z undoes on the Mac.", anchor: "toast") {
                VStack(spacing: Spacing.l) {
                    UndoToast(ToastItem("Rappel terminé", symbol: "checkmark", symbolColor: .hub.statusOk, action: {}))
                    UndoToast(ToastItem(CommonCopy.sendFailed, symbol: "exclamationmark", symbolColor: .hub.statusAttention, actionTitle: CommonCopy.retry, action: {}))
                    UndoToast(ToastItem(CommonCopy.refreshedWorkLater, symbol: "arrow.clockwise"))
                    Button {
                        toasts?.show(ToastItem("Handoff supprimé", symbol: "trash", symbolColor: .hub.statusAttention, action: {}))
                    } label: {
                        Label(String("Show a live toast"), systemImage: "play.fill")
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.l)
            }
            GalleryGroup(title: "EmptyState", note: "One sentence, top-aligned, one action at most, no illustration.", anchor: "empty") {
                VStack(spacing: Spacing.m) {
                    EmptyState("Aucune PR suivie.", detail: "Les PR ouvertes avec Claude Code apparaissent ici.")
                        .hubCard(padding: 0)
                    EmptyState("Aucun rappel.", actionTitle: "Nouveau rappel", actionSymbol: "plus") {}
                        .hubCard(padding: 0)
                    EmptyState.offline {}
                        .hubCard(padding: 0)
                }
            }
            GalleryGroup(title: "SkeletonRow", note: "First load without cache. A slow shimmer, none under Reduce Motion.", anchor: "skeleton") {
                VStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { index in
                        SkeletonRow(seed: index)
                            .padding(.horizontal, Spacing.l)
                        if index < 3 { Divider().padding(.leading, 48) }
                    }
                }
                .background(Color.hubSecondaryGroupedBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
            }
            GalleryGroup(title: "Duo helpers", note: "persoWash under Perso roots; inspectorSheet sits beside its subject on the open Duo, an inspector on the Mac.", anchor: "duo") {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(verbatim: "Perso").font(.hub.rootTitle(rounded: true))
                        Text(verbatim: "2 séances cette semaine").font(.hub.rowContext).foregroundStyle(.secondary)
                    }
                    .padding(Spacing.l)
                    .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
                    .background {
                        LinearGradient(colors: [Color.hub.washPerso, Color.hub.washPerso.opacity(0)], startPoint: .top, endPoint: .bottom)
                    }
                    .background(Color.hubGroupedBackground)
                    .clipShape(.rect(cornerRadius: Radius.card, style: .continuous))
                    .overlay { RoundedRectangle.hub(Radius.card).strokeBorder(.separator) }
                    Button {
                        showsInspector = true
                    } label: {
                        Label(String("Show the inspector sheet"), systemImage: "sidebar.trailing")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .inspectorSheet(isPresented: $showsInspector) {
            NavigationStack {
                List {
                    Section {
                        ItemRow("Tirage horizontal", leading: .symbol("figure.strengthtraining.traditional", .hub.domainSport), context: [.text("3 × 10"), .text("haltères")])
                        ItemRow("Gainage", leading: .symbol("figure.core.training", .hub.domainSport), context: [.text("3 × 40 s")])
                    } header: {
                        Text(verbatim: "Séance A").hubSectionHeaderStyle()
                    }
                }
                .navigationTitle(Text(verbatim: "Exercices"))
            }
        }
        .task {
            if demo == .inspector {
                try? await Task.sleep(for: .seconds(1))
                showsInspector = true
            }
        }
    }
}

// MARK: - Markdown

struct MarkdownPage: View {
    var body: some View {
        GalleryPage {
            GalleryGroup(title: "MarkdownText", note: "Parsed with swift-markdown into native text. Selectable; a missing fiche is dotted and spoken as missing.") {
                MarkdownText(GallerySamples.handoff, wikiLinks: GallerySamples.wikiResolver)
                    .hubReadingWidth()
                    .hubCard()
            }
            GalleryGroup(title: "Quote, code and table", note: "Code and tables scroll sideways; code copies.", anchor: "blocks") {
                MarkdownText(GallerySamples.handoffBlocks)
                    .hubReadingWidth()
                    .hubCard()
            }
            GalleryGroup(title: "Third-party text", note: "No link is live, in-app ones included; wiki links the app resolves stay live.", anchor: "third-party") {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    SourceBanner.externalContent
                    MarkdownText(GallerySamples.thirdParty, links: .disabled)
                }
                .hubCard()
            }
        }
    }
}

// MARK: - Images

struct ImagesPage: View {
    var body: some View {
        GalleryPage {
            GalleryGroup(title: "HubImage", note: "Fetched with the bearer token by ImageStore; decoded and downsampled off the main actor. The caller's frame clips it.") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Spacing.m, alignment: .top)], spacing: Spacing.m) {
                    tile("lagoon", "Chargée")
                    tile("sunset", "Chargée")
                    tile("slow", "Chargement")
                    tile("broken", "Échec")
                }
            }
            GalleryGroup(title: "Thumbnails · 56 pt, radius 8", note: "Decoded at 200 px; the full-size view of the same picture decodes again, sharp.", anchor: "thumbnails") {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    HStack(spacing: Spacing.m) {
                        ForEach(["dusk", "meadow", "lagoon"], id: \.self) { name in
                            HubImage(name, cornerRadius: Radius.thumbnail, maxPixelSize: 200)
                                .frame(width: HubSize.thumbnail, height: HubSize.thumbnail)
                        }
                        Spacer()
                    }
                    HubImage("dusk", accessibilityLabel: "Photo du repas")
                        .frame(height: 180)
                }
                .hubCard()
            }
        }
    }

    private func tile(_ name: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HubImage(name)
                .frame(height: 120)
            Text(verbatim: caption).font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Shared copy

struct CopyPage: View {
    @Environment(\.galleryAnchor) private var anchor
    private let errors: [(String, ErrorCase)] = [
        ("401", .unauthorized),
        ("404", .notFound),
        ("409", .runsByItself),
        ("409", .hostUnreachable),
        ("412", .changedElsewhere),
        ("413", .tooLarge),
        ("429", .rateLimited),
        ("502", .upstream(dataFrom: GallerySamples.ago(minutes: 40))),
        ("5xx", .server(lastSync: GallerySamples.ago(minutes: 12))),
        ("—", .offline),
    ]

    /// Like the rows page, a capture opened on a group starts the list there.
    private func shows(_ group: String?) -> Bool {
        let order: [String?] = [nil, "ages", "common"]
        return (order.firstIndex(of: group) ?? 0) >= (order.firstIndex(of: anchor) ?? 0)
    }

    var body: some View {
        List {
            if shows(nil) {
                Section {
                    ForEach(Array(errors.enumerated()), id: \.offset) { _, entry in
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                            Text(verbatim: entry.0)
                                .font(.hub.ref(.caption, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 32, alignment: .leading)
                            Image(systemName: ErrorCopy.symbol(for: entry.1))
                                .foregroundStyle(.secondary)
                                .frame(width: 22)
                            Text(ErrorCopy.message(for: entry.1)).font(.subheadline)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text(verbatim: "ErrorCopy").hubSectionHeaderStyle()
                }
            }
            if shows("ages") {
                Section {
                    ForEach([1.0, 4, 59, 120, 600, 1500, 4320, 20000], id: \.self) { minutes in
                        let date = GallerySamples.ago(minutes: minutes)
                        LabeledContent {
                            Text(RelativeAge().ago(date, now: GallerySamples.now)).font(.hub.meta)
                        } label: {
                            Text(RelativeAge().compact(date, now: GallerySamples.now)).font(.hub.meta.weight(.semibold))
                        }
                        .id(minutes == 1 ? "ages" : "age-\(minutes)")
                    }
                } header: {
                    Text(verbatim: "RelativeAge · compact / ago").hubSectionHeaderStyle()
                }
                Section {
                    ForEach([600.0, 1500, 4320], id: \.self) { minutes in
                        Text(Freshness(source: .work, refreshedAt: GallerySamples.ago(minutes: minutes)).spokenText(now: GallerySamples.now))
                            .font(.subheadline)
                    }
                } header: {
                    Text(verbatim: "Freshness · spoken").hubSectionHeaderStyle()
                }
            }
            Section {
                FlowLayout {
                    ForEach([CommonCopy.cancel, CommonCopy.save, CommonCopy.retry, CommonCopy.close, CommonCopy.done, CommonCopy.edit, CommonCopy.delete, CommonCopy.restore, CommonCopy.open, CommonCopy.seeAll(8), CommonCopy.pendingSend, CommonCopy.sendFailed, CommonCopy.unavailableOffline, CommonCopy.offlineShort], id: \.self) {
                        Chip($0)
                    }
                }
                .padding(.vertical, Spacing.xs)
                .id("common")
            } header: {
                Text(verbatim: "Common").hubSectionHeaderStyle()
            }
        }
    }
}
