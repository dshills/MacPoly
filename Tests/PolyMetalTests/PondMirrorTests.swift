import QuartzCore
import CoreGraphics
import Foundation
import ImageIO
import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import UniformTypeIdentifiers
import XCTest

/// A pond with ripples, a hut and trees beside it. Set MACPOLY_POND_PICTURES to a folder to keep pictures without and with mirrors.
/// MACPOLY_POND_SIZE sets their width, 1280 if left out. Traces no rays.
final class PondMirrorTests: XCTestCase {
    func testMirrorVariantsFollowOnlyShinyBindings() {
        var requests = [Bool]()
        let variants = SolidMirrorVariants<String>(canPaint: true) { painted in
            requests.append(painted)
            return painted ? "painted" : "plain"
        }
        XCTAssertNil(variants.resolve(isShiny: nil, hasColors: true))
        XCTAssertNil(variants.resolve(isShiny: false, hasColors: false))
        XCTAssertTrue(requests.isEmpty)
        for _ in 0..<2 {
            XCTAssertEqual(variants.resolve(isShiny: true, hasColors: true), "painted")
        }
        XCTAssertEqual(requests, [true])
        for _ in 0..<2 {
            XCTAssertEqual(variants.resolve(isShiny: true, hasColors: false), "plain")
        }
        XCTAssertEqual(requests, [true, false])
    }

    func testMirrorVariantFallbackAndRetryNextPass() {
        var requests = [Bool]()
        func pass(canPaint: Bool) -> SolidMirrorVariants<String> {
            SolidMirrorVariants(canPaint: canPaint) { painted in
                requests.append(painted)
                return requests.count == 1 ? nil : "ready"
            }
        }
        let first = pass(canPaint: true)
        XCTAssertNil(first.resolve(isShiny: true, hasColors: false))
        XCTAssertNil(first.resolve(isShiny: true, hasColors: false))
        XCTAssertEqual(first.resolve(isShiny: true, hasColors: true), "ready")
        XCTAssertEqual(requests, [false, true])
        let next = pass(canPaint: false)
        XCTAssertEqual(next.resolve(isShiny: true, hasColors: false), "ready")
        XCTAssertNil(next.resolve(isShiny: true, hasColors: true))
        XCTAssertEqual(requests, [false, true, false])
    }

