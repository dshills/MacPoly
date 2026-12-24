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
        let result = try ExchangeRegistry.read(format, from: url, authorizedRoot: authorizedRoot), scene = result.snapshot
        let moving = scene.skeletons.values.map { ($0, MotionCheck.clips(of: $0, in: scene)) }.filter { !$0.1.isEmpty }
            .max { ($0.1.count, $0.0.joints.count, $1.0.id.uuidString) < ($1.1.count, $1.0.joints.count, $0.0.id.uuidString) }
        guard let (rig, clips) = moving else { throw ExchangeError.invalidInput("“\(url.lastPathComponent)” holds no armature that moves.") }
        return MotionFile(name: title, scene: scene, skeletonID: rig.id, clips: clips, notes: result.report.warnings.map(\.message))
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
        if let top = parts[.head] ?? parts[.chest] ?? parts[.hips], let foot = parts[.leftFoot], let a = worlds[top], let b = worlds[foot] {
            way = simd_abs(a.transformPoint(.zero) - b.transformPoint(.zero))
        }
        return way.z > way.y * 1.2 ? (.z, high.z - low.z) : (.y, high.y - low.y)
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
        func leap(_ i: Int) -> Double { turns.map { $0[i].angularDistanceRadians(to: $0[i + 1]) }.max() ?? 0 }
        guard !turns.isEmpty else { return nil }
        return leap(0) > 0.35 && leap(0) > 5 * max(leap(1), leap(2), leap(3)) ? file.clip.startFrame + 1 : nil
    }
}
