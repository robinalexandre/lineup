import Foundation
import HubAPI
import HubCore
import HubDesign

/// The words of Recettes, Guides, the overview and the cooking stepper (`Recipes.xcstrings`).
enum RecipesCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "Recipes", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func listTitle(_ kind: GuideKind) -> String {
        kind == .guide ? string("recipes.title.guide") : string("recipes.title.recipe")
    }

    static func kicker(_ kind: GuideKind) -> String {
        kind == .guide ? string("recipes.kicker.guide") : string("recipes.kicker.recipe")
    }

    static func checklistTitle(_ kind: GuideKind) -> String {
        kind == .guide ? string("recipes.checklist.equipment") : string("recipes.checklist.ingredients")
    }

    static var empty: String { string("recipes.empty") }
    static var start: String { string("recipes.start") }
    static var startShort: String { string("recipes.start.short") }
    static var resume: String { string("recipes.resume") }
    static var resumeShort: String { string("recipes.resume.short") }
    static var restart: String { string("recipes.restart") }
    static var stopStepper: String { string("recipes.stepper.stop") }
    static var uncheckAll: String { string("recipes.checklist.uncheck_all") }
    static var check: String { string("recipes.checklist.check") }
    static var uncheck: String { string("recipes.checklist.uncheck") }
    static var nothingToPrepare: String { string("recipes.checklist.empty") }
    static var stepsTitle: String { string("recipes.steps.title") }
    static var timersTitle: String { string("recipes.timers.title") }
    static var previous: String { string("recipes.stepper.previous") }
    static var next: String { string("recipes.stepper.next") }
    static var finish: String { string("recipes.stepper.finish") }
    static var noSteps: String { string("recipes.stepper.no_steps") }
    static var progress: String { string("recipes.stepper.progress") }

    static func finishedToast(_ kind: GuideKind) -> String {
        kind == .guide ? string("recipes.stepper.done.guide") : string("recipes.stepper.done.recipe")
    }

    /// "5 étapes".
    static func steps(_ count: Int) -> String { string("recipes.steps \(count)") }
    /// "Étape 3 sur 8".
    static func stepPosition(_ number: Int, of count: Int) -> String { string("recipes.step.position \(number) \(count)") }
    /// "Étape 3", the spoken name of a numbered step.
    static func stepNumber(_ number: Int) -> String { string("recipes.step.number \(number)") }
    /// "En cours · étape 3".
    static func inProgress(_ number: Int) -> String { string("recipes.in_progress \(number)") }
    /// "2 sur 5", the ticked ingredients.
    static func checked(_ count: Int, of total: Int) -> String { string("recipes.checklist.count \(count) \(total)") }

    /// "45 min", "1 h 30".
    static func duration(minutes: Int) -> String { Formatters.duration(minutes * 60) }

    // MARK: Recipe actions

    static var addMeal: String { string("recipes.action.add_meal") }
    static var askAssistant: String { string("recipes.action.ask_assistant") }
    static var see: String { string("recipes.action.see") }

    static func deleteAction(_ kind: GuideKind) -> String {
        kind == .guide ? string("recipes.action.delete.guide") : string("recipes.action.delete.recipe")
    }

    static func deleteTitle(_ kind: GuideKind) -> String {
        kind == .guide ? string("recipes.delete.title.guide") : string("recipes.delete.title.recipe")
    }

    static func deleteMessage(_ kind: GuideKind) -> String {
        kind == .guide ? string("recipes.delete.message.guide") : string("recipes.delete.message.recipe")
    }

    static func deletedToast(_ kind: GuideKind) -> String {
        kind == .guide ? string("recipes.toast.deleted.guide") : string("recipes.toast.deleted.recipe")
    }

    static func savedToast(_ kind: GuideKind) -> String {
        kind == .guide ? string("recipes.toast.saved.guide") : string("recipes.toast.saved.recipe")
    }

    static func editTitle(_ kind: GuideKind) -> String {
        kind == .guide ? string("recipes.edit.title.guide") : string("recipes.edit.title.recipe")
    }

    static func mealAdded(_ title: String) -> String { string("recipes.toast.meal_added \(title)") }
    static var asked: String { string("recipes.toast.asked") }

    static func outboxEdit(_ title: String) -> String { string("recipes.outbox.edit \(title)") }
    static func outboxDelete(_ title: String) -> String { string("recipes.outbox.delete \(title)") }
    static var outboxAsk: String { string("recipes.outbox.ask") }

    /// "1,5 portion", "2 portions": French counts below two in the singular, other languages one only.
    static func portions(_ value: Double) -> String {
        let number = value.formatted(.number.precision(.fractionLength(0...2)).locale(.hub))
        let singular = HubLanguage.isFrench ? value < 2 : value == 1
        return singular ? string("recipes.meal.portion.one \(number)") : string("recipes.meal.portion.other \(number)")
    }

    /// "L’assistant cherche…", "2 nouvelles recettes de l’assistant", "L’assistant n’a pas pu répondre…".
    static func assistantStatus(_ request: AssistantRequest, kind: GuideKind = .recipe, found: Int) -> String {
        switch request.status {
        case .queued, .running: kind == .guide ? string("recipes.assistant.running.guide") : string("recipes.assistant.running")
        case .done where found == 0: string("recipes.assistant.done.none")
        case .done: kind == .guide ? string("recipes.assistant.done.guide") : string("recipes.assistant.done \(found)")
        case .failed, .unknown: string("recipes.assistant.failed")
        }
    }

    /// The message to the assistant the options write until the person changes it.
    static func prompt(ingredients: [String], count: Int, maxMinutes: Int?, servings: Int?) -> String {
        let list = ingredients.formatted(.list(type: .and).locale(.hub))
        var parts: [String] = []
        switch (ingredients.isEmpty, count) {
        case (true, 1): parts.append(string("recipes.ask.prompt.one.free"))
        case (true, _): parts.append(string("recipes.ask.prompt.many.free \(count)"))
        case (false, 1): parts.append(string("recipes.ask.prompt.one \(list)"))
        case (false, _): parts.append(string("recipes.ask.prompt.many \(count) \(list)"))
        }
        if let maxMinutes { parts.append(string("recipes.ask.prompt.time \(maxMinutes)")) }
        if let servings { parts.append(string("recipes.ask.prompt.servings \(servings)")) }
        parts.append(count == 1 ? string("recipes.ask.prompt.save.one") : string("recipes.ask.prompt.save.many"))
        return parts.joined(separator: " ")
    }

    /// The message for a guide; empty until the person says what they want to do.
    static func guidePrompt(_ subject: String) -> String {
        let subject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        return subject.isEmpty ? "" : string("recipes.ask.prompt.guide \(subject)")
    }

    /// The error of DESIGN §10 that a failed fetch shows.
    static func errorCase(_ error: APIError, lastSync: Date?) -> ErrorCase {
        switch error {
        case .unauthorized, .notPaired: .unauthorized
        case .notFound: .notFound
        case .rateLimited: .rateLimited
        case .upstream: .upstream(dataFrom: lastSync)
        case .tooLarge: .tooLarge
        default: error.isConnectivity ? .offline : .server(lastSync: lastSync)
        }
    }
}
