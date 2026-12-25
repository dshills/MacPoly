#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import SwiftUI
import simd

/// Interface pictures of shape keys and face sliders. "shapes-check" makes a smile, mirrors it and animates it on the
/// real canvas with made-up events, so it needs no pointer, focus or visible window.
@MainActor
extension InterfacePicture {
    private static func expect(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Check failed: \(what)") }
    }

    private static func skin(_ name: String, _ color: SIMD4<Double>, _ roughness: Double) -> MaterialResource {
        MaterialResource(name: name, baseColorFactor: color, metallicFactor: 0, roughnessFactor: roughness)
    }

    /// A simple head with a nose, eyes and lips.
    private static func head() throws -> MeshHandle {
        let ball = MeshHandle.uvSphere(radius: 1, segments: 128, rings: 96), corners = ball.corners
        func bump(_ p: SIMD3<Double>, _ x: Double, _ y: Double, _ wide: SIMD2<Double>) -> Double {
            p.z < 0 ? 0 : exp(-pow((p.x - x) / wide.x, 2) - pow((p.y - y) / wide.y, 2))
        }
        var index = [UInt64: UInt32](), places = [SIMD3<Double>]()
        for v in ball.vertices {
            let p = SIMD3<Double>(pgVec3d: v.position)
            var q = SIMD3(p.x * 0.8, p.y * 1.05, p.z * 0.88)
            q.z += 0.26 * bump(p, 0, -0.08, [0.13, 0.2]) + 0.07 * bump(p, 0, -0.44, [0.34, 0.12]) + 0.06 * bump(p, 0, -0.85, [0.25, 0.2])
            for side in [-1.0, 1] { q.z -= 0.09 * bump(p, side * 0.34, 0.16, [0.2, 0.14]) }
            index[v.id] = UInt32(places.count)
            places.append(q)
        }
        var counts = [UInt32](), indices = [UInt32](), slots = [UInt32]()
        for face in ball.faces {
            let ids = (face.cornerStart..<(face.cornerStart + face.cornerCount)).map { index[corners[Int($0)].vertexID]! }
            let c = ids.reduce(SIMD3<Double>.zero) { $0 + places[Int($1)] } / Double(ids.count)
            let eye = c.z > 0 && pow((abs(c.x) - 0.27) / 0.13, 2) + pow((c.y - 0.17) / 0.075, 2) < 1
            let lips = c.z > 0 && pow(c.x / 0.27, 2) + pow((c.y + 0.46) / 0.06, 2) < 1
            counts.append(UInt32(ids.count))
            indices += ids
            slots.append(eye ? 1 : lips ? 2 : 0)
        }
        let mesh = try MeshHandle.buildFromRaw(positions: places, faceCornerCounts: counts, faceVertexIndices: indices, faceMaterialSlots: slots).get().mesh
        return try mesh.setFaceAttributes(faceIDs: mesh.faces.map(\.id), smooth: true).get().mesh
    }

    private static func placeHead(_ controller: StudioWindowController) throws -> (DocumentEditorState, ObjectID, MeshHandle) {
        let state = controller.macPolyDocument.editorState, mesh = try head()
        let looks = [skin("Skin", [0.80, 0.50, 0.37, 1], 0.5), skin("Eyes", [0.04, 0.05, 0.08, 1], 0.12), skin("Lips", [0.62, 0.17, 0.17, 1], 0.4)]
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        let object = SceneObject(name: "Head", collectionID: state.snapshot.rootCollectionID, transform: Transform(translation: [0, 1.05, 0]),
                                 kind: .mesh(.init(meshID: mesh.meshID, materialSlots: looks.map(\.id))))
        try expect(state.commit(.batch(commands: [.deleteObjects(objectIDs: old, keepChildren: false)] + looks.map { .createMaterial(material: $0) }
            + [.addObject(object: object, mesh: mesh), .selectObjects(ids: [object.id])], label: "Set Up Picture")), "the head is placed")
        state.alignCamera(to: .front)
        state.frameSelection()
        for name in ["Transform", "Shape Keys"] { UserPreferences.shared.defaults.set(name == "Shape Keys", forKey: "macpoly.section.open.\(name)") }
        return (state, object.id, mesh)
    }

