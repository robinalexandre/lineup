import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// How the session shortcuts reach the screen that acts on them: the composer, the prompt card and
/// the transcript each listen for their own, so the key map lives in one place (`SessionShortcut`).
enum SessionShortcutBus {
    static let name = Notification.Name("lineup.sessionShortcut")

    @MainActor
    static func post(_ shortcut: SessionShortcut) {
        guard !shortcut.isGuarded else { return }
        NotificationCenter.default.post(name: name, object: shortcut.rawValue)
    }
}

extension View {
    /// Runs `action` when the shortcut is pressed or chosen from the palette.
    func onSessionShortcut(_ shortcut: SessionShortcut, perform action: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: SessionShortcutBus.name)) { note in
            if (note.object as? String) == shortcut.rawValue { action() }
        }
    }
}

extension FocusedValues {
    /// What answers or sends, published by the visible card or composer of the key window's scene
    /// only, so a key never reaches a window or a transcript that is not in front.
    @Entry var sessionApprove: (@MainActor () -> Void)?
    @Entry var sessionDeny: (@MainActor () -> Void)?
    @Entry var sessionSendNow: (@MainActor () -> Void)?
}

private extension ShortcutKey {
    var keyEquivalent: KeyEquivalent {
        switch key {
        case "up": .upArrow
        case "down": .downArrow
        case "return": .return
        case "delete": .delete
        case "escape": .escape
        default: KeyEquivalent(key.first ?? " ")
        }
    }

    var modifiers: EventModifiers {
        var result: EventModifiers = []
        if command { result.insert(.command) }
        if option { result.insert(.option) }
        if shift { result.insert(.shift) }
        if control { result.insert(.control) }
        return result
    }
}

/// The session list's order on screen: the pinned ones, then each computer's repositories and
/// branches, as `SessionsList` draws them.
enum SessionOrder {
    static func visibleIDs(_ page: SessionsPage, archivedOnly: Bool, status: @escaping (SessionSummary) -> WorkStatus) -> [String] {
        let shown = page.sessions.filter { $0.isArchived == archivedOnly }
        let pinned = archivedOnly ? [] : shown.filter(\.isPinned)
        let tree = SessionTree(archivedOnly ? shown : shown.filter { !$0.isPinned }, status: status)
        let grouped = tree.computers.flatMap(\.repos).flatMap(\.branches).flatMap(\.sessions)
        return (pinned + grouped).map(\.id)
    }
}

/// The keys of the sessions screen for the Mac and for an iPad with a keyboard: hidden buttons
/// carrying the key equivalents, so they work from a text field too, and the help sheet (⌘/).
struct SessionShortcutKeys: ViewModifier {
    let step: (Int) -> Void
    var openSearch: (() -> Void)?
    @State private var showsHelp = false
    @FocusedValue(\.sessionApprove) private var approve
    @FocusedValue(\.sessionDeny) private var deny
    @FocusedValue(\.sessionSendNow) private var sendNow

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    key(.help) { showsHelp = true }
                    key(.next) { step(1) }
                    key(.previous) { step(-1) }
                    key(.composer) { SessionShortcutBus.post(.composer) }
                    key(.sendNow) { sendNow?() }
                    key(.changes) { SessionShortcutBus.post(.changes) }
                    key(.approve) { approve?() }
                    key(.deny) { deny?() }
                    if let openSearch { key(.palette, perform: openSearch) }
                }
                .opacity(0)
                .accessibilityHidden(true)
            }
            .onSessionShortcut(.help) { showsHelp = true }
            .sheet(isPresented: $showsHelp) { ShortcutHelpSheet() }
    }

    private func key(_ shortcut: SessionShortcut, perform action: @escaping () -> Void) -> some View {
        Button(SearchCopy.string("shortcuts.key.\(shortcut.rawValue)"), action: action)
            .keyboardShortcut(shortcut.key.keyEquivalent, modifiers: shortcut.key.modifiers)
    }
}

/// Every shortcut, by group, with its key.
struct ShortcutHelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(SessionShortcut.Group.allCases, id: \.self) { group in
                    Section(SearchCopy.string("shortcuts.group.\(group.rawValue)")) {
                        ForEach(SessionShortcut.list(in: group), id: \.self) { shortcut in
                            LabeledContent(SearchCopy.string("shortcuts.key.\(shortcut.rawValue)")) {
                                Text(shortcut.key.display).font(.body.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle(SearchCopy.string("shortcuts.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(SearchCopy.string("shortcuts.close")) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 400, minHeight: 440)
        #endif
    }
}
