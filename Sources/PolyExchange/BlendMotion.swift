import simd
import Foundation
import PolyCore

struct BlendCurve {
    struct Key {
        let frame: Double
        let value: Double
        var mode: InterpolationMode
        var left: SIMD2<Double>
        var right: SIMD2<Double>

        init(_ frame: Double, _ value: Double, _ mode: InterpolationMode) {
            self.frame = frame
            self.value = value
            self.mode = mode
            left = [frame-1,value]
            right = [frame+1,value]
        }
    }

    let path: String
    let axis: Int
    var keys: [Key]

    func validate() throws {
        try BlendLimits.check((1...100_000).contains(keys.count),"Invalid Blender key count.")
        for (i,key) in keys.enumerated() {
            try BlendLimits.check(abs(key.frame) <= 1_048_574 && abs(key.value) <= 1e7 &&
                abs(key.left).max() <= 1e7 && abs(key.right).max() <= 1e7,"Invalid or extreme Blender key.")
            if path == "scale" {
                try BlendLimits.check(key.value > 1e-5,"Use positive animated scale.")
            }
            guard i > 0 else { continue }
            let prev = keys[i-1]
            let distance = Float(key.frame) - Float(prev.frame)
            let error = max(abs(Double(Float(key.frame))-key.frame),abs(Double(Float(prev.frame))-prev.frame))
            try BlendLimits.check(distance >= 0.001 && error <= Double(distance)*0.0001,
                "Key times collide or lose precision in Blender. Increase key spacing or move the clip closer to zero.")
            if prev.mode == .cubicHermite {
                try BlendLimits.check(Float(prev.frame) < Float(prev.right.x) && prev.right.x <= key.frame &&
                                      key.left.x >= prev.frame && Float(key.left.x) < Float(key.frame),
                    "Use Bézier handles within the adjacent key interval.")
                if path == "scale" {
                    try BlendLimits.check(min(key.left.y,prev.right.y) > 1e-5,"Use positive animated scale handles.")
                }
            }
        }
    }
}

struct BlendMotion {
    let clip: AnimationClip
    private(set) var channels = [ObjectID:[BlendCurve]]()
    private var total = 0
    private var curves = 0
    var notes: [String] {
        ["\(channels.count) editable object actions, \(curves) F-curves and \(total) keys. " +
         "Frames \(clip.startFrame)–\(clip.endFrame) at \(clip.fps) fps. Linear quaternion arcs split at two degrees."]
    }

    init(_ doc: DocumentSnapshot) throws {
        guard doc.clips.count == 1, let c = doc.clips.values.first, doc.clips[c.id] != nil,
              (0...1_048_574).contains(c.startFrame), (c.startFrame...1_048_574).contains(c.endFrame),
              (1...120).contains(c.fps), c.action == nil, c.terminalKeyFrame == nil,
              c.tracks.count <= 4096 else {
            throw ExchangeError.unsupportedFeature("Use one unlayered integer-rate transform clip, frames 0–1048574, without terminal keys.")
        }
        clip = c
        for track in c.tracks {
            guard let object = doc.objects[track.target.objectID], track.extrapolation == .constant,
                  (1...100_000).contains(track.keyframes.count), track.target.isTransformChannel else {
                throw ExchangeError.unsupportedFeature("Use populated object transform tracks with constant extrapolation.")
            }
            switch track.target {
            case .objectRotation:
                try rotations(track.keyframes,object:object)
            case .objectScale,.objectTranslation:
                let scale = track.target == .objectScale(object.id)
                for i in 0..<3 {
                    try scalar(track.keyframes,object:object,scale:scale,component:i,vector:true)
                }
            default: throw ExchangeError.unsupportedFeature("Unsupported animation track.")
            }
        }
        if let properties = doc.propertyAnimation {
            try BlendLimits.check(properties.custom.isEmpty && properties.drivers.isEmpty,
                                  "Bake drivers and remove custom properties before saving.")
            try properties.validate(in:doc)
            for curve in properties.curves {
                let target = curve.target.channel
                let scale = [AnimatedChannel.scaleX,.scaleY,.scaleZ].contains(target)
                guard scale || [.locationX,.locationY,.locationZ].contains(target),
                      let object = doc.objects[ObjectID(rawValue:curve.target.owner)],
                      curve.extrapolation == .constant, curve.channel?.modifiers.isEmpty != false else {
                    throw ExchangeError.unsupportedFeature("Only location and scale property curves without modifiers can be saved.")
                }
                try scalar(curve.keys,object:object,scale:scale,component:target.component,vector:false,
                           handles:curve.channel?.handles ?? [])
            }
        }
        try BlendLimits.check(total > 0,"Remove empty animation clips.")
        for id in channels.keys {
            try BlendLimits.check((doc.objects[id]?.transform.scale.min() ?? 0) > 1e-5,
                                  "Use positive base scale on animated objects.")
        }
    }

