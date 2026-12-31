import CryptoKit
import Foundation
import HubCore
import HubFixtures

/// The assistant's name, character and face (§44) as the mock hub plays them: its image provider
/// draws one of two fixtures, a new version is never the face, and the last twelve are kept.
struct MockIdentity: Sendable {
    /// The hub's own settings, which a field given back returns to.
    var serverName = HubAbout.defaultAssistantName
    var serverPersona = ""
    var name: String?
    var persona: String?
    var face: String?
    var versions: [FaceVersion] = []
    var pictures: [String: Data] = [:]
    var provider: String? = "gemini"
    /// The expressions the assistant added, and whether it may add more.
    var custom: [CustomExpression] = []
    var auto = false

    static let maxVersions = 12
    /// What the mock's provider makes: a new picture, then a version changed.
    static let drawn = "7e138867bc7e414b7a7402eb02dc168ea4855117c4baa45bf038baec4def5d23.jpg"
    static let redrawn = "54f3fd768f44d9048b4214bbe28646b4b5ef424f5fd7994c60388d3ed8d51065.jpg"
    /// The expressions the mock makes of a version, each drawn as the same fixture.
    static let expressions = ["smile", "amused", "surprised", "caring", "focused", "wink"]

    var expressionNames: [String] { Self.expressions + custom.map(\.name) }
    var motions: [String: String] {
        custom.reduce(into: ["wink": "wink"]) { moves, added in moves[added.name] = added.motion == "still" ? nil : added.motion }
    }

    var shown: AssistantIdentity {
        AssistantIdentity(
            name: name ?? serverName, nameSetHere: name != nil, persona: persona ?? serverPersona,
            personaSource: persona == nil ? .file : .app, face: face, versions: versions,
            generation: FaceGeneration(available: provider != nil, provider: provider),
            restartNeeded: name.map { $0 != serverName } ?? false,
            expressions: FaceExpressions(
                names: expressionNames, available: provider != nil, motions: motions, custom: custom, auto: AutoExpressions(enabled: auto)))
    }

    var faceImage: String? { versions.first { $0.id == face }?.image }
    var faceExpressions: [String: String]? {
        versions.first { $0.id == face }.flatMap { $0.expressions.isEmpty ? nil : $0.expressions }
    }

    mutating func add(_ version: FaceVersion) {
        versions.append(version)
        while versions.count > Self.maxVersions, let oldest = versions.firstIndex(where: { $0.id != face }) {
            versions.remove(at: oldest)
        }
    }
}

extension MockServer {
    /// Tests only: a hub with no image provider set up.
    public func removeImageProvider() { db.identity.provider = nil }

    /// `GET /about` as this hub answers it now: the face is told to a paired app only.
    func about(paired: Bool) -> HubAbout {
        var about = Self.about
        about.assistantName = db.identity.shown.name
        about.assistantFace = paired ? db.identity.faceImage : nil
        about.assistantExpressions = paired ? db.identity.faceExpressions : nil
        let moves = db.identity.motions.filter { about.assistantExpressions?[$0.key] != nil }
        about.assistantExpressionMotions = moves.isEmpty ? nil : moves
        return about
    }

