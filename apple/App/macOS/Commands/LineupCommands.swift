import HubCore
import HubDesign
import SwiftUI

/// The Mac menus and key map (DESIGN §3.4): Fichier, Édition, Présentation, Aller, Élément, read
/// from `ItemActions` and `SectionActions`. Every row action is here as well as in the row's
/// context menu, so nothing depends on hover. The single-letter keys (E, A, P, S, O, Space,
/// J K) belong to the focused list (`itemKeyboard`), never to the menu, so a text field keeps
/// its letters.
struct LineupCommands: Commands {
    let model: AppModel

    @FocusedValue(\.itemActions) private var item
    @FocusedValue(\.sectionActions) private var section
    @FocusedBinding(\.lineupPalette) private var palette
    @FocusedBinding(\.lineupInspector) private var inspector
    @FocusedValue(\.lineupOutline) private var outline
    @FocusedValue(\.lineupKnowledgeMap) private var map

    init(model: AppModel) {
        self.model = model
        CommandKeyMonitor.shared.install()
    }

    var body: some Commands {
        let _ = CommandKeyMonitor.shared.update(item)
        fileMenu
        editMenu
        viewMenu
        goMenu
        itemMenu
        CommandGroup(replacing: .help) {
            Button(SettingsCopy.string("settings.section.help")) {
                SearchNavigation.go(to: .settings(.section(.help)), model: model)
            }
        }
    }

    // MARK: Fichier

