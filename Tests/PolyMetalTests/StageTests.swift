import MetalKit
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

final class StageTests: XCTestCase {
    private func packet(_ change: (inout DocumentSnapshot) -> Void = { _ in }) -> RenderPacket {
        var scene = DocumentSnapshot.makeDefault()
        change(&scene)
        return SceneEvaluator().evaluate(snapshot: scene, aspectRatio: 1)
    }

    func testEveryLookGivesFiniteLight() {
        for look in StageLook.allCases {
            for dark in [false, true] {
                let light = StageLight.values(look, dark: dark)
                XCTAssertEqual(simd_length(light.toKey), 1, accuracy: 1e-4)
                XCTAssertGreaterThan(light.toKey.y, 0, "The key light stands above the ground")
                XCTAssertTrue(light.panorama(width: 64, height: 32).allSatisfy { $0.isFinite && $0 >= 0 })
            }
        }
    }

    func testStageLeavesTheArtistsLightAlone() {
        XCTAssertTrue(ViewStage.suits(packet()))
        XCTAssertFalse(ViewStage.suits(packet { $0.environment.preset = .sunset }))
        XCTAssertFalse(ViewStage.suits(packet { $0.environment.hdriVisibleInBackground = true }))
        XCTAssertFalse(ViewStage.suits(packet { scene in
            for (id, object) in scene.objects {
                if case .light(var light) = object.kind { light.kind = .point; scene.objects[id]?.kind = .light(light) }
            }
        }), "A lamp the artist placed is their own light")
    }

    func testFinishStandsInOnlyForMaterialsNobodyPicked() {
        XCTAssertTrue(StageFinish.isUnpicked(nil))
        XCTAssertTrue(StageFinish.isUnpicked(MaterialResource(name: "Default Material")))
        XCTAssertFalse(StageFinish.isUnpicked(MaterialResource(name: "Gray")))
        XCTAssertFalse(StageFinish.isUnpicked(MaterialResource(name: "Default Material", roughnessFactor: 0.2)))
        let palette = StageFinish.palette(.gallery), ids = (0..<40).map { _ in ObjectID() }
        XCTAssertGreaterThan(Set(ids.map { palette.material(for: $0, among: 40).id }).count, 1)
        XCTAssertEqual(palette.material(for: ids[0], among: 1).id, palette.material(for: ids[0], among: 40).id)
        XCTAssertEqual(Set(ids.map { palette.material(for: $0, among: 5000).id }).count, 1)
    }

    func testStarterMaterialsAreNew() {
        XCTAssertTrue(Set(StageLook.gallery.starterMaterials().map(\.id)).isDisjoint(with: StageLook.gallery.starterMaterials().map(\.id)))
    }

    @MainActor
    func testStageIsOnlyForTheWorkingCanvas() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device), packet = packet()
        XCTAssertFalse(renderer.showsStage(for: packet), "Off until someone chooses a look")
        renderer.stage = ViewStage(look: .gallery, isDark: true)
        XCTAssertFalse(renderer.showsStage(for: packet), "Solid stays plain")
        renderer.shadingMode = .materialPreview
        XCTAssertTrue(renderer.showsStage(for: packet))
        renderer.xRayEnabled = true
        XCTAssertFalse(renderer.showsStage(for: packet))
        renderer.xRayEnabled = false
        renderer.isShotPreview = true
        XCTAssertFalse(renderer.showsStage(for: packet))
    }
}
