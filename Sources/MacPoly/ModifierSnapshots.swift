#if DEBUG
import AppKit
import PolyCore
import simd
import SwiftUI

/// The modifier chooser, limited modifiers and group painting.
extension InterfacePicture {
    static let modifiers: [InterfacePicture] = {
        let small = NSSize(width: 1024, height: 700), full = NSSize(width: 1728, height: 1080)
        return [InterfacePicture("group-switch-check", size: small, prepare: switchCheck)] + [(small, StudioAppearance.dark), (small, .light), (full, .dark), (full, .light)].flatMap { size, look -> [InterfacePicture] in
            let end = (size == small ? "-small" : "") + (look == .light ? "-light" : "")
            return [
                InterfacePicture("modifier-picker" + end, size: size, appearance: look, settle: 9000) { try picker($0, light: look == .light) },
                InterfacePicture("modifier-limited" + end, size: size, appearance: look, settle: 2500) { try limited($0); try await showInspector($0, below: 560) },
                InterfacePicture("modifier-waves" + end, size: size, appearance: look, settle: 1500) { try waves($0); try await showInspector($0, below: 600) },
                InterfacePicture("modifier-build" + end, size: size, appearance: look, settle: 1500) { let (state, cube) = try object($0); _ = try add("build", state, cube); try await showInspector($0, below: 600) },
                InterfacePicture("modifier-snow" + end, size: size, appearance: look, settle: 2500) { try snow($0); try await showInspector($0, below: 560) },
                InterfacePicture("group-paint" + end, size: size, appearance: look, settle: 2500) { try paint($0); try await showInspector($0, below: 600) }
            ]
        }
    }()

