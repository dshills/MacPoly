import PolyCore
@testable import PolyStorage
import simd
import XCTest

final class MeshCacheStorageTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("MeshCacheStorage-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func scene() throws -> (doc: DocumentSnapshot, id: ObjectID) {
        let mesh = MeshHandle.cube()
        var doc = DocumentSnapshot.makeEmpty()
        doc = try DocumentReducer.apply(command: .addObject(object: SceneObject(name: "Blob", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID))), mesh: mesh),
                                        to: doc, selection: SelectionState()).get().snapshot
        let id = doc.objectOrder.last!, stored = doc.meshes[doc.objects[id]!.kind.meshData!.meshID]!
        let rest = withExtendedLifetime(stored) { stored.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) } }
        let motion = try MeshMotion(mesh: stored, fps: 24, startFrame: 0, frames: (0..<4).map { frame in rest.map { $0 * (1 + Double(frame) / 7) } })
        let cache = MeshCache(motion: motion, name: "Blob ‘final’.pc2", isPlaying: false, delay: 1.0 / 3, speed: 0.1, repeats: true)
        return (try DocumentReducer.apply(command: .setMeshCaches([id: cache]), to: doc, selection: SelectionState()).get().snapshot, id)
    }

    func testCacheSurvivesASave() throws {
        let (doc, id) = try scene(), url = root.appendingPathComponent("Cache.macpoly")
        let manifest = try PackageWriter().write(snapshot: doc, to: url).manifest
        XCTAssertEqual(manifest.requiredFeatures, ["mesh-cache.v1"])
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        XCTAssertEqual(manifest.inventory.filter { $0.path.hasPrefix("caches/") }.map(\.path), ["caches/\(id.uuidString).mpmotion"])
        let opened = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(opened.isReadOnly)
        XCTAssertEqual(opened.meshCaches, doc.meshCaches)
        XCTAssertEqual(opened.semanticHash(), doc.semanticHash())
        XCTAssertEqual(try PackageWriter().write(snapshot: opened, to: root.appendingPathComponent("Again.macpoly")).manifest.inventory, manifest.inventory)
        var plain = doc
        plain.meshCaches = [:]
        XCTAssertEqual(try PackageWriter().write(snapshot: plain, to: root.appendingPathComponent("Plain.macpoly")).manifest.requiredFeatures, [])
    }

    /// One object can have both, so neither may take the other's place.
    func testCacheAndPhysicsOfOneObjectStayApart() throws {
        var (doc, id) = try scene()
        let mesh = doc.meshes[doc.objects[id]!.kind.meshData!.meshID]!
        let solved = try MeshMotion(mesh: mesh, fps: 24, startFrame: 0, frames: [[SIMD3<Double>](repeating: .one, count: mesh.vertexCount)])
        doc = try DocumentReducer.apply(command: .setPhysicsResult(PhysicsBake(clip: AnimationClip(name: "Physics", endFrame: 2), inputs: "a", motions: [id: solved])),
                                        to: doc, selection: SelectionState()).get().snapshot
        let url = root.appendingPathComponent("Both.macpoly")
        XCTAssertEqual(try PackageWriter().write(snapshot: doc, to: url).manifest.minimumReaderVersion, "1.17.0")
        let opened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(opened.meshMotions, [id: solved])
        XCTAssertEqual(opened.meshCaches, doc.meshCaches)
    }

    func testDamagedCacheIsRefusedByName() throws {
        let (doc, id) = try scene(), url = root.appendingPathComponent("Cache.macpoly")
        _ = try PackageWriter().write(snapshot: doc, to: url)
        let file = url.appendingPathComponent(MotionMember.path(for: id, isCache: true))
        var data = try Data(contentsOf: file)
        data[data.count - 1] ^= 1
        try data.write(to: file)
        XCTAssertThrowsError(try PackageReader().read(at: url)) { XCTAssertTrue($0.localizedDescription.contains("motion cache of ‘Blob’"), $0.localizedDescription) }
        try FileManager.default.removeItem(at: file)
        XCTAssertThrowsError(try PackageReader().read(at: url)) { XCTAssertTrue($0.localizedDescription.contains("‘Blob’"), $0.localizedDescription) }
    }
}
