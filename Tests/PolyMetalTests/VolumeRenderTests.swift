import Metal
import MetalKit
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

/// Physical checks of smoke, fire and fog in raster and both path tracers, with small pictures.
final class VolumeRenderTests: XCTestCase {
    private enum Engine: String, CaseIterable { case raster, metal, cpu }

    private struct Stage {
        var objects: [SceneObject] = []
        var meshes: [MeshHandle] = []
        var materials: [MaterialResource] = []
        var bakes: [ObjectID: VolumeBake] = [:]
        var eye = SIMD3<Double>(0, 0, 5), target = SIMD3<Double>.zero, width = 0.5, background = SIMD3<Double>.zero
        /// Takes the place of the plain camera of the given width.
        var lens: CameraData?
        let root: CollectionID
        private var scene: DocumentSnapshot

        init() {
            scene = .makeEmpty()
            root = scene.rootCollectionID
        }

        /// A square of the given size that faces +z, or up when it is a floor.
        @discardableResult
        mutating func panel(_ size: SIMD2<Double>, at place: SIMD3<Double>, floor: Bool = false, color: Double = 0.5, glow: Double = 0) throws -> ObjectID {
            let h = size / 2
            let corners: [SIMD3<Double>] = floor ? [[-h.x, 0, h.y], [h.x, 0, h.y], [h.x, 0, -h.y], [-h.x, 0, -h.y]]
                : [[-h.x, -h.y, 0], [h.x, -h.y, 0], [h.x, h.y, 0], [-h.x, h.y, 0]]
            let mesh = try MeshHandle.buildFromRaw(positions: corners, faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3]).get().mesh
            let material = MaterialResource(baseColorFactor: [color, color, color, 1], metallicFactor: 0, roughnessFactor: 1, emissiveFactor: [glow, glow, glow])
            let object = SceneObject(name: "Panel \(objects.count)", collectionID: root, transform: Transform(translation: place),
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
            meshes.append(mesh)
            materials.append(material)
            objects.append(object)
            return object.id
        }

        @discardableResult
        mutating func volume(_ volume: SceneVolume, at place: SIMD3<Double> = .zero, bake: VolumeBake? = nil) -> ObjectID {
            var object = SceneObject(name: "Volume \(objects.count)", collectionID: root, transform: Transform(translation: place), kind: .empty)
            object.volume = volume
            objects.append(object)
            bakes[object.id] = bake
            return object.id
        }

        @discardableResult
        mutating func light(_ data: LightData, from place: SIMD3<Double>, to target: SIMD3<Double>) -> ObjectID {
            let object = SceneObject(name: "Light \(objects.count)", collectionID: root,
                transform: CameraMath.cameraWorldTransform(eye: place, target: target), kind: .light(data))
            objects.append(object)
            return object.id
        }

        func packet(tick: Int64 = 0) -> RenderPacket {
            SceneEvaluator().evaluate(snapshot: document(), clipID: nil, tick: tick, quality: .full, aspectRatio: 1)
        }

        func document() -> DocumentSnapshot {
            var scene = scene
            let camera = SceneObject(name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(
                eye: eye, target: target), kind: .camera(lens ?? CameraData(projection: .orthographic(width: width))))
            for mesh in meshes { scene.meshes[mesh.meshID] = mesh }
            for material in materials { scene.materials[material.id] = material }
            let all = objects + [camera]
            scene.objects = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
            scene.objectOrder = all.map(\.id)
            scene.collections[root]?.objectIDs = all.map(\.id)
            scene.renderSettings.activeCameraID = camera.id
            scene.environment = EnvironmentSettings(preset: .studio, backgroundColor: background, ambientIntensity: 0)
            scene.volumeBakes = bakes
            return scene
        }
    }

    private static let shared = Result { try MetalPathTracer(device: XCTUnwrap(MTLCreateSystemDefaultDevice())) }

    private func tracer() throws -> MetalPathTracer {
        guard MTLCreateSystemDefaultDevice()?.supportsRaytracing == true else { throw XCTSkip("Hardware path tracing is unavailable.") }
        return try Self.shared.get()
    }

    private func fog(_ density: Double, color: Double = 0, size: SIMD3<Double> = [2, 2, 1], shape: FogShape = FogShape(edge: 0), anisotropy: Double = 0) -> SceneVolume {
        SceneVolume(kind: .fog, size: size, look: VolumeLook(density: density, color: SIMD3(repeating: color), anisotropy: anisotropy), fog: shape)
    }

    private func smoke(_ density: Double, color: Double = 0, glow: Double = 0, size: SIMD3<Double> = [2, 2, 1]) -> SceneVolume {
        // Closed on all sides, so that the box is as full at its walls as in its middle.
        var volume = SceneVolume(kind: .smoke, size: size, look: VolumeLook(density: density, color: SIMD3(repeating: color), anisotropy: 0, glow: glow))
        volume.simulation?.openSides = []
        return volume
    }

