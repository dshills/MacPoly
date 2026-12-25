#if DEBUG
import AppKit
import PolyCore
import SwiftUI

/// Pictures of deleting something that others follow, and of a panel in an older project whose target is gone.
@MainActor
extension InterfacePicture {
    private static let shotSize = NSSize(width: 1280, height: 860)

    /// A crate with a lid on it, and two shapes and a lamp that follow it.
    private static func crateScene() throws -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault(name: "Workshop")
        guard let crate = scene.defaultInitialSelection.activeObjectID, let source = scene.objects[crate] else { throw CheckFailure(description: "The default scene has no cube") }
        scene.objects[crate]?.name = "Crate"
        func add(_ name: String, _ kind: ObjectKind, at place: SIMD3<Double>, size: Double, parent: ObjectID? = nil, rules: [ObjectConstraintKind] = []) throws {
            var object = SceneObject(name: name, collectionID: source.collectionID,
                                     transform: Transform(translation: place, scale: SIMD3(repeating: size)), kind: kind)
            object.parentID = parent
            object.constraints = rules.map { ObjectConstraint(kind: $0) }
            scene = try DocumentReducer.apply(command: .addObject(object: object), to: scene, selection: .init()).get().snapshot
        }
        let turn = ObjectConstraintKind.copyRotation(targetObjectID: crate, useX: true, useY: true, useZ: true)
        try add("Lid", source.kind, at: [0, 1.2, 0], size: 0.4, parent: crate)
        try add("Barrel", source.kind, at: [2.5, 0, 0], size: 0.7, rules: [turn])
        try add("Toolbox", source.kind, at: [-2.5, 0, 0], size: 0.5, rules: [turn])
        try add("Lamp", .light(.init(kind: .spot(innerConeDegrees: 20, outerConeDegrees: 40), color: [1, 0.86, 0.68], intensity: 18)),
                at: [0, 3, 2], size: 1, rules: [.trackTo(targetObjectID: crate, trackAxis: .negZ, upAxis: .y)])
        return scene
    }

    /// Projects from before deleting cleaned up can look like this.
    private static func sceneWithoutCrate() throws -> DocumentSnapshot {
        var scene = try crateScene()
        let gone = Set(scene.objects.values.filter { ["Crate", "Lid"].contains($0.name) }.map(\.id))
        for id in gone { scene.objects[id] = nil }
        scene.objectOrder.removeAll(where: gone.contains)
        for id in Array(scene.collections.keys) { scene.collections[id]?.objectIDs.removeAll(where: gone.contains) }
        return scene
    }

    private static func select(_ name: String, in state: DocumentEditorState) throws -> ObjectID {
        guard let id = state.snapshot.objects.values.first(where: { $0.name == name })?.id else { throw CheckFailure(description: "No object named \(name)") }
        state.updateSelection { $0.selectSingleObject(id) }
        return id
    }

    private static func deletion(_ name: String, light: Bool, showsCard: Bool = false, scene: @escaping @MainActor () throws -> DocumentSnapshot,
                                 prepare: @escaping @MainActor (DocumentEditorState) throws -> Void) -> InterfacePicture {
        var picture = InterfacePicture("deletion-\(name)" + (light ? "-light" : ""), size: shotSize, appearance: light ? .light : .dark, settle: 2500) {
            try prepare($0.macPolyDocument.editorState)
            if showsCard { try await showCard($0) }
        }
        picture.scene = scene
        return picture
    }

    static let deletions: [InterfacePicture] = [false, true].flatMap { light in
        [deletion("sheet", light: light, scene: crateScene) { state in
            state.requestObjectDeletion([try select("Crate", in: state)])
            guard state.deletionReview != nil else { throw CheckFailure(description: "The sheet did not open") }
        },
        deletion("missing", light: light, showsCard: true, scene: sceneWithoutCrate) { state in
            StudioSectionStore.defaults.set(true, forKey: "macpoly.section.open.Follow and Limit")
            _ = try select("Lamp", in: state)
        }]
    }
}
#endif
