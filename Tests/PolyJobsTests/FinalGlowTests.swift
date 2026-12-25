import Metal
import PolyCore
import PolyEvaluation
@testable import PolyJobs
@testable import PolyMetal
import simd
import XCTest

/// The glow of the scene in finished Realistic pictures.
final class FinalGlowTests: XCTestCase {
    private static let tracer = Result { () throws -> MetalPathTracer in
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires Metal ray tracing.") }
        return try MetalPathTracer(device: device)
    }

    private func scene(glow: Bool = true, spread: Double = 0.1, preset: EnvironmentPreset = .studio) throws -> DocumentSnapshot {
        var scene = try CompositeFixture.panel(emission: [6, 3, 1]).scene
        scene.environment = EnvironmentSettings(preset: preset, ambientIntensity: 0)
        scene.environment.backgroundColor = .zero
        if glow { scene.environment.postProcess = PostProcessSettings(bloomEnabled: true, bloomThreshold: 1, bloomIntensity: 1, bloomSpread: spread) }
        return scene
    }

    private func picture(_ scene: DocumentSnapshot, _ width: Int = 96, _ height: Int = 72, samples: Int = 4, denoise: Bool = true, glow: Bool = true,
                         transparent: Bool = false, passes: Bool = false) throws -> PathTraceOutput {
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, cameraObjectID: scene.renderSettings.activeCameraID,
                                               aspectRatio: Double(width) / Double(height))
        return try Self.tracer.get().renderFrame(packet: packet, width: width, height: height, settings: .init(
            samplesPerPixel: samples, maxBounces: 2, enableDenoiser: denoise, enableAOVExport: passes, sceneGlow: glow), transparentBackground: transparent, forRender: true)
    }

    func testOffIsThePictureOfASceneWithoutGlow() throws {
        for samples in [1, 4] {
            for denoise in [true, false] {
                let plain = try picture(scene(glow: false), samples: samples, denoise: denoise).rgba8SRGBBytes
                XCTAssertEqual(try picture(scene(), samples: samples, denoise: denoise, glow: false).rgba8SRGBBytes, plain)
                XCTAssertEqual(try picture(scene(glow: false), samples: samples, denoise: denoise, glow: true).rgba8SRGBBytes, plain)
                let shining = try picture(scene(), samples: samples, denoise: denoise).rgba8SRGBBytes
                // The panel ends at pixel 60 of 96.
                let beside = (36 * 96 + 64) * 4
                XCTAssertGreaterThan(Int(shining[beside]), Int(plain[beside]) + 10, "\(samples) samples, cleaned \(denoise)")
            }
        }
    }

    /// Edges and noise of two traced pictures differ with their size even without glow, so this judges what the glow adds.
    func testTheLookDoesNotDependOnTheSize() throws {
        for spread in [0, 0.1] {
            let scene = try scene(spread: spread)
            /// The picture as 160 by 120 averages.
            func averages(_ scale: Int, glow: Bool) throws -> [Double] {
                let bytes = try picture(scene, 160 * scale, 120 * scale, glow: glow).rgba8SRGBBytes
                return (0..<120 * 160 * 3).map { i in
                    let x = i / 3 % 160 * scale, y = i / 480 * scale
                    var sum = 0
                    for down in 0..<scale { for across in 0..<scale { sum += Int(bytes[((y + down) * 160 * scale + x + across) * 4 + i % 3]) } }
                    return Double(sum) / Double(scale * scale)
                }
            }
            func difference(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) } / Double(a.count) }
            let small = try averages(1, glow: true), large = try averages(2, glow: true)
            let plainSmall = try averages(1, glow: false), plainLarge = try averages(2, glow: false)
            let addedSmall = zip(small, plainSmall).map { $0 - $1 }, addedLarge = zip(large, plainLarge).map { $0 - $1 }
            let added = difference(addedSmall, addedLarge)
            print("LOOK reach \(spread) with glow \(difference(small, large)) without \(difference(plainSmall, plainLarge)) added \(added)")
            XCTAssertGreaterThan(addedLarge.max()!, 10)
            XCTAssertLessThan(added, 1, "Reach \(spread)")
        }
    }

    func testTilesMatchTheWholePicture() throws {
        let scene = try scene(), width = 157, height = 121
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, cameraObjectID: scene.renderSettings.activeCameraID, aspectRatio: 157 / 121)
        for transparent in [false, true] {
            func render(_ rows: Int, _ across: Int, waitsInMemory: Bool) throws -> [UInt8] {
                final class Box { var bytes = [UInt8]() }
                let box = Box()
                var plan = LargePicturePlan(width: width, height: height, rows: rows, tileWidth: across, transparentBackground: transparent)
                plan.isMeasuredWhole = waitsInMemory
                try Self.tracer.get().renderLarge(packet: packet, plan: plan, settings: .init(samplesPerPixel: 4, maxBounces: 2, enableDenoiser: false)) { box.bytes += $0.rgba8 }
                return box.bytes
            }
            let whole = try render(height, width, waitsInMemory: true)
            XCTAssertEqual(whole.count, width * height * 4)
            XCTAssertEqual(try render(23, 41, waitsInMemory: true), whole)
            XCTAssertEqual(try render(23, 41, waitsInMemory: false), whole)
        }
    }

    /// A full disk is reported before anything is traced, and no rows come out.
    func testAFullDiskIsReportedAtOnce() throws {
        var plan = LargePicturePlan(width: 64, height: 64)
        plan.isMeasuredWhole = false
        let glow = try XCTUnwrap(SceneGlow(PostProcessSettings(bloomEnabled: true), exposureStops: 0))
        XCTAssertThrowsError(try GlowRows(glow, plan: plan, isCancelled: { false }, reserve: { _, _ in false }, output: { _, _ in XCTFail("No rows") })) {
            XCTAssertTrue($0.localizedDescription.contains("free space"), $0.localizedDescription)
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
        defer { try? FileManager.default.removeItem(at: file) }
        let handle = try FileHandle(forWritingTo: file)
        XCTAssertTrue(GlowRows.reserve(handle.fileDescriptor, 1 << 16))
        // More than any disk here holds, and more than a file can hold.
        XCTAssertFalse(GlowRows.reserve(handle.fileDescriptor, 1 << 50))
        XCTAssertFalse(GlowRows.reserve(handle.fileDescriptor, 1 << 58))
    }

    /// A region shows the light that comes in from outside it, as the same part of the whole picture does.
    func testARegionIsTheSamePartOfTheWholePicture() throws {
        // Beside the panel, so all of its glow comes from outside.
        let region = FilmRegion(x: 104, y: 30, width: 30, height: 40)
        for denoise in [false, true] {
            let backend = try PathTracedFrameRenderBackend(pathTracer: Self.tracer.get(), settings: .init(samplesPerPixel: 4, maxBounces: 2, enableDenoiser: denoise))
            for spread in [0, 0.05, 0.3] {
                let scene = try scene(spread: spread)
                let whole = try CompositeFixture.pixels(CompositeFixture.render(scene, backend, width: 160, height: 120))
                let part = try CompositeFixture.pixels(CompositeFixture.render(scene, backend, width: 160, height: 120, region: region))
                var worst = 0, brightest = 0
                for y in region.y..<region.y + region.height { for x in region.x..<region.x + region.width { for c in 0..<3 {
                    worst = max(worst, abs(Int(whole[y * 160 + x][c]) - Int(part[y * 160 + x][c])))
                    brightest = max(brightest, Int(whole[y * 160 + x][c]))
                } } }
                XCTAssertLessThanOrEqual(worst, denoise ? 2 : 0, "Reach \(spread), cleaned \(denoise)")
                if spread > 0 { XCTAssertGreaterThan(brightest, 10) }
            }
        }
    }

    /// The separate passes hold the traced light alone.
    func testPassesHaveNoGlow() throws {
        for samples in [1, 4] {
            let shining = try picture(scene(), samples: samples, passes: true), plain = try picture(scene(glow: false), samples: samples, passes: true)
            XCTAssertNotEqual(shining.rgba8SRGBBytes, plain.rgba8SRGBBytes)
            XCTAssertEqual(shining.aovs?.linearHDRTIFF, plain.aovs?.linearHDRTIFF)
        }
    }

    func testGlowFadesOutOverASeeThroughBackground() throws {
        let black = try picture(scene()).rgba8SRGBBytes, clear = try picture(scene(), transparent: true).rgba8SRGBBytes
        for x in 62..<96 {
            let i = (36 * 96 + x) * 4
            XCTAssertLessThanOrEqual(clear[i + 3], clear[i - 1], "The glow gets no stronger away from the panel, pixel \(x)")
            for c in 0..<3 { XCTAssertEqual(Double(clear[i + c]) * Double(clear[i + 3]) / 255, Double(black[i + c]), accuracy: 2.5, "Pixel \(x)") }
        }
        XCTAssertGreaterThan(clear[(36 * 96 + 63) * 4 + 3], 30)
    }

    /// The canvas shows the glow once, and its separate parts do not have it.
    func testAnUntouchedCanvasIsTheNormalRender() throws {
        for transparent in [false, true] {
            for shutter in [0, 0.5] {
                var scene = try scene()
                let engine = try PathTracedFrameRenderBackend(pathTracer: Self.tracer.get(), settings: .init(samplesPerPixel: 4, maxBounces: 2, motionBlurShutter: shutter))
                let backend = CompositedFrameBackend(wrapping: engine)
                let normal = try CompositeFixture.render(scene, backend, transparent: transparent)
                scene.compositeGraph = CompositeFixture.graph()
                XCTAssertEqual(try CompositeFixture.pixels(CompositeFixture.render(scene, backend, transparent: transparent)), try CompositeFixture.pixels(normal),
                               "See-through \(transparent), shutter \(shutter)")
            }
        }
        let scene = try scene(), camera = scene.renderSettings.activeCameraID
        func film(_ glow: Bool) throws -> LinearFilm {
            var request = FrameFilmRequest(snapshot: scene, camera: camera, width: 64, height: 48, engine: .pathTracer,
                                           tracing: .init(samplesPerPixel: 4, maxBounces: 2, sceneGlow: glow), needs: ["Albedo", "Direct"])
            request.packet = nil
            return try SceneFilmSource().film(request) { false }
        }
        let with = try film(true), without = try film(false)
        XCTAssertNotEqual(with.channels["ViewLayer.Combined.R"], without.channels["ViewLayer.Combined.R"])
        for name in with.channels.keys where !name.hasPrefix("ViewLayer.Combined") { XCTAssertEqual(with.channels[name], without.channels[name], name) }
    }

    func testAnInterruptedMovieDoesNotMixFrames() throws {
        func hash(_ scene: DocumentSnapshot) -> String {
            RenderSequenceManifest.computeContentHash(snapshot: scene, cameraID: nil, clipID: nil, settings: scene.renderSettings, startFrame: 0, endFrame: 4)
        }
        let base = try scene()
        var hashes = [hash(base)]
        for change in [{ $0.bloomIntensity = 0.5 }, { $0.bloomSpread = 0.2 }, { $0.bloomThreshold = 2 }, { $0.bloomEnabled = false }] as [(inout PostProcessSettings) -> Void] {
            var next = base
            change(&next.environment.postProcess)
            hashes.append(hash(next))
        }
        var off = base
        off.renderSettings.realistic = PathTracerSettings(sceneGlow: false)
        hashes.append(hash(off))
        XCTAssertEqual(Set(hashes).count, hashes.count)
        XCTAssertNotEqual(try PathTracedFrameRenderBackend.sequenceBuild("a", settings: .init()), try PathTracedFrameRenderBackend.sequenceBuild("a", settings: .init(sceneGlow: false)))
    }
}
