#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import SwiftUI

extension InterfacePicture {
    /// A winding path, a floor and a boulder, with a ready graph on the floor.
    private static func stage(_ state: DocumentEditorState, _ starter: GeometryStarter) -> ObjectID {
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        let floor = MeshHandle.plane(width: 8, depth: 6, segX: 24, segZ: 18), rock = MeshHandle.uvSphere(radius: 0.9)
        let root = state.snapshot.rootCollectionID, skin = state.snapshot.materials.keys.sorted().first
        let path = SceneObject(name: "Garden Path", collectionID: root, renderVisible: false, kind: .mesh(.init(meshID: MeshID())))
        let boulder = SceneObject(name: "Boulder", collectionID: root, transform: Transform(translation: [0.6, 0.3, 0.2]),
                                  kind: .mesh(.init(meshID: rock.meshID, materialSlots: [skin])))
        let host = SceneObject(name: "Garden", collectionID: root, kind: .mesh(.init(meshID: floor.meshID, materialSlots: [skin])))
        let points: [SIMD3<Double>] = [[-3.5, 0, 1.5], [-1.5, 0.3, -1.5], [1.2, 0.2, 1.4], [3.5, 0.6, -1]]
        var graph = starter.graph(path: .object(path.id), avoiding: boulder.id)
        if starter == .scatterAvoiding { graph.inputValues["clearance"] = .float(0.5) }
        _ = state.commit(.batch(commands: [
            .deleteObjects(objectIDs: old, keepChildren: false), .addObject(object: boulder, mesh: rock), .addObject(object: host, mesh: floor),
            .addGeometry(object: path, source: .curve(.init(points: points.map { CurvePoint($0) }, basis: .nurbs))),
            .setGeometryGraph(objectID: host.id, graph: graph), .selectObjects(ids: [host.id])], label: "Set Up Picture"))
        state.frameVisibleScene()
        return host.id
    }

    /// One view in a window of its own. A real popover or sheet needs a visible anchor, which nothing off screen has.
    private static func alone(_ name: String, _ size: NSSize, light: Bool, starter: GeometryStarter = .vine,
                              _ view: @escaping @MainActor (DocumentEditorState, SceneObject) -> AnyView?) -> InterfacePicture {
        InterfacePicture(name + (light ? "-light" : ""), size: NSSize(width: 1100, height: 800), appearance: light ? .light : .dark, settle: 2500) { controller in
            let state = controller.macPolyDocument.editorState
            let id = stage(state, starter)
            guard let object = state.snapshot.objects[id], let content = view(state, object) else { return }
            let host = NSHostingController(rootView: content.frame(width: size.width, height: size.height, alignment: .top)
                .background(state.preferences.appearance.palette(scheme: light ? .light : .dark).sidebar))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(origin: NSPoint(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20), size: size), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }

    /// The ready building by itself, as an artist sees it first.
    static let building: [InterfacePicture] = [false, true].map { light in
        InterfacePicture("nodes-street" + (light ? "-light" : ""), appearance: light ? .light : .dark, settle: 4000) { controller in
            let state = controller.macPolyDocument.editorState, id = stage(state, .building)
            let others = state.snapshot.objectOrder.filter { $0 != id && state.snapshot.objects[$0]?.kind.meshData != nil }
            _ = state.commit(.batch(commands: [.deleteObjects(objectIDs: others, keepChildren: false), .selectObjects(ids: [])], label: "Set Up Picture"))
            state.shadingMode = .materialPreview
            state.frameVisibleScene()
        }
    }

    static let geometry: [InterfacePicture] = [false, true].flatMap { light -> [InterfacePicture] in
        GeometryStarter.allCases.map { starter in
            InterfacePicture("nodes-\(starter.rawValue)" + (light ? "-light" : ""), appearance: light ? .light : .dark, settle: 2500) { controller in
                let state = controller.macPolyDocument.editorState
                _ = stage(state, starter)
                state.shadingMode = .materialPreview
                state.openNodeEditor(mode: .geometry)
            }
        } + [
            alone("nodes-menu", NSSize(width: 330, height: 440), light: light) { _, _ in AnyView(GeometryNodeMenu { _ in }) },
            alone("groups-menu", NSSize(width: 330, height: 440), light: light) { state, object in
                state.useGeometryGroup(GeometryReadyGroup.roof.groupID, named: "Gable Roof", on: [object.id])
                return AnyView(GeometryNodeMenu(snapshot: state.snapshot) { _ in })
            },
            alone("groups-settings", NSSize(width: 340, height: 460), light: light) { state, object in
                state.useGeometryGroup(GeometryReadyGroup.roof.groupID, named: "Gable Roof", on: [object.id])
                guard let graph = state.snapshot.objects[object.id]?.kind.meshData?.geometryGraph, let node = graph.nodes.first(where: { $0.kind == .group }) else { return nil }
                return AnyView(GeometryGroupSettings(editor: state, host: object.id, graph: GeometryOpenGroup(root: graph, path: [node.id]).graph) { _, _ in })
            },
            alone("groups-inspector", NSSize(width: 330, height: 520), light: light) { state, object in
                _ = state.commit(.setGeometryGraph(objectID: object.id, graph: nil))
                state.useGeometryGroup(GeometryReadyGroup.roof.groupID, named: "Gable Roof", on: [object.id])
                guard let now = state.snapshot.objects[object.id], let graph = now.kind.meshData?.geometryGraph else { return nil }
                return AnyView(GeometryGraphInspector(editor: state, object: now, graph: graph).padding(12))
            },
            alone("groups-heading", NSSize(width: 230, height: 230), light: light) { state, object in
                state.useGeometryGroup(GeometryReadyGroup.roof.groupID, named: "Gable Roof", on: [object.id])
                guard let graph = state.snapshot.objects[object.id]?.kind.meshData?.geometryGraph, let input = graph.inputs.first(where: { $0.name == "Width" }) else { return nil }
                return AnyView(GeometryInputForm(input: input, graph: graph) { _ in })
            },
            alone("groups-search", NSSize(width: 560, height: 420), light: light) { state, _ in AnyView(CommandPaletteView(editorState: state, query: "node group")) },
            alone("nodes-inputs", NSSize(width: 330, height: 420), light: light) { state, object in
                AnyView(GeometryGraphInspector(editor: state, object: object, graph: object.kind.meshData?.geometryGraph).padding(12))
            },
            alone("nodes-ready", NSSize(width: 330, height: 260), light: light) { state, object in
                AnyView(GeometryGraphInspector(editor: state, object: object, graph: nil).padding(12))
            },
            alone("nodes-fields", NSSize(width: 1020, height: 660), light: light, starter: .scatterAvoiding) { state, object in
                guard let data = object.kind.meshData, let graph = data.geometryGraph, let mesh = state.snapshot.meshes[data.meshID],
                      let node = graph.nodes.first(where: { $0.fields?.nodes.contains { $0.op.looksUpObject } == true }) else { return nil }
                return AnyView(FieldEditorView(editor: state, objectID: object.id, graph: graph, node: node, mesh: mesh))
            }
        ]
    }
}
#endif
