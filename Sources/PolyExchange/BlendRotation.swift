import Foundation
import PolyCore
import simd

extension BlendRecord {
    /// Reconstruct local orientation, keeping the Blender winding. Testing
    /// the endpoints alone would incorrectly turn a full turn into no motion.
    func rotations(lanes:[BlendCurve], fps:Int, optical:Bool, budget:inout Int) throws -> [Keyframe] {
        let order = try short("rotmode")
        return try Self.rotations(lanes:lanes,fps:fps,rest:order == 0 ? nil : rotationValues(order),
                                  order:order,budget:&budget) { q in
            optical ? Quatd(axis:[1,0,0],angleRadians: -.pi/2)*q : Quatd(x:q.x,y:q.z,z:-q.y,w:q.w)
        }
    }

    func rotationValues(_ order: Int) throws -> SIMD4<Double> {
        if order == -1 {
            let axis = try vector("rotAxis")
            return try SIMD4(float("rotAngle"),axis.x,axis.y,axis.z)
        }
        return try SIMD4(vector("rot"),0)
    }

    static func angularRotation(order:Int, values v:SIMD4<Double>) throws -> Quatd {
        guard let q = rotation(mode:order,quaternion:.zero,euler:[v.x,v.y,v.z],
                               axis:[v.y,v.z,v.w],angle:v.x) else {
            throw ExchangeError.invalidInput("Invalid object or joint orientation.")
        }
        return q
    }

    /// Rest values supply unkeyed Euler components or a fixed rotation axis.
    /// Quaternion lanes instead supply all four components together.
    static func rotations(lanes:[BlendCurve], fps:Int, rest angles:SIMD4<Double>?, order:Int = 1, budget:inout Int,
                          convert:(Quatd) -> Quatd) throws -> [Keyframe] {
        let angular = angles != nil
        if order == -1 {
            try BlendLimits.check(lanes.allSatisfy { $0.axis == 0 || $0.isConstant },
                                  "Bake animated changes of the rotation axis to quaternion keys.")
        }
        let reference = lanes[0].keys.map(\.frame)
        let aligned = lanes.dropFirst().allSatisfy { $0.keys.map(\.frame) == reference }
        try BlendLimits.check(aligned || (angular && (1...6).contains(order)),
                              "Align quaternion and axis-angle component key times before conversion.")
        // Preserve the original weighted curves. Splitting an Euler lane at
        // another lane's key by linear interpolation changes the whole arc.
        let times = aligned ? reference : Set(lanes.flatMap { $0.keys.map(\.frame) }).sorted()
        try BlendLimits.check(times.count <= budget, "Rotation key budget exceeded.")
        var segments = Array(repeating: 0, count: lanes.count)
        let rest = angles ?? .zero
        if !angular {
            try BlendLimits.check(lanes.count == 4,"Key all four quaternion components.")
        }
        var result = [Keyframe]()
        func quaternion(_ raw:SIMD4<Double>) throws -> Quatd {
            let q: Quatd
            if angular {
                q = try angularRotation(order:order, values:raw)
            } else {
                guard simd_length_squared(raw) >= 0.01,
                      let v = Quatd(x:raw.y,y:raw.z,z:raw.w,w:raw.x).normalized() else {
                    throw ExchangeError.invalidInput("Quaternion interpolation approaches zero.")
                }
                q = v
            }
            return convert(q)
        }
        func append(_ frame:Double,_ q:Quatd,_ mode:InterpolationMode) throws {
            let tick = TimeClock.secondsToTicks(frame/Double(fps))
            try BlendLimits.check(budget > 0 && tick > (result.last?.tick ?? Int64.min),
                                  "Rotation resampling exceeds 100,000 keys or the native clock precision.")
            budget -= 1
            result.append(.init(tick:tick,value:.quat(q),interpolation:mode))
        }
        for (i,frame) in times.enumerated() {
            var a = rest, b = rest
            var step = aligned && lanes[0].keys[i].mode == .step
            var excursion = 0.0
            for (index, lane) in lanes.enumerated() {
                if !aligned {
                    while segments[index] + 1 < lane.keys.count && lane.keys[segments[index] + 1].frame <= frame {
                        segments[index] += 1
                    }
                    let j = segments[index], key = lane.keys[j]
                    a[lane.axis] = lane.value(at: frame)
                    guard i+1 < times.count else { continue }
                    b[lane.axis] = lane.value(at: times[i+1])
                    guard frame >= key.frame && j+1 < lane.keys.count else { continue }
                    let next = lane.keys[j+1]
                    switch key.mode {
                    case .step:
                        if times[i+1] == next.frame && key.value != next.value { step = true }
                    case .cubicHermite:
                        excursion += abs(key.value-key.right.y)+abs(key.right.y-next.left.y)+abs(next.left.y-next.value)
                    case .linear:
                        excursion += abs(b[lane.axis] - a[lane.axis])
                    }
                    continue
                }
                let k = lane.keys[i]
                a[lane.axis] = k.value
                guard i+1 < times.count else { continue }
                let next = lane.keys[i+1]
                b[lane.axis] = next.value
                try BlendLimits.check((k.mode == .step) == step,"Use consistent rotation step intervals.")
                if k.mode == .cubicHermite {
                    try BlendLimits.check(angular,"Use linear or constant quaternion components.")
                    excursion += abs(k.value-k.right.y)+abs(k.right.y-next.left.y)+abs(next.left.y-next.value)
                } else { excursion += abs(k.value-next.value) }
            }
            // Validate the original keys. A point inside a linear quaternion
            // segment is normalized only at evaluation, never before mixing.
            func original(_ value:SIMD4<Double>, _ index:Int) throws -> SIMD4<Double> {
                guard index == times.count-1, lanes.contains(where: { $0.clippedEndpoint != nil }) else { return value }
                var end = value
                for lane in lanes {
                    guard let component = lane.clippedEndpoint else {
                        throw ExchangeError.invalidInput("Align partial quaternion segments.")
                    }
                    end[lane.axis] = component
                }
                return end
            }
            if !angular {
                let key = try original(a,i)
                try BlendLimits.check(abs(simd_length(key)-1) < 1e-4,"Normalize all quaternion key values.")
            }
            try BlendLimits.check(aligned || !step || excursion == 0,
                                  "Bake simultaneous rotation jumps and smooth motion before conversion.")
            let start = try quaternion(a)
            let mode: InterpolationMode = step ? .step : .linear
            if i+1 == times.count || step {
                try append(frame,start,mode)
                continue
            }
            let finish = try quaternion(b)
            if !angular {
                let endpoint = try original(b,i+1)
                try BlendLimits.check(abs(simd_length(endpoint)-1) < 1e-4 && simd_dot(a,endpoint) >= -1e-5,
                    "Normalize quaternion keys and keep consecutive keys in the same hemisphere.")
            } else {
                try BlendLimits.check(excursion <= 32 * Double.pi,"Too many turns in a single segment.")
            }
            let span = times[i+1]-frame
            func evaluate(_ t:Double) throws -> Quatd {
                var v = a
                for lane in lanes {
                    v[lane.axis] = aligned ? lane.sample(segment:i,t:t) : lane.value(at:frame+span*t)
                }
                return try quaternion(v)
            }
            // Also test the quarter points: a symmetric ease has zero
            // midpoint deviation. Subdivide large angular sweeps before
            // comparing normalized orientations to avoid angular aliasing.
            func split(_ lo:Double,_ p:Quatd,_ hi:Double,_ q:Quatd,_ depth:Int) throws {
                let mid = (lo+hi)/2
                let m = try evaluate(mid)
                var divide = angular && (hi-lo)*excursion > Double.pi/3
                if !divide {
                    for u in [0.25,0.5,0.75] {
                        let actual = try u == 0.5 ? m : evaluate(lo+(hi-lo)*u)
                        if actual.angularDistanceRadians(to:Quatd.slerp(p,q,t:u)) > 0.000002 {
                            divide = true
                            break
                        }
                    }
                }
                if divide {
                    try BlendLimits.check(depth < 18,"Rotation interpolation exceeds subdivision precision.")
                    try split(lo,p,mid,m,depth+1)
                    try split(mid,m,hi,q,depth+1)
                } else {
                    try append(frame+span*lo,p,.linear)
                }
            }
            try split(0,start,1,finish,0)
        }
        return result
    }
}

