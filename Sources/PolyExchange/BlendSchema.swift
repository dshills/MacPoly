import Foundation

/// MacPoly's compact SDNA schema. Fields are laid out here in writer order,
/// independent of Blender's in-memory offsets. Missing optional fields are
/// reconstructed by the receiving program. No startup file is embedded.
struct BlendSchema: Sendable {
    private struct Structure: Sendable {
        let index: Int
        let size: Int
        let fields: [String:Range<Int>]
    }
    private let entries: [String:Structure]
    let data: Data
    static let profile = BlendSchema(optics: true)
    static let firstProfile = BlendSchema(optics: false)

    static let animated = BlendSchema(optics: true, animated: true)

    static let stack = BlendSchema(optics: true, stack: true)
    static let animatedStack = BlendSchema(optics: true, animated: true, stack: true)

    // One superset for packed projects, including animated modifier stacks.
    // Earlier scene-only profiles retain their exact DNA bytes.
    static let textured = BlendSchema(optics: true, animated: true, stack: true, textured: true)

    /// The profile for every new file. It adds the complete scene and render
    /// settings that Blender needs. The profiles above stay readable.
    static let current = BlendSchema(optics: true, animated: true, stack: true, textured: true, complete: true)

    /// Sizes are resolved in order, so an embedded structure precedes its owner.
    private static func embeddedFirst(_ source: [(String,String)]) -> [(String,String)] {
        let formats = Dictionary(uniqueKeysWithValues:source)
        var result = [(String,String)](), placed = Set<String>()
        func place(_ name: String) {
            guard let format = formats[name], placed.insert(name).inserted else { return }
            for field in format.split(separator:" ") {
                let parts = field.split(separator:":")
                if !parts[1].hasPrefix("*") { place(String(parts[0])) }
            }
            result.append((name,format))
        }
        for (name,_) in source { place(name) }
        return result
    }

