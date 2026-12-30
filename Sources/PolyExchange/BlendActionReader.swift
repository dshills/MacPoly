import Foundation
import PolyCore
import simd

/// Blender evaluates the scene at displayFrame * Old / New. Keep the native
/// frame range and FPS in display time. Apply the inverse to scene-time
/// keys and handles after expanding a single supported Hold strip.
struct BlendTimeStretch {
    let rate:Double
    let fps:Int
    let warning:String
    let blocked:Bool

    init?(scene:BlendRecord,multiple:Bool) throws {
        let render = try scene.nested("r")
        let old = try render.int("framapto"), new = try render.int("images")
        let stored = try? render.float("framelen")
        if old == new && old > 0 && stored == 1 { return nil }
        let name = try scene.nested("id").string("name").dropFirst(2)
        let prefix = "Scene “\(name)” uses Time Stretching (Old \(old), New \(new))."
        let fps = try render.short("frs_sec")
        let start = try render.int("sfra"), end = try render.int("efra")
        self.fps = fps
        rate = new > 0 ? Double(old)/Double(new) : 0
        let issue:String?
        if multiple {
            issue = "Convert one scene at a time."
        } else if old <= 0 || new <= 0 || stored != rate {
            issue = "The saved rate must match Old divided by New exactly."
        } else if !(1...120).contains(fps) || (try? render.float("frs_sec_base")) != 1 ||
                    TimeClock.ticksPerSecond % Int64(fps) != 0 || start < 0 || end < start || end > 1_048_574 {
            issue = "Use a whole frame rate with exact native ticks and a range within frames 0–1048574."
        } else if scene.archive.layoutDigest != BlendArchive.approvedLayout && scene.archive.blocks.contains(where: { block in
            guard scene.archive.layouts[block.schema].name == "NlaStrip",
                  scene.archive.blocks[block.scope].code == "OB" else { return false }
            return (try? scene.archive.record(block).short("extendmode")) == 2
        }) {
            // Compact files already use display time and an authored rest pose.
            // Never reinterpret their strips using patched scene metadata.
            issue = "Nothing strips can change the pose outside the strip."
        } else {
            issue = nil
        }
        blocked = issue != nil
        if let issue {
            warning = prefix+" Conversion cannot preserve this timing. "+issue+" Bake the motion in Blender with equal Old and New values before conversion."
        } else {
            warning = prefix+" Conversion retimes motion to display frames and stops if the timing falls outside the native range or between ticks."
        }
    }

    func frame(_ value:Double) throws -> Double {
        let frame = value/rate
        let ticks = frame * Double(TimeClock.ticksPerSecond / Int64(fps))
        guard abs(frame) <= 1_048_574, abs(ticks-ticks.rounded()) <= ticks.ulp else {
            throw ExchangeError.unsupportedFeature(warning+" Bake the motion in Blender with equal Old and New values.")
        }
        return frame
    }

    /// Only the strip lives on the stretched timeline. Keep its source
    /// action in local time, including when the user trims it after import.
    func stripBounds(start:Double, end:Double, first:Double, last:Double, scale:Double,
                     count:Double) throws -> (start:Double,end:Double) {
        let from = try frame(start), to = try frame(end)
        let period = (last-first)*scale
        let displayScale = scale/rate
        let cycle = try frame(period)
        guard start >= 0, first >= 0, last > first, scale > 0,
              count >= 1, count.rounded() == count, end-start == period*count,
              to-from == cycle*count, (last-first)*displayScale == cycle,
              Double((Float(last)-Float(first))*Float(scale)) == period, Double(Float(from)) == from,
              Double(Float(to)) == to, Double(Float(displayScale)) == displayScale else {
            throw ExchangeError.unsupportedFeature("Use exact strip timing for Time Stretching or bake the motion in Blender.")
        }
        return (from,to)
    }

    func checkStripCurve(_ curve:BlendCurve, first:Double, last:Double, scale:Double) throws {
        let ticks = Double(TimeClock.ticksPerSecond / Int64(fps))
        // Exact bounds alone do not guarantee that interior keys survive.
        // Reverse playback reflects these same offsets in the exact period.
        func supported(_ key:BlendCurve.Key) -> Bool {
            key.mode == .linear && Int64(exactly:key.frame*ticks) != nil &&
                Int64(exactly:(key.frame-first)*(scale/rate)*ticks) != nil
        }
        guard curve.keys.first?.frame == first, curve.keys.last?.frame == last,
              curve.keys.allSatisfy(supported) else {
            throw ExchangeError.unsupportedFeature("Use untrimmed linear location keys at exact native ticks for Time Stretching.")
        }
    }

    /// Mapping a display tick back to action time can round by half a
    /// source tick. Bound the resulting position error on each straight
    /// segment in three dimensions, including reverse playback.
    func checkStripSpeed(_ keys:[Keyframe]) throws {
        for (a,b) in zip(keys,keys.dropFirst()) {
            let duration = Double(b.tick)-Double(a.tick)
            guard case let .vec3(first) = a.value, case let .vec3(last) = b.value,
                  duration > 0, 0.5 * simd_distance(first,last) / duration < 1e-5 else {
                throw ExchangeError.unsupportedFeature("Location keys are too steep for Time Stretching at native tick precision. Bake the evaluated motion in Blender.")
            }
        }
    }

