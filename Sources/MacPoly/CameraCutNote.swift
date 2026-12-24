import PolyCore

/// Says in words when markers decide the camera of a render, so that the camera picker never seems broken.
enum CameraCutNote {
    static func text(in scene: DocumentSnapshot, clipID: ClipID?) -> String? {
        guard let clip = clipID.flatMap({ scene.clips[$0] }), let first = scene.cameraCuts(clipID: clipID).first else { return nil }
        let count = scene.cameraCuts(clipID: clipID).count
        let name = scene.objects[first.camera]?.name ?? "another camera"
        let frame = clip.nearestFrame(atTick: first.tick)
        return count == 1 ? "A marker switches to \(name) at frame \(frame)."
            : "\(count) markers switch cameras, starting with \(name) at frame \(frame)."
    }
}