extension BlendCurve {
    fileprivate func sample(segment i:Int,t:Double) -> Double {
        let a = keys[i], b = keys[i+1]
        guard a.mode == .cubicHermite else { return a.value+(b.value-a.value)*t }
        func bezier(_ p:Double,_ q:Double,_ r:Double,_ s:Double,_ u:Double) -> Double {
            let v = 1-u
            return v*v*v*p + 3*u*v*v*q + 3*u*u*v*r + u*u*u*s
        }
        let x = a.frame+(b.frame-a.frame)*t
        var lo = 0.0, hi = 1.0
        for _ in 0..<36 {
            let mid = (lo+hi)/2
            if bezier(a.frame,a.right.x,b.left.x,b.frame,mid) < x { lo = mid } else { hi = mid }
        }
        return bezier(a.value,a.right.y,b.left.y,b.value,(lo+hi)/2)
    }

    /// The value at any frame, with constant extrapolation.
    func value(at frame: Double) -> Double {
        guard let first = keys.first, let last = keys.last else { return 0 }
        if frame <= first.frame { return first.value }
        if frame >= last.frame { return last.value }
        var lo = 0, hi = keys.count-1
        while hi-lo > 1 {
            let mid = (lo+hi)/2
            if keys[mid].frame <= frame { lo = mid } else { hi = mid }
        }
        if keys[lo].frame == frame || keys[lo].mode == .step { return keys[lo].value }
        return sample(segment:lo,t:(frame-keys[lo].frame)/(keys[hi].frame-keys[lo].frame))
    }
}
