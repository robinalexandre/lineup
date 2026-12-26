import AppIntents
import Foundation
import HubAPI
import HubCore
import SwiftUI

/// "Ouvrir la PR <numéro>".
public struct OpenPullRequestIntent: OpenIntent {
    public static let title: LocalizedStringResource = "Ouvrir la PR"
    public static let supportedModes: IntentModes = .foreground(.immediate)
    public static let description = IntentDescription("Ouvre une pull request suivie dans Lineup, par son numéro ou son titre.")

    @Parameter(title: "PR", requestValueDialog: "Quel numéro de PR ?")
    public var target: PullRequestEntity

    public init() {}

    public func perform() async throws -> some IntentResult {
        PendingLink.open(HubLinks.pullRequest(target.id))
    }
}

/// "Chercher dans mes sessions": the server's full-text search, answered in Siri; a result
/// opens its transcript.
public struct SearchSessionsIntent: AppIntent {
    public static let title: LocalizedStringResource = "Chercher dans mes sessions"
    public static let description = IntentDescription("Cherche un mot dans les titres et les messages de tes sessions de code.")
    public static let supportedModes: IntentModes = .background
    /// Session titles are Pro: never spoken on a locked phone.
    public static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Recherche", requestValueDialog: "Que cherches-tu ?")
    public var query: String

    public init() {}

    public static var parameterSummary: some ParameterSummary {
        Summary("Chercher \(\.$query) dans mes sessions")
    }

    public func perform() async throws -> some IntentResult & ReturnsValue<[SessionEntity]> & ProvidesDialog {
        let found = try await SessionQuery.search(query)
        switch found.count {
        case 0:
            return .result(value: [], dialog: "Aucune session ne parle de « \(query) ».")
        case 1:
            return .result(value: found, dialog: "Une session : \(found[0].title).")
        default:
            let titles = found.prefix(3).map(\.title).joined(separator: ", ")
            return .result(value: found, dialog: "\(found.count) sessions, dont \(titles).")
        }
    }
}

public struct OpenSessionIntent: OpenIntent {
    public static let title: LocalizedStringResource = "Ouvrir une session"
    public static let supportedModes: IntentModes = .foreground(.immediate)
    public static let isDiscoverable = false

    @Parameter(title: "Session")
    public var target: SessionEntity

    public init() {}

    public func perform() async throws -> some IntentResult {
        PendingLink.open(HubLinks.session(target.id))
    }
}

/// "Qu'est-ce qui m'attend ?": the Today sentence and the first three rows, spoken, with the
/// medium widget as its snippet.
public struct WhatsWaitingIntent: AppIntent {
    public static let title: LocalizedStringResource = "Qu'est-ce qui m'attend ?"
    public static let description = IntentDescription("Lit la phrase d'Aujourd'hui et les trois premières choses à traiter.")
    public static let supportedModes: IntentModes = .background
    /// It reads Pro titles aloud, which a locked phone hides everywhere else (DESIGN §11.3).
    public static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Espace", description: "Sans espace, celui où l'app a été laissée.")
    public var space: SpaceOption?

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let runtime = IntentRuntime.current()
        guard runtime.isConnected else { throw IntentFailure.unpaired }
        let scope: Scope
        if let space {
            scope = space.scope
        } else {
            scope = await runtime.shownScope()
        }
        let model = await WidgetLoader(runtime: runtime).attention(scope: scope)
        guard model.availability == .ready else { throw IntentFailure.unavailable }
        let dialog = IntentDialog(stringLiteral: Self.spoken(model))
        return .result(dialog: dialog) {
            AttentionSnippet(model: model)
        }
    }

    /// "3 choses t'attendent. Fix the statement importer, Stabiliser le test e2e, et
    /// Paginate the order history."
    static func spoken(_ model: AttentionModel) -> String {
        var text = WidgetCopy.sentence(model.count)
        let titles = model.rows.prefix(3).map(\.title)
        if !titles.isEmpty {
            text += " " + titles.formatted(.list(type: .and).locale(HubLanguage.locale)) + "."
        } else if let upcoming = model.upcoming {
            text += " " + WidgetCopy.string("widgets.next_reminder \(WidgetCopy.when(upcoming.at, now: model.now))") + "."
        }
        return text
    }
}

struct AttentionSnippet: View {
    let model: AttentionModel

    var body: some View {
        AttentionWidgetView(model: model, family: .systemMedium)
            .padding()
    }
}
