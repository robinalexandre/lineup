import HubCore
import SwiftUI

/// The one row grammar of the app (DESIGN §4.1): PRs, runs, issues, reminders, handoffs,
/// sessions, search results, widgets, the menu bar and the palette.
///
/// ```
/// [status glyph]  Title, semibold when unread                        [age]
///                 context: ref · what it waits for · who    [space marker]
/// ```
public struct ItemRow<Unfold: View>: View {
    public typealias Density = RowDensity

    public enum Leading {
        case status(ItemStatus, asLastSeen: Bool = false)
        /// A round checkbox with a 44 pt hit area (reminders); `label` names the action.
        case checkbox(isOn: Bool, label: String, action: @MainActor () -> Void)
        /// A symbol in a domain colour (hub rows, search groups). `solid` draws every layer in
        /// the colour (kb type glyphs), instead of the paler secondary layers.
        case symbol(String, Color, solid: Bool = false)
        case none
    }

    public enum Trailing {
        /// A relative age: "2 h", "hier".
        case age(Date)
        /// A live countdown to an instant.
        case countdown(Date)
        case text(String)
        case none
    }

    /// One piece of the context line; pieces are joined with " · ".
    public enum Part: Hashable, Sendable {
        case text(String)
        /// A ref, drawn monospaced: `widgets #412`, `fix/deps → main`.
        case ref(String)
        /// A word in a status's text colour: "CI à réparer".
        case status(String, ItemStatus)
    }

    let title: String
    let titleLanguage: Locale.Language?
    let leading: Leading
    let context: [Part]
    let trailing: Trailing
    let space: SpaceKind?
    let isUnread: Bool
    let unreadGender: GrammaticalGender
    let isDimmed: Bool
    let density: Density
    let indent: Int
    let detail: String?
    let capsules: [String]
    let customAccessibilityLabel: String?
    let unfolded: Binding<Bool>?
    let unfold: Unfold
    let ages: RelativeAge
    /// A small secondary symbol before the age ("bell.slash" on a muted row); the row's
    /// spoken label says it.
    var mark: String?
    private var wrapsContext = false
    @State private var isPointed = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @ScaledMetric(relativeTo: .body) private var titleLine: CGFloat = 16
    #else
    @ScaledMetric(relativeTo: .body) private var titleLine: CGFloat = 22
    #endif
    @ScaledMetric(relativeTo: .body) private var symbolSlot: CGFloat = HubSize.statusGlyph + 4

    /// - Parameters:
    ///   - titleLanguage: the language of a title known not to be French (a PR title in
    ///     English), so VoiceOver reads it with the right voice (DESIGN §14).
    ///   - unreadGender: the gender of the item's noun, for "non lu" / "non lue".
    public init(
        _ title: String,
        titleLanguage: Locale.Language? = nil,
        leading: Leading = .none,
        context: [Part] = [],
        trailing: Trailing = .none,
        space: SpaceKind? = nil,
        isUnread: Bool = false,
        unreadGender: GrammaticalGender = .masculine,
        isDimmed: Bool = false,
        density: Density = .regular,
        indent: Int = 0,
        detail: String? = nil,
        capsules: [String] = [],
        accessibilityLabel: String? = nil,
        unfolded: Binding<Bool>? = nil,
        ages: RelativeAge = RelativeAge(),
        mark: String? = nil,
        @ViewBuilder unfold: () -> Unfold
    ) {
        self.mark = mark
        self.title = title
        self.titleLanguage = titleLanguage
        self.leading = leading
        self.context = context
        self.trailing = trailing
        self.space = space
        self.isUnread = isUnread
        self.unreadGender = unreadGender
        self.isDimmed = isDimmed
        self.density = density
        self.indent = indent
        self.detail = detail
        self.capsules = capsules
        customAccessibilityLabel = accessibilityLabel
        self.unfolded = unfolded
        self.ages = ages
        self.unfold = unfold()
    }

    /// Lets the context take two lines, for a row whose last words matter: where to answer it.
    public func wrappingContext(_ wraps: Bool) -> Self {
        var row = self
        row.wrapsContext = wraps
        return row
    }

