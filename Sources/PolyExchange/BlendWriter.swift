import Foundation
import PolyCore

/// Compact 64-bit block stream. Addresses are deterministic file-local
/// handles. A DATA handle belongs to the ID block before it: Blender clears its
/// data map after each ID, and BlendArchive refuses duplicates within one ID.
/// Different IDs therefore reuse the same DATA numbers on purpose.
final class BlendWriter {
    typealias Value = BlendSchema.Value
    let plan: BlendSavePlan
    let schema: BlendSchema
    var bytes = Data(BlendArchive.header.utf8)
    init(plan: BlendSavePlan) {
        self.plan = plan
        let owners = plan.motion?.channels.keys
        if plan.hasSolidify { schema = .solidify }
        else if plan.projection?.stack != nil { schema = .editableMotion }
        else if owners?.contains(where: { $0.isLamp }) == true { schema = .lightKeys }
        else { schema = owners?.contains(where: { $0.isLens }) == true ? .zoom : .current }
    }

    func block(_ code:String, _ type:String, _ address:Int, _ values:[String:Value]) throws {
        bytes.append(try schema.block(code,type,address,schema.record(type,values)))
    }

    func raw(_ data:Data, _ address:Int) throws {
        bytes.append(try schema.block("DATA","raw_data",address,data))
    }

    func id(_ name:String, flag:Int = 0) throws -> Value {
        try .raw(schema.record("ID",["name":.str(name),"us":.i(1),"flag":.i(flag)]))
    }

    func list(_ first:Int, _ last:Int? = nil) throws -> Value {
        try .raw(schema.record("ListBase",["first":.i(first),"last":.i(last ?? first)]))
    }

    func encode() throws -> Data {
        try scene()
        for object in plan.objects { try emit(object) }
        for (rig,address,data) in plan.armatures { try armature(rig,object:address,data:data) }
        if let stack = plan.projection?.stack {
            var used = Set<String>()
            for motion in plan.projection?.motions ?? [] {
                guard let address = stack.addresses[motion.clip.id], let curves = motion.channels[stack.owner] else { continue }
                try action(name:BlendAxes.unique(motion.clip.name,&used,limit:240),address:address,
                           curves:curves,slot:plan.title(stack.owner))
            }
        } else if let motion = plan.motion {
            var names = Set<String>()
            for object in plan.objects {
                if let curves = motion.channels[.lamp(object.id)], let address = plan.addresses[object.id] {
                    try action(name:BlendAxes.unique(object.name+" Energy",&names,limit:255),
                               address:address+48,curves:curves,slot:object.name,lamp:true)
                }
                if let curves = motion.channels[.lens(object.id)], let address = plan.addresses[object.id] {
                    try action(name:BlendAxes.unique(object.name+" Lens",&names,limit:255),
                               address:address+48,curves:curves,slot:object.name,camera:true)
                }
                if let curves = motion.channels[.object(object.id)], let address = plan.addresses[object.id] {
                    try action(name:BlendAxes.unique(object.name,&names,limit:255),address:address+32,curves:curves,slot:object.name)
                }
            }
            for (rig,address,_) in plan.armatures {
                guard let curves = motion.channels[.rig(rig.skeleton.id)] else { continue }
                try action(name:BlendAxes.unique(motion.clip.name,&names,limit:255),address:address+32,curves:curves,slot:rig.objectName)
            }
            for item in plan.meshes {
                guard let owner = plan.shapeOwners[item.mesh.meshID], let curves = motion.channels[.shapes(owner)],
                      let address = plan.meshAddresses[item.mesh.meshID] else { continue }
                try action(name:BlendAxes.unique(item.name+" shapes",&names,limit:255),address:address+48,
                           curves:curves,slot:item.name,shapes:true)
            }
        }
        try spareActions()
        for item in plan.meshes {
            try Task.checkCancellation()
            try mesh(item.mesh, name:item.name, slots:item.slots)
        }
        for mat in plan.materials {
            guard let address = plan.materialAddresses[mat.id] else { throw ExchangeError.invalidInput("Missing Blender material.") }
            // The viewport fields repeat the surface for Blender's Solid view.
            let c = mat.baseColorFactor
            var cutoff = 0.5, blended = false
            switch mat.alphaMode {
            case .opaque: break
            case .mask(let value): cutoff = value
            case .blend: blended = true
            }
            try block("MA","Material",address,["id":try id("MA"+mat.name),"r":.f(c.x),"g":.f(c.y),
                "b":.f(c.z),"a":.f(c.w),"roughness":.f(mat.roughnessFactor),"metallic":.f(mat.metallicFactor),
                "nodetree":.i(16),"use_nodes":.i(1),"surface_render_method":.i(blended ? 1 : 0),
                "blend_method":.i(blended ? 5 : 4),"alpha_threshold":.f(cutoff),
                "blend_flag":.i(64 | (mat.doubleSided ? 0 : 4))])
            let maps = plan.surfaceMaps[mat.id] ?? [:]
            try nodeTree(.init(mat,image:{ maps[$0]?.address },uvName:{ maps[$0]?.uv }),owner:address)
        }
        for image in plan.packedImages {
            try Task.checkCancellation()
            try packedImage(image)
        }
        bytes.append(try schema.block("DNA1","raw_data",1_000_000,schema.data))
        bytes.append(try schema.block("ENDB","raw_data",0,Data(),count:0))
        try BlendLimits.check(bytes.count <= BlendLimits.packed)
        return bytes
    }

