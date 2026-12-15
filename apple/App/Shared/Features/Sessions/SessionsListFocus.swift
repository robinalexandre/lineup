import SwiftUI

/// An open session takes the whole width (DESIGN §6.7): the sessions list steps aside. The Duo
/// always does it, with Back to the list; on the iPad and the Mac a toolbar control hides or
/// shows the list, and the choice stays on this device.
enum SessionsListFocus {
    static let key = "sessions.listHidden"

    static var label: (hidden: String, shown: String) {
        (SessionsCopy.string("sessions.list.show"), SessionsCopy.string("sessions.list.hide"))
    }

    static func title(hidden: Bool) -> String {
        hidden ? label.hidden : label.shown
    }
}
