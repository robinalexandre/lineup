import HubAPI
import HubCore
import HubDesign
import HubFixtures
import XCTest

@testable import Lineup

/// The assistant's name, character and face on the demo's sample data, and its face once chosen
/// on the chat's title and the card.
@MainActor
final class IdentitySnapshots: XCTestCase {
    func testTheScreenAndTheFaceOnceChosen() async throws {
        let model = AppModel.preview()
        try snapshotScreen(.settings(.assistantIdentity), named: "assistant-identity")

        let client = model.repository.client
        let made = try await client.send(Routes.Identity.generateFace("a calm fox"))
        let version = try XCTUnwrap(made.version)
        _ = try await client.send(Routes.Identity.chooseFace(version.id))
        await model.capabilities.refresh(using: client)
        XCTAssertEqual(model.capabilities.assistantFace, version.image)
        let loader = HubImageLoader { [images = model.images] name in try await images.data(for: name, kind: .assistantFace) }
        let ready = await HubImage.preload(version.image, using: loader, maxPixelSize: AssistantAvatar.pixels)
        XCTAssertTrue(ready)
        AssistantCard.open(.settings(.assistantCard), in: model.router.detailColumnContext, router: model.router)
        try snapshotShell(model, named: "assistant-card-face")
    }

    func testTheScreenNeedsAPILevelEight() {
        let capabilities = HubCapabilities(defaults: nil)
        XCTAssertFalse(capabilities.changesIdentity)
        capabilities.update(HubAbout(assistantName: "Sam", apiLevel: 7))
        XCTAssertFalse(capabilities.changesIdentity)
        capabilities.update(HubAbout(assistantName: "Sam", apiLevel: 8))
        XCTAssertTrue(capabilities.changesIdentity)
        XCTAssertNil(capabilities.assistantFace)
        XCTAssertEqual(Place.parent(of: .settings(.assistantIdentity)), .assistant)
        XCTAssertEqual(Route.settings(.assistantIdentity).features, [])
    }

    func testTheHubsOwnSentenceIsSaidWhenItHasOne() {
        XCTAssertEqual(IdentityCopy.problem(.hub(.upstream(detail: "Quota reached."))), "Quota reached.")
        XCTAssertEqual(IdentityCopy.problem(.hub(.server(status: 409, code: "not_available", detail: "No provider."))), "No provider.")
        XCTAssertEqual(IdentityCopy.problem(.hub(.tooLarge)), "Cette image dépasse 12 Mo.")
        XCTAssertEqual(IdentityCopy.problem(.hub(.notFound)), "Cela n’a pas marché.")
        XCTAssertEqual(IdentityCopy.problem(.hub(.offline)), ErrorCopy.message(for: .offline))
    }

    func testAPhotoIsDrawnAgainAsAJPEGAndAPNGStays() throws {
        let png = try Fixtures.image("847a90a36fa88b38bb3a8fcb607a1854252f02c1329d0a1cbc9913eadb226261.png")
        XCTAssertEqual(FacePicture.upload(png), FaceUpload(mimeType: "image/png", data: png))
        let photo = try Fixtures.image("7e138867bc7e414b7a7402eb02dc168ea4855117c4baa45bf038baec4def5d23.jpg")
        let sent = try XCTUnwrap(FacePicture.upload(photo))
        XCTAssertEqual(sent.mimeType, "image/jpeg")
        XCTAssertEqual(PhotoProcessing.pixelSize(of: sent.data), CGSize(width: 768, height: 768))
        XCTAssertNil(FacePicture.upload(Data("not a picture".utf8)))
    }

    func testAVersionIsNamedForVoiceOver() {
        let version = FaceVersion(id: "v", image: "", description: "un renard calme")
        XCTAssertEqual(IdentityCopy.version(version, number: 2, isFace: true), "Version 2, un renard calme, visage actuel")
        XCTAssertEqual(IdentityCopy.version(FaceVersion(id: "v", image: ""), number: 1, isFace: false), "Version 1")
    }
}
