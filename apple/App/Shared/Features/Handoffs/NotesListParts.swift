import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

// Pieces the Handoffs and Tâches lists share: the banners under the title, the section
// headers, the repo labels and the freshness footer (DESIGN §4.4, §10).

/// "À TOI · 3", with a chevron when the section folds (Terminés, Faites).
struct NotesSectionHeader: View {
    let title: String
    let count: Int
    var isExpanded: Binding<Bool>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let isExpanded {
            Button {
                withAnimation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion)) {
                    isExpanded.wrappedValue.toggle()
                }
            } label: {
                HStack(spacing: Spacing.s) {
                    label
                    Spacer(minLength: Spacing.s)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.hub.rowSecondary)
                        .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                }
                .contentShape(.rect)
                .hubTouchTarget(width: false)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "\(title), \(count)"))
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(Text(isExpanded.wrappedValue ? HandoffsCopy.string("notes.section.expanded") : HandoffsCopy.string("notes.section.collapsed")))
        } else {
            label
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var label: some View {
        HStack(spacing: Spacing.s) {
            Text(verbatim: title)
                .hubSectionHeaderStyle()
            Text(count, format: .number)
                .font(.hub.number(.footnote))
                .foregroundStyle(SectionHeaderColor.color)
                .contentTransition(.numericText())
        }
    }
}

/// The repo a group of notes belongs to, inside a section: `widgets`, or "Général".
struct NotesGroupLabel: View {
    let title: String
    let isRef: Bool

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: isRef ? "folder" : "tray")
                .imageScale(.small)
                .foregroundStyle(Color.hub.domainHandoffs)
            Text(verbatim: title)
                .font(isRef ? .hub.ref(.caption, weight: .medium) : .caption.weight(.medium))
                .foregroundStyle(SectionHeaderColor.color)
        }
        .padding(.top, Spacing.s)
        .accessibilityAddTraits(.isHeader)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: Spacing.xs, leading: Spacing.screenMargin, bottom: 0, trailing: Spacing.screenMargin))
        #if os(macOS)
        .selectionDisabled()
        #endif
    }
}

/// The banners of a list with cached notes: offline, failing, or past its freshness threshold.
struct NotesBanners<Value: Sendable>: View {
    let state: Loadable<Value>
    let freshness: Freshness?
    let retry: @MainActor () -> Void
    /// The stale sentence for a screen that is neither reminders nor handoffs, given when the
    /// data was refreshed as the footer says it (`RelativeAge.ago`, "il y a 2 j"); nil keeps
    /// "Rappels et handoffs…".
    var staleText: ((String) -> String)?

    var body: some View {
        // The timeline only ticks; `HubClock.now` is the time, as `isVisible` reads it.
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            let now = HubClock.now
            VStack(spacing: Spacing.s) {
                if let error = state.error, state.value != nil {
                    if error.isConnectivity {
                        if let at = freshness?.refreshedAt {
                            SourceBanner.offline(dataFrom: at)
                        } else {
                            SourceBanner(CommonCopy.offlineShort, symbol: "wifi.slash")
                        }
                    } else {
                        SourceBanner.error(NoteErrors.errorCase(error, dataFrom: freshness?.refreshedAt), now: now, retry: retry)
                    }
                } else if let freshness, let stale = SourceBanner.stale(freshness, now: now, retry: retry) {
                    if let staleText, let at = freshness.refreshedAt {
                        SourceBanner(
                            staleText(RelativeAge().ago(at, now: now)),
                            symbol: "exclamationmark.triangle.fill", tone: .caution,
                            action: SourceBanner.Action(CommonCopy.retry, perform: retry))
                    } else {
                        stale
                    }
                }
            }
        }
    }

    var isVisible: Bool {
        if state.error != nil, state.value != nil { return true }
        guard let freshness else { return false }
        return freshness.level(now: HubClock.now) == .stale
    }
}

extension View {
    /// A list row that holds a banner, an empty state or a footer: no separator, no fill.
    func notesChromeRow() -> some View {
        listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: Spacing.s, leading: Spacing.screenMargin, bottom: Spacing.s, trailing: Spacing.screenMargin))
            #if os(macOS)
            .selectionDisabled()
            #endif
    }
}

extension Sources {
    /// The config repo's freshness, for the chip and the stale banner ("Rappels et handoffs").
    var notesFreshness: Freshness? {
        notes.map {
            Freshness(source: .notes, refreshedAt: $0.refreshedAt, refreshedBy: $0.refreshedBy, lowPower: $0.isLowPower, errors: $0.errors)
        }
    }
}

/// First load with nothing cached: rows in the shape of the real ones (DESIGN §10).
struct NotesSkeleton: View {
    let sections: [(String, Int)]

    var body: some View {
        ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
            Section {
                ForEach(0..<section.1, id: \.self) { row in
                    SkeletonRow(seed: index * 3 + row)
                        .listRowSeparator(.hidden)
                }
            } header: {
                Text(verbatim: section.0).hubSectionHeaderStyle()
            }
        }
    }
}

/// A `List` that holds a selection on the Mac, where the row keys of DESIGN §3.4 act on it. On
/// the iPhone a tap opens the row, so there is nothing to select.
struct NotesList<Content: View>: View {
    @Binding var selection: String?
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        List(selection: $selection) { content }
        #else
        List { content }
        #endif
    }
}

extension View {
    /// The list keys `itemKeyboard` leaves to the screen (DESIGN §3.4): J and K move, Return
    /// opens the selected row, ⌘⌫ deletes it. They act only while the list has focus.
    func notesListKeys(
        ids: [String], selection: Binding<String?>,
        open: @escaping @MainActor (String) -> Void,
        delete: (@MainActor (String) -> Void)?
    ) -> some View {
        onKeyPress(phases: .down) { press in
            if press.key == .delete, press.modifiers == .command, let id = selection.wrappedValue, let delete {
                delete(id)
                return .handled
            }
            guard press.modifiers.isEmpty else { return .ignored }
            if press.key == .return, let id = selection.wrappedValue {
                open(id)
                return .handled
            }
            let step = switch press.characters.lowercased() {
            case "j": 1
            case "k": -1
            default: 0
            }
            guard step != 0, !ids.isEmpty else { return .ignored }
            let index = selection.wrappedValue.flatMap { ids.firstIndex(of: $0) }
            let next = index.map { min(max($0 + step, 0), ids.count - 1) } ?? (step > 0 ? 0 : ids.count - 1)
            selection.wrappedValue = ids[next]
            return .handled
        }
    }
}

/// The density of rows for a list this wide: two-line contexts on the open Duo.
func notesDensity(width: CGFloat) -> RowDensity {
    #if os(macOS)
    .regular
    #else
    width >= 600 ? .expanded : .regular
    #endif
}
