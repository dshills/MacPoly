@testable import PolyCore
import PolyEvaluation
import PolyStorage
import simd
import XCTest

/// Imported characters that wait in a library since before they carried their bones. Nobody opens a library, so they are repaired on the way out.
final class LibraryFigureTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "library-figure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func applied(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func moved(_ id: ObjectID, by offset: SIMD3<Double>, in scene: DocumentSnapshot) throws -> DocumentSnapshot {
        var place = try XCTUnwrap(scene.objects[id]).transform
        place.translation += offset
        return try applied(.setTransform(objectID: id, transform: place), to: scene)
    }

    /// A body and a jacket on the same bones, standing apart from the origin, as an earlier version stored them.
    private func cast() throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Cast")
        let hips = JointID(), chest = JointID(), home = CollectionID()
        var rig = SkeletonResource(name: "Bones", joints: [
            JointNode(id: hips, name: "Hips", restLocalTransform: Transform(translation: [5, 1, 0]), boneLength: 1),
            JointNode(id: chest, name: "Chest", parentJointID: hips, restLocalTransform: Transform(translation: [0, 1, 0]), boneLength: 1)])
        rig.recomputeInverseBindMatrices()
        rig.poseOverrides[chest] = Transform(translation: [0, 1, 0], rotation: Quatd(axis: [0, 0, 1], angleDegrees: 40))
        doc.skeletons[rig.id] = rig
        doc.collections[home] = CollectionNode(id: home, name: "Hero", parentID: doc.rootCollectionID)
        doc.collections[doc.rootCollectionID]?.childCollectionIDs.append(home)
        for name in ["Body", "Jacket"] {
            let mesh = MeshHandle.cube(size: [1, 2, 1])
            var weights = [UInt64: VertexSkinInfluence]()
            for corner in mesh.vertices {
                weights[corner.id] = corner.position.y > 0 && name == "Body" ? VertexSkinInfluence(jointIndices: [0, 1, 0, 0], weights: [0.2, 0.8, 0, 0]) : VertexSkinInfluence(jointIndices: [1, 0, 0, 0])
            }
            let object = SceneObject(name: name, collectionID: home, transform: Transform(translation: name == "Body" ? [5, 1, 0] : [5, 1.5, 0]),
                                     kind: .mesh(.init(meshID: mesh.meshID, skinBinding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: weights))))
            doc.meshes[mesh.meshID] = mesh
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[home]?.objectIDs.append(object.id)
        }
        try doc.validateLibraryClosure()
        return doc
    }

    private func saved(_ scene: DocumentSnapshot, _ name: String = "Cast") throws -> URL {
        let url = folder.appending(path: "\(name).macpoly")
        _ = try PackageWriter().write(snapshot: scene, to: url)
        return url
    }

    private func id(_ name: String, _ scene: DocumentSnapshot) throws -> ObjectID { try XCTUnwrap(scene.objects.values.first { $0.name == name }, name).id }

    /// Every point of the meshes with bones, in the world.
    private func points(_ scene: DocumentSnapshot) throws -> [ObjectID: [SIMD3<Double>]] {
        let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: nil, frame: 0, quality: .full)
        var result = [ObjectID: [SIMD3<Double>]]()
        for instance in packet.instances where scene.objects[instance.objectID]?.kind.meshData?.skinBinding != nil {
            let mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh
            result[instance.objectID] = withExtendedLifetime(mesh) {
                mesh.vertices.map { instance.worldMatrix.transformPoint([Double($0.position.x), Double($0.position.y), Double($0.position.z)]) }
            }
        }
        return result
    }

    /// The whole figure goes along when its body is moved.
    private func assertWhole(_ scene: DocumentSnapshot, _ body: ObjectID, count: Int, _ note: String, line: UInt = #line) throws {
        let before = try points(scene), after = try points(moved(body, by: [2, 0, -1], in: scene))
        XCTAssertEqual(before.count, count, note, line: line)
        for (id, old) in before {
            let new = try XCTUnwrap(after[id])
            XCTAssertLessThan(zip(old, new).map { simd_distance($0 + [2, 0, -1], $1) }.max() ?? .infinity, 1e-5, "\(note), \(scene.objects[id]?.name ?? "")", line: line)
        }
    }

    private func shape(_ points: [SIMD3<Double>]) -> [SIMD3<Double>] { points.map { $0 - points[0] } }

    func testAFigureFromAnOlderLibraryMovesInOnePiece() throws {
        let cast = try cast(), url = try saved(cast), source = try LibraryArchive.read(url), empty = DocumentSnapshot.makeEmpty(name: "Set")
        XCTAssertNil(source.skeletons.values.first?.carrier)
        let look = try points(source)
        for mode in [LibraryImport.append, .appendReuse, .link] {
            let review = try LibraryReview(url: url, mode: mode, destination: empty)
            XCTAssertEqual(review.plan.sourceHash, source.semanticHash(), "The link remembers the file as it is.")
            let scene = try applied(review.command(), to: empty)
            try assertWhole(scene, id("Body", scene), count: 2, "whole library")
        }
        let body = try id("Body", source), home = try XCTUnwrap(source.collections.values.first { $0.name == "Hero" }).id
        for target in [AssetTarget(kind: .object, id: body.rawValue), AssetTarget(kind: .collection, id: home.rawValue)] {
            for method in [AssetMethod.append, .reuse, .link] {
                let made = try AssetImport(target, from: source, path: "Cast.macpoly", method: method, into: empty)
                let scene = try applied(made.command, to: empty), here = try id("Body", scene)
                try assertWhole(scene, here, count: 2, "\(target.kind) \(method)")
                // It also arrives in its own shape, wherever the library keeps it.
                let old = try XCTUnwrap(look[body]), new = try XCTUnwrap(points(scene)[here])
                XCTAssertLessThan(zip(shape(old), shape(new)).map { simd_distance($0, $1) }.max() ?? .infinity, 1e-5, "\(target.kind) \(method)")
            }
        }
    }

    func testALinkThatIsMadeNowStaysQuiet() throws {
        var source = try LibraryArchive.read(saved(cast()))
        let empty = DocumentSnapshot.makeEmpty(name: "Set"), target = try AssetTarget(kind: .object, id: id("Body", source).rawValue)
        var scene = try applied(AssetImport(target, from: source, path: "Cast.macpoly", method: .link, into: empty).command, to: empty)
        scene = try moved(id("Body", scene), by: [3, 0, 0], in: scene)
        try assertUpdates(scene, from: &source, "made now")
    }

    /// The link was made by an earlier version. The project got its repair when it was opened, and the figure has been moved since.
    func testAnOlderLinkDoesNotAskAboutTheRepair() throws {
        let start = try LibraryArchive.read(saved(cast())), empty = DocumentSnapshot.makeEmpty(name: "Set")
        let plan = try LibraryService.prepare(.link, source: start, path: "Cast.macpoly", destination: empty, isFile: true)
        let old = try applied(plan.command(), to: empty)
        XCTAssertNil(old.skeletons.values.first?.carrier)
        // Moved as a whole after the repair, or before it, which left the bones behind.
        let both = try ["Body", "Jacket"].reduce(old) { try moved(id($1, $0), by: [3, 0, 0], in: $0) }
        for (note, scene) in [("moved after", try moved(id("Body", old), by: [3, 0, 0], in: old.carryingFigures())), ("moved before", both.carryingFigures())] {
            XCTAssertNotNil(scene.skeletons.values.first?.carrier, note)
            var source = start
            try assertUpdates(scene, from: &source, note)
            // The library was opened and saved in the meantime, which repaired it as well.
            source = start.carryingFigures()
            XCTAssertNotEqual(source, start)
            source.generation += 1
            try assertUpdates(scene, from: &source, "\(note), repaired library")
        }
    }

    /// These two files came from an earlier version.
    func testTheFigureOfARealOlderLinkStaysWhereItIs() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Fixtures/EarlierLink")
        let start = try LibraryArchive.read(root.appending(path: "Cast.macpoly")), set = try LibraryArchive.read(root.appending(path: "Set.macpoly")).carryingFigures()
        let figure = try XCTUnwrap(set.objects.values.first { $0.kind.meshData?.skinBinding != nil }).id, scene = try moved(figure, by: [3, 0, 0], in: set)
        var source = start
        try assertUpdates(scene, from: &source, "fixture")
        source = start.carryingFigures()
        source.generation += 1
        try assertUpdates(scene, from: &source, "fixture, repaired library")
    }

    /// Nothing changes and nothing is asked while the library is the same. A new color arrives, and the figure keeps its place.
    private func assertUpdates(_ start: DocumentSnapshot, from source: inout DocumentSnapshot, _ note: String, line: UInt = #line) throws {
        var scene = start
        let look = try points(scene), link = try XCTUnwrap(scene.libraryLinks.first).id
        for name in [nil, "First", "Second"] as [String?] {
            if let name {
                source.generation += 1
                for id in source.skeletons.keys { source.skeletons[id]?.name = name }
            }
            let plan = try LibraryService.prepare(.resync(link), source: source, path: "Cast.macpoly", destination: scene)
            XCTAssertEqual(plan.conflicts.map { "\($0.label): \($0.field)" }, [], note, line: line)
            XCTAssertEqual(plan.changes.added + plan.changes.removed, 0, note, line: line)
            guard plan.conflicts.isEmpty else { return }
            scene = try applied(plan.command(), to: scene)
            XCTAssertEqual(scene.objects.mapValues(\.transform), start.objects.mapValues(\.transform), note, line: line)
            XCTAssertEqual(scene.objects.mapValues(\.parentID), start.objects.mapValues(\.parentID), note, line: line)
            XCTAssertEqual(scene.skeletons.mapValues(\.carrier), start.skeletons.mapValues(\.carrier), note, line: line)
            XCTAssertEqual(try points(scene), look, note, line: line)
            if let name { XCTAssertEqual(scene.skeletons.values.first?.name, name, note, line: line) }
        }
    }
}