    func apply(to curve:inout BlendCurve) throws {
        for i in curve.keys.indices {
            let key = curve.keys[i]
            var scaled = try BlendCurve.Key(frame(key.frame),key.value,key.mode)
            scaled.left = [key.left.x/rate,key.left.y]
            scaled.right = [key.right.x/rate,key.right.y]
            curve.keys[i] = scaled
        }
        do { try curve.validate() }
        catch { throw ExchangeError.unsupportedFeature(warning+" "+ExchangeError.plainText(error)) }
    }
}

extension BlendArchive {
    func timeStretch() throws -> BlendTimeStretch? {
        let scenes = blocks.filter { $0.code == "SC" }
        for block in scenes {
            if let stretch = try BlendTimeStretch(scene:record(block),multiple:scenes.count > 1) { return stretch }
        }
        return nil
    }
}

/// A single full-strength, untrimmed strip can use the existing editable
/// action reader. Remap its time and handles before building native curves.
private struct StripTime {
    let start: Double
    let scale: Double
    let sourceStart: Double
    let sourceEnd: Double
    let reverse: Bool
    let cycles: Int
    let cutoff: Double?

    init(_ strip: BlendRecord) throws {
        start = try strip.float("start")
        scale = try strip.float("scale")
        sourceStart = try strip.float("actstart")
        sourceEnd = try strip.float("actend")
        let flags = try strip.int("flag")
        reverse = flags & 2048 != 0
        // Selection, active state, sync length and reverse are orthogonal
        // to blending. Reject mute, animated time/influence and auto blend.
        let count = try strip.float("repeat")
        try BlendLimits.check((0.1...100_000).contains(count), "Invalid or excessive strip repeat count.")
        cycles = Int(count.rounded(.up))
        let supported = 1 | 2 | 512 | 2048
        try BlendLimits.check(try flags & ~supported == 0 && strip.short("type") == 0 &&
            strip.short("blendmode") == 0 && strip.short("extendmode") == 0 &&
            strip.float("blendin") == 0 && strip.float("blendout") == 0 &&
            strip.nested("fcurves").pointer("first") == 0 && strip.nested("modifiers").pointer("first") == 0 &&
            strip.nested("strips").pointer("first") == 0,
            "Use a single Replace strip with Hold extrapolation. Bake blending and animated strip settings.")
        let length = (sourceEnd - sourceStart) * scale * count
        let end = try strip.float("end")
        cutoff = count == Double(cycles) ? nil : end
        try BlendLimits.check(start.isFinite && end.isFinite && length.isFinite && end > start && scale > 0 && length > 0 &&
                              abs(end - start - length) <= max(0.00001, Double(Float(end).ulp) * 2),
                              "Invalid or trimmed NLA timing.")
    }

    func remap(_ curve: BlendCurve, keysLeft: inout Int) throws -> BlendCurve {
        guard let first = curve.keys.first, let last = curve.keys.last,
              first.frame >= sourceStart, last.frame <= sourceEnd else {
            throw ExchangeError.unsupportedFeature("Bake trimmed NLA actions before conversion.")
        }
        if reverse && curve.keys.dropLast().contains(where: { $0.mode == .step }) {
            throw ExchangeError.unsupportedFeature("Bake reversed stepped keys before conversion.")
        }
        func frame(_ x: Double) -> Double {
            start + (reverse ? sourceEnd - x : x - sourceStart) * scale
        }
        func handle(_ p: SIMD2<Double>) -> SIMD2<Double> { [frame(p.x),p.y] }
        var result = BlendCurve(path:curve.path,axis:curve.axis)
        result.keys.reserveCapacity(curve.keys.count)
        for j in curve.keys.indices {
            let i = reverse ? curve.keys.count - 1 - j : j
            let k = curve.keys[i]
            let mode = reverse && i > 0 ? curve.keys[i - 1].mode : k.mode
            var key = BlendCurve.Key(frame(k.frame), k.value, mode)
            key.left = handle(reverse ? k.right : k.left)
            key.right = handle(reverse ? k.left : k.right)
            result.keys.append(key)
        }
        if cycles > 1 && result.keys.count > 1 {
            try BlendLimits.check(first.frame == sourceStart && last.frame == sourceEnd && first.value == last.value,
                                  "For repeated motion, match the first and last values at both action bounds or bake the strip.")
            try result.repeatCycle(cycles, keysLeft:&keysLeft)
        }
        if let cutoff { try result.holdAfter(cutoff) }
        try result.validate()
        return result
    }
}