    private func scene() throws {
        let doc = plan.doc
        var title = Data()
        let start = plan.motion?.clip.startFrame ?? 1
        let end = plan.motion?.clip.endFrame ?? 250
        title.blendInt(start)
        title.blendInt(end)
        title.append(contentsOf:doc.name.utf8)
        title.append(Data(count:264-title.count))
        bytes.append(try schema.block("REND","raw_data",16,title))
        try block("GLOB","FileGlobal",16,[
            "subvstr":.raw(Data("  31".utf8)),"subversion":.i(31),"minversion":.i(503),
            "curscene":.i(1000),"cur_view_layer":.i(1020),"colorspace_scene_linear_name":.str("Linear Rec.709")
        ])
        let render = try schema.record("RenderData",renderDefaults().merging([
            "cfra":.i(start),"sfra":.i(start),"efra":.i(end),"images":.i(100),"framapto":.i(100),"framelen":.f(1),
            "frame_step":.i(1),"size":.i(100),"frs_sec":.i(plan.motion?.clip.fps ?? 24),"xsch":.i(doc.renderSettings.width),
            "ysch":.i(doc.renderSettings.height),"xasp":.f(1),"yasp":.f(1),"frs_sec_base":.f(1),
            "engine":.str("BLENDER_EEVEE"),"pic":.str("//"),"views":try list(1090)
        ]) { $1 })
        let camera = doc.renderSettings.activeCameraID.flatMap { plan.addresses[$0] } ?? 0
        try block("SC","Scene",1000,sceneDefaults().merging(["id":try id("SC"+doc.name),"toolsettings":.i(1010),"r":.raw(render),
            "unit":.raw(try schema.record("UnitSettings",["scale_length":.f(1),"system":.i(1),"length_unit":.i(3),"mass_unit":.i(2),"time_unit":.i(3)])),
            "view_layers":try list(1020),"master_collection":.i(1050),"camera":.i(camera),
            "simulation_frame_start":.i(1),"simulation_frame_end":.i(250)]) { $1 })
        try shutterPoints()
        try block("DATA","ToolSettings",1010,toolDefaults())
        try block("DATA","SceneRenderView",1090,["name":.str("left"),"suffix":.str("_L")])
        let members = plan.objects.compactMap { plan.addresses[$0.id] }+plan.armatures.map { $0.object }
        let count = members.count
        try block("DATA","ViewLayer",1020,layerDefaults().merging(["name":.str("Main"),"flag":.i(5),
            "object_bases":try list(100_000,100_000+count-1),"layer_collections":try list(1040),
            "active_collection":.i(1040),"layflag":.i(32767),"passflag":.i(1),"pass_alpha_threshold":.f(0.5)]) { $1 })
        try block("DATA","LayerCollection",1040,["collection":.i(1050),"local_collections_bits":.i(-1)])
        try block("DATA","Collection",1050,["id":try id("GRScene",flag:1024),"owner_id":.i(1000),
            "gobject":try list(2_000_000,2_000_000+count-1),"flag":.i(32),"color_tag":.i(-1)])
        for (i,link) in members.enumerated() {
            try block("DATA","Base",100_000+i,["next":.i(i+1 < count ? 100_001+i : 0),"prev":.i(i > 0 ? 99_999+i : 0),
                "object":.i(link),"flag":.i(214),"flag_from_collection":.i(214),
                "local_view_bits":.i(-1),"local_collections_bits":.i(-1)])
            try block("DATA","CollectionObject",2_000_000+i,["next":.i(i+1 < count ? 2_000_001+i : 0),
                "prev":.i(i > 0 ? 1_999_999+i : 0),"ob":.i(link),"sort_index":.i(-1),"parented_sort_index":.i(-1)])
        }
    }