    private static func push(_ mesh: MeshHandle, _ center: SIMD2<Double>, _ radius: SIMD2<Double>, _ step: SIMD3<Double>) -> [UInt64: SIMD3<Double>] {
        mesh.vertices.reduce(into: [:]) { result, v in
            let far = v.position.z < 0 ? 2 : simd_length((SIMD2(v.position.x, v.position.y) - center) / radius)
            if far < 1 { result[v.id] = step * pow(1 - far * far, 2) }
        }
    }

    private static func expressions(_ controller: StudioWindowController) throws -> (DocumentEditorState, ObjectID) {
        let (state, id, mesh) = try placeHead(controller), tool = state.shapes
        func make(_ name: String, _ steps: [UInt64: SIMD3<Double>], mirror: Bool = false) throws {
            guard let key = tool.perform(.add(name: name, mix: [:]), on: id, editor: state)?.created.first,
                  tool.perform(.movePoints(key, steps), on: id, editor: state) != nil else { throw CheckFailure(description: "No key \(name)") }
            if mirror { try expect(tool.perform(.mirror(key), on: id, editor: state) != nil, "\(name) mirrors") }
        }
        try make("Smile Left", push(mesh, [-0.27, -0.46], [0.24, 0.24], [-0.07, 0.2, -0.03]), mirror: true)
        try make("Brows Up", push(mesh, [0, 0.42], [0.6, 0.25], [0, 0.1, 0.05]))
        try make("Jaw Open", push(mesh, [0, -0.72], [0.55, 0.36], [0, -0.24, 0]))
        return (state, id)
    }

    private static func key(_ name: String, _ state: DocumentEditorState, _ id: ObjectID) throws -> ShapeKey {
        guard let key = state.committedSnapshot.objects[id]?.kind.meshData?.shapeKeys.first(where: { $0.name == name }) else { throw CheckFailure(description: "No key \(name)") }
        return key
    }

    private static func animated(_ controller: StudioWindowController) throws -> DocumentEditorState {
        let (state, id) = try expressions(controller), tool = state.shapes
        tool.run("shapes.sliders", editor: state)
        state.autoKeyEnabled = true
        for (frame, smile, jaw) in [(0, 0.0, 0.0), (20, 1, 0.45), (47, 0.2, 0)] {
            state.currentFrame = frame
            state.reevaluateScene()
            for (item, value) in zip(tool.shown(state), [SIMD2(0, smile), [0, smile], [0, jaw]]) { tool.move(item, to: value, editor: state) }
        }
        state.autoKeyEnabled = false
        state.setWorkspace(.animate)
        state.shadingMode = .materialPreview
        state.currentFrame = 20
        state.reevaluateScene()
        tool.chosen = try key("Smile Left", state, id).id
        return state
    }

