import ImageIO
import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

final class LargePictureTests: XCTestCase {
    private let width = 157, height = 121

    private struct Look {
        var name: String
        var transparent = false, blur = false, smoke = false, lens = false
    }

    private struct Picture: Equatable {
        var linear: [SIMD4<Float>] = [], rgba8: [UInt8] = []
    }

    private func tracer() throws -> MetalPathTracer {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires Metal ray tracing.")
        }
        return try MetalPathTracer(device: device)
    }

    private func packet(_ look: Look) -> RenderPacket {
        var scene = DocumentSnapshot.makeDefault()
        if look.smoke {
            var fog = SceneObject(name: "Fog", collectionID: scene.rootCollectionID, transform: Transform(), kind: .empty)
            fog.volume = SceneVolume(kind: .fog, size: [3, 3, 3], look: VolumeLook(density: 0.6), fog: FogShape(edge: 0))
            scene.objects[fog.id] = fog
            scene.objectOrder.append(fog.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(fog.id)
        }
        if look.lens {
            scene.environment.exposureStops = 2
            scene.environment.postProcess = PostProcessSettings(vignetteIntensity: 0.3, toneMapper: .agx, anamorphicGlare: 1,
                                                                chromaticAberration: 1, colorLook: .neutral, filmGrain: 0.4)
        }
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: Double(width) / Double(height))
    }

    private func render(_ tracer: MetalPathTracer, _ look: Look, _ plan: LargePicturePlan, samples: Int = 6, clean: Bool = true) throws -> Picture {
        let packet = packet(look)
        var next: simd_float4x4?
        if look.blur {
            next = packet.activeCamera.cameraRelativeViewProjMatrix
            next!.columns.3.x += 0.2
        }
        let result = Box()
        try tracer.renderLarge(packet: packet, plan: plan, settings: PathTracerSettings(samplesPerPixel: samples, maxBounces: 3,
            enableDenoiser: clean, motionBlurShutter: look.blur ? 0.5 : 0), nextCameraViewProjMatrix: next) { [width] rows in
            XCTAssertEqual(rows.row * width, result.picture.linear.count)
            XCTAssertEqual(rows.linear.count, rows.count * width)
            result.picture.linear += rows.linear
            result.picture.rgba8 += rows.rgba8
        }
        XCTAssertEqual(result.picture.rgba8.count, width * height * 4)
        return result.picture
    }

    private final class Box { var picture = Picture() }

    /// Tiles that show an edge anywhere, in light or in lens effects, would differ from the picture made in one piece.
    func testTilesMatchOnePiece() throws {
        let tracer = try tracer()
        var plain: Picture?
        for look in [Look(name: "plain"), Look(name: "lens", lens: true), Look(name: "transparent", transparent: true),
                     Look(name: "smoke", smoke: true), Look(name: "blur", blur: true)] {
            let whole = try render(tracer, look, .init(width: width, height: height, rows: height, tileWidth: width, transparentBackground: look.transparent))
            let tiles = try render(tracer, look, .init(width: width, height: height, rows: 23, tileWidth: 41, transparentBackground: look.transparent))
            let light = zip(whole.linear, tiles.linear).filter { $0 != $1 }.count
            let colors = zip(whole.rgba8, tiles.rgba8).filter { $0 != $1 }.count
            XCTAssertEqual(light, 0, "\(look.name): light differs in \(light) pixels")
            XCTAssertEqual(colors, 0, "\(look.name): \(colors) color values differ")
            XCTAssertNotEqual(whole, plain, "\(look.name): the look changed nothing")
            plain = plain ?? whole
            XCTAssertGreaterThan(Set(whole.rgba8).count, 20, "\(look.name): the picture is nearly empty")
        }
    }

    /// Both halves together hold the samples of an ordinary picture, so without cleaning the pictures are the same up to rounding.
    func testHalvesHoldTheSamplesOfAnOrdinaryPicture() throws {
        let tracer = try tracer()
        for samples in [6, 7] {
            let look = Look(name: "lens", lens: true)
            let large = try render(tracer, look, .init(width: width, height: height, rows: 50, tileWidth: 60), samples: samples, clean: false)
            let frame = try tracer.renderFrame(packet: packet(look), width: width, height: height,
                settings: PathTracerSettings(samplesPerPixel: samples, maxBounces: 3, enableDenoiser: false))
            let worst = zip(large.rgba8, frame.rgba8SRGBBytes).map { abs(Int($0) - Int($1)) }.max()!
            XCTAssertLessThanOrEqual(worst, 1, "\(samples) samples")
        }
    }

    /// A picture too large to keep whole is measured on a small version. That must not show edges either.
    func testTilesMatchWhenMeasuredOnASmallVersion() throws {
        let tracer = try tracer(), look = Look(name: "plain")
        var whole = LargePicturePlan(width: width, height: height, rows: height, tileWidth: width)
        var tiles = LargePicturePlan(width: width, height: height, rows: 23, tileWidth: 41)
        XCTAssertTrue(whole.isMeasuredWhole)
        XCTAssertFalse(LargePicturePlan(width: 3840, height: 2160).isMeasuredWhole)
        whole.isMeasuredWhole = false
        tiles.isMeasuredWhole = false
        XCTAssertEqual(try render(tracer, look, whole), try render(tracer, look, tiles))
    }

    /// Ordinary final pictures are cleaned the same way as large ones, and come closer to a picture with many samples.
    func testOrdinaryPicturesAreCleanedLikeLargeOnes() throws {
        let tracer = try tracer(), look = Look(name: "plain"), packet = packet(look)
        tracer.recoveryWait = { _ in }
        func frame(_ samples: Int, _ clean: Bool) throws -> PathTraceOutput {
            try tracer.renderFrame(packet: packet, width: width, height: height,
                settings: PathTracerSettings(samplesPerPixel: samples, maxBounces: 3, enableDenoiser: clean, enableAOVExport: true))
        }
        let cleaned = try frame(7, true), noisy = try frame(7, false), good = try frame(512, false)
        XCTAssertEqual(cleaned.rgba8SRGBBytes, try render(tracer, look, .init(width: width, height: height), samples: 7).rgba8)
        XCTAssertEqual(cleaned.samplesRendered, 7)
        func error(_ picture: PathTraceOutput) -> Int {
            zip(picture.rgba8SRGBBytes, good.rgba8SRGBBytes).map { let d = Int($0) - Int($1); return d * d }.reduce(0, +)
        }
        XCTAssertLessThan(error(cleaned) * 2, error(noisy))
        // The separate layers hold what was traced, whether the picture is cleaned or not.
        let a = try XCTUnwrap(cleaned.aovs), b = try XCTUnwrap(noisy.aovs)
        for (name, left, right) in [("color", a.albedoPNG, b.albedoPNG), ("direction", a.normalPNG, b.normalPNG)] {
            XCTAssertLessThanOrEqual(try difference(left, right), 2, name)
        }
        XCTAssertEqual(a.linearHDRTIFF.count, b.linearHDRTIFF.count)

        var left = ["MacPoly.PT.Large", "MacPoly.Denoise.film_regress"]
        tracer.simulatedFailure = { buffer in
            guard let index = left.firstIndex(of: buffer.label ?? "") else { return nil }
            left.remove(at: index)
            return NSError(domain: MTLCommandBufferErrorDomain, code: Int(MTLCommandBufferError.timeout.rawValue))
        }
        XCTAssertEqual(try frame(7, true).rgba8SRGBBytes, cleaned.rgba8SRGBBytes, "after resets")
        XCTAssertEqual(left, [])
        XCTAssertThrowsError(try tracer.renderFrame(packet: packet, width: width, height: height, settings: .init(samplesPerPixel: 4),
                                                    isCancelled: { true })) { XCTAssertTrue($0 is CancellationError) }
    }

    /// The largest difference of one color value between two PNG files.
    private func difference(_ a: Data, _ b: Data) throws -> Int {
        let pictures = try [a, b].map { data in
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            return try [UInt8](XCTUnwrap(image.dataProvider?.data) as Data)
        }
        XCTAssertEqual(pictures[0].count, pictures[1].count)
        return zip(pictures[0], pictures[1]).map { abs(Int($0) - Int($1)) }.max() ?? 255
    }

    /// A reset of the graphics chip takes one tile, two denoiser steps and the lens step. The picture must come out as if nothing happened.
    func testRepeatsWorkLostInResets() throws {
        let tracer = try tracer(), look = Look(name: "lens", lens: true), plan = LargePicturePlan(width: width, height: height, rows: 50, tileWidth: 60)
        tracer.recoveryWait = { _ in }
        let calm = try render(tracer, look, plan)
        var left = ["MacPoly.PT.Large", "MacPoly.Denoise.film_regress", "MacPoly.Denoise.film_finish", "MacPoly.PT.Large.Lens"]
        tracer.simulatedFailure = { buffer in
            guard let index = left.firstIndex(of: buffer.label ?? "") else { return nil }
            left.remove(at: index)
            return NSError(domain: MTLCommandBufferErrorDomain, code: Int(MTLCommandBufferError.timeout.rawValue))
        }
        let count = GraphicsResetCount()
        let shaken = try GraphicsResetReport.listening({ count.hear($0) }) { try render(tracer, look, plan) }
        XCTAssertEqual(left, [])
        XCTAssertEqual(count.resets, 4)
        XCTAssertEqual(shaken, calm)
    }

    func testStopsWhenCancelledAndRejectsBadSizes() throws {
        let tracer = try tracer(), packet = packet(Look(name: "plain"))
        XCTAssertThrowsError(try tracer.renderLarge(packet: packet, plan: .init(width: 64, height: 64), settings: .init(samplesPerPixel: 2),
                                                    isCancelled: { true }) { _ in }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertThrowsError(try tracer.renderLarge(packet: packet, plan: .init(width: 16385, height: 64), settings: .init(samplesPerPixel: 2)) { _ in })
    }
}
