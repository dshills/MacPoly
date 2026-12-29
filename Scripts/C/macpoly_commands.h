/* Written by Scripts/scripting/generate.py from Schemas/scripting-v1.json. Do not edit. */
#ifndef MACPOLY_COMMANDS_H
#define MACPOLY_COMMANDS_H

#ifdef __cplusplus
extern "C" {
#endif

#define MP_PROTOCOL 1
#define MP_BATCH 512 /* The most steps of one mp_batch. */

/* What a script can ask for. */
enum {
    MP_READ_DOCUMENT = 1 << 0,
    MP_EDIT_DOCUMENT = 1 << 1,
    MP_READ_MESH = 1 << 2,
    MP_EDIT_MESH = 1 << 3,
    MP_READ_MATERIAL = 1 << 4,
    MP_EDIT_MATERIAL = 1 << 5,
    MP_READ_MODIFIER = 1 << 6,
    MP_EDIT_MODIFIER = 1 << 7,
    MP_RUN_TOOLS = 1 << 8,
};

/* Mesh operations. */

typedef struct {
    double width;
    mp_integer segments; /* optional */
    mp_number profile; /* optional */
    const char *corner; /* smooth, flat, point, optional */
} mp_bevel_settings;
/* Rounds or cuts off edges. */
void mp_bevel(mp_object object, mp_parts parts, mp_bevel_settings settings);

typedef struct {
    mp_integer twist; /* optional */
    mp_integer cuts; /* optional */
} mp_bridge_settings;
/* Joins two open borders with new faces. */
void mp_bridge(mp_object object, mp_parts parts, mp_bridge_settings settings);

/* Removes seam marks. */
void mp_clear_seam(mp_object object, mp_parts parts);

/* Removes sharp marks. */
void mp_clear_sharp(mp_object object, mp_parts parts);

typedef struct {
    mp_doubles points;
    mp_flag closed; /* optional */
    mp_flag through; /* optional */
    mp_vector direction; /* optional */
} mp_cut_settings;
/* Cuts along points on the surface. */
void mp_cut(mp_object object, mp_cut_settings settings);

/* Deletes parts of the mesh. */
void mp_delete(mp_object object, mp_parts parts);

/* Removes edges and joins the faces beside them. */
void mp_dissolve(mp_object object, mp_parts parts);

/* Removes points and joins the faces around them. */
void mp_dissolve_vertices(mp_object object, mp_parts parts);

typedef struct {
    double distance;
    mp_flag individual; /* optional */
} mp_extrude_settings;
/* Pulls faces out or pushes them in. */
void mp_extrude(mp_object object, mp_parts parts, mp_extrude_settings settings);

/* Closes an open border with a face. */
void mp_fill(mp_object object, mp_parts parts);

/* Turns faces inside out. */
void mp_flip_normals(mp_object object, mp_parts parts);

typedef struct {
    mp_integer span; /* optional */
    mp_integer offset; /* optional */
    mp_flag simple; /* optional */
} mp_grid_fill_settings;
/* Fills one even boundary loop with quads. Span sets the columns (0 fits automatically). Offset turns the grid by edges. Set simple to false for Smooth Boundary Blend. */
void mp_grid_fill(mp_object object, mp_parts parts, mp_grid_fill_settings settings);

typedef struct {
    double thickness;
    mp_number depth; /* optional */
    mp_flag individual; /* optional */
} mp_inset_settings;
/* Makes smaller faces inside faces. Faces that lie in one plane share a border, or each gets its own with individual. */
void mp_inset(mp_object object, mp_parts parts, mp_inset_settings settings);

typedef struct {
    mp_integer count; /* optional */
    mp_number slide; /* optional */
} mp_loop_cut_settings;
/* Adds rings of edges across a strip of faces. */
void mp_loop_cut(mp_object object, mp_parts parts, mp_loop_cut_settings settings);

/* Marks edges as seams for unwrapping. */
void mp_mark_seam(mp_object object, mp_parts parts);

/* Marks edges as sharp. */
void mp_mark_sharp(mp_object object, mp_parts parts);

/* Merges points into one. */
void mp_merge(mp_object object, mp_parts parts);

typedef struct {
    mp_number offset; /* optional */
} mp_poke_settings;
/* Splits faces into triangles around their centers. */
void mp_poke(mp_object object, mp_parts parts, mp_poke_settings settings);

/* Points all faces outward. */
void mp_recalculate_normals(mp_object object, mp_parts parts);

typedef struct {
    double degrees;
    mp_vector axis; /* optional */
    mp_vector pivot; /* optional */
} mp_rotate_settings;
/* Turns part of a mesh, in scene space. */
void mp_rotate(mp_object object, mp_parts parts, mp_rotate_settings settings);

typedef struct {
    mp_vector factors;
    mp_vector pivot; /* optional */
} mp_scale_settings;
/* Scales part of a mesh, in scene space. */
void mp_scale(mp_object object, mp_parts parts, mp_scale_settings settings);

/* Shows faces flat. */
void mp_shade_flat(mp_object object, mp_parts parts);

/* Shows faces smooth. */
void mp_shade_smooth(mp_object object, mp_parts parts);

typedef struct {
    double distance;
} mp_shrink_fatten_settings;
/* Moves points along their normals. */
void mp_shrink_fatten(mp_object object, mp_parts parts, mp_shrink_fatten_settings settings);

typedef struct {
    mp_number factor; /* optional */
    mp_integer iterations; /* optional */
} mp_smooth_settings;
/* Evens out points. */
void mp_smooth(mp_object object, mp_parts parts, mp_smooth_settings settings);

typedef struct {
    mp_number factor; /* optional */
} mp_sphere_settings;
/* Moves points toward a sphere. */
void mp_sphere(mp_object object, mp_parts parts, mp_sphere_settings settings);

typedef struct {
    const char *axis; /* x, y, z, optional */
    mp_number degrees; /* optional */
    mp_integer steps; /* optional */
} mp_spin_settings;
/* Sweeps faces around an axis. */
void mp_spin(mp_object object, mp_parts parts, mp_spin_settings settings);

/* Separates the faces along edges. */
void mp_split(mp_object object, mp_parts parts);

typedef struct {
    mp_integer cuts; /* optional */
} mp_subdivide_settings;
/* Divides faces into smaller ones. */
void mp_subdivide(mp_object object, mp_parts parts, mp_subdivide_settings settings);

typedef struct {
    mp_vector offset;
    mp_vector pivot; /* optional */
} mp_translate_settings;
/* Moves part of a mesh, in scene space. */
void mp_translate(mp_object object, mp_parts parts, mp_translate_settings settings);

/* Splits faces into triangles. */
void mp_triangulate(mp_object object, mp_parts parts);

typedef struct {
    const char *method; /* planar, box, cylindrical, optional */
    mp_number scale; /* optional */
    const char *axis; /* x, y, z, optional */
} mp_uv_project_settings;
/* Projects texture coordinates onto faces. */
void mp_uv_project(mp_object object, mp_parts parts, mp_uv_project_settings settings);

typedef struct {
    mp_number angle_degrees; /* optional */
    mp_integer texture_size; /* optional */
    mp_integer padding_pixels; /* optional */
} mp_uv_unwrap_settings;
/* Unwraps texture coordinates. */
void mp_uv_unwrap(mp_object object, mp_uv_unwrap_settings settings);

typedef struct {
    mp_number distance; /* optional */
} mp_weld_settings;
/* Merges points that are close together. */
void mp_weld(mp_object object, mp_parts parts, mp_weld_settings settings);

typedef struct {
    mp_number width; /* optional */
    mp_integer segments; /* optional */
    mp_number profile; /* optional */
    const char *corner; /* smooth, flat, optional */
} mp_bevel_vertices_settings;
/* Cut the points off, or round them. */
void mp_bevel_vertices(mp_object object, mp_parts parts, mp_bevel_vertices_settings settings);

typedef struct {
    mp_number distance; /* optional */
    mp_integer direction; /* optional */
    mp_flag fill; /* optional */
} mp_rip_settings;
/* Tear the surface open along the edges, or at the points. */
void mp_rip(mp_object object, mp_parts parts, mp_rip_settings settings);

/* Shrink each connected group of edges or faces to one point. */
void mp_collapse(mp_object object, mp_parts parts);

typedef struct {
    mp_flag whole; /* optional */
} mp_delete_loop_settings;
/* Remove edge loops and join the faces on both sides. */
void mp_delete_loop(mp_object object, mp_parts parts, mp_delete_loop_settings settings);

typedef struct {
    mp_number angle; /* optional */
    mp_flag keep_borders; /* optional */
} mp_dissolve_flat_settings;
/* Remove edges and points where the surface is nearly flat. */
void mp_dissolve_flat(mp_object object, mp_parts parts, mp_dissolve_flat_settings settings);

typedef struct {
    mp_number face_angle; /* optional */
    mp_number shape_angle; /* optional */
    mp_flag compare_uvs; /* optional */
    mp_flag compare_colors; /* optional */
    mp_flag compare_seams; /* optional */
    mp_flag compare_sharp; /* optional */
    mp_flag compare_materials; /* optional */
} mp_triangles_to_quads_settings;
/* Pair adjoining triangles into quads. */
void mp_triangles_to_quads(mp_object object, mp_parts parts, mp_triangles_to_quads_settings settings);

typedef struct {
    mp_integer levels; /* optional */
} mp_reduce_subdivision_settings;
/* Undo even subdivision to get a coarser mesh. */
void mp_reduce_subdivision(mp_object object, mp_parts parts, mp_reduce_subdivision_settings settings);

typedef struct {
    mp_number distance; /* optional */
} mp_push_pull_settings;
/* Move the selection the same distance away from its center, or toward it. */
void mp_push_pull(mp_object object, mp_parts parts, mp_push_pull_settings settings);

typedef struct {
    mp_number angle; /* optional */
    const char *axis; /* x, y, z, optional */
    const char *across; /* x, y, z, optional */
} mp_shear_settings;
/* Slant the selection along one axis. */
void mp_shear(mp_object object, mp_parts parts, mp_shear_settings settings);

typedef struct {
    mp_number width; /* optional */
} mp_offset_edge_loops_settings;
/* Add an edge loop on both sides of the edges. */
void mp_offset_edge_loops(mp_object object, mp_parts parts, mp_offset_edge_loops_settings settings);

typedef struct {
    mp_number thickness; /* optional */
} mp_solidify_faces_settings;
/* Turn the faces into a panel with thickness. */
void mp_solidify_faces(mp_object object, mp_parts parts, mp_solidify_faces_settings settings);

typedef struct {
    mp_number width; /* optional */
    mp_number thickness; /* optional */
} mp_wireframe_faces_settings;
/* Turn the faces into bars along their edges. */
void mp_wireframe_faces(mp_object object, mp_parts parts, mp_wireframe_faces_settings settings);

typedef struct {
    const char *keep; /* cut, combine, subtract, keep overlap, optional */
    mp_flag within; /* optional */
    mp_flag separate; /* optional */
} mp_intersect_settings;
/* Cut the faces where they cross the rest of the mesh, or join the two. */
void mp_intersect(mp_object object, mp_parts parts, mp_intersect_settings settings);

/* Modifiers. Settings that are left out use the values MacPoly starts with. */

typedef struct {
    mp_integer count; /* optional */
    mp_vector offset; /* optional */
    mp_vector rotation_degrees; /* optional */
    mp_vector scale; /* optional */
} mp_array_modifier;
/* Repeats the object. */
mp_modifier mp_add_array(mp_object object, mp_array_modifier settings);

typedef struct {
    mp_number width; /* optional */
    mp_integer segments; /* optional */
    const char *filter; /* all, angle, sharp, weight, optional */
    mp_number angle_degrees; /* optional */
    mp_flag points; /* optional */
    mp_number profile; /* optional */
    const char *corner; /* smooth, flat, point, optional */
    mp_flag earlier_corners; /* optional */
} mp_bevel_modifier;
/* Rounds edges or corners. */
mp_modifier mp_add_bevel(mp_object object, mp_bevel_modifier settings);

typedef struct {
    mp_number radius; /* optional */
    mp_integer detail; /* optional */
    mp_integer smoothing; /* optional */
} mp_body_modifier;
/* Builds a round body around the edges. */
mp_modifier mp_add_body(mp_object object, mp_body_modifier settings);

typedef struct {
    const char *target_object;
    const char *boolean_op; /* union, difference, intersection, optional */
} mp_boolean_modifier;
/* Adds, cuts out or keeps the overlap with another object. */
mp_modifier mp_add_boolean(mp_object object, mp_boolean_modifier settings);

typedef struct {
    mp_number progress; /* optional */
    mp_number seconds; /* optional */
    mp_number start; /* optional */
    const char *order; /* rise, scatter, asMade, optional */
    const char *axis; /* x, y, z, optional */
    mp_flag reversed; /* optional */
    mp_flag whole_parts; /* optional */
    mp_integer seed; /* optional */
} mp_build_modifier;
/* Lets the faces appear one after another. */
mp_modifier mp_add_build(mp_object object, mp_build_modifier settings);

typedef struct {
    const char *target_object;
    const char *axis; /* x, y, z, optional */
    mp_number curve_offset; /* optional */
    mp_number roll_degrees; /* optional */
    mp_flag stretch; /* optional */
} mp_curve_modifier;
/* Bends the object along a curve. */
mp_modifier mp_add_curve(mp_object object, mp_curve_modifier settings);

typedef struct {
    const char *target_object;
    const char *axis; /* x, y, z, optional */
    const char *spacing; /* count, distance, fit, optional */
    mp_integer count; /* optional */
    mp_number distance; /* optional */
    mp_number gap; /* optional */
    mp_number curve_offset; /* optional */
    mp_number roll_degrees; /* optional */
} mp_curve_array_modifier;
/* Repeats the object along a curve. */
mp_modifier mp_add_curve_array(mp_object object, mp_curve_array_modifier settings);

typedef struct {
    mp_number ratio; /* optional */
    mp_flag preserve_boundaries; /* optional */
} mp_decimate_modifier;
/* Reduces the number of faces. */
mp_modifier mp_add_decimate(mp_object object, mp_decimate_modifier settings);

typedef struct {
    mp_number strength; /* optional */
    mp_number noise_scale; /* optional */
    mp_integer octaves; /* optional */
    mp_integer seed; /* optional */
} mp_displace_modifier;
/* Roughens the surface with noise. */
mp_modifier mp_add_displace(mp_object object, mp_displace_modifier settings);

typedef struct {
    const char *target_object; /* optional */
    const char *manner; /* surface, cage, object, optional */
    mp_integer smoothing; /* optional */
    mp_number strength; /* optional */
    mp_number reach; /* optional */
    const char *fit; /* optional */
} mp_follow_modifier;
/* Moves with another object, such as clothing with a body. */
mp_modifier mp_add_follow(mp_object object, mp_follow_modifier settings);

/* Leaves out part of the mesh. */
mp_modifier mp_add_hide(mp_object object);

typedef struct {
    const char *axis; /* x, y, z, optional */
    mp_flag weld_center; /* optional */
    mp_number weld_tolerance; /* optional */
    mp_flag bisect; /* optional */
} mp_mirror_modifier;
/* Mirrors the object. */
mp_modifier mp_add_mirror(mp_object object, mp_mirror_modifier settings);

typedef struct {
    const char *source; /* optional */
    mp_number width; /* optional */
    mp_number aspect; /* optional */
    mp_number roll; /* optional */
    mp_integer uv_layer; /* optional */
} mp_project_modifier;
/* Places pictures on the object as a projector would. */
mp_modifier mp_add_project(mp_object object, mp_project_modifier settings);

typedef struct {
    const char *image; /* optional */
    mp_number height; /* optional */
    mp_number level; /* optional */
    mp_number repeats; /* optional */
    const char *direction; /* outward, x, y, z, optional */
    mp_integer uv_layer; /* optional */
} mp_relief_modifier;
/* Raises the surface by the brightness of a picture. */
mp_modifier mp_add_relief(mp_object object, mp_relief_modifier settings);

typedef struct {
    mp_number voxel_size; /* optional */
    mp_integer max_resolution; /* optional */
} mp_remesh_modifier;
/* Rebuilds the surface with even faces. */
mp_modifier mp_add_remesh(mp_object object, mp_remesh_modifier settings);

typedef struct {
    mp_number angle_degrees; /* optional */
    mp_integer steps; /* optional */
    mp_number screw_offset; /* optional */
    const char *axis; /* x, y, z, optional */
} mp_screw_modifier;
/* Sweeps the object around an axis. */
mp_modifier mp_add_screw(mp_object object, mp_screw_modifier settings);

typedef struct {
    const char *target_object;
    const char *axis; /* x, y, z, none, optional */
    mp_flag negative_direction; /* optional */
    mp_flag bidirectional; /* optional */
    mp_number surface_offset; /* optional */
    mp_number max_distance; /* optional */
    mp_number strength; /* optional */
} mp_shrinkwrap_modifier;
/* Pulls the object onto another surface. */
mp_modifier mp_add_shrinkwrap(mp_object object, mp_shrinkwrap_modifier settings);

typedef struct {
    const char *deform_mode; /* twist, bend, taper, optional */
    const char *axis; /* x, y, z, optional */
    mp_number angle_degrees; /* optional */
    mp_number factor; /* optional */
} mp_simple_deform_modifier;
/* Twists, bends or tapers the object. */
mp_modifier mp_add_simple_deform(mp_object object, mp_simple_deform_modifier settings);

typedef struct {
    mp_number factor; /* optional */
    mp_integer iterations; /* optional */
} mp_smooth_modifier;
/* Evens out the surface. */
mp_modifier mp_add_smooth(mp_object object, mp_smooth_modifier settings);

typedef struct {
    mp_number thickness; /* optional */
    mp_number offset; /* optional */
    mp_flag create_rim; /* optional */
} mp_solidify_modifier;
/* Gives thin surfaces a thickness. */
mp_modifier mp_add_solidify(mp_object object, mp_solidify_modifier settings);

typedef struct {
    const char *from_; /* optional */
    const char *to; /* optional */
    const char *axis; /* x, y, z, optional */
    const char *leaving; /* -Z, +Z, +X, -X, +Y, -Y, optional */
    const char *arriving; /* -Z, +Z, +X, -X, +Y, -Y, optional */
    mp_flag stretch; /* optional */
    mp_number bend; /* optional */
    mp_number sag; /* optional */
    mp_number roll; /* optional */
} mp_span_modifier;
/* Bends the object between two others, like a cable. */
mp_modifier mp_add_span(mp_object object, mp_span_modifier settings);

typedef struct {
    mp_integer levels; /* optional */
    mp_integer viewport_levels; /* optional */
    mp_flag preserve_boundaries; /* optional */
    mp_flag pin_boundary_corners; /* optional */
} mp_subdivide_modifier;
/* Makes the surface smooth and round. */
mp_modifier mp_add_subdivide(mp_object object, mp_subdivide_modifier settings);

typedef struct {
    const char *target_object;
    const char *transfer_channel; /* uv, mask, normal, materialSlot, optional */
    mp_number max_distance; /* optional */
} mp_transfer_modifier;
/* Copies surface data from another object. */
mp_modifier mp_add_transfer(mp_object object, mp_transfer_modifier settings);

/* Splits faces into triangles. */
mp_modifier mp_add_triangulate(mp_object object);

typedef struct {
    const char *shape; /* rows, rings, optional */
    const char *up; /* x, y, z, optional */
    const char *center; /* optional */
    mp_number height; /* optional */
    mp_number length; /* optional */
    mp_number speed; /* optional */
    mp_number shift; /* optional */
    mp_number angle; /* optional */
    mp_number fade; /* optional */
} mp_waves_modifier;
/* Makes waves or ripples that move with time. */
mp_modifier mp_add_waves(mp_object object, mp_waves_modifier settings);

typedef struct {
    const char *normal_mode; /* faceArea, cornerAngle, faceAreaAndAngle, optional */
    mp_number normal_weight; /* optional */
    mp_number normal_threshold; /* optional */
    mp_flag keep_sharp; /* optional */
} mp_weighted_normal_modifier;
/* Improves shading on large flat faces. */
mp_modifier mp_add_weighted_normal(mp_object object, mp_weighted_normal_modifier settings);

typedef struct {
    mp_number weld_tolerance; /* optional */
    mp_flag connected_only; /* optional */
} mp_weld_modifier;
/* Merges points that are close together. */
mp_modifier mp_add_weld(mp_object object, mp_weld_modifier settings);

typedef struct {
    mp_number thickness; /* optional */
    mp_flag replace_original; /* optional */
} mp_wireframe_modifier;
/* Turns edges into thin bars. */
mp_modifier mp_add_wireframe(mp_object object, mp_wireframe_modifier settings);

/* Materials. Settings that are left out keep their values. */
typedef struct {
    mp_color base_color; /* optional */
    mp_number metallic; /* optional */
    mp_number roughness; /* optional */
    mp_number normal_scale; /* optional */
    mp_number occlusion_strength; /* optional */
    mp_vector emissive; /* optional */
    mp_flag double_sided; /* optional */
    mp_number clearcoat; /* optional */
    mp_number clearcoat_roughness; /* optional */
    mp_vector sheen_color; /* optional */
    mp_number sheen_roughness; /* optional */
    mp_number transmission; /* optional */
    mp_number ior; /* optional */
    mp_number tint_depth; /* optional */
    mp_number soft_edges; /* optional */
    mp_number dispersion; /* optional */
    mp_number iridescence; /* optional */
    mp_number iridescence_thickness_nm; /* optional */
    const char *surface_pattern; /* optional */
    mp_number pattern_scale; /* optional */
    mp_number subsurface; /* optional */
    mp_vector subsurface_color; /* optional */
    mp_vector skin_radius_mm; /* optional */
    mp_flag skin_mask; /* optional */
    mp_number skin_detail; /* optional */
    const char *alpha_mode; /* opaque, mask, blend, optional */
    mp_number alpha_cutoff; /* optional */
} mp_material_settings;
mp_material mp_add_material(mp_scene *scene, const char *name, mp_material_settings settings);
void mp_change_material(mp_material material, mp_material_settings settings);

/* Lights and cameras are objects. They look at the middle of the scene until mp_look_at points them elsewhere.
   A light is directional, point, spot or area. Pictures use the newest camera. */
typedef struct {
    const char *wrap; /* repeat, clampToEdge, mirroredRepeat, optional */
    const char *filter; /* nearest, linear, optional */
} mp_texture_settings;
typedef struct {
    mp_vector color; /* optional */
    mp_number intensity; /* optional */
    mp_number range; /* optional */
    mp_flag casts_shadows; /* optional */
    mp_number inner_cone; /* optional */
    mp_number outer_cone; /* optional */
    mp_number width; /* optional */
    mp_number height; /* optional */
} mp_light_settings;
typedef struct {
    mp_number focal_length; /* optional */
    mp_number orthographic_width; /* optional */
    mp_number sensor_width; /* optional */
    mp_number sensor_height; /* optional */
    mp_number shift_right; /* optional */
    mp_number shift_up; /* optional */
    mp_number squeeze; /* optional */
    mp_flag blur; /* optional */
    mp_number f_stop; /* optional */
} mp_camera_settings;
mp_object mp_add_light(mp_scene *scene, const char *name, const char *kind, mp_light_settings settings);
mp_object mp_add_camera(mp_scene *scene, const char *name, mp_camera_settings settings);
/* Uses an image of the project as a texture. */
void mp_set_texture(mp_material material, const char *channel, const char *image_id, mp_texture_settings settings);
void mp_change_light(mp_object light, mp_light_settings settings);
void mp_change_camera(mp_object camera, mp_camera_settings settings);

/* Every command by its own name. */

typedef struct {
    mp_texts operations;
    mp_texts properties;
    mp_texts mesh_operations;
    mp_texts modifiers;
    const mp_json *limits;
    const mp_json *geometry;
    mp_texts events;
} mp_capabilities_result;
/* Lists what this build of MacPoly supports. */
mp_capabilities_result mp_cmd_capabilities(mp_scene *scene);

typedef struct {
    mp_integer offset; /* optional */
    mp_integer count; /* optional */
} mp_objects_list_fields;
typedef struct {
    long total;
    const mp_json *objects;
} mp_objects_list_result;
/* Lists the objects in the project, one page at a time. */
mp_objects_list_result mp_cmd_objects_list(mp_scene *scene, mp_objects_list_fields fields);

typedef struct {
    const char *id;
} mp_object_get_fields;
typedef struct {
    const char *id;
    const char *name;
    mp_vector translation;
    mp_quaternion rotation;
    mp_vector degrees;
    mp_vector scale;
    bool visible;
    const char *mesh_id; /* optional */
    const char *parent_id; /* optional */
} mp_object_get_result;
/* Reads one object's name, position, rotation, scale and parent. */
mp_object_get_result mp_cmd_object_get(mp_scene *scene, mp_object_get_fields fields);

typedef struct {
    const char *id;
    const char *mesh_id;
    const char *name;
    const char *primitive; /* cube, plane, sphere, cylinder, cone, torus, circle, geoSphere */
    mp_vector size; /* optional */
} mp_object_add_fields;
typedef struct {
    const char *id;
    const char *mesh_id;
    const char *name;
} mp_object_add_result;
/* Adds a basic shape around its origin. size is its width, height and depth in meters, with the height 0 for a plane or circle. Without it each is 2 m wide, and a cube, sphere, cylinder or cone is 2 m high. A torus is 2.5 m wide and 0.5 m high. */
mp_object_add_result mp_cmd_object_add(mp_scene *scene, mp_object_add_fields fields);

typedef struct {
    const char *id;
    const char *name;
} mp_object_rename_fields;
/* Renames an object. */
void mp_cmd_object_rename(mp_scene *scene, mp_object_rename_fields fields);

typedef struct {
    const char *id;
    mp_vector translation; /* optional */
    mp_quaternion rotation; /* optional */
    mp_vector degrees; /* optional */
    mp_vector scale; /* optional */
} mp_object_transform_fields;
/* Moves, turns or scales an object. Values replace the current ones. degrees turn it around x, y and z, and rotation is a quaternion: give one of them. */
void mp_cmd_object_transform(mp_scene *scene, mp_object_transform_fields fields);

typedef struct {
    const char *id;
    const char *parent_id; /* optional */
    mp_flag preserve_world; /* optional */
} mp_object_parent_fields;
/* Puts an object under a parent, or takes it out when there is no parent. */
void mp_cmd_object_parent(mp_scene *scene, mp_object_parent_fields fields);

typedef struct {
    mp_texts ids;
    bool visible;
} mp_object_visibility_fields;
/* Shows or hides objects in the view. */
void mp_cmd_object_visibility(mp_scene *scene, mp_object_visibility_fields fields);

typedef struct {
    mp_texts ids;
    bool locked;
} mp_object_lock_fields;
/* Locks objects so that they cannot be changed, or unlocks them. */
void mp_cmd_object_lock(mp_scene *scene, mp_object_lock_fields fields);

typedef struct {
    mp_texts ids;
    const char *collection_id;
} mp_object_collection_fields;
/* Moves objects into a collection. */
void mp_cmd_object_collection(mp_scene *scene, mp_object_collection_fields fields);

typedef struct {
    mp_texts ids;
    mp_flag visible; /* optional */
    mp_flag render_visible; /* optional */
    mp_flag locked; /* optional */
    const char *part; /* place, light, camera, optional */
    const char *settings; /* JSON, optional */
} mp_objects_set_fields;
typedef struct {
    mp_texts ids;
    mp_texts skipped;
} mp_objects_set_result;
/* Sets the same values on many objects. Settings that are left out stay as they are on each. Objects without that part are named in skipped. */
mp_objects_set_result mp_cmd_objects_set(mp_scene *scene, mp_objects_set_fields fields);

typedef struct {
    mp_texts ids;
    mp_integer slot; /* optional */
    const char *material_id; /* optional */
    const char *settings; /* JSON, optional */
} mp_objects_material_fields;
typedef struct {
    mp_texts ids;
    mp_texts skipped;
} mp_objects_material_result;
/* Puts a material on many objects, or changes the materials they have. A material changes on every object that uses it. */
mp_objects_material_result mp_cmd_objects_material(mp_scene *scene, mp_objects_material_fields fields);

typedef struct {
    mp_texts ids;
    const char *kind;
    mp_integer index; /* optional */
    mp_flag enabled; /* optional */
    const char *settings; /* JSON, optional */
} mp_objects_modifier_fields;
typedef struct {
    mp_texts ids;
    mp_texts skipped;
} mp_objects_modifier_result;
/* Changes one kind of modifier on many objects. Index counts from 0 among those of that kind. */
mp_objects_modifier_result mp_cmd_objects_modifier(mp_scene *scene, mp_objects_modifier_fields fields);

typedef struct {
    mp_texts ids; /* optional */
    mp_texts collection_i_ds; /* optional */
    const char *place; /* before, after, inside */
    const char *to_object_id; /* optional */
    const char *to_collection_id; /* optional */
} mp_scene_arrange_fields;
/* Orders, groups and parents rows of the scene list: before or after another row, or inside a collection or object. Nothing moves in the scene. */
void mp_cmd_scene_arrange(mp_scene *scene, mp_scene_arrange_fields fields);

typedef struct {
    mp_texts ids;
} mp_object_remove_fields;
/* Deletes objects and keeps their children. */
void mp_cmd_object_remove(mp_scene *scene, mp_object_remove_fields fields);

typedef struct {
    mp_integer offset; /* optional */
    mp_integer count; /* optional */
} mp_collections_list_fields;
typedef struct {
    long total;
    const mp_json *collections;
} mp_collections_list_result;
/* Lists the collections in the project, one page at a time. */
mp_collections_list_result mp_cmd_collections_list(mp_scene *scene, mp_collections_list_fields fields);

typedef struct {
    const char *collection_id;
    const char *name;
    const char *parent_collection_id; /* optional */
} mp_collection_add_fields;
typedef struct {
    const char *collection_id;
    const char *name;
} mp_collection_add_result;
/* Adds a collection, inside another one if you name it. */
mp_collection_add_result mp_cmd_collection_add(mp_scene *scene, mp_collection_add_fields fields);

typedef struct {
    const char *collection_id;
    const char *name; /* optional */
    const char *parent_collection_id; /* optional */
    mp_flag visible; /* optional */
    mp_flag render_visible; /* optional */
    mp_flag locked; /* optional */
} mp_collection_set_fields;
/* Renames, moves, shows, hides or locks a collection. */
void mp_cmd_collection_set(mp_scene *scene, mp_collection_set_fields fields);

typedef struct {
    mp_texts ids;
} mp_selection_get_result;
/* Lists the selected objects. The last one is active. */
mp_selection_get_result mp_cmd_selection_get(mp_scene *scene);

typedef struct {
    mp_texts ids;
} mp_selection_set_fields;
typedef struct {
    long count;
} mp_selection_set_result;
/* Selects objects. The last one becomes active. */
mp_selection_set_result mp_cmd_selection_set(mp_scene *scene, mp_selection_set_fields fields);

typedef struct {
    const char *id;
    const char *property; /* translation.x, translation.y, translation.z, scale.x, scale.y, scale.z */
} mp_property_get_fields;
typedef struct {
    double value;
} mp_property_get_result;
/* Reads one number, such as translation.x. */
mp_property_get_result mp_cmd_property_get(mp_scene *scene, mp_property_get_fields fields);

typedef struct {
    const char *id;
    const char *property; /* translation.x, translation.y, translation.z, scale.x, scale.y, scale.z */
    double value;
} mp_property_set_fields;
typedef struct {
    double value;
} mp_property_set_result;
/* Sets one number, such as translation.x. */
mp_property_set_result mp_cmd_property_set(mp_scene *scene, mp_property_set_fields fields);

typedef struct {
    const char *id;
    mp_texts include; /* optional */
} mp_mesh_read_fields;
typedef struct {
    const char *mesh_id;
    mp_doubles positions;
    mp_uints counts;
    mp_uints indices;
    mp_floats uvs; /* optional */
    mp_floats colors; /* optional */
    mp_uints materials; /* optional */
    mp_uints edges; /* optional */
    mp_uints edge_flags; /* optional */
} mp_mesh_read_result;
/* Reads the geometry of an object. */
mp_mesh_read_result mp_cmd_mesh_read(mp_scene *scene, mp_mesh_read_fields fields);

typedef struct {
    const char *id;
    const char *mesh_id;
    const char *name;
    mp_doubles positions;
    mp_uints counts;
    mp_uints indices;
    mp_floats uvs; /* optional */
    mp_floats colors; /* optional */
    mp_uints materials; /* optional */
} mp_mesh_add_fields;
typedef struct {
    const char *id;
    const char *mesh_id;
    const char *name;
} mp_mesh_add_result;
/* Adds an object with its own geometry. */
mp_mesh_add_result mp_cmd_mesh_add(mp_scene *scene, mp_mesh_add_fields fields);

typedef struct {
    const char *id;
    mp_doubles positions;
    mp_uints counts;
    mp_uints indices;
    mp_floats uvs; /* optional */
    mp_floats colors; /* optional */
    mp_uints materials; /* optional */
} mp_mesh_replace_fields;
typedef struct {
    long vertex_count;
    long edge_count;
    long face_count;
} mp_mesh_replace_result;
/* Replaces the geometry of an object. */
mp_mesh_replace_result mp_cmd_mesh_replace(mp_scene *scene, mp_mesh_replace_fields fields);

typedef struct {
    const char *id;
    mp_doubles positions;
} mp_mesh_positions_fields;
/* Moves the points of a mesh without changing its faces. */
void mp_cmd_mesh_positions(mp_scene *scene, mp_mesh_positions_fields fields);

typedef struct {
    const char *id;
    const char *operation;
    const char *part; /* optional */
    mp_integers vertices; /* optional */
    mp_integers edges; /* optional */
    mp_integers faces; /* optional */
    const char *target; /* all, result, optional */
    const char *settings; /* JSON, optional */
} mp_mesh_edit_fields;
typedef struct {
    long vertex_count;
    long edge_count;
    long face_count;
    long result_count;
} mp_mesh_edit_result;
/* Runs one mesh operation, such as extrude or bevel, on part of a mesh. Pick the part in words with part. Which part, in words: top, bottom, left, right, front, back or sides, also with rim, as in "top rim". "vertical edges", "sharp edges", "open edges", "edges between top and sides", "faces facing up", "upper half", "above 80%", "material Oak", "group Lip", "bone Head", "near Handle within 0.02". Join with and, narrow with on, leave out with except. Front is +Z in the object's own axes. */
mp_mesh_edit_result mp_cmd_mesh_edit(mp_scene *scene, mp_mesh_edit_fields fields);

typedef struct {
    const char *id;
    long triangles;
    mp_texts protect; /* optional */
    mp_number protection; /* optional */
    mp_flag symmetric; /* optional */
} mp_mesh_reduce_fields;
typedef struct {
    long vertex_count;
    long edge_count;
    long face_count;
    long triangles;
    long before;
    mp_texts notes;
} mp_mesh_reduce_result;
/* Brings a mesh down to a number of triangles and keeps its outline, maps, materials and bone weights. */
mp_mesh_reduce_result mp_cmd_mesh_reduce(mp_scene *scene, mp_mesh_reduce_fields fields);

typedef struct {
    const char *id;
} mp_mesh_layers_fields;
typedef struct {
    const mp_json *uv;
    const mp_json *color;
} mp_mesh_layers_result;
/* Lists the UV maps and color layers of a mesh. */
mp_mesh_layers_result mp_cmd_mesh_layers(mp_scene *scene, mp_mesh_layers_fields fields);

typedef struct {
    const char *id;
    const char *layer; /* uv, color */
    const char *name;
} mp_mesh_add_layer_fields;
typedef struct {
    long layer_id;
} mp_mesh_add_layer_result;
/* Adds a UV map or color layer and makes it the one to edit. A UV map starts as a copy of the present one. */
mp_mesh_add_layer_result mp_cmd_mesh_add_layer(mp_scene *scene, mp_mesh_add_layer_fields fields);

typedef struct {
    const char *id;
    const char *layer; /* uv, color */
    long layer_id;
    const char *name; /* optional */
    mp_integer index; /* optional */
    mp_flag active; /* optional */
    mp_flag render; /* optional */
} mp_mesh_set_layer_fields;
/* Renames or moves a UV map or color layer, or makes it the one to edit or to render. */
void mp_cmd_mesh_set_layer(mp_scene *scene, mp_mesh_set_layer_fields fields);

typedef struct {
    const char *id;
    const char *layer; /* uv, color */
    long layer_id;
} mp_mesh_remove_layer_fields;
/* Removes a UV map or color layer. */
void mp_cmd_mesh_remove_layer(mp_scene *scene, mp_mesh_remove_layer_fields fields);

typedef struct {
    const char *id;
    mp_doubles positions;
    double radius;
    mp_vector color; /* optional */
    mp_number strength; /* optional */
    mp_number hardness; /* optional */
    const char *mode; /* paint, erase, smooth, optional */
    mp_flag whole_faces; /* optional */
    mp_flag mirror; /* optional */
    mp_integers faces; /* optional */
    const char *palette_color; /* optional */
} mp_mesh_paint_colors_fields;
typedef struct {
    long corners;
} mp_mesh_paint_colors_result;
/* Paints the colors that a mesh carries itself, along a line of places on its surface in world meters. No image or UV map is needed. Colors are linear. paletteColor names a color of the palette instead. wholeFaces gives each face one flat color. */
mp_mesh_paint_colors_result mp_cmd_mesh_paint_colors(mp_scene *scene, mp_mesh_paint_colors_fields fields);

typedef struct {
    const char *id;
    mp_vector color;
    mp_integers faces; /* optional */
} mp_mesh_fill_colors_fields;
/* Fills a mesh, or some of its faces, with one linear color. */
void mp_cmd_mesh_fill_colors(mp_scene *scene, mp_mesh_fill_colors_fields fields);

typedef struct {
    const char *id;
} mp_physics_refine_fields;
typedef struct {
    long faces;
} mp_physics_refine_result;
/* Splits the faces of cloth or a soft body that has too few to bend. */
mp_physics_refine_result mp_cmd_physics_refine(mp_scene *scene, mp_physics_refine_fields fields);

typedef struct {
    const char *id;
    const char *name;
    const char *kind; /* directional, point, spot, area */
    mp_vector translation; /* optional */
    mp_vector look_at; /* optional */
    const char *settings; /* JSON, optional */
} mp_light_add_fields;
typedef struct {
    const char *id;
    const char *name;
} mp_light_add_result;
/* Adds a light. The strength of a directional light is in lux and starts at 5. A point light starts at 50 and a spot at 80, in candela. An area light starts at 18, and is 2 m by 1.5 m. */
mp_light_add_result mp_cmd_light_add(mp_scene *scene, mp_light_add_fields fields);

typedef struct {
    const char *id;
    const char *settings; /* JSON */
} mp_light_set_fields;
/* Changes a light. Settings that are left out stay as they are. */
void mp_cmd_light_set(mp_scene *scene, mp_light_set_fields fields);

typedef struct {
    const char *id;
    const char *name;
    mp_vector translation; /* optional */
    mp_vector look_at; /* optional */
    mp_flag active; /* optional */
    const char *settings; /* JSON, optional */
} mp_camera_add_fields;
typedef struct {
    const char *id;
    const char *name;
} mp_camera_add_result;
/* Adds a camera. Pictures use it from then on, unless active is false. */
mp_camera_add_result mp_cmd_camera_add(mp_scene *scene, mp_camera_add_fields fields);

typedef struct {
    const char *id;
    mp_flag active; /* optional */
    const char *settings; /* JSON, optional */
} mp_camera_set_fields;
/* Changes a camera, or makes it the one that pictures use. Settings that are left out stay as they are. */
void mp_cmd_camera_set(mp_scene *scene, mp_camera_set_fields fields);

typedef struct {
    const char *id;
    mp_vector look_at;
} mp_object_look_at_fields;
/* Points a light or a camera at a place. Other objects turn the side to it that faces away from you in the front view. */
void mp_cmd_object_look_at(mp_scene *scene, mp_object_look_at_fields fields);

typedef struct {
    const char *id;
    const char *name;
    const char *kind; /* smoke, fire, fog */
    mp_vector translation; /* optional */
    const char *settings; /* JSON, optional */
} mp_volume_add_fields;
typedef struct {
    const char *id;
    const char *name;
} mp_volume_add_result;
/* Adds a box of smoke, fire or fog, on the ground unless you place it. Fog shows at once. Smoke and fire need an emitter and the tool volume_bake. */
mp_volume_add_result mp_cmd_volume_add(mp_scene *scene, mp_volume_add_fields fields);

typedef struct {
    const char *id;
    const char *kind; /* smoke, fire, fog, optional */
    mp_texts keep; /* optional */
    const char *settings; /* JSON, optional */
} mp_volume_set_fields;
/* Changes smoke, fire or fog. Settings that are left out stay as they are. With a new size, keep names sides of the box that stay in place. */
void mp_cmd_volume_set(mp_scene *scene, mp_volume_set_fields fields);

typedef struct {
    const char *id;
    const char *source_id;
    mp_flag enabled; /* optional */
    const char *settings; /* JSON, optional */
} mp_volume_emitter_fields;
/* Lets a mesh give off smoke or fire, or changes how it does. */
void mp_cmd_volume_emitter(mp_scene *scene, mp_volume_emitter_fields fields);

typedef struct {
    const char *id;
    const char *source_id;
    mp_flag enabled; /* optional */
} mp_volume_obstacle_fields;
/* Lets smoke or fire flow around a mesh. */
void mp_cmd_volume_obstacle(mp_scene *scene, mp_volume_obstacle_fields fields);

typedef struct {
    const char *id;
    const char *source_id;
} mp_volume_remove_source_fields;
/* Takes a mesh out of the emitters and obstacles of smoke or fire. */
void mp_cmd_volume_remove_source(mp_scene *scene, mp_volume_remove_source_fields fields);

typedef struct {
    const char *id;
    const char *starter; /* sparks, droplets, snow, bubbles, embers, burst, optional */
    const char *settings; /* JSON, optional */
} mp_particles_set_fields;
/* Lets a mesh give off particles, or changes them. A starter sets everything at once, and settings change it further. */
void mp_cmd_particles_set(mp_scene *scene, mp_particles_set_fields fields);

typedef struct {
    const char *id;
} mp_particles_remove_fields;
/* Stops a mesh from giving off particles. */
void mp_cmd_particles_remove(mp_scene *scene, mp_particles_remove_fields fields);

typedef struct {
    const char *id;
    const char *name;
    const char *kind; /* wind, vortex, attraction, turbulence */
    const char *near_id; /* optional */
    const char *settings; /* JSON, optional */
} mp_force_add_fields;
typedef struct {
    const char *id;
} mp_force_add_result;
/* Adds wind, a vortex, an attraction or turbulence. With nearID it stands beside that object, and wind blows toward it. */
mp_force_add_result mp_cmd_force_add(mp_scene *scene, mp_force_add_fields fields);

typedef struct {
    const char *id;
    const char *kind; /* wind, vortex, attraction, turbulence, optional */
    const char *settings; /* JSON, optional */
} mp_force_set_fields;
/* Changes a force, or turns an empty object into one. */
void mp_cmd_force_set(mp_scene *scene, mp_force_set_fields fields);

typedef struct {
    const char *id;
} mp_force_remove_fields;
/* Makes a force a plain empty object again. */
void mp_cmd_force_remove(mp_scene *scene, mp_force_remove_fields fields);

typedef struct {
    const char *id;
    const char *settings; /* JSON, optional */
} mp_shatter_break__fields;
typedef struct {
    mp_texts pieces;
    double mass;
    mp_number strength; /* optional */
    mp_number needed_strength; /* optional */
    const char *warning; /* optional */
} mp_shatter_break__result;
/* Breaks a closed mesh into solid pieces that are ready for physics, and hides the original. */
mp_shatter_break__result mp_cmd_shatter_break_(mp_scene *scene, mp_shatter_break__fields fields);

typedef struct {
    const char *id;
    const char *settings; /* JSON */
} mp_shatter_set_fields;
/* Changes the strength or the mass of shattered pieces that hold together. Name a piece or the original. */
void mp_cmd_shatter_set(mp_scene *scene, mp_shatter_set_fields fields);

typedef struct {
    const char *id;
} mp_shatter_restore_fields;
typedef struct {
    const char *id;
} mp_shatter_restore_result;
/* Deletes the pieces and brings the original back as it was. */
mp_shatter_restore_result mp_cmd_shatter_restore(mp_scene *scene, mp_shatter_restore_fields fields);

typedef struct {
    const mp_json *rigs;
} mp_rigs_list_result;
/* Lists the armatures in the project. */
mp_rigs_list_result mp_cmd_rigs_list(mp_scene *scene);

typedef struct {
    mp_texts ids;
    const char *skeleton_id;
    const char *bone_id;
    const char *place; /* keep, bone, hand, optional */
    const char *clip_id; /* optional */
    mp_integer frame; /* optional */
} mp_object_attach_to_bone_fields;
typedef struct {
    mp_texts notes;
} mp_object_attach_to_bone_result;
/* Puts objects on a bone, such as a sword in a hand. They stay where they are, move onto the bone when place is bone, or go into the closed hand when place is hand. */
mp_object_attach_to_bone_result mp_cmd_object_attach_to_bone(mp_scene *scene, mp_object_attach_to_bone_fields fields);

typedef struct {
    mp_texts ids;
    const char *skeleton_id;
    const char *bone_id;
    const char *place; /* keep, bone, hand, optional */
    const char *clip_id; /* optional */
    mp_integer frame; /* optional */
} mp_object_pick_up_fields;
typedef struct {
    mp_texts notes;
} mp_object_pick_up_result;
/* Lets a bone take objects from a frame on. */
mp_object_pick_up_result mp_cmd_object_pick_up(mp_scene *scene, mp_object_pick_up_fields fields);

typedef struct {
    mp_texts ids;
    const char *clip_id; /* optional */
    mp_integer frame; /* optional */
} mp_object_let_go_fields;
typedef struct {
    mp_texts notes;
} mp_object_let_go_result;
/* Lets go of objects from a frame on. They stay where they are at that frame. */
mp_object_let_go_result mp_cmd_object_let_go(mp_scene *scene, mp_object_let_go_fields fields);

typedef struct {
    mp_texts ids;
    const char *clip_id; /* optional */
    mp_integer frame; /* optional */
} mp_object_detach_from_bone_fields;
typedef struct {
    mp_texts notes;
} mp_object_detach_from_bone_result;
/* Takes objects off their bone for the whole animation, and leaves them where they are at the frame. */
mp_object_detach_from_bone_result mp_cmd_object_detach_from_bone(mp_scene *scene, mp_object_detach_from_bone_fields fields);

typedef struct {
    const char *skeleton_id;
} mp_rig_get_fields;
typedef struct {
    const char *name;
    const mp_json *bones;
    const mp_json *groups;
    const mp_json *poses;
    const mp_json *ik;
    const mp_json *shapes;
} mp_rig_get_result;
/* Lists the bones, bone groups, saved poses, IK chains and driven shapes of an armature. */
mp_rig_get_result mp_cmd_rig_get(mp_scene *scene, mp_rig_get_fields fields);

typedef struct {
    const char *skeleton_id;
} mp_rig_remove_fields;
/* Deletes an armature. Meshes bound to it keep their shape. */
void mp_cmd_rig_remove(mp_scene *scene, mp_rig_remove_fields fields);

typedef struct {
    const char *skeleton_id;
    const char *bone_id;
    bool locked;
} mp_rig_lock_bone_fields;
/* Protects the weights of a bone from changes, or frees them. */
void mp_cmd_rig_lock_bone(mp_scene *scene, mp_rig_lock_bone_fields fields);

typedef struct {
    const char *id;
} mp_rig_get_weights_fields;
typedef struct {
    const char *skeleton_id;
    mp_texts bones;
    mp_uints joints;
    mp_floats weights;
    mp_uints more_joints; /* optional */
    mp_floats more_weights; /* optional */
} mp_rig_get_weights_result;
/* Reads which bones move each point of a mesh. joints and weights hold four numbers for each point, in the order of mesh.read, and joints counts the bones from 0. When points follow more than four bones, moreJoints and moreWeights hold four more numbers for each point. */
mp_rig_get_weights_result mp_cmd_rig_get_weights(mp_scene *scene, mp_rig_get_weights_fields fields);

typedef struct {
    const char *id;
    const char *skeleton_id;
    mp_texts bones;
    mp_uints joints;
    mp_floats weights;
    mp_uints more_joints; /* optional */
    mp_floats more_weights; /* optional */
    mp_uints indices; /* optional */
} mp_rig_set_weights_fields;
typedef struct {
    long changed;
} mp_rig_set_weights_result;
/* Sets exact weights in the form that rig.getWeights gives. indices names some points, counted from 0, and the others keep theirs. Without it there are weights for every point. moreJoints and moreWeights are for points with five to eight bones, and leaving them out gives each point up to four. */
mp_rig_set_weights_result mp_cmd_rig_set_weights(mp_scene *scene, mp_rig_set_weights_fields fields);

typedef struct {
    const char *skeleton_id;
    mp_texts bones;
    mp_integer count; /* optional */
} mp_rig_reduce_bones_fields;
typedef struct {
    long before;
    long after;
    long points;
    const mp_json *removed;
    const mp_json *shift; /* optional */
    mp_texts notes;
    const char *summary;
} mp_rig_reduce_bones_result;
/* Takes bones away for a game, in one undo step. What they pulled on goes to the bones around them that move most alike, and every clip keeps its look. Without count, all the bones that are named go. With count, at most that many of them stay, and MacPoly removes the ones that show the least. shift says how far the surface moves at most, in meters, and is missing when no clip moves the armature. Bones that a goal, a grip or an attached object needs are refused. */
mp_rig_reduce_bones_result mp_cmd_rig_reduce_bones(mp_scene *scene, mp_rig_reduce_bones_fields fields);

typedef struct {
    const char *skeleton_id;
    const char *bone_id;
    const char *parent_bone_id; /* optional */
} mp_rig_parent_bone_fields;
/* Puts a bone under another bone without moving it. Leave parentBoneID out for a root bone. */
void mp_cmd_rig_parent_bone(mp_scene *scene, mp_rig_parent_bone_fields fields);

typedef struct {
    const char *skeleton_id;
    const char *bone_id;
} mp_rig_mirror_bone_fields;
typedef struct {
    const mp_json *bones;
} mp_rig_mirror_bone_result;
/* Copies a bone and those below it to the other side. */
mp_rig_mirror_bone_result mp_cmd_rig_mirror_bone(mp_scene *scene, mp_rig_mirror_bone_fields fields);

typedef struct {
    const char *skeleton_id;
    const char *operation; /* add, update, remove, ready, colors, showAll, optional */
    const char *group_id; /* optional */
    const char *name; /* optional */
    mp_texts bones; /* optional */
    const char *group_color; /* blue, teal, violet, yellow, red, gray, none, optional */
    mp_flag visible; /* optional */
} mp_rig_group_fields;
typedef struct {
    const mp_json *groups;
} mp_rig_group_result;
/* Changes the groups that color and hide bones for the person who poses. ready adds groups for body, arms, legs and more next to the ones that are there, colors gives groups their colors while none has one, showAll shows every bone, and add, update and remove work on one group. bones replaces what is in the group. Hidden bones keep working. */
mp_rig_group_result mp_cmd_rig_group(mp_scene *scene, mp_rig_group_fields fields);

typedef struct {
    const char *skeleton_id;
    const char *pose_id;
} mp_rig_remove_pose_fields;
/* Deletes a saved pose. */
void mp_cmd_rig_remove_pose(mp_scene *scene, mp_rig_remove_pose_fields fields);

typedef struct {
    const char *skeleton_id;
    const char *ik_id;
    mp_number value; /* optional */
} mp_rig_match_ik_fields;
/* Hands bones over to IK (value 1) or back to their own turns (value 0) without a jump. */
void mp_cmd_rig_match_ik(mp_scene *scene, mp_rig_match_ik_fields fields);

typedef struct {
    const char *skeleton_id;
    const char *ik_id;
} mp_rig_remove_ik_fields;
/* Removes an IK chain. */
void mp_cmd_rig_remove_ik(mp_scene *scene, mp_rig_remove_ik_fields fields);

typedef struct {
    const char *skeleton_id;
    const char *id;
    const char *shape_key_id;
    const char *bone_id; /* optional */
    mp_quaternion rotation; /* optional */
    mp_number falloff_degrees; /* optional */
    mp_number value; /* optional */
    mp_flag enabled; /* optional */
} mp_rig_drive_shape_fields;
/* Lets the turn of a bone bring in a shape. Without a rotation, the bone's present pose brings it in fully. Set enabled to false to stop. */
void mp_cmd_rig_drive_shape(mp_scene *scene, mp_rig_drive_shape_fields fields);

typedef struct {
    const char *id;
    const char *skeleton_id;
    const char *name;
    const char *build; /* hero, tall, small, stocky, realistic, optional */
    mp_number height; /* optional */
    mp_number head; /* optional */
    mp_number legs; /* optional */
    mp_number width; /* optional */
    const char *detail; /* lowPoly, medium, high, highest, optional */
    const char *face_style; /* natural, anime, optional */
    mp_color skin; /* optional */
    mp_color hair; /* optional */
    mp_color top; /* optional */
    mp_color bottom; /* optional */
    mp_color shoes; /* optional */
    mp_color eyes; /* optional */
    mp_color lips; /* optional */
    mp_color belt; /* optional */
    mp_color eye_whites; /* optional */
    mp_color pupils; /* optional */
    mp_color brows; /* optional */
    mp_color mouth; /* optional */
    mp_color nails; /* optional */
    const char *hands; /* full, simple, optional */
    mp_number hand_size; /* optional */
    mp_number finger_length; /* optional */
    mp_number finger_thickness; /* optional */
    mp_number knuckles; /* optional */
    mp_number nail_length; /* optional */
    mp_flag expressions; /* optional */
    mp_flag blinks; /* optional */
    mp_vector translation; /* optional */
    mp_number turn_degrees; /* optional */
    mp_texts moves; /* optional */
    const char *style; /* natural, bouncy, heavy, optional */
    mp_number speed; /* optional */
    mp_integer fps; /* optional */
} mp_character_add_fields;
typedef struct {
    const char *id;
    const char *name;
    const char *skeleton_id;
    const mp_json *clips;
    mp_texts expressions;
    const mp_json *grip; /* optional */
    const mp_json *gun_grip; /* optional */
} mp_character_add_result;
/* Adds a character with bones, weights, colors and ready moves. Its feet stay flat and do not slide. The detail goes from lowPoly, about 820 triangles, to highest, with separate fingers and about 250,000. The face gets shape keys with the names of ARKit, such as eyeBlinkLeft and jawOpen, unless expressions is false, and blinks by itself unless blinks is false. The faceStyle anime gives a drawn face on a grown-up body, which character.face can shape. From medium detail on, hands is full, with a bone for every finger joint, unless you choose simple. Colors are linear. */
mp_character_add_result mp_cmd_character_add(mp_scene *scene, mp_character_add_fields fields);

typedef struct {
    const char *id;
    const char *skeleton_id;
    const char *style; /* optional */
    const char *finish; /* locks, cards, strands, optional */
    mp_number length; /* optional */
    mp_number volume; /* optional */
    mp_number parting; /* optional */
    mp_number curl; /* optional */
    mp_number mess; /* optional */
    mp_number density; /* optional */
    mp_integer seed; /* optional */
    mp_color color; /* optional */
    const char *layers; /* JSON, optional */
    const char *picture; /* JSON, optional */
    mp_number swing; /* optional */
    mp_number stiffness; /* optional */
    mp_number over_eyes; /* optional */
    mp_number shine_height; /* optional */
    mp_number shine_strength; /* optional */
    mp_number darkness; /* optional */
    mp_color ribbon_color; /* optional */
} mp_character_hair_fields;
typedef struct {
    const char *id;
    long triangles;
    const mp_json *layers; /* optional */
    mp_number swing; /* optional */
    mp_number stiffness; /* optional */
    mp_number over_eyes; /* optional */
    mp_number shine_height; /* optional */
    mp_number shine_strength; /* optional */
    mp_number darkness; /* optional */
} mp_character_hair_result;
/* Gives a character hair that follows its head and goes out to games with it, or changes hair that this command made. Use the ID of that hair to change it. Leave out what should stay. Locks are solid and suit low-poly characters, cards are strips with a picture of strands, and strands are fine hairs for pictures, which games do not get. Color is linear. twin_braids, flowing, layered, high_ponytail, ribbon_braids are drawn in layers of pointed locks and braids. The reply lists their layers, and layers changes them: {name, rename, like, remove, kind: locks, braid or bow, guides, traced, mirrored, ribbon, seed, locks, length, width, thickness, taper, fold, smoothing, bend, twist, curl, split, strays, spread, bunch, mess, depth, gaps, shine, plaits, lines, roundness, tuft}. A new name makes a layer from guides, or from the layer named in like. Braids and long locks get bones of their own. swing goes from 0, fixed to the head, to 1, and stiffness from 0, loose, to 1, springy. overEyes is how much of the eyes the hair may cover: at 0 every lock ends above them or bends around them, also on a head with other eyes, and 1 lets it fall as drawn. A new drawn style has 0.3. shineHeight is how high the band of light runs, from 0 over the fringe to 1 near the top, shineStrength how bright it is, from 0 like the hair to 1 white, and darkness how dark gaps, roots and undersides are, from 0 like the hair to 1 black. The band is as wide as shine says in each layer, and gaps opens dark gaps between its locks. ribbonColor colors the ribbons. Drawn hair starts with clean tones and ink lines, which material settings can change. A guide is a list of points [x, y, z] from root to tip. 1 is the height of the head, 0 its middle, x goes to its left, y up and z to the face. To draw hair after a picture, say in picture where its head stands: {center: [x, y] in pixels from the upper left corner, size: pixels from chin to crown, turn, nod, lean in degrees}. Then traced takes lines over the picture instead of guides, with points [x, y], [x, y, lift] or [x, y, lift, depth]. They lie lift over the skin, 0.1 unless given, or at a depth toward whoever looks, counted from the middle of the head, for hair that hangs free. locks: How many locks follow each guide. length: How long the hair is, as a share of its guides. 1 ends where they end. On a bow, sets the length of the tails. width: Half the width of a lock or braid, or the size of a bow. 1 is the height of the head. thickness: How thick a lock, braid or bow loop is. 1 is the height of the head. taper: 0 stays wide and closes in a short point, 1 narrows all the way. fold: Soften the bow loops, deepen the pleats and let one tail fall farther. smoothing: Round the turns of a lock and add detail along its curve. 0 follows the original guide. The root and tip stay in place. bend: How far a lock swings to one side and back on its way. twist: How often a lock turns around itself. A braid turns its front to one side instead: 0.25 is a quarter turn. curl: 0 is straight, 1 winds in ringlets. split: Into how many points the tip of a lock divides. strays: Fine strands that leave each guide and go their own way. spread: How far the locks of a guide lie apart at the root. bunch: How far the locks of a guide come together at the tip. mess: How far the locks differ in length and place. depth: How much of the hair takes the darker tone: roots, undersides and locks below others. gaps: How wide the dark gaps between locks are. They begin wide at the root and run out toward the tip. shine: How tall the band of light across the locks is. 0 leaves it out. plaits: How often the strands of a braid cross. lines: How densely fine drawn lines run along each strand of a braid. They add no triangles. roundness: How round the links of a braid are. 0 takes the fewest triangles, for games, and 1 is for pictures from close by. tuft: How long the loose end of a braid is. 1 is the height of the head. */
mp_character_hair_result mp_cmd_character_hair(mp_scene *scene, mp_character_hair_fields fields);

typedef struct {
    const char *id;
    const char *preset; /* classic, fighter, gentle, resolute, defiant, atelier, optional */
    const char *settings; /* JSON, optional */
    const char *look; /* calm, smirk, fierce, optional */
    mp_number amount; /* optional */
    mp_flag reset; /* optional */
} mp_character_face_fields;
typedef struct {
    const char *id;
    const char *look;
    const mp_json *settings;
} mp_character_face_result;
/* Shapes the face of a character that was added with faceStyle anime, or gives it a look. Changes made by hand stay. Each setting goes from -1 to 1, and 0 is the plain style. The settings are faceLength, faceWidth, jaw, chin, cheeks, definition, eyeWidth, eyeHeight, eyeTilt, eyeSpacing, eyeLevel, upperLid, lashes, lashTips, lowerLashes, iris, highlight, browHeight, browTilt, browArch, browThickness, noseSize, noseLevel, noseShade, mouthWidth, mouthLevel, lips, lipColor, blush. A preset is a face to start from, and the settings change it further. What is not named stays, unless reset or a preset is given. The amount of a look goes from 0 to 1. */
mp_character_face_result mp_cmd_character_face(mp_scene *scene, mp_character_face_fields fields);

typedef struct {
    const char *id;
    mp_flag enabled; /* optional */
} mp_character_blink_fields;
typedef struct {
    const char *id;
    bool enabled;
} mp_character_blink_result;
/* Lets a face blink by itself about every four seconds, or stops it with enabled set to false. The mesh needs a shape that closes the eyes, with blink in its name. New characters blink already. */
mp_character_blink_result mp_cmd_character_blink(mp_scene *scene, mp_character_blink_fields fields);

typedef struct {
    const char *id;
    const char *skeleton_id;
    const char *place; /* waist, neck, sleeves, wrists, optional */
    const char *settings; /* JSON, optional */
} mp_character_ruffle_fields;
typedef struct {
    const char *id;
    long triangles;
} mp_character_ruffle_result;
/* Gathers cloth into folds around a character: a layered skirt at the waist, a frilled collar at the neck, puffed sleeves, or cuffs at the wrists. It fits every body and its clothes, and moves with the bones. Put clothes on first. Use the ID of a ruffle to change it, and leave out what should stay. Settings: style (layeredSkirt, cardSkirt, overskirt, heavyCloth, coatTails, collar, sleeves, cuffs, a finished look to begin with), layers (1 to 8), length (0.3 to 2), fullness (1.1 to 4), depth (0 to 1), evenness (0 to 1), flare (0 to 1), rise (0 to 0.8), opening (0 to 0.92), points (0 to 1), facing (-180 to 180), slit (0 to 0.9), spread (0.15 to 1), top (0.15 to 0.8), start (-0.5 to 3), lift (0 to 1), swirl (-1 to 1), gathers (0 to 1), creases (0 to 1), waves (0 to 1), laceDepth (0.2 to 1.5), bloomersLength (0.8 to 1.9), tails (0 to 0.9), border (0 to 1), over (0 to 9), swing (0 to 1), stiffness (0 to 1), symbolSize (0.5 to 1.4), symbolRows (0 to 1), edge (plain, folded, lace), print (none, cardSuits, trim, dots, stripes, checks), symbols (texts such as heart 1 -20 0.5 0.8 for the symbol, its tier, angle, height and size), stitches (true or false), bloomers (true or false, short ones under a skirt that keep hips and upper thighs covered), color and trim (linear red, green, blue), seed, and triangles as a limit, where 0 takes it away. */
mp_character_ruffle_result mp_cmd_character_ruffle(mp_scene *scene, mp_character_ruffle_fields fields);

typedef struct {
    const char *skeleton_id;
    const char *side; /* left, right, both, optional */
    const char *pose; /* rest, relaxed, open, fist, point, hip, hold, pinch, optional */
    const char *toward; /* rest, relaxed, open, fist, point, hip, hold, pinch, optional */
    mp_number amount; /* optional */
    mp_number curl; /* optional */
    mp_number spread; /* optional */
    mp_number thumb; /* optional */
    const char *grip_id; /* optional */
    const char *grasp; /* auto, around, pinch, between, optional */
    mp_flag wrist; /* optional */
    const char *clip_id; /* optional */
    mp_integer frame; /* optional */
} mp_character_hands_fields;
typedef struct {
    const mp_json *touching;
    mp_texts clips;
    mp_texts notes;
} mp_character_hands_result;
/* Poses the fingers of a character with full hands, or closes them around the object gripID until each finger touches it. pose is blended with toward by amount, from 0 to 1. curl, spread and thumb go on top, from -1 to 1. Without a clip the pose holds in the still pose and in every clip that moves these fingers. With a clip and a frame it sets one key. With gripID the palm goes to the object first: what a hand carries settles into it and keeps its direction, and to anything else the hand moves with its arm. The pose hip lays the palm on the side of the waist, in the clip, or in the still pose without one. wrist false moves only the fingers. grasp says how to hold gripID: pinch between the tips of thumb and index finger, between with index and middle finger, around with the whole hand, or auto, which pinches what is thinner than about a centimeter. With a pinch, curl and spread move only the free fingers. */
mp_character_hands_result mp_cmd_character_hands(mp_scene *scene, mp_character_hands_fields fields);

typedef struct {
    const char *skeleton_id;
    const char *outfit; /* everyday, explorer, rider, winter, optional */
    mp_texts pieces; /* optional */
    mp_texts take_off; /* optional */
    mp_number looseness; /* optional */
    mp_number length; /* optional */
    mp_number sleeves; /* optional */
    const char *boot_shape; /* soft, heeled, optional */
    const char *shirt_shape; /* plain, blouse, optional */
    mp_color color; /* optional */
    mp_color trim; /* optional */
    mp_integer triangles; /* optional */
    mp_flag replace; /* optional */
} mp_character_dress_fields;
typedef struct {
    const mp_json *pieces;
    long triangles;
} mp_character_dress_result;
/* Dresses a character in clothes that fit its body, bend with it and go out to games with it. Name an outfit, or pieces: trousers, shirt, boots, jacket, hat, gloves. What it wears already stays on, unless replace is true. The settings change the pieces that are named, or all it wears. bootShape heeled gives boots a block heel, a slim ankle and a worn toe. shirtShape blouse gives a shirt a tucked hem and gathered button front. Colors are linear. */
mp_character_dress_result mp_cmd_character_dress(mp_scene *scene, mp_character_dress_fields fields);

typedef struct {
    const char *skeleton_id;
    const char *id; /* optional */
    const char *strap_set; /* corset, shoulders, belt, thigh, cuffs, bracers, boots, optional */
    const char *strap; /* JSON, optional */
    mp_flag remove; /* optional */
} mp_character_strap_fields;
typedef struct {
    const mp_json *straps;
    long triangles;
} mp_character_strap_result;
/* Puts belts, straps, cuffs and boot lacing on a character, over its clothes. They bend with it and go out to games with it. Dress it first. strapSet adds a ready set. strap adds one strap, or changes the one that id names; an unused id becomes the new strap's. What is left out stays. remove takes off that strap, or all. strap is {name, form, part, height, span, sweep, tilt, lean, turn, points, closed, width, thickness, edge, overlap, holes, stitched, eyelets, bow, panels, dip, fittings, leather, metal, thread, detail}. form is strap or lacing or corset or sole. part is neck, chest, waist, hips, corset, left_upper_arm, right_upper_arm, left_forearm, right_forearm, left_shoulder, right_shoulder, left_foot, right_foot, left_thigh, right_thigh, left_shin, right_shin. height goes from 0 to 1 up the part. span 0 goes around the part, and more goes up along it, which a lacing needs. Over a shoulder, span is how far down both ends reach. sweep 360 closes, and fewer degrees leave a strap open around turn. A corset has panels, and dip is how far its lower edge comes to a point in front. The width of a corset or a sole is its height. turn is where it closes, in degrees from the front toward the left. Sizes are in meters. fittings are {kind, place, size, count, spacing}, with place from 0 to 1 along the strap and kind buckle, loop, rivet, ring, pouch, vial, key, watch, tail. Colors look like #6b4a2f. Each hanging piece turns on a bone of its own, named under hooks. */
mp_character_strap_result mp_cmd_character_strap(mp_scene *scene, mp_character_strap_fields fields);

typedef struct {
    const char *skeleton_id;
    const char *name; /* optional */
    mp_texts moves; /* optional */
    const char *style; /* natural, bouncy, heavy, optional */
    mp_number speed; /* optional */
    mp_integer fps; /* optional */
    mp_flag replace; /* optional */
} mp_character_moves_fields;
typedef struct {
    const mp_json *clips;
    const mp_json *grip; /* optional */
    const mp_json *gun_grip; /* optional */
} mp_character_moves_result;
/* Gives an armature of a person ready moves, worked out for its own legs: idle, walk, run, jump, attack, frontFlip, backFlip, sideFlip, wave, nod, shakeHead, point, cheer, sitDown, talk, dance, swordReady, swordSlash, twoHandReady, twoHandChop, bowReady, bowShot, staffReady, staffStrike, shoulderCarry, carryWalk, rifleReady, rifleAim, rifleFire, rifleReload, rifleRun, pistolReady, pistolAim, pistolFire, pistolReload, pistolRun. Leave moves out for the first five. The clip of sitDown stays seated, and its seat is how high a chair has to be and how far behind, in meters. Weapon moves also return the grip: where a handle goes in the right hand. Gun moves return gunGrip: how the gun lies in the hand and where its parts are, in meters. */
mp_character_moves_result mp_cmd_character_moves(mp_scene *scene, mp_character_moves_fields fields);

typedef struct {
    const char *skeleton_id;
    mp_texts ids;
    const char *gun; /* rifle, pistol */
    mp_texts moves; /* optional */
    const char *style; /* natural, bouncy, heavy, optional */
    mp_number speed; /* optional */
    mp_integer fps; /* optional */
    mp_flag replace; /* optional */
} mp_character_gun_fields;
typedef struct {
    const char *gun_id;
    const char *bolt_id;
    const char *magazine_id;
    bool is_new;
    mp_texts hidden;
    const mp_json *clips;
} mp_character_gun_result;
/* Makes a rifle or a pistol that fits a character, puts it in its right hand and writes its moves: ready, aim, fire, reload and run. The bolt or slide and the magazine move in the clips. Give three new IDs: for the gun, its bolt or slide, and its magazine. A gun of this kind in the hand is used again, and a gun of the other kind is hidden. */
mp_character_gun_result mp_cmd_character_gun(mp_scene *scene, mp_character_gun_fields fields);

typedef struct {
    const char *id;
    const char *skeleton_id;
    const char *name;
    const char *animal; /* dog, horse, deer, optional */
    mp_number height; /* optional */
    mp_number length; /* optional */
    mp_number legs; /* optional */
    mp_number neck; /* optional */
    mp_number neck_angle; /* optional */
    mp_number head; /* optional */
    mp_number head_angle; /* optional */
    mp_number snout; /* optional */
    mp_number ears; /* optional */
    mp_number tail; /* optional */
    mp_number tail_width; /* optional */
    mp_number tail_angle; /* optional */
    mp_number width; /* optional */
    mp_number cannon; /* optional */
    mp_flag hooves; /* optional */
    mp_flag mane; /* optional */
    mp_flag antlers; /* optional */
    mp_color coat; /* optional */
    mp_color belly; /* optional */
    mp_color hair; /* optional */
    mp_color feet; /* optional */
    mp_color nose; /* optional */
    mp_color eyes; /* optional */
    mp_color ear_fur; /* optional */
    mp_color horn; /* optional */
    mp_vector translation; /* optional */
    mp_number turn_degrees; /* optional */
    mp_texts moves; /* optional */
    mp_number speed; /* optional */
    mp_integer fps; /* optional */
} mp_animal_add_fields;
typedef struct {
    const char *id;
    const char *name;
    const char *skeleton_id;
    const mp_json *clips;
} mp_animal_add_result;
/* Adds a four-legged animal with bones, weights, colors and moves. The dog, the horse and the deer are one body with other numbers, so set some to get another animal. Lengths are shares of the shoulder height, and angles are in degrees. Colors are linear. */
mp_animal_add_result mp_cmd_animal_add(mp_scene *scene, mp_animal_add_fields fields);

typedef struct {
    const char *id;
    const char *animal; /* dog, horse, deer, optional */
    mp_number height; /* optional */
    mp_number length; /* optional */
    mp_number legs; /* optional */
    mp_number neck; /* optional */
    mp_number neck_angle; /* optional */
    mp_number head; /* optional */
    mp_number head_angle; /* optional */
    mp_number snout; /* optional */
    mp_number ears; /* optional */
    mp_number tail; /* optional */
    mp_number tail_width; /* optional */
    mp_number tail_angle; /* optional */
    mp_number width; /* optional */
    mp_number cannon; /* optional */
    mp_flag hooves; /* optional */
    mp_flag mane; /* optional */
    mp_flag antlers; /* optional */
    mp_color coat; /* optional */
    mp_color belly; /* optional */
    mp_color hair; /* optional */
    mp_color feet; /* optional */
    mp_color nose; /* optional */
    mp_color eyes; /* optional */
    mp_color ear_fur; /* optional */
    mp_color horn; /* optional */
} mp_animal_shape_fields;
typedef struct {
    const char *id;
} mp_animal_shape_result;
/* Changes the shape, size or colors of an animal from animal.add. What you leave out stays. Naming an animal starts from its usual numbers. The place, the bones, the materials and the clips stay, and its moves are made again for the new legs. */
mp_animal_shape_result mp_cmd_animal_shape(mp_scene *scene, mp_animal_shape_fields fields);

typedef struct {
    const char *skeleton_id;
    const char *name; /* optional */
    mp_texts moves; /* optional */
    mp_number speed; /* optional */
    mp_integer fps; /* optional */
    mp_flag replace; /* optional */
} mp_animal_moves_fields;
typedef struct {
    const mp_json *clips;
} mp_animal_moves_result;
/* Gives an animal from animal.add its moves, worked out for its own legs: idle, walk, trot, run, turnLeft, turnRight. Leave moves out for all of them. */
mp_animal_moves_result mp_cmd_animal_moves(mp_scene *scene, mp_animal_moves_fields fields);

typedef struct {
    const char *skeleton_id;
    const char *clip_id; /* optional */
    mp_number speed; /* optional */
} mp_motion_check_fields;
typedef struct {
    const mp_json *clips;
} mp_motion_check_result;
/* Tells how fast a game has to move the character in each clip, and finds sliding feet, loops that jump, flights that fall too fast or too slowly, and gaps at joints. */
mp_motion_check_result mp_cmd_motion_check(mp_scene *scene, mp_motion_check_fields fields);

typedef struct {
    const char *skeleton_id;
    const char *source_skeleton_id;
    const char *clip_id;
    const char *name; /* optional */
    const char *tempo; /* natural, recorded, optional */
    const char *travel; /* keep, onTheSpot, overGround, optional */
    mp_flag faces_forward; /* optional */
    mp_flag plant_feet; /* optional */
    mp_flag loops; /* optional */
    mp_integer start_frame; /* optional */
    mp_integer end_frame; /* optional */
    mp_integer fps; /* optional */
    mp_texts bones; /* optional */
    mp_texts source_bones; /* optional */
    mp_texts still_bones; /* optional */
    mp_flag replace; /* optional */
} mp_motion_transfer_fields;
typedef struct {
    const char *clip_id;
    const char *name;
    long frames;
    long fps;
    bool loops;
    double speed;
    bool feet_planted;
    const mp_json *matches;
    mp_texts findings;
    mp_texts notes;
} mp_motion_transfer_result;
/* Brings a clip of one armature to another with other proportions, bone names or rest pose. Planted feet stay planted. Bones are matched on their own. Correct them with bones and sourceBones, one for one. */
mp_motion_transfer_result mp_cmd_motion_transfer(mp_scene *scene, mp_motion_transfer_fields fields);

typedef struct {
    mp_number frames; /* optional */
    mp_number value; /* optional */
    mp_integers axes; /* optional */
    const char *clip_id; /* optional */
    const char *owner_id; /* optional */
    mp_texts curves; /* optional */
    mp_texts keys; /* optional */
    mp_number from_frame; /* optional */
    mp_number to_frame; /* optional */
} mp_key_move_fields;
/* Moves keys in time by frames, and in value by an amount. Rotation counts in degrees. Choose keys by owner, curve, ID or frames, or leave all of these out for the whole clip. */
void mp_cmd_key_move(mp_scene *scene, mp_key_move_fields fields);

typedef struct {
    double pivot_frame;
    double factor;
    const char *clip_id; /* optional */
    const char *owner_id; /* optional */
    mp_texts curves; /* optional */
    mp_texts keys; /* optional */
    mp_number from_frame; /* optional */
    mp_number to_frame; /* optional */
} mp_key_scale_fields;
/* Stretches the time between keys about a frame that stays in place. A factor of 2 is half the speed. */
void mp_cmd_key_scale(mp_scene *scene, mp_key_scale_fields fields);

typedef struct {
    const char *side; /* incoming, outgoing */
    double slope;
    mp_integer axis; /* optional */
    mp_number weight; /* optional */
    mp_flag aligned; /* optional */
    const char *clip_id; /* optional */
    const char *owner_id; /* optional */
    mp_texts curves; /* optional */
    mp_texts keys; /* optional */
    mp_number from_frame; /* optional */
    mp_number to_frame; /* optional */
} mp_key_handle_fields;
/* Turns the curve handle on one side of one key. The slope is units a second, and the weight is the share of the segment it spans. */
void mp_cmd_key_handle(mp_scene *scene, mp_key_handle_fields fields);

typedef struct {
    const char *clip_id; /* optional */
    const char *owner_id; /* optional */
    mp_texts curves; /* optional */
    mp_texts keys; /* optional */
    mp_number from_frame; /* optional */
    mp_number to_frame; /* optional */
} mp_key_remove_fields;
/* Deletes keys. Choose them by owner, curve, ID or frames. */
void mp_cmd_key_remove(mp_scene *scene, mp_key_remove_fields fields);

typedef struct {
    const char *operation;
    const char *clip_id; /* optional */
    const char *owner_id; /* optional */
    mp_texts curves; /* optional */
    mp_texts keys; /* optional */
    mp_number from_frame; /* optional */
    mp_number to_frame; /* optional */
    mp_number frame; /* optional */
    mp_number value; /* optional */
    mp_vector vector; /* optional */
    const char *channel; /* optional */
    const char *bone_id; /* optional */
    const char *element_id; /* optional */
    const char *key; /* optional */
    const char *interpolation; /* step, linear, cubicHermite, optional */
    const char *ease; /* none, sine, cubic, back, bounce, elastic, optional */
    const char *direction; /* easeIn, easeOut, easeInOut, optional */
    mp_number frames; /* optional */
    mp_number to_time_frame; /* optional */
    const char *to_clip_id; /* optional */
    const char *to_object_id; /* optional */
    const char *extrapolation; /* constant, cycle, pingPong, continueSlope, cycleOffset, optional */
    const char *kind; /* affine, limit, wave, noise, stepped, optional */
    const char *settings; /* JSON, optional */
} mp_curve_edit_fields;
typedef struct {
    mp_texts skipped;
} mp_curve_edit_result;
/* Sets, copies, cuts or duplicates keys, eases them, or changes what a curve does between and outside its keys. insert puts a key at frame on one curve, or on a channel of its owner: position, rotation, scale or a single value such as lightIntensity. */
mp_curve_edit_result mp_cmd_curve_edit(mp_scene *scene, mp_curve_edit_fields fields);

typedef struct {
    const char *operation; /* add, update, remove */
    const char *marker_id;
    const char *clip_id; /* optional */
    const char *name; /* optional */
    mp_number frame; /* optional */
    const char *camera_id; /* optional */
    mp_flag clear_camera; /* optional */
} mp_marker_edit_fields;
/* Adds, changes or removes a timeline marker. From a marker with a camera on, the shot uses that camera. */
void mp_cmd_marker_edit(mp_scene *scene, mp_marker_edit_fields fields);

typedef struct {
    const char *clip_id; /* optional */
    const char *name; /* optional */
    mp_integer start_frame; /* optional */
    mp_integer end_frame; /* optional */
} mp_clip_set_fields;
/* Renames a clip or changes its first and last frame. A loop key right after the end moves along. */
void mp_cmd_clip_set(mp_scene *scene, mp_clip_set_fields fields);

typedef struct {
    bool used_in_renders;
    const mp_json *nodes;
    const mp_json *links;
    const char *output_id; /* optional */
    const char *colors; /* scene, file */
} mp_composite_get_result;
/* Lists the steps that finish renders: color, glow, masks and blending. Each node comes with its settings and place. */
mp_composite_get_result mp_cmd_composite_get(mp_scene *scene);

typedef struct {
    const char *look;
    mp_texts object_i_ds; /* optional */
    mp_number distance; /* optional */
} mp_composite_look_fields;
/* Replaces the compositing with a ready look and uses it in renders, unless that was switched off. Object in Color keeps the color of the given objects. Looks with distance start that many meters from the camera, or 5. */
void mp_cmd_composite_look(mp_scene *scene, mp_composite_look_fields fields);

typedef struct {
    const char *node_id;
    const char *operation;
    const char *name; /* optional */
    const char *settings; /* JSON, optional */
    mp_texts object_i_ds; /* optional */
    mp_texts material_i_ds; /* optional */
    const char *after_id; /* optional */
    const char *from_id; /* optional */
    mp_number x; /* optional */
    mp_number y; /* optional */
} mp_composite_add_fields;
typedef struct {
    const char *node_id;
} mp_composite_add_result;
/* Adds a step where it has an effect right away: after one node, or before the finished picture. With fromID only that node is connected to it. compositeOperations lists the operations and their settings. */
mp_composite_add_result mp_cmd_composite_add(mp_scene *scene, mp_composite_add_fields fields);

typedef struct {
    const char *node_id;
    const char *name; /* optional */
    const char *settings; /* JSON, optional */
    mp_texts object_i_ds; /* optional */
    mp_texts material_i_ds; /* optional */
    mp_number x; /* optional */
    mp_number y; /* optional */
} mp_composite_set_fields;
/* Changes a step. Settings that are left out stay as they are. objectIDs and materialIDs choose what a mask covers. */
void mp_cmd_composite_set(mp_scene *scene, mp_composite_set_fields fields);

typedef struct {
    const char *node_id;
    const char *name; /* optional */
    const char *scene_id; /* optional */
    const char *view_layer_id; /* optional */
    const char *camera_id; /* optional */
    const char *image_id; /* optional */
} mp_composite_source_fields;
/* Chooses what a source or mask reads: an image of the project, or a render by another camera, scene or view layer. Without any, the shot. */
void mp_cmd_composite_source(mp_scene *scene, mp_composite_source_fields fields);

typedef struct {
    const char *operation;
    const char *node_id; /* optional */
    const char *from_id; /* optional */
    const char *input; /* optional */
    const char *new_node_id; /* optional */
} mp_composite_edit_fields;
/* Connects, copies, mutes or removes steps, chooses the finished picture, or decides whether renders use the compositing. colorsLikeScene gives the picture the exposure and tone mapping of the scene, colorsAsInFile leaves the colors of images as they are. connect goes from fromID to nodeID, and disconnect without input frees every input. */
void mp_cmd_composite_edit(mp_scene *scene, mp_composite_edit_fields fields);

typedef struct {
    mp_integer offset; /* optional */
    mp_integer count; /* optional */
} mp_materials_list_fields;
typedef struct {
    long total;
    const mp_json *materials;
} mp_materials_list_result;
/* Lists the materials in the project, one page at a time. */
mp_materials_list_result mp_cmd_materials_list(mp_scene *scene, mp_materials_list_fields fields);

typedef struct {
    mp_integer offset; /* optional */
    mp_integer count; /* optional */
} mp_images_list_fields;
typedef struct {
    long total;
    const mp_json *images;
} mp_images_list_result;
/* Lists the images in the project, one page at a time. */
mp_images_list_result mp_cmd_images_list(mp_scene *scene, mp_images_list_fields fields);

typedef struct {
    const char *id;
} mp_material_slots_fields;
typedef struct {
    mp_texts slots;
} mp_material_slots_result;
/* Lists the material in each slot of an object. An empty slot is null. */
mp_material_slots_result mp_cmd_material_slots(mp_scene *scene, mp_material_slots_fields fields);

typedef struct {
    const char *material_id;
    const char *name;
    const char *settings; /* JSON, optional */
} mp_material_add_fields;
typedef struct {
    const char *material_id;
    const char *name;
} mp_material_add_result;
/* Adds a material. */
mp_material_add_result mp_cmd_material_add(mp_scene *scene, mp_material_add_fields fields);

typedef struct {
    const char *material_id;
    const char *name; /* optional */
    const char *settings; /* JSON, optional */
} mp_material_set_fields;
/* Renames a material or changes its settings. materials.list shows the IDs. */
void mp_cmd_material_set(mp_scene *scene, mp_material_set_fields fields);

typedef struct {
    const char *material_id;
    const char *new_material_id;
    const char *name; /* optional */
} mp_material_copy_fields;
typedef struct {
    const char *material_id;
    const char *name;
} mp_material_copy_result;
/* Makes a copy of a material. */
mp_material_copy_result mp_cmd_material_copy(mp_scene *scene, mp_material_copy_fields fields);

typedef struct {
    const char *material_id;
} mp_material_remove_fields;
/* Deletes a material that no object uses. */
void mp_cmd_material_remove(mp_scene *scene, mp_material_remove_fields fields);

typedef struct {
    mp_texts material_i_ds;
} mp_materials_remove_unused_result;
/* Deletes every material that no object uses. */
mp_materials_remove_unused_result mp_cmd_materials_remove_unused(mp_scene *scene);

typedef struct {
    const char *id;
    mp_integer slot; /* optional */
    const char *material_id;
} mp_material_assign_fields;
/* Puts a material on an object. */
void mp_cmd_material_assign(mp_scene *scene, mp_material_assign_fields fields);

typedef struct {
    const char *id;
    mp_integer slot; /* optional */
} mp_material_unassign_fields;
/* Empties a material slot of an object. */
void mp_cmd_material_unassign(mp_scene *scene, mp_material_unassign_fields fields);

typedef struct {
    const char *material_id;
    const char *channel; /* baseColor, normal, occlusion, metallicRoughness, emissive */
    const char *image_id;
    const char *settings; /* JSON, optional */
} mp_material_texture_fields;
/* Uses an image that is already in the project as a texture. */
void mp_cmd_material_texture(mp_scene *scene, mp_material_texture_fields fields);

typedef struct {
    const char *material_id;
    const char *channel; /* baseColor, normal, occlusion, metallicRoughness, emissive */
} mp_material_clear_texture_fields;
/* Removes a texture from a material. */
void mp_cmd_material_clear_texture(mp_scene *scene, mp_material_clear_texture_fields fields);

typedef struct {
    bool has_palette;
    const char *look; /* optional */
    mp_texts looks;
    const mp_json *colors;
    mp_texts painted_objects; /* optional */
} mp_palette_get_result;
/* Reads the palette of the project: its colors, its looks and what follows them. */
mp_palette_get_result mp_cmd_palette_get(mp_scene *scene);

typedef struct {
    mp_flag collect; /* optional */
    const char *swatches; /* JSON, optional */
    const char *looks; /* JSON, optional */
    const char *look; /* optional */
    const char *links; /* JSON, optional */
    const char *fills; /* JSON, optional */
    mp_flag remove; /* optional */
} mp_palette_edit_fields;
typedef struct {
    mp_texts notes;
} mp_palette_edit_result;
/* Changes the palette of the project, and everything that follows it, in one step. look chooses the look that shows. swatches are {name, color, roughness, metallic, looks: [{look, color}], rename, remove}, with colors such as #6b4a2f. looks are {name, like, rename, remove}. links are {material, color}, by name. fills are {object, color, faces}. collect gathers the colors that the project has. remove takes the palette away. */
mp_palette_edit_result mp_cmd_palette_edit(mp_scene *scene, mp_palette_edit_fields fields);

typedef struct {
    mp_texts ids;
    const char *name; /* optional */
    const char *settings; /* JSON, optional */
} mp_textures_combine_fields;
typedef struct {
    const char *material_id;
    const mp_json *images;
    mp_texts notes;
    const mp_json *sets;
} mp_textures_combine_result;
/* Gives several textured objects one material with one shared set of images and a new UV map, looking the same as before. Materials that cannot be one, such as with another clear coat, get a set of their own, also when they are on one object. */
mp_textures_combine_result mp_cmd_textures_combine(mp_scene *scene, mp_textures_combine_fields fields);

typedef struct {
    const char *pairs; /* JSON */
    mp_texts maps; /* optional */
    const char *name; /* optional */
    const char *settings; /* JSON, optional */
} mp_textures_bake_fields;
typedef struct {
    const char *material_id;
    const mp_json *images;
    mp_texts notes;
    const mp_json *sets;
} mp_textures_bake_result;
/* Draws what detailed objects show into one set of images for their low-poly copies. Low-poly materials that cannot be one, such as glass and metal, get a set each. Each pair is {low: id, high: [ids]}. */
mp_textures_bake_result mp_cmd_textures_bake(mp_scene *scene, mp_textures_bake_fields fields);

typedef struct {
    mp_texts ids;
    const char *name; /* optional */
    const char *settings; /* JSON, optional */
} mp_textures_bake_light_fields;
typedef struct {
    const char *image_id;
    mp_texts material_i_ds;
    long width;
    long height;
    mp_texts notes;
} mp_textures_bake_light_result;
/* Traces the light and shadow that fall on objects and draws them into one image with a second UV map, as games want it. The colors stay as they are. */
mp_textures_bake_light_result mp_cmd_textures_bake_light(mp_scene *scene, mp_textures_bake_light_fields fields);

typedef struct {
    mp_texts ids;
    const char *settings; /* JSON, optional */
} mp_textures_bake_point_light_fields;
typedef struct {
    mp_texts ids;
    long points;
    mp_texts notes;
} mp_textures_bake_point_light_result;
/* Traces the light and shadow that fall on objects and keeps them in the points of their meshes, without an image or a second UV map. Shadows are only as fine as the points. The settings are samples and bounces. */
mp_textures_bake_point_light_result mp_cmd_textures_bake_point_light(mp_scene *scene, mp_textures_bake_point_light_fields fields);

typedef struct {
    mp_texts ids;
} mp_textures_remove_light_fields;
/* Takes baked light away again, from images with their UV map and from points. */
void mp_cmd_textures_remove_light(mp_scene *scene, mp_textures_remove_light_fields fields);

typedef struct {
    const char *id;
} mp_modifiers_list_fields;
typedef struct {
    const mp_json *modifiers;
} mp_modifiers_list_result;
/* Lists the modifiers of an object, first to last. */
mp_modifiers_list_result mp_cmd_modifiers_list(mp_scene *scene, mp_modifiers_list_fields fields);

typedef struct {
    const char *id;
    const char *modifier_id;
    const char *kind;
    const char *name; /* optional */
    mp_flag enabled; /* optional */
    mp_integer index; /* optional */
    const char *settings; /* JSON, optional */
} mp_modifier_add_fields;
typedef struct {
    const char *modifier_id;
} mp_modifier_add_result;
/* Adds a modifier to an object. */
mp_modifier_add_result mp_cmd_modifier_add(mp_scene *scene, mp_modifier_add_fields fields);

typedef struct {
    const char *id;
    const char *modifier_id;
    const char *name; /* optional */
    mp_flag enabled; /* optional */
    const char *settings; /* JSON, optional */
} mp_modifier_set_fields;
/* Changes a modifier. Settings that are left out stay as they are. */
void mp_cmd_modifier_set(mp_scene *scene, mp_modifier_set_fields fields);

typedef struct {
    const char *id;
    const char *modifier_id;
    long index;
} mp_modifier_move_fields;
/* Moves a modifier to another place in the list. */
void mp_cmd_modifier_move(mp_scene *scene, mp_modifier_move_fields fields);

typedef struct {
    const char *id;
    const char *modifier_id;
} mp_modifier_remove_fields;
/* Removes a modifier. */
void mp_cmd_modifier_remove(mp_scene *scene, mp_modifier_remove_fields fields);

typedef struct {
    const char *id;
    const char *modifier_id;
} mp_modifier_apply_fields;
typedef struct {
    long vertex_count;
    long edge_count;
    long face_count;
} mp_modifier_apply_result;
/* Makes a modifier, and those above it, part of the mesh. */
mp_modifier_apply_result mp_cmd_modifier_apply(mp_scene *scene, mp_modifier_apply_fields fields);

typedef struct {
    const char *id;
} mp_graph_get_fields;
typedef struct {
    const mp_json *nodes;
} mp_graph_get_result;
/* Lists the geometry nodes of an object. */
mp_graph_get_result mp_cmd_graph_get(mp_scene *scene, mp_graph_get_fields fields);

typedef struct {
    const char *id;
    const char *node_id;
    bool muted;
} mp_graph_mute_fields;
/* Turns one geometry node off or on. */
void mp_cmd_graph_mute(mp_scene *scene, mp_graph_mute_fields fields);

typedef struct {
    const char *id;
} mp_graph_clear_fields;
/* Removes the geometry nodes of an object. */
void mp_cmd_graph_clear(mp_scene *scene, mp_graph_clear_fields fields);

#ifdef __cplusplus
}
#endif
#endif
