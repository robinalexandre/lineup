import Foundation
import HubCore

extension Routes {
    /// One animal's sounds, learned from the user's recordings (hub-api.md §40, under test).
    public enum AnimalTranslation {
        public static let contextLimit = 40

        public static func page() -> Endpoint<AnimalTranslationPage> { .get("/animal-translation") }

        /// `nil` clears the name.
        public static func name(_ animal: String?) -> Endpoint<AnimalTranslationPage> {
            .send(.put, "/animal-translation", body: NameBody(animal: animal))
        }

        /// `422` on `audio` for a sound the hub cannot read, silent or too short. A retry sends the
        /// same endpoint again, so its idempotency key never adds the recording twice.
        public static func add(_ sound: AnimalSound, context: String) -> Endpoint<AnimalRecordingResponse> {
            .send(
                .post, "/animal-translation/recordings", body: SoundBody(context: context, audio: sound.dataURL, name: sound.name),
                creating: true, timeout: .seconds(120))
        }

        public static func relabel(_ id: String, context: String) -> Endpoint<AnimalRecordingResponse> {
            .send(.put, "/animal-translation/recordings/\(segment(id))", body: ContextBody(context: context))
        }

        public static func delete(_ id: String) -> Endpoint<NoContent> {
            .send(.delete, "/animal-translation/recordings/\(segment(id))")
        }

        public static func audio(_ id: String) -> Endpoint<Data> {
            Endpoint(
                method: .get, path: "/animal-translation/recordings/\(segment(id))/audio", timeout: .seconds(60), accept: "*/*",
                decode: { $0 })
        }

        /// A guess for a sound that is not kept; `409 not_trained` before the training is complete.
        public static func interpret(_ sound: AnimalSound) -> Endpoint<AnimalInterpretation> {
            .send(
                .post, "/animal-translation/interpret", body: SoundBody(context: nil, audio: sound.dataURL, name: sound.name),
                timeout: .seconds(120))
        }

        struct NameBody: Codable {
            var animal: String?

            /// The hub reads an explicit `null` as "no name".
            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(animal, forKey: .animal)
            }
        }

        struct ContextBody: Codable {
            var context: String
        }

        struct SoundBody: Codable {
            var context: String?
            var audio: String
            var name: String?
        }
    }
}
