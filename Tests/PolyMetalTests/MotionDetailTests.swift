import MetalKit
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

final class MotionDetailTests: XCTestCase {
    /// A Mac whose frame time has a fixed part and a part that follows the pixels.
    private func run(_ motion: inout MotionDetail, fixed: Double, pixels: Double, frames: Int = 200) -> [Int] {
        (0..<frames).map { _ in
            let drawn = motion.step
            motion.record(milliseconds: fixed + pixels * motion.scale * motion.scale, step: drawn)
            return drawn
        }
    }

    func testASlowTracedViewShowsEachChangeSmallAndRestsAtFullSize() {
        func picture(_ generation: UInt64) -> TraceLook.Picture { .init(packet: UUID(), generation: generation, width: 800, height: 600) }
        var look = TraceLook()
        XCTAssertFalse(look.isWanted(at: 10), "Nothing has changed yet")
        let first = picture(1)
        look.show(first, at: 10)
        XCTAssertTrue(look.isWanted(at: 10), "How long a new scene takes is not known, so it gets a quick look")
        look.record(seconds: 0.4)
        look.show(first, at: 10.08)
        XCTAssertFalse(look.isWanted(at: 10.11), "Drawing the same picture again must not put off the full one")
        // A slider that keeps moving never waits for a full picture.
        for step in 0..<20 {
            let time = 11 + Double(step) * 0.06
            look.show(picture(1), at: time)
            XCTAssertTrue(look.isWanted(at: time + 0.05))
        }
        look.record(seconds: 0.02)
        look.show(picture(1), at: 20)
        XCTAssertFalse(look.isWanted(at: 20), "A quick scene comes at full size at once")
    }

    func testAViewThatKeepsUpStaysAtFullSize() {
        var motion = MotionDetail()
        XCTAssertEqual(Set(run(&motion, fixed: 3, pixels: 10)), [0])
        motion.record(milliseconds: 80, step: 0)
        motion.record(milliseconds: 9, step: 0)
        motion.record(milliseconds: 80, step: 0)
        XCTAssertEqual(motion.step, 0, "Single slow frames come from other work")
    }

    func testASlowViewGetsSmallerQuicklyAndThenKeepsItsSize() {
        for (fixed, pixels) in [(3.0, 33.0), (5, 15), (2, 14), (10, 8), (14, 20), (1, 200)] {
            var motion = MotionDetail()
            let steps = run(&motion, fixed: fixed, pixels: pixels)
            XCTAssertGreaterThan(steps[2], 0)
            XCTAssertEqual(Set(steps.dropFirst(20)).count, 1, "\(fixed) + \(pixels) ms goes back and forth: \(steps)")
            let time = fixed + pixels * motion.scale * motion.scale
            XCTAssertTrue(time <= MotionDetail.limit || motion.step == MotionDetail.steps.count - 1)
        }
    }

    func testSoftEffectsStepDownBeforeThePictureGetsSmaller() {
        var motion = MotionDetail()
        motion.hasSoftEffects = true
        motion.record(milliseconds: 13.5, step: 0)
        motion.record(milliseconds: 13.5, step: 0)
        XCTAssertEqual(motion.step, 0)
        // A little too slow, and fewer samples are enough.
        for _ in 0..<40 { motion.record(milliseconds: motion.fewerSamples ? 13 : 14.6, step: motion.step) }
        XCTAssertEqual(motion.scale, 1)
        XCTAssertTrue(motion.fewerSamples)
        for _ in 0..<40 { motion.record(milliseconds: motion.fewerSamples ? 10 : 11, step: motion.step) }
        XCTAssertEqual(motion.step, 0, "All samples come back when there is time")
        motion.record(milliseconds: 30, step: 0)
        motion.record(milliseconds: 30, step: 0)
        XCTAssertEqual(motion.scale, 0.6)
        var plain = MotionDetail()
        plain.record(milliseconds: 15, step: 0)
        plain.record(milliseconds: 15, step: 0)
        XCTAssertEqual(plain.scale, 0.85, "Fewer samples do not help a view without soft effects")
    }

