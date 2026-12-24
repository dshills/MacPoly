import XCTest
import simd
import PolyCore
import PolyStorage

/// The whole way: a library on disk, a shot on disk, and both opened anew for every update.
final class LibraryOrderStorageTests: XCTestCase {
    /// Everything in a scene that is kept as a set, or as a dictionary with numbers for keys.
    private func library() throws -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault()
        let root = scene.rootCollectionID
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="))
        let image = ImageResource(name: "Plate", format: .png, width: 1, height: 1, encodedBytes: png)
        scene.images[image.id] = image
        let paint = MaterialResource(name: "Paint", metallicFactor: 0.3, roughnessFactor: 0.4)
        scene.materials[paint.id] = paint
        let rig = SkeletonResource.makeTwoBoneRig()
        scene.skeletons[rig.id] = rig

        var camera = CameraData()
        camera.viewfinder = CameraViewfinder(guides: [.thirds, .center, .actionSafe, .titleSafe], surround: 0.8,
                                             backdrops: [CameraBackdrop(name: "Plate", source: .picture(image.id))])
        var smoke = SceneVolume(kind: .smoke)
        smoke.simulation?.openSides = Set(GasSettings.Side.allCases)
        let mesh = MeshHandle.cube()
        let skin = MeshSkinBinding.computeAutomaticWeights(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig)
        var deltas = [UInt64: SIMD3<Double>]()
        for vertex in mesh.vertices { deltas[vertex.id] = [0, Double(vertex.id) * 0.01, 0] }
        let body = MeshObjectData(meshID: mesh.meshID, materialSlots: [paint.id], skinBinding: skin,
                                  shapeKeys: [ShapeKey(name: "Lift", weight: 0.5, vertexDeltas: deltas)])
        for command in [DocumentCommand.addObject(object: SceneObject(name: "Shot Camera", collectionID: root, kind: .camera(camera))),
                        .addObject(object: SceneObject(name: "Chimney", collectionID: root, kind: .empty, volume: smoke)),
                        .addObject(object: SceneObject(name: "Body", collectionID: root, kind: .mesh(body)), mesh: mesh)] {
            scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        }
        return scene
    }

    func testUpdatingAnUnchangedLibraryNeverAsks() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "Library.macpoly"), file = folder.appending(path: "Shot.macpoly")
        _ = try PackageWriter().write(snapshot: library(), to: source)
        let empty = DocumentSnapshot.makeEmpty()
        let linked = try DocumentReducer.apply(command: LibraryReview(url: source, mode: .link, destination: empty).command(),
                                               to: empty, selection: .init()).get().snapshot
        _ = try PackageWriter().write(snapshot: linked, to: file)
        let id = try XCTUnwrap(linked.libraryLinks.first).id
        // Kept, so that no two sets share an address.
        var opened = [DocumentSnapshot]()
        for round in 0..<40 {
            let shot = try PackageReader().read(at: file).snapshot
            let review = try LibraryReview(url: source, mode: .resync(id), destination: shot)
            opened += [shot, review.assets]
            XCTAssertEqual(review.plan.conflicts.map { "\($0.label): \($0.field)" }, [], "round \(round)")
            XCTAssertEqual(review.plan.changes.updated + review.plan.changes.retainedOverrides, 0, "round \(round)")
        }
    }
}
