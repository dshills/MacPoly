#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import SwiftUI

/// Pictures of the physics controls in every state. A stand-in for the solver holds each state still.
@MainActor
extension InterfacePicture {
    /// Documents behind the columns of a board. They have to outlive the view that shows them.
    private static var documents: [MacPolyDocument] = []

    private enum Part { case section, more, picker, scene }

    private struct Column {
        let part: Part
        let make: @MainActor (DocumentEditorState) throws -> Void
        init(_ part: Part = .section, _ make: @escaping @MainActor (DocumentEditorState) throws -> Void) {
            self.part = part
            self.make = make
        }
    }

    /// Several states next to each other, each at the width of the inspector.
    private static func board(_ name: String, height: CGFloat = 1000, typing: String? = nil, _ columns: [Column]) -> [InterfacePicture] {
        [false, true].map { light in
            InterfacePicture("physics-\(name)" + (light ? "-light" : ""), size: NSSize(width: 1500, height: height + 60),
                             appearance: light ? .light : .dark, settle: 2500) { controller in
                for key in ["physics", "physicsScene"] { UserPreferences.shared.defaults.set(true, forKey: "macpoly.section.open.macpoly.inspector.\(key)") }
                documents = []
                let palette = UserPreferences.shared.appearance.palette(scheme: light ? .light : .dark)
                let views = try columns.map { column in
                    let document = MacPolyDocument(template: .defaultScene), state = document.editorState
                    documents.append(document)
                    try addShapes(state)
                    try column.make(state)
                    return Group {
                        switch column.part {
                        case .section: PhysicsSection(editor: state)
                        case .more: PhysicsSection(editor: state, showsMore: true)
                        case .scene: PhysicsSceneSection(editor: state)
                        case .picker: PhysicsJointPicker(editor: state) {}
                        }
                    }
                    .font(.system(size: 12))
                    .frame(width: 320).padding(10)
                }
                let host = NSHostingController(rootView: HStack(alignment: .top, spacing: 10) {
                    ForEach(views.indices, id: \.self) { views[$0] }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .environment(\.studioColors, palette).tint(palette.accent)
                .background(palette.sidebar))
                let window = NSWindow(contentViewController: host)
                window.styleMask = [.borderless]
                window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
                window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 20, y: InterfaceSnapshots.origin.y + 10,
                                       width: CGFloat(columns.count) * 350, height: height), display: true)
                window.isReleasedWhenClosed = false
                window.orderFront(nil)
                guard let typing else { return }
                // The first field of the board has the focus of its own window, which is far off screen.
                try await Task.sleep(for: .seconds(1))
                (window.firstResponder as? NSTextView)?.insertText(typing, replacementRange: NSRange(location: 0, length: 99))
            }
        }
    }

    // MARK: - Scenes

    private static func addShapes(_ state: DocumentEditorState) throws {
        for (name, size, place) in [("Door", SIMD3(1.0, 2, 0.08), SIMD3(0.0, 1, 0)), ("Post", SIMD3(0.2, 2.2, 0.2), SIMD3(-0.65, 1.1, 0)),
                                    ("Flag", SIMD3(1.6, 1, 0.02), SIMD3(2.0, 2, 0))] {
            let mesh = MeshHandle.cube(size: size)
            _ = state.commit(.addObject(object: SceneObject(name: name, collectionID: state.snapshot.rootCollectionID, transform: .init(translation: place),
                                                           kind: .mesh(.init(meshID: mesh.meshID))), mesh: mesh))
        }
    }

    private static func id(_ name: String, _ state: DocumentEditorState) -> ObjectID { state.snapshot.objects.values.first { $0.name == name }!.id }

    private static func select(_ names: [String], _ state: DocumentEditorState) {
        let ids = names.map { id($0, state) }
        state.updateSelection { $0.selectedObjectIDs = ids; $0.activeObjectID = ids.first }
    }

    private static func give(_ name: String, _ settings: ObjectPhysics, _ state: DocumentEditorState) {
        state.setPhysics([id(name, state): settings])
    }

    private static func engine(_ status: PhysicsRun.Status, problems: [PhysicsProblem] = [],
                               bake: @escaping @Sendable ((Double) -> Void) throws -> PhysicsBake = { _ in throw CancellationError() }) -> PhysicsService {
        PhysicsService(status: { _ in status }, problems: { _ in problems }, bake: { try bake($2) })
    }

    private static func addResult(_ state: DocumentEditorState) {
        _ = state.commit(.setPhysicsResult(PhysicsBake(clip: AnimationClip(name: "Physics", fps: 24, startFrame: 0, endFrame: 119), inputs: "then")))
    }

    /// Two falling shapes and a post, with the given engine.
    private static func falling(_ state: DocumentEditorState, _ engine: PhysicsService) {
        state.physics.engine = engine
        give("Door", ObjectPhysics(mass: 12), state)
        give("Post", ObjectPhysics(kind: .obstacle), state)
        select(["Door"], state)
    }

    private static func stillRunning(_ state: DocumentEditorState) {
        state.physics.simulate(in: state)
    }

    private static let busy = engine(.neverRun) { report in
        report(0.42)
        while !Task.isCancelled { Thread.sleep(forTimeInterval: 0.05) }
        throw CancellationError()
    }

    private static func joined(_ state: DocumentEditorState, _ kind: PhysicsJoint.Kind, _ names: [String] = ["Door", "Post"],
                               _ change: (inout PhysicsJoint) -> Void = { _ in }) {
        falling(state, engine(.neverRun))
        select(names, state)
        state.addPhysicsJoint(kind)
        state.setPhysicsJoints { change(&$0[$0.count - 1]) }
        select(["Door"], state)
    }

    private static func flag(_ state: DocumentEditorState, kind: ObjectPhysics.Kind = .cloth, pins: Int = 0, on target: String? = nil) {
        state.physics.engine = engine(.neverRun)
        var settings = ObjectPhysics.starting(as: kind, from: nil)
        let mesh = state.snapshot.meshes[state.snapshot.objects[id("Flag", state)]!.kind.meshData!.meshID]!
        settings.fabric.pinnedVertexIDs = mesh.vertices.prefix(pins).map(\.id).sorted()
        settings.fabric.pinTarget = target.map { id($0, state) }
        settings.mass = 0.2
        give("Flag", settings, state)
        select(["Flag"], state)
    }

    static let physics: [InterfacePicture] = board("kinds", [
        Column { select(["Door"], $0) },
        Column { falling($0, engine(.neverRun)) },
        Column(.more) { falling($0, engine(.neverRun)); give("Door", ObjectPhysics(mass: 12, velocity: [0, 0, 2], releaseFrame: 24), $0) },
        Column(.more) { falling($0, engine(.neverRun)); select(["Post"], $0) }
    ]) + board("cloth", [
        Column { flag($0) },
        Column { flag($0, pins: 4, on: "Post") },
        Column { state in
            flag(state, pins: 2)
            state.setInteractionMode(.edit)
            state.setComponentDomain(.vertex)
            let mesh = state.activeMeshHandle!
            state.updateSelection { $0.selectedVertexIDs = Set(mesh.vertices.prefix(3).map(\.id)) }
        },
        Column(.more) { flag($0, kind: .soft) }
    ]) + board("run", [
        Column { falling($0, engine(.current)); addResult($0) },
        Column { falling($0, engine(.outOfDate)); addResult($0) },
        Column { falling($0, busy); stillRunning($0) },
        Column { state in
            let post = id("Post", state)
            falling(state, engine(.neverRun, problems: [PhysicsProblem(objectID: post, message: "‘Post’: The mesh has no surface. Add faces, or choose another shape.")]))
            state.physics.simulate(in: state)
        }
    ]) + board("joints", height: 1160, [
        Column(.picker) { select(["Door", "Post"], $0) },
        Column { state in
            joined(state, .hinge) { $0.setLimits(true); $0.motorSpeed = .pi / 2; $0.breakForce = 1000 }
            select(["Door", "Post"], state)
        },
        Column { joined($0, .spring, ["Door"]) },
        Column { joined($0, .distance) { $0.setLimits(true) }; $0.addPhysicsJoint(.ball); $0.setPhysicsJoints { $0[0].isEnabled = false } }
    ]) + board("states", typing: "0", [
        Column { falling($0, engine(.neverRun)) },
        Column { state in
            falling(state, engine(.empty))
            give("Door", ObjectPhysics(isEnabled: false, mass: 12), state)
        },
        Column { state in
            joined(state, .hinge)
            state.selectedPhysicsJointID = nil
            give("Door", ObjectPhysics(kind: .obstacle), state)
            _ = state.commit(.setLocked(objectIDs: [id("Door", state)], locked: true))
        },
        Column { joined($0, .ball) { $0.setLimits(true) } }
    ]) + board("attach", [
        Column { joined($0, .spring) },
        Column { state in
            joined(state, .spring) { $0.secondPosition = PhysicsJointPlacement(snapshot: state.snapshot).secondPlace($0).local }
        },
        Column { joined($0, .distance, ["Door"]) },
        Column { joined($0, .distance, ["Door"]) { $0.secondPosition = nil } }
    ]) + board("scene", [
        Column(.scene) { _ in },
        Column(.scene) { state in
            joined(state, .hinge)
            state.selectedPhysicsJointID = nil
            state.setPhysicsWorld { $0.gravity = [0, -1.62, 0]; $0.wind = [3, 0, 1]; $0.groundHeight = nil; $0.timeScale = 0.25; $0.apply(.fine) }
        },
        Column { state in
            falling(state, engine(.neverRun, problems: [PhysicsProblem(objectID: id("Flag", state), message: "‘Flag’: It starts inside ‘Post’ and may jump.", isWarning: true)]))
            give("Flag", ObjectPhysics(mass: 3), state)
            select(["Door", "Flag"], state)
        },
        Column { state in
            falling(state, engine(.neverRun))
            select(["Door", "Post", "Flag"], state)
        }
    ]) + [
        InterfacePicture("physics-window") { controller in
            let state = controller.macPolyDocument.editorState
            try addShapes(state)
            joined(state, .hinge)
        },
        InterfacePicture("physics-animate", stage: .animate) { controller in
            let state = controller.macPolyDocument.editorState
            try addShapes(state)
            falling(state, engine(.outOfDate))
            addResult(state)
        },
        InterfacePicture("physics-animate-light", size: NSSize(width: 1100, height: 760), appearance: .light, stage: .animate) { controller in
            let state = controller.macPolyDocument.editorState
            try addShapes(state)
            falling(state, busy)
            stillRunning(state)
        }
    ]
}
#endif
