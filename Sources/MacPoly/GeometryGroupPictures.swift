#if DEBUG
import AppKit
import PolyCore
import SwiftUI

extension InterfacePicture {
    /// Two houses of different sizes under one roof group, and a garden path with a fence.
    private static func village(_ state: DocumentEditorState) -> [ObjectID] {
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        let root = state.snapshot.rootCollectionID, skin = state.snapshot.materials.keys.sorted().first
        func house(_ name: String, _ size: SIMD3<Double>, _ x: Double) -> (SceneObject, MeshHandle) {
            let mesh = MeshHandle.cube(size: size)
            return (SceneObject(name: name, collectionID: root, transform: Transform(translation: [x, size.y / 2, 0]), kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [skin]))), mesh)
        }
        let homes = [house("House", [2.4, 1.6, 3], -2), house("Barn", [3.6, 1.8, 2.2], 2.2)]
        let path = SceneObject(name: "Fence", collectionID: root, kind: .mesh(.init(meshID: MeshID(), materialSlots: [skin])))
        let points: [SIMD3<Double>] = [[-4.5, 0, 2.4], [-1.5, 0, 3.4], [1.5, 0, 2.8], [4.8, 0, 3.2]]
        _ = state.commit(.batch(commands: [.deleteObjects(objectIDs: old, keepChildren: false)] + homes.map { .addObject(object: $0.0, mesh: $0.1) }
            + [.addGeometry(object: path, source: .curve(.init(points: points.map { CurvePoint($0) }, basis: .nurbs)))], label: "Set Up Picture"))
        state.useGeometryGroup(GeometryReadyGroup.roof.groupID, named: "Gable Roof", on: homes.map(\.0.id))
        state.useGeometryGroup(GeometryReadyGroup.fence.groupID, named: "Fence", on: [path.id])
        state.frameVisibleScene()
        return homes.map(\.0.id) + [path.id]
    }

    private static func groups(_ name: String, light: Bool, small: Bool = false, select: Int = 0, editor: Bool = true,
                               _ prepare: @escaping @MainActor (GeometryNodeSession, GeometryNodeGraph) -> Void = { _, _ in }) -> InterfacePicture {
        InterfacePicture("groups-" + name + (small ? "-small" : "") + (light ? "-light" : ""), size: small ? NSSize(width: 1024, height: 700) : NSSize(width: 1728, height: 1080),
                         appearance: light ? .light : .dark, settle: 2500) { controller in
            let state = controller.macPolyDocument.editorState
            let ids = village(state)
            _ = state.commit(.selectObjects(ids: [ids[select]]))
            state.shadingMode = .materialPreview
            guard editor, let graph = state.snapshot.objects[ids[select]]?.kind.meshData?.geometryGraph else { return }
            let session = GeometryNodeSession()
            prepare(session, graph)
            GeometryNodeSession.prepared = session
            state.openNodeEditor(mode: .geometry)
        }
    }

    static let geometryGroups: [InterfacePicture] = [false, true].flatMap { light -> [InterfacePicture] in
        [groups("scene", light: light, editor: false)] + [false, true].flatMap { small in
            [groups("chosen", light: light, small: small) { $0.chosen = Set($1.nodes.filter { $0.kind == .group }.map(\.id)) },
             groups("inside", light: light, small: small, select: 2) { session, graph in
                session.path = graph.nodes.filter { $0.kind == .group }.map(\.id)
                let inside = GeometryOpenGroup(root: graph, path: session.path).graph.nodes
                session.chosen = Set(inside.filter { ["Top Rail", "Lower Rail", "Both Rails"].contains($0.name) }.map(\.id))
             }]
        }
    }
}
#endif