    public var body: some View {
        VStack(alignment: .rowTitleColumn, spacing: 0) {
            TimelineView(.periodic(from: .now, by: isCountdown ? 1 : 60)) { timeline in
                header(now: HubClock.now(after: timeline.date))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(accessibilityText(now: HubClock.now(after: timeline.date))))
            }
            .accessibilityAddTraits(isCountdown ? .updatesFrequently : [])
            unfoldView
        }
        .padding(.vertical, verticalPadding)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .contentShape(.rect)
        #if os(macOS)
        .onHover { isPointed = $0 }
        #endif
        // One element: the header's label, then the unfolded lines, with the unfolded buttons
        // as custom actions, so VoiceOver, Voice Control and Switch Control reach them.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .modifier(CheckboxAccessibilityAction(leading: leading))
        .modifier(UnfoldAccessibilityAction(unfolded: unfolded))
    }

    @ViewBuilder
    private func header(now: Date) -> some View {
        if typeSize.isAccessibilitySize {
            accessibilityLayout(now: now)
        } else if isMacCompact {
            macCompactLayout(now: now)
        } else {
            standardLayout(now: now)
        }
    }

    private var isMacCompact: Bool {
        #if os(macOS)
        density == .compact
        #else
        false
        #endif
    }

    private func standardLayout(now: Date) -> some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            indentMark
            leadingView
                .frame(minWidth: HubSize.statusGlyph, minHeight: titleLine)
            VStack(alignment: .leading, spacing: lineSpacing) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    titleView
                    Spacer(minLength: Spacing.xs)
                    trailingView(now: now)
                }
                if !context.isEmpty || space != nil {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                        contextView
                        Spacer(minLength: 0)
                        if let space { SpaceMarker(space) }
                    }
                }
                detailView
                capsuleView
            }
            .alignmentGuide(.rowTitleColumn) { $0[.leading] }
        }
    }

    /// The Mac's compact row: glyph, title, context and age on one 28 pt line.
    private func macCompactLayout(now: Date) -> some View {
        HStack(alignment: .center, spacing: Spacing.s) {
            indentMark
            leadingView
                .frame(minWidth: HubSize.statusGlyph, minHeight: titleLine)
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                titleView
                    .layoutPriority(1)
                if !context.isEmpty {
                    contextView
                }
                Spacer(minLength: Spacing.xs)
                if let space { SpaceMarker(space) }
                trailingView(now: now)
            }
            .alignmentGuide(.rowTitleColumn) { $0[.leading] }
        }
    }

    private func accessibilityLayout(now: Date) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .top, spacing: Spacing.m) {
                indentMark
                leadingView.frame(minHeight: titleLine)
                titleView
            }
            contextView
            detailView
            HStack(spacing: Spacing.s) {
                trailingView(now: now)
                if let space {
                    Text(verbatim: "·").foregroundStyle(.secondary)
                    SpaceMarker(space)
                }
            }
            capsuleView
        }
    }

    @ViewBuilder
    private var indentMark: some View {
        if indent > 0 {
            Image(systemName: "arrow.turn.down.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .frame(minHeight: titleLine)
                .padding(.leading, CGFloat(indent - 1) * Spacing.l)
        }
    }

    @ViewBuilder
    private var leadingView: some View {
        switch leading {
        case .status(let status, let asLastSeen):
            StatusGlyph(status, asLastSeen: asLastSeen)
        case .checkbox(let isOn, let label, let action):
            RoundCheckbox(isOn: isOn, label: label, action: action)
        case .symbol(let name, let color, let solid):
            Image(systemName: name)
                .symbolRenderingMode(solid ? .monochrome : .hierarchical)
                .font(.body.weight(.medium))
                .foregroundStyle(color)
                .frame(width: symbolSlot)
        case .none:
            EmptyView()
        }
    }

    private var titleView: some View {
        let lift = titleLine * 0.2
        return HStack(alignment: .firstTextBaseline, spacing: Spacing.s - 2) {
            if isUnread {
                UnreadDot(gender: unreadGender)
                    .alignmentGuide(.firstTextBaseline) { $0.height + lift }
                    .transition(.opacity)
            }
            Text(title)
                .font(isUnread ? .hub.rowTitleUnread : .hub.rowTitle)
                .foregroundStyle(isDimmed ? .secondary : .primary)
                .lineLimit(titleLineLimit)
                .truncationMode(.tail)
                .typesettingLanguage(titleLanguage.map { .explicit($0) } ?? .automatic)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
        .animation(HubMotion.adapted(.easeOut(duration: 0.35), reduceMotion: reduceMotion), value: isUnread)
    }

    private var titleLineLimit: Int {
        if typeSize.isAccessibilitySize { return 4 }
        #if os(macOS)
        // DESIGN §4.1: one line on the Mac.
        return 1
        #else
        return density == .compact ? 1 : 2
        #endif
    }

    private var contextView: some View {
        Text(contextString)
            .font(.hub.rowContext)
            .foregroundStyle(Color.hub.rowSecondary)
            .lineLimit(typeSize.isAccessibilitySize ? 3 : density == .expanded || (wrapsContext && density != .compact) ? 2 : 1)
            .truncationMode(.tail)
            .opacity(isDimmed ? 0.8 : 1)
    }

    @ViewBuilder
    private var detailView: some View {
        if let detail {
            Text(detail)
                .font(.hub.rowContext)
                .foregroundStyle(Color.hub.rowSecondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var capsuleView: some View {
        if !capsules.isEmpty {
            FlowLayout(spacing: Spacing.xs, lineSpacing: Spacing.xs) {
                ForEach(capsules, id: \.self) { Chip($0, tone: .tint, size: .small, monospaced: true) }
            }
            .padding(.top, 2)
        }
    }

    @ViewBuilder
    private var unfoldView: some View {
        if unfolded?.wrappedValue == true {
            unfold
                .padding(.top, Spacing.s)
                .alignmentGuide(.rowTitleColumn) { $0[.leading] }
                .transition(HubMotion.slide(edge: .top, reduceMotion: reduceMotion))
        }
    }

    @ViewBuilder
    private func trailingView(now: Date) -> some View {
        HStack(spacing: Spacing.xs) {
            if let mark {
                Image(systemName: mark)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            switch trailing {
            case .age(let date):
                Text(ages.compact(date, now: now))
            case .countdown(let end):
                Text(timerInterval: now...max(now, end), countsDown: true)
            case .text(let text):
                Text(text)
            case .none:
                EmptyView()
            }
            if let unfolded {
                Button {
                    withAnimation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion)) {
                        unfolded.wrappedValue.toggle()
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .rotationEffect(.degrees(unfolded.wrappedValue ? 180 : 0))
                        .frame(width: 28, height: 28)
                        .hubTouchTarget()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                #if os(macOS)
                .opacity(isPointed || unfolded.wrappedValue ? 1 : 0)
                #endif
                .accessibilityLabel(Text(common: "common.more"))
                // The hit area is 44 pt; the row's height and the age's place are not.
                .padding(.vertical, chevronOverhang)
                .padding(.horizontal, chevronOverhang / 2)
            }
        }
        .font(.hub.meta)
        .foregroundStyle(Color.hub.rowSecondary)
        .lineLimit(1)
        .fixedSize()
    }

    private var chevronOverhang: CGFloat {
        #if os(iOS)
        -(HubSize.touchTarget - 20) / 2
        #else
        -6
        #endif
    }

    private var lineSpacing: CGFloat {
        #if os(macOS)
        1
        #else
        density == .compact ? 1 : 3
        #endif
    }

    private var verticalPadding: CGFloat {
        #if os(macOS)
        switch density {
        case .compact: Spacing.rowVerticalCompact
        // Two lines of 13 and 11 pt in 36 pt.
        case .regular: Spacing.xxs
        case .expanded: Spacing.rowVerticalCompact
        }
        #else
        density == .compact ? Spacing.rowVerticalCompact : Spacing.rowVerticalRegular
        #endif
    }

    private var minHeight: CGFloat {
        switch density {
        case .compact:
            #if os(macOS)
            HubSize.macRowCompact
            #else
            HubSize.touchTarget
            #endif
        case .regular, .expanded:
            #if os(macOS)
            HubSize.macRowComfortable
            #else
            HubSize.iPhoneRowMinimum
            #endif
        }
    }

    private var contextString: AttributedString {
        var result = AttributedString()
        for (index, part) in context.enumerated() {
            if index > 0 { result += AttributedString("\u{00A0}· ") }
            switch part {
            case .text(let text):
                result += AttributedString(text)
            case .ref(let ref):
                var piece = AttributedString(ref)
                piece.inlinePresentationIntent = .code
                result += piece
            case .status(let word, let status):
                var piece = AttributedString(word)
                piece.foregroundColor = status.textColor
                result += piece
            }
        }
        return result
    }

    /// "À traiter, fix(deps): bump foo, widgets #412, CI à réparer, il y a 2 heures, non lue",
    /// with the title tagged in its own language.
    private var isCountdown: Bool {
        if case .countdown = trailing { return true }
        return false
    }

    private func accessibilityText(now: Date) -> AttributedString {
        if let customAccessibilityLabel { return AttributedString(customAccessibilityLabel) }
        var before: [String] = []
        if case .status(let status, let asLastSeen) = leading {
            before.append(asLastSeen ? "\(status.word), \(CommonCopy.string("status.as_last_seen"))" : status.word)
        }
        var after: [String] = context.map {
            switch $0 {
            case .text(let text), .ref(let text), .status(let text, _): text
            }
        }
        if let detail { after.append(detail) }
        switch trailing {
        case .age(let date): after.append(ages.spoken(date, now: now))
        case .text(let text): after.append(text)
        case .countdown(let end): after.append(ages.spokenRemaining(until: end, now: now))
        case .none: break
        }
        if let space { after.append(space.name) }
        if isUnread { after.append(CommonCopy.unread(unreadGender)) }

        var spokenTitle = AttributedString(title)
        if let titleLanguage, let code = titleLanguage.languageCode?.identifier {
            spokenTitle.languageIdentifier = code
        }
        var result = AttributedString(before.map { $0 + ", " }.joined())
        result += spokenTitle
        result += AttributedString(after.map { ", " + $0 }.joined())
        return result
    }
}

extension ItemRow where Unfold == EmptyView {
    public init(
        _ title: String,
        titleLanguage: Locale.Language? = nil,
        leading: Leading = .none,
        context: [Part] = [],
        trailing: Trailing = .none,
        space: SpaceKind? = nil,
        isUnread: Bool = false,
        unreadGender: GrammaticalGender = .masculine,
        isDimmed: Bool = false,
        density: Density = .regular,
        indent: Int = 0,
        detail: String? = nil,
        capsules: [String] = [],
        accessibilityLabel: String? = nil,
        ages: RelativeAge = RelativeAge(),
        mark: String? = nil
    ) {
        self.init(
            title, titleLanguage: titleLanguage, leading: leading, context: context, trailing: trailing,
            space: space, isUnread: isUnread, unreadGender: unreadGender, isDimmed: isDimmed, density: density,
            indent: indent, detail: detail, capsules: capsules, accessibilityLabel: accessibilityLabel,
            unfolded: nil, ages: ages, mark: mark
        ) { EmptyView() }
    }
}

extension HorizontalAlignment {
    /// Where a row's title starts: the unfolded area and the list separator line up with it.
    enum RowTitleColumn: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.leading] }
    }

    static let rowTitleColumn = HorizontalAlignment(RowTitleColumn.self)
}

private struct CheckboxAccessibilityAction<Unfold: View>: ViewModifier {
    let leading: ItemRow<Unfold>.Leading

    func body(content: Content) -> some View {
        if case .checkbox(_, let label, let action) = leading {
            content.accessibilityAction(named: label) { action() }
        } else {
            content
        }
    }
}

private struct UnfoldAccessibilityAction: ViewModifier {
    let unfolded: Binding<Bool>?

    func body(content: Content) -> some View {
        if let unfolded {
            content.accessibilityAction(named: Text(common: "common.more")) { unfolded.wrappedValue.toggle() }
        } else {
            content
        }
    }
}

/// How much an `ItemRow` shows (DESIGN §4.1).
public enum RowDensity: Sendable {
    /// Mac lists, widgets: one line, 28 pt on the Mac.
    case compact
    /// iPhone: two-line title, 60 pt minimum. On the Mac, the comfortable 36 pt row: a
    /// one-line title over a one-line context.
    case regular
    /// The unfolded Duo: two-line title and two-line context.
    case expanded
}

/// The round checkbox of reminders: 24 pt drawn, 44 pt to hit.
public struct RoundCheckbox: View {
    let isOn: Bool
    let label: String
    let action: @MainActor () -> Void
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 22

    public init(isOn: Bool, label: String, action: @escaping @MainActor () -> Void) {
        self.isOn = isOn
        self.label = label
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(isOn ? Color.hub.tint : Color.secondary.opacity(0.6), lineWidth: 1.5)
                if isOn {
                    Circle().fill(Color.hub.tint).padding(3)
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.42, weight: .heavy))
                        .foregroundStyle(Color.hub.onTint)
                        .transition(.symbolEffect(.drawOn))
                }
            }
            .frame(width: size, height: size)
            .frame(width: HubSize.touchTarget, height: HubSize.touchTarget)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .padding(-(HubSize.touchTarget - size) / 2)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .sensoryFeedback(.success, trigger: isOn) { _, new in new }
        .animation(HubMotion.spring, value: isOn)
    }
}