    private static func object(_ controller: StudioWindowController, _ mesh: MeshHandle? = nil) throws -> (DocumentEditorState, SceneObject) {
        let state = controller.macPolyDocument.editorState
        guard let cube = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil }), let data = cube.kind.meshData else { throw CocoaError(.featureUnsupported) }
        if let mesh { _ = state.commit(.replaceMesh(meshID: data.meshID, newMesh: mesh.clone(withNewID: data.meshID), label: "Set Up Picture")) }
        state.updateSelection { $0.selectedObjectIDs = [cube.id]; $0.activeObjectID = cube.id }
        return (state, cube)
    }

    private static func add(_ id: String, _ state: DocumentEditorState, _ object: SceneObject) throws -> ModifierSpec {
        guard let choice = ModifierChoice.families.flatMap(\.choices).first(where: { $0.id == id }), let now = state.snapshot.objects[object.id] else { throw CocoaError(.featureUnsupported) }
        let modifier = ModifierSpec(kind: try choice.make(state, now))
        guard state.commit(.addModifier(objectID: object.id, modifier: modifier)) else { throw CocoaError(.featureUnsupported) }
        return modifier
    }

    /// Scrolls the inspector on the right down to the modifiers.
    private static func showInspector(_ controller: StudioWindowController, below: CGFloat) async throws {
        try await Task.sleep(for: .milliseconds(900))
        guard let root = controller.window?.contentView else { return }
        func scrollers(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollers) }
        guard let inspector = scrollers(root).filter({ $0.frame.height > 200 }).max(by: { $0.convert($0.bounds, to: nil).midX < $1.convert($1.bounds, to: nil).midX }) else { return }
        let room = (inspector.documentView?.frame.height ?? 0) - inspector.contentView.bounds.height
        inspector.contentView.scroll(to: NSPoint(x: 0, y: max(0, min(room, below))))
        inspector.reflectScrolledClipView(inspector.contentView)
    }

    private static func picker(_ controller: StudioWindowController, light: Bool) throws {
        // Tiles further down are only made when someone scrolls there.
        for choice in ModifierChoice.families.flatMap(\.choices) {
            do { _ = try choice.picture() } catch { FileHandle.standardError.write(Data("No picture for \(choice.id): \(error)\n".utf8)) }
        }
        guard let (state, cube) = try? object(controller) else { return }
        let host = NSHostingController(rootView: ModifierPicker(editor: state, object: cube).environment(\.studioColors, state.preferences.appearance.palette(scheme: light ? .light : .dark))
            .background(state.preferences.appearance.palette(scheme: light ? .light : .dark).sidebar))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.borderless]
        window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        let size = host.sizeThatFits(in: NSSize(width: 1000, height: 700))
        window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20, width: size.width, height: min(700, size.height)), display: true)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
    }

    /// The job in the backlog: a bevel on part of a mesh.
    private static func limited(_ controller: StudioWindowController) throws {
        let (state, cube) = try object(controller)
        let bevel = try add("bevel", state, cube)
        guard let mesh = state.activeMeshHandle else { return }
        let top = VertexWeights(Dictionary(uniqueKeysWithValues: mesh.vertices.filter { $0.position.y > 0 }.map { ($0.id, Float(1)) }))
        state.changeModifier(bevel, on: cube.id) { $0.kind = .bevel(width: 0.25, segments: 6, filter: .angle, angleDegrees: 30) }
        guard let next = state.snapshot.objects[cube.id]?.kind.meshData?.modifiers.first else { return }
        _ = state.addGroup(to: cube.id, name: "Top", weights: top, limiting: next)
        state.areas.light(bevel.id, editor: state)
    }

    private static func waves(_ controller: StudioWindowController) throws {
        let (state, cube) = try object(controller, PrimitiveKind.plane(width: 4, depth: 4, segX: 60, segZ: 60).makeMesh(id: MeshID()))
        _ = try add("ripples", state, cube)
    }

    /// Bumps only above a height, lit on the mesh.
    private static func snow(_ controller: StudioWindowController) throws {
        let ball = try PrimitiveKind.uvSphere().makeMesh(id: MeshID())
        let (state, cube) = try object(controller, ball)
        let bumps = try add("displace", state, cube)
        state.changeModifier(bumps, on: cube.id) { $0.reach = ModifierReach(.height(.suggested(for: ball.bounds))) }
        state.areas.light(bumps.id, editor: state)
    }

    /// A tool that is still calculating belongs to the group it was started on, whatever is chosen meanwhile.
    private static func switchCheck(_ controller: StudioWindowController) async throws {
        func expect(_ condition: Bool, _ what: String) throws { if !condition { throw CheckFailure(description: "Check failed: \(what)") } }
        let ball = try PrimitiveKind.uvSphere().makeMesh(id: MeshID())
        let (state, body) = try object(controller, ball)
        // Off screen no events arrive, so the undo manager would join separate steps.
        state.undoManager = nil
        let top = VertexWeights(Dictionary(uniqueKeysWithValues: ball.vertices.filter { $0.position.y > 0 }.map { ($0.id, Float(1)) }))
        guard let moss = state.addGroup(to: body.id, name: "Moss", weights: top), let rust = state.addGroup(to: body.id, name: "Rust", weights: .empty),
              let mesh = state.activeMeshHandle else { throw CheckFailure(description: "No groups") }
        func weights(_ id: VertexGroupID) -> VertexWeights? {
            state.committedSnapshot.objects[body.id]?.kind.meshData?.vertexGroups.first { $0.id == id }?.weights
        }
        func run(_ tool: WeightTool, then leave: () -> Void) async throws {
            state.rig.startArea(moss, editor: state)
            state.rig.weights.apply(tool, editor: state)
            try expect(state.rig.job != nil, "\(tool.title) is calculating")
            leave()
            for _ in 0..<600 where state.rig.job != nil { try await Task.sleep(for: .milliseconds(100)) }
            try expect(state.rig.job == nil, "\(tool.title) ends")
        }
        try await run(.smooth(strength: 1, repeats: 3)) { state.rig.startArea(rust, editor: state) }
        try expect(weights(rust) == .empty, "the group chosen meanwhile stays as it was")
        try expect(weights(moss) != top, "the result lands in its own group")
        state.performUndo()
        try expect(weights(moss) == top, "one undo takes it back")
        try await run(.smooth(strength: 1, repeats: 3)) { state.rig.stop(editor: state) }
        try expect(weights(moss) != top, "Done keeps what is still calculating: \(state.statusBannerMessage ?? "no message")")
        try expect(state.committedSnapshot.objects[body.id]?.kind.meshData?.skinBinding == nil, "the mesh follows no armature")
        state.performUndo()
        try await run(.smooth(strength: 1, repeats: 3)) {
            state.rig.startArea(rust, editor: state)
            let left = state.snapshot.objects[body.id]?.kind.meshData?.vertexGroups.filter { $0.id != moss } ?? []
            _ = state.commit(.setVertexGroups(objectID: body.id, groups: left))
            state.statusBannerMessage = nil
        }
        try expect(weights(moss) == nil && weights(rust) == .empty, "nothing is stored for a group that is gone")
        try expect(state.statusBannerMessage == nil, "a tool whose group is gone ends quietly: \(state.statusBannerMessage ?? "")")
        state.performUndo()
        // The brush asks for the group's bone before the tool looks at the group again.
        let bone = AreaPaint(top, on: mesh, world: matrix_identity_double4x4).bone
        try await run(.gradient(bone: bone, start: [0, 0.4, 0], end: [0, -0.4, 0], radial: false)) {}
        try expect(weights(moss) != top, "a gradient fills a group: \(state.statusBannerMessage ?? "no message")")
        print("GROUP SWITCH CHECK passed")
    }

    private static func paint(_ controller: StudioWindowController) throws {
        let ball = try PrimitiveKind.uvSphere().makeMesh(id: MeshID())
        let (state, cube) = try object(controller, ball)
        let side = VertexWeights(Dictionary(uniqueKeysWithValues: ball.vertices.map { ($0.id, Float(min(1, max(0, 0.5 + $0.position.x)))) }))
        StudioSectionStore.defaults.set(true, forKey: "macpoly.section.open.Groups")
        guard let group = state.addGroup(to: cube.id, name: "Moss", weights: side) else { return }
        state.rig.startArea(group, editor: state)
    }
}
#endif
