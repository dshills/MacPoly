import Foundation
import XCTest
import PolyCore
import PolyStorage

final class LayeredActionsStorageTests: XCTestCase {
    func testRationalRateAndLayerRoundTrip() throws {
        var doc = DocumentSnapshot.makeDefault()
        let track = AnimationTrack(target: .objectTranslation(doc.objectOrder[0]),
                                   keyframes: [.init(tick: 0, value: .vec3(.zero))])
        var shot = AnimationClip(name: "Shot", tracks: [track])
        shot.action = ActionSettings(frameRate: try RationalRate(30_000, 1001),
            channels: [.init(trackID: track.id, group: "Root", modifiers: [.wave(amplitude: 0.25, hertz: 2)])],
            markers: [.init(name: "A", tick: 0)])
        shot.action = shot.layered()
        doc.clips[shot.id] = shot
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let written = try PackageWriter().write(snapshot: doc, to: url)
        XCTAssertEqual(written.manifest.minimumReaderVersion, "1.7.0")
        XCTAssertTrue(written.manifest.requiredFeatures.contains("layered-actions.v1"))
        let loaded = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(loaded.isReadOnly)
        XCTAssertEqual(loaded.clips[shot.id], shot)
        XCTAssertEqual(loaded.semanticHash(), doc.semanticHash())
    }
}
