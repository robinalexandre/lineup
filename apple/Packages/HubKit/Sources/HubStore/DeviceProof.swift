import Foundation
import HubAPI
import HubCore

public enum ProofFailure: Error, Sendable, Hashable {
    case cancelled
    /// Biometrics did not recognise the user, or could not answer.
    case biometrics
    /// This device's key no longer works, or the server no longer has it: it is to be turned on again.
    case keyLost
    case hub(APIError)

    init(_ error: ProofSignerError) {
        switch error {
        case .cancelled: self = .cancelled
        case .failed: self = .biometrics
        case .keyInvalid: self = .keyLost
        }
    }
}

/// This device's Face ID / Touch ID key and what it signs (docs/hub-api.md §2.12): one per
/// pairing. The server checks every signature; nothing here decides that a proof is right.
public struct DeviceProof: Sendable {
    private let client: any HubClientProtocol
    private let keychain: KeychainStore
    private let signer: any ProofSigner

    public init(client: any HubClientProtocol, keychain: KeychainStore, signer: any ProofSigner = SecureEnclaveProofSigner()) {
        self.client = client
        self.keychain = keychain
        self.signer = signer
    }

    /// What this device could use, turned on or not; `nil` for codes only.
    public var biometry: ProofBiometry? { signer.biometry }

    public var hasKey: Bool { keychain.proofKey() != nil }

    /// Turned on, and usable now: a card asks for it first.
    public var ready: ProofBiometry? { hasKey ? biometry : nil }

    // MARK: One card

    public func question(for item: ChatItem) async throws(APIError) -> ProofQuestion {
        let options = try await client.send(Routes.Chat.proof(ProofRequest(number: item.number, rev: item.rev, way: .code)))
        guard let question = options.question else { throw .decoding(description: "missing question") }
        return question
    }

    /// Asks for Face ID or Touch ID and signs this very card.
    public func signature(for item: ChatItem, reason: String) async throws(ProofFailure) -> ChatProofAnswer {
        guard let record = keychain.proofKey() else { throw .keyLost }
        let options: ProofOptions
        do {
            options = try await client.send(Routes.Chat.proof(ProofRequest(number: item.number, rev: item.rev, way: .device)))
        } catch {
            guard case .server(409, "no_proof_key"?, _) = error else { throw .hub(error) }
            forget()
            throw .keyLost
        }
        guard let challenge = options.device?.challenge else { throw .hub(.decoding(description: "missing device")) }
        let message = ProofMessage.card(
            challenge: challenge, device: record.device, thread: ChatThread.lineup, number: item.number, rev: item.rev)
        do {
            return .signature(try await signer.sign(message, with: record.key, reason: reason).base64URL)
        } catch {
            if error == .keyInvalid { await loseKey() }
            throw ProofFailure(error)
        }
    }

    // MARK: Turning it on and off

    public func status() async throws(APIError) -> ProofDeviceStatus {
        try await client.send(Routes.Proof.status()).device
    }

    public func enrollOptions() async throws(APIError) -> ProofOptions {
        try await client.send(Routes.Proof.enrollOptions())
    }

    /// A new key, kept here only once the server took it with a right code.
    public func enroll(challenge: String, code: String, reason: String) async throws(ProofFailure) -> ProofDeviceStatus {
        let device: String
        do {
            device = try await client.send(Routes.Devices.me()).device.id
        } catch {
            throw .hub(error)
        }
        let key: (stored: Data, publicKey: Data)
        let signature: Data
        do {
            key = try signer.makeKey()
            signature = try await signer.sign(
                ProofMessage.enroll(challenge: challenge, device: device), with: key.stored, reason: reason)
        } catch {
            throw ProofFailure(error)
        }
        let enrollment = ProofEnrollment(publicKey: key.publicKey.base64URL, signature: signature.base64URL, code: code)
        let status: ProofDeviceStatus
        do {
            status = try await client.send(Routes.Proof.enroll(enrollment)).device
        } catch {
            throw .hub(error)
        }
        do {
            try keychain.saveProofKey(key.stored, device: device)
        } catch {
            _ = try? await client.send(Routes.Proof.forget())
            throw .biometrics
        }
        return status
    }

    /// The server's key first: while it refuses, this device keeps its own and stays on.
    public func turnOff() async throws(APIError) {
        _ = try await client.send(Routes.Proof.forget())
        forget()
    }

    public func forget() {
        try? keychain.removeProofKey()
    }

    private func loseKey() async {
        forget()
        _ = try? await client.send(Routes.Proof.forget())
    }
}
