import Foundation
import HubAPI
import HubCore
import Observation

/// Why the user is asked again, said beside the button or the field.
public enum ProofNotice: Sendable, Hashable {
    /// Wrong, expired or already used.
    case refused
    case blocked(Duration?)
    case biometrics
    /// Face ID or Touch ID is to be turned on again.
    case keyLost
    /// The letters were no longer asked before the answer came.
    case tooLate
    /// A purchase's card is no longer the one shown.
    case changed
    case failed(APIError)

    init(_ error: APIError) {
        switch error {
        case .server(403, "proof_refused"?, _): self = .refused
        case .proofBlocked(let wait): self = .blocked(wait)
        default: self = .failed(error)
        }
    }
}

/// One card that needs the user's proof: Face ID or Touch ID first when it is turned on, a code
/// otherwise and whenever the user prefers it. What is typed lives in `code` only, emptied once
/// sent, when its question or the card expires, and when the card leaves the screen. A purchase
/// also takes the saved card's security code, whichever the proof: `securityCode`, as short-lived.
@Observable @MainActor
public final class ProofPrompt {
    public enum Phase: Hashable, Sendable {
        case ready
        /// Waiting for the question, or for Face ID.
        case asking
        case code(ProofQuestion)
        case checking
    }

    public enum Answer: Sendable, Hashable {
        case ran
        /// The card changed meanwhile: it was read again.
        case changed
        case refused(APIError)
    }

    public private(set) var phase: Phase = .ready
    public private(set) var notice: ProofNotice?
    /// Turned on here and usable now.
    public private(set) var biometry: ProofBiometry?
    public var code = ""
    public var securityCode = ""

    public let item: ChatItem
    @ObservationIgnored private let proof: DeviceProof
    @ObservationIgnored private let approve: @MainActor (ChatProofAnswer) async -> Answer
    /// Moves on each time the card is left: a late answer to an earlier question is dropped.
    @ObservationIgnored private var visit = 0

    public init(item: ChatItem, proof: DeviceProof, approve: @escaping @MainActor (ChatProofAnswer) async -> Answer) {
        self.item = item
        self.proof = proof
        self.approve = approve
    }

    /// On screen, or back in the foreground: Face ID may have been turned on or off meanwhile.
    public func refresh() { biometry = proof.ready }

    public var isBusy: Bool { phase == .asking || phase == .checking }

    public var question: ProofQuestion? {
        if case .code(let question) = phase { return question }
        return nil
    }

    public var canSubmit: Bool { question != nil && ChatProofAnswer(typed: code) != nil && hasSecurityCode }

    public var isPurchase: Bool { item.proof?.kind == .payment }

    /// Nothing is missing for this device's key to sign, or for the code to be sent.
    public var hasSecurityCode: Bool { !isPurchase || ChatProofAnswer.isSecurityCode(securityCode) }

    /// The card's own button.
    public func act(reason: String) async {
        guard !isBusy else { return }
        if question != nil { return await submit() }
        biometry = proof.ready
        guard biometry != nil else { return await useCode() }
        guard hasSecurityCode else { return }
        notice = nil
        phase = .asking
        let visit = visit
        do {
            let signature = try await proof.signature(for: item, reason: reason)
            guard visit == self.visit else { return }
            await send(signature)
        } catch {
            guard visit == self.visit else { return }
            phase = .ready
            switch error {
            case .cancelled: break
            case .biometrics: notice = .biometrics
            case .keyLost:
                biometry = nil
                notice = .keyLost
            // A hub of before Face ID for purchases: a code, as it says.
            case .hub(.invalid) where isPurchase: break
            case .hub(let failure):
                notice = ProofNotice(failure)
                return
            }
            await ask()
        }
    }

    /// "Use a code instead", and the way without Face ID or Touch ID.
    public func useCode() async {
        guard !isBusy else { return }
        notice = nil
        await ask()
    }

    public func submit() async {
        guard canSubmit, let answer = ChatProofAnswer(typed: code) else { return }
        code = ""
        notice = nil
        await send(answer)
    }

    /// The letters are no longer asked: what was typed for them goes.
    public func questionExpired(_ asked: ProofQuestion) {
        guard question == asked else { return }
        code = ""
        phase = .ready
        notice = .tooLate
    }

    /// A purchase's app went to the background, maybe to read the code in another one: what was
    /// typed goes, a question already asked stays.
    public func hide() {
        guard question != nil else { return leave() }
        code = ""
        securityCode = ""
    }

    /// The card left the screen, the app went to the background, or the card expired.
    public func leave() {
        code = ""
        securityCode = ""
        guard phase != .checking else { return }
        visit += 1
        phase = .ready
    }

    private func ask() async {
        code = ""
        phase = .asking
        let visit = visit
        do {
            let question = try await proof.question(for: item)
            guard visit == self.visit else { return }
            phase = .code(question)
        } catch {
            guard visit == self.visit else { return }
            phase = .ready
            notice = ProofNotice(error)
        }
    }

