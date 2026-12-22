import Foundation
import HubCore

/// The ways to a server the first screen offers while the app is paired with none.
enum ServerChoice: String, CaseIterable {
    /// The step-by-step guide on the site.
    case guide
    /// The same path, told in the app in plain words.
    case simple
    case commandLine = "command_line"
    case existing

    enum Destination: Hashable {
        case page(URL)
        case step(OnboardingStep)
    }

    /// A build with no site has no guide to open: only the command line and the pairing are left.
    static func offered(guide: URL? = SettingsAppInfo.serverGuide()) -> [ServerChoice] {
        allCases.filter { $0.destination(guide: guide) != nil }
    }

    func destination(guide: URL? = SettingsAppInfo.serverGuide()) -> Destination? {
        switch self {
        case .guide: guide.map(Destination.page)
        case .simple: guide == nil ? nil : .step(.simpleGuide)
        case .commandLine: .step(.commandLine)
        case .existing: .step(.hub)
        }
    }

    var symbol: String {
        switch self {
        case .guide: "list.number"
        case .simple: "lightbulb"
        case .commandLine: "terminal"
        case .existing: "link"
        }
    }

    var title: String { OnboardingCopy.string("onboarding.choice.\(rawValue)") }
    var detail: String { OnboardingCopy.string("onboarding.choice.\(rawValue).detail") }
}

/// The install command of docs/install.md and the site, kept equal by tests/test_app_server_guide.py.
enum ServerInstall {
    static let command =
        "curl -fsSL https://raw.githubusercontent.com/robinalexandre/lineup/main/deploy/install.sh | sudo sh"
}