    func testAViewGrowsAgainWhenTheSceneGetsLighter() {
        var motion = MotionDetail()
        _ = run(&motion, fixed: 3, pixels: 60)
        XCTAssertGreaterThan(motion.step, 0)
        _ = run(&motion, fixed: 1, pixels: 6)
        XCTAssertEqual(motion.step, 0)
    }

    func testOnlyAMoveCountsAsMoving() {
        var motion = MotionDetail()
        motion.cameraChanged(at: 10)
        XCTAssertFalse(motion.moves(at: 10), "One jump is drawn in full")
        motion.cameraChanged(at: 10.03)
        XCTAssertTrue(motion.moves(at: 10.03))
        XCTAssertFalse(motion.moves(at: 10.03 + MotionDetail.rest + 0.001))
        XCTAssertEqual(motion.untilRest(at: 10.08), MotionDetail.rest - 0.05, accuracy: 1e-9)
        motion.cameraChanged(at: 12)
        XCTAssertFalse(motion.moves(at: 12))
        motion.cameraChanged(at: 12.02)
        motion.stop()
        XCTAssertFalse(motion.moves(at: 12.02))
    }

    private static let width = 640, height = 480
    /// One scene for every canvas: the stage picks an object's finish by its identity.
    private static let scene = DocumentSnapshot.makeDefault()

    /// Keeps the frame it draws into.
    private final class Canvas: MTKView {
        var shown: (any CAMetalDrawable)?
        var requests = 0
        override var needsDisplay: Bool {
            get { super.needsDisplay }
            set { if newValue { requests += 1 }; super.needsDisplay = newValue }
        }
        override var currentDrawable: (any CAMetalDrawable)? {
            let next = super.currentDrawable
            if let next { shown = next }
            return next
        }
    }

