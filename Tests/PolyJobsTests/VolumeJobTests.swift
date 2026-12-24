import Foundation
import PolyCore
import PolyEvaluation
import PolyJobs
import PolyMetal
import PolyStorage
import XCTest

final class VolumeJobTests: XCTestCase {
    private func scene(density: Double?) -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault()
        scene.environment.backgroundColor = .zero
        guard let density else { return scene }
        var mist = SceneObject(name: "Mist", collectionID: scene.rootCollectionID, kind: .empty)
        mist.volume = SceneVolume(kind: .fog, size: [6, 6, 6], look: VolumeLook(density: density, color: [0.9, 0.9, 0.9]), fog: FogShape(edge: 0))
        scene.objects[mist.id] = mist
        scene.objectOrder.append(mist.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(mist.id)
        return scene
    }

    /// Resumed jobs compare these pictures, so a changed volume has to change them.
    func testVolumesChangeTheSignatureOfAFrame() throws {
        var foggy = scene(density: 0.5)
        func frame(_ scene: DocumentSnapshot) throws -> Data {
            try MockFrameRenderBackend().renderFrame(packet: SceneEvaluator().evaluate(snapshot: scene, quality: .full), width: 16, height: 16,
                                                     samplesPerPixel: 1, transparentBackground: false)
        }
        let first = try frame(foggy)
        XCTAssertEqual(try frame(foggy), first)
        let id = try XCTUnwrap(foggy.objects.values.first { $0.volume != nil }?.id)
        foggy.objects[id]?.volume?.look.density = 0.6
        XCTAssertNotEqual(try frame(foggy), first)
    }

    func testScenesInASequenceShowTheirFog() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        var coverage: [Double] = []
        for density in [nil, 0.3] as [Double?] {
            let name = density == nil ? "clear.macpoly" : "foggy.macpoly"
            _ = try PackageWriter().write(snapshot: scene(density: density), to: root.appendingPathComponent(name))
            let asset = SequenceAsset(name, kind: .scene, rate: try RationalRate(24))
            let edit = SequenceTimeline(width: 48, height: 48, rate: try RationalRate(24),
                root: .init(name: "Fog", duration: 1, strips: [SequenceStrip("Scene", source: .asset(asset.id), start: 0, duration: 1)]), assets: [asset])
            let start = Date()
            let pixels = try await SequenceMedia.pixels(SequenceRenderer(timeline: edit, root: root).frame(0))
            print("TIME sequence 48x48 \(name): \(Date().timeIntervalSince(start)) s")
            coverage.append(pixels.reduce(0) { $0 + Double($1.w) } / Double(pixels.count))
        }
        XCTAssertGreaterThan(coverage[1], coverage[0] + 0.1)
    }
}
