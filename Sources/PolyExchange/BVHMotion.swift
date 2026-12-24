import Foundation
import PolyCore
import PolyEvaluation
import simd

/// BVH has no standard axis or unit metadata. Require both at each boundary.
public struct BVHCoordinates: Sendable, Equatable {
    public enum Up: String, Sendable, CaseIterable { case y = "Y up", z = "Z up" }
    public enum Unit: String, Sendable, CaseIterable {
        case metres = "Metres", centimetres = "Centimetres", millimetres = "Millimetres", inches = "Inches"
        var metres: Double {
            switch self {
            case .metres: 1
            case .centimetres: 0.01
            case .millimetres: 0.001
            case .inches: 0.0254
            }
        }
    }
    public enum Positions: String, Sendable, CaseIterable {
        case absolute = "Absolute local (Blender)"
        case relative = "Relative to OFFSET"
    }
    public let positions: Positions
    public let up: Up
    public let unit: Unit
    public init(up: Up, unit: Unit, positions: Positions = .absolute) {
        self.up = up
        self.unit = unit
        self.positions = positions
    }

    // Right handed. Keep +X fixed, and map +Z up (file) to +Y up (native).
    var basis: Quatd { up == .y ? .identity : Quatd(axis: SIMD3(1,0,0), angleDegrees: -90) }
    func inbound(_ p: SIMD3<Double>) -> SIMD3<Double> { basis.rotate(p) * unit.metres }
    func outbound(_ p: SIMD3<Double>) -> SIMD3<Double> { basis.inverse.rotate(p) / unit.metres }
}

public struct BVHImport: Sendable {
    public let skeleton: SkeletonResource
    public let clip: AnimationClip
    public let notes: [String]

    /// One undo step. Existing rigs, bindings and clips are not replaced.
    public func command(in snapshot: DocumentSnapshot) -> DocumentCommand {
        var render = snapshot.renderSettings
        render.activeClipID = clip.id
        return .batch(commands: [.createSkeleton(skeleton: skeleton), .createClip(clip: clip),
                                 .updateRenderSettings(render)], label: "Import Motion Capture")
    }
}

public struct BVHExport: Sendable {
    public let data: Data
    public let sampleCount: Int
    public let notes: [String]

    public func write(to destination: URL, overwrite: Bool = false) throws {
        try ExchangeFiles(destination).publish(data, overwrite: overwrite)
    }
}

public enum BVHMotion {
    fileprivate static let byteLimit = 32 << 20
    fileprivate static let maxJoints = 256
    fileprivate static let maxFrames = 100_000
    fileprivate static let maxSamples = 500_000 // total joint/frame pairs
    fileprivate static let maxDepth = 128

    public static func read(_ source: URL, coordinates: BVHCoordinates) throws -> BVHImport {
        try decode(ExchangeFiles.read(source,limit: byteLimit), name: source.deletingPathExtension().lastPathComponent,
                   coordinates: coordinates)
    }

    public static func decode(_ data: Data, name: String, coordinates: BVHCoordinates) throws -> BVHImport {
        guard !data.isEmpty, data.count <= byteLimit else { throw invalid("Expected 1 byte to 32 MiB of text.") }
        return try BVHReader(data, coordinates: coordinates).read(name)
    }

    public static func encode(_ snapshot: DocumentSnapshot, skeletonID: SkeletonID, clipID: ClipID,
                              coordinates: BVHCoordinates) throws -> BVHExport {
        try BVHWriter(snapshot, skeletonID, clipID, coordinates).encode()
    }
}

private typealias V = SIMD3<Double>

private func invalid(_ reason: String) -> ExchangeError { .invalidInput("BVH · " + reason) }

private func tokenName(_ name: String) -> Bool {
    !name.isEmpty && name.utf8.count <= 63 && !name.contains(where: { $0.isWhitespace || $0 == "{" || $0 == "}" })
        && !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
}

