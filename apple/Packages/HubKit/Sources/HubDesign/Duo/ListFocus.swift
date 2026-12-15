import Foundation

/// An open item that takes the whole width (DESIGN §19.3): the list pane steps aside while the
/// item that would sit beside it is one the screen wants full width (a session's transcript).
public enum ListFocus {
    /// The list pane is hidden: two panes, an item that wants the width, and either the device
    /// always gives it (the Duo) or the person hid the list (iPad).
    public static func hidesList(isSplit: Bool, itemFocuses: Bool, forced: Bool, preferred: Bool) -> Bool {
        isSplit && itemFocuses && (forced || preferred)
    }

    /// The item of the detail pane: the first value after the leading lists.
    public static func detailItem<Value>(in path: [Value], isList: (Value) -> Bool) -> Value? {
        let count = listPaneCount(path, isList: isList)
        return path.indices.contains(count) ? path[count] : nil
    }

    /// The path with the detail pane's item (and what it pushed) closed: back to the list.
    public static func closingDetail<Value>(of path: [Value], isList: (Value) -> Bool) -> [Value] {
        Array(path.prefix(listPaneCount(path, isList: isList)))
    }
}
