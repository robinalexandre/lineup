import Foundation

/// An element with the one before it, taken from a single snapshot of a list.
///
/// A row built in a lazy SwiftUI container can be evaluated after its list was replaced; reading
/// the neighbour from the live list by an old position then runs past its end.
public struct Adjacent<Element> {
    public let element: Element
    public let previous: Element?

    public init(element: Element, previous: Element?) {
        self.element = element
        self.previous = previous
    }
}

public extension Array {
    /// Every element paired with the element before it.
    var withPrevious: [Adjacent<Element>] {
        indices.map { Adjacent(element: self[$0], previous: $0 > startIndex ? self[$0 - 1] : nil) }
    }
}