    private static func smileCheck(_ controller: StudioWindowController) async throws {
        let (state, id, mesh) = try placeHead(controller), tool = state.shapes
        state.undoManager = nil
        func base() -> [SIMD3<Double>] { state.committedSnapshot.meshes[mesh.meshID]?.vertices.map { SIMD3(pgVec3d: $0.position) } ?? [] }
        let rest = base(), stored = Set(state.committedSnapshot.meshes.keys)
        func shown() -> [SIMD3<Double>] { state.currentPacket?.meshes.values.first { $0.meshHandle.vertexCount == mesh.vertexCount }?.meshHandle.vertices.map { SIMD3(pgVec3d: $0.position) } ?? [] }

        // Make a smile.
        state.executeCommand(id: "shapes.new")
        try expect(tool.isShaping(state) && state.selection.mode == .edit, "New Shape opens the shape for its points")
        let corner = push(mesh, [-0.24, -0.46], [0.1, 0.1], [0, 1, 0])
        try expect(!corner.isEmpty, "the mouth has points")
        state.updateSelection { $0.domain = .vertex; $0.selectedVertexIDs = Set(corner.keys) }
        state.setActiveGizmoTool(.translate)
        let canvas = try await view(controller), arrow = try grip(.yAxis, canvas, state)
        let drag = [arrow, NSPoint(x: arrow.x, y: arrow.y - 12), NSPoint(x: arrow.x, y: arrow.y - 26)]
        try await gesture(drag, canvas, stop: false)
        try escape(canvas)
        try expect(tool.shapedKey(state)?.vertexDeltas.isEmpty == true && !state.hasActivePreview, "Escape cancels a drag and stays in the shape")
        try await gesture(drag, canvas)
        guard let made = tool.shapedKey(state) else { throw CheckFailure(description: "Check failed: the shape stays open") }
        try expect(Set(made.vertexDeltas.keys) == Set(corner.keys) && made.vertexDeltas.values.allSatisfy { $0.y > 0.01 }, "the drag moves the points of the shape: \(made.vertexDeltas.count) of \(corner.count), lowest \(made.vertexDeltas.values.map(\.y).min() ?? 0), \(state.selection.selectedVertexIDs.count) selected, \(state.statusBannerMessage ?? "no message")")
        try expect(base() == rest, "the base shape stays as it is")
        state.performUndo()
        try expect(tool.shapedKey(state)?.vertexDeltas.isEmpty == true, "one undo takes back the drag")
        state.performRedo()
        try expect(tool.shapedKey(state)?.vertexDeltas.count == corner.count, "redo brings it back")
        // The same shape under a brush.
        state.setInteractionMode(.sculpt)
        try expect(tool.isShaping(state), "a brush works on the same shape")
        state.sculptSettings.brush = .inflate
        let canvas2 = try await view(controller), spot = try screen([-0.2, 0.62, 0.8], canvas2, state)
        try await gesture((0..<6).map { NSPoint(x: spot.x + CGFloat($0) * 4, y: spot.y) }, canvas2)
        try await wait("the stroke") { (tool.shapedKey(state)?.vertexDeltas.count ?? 0) > corner.count }
        try expect(base() == rest, "a stroke leaves the base shape alone")
        try expect(Set(state.committedSnapshot.meshes.keys) == stored, "a stroke stores no other mesh: \(state.committedSnapshot.meshes.count) after, \(stored.count) before")
        tool.finishShaping(state)
        try expect(!tool.isShaping(state) && state.selection.mode == .object, "Done goes back to the object")
        try expect(shown() == rest, "a new shape is not mixed in yet")

        // Mirror it.
        try expect(tool.perform(.rename(made.id, "Smile Left"), on: id, editor: state) != nil, "it gets a name")
        state.executeCommand(id: "shapes.mirror")
        let twin = try key("Smile Right", state, id)
        try expect(twin.vertexDeltas.count == (try key("Smile Left", state, id)).vertexDeltas.count, "the other side has the same points")

        // Animate it.
        state.executeCommand(id: "shapes.sliders")
        try expect(tool.shown(state).count == 1, "a left and a right shape share one pad")
        state.autoKeyEnabled = true
        for (frame, value) in [(0, 0.0), (24, 1.0)] {
            state.currentFrame = frame
            state.reevaluateScene()
            let item = tool.shown(state)[0], revision = state.committedSnapshot.revision
            tool.beginDrag()
            for part in [0.25, 0.5, 0.75, 1] { tool.move(item, to: [0, value * part + (1 - part) * 0.1], editor: state) }
            try expect(state.committedSnapshot.revision == revision, "a slider drag is shown before it is stored")
            tool.endDrag(state)
            try expect(state.committedSnapshot.revision != revision && tool.isKeyed(tool.shown(state)[0], here: true, editor: state), "a drag stores one key: \(state.statusBannerMessage ?? "no message")")
        }
        func lift() -> Double { zip(shown(), rest).map { $0.y - $1.y }.max() ?? 0 }
        let full = lift()
        state.currentFrame = 12
        state.reevaluateScene()
        try expect(full > 0.01 && abs(lift() - full / 2) < full * 0.02, "the face moves between the keys")
        state.currentFrame = 0
        state.reevaluateScene()
        try expect(lift() < 1e-9 && base() == rest, "the first key is the base shape")
        state.performUndo()
        try expect(!state.committedSnapshot.isFaceControlKeyed(tool.shown(state)[0].id, of: id, clip: state.activeClip!.id, tick: state.activeClip!.tick(atFrame: 24)), "one undo takes back one keyed drag")
        func sliderRows() -> [AnimationCurve] {
            state.syncKeys()
            return state.keys.rows.filter { !$0.isOwner }.flatMap { $0.curves.map { state.keys.curves[$0] } }
        }
        let left = sliderRows()
        let name = tool.shown(state)[0].control.name
        try expect(left.map(\.keys.count) == [1, 1] && left.map(\.label) == ["\(name) · Left and Right", "\(name) · Up and Down"], "the timeline names the slider and shows the key that is left: \(left.map(\.label))")
        let refs = left.map { KeyRef(curve: $0.id, key: $0.keys[0].id) }
        _ = state.commit(.editCurves(clipID: state.activeClip!.id, edit: .move([refs[1]], ticks: 0, value: 9, axes: [0])))
        try expect(sliderRows().last?.keys.first?.value == .scalar(1), "a key dragged in the timeline stops where the slider stops")
        _ = state.commit(.editCurves(clipID: state.activeClip!.id, edit: .delete(Set(refs))))
        try expect(sliderRows().isEmpty, "a key can be deleted in the timeline")
        print("SHAPES CHECK passed")
    }

