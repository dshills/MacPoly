import Foundation
import simd

/// Each row gives the frame where the mouth reaches a sound, then its optional
/// intensity. English ARPAbet includes stressed vowels like AH0 and IY1.
public struct SpeechCues: Sendable {
    public struct Cue: Sendable {
        public let frame: Int
        public let sound: String
        public let amount: Double
        /// Jaw opening, mouth spread, lip rounding.
        public let weights: SIMD3<Double>
    }

    public let cues: [Cue]
    public static let maximumRows = 2_000
    public static let example = "0 REST\n2 M\n5 IY\n10 T\n13 Y\n16 UW\n20 REST"

    private static func pose(for sound: String) -> SIMD3<Double>? {
        switch sound {
        case "REST", "SIL", "B", "M", "P": .zero
        case "AA", "AY", "AW": [0.82, 0.10, 0]
        case "AE", "EH": [0.58, 0.36, 0]
        case "AH", "HH": [0.53, 0, 0]
        case "AO", "OY": [0.64, 0, 0.60]
        case "OW": [0.44, 0, 0.90]
        case "UW", "W": [0.21, 0, 1.0]
        case "UH", "ER", "R": [0.26, 0, 0.50]
        case "IY", "Y": [0.17, 0.61, 0]
        case "IH", "EY": [0.32, 0.44, 0]
        case "F", "V": [0.07, 0.22, 0]
        case "CH", "SH", "ZH", "JH": [0.13, 0, 0.55]
        case "S", "Z": [0.09, 0.29, 0]
        case "D", "T", "N", "G", "K", "NG", "TH", "DH": [0.18, 0.08, 0]
        case "L": [0.31, 0.14, 0]
        case "OPEN": [1, 0, 0]
        default: nil
        }
    }

    public init(_ text: String) throws {
        guard text.utf8.count <= 128_000 else { throw PolyCoreError.invalidOperation("Split the dialogue into shorter passages.") }
        var result: [Cue] = []
        for (index, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let row = line.prefix { $0 != "#" }.split { $0.isWhitespace || $0 == "," }
            if row.isEmpty { continue }
            guard row.count == 2 || row.count == 3, let frame = Int(row[0]), (-1_000_000...1_000_000).contains(frame),
                  frame > result.last?.frame ?? Int.min else {
                throw PolyCoreError.invalidOperation("Line \(index + 1) needs a frame after the previous one, a sound and optionally an amount.")
            }
            var sound = row[1].uppercased()
            if let end = sound.last, "012".contains(end) { sound.removeLast() }
            guard let weights = Self.pose(for: sound), let amount = row.count == 3 ? Double(row[2]) : 1.0,
                  (0...1).contains(amount) else {
                throw PolyCoreError.invalidOperation("Line \(index + 1) needs an ARPAbet sound, OPEN or REST and an amount from 0 to 1.")
            }
            result.append(Cue(frame: frame, sound: sound, amount: amount, weights: weights * amount))
            guard result.count <= Self.maximumRows else { throw PolyCoreError.invalidOperation("Use at most \(Self.maximumRows) cues.") }
        }
        guard result.contains(where: { $0.weights != .zero }) else {
            throw PolyCoreError.invalidOperation("Include at least one open sound such as AA.")
        }
        cues = result
    }

    /// During long gaps hold the previous articulation, then lead into the next
    /// one over approximately 80 ms. Explicit silence holds the closed mouth.
    public func keys(in clip: AnimationClip) throws -> [(Int, SIMD3<Double>)] {
        let lead = max(1, Int((clip.preciseFPS * 0.08).rounded()))
        guard let first = cues.first, let last = cues.last,
              first.frame >= clip.startFrame, last.frame <= clip.endFrame else {
            throw PolyCoreError.invalidOperation("Use frame numbers inside \(clip.startFrame)…\(clip.endFrame) or create a separate clip.")
        }
        var keys = [(Int, SIMD3<Double>)]()
        if first.frame > clip.startFrame { keys.append((max(clip.startFrame, first.frame - lead), .zero)) }
        for cue in cues {
            if let prior = keys.last, cue.frame - prior.0 > lead, cue.weights != prior.1 {
                keys.append((cue.frame - lead, prior.1))
            }
            keys.append((cue.frame, cue.weights))
        }
        if last.frame < clip.endFrame && last.weights != .zero {
            keys.append((min(clip.endFrame, last.frame + lead), .zero))
        }
        if let end = clip.terminalKeyFrame, end > clip.endFrame {
            keys.append((end, keys[0].1))
        }
        return keys
    }
}

