import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

/// Bumps have to lean the right way in the renderer itself, whatever the UV map does.
final class MaterialNodeRenderTests: XCTestCase {
    private func node(_ kind: ShaderNodeKind, _ changes: [String: NodeValue] = [:]) -> ShaderNode {
        var node = kind.fresh()
        node.parameters.merge(changes) { $1 }
        return node
    }

    /// A square of 2 by 2 meters that faces the camera. `turn` moves the corners' places in the UV map on by one each.
    private func normal(rising axis: String, output: String, follow: Bool, turn: Int = 0, mirrored: Bool = false, renderer: OffscreenRenderer) throws -> SIMD3<Float> {
        var places: [SIMD2<Float>] = [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]
        if mirrored { places = places.map { SIMD2(1 - $0.x, $0.y) } }
        let mesh = try MeshHandle.buildFromRaw(positions: [SIMD3(-1, -1, 0), SIMD3(1, -1, 0), SIMD3(1, 1, 0), SIMD3(-1, 1, 0)], faceCornerCounts: [4],
                                               faceVertexIndices: [0, 1, 2, 3], cornerUVs: (0..<4).map { places[($0 + turn) % 4] }).get().mesh
        let place = node(.texCoord), split = node(.separateVector), bump = node(.bump, ["strength": .float(1), "distance": .float(0.5)]), surface = node(.principledOutput)
        func wire(_ a: ShaderNode, _ from: String, _ b: ShaderNode, _ to: String) -> NodeLink { NodeLink(fromNodeID: a.id, fromSocket: from, toNodeID: b.id, toSocket: to) }
        var graph = ShaderNodeGraph(name: "Slope", nodes: [place, split, bump, surface], links: [
            wire(place, output, split, "Vector"), wire(split, axis, bump, "Height"), wire(bump, "Normal", surface, "Normal")])
        let root = CollectionID(), material = MaterialResource(name: "Slope", shaderGraph: graph)
        let square = SceneObject(name: "Square", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        let camera = SceneObject(name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: SIMD3(0, 0, 3), target: .zero),
                                 kind: .camera(CameraData(projection: .orthographic(width: 2))))
        let scene = DocumentSnapshot(rootCollectionID: root, collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [square.id, camera.id])],
                                     objects: [square.id: square, camera.id: camera], objectOrder: [square.id, camera.id], meshes: [mesh.meshID: mesh],
                                     materials: [material.id: material], images: [:])
        graph.maps = ShaderNodeMaps(resolution: 256, surface: follow ? .init(objectID: square.id) : nil)
        let result = try MaterialNodeBaker.bake(graph, for: material.id, in: scene)
        let live = try DocumentReducer.apply(command: result.command(), to: scene, selection: SelectionState()).get().snapshot
        let shown = try renderer.renderDiagnosticLinear(packet: SceneEvaluator().evaluate(snapshot: live, aspectRatio: 1), width: 64, height: 64, mode: .worldNormals)
        let c = shown[32 * 64 + 32]
        return SIMD3(c.x, c.y, c.z) * 2 - 1
    }

    func testBumpsLeanAwayFromRisingGround() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        // U runs to the right and V down, so ground that rises with V leans up. A flat map counts as one meter.
        let steep = Float(0.5 / (1.25 as Double).squareRoot())
        XCTAssertEqual(try normal(rising: "X", output: "UV", follow: false, renderer: renderer).x, -steep, accuracy: 0.02)
        XCTAssertEqual(try normal(rising: "Y", output: "UV", follow: false, renderer: renderer).y, steep, accuracy: 0.02)
        // On the shape itself, meters count and the UV map must not matter.
        for turn in 0..<4 {
            for mirrored in [false, true] {
                let x = try normal(rising: "X", output: "Object", follow: true, turn: turn, mirrored: mirrored, renderer: renderer)
                let y = try normal(rising: "Y", output: "Object", follow: true, turn: turn, mirrored: mirrored, renderer: renderer)
                XCTAssertEqual(x.x, -steep, accuracy: 0.02, "turn \(turn) mirrored \(mirrored)")
                XCTAssertEqual(x.y, 0, accuracy: 0.02, "turn \(turn) mirrored \(mirrored)")
                XCTAssertEqual(y.y, -steep, accuracy: 0.02, "turn \(turn) mirrored \(mirrored)")
                XCTAssertEqual(y.x, 0, accuracy: 0.02, "turn \(turn) mirrored \(mirrored)")
            }
        }
    }
}
