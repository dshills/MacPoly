@testable import PolyCore
@testable import PolyEvaluation
import XCTest
import simd

/// Finished smoke in a saved project must never show as out of date when nothing that shapes it changed, not even after an update of the app.
final class VolumeSettledTests: XCTestCase {
    func testFinishedSmokeStaysCurrent() throws {
        // Recorded from the build before node graphs of emitters noticed what they read.
        for (kind, digest) in [(SettledSmoke.plain, "296812b92a9120444960cd10a3420038afde18afa4d3630f27a3e6359ab9b816"), (.bent, "6891e5312d3157e23373da2b181d335604ad5ffee45a3508a5c3439153b651fa"), (.graph, "8056e971889271618f1c684a82bd7c8f9a04ca853519927ff71b7d8619ac1f8d")] {
            let (doc, smoke) = try kind.scene()
            XCTAssertEqual(try VolumeSetup(smoke, in: doc).digest(), digest, "\(kind)")
        }
    }
}

// SCENES
/// Smoke scenes with the same identifiers every time.
enum SettledSmoke: CaseIterable {
    /// A coal and a wall. A coal with modifiers, a shape key and a parent, all in motion. A coal with a node graph that reads nothing else.
    case plain, bent, graph

    private static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))! }

    func scene() throws -> (DocumentSnapshot, ObjectID) {
        var doc = DocumentSnapshot.makeEmpty()
        func add(_ n: Int, _ kind: ObjectKind, at place: SIMD3<Double>, parent: ObjectID? = nil, volume: SceneVolume? = nil) -> ObjectID {
            var object = SceneObject(id: ObjectID(rawValue: Self.id(n)), name: "Part \(n)", collectionID: doc.rootCollectionID, transform: Transform(translation: place),
                                     kind: kind, volume: volume)
            object.parentID = parent
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            return object.id
        }
        func mesh(_ n: Int, _ size: SIMD3<Double>) -> MeshID {
            let mesh = MeshHandle.cube(id: MeshID(rawValue: Self.id(n)), size: size)
            doc.meshes[mesh.meshID] = mesh
            return mesh.meshID
        }
        let wall = add(1, .mesh(.init(meshID: mesh(11, [1, 0.1, 1]))), at: [0, 2.5, 0])
        let cutter = add(2, .mesh(.init(meshID: mesh(12, [0.5, 0.5, 0.5]))), at: [0.4, 0.5, 0]), holder = add(3, .empty, at: [0, 0.5, 0])
        var data = MeshObjectData(meshID: mesh(13, [1, 1, 1]))
        switch self {
        case .plain: break
        case .bent:
            data.modifiers = [ModifierSpec(id: ModifierID(rawValue: Self.id(21)), kind: .boolean(operation: .difference, targetObjectID: cutter))]
            data.shapeKeys = [ShapeKey(id: ShapeKeyID(rawValue: Self.id(22)), name: "Up", weight: 0.5, vertexDeltas: [0: [0, 0.25, 0]])]
        case .graph:
            let node = GeometryNode(id: NodeID(rawValue: Self.id(31)), name: "In", kind: .groupInput), out = GeometryNode(id: NodeID(rawValue: Self.id(32)), name: "Out", kind: .groupOutput)
            data.geometryGraph = GeometryNodeGraph(id: NodeGraphID(rawValue: Self.id(33)), nodes: [node, out], links: [NodeLink(id: Self.id(34), fromNodeID: node.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")])
        }
        let coal = add(4, .mesh(data), at: [0, 0.5, 0], parent: self == .bent ? holder : nil)
        var volume = SceneVolume(kind: .smoke, size: [2, 3, 2])
        volume.simulation = GasSettings(cells: 24, endFrame: 24)
        volume.simulation?.emitters = [GasEmitter(objectID: coal)]
        volume.simulation?.obstacles = [GasObstacle(objectID: wall)]
        let smoke = add(5, .empty, at: [0, 1.5, 0], volume: volume)
        if self == .bent {
            let tracks = [holder, cutter].map { AnimationTrack(target: .objectTranslation($0), keyframes: [
                Keyframe(tick: 0, value: .vec3([0, 0.5, 0]), interpolation: .linear), Keyframe(tick: TimeClock.frameToTicks(frame: 24, fps: 24), value: .vec3([0.5, 0.5, 0]), interpolation: .linear)]) }
            let clip = AnimationClip(id: ClipID(rawValue: Self.id(41)), name: "Moves", fps: 24, startFrame: 0, endFrame: 24, tracks: tracks)
            doc.clips[clip.id] = clip
            doc.renderSettings.activeClipID = clip.id
        }
        return (doc, smoke)
    }
}