private func alignY(_ direction: V) -> Quatd {
    guard simd_length(direction) > 1e-12 else { return .identity }
    let q = simd_quatd(from: V(0,1,0), to: simd_normalize(direction))
    return Quatd(x:q.imag.x,y:q.imag.y,z:q.imag.z,w:q.real)
}

private final class BVHReader {
    private struct Channel {
        let axis: Int
        let translation: Bool
    }
    private struct Node {
        let name: String
        let parent: Int?
        let offset: V
        let channels: [Channel]
        var end: V?
    }
    private let bytes: [UInt8]
    private let coordinates: BVHCoordinates
    private var cursor = 0
    private var line = 1
    private var nodes: [Node] = []
    private var names = Set<String>()
    private var notes = ["BVH motion samples start at frame 1. Rotation keys use shortest-arc quaternion interpolation between samples."]

    init(_ data: Data, coordinates: BVHCoordinates) {
        bytes = Array(data)
        self.coordinates = coordinates
        if bytes.starts(with: [239,187,191]) { cursor = 3 }
    }

    private func failure(_ reason: String) -> ExchangeError { invalid("Line \(line). \(reason)") }

    private func skipSpaces() {
        while cursor < bytes.count {
            switch bytes[cursor] {
            case 9,32: break
            case 13:
                line += 1
                if cursor + 1 < bytes.count && bytes[cursor+1] == 10 { cursor += 1 }
            case 10: line += 1
            default: return
            }
            cursor += 1
        }
    }

    private func token() throws -> String {
        skipSpaces()
        guard cursor < bytes.count else { throw failure("Unexpected end of file.") }
        let start = cursor
        if bytes[cursor] == 123 || bytes[cursor] == 125 {
            cursor += 1
        } else {
            while cursor < bytes.count && bytes[cursor] > 32 && bytes[cursor] != 123 && bytes[cursor] != 125 {
                cursor += 1
                if cursor - start > 256 { throw failure("Token is too long.") }
            }
        }
        guard cursor > start, let word = String(bytes: bytes[start..<cursor], encoding: .utf8) else {
            throw failure("Expected UTF-8 text.")
        }
        return word
    }

    private func expect(_ word: String) throws {
        guard try token() == word else { throw failure("Expected \(word).") }
    }

    private func number(_ limit: Double = 1e9) throws -> Double {
        let word = try token()
        guard word.utf8.allSatisfy({ (48...57).contains($0) || [43,45,46,69,101].contains($0) }),
              let v = Double(word), v.isFinite, abs(v) <= limit else { throw failure("Invalid numeric field.") }
        return v
    }

    private func offset() throws -> V {
        try expect("OFFSET")
        return try coordinates.inbound(V(number(),number(),number()))
    }

    private func node(parent: Int?, depth: Int) throws {
        guard nodes.count < BVHMotion.maxJoints && depth <= BVHMotion.maxDepth else {
            throw failure("Hierarchy exceeds 256 joints or 128 levels.")
        }
        let name = try token()
        guard tokenName(name), names.insert(name).inserted else {
            throw failure("Each joint needs a unique single-token name of at most 63 UTF-8 bytes.")
        }
        try expect("{")
        let translation = try offset()
        try expect("CHANNELS")
        guard let count = try Int(token()), count == 3 || count == 6 else {
            throw failure("Use three rotation channels with optional leading XYZ position channels.")
        }
        var channels = [Channel]()
        var seen = Set<String>()
        for i in 0..<count {
            let word = try token()
            let position = i < count-3
            guard let axis = ["X","Y","Z"].firstIndex(of: String(word.prefix(1))),
                  word.dropFirst() == (position ? "position" : "rotation"), seen.insert(word).inserted else {
                throw failure("Invalid, duplicate or interleaved channel '\(word)' on '\(name)'.")
            }
            channels.append(.init(axis:axis,translation:position))
        }
        let index = nodes.count
        nodes.append(Node(name:name,parent:parent,offset:translation,channels:channels))
        while true {
            switch try token() {
            case "JOINT":
                guard nodes[index].end == nil else { throw failure("End Site must be terminal.") }
                try node(parent:index,depth:depth+1)
            case "End":
                guard nodes.count == index+1 && nodes[index].end == nil else { throw failure("Ambiguous End Site.") }
                try expect("Site")
                try expect("{")
                let tip = try offset()
                nodes[index].end = tip
                try expect("}")
            case "}":
                guard nodes.count > index+1 || nodes[index].end != nil else { throw failure("Missing leaf End Site.") }
                return
            default: throw failure("Expected JOINT, End Site or a closing brace.")
            }
        }
    }

