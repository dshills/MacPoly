import Metal
@testable import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

/// The quick kernels repeat the shading of the full one. Each feature is traced both ways, and once more by the full kernel with every
/// lamp asked at every step, because the quick way asks one lamp at a time.
final class QuickKernelTests: XCTestCase {
    private let width = 96, height = 64

    /// A ball in the corner of a room.
    private func room(_ ball: MaterialResource, lamps: [(LightData, Transform)], change: (inout DocumentSnapshot) -> Void = { _ in }) throws -> RenderPacket {
        var doc = DocumentSnapshot.makeEmpty(name: "Room")
        let wall = MaterialResource(name: "Wall", baseColorFactor: [0.75, 0.6, 0.5, 1], roughnessFactor: 0.9)
        let cube = MeshHandle.cube(), sphere = try MeshHandle.uvSphere(radius: 0.6, segments: 48, rings: 24)
        doc.meshes = [cube.meshID: cube, sphere.meshID: sphere]
        for m in [wall, ball] { doc.materials[m.id] = m }
        func add(_ name: String, _ place: Transform, _ kind: ObjectKind) -> ObjectID {
            // The same identities every time, because the look of a copy goes by them.
            let id = ObjectID(uuidString: String(format: "00000000-0000-4000-8000-%012X", (doc.objects.count + 1) * 7919))!
            let object = SceneObject(id: id, name: name, collectionID: doc.rootCollectionID, transform: place, kind: kind)
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            return object.id
        }
        for (name, at, size) in [("Floor", SIMD3(0, -0.7, 0), SIMD3(6, 0.2, 6)), ("Back", [0, 1.5, -2], [6, 5, 0.2]), ("Side", [-2, 1.5, 0], [0.2, 5, 6])] as [(String, SIMD3<Double>, SIMD3<Double>)] {
            _ = add(name, Transform(translation: at, scale: size), .mesh(.init(meshID: cube.meshID, materialSlots: [wall.id])))
        }
        _ = add("Ball", Transform(translation: [0, 0, 0]), .mesh(.init(meshID: sphere.meshID, materialSlots: [ball.id])))
        for (i, lamp) in lamps.enumerated() { _ = add("Lamp \(i)", lamp.1, .light(lamp.0)) }
        doc.renderSettings.activeCameraID = add("Camera", CameraMath.cameraWorldTransform(eye: [2.4, 1.3, 3.4], target: [-0.3, 0.1, 0]), .camera(.init()))
        doc.environment.ambientIntensity = 0.15
        change(&doc)
        return SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, aspectRatio: Double(width) / Double(height))
    }

    private func bulb(_ at: SIMD3<Double>, _ power: Double = 6, _ shaping: LightShaping = .standard) -> (LightData, Transform) {
        (LightData(kind: .point, intensity: power, shaping: shaping), Transform(translation: at))
    }

    private func sun(_ pitch: Double, angle: Double = 0.5) -> (LightData, Transform) {
        (LightData(kind: .directional, intensity: 3, shaping: LightShaping(sunAngleDegrees: angle)), Transform(rotation: Quatd(axis: [1, 0, 0], angleRadians: pitch * .pi / 180)))
    }

    /// Average brightness of blocks of 8 x 8 pixels, which hides the grain.
    private func blocks(_ beauty: [SIMD4<Float>]) -> [Float] {
        var out = [Float](repeating: 0, count: width / 8 * (height / 8))
        for (i, v) in beauty.enumerated() { out[(i / width) / 8 * (width / 8) + (i % width) / 8] += min((v.x + v.y + v.z) / 3, 4) / 64 }
        return out
    }

    @discardableResult
    private func check(_ name: String, _ packet: RenderPacket, samples: Int = 512, allowed: Float = 0.05) throws -> [Float] {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        XCTAssertFalse(packet.hasBlockingErrors, name)
        let tracer = try MetalPathTracer(device: device)
        let settings = PathTracerSettings(samplesPerPixel: samples, maxBounces: 6, enableDenoiser: false)
        func whole(quick: Bool) throws -> [Float] {
            tracer.usesQuickKernels = quick
            return blocks(try tracer.cleanedPlanes(packet: packet, width: width, height: height, settings: settings, transparentBackground: false, isCancelled: { false }).beauty)
        }
        let quick = try whole(quick: true), full = try whole(quick: false)
        tracer.asksEveryLamp = true
        let every = try whole(quick: false)
        for (what, other) in [("the full kernel", full), ("every lamp asked", every)] {
            let mean = other.reduce(0, +) / Float(other.count), got = quick.reduce(0, +) / Float(quick.count)
            let apart = (zip(quick, other).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) } / Float(other.count)).squareRoot() / max(mean, 1e-4)
            print("QUICK \(name) against \(what): mean \(got / max(mean, 1e-4)), blocks apart \(apart)")
            XCTAssertGreaterThan(mean, 0.005, name)
            XCTAssertEqual(got / max(mean, 1e-4), 1, accuracy: 0.02, "\(name) against \(what): brightness")
            XCTAssertLessThan(apart, allowed, "\(name) against \(what): places")
        }
        return quick
    }

    private var three: [(LightData, Transform)] { [bulb([1.5, 2, 1.5]), bulb([-1, 1.5, 1.5], 3), sun(-50)] }

    func testSkinDirectLighting() throws {
        var skin = MaterialResource(name: "Skin", baseColorFactor: [0.7, 0.3, 0.24, 1], roughnessFactor: 0.4,
                                    subsurfaceFactor: 0.45)
        skin.skinProfile = .standard
        try check("skin", room(skin, lamps: three), samples: 128)
    }

    func testPlainSurfaces() throws {
        try check("matte", room(MaterialResource(name: "Matte", baseColorFactor: [0.2, 0.5, 0.8, 1], roughnessFactor: 0.8), lamps: three))
        try check("metal", room(MaterialResource(name: "Metal", baseColorFactor: [0.9, 0.7, 0.3, 1], metallicFactor: 1, roughnessFactor: 0.25), lamps: three))
    }

    func testClearAndLayeredSurfaces() throws {
        var glass = MaterialResource(name: "Glass", baseColorFactor: [0.8, 0.95, 0.9, 1], roughnessFactor: 0.05)
        glass.transmissionFactor = 1
        var paint = MaterialResource(name: "Paint", baseColorFactor: [0.7, 0.1, 0.1, 1], roughnessFactor: 0.5)
        paint.clearcoatFactor = 1
        paint.sheenColor = [0.3, 0.3, 0.4]
        var skin = MaterialResource(name: "Skin", baseColorFactor: [0.8, 0.6, 0.5, 1], roughnessFactor: 0.6)
        skin.subsurfaceFactor = 0.7
        for (name, material) in [("glass", glass), ("coat and sheen", paint), ("skin", skin)] {
            for realistic in [false, true] {
                try check("\(name), realistic \(realistic)", room(material, lamps: three) { $0.realisticSurfaces = realistic }, allowed: 0.08)
            }
        }
    }

    /// Sunlight draws lines under water, on what the camera sees and on what that reflects.
    func testLightUnderWater() throws {
        var water = MaterialResource(name: "Water", baseColorFactor: [1, 1, 1, 1], roughnessFactor: 0.02)
        water.transmissionFactor = 1
        water.ior = 1.33
        for strength in [0.0, 1] {
            try check("water \(strength)", room(water, lamps: [sun(-60)]) { $0.environment.waterLight = strength }, allowed: 0.08)
        }
    }

    /// Haze shows the way of the sunlight between the walls and the ball.
    func testSunbeams() throws {
        for realistic in [false, true] {
            func foggy(_ strength: Double) throws -> RenderPacket {
                try room(MaterialResource(name: "Matte", baseColorFactor: [0.2, 0.5, 0.8, 1], roughnessFactor: 0.8), lamps: [sun(-50, angle: 2)]) {
                    $0.realisticSurfaces = realistic
                    $0.environment.atmosphere = AtmosphereSettings(fogDensity: 0.2, fogColor: [0.10, 0.11, 0.13], fogHeightFalloff: 0, fogStartDistance: 0)
                    $0.environment.sunShafts = strength
                }
            }
            let without = try check("haze, realistic \(realistic)", foggy(0)), with = try check("sunbeams, realistic \(realistic)", foggy(1))
            XCTAssertGreaterThan(zip(with, without).map { abs($0 - $1) }.max() ?? 0, 0.01, "Sunbeams show")
        }
    }

    /// The glow of a night sky is stronger on matte things than in mirrors.
    func testANightSky() throws {
        for (name, metal, rough) in [("matte", 0.0, 0.9), ("mirror", 1, 0.05)] {
            for realistic in [false, true] {
                let packet = try room(MaterialResource(name: name, baseColorFactor: [0.8, 0.8, 0.8, 1], metallicFactor: metal, roughnessFactor: rough), lamps: []) {
                    $0.realisticSurfaces = realistic
                    $0.environment.sunSky = SunSky(placement: .angles(elevation: -30, azimuth: 17), starryNight: true)
                }
                XCTAssertGreaterThan(packet.environment.nightLift, 1.5)
                try check("night sky, \(name), realistic \(realistic)", packet, allowed: 0.08)
            }
        }
    }

    /// A sky with a round sun in it. The kernels aim at it, on matte, shiny and thin surfaces, on the first and on later steps.
    func testASkyWithABrightSun() throws {
        let columns = 256, rows = 128, sun = simd_normalize(SIMD3<Float>(0.5, 0.6, 0.6))
        var cells = [Float](repeating: 0.05, count: columns * rows * 4)
        for y in 0..<rows {
            for x in 0..<columns {
                let theta = (Float(y) + 0.5) / Float(rows) * .pi, phi = ((Float(x) + 0.5) / Float(columns) - 0.5) * 2 * .pi
                guard simd_dot(SIMD3(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi)), sun) > cos(Float.pi / 9) else { continue }
                for c in 0..<3 { cells[(y * columns + x) * 4 + c] = 1 }
            }
        }
        let image = PolyCore.ImageResource(name: "Sun.hdr", format: .hdr, width: columns, height: rows,
                                           encodedBytes: try HDRILoader.encodeRadianceHDR(width: columns, height: rows, float32RGBA: cells))
        var leaf = MaterialResource(name: "Leaf", baseColorFactor: [0.4, 0.6, 0.2, 1], roughnessFactor: 0.6)
        leaf.subsurfaceFactor = 0.8
        for ball in [MaterialResource(name: "Metal", baseColorFactor: [0.9, 0.7, 0.3, 1], metallicFactor: 1, roughnessFactor: 0.35), leaf] {
            for realistic in [false, true] {
                try check("sun in the sky, \(ball.name), realistic \(realistic)", room(ball, lamps: []) {
                    $0.realisticSurfaces = realistic
                    $0.images[image.id] = image
                    $0.environment.hdriImageID = image.id
                    $0.environment.ambientIntensity = 1
                    $0.environment.fullSkyLight = true
                }, allowed: 0.08)
            }
        }
    }

    func testCutoutsAndSeeThroughSurfaces() throws {
        var veil = MaterialResource(name: "Veil", baseColorFactor: [0.3, 0.6, 0.9, 0.4], roughnessFactor: 0.8)
        veil.alphaMode = .blend
        try check("see-through", room(veil, lamps: three))
    }

    func testLampsWithASizeAndManyLamps() throws {
        let matte = MaterialResource(name: "Matte", baseColorFactor: [0.6, 0.6, 0.6, 1], roughnessFactor: 0.7)
        try check("large bulbs", room(matte, lamps: [bulb([1.5, 1.6, 1.5], 6, LightShaping(sourceRadius: 0.5)), bulb([-1, 1.5, 1.5], 3, LightShaping(sourceRadius: 0.3))]))
        try check("wide low sun", room(matte, lamps: [sun(-4, angle: 20), bulb([-1, 1.5, 1.5], 1)]))
        try check("fourteen lamps", room(matte, lamps: (0..<14).map { bulb([1.8 * cos(Double($0) * 0.45), 1.8, 1.8 * sin(Double($0) * 0.45)], 1 + Double($0 % 4)) }))
        try check("thirty lamps", room(matte, lamps: (0..<30).map { bulb([1.8 * cos(Double($0) * 0.21), 1.8, 1.8 * sin(Double($0) * 0.21)], 0.5 + Double($0 % 4) / 2) }))
    }

    /// Commands grow and shrink with the time they take, so no picture may depend on their size.
    func testAFinishedPictureIsTheSameForEverySizeOfCommand() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        var water = MaterialResource(name: "Water", baseColorFactor: [1, 1, 1, 1], roughnessFactor: 0.02)
        water.transmissionFactor = 1
        water.ior = 1.33
        for realistic in [false, true] {
            let packet = try room(water, lamps: [sun(-60), bulb([1.5, 2, 1.5])]) { ($0.environment.waterLight, $0.realisticSurfaces) = (1, realistic) }
            let settings = PathTracerSettings(samplesPerPixel: 64, maxBounces: 6, enableDenoiser: true)
            var known: [UInt8]?
            // A tracer keeps buffers from one picture to the next. What another picture left in them must not show either.
            let before = try room(MaterialResource(name: "Matte", baseColorFactor: [0.2, 0.5, 0.8, 1], roughnessFactor: 0.8), lamps: three)
            for (size, used) in [(nil, false), (nil, false), (nil, true), (1500, false), (20_000, true), (200_000, false)] as [(Int?, Bool)] {
                let bytes = try TraceWork.$onlySize.withValue(size) {
                    let tracer = try MetalPathTracer(device: device)
                    if used { _ = try tracer.renderFrame(packet: before, width: 160, height: 104, settings: settings) }
                    return try tracer.renderFrame(packet: packet, width: 160, height: 104, settings: settings).rgba8SRGBBytes
                }
                if let known {
                    let steps = zip(known, bytes).map { abs(Int($0) - Int($1)) }
                    print("QUICK command size \(size ?? 0), used \(used), realistic \(realistic): most \(steps.max() ?? 0) of 255, \(steps.filter { $0 > 0 }.count) of \(steps.count) values")
                    XCTAssertEqual(bytes, known, "Commands of \(size ?? 0), used \(used), realistic \(realistic)")
                } else { known = bytes }
            }
        }
    }

    /// Copies of one material with their own tone, shine and part of the picture or pattern.
    func testCopiesThatDiffer() throws {
        let side = 64
        var dots = Data()
        for i in 0..<side * side { dots += (i % side / 8 + i / side / 8).isMultiple(of: 3) ? [40, 60, 160, 255] : [230, 200, 120, 255] }
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: dots, width: side, height: side, isSRGB: true).get()
        let image = PolyCore.ImageResource(name: "Dots.png", format: .png, width: side, height: side, encodedBytes: png)
        for (name, variety, edit) in [
            ("tone", CopyVariety(tone: 1), { _ in }),
            ("shine", CopyVariety(shine: 1), { ($0.metallicFactor, $0.roughnessFactor) = (1, 0.3) }),
            ("shifted picture", CopyVariety(shift: true), { $0.baseColorTexture = TextureBinding(imageID: image.id) }),
            ("shifted pattern", CopyVariety(shift: true), { $0.surfacePattern = .terrazzo }),
        ] as [(String, CopyVariety, (inout MaterialResource) -> Void)] {
            func packet(_ variety: CopyVariety?) throws -> RenderPacket {
                try room(MaterialResource(name: "Ball", baseColorFactor: [0.6, 0.6, 0.6, 1], roughnessFactor: 0.6), lamps: three) { doc in
                    doc.images[image.id] = image
                    for id in doc.materials.keys {
                        edit(&doc.materials[id]!)
                        doc.materials[id]!.copyVariety = variety
                    }
                }
            }
            let alike = try check("alike before \(name)", packet(nil), allowed: 0.08), varied = try check("copies with \(name)", packet(variety), allowed: 0.08)
            let most = zip(alike, varied).map { abs($0 - $1) }.max() ?? 0
            print("QUICK copies with \(name) change a block by up to \(most)")
            XCTAssertGreaterThan(most, 0.02, "\(name) shows")
        }
    }

    /// Strong lamps over a wet floor. A few bright samples carry much of the light there, and the limit for them must not take it away.
    func testStrongLampsOverAWetFloor() throws {
        let lamps: [(LightData, Transform)] = (0..<10).map { (i: Int) -> (LightData, Transform) in
            let x = Double(i % 5) * 0.9 - 1.6, y = 0.6 + Double(i / 5) * 1.6, z = Double(i % 3) - 1
            return bulb(SIMD3<Double>(x, y, z), 14)
        }
        for metallic in [0.0, 1] {
            let ball = MaterialResource(name: "Ball", baseColorFactor: [0.9, 0.3, 0.6, 1], metallicFactor: metallic, roughnessFactor: 0.2)
            try check("wet floor, metal \(metallic)", room(ball, lamps: lamps) { doc in
                for id in doc.materials.keys where doc.materials[id]!.name == "Wall" { doc.materials[id]!.roughnessFactor = 0.12 }
            }, samples: 2048)
        }
    }

    /// The difference must be grain, which shrinks in longer runs, and not light that is missing.
    func testLongerRunsComeCloser() throws {
        let metal = MaterialResource(name: "Metal", baseColorFactor: [0.9, 0.7, 0.3, 1], metallicFactor: 1, roughnessFactor: 0.25)
        for realistic in [false, true] {
            for samples in [512, 4096] {
                try check("metal, realistic \(realistic), \(samples) samples", room(metal, lamps: three) { $0.realisticSurfaces = realistic }, samples: samples)
            }
        }
    }

    func testCameraInvalidationShortensOnlyTheMovingPreview() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        let tracer = try MetalPathTracer(device: device)
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), frame: 0, quality: .full, aspectRatio: 1)
        let state = MetalPathTracer.ProgressiveViewportState()
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: 64, height: 64, mipmapped: false)
        desc.usage = .renderTarget
        desc.storageMode = .private
        let depth = try XCTUnwrap(device.makeTexture(descriptor: desc))
        for (moving, shot, count, short) in [(false, false, 1, false), (true, false, 1, true),
                                             (false, false, 2, false), (false, true, 1, false), (true, true, 1, false)] {
            if moving { state.lastCameraSignature ^= 1 }
            let command = try XCTUnwrap(queue.makeCommandBuffer())
            let result = try tracer.encodeProgressiveViewportStep(commandBuffer: command, state: state, packet: packet,
                width: 64, height: 64, depthTarget: depth, forRender: shot)
            command.commit()
            command.waitUntilCompleted()
            XCTAssertEqual(command.status, .completed)
            XCTAssertEqual(result.sampleCount, count)
            XCTAssertTrue(result.linearTexture === (short ? state.denoiseB : state.denoiseA))
        }
    }

    func testResetBoundsTheRestOfThePicture() {
        let work = TraceWork(start: 4096)
        for _ in 0..<4 { work.measured(seconds: 0.001, amount: work.size) }
        XCTAssertGreaterThan(work.size, 4096)
        work.backOffAfterReset()
        XCTAssertEqual(work.size, 4096)
        for _ in 0..<4 { work.measured(seconds: 0.001, amount: work.size) }
        XCTAssertEqual(work.size, 4096)
        work.backOffAfterReset()
        XCTAssertEqual(work.rows(width: 256, samples: 2, left: 50), 4)
        let smoke = TraceWork(start: 8192, fixed: true)
        for _ in 0..<6 { smoke.backOffAfterReset() }
        XCTAssertEqual(smoke.size, 2048)
        XCTAssertEqual(TraceWork(start: 8192).size, 8192)
    }

    func testAPictureIsTheSameHoweverTheWorkIsCut() {
        let work = TraceWork(start: 1000)
        XCTAssertEqual(work.rows(width: 100, samples: 2, left: 50), 5)
        XCTAssertEqual(work.rows(width: 5000, samples: 2, left: 50), 1, "Never less than a row")
        work.measured(seconds: 0.001, amount: 1000)
        XCTAssertEqual(work.size, 2000, "Short work may grow")
        work.measured(seconds: 0.001, amount: 10)
        XCTAssertEqual(work.size, 2000, "The small rest of a picture says nothing")
        work.measured(seconds: 0.3, amount: 2000)
        XCTAssertEqual(work.size, 250, "Long work shrinks at once")
        for _ in 0..<40 { work.measured(seconds: 0.001, amount: work.size) }
        XCTAssertEqual(work.size, TraceWork.most)
        let smoke = TraceWork(start: 1000, fixed: true)
        smoke.measured(seconds: 0.001, amount: 1000)
        XCTAssertEqual(smoke.size, 1000)
    }
}
