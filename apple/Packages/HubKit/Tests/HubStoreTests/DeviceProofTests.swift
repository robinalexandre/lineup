import CryptoKit
import Foundation
import HubAPI
import HubCore
import HubFixtures
import LocalAuthentication
import Testing

@testable import HubStore

/// Face ID / Touch ID on a card, on a software key: the prompt, the fallback to a code, the key
/// lost and turned on again, and the code gone as soon as it is sent.
@MainActor
@Suite("Proving a card on this device")
struct DeviceProofTests {
    private struct Bench {
        let mock: MockHubClient
        let storage: MemorySecretStorage
        let keychain: KeychainStore
        let item: ChatItem

        func proof(_ signer: MemoryProofSigner = MemoryProofSigner()) -> DeviceProof {
            DeviceProof(client: mock, keychain: keychain, signer: signer)
        }
    }

    private func bench(_ card: MockOptions.ProofCard = .transfer) async throws -> Bench {
        let mock = MockHubClient(options: MockOptions(clock: .fixed(Fixtures.now), proof: card))
        let storage = MemorySecretStorage()
        let messages = try await mock.send(Routes.Chat.messages()).messages
        let found = messages.flatMap(\.items).first(where: \.needsProof)
        let item = try #require(found)
        return Bench(mock: mock, storage: storage, keychain: KeychainStore(storage: storage), item: item)
    }

    private func enroll(_ proof: DeviceProof) async throws {
        let options = try await proof.enrollOptions()
        let challenge = try #require(options.device?.challenge)
        let status = try await proof.enroll(challenge: challenge, code: MockServer.proofCode, reason: "test")
        #expect(status.enrolled && proof.hasKey)
    }

    private func prompt(_ bench: Bench, _ proof: DeviceProof) -> (ProofPrompt, Sent) {
        let sent = Sent()
        let mock = bench.mock
        let item = bench.item
        let prompt = ProofPrompt(item: item, proof: proof) { answer in
            sent.answers.append(answer)
            do throws(APIError) {
                _ = try await mock.send(Routes.Chat.prove(item, with: answer))
                return .ran
            } catch {
                if error.code == "proposal_changed" { return .changed }
                return .refused(error)
            }
        }
        prompt.refresh()
        return (prompt, sent)
    }

    @MainActor
    private final class Sent {
        var answers: [ChatProofAnswer] = []
    }

    // MARK: The card

    @Test("Off, the button asks a code; the field is emptied once it is sent, wrong or right")
    func code() async throws {
        let bench = try await bench()
        let (prompt, sent) = prompt(bench, bench.proof())
        #expect(prompt.biometry == nil)
        await prompt.act(reason: "test")
        let question = try #require(prompt.question)
        #expect(question.authenticator && question.letters == [2, 5, 11])
        #expect(!prompt.canSubmit)
        await prompt.act(reason: "test")
        #expect(sent.answers.isEmpty)

        prompt.code = "000000"
        await prompt.act(reason: "test")
        #expect(prompt.code.isEmpty && prompt.notice == .refused && prompt.question != nil)
        prompt.code = " 123 456 "
        await prompt.act(reason: "test")
        #expect(prompt.code.isEmpty && prompt.notice == nil && prompt.phase == .ready)
        #expect(sent.answers == [.code("000000"), .code("123 456")])
    }

    @Test("On, Face ID signs this very card and no code is asked")
    func signature() async throws {
        let bench = try await bench()
        let proof = bench.proof()
        try await enroll(proof)
        let (prompt, sent) = prompt(bench, proof)
        #expect(prompt.biometry == .faceID)
        await prompt.act(reason: "test")
        #expect(prompt.phase == .ready && prompt.notice == nil)
        #expect(sent.answers.count == 1 && sent.answers.first?.isCode == false)
        #expect(try await proof.status().lastUsedAt != nil)
        let item = bench.item
        #expect(try await bench.mock.send(Routes.Chat.proposals()).proposals.contains { $0.number == item.number } == false)
    }

    @Test("A signature is for one card and one challenge")
    func oneCard() async throws {
        let bench = try await bench()
        let proof = bench.proof()
        try await enroll(proof)
        let signature = try await proof.signature(for: bench.item, reason: "test")
        _ = try await proof.signature(for: bench.item, reason: "test")
        await #expect(throws: APIError.self) { _ = try await bench.mock.send(Routes.Chat.prove(bench.item, with: signature)) }
    }

