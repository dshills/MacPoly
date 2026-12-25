import Metal
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

/// Darkened corners take light of the surroundings only. Sun and glow stay as bright as they are.
final class SoftShadeTests: XCTestCase {
    private enum Shade { case off, old, new }
    private let width = 320, height = 200

    /// A box on a floor. The sun comes from the camera's side, or from behind the box, so that its shadow lies in front.
    private func picture(_ shade: Shade, sun: Double, sky: Double, behind: Bool = false, glow: Double = 0) throws -> [Double] {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        var scene = DocumentSnapshot.makeEmpty(name: "Corner")
        let dull = MaterialResource(name: "Dull", baseColorFactor: glow > 0 ? [0, 0, 0, 1] : [0.6, 0.6, 0.6, 1], roughnessFactor: 1, emissiveFactor: .init(repeating: glow))
        scene.materials[dull.id] = dull
        let floor = MeshHandle.plane(id: MeshID(), width: 12, depth: 12), box = MeshHandle.cube(id: MeshID(), size: SIMD3(repeating: 1.4))
        for mesh in [floor, box] { scene.meshes[mesh.meshID] = mesh }
        func mesh(_ mesh: MeshHandle, _ y: Double) -> SceneObject {
            SceneObject(name: "Shape", collectionID: scene.rootCollectionID, transform: Transform(translation: [0, y, 0]),
                        kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [dull.id])))
        }
        let camera = SceneObject(name: "Camera", collectionID: scene.rootCollectionID, transform: CameraMath.cameraWorldTransform(eye: [0, 2.2, 5.5], target: [0, 0.7, 0]),
                                 kind: .camera(CameraData(projection: .perspective(focalLengthMM: 30))))
        let lamp = SceneObject(name: "Sun", collectionID: scene.rootCollectionID, transform: CameraMath.cameraWorldTransform(eye: [0, 5, behind ? -5 : 5], target: .zero),
                               kind: .light(LightData(kind: .directional, intensity: sun)))
        for object in [mesh(floor, 0), mesh(box, 0.7), camera, lamp] {
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        scene.renderSettings.activeCameraID = camera.id
        scene.environment.ambientIntensity = sky
        scene.environment.postProcess = PostProcessSettings(ssaoEnabled: shade != .off, ssaoIntensity: 1.2, ssaoRadius: 0.5, ssaoSurroundingsOnly: shade == .new)
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: Double(width) / Double(height))
        let bytes = try OffscreenRenderer(device: device).renderRGBA8SRGB(packet: packet, width: width, height: height, samplesPerPixel: 1, shadingMode: .sceneLit)
        return stride(from: 0, to: bytes.count, by: 4).map { Double(bytes[$0]) + Double(bytes[$0 + 1]) + Double(bytes[$0 + 2]) }
    }

    /// How much darker the effect makes the places that it darkens with all light, and how much of that is left the new way.
    private func compare(sun: Double, sky: Double, behind: Bool = false, glow: Double = 0) throws -> (old: Double, new: Double) {
        let off = try picture(.off, sun: sun, sky: sky, behind: behind, glow: glow), old = try picture(.old, sun: sun, sky: sky, behind: behind, glow: glow)
        let new = try picture(.new, sun: sun, sky: sky, behind: behind, glow: glow)
        // Below the middle: the floor in front of the box, where both meet.
        let corner = (height / 2 * width..<off.count).filter { off[$0] - old[$0] > 12 }
        XCTAssertGreaterThan(corner.count, 100, "The effect shows")
        func mean(_ picture: [Double]) -> Double { corner.reduce(0) { $0 + off[$1] - picture[$1] } / Double(corner.count) }
        let result = (old: mean(old), new: mean(new))
        print("SOFT sun \(sun) sky \(sky) behind \(behind) glow \(glow): \(corner.count) places, darker by \(result.old) before and \(result.new) now")
        return result
    }

    func testSunlitCornersStayBright() throws {
        let lit = try compare(sun: 4, sky: 0.15)
        XCTAssertLessThan(lit.new, lit.old * 0.35)
    }

    func testCornersInTheShadowOfTheSunGetDark() throws {
        let hidden = try compare(sun: 4, sky: 0.5, behind: true)
        XCTAssertGreaterThan(hidden.new, hidden.old * 0.7)
    }

    func testWithoutLampsNothingChanges() throws {
        let sky = try compare(sun: 0, sky: 0.6)
        XCTAssertGreaterThan(sky.new, sky.old * 0.85)
    }

    func testGlowStaysBright() throws {
        let glow = try compare(sun: 0, sky: 0, glow: 0.4)
        XCTAssertLessThan(glow.new, 0.5)
    }
}
