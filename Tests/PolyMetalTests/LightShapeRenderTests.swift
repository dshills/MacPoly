import Foundation
import Metal
import simd
import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMetal

/// Light size, outline, reach, patterns and long lists of lights in final pictures, on the graphics chip and on the processor.
final class LightShapeRenderTests: XCTestCase {
    private struct Lamp {
        var data: LightData
        var place: SIMD3<Double>
        var turn = Quatd(axis: [1, 0, 0], angleRadians: -.pi / 2) // Shines straight down
        var id = ObjectID()
    }

    private struct Picture {
        var beauty: [SIMD4<Float>]
        var position: [SIMD4<Float>]
        var mean: Double { beauty.reduce(0) { $0 + Double($1.y) } / Double(beauty.count) }
    }

    private let chalk = MaterialResource(name: "Chalk", baseColorFactor: [0.7, 0.7, 0.7, 1], roughnessFactor: 1)
    private let floorID = ObjectID(), roofID = ObjectID()

    private func chip() throws -> any MTLDevice {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        return device
    }

    /// A floor, seen from the right or closer from above, and if asked a roof 1 m above its left half.
    private func packet(_ lamps: [Lamp], roof: Bool = false, close: Bool = false, images: [PolyCore.ImageResource] = []) throws -> RenderPacket {
        var scene = DocumentSnapshot.makeDefault()
        for id in scene.objectOrder where scene.objects[id]?.kind.cameraData == nil { scene.objects[id]?.renderVisible = false }
        for id in scene.objectOrder where scene.objects[id]?.kind.cameraData != nil {
            scene.objects[id]?.transform = CameraMath.cameraWorldTransform(eye: close ? [0.6, 0.9, 0] : [3, 0.8, 0], target: .zero)
        }
        scene.environment.ambientIntensity = 0
        for image in images { scene.images[image.id] = image }
        let mesh = MeshHandle.plane(width: 8, depth: 8)
        func slab(_ id: ObjectID, _ name: String, _ place: SIMD3<Double>) -> SceneObject {
            SceneObject(id: id, name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place),
                        kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [chalk.id])))
        }
        var commands: [DocumentCommand] = [.createMaterial(material: chalk), .addObject(object: slab(floorID, "Floor", .zero), mesh: mesh)]
        if roof { commands.append(.addObject(object: slab(roofID, "Roof", [-4, 1, 0]), mesh: nil)) }
        commands += lamps.enumerated().map { i, lamp in
            .addObject(object: SceneObject(id: lamp.id, name: "Lamp \(i)", collectionID: scene.rootCollectionID,
                                           transform: Transform(translation: lamp.place, rotation: lamp.turn), kind: .light(lamp.data)), mesh: nil)
        }
        scene = try DocumentReducer.apply(command: .batch(commands: commands, label: "Lamps"), to: scene, selection: SelectionState()).get().snapshot
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
    }

    private func render(_ packet: RenderPacket, onChip: Bool, calibrated: Bool = false, samples: Int = 64, side: Int = 96) throws -> Picture {
        let settings = PathTracerSettings(samplesPerPixel: samples, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        let plan = PathTraceTilePlan(width: side, height: side, tileSize: side, transparentBackground: true, calibrated: calibrated)
        var result: Picture?
        func keep(_ tile: PathTraceTile) throws { result = Picture(beauty: tile.beauty, position: try XCTUnwrap(tile.passes["Position"])) }
        if onChip { _ = try MetalPathTracer(device: chip()).renderTiles(packet: packet, settings: settings, plan: plan, consume: keep) }
        else { _ = try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan, consume: keep) }
        return try XCTUnwrap(result)
    }

    /// The width of a soft shadow follows from the size of its light and the distances, and so does every step of its edge.
    func testSoftShadowsMatchTheirCalculatedWidth() throws {
        func disc(_ t: Double) -> Double { let t = min(1, max(-1, t)); return 0.5 + (t * (1 - t * t).squareRoot() + asin(t)) / .pi }
        func line(_ t: Double) -> Double { min(1, max(0, 0.5 + t / 2)) }
        // The roof ends 1 m above x = 0. Lamps hang 2 m above that edge.
        let cases: [(name: String, kind: LightKind, shaping: LightShaping, half: Double, curve: (Double) -> Double)] = [
            ("sun of 12 degrees", .directional, LightShaping(sunAngleDegrees: 12), tan(6 * .pi / 180), disc),
            ("bulb of 0.2 m", .point, LightShaping(sourceRadius: 0.2), 0.1, disc),
            ("spot of 0.2 m", .spot(innerConeDegrees: 50, outerConeDegrees: 60), LightShaping(sourceRadius: 0.2), 0.1, disc),
            ("round panel of 0.4 m", .area(width: 0.4, height: 0.4), LightShaping(outline: .ellipse), 0.1, disc),
            ("square panel of 0.4 m", .area(width: 0.4, height: 0.4), .standard, 0.1, line)
        ]
        for (onChip, calibrated) in [(true, false), (true, true), (false, false)] {
            for one in cases {
                let lamp = Lamp(data: LightData(kind: one.kind, intensity: 8, shaping: one.shaping), place: [0, 3, 0])
                let open = try render(packet([lamp], close: true), onChip: onChip, calibrated: calibrated)
                let shaded = try render(packet([lamp], roof: true, close: true), onChip: onChip, calibrated: calibrated)
                let name = "\(one.name), \(onChip ? "chip" : "processor"), \(calibrated ? "with" : "without") physical units"
                var sums = [Int: SIMD3<Double>]()
                for i in shaded.beauty.indices {
                    let at = shaded.position[i]
                    guard abs(at.y) < 0.01, abs(at.x) < 0.3, abs(at.z) < 0.4, shaded.beauty[i].w > 0.99, simd_distance(at, open.position[i]) < 0.01 else { continue }
                    let part = Double(at.x) / one.half
                    sums[Int((part * 4).rounded(.down)), default: .zero] += SIMD3(Double(shaded.beauty[i].y), Double(open.beauty[i].y), one.curve(part) * Double(open.beauty[i].y))
                }
                let steps = sums.filter { $0.value.y > 0 && abs($0.key) <= 6 }
                XCTAssertGreaterThan(steps.count, 8, name)
                for (step, sum) in steps {
                    XCTAssertEqual(sum.x / sum.y, sum.z / sum.y, accuracy: 0.05, "\(name), step \(step)")
                }
            }
        }
    }

    func testSmallPanelShadowOnCPU() throws { try checkSmallPanelShadow(onChip: false) }
    func testSmallPanelShadowOnMetal() throws { try checkSmallPanelShadow(onChip: true) }

    /// At half distance the shadow transition spans the panel's projected width.
    /// The legacy power floor must not widen the emitter, even after a quarter turn.
    private func checkSmallPanelShadow(onChip: Bool) throws {
        let side = 32, viewWidth = 0.00192
        var scene = DocumentSnapshot.makeEmpty()
        scene.environment.ambientIntensity = 0
        scene.calibratedLighting = false
        let view = CameraMath.cameraWorldTransform(eye: [0, 0.08, 0.06], target: .zero)
        let camera = SceneObject(name: "Camera", collectionID: scene.rootCollectionID, transform: view,
            kind: .camera(.init(projection: .orthographic(width: viewWidth), nearClip: 0.001, farClip: 1)))
        let plane = MeshHandle.plane(width: 0.08, depth: 0.04)
        func slab(_ name: String, _ place: SIMD3<Double>) -> SceneObject {
            SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place),
                        kind: .mesh(.init(meshID: plane.meshID, materialSlots: [chalk.id])))
        }
        let base: [DocumentCommand] = [.createMaterial(material: chalk), .addObject(object: slab("Floor", .zero), mesh: plane),
            .addObject(object: slab("Screen", [-0.04, 0.05, 0])), .addObject(object: camera), .setActiveCamera(camera.id)]
        func check(_ width: Double, rolled: Bool = false, surfaces: Bool = false, units: Bool = false) throws -> Double {
            scene.realisticSurfaces = surfaces
            let kind = LightKind.area(width: rolled ? 0.0016 : width, height: rolled ? width : 0.0016)
            let turn = Quatd(axis: [0, 1, 0], angleRadians: rolled ? .pi / 2 : 0) * Quatd(axis: [1, 0, 0], angleRadians: -.pi / 2)
            let lamp = SceneObject(name: "Panel", collectionID: scene.rootCollectionID,
                transform: Transform(translation: [0, 0.1, 0], rotation: turn), kind: .light(.init(kind: kind, intensity: units ? 0.05 : 10_000)))
            let doc = try DocumentReducer.apply(command: .batch(commands: base + [.addObject(object: lamp)], label: "Knife edge"),
                                                to: scene, selection: SelectionState()).get().snapshot
            let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, aspectRatio: 1)
            let frame = try render(packet, onChip: onChip, calibrated: units, samples: 64, side: side)
            var columns = [Double](repeating: 0, count: side)
            for (i, pixel) in frame.beauty.enumerated() { columns[i % side] += Double(pixel.y) / Double(side) }
            let open = columns[side - 1]
            XCTAssertGreaterThan(open, 0.01)
            for (i, value) in columns.enumerated() {
                let x = ((Double(i) + 0.5) / Double(side) - 0.5) * viewWidth
                let visible = min(1, max(0, 0.5 + x / width))
                XCTAssertEqual(value / open, visible, accuracy: 0.07, "Column \(i), width \(width), roll \(rolled), surfaces \(surfaces), units \(units)")
            }
            return open
        }
        let small = try check(0.0002)
        XCTAssertEqual(try check(0.0002, rolled: true), small, accuracy: small * 0.01)
        XCTAssertEqual(try check(0.001), small, accuracy: small * 0.01)
        XCTAssertEqual(try check(0.0016), small * 1.6, accuracy: small * 0.01)
        _ = try check(0.0002, surfaces: true)
        _ = try check(0.0002, units: true)
    }

    func testBallDistanceThroughTheRim() {
        let middle = simd_normalize(SIMD3<Float>(1, 2, 3))
        // Include the capped cone just outside the surface and origins on and inside it.
        let sizes: [(Float, Float)] = [(100, 0.001), (900, 0.001), (30, 0.001), (30, 0.005), (1, 0.001),
                                       (3, 0.2), (0.02, 0.019), (1, 0.99999), (1, 1), (1, 1.1), (1, 0)]
        for (distance, radius) in sizes {
            let d = Double(distance), r = Double(radius)
            let share = min(r * r / (d * d), 0.9999)
            let cap = share / (1 + sqrt(1 - share))
            for u: Float in [0, 0.73175806, 0.9999, Float(1).nextDown, 1] {
                let draw = SIMD2(u, 0.65014106)
                let aim = LightShapes.Shape.aim(middle, distance: distance, radius: radius, draw)
                // Double precision perpendicular distance from the center to the sampled ray.
                let low = Double(u) * cap
                let perpendicular = d * sqrt(low * (2 - low))
                let chord = sqrt(max(0, (r - perpendicular) * (r + perpendicular)))
                let expected = max(0, d * (1 - low) - chord)
                XCTAssertEqual(Double(aim.distance), expected, accuracy: 4 * Double(distance.ulp),
                               "distance \(d), radius \(r), draw \(u)")
                let fraction = min(radius * radius / (distance * distance), 0.9999)
                let cone = LightShapes.Shape.aim(middle, cap: fraction / (1 + sqrt(1 - fraction)), draw)
                XCTAssertEqual(aim.direction, cone.direction)
                XCTAssertEqual(aim.factor, cone.factor)
            }
        }
    }

    func testDistantBallShadowOnCPU() throws { try checkDistantBallShadow(onChip: false) }
    func testDistantBallShadowOnMetal() throws { try checkDistantBallShadow(onChip: true) }

    /// Each screen is below the entire emitting sphere and covers every ray from the floor to it.
    private func checkDistantBallShadow(onChip: Bool) throws {
        let lamp = SIMD3<Double>(26.72612381, 53.45224762, 80.17836761)
        let near = lamp - SIMD3<Double>(0, 0.02, 0)
        var scene = DocumentSnapshot.makeEmpty()
        scene.environment.ambientIntensity = 0
        let view = CameraMath.cameraWorldTransform(eye: [0.4, 1, 0], target: .zero)
        let camera = SceneObject(name: "Camera", collectionID: scene.rootCollectionID, transform: view,
                                 kind: .camera(CameraData(projection: .perspective(focalLengthMM: 50))))
        let floor = MeshHandle.plane(width: 8, depth: 8), screen = MeshHandle.plane(width: 12, depth: 12)
        func slab(_ mesh: MeshHandle, _ place: SIMD3<Double>, _ name: String) -> DocumentCommand {
            let data = MeshObjectData(meshID: mesh.meshID, materialSlots: [chalk.id])
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID,
                                     transform: Transform(translation: place), kind: .mesh(data))
            return .addObject(object: object, mesh: mesh)
        }
        let base: [DocumentCommand] = [.createMaterial(material: chalk), slab(floor, .zero, "Floor"),
                                       .addObject(object: camera), .setActiveCamera(camera.id)]
        func energy(_ blocker: SIMD3<Double>?, radius: Double = 0.001, intensity: Double = 400_000,
                    center: SIMD3<Double> = lamp, side: Int = 32) throws -> Double {
            let data = LightData(kind: .point, intensity: intensity, shaping: LightShaping(sourceRadius: radius))
            let light = SceneObject(name: "Lamp", collectionID: scene.rootCollectionID,
                                    transform: Transform(translation: center), kind: .light(data))
            var commands = base + [.addObject(object: light)]
            if let blocker { commands.append(slab(screen, blocker, "Screen")) }
            let doc = try DocumentReducer.apply(command: .batch(commands: commands, label: "Ball shadow"),
                                                to: scene, selection: SelectionState()).get().snapshot
            let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, aspectRatio: 1)
            let picture = try render(packet, onChip: onChip, calibrated: true, samples: 64, side: side)
            XCTAssertEqual(picture.beauty.count, side * side)
            XCTAssertEqual(picture.position.count, side * side)
            XCTAssertTrue(picture.beauty.allSatisfy { $0.w > 0.99 })
            XCTAssertTrue(picture.position.allSatisfy { abs($0.y) < 0.001 && abs($0.x) < 1 && abs($0.z) < 1 })
            return picture.mean
        }
        let open = try energy(nil)
        XCTAssertGreaterThan(open, 0.01)
        XCTAssertEqual(try energy(nil, intensity: 0), 0, accuracy: 1e-6)
        XCTAssertEqual(try energy(lamp * 0.5), 0, accuracy: open * 1e-4)
        XCTAssertEqual(try energy(near), 0, accuracy: open * 1e-4)
        XCTAssertEqual(try energy(near, radius: 0), 0, accuracy: open * 1e-4)
        XCTAssertEqual(try energy(nil, radius: 0), open, accuracy: open * 0.01)

        // At 30 m the larger sphere clears the screen by just 3 mm.
        let studio = simd_normalize(SIMD3<Double>(1, 2, 3)) * 30
        let screenBelow = studio - SIMD3<Double>(0, 0.008, 0)
        for radius in [0.001, 0.005] {
            let lit = try energy(nil, radius: radius, intensity: 36_000, center: studio, side: 24)
            let blocked = try energy(screenBelow, radius: radius, intensity: 36_000, center: studio, side: 24)
            XCTAssertGreaterThan(lit, 0.01)
            XCTAssertEqual(blocked, 0, accuracy: lit * 1e-4, "30 m lamp, radius \(radius) m, 8 mm gap")
        }
    }

    func testShiftedBallMissStopsAtProjectedSample() throws {
        let light = EvaluatedLight(objectID: ObjectID(), name: "Ball", kind: .point, worldPosition: [0, 0, 1],
                                   cameraRelativePosition: [0, 0, 1], worldDirection: [0, 0, -1], linearColor: .one,
                                   intensity: 40, range: nil, innerCosine: 1, outerCosine: 0, castsShadows: true,
                                   viewportVisible: true, renderVisible: true, shaping: .init(sourceRadius: 0.02))
        let sample = try XCTUnwrap(LampSample(light, at: .zero, draw: [0.9999, 0], calibrated: true,
                                              shape: .init(size: 0.02)))
        // A 50 µm normal offset moves this grazing ray clear of the sphere.
        let origin = SIMD3<Float>(0.00003, 0, 0.00004)
        let center = SIMD3<Float>(light.worldPosition)
        let ray = sample.direction
        XCTAssertLessThan(simd_length(simd_cross(center, ray)), 0.02)
        XCTAssertGreaterThan(simd_length(simd_cross(center - origin, ray)), 0.02)
        let endpoint = ray * sample.distance
        let projected = simd_dot(endpoint - origin, ray) / simd_length_squared(ray)
        let reach = sample.shadowDistance(light, at: .zero, from: origin)
        XCTAssertEqual(reach, projected, accuracy: 2e-7)
        XCTAssertLessThan(reach, sample.distance)
    }

    func testShiftedBallShadowOnCPU() throws { try checkShiftedBallShadow(onChip: false) }
    func testShiftedBallShadowOnMetal() throws { try checkShiftedBallShadow(onChip: true) }

    /// One grazing draw per sampler. The screen is outside the lamp and precedes the biased entry
    /// from the shifted origin by 356 µm on CPU and an estimated 142 µm on Metal.
    private func checkShiftedBallShadow(onChip: Bool) throws {
        typealias Point = SIMD3<Double>
        let hit = onChip ? Point(-0.03735048, 0.01435256, -2) : Point(-0.03263670, -0.01458118, -2)
        let screen = onChip ? Point(0.9944845, -0.0146423, -1.7375089) : Point(0.9935472, 0.0035974, -1.7313869)
        let along = simd_normalize(screen - (hit + Point(0, 0, 0.00005)))
        let plan = PathTraceTilePlan(width: 1, height: 1, tileSize: 16, sampleStart: onChip ? 25 : 465, calibrated: true)
        let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        let tracer = onChip ? try MetalPathTracer(device: chip()) : nil
        var scene = DocumentSnapshot.makeEmpty()
        scene.environment = EnvironmentSettings(backgroundColor: .zero, ambientIntensity: 0)
        let root = scene.rootCollectionID
        let camera = SceneObject(name: "Camera", collectionID: root,
                                 kind: .camera(.init(projection: .orthographic(width: 0.0625), nearClip: 0.125, farClip: 100)))
        let lamp = SceneObject(name: "Lamp", collectionID: root, transform: Transform(translation: [1, 0, -1.75]),
                               kind: .light(.init(kind: .point, intensity: 40, shaping: .init(sourceRadius: 0.02))))
        func triangle(_ points: [Point]) throws -> MeshHandle {
            try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [3], faceVertexIndices: [0, 1, 2]).get().mesh
        }
        let receiver = try triangle([[-1, -1, -2], [1, -1, -2], [0, 1, -2]])
        let blocker = try triangle([Point(0, -12, -8), Point(0, 0, 16), Point(0, 12, -8)].map { $0 * 1e-6 })
        func mesh(_ id: ObjectID, _ name: String, _ mesh: MeshHandle, _ place: Point) -> DocumentCommand {
            let data = MeshObjectData(meshID: mesh.meshID, materialSlots: [chalk.id])
            return .addObject(object: SceneObject(id: id, name: name, collectionID: root,
                              transform: Transform(translation: place), kind: .mesh(data)), mesh: mesh)
        }
        func pixel(_ label: String, _ travel: Double?, blocked: Bool) throws -> Float {
            var commands: [DocumentCommand] = [.createMaterial(material: chalk), mesh(floorID, "Receiver", receiver, .zero),
                                               .addObject(object: camera), .setActiveCamera(camera.id), .addObject(object: lamp)]
            if let travel { commands.append(mesh(roofID, "Screen", blocker, screen + along * travel)) }
            let doc = try DocumentReducer.apply(command: .batch(commands: commands, label: label),
                                                to: scene, selection: SelectionState()).get().snapshot
            let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, aspectRatio: 1)
            XCTAssertEqual(packet.instances.contains { $0.objectID == roofID && $0.renderVisible }, travel != nil, label)
            var output: PathTraceTile?
            if let tracer { _ = try tracer.renderTiles(packet: packet, settings: settings, plan: plan) { output = $0 } }
            else { _ = try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan) { output = $0 } }
            let tile = try XCTUnwrap(output)
            let pick = try XCTUnwrap(tile.passes["ObjectID"]?.first).x.bitPattern
            XCTAssertEqual(packet.pickIDToObjectID[pick], floorID, label)
            let p = try XCTUnwrap(tile.passes["Position"]?.first)
            XCTAssertLessThan(simd_distance(Point(Double(p.x), Double(p.y), Double(p.z)), hit), 2e-6, label)
            let direct = try XCTUnwrap(tile.passes["Direct"]?.first).y
            let shadow = try XCTUnwrap(tile.passes["Shadow"]?.first).y
            XCTAssertEqual(try XCTUnwrap(tile.beauty.first).y, direct, accuracy: 1e-5, label)
            if blocked {
                XCTAssertGreaterThan(shadow, 0.01, label)
                XCTAssertEqual(direct, 0, accuracy: 1e-6, label)
            } else {
                XCTAssertEqual(shadow, 0, accuracy: 1e-6, label)
            }
            return direct
        }
        let open = try pixel("Open", nil, blocked: false)
        XCTAssertGreaterThan(open, 0.01)
        _ = try pixel("Near", -0.06, blocked: true)
        XCTAssertEqual(try pixel("Behind", 0.06, blocked: false), open, accuracy: 1e-5)
        _ = try pixel("Grazing", 0, blocked: true)
    }

    /// Making a light softer keeps its brightness.
    func testSizeKeepsTheBrightness() throws {
        for (kind, shaping) in [(LightKind.directional, LightShaping(sunAngleDegrees: 20)), (.point, LightShaping(sourceRadius: 0.4)),
                                (.spot(innerConeDegrees: 30, outerConeDegrees: 40), LightShaping(sourceRadius: 0.4))] {
            let hard = Lamp(data: LightData(kind: kind, intensity: 5), place: [0, 3, 0]), soft = Lamp(data: LightData(kind: kind, intensity: 5, shaping: shaping), place: [0, 3, 0])
            for onChip in [true, false] {
                let before = try render(packet([hard]), onChip: onChip).mean, after = try render(packet([soft]), onChip: onChip).mean
                XCTAssertGreaterThan(before, 0.001)
                XCTAssertEqual(after / before, 1, accuracy: 0.015, "\(kind) \(onChip)")
            }
        }
    }

    /// A light with a reach falls on the chosen objects only, with and without a size.
    func testReach() throws {
        for size in [0, 0.1] {
            for onChip in [true, false] {
                func mean(_ reach: LightReach) throws -> Double {
                    let lamp = Lamp(data: LightData(kind: .point, intensity: 8, shaping: LightShaping(sourceRadius: size, reach: reach)), place: [1.5, 2, 0])
                    return try render(packet([lamp], roof: true), onChip: onChip, samples: 16, side: 48).mean
                }
                let all = try mean(.everything)
                XCTAssertGreaterThan(all, 0.001)
                XCTAssertEqual(try mean(.only([])), 0)
                XCTAssertEqual(try mean(.except([floorID, roofID])), 0)
                XCTAssertEqual(try mean(.only([floorID, roofID])), all, accuracy: all * 0.001)
                let parts = try mean(.only([floorID])) + mean(.except([floorID]))
                XCTAssertEqual(parts, all, accuracy: all * 0.02)
            }
        }
    }

    /// The chip chooses a few of 200 lights for each point and still finds the light of them all. The processor adds up every one.
    func testTwoHundredLights() throws {
        var number = 7.0
        func next() -> Double { number = (number * 16807).truncatingRemainder(dividingBy: 2_147_483_647); return number / 2_147_483_647 }
        let hidden = 40 // Lights past the first 16 that light nothing.
        let lamps = (0..<200).map { i in
            Lamp(data: LightData(kind: i % 3 == 0 ? .spot(innerConeDegrees: 25, outerConeDegrees: 45) : .point, color: [next(), next(), next()], intensity: 0.02 + 0.2 * next() * next(),
                                 shaping: LightShaping(sourceRadius: 0.02, reach: (20..<20 + hidden).contains(i) ? .only([]) : .everything)),
                 place: [next() * 4 - 2, 0.3 + next(), next() * 4 - 2])
        }
        let scene = try packet(lamps, roof: true, close: true)
        let processor = try render(scene, onChip: false, samples: 16, side: 64), chip = try render(scene, onChip: true, samples: 256, side: 64)
        XCTAssertEqual(chip.mean / processor.mean, 1, accuracy: 0.02)
        // Every part of the picture, 16 by 16 pixels.
        for part in 0..<16 {
            var sums = SIMD2<Double>.zero
            for y in 0..<16 { for x in 0..<16 {
                let i = (part / 4 * 16 + y) * 64 + part % 4 * 16 + x
                sums += SIMD2(Double(chip.beauty[i].y), Double(processor.beauty[i].y))
            } }
            if sums.y > processor.mean * 256 * 0.1 { XCTAssertEqual(sums.x / sums.y, 1, accuracy: 0.06, "part \(part)") }
        }
        let few = try render(packet(Array(lamps.prefix(16)), roof: true, close: true), onChip: true, samples: 64, side: 64)
        XCTAssertLessThan(few.mean, chip.mean * 0.5)
    }

    /// A point lamp with no rotation measures from -Y, around +X towards -Z.
    /// Use exact directions here because camera jitter would usually miss the poles.
    private func checkProfilePoles(_ sample: (LightShapes, [SIMD3<Float>], SIMD3<Float>) throws -> [SIMD3<Float>]) throws {
        let wash = try XCTUnwrap(LightProfile.builtIn.first { $0.name == "Wall Washer" })
        let radial = try XCTUnwrap(LightProfile.builtIn.first { $0.name == "Up and Down" })
        let constant = try LightProfile(name: "Constant", columns: LightProfile.fullColumns,
                                        levels: Array(repeating: 32768, count: LightProfile.rows * LightProfile.fullColumns))
        let prior = SIMD3<Float>(0.125, 0.25, 0.375)
        let tiny: Float = 1e-12
        let sides: [(x: Float, z: Float, degrees: Double)] = [
            (0, 0, 0), (-0.0, 0, 0), (0, -0.0, 0), (-0.0, -0.0, 0),
            (tiny, 0, 0), (-tiny, 0, 180), (0, -tiny, 90), (0, tiny, 270), (tiny, -tiny, 45)
        ]
        let rays = [-1, 1].flatMap { y in sides.map { (SIMD3($0.x, Float(y), $0.z), $0.degrees) } }
        for profile in [wash, constant, radial] {
            let data = LightData(kind: .point, intensity: 1, shaping: LightShaping(pattern: .profile(profile)))
            let scene = try packet([Lamp(data: data, place: [0, 3, 0], turn: Quatd(axis: [1, 0, 0], angleRadians: 0))])
            let shapes = LightShapes(LightShapes.used(in: scene, forRender: true), images: scene.images)
            XCTAssertEqual(shapes.shapes.count, 1)
            let values = try sample(shapes, rays.map { $0.0 }, prior)
            XCTAssertEqual(values.count, rays.count)
            for ((ray, degrees), value) in zip(rays, values) {
                let level = profile.strength(ahead: ray.y < 0 ? 0 : 180, around: degrees)
                let expected = prior + SIMD3<Float>(repeating: Float(level / 9))
                XCTAssertLessThan(simd_distance(value, expected), 2e-6, "\(profile.name), \(ray)")
            }
        }
    }

    func testProfilePolesOnCPU() throws {
        try checkProfilePoles { shapes, rays, prior in
            let shape = try XCTUnwrap(shapes.shapes.first)
            return rays.map { prior + shape.color(away: $0) / 9 }
        }
    }

    func testProfilePolesOnMetal() throws {
        let device = try chip(), options = MTLCompileOptions()
        options.languageVersion = .version3_1
        options.mathMode = .safe
        let library = try device.makeLibrary(source: PathTracerShaderSources.pathTracerMSL + """

        kernel void profilePoles(uint i [[thread_position_in_grid]], device const uint* extra [[buffer(0)]],
                                 constant float3* rays [[buffer(1)]], constant float3& prior [[buffer(2)]],
                                 device float3* result [[buffer(3)]]) {
            float3 pattern = ptLightPattern(extra, ptLightShape(extra, 0u), 1u, rays[i], float2(0.0f));
            float3 radiance = prior + pattern / 9.0f;
            result[i] = all(isfinite(radiance)) ? radiance : float3(0.0f);
        }
        """, options: options)
        let pipeline = try device.makeComputePipelineState(function: XCTUnwrap(library.makeFunction(name: "profilePoles")))
        let queue = try XCTUnwrap(device.makeCommandQueue())
        try checkProfilePoles { shapes, rays, prior in
            let words = try XCTUnwrap(shapes.packed(for: [], transport: TransportOptions()).words)
            let extra = try XCTUnwrap(device.makeBuffer(bytes: words, length: words.count * MemoryLayout<UInt32>.stride))
            let bytes = rays.count * MemoryLayout<SIMD3<Float>>.stride
            let result = try XCTUnwrap(device.makeBuffer(length: bytes, options: .storageModeShared))
            let command = try XCTUnwrap(queue.makeCommandBuffer()), encoder = try XCTUnwrap(command.makeComputeCommandEncoder())
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(extra, offset: 0, index: 0)
            encoder.setBytes(rays, length: bytes, index: 1)
            var prior = prior
            encoder.setBytes(&prior, length: MemoryLayout<SIMD3<Float>>.stride, index: 2)
            encoder.setBuffer(result, offset: 0, index: 3)
            encoder.dispatchThreads(MTLSize(width: rays.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
            encoder.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            XCTAssertEqual(command.status, .completed)
            let values = result.contents().bindMemory(to: SIMD3<Float>.self, capacity: rays.count)
            return Array(UnsafeBufferPointer(start: values, count: rays.count))
        }
    }

    func testProfileAxisPixelOnCPU() throws { try checkProfileAxisPixel(onChip: false) }
    func testProfileAxisPixelOnMetal() throws { try checkProfileAxisPixel(onChip: true) }

    /// A nonfinite profile can erase just one pixel when the tracer cleans up the final radiance.
    private func checkProfileAxisPixel(onChip: Bool) throws {
        let side = 32, center = 16 * side + 16
        let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        let plan = PathTraceTilePlan(width: side, height: side, tileSize: side, transparentBackground: true, calibrated: true)
        let tracer = onChip ? try MetalPathTracer(device: chip()) : nil
        typealias Pixel = (position: SIMD4<Float>, direct: SIMD4<Float>, beauty: SIMD4<Float>)
        func pixel(at place: SIMD3<Double>, profile: LightProfile? = nil) throws -> Pixel {
            let shaping = LightShaping(sourceRadius: 0, pattern: profile.map(LightPattern.profile))
            let data = LightData(kind: .point, intensity: 30, shaping: shaping)
            let scene = try packet([Lamp(data: data, place: place, turn: .identity)])
            var output: PathTraceTile?
            if let tracer {
                _ = try tracer.renderTiles(packet: scene, settings: settings, plan: plan) { output = $0 }
            } else {
                _ = try CPUPathTracer().renderTiles(packet: scene, settings: settings, plan: plan) { output = $0 }
            }
            let tile = try XCTUnwrap(output)
            let pick = try XCTUnwrap(tile.passes["ObjectID"]?[center].x.bitPattern)
            XCTAssertEqual(scene.pickIDToObjectID[pick], floorID)
            XCTAssertEqual(tile.beauty[center].w, 1)
            return (try XCTUnwrap(tile.passes["Position"]?[center]), try XCTUnwrap(tile.passes["Direct"]?[center]), tile.beauty[center])
        }

        // The two renderers jitter this pixel differently. With one sample its Position is the actual hit.
        let hit = try pixel(at: [0, 2, 0]).position
        XCTAssertEqual(hit.y, 0, accuracy: 1e-5)
        func flat(_ columns: Int) throws -> LightProfile {
            try LightProfile(name: "Flat \(columns)", columns: columns,
                             levels: Array(repeating: UInt16.max, count: LightProfile.rows * columns))
        }
        let radial = try flat(1), full = try flat(LightProfile.fullColumns)
        let wash = try XCTUnwrap(LightProfile.builtIn.first { $0.name == "Wall Washer" })
        for dx in [0.0, 0.015625] {
            let place = SIMD3(Double(hit.x) + dx, Double(hit.y) + 2, Double(hit.z))
            let bare = try pixel(at: place)
            XCTAssertEqual(bare.position, hit)
            // A positive lamp offset puts the receiver on the negative X side of the profile.
            let level = wash.strength(ahead: atan2(dx, 2) * 180 / .pi, around: dx == 0 ? 0 : 180)
            for (profile, gain) in [(radial, 1.0), (full, 1.0), (wash, level)] {
                let lit = try pixel(at: place, profile: profile)
                XCTAssertEqual(lit.position, hit)
                for (pass, actual, reference) in [("Direct", lit.direct, bare.direct), ("Beauty", lit.beauty, bare.beauty)] {
                    for c in 0..<3 {
                        let label = "\(profile.name), dx \(dx), \(pass)[\(c)]"
                        XCTAssertGreaterThan(reference[c], 0.01, label)
                        XCTAssertGreaterThan(actual[c], 0, label)
                        XCTAssertEqual(actual[c] / reference[c], Float(gain), accuracy: gain == 1 ? 1e-5 : 1e-3, label)
                    }
                }
            }
        }
    }

    /// Profiles and pictures look the same from both renderers.
    func testPatternsMatchOnBothRenderers() throws {
        let wash = try XCTUnwrap(LightProfile.builtIn.last), spot = LightProfile.builtIn[2]
        // Left half red, right half blue, with a green top.
        var pixels = [UInt8]()
        for y in 0..<32 { for x in 0..<64 { pixels += y < 8 ? [0, 255, 0, 255] : x < 32 ? [255, 0, 0, 255] : [0, 0, 255, 255] } }
        let picture = try PolyCore.ImageResource(name: "Slide", format: .png, width: 64, height: 32,
                                        encodedBytes: MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: 64, height: 32, isSRGB: true, preserveAlpha: true).get())
        let level = Quatd(axis: [1, 0, 0], angleRadians: 0)
        let lamps: [(String, Lamp)] = [
            ("wall washer", Lamp(data: LightData(kind: .point, intensity: 6, shaping: LightShaping(pattern: .profile(wash))), place: [0, 1.5, 0], turn: level)),
            ("scalloped spot", Lamp(data: LightData(kind: .spot(innerConeDegrees: 60, outerConeDegrees: 70), intensity: 6, shaping: LightShaping(sourceRadius: 0.05, pattern: .profile(spot))), place: [0, 2, 0])),
            ("slide", Lamp(data: LightData(kind: .spot(innerConeDegrees: 29, outerConeDegrees: 30), intensity: 6, shaping: LightShaping(pattern: .picture(picture.id))), place: [0, 2, 0])),
            ("screen", Lamp(data: LightData(kind: .area(width: 2, height: 1), intensity: 6, shaping: LightShaping(pattern: .picture(picture.id))), place: [0, 0.4, 0]))
        ]
        for (name, lamp) in lamps {
            let scene = try packet([lamp], images: [picture])
            let chip = try render(scene, onChip: true, side: 64), processor = try render(scene, onChip: false, side: 64)
            for channel in 0..<3 {
                let a = chip.beauty.reduce(0) { $0 + Double($1[channel]) }, b = processor.beauty.reduce(0) { $0 + Double($1[channel]) }
                XCTAssertGreaterThan(b, 0, name)
                XCTAssertEqual(a / b, 1, accuracy: 0.03, "\(name) \(channel)")
            }
            guard name == "slide" else { continue }
            // Shining down from local -Z, the right side of the lamp is +X and its top is -Z.
            func color(_ x: Float, _ z: Float) -> SIMD4<Float> {
                let i = chip.position.indices.min { simd_distance_squared(chip.position[$0], [x, 0, z, 0]) < simd_distance_squared(chip.position[$1], [x, 0, z, 0]) }!
                return chip.beauty[i]
            }
            XCTAssertGreaterThan(color(-0.5, 0.3).x, 0.01); XCTAssertEqual(color(-0.5, 0.3).z, 0, accuracy: 0.001)
            XCTAssertGreaterThan(color(0.5, 0.3).z, 0.01); XCTAssertEqual(color(0.5, 0.3).x, 0, accuracy: 0.001)
            XCTAssertGreaterThan(color(0, -0.8).y, 0.01); XCTAssertEqual(color(0, -0.8).x, 0, accuracy: 0.001)
        }
    }

    /// Scenes from before these settings keep the kernel and the masks that they had.
    func testPlainLightsNeedNothingNew() throws {
        let plain = (0..<16).map { _ in Lamp(data: LightData(kind: .point, intensity: 1), place: [0, 2, 0]) }
        func shapes(_ lamps: [Lamp]) throws -> LightShapes { let p = try packet(lamps); return LightShapes(LightShapes.used(in: p, forRender: true), images: p.images) }
        let none = try shapes(plain).packed(for: [floorID], transport: TransportOptions())
        XCTAssertNil(none.words)
        XCTAssertEqual(none.masks, [:])
        let linked = try shapes(plain).packed(for: [floorID, roofID], transport: TransportOptions(links: [LightLink(light: plain[3].id, receivers: [roofID])]))
        XCTAssertNil(linked.words)
        XCTAssertEqual(linked.masks[roofID], .max)
        XCTAssertEqual(linked.masks[floorID].map { ~$0 }?.nonzeroBitCount, 1)
        XCTAssertNotNil(try shapes(plain + [Lamp(data: LightData(kind: .point, intensity: 1), place: [0, 2, 0])]).packed(for: [], transport: TransportOptions()).words)
        // A size that doesn't fit the kind changes nothing.
        XCTAssertFalse(try shapes([Lamp(data: LightData(kind: .directional, intensity: 1, shaping: LightShaping(sourceRadius: 2)), place: .zero)]).isNeeded)
    }
}
