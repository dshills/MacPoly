import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Motion from a file, read on its own, so that it can be brought to an armature without adding the file's figure to the project.
public struct MotionFile: Sendable {
    public let name: String
    /// A small project that holds only what the file does.
    public let scene: DocumentSnapshot
    public let skeletonID: SkeletonID
    /// Clips that move the armature, sorted by name.
    public let clips: [AnimationClip]
    public let notes: [String]

    /// Formats that can carry motion.
    /// What went wrong in plain words, and what the reader found, for somebody who can repair the file.
    public static func words(for error: any Error) -> (title: String, detail: String) {
        let text = error.localizedDescription, isCut = ["unexpected end", "incomplete", "truncated"].contains { text.lowercased().contains($0) }
        let detail = text.hasPrefix("Invalid input: ") ? String(text.dropFirst(15)) : text
        return (isCut ? "This motion file is incomplete. Try to download or export it again." : "MacPoly cannot use this motion file.", detail)
    }

    public static let formats = ["bvh", "fbx", "glb", "gltf", "usd", "usda", "usdc", "usdz"]

    public static func read(_ url: URL, authorizedRoot: URL? = nil) throws -> MotionFile {
        let kind = url.pathExtension.lowercased(), title = url.deletingPathExtension().lastPathComponent
        guard formats.contains(kind) else { throw ExchangeError.invalidInput("“\(url.lastPathComponent)” is no motion file. Use \(formats.map { "." + $0 }.joined(separator: ", ")).") }
        if kind == "bvh" { return try bvh(ExchangeFiles.read(url, limit: 32 << 20), name: title) }
        guard let format = ExchangeFormat(rawValue: kind) else { throw ExchangeError.invalidInput("“\(url.lastPathComponent)” cannot be read.") }
        let result = try ExchangeRegistry.read(format, from: url, authorizedRoot: authorizedRoot)
        var scene = result.snapshot, notes = result.report.warnings.map(\.message)
        let moving = scene.skeletons.values.map { ($0, MotionCheck.clips(of: $0, in: scene)) }.filter { !$0.1.isEmpty }
            .max { ($0.1.count, $0.0.joints.count, $1.0.id.uuidString) < ($1.1.count, $1.0.joints.count, $0.0.id.uuidString) }
        guard let moving else { throw ExchangeError.invalidInput("“\(url.lastPathComponent)” holds no armature that moves.") }
        let rig = moving.0
        var clips = moving.1
        for i in clips.indices where clips[i].endFrame - clips[i].startFrame > 8 {
            let clip = clips[i], first = try SkeletonMotion(clip, of: rig.id, in: scene, frames: clip.startFrame...clip.startFrame + 4, loops: false).poses.map(\.turns)
            guard first.count == 5, leapsAway(rig.joints.indices.map { j in first.map { $0[j] } }) else { continue }
            clips[i].startFrame += 1
            scene.clips[clip.id] = clips[i]
            notes.append("The first frame of “\(clip.name)” only shows a reference pose, so the motion starts at the next one.")
        }
        return MotionFile(name: title, scene: scene, skeletonID: rig.id, clips: clips, notes: notes)
    }

    /// BVH says neither which way is up nor how large a unit is. The figure tells.
    public static func bvh(_ data: Data, name: String) throws -> MotionFile {
        var notes = [String]()
        func read(_ up: BVHCoordinates.Up, _ unit: BVHCoordinates.Unit, _ positions: BVHCoordinates.Positions) throws -> BVHImport {
            try BVHMotion.decode(data, name: name, coordinates: .init(up: up, unit: unit, positions: positions))
        }
        var found = try read(.y, .metres, .absolute)
        let (up, height) = stature(found.skeleton)
        let units = BVHCoordinates.Unit.allCases
        let sizes: [BVHCoordinates.Unit: Double] = [.metres: 1, .centimetres: 0.01, .millimetres: 0.001, .inches: 0.0254]
        let unit = units.min { abs(log(max(height, 1e-9) * sizes[$0]! / 1.7)) < abs(log(max(height, 1e-9) * sizes[$1]! / 1.7)) } ?? .metres
        let positions: BVHCoordinates.Positions = isRelative(found) ? .relative : .absolute
        if up != .y || unit != .metres || positions != .absolute { found = try read(up, unit, positions) }
        var scene = DocumentSnapshot.makeEmpty(), clip = found.clip
        if let start = firstRealFrame(found) {
            clip.startFrame = start
            notes.append("Frame 1 only shows a reference pose, so the motion starts at frame \(start).")
        }
        scene = try DocumentReducer.apply(command: .batch(commands: [.createSkeleton(skeleton: found.skeleton), .createClip(clip: clip)], label: ""), to: scene, selection: .init()).get().snapshot
        return MotionFile(name: name, scene: scene, skeletonID: found.skeleton.id, clips: [clip], notes: notes)
    }