    private init(optics: Bool, animated: Bool = false, stack: Bool = false, textured: Bool = false, complete: Bool = false) {
        var definitions = [
            ("raw_data",""),
            ("ListBase","void:*first void:*last"),
            ("ID","void:*next void:*prev ID:*newid Library:*lib AssetMetaData:*asset_data char:name[258] short:flag int:tag int:us int:session_uid IDOverrideLibrary:*override_library"),
            ("Library","ID:id char:name[1024] Library:*archive_parent_library PackedFile:*packedfile"),
            ("FileGlobal","char:subvstr[4] short:subversion short:minversion short:minsubversion bScreen:*curscreen Scene:*curscene ViewLayer:*cur_view_layer int:fileflags int:globalf char:colorspace_scene_linear_name[64]"),
            ("ToolSettings","float:proportional_size char:selectmode char:uv_selectmode" + (complete ? BlendSceneDefaults.toolFields : "")),
            ("UnitSettings","float:scale_length char:system char:length_unit" + (complete ? BlendSceneDefaults.unitFields : "")),
            ("SceneRenderView","SceneRenderView:*next SceneRenderView:*prev char:name[64] char:suffix[64]"),
            ("BakeData","char:filepath[1024]" + (complete ? BlendSceneDefaults.bakeFields : "")),
            ("ImageFormatData","char:imtype char:depth char:planes char:quality char:compress" + (complete ? BlendSceneDefaults.imageFields : "")),
            ("RenderData","int:cfra int:sfra int:efra int:images int:framapto float:framelen int:frame_step short:size short:frs_sec int:xsch int:ysch float:xasp float:yasp float:frs_sec_base float:gauss char:engine[32] char:pic[1024] ListBase:views BakeData:bake ImageFormatData:im_format" + (complete ? BlendSceneDefaults.renderFields : "")),
            ("Scene","ID:id ToolSettings:*toolsettings RenderData:r UnitSettings:unit ListBase:view_layers Collection:*master_collection Object:*camera int:simulation_frame_start int:simulation_frame_end" + (complete ? BlendSceneDefaults.sceneFields : "")),
            ("ViewLayer","ViewLayer:*next ViewLayer:*prev char:name[64] short:flag ListBase:object_bases ListBase:layer_collections LayerCollection:*active_collection int:layflag int:passflag float:pass_alpha_threshold" + (complete ? BlendSceneDefaults.layerFields : "")),
            ("Base","Base:*next Base:*prev Object:*object short:flag short:flag_from_collection short:local_view_bits short:local_collections_bits"),
            ("LayerCollection","LayerCollection:*next LayerCollection:*prev Collection:*collection short:local_collections_bits"),
            ("Collection","ID:id ID:*owner_id ListBase:gobject ListBase:children uchar:flag int8_t:color_tag"),
            ("CollectionObject","CollectionObject:*next CollectionObject:*prev Object:*ob int:sort_index int:parented_sort_index"),
            ("Attribute","char:*name short:data_type int8_t:domain int8_t:storage_type void:*data"),
            ("AttributeArray","void:*data ImplicitSharingInfoHandle:*sharing_info int64_t:size"),
            ("AttributeStorage","Attribute:*dna_attributes int:dna_attributes_num"),
            ("Mesh","ID:id int:totvert int:totedge int:totpoly int:totloop int:*poly_offset_indices AttributeStorage:attribute_storage int:attributes_active_index float:loc[3] float:size[3] char:texflag char:editflag ushort:flag float:remesh_voxel_size Material:**mat short:totcol char:*active_uv_map_attribute char:*default_uv_map_attribute" + (complete ? BlendSceneDefaults.meshFields : "")),
            ("Object","ID:id short:type ID:*data Object:*parent AnimData:*adt ListBase:constraints ListBase:modifiers float:loc[3] float:size[3] float:dloc[3] float:drot[3] float:dscale[3] float:quat[4] float:dquat[4] float:parentinv[4][4] float:constinv[4][4] short:flag short:rotmode char:dt char:duplicator_visibility_flag short:base_flag short:base_local_view_bits float:col[4] int:restrictflag int:totcol Material:**mat char:*matbits float:empty_drawsize char:empty_drawtype" + (complete ? BlendSceneDefaults.objectFields : "")),
            ("Material","ID:id float:r float:g float:b float:a float:roughness float:metallic bNodeTree:*nodetree" + (textured ? " char:use_nodes" : "")),
            ("Camera","ID:id char:type float:clipsta float:clipend float:lens float:ortho_scale float:sensor_x float:sensor_y" + (optics ? " char:sensor_fit float:drawsize" : "")),
            ("Lamp","ID:id short:type int:mode float:r float:g float:b float:radius float:spotsize float:spotblend short:area_shape float:area_size float:area_sizey float:sun_angle float:energy_new" + (optics ? " float:att_dist float:diff_fac float:spec_fac float:transmission_fac float:volume_fac float:area_spread" : "")),
            ("ModifierData","ModifierData:*next ModifierData:*prev int:type int:mode int:persistent_uid char:name[64]"),
            ("SubsurfModifierData","ModifierData:modifier short:subdivType short:levels short:renderLevels short:uv_smooth short:quality short:boundary_smooth short:flags")
        ]
        if stack {
            definitions += [
                ("MirrorModifierData","ModifierData:modifier short:flag float:tolerance float:bisect_threshold uchar:use_correct_order_on_merge float:uv_offset[2] float:uv_offset_copy[2] Object:*mirror_ob"),
                ("ArrayModifierData","ModifierData:modifier Object:*start_cap Object:*end_cap Object:*curve_ob Object:*offset_ob float:offset[3] float:scale[3] float:merge_dist int:fit_type int:offset_type int:flags int:count float:uv_offset[2]")
            ]
        }
        if animated {
            definitions += [
                ("AnimData","bAction:*action int:slot_handle char:slot_name[258] ListBase:nla_tracks ListBase:drivers short:act_blendmode float:act_influence"),
                ("bAction","ID:id ActionLayer:**layer_array int:layer_array_num ActionSlot:**slot_array int:slot_array_num int:last_slot_handle ActionStripKeyframeData:**strip_keyframe_data_array int:strip_keyframe_data_array_num ListBase:curves int:idroot"),
                ("ActionSlot","char:name[258] short:idtype int:handle int8_t:slot_flags"),
                ("ActionLayer","char:name[64] float:influence uchar:layer_flags int8_t:layer_mix_mode ActionStrip:**strip_array int:strip_array_num"),
                ("ActionStrip","int8_t:strip_type int:data_index float:frame_start float:frame_end float:frame_offset"),
                ("ActionStripKeyframeData","ActionChannelBag:**channelbag_array int:channelbag_array_num"),
                ("ActionChannelBag","int:slot_handle int:fcurve_array_num FCurve:**fcurve_array"),
                ("FCurve","FCurve:*next FCurve:*prev ChannelDriver:*driver ListBase:modifiers BezTriple:*bezt int:totvert int:active_keyframe_index short:flag short:extend int:array_index char:*rna_path int:color_mode"),
                ("BezTriple","float:vec[3][3] char:ipo uchar:h1 uchar:h2 uchar:f1 uchar:f2 uchar:f3")
            ]
        }
        if textured {
            definitions += [
                ("ColorManagedColorspaceSettings","char:name[64]"),
                ("Image","ID:id char:name[1024] short:source short:seam_margin PackedFile:*packedfile ListBase:packedfiles int:gen_x int:gen_y float:aspx float:aspy ColorManagedColorspaceSettings:colorspace_settings ListBase:tiles Stereo3dFormat:*stereo3d_format"),
                ("ImageTile","ImageTile:*next ImageTile:*prev int:tile_number int:gen_x int:gen_y short:gen_depth float:gen_color[4]"),
                ("Stereo3dFormat","short:flag char:display_mode"),
                ("ImagePackedFile","ImagePackedFile:*next ImagePackedFile:*prev PackedFile:*packedfile int:tile_number char:filepath[1024]"),
                ("PackedFile","int:size int:seek void:*data"),
                ("bNodeTree","ID:id ID:*owner_id char:idname[64] int:next_node_identifier_seed ListBase:nodes ListBase:links int:type int:default_group_node_width"),
                ("bNode","bNode:*next bNode:*prev ListBase:inputs ListBase:outputs char:name[64] int:identifier int:flag char:idname[64] short:type short:ui_order short:custom1 short:custom2 ID:*id void:*storage float:location[2] float:width float:height float:locx float:locy float:color[3]"),
                ("bNodeSocket","bNodeSocket:*next bNodeSocket:*prev char:identifier[64] char:name[64] short:type short:flag short:limit short:in_out char:idname[64] void:*default_value bNodeLink:*link"),
                ("bNodeLink","bNodeLink:*next bNodeLink:*prev bNode:*fromnode bNode:*tonode bNodeSocket:*fromsock bNodeSocket:*tosock int:flag"),
                ("bNodeSocketValueRGBA","float:value[4]"),
                ("bNodeSocketValueFloat","int:subtype float:value float:min float:max"),
                ("ImageUser","int:frames int:sfra"),
                ("TexMapping","float:size[3] char:projx char:projy char:projz float:mat[4][4] float:max[3]"),
                ("ColorMapping","float:bright float:contrast float:saturation float:blend_color[3]"),
                ("NodeTexBase","TexMapping:tex_mapping ColorMapping:color_mapping"),
                ("NodeTexImage","NodeTexBase:base ImageUser:iuser int:projection int:interpolation int:extension")
            ]
        }
        if complete { definitions = Self.embeddedFirst(definitions + BlendSceneDefaults.definitions) }
        let primitives = [("char",1),("uchar",1),("short",2),("ushort",2),("int",4),("long",4),("ulong",4),
                          ("float",4),("double",8),("int64_t",8),("uint64_t",8),("void",0),("int8_t",1)]
        var types = primitives.map(\.0) + definitions.map(\.0)
        var lengths = Dictionary(uniqueKeysWithValues: primitives)
        var names = [String](), structures = Data(), layouts = [String:Structure]()
        structures.blendInt(definitions.count,4)
        for (index,definition) in definitions.enumerated() {
            let (name,format) = definition
            var offset = 0, fields = [String:Range<Int>](), members = Data()
            func append(_ type: String, _ declaration: String, _ length: Int) {
                if !names.contains(declaration) { names.append(declaration) }
                if !types.contains(type) { types.append(type) }
                let key = declaration.drop(while:{ $0 == "*" }).prefix(while:{ $0 != "[" })
                fields[String(key)] = offset..<(offset+length)
                offset += length
                members.blendInt(types.firstIndex(of:type)!,2)
                members.blendInt(names.firstIndex(of:declaration)!,2)
            }
            func align(_ boundary: Int) {
                let pad = (boundary-offset%boundary)%boundary
                if pad != 0 { append("char","_p\(offset)[\(pad)]",pad) }
            }
            for field in format.split(separator:" ") {
                let parts = field.split(separator:":")
                let type = String(parts[0]), declaration = String(parts[1])
                let length = declaration.hasPrefix("*") ? 8 : lengths[type]!
                align(min(length,8))
                let size = declaration.split(separator:"[").dropFirst().reduce(length) { $0 * Int($1.dropLast())! }
                append(type,declaration,size)
            }
            align(8)
            lengths[name] = offset
            structures.blendInt(types.firstIndex(of:name)!,2)
            structures.blendInt(fields.count,2)
            structures.append(members)
            layouts[name] = .init(index:index,size:offset,fields:fields)
        }
        var bytes = Data("SDNA".utf8)
        for (tag,strings) in [("NAME",names),("TYPE",types)] {
            bytes.append(contentsOf:tag.utf8)
            bytes.blendInt(strings.count,4)
            for string in strings { bytes.append(contentsOf:string.utf8); bytes.append(0) }
            while bytes.count%4 != 0 { bytes.append(0) }
        }
        bytes.append(contentsOf:"TLEN".utf8)
        for type in types { bytes.blendInt(lengths[type] ?? 0,2) }
        while bytes.count%4 != 0 { bytes.append(0) }
        bytes.append(contentsOf:"STRC".utf8)
        bytes.append(structures)
        entries = layouts
        data = bytes
    }

