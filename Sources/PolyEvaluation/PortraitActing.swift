import Foundation
import PolyCore

/// A performance lives in ordinary animation tracks. Omitted controls keep the
/// chosen take's timing, and the original take always remains available.
public struct PortraitActing: Equatable, Sendable {
    public var glance = 0.0
    public var blink = 0.0
    public var smile = 0.0
    public var breath = 0.0
    public var speech = ""

    public init() {}

    private static let expressions = [
        "Gaze", "Look leftward", "Look down", "Blink", "Smile", "Jaw open",
        "Corner pull L", "Corner pull R", "Cheek lift L", "Cheek lift R", "Brow lift L", "Brow lift R"
    ]

    public static func supports(in scene: DocumentSnapshot, portrait: ObjectID) -> Bool {
        guard let id = scene.renderSettings.activeClipID, let clip = scene.clips[id],
              scene.keyEditRefusal(clipID: id) == nil, clip.action?.layers.isEmpty != false,
              (8...10_000).contains(clip.frameCount), (1...240).contains(clip.preciseFPS),
              clip.startFrame >= -1_000_000, clip.endFrame <= 1_000_000,
              clip.terminalKeyFrame == nil || clip.terminalKeyFrame == clip.endFrame + 1,
              let object = scene.objects[portrait], let mesh = object.kind.meshData,
              let rig = mesh.skinBinding?.skeletonID, let body = object.parentID,
              PortraitProportions(in: scene, portrait: portrait) != nil, clip.moves(rig, in: scene),
              !scene.effectiveLocked(objectID: portrait), !scene.effectiveLocked(objectID: body),
              !mesh.shapeKeys.contains(where: \.isSolo) else { return false }
        let named = Dictionary(grouping: mesh.shapeKeys, by: \.name)
        let targets = Set(clip.tracks.filter { !$0.keyframes.isEmpty }.map(\.target))
        return expressions.allSatisfy { name in
            guard let keys = named[name], keys.count == 1, let key = keys.first else { return false }
            return targets.contains(.shapeKeyWeight(portrait, key.id))
        }
    }

