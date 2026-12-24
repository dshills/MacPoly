import Foundation
import ModelIO
import PolyCore
import PolyEvaluation
import PolyGeometry
import simd
import XCTest
@testable import PolyExchange

/// Positions are compared with those that another program measured in the same file.
final class AlembicTests: XCTestCase {
    private struct Truth: Decodable { let name: String, points: [Double]?, looks: [Double]? }

    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Parity/alembic")

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Alembic-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    private func read(_ url: URL) throws -> ExchangeImportResult { try ExchangeRegistry.read(.abc, from: url) }
    private func fixture() throws -> ExchangeImportResult { try read(Self.fixtures.appendingPathComponent("motion.abc")) }

    private func object(_ name: String, _ doc: DocumentSnapshot) throws -> SceneObject { try XCTUnwrap(doc.objects.values.first { $0.name == name }, name) }

    /// World positions at a time in seconds, without modifiers.
    private func points(_ name: String, _ source: DocumentSnapshot, seconds: Double) throws -> [SIMD3<Double>] {
        var doc = source
        let id = try object(name, doc).id
        if var data = doc.objects[id]?.kind.meshData { data.modifiers = []; doc.objects[id]?.kind = .mesh(data) }
        let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: doc.renderSettings.activeClipID, tick: TimeClock.secondsToTicks(seconds), quality: .full)
        XCTAssertEqual(packet.diagnostics.filter { $0.severity == .error }.map(\.message), [])
        let instance = try XCTUnwrap(packet.instances.first { $0.objectID == id }, name), mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).meshHandle
        return withExtendedLifetime(mesh) { mesh.vertices.map { instance.worldMatrix.transformPoint(SIMD3(pgVec3d: $0.position)) } }
    }

    /// The largest distance from a point of one list to the nearest of the other, both ways.
    private func gap(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> Double {
        func one(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> Double { a.map { p in b.map { simd_distance(p, $0) }.min() ?? .infinity }.max() ?? .infinity }
        return max(one(a, b), one(b, a))
    }

    private func truth() throws -> [String: [Truth]] { try JSONDecoder().decode([String: [Truth]].self, from: Data(contentsOf: Self.fixtures.appendingPathComponent("motion.json"))) }

    func testMotionMatchesTheSource() throws {
        let result = try fixture(), doc = result.snapshot
        try doc.validateMeshCaches()
        XCTAssertEqual(Set(doc.objects.values.map(\.name)), ["Cart", "Box", "Flag", "Grow", "Ball", "Lens", "Path"])
        XCTAssertEqual(try object("Box", doc).parentID, try object("Cart", doc).id)
        XCTAssertEqual(doc.meshCaches.keys.map { doc.objects[$0]!.name }, ["Flag"])
        let clip = try XCTUnwrap(doc.clips.values.first)
        XCTAssertEqual(clip.preciseFPS, 24, accuracy: 1e-9)
        XCTAssertEqual([clip.startFrame, clip.endFrame], [1, 25])
        for (frame, objects) in try truth() {
            let seconds = Double(frame)! / 24
            for item in objects {
                // The ball was measured after smoothing, and the last shape of Grow is not kept.
                guard let list = item.points, item.name != "Ball", item.name != "Grow" || frame == "1" else { continue }
                let wanted = stride(from: 0, to: list.count, by: 3).map { SIMD3(list[$0], list[$0 + 1], list[$0 + 2]) }
                if wanted.count == 1 {
                    let id = try object(item.name, doc).id, pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, tick: TimeClock.secondsToTicks(seconds))
                    let world = try XCTUnwrap(AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: pose)[id])
                    XCTAssertLessThan(simd_distance(world.transformPoint(.zero), wanted[0]), 3e-5, "\(item.name) in frame \(frame)")
                    if let looks = item.looks { XCTAssertLessThan(simd_distance(world.transformDirection([0, 0, -1]), SIMD3(looks[0], looks[1], looks[2])), 3e-5, "\(item.name) in frame \(frame)") }
                    continue
                }
                XCTAssertLessThan(gap(try points(item.name, doc, seconds: seconds), wanted), 3e-5, "\(item.name) in frame \(frame)")
            }
        }
        XCTAssertTrue(result.report.warnings.contains { $0.message.contains("The faces change over time") && $0.message.contains("Grow") })
        // No colors or materials are made up.
        XCTAssertTrue(doc.materials.isEmpty || doc.objects.values.allSatisfy { $0.kind.meshData?.materialSlots.contains { $0 != nil } != true })
    }

    func testCurvesSurfacesAndCamera() throws {
        let doc = try fixture().snapshot
        XCTAssertEqual(try points("Ball", doc, seconds: 0).count, 8, "The cage is kept.")
        guard case .subdivide? = try object("Ball", doc).kind.meshData?.modifiers.first?.kind else { return XCTFail("The ball is a smooth surface.") }
        let path = try XCTUnwrap(object("Path", doc).kind.meshData)
        guard case .curve(let curve)? = doc.geometrySources[path.meshID] else { return XCTFail("The path stays a curve.") }
        XCTAssertEqual(curve.points.count, 5)
        XCTAssertFalse(curve.cyclic)
        let lens = try object("Lens", doc), clip = try XCTUnwrap(doc.clips.values.first)
        XCTAssertEqual(doc.renderSettings.activeCameraID, lens.id)
        for (frame, focal) in [(1, 24.0), (25, 60)] {
            let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, frame: frame)
            XCTAssertEqual(try XCTUnwrap(pose.cameraFocalLengths[lens.id]), focal, accuracy: 1e-3)
        }
    }

    func testRoundTrip() throws {
        try withFolder { folder in
            let doc = try fixture().snapshot, url = folder.appendingPathComponent("Back.abc")
            let report = ExchangeRegistry.preflight(.abc, snapshot: doc)
            XCTAssertFalse(report.isBlocked)
            try ExchangeRegistry.write(.abc, snapshot: doc, to: url, approved: report.requiredLossCodes)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Back.abc"])
            let back = try read(url).snapshot
            XCTAssertEqual(Set(back.objects.values.map(\.name)), Set(doc.objects.values.map(\.name)))
            for frame in [1.0, 7, 13, 25] {
                for name in ["Box", "Flag", "Grow", "Path"] {
                    XCTAssertLessThan(gap(try points(name, back, seconds: frame / 24), try points(name, doc, seconds: frame / 24)), 3e-5, "\(name) in frame \(frame)")
                }
            }
            // The same scene gives the same bytes, and an existing file is left alone.
            let first = try Data(contentsOf: url), again = folder.appendingPathComponent("Again.abc")
            try ExchangeRegistry.write(.abc, snapshot: doc, to: again, approved: report.requiredLossCodes)
            XCTAssertEqual(try Data(contentsOf: again), first)
            XCTAssertThrowsError(try ExchangeRegistry.write(.abc, snapshot: doc, to: url, approved: report.requiredLossCodes))
            XCTAssertEqual(try Data(contentsOf: url), first)
            // Another reader sees the same meshes.
            let asset = MDLAsset(url: url), meshes = asset.childObjects(of: MDLMesh.self)
            XCTAssertEqual(meshes.count, 5)
            XCTAssertEqual(asset.startTime, MDLAsset(url: Self.fixtures.appendingPathComponent("motion.abc")).startTime, accuracy: 1e-6)
            XCTAssertEqual(asset.endTime, 25.0 / 24, accuracy: 1e-6)
        }
    }

    func testMirroredMeshKeepsItsOutside() throws {
        try withFolder { folder in
            var doc = DocumentSnapshot.makeEmpty(name: "Mirror")
            let mesh = MeshHandle.cube()
            doc.meshes[mesh.meshID] = mesh
            let object = SceneObject(name: "Cube", collectionID: doc.rootCollectionID, transform: Transform(translation: [1, 2, 3], scale: [-1, 2, 1]), kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
            doc.objects[object.id] = object
            doc.objectOrder = [object.id]
            doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
            let url = folder.appendingPathComponent("Mirror.abc")
            try ExchangeRegistry.write(.abc, snapshot: doc, to: url, approved: Set(ExchangeLossCode.allCases))
            let back = try read(url).snapshot, made = try self.object("Cube", back)
            XCTAssertLessThan(gap(try points("Cube", back, seconds: 0), try points("Cube", doc, seconds: 0)), 1e-6)
            XCTAssertLessThan(made.transform.matrix.determinant, 0)
            let returned = try XCTUnwrap(back.meshes[made.kind.meshData!.meshID])
            XCTAssertEqual(returned.faces.count, mesh.faces.count)
            XCTAssertEqual(volume(returned), volume(mesh), accuracy: 1e-6, "The faces still look outward.")
        }
    }

    private func volume(_ mesh: MeshHandle) -> Double {
        withExtendedLifetime(mesh) {
            let place = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) }), corners = mesh.corners
            return mesh.faces.reduce(0) { sum, face in
                let ring = (0..<Int(face.cornerCount)).map { place[corners[Int(face.cornerStart) + $0].vertexID]! }
                return sum + (1..<ring.count - 1).reduce(0) { $0 + simd_dot(ring[0], simd_cross(ring[$1], ring[$1 + 1])) / 6 }
            }
        }
    }

    func testDamagedFilesAreRefusedWithAReason() throws {
        try withFolder { folder in
            let good = try Data(contentsOf: Self.fixtures.appendingPathComponent("motion.abc")), url = folder.appendingPathComponent("Bad.abc")
            func message(_ data: Data) throws -> String {
                try data.write(to: url)
                do { _ = try read(url); return "" } catch { return error.localizedDescription }
            }
            XCTAssertTrue(try message(Data([0x89]) + Data("HDF\r\n".utf8) + Data([0x1a, 0x0a]) + Data(count: 64)).contains("HDF5"))
            XCTAssertFalse(try message(Data("Ogawa".utf8)).isEmpty)
            XCTAssertFalse(try message(good.prefix(good.count / 2)).isEmpty)
            var unfinished = good
            unfinished[5] = 0
            XCTAssertFalse(try message(unfinished).isEmpty)
            // Damage anywhere may give an error or a poorer scene, and must never stop the app.
            var seed = UInt64(7)
            for _ in 0..<150 {
                var bad = good
                for _ in 0..<4 {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    bad[Int(seed >> 33) % bad.count] = UInt8(truncatingIfNeeded: seed >> 24)
                }
                _ = try? AlembicImporter.importAlembic(data: bad, name: "Bad")
            }
        }
    }
}