    private func send(_ proof: ChatProofAnswer) async {
        let sent = isPurchase ? proof.withSecurityCode(securityCode) : proof
        securityCode = ""
        guard let sent else {
            phase = .ready
            return
        }
        phase = .checking
        let result = await approve(sent)
        phase = .ready
        if result == .changed, isPurchase { notice = .changed }
        guard case .refused(let error) = result else { return }
        notice = ProofNotice(error)
        // A wrong code or a refused signature: a new question, right away.
        if notice == .refused { await ask() }
    }
}

/// Settings › Security: Face ID or Touch ID turned on for this device with a right code, and off.
@Observable @MainActor
public final class ProofSwitch {
    public enum Phase: Hashable, Sendable {
        case idle
        case asking
        case code(ProofQuestion)
        case checking
    }

    public private(set) var status: ProofDeviceStatus?
    public private(set) var loadError: APIError?
    public private(set) var phase: Phase = .idle
    public private(set) var notice: ProofNotice?
    public private(set) var hasKey: Bool
    public private(set) var biometry: ProofBiometry?
    public var code = ""

    @ObservationIgnored private let proof: DeviceProof
    @ObservationIgnored private let now: @Sendable () -> ContinuousClock.Instant
    @ObservationIgnored private var challenge: (text: String, at: ContinuousClock.Instant)?
    @ObservationIgnored private var visit = 0

    /// The server keeps a challenge two minutes; the code may take longer to find.
    static let challengeAge = Duration.seconds(90)

    public init(proof: DeviceProof, now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.proof = proof
        self.now = now
        hasKey = proof.hasKey
        biometry = proof.biometry
    }

    /// The server and this device agree that it is on.
    public var isOn: Bool { hasKey && status?.enrolled == true }

    /// The server still has a key this device lost: its faces or fingers changed.
    public var isLost: Bool { !hasKey && status?.enrolled == true }

    public var isBusy: Bool { phase == .asking || phase == .checking }

    public var question: ProofQuestion? {
        if case .code(let question) = phase { return question }
        return nil
    }

    public var canSubmit: Bool { question != nil && ChatProofAnswer(typed: code) != nil }

    public func refresh() async {
        hasKey = proof.hasKey
        biometry = proof.biometry
        do {
            let status = try await proof.status()
            self.status = status
            loadError = nil
            // The server forgot this key (a restore, a removal elsewhere): it signs nothing any more.
            if hasKey, !status.enrolled {
                proof.forget()
                hasKey = false
                notice = .keyLost
            }
        } catch {
            loadError = error
        }
    }

    /// Asks the code that turning it on takes.
    public func turnOn() async {
        guard !isBusy else { return }
        notice = nil
        await ask()
    }

    public func submit(reason: String) async {
        guard let asked = question, let answer = ChatProofAnswer(typed: code), case .code(let typed) = answer else { return }
        code = ""
        notice = nil
        phase = .checking
        let visit = visit
        if challenge.map({ now() - $0.at > Self.challengeAge }) ?? true {
            guard let fresh = await options(), visit == self.visit else { return }
            // Other letters are asked by now: what was typed answers the old ones.
            guard fresh.letters == asked.letters || typed.allSatisfy({ $0.isNumber || $0.isWhitespace }) else {
                phase = .code(fresh)
                notice = .tooLate
                return
            }
        }
        guard let text = challenge?.text else { return }
        challenge = nil
        do {
            let status = try await proof.enroll(challenge: text, code: typed, reason: reason)
            self.status = status
            hasKey = proof.hasKey
            phase = .idle
        } catch {
            phase = .idle
            switch error {
            case .cancelled: break
            case .biometrics, .keyLost: notice = .biometrics
            case .hub(let failure):
                notice = ProofNotice(failure)
                if notice == .refused, visit == self.visit { await ask() }
            }
        }
    }

    public func turnOff() async {
        guard !isBusy else { return }
        notice = nil
        phase = .asking
        defer { phase = .idle }
        do {
            try await proof.turnOff()
            status?.enrolled = false
            hasKey = false
        } catch {
            notice = .failed(error)
        }
    }

    public func questionExpired(_ asked: ProofQuestion) {
        guard question == asked else { return }
        code = ""
        phase = .idle
        notice = .tooLate
    }

    /// Cancelled, or the screen was left.
    public func leave() {
        code = ""
        guard phase != .checking else { return }
        visit += 1
        challenge = nil
        phase = .idle
    }

    private func ask() async {
        code = ""
        phase = .asking
        let visit = visit
        guard let question = await options(), visit == self.visit else { return }
        phase = .code(question)
    }

    private func options() async -> ProofQuestion? {
        do {
            let options = try await proof.enrollOptions()
            guard let question = options.question, let device = options.device else {
                throw APIError.decoding(description: "missing question or device")
            }
            challenge = (device.challenge, now())
            return question
        } catch let error as APIError {
            phase = .idle
            notice = ProofNotice(error)
        } catch {}
        return nil
    }
}
