import XCTest
import PolyCore
import PolyEvaluation
import PolyExchange

final class LayeredActionsUSDTests: XCTestCase {
    func testReverseRepeatedStripUsesFractionalRateAndIncludesSeams() throws {
        var scene = DocumentSnapshot.makeDefault()
        let selected = try XCTUnwrap(scene.objectOrder.first)
        let source = AnimationClip(name: "Reach", endFrame: 24,
            tracks: [.init(target: .objectTranslation(selected), keyframes: [
                .init(tick: 0, value: .vec3(.zero)),
                .init(tick: TimeClock.ticksPerSecond, value: .vec3(SIMD3(4, 0, 0)))
            ])])
        var clip = AnimationClip(name: "Reverse", endFrame: 30,
            action: .init(frameRate: try RationalRate(30_000, 1001)))
        let strip = ActionStrip(clip: source, start: 0, end: clip.endTick, repeats: 2, reversed: true)
        clip.action?.layers = [.init(name: "Hand", strips: [strip])]
        scene.clips = [clip.id: clip, source.id: source]
        var options = USDExportOptions(selectedObjectIDs: [selected], clipID: clip.id)
        let report = USDExporter.preflightUSDExport(snapshot: scene, options: options)
        XCTAssertFalse(report.isBlocked)
        XCTAssertTrue(report.requiredLossCodes.contains(.animation))
        XCTAssertThrowsError(try USDExporter.exportUSDA(snapshot: scene, options: options))
        options.approvedLosses = [.animation]
        let (text, _, _) = try USDExporter.exportUSDA(snapshot: scene, options: options)
        XCTAssertTrue(text.contains("timeCodesPerSecond = 29.97002997"))
        XCTAssertTrue(text.contains("15: (4, 0, 0)"))
        XCTAssertTrue(text.contains("30: (0, 0, 0)"))
        let samples = try ConstrainedMotion.sample(snapshot: scene, clip: clip, objectIDs: [selected])
        let seam = clip.tick(atFrame: 15)
        let before = try XCTUnwrap(samples[selected]?.first(where: { $0.tick == seam - 1 }))
        XCTAssertEqual(before.transform.translation.x, 0, accuracy: 0.00001)
    }
}
