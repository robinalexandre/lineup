import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI
import XCTest

@testable import Lineup

/// The card of an action that needs the user's proof, in each of its states, and its switch in
/// Sécurité; then what the chat's store sends, and to which hubs.
@MainActor
final class ProofSnapshots: XCTestCase {
    private static let options = {
        var options = MockOptions.fixed
        options.proof = .transfer
        return options
    }()

    override func setUp() async throws {
        if case .fixed(let now) = MockOptions.fixed.clock { HubClock.pin(at: now) }
    }

    override func tearDown() async throws {
        HubClock.reset()
    }

    private func loaded(_ options: MockOptions = ProofSnapshots.options) async -> AppModel {
        let model = AppModel.preview(options)
        await model.chat.load()
        return model
    }

    private func card(_ model: AppModel) throws -> (message: ChatMessage, item: ChatItem) {
        for message in model.chat.messages {
            if let item = message.items.first(where: \.needsProof) { return (message, item) }
        }
        throw XCTSkip("no proof card")
    }

    private func prompt(_ model: AppModel, _ item: ChatItem, signer: MemoryProofSigner = MemoryProofSigner()) -> ProofPrompt {
        let proof = DeviceProof(client: model.repository.client, keychain: model.repository.stores.keychain, signer: signer)
        let prompt = ProofPrompt(item: item, proof: proof) { _ in .refused(.server(status: 403, code: "proof_refused", detail: nil)) }
        prompt.refresh()
        return prompt
    }

    private func enroll(_ model: AppModel) async throws {
        let options = try await model.proof.enrollOptions()
        _ = try await model.proof.enroll(
            challenge: try XCTUnwrap(options.device?.challenge), code: MockServer.proofCode, reason: "test")
    }

    private func shoot(
        _ model: AppModel, _ item: ChatItem, _ prompt: ProofPrompt, named name: String, height: CGFloat = 420
    ) throws {
        let view = ProofCardView(item: item, prompt: prompt, decline: {}, turnOnAgain: {})
            .padding(Spacing.screenMargin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color.hubGroupedBackground)
            .lineupEnvironment(model)
        try snapshotView(view, named: "proof-\(name)", size: CGSize(width: 393, height: height))
    }

    // MARK: Snapshots

    func testTheCardInTheChat() async throws {
        let model = await loaded()
        model.router.reveal(.chat(.thread))
        try snapshotShell(model, named: "proof-chat")
    }

    func testTheCardWaiting() async throws {
        let model = await loaded()
        let item = try card(model).item
        try shoot(model, item, prompt(model, item), named: "waiting")
        try await enroll(model)
        try shoot(model, item, prompt(model, item), named: "waiting-face-id")
        var warned = item
        warned.read = .hostile
        try shoot(model, warned, prompt(model, warned), named: "waiting-hostile", height: 560)
    }

    func testTheCodeAsked() async throws {
        let model = await loaded()
        let item = try card(model).item
        let asking = prompt(model, item)
        await asking.useCode()
        try shoot(model, item, asking, named: "code", height: 560)
        let wrong = prompt(model, item)
        await wrong.useCode()
        wrong.code = "000000"
        await wrong.submit()
        XCTAssertEqual(wrong.notice, .refused)
        try shoot(model, item, wrong, named: "code-refused", height: 600)

        try await enroll(model)
        let lost = prompt(model, item, signer: MemoryProofSigner(refusal: .keyInvalid))
        await lost.act(reason: "test")
        try shoot(model, item, lost, named: "key-lost", height: 660)
    }

    func testTheCardOver() async throws {
        let model = await loaded()
        let item = try card(model).item
        let states: [(ChatItemStatus, String?)] = [
            (.running, nil), (.done, "Virement demandé. Approuve-le maintenant dans Qonto : https://app.qonto.com"),
            (.failed, "La banque n’a pas répondu."), (.declined, nil), (.expired, nil), (.replaced, nil),
        ]
        for (status, note) in states {
            var over = item
            over.status = status
            over.note = note
            try shoot(model, over, prompt(model, over), named: status.rawValue, height: 340)
        }
        let unreadable = ChatItem(number: 1, rev: "r", summary: item.summary, status: .pending, needsProof: true)
        try shoot(model, unreadable, prompt(model, unreadable), named: "unreadable", height: 260)
    }

