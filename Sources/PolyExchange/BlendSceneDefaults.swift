import Foundation

/// Blender does not repair zeroed render settings. A missing shutter curve or
/// light probe size crashes Cycles or EEVEE, so a new file states every value
/// that a renderer reads. The numbers are Blender 5.3's factory settings.
enum BlendSceneDefaults {
    static let renderFields = " int:scemode int:mode short:planes rctf:border float:ppm_factor float:ppm_base int:color_mgt_flag float:dither_intensity short:bake_flag short:bake_filter int:stamp short:stamp_font_id float:fg_stamp[4] float:bg_stamp[4] char:seq_prev_type short:simplify_subsurf short:simplify_subsurf_render float:simplify_particles float:simplify_particles_render float:simplify_volumes int:line_thickness_mode float:unit_line_thickness short:anisotropic_filter float:blurfac CurveMapping:mblur_shutter_curve FFMpegCodecData:ffcodecdata int:compositor_device int:compositor_denoise_preview_quality float:time_jump_delta int:time_jump_unit"
    static let bakeFields = " ImageFormatData:im_format short:width short:height short:margin short:flag int:pass_filter char:normal_swizzle[3] char:normal_space char:displacement_space"
    static let imageFields = " char:exr_codec char:exr_flag ColorManagedViewSettings:view_settings ColorManagedDisplaySettings:display_settings"
    static let sceneFields = " View3DCursor:cursor AudioData:audio PhysicsSettings:physics_settings ColorManagedViewSettings:view_settings ColorManagedDisplaySettings:display_settings ColorManagedColorspaceSettings:sequencer_colorspace_settings SceneDisplay:display SceneEEVEE:eevee DisplaySafeAreas:safe_areas SceneGpencil:grease_pencil_settings"
    static let objectFields = " short:trackflag short:upflag float:dupfacesca float:shadow_terminator_geometry_offset bAnimVizSettings:avs"
    static let meshFields = " int8_t:radial_symmetry[3]"
    static let unitFields = " char:mass_unit char:time_unit"
    static let layerFields = " short:cryptomatte_flag short:cryptomatte_levels ViewLayerEEVEE:eevee FreestyleConfig:freestyle_config"
    static let toolFields = " float:vgroup_weight float:doublimit char:uvcalc_flag char:uv_flag float:uvcalc_margin int:uvcalc_iterations float:select_thresh short:autokey_mode char:transform_pivot_point short:snap_mode short:snap_uv_mode short:snap_flag char:snap_transform_mode_flag char:auto_normalize char:multipaint char:weightuser float:snap_angle_increment_3d float:snap_angle_increment_3d_precision"

