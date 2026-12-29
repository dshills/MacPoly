import Foundation
import PolyCore

extension BlendWriter {
    /// One slot for an object, camera, lamp or shape keys, with a single unbounded
    /// keyframe strip. Each DATA pointer below is scoped to this action.
    func action(name:String, address:Int, curves:[BlendCurve], slot:String? = nil,
                shapes:Bool = false, camera:Bool = false, lamp:Bool = false, spare:Bool = false) throws {
        let kind = lamp ? 0x414c : camera ? 0x4143 : shapes ? 0x454b : 0x424f
        let first = 1000, stride = 3
        try block("AC","bAction",address,[
            "id":try id("AC"+name,flag:spare ? 512 : 0),"layer_array":.i(10),"layer_array_num":.i(1),
            "slot_array":.i(20),"slot_array_num":.i(1),"last_slot_handle":.i(1),
            "strip_keyframe_data_array":.i(30),"strip_keyframe_data_array_num":.i(1),
            "curves":try list(first,first+(curves.count-1)*stride),"idroot":.i(kind)])
        for pointer in [10,20,30,40,50] {
            var data = Data()
            data.blendInt(pointer+1,8)
            try raw(data,pointer)
        }
        try block("DATA","ActionLayer",11,["name":.str("Transform"),"influence":.f(1),
            "strip_array":.i(40),"strip_array_num":.i(1)])
        try block("DATA","ActionSlot",21,["name":.str((lamp ? "LA" : camera ? "CA" : shapes ? "KE" : "OB")+(slot ?? name)),"idtype":.i(kind),"handle":.i(1),"slot_flags":.i(1)])
        try block("DATA","ActionStripKeyframeData",31,["channelbag_array":.i(50),"channelbag_array_num":.i(1)])
        // +/- infinity are Blender's canonical unbounded strip sentinels.
        try block("DATA","ActionStrip",41,["frame_start":.i(Int((-Float.infinity).bitPattern)),
                                           "frame_end":.i(Int(Float.infinity.bitPattern))])
        try block("DATA","ActionChannelBag",51,["slot_handle":.i(1),"fcurve_array_num":.i(curves.count),
            "fcurve_array":.i(60)])
        var pointers = Data()
        for i in curves.indices { pointers.blendInt(first+i*stride,8) }
        try raw(pointers,60)
        for (i,curve) in curves.enumerated() {
            try Task.checkCancellation()
            let base = first+i*stride
            try block("DATA","FCurve",base,[
                "next":.i(i == curves.count-1 ? 0 : base+stride),"prev":.i(i == 0 ? 0 : base-stride),
                "bezt":.i(base+1),"totvert":.i(curve.keys.count),"active_keyframe_index":.i(-1),
                "flag":.i(4),"array_index":.i(curve.axis),"rna_path":.i(base+2),"color_mode":.i(1)])
            var data = Data()
            for key in curve.keys {
                let ipo = key.mode == .step ? 0 : key.mode == .linear ? 1 : 2
                let vec = [key.left.x,key.left.y,0,key.frame,key.value,0,key.right.x,key.right.y,0]
                data.append(try schema.record("BezTriple",["vec":.floats(vec),"ipo":.i(ipo)]))
            }
            bytes.append(try schema.block("DATA","BezTriple",base+1,data,count:curve.keys.count))
            try raw(Data((curve.path+"\0").utf8),base+2)
        }
    }
}

/// Editable NLA uses a separate DNA profile. Source clips stay as actions and
/// each strip points to its source, including when an action is reused.
struct BlendActionStack {
    let owner: BlendMotionOwner
    let layers: [ActionLayer]
    let addresses: [ClipID:Int]
    let clip: AnimationClip

