import Foundation
import PolyCore
import simd

extension BlendRecord {
    /// Bone F-curves become absolute local joint tracks. Keys transfer when
    /// all components share their timing. Other curves are sampled per frame.
    func convertPose(_ bones: [String:[String:[BlendCurve]]], rig id: SkeletonID, clip: inout AnimationClip,
                     document: inout DocumentSnapshot, budget: inout Int) throws {
        guard var rig = document.skeletons[id] else { return }
        var channels = [String:BlendRecord]()
        for (_,item) in try archive.record(target("pose")).list("chanbase",expected:"bPoseChannel",limit:4096) {
            channels[try item.string("name")] = item
        }
        let pinned = Set(rig.rigAuthoring?.connectedJoints ?? []), fps = clip.fps
        for i in rig.joints.indices {
            try Task.checkCancellation()
            let joint = rig.joints[i]
            guard let curves = bones[joint.name], let item = channels[joint.name] else { continue }
            var basis = try item.poseBasis()
            let rest = joint.restLocalTransform, connected = pinned.contains(joint.id)
            for lane in curves["scale"] ?? [] {
                if let first = lane.keys.first?.value, lane.isConstant { basis.scale[lane.axis] = first }
            }
            if let lanes = curves["scale"] {
                rig.poseOverrides[joint.id] = joint.posed(basis,connected:connected)
                if !lanes.allSatisfy(\.isConstant) {
                    let keys = try BlendCurve.aligned(lanes,fps:fps,place:{ rest.scale*$0 },turn:{ rest.scale*$0 }) ??
                        BlendCurve.sampled(lanes,fps:fps,budget:&budget) { frame in
                            var v = basis.scale
                            for lane in lanes { v[lane.axis] = lane.value(at:frame) }
                            return .vec3(rest.scale*v)
                        }
                    clip.tracks.append(.init(target:.jointScale(id,joint.id),keyframes:keys))
                }
            }
            if let lanes = curves["location"], !connected {
                func place(_ v: SIMD3<Double>) -> SIMD3<Double> { rest.translation+rest.rotation.rotate(rest.scale*v) }
                let keys = try BlendCurve.aligned(lanes,fps:fps,place:place,turn:{ rest.rotation.rotate(rest.scale*$0) }) ??
                    BlendCurve.sampled(lanes,fps:fps,budget:&budget) { frame in
                        var v = basis.translation
                        for lane in lanes { v[lane.axis] = lane.value(at:frame) }
                        return .vec3(place(v))
                    }
                clip.tracks.append(.init(target:.jointTranslation(id,joint.id),keyframes:keys))
            }
            let mode = try item.short("rotmode")
            let property = mode == 0 ? "rotation_quaternion" : mode == -1 ? "rotation_axis_angle" : "rotation_euler"
            guard let lanes = curves[property] else { continue }
            let euler = try item.vector("eul")
            var spare = budget
            if (0...6).contains(mode), let keys = try? Self.rotations(lanes:lanes,fps:fps,
                    rest:mode == 0 ? nil : SIMD4(euler,0),order:mode,budget:&spare,convert:{ rest.rotation*$0 }) {
                budget = spare
                clip.tracks.append(.init(target:.jointRotation(id,joint.id),keyframes:keys))
                continue
            }
            let q = try item.field("quat",size:16)
            let quaternion = try SIMD4(archive.float(q),archive.float(q+4),archive.float(q+8),archive.float(q+12))
            let axis = try item.vector("rotAxis"), angle = try item.float("rotAngle")
            var previous: Quatd?
            let keys = try BlendCurve.sampled(lanes,fps:fps,budget:&budget) { frame in
                var v = mode == 0 ? quaternion : mode == -1 ? SIMD4(angle,axis.x,axis.y,axis.z) : SIMD4(euler,0)
                for lane in lanes { v[lane.axis] = lane.value(at:frame) }
                guard let turn = Self.rotation(mode:mode,quaternion:v,euler:[v.x,v.y,v.z],axis:[v.y,v.z,v.w],angle:v.x) else {
                    throw ExchangeError.invalidInput("Invalid rotation keys on bone \(joint.name).")
                }
                var next = rest.rotation*turn
                if let previous { next = next.ensuredSignContinuity(relativeTo:previous) }
                previous = next
                return .quat(next)
            }
            clip.tracks.append(.init(target:.jointRotation(id,joint.id),keyframes:keys))
        }
        document.skeletons[id] = rig
    }
}

