import Foundation
import Testing
@testable import HubCore

@Suite("Elements with the one before them")
struct AdjacentTests {
    @Test("Each element carries its predecessor, the first none")
    func pairsWithPrevious() {
        let rows = [10, 20, 30].withPrevious
        #expect(rows.map(\.element) == [10, 20, 30])
        #expect(rows.map(\.previous) == [nil, 10, 20])
    }

    @Test("An empty list gives no rows")
    func empty() {
        #expect([Int]().withPrevious.isEmpty)
    }

    @Test("Rows built before the list shrinks keep their own neighbours")
    func survivesAShorterList() {
        var window = Array(0..<50)
        let rows = window.withPrevious
        window = Array(45..<50)
        #expect(rows[40].previous == 39)
        #expect(window.withPrevious.first?.previous == nil)
    }
}
