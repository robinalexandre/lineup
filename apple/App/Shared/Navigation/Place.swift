import HubCore
import HubDesign
import SwiftUI

/// Every entry of the two hubs (DESIGN §6.1, §7.1) and of the Mac sidebar (§3.3). The hubs and
/// the sidebar list the same places, so a row and its sidebar item never disagree.
enum Place: String, Hashable, Sendable, CaseIterable {
    case today
    /// The chat with the assistant: the root of the assistant's tab on iPhone, a sidebar item
    /// on Mac.
    case chat
    case knowledge
    case pullRequests
    case reviews
    case pipelines
    case issues
    case proReminders
    case handoffs
    case sessions
    /// Santé: a row of the Perso hub on iPhone, a group of the Mac sidebar, holding `healthPlaces`.
    case health
    /// The programmes and sessions.
    case sport
    case meals
    /// Goals and this week at a glance (hub-api.md §30).
    case activity
    /// Mon profil: weight, goal and daily targets (hub-api.md §43).
    case healthProfile
    /// Projects (hub-api.md §33): a row of each hub and an item of each group on Mac.
    case proProjects
    case persoProjects
    case recipes
    case guides
    case persoReminders
    case tasks
    /// What the assistant knows of the user and does by herself (Portrait, Rêves, Relances,
    /// Sentinelle, Autorisations): an iPhone tab, a Mac sidebar item.
    case assistant
    /// The position this iPhone shares and the places it watches: a row of the Perso hub on
    /// iPhone, a Mac sidebar item.
    case places
    /// What the assistant does to the user's mail by itself (the rules, the offers, the last 30
    /// days of activity): a row of the Perso hub on iPhone, above Lieux; an item of the Perso
    /// group on Mac.
    case mails
    /// Veilles: searches and prices followed across sites (hub-api.md §26); a row of the Perso hub
    /// on iPhone, above Mails, and an item of the Perso group on Mac.
    case watches
    /// One animal's sounds learned from the user's recordings (hub-api.md §40, under test): a row
    /// of the Perso hub on iPhone and an item of the Perso group on Mac, only where the hub lists it.
    case animalTranslation
    /// The accounts and repositories the dev activity follows: the last row of the Pro hub on
    /// iPhone, the last item of the Pro group on Mac, only on a hub that has them (API level 4).
    case repos
    /// Comptes bancaires (hub-api.md §41): the personal banks in Perso; the business banks and
    /// Qonto in Pro, where the entry leaves when there are neither. One screen for both.
    case persoBanking
    case proBanking
    /// Mac sidebar foot, only while a timer runs.
    case timers

    static let proHub: [Place] = [.pullRequests, .reviews, .pipelines, .issues, .proReminders, .handoffs, .sessions, .proProjects, .proBanking, .knowledge, .repos]
    static let persoHub: [Place] = [.health, .guides, .persoReminders, .persoProjects, .tasks, .persoBanking, .knowledge, .animalTranslation, .watches, .mails, .places]
    static let proSidebar: [Place] = [.pullRequests, .reviews, .pipelines, .issues, .proReminders, .handoffs, .sessions, .proProjects, .proBanking, .repos]
    static let persoSidebar: [Place] = [.guides, .persoReminders, .persoProjects, .persoBanking, .animalTranslation, .watches, .mails]
    /// The Mac's assistant group: the first one the hub serves, the others under it.
    static let assistantSidebar: [Place] = [.chat, .assistant, .tasks]

    /// What Santé holds, on every device.
    static let healthPlaces: [Place] = [.meals, .recipes, .sport, .activity, .healthProfile]

    /// Its list has a button of its own to add to it.
    var createsItems: Bool {
        [.handoffs, .proReminders, .persoReminders, .sessions, .proProjects, .persoProjects, .watches, .activity, .sport].contains(self)
    }

    static func hub(_ space: Space) -> [Place] { space == .pro ? proHub : persoHub }

    var title: String {
        self == .assistant || self == .chat ? HubCapabilities.savedAssistantName : ShellCopy.string("shell.place.\(rawValue)")
    }

    /// The place whose list `route` is, for the line under its title. Aujourd'hui, the chat and
    /// the assistant's page draw a header of their own.
    static func explained(by route: Route) -> Place? {
        allCases.first { place in
            ![.today, .chat, .assistant].contains(place)
                && (place.route() == route || place == .knowledge && Place.parent(of: route) == .knowledge && route.isList)
        }
    }

    /// What the place is for: under its title, on its sidebar item, and on its row when there is
    /// nothing to count yet or the source failed.
    var fallback: String { ShellCopy.string("shell.place.\(rawValue).about") }

    var symbol: String {
        switch self {
        case .today: "tray.full"
        case .chat: "bubble.left.and.text.bubble.right"
        case .knowledge: "point.3.connected.trianglepath.dotted"
        case .pullRequests: "arrow.triangle.pull"
        case .reviews: "eye"
        case .pipelines: "bolt.horizontal"
        case .issues: "smallcircle.filled.circle"
        case .proReminders, .persoReminders: "bell"
        case .handoffs: "arrow.left.arrow.right"
        case .sessions: "text.bubble"
        case .sport: "figure.strengthtraining.traditional"
        case .meals: "fork.knife"
        case .activity: "figure.walk"
        case .health: "heart.text.square"
        case .healthProfile: "person.text.rectangle"
        case .proProjects, .persoProjects: "flag"
        case .recipes: "frying.pan"
        case .guides: "list.bullet.clipboard"
        case .tasks: "sparkles"
        case .assistant: "sparkles"
        case .places: "mappin.and.ellipse"
        case .mails: "envelope"
        case .watches: "binoculars"
        case .animalTranslation: "pawprint"
        case .repos: "folder.badge.gearshape"
        case .persoBanking, .proBanking: "building.columns"
        case .timers: "timer"
        }
    }

