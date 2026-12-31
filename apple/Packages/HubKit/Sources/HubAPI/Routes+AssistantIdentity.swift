import Foundation
import HubCore

extension Routes {
    /// The assistant's name, character and face (hub-api.md §44), on a hub at API level 8
    /// (`HubAbout.changesIdentity`); an older one answers `404`.
    public enum Identity {
        public static func read() -> Endpoint<AssistantIdentityResponse> { .get("/assistant/identity") }

        /// `422 invalid` on `name` or `persona`: nothing is kept then.
        public static func save(_ patch: AssistantIdentityPatch) -> Endpoint<AssistantIdentityResponse> {
            .send(.put, "/assistant/identity", body: patch)
        }

        /// A new version, not the face yet.
        public static func importFace(_ upload: FaceUpload) -> Endpoint<AssistantIdentityResponse> {
            .send(.post, "/assistant/face/versions", body: ImportBody(image: upload.dataURL), timeout: .seconds(120))
        }

        /// Billed by the image provider: only ever sent from the user's own press. With `from`,
        /// that version changed as described. `409 not_available` without a provider.
        public static func generateFace(_ description: String, from version: String? = nil) -> Endpoint<AssistantIdentityResponse> {
            .send(.post, "/assistant/face/generate", body: GenerateBody(description: description, from: version), timeout: .seconds(200))
        }

        /// `nil` takes the face off: the initial comes back, the versions stay.
        public static func chooseFace(_ version: String?) -> Endpoint<AssistantIdentityResponse> {
            .send(.put, "/assistant/face", body: ChooseBody(version: version))
        }

        /// `409 conflict` for the face itself.
        public static func deleteVersion(_ id: String) -> Endpoint<AssistantIdentityResponse> {
            .send(.delete, "/assistant/face/versions/\(segment(id))")
        }

        /// One expression of a version (§44.1), from a hub at level 9. Billed by the image
        /// provider: only ever sent from the user's own press, one request per expression.
        public static func makeExpression(_ expression: String, of version: String) -> Endpoint<AssistantIdentityResponse> {
            .send(.post, "/assistant/face/expressions", body: ExpressionBody(version: version, expression: expression), timeout: .seconds(200))
        }

        /// The version is the one picture again.
        public static func deleteExpressions(of version: String) -> Endpoint<AssistantIdentityResponse> {
            .send(.delete, "/assistant/face/versions/\(segment(version))/expressions")
        }

        /// Whether the assistant may add an expression by itself (§44.1), from a hub at level 10;
        /// those it added stay either way.
        public static func setAutoExpressions(_ enabled: Bool) -> Endpoint<AssistantIdentityResponse> {
            .send(.put, "/assistant/face/expressions/auto", body: AutoBody(enabled: enabled))
        }

        /// Forgets an expression the assistant added, with its portraits.
        public static func forgetExpression(_ name: String) -> Endpoint<AssistantIdentityResponse> {
            .send(.delete, "/assistant/face/expressions/\(segment(name))")
        }

        /// The picture `name` (`FaceVersion.image`, `HubAbout.assistantFace`).
        public static func face(_ name: String) -> Endpoint<Data> { .raw("/assistant/faces/\(segment(name))") }

        struct ImportBody: Codable {
            var image: String
        }

        struct ExpressionBody: Codable {
            var version: String
            var expression: String
        }

        struct AutoBody: Codable {
            var enabled: Bool
        }

        struct GenerateBody: Codable {
            var description: String
            var from: String?
        }

        struct ChooseBody: Codable {
            var version: String?

            /// The hub reads an explicit `null` as "no face".
            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(version, forKey: .version)
            }
        }
    }
}
