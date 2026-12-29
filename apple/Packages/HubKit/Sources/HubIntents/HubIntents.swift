import AppIntents
import HubStore

/// App Intents and entities shared by the app, the widgets and the controls (ARCHITECTURE §2),
/// registered with the app and the widget extension through `HubIntentsPackage`. A20 owns
/// `LiveActivities/`, A18 owns `Notifications/`.
public enum HubIntents {
    /// The widget kinds, shared by the extension's configurations and `WidgetCenter` reloads.
    /// `<LINEUP_ID_PREFIX>.<name>`: the system keeps a placed widget by its kind, so a build
    /// installed over another keeps its widgets only with the same prefix.
    public enum Kind {
        public static var attention: String { LineupIdentity.scoped("attention") }
        public static var reminders: String { LineupIdentity.scoped("reminders") }
        public static var meals: String { LineupIdentity.scoped("meals") }
        public static var workout: String { LineupIdentity.scoped("workout") }
        public static var assistant: String { LineupIdentity.scoped("assistant") }
    }

    /// The control kinds of DESIGN §11.3, under the same prefix as the widgets.
    public enum Control {
        public static var mealPhoto: String { LineupIdentity.scoped("control.meal-photo") }
        public static var newReminder: String { LineupIdentity.scoped("control.new-reminder") }
        public static var resumeWorkout: String { LineupIdentity.scoped("control.resume-workout") }
        public static var timer: String { LineupIdentity.scoped("control.timer") }
        public static var talk: String { LineupIdentity.scoped("control.talk") }
    }
}

/// Lets the app and the widget extension see the intents and entities of this library.
public struct HubIntentsPackage: AppIntentsPackage {}
