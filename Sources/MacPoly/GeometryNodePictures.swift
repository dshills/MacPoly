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

    /// What an artist sees right after choosing Building with nothing selected.
    static let firstBuilding: [InterfacePicture] = [false, true].flatMap { light in
        [false, true].map { small in
            InterfacePicture("building-first" + (small ? "-small" : "") + (light ? "-light" : ""), size: small ? NSSize(width: 1024, height: 700) : NSSize(width: 1728, height: 1080),
                             appearance: light ? .light : .dark, settle: 3000) { controller in
                let state = controller.macPolyDocument.editorState
                state.applyGeometryStarter(.building)
            }
        }
    }

    /// Six buildings from the same ready graph, each with other values on its sliders.
    static let street: [InterfacePicture] = [false, true].map { light in
        InterfacePicture("building-street" + (light ? "-light" : ""), size: NSSize(width: 1728, height: 1080), appearance: light ? .light : .dark, settle: 4000) { build(street: $0) }
    } + ["summer", "winter"].flatMap { look in
        [NSSize(width: 1728, height: 1080), NSSize(width: 1024, height: 700)].map { size in
            InterfacePicture("palette-street-\(look)" + (size.width < 1100 ? "-small" : ""), size: size, appearance: .dark, settle: 4000) { controller in
                build(street: controller)
                let state = controller.macPolyDocument.editorState
                @MainActor func run(_ make: (DocumentSnapshot) throws -> DocumentCommand) { if let command = try? make(state.committedSnapshot) { _ = state.commit(command) } }
                run { try $0.collectingPalette().command }
                run { scene in
                    var palette = scene.palette ?? ProjectPalette()
                    palette.renameLook(palette.activeLookID, to: "Summer")
                    let winter = try palette.addLook("Winter")
                    // Frost makes every color paler and bluer.
                    for swatch in palette.colors {
                        guard var paint = palette.paint(slot: swatch.slot) else { continue }
                        paint.color = paint.color * 0.35 + SIMD3(0.55, 0.62, 0.72) * 0.65
                        palette.set(slot: swatch.slot, paint, look: winter)
                    }
                    if look == "winter" { palette.choose(look: winter) }
                    return try scene.paletteCommand(palette, label: "Winter")
                }
                // The small picture shows the panel of a building too.
                if size.width < 1100, let house = state.snapshot.objectOrder.first(where: { state.snapshot.objects[$0]?.kind.meshData != nil }) { _ = state.commit(.selectObjects(ids: [house])) }
                state.reevaluateScene()
            }
        }
    } + [false, true].map { light in
        // The colors of a building: two that follow the palette, one that does not.
        alone("palette-inputs", NSSize(width: 290, height: 190), light: light, starter: .building) { state, object in
            if let made = try? state.committedSnapshot.collectingPalette().command { _ = state.commit(made) }
            guard let now = state.snapshot.objects[object.id], var graph = now.kind.meshData?.geometryGraph else { return nil }
            graph.inputs.removeAll { $0.kind != .color }
            graph.inputColors["groundColor"] = nil
            return AnyView(GeometryGraphInspector(editor: state, object: now, graph: graph).padding(12))
        }
    }

    private static func build(street controller: StudioWindowController) {
        let state = controller.macPolyDocument.editorState
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        _ = state.commit(.deleteObjects(objectIDs: old, keepChildren: false))
        func color(_ r: Double, _ g: Double, _ b: Double) -> NodeValue { .color(SIMD4(r, g, b, 1)) }
        let homes: [(Double, Double, [String: NodeValue])] = [
            (12, 8, ["floors": .int(5), "seed": .int(4)]),
            (8, 8, ["floors": .int(3), "front": .int(3), "seed": .int(9), "wallColor": color(0.08, 0.22, 0.26), "balconies": .float(0), "roofColor": color(0.30, 0.08, 0.05), "doorColor": color(0.55, 0.16, 0.04)]),
            (14, 9, ["floors": .int(6), "front": .int(6), "seed": .int(12), "wallColor": color(0.62, 0.36, 0.09), "balconies": .float(0.6)]),
            (9, 8, ["floors": .int(4), "front": .int(4), "seed": .int(21), "wallColor": color(0.20, 0.27, 0.12), "panesDown": .int(2), "roofColor": color(0.06, 0.12, 0.10), "doorColor": color(0.40, 0.05, 0.05), "glassColor": color(0.10, 0.22, 0.30)]),
            (11, 8, ["floors": .int(7), "front": .int(4), "seed": .int(33), "wallColor": color(0.36, 0.07, 0.06), "lights": .float(0.6)]),
            (10, 8, ["floors": .int(4), "front": .int(4), "seed": .int(41), "wallColor": color(0.42, 0.42, 0.40), "simple": .bool(true)])
        ]
        var x = -40.0
        for (width, depth, values) in homes {
            guard let made = try? state.snapshot.addingBuilding(at: [x + width / 2, 0, -depth / 2],
                                                                values: values.merging(["width": .float(width), "depth": .float(depth)]) { $1 }) else { continue }
            _ = state.commit(made.command)
            x += width + 3
        }
        state.shadingMode = .materialPreview
        _ = state.commit(.selectObjects(ids: []))
        state.editorCamera.yaw = 0.42
        state.editorCamera.pitch = 0.3
        state.frameVisibleScene()
        state.editorCamera.distance *= 0.8
        state.reevaluateScene()
    }

    /// The choice of parts on a group, on its card and in its list.
    static let parts: [InterfacePicture] = [false, true].flatMap { light -> [InterfacePicture] in
        [alone("parts-card", NSSize(width: 250, height: 330), light: false || light, starter: .building) { state, object in
            guard let graph = object.kind.meshData?.geometryGraph, let node = graph.nodes.first(where: { $0.each != nil }) else { return nil }
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                GeometryNodeSettings(node: node, host: object.id, editor: state, graph: graph) { _, _, _ in }
                GeometryEachPartControls(node: node, graph: graph, names: graph.storedValueNames) { _ in } fail: { _ in }
                if let store = graph.nodes.first(where: { $0.kind == .storeValue }) {
                    Divider()
                    GeometryNodeSettings(node: store, host: object.id, editor: state, graph: graph) { _, _, _ in }
                }
            }.padding(12).frame(width: 230).foregroundStyle(.white).background(Color(red: 0.13, green: 0.14, blue: 0.17)))
        }, alone("parts-sources", NSSize(width: 360, height: 520), light: light, starter: .building) { _, object in
            guard let graph = object.kind.meshData?.geometryGraph, var node = graph.nodes.first(where: { $0.each != nil }) else { return nil }
            node.each?.settings["windowWidth"] = .init(.random, low: 0.8, high: 1.6, seed: 1)
            return AnyView(GeometryPartSources(node: node, graph: graph, names: graph.storedValueNames) { _ in })
        }] + [false, true].map { small in
            InterfacePicture("parts-editor" + (small ? "-small" : "") + (light ? "-light" : ""), size: small ? NSSize(width: 1024, height: 700) : NSSize(width: 1728, height: 1080),
                             appearance: light ? .light : .dark, settle: 3000) { controller in
                let state = controller.macPolyDocument.editorState, id = stage(state, .building)
                state.shadingMode = .materialPreview
                let session = GeometryNodeSession()
                if let node = state.snapshot.objects[id]?.kind.meshData?.geometryGraph?.nodes.first(where: { $0.each != nil }) { session.chosen = [node.id] }
                GeometryNodeSession.prepared = session
                state.openNodeEditor(mode: .geometry)
            }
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