/// An action of a row (DESIGN §4.3), given once and shown as a swipe, in the context menu (with
/// its key on the Mac) and as a VoiceOver custom action, so no action is swipe-only.
public struct ItemAction: Identifiable {
    public enum Role: Sendable {
        /// The row's primary clearing action: tinted, triggered by a full swipe.
        case primary
        case neutral
        case destructive
    }

    public let id: String
    let title: String
    let symbol: String
    let role: Role
    /// The single key of DESIGN §3.4 ("e", "a", "p", "s", "o"), acting on the focused row.
    let key: KeyEquivalent?
    /// False for an action offered in the context menu and to VoiceOver only, never as a swipe.
    let swipes: Bool
    let perform: @MainActor () -> Void

    public init(
        _ title: String,
        symbol: String,
        role: Role = .neutral,
        key: KeyEquivalent? = nil,
        swipes: Bool = true,
        perform: @escaping @MainActor () -> Void
    ) {
        id = title
        self.title = title
        self.symbol = symbol
        self.role = role
        self.key = key
        self.swipes = swipes
        self.perform = perform
    }

    /// The action bound to the typed characters, if any (case-insensitive).
    static func matching(_ characters: String, in actions: [ItemAction]) -> ItemAction? {
        let typed = characters.lowercased()
        guard typed.count == 1 else { return nil }
        return actions.first { action in
            action.key.map { String($0.character).lowercased() == typed } ?? false
        }
    }
}