    // Preserve declared decimal periods when possible, e.g. 0.033333 is
    // 1,000,000/33,333 fps. Report any rounding forced by the native clock.
    private func rate(_ period: Double) throws -> RationalRate {
        guard period >= 1.0/120-5e-7 && period <= 1 else { throw failure("Supported rate is 1–120 fps.") }
        let value = min(120,1/period)
        var best = (n:1,d:1,error:Double.infinity)
        for d in 1...Int(1_000_000/value) {
            let n = Int((Double(d)*value).rounded())
            let error = abs(Double(d)/Double(n)-period)
            if error < best.error { best = (n,d,error) }
            if error < 1e-12 || value == 120 && d == 1 { break }
        }
        guard best.error <= 5e-7 else { throw failure("Unsupported frame time.") }
        if best.error > 1e-12 {
            notes.append("Frame period \(period) s is approximated at \(best.n)/\(best.d) fps.")
        }
        return try RationalRate(best.n,best.d)
    }

    func read(_ name: String) throws -> BVHImport {
        try expect("HIERARCHY")
        try expect("ROOT")
        try node(parent:nil,depth:1)
        try expect("MOTION")
        try expect("Frames:")
        guard let frames = try Int(token()), (1...BVHMotion.maxFrames).contains(frames),
              frames * nodes.count <= BVHMotion.maxSamples else {
            throw failure("Expected 1–100,000 frames and at most 500,000 joint samples.")
        }
        try expect("Frame")
        try expect("Time:")
        let clock = try rate(number())
        var joints = [JointNode]()
        var axes = [Quatd]()
        for (i,node) in nodes.enumerated() {
            // Native bones point along local +Y. Rotate each rest basis to the
            // first child or End Site, then compensate in every sampled channel.
            let tip = node.end ?? nodes.first(where: { $0.parent == i })?.offset ?? .zero
            let axis = alignY(tip)
            let parent = node.parent.map { axes[$0] } ?? .identity
            let rest = Transform(translation:parent.inverse.rotate(node.offset),rotation:parent.inverse * axis)
            if node.end != nil && simd_length(tip) < 0.01-1e-10 {
                notes.append("End Site on \(node.name) is shorter than the 1 cm native display minimum. Its length becomes 1 cm.")
            }
            joints.append(JointNode(name:node.name,parentJointID:node.parent.map { joints[$0].id },
                                    restLocalTransform:rest,boneLength:simd_length(tip)))
            axes.append(axis)
        }
        var skeleton = SkeletonResource(name:name,joints:joints)
        skeleton.recomputeInverseBindMatrices()
        try skeleton.validateRig()
        var rotations = [[Keyframe]](repeating:[],count:nodes.count)
        var positions = rotations
        var previous = [Quatd?](repeating:nil,count:nodes.count)
        let directions = [V(1,0,0),V(0,1,0),V(0,0,1)]
        let basis = coordinates.basis
        for frame in 1...frames {
            let tick = clock.ticks(at:Int64(frame))
            let last = line
            skipSpaces()
            guard line > last else { throw failure("Expected one complete sample row per frame.") }
            let row = line
            for (i,node) in nodes.enumerated() {
                var t = V.zero
                var q = Quatd.identity
                for channel in node.channels {
                    let value = try number()
                    guard line == row else { throw failure("Incomplete sample row for frame \(frame).") }
                    if channel.translation {
                        t[channel.axis] = value
                    } else {
                        q = q * Quatd(axis:directions[channel.axis],angleDegrees:value)
                    }
                }
                let parent = node.parent.map { axes[$0] } ?? .identity
                if node.channels.count == 6 {
                    let base = coordinates.positions == .absolute ? V.zero : node.offset
                    let p = parent.inverse.rotate(base + coordinates.inbound(t))
                    positions[i].append(Keyframe(tick:tick,value:.vec3(p),interpolation:.linear))
                }
                let orient = parent.inverse * basis * q * basis.inverse * axes[i]
                guard let normalized = orient.normalized() else { throw failure("Invalid rotation.") }
                let value = previous[i].map { normalized.ensuredSignContinuity(relativeTo:$0) } ?? normalized
                previous[i] = value
                rotations[i].append(Keyframe(tick:tick,value:.quat(value),interpolation:.linear))
            }
        }
        skipSpaces()
        guard cursor == bytes.count else { throw failure("Trailing fields or extra motion samples.") }
        var tracks = [AnimationTrack]()
        for i in joints.indices {
            let id = joints[i].id
            if !positions[i].isEmpty {
                tracks.append(AnimationTrack(target:.jointTranslation(skeleton.id,id),keyframes:positions[i]))
            }
            tracks.append(AnimationTrack(target:.jointRotation(skeleton.id,id),keyframes:rotations[i]))
        }
        let nominal = Int(clock.value.rounded())
        let clip = AnimationClip(name:name,fps:nominal,startFrame:1,endFrame:frames,tracks:tracks,
                                 action:clock.denominator == 1 ? nil : ActionSettings(frameRate:clock))
        return BVHImport(skeleton:skeleton,clip:clip,notes:notes)
    }
}

