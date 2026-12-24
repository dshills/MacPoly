import Foundation

public extension DocumentSnapshot {
    /// The camera of the shot at a tick: the last marker at or before it that holds a camera, else the active camera.
    /// Only the clip's own markers count, never those of clips its strips play.
    func shotCamera(clipID: ClipID?, tick: Int64) -> ObjectID? {
        var found: ActionMarker?
        for marker in clipID.flatMap({ clips[$0]?.action?.markers }) ?? [] where marker.tick <= tick {
            guard let camera = marker.camera, objects[camera]?.kind.cameraData != nil, belongsToSelectedScene(camera),
                  marker.tick >= found?.tick ?? .min else { continue }
            found = marker
        }
        return found?.camera ?? renderSettings.activeCameraID
    }

    /// The clips a marker edit changes together. A physics result carries the markers of the clip it was solved from, and a
    /// new run copies them again, so both always hold the same ones.
    func clipsSharingMarkers(with clipID: ClipID) -> [ClipID] {
        guard let result = physics?.result, let source = result.sourceClipID, clips[source] != nil, clips[result.clipID] != nil,
              clipID == source || clipID == result.clipID else { return [clipID] }
        return [clipID, clipID == source ? result.clipID : source]
    }

    /// Why the markers cannot be edited, or nil. Those of a solved clip can, because its source gets the same ones.
    var markerEditRefusal: String? { isReadOnly ? PolyCoreError.readOnlyDocument.localizedDescription : nil }

    /// Replaces every marker of a clip.
    func settingMarkers(_ markers: [ActionMarker], clipID: ClipID) throws -> DocumentSnapshot {
        func fail(_ message: String) -> PolyCoreError { .invalidAnimationParameter(message) }
        guard markers.count <= 16_384 else { throw fail("A clip holds at most 16,384 markers. Delete some first.") }
        guard Set(markers.map(\.id)).count == markers.count else { throw fail("Two markers share an ID. Give each marker its own.") }
        for marker in markers {
            guard marker.name.utf8.count <= 256 else { throw fail("Marker names hold at most 256 bytes. Shorten the name.") }
            guard marker.tick.magnitude <= 1 << 60 else { throw fail("The marker ‘\(marker.name)’ is outside the time range.") }
        }
        var next = self
        for id in clipsSharingMarkers(with: clipID) {
            guard var clip = next.clips[id] else { throw PolyCoreError.clipNotFound(id) }
            var settings = clip.action ?? ActionSettings()
            settings.markers = markers
            clip.action = settings == ActionSettings() ? nil : settings
            next.clips[id] = clip
        }
        try next.validateMarkerCameras()
        return next
    }

    /// Whether the project holds eases, newer modifiers or extrapolation, or a marker with a camera. Plain markers do not count.
    var usesAnimationEditing: Bool {
        clips.values.contains { clip in
            clip.tracks.contains { [.continueSlope, .cycleOffset].contains($0.extrapolation) }
                || clip.action?.channels.contains(where: \.usesAnimationEditing) == true
                || clip.action?.markers.contains { $0.camera != nil } == true
        } || propertyAnimation?.curves.contains(where: \.usesAnimationEditing) == true
    }

    internal func validateMarkerCameras() throws {
        for clip in clips.values {
            for marker in clip.action?.markers ?? [] {
                guard let camera = marker.camera, objects[camera]?.kind.cameraData == nil else { continue }
                throw PolyCoreError.invalidAnimationParameter(
                    "The marker ‘\(marker.name)’ in ‘\(clip.name)’ holds a camera that is not in the scene. Choose another camera or clear it.")
            }
        }
    }

    /// Markers stay when their camera goes, without a camera.
    internal mutating func clearMarkerCameras(_ gone: Set<ObjectID>) {
        for (id, clip) in clips {
            guard let markers = clip.action?.markers, markers.contains(where: { $0.camera.map(gone.contains) == true }) else { continue }
            clips[id]?.action?.markers = markers.map { marker in
                var marker = marker
                if let camera = marker.camera, gone.contains(camera) { marker.camera = nil }
                return marker
            }
        }
    }
}

public extension PropertyCurve {
    var usesAnimationEditing: Bool {
        [.continueSlope, .cycleOffset].contains(extrapolation) || channel?.usesAnimationEditing == true
    }
}
