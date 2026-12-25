// Written by Scripts/scripting/generate.py from Schemas/tools-v1.json. Do not edit.
//
// Every tool that agents have. Scripts need macpoly::RunTools. Objects are named by
// their ID or their name. After macpoly.hpp:
//
//     #include "macpoly_tools.hpp"
//     macpoly::Tools(scene).object_add_light({.kind = "area", .width = 2});
//
// Settings go in the order of their structure.
#pragma once

#include "macpoly_tools.h"
#include "macpoly.hpp"

namespace macpoly {

class Tools {
public:
    mp_scene *raw;
    explicit Tools(const Scene &scene) : raw(scene.raw) {}

    /// Add a MacCad Live Link assembly and its motion to this document. Use cad_link_refresh for an existing link.
    mp_tool_reply cad_link_load(mp_tool_cad_link_load_settings settings) const { auto reply = mp_tool_cad_link_load(raw, settings); check(raw); return reply; }
    /// Read a new snapshot of the same MacCad assembly, keeping local finishes and compatible sculpt work.
    mp_tool_reply cad_link_refresh(mp_tool_cad_link_refresh_settings settings) const { auto reply = mp_tool_cad_link_refresh(raw, settings); check(raw); return reply; }
    /// Read the MacCad link, revision, parts, local finishes, motion count and permitted sculpt limits in millimeters.
    mp_tool_reply cad_link_status() const { auto reply = mp_tool_cad_link_status(raw); check(raw); return reply; }
    /// Change a linked MacCad part's finish, including on fixed parts. Supply one or more values. Omitted values stay unchanged.
    mp_tool_reply cad_link_finish(mp_tool_cad_link_finish_settings settings) const { auto reply = mp_tool_cad_link_finish(raw, settings); check(raw); return reply; }
    /// Stage a linked product with a camera, area lights, tabletop and fine material detail. Undo as one edit. Does not change CAD return values.
    mp_tool_reply cad_link_studio(mp_tool_cad_link_studio_settings settings = {}) const { auto reply = mp_tool_cad_link_studio(raw, settings); check(raw); return reply; }
    /// Set the absolute offset of the region authorized by MacCad. Supply either amountMM or four controlsMM on supported parts. Fixed parts cannot be reshaped.
    mp_tool_reply cad_link_sculpt(mp_tool_cad_link_sculpt_settings settings) const { auto reply = mp_tool_cad_link_sculpt(raw, settings); check(raw); return reply; }
    /// Write the local finish and sculpt edits for review in MacCad. Leaves the source and current document unchanged.
    mp_tool_reply cad_link_return(mp_tool_cad_link_return_settings settings) const { auto reply = mp_tool_cad_link_return(raw, settings); check(raw); return reply; }
    /// Attach a seeded tree prototype with editable density and coverage fields.
    mp_tool_reply geo_nodes_create_forest(mp_tool_geo_nodes_create_forest_settings settings) const { auto reply = mp_tool_geo_nodes_create_forest(raw, settings); check(raw); return reply; }
    /// Update a socket, mute a geometry node, or install a typed field program on any node that reads fields, as one undoable edit.
    mp_tool_reply geo_nodes_edit_fields(mp_tool_geo_nodes_edit_fields_settings settings) const { auto reply = mp_tool_geo_nodes_edit_fields(raw, settings); check(raw); return reply; }
    /// Read a sorted page of mesh fields, scattered points or shared instances by stable element ID.
    mp_tool_reply geo_nodes_spreadsheet(mp_tool_geo_nodes_spreadsheet_settings settings) const { auto reply = mp_tool_geo_nodes_spreadsheet(raw, settings); check(raw); return reply; }
    /// Insert a non-destructive Realize Instances node before output.
    mp_tool_reply geo_nodes_realize(mp_tool_geo_nodes_realize_settings settings) const { auto reply = mp_tool_geo_nodes_realize(raw, settings); check(raw); return reply; }
    /// List every geometry node with its purpose, sockets, settings and the fields it reads, and every field operation.
    mp_tool_reply geo_nodes_catalog(mp_tool_geo_nodes_catalog_settings settings = {}) const { auto reply = mp_tool_geo_nodes_catalog(raw, settings); check(raw); return reply; }
    /// Read an object's geometry node graph: nodes, settings, links, and the inputs it shows on the object with their values.
    mp_tool_reply geo_nodes_get(mp_tool_geo_nodes_get_settings settings) const { auto reply = mp_tool_geo_nodes_get(raw, settings); check(raw); return reply; }
    /// Give an object a ready graph. vine runs a tube with leaves along a curve, fence sets posts and rails along a curve, scatterAvoiding scatters stones that keep clear of another object, building makes a house whose windows differ.
    mp_tool_reply geo_nodes_apply_starter(mp_tool_geo_nodes_apply_starter_settings settings) const { auto reply = mp_tool_geo_nodes_apply_starter(raw, settings); check(raw); return reply; }
    /// Change a geometry node graph as one undoable edit. Steps run in order and nothing changes if one fails. The graph is created when the object has none.
    mp_tool_reply geo_nodes_edit_graph(mp_tool_geo_nodes_edit_graph_settings settings) const { auto reply = mp_tool_geo_nodes_edit_graph(raw, settings); check(raw); return reply; }
    /// Set the values one object uses for the inputs its graph shows. Other objects with the same graph keep theirs.
    mp_tool_reply geo_nodes_set_inputs(mp_tool_geo_nodes_set_inputs_settings settings) const { auto reply = mp_tool_geo_nodes_set_inputs(raw, settings); check(raw); return reply; }
    /// Give other mesh objects the same graph as one undoable edit. Each keeps its own input values that still fit.
    mp_tool_reply geo_nodes_share(mp_tool_geo_nodes_share_settings settings) const { auto reply = mp_tool_geo_nodes_share(raw, settings); check(raw); return reply; }
    /// Key one input of an object's graph at a frame, as one undoable edit. Keying an existing frame changes that key.
    mp_tool_reply geo_nodes_key_input(mp_tool_geo_nodes_key_input_settings settings) const { auto reply = mp_tool_geo_nodes_key_input(raw, settings); check(raw); return reply; }
    /// List reusable geometry node groups with settings, users and whether the library keeps them, and ready groups such as a fence and a gable roof.
    mp_tool_reply geo_group_list() const { auto reply = mp_tool_geo_group_list(raw); check(raw); return reply; }
    /// Read the inside of a geometry node group: its nodes, links, settings, and what goes in and comes out.
    mp_tool_reply geo_group_get(mp_tool_geo_group_get_settings settings) const { auto reply = mp_tool_geo_group_get(raw, settings); check(raw); return reply; }
    /// Turn nodes of an object's geometry graph into one reusable group. The result stays the same, and shown, keyed or driven settings become settings of the group.
    mp_tool_reply geo_group_create(mp_tool_geo_group_create_settings settings) const { auto reply = mp_tool_geo_group_create(raw, settings); check(raw); return reply; }
    /// Change a geometry node group once for every object that uses it, as one undoable edit. Each object keeps its own values that still fit.
    mp_tool_reply geo_group_edit(mp_tool_geo_group_edit_settings settings) const { auto reply = mp_tool_geo_group_edit(raw, settings); check(raw); return reply; }
    /// Put a geometry node group on one or more objects, each with its own values, as one undoable edit. Ready groups work too, and a roof takes the size of its object.
    mp_tool_reply geo_group_use(mp_tool_geo_group_use_settings settings) const { auto reply = mp_tool_geo_group_use(raw, settings); check(raw); return reply; }
    /// Take a group in an object's geometry graph apart into its nodes. The result stays the same, and other objects keep the group.
    mp_tool_reply geo_group_ungroup(mp_tool_geo_group_ungroup_settings settings) const { auto reply = mp_tool_geo_group_ungroup(raw, settings); check(raw); return reply; }
    /// Add a house or city building with floors, a front door, balconies and lit windows that differ. Its size, windows, variety and colors stay adjustable.
    mp_tool_reply building_add(mp_tool_building_add_settings settings = {}) const { auto reply = mp_tool_building_add(raw, settings); check(raw); return reply; }
    /// Create an empty groom, bind or append distributed guides, plant individual roots, style or inspect guides on the evaluated mesh. Stroke points are world coordinates. Distances and radii use local meters. Rebinding is atomic.
    mp_tool_reply mesh_groom(mp_tool_mesh_groom_settings settings) const { auto reply = mp_tool_mesh_groom(raw, settings); check(raw); return reply; }
    /// Create, subdivide the highest detail level, switch, reshape, reproject, inspect or remove a multiresolution sculpt. Use mesh_sculpt_stroke on the active level.
    mp_tool_reply mesh_multires(mp_tool_mesh_multires_settings settings) const { auto reply = mp_tool_mesh_multires(raw, settings); check(raw); return reply; }
    /// Draw an editable curve object through world positions, or continue an end of an existing curve. mode points places a point at every position. mode freehand fits few smooth points to a dense stroke and keeps its corners. All or nothing, one undo step.
    mp_tool_reply curve_draw(mp_tool_curve_draw_settings settings) const { auto reply = mp_tool_curve_draw(raw, settings); check(raw); return reply; }
    /// Edit the points of an editable curve object. Start with inspect: it lists points with world positions. Point numbers start at 0 and change after insert, delete, extrude, split, join and reverse; every result lists the current selection. follow makes text run along a curve and keeps it linked. Each call is one undo step, and a refusal changes nothing.
    mp_tool_reply curve_edit(mp_tool_curve_edit_settings settings) const { auto reply = mp_tool_curve_edit(raw, settings); check(raw); return reply; }
    /// Age a mesh object along its own shape: worn edges, crevice dirt, dust, drips, fingerprints and wetness, baked into image maps on a material of its own. Materials with a real size keep their full detail below the wear. The original material stays untouched. apply starts from the object's present wear settings, or from a preset, and changes only what you pass. It also brings outdated wear up to date. remove restores the original. inspect reports settings, readiness and whether the wear is current.
    mp_tool_reply object_wear(mp_tool_object_wear_settings settings) const { auto reply = mp_tool_object_wear(raw, settings); check(raw); return reply; }
    /// Say how large a material's pictures are in the real world, so that wood grain, bricks or weave keep their true size on every object. set starts from the present values and changes only what you pass. remove lets the pictures follow the UV map again. inspect reports the values. The materials that come with MacPoly already have their real size. Works for opaque materials with ordinary pictures.
    mp_tool_reply material_real_size(mp_tool_material_real_size_settings settings) const { auto reply = mp_tool_material_real_size(raw, settings); check(raw); return reply; }
    /// Check whether bumps are inside out, and turn them around. MacPoly reads the green of a normal map as pointing down the picture (DirectX), while most downloads point it up (OpenGL), which makes bumps look like dents. Imported GLB, USD and FBX files are converted already. Use this for pictures you add yourself. Without turn it only reports the direction that each picture shows: down is right, up is inside out, and unclear means flat or too faint to tell. With turn it turns the bumps of the named materials, also where other materials share the picture, as one undoable edit.
    mp_tool_reply material_relief(mp_tool_material_relief_settings settings = {}) const { auto reply = mp_tool_material_relief(raw, settings); check(raw); return reply; }
    /// Draw materials as in a hand-drawn film: clean tones with a shadow color of their own, stepped shine, rim light and ink lines, the same in the working view and in final pictures. set starts from the present look, or from preset, and changes only what you pass. remove goes back to realistic light. inspect reports the values. The base color and its pictures stay as they are. Pass figures instead of materials to draw a whole character in one step.
    mp_tool_reply material_anime(mp_tool_material_anime_settings settings) const { auto reply = mp_tool_material_anime(raw, settings); check(raw); return reply; }
    /// List every material node with its purpose, sockets, settings, ranges and choices.
    mp_tool_reply material_nodes_catalog(mp_tool_material_nodes_catalog_settings settings = {}) const { auto reply = mp_tool_material_nodes_catalog(raw, settings); check(raw); return reply; }
    /// Read a material's nodes, connections, image size, followed object and problems, and whether its images are up to date.
    mp_tool_reply material_nodes_get(mp_tool_material_nodes_get_settings settings) const { auto reply = mp_tool_material_nodes_get(raw, settings); check(raw); return reply; }
    /// Build a material from nodes, replacing the nodes it has. MacPoly makes its color, metal, roughness, bump and glow images as one undoable edit.
    mp_tool_reply material_nodes_set(mp_tool_material_nodes_set_settings settings) const { auto reply = mp_tool_material_nodes_set(raw, settings); check(raw); return reply; }
    /// Change a material's nodes, image size or followed object as one undoable edit. Steps run in order and nothing changes if one fails.
    mp_tool_reply material_nodes_edit(mp_tool_material_nodes_edit_settings settings) const { auto reply = mp_tool_material_nodes_edit(raw, settings); check(raw); return reply; }
    /// Give a material a ready set of nodes, replacing the nodes it has. marble: Polished white stone with soft gray veins. oak: Warm planks with fine grain and a satin finish. bricks: Rough red bricks set back by pale mortar. tiles: Shiny blue tiles, each a little different. concrete: Matte gray with stains and small pores. rust: Bare steel eaten by rough orange rust. hammeredCopper: Bright copper with round hammer marks. leather: Dark brown hide with fine creases. fabric: Threads that cross over and under. lava: Dark crust over glowing cracks. ice: Pale blue ice with white fractures. camouflage: Flat patches in four forest colors.
    mp_tool_reply material_nodes_apply_ready(mp_tool_material_nodes_apply_ready_settings settings) const { auto reply = mp_tool_material_nodes_apply_ready(raw, settings); check(raw); return reply; }
    /// Make a material's images again after the followed shape or a source picture changed.
    mp_tool_reply material_nodes_update(mp_tool_material_nodes_update_settings settings) const { auto reply = mp_tool_material_nodes_update(raw, settings); check(raw); return reply; }
    /// Remove a material's nodes and keep its look as ordinary images.
    mp_tool_reply material_nodes_remove(mp_tool_material_nodes_remove_settings settings) const { auto reply = mp_tool_material_nodes_remove(raw, settings); check(raw); return reply; }
    /// Paint a mesh object in layers above its original material. Strokes follow the surface across UV seams. The flattened result is ordinary image maps. inspect reports layers and what is in the way. setup unwraps or turns nodes into images. stroke, fill and gradient paint on a layer and make one when there is none. flatten keeps the look and drops the layers. remove restores the original material exactly.
    mp_tool_reply object_paint(mp_tool_object_paint_settings settings) const { auto reply = mp_tool_object_paint(raw, settings); check(raw); return reply; }
    /// List, make, change, hide or remove the face sets of a sculpt. Works on triangle, dynamic and detail-level sculpts. Paint sets with mesh_sculpt_stroke and the faceSet brush.
    mp_tool_reply mesh_face_sets(mp_tool_mesh_face_sets_settings settings) const { auto reply = mp_tool_mesh_face_sets(raw, settings); check(raw); return reply; }
    /// Change the sculpt mask: grow, shrink, blur, sharpen, add cavities or edges, clear, invert, or mask inside an outline. extract makes a new closed object from the masked faces.
    mp_tool_reply mesh_sculpt_mask(mp_tool_mesh_sculpt_mask_settings settings) const { auto reply = mp_tool_mesh_sculpt_mask(raw, settings); check(raw); return reply; }
    /// Cut away or fill the part of a closed triangle sculpt inside an outline, straight through in the viewing direction. The result is closed. Refuses detail levels, open meshes and hidden faces without changing anything.
    mp_tool_reply mesh_sculpt_trim(mp_tool_mesh_sculpt_trim_settings settings) const { auto reply = mp_tool_mesh_sculpt_trim(raw, settings); check(raw); return reply; }
    /// Knife: cut a mesh along explicit points on vertices, edges or inside faces, across every face between them. Points on one face are joined there. Others are joined as seen from 'eye' or along 'direction', by default looking straight at the surface between them. A cut that ends inside a face is joined to its nearest reachable corner, and a loop inside a face gets two joining edges. One undo step. Nothing changes on failure.
    mp_tool_reply mesh_cut(mp_tool_mesh_cut_settings settings) const { auto reply = mp_tool_mesh_cut(raw, settings); check(raw); return reply; }
    /// Hide, reveal or isolate objects or parts of one mesh, to work without clutter. Hidden objects still render, and hidden parts stay in renders and exports. One undo step.
    mp_tool_reply visibility_change(mp_tool_visibility_change_settings settings) const { auto reply = mp_tool_visibility_change(raw, settings); check(raw); return reply; }
    /// Copy, cut or paste objects with children, materials, modifiers, rigs and motion, also from one open project to another. Leaves the person's own clipboard alone.
    mp_tool_reply clipboard_use(mp_tool_clipboard_use_settings settings) const { auto reply = mp_tool_clipboard_use(raw, settings); check(raw); return reply; }
    /// Join two or more mesh objects into one. Every part keeps its place and materials. The first keeps its name, pivot and modifiers, the others are gone. Touching parts are not fused; use mesh_boolean.
    mp_tool_reply objects_join(mp_tool_objects_join_settings settings) const { auto reply = mp_tool_objects_join(raw, settings); check(raw); return reply; }
    /// Move, turn or resize the selected objects or mesh parts along chosen directions and around a chosen point, as one undo step.
    mp_tool_reply selection_transform(mp_tool_selection_transform_settings settings) const { auto reply = mp_tool_selection_transform(raw, settings); check(raw); return reply; }
    /// Select objects or mesh parts inside an outline drawn on the active camera's picture, like the lasso. Covered parts stay out by default.
    mp_tool_reply selection_region(mp_tool_selection_region_settings settings) const { auto reply = mp_tool_selection_region(raw, settings); check(raw); return reply; }
    /// Set the same values on many objects: visibility, place, light, camera, material or modifier. What you leave out stays as it is on each. One undo step.
    mp_tool_reply objects_edit(mp_tool_objects_edit_settings settings = {}) const { auto reply = mp_tool_objects_edit(raw, settings); check(raw); return reply; }
    /// Tidy the scene list: order objects and collections, put them into a collection, or under a parent object. Nothing moves in the scene. One undo step.
    mp_tool_reply scene_arrange(mp_tool_scene_arrange_settings settings) const { auto reply = mp_tool_scene_arrange(raw, settings); check(raw); return reply; }
    /// Edit the active UV map of a mesh in place: move, split, stitch, relax, unfold around pins, straighten, line up, pack, stack or copy. Other maps, pins, cut marks and materials stay. One undo step. Use action inspect for pieces, bounds and stretch.
    mp_tool_reply uv_edit(mp_tool_uv_edit_settings settings) const { auto reply = mp_tool_uv_edit(raw, settings); check(raw); return reply; }
    /// Save the active UV map of a mesh as a PNG with a clear background, to paint over in another app.
    mp_tool_reply uv_layout_image(mp_tool_uv_layout_image_settings settings) const { auto reply = mp_tool_uv_layout_image(raw, settings); check(raw); return reply; }
    /// Give several textured objects one material with one shared set of images, looking the same as before, so a game draws them with one material. Packs their UV maps into a new shared one and draws color, opacity, roughness, metal, normal, occlusion and glow into it. Objects whose materials cannot be one, such as with another clear coat or transparency, get a set of their own in the same step, listed in sets. One object can be in several sets, such as a lantern whose glass and metal differ: it stays one mesh with one material slot for each set. The old materials stay in the project. One undo step.
    mp_tool_reply texture_set(mp_tool_texture_set_settings settings) const { auto reply = mp_tool_texture_set(raw, settings); check(raw); return reply; }
    /// Draw what detailed models show into one set of images for their low-poly copies: color, roughness, metal, glow, normal, occlusion, curvature and height, for one or many objects at once. Maps that are not baked keep the present look. Low-poly materials that cannot be one, such as the glass and the metal of a lantern, get a set of images each, listed in sets. Curvature and height become project images and never change the material. One undo step.
    mp_tool_reply detail_bake(mp_tool_detail_bake_settings settings = {}) const { auto reply = mp_tool_detail_bake(raw, settings); check(raw); return reply; }
    /// Trace the light and shadow of the scene once and draw them into one image with a second UV map, so that a low-poly game model looks lit at almost no cost. With into points, the light goes into the points of the meshes instead, which needs neither an image nor a UV map and suits small props with enough points. Lamps, sky, glowing surfaces and light that bounces all count. Colors and their UV map stay as they are, other objects keep their look, and GLB and FBX carry the second UV map, or the light in the vertex colors. Baking again replaces the earlier light. Renders in MacPoly go on using the real lamps. One undo step.
    mp_tool_reply light_bake(mp_tool_light_bake_settings settings) const { auto reply = mp_tool_light_bake(raw, settings); check(raw); return reply; }
    /// List, add, change, scale, duplicate or remove pictures to model against. They show only in the editor viewport and never in renders, exports, print checks or scene bounds. Lengths are in meters. A picture faces local +Z.
    mp_tool_reply scene_reference_picture(mp_tool_scene_reference_picture_settings settings) const { auto reply = mp_tool_scene_reference_picture(raw, settings); check(raw); return reply; }
    /// Bind a mesh to an armature with weights that follow the shape of the mesh, so that one leg does not pull the other. Small loose parts follow what they sit on. Vertices it could not solve are named.
    mp_tool_reply rig_shape_weights(mp_tool_rig_shape_weights_settings settings) const { auto reply = mp_tool_rig_shape_weights(raw, settings); check(raw); return reply; }
    /// Edit the weights of a bound mesh in one step. mirror copies one side to the other by bone name and position. Locked bones keep their weights.
    mp_tool_reply rig_weight_tool(mp_tool_rig_weight_tool_settings settings) const { auto reply = mp_tool_rig_weight_tool(raw, settings); check(raw); return reply; }
    /// Paint the weight of one bone along a path of world positions on the resting mesh, as one undo step.
    mp_tool_reply rig_weight_stroke(mp_tool_rig_weight_stroke_settings settings) const { auto reply = mp_tool_rig_weight_stroke(raw, settings); check(raw); return reply; }
    /// Pose bones without changing their rest place or weights. rotate and scale take several bones. move drags the goal of an IK chain, or turns the bones above with followChain. mirror copies the pose of the bones to the other side. rotate, move and scale add to the pose that is already there, at a frame of a clip as well, unless you pass fromRest. For a whole animation use rig_animate. save keeps the pose in the armature, and blend with amount 1 puts it back. All of these carry IK goals. Give clip and frame to write keys.
    mp_tool_reply rig_pose_edit(mp_tool_rig_pose_edit_settings settings) const { auto reply = mp_tool_rig_pose_edit(raw, settings); check(raw); return reply; }
    /// Add, change, remove or list constraints that make bones follow curves, objects or other bones. splineIK lays a chain ending at the bone along a curve object.
    mp_tool_reply rig_bone_relation(mp_tool_rig_bone_relation_settings settings) const { auto reply = mp_tool_rig_bone_relation(raw, settings); check(raw); return reply; }
    /// Create bones, IK and weights inside a mesh of a standing person who faces +Z, in one undo step. Markers are guessed from the mesh when omitted. With preview, only the markers are returned.
    mp_tool_reply rig_add_human(mp_tool_rig_add_human_settings settings) const { auto reply = mp_tool_rig_add_human(raw, settings); check(raw); return reply; }
    /// Report the path of objects and bones through a clip with key positions. Nothing is added to the document.
    mp_tool_reply motion_trails(mp_tool_motion_trails_settings settings = {}) const { auto reply = mp_tool_motion_trails(raw, settings); check(raw); return reply; }
    /// Read which bones move each point of a mesh, and how much. Vertex IDs start at 1, as in the other mesh tools.
    mp_tool_reply rig_get_weights(mp_tool_rig_get_weights_settings settings) const { auto reply = mp_tool_rig_get_weights(raw, settings); check(raw); return reply; }
    /// Set exact bone weights on points of a mesh, in one undo step. Other points keep theirs. To bind a mesh by hand, name the skeleton and cover all points.
    mp_tool_reply rig_set_weights(mp_tool_rig_set_weights_settings settings) const { auto reply = mp_tool_rig_set_weights(raw, settings); check(raw); return reply; }
    /// Add a game character that is ready to move, low-poly or with a face, clothes and separate fingers: bones, weights, colors and clips for idle, walk, run, jump and attack, in one undo step. The moves are worked out for the legs and shoes of this body, so feet stay flat and do not slide. The reply gives the speed in meters per second at which the game has to move the character in each clip. It faces +Z and stands on the floor. Give it hair with character_hair and clothes with character_dress. Add props as objects of their own, and give them bones with rig_bind_automatic_weights.
    mp_tool_reply character_add(mp_tool_character_add_settings settings) const { auto reply = mp_tool_character_add(raw, settings); check(raw); return reply; }
    /// Give any armature of a person ready moves in one undo step: idle, walk, run, jump, attack, flips, or stances and blows with a weapon, as clips named '<character> Walk' and so on. Works on armatures from character_add and rig_add_human, and on imported ones with common bone names, tall or short. Each move is worked out for this body, so feet stay flat and do not slide. For weapon moves the reply says where in the right hand a handle goes. For a move of your own, use rig_animate.
    mp_tool_reply character_moves(mp_tool_character_moves_settings settings) const { auto reply = mp_tool_character_moves(raw, settings); check(raw); return reply; }
    /// Give a character a rifle or a pistol in one undo step: a simple gun that fits its hands and arms, held by the right hand, with clips for ready, aim, fire, reload and run. The slide or bolt moves when it fires, and the magazine leaves the gun and comes back when it reloads. Both hands stay on the gun. Call it again to change the moves of a gun that is there. For your own gun model, use character_moves, whose reply gives the grip and the size.
    mp_tool_reply character_gun(mp_tool_character_gun_settings settings) const { auto reply = mp_tool_character_gun(raw, settings); check(raw); return reply; }
    /// Check whether clips of an armature look right in a game, without changing anything: how fast the game has to move the character, whether feet slide or sink into the floor, whether loops start again without a jump, whether a flight falls the way gravity makes it fall, and whether the mesh comes apart at a joint. Each finding names the frame, the size and what helps.
    mp_tool_reply motion_check(mp_tool_motion_check_settings settings = {}) const { auto reply = mp_tool_motion_check(raw, settings); check(raw); return reply; }
    /// Give a character hair that fits its head, follows it in every clip and goes out to games with it. Call it again to change that hair. One undo step.
    mp_tool_reply character_hair(mp_tool_character_hair_settings settings) const { auto reply = mp_tool_character_hair(raw, settings); check(raw); return reply; }
    /// Dress a character in clothes that fit its body, bend with it and go out to games with it. Call it again to change them. Replies where skin shows in its clips. One undo step.
    mp_tool_reply character_dress(mp_tool_character_dress_settings settings) const { auto reply = mp_tool_character_dress(raw, settings); check(raw); return reply; }
    /// Shape the face of an anime character after it was added: face, jaw, eyes, lashes, brows, nose and mouth, or give it a look. Changes made by hand stay. One undo step.
    mp_tool_reply character_face(mp_tool_character_face_settings settings) const { auto reply = mp_tool_character_face(raw, settings); check(raw); return reply; }
    /// Bring a move from one armature to another, or from a motion file (BVH, FBX, GLB, USD) or a video of one person (MP4, MOV), in one call and one undo step. Works across other proportions, other bone names and another rest pose. Planted feet stay planted, hands and head keep their direction, a two-handed grip holds, and the pace suits the new legs. The reply lists which bone follows which, the speed in meters per second at which the game has to move the character, and what a motion check finds. If a bone was matched wrongly, call again with 'matches' and 'replace'. Set 'dryRun' to see the matches without changing anything.
    mp_tool_reply move_transfer(mp_tool_move_transfer_settings settings) const { auto reply = mp_tool_move_transfer(raw, settings); check(raw); return reply; }
    /// Animate an armature with a whole list of poses in one undo step, such as an idle, a walk cycle, a run or an attack. Every key is a full pose measured from rest, so keys never add up. A key without moves stands at rest. Moves apply in order, and a turned bone takes its children along. The clip is added if the project has none by that name. In one that exists, the new keys replace those of the same bones between your first and last frame. In a walk, mark the foot flat in every key where it stands. For a cycle give loopFrame, and use mirrorOf for the opposite step. Example keys: [{"frame":0,"moves":[{"bone":"Thigh.L","axis":[1,0,0],"degrees":-25},{"bone":"Thigh.R","axis":[1,0,0],"degrees":25}]},{"frame":12,"mirrorOf":0}] with loopFrame 24.
    mp_tool_reply rig_animate(mp_tool_rig_animate_settings settings) const { auto reply = mp_tool_rig_animate(raw, settings); check(raw); return reply; }
    /// List the animation curves of a clip: position, rotation, scale, bones, shape weights, light, camera, and property curves of materials, modifiers and more. Reports each curve's keys, handles, eases, modifiers and what follows the keys. Use the returned UUIDs with animation_edit.
    mp_tool_reply animation_curves(mp_tool_animation_curves_settings settings = {}) const { auto reply = mp_tool_animation_curves(raw, settings); check(raw); return reply; }
    /// Edit keys and curves as one undo step. Choose keys with keys, or with any of object, curves, fromFrame and toFrame. move shifts time and value, scaleTime stretches time about pivotFrame, handle turns one curve handle, interpolation sets step, linear or cubicHermite, ease shapes the segments that start at the keys, delete removes keys. copy places the keys at toTimeFrame, also on another object or clip. duplicate shifts copies by frames. cut is copy and removes the originals. modifiers and extrapolation set one curve as a whole. Moved and pasted keys replace other keys at the same time. insert sets the exact value at a frame, either on one curve named in curves, or on object with channel, which starts the curve when there is none. editableCopy makes and activates a copy of the whole clip, for clips that animation_curves reports as readOnly because physics made them. Their markers can be edited and are shared with sourceClip.
    mp_tool_reply animation_edit(mp_tool_animation_edit_settings settings) const { auto reply = mp_tool_animation_edit(raw, settings); check(raw); return reply; }
    /// List, add, change or remove timeline markers. A marker may bind a camera: from its frame on, the shot uses that camera. Every answer lists all markers, and the shot camera when frame is given.
    mp_tool_reply animation_markers(mp_tool_animation_markers_settings settings) const { auto reply = mp_tool_animation_markers(raw, settings); check(raw); return reply; }
    /// Edit the strips and layers of a clip, each call as one undo step. A strip plays a clip inside this one. Layers are listed from the bottom up, and higher ones cover or blend with lower ones. inspect lists everything. add plays source on a layer, or on a new top layer. set changes exact values. For a crossfade let two strips on one layer overlap with move, then give the later one a fade at its start. editKeys isolates one strip so that its source clip can be edited, and without strips ends that.
    mp_tool_reply animation_strips(mp_tool_animation_strips_settings settings) const { auto reply = mp_tool_animation_strips(raw, settings); check(raw); return reply; }
    /// Show, rename or retime a clip and make it the one that plays, as one undo step. Without settings it only reports. Every answer lists all clips.
    mp_tool_reply animation_clip(mp_tool_animation_clip_settings settings = {}) const { auto reply = mp_tool_animation_clip(raw, settings); check(raw); return reply; }
    /// Add an image to the project for use as a texture, from a PNG or JPEG file or as a color palette. To move finished objects with plain colors to one palette, use game_asset_palette. The reply gives the UV of the middle of every color. Then use build_steps: {"op":"material.texture","materialID":"Hero","channel":"baseColor","imageID":"Palette"}, and mesh.add with uvs. Example colors: [["#6b4a2f","#d9b38c"],["#2f5d3a","#e8e2d0"]].
    mp_tool_reply image_add(mp_tool_image_add_settings settings = {}) const { auto reply = mp_tool_image_add(raw, settings); check(raw); return reply; }
    /// Make mesh objects fall and collide (rigid), stay as something to hit (obstacle), or behave as cloth or as a soft body that keeps its volume. apply starts from each object's present settings and changes only what you pass. remove takes objects out of physics. inspect reports settings, by default for every object with physics. Nothing moves until physics_simulate runs. Several objects change in one undo step.
    mp_tool_reply object_physics(mp_tool_object_physics_settings settings) const { auto reply = mp_tool_object_physics(raw, settings); check(raw); return reply; }
    /// Join two mesh objects, or one object and the world. Kinds: fixed, hinge (turns about the axis), ball, slider (moves along the axis), spring, distance. add, update, remove or list. update changes only what you pass. Position and axis are in world space at the first physics frame, and the joint then follows the first object.
    mp_tool_reply physics_joint(mp_tool_physics_joint_settings settings) const { auto reply = mp_tool_physics_joint(raw, settings); check(raw); return reply; }
    /// Gravity, wind, floor, frames and quality for the physics of the whole scene. set changes only what you pass. inspect reports the settings, how many objects and joints take part, the state of the result and any problems.
    mp_tool_reply physics_scene(mp_tool_physics_scene_settings settings) const { auto reply = mp_tool_physics_scene(raw, settings); check(raw); return reply; }
    /// Solve the physics set up with object_physics, physics_joint and physics_scene. run stores the motion as a clip, makes it the active clip and replaces the last result, in one undo step. remove takes the result out and brings the authored animation back. status tells whether the result is current. Problems name their object. On failure nothing changes.
    mp_tool_reply physics_simulate(mp_tool_physics_simulate_settings settings) const { auto reply = mp_tool_physics_simulate(raw, settings); check(raw); return reply; }
    /// Particles that mesh objects give off, which react to forces, wind, obstacles and falling bodies. add makes a small object that already gives off the particles of a starter. apply starts from each object's present settings, or from a starter, and changes only what you pass. remove takes them out. inspect reports settings, by default for every emitter. solve works them out up to a frame and reports how many are alive, without changing the document. Several objects change in one undo step. Forces come from force_field.
    mp_tool_reply object_particles(mp_tool_object_particles_settings settings) const { auto reply = mp_tool_object_particles(raw, settings); check(raw); return reply; }
    /// Forces that move particles, falling bodies, cloth and soft bodies. wind blows one way. vortex spins the air about its axis. attraction pulls toward it, or pushes away with a negative strength. turbulence swirls. Each force is an empty object, so move or turn it with the ordinary object tools. add, update, remove or list. update changes only what you pass, and with a kind it also turns a plain empty object into a force.
    mp_tool_reply force_field(mp_tool_force_field_settings settings) const { auto reply = mp_tool_force_field(raw, settings); check(raw); return reply; }
    /// Break a closed mesh object into solid pieces that are ready for physics_simulate. run adds the pieces, hides the original and selects the pieces, in one undo step. strength changes how firmly the pieces of a shattered object hold together. mass changes what all pieces weigh together. restore puts them back together: it deletes the pieces and brings the original back as it was, in one undo step. select selects the pieces. inspect lists the shattered objects. On failure nothing changes.
    mp_tool_reply object_shatter(mp_tool_object_shatter_settings settings) const { auto reply = mp_tool_object_shatter(raw, settings); check(raw); return reply; }
    /// Shape one light, or inspect it: soft or hard shadows, warm or cool color, brightness, and which objects it falls on. Only what you pass changes.
    mp_tool_reply light_edit(mp_tool_light_edit_settings settings) const { auto reply = mp_tool_light_edit(raw, settings); check(raw); return reply; }
    /// Light the scene with a real sun and clear sky, set by angle or by place, date and time. Use it for sunsets, noon or a real location. The sun light and the sky move together.
    mp_tool_reply sky_edit(mp_tool_sky_edit_settings settings) const { auto reply = mp_tool_sky_edit(raw, settings); check(raw); return reply; }
    /// Change the strength and color of light groups in a finished ray traced picture without rendering it again. Give lights a group with light_edit first. The next mix of the same picture is quick.
    mp_tool_reply light_mix(mp_tool_light_mix_settings settings) const { auto reply = mp_tool_light_mix(raw, settings); check(raw); return reply; }
    /// Smoke, fire and fog in a box. add makes a new object. update changes only what you pass. remove deletes the object. inspect reports settings, bake status, size estimate and problems, by default for every volume. Fog shows at once. Smoke and fire need at least one mesh emitter and volume_bake. density, color, anisotropy, glow, temperature and flameDetail never need a new bake.
    mp_tool_reply scene_volume(mp_tool_scene_volume_settings settings) const { auto reply = mp_tool_scene_volume(raw, settings); check(raw); return reply; }
    /// Bake smoke or fire made with scene_volume. run solves every frame and stores the result in the project in one undo step. By default run answers when the bake is stored. With wait false it answers at once and bakes on: status then shows running with its progress, and failure if it stored nothing. cancel stops a bake that you started and changes nothing. The person sees a running bake and can cancel it too. If they pause you, a finished bake waits with waitsForPerson true and is stored when you may build again. One bake runs at a time. clear takes the baked frames out. status tells whether the bake is current and what a new one may take. One bake may take 480 MB and all bakes of a project 1 GB. estimate names the limit that applies: limitedBy is bake or project. On failure nothing changes.
    mp_tool_reply volume_bake(mp_tool_volume_bake_settings settings) const { auto reply = mp_tool_volume_bake(raw, settings); check(raw); return reply; }
    /// Turn baked smoke or fire at one frame into a closed mesh, or meshes into fog of the same shape. The original stays, hidden. Change the look of the fog with scene_volume.
    mp_tool_reply volume_convert(mp_tool_volume_convert_settings settings) const { auto reply = mp_tool_volume_convert(raw, settings); check(raw); return reply; }
    /// Change one camera's lens, sensor, focus or guides, or inspect it. Use it to frame a shot or blur a background. Only what you pass changes.
    mp_tool_reply camera_edit(mp_tool_camera_edit_settings settings) const { auto reply = mp_tool_camera_edit(raw, settings); check(raw); return reply; }
    /// Change one shape key of a mesh, such as a smile. The base shape stays as it is, except when you blend into it. Make keys with shape_key_add.
    mp_tool_reply shape_key_edit(mp_tool_shape_key_edit_settings settings) const { auto reply = mp_tool_shape_key_edit(raw, settings); check(raw); return reply; }
    /// Add, move, keyframe or remove the sliders beside a face, or let it blink by itself. One slider moves several shape keys. Use it to animate expressions.
    mp_tool_reply face_slider_edit(mp_tool_face_slider_edit_settings settings) const { auto reply = mp_tool_face_slider_edit(raw, settings); check(raw); return reply; }
    /// Color meshes on their points or faces, without images or UV maps. Use it for low-poly game models. The first paint moves the plain color of the material into the mesh and turns the material white, so the shape looks the same and new paint has exactly the given color. Shapes that share the material keep theirs. A picture or pattern on the material goes on tinting the paint, and the answer says so. Colors export to GLB and FBX. For detail finer than the faces, paint images with the paint tools.
    mp_tool_reply mesh_paint_colors(mp_tool_mesh_paint_colors_settings settings) const { auto reply = mp_tool_mesh_paint_colors(raw, settings); check(raw); return reply; }
    /// Import one or more scene files of any supported kind (.fbx, .usdz, .usd, .usda, .usdc, .glb, .gltf, .abc, .obj, .stl, .ply) the way the app's import window does: characters, animation, moving points, cameras, lights and materials. All files join the scene in one undo step. An animated file sets the timeline when the scene had no animation. Use action inspect first to see in plain words what comes in, what changes or stays behind, and which versions (USD variants) a file offers. inspect also says when the scene has an earlier import of the file. With earlier set to replace, the changed file takes its place: shapes come from the file, while names, places, materials, modifiers, collision and motion stay as they are in the scene.
    mp_tool_reply import_scene(mp_tool_import_scene_settings settings) const { auto reply = mp_tool_import_scene(raw, settings); check(raw); return reply; }
    /// Motion stored point by point on a mesh object. record stores how bones, shape keys and physics move it. open plays a PC2 or MDD file made from the same mesh. save writes its motion to a PC2 or MDD file. set changes speed, start, repeating or whether it plays. remove takes it off. inspect reports it. While it plays, it takes the place of bones and shape keys.
    mp_tool_reply motion_cache(mp_tool_motion_cache_settings settings) const { auto reply = mp_tool_motion_cache(raw, settings); check(raw); return reply; }
    /// Find and add models, materials, worlds, poses, geometry nodes and node groups from other projects, or offer parts of this one to them. Use list first. Each change is one undo step.
    mp_tool_reply asset_library(mp_tool_asset_library_settings settings) const { auto reply = mp_tool_asset_library(raw, settings); check(raw); return reply; }
    /// Attach an object to a character's bone (sword, hat), detach it, or pick it up and let it go at a frame. Its parent rests while a bone holds it. list shows bones and what they hold.
    mp_tool_reply object_attach_to_bone(mp_tool_object_attach_to_bone_settings settings) const { auto reply = mp_tool_object_attach_to_bone(raw, settings); check(raw); return reply; }
    /// Set up detail levels (LODs) and collision shapes (colliders) of mesh objects for a game engine such as Unreal, Unity or Godot. Changes only what you pass, for all named objects in one undo step. The scene looks the same. Replies with the triangles of every level.
    mp_tool_reply game_asset_set(mp_tool_game_asset_set_settings settings) const { auto reply = mp_tool_game_asset_set(raw, settings); check(raw); return reply; }
    /// Bring down images (textures) that are too big for the size of a game asset on screen. Halves them until they have just enough points for screenPixels of game_asset_set, so the asset looks the same at its closest and takes less graphics memory. Looks at every object that shows an image and keeps it as large as the one that needs most. Leaves painted layers, shader nodes, baked light, linked libraries and images in several tiles alone. game_asset_check lists what is too big first. One undo step.
    mp_tool_reply game_asset_textures(mp_tool_game_asset_textures_settings settings) const { auto reply = mp_tool_game_asset_textures(raw, settings); check(raw); return reply; }
    /// Check game assets before export: triangles of every detail level (LOD), collision shapes, what the chosen engine will not read, what the file format would lose, whether collision, baked textures or baked light are older than the mesh (outOfDate, with the call that renews them in warnings), how much graphics memory the images take and which are too big for the size on screen (tooBig), and with an engine or format how many materials joinColors would save. Changes and writes nothing.
    mp_tool_reply game_asset_check(mp_tool_game_asset_check_settings settings = {}) const { auto reply = mp_tool_game_asset_check(raw, settings); check(raw); return reply; }
    /// Export props and characters for a game engine such as Unreal, Unity or Godot, with materials, detail levels (LODs), collision, bones and clips, as FBX, GLB or glTF. Give outputDirectory for one file per object, named after it, which engines like best, or outputPath for everything in one file. An object that cannot be exported is listed in 'refused' with its reason, and the others are still written. Lights and cameras stay out unless they are below a named object.
    mp_tool_reply game_asset_export(mp_tool_game_asset_export_settings settings) const { auto reply = mp_tool_game_asset_export(raw, settings); check(raw); return reply; }
    /// Draw props from several sides onto a few flat cards that replace them far away (impostors, billboards). Suits trees, rocks, houses and other props that stay still. The cards become the last detail level and go into every game engine export that has detail levels. Their images hold color, outline, roughness, metal, bumps and glow but no light, so the game lights them. Run it again after the prop changes, and the same cards are drawn anew with the settings they had. Parts that are separate objects are not drawn, so join them first. Replies with triangles and image sizes. One undo step.
    mp_tool_reply game_asset_far_picture(mp_tool_game_asset_far_picture_settings settings) const { auto reply = mp_tool_game_asset_far_picture(raw, settings); check(raw); return reply; }
    /// Give hollow props collision that keeps their openings free, so that a character can walk through an arch, into a hut, or sit on a chair. Splits each mesh into a few convex hulls by itself. They go into every game engine export and into physics that uses Game Asset shapes. The hulls keep their form when the mesh changes. game_asset_check then says so, and running this again fits them anew. Replies with the number of hulls and how much of the free space they still block. One undo step.
    mp_tool_reply game_asset_hollow(mp_tool_game_asset_hollow_settings settings) const { auto reply = mp_tool_game_asset_hollow(raw, settings); check(raw); return reply; }
    /// Give a set of objects one shared material with a color palette, which game engines draw fastest. Changing a swatch then recolors every asset that uses it. Each plain material becomes a swatch with its color, roughness and metal. Run it again with new objects to add swatches: old ones never move. Replaces the UVs of those faces. Swatches made from materials that follow a color of project_palette keep following it. Materials with textures, patterns, glow or transparency stay as they are, and the reply names them. The original materials stay in the project. One undo step.
    mp_tool_reply game_asset_palette(mp_tool_game_asset_palette_settings settings = {}) const { auto reply = mp_tool_game_asset_palette(raw, settings); check(raw); return reply; }
    /// Named colors that a whole project shares, with looks such as Summer, Winter and Night. Choosing a look changes every material and painted point that follows the palette, in one undo step, and going back is exact. Call it without settings to read the palette. One call can make the palette, add looks and colors, link materials, paint objects and choose the look. collect makes a palette from what the project shows now. New figures from character_add take the colors named Skin, Hair, Top, Bottom, Shoes and Eyes. mesh_paint_colors can paint with a color by name.
    mp_tool_reply project_palette(mp_tool_project_palette_settings settings = {}) const { auto reply = mp_tool_project_palette(raw, settings); check(raw); return reply; }
    /// Bevel mesh edges (by edgeIDs, faceDirection, 'all', or current edge selection).
    mp_tool_reply mesh_bevel(mp_tool_mesh_bevel_settings settings) const { auto reply = mp_tool_mesh_bevel(raw, settings); check(raw); return reply; }
    /// Move, slant, thicken or round selected parts of a mesh, or turn faces into bars. Use it to change form without redrawing faces.
    mp_tool_reply mesh_reshape(mp_tool_mesh_reshape_settings settings) const { auto reply = mp_tool_mesh_reshape(raw, settings); check(raw); return reply; }
    /// Tear a mesh open, cut or join it where its own parts cross, or add edge loops beside selected edges.
    mp_tool_reply mesh_open(mp_tool_mesh_open_settings settings) const { auto reply = mp_tool_mesh_open(raw, settings); check(raw); return reply; }
    /// Remove detail from a mesh: collapse parts, delete loops, clear flat areas, join triangles into quads or undo subdivision.
    mp_tool_reply mesh_simplify(mp_tool_mesh_simplify_settings settings) const { auto reply = mp_tool_mesh_simplify(raw, settings); check(raw); return reply; }
    /// Set the exact length, crease or bevel weight of several mesh edges at once. Use it for precise sizes and for edges that stay sharp or round.
    mp_tool_reply edge_set_values(mp_tool_edge_set_values_settings settings) const { auto reply = mp_tool_edge_set_values(raw, settings); check(raw); return reply; }
    /// Change the size, segments or kind of a basic shape after it was added. Use it until the surface itself is edited. Settings you leave out stay.
    mp_tool_reply object_set_shape(mp_tool_object_set_shape_settings settings) const { auto reply = mp_tool_object_set_shape(raw, settings); check(raw); return reply; }
    /// Add or change a smooth surface shaped by a grid of control points (NURBS). Use it for car bodies, shells and other flowing forms.
    mp_tool_reply surface_edit(mp_tool_surface_edit_settings settings) const { auto reply = mp_tool_surface_edit(raw, settings); check(raw); return reply; }
    /// Add picture relief, waves, a bend between two objects, build up, follow, body from edges, a projected picture, hide part or triangulate, or change one that is there.
    mp_tool_reply modifier_shape(mp_tool_modifier_shape_settings settings) const { auto reply = mp_tool_modifier_shape(raw, settings); check(raw); return reply; }
    /// Limit a modifier to part of the mesh by a vertex group, bone, sculpt mask, height, distance or picture, and choose where it is shown.
    mp_tool_reply modifier_limit(mp_tool_modifier_limit_settings settings) const { auto reply = mp_tool_modifier_limit(raw, settings); check(raw); return reply; }
    /// Copy modifiers from one mesh object to others in one undo step. Reports what could not come along.
    mp_tool_reply modifier_copy(mp_tool_modifier_copy_settings settings) const { auto reply = mp_tool_modifier_copy(raw, settings); check(raw); return reply; }
    /// List, make, fill, soften, rename or remove the vertex groups of a mesh. A group is a named area with a weight for each vertex.
    mp_tool_reply group_edit(mp_tool_group_edit_settings settings) const { auto reply = mp_tool_group_edit(raw, settings); check(raw); return reply; }
    /// Bring a mesh down to a number of triangles, such as 800 for a game. Keeps outline, UV maps, materials, bone weights and shape keys. Says the smallest count when it cannot.
    mp_tool_reply mesh_budget(mp_tool_mesh_budget_settings settings) const { auto reply = mp_tool_mesh_budget(raw, settings); check(raw); return reply; }
    /// Preflight a version 1 collection batch or publish all jobs to one fresh directory. Omit outputDirectory to review without writing.
    mp_tool_reply collection_export_all(mp_tool_collection_export_all_settings settings) const { auto reply = mp_tool_collection_export_all(raw, settings); check(raw); return reply; }
    /// See what is in the scene: counts, bounds, objects, materials, cameras, lights, clips, environment and selection. Large scenes come back as an overview with short lines. Use match to see chosen objects in full.
    mp_tool_reply scene_inspect(mp_tool_scene_inspect_settings settings = {}) const { auto reply = mp_tool_scene_inspect(raw, settings); check(raw); return reply; }
    /// Run full topology, modifier stack, material/image resource, and animation validation on the scene.
    mp_tool_reply scene_validate() const { auto reply = mp_tool_scene_validate(raw); check(raw); return reply; }
    /// Compare the current scene's semanticHash and object summary against an optional baselineHash or baselineObjects list.
    mp_tool_reply scene_diff(mp_tool_scene_diff_settings settings = {}) const { auto reply = mp_tool_scene_diff(raw, settings); check(raw); return reply; }
    /// Add a simple shape: cube, plane, uvSphere, geoSphere, circle, cylinder, cone or torus.
    mp_tool_reply object_add_primitive(mp_tool_object_add_primitive_settings settings) const { auto reply = mp_tool_object_add_primitive(raw, settings); check(raw); return reply; }
    /// Add a camera at `position` that looks at `target`.
    mp_tool_reply object_add_camera(mp_tool_object_add_camera_settings settings = {}) const { auto reply = mp_tool_object_add_camera(raw, settings); check(raw); return reply; }
    /// Add a directional, point, spot or area light aimed at `target`.
    mp_tool_reply object_add_light(mp_tool_object_add_light_settings settings = {}) const { auto reply = mp_tool_object_add_light(raw, settings); check(raw); return reply; }
    /// Add an empty hierarchy/pivot null object.
    mp_tool_reply object_add_empty(mp_tool_object_add_empty_settings settings = {}) const { auto reply = mp_tool_object_add_empty(raw, settings); check(raw); return reply; }
    /// Set or offset an object's translation, rotationDegrees, and/or scale.
    mp_tool_reply object_transform(mp_tool_object_transform_settings settings) const { auto reply = mp_tool_object_transform(raw, settings); check(raw); return reply; }
    /// Duplicate an object. Without offset the copy stands exactly on the original. A character gets bones and moves of its own, and brings its hair, its clothes and what is attached to it, such as a sword.
    mp_tool_reply object_duplicate(mp_tool_object_duplicate_settings settings) const { auto reply = mp_tool_object_duplicate(raw, settings); check(raw); return reply; }
    /// Reparent an object under another object (or null for scene root) while optionally preserving world transform.
    mp_tool_reply object_reparent(mp_tool_object_reparent_settings settings) const { auto reply = mp_tool_object_reparent(raw, settings); check(raw); return reply; }
    /// Delete an object (and optionally preserve its children by reparenting them upward).
    mp_tool_reply object_delete(mp_tool_object_delete_settings settings) const { auto reply = mp_tool_object_delete(raw, settings); check(raw); return reply; }
    /// Rename an object.
    mp_tool_reply object_rename(mp_tool_object_rename_settings settings) const { auto reply = mp_tool_object_rename(raw, settings); check(raw); return reply; }
    /// Clone a shared mesh into an independent unique mesh owned by this object.
    mp_tool_reply object_make_unique(mp_tool_object_make_unique_settings settings) const { auto reply = mp_tool_object_make_unique(raw, settings); check(raw); return reply; }
    /// Bake object rotation and/or scale directly into the base mesh geometry.
    mp_tool_reply object_apply_transform(mp_tool_object_apply_transform_settings settings) const { auto reply = mp_tool_object_apply_transform(raw, settings); check(raw); return reply; }
    /// Select faces on a mesh by normal direction (+X,-X,+Y,-Y,+Z,-Z, or all) and update active face selection.
    mp_tool_reply mesh_select_faces(mp_tool_mesh_select_faces_settings settings) const { auto reply = mp_tool_mesh_select_faces(raw, settings); check(raw); return reply; }
    /// Extrude selected faces (by faceIDs, faceDirection, or current face selection) by `distance`.
    mp_tool_reply mesh_extrude(mp_tool_mesh_extrude_settings settings) const { auto reply = mp_tool_mesh_extrude(raw, settings); check(raw); return reply; }
    /// Inset selected faces (by faceIDs, faceDirection, or current selection) by `thickness` and optional `depth`.
    mp_tool_reply mesh_inset(mp_tool_mesh_inset_settings settings) const { auto reply = mp_tool_mesh_inset(raw, settings); check(raw); return reply; }
    /// Insert one or more edge loop cuts across a quad ring starting at `edgeID`.
    mp_tool_reply mesh_loop_cut(mp_tool_mesh_loop_cut_settings settings) const { auto reply = mp_tool_mesh_loop_cut(raw, settings); check(raw); return reply; }
    /// Apply a sculpt brush stroke across 3D points on a mesh (auto-triangulates if needed). Brushes can use a stamp and can protect face sets, connected parts, open borders, cavities or edges.
    mp_tool_reply mesh_sculpt_stroke(mp_tool_mesh_sculpt_stroke_settings settings) const { auto reply = mp_tool_mesh_sculpt_stroke(raw, settings); check(raw); return reply; }
    /// Inspect detailed mesh topology and metrics: vertex/edge/face/triangle counts, bounds, signed volume, surface area, watertightness, and issues.
    mp_tool_reply mesh_inspect(mp_tool_mesh_inspect_settings settings) const { auto reply = mp_tool_mesh_inspect(raw, settings); check(raw); return reply; }
    /// Add a non-destructive modifier (mirror, array, bevel, solidify, subdivide, simpleDeform, displace, shrinkwrap, transfer, lattice, weightedNormal, weld, boolean, remesh, decimate, smooth, wireframe, screw, curve, curveArray) to a mesh object.
    mp_tool_reply modifier_add(mp_tool_modifier_add_settings settings) const { auto reply = mp_tool_modifier_add(raw, settings); check(raw); return reply; }
    /// Remove a modifier from a mesh object by modifierID or modifierName.
    mp_tool_reply modifier_remove(mp_tool_modifier_remove_settings settings) const { auto reply = mp_tool_modifier_remove(raw, settings); check(raw); return reply; }
    /// Bake the modifier stack up to and including the specified modifier into a unique base mesh.
    mp_tool_reply modifier_apply_through(mp_tool_modifier_apply_through_settings settings) const { auto reply = mp_tool_modifier_apply_through(raw, settings); check(raw); return reply; }
    /// Project UV coordinates onto a mesh using planar, box, or cylindrical projection.
    mp_tool_reply uv_project(mp_tool_uv_project_settings settings) const { auto reply = mp_tool_uv_project(raw, settings); check(raw); return reply; }
    /// Unwrap mesh UVs via LSCM (with optional automatic seam marking) and pack UV islands cleanly. With automatic seams, no face ends up on top of another: whatever would fold gets further cuts.
    mp_tool_reply uv_unwrap_and_pack(mp_tool_uv_unwrap_and_pack_settings settings) const { auto reply = mp_tool_uv_unwrap_and_pack(raw, settings); check(raw); return reply; }
    /// Create a material, from a preset or your own values.
    mp_tool_reply material_create(mp_tool_material_create_settings settings = {}) const { auto reply = mp_tool_material_create(raw, settings); check(raw); return reply; }
    /// Assign a material (by name or UUID, or null to clear) to an object's material slot.
    mp_tool_reply material_assign(mp_tool_material_assign_settings settings) const { auto reply = mp_tool_material_assign(raw, settings); check(raw); return reply; }
    /// Set the sky and its light: preset, exposure, ambient light and HDRI. A preset with a sky shows that sky, and the untouched key light of a new project becomes its sun, so a sunset needs no more than its preset.
    mp_tool_reply environment_set(mp_tool_environment_set_settings settings = {}) const { auto reply = mp_tool_environment_set(raw, settings); check(raw); return reply; }
    /// Inspect, layer, edit or sample an action. Migrate builds an equivalent strip. Bake creates a separate motion clip and preserves the editable source. For keys, curve modifiers and camera markers use animation_edit and animation_markers.
    mp_tool_reply clip_action(mp_tool_clip_action_settings settings) const { auto reply = mp_tool_clip_action(raw, settings); check(raw); return reply; }
    /// Create a new rational-tick animation clip.
    mp_tool_reply clip_create(mp_tool_clip_create_settings settings) const { auto reply = mp_tool_clip_create(raw, settings); check(raw); return reply; }
    /// Insert or replace an animation keyframe on an object's translation, rotation, scale, lightIntensity, or cameraFocalLength track.
    mp_tool_reply keyframe_insert(mp_tool_keyframe_insert_settings settings) const { auto reply = mp_tool_keyframe_insert(raw, settings); check(raw); return reply; }
    /// Return evaluated world position, matrix and bounds at a clip frame. rawWorldPosition is the pre-constraint origin.
    mp_tool_reply pose_evaluate(mp_tool_pose_evaluate_settings settings = {}) const { auto reply = mp_tool_pose_evaluate(raw, settings); check(raw); return reply; }
    /// Render a picture of the scene, quickly (raster) or realistically (pathtracer), and return it with its details for you to look at.
    mp_tool_reply render_frame(mp_tool_render_frame_settings settings = {}) const { auto reply = mp_tool_render_frame(raw, settings); check(raw); return reply; }
    /// Render one picture with four labeled views of the whole scene: front (+Z), right (+X), top (+Y) and perspective.
    mp_tool_reply render_multiview_contact_sheet(mp_tool_render_multiview_contact_sheet_settings settings = {}) const { auto reply = mp_tool_render_multiview_contact_sheet(raw, settings); check(raw); return reply; }
    /// Render an animated frame range and encode it natively into MP4 (H.264/HEVC) or QuickTime ProRes (.mov).
    mp_tool_reply render_movie(mp_tool_render_movie_settings settings) const { auto reply = mp_tool_render_movie(raw, settings); check(raw); return reply; }
    /// Export the current scene to a glTF 2.0 binary (.glb) file with explicit loss approval. For a game engine, with detail levels, collision or FBX, use game_asset_export.
    mp_tool_reply export_glb(mp_tool_export_glb_settings settings) const { auto reply = mp_tool_export_glb(raw, settings); check(raw); return reply; }
    /// Export the scene (or a specific object) to Wavefront .obj with explicit loss approval.
    mp_tool_reply export_obj(mp_tool_export_obj_settings settings) const { auto reply = mp_tool_export_obj(raw, settings); check(raw); return reply; }
    /// Export the scene (with PBR materials, embedded textures, cameras, lights, and animation timeSamples) to a 64-byte-aligned Apple Quick Look / RealityKit .usdz package.
    mp_tool_reply export_usdz(mp_tool_export_usdz_settings settings) const { auto reply = mp_tool_export_usdz(raw, settings); check(raw); return reply; }
    /// Join two meshes, cut one out of the other, or keep what they share (union, difference, intersection). objectA becomes the result.
    mp_tool_reply mesh_boolean(mp_tool_mesh_boolean_settings settings) const { auto reply = mp_tool_mesh_boolean(raw, settings); check(raw); return reply; }
    /// Slice a mesh along a 3D plane (dot(p - planeOrigin, planeNormal) == 0), optionally clearing inner/outer half-space and capping the cut.
    mp_tool_reply mesh_bisect(mp_tool_mesh_bisect_settings settings) const { auto reply = mp_tool_mesh_bisect(raw, settings); check(raw); return reply; }
    /// Rebuild a mesh into a clean watertight manifold using SDF Surface Nets voxel remeshing.
    mp_tool_reply mesh_voxel_remesh(mp_tool_mesh_voxel_remesh_settings settings) const { auto reply = mp_tool_mesh_voxel_remesh(raw, settings); check(raw); return reply; }
    /// Retopologize a dense mesh into quads that follow curvature, sharp edges and open borders. Creates a new object and hides the source unless replace is true. Works in local space, so apply non-uniform scale first. UV maps come out unmapped unless transferUVs is true.
    mp_tool_reply mesh_quad_remesh(mp_tool_mesh_quad_remesh_settings settings) const { auto reply = mp_tool_mesh_quad_remesh(raw, settings); check(raw); return reply; }
    /// Reduce triangle/face count using topology-preserving Garland-Heckbert Quadric Error Metrics (QEM) decimation.
    mp_tool_reply mesh_decimate(mp_tool_mesh_decimate_settings settings) const { auto reply = mp_tool_mesh_decimate(raw, settings); check(raw); return reply; }
    /// Create a 3D mesh by sweeping a circular profile along a 3D polyline/curve path (pipes, handles, moldings).
    mp_tool_reply object_add_curve_sweep(mp_tool_object_add_curve_sweep_settings settings) const { auto reply = mp_tool_object_add_curve_sweep(raw, settings); check(raw); return reply; }
    /// Create a rotationally symmetric 3D mesh by revolving a 2D [radius, heightY] profile around the +Y axis (vases, cups, spindles).
    mp_tool_reply object_add_lathe(mp_tool_object_add_lathe_settings settings) const { auto reply = mp_tool_object_add_lathe(raw, settings); check(raw); return reply; }
    /// Generate an extruded, optionally beveled 3D typography mesh from text using CoreText glyph outlines.
    mp_tool_reply object_add_3d_text(mp_tool_object_add_3d_text_settings settings) const { auto reply = mp_tool_object_add_3d_text(raw, settings); check(raw); return reply; }
    /// Bake high-poly surface detail onto a low-poly mesh's UV layout (tangentNormal, ambientOcclusion, curvature, or height), optionally assigning the PNG to the low-poly material and/or saving to disk. For color, roughness, metal and glow, or for several objects at once, use detail_bake.
    mp_tool_reply bake_maps(mp_tool_bake_maps_settings settings) const { auto reply = mp_tool_bake_maps(raw, settings); check(raw); return reply; }
    /// Set one bounded path-tracing Ray Portal material. Exit = hit × scale + offset in world space. Set all controls together. Omitted inputs reset to defaults.
    mp_tool_reply material_ray_portal(mp_tool_material_ray_portal_settings settings) const { auto reply = mp_tool_material_ray_portal(raw, settings); check(raw); return reply; }
    /// List shader passes or atomically replace them for tiled EXR rendering. Use an empty array to clear. Omit outputs to inspect.
    mp_tool_reply scene_shader_aovs(mp_tool_scene_shader_aovs_settings settings = {}) const { auto reply = mp_tool_scene_shader_aovs(raw, settings); check(raw); return reply; }
    /// Create a skeletal armature with either a 2-bone arm/leg preset ('twoBone') or an explicit parent-before-child joint chain, returning the skeleton UUID and joint UUIDs.
    mp_tool_reply rig_create_skeleton(mp_tool_rig_create_skeleton_settings settings = {}) const { auto reply = mp_tool_rig_create_skeleton(raw, settings); check(raw); return reply; }
    /// Extrude a bone from a selected rest endpoint, preserving existing skin indices. A tail creates a connected child. A head creates a sibling or a root.
    mp_tool_reply rig_extrude_bone(mp_tool_rig_extrude_bone_settings settings) const { auto reply = mp_tool_rig_extrude_bone(raw, settings); check(raw); return reply; }
    /// Bind a mesh object to a skeleton with automatic smooth distance-envelope skin weights (Linear Blend Skinning or Dual-Quaternion Skinning).
    mp_tool_reply rig_bind_automatic_weights(mp_tool_rig_bind_automatic_weights_settings settings) const { auto reply = mp_tool_rig_bind_automatic_weights(raw, settings); check(raw); return reply; }
    /// Set local pose translation, Euler XYZ rotationDegrees, and/or scale on a named joint in a skeleton.
    mp_tool_reply rig_pose_joint(mp_tool_rig_pose_joint_settings settings) const { auto reply = mp_tool_rig_pose_joint(raw, settings); check(raw); return reply; }
    /// Add or update an Inverse Kinematics (IK) constraint (2-bone analytic or multi-bone FABRIK) targeting a world position or scene object.
    mp_tool_reply rig_add_ik(mp_tool_rig_add_ik_settings settings) const { auto reply = mp_tool_rig_add_ik(raw, settings); check(raw); return reply; }
    /// Add a morph target / shape key to a mesh object using explicit vertexDeltas and/or ergonomic procedural morphs (inflateAmount, taperAmount, scaleDelta, offsetDelta).
    mp_tool_reply shape_key_add(mp_tool_shape_key_add_settings settings) const { auto reply = mp_tool_shape_key_add(raw, settings); check(raw); return reply; }
    /// Set the weight of a shape key of a mesh object. It stays inside the range of the key, which is 0 to 1 unless shape_key_edit changed it.
    mp_tool_reply shape_key_set_weight(mp_tool_shape_key_set_weight_settings settings) const { auto reply = mp_tool_shape_key_set_weight(raw, settings); check(raw); return reply; }
    /// Attach a deterministic procedural scatter GeometryNodeGraph preset to a mesh object, evaluating it to verify and return placementHashHex, instanceCount, and evaluatedTriangleCount.
    mp_tool_reply geo_nodes_create_scatter(mp_tool_geo_nodes_create_scatter_settings settings) const { auto reply = mp_tool_geo_nodes_create_scatter(raw, settings); check(raw); return reply; }
    /// Attach a deterministic 3D procedural noise displacement GeometryNodeGraph preset to a mesh object.
    mp_tool_reply geo_nodes_create_noise_displace(mp_tool_geo_nodes_create_noise_displace_settings settings) const { auto reply = mp_tool_geo_nodes_create_noise_displace(raw, settings); check(raw); return reply; }
    /// Remove any attached GeometryNodeGraph from a mesh object.
    mp_tool_reply geo_nodes_clear(mp_tool_geo_nodes_clear_settings settings) const { auto reply = mp_tool_geo_nodes_clear(raw, settings); check(raw); return reply; }
    /// Create or update a material with a procedural ShaderNodeGraph preset (marble, voronoi, wood, brushedMetal, checker), compile it to Metal Shading Language (MSL), bake baseColor + metallicRoughness PNG textures, embed them in the material, and optionally assign the material to an object.
    mp_tool_reply shader_nodes_create_preset(mp_tool_shader_nodes_create_preset_settings settings) const { auto reply = mp_tool_shader_nodes_create_preset(raw, settings); check(raw); return reply; }
    /// Validate either an object's geometryGraph, a material's shaderGraph, or a custom JSON node graph ({nodes, links}) for cycles, returning isValid, topologicalOrder, or exact cyclePorts.
    mp_tool_reply node_graph_validate(mp_tool_node_graph_validate_settings settings = {}) const { auto reply = mp_tool_node_graph_validate(raw, settings); check(raw); return reply; }
    /// Inspect the compiled Metal Shading Language (MSL) source generated for a material's ShaderNodeGraph.
    mp_tool_reply shader_nodes_inspect_msl(mp_tool_shader_nodes_inspect_msl_settings settings) const { auto reply = mp_tool_shader_nodes_inspect_msl(raw, settings); check(raw); return reply; }
    /// Add a physical rectangular softbox area light aimed at a target point, casting soft penumbra shadows in Hardware Path Tracing and smooth softbox highlights in Real-Time Metal.
    mp_tool_reply add_area_light(mp_tool_add_area_light_settings settings = {}) const { auto reply = mp_tool_add_area_light(raw, settings); check(raw); return reply; }
    /// Configure MacPoly's real-time Metal post-processing stack (SSAO, HDR Bloom, FXAA 3.11, Vignette) and scene exposure EV.
    mp_tool_reply configure_post_process(mp_tool_configure_post_process_settings settings = {}) const { auto reply = mp_tool_configure_post_process(raw, settings); check(raw); return reply; }
    /// One-click deterministic C++20 mesh auto-repair: welds coincident vertices, removes degenerate/duplicate faces, caps open boundary holes, and orients consistent outward normals.
    mp_tool_reply mesh_auto_repair(mp_tool_mesh_auto_repair_settings settings) const { auto reply = mp_tool_mesh_auto_repair(raw, settings); check(raw); return reply; }
    /// Paint normalized 3D vertex bone weights onto a skinned mesh with spherical cubic falloff (add, subtract, smooth, or set), preserving normalized top-4 influences.
    mp_tool_reply rig_paint_weights(mp_tool_rig_paint_weights_settings settings) const { auto reply = mp_tool_rig_paint_weights(raw, settings); check(raw); return reply; }
    /// Run deterministic fixed-step rigid-body dynamics (gravity, ground plane bounce/friction, pairwise collisions) on selected or all mesh objects and bake the resulting motion into an undoable AnimationClip.
    mp_tool_reply physics_simulate_rigid_bodies(mp_tool_physics_simulate_rigid_bodies_settings settings = {}) const { auto reply = mp_tool_physics_simulate_rigid_bodies(raw, settings); check(raw); return reply; }
    /// Run deterministic XPBD cloth/soft-body draping (gravity, wind, pinned top edge, ground & scene obstacle collisions) on a mesh object.
    mp_tool_reply physics_simulate_cloth(mp_tool_physics_simulate_cloth_settings settings) const { auto reply = mp_tool_physics_simulate_cloth(raw, settings); check(raw); return reply; }
    /// Import a USD scene (.usdz, .usda, .usdc or .usd, text or binary): hierarchy, meshes, normals, texture maps, preview materials with textures, cameras, lights, skeletons, blend shapes and animation. Warnings name everything left out.
    mp_tool_reply import_usdz(mp_tool_import_usdz_settings settings) const { auto reply = mp_tool_import_usdz(raw, settings); check(raw); return reply; }
    /// Import a binary FBX file, versions 7.3 to 7.7: hierarchy, meshes, materials, textures, skeletons, skin weights, shape keys and clips. Adds to the scene in one undo step unless replaceScene is true. Warnings name everything left out.
    mp_tool_reply import_fbx(mp_tool_import_fbx_settings settings) const { auto reply = mp_tool_import_fbx(raw, settings); check(raw); return reply; }
    /// One-click multi-platform Asset Delivery Pipeline: validates the scene and atomically produces validated .glb, 64-byte-aligned .usdz, meter-scale .obj, a 2x2 multiview contact sheet PNG preview, and a SHA-256 checksummed delivery-manifest.json.
    mp_tool_reply deliver_asset_package(mp_tool_deliver_asset_package_settings settings) const { auto reply = mp_tool_deliver_asset_package(raw, settings); check(raw); return reply; }
    /// Add a closed box with rounded edges and a UV map.
    mp_tool_reply object_add_rounded_box(mp_tool_object_add_rounded_box_settings settings = {}) const { auto reply = mp_tool_object_add_rounded_box(raw, settings); check(raw); return reply; }
    /// Add a watertight, manifold parametric mechanical spur gear (with optional center shaft bore) oriented around the +Y axis.
    mp_tool_reply object_add_gear(mp_tool_object_add_gear_settings settings = {}) const { auto reply = mp_tool_object_add_gear(raw, settings); check(raw); return reply; }
    /// Add a parametric 3D helical spring/coil mesh swept with parallel-transport framing and capped ends.
    mp_tool_reply object_add_helix(mp_tool_object_add_helix_settings settings = {}) const { auto reply = mp_tool_object_add_helix(raw, settings); check(raw); return reply; }
    /// One-click Auto Studio Stage: automatically measures visible scene subjects and atomically installs a scaled seamless studio cyclorama backdrop, 3-point Rect Area Softbox lighting rig (Key/Fill/Rim), auto-framed 50mm Hero Camera with calibrated Path Tracer focus distance, and Cinema Post-FX.
    mp_tool_reply studio_stage_scene(mp_tool_studio_stage_scene_settings settings = {}) const { auto reply = mp_tool_studio_stage_scene(raw, settings); check(raw); return reply; }
    /// One-click 360° seamless looping turntable animation generator: creates an auto-framed orbital 50mm camera clip or object spin clip ready for MP4/HEVC/ProRes export.
    mp_tool_reply animation_create_turntable(mp_tool_animation_create_turntable_settings settings = {}) const { auto reply = mp_tool_animation_create_turntable(raw, settings); check(raw); return reply; }
    /// One-click Smart UV Auto-Seam, LSCM Unwrap, Texel Density Equalizer, and Island Packer: automatically detects dihedral angle seams, unwraps all islands, cuts further wherever a piece would fold over itself so that no faces overlap, normalizes texel density, and packs with clean pixel padding.
    mp_tool_reply uv_smart_unwrap(mp_tool_uv_smart_unwrap_settings settings) const { auto reply = mp_tool_uv_smart_unwrap(raw, settings); check(raw); return reply; }
    /// Add a classical fluted architectural column (square plinth + molded base + sinusoidally fluted shaft with entasis + square abacus capital) resting on Y = 0.
    mp_tool_reply object_add_fluted_column(mp_tool_object_add_fluted_column_settings settings = {}) const { auto reply = mp_tool_object_add_fluted_column(raw, settings); check(raw); return reply; }
    /// Add an architectural helical spiral staircase (central structural column + radial treads + outer balusters and swept spiral handrail) resting on Y = 0.
    mp_tool_reply object_add_spiral_staircase(mp_tool_object_add_spiral_staircase_settings settings = {}) const { auto reply = mp_tool_object_add_spiral_staircase(raw, settings); check(raw); return reply; }
    /// Add a deterministic branching 3D courtyard tree (material slot 0 = bark trunk & limbs, material slot 1 = organic foliage canopy clusters) resting on Y = 0.
    mp_tool_reply object_add_procedural_tree(mp_tool_object_add_procedural_tree_settings settings = {}) const { auto reply = mp_tool_object_add_procedural_tree(raw, settings); check(raw); return reply; }
    /// Add a deterministic multi-biome procedural 3D landscape mesh (slot 0 = valley meadow, slot 1 = cliff rock, slot 2 = summit snow) with optional diorama base skirt.
    mp_tool_reply object_add_terrain(mp_tool_object_add_terrain_settings settings = {}) const { auto reply = mp_tool_object_add_terrain(raw, settings); check(raw); return reply; }
    /// One-click Articulated IK Character / Studio Robot Rig: atomically creates a sculpted 3-slot PBR character mesh, 15-joint hierarchical SkeletonResource, Dual-Quaternion automatic skin binding, 2-Bone Analytic IK pose constraints, and idle animation clip.
    mp_tool_reply rig_add_articulated_character(mp_tool_rig_add_articulated_character_settings settings = {}) const { auto reply = mp_tool_rig_add_articulated_character(raw, settings); check(raw); return reply; }
    /// Precision multi-object alignment and distribution using evaluated world bounding boxes (groundOnY0, alignCenterX, alignCenterZ, distributeX, distributeZ, stackY) in one atomic undoable transaction.
    mp_tool_reply scene_align_and_distribute(mp_tool_scene_align_and_distribute_settings settings) const { auto reply = mp_tool_scene_align_and_distribute(raw, settings); check(raw); return reply; }
    /// Point a camera at chosen objects, or at all visible meshes, from any angle. Everything named is inside the picture unless you pass a smaller distanceScale. Returns the focusDistance for depth of field.
    mp_tool_reply camera_frame_subject(mp_tool_camera_frame_subject_settings settings = {}) const { auto reply = mp_tool_camera_frame_subject(raw, settings); check(raw); return reply; }
    /// Export evaluated visible scene geometry to a Binary or ASCII .stl file for 3D printing slicers (default unitScale = 1000.0 for millimeters).
    mp_tool_reply export_stl(mp_tool_export_stl_settings settings) const { auto reply = mp_tool_export_stl(raw, settings); check(raw); return reply; }
    /// Import a Binary or ASCII .stl file (auto-detected) with spatial vertex welding into a clean manifold mesh object.
    mp_tool_reply import_stl(mp_tool_import_stl_settings settings) const { auto reply = mp_tool_import_stl(raw, settings); check(raw); return reply; }
    /// One-click 3D-Printing Readiness Validator: checks every visible mesh for watertightness, non-manifold/open boundary edges, build-plate fit in mm, exact volume in cm³, and estimated PLA filament weight in grams.
    mp_tool_reply scene_print_prep_check(mp_tool_scene_print_prep_check_settings settings = {}) const { auto reply = mp_tool_scene_print_prep_check(raw, settings); check(raw); return reply; }
    /// Configure physically-based analytical exponential height fog and atmospheric haze shared identically across both Real-Time Metal and Hardware Metal Path Tracer 2.0.
    mp_tool_reply configure_atmosphere(mp_tool_configure_atmosphere_settings settings = {}) const { auto reply = mp_tool_configure_atmosphere(raw, settings); check(raw); return reply; }
    /// Add a watertight, razor-faceted Round Brilliant Diamond or Emerald Step-Cut Gemstone engineered for physical dielectric Path Tracing (IOR 1.77–2.42).
    mp_tool_reply object_add_gemstone(mp_tool_object_add_gemstone_settings settings = {}) const { auto reply = mp_tool_object_add_gemstone(raw, settings); check(raw); return reply; }
    /// Add a watertight classical semicircular or pointed Gothic stone archway resting cleanly on Y = 0.
    mp_tool_reply object_add_archway(mp_tool_object_add_archway_settings settings = {}) const { auto reply = mp_tool_object_add_archway(raw, settings); check(raw); return reply; }
    /// Add a watertight icosahedral Geodesic Sphere or thin-walled crystal Geodesic Hemisphere Cloche Dome resting on Y = 0.
    mp_tool_reply object_add_geodesic_dome(mp_tool_object_add_geodesic_dome_settings settings = {}) const { auto reply = mp_tool_object_add_geodesic_dome(raw, settings); check(raw); return reply; }
    /// Add a watertight Venetian arched stone footbridge with curved deck arch, open canal soffit, and twin stone parapets resting on Y = 0.
    mp_tool_reply object_add_arched_bridge(mp_tool_object_add_arched_bridge_settings settings = {}) const { auto reply = mp_tool_object_add_arched_bridge(raw, settings); check(raw); return reply; }
    /// Add a watertight, smooth-shaded double-ended Venetian Gondola boat hull with gracefully swept prow and stern sheer.
    mp_tool_reply object_add_boat_hull(mp_tool_object_add_boat_hull_settings settings = {}) const { auto reply = mp_tool_object_add_boat_hull(raw, settings); check(raw); return reply; }
    /// Add a watertight ornate Venetian canal streetlamp post resting on Y = 0 with two material slots (slot 0 = wrought iron shaft/arm/cap, slot 1 = glowing hexagonal lantern glass).
    mp_tool_reply object_add_lantern_post(mp_tool_object_add_lantern_post_settings settings = {}) const { auto reply = mp_tool_object_add_lantern_post(raw, settings); check(raw); return reply; }
    /// Add a watertight thin-walled crystal wine goblet resting on Y = 0 with hollow interior bowl engineered for physical dielectric Path Tracing.
    mp_tool_reply object_add_wine_glass(mp_tool_object_add_wine_glass_settings settings = {}) const { auto reply = mp_tool_object_add_wine_glass(raw, settings); check(raw); return reply; }
    /// Add a watertight Mid-Century Modern lounge chair resting on Y = 0 with splayed tapered wood legs, sculpted armrests (slot 0), and contoured upholstery cushions (slot 1).
    mp_tool_reply object_add_midcentury_chair(mp_tool_object_add_midcentury_chair_settings settings = {}) const { auto reply = mp_tool_object_add_midcentury_chair(raw, settings); check(raw); return reply; }
    /// Add a watertight designer spun-metal dome pendant light fixture with ceiling canopy, suspension rod, thin-walled dome shade (slot 0), and glowing Edison bulb (slot 1).
    mp_tool_reply object_add_pendant_lamp(mp_tool_object_add_pendant_lamp_settings settings = {}) const { auto reply = mp_tool_object_add_pendant_lamp(raw, settings); check(raw); return reply; }
    /// Deterministically scatter linked instances of a source mesh object over a rectangular or circular footprint (or the top surface of a target surface object) in a single atomic undoable batch transaction.
    mp_tool_reply scene_scatter_objects(mp_tool_scene_scatter_objects_settings settings) const { auto reply = mp_tool_scene_scatter_objects(raw, settings); check(raw); return reply; }
    /// Atomically replace every material slot reference to `fromMaterial` with `toMaterial` across all mesh objects in the scene in one undoable batch transaction.
    mp_tool_reply scene_batch_material_replace(mp_tool_scene_batch_material_replace_settings settings) const { auto reply = mp_tool_scene_batch_material_replace(raw, settings); check(raw); return reply; }
    /// Add a watertight, 3D-printable turned Staunton chess piece (king, queen, rook, bishop, knight, or pawn) resting cleanly on Y = 0.
    mp_tool_reply object_add_chess_piece(mp_tool_object_add_chess_piece_settings settings) const { auto reply = mp_tool_object_add_chess_piece(raw, settings); check(raw); return reply; }
    /// Add a complete inlaid 8×8 luxury chessboard and all 32 instanced Staunton chess pieces in a single atomic undoable transaction.
    mp_tool_reply scene_add_chess_set(mp_tool_scene_add_chess_set_settings settings = {}) const { auto reply = mp_tool_scene_add_chess_set(raw, settings); check(raw); return reply; }
    /// Add a watertight Steinway-style Concert Grand Piano resting on Y = 0 with S-curved bentwood rim, open angled lid, brass prop stick, cast-gold acoustic harp, 5-octave ivory/ebony keyboard, fluted legs with brass casters, and 3-pedal lyre (slot 0 = lacquer body, slot 1 = cast gold harp & brass, slot 2 = ivory keys).
    mp_tool_reply object_add_grand_piano(mp_tool_object_add_grand_piano_settings settings = {}) const { auto reply = mp_tool_object_add_grand_piano(raw, settings); check(raw); return reply; }
    /// Add a watertight tufted concert piano bench resting on Y = 0 with 4 tapered legs (slot 0 = wood frame, slot 1 = leather seat cushion).
    mp_tool_reply object_add_piano_bench(mp_tool_object_add_piano_bench_settings settings = {}) const { auto reply = mp_tool_object_add_piano_bench(raw, settings); check(raw); return reply; }
    /// Add a watertight striped coastal lighthouse tower resting on Y = 0 with cantilevered gallery deck, glowing Fresnel lantern room, and cupola spire (slot 0 = white masonry, slot 1 = crimson stripes & cupola, slot 2 = glowing beacon glass).
    mp_tool_reply object_add_lighthouse(mp_tool_object_add_lighthouse_settings settings = {}) const { auto reply = mp_tool_object_add_lighthouse(raw, settings); check(raw); return reply; }
    /// Add a watertight rugged basalt coastal sea-cliff island with a flat lighthouse summit plateau at Y = height and base at Y = 0.
    mp_tool_reply object_add_cliff_island(mp_tool_object_add_cliff_island_settings settings = {}) const { auto reply = mp_tool_object_add_cliff_island(raw, settings); check(raw); return reply; }
    /// Add a watertight 2-slot Classical Tiered Courtyard Fountain resting on Y = 0 (slot 0 = carved stone basin, baluster stem, tiered bowls & finial; slot 1 = still water pools & rising plume).
    mp_tool_reply object_add_fountain(mp_tool_object_add_fountain_settings settings = {}) const { auto reply = mp_tool_object_add_fountain(raw, settings); check(raw); return reply; }
    /// Add a watertight 2-slot Neoclassical Botanical Planter Urn resting on Y = 0 (slot 0 = sculpted vessel & rolled lip; slot 1 = rich potting soil mound).
    mp_tool_reply object_add_planter(mp_tool_object_add_planter_settings settings = {}) const { auto reply = mp_tool_object_add_planter(raw, settings); check(raw); return reply; }
    /// Add a watertight 2-slot curved swept-eave Japanese Pagoda Roof (`Irimoya` upturned corners + ridge beam & finials) resting on Y = 0 (slot 0 = roof tiles & ridge, slot 1 = timber soffit underside).
    mp_tool_reply object_add_pagoda_roof(mp_tool_object_add_pagoda_roof_settings settings = {}) const { auto reply = mp_tool_object_add_pagoda_roof(raw, settings); check(raw); return reply; }
    /// Add a watertight 2-slot Traditional Japanese Shinto Torii Gate resting on Y = 0 with inward-leaning pillars, curved upturned kasagi lintel, tie-beam, plaque & granite bases (slot 0 = vermilion lacquer, slot 1 = obsidian cap & granite bases).
    mp_tool_reply object_add_torii_gate(mp_tool_object_add_torii_gate_settings settings = {}) const { auto reply = mp_tool_object_add_torii_gate(raw, settings); check(raw); return reply; }
    /// Add a watertight 2-slot Artisanal Ceramic / Jade Teapot resting on Y = 0 with bulbous body, S-curved spout, arched handle (slot 0), and domed lid with pearl finial knob (slot 1).
    mp_tool_reply object_add_ceramic_teapot(mp_tool_object_add_ceramic_teapot_settings settings = {}) const { auto reply = mp_tool_object_add_ceramic_teapot(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Sculpted Melted-Top Pillar Candle resting on Y = 0 (slot 0 = beeswax body, slot 1 = braided wick, slot 2 = teardrop glowing candle flame).
    mp_tool_reply object_add_pillar_candle(mp_tool_object_add_pillar_candle_settings settings = {}) const { auto reply = mp_tool_object_add_pillar_candle(raw, settings); check(raw); return reply; }
    /// Add a watertight 4-slot Concept Electric Hypercar Coupe body aligned along +Z (slot 0 = clearcoat bodywork & GT wing, slot 1 = panoramic cockpit glass canopy, slot 2 = emissive front & rear LED lightbar blades, slot 3 = carbon-fiber aero splitter, skirts & diffuser).
    mp_tool_reply object_add_concept_supercar(mp_tool_object_add_concept_supercar_settings settings = {}) const { auto reply = mp_tool_object_add_concept_supercar(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Forged Performance Alloy Wheel & Tire resting on Y = 0 with axle along X (slot 0 = performance rubber tire, slot 1 = forged split-spoke alloy rim & hub, slot 2 = ventilated brake rotor & caliper).
    mp_tool_reply object_add_alloy_wheel(mp_tool_object_add_alloy_wheel_settings settings = {}) const { auto reply = mp_tool_object_add_alloy_wheel(raw, settings); check(raw); return reply; }
    /// Add a watertight 2-slot Medieval Cylindrical Castle Keep / Turret Tower resting on Y = 0 (slot 0 = battered masonry shaft, corbel collar & crenelated merlons; slot 1 = steep conical slate roof & finial).
    mp_tool_reply object_add_castle_tower(mp_tool_object_add_castle_tower_settings settings = {}) const { auto reply = mp_tool_object_add_castle_tower(raw, settings); check(raw); return reply; }
    /// Add a watertight Crenelated Stone Castle Curtain Wall Segment resting on Y = 0 aligned along X with battered foundation plinth, corbel cornice, and dual rows of merlons.
    mp_tool_reply object_add_battlement_wall(mp_tool_object_add_battlement_wall_settings settings = {}) const { auto reply = mp_tool_object_add_battlement_wall(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Leica-style Classic Rangefinder Camera Body resting on Y = 0 facing +Z (slot 0 = machined titanium/chrome top & base plates, dials & lens mount; slot 1 = textured vulcanite/carbon-fiber body grip; slot 2 = optical viewfinder glass windows).
    mp_tool_reply object_add_vintage_camera(mp_tool_object_add_vintage_camera_settings settings = {}) const { auto reply = mp_tool_object_add_vintage_camera(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Multi-Ring Prime Cinema Camera Lens Barrel resting vertically on Y = 0 (rotate X +90° to mount horizontally onto a camera facing +Z; slot 0 = anodized black barrel & focus rings; slot 1 = machined chrome/brass bayonet & accent collar; slot 2 = curved multi-coated front optical glass element).
    mp_tool_reply object_add_camera_lens(mp_tool_object_add_camera_lens_settings settings = {}) const { auto reply = mp_tool_object_add_camera_lens(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Stradivarius-style Classical Concert Violin standing upright on Y = 0 facing +Z (slot 0 = flamed amber arched soundbox, neck & spiral scroll; slot 1 = African ebony fingerboard, chinrest, tailpiece, pegs & F-holes; slot 2 = carved bridge, 4 taut metallic strings & fine-tuner bar).
    mp_tool_reply object_add_violin(mp_tool_object_add_violin_settings settings = {}) const { auto reply = mp_tool_object_add_violin(raw, settings); check(raw); return reply; }
    /// Add a watertight 2-slot Pernambuco Concert Violin Bow resting along +Y (slot 0 = cambered wood stick, swan-head tip & frog; slot 1 = taut horsehair ribbon, silver thumb winding & pearl adjuster).
    mp_tool_reply object_add_violin_bow(mp_tool_object_add_violin_bow_settings settings = {}) const { auto reply = mp_tool_object_add_violin_bow(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Luxury Sailing Yacht resting on waterline Y = 0 facing +Z (slot 0 = sculpted hull & cabin coachroof; slot 1 = carbon mast, boom, spreaders & rigging; slot 2 = billowing aerodynamic 3D mainsail & jib headsail).
    mp_tool_reply object_add_sailing_yacht(mp_tool_object_add_sailing_yacht_settings settings = {}) const { auto reply = mp_tool_object_add_sailing_yacht(raw, settings); check(raw); return reply; }
    /// Add a watertight 2-slot Weathered Timber Harbor Pier / Jetty resting on pilings with deck at Y = deckHeight (slot 0 = planked timber deck, stringer beams & pilings; slot 1 = cast-iron mooring bollards & piling caps).
    mp_tool_reply object_add_harbor_pier(mp_tool_object_add_harbor_pier_settings settings = {}) const { auto reply = mp_tool_object_add_harbor_pier(raw, settings); check(raw); return reply; }
    /// Inspect the entire active scene in milliseconds for rendering, lighting, material, camera, scale, and geometry health issues, returning actionable recommendations for AI agents and studio artists.
    mp_tool_reply scene_health_audit() const { auto reply = mp_tool_scene_health_audit(raw); check(raw); return reply; }
    /// One-click bounds-calibrated 3-point cinema lighting director: measures visible scene bounds and atomically places mathematically scaled Key, Rim, and Fill Rect Area Lights + matching HDRI dome & AgX/Anamorphic Post-FX.
    mp_tool_reply scene_auto_light(mp_tool_scene_auto_light_settings settings = {}) const { auto reply = mp_tool_scene_auto_light(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Stepped Art-Deco Skyscraper resting on Y = 0 (slot 0 = stepped limestone/granite tiers & corner piers; slot 1 = glowing vertical Art-Deco window strips; slot 2 = brushed chrome/gold sunburst crown & soaring needle spire).
    mp_tool_reply object_add_art_deco_skyscraper(mp_tool_object_add_art_deco_skyscraper_settings settings = {}) const { auto reply = mp_tool_object_add_art_deco_skyscraper(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot 1930s Art-Deco Chrome Streamliner Rocket Ship standing upright on 3 swept tail fins resting on Y = 0 (slot 0 = sculpted ogive fuselage & 3 swept delta fins; slot 1 = brass/crimson racing bands, nose spire, porthole bezel & nozzle bell; slot 2 = glowing porthole glass & plasma thruster core).
    mp_tool_reply object_add_retro_rocket(mp_tool_object_add_retro_rocket_settings settings = {}) const { auto reply = mp_tool_object_add_retro_rocket(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot 19th-Century 4-6-0 Express Steam Locomotive resting on rail top Y = 0 facing +Z (slot 0 = iron boiler, chimney stack, cab & cowcatcher; slot 1 = brass bands, steam domes, coupling rods & 10 wheels; slot 2 = glowing golden headlamp & firebox cab windows).
    mp_tool_reply object_add_steam_locomotive(mp_tool_object_add_steam_locomotive_settings settings = {}) const { auto reply = mp_tool_object_add_steam_locomotive(raw, settings); check(raw); return reply; }
    /// Add a watertight 2-slot Multi-Arch Alpine Stone Railway Viaduct resting on Y = 0 aligned along X (slot 0 = battered masonry piers, semicircular arches & parapet; slot 1 = twin steel railway rails & timber sleepers atop Y = height).
    mp_tool_reply object_add_stone_viaduct(mp_tool_object_add_stone_viaduct_settings settings = {}) const { auto reply = mp_tool_object_add_stone_viaduct(raw, settings); check(raw); return reply; }
    /// Add a watertight 2-slot Monumental Stepped Pyramid resting on Y = 0 (slot 0 = terraced limestone masonry courses & front ceremonial stairway; slot 1 = gleaming 24k gold pyramidion capstone & gilded sanctuary lintel).
    mp_tool_reply object_add_pyramid(mp_tool_object_add_pyramid_settings settings = {}) const { auto reply = mp_tool_object_add_pyramid(raw, settings); check(raw); return reply; }
    /// Add a watertight 2-slot Classical Egyptian / Roman Monolithic Tapered Obelisk resting on Y = 0 (slot 0 = stepped granite pedestal & tapered monolithic shaft; slot 1 = 24k gold pyramidion apex cap & gilded relief collar).
    mp_tool_reply object_add_obelisk(mp_tool_object_add_obelisk_settings settings = {}) const { auto reply = mp_tool_object_add_obelisk(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Montgolfier / Cappadocia Grand Hot-Air Balloon resting on gondola base Y = 0 (slot 0 = 16-gore scalloped silk envelope engineered for backlit SSS; slot 1 = woven wicker basket, cables, burner ring & equatorial trim band; slot 2 = blazing propane burner flame).
    mp_tool_reply object_add_hot_air_balloon(mp_tool_object_add_hot_air_balloon_settings settings = {}) const { auto reply = mp_tool_object_add_hot_air_balloon(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Versailles Grand Ballroom Crystal & Brass Chandelier with finial at Y = 0 and ceiling canopy at Y = height (slot 0 = gilt-brass baluster column & curved candle arms; slot 1 = faceted crystal prism drops & finial; slot 2 = warm taper candle flames).
    mp_tool_reply object_add_chandelier(mp_tool_object_add_chandelier_settings settings = {}) const { auto reply = mp_tool_object_add_chandelier(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Versailles / Victorian Grand Library Bookshelf resting on Y = 0, facing +Z (slot 0 = carved walnut cabinet frame, fluted pilasters, plinth, shelves & overhanging crown cornice; slot 1 = varied leather-bound book volumes; slot 2 = gilded brass rolling library ladder, rail & bookends).
    mp_tool_reply object_add_bookshelf(mp_tool_object_add_bookshelf_settings settings = {}) const { auto reply = mp_tool_object_add_bookshelf(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Carved Carrara Marble Palace Fireplace & Blazing Hearth resting on Y = 0, facing +Z (slot 0 = marble hearth slab, fluted Ionic jambs, keystone lintel, mantelshelf & overmantel frame; slot 1 = cast-iron fireback, forged grate, finial andirons & firewood logs; slot 2 = glowing ember bed & sculpted fire tongues).
    mp_tool_reply object_add_fireplace(mp_tool_object_add_fireplace_settings settings = {}) const { auto reply = mp_tool_object_add_fireplace(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Deep-Sea Research Submersible (Alvin / Nautilus style) resting on landing skids at Y = 0, facing +Z (slot 0 = riveted pressure-hull sphere, aft hydro nacelle, propeller, conning tower, diving planes, skids & articulated robotic claw arms; slot 1 = hemispherical acrylic viewport dome & flank portholes; slot 2 = dual bow halogen floodlights & warm cabin console glow).
    mp_tool_reply object_add_submersible(mp_tool_object_add_submersible_settings settings = {}) const { auto reply = mp_tool_object_add_submersible(raw, settings); check(raw); return reply; }
    /// Add a watertight 2-slot Sculptural Staghorn Coral Reef & Bioluminescent Anemone Cluster resting on Y = 0 (slot 0 = porous reef mound & organically bifurcating staghorn coral branches; slot 1 = glowing bioluminescent sea-anemone & tube-coral polyps).
    mp_tool_reply object_add_coral_reef(mp_tool_object_add_coral_reef_settings settings = {}) const { auto reply = mp_tool_object_add_coral_reef(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Master-Forged Japanese Katana resting on a two-tier lacquered Kake display stand at Y = 0 (slot 0 = curved shinogi-zukuri blade with razor kissaki tip engineered for V5.3 `damascusSteel`; slot 1 = gilt-bronze tsuba handguard, habaki collar & wrapped hilt fittings; slot 2 = glossy black-lacquered katana-kake stand & resting curved saya scabbard).
    mp_tool_reply object_add_katana(mp_tool_object_add_katana_settings settings = {}) const { auto reply = mp_tool_object_add_katana(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Renaissance Brass Armillary & Library Terrestrial Globe resting on Y = 0 (slot 0 = turned walnut tripod pedestal, baluster column & horizontal zodiac horizon ring; slot 1 = graduated brass meridian arc, polar axis rod & compass medallion; slot 2 = 23.5° tilted terrestrial globe sphere).
    mp_tool_reply object_add_antique_globe(mp_tool_object_add_antique_globe_settings settings = {}) const { auto reply = mp_tool_object_add_antique_globe(raw, settings); check(raw); return reply; }
    /// One-click hardware ray-traced 360° turntable MP4 export (zero keyframe setup required): automatically measures scene bounds, orbits a camera 360° around the hero, ray-traces every frame on Apple Silicon Metal with cached BLASes, and encodes an atomic H.264/HEVC MP4.
    mp_tool_reply render_turntable_mp4(mp_tool_render_turntable_mp4_settings settings) const { auto reply = mp_tool_render_turntable_mp4(raw, settings); check(raw); return reply; }
    /// One-click intelligent scene material palette & cinema color-grade harmonizer: atomically harmonizes scene material albedos, roughness coherence, and matching Cinema Color Look LUT in a single undoable transaction.
    mp_tool_reply scene_palette_harmonize(mp_tool_scene_palette_harmonize_settings settings = {}) const { auto reply = mp_tool_scene_palette_harmonize(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Deep-Space Telecommunications & Science Satellite with thruster base at Y = 0 (slot 0 = octagonal gold-Kapton MLI bus, parabolic high-gain dish & solar yokes; slot 1 = twin giant articulated photovoltaic solar array wings engineered for V5.4 `circuitTrace`; slot 2 = star-tracker optical lens, RF feed & telemetry beacon).
    mp_tool_reply object_add_satellite(mp_tool_object_add_satellite_settings settings = {}) const { auto reply = mp_tool_object_add_satellite(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Apollo / Artemis Lunar Exploration Rover resting on 4 wide lunar wire-mesh wheels at Y = 0, facing +Z (slot 0 = tubular titanium chassis, twin crew seats, gold-foil battery bay, steering console & deployed umbrella high-gain dish; slot 1 = 4 wide lunar mesh wheels; slot 2 = twin LED floodlights, stereo nav-cam lenses & glowing telemetry console).
    mp_tool_reply object_add_lunar_rover(mp_tool_object_add_lunar_rover_settings settings = {}) const { auto reply = mp_tool_object_add_lunar_rover(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Big Ben / Gothic Grand Clock Tower resting on Y = 0 (slot 0 = buttressed masonry shaft, clock gallery, belfry & pyramidal spire engineered for `brick`/`scales`; slot 1 = 4 gilded-bronze circular clock bezels, 12 hour markers, 10:10 clock hands & spire finial; slot 2 = 4 luminous backlit opal clock dials).
    mp_tool_reply object_add_clock_tower(mp_tool_object_add_clock_tower_settings settings = {}) const { auto reply = mp_tool_object_add_clock_tower(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot 1920s Heritage Electric Streetcar / Tram resting on steel rail wheels at Y = 0, facing +Z (slot 0 = painted lower body apron, clerestory roof, cowcatcher & bogie rail wheels; slot 1 = teak window mullions, brass grab rails & trolley pantograph pole; slot 2 = warm vintage Edison cabin windows & blazing cyclops headlamps).
    mp_tool_reply object_add_streetcar(mp_tool_object_add_streetcar_settings settings = {}) const { auto reply = mp_tool_object_add_streetcar(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot 1920s Barnstormer / Aerobatic Biplane resting on landing wheels at Y = 0, facing +Z (slot 0 = sculpted tapered fuselage, twin stacked wings, tail fin & stabilizer; slot 1 = brushed-aluminum radial engine cowling, 7 radial cylinders, 2-blade propeller, interplane struts & tires; slot 2 = wingtip navigation beacons & cockpit gauge glow).
    mp_tool_reply object_add_biplane(mp_tool_object_add_biplane_settings settings = {}) const { auto reply = mp_tool_object_add_biplane(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Art-Nouveau Louis Comfort Tiffany Leaded Stained-Glass Table Lamp resting on Y = 0 (slot 0 = cast antique bronze lily-pad base, fluted stem, top crown finial & pull chains; slot 1 = scalloped domed stained-glass shade engineered for V5.2 `stainedGlass`; slot 2 = warm glowing Edison filament bulb core).
    mp_tool_reply object_add_tiffany_lamp(mp_tool_object_add_tiffany_lamp_settings settings = {}) const { auto reply = mp_tool_object_add_tiffany_lamp(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Gilded Lyon & Healy Concert Grand Harp resting on lion-paw feet at Y = 0 (slot 0 = fluted classical pillar column, baroque scroll crown, S-curved harmonic neck arch, base pedestal & 7 pedals; slot 1 = tapered acoustic spruce soundboard body; slot 2 = 24 taut shimmering gold concert harp strings).
    mp_tool_reply object_add_concert_harp(mp_tool_object_add_concert_harp_settings settings = {}) const { auto reply = mp_tool_object_add_concert_harp(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Grand Astronomical Observatory Rotunda & Split-Slit Telescope Dome resting on Y = 0, facing +Z (slot 0 = circular neoclassical masonry drum, pilasters, cornice & portico; slot 1 = ribbed copper/bronze hemispherical observatory dome & shutter track arch ribs; slot 2 = tilted brass equatorial refracting telescope emerging through the dome slit).
    mp_tool_reply object_add_observatory_dome(mp_tool_object_add_observatory_dome_settings settings = {}) const { auto reply = mp_tool_object_add_observatory_dome(raw, settings); check(raw); return reply; }
    /// Atomically create a bounds-calibrated 5-angle studio camera rig (OrbitFront, OrbitThreeQuarter, OrbitProfile, OrbitRear, OrbitTop) aimed precisely at the visible scene center, activating the hero three-quarter camera.
    mp_tool_reply camera_create_orbit_ring(mp_tool_camera_create_orbit_ring_settings settings = {}) const { auto reply = mp_tool_camera_create_orbit_ring(raw, settings); check(raw); return reply; }
    /// One-click client-ready showcase delivery bundle: atomically writes native .macpoly source, Apple Quick Look .usdz, Khronos .glb, Hardware Metal Path-Traced Beauty .png, and bundle-manifest.json with SHA-256 checksums into a target directory.
    mp_tool_reply scene_export_showcase_bundle(mp_tool_scene_export_showcase_bundle_settings settings) const { auto reply = mp_tool_scene_export_showcase_bundle(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Victorian Steampunk Dirigible Airship resting with gondola keel on Y = 0, nose facing +Z (slot 0 = fluted rigid envelope hull, 4 tail stabilizer fins & passenger gondola; slot 1 = brass nose cone, girth bands, cupola, diagonal suspension struts & twin rear engine nacelles with 4-blade brass propellers; slot 2 = glowing cabin portholes, bow searchlight & stern beacon).
    mp_tool_reply object_add_airship(mp_tool_object_add_airship_settings settings = {}) const { auto reply = mp_tool_object_add_airship(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot 3-Masted Renaissance Treasure Galleon resting on Y = 0, bow facing +Z (slot 0 = flared timber hull, tiered stern castle, bowsprit, 3 tapered masts, crow's nests & yardarms; slot 1 = 6 billowing curved square-rigged canvas sails & spritsail; slot 2 = gilded bow figurehead, stern gallery trim, captain's lantern & masthead pennants).
    mp_tool_reply object_add_galleon(mp_tool_object_add_galleon_settings settings = {}) const { auto reply = mp_tool_object_add_galleon(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Grand Cathedral Pipe Organ resting on Y = 0, facing +Z (slot 0 = carved Gothic oak casework, twin flanking pedal pipe towers with pinnacle spires, central crowned prospect bay & organist bench; slot 1 = 35 graduated gleaming cylindrical organ pipes with conical feet across 5 symmetrical cathedral bays; slot 2 = 3-manual tiered ivory/ebony keyboards, draw-knob stop jambs, gilded finials & music desk).
    mp_tool_reply object_add_pipe_organ(mp_tool_object_add_pipe_organ_settings settings = {}) const { auto reply = mp_tool_object_add_pipe_organ(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Monumental Gothic Tracery Rose Window resting on Y = 0, facing +Z (slot 0 = deep molded ashlar stone wheel frame, concentric tracery rings & 12 radiating mullions; slot 1 = gilded inner filigree collar & 12 outer rosette medallions; slot 2 = watertight solid stained-glass disc that casts colored stained-glass caustic shadows in Path Tracer 2.0 when given a transmissive stainedGlass material).
    mp_tool_reply object_add_rose_window(mp_tool_object_add_rose_window_settings settings = {}) const { auto reply = mp_tool_object_add_rose_window(raw, settings); check(raw); return reply; }
    /// Set mesh objects on the ground, so that nothing floats or sinks in. One undo step.
    mp_tool_reply scene_auto_place_on_ground(mp_tool_scene_auto_place_on_ground_settings settings = {}) const { auto reply = mp_tool_scene_auto_place_on_ground(raw, settings); check(raw); return reply; }
    /// Render a 2×2 Hardware Metal Path-Traced 4-angle Studio Contact Sheet (Front, Three-Quarter, Profile, Elevated) composed into one crisp PNG, with optional file save and inline base64 preview.
    mp_tool_reply render_pathtraced_contact_sheet(mp_tool_render_pathtraced_contact_sheet_settings settings = {}) const { auto reply = mp_tool_render_pathtraced_contact_sheet(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Belle-Époque / Alhambra Octagonal Pavilion Gazebo resting on Y = 0 (slot 0 = two-tier stepped octagonal stone dais, column plinths & 6 carved parapet balustrades with open ±Z entrances; slot 1 = 8 slender pavilion columns, octagonal frieze, arched scroll ribs & spire finial; slot 2 = curved ribbed cupola dome roof).
    mp_tool_reply object_add_gazebo(mp_tool_object_add_gazebo_settings settings = {}) const { auto reply = mp_tool_object_add_gazebo(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Imperial Japanese Moon-Arch Timber Footbridge (Taiko-bashi) resting on Y = 0, spanning along X (slot 0 = curved planked wooden arch deck, underside stringers & bank abutments; slot 1 = sweeping lacquered curved handrails & 14 carved balustrade posts; slot 2 = 14 gilded bronze Giboshi onion finials & center crest medallions).
    mp_tool_reply object_add_pagoda_bridge(mp_tool_object_add_pagoda_bridge_settings settings = {}) const { auto reply = mp_tool_object_add_pagoda_bridge(raw, settings); check(raw); return reply; }
    /// Atomically generate a seamless curved L-cove photography cyclorama studio backdrop resting on Y = 0 (sized automatically to existing scene bounds or explicit dimensions) with a clean studio material.
    mp_tool_reply scene_create_studio_backdrop(mp_tool_scene_create_studio_backdrop_settings settings = {}) const { auto reply = mp_tool_scene_create_studio_backdrop(raw, settings); check(raw); return reply; }
    /// Intelligent Material & PBR Quality Audit: inspects every material in the document, reporting PBR parameters, procedural shader counts, transmissive/SSS/emissive counts, unused materials, and actionable studio warnings.
    mp_tool_reply scene_audit_materials() const { auto reply = mp_tool_scene_audit_materials(raw); check(raw); return reply; }
    /// Add a watertight 3-slot Chichen Itza El Castillo Mesoamerican Stepped Temple Pyramid resting on Y = 0 (slot 0 = tapered limestone pyramid terraces, 4 cardinal monumental staircases & upper sanctuary temple walls; slot 1 = carved balustrade ramp parapets, 8 feathered-serpent Kukulkan head pedestals & stepped temple roof comb; slot 2 = blazing ceremonial fire inside the upper temple doorway & 4 corner terrace braziers).
    mp_tool_reply object_add_mayan_pyramid(mp_tool_object_add_mayan_pyramid_settings settings = {}) const { auto reply = mp_tool_object_add_mayan_pyramid(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot 1910s Victor Talking Machine Brass-Horn Phonograph / Gramophone resting on Y = 0, horn facing +Z (slot 0 = molded stepped mahogany plinth cabinet & pilasters; slot 1 = sweeping 12-petal fluted morning-glory double-walled curved brass acoustic horn, goose-neck tone arm, soundbox & winding crank; slot 2 = 78-RPM dark shellac vinyl record platter).
    mp_tool_reply object_add_gramophone(mp_tool_object_add_gramophone_settings settings = {}) const { auto reply = mp_tool_object_add_gramophone(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot 1946 Wurlitzer 1015 Cathedral-Arch Bubbler Jukebox resting on Y = 0, facing +Z (slot 0 = walnut/mahogany cabinet & curved dome housing; slot 1 = Art-Deco chrome speaker grille ribs, waist trim & selector strip; slot 2 = glowing cathedral-arch neon bubbler pilasters & illuminated turntable showcase window).
    mp_tool_reply object_add_jukebox(mp_tool_object_add_jukebox_settings settings = {}) const { auto reply = mp_tool_object_add_jukebox(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot 1950s Italian Chrome Lever Café Espresso Machine resting on Y = 0, facing +Z (slot 0 = stainless drip tray, mirror-chrome boiler dome, twin E61 brew groups, portafilter baskets & steam wand; slot 1 = polished brass dome finial crown, twin spring levers, gauge bezel & cup-warmer rail; slot 2 = turned bakelite/walnut lever grips, portafilter handles & ivory pressure dial).
    mp_tool_reply object_add_espresso_machine(mp_tool_object_add_espresso_machine_settings settings = {}) const { auto reply = mp_tool_object_add_espresso_machine(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Akira / Blade-Runner Cyberpunk Anti-Gravity Hover-Bike resting with repulsor housings at Y = 0, nose facing +Z (slot 0 = swept twin-prong nose cowling, side intake pods & tail fairing; slot 1 = titanium chassis spine, saddle, handlebars & rear thruster nozzles; slot 2 = underside anti-grav repulsor rings, LED headlight blade, side light strips & plasma exhaust cores).
    mp_tool_reply object_add_hover_bike(mp_tool_object_add_hover_bike_settings settings = {}) const { auto reply = mp_tool_object_add_hover_bike(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Neo-Tokyo Cyberpunk Street Ramen & Neon Kiosk Stall resting on Y = 0, facing +Z (slot 0 = composite stall enclosure & serving counter; slot 1 = cantilevered corrugated metal rain awning, exhaust chimney & 3 chrome bar stools; slot 2 = glowing overhead neon street signs, counter LED lip & 4 hanging street lanterns).
    mp_tool_reply object_add_cyber_kiosk(mp_tool_object_add_cyber_kiosk_settings settings = {}) const { auto reply = mp_tool_object_add_cyber_kiosk(raw, settings); check(raw); return reply; }
    /// Atomically create an N-instance circular radial array of an existing object around a world pivot (sharing mesh data for zero memory bloat), ideal for colonnade rings, stone circles, pylons & ornamental crowns.
    mp_tool_reply scene_duplicate_radial(mp_tool_scene_duplicate_radial_settings settings) const { auto reply = mp_tool_scene_duplicate_radial(raw, settings); check(raw); return reply; }
    /// Atomically duplicate an existing object mirrored symmetrically across the X, Y, or Z plane about an optional world pivot coordinate.
    mp_tool_reply scene_mirror_object(mp_tool_scene_mirror_object_settings settings) const { auto reply = mp_tool_scene_mirror_object(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Pressurized Martian Colony Geodesic Habitat Base resting on Y = 0 (slot 0 = ceramic thermal pressure dome & airlock; slot 1 = titanium foundation plinth, meridian ribs, hatch & roof telemetry comms dish; slot 2 = glowing panoramic observation bay windows & strobe beacons).
    mp_tool_reply object_add_mars_habitat(mp_tool_object_add_mars_habitat_settings settings = {}) const { auto reply = mp_tool_object_add_mars_habitat(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Articulated Sci-Fi Heavy Bipedal Exo-Mech Walker planted on Y = 0, facing +Z (slot 0 = sloped armored command torso, shoulder weapon pods & leg armor plating; slot 1 = gunmetal titanium reverse-joint hydraulics, waist turret & twin barrels; slot 2 = glowing panoramic optic visor & rear thruster vents).
    mp_tool_reply object_add_mech_walker(mp_tool_object_add_mech_walker_settings settings = {}) const { auto reply = mp_tool_object_add_mech_walker(raw, settings); check(raw); return reply; }
    /// Atomically snap one or multiple objects' world translations onto a clean modular architectural grid spacing (e.g. 0.5m, 1.0m, 2.0m).
    mp_tool_reply scene_align_to_grid(mp_tool_scene_align_to_grid_settings settings = {}) const { auto reply = mp_tool_scene_align_to_grid(raw, settings); check(raw); return reply; }
    /// Atomically add a bounds-calibrated 3-point cinema Key + Rim + Fill area-light rig targeted precisely around a named hero object (or whole scene) with style presets ('sciFi', 'warmHero', 'noir', 'martian').
    mp_tool_reply scene_create_rim_backdrop_lights(mp_tool_scene_create_rim_backdrop_lights_settings settings = {}) const { auto reply = mp_tool_scene_create_rim_backdrop_lights(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Norse Clinker-Built Dragon-Prow Viking Longship (Drakkar) resting at waterline Y = 0, facing +Z (slot 0 = tarred oak clinker hull, oars & mast; slot 1 = gilded bronze dragon crest, shield bosses & sail accent stripes; slot 2 = billowing striped square Viking sail & painted round shields).
    mp_tool_reply object_add_viking_longship(mp_tool_object_add_viking_longship_settings settings = {}) const { auto reply = mp_tool_object_add_viking_longship(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot multi-tiered Norse Stave-Church / Viking Great Mead Hall resting on Y = 0, facing +Z (slot 0 = carved timber walls, stave columns & crossed dragon ridge finials; slot 1 = steep scalloped shingled roofs & stone foundation plinth; slot 2 = warm glowing hearth windows & portal doorway).
    mp_tool_reply object_add_nordic_hall(mp_tool_object_add_nordic_hall_settings settings = {}) const { auto reply = mp_tool_object_add_nordic_hall(raw, settings); check(raw); return reply; }
    /// Atomically scatter N deterministic mesh-sharing instances of an existing object organically within an annular ring [innerRadius..outerRadius] around a world center with random yaw & scale variation.
    mp_tool_reply scene_scatter_circle(mp_tool_scene_scatter_circle_settings settings) const { auto reply = mp_tool_scene_scatter_circle(raw, settings); check(raw); return reply; }
    /// Atomically create a smooth cinematic Cinema Push-In / Crane-In animation clip targeting a named hero object (or scene bounds) with cubic Hermite motion easing.
    mp_tool_reply camera_create_dolly_zoom_clip(mp_tool_camera_create_dolly_zoom_clip_settings settings = {}) const { auto reply = mp_tool_camera_create_dolly_zoom_clip(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Monumental Renaissance Brass Celestial Astrolabe & Planetary Orrery resting on Y = 0 (slot 0 = stepped marble/Kintsugi pedestal plinth & ringed planet; slot 1 = 4 nested graduated brass ecliptic/meridian armillary rings, orbital arms & apex finial; slot 2 = radiant glowing solar core & luminous planetary orbs).
    mp_tool_reply object_add_celestial_astrolabe(mp_tool_object_add_celestial_astrolabe_settings settings = {}) const { auto reply = mp_tool_object_add_celestial_astrolabe(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Ornate Belle-Époque / Parisian Grand Carousel Pavilion resting on Y = 0 (slot 0 = conical tent canopy, turntable deck & 8 prancing carousel steeds; slot 1 = gilded brass poles, cornice crown, central organ column & roof spire; slot 2 = 24 glowing carnival marquee bulbs & illuminated organ mirrors).
    mp_tool_reply object_add_victorian_carousel(mp_tool_object_add_victorian_carousel_settings settings = {}) const { auto reply = mp_tool_object_add_victorian_carousel(raw, settings); check(raw); return reply; }
    /// Atomically update one or more material slots on an existing mesh object without rebuilding geometry.
    mp_tool_reply scene_replace_object_materials(mp_tool_scene_replace_object_materials_settings settings) const { auto reply = mp_tool_scene_replace_object_materials(raw, settings); check(raw); return reply; }
    /// Atomically generate a bounds-calibrated tiered museum exhibition pedestal directly beneath a named hero object and lift the hero object cleanly onto the top of the pedestal.
    mp_tool_reply scene_create_showcase_pedestal(mp_tool_scene_create_showcase_pedestal_settings settings) const { auto reply = mp_tool_scene_create_showcase_pedestal(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Sun-Drenched Santorini / Amalfi Mediterranean Domed Villa resting on Y = 0, facing +Z (slot 0 = whitewashed Cycladic stucco walls, arches, colonnade & bell-gable; slot 1 = Aegean cobalt dome, sloped terracotta barrel-tile roof & shutters; slot 2 = warm glowing evening interior windows & doorway).
    mp_tool_reply object_add_mediterranean_villa(mp_tool_object_add_mediterranean_villa_settings settings = {}) const { auto reply = mp_tool_object_add_mediterranean_villa(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Royal Gilded Baroque / Versailles Horse-Drawn State Coach resting on Y = 0, facing +Z (slot 0 = royal crimson/navy lacquered coach cabin & roof; slot 1 = 24k gilded spoked wheels, C-springs, axles, hitch shafts & roof crown; slot 2 = glowing arched cabin windows & twin brass side coach lanterns).
    mp_tool_reply object_add_baroque_carriage(mp_tool_object_add_baroque_carriage_settings settings = {}) const { auto reply = mp_tool_object_add_baroque_carriage(raw, settings); check(raw); return reply; }
    /// Atomically generate a rows × columns architectural grid of mesh-sharing instances of an existing object (zero mesh memory duplication), ideal for colonnades, amphitheaters, lamp avenues & tiled facades.
    mp_tool_reply scene_clone_object_grid(mp_tool_scene_clone_object_grid_settings settings) const { auto reply = mp_tool_scene_clone_object_grid(raw, settings); check(raw); return reply; }
    /// 1-Click Cinema Look Director: atomically configure HDRI sky dome, AgX/ACES tone mapper, cinema film look LUT, optical glare/grain, and matching exponential atmospheric haze from a single curated mood preset ('mediterraneanSunset', 'cyberNoir', 'nordicForest', 'marsFrontier', 'palaceCandlelight', 'studioClean').
    mp_tool_reply scene_apply_studio_look(mp_tool_scene_apply_studio_look_settings settings) const { auto reply = mp_tool_scene_apply_studio_look(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Monumental Sunken Greco-Atlantean Classical Tholos Temple & Glowing Crystal Trident Altar resting on Y = 0 (slot 0 = stepped marble stylobate, 10 perimeter columns & circular entablature; slot 1 = gilded bronze dome ribs, Doric capitals & towering trident; slot 2 = radiant glowing crystal relic & dome oculus).
    mp_tool_reply object_add_atlantis_temple(mp_tool_object_add_atlantis_temple_settings settings = {}) const { auto reply = mp_tool_object_add_atlantis_temple(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Majestic Winged Sculpted Guardian Dragon Monument perched on a stepped octagonal plinth resting on Y = 0, facing +Z (slot 0 = fire-opal/jade/bronze sculpted dragon body, serpentine tail & outstretched spread wings; slot 1 = gilded horns, wing spars, dorsal spines & plinth trim; slot 2 = glowing dragon eyes & chest heart crystal).
    mp_tool_reply object_add_guardian_dragon(mp_tool_object_add_guardian_dragon_settings settings = {}) const { auto reply = mp_tool_object_add_guardian_dragon(raw, settings); check(raw); return reply; }
    /// Return the complete catalog of MacPoly's built-in zero-texture infinite-resolution 3D procedural Metal PBR surface shaders (code, rawName, displayName, and whether self-illuminated).
    mp_tool_reply material_list_patterns() const { auto reply = mp_tool_material_list_patterns(raw); check(raw); return reply; }
    /// Atomically export the active scene simultaneously to BOTH Khronos glTF 2.0 (.glb) and Apple Quick Look / RealityKit (.usdz) inside a target directory with SHA-256 digests.
    mp_tool_reply scene_export_glb_and_usdz(mp_tool_scene_export_glb_and_usdz_settings settings) const { auto reply = mp_tool_scene_export_glb_and_usdz(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot 1950s Classic Café Racer Chrome Motorcycle resting on Y = 0, facing +Z (slot 0 = sculpted teardrop fuel tank, mudguard & quilted café saddle; slot 1 = mirror-chrome telescopic forks, finned V-twin engine, twin megaphone exhausts, handlebars & spoked wheels; slot 2 = glowing vintage round headlamp & tail lamp).
    mp_tool_reply object_add_vintage_motorcycle(mp_tool_object_add_vintage_motorcycle_settings settings = {}) const { auto reply = mp_tool_object_add_vintage_motorcycle(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Cozy Carved-Timber Swiss Alpine Mountain Chalet resting on Y = 0, facing +Z (slot 0 = carved wide-plank timber upper story, wraparound balcony & ridge purlins; slot 1 = alpine stone masonry base, chimney & overhanging snow-mantled gable roof; slot 2 = warm glowing hearth mullioned windows).
    mp_tool_reply object_add_swiss_chalet(mp_tool_object_add_swiss_chalet_settings settings = {}) const { auto reply = mp_tool_object_add_swiss_chalet(raw, settings); check(raw); return reply; }
    /// Atomically rescale an existing object uniformly so its world-space height (Y extent) matches an exact real-world target height in meters while keeping its base grounded cleanly.
    mp_tool_reply scene_normalize_scale(mp_tool_scene_normalize_scale_settings settings) const { auto reply = mp_tool_scene_normalize_scale(raw, settings); check(raw); return reply; }
    /// Atomically rename multiple objects in a single undoable transaction (great for organizing large procedural scenes and kitbashes).
    mp_tool_reply scene_rename_objects_batch(mp_tool_scene_rename_objects_batch_settings settings) const { auto reply = mp_tool_scene_rename_objects_batch(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Monumental Mughal White-Marble Taj Mahal Mausoleum Pavilion resting on Y = 0 (slot 0 = elevated marble terrace, 4 flanking minarets, 4 corner chhatri cupolas & central bulbous onion dome; slot 1 = 24k gilded lotus finials & inlaid frieze trims; slot 2 = warm glowing recessed iwan archways).
    mp_tool_reply object_add_taj_mahal(mp_tool_object_add_taj_mahal_settings settings = {}) const { auto reply = mp_tool_object_add_taj_mahal(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Iconic Art-Deco Twin-Tower Suspension Bridge span (Golden Gate style) along X, resting on Y = 0 (slot 0 = stepped Art-Deco steel portal towers, cross-braces & catenary main cables; slot 1 = piers, roadway deck & vertical suspender rods; slot 2 = glowing roadway deck beacons & tower aviation strobes).
    mp_tool_reply object_add_suspension_bridge(mp_tool_object_add_suspension_bridge_settings settings = {}) const { auto reply = mp_tool_object_add_suspension_bridge(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Ornate Imperial Ceremonial Archway Gate (Paifang) resting on Y = 0, facing +Z (slot 0 = vermilion columns, carved drum plinths & beams; slot 1 = triple upturned glazed-tile curved roofs & gilded brackets; slot 2 = 3 suspended glowing silk palace lanterns).
    mp_tool_reply object_add_imperial_gate(mp_tool_object_add_imperial_gate_settings settings = {}) const { auto reply = mp_tool_object_add_imperial_gate(raw, settings); check(raw); return reply; }
    /// Add a watertight 3-slot Museum-Grade Imperial Coronation Crown resting on a tufted royal velvet cushion (Y = 0) (slot 0 = royal velvet cushion & inner cap; slot 1 = 24k sovereign gold circlet, fleur-de-lis spires, overarching arches & imperial cross; slot 2 = precious mounted jewels & crowning diamond orb).
    mp_tool_reply object_add_royal_crown(mp_tool_object_add_royal_crown_settings settings = {}) const { auto reply = mp_tool_object_add_royal_crown(raw, settings); check(raw); return reply; }
    /// Return rich structured analytics for the active scene: object/mesh/material/light/camera/clip counts, total vertices, faces, estimated triangles, world bounding box, and procedural shader breakdown.
    mp_tool_reply scene_summary_stats() const { auto reply = mp_tool_scene_summary_stats(raw); check(raw); return reply; }
    /// Atomically position & activate a cinema camera framed cleanly onto a single named hero object with computed shallow-DoF focusDistance.
    mp_tool_reply scene_focus_camera_on_object(mp_tool_scene_focus_camera_on_object_settings settings) const { auto reply = mp_tool_scene_focus_camera_on_object(raw, settings); check(raw); return reply; }
    /// Atomically generate a marble-rimmed rippled architectural reflecting pool (`waterRipples`) positioned cleanly in front of a named monument or at a given world center.
    mp_tool_reply scene_create_reflection_pool(mp_tool_scene_create_reflection_pool_settings settings = {}) const { auto reply = mp_tool_scene_create_reflection_pool(raw, settings); check(raw); return reply; }
    /// MacPoly V7.0+ Grand Milestone Capability & Showcase Readiness Certificate: reports exact installed native MCP tool count, built-in 3D Metal shader count, procedural HDRI dome count, cinema LUT count, and active scene readiness diagnostics.
    mp_tool_reply scene_v7_grand_showcase_audit() const { auto reply = mp_tool_scene_v7_grand_showcase_audit(raw); check(raw); return reply; }
    /// Create a tapered octagonal Dutch smock windmill with stone plinth, timber gallery stage, thatched cap, tailpole & 4 sweeping lattice wind-sails (3 material slots: 0=tower/thatch, 1=timber/sails, 2=canvas/stone trim).
    mp_tool_reply object_add_dutch_windmill(mp_tool_object_add_dutch_windmill_settings settings = {}) const { auto reply = mp_tool_object_add_dutch_windmill(raw, settings); check(raw); return reply; }
    /// Create a tiered Art-Deco/fantasy illuminated cascading crystal fountain with octagonal stone basin, brass rims, 2 fluted bowls, water plume & 24 parabolic water arcs (3 material slots: 0=stone, 1=brass trim, 2=crystal water/glow).
    mp_tool_reply object_add_crystal_fountain(mp_tool_object_add_crystal_fountain_settings settings = {}) const { auto reply = mp_tool_object_add_crystal_fountain(raw, settings); check(raw); return reply; }
    /// Duplicate a source scene object `count` times evenly spaced along a 3D line from `start` to `end` (or offset by `step` vector) with optional incremental Y yaw & scale — ideal for bridge lampposts, promenade lanterns, colonnades, or avenue trees.
    mp_tool_reply scene_duplicate_along_line(mp_tool_scene_duplicate_along_line_settings settings) const { auto reply = mp_tool_scene_duplicate_along_line(raw, settings); check(raw); return reply; }
    /// Show or hide multiple objects at once by explicit names list or name prefix match in a single undoable transaction.
    mp_tool_reply scene_batch_set_visibility(mp_tool_scene_batch_set_visibility_settings settings) const { auto reply = mp_tool_scene_batch_set_visibility(raw, settings); check(raw); return reply; }
    /// Create a raised multi-row Dutch tulip flower bed with loamy garden soil border, arching emerald leaves, slender stems & cup-shaped tulip blooms (3 material slots: 0=soil/border, 1=stems/leaves, 2=tulip petals).
    mp_tool_reply object_add_tulip_bed(mp_tool_object_add_tulip_bed_settings settings = {}) const { auto reply = mp_tool_object_add_tulip_bed(raw, settings); check(raw); return reply; }
    /// Create a monumental two-tier Roman Pont-du-Gard arched stone aqueduct with piers, voussoir arch rings, mid-cornice walkway & upper specus water channel (3 material slots: 0=carved sandstone, 1=keystones/cornice, 2=flowing water).
    mp_tool_reply object_add_roman_aqueduct(mp_tool_object_add_roman_aqueduct_settings settings = {}) const { auto reply = mp_tool_object_add_roman_aqueduct(raw, settings); check(raw); return reply; }
    /// Duplicate a source object symmetrically along BOTH sides of a central Z-axis promenade/boulevard (creating `pairs` left + right pairs with customizable spacing & mirror yaw) in a single atomic transaction.
    mp_tool_reply scene_create_boulevard(mp_tool_scene_create_boulevard_settings settings) const { auto reply = mp_tool_scene_create_boulevard(raw, settings); check(raw); return reply; }
    /// Render the active camera in both Real-Time Metal Raster AND Hardware Ray-Traced Path Tracer 2.0 to an output directory, returning side-by-side PNG paths and wall-clock millisecond timings.
    mp_tool_reply scene_compare_render_modes(mp_tool_scene_compare_render_modes_settings settings) const { auto reply = mp_tool_scene_compare_render_modes(raw, settings); check(raw); return reply; }
    /// Create an aerodynamic elevated maglev cyber monorail bullet train hovering above its twin-neon guideway track & support pylons (3 material slots: 0=aerospace hull/track, 1=panoramic glass, 2=neon maglev strips).
    mp_tool_reply object_add_cyber_monorail(mp_tool_object_add_cyber_monorail_settings settings = {}) const { auto reply = mp_tool_object_add_cyber_monorail(raw, settings); check(raw); return reply; }
    /// Create a towering cyberpunk steel-truss communications pylon with cantilevered neon holographic billboard displays, vertical signage fins & summit aviation beacon (3 material slots: 0=dark truss steel, 1=holographic billboard screen, 2=neon trim/beacon).
    mp_tool_reply object_add_holo_billboard_tower(mp_tool_object_add_holo_billboard_tower_settings settings = {}) const { auto reply = mp_tool_object_add_holo_billboard_tower(raw, settings); check(raw); return reply; }
    /// Apply deterministic seeded organic micro-variation (position jitter, Y-axis yaw jitter, and uniform scale variation) to a list or name-prefix of objects in a single undoable batch.
    mp_tool_reply scene_randomize_transforms(mp_tool_scene_randomize_transforms_settings settings = {}) const { auto reply = mp_tool_scene_randomize_transforms(raw, settings); check(raw); return reply; }
    /// One-click procedural cyberpunk/metropolis city skyline generator: spawns `count` varied stepped megatowers with illuminated `neonRainStreaks` glass curtain facades & rooftop aviation beacons in a single atomic transaction.
    mp_tool_reply scene_create_neon_skyline(mp_tool_scene_create_neon_skyline_settings settings = {}) const { auto reply = mp_tool_scene_create_neon_skyline(raw, settings); check(raw); return reply; }
    /// Create an ornate Venetian Gothic Grand Canal palazzo facade with Istrian limestone plinth, 4-bay central marble loggia arcades, carved balustrade balcony, rooftop merlons & glowing salon windows (3 material slots: 0=fresco stucco, 1=marble arches/trim, 2=glowing windows).
    mp_tool_reply object_add_venetian_palazzo(mp_tool_object_add_venetian_palazzo_settings settings = {}) const { auto reply = mp_tool_object_add_venetian_palazzo(raw, settings); check(raw); return reply; }
    /// Create a monumental Piazza San Marco Venetian brick bell tower (Campanile) with fluted brick pilasters, open 4-arch marble belfry loggia, bronze bell & pyramidal patinated-copper spire (3 material slots: 0=terracotta brick shaft, 1=marble belfry, 2=copper spire & bronze bell).
    mp_tool_reply object_add_bell_campanile(mp_tool_object_add_bell_campanile_settings settings = {}) const { auto reply = mp_tool_object_add_bell_campanile(raw, settings); check(raw); return reply; }
    /// Place a list or name-prefix of objects cleanly shoulder-to-shoulder along the X or Z axis using their exact world bounding boxes with configurable `gap` spacing — eliminates overlaps automatically.
    mp_tool_reply scene_align_objects_row(mp_tool_scene_align_objects_row_settings settings = {}) const { auto reply = mp_tool_scene_align_objects_row(raw, settings); check(raw); return reply; }
    /// One-click Venetian/Amsterdam waterfront corridor builder: creates a shimmering rippled canal water plane, left & right carved stone quays, and striped wooden mooring posts in a single atomic transaction.
    mp_tool_reply scene_create_canal_corridor(mp_tool_scene_create_canal_corridor_settings settings = {}) const { auto reply = mp_tool_scene_create_canal_corridor(raw, settings); check(raw); return reply; }
    /// Create an iconic Parisian wrought-iron Eiffel Tower with 4 sweeping exponential lattice piers, grand arches, 2 champagne-lit observation decks, summit lighthouse crown & broadcast spire (3 material slots: 0=wrought iron lattice, 1=gilded arches/trim, 2=glowing champagne lights & beacon).
    mp_tool_reply object_add_eiffel_tower(mp_tool_object_add_eiffel_tower_settings settings = {}) const { auto reply = mp_tool_object_add_eiffel_tower(raw, settings); check(raw); return reply; }
    /// Create a monumental carved Stargate/astral ring portal atop a stepped ceremonial dais with 9 gilded chevron housings & a shimmering double-sided quantum aurora energy vortex disc (3 material slots: 0=carved portal ring & dais, 1=gilded chevron housings, 2=quantum aurora plasma vortex).
    mp_tool_reply object_add_astral_portal(mp_tool_object_add_astral_portal_settings settings = {}) const { auto reply = mp_tool_object_add_astral_portal(raw, settings); check(raw); return reply; }
    /// Intelligent AI Cinematographer: computes the visible scene's exact world bounding box, places and activates a golden-ratio 3/4 establishing hero camera with calibrated focal length & focus distance, and enables Cinema AgX post-processing in one call.
    mp_tool_reply scene_auto_compose_hero_shot(mp_tool_scene_auto_compose_hero_shot_settings settings = {}) const { auto reply = mp_tool_scene_auto_compose_hero_shot(raw, settings); check(raw); return reply; }
    /// One-click Master Publisher: exports the active scene simultaneously to .macpoly, .glb, .usdz, .obj, and a hardware path-traced .png preview inside the specified output directory.
    mp_tool_reply scene_export_all_formats(mp_tool_scene_export_all_formats_settings settings) const { auto reply = mp_tool_scene_export_all_formats(raw, settings); check(raw); return reply; }
    /// Create an iconic Machu Picchu curved Torreon Temple of the Sun atop 3 stepped Inca terraces with solstice windows, trapezoidal portal, Intihuatana sundial & beaten 24k gold Inti sun disc (3 material slots: 0=Inca polygonal masonry, 1=terrace/altar stone, 2=beaten sun gold).
    mp_tool_reply object_add_inca_sun_temple(mp_tool_object_add_inca_sun_temple_settings settings = {}) const { auto reply = mp_tool_object_add_inca_sun_temple(raw, settings); check(raw); return reply; }
    /// Create an authentic Andean/Himalayan catenary woven-fiber suspension footbridge with twin carved stone anchor towers, sagging handrail ropes, vertical suspenders & weathered timber deck slats (3 material slots: 0=stone towers, 1=timber planks, 2=braided suspension ropes).
    mp_tool_reply object_add_rope_bridge(mp_tool_object_add_rope_bridge_settings settings = {}) const { auto reply = mp_tool_object_add_rope_bridge(raw, settings); check(raw); return reply; }
    /// Parametric mountain/garden agricultural terrace builder: spawns `tiers` stacked retaining masonry terraces with emerald grass tops ascending smoothly along -Z in a single atomic transaction.
    mp_tool_reply scene_create_terrace_steps(mp_tool_scene_create_terrace_steps_settings settings = {}) const { auto reply = mp_tool_scene_create_terrace_steps(raw, settings); check(raw); return reply; }
    /// Audit all materials in the active scene: reports exact slot reference counts, 3D procedural shader codes, emissive status, and flags unused orphan materials for clean scene hygiene.
    mp_tool_reply scene_inspect_material_usage() const { auto reply = mp_tool_scene_inspect_material_usage(raw); check(raw); return reply; }
    /// Create the iconic Al-Khazneh Petra rose-red rock-cut Nabataean Treasury facade with 6 Corinthian columns, triangular pediment, broken upper pediment & circular tholos urn finial (3 material slots: 0=rose Petra sandstone, 1=carved frieze/capitals, 2=glowing sanctuary portal).
    mp_tool_reply object_add_petra_treasury(mp_tool_object_add_petra_treasury_settings settings = {}) const { auto reply = mp_tool_object_add_petra_treasury(raw, settings); check(raw); return reply; }
    /// Create a royal Silk-Road Bedouin oasis pavilion tent with scalloped tapestry canopy, carved cedar poles, brass finials & glowing hanging lantern (3 material slots: 0=woven tapestry canopy & carpet, 1=cedar poles & brass finials, 2=glowing hanging lantern).
    mp_tool_reply object_add_caravan_tent(mp_tool_object_add_caravan_tent_settings settings = {}) const { auto reply = mp_tool_object_add_caravan_tent(raw, settings); check(raw); return reply; }
    /// Remove all unreferenced orphan materials from the active scene in a single undoable transaction, returning the exact count and names purged.
    mp_tool_reply scene_purge_unused_materials() const { auto reply = mp_tool_scene_purge_unused_materials(raw); check(raw); return reply; }
    /// One-click Siq / sandstone gorge builder: spawns towering layered left & right canyon cliff walls flanking a wind-rippled desert sand corridor in a single atomic transaction.
    mp_tool_reply scene_create_canyon_corridor(mp_tool_scene_create_canyon_corridor_settings settings = {}) const { auto reply = mp_tool_scene_create_canyon_corridor(raw, settings); check(raw); return reply; }
    /// Create a lakeside Kyoto Zen Chashitsu teahouse raised on cedar pilings with wrap-around engawa veranda, backlit shoji lattice walls & upturned swept irimoya roof (3 material slots: 0=hinoki cedar timber, 1=swept slate roof, 2=backlit shoji lattice screens).
    mp_tool_reply object_add_japanese_teahouse(mp_tool_object_add_japanese_teahouse_settings settings = {}) const { auto reply = mp_tool_object_add_japanese_teahouse(raw, settings); check(raw); return reply; }
    /// Create a sculptural gnarled Japanese weeping Sakura cherry blossom tree with spreading boughs & lush cloud-like pink blossom clusters (3 material slots: 0=gnarled cherry bark, 1=soft sakura canopy, 2=blush blossom highlights).
    mp_tool_reply object_add_sakura_tree(mp_tool_object_add_sakura_tree_settings settings = {}) const { auto reply = mp_tool_object_add_sakura_tree(raw, settings); check(raw); return reply; }
    /// Create an organic S-curved Zen garden stepping-stone walkway from `start` to `end` with natural seeded stone scale & yaw variation in a single atomic transaction.
    mp_tool_reply scene_create_stepping_stone_path(mp_tool_scene_create_stepping_stone_path_settings settings = {}) const { auto reply = mp_tool_scene_create_stepping_stone_path(raw, settings); check(raw); return reply; }
    /// Multiply the intensity of every scene light by a scalar factor (0.05..10.0) in a single undoable batch — instant master lighting balance without touching individual lights.
    mp_tool_reply scene_set_all_lights_intensity_scale(mp_tool_scene_set_all_lights_intensity_scale_settings settings) const { auto reply = mp_tool_scene_set_all_lights_intensity_scale(raw, settings); check(raw); return reply; }
    /// Create a Neuschwanstein-inspired Bavarian Alpine fairytale palace with fortified stone bastion, gabled banquet Palas wing, Romanesque glowing windows, soaring conical slate needle-spire watchtowers & gilded finials (4 material slots: 0=limestone walls, 1=cobalt slate roof spires, 2=gilded finials, 3=warm glowing windows).
    mp_tool_reply object_add_fairytale_castle(mp_tool_object_add_fairytale_castle_settings settings = {}) const { auto reply = mp_tool_object_add_fairytale_castle(raw, settings); check(raw); return reply; }
    /// Create a snow-laden Alpine conifer spruce pine with tapered cedar trunk, scalloped evergreen needle skirts & glistening snow caps (3 material slots: 0=cedar bark, 1=evergreen needles, 2=frosted snow caps).
    mp_tool_reply object_add_snowy_pine(mp_tool_object_add_snowy_pine_settings settings = {}) const { auto reply = mp_tool_object_add_snowy_pine(raw, settings); check(raw); return reply; }
    /// Scatter a deterministic seeded ring/grove of snow-laden Alpine conifer pines around a central clearing (avoiding `innerRadius`) with organic height, yaw & spacing variation in a single atomic transaction (shares instanced mesh for fast GPU path tracing!).
    mp_tool_reply scene_create_pine_forest(mp_tool_scene_create_pine_forest_settings settings = {}) const { auto reply = mp_tool_scene_create_pine_forest(raw, settings); check(raw); return reply; }
    /// Export all scene cameras (names, active flag, world translation/rotation, focal length, sensor width, f-stop, focus distance) to a deterministic JSON storyboard manifest on disk and return the full camera array inline.
    mp_tool_reply scene_export_camera_presets_json(mp_tool_scene_export_camera_presets_json_settings settings = {}) const { auto reply = mp_tool_scene_export_camera_presets_json(raw, settings); check(raw); return reply; }
    /// Create a monumental Roman Flavian Colosseum Amphitheatre curved travertine colonnade with 2-4 stacked arched arcade stories, bronze medallions & glowing arena braziers (3 material slots: 0=travertine stone, 1=bronze accents, 2=brazier flames).
    mp_tool_reply object_add_colosseum_arena(mp_tool_object_add_colosseum_arena_settings settings = {}) const { auto reply = mp_tool_object_add_colosseum_arena(raw, settings); check(raw); return reply; }
    /// Create a levitating fantasy Crystal Spire Citadel perched atop a jagged inverted-pyramid floating sky-island rock mass with marble rotunda colonnade, soaring hexagonal crystal spires & gilded orbital halo rings (4 material slots: 0=floating crag rock, 1=marble rotunda, 2=luminous crystal spires, 3=gilded astral rings).
    mp_tool_reply object_add_floating_citadel(mp_tool_object_add_floating_citadel_settings settings = {}) const { auto reply = mp_tool_object_add_floating_citadel(raw, settings); check(raw); return reply; }
    /// Spawn a deterministic seeded archipelago of levitating faceted sky-island rocks crowned with glowing crystal shards orbiting a central point at varied elevations in a single atomic transaction (shares instanced mesh for fast GPU path tracing!).
    mp_tool_reply scene_create_floating_islands(mp_tool_scene_create_floating_islands_settings settings = {}) const { auto reply = mp_tool_scene_create_floating_islands(raw, settings); check(raw); return reply; }
    /// Return the live MacPoly V8.0 Grand Milestone capability telemetry & scene readiness report (native MCP tool count, 60 built-in 3D Metal shaders, 18 procedural HDRI domes, self-illuminated shader list, live object/material/light/camera counts & bounds).
    mp_tool_reply scene_v8_milestone_report() const { auto reply = mp_tool_scene_v8_milestone_report(raw); check(raw); return reply; }
    /// Create a monumental triple-bay Roman Triumphal Arch (Arch of Constantine / Arc de Triomphe) with engaged Corinthian columns, carved attic inscription & gilded quadriga chariot crown (3 material slots: 0=marble masonry, 1=gilded gold-leaf accents, 2=warm portal sconces).
    mp_tool_reply object_add_triumphal_arch(mp_tool_object_add_triumphal_arch_settings settings = {}) const { auto reply = mp_tool_object_add_triumphal_arch(raw, settings); check(raw); return reply; }
    /// Create a Bora Bora / Maldives crystal-lagoon Overwater Bungalow villa raised on hardwood pilings with cantilevered sun deck, loungers, steep woven palm-thatch hipped roof & glowing warm interior (3 material slots: 0=teak timber, 1=woven palm thatch, 2=warm interior glass).
    mp_tool_reply object_add_overwater_bungalow(mp_tool_object_add_overwater_bungalow_settings settings = {}) const { auto reply = mp_tool_object_add_overwater_bungalow(raw, settings); check(raw); return reply; }
    /// Build a Bora Bora crystal-lagoon timber boardwalk pier flanked symmetrically on left and right by instanced Overwater Bungalows facing the turquoise lagoon in a single atomic transaction.
    mp_tool_reply scene_create_lagoon_resort_pier(mp_tool_scene_create_lagoon_resort_pier_settings settings = {}) const { auto reply = mp_tool_scene_create_lagoon_resort_pier(raw, settings); check(raw); return reply; }
    /// Audit scene lighting energy, key-to-ambient contrast ratio, shadow-casting light count, emissive surface count, HDRI exposure & tone-mapping configuration, returning actionable cinema lighting recommendations.
    mp_tool_reply scene_analyze_lighting_contrast() const { auto reply = mp_tool_scene_analyze_lighting_contrast(raw); check(raw); return reply; }
    /// Create a monumental Samarkand / Isfahan Timurid Oriental Iwan Palace Pavilion with soaring pishtaq archway, ribbed turquoise melon dome, twin corner tiled minarets & glowing sanctuary alcoves (4 material slots: 0=limestone masonry, 1=turquoise dome & tile, 2=gilded finials/trim, 3=warm glowing arch interiors).
    mp_tool_reply object_add_oriental_palace(mp_tool_object_add_oriental_palace_settings settings = {}) const { auto reply = mp_tool_object_add_oriental_palace(raw, settings); check(raw); return reply; }
    /// Create a sculpted giant bioluminescent canopy mushroom tree with flared buttress roots, organic S-curved stalk, domed umbrella cap, luminous gills, glowing spore studs & companion baby mushrooms (3 material slots: 0=stalk/roots, 1=canopy cap, 2=luminous gills & spore beads).
    mp_tool_reply object_add_fantasy_mushroom_tree(mp_tool_object_add_fantasy_mushroom_tree_settings settings = {}) const { auto reply = mp_tool_object_add_fantasy_mushroom_tree(raw, settings); check(raw); return reply; }
    /// String a catenary festoon lantern garland between two 3D world anchor points with configurable sag, glowing lantern count, optional warm point lights & shared instanced lantern geometry in a single atomic transaction.
    mp_tool_reply scene_create_lantern_garland(mp_tool_scene_create_lantern_garland_settings settings) const { auto reply = mp_tool_scene_create_lantern_garland(raw, settings); check(raw); return reply; }
    /// Export a deterministic multi-angle 360-degree turntable orbit camera manifest JSON (positions, targets, lens FOV, bounds & studio metadata) for WebGL, VisionOS, or automated batch rendering pipelines.
    mp_tool_reply scene_export_turntable_frames_manifest(mp_tool_scene_export_turntable_frames_manifest_settings settings) const { auto reply = mp_tool_scene_export_turntable_frames_manifest(raw, settings); check(raw); return reply; }
    /// Create a monumental Nepalese / Tibetan Boudhanath Himalayan Stupa with 3-tier mandala plinth, smooth hemispherical Anda dome, gilded square Harmika tower, 13-stepped golden spire & butter-lamp niches (4 material slots: 0=whitewashed dome/plinth, 1=gilded mandala gold, 2=crimson/turquoise trim, 3=warm butter-lamp glow).
    mp_tool_reply object_add_himalayan_stupa(mp_tool_object_add_himalayan_stupa_settings settings = {}) const { auto reply = mp_tool_object_add_himalayan_stupa(raw, settings); check(raw); return reply; }
    /// Create an iconic Swiss / Matterhorn Panoramic Aerial Gondola Cable Car cabin with curved aluminum hull, panoramic bay windows, steel swan-neck hanger mast, twin cable pulley carriage & warm glowing cabin interior (4 material slots: 0=painted hull, 1=brushed steel hanger/carriage, 2=panoramic glass, 3=warm cabin interior).
    mp_tool_reply object_add_alpine_cable_car(mp_tool_object_add_alpine_cable_car_settings settings = {}) const { auto reply = mp_tool_object_add_alpine_cable_car(raw, settings); check(raw); return reply; }
    /// String a radiating multi-strand Tibetan / Himalayan 5-element Prayer Flag Canopy (Blue, White, Red, Green, Yellow) fanning gracefully from a central high apex down to surrounding radial anchors in a single atomic transaction.
    mp_tool_reply scene_create_prayer_flag_canopy(mp_tool_scene_create_prayer_flag_canopy_settings settings) const { auto reply = mp_tool_scene_create_prayer_flag_canopy(raw, settings); check(raw); return reply; }
    /// Export a self-contained Apple-styled interactive HTML5 Studio Portfolio Page (.html) with an embedded base64 Hardware Path-Traced beauty render, scene geometry/material/shader/HDRI telemetry cards, and optional Apple Quick Look USDZ AR link.
    mp_tool_reply scene_export_studio_portfolio_html(mp_tool_scene_export_studio_portfolio_html_settings settings) const { auto reply = mp_tool_scene_export_studio_portfolio_html(raw, settings); check(raw); return reply; }
    /// Create a monumental Kew Gardens / Crystal Palace Victorian Iron-and-Glass Botanical Conservatory Pavilion with carved limestone dwarf walls, arched wrought-iron rib trusses, central glazed cupola dome, portico & glowing warm botanical interior (4 material slots: 0=stone walls/plinth, 1=wrought iron trusses, 2=crystal conservatory glass, 3=warm interior glow).
    mp_tool_reply object_add_victorian_conservatory(mp_tool_object_add_victorian_conservatory_settings settings = {}) const { auto reply = mp_tool_object_add_victorian_conservatory(raw, settings); check(raw); return reply; }
    /// Create a sculpted Bioluminescent Abyssal Moon-Jellyfish with scalloped translucent bell dome, luminous radial margin ring, 4 billowing oral arms & 8 waving S-curved trailing tentacles (3 material slots: 0=bell dome, 1=luminous margin & oral arms, 2=trailing tentacles).
    mp_tool_reply object_add_deep_sea_jellyfish(mp_tool_object_add_deep_sea_jellyfish_settings settings = {}) const { auto reply = mp_tool_object_add_deep_sea_jellyfish(raw, settings); check(raw); return reply; }
    /// Create a symmetrical row of Victorian wrought-iron hanging botanical planters with suspension rods, sculptural foliage canopies & warm Edison glow bulbs in a single atomic transaction.
    mp_tool_reply scene_create_hanging_botanical_planters(mp_tool_scene_create_hanging_botanical_planters_settings settings = {}) const { auto reply = mp_tool_scene_create_hanging_botanical_planters(raw, settings); check(raw); return reply; }
    /// Render a 2x2 Cinema Film Look A/B/C/D Contact Sheet PNG comparing Kodak 2383 (TL), Fuji Velvia 50 (TR), Golden Hour (BL), and Moonlight Teal (BR) under AgX tone mapping in a single call.
    mp_tool_reply scene_export_lookboard_contact_sheet(mp_tool_scene_export_lookboard_contact_sheet_settings settings) const { auto reply = mp_tool_scene_export_lookboard_contact_sheet(raw, settings); check(raw); return reply; }
    /// Blender-parity Poke Faces: inserts a center vertex at each target face centroid (optionally offset along face normal) and fans triangles to boundary edges.
    mp_tool_reply mesh_poke_faces(mp_tool_mesh_poke_faces_settings settings) const { auto reply = mp_tool_mesh_poke_faces(raw, settings); check(raw); return reply; }
    /// Blender-parity Shrink/Fatten (Alt+S): displaces target vertices along their smooth vertex normals.
    mp_tool_reply mesh_shrink_fatten(mp_tool_mesh_shrink_fatten_settings settings) const { auto reply = mp_tool_mesh_shrink_fatten(raw, settings); check(raw); return reply; }
    /// Blender-parity Laplacian Smooth Vertices: relaxes target vertices toward neighbor averages.
    mp_tool_reply mesh_smooth_vertices(mp_tool_mesh_smooth_vertices_settings settings) const { auto reply = mp_tool_mesh_smooth_vertices(raw, settings); check(raw); return reply; }
    /// Blender-parity To Sphere / Circularize (Shift+Alt+S): morphs target vertices smoothly toward a sphere of best-fit or explicit radius.
    mp_tool_reply mesh_to_sphere(mp_tool_mesh_to_sphere_settings settings) const { auto reply = mp_tool_mesh_to_sphere(raw, settings); check(raw); return reply; }
    /// Blender-parity Symmetrize: bisects along an axis plane, keeps the chosen half, mirrors it, and welds center seam vertices.
    mp_tool_reply mesh_symmetrize(mp_tool_mesh_symmetrize_settings settings) const { auto reply = mp_tool_mesh_symmetrize(raw, settings); check(raw); return reply; }
    /// Blender-parity Local Subdivide Faces: splits target quad/tri/ngon faces into finer grids while preserving UVs and material slots.
    mp_tool_reply mesh_subdivide_faces(mp_tool_mesh_subdivide_faces_settings settings) const { auto reply = mp_tool_mesh_subdivide_faces(raw, settings); check(raw); return reply; }
    /// Blender-parity Proportional Editing (O): transforms selected or spatially matched vertices with smooth/sphere/linear/sharp soft-selection falloff.
    mp_tool_reply mesh_proportional_transform(mp_tool_mesh_proportional_transform_settings settings) const { auto reply = mp_tool_mesh_proportional_transform(raw, settings); check(raw); return reply; }
    /// Add an object constraint, or edit an existing Child Of by constraintID.
    mp_tool_reply constraint_add(mp_tool_constraint_add_settings settings) const { auto reply = mp_tool_constraint_add(raw, settings); check(raw); return reply; }
    /// List all active Object Constraints on an object.
    mp_tool_reply constraint_list(mp_tool_constraint_list_settings settings) const { auto reply = mp_tool_constraint_list(raw, settings); check(raw); return reply; }
    /// Remove an Object Constraint from an object by constraint UUID.
    mp_tool_reply constraint_remove(mp_tool_constraint_remove_settings settings) const { auto reply = mp_tool_constraint_remove(raw, settings); check(raw); return reply; }
    /// Apply a Blender-parity F-Curve easing preset (step, linear, easeInOut, easeIn, easeOut, overshoot) across keyframes of an animation track.
    mp_tool_reply fcurve_apply_easing(mp_tool_fcurve_apply_easing_settings settings) const { auto reply = mp_tool_fcurve_apply_easing(raw, settings); check(raw); return reply; }
    /// Set F-Curve extrapolation mode (constant, cycle, pingPong) on an animation track.
    mp_tool_reply fcurve_set_extrapolation(mp_tool_fcurve_set_extrapolation_settings settings) const { auto reply = mp_tool_fcurve_set_extrapolation(raw, settings); check(raw); return reply; }
    /// Create a smooth 3D Catmull-Rom / Bezier spline tube object with watertight Bishop frames, bevel radius, cyclic closed loop, and optional start/end taper.
    mp_tool_reply object_add_spline_curve(mp_tool_object_add_spline_curve_settings settings) const { auto reply = mp_tool_object_add_spline_curve(raw, settings); check(raw); return reply; }
    /// Attach a live non-destructive Procedural Hair / Fur / Grass Strand Grooming modifier (#14) to any mesh object.
    mp_tool_reply object_add_hair_fur(mp_tool_object_add_hair_fur_settings settings) const { auto reply = mp_tool_object_add_hair_fur(raw, settings); check(raw); return reply; }
    /// Attach a Particle Loop modifier: a ready-made loop (fountain, sparks, snow, embers, fireflies) that ignores forces, wind and obstacles. For particles that react to the scene use object_particles.
    mp_tool_reply object_add_particle_emitter(mp_tool_object_add_particle_emitter_settings settings) const { auto reply = mp_tool_object_add_particle_emitter(raw, settings); check(raw); return reply; }
    /// Attach a live editable curve or Catmull-Rom spline constraint to any camera, light, or mesh object.
    mp_tool_reply constraint_add_follow_path(mp_tool_constraint_add_follow_path_settings settings) const { auto reply = mp_tool_constraint_add_follow_path(raw, settings); check(raw); return reply; }
    /// Apply a Blender-parity Global Sculpt Mesh Filter (smooth, inflate, sharpen, relax, surfaceNoise) respecting per-vertex masks.
    mp_tool_reply mesh_sculpt_filter(mp_tool_mesh_sculpt_filter_settings settings) const { auto reply = mp_tool_mesh_sculpt_filter(raw, settings); check(raw); return reply; }
    /// Apply an N-fold Radial Symmetry sculpted stroke pattern using the earlier 14 sculpt brushes (draw, smooth, grab, inflate, mask, crease, pinch, clayStrips, flatten, snakeHook, twist, elasticGrab, scrape, clothFold).
    mp_tool_reply sculpt_radial_mandala(mp_tool_sculpt_radial_mandala_settings settings) const { auto reply = mp_tool_sculpt_radial_mandala(raw, settings); check(raw); return reply; }
    /// Hardware ray-trace the current scene and export Beauty, Albedo AOV, Normal AOV, Depth AOV, and an optional Composited PNG into an output directory in one call.
    mp_tool_reply render_aov_passes(mp_tool_render_aov_passes_settings settings) const { auto reply = mp_tool_render_aov_passes(raw, settings); check(raw); return reply; }
    /// Apply a Post-Render Node Compositor preset or custom node chain (colorBalance, hueSaturation, glareBloom, sharpen, lensDistortion, vignette, exposureContrast) to an input PNG and write the composited PNG.
    mp_tool_reply compositor_apply_graph(mp_tool_compositor_apply_graph_settings settings) const { auto reply = mp_tool_compositor_apply_graph(raw, settings); check(raw); return reply; }
    /// Attach a V9.5 Blender-parity procedural Geometry Node graph using new V9.5 nodes (helixSpline, spikedTorus, grassyGrid) onto an object.
    mp_tool_reply geonodes_add_v95_preset(mp_tool_geonodes_add_v95_preset_settings settings) const { auto reply = mp_tool_geonodes_add_v95_preset(raw, settings); check(raw); return reply; }
    /// List MacPoly capability counts for modifiers, sculpt brushes, constraints, geometry/shader/compositor nodes, AOVs, shaders, HDRI domes, and MCP tool count.
    mp_tool_reply scene_blender_parity_report() const { auto reply = mp_tool_scene_blender_parity_report(raw); check(raw); return reply; }
};

} // namespace macpoly
