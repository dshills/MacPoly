import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest

/// Drawn materials take one main light and a little from every other lamp. A lamp with a size or a group elsewhere in the scene
/// changes how the path tracer lists the lights, and a drawn surface must still find all of its lamps.
final class DrawnLightTests: XCTestCase {
    private struct Lamp {
        var name: String, place: SIMD3<Double>, color: SIMD3<Double>
    }

    private let lamps = [Lamp(name: "Key", place: [-2, 3, 3], color: [1, 0.9, 0.8]), Lamp(name: "Red", place: [2.2, 0.4, 1], color: [1, 0.1, 0.1]),
                         Lamp(name: "Blue", place: [-2, -0.6, 1], color: [0.1, 0.2, 1])]

    /// A drawn ball alone in the picture, lit by the lamps, each changed by `shape`.
    private func picture(_ names: [String] = ["Key", "Red", "Blue"], _ shape: (String, ObjectID) -> LightShaping = { _, _ in LightShaping() }) throws -> [UInt8] {
        guard MetalPathTracer.isSupported() else { throw XCTSkip("Hardware ray tracing is unavailable.") }
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, ball = MeshHandle.uvSphere(radius: 1, segments: 48, rings: 24)
        var drawn = MaterialResource(name: "Drawn", baseColorFactor: [0.7, 0.6, 0.6, 1])
        drawn.anime = AnimeLook(.cloth)
        scene.meshes[ball.meshID] = ball
        scene.materials[drawn.id] = drawn
        let shown = SceneObject(name: "Ball", collectionID: root, kind: .mesh(.init(meshID: ball.meshID, materialSlots: [drawn.id])))
        let camera = SceneObject(name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: [0, 0.5, 4], target: .zero), kind: .camera(.init()))
        var objects = [shown, camera]
        for lamp in lamps where names.contains(lamp.name) {
            var light = LightData(kind: .point, color: lamp.color, intensity: lamp.name == "Key" ? 60 : 12)
            light.shaping = shape(lamp.name, shown.id)
            objects.append(SceneObject(name: lamp.name, collectionID: root, transform: Transform(translation: lamp.place), kind: .light(light)))
        }
        for object in objects { scene.objects[object.id] = object }
        scene.objectOrder = objects.map(\.id)
        scene.collections[root]?.objectIDs = scene.objectOrder
        scene.renderSettings.activeCameraID = camera.id
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
        let png = try MetalPathTracer().renderFrame(packet: packet, width: 64, height: 64, settings: PathTracerSettings(samplesPerPixel: 4, maxBounces: 1, enableDenoiser: false)).pngData
        return try XCTUnwrap(ColorService.decodeRGBA8(data: png, isSRGB: true)).bytes
    }

    func testALampWithASizeLeavesTheOtherLampsOnDrawnSurfaces() throws {
        let plain = try picture()
        XCTAssertNotEqual(plain, try picture(["Key"]), "Red and Blue have to show on the ball.")
        for name in ["Key", "Red", "Blue"] {
            XCTAssertEqual(try picture { lamp, _ in LightShaping(sourceRadius: lamp == name ? 0.2 : 0) }, plain, "\(name) has a size")
        }
    }

    func testALampThatDoesNotReachADrawnSurfaceLeavesItAlone() throws {
        let without = try picture(["Key", "Blue"])
        for size in [0, 0.2] {
            XCTAssertEqual(try picture { lamp, ball in LightShaping(sourceRadius: lamp == "Key" ? size : 0, reach: lamp == "Red" ? .except([ball]) : .everything) }, without, "Key of \(size) m")
        }
    }
}
