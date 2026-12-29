import Metal
import PolyCore
import PolyEvaluation
import simd
import XCTest
@testable import PolyMetal

/// Shadows of bulbs, spots and area lights in the live view.
final class LampShadowTests: XCTestCase {
    /// A wall 2 m from a lamp in the middle, a small block halfway, and a camera beside the lamp that looks at the wall.
    private func packet(_ way: SIMD3<Double>, _ lamp: LightData, casts: Bool = true, block: Double = 0.3, lamps: Int = 1) throws -> RenderPacket {
        let way = simd_normalize(way), side = simd_normalize(simd_cross(way, abs(way.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)))
        var scene = DocumentSnapshot.makeDefault()
        let camera = try XCTUnwrap(scene.objectOrder.first { scene.objects[$0]?.kind.cameraData != nil })
        scene = try DocumentReducer.apply(command: .deleteObjects(objectIDs: scene.objectOrder.filter { $0 != camera }, keepChildren: false),
                                          to: scene, selection: SelectionState()).get().snapshot
        scene.objects[camera]?.transform = CameraMath.cameraWorldTransform(eye: way * 0.2 + side * 1.1, target: way * 2)
        scene.environment.ambientIntensity = 0
        let paint = MaterialResource(name: "Paint", baseColorFactor: [0.8, 0.8, 0.8, 1], roughnessFactor: 1, doubleSided: true)
        let wall = MeshHandle.cube(size: SIMD3(6, 6, 0.1)), cube = MeshHandle.cube(size: SIMD3(repeating: block))
        // Both look along -z, as a lamp does.
        let turned = CameraMath.cameraWorldTransform(eye: .zero, target: way).rotation
        func object(_ name: String, _ mesh: MeshHandle, _ at: SIMD3<Double>) -> DocumentCommand {
            .addObject(object: SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: at, rotation: turned),
                                           kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [paint.id]))), mesh: mesh)
        }
        var data = lamp
        data.castsShadows = casts
        var commands: [DocumentCommand] = [.createMaterial(material: paint), object("Wall", wall, way * 2.05), object("Block", cube, way)]
        for index in 0..<lamps {
            var one = data
            one.intensity = data.intensity / Double(index + 1)
            commands.append(.addObject(object: SceneObject(name: "Lamp \(index)", collectionID: scene.rootCollectionID, transform: Transform(translation: .zero, rotation: turned),
                                                           kind: .light(one)), mesh: nil))
        }
        scene = try DocumentReducer.apply(command: .batch(commands: commands, label: "Lamp"), to: scene, selection: SelectionState()).get().snapshot
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
    }

    private func device() throws -> any MTLDevice {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        return device
    }

    /// The average light around places on the wall.
    private func light(_ picture: [SIMD4<Float>], _ packet: RenderPacket, at points: [SIMD3<Double>], side: Int) -> [Double] {
        points.map { point in
            let clip = packet.activeCamera.viewProjMatrix * SIMD4(point, 1)
            let x = Int((clip.x / clip.w * 0.5 + 0.5) * Double(side)), y = Int((0.5 - clip.y / clip.w * 0.5) * Double(side))
            guard (1..<side - 1).contains(x), (1..<side - 1).contains(y) else { return .nan }
            var sum = 0.0
            for v in -1...1 { for u in -1...1 { sum += Double(picture[(y + v) * side + x + u].y) } }
            return sum / 9
        }
    }

    /// The part of the lamp that the live view sees from each place, compared with a lamp that throws no shadow.
    private func seen(_ way: SIMD3<Double>, _ lamp: LightData, across: [Double], traced: Bool = false) throws -> [Double] {
        let way = simd_normalize(way), up = abs(way.y) < 0.9 ? SIMD3<Double>(0, 1, 0) : SIMD3(1, 0, 0), side = 256
        let along = simd_normalize(simd_cross(simd_cross(way, up), way))
        let points = across.map { way * 2 + along * $0 }
        func values(_ casts: Bool) throws -> [Double] {
            let packet = try packet(way, lamp, casts: casts)
            guard traced else {
                return light(try OffscreenRenderer(device: device()).renderDiagnosticLinear(packet: packet, width: side, height: side, mode: .none), packet, at: points, side: side)
            }
            var picture = [SIMD4<Float>]()
            let settings = PathTracerSettings(samplesPerPixel: 256, maxBounces: 1, enableAOVExport: true)
            _ = try MetalPathTracer(device: device()).renderTiles(packet: packet, settings: settings, plan: PathTraceTilePlan(width: side, height: side, tileSize: side)) { picture = $0.beauty }
            return light(picture, packet, at: points, side: side)
        }
        return zip(try values(true), try values(false)).map { $0 / $1 }
    }

    /// The six sides of a bulb's cube, their edges and a corner all agree on where the block stands.
    func testABulbThrowsShadowsAllAround() throws {
        let bulb = LightData(kind: .point, intensity: 5)
        for way in [SIMD3<Double>(1, 0, 0), [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1], [1, 0, 1], [-1, 1, 0], [0, -1, -1], [1, 1, 1], [-1, -1, 1]] {
            // The block hides 0.15 m of the lamp's view at 0.85 m, which is 0.353 m on the wall.
            let light = try seen(way, bulb, across: [0, 0.25, -0.25, 0.45, -0.45, 0.8])
            for value in light[..<3] { XCTAssertLessThan(value, 0.03, "behind the block, \(way)") }
            for value in light[3...] { XCTAssertGreaterThan(value, 0.97, "beside the block, \(way)") }
        }
    }

    func testEveryLampSoftensItsEdgeAsInRealistic() throws {
        let across = [0, 0.15, 0.25, 0.35, 0.45, 0.6, 0.9]
        var ball = LightData(kind: .point, intensity: 5)
        ball.shaping.sourceRadius = 0.12
        for (name, lamp) in [("bulb", ball), ("spot", LightData(kind: .spot(innerConeDegrees: 60, outerConeDegrees: 80), intensity: 20)),
                             ("wide spot", LightData(kind: .spot(innerConeDegrees: 120, outerConeDegrees: 150), intensity: 20)),
                             ("small area", LightData(kind: .area(width: 0.2, height: 0.2), intensity: 60)),
                             ("large area", LightData(kind: .area(width: 0.5, height: 0.5), intensity: 20))] {
            let live = try seen([1, -0.3, 0.4], lamp, across: across), real = try seen([1, -0.3, 0.4], lamp, across: across, traced: true)
            print(name, "live", live.map { ($0 * 100).rounded() / 100 }, "Realistic", real.map { ($0 * 100).rounded() / 100 })
            for index in across.indices { XCTAssertEqual(live[index], real[index], accuracy: 0.17, "\(name), \(across[index]) m aside") }
        }
    }

    func testOnlyTheStrongestLampsGetAShadowAndKeepIt() throws {
        let bulb = LightData(kind: .point, intensity: 5)
        XCTAssertNil(LampShadowPlan(try packet([0, 0, -1], bulb, casts: false), forRender: true))
        let packet = try packet([0, 0, -1], bulb, lamps: 7), plan = try XCTUnwrap(LampShadowPlan(packet, forRender: true))
        XCTAssertEqual(plan.lamps.map(\.light), [0, 1, 2, 3])
        // A lamp that has a shadow keeps it until another is clearly stronger: the fifth has 80 percent of the fourth.
        let fifth = packet.lights[4].objectID
        XCTAssertEqual(Set(try XCTUnwrap(LampShadowPlan(packet, forRender: true, kept: [fifth])).lamps.map(\.light)), [0, 1, 2, 4])
        XCTAssertLessThanOrEqual(plan.count * plan.size * plan.size * 4, 60_000_000)
    }

    /// Shadows of lamps go first when a view is slow, the picture stays as sharp as it was, and they return only when there is time.
    func testLampShadowsGiveWayBeforeThePictureGetsSmaller() {
        func run(_ base: Double, _ each: Double, frames: Int, _ brake: inout LampShadowBrake, _ motion: inout MotionDetail) -> [Int] {
            (0..<frames).map { _ in
                let used = min(brake.allowed, 4), time = base * motion.scale * motion.scale + each * Double(used)
                if !brake.record(milliseconds: time, .init(allowed: brake.allowed, used: used, isSettled: true), inFull: motion.step == 0) {
                    motion.record(milliseconds: time, step: motion.step)
                }
                return brake.allowed
            }
        }
        var brake = LampShadowBrake(), motion = MotionDetail()
        XCTAssertEqual(Set(run(6, 1, frames: 40, &brake, &motion)), [4], "A view that keeps up has them all")
        let steps = run(10, 1.5, frames: 60, &brake, &motion)
        XCTAssertEqual(motion.step, 0, "Fewer shadows were enough")
        XCTAssertEqual(Set(steps.suffix(40)), [2], "It must not go back and forth: \(steps)")
        XCTAssertEqual(run(4, 1.5, frames: 40, &brake, &motion).last, 4, "They return when the scene gets lighter")
        XCTAssertEqual(run(40, 1, frames: 40, &brake, &motion).last, 0)
        XCTAssertLessThan(motion.scale, 1, "Only without any does the picture get smaller")
        // A frame drawn before the change says nothing.
        var other = LampShadowBrake()
        for _ in 0..<2 { XCTAssertTrue(other.record(milliseconds: 20, .init(allowed: 4, used: 4, isSettled: true), inFull: true)) }
        XCTAssertEqual(other.allowed, 2)
        for _ in 0..<5 { XCTAssertTrue(other.record(milliseconds: 20, .init(allowed: 4, used: 4, isSettled: true), inFull: true)) }
        XCTAssertEqual(other.allowed, 2)
        // A single lamp goes at once instead of through steps that save nothing.
        var one = LampShadowBrake()
        for _ in 0..<2 { _ = one.record(milliseconds: 20, .init(allowed: 4, used: 1, isSettled: true), inFull: true) }
        XCTAssertEqual(one.allowed, 0)
    }

    func testLampBindingsCoexistWithWetMirrorsAndSoftEdges() throws {
        let gpu = try device()
        let library = try gpu.makeLibrary(source: ShaderSources.macPolyShadersMSL, options: nil)
        let cache = PointColorPipelines(library: library)
        let plain = try cache.mirrorPipelines(stage: false, colors: true, soft: true, rippled: true, wet: true)
        let lit = try cache.mirrorPipelines(stage: false, colors: true, soft: true, rippled: true, wet: true, softSun: true, lamps: true)
        XCTAssertFalse(plain.opaque === lit.opaque)
        let fragment = lit.opaque.label
        XCTAssertNotNil(fragment)
    }

    func testMissingSpecializationFailsWithoutCachingAnIncompleteVariant() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let source = "#include <metal_stdlib>\nusing namespace metal; kernel void unrelated() {}"
        let cache = PointColorPipelines(library: try device.makeLibrary(source: source, options: nil))
        for _ in 0..<2 {
            XCTAssertThrowsError(try cache.pipelines(stage: false, colors: false, lamps: true))
            XCTAssertThrowsError(try cache.mirrorPipelines(stage: false, colors: false, lamps: true))
        }
    }

    func testTheSameLayoutAsTheShaders() {
        XCTAssertEqual(MemoryLayout<LampShadowPlace>.stride, 96)
        XCTAssertEqual(MemoryLayout<LampShadowUniforms>.stride, 16 + 4 * 96)
    }
}
