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