    private func emit(_ object: SceneObject) throws {
        guard let address = plan.addresses[object.id] else { throw ExchangeError.invalidInput("Missing Blender object.") }
        let t = try object.transform.normalized()
        let p = t.translation, s = t.scale, q = t.rotation
        let type: Int, link: Int, orientation: Quatd, scale: [Double]
        switch object.kind {
        case .camera,.light:
            type = object.kind.cameraData == nil ? 10 : 11
            link = address+16
            // Blender and MacPoly cameras and lights both point down local -Z.
            orientation = Quatd(axis:[1,0,0],angleRadians:.pi/2)*q
            scale = [s.x,s.y,s.z]
        default:
            type = object.kind.meshData == nil ? 0 : 1
            link = object.kind.meshData.flatMap { plan.meshAddresses[$0.meshID] } ?? 0
            orientation = Quatd(x:q.x,y:-q.z,z:q.y,w:q.w)
            scale = [s.x,s.z,s.y]
        }
        let mesh = object.kind.meshData
        let slots = mesh?.materialSlots.count ?? 0
        // The armature deforms the cage before the editable stack.
        let bones = mesh.flatMap { plan.characters[$0.meshID] }?.armature
        let rig = bones.flatMap { b in plan.armatures.first { $0.rig.skeleton.id == b.skeleton.id } }
        let modifiers = mesh?.modifiers ?? []
        // Addresses are local to each Object's DATA blocks, above animation
        // and slot arrays. Zero marks both ends of the embedded linked list.
        // Slot -1 holds the Armature modifier.
        let stack = (rig == nil ? 0 : -1)..<modifiers.count
        func linkAt(_ i:Int) -> Int { stack.contains(i) ? 144 + i*16 : 0 }
        let limits = object.constraints.compactMap { item in
            BlendConstraintRules.encode(item,optical:object.isOptical,targetOptical:{ plan.doc.objects[$0]?.isOptical == true },
                                        address:{ plan.addresses[$0] })
        }
        let identity = (0..<16).map { $0%5 == 0 ? 1.0 : 0.0 }
        let flags = (object.viewportVisible ? 0 : 1) | (object.renderVisible ? 0 : 4)
        let parent = object.parentID.flatMap { plan.addresses[$0] } ?? 0
        let layeredMotion = plan.projection?.stack
        let layered = layeredMotion?.owner == .object(object.id)
        let animated = layered || plan.motion?.channels[.object(object.id)] != nil
        try block("OB","Object",address,objectDefaults().merging([
            "adt":.i(animated ? 112 : 0),
            "id":try id("OB"+object.name),"type":.i(type),"data":.i(link),"parent":.i(parent),
            "loc":.floats([p.x,-p.z,p.y]),"size":.floats(scale),"dscale":.floats([1,1,1]),
            "quat":.floats([orientation.w,orientation.x,orientation.y,orientation.z]),"dquat":.floats([1,0,0,0]),
            "parentinv":.floats(identity),"constinv":.floats(identity),"flag":.i(2048),"dt":.i(5),
            "duplicator_visibility_flag":.i(3),"base_flag":.i(214),"base_local_view_bits":.i(-1),
            "col":.floats([1,1,1,1]),"restrictflag":.i(flags),"modifiers":try list(linkAt(stack.lowerBound),linkAt(stack.upperBound - 1)),
            "constraints":try list(limits.isEmpty ? 0 : 20_000,limits.isEmpty ? 0 : 20_000+(limits.count-1)*16),
            "empty_drawsize":.f(1),"empty_drawtype":.i(2),"totcol":.i(slots),
            "mat":.i(slots == 0 ? 0 : 80),"matbits":.i(slots == 0 ? 0 : 96)]) { $1 })
        if let layeredMotion, layered { try layeredMotion.write(to:self,slot:object.name) }
        else if animated {
            try block("DATA","AnimData",112,["action":.i(address+32),"slot_handle":.i(1),
                "slot_name":.str("OB"+object.name),"act_influence":.f(1)])
        }
        if slots > 0 {
            if let flags = plan.slotOverrides[object.id], let mesh {
                var links = Data()
                for (id,flag) in zip(mesh.materialSlots,flags) {
                    let address = flag == 0 ? nil : id.flatMap { plan.materialAddresses[$0] }
                    links.blendInt(address ?? 0,8)
                }
                try raw(links,80)
                try raw(flags,96)
            } else {
                try raw(Data(count:slots*8),80)
                try raw(Data(count:slots),96)
            }
        }
        // DATA addresses are scoped to this object block.
        try constraints(limits,first:20_000)
        if let rig, let mesh {
            var used = Set(modifiers.map(\.name))
            let dual = mesh.skinBinding?.useDualQuaternion == true
            try block("DATA","ArmatureModifierData",linkAt(-1),["modifier":.raw(schema.record("ModifierData",[
                "next":.i(linkAt(0)),"type":.i(8),"mode":.i(3),"persistent_uid":.i(modifiers.count+1),
                "name":.str(BlendAxes.unique("Armature",&used))])),"deformflag":.i(dual ? 5 : 1),"object":.i(rig.object)])
        }
        for (i,modifier) in modifiers.enumerated() {
            func base(_ type:Int, editMode:Bool = false) throws -> Value {
                try .raw(schema.record("ModifierData",[
                    "next":.i(linkAt(i+1)), "prev":.i(linkAt(i-1)), "type":.i(type),
                    "mode":.i((modifier.enabled ? 3 : 0) | (editMode ? 4 : 0)), "persistent_uid":.i(i+1), "name":.str(modifier.name)]))
            }
            switch modifier.kind {
            case .solidify(let thickness,let offset,let rim):
                try block("DATA","SolidifyModifierData",linkAt(i),[
                    "modifier":try base(33,editMode:true),"offset":.f(thickness),"offset_fac":.f(offset),
                    "flag":.i(rim ? 1 : 0),"nonmanifold_offset_mode":.i(2),"merge_tolerance":.f(0.0001)])
            case .subdivide(let levels,let viewport,_,let pin):
                try block("DATA","SubsurfModifierData",linkAt(i),["modifier":try base(1),"levels":.i(viewport ?? levels),
                    "renderLevels":.i(levels),"boundary_smooth":.i(pin ? 1 : 0),"quality":.i(3),
                    "flags":.i(0x54),"uv_smooth":.i(4)])
            case .mirror(let axis,let weld,let tolerance,_):
                let bit = axis == .x ? 8 : (axis == .y ? 32 : 16)
                try block("DATA","MirrorModifierData",linkAt(i),["modifier":try base(5),
                    "flag":.i(bit | 64 | (weld ? 0 : 128)), "tolerance":.f(tolerance),
                    "bisect_threshold":.f(0.001), "use_correct_order_on_merge":.i(1)])
            case .array(let count,let offset,_,_,let relative):
                let factor = relative ?? SIMD3(1,0,0)
                let mode = relative == nil ? 1 : (offset == .zero ? 2 : 3)
                try block("DATA","ArrayModifierData",linkAt(i),["modifier":try base(12),
                    "offset":.floats([offset.x,-offset.z,offset.y]), "scale":.floats([factor.x,-factor.z,factor.y]),
                    "merge_dist":.f(0.01), "offset_type":.i(mode), "count":.i(count)])
            default:
                throw ExchangeError.unsupportedFeature("Apply unsupported modifiers before saving.")
            }
        }
        switch object.kind {
        case .camera(let camera):
            var isOrtho = 0, lens = 36.0, ortho = 6.0
            switch camera.projection {
            case .orthographic(let width): isOrtho = 1; ortho = width
            case .perspective(let mm):
                // The file always says 36 mm, so another sensor keeps its field of view through the lens.
                lens = camera.optics.fullFrameFocalLengthMM(mm, aspectRatio: plan.doc.renderSettings.aspectRatio)
            }
            var fields:[String:Value] = ["id":try id("CA"+object.name),"type":.i(isOrtho),"clipsta":.f(camera.nearClip),
                "clipend":.f(camera.farClip),"lens":.f(lens),"ortho_scale":.f(ortho),"sensor_x":.f(36),"sensor_y":.f(24),
                "sensor_fit":.i(1),"drawsize":.f(1)]
            let zoom = plan.motion?.channels[.lens(object.id)] != nil
            if zoom { fields["adt"] = .i(112) }
            try block("CA","Camera",link,fields)
            if zoom {
                try block("DATA","AnimData",112,["action":.i(address+48),"slot_handle":.i(1),
                    "slot_name":.str("CA"+object.name),"act_influence":.f(1)])
            }
        case .light(let light):
            var kind = 0, width = 1.0, height = 1.0, angle = Double.pi/4, blend = 0.0
            switch light.kind {
            case .point: break
            case .directional: kind = 1
            case .spot(let inner,let outer): kind = 2; angle = outer*Double.pi/90; blend = (outer-inner)/max(outer,1e-6)
            case .area(let w,let h): kind = 4; width = w; height = h
            }
            let mode = BlendOptics.normalizeMask | (light.castsShadows ? BlendOptics.shadowMask : 0) |
                       (light.range == nil ? 0 : BlendOptics.rangeMask)
            let peak = max(1, light.effectiveColor.max()), c = light.effectiveColor / peak, shaping = light.shaping
            var fields:[String:Value] = ["id":try id("LA"+object.name),"type":.i(kind),"energy_new":.f(light.effectiveIntensity * peak),
                "r":.f(c.x),"g":.f(c.y),"b":.f(c.z),"radius":.f(shaping.sourceRadius > 0 ? shaping.sourceRadius : 0.1),"spotsize":.f(angle),"spotblend":.f(blend),
                "area_shape":.i(shaping.outline == .ellipse ? 5 : 1),"area_size":.f(width),"area_sizey":.f(height),"sun_angle":.f(shaping.sunAngleDegrees > 0 ? shaping.sunAngleDegrees * .pi / 180 : 0.01),
                "mode":.i(mode),"att_dist":.f(light.range ?? 40),"area_spread":.f(.pi),
                "diff_fac":.f(1),"spec_fac":.f(1),"transmission_fac":.f(1),"volume_fac":.f(1)]
            let animated = plan.motion?.channels[.lamp(object.id)] != nil
            if animated { fields["adt"] = .i(112) }
            try block("LA","Lamp",link,fields)
            if animated {
                try block("DATA","AnimData",112,["action":.i(address+48),"slot_handle":.i(1),
                    "slot_name":.str("LA"+object.name),"act_influence":.f(1)])
            }
        default: break
        }
    }
}