    /// Domain colours tint symbols only (DESIGN §12.1); Pro places keep the app tint.
    var tint: Color {
        switch self {
        case .sport, .activity, .health, .healthProfile: .hub.domainSport
        case .meals: .hub.domainMeals
        case .recipes: .hub.domainRecipes
        case .guides: .hub.domainGuides
        case .proReminders, .persoReminders: .hub.domainReminders
        case .handoffs: .hub.domainHandoffs
        case .tasks, .assistant, .chat: .hub.assistantText
        case .timers: .hub.timerAlarm
        default: .hub.tint
        }
    }

    /// The space a place belongs to; `nil` for the cross-space ones.
    var space: Space? {
        switch self {
        case .today, .chat, .knowledge, .assistant, .places, .mails, .timers: nil
        case .pullRequests, .reviews, .pipelines, .issues, .proReminders, .handoffs, .sessions, .repos, .proProjects, .proBanking: .pro
        case .health, .healthProfile, .sport, .meals, .activity, .recipes, .guides, .persoReminders, .tasks, .watches, .animalTranslation, .persoProjects, .persoBanking: .perso
        }
    }

    /// The iPhone hub whose list holds the place: its space, and Perso for Lieux and Mails.
    var phoneHub: Space? {
        self == .places || self == .mails ? .perso : space
    }

    /// The route the place opens. Savoir takes the space filter of the hub it was opened from.
    func route(from hub: Space? = nil) -> Route {
        switch self {
        case .today: .today(.inbox)
        case .chat: .chat(.threads)
        case .knowledge: .knowledge(.home(space: hub))
        case .pullRequests: .dev(.pullRequests)
        case .reviews: .dev(.reviews)
        case .pipelines: .dev(.pipelines)
        case .issues: .dev(.issues)
        case .proReminders: .reminders(.list(space: .pro))
        case .persoReminders: .reminders(.list(space: .perso))
        case .handoffs: .handoffs(.list)
        case .sessions: .sessions(.list)
        case .sport: .sport(.home)
        case .meals: .meals(.day(nil))
        case .activity: .activity
        case .health: .health(.home)
        case .healthProfile: .health(.profile)
        case .proProjects: .projects(.list(space: .pro))
        case .persoProjects: .projects(.list(space: .perso))
        case .recipes: .recipes(.list(kind: .recipe))
        case .guides: .recipes(.list(kind: .guide))
        case .tasks: .tasks(.list)
        case .assistant: .settings(.assistantHome)
        case .places: .settings(.placesHome)
        case .mails: .settings(.mailsHome)
        case .watches: .watches(.list)
        case .animalTranslation: .animalTranslation
        case .repos: .dev(.repos(nil))
        case .persoBanking: .banking(.accounts(space: .perso))
        case .proBanking: .banking(.accounts(space: .pro))
        case .timers: .timers(.board)
        }
    }

    /// The place whose list holds `route`, so a deep link lands under the right sidebar item
    /// and on the right hub row, with Back leading to that list.
    static func parent(of route: Route) -> Place? {
        switch route {
        case .today: .today
        case .hub: nil
        case .dev(let dev):
            switch dev {
            case .pullRequests, .pullRequest, .checkSteps, .pullRequestFiles, .ackPullRequest, .snoozePullRequest, .park, .delegate:
                .pullRequests
            case .reviews, .review: .reviews
            case .pipelines, .run, .ackRun, .deployment: .pipelines
            case .issues, .issue: .issues
            case .repos: .repos
            case .sendToSession(let request): request.about.kind == .build ? .pipelines : .pullRequests
            }
        case .reminders(.list(let space)), .reminders(.new(let space)): space == .perso ? .persoReminders : .proReminders
        case .reminders: nil
        case .handoffs: .handoffs
        case .tasks: .tasks
        case .sessions: .sessions
        case .sport, .runner: .sport
        case .recipes(.list(let kind)): kind == .guide ? .guides : .recipes
        case .recipes, .guide: .recipes
        case .timers: .timers
        case .meals: .meals
        case .activity: .activity
        case .health(.home): .health
        case .health(.profile): .healthProfile
        case .projects(.list(let space)), .projects(.plan(_, let space)): space == .pro ? .proProjects : .persoProjects
        case .knowledge: .knowledge
        case .banking(let route): route.space == .pro ? .proBanking : .persoBanking
        case .settings(.assistantHome), .settings(.followUps), .settings(.sentinel), .settings(.approvals),
            .settings(.portrait), .settings(.portraitFacts), .settings(.portraitGuesses), .settings(.dreams), .settings(.assistantCard),
            .settings(.assistantIdentity), .settings(.mailSend), .settings(.payments):
            .assistant
        case .settings(.placesHome), .settings(.places): .places
        case .settings(.mailsHome): .mails
        case .watches: .watches
        case .animalTranslation: .animalTranslation
        case .settings(.repos): .repos
        case .chat: .chat
        case .search, .onboarding, .settings: nil
        }
    }
}
