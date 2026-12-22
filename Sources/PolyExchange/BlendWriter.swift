import Foundation
import PolyCore

/// Compact 64-bit block stream. Addresses are deterministic file-local
/// handles. DATA handles are scoped to one ID just as in BlendArchive.
final class BlendWriter {
    typealias Value = BlendSchema.Value
    let plan: BlendSavePlan
    var schema: BlendSchema {
        if !plan.packedImages.isEmpty { return .textured }
        if plan.needsStackSchema { return plan.motion == nil ? .stack : .animatedStack }
        return plan.motion == nil ? .profile : .animated
    }
    var bytes = Data(BlendArchive.header.utf8)
    init(plan: BlendSavePlan) { self.plan = plan }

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
        if let motion = plan.motion {
            for object in plan.objects {
                if let curves = motion.channels[object.id], let address = plan.addresses[object.id] {
                    try action(name:object.name, address:address+32, curves:curves)
                }
            }
        }
        for item in plan.meshes {
            try Task.checkCancellation()
            try mesh(item.mesh, name:item.name, slots:item.slots)
        }
        for mat in plan.materials {
            guard let address = plan.materialAddresses[mat.id] else { throw ExchangeError.invalidInput("Missing Blender material.") }
            let c = mat.baseColorFactor
            var fields: [String:Value] = ["id":try id("MA"+mat.name),"r":.f(c.x),"g":.f(c.y),
                "b":.f(c.z),"a":.f(c.w),"roughness":.f(mat.roughnessFactor),"metallic":.f(mat.metallicFactor)]
            let image = plan.packedBindings[mat.id].flatMap { plan.imageAddresses[$0] }
            if image != nil { fields["nodetree"] = .i(16); fields["use_nodes"] = .i(1) }
            try block("MA","Material",address,fields)
            if let image { try colorTree(mat, owner:address, image:image) }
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
        let render = try schema.record("RenderData",[
            "cfra":.i(start),"sfra":.i(start),"efra":.i(end),"images":.i(100),"framapto":.i(100),"framelen":.f(1),
            "frame_step":.i(1),"size":.i(100),"frs_sec":.i(plan.motion?.clip.fps ?? 24),"xsch":.i(doc.renderSettings.width),
            "ysch":.i(doc.renderSettings.height),"xasp":.f(1),"yasp":.f(1),"frs_sec_base":.f(1),
            "gauss":.f(1),"engine":.str("BLENDER_EEVEE"),"pic":.str("//"),"views":try list(1090),
            "bake":.raw(try schema.record("BakeData",["filepath":.str("//")])),
            "im_format":.raw(try schema.record("ImageFormatData",["imtype":.i(17),"depth":.i(8),
                "planes":.i(32),"quality":.i(90),"compress":.i(15)]))
        ])
        let camera = doc.renderSettings.activeCameraID.flatMap { plan.addresses[$0] } ?? 0
        try block("SC","Scene",1000,["id":try id("SC"+doc.name),"toolsettings":.i(1010),"r":.raw(render),
            "unit":.raw(try schema.record("UnitSettings",["scale_length":.f(1),"system":.i(1),"length_unit":.i(3)])),
            "view_layers":try list(1020),"master_collection":.i(1050),"camera":.i(camera),
            "simulation_frame_start":.i(1),"simulation_frame_end":.i(250)])
        try block("DATA","ToolSettings",1010,["selectmode":.i(1),"uv_selectmode":.i(1),"proportional_size":.f(1)])
        try block("DATA","SceneRenderView",1090,["name":.str("left"),"suffix":.str("_L")])
        let count = plan.objects.count
        try block("DATA","ViewLayer",1020,["name":.str("Main"),"flag":.i(5),
            "object_bases":try list(2000,2000+count-1),"layer_collections":try list(1040),
            "active_collection":.i(1040),"layflag":.i(32767),"passflag":.i(1),"pass_alpha_threshold":.f(0.5)])
        try block("DATA","LayerCollection",1040,["collection":.i(1050),"local_collections_bits":.i(-1)])
        try block("DATA","Collection",1050,["id":try id("GRScene",flag:1024),"owner_id":.i(1000),
            "gobject":try list(10000,10000+count-1),"flag":.i(32),"color_tag":.i(-1)])
        for (i,object) in plan.objects.enumerated() {
            guard let link = plan.addresses[object.id] else { throw ExchangeError.invalidInput("Missing scene object.") }
            try block("DATA","Base",2000+i,["next":.i(i+1 < count ? 2001+i : 0),"prev":.i(i > 0 ? 1999+i : 0),
                "object":.i(link),"flag":.i(214),"flag_from_collection":.i(214),
                "local_view_bits":.i(-1),"local_collections_bits":.i(-1)])
            try block("DATA","CollectionObject",10000+i,["next":.i(i+1 < count ? 10001+i : 0),
                "prev":.i(i > 0 ? 9999+i : 0),"ob":.i(link),"sort_index":.i(-1),"parented_sort_index":.i(-1)])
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
        let modifiers = mesh?.modifiers ?? []
        // Addresses are local to each Object's DATA blocks, above animation
        // and slot arrays. Zero marks both ends of the embedded linked list.
        func linkAt(_ i:Int) -> Int { modifiers.indices.contains(i) ? 128 + i*16 : 0 }
        let identity = (0..<16).map { $0%5 == 0 ? 1.0 : 0.0 }
        let flags = (object.viewportVisible ? 0 : 1) | (object.renderVisible ? 0 : 4)
        let parent = object.parentID.flatMap { plan.addresses[$0] } ?? 0
        let animated = plan.motion?.channels[object.id] != nil
        try block("OB","Object",address,[
            "adt":.i(animated ? 112 : 0),
            "id":try id("OB"+object.name),"type":.i(type),"data":.i(link),"parent":.i(parent),
            "loc":.floats([p.x,-p.z,p.y]),"size":.floats(scale),"dscale":.floats([1,1,1]),
            "quat":.floats([orientation.w,orientation.x,orientation.y,orientation.z]),"dquat":.floats([1,0,0,0]),
            "parentinv":.floats(identity),"constinv":.floats(identity),"flag":.i(2048),"dt":.i(5),
            "duplicator_visibility_flag":.i(3),"base_flag":.i(214),"base_local_view_bits":.i(-1),
            "col":.floats([1,1,1,1]),"restrictflag":.i(flags),"modifiers":try list(linkAt(0),linkAt(modifiers.count - 1)),
            "empty_drawsize":.f(1),"empty_drawtype":.i(2),"totcol":.i(slots),
            "mat":.i(slots == 0 ? 0 : 80),"matbits":.i(slots == 0 ? 0 : 96)])
        if animated {
            try block("DATA","AnimData",112,["action":.i(address+32),"slot_handle":.i(1),
                "slot_name":.str("OB"+object.name),"act_influence":.f(1)])
        }
        if slots > 0 {
            if plan.slotOverrides.contains(object.id), let mesh {
                var links = Data()
                for id in mesh.materialSlots { links.blendInt(id.flatMap { plan.materialAddresses[$0] } ?? 0,8) }
                try raw(links,80)
                try raw(Data(repeating:1,count:slots),96)
            } else {
                try raw(Data(count:slots*8),80)
                try raw(Data(count:slots),96)
            }
        }
        for (i,modifier) in modifiers.enumerated() {
            func base(_ type:Int) throws -> Value {
                try .raw(schema.record("ModifierData",[
                    "next":.i(linkAt(i+1)), "prev":.i(linkAt(i-1)), "type":.i(type),
                    "mode":.i(modifier.enabled ? 3 : 0), "persistent_uid":.i(i+1), "name":.str(modifier.name)]))
            }
            switch modifier.kind {
            case .subdivide(let levels,let viewport,_,let pin):
                try block("DATA","SubsurfModifierData",linkAt(i),["modifier":try base(1),"levels":.i(viewport ?? levels),
                    "renderLevels":.i(levels),"boundary_smooth":.i(pin ? 1 : 0),"quality":.i(3),
                    "flags":.i(0x54),"uv_smooth":.i(4)])
            case .mirror(let axis,let weld,let tolerance,_):
                let bit = axis == .x ? 8 : (axis == .y ? 32 : 16)
                try block("DATA","MirrorModifierData",linkAt(i),["modifier":try base(5),
                    "flag":.i(bit | 64 | (weld ? 0 : 128)), "tolerance":.f(tolerance),
                    "bisect_threshold":.f(0.001), "use_correct_order_on_merge":.i(1)])
            case .array(let count,let offset,_,_):
                try block("DATA","ArrayModifierData",linkAt(i),["modifier":try base(12),
                    "offset":.floats([offset.x,-offset.z,offset.y]), "scale":.floats([1,0,0]),
                    "merge_dist":.f(0.01), "offset_type":.i(1), "count":.i(count)])
            default:
                throw ExchangeError.unsupportedFeature("Apply unsupported modifiers before saving.")
            }
        }
        switch object.kind {
        case .camera(let camera):
            var isOrtho = 0, lens = 36.0, ortho = 6.0
            switch camera.projection {
            case .orthographic(let width): isOrtho = 1; ortho = width
            case .perspective(let mm): lens = mm
            }
            try block("CA","Camera",link,["id":try id("CA"+object.name),"type":.i(isOrtho),"clipsta":.f(camera.nearClip),
                "clipend":.f(camera.farClip),"lens":.f(lens),"ortho_scale":.f(ortho),"sensor_x":.f(36),"sensor_y":.f(24),
                "sensor_fit":.i(1),"drawsize":.f(1)])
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
            let c = light.color
            try block("LA","Lamp",link,["id":try id("LA"+object.name),"type":.i(kind),"energy_new":.f(light.intensity),
                "r":.f(c.x),"g":.f(c.y),"b":.f(c.z),"radius":.f(0.1),"spotsize":.f(angle),"spotblend":.f(blend),
                "area_shape":.i(1),"area_size":.f(width),"area_sizey":.f(height),"sun_angle":.f(0.01),
                "mode":.i(mode),"att_dist":.f(light.range ?? 40),"area_spread":.f(.pi),
                "diff_fac":.f(1),"spec_fac":.f(1),"transmission_fac":.f(1),"volume_fac":.f(1)])
        default: break
        }
    }
}

extension BlendWriter {
    private func packedImage(_ image: ImageResource) throws {
        guard let address = plan.imageAddresses[image.id] else { throw ExchangeError.invalidInput("Missing image address.") }
        let filename = image.sha256 + "." + image.format.fileExtension
        // Never store a source file path. Even the prospective unpack path is
        // relative, single-component and derived from verified image bytes.
        let path = "//" + filename
        let color = try schema.record("ColorManagedColorspaceSettings",["name":.str("sRGB")])
        try block("IM","Image",address,["id":try id("IM"+filename),"name":.str(path),"source":.i(1),
            "seam_margin":.i(8),"packedfile":.i(32),"packedfiles":try list(16),
            "gen_x":.i(image.width),"gen_y":.i(image.height),"aspx":.f(1),"aspy":.f(1),
            "colorspace_settings":.raw(color),"tiles":try list(64),"stereo3d_format":.i(80)])
        try block("DATA","ImagePackedFile",16,["packedfile":.i(32),"tile_number":.i(1001),"filepath":.str(path)])
        try block("DATA","PackedFile",32,["size":.i(image.encodedBytes.count),"data":.i(48)])
        try raw(image.encodedBytes,48)
        try block("DATA","ImageTile",64,["tile_number":.i(1001),"gen_x":.i(image.width),"gen_y":.i(image.height),
            "gen_depth":.i(32),"gen_color":.floats([0,0,0,1])])
        try block("DATA","Stereo3dFormat",80,[:])
    }