    static let definitions = [
        ("rctf","float:xmin float:xmax float:ymin float:ymax"),
        ("CurveMapPoint","float:x float:y short:flag short:shorty"),
        ("CurveMap","short:totpoint short:flag float:range float:mintable float:maxtable float:ext_in[2] float:ext_out[2] CurveMapPoint:*curve"),
        ("CurveMapping","int:flag int:cur int:preset rctf:curr rctf:clipr CurveMap:cm[4] float:black[3] float:white[3] float:bwmul[3]"),
        ("View3DCursor","float:location[3] float:rotation_quaternion[4] float:rotation_euler[3] float:rotation_axis[3] float:rotation_angle short:rotation_mode"),
        ("AudioData","int:mixrate float:main float:speed_of_sound float:doppler_factor int:distance_model short:flag float:volume"),
        ("PhysicsSettings","float:gravity[3] int:flag"),
        ("ColorManagedViewSettings","int:flag char:look[64] char:view_transform[64] float:exposure float:gamma float:temperature float:tint"),
        ("ColorManagedDisplaySettings","char:display_device[64]"),
        ("View3DShading","char:type char:prev_type short:flag char:light float:shadow_intensity float:single_color[3] float:xray_alpha float:cavity_valley_factor float:cavity_ridge_factor int:render_pass"),
        ("SceneDisplay","float:light_direction[3] float:shadow_shift float:matcap_ssao_distance float:matcap_ssao_attenuation int:matcap_ssao_samples char:viewport_aa char:render_aa View3DShading:shading"),
        ("DisplaySafeAreas","float:title[2] float:action[2] float:title_center[2] float:action_center[2]"),
        ("SceneGpencil","float:smaa_threshold float:smaa_threshold_render int:aa_samples int:motion_blur_steps"),
        ("bAnimVizSettings","short:path_step short:path_viewflag short:path_bakeflag int:path_sf int:path_ef int:path_bc int:path_ac"),
        ("FreestyleConfig","int:mode float:sphere_radius float:crease_angle"),
        ("FFMpegCodecData","int:audio_bitrate int:audio_mixrate int:audio_channels float:audio_volume int:constant_rate_factor int:custom_constant_rate_factor int:ffmpeg_preset"),
        ("ViewLayerEEVEE","int:render_passes float:ambient_occlusion_distance int:denoising_pass_flags"),
        ("RaytraceEEVEE","float:screen_trace_quality float:screen_trace_thickness float:trace_max_roughness int:resolution_scale int:flag int:denoise_stages float:backface_radiance_scale"),
        ("SceneEEVEE","int:flag int:gi_diffuse_bounces int:gi_cubemap_resolution int:gi_visibility_resolution int:gi_irradiance_pool_size int:taa_samples int:taa_render_samples float:volumetric_start float:volumetric_end int:volumetric_tile_size int:volumetric_samples float:volumetric_sample_distribution int:volumetric_shadow_samples int:volumetric_ray_depth float:gtao_distance float:gtao_focus int:gtao_resolution int:fast_gi_step_count int:fast_gi_ray_count float:gtao_quality float:fast_gi_thickness_near float:bokeh_overblur float:bokeh_max_size float:bokeh_threshold float:bokeh_neighbor_max int:motion_blur_samples int:motion_blur_max int:motion_blur_steps float:motion_blur_shutter float:motion_blur_depth_scale int:shadow_cube_size int:shadow_pool_size int:shadow_ray_count int:shadow_step_count float:shadow_resolution_scale float:clamp_surface_indirect float:direct_light_intensity float:indirect_light_intensity int:ray_tracing_method RaytraceEEVEE:ray_tracing_options float:overscan float:light_threshold")
    ]
}

extension BlendWriter {
    static let shutterCurve = 1100

    func renderDefaults() throws -> [String:Value] {
        let unit = Value.raw(try schema.record("rctf",["xmax":.f(1),"ymax":.f(1)]))
        var maps = try schema.record("CurveMap",["totpoint":.i(3),"flag":.i(1),"range":.f(256),"maxtable":.f(1),
            "ext_in":.floats([-0.707107,-0.707107]),"ext_out":.floats([-0.707107,-0.707107]),"curve":.i(Self.shutterCurve)])
        maps.append(Data(count:maps.count*3))
        let shutter = try schema.record("CurveMapping",["flag":.i(17),"curr":unit,"clipr":unit,"cm":.raw(maps),
            "white":.floats([1,1,1]),"bwmul":.floats([1,1,1])])
        let format = try schema.record("ImageFormatData",["imtype":.i(17),"depth":.i(2),
            "planes":.i(32),"quality":.i(90),"compress":.i(15),"exr_codec":.i(2),"exr_flag":.i(1),
            "view_settings":.raw(try schema.record("ColorManagedViewSettings",["look":.str("None"),
                "view_transform":.str("Standard"),"gamma":.f(1),"temperature":.f(6500),"tint":.f(10)])),
            "display_settings":.raw(try schema.record("ColorManagedDisplaySettings",["display_device":.str("sRGB")]))])
        let movie = try schema.record("FFMpegCodecData",["audio_bitrate":.i(192),"audio_mixrate":.i(48_000),"audio_channels":.i(2),
            "audio_volume":.f(1),"constant_rate_factor":.i(-1),"custom_constant_rate_factor":.i(23),"ffmpeg_preset":.i(10)])
        return ["scemode":.i(4_194_385),"mode":.i(268_435_457),"planes":.i(24),"border":unit,"ppm_factor":.f(72),
            "ppm_base":.f(0.0254),"color_mgt_flag":.i(1),"dither_intensity":.f(1),"gauss":.f(1.5),"bake_flag":.i(1),"bake_filter":.i(16),
            "stamp":.i(1311),"stamp_font_id":.i(12),"fg_stamp":.floats([0.8,0.8,0.8,1]),"bg_stamp":.floats([0,0,0,0.25]),
            "seq_prev_type":.i(3),"simplify_subsurf":.i(6),"simplify_subsurf_render":.i(6),"simplify_particles":.f(1),
            "simplify_particles_render":.f(1),"simplify_volumes":.f(1),"line_thickness_mode":.i(1),"unit_line_thickness":.f(1),
            "anisotropic_filter":.i(2),"blurfac":.f(0.5),"mblur_shutter_curve":.raw(shutter),"ffcodecdata":.raw(movie),"compositor_device":.i(1),
            "compositor_denoise_preview_quality":.i(1),"time_jump_delta":.f(1),"time_jump_unit":.i(1),"im_format":.raw(format),
            "bake":.raw(try schema.record("BakeData",["im_format":.raw(format),"filepath":.str("//"),"width":.i(512),"height":.i(512),
                "margin":.i(16),"flag":.i(1),"pass_filter":.i(-1),"normal_swizzle":.raw(Data([0,1,2])),"normal_space":.i(3),"displacement_space":.i(2)]))]
    }