public extension DocumentSnapshot {
    /// Paste complete, ordinary shape tracks in one undo step. Refuse occupied
    /// channels before any paste can overwrite authored timing or lose a driver.
    func lipSyncCommand(_ cues: SpeechCues, on objectID: ObjectID, clipID: ClipID? = nil) throws -> DocumentCommand {
        guard !isReadOnly else { throw PolyCoreError.readOnlyDocument }
        guard let data = objects[objectID]?.kind.meshData, !effectiveLocked(objectID: objectID),
              !data.shapeKeys.contains(where: \.isSolo) else {
            throw PolyCoreError.invalidOperation("Choose an unlocked character and turn off Solo on its shape keys.")
        }
        let clip: AnimationClip
        if let clipID {
            guard let current = clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
            if let reason = keyEditRefusal(clipID: clipID) { throw PolyCoreError.invalidOperation(reason) }
            guard current.action?.layers.isEmpty != false else {
                throw PolyCoreError.invalidOperation("Choose a plain action or make a separate dialogue clip.")
            }
            clip = current
        } else {
            let start = min(0, cues.cues.first!.frame)
            let end = cues.cues.last!.frame + 2
            clip = AnimationClip(name: "Dialogue", fps: 24, startFrame: start, endFrame: end)
        }
        let poses = try cues.keys(in: clip)
        var keys = data.shapeKeys
        func shape(_ name: String) throws -> ShapeKey {
            let matches = keys.filter { $0.name == name }
            guard matches.count == 1, let key = matches.first, !key.isMuted, !key.vertexDeltas.isEmpty else {
                throw PolyCoreError.invalidOperation("The character needs one enabled \(name) shape. Turn on expressions when adding the character.")
            }
            return key
        }

        var commands: [DocumentCommand] = []
        var channels = [(ShapeKey, Int)]()
        channels.append((try shape("jawOpen"), 0))
        if poses.contains(where: { $0.1.y > 0 }) {
            channels.append((try shape("mouthSmileLeft"), 1))
            channels.append((try shape("mouthSmileRight"), 1))
        }
        if poses.contains(where: { $0.1.z > 0 }) {
            if !keys.contains(where: { $0.name == "mouthPucker" }) {
                // The generated smile's lateral motion peaks at the lip corners.
                // Bring these inward and forward, omitting the eye and cheek lift.
                let smiles = try [shape("mouthSmileLeft"), shape("mouthSmileRight")]
                var deltas = [UInt64: SIMD3<Double>]()
                for smile in smiles {
                    let peak = smile.vertexDeltas.values.map { abs($0.x) }.max() ?? 0
                    for (vertex, displacement) in smile.vertexDeltas where abs(displacement.x) > peak * 0.31 {
                        let share = (abs(displacement.x) / peak - 0.31) / 0.69
                        deltas[vertex, default: .zero] += SIMD3(-displacement.x, -0.08 * peak, 0.7 * peak) * share
                    }
                }
                keys.append(ShapeKey(name: "mouthPucker", vertexDeltas: deltas))
                commands.append(.setShapeKeys(objectID: objectID, keys: keys, label: "Add Lip Rounding"))
            }
            channels.append((try shape("mouthPucker"), 2))
        }
        var clipboard = KeyClipboard(channels: [])
        for (key, component) in channels {
            let target = TrackTarget.shapeKeyWeight(objectID, key.id)
            func touches(_ path: AnimatedPath) -> Bool {
                path.channel == .shapeWeight && path.owner == objectID.rawValue && path.element == key.id.rawValue
            }
            guard !clip.tracks.contains(where: { $0.target == target }),
                  propertyAnimation?.curves.contains(where: { $0.clipID == clip.id && touches($0.target) }) != true,
                  propertyAnimation?.drivers.contains(where: { touches($0.target) }) != true else {
                throw PolyCoreError.invalidOperation("‘\(key.name)’ already has animation. Keep those keys and choose a separate clip or remove the driver.")
            }
            guard poses.allSatisfy({ key.range.contains($0.1[component]) }) else {
                throw PolyCoreError.invalidOperation("Widen the range of ‘\(key.name)’ to include the requested weights.")
            }
            let frames = poses.map { Keyframe(tick: clip.tick(atFrame: $0.0), value: .scalar($0.1[component])) }
            clipboard.channels.append(.init(target: .track(target), name: key.name, element: key.name, keys: frames, handles: [], eases: []))
        }
        clipboard.seed = UUID()
        if clipID == nil { commands.append(.createClip(clip: clip)) }
        commands.append(.editCurves(clipID: clip.id, edit: .paste(clipboard, at: 0, onto: nil)))
        if renderSettings.activeClipID != clip.id {
            var render = renderSettings
            render.activeClipID = clip.id
            commands.append(.updateRenderSettings(render))
        }
        return .batch(commands: commands, label: "Lip Sync")
    }
}