    func testTheSwitchInSecurity() async throws {
        let model = await loaded()
        let control = ProofSwitch(proof: model.proof)
        await control.refresh()
        try shoot(model, control, named: "off")
        await control.turnOn()
        try shoot(model, control, named: "code")
        control.code = MockServer.proofCode
        await control.submit(reason: "test")
        XCTAssertTrue(control.isOn)
        try shoot(model, control, named: "on")
        let none = ProofSwitch(
            proof: DeviceProof(
                client: model.repository.client, keychain: KeychainStore(storage: MemorySecretStorage()), signer: MemoryProofSigner(biometry: nil)))
        await none.refresh()
        try shoot(model, none, named: "codes-only")
    }

    private func shoot(_ model: AppModel, _ control: ProofSwitch, named name: String) throws {
        let view = Form { ProofSettingsSection(proof: control) }.formStyle(.grouped).lineupEnvironment(model)
        try snapshotView(view, named: "proof-settings-\(name)", size: CGSize(width: 480, height: 380))
    }

    // MARK: The store

    func testAProofRunsOneCardAndNothingElseDoes() async throws {
        let model = await loaded()
        let (message, item) = try card(model)
        guard case .failed(let refused) = await model.chat.approve([item], on: message) else { return XCTFail("approved without a proof") }
        XCTAssertEqual(refused.code, "proof_required")
        let wrong = await model.chat.prove(item, with: .code("000000"), on: message)
        XCTAssertEqual(wrong, .refused(.server(status: 403, code: "proof_refused", detail: "This proof is wrong, expired or already used.")))
        XCTAssertEqual(try card(model).item.status, .pending)
        let ran = await model.chat.prove(item, with: .code(MockServer.proofCode), on: message)
        XCTAssertEqual(ran, .ran)
        XCTAssertEqual(try card(model).item.status, .done)
        XCTAssertNotNil(try card(model).item.note)
        let again = await model.chat.prove(item, with: .code(MockServer.proofCode), on: message)
        XCTAssertEqual(again, .changed)
    }

    func testAReplacedCardIsReadAgain() async throws {
        let model = await loaded()
        let (message, item) = try card(model)
        let mock = try XCTUnwrap(model.repository.client as? MockHubClient)
        await mock.server.endProofCard(as: .replaced)
        let answer = await model.chat.prove(item, with: .code(MockServer.proofCode), on: message)
        XCTAssertEqual(answer, .changed)
        XCTAssertEqual(try card(model).item.status, .replaced)
    }

    func testCardsAreNamedOnlyToAHubThatKnowsThem() async throws {
        for (options, expected) in [(Self.options, true), (MockOptions.fixed, false)] {
            let model = await loaded(options)
            XCTAssertEqual(model.capabilities.takesProofCards, expected)
            await model.chat.send(text: "Bonjour", attachments: [])
            let mock = try XCTUnwrap(model.repository.client as? MockHubClient)
            let requests = await mock.recordedRequests()
            let sent = try XCTUnwrap(requests.last { $0.method == "POST" && $0.path == "/chat/messages" }?.body)
            XCTAssertEqual(String(decoding: sent, as: UTF8.self).contains(#""cards":["proof"]"#), expected)
        }
        let capabilities = HubCapabilities(defaults: nil)
        XCTAssertFalse(capabilities.takesProofCards)
        capabilities.update(HubAbout(features: ["chat"]))
        XCTAssertFalse(capabilities.takesProofCards)
        capabilities.update(HubAbout(features: ["chat", "proof_cards"]))
        XCTAssertTrue(capabilities.takesProofCards)
        capabilities.update(HubAbout())
        XCTAssertFalse(capabilities.takesProofCards)
    }

    func testTheCodeIsWrittenNowhereOnDisk() async throws {
        let model = await loaded()
        let (message, item) = try card(model)
        _ = await model.chat.prove(item, with: .code("654321"), on: message)
        _ = await model.chat.prove(item, with: .code(MockServer.proofCode), on: message)
        await model.chat.load()
        let root = model.repository.stores.location.root
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        XCTAssertFalse(files.isEmpty)
        for file in files {
            guard let data = try? Data(contentsOf: file) else { continue }
            XCTAssertNil(data.range(of: Data("654321".utf8)), file.lastPathComponent)
            XCTAssertNil(data.range(of: Data(MockServer.proofCode.utf8)), file.lastPathComponent)
        }
    }
}
