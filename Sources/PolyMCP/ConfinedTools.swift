/// What a script in the sandbox can use. The tools themselves run in MacPoly,
/// outside the sandbox, so a new tool is refused until somebody adds it here.
enum ConfinedTools {
    /// These work only on the project. Some can also save a file, and then the setting that names it is refused.
    static let allowed = Set("""
        character_studio_bake
        character_studio_keys character_studio_shape
        character_studio_groom
        character_studio_fit
        character_studio_preview character_studio_recipe character_studio_inspect character_studio_add character_studio_edit
        cad_link_finish cad_link_sculpt cad_link_status cad_link_studio
        add_area_light animation_clip animation_create_turntable animation_curves animation_edit animation_markers animation_strips bake_maps camera_create_dolly_zoom_clip camera_create_orbit_ring camera_edit camera_frame_subject
        animal_add animal_moves animal_shape building_add character_add character_dress character_face character_gun character_hair character_hands character_moves character_ruffle character_strap clip_action clip_create composite_graph configure_atmosphere configure_post_process constraint_add
        constraint_add_follow_path constraint_list constraint_remove curve_draw curve_edit detail_bake draw_piece environment_set face_slider_edit fcurve_apply_easing fcurve_set_extrapolation force_field
        game_asset_check game_asset_far_picture game_asset_hollow game_asset_palette game_asset_set game_asset_textures game_set_build game_set_check game_set_looks group_edit
        export_blend
        edge_set_values mesh_open mesh_paint_colors mesh_reshape mesh_simplify object_set_shape object_shatter project_palette surface_edit
        geo_group_create geo_group_edit geo_group_get geo_group_list geo_group_ungroup geo_group_use
        geo_nodes_apply_starter geo_nodes_catalog geo_nodes_clear geo_nodes_create_forest geo_nodes_create_noise_displace
        geo_nodes_create_scatter geo_nodes_edit_fields geo_nodes_edit_graph geo_nodes_get geo_nodes_key_input geo_nodes_realize
        geo_nodes_set_inputs geo_nodes_share geo_nodes_spreadsheet geonodes_add_v95_preset image_add key_set keyframe_insert light_bake light_edit light_layers light_mix material_assign material_create
        material_list_patterns material_nodes_apply_ready material_nodes_catalog material_nodes_edit material_nodes_get
        material_anime material_nodes_remove material_nodes_set material_nodes_update material_ray_portal material_real_size make_realistic material_relief material_vary_copies mesh_auto_repair mesh_bevel mesh_bisect
        mesh_boolean mesh_budget mesh_cut mesh_decimate mesh_extrude mesh_face_sets mesh_groom mesh_inset mesh_inspect mesh_loop_cut mesh_multires mesh_points
        mesh_poke_faces mesh_proportional_transform mesh_quad_remesh mesh_sculpt_filter mesh_sculpt_mask mesh_sculpt_stroke
        mesh_sculpt_trim mesh_select_faces mesh_shrink_fatten mesh_smooth_vertices mesh_subdivide_faces mesh_symmetrize mesh_to_sphere mesh_turn_right_side_out
        mesh_voxel_remesh modifier_add modifier_apply_through modifier_copy modifier_limit modifier_remove modifier_shape motion_cache motion_check motion_to_keys motion_trails move_transfer node_graph_validate object_add_3d_text
        object_add_airship object_add_alloy_wheel object_add_alpine_cable_car object_add_antique_globe object_add_arched_bridge
        object_add_archway object_add_art_deco_skyscraper object_add_astral_portal object_add_atlantis_temple object_add_baroque_carriage
        object_add_battlement_wall object_add_bell_campanile object_add_biplane object_add_boat_hull object_add_bookshelf
        object_add_camera object_add_camera_lens object_add_caravan_tent object_add_castle_tower object_add_celestial_astrolabe
        object_add_ceramic_teapot object_add_chandelier object_add_chess_piece object_add_cliff_island object_add_clock_tower
        object_add_colosseum_arena object_add_concept_supercar object_add_concert_harp object_add_coral_reef object_add_crystal_fountain
        object_add_curve_sweep object_add_cyber_kiosk object_add_cyber_monorail object_add_deep_sea_jellyfish object_add_dutch_windmill
        object_add_eiffel_tower object_add_empty object_add_espresso_machine object_add_fairytale_castle object_add_fantasy_mushroom_tree
        object_add_fireplace object_add_floating_citadel object_add_fluted_column object_add_fountain object_add_galleon object_add_gazebo
        object_add_gear object_add_gemstone object_add_geodesic_dome object_add_gramophone object_add_grand_piano
        object_add_guardian_dragon object_add_hair_fur object_add_harbor_pier object_add_helix object_add_himalayan_stupa
        object_add_holo_billboard_tower object_add_hot_air_balloon object_add_hover_bike object_add_imperial_gate
        object_add_inca_sun_temple object_add_japanese_teahouse object_add_jukebox object_add_katana object_add_lantern_post
        object_add_lathe object_add_light object_add_lighthouse object_add_lunar_rover object_add_mars_habitat object_add_mayan_pyramid
        object_add_mech_walker object_add_mediterranean_villa object_add_midcentury_chair object_add_nordic_hall object_add_obelisk
        object_add_observatory_dome object_add_oriental_palace object_add_overwater_bungalow object_add_pagoda_bridge
        object_add_pagoda_roof object_add_particle_emitter object_add_pendant_lamp object_add_petra_treasury object_add_piano_bench
        object_add_pillar_candle object_add_pipe_organ object_add_planter object_add_primitive object_add_procedural_tree
        object_add_pyramid object_add_retro_rocket object_add_roman_aqueduct object_add_rope_bridge object_add_rose_window
        object_add_rounded_box object_add_royal_crown object_add_sailing_yacht object_add_sakura_tree object_add_satellite
        object_add_snowy_pine object_add_spiral_staircase object_add_spline_curve object_add_steam_locomotive object_add_stone_viaduct
        object_add_streetcar object_add_submersible object_add_suspension_bridge object_add_swiss_chalet object_add_taj_mahal
        object_add_terrain object_add_tiffany_lamp object_add_torii_gate object_add_triumphal_arch object_add_tulip_bed
        object_add_venetian_palazzo object_add_victorian_carousel object_add_victorian_conservatory object_add_viking_longship
        object_add_vintage_camera object_add_vintage_motorcycle object_add_violin object_add_violin_bow object_add_wine_glass
        object_apply_transform object_attach_to_bone object_delete object_duplicate object_make_unique object_paint object_particles object_physics object_rename object_reparent object_rule_set
        object_transform object_wear objects_edit objects_join physics_joint physics_scene physics_simulate physics_simulate_cloth physics_simulate_rigid_bodies
        pose_evaluate render_frame render_multiview_contact_sheet render_pathtraced_contact_sheet rig_add_articulated_character
        rig_add_human rig_add_ik rig_animate rig_bind_automatic_weights rig_bone_relation rig_create_skeleton rig_extrude_bone rig_get_weights rig_paint_weights
        rig_pose_edit rig_pose_joint rig_pose_shape rig_reduce_bones rig_set_weights rig_shape_weights rig_weight_stroke rig_weight_tool scene_add_chess_set scene_align_and_distribute
        scene_align_objects_row scene_align_to_grid scene_arrange scene_analyze_lighting_contrast scene_apply_studio_look scene_audit_materials
        scene_auto_compose_hero_shot scene_auto_light scene_auto_place_on_ground scene_batch_material_replace scene_batch_set_visibility
        scene_blender_parity_report scene_clone_object_grid scene_create_boulevard scene_create_canal_corridor
        scene_create_canyon_corridor scene_create_floating_islands scene_create_hanging_botanical_planters scene_create_lagoon_resort_pier
        scene_create_lantern_garland scene_create_neon_skyline scene_create_pine_forest scene_create_prayer_flag_canopy
        scene_create_reflection_pool scene_create_rim_backdrop_lights scene_create_showcase_pedestal scene_create_stepping_stone_path
        scene_create_studio_backdrop scene_create_terrace_steps scene_diff scene_duplicate_along_line scene_duplicate_radial
        scene_export_camera_presets_json scene_focus_camera_on_object scene_health_audit scene_inspect scene_inspect_material_usage
        scene_mirror_object scene_normalize_scale scene_palette_harmonize scene_print_prep_check scene_purge_unused_materials
        scene_randomize_transforms scene_reference_picture scene_rename_objects_batch scene_replace_object_materials scene_scatter_circle
        scene_scatter_objects scene_set_all_lights_intensity_scale scene_shader_aovs scene_summary_stats scene_v7_grand_showcase_audit
        scene_v8_milestone_report scene_validate scene_volume selection_region selection_transform sculpt_radial_mandala shader_nodes_create_preset shader_nodes_inspect_msl shape_key_add
        shape_key_edit shape_key_set_weight sky_edit studio_stage_scene texture_set uv_edit uv_project uv_smart_unwrap uv_unwrap_and_pack visibility_change volume_bake volume_convert weather
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// These always read or write a file. `asset_library` looks in the artist's other projects, even when it names none,
    /// `scene_examples` checks which local projects are installed, and
    /// `clipboard_use` can bring in what was copied there.
    static let refused = Set("""
        character_studio_export character_studio_open character_studio_save
        cad_link_load cad_link_refresh cad_link_return
        scene_examples
        asset_library clipboard_use collection_export_all compositor_apply_graph deliver_asset_package deliver_shots export_glb export_obj export_stl export_usdz game_asset_export import_fbx import_scene import_stl import_usdz inspect_blend convert_blend match_video
        render_workers render_dispatch render_jobs
        render_aov_passes render_movie render_turntable_mp4 scene_compare_render_modes scene_export_all_formats scene_export_glb_and_usdz
        scene_export_lookboard_contact_sheet scene_export_showcase_bundle scene_export_studio_portfolio_html
        scene_export_turntable_frames_manifest uv_layout_image
        """.split(whereSeparator: \.isWhitespace).map(String.init))
}
