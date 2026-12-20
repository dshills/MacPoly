import Foundation
import PolyCore
import simd

extension BlendArchive {
    func convertMotion(scene:BlendRecord, users:[(ObjectID,BlendRecord)], document:inout DocumentSnapshot) throws {
        let render = try scene.nested("r"), fps = try render.short("frs_sec")
        let start = try render.int("sfra"), end = try render.int("efra")
        try BlendLimits.check((1...120).contains(fps) && render.float("frs_sec_base") == 1 &&
                              (0...1_048_574).contains(start) && end >= start && end <= 1_048_574,
                              "Use integral 1–120 fps and frames 0–1048574 for object motion.")
        var clip = AnimationClip(name:"Scene Motion",fps:fps,startFrame:start,endFrame:end)
        var properties = PropertyAnimation()
        var curvesLeft = 4096, keysLeft = 200_000, rotationBudget = 100_000
        for (id,object) in users {
            try Task.checkCancellation()
            let adt = try record(object.target("adt"))
            let block = try target(adt.pointer("action"),scope:-1)
            let action = try record(block)
            try BlendLimits.check(block.code == "AC" && action.layout.name == "bAction" && block.count == 1 &&
                adt.nested("nla_tracks").pointer("first") == 0 && adt.nested("drivers").pointer("first") == 0 &&
                adt.short("act_blendmode") == 0 && adt.float("act_influence") == 1 &&
                object.nested("constraints").pointer("first") == 0 && object.vector("size").min() > 1e-5,
                "Use unconstrained object actions with positive scale and no drivers or NLA.")
            if users.count == 1 {
                clip.name = String(try action.nested("id").string("name").dropFirst(2))
            }
            if try object.pointer("parent") != 0 {
                let base = try object.field("parentinv",size:64)
                for i in 0..<16 {
                    try BlendLimits.check(try float(base+4*i) == (i%5 == 0 ? 1 : 0),
                        "Apply the animated object's parent inverse before conversion.")
                }
            }
            let optical = try [10,11].contains(object.short("type"))
            let rotation = try object.short("rotmode") == 1 ? "rotation_euler" : "rotation_quaternion"
            let bag = try action.channelBag(handle:adt.int("slot_handle"))
            let channels = try bag.array("fcurve_array","FCurve",limit:min(10,curvesLeft))
            curvesLeft -= channels.count
            var lanes = [BlendCurve](), unique = Set<String>()
            for channel in channels {
                let curve = try channel.readCurve(keysLeft:&keysLeft)
                try BlendLimits.check(unique.insert(curve.path+String(curve.axis)).inserted,"Duplicate transform curve.")
                switch curve.path {
                case "location","scale":
                    let scale = curve.path == "scale"
                    let names:[AnimatedChannel] = scale
                        ? (optical ? [.scaleX,.scaleY,.scaleZ] : [.scaleX,.scaleZ,.scaleY])
                        : [.locationX,.locationZ,.locationY]
                    let path = AnimatedPath(id.rawValue,names[curve.axis])
                    properties.curves.append(curve.property(clip:clip,path:path,sign:!scale && curve.axis == 1 ? -1 : 1))
                case rotation: lanes.append(curve)
                default:
                    throw ExchangeError.unsupportedFeature("Bake unsupported object action channel \(curve.path) before conversion.")
                }
            }
            if !lanes.isEmpty {
                let keys = try object.rotations(lanes:lanes,fps:fps,optical:optical,budget:&rotationBudget)
                clip.tracks.append(.init(target:.objectRotation(id),keyframes:keys))
            }
        }
        document.clips[clip.id] = clip
        document.renderSettings.activeClipID = clip.id
        if !properties.isEmpty {
            try properties.validate(in:document)
            document.propertyAnimation = properties
        }
    }
}

private extension BlendRecord {
    func byte(_ key:String) throws -> UInt8 { try archive.value(field(key,size:1),UInt8.self) }

    func array(_ name:String, _ type:String, limit:Int = 1) throws -> [BlendRecord] {
        let count = try int(name+"_num")
        try BlendLimits.check(count > 0 && count <= limit,"Unsupported or excessive Blender action layers, slots or channels.")
        let array = try target(name)
        try BlendLimits.check(array.schema == 0 && array.length == count*8)
        return try (0..<count).map {
            let pointer = try archive.value(array.start+8*$0,UInt64.self)
            let block = try archive.target(pointer,scope:scope)
            try BlendLimits.check(block.count == 1 && archive.layouts[block.schema].name == type)
            return try archive.record(block)
        }
    }

