import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// The biometrics a device can unlock its key with.
public enum ProofBiometry: Sendable, Hashable {
    case faceID, touchID, opticID
}

public enum ProofSignerError: Error, Sendable, Hashable {
    /// The user, or the system, closed the prompt.
    case cancelled
    /// The face or finger was not recognised, or biometrics cannot answer now.
    case failed
    /// The key no longer works: a face or a finger was added or removed since it was made.
    case keyInvalid
}

/// Makes this device's P-256 key and signs with it, behind the user's biometrics.
public protocol ProofSigner: Sendable {
    /// `nil` without a Secure Enclave or biometrics ready to use: codes only.
    var biometry: ProofBiometry? { get }
    /// A new key: its stored form, and its public half as an uncompressed point (65 bytes).
    func makeKey() throws(ProofSignerError) -> (stored: Data, publicKey: Data)
    /// ECDSA with SHA-256 over `message`, in DER, once the user passed the biometric check.
    func sign(_ message: Data, with stored: Data, reason: String) async throws(ProofSignerError) -> Data
}

/// The key lives in the Secure Enclave, on this device only, usable while it is unlocked, with the
/// biometrics enrolled when it was made: no passcode fallback.
public struct SecureEnclaveProofSigner: ProofSigner {
    public init() {}

    public var biometry: ProofBiometry? {
        let context = LAContext()
        guard SecureEnclave.isAvailable, context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            return nil
        }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        default: return nil
        }
    }

    public func makeKey() throws(ProofSignerError) -> (stored: Data, publicKey: Data) {
        do {
            let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: Self.access())
            return (key.dataRepresentation, key.publicKey.x963Representation)
        } catch {
            throw .failed
        }
    }

    @concurrent
    public func sign(_ message: Data, with stored: Data, reason: String) async throws(ProofSignerError) -> Data {
        let context = LAContext()
        context.localizedFallbackTitle = ""
        do {
            _ = try await context.evaluateAccessControl(Self.access(), operation: .useKeySign, localizedReason: reason)
        } catch {
            throw Self.reading(error, afterCheck: false)
        }
        // The check passed for the biometrics of now: a key that still refuses was made for others.
        do {
            let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: stored, authenticationContext: context)
            return try key.signature(for: message).derRepresentation
        } catch {
            throw Self.reading(error, afterCheck: true)
        }
    }

    private static func access() throws -> SecAccessControl {
        var error: Unmanaged<CFError>?
        guard
            let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], &error)
        else {
            error?.release()
            throw ProofSignerError.failed
        }
        return access
    }

    static func reading(_ error: any Error, afterCheck: Bool) -> ProofSignerError {
        guard let code = (error as? LAError)?.code else {
            switch OSStatus(truncatingIfNeeded: (error as NSError).code) {
            case errSecUserCanceled: return .cancelled
            case errSecInteractionNotAllowed: return .failed
            default: return afterCheck ? .keyInvalid : .failed
            }
        }
        switch code {
        case .userCancel, .appCancel, .systemCancel, .userFallback: return .cancelled
        case .biometryNotEnrolled: return .keyInvalid
        case .authenticationFailed where afterCheck: return .keyInvalid
        default: return .failed
        }
    }
}

/// A software key, no prompt: tests, previews and mock mode, never a real server.
public struct MemoryProofSigner: ProofSigner {
    public var biometry: ProofBiometry?
    /// What the next prompt answers instead of a signature.
    public var refusal: ProofSignerError?

    public init(biometry: ProofBiometry? = .faceID, refusal: ProofSignerError? = nil) {
        self.biometry = biometry
        self.refusal = refusal
    }

    public func makeKey() throws(ProofSignerError) -> (stored: Data, publicKey: Data) {
        let key = P256.Signing.PrivateKey()
        return (key.rawRepresentation, key.publicKey.x963Representation)
    }

    public func sign(_ message: Data, with stored: Data, reason: String) async throws(ProofSignerError) -> Data {
        if let refusal { throw refusal }
        do {
            return try P256.Signing.PrivateKey(rawRepresentation: stored).signature(for: message).derRepresentation
        } catch {
            throw .keyInvalid
        }
    }
}
