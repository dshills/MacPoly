import XCTest
import Metal
import os
import simd
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class TransportPassTests: XCTestCase {
    private func tracer() throws -> MetalPathTracer {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Hardware path tracing is unavailable.")
        }
        return try MetalPathTracer(device: device)
    }

    func testDenoisedCheckpointMeasuresFilmOnlyForMissingTiles() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires Metal ray tracing.")
        }
        let tracer = try MetalPathTracer(device: device)
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), frame: 0, quality: .full, aspectRatio: 2)
        let settings = PathTracerSettings(samplesPerPixel: 2, maxBounces: 2, enableDenoiser: true, enableAOVExport: true)
        let plan = PathTraceTilePlan(width: 64, height: 32, tileSize: 32)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let measurements = OSAllocatedUnfairLock(initialState: 0)
        tracer.simulatedFailure = { buffer in
            if buffer.label == "MacPoly.PT.Large" { measurements.withLock { $0 += 1 } }
            return nil
        }
        func render(reused: Int) throws -> ([UInt8], Int) {
            measurements.withLock { $0 = 0 }
            var image = [UInt8]()
            let result = try tracer.renderTiles(packet: packet, settings: settings, plan: plan,
                checkpointDirectory: folder) { image += $0.rgba8 }
            XCTAssertEqual(result.resumedTiles, reused)
            XCTAssertEqual(image.count, 64 * 32 * 4)
            return (image, measurements.withLock { $0 })
        }
        let fresh = try render(reused: 0)
        XCTAssertGreaterThan(fresh.1, 0)
        let cached = try render(reused: 2)
        XCTAssertEqual(cached.0, fresh.0)
        XCTAssertEqual(cached.1, 0, "A complete cache needs no denoiser calibration rays")
        let dir = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("0-32.mptile"))
        let partial = try render(reused: 1)
        XCTAssertEqual(partial.0, fresh.0)
        XCTAssertEqual(partial.1, fresh.1)
    }

    func testTransportCropPreservesPlaneBitsAndOwnsOutput() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is unavailable.") }
        let packet = ShaderPassFixture.packet(try ShaderPassFixture.scene())
        let shader = try ShaderPassProgram(packet: packet, enabled: true)
        let names = PTTransportPasses.names + shader.outputs.map(\.name)
        let passes = try PTTransportPasses(device: device, width: 13, height: 9, enabled: true,
                                            calibrated: false, shader: shader)
        let source = passes.buffer.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        let count = names.count * 13 * 9
        func sample(_ index: Int) -> SIMD4<Float> {
            // IDs may be NaN payloads or signed zero. Check exact bits.
            SIMD4(Float(bitPattern: 0x7fc00000 | UInt32(index)), Float(index), -Float(index), -0.0)
        }
        for i in 0..<count { source[i] = sample(i) }
        let rects = [(0,0,13,9), (0,2,13,4), (3,1,7,5), (12,8,1,1), (0,0,3,9), (5,4,8,5)]
        let copies = rects.map { passes.readback(region: MTLRegionMake2D($0.0, $0.1, $0.2, $0.3)) }
        for i in 0..<count { source[i] = .zero }
        for ((x, y, w, h), copy) in zip(rects, copies) {
            XCTAssertEqual(Set(copy.keys), Set(names))
            for (plane, name) in names.enumerated() {
                let pixels = try XCTUnwrap(copy[name])
                XCTAssertEqual(pixels.count, w * h)
                for (j, pixel) in pixels.enumerated() {
                    let expected = sample((plane * 9 + y + j / w) * 13 + x + j % w)
                    for k in 0..<4 { XCTAssertEqual(pixel[k].bitPattern, expected[k].bitPattern) }
                }
            }
        }
        let off = try PTTransportPasses(device: device, width: 13, height: 9, enabled: false, calibrated: false)
        XCTAssertTrue(off.readback(region: MTLRegionMake2D(0, 0, 13, 9)).isEmpty)
    }

    func testSkinSpreadsDiffuseButPreservesGlossy() throws {
        let renderer = try tracer()
        let card = MeshHandle.cube(size: [0.06, 0.06, 0.02])
        let flag = MeshHandle.cube(size: [0.03, 0.06, 0.0002])
        var scene = DocumentSnapshot.makeEmpty()
        var skin = MaterialResource(name: "Skin", baseColorFactor: [0.6, 0.3, 0.2, 1],
                                    metallicFactor: 0, roughnessFactor: 0.45, subsurfaceFactor: 0.8)
        let black = MaterialResource(name: "Flag", baseColorFactor: [0,0,0,1])
        scene.meshes = [card.meshID: card, flag.meshID: flag]
        scene.materials[black.id] = black
        func add(_ kind: ObjectKind, _ t: Transform) -> ObjectID {
            let item = SceneObject(name: "Item", collectionID: scene.rootCollectionID, transform: t, kind: kind)
            scene.objects[item.id] = item
            scene.objectOrder.append(item.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(item.id)
            return item.id
        }
        // A hard edge at x=0 on a flat card, with the flag out of the center of the camera.
        _ = add(.mesh(.init(meshID: card.meshID, materialSlots: [skin.id])), Transform(translation: [0,0,-0.01]))
        _ = add(.mesh(.init(meshID: flag.meshID, materialSlots: [black.id])), Transform(translation: [0.023,0,0.02]))
        _ = add(.light(.init(kind: .directional, intensity: 3, castsShadows: true, shaping: .init(sunAngleDegrees: 0))),
                CameraMath.cameraWorldTransform(eye: [0.4,0,1], target: .zero))
        scene.renderSettings.activeCameraID = add(.camera(.init(projection: .orthographic(width: 0.032))),
            CameraMath.cameraWorldTransform(eye: [0,0,1], target: .zero))
        scene.environment.ambientIntensity = 0
        func read(_ radius: Double) throws -> (Float, Float, Float) {
            try skin.setSkin(radiusMM: [radius, 0.5, 0.3], mask: false, detail: 1)
            scene.materials[skin.id] = skin
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
            let plan = PathTraceTilePlan(width: 32, height: 32, tileSize: 32, calibrated: true)
            let settings = PathTracerSettings(samplesPerPixel: 64, maxBounces: 2, enableDenoiser: false, enableAOVExport: true)
            var image: PathTraceTile?
            _ = try renderer.renderTiles(packet: packet, settings: settings, plan: plan) { image = $0 }
            func column(_ name: String, _ x: Int) throws -> Float {
                let data = try XCTUnwrap(image?.passes[name])
                var level: Float = 0
                for y in 4..<28 { level += data[32*y + x].x }
                return level / 24
            }
            return try (column("Diffuse", 14), column("Diffuse", 17), column("Glossy", 14))
        }
        let small = try read(0.05), large = try read(4)
        print("Skin diffusion, lit / shadow / glossy", small, large)
        XCTAssertLessThan(large.0, small.0)
        XCTAssertGreaterThan(large.1, small.1 + 0.005)
        XCTAssertGreaterThan(small.2, 0.001)
        XCTAssertEqual(small.2, large.2, accuracy: 0.0001)
    }

    private func sample(_ tracer: MetalPathTracer, light: LightKind = .directional, intensity: Double = 1,
                        distance: Double = 1, emission: Double = 0, ambient: Double = 0,
                        transmission: Double = 0, linked: Bool? = nil, panoramic: Bool = false) throws -> PathTraceTile {
        let mesh = try MeshHandle.buildFromRaw(
            positions: [SIMD3(-1,-1,0), SIMD3(1,-1,0), SIMD3(1,1,0), SIMD3(-1,1,0)],
            faceCornerCounts: [4], faceVertexIndices: [0,1,2,3],
            cornerUVs: [[0,0],[1,0],[1,1],[0,1]]).get().mesh
        let material = MaterialResource(baseColorFactor: [0.5,0.5,0.5,1], metallicFactor: 0, roughnessFactor: 1,
            emissiveFactor: [emission,0,0], transmissionFactor: transmission)
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        let panel = SceneObject(name: "Panel", collectionID: root,
            kind: .mesh(.init(meshID: mesh.meshID,materialSlots: [material.id])))
        let camera = SceneObject(name: "Camera", collectionID: root,
            transform: CameraMath.cameraWorldTransform(eye: [0,0,3],target: .zero),
            kind: .camera(CameraData(projection: .orthographic(width: 0.5))))
        let source = SceneObject(name: "Source", collectionID: root,
            transform: Transform(translation: [0,0,distance]), kind: .light(.init(kind: light, intensity: intensity)))
        scene.meshes[mesh.meshID] = mesh
        scene.materials[material.id] = material
        scene.objects = [panel.id: panel,camera.id: camera,source.id: source]
        scene.objectOrder = [panel.id,camera.id,source.id]
        scene.collections[root]?.objectIDs = [panel.id,camera.id,source.id]
        scene.renderSettings.activeCameraID = camera.id
        scene.environment = EnvironmentSettings(preset: .studio, ambientIntensity: ambient)
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
        let links = linked.map { [LightLink(light: source.id, receivers: $0 ? [panel.id] : [])] } ?? []
        let plan = PathTraceTilePlan(width: 33, height: 33, tileSize: 48, calibrated: true,
                                     transport: .init(panoramic: panoramic, links: links))
        let settings = PathTracerSettings(samplesPerPixel: 8, maxBounces: 3, enableDenoiser: false, enableAOVExport: true)
        var output: PathTraceTile?
        _ = try tracer.renderTiles(packet: packet, settings: settings, plan: plan) { output = $0 }
        let tile = try XCTUnwrap(output)
        let index = tile.width * tile.height / 2
        XCTAssertEqual(try XCTUnwrap(tile.passes["ObjectID"]?[index].x.bitPattern), packet.instances.first?.pickID)
        XCTAssertEqual(try XCTUnwrap(tile.passes["MaterialID"]?[index].x.bitPattern), 1)
        XCTAssertEqual(try XCTUnwrap(tile.passes["Position"]?[index].z), 0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(tile.passes["Vector"]?[index].x), 0, accuracy: 0.001)
        return tile
    }

    // A two-meter room with the eye at its center. The quarter-turn pixel looks
    // at the left wall. A width-eight orthographic near plane would start outside.
    private func panoramaRoom(_ projection: CameraProjection, near: Double = 0.05, far: Double = 1000) -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeEmpty()
        scene.realisticSurfaces = false
        scene.calibratedLighting = false
        scene.environment.fullSkyLight = false
        let root = scene.rootCollectionID, pose = Transform(translation: [2, 3, 4])
        let mesh = MeshHandle.cube(size: [2, 2, 2])
        let paint = MaterialResource(emissiveFactor: [1, 0.5, 0.2])
        let room = SceneObject(name: "Room", collectionID: root, transform: pose,
                               kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [paint.id])))
        let eye = SceneObject(name: "Eye", collectionID: root, transform: pose, kind: .camera(.init(projection: projection, nearClip: near, farClip: far)))
        scene.meshes[mesh.meshID] = mesh
        scene.materials[paint.id] = paint
        scene.objects = [room.id: room, eye.id: eye]
        scene.objectOrder = [room.id, eye.id]
        scene.collections[root]?.objectIDs = scene.objectOrder
        scene.renderSettings.activeCameraID = eye.id
        return scene
    }

    func testPrimaryCameraClippingOnBothTracers() throws {
        let cpu = CPUPathTracer(), gpu = try tracer(), evaluator = SceneEvaluator()
        let settings = PathTracerSettings(samplesPerPixel: 2, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        for projection in [CameraProjection.perspective(focalLengthMM: 100), .orthographic(width: 1)] {
            for pano in [false, true] {
                let plan = PathTraceTilePlan(width: 512, height: 256, cropX: pano ? 128 : 256, cropY: 128,
                                             cropWidth: 1, cropHeight: 1, transparentBackground: true,
                                             transport: .init(panoramic: pano))
                // The wall is one meter away. A near plane at 0.6 catches double offsets.
                for (near, far, visible) in [(0.6, 1.05, true), (1.2, 20.0, false), (0.6, 0.95, false)] {
                    let scene = panoramaRoom(projection, near: near, far: far)
                    let packet = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 2)
                    var a: PathTraceTile?, b: PathTraceTile?
                    try cpu.renderTiles(packet: packet, settings: settings, plan: plan) { a = $0 }
                    try gpu.renderTiles(packet: packet, settings: settings, plan: plan) { b = $0 }
                    for tile in [a, b] {
                        let pixel = try XCTUnwrap(tile?.beauty.first)
                        XCTAssertEqual(pixel.w, visible ? 1 : 0)
                        XCTAssertEqual(pixel.x, visible ? 1 : 0, accuracy: 0.001)
                    }
                }
            }
        }
    }

    func testCPUPanoramaStartsAtEyeAndIgnoresLensBlur() throws {
        let cpu = CPUPathTracer(), evaluator = SceneEvaluator()
        let ortho = CameraProjection.orthographic(width: 8), lens = CameraProjection.perspective(focalLengthMM: 100)
        func hit(_ projection: CameraProjection, _ eye: StereoEye = .mono, aperture: Double = 0,
                 panoramic: Bool = true, near: Double = 0.05) throws -> SIMD4<Float> {
            let packet = evaluator.evaluate(snapshot: panoramaRoom(projection, near: near), frame: 0, quality: .full, aspectRatio: 2)
            let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false,
                                              apertureFStop: aperture, enableAOVExport: true)
            let plan = PathTraceTilePlan(width: 512, height: 256, cropX: panoramic ? 128 : 288, cropY: 128,
                                         cropWidth: 1, cropHeight: 1, transparentBackground: true,
                                         transport: .init(panoramic: panoramic, eye: eye, interocularDistance: 0.2))
            var tile: PathTraceTile?
            try cpu.renderTiles(packet: packet, settings: settings, plan: plan) { tile = $0 }
            return try XCTUnwrap(tile?.passes["Position"]?.first)
        }

        // At most one pixel of jitter in longitude or latitude, 2π/512 radians.
        let center = try hit(lens)
        XCTAssertEqual(center.x, 1, accuracy: 0.00001)
        XCTAssertEqual(center.y, 3, accuracy: 0.013)
        XCTAssertEqual(center.z, 4, accuracy: 0.013)
        XCTAssertEqual(try hit(ortho), center)
        XCTAssertEqual(try hit(lens, aperture: 0.1), center)
        // Both rays start at the eye, so the same clip distance hides the wall.
        XCTAssertEqual(try hit(ortho, near: 1.2), .zero)
        XCTAssertEqual(try hit(lens, near: 1.2), .zero)

        // The baseline turns with longitude. At one meter, 90% of the ±10 cm
        // eye offset remains for a convergence distance of ten meters.
        for (eye, offset) in [(StereoEye.left, Float(0.09)), (.right, -0.09)] {
            let stereo = try hit(lens, eye)
            XCTAssertEqual(stereo.z, center.z + offset, accuracy: 0.001)
            XCTAssertEqual(try hit(ortho, eye), stereo)
            XCTAssertEqual(try hit(lens, eye, aperture: 0.1), stereo)
        }

        // Ordinary projections retain the near-plane offset and thin lens.
        let flat = try hit(ortho, panoramic: false)
        XCTAssertEqual(flat.x, 2.5, accuracy: 0.016)
        XCTAssertEqual(flat.z, 3, accuracy: 0.00001)
        XCTAssertEqual(try hit(ortho, .left, panoramic: false).x, flat.x - 0.0905, accuracy: 0.001)
        XCTAssertEqual(try hit(ortho, .right, panoramic: false).x, flat.x + 0.0905, accuracy: 0.001)
        XCTAssertNotEqual(try hit(lens, panoramic: false), try hit(lens, aperture: 0.1, panoramic: false))
    }

    func testCPUPanoramaCheckpointsRetraceOnlyAffectedProjection() throws {
        let scene = panoramaRoom(.orthographic(width: 8))
        let evaluator = SceneEvaluator(), cpu = CPUPathTracer()
        let packet = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 2)
        let id = try XCTUnwrap(packet.activeCamera.objectID)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        for panoramic in [true, false] {
            let plan = PathTraceTilePlan(width: 512, height: 256, cropX: panoramic ? 128 : 288, cropY: 128,
                                         cropWidth: 1, cropHeight: 1, sourceIdentity: scene.semanticHash(),
                                         transport: .init(panoramic: panoramic))
            for temporal in [true, false] {
                let settings = PathTracerSettings(samplesPerPixel: 2, maxBounces: 1, enableDenoiser: false,
                                                  motionBlurShutter: temporal ? 1 : 0)
                let old = temporal ? "temporal-camera-v1-\(id.uuidString)-v6-cpu-2-false" : "cpu-v6"
                var sample: PathTraceTile?
                try cpu.renderTiles(packet: packet, settings: settings, plan: plan) { sample = $0 }
                let tile = try XCTUnwrap(sample)
                _ = try plan.render(packet: packet, settings: settings, engine: old,
                                    checkpointDirectory: folder, consume: { _ in }, trace: { _ in tile })
                func resume() throws -> Int {
                    if temporal {
                        return try TemporalTransport.render(snapshot: scene, frame: 0, settings: settings, plan: plan,
                            backend: "cpu", evaluator: evaluator, checkpointDirectory: folder, consume: { _ in }) { p, batch, crop, deliver in
                                try cpu.renderTiles(packet: p, settings: batch, plan: crop, consume: deliver)
                            }.resumedTiles
                    }
                    return try cpu.renderTiles(packet: packet, settings: settings, plan: plan,
                                               checkpointDirectory: folder, consume: { _ in }).resumedTiles
                }
                XCTAssertEqual(try resume(), panoramic ? 0 : 1, "temporal=\(temporal), panoramic=\(panoramic)")
                XCTAssertEqual(try resume(), 1)
            }
        }
    }

    func testLinkedLightAndPanorama() throws {
        let renderer = try tracer()
        let on = try sample(renderer, linked: true)
        let off = try sample(renderer, linked: false)
        let panorama = try sample(renderer, linked: true, panoramic: true)
        let center = 33 * 16 + 16
        XCTAssertGreaterThan(on.beauty[center].x,0)
        XCTAssertEqual(off.beauty[center].x, 0)
        XCTAssertEqual(try XCTUnwrap(panorama.passes["ObjectID"]?[0].x.bitPattern),0)
        XCTAssertGreaterThan(try XCTUnwrap(panorama.passes["Direct"]?[center].x),0)
        let camera = SceneEvaluator().evaluate(snapshot: .makeEmpty(), frame: 0).activeCamera
        let left = TransportOptions(eye: .left).ray(uv: [0.5,0.5], camera: camera, origin: .zero,
                                                   direction: camera.forward)
        let right = TransportOptions(eye: .right).ray(uv: [0.5,0.5], camera: camera, origin: .zero,
                                                     direction: camera.forward)
        XCTAssertEqual(simd_distance(left.origin,right.origin),0.064,accuracy: 1e-9)
        let focal = camera.forward * 10
        XCTAssertLessThan(simd_length(simd_cross(focal-left.origin,left.direction)),1e-8)
        XCTAssertLessThan(simd_length(simd_cross(focal-right.origin,right.direction)),1e-8)
        let back = TransportOptions(panoramic: true).ray(uv: [0,0.5], camera: camera, origin: .zero,
                                                        direction: camera.forward)
        XCTAssertLessThan(simd_distance(back.direction,-camera.forward),1e-8)
    }

    // Integrate in q = 1 - cos(angle), where each equal interval covers equal solid angle.
    // Tilt the lamp so rounding a normalized dot product to one cannot hide a broken penumbra.
    private func checkSpotPower(_ backend: String, sample: (EvaluatedLight, [SIMD3<Float>], Bool) throws -> [Float]) throws {
        let axis = simd_normalize(SIMD3<Double>(1, 2, 3)), side = simd_normalize(SIMD3<Double>(2, -1, 0))
        func lamp(_ inner: Double, _ outer: Double, _ direction: SIMD3<Double>) -> EvaluatedLight {
            EvaluatedLight(objectID: ObjectID(), name: "Spot", kind: .spot(innerConeDegrees: inner, outerConeDegrees: outer),
                           worldPosition: .zero, cameraRelativePosition: .zero, worldDirection: direction,
                           linearColor: .one, intensity: 1, range: nil,
                           innerCosine: cos(inner * .pi / 180), outerCosine: cos(outer * .pi / 180),
                           castsShadows: true, viewportVisible: true, renderVisible: true)
        }
        let cones: [(Double, Double)] = [(0, 0.05), (0, 0.15), (0.98, 1), (0.05, 0.05), (1, 1),
                                         (0, 0.255), (0, 0.26), (4.995, 5), (30, 60), (20, 70)]
        for (inner, outer) in cones {
            let light = lamp(inner, outer, axis), label = "\(backend) \(inner)/\(outer)"
            let x = 1 - Double(Float(light.innerCosine)), y = 1 - Double(Float(light.outerCosine))
            func ray(_ q: Double) -> SIMD3<Float> {
                SIMD3<Float>(axis * (1 - q) + side * sqrt(q * (2 - q)))
            }
            let count = 4096, span = 1.125 * y
            var points = (0..<count).map { ray(span * (Double($0) + 0.5) / Double(count)) }
            points += [ray(0), ray((x + y) / 2), ray(span)]
            let values = try sample(light, points, true)
            let watts = values.prefix(count).reduce(0.0) { $0 + Double($1) } * (2 * .pi * span / Double(count))
            XCTAssertEqual(watts, 1, accuracy: 0.001, label)
            XCTAssertEqual(Double(values[count]) * .pi * (x + y), 1, accuracy: 0.00001, label)
            if x < y { XCTAssertEqual(values[count + 1] / values[count], 0.5, accuracy: 0.002, label) }
            XCTAssertEqual(values[count + 2], 0, label)
        }

        // Both zero and a positive sub-resolution angle pack to 1/1. Retain each backend's legacy limit.
        let z = SIMD3<Double>(0, 0, 1)
        for outer in [0.0, 0.01] {
            let values = try sample(lamp(0, outer, z), [[0, 0, 1], [1, 0, 0]], true)
            XCTAssertEqual(values[0], backend == "CPU" ? 0 : 1e6, accuracy: backend == "CPU" ? 0 : 0.25, backend)
            XCTAssertEqual(values[1], 0, backend)
        }
        let legacy = try sample(lamp(0, 0.05, z), [[0, 0, 1], [0.0006, 0, 1]], false)
        if backend != "CPU" { XCTAssertEqual(legacy[1], 1, backend) }
        XCTAssertEqual(legacy[0], backend == "CPU" ? 0.29221353 : 1, accuracy: 0.000001, backend)
    }

    func testCalibratedSpotPowerCPU() throws {
        try checkSpotPower("CPU") { lamp, points, units in
            points.map { LampSample(lamp, at: $0, draw: .zero, calibrated: units)?.flux.x ?? 0 }
        }
    }

    func testCalibratedSpotPowerLiveAndFinal() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw XCTSkip("Metal unavailable.") }
        for (name, source, version) in [("live", VolumeShaderSource.raster(), MTLLanguageVersion.version2_4),
                                        ("final", VolumeShaderSource.tracer(), .version3_1)] {
            let options = MTLCompileOptions()
            options.mathMode = .safe
            options.languageVersion = version
            let library = try device.makeLibrary(source: source + """

            kernel void sampleSpot(device const float3* points [[buffer(0)]], device float* result [[buffer(1)]],
                                   constant float3& axis [[buffer(2)]], constant float4& params [[buffer(3)]],
                                   uint i [[thread_position_in_grid]]) {
                bool units = params.z > 0.0f;
                float power = units ? radiantIntensity(2u, 1.0f, params.xy) : 1.0f;
                result[i] = power * spotFalloff(params.xy, -normalize(points[i]), axis, units, false);
                // Surface and smoke distance floors leave some rays shorter than one.
                if (i == 0) result[uint(params.w)] = spotFalloff(float2(1.0f, 0.99999964f), -0.9999f * axis, axis, true, true);
            }
            """, options: options)
            let pipeline = try device.makeComputePipelineState(function: XCTUnwrap(library.makeFunction(name: "sampleSpot")))
            try checkSpotPower(name) { lamp, points, units in
                var axis = SIMD3<Float>(lamp.worldDirection)
                var params = SIMD4<Float>(Float(lamp.innerCosine), Float(lamp.outerCosine), units ? 1 : 0, Float(points.count))
                let input = try XCTUnwrap(device.makeBuffer(bytes: points, length: points.count * MemoryLayout<SIMD3<Float>>.stride))
                let output = try XCTUnwrap(device.makeBuffer(length: (points.count + 1) * MemoryLayout<Float>.stride, options: .storageModeShared))
                let command = try XCTUnwrap(queue.makeCommandBuffer()), encoder = try XCTUnwrap(command.makeComputeCommandEncoder())
                encoder.setComputePipelineState(pipeline)
                encoder.setBuffer(input, offset: 0, index: 0)
                encoder.setBuffer(output, offset: 0, index: 1)
                encoder.setBytes(&axis, length: MemoryLayout.size(ofValue: axis), index: 2)
                encoder.setBytes(&params, length: MemoryLayout.size(ofValue: params), index: 3)
                encoder.dispatchThreads(MTLSize(width: points.count, height: 1, depth: 1),
                                        threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
                encoder.endEncoding()
                command.commit()
                command.waitUntilCompleted()
                XCTAssertEqual(command.status, .completed, name)
                let values = output.contents().bindMemory(to: Float.self, capacity: points.count + 1)
                XCTAssertEqual(values[points.count], 0, "\(name) clamped ray")
                return Array(UnsafeBufferPointer(start: values, count: points.count))
            }
        }
    }

    func testRadiometricUnitsAndInverseSquareFalloff() throws {
        let renderer = try tracer()
        let cases: [(LightKind,Double,Double)] = [
            (.directional,1,1), (.point,4 * .pi,1), (.point,4 * .pi,2),
            (.area(width: 0.01,height: 0.01),.pi,1),
            (.spot(innerConeDegrees: 30,outerConeDegrees: 60),2 * .pi * (1 - (cos(.pi / 6) + 0.5) / 2),1)
        ]
        for (light,power,distance) in cases {
            let tile = try sample(renderer, light: light, intensity: power, distance: distance)
            let index = tile.width * tile.height / 2
            // At normal incidence α=1 gives D=1/π and G=1. Integrating the
            // single-scatter lobe ∫₀¹ μ/(1+μ) dμ gives albedo 1−ln(2).
            let loss = 1 / (1 - log(2.0)) - 1
            let averageAlbedo = 1 / 2.6
            let tint = 0.04 + 0.96 / 21
            let compensation = 1 + tint * averageAlbedo * loss / (1 - tint * (1 - averageAlbedo))
            let reflected = 0.04 * (1 + tint * loss) / (1 + loss)
            let expected = (0.5 * (1 - reflected) + 0.04 * compensation / 4) / Double.pi / (distance * distance)
            let value = Double(try XCTUnwrap(tile.passes["Direct"]?[index].x))
            XCTAssertEqual(value,expected,accuracy: 0.0002,"\(light)")
        }
    }

    func testLinearPassReconstructionAndUnclippedHighlights() throws {
        let renderer = try tracer()
        let tile = try sample(renderer, emission: 64, ambient: 1, transmission: 0.5)
        XCTAssertEqual(Set(tile.passes.keys),Set(PTTransportPasses.names))
        XCTAssertGreaterThan(try XCTUnwrap(tile.beauty.first?.x), 63)
        var maxError: Float = 0
        var transmitted: Float = 0
        let direct = try XCTUnwrap(tile.passes["Direct"])
        let indirect = try XCTUnwrap(tile.passes["Indirect"])
        let glossy = try XCTUnwrap(tile.passes["Glossy"])
        let diffuse = try XCTUnwrap(tile.passes["Diffuse"])
        let transmission = try XCTUnwrap(tile.passes["Transmission"])
        let emission = try XCTUnwrap(tile.passes["Emission"])
        let volume = try XCTUnwrap(tile.passes["Volume"])
        for i in tile.beauty.indices {
            transmitted += transmission[i].y
            let surface = tile.beauty[i] - emission[i] - volume[i]
            for c in 0..<3 {
                maxError = max(maxError, abs(surface[c] - direct[i][c] - indirect[i][c]))
                maxError = max(maxError, abs(surface[c] - glossy[i][c] - diffuse[i][c] - transmission[i][c]))
                XCTAssertTrue(surface[c].isFinite)
            }
        }
        XCTAssertGreaterThan(transmitted,0)
        XCTAssertLessThan(maxError,0.00005)
    }

    private func window(_ tracer: MetalPathTracer?, slab: Bool = false, bounces: Int = 1,
                        distance: Double = 1, offset: Double = 0, block: Double? = nil,
                        linked: Bool = true, range: Double? = nil, reverse: Bool = false,
                        calibrated: Bool = true, roughness: Double = 0.02, ior: Double = 1.01,
                        exitCosine: Double? = nil, mirror: Bool = false, indirectClamp: Float? = nil,
                        samples: Int = 4, start: Int = 0) throws -> PathTraceTile {
        let pane = try MeshHandle.buildFromRaw(
            positions: [SIMD3(-1,-1,0), SIMD3(1,-1,0), SIMD3(1,1,0), SIMD3(-1,1,0)],
            faceCornerCounts: [4], faceVertexIndices: [0,1,2,3]).get().mesh
        let mesh = slab ? MeshHandle.cube(size: [2,2,0.1]) : pane
        let glass = MaterialResource(baseColorFactor: [0.16,0.36,0.64,1], metallicFactor: mirror ? 1 : 0,
                                     roughnessFactor: roughness, transmissionFactor: mirror ? 0 : 1, ior: ior)
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        let panel = SceneObject(name: "Window", collectionID: root,
            kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [glass.id])))
        let view = exitCosine.map { SIMD3<Double>(sqrt(1-$0*$0),0,-$0)*3 } ?? [0,0,3]
        let camera = SceneObject(name: "Camera", collectionID: root,
            transform: CameraMath.cameraWorldTransform(eye: view,target: .zero),
            kind: .camera(CameraData(projection: .orthographic(width: 0.25))))
        let eye = SIMD3<Double>(offset,0,-distance)
        let transform = CameraMath.cameraWorldTransform(eye: eye, target: eye + [0,0,reverse ? -1 : 1])
        let light: LightData = exitCosine == nil
            ? .init(kind: .area(width: 0.5,height: 0.5), intensity: .pi, range: range)
            : .init(kind: .area(width: 24,height: 1), intensity: 24 * .pi)
        let source = SceneObject(name: "Lamp", collectionID: root, transform: transform, kind: .light(light))
        scene.objects = [panel.id: panel, camera.id: camera, source.id: source]
        scene.objectOrder = [panel.id,camera.id,source.id]
        scene.materials[glass.id] = glass
        scene.meshes[mesh.meshID] = mesh
        if let block {
            let mask = MaterialResource(baseColorFactor: [1,1,1,block], alphaMode: .mask(cutoff: 0.5))
            let card = SceneObject(name: "Flag", collectionID: root, transform: Transform(translation: [0,0,-0.5]),
                kind: .mesh(.init(meshID: pane.meshID, materialSlots: [mask.id])))
            scene.materials[mask.id] = mask
            scene.meshes[pane.meshID] = pane
            scene.objects[card.id] = card
            scene.objectOrder.append(card.id)
        }
        scene.collections[root]?.objectIDs = scene.objectOrder
        scene.renderSettings.activeCameraID = camera.id
        scene.environment = EnvironmentSettings(backgroundColor: .zero, ambientIntensity: 0)
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
        let links = [LightLink(light: source.id, receivers: linked ? [panel.id] : [])]
        let plan = PathTraceTilePlan(width: 24, height: 24, tileSize: 32, sampleStart: start, calibrated: calibrated,
                                     transport: .init(links: links), indirectClamp: indirectClamp)
        let settings = PathTracerSettings(samplesPerPixel: samples, maxBounces: bounces, enableDenoiser: false,
                                          enableAOVExport: true)
        var result: PathTraceTile?
        if let tracer {
            _ = try tracer.renderTiles(packet: packet, settings: settings, plan: plan) { result = $0 }
        } else {
            _ = try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan) { result = $0 }
        }
        return try XCTUnwrap(result)
    }

    func testPortableSpecularRectangleHasBoundedEnergy() throws {
        // At normal incidence an enclosing, uniform rectangle has radiance
        // 4. A perfect conductor returns that value multiplied by its tint.
        let image = try window(nil, distance: -1, reverse: true, mirror: true)
        let glossy = try XCTUnwrap(image.passes["Glossy"])
        let direct = try XCTUnwrap(image.passes["Direct"])
        let expected = SIMD3<Float>(0.16,0.36,0.64) * 4
        for (i, color) in image.beauty.enumerated() {
            for c in 0..<3 {
                XCTAssertEqual(color[c], expected[c], accuracy: 0.0001)
                XCTAssertEqual(glossy[i][c], color[c], accuracy: 0.0001)
                XCTAssertEqual(direct[i][c], color[c], accuracy: 0.0001)
            }
        }
        let satin = try window(nil, distance: -1, reverse: true, roughness: 0.14, mirror: true)
        let red = satin.beauty.map(\.x)
        // With two importance samples the estimates have finite variance:
        // test total reflected energy. The delta mirror above is exact per ray.
        XCTAssertTrue(red.allSatisfy { $0.isFinite && $0 >= 0 })
        let mean = red.reduce(0,+) / Float(red.count)
        XCTAssertLessThanOrEqual(mean, expected.x + 0.001)
        XCTAssertGreaterThan(mean, expected.x * 0.9)
        for tile in [try window(nil, distance: -1, offset: 1, reverse: true, mirror: true),
                     try window(nil, distance: -1, linked: false, reverse: true, mirror: true),
                     try window(nil, distance: -1, range: 0.5, reverse: true, mirror: true)] {
            XCTAssertTrue(tile.beauty.allSatisfy { $0.x == 0 && $0.y == 0 && $0.z == 0 })
        }
    }

    func testIndirectLimitPortable() throws {
        try checkIndirectLimit(nil)
    }

    func testIndirectLimitMetal() throws {
        try checkIndirectLimit(tracer())
    }

    private func checkIndirectLimit(_ renderer: MetalPathTracer?) throws {
        // A single interface sees direct emitter radiance. A second one makes
        // the same lamp indirect. The clamp must preserve RGB ratios and AOVs.
        let direct = try window(renderer)
        let pane = try window(renderer, indirectClamp: 0.25)
        XCTAssertEqual(pane.beauty, direct.beauty)
        let raw = try window(renderer, slab: true, bounces: 2)
        let slab = try window(renderer, slab: true, bounces: 2, indirectClamp: 0.25)
        let mean = slab.beauty.reduce(.zero, +) / Float(slab.beauty.count)
        let original = raw.beauty.reduce(.zero, +) / Float(raw.beauty.count)
        XCTAssertGreaterThan(original.z, 2)
        XCTAssertEqual(mean.x + mean.y + mean.z, 0.75, accuracy: 0.01)
        XCTAssertEqual(mean.x / mean.z, original.x / original.z, accuracy: 0.001)
        XCTAssertEqual(mean.y / mean.z, original.y / original.z, accuracy: 0.001)
        for key in ["Transmission", "Indirect"] {
            let pass = try XCTUnwrap(slab.passes[key])
            for i in pass.indices {
                XCTAssertLessThan(simd_length(SIMD3(pass[i].x,pass[i].y,pass[i].z) - SIMD3(slab.beauty[i].x,slab.beauty[i].y,slab.beauty[i].z)), 0.0001)
            }
        }
        XCTAssertThrowsError(try window(renderer, calibrated: false, indirectClamp: 1))
    }

    func testSecondaryMetalPanelRetainsIndirectEnergyAtClampTen() throws {
        let renderer = try tracer(), profile = try rampFilmProfile()
        var scene = DocumentSnapshot.makeEmpty()
        scene.calibratedLighting = true
        scene.environment = EnvironmentSettings(backgroundColor: .zero, ambientIntensity: 0)
        scene.filmColor = profile

        // Camera between parallel conductors. It sees the near mirror at z=0, then the
        // satin metal at z=2. Only the latter faces the emitting side of the panel.
        let card = try MeshHandle.buildFromRaw(
            positions: [SIMD3(-1,-1,0), SIMD3(1,-1,0), SIMD3(1,1,0), SIMD3(-1,1,0)],
            faceCornerCounts: [4], faceVertexIndices: [0,1,2,3]).get().mesh
        scene.meshes[card.meshID] = card
        func metal(_ name: String, roughness: Double, pose: Transform) {
            let material = MaterialResource(baseColorFactor: [1,1,1,1], metallicFactor: 1, roughnessFactor: roughness)
            let item = SceneObject(name: name, collectionID: scene.rootCollectionID, transform: pose,
                                   kind: .mesh(.init(meshID: card.meshID, materialSlots: [material.id])))
            scene.materials[material.id] = material
            scene.objects[item.id] = item
            scene.objectOrder.append(item.id)
        }
        metal("Mirror", roughness: 0.05, pose: .identity)
        metal("Satin", roughness: 0.26, pose: CameraMath.cameraWorldTransform(eye: [0,0,2], target: [0,0,3]))
        let lamp = SceneObject(name: "Panel", collectionID: scene.rootCollectionID,
            transform: CameraMath.cameraWorldTransform(eye: [0,0,1], target: [0,0,2]),
            kind: .light(.init(kind: .area(width: 4, height: 4), intensity: 16 * .pi)))
        scene.objects[lamp.id] = lamp
        scene.objectOrder.append(lamp.id)
        let root = scene.rootCollectionID, objects = scene.objectOrder
        scene.collections[root]?.objectIDs = objects
        let camera = CameraOverride.lookAt(eye: [0,0,0.5], target: .zero, projection: .orthographic(width: 0.04), aspectRatio: 1)
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, cameraOverride: camera, aspectRatio: 1)
        let plan = PathTraceTilePlan(width: 24, height: 24, tileSize: 32, calibrated: true)
        var settings = PathTracerSettings(samplesPerPixel: 32, maxBounces: 2, enableDenoiser: false,
                                          enableAOVExport: true, sceneGlow: false, bounceLimit: 10)
        func tile() throws -> PathTraceTile {
            var output: PathTraceTile?
            _ = try renderer.renderTiles(packet: packet, settings: settings, plan: plan) { output = $0 }
            return try XCTUnwrap(output)
        }

        // Radiance = 16π/(π × 16) = 1. At normal incidence the inscribed disk subtends
        // atan(2). GGX reflects tan²(θ/2)/(tan²(θ/2) + α²) = 98.8% of its draws into
        // that cone, with α=0.26² and Smith G ≥ 0.995. Allow for the first mirror's
        // finite width and sampling. A uniform panel draw alone peaks at 16/(4πα²)
        // ≈ 279, so clamping those draws to ten discards much of this ordinary light.
        let result = try tile()
        for key in ["Beauty", "Glossy", "Indirect", "Direct"] {
            let pixels = try XCTUnwrap(key == "Beauty" ? result.beauty : result.passes[key])
            let mean = pixels.reduce(.zero, +) / Float(pixels.count)
            for c in 0..<3 {
                if key == "Direct" {
                    XCTAssertEqual(mean[c], 0, accuracy: 0.0001)
                } else {
                    XCTAssertGreaterThan(mean[c], 0.94, key)
                    XCTAssertLessThan(mean[c], 1.03, key)
                }
            }
        }
        // A frame without pass buffers can use the wavefront path.
        settings.enableAOVExport = false
        let frame = try renderer.renderFrame(packet: packet, width: 24, height: 24, settings: settings)
        let white = profile.displayRGBA8([SIMD4<Float>(repeating: 1)], premultiplied: true)
        for c in 0..<3 {
            let sum = stride(from: c, to: frame.rgba8SRGBBytes.count, by: 4).reduce(0) { $0 + Int(frame.rgba8SRGBBytes[$1]) }
            XCTAssertEqual(Double(sum) / (24 * 24), Double(white[c]), accuracy: 2)
        }
        // The cap still applies to both individual estimates, even for this lobe.
        settings.enableAOVExport = true
        settings.bounceLimit = 0.1
        let capped = try tile().beauty
        let mean = capped.reduce(.zero, +) / Float(capped.count)
        XCTAssertGreaterThan(mean.x, 0.08)
        XCTAssertLessThanOrEqual(mean.x, 0.201)
    }

    func testOffAxisHairPreservesCalibratedAreaReflectionInGlass() throws {
        let renderer = try tracer()
        let ior = 1.376, side = 0.2, power = 0.5
        let pane = try MeshHandle.buildFromRaw(
            positions: [[-1,-1,0], [1,-1,0], [1,1,0], [-1,1,0]],
            faceCornerCounts: [4], faceVertexIndices: [0,1,2,3]).get().mesh
        var scene = DocumentSnapshot.makeEmpty()
        scene.calibratedLighting = true
        scene.environment = EnvironmentSettings(backgroundColor: .zero, ambientIntensity: 0)
        scene.meshes[pane.meshID] = pane
        let root = scene.rootCollectionID
        let lamp = SceneObject(name: "Panel", collectionID: root, transform: Transform(translation: [0,0,1]),
            kind: .light(.init(kind: .area(width: side, height: side), intensity: power, castsShadows: true)))
        scene.objects[lamp.id] = lamp
        scene.objectOrder = [lamp.id]
        func addPane(_ material: MaterialResource, at position: SIMD3<Double>) {
            let item = SceneObject(name: material.name, collectionID: root, transform: Transform(translation: position),
                kind: .mesh(.init(meshID: pane.meshID, materialSlots: [material.id])))
            scene.materials[material.id] = material
            scene.objects[item.id] = item
            scene.objectOrder.append(item.id)
        }
        addPane(MaterialResource(name: "Glass", roughnessFactor: 0.033, transmissionFactor: 1, ior: ior), at: .zero)
        let hair = MaterialResource(name: "Hair", hairRoughness: 0.34)
        let camera = CameraOverride.lookAt(eye: [0,0,0.25], target: .zero, projection: .orthographic(width: 0.02), aspectRatio: 1)
        let plan = PathTraceTilePlan(width: 24, height: 24, tileSize: 32, calibrated: true)
        let settings = PathTracerSettings(samplesPerPixel: 2, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        func render() throws -> PathTraceTile {
            let ids = scene.objectOrder
            scene.collections[root]?.objectIDs = ids
            let packet = SceneEvaluator().evaluate(snapshot: scene, quality: .full, cameraOverride: camera, aspectRatio: 1)
            if scene.materials[hair.id] != nil {
                XCTAssertTrue(packet.instances.contains { $0.renderVisible && $0.materialSlots.contains(hair.id) })
                let fiber = try XCTUnwrap(packet.materials[hair.id])
                XCTAssertGreaterThan(fiber.hairRoughness, 0)
                XCTAssertEqual(fiber.alphaMode, .opaque)
            }
            var tile: PathTraceTile?
            _ = try renderer.renderTiles(packet: packet, settings: settings, plan: plan) { tile = $0 }
            return try XCTUnwrap(tile)
        }

        // The whole crop sees normal incidence near the center of the reflected panel.
        // At two samples, uniform lamp draws can recover the mean via a few bright
        // outliers. The median also needs visible-normal sampling to resolve the lobe.
        let amplitude = (ior - 1) / (ior + 1)
        let expected = Float(amplitude * amplitude * power / (.pi * side * side))
        for withHair in [false, true] {
            if withHair { addPane(hair, at: [3,0,0.5]) }
            let tile = try render()
            let direct = try XCTUnwrap(tile.passes["Direct"])
            for (label, pixels) in [("Beauty", tile.beauty), ("Direct", direct)] {
                guard pixels.count == 24 * 24 else { return XCTFail("Incomplete \(label) crop") }
                for c in 0..<3 {
                    let values = pixels.map { $0[c] }.sorted()
                    let context = "\(label)[\(c)] withHair=\(withHair)"
                    XCTAssertEqual(values.reduce(0, +) / Float(values.count), expected, accuracy: 0.05 * expected,
                                   "\(context) mean")
                    XCTAssertEqual(values[values.count / 2], expected, accuracy: 0.05 * expected, "\(context) median")
                }
            }
        }
        // Behind the camera, the flag blocks the reflected light without hiding the pane.
        addPane(MaterialResource(name: "Flag", doubleSided: true), at: [0,0,0.5])
        let blocked = try render()
        XCTAssertTrue(blocked.beauty.allSatisfy { $0.x == 0 && $0.y == 0 && $0.z == 0 })
    }

    func testAreaRadianceSeenThroughGlass() throws {
        try checkWindow(tracer())
    }

    func testEmbeddedAreaPanelAbsorbsOnlyTheGlassBeforeIt() throws {
        let renderer = try tracer(), profile = try rampFilmProfile()
        var scene = DocumentSnapshot.makeEmpty()
        scene.calibratedLighting = true
        scene.environment = EnvironmentSettings(backgroundColor: .zero, ambientIntensity: 0)
        scene.filmColor = profile
        let slab = MeshHandle.cube(size: [2, 2, 2])
        var glass = MaterialResource(baseColorFactor: [1, 0.5, 0.25, 1], roughnessFactor: 0.02, transmissionFactor: 1, ior: 1.01)
        glass.tintDepth = 1
        scene.meshes[slab.meshID] = slab
        scene.materials[glass.id] = glass
        let window = SceneObject(name: "Glass", collectionID: scene.rootCollectionID, transform: Transform(translation: [0, 0, -1]),
                                 kind: .mesh(.init(meshID: slab.meshID, materialSlots: [glass.id])))
        let lamp = SceneObject(name: "Panel", collectionID: scene.rootCollectionID,
                               kind: .light(.init(kind: .area(width: 0.5, height: 0.5), intensity: .pi / 8, castsShadows: true)))
        scene.objects = [window.id: window, lamp.id: lamp]
        scene.objectOrder = [window.id, lamp.id]
        scene.collections[scene.rootCollectionID]?.objectIDs = scene.objectOrder
        let camera = CameraOverride.lookAt(eye: [0, 0, 3], target: .zero, projection: .orthographic(width: 0.25), aspectRatio: 1)
        let plan = PathTraceTilePlan(width: 24, height: 24, tileSize: 32, calibrated: true)
        // Unit depth halves green and quarters blue. Behind the slab the final metre is air.
        let cases: [(Double, SIMD3<Float>)] = [(0.5, [1, sqrt(0.5), 0.5]), (1, [1, 0.5, 0.25]), (3, [1, 0.25, 0.0625])]
        for (distance, tint) in cases {
            scene.objects[lamp.id]?.transform = CameraMath.cameraWorldTransform(eye: [0, 0, -distance], target: .zero)
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, cameraOverride: camera, aspectRatio: 1)
            // Radiance = (π/8)/(π × 0.25). The exit interface cancels the entry's eta² only for the external panel.
            let embedded = distance < 2
            let expected = tint * (embedded ? 0.5 / (1.01 * 1.01) : 0.5)
            var settings = PathTracerSettings(samplesPerPixel: 8, maxBounces: 2, enableDenoiser: false, enableAOVExport: true, sceneGlow: false)
            var output: PathTraceTile?
            _ = try renderer.renderTiles(packet: packet, settings: settings, plan: plan) { output = $0 }
            let tile = try XCTUnwrap(output)
            for key in ["Beauty", "Transmission", embedded ? "Direct" : "Indirect"] {
                let pixels = try XCTUnwrap(key == "Beauty" ? tile.beauty : tile.passes[key])
                let mean = pixels.reduce(.zero, +) / Float(pixels.count)
                for c in 0..<3 {
                    XCTAssertEqual(mean[c], expected[c], accuracy: 0.002, "\(key), panel at \(distance) m, channel \(c)")
                }
            }
            // A frame without tile auditing or pass buffers can take the wavefront path.
            settings.enableAOVExport = false
            let frame = try renderer.renderFrame(packet: packet, width: 24, height: 24, settings: settings)
            let reference = profile.displayRGBA8([SIMD4(expected, 1)], premultiplied: true)
            for c in 0..<3 {
                let sum = stride(from: c, to: frame.rgba8SRGBBytes.count, by: 4).reduce(0) { $0 + Int(frame.rgba8SRGBBytes[$1]) }
                XCTAssertEqual(Double(sum) / (24 * 24), Double(reference[c]), accuracy: 1.5, "Frame, panel at \(distance) m, channel \(c)")
            }
        }
        // Two panels on the same ray must use their own distances, even
        // when a panel ignores shadows. Each light group is measured alone.
        scene.objects[lamp.id] = nil
        scene.objectOrder = [window.id]
        for (i, distance) in [0.5, 1.0].enumerated() {
            var light = LightData(kind: .area(width: 0.5, height: 0.5), intensity: .pi / 8, castsShadows: i == 0)
            light.shaping.group = i == 0 ? "Near" : "Far"
            let object = SceneObject(name: "Panel", collectionID: scene.rootCollectionID,
                                     transform: CameraMath.cameraWorldTransform(eye: [0, 0, -distance], target: .zero),
                                     kind: .light(light))
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
        }
        scene.collections[scene.rootCollectionID]?.objectIDs = scene.objectOrder
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, cameraOverride: camera, aspectRatio: 1)
        let settings = PathTracerSettings(samplesPerPixel: 8, maxBounces: 1, enableDenoiser: false, enableAOVExport: true, sceneGlow: false)
        var output: PathTraceTile?
        _ = try renderer.renderTiles(packet: packet, settings: settings, plan: plan) { output = $0 }
        let tile = try XCTUnwrap(output)
        for (i, key) in ["Combined_Near", "Combined_Far"].enumerated() {
            let pixels = try XCTUnwrap(tile.passes[key])
            let mean = pixels.reduce(.zero, +) / Float(pixels.count)
            let expected = cases[i].1 * (0.5 / (1.01 * 1.01))
            for c in 0..<3 { XCTAssertEqual(mean[c], expected[c], accuracy: 0.002, key) }
        }
    }

    func testPortableAreaRadianceSeenThroughGlass() throws {
        try checkWindow(nil)
    }

    func testPortableStratifiedFresnel() throws {
        try checkStratifiedFresnel(nil)
    }

    func testMetalStratifiedFresnel() throws {
        try checkStratifiedFresnel(tracer())
    }

    func testPortableTintedRoughTransmission() throws {
        try checkTintedRoughTransmission(nil)
    }

    func testMetalTintedRoughTransmission() throws {
        try checkTintedRoughTransmission(tracer())
    }

    private func checkTintedRoughTransmission(_ renderer: MetalPathTracer?) throws {
        // The tiny continuous lobe sees an almost uniform emitter. The
        // reflected branch now receives more samples than the 4% Fresnel
        // energy, but expected transmission must still carry 96%.
        let pane = try window(renderer, roughness: 0.05, ior: 1.5, samples: 256)
        let pass = try XCTUnwrap(pane.passes["Transmission"])
        let mean = pass.reduce(.zero,+) / Float(pass.count)
        let expected = SIMD3<Float>(0.4, 0.6, 0.8) * (4 * 0.96 / 2.25)
        for channel in 0..<3 {
            XCTAssertEqual(mean[channel], expected[channel], accuracy: 0.005)
        }
    }

    private func checkStratifiedFresnel(_ renderer: MetalPathTracer?) throws {
        // At normal incidence Fresnel reflects 4% for IOR 1.5. In a complete
        // 256-stratum block each pixel must transmit either 245 or 246 rays.
        // The blue-channel radiance per transmitted ray is 4 * 0.8 / 1.5².
        let perRay: Float = 4 * 0.8 / 2.25
        for start in [0, 256] {
            let pane = try window(renderer, ior: 1.5, samples: 256, start: start)
            let pass = try XCTUnwrap(pane.passes["Transmission"])
            let counts = pass.map { $0.z * 256 / perRay }
            XCTAssertEqual(counts.count, 24*24)
            XCTAssertTrue(counts.allSatisfy { abs($0.rounded() - $0) < 0.15 && (245...246).contains(Int($0.rounded())) })
        }
    }

    private func checkWindow(_ renderer: MetalPathTracer?) throws {
        // Radiance π W / (π × 0.25 m²) = 4. Fresnel reflection probability
        // at 1.01 IOR is below 0.003% per interface. Average over all pixels.
        func mean(_ pixels: [SIMD4<Float>]) -> SIMD4<Float> {
            pixels.reduce(.zero,+) / Float(pixels.count)
        }
        let pane = try window(renderer)
        let slab = try window(renderer, slab: true, bounces: 2)
        let far = try window(renderer, distance: 4, block: 0)
        for (tile, path) in [(pane,"Direct"), (far,"Direct"), (slab,"Indirect")] {
            let beauty = mean(tile.beauty)
            let pass = mean(try XCTUnwrap(tile.passes[path]))
            let transmission = mean(try XCTUnwrap(tile.passes["Transmission"]))
            let glossy = mean(try XCTUnwrap(tile.passes["Glossy"]))
            for c in 0..<3 {
                let tint: Float = [0.4,0.6,0.8][c]
                let expected = path == "Direct" ? 4*tint/(1.01*1.01) : 4*tint*tint
                XCTAssertEqual(beauty[c], expected, accuracy: 0.01)
                XCTAssertEqual(beauty[c], pass[c], accuracy: 0.0001)
                XCTAssertEqual(beauty[c], transmission[c], accuracy: 0.0001)
                XCTAssertEqual(glossy[c], 0, accuracy: 0.0001)
            }
        }
        // A finite rectangle covers a smaller share of the transmission lobe
        // when the surface broadens at a fixed index of refraction.
        let smooth = try window(renderer, distance: 3, ior: 1.5)
        let frosted = try window(renderer, distance: 3, roughness: 0.9, ior: 1.5)
        XCTAssertGreaterThan(mean(smooth.beauty).z, 1)
        XCTAssertLessThan(mean(frosted.beauty).z, 0.5)
        // Look out from inside a second scene with a one-radiance panel.
        // At cos(i)=3/4, Snell gives cos(t)=1/8. The two amplitude ratios
        // have magnitudes 4/5 and 3/5, so half the power is transmitted.
        let edge = try window(renderer, distance: -1, reverse: true, ior: 1.5, exitCosine: 0.75)
        XCTAssertEqual(mean(edge.beauty).x, 0.4 * 2.25 * 0.5, accuracy: 0.04)
        let internalReflection = try window(renderer, distance: -1, reverse: true, ior: 1.5, exitCosine: 0.72)
        XCTAssertEqual(mean(internalReflection.beauty).z, 0, accuracy: 0.00001)
        // Passing through clear glass uses up no bounces, so one is enough for both sides of a slab.
        XCTAssertEqual(mean(try window(renderer, slab: true).beauty).x, 4 * 0.4 * 0.4, accuracy: 0.01)
        for dark in try [window(renderer, offset: 1),
                         window(renderer, block: 1), window(renderer, linked: false),
                         window(renderer, range: 0.25), window(renderer, reverse: true),
                         window(renderer, calibrated: false)] {
            XCTAssertEqual(mean(dark.beauty).x, 0, accuracy: 0.00001)
        }
    }
}