    private mutating func append(_ curve: BlendCurve, _ id: ObjectID) throws {
        total += curve.keys.count
        curves += 1
        try BlendLimits.check(total <= 200_000 && curves <= 4096 &&
            channels[id]?.contains(where:{ $0.path == curve.path && $0.axis == curve.axis }) != true,
            "Keep distinct animation channels within 4,096 curves and 200,000 exported keys.")
        try curve.validate()
        channels[id,default:[]].append(curve)
    }

    private func frame(_ key: Keyframe) -> Double {
        TimeClock.ticksToFrame(key.tick,fps:clip.fps)
    }

    private mutating func scalar(_ keys:[Keyframe], object:SceneObject, scale:Bool, component:Int,
                                 vector:Bool, handles:[ActionHandle] = []) throws {
        let optical = object.kind.cameraData != nil || object.kind.lightData != nil
        let axis = scale && optical ? component : [0,2,1][component]
        let sign = !scale && axis == 1 ? -1.0 : 1.0
        var curve = BlendCurve(path:scale ? "scale" : "location",axis:axis,keys:[])
        var weights = [KeyID:ActionHandle]()
        for h in handles { weights[h.keyID] = h }
        for (i,k) in keys.enumerated() {
            let v:Double
            switch k.value {
            case .scalar(let s) where !vector: v = s
            case .vec3(let p) where vector: v = p[component]
            default: throw ExchangeError.invalidInput("Incorrect transform key type.")
            }
            let index = vector ? component : 0
            func slope(_ a:[Double]?) throws -> Double {
                guard let a else { return 0 }
                try BlendLimits.check(a.count == (vector ? 3 : 1),"Invalid tangent size.")
                return sign*a[index]/Double(clip.fps)
            }
            var key = BlendCurve.Key(frame(k),v*sign,k.interpolation)
            let incoming = i == 0 ? 1 : (key.frame-frame(keys[i-1]))*(weights[k.id]?.incoming ?? 1/3)
            let outgoing = i+1 == keys.count ? 1 : (frame(keys[i+1])-key.frame)*(weights[k.id]?.outgoing ?? 1/3)
            key.left = try [key.frame-incoming,key.value-slope(k.inTangent)*incoming]
            key.right = try [key.frame+outgoing,key.value+slope(k.outTangent)*outgoing]
            curve.keys.append(key)
        }
        try append(curve,object.id)
    }

    private mutating func rotations(_ keys:[Keyframe],object:SceneObject) throws {
        let optical = object.kind.cameraData != nil || object.kind.lightData != nil
        var lanes = (0..<4).map { BlendCurve(path:"rotation_quaternion",axis:$0,keys:[]) }
        var previous: Quatd?
        for (i,key) in keys.enumerated() {
            guard case .quat(let raw) = key.value, var q = raw.normalized(), key.interpolation != .cubicHermite else {
                throw ExchangeError.unsupportedFeature("Quaternion keys must be valid and use linear or constant interpolation.")
            }
            if let previous { q = q.ensuredSignContinuity(relativeTo:previous) }
            let end = frame(key), start = i == 0 ? end : frame(keys[i-1])
            let a = previous ?? q
            // Blender normalizes component interpolation. Bound deviation
            // from SLERP by subdividing each shortest arc, never step jumps.
            let linear = i > 0 && keys[i-1].interpolation == .linear
            let count = linear ? max(1,Int(ceil(a.angularDistanceDegrees(to:q)/2))) : 1
            try BlendLimits.check(total+4*(lanes[0].keys.count+count) <= 200_000,"Too many Blender quaternion keys.")
            for j in 1...count {
                let u = Double(j)/Double(count)
                let b = j == count ? q : Quatd.slerp(a,q,t:u)
                let r = optical ? Quatd(axis:[1,0,0],angleRadians:.pi/2)*b : Quatd(x:b.x,y:-b.z,z:b.y,w:b.w)
                let values = [r.w,r.x,r.y,r.z]
                for k in 0..<4 {
                    lanes[k].keys.append(.init(start+(end-start)*u,values[k],j == count ? key.interpolation : .linear))
                }
            }
            previous = q
        }
        for lane in lanes { try append(lane,object.id) }
    }

    func verify(reopened doc:DocumentSnapshot) throws {
        guard doc.clips.count == 1, let restored = doc.clips.values.first, restored.fps == clip.fps,
              restored.startFrame == clip.startFrame, restored.endFrame == clip.endFrame,
              restored.tracks.count*4 + (doc.propertyAnimation?.curves.count ?? 0) == curves else {
            throw ExchangeError.invalidInput("Transform animation did not survive internal verification.")
        }
    }
}
