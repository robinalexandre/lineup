import AppKit
import HubAPI
import HubCore
import HubDesign
import SwiftUI
import XCTest

@testable import Lineup

/// The Mac's context menu on a row of « Nouveautés » (DESIGN §4.3: every row action is also in
/// the context menu): the menu SwiftUI builds for the real row on a right click. The menu itself
/// is drawn outside the app's windows, so no picture of it can be read back without the screen
/// recording permission; its items are checked instead.
@MainActor
final class TodayContextMenuTests: XCTestCase {
    private func load() -> AppModel {
        let model = AppModel.preview()
        let loaded = expectation(description: "overview")
        Task { @MainActor in
            await model.overview.refresh()
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 10)
        return model
    }

    func testANewsRowsContextMenuOffersMarquerCommeLu() throws {
        let model = load()
        let news = try XCTUnwrap(model.overview.state.value?.news)
        let actions = TodayActions(router: model.router, overview: model.overview, toasts: model.toasts, isProLocked: { false }, open: { _ in })
        let read = TodayCopy.string("today.action.read")
        let merged = try XCTUnwrap(news.first { $0.kind == .pr && $0.reason == .merged })
        XCTAssertEqual(try menuTitles(of: merged, actions: actions, model: model), [read], "a merged PR is only read")
        let issue = try XCTUnwrap(news.first { $0.kind == .issue })
        XCTAssertEqual(try menuTitles(of: issue, actions: actions, model: model).first, read)
        XCTAssertFalse(model.overview.isHidden(merged), "opening the menu writes nothing")
    }

    /// The titles of the menu a right click on the row opens.
    private func menuTitles(of item: AttentionItem, actions: TodayActions, model: AppModel) throws -> [String] {
        let size = CGSize(width: 560, height: 84)
        let row = List {
            TodayItemRow(item: item, showsSpace: true, asLastSeen: false)
                .itemActions(leading: actions.leading(for: item), trailing: actions.trailing(for: item))
        }
        .listStyle(.plain)
        .frame(width: size.width, height: size.height)
        .lineupEnvironment(model)
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: row)
        window.contentView = host
        window.orderFrontRegardless()
        defer {
            window.orderOut(nil)
            window.close()
        }
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        let point = CGPoint(x: size.width * 0.4, y: size.height / 2)
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        var target = host.hitTest(point)
        var menu: NSMenu?
        while let view = target, menu == nil {
            menu = view.menu(for: event)
            target = view.superview
        }
        return try XCTUnwrap(menu, "no context menu").items.filter { !$0.isSeparatorItem }.map(\.title)
    }
}
