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

    func testStaticGLTFKeepsAuthoredNamesSidecarAuthorizationAndPartialPreviews() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var bytes = Data()
        for value: Float in [0, 0, 0, 1, 0, 0, 0, 1, 0] {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
        }
        try bytes.write(to: folder.appendingPathComponent("Triangle.bin"))
        let triangle: [String: Any] = ["attributes": ["POSITION": 0], "targets": [["POSITION": 0]]]
        func write(_ format: ExchangeFormat, withPoints: Bool) throws -> URL {
            let url = folder.appendingPathComponent("Triangle").appendingPathExtension(format.rawValue)
            var primitives = [triangle]
            if withPoints { primitives.append(["attributes": ["POSITION": 0], "mode": 0]) }
            var root: [String: Any] = [
                "asset": ["version": "2.0"], "scene": 0, "scenes": [["nodes": [0]]],
                "nodes": [["name": " Bolt ", "mesh": 0]], "meshes": [["primitives": primitives]],
                "accessors": [["bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3", "min": [0, 0, 0], "max": [1, 1, 0]]],
                "bufferViews": [["buffer": 0, "byteLength": bytes.count]], "buffers": [["byteLength": bytes.count]]
            ]
            if format == .glb {
                try GLTFExchange.pack(root: root, bytes: bytes).write(to: url)
            } else {
                root["buffers"] = [["byteLength": bytes.count, "uri": "Triangle.bin"]]
                try JSONSerialization.data(withJSONObject: root).write(to: url)
            }
            return url
        }

        for format in [ExchangeFormat.glb, .gltf] {
            let url = try write(format, withPoints: false)
            var settings = SceneImportSettings()
            for still in [false, true] {
                settings.staticOnly = still
                let options = SceneReadOptions(staticOnly: still)
                if format == .gltf {
                    XCTAssertThrowsError(try ExchangeRegistry.read(format, from: url, options: options))
                    XCTAssertThrowsError(try settings.read(url))
                }
                let raw = try ExchangeRegistry.read(format, from: url, authorizedRoot: folder, options: options)
                let imported = try settings.read(url, folder: folder)
                for result in [raw.remembering(url), imported] {
                    let object = try XCTUnwrap(result.snapshot.objects.values.first)
                    XCTAssertEqual(object.name, "Bolt")
                    XCTAssertEqual(object.importSource?.part, " Bolt ")
                    XCTAssertEqual(object.kind.meshData?.shapeKeys.count, still ? 0 : 1)
                }
            }

            // One unsupported primitive allows a view-only preview. Stripping
            // motion must never turn it into a complete, replaceable import.
            let partial = try write(format, withPoints: true)
            settings.staticOnly = true
            XCTAssertThrowsError(try settings.read(partial, folder: folder))
            settings.allowsPartialPreview = true
            let preview = try settings.read(partial, folder: folder)
            XCTAssertTrue(preview.isPartialPreview && preview.snapshot.isReadOnly)
            XCTAssertTrue(preview.snapshot.objects.values.allSatisfy { $0.importSource == nil })
            XCTAssertEqual(preview.snapshot.objects.values.first?.kind.meshData?.shapeKeys.count, 1)
            XCTAssertThrowsError(try SceneImportPlan.add([preview], to: .makeEmpty()))
        }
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