    public func motion(_ clipID: ClipID? = nil, frames: ClosedRange<Int>? = nil, loops: Bool? = nil, cancelled: () -> Bool = { false }) throws -> SkeletonMotion {
        guard let clip = clipID.flatMap({ id in clips.first { $0.id == id } }) ?? clips.first else { throw ExchangeError.invalidInput("“\(name)” holds no motion.") }
        var motion = try SkeletonMotion(clip, of: skeletonID, in: scene, frames: frames, loops: loops, cancelled: cancelled)
        // A recorded person is of a person's size, whatever unit the file was written in.
        if let rig = scene.skeletons[skeletonID], BodyParts(rig).hasLegs {
            let tall = Self.stature(rig).height
            if tall > 0, !(1.2...2.3).contains(tall) { motion.lifeScale = 1.7 / tall }
        }
        return motion
    }

    /// Which axis goes from the feet to the head at rest, and how tall the figure is along it.
    private static func stature(_ rig: SkeletonResource) -> (up: BVHCoordinates.Up, height: Double) {
        let worlds = rig.restWorldMatrices(), all = rig.joints.compactMap { worlds[$0.id]?.transformPoint(.zero) }, parts = BodyParts(rig)
        guard var low = all.first else { return (.y, 0) }
        var high = low
        for p in all { low = simd_min(low, p); high = simd_max(high, p) }
        var way = high - low
        func place(_ part: BodyPart) -> SIMD3<Double>? { parts[part].flatMap { worlds[$0] }?.transformPoint(.zero) }
        if let top = place(.head) ?? place(.chest) ?? place(.hips), let foot = place(.leftFoot) { way = simd_abs(top - foot) }
        // The trunk can rest pointing anywhere, but legs hang down.
        if let thigh = place(.leftThigh), let foot = place(.leftFoot), simd_distance(thigh, foot) > 1e-9 { way = simd_abs(thigh - foot) }
        let isZ = way.z > way.y * 1.2
        var height = isZ ? high.z - low.z : high.y - low.y
        // Bone by bone from the head to the hips, and down one leg.
        if let head = parts[.head], let hips = parts[.hips], let thigh = place(.leftThigh), let shin = place(.leftShin), let foot = place(.leftFoot) {
            let above = Dictionary(rig.joints.map { ($0.id, $0.parentJointID) }, uniquingKeysWith: { a, _ in a })
            var at = head, trunk = 0.0
            while at != hips, let next = above[at] ?? nil, let a = worlds[at], let b = worlds[next] { trunk += simd_distance(a.transformPoint(.zero), b.transformPoint(.zero)); at = next }
            if at == hips { height = max(height, trunk + simd_distance(thigh, shin) + simd_distance(shin, foot)) }
        }
        return (isZ ? .z : .y, height)
    }

    /// Files whose joints all carry places write them either from the parent or as a difference from the skeleton.
    private static func isRelative(_ file: BVHImport) -> Bool {
        var near = 0, far = 0
        for joint in file.skeleton.joints where joint.parentJointID != nil && simd_length(joint.restLocalTransform.translation) > 1e-6 {
            guard case .vec3(let place)? = file.clip.tracks.first(where: { $0.target == .jointTranslation(file.skeleton.id, joint.id) })?.keyframes.first?.value else { continue }
            if simd_length(place) < simd_distance(place, joint.restLocalTransform.translation) * 0.5 { far += 1 } else { near += 1 }
        }
        return far > near
    }

    /// Many captures put a T pose into frame 1. Then the figure leaps into frame 2.
    private static func firstRealFrame(_ file: BVHImport) -> Int? {
        let turns = file.clip.tracks.compactMap { track -> [Quatd]? in
            guard case .jointRotation = track.target, track.keyframes.count > 4 else { return nil }
            return track.keyframes.prefix(5).compactMap { if case .quat(let q) = $0.value { q } else { nil } }
        }
        return leapsAway(turns) ? file.clip.startFrame + 1 : nil
    }

    /// The first five turns of each bone: whether the first pose has nothing to do with the others.
    private static func leapsAway(_ turns: [[Quatd]]) -> Bool {
        func leaps(_ bone: [Quatd]) -> Bool {
            let steps = zip(bone, bone.dropFirst()).map { $0.angularDistanceRadians(to: $1) }
            return steps[0] > 0.35 && steps[0] > 5 * (steps.dropFirst().max() ?? 0)
        }
        // Arms that hang down leave a T pose together.
        return turns.count(where: leaps) >= 2
    }
}
