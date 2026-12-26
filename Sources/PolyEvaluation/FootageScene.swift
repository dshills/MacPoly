import Foundation
import PolyCore
import simd

/// The clip that a camera was found in.
public struct FootageClip: Sendable {
    public let url: URL
    public let rate: RationalRate
    public init(url: URL, rate: RationalRate) {
        self.url = url
        self.rate = rate
    }
}

public extension FootageSolution {
    /// How many points are kept with the scene, for looking at them and for finding the floor again.
    static let keptPoints = 240

    /// Puts the camera into a scene in one step: it moves as in the clip, and shows the clip behind everything.
    /// Moves that the scene has already keep playing.
    func command(for clip: FootageClip, tracks: [FootageTrack], in scene: DocumentSnapshot) throws -> (command: DocumentCommand, camera: ObjectID) {
        guard poses.count > 1, poses.allSatisfy({ $0.rotation.isNormalized }) else { throw TrackingError("The camera was not found in enough pictures.") }
        let id = ObjectID(), name = String(clip.url.deletingPathExtension().lastPathComponent.prefix(40))
        var data = CameraData(projection: .perspective(focalLengthMM: camera.focalLengthMM))
        data.showSafeFrame = false
        data.farClip = max(1000, 20 * (points.values.map { simd_length($0) }.max() ?? 0))
        data.viewfinder.backdrops = [CameraBackdrop(name: name, source: .movie(path: clip.url.standardizedFileURL.path))]
        try data.viewfinder.validate()
        let object = SceneObject(id: id, name: "Camera from “\(name)”", collectionID: scene.rootCollectionID, transform: poses[0], kind: .camera(data))

        var places = [Keyframe](), turns = [Keyframe](), last = poses[0].rotation
        for (i, pose) in poses.enumerated() {
            let tick = clip.rate.ticks(at: Int64(firstFrame + i)), turn = pose.rotation.ensuredSignContinuity(relativeTo: last)
            places.append(Keyframe(tick: tick, value: .vec3(pose.translation)))
            turns.append(Keyframe(tick: tick, value: .quat(turn)))
            last = turn
        }
        let moves = [AnimationTrack(target: .objectTranslation(id), keyframes: places), AnimationTrack(target: .objectRotation(id), keyframes: turns)]
        var commands: [DocumentCommand] = [.addObject(object: object), .setTracking(try project(for: clip, tracks: tracks))], settings = scene.renderSettings
        if let active = settings.activeClipID.flatMap({ scene.clips[$0] }), !active.tracks.isEmpty {
            for track in moves { commands += track.keyframes.map { .insertKeyframe(clipID: active.id, target: track.target, keyframe: $0) } }
            // The scene takes over the pace of the clip, so that each of its pictures is drawn once.
            var action = active.action ?? .init()
            action.frameRate = clip.rate
            let start = Int(clip.rate.nearestIndex(at: active.startTick)), end = max(Int(clip.rate.nearestIndex(at: active.endTick)), firstFrame + poses.count - 1)
            commands.append(.updateClipRange(clipID: active.id, fps: max(1, Int(clip.rate.value.rounded())), startFrame: min(start, end), endFrame: end, terminalKeyFrame: .some(nil)))
            commands.append(.setAction(clipID: active.id, settings: action))
        } else {
            let made = AnimationClip(name: name, fps: max(1, Int(clip.rate.value.rounded())), startFrame: 0, endFrame: firstFrame + poses.count - 1, tracks: moves, action: .init(frameRate: clip.rate))
            commands.append(.createClip(clip: made))
            settings.activeClipID = made.id
        }
        settings.activeCameraID = id
        settings.width = camera.width
        settings.height = camera.height
        try settings.validate()
        commands.append(.updateRenderSettings(settings))
        return (.batch(commands: commands, label: "Match Video"), id)
    }

    /// The points that were seen longest, with their places in the pictures and in the scene.
    private func project(for clip: FootageClip, tracks: [FootageTrack]) throws -> TrackingProject {
        let known = tracks.filter { points[$0.id] != nil }.sorted { ($0.places.count, $1.id) > ($1.places.count, $0.id) }.prefix(Self.keptPoints)
        let markers = known.enumerated().map { i, track in
            TrackingMarker(name: "Point \(i + 1)", position: points[track.id], samples: track.places.enumerated().map { MarkerSample(frame: track.first + $0.offset, pixel: $0.element) })
        }
        return TrackingProject(camera: camera, rate: clip.rate, sourceName: clip.url.lastPathComponent, markers: markers, initialCamera: poses[0])
    }
}
