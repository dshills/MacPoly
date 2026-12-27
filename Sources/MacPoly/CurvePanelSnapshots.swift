#if DEBUG
import AppKit
import SwiftUI
import PolyCore
import PolyAutomation
import simd

/// Interface pictures of the curve tools. "curve-panel-check" also drives the inspector's changes and stops at the first wrong result.
@MainActor
extension InterfacePicture {
    private static func expect(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Check failed: \(what)") }
    }

    private static let vine: [SIMD3<Double>] = [[-2, 0.3, 0], [-0.9, 1.7, 0.3], [0.4, 0.6, -0.2], [1.5, 1.8, 0], [2.3, 0.9, 0.2]]

    private static func bent(_ points: [SIMD3<Double>], radius: Double = 0.16, closed: Bool = false) throws -> CurveSource {
        let curve = CurveSource(points: points.map { CurvePoint($0) }, basis: .bezier, cyclic: closed, bevelRadius: radius, profileSides: 24)
        return try curve.applying(.handles(.smooth), to: .all(of: curve)).0
    }

    /// Replaces the default objects with one curve and leaves it selected.
    @discardableResult
    private static func place(_ curve: CurveSource, _ state: DocumentEditorState, name: String = "Vine") throws -> ObjectID {
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        let object = SceneObject(name: name, collectionID: state.snapshot.rootCollectionID,
                                 kind: .mesh(.init(meshID: MeshID(), materialSlots: [state.snapshot.materials.keys.sorted().first])))
        try expect(state.commit(.batch(commands: [.deleteObjects(objectIDs: old, keepChildren: false), .addGeometry(object: object, source: .curve(curve)),
                                                  .selectObjects(ids: [object.id])], label: "Set Up Picture")), "the curve is added")
        state.alignCamera(to: .front)
        state.frameSelection()
        return object.id
    }

    private static func add(_ source: GeometrySource, _ name: String, at place: SIMD3<Double> = .zero, _ state: DocumentEditorState) throws -> ObjectID {
        let object = SceneObject(name: name, collectionID: state.snapshot.rootCollectionID, transform: Transform(translation: place),
                                 kind: .mesh(.init(meshID: MeshID(), materialSlots: [nil])))
        try expect(state.commit(.addGeometry(object: object, source: source)), "\(name) is added")
        return object.id
    }

    private static func select(_ ids: [ObjectID], _ state: DocumentEditorState) {
        state.updateSelection { $0.selectedObjectIDs = ids; $0.activeObjectID = ids.last }
    }

    /// Closed sections leave room for the ones a picture is about.
    private static func open(_ sections: [String]) {
        for name in ["points", "path", "thickness", "profile"] {
            UserPreferences.shared.defaults.set(sections.contains(name), forKey: "macpoly.section.open.macpoly.curve.\(name)")
        }
    }