private struct BVHWriter {
    let skeleton: SkeletonResource
    let clip: AnimationClip
    let coordinates: BVHCoordinates
    let last: Int
    let positionJoints: Set<JointID>

    init(_ snapshot: DocumentSnapshot, _ id: SkeletonID, _ clipID: ClipID, _ coordinates: BVHCoordinates) throws {
        guard let rig = snapshot.skeletons[id], let clip = snapshot.clips[clipID] else {
            throw invalid("Select an armature and an animation clip.")
        }
        guard (1...BVHMotion.maxJoints).contains(rig.joints.count),
              rig.joints.filter({ $0.parentJointID == nil }).count == 1 else {
            throw invalid("Use one root and 1–256 joints.")
        }
        try rig.validateRig()
        guard rig.ikConstraints.isEmpty, !rig.relations.contains(where: \.isActive), rig.rigAuthoring?.constraints.isEmpty != false,
              snapshot.propertyAnimation?.drivers.isEmpty != false,
              snapshot.propertyAnimation?.curves.contains(where: { $0.clipID == clip.id }) != true,
              clip.action?.layers.isEmpty != false, clip.action?.markers.isEmpty != false,
              clip.action?.channels.isEmpty != false else {
            throw invalid("Bake constraints, drivers and layered animation into a clean joint-only clip without markers.")
        }
        guard rig.joints.allSatisfy({ tokenName($0.name) }), Set(rig.joints.map(\.name)).count == rig.joints.count else {
            throw invalid("Joint names must be unique UTF-8 tokens of at most 63 bytes. Rename joints containing spaces.")
        }
        guard rig.joints.allSatisfy({ $0.restLocalTransform.scale == V(repeating:1) }),
              rig.poseOverrides.values.allSatisfy({ $0.scale == V(repeating:1) }) else {
            throw invalid("Joint scale is not representable. Apply the scale before export.")
        }
        let last = clip.terminalKeyFrame ?? clip.endFrame
        guard (1...120).contains(clip.fps), (1...120).contains(clip.preciseFPS),
              clip.startFrame.magnitude <= 1_000_000_000, last.magnitude <= 1_000_000_000,
              clip.startFrame <= clip.endFrame, clip.endFrame <= last,
              last-clip.startFrame+1 <= BVHMotion.maxFrames,
              (last-clip.startFrame+1)*rig.joints.count <= BVHMotion.maxSamples else {
            throw invalid("Expected 1–120 fps, 1–100,000 frames and at most 500,000 joint samples.")
        }
        var targets = Set<TrackTarget>()
        let joints = Set(rig.joints.map(\.id))
        var positions = Set<JointID>()
        for joint in rig.joints {
            if joint.parentJointID == nil || (rig.poseOverrides[joint.id]?.translation ?? joint.restLocalTransform.translation)
                != joint.restLocalTransform.translation { positions.insert(joint.id) }
        }
        for track in clip.tracks {
            let jointID: JointID
            switch track.target {
            case .jointRotation(let owner,let joint) where owner == rig.id: jointID = joint
            case .jointTranslation(let owner,let joint) where owner == rig.id:
                jointID = joint
                positions.insert(joint)
            case .jointScale(let owner, _) where owner == rig.id:
                throw invalid("BVH stores no bone scale. Remove the scale keys from this clip before export.")
            default: throw invalid("The selected clip contains tracks outside the selected armature.")
            }
            guard joints.contains(jointID), targets.insert(track.target).inserted, !track.keyframes.isEmpty else {
                throw invalid("Missing joint, duplicate target or empty track.")
            }
            var previous = Int64.min
            for key in track.keyframes {
                guard key.tick > previous, key.tick >= clip.tick(atFrame:clip.startFrame),
                      key.tick <= clip.tick(atFrame:last), key.value.matches(target:track.target), key.value.isFinite,
                      clip.tick(atFrame:clip.nearestFrame(atTick:key.tick)) == key.tick else {
                    throw invalid("Key \(key.id.uuidString) is malformed, outside the clip or between frames. Resample explicitly.")
                }
                if case .quat(let q) = key.value, !q.isNormalized { throw invalid("A rotation key is not normalized.") }
                previous = key.tick
            }
        }
        guard !targets.isEmpty else { throw invalid("The selected clip has no joint keys.") }
        self.skeleton = rig
        self.clip = clip
        self.coordinates = coordinates
        self.last = last
        self.positionJoints = positions.subtracting(rig.rigAuthoring?.connectedJoints ?? [])
    }

