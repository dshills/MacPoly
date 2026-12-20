import Foundation
import PolyCore
import simd

public extension TrackingSolver {
    /// Camera keys drive the normal scene evaluator. For nonzero radial terms
    /// or principal offsets, use a rectified plate or redistort the rendered
    /// image with TrackingFilm before compositing onto the original plate.
    static func command(_ project: TrackingProject, solution: [TrackingPose], snapshot: DocumentSnapshot,
                        objectID: ObjectID? = nil) throws -> DocumentCommand {
        try project.validate()
        guard let first = solution.first, let last = solution.last, first.frame >= 0, last.frame <= 10_000_000,
              zip(solution,solution.dropFirst()).allSatisfy({ $0.frame < $1.frame }) else {
            throw TrackingError("Provide an ordered pose sequence.")
        }
        var commands: [DocumentCommand] = [.setTracking(project)]
        var settings = snapshot.renderSettings
        let id = objectID ?? ObjectID()
        let name: String
        if let objectID {
            guard let object = snapshot.objects[objectID], object.parentID == nil, object.constraints.isEmpty,
                  !object.locked, object.transform.scale == SIMD3(repeating:1), object.kind.meshData != nil else {
                throw TrackingError("Select an unlocked, unconstrained top-level mesh with applied scale.")
            }
            name = "Track " + object.name
        } else {
            name = "Tracked camera"
            let data = CameraData(projection:.perspective(focalLengthMM:project.camera.focalLengthMM))
            let camera = SceneObject(id:id,name:name,collectionID:snapshot.rootCollectionID,
                                     transform:first.transform,kind:.camera(data))
            commands.append(.addObject(object:camera))
            settings.activeCameraID = id
        }
        var translations = [Keyframe](), rotations = [Keyframe]()
        var previous = first.transform.rotation
        for sample in solution {
            let tick = project.rate.ticks(at:Int64(sample.frame))
            let q = sample.transform.rotation.ensuredSignContinuity(relativeTo:previous)
            translations.append(.init(tick:tick,value:.vec3(sample.transform.translation)))
            rotations.append(.init(tick:tick,value:.quat(q)))
            previous = q
        }
        let clip = AnimationClip(name:name,fps:Int(project.rate.value.rounded()),startFrame:first.frame,endFrame:last.frame,
            tracks:[.init(target:.objectTranslation(id),keyframes:translations),
                    .init(target:.objectRotation(id),keyframes:rotations)],action:.init(frameRate:project.rate))
        commands.append(.createClip(clip:clip))
        settings.activeClipID = clip.id
        settings.width = project.camera.width
        settings.height = project.camera.height
        try settings.validate()
        commands.append(.updateRenderSettings(settings))
        return .batch(commands:commands,label:"Apply tracked motion")
    }
}
