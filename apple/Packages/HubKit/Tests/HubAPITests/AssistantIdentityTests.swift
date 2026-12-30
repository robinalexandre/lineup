import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("The assistant's name, character and face")
struct AssistantIdentityTests {
    private static let image = String(repeating: "a", count: 64) + ".jpg"

    // MARK: Reading what the hub says

    @Test("The hub's answer reads whole")
    func whole() throws {
        let json = #"""
            {"identity": {"name": "Nova", "name_set_here": true, "name_limit": 40, "persona": "Warm and brief.",
              "persona_source": "app", "persona_limit": 8000, "face": "3f9a1c0b2d4e5f60",
              "versions": [{"id": "3f9a1c0b2d4e5f60", "image": "\#(Self.image)", "source": "generated", "from": null,
                            "description": "a calm fox, watercolour", "created_at": "2026-12-29T10:00:00Z"}],
              "generation": {"available": true, "provider": "gemini", "description_limit": 500}, "restart_needed": false}}
            """#
        let identity = try HubJSON.decode(AssistantIdentityResponse.self, from: Data(json.utf8)).identity
        #expect(identity.name == "Nova" && identity.nameSetHere && identity.nameLimit == 40)
        #expect(identity.persona == "Warm and brief." && identity.personaSource == .app && identity.personaLimit == 8000)
        #expect(identity.version(identity.face)?.description == "a calm fox, watercolour")
        #expect(identity.generation == FaceGeneration(available: true, provider: "gemini", descriptionLimit: 500))
        #expect(!identity.restartNeeded)
    }

    @Test("A newer or partial answer still reads; a version that is no picture is left out alone")
    func lenient() throws {
        let json = #"""
            {"name": "Nova", "persona_source": "cloud", "face": 4, "later": {"x": 1},
             "versions": [{"id": "a", "image": "../secret.jpg"}, 7, {"id": "b", "image": "\#(Self.image)", "source": "dreamt"}]}
            """#
        let identity = try HubJSON.decode(AssistantIdentity.self, from: Data(json.utf8))
        #expect(identity.personaSource == .unknown && identity.face == nil)
        #expect(identity.versions == [FaceVersion(id: "b", image: Self.image)])
        #expect(!identity.generation.available && identity.nameLimit == 40)
    }

    // MARK: What is sent

    @Test("A field left alone is not sent, one given back is null")
    func patches() throws {
        func body(_ patch: AssistantIdentityPatch) throws -> [String: JSONValue] {
            let endpoint = Routes.Identity.save(patch)
            #expect(endpoint.routeDescription == "PUT /assistant/identity")
            return try JSONDecoder().decode([String: JSONValue].self, from: #require(endpoint.body))
        }
        #expect(try body(AssistantIdentityPatch(name: .text("Nova"))) == ["name": .string("Nova")])
        #expect(try body(AssistantIdentityPatch(persona: .server)) == ["persona": .null])
        #expect(try body(AssistantIdentityPatch(name: .server, persona: .text(""))) == ["name": .null, "persona": .string("")])
    }

    @Test("What is typed becomes a patch only when it changes something and names the assistant")
    func drafts() {
        let identity = AssistantIdentity(name: "Nova", persona: "Brief.")
        var draft = AssistantIdentityDraft(identity)
        #expect(draft.patch(from: identity) == nil)
        draft.name = " Nova "
        #expect(draft.patch(from: identity) == nil)
        draft.name = "Milo "
        #expect(draft.patch(from: identity) == AssistantIdentityPatch(name: .text("Milo")))
        draft.persona = ""
        #expect(draft.patch(from: identity) == AssistantIdentityPatch(name: .text("Milo"), persona: .text("")))
        draft.name = "  "
        #expect(draft.patch(from: identity) == nil)
    }

    @Test("A new answer keeps the words not saved yet")
    func following() {
        let old = AssistantIdentity(name: "Nova", persona: "Brief.")
        var draft = AssistantIdentityDraft(old)
        draft.persona = "Brief and warm"
        draft.follow(from: old, to: AssistantIdentity(name: "Milo", persona: "Long."))
        #expect(draft.name == "Milo" && draft.persona == "Brief and warm")
    }

    @Test("The face's routes: null for no face, no version for a new picture")
    func faceRoutes() throws {
        func body(_ endpoint: Endpoint<AssistantIdentityResponse>) throws -> [String: JSONValue] {
            try JSONDecoder().decode([String: JSONValue].self, from: #require(endpoint.body))
        }
        #expect(try body(Routes.Identity.chooseFace(nil)) == ["version": .null])
        #expect(try body(Routes.Identity.chooseFace("v1")) == ["version": .string("v1")])
        #expect(try body(Routes.Identity.generateFace("a fox")) == ["description": .string("a fox")])
        #expect(try body(Routes.Identity.generateFace("bluer", from: "v1")) == ["description": .string("bluer"), "from": .string("v1")])
        #expect(Routes.Identity.generateFace("a fox").timeout == .seconds(200))
        #expect(Routes.Identity.deleteVersion("v1").routeDescription == "DELETE /assistant/face/versions/v1")
        #expect(Routes.Identity.face(Self.image).routeDescription == "GET /assistant/faces/\(Self.image)")
    }

    @Test("A PNG or a WebP goes as it is; a photo, a file too big or no picture does not")
    func uploads() {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2])
        #expect(FaceUpload(asIs: png)?.dataURL == "data:image/png;base64,iVBORw0KGgoBAg==")
        #expect(FaceUpload(asIs: Data("RIFF....WEBPVP8 ".utf8))?.mimeType == "image/webp")
        #expect(FaceUpload(asIs: Data([0xFF, 0xD8, 0xFF, 0xE0])) == nil)
        #expect(FaceUpload(asIs: Data("RIFF....WAVE".utf8)) == nil)
        #expect(FaceUpload(asIs: Data()) == nil)
        #expect(FaceUpload(asIs: png + Data(count: FaceUpload.maxBytes)) == nil)
    }

    @Test("A photo is drawn again with a short side of 1024, never larger than it is")
    func sizes() {
        #expect(FaceUpload.longSide(width: 4032, height: 3024) == 1366)
        #expect(FaceUpload.longSide(width: 3000, height: 9000) == 3072)
        #expect(FaceUpload.longSide(width: 640, height: 480) == 640)
    }

    // MARK: The mock hub

    @Test("A picture made is a version, then the face, told to a paired app only")
    func faceOnTheMock() async throws {
        let mock = MockHubClient(options: MockOptions())
        #expect(try await mock.send(Routes.Hub.aboutAsDevice()).assistantFace == nil)
        let made = try await mock.send(Routes.Identity.generateFace("a calm fox"))
        let version = try #require(made.version)
        #expect(made.identity.face == nil && made.identity.versions == [version])

        #expect(try await mock.send(Routes.Identity.chooseFace(version.id)).identity.face == version.id)
        #expect(try await mock.send(Routes.Hub.aboutAsDevice()).assistantFace == version.image)
        #expect(try await mock.send(Routes.Hub.about()).assistantFace == nil)
        #expect(try await !mock.send(Routes.Identity.face(version.image)).isEmpty)

        await #expect(throws: APIError.server(status: 409, code: "conflict", detail: "This version is the face: choose another one first.")) {
            try await mock.send(Routes.Identity.deleteVersion(version.id))
        }
        #expect(try await mock.send(Routes.Identity.chooseFace(nil)).identity.face == nil)
        #expect(try await mock.send(Routes.Identity.deleteVersion(version.id)).identity.versions.isEmpty)
    }

    @Test("A photo larger than the other bodies' limit is taken, and the last twelve are kept")
    func importsOnTheMock() async throws {
        let mock = MockHubClient(options: MockOptions())
        var first: FaceVersion?
        for index in 0..<13 {
            let upload = FaceUpload(mimeType: "image/jpeg", data: Data(repeating: UInt8(index), count: 60_000))
            let answer = try await mock.send(Routes.Identity.importFace(upload))
            if index == 0 {
                first = answer.version
                _ = try await mock.send(Routes.Identity.chooseFace(answer.version?.id))
            }
        }
        let identity = try await mock.send(Routes.Identity.read()).identity
        #expect(identity.versions.count == 12)
        #expect(identity.versions.first == first, "the face never leaves")
    }

    @Test("A name set here is given back to the hub's own")
    func nameOnTheMock() async throws {
        let mock = MockHubClient(options: MockOptions())
        let named = try await mock.send(Routes.Identity.save(AssistantIdentityPatch(name: .text("Nova"), persona: .text("Brief.")))).identity
        #expect(named.nameSetHere && named.personaSource == .app && named.restartNeeded)
        #expect(try await mock.send(Routes.Hub.about()).displayName == "Nova")
        let back = try await mock.send(Routes.Identity.save(AssistantIdentityPatch(name: .server))).identity
        #expect(back.name == "Assistant" && !back.nameSetHere && back.persona == "Brief.")
    }
}