extension EnvironmentValues {
    /// A row whose content is hidden offers no action: no swipe, no menu, none for VoiceOver.
    @Entry public var hidesItemActions = false
}

extension View {
    /// Attaches a row's actions as swipes, a context menu and VoiceOver custom actions.
    public func itemActions(leading: [ItemAction] = [], trailing: [ItemAction] = []) -> some View {
        modifier(ItemActionsModifier(leading: leading, trailing: trailing))
    }

    /// The row keys of DESIGN §3.4 for a list: on the focused row, an action's key runs it and
    /// Space unfolds it. Put it on the `List`; it only hears keys while the list has focus, so
    /// a text field never triggers it. `focused` is the list's selection.
    public func itemKeyboard<ID: Hashable>(
        focused: ID?,
        unfolded: Binding<Set<ID>>? = nil,
        actions: @escaping @MainActor (ID) -> [ItemAction]
    ) -> some View {
        modifier(ItemKeyboardModifier(focused: focused, unfolded: unfolded, actions: actions))
    }
}

struct ItemActionsModifier: ViewModifier {
    let offeredLeading: [ItemAction]
    let offeredTrailing: [ItemAction]
    @Environment(\.hidesItemActions) private var hidden

    init(leading: [ItemAction], trailing: [ItemAction]) {
        offeredLeading = leading
        offeredTrailing = trailing
    }

