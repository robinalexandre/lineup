import Foundation
import HubAPI
import HubCore
import HubStore
import XCTest

@testable import Lineup

/// The first screen of an app paired with no server: the ways to one, where each leads, and that
/// a paired device never sees it.
@MainActor
final class ServerChoiceTests: XCTestCase {
    private let guide = URL(string: "https://lineup-agent.tech/en/#get-it")!

    func testEachChoiceOpensItsDestination() {
        XCTAssertEqual(ServerChoice.offered(guide: guide), [.guide, .simple, .commandLine, .existing])
        XCTAssertEqual(ServerChoice.guide.destination(guide: guide), .page(guide))
        XCTAssertEqual(ServerChoice.simple.destination(guide: guide), .step(.simpleGuide))
        XCTAssertEqual(ServerChoice.commandLine.destination(guide: guide), .step(.commandLine))
        XCTAssertEqual(ServerChoice.existing.destination(guide: guide), .step(.hub))
    }

    func testABuildWithNoSiteOffersNoGuide() {
        XCTAssertEqual(ServerChoice.offered(guide: nil), [.commandLine, .existing])
    }

    func testTheGuideIsTheSitesInTheAppsLanguage() {
        for (language, path) in [("fr", "fr"), ("en", "en"), ("es", "es"), ("zh-Hans", "zh")] {
            HubLanguage.$pinned.withValue(language) {
                let url = SettingsAppInfo.serverGuide(host: "lineup-agent.tech")
                XCTAssertEqual(url?.absoluteString, "https://lineup-agent.tech/\(path)/#get-it")
                XCTAssertNil(url.flatMap { DeepLink($0) }, "it opens in the browser, not in the app")
            }
        }
        XCTAssertNil(SettingsAppInfo.serverGuide(host: nil))
    }

    func testTheWordsAreThereInEveryLanguage() {
        let steps = SimpleGuideStep.steps.flatMap { [$0, "\($0).detail"] }
        for language in HubLanguage.supported {
            HubLanguage.$pinned.withValue(language) {
                for choice in ServerChoice.allCases {
                    XCTAssertFalse(choice.title.hasPrefix("onboarding."), "\(language): \(choice)")
                    XCTAssertFalse(choice.detail.hasPrefix("onboarding."), "\(language): \(choice)")
                }
                for key in steps { XCTAssertNotEqual(OnboardingCopy.string(key), key, language) }
            }
        }
    }

    func testAPairingLinkLeavesTheGuidesForItsConfirmation() {
        let link = OnboardingRoute.pair(host: "hub.example.com", code: "K7M4P9X2QF")
        for step in [OnboardingStep.simpleGuide, .commandLine] {
            XCTAssertTrue(step.allowsBack)
            guard case .confirm = step.following(link, isWorking: false) else {
                return XCTFail("\(step) keeps the link from its confirmation")
            }
        }
    }

    // MARK: Already paired

    private func liveModel(_ keychain: KeychainStore, pairing: AppModel.Pairing) -> AppModel {
        AppModel(
            mode: .live, client: UnpairedClient(), stores: HubStores(location: .temporary(), keychain: keychain), pairing: pairing)
    }

    /// Launched before the first unlock, the app could not read the Keychain: once it answers,
    /// the pairing is found again.
    func testAPairingTheLaunchCouldNotReadIsFoundAgain() throws {
        let keychain = KeychainStore(storage: MemorySecretStorage())
        let model = liveModel(keychain, pairing: .unpaired)
        XCTAssertFalse(model.missedPairing, "a new device stays on the first screen")

        try keychain.save(KeychainStore.Pairing(host: "", token: ""))
        XCTAssertFalse(model.missedPairing, "the pairing screen's probe is not a pairing")

        try keychain.save(KeychainStore.Pairing(host: "hub.example.com", token: "token"))
        XCTAssertTrue(model.missedPairing)
        XCTAssertFalse(liveModel(keychain, pairing: .paired(host: "hub.example.com")).missedPairing)
        XCTAssertFalse(liveModel(keychain, pairing: .revoked).missedPairing, "a revoked device keeps its banner")
    }
}
