import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

/// Fire beside light groups. A fire belongs to no group, so its light is part of the other light, and all groups together stay the picture.
final class FireLightGroupTests: XCTestCase {
    private static let side = 48

    /// A lamp of a group and a fire beside a chalk box on a rough floor. A second lamp without a group shines into the smoke.
    private func packet(groups: Bool = true, firelight: Double = 1) throws -> RenderPacket {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        var look = VolumeLook(for: .fire)
        look.firelight = firelight
        var fire = SceneObject(name: "Fire", collectionID: root, transform: Transform(translation: [0, 1.3, 0]), kind: .empty)
        fire.volume = SceneVolume(kind: .fire, size: [1.8, 2.6, 1.8], look: look)
        scene.volumeBakes[fire.id] = try VolumeBake.synthetic(dimensions: [36, 52, 36]) { _, q in
            let x = q.x - 0.5, z = q.z - 0.5, up = q.y / 0.4, core = max(0, 1 - (x * x + z * z) / 0.02)
            return up < 1 ? (0.3 * core, core * (1 - 0.4 * up), min(1, 2 * core)) : (max(0, 0.4 - 8 * (x * x + z * z)), 0, 0)
        }
        var all = [fire]
        let chalk = MaterialResource(baseColorFactor: [0.7, 0.7, 0.7, 1], roughnessFactor: 1)
        scene.materials[chalk.id] = chalk
        for (low, high) in [(SIMD3<Double>(-9, -1, -9), SIMD3<Double>(9, 0, 9)), ([1.1, 0, -0.6], [1.9, 0.9, 0.2])] {
            let points = (0..<8).map { i in SIMD3(i & 1 == 0 ? low.x : high.x, i & 2 == 0 ? low.y : high.y, i & 4 == 0 ? low.z : high.z) }
            let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [UInt32](repeating: 4, count: 6),
                                                   faceVertexIndices: [0, 2, 3, 1, 4, 5, 7, 6, 0, 1, 5, 4, 2, 6, 7, 3, 0, 4, 6, 2, 1, 3, 7, 5]).get().mesh
            scene.meshes[mesh.meshID] = mesh
            all.append(SceneObject(name: "Box \(all.count)", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [chalk.id]))))
        }
        for (name, group, place, color) in [("Lantern", "Cool", SIMD3<Double>(-1.6, 1.8, 1.2), SIMD3<Double>(0.4, 0.6, 1)), ("Loose", nil, [1.2, 2.4, 1], [0.3, 1, 0.3])] {
            // The group probe uses physical units. Keep the blue lamp strong enough
            // for its red contribution to be measurable over the entire frame.
            var data = LightData(kind: .point, color: color, intensity: group == nil ? 3 : 48)
            data.shaping.group = groups ? group : nil
            all.append(SceneObject(name: name, collectionID: root, transform: Transform(translation: place), kind: .light(data)))
        }
        let camera = SceneObject(name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: [0, 1.6, 5], target: [0, 0.8, 0]),
                                 kind: .camera(CameraData(projection: .perspective(focalLengthMM: 40))))
        all.append(camera)
        scene.objects = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        scene.objectOrder = all.map(\.id)
        scene.collections[root]?.objectIDs = all.map(\.id)
        scene.renderSettings.activeCameraID = camera.id
        // Real light units and black surroundings, which the two tracers draw alike. The processor leaves out the picture of the surroundings.
        scene.calibratedLighting = true
        scene.environment = EnvironmentSettings(preset: .studio, backgroundColor: .zero, ambientIntensity: 0)
        return SceneEvaluator().evaluate(snapshot: scene, clipID: nil, tick: 0, quality: .full, aspectRatio: 1)
    }

    private func render(_ packet: RenderPacket, onChip: Bool, samples: Int, side: Int = FireLightGroupTests.side) throws -> PathTraceTile {
        let settings = PathTracerSettings(samplesPerPixel: samples, maxBounces: 4, enableDenoiser: false, enableAOVExport: true)
        let plan = PathTraceTilePlan(width: side, height: side, tileSize: side)
        var result: PathTraceTile?
        if onChip {
            guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
            _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: settings, plan: plan) { result = $0 }
        } else { _ = try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan) { result = $0 } }
        return try XCTUnwrap(result)
    }

    /// The largest difference of two pictures in one color of one pixel, as a share of colors above 1.
    private func difference(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>]) -> Float {
        XCTAssertEqual(a.count, b.count)
        return zip(a, b).map { a, b in (0..<3).map { abs(a[$0] - b[$0]) / max(1, abs(b[$0])) }.max() ?? 0 }.max() ?? .infinity
    }

    private func red(_ picture: [SIMD4<Float>]) -> Float { picture.reduce(0) { $0 + $1.x } / Float(picture.count) }

    private func check(onChip: Bool, samples: Int) throws {
        let name = onChip ? "chip" : "processor", other = LightGroupPasses.prefix + LightGroupPasses.other
        let full = try render(packet(), onChip: onChip, samples: samples)
        XCTAssertEqual(Set(full.passes.keys.filter { $0.hasPrefix(LightGroupPasses.prefix) }), ["Combined_Cool", other], name)
        let cool = try XCTUnwrap(full.passes["Combined_Cool"]), rest = try XCTUnwrap(full.passes[other])
        let sum = difference(zip(cool, rest).map { $0 + $1 }, full.beauty)

        let without = try render(packet(groups: false), onChip: onChip, samples: samples)
        XCTAssertNil(without.passes.keys.first { $0.hasPrefix(LightGroupPasses.prefix) }, name)
        let change = difference(full.beauty, without.beauty)

        // The same picture when the flames light nothing. Only the other light may miss anything.
        let dim = try render(packet(firelight: 0), onChip: onChip, samples: samples)
        let coolBefore = try XCTUnwrap(dim.passes["Combined_Cool"]), restBefore = try XCTUnwrap(dim.passes[other]), moved = difference(cool, coolBefore)
        print("FIRE GROUPS \(name): sum \(sum), without groups \(change), lamp moved by \(moved), red of the lamp \(red(cool)), of the rest \(red(rest)) and \(red(restBefore)) without firelight")
        XCTAssertLessThan(sum, 1e-3, "The groups and the other light add up to the picture: \(name)")
        XCTAssertLessThan(change, 1e-3, "Recording groups does not change the picture: \(name)")
        XCTAssertLessThan(moved, 1e-3, "Firelight is not in the group of a lamp: \(name)")
        XCTAssertGreaterThan(red(cool), 0.01, "The lamp shines: \(name)")
        XCTAssertGreaterThan(red(rest), red(restBefore) * 1.05, "Firelight is in the other light: \(name)")
    }

    /// The light that the flames add to the picture, and how far noise may move it. Neighboring pixels should show nearly the same, so what
    /// differs between them is noise.
    private func firelight(onChip: Bool, samples: Int, side: Int) throws -> (light: Double, noise: Double, before: Double) {
        let on = try render(packet(), onChip: onChip, samples: samples, side: side).beauty
        let off = try render(packet(firelight: 0), onChip: onChip, samples: samples, side: side).beauty
        let added = zip(on, off).map { Double($0.x - $1.x) }, count = Double(added.count)
        var apart = 0.0, pairs = 0.0
        for y in 0..<side { for x in stride(from: 0, to: side - 1, by: 2) {
            let step = added[y * side + x] - added[y * side + x + 1]
            apart += step * step / 2
            pairs += 1
        } }
        return (added.reduce(0, +) / count, (apart / pairs / count).squareRoot(), Double(red(off)))
    }

    /// Both tracers let a fire light the scene equally. The limit is three times the noise that the pictures show.
    func testBothTracersGiveTheSameFirelight() throws {
        let chip = try firelight(onChip: true, samples: 1024, side: 36), processor = try firelight(onChip: false, samples: 256, side: 36)
        let noise = (chip.noise * chip.noise + processor.noise * processor.noise).squareRoot()
        print("FIRELIGHT chip \(chip) processor \(processor) noise \(noise)")
        XCTAssertGreaterThan(processor.light, 0)
        XCTAssertLessThan(noise, processor.light * 0.12, "Too much noise to tell a difference")
        XCTAssertLessThan(abs(chip.light - processor.light), 3 * noise)
    }

    func testFireIsInTheOtherLightOnTheProcessor() throws { try check(onChip: false, samples: 8) }
    func testFireIsInTheOtherLightOnTheChip() throws { try check(onChip: true, samples: 64) }
}