    private var leading: [ItemAction] { hidden ? [] : offeredLeading }
    private var trailing: [ItemAction] { hidden ? [] : offeredTrailing }

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                ForEach(leading.filter(\.swipes)) { button($0) }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                ForEach(trailing.filter(\.swipes)) { button($0) }
            }
            .contextMenu {
                ForEach(leading + trailing) { action in
                    Button(role: action.role == .destructive ? .destructive : nil, action: action.perform) {
                        Label(action.title, systemImage: action.symbol)
                    }
                    .modifier(MenuKey(key: action.key))
                }
            }
            .accessibilityActions {
                ForEach(leading + trailing) { action in
                    Button(action.title, action: action.perform)
                }
            }
    }

    private func button(_ action: ItemAction) -> some View {
        Button(role: action.role == .destructive ? .destructive : nil, action: action.perform) {
            Label(action.title, systemImage: action.symbol)
        }
        .tint(action.role == .primary ? Color.hub.tint : action.role == .destructive ? nil : Color.secondary)
    }
}

/// Shows an action's key beside it in the context menu.
private struct MenuKey: ViewModifier {
    let key: KeyEquivalent?

    func body(content: Content) -> some View {
        if let key {
            content.keyboardShortcut(key, modifiers: [])
        } else {
            content
        }
    }
}

