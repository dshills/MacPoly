import MetalKit
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

/// A light of the artist's own ends the stage. The picture has to stay as smooth without it.
@MainActor
final class OwnLightEdgeTests: XCTestCase {
    private func scene(_ change: (inout DocumentSnapshot) -> Void = { _ in }) -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault()
        let lamp = SceneObject(name: "Lamp", collectionID: scene.rootCollectionID, transform: Transform(translation: SIMD3(-2, 3, 2)),
                               kind: .light(LightData(kind: .point, intensity: 60)))
        scene.objects[lamp.id] = lamp
        scene.objectOrder.append(lamp.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(lamp.id)
        change(&scene)
        return scene
    }

    @MainActor
    private final class Canvas {
        let renderer: MetalViewportRenderer, view: MTKView
        init(_ width: Int, _ height: Int, _ shading: ShadingMode = .sceneLit) throws {
            guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
            renderer = MetalViewportRenderer(device: device)
            view = MTKView(frame: CGRect(x: 0, y: 0, width: width, height: height), device: device)
            renderer.attach(to: view)
            view.autoResizeDrawable = false
            view.drawableSize = CGSize(width: width, height: height)
            renderer.shadingMode = shading
            renderer.stage = ViewStage(look: .goldenHour, isDark: false)
            renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
        }

        /// Draws one frame and waits for it. Returns the picture if asked.
        @discardableResult
        func draw(_ packet: RenderPacket, reads: Bool = false) throws -> [UInt8] {
            renderer.currentPacket = packet
            let target = try XCTUnwrap(view.currentDrawable?.texture)
            view.draw()
            let queue = try XCTUnwrap(renderer.commandQueue), commands = try XCTUnwrap(queue.makeCommandBuffer())
            let row = target.width * 4, buffer = reads ? try XCTUnwrap(target.device.makeBuffer(length: row * target.height, options: .storageModeShared)) : nil
            if let buffer {
                let copy = try XCTUnwrap(commands.makeBlitCommandEncoder())
                copy.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: target.width, height: target.height, depth: 1),
                          to: buffer, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * target.height)
                copy.endEncoding()
            }
            commands.commit()
            commands.waitUntilCompleted()
            return buffer.map { [UInt8](UnsafeRawBufferPointer(start: $0.contents(), count: $0.length)) } ?? []
        }
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        zip(a, b).map { abs(Double($0) - Double($1)) }.reduce(0, +) / Double(max(1, a.count))
    }

    /// Compared with a picture of four times the size, made smaller.
    func testAStillViewGetsSmoothEdges() throws {
        let side = 192, packet = SceneEvaluator().evaluate(snapshot: scene(), aspectRatio: 1)
        for shading in [ShadingMode.sceneLit, .materialPreview] {
            let large = try Canvas(side * 4, side * 4, shading).draw(packet, reads: true)
            let truth = (0..<side * side * 4).map { index -> UInt8 in
                let x = index / 4 % side, y = index / 4 / side, channel = index % 4
                var sum = 0
                for part in 0..<16 {
                    let row = y * 4 + part / 4, column = x * 4 + part % 4
                    sum += Int(large[(row * side * 4 + column) * 4 + channel])
                }
                return UInt8(sum / 16)
            }
            let canvas = try Canvas(side, side, shading)
            let first = try canvas.draw(packet, reads: true)
            for _ in 0..<StageRefiner.frames { try canvas.draw(packet) }
            let still = try canvas.draw(packet, reads: true)
            print(String(format: "OWNLIGHT %@: first picture %.3f, still view %.3f of 255 from the truth", "\(shading)", difference(first, truth), difference(still, truth)))
            XCTAssertTrue(canvas.renderer.isSettled)
            // The first picture is smoothed too, only more quickly.
            XCTAssertLessThan(difference(still, truth), difference(first, truth) * 0.9)
        }
    }

    func testEveryPictureOfAMovingViewIsSmoothedQuickly() throws {
        let evaluator = SceneEvaluator()
        let canvas = try Canvas(160, 120), asked = try Canvas(160, 120)
        for _ in 0..<3 {
            let plain = try canvas.draw(evaluator.evaluate(snapshot: scene(), aspectRatio: 4.0 / 3), reads: true)
            let smoothed = try asked.draw(evaluator.evaluate(snapshot: scene { $0.environment.postProcess.fxaaEnabled = true }, aspectRatio: 4.0 / 3), reads: true)
            XCTAssertEqual(plain, smoothed)
            XCTAssertFalse(canvas.renderer.isSettled)
        }
    }

    /// Very bright light is cut off before averaging. In a dark exposure that must not be seen.
    func testBrightThingsStayBrightInADarkExposure() throws {
        let packet = SceneEvaluator().evaluate(snapshot: scene { scene in
            for id in scene.materials.keys { scene.materials[id]?.emissiveFactor = [400, 400, 400] }
            scene.environment.exposureStops = -5
        }, aspectRatio: 1)
        let canvas = try Canvas(96, 96)
        for _ in 0...StageRefiner.frames { try canvas.draw(packet) }
        let picture = try canvas.draw(packet, reads: true), middle = (48 * 96 + 48) * 4
        XCTAssertGreaterThan(picture[middle + 1], 240)
    }

    func testNothingToShowNeedsNoAverage() throws {
        let canvas = try Canvas(96, 96)
        try canvas.draw(SceneEvaluator().evaluate(snapshot: .makeEmpty(), aspectRatio: 1))
        XCTAssertNil(canvas.renderer.refinedPicture)
    }

    /// Uses only calls that the version before has as well, so that both can be compared.
    func testSpeed() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_EDGE_SPEED"] == "1" else { throw XCTSkip("Set MACPOLY_EDGE_SPEED=1 to measure.") }
        let evaluator = SceneEvaluator(), canvas = try Canvas(2560, 1440)
        func time(_ body: () throws -> Void) rethrows -> Double {
            let start = CACurrentMediaTime()
            try body()
            return (CACurrentMediaTime() - start) * 1000
        }
        for _ in 0..<2 {
            let packets = (0..<40).map { _ in evaluator.evaluate(snapshot: scene(), aspectRatio: 16.0 / 9) }
            let moving = try packets.map { packet in try time { try canvas.draw(packet) } }.dropFirst(8).sorted()
            let packet = evaluator.evaluate(snapshot: scene(), aspectRatio: 16.0 / 9)
            let still = try (0..<36).map { _ in try time { try canvas.draw(packet) } }
            print(String(format: "EDGESPEED moving %.2f ms, still %.2f ms per picture, %.0f ms until still, then %.2f ms", moving[moving.count / 2],
                         still[1..<32].sorted()[15], still[0..<32].reduce(0, +), still[33..<36].min() ?? 0))
        }
    }
}