    /// A new hero as somebody adds it, whole or close to the face.
    private static func hero(_ controller: StudioWindowController, _ detail: CharacterBody.Detail, look: [String: SIMD2<Double>] = [:], close: Bool, hair: SIMD3<Double>? = nil,
                             moves: [HumanMove] = []) async throws {
        let state = controller.macPolyDocument.editorState
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        if !old.isEmpty { try expect(state.commit(.deleteObjects(objectIDs: old, keepChildren: false)), "the scene is empty") }
        let body = CharacterBody(.hero, detail: detail, colors: hair.map { [.hair: $0] } ?? [:]), id = ObjectID()
        let made = try state.committedSnapshot.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: moves))
        try expect(state.commit(.batch(commands: [made.command, .selectObjects(ids: [id])], label: "Add Hero")), "the hero is added")
        state.shadingMode = .materialPreview
        state.reevaluateScene()
        let sliders = state.shapes.shown(state)
        try expect(sliders.map(\.control.name) == ["Brows", "Blink", "Smile", "Open Mouth"], "a new hero shows its four sliders")
        for item in sliders { if let value = look[item.control.name] { state.shapes.move(item, to: value, editor: state) } }
        state.alignCamera(to: .front)
        let chin = body.height * (1 - body.head), wide = body.height * body.head
        let box = close ? BoundingBox3d(min: [-wide * 0.6, chin - wide * 0.2, -0.1], max: [wide * 1.1, body.height + wide * 0.1, 0.1])
            : BoundingBox3d(min: [-body.height * 0.5, 0, -0.1], max: [body.height * 0.5, body.height, 0.1])
        state.editorCamera.frame(bounds: box, marginFraction: 0.05, aspectRatio: state.viewportAspectRatio)
        state.reevaluateScene()
    }

    /// A new anime hero with the Face section open, seen close from the front or from the side.
    private static func anime(_ controller: StudioWindowController, face: FaceShape.Preset = .classic, look: FaceLook = .calm, sliders: [String: SIMD2<Double>] = [:], turned: Double = 0, whole: Bool = false) async throws {
        let state = controller.macPolyDocument.editorState
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        if !old.isEmpty { try expect(state.commit(.deleteObjects(objectIDs: old, keepChildren: false)), "the scene is empty") }
        let body = CharacterBody(.hero, detail: .high, face: face.face), id = ObjectID()
        let made = try state.committedSnapshot.characterCommand(body, name: "Anime Hero", objectID: id, moves: .init(moves: []))
        try expect(state.commit(.batch(commands: [made.command, .selectObjects(ids: [id])], label: "Add Anime Hero")), "the anime hero is added")
        try expect(state.commit(try state.committedSnapshot.faceLookCommand(look, on: id)), "she gets a look")
        state.shadingMode = .materialPreview
        state.reevaluateScene()
        for item in state.shapes.shown(state) { if let value = sliders[item.control.name] { state.shapes.move(item, to: value, editor: state) } }
        state.alignCamera(to: .front)
        state.editorCamera.yaw += turned
        let chin = body.height * (1 - body.head), wide = body.height * body.head
        let box = whole ? BoundingBox3d(min: [-body.height * 0.5, 0, -0.1], max: [body.height * 0.5, body.height, 0.1])
            : BoundingBox3d(min: [-wide * 0.6, chin - wide * 0.2, -0.1], max: [wide * 1.5, body.height + wide * 0.1, 0.1])
        state.editorCamera.frame(bounds: box, marginFraction: 0.05, aspectRatio: state.viewportAspectRatio)
        state.reevaluateScene()
    }

    /// The switch for automatic blinking, and the hero with closed eyes in the middle of a blink.
    private static func blinking(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState
        // A hero without any move blinks as well while the scene plays.
        try await hero(controller, .lowPoly, close: true)
        let still = state.activeObject?.id, frames = state.committedSnapshot.framesWithoutClip
        try expect(state.activeClip == nil && frames.contains { frame in
            AnimationEvaluator.evaluateWithDiagnostics(snapshot: state.committedSnapshot, clipID: nil, frame: frame).pose.blinkAmount(of: still ?? ObjectID(), in: state.committedSnapshot) == 1
        }, "a hero without moves blinks")
        try await hero(controller, .high, close: true, moves: [.idle])
        state.setWorkspace(.animate)
        guard let id = state.activeObject?.id, let clip = state.activeClip else { throw CheckFailure(description: "No hero or clip") }
        func closed(_ frame: Int) -> Double {
            AnimationEvaluator.evaluateWithDiagnostics(snapshot: state.committedSnapshot, clipID: clip.id, frame: frame).pose.blinkAmount(of: id, in: state.committedSnapshot)
        }
        guard let frame = (clip.startFrame...clip.endFrame).first(where: { closed($0) == 1 }) else { throw CheckFailure(description: "The hero does not blink in \(clip.name)") }
        state.shapes.run("shapes.blink", editor: state)
        try expect(!state.committedSnapshot.hasBlinking, "blinking stops")
        state.shapes.run("shapes.blink", editor: state)
        try expect(state.committedSnapshot.hasBlinking, "blinking starts again")
        state.currentFrame = frame
        state.reevaluateScene()
    }

    /// Every slider can be reached: none lies under a panel, over another one or beyond the edge.
    private static func reachable(_ state: DocumentEditorState, _ what: String) async throws {
        var found = ["not measured"]
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(150))
            found = FaceControlOverlay.problems(state)
            if found.isEmpty { break }
        }
        try expect(found.isEmpty, "\(what): \(found.joined(separator: " "))")
    }

    private static func sliderCheck(_ controller: StudioWindowController) async throws {
        let state = try animated(controller)
        try await reachable(state, "the head in Animate")
        state.setWorkspace(.model)
        try await reachable(state, "the head in Model")
        for close in [true, false] {
            for workspace in [WorkspaceKind.model, .animate] {
                state.setWorkspace(workspace)
                try await hero(controller, .lowPoly, close: close)
                try await reachable(state, "the \(close ? "face" : "whole hero") in \(workspace)")
            }
        }
        print("SLIDER CHECK passed at \(Int(state.shapes.sliderCanvas.width)) x \(Int(state.shapes.sliderCanvas.height))")
    }

    private static var heroes: [InterfacePicture] {
        let happy: [String: SIMD2<Double>] = ["Brows": [0, 0.6], "Smile": [0, 1], "Open Mouth": [0, -0.5]], raised: [String: SIMD2<Double>] = ["Brows": [0, 1]]
        let large = NSSize(width: 1728, height: 1080), small = NSSize(width: 1024, height: 700)
        return [
            InterfacePicture("hero-face-low", size: large, settle: 4000) { try await hero($0, .lowPoly, look: happy, close: true) },
            InterfacePicture("hero-face-high", size: large, settle: 6000) { try await hero($0, .high, look: happy, close: true) },
            InterfacePicture("hero-face-blink", size: large, settle: 6000) { try await hero($0, .high, look: ["Blink": [0, 1]], close: true) },
            InterfacePicture("hero-blinks", size: large, settle: 6000, prepare: blinking),
            InterfacePicture("hero-blinks-light", size: large, appearance: .light, settle: 6000, prepare: blinking),
            InterfacePicture("hero-blinks-small", size: small, settle: 6000, prepare: blinking),
            InterfacePicture("hero-brows-dark", size: large, settle: 6000) { try await hero($0, .high, look: raised, close: true, hair: [0.02, 0.015, 0.012]) },
            InterfacePicture("hero-brows-blond", size: large, settle: 6000) { try await hero($0, .high, look: raised, close: true, hair: [0.62, 0.40, 0.16]) },
            InterfacePicture("anime-front", size: large, settle: 6000) { try await anime($0) },
            InterfacePicture("anime-turned", size: large, settle: 6000) { try await anime($0, look: .smirk, turned: 0.7) },
            InterfacePicture("anime-fighter", size: large, settle: 6000) { try await anime($0, face: .fighter, look: .smirk) },
            InterfacePicture("anime-closed", size: large, settle: 6000) { try await anime($0, sliders: ["Blink": [0, 1]]) },
            InterfacePicture("anime-fighter-small-light", size: small, appearance: .light, settle: 6000) { try await anime($0, face: .fighter) },
            InterfacePicture("anime-whole", size: large, settle: 6000) { try await anime($0, whole: true) },
            InterfacePicture("hero-whole", size: large, settle: 4000) { try await hero($0, .lowPoly, close: false) },
            InterfacePicture("hero-whole-light", size: large, appearance: .light, settle: 4000) { try await hero($0, .lowPoly, close: false) },
            InterfacePicture("hero-whole-small", size: small, settle: 4000) { try await hero($0, .lowPoly, close: false) },
            InterfacePicture("hero-face-small-light", size: small, appearance: .light, settle: 4000) { try await hero($0, .lowPoly, look: happy, close: true) }
        ]
    }

    static var shapes: [InterfacePicture] {
        heroes + [InterfacePicture("shapes-check", size: NSSize(width: 1280, height: 800), prepare: smileCheck),
                  InterfacePicture("shapes-sliders-small", size: NSSize(width: 1024, height: 700), prepare: sliderCheck),
                  InterfacePicture("shapes-sliders-large", size: NSSize(width: 1728, height: 1080), prepare: sliderCheck)] + [false, true].flatMap { light -> [InterfacePicture] in
            let look: StudioAppearance = light ? .light : .dark, end = light ? "-light" : ""
            return [NSSize(width: 1728, height: 1080), NSSize(width: 1024, height: 700)].flatMap { size -> [InterfacePicture] in
                let name = end + (size.width < 1100 ? "-small" : "")
                return [
                    InterfacePicture("shapes-empty" + name, size: size, appearance: look, settle: 2500) { _ = try placeHead($0) },
                    InterfacePicture("shapes-edit" + name, size: size, appearance: look, settle: 5000) { controller in
                        let (state, id) = try expressions(controller), key = try key("Smile Left", state, id)
                        state.shapes.shape(key.id, of: id, editor: state)
                        state.updateSelection { $0.domain = .vertex; $0.selectedVertexIDs = Set(key.vertexDeltas.keys) }
                    },
                    InterfacePicture("shapes-area" + name, size: size, appearance: look, settle: 5000) { controller in
                        let (state, id) = try expressions(controller), key = try key("Smile Left", state, id)
                        guard let mesh = state.committedSnapshot.objects[id]?.kind.meshData.flatMap({ state.committedSnapshot.meshes[$0.meshID] }) else { throw CheckFailure(description: "No head") }
                        let points = key.vertexDeltas.keys.sorted().filter { (mesh.findVertex(id: $0)?.position.y ?? 0) > 0 || key.vertexDeltas[$0]!.y > 0 }
                        state.shapes.chosen = key.id
                        state.shapes.perform(.limit(key.id, to: .points(Dictionary(uniqueKeysWithValues: points.map { ($0, 1) }))), on: id, editor: state)
                        try expect(try Self.key("Smile Left", state, id).area != nil, "the shape is limited")
                        state.shapes.paintArea(of: key.id, on: id, editor: state)
                    },
                    InterfacePicture("shapes-limited" + name, size: size, appearance: look, settle: 5000) { controller in
                        let (state, id) = try expressions(controller), key = try key("Smile Left", state, id)
                        state.shapes.chosen = key.id
                        state.shapes.perform(.limit(key.id, to: .points(Dictionary(uniqueKeysWithValues: key.vertexDeltas.keys.map { ($0, 1) }))), on: id, editor: state)
                    },
                    InterfacePicture("shapes-animate" + name, size: size, appearance: look, settle: 5000) { _ = try animated($0) }
                ]
            }
        }
    }
}
#endif
