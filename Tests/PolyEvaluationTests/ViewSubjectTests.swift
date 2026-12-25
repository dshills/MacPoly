import PolyCore
import PolyStorage
import XCTest
import simd
@testable import PolyEvaluation

/// The view turns and zooms around what somebody looks at, and not around the middle of a painted sky.
final class ViewSubjectTests: XCTestCase {
    private struct Shot { let packet: RenderPacket; let eye, back: SIMD3<Double>; let focal: Double }

    private static let examples = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Examples")

    private func shot(_ name: String) throws -> Shot {
        let scene = try PackageReader().read(at: Self.examples.appending(path: "\(name).macpoly"), recoveryAvailable: false).snapshot
        let id = try XCTUnwrap(scene.renderSettings.activeCameraID, name), object = try XCTUnwrap(scene.objects[id], name)
        guard case .perspective(let focal)? = object.kind.cameraData?.projection else { throw XCTSkip("\(name) has no perspective camera") }
        let world = scene.worldMatrix(objectID: id), eye = world.columns.3, back = world.columns.2
        let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: scene.renderSettings.activeClipID, frame: 0, quality: .viewport)
        return Shot(packet: packet, eye: SIMD3(eye.x, eye.y, eye.z), back: simd_normalize(SIMD3(back.x, back.y, back.z)), focal: focal)
    }

    private func place(_ shot: Shot, _ eye: SIMD3<Double>? = nil) throws -> ViewSubject.Place {
        try XCTUnwrap(ViewSubject.Place(eye: eye ?? shot.eye, back: shot.back, focalLengthMM: shot.focal))
    }

    /// The village stands about 36 m away and its sky far behind it. The old turning point lay in between, so zooming in
    /// went past the village, and the app remembered that place.
    func testZoomingIntoTheVillageNoLongerEndsAtItsSky() throws {
        let village = try shot("VillageGameSet")
        let first = try place(village)
        XCTAssertFalse(ViewSubject.isLost(at: first, in: village.packet), "The first opening shows the village")
        let found = try XCTUnwrap(ViewSubject.find(from: first, in: village.packet))
        XCTAssertFalse(found.isBackdrop)
        XCTAssertEqual(found.depth, 36, accuracy: 8)

        let old = simd_dot(village.eye - village.packet.sceneBounds.center, village.back)
        XCTAssertGreaterThan(old, 50)
        let past = try place(village, village.eye - village.back * (old * 0.95))
        XCTAssertTrue(ViewSubject.isLost(at: past, in: village.packet), "The remembered place shows only the sky")
        let near = try place(village, village.eye - village.back * (found.depth * 0.6))
        XCTAssertFalse(ViewSubject.isLost(at: near, in: village.packet), "Zooming in now stays at the village")
    }

    /// Where the artists aimed: between the two fighters stands the moon, and behind the dragon a far mountain.
    func testTheSubjectWinsOverWhatStandsFarBehindIt() throws {
        for (name, depth) in [("MoonlitDuel", 8.7), ("EmberDragon", 21), ("SkyWhale", 44), ("SlowMorning", 17), ("TurtleReef", 1.7), ("SantoriniSunsetVilla", 12)] {
            let shot = try shot(name), found = try XCTUnwrap(ViewSubject.find(from: try place(shot), in: shot.packet), name)
            XCTAssertFalse(found.isBackdrop, name)
            XCTAssertEqual(found.depth, depth, accuracy: depth * 0.5, name)
        }
    }

    func testEveryExampleTurnsAroundWhatItShows() throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: Self.examples.path).filter { $0.hasSuffix(".macpoly") }.map { String($0.dropLast(8)) }.sorted()
        XCTAssertGreaterThan(names.count, 60)
        for name in names {
            try autoreleasepool {
                let shot = try shot(name), place = try place(shot), start = ContinuousClock.now
                let found = ViewSubject.find(from: place, in: shot.packet), took = ContinuousClock.now - start
                let depth = found?.depth ?? -1, old = simd_dot(shot.eye - shot.packet.sceneBounds.center, shot.back)
                print("subject \(name) depth \(String(format: "%.2f", depth)) before \(String(format: "%.2f", old)) backdrop \(found?.isBackdrop ?? true) \(took)")
                XCTAssertGreaterThan(depth, 0.05, name)
                XCTAssertFalse(ViewSubject.isLost(at: place, in: shot.packet), name)
            }
        }
    }
}