    @MainActor
    private func canvas(_ shading: ShadingMode, stage: Bool, effects: Bool, scene: DocumentSnapshot = MotionDetailTests.scene, frame: Int = 0) throws -> (MetalViewportRenderer, Canvas, SceneEvaluator, RenderPacket) {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device)
        let view = Canvas(frame: CGRect(x: 0, y: 0, width: Self.width / 2, height: Self.height / 2), device: device)
        renderer.attach(to: view)
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: Self.width, height: Self.height)
        renderer.shadingMode = shading
        renderer.stage = stage ? ViewStage(look: .goldenHour, isDark: false) : nil
        renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
        var scene = scene
        if effects {
            scene.environment.postProcess.ssaoEnabled = true
            scene.environment.postProcess.bloomEnabled = true
            scene.environment.postProcess.bloomThreshold = 0.5
        }
        let evaluator = SceneEvaluator()
        return (renderer, view, evaluator, evaluator.evaluate(snapshot: scene, frame: frame, aspectRatio: Double(Self.width) / Double(Self.height)))
    }

    private func turned(_ evaluator: SceneEvaluator, _ packet: RenderPacket, _ amount: Double) -> RenderPacket {
        evaluator.reproject(packet, cameraOverride: .lookAt(
            eye: packet.cameraPositionWorld + SIMD3(amount, 0, 0), target: packet.sceneBounds.center,
            aspectRatio: Double(Self.width) / Double(Self.height)))
    }

    @MainActor
    private func shoot(_ renderer: MetalViewportRenderer, _ view: Canvas) throws -> [UInt8] {
        view.shown = nil
        let before = renderer.diagnostics()
        view.draw()
        let after = renderer.diagnostics()
        XCTAssertEqual(after.renderedFrameCount, before.renderedFrameCount + 1,
                       "No frame was drawn. Without a drawable: \(after.skippedNilDrawableCount - before.skippedNilDrawableCount)")
        let target = try XCTUnwrap(view.shown?.texture)
        let row = (target.width * 4 + 255) / 256 * 256
        let buffer = try XCTUnwrap(target.device.makeBuffer(length: row * target.height, options: .storageModeShared))
        let commands = try XCTUnwrap(renderer.commandQueue?.makeCommandBuffer()), copy = try XCTUnwrap(commands.makeBlitCommandEncoder())
        copy.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: target.width, height: target.height, depth: 1), to: buffer, destinationOffset: 0,
                  destinationBytesPerRow: row, destinationBytesPerImage: row * target.height)
        copy.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        let bytes = UnsafeRawBufferPointer(start: buffer.contents(), count: row * target.height)
        return (0..<target.height).flatMap { y in bytes[y * row..<y * row + target.width * 4] }
    }

    /// Mean difference when the second picture is moved by some pixels.
    private func difference(_ a: [UInt8], _ b: [UInt8], dx: Int = 0, dy: Int = 0) -> Double {
        var sum = 0, count = 0
        for y in 8..<Self.height - 8 { for x in 8..<Self.width - 8 {
            for c in 0..<3 {
                sum += abs(Int(a[(y * Self.width + x) * 4 + c]) - Int(b[((y + dy) * Self.width + x + dx) * 4 + c]))
                count += 1
            }
        } }
        return Double(sum) / Double(count)
    }

    @MainActor
    func testAMovingViewIsSmallerAndSharpensWithoutAJump() throws {
        for (shading, stage, effects) in [(ShadingMode.materialPreview, true, false), (.sceneLit, false, true), (.sceneLit, false, false), (.solid, false, false)] {
            let name = "\(shading) stage \(stage) effects \(effects)"
            let (renderer, view, evaluator, packet) = try canvas(shading, stage: stage, effects: effects)
            renderer.motion.record(milliseconds: 100, step: 0)
            renderer.motion.record(milliseconds: 100, step: 0)
            XCTAssertEqual(renderer.motion.scale, 0.5)
            renderer.currentPacket = packet
            _ = try shoot(renderer, view)
            XCTAssertEqual(renderer.lastSceneScale, 1, "\(name): a new scene is drawn in full")
            renderer.currentPacket = turned(evaluator, packet, 0.2)
            renderer.currentPacket = turned(evaluator, packet, 0.4)
            let moving = try shoot(renderer, view)
            XCTAssertEqual(renderer.lastSceneScale, 0.5, "\(name): a move is drawn smaller")

            Thread.sleep(forTimeInterval: MotionDetail.rest + 0.02)
            let still = try shoot(renderer, view)
            XCTAssertEqual(renderer.lastSceneScale, 1, "\(name): a view at rest is drawn in full")

            let (other, otherView, otherEvaluator, otherPacket) = try canvas(shading, stage: stage, effects: effects)
            other.adaptsToMotion = false
            // Both keep the shadow map of their first frame.
            other.currentPacket = otherPacket
            _ = try shoot(other, otherView)
            other.currentPacket = turned(otherEvaluator, otherPacket, 0.4)
            XCTAssertTrue(still == (try shoot(other, otherView)), "\(name): the still picture is the same as ever")

            XCTAssertGreaterThan(Set(still).count, 8, "\(name): the cube is in the picture")
            let here = difference(moving, still)
            print("MotionDetail \(name): mean difference \(here)")
            XCTAssertLessThan(here, 2, name)
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                XCTAssertGreaterThan(difference(moving, still, dx: dx, dy: dy), here, "\(name): the picture moves by \(dx), \(dy) when it sharpens")
            }
            for c in 0..<3 {
                func mean(_ p: [UInt8]) -> Double { stride(from: c, to: p.count, by: 4).reduce(0) { $0 + Double(p[$1]) } / Double(p.count / 4) }
                XCTAssertEqual(mean(moving), mean(still), accuracy: 0.6, "\(name): the brightness jumps")
            }
        }
    }

    /// Particles stay in the picture while the view turns with fewer pixels.
    @MainActor
    func testParticlesAreDrawnWhileTheViewTurns() throws {
        var scene = Self.scene
        let cube = try XCTUnwrap(scene.objectOrder.first { scene.objects[$0]?.kind.meshData != nil })
        scene.objects[cube]?.particles = ParticleEmitter(rate: 0, burst: 300, speed: .init(3), life: .init(10), size: .init(0.2), gravity: 0, drag: 0, hit: .ignore)
        defer { ParticleStore.shared.forget(scene.documentID) }
        func pictures(_ scene: DocumentSnapshot) throws -> (moving: [UInt8], still: [UInt8]) {
            let (renderer, view, evaluator, packet) = try canvas(.sceneLit, stage: false, effects: false, scene: scene, frame: 12)
            for _ in 0..<2 { renderer.motion.record(milliseconds: 100, step: 0) }
            renderer.currentPacket = packet
            _ = try shoot(renderer, view)
            renderer.currentPacket = turned(evaluator, packet, 0.2)
            renderer.currentPacket = turned(evaluator, packet, 0.4)
            let moving = try shoot(renderer, view)
            XCTAssertEqual(renderer.lastSceneScale, 0.5)
            Thread.sleep(forTimeInterval: MotionDetail.rest + 0.02)
            return (moving, try shoot(renderer, view))
        }
        let with = try pictures(scene), without = try pictures(Self.scene)
        let moving = difference(with.moving, without.moving), still = difference(with.still, without.still)
        XCTAssertGreaterThan(still, 1, "The particles are in the picture")
        XCTAssertEqual(moving, still, accuracy: still * 0.1)
        XCTAssertLessThan(difference(with.moving, with.still), still)
    }

    /// Fewer samples alone, at full size.
    @MainActor
    func testFewerSamplesLookTheSameAndEndAtRest() async throws {
        for (shading, stage, effects) in [(ShadingMode.materialPreview, true, false), (.sceneLit, false, true)] {
            let name = "\(shading) stage \(stage) effects \(effects)"
            let (renderer, view, evaluator, packet) = try canvas(shading, stage: stage, effects: effects)
            renderer.motion.hasSoftEffects = true
            renderer.motion.record(milliseconds: 15, step: 0)
            renderer.motion.record(milliseconds: 15, step: 0)
            renderer.currentPacket = packet
            _ = try shoot(renderer, view)
            XCTAssertFalse(renderer.drewFewerSamples, "\(name): a new scene is drawn in full")
            renderer.currentPacket = turned(evaluator, packet, 0.2)
            renderer.currentPacket = turned(evaluator, packet, 0.4)
            let moving = try shoot(renderer, view)
            XCTAssertTrue(renderer.drewFewerSamples, name)
            XCTAssertEqual(renderer.lastSceneScale, 1, name)
            let before = view.requests
            try await Task.sleep(for: .seconds(MotionDetail.rest + 0.15))
            XCTAssertGreaterThan(view.requests, before, "\(name): the view asks for its full picture")
            let still = try shoot(renderer, view)
            XCTAssertFalse(renderer.drewFewerSamples, name)
            let here = difference(moving, still)
            print("MotionDetail fewer samples \(name): mean difference \(here)")
            XCTAssertLessThan(here, 0.5, name)

            let (other, otherView, otherEvaluator, otherPacket) = try canvas(shading, stage: stage, effects: effects)
            other.adaptsToMotion = false
            other.currentPacket = otherPacket
            _ = try shoot(other, otherView)
            other.currentPacket = turned(otherEvaluator, otherPacket, 0.4)
            XCTAssertTrue(still == (try shoot(other, otherView)), "\(name): the still picture is the same as ever")
        }
    }

    @MainActor
    func testTheViewSharpensByItself() async throws {
        let (renderer, view, evaluator, packet) = try canvas(.sceneLit, stage: false, effects: false)
        renderer.motion.record(milliseconds: 100, step: 0)
        renderer.motion.record(milliseconds: 100, step: 0)
        renderer.currentPacket = packet
        renderer.currentPacket = turned(evaluator, packet, 0.2)
        renderer.currentPacket = turned(evaluator, packet, 0.4)
        view.draw()
        XCTAssertEqual(renderer.lastSceneScale, 0.5)
        let before = view.requests
        try await Task.sleep(for: .seconds(MotionDetail.rest + 0.15))
        XCTAssertEqual(view.requests, before + 1, "The view asks once for its full picture")
        view.draw()
        XCTAssertEqual(renderer.lastSceneScale, 1)
    }
}