    func channelBag(handle:Int) throws -> BlendRecord {
        let slot = try array("slot_array","ActionSlot")[0]
        let layer = try array("layer_array","ActionLayer")[0]
        let strip = try layer.array("strip_array","ActionStrip")[0]
        let data = try array("strip_keyframe_data_array","ActionStripKeyframeData")[0]
        let bag = try data.array("channelbag_array","ActionChannelBag")[0]
        try BlendLimits.check(try slot.short("idtype") == 0x424f && handle != 0 && slot.int("handle") == handle &&
            bag.int("slot_handle") == handle && layer.float("influence") == 1 && layer.byte("layer_flags") == 0 &&
            layer.byte("layer_mix_mode") == 0 && strip.byte("strip_type") == 0 && strip.int("data_index") == 0 &&
            strip.float("frame_offset") == 0 && strip.int("frame_start") == Int(Int32(bitPattern:(-Float.infinity).bitPattern)) &&
            strip.int("frame_end") == Int(Float.infinity.bitPattern),
            "Use a single assigned object slot and unbounded keyframe strip without layering or offsets.")
        return bag
    }

    func readCurve(keysLeft: inout Int) throws -> BlendCurve {
        let bytes = try target("rna_path"), axis = try int("array_index")
        let path = try archive.string(bytes.start,bytes.length)
        let points = try target("bezt")
        try BlendLimits.check(try (0..<(path == "rotation_quaternion" ? 4 : 3)).contains(axis) &&
            points.count == int("totvert") &&
            (1...100_000).contains(points.count) && points.count <= keysLeft &&
            archive.layouts[points.schema].name == "BezTriple",
            "Invalid animation channel or more than 100,000 keys per curve or 200,000 total keys.")
        guard try short("extend") == 0 && short("flag") & 16 == 0 && pointer("driver") == 0 &&
                  nested("modifiers").pointer("first") == 0 else {
            throw ExchangeError.unsupportedFeature("Use enabled transform F-curves with constant extrapolation and no drivers or modifiers.")
        }
        keysLeft -= points.count
        var out = BlendCurve(path:path,axis:axis,keys:[])
        for i in 0..<points.count {
            let point = try archive.record(points,i), code = try point.byte("ipo")
            let vec = try point.field("vec",size:36)
            try BlendLimits.check(code <= 2,"Use constant, linear or Bézier interpolation.")
            let modes:[InterpolationMode] = [.step,.linear,.cubicHermite]
            var k = try BlendCurve.Key(archive.float(vec+12),archive.float(vec+16),modes[Int(code)])
            k.left = try [archive.float(vec),archive.float(vec+4)]
            k.right = try [archive.float(vec+24),archive.float(vec+28)]
            out.keys.append(k)
        }
        try out.validate()
        return out
    }
}

private extension BlendCurve {
    func property(clip: AnimationClip,path: AnimatedPath,sign:Double) -> PropertyCurve {
        var points = [Keyframe](), handles = [ActionHandle]()
        let fps = Double(clip.fps)
        // Canonical package numbers erase negative zero. Keep the source
        // property payload identical to the one reopened during migration.
        func canonical(_ v:Double) -> Double { v == 0 ? 0 : v }
        for (i,k) in keys.enumerated() {
            let before = k.frame-k.left.x, after = k.right.x-k.frame
            let left = before > 0 ? sign*(k.value-k.left.y)*fps/before : 0
            let right = after > 0 ? sign*(k.right.y-k.value)*fps/after : 0
            let key = Keyframe(tick:TimeClock.secondsToTicks(k.frame/fps),value:.scalar(canonical(sign*k.value)),
                               interpolation:k.mode,inTangent:[canonical(left)],outTangent:[canonical(right)])
            let incoming = i > 0 && keys[i-1].mode == .cubicHermite ? before/(k.frame-keys[i-1].frame) : 1/3
            let outgoing = i+1 < keys.count && k.mode == .cubicHermite ? after/(keys[i+1].frame-k.frame) : 1/3
            points.append(key)
            handles.append(.init(keyID:key.id,incoming:incoming,outgoing:outgoing))
        }
        let track = TrackID()
        return .init(id:track,clipID:clip.id,target:path,keys:points,
                     channel:.init(trackID:track,group:clip.name,handles:handles))
    }
}