    private func tile(_ engine: Engine, _ packet: RenderPacket, side: Int, samples: Int, bounces: Int) throws -> PathTraceTile {
        let settings = PathTracerSettings(samplesPerPixel: samples, maxBounces: bounces, enableDenoiser: false, enableAOVExport: true)
        let plan = PathTraceTilePlan(width: side, height: side, tileSize: 64)
        var made: PathTraceTile?
        if engine == .cpu {
            try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan) { made = $0 }
        } else {
            _ = try tracer().renderTiles(packet: packet, settings: settings, plan: plan) { made = $0 }
        }
        return try XCTUnwrap(made)
    }

    private func picture(_ engine: Engine, _ packet: RenderPacket, side: Int = 24, samples: Int = 64, bounces: Int = 1) throws -> [Float] {
        if engine == .raster {
            return try OffscreenRenderer().renderDiagnosticLinear(packet: packet, width: side, height: side, mode: .none).map(\.x)
        }
        return try tile(engine, packet, side: side, samples: samples, bounces: bounces).beauty.map(\.x)
    }

    private func mean(_ values: [Float]) -> (value: Double, error: Double) {
        let count = Double(values.count), middle = values.reduce(0) { $0 + Double($1) } / count
        let spread = values.reduce(0) { $0 + pow(Double($1) - middle, 2) } / max(1, count - 1)
        return (middle, (spread / count).squareRoot())
    }

    /// Raster within 1 percent and tracers within 3 standard errors, as VOL-02 asks.
    private func check(_ engine: Engine, _ values: [Float], _ expected: Double, _ note: String = "", line: UInt = #line) {
        let found = mean(values)
        let slack = engine == .raster ? expected * 0.01 : 3 * found.error + expected * 1e-4
        XCTAssertEqual(found.value, expected, accuracy: slack, "\(engine) \(note)", line: line)
        if engine != .raster { XCTAssertLessThan(found.error, max(expected * 0.05, 0.005), "\(engine) \(note) is too noisy to tell", line: line) }
    }

    func testLayoutsMatchTheShaders() {
        XCTAssertEqual(MemoryLayout<VolumeMedium>.stride, 224)
        XCTAssertEqual(MemoryLayout<VolumeSet>.stride, 16 + 8 * 224)
        XCTAssertEqual(MemoryLayout<VolumeLightMap>.stride, 96)
    }

    func testLiveViewSharesAFixedNumberOfSteps() throws {
        var stage = Stage()
        for _ in 0..<8 { stage.volume(fog(0.1)) }
        let cache = try OffscreenRenderer().cache
        let binding = try XCTUnwrap(VolumeBinding(packet: stage.packet(), forRender: true, cache: cache))
        for lights in [0, 1, 4, 16] {
            let info = binding.set(interactive: true, lights: lights).info
            XCTAssertLessThanOrEqual(Int(info.x) * (Int(info.y) + Int(info.z) * lights), 360)
            XCTAssertGreaterThan(info.z, 0)
        }
        XCTAssertGreaterThan(binding.work(lights: 16), 60)
    }

    /// No number may decide a loop count beyond its cap, in the shader or in Swift.
    func testStepsStayBoundedForAnyInput() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice()), options = MTLCompileOptions()
        options.mathMode = .safe
        let library = try device.makeLibrary(source: VolumeShaderSource.common + """
        kernel void counts(uint i [[thread_position_in_grid]], device const float* wanted [[buffer(0)]], device uint* out [[buffer(1)]]) {
            out[i * 2u] = smokeCount(wanted[i], 48u);
            out[i * 2u + 1u] = smokeCount(wanted[i], 0xffffffffu);
        }
        """, options: options)
        let wanted: [Float] = [0, -0.0, -5, 1, 1.2, 47.5, 1e9, 1e30, .infinity, -.infinity, .nan, .signalingNaN, .leastNonzeroMagnitude, .greatestFiniteMagnitude]
        let expected = [1, 1, 1, 1, 2, 48, 48, 48, 48, 1, 1, 1, 1, 48]
        XCTAssertEqual(wanted.map { CPUVolumeTracer.count($0, 48) }, expected)
        let pipeline = try device.makeComputePipelineState(function: XCTUnwrap(library.makeFunction(name: "counts")))
        let input = try XCTUnwrap(device.makeBuffer(bytes: wanted, length: wanted.count * 4)), output = try XCTUnwrap(device.makeBuffer(length: wanted.count * 8))
        let command = try XCTUnwrap(device.makeCommandQueue()?.makeCommandBuffer()), encoder = try XCTUnwrap(command.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(input, offset: 0, index: 0)
        encoder.setBuffer(output, offset: 0, index: 1)
        encoder.dispatchThreads(MTLSize(width: wanted.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        let found = output.contents().bindMemory(to: UInt32.self, capacity: wanted.count * 2)
        for i in wanted.indices {
            XCTAssertEqual(Int(found[i * 2]), expected[i], "\(wanted[i])")
            XCTAssertLessThanOrEqual(found[i * 2 + 1], 256, "\(wanted[i])")
        }
    }

    func testExtremeBakesAndSqueezedBoxesStillFinish() throws {
        for bad in [Float16.infinity, .nan, -1] {
            XCTAssertThrowsError(try {
                var writer = try VolumeBake.Writer(dimensions: [8, 8, 8], fps: 24, startFrame: 0, frameCount: 1, inputs: String(repeating: "0", count: 64))
                let cells = [UInt32](repeating: UInt32(bad.bitPattern).littleEndian, count: 512)
                try cells.withUnsafeBytes { try writer.append($0) }
                return try writer.finish()
            }(), "\(bad)")
        }
        // The densest cells a bake can hold, next to empty ones.
        let bake = try VolumeBake.synthetic(dimensions: [8, 8, 8]) { _, q in q.x < 0.5 ? (65_504, 1, 1) : (0, 0, 0) }
        for scale in [SIMD3<Double>(1, 1, 1), [1e-30, 1, 1], [1e-12, 1e12, 1], [0, 1, 1]] {
            var stage = Stage()
            try stage.panel([4, 4], at: [0, 0, -1], color: 0, glow: 1)
            for volume in [smoke(1_000, color: 0.9, glow: 10_000), fog(1_000, color: 0.9, shape: FogShape(falloff: .height, height: 0.001, edge: 1, noise: 1, noiseSize: 0.01))] {
                stage.volume(volume, bake: volume.needsBake ? bake : nil)
                stage.objects[stage.objects.count - 1].transform.scale = scale
            }
            stage.light(LightData(kind: .directional, intensity: 3), from: [0, 5, 0], to: .zero)
            for engine in Engine.allCases {
                let packet = stage.packet()
                // The evaluator names a box that is squeezed flat, and the tracers refuse such a scene.
                if packet.hasBlockingErrors, engine != .raster {
                    XCTAssertThrowsError(try picture(engine, packet, side: 16, samples: 2, bounces: 4), "\(engine) \(scale)")
                    continue
                }
                let pixels = try picture(engine, packet, side: 16, samples: 2, bounces: 4)
                XCTAssertTrue(pixels.allSatisfy(\.isFinite), "\(engine) \(scale)")
            }
        }
    }

    /// Every side thins out on its own side of the picture, and closed ones not at all.
    func testSmokeEndsSoftlyOnlyAtOpenSides() throws {
        let bake = try VolumeBake.synthetic(dimensions: [32, 32, 32]) { _, _ in (1, 0, 0) }, side = 32
        for (open, axis, high) in [(.left, 0, false), (.right, 0, true), (.bottom, 1, false), (.top, 1, true)] as [(GasSettings.Side, Int, Bool)] {
            var stage = Stage(), volume = smoke(2)
            volume.simulation?.openSides = [open]
            stage.width = 2
            try stage.panel([4, 4], at: [0, 0, -1], color: 0, glow: 1)
            stage.volume(volume, bake: bake)
            for engine in Engine.allCases {
                let pixels = try picture(engine, stage.packet(), side: side, samples: 128)
                func edge(_ far: Bool) -> Double {
                    // Rows run from the top of the picture to its bottom.
                    let at = far == (axis == 0) ? side - 1 : 0
                    return (0..<side).reduce(0) { $0 + Double(pixels[axis == 0 ? $1 * side + at : at * side + $1]) } / Double(side)
                }
                XCTAssertGreaterThan(edge(high), 0.9, "\(engine) \(open)")
                XCTAssertEqual(edge(!high), exp(-2), accuracy: 0.03, "\(engine) \(open)")
            }
        }
    }

    /// Sharpening moves smoke between neighbours but adds none, and leaves even smoke alone.
    func testSharpenedCellsHoldAsMuchSmoke() throws {
        let even = VolumeTextures.sharp(try VolumeTextures.values(of: .synthetic(dimensions: [8, 8, 8]) { _, _ in (3, 0.4, 0.8) }, frame: 0), size: [8, 8, 8])
        XCTAssertTrue(even.allSatisfy { abs($0.x - 3) < 1e-4 && abs($0.y - 0.32) < 0.01 && abs($0.z - 0.8) < 0.01 })
        let bake = try VolumeBake.synthetic(dimensions: [8, 9, 10]) { _, q in (simd_length(q - 0.5) < 0.3 ? 5 : 0, q.x > 0.5 ? 1 : 0, 0) }
        let stored = try VolumeTextures.values(of: bake, frame: 0), sharp = VolumeTextures.sharp(stored, size: bake.dimensions)
        XCTAssertEqual(sharp.reduce(0) { $0 + $1.x }, stored.reduce(0) { $0 + $1.x }, accuracy: 0.01)
        XCTAssertGreaterThan(sharp.map(\.x).max() ?? 0, 5)
        XCTAssertTrue(sharp.allSatisfy { $0.x.isFinite })
    }

    /// Uneven cells have to look the same in every picture, along the same smooth curve.
    func testEnginesReadCellsAlike() throws {
        let bake = try VolumeBake.synthetic(dimensions: [8, 8, 8]) { _, q in
            let cell = SIMD3<Int>(q * 8)
            return (cell.z < 5 && (cell.x + cell.y * 2) % 3 == 0 ? 1 : 0, 0, 0)
        }
        var stage = Stage()
        stage.width = 2
        try stage.panel([4, 4], at: [0, 0, -1], color: 0, glow: 1)
        stage.volume(smoke(6), bake: bake)
        let side = 32, packet = stage.packet(), raster = try picture(.raster, packet, side: side)
        XCTAssertGreaterThan(Double(raster.max()! - raster.min()!), 0.1)
        for engine in [Engine.metal, .cpu] {
            let traced = try picture(engine, packet, side: side, samples: 512)
            for block in 0..<64 {
                let places = (0..<16).map { (block / 8 * 4 + $0 / 4) * side + block % 8 * 4 + $0 % 4 }
                let a = places.reduce(0) { $0 + Double(raster[$1]) } / 16, b = places.reduce(0) { $0 + Double(traced[$1]) } / 16
                XCTAssertEqual(a, b, accuracy: 0.03, "\(engine), block \(block)")
            }
        }
    }

    func testSqueezedBoxesGiveFiniteNumbersOrNothing() throws {
        for size in [1, 1e-12, 1e-30, 1e-300, 0, 1e30, 1e300, .infinity, .nan] {
            var world = matrix_identity_double4x4
            world.columns.0.x = size
            let volume = EvaluatedVolume(objectID: ObjectID(), world: world, volume: fog(1, shape: FogShape(edge: 0.5, noise: 1)))
            guard let medium = volume.medium(origin: .zero) else {
                XCTAssertNotEqual(size, 1)
                continue
            }
            for i in 0..<16 { XCTAssertTrue(medium.toBox[i / 4][i % 4].isFinite, "\(size)") }
        }
    }

    func testUniformBoxesLetExponentiallyLittleLightThrough() throws {
        let bake = try VolumeBake.synthetic(dimensions: [8, 8, 8]) { _, _ in (0.5, 0, 0) }
        for density in [0.3, 1.0, 2.5] {
            for baked in [false, true] {
                var stage = Stage()
                try stage.panel([4, 4], at: [0, 0, -1], color: 0, glow: 1)
                stage.volume(baked ? smoke(density * 2) : fog(density), bake: baked ? bake : nil)
                for engine in Engine.allCases {
                    check(engine, try picture(engine, stage.packet()), exp(-density), "density \(density) baked \(baked)")
                }
            }
        }
        // Behind an open side a fifth of the box thins out, which takes away as much as 0.126 metres of it, and up to 0.1 more where it starts early.
        let even = try VolumeBake.synthetic(dimensions: [32, 32, 32]) { _, _ in (0.5, 0, 0) }
        for sides in [[.front], [.front, .back]] as [Set<GasSettings.Side>] {
            var stage = Stage(), volume = smoke(2)
            volume.simulation?.openSides = sides
            try stage.panel([4, 4], at: [0, 0, -1], color: 0, glow: 1)
            stage.volume(volume, bake: even)
            let raster = mean(try picture(.raster, stage.packet())).value, lost = -log(raster), count = Double(sides.count)
            XCTAssertGreaterThan(1 - lost, 0.125 * count)
            XCTAssertLessThan(1 - lost, 0.226 * count)
            for engine in [Engine.metal, .cpu] {
                let found = mean(try picture(engine, stage.packet()))
                XCTAssertEqual(found.value, raster, accuracy: 3 * found.error + 0.01 * raster, "\(engine), \(sides.count) open")
            }
        }
        // Two boxes that overlap by half add up.
        var stage = Stage()
        try stage.panel([4, 4], at: [0, 0, -1], color: 0, glow: 1)
        stage.volume(fog(0.6))
        stage.volume(fog(0.4), at: [0, 0, 0.5])
        for engine in Engine.allCases { check(engine, try picture(engine, stage.packet()), exp(-1), "overlap") }
    }

    func testOpaqueSurfacesHideVolumesAndPassesIgnoreThem() throws {
        var clear = Stage()
        try clear.panel([4, 4], at: [0, 0, 1], glow: 0.7)
        var behind = clear
        behind.volume(fog(3, color: 0.9))
        behind.light(LightData(kind: .directional, intensity: 3), from: [0, 0, -5], to: .zero)
        for engine in Engine.allCases {
            for value in try picture(engine, behind.packet(), side: 16, samples: 8) { XCTAssertEqual(value, 0.7, accuracy: 0.002, "\(engine)") }
        }
        // A box that a wall cuts in half counts only up to the wall.
        var cut = Stage()
        try cut.panel([4, 4], at: .zero, color: 0, glow: 1)
        cut.volume(fog(1.5))
        for engine in Engine.allCases { check(engine, try picture(engine, cut.packet()), exp(-0.75), "cut") }

        var front = clear
        front.volume(fog(1, color: 0.9), at: [0, 0, 2.5])
        for engine in [Engine.metal, .cpu] {
            let a = try tile(engine, clear.packet(), side: 16, samples: 4, bounces: 2), b = try tile(engine, front.packet(), side: 16, samples: 4, bounces: 2)
            XCTAssertEqual(a.normal, b.normal, "\(engine)")
            // The fourth value is the noise of the beauty, which smoke does change.
            XCTAssertEqual(a.albedo.map { SIMD3($0.x, $0.y, $0.z) }, b.albedo.map { SIMD3($0.x, $0.y, $0.z) }, "\(engine)")
            XCTAssertEqual(a.depth, b.depth, "\(engine)")
            for name in ["ObjectID", "MaterialID", "Position"] {
                XCTAssertEqual(a.passes[name]?.map { $0.x.bitPattern }, b.passes[name]?.map { $0.x.bitPattern }, "\(engine) \(name)")
            }
            XCTAssertNotEqual(a.beauty, b.beauty)
        }
    }

    func testVolumesShadeSurfacesForEveryKindOfLight() throws {
        let kinds: [LightData] = [LightData(kind: .directional, intensity: 2), LightData(kind: .point, intensity: 40), LightData(kind: .spot(innerConeDegrees: 20, outerConeDegrees: 40), intensity: 40),
                                  LightData(kind: .area(width: 0.6, height: 0.6), intensity: 40)]
        for (index, data) in kinds.enumerated() {
            for engine in Engine.allCases where engine != .raster || index == 0 {
                var stage = Stage()
                (stage.eye, stage.width) = ([0, 0.8, 3], 0.2)
                try stage.panel([4, 4], at: .zero, floor: true)
                stage.light(data, from: [0, 5, 0], to: .zero)
                let open = mean(try picture(engine, stage.packet(), side: 16, samples: 64))
                stage.volume(fog(0.9, size: [3, 1, 3]), at: [0, 2.5, 0])
                let shaded = mean(try picture(engine, stage.packet(), side: 16, samples: 64))
                XCTAssertGreaterThan(open.value, 0.01, "\(engine) light \(index)")
                XCTAssertEqual(shaded.value / open.value, exp(-0.9), accuracy: 0.015, "\(engine) light \(index)")
            }
        }
    }

    /// Thin mist lit from above. One scattering dominates, so its brightness is known.
    func testScatteringShadowsItselfAndObjectsCutShafts() throws {
        for engine in Engine.allCases {
            var stage = Stage()
            stage.light(LightData(kind: .directional, intensity: 10), from: [0, 5, 0], to: [0, 0, 0.0001])
            stage.volume(fog(0.05, color: 0.5, size: [2, 2, 1]))
            let lit = mean(try picture(engine, stage.packet(), samples: 256))
            let expected = 10 * 0.5 / (4 * Double.pi) * (1 - exp(-0.05)) * exp(-0.05)
            XCTAssertEqual(lit.value, expected, accuracy: expected * 0.03 + 3 * lit.error, "\(engine)")

            // Thick smoke is darker far from the light than near it.
            var thick = stage
            thick.objects.removeLast()
            thick.volume(fog(2, color: 0.5, size: [2, 2, 1]))
            thick.width = 1.8
            let rows = try picture(engine, thick.packet(), samples: 64)
            let top = mean(Array(rows[(24 * 2)..<(24 * 5)])).value, bottom = mean(Array(rows[(24 * 19)..<(24 * 22)])).value
            XCTAssertEqual(bottom / top, exp(-2 * 1.8 * 17 / 24), accuracy: 0.03, "\(engine)")

            // A plate over the right half leaves its shaft dark.
            try stage.panel([1, 3], at: [0.5, 1.5, 0], floor: true)
            stage.width = 1
            let shaft = try picture(engine, stage.packet(), samples: 256)
            func half(_ right: Bool) -> Double { mean(shaft.enumerated().filter { ($0.offset % 24 >= 14) == right && ($0.offset % 24 < 10 || right) }.map(\.element)).value }
            XCTAssertGreaterThan(half(false), expected * 0.8, "\(engine)")
            XCTAssertLessThan(half(true), expected * 0.02, "\(engine)")
        }
    }

    func testShaftsOfEveryKindOfLightInBothTracers() throws {
        for (index, data) in [LightData(kind: .point, intensity: 200), LightData(kind: .spot(innerConeDegrees: 20, outerConeDegrees: 40), intensity: 200), LightData(kind: .area(width: 0.6, height: 0.6), intensity: 200)].enumerated() {
            for engine in [Engine.metal, .cpu] {
                var stage = Stage()
                stage.light(data, from: [0, 5, 0], to: .zero)
                stage.volume(fog(0.2, color: 0.8))
                let open = mean(try picture(engine, stage.packet(), side: 16, samples: 128)).value
                try stage.panel([3, 3], at: [0, 2, 0], floor: true)
                XCTAssertGreaterThan(open, 0.001, "\(engine) \(index)")
                XCTAssertLessThan(mean(try picture(engine, stage.packet(), side: 16, samples: 128)).value, open * 0.01, "\(engine) \(index)")
            }
        }
    }

    /// Light of a box 1 m deep and full of the hottest flames, in the middle of the picture, by adding up thin slices of
    /// what `VolumeMedium` describes: tongues of cooler gas, a black body, and flames that hide part of the light behind them.
    private func flameLight(glow: Double, removed: Double, size: SIMD3<Double>, kelvin: Double, across: Double) -> SIMD3<Double> {
        func lattice(_ x: Int, _ y: Int, _ z: Int, _ away: SIMD3<Double>) -> Double {
            var h = UInt32(x & 1023) &* 0x8da6b343 ^ UInt32(y & 1023) &* 0xd8163841 ^ UInt32(z & 1023) &* 0xcb1ab31f
            h = (h ^ h >> 15) &* 0x2c1b3c6d
            h = (h ^ h >> 12) &* 0x297a2d39
            h ^= h >> 15
            return ((SIMD3(Double(h % 1024), Double(h / 1024 % 1024), Double(h / 1_048_576 % 1024)) / 511.5 - 1) * away).sum()
        }
        func noise(_ p: SIMD3<Double>) -> Double {
            let base = p.rounded(.down), t = p - base, f = t * t * t * (10 - 15 * t + 6 * t * t)
            return (0..<8).reduce(0) { sum, corner in
                let c = SIMD3(corner & 1, corner >> 1 & 1, corner >> 2)
                let w = (0..<3).reduce(1.0) { $0 * (c[$1] == 1 ? f[$1] : 1 - f[$1]) }
                return sum + w * lattice(Int(base.x) + c.x, Int(base.y) + c.y, Int(base.z) + c.z, t - SIMD3<Double>(c))
            }
        }
        /// Two layers of noise, bent by a wave and each turned around the vertical.
        func tongues(_ place: SIMD3<Double>) -> Double {
            let p = place + 0.35 * SIMD3(sin(2.0985 * place.y + place.z), 0, sin(2.0985 * place.y + 1.7))
            func turned(_ angle: Double) -> SIMD3<Double> { [cos(angle) * p.x - sin(angle) * p.z, p.y, sin(angle) * p.x + cos(angle) * p.z] }
            return 0.5 + 0.9 * 5.0.squareRoot() / 3 * (noise(turned(0.6)) + noise(turned(-1.2) * 2 + 17)) / 2.0.squareRoot()
        }
        let hot = SIMD3<Double>(EvaluatedVolume.fireColor(kelvin: kelvin)) * glow, fade = SIMD3<Double>(EvaluatedVolume.fireFade(kelvin: kelvin))
        let wide = size.max() / 44, scale = size / SIMD3(wide, wide * 6.6, wide), slices = 200, rays = 12
        var sum = SIMD3<Double>.zero
        for ray in 0..<rays * rays {
            let at = SIMD2((Double(ray % rays) + 0.5) / Double(rays) - 0.5, (Double(ray / rays) + 0.5) / Double(rays) - 0.5) * across
            for slice in 0..<slices {
                let depth = (Double(slice) + 0.5) / Double(slices), p = SIMD3(at.x / size.x + 0.5, at.y / size.y + 0.5, 1 - depth) * scale
                let t = min(1, max(0, (tongues(p) - 0.25) / 0.5)), rise = min(1, p.y / scale.y / 0.2)
                let warm = 0.45 + 0.55 * (1 - 0.55 * rise * rise * (3 - 2 * rise) * t * t * (3 - 2 * t))
                let color = SIMD3(exp(-fade.x * (1 / warm - 1)), exp(-fade.y * (1 / warm - 1)), exp(-fade.z * (1 / warm - 1)))
                sum += hot * color * exp(-(removed + 10) * depth) / Double(slices * rays * rays)
            }
        }
        return sum
    }

    /// The lower edge of a fire shows no trace of the shape of its source: it is ragged, and more orange than the flames above it.
    func testFlamesDoNotShowTheShapeOfTheirSource() throws {
        let side = 96
        // A little above the floor of the box, and right on it.
        for low in [0.06, 0] { for seconds in [1.0, 2, 4] {
            let bake = try VolumeBake.synthetic(dimensions: [36, 52, 36], frameCount: 97) { _, q in
                let x = (q.x - 0.5) * 1.8, z = (q.z - 0.5) * 1.8
                return x * x + z * z < 0.09 && q.y > low ? (0, 1, 1) : (0, 0, 0)
            }
            var spread: [Double] = [], orange: [Double] = []
            for detail in [0, 0.55] {
                var stage = Stage(), fire = SceneVolume(kind: .fire, size: [1.8, 2.6, 1.8])
                fire.look.flameDetail = detail
                stage.volume(fire, at: [0, 1.3, 0], bake: bake)
                (stage.width, stage.target, stage.eye) = (0.7, [0, 0.35, 0], [0, 0.35, 5])
                let pixels = try OffscreenRenderer().renderDiagnosticLinear(packet: stage.packet(tick: Int64(seconds * Double(TimeClock.ticksPerSecond))), width: side, height: side, mode: .none)
                let bright = Double(pixels.map(\.x).max() ?? 0) * 0.3
                XCTAssertGreaterThan(bright, 0)
                // The lowest bright pixel of each column through the middle of the flame, and the color just above it.
                var ends: [Double] = [], light = SIMD3<Double>.zero
                for x in side * 3 / 8..<side * 5 / 8 {
                    let end = try XCTUnwrap((0..<side).last { Double(pixels[$0 * side + x].x) > bright })
                    ends.append(Double(end))
                    for y in max(0, end - 1)...end { let p = pixels[y * side + x]; light += SIMD3(Double(p.x), Double(p.y), Double(p.z)) }
                }
                let mean = ends.reduce(0, +) / Double(ends.count)
                spread.append((ends.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(ends.count)).squareRoot())
                orange.append(light.y / light.x)
            }
            print(String(format: "EDGE from %.2f, %.0f s, spread %.2f and %.2f pixels, green to red %.3f and %.3f", low, seconds, spread[0], spread[1], orange[0], orange[1]))
            XCTAssertGreaterThan(spread[1], spread[0] + 0.75, "from \(low), \(seconds) s")
            XCTAssertLessThan(orange[1], orange[0] * 0.95, "from \(low), \(seconds) s")
        } }
    }

    /// Flames begin at uneven heights above a flat, wide source. The smoke below them must not stay behind as a gray slab.
    func testNoSlabOfSmokeStaysBelowAFlatFire() throws {
        let side = 96
        var packets: [RenderPacket] = []
        // On the floor of the box, and above it.
        for low in [0, 0.125] {
            let bake = try VolumeBake.synthetic(dimensions: [48, 32, 48]) { _, q in
                abs(q.x - 0.5) < 1 / 6.0 && abs(q.z - 0.5) < 1 / 6.0 && q.y > low && q.y < low + 0.375 ? (1, 1, 1) : (0, 0, 0)
            }
            func stage(_ kind: SceneVolume.Kind, glow: Double, wall: Bool) throws -> Stage {
                var stage = Stage(), volume = SceneVolume(kind: kind, size: [3, 2, 3], look: VolumeLook(density: 3, color: .zero, anisotropy: 0, glow: glow))
                volume.simulation?.openSides = []
                stage.volume(volume, at: [0, 1, 0], bake: bake)
                if wall { try stage.panel([4, 8], at: [0, 1, -2], color: 0, glow: 1) }
                (stage.width, stage.target, stage.eye) = (1, [0, low * 2 + 0.3, 0], [0, low * 2 + 0.3, 5])
                return stage
            }
            func depths(_ values: [Float]) -> [Double] { values.map { -log(max(1e-4, min(1, Double($0)))) } }
            let flames = try OffscreenRenderer().renderDiagnosticLinear(packet: try stage(.fire, glow: 10, wall: false).packet(), width: side, height: side, mode: .none)
            // Tongues leave dim strips between them, and single spots are far brighter than the rest. So what counts as lit goes by the
            // usual brightness of the flames, not by the brightest spot.
            let columns = side / 4..<side * 3 / 4, body = side / 8..<side * 6 / 10, foot = side * 8 / 10
            let usual = body.reduce(0.0) { sum, y in columns.reduce(sum) { $0 + Double(flames[y * side + $1].x) } } / Double(body.count * columns.count)
            XCTAssertGreaterThan(usual, 0)
            let ends = columns.map { x in (0..<side).last { Double(flames[$0 * side + x].x) > usual * 0.3 } }
            for (x, end) in zip(columns, ends) where end == nil {
                let best = (0..<side).max { flames[$0 * side + x].x < flames[$1 * side + x].x } ?? 0
                print(String(format: "SLAB from %.3f, column %d has no flames, brightest %.3f in row %d, usual %.3f", low, x, flames[best * side + x].x, best, usual))
            }
            XCTAssertFalse(ends.contains(nil), "Columns without flames, from \(low)")
            // Smoke of a bake that is not a fire stays as it is, and shows what would be left below the flames.
            var below: [Double] = [], count = 0.0
            for kind in [SceneVolume.Kind.smoke, .fire] {
                // Flames too dark to see, in front of a bright wall.
                let depth = depths(try picture(.raster, try stage(kind, glow: 1e-6, wall: true).packet(), side: side))
                let full = depth[side * 3 / 10 * side + side / 2]
                XCTAssertEqual(full, 3, accuracy: 0.15, "\(kind) above the foot, from \(low)")
                var sum = 0.0
                count = 0
                // From below the flames of each column down to the lower edge of the source.
                for (x, end) in zip(columns, ends) { for y in min(foot, (end ?? -1) + 1)..<foot { sum += depth[y * side + x] / full; count += 1 } }
                below.append(sum / max(1, count))
            }
            XCTAssertGreaterThan(count, Double(side), "Too little room below the flames to tell, from \(low)")
            print(String(format: "SLAB from %.3f, smoke below the flames %.2f, and in a fire %.2f of the smoke above, %.0f pixels", low, below[0], below[1], count))
            XCTAssertGreaterThan(below[0], 0.6, "from \(low)")
            XCTAssertLessThan(below[1], below[0] * 0.5, "from \(low)")
            packets.append(try stage(.fire, glow: 1e-6, wall: true).packet())
        }
        // Every engine shows the same smoke. Metal comes last, because a Mac without ray tracing hardware skips it.
        // Tracers average over each whole pixel and raster looks through its middle, which differs at the steep edge of the smoke. So raster
        // draws eight times as fine, and its pixels are averaged over the same areas.
        let small = 16, fine = 8
        let canvases = try packets.map { packet in
            let pixels = try picture(.raster, packet, side: small * fine)
            return (0..<small * small).map { i in
                (0..<fine * fine).reduce(Float(0)) { $0 + pixels[(i / small * fine + $1 / fine) * small * fine + i % small * fine + $1 % fine] } / Float(fine * fine)
            }
        }
        for engine in [Engine.cpu, .metal] { for (i, packet) in packets.enumerated() {
            let raster = canvases[i], traced = try picture(engine, packet, side: small, samples: engine == .cpu ? 128 : 256)
            for row in small / 2..<small {
                let range = row * small + small / 4..<row * small + small * 3 / 4
                XCTAssertEqual(mean(Array(traced[range])).value, mean(Array(raster[range])).value, accuracy: 0.04, "\(engine) row \(row), source \(i)")
            }
        } }
    }

    /// Tongues are drawn into the flames that a bake holds. They must not put out one side of a fire, from wherever someone looks at it.
    func testNoSideOfAFireGoesDark() throws {
        // A round foot, equally hot all around, a little above the floor.
        let bake = try VolumeBake.synthetic(dimensions: [36, 52, 36], frameCount: 97) { _, q in
            let x = (q.x - 0.5) * 1.8, z = (q.z - 0.5) * 1.8
            return x * x + z * z < 0.09 && q.y > 0.06 ? (0, 1, 1) : (0, 0, 0)
        }
        let offscreen = try OffscreenRenderer(), side = 48
        var worst = 1.0
        for detail in [0, 0.55] {
            var stage = Stage(), fire = SceneVolume(kind: .fire, size: [1.8, 2.6, 1.8])
            fire.look.flameDetail = detail
            stage.volume(fire, at: [0, 1.3, 0], bake: bake)
            (stage.width, stage.target) = (0.7, [0, 0.35, 0])
            for turn in 0..<12 {
                let angle = Double(turn) / 12 * 2 * .pi
                stage.eye = [5 * sin(angle), 0.35, 5 * cos(angle)]
                for seconds in [0.5, 1, 2, 2.5, 3, 4] {
                    let pixels = try offscreen.renderDiagnosticLinear(packet: stage.packet(tick: Int64(seconds * Double(TimeClock.ticksPerSecond))), width: side, height: side, mode: .none)
                    var halves = [0.0, 0.0]
                    for i in pixels.indices { halves[i % side < side / 2 ? 0 : 1] += Double(simd_dot(SIMD3(pixels[i].x, pixels[i].y, pixels[i].z), [0.2126, 0.7152, 0.0722])) }
                    XCTAssertGreaterThan(halves.min()!, 0)
                    let even = halves.min()! / halves.max()!
                    if detail == 0 { XCTAssertGreaterThan(even, 0.97, "The cells are the same all around.") } else {
                        worst = min(worst, even)
                        XCTAssertGreaterThan(even, 0.7, "\(turn * 30) degrees, \(seconds) s")
                    }
                }
            }
        }
        print(String(format: "FOOT darker side against the brighter one, at worst %.2f", worst))
    }

    func testFireGlowsWithItsTemperature() throws {
        let flame = try VolumeBake.synthetic(dimensions: [8, 8, 8]) { _, _ in (0, 1, 1) }
        var stage = Stage()
        var look = smoke(0, glow: 3)
        look.look.temperature = 1_900
        stage.volume(look, bake: flame)
        let color = EvaluatedVolume.fireColor(kelvin: 1_900)
        XCTAssertGreaterThan(color.x, color.y)
        XCTAssertGreaterThan(color.y, color.z)
        XCTAssertEqual(simd_dot(color, [0.2126, 0.7152, 0.0722]), 1, accuracy: 0.02)
        let blue = EvaluatedVolume.fireColor(kelvin: 12_000), fade = EvaluatedVolume.fireFade(kelvin: 1_900)
        XCTAssertGreaterThan(blue.z, blue.x)
        XCTAssertGreaterThan(fade.y, fade.x, "Green has to fade faster than red, or cool flames do not turn red.")
        XCTAssertGreaterThan(fade.x, 5)
        let right = flameLight(glow: 3, removed: 0, size: [2, 2, 1], kelvin: 1_900, across: stage.width).x
        for engine in Engine.allCases {
            XCTAssertEqual(mean(try picture(engine, stage.packet(), side: 16, samples: 64)).value, right, accuracy: 0.03 * right, "\(engine)")
        }
    }

    /// The camera sees these flames only in a mirror, and then only through clear glass. Clear surfaces also show the surroundings, which the
    /// Metal tracer never turns off completely in simple light, so the same picture without flames is taken away from each.
    func testFlamesShowInAMirrorAndThroughClearGlass() throws {
        let flame = try VolumeBake.synthetic(dimensions: [8, 8, 8]) { _, _ in (0, 1, 1) }
        for engine in [Engine.metal, .cpu] {
            func light(_ stage: Stage) throws -> Double {
                var dark = stage
                dark.objects[0].volume?.look.glow = 0
                return try mean(picture(engine, stage.packet(), side: 16, samples: 64, bounces: 6)).value
                    - mean(picture(engine, dark.packet(), side: 16, samples: 64, bounces: 6)).value
            }
            // Tongues look different from each side, so this camera looks straight at the side that the mirror shows.
            var behind = Stage()
            behind.volume(smoke(0, glow: 3), at: [0, 0, 10], bake: flame)
            (behind.eye, behind.target) = ([0, 0, 1], [0, 0, 10])
            var mirror = Stage()
            mirror.volume(smoke(0, glow: 3), at: [0, 0, 10], bake: flame)
            try mirror.panel([2, 2], at: .zero, color: 1)
            mirror.materials[0].metallicFactor = 1
            mirror.materials[0].roughnessFactor = 0
            let straight = try light(behind)
            XCTAssertGreaterThan(straight, 0.1, "\(engine)")
            XCTAssertEqual(try light(mirror), straight, accuracy: 0.05 * straight, "\(engine), in a mirror")

            var window = Stage()
            window.volume(smoke(0, glow: 3), bake: flame)
            let open = try light(window), pane = MeshHandle.cube(size: [2, 2, 0.1])
            let glass = MaterialResource(baseColorFactor: [1, 1, 1, 1], metallicFactor: 0, roughnessFactor: 0, transmissionFactor: 1, ior: 1.5)
            window.meshes.append(pane)
            window.materials.append(glass)
            window.objects.append(SceneObject(name: "Pane", collectionID: window.root, transform: Transform(translation: [0, 0, 2]),
                                              kind: .mesh(.init(meshID: pane.meshID, materialSlots: [glass.id]))))
            // Each of the two sides of clear glass sends about 4 percent back.
            let through = try light(window)
            XCTAssertGreaterThan(through, 0.85 * open, "\(engine), behind clear glass")
            XCTAssertLessThan(through, 1.01 * open, "\(engine), behind clear glass")
        }
    }

    /// Smoke hides part of its own glow, and smoke that overlaps it hides more.
    func testSmokeHidesPartOfTheGlowBehindIt() throws {
        let flame = try VolumeBake.synthetic(dimensions: [8, 8, 8]) { _, _ in (1, 1, 1) }
        for other in [0.0, 0.8] {
            var stage = Stage()
            stage.volume(smoke(1.2, glow: 3), bake: flame)
            if other > 0 { stage.volume(fog(other)) }
            let right = flameLight(glow: 3, removed: 1.2 + other, size: [2, 2, 1], kelvin: 1_900, across: stage.width).x
            for engine in Engine.allCases {
                XCTAssertEqual(mean(try picture(engine, stage.packet(), side: 24, samples: 64)).value, right, accuracy: 0.03 * right, "\(engine), other \(other)")
            }
        }
    }

    @MainActor
    func testLiveViewsShowVolumes() throws {
        var stage = Stage()
        try stage.panel([4, 4], at: [0, 0, -1], color: 0, glow: 0.8)
        stage.volume(fog(1))
        let packet = stage.packet(), side = 32
        let viewport = MetalViewportRenderer(device: MTLCreateSystemDefaultDevice())
        let preview = try viewport.renderCameraPreviewRGBA8(packet: packet, width: side, height: side)
        let final = try OffscreenRenderer().renderRGBA8SRGB(packet: packet, width: side, height: side, samplesPerPixel: 1)
        for (a, b) in zip(preview, final) { XCTAssertEqual(Double(a), Double(b), accuracy: 2) }

        let tracer = try self.tracer(), queue = try XCTUnwrap(tracer.device.makeCommandQueue()), state = MetalPathTracer.ProgressiveViewportState()
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: side, height: side, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .private
        let depth = try XCTUnwrap(tracer.device.makeTexture(descriptor: descriptor))
        for _ in 0..<64 {
            let command = try XCTUnwrap(queue.makeCommandBuffer())
            _ = try tracer.encodeProgressiveViewportStep(commandBuffer: command, state: state, packet: packet, width: side, height: side, depthTarget: depth)
            command.commit()
            command.waitUntilCompleted()
            XCTAssertEqual(command.status, .completed)
        }
        let row = side * 16, shared = try XCTUnwrap(tracer.device.makeBuffer(length: row * side, options: .storageModeShared))
        let command = try XCTUnwrap(queue.makeCommandBuffer()), blit = try XCTUnwrap(command.makeBlitCommandEncoder())
        blit.copy(from: try XCTUnwrap(state.accumBeauty), sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: side, height: side, depth: 1),
                  to: shared, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * side)
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        let pixels = shared.contents().bindMemory(to: SIMD4<Float>.self, capacity: side * side)
        check(.metal, (0..<side * side).map { pixels[$0].x }, 0.8 * exp(-1), "live")
    }

    /// The view an artist looks at, from the first pass to the drawable, with and without smoke and in one band or several.
    @MainActor
    func testTracedLiveViewMatchesTheOffscreenTracer() async throws {
        let tracer = try self.tracer(), side = 48, samples = 256
        // Thick at the bottom right and clear at the top left, so that a missing or misplaced band shows.
        let bake = try VolumeBake.synthetic(dimensions: [16, 16, 8]) { _, place in ((1 + place.x - place.y) / 2, 0, 0) }
        var shown: [[Double]] = []
        for (hasSmoke, bandPixels, bands) in [(false, 256 * 1024, 1), (true, 256 * 1024, 1), (true, 16 * side, 3)] {
            let note = "smoke \(hasSmoke), \(bands) bands"
            var stage = Stage()
            stage.width = 1.6
            try stage.panel([4, 4], at: [0, 0, -1], color: 0, glow: 0.8)
            if hasSmoke { stage.volume(smoke(3), bake: bake) }
            let packet = stage.packet()

            let renderer = MetalViewportRenderer(device: tracer.device)
            let view = MTKView(frame: CGRect(x: 0, y: 0, width: side, height: side), device: tracer.device)
            renderer.attach(to: view)
            view.autoResizeDrawable = false
            view.drawableSize = CGSize(width: side, height: side)
            renderer.isShotPreview = true
            renderer.maxViewportPathTraceSamples = 1
            renderer.shadingMode = .pathTraced
            renderer.pathTraceViewportState.adaptsBands = false
            renderer.pathTraceViewportState.bandPixels = bandPixels
            renderer.currentPacket = packet
            let state = renderer.pathTraceViewportState
            var texture: (any MTLTexture)?
            for _ in 0..<20_000 where state.sampleCount < samples {
                texture = view.currentDrawable?.texture
                view.draw()
                try await Task.sleep(for: .milliseconds(2))
            }
            for _ in 0..<1_000 where state.completed < samples { try await Task.sleep(for: .milliseconds(2)) }
            XCTAssertEqual(state.sampleCount, samples, note)
            XCTAssertEqual(renderer.pathTraceSampleCount, samples, note)

            let live = try read(XCTUnwrap(state.accumBeauty), as: SIMD4<Float>.self, side: side).map(\.x)
            let still = try tile(.metal, packet, side: side, samples: samples, bounces: 3).beauty.map(\.x)
            for (place, (a, b)) in zip(blocks(live, side: side), blocks(still, side: side)).enumerated() {
                let (x, y) = (mean(a), mean(b))
                XCTAssertEqual(x.value, y.value, accuracy: 4 * (x.error + y.error) + 0.02 * y.value, "\(note), block \(place)")
            }

            let screen = try read(XCTUnwrap(texture), as: SIMD4<UInt8>.self, side: side).map { Float($0.y) }
            // The denoiser of final pictures reaches farther and brightens thick smoke beside thin smoke, here from 80 to 97.
            let final = try tracer.renderFrame(packet: packet, width: side, height: side,
                settings: PathTracerSettings(samplesPerPixel: samples, maxBounces: 3, enableDenoiser: false)).rgba8SRGBBytes
            let expected = (0..<side * side).map { Float(final[$0 * 4 + 1]) }
            for (place, (a, b)) in zip(blocks(screen, side: side), blocks(expected, side: side)).enumerated() {
                XCTAssertEqual(mean(a).value, mean(b).value, accuracy: 6, "\(note), on screen, block \(place)")
            }
            let depth = try read(XCTUnwrap(state.aovDepth), as: Float.self, side: side)
            XCTAssertTrue(depth.allSatisfy { $0 > 0 && $0.isFinite }, "\(note), depth")
            shown.append(blocks(screen, side: side).map { mean($0).value })
        }
        XCTAssertGreaterThan(shown[0].min() ?? 0, 100, "Without smoke the panel shows.")
        for smoky in shown.dropFirst() {
            XCTAssertLessThan(smoky[15], shown[0][15] - 20, "Thick smoke hides the panel at the bottom right.")
            XCTAssertGreaterThan(smoky[0], smoky[15] + 20, "It is thin at the top left.")
        }
    }

    /// Sixteen equal squares of a picture, from the top left.
    private func blocks(_ values: [Float], side: Int) -> [[Float]] {
        let size = side / 4
        return (0..<16).map { block in
            (0..<size * size).map { values[(block / 4 * size + $0 / size) * side + block % 4 * size + $0 % size] }
        }
    }

    @MainActor
    private func read<Pixel>(_ texture: any MTLTexture, as type: Pixel.Type, side: Int) throws -> [Pixel] {
        XCTAssertEqual([texture.width, texture.height], [side, side])
        let device = texture.device, row = side * MemoryLayout<Pixel>.stride
        let shared = try XCTUnwrap(device.makeBuffer(length: row * side, options: .storageModeShared))
        let command = try XCTUnwrap(device.makeCommandQueue()?.makeCommandBuffer()), blit = try XCTUnwrap(command.makeBlitCommandEncoder())
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: side, height: side, depth: 1),
                  to: shared, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * side)
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        return Array(UnsafeBufferPointer(start: shared.contents().bindMemory(to: Pixel.self, capacity: side * side), count: side * side))
    }

    /// Scenes without smoke run shaders that hold nothing of it. All of it is behind one switch that only `VolumeShaderSource` turns on.
    func testOrdinaryShadersHoldNothingOfSmoke() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/PolyMetal/Shaders")
        for (name, text) in [("surfaces", ShaderSources.macPolyShadersMSL), ("path tracer", PathTracerShaderSources.pathTracerMSL),
                             ("surfaces file", try String(contentsOf: folder.appendingPathComponent("MacPolyShaders.metal"), encoding: .utf8)),
                             ("path tracer file", try String(contentsOf: folder.appendingPathComponent("MacPolyPathTracer.metal"), encoding: .utf8))] {
            // One entry for each open #if. True and false belong to the switch, nil to any other condition.
            var open: [Bool?] = [], switched = 0
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let word = line.trimmingCharacters(in: .whitespaces)
                if word.hasPrefix("#if") {
                    let ours = word.contains("MACPOLY_VOLUMES")
                    if ours {
                        switched += 1
                        XCTAssertTrue(["#if MACPOLY_VOLUMES", "#ifdef MACPOLY_VOLUMES"].contains(word), "\(name) \(number + 1): \(word)")
                    }
                    open.append(ours ? true : nil)
                } else if word.hasPrefix("#else"), let last = open.popLast() {
                    open.append(last.map { !$0 })
                } else if word.hasPrefix("#endif") {
                    _ = open.popLast()
                } else if !open.contains(true) {
                    XCTAssertFalse(word.lowercased().contains("smoke") || word.contains("MACPOLY_VOLUMES"), "\(name) \(number + 1): \(word)")
                }
            }
            XCTAssertTrue(open.isEmpty, name)
            XCTAssertGreaterThan(switched, 0, "\(name) has no switch, so this test checks nothing")
        }
    }

    /// The first smoke in a view must not hold up the view while its shaders compile.
    func testLiveViewsDoNotWaitForTheirShaders() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        for traced in [false, true] where !traced || device.supportsRaytracing {
            SharedShaders.discard()
            let done = expectation(description: "compiled")
            let start = Date()
            XCTAssertFalse(SharedShaders.volumesAreReady(device: device, traced: traced) { problem in
                XCTAssertNil(problem)
                done.fulfill()
            })
            _ = SharedShaders.volumesAreReady(device: device, traced: traced) { _ in }
            XCTAssertLessThan(Date().timeIntervalSince(start), 0.05, "traced \(traced)")
            wait(for: [done], timeout: 60)
            XCTAssertTrue(SharedShaders.volumesAreReady(device: device, traced: traced) { _ in })
        }
    }

    func testBakesFollowTheTimelineAndHoldTheirEnds() throws {
        // Frames 10 and 11 hold densities of 1 and 2.
        let bake = try VolumeBake.synthetic(dimensions: [8, 8, 8], frameCount: 2, startFrame: 10) { frame, _ in (Double(frame) + 1, 0, 0) }
        var stage = Stage()
        try stage.panel([4, 4], at: [0, 0, -1], color: 0, glow: 1)
        stage.volume(smoke(0.8), bake: bake)
        for (frame, amount) in [(0.0, 1.0), (10, 1), (10.25, 1.25), (10.5, 1.5), (11, 2), (40, 2)] {
            let packet = stage.packet(tick: Int64(frame * Double(TimeClock.ticksPerSecond) / 24))
            for engine in Engine.allCases { check(engine, try picture(engine, packet), exp(-0.8 * amount), "frame \(frame)") }
        }
    }

    func testLookChangesUploadNothingNew() throws {
        let renderer = try OffscreenRenderer()
        let bake = try VolumeBake.synthetic(dimensions: [8, 8, 8]) { _, _ in (1, 0.5, 0.2) }
        var stage = Stage()
        try stage.panel([4, 4], at: [0, 0, -1], color: 0, glow: 1)
        let id = stage.volume(smoke(0.5), bake: bake)
        let first = try renderer.renderDiagnosticLinear(packet: stage.packet(), width: 16, height: 16, mode: .none)
        // The stored frame for the light in the smoke, and the sharpened one for the picture.
        XCTAssertEqual(renderer.cache.volumeTextures.uploads, 2)
        let index = try XCTUnwrap(stage.objects.firstIndex { $0.id == id })
        stage.objects[index].volume?.look = VolumeLook(density: 1, color: [0.2, 0.4, 0.6], glow: 5, temperature: 3_000)
        XCTAssertNotEqual(try renderer.renderDiagnosticLinear(packet: stage.packet(), width: 16, height: 16, mode: .none), first)
        XCTAssertEqual(renderer.cache.volumeTextures.uploads, 2)
    }

    /// Fog has to stand where the lens puts it: wide, shifted, on another sensor or out of focus.
    func testSmokeFollowsTheLensInEveryEngine() throws {
        /// Light that gets through, averaged over 4 x 4 parts of the picture.
        func parts(_ pixels: [Float], _ side: Int) -> [Double] {
            (0..<16).map { part in
                let rows = part / 4 * side / 4..<(part / 4 + 1) * side / 4, columns = part % 4 * side / 4..<(part % 4 + 1) * side / 4
                return rows.flatMap { y in columns.map { Double(pixels[y * side + $0]) } }.reduce(0, +) / Double(rows.count * columns.count)
            }
        }
        func packet(_ lens: CameraData, hasFog: Bool = true) throws -> RenderPacket {
            var stage = Stage()
            (stage.eye, stage.target, stage.lens) = ([0.8, 0.6, 2.6], [0.1, 0, 0], lens)
            try stage.panel([60, 60], at: [0, 0, -1], color: 0, glow: 1)
            if hasFog { stage.volume(fog(2, shape: FogShape(falloff: .height, height: 1, edge: 0.2))) }
            return stage.packet()
        }
        let side = 24
        let plain = CameraData(projection: .perspective(focalLengthMM: 35))
        var wide = CameraData(projection: .perspective(focalLengthMM: 16)), shifted = plain, sensor = plain, flat = CameraData(projection: .orthographic(width: 3))
        wide.optics = CameraOptics(shiftX: -0.2)
        shifted.optics = CameraOptics(shiftX: 0.3, shiftY: -0.2)
        sensor.optics = CameraOptics(sensorWidthMM: 60, sensorHeightMM: 50, fit: .vertical, shiftY: 0.15)
        flat.optics = CameraOptics(shiftX: 0.25, shiftY: 0.1)
        var seen = [[Double]]()
        for (name, lens) in [("plain", plain), ("wide", wide), ("shifted", shifted), ("sensor", sensor), ("flat", flat)] {
            let packet = try packet(lens), quick = parts(try picture(.raster, packet, side: side), side)
            XCTAssertLessThan(quick.min()!, 0.8, "\(name): the fog is in the picture")
            for engine in [Engine.metal, .cpu] {
                let traced = parts(try picture(engine, packet, side: side, samples: 128), side)
                for i in quick.indices { XCTAssertEqual(traced[i], quick[i], accuracy: 0.05, "\(name) \(engine) part \(i)") }
            }
            for other in seen { XCTAssertGreaterThan(zip(other, quick).map { abs($0 - $1) }.max()!, 0.1, "\(name) shows something else than the lenses before") }
            seen.append(quick)
        }

        // An open lens that focuses far in front softens fog. It must not lose, add or move any.
        var open = plain
        open.optics = CameraOptics(focus: CameraFocus(distance: 0.8, fStop: 0.2))
        for hasFog in [true, false] {
            let packet = try packet(open, hasFog: hasFog)
            let metal = parts(try picture(.metal, packet, side: side, samples: 256), side), cpu = parts(try picture(.cpu, packet, side: side, samples: 256), side)
            for i in metal.indices { XCTAssertEqual(metal[i], hasFog ? cpu[i] : 1, accuracy: 0.05, "open lens, part \(i)") }
            if hasFog {
                XCTAssertEqual(metal.reduce(0, +) / 16, seen[0].reduce(0, +) / 16, accuracy: 0.03)
                XCTAssertLessThan(metal.max()! - metal.min()!, seen[0].max()! - seen[0].min()! + 0.02, "Out of focus is softer.")
            }
        }
    }

    /// The cells of a bake are read along a smooth curve for the first ray only. Wherever that ray starts, the smoke stays in its place.
    func testBakedSmokeFollowsTheLensInEveryEngine() throws {
        let bake = try VolumeBake.synthetic(dimensions: [12, 12, 12]) { _, q in (q.x > 0.5 && q.y > 0.5 ? 3 : 0.3, 0, 0) }
        var wide = CameraData(projection: .perspective(focalLengthMM: 16)), flat = CameraData(projection: .orthographic(width: 3))
        wide.optics = CameraOptics(shiftX: -0.2, shiftY: 0.1)
        flat.optics = CameraOptics(shiftX: 0.25, shiftY: 0.1)
        let side = 24
        for (name, lens) in [("wide", wide), ("flat", flat)] {
            var stage = Stage()
            (stage.eye, stage.target, stage.lens) = ([0.8, 0.6, 2.6], [0.1, 0, 0], lens)
            try stage.panel([60, 60], at: [0, 0, -1], color: 0, glow: 1)
            stage.volume(smoke(1), bake: bake)
            func parts(_ engine: Engine) throws -> [Double] {
                let pixels = try picture(engine, stage.packet(), side: side, samples: 128)
                return (0..<16).map { part in
                    (0..<36).reduce(0.0) { $0 + Double(pixels[(part / 4 * 6 + $1 / 6) * side + part % 4 * 6 + $1 % 6]) } / 36
                }
            }
            let quick = try parts(.raster)
            XCTAssertGreaterThan(quick.max()! - quick.min()!, 0.3, "\(name): the smoke is in the picture")
            for engine in [Engine.metal, .cpu] {
                let traced = try parts(engine)
                for i in quick.indices { XCTAssertEqual(traced[i], quick[i], accuracy: 0.05, "\(name) \(engine) part \(i)") }
            }
        }
    }

    func testFogShapesMatchBetweenEngines() throws {
        let shapes = [FogShape(falloff: .height, height: 0.5, edge: 0), FogShape(edge: 0.6), FogShape(edge: 0, noise: 1, noiseSize: 0.4),
                      FogShape(falloff: .height, height: 1, edge: 0.3, noise: 0.7, noiseSize: 0.3, drift: [0.4, 0.1, 0], seed: 9)]
        for (index, shape) in shapes.enumerated() {
            var stage = Stage()
            stage.width = 1.6
            try stage.panel([4, 4], at: [0, 0, -1], color: 0, glow: 1)
            stage.volume(fog(1.5, shape: shape))
            let packet = stage.packet(tick: 5 * TimeClock.ticksPerSecond)
            let medium = try XCTUnwrap(EvaluatedVolume.drawn(in: packet, forRender: true).first?.medium)
            // The exact answer, summed finely in Swift.
            let side = 16
            let expected: [Double] = (0..<side * side).map { i in
                let x = (Double(i % side) + 0.5) / Double(side) * 1.6 - 0.8, y = 0.8 - (Double(i / side) + 0.5) / Double(side) * 1.6
                let sum = (0..<400).reduce(0.0) { $0 + Double(CPUVolumeTracer.fog(medium, SIMD3(Float(x / 2 + 0.5), Float(y / 2 + 0.5), (Float($1) + 0.5) / 400))) }
                return exp(-1.5 * sum / 400)
            }
            let raster = try picture(.raster, packet, side: side)
            for i in expected.indices { XCTAssertEqual(Double(raster[i]), expected[i], accuracy: 0.02, "shape \(index) pixel \(i)") }
            for engine in [Engine.metal, .cpu] { check(engine, try picture(engine, packet, side: side), expected.reduce(0, +) / Double(expected.count), "shape \(index)") }
        }
        // Drift moves the noise. Still fog stays the same.
        for (drift, moves) in [(SIMD3<Double>(1, 0, 0), true), (.zero, false)] {
            var stage = Stage()
            stage.width = 1.6
            try stage.panel([4, 4], at: [0, 0, -1], color: 0, glow: 1)
            stage.volume(fog(1.5, shape: FogShape(edge: 0, noise: 1, noiseSize: 0.4, drift: drift)))
            let a = try picture(.raster, stage.packet()), b = try picture(.raster, stage.packet(tick: TimeClock.ticksPerSecond))
            XCTAssertEqual(a != b, moves)
        }
    }

    /// Fog in the shape of a mesh takes away light by its cells and by its own falloff together.
    func testShapedFogMatchesBetweenEngines() throws {
        let bake = try VolumeBake.synthetic(dimensions: [8, 8, 8]) { _, _ in (0.5, 0, 0) }
        for (shape, share) in [(FogShape(edge: 0, isShaped: true), 1.0), (FogShape(falloff: .height, height: 1, edge: 0, isShaped: true), nil)] as [(FogShape, Double?)] {
            var stage = Stage()
            stage.width = 1.6
            try stage.panel([4, 4], at: [0, 0, -1], color: 0, glow: 1)
            stage.volume(fog(2, shape: shape), bake: bake)
            let side = 16
            let expected = (0..<side * side).map { i -> Double in
                let height = 1.8 - (Double(i / side) + 0.5) / Double(side) * 1.6
                return exp(-2 * 0.5 * (share ?? exp(-height)))
            }
            for engine in Engine.allCases { check(engine, try picture(engine, stage.packet(), side: side), expected.reduce(0, +) / Double(expected.count), "\(shape.falloff)") }
        }
        // Noise and a soft edge each work on the shape, too, and neither may turn it back into a box.
        for (index, shape) in [FogShape(edge: 0.6, isShaped: true), FogShape(edge: 0, noise: 1, noiseSize: 0.4, isShaped: true)].enumerated() {
            var stage = Stage()
            stage.width = 1.6
            try stage.panel([4, 4], at: [0, 0, -1], color: 0, glow: 1)
            stage.volume(fog(3, shape: shape), bake: bake)
            let packet = stage.packet(), side = 16
            let medium = try XCTUnwrap(EvaluatedVolume.drawn(in: packet, forRender: true).first?.medium)
            XCTAssertEqual(medium.cells.w, 2, "shape \(index)")
            let expected: [Double] = (0..<side * side).map { i in
                let x = (Double(i % side) + 0.5) / Double(side) * 1.6 - 0.8, y = 0.8 - (Double(i / side) + 0.5) / Double(side) * 1.6
                let sum = (0..<400).reduce(0.0) { $0 + Double(CPUVolumeTracer.fog(medium, SIMD3(Float(x / 2 + 0.5), Float(y / 2 + 0.5), (Float($1) + 0.5) / 400))) }
                return exp(-3 * 0.5 * sum / 400)
            }
            for engine in Engine.allCases { check(engine, try picture(engine, packet, side: side), expected.reduce(0, +) / Double(expected.count), "shape \(index)") }
        }
        // Without its shape there is nothing to show.
        var bare = Stage()
        bare.volume(fog(2, shape: FogShape(isShaped: true)))
        XCTAssertTrue(EvaluatedVolume.drawn(in: bare.packet(), forRender: true).isEmpty)
    }

    func testOnlyEightVolumesAreDrawnAndUnbakedSmokeIsNot() throws {
        var stage = Stage()
        try stage.panel([4, 4], at: [0, 0, -1], color: 0, glow: 1)
        stage.volume(smoke(5))
        for _ in 0..<9 { stage.volume(fog(0.1)) }
        XCTAssertEqual(EvaluatedVolume.drawn(in: stage.packet(), forRender: true).count, 8)
        for engine in Engine.allCases { check(engine, try picture(engine, stage.packet()), exp(-0.8)) }
    }

    func testScenesWithoutVisibleVolumesKeepTheUsualPipelines() throws {
        var stage = Stage()
        try stage.panel([4, 4], at: [0, 0, -1], glow: 0.4)
        stage.light(LightData(kind: .directional, intensity: 2), from: [1, 3, 5], to: .zero)
        let renderer = try OffscreenRenderer(), queue = try XCTUnwrap(renderer.device.makeCommandQueue())
        func prepared(_ packet: RenderPacket) throws -> Bool {
            let setup = renderer.sceneEncoder.buildLightingAndFrame(packet: packet, width: 8, height: 8, shadingMode: .sceneLit, diagnosticMode: .none,
                                                                    transparentBackground: false, xRay: false, jitterPixels: .zero, forRender: true)
            let buffer = try XCTUnwrap(queue.makeCommandBuffer())
            defer { buffer.commit() }
            return renderer.sceneEncoder.volumes.prepare(commandBuffer: buffer, packet: packet, frame: setup.frame, lights: setup.lights, forRender: true, shadingMode: .sceneLit) != nil
        }
        XCTAssertFalse(try prepared(stage.packet()))
        let before = try renderer.renderRGBA8SRGB(packet: stage.packet(), width: 32, height: 32, samplesPerPixel: 4)
        stage.volume(smoke(3))
        XCTAssertFalse(try prepared(stage.packet()), "Smoke without a bake shows nothing")
        XCTAssertEqual(try renderer.renderRGBA8SRGB(packet: stage.packet(), width: 32, height: 32, samplesPerPixel: 4), before)
        stage.volume(fog(1))
        XCTAssertTrue(try prepared(stage.packet()))
        XCTAssertNotEqual(try renderer.renderRGBA8SRGB(packet: stage.packet(), width: 32, height: 32, samplesPerPixel: 4), before)
    }

    func testFogCoversATransparentBackground() throws {
        var stage = Stage()
        stage.volume(fog(1, color: 0.5))
        let pixels = try OffscreenRenderer().renderRGBA8SRGB(packet: stage.packet(), width: 16, height: 16, samplesPerPixel: 4, transparentBackground: true)
        let covered = Double(pixels[(8 * 16 + 8) * 4 + 3]) / 255, expected: Double = 1 - exp(-1)
        XCTAssertEqual(covered, expected, accuracy: 0.02)
        for engine in [Engine.cpu, .metal] {
            var alpha: [Float] = []
            let settings = PathTracerSettings(samplesPerPixel: 64, maxBounces: 1, enableDenoiser: false)
            let plan = PathTraceTilePlan(width: 16, height: 16, tileSize: 16, transparentBackground: true)
            if engine == .cpu { try CPUPathTracer().renderTiles(packet: stage.packet(), settings: settings, plan: plan) { alpha = $0.beauty.map(\.w) } }
            else { _ = try tracer().renderTiles(packet: stage.packet(), settings: settings, plan: plan) { alpha = $0.beauty.map(\.w) } }
            check(engine, alpha, 1 - exp(-1), "alpha")
        }
    }

    func testLinkedLightsLeaveSmokeDark() throws {
        var stage = Stage()
        let light = stage.light(LightData(kind: .directional, intensity: 10), from: [0, 5, 0], to: [0, 0, 0.0001])
        let volume = stage.volume(fog(1, color: 0.8))
        for reaches in [true, false] {
            let plan = PathTraceTilePlan(width: 16, height: 16, tileSize: 16, transport: .init(links: [LightLink(light: light, receivers: reaches ? [volume] : [])]))
            let settings = PathTracerSettings(samplesPerPixel: 16, maxBounces: 1, enableDenoiser: false)
            var tiles: [PathTraceTile] = []
            try CPUPathTracer().renderTiles(packet: stage.packet(), settings: settings, plan: plan) { tiles.append($0) }
            _ = try tracer().renderTiles(packet: stage.packet(), settings: settings, plan: plan) { tiles.append($0) }
            XCTAssertEqual(tiles.count, 2)
            for tile in tiles { XCTAssertEqual(tile.beauty.contains { $0.x > 0 }, reaches) }
        }
    }

    /// A plume in front of a wall on the left and of nothing on the right.
    private func plume(fire: Bool = false) throws -> Stage {
        let bake = try VolumeBake.synthetic(dimensions: [32, 48, 32]) { _, q in
            let wave = 0.08 * sin(q.y * 14), x = q.x - 0.5 - wave, z = q.z - 0.5 - 0.06 * cos(q.y * 11), wide = 0.12 + 0.22 * q.y
            let core = max(0, 1 - (x * x + z * z) / (wide * wide)) * min(1, (1 - q.y) * 5) * min(1, q.y * 20)
            let lumps = 0.6 + 0.4 * sin(q.x * 31 + q.y * 17) * cos(q.z * 27 - q.y * 23)
            return (core * lumps, max(0, 1 - q.y * 1.4) * core, q.y < 0.6 ? core * core * (1 - q.y / 0.6) : 0)
        }
        var stage = Stage()
        (stage.eye, stage.target, stage.width) = ([0, 1.6, 6], [0, 1.2, 0], 3.4)
        try stage.panel([2, 4], at: [-1, 2, -1.5], color: 0.6)
        try stage.panel([8, 3], at: .zero, floor: true, color: 0.5)
        stage.light(LightData(kind: .directional, intensity: 4), from: [3, 5, 3], to: .zero)
        var volume = smoke(6, color: 0.85, glow: fire ? 12 : 0, size: [1.6, 2.4, 1.6])
        volume.look.anisotropy = 0.2
        stage.volume(volume, at: [0, 1.2, 0], bake: bake)
        return stage
    }

    func testDenoiserOnAndOffInSmoke() throws {
        let packet = try plume(fire: true).packet(), side = 128
        func render(_ samples: Int, denoise: Bool, seedFrom: Int = 0) throws -> PathTraceOutput {
            try tracer().renderFrame(packet: packet, width: side, height: side,
                settings: PathTracerSettings(samplesPerPixel: samples, maxBounces: 3, enableDenoiser: denoise))
        }
        let truth = try render(1_024, denoise: false).rgba8SRGBBytes, off = try render(16, denoise: false), on = try render(16, denoise: true)
        // The wall is behind the left half of the plume, the background behind the right half.
        func error(_ bytes: [UInt8], _ columns: Range<Int>) -> Double {
            var sum = 0.0, count = 0.0
            for y in 20..<70 { for x in columns { for c in 0..<3 {
                let i = (y * side + x) * 4 + c
                sum += pow(Double(bytes[i]) - Double(truth[i]), 2)
                count += 1
            } } }
            return (sum / count).squareRoot()
        }
        for (name, columns) in [("wall", 44..<62), ("background", 66..<84)] {
            let before = error(off.rgba8SRGBBytes, columns), after = error(on.rgba8SRGBBytes, columns)
            print("DENOISE \(name): rms error \(before) off, \(after) on, of 255")
            XCTAssertLessThanOrEqual(after, before * 1.05, name)
        }
        print("TIME metal 128x128 16 samples: \(off.renderTimeMilliseconds) ms")
        guard let folder = ProcessInfo.processInfo.environment["MACPOLY_VOLUME_PICTURES"] else { return }
        let url = URL(fileURLWithPath: folder)
        try on.pngData.write(to: url.appendingPathComponent("metal-denoised.png"))
        try off.pngData.write(to: url.appendingPathComponent("metal-16.png"))
        for (name, fire) in [("smoke", false), ("fire", true)] {
            let packet = try plume(fire: fire).packet()
            let settings = RenderSettings(width: 256, height: 256, samplesPerPixel: 4)
            let raster = try OffscreenRenderer().renderFrame(packet: packet, settings: settings)
            print("TIME raster 256x256 4 samples: \(raster.renderTimeMilliseconds) ms")
            try raster.pngData.write(to: url.appendingPathComponent("raster-\(name).png"))
            try tracer().renderFrame(packet: packet, width: 256, height: 256, settings: PathTracerSettings(samplesPerPixel: 128, maxBounces: 4, enableDenoiser: false))
                .pngData.write(to: url.appendingPathComponent("metal-\(name).png"))
            var tile: PathTraceTile?
            let start = Date()
            try CPUPathTracer().renderTiles(packet: packet, settings: PathTracerSettings(samplesPerPixel: 16, maxBounces: 4, enableDenoiser: false),
                                            plan: PathTraceTilePlan(width: 64, height: 64, tileSize: 64)) { tile = $0 }
            print("TIME cpu 64x64 16 samples: \(Date().timeIntervalSince(start)) s")
            try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: XCTUnwrap(tile).rgba8, width: 64, height: 64, transparentBackground: false)
                .write(to: url.appendingPathComponent("cpu-\(name).png"))
        }
    }

    /// A real bake over a hidden emitter, in a box 2 m wide and 3 m high that stands on the ground.
    private func solved(_ kind: SceneVolume.Kind) throws -> (stage: Stage, bake: VolumeBake) {
        var stage = Stage()
        (stage.eye, stage.target, stage.width) = ([0, 1.5, 6], [0, 1.5, 0], 3)
        let coal = MeshHandle.cube(size: [0.6, 0.4, 0.6])
        stage.meshes.append(coal)
        let source = SceneObject(name: "Coal", collectionID: stage.root, transform: Transform(translation: [0, 0.4, 0]), viewportVisible: false, renderVisible: false,
                                 kind: .mesh(.init(meshID: coal.meshID)))
        stage.objects.append(source)
        var volume = SceneVolume(kind: kind, size: [2, 3, 2])
        volume.simulation?.cells = 32
        volume.simulation?.endFrame = 30
        volume.simulation?.emitters = [GasEmitter(objectID: source.id, for: kind)]
        let id = stage.volume(volume, at: [0, 1.5, 0])
        let bake = try VolumeRun.bake(id, in: stage.document())
        stage.bakes[id] = bake
        return (stage, bake)
    }

    func testRealBakesLetThroughWhatTheirCellsSay() throws {
        for kind in [SceneVolume.Kind.smoke, .fire] {
            var (stage, bake) = try solved(kind)
            let last = stage.objects.count - 1, frame = 24.5, strength = kind == .fire ? 1.5 : 0.4
            stage.objects[last].volume?.look = VolumeLook(density: strength, color: .zero, anisotropy: 0)
            // Closed for the picture only, because gas thins out in front of open sides.
            stage.objects[last].volume?.simulation?.openSides = []
            try stage.panel([4, 4], at: [0, 1.5, -2], color: 0, glow: 1)
            // Straight through the box along z, the middles of the cells add up to the exact integral.
            let size = SIMD3(Int(bake.dimensions.x), Int(bake.dimensions.y), Int(bake.dimensions.z))
            var column = [Double](repeating: 0, count: size.x * size.y)
            for stored in [24, 25] {
                let cells = try VolumeTextures.cells(of: bake, frame: stored)
                for i in cells.indices { column[i % (size.x * size.y)] += 0.5 * Double(Float16(bitPattern: UInt16(truncatingIfNeeded: cells[i]))) * 2 / Double(size.z) }
            }
            let side = 32
            func at(_ cells: [Double], _ x: Double, _ y: Double) -> Double { cells[max(0, min(size.x - 1, Int(x))) + size.x * max(0, min(size.y - 1, Int(y)))] }
            let expected: [Double] = (0..<side * side).map { i in
                let x = (Double(i % side) + 0.5) / Double(side) * 3 - 1.5, y = 1.5 - (Double(i / side) + 0.5) / Double(side) * 3
                guard abs(x) < 1 else { return 1 }
                let u = (x + 1) / 2 * Double(size.x) - 0.5, v = (y + 1.5) / 3 * Double(size.y) - 0.5, a = u.rounded(.down), b = v.rounded(.down)
                let low = at(column, a, b) * (1 - (u - a)) + at(column, a + 1, b) * (u - a)
                let high = at(column, a, b + 1) * (1 - (u - a)) + at(column, a + 1, b + 1) * (u - a)
                return exp(-strength * (low * (1 - (v - b)) + high * (v - b)))
            }
            // Pixels follow a smooth curve through the sharpened cells: a cubic B-spline, which weighs a cell by its distance.
            let sharp = column.indices.map { i -> Double in
                let x = Double(i % size.x), y = Double(i / size.x), share = (Double.pi * Double.pi / 8 - 1) / 2
                return column[i] * (1 + 4 * share) - share * (at(column, x - 1, y) + at(column, x + 1, y) + at(column, x, y - 1) + at(column, x, y + 1))
            }
            func weight(_ distance: Double) -> Double {
                let d = abs(distance)
                return d < 1 ? 2 / 3.0 - d * d + d * d * d / 2 : d < 2 ? pow(2 - d, 3) / 6 : 0
            }
            let curved: [Double] = (0..<side * side).map { i in
                let x = (Double(i % side) + 0.5) / Double(side) * 3 - 1.5, y = 1.5 - (Double(i / side) + 0.5) / Double(side) * 3
                guard abs(x) < 1 else { return 1 }
                let u = (x + 1) / 2 * Double(size.x) - 0.5, v = (y + 1.5) / 3 * Double(size.y) - 0.5
                var sum = 0.0
                for b in -1...2 { for a in -1...2 {
                    let cx = u.rounded(.down) + Double(a), cy = v.rounded(.down) + Double(b)
                    sum += at(sharp, cx, cy) * weight(u - cx) * weight(v - cy)
                } }
                return exp(-strength * max(0, sum))
            }
            XCTAssertLessThan(expected.min() ?? 1, 0.8, "\(kind) is too thin to tell")
            let packet = stage.packet(tick: Int64(frame * Double(TimeClock.ticksPerSecond) / 24))
            let raster = try picture(.raster, packet, side: side)
            for i in curved.indices { XCTAssertEqual(Double(raster[i]), curved[i], accuracy: 0.02, "\(kind) pixel \(i)") }
            // However cells are read, as much light has to get through as they say.
            XCTAssertEqual(mean(raster).value, expected.reduce(0, +) / Double(expected.count), accuracy: 0.01, "\(kind)")
            for engine in [Engine.metal, .cpu] {
                let found = mean(try picture(engine, packet, side: side, samples: 64)), wanted = expected.reduce(0, +) / Double(expected.count)
                // The pixels differ, so their spread overstates the noise. A hundredth is the tighter limit.
                XCTAssertEqual(found.value, wanted, accuracy: 0.01, "\(kind) \(engine)")
            }
            // The first frame of a bake is empty.
            for value in try picture(.raster, stage.packet(), side: side) { XCTAssertEqual(value, 1, accuracy: 0.001) }
        }
    }

    func testRealFireGlowsInEveryEngine() throws {
        var (stage, _) = try solved(.fire)
        let burning = stage.packet(tick: 24 * TimeClock.ticksPerSecond / 24)
        var cold = stage
        cold.objects[cold.objects.count - 1].volume?.look.glow = 0
        for engine in Engine.allCases {
            let bright = mean(try picture(engine, burning, side: 32, samples: 16)).value
            XCTAssertGreaterThan(bright, 0.01, "\(engine)")
            XCTAssertGreaterThan(bright, 3 * mean(try picture(engine, cold.packet(tick: burning.evaluatedTick), side: 32, samples: 16)).value, "\(engine)")
        }
        guard let folder = ProcessInfo.processInfo.environment["MACPOLY_VOLUME_PICTURES"] else { return }
        for (kind, light) in [(SceneVolume.Kind.smoke, false), (.smoke, true), (.fire, false), (.fire, true)] {
            stage = try solved(kind).stage
            if light { stage.background = [0.8, 0.8, 0.8] }
            try stage.panel([3, 4], at: [-1, 2, -1.5], color: 0.6)
            try stage.panel([8, 3], at: .zero, floor: true, color: 0.5)
            stage.light(LightData(kind: .directional, intensity: 4), from: [3, 5, 3], to: .zero)
            let packet = stage.packet(tick: 28 * TimeClock.ticksPerSecond / 24), url = URL(fileURLWithPath: folder)
            try OffscreenRenderer().renderFrame(packet: packet, settings: RenderSettings(width: 256, height: 256, samplesPerPixel: 4)).pngData
                .write(to: url.appendingPathComponent("real-raster-\(kind)\(light ? "-light" : "").png"))
            for denoise in [false, true] {
                try tracer().renderFrame(packet: packet, width: 256, height: 256, settings: PathTracerSettings(samplesPerPixel: 32, maxBounces: 4, enableDenoiser: denoise))
                    .pngData.write(to: url.appendingPathComponent("real-metal-\(kind)\(light ? "-light" : "")\(denoise ? "-denoised" : "").png"))
            }
            guard !light, kind == .smoke else { continue }
            // As large as a window, and wide enough in the path tracer to fill its longest command buffers.
            try OffscreenRenderer().renderFrame(packet: packet, settings: RenderSettings(width: 1440, height: 900, samplesPerPixel: 4)).pngData
                .write(to: url.appendingPathComponent("window-raster-smoke.png"))
            try tracer().renderFrame(packet: packet, width: 480, height: 270, settings: PathTracerSettings(samplesPerPixel: 16, maxBounces: 4, enableDenoiser: true)).pngData
                .write(to: url.appendingPathComponent("window-metal-smoke.png"))
        }
    }

    func testModestFireNeedsFewerSubmissionsWithoutChangingSamples() throws {
        let packet = try plume(fire: true).packet()
        let cache = try OffscreenRenderer().cache
        let binding = try XCTUnwrap(VolumeBinding(packet: packet, forRender: true, cache: cache))
        XCTAssertEqual(binding.work(lights: 1), 1)
        XCTAssertGreaterThan(binding.work(lights: 16), 1)
        let set = binding.set(interactive: false, lights: 1)
        XCTAssertEqual(set.info.y, 128)
        XCTAssertEqual(set.info.z, 48)
    }
}
