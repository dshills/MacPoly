import Foundation
import PolyCore
import PolyEvaluation
import PolyJobs
import PolyMetal
import XCTest
import simd

final class DistributedMetalTests: XCTestCase {
    private let pattern: [UInt8] = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 25, 115, 175, 255]

    private func fixture(texture: Bool = true, metallic: Bool = false, missing: Bool = false) throws -> RenderPacket {
        var doc = DocumentSnapshot.makeDefault()
        doc.environment = EnvironmentSettings(backgroundColor: [0.25, 0.5, 0.75], ambientIntensity: 0)
        let id = try XCTUnwrap(doc.materials.keys.first)
        doc.materials[id]?.baseColorFactor = [0.8, 0.6, 0.4, 1]
        if metallic { doc.materials[id]?.metallicFactor = 1 }
        if texture {
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pattern), width: 2, height: 2).get()
            let image = ImageResource(name: "Private Name", format: .png, width: 2, height: 2, encodedBytes: png)
            if !missing { doc.images[image.id] = image }
            doc.materials[id]?.baseColorTexture = TextureBinding(imageID: image.id)
        }
        for object in doc.objectOrder {
            switch doc.objects[object]?.kind {
            case .light: doc.objects[object]?.kind = .light(LightData(kind: .point, intensity: 72))
            case .mesh: doc.objects[object]?.transform.scale = [-1, 1, 1]
            default: break
            }
        }
        return SceneEvaluator().evaluate(snapshot: doc, frame: 3, quality: .full,
                                         cameraObjectID: doc.renderSettings.activeCameraID, aspectRatio: 1.5)
    }

    private func lower(_ packet: RenderPacket, transparent: Bool = false) throws -> DistributedPackage {
        try DistributedMetal.export(packet, shot: "Test", frame: 3, fps: [24, 1], width: 96, height: 64,
                                    samples: 4, bounces: 2, transparent: transparent)
    }

    func testExportAndRebuildPreservePacketInputs() throws {
        let direct = try fixture()
        let package = try lower(direct)
        let bytes = try DistributedPackage.manifest(package.scene)
        XCTAssertEqual(bytes, try DistributedPackage.manifest(lower(fixture()).scene))
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("Private Name"))
        XCTAssertEqual(package.scene.meshes.first?.triangles, 12)
        let texture = try XCTUnwrap(package.scene.materials.first?.texture)
        XCTAssertEqual(package.blobs[texture.rgba], Data(pattern))

        let replay = try DistributedMetal.packet(package)
        XCTAssertEqual(replay.evaluatedTick, direct.evaluatedTick)
        XCTAssertEqual(replay.activeCamera.viewMatrix, direct.activeCamera.viewMatrix)
        XCTAssertEqual(replay.activeCamera.projMatrix, direct.activeCamera.projMatrix)
        XCTAssertLessThan(simd_distance(replay.cameraPositionWorld, direct.cameraPositionWorld), 1e-10)
        XCTAssertEqual(replay.instances.first?.hasNegativeScale, true)
        XCTAssertEqual(replay.instances.first?.worldMatrix, direct.instances.first?.worldMatrix)
        XCTAssertEqual(replay.instances.first?.normalMatrix, direct.instances.first?.normalMatrix)
        XCTAssertEqual(replay.lights.first?.intensity, 72)
        XCTAssertEqual(replay.lights.first?.worldPosition, direct.lights.first?.worldPosition)
        XCTAssertEqual(replay.materials.values.first?.baseColorFactor, direct.materials.values.first?.baseColorFactor)
        XCTAssertEqual(replay.meshes.values.first?.displayMesh.indexCount, 36)
        let image = try XCTUnwrap(replay.images.values.first)
        XCTAssertEqual(ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: true)?.bytes, pattern)
    }

    func testUnsupportedInputAndEarlyCancellation() throws {
        XCTAssertThrowsError(try lower(fixture(metallic: true)))
        XCTAssertThrowsError(try lower(fixture(missing: true)))
        let original = try lower(fixture())
        var clustered = original
        clustered.scene.lights = Array(repeating: try XCTUnwrap(original.scene.lights.first), count: 17)
        XCTAssertThrowsError(try DistributedMetal.packet(clustered))
        var damaged = original
        damaged.blobs.removeAll()
        XCTAssertThrowsError(try DistributedMetal.packet(damaged))
        XCTAssertThrowsError(try DistributedMetal.render(original, isCancelled: { true })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testShotExportUsesSavedSourceAndRationalFrameTime() throws {
        var doc = DocumentSnapshot.makeDefault()
        doc.environment.ambientIntensity = 0
        for object in doc.objectOrder {
            if case .light = doc.objects[object]?.kind {
                doc.objects[object]?.kind = .light(.init(kind: .point, intensity: 12))
            }
        }
        let rate = try RationalRate(24_000, 1_001)
        let shot = DeliveryShot(name: "Turn", start: 2, end: 4, image: .exr)
        var plan = DeliveryPlan(package: DeliveryPlan.savedPackage, generation: "Proof", width: 96, height: 64,
                                shots: [shot], rate: rate, samples: 8, engine: .pathTracer)
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: parent) }
        let root = try plan.save(doc, in: parent).deletingLastPathComponent()
        let exporter = try DistributedExport(plan: plan, root: root)
        XCTAssertEqual(exporter.schedule.tasks.count, 3)
        let task = DeliveryTaskID(shot: "Turn", frame: 3)
        let saved = try DistributedExport.frame(plan: plan, root: root, shot: task.shot, frame: task.frame)
        XCTAssertEqual(saved.scene.fps, [24_000, 1_001])
        XCTAssertEqual(saved.scene.tick, String(rate.ticks(at: 3)))
        XCTAssertEqual(saved.scene.samples, 8)
        XCTAssertThrowsError(try exporter.frame(.init(shot: "Turn", frame: 5)))
        XCTAssertThrowsError(try exporter.frame(.init(shot: "Wrong", frame: 3)))
        plan.tracing = .init(enableDenoiser: false, motionBlurShutter: 0.25)
        XCTAssertThrowsError(try DistributedExport.frame(plan: plan, root: root, shot: task.shot, frame: task.frame))
        plan.tracing = nil
        plan.shots[0].simulation = "missing.json"
        XCTAssertThrowsError(try DistributedExport(plan: plan, root: root))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(plan.generation).path))
        try FileManager.default.removeItem(at: root.appendingPathComponent(plan.package))
        XCTAssertEqual(try exporter.frame(task).scene, saved.scene)
    }

    func testDirectAndReplayedLinearFilm() throws {
        guard MetalPathTracer.isSupported() else { throw XCTSkip("Metal ray tracing unavailable.") }
        for (texture, transparent, samples) in [(false, false, 4), (true, false, 4), (true, true, 4), (true, true, 17)] {
            let direct = try fixture(texture: texture)
            var package = try lower(direct, transparent: transparent)
            package.scene.samples = samples
            let replay = try DistributedMetal.render(package)
            let control = try DistributedMetal.trace(direct, width: 96, height: 64, samples: samples, bounces: 2, transparent: transparent)
            if samples == 17 {
                // An independent sum checks the remainder's absolute sample index and weight.
                let tracer = try MetalPathTracer()
                var sum = [SIMD4<Float>](repeating: .zero, count: 96 * 64)
                for (start, count) in [(0, 16), (16, 1)] {
                    let settings = PathTracerSettings(samplesPerPixel: count, maxBounces: 2, enableDenoiser: false, sceneGlow: false)
                    let plan = PathTraceTilePlan(width: 96, height: 64, sampleStart: start, transparentBackground: transparent)
                    _ = try tracer.renderTiles(packet: direct, settings: settings, plan: plan) { tile in
                        for i in tile.beauty.indices { sum[i] += tile.beauty[i] * Float(count) }
                    }
                }
                let peak: Float = control.withUnsafeBytes { bytes in
                    sum.indices.reduce(0) { peak, i in
                        let value = bytes.loadUnaligned(fromByteOffset: i * 16, as: SIMD4<Float>.self)
                        return max(peak, simd_abs(sum[i] / 17 - value).max())
                    }
                }
                XCTAssertLessThanOrEqual(peak, 0.00001)
            }
            try package.validateFilm(replay)
            try package.validateFilm(control)
            var energy = 0.0, error = 0.0, maxAlpha = 0.0
            replay.withUnsafeBytes { actual in
                control.withUnsafeBytes { expected in
                    for i in stride(from: 0, to: replay.count, by: 4) {
                        let value = Double(actual.loadUnaligned(fromByteOffset: i, as: Float.self))
                        let reference = Double(expected.loadUnaligned(fromByteOffset: i, as: Float.self))
                        let delta = value - reference
                        if i % 16 == 12 { maxAlpha = max(maxAlpha, abs(delta)) }
                        else { energy += reference * reference; error += delta * delta }
                    }
                }
            }
            XCTAssertGreaterThan(energy, 0)
            XCTAssertLessThanOrEqual(sqrt(error / max(energy, Double.leastNormalMagnitude)), 0.0001)
            XCTAssertLessThanOrEqual(maxAlpha, 0.00001)
        }
    }
}