    func shutterPoints() throws {
        var points = Data()
        for x in [0,0.5,1] { points.append(try schema.record("CurveMapPoint",["x":.f(x),"y":.f(1)])) }
        bytes.append(try schema.block("DATA","CurveMapPoint",Self.shutterCurve,points,count:3))
    }

    func layerDefaults() throws -> [String:Value] {
        try ["cryptomatte_flag":.i(8),"cryptomatte_levels":.i(6),
             "eevee":.raw(schema.record("ViewLayerEEVEE",["ambient_occlusion_distance":.f(10),"denoising_pass_flags":.i(2)])),
             "freestyle_config":.raw(schema.record("FreestyleConfig",["mode":.i(2),"sphere_radius":.f(0.1),"crease_angle":.f(2.346247)]))]
    }

    func objectDefaults() throws -> [String:Value] {
        try ["trackflag":.i(1),"upflag":.i(2),"dupfacesca":.f(1),"shadow_terminator_geometry_offset":.f(0.1),
             "avs":.raw(schema.record("bAnimVizSettings",["path_step":.i(1),"path_viewflag":.i(6),"path_bakeflag":.i(2),
                "path_sf":.i(1),"path_ef":.i(250),"path_bc":.i(10),"path_ac":.i(10)]))]
    }

    func toolDefaults() -> [String:Value] {
        ["selectmode":.i(1),"uv_selectmode":.i(1),"proportional_size":.f(1),"vgroup_weight":.f(1),"doublimit":.f(0.001),
         "uvcalc_flag":.i(5),"uv_flag":.i(1),"uvcalc_margin":.f(0.001),"uvcalc_iterations":.i(10),"select_thresh":.f(0.01),
         "autokey_mode":.i(2),"transform_pivot_point":.i(3),"snap_mode":.i(256),"snap_uv_mode":.i(256),"snap_flag":.i(768),
         "snap_transform_mode_flag":.i(1),"auto_normalize":.i(1),"multipaint":.i(1),"weightuser":.i(1),
         "snap_angle_increment_3d":.f(0.087266),"snap_angle_increment_3d_precision":.f(0.017453)]
    }

