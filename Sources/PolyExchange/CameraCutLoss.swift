import Foundation
import PolyCore

/// Files for other apps show one camera at a time and cannot say when a marker changes it.
enum CameraCutLoss {
    static func items(_ snapshot: DocumentSnapshot, clips: [AnimationClip], exporting ids: Set<ObjectID>) -> [ExchangeLossItem] {
        let cut = clips.filter { clip in snapshot.cameraCuts(clipID: clip.id).contains { ids.contains($0.camera) } }
        guard !cut.isEmpty else { return [] }
        return [ExchangeLossItem(code: .animation, message: "Camera changes at markers are left out. Switch cameras again in the other app.",
                                 affectedEntities: cut.map(\.name).sorted())]
    }
}

extension ActionSettings {
    /// Markers change no motion, so a clip that holds only them keeps its own keys in other files.
    var holdsOnlyMarkers: Bool {
        !markers.isEmpty && self == ActionSettings(markers: markers)
    }
}

extension AnimationClip {
    /// The lengths of Stepped Time on the clip's transform channels.
    var steppedTimes: Set<Int64> {
        let moving = Set(tracks.lazy.filter(\.target.isTransformChannel).map(\.id))
        return Set((action?.channels ?? []).filter { moving.contains($0.trackID) }.flatMap(\.modifiers).compactMap {
            if case .stepped(let length) = $0 { length } else { nil }
        })
    }
}