    init(_ clip: AnimationClip, motions: [BlendMotion]) throws {
        try clip.validateAction()
        guard let action = clip.action, action.tweakStripID == nil,
              action.channels.isEmpty, action.markers.isEmpty, action.frameRate == nil else {
            throw ExchangeError.unsupportedFeature("Leave strip edit mode and remove custom curve settings and markers to exchange NLA.")
        }
        let sources = Dictionary(uniqueKeysWithValues:motions.map { ($0.clip.id,$0) })
        var assignments = [ClipID:Int]()
        var host: BlendMotionOwner?
        for layer in action.layers {
            try BlendLimits.check(!layer.strips.isEmpty && !layer.muted && !layer.solo && !layer.name.isEmpty &&
                                  !layer.name.contains("\0") && layer.name.utf8.count <= 63,
                                  "Use enabled, named NLA layers with names up to 63 UTF-8 bytes.")
            var previous: Int64?
            for strip in layer.strips.sorted(by:{ $0.start < $1.start }) {
                guard let source = sources[strip.clipID], source.clip.fps == clip.fps,
                      source.clip.action?.frameRate == nil,
                      source.channels.count == 1, let (owner,curves) = source.channels.first,
                      host == nil || host == owner else {
                    throw ExchangeError.unsupportedFeature("Each NLA action must animate the same armature or goal at the scene frame rate.")
                }
                let supported: Bool
                switch owner {
                case .object:
                    supported = curves.allSatisfy { $0.path == "location" } &&
                        (try? BlendCurve.aligned(curves,fps:clip.fps,place:{ $0 },turn:{ $0 })) != nil
                case .rig: supported = strip.mix == .replace && curves.allSatisfy {
                    $0.path.hasSuffix(".location") || $0.path.hasSuffix(".rotation_quaternion")
                }
                default: supported = false
                }
                try BlendLimits.check(supported && !strip.muted && strip.influence == 1 && strip.influenceKeys.isEmpty &&
                    strip.slot == nil && strip.sourceEnd > strip.sourceStart && strip.sourceStart >= 0 &&
                    strip.start >= (previous ?? 0) && strip.blendIn + strip.blendOut <= strip.end - strip.start &&
                    clip.frame(atTick:strip.end) <= 1_048_574 && clip.frame(atTick:strip.sourceEnd) <= 1_048_574,
                    "Use non-overlapping, full-strength NLA strips with fades. Use Replace for bone location and rotation, or animate an object's location.")
                if let rate = strip.repeatFrameRate {
                    try BlendLimits.check(rate == clip.fps,
                        "Restore the imported repeat frame rate or bake the motion before exporting editable strips.")
                }
                previous = strip.end
                host = owner
                if assignments[strip.clipID] == nil { assignments[strip.clipID] = 20_000_000 + assignments.count*64 }
            }
        }
        guard let host, motions.first?.channels.isEmpty == true || assignments[clip.id] != nil else {
            throw ExchangeError.unsupportedFeature("Assign the active action to a strip or remove its unassigned channels.")
        }
        self.owner = host
        self.layers = action.layers
        self.addresses = assignments
        self.clip = clip
    }

    func write(to writer: BlendWriter, slot: String) throws {
        let tracks = 8_000_000
        var next = tracks + 256*16, names = Set<String>()
        try writer.block("DATA","AnimData",112,["nla_tracks":try writer.list(tracks,tracks+(layers.count-1)*16),
                                                "act_influence":.f(1)])
        func frame(_ t: Int64) -> Double { clip.frame(atTick:t) }
        try BlendLimits.check((1...120).contains(clip.fps),"Use 1–120 fps for editable NLA.")
        let quarters = try RationalRate(4 * clip.fps)
        func boundary(_ t:Int64, exact:Bool) -> Double {
            if exact {
                let index = quarters.nearestIndex(at:t)
                if quarters.ticks(at:index) == t { return Double(index) / 4 }
            }
            return frame(t)
        }
        for (index,layer) in layers.enumerated() {
            let strips = layer.strips.sorted { $0.start < $1.start }
            var track = writer.links(index,layers.count,first:tracks,stride:16)
            track["name"] = .str(layer.name)
            track["index"] = .i(index)
            if layer.preferEndingStrip == true { track["flag"] = .i(BlendArchive.compactPreferEndingStrip) }
            track["strips"] = try writer.list(next,next+(strips.count-1)*16)
            try writer.block("DATA","NlaTrack",tracks+index*16,track)
            for (i,strip) in strips.enumerated() {
                guard let address = addresses[strip.clipID] else { throw ExchangeError.invalidInput("Missing NLA action.") }
                let mix: Int = switch strip.mix { case .replace:0; case .add:1; case .subtract:2; case .multiply:3 }
                let scale = Double(strip.end-strip.start)/Double(strip.sourceEnd-strip.sourceStart)/Double(strip.repeats)
                let title = writer.plan.doc.clips[strip.clipID]?.name ?? layer.name
                let clockFlag = strip.repeatFrameRate == nil ? 0 : BlendArchive.compactRepeatClock
                let exact = strip.repeatFrameRate != nil || layer.preferEndingStrip == true
                let fields: [String:BlendWriter.Value] = [
                    "act":.i(address),"action_slot_handle":.i(1),"action_slot_name":.str("OB"+slot),
                    "name":.str(BlendAxes.unique(title,&names)),"influence":.f(1),
                    "start":.f(boundary(strip.start,exact:exact)),"end":.f(boundary(strip.end,exact:exact)),
                    "actstart":.f(frame(strip.sourceStart)),"actend":.f(frame(strip.sourceEnd)),
                    "repeat":.f(Double(strip.repeats)),"scale":.f(scale),
                    "blendin":.f(frame(strip.blendIn)),"blendout":.f(frame(strip.blendOut)),
                    "blendmode":.i(mix),"extendmode":.i(2),"flag":.i((strip.reversed ? 2048 : 0) | clockFlag)]
                try writer.block("DATA","NlaStrip",next+i*16,
                    writer.links(i,strips.count,first:next,stride:16).merging(fields) { $1 })
            }
            next += strips.count*16
        }
    }
}