    @CommandsBuilder private var fileMenu: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(SearchCopy.string("menu.file.new")) { section?.newItem?() }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(section?.newItem == nil)
            Button(SearchCopy.string("menu.file.compose")) { showPalette(">") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(palette == nil)
            Menu(SearchCopy.string("menu.file.create")) {
                ForEach(ComposeEntry.all) { entry in
                    Button {
                        SearchNavigation.go(to: entry.route, model: model)
                    } label: {
                        Label(entry.title, systemImage: entry.symbol)
                    }
                }
            }
            Divider()
            Button(SearchCopy.string("menu.file.refresh")) { refresh() }
                .keyboardShortcut("r", modifiers: .command)
        }
    }

    // MARK: Édition

    @CommandsBuilder private var editMenu: some Commands {
        CommandGroup(after: .pasteboard) {
            Divider()
            Button(SearchCopy.string("menu.edit.copy_link")) { item?.copyLink?() }
                .disabled(item?.copyLink == nil)
            Button(SearchCopy.string("menu.edit.copy_prompt")) { item?.copyAsPrompt?() }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(item?.copyAsPrompt == nil)
            Button(SearchCopy.string("menu.edit.delete")) { item?.delete?() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(item?.delete == nil)
        }
        CommandGroup(after: .textEditing) {
            Divider()
            Button(SearchCopy.string("menu.edit.find")) { section?.find?() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(section?.find == nil)
            Button(SearchCopy.string("menu.edit.find_everywhere")) { showPalette("") }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(palette == nil)
        }
    }

    // MARK: Présentation

    @CommandsBuilder private var viewMenu: some Commands {
        CommandGroup(before: .toolbar) {
            scopeToggle(.all, key: "1")
            scopeToggle(.pro, key: "2")
            scopeToggle(.perso, key: "3")
            Divider()
            Button(SearchCopy.string(inspector == true ? "menu.view.inspector.hide" : "menu.view.inspector.show")) {
                inspector?.toggle()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(inspector == nil)
            Button(SearchCopy.string("menu.view.outline")) { outline?() }
                .keyboardShortcut("0", modifiers: [.command, .option])
                .disabled(outline == nil)
            Divider()
            Button(SearchCopy.string("menu.view.map")) { map?.showMap?() }
                .disabled(map?.showMap == nil)
            Button(SearchCopy.string("menu.view.list")) { map?.showList?() }
                .disabled(map?.showList == nil)
            Button(SearchCopy.string("menu.view.overview")) { map?.overview?() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(map?.overview == nil)
            Button(SearchCopy.string("menu.view.zoom_in")) { map?.zoomIn?() }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(map?.zoomIn == nil)
            Button(SearchCopy.string("menu.view.zoom_out")) { map?.zoomOut?() }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(map?.zoomOut == nil)
            Toggle(SearchCopy.string("menu.view.expired"), isOn: Binding {
                map?.showsExpired ?? false
            } set: { _ in
                map?.toggleExpired?()
            })
            .disabled(map?.toggleExpired == nil)
            Divider()
        }
    }

    private func scopeToggle(_ scope: Scope, key: KeyEquivalent) -> some View {
        Toggle(SearchCopy.string("menu.view.scope.\(scope.rawValue)"), isOn: Binding {
            model.scope == scope
        } set: { isOn in
            if isOn { model.scope = scope }
        })
        .keyboardShortcut(key, modifiers: .command)
    }

    // MARK: Aller

    @CommandsBuilder private var goMenu: some Commands {
        CommandMenu(SearchCopy.string("menu.go")) {
            Button(SearchCopy.string("menu.go.palette")) {
                if palette == true { palette = false } else { showPalette("") }
            }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(palette == nil)
            Button(SearchCopy.string("search.place.today")) { SearchNavigation.go(to: .today(.inbox), model: model) }
                .keyboardShortcut("t", modifiers: .command)
            Divider()
            ForEach(PalettePlace.all(scope: model.scope, missing: model.capabilities.missing).dropFirst(), id: \.id) { place in
                Button {
                    SearchNavigation.go(to: place.route, model: model)
                } label: {
                    Label(place.title, systemImage: place.symbol)
                }
            }
            Divider()
            Button(SearchCopy.string("menu.go.previous_note")) { map?.previousNote?() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(map?.previousNote == nil)
            Button(SearchCopy.string("menu.go.next_note")) { map?.nextNote?() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(map?.nextNote == nil)
        }
    }

    // MARK: Élément

    @CommandsBuilder private var itemMenu: some Commands {
        CommandMenu(SearchCopy.string("menu.item")) {
            Button(SearchCopy.string("menu.item.done")) { item?.markDone?() }
                .disabled(item?.markDone == nil)
            Button(SearchCopy.string("menu.item.ack")) { item?.acknowledge?() }
                .disabled(item?.acknowledge == nil)
            Button(SearchCopy.string("menu.item.park")) { item?.park?() }
                .disabled(item?.park == nil)
            Button(SearchCopy.string("menu.item.snooze")) { item?.snooze?() }
                .disabled(item?.snooze == nil)
            Divider()
            // While the palette is shown, ⌘Return lists the selected result's actions: the key
            // monitor takes it first, and the item gives the key up so no menu can consume it.
            Button(SearchCopy.string("menu.item.browser")) { item?.openInBrowser?() }
                .keyboardShortcut(palette == true ? nil : KeyboardShortcut(.return, modifiers: .command))
                .disabled(item?.openInBrowser == nil)
            Divider()
            Text(SearchCopy.string("menu.item.keys"))
        }
    }

    // MARK: Actions

    private func showPalette(_ query: String) {
        PaletteLaunch.query = query
        palette = true
    }

    private func refresh() {
        if let refresh = section?.refresh {
            Task { await refresh() }
        } else {
            Task { await PalettePerformer.refreshEverything(model) }
        }
    }
}

/// The entries of the compose menu (DESIGN §3.1), in its order.
private struct ComposeEntry: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let route: Route

    static var all: [ComposeEntry] {
        [
            ComposeEntry(id: "reminder", title: SearchCopy.string("search.verb.reminder.new"), symbol: "bell.badge", route: .reminders(.new(space: nil))),
            ComposeEntry(id: "meal.photo", title: SearchCopy.string("search.verb.meal.photo"), symbol: "camera", route: .meals(.new(day: nil, capture: .photo))),
            ComposeEntry(id: "meal.text", title: SearchCopy.string("search.verb.meal.text"), symbol: "fork.knife", route: .meals(.new(day: nil, capture: .text))),
            ComposeEntry(id: "workout", title: SearchCopy.string("search.verb.workout.done"), symbol: "checkmark.seal", route: .sport(.newLog(guideID: nil))),
            ComposeEntry(id: "handoff", title: SearchCopy.string("search.verb.handoff.new"), symbol: "arrow.left.arrow.right", route: .handoffs(.new)),
            ComposeEntry(id: "timer", title: SearchCopy.string("search.verb.timer.new"), symbol: "timer", route: .timers(.new)),
        ]
    }
}

/// What the palette opens on when a menu shows it: ⇧⌘N opens it on the verbs (`>`).
@MainActor
enum PaletteLaunch {
    static var query = ""

    /// Read once by the panel as it appears.
    static func take() -> String {
        defer { query = "" }
        return query
    }
}

/// What the knowledge map publishes for the menus (DESIGN §7.12.6), with
/// `.focusedSceneValue(\.lineupKnowledgeMap, …)`. A `nil` action greys out its item.
struct KnowledgeMapActions {
    var showMap: (@MainActor () -> Void)?
    var showList: (@MainActor () -> Void)?
    var overview: (@MainActor () -> Void)?
    var zoomIn: (@MainActor () -> Void)?
    var zoomOut: (@MainActor () -> Void)?
    var showsExpired = false
    var toggleExpired: (@MainActor () -> Void)?
    var previousNote: (@MainActor () -> Void)?
    var nextNote: (@MainActor () -> Void)?
}

extension FocusedValues {
    /// The ⌘K palette's presentation, published by the window that overlays it.
    @Entry var lineupPalette: Binding<Bool>?
    /// The detail's inspector (⌥⌘I).
    @Entry var lineupInspector: Binding<Bool>?
    /// The transcript's outline (⌥⌘0).
    @Entry var lineupOutline: (@MainActor () -> Void)?
    @Entry var lineupKnowledgeMap: KnowledgeMapActions?
}