    public func command(in scene: DocumentSnapshot, portrait: ObjectID) throws -> (command: DocumentCommand, clip: AnimationClip) {
        guard (-1...1).contains(glance), [blink, smile, breath].allSatisfy({ (0...1).contains($0) }) else {
            throw PolyCoreError.invalidOperation("Use a glance from −1 to 1 and blink, smile and breath from 0 to 1.")
        }
        let speaking = !speech.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard speaking || glance != 0 || blink > 0 || smile > 0 || breath > 0 else {
            throw PolyCoreError.invalidOperation("Choose a gesture or give speech cues for the new take.")
        }
        guard Self.supports(in: scene, portrait: portrait), let source = scene.shownClip,
              let object = scene.objects[portrait], let head = object.kind.meshData, let body = object.parentID else {
            throw PolyCoreError.invalidOperation("Choose an unlocked fitted portrait and its combined body and facial take without strips.")
        }
        let cues = speaking ? try SpeechCues(speech).keys(in: source) : []
        let copy = try scene.editableCopyCommand(of: source.id)
        var edits = [copy.command]
        var tracks = [AnimationTrack]()
        let named = Dictionary(grouping: head.shapeKeys, by: \.name)
        func shape(_ name: String) throws -> ShapeKey {
            guard let matches = named[name], matches.count == 1, let key = matches.first,
                  !key.isMuted, !key.vertexDeltas.isEmpty else {
                throw PolyCoreError.invalidOperation("Restore one unmuted ‘\(name)’ shape on the portrait.")
            }
            return key
        }
        func peak(_ name: String) throws -> Double {
            let id = try shape(name).id
            let track = source.tracks.first { $0.target == .shapeKeyWeight(portrait, id) }
            return track?.keyframes.compactMap { if case .scalar(let v) = $0.value { v } else { nil } }.max() ?? 0
        }

        let start = source.startFrame
        let last = source.terminalKeyFrame ?? source.endFrame
        let span = Double(last - start)
        let fps = source.preciseFPS
        func curve(_ name: String, _ value: (Double) -> Double) throws {
            let key = try shape(name)
            let frames = (start...last).map { f in
                Keyframe(tick: source.tick(atFrame: f), value: .scalar(value(Double(f - start) / span)))
            }
            tracks.append(.init(target: .shapeKeyWeight(portrait, key.id), keyframes: frames))
        }
        if glance != 0 {
            // Both lateral targets retract the eye around the socket. Negating
            // one would push the iris through the front of the globe.
            let travel = min(0.09, max(1, (fps * 0.10).rounded()) / span)
            func look(_ t: Double) -> Double {
                let hold = Self.ramp(t, 0.065, 0.065 + travel) * (1 - Self.ramp(t, 0.30, 0.30 + travel))
                let settle = 1 - 0.13 * Self.ramp(t, 0.18, 0.27)
                return hold * settle
            }
            try curve("Gaze") { max(0, glance) * look($0) }
            try curve("Look leftward") { max(0, -glance) * look($0) }
            try curve("Look down") { abs(glance) * 0.35 * Self.ramp($0, 0.19, 0.25) * (1 - Self.ramp($0, 0.27, 0.38)) }
        }
        if blink > 0 {
            // Quick close, brief contact and a slower release, centered on a
            // whole frame even at fractional rates. Keep both ends open.
            let center = (span * 0.22).rounded()
            let close = min(center, max(1, 0.08 * fps))
            let open = min(span - center, max(1, 0.17 * fps))
            try curve("Blink") { t in
                let distance = t * span - center
                return blink * (1 - Self.ramp(abs(distance), 0, distance < 0 ? close : open))
            }
        }
        if smile > 0 {
            // Each study has a leading side. Follow its original smile rather
            // than giving all four faces the same perfectly mirrored movement.
            let left = try peak("Corner pull L") >= peak("Corner pull R")
            let gate = Self.speechWindow(cues, in: source)
            try curve("Smile") { t in
                smile * Self.ramp(t, 0.24, 0.49) * (1 - Self.ramp(t, 0.56, 0.86)) * gate(t)
            }
            for side in ["L", "R"] {
                let leads = (side == "L") == left
                let lag = leads ? 0.0 : 0.055
                try curve("Corner pull " + side) { t in
                    smile * (leads ? 0.71 : 0.32) * Self.ramp(t, 0.18 + lag, 0.40 + lag)
                        * (1 - Self.ramp(t, 0.50 + lag, 0.81 + lag)) * gate(t)
                }
                try curve("Cheek lift " + side) { t in
                    smile * (leads ? 0.80 : 0.66) * Self.ramp(t, 0.25 + lag, 0.52 + lag)
                        * (1 - Self.ramp(t, 0.61, 0.93))
                }
                try curve("Brow lift " + side) { t in
                    smile * (leads ? 0.55 : 0.34) * Self.ramp(t, 0.10 + lag, 0.26 + lag)
                        * (1 - Self.ramp(t, 0.31, 0.67))
                }
            }
        }
        if speaking {
            let mouth = try Self.articulation(cues, in: source, owner: portrait, head: head,
                                              jaw: shape("Jaw open"), width: shape("Mouth width"), lips: shape("Lip fullness"))
            edits += mouth.commands
            tracks += mouth.tracks
        }
        if breath > 0 {
            var motion = copy.clip
            let owners = Set([body] + scene.garments(on: body))
            motion.tracks.removeAll {
                guard case .shapeKeyWeight(let owner, let key) = $0.target else { return false }
                return owners.contains(owner) && PortraitBreath.isManaged(key, on: owner)
            }
            let breathing = try PortraitBreath.prepare(in: scene, portrait: portrait, clip: motion, strength: breath)
            edits += breathing.commands
            tracks += breathing.tracks
        }
        try Self.check(tracks, in: scene, source: source)
        let names = Set(scene.clips.values.map(\.name))
        var title = "Portrait performance", number = 2
        while names.contains(title) {
            title = "Portrait performance \(number)"
            number += 1
        }
        edits.append(.updateClipRange(clipID: copy.clip.id, name: title))
        edits.append(.setMotionKeys(clipID: copy.clip.id, tracks: tracks))
        let command = DocumentCommand.batch(commands: edits, label: "New portrait performance")
        let result = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        guard let clip = result.clips[copy.clip.id] else { throw PolyCoreError.clipNotFound(copy.clip.id) }
        return (command, clip)
    }

