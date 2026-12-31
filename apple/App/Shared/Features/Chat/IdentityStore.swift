import Foundation
import HubAPI
import HubCore
import Observation

/// The screen of the assistant's name, character and face (hub-api.md §44): what the hub keeps,
/// what is being typed, the version looked at, and the one write that runs at a time.
@MainActor @Observable
final class IdentityStore {
    enum Work: Hashable {
        case saving, importing, generating, refining, choosing, deleting, expressing
    }

    /// Where a failure is said: beside what was asked.
    struct Progress: Hashable {
        var done: Int
        var total: Int
    }

    enum Part: Hashable {
        case identity, face
    }

    enum Cause: Hashable {
        case hub(APIError)
        /// The file or the photo picked is not a picture this device can read.
        case unreadable
    }

    struct Problem: Hashable {
        var part: Part
        var cause: Cause
    }

    private(set) var identity: AssistantIdentity?
    private(set) var loadError: APIError?
    var draft = AssistantIdentityDraft(AssistantIdentity(name: ""))
    /// What to draw, or what to change in the version looked at.
    var request = ""
    /// The version looked at; choosing it is what makes it the face.
    private(set) var picked: String?
    private(set) var work: Work?
    /// While the expressions are made: the one being made and how many were asked for.
    private(set) var expressing: Progress?
    private(set) var problem: Problem?

    /// The versions known when a generation's answer was lost on the way: the hub may well have
    /// finished it, and billed it, so the next one read is shown instead of asked for again.
    @ObservationIgnored private var lostAfter: Set<String>?
    @ObservationIgnored private let client: any HubClientProtocol
    /// The name or the face changed: the rest of the app reads them from `/about`.
    @ObservationIgnored private let changed: @MainActor () async -> Void

    init(client: any HubClientProtocol, changed: @escaping @MainActor () async -> Void) {
        self.client = client
        self.changed = changed
    }

    var shown: FaceVersion? { identity?.version(picked) }
    var showsCurrentFace: Bool { shown != nil && picked == identity?.face }
    var patch: AssistantIdentityPatch? { identity.flatMap(draft.patch(from:)) }
    var canGenerate: Bool { work == nil && !trimmedRequest.isEmpty }

