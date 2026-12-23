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

    func testEditLinesStandOutFromTheMaterial() throws {
        func cage(_ color: SIMD3<Double>) throws -> CageColors {
            let scene = packet { scene in
                for id in scene.materials.keys { scene.materials[id]?.name = "Paint"; scene.materials[id]?.baseColorFactor = SIMD4(color, 1) }
            }
            return StageFinish.palette(.gallery).cage(on: try XCTUnwrap(scene.instances.first), in: scene)
        }
        XCTAssertEqual(try cage(SIMD3(0.02, 0.05, 0.16)), .onDark)
        XCTAssertEqual(try cage(SIMD3(0.82, 0.82, 0.80)), .onLight)
    }

    func testSwitchComesBackToTheSameView() {
        typealias View = ViewSwitch.View
        var turn = ViewSwitch()
        XCTAssertEqual(turn.turn(View(shading: .solid), staged: true), View(shading: .materialPreview))
        var lit = ViewSwitch()
        XCTAssertEqual(lit.turn(View(shading: .solid), staged: false), View(shading: .sceneLit), "Its own light wins")

        let lines = View(shading: .wireframe), traced = View(shading: .pathTraced), xRay = View(shading: .materialPreview, xRay: true)
        XCTAssertEqual(turn.turn(traced, staged: true), View(shading: .solid))
        XCTAssertEqual(turn.turn(lines, staged: true), traced)
        XCTAssertEqual(turn.turn(traced, staged: true), lines)
        XCTAssertEqual(turn.turn(xRay, staged: true), traced, "X-ray is a working view and goes away")
        XCTAssertEqual(turn.turn(traced, staged: true), xRay)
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

    /// Draws a canvas of the default scene and returns its pixels.
    @MainActor
    private func draw(_ stage: ViewStage?, selected: Bool = false) throws -> [UInt8] {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device)
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: 160, height: 120), device: device)
        renderer.attach(to: view)
        renderer.shadingMode = .materialPreview
        renderer.stage = stage
        let scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        let selection = selected ? SelectionState(selectedObjectIDs: [cube.id], activeObjectID: cube.id) : SelectionState()
        renderer.overlayContext = ViewportOverlayContext(options: .none, selection: selection, show3DCursor: false)
        renderer.currentPacket = SceneEvaluator().evaluate(snapshot: scene, selection: selection, aspectRatio: 4 / 3)
        let target = try XCTUnwrap(view.currentDrawable?.texture)
        view.draw()
        XCTAssertEqual(renderer.diagnostics().renderedFrameCount, 1)
        XCTAssertEqual(renderer.diagnostics().cacheStats.uploadFailures, 0)
        let queue = try XCTUnwrap(renderer.commandQueue), row = (target.width * 4 + 255) / 256 * 256
        let buffer = try XCTUnwrap(device.makeBuffer(length: row * target.height, options: .storageModeShared))
        let commands = try XCTUnwrap(queue.makeCommandBuffer()), copy = try XCTUnwrap(commands.makeBlitCommandEncoder())
        copy.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: target.width, height: target.height, depth: 1), to: buffer, destinationOffset: 0,
                  destinationBytesPerRow: row, destinationBytesPerImage: row * target.height)
        copy.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        let bytes = buffer.contents().assumingMemoryBound(to: UInt8.self)
        return (0..<target.height).flatMap { y in (0..<target.width * 4).map { bytes[y * row + $0] } }
    }

    @MainActor
    func testStagesAndTheRimCanBeSeen() throws {
        let plain = try draw(nil)
        XCTAssertEqual(plain, try draw(nil), "A canvas draws the same twice")
        var seen = [plain]
        for look in StageLook.allCases {
            for dark in [false, true] {
                let frame = try draw(ViewStage(look: look, isDark: dark))
                XCTAssertFalse(seen.contains(frame), "\(look) \(dark) looks like nothing else")
                seen.append(frame)
            }
        }
        let stage = ViewStage(look: .showroom, isDark: true)
        let changed = zip(try draw(stage), try draw(stage, selected: true)).filter { $0 != $1 }.count
        XCTAssertGreaterThan(changed, 200, "The rim shows")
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