    func sceneDefaults() throws -> [String:Value] {
        func nested(_ type: String, _ values: [String:Value]) throws -> Value { .raw(try schema.record(type,values)) }
        return try [
            "safe_areas":nested("DisplaySafeAreas",["title":.floats([0.1,0.05]),"action":.floats([0.035,0.035]),
                "title_center":.floats([0.175,0.05]),"action_center":.floats([0.15,0.05])]),
            "grease_pencil_settings":nested("SceneGpencil",["smaa_threshold":.f(1),"smaa_threshold_render":.f(0.25),
                "aa_samples":.i(8),"motion_blur_steps":.i(8)]),
            "cursor":nested("View3DCursor",["rotation_quaternion":.floats([1,0,0,0]),"rotation_axis":.floats([0,1,0]),"rotation_mode":.i(1)]),
            "audio":nested("AudioData",["mixrate":.i(44_100),"main":.f(1),"speed_of_sound":.f(343.3),"doppler_factor":.f(1),
                "distance_model":.i(2),"volume":.f(1)]),
            "physics_settings":nested("PhysicsSettings",["gravity":.floats([0,0,-9.81]),"flag":.i(1)]),
            "view_settings":nested("ColorManagedViewSettings",["look":.str("None"),"view_transform":.str("AgX"),"gamma":.f(1),
                "temperature":.f(6500),"tint":.f(10)]),
            "display_settings":nested("ColorManagedDisplaySettings",["display_device":.str("sRGB")]),
            "sequencer_colorspace_settings":nested("ColorManagedColorspaceSettings",["name":.str("sRGB")]),
            "display":nested("SceneDisplay",["light_direction":.floats([0.57735,0.57735,0.57735]),"shadow_shift":.f(0.1),
                "matcap_ssao_distance":.f(0.2),"matcap_ssao_attenuation":.f(1),"matcap_ssao_samples":.i(16),"viewport_aa":.i(1),
                "render_aa":.i(8),"shading":nested("View3DShading",["type":.i(3),"prev_type":.i(3),"flag":.i(16),"light":.i(1),
                    "shadow_intensity":.f(0.5),"single_color":.floats([0.8,0.8,0.8]),"xray_alpha":.f(0.5),
                    "cavity_valley_factor":.f(1),"cavity_ridge_factor":.f(1),"render_pass":.i(1)])]),
            "eevee":nested("SceneEEVEE",["flag":.i(286_328_930),"gi_diffuse_bounces":.i(3),"gi_cubemap_resolution":.i(512),
                "gi_visibility_resolution":.i(32),"gi_irradiance_pool_size":.i(16),"taa_samples":.i(16),"taa_render_samples":.i(64),
                "volumetric_start":.f(0.1),"volumetric_end":.f(100),"volumetric_tile_size":.i(8),"volumetric_samples":.i(64),
                "volumetric_sample_distribution":.f(0.8),"volumetric_shadow_samples":.i(16),"volumetric_ray_depth":.i(16),
                "gtao_distance":.f(0.2),"gtao_focus":.f(0.05),"gtao_resolution":.i(2),"fast_gi_step_count":.i(8),
                "fast_gi_ray_count":.i(2),"gtao_quality":.f(0.25),"fast_gi_thickness_near":.f(0.1),"bokeh_overblur":.f(5),
                "bokeh_max_size":.f(100),"bokeh_threshold":.f(1),"bokeh_neighbor_max":.f(10),"motion_blur_samples":.i(8),
                "motion_blur_max":.i(32),"motion_blur_steps":.i(1),"motion_blur_shutter":.f(0.5),"motion_blur_depth_scale":.f(100),
                "shadow_cube_size":.i(512),"shadow_pool_size":.i(512),"shadow_ray_count":.i(1),"shadow_step_count":.i(6),
                "shadow_resolution_scale":.f(1),"clamp_surface_indirect":.f(10),"direct_light_intensity":.f(1),
                "indirect_light_intensity":.f(1),"ray_tracing_method":.i(1),
                "ray_tracing_options":nested("RaytraceEEVEE",["screen_trace_quality":.f(0.25),"screen_trace_thickness":.f(0.1),
                    "trace_max_roughness":.f(0.5),"resolution_scale":.i(2),"flag":.i(3),"denoise_stages":.i(7),
                    "backface_radiance_scale":.f(0.25)]),"overscan":.f(3),"light_threshold":.f(0.01)])
        ]
    }
}
