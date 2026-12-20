import Foundation

/// A provisional single-key edit. No document changes until the whole command succeeds.
public struct KeyframeAdjustment: Sendable {
    public let original: Keyframe
    public var interpolation: InterpolationMode
    public var components: [String]
    public var incoming: [String]
    public var outgoing: [String]

    public init(_ key: Keyframe) {
        original = key
        interpolation = key.interpolation
        let values: [Double]
        switch key.value {
        case .scalar(let value): values = [value]
        case .vec3(let v): values = [v.x, v.y, v.z]
        case .quat(let q): values = [q.x, q.y, q.z, q.w]
        }
        components = values.map { String($0) }
        func slopes(_ values: [Double]?, count: Int) -> [String] {
            (0..<count).map { i in values.flatMap { $0.indices.contains(i) ? String($0[i]) : nil } ?? "" }
        }
        incoming = slopes(key.inTangent, count: values.count)
        outgoing = slopes(key.outTangent, count: values.count)
    }

    private func replacement(for track: AnimationTrack) throws -> Keyframe {
        let count = track.target.expectedComponentCount
        func numbers(_ fields: [String], name: String) throws -> [Double] {
            guard fields.count == count else {
                throw PolyCoreError.invalidAnimationParameter("Expected \(count) \(name) components.")
            }
            return try fields.map { field in
                let text = field.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let value = Double(text), value.isFinite else {
                    throw PolyCoreError.invalidAnimationParameter("Enter a finite \(name) for every component, using a decimal point.")
                }
                return value
            }
        }
        let v = try numbers(components, name: "value")
        var key = original
        key.interpolation = interpolation
        switch count {
        case 1: key.value = .scalar(v[0])
        case 3: key.value = .vec3([v[0], v[1], v[2]])
        default:
            let q = Quatd(x: v[0], y: v[1], z: v[2], w: v[3])
            guard interpolation != .cubicHermite, q.normalized() != nil else {
                throw PolyCoreError.invalidAnimationParameter("Use a nonzero quaternion with Step or Linear interpolation.")
            }
            key.value = .quat(q)
        }
        if interpolation == .cubicHermite {
            key.inTangent = incoming.allSatisfy(\.isEmpty) ? nil : try numbers(incoming, name: "slope in")
            key.outTangent = outgoing.allSatisfy(\.isEmpty) ? nil : try numbers(outgoing, name: "slope out")
        }
        return key
    }

    /// The offset applies to all selected keys. A single replacement keeps its ID and offsets
    /// from its original tick, including subframes. Never overwrite a neighbor implicitly.
    public static func command(clip: AnimationClip, trackID: TrackID, ids: Set<KeyID>,
                               offsetFrames: Int, edit: Self?) throws -> DocumentCommand? {
        guard let track = clip.tracks.first(where: { $0.id == trackID }),
              !ids.isEmpty, ids.isSubset(of: Set(track.keyframes.map(\.id))) else {
            throw PolyCoreError.invalidAnimationParameter("Select keys from the current track.")
        }
        guard (-1_000_000...1_000_000).contains(offsetFrames) else {
            throw PolyCoreError.invalidAnimationParameter("Move keys by at most one million frames.")
        }
        var commands = [DocumentCommand]()
        if let edit {
            guard ids == [edit.original.id], track.keyframes.contains(edit.original),
                  clip.tracks.filter({ $0.target == track.target }).count == 1 else {
                throw PolyCoreError.invalidAnimationParameter("The selected key or track changed. Reopen Keyframes.")
            }
            let key = try edit.replacement(for: track)
            if key != edit.original {
                commands.append(.insertKeyframe(clipID: clip.id, target: track.target, keyframe: key))
            }
        }
        if offsetFrames != 0 {
            commands.append(.moveKeyframes(clipID: clip.id, keyIDs: ids, deltaTicks: clip.tick(atFrame: offsetFrames)))
        }
        guard let first = commands.first else { return nil }
        return commands.count == 1 ? first : .batch(commands: commands, label: "Edit Keyframe")
    }
}
