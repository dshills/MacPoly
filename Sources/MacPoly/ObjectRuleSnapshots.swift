#if DEBUG
import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// Interface pictures of the rules between objects. "object-rule-check" clicks in the real canvas with made-up events.
@MainActor
extension InterfacePicture {
    private static func expect(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Check failed: \(what)") }
    }

    private struct Workshop { let state: DocumentEditorState, wheel: ObjectID, piston: ObjectID, ground: ObjectID }

    /// A wheel, a piston beside it, and a ground with a slope.
    private static func workshop(_ controller: StudioWindowController) throws -> Workshop {
        let state = controller.macPolyDocument.editorState
        StudioSectionStore.defaults.set(true, forKey: "macpoly.section.open.Follow and Limit")
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        if !old.isEmpty { _ = state.commit(.deleteObjects(objectIDs: old, keepChildren: false)) }
        func add(_ name: String, _ size: SIMD3<Double>, _ place: Transform) throws -> ObjectID {
            let mesh = MeshHandle.cube(size: size)
            let object = SceneObject(name: name, collectionID: state.snapshot.rootCollectionID, transform: place, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil])))
            try expect(state.commit(.addObject(object: object, mesh: mesh)), name)
            return object.id
        }
        let wheel = try add("Wheel", [0.8, 0.8, 0.3], Transform(translation: [-1.2, 0.8, 0]))
        let piston = try add("Piston", [0.4, 0.4, 0.4], Transform(translation: [0.6, 1.6, 0]))
        let ground = try add("Ground", [5, 0.2, 3], Transform(translation: [0, -0.4, 0], rotation: .fromEulerXYZDegrees([0, 0, 8])))
        _ = state.commit(.selectObjects(ids: [wheel, piston, ground]))
        state.frameSelection()
        _ = state.commit(.selectObjects(ids: [piston]))
        return Workshop(state: state, wheel: wheel, piston: piston, ground: ground)
    }

    private static func objectRuleCheck(_ controller: StudioWindowController) async throws {
        let shop = try workshop(controller), state = shop.state
        state.undoManager = nil
        let canvas = try await view(controller), start = state.snapshot.semanticHash()
        func place(_ id: ObjectID) throws -> SIMD3<Double> {
            guard let world = state.currentPacket?.worldMatrices[id] else { throw CheckFailure(description: "Not shown") }
            return world.transformPoint(.zero)
        }
        func rules() -> [ObjectConstraint] { state.snapshot.objects[shop.piston]?.constraints ?? [] }
        let before = try place(shop.piston), command = ObjectRuleChoice.keepDistance.commandID

        state.executeCommand(id: command)
        try expect(state.boneAttach.owns(state) && rules().isEmpty, "the command asks what to follow, and adds nothing yet")
        try escape(canvas)
        try expect(!state.boneAttach.owns(state) && state.snapshot.semanticHash() == start, "Escape changes nothing")

        state.executeCommand(id: command)
        try await gesture([screen(before, canvas, state)], canvas)
        try expect(state.boneAttach.owns(state) && rules().isEmpty, "a click on the object itself keeps asking")
        try await gesture([screen(place(shop.wheel), canvas, state)], canvas)
        try expect(!state.boneAttach.owns(state) && rules().count == 1 && rules()[0].kind.rule?.target == shop.wheel, "a click on the wheel makes the rule")
        try expect(state.selection.selectedObjectIDs == [shop.piston], "and the piston stays selected")
        try expect(simd_distance(try place(shop.piston), before) < 1e-6, "nothing jumps")
        try expect(state.buildOverlayContext().sketch?.lines.isEmpty == false, "a line and a ring show the distance")

        state.boneAttach.chooseTarget(of: rules()[0].id, on: shop.piston, editor: state)
        try await gesture([screen(place(shop.ground), canvas, state)], canvas)
        try expect(rules().first?.kind.rule?.target == shop.ground, "Click in Canvas changes the target")
        state.performUndo()
        try expect(rules().first?.kind.rule?.target == shop.wheel, "one undo step goes back to the wheel")
        state.performUndo()
        try expect(rules().isEmpty && state.snapshot.semanticHash() == start, "and another takes the rule away")
        print("OBJECT RULE CHECK passed")
    }

    /// Shows the settings of the new rule. Off screen no animation runs, so the panel is moved here if it has not done so by itself.
    private static func showCard(_ controller: StudioWindowController) async throws {
        func all(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(all) }
        try await Task.sleep(for: .milliseconds(600))
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        guard let root = controller.window?.contentView,
              let panel = all(root).max(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }), let page = panel.documentView
        else { throw CheckFailure(description: "No panel") }
        print("PANEL \(panel.frame.size) page \(page.frame.height) at \(panel.contentView.bounds.minY) newRule \(String(describing: controller.macPolyDocument.editorState.boneAttach.newRule))")
        guard panel.contentView.bounds.minY == 0 else { return }
        panel.contentView.scroll(to: NSPoint(x: 0, y: max(0, page.frame.height - panel.contentView.bounds.height)))
        panel.reflectScrolledClipView(panel.contentView)
    }

    /// A character with both feet on a slope (its moves bring the goals that the feet reach for), planted as in the panel, and the cards of its legs.
    private static func footTilt(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState
        StudioSectionStore.defaults.set(true, forKey: "macpoly.section.open.Skeleton and Skin")
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        if !old.isEmpty { _ = state.commit(.deleteObjects(objectIDs: old, keepChildren: false)) }
        let made = try state.snapshot.characterCommand(CharacterBody(.hero), name: "Hero", at: .zero, turn: 50)
        try expect(state.commit(made.command), "a character")
        state.stopPlayback()
        let slab = MeshHandle.cube(size: [1.6, 0.1, 1.6]), turn = Quatd.fromEulerXYZDegrees([-9, 0, 9])
        let ground = SceneObject(name: "Slope", collectionID: state.snapshot.rootCollectionID, transform: Transform(translation: [0, -0.02, 0], rotation: turn), kind: .mesh(.init(meshID: slab.meshID, materialSlots: [nil])))
        try expect(state.commit(.addObject(object: ground, mesh: slab)), "a slope")
        guard let rig = state.snapshot.skeletons[made.skeletonID] else { throw CheckFailure(description: "No armature") }
        let goals = Set(rig.ikConstraints.compactMap(\.targetObjectID)).filter { !FootTilt.feet(reachingFor: $0, in: state.snapshot).isEmpty }.sorted()
        try expect(goals.count == 2, "two feet")
        for goal in goals {
            state.boneAttach.add(.stayOnSurface, to: goal, editor: state)
            state.boneAttach.choose(ground.id, editor: state)
        }
        try expect(state.snapshot.skeletons[rig.id]?.ikConstraints.filter { $0.flatTurn != nil }.count == 2, "both feet tilt")
        _ = state.commit(.selectObjects(ids: state.snapshot.objects.values.filter { $0.kind.meshData?.skinBinding?.skeletonID == rig.id }.map(\.id)))
        state.frameSelection()
        try await showCard(controller)
    }

    /// The same feet from the side and close, without handles, to see that heel and toes stand on the slope.
    private static func footTiltClose(_ controller: StudioWindowController) async throws {
        try await footTilt(controller)
        let state = controller.macPolyDocument.editorState
        _ = state.commit(.selectObjects(ids: []))
        // From behind the slope falls toward the camera, so its edge hides nothing.
        state.alignCamera(to: .back)
        state.editorCamera.frame(bounds: BoundingBox3d(min: [-0.3, -0.05, -0.3], max: [0.3, 0.4, 0.3]), marginFraction: 0.05, aspectRatio: state.viewportAspectRatio)
        state.reevaluateScene()
    }

    static var objectRules: [InterfacePicture] {
        [InterfacePicture("object-rule-check", size: NSSize(width: 1280, height: 800), prepare: objectRuleCheck)] + [false, true].flatMap { light -> [InterfacePicture] in
            [NSSize(width: 1024, height: 700), NSSize(width: 1680, height: 1050)].flatMap { size -> [InterfacePicture] in
                let look: StudioAppearance = light ? .light : .dark, end = (size.width < 1100 ? "-small" : "") + (light ? "-light" : "")
                @MainActor func card(_ name: String, _ choice: ObjectRuleChoice, _ target: KeyPath<Workshop, ObjectID>?) -> InterfacePicture {
                    InterfacePicture("object-rule-" + name + end, size: size, appearance: look) { controller in
                        let shop = try workshop(controller)
                        shop.state.boneAttach.add(choice, to: shop.piston, editor: shop.state)
                        if let target { shop.state.boneAttach.choose(shop[keyPath: target], editor: shop.state) }
                        try expect(shop.state.snapshot.objects[shop.piston]?.constraints.count == 1, "the rule is there")
                        try await showCard(controller)
                    }
                }
                return [
                    InterfacePicture("foot-tilt" + end, size: size, appearance: look, settle: 1500, prepare: footTilt),
                    InterfacePicture("foot-tilt-close" + end, size: size, appearance: look, settle: 1500, prepare: footTiltClose),
                    InterfacePicture("object-rule-pick" + end, size: size, appearance: look) { controller in
                        let shop = try workshop(controller)
                        shop.state.boneAttach.add(.keepDistance, to: shop.piston, editor: shop.state)
                    },
                    card("distance", .keepDistance, \.wheel), card("surface", .stayOnSurface, \.ground), card("mix", .followMix, \.wheel),
                    card("step", .moveInStepWith, \.wheel), card("scale", .limitScale, nil), card("position", .limitPosition, nil)
                ]
            }
        }
    }
}
#endif
