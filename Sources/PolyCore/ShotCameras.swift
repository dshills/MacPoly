import Foundation

/// One stretch of a clip seen through one camera.
public struct CameraCut: Sendable, Hashable, Identifiable {
    public let id: UUID
    public let tick: Int64
    public let camera: ObjectID
}

public extension DocumentSnapshot {
    /// Where the clip's own markers change the camera, in time order. Of markers on one tick, the last one counts,
    /// as in `shotCamera(clipID:tick:)`.
    func cameraCuts(clipID: ClipID?) -> [CameraCut] {
        var cuts = [Int64: CameraCut]()
        for marker in clipID.flatMap({ clips[$0]?.action?.markers }) ?? [] {
            guard let camera = marker.camera, objects[camera]?.kind.cameraData != nil, belongsToSelectedScene(camera) else { continue }
            cuts[marker.tick] = CameraCut(id: marker.id, tick: marker.tick, camera: camera)
        }
        return cuts.values.sorted { $0.tick < $1.tick }
    }

    /// The camera of the shot when a frame starts.
    func shotCamera(clipID: ClipID?, frame: Int) -> ObjectID? {
        shotCamera(clipID: clipID, tick: clipID.flatMap { clips[$0]?.tick(atFrame: frame) } ?? TimeClock.frameToTicks(frame: frame, fps: 24))
    }

    /// The same scene seen through one camera for all of the clip. A shutter opens on one camera and must keep it,
    /// also when a marker changes the camera before it closes.
    func holdingCamera(_ camera: ObjectID?, clipID: ClipID?) -> DocumentSnapshot {
        var held = self
        held.renderSettings.activeCameraID = camera
        guard let clipID, let markers = clips[clipID]?.action?.markers, markers.contains(where: { $0.camera != nil }) else { return held }
        held.clips[clipID]?.action?.markers = markers.map { ActionMarker(id: $0.id, name: $0.name, tick: $0.tick) }
        return held
    }
}