    @Test("Use a code instead stays; a cancel or a failure falls back to the code", arguments: [
        (ProofSignerError.cancelled, ProofNotice?.none), (.failed, .biometrics),
    ])
    func fallback(refusal: ProofSignerError, notice: ProofNotice?) async throws {
        let bench = try await bench()
        try await enroll(bench.proof())
        let (prompt, sent) = prompt(bench, bench.proof(MemoryProofSigner(refusal: refusal)))
        await prompt.act(reason: "test")
        #expect(prompt.question != nil && prompt.notice == notice && prompt.biometry == .faceID)
        prompt.code = MockServer.proofLetters
        await prompt.act(reason: "test")
        #expect(sent.answers == [.code("abc")])

        prompt.leave()
        await prompt.useCode()
        #expect(sent.answers.count == 1)
    }

    @Test("A key made for other faces says so, goes from here and the server, and a code still works")
    func invalidKey() async throws {
        let bench = try await bench()
        try await enroll(bench.proof())
        let proof = bench.proof(MemoryProofSigner(refusal: .keyInvalid))
        let (prompt, _) = prompt(bench, proof)
        await prompt.act(reason: "test")
        #expect(prompt.notice == .keyLost && prompt.biometry == nil && prompt.question != nil)
        #expect(!proof.hasKey)
        #expect(try await !proof.status().enrolled)
    }

    @Test("409 no_proof_key: the key goes from here, and a code is asked")
    func noProofKey() async throws {
        let bench = try await bench()
        let proof = bench.proof()
        try await enroll(proof)
        await bench.mock.server.dropProofKey()
        let (prompt, sent) = prompt(bench, proof)
        await prompt.act(reason: "test")
        #expect(prompt.notice == .keyLost && prompt.question != nil && !proof.hasKey && sent.answers.isEmpty)
    }

