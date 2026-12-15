import Foundation
import Testing
@testable import HubCore

@Suite("Session shortcuts")
struct SessionShortcutsTests {
    @Test("every shortcut has its own key")
    func distinctKeys() {
        let keys = SessionShortcut.allCases.map(\.key)
        #expect(Set(keys).count == keys.count)
    }

    @Test("no shortcut takes a key the apps already bind")
    func noCollision() {
        for shortcut in SessionShortcut.allCases {
            #expect(!SessionShortcut.reserved.contains(shortcut.key), "\(shortcut.rawValue)")
        }
    }

    @Test("keys read like the system menus")
    func display() {
        #expect(SessionShortcut.next.key.display == "⌃⌘↓")
        #expect(SessionShortcut.sendNow.key.display == "⇧⌘↩")
        #expect(SessionShortcut.approve.key.display == "⌥⌘Y")
    }

    @Test("answering and sending are guarded, the rest is not")
    func guarded() {
        let guarded = Set(SessionShortcut.allCases.filter(\.isGuarded))
        #expect(guarded == [.approve, .deny, .sendNow])
    }

    @Test("Return twice never allows: Cancel is the default and Allow waits for the sheet to settle")
    func confirmation() {
        let opened = Date()
        #expect(AllowConfirmation.defaultButton == .cancel)
        #expect(!AllowConfirmation.accepts(openedAt: opened, now: opened.addingTimeInterval(0.1)))
        #expect(AllowConfirmation.accepts(openedAt: opened, now: opened.addingTimeInterval(0.6)))
    }

    @Test("every group lists something")
    func groups() {
        for group in SessionShortcut.Group.allCases { #expect(!SessionShortcut.list(in: group).isEmpty) }
    }

    @Test("stepping stops at the ends and starts at the edge when nothing is open")
    func stepping() {
        let ids = ["a", "b", "c"]
        #expect(SessionStepper.step(ids, from: "a", by: 1) == "b")
        #expect(SessionStepper.step(ids, from: "c", by: 1) == "c")
        #expect(SessionStepper.step(ids, from: "a", by: -1) == "a")
        #expect(SessionStepper.step(ids, from: nil, by: 1) == "a")
        #expect(SessionStepper.step(ids, from: "zzz", by: -1) == "c")
        #expect(SessionStepper.step([], from: nil, by: 1) == nil)
    }
}