    private func colorTree(_ mat: MaterialResource, owner: Int, image: Int) throws {
        // Embedded shader trees use DATA handles scoped to their Material.
        // The image is a separate IM block shared by every referencing tree.
        let texture = 32, shader = 48, output = 64, colorLink = 80, surfaceLink = 96, storage = 112
        let color = 200, base = 300, metal = 320, rough = 340, alpha = 360, bsdf = 400, surface = 500
        try block("DATA","bNodeTree",16,["id":try id("NTShader Nodetree",flag:1024),"owner_id":.i(owner),
            "idname":.str("ShaderNodeTree"),"nodes":try list(texture,output),"links":try list(colorLink,surfaceLink),
            "next_node_identifier_seed":.i(3),"default_group_node_width":.i(140)])
        func node(_ address: Int, _ name: String, _ identifier: String, _ type: Int,
                  _ x: Double, inputs: Value, outputs: Value) throws {
            try block("DATA","bNode",address,["next":.i(address == output ? 0 : address+16),
                "prev":.i(address == texture ? 0 : address-16),"inputs":inputs,"outputs":outputs,
                "identifier":.i(address),"ui_order":.i(address/16-1),"name":.str(name),"idname":.str(identifier),
                "type":.i(type),"flag":.i(address == output ? 65619 : 65539),
                "id":.i(address == texture ? image : 0),"storage":.i(address == texture ? storage : 0),
                "custom1":.i(address == shader ? 4 : 0),"custom2":.i(address == shader ? 6 : 0),
                "location":.floats([x,100]),"locx":.f(x),"locy":.f(100),"width":.f(address == output ? 140 : 240),
                "height":.f(100),"color":.floats([0.608,0.608,0.608])])
        }
        try node(texture,"Image Texture","ShaderNodeTexImage",143,-580,inputs:list(0),outputs:list(color))
        try node(shader,"Principled BSDF","ShaderNodeBsdfPrincipled",193,-240,inputs:list(base,alpha),outputs:list(bsdf))
        try node(output,"Material Output","ShaderNodeOutputMaterial",124,120,inputs:list(surface),outputs:list(0))
        let identity: [Double] = (0..<16).map { $0 % 5 == 0 ? 1 : 0 }
        let mapping = try schema.record("TexMapping",["size":.floats([1,1,1]),"projx":.i(1),"projy":.i(2),
            "projz":.i(3),"mat":.floats(identity),"max":.floats([1,1,1])])
        let adjust = try schema.record("ColorMapping",["bright":.f(1),"contrast":.f(1),
            "saturation":.f(1),"blend_color":.floats([0.8,0.8,0.8])])
        try block("DATA","NodeTexImage",storage,[
            "base":.raw(try schema.record("NodeTexBase",["tex_mapping":.raw(mapping),"color_mapping":.raw(adjust)])),
            "iuser":.raw(try schema.record("ImageUser",["frames":.i(100),"sfra":.i(1)]))])
        // Blender reconstructs unconnected sockets from its type declarations.
        func socket(_ address:Int, _ name:String, type:Int, prev:Int = 0, next:Int = 0,
                    link:Int = 0, value: Double = 0) throws {
            let outgoing = address == color || address == bsdf
            let socketType = type == 2 ? "Color" : (type == 3 ? "Shader" : "FloatFactor")
            try block("DATA","bNodeSocket",address,["prev":.i(prev),"next":.i(next),"name":.str(name),
                "identifier":.str(name),"idname":.str("NodeSocket"+socketType),"type":.i(type),
                "flag":.i(outgoing || link != 0 ? 68 : 64),"limit":.i(outgoing ? 4095 : 1),
                "in_out":.i(outgoing ? 2 : 1),"link":.i(link),"default_value":.i(type == 3 ? 0 : address+1)])
            if type == 2 {
                try block("DATA","bNodeSocketValueRGBA",address+1,["value":.floats([1,1,1,1])])
            } else if type == 0 {
                try block("DATA","bNodeSocketValueFloat",address+1,["subtype":.i(15),"value":.f(value),"max":.f(1)])
            }
        }
        try socket(color,"Color",type:2)
        try socket(base,"Base Color",type:2,next:metal,link:colorLink)
        try socket(metal,"Metallic",type:0,prev:base,next:rough,value:mat.metallicFactor)
        try socket(rough,"Roughness",type:0,prev:metal,next:alpha,value:mat.roughnessFactor)
        try socket(alpha,"Alpha",type:0,prev:rough,value:mat.baseColorFactor.w)
        try socket(bsdf,"BSDF",type:3)
        try socket(surface,"Surface",type:3,link:surfaceLink)
        try block("DATA","bNodeLink",colorLink,["next":.i(surfaceLink),"fromnode":.i(texture),"tonode":.i(shader),
            "fromsock":.i(color),"tosock":.i(base),"flag":.i(2)])
        try block("DATA","bNodeLink",surfaceLink,["prev":.i(colorLink),"fromnode":.i(shader),"tonode":.i(output),
            "fromsock":.i(bsdf),"tosock":.i(surface),"flag":.i(2)])
    }
}