extension BlendCurve {
    /// Cut the last traversal in scene time, after retiming and reversing.
    /// Constant extrapolation holds the final value. The replacement uses
    /// the already budgeted key on the far side of the cut.
    mutating func holdAfter(_ end: Double) throws {
        guard let i = keys.firstIndex(where: { $0.frame > end }) else { return }
        if i == 0 { keys = [keys[0]]; return }
        let a = keys[i-1], b = keys[i]
        keys.removeSubrange(i...)
        if a.frame == end { return }
        var key = Key(end, a.value, .step)
        switch a.mode {
        case .step: break
        case .linear:
            let fraction = (end - a.frame) / (b.frame - a.frame)
            key = Key(end, a.value + (b.value - a.value) * fraction, .step)
            if path.hasSuffix("rotation_quaternion") { clippedEndpoint = b.value }
        case .cubicHermite:
            // Split the weighted Bézier in the time/value plane. Moving
            // only the end key changes both the slope and the timing.
            let p = SIMD2(a.frame,a.value), q = SIMD2(b.frame,b.value)
            func split(_ t:Double) -> (SIMD2<Double>, SIMD2<Double>, SIMD2<Double>) {
                let u = p + (a.right - p) * t
                let v = a.right + (b.left - a.right) * t
                let w = b.left + (q - b.left) * t
                let left = u + (v - u) * t
                let right = v + (w - v) * t
                return (u, left, left + (right - left) * t)
            }
            var low = 0.0, high = 1.0
            for _ in 0..<48 {
                let mid = (low + high) / 2
                if split(mid).2.x < end { low = mid } else { high = mid }
            }
            let (outgoing,incoming,point) = split((low+high)/2)
            keys[i-1].right = outgoing
            key = Key(end, point.y, .step)
            key.left = incoming
        }
        keys.append(key)
    }

    /// The caller charged the original keys while reading the channel. Share
    /// each join key, keeping the incoming handle and replacing its exit.
    mutating func repeatCycle(_ count: Int, keysLeft: inout Int) throws {
        guard count > 1, count <= 100_000, keys.count > 1, keys.count <= 100_000,
              let first = keys.first, let last = keys.last, first.value == last.value,
              last.frame > first.frame else {
            throw ExchangeError.invalidInput("A loop needs matching ends and a positive duration.")
        }
        let extra = (count - 1) * (keys.count - 1)
        try BlendLimits.check(extra <= keysLeft && keys.count + extra <= 100_000,
                              "Repeated strip exceeds the curve or scene key budget.")
        keysLeft -= extra
        let original = keys
        keys.reserveCapacity(keys.count + extra)
        for cycle in 1..<count {
            if cycle.isMultiple(of: 1024) { try Task.checkCancellation() }
            let join = keys.count - 1
            let shift = Double(cycle) * (last.frame - first.frame)
            keys[join].mode = first.mode
            let exit = keys[join].frame + (first.right.x - first.frame)
            keys[join].right = [exit, first.right.y]
            for key in original.dropFirst() {
                var next = Key(key.frame + shift, key.value, key.mode)
                next.left = [key.left.x + shift, key.left.y]
                next.right = [key.right.x + shift, key.right.y]
                keys.append(next)
            }
        }
    }
}

private extension BlendRecord {
    func objectAction() throws -> (address: UInt64, slot: Int, strip: BlendRecord?) {
        let direct = try pointer("action")
        let tracks = try list("nla_tracks",expected:"NlaTrack",limit:2)
        if tracks.isEmpty { return try (direct,int("slot_handle"),nil) }
        let track = tracks[0].1
        let strips = try track.list("strips",expected:"NlaStrip",limit:2)
        try BlendLimits.check(try direct == 0 && tracks.count == 1 && strips.count == 1 &&
            int("flag") == 0 && track.int("flag") & ~(65536 | 1 | 2 | 16) == 0,
            "Use one enabled NLA track with a single action strip and no active action. Bake layered motion.")
        let strip = strips[0].1
        return try (strip.pointer("act"),strip.int("action_slot_handle"),strip)
    }

    func plainNothingStrip() throws -> Bool {
        let count = try float("repeat")
        let clockFlag = archive.layoutDigest == BlendArchive.approvedLayout ? 0 : BlendArchive.compactRepeatClock
        return try int("flag") & ~(1 | 2 | 512 | 2048 | clockFlag) == 0 && short("type") == 0 &&
            short("extendmode") == 2 && (1...4096).contains(count) && count.rounded() == count &&
            nested("fcurves").pointer("first") == 0 && nested("modifiers").pointer("first") == 0 &&
            nested("strips").pointer("first") == 0
    }

    // Inspection follows the same binding for both single-strip readers.
    // Nothing strips still use the separate editable-stack conversion path.
    func reviewableStrip() throws -> Bool {
        if try short("extendmode") == 2 {
            return try short("blendmode") == 0 && plainNothingStrip()
        }
        _ = try StripTime(self)
        return true
    }
}

struct BlendOpticalAction {
    let id: ObjectID
    let animation: BlendRecord
    let factor: Double
    let power: Bool
}

extension BlendRecord {
    static let deltaChannels = ["delta_location":"location", "delta_scale":"scale",
                                "delta_rotation_euler":"Euler rotation", "delta_rotation_quaternion":"quaternion rotation"]

