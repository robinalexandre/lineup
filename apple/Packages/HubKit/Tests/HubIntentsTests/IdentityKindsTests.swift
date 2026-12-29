import Testing

@testable import HubIntents

/// Widget and control kinds and the Spotlight index follow `LINEUP_ID_PREFIX`, so a build
/// installed over another with the same prefix keeps what the system placed.
struct IdentityKindsTests {
    @Test("Kinds and the index carry the build's prefix, `lineup` by default")
    func kinds() {
        #expect(
            [HubIntents.Kind.attention, HubIntents.Kind.reminders, HubIntents.Kind.meals, HubIntents.Kind.workout,
             HubIntents.Kind.assistant]
                == ["lineup.attention", "lineup.reminders", "lineup.meals", "lineup.workout", "lineup.assistant"])
        #expect(
            [HubIntents.Control.mealPhoto, HubIntents.Control.newReminder, HubIntents.Control.resumeWorkout,
             HubIntents.Control.timer, HubIntents.Control.talk]
                == ["lineup.control.meal-photo", "lineup.control.new-reminder", "lineup.control.resume-workout",
                    "lineup.control.timer", "lineup.control.talk"])
        #expect(SpotlightIndexer.indexName == "lineup")
    }
}