    @Test("What was typed goes when its question expires and when the card is left")
    func cleared() async throws {
        let bench = try await bench()
        let (prompt, sent) = prompt(bench, bench.proof())
        await prompt.useCode()
        prompt.code = "123"
        prompt.questionExpired(try #require(prompt.question))
        #expect(prompt.code.isEmpty && prompt.question == nil && prompt.notice == .tooLate)
        await prompt.useCode()
        prompt.code = "123"
        prompt.leave()
        #expect(prompt.code.isEmpty && prompt.question == nil && sent.answers.isEmpty)
        var dumped = ""
        prompt.code = "123456"
        dump(ChatProofAnswer(typed: prompt.code), to: &dumped)
        #expect(!dumped.contains("123456"))
    }

    @Test("A card left while Face ID or a question is on its way sends nothing")
    func leftMeanwhile() async throws {
        let bench = try await bench()
        let proof = bench.proof()
        try await enroll(proof)
        await bench.mock.setLatency(.milliseconds(80))
        let (prompt, sent) = prompt(bench, proof)
        let act = Task { await prompt.act(reason: "test") }
        try await Task.sleep(for: .milliseconds(20))
        prompt.leave()
        await act.value
        #expect(sent.answers.isEmpty && prompt.phase == .ready && prompt.question == nil)
    }

    @Test("A replaced card and too many wrong codes are said, and nothing more is sent")
    func replacedAndBlocked() async throws {
        let bench = try await bench()
        let (prompt, _) = prompt(bench, bench.proof())
        for _ in 0..<5 {
            if prompt.question == nil { await prompt.useCode() }
            prompt.code = "000000"
            await prompt.submit()
        }
        #expect(prompt.notice == .blocked(.seconds(900)) && prompt.question == nil)
        await bench.mock.server.endProofCard(as: .replaced)
        await prompt.useCode()
        guard case .failed(let error) = prompt.notice else {
            Issue.record("no notice")
            return
        }
        #expect(error.code == "proposal_changed")
        let messages = try await bench.mock.send(Routes.Chat.messages()).messages
        let statuses = messages.flatMap(\.items).filter(\.needsProof).map(\.status)
        #expect(statuses == [.replaced])
    }

    // MARK: A purchase

    @Test("A purchase takes the security code first, then Face ID signs it")
    func signedPurchase() async throws {
        let bench = try await bench(.payment)
        let proof = bench.proof()
        try await enroll(proof)
        let (prompt, sent) = prompt(bench, proof)
        #expect(prompt.biometry == .faceID && prompt.isPurchase && !prompt.hasSecurityCode)
        await prompt.act(reason: "test")
        #expect(sent.answers.isEmpty && prompt.question == nil, "Face ID asked before the security code")
        prompt.securityCode = "8317"
        await prompt.act(reason: "test")
        guard case .signedPurchase("8317", _)? = sent.answers.first else {
            Issue.record("not signed: \(sent.answers)")
            return
        }
        #expect(sent.answers.count == 1 && prompt.securityCode.isEmpty && prompt.phase == .ready && prompt.notice == nil)
        #expect(try await proof.status().lastUsedAt != nil)
    }

    @Test("Without Face ID, or once it is cancelled, a purchase takes the code with the security code", arguments: [true, false])
    func codedPurchase(enrolled: Bool) async throws {
        let bench = try await bench(.payment)
        if enrolled { try await enroll(bench.proof()) }
        let (prompt, sent) = prompt(bench, bench.proof(MemoryProofSigner(refusal: .cancelled)))
        if enrolled { prompt.securityCode = "8317" }
        await prompt.act(reason: "test")
        #expect(prompt.question != nil && prompt.securityCode == (enrolled ? "8317" : ""))
        prompt.securityCode = ""
        prompt.code = MockServer.proofCode
        #expect(!prompt.canSubmit)
        await prompt.act(reason: "test")
        #expect(sent.answers.isEmpty && prompt.code == MockServer.proofCode)
        prompt.securityCode = "8317"
        await prompt.act(reason: "test")
        #expect(sent.answers == [.purchase(cvc: "8317", code: MockServer.proofCode)])
        #expect(prompt.code.isEmpty && prompt.securityCode.isEmpty && prompt.notice == nil)
    }

    @Test("A hub of before Face ID for purchases is asked for a code")
    func olderHub() async throws {
        let bench = try await bench(.payment)
        let proof = bench.proof()
        try await enroll(proof)
        let (prompt, _) = prompt(bench, proof)
        await bench.mock.fail("POST /chat/proposals/proof", with: .invalid(field: "way", detail: ""))
        prompt.securityCode = "8317"
        await prompt.act(reason: "test")
        let asked = await bench.mock.recordedRequests().filter { $0.path == "/chat/proposals/proof" }
        let ways = try asked.map { try HubJSON.decode(ProofRequest.self, from: try #require($0.body)).way }
        #expect(ways == [.device, .code] && proof.hasKey && prompt.securityCode == "8317")
    }

    @Test("In the background what was typed for a purchase goes, its question stays; left, both go")
    func hiddenPurchase() async throws {
        let bench = try await bench(.payment)
        let (prompt, sent) = prompt(bench, bench.proof())
        await prompt.useCode()
        prompt.code = "123"
        prompt.securityCode = "8317"
        prompt.hide()
        #expect(prompt.code.isEmpty && prompt.securityCode.isEmpty && prompt.question != nil)
        prompt.securityCode = "8317"
        prompt.leave()
        #expect(prompt.securityCode.isEmpty && prompt.question == nil && sent.answers.isEmpty)
    }

    // MARK: Sécurité

    @Test("Turning it on takes a right code; off deletes the server's key, then this device's")
    func turningOnAndOff() async throws {
        let bench = try await bench()
        let proof = bench.proof()
        let control = ProofSwitch(proof: proof)
        await control.refresh()
        #expect(!control.isOn && control.status?.available == true)
        await control.turnOn()
        control.code = "000000"
        await control.submit(reason: "test")
        #expect(control.code.isEmpty && control.notice == .refused && !control.isOn && !proof.hasKey && control.question != nil)
        control.code = MockServer.proofCode
        await control.submit(reason: "test")
        #expect(control.isOn && control.code.isEmpty && control.phase == .idle && control.notice == nil)

        await bench.mock.fail("DELETE /proof/device", with: .upstream(detail: ""))
        await control.turnOff()
        #expect(control.isOn && proof.hasKey, "the server still has it")
        await bench.mock.clearFailures()
        await control.turnOff()
        #expect(!control.isOn && !proof.hasKey)
        #expect(try await !proof.status().enrolled)
    }

    @Test("A code found after the challenge died is sent with a new one")
    func lateCode() async throws {
        let bench = try await bench()
        let clock = Mutable(ContinuousClock.now)
        let control = ProofSwitch(proof: bench.proof(), now: { clock.value })
        await control.turnOn()
        control.code = MockServer.proofCode
        clock.value = clock.value.advanced(by: .seconds(110))
        await control.submit(reason: "test")
        #expect(control.isOn)
        let asked = await bench.mock.recordedRequests().filter { $0.path == "/proof/device/options" }
        #expect(asked.count == 2)
    }

    @Test("Cancelled at the biometric check, nothing is enrolled")
    func cancelledEnrollment() async throws {
        let bench = try await bench()
        let proof = bench.proof(MemoryProofSigner(refusal: .cancelled))
        let control = ProofSwitch(proof: proof)
        await control.turnOn()
        control.code = MockServer.proofCode
        await control.submit(reason: "test")
        #expect(control.phase == .idle && control.notice == nil && !proof.hasKey)
        #expect(await bench.mock.recordedRequests().allSatisfy { $0.method != "PUT" })
    }

    @Test("A key the server no longer has is forgotten here and said")
    func forgottenByTheServer() async throws {
        let bench = try await bench()
        let proof = bench.proof()
        try await enroll(proof)
        await bench.mock.server.dropProofKey()
        let control = ProofSwitch(proof: proof)
        await control.refresh()
        #expect(!control.isOn && control.notice == .keyLost && !proof.hasKey)
    }

    @Test("Without biometrics a key is kept but never asked for: codes only")
    func noBiometrics() async throws {
        let bench = try await bench()
        try await enroll(bench.proof())
        let (prompt, _) = prompt(bench, bench.proof(MemoryProofSigner(biometry: nil)))
        #expect(prompt.biometry == nil)
        await prompt.act(reason: "test")
        #expect(prompt.question != nil)
    }

    // MARK: The key's life

    @Test("The key belongs to one pairing: another server, another device or an unpairing drops it")
    func onePairing() throws {
        let storage = MemorySecretStorage()
        let keychain = KeychainStore(storage: storage)
        let first = KeychainStore.Pairing(host: "hub.example.com", token: "t", deviceID: "d_1")
        try keychain.save(first)
        try keychain.saveProofKey(Data([1]), device: "d_1")
        #expect(keychain.proofKey()?.key == Data([1]))
        try keychain.saveRelayHub("relay")
        #expect(keychain.proofKey() != nil, "the same pairing saved again keeps it")
        try keychain.save(KeychainStore.Pairing(host: "other.example.com", token: "t", deviceID: "d_1"))
        #expect(try storage.data(for: "proof-key") == nil)

        try keychain.save(first)
        try keychain.saveProofKey(Data([2]), device: "d_1")
        try keychain.save(KeychainStore.Pairing(host: "hub.example.com", token: "t2", deviceID: "d_2"))
        #expect(try storage.data(for: "proof-key") == nil)

        try keychain.saveProofKey(Data([3]), device: "d_2")
        try keychain.clear()
        #expect(try storage.data(for: "proof-key") == nil)
    }

    @Test("What the system answers: a cancel is a cancel; a key that refuses after the check is lost")
    func systemErrors() {
        typealias Signer = SecureEnclaveProofSigner
        #expect(Signer.reading(LAError(.userCancel), afterCheck: false) == .cancelled)
        #expect(Signer.reading(LAError(.systemCancel), afterCheck: true) == .cancelled)
        #expect(Signer.reading(LAError(.authenticationFailed), afterCheck: false) == .failed)
        #expect(Signer.reading(LAError(.biometryLockout), afterCheck: false) == .failed)
        #expect(Signer.reading(LAError(.biometryNotEnrolled), afterCheck: false) == .keyInvalid)
        #expect(Signer.reading(NSError(domain: NSOSStatusErrorDomain, code: -128), afterCheck: true) == .cancelled)
        #expect(Signer.reading(NSError(domain: NSOSStatusErrorDomain, code: -25293), afterCheck: true) == .keyInvalid)
        #expect(Signer.reading(NSError(domain: NSOSStatusErrorDomain, code: -25308), afterCheck: true) == .failed)
    }
}

private final class Mutable<Value: Sendable>: @unchecked Sendable {
    var value: Value

    init(_ value: Value) { self.value = value }
}
