import Foundation
import PolyCore
import XCTest
@testable import PolyExchange

/// The import window without its window.
final class SceneImportPlanTests: XCTestCase {
    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/Parity")
    private func file(_ path: String) -> URL { Self.fixtures.appendingPathComponent(path) }

    func testSummaryUsesPlainWords() throws {
        let walk = SceneImportSummary(try SceneImportSettings().read(file("usd/motion.usda"))), text = walk.contents.map(\.text)
        XCTAssertTrue(text.contains { $0.contains("character") && $0.contains("bones") }, "\(text)")
        XCTAssertTrue(text.contains { $0.hasPrefix("Animation, ") && $0.hasSuffix("seconds") }, "\(text)")
        XCTAssertTrue(walk.isAnimated)
        XCTAssertNotNil(walk.size)
        let flag = SceneImportSummary(try SceneImportSettings().read(file("alembic/motion.abc"))).contents.map(\.text)
        XCTAssertTrue(flag.contains("1 shape with moving points"), "\(flag)")
        XCTAssertTrue(flag.contains("Animation, 1 second"), "\(flag)")
        XCTAssertTrue(flag.contains("1 camera"), "\(flag)")
        XCTAssertEqual(SceneImportSummary.describe([0.5, 0.25, 0.1]), "50 × 25 × 10 cm")
        XCTAssertEqual(SceneImportSummary.describe([12, 3.456, 0.1]), "12 × 3.46 × 0.1 m")
    }

    func testSettingsChangeWhatIsReadAndSurviveOtherVersions() throws {
        var settings = SceneImportSettings()
        let usual = try settings.read(file("alembic/motion.abc"))
        settings.staticOnly = true
        settings.alembicUnit = .centimeters
        let still = try settings.read(file("alembic/motion.abc"))
        XCTAssertTrue(still.snapshot.clips.isEmpty && still.snapshot.meshCaches.isEmpty)
        XCTAssertEqual(still.bounds.extents.x, usual.bounds.extents.x / 100, accuracy: 1e-6)
        XCTAssertEqual(try JSONDecoder().decode(SceneImportSettings.self, from: JSONEncoder().encode(settings)), settings)
        let odd = try JSONDecoder().decode(SceneImportSettings.self, from: Data(#"{"addsToScene":false,"alembicUnit":"furlongs","gltfFramesPerSecond":9000,"new":1}"#.utf8))
        XCTAssertFalse(odd.addsToScene)
        XCTAssertEqual(odd.alembicUnit, .meters)
        XCTAssertEqual(odd.framesPerSecond, TimeClock.maxFPS)
        XCTAssertThrowsError(try settings.read(URL(fileURLWithPath: "/tmp/notes.txt")))
    }

    func testSeveralFilesBecomeOneStepAndMove() throws {
        let results = try ["alembic/motion.abc", "usd/motion.usda"].map { try SceneImportSettings().read(file($0)) }
        let empty = DocumentSnapshot.makeEmpty(name: "Stage"), plan = try SceneImportPlan.add(results, to: empty)
        let total = results.reduce(0) { $0 + $1.snapshot.objects.count }
        XCTAssertEqual(plan.objects.count, total)
        XCTAssertEqual(plan.snapshot.clips.count, 2)
        XCTAssertEqual(plan.snapshot.meshCaches.count, results.reduce(0) { $0 + $1.snapshot.meshCaches.count })
        XCTAssertEqual(plan.snapshot.renderSettings.activeClipID, plan.clip)
        XCTAssertEqual(plan.snapshot.clips[try XCTUnwrap(plan.clip)]?.endFrame, 25, "The first file sets the timeline.")
        // The one command does all of it.
        let applied = try DocumentReducer.apply(command: plan.command, to: empty, selection: SelectionState()).get().snapshot
        XCTAssertEqual(applied.semanticHash(), plan.snapshot.semanticHash())
        // A scene that already moves keeps its own animation.
        let next = try SceneImportPlan.add([results[1]], to: plan.snapshot)
        XCTAssertNil(next.clip)
        XCTAssertEqual(next.snapshot.renderSettings.activeClipID, plan.clip)
        XCTAssertEqual(try SceneImportPlan.scene(results).objects.count, total)
        XCTAssertEqual(try SceneImportPlan.scene([results[0]]).semanticHash(), results[0].snapshot.semanticHash())
    }
}