    // BVH's intrinsic Z,Y,X channel order is Rz * Ry * Rx. Choose an
    // equivalent Euler branch close to the preceding sample at wraparound.
    private func angles(_ q: Quatd, previous: V?) throws -> V {
        let m = q.toMatrix3x3()
        let cy = hypot(m[0].x,m[0].y)
        let r = cy > 1e-10 ? V(atan2(m[1].z,m[2].z), atan2(-m[0].z,cy), atan2(m[0].y,m[0].x)) :
                            V(atan2(-m[2].y,m[1].y), atan2(-m[0].z,cy), 0)
        var degrees = r * (180.0 / .pi)
        if let previous {
            func unwrap(_ v: V) -> V { v + ((previous-v)/360.0).rounded(.toNearestOrEven)*360.0 }
            let a = unwrap(degrees), b = unwrap(V(degrees.x+180,180-degrees.y,degrees.z+180))
            degrees = simd_distance_squared(a,previous) < simd_distance_squared(b,previous) ? a : b
        }
        guard abs(Quatd.dot(Quatd.fromEulerXYZDegrees(degrees),q)) >= 1-1e-10 else {
            throw invalid("Could not preserve a joint rotation in Euler form.")
        }
        return degrees
    }

    func encode() throws -> BVHExport {
        var data = Data()
        func emit(_ line: String) throws {
            data.append(contentsOf: line.utf8)
            data.append(10)
            guard data.count <= BVHMotion.byteLimit else { throw invalid("Motion exceeds 32 MiB. Split the take.") }
        }
        func numbers(_ v: V) throws -> String {
            guard simd_reduce_max(simd_abs(v)) <= 1e9, v.x.isFinite, v.y.isFinite, v.z.isFinite else {
                throw invalid("Out-of-range or non-finite channel.")
            }
            return "\(v.x) \(v.y) \(v.z)"
        }
        let children = Dictionary(grouping:skeleton.joints, by:\.parentJointID)
        var order = [(joint: JointNode, parent: Quatd, rest: Quatd)]()
        func visit(_ joint: JointNode, parent: Quatd, depth: Int) throws {
            guard depth <= BVHMotion.maxDepth else { throw invalid("More than 128 joint levels.") }
            let t = joint.restLocalTransform
            guard let rest = (parent*t.rotation).normalized() else { throw invalid("Invalid joint orientation.") }
            order.append((joint,parent,rest))
            let tab = String(repeating:"  ",count:depth-1)
            try emit(tab + (depth == 1 ? "ROOT " : "JOINT ") + joint.name)
            try emit(tab + "{")
            try emit(tab + "  OFFSET " + numbers(coordinates.outbound(parent.rotate(t.translation))))
            let fields = positionJoints.contains(joint.id) ? "6 Xposition Yposition Zposition " : "3 "
            try emit(tab + "  CHANNELS " + fields + "Zrotation Yrotation Xrotation")
            if let next = children[joint.id] {
                for child in next { try visit(child,parent:rest,depth:depth+1) }
            } else {
                let tail = coordinates.outbound(rest.rotate(V(0,joint.boneLength,0)))
                try emit(tab + "  End Site")
                try emit(tab + "  {")
                try emit(tab + "    OFFSET " + numbers(tail))
                try emit(tab + "  }")
            }
            try emit(tab + "}")
        }
        try emit("HIERARCHY")
        guard let root = children[nil]?.first else { throw invalid("Missing root.") }
        try visit(root,parent:.identity,depth:1)
        let frames = last-clip.startFrame+1
        try emit("MOTION")
        try emit("Frames: \(frames)")
        try emit("Frame Time: \(1.0/clip.preciseFPS)")
        // No scene objects are sampled. The preflight rejects references outside
        // this skeleton and clip before any unrelated scene state can be omitted.
        var scope = DocumentSnapshot.makeEmpty()
        scope.skeletons[skeleton.id] = skeleton
        scope.clips[clip.id] = clip
        scope = scope.withoutCompanions()
        let basis = coordinates.basis
        var previous: [JointID:V] = [:]
        for f in clip.startFrame...last {
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:scope,clipID:clip.id,frame:f)
            if let problem = result.diagnostics.first { throw invalid("Frame \(f). \(problem.message)") }
            var row = [String]()
            for (joint,parent,rest) in order {
                let base = skeleton.poseOverrides[joint.id] ?? joint.restLocalTransform
                if positionJoints.contains(joint.id) {
                    let t = result.pose.jointTranslations[joint.id] ?? base.translation
                    let offset = coordinates.positions == .absolute ? V.zero : joint.restLocalTransform.translation
                    row.append(try numbers(coordinates.outbound(parent.rotate(t-offset))))
                }
                let local = result.pose.jointRotations[joint.id] ?? base.rotation
                let rotation = basis.inverse * parent * local * rest.inverse * basis
                guard let q = rotation.normalized() else { throw invalid("Frame \(f). Invalid orientation.") }
                let r = try angles(q,previous:previous[joint.id])
                previous[joint.id] = r
                row.append(try numbers(V(r.z,r.y,r.x)))
            }
            try emit(row.joined(separator:" "))
        }
        var notes = ["The selected take spans frames \(clip.startFrame)–\(last) inclusive at \(clip.preciseFPS) fps. BVH starts at sample one.",
                     "Only the hierarchy and sampled joint motion travel. Keep the native package for skin, pose libraries and curve interpolation.",
                     "\(coordinates.positions.rawValue) position channels and Z, Y, X rotations. Use matching reader settings."]
        if skeleton.rigAuthoring?.connectedJoints != nil {
            notes.append("Connected heads use fixed offsets. Connectivity and inactive head translations stay in the native armature.")
        }
        return BVHExport(data:data,sampleCount:frames,notes:notes)
    }
}