    enum Value {
        case i(Int), str(String), f(Double), floats([Double]), raw(Data)
    }

    func record(_ type: String, _ values: [String:Value]) throws -> Data {
        guard let layout = entries[type] else { throw ExchangeError.invalidInput("Unknown Blender type.") }
        var result = Data(count:layout.size)
        for (name,value) in values {
            guard let range = layout.fields[name] else { throw ExchangeError.invalidInput("Unknown Blender field \(type).\(name).") }
            var field = Data()
            switch value {
            case .i(let number):
                try BlendLimits.check(range.count <= 8)
                field.blendInt(number,range.count)
            case .str(let text):
                try BlendLimits.check(!text.utf8.contains(0) && text.utf8.count < range.count, "Invalid or overlong \(type).\(name).")
                field.append(contentsOf:text.utf8)
                field.append(Data(count:range.count-field.count))
            case .f(let number): try field.blendFloat(number)
            case .floats(let values): for value in values { try field.blendFloat(value) }
            case .raw(let bytes): field = bytes
            }
            try BlendLimits.check(field.count == range.count,"Incorrect Blender field size.")
            result.replaceSubrange(range,with:field)
        }
        return result
    }

    func block(_ code: String, _ type: String, _ address: Int, _ payload: Data, count: Int = 1) throws -> Data {
        guard let schema = entries[type],code.utf8.count <= 4,
              schema.index == 0 || schema.size*count == payload.count else {
            throw ExchangeError.invalidInput("Incorrect Blender block size.")
        }
        var bytes = Data(code.utf8)
        bytes.append(Data(count:4-bytes.count))
        bytes.blendInt(schema.index,4)
        bytes.blendInt(address,8)
        bytes.blendInt(payload.count,8)
        bytes.blendInt(count,8)
        bytes.append(payload)
        return bytes
    }
}

extension Data {
    mutating func blendInt(_ value: Int, _ size: Int = 4) {
        var word = Int64(value).littleEndian
        Swift.withUnsafeBytes(of:&word) { append(contentsOf:$0.prefix(size)) }
    }

    mutating func blendFloat(_ value: Double) throws {
        let number = Float(value)
        try BlendLimits.check(number.isFinite,"Non-finite Blender coordinate.")
        blendInt(Int(number.bitPattern))
    }
}
