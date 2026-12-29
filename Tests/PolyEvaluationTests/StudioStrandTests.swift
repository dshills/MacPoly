import Foundation
import PolyCore
@testable import PolyEvaluation
import XCTest

final class StudioStrandTests: XCTestCase {
    func testCombinedStudyKeepsStrandsAndRestoresMinimumReader() throws {
        var draft = StudioCharacter(.kai)
        draft.face = FaceShape()
        draft.portraitMaterials = true
        let classic = try draft.encoded()
        draft.portraitStudy = true
        XCTAssertEqual(draft.version, 9)
        draft.strandHair = .init(length: 0.35, density: 0, windResponse: 0.63, scalpCoverage: 1)
        XCTAssertEqual(draft.version, 10)
        let reopened = try StudioCharacter.read(draft.encoded())
        XCTAssertEqual(reopened, draft)
        var wrongVersion = try XCTUnwrap(JSONSerialization.jsonObject(with: draft.encoded()) as? [String: Any])
        wrongVersion["version"] = 9
        XCTAssertThrowsError(try StudioCharacter.read(JSONSerialization.data(withJSONObject: wrongVersion)))
        draft.portraitStudy = nil
        XCTAssertEqual(draft.version, 8)
        draft.strandHair?.length = .infinity
        XCTAssertThrowsError(try draft.encoded())
        draft.strandHair = nil
        XCTAssertEqual(try draft.encoded(), classic)
    }

    func testPortraitStrandsBindOnceAndWindSurvivesAnimation() throws {
        var draft = StudioCharacter(.kai)
        draft.face = FaceShape()
        draft.wearsHair = true
        draft.portraitStudy = true
        draft.portraitMaterials = true
        draft.strandHair = .init(density: 0)
        draft.motion = .wave
        let live = try StudioCharacter.read(draft.encoded()).make()
        let scene = live.scene
        let hair = try XCTUnwrap(scene.strandHair(on: live.bodyID))
        let data = try XCTUnwrap(scene.objects[hair]?.kind.meshData)
        let skin = try XCTUnwrap(data.skinBinding)
        let mesh = try XCTUnwrap(scene.meshes[data.meshID])
        XCTAssertEqual(skin.skeletonID, live.skeletonID)
        XCTAssertEqual(skin.vertexWeights.count, mesh.vertexCount)
        XCTAssertGreaterThan(mesh.faceCount, 0)
        XCTAssertTrue(scene.materials.values.contains { $0.skinProfile != nil })
        let wind = try windTracks(scene, live.skeletonID)
        XCTAssertTrue(wind.contains { track in
            track.keyframes.contains { $0.value != track.keyframes.first?.value }
        })
        XCTAssertThrowsError(try draft.addingStrands(to: scene, on: live.bodyID, clips: []))
        draft.strandHair?.windResponse = 0
        var preview = StudioCharacter.Preview()
        let still = try preview.prepare(draft, animated: true)
        XCTAssertNotNil(still.scene.strandHair(on: still.bodyID))
        XCTAssertTrue(try windTracks(still.scene, still.skeletonID).isEmpty)
        draft.wearsHair = false
        let hidden = try preview.prepare(draft, animated: true)
        XCTAssertNil(hidden.scene.strandHair(on: hidden.bodyID))
    }

    private func windTracks(_ scene: DocumentSnapshot, _ rig: SkeletonID) throws -> [AnimationTrack] {
        let joints = try XCTUnwrap(scene.skeletons[rig]).joints
        let guides = Set(joints.filter { $0.name.hasPrefix("Wind Strand ") }.map(\.id))
        XCTAssertEqual(guides.count, 128)
        let clip = try XCTUnwrap(scene.renderSettings.activeClipID.flatMap { scene.clips[$0] })
        return clip.tracks.filter {
            if case .jointTranslation(rig, let joint) = $0.target { return guides.contains(joint) }
            return false
        }
    }
}
