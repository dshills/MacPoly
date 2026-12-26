import PolyCore
import XCTest
@testable import PolyStorage

final class BounceLimitStorageTests: XCTestCase {
    func testTheLimitIsKeptAndOtherProjectsStayAsTheyAre() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for limit in [0, 0.5, 10] {
            var scene = DocumentSnapshot.makeDefault()
            scene.renderSettings.realistic = PathTracerSettings(bounceLimit: limit)
            let file = folder.appendingPathComponent("\(limit).macpoly")
            _ = try PackageWriter().write(snapshot: scene, to: file)
            XCTAssertEqual(try PackageReader().read(at: file).snapshot.renderSettings.realistic?.bounceLimit, limit)
            for name in ["manifest.json", "render.json"] {
                let text = try String(contentsOf: file.appendingPathComponent(name), encoding: .utf8)
                XCTAssertEqual(text.contains(name == "render.json" ? "bounceLimit" : "bounce-limit.v1"), limit > 0, "\(name) with \(limit)")
            }
        }
    }

    func testCheckpointsWithoutALimitStayAsTheyAre() throws {
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(PathTracerSettings()), as: UTF8.self).contains("bounceLimit"))
        let limited = PathTracerSettings(bounceLimit: 10)
        XCTAssertEqual(try JSONDecoder().decode(PathTracerSettings.self, from: JSONEncoder().encode(limited)), limited)
        XCTAssertEqual(RenderSettings(realistic: limited).pathTracing().bounceLimit, 10)
        XCTAssertEqual(RenderSettings(realistic: limited).pathTracing(bounceLimit: 0).bounceLimit, 0)
        for preset in RealisticPreset.builtIn { XCTAssertEqual(preset.applied(to: limited).bounceLimit, 10) }
    }
}
