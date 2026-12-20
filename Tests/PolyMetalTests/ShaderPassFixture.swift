import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal

enum ShaderPassFixture {
    static let settings = PathTracerSettings(samplesPerPixel: 8, maxBounces: 2,
                                             enableDenoiser: false, enableAOVExport: true)
    static let plan = PathTraceTilePlan(width: 32, height: 32, tileSize: 32, transparentBackground: true)

    static func scene(background: Bool = false) throws -> DocumentSnapshot {
        let mesh = try MeshHandle.buildFromRaw(positions: [[-1,-1,0],[1,-1,0],[1,1,0],[-1,1,0]],
            faceCornerCounts: [4], faceVertexIndices: [0,1,2,3], cornerUVs: [[0,0],[1,0],[1,1],[0,1]]).get().mesh
        let graph = MaterialProgram(nodes: [
            .init("paint", .constant, value: .color([0.25,0.5,0.75,0.25])),
            .init("gain", .constant, value: .float(1.5)),
            .init("alpha", .alpha, inputs: ["color":"paint"]),
            .init("mask", .multiply, inputs: ["a":"alpha","b":"gain"]),
            .init("uv", .uv), .init("s", .x, inputs: ["vector":"uv"]),
            .init("scale", .constant, value: .float(4)),
            .init("tile", .checker, inputs: ["vector":"uv","scale":"scale"]),
            .init("ink", .constant, value: .color([1,0,0,1])),
            .init("print", .ramp, inputs: ["a":"paint","b":"ink","factor":"tile"]),
            .init("out", .emission, inputs: ["color":"paint","strength":"gain"])
        ], output: "out")
        let material = MaterialResource(name: "Paint", shaderGraph: .init(program: graph))
        var doc = DocumentSnapshot.makeEmpty()
        let root = doc.rootCollectionID
        let quad = SceneObject(name: "Panel", collectionID: root,
            kind: .mesh(.init(meshID: mesh.meshID,materialSlots: [material.id])))
        let camera = SceneObject(name: "Camera", collectionID: root,
            transform: CameraMath.cameraWorldTransform(eye: [0,0,2],target: .zero),
            kind: .camera(CameraData(projection: .orthographic(width: 3))))
        doc.meshes[mesh.meshID] = mesh
        doc.materials[material.id] = material
        doc.objects = [quad.id: quad, camera.id: camera]
        doc.objectOrder = [quad.id, camera.id]
        doc.shaderAOVs = [
            .init(name: "Tint", kind: .color, source: .shaderNode, materialID: material.id, nodeID: "paint"),
            .init(name: "Mask", kind: .value, source: .shaderNode, materialID: material.id, nodeID: "mask"),
            .init(name: "Ink", kind: .color, source: .shaderNode, materialID: material.id, nodeID: "print"),
            .init(name: "Across", kind: .value, source: .shaderNode, materialID: material.id, nodeID: "s")
        ]
        if background {
            let back = MaterialResource(name: "Backdrop",baseColorFactor: [0.5,0.25,0.125,1])
            let panel = SceneObject(name: "Background", collectionID: root,
                transform: .init(translation: [0,0,-0.25], scale: [2,2,2]),
                kind: .mesh(.init(meshID: mesh.meshID,materialSlots: [back.id])))
            doc.materials[back.id] = back
            doc.objects[panel.id] = panel
            doc.objectOrder.append(panel.id)
            doc.shaderAOVs[3] = .init(name: "Back",kind: .color,source: .baseColor,materialID: back.id)
        }
        doc.collections[root]?.objectIDs = doc.objectOrder
        doc.renderSettings.activeCameraID = camera.id
        return doc
    }

    static func packet(_ doc: DocumentSnapshot) -> RenderPacket {
        SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, aspectRatio: 1)
    }
}