extension BlendCurve {
    var isConstant: Bool {
        guard let first = keys.first?.value else { return true }
        return keys.allSatisfy { abs($0.value-first) < 1e-6 && ($0.mode != .cubicHermite ||
            abs($0.left.y-first) < 1e-6 && abs($0.right.y-first) < 1e-6) }
    }

    /// Vector keys, when three lanes share times, modes and default handles.
    fileprivate static func aligned(_ lanes: [BlendCurve], fps: Int, place: (SIMD3<Double>) -> SIMD3<Double>,
                                    turn: (SIMD3<Double>) -> SIMD3<Double>) throws -> [Keyframe]? {
        let sorted = lanes.sorted { $0.axis < $1.axis }
        guard sorted.map(\.axis) == [0,1,2], sorted.allSatisfy({
            $0.keys.map(\.frame) == sorted[0].keys.map(\.frame) && $0.keys.map(\.mode) == sorted[0].keys.map(\.mode)
        }) else { return nil }
        let count = sorted[0].keys.count
        guard count > 0 else { return nil }
        for lane in sorted {
            for i in 0..<count-1 where lane.keys[i].mode == .cubicHermite {
                let a = lane.keys[i], b = lane.keys[i+1], third = (b.frame-a.frame)/3
                guard abs(a.right.x-a.frame-third) < 1e-3*third, abs(b.frame-b.left.x-third) < 1e-3*third else { return nil }
            }
        }
        var result = [Keyframe]()
        for i in 0..<count {
            let k = sorted.map { $0.keys[i] }
            func slope(_ pick: (Key) -> SIMD2<Double>) -> [Double] {
                func rate(_ key: Key) -> Double {
                    let p = pick(key)
                    return abs(p.x-key.frame) < 1e-9 ? 0 : (p.y-key.value)/(p.x-key.frame)*Double(fps)
                }
                let s = turn(SIMD3(rate(k[0]),rate(k[1]),rate(k[2])))
                return [s.x,s.y,s.z]
            }
            let tick = TimeClock.secondsToTicks(k[0].frame/Double(fps))
            try BlendLimits.check(tick > (result.last?.tick ?? Int64.min),"Bone keys collide at the native clock precision.")
            result.append(.init(tick:tick,value:.vec3(place(SIMD3(k[0].value,k[1].value,k[2].value))),interpolation:k[0].mode,
                                inTangent:slope(\.left),outTangent:slope(\.right)))
        }
        return result
    }

    /// One key at every frame between the outer keys, and at each source key.
    fileprivate static func sampled(_ lanes: [BlendCurve], fps: Int, budget: inout Int,
                                    _ value: (Double) throws -> KeyframeValue) throws -> [Keyframe] {
        var times = Set(lanes.flatMap { $0.keys.map(\.frame) })
        guard let low = times.min(), let high = times.max() else { return [] }
        try BlendLimits.check(high-low <= 100_000 && Int(high-low)+times.count <= budget,"Bone resampling exceeds one million keys.")
        for frame in stride(from:low.rounded(.up),through:high,by:1) { times.insert(frame) }
        budget -= times.count
        // A span holds its value when every lane does.
        func holds(_ frame: Double) -> Bool {
            lanes.allSatisfy { lane in
                guard let k = lane.keys.last(where: { $0.frame <= frame }) else { return true }
                return k.mode == .step || k.frame == lane.keys.last?.frame
            }
        }
        var result = [Keyframe]()
        for frame in times.sorted() {
            let tick = TimeClock.secondsToTicks(frame/Double(fps))
            // The same instant twice has one value, so nothing is lost here.
            guard tick > (result.last?.tick ?? Int64.min) else { continue }
            result.append(try .init(tick:tick,value:value(frame),interpolation:holds(frame) ? .step : .linear))
        }
        return result
    }
}
