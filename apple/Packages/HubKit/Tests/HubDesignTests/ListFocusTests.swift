import Testing
@testable import HubDesign

@Suite("List focus")
struct ListFocusTests {
    private let isList: (String) -> Bool = { $0.hasPrefix("list") }

    @Test("The list steps aside only on two panes, for an item that wants the width, forced or chosen")
    func hidesTheList() {
        #expect(ListFocus.hidesList(isSplit: true, itemFocuses: true, forced: true, preferred: false))
        #expect(ListFocus.hidesList(isSplit: true, itemFocuses: true, forced: false, preferred: true))
        #expect(!ListFocus.hidesList(isSplit: true, itemFocuses: true, forced: false, preferred: false))
        #expect(!ListFocus.hidesList(isSplit: true, itemFocuses: false, forced: true, preferred: true))
        #expect(!ListFocus.hidesList(isSplit: false, itemFocuses: true, forced: true, preferred: true))
    }

    @Test("The detail item is the first value after the leading lists")
    func detailItem() {
        #expect(ListFocus.detailItem(in: ["list.a", "list.b", "item", "pushed"], isList: isList) == "item")
        #expect(ListFocus.detailItem(in: ["list.a"], isList: isList) == nil)
        #expect(ListFocus.detailItem(in: [], isList: isList) == nil)
    }

    @Test("Closing the detail keeps the lists and drops the item and what it pushed")
    func closingDetail() {
        #expect(ListFocus.closingDetail(of: ["list.a", "item", "pushed"], isList: isList) == ["list.a"])
        #expect(ListFocus.closingDetail(of: ["item"], isList: isList).isEmpty)
    }
}
