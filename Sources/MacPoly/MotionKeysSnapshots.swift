#if DEBUG
import AppKit
import PolyCore
import SwiftUI

/// Pictures of the sheet that turns motion into keys, with everything in one line and with a refusal that offers help.
@MainActor
extension InterfacePicture {
    private static func truckScene(needle: Bool) throws -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault(name: "Delivery")
        guard let truck = scene.defaultInitialSelection.activeObjectID, let source = scene.objects[truck] else { throw CheckFailure(description: "The default scene has no cube") }
        scene.objects[truck]?.name = "Truck"
        func add(_ name: String, at place: SIMD3<Double>, rules: [ObjectConstraint] = []) throws -> ObjectID {
            let object = SceneObject(name: name, collectionID: source.collectionID, transform: Transform(translation: place, scale: SIMD3(repeating: 0.5)),
                                     kind: source.kind, constraints: rules)
            scene = try DocumentReducer.apply(command: .addObject(object: object), to: scene, selection: .init()).get().snapshot
            return object.id
        }
        let crate = try add("Crate", at: [0, 1.5, 0], rules: [.init(kind: .childOf(targetObjectID: truck))])
        var clip = AnimationClip(name: "Drive", endFrame: 96)
        clip.tracks = [AnimationTrack(target: .objectTranslation(truck), keyframes: [Keyframe(tick: 0, value: .vec3([-3, 0, 0]), interpolation: .cubicHermite),
                                                                                     Keyframe(tick: clip.tick(atFrame: 96), value: .vec3([3, 0, 2]))])]
        scene.clips = [clip.id: clip]
        scene.renderSettings.activeClipID = clip.id
        var drivers = [PropertyDriver(target: .init(crate.rawValue, .scaleY), expression: "0.5 + time * 0.1")]
        if needle {
            let dial = try add("Dial", at: [2, 0, 2])
            drivers = [PropertyDriver(target: .init(dial.rawValue, .locationY), expression: "x", variables: ["x": .init(crate.rawValue, .locationX)])]
        }
        scene.propertyAnimation = PropertyAnimation(drivers: drivers)
        return scene
    }

    static let motionKeys: [InterfacePicture] = [false, true].flatMap { light in
        [("sheet", false), ("refused", true)].flatMap { name, needle in
            [NSSize(width: 1024, height: 700), NSSize(width: 1440, height: 900)].map { size in
                var picture = InterfacePicture("motion-keys-\(name)\(size.width > 1100 ? "" : "-small")\(light ? "-light" : "")", size: size,
                                               appearance: light ? .light : .dark, settle: 3500) {
                    let state = $0.macPolyDocument.editorState
                    guard let crate = state.snapshot.objects.values.first(where: { $0.name == "Crate" })?.id else { throw CheckFailure(description: "No crate") }
                    state.updateSelection { $0.selectSingleObject(crate) }
                    state.executeCommand(id: "object.motionToKeys")
                    guard state.motionKeys != nil else { throw CheckFailure(description: "The sheet did not open") }
                }
                picture.scene = { try truckScene(needle: needle) }
                return picture
            }
        }
    }
}
#endif