struct ItemKeyboardModifier<ID: Hashable>: ViewModifier {
    let focused: ID?
    let unfolded: Binding<Set<ID>>?
    let actions: @MainActor (ID) -> [ItemAction]

    func body(content: Content) -> some View {
        content.onKeyPress(phases: .down) { press in
            guard press.modifiers.subtracting(.shift).isEmpty, let focused else { return .ignored }
            if press.key == .space, let unfolded {
                if unfolded.wrappedValue.contains(focused) {
                    unfolded.wrappedValue.remove(focused)
                } else {
                    unfolded.wrappedValue.insert(focused)
                }
                return .handled
            }
            guard let action = ItemAction.matching(press.characters, in: actions(focused)) else { return .ignored }
            action.perform()
            return .handled
        }
    }
}

/// The primary buttons of an unfolded row (DESIGN §4.1): side by side while they fit, stacked
/// full width otherwise. A label wraps, never truncates (DESIGN §12.2).
public struct RowActionButtons: View {
    public struct Item: Identifiable {
        public let id: String
        let title: String
        let symbol: String
        let isProminent: Bool
        let perform: @MainActor () -> Void

        public init(_ title: String, symbol: String, prominent: Bool = false, perform: @escaping @MainActor () -> Void) {
            id = title
            self.title = title
            self.symbol = symbol
            isProminent = prominent
            self.perform = perform
        }
    }

    let items: [Item]

    public init(_ items: [Item]) {
        self.items = items
    }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.s) {
                ForEach(items) { button($0, wraps: false) }
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: Spacing.s) {
                ForEach(items) { button($0, wraps: true).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
    }

    @ViewBuilder
    private func button(_ item: Item, wraps: Bool) -> some View {
        let label = Button(action: item.perform) {
            Label {
                Text(item.title)
                    .lineLimit(wraps ? nil : 1)
                    .fixedSize(horizontal: !wraps, vertical: true)
                    .multilineTextAlignment(.leading)
            } icon: {
                Image(systemName: item.symbol)
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: wraps ? .infinity : nil, alignment: .leading)
            .frame(minHeight: buttonHeight)
        }
        if item.isProminent {
            #if os(iOS)
            label
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color.hub.onTint)
            #else
            // The Mac greys the bezel of an inactive window and switches the label with it.
            label.buttonStyle(.borderedProminent)
            #endif
        } else {
            label.buttonStyle(.bordered)
        }
    }

    /// 44 pt on iOS (DESIGN §12.3), the bordered control's own height on the Mac.
    private var buttonHeight: CGFloat {
        #if os(iOS)
        HubSize.touchTarget - 14
        #else
        0
        #endif
    }
}