    func identityRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        switch (request.method, Self.shape(parts, words: ["identity", "face", "faces", "versions", "generate", "expressions", "auto"])) {
        case ("GET", "identity"):
            return identityAnswer()

        case ("PUT", "identity"):
            let body = try request.decode([String: JSONValue].self)
            var identity = db.identity
            switch body["name"] {
            case .string(let text)?:
                let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, name.count <= 40, name.split(separator: " ").count <= 3 else {
                    throw .invalid(field: "name", detail: "This name is not valid.")
                }
                identity.name = name
            case .null?: identity.name = nil
            case nil: break
            default: throw .invalid(field: "name", detail: "This name is not valid.")
            }
            switch body["persona"] {
            case .string(let text)?: identity.persona = text.trimmingCharacters(in: .whitespacesAndNewlines)
            case .null?: identity.persona = nil
            case nil: break
            default: throw .invalid(field: "persona", detail: "This text is not valid.")
            }
            db.identity = identity
            return identityAnswer()

        case ("POST", "face/versions"):
            let url = try request.decode(Routes.Identity.ImportBody.self).image
            guard url.hasPrefix("data:image/"), let comma = url.firstIndex(of: ","),
                let data = Data(base64Encoded: String(url[url.index(after: comma)...]))
            else { throw .invalid(field: "image", detail: "image must be a JPEG, PNG or WebP data URL.") }
            guard data.count <= FaceUpload.maxBytes else { throw .tooLarge }
            let name = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() + ".jpg"
            db.identity.pictures[name] = data
            return add(FaceVersion(id: db.nextHex(16), image: name))

        case ("POST", "face/generate"):
            let body = try request.decode(Routes.Identity.GenerateBody.self)
            guard !body.description.isEmpty else { throw .invalid(field: "description", detail: "description is required.") }
            guard body.from == nil || db.identity.versions.contains(where: { $0.id == body.from }) else {
                throw .invalid(field: "from", detail: "No such version to start from.")
            }
            guard db.identity.provider != nil else {
                throw .server(status: 409, code: "not_available", detail: "No image provider is set up on this server.")
            }
            let image = body.from == nil ? MockIdentity.drawn : MockIdentity.redrawn
            return add(FaceVersion(id: db.nextHex(16), image: image, description: body.description))

        case ("POST", "face/expressions"):
            let body = try request.decode(Routes.Identity.ExpressionBody.self)
            guard let index = db.identity.versions.firstIndex(where: { $0.id == body.version }) else {
                throw .invalid(field: "version", detail: "No such version to make an expression of.")
            }
            guard db.identity.expressionNames.contains(body.expression) else {
                throw .invalid(field: "expression", detail: "expression is not one this server makes.")
            }
            guard db.identity.provider != nil else {
                throw .server(status: 409, code: "not_available", detail: "No image provider is set up on this server.")
            }
            db.identity.versions[index].expressions[body.expression] = MockIdentity.redrawn
            return identityAnswer(db.identity.versions[index], status: 201)

        case ("DELETE", "face/versions/*/expressions"):
            guard let index = db.identity.versions.firstIndex(where: { $0.id == parts[2] }) else { throw .notFound }
            db.identity.versions[index].expressions = [:]
            return identityAnswer(db.identity.versions[index])

        case ("PUT", "face/expressions/auto"):
            db.identity.auto = try request.decode(Routes.Identity.AutoBody.self).enabled
            return identityAnswer()

        case ("DELETE", "face/expressions/*"):
            guard let index = db.identity.custom.firstIndex(where: { $0.name == parts[2] }) else { throw .notFound }
            db.identity.custom.remove(at: index)
            for version in db.identity.versions.indices {
                db.identity.versions[version].expressions[parts[2]] = nil
            }
            return identityAnswer()

        case ("PUT", "face"):
            let chosen = try request.decode(Routes.Identity.ChooseBody.self).version
            guard chosen == nil || db.identity.versions.contains(where: { $0.id == chosen }) else { throw .notFound }
            db.identity.face = chosen
            return identityAnswer()

        case ("DELETE", "face/versions/*"):
            guard let index = db.identity.versions.firstIndex(where: { $0.id == parts[2] }) else { throw .notFound }
            guard db.identity.face != parts[2] else {
                throw .server(status: 409, code: "conflict", detail: "This version is the face: choose another one first.")
            }
            db.identity.versions.remove(at: index)
            return identityAnswer()

        case ("GET", "faces/*"):
            guard db.identity.versions.contains(where: { $0.image == parts[1] || $0.expressions.values.contains(parts[1]) }),
                let data = db.identity.pictures[parts[1]] ?? (try? Fixtures.image(parts[1]))
            else { throw .notFound }
            return MockResponse(status: 200, body: data, contentType: "image/jpeg")

        default:
            throw .notFound
        }
    }

    private func identityAnswer(_ version: FaceVersion? = nil, status: Int = 200) -> MockResponse {
        .json(AssistantIdentityResponse(identity: db.identity.shown, version: version), status: status)
    }

    private func add(_ version: FaceVersion) -> MockResponse {
        db.identity.add(version)
        return identityAnswer(version, status: 201)
    }
}