    func keyedDeltaRefusal(_ path:String, muted:Bool = false) throws -> String? {
        guard let channel = Self.deltaChannels[path] else { return nil }
        let name = try nested("id").string("name").dropFirst(2)
        if muted {
            return "Object “\(name)” has muted curves for delta \(channel) (\(path)). Remove those curves in a Blender copy to keep them disabled."
        }
        return "Object “\(name)” has keyed delta \(channel) (\(path)). Bake delta transforms in Blender before conversion."
    }
}

extension BlendArchive {
    // An action can have unused slots and multiple users. Index each candidate
    // once, then match only the slot actually bound to the local object.
    // Leave unsupported action layouts inspectable for the generic review.
    func keyedDeltaLosses(_ paths:[Int:[Int:String]], owners:[Int:String]) -> Set<String> {
        guard !paths.isEmpty else { return [] }
        struct Delta: Hashable {
            let path:String
            let muted:Bool
        }
        var channels = [UInt64:[Int:Set<Delta>]]()
        for (scope,curves) in paths where blocks.indices.contains(scope) {
            let block = blocks[scope]
            guard block.code == "AC", let action = try? record(block),
                  let data = try? action.array("strip_keyframe_data_array","ActionStripKeyframeData").first,
                  let bags = try? data.array("channelbag_array","ActionChannelBag",limit:4096) else { continue }
            var remaining = BlendMotion.curveLimit, seen = Set<Int>()
            for bag in bags {
                // channelBag(handle:) uses the first matching slot. Charge
                // the budget before following any potentially invalid pointers.
                guard let slot = try? bag.int("slot_handle"), seen.insert(slot).inserted,
                      let count = try? bag.int("fcurve_array_num"), count > 0, count <= remaining else { continue }
                remaining -= count
                guard let items = try? bag.array("fcurve_array","FCurve",limit:count) else { continue }
                let found = Set(items.compactMap { item -> Delta? in
                    guard let path = curves[item.offset], let flags = try? item.short("flag") else { return nil }
                    return Delta(path:path,muted:flags & 16 != 0)
                })
                if !found.isEmpty { channels[block.address,default:[:]][slot] = found }
            }
        }
        var losses = Set<String>()
        for block in blocks where block.code == "OB" && owners[block.scope] != nil {
            guard let object = try? record(block), let adt = try? record(object.target("adt")),
                  let source = try? adt.objectAction(), let paths = channels[source.address]?[source.slot] else { continue }
            if let strip = source.strip, (try? strip.reviewableStrip()) != true { continue }
            for delta in paths {
                if let warning = try? object.keyedDeltaRefusal(delta.path,muted:delta.muted) { losses.insert(warning) }
            }
        }
        return losses
    }