    private var trimmedRequest: String { request.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: Reading

    func load() async {
        guard work == nil else { return }
        loadError = nil
        do throws(APIError) {
            let read = try await client.send(Routes.Identity.read()).identity
            guard work == nil else { return }
            let before = identity
            take(read)
            if let before { await tell(before, read) }
        } catch .cancelled {
        } catch {
            loadError = error
        }
    }

    func pick(_ version: FaceVersion) {
        picked = version.id
        if problem?.part == .face { problem = nil }
    }

    // MARK: The name and the character

    @discardableResult
    func save() async -> Bool {
        let sent = draft
        guard let patch, let saved = await run(.saving, .identity, Routes.Identity.save(patch)) else { return false }
        if draft.name == sent.name { draft.name = saved.identity.name }
        if draft.persona == sent.persona { draft.persona = saved.identity.persona }
        return true
    }

    func takeServerName() async {
        guard let saved = await run(.saving, .identity, Routes.Identity.save(AssistantIdentityPatch(name: .server))) else { return }
        draft.name = saved.identity.name
    }

    func takeServerPersona() async {
        guard let saved = await run(.saving, .identity, Routes.Identity.save(AssistantIdentityPatch(persona: .server))) else { return }
        draft.persona = saved.identity.persona
    }

    // MARK: The face

    /// `prepare` reads and shrinks the picture picked; `nil` when it is not one.
    func importFace(_ prepare: @MainActor () async -> FaceUpload?) async {
        guard work == nil else { return }
        work = .importing
        problem = nil
        let upload = await prepare()
        work = nil
        guard let upload else {
            problem = Problem(part: .face, cause: .unreadable)
            return
        }
        _ = await run(.importing, .face, Routes.Identity.importFace(upload))
    }

    /// Billed by the image provider: only ever from the user's own press. `refining` starts from
    /// the version looked at.
    func generate(refining: Bool) async {
        guard canGenerate, !refining || shown != nil else { return }
        let endpoint = Routes.Identity.generateFace(trimmedRequest, from: refining ? picked : nil)
        if await run(refining ? .refining : .generating, .face, endpoint) != nil { request = "" }
    }

    func useShown() async {
        guard let shown else { return }
        _ = await run(.choosing, .face, Routes.Identity.chooseFace(shown.id))
    }

    /// Back to the initial; the versions stay.
    func removeFace() async {
        _ = await run(.choosing, .face, Routes.Identity.chooseFace(nil))
    }

    func delete(_ version: FaceVersion) async {
        _ = await run(.deleting, .face, Routes.Identity.deleteVersion(version.id))
    }

    // MARK: The expressions

    /// The expressions the version looked at has no portrait for yet, on a hub that can make them.
    var missingExpressions: [String] {
        guard let shown, let offered = identity?.expressions, offered.available else { return [] }
        return offered.names.filter { shown.expressions[$0] == nil }
    }

    /// One picture per expression, each billed by the image provider: only ever from the user's
    /// own press, one after the other. Those made stay when one fails.
    func makeExpressions() async {
        let names = missingExpressions
        guard work == nil, let version = shown, !names.isEmpty else { return }
        work = .expressing
        problem = nil
        for (index, name) in names.enumerated() {
            expressing = Progress(done: index + 1, total: names.count)
            do throws(APIError) {
                take(try await client.send(Routes.Identity.makeExpression(name, of: version.id)).identity)
            } catch {
                problem = Problem(part: .face, cause: .hub(error))
                break
            }
        }
        expressing = nil
        work = nil
        // The chat draws the face's expressions from `/about`.
        if version.id == identity?.face { await changed() }
    }

    func removeExpressions() async {
        guard let shown else { return }
        let isFace = shown.id == identity?.face
        if await run(.deleting, .face, Routes.Identity.deleteExpressions(of: shown.id)) != nil, isFace { await changed() }
    }

    /// Whether the assistant may add an expression by itself; those it added stay either way.
    func setAutoExpressions(_ enabled: Bool) async {
        _ = await run(.saving, .face, Routes.Identity.setAutoExpressions(enabled))
    }

    /// Forgets an expression the assistant added, with its portraits: the chat draws the
    /// face's expressions from `/about`.
    func forgetExpression(_ name: String) async {
        if await run(.deleting, .face, Routes.Identity.forgetExpression(name)) != nil { await changed() }
    }

    // MARK: Helpers

    private func run(
        _ work: Work, _ part: Part, _ endpoint: Endpoint<AssistantIdentityResponse>
    ) async -> AssistantIdentityResponse? {
        guard self.work == nil else { return nil }
        self.work = work
        problem = nil
        lostAfter = nil
        defer { self.work = nil }
        do throws(APIError) {
            let answer = try await client.send(endpoint)
            let before = identity
            take(answer.identity)
            if let version = answer.version { picked = version.id }
            await tell(before, answer.identity)
            return answer
        } catch {
            problem = Problem(part: part, cause: .hub(error))
            if work == .generating || work == .refining { await lookForLostVersion(after: error) }
            return nil
        }
    }

    private func tell(_ before: AssistantIdentity?, _ after: AssistantIdentity) async {
        if before?.name != after.name || before?.face != after.face { await changed() }
    }

    private func lookForLostVersion(after error: APIError) async {
        guard error.queuesWrite else { return }
        lostAfter = Set(identity?.versions.map(\.id) ?? [])
        if let read = try? await client.send(Routes.Identity.read()) { take(read.identity) }
    }

    private func take(_ new: AssistantIdentity) {
        if let old = identity {
            draft.follow(from: old, to: new)
        } else {
            draft = AssistantIdentityDraft(new)
            picked = new.face
        }
        identity = new
        if let lostAfter, let made = new.versions.first(where: { !lostAfter.contains($0.id) }) {
            self.lostAfter = nil
            picked = made.id
            request = ""
            problem = nil
        }
        if new.version(picked) == nil { picked = new.face }
    }
}
