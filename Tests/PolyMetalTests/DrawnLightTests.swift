import Metal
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

    /// A thing drawn as leather between the sun and a lamp behind it, seen from a little above.
    private func behind(_ mesh: MeshHandle, rim: Double, width: Double = 0.8, final: Bool) throws -> [UInt8] {
        guard let device = MTLCreateSystemDefaultDevice(), !final || MetalPathTracer.isSupported() else { throw XCTSkip("No such view on this Mac") }
        var scene = DocumentSnapshot.makeEmpty(), leather = MaterialResource(name: "Leather", baseColorFactor: [0.2, 0.1, 0.05, 1])
        var look = AnimeLook(.leather)
        (look.rim, look.rimWidth, look.line) = (rim, width, 0)
        leather.anime = look
        scene.meshes[mesh.meshID] = mesh
        scene.materials[leather.id] = leather
        let root = scene.rootCollectionID
        let thing = SceneObject(name: "Thing", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [leather.id])))
        let camera = SceneObject(name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: [1, 1.4, 3.6], target: .zero), kind: .camera(.init()))
        let sun = SceneObject(name: "Sun", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: [-3, 3, 2], target: .zero), kind: .light(LightData(kind: .directional, intensity: 3)))
        let lamp = SceneObject(name: "Lamp", collectionID: root, transform: Transform(translation: [1.6, 1.9, -2.2]), kind: .light(LightData(kind: .point, color: [1, 0.6, 0.2], intensity: 30)))
        for object in [thing, camera, sun, lamp] { scene.objects[object.id] = object }
        scene.objectOrder = [thing, camera, sun, lamp].map(\.id)
        scene.collections[root]?.objectIDs = scene.objectOrder
        scene.renderSettings.activeCameraID = camera.id
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
        guard final else { return try OffscreenRenderer(device: device).renderRGBA8SRGB(packet: packet, width: 96, height: 96, samplesPerPixel: 4, shadingMode: .sceneLit) }
        return try MetalPathTracer(device: device).renderFrame(packet: packet, width: 96, height: 96, settings: PathTracerSettings(samplesPerPixel: 4, maxBounces: 1, enableDenoiser: false)).rgba8SRGBBytes
    }

    func testALampBehindEdgesRoundThingsAndLeavesFlatFacesAlone() throws {
        for final in [false, true] {
            let ball = MeshHandle.uvSphere(radius: 0.8, segments: 48, rings: 24), box = MeshHandle.cube(size: .one)
            let gem = try faceted(.uvSphere(radius: 0.8, segments: 10, rings: 6))
            func gap(_ mesh: MeshHandle) throws -> Int { zip(try behind(mesh, rim: 0, final: final), try behind(mesh, rim: 1, final: final)).count { abs(Int($0) - Int($1)) > 2 } }
            XCTAssertGreaterThan(try gap(ball), 500, final ? "final picture" : "working view")
            XCTAssertGreaterThan(try gap(gem), 300, final ? "final picture" : "working view")
            XCTAssertEqual(try gap(box), 0, final ? "final picture" : "working view")
        }
    }

    /// The bright edge draws lines on pleats and does not fill their sides.
    func testPleatsKeepTheirColorBetweenTheirBrightEdges() throws {
        let across = 160, side = 1.4
        var points = [SIMD3<Double>](), corners = [UInt32]()
        for i in 0...across {
            let x = side * (Double(i) / Double(across) - 0.5), z = 0.076 * sin(x * 2 * .pi / 0.16)   // As steep as 72 degrees
            points += [[x, -side / 2, z], [x, side / 2, z]]
        }
        for i in 0..<UInt32(across) { corners += [2 * i, 2 * i + 2, 2 * i + 3, 2 * i + 1] }
        let sheet = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: across), faceVertexIndices: corners).get().mesh
        let pleats = try sheet.setFaceAttributes(faceIDs: sheet.faces.map(\.id), smooth: true).get().mesh
        XCTAssertEqual([AnimeLook(.cloth).rimWidth, AnimeLook(.leather).rimWidth], [0.25, 0.25])
        for final in [false, true] {
            let plain = try behind(pleats, rim: 0, final: final)
            func lit(_ width: Double) throws -> Int {
                let shown = try behind(pleats, rim: 0.8, width: width, final: final)
                return stride(from: 0, to: shown.count, by: 4).count { i in (0..<3).contains { abs(Int(shown[i + $0]) - Int(plain[i + $0])) > 12 } }
            }
            let narrow = try lit(0.25), wide = try lit(0.8)
            print("DRAWN PLEATS \(final ? "final picture" : "working view"): \(narrow) bright places at the start, \(wide) with a wide rim")
            XCTAssertGreaterThan(narrow, 20)
            XCTAssertLessThan(Double(narrow), Double(wide) * 0.75)
            XCTAssertLessThan(narrow, 900, "Less than 40 percent of the sheet")
        }
    }

    private func faceted(_ mesh: MeshHandle) throws -> MeshHandle { try mesh.setFaceAttributes(faceIDs: mesh.faces.map(\.id), smooth: false).get().mesh }

    func testLowPolyFormsAreRoundAndCratesAreNot() throws {
        /// The roundness at the corners of the facets that look up, or to the side.
        func bends(_ mesh: MeshHandle, up: Bool) throws -> [Float] {
            let shown = try faceted(mesh).triangulateDisplay().get()
            return withExtendedLifetime(shown) {
                let corners = shown.displayMesh.vertices, bends = DrawnFacets.bends(corners, shown.displayMesh.indices, reach: 0.5) ?? Array(repeating: .zero, count: corners.count)
                return corners.indices.filter { (corners[$0].normal.y > 0.99) == up }.map { bends[$0].x }
            }
        }
        for (segments, rings) in [(8, 5), (16, 8), (48, 24)] as [(UInt32, UInt32)] {
            XCTAssertGreaterThan(try XCTUnwrap(bends(.uvSphere(radius: 0.5, segments: segments, rings: rings), up: false).min()), 0.9, "ball of \(segments)")
        }
        XCTAssertEqual(try bends(.cube(size: .one), up: true).max(), 0)
        // A crate with a bevel of 4 cm all around its top.
        let o = 0.5, i = 0.46, p: [SIMD3<Double>] = [[-o, 0, -o], [-o, 0, o], [o, 0, o], [o, 0, -o], [-o, i, -o], [-o, i, o], [o, i, o], [o, i, -o], [-i, o, -i], [-i, o, i], [i, o, i], [i, o, -i]]
        let sides: [UInt32] = (UInt32(0)..<4).flatMap { k -> [UInt32] in let n = (k + 1) % 4; return [k, n, n + 4, k + 4, k + 4, n + 4, n + 8, k + 8] }
        let crate = try MeshHandle.buildFromRaw(positions: p, faceCornerCounts: Array(repeating: 4, count: 10), faceVertexIndices: sides + [8, 9, 10, 11, 3, 2, 1, 0]).get().mesh
        XCTAssertEqual(try bends(crate, up: true).max(), 0, "The top stays flat")
        XCTAssertEqual(try bends(crate, up: false).max(), 1, "Its bevel is round")
    }

    /// Twenty faceted figures of about 5,000 triangles, each in a pose of its own. Only the first pose of the first one is measured.
    func testAFigureThatMovesIsMeasuredOnce() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let hero = try faceted(.uvSphere(radius: 0.8, segments: 72, rings: 36)), cache = try GPUResourceCache(device: device), clock = ContinuousClock()
        let moved = try XCTUnwrap(hero.vertices.first?.id)
        func posed(_ weight: Double) throws -> EvaluatedRenderMesh {
            var scene = DocumentSnapshot.makeEmpty(), data = MeshObjectData(meshID: hero.meshID)
            data.shapeKeys = [ShapeKey(name: "Nod", weight: weight, vertexDeltas: [moved: SIMD3(0.05, 0, 0)])]
            scene.meshes[hero.meshID] = hero
            let object = SceneObject(name: "Hero", collectionID: scene.rootCollectionID, kind: .mesh(data))
            scene.objects[object.id] = object
            scene.objectOrder = [object.id]
            scene.collections[scene.rootCollectionID]?.objectIDs = [object.id]
            return try XCTUnwrap(SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1).meshes.values.first)
        }
        let poses = try (1...20).map { try posed(Double($0) / 20) }
        XCTAssertEqual(Set(poses.map(\.renderCacheKey)).count, 20)
        XCTAssertTrue(poses.allSatisfy { $0.rest === hero })
        var first: [SIMD2<Float>]?
        let once = clock.measure { first = cache.drawnFacets(poses[0]) }
        let later = clock.measure { for pose in poses.dropFirst() { XCTAssertEqual(cache.drawnFacets(pose)?.count, first?.count) } }
        print("DRAWN FACETS \(poses[0].triangleCount) triangles: first \(once), nineteen more poses \(later)")
        XCTAssertEqual(first?.count, poses[0].displayMesh.vertexCount)
        XCTAssertEqual(cache.measuredFacets, 1)
        XCTAssertLessThan(later, once)
    }

    func testWornTilesCountAsFlat() throws {
        // A tile whose border lies a little lower, as on an old floor.
        func tile(_ drop: Double) throws -> MeshHandle {
            let p: [SIMD3<Double>] = (0..<16).map { [Double($0 % 4) * 0.1, [5, 6, 9, 10].contains($0) ? 0 : -drop, Double($0 / 4) * 0.1] }
            let faces: [UInt32] = [0, 1, 2, 4, 5, 6, 8, 9, 10].flatMap { [$0, $0 + 4, $0 + 5, $0 + 1] }
            return try MeshHandle.buildFromRaw(positions: p, faceCornerCounts: Array(repeating: 4, count: 9), faceVertexIndices: faces).get().mesh
        }
        func isFlat(_ mesh: MeshHandle) throws -> Bool {
            let shown = try mesh.triangulateDisplay().get()
            return withExtendedLifetime(shown) { SurfaceMaps.isFlat(shown.displayMesh.vertices) }
        }
        XCTAssertTrue(try isFlat(tile(0.008)))
        XCTAssertFalse(try isFlat(tile(0.05)))
        XCTAssertFalse(try isFlat(.cube(size: .one)))
        XCTAssertFalse(try isFlat(.uvSphere(radius: 1, segments: 48, rings: 24)))
    }
}