    func convertMotion(scene:BlendRecord, users:[(ObjectID,BlendRecord)], hosts:[ObjectID:SkeletonID],
                       shapes:[(ObjectID,BlendRecord)], optics:[BlendOpticalAction], document:inout DocumentSnapshot) throws {
        let stretch = try timeStretch()
        if let stretch, stretch.blocked { throw ExchangeError.unsupportedFeature(stretch.warning) }
        let render = try scene.nested("r"), fps = try render.short("frs_sec")
        let start = try render.int("sfra"), end = try render.int("efra")
        try BlendLimits.check((1...120).contains(fps) && render.float("frs_sec_base") == 1 &&
                              (0...1_048_574).contains(start) && end >= start && end <= 1_048_574,
                              "Use integral 1–120 fps and frames 0–1048574 for object motion.")
        var clip = AnimationClip(name:"Scene Motion",fps:fps,startFrame:start,endFrame:end)
        var properties = PropertyAnimation()
        var curvesLeft = BlendMotion.curveLimit, keysLeft = BlendMotion.keyLimit, rotationBudget = 1_000_000
        for (id,object) in users {
            try Task.checkCancellation()
            let adt = try record(object.target("adt"))
            let layers = try adt.list("nla_tracks",expected:"NlaTrack",limit:256)
            if let first = layers.first?.1 {
                let strips = try first.list("strips",expected:"NlaStrip")
                let extend = try strips.first?.1.short("extendmode")
                if layers.count > 1 || strips.count != 1 || extend == 2 {
                    try BlendLimits.check(try users.count == 1 && shapes.isEmpty && optics.isEmpty &&
                        adt.pointer("action") == 0 && adt.int("flag") == 0 &&
                        adt.nested("drivers").pointer("first") == 0 &&
                        object.nested("constraints").listCount() == (document.objects[id]?.constraints.count ?? 0),
                        "Use one animated armature or goal, without an active action, when converting editable NLA.")
                    if stretch != nil {
                        guard layoutDigest == Self.approvedLayout, layers.count == 1, strips.count == 1,
                              hosts[id] == nil, document.objects[id]?.parentID == nil,
                              document.objects[id]?.constraints.isEmpty == true,
                              let strip = strips.first?.1, try strip.plainNothingStrip(),
                              try strip.short("blendmode") == 0, try strip.float("blendin") == 0,
                              try strip.float("blendout") == 0 else {
                            throw ExchangeError.unsupportedFeature("For Time Stretching use one enabled Replace strip with Nothing extrapolation, whole repeats and no parent, fades or constraints.")
                        }
                    }
                    try readActionStack(layers,object:object,id:id,rig:hosts[id],stretch:stretch,clip:&clip,document:&document)
                    continue
                }
            }
            let source = try adt.objectAction()
            let time = try source.strip.map(StripTime.init)
            let block = try target(source.address,scope:-1)
            let action = try record(block)
            try BlendLimits.check(block.code == "AC" && action.layout.name == "bAction" && block.count == 1 &&
                adt.nested("drivers").pointer("first") == 0 &&
                adt.short("act_blendmode") == 0 && adt.float("act_influence") == 1 &&
                object.nested("constraints").listCount() == (document.objects[id]?.constraints.count ?? 0) &&
                object.vector("size").min() > 1e-5,
                "Use object actions with positive scale, convertible constraints and no drivers.")
            if users.count+shapes.count == 1 {
                clip.name = String(try action.nested("id").string("name").dropFirst(2))
            }
            let optical = try [10,11].contains(object.short("type"))
            let mode = try object.short("rotmode")
            let rotation = mode == 0 ? "rotation_quaternion" : mode == -1 ? "rotation_axis_angle" : "rotation_euler"
            let bag = try action.channelBag(handle:source.slot)
            let channels = try bag.array("fcurve_array","FCurve",limit:curvesLeft)
            curvesLeft -= channels.count
            var lanes = [BlendCurve](), unique = Set<String>(), bones = [String:[String:[BlendCurve]]]()
            for channel in channels {
                let raw = try channel.readCurve(keysLeft:&keysLeft,deltaOwner:object,inStrip:time != nil)
                var curve = try time?.remap(raw, keysLeft:&keysLeft) ?? raw
                try stretch?.apply(to:&curve)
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
                    if hosts[id] != nil, curve.path.hasPrefix("pose.bones[") {
                        // Custom properties and bone constraint influences are named in the inventory.
                        guard let (bone,property) = BlendAxes.element(curve.path,"pose.bones") else {
                            throw ExchangeError.unsupportedFeature("Bone channel \(curve.path) does not name its bone.")
                        }
                        bones[bone,default:[:]][property,default:[]].append(curve)
                        continue
                    }
                    if let (name,property) = BlendAxes.element(curve.path,"constraints"), property == "influence",
                       let i = document.objects[id]?.constraints.firstIndex(where: { $0.name == name }),
                       let item = document.objects[id]?.constraints[i] {
                        // MacPoly animates the influence of Child Of only.
                        guard case .childOf = item.kind else {
                            guard curve.isConstant, let value = curve.keys.first?.value else {
                                throw ExchangeError.unsupportedFeature("Bake the animated influence of constraint \(name) before conversion.")
                            }
                            document.objects[id]?.constraints[i].influence = max(0,min(1,value))
                            continue
                        }
                        properties.curves.append(curve.property(clip:clip,path:.init(id.rawValue,.constraintInfluence,element:item.id),sign:1))
                        continue
                    }
                    if let reason = try object.keyedDeltaRefusal(curve.path) {
                        throw ExchangeError.unsupportedFeature(reason)
                    }
                    throw ExchangeError.unsupportedFeature("Bake unsupported object action channel \(curve.path) before conversion.")
                }
            }
            if !lanes.isEmpty {
                let keys = try object.rotations(lanes:lanes,fps:fps,optical:optical,budget:&rotationBudget)
                clip.tracks.append(.init(target:.objectRotation(id),keyframes:keys))
            }
            if let rig = hosts[id], !bones.isEmpty {
                try object.convertPose(bones,rig:rig,clip:&clip,document:&document,budget:&rotationBudget)
            }
        }
        for source in optics {
            let adt = source.animation, power = source.power
            try Task.checkCancellation()
            let block = try target(adt.pointer("action"),scope:-1)
            let action = try record(block)
            try BlendLimits.check(try block.code == "AC" && block.count == 1 && action.layout.name == "bAction" &&
                adt.short("act_blendmode") == 0 && adt.float("act_influence") == 1,
                "Use an unblended camera or light action.")
            let bag = try action.channelBag(handle:adt.int("slot_handle"),kind:power ? 0x414c : 0x4143)
            let channels = try bag.array("fcurve_array","FCurve",limit:curvesLeft)
            curvesLeft -= channels.count
            var found = false
            for channel in channels {
                let label = try channel.target("rna_path")
                let path = try string(label.start,label.length)
                try BlendLimits.check(!power || path != "exposure", "Bake animated light exposure into power keys first.")
                guard path == (power ? "energy" : "lens") else { continue }
                var curve = try channel.readCurve(keysLeft:&keysLeft)
                try stretch?.apply(to:&curve)
                try BlendLimits.check(!found && curve.axis == 0, "Use one power or focal length curve per data block.")
                if power { try curve.checkPower(factor:source.factor) }
                else { try curve.checkLens(factor:source.factor) }
                let target = AnimatedPath(source.id.rawValue, power ? .lightIntensity : .cameraFocalLength)
                properties.curves.append(curve.property(clip:clip,path:target,sign:source.factor))
                found = true
            }
        }
        for (id,key) in shapes {
            let adt = try record(key.target("adt"))
            let action = try record(target(adt.pointer("action"),scope:-1))
            try BlendLimits.check(action.layout.name == "bAction" && adt.nested("nla_tracks").pointer("first") == 0 &&
                adt.nested("drivers").pointer("first") == 0 && adt.short("act_blendmode") == 0 &&
                adt.float("act_influence") == 1,"Bake shape key drivers, NLA strips and blended actions before conversion.")
            for channel in try action.channelBag(handle:adt.int("slot_handle"),kind:0x454b).array("fcurve_array","FCurve",limit:curvesLeft) {
                curvesLeft -= 1
                var curve = try channel.readCurve(keysLeft:&keysLeft)
                try stretch?.apply(to:&curve)
                guard let (name,property) = BlendAxes.element(curve.path,"key_blocks"), property == "value",
                      let shape = document.objects[id]?.kind.meshData?.shapeKeys.first(where: { $0.name == name }) else {
                    throw ExchangeError.unsupportedFeature("Bake unsupported shape key channel \(curve.path) before conversion.")
                }
                properties.curves.append(curve.property(clip:clip,path:.init(id.rawValue,.shapeWeight,element:shape.id.rawValue),sign:1))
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

extension BlendRecord {
    func byte(_ key:String) throws -> UInt8 { try archive.value(field(key,size:1),UInt8.self) }

    fileprivate func array(_ name:String, _ type:String, limit:Int = 1) throws -> [BlendRecord] {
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

    fileprivate func channelBag(handle:Int, kind:Int = 0x424f) throws -> BlendRecord {
        // Blender can key an object and its shape keys in one action. Each
        // user has its own slot and channel bag.
        let slot = try array("slot_array","ActionSlot",limit:4096).first { try $0.int("handle") == handle }
        let layer = try array("layer_array","ActionLayer")[0]
        let strip = try layer.array("strip_array","ActionStrip")[0]
        let data = try array("strip_keyframe_data_array","ActionStripKeyframeData")[0]
        let bag = try data.array("channelbag_array","ActionChannelBag",limit:4096).first { try $0.int("slot_handle") == handle }
        guard let slot, let bag else { throw ExchangeError.invalidInput("An action has no slot for its user.") }
        try BlendLimits.check(try slot.short("idtype") == kind && handle != 0 && layer.float("influence") == 1 && layer.byte("layer_flags") == 0 &&
            layer.byte("layer_mix_mode") == 0 && strip.byte("strip_type") == 0 && strip.int("data_index") == 0 &&
            strip.float("frame_offset") == 0 && strip.int("frame_start") == Int(Int32(bitPattern:(-Float.infinity).bitPattern)) &&
            strip.int("frame_end") == Int(Float.infinity.bitPattern),
            "Use a single assigned object slot and unbounded keyframe strip without layering or offsets.")
        return bag
    }

    fileprivate func readCurve(keysLeft: inout Int, deltaOwner:BlendRecord? = nil, inStrip:Bool = false) throws -> BlendCurve {
        let bytes = try target("rna_path"), axis = try int("array_index")
        let path = try archive.string(bytes.start,bytes.length)
        let points = try target("bezt")
        try BlendLimits.check(try (0..<(path.hasSuffix("rotation_quaternion") || path.hasSuffix("rotation_axis_angle") ? 4 : 3)).contains(axis) &&
            points.count == int("totvert") &&
            (1...100_000).contains(points.count) && points.count <= keysLeft &&
            archive.layouts[points.schema].name == "BezTriple",
            "Invalid animation channel or more than 100,000 keys per curve or one million total keys.")
        guard try short("extend") == 0 && short("flag") & 16 == 0 && pointer("driver") == 0 &&
                  nested("modifiers").pointer("first") == 0 else {
            if try short("flag") & 16 != 0, let reason = try deltaOwner?.keyedDeltaRefusal(path,muted:true) {
                throw ExchangeError.unsupportedFeature(reason)
            }
            throw ExchangeError.unsupportedFeature("Use enabled transform F-curves with constant extrapolation and no drivers or modifiers.")
        }
        // Blender 5.3 honors a muted group on NLA strips even when each
        // curve is enabled. Direct actions still play. Only follow groups
        // of curves bound to this slot. Compact curves have no group field.
        if inStrip, archive.layoutDigest == BlendArchive.approvedLayout, try pointer("grp") != 0 {
            let group = try target("grp")
            guard group.count == 1, archive.layouts[group.schema].name == "bActionGroup",
                  try archive.record(group).int("flag") & 16 == 0 else {
                throw ExchangeError.unsupportedFeature("Remove invalid or muted groups from the assigned NLA action in Blender.")
            }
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

private extension BlendRecord {
    func listCount() throws -> Int {
        var count = 0, next = try pointer("first")
        while next != 0 {
            count += 1
            try BlendLimits.check(count <= 256,"Too many constraints.")
            next = try archive.record(archive.target(next,scope:scope)).pointer("next")
        }
        return count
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

extension BlendArchive {
    // Compact NlaTrack only. Older readers reject unknown flags instead of
    // silently assigning a shared endpoint to the wrong strip.
    static let compactPreferEndingStrip = 1 << 30
    // Compact NlaStrip only. The rate itself is the saved scene rate.
    static let compactRepeatClock = 1 << 30

    /// Blender evaluates the action span and scale in single precision.
    /// A five-frame action scaled by 0.8 has exactly four display frames
    /// per cycle there. Promoting the scale before multiplying loses that.
    static func matchesRepeatGrid(start:Double, end:Double, first:Double, last:Double,
                                  scale:Double, count:Double) -> Bool {
        let cycle = Double((Float(last) - Float(first)) * Float(scale))
        return cycle > 0 && start * 4 == (start * 4).rounded() &&
            cycle * 4 == (cycle * 4).rounded() && end - start == cycle * count
    }

    /// With integer ticks per frame, only fractional starts or periods
    /// that fall between ticks need a repeat clock (32, 64 and 96 fps).
    static func needsRepeatClock(fps:Int, start:Double, end:Double, count:Double) -> Bool {
        let ticks = TimeClock.ticksPerSecond
        guard ticks.isMultiple(of:Int64(fps)) else { return true }
        let perFrame = Double(ticks / Int64(fps))
        let first = start * perFrame, period = (end - start) / count * perFrame
        return first != first.rounded() || period != period.rounded()
    }
}

private extension BlendArchive {
    /// Retain the action sources and timing for NLA stacks with no extrapolation.
    /// The earlier single Hold strip path still expands its keys on the scene clock.
    func readActionStack(_ tracks: [(UInt64,BlendRecord)], object: BlendRecord, id: ObjectID,
                         rig: SkeletonID?, stretch:BlendTimeStretch?, clip: inout AnimationClip,
                         document: inout DocumentSnapshot) throws {
        let fps = clip.fps
        var curvesLeft = BlendMotion.curveLimit, keysLeft = BlendMotion.keyLimit, budget = 1_000_000
        var layers = [ActionLayer](), stripsLeft = 4096
        var sources = [UInt64:(slot:Int,clip:ClipID,multiplier:Bool)]()
        let quarters = try RationalRate(4 * fps)
        func tick(_ frame: Double, displayBound:Bool = false) throws -> Int64 {
            try BlendLimits.check((0...1_048_574).contains(frame),"Invalid NLA frame.")
            // At 96 fps, dividing 1.75 by fps before converting to ticks
            // rounds the halfway value up instead of to the even tick.
            if displayBound, let quarter = Int64(exactly:frame * 4) { return quarters.ticks(at:quarter) }
            return TimeClock.secondsToTicks(frame / Double(fps))
        }
        for (_,track) in tracks {
            try Task.checkCancellation()
            let entries = try track.list("strips",expected:"NlaStrip",limit:stripsLeft)
            stripsLeft -= entries.count
            let upstream = layoutDigest == Self.approvedLayout
            let trackFlags = try track.int("flag")
            let compactFlag = upstream ? 0 : Self.compactPreferEndingStrip
            try BlendLimits.check(!entries.isEmpty && trackFlags & ~(65536 | 1 | 2 | 16 | compactFlag) == 0,
                                  "Use enabled, nonempty tracks for editable NLA.")
            var layer = try ActionLayer(name:track.string("name"),strips:[])
            if trackFlags & compactFlag != 0 { layer.preferEndingStrip = true }
            for (_,s) in entries {
                let flags = try s.int("flag"), count = try s.float("repeat"), mode = try s.short("blendmode")
                let mixes: [ActionMix] = [.replace,.add,.subtract,.multiply]
                try BlendLimits.check(try s.plainNothingStrip() && mixes.indices.contains(mode) && (rig == nil || mode == 0),
                    "Use enabled action strips with Nothing extrapolation, whole repeats and ordinary fades. Use Replace for bones.")
                let first = try s.float("actstart"), last = try s.float("actend")
                let start = try s.float("start"), end = try s.float("end"), scale = try s.float("scale")
                let sourceStart = try tick(first), sourceEnd = try tick(last)
                // Stretched strips require exact ticks throughout. The
                // original repeat clock applies only to unscaled scene time.
                let repeatClock = upstream
                    ? stretch == nil && count > 1 && Self.matchesRepeatGrid(start:start,end:end,first:first,last:last,scale:scale,count:count)
                        && Self.needsRepeatClock(fps:fps,start:start,end:end,count:count)
                    : flags & Self.compactRepeatClock != 0
                // A non-repeating neighbour must round the shared boundary
                // the same way, even when only one strip repeats.
                let displayBound = upstream || repeatClock || layer.preferEndingStrip == true
                let display = try stretch?.stripBounds(start:start,end:end,first:first,last:last,scale:scale,count:count)
                let from = try tick(display?.start ?? start,displayBound:displayBound)
                let to = try tick(display?.end ?? end,displayBound:displayBound)
                let fadeIn = try tick(s.float("blendin")), fadeOut = try tick(s.float("blendout"))
                try BlendLimits.check(sourceStart < sourceEnd && from < to && (layer.strips.last?.end ?? 0) <= from &&
                    fadeIn+fadeOut <= to-from && scale > 0 && abs(end-start-(last-first)*scale*count) <= max(1e-5,Double(Float(end).ulp)*2),
                    "Invalid or overlapping NLA strip timing.")
                let address = try s.pointer("act"), slot = try s.int("action_slot_handle")
                // A position maps (x,y,z) to (x,z,-y). A per-axis factor
                // multiplies the already converted base, so only permute it.
                // Compact files already encode the native track as a position.
                let multiplier = upstream && mixes[mode] == .multiply
                var source: AnimationClip
                if let known = sources[address], let saved = document.clips[known.clip] {
                    try BlendLimits.check(known.slot == slot,"Use a single slot per NLA action.")
                    guard known.multiplier == multiplier else {
                        throw ExchangeError.unsupportedFeature("Use separate Blender actions for Multiply factors and location values.")
                    }
                    source = saved
                    source.startFrame = min(source.startFrame,Int(first))
                    source.endFrame = max(source.endFrame,Int(last.rounded(.up)))
                } else {
                    let block = try target(address,scope:-1), action = try record(block)
                    try BlendLimits.check(block.code == "AC" && action.layout.name == "bAction" && block.count == 1,
                                          "Invalid NLA action.")
                    let name = try String(action.nested("id").string("name").dropFirst(2))
                    source = AnimationClip(name:name,fps:fps,startFrame:Int(first),endFrame:Int(last.rounded(.up)))
                    let channels = try action.channelBag(handle:slot).array("fcurve_array","FCurve",limit:curvesLeft)
                    curvesLeft -= channels.count
                    var locations = [BlendCurve](), bones = [String:[String:[BlendCurve]]](), seen = Set<String>()
                    let deltaOwner = tracks.count == 1 && entries.count == 1 && mode == 0 ? object : nil
                    for channel in channels {
                        let curve = try channel.readCurve(keysLeft:&keysLeft,deltaOwner:deltaOwner,inStrip:true)
                        try BlendLimits.check(seen.insert(curve.path+String(curve.axis)).inserted,"Duplicate NLA channel.")
                        if rig == nil && curve.path == "location" {
                            try stretch?.checkStripCurve(curve,first:first,last:last,scale:scale)
                            locations.append(curve)
                        } else if rig != nil, let (bone,path) = BlendAxes.element(curve.path,"pose.bones"),
                                  path == "location" || path == "rotation_quaternion" {
                            bones[bone,default:[:]][path,default:[]].append(curve)
                        } else {
                            if let reason = try deltaOwner?.keyedDeltaRefusal(curve.path) {
                                throw ExchangeError.unsupportedFeature(reason)
                            }
                            throw ExchangeError.unsupportedFeature("Use armature pose or object location channels for NLA.")
                        }
                    }
                    if let rig {
                        try object.convertPose(bones,rig:rig,clip:&source,document:&document,budget:&budget)
                        let channelCount = bones.values.reduce(0) { $0 + $1.count }
                        try BlendLimits.check(source.tracks.count == channelCount,"NLA action refers to a missing or connected bone channel.")
                    } else {
                        func convert(_ v: SIMD3<Double>) -> SIMD3<Double> { [v.x,v.z,multiplier ? v.y : -v.y] }
                        guard let keys = try BlendCurve.aligned(locations,fps:fps,place:convert,turn:convert) else {
                            throw ExchangeError.unsupportedFeature("Key all three location axes together for editable NLA.")
                        }
                        try stretch?.checkStripSpeed(keys)
                        source.tracks.append(.init(target:.objectTranslation(id),keyframes:keys))
                    }
                    for track in source.tracks {
                        if let firstKey = track.keyframes.first, let lastKey = track.keyframes.last {
                            let low = source.frame(atTick:firstKey.tick), high = source.frame(atTick:lastKey.tick)
                            try BlendLimits.check(low >= 0 && high <= 1_048_574,"Use NLA action keys inside the supported frame range.")
                            source.startFrame = min(source.startFrame,Int(low))
                            source.endFrame = max(source.endFrame,Int(high.rounded(.up)))
                        }
                    }
                    sources[address] = (slot,source.id,multiplier)
                }
                document.clips[source.id] = source
                var strip = ActionStrip(clip:source,start:from,end:to,repeats:Int(count),reversed:flags & 2048 != 0,
                                        mix:mixes[mode],blendIn:fadeIn,blendOut:fadeOut)
                if repeatClock { strip.repeatFrameRate = fps }
                strip.sourceStart = sourceStart
                strip.sourceEnd = sourceEnd
                if upstream && layer.strips.last?.end == from { layer.preferEndingStrip = true }
                layer.strips.append(strip)
            }
            layers.append(layer)
        }
        clip.action = ActionSettings(layers:layers)
        try clip.validateAction()
        // Blender stores the location evaluated at save time, but Nothing
        // strips blend from zero on each keyed location axis. Object stacks
        // above require all three axes. Compact files store authored rest.
        if rig == nil && layoutDigest == Self.approvedLayout {
            document.objects[id]?.transform.translation = .zero
        }
    }
}