    private static func ramp(_ x: Double, _ a: Double, _ b: Double) -> Double {
        let t = max(0, min(1, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    private typealias Poses = [(Int, SIMD3<Double>)]

    private static func speechWindow(_ poses: Poses, in clip: AnimationClip) -> (Double) -> Double {
        guard let first = poses.first, let last = poses.last(where: { $0.0 <= clip.endFrame }) else { return { _ in 1 } }
        let lead = max(1, clip.preciseFPS * 0.1)
        return { t in
            let frame = Double(clip.startFrame) + t * Double((clip.terminalKeyFrame ?? clip.endFrame) - clip.startFrame)
            return 1 - ramp(frame, Double(first.0) - lead, Double(first.0)) * (1 - ramp(frame, Double(last.0), Double(last.0) + lead))
        }
    }

    private static func articulation(_ poses: Poses, in clip: AnimationClip, owner: ObjectID, head: MeshObjectData,
                                     jaw: ShapeKey, width: ShapeKey, lips: ShapeKey) throws
        -> (commands: [DocumentCommand], tracks: [AnimationTrack]) {
        var edits = [DocumentCommand](), tracks = [AnimationTrack]()
        var keys = head.shapeKeys
        for component in 0..<3 {
            let id: ShapeKeyID
            if component == 0 {
                id = jaw.id
            } else {
                // Keep the width and fullness sliders available for sculpture.
                // These timelined copies have zero rest weight on every other take.
                let spread = component == 1
                let name = spread ? "Speech spread" : "Speech round"
                var bytes = owner.rawValue.uuid
                bytes.0 ^= 0x84
                bytes.1 ^= UInt8(component)
                id = ShapeKeyID(rawValue: UUID(uuid: bytes))
                let existing = keys.first { $0.id == id }
                if existing == nil && !poses.contains(where: { $0.1[component] > 0 }) { continue }
                var deltas = width.vertexDeltas.mapValues { SIMD3<Double>($0.x * (spread ? 1 : -0.94), 0, 0) }
                if !spread {
                    for (vertex, delta) in lips.vertexDeltas {
                        deltas[vertex, default: .zero].z = 1.25 * delta.z
                    }
                }
                let key = ShapeKey(id: id, name: name, vertexDeltas: deltas)
                guard !keys.contains(where: { $0.name == name && $0.id != id }),
                      existing == nil || existing == key else {
                    throw PolyCoreError.invalidOperation("Restore the original ‘\(name)’ shape before reusing this articulation.")
                }
                if existing == nil {
                    keys.append(key)
                    edits.append(.addShapeKey(objectID: owner, shapeKey: key))
                }
            }
            let frames = poses.map { Keyframe(tick: clip.tick(atFrame: $0.0), value: .scalar($0.1[component])) }
            tracks.append(.init(target: .shapeKeyWeight(owner, id), keyframes: frames))
        }
        try keys.validateShapeKeys()
        return (edits, tracks)
    }

    private static func check(_ tracks: [AnimationTrack], in scene: DocumentSnapshot, source: AnimationClip) throws {
        for track in tracks {
            guard case .shapeKeyWeight(let owner, let key) = track.target,
                  let mesh = scene.objects[owner]?.kind.meshData else { throw PolyCoreError.invalidOperation("Missing performance mesh.") }
            let path = AnimatedPath(owner.rawValue, .shapeWeight, element: key.rawValue)
            let existing = source.tracks.first { $0.target == track.target }
            guard scene.propertyAnimation?.curves.contains(where: { $0.clipID == source.id && $0.target == path }) != true,
                  scene.propertyAnimation?.drivers.contains(where: { $0.target == path }) != true,
                  !mesh.faceControls.contains(where: { $0.links.contains { $0.shapeKeyID == key } }),
                  mesh.blinking?.keys.contains(key) != true,
                  !scene.skeletons.values.contains(where: { $0.rigAuthoring?.correctives.contains { $0.shapeKeyID == key } == true }),
                  source.action?.channels.contains(where: { $0.trackID == existing?.id }) != true else {
                throw PolyCoreError.invalidOperation("Disconnect animation controls or drivers on the requested shapes first.")
            }
            let range = mesh.shapeKeys.key(key)?.range ?? 0...1
            guard track.keyframes.allSatisfy({ if case .scalar(let x) = $0.value { return range.contains(x) }; return false }) else {
                throw PolyCoreError.invalidOperation("Restore the original range of the performance shape.")
            }
        }
    }
}