    private static func check(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState, desk = state.curves
        // Off screen no events arrive, so the undo manager would join separate steps.
        state.undoManager = nil
        let id = try place(try bent(vine), state)
        func curve() -> CurveSource { state.committedSnapshot.curveSource(for: id)! }
        let first = curve(), revision = state.committedSnapshot.revision

        // A held slider shows every step and stores one.
        for radius in [0.2, 0.25, 0.3] { desk.revise("Change Thickness", moving: true, state) { $0.bevelRadius = radius } }
        try expect(state.snapshot.curveSource(for: id)!.bevelRadius == 0.3 && curve() == first, "a held slider only shows")
        desk.endDrag(state)
        try expect(curve().bevelRadius == 0.3 && state.committedSnapshot.revision != revision && !state.hasActivePreview, "letting go stores")
        state.performUndo()
        try expect(curve() == first, "one undo takes back the drag")

        // A refused step keeps the last one that worked.
        desk.revise("Trim", moving: true, state) { $0.trimEnd = 0.5 }
        desk.revise("Trim", moving: true, state) { $0.trimEnd = -1 }
        desk.endDrag(state)
        try expect(curve().trimEnd == 0.5 && state.statusBannerMessage?.isEmpty == false, "a refused step says why and keeps the last good one")
        state.performUndo()

        // Profiles.
        desk.revise("Change Profile", state) { $0.profile = CurveProfile(.star) }
        try expect(curve().profile == CurveProfile(.star), "a ready-made shape")
        let other = try add(.curve(try bent([[0, 0, 0], [0.4, 0.1, 0], [0.3, 0.5, 0]], radius: 0.02, closed: true)), "Leaf", at: [0, 0, -3], state)
        select([other, id], state)
        state.executeCommand(id: "curve.useAsProfile")
        let leaf = state.snapshot.objects[other]!.kind.meshData!.meshID
        try expect(curve().profile?.link == leaf, "the profile follows the other curve: \(state.statusBannerMessage ?? "no message"), \(desk.situation(state))")
        let small = curve().profile
        try expect(state.commit(.setTransform(objectID: other, transform: Transform(translation: [1, 0, -3]))), "the source moves")
        try expect(curve().profile == small, "moving the source object does not change the shape")
        let copy = curve().profile
        var wider = state.snapshot.curveSource(for: other)!
        wider.points[1].position.x += 0.1
        wider = try wider.applying(.handles(.smooth), to: .all(of: wider)).0
        try expect(state.commit(.reviseGeometry(objectID: other, source: .curve(wider))) && curve().profile != copy, "a change to the source arrives: \(state.statusBannerMessage ?? "no message")")
        try expect(desk.sources(for: other, state).map(\.id) == [id], "a curve cannot follow itself")

        // Text.
        let words = try add(.text(TextSource(text: "Hi", heightMeters: 0.3)), "Words", at: [0, 3, 0], state)
        select([id, words], state)
        state.executeCommand(id: "curve.textOnCurve")
        let mesh = state.snapshot.objects[id]!.kind.meshData!.meshID
        try expect(desk.text(words, state)?.baselineLink == mesh, "the text follows the curve: \(state.statusBannerMessage ?? "")")
        try expect(state.snapshot.objects[words]!.transform.translation == .zero, "the text moves onto the curve")
        desk.unlinkText(words, keepsShape: false, state)
        try expect(desk.text(words, state)?.baseline == nil, "the text is straight again")

        // Points.
        select([id], state)
        state.setInteractionMode(.edit)
        state.curve.select(.init(points: [1], active: 1), editor: state)
        let count = curve().points.count
        state.executeCommand(id: "curve.insert")
        try expect(curve().points.count == count + 1 && state.curve.selection(in: state).points == [2], "a new point is chosen")
        state.executeCommand(id: "curve.split")
        try expect(curve().points.count == 3 && state.snapshot.curveObjects.count == 3, "split makes a second object")
        let part = state.snapshot.curveObjects.first { $0.id != id && $0.id != other }!.id
        state.setInteractionMode(.object)
        select([part, id], state)
        state.executeCommand(id: "curve.join")
        try expect(curve().points.count == count + 1 && state.snapshot.objects[part] == nil, "join brings the parts together: \(state.statusBannerMessage ?? "")")
        // The split left ends without handles, so the closed curve has sharp corners.
        state.executeCommand(id: "curve.toggleClosed")
        try expect(curve().cyclic, "a curve with sharp corners closes: \(state.statusBannerMessage ?? "")")
        state.performUndo()
        try expect(!curve().cyclic, "one undo opens the curve again")
        desk.revise("Change Profile", state) { $0.profile = nil; $0.bevelRadius = 0.03 }
        state.setInteractionMode(.edit)
        state.curve.selectAll(state)
        state.executeCommand(id: "curve.handles.smooth")
        state.executeCommand(id: "curve.toggleClosed")
        try expect(curve().cyclic, "close: \(state.statusBannerMessage ?? "")")
        desk.setBasis(.poly, state)
        desk.setBasis(.bezier, state)
        try expect(curve().basis == .bezier, "the type changes and comes back")
        _ = state.commit(.setLocked(objectIDs: [id], locked: true))
        try expect(desk.obstacle(id, state)?.contains("locked") == true, "a locked curve says so")
        // Draw Curve stands in two menus. Assistive tools and tests must be able to tell the two apart.
        let menus = (NSApp.mainMenu?.items ?? []).compactMap(\.submenu)
        let names = menus.flatMap(\.items).filter { $0.action == #selector(StudioWindowController.curveCommandAction(_:)) }.map { $0.accessibilityIdentifier() }
        try expect(names.count > CurveCommand.allCases.count && Set(names).count == names.count, "every curve menu item has its own name: \(names)")
        print("CURVE CHECK passed")
    }

    static var curvePanel: [InterfacePicture] {
        [InterfacePicture("curve-panel-check", size: NSSize(width: 1280, height: 800), prepare: check)] + [false, true].flatMap { light -> [InterfacePicture] in
            let look: StudioAppearance = light ? .light : .dark, end = light ? "-light" : "", size = NSSize(width: 1440, height: 1000)
            return [
                InterfacePicture("curve-panel-object" + end, size: size, appearance: look) { controller in
                    let state = controller.macPolyDocument.editorState
                    open(["path", "thickness"])
                    var curve = try bent(vine)
                    curve.taperStart = 1.3
                    curve.taperEnd = 0.25
                    curve.points[2].radius = 1.6
                    try place(curve, state)
                },
                InterfacePicture("curve-panel-profile" + end, size: size, appearance: look) { controller in
                    let state = controller.macPolyDocument.editorState
                    open(["profile"])
                    var curve = try bent(vine, radius: 0.22), sketch = ProfileSketch(CurveProfile(.square))
                    try sketch.insert(in: 2, at: 0.5)
                    try sketch.move(.init(3), to: [0, 0.3], snapping: true)
                    try sketch.setSmooth(true)
                    curve.profile = sketch.profile
                    try place(curve, state)
                },
                InterfacePicture("curve-panel-linked" + end, size: size, appearance: look) { controller in
                    let state = controller.macPolyDocument.editorState
                    open(["profile"])
                    let id = try place(try bent(vine), state)
                    let leaf = try add(.curve(try bent([[0, 0, 0], [0.4, 0.1, 0], [0.45, 0.5, 0], [0.1, 0.35, 0]], radius: 0.02, closed: true)), "Leaf Shape", at: [2.6, 1.6, 0], state)
                    select([leaf, id], state)
                    state.executeCommand(id: "curve.useAsProfile")
                    select([id], state)
                    state.frameVisibleScene()
                },
                InterfacePicture("curve-panel-points" + end, size: light ? NSSize(width: 1024, height: 728) : size, appearance: look) { controller in
                    let state = controller.macPolyDocument.editorState
                    open(["points", "path"])
                    try place(try bent(vine), state)
                    state.setInteractionMode(.edit)
                    state.curve.select(.init(points: [2], active: 2), editor: state)
                },
                InterfacePicture("curve-panel-draw" + end, size: light ? NSSize(width: 1024, height: 728) : size, appearance: look) { controller in
                    let state = controller.macPolyDocument.editorState
                    state.curve.draw.settings.mode = .freehand
                    state.executeCommand(id: "curve.draw")
                },
                InterfacePicture("curve-panel-add" + end, size: size, appearance: look, settle: 2500) { $0.chrome.toggle(.add) },
                InterfacePicture("curve-panel-text" + end, size: size, appearance: look) { controller in
                    let state = controller.macPolyDocument.editorState
                    let id = try place(try bent(vine, radius: 0.02), state)
                    let words = try add(.text(TextSource(text: "Follow the vine", heightMeters: 0.4, depth: 0.08, bevelSize: 0.005)), "Words", state)
                    select([id, words], state)
                    state.executeCommand(id: "curve.textOnCurve")
                    select([words], state)
                }
            ]
        }
    }
}
#endif