    private func pond(eye: SIMD3<Double>, target: SIMD3<Double>, ripples: Double = 0.35, floorRoughness: Double? = nil) throws -> RenderPacket {
        var scene = DocumentSnapshot.makeEmpty(name: "Pond")
        func add(_ object: SceneObject) {
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        func put(_ name: String, _ mesh: MeshHandle, _ material: MaterialResource, _ place: SIMD3<Double>, turn: SIMD3<Double> = .zero, scale: SIMD3<Double> = .one) {
            scene.meshes[mesh.meshID] = mesh
            scene.materials[material.id] = material
            add(SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place, rotation: .fromEulerXYZDegrees(turn), scale: scale),
                            kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id]))))
        }
        func paint(_ name: String, _ color: SIMD3<Double>, _ rough: Double = 0.85) -> MaterialResource {
            MaterialResource(name: name, baseColorFactor: SIMD4(color, 1), metallicFactor: 0, roughnessFactor: rough)
        }
        if let roughness = floorRoughness {
            let basalt = MaterialResource(name: "Polished basalt", baseColorFactor: [0.11, 0.145, 0.18, 1], metallicFactor: 0.58, roughnessFactor: roughness)
            put("Floor", .plane(width: 30, depth: 30), basalt, .zero)
            put("Ochre", .uvSphere(radius: 0.76, segments: 64, rings: 32), paint("Ochre", [0.86, 0.19, 0.046]), [-1.4, 0.76, -0.3])
            put("Gold", .uvSphere(radius: 0.42, segments: 64, rings: 32), paint("Gold", [0.88, 0.53, 0.08]), [-0.25, 0.42, 0.52])
            put("Turquoise", .uvSphere(radius: 1.04, segments: 64, rings: 32), paint("Turquoise", [0.03, 0.55, 0.61]), [1.08, 1.04, -0.45])
            let key = CameraMath.cameraWorldTransform(eye: [-3, 5, 4], target: .zero)
            add(SceneObject(name: "Key", collectionID: scene.rootCollectionID, transform: key, kind: .light(LightData(kind: .directional, intensity: 3))))
            scene.environment.ambientIntensity = 0.6
            return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, cameraOverride: .lookAt(eye: eye, target: target, aspectRatio: 16.0 / 9), aspectRatio: 16.0 / 9)
        }
        let grass = paint("Grass", [0.16, 0.30, 0.08])
        put("Far Bank", .cube(size: [24, 1, 8]), grass, [0, -0.4, -8])
        put("Left Bank", .cube(size: [6, 1, 14]), grass, [-9, -0.4, 3])
        put("Right Bank", .cube(size: [6, 1, 14]), grass, [9, -0.4, 3])
        put("Pond Floor", .cube(size: [24, 0.2, 18]), paint("Sand", [0.46, 0.36, 0.22]), [0, -1.1, 1])
        let stone = MeshHandle.uvSphere(radius: 0.22, segments: 9, rings: 6), gray = paint("Stones", [0.36, 0.35, 0.33])
        for n in 0..<40 {
            let a = Double(n) * 2.399963, r = 0.7 * Double(n).squareRoot()
            put("Stone \(n)", stone, gray, [cos(a) * r, -0.95, 3 + sin(a) * r], scale: [1 + Double(n % 3) * 0.4, 0.6, 1])
        }
        let wall = paint("Plaster", [0.86, 0.74, 0.55]), roof = paint("Roof", [0.62, 0.15, 0.07])
        put("Hut", .cube(size: [3.2, 2, 2]), wall, [-1.6, 1.1, -5.6])
        put("Door", .cube(size: [0.7, 1.3, 0.1]), paint("Door", [0.05, 0.24, 0.32]), [-1.6, 0.75, -4.58])
        put("Roof", .cone(radiusBottom: 2.7, radiusTop: 0, height: 1.6, segments: 4), roof, [-1.6, 2.9, -5.6], turn: [0, 45, 0])
        let trunk = paint("Trunk", [0.24, 0.13, 0.06])
        for (n, tree) in [SIMD3(3.2, 0.1, -5.2), SIMD3(5.4, 0.1, -6.4), SIMD3(-5.2, 0.1, -5.6), SIMD3(-6.8, 0.1, -1.5), SIMD3(7.0, 0.1, -2.0)].enumerated() {
            let leaves = paint("Leaves \(n)", n % 2 == 0 ? [0.80, 0.36, 0.06] : [0.20, 0.38, 0.09]), size = 1 + Double(n % 3) * 0.18
            put("Trunk \(n)", .cylinder(radius: 0.13, height: 1.2, segments: 8), trunk, tree + [0, 0.6 * size, 0], scale: SIMD3(repeating: size))
            for k in 0..<3 {
                put("Leaves \(n) \(k)", .cone(radiusBottom: 1.05 - Double(k) * 0.25, radiusTop: 0, height: 1.3, segments: 9), leaves, tree + SIMD3(0, (1.5 + Double(k) * 0.7) * size, 0), scale: SIMD3(repeating: size))
            }
        }
        // The water: clear, with ripples in a normal picture that repeats without a seam.
        var water = MaterialResource(name: "Water", baseColorFactor: [0.62, 0.86, 0.88, 1], metallicFactor: 0, roughnessFactor: 0.03)
        (water.transmissionFactor, water.ior) = (0.95, 1.33)
        if ripples > 0 {
            let side = 256
            var pixels = [UInt8]()
            for y in 0..<side {
                for x in 0..<side {
                    let u = Double(x) / Double(side) * 2 * .pi, v = Double(y) / Double(side) * 2 * .pi
                    var slope = SIMD2<Double>.zero
                    for (a, b, size) in [(3.0, 11.0, 0.10), (-5.0, 13.0, 0.07), (2.0, 17.0, 0.06), (9.0, 8.0, 0.05), (-7.0, 21.0, 0.04)] { slope += SIMD2(a, b) / 14 * size * cos(a * u + b * v + a) }
                    let n = simd_normalize(SIMD3(-slope.x, -slope.y, 1))
                    pixels += [UInt8((n.x * 0.5 + 0.5) * 255), UInt8((n.y * 0.5 + 0.5) * 255), UInt8((n.z * 0.5 + 0.5) * 255), 255]
                }
            }
            let image = PolyCore.ImageResource(name: "Ripples", format: .png, width: side, height: side,
                                               encodedBytes: try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: pixels, width: side, height: side, transparentBackground: false))
            scene.images[image.id] = image
            water.normalTexture = TextureBinding(imageID: image.id)
            water.normalScale = ripples
        }
        put("Water", .cube(size: [12, 1, 14]), water, [0, -0.52, 3])

        let sun = SceneObject(name: "Sun", collectionID: scene.rootCollectionID, transform: Transform(translation: [0, 6, 0]), kind: .light(LightData(kind: .directional, intensity: 4)))
        add(sun)
        scene.environment.sunSky = SunSky(placement: .angles(elevation: 32, azimuth: 215), haze: 0.25, sunLightID: sun.id)
        scene.environment.hdriVisibleInBackground = true
        scene.environment.hdriBackgroundBlur = 0
        scene.environment.ambientIntensity = 0.7
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, cameraOverride: .lookAt(eye: eye, target: target, aspectRatio: 16.0 / 9), aspectRatio: 16.0 / 9)
    }

    /// How much two pictures differ on average, from 0 to 255, in the lower part, where the water is.
    private func change(_ a: [UInt8], _ b: [UInt8]) -> Double {
        let from = a.count / 2
        return zip(a[from...], b[from...]).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count - from)
    }

    private func keep(_ pixels: [UInt8], _ width: Int, _ height: Int, _ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["MACPOLY_POND_PICTURES"] else { return }
        try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: pixels, width: width, height: height, transparentBackground: false)
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("pond-\(name).png"))
    }

    private func compare(_ packet: RenderPacket, name: String, samples: Int = 1) throws -> Double {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal unavailable") }
        let renderer = try OffscreenRenderer()
        XCTAssertTrue(renderer.mirrors)
        let environment = ProcessInfo.processInfo.environment
        let large = environment["MACPOLY_POND_PICTURES"] != nil
        let width = large ? environment["MACPOLY_POND_SIZE"].flatMap(Int.init) ?? 1280 : 480
        let height = width * 9 / 16
        func measure(_ enabled: Bool) throws -> [UInt8] {
            renderer.mirrors = enabled
            var result = [UInt8](), timings = [Double]()
            for i in 0..<(large && samples == 1 ? 6 : 1) {
                let start = CACurrentMediaTime()
                result = try renderer.renderRGBA8SRGB(packet: packet, width: width, height: height, samplesPerPixel: samples)
                if i > 0 { timings.append((CACurrentMediaTime() - start) * 1000) }
            }
            if !timings.isEmpty {
                print("MIRROR \(name) enabled=\(enabled), \(width)x\(height), median \(timings.sorted()[timings.count / 2]) ms")
            }
            try keep(result, width, height, name + (enabled ? "-with" : "-without"))
            return result
        }
        let result = try change(measure(false), measure(true))
        print("MIRROR \(name) change \(result)")
        return result
    }

    func testFlatSidesKeepTriangleOrderAtTiesAndGroupOnlyOneMaterial() throws {
        // Equal-area triangles on separate planes, a smaller triangle that
        // extends the first plane and a larger face on a different material.
        let points: [SIMD3<Double>] = [
            [0, 0, 1], [2, 0, 1], [0, 1, 1],
            [0, 0, 0], [2, 0, 0], [0, 1, 0],
            [3, 1, 1], [4, 1, 1], [3, 2, 1],
            [8, 0, 1], [12, 0, 1], [8, 4, 1]
        ]
        let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [3, 3, 3, 3],
            faceVertexIndices: points.indices.map(UInt32.init), faceMaterialSlots: [0, 0, 0, 1]).get().mesh
        let display = try mesh.triangulateDisplay().get().displayMesh
        let sides = FlatMirror.sides(display, slot: 0)
        XCTAssertEqual(sides.map(\.area), [1.5, 1])
        let front = try XCTUnwrap(sides.first)
        XCTAssertEqual(front.normal, [0, 0, 1])
        XCTAssertEqual(front.corners, [[4, 2, 1], [0, 2, 1], [0, 0, 1], [4, 0, 1]])
        XCTAssertEqual(FlatMirror.sides(display, slot: 1).map(\.area), [8])
        XCTAssertTrue(FlatMirror.sides(display, slot: 2).isEmpty)
    }

    func testMirrorAndOrdinaryVariantsKeepSeparateCachedStates() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let library = try device.makeLibrary(source: ShaderSources.macPolyShadersMSL, options: nil)
        let cache = PointColorPipelines(library: library)
        let reflected = try cache.mirrorPipelines(stage: false, colors: false, soft: true)
        let ordinary = try cache.pipelines(stage: false, colors: false, soft: true)
        let painted = try cache.mirrorPipelines(stage: false, colors: true, soft: true)
        XCTAssertFalse(reflected.opaque === ordinary.opaque)
        XCTAssertFalse(reflected.cutout === ordinary.cutout)
        XCTAssertFalse(ordinary.cutout === ordinary.blended)
        XCTAssertFalse(reflected.opaque === reflected.plain)
        XCTAssertTrue(painted.opaque === painted.plain)
        XCTAssertFalse(painted.cutout === reflected.cutout)
        let again = try cache.mirrorPipelines(stage: false, colors: false, soft: true)
        XCTAssertTrue(again.opaque === reflected.opaque)
        XCTAssertTrue(again.plain === reflected.plain)
        XCTAssertTrue(again.cutout === reflected.cutout)
        let second = try cache.pipelines(stage: false, colors: false, soft: true)
        XCTAssertTrue(second.blended === ordinary.blended)
    }

    func testRipplesAndCalmWaterReflectTheBankAtAGrazingAngle() throws {
        for ripples in [0.35, 0.0] {
            let packet = try pond(eye: [0.5, 1.5, 9.5], target: [0, 0.7, -4], ripples: ripples)
            XCTAssertGreaterThan(try compare(packet, name: ripples > 0 ? "ripples" : "calm"), 3)
        }
    }

    func testWaterIsStillClearFromAbove() throws {
        let packet = try pond(eye: [0, 11, 4.5], target: [0, 0, 3.4])
        XCTAssertLessThan(try compare(packet, name: "overhead"), 3)
    }

    func testPolishedFloorReflectsObjectsButRoughFloorDoesNot() throws {
        for roughness in [0.12, 0.9] {
            let packet = try pond(eye: [1.4, 1.25, 6], target: [0, 0.72, 0], floorRoughness: roughness)
            if roughness < 0.5 {
                XCTAssertGreaterThan(try compare(packet, name: "polished"), 3)
            } else {
                XCTAssertEqual(try compare(packet, name: "matte"), 0)
            }
        }
    }

    func testSupersampledWaterReflectsTheBank() throws {
        let packet = try pond(eye: [0.5, 1.5, 9.5], target: [0, 0.7, -4])
        XCTAssertGreaterThan(try compare(packet, name: "antialiased", samples: 4), 3)
    }

    /// A mirrored thing appears where the same thing on the other side of the mirror would, with left and right exchanged.
    func testTheCameraBehindAFlatMirrorSeesWhatTheMirrorShows() throws {
        for ortho in [false, true] {
            let eye = SIMD3<Double>(1, 2, 6)
            let mode: CameraProjection = ortho ? .orthographic(width: 4) : .perspective(focalLengthMM: 36)
            let packet = SceneEvaluator().evaluate(snapshot: .makeEmpty(), frame: 0, quality: .full,
                cameraOverride: .lookAt(eye: eye, target: .zero, projection: mode, aspectRatio: 1), aspectRatio: 1)
            let normal = simd_normalize(SIMD3<Double>(0.1, 1, 0.05)), plane = FlatMirror.Plane(object: ObjectID(), point: [0.2, -0.1, 0.3], normal: normal, share: 1)
            let camera = packet.activeCamera, there = try XCTUnwrap(FlatMirror.camera(camera, behind: plane))
            func shown(_ camera: EvaluatedCamera, _ p: SIMD3<Double>) -> SIMD3<Double> { let c = camera.viewProjMatrix * SIMD4(p, 1); return SIMD3(c.x, c.y, c.z) / c.w }
            for point in [SIMD3<Double>(0.4, 1.2, -0.5), SIMD3(-0.7, 0.6, 0.2)] {
                let image = point - 2 * simd_dot(point - plane.point, normal) * normal
                let direct = shown(camera, image), mirrored = shown(there, point)
                XCTAssertEqual(mirrored.x, -direct.x, accuracy: 1e-9)
                XCTAssertEqual(mirrored.y, direct.y, accuracy: 1e-9)
                XCTAssertTrue((0...1).contains(mirrored.z), "in front of the mirror")
                XCTAssertLessThan(shown(there, image).z, 0, "behind the mirror")
            }
            XCTAssertGreaterThan(simd_determinant(there.viewMatrix), 0, "faces keep their winding")
        }
    }

    func testDepthValuesTurnIntoDistances() {
        for matrix in [CameraMath.perspective(focalLengthMM: 35, aspectRatio: 1.5, near: 0.1, far: 200), CameraMath.orthographic(width: 4, aspectRatio: 1.5, near: 0.1, far: 200)] {
            let lens = SIMD4<Double>(MirrorDepth.lens(matrix))
            for far in [0.2, 3, 40] {
                let clip = matrix * SIMD4(0.1, 0.1, -far, 1), z = clip.z / clip.w
                XCTAssertEqual((lens.x + lens.y * z) / (lens.z + lens.w * z), far, accuracy: far * 0.01)
            }
        }
    }

    /// Track second differences during a smooth turn. A false highlight that appears and
    /// disappears between adjacent views will contribute even if mean exposure is unchanged.
    func testTheRipplingPondStaysCalmWhileTheViewTurns() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        let evaluator = SceneEvaluator()
        let target = SIMD3<Double>(0, 0.7, -4)
        let start = try pond(eye: [0, 1.5, 9.5], target: target)
        let packets = (0..<24).map { i in
            let angle = Double(i) * 0.3 * .pi / 180
            let eye = SIMD3(9.5 * sin(angle), 1.5, 9.5 * cos(angle))
            return evaluator.reproject(start, cameraOverride: .lookAt(eye: eye, target: target, aspectRatio: 16.0 / 9))
        }
        // Compare linear light. Using display bytes directly overweights the dark, moving wave pattern.
        let linear = (0...255).map { byte -> Int in
            let value = Double(byte) / 255
            let energy = value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            return Int((energy * 65535).rounded())
        }
        func turn(mirrors: Bool) throws -> (flicker: Double, middle: [UInt8]) {
            renderer.mirrors = mirrors
            var older = [UInt8](), previous = [UInt8](), middle = [UInt8]()
            var sum = 0, samples = 0, times = [Double]()
            for (frame, packet) in packets.enumerated() {
                let before = CACurrentMediaTime()
                let current = try renderer.renderRGBA8SRGB(packet: packet, width: 480, height: 270, samplesPerPixel: 1)
                if frame == packets.count / 2 { middle = current }
                if frame > 1 {
                    times.append((CACurrentMediaTime() - before) * 1000)
                    for i in stride(from: 0, to: current.count, by: 4) {
                        func light(_ p: [UInt8]) -> Int { linear[Int(p[i])] + linear[Int(p[i + 1])] + linear[Int(p[i + 2])] }
                        sum += abs(2 * light(previous) - light(older) - light(current))
                        samples += 3
                    }
                }
                older = previous
                previous = current
            }
            times.sort()
            let flicker = Double(sum) / Double(samples) / 65535
            print("MIRROR turn enabled=\(mirrors) medianMS=\(times[times.count / 2]) p95MS=\(times[times.count * 95 / 100]) flicker=\(flicker)")
            return (flicker, middle)
        }
        let plain = try turn(mirrors: false), reflected = try turn(mirrors: true)
        XCTAssertGreaterThan(change(plain.middle, reflected.middle), 3, "Turning must retain reflections")
        XCTAssertGreaterThan(plain.flicker, 0)
        XCTAssertLessThan(reflected.flicker, 2 * plain.flicker)
    }
}
