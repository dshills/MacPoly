/* Written by Scripts/scripting/generate.py from Schemas/tools-v1.json. Do not edit.

   Every tool that agents have. Scripts need MP_RUN_TOOLS. Objects are named by
   their ID or their name. After macpoly.h:

       #include "macpoly_tools.h"
       mp_tool_object_add_light(scene, (mp_tool_object_add_light_settings){.kind = "area", .width = mp_num(2)});

   A setting marked JSON takes its text, such as "[1, 2]". */
#ifndef MACPOLY_TOOLS_H
#define MACPOLY_TOOLS_H
#include "macpoly_private.h"

typedef struct {
    const char *action; /* Required. relax settles the pose, push makes it stronger, carry gives later keys the pose of this frame. One of: relax, push, carry. */
    mp_integer frame; /* Required. Frame of the pose. */
    const char *skeleton; /* Required. Armature name or ID. */
    mp_number amount; /* relax and push: 0 changes nothing. 1 is the blend of the keys around it, or as far beyond the pose. Default 0.5. */
    mp_texts bones; /* Bones to work on. Default all. */
    const char *clip; /* Animation name or ID. Default the active one. */
    mp_integer last_frame; /* carry to frame: the last frame whose keys change. */
    mp_flag preview; /* Say how many keys would change and change nothing. Default false. */
    const char *to; /* carry: which later keys change. Default next_key. One of: next_key, all_later, frame. */
} mp_tool_rig_pose_shape_settings;
/* Relax a keyed pose toward the keys around it, push it to exaggerate it, or carry it forward to later keys. One undo step. */
static inline mp_tool_reply mp_tool_rig_pose_shape(mp_scene *scene, mp_tool_rig_pose_shape_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_number(&w, "amount", settings.amount);
    mp_set_texts(&w, "bones", settings.bones);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_integer(&w, "lastFrame", settings.last_frame);
    mp_set_flag(&w, "preview", settings.preview);
    mp_set_text(&w, "to", settings.to);
    return mp_tool(scene, "rig_pose_shape", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. list shows the sets. key records one at a frame. save keeps an own set. remove deletes one. One of: list, key, save, remove. */
    mp_texts bones; /* Bones of the armature. Default all. */
    const char *clip; /* Animation name or ID. Default the active one. */
    mp_integer frame; /* key: the frame. */
    const char *name; /* save: the name of the own set. A set of that name is replaced. */
    mp_texts objects; /* Objects that the set is about. */
    const char *set; /* selection, position, rotation, scale, whole_pose, face, only_keyed, or the name of an own set. save: what the new set holds. Default selection. */
    const char *skeleton; /* Armature name or ID, to work on bones instead of objects. */
} mp_tool_key_set_settings;
/* Key a chosen set of values at once, such as position only, a whole pose or a face, and keep own sets in the project. One undo step. */
static inline mp_tool_reply mp_tool_key_set(mp_scene *scene, mp_tool_key_set_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_texts(&w, "bones", settings.bones);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_text(&w, "name", settings.name);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_text(&w, "set", settings.set);
    mp_set_text(&w, "skeleton", settings.skeleton);
    return mp_tool(scene, "key_set", mp_end(&w));
}

typedef struct {
    mp_texts objects; /* Mesh objects to look at. Without it, all of them. */
} mp_tool_mesh_turn_right_side_out_settings;
/* Turn parts that are inside out, closed or open only at a small end, so that lamps light them in final pictures and games draw them. Only those parts change, together with the object's detail levels, and the shape stays the same. Open surfaces such as cloth and leaves, the inner walls of hollow shapes, and rooms around the camera are left alone. One undo step. */
static inline mp_tool_reply mp_tool_mesh_turn_right_side_out(mp_scene *scene, mp_tool_mesh_turn_right_side_out_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "objects", settings.objects);
    return mp_tool(scene, "mesh_turn_right_side_out", mp_end(&w));
}

typedef struct {
    const char *path; /* Required. The video: .mp4, .mov or .m4v, up to 1800 pictures. */
    mp_flag dry_run; /* Only measure and change nothing. Default false. */
    mp_doubles floor; /* A place on the ground, which becomes the middle of the scene. [x, y] in pixels of the video, from its top left. */
    mp_integer floor_frame; /* Picture in which 'floor' was chosen, from 0. Default the middle one. */
    mp_number from_; /* First second of the video to use. Default its start. */
    const char *known; /* JSON. */
    mp_number lens; /* Focal length in millimeters for a 36 mm wide picture, when you know it. Otherwise it is found. */
    mp_number to; /* Last second to use. Default its end. */
} mp_tool_match_video_settings;
/* Find out how the camera of a video moved, so that 3D objects stand firmly in it. In one call and one undo step it adds a camera that moves as in the video, shows the video behind the scene, and puts the floor of the video at height 0 with the middle of the scene on it. Works for a clip where nothing moves but the camera, filmed while walking a step or two. Look at 'quality' in the reply: good, fair or poor, with advice for a better clip. If the floor is wrong, pass 'floor'. The size is a guess until you pass 'known'. Set 'dryRun' to only measure. Takes about as long as the video lasts. */
static inline mp_tool_reply mp_tool_match_video(mp_scene *scene, mp_tool_match_video_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "path", settings.path);
    mp_set_flag(&w, "dryRun", settings.dry_run);
    mp_set_numbers(&w, "floor", settings.floor);
    mp_set_integer(&w, "floorFrame", settings.floor_frame);
    mp_set_number(&w, "from", settings.from_);
    mp_set_json(&w, "known", settings.known);
    mp_set_number(&w, "lens", settings.lens);
    mp_set_number(&w, "to", settings.to);
    return mp_tool(scene, "match_video", mp_end(&w));
}

typedef struct {
    const char *skeleton; /* Required. Armature name or UUID. */
    const char *limits; /* JSON. MacPoly picks the bones that show the least until each group is small enough. */
    mp_flag preview; /* Only say what would happen. Default false. */
    mp_texts remove; /* Exactly these bones go. */
} mp_tool_rig_reduce_bones_settings;
/* Take bones away for a game, in one undo step. What they pulled on goes to the bones that move most alike, and every clip keeps its look. The answer says how far the surface moves at most, in mm. Bones that a goal, a grip or an attached object needs are refused, with the reason. Call it without remove and limits to list the groups of bones. */
static inline mp_tool_reply mp_tool_rig_reduce_bones(mp_scene *scene, mp_tool_rig_reduce_bones_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_json(&w, "limits", settings.limits);
    mp_set_flag(&w, "preview", settings.preview);
    mp_set_texts(&w, "remove", settings.remove);
    return mp_tool(scene, "rig_reduce_bones", mp_end(&w));
}

typedef struct {
    const char *path; /* Required. Local .cadlink file from MacCad. */
} mp_tool_cad_link_load_settings;
/* Add a MacCad Live Link assembly and its motion to this document. Use cad_link_refresh for an existing link. */
static inline mp_tool_reply mp_tool_cad_link_load(mp_scene *scene, mp_tool_cad_link_load_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "path", settings.path);
    return mp_tool(scene, "cad_link_load", mp_end(&w));
}

typedef struct {
    const char *path; /* Required. Local .cadlink file from MacCad. */
} mp_tool_cad_link_refresh_settings;
/* Read a new snapshot of the same MacCad assembly, keeping local finishes and compatible sculpt work. */
static inline mp_tool_reply mp_tool_cad_link_refresh(mp_scene *scene, mp_tool_cad_link_refresh_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "path", settings.path);
    return mp_tool(scene, "cad_link_refresh", mp_end(&w));
}

/* Read the MacCad link, revision, parts, local finishes, motion count and permitted sculpt limits in millimeters. */
static inline mp_tool_reply mp_tool_cad_link_status(mp_scene *scene) {
    return mp_tool(scene, "cad_link_status", NULL);
}

typedef struct {
    const char *id; /* Required. MacCad part UUID from cad_link_status. */
    mp_vector color; /* sRGB [red, green, blue], each from 0 to 1. */
    mp_number metallic; /* Metallic factor from 0 to 1. */
    mp_number opacity; /* Opacity from 0 to 1. */
    mp_number roughness; /* Roughness from 0 to 1. */
} mp_tool_cad_link_finish_settings;
/* Change a linked MacCad part's finish, including on fixed parts. Supply one or more values. Omitted values stay unchanged. */
static inline mp_tool_reply mp_tool_cad_link_finish(mp_scene *scene, mp_tool_cad_link_finish_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "id", settings.id);
    mp_set_vector(&w, "color", settings.color);
    mp_set_number(&w, "metallic", settings.metallic);
    mp_set_number(&w, "opacity", settings.opacity);
    mp_set_number(&w, "roughness", settings.roughness);
    return mp_tool(scene, "cad_link_finish", mp_end(&w));
}

typedef struct {
    const char *view; /* Composition. Defaults to hero. One of: hero, square, profile. */
} mp_tool_cad_link_studio_settings;
/* Stage a linked product with a camera, area lights, tabletop and fine material detail. Undo as one edit. Does not change CAD return values. */
static inline mp_tool_reply mp_tool_cad_link_studio(mp_scene *scene, mp_tool_cad_link_studio_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "view", settings.view);
    return mp_tool(scene, "cad_link_studio", mp_end(&w));
}

typedef struct {
    const char *id; /* Required. MacCad part UUID from cad_link_status. */
    mp_number amount_mm; /* Signed millimeters along the specified axis, within ±limitMM. Zero restores the original shape. */
    mp_doubles controls_mm; /* Lower left, lower right, upper left, upper right in mm, each within ±limitMM. */
} mp_tool_cad_link_sculpt_settings;
/* Set the absolute offset of the region authorized by MacCad. Supply either amountMM or four controlsMM on supported parts. Fixed parts cannot be reshaped. */
static inline mp_tool_reply mp_tool_cad_link_sculpt(mp_scene *scene, mp_tool_cad_link_sculpt_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "id", settings.id);
    mp_set_number(&w, "amountMM", settings.amount_mm);
    mp_set_numbers(&w, "controlsMM", settings.controls_mm);
    return mp_tool(scene, "cad_link_sculpt", mp_end(&w));
}

typedef struct {
    const char *path; /* Required. New local file ending in .cadreturn. Existing files are protected. */
} mp_tool_cad_link_return_settings;
/* Write the local finish and sculpt edits for review in MacCad. Leaves the source and current document unchanged. */
static inline mp_tool_reply mp_tool_cad_link_return(mp_scene *scene, mp_tool_cad_link_return_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "path", settings.path);
    return mp_tool(scene, "cad_link_return", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Host mesh object name or UUID. */
    mp_integer count; /* Requested point count, 1 to 1000000. */
    mp_number coverage; /* Coverage threshold from 0 to 1. */
    mp_number density; /* Nonnegative distribution density. */
    mp_number distance_min; /* Minimum spacing in local meters for Poisson disk sampling. Zero disables. */
    mp_flag growth; /* Include vertex mask capture and repeat and simulation zones. */
    mp_integer seed; /* Stable seed, default 421. */
} mp_tool_geo_nodes_create_forest_settings;
/* Attach a seeded tree prototype with editable density and coverage fields. */
static inline mp_tool_reply mp_tool_geo_nodes_create_forest(mp_scene *scene, mp_tool_geo_nodes_create_forest_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "count", settings.count);
    mp_set_number(&w, "coverage", settings.coverage);
    mp_set_number(&w, "density", settings.density);
    mp_set_number(&w, "distanceMin", settings.distance_min);
    mp_set_flag(&w, "growth", settings.growth);
    mp_set_integer(&w, "seed", settings.seed);
    return mp_tool(scene, "geo_nodes_create_forest", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Host mesh object name or UUID. */
    mp_number distance_min; /* Minimum local spacing on a distribution. Zero clears the setting. */
    const char *group; /* Optional stable group ID, otherwise the root interface. */
    const char *label; /* Display name for the socket. Links keep the original ID. */
    mp_flag muted; /* Bypass or enable the geometry node. */
    const char *node; /* Geometry node name or UUID. Defaults to the first distribution node. */
    const char *program_json; /* Complete GeometryFieldProgram JSON, as returned by geo_nodes_spreadsheet. */
    const char *socket; /* Stable socket ID to update. */
    const char *value; /* JSON. Typed socket value. Number, boolean, XYZ array or RGBA array. */
} mp_tool_geo_nodes_edit_fields_settings;
/* Update a socket, mute a geometry node, or install a typed field program on any node that reads fields, as one undoable edit. */
static inline mp_tool_reply mp_tool_geo_nodes_edit_fields(mp_scene *scene, mp_tool_geo_nodes_edit_fields_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "distanceMin", settings.distance_min);
    mp_set_text(&w, "group", settings.group);
    mp_set_text(&w, "label", settings.label);
    mp_set_flag(&w, "muted", settings.muted);
    mp_set_text(&w, "node", settings.node);
    mp_set_text(&w, "programJSON", settings.program_json);
    mp_set_text(&w, "socket", settings.socket);
    mp_set_json(&w, "value", settings.value);
    return mp_tool(scene, "geo_nodes_edit_fields", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Host mesh object name or UUID. */
    const char *checkpoint_json; /* Earlier compatible field checkpoint. */
    const char *domain; /* Domain, default face. One of: vertex, edge, face, corner, point, instance. */
    mp_integer frame; /* Nonnegative frame for active clip inputs and simulation, default zero. */
    mp_flag include_checkpoint; /* Include a resumable checkpoint for the field domain. */
    mp_integer limit; /* Page size, 1 through 256. */
    const char *node; /* Geometry node name or UUID. Defaults to the first distribution node. */
    mp_integer offset; /* Nonnegative row offset. */
    const char *stable_id; /* Optional decimal UInt64 to inspect a single element. */
} mp_tool_geo_nodes_spreadsheet_settings;
/* Read a sorted page of mesh fields, scattered points or shared instances by stable element ID. */
static inline mp_tool_reply mp_tool_geo_nodes_spreadsheet(mp_scene *scene, mp_tool_geo_nodes_spreadsheet_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "checkpointJSON", settings.checkpoint_json);
    mp_set_text(&w, "domain", settings.domain);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_flag(&w, "includeCheckpoint", settings.include_checkpoint);
    mp_set_integer(&w, "limit", settings.limit);
    mp_set_text(&w, "node", settings.node);
    mp_set_integer(&w, "offset", settings.offset);
    mp_set_text(&w, "stableID", settings.stable_id);
    return mp_tool(scene, "geo_nodes_spreadsheet", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Host mesh object name or UUID. */
    mp_integer count; /* Number to realize, default all remaining. Zero keeps all shared. */
    mp_integer depth; /* Levels to realize, 0 through 16384. Omit for all. Zero preserves nesting. */
    mp_integer start; /* First placement index, default zero. */
} mp_tool_geo_nodes_realize_settings;
/* Insert a non-destructive Realize Instances node before output. */
static inline mp_tool_reply mp_tool_geo_nodes_realize(mp_scene *scene, mp_tool_geo_nodes_realize_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "count", settings.count);
    mp_set_integer(&w, "depth", settings.depth);
    mp_set_integer(&w, "start", settings.start);
    return mp_tool(scene, "geo_nodes_realize", mp_end(&w));
}

typedef struct {
    const char *search; /* Words that the node's name, purpose or group must contain. */
} mp_tool_geo_nodes_catalog_settings;
/* List every geometry node with its purpose, sockets, settings and the fields it reads, and every field operation. */
static inline mp_tool_reply mp_tool_geo_nodes_catalog(mp_scene *scene, mp_tool_geo_nodes_catalog_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "search", settings.search);
    return mp_tool(scene, "geo_nodes_catalog", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
} mp_tool_geo_nodes_get_settings;
/* Read an object's geometry node graph: nodes, settings, links, and the inputs it shows on the object with their values. */
static inline mp_tool_reply mp_tool_geo_nodes_get(mp_scene *scene, mp_tool_geo_nodes_get_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    return mp_tool(scene, "geo_nodes_get", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    const char *starter; /* Required. Starter graph One of: vine, fence, scatterAvoiding, building, radial. */
    mp_flag remove_keys; /* Also remove keys and drivers of values that this edit takes away. Without it such an edit is refused. */
    const char *source; /* Curve to follow or object to avoid, by name or UUID. By default the object's own curve, or the first match in the scene. */
} mp_tool_geo_nodes_apply_starter_settings;
/* Give an object a ready graph. vine runs a tube with leaves along a curve, fence sets posts and rails along a curve, scatterAvoiding scatters stones that keep clear of another object, building makes a house whose windows differ, radial repeats this shape in a ring or spiral. */
static inline mp_tool_reply mp_tool_geo_nodes_apply_starter(mp_scene *scene, mp_tool_geo_nodes_apply_starter_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "starter", settings.starter);
    mp_set_flag(&w, "removeKeys", settings.remove_keys);
    mp_set_text(&w, "source", settings.source);
    return mp_tool(scene, "geo_nodes_apply_starter", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    const char *steps; /* Required. JSON. Up to 256 steps. Name nodes by name or UUID. {do:add, kind, name?, settings?} where kind group also needs group, {do:remove, node}, {do:set, node, settings}, {do:mute, node, muted}, {do:forEach, node, part, name?, placed?, settings?} runs a group node once for every copy, face, piece, or stored value called name; part null runs it once. Its settings map a group setting to {from:number|count|random|stored|width|height|depth|place|turn, name?, low?, high?, seed?}, and placed sets results built at the origin onto each face. {do:addForEach} adds such a group before the result. {do:connect, from, fromSocket?, to, toSocket?}, {do:disconnect, to, toSocket?}, {do:showOnObject, node, setting?|fieldSocket?|lookup?, name?, minimum?, maximum?, heading?}, {do:hideFromObject, input}, {do:editInput, input, name?, minimum?, maximum?, heading?} where a null limit or heading removes it. Inputs with the same heading are shown together. Settings are numbers, booleans, text, or [x,y,z]. Object, curve and collection settings take a name or UUID. */
    mp_flag remove_keys; /* Also remove keys and drivers of values that this edit takes away. Without it such an edit is refused. */
} mp_tool_geo_nodes_edit_graph_settings;
/* Change a geometry node graph as one undoable edit. Steps run in order and nothing changes if one fails. The graph is created when the object has none. */
static inline mp_tool_reply mp_tool_geo_nodes_edit_graph(mp_scene *scene, mp_tool_geo_nodes_edit_graph_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_json(&w, "steps", settings.steps);
    mp_set_flag(&w, "removeKeys", settings.remove_keys);
    return mp_tool(scene, "geo_nodes_edit_graph", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    const char *values; /* Required. JSON. Input ID or name to value. A color input also takes the name of a palette color and follows it from then on. Null returns to the default. */
} mp_tool_geo_nodes_set_inputs_settings;
/* Set the values one object uses for the inputs its graph shows. Other objects with the same graph keep theirs. */
static inline mp_tool_reply mp_tool_geo_nodes_set_inputs(mp_scene *scene, mp_tool_geo_nodes_set_inputs_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_json(&w, "values", settings.values);
    return mp_tool(scene, "geo_nodes_set_inputs", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_flag remove_keys; /* Also remove keys and drivers of values that this edit takes away. Without it such an edit is refused. */
    mp_texts targets; /* Names or UUIDs. Leave out to update every object that already uses this graph. */
} mp_tool_geo_nodes_share_settings;
/* Give other mesh objects the same graph as one undoable edit. Each keeps its own input values that still fit. */
static inline mp_tool_reply mp_tool_geo_nodes_share(mp_scene *scene, mp_tool_geo_nodes_share_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "removeKeys", settings.remove_keys);
    mp_set_texts(&w, "targets", settings.targets);
    return mp_tool(scene, "geo_nodes_share", mp_end(&w));
}

typedef struct {
    mp_integer frame; /* Required. Frame of the clip. */
    const char *input; /* Required. Input ID or name. */
    const char *object; /* Required. Mesh object name or UUID. */
    const char *clip; /* Animation clip name or UUID. By default the active clip. */
    const char *value; /* JSON. Number, boolean, [x,y,z] or [r,g,b,a]. By default the current value. */
} mp_tool_geo_nodes_key_input_settings;
/* Key one input of an object's graph at a frame, as one undoable edit. Keying an existing frame changes that key. */
static inline mp_tool_reply mp_tool_geo_nodes_key_input(mp_scene *scene, mp_tool_geo_nodes_key_input_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_text(&w, "input", settings.input);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_json(&w, "value", settings.value);
    return mp_tool(scene, "geo_nodes_key_input", mp_end(&w));
}

/* List reusable geometry node groups with settings, users and whether the library keeps them, and ready groups such as a fence and a gable roof. */
static inline mp_tool_reply mp_tool_geo_group_list(mp_scene *scene) {
    return mp_tool(scene, "geo_group_list", NULL);
}

typedef struct {
    const char *group; /* Required. Group name or UUID, from geo_group_list. */
} mp_tool_geo_group_get_settings;
/* Read the inside of a geometry node group: its nodes, links, settings, and what goes in and comes out. */
static inline mp_tool_reply mp_tool_geo_group_get(mp_scene *scene, mp_tool_geo_group_get_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "group", settings.group);
    return mp_tool(scene, "geo_group_get", mp_end(&w));
}

typedef struct {
    const char *name; /* Required. Name of the group. */
    mp_texts nodes; /* Required. The nodes to put in the group. The input and output of the graph stay outside. */
    const char *object; /* Required. Mesh object name or UUID. */
} mp_tool_geo_group_create_settings;
/* Turn nodes of an object's geometry graph into one reusable group. The result stays the same, and shown, keyed or driven settings become settings of the group. */
static inline mp_tool_reply mp_tool_geo_group_create(mp_scene *scene, mp_tool_geo_group_create_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "name", settings.name);
    mp_set_texts(&w, "nodes", settings.nodes);
    mp_set_text(&w, "object", settings.object);
    return mp_tool(scene, "geo_group_create", mp_end(&w));
}

typedef struct {
    const char *group; /* Required. Group name or UUID, from geo_group_list. */
    const char *name; /* New name for the group. */
    mp_flag remove_keys; /* Also remove keys and drivers of settings that this edit takes away. Without it such an edit is refused. */
    const char *steps; /* JSON. Up to 256 steps on the nodes inside, as in geo_nodes_edit_graph. There showOnObject offers a setting on the group, and editInput and hideFromObject change it. Also {do:setDefault, input, value}, {do:addPort, side:in|out, name, type:geometry|points|curve}, {do:renamePort, side, port, name} and {do:removePort, side, port}. */
} mp_tool_geo_group_edit_settings;
/* Change a geometry node group once for every object that uses it, as one undoable edit. Each object keeps its own values that still fit. */
static inline mp_tool_reply mp_tool_geo_group_edit(mp_scene *scene, mp_tool_geo_group_edit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "group", settings.group);
    mp_set_text(&w, "name", settings.name);
    mp_set_flag(&w, "removeKeys", settings.remove_keys);
    mp_set_json(&w, "steps", settings.steps);
    return mp_tool(scene, "geo_group_edit", mp_end(&w));
}

typedef struct {
    const char *group; /* Required. Group name or UUID, from geo_group_list. */
    mp_texts objects; /* Required. The objects that get the group. */
    const char *placement; /* through sends what the object shows through the group, add shows both, replace shows only the group. By default through when geometry goes in, otherwise add, or replace on a plain curve. One of: through, add, replace. */
    const char *values; /* JSON. Setting ID or name to value, the same for every object listed. */
} mp_tool_geo_group_use_settings;
/* Put a geometry node group on one or more objects, each with its own values, as one undoable edit. Ready groups work too, and a roof takes the size of its object. */
static inline mp_tool_reply mp_tool_geo_group_use(mp_scene *scene, mp_tool_geo_group_use_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "group", settings.group);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_text(&w, "placement", settings.placement);
    mp_set_json(&w, "values", settings.values);
    return mp_tool(scene, "geo_group_use", mp_end(&w));
}

typedef struct {
    const char *node; /* Required. Name or UUID of the group's node in the graph. */
    const char *object; /* Required. Mesh object name or UUID. */
} mp_tool_geo_group_ungroup_settings;
/* Take a group in an object's geometry graph apart into its nodes. The result stays the same, and other objects keep the group. */
static inline mp_tool_reply mp_tool_geo_group_ungroup(mp_scene *scene, mp_tool_geo_group_ungroup_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "node", settings.node);
    mp_set_text(&w, "object", settings.object);
    return mp_tool(scene, "geo_group_ungroup", mp_end(&w));
}

typedef struct {
    const char *piece; /* Required. rope, vine, wooden fence, or a group from geo_group_list that takes one curve. */
    mp_vectors points; /* Required. 2 to 1000 places in order. Each moves to the nearest surface, and so does the line between them. */
    mp_number calm; /* 0 goes through the places closely (default 0.2), 1 draws long, quiet bends. */
    mp_integer max_triangles; /* Triangle budget. Parts get simpler to stay below it, and the answer says when that is not enough. */
    const char *name; /* Name of the new object. Default: the name of the piece. */
    mp_texts on; /* Objects to draw on. Default: everything visible. Name the ground for a fence beside a wall. */
    mp_number size; /* 1 is the real size (default), 2 is twice as large in every part. */
    const char *values; /* JSON. Setting ID or name of the group to value, such as {"leafSize": 0.2}. */
} mp_tool_draw_piece_settings;
/* Draw a finished rope, vine or wooden fence along a few places on a model. It lies on the surface and stays an editable curve. */
static inline mp_tool_reply mp_tool_draw_piece(mp_scene *scene, mp_tool_draw_piece_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "piece", settings.piece);
    mp_set_vectors(&w, "points", settings.points);
    mp_set_number(&w, "calm", settings.calm);
    mp_set_integer(&w, "maxTriangles", settings.max_triangles);
    mp_set_text(&w, "name", settings.name);
    mp_set_texts(&w, "on", settings.on);
    mp_set_number(&w, "size", settings.size);
    mp_set_json(&w, "values", settings.values);
    return mp_tool(scene, "draw_piece", mp_end(&w));
}

typedef struct {
    mp_number balconies; /* Share of the upper windows with a balcony, 0 to 1. By default 0.3. */
    mp_number depth; /* Depth in meters. By default 8. */
    mp_doubles door_color; /* Color of the front door, [r,g,b,a] from 0 to 1. By default [0.02, 0.12, 0.1, 1]. */
    mp_integer floors; /* Number of floors. By default 5. */
    mp_integer front; /* Windows in a row on the front and back. By default 5. */
    mp_doubles glass_color; /* Color of windows without light, [r,g,b,a] from 0 to 1. By default [0.03, 0.055, 0.09, 1]. */
    mp_doubles ground_color; /* Color of the ground floor, [r,g,b,a] from 0 to 1. By default [0.33, 0.29, 0.23, 1]. */
    mp_number height; /* Height of one floor in meters. By default 3.2. */
    mp_number lights; /* Share of the windows that are lit, 0 to 1. By default 0.35. */
    mp_doubles lit_color; /* Color of lit windows, [r,g,b,a] from 0 to 1. By default [1, 0.62, 0.2, 1]. */
    const char *name; /* Name of the new object. By default Building. */
    mp_integer panes_across; /* Panes of glass side by side in a window. By default 2. */
    mp_integer panes_down; /* Panes of glass above each other in a window. By default 1. */
    mp_vector position; /* Where the middle of its ground floor stands, [x,y,z] in meters. By default the origin. */
    mp_doubles roof_color; /* Color of the roof, [r,g,b,a] from 0 to 1. By default [0.07, 0.07, 0.08, 1]. */
    mp_integer seed; /* Another number puts balconies and lights elsewhere. By default 4. */
    mp_integer side; /* Windows in a row on each side. By default 3. */
    mp_flag simple; /* True makes flat windows and plain balconies, about 1,000 triangles for the whole building instead of 12,000. For games and buildings far away. By default false. */
    mp_doubles trim_color; /* Color of frames, ledges and balcony floors, [r,g,b,a] from 0 to 1. By default [0.75, 0.7, 0.6, 1]. */
    mp_doubles wall_color; /* Color of the walls, [r,g,b,a] from 0 to 1. By default [0.5, 0.21, 0.12, 1]. */
    mp_number width; /* Width of the front in meters. By default 12. */
    mp_number window_height; /* Height of a window in meters. By default 1.7. */
    mp_number window_width; /* Width of a window in meters. By default 1.2. */
} mp_tool_building_add_settings;
/* Add a house or city building with floors, a front door, balconies and lit windows that differ. Its size, windows, variety and colors stay adjustable. */
static inline mp_tool_reply mp_tool_building_add(mp_scene *scene, mp_tool_building_add_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "balconies", settings.balconies);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_numbers(&w, "doorColor", settings.door_color);
    mp_set_integer(&w, "floors", settings.floors);
    mp_set_integer(&w, "front", settings.front);
    mp_set_numbers(&w, "glassColor", settings.glass_color);
    mp_set_numbers(&w, "groundColor", settings.ground_color);
    mp_set_number(&w, "height", settings.height);
    mp_set_number(&w, "lights", settings.lights);
    mp_set_numbers(&w, "litColor", settings.lit_color);
    mp_set_text(&w, "name", settings.name);
    mp_set_integer(&w, "panesAcross", settings.panes_across);
    mp_set_integer(&w, "panesDown", settings.panes_down);
    mp_set_vector(&w, "position", settings.position);
    mp_set_numbers(&w, "roofColor", settings.roof_color);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_integer(&w, "side", settings.side);
    mp_set_flag(&w, "simple", settings.simple);
    mp_set_numbers(&w, "trimColor", settings.trim_color);
    mp_set_numbers(&w, "wallColor", settings.wall_color);
    mp_set_number(&w, "width", settings.width);
    mp_set_number(&w, "windowHeight", settings.window_height);
    mp_set_number(&w, "windowWidth", settings.window_width);
    return mp_tool(scene, "building_add", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: empty, bind, append, plant, inspect, stroke, configure, rebind, remove. */
    const char *object; /* Required. Mesh object name or UUID. */
    mp_number braid; /* 0 open. Up to 1 plaits the hairs of each guide into three strands. Use 6 or more children and few long guides. */
    const char *brush; /* What the stroke does. comb lays hair along the stroke, grab pulls only what is under it, slide moves roots, pinch gathers, puff raises. Hair keeps its length unless you grow or trim it. One of: comb, grab, slide, pinch, puff, smooth, grow, trim, density, radius. */
    mp_integer children; /* Interpolated children per guide, 0 to 16. */
    mp_number clump; /* Child attraction to parent tips, 0 to 1. */
    mp_integer count; /* Guide count, 1 to 100000. */
    mp_number curl; /* 0 straight to 1 ringlets. For empty, bind and configure, and always adjustable later. */
    mp_number frizz; /* 0 smooth to 1 wild single hairs. */
    mp_flag invert; /* Do the opposite: spread, lay flat, thin out, shorten or comb against the stroke. */
    mp_number length; /* Initial guide length. */
    mp_integer material_slot; /* Zero-based emitter material slot. */
    mp_number max_distance; /* Maximum local projection distance. Required for rebind and plant. */
    mp_vectors points; /* Ordered world-space stroke samples or root locations for plant. */
    mp_doubles pressures; /* One pressure per point. */
    mp_number radius; /* Brush radius. */
    mp_number root_radius; /* Initial strand radius. */
    mp_integer seed; /* Distribution seed. */
    mp_integer segments; /* Segments per guide, 1 to 32. */
    mp_number strength; /* Brush strength from 0 to 1. */
    mp_flag symmetry_x; /* Mirror dabs on local X. */
} mp_tool_mesh_groom_settings;
/* Create an empty groom, bind or append distributed guides, plant individual roots, style or inspect guides on the evaluated mesh. Stroke points are world coordinates. Distances and radii use local meters. Rebinding is atomic. */
static inline mp_tool_reply mp_tool_mesh_groom(mp_scene *scene, mp_tool_mesh_groom_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "braid", settings.braid);
    mp_set_text(&w, "brush", settings.brush);
    mp_set_integer(&w, "children", settings.children);
    mp_set_number(&w, "clump", settings.clump);
    mp_set_integer(&w, "count", settings.count);
    mp_set_number(&w, "curl", settings.curl);
    mp_set_number(&w, "frizz", settings.frizz);
    mp_set_flag(&w, "invert", settings.invert);
    mp_set_number(&w, "length", settings.length);
    mp_set_integer(&w, "materialSlot", settings.material_slot);
    mp_set_number(&w, "maxDistance", settings.max_distance);
    mp_set_vectors(&w, "points", settings.points);
    mp_set_numbers(&w, "pressures", settings.pressures);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_number(&w, "rootRadius", settings.root_radius);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_number(&w, "strength", settings.strength);
    mp_set_flag(&w, "symmetryX", settings.symmetry_x);
    return mp_tool(scene, "mesh_groom", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: create, subdivide, switch, reshape, reproject, inspect, remove. */
    const char *object; /* Required. Mesh object name or UUID. */
    mp_integer level; /* Level to edit. */
    mp_integer levels; /* Subdivision levels to initialize. */
    const char *target; /* Local-space mesh providing new positions or a replacement cage. */
    mp_number tolerance; /* Maximum reprojection distance. */
} mp_tool_mesh_multires_settings;
/* Create, subdivide the highest detail level, switch, reshape, reproject, inspect or remove a multiresolution sculpt. Use mesh_sculpt_stroke on the active level. */
static inline mp_tool_reply mp_tool_mesh_multires(mp_scene *scene, mp_tool_mesh_multires_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "level", settings.level);
    mp_set_integer(&w, "levels", settings.levels);
    mp_set_text(&w, "target", settings.target);
    mp_set_number(&w, "tolerance", settings.tolerance);
    return mp_tool(scene, "mesh_multires", mp_end(&w));
}

typedef struct {
    mp_vectors points; /* Required. World positions in drawing order, at least 2 (1 when continuing). */
    mp_flag closed; /* Close the curve. Default false. */
    const char *continue_end; /* End to continue. Default end. One of: start, end. */
    const char *continue_object; /* Curve object to continue instead of making a new one. */
    mp_number corner_degrees; /* Freehand: sharper turns stay corners. Default 45. */
    const char *handles; /* Points mode. Default smooth. One of: smooth, straight. */
    const char *material; /* Material name or UUID for the new object. */
    const char *mode; /* Default points. One of: points, freehand. */
    const char *name; /* Name of the new object. */
    mp_doubles pressures; /* Thickness factor for each position, for example pen pressure. Above 0. */
    const char *profile_object; /* Curve object whose shape is swept. The tube follows later edits of it. */
    mp_flag profile_open; /* Leave profilePoints open, for a ribbon. Default false. */
    const char *profile_points; /* JSON. Own profile as [x,y] corners. 1 is the tube radius, x points right and y up along the curve. */
    mp_number profile_scale; /* Size of the profile. For profileObject the default keeps its real size, otherwise 1. */
    mp_number radius; /* Tube radius in meters. Default 0.05. Not used when continuing. */
    mp_integer resolution; /* Samples per segment, 1 to 128. Default 12. */
    const char *shape; /* Ready-made profile. round is the plain tube. One of: round, square, rounded, triangle, hexagon, halfRound, ribbon, channel, beam, star. */
    mp_integer sides; /* Sides of a round tube, 3 to 128. Default 12. */
    mp_number tolerance; /* Freehand: largest distance from the stroke in meters. Default 0.01. */
} mp_tool_curve_draw_settings;
/* Draw an editable curve object through world positions, or continue an end of an existing curve. mode points places a point at every position. mode freehand fits few smooth points to a dense stroke and keeps its corners. All or nothing, one undo step. */
static inline mp_tool_reply mp_tool_curve_draw(mp_scene *scene, mp_tool_curve_draw_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_vectors(&w, "points", settings.points);
    mp_set_flag(&w, "closed", settings.closed);
    mp_set_text(&w, "continueEnd", settings.continue_end);
    mp_set_text(&w, "continueObject", settings.continue_object);
    mp_set_number(&w, "cornerDegrees", settings.corner_degrees);
    mp_set_text(&w, "handles", settings.handles);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "mode", settings.mode);
    mp_set_text(&w, "name", settings.name);
    mp_set_numbers(&w, "pressures", settings.pressures);
    mp_set_text(&w, "profileObject", settings.profile_object);
    mp_set_flag(&w, "profileOpen", settings.profile_open);
    mp_set_json(&w, "profilePoints", settings.profile_points);
    mp_set_number(&w, "profileScale", settings.profile_scale);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_integer(&w, "resolution", settings.resolution);
    mp_set_text(&w, "shape", settings.shape);
    mp_set_integer(&w, "sides", settings.sides);
    mp_set_number(&w, "tolerance", settings.tolerance);
    return mp_tool(scene, "curve_draw", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: inspect, move, rotate, scale, set, extrude, insert, delete, split, join, close, open, reverse, handles, radius, tilt, profile, taper, type, follow. */
    const char *object; /* Required. Curve object name or UUID. For follow, the text object. */
    mp_number at; /* insert: place along the segment between 0 and 1. Default 0.5. */
    mp_vector axis; /* rotate: world axis. */
    const char *basis; /* type: kind of curve. One of: poly, bezier, nurbs. */
    mp_number degrees; /* rotate and tilt: angle. */
    const char *end; /* join: end of this curve. Default end. One of: start, end. */
    mp_number factor; /* scale and radius: factor. */
    const char *handle; /* handles: type. One of: free, aligned, smooth, straight. */
    mp_vector incoming; /* set: world position of the handle before the point. */
    mp_vector offset; /* move and extrude: world offset in meters. */
    const char *other_end; /* join: end of the other curve. Default start. One of: start, end. */
    const char *other_object; /* join: the other curve object, which is removed. follow: the curve to run along; leave out to unlink and keep the shape. */
    mp_vector outgoing; /* set: world position of the handle after the point. */
    const char *part; /* What moves with move, rotate, scale and handles. Default point, which takes its handles along. One of: point, incoming, outgoing. */
    mp_vector pivot; /* rotate and scale: world position. Default the middle of the chosen points. */
    mp_integers points; /* Points to act on. Default all, except for extrude, delete, set and split. */
    mp_vector position; /* set: world position of the point. */
    const char *profile_object; /* Curve object whose shape is swept. The tube follows later edits of it. */
    mp_flag profile_open; /* Leave profilePoints open, for a ribbon. Default false. */
    const char *profile_points; /* JSON. Own profile as [x,y] corners. 1 is the tube radius, x points right and y up along the curve. */
    mp_number profile_scale; /* Size of the profile. For profileObject the default keeps its real size, otherwise 1. */
    mp_vector scale; /* scale: factors for the world axes, instead of factor. */
    mp_integer segment; /* insert: the segment that starts at this point. */
    const char *shape; /* Ready-made profile. round is the plain tube. One of: round, square, rounded, triangle, hexagon, halfRound, ribbon, channel, beam, star. */
    mp_number soft_radius; /* move, rotate and scale: neighbours within this distance in meters follow with a smooth falloff. */
    mp_number taper_end; /* taper: thickness factor at the end. */
    mp_number taper_start; /* taper: thickness factor at the start. */
    mp_number thickness; /* set: thickness factor of the point, above 0. */
    mp_number tilt_degrees; /* set: tilt of the point. */
    mp_number tube_radius; /* taper: radius of the whole tube in meters. */
} mp_tool_curve_edit_settings;
/* Edit the points of an editable curve object. Start with inspect: it lists points with world positions. Point numbers start at 0 and change after insert, delete, extrude, split, join and reverse; every result lists the current selection. follow makes text run along a curve and keeps it linked. Each call is one undo step, and a refusal changes nothing. */
static inline mp_tool_reply mp_tool_curve_edit(mp_scene *scene, mp_tool_curve_edit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "at", settings.at);
    mp_set_vector(&w, "axis", settings.axis);
    mp_set_text(&w, "basis", settings.basis);
    mp_set_number(&w, "degrees", settings.degrees);
    mp_set_text(&w, "end", settings.end);
    mp_set_number(&w, "factor", settings.factor);
    mp_set_text(&w, "handle", settings.handle);
    mp_set_vector(&w, "incoming", settings.incoming);
    mp_set_vector(&w, "offset", settings.offset);
    mp_set_text(&w, "otherEnd", settings.other_end);
    mp_set_text(&w, "otherObject", settings.other_object);
    mp_set_vector(&w, "outgoing", settings.outgoing);
    mp_set_text(&w, "part", settings.part);
    mp_set_vector(&w, "pivot", settings.pivot);
    mp_set_integers(&w, "points", settings.points);
    mp_set_vector(&w, "position", settings.position);
    mp_set_text(&w, "profileObject", settings.profile_object);
    mp_set_flag(&w, "profileOpen", settings.profile_open);
    mp_set_json(&w, "profilePoints", settings.profile_points);
    mp_set_number(&w, "profileScale", settings.profile_scale);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segment", settings.segment);
    mp_set_text(&w, "shape", settings.shape);
    mp_set_number(&w, "softRadius", settings.soft_radius);
    mp_set_number(&w, "taperEnd", settings.taper_end);
    mp_set_number(&w, "taperStart", settings.taper_start);
    mp_set_number(&w, "thickness", settings.thickness);
    mp_set_number(&w, "tiltDegrees", settings.tilt_degrees);
    mp_set_number(&w, "tubeRadius", settings.tube_radius);
    return mp_tool(scene, "curve_edit", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: apply, remove, inspect. */
    const char *object; /* Required. Mesh object name or UUID. */
    mp_flag dirt; /* Show dirt in enclosed places. */
    mp_number dirt_amount; /* Opacity of dirt, 0 to 1. */
    mp_number dirt_breakup; /* 0 is even, 1 is blotchy. */
    mp_vector dirt_color; /* Linear RGB of dirt. */
    mp_number dirt_width; /* Reach of dirt in meters, before the object's scale. */
    mp_number drips; /* Streaks that run down from ledges and round tops, 0 to 1. They take the dirt's color when dirt is on. 0 turns them off. */
    mp_number dust; /* Dust that settles on top where nothing is above it, 0 to 1. 0 turns it off. */
    mp_number edge_amount; /* Opacity of worn edges, 0 to 1. */
    mp_number edge_breakup; /* 0 is an even band, 1 leaves scattered chips. */
    mp_vector edge_color; /* Linear RGB of worn edges. */
    mp_number edge_width; /* Reach of worn edges in meters, before the object's scale. */
    mp_flag edges; /* Show worn edges. */
    mp_number fingerprints; /* Finger-size marks that dull the shine, 0 to 1. 0 turns them off. */
    mp_flag include_sharing; /* Also apply to or remove from the other unlocked objects with the same original material. Default false. */
    const char *preset; /* Starting point. Widths follow the object's size. One of: paintedMetal, bareMetal, wood, stone, plastic. */
    mp_integer resolution; /* Width and height of each image: 256, 512, 1024, 2048 or 4096. */
    mp_integer seed; /* Variation, 0 to 4294967295. */
    mp_flag unwrap; /* Allow a new UV layout when the object has none that works. Default false. */
    mp_number wetness; /* Water that pools on top first, then covers everything rain can reach, 0 to 1. 0 turns it off. */
    mp_number worn_metalness; /* Metalness of worn edges, 0 to 1. */
    mp_number worn_roughness; /* Roughness of worn edges, 0 to 1. */
} mp_tool_object_wear_settings;
/* Age a mesh object along its own shape: worn edges, crevice dirt, dust, drips, fingerprints and wetness, baked into image maps on a material of its own. Materials with a real size keep their full detail below the wear. The original material stays untouched. apply starts from the object's present wear settings, or from a preset, and changes only what you pass. It also brings outdated wear up to date. remove restores the original. inspect reports settings, readiness and whether the wear is current. */
static inline mp_tool_reply mp_tool_object_wear(mp_scene *scene, mp_tool_object_wear_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "dirt", settings.dirt);
    mp_set_number(&w, "dirtAmount", settings.dirt_amount);
    mp_set_number(&w, "dirtBreakup", settings.dirt_breakup);
    mp_set_vector(&w, "dirtColor", settings.dirt_color);
    mp_set_number(&w, "dirtWidth", settings.dirt_width);
    mp_set_number(&w, "drips", settings.drips);
    mp_set_number(&w, "dust", settings.dust);
    mp_set_number(&w, "edgeAmount", settings.edge_amount);
    mp_set_number(&w, "edgeBreakup", settings.edge_breakup);
    mp_set_vector(&w, "edgeColor", settings.edge_color);
    mp_set_number(&w, "edgeWidth", settings.edge_width);
    mp_set_flag(&w, "edges", settings.edges);
    mp_set_number(&w, "fingerprints", settings.fingerprints);
    mp_set_flag(&w, "includeSharing", settings.include_sharing);
    mp_set_text(&w, "preset", settings.preset);
    mp_set_integer(&w, "resolution", settings.resolution);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_flag(&w, "unwrap", settings.unwrap);
    mp_set_number(&w, "wetness", settings.wetness);
    mp_set_number(&w, "wornMetalness", settings.worn_metalness);
    mp_set_number(&w, "wornRoughness", settings.worn_roughness);
    return mp_tool(scene, "object_wear", mp_end(&w));
}

typedef struct {
    mp_texts leave_out; /* Parts to leave out: grain in the color, relief, uneven shine, light inside skin and leaves, or worn edges, which up to 24 shapes get. Default none. */
    mp_texts objects; /* Objects to improve. Leave it out for the whole scene. Materials shared with other objects are copied first. */
    mp_flag preview; /* Only report what would change. Default false. */
    const char *surface; /* One surface for everything, instead of what the names say. One of: oak-natural, oak-planks-worn, walnut, pine-knotty, cherry, maple, mahogany, ebony, teak-deck, barn-wood, bark-oak, bark-pine, bark-birch, leaf-green, leaf-autumn, fallen-leaves, moss, grass-short, soil, mud-cracked, sand-beach, sand-rippled, snow, marble-white, marble-black, marble-green, granite-gray, terrazzo, travertine, limestone, sandstone, slate, granite-rough, cobblestone, pebbles, gravel, brick-red, brick-old, brick-whitewashed, tile-subway, tile-zellige, tile-terracotta, plaster-smooth, plaster-venetian, plaster-old, stucco, concrete-smooth, concrete-rough, asphalt, paint-wall, paint-peeling, paint-rusted, car-paint-red, car-paint-blue, lacquer-black, steel-brushed, steel-galvanized, chrome, iron-cast, iron-rusty, aluminum-blasted, titanium, gold-polished, silver-worn, brass-satin, copper-hammered, copper-verdigris, linen, denim, tweed, burlap, silk, wool-knit, velvet, suede, leather-brown, leather-black, leather-old, porcelain, celadon, stoneware, plastic-gloss, plastic-textured, rubber, carbon-fiber, glass-clear, glass-frosted, glass-reeded, glass-bottle, water-calm, water-sea, ice, honey, honey-creamy, syrup, caramel, wax, skin-light, skin-tan, skin-dark, paper, cardboard, cork. */
    const char *weather; /* Optional weather for the whole scene. Leave out to keep the existing weather. One of: rain, snow. */
} mp_tool_make_realistic_settings;
/* Make it look realistic. For the whole scene, keep the lighting layout, soften shadows, shade corners and use ACES. Add sunlit haze, glow, Fresnel reflections, water caustics and a denoised render where applicable. Name plain water Water and shiny floors Polished Floor. Give plain materials the surface of what they are made of, in one undo step: grain, relief, uneven shine, light inside skin and leaves, and worn edges on wood, metal and stone. Shapes and colors stay recognizable. Names of materials and objects decide the surface, so name things for what they are, such as Oak Door or Copper Pot. Materials that already have pictures, nodes, a pattern or glow are left alone. preview changes nothing and reports what would happen. */
static inline mp_tool_reply mp_tool_make_realistic(mp_scene *scene, mp_tool_make_realistic_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "leaveOut", settings.leave_out);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_flag(&w, "preview", settings.preview);
    mp_set_text(&w, "surface", settings.surface);
    mp_set_text(&w, "weather", settings.weather);
    return mp_tool(scene, "make_realistic", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: set, remove, inspect. */
    const char *material; /* Required. Material name or UUID. */
    mp_integer along; /* Bricks in one row of the picture, for rows, 1 to 4000. */
    mp_integer count; /* Boards across the picture for boards, or rows up the picture for rows, 1 to 4000. Rows need an even number. */
    mp_flag follows_length; /* Run the pattern along the longer side of the object, for wood. */
    mp_number meters; /* Width in meters that one picture covers, 0.0001 to 1000. 1 when a material gets its first real size. */
    mp_flag moves_with_shape; /* Lay the pictures by the UV map at their real size, for characters and other shapes that bend. */
    const char *spread; /* How repeats are hidden. repeat lines pictures up, for weaves and grids. scatter blends patches from random places, for stone, soil and rust. boards lays count boards side by side. rows lays rows of bricks. One of: repeat, scatter, boards, rows. */
    mp_number turn; /* Turn of the pattern in degrees, clockwise, -360 to 360. */
    mp_number uv_meters; /* Width in meters that the whole UV map covers, 0.0001 to 1000. Turns movesWithShape on. */
} mp_tool_material_real_size_settings;
/* Say how large a material's pictures are in the real world, so that wood grain, bricks or weave keep their true size on every object. set starts from the present values and changes only what you pass. remove lets the pictures follow the UV map again. inspect reports the values. The materials that come with MacPoly already have their real size. Works for opaque materials with ordinary pictures. */
static inline mp_tool_reply mp_tool_material_real_size(mp_scene *scene, mp_tool_material_real_size_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "material", settings.material);
    mp_set_integer(&w, "along", settings.along);
    mp_set_integer(&w, "count", settings.count);
    mp_set_flag(&w, "followsLength", settings.follows_length);
    mp_set_number(&w, "meters", settings.meters);
    mp_set_flag(&w, "movesWithShape", settings.moves_with_shape);
    mp_set_text(&w, "spread", settings.spread);
    mp_set_number(&w, "turn", settings.turn);
    mp_set_number(&w, "uvMeters", settings.uv_meters);
    return mp_tool(scene, "material_real_size", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: set, remove, inspect. */
    mp_texts materials; /* Required. The materials to change or look at. */
    mp_flag shift; /* Show another part of the pictures or of the pattern on each copy. Needs an opaque material with pictures that repeat. */
    mp_number shine; /* How far copies differ in roughness, 0 to 1. 0.35 is gentle. */
    mp_number tone; /* How far copies differ in brightness, and a little in warmth, 0 to 1. 0.35 is gentle. */
} mp_tool_material_vary_copies_settings;
/* Make objects and scattered pieces that share a material each look a little different, so that a brick wall or a wooden floor does not look stamped. Every copy keeps its look when it moves or is saved. set starts from the present values, or from a gentle setting, and changes only what you pass. remove makes all copies alike again. inspect reports the values. A wall that is one single mesh counts as one copy. */
static inline mp_tool_reply mp_tool_material_vary_copies(mp_scene *scene, mp_tool_material_vary_copies_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_texts(&w, "materials", settings.materials);
    mp_set_flag(&w, "shift", settings.shift);
    mp_set_number(&w, "shine", settings.shine);
    mp_set_number(&w, "tone", settings.tone);
    return mp_tool(scene, "material_vary_copies", mp_end(&w));
}

typedef struct {
    mp_texts materials; /* Leave out to check every material with bumps. Required with turn. */
    mp_flag turn; /* Turn the bumps of these materials around, whatever their pictures show. */
} mp_tool_material_relief_settings;
/* Check whether bumps are inside out, and turn them around. MacPoly reads the green of a normal map as pointing down the picture (DirectX), while most downloads point it up (OpenGL), which makes bumps look like dents. Imported GLB, USD and FBX files are converted already. Use this for pictures you add yourself. Without turn it only reports the direction that each picture shows: down is right, up is inside out, and unclear means flat or too faint to tell. With turn it turns the bumps of the named materials, also where other materials share the picture, as one undoable edit. */
static inline mp_tool_reply mp_tool_material_relief(mp_scene *scene, mp_tool_material_relief_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "materials", settings.materials);
    mp_set_flag(&w, "turn", settings.turn);
    return mp_tool(scene, "material_relief", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: set, remove, inspect. */
    mp_doubles accent_color; /* The color is multiplied by this in the deepest places. Linear red, green and blue, 0 to 1. */
    mp_number accent_edge; /* Where the shadow turns into the deeper accent. Used with three tones. From -1.0 to 1.0. */
    mp_flag again; /* With figures and set: start afresh on parts that are drawn already. */
    mp_flag back_light; /* A sun or lamp behind the figure gives the rim its own color, side and strength. Off, the rim takes the color of the main light. */
    mp_flag borders; /* Draw a line where this material meets another one on the same object. Both materials have to allow it. */
    mp_number bounce; /* Warm light from the ground on the shadow side. From 0.0 to 1.0. */
    mp_number calm; /* Shades the part as one smooth egg, so that a nose or cheek throws no hard shadow. For faces. From 0.0 to 1.0. */
    mp_number contact; /* Soft dark where parts meet or one lies over another, such as under a chin or a tier of cloth. Above 1 it gathers in narrow grooves and goes on to the accent color there, as between strands of hair. From 0.0 to 2.0. */
    mp_number contact_size; /* How far the soft shade reaches, in meters. From 0.001 to 10.0. */
    mp_number fade; /* Lines get thinner beyond this distance from the camera in meters. 0 keeps them the same. From 0.0 to 1000.0. */
    mp_texts figures; /* Draw whole characters in place of materials. Everything that is parented to them, moves with their bones or is attached to a bone comes along, and skin, eyes, hair, clothes, leather, wood and metal each get the preset that fits. Clear glass stays clear, and parts that are drawn already keep their settings. */
    mp_number fold_shade; /* Narrow, pointed shadows where cloth folds inward. From 0.0 to 1.0. */
    mp_number fold_size; /* How wide a fold is, in meters. Wider values find broad folds, small ones find fine pleats. From 0.001 to 10.0. */
    mp_number folds; /* How easily folds and creases get a line. 0 draws none. From 0.0 to 1.0. */
    mp_number frame; /* How firmly lines hold where something lies on this surface or hangs over it, such as hair, brows and mouth on a face. Keeps a face readable when the figure is small. From 0.0 to 1.0. */
    mp_number glow; /* Makes the drawn color brighter than its paint, for lamp panes, embers and magic. With bloom switched on, a halo spreads around it. From 0.0 to 4.0. */
    mp_number gradient; /* A quiet change of brightness inside each tone. 0 keeps every tone flat. From 0.0 to 1.0. */
    mp_flag illustrated; /* Blend tones like painted washes, with richer shadows, broken highlights and warm lines that taper toward the light. */
    mp_doubles ink_color; /* The color of the lines. Linear red, green and blue, 0 to 1. */
    mp_number inner_line; /* Thickness of lines inside the shape, compared with the outer one. From 0.0 to 1.0. */
    mp_number inner_tint; /* 0 draws lines in ink, 1 in a darker shade of the surface they lie on. The outer line takes only a hint of it. From 0.0 to 1.0. */
    mp_number lamp_light; /* How strongly lamps color the surface. 1 is quiet, 3 a warm glow. From 0.0 to 4.0. */
    mp_number line; /* Thickness of the outer ink line. 0 draws no lines. From 0.0 to 4.0. */
    mp_texts materials; /* The materials to change or look at. */
    mp_number own_hue; /* How far shadows deepen the color they fall on: blue hair gets a deeper blue, red hair a deeper red. The shadow and accent colors tint them on top. 0 uses only those two, and tools start there when they set one of them. From 0.0 to 1.0. */
    mp_number paper; /* A quiet, uneven pigment as on paper. From 0.0 to 1.0. */
    const char *preset; /* Start from the settings for this kind of surface. face is skin that stays calm, without a shadow from the nose. leather and wood start with lighter worn edges and darker creases, stone with flecks. flat shows the plain color without lines, for clouds, glow and painted highlights. One of: cloth, skin, face, eyes, hair, leather, wood, metal, scenery, stone, flat. */
    mp_number received_shadow; /* How strongly the shadows of other shapes fall on this one. From 0.0 to 1.0. */
    mp_number rim; /* A bright edge on the side away from the main light. From 0.0 to 1.0. */
    mp_number rim_width; /* How far the rim light reaches in. From 0.0 to 1.0. */
    mp_flag round_faces; /* Large flat faces of a low-poly shape take shadow as one round shape instead of tile by tile. Steep and sharp edges stay hard, and the model itself stays as it is. */
    mp_flag seam_lines; /* Draw an inner line along every edge that is marked as a seam. */
    mp_doubles shadow_color; /* The color is multiplied by this in the shadow. Linear red, green and blue, 0 to 1. */
    mp_number shadow_edge; /* Where light turns into shadow. Higher values give more shadow. From -1.0 to 1.0. */
    mp_flag sharp_lines; /* Draw an inner line along every edge that is marked as sharp. */
    const char *shine; /* Stepped shine: spot for leather and lacquer, band for hair, metal for brass and steel. One of: none, spot, band, metal. */
    mp_number shine_size; /* How large the spot or how wide the band is. From 0.0 to 1.0. */
    mp_number shine_strength; /* How bright the stepped shine is. From 0.0 to 1.0. */
    mp_number softness; /* 0 is a crisp edge between tones, 1 a wide blend. From 0.0 to 1.0. */
    mp_number speckle; /* Darker and lighter flecks as in stone, bark and rough plaster. From 0.0 to 1.0. */
    mp_number speckle_size; /* How large one fleck is, in meters. From 0.0001 to 10.0. */
    mp_integer tones; /* 1 shows the plain color, 2 adds a shadow tone, 3 adds a deeper accent. */
    mp_number wear; /* Lighter, worn places along edges and ridges, found from the shape and broken up like brushwork. For leather, wood and painted things. 0 shows none. From 0.0 to 1.0. */
    mp_number wear_size; /* How wide the worn edge is, in meters. From 0.0001 to 10.0. */
} mp_tool_material_anime_settings;
/* Draw materials as in a hand-drawn film: clean tones with a shadow color of their own, stepped shine, rim light and ink lines, the same in the working view and in final pictures. set starts from the present look, or from preset, and changes only what you pass. remove goes back to realistic light. inspect reports the values. The base color and its pictures stay as they are. Lace and stitches of a ruffle are drawn along with its cloth when they have no look yet, and alsoDrawn names them. Pass figures instead of materials to draw a whole character in one step. */
static inline mp_tool_reply mp_tool_material_anime(mp_scene *scene, mp_tool_material_anime_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_numbers(&w, "accentColor", settings.accent_color);
    mp_set_number(&w, "accentEdge", settings.accent_edge);
    mp_set_flag(&w, "again", settings.again);
    mp_set_flag(&w, "backLight", settings.back_light);
    mp_set_flag(&w, "borders", settings.borders);
    mp_set_number(&w, "bounce", settings.bounce);
    mp_set_number(&w, "calm", settings.calm);
    mp_set_number(&w, "contact", settings.contact);
    mp_set_number(&w, "contactSize", settings.contact_size);
    mp_set_number(&w, "fade", settings.fade);
    mp_set_texts(&w, "figures", settings.figures);
    mp_set_number(&w, "foldShade", settings.fold_shade);
    mp_set_number(&w, "foldSize", settings.fold_size);
    mp_set_number(&w, "folds", settings.folds);
    mp_set_number(&w, "frame", settings.frame);
    mp_set_number(&w, "glow", settings.glow);
    mp_set_number(&w, "gradient", settings.gradient);
    mp_set_flag(&w, "illustrated", settings.illustrated);
    mp_set_numbers(&w, "inkColor", settings.ink_color);
    mp_set_number(&w, "innerLine", settings.inner_line);
    mp_set_number(&w, "innerTint", settings.inner_tint);
    mp_set_number(&w, "lampLight", settings.lamp_light);
    mp_set_number(&w, "line", settings.line);
    mp_set_texts(&w, "materials", settings.materials);
    mp_set_number(&w, "ownHue", settings.own_hue);
    mp_set_number(&w, "paper", settings.paper);
    mp_set_text(&w, "preset", settings.preset);
    mp_set_number(&w, "receivedShadow", settings.received_shadow);
    mp_set_number(&w, "rim", settings.rim);
    mp_set_number(&w, "rimWidth", settings.rim_width);
    mp_set_flag(&w, "roundFaces", settings.round_faces);
    mp_set_flag(&w, "seamLines", settings.seam_lines);
    mp_set_numbers(&w, "shadowColor", settings.shadow_color);
    mp_set_number(&w, "shadowEdge", settings.shadow_edge);
    mp_set_flag(&w, "sharpLines", settings.sharp_lines);
    mp_set_text(&w, "shine", settings.shine);
    mp_set_number(&w, "shineSize", settings.shine_size);
    mp_set_number(&w, "shineStrength", settings.shine_strength);
    mp_set_number(&w, "softness", settings.softness);
    mp_set_number(&w, "speckle", settings.speckle);
    mp_set_number(&w, "speckleSize", settings.speckle_size);
    mp_set_integer(&w, "tones", settings.tones);
    mp_set_number(&w, "wear", settings.wear);
    mp_set_number(&w, "wearSize", settings.wear_size);
    return mp_tool(scene, "material_anime", mp_end(&w));
}

typedef struct {
    const char *search; /* Words that the node's name, purpose or group must contain. */
} mp_tool_material_nodes_catalog_settings;
/* List every material node with its purpose, sockets, settings, ranges and choices. */
static inline mp_tool_reply mp_tool_material_nodes_catalog(mp_scene *scene, mp_tool_material_nodes_catalog_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "search", settings.search);
    return mp_tool(scene, "material_nodes_catalog", mp_end(&w));
}

typedef struct {
    const char *material; /* Required. Material name or UUID. */
} mp_tool_material_nodes_get_settings;
/* Read a material's nodes, connections, image size, followed object and problems, and whether its images are up to date. */
static inline mp_tool_reply mp_tool_material_nodes_get(mp_scene *scene, mp_tool_material_nodes_get_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "material", settings.material);
    return mp_tool(scene, "material_nodes_get", mp_end(&w));
}

typedef struct {
    const char *material; /* Required. Material name or UUID. */
    const char *nodes; /* Required. JSON. Up to 512 of {id, kind, name?} plus settings by key, image (name or UUID) and wrap (repeat, clampToEdge, mirroredRepeat) for imageTexture, ramp [{position, color}] for colorRamp, curves {all, red, green, blue: [[x, y]]} for colorCurves, position [x, y] on the canvas. Colors are linear. One node has the kind principledOutput. */
    const char *follow_object; /* Mesh object whose real shape the patterns follow, by name or UUID. Empty text follows the flat UV map. By default as before. */
    const char *links; /* JSON. Connections as {from: "id.Socket", to: "id.Socket"}. */
    mp_integer resolution; /* Width and height of each image: 256, 512, 1024, 2048 or 4096. By default as before, or 1024. */
    mp_flag unwrap; /* Allow a new UV map on the followed object when it has none that works. Default false. */
} mp_tool_material_nodes_set_settings;
/* Build a material from nodes, replacing the nodes it has. MacPoly makes its color, metal, roughness, bump and glow images as one undoable edit. */
static inline mp_tool_reply mp_tool_material_nodes_set(mp_scene *scene, mp_tool_material_nodes_set_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "material", settings.material);
    mp_set_json(&w, "nodes", settings.nodes);
    mp_set_text(&w, "followObject", settings.follow_object);
    mp_set_json(&w, "links", settings.links);
    mp_set_integer(&w, "resolution", settings.resolution);
    mp_set_flag(&w, "unwrap", settings.unwrap);
    return mp_tool(scene, "material_nodes_set", mp_end(&w));
}

typedef struct {
    const char *material; /* Required. Material name or UUID. */
    const char *follow_object; /* Mesh object whose real shape the patterns follow, by name or UUID. Empty text follows the flat UV map. By default as before. */
    mp_integer resolution; /* Width and height of each image: 256, 512, 1024, 2048 or 4096. By default as before, or 1024. */
    const char *steps; /* JSON. Up to 512 steps. Name nodes by name, UUID, or the id given in an earlier add. {do:add, id?, kind, name?, ...}, {do:set, node, name?, ...}, {do:remove, node}, {do:connect, from, to}, {do:disconnect, to}. from and to are "node.Socket". add and set take settings by key, image (name or UUID) and wrap (repeat, clampToEdge, mirroredRepeat) for imageTexture, ramp [{position, color}] for colorRamp, curves {all, red, green, blue: [[x, y]]} for colorCurves, position [x, y] on the canvas. Colors are linear. */
    mp_flag unwrap; /* Allow a new UV map on the followed object when it has none that works. Default false. */
} mp_tool_material_nodes_edit_settings;
/* Change a material's nodes, image size or followed object as one undoable edit. Steps run in order and nothing changes if one fails. */
static inline mp_tool_reply mp_tool_material_nodes_edit(mp_scene *scene, mp_tool_material_nodes_edit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "followObject", settings.follow_object);
    mp_set_integer(&w, "resolution", settings.resolution);
    mp_set_json(&w, "steps", settings.steps);
    mp_set_flag(&w, "unwrap", settings.unwrap);
    return mp_tool(scene, "material_nodes_edit", mp_end(&w));
}

typedef struct {
    const char *material; /* Required. Material name or UUID. */
    const char *ready; /* Required. Ready material One of: marble, oak, bricks, tiles, concrete, rust, hammeredCopper, leather, fabric, lava, ice, camouflage, rippleEnamel, lapisMosaic. */
    const char *follow_object; /* Mesh object whose real shape the patterns follow, by name or UUID. Empty text follows the flat UV map. By default as before. */
    mp_integer resolution; /* Width and height of each image: 256, 512, 1024, 2048 or 4096. By default as before, or 1024. */
    mp_flag unwrap; /* Allow a new UV map on the followed object when it has none that works. Default false. */
} mp_tool_material_nodes_apply_ready_settings;
/* Give a material a ready set of nodes, replacing the nodes it has. marble: Polished white stone with soft gray veins. oak: Warm planks with fine grain and a satin finish. bricks: Rough red bricks set back by pale mortar. tiles: Shiny blue tiles, each a little different. concrete: Matte gray with stains and small pores. rust: Bare steel eaten by rough orange rust. hammeredCopper: Bright copper with round hammer marks. leather: Dark brown hide with fine creases. fabric: Threads that cross over and under. lava: Dark crust over glowing cracks. ice: Pale blue ice with white fractures. camouflage: Flat patches in four forest colors. rippleEnamel: Raised gold rings on polished teal enamel. lapisMosaic: Cobalt tiles with raised golden borders and deep blue centers. */
static inline mp_tool_reply mp_tool_material_nodes_apply_ready(mp_scene *scene, mp_tool_material_nodes_apply_ready_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "ready", settings.ready);
    mp_set_text(&w, "followObject", settings.follow_object);
    mp_set_integer(&w, "resolution", settings.resolution);
    mp_set_flag(&w, "unwrap", settings.unwrap);
    return mp_tool(scene, "material_nodes_apply_ready", mp_end(&w));
}

typedef struct {
    const char *material; /* Required. Material name or UUID. */
    mp_flag unwrap; /* Allow a new UV map on the followed object when it has none that works. Default false. */
} mp_tool_material_nodes_update_settings;
/* Make a material's images again after the followed shape or a source picture changed. */
static inline mp_tool_reply mp_tool_material_nodes_update(mp_scene *scene, mp_tool_material_nodes_update_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "material", settings.material);
    mp_set_flag(&w, "unwrap", settings.unwrap);
    return mp_tool(scene, "material_nodes_update", mp_end(&w));
}

typedef struct {
    const char *material; /* Required. Material name or UUID. */
} mp_tool_material_nodes_remove_settings;
/* Remove a material's nodes and keep its look as ordinary images. */
static inline mp_tool_reply mp_tool_material_nodes_remove(mp_scene *scene, mp_tool_material_nodes_remove_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "material", settings.material);
    return mp_tool(scene, "material_nodes_remove", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: inspect, setup, stroke, fill, gradient, add_layer, change_layer, duplicate_layer, move_layer, merge_down, remove_layer, clear_layer, mask, bump, flatten, remove. */
    const char *object; /* Required. Mesh object name or UUID. */
    mp_number angle; /* Tip angle in degrees. */
    const char *blend; /* Layer blending One of: normal, multiply, screen, overlay, add, subtract, color. */
    mp_flag build_up; /* Passing a place again in the same stroke adds paint. Default false. */
    mp_number bump; /* How strongly painted height shows, 0 to 0.2. */
    mp_doubles clone_from; /* Canvas place that clone copies from. */
    mp_vector color; /* sRGB color, each 0 to 1. */
    mp_vector end_color; /* sRGB color at the end of a gradient. Without it the gradient fades out. */
    mp_integers faces; /* Faces for region faces, named on the shape as it is edited. Everything that sculpt levels and modifiers make of them is painted. */
    mp_flag follow_stroke; /* Turn the tip along the stroke. */
    mp_number hardness; /* 0 to 1. */
    mp_number height; /* 0 to 1. 0.5 is level. */
    const char *layer; /* Layer name or UUID. Default is the top layer. */
    const char *mask; /* Mask change for the mask action One of: reveal, hide, invert, remove. */
    mp_number mask_value; /* Paint the layer's mask with this value instead of the channels. 0 hides, 1 shows. */
    mp_number metalness; /* 0 to 1. */
    mp_flag mirror; /* Also paint the other side across the object's X axis. */
    const char *name; /* New layer name, for add_layer and change_layer. */
    mp_number opacity; /* Layer opacity, 0 to 1. */
    const char *picture; /* Project image to use as color. */
    const char *points; /* JSON. Places on the canvas from 0 at the left and top to 1 at the right and bottom. A stroke takes 1 to 4096, a gradient takes 2, and island or similar fills take 1. */
    mp_integer position; /* Place for move_layer, counted from 0 at the bottom. */
    mp_flag pressure_size; /* Light pressure paints narrower. Default true. */
    mp_flag pressure_strength; /* Light pressure paints fainter. Default false. */
    mp_flag radial; /* Round gradient. */
    mp_number radius; /* Brush radius in meters. Default is a twentieth of the object's size. */
    mp_flag random_angle; /* Turn every dab at random. */
    const char *region; /* Part for fill and gradient. Default object, or faces when faces are given. One of: object, faces, island, similar. */
    mp_number roughness; /* 0 to 1. */
    mp_number scatter; /* How far dabs stray as a share of the brush width. */
    mp_integer seed; /* Variation of scatter and random turns. */
    mp_flag separate_tiles; /* For setup: one image for each UV square (UDIM). Fixed once there are paint layers. */
    mp_integer size; /* Side of new maps: 256, 512, 1024, 2048 or 4096. Materials with images keep their size. Fixed once there are paint layers. */
    mp_integer slot; /* Material slot. Default 0. */
    mp_number spacing; /* Distance between dabs as a share of the brush width. */
    const char *stencil; /* Project image placed over the canvas and painted through. */
    mp_number stencil_angle; /* Degrees. */
    mp_doubles stencil_center; /* Center of the stencil on the canvas. Default 0.5, 0.5. */
    mp_number stencil_width; /* Width of the stencil as a share of the canvas. Default 1. */
    mp_number strength; /* 0 to 1. Default 1. */
    const char *tip; /* round, square, chalk, bristle, sponge, speckle, splatter, scratches, or a project image by name or UUID. */
    mp_number tolerance; /* Color difference for region similar, 0 to 1. Default 0.1. */
    const char *tool; /* For stroke. Default paint. One of: paint, erase, smear, blur, clone. */
    mp_flag unwrap; /* For setup: give the object a new UV layout first. */
    const char *view; /* Direction the canvas looks from. Default front. camera uses the active camera. One of: front, back, left, right, top, bottom, camera. */
    mp_flag visible; /* For change_layer. */
} mp_tool_object_paint_settings;
/* Paint a mesh object in layers above its original material. Strokes follow the surface across UV seams. The flattened result is ordinary image maps. inspect reports layers and what is in the way. setup unwraps or turns nodes into images. stroke, fill and gradient paint on a layer and make one when there is none. flatten keeps the look and drops the layers. remove restores the original material exactly. */
static inline mp_tool_reply mp_tool_object_paint(mp_scene *scene, mp_tool_object_paint_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "angle", settings.angle);
    mp_set_text(&w, "blend", settings.blend);
    mp_set_flag(&w, "buildUp", settings.build_up);
    mp_set_number(&w, "bump", settings.bump);
    mp_set_numbers(&w, "cloneFrom", settings.clone_from);
    mp_set_vector(&w, "color", settings.color);
    mp_set_vector(&w, "endColor", settings.end_color);
    mp_set_integers(&w, "faces", settings.faces);
    mp_set_flag(&w, "followStroke", settings.follow_stroke);
    mp_set_number(&w, "hardness", settings.hardness);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "layer", settings.layer);
    mp_set_text(&w, "mask", settings.mask);
    mp_set_number(&w, "maskValue", settings.mask_value);
    mp_set_number(&w, "metalness", settings.metalness);
    mp_set_flag(&w, "mirror", settings.mirror);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "opacity", settings.opacity);
    mp_set_text(&w, "picture", settings.picture);
    mp_set_json(&w, "points", settings.points);
    mp_set_integer(&w, "position", settings.position);
    mp_set_flag(&w, "pressureSize", settings.pressure_size);
    mp_set_flag(&w, "pressureStrength", settings.pressure_strength);
    mp_set_flag(&w, "radial", settings.radial);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_flag(&w, "randomAngle", settings.random_angle);
    mp_set_text(&w, "region", settings.region);
    mp_set_number(&w, "roughness", settings.roughness);
    mp_set_number(&w, "scatter", settings.scatter);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_flag(&w, "separateTiles", settings.separate_tiles);
    mp_set_integer(&w, "size", settings.size);
    mp_set_integer(&w, "slot", settings.slot);
    mp_set_number(&w, "spacing", settings.spacing);
    mp_set_text(&w, "stencil", settings.stencil);
    mp_set_number(&w, "stencilAngle", settings.stencil_angle);
    mp_set_numbers(&w, "stencilCenter", settings.stencil_center);
    mp_set_number(&w, "stencilWidth", settings.stencil_width);
    mp_set_number(&w, "strength", settings.strength);
    mp_set_text(&w, "tip", settings.tip);
    mp_set_number(&w, "tolerance", settings.tolerance);
    mp_set_text(&w, "tool", settings.tool);
    mp_set_flag(&w, "unwrap", settings.unwrap);
    mp_set_text(&w, "view", settings.view);
    mp_set_flag(&w, "visible", settings.visible);
    return mp_tool(scene, "object_paint", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: list, fromMask, fromParts, fromUVs, fromSharpEdges, fromMaterials, grow, shrink, hide, show, isolate, remove, showAll, clear. */
    const char *object; /* Required. Mesh object name or UUID. */
    mp_number angle; /* Degrees that count as a sharp edge for fromSharpEdges, 1 to 180 (default 30). */
    mp_integer set; /* Set number from list. Needed for grow, shrink, hide, show, isolate and remove. */
} mp_tool_mesh_face_sets_settings;
/* List, make, change, hide or remove the face sets of a sculpt. Works on triangle, dynamic and detail-level sculpts. Paint sets with mesh_sculpt_stroke and the faceSet brush. */
static inline mp_tool_reply mp_tool_mesh_face_sets(mp_scene *scene, mp_tool_mesh_face_sets_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "angle", settings.angle);
    mp_set_integer(&w, "set", settings.set);
    return mp_tool(scene, "mesh_face_sets", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: grow, shrink, blur, sharpen, cavities, edges, clear, invert, outline, extract. */
    const char *object; /* Required. Mesh object name or UUID. */
    mp_flag erase; /* For outline: remove the mask there (default false). */
    mp_vector eye; /* World position to look from, with perspective. */
    mp_flag front_only; /* For outline: leave the far side alone (default false). */
    mp_vectors points; /* 3 to 512 points around the outline. */
    mp_integer steps; /* Repeats of grow, shrink, blur or sharpen, 1 to 64 (default 1). */
    mp_flag symmetry_x; /* Mirror the outline across the object's X axis (default false). */
    mp_number thickness; /* For extract: thickness in object units. */
    mp_vector view_direction; /* World direction to look in, without perspective. Give this or eye. */
} mp_tool_mesh_sculpt_mask_settings;
/* Change the sculpt mask: grow, shrink, blur, sharpen, add cavities or edges, clear, invert, or mask inside an outline. extract makes a new closed object from the masked faces. */
static inline mp_tool_reply mp_tool_mesh_sculpt_mask(mp_scene *scene, mp_tool_mesh_sculpt_mask_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "erase", settings.erase);
    mp_set_vector(&w, "eye", settings.eye);
    mp_set_flag(&w, "frontOnly", settings.front_only);
    mp_set_vectors(&w, "points", settings.points);
    mp_set_integer(&w, "steps", settings.steps);
    mp_set_flag(&w, "symmetryX", settings.symmetry_x);
    mp_set_number(&w, "thickness", settings.thickness);
    mp_set_vector(&w, "viewDirection", settings.view_direction);
    return mp_tool(scene, "mesh_sculpt_mask", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_vectors points; /* Required. 3 to 512 points around the outline. */
    mp_flag auto_triangulate; /* Turn quads into triangles first (default true). */
    mp_vector eye; /* World position to look from, with perspective. */
    const char *mode; /* cut or fill (default cut). One of: cut, fill. */
    mp_flag symmetry_x; /* Mirror the outline across the object's X axis (default false). */
    mp_vector view_direction; /* World direction to look in, without perspective. Give this or eye. */
} mp_tool_mesh_sculpt_trim_settings;
/* Cut away or fill the part of a closed triangle sculpt inside an outline, straight through in the viewing direction. The result is closed. Refuses detail levels, open meshes and hidden faces without changing anything. */
static inline mp_tool_reply mp_tool_mesh_sculpt_trim(mp_scene *scene, mp_tool_mesh_sculpt_trim_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_vectors(&w, "points", settings.points);
    mp_set_flag(&w, "autoTriangulate", settings.auto_triangulate);
    mp_set_vector(&w, "eye", settings.eye);
    mp_set_text(&w, "mode", settings.mode);
    mp_set_flag(&w, "symmetryX", settings.symmetry_x);
    mp_set_vector(&w, "viewDirection", settings.view_direction);
    return mp_tool(scene, "mesh_sculpt_trim", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    const char *points; /* Required. JSON. 2 to 1000 points in order. Give each a vertexID, an edgeID, a faceID with position, or a position alone. */
    mp_flag closed; /* Join the last point to the first (default false). Needs three points. */
    mp_vector direction; /* Local-space direction of sight, without perspective. Use either eye or direction. */
    mp_vector eye; /* Local-space position to cut from, with perspective. */
    mp_flag through; /* Also cut the hidden side (default false). */
} mp_tool_mesh_cut_settings;
/* Knife: cut a mesh along explicit points on vertices, edges or inside faces, across every face between them. Points on one face are joined there. Others are joined as seen from 'eye' or along 'direction', by default looking straight at the surface between them. A cut that ends inside a face is joined to its nearest reachable corner, and a loop inside a face gets two joining edges. One undo step. Nothing changes on failure. */
static inline mp_tool_reply mp_tool_mesh_cut(mp_scene *scene, mp_tool_mesh_cut_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_json(&w, "points", settings.points);
    mp_set_flag(&w, "closed", settings.closed);
    mp_set_vector(&w, "direction", settings.direction);
    mp_set_vector(&w, "eye", settings.eye);
    mp_set_flag(&w, "through", settings.through);
    return mp_tool(scene, "mesh_cut", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. What to do. 'isolate' shows only the given objects, 'endIsolation' shows everything again. One of: hide, hideOthers, reveal, isolate, endIsolation. */
    const char *domain; /* Act on mesh parts of this kind. Needs exactly one mesh object. One of: vertex, edge, face. */
    mp_integers ids; /* Parts to hide, or to keep with 'hideOthers'. Hiding a vertex or edge hides every face that uses it. */
    mp_texts objects; /* Objects to act on. Default: the current selection. Not used by 'reveal' for objects, which reveals all, or by 'endIsolation'. */
} mp_tool_visibility_change_settings;
/* Hide, reveal or isolate objects or parts of one mesh, to work without clutter. Hidden objects still render, and hidden parts stay in renders and exports. One undo step. */
static inline mp_tool_reply mp_tool_visibility_change(mp_scene *scene, mp_tool_visibility_change_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "domain", settings.domain);
    mp_set_integers(&w, "ids", settings.ids);
    mp_set_texts(&w, "objects", settings.objects);
    return mp_tool(scene, "visibility_change", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. What to do. One of: copy, cut, paste. */
    mp_texts objects; /* Copy and cut: the objects. Default: the current selection. */
    mp_doubles offset; /* Paste: how far to move the copy, as x, y and z. Default: none. */
} mp_tool_clipboard_use_settings;
/* Copy, cut or paste objects with children, materials, modifiers, rigs and motion, also from one open project to another. Leaves the person's own clipboard alone. */
static inline mp_tool_reply mp_tool_clipboard_use(mp_scene *scene, mp_tool_clipboard_use_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_numbers(&w, "offset", settings.offset);
    return mp_tool(scene, "clipboard_use", mp_end(&w));
}

typedef struct {
    mp_texts objects; /* Required. Two or more mesh objects. The others go into the first one. */
    const char *new_name; /* Name for the joined object. Default: the name of the first one. */
} mp_tool_objects_join_settings;
/* Join two or more mesh objects into one. Every part keeps its place and materials. The first keeps its name, pivot and modifiers, the others are gone. Touching parts are not fused; use mesh_boolean. */
static inline mp_tool_reply mp_tool_objects_join(mp_scene *scene, mp_tool_objects_join_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_text(&w, "newName", settings.new_name);
    return mp_tool(scene, "objects_join", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. What to do. One of: move, turn, resize. */
    mp_doubles amount; /* Required. Along the three directions. Move: meters. Turn: degrees for one direction, zero for the others. Resize: factors, 1 keeps the size. */
    mp_doubles anchor; /* Puts the anchor at this x, y and z first. Default: where it is. */
    const char *around; /* The point that turn and resize work around. Default: middle. One of: middle, box, each, last, anchor. */
    const char *directions; /* Which directions X, Y and Z follow. Default: world. One of: world, object, parent, surface, anchor. */
    mp_texts objects; /* Whole objects to change. Default: the selection. */
} mp_tool_selection_transform_settings;
/* Move, turn or resize the selected objects or mesh parts along chosen directions and around a chosen point, as one undo step. */
static inline mp_tool_reply mp_tool_selection_transform(mp_scene *scene, mp_tool_selection_transform_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_numbers(&w, "amount", settings.amount);
    mp_set_numbers(&w, "anchor", settings.anchor);
    mp_set_text(&w, "around", settings.around);
    mp_set_text(&w, "directions", settings.directions);
    mp_set_texts(&w, "objects", settings.objects);
    return mp_tool(scene, "selection_transform", mp_end(&w));
}

typedef struct {
    const char *outline; /* Required. JSON. At least three points. */
    const char *combine; /* What happens to the selection. Default: replace. One of: replace, add, subtract. */
    mp_flag covered; /* Also select what other surfaces cover. Default: false. */
    const char *domain; /* Which parts. Default: face. One of: vertex, edge, face. */
    const char *object; /* Mesh object whose parts to select, by name or UUID. Leave out to select whole objects. */
} mp_tool_selection_region_settings;
/* Select objects or mesh parts inside an outline drawn on the active camera's picture, like the lasso. Covered parts stay out by default. */
static inline mp_tool_reply mp_tool_selection_region(mp_scene *scene, mp_tool_selection_region_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_json(&w, "outline", settings.outline);
    mp_set_text(&w, "combine", settings.combine);
    mp_set_flag(&w, "covered", settings.covered);
    mp_set_text(&w, "domain", settings.domain);
    mp_set_text(&w, "object", settings.object);
    return mp_tool(scene, "selection_region", mp_end(&w));
}

typedef struct {
    const char *camera; /* JSON. For cameras. Lens and sensor in millimeters. */
    const char *light; /* JSON. For lights. Color from 0 to 1. Range in meters, 0 for no limit. Cones are for spot lights, width and height for area lights. */
    mp_flag locked; /* Lock them against changes. */
    const char *material; /* JSON. Material of one slot. A material changes on every object that uses it. */
    const char *modifier; /* JSON. One modifier that they already have. */
    mp_texts objects; /* Objects to change. Default: the selection. */
    const char *place; /* JSON. Position in meters, rotation in degrees and scale, one axis at a time. With 'world' true from the world, otherwise from the parent. */
    mp_flag render_visible; /* Include them in renders. */
    mp_flag visible; /* Show them in the view. */
} mp_tool_objects_edit_settings;
/* Set the same values on many objects: visibility, place, light, camera, material or modifier. What you leave out stays as it is on each. One undo step. */
static inline mp_tool_reply mp_tool_objects_edit(mp_scene *scene, mp_tool_objects_edit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_json(&w, "camera", settings.camera);
    mp_set_json(&w, "light", settings.light);
    mp_set_flag(&w, "locked", settings.locked);
    mp_set_json(&w, "material", settings.material);
    mp_set_json(&w, "modifier", settings.modifier);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_json(&w, "place", settings.place);
    mp_set_flag(&w, "renderVisible", settings.render_visible);
    mp_set_flag(&w, "visible", settings.visible);
    return mp_tool(scene, "objects_edit", mp_end(&w));
}

typedef struct {
    mp_texts items; /* Required. What to move, in the order wanted. Children come along. */
    const char *place; /* Required. Where it goes, seen from 'target'. One of: before, after, inside. */
    const char *target; /* Required. Object or collection, by name or UUID. */
} mp_tool_scene_arrange_settings;
/* Tidy the scene list: order objects and collections, put them into a collection, or under a parent object. Nothing moves in the scene. One undo step. */
static inline mp_tool_reply mp_tool_scene_arrange(mp_scene *scene, mp_tool_scene_arrange_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "items", settings.items);
    mp_set_text(&w, "place", settings.place);
    mp_set_text(&w, "target", settings.target);
    return mp_tool(scene, "scene_arrange", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. inspect reports pieces. transform moves, turns and scales. set places single corners. split cuts faces loose. rip opens edges inside a piece. stitch moves the partner piece here and joins it, weld joins both halfway. relax evens out stretch, relaxBrush does so along a path. pin and unpin hold and release corners. movePins drags pinned corners and unfolds the rest. straighten makes a grid of quads even. turnToEdge levels the longest outline edge, turnUpright points world up to the top. stack lays matching pieces on the first one. copy takes the map of another object with the same faces. One of: inspect, transform, set, split, rip, stitch, weld, relax, relaxBrush, pin, unpin, movePins, straighten, align, distribute, turnToEdge, turnUpright, pack, stack, copy. */
    const char *object; /* Required. Mesh object name or UUID. */
    mp_flag allow_shared; /* Several objects can use one mesh. Allow the edit to change all of them (default false). */
    const char *axis; /* For distribute. One of: u, v. */
    mp_doubles box_max; /* Two numbers, U then V. V points down. */
    mp_doubles box_min; /* Two numbers, U then V. V points down. */
    mp_integers corners; /* Face corners to work on. Every corner at the same UV point follows. */
    mp_number degrees; /* Turn in degrees, clockwise on screen. */
    mp_integers edges; /* Edges for rip, stitch and weld, or both ends of each edge for other actions. */
    mp_flag equalize_scale; /* For pack. Give every piece the same image detail. */
    mp_integers faces; /* Faces to work on. The first is the active one. Without faces, edges or corners, relax and pack take the whole map. */
    mp_flag follow; /* For straighten. Go on through connected quads (default false). */
    mp_flag keep_borders; /* For relax and relaxBrush. Keep outlines in place (default true). */
    mp_flag keep_scale; /* For pack. Keep every piece at its size. */
    mp_flag keep_stacks; /* For pack. Pieces on top of each other stay together. */
    mp_doubles move; /* Two numbers, U then V. V points down. */
    mp_integer padding; /* For pack. Pixels between pieces (default 4). */
    const char *path; /* JSON. For relaxBrush. Places in UV space, one dab each. */
    mp_doubles pivot; /* Center of the turn and scale. Default is the middle of the selection. */
    const char *positions; /* JSON. For set and movePins. */
    mp_number radius; /* For relaxBrush. Radius in UV units (default 0.1). */
    const char *rotation; /* For pack. Default any. One of: none, quarter, any. */
    mp_doubles scale; /* Two numbers, U then V. V points down. */
    const char *side; /* For align. One of: left, right, top, bottom, centerU, centerV. */
    const char *source; /* For copy. The object to take UVs from. */
    mp_number strength; /* For relaxBrush. 0 to 1 (default 0.5). */
    mp_integer texture_size; /* For pack. Image size in pixels that padding refers to (default 2048). */
    mp_integer tile; /* For pack. UDIM tile to fill, 1001 to 2000 (default 1001). */
} mp_tool_uv_edit_settings;
/* Edit the active UV map of a mesh in place: move, split, stitch, relax, unfold around pins, straighten, line up, pack, stack or copy. Other maps, pins, cut marks and materials stay. One undo step. Use action inspect for pieces, bounds and stretch. */
static inline mp_tool_reply mp_tool_uv_edit(mp_scene *scene, mp_tool_uv_edit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "allowShared", settings.allow_shared);
    mp_set_text(&w, "axis", settings.axis);
    mp_set_numbers(&w, "boxMax", settings.box_max);
    mp_set_numbers(&w, "boxMin", settings.box_min);
    mp_set_integers(&w, "corners", settings.corners);
    mp_set_number(&w, "degrees", settings.degrees);
    mp_set_integers(&w, "edges", settings.edges);
    mp_set_flag(&w, "equalizeScale", settings.equalize_scale);
    mp_set_integers(&w, "faces", settings.faces);
    mp_set_flag(&w, "follow", settings.follow);
    mp_set_flag(&w, "keepBorders", settings.keep_borders);
    mp_set_flag(&w, "keepScale", settings.keep_scale);
    mp_set_flag(&w, "keepStacks", settings.keep_stacks);
    mp_set_numbers(&w, "move", settings.move);
    mp_set_integer(&w, "padding", settings.padding);
    mp_set_json(&w, "path", settings.path);
    mp_set_numbers(&w, "pivot", settings.pivot);
    mp_set_json(&w, "positions", settings.positions);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_text(&w, "rotation", settings.rotation);
    mp_set_numbers(&w, "scale", settings.scale);
    mp_set_text(&w, "side", settings.side);
    mp_set_text(&w, "source", settings.source);
    mp_set_number(&w, "strength", settings.strength);
    mp_set_integer(&w, "textureSize", settings.texture_size);
    mp_set_integer(&w, "tile", settings.tile);
    return mp_tool(scene, "uv_edit", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    const char *output_path; /* Required. Destination .png file path. */
    mp_vector color; /* Line color, 0 to 1 for red, green and blue (default black). */
    mp_flag filled; /* Tint the faces (default true). */
    mp_integer size; /* Width and height in pixels, 64 to 8192 (default 2048). */
    mp_integer tile; /* UDIM tile, 1001 to 2000 (default 1001). */
} mp_tool_uv_layout_image_settings;
/* Save the active UV map of a mesh as a PNG with a clear background, to paint over in another app. */
static inline mp_tool_reply mp_tool_uv_layout_image(mp_scene *scene, mp_tool_uv_layout_image_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_vector(&w, "color", settings.color);
    mp_set_flag(&w, "filled", settings.filled);
    mp_set_integer(&w, "size", settings.size);
    mp_set_integer(&w, "tile", settings.tile);
    return mp_tool(scene, "uv_layout_image", mp_end(&w));
}

typedef struct {
    mp_texts objects; /* Required. 1 to 256 objects. Include every object that uses the same mesh. */
    mp_flag cut; /* Give rings, frames and curved pieces extra seams in the new UV map when that leaves much less of the images empty (default true). The mesh stays as it is. */
    const char *detail; /* even gives every surface the same image detail. asBefore gives more room to pieces that had finer images (default even). One of: even, asBefore. */
    mp_flag keep_maps; /* Keep the earlier UV maps beside the new one (default true). */
    const char *name; /* Name of the material and the UV map (default Texture Set). Using it again on the same objects updates that material. */
    mp_integer padding; /* Pixels kept free around each piece, 1 to 64 (default 8). */
    const char *rotation; /* How pieces may turn to fit (default any). One of: none, quarter, any. */
    mp_flag share_places; /* Equal pieces with the same material that lie on top of each other keep sharing one place (default true). Pass false when every surface needs its own place, such as for baked light. */
    mp_integer size; /* Width of every shared image, and its height unless trim makes it flatter, 64 to 4096 (default 2048). */
    mp_flag trim; /* Make the images flatter, such as 2048 by 256, when their lower part would stay empty. Detail stays the same (default true). Pass false for square images. */
} mp_tool_texture_set_settings;
/* Give several textured objects one material with one shared set of images, looking the same as before, so a game draws them with one material. Packs their UV maps into a new shared one and draws color, opacity, roughness, metal, normal, occlusion and glow into it. Objects whose materials cannot be one, such as with another clear coat or transparency, get a set of their own in the same step, listed in sets. One object can be in several sets, such as a lantern whose glass and metal differ: it stays one mesh with one material slot for each set. The old materials stay in the project. One undo step. */
static inline mp_tool_reply mp_tool_texture_set(mp_scene *scene, mp_tool_texture_set_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_flag(&w, "cut", settings.cut);
    mp_set_text(&w, "detail", settings.detail);
    mp_set_flag(&w, "keepMaps", settings.keep_maps);
    mp_set_text(&w, "name", settings.name);
    mp_set_integer(&w, "padding", settings.padding);
    mp_set_text(&w, "rotation", settings.rotation);
    mp_set_flag(&w, "sharePlaces", settings.share_places);
    mp_set_integer(&w, "size", settings.size);
    mp_set_flag(&w, "trim", settings.trim);
    return mp_tool(scene, "texture_set", mp_end(&w));
}

typedef struct {
    const char *again; /* Instead of pairs: a low-poly object whose bake should be made again with the same detailed models and settings, such as after its mesh changed. All objects of that bake are renewed. Takes no other settings. */
    mp_flag cut; /* Give rings, frames and curved pieces extra seams in the new UV map when that leaves much less of the images empty (default true). The mesh stays as it is. */
    mp_number distance; /* How far from the low-poly surface to look for detail, in meters before the object's scale. By default it follows each object's size. */
    mp_texts maps; /* What to bake. Default: color, roughness, metal, glow, normal, occlusion. */
    mp_texts match_names; /* Instead of pairs: objects to pair by name, such as Barrel_low with Barrel_high and Barrel_high_bolts. An empty list pairs the whole scene. */
    const char *name; /* Name of the material (default Baked Textures). */
    mp_integer occlusion_samples; /* Rays for each occlusion pixel, 4 to 256 (default 32). */
    mp_flag pack; /* Give all low-poly objects a new shared UV map first. By default true for several objects and false for one. Also takes apart faces that lie on each other in a UV map, which overlappingObjects in the result names. */
    mp_integer padding; /* Pixels kept free around each piece, 1 to 64 (default 8). */
    const char *pairs; /* JSON. Which detailed models belong to which low-poly object. */
    mp_integer size; /* Width of every shared image, and its height unless trim makes it flatter, 64 to 4096 (default 2048). */
    mp_flag trim; /* Make the images flatter, such as 2048 by 256, when their lower part would stay empty. Detail stays the same (default true). Pass false for square images. */
} mp_tool_detail_bake_settings;
/* Draw what detailed models show into one set of images for their low-poly copies: color, roughness, metal, glow, normal, occlusion, curvature and height, for one or many objects at once. Maps that are not baked keep the present look. Low-poly materials that cannot be one, such as the glass and the metal of a lantern, get a set of images each, listed in sets. Curvature and height become project images and never change the material. One undo step. */
static inline mp_tool_reply mp_tool_detail_bake(mp_scene *scene, mp_tool_detail_bake_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "again", settings.again);
    mp_set_flag(&w, "cut", settings.cut);
    mp_set_number(&w, "distance", settings.distance);
    mp_set_texts(&w, "maps", settings.maps);
    mp_set_texts(&w, "matchNames", settings.match_names);
    mp_set_text(&w, "name", settings.name);
    mp_set_integer(&w, "occlusionSamples", settings.occlusion_samples);
    mp_set_flag(&w, "pack", settings.pack);
    mp_set_integer(&w, "padding", settings.padding);
    mp_set_json(&w, "pairs", settings.pairs);
    mp_set_integer(&w, "size", settings.size);
    mp_set_flag(&w, "trim", settings.trim);
    return mp_tool(scene, "detail_bake", mp_end(&w));
}

typedef struct {
    mp_texts objects; /* Required. 1 to 256 mesh objects that share the image. Everything else in the scene still casts shadows on them. */
    mp_flag again; /* Trace light that these objects already have again with the same settings, such as after a model or a lamp changed. All objects of that bake are renewed. Takes no other settings (default false). */
    mp_integer bounces; /* How often light passes on from surface to surface, 0 to 16 (default 3). */
    const char *into; /* Where the light goes (default image). Points take only samples and bounces. One of: image, points. */
    const char *name; /* Name of the image and the UV map (default Light). */
    mp_integer padding; /* Pixels kept free around each piece (default 4). */
    mp_flag remove; /* Take baked light away from the objects instead (default false). */
    mp_integer samples; /* Rays for each image point, 1 to 4096 (default 64). More give less noise and take longer. */
    mp_integer size; /* Width of the image, 64 to 2048 (default 512). Light is soft, so small images are enough. */
    mp_flag smooth; /* Even out noise without crossing edges (default true). */
} mp_tool_light_bake_settings;
/* Trace the light and shadow of the scene once and draw them into one image with a second UV map, so that a low-poly game model looks lit at almost no cost. With into points, the light goes into the points of the meshes instead, which needs neither an image nor a UV map and suits small props with enough points. Lamps, sky, glowing surfaces and light that bounces all count. Colors and their UV map stay as they are, other objects keep their look, and GLB and FBX carry the second UV map, or the light in the vertex colors. Baking again replaces the earlier light. Renders in MacPoly go on using the real lamps. One undo step. */
static inline mp_tool_reply mp_tool_light_bake(mp_scene *scene, mp_tool_light_bake_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_flag(&w, "again", settings.again);
    mp_set_integer(&w, "bounces", settings.bounces);
    mp_set_text(&w, "into", settings.into);
    mp_set_text(&w, "name", settings.name);
    mp_set_integer(&w, "padding", settings.padding);
    mp_set_flag(&w, "remove", settings.remove);
    mp_set_integer(&w, "samples", settings.samples);
    mp_set_integer(&w, "size", settings.size);
    mp_set_flag(&w, "smooth", settings.smooth);
    return mp_tool(scene, "light_bake", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: list, add, update, calibrate, duplicate, remove. */
    const char *depth; /* Stay behind the model or stand in the scene. One of: behind, inScene. */
    mp_number distance; /* Calibrate: real distance between the two points. */
    const char *facing; /* Side of the model the picture faces. One of: front, back, left, right, top, bottom. */
    mp_flag flip_horizontal; /* Mirror left to right. */
    mp_flag flip_vertical; /* Mirror top to bottom. */
    mp_doubles from_; /* Calibrate: first point as [x, y] from the top left of the picture. It stays in place. */
    mp_number height; /* Height. The width follows unless it is given too. */
    mp_flag locked; /* Keep it from being picked or changed. */
    const char *name; /* New name. */
    mp_flag only_straight_on; /* Show it only when the view looks straight at it. */
    mp_number opacity; /* 0 to 1. */
    const char *path; /* PNG, JPEG, HEIC or TIFF file on disk. Required for add. */
    const char *picture; /* Name or UUID. Required for update, calibrate, duplicate and remove. */
    mp_vector position; /* World position of the center. */
    mp_vector rotation_euler; /* XYZ rotation in degrees. Use this or facing. */
    mp_doubles to; /* Calibrate: second point. */
    mp_flag visible; /* Show it in the editor. */
    mp_number width; /* Width. The height follows unless it is given too. */
} mp_tool_scene_reference_picture_settings;
/* List, add, change, scale, duplicate or remove pictures to model against. They show only in the editor viewport and never in renders, exports, print checks or scene bounds. Lengths are in meters. A picture faces local +Z. */
static inline mp_tool_reply mp_tool_scene_reference_picture(mp_scene *scene, mp_tool_scene_reference_picture_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "depth", settings.depth);
    mp_set_number(&w, "distance", settings.distance);
    mp_set_text(&w, "facing", settings.facing);
    mp_set_flag(&w, "flipHorizontal", settings.flip_horizontal);
    mp_set_flag(&w, "flipVertical", settings.flip_vertical);
    mp_set_numbers(&w, "from", settings.from_);
    mp_set_number(&w, "height", settings.height);
    mp_set_flag(&w, "locked", settings.locked);
    mp_set_text(&w, "name", settings.name);
    mp_set_flag(&w, "onlyStraightOn", settings.only_straight_on);
    mp_set_number(&w, "opacity", settings.opacity);
    mp_set_text(&w, "path", settings.path);
    mp_set_text(&w, "picture", settings.picture);
    mp_set_vector(&w, "position", settings.position);
    mp_set_vector(&w, "rotationEuler", settings.rotation_euler);
    mp_set_numbers(&w, "to", settings.to);
    mp_set_flag(&w, "visible", settings.visible);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "scene_reference_picture", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    const char *skeleton; /* Required. Armature name or UUID. */
    mp_flag use_dual_quaternion; /* Keep volume in twists. Default: as the present binding, else false. */
} mp_tool_rig_shape_weights_settings;
/* Bind a mesh to an armature with weights that follow the shape of the mesh, so that one leg does not pull the other. Small loose parts follow what they sit on. Vertices it could not solve are named. */
static inline mp_tool_reply mp_tool_rig_shape_weights(mp_scene *scene, mp_tool_rig_shape_weights_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_flag(&w, "useDualQuaternion", settings.use_dual_quaternion);
    return mp_tool(scene, "rig_shape_weights", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Bound mesh name or UUID. */
    const char *tool; /* Required. Operation One of: smooth, sharpen, limit, clean, mirror, gradient. */
    const char *bone; /* gradient: bone name or UUID. */
    mp_integer bones; /* limit: most bones per vertex, 1 to 4, default 4. */
    mp_vector end; /* gradient: world position without weight. */
    const char *from_; /* mirror: the side to copy from. Default: the left side of the armature. One of: +X, -X. */
    mp_flag radial; /* gradient: around start instead of along the line. */
    mp_integer repeats; /* smooth and sharpen: 1 to 200, default 3. */
    mp_vector start; /* gradient: world position with full weight. */
    mp_number strength; /* smooth and sharpen: 0 to 1, default 0.5. */
    mp_number threshold; /* clean: remove weights below this, default 0.01. */
    mp_integers vertex_i_ds; /* Only these vertices. IDs start at 1. Default all. */
} mp_tool_rig_weight_tool_settings;
/* Edit the weights of a bound mesh in one step. mirror copies one side to the other by bone name and position. Locked bones keep their weights. */
static inline mp_tool_reply mp_tool_rig_weight_tool(mp_scene *scene, mp_tool_rig_weight_tool_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "tool", settings.tool);
    mp_set_text(&w, "bone", settings.bone);
    mp_set_integer(&w, "bones", settings.bones);
    mp_set_vector(&w, "end", settings.end);
    mp_set_text(&w, "from", settings.from_);
    mp_set_flag(&w, "radial", settings.radial);
    mp_set_integer(&w, "repeats", settings.repeats);
    mp_set_vector(&w, "start", settings.start);
    mp_set_number(&w, "strength", settings.strength);
    mp_set_number(&w, "threshold", settings.threshold);
    mp_set_integers(&w, "vertexIDs", settings.vertex_i_ds);
    return mp_tool(scene, "rig_weight_tool", mp_end(&w));
}

typedef struct {
    const char *bone; /* Required. Bone name or UUID. */
    const char *object; /* Required. Bound mesh name or UUID. */
    mp_vectors points; /* Required. Brush centers, 1 to 10000. */
    mp_flag mirrored; /* Paint the other side as well. */
    const char *mode; /* Default add. One of: add, subtract, smooth, set. */
    mp_number radius; /* Meters, default 0.1. */
    mp_number strength; /* 0 to 1, default 0.5. */
} mp_tool_rig_weight_stroke_settings;
/* Paint the weight of one bone along a path of world positions on the resting mesh, as one undo step. */
static inline mp_tool_reply mp_tool_rig_weight_stroke(mp_scene *scene, mp_tool_rig_weight_stroke_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "bone", settings.bone);
    mp_set_text(&w, "object", settings.object);
    mp_set_vectors(&w, "points", settings.points);
    mp_set_flag(&w, "mirrored", settings.mirrored);
    mp_set_text(&w, "mode", settings.mode);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_number(&w, "strength", settings.strength);
    return mp_tool(scene, "rig_weight_stroke", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: rotate, move, scale, reset, mirror, save, blend, inBetween. */
    const char *skeleton; /* Required. Armature name or UUID. */
    mp_number amount; /* blend and inBetween: 0 to 1, default 0.5. */
    mp_vector axis; /* rotate: world axis. */
    mp_texts bones; /* Bone names or UUIDs. reset, mirror, save, blend and inBetween use all bones when omitted. */
    const char *clip; /* Write keys into this clip. */
    mp_number degrees; /* rotate: angle about each bone's own head. */
    mp_vector factor; /* scale: factors along each bone's own axes. */
    mp_integer follow_chain; /* move: turn this many bones above, 1 to 32, when the bone has no IK. */
    mp_integer frame; /* Frame of the keys. Needs clip. */
    mp_flag from_rest; /* rotate, move and scale: measure from the rest pose instead of adding to the present one. Default false. */
    mp_vector offset; /* move: world offset in meters. */
    const char *pose; /* blend: name or UUID of a saved pose. save: a new name. */
} mp_tool_rig_pose_edit_settings;
/* Pose bones without changing their rest place or weights. rotate and scale take several bones. move drags the goal of an IK chain, or turns the bones above with followChain. mirror copies the pose of the bones to the other side. rotate, move and scale add to the pose that is already there, at a frame of a clip as well, unless you pass fromRest. For a whole animation use rig_animate. save keeps the pose in the armature, and blend with amount 1 puts it back. All of these carry IK goals. Give clip and frame to write keys. */
static inline mp_tool_reply mp_tool_rig_pose_edit(mp_scene *scene, mp_tool_rig_pose_edit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_number(&w, "amount", settings.amount);
    mp_set_vector(&w, "axis", settings.axis);
    mp_set_texts(&w, "bones", settings.bones);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_number(&w, "degrees", settings.degrees);
    mp_set_vector(&w, "factor", settings.factor);
    mp_set_integer(&w, "followChain", settings.follow_chain);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_flag(&w, "fromRest", settings.from_rest);
    mp_set_vector(&w, "offset", settings.offset);
    mp_set_text(&w, "pose", settings.pose);
    return mp_tool(scene, "rig_pose_edit", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: set, remove, list. */
    const char *skeleton; /* Required. Armature name or UUID. */
    const char *aim_axis; /* dampedTrack: bone axis, default +Y. One of: -Z, +Z, +X, -X, +Y, -Y. */
    const char *bone; /* Bone name or UUID. */
    mp_integer chain_length; /* splineIK: number of bones, 1 to 128. */
    const char *constraint; /* UUID or name of an existing constraint, to change or remove it. */
    const char *curve; /* splineIK: curve object name or UUID. */
    mp_flag enabled; /* Default true. */
    mp_flag from_rest; /* copyRotation: copy the turn from rest instead of the world direction. Default true. */
    mp_number influence; /* 0 to 1, default 1. */
    mp_flag keep_volume; /* stretchTo: get thinner when longer. Default true. */
    const char *kind; /* Constraint One of: dampedTrack, limitRotation, copyRotation, stretchTo, splineIK. */
    mp_vector max_degrees; /* limitRotation: largest angles from rest. */
    mp_vector min_degrees; /* limitRotation: smallest angles from rest. */
    const char *name; /* Name shown in the app. */
    mp_flag stretch; /* splineIK: fill the whole curve. Default false. */
    const char *target_bone; /* dampedTrack, stretchTo and copyRotation: bone name or UUID. */
    const char *target_object; /* dampedTrack and stretchTo: object name or UUID. */
    mp_vector target_position; /* dampedTrack and stretchTo: world position. */
    mp_number twist_degrees; /* splineIK: twist from start to end. */
} mp_tool_rig_bone_relation_settings;
/* Add, change, remove or list constraints that make bones follow curves, objects or other bones. splineIK lays a chain ending at the bone along a curve object. Names in the app: dampedTrack is Aim At, copyRotation is Match Rotation, splineIK is Follow a Curve. */
static inline mp_tool_reply mp_tool_rig_bone_relation(mp_scene *scene, mp_tool_rig_bone_relation_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_text(&w, "aimAxis", settings.aim_axis);
    mp_set_text(&w, "bone", settings.bone);
    mp_set_integer(&w, "chainLength", settings.chain_length);
    mp_set_text(&w, "constraint", settings.constraint);
    mp_set_text(&w, "curve", settings.curve);
    mp_set_flag(&w, "enabled", settings.enabled);
    mp_set_flag(&w, "fromRest", settings.from_rest);
    mp_set_number(&w, "influence", settings.influence);
    mp_set_flag(&w, "keepVolume", settings.keep_volume);
    mp_set_text(&w, "kind", settings.kind);
    mp_set_vector(&w, "maxDegrees", settings.max_degrees);
    mp_set_vector(&w, "minDegrees", settings.min_degrees);
    mp_set_text(&w, "name", settings.name);
    mp_set_flag(&w, "stretch", settings.stretch);
    mp_set_text(&w, "targetBone", settings.target_bone);
    mp_set_text(&w, "targetObject", settings.target_object);
    mp_set_vector(&w, "targetPosition", settings.target_position);
    mp_set_number(&w, "twistDegrees", settings.twist_degrees);
    return mp_tool(scene, "rig_bone_relation", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    const char *markers; /* JSON. */
    const char *name; /* Armature name. */
    mp_flag preview; /* Return the markers without changing the document. */
} mp_tool_rig_add_human_settings;
/* Create bones, IK and weights inside a mesh of a standing person who faces +Z, in one undo step. Markers are guessed from the mesh when omitted. With preview, only the markers are returned. */
static inline mp_tool_reply mp_tool_rig_add_human(mp_scene *scene, mp_tool_rig_add_human_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_json(&w, "markers", settings.markers);
    mp_set_text(&w, "name", settings.name);
    mp_set_flag(&w, "preview", settings.preview);
    return mp_tool(scene, "rig_add_human", mp_end(&w));
}

typedef struct {
    mp_texts bones; /* Bone names or UUIDs. The path follows the tail. */
    const char *clip; /* Clip name or UUID. Default the active clip. */
    mp_integer end_frame; /* Default the clip end. */
    mp_texts objects; /* Object names or UUIDs. */
    const char *skeleton; /* Armature of the bones. */
    mp_integer start_frame; /* Default the clip start. */
} mp_tool_motion_trails_settings;
/* Report the path of objects and bones through a clip with key positions. Nothing is added to the document. */
static inline mp_tool_reply mp_tool_motion_trails(mp_scene *scene, mp_tool_motion_trails_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "bones", settings.bones);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_integer(&w, "endFrame", settings.end_frame);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_integer(&w, "startFrame", settings.start_frame);
    return mp_tool(scene, "motion_trails", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Bound mesh name or UUID. */
    mp_integer after; /* Go on behind this vertex ID, for long lists. */
    const char *bone; /* Only points that this bone moves. Name or UUID. */
    mp_integer limit; /* 1 to 5000 points, default 500. */
    mp_integers vertex_i_ds; /* Only these. Default all. */
} mp_tool_rig_get_weights_settings;
/* Read which bones move each point of a mesh, and how much. Vertex IDs start at 1, as in the other mesh tools. */
static inline mp_tool_reply mp_tool_rig_get_weights(mp_scene *scene, mp_tool_rig_get_weights_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "after", settings.after);
    mp_set_text(&w, "bone", settings.bone);
    mp_set_integer(&w, "limit", settings.limit);
    mp_set_integers(&w, "vertexIDs", settings.vertex_i_ds);
    return mp_tool(scene, "rig_get_weights", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh name or UUID. */
    const char *weights; /* Required. JSON. Groups of points. A later group wins. */
    const char *skeleton; /* Armature name or UUID. Default: the one the mesh follows. */
} mp_tool_rig_set_weights_settings;
/* Set exact bone weights on points of a mesh, in one undo step. Other points keep theirs. To bind a mesh by hand, name the skeleton and cover all points. */
static inline mp_tool_reply mp_tool_rig_set_weights(mp_scene *scene, mp_tool_rig_set_weights_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_json(&w, "weights", settings.weights);
    mp_set_text(&w, "skeleton", settings.skeleton);
    return mp_tool(scene, "rig_set_weights", mp_end(&w));
}

typedef struct {
    const char *name; /* Required. Name of the character. The armature is called '<name> Rig' and the clips '<name> Walk' and so on. */
    const char *arm_marks; /* JSON. */
    mp_flag bare_legs; /* Shape exposed knees and calves between shorts and ankle shoes. Requires medium or higher detail. Default false. */
    mp_flag blinks; /* Blinks by itself, about every four seconds in clips of two seconds or more. Needs expressions. Change it later with face_slider_edit. Default true. */
    const char *build; /* Proportions to begin with. Default hero. One of: hero, tall, small, stocky, realistic. */
    const char *colors; /* JSON. */
    const char *detail; /* lowPoly has about 820 triangles, a simple face and a simple hand. medium, high and highest have a face, folds in the clothes and separate fingers, with about 17,000, 65,000 and 250,000 triangles. All take the same moves. Default lowPoly. One of: lowPoly, medium, high, highest. */
    mp_flag expressions; /* Gives the face shape keys with the names of ARKit: eyeBlinkLeft, eyeBlinkRight, jawOpen, mouthSmileLeft, mouthSmileRight, browInnerUp, browOuterUpLeft, browOuterUpRight, browDownLeft, browDownRight. Left and right are the character's own. Move them with face_slider_edit or shape_key_edit; GLB, FBX and USD keep them. Default true. */
    const char *face_preset; /* Start with an editable anime face. Use resolute for focused eyes, defiant for narrow eyes and red lips, or atelier for shaded cheeks and a more angular gaze. Requires medium detail or above. Omit faceStyle or choose anime. One of: classic, fighter, gentle, resolute, defiant, atelier. */
    const char *face_style; /* natural, or anime: a drawn face with large eyes and lashes on a grown-up body, which character_face can shape. anime needs medium detail or more. Default natural. One of: natural, anime. */
    mp_integer fps; /* Frames per second of the clips. Default 30. */
    const char *hair; /* Hair that an anime figure starts with. Change it later with character_hair. Default layered; none leaves it out. One of: twinBraids, flowing, layered, highPonytail, ribbonBraids, none. */
    const char *hands; /* JSON. */
    mp_number head; /* Head as a share of the height, 0.10 to 0.42. Bigger looks younger and cuter. Default from the build. */
    mp_number height; /* Meters from the soles to the crown, 0.1 to 20. Defaults to 1.72 with a picture, otherwise from the build, such as 1.5 for hero. */
    mp_number legs; /* Floor to hip joint as a share of the height, 0.25 to 0.60. Default from the build. */
    mp_flag mallet; /* Make an editable mallet and two fitted motions, shoulderCarry and carryWalk. Requires individual fingers. Default false. */
    mp_flag match_pose; /* With picture, also key the estimated arms, head tilt and stance in a separate editable Picture Pose clip. Needs both elbows and wrists visible. Default false. Does not infer props or grips. */
    mp_texts moves; /* Ready moves, one clip for each. Default idle, walk, run, jump and attack. Try wave, nod, shakeHead, point, cheer, sitDown, talk or dance for unarmed gestures. Flips fall at real gravity. shoulderCarry and carryWalk hold a long tool over the right shoulder. Attach the tool to Hand.R with object_attach_to_bone and place hand. Weapon moves close the hands: swordReady and swordSlash hold a one-handed weapon on the right, twoHandReady and twoHandChop hold one handle in both hands, bowReady and bowShot hold a bow on the left and draw it to the chin with the right hand, staffReady and staffStrike hold a staff with the hands apart. rifleReady, rifleAim, rifleFire, rifleReload and rifleRun hold a rifle in both hands, and pistolReady, pistolAim, pistolFire, pistolReload and pistolRun a pistol. The left hand takes out the magazine, brings a full one from the belt and loads. */
    const char *picture; /* Existing reference picture name or UUID. One front-facing person, head to boots. Creates a fitted starter rig with a preset wardrobe. Defaults to medium detail and anime. Explicit proportions and colors override the estimates. */
    const char *picture_hands; /* JSON. */
    const char *skirt; /* Add a skirt with editable swing in every move. storybook includes a buttoned blouse, puff sleeves, gloves, a bodice, belt, overskirt and laced boots. For storybook, top tints the train, bottom the dress and shoes the leather. Requires full hands. One of: layeredSkirt, cardSkirt, storybook. */
    mp_number speed; /* Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs. */
    const char *style; /* How the moves feel. Default natural. One of: natural, bouncy, heavy. */
    mp_vector translation; /* Where the soles stand, in meters. Omit to find open floor space near the origin. Pass [0, 0, 0] to force the origin. */
    mp_number turn_degrees; /* Turn to the left, seen from above. Default 0, facing +Z. */
    mp_number width; /* 0.6 is thin, 1 ordinary, 1.8 very broad. Default from the build. */
} mp_tool_character_add_settings;
/* Add a game character that is ready to move, low-poly or with a face, clothes and separate fingers: bones, weights, colors and clips for idle, walk, run, jump and attack, in one undo step. The moves are worked out for the legs and shoes of this body, so feet stay flat and do not slide. The reply gives the speed in meters per second at which the game has to move the character in each clip. For a standing illustration, add it with scene_reference_picture and pass its pictureID as picture to estimate proportions and colors on this Mac. It faces +Z and stands on the floor. Give it hair with character_hair and clothes with character_dress. Add props as objects of their own, and give them bones with rig_bind_automatic_weights. */
static inline mp_tool_reply mp_tool_character_add(mp_scene *scene, mp_tool_character_add_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "name", settings.name);
    mp_set_json(&w, "armMarks", settings.arm_marks);
    mp_set_flag(&w, "bareLegs", settings.bare_legs);
    mp_set_flag(&w, "blinks", settings.blinks);
    mp_set_text(&w, "build", settings.build);
    mp_set_json(&w, "colors", settings.colors);
    mp_set_text(&w, "detail", settings.detail);
    mp_set_flag(&w, "expressions", settings.expressions);
    mp_set_text(&w, "facePreset", settings.face_preset);
    mp_set_text(&w, "faceStyle", settings.face_style);
    mp_set_integer(&w, "fps", settings.fps);
    mp_set_text(&w, "hair", settings.hair);
    mp_set_json(&w, "hands", settings.hands);
    mp_set_number(&w, "head", settings.head);
    mp_set_number(&w, "height", settings.height);
    mp_set_number(&w, "legs", settings.legs);
    mp_set_flag(&w, "mallet", settings.mallet);
    mp_set_flag(&w, "matchPose", settings.match_pose);
    mp_set_texts(&w, "moves", settings.moves);
    mp_set_text(&w, "picture", settings.picture);
    mp_set_json(&w, "pictureHands", settings.picture_hands);
    mp_set_text(&w, "skirt", settings.skirt);
    mp_set_number(&w, "speed", settings.speed);
    mp_set_text(&w, "style", settings.style);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "turnDegrees", settings.turn_degrees);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "character_add", mp_end(&w));
}

typedef struct {
    const char *skeleton; /* Required. Name or UUID of the armature, or of the mesh that follows it. */
    const char *carry_object; /* Optional loose mesh name or UUID. shoulderCarry and carryWalk pick it up in the right hand. Model the handle along its longest local axis with the origin at the grip. Full hands close on the mesh. Other clips leave it alone. */
    mp_integer fps; /* Frames per second of the clips. Default 30. */
    mp_texts moves; /* Ready moves, one clip for each. Default idle, walk, run, jump and attack. Try wave, nod, shakeHead, point, cheer, sitDown, talk or dance for unarmed gestures. Flips fall at real gravity. shoulderCarry and carryWalk hold a long tool over the right shoulder. Attach the tool to Hand.R with object_attach_to_bone and place hand. Weapon moves close the hands: swordReady and swordSlash hold a one-handed weapon on the right, twoHandReady and twoHandChop hold one handle in both hands, bowReady and bowShot hold a bow on the left and draw it to the chin with the right hand, staffReady and staffStrike hold a staff with the hands apart. rifleReady, rifleAim, rifleFire, rifleReload and rifleRun hold a rifle in both hands, and pistolReady, pistolAim, pistolFire, pistolReload and pistolRun a pistol. The left hand takes out the magazine, brings a full one from the belt and loads. */
    const char *name; /* First word of the clip names. Default the name of the character. */
    mp_flag replace; /* Make clips anew that already have these names. Default false. */
    mp_number speed; /* Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs. */
    const char *style; /* How the moves feel. Default natural. One of: natural, bouncy, heavy. */
} mp_tool_character_moves_settings;
/* Give any armature of a person ready moves in one undo step: idle, walk, run, jump, attack, friendly gestures such as wave, nod, point, cheer, sit down, talk and dance, flips, or stances and blows with a weapon, as clips named '<character> Walk' and so on. Works on armatures from character_add and rig_add_human, and on imported ones with common bone names, tall or short. Each move is worked out for this body, so feet stay flat and do not slide. For weapon moves the reply says where in the right hand a handle goes, and for sitDown how high the seat has to be. For a move of your own, use rig_animate. */
static inline mp_tool_reply mp_tool_character_moves(mp_scene *scene, mp_tool_character_moves_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_text(&w, "carryObject", settings.carry_object);
    mp_set_integer(&w, "fps", settings.fps);
    mp_set_texts(&w, "moves", settings.moves);
    mp_set_text(&w, "name", settings.name);
    mp_set_flag(&w, "replace", settings.replace);
    mp_set_number(&w, "speed", settings.speed);
    mp_set_text(&w, "style", settings.style);
    return mp_tool(scene, "character_moves", mp_end(&w));
}

typedef struct {
    const char *gun; /* Required. Which gun. The other kind is hidden if the hand holds it already. One of: rifle, pistol. */
    const char *skeleton; /* Required. Name or UUID of the armature, or of the mesh that follows it. */
    mp_integer fps; /* Frames per second of the clips. Default 30. */
    mp_texts moves; /* Default all five moves of this gun. */
    mp_flag replace; /* Make clips anew that already have these names. Default false. */
    mp_number speed; /* Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs. */
    const char *style; /* How the moves feel. Default natural. One of: natural, bouncy, heavy. */
} mp_tool_character_gun_settings;
/* Give a character a rifle or a pistol in one undo step: a simple gun that fits its hands and arms, held by the right hand, with clips for ready, aim, fire, reload and run. The slide or bolt moves when it fires, and the magazine leaves the gun and comes back when it reloads. Both hands stay on the gun. Call it again to change the moves of a gun that is there. For your own gun model, use character_moves, whose reply gives the grip and the size. */
static inline mp_tool_reply mp_tool_character_gun(mp_scene *scene, mp_tool_character_gun_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "gun", settings.gun);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_integer(&w, "fps", settings.fps);
    mp_set_texts(&w, "moves", settings.moves);
    mp_set_flag(&w, "replace", settings.replace);
    mp_set_number(&w, "speed", settings.speed);
    mp_set_text(&w, "style", settings.style);
    return mp_tool(scene, "character_gun", mp_end(&w));
}

typedef struct {
    mp_texts clips; /* Default all clips that move the armature. */
    const char *skeleton; /* Name or UUID of the armature, or of the mesh that follows it. Leave out to check every armature. */
    mp_number speed; /* Meters per second at which your game moves the character in these clips. By default the speed that suits the feet best is found and given. */
} mp_tool_motion_check_settings;
/* Check whether clips of an armature look right in a game, without changing anything: how fast the game has to move the character, whether feet slide or sink into the floor, whether loops start again without a jump, whether a flight falls the way gravity makes it fall, and whether the mesh comes apart at a joint. Each finding names the frame, the size and what helps. */
static inline mp_tool_reply mp_tool_motion_check(mp_scene *scene, mp_tool_motion_check_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "clips", settings.clips);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_number(&w, "speed", settings.speed);
    return mp_tool(scene, "motion_check", mp_end(&w));
}

typedef struct {
    const char *changes; /* JSON. Native recipe settings. Objects merge, arrays replace, null clears optional fields. Configure breastDynamics, lowerBodyDynamics and upperBodyDynamics separately. */
    const char *face_preset; /* Replace the face style and sliders before merging changes.face.settings. Omit to keep the current face. One of: natural, classic, fighter, gentle, resolute, defiant, atelier. */
    const char *mask_samples; /* JSON. Read the retained motion fraction on chest (default), glutes, thighs, abdomen, waist or upperArms after edits. Use rig_get_weights for actual skin weights. */
    const char *preset; /* Starting design. One of: Mira, Theo, Aya, Kai. */
    const char *recipe; /* JSON. Complete editable draft returned by character_studio_recipe or character_studio_open. */
} mp_tool_character_studio_recipe_settings;
/* Create or inspect a Studio draft. Start with a preset (default Mira) or complete recipe. Merge native fields, for example {"height":1.8,"motion":"wave"}. Set changes.strandHair to an object for windblown strands or null to restore the prior cut. Returns the full validated recipe without changing the scene. */
static inline mp_tool_reply mp_tool_character_studio_recipe(mp_scene *scene, mp_tool_character_studio_recipe_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_json(&w, "changes", settings.changes);
    mp_set_text(&w, "facePreset", settings.face_preset);
    mp_set_json(&w, "maskSamples", settings.mask_samples);
    mp_set_text(&w, "preset", settings.preset);
    mp_set_json(&w, "recipe", settings.recipe);
    return mp_tool(scene, "character_studio_recipe", mp_end(&w));
}

typedef struct {
    const char *input_path; /* Required. Existing .mpcharacter file. */
} mp_tool_character_studio_open_settings;
/* Read and validate a .mpcharacter recipe. The current scene and Studio window are unchanged. */
static inline mp_tool_reply mp_tool_character_studio_open(mp_scene *scene, mp_tool_character_studio_open_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "inputPath", settings.input_path);
    return mp_tool(scene, "character_studio_open", mp_end(&w));
}

typedef struct {
    const char *output_path; /* Required. New .mpcharacter file. */
    const char *recipe; /* Required. JSON. Complete editable draft returned by character_studio_recipe or character_studio_open. */
} mp_tool_character_studio_save_settings;
/* Save a validated Studio recipe to a new .mpcharacter file. Existing files are preserved. */
static inline mp_tool_reply mp_tool_character_studio_save(mp_scene *scene, mp_tool_character_studio_save_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_json(&w, "recipe", settings.recipe);
    return mp_tool(scene, "character_studio_save", mp_end(&w));
}

typedef struct {
    const char *recipe; /* Required. JSON. Complete editable draft returned by character_studio_recipe or character_studio_open. */
    const char *track; /* Required. Face, eye, hand or joint region. One of: face, eye, hand, leftArm, rightArm, spine, leftWrist, rightWrist, head, leftLeg, rightLeg, leftFoot, rightFoot. */
    const char *action; /* Default list. Replace moves a key when given fromFrame. One of: list, add, replace, delete, clear. */
    const char *cue; /* JSON. Patch to a sampled or existing pose. Face uses smileL/R, lidL/R, browL/R, jaw. Eye takes gaze [x,y] and squint. Hand takes gesture, fingers and optional only. An explicit gesture resets the fingers before applying overrides. Use source to follow the original motion. Pose takes degrees and centimeters dictionaries. */
    mp_integer frame; /* Destination or sampled frame. Required for add, replace and delete. */
    mp_integer from_frame; /* Original frame to move from, only with replace. */
    const char *side; /* Wearer's side, required only for eye and hand. One of: left, right. */
} mp_tool_character_studio_keys_settings;
/* Inspect, add, edit, move or remove native motion keys in a Studio recipe. Returns a new draft, current keys and limits. Times are playable frames of the selected motion. */
static inline mp_tool_reply mp_tool_character_studio_keys(mp_scene *scene, mp_tool_character_studio_keys_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_json(&w, "recipe", settings.recipe);
    mp_set_text(&w, "track", settings.track);
    mp_set_text(&w, "action", settings.action);
    mp_set_json(&w, "cue", settings.cue);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_integer(&w, "fromFrame", settings.from_frame);
    mp_set_text(&w, "side", settings.side);
    return mp_tool(scene, "character_studio_keys", mp_end(&w));
}

typedef struct {
    const char *recipe; /* Required. JSON. Complete editable draft returned by character_studio_recipe or character_studio_open. */
    mp_texts locked; /* Protected controls, skipped on reset. */
    mp_texts reset; /* Reset these unlocked controls to neutral. */
    const char *values; /* JSON. */
} mp_tool_character_studio_shape_settings;
/* Read or adjust the Studio diagram's ten body controls. Returns settings and limits. Locks are separate from the draft and apply to this request. */
static inline mp_tool_reply mp_tool_character_studio_shape(mp_scene *scene, mp_tool_character_studio_shape_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_json(&w, "recipe", settings.recipe);
    mp_set_texts(&w, "locked", settings.locked);
    mp_set_texts(&w, "reset", settings.reset);
    mp_set_json(&w, "values", settings.values);
    return mp_tool(scene, "character_studio_shape", mp_end(&w));
}

typedef struct {
    const char *recipe; /* Required. JSON. Complete editable draft returned by character_studio_recipe or character_studio_open. */
    mp_vector bend; /* Set bend offset on guides having at least three points, each component -0.5 to 0.5. */
    mp_flag clear_comb; /* Remove selected strokes without moving handles. */
    mp_integers guides; /* One or more distinct guide indices for handle, comb or lock edits. */
    const char *layer; /* Omit for the layer list. Use an exact layer name to inspect or edit. */
    mp_number length_delta; /* Add to the current comb length. Native length is limited to 0.65 through 1.45. */
    mp_flag locked; /* Set protection for these guides on both sides in a separate call. Unlock before editing or resetting. Locks require recipe version 6. */
    mp_flag mirror; /* Reflect the new comb stroke or reset on the opposite side. */
    const char *numbers; /* JSON. Layer control names to numbers. Null restores one control. */
    mp_flag reset; /* Restore all settings and handles of this layer. */
    const char *side; /* Wearer's side. Default linked. Select one side to comb a mirrored lock. One of: left, right, linked. */
    mp_vector sweep; /* Add this comb stroke across the selected guides, each component -1 to 1. */
    mp_vector tip; /* Set tip offset in head heights, each component -0.5 to 0.5. */
} mp_tool_character_studio_groom_settings;
/* List the draft's fitted hair layers, then inspect one layer or edit its controls and guides. Returns an updated recipe and the actual fitted guide lines. For layered hair only. Clear strandHair before editing the underlying guides. */
static inline mp_tool_reply mp_tool_character_studio_groom(mp_scene *scene, mp_tool_character_studio_groom_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_json(&w, "recipe", settings.recipe);
    mp_set_vector(&w, "bend", settings.bend);
    mp_set_flag(&w, "clearComb", settings.clear_comb);
    mp_set_integers(&w, "guides", settings.guides);
    mp_set_text(&w, "layer", settings.layer);
    mp_set_number(&w, "lengthDelta", settings.length_delta);
    mp_set_flag(&w, "locked", settings.locked);
    mp_set_flag(&w, "mirror", settings.mirror);
    mp_set_json(&w, "numbers", settings.numbers);
    mp_set_flag(&w, "reset", settings.reset);
    mp_set_text(&w, "side", settings.side);
    mp_set_vector(&w, "sweep", settings.sweep);
    mp_set_vector(&w, "tip", settings.tip);
    return mp_tool(scene, "character_studio_groom", mp_end(&w));
}

typedef struct {
    const char *recipe; /* Required. JSON. Complete editable draft returned by character_studio_recipe or character_studio_open. */
    const char *action; /* Default pose. Measure one frame, check clearance or review a native correction. One of: pose, measure, ease, motion, refine, wear, arm, hem, reset, strength. */
    mp_flag all_frames; /* For measure and wear, check all frames instead of training frames. */
    mp_number amount; /* For strength, scale an existing fit from 0 to 1. */
    mp_number bend; /* Wrist bend adjustment in degrees. */
    mp_number budget_mm; /* Pose adjustment budget, 1 to 10 mm. Default 6. */
    const char *coverage; /* Compare the chosen piece across playable frames. Default frame. One of: frame, keys, sample, all. */
    mp_integer frame; /* Playable frame for pose or hem, default zero. */
    const char *garment; /* For pose, request a local adjustment of one piece. Required for reset and strength. One of: shirt, jacket, boots, gloves. */
    mp_integer hem_room_mm; /* For hem, compare against this much opening in mm, 0 through 6. */
    mp_number lift; /* Arm lift adjustment in degrees. */
    mp_number limit_mm; /* Motion or wear offset limit, 2 to 16 mm. Default 14. */
    const char *region; /* Target one contact region of the chosen garment. One of: Left sleeve, Right sleeve, Torso, Hip / hem. */
    const char *side; /* For arm, wearer’s side. One of: left, right. */
} mp_tool_character_studio_fit_settings;
/* Inspect fitted clothing and compare native corrections on a draft. A proposed recipe is separate. Review the measurements and preview before keeping it. Nothing in the project changes. */
static inline mp_tool_reply mp_tool_character_studio_fit(mp_scene *scene, mp_tool_character_studio_fit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_json(&w, "recipe", settings.recipe);
    mp_set_text(&w, "action", settings.action);
    mp_set_flag(&w, "allFrames", settings.all_frames);
    mp_set_number(&w, "amount", settings.amount);
    mp_set_number(&w, "bend", settings.bend);
    mp_set_number(&w, "budgetMM", settings.budget_mm);
    mp_set_text(&w, "coverage", settings.coverage);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_text(&w, "garment", settings.garment);
    mp_set_integer(&w, "hemRoomMM", settings.hem_room_mm);
    mp_set_number(&w, "lift", settings.lift);
    mp_set_number(&w, "limitMM", settings.limit_mm);
    mp_set_text(&w, "region", settings.region);
    mp_set_text(&w, "side", settings.side);
    return mp_tool(scene, "character_studio_fit", mp_end(&w));
}

typedef struct {
    const char *recipe; /* Required. JSON. Complete editable draft returned by character_studio_recipe or character_studio_open. */
    mp_number azimuth; /* Degrees around the wearer. Default 0. Use -90 for editProfile, 0 for editFigure or 0 and ±35 for editPortrait. */
    mp_flag capture; /* Include the inline PNG. False reports only measurements and timing. */
    mp_flag clay; /* In editPortrait or editProfile, inspect the form in neutral clay without changing the materials. */
    mp_integer frame; /* Playable frame starting at zero. Omit for the standing pose. */
    mp_flag hide_hair; /* In editPortrait or editProfile, omit hair from the image and depth test. The recipe is unchanged. */
    mp_flag portrait_materials; /* Override portrait materials for this preview only. Omit to follow the recipe. False temporarily shows the plain materials. */
    mp_integer size; /* Square image side from 64 to 1024 pixels. Default 384. */
    const char *view; /* Camera crop. Default body. Editor views ignore standing posture and lock the camera. Omit frame for those views. One of: body, portrait, leftHand, rightHand, editFigure, editPortrait, editProfile. */
    mp_number zoom; /* Crop magnification from 0.5 to 3. Default 1.45 for editPortrait and editProfile, otherwise 1. Hands use fixed magnification. */
} mp_tool_character_studio_preview_settings;
/* Measure a draft and preview its standing pose or exact motion frame. Returns a square PNG and numeric controls without changing the scene. */
static inline mp_tool_reply mp_tool_character_studio_preview(mp_scene *scene, mp_tool_character_studio_preview_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_json(&w, "recipe", settings.recipe);
    mp_set_number(&w, "azimuth", settings.azimuth);
    mp_set_flag(&w, "capture", settings.capture);
    mp_set_flag(&w, "clay", settings.clay);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_flag(&w, "hideHair", settings.hide_hair);
    mp_set_flag(&w, "portraitMaterials", settings.portrait_materials);
    mp_set_integer(&w, "size", settings.size);
    mp_set_text(&w, "view", settings.view);
    mp_set_number(&w, "zoom", settings.zoom);
    return mp_tool(scene, "character_studio_preview", mp_end(&w));
}

typedef struct {
    const char *accept_review; /* Only after approval, return the exact review ID for this character and delivery report. */
    const char *character; /* Body or armature name or UUID from character_studio_inspect. */
    const char *output_path; /* New .glb file. Omit for in-memory verification and loss review. */
    const char *recipe; /* JSON. Complete editable draft returned by character_studio_recipe or character_studio_open. */
} mp_tool_character_studio_export_settings;
/* Build and verify a rigged GLB for exactly one draft or scene character. Review the returned report with the person before calling again with approval and a new .glb destination. */
static inline mp_tool_reply mp_tool_character_studio_export(mp_scene *scene, mp_tool_character_studio_export_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "acceptReview", settings.accept_review);
    mp_set_text(&w, "character", settings.character);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_json(&w, "recipe", settings.recipe);
    return mp_tool(scene, "character_studio_export", mp_end(&w));
}

typedef struct {
    const char *character; /* Body or armature name or UUID. Inspection, paired photo fitting and skin relighting also accept a Head II mesh name or portraitID from character_studio_inspect. */
} mp_tool_character_studio_inspect_settings;
/* List human characters and Head II portraits. Give a characterID for body and joint measurements in meters, rig, face, clothing and clips. Give a portraitID for shape keys and photo fit. Supported portraits and their bodies report state.relightSkin. Changes nothing. */
static inline mp_tool_reply mp_tool_character_studio_inspect(mp_scene *scene, mp_tool_character_studio_inspect_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "character", settings.character);
    return mp_tool(scene, "character_studio_inspect", mp_end(&w));
}

typedef struct {
    const char *name; /* Required. Name of the animal. The armature is called '<name> Rig' and the clips '<name> Walk' and so on. */
    const char *animal; /* The animal to begin with. Default dog. One of: dog, horse, deer. */
    mp_flag antlers; /* Antlers on the head. */
    mp_number cannon; /* How high the wrists and heels are, as a share of the leg, 0.3 to 0.65. Higher looks more like a runner. Default from the animal. */
    const char *colors; /* JSON. */
    mp_number ears; /* Length of the ears, 0.03 to 0.45. As a share of the shoulder height. Default from the animal. */
    mp_integer fps; /* Frames per second of the clips. Default 30. */
    mp_number head; /* Length of the head, 0.18 to 0.6. As a share of the shoulder height. Default from the animal. */
    mp_number head_angle; /* How far the nose points down, -20 to 75. In degrees. Default from the animal. */
    mp_number height; /* Meters from the floor to the top of the shoulders, 0.12 to 20. Default 0.6 for a dog, 1.6 for a horse and 1.05 for a deer. */
    mp_flag hooves; /* Hooves in place of paws. It also changes how the animal walks and gallops. */
    mp_number legs; /* Floor to elbow, 0.32 to 0.68. As a share of the shoulder height. Default from the animal. */
    mp_number length; /* Hip joint to shoulder joint, 0.5 to 1.4. As a share of the shoulder height. Default from the animal. */
    mp_flag mane; /* A mane and a long tail of hair. */
    mp_texts moves; /* One clip for each. Default all of them. idle, walk, trot and run loop. run is a gallop. turnLeft and turnRight are a quarter turn on the spot. */
    mp_number neck; /* Length of the neck, 0.12 to 0.9. As a share of the shoulder height. Default from the animal. */
    mp_number neck_angle; /* How steeply the neck stands, 0 to 80. In degrees. Default from the animal. */
    mp_number snout; /* The part of the head in front of the eyes, 0.25 to 0.7. Default from the animal. */
    mp_number speed; /* Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs. */
    mp_number tail; /* Length of the tail, 0.05 to 1. As a share of the shoulder height. Default from the animal. */
    mp_number tail_angle; /* How far the tail points down, -80 to 85. In degrees. Default from the animal. */
    mp_number tail_width; /* 0.3 is thin, 1 ordinary, 3 very bushy. Default from the animal. */
    mp_vector translation; /* Where it stands, in meters. Omit to find open floor space near the origin. Pass [0, 0, 0] to force the origin. */
    mp_number turn_degrees; /* Turn to the left, seen from above. Default 0, facing +Z. */
    mp_number width; /* 0.6 is thin, 1 ordinary, 1.8 very broad. Default from the animal. */
} mp_tool_animal_add_settings;
/* Add a four-legged game animal that is ready to move: a low-poly body of about 860 triangles with bones, weights, colors and clips for standing, walking, trotting, galloping and turning, in one undo step. Dog, horse and deer are the same body with other numbers. Start from the closest one and set a few more to get a fox, a wolf, a cow, a donkey or a pig. Feet stay where they step. The reply gives the speed in meters per second at which the game has to move the animal in each clip. It faces +Z and stands on the floor. */
static inline mp_tool_reply mp_tool_animal_add(mp_scene *scene, mp_tool_animal_add_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "animal", settings.animal);
    mp_set_flag(&w, "antlers", settings.antlers);
    mp_set_number(&w, "cannon", settings.cannon);
    mp_set_json(&w, "colors", settings.colors);
    mp_set_number(&w, "ears", settings.ears);
    mp_set_integer(&w, "fps", settings.fps);
    mp_set_number(&w, "head", settings.head);
    mp_set_number(&w, "headAngle", settings.head_angle);
    mp_set_number(&w, "height", settings.height);
    mp_set_flag(&w, "hooves", settings.hooves);
    mp_set_number(&w, "legs", settings.legs);
    mp_set_number(&w, "length", settings.length);
    mp_set_flag(&w, "mane", settings.mane);
    mp_set_texts(&w, "moves", settings.moves);
    mp_set_number(&w, "neck", settings.neck);
    mp_set_number(&w, "neckAngle", settings.neck_angle);
    mp_set_number(&w, "snout", settings.snout);
    mp_set_number(&w, "speed", settings.speed);
    mp_set_number(&w, "tail", settings.tail);
    mp_set_number(&w, "tailAngle", settings.tail_angle);
    mp_set_number(&w, "tailWidth", settings.tail_width);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "turnDegrees", settings.turn_degrees);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "animal_add", mp_end(&w));
}

typedef struct {
    const char *skeleton; /* Required. Name or UUID of the animal or its armature. */
    const char *animal; /* Start again from the usual shape, size and colors of this animal. One of: dog, horse, deer. */
    mp_flag antlers; /* Antlers on the head. */
    mp_number cannon; /* How high the wrists and heels are, as a share of the leg, 0.3 to 0.65. Higher looks more like a runner. Default from the animal. */
    const char *colors; /* JSON. */
    mp_number ears; /* Length of the ears, 0.03 to 0.45. As a share of the shoulder height. Default from the animal. */
    mp_number head; /* Length of the head, 0.18 to 0.6. As a share of the shoulder height. Default from the animal. */
    mp_number head_angle; /* How far the nose points down, -20 to 75. In degrees. Default from the animal. */
    mp_number height; /* Meters from the floor to the top of the shoulders, 0.12 to 20. Default 0.6 for a dog, 1.6 for a horse and 1.05 for a deer. */
    mp_flag hooves; /* Hooves in place of paws. It also changes how the animal walks and gallops. */
    mp_number legs; /* Floor to elbow, 0.32 to 0.68. As a share of the shoulder height. Default from the animal. */
    mp_number length; /* Hip joint to shoulder joint, 0.5 to 1.4. As a share of the shoulder height. Default from the animal. */
    mp_flag mane; /* A mane and a long tail of hair. */
    mp_number neck; /* Length of the neck, 0.12 to 0.9. As a share of the shoulder height. Default from the animal. */
    mp_number neck_angle; /* How steeply the neck stands, 0 to 80. In degrees. Default from the animal. */
    mp_number snout; /* The part of the head in front of the eyes, 0.25 to 0.7. Default from the animal. */
    mp_number tail; /* Length of the tail, 0.05 to 1. As a share of the shoulder height. Default from the animal. */
    mp_number tail_angle; /* How far the tail points down, -80 to 85. In degrees. Default from the animal. */
    mp_number tail_width; /* 0.3 is thin, 1 ordinary, 3 very bushy. Default from the animal. */
    mp_number width; /* 0.6 is thin, 1 ordinary, 1.8 very broad. Default from the animal. */
} mp_tool_animal_shape_settings;
/* Change the shape, size or colors of an animal from animal_add in one undo step. What you leave out stays as it is. Naming an animal starts again from its usual numbers. The animal keeps its place, bones, materials and clips, and its moves are made again for the new legs, so read the new speeds in the reply. Edits by hand on its mesh are lost. */
static inline mp_tool_reply mp_tool_animal_shape(mp_scene *scene, mp_tool_animal_shape_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_text(&w, "animal", settings.animal);
    mp_set_flag(&w, "antlers", settings.antlers);
    mp_set_number(&w, "cannon", settings.cannon);
    mp_set_json(&w, "colors", settings.colors);
    mp_set_number(&w, "ears", settings.ears);
    mp_set_number(&w, "head", settings.head);
    mp_set_number(&w, "headAngle", settings.head_angle);
    mp_set_number(&w, "height", settings.height);
    mp_set_flag(&w, "hooves", settings.hooves);
    mp_set_number(&w, "legs", settings.legs);
    mp_set_number(&w, "length", settings.length);
    mp_set_flag(&w, "mane", settings.mane);
    mp_set_number(&w, "neck", settings.neck);
    mp_set_number(&w, "neckAngle", settings.neck_angle);
    mp_set_number(&w, "snout", settings.snout);
    mp_set_number(&w, "tail", settings.tail);
    mp_set_number(&w, "tailAngle", settings.tail_angle);
    mp_set_number(&w, "tailWidth", settings.tail_width);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "animal_shape", mp_end(&w));
}

typedef struct {
    const char *skeleton; /* Required. Name or UUID of the animal or its armature. */
    mp_integer fps; /* Frames per second of the clips. Default 30. */
    mp_texts moves; /* One clip for each. Default all of them. idle, walk, trot and run loop. run is a gallop. turnLeft and turnRight are a quarter turn on the spot. */
    const char *name; /* First word of the clip names. Default the name of the animal. */
    mp_flag replace; /* Make clips anew that already have these names. Default false. */
    mp_number speed; /* Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs. */
} mp_tool_animal_moves_settings;
/* Make the moves of an animal from animal_add again, at another pace or frame rate, or add ones it does not have yet, in one undo step. Check any clip with motion_check. For people, use character_moves. */
static inline mp_tool_reply mp_tool_animal_moves(mp_scene *scene, mp_tool_animal_moves_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_integer(&w, "fps", settings.fps);
    mp_set_texts(&w, "moves", settings.moves);
    mp_set_text(&w, "name", settings.name);
    mp_set_flag(&w, "replace", settings.replace);
    mp_set_number(&w, "speed", settings.speed);
    return mp_tool(scene, "animal_moves", mp_end(&w));
}

typedef struct {
    const char *character; /* Required. Name or UUID of the character, its armature or its hair. */
    const char *color; /* Such as #6b3a1e. It also colors the painted scalp and, unless they have a color of their own, the brows. Default: the hair color of the character. */
    mp_number curl; /* 0 straight to 1 curly. */
    mp_number darkness; /* For drawn styles: how dark the gaps between locks, roots and undersides are, from 0 like the hair to 1 black. A new drawn style has 0.55. */
    mp_number density; /* 0.3 to 4, where 1 is usual. More locks need more triangles. */
    const char *finish; /* Default locks: solid forms of 900 to 2,600 triangles for low-poly characters. cards: strips with a picture of strands, for detailed game characters. strands: fine hairs for close-ups, which game files do not contain. One of: locks, cards, strands. */
    const char *layers; /* JSON. Changes the layers of a drawn style, in this order. What you leave out stays. Call the tool with only character to list all layers with their guides. */
    mp_number length; /* 0.3 to 3, where 1 is usual for the style. */
    mp_number mess; /* 0 tidy to 1 wild. */
    mp_number over_eyes; /* For drawn styles: how much of the eyes the hair may cover. 0 ends every lock above them or bends it around them, 1 lets it fall as drawn. Default 0.3. */
    mp_number part; /* Where the hair parts: -1 at the character's right, 0 in the middle, 1 at the left. */
    const char *picture; /* JSON. */
    const char *ribbon_color; /* For drawn styles: the color of the ribbons, such as #8c0f1e. */
    mp_integer seed; /* Another number lays the locks a little differently. */
    mp_number shine_height; /* For drawn styles: how high the band of light runs, from 0 over the fringe to 1 near the top of the head. A new drawn style has 0.25. Each layer says with shine how wide it is there. */
    mp_number shine_strength; /* For drawn styles: how bright the band of light is, from 0 like the hair to 1 white. A new drawn style has 0.65. */
    mp_number stiffness; /* For drawn styles: 0 is loose and slow, 1 springy and quick. Default 0.35. */
    const char *style; /* The cut. Default short. Another style brings its own curl, mess and part. twin_braids, flowing, layered, high_ponytail, ribbon_braids are drawn in layers of pointed locks and braids, for anime and game characters. One of: short, swept, spiky, curly, bob, long, ponytail, bun, braid, twin_braids, flowing, layered, high_ponytail, ribbon_braids. */
    mp_number swing; /* For drawn styles: how far braids and long locks swing behind the head. 0 keeps them fixed to it and gives them no bones, 1 swings freely. Default 0.7. */
    mp_number volume; /* 0.3 to 2.5, where 1 is usual for the style. */
} mp_tool_character_hair_settings;
/* Give a character hair that fits its head, follows it in every clip and goes out to games with it. Call it again to change that hair. One undo step. */
static inline mp_tool_reply mp_tool_character_hair(mp_scene *scene, mp_tool_character_hair_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "character", settings.character);
    mp_set_text(&w, "color", settings.color);
    mp_set_number(&w, "curl", settings.curl);
    mp_set_number(&w, "darkness", settings.darkness);
    mp_set_number(&w, "density", settings.density);
    mp_set_text(&w, "finish", settings.finish);
    mp_set_json(&w, "layers", settings.layers);
    mp_set_number(&w, "length", settings.length);
    mp_set_number(&w, "mess", settings.mess);
    mp_set_number(&w, "overEyes", settings.over_eyes);
    mp_set_number(&w, "part", settings.part);
    mp_set_json(&w, "picture", settings.picture);
    mp_set_text(&w, "ribbonColor", settings.ribbon_color);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_number(&w, "shineHeight", settings.shine_height);
    mp_set_number(&w, "shineStrength", settings.shine_strength);
    mp_set_number(&w, "stiffness", settings.stiffness);
    mp_set_text(&w, "style", settings.style);
    mp_set_number(&w, "swing", settings.swing);
    mp_set_number(&w, "volume", settings.volume);
    return mp_tool(scene, "character_hair", mp_end(&w));
}

typedef struct {
    const char *character; /* Required. Name or UUID of the character, its armature or a piece of its clothing. */
    const char *boot_shape; /* For boots. soft follows the foot on a flat sole. heeled has a block heel, a slim ankle and a worn toe. One of: soft, heeled. */
    const char *color; /* Such as #6b3a1e. Default: the colors of the outfit, or of the project palette. */
    mp_number length; /* 0.3 to 1.2, where 1 is usual: the hem of a shirt or jacket, the legs of trousers, the height of boots, the brim of a hat, how far gloves reach up the arm. */
    mp_number looseness; /* 0 close to the body to 1 wide. */
    const char *outfit; /* Clothes that go together. everyday: T-shirt, trousers, low boots. explorer: trousers, shirt, boots, jacket, hat. rider and winter: a jacket and boots, no hat. One of: everyday, explorer, rider, winter. */
    mp_texts pieces; /* Pieces to put on, or to change when they are worn. The settings below go to these, or to all it wears when none is named. */
    mp_flag replace; /* True takes off everything that is not named here. Default false. */
    const char *shirt_shape; /* For a shirt. plain hangs at the hips. blouse tucks the hem into a bodice and adds a gathered button front. One of: plain, blouse. */
    mp_number sleeves; /* For a shirt or jacket: 0 to 1. 0.25 is a T-shirt, 1 ends at the wrist. For gloves, how much of the fingers they cover: 0 ends at the knuckles, 0.2 below the first joint, 1 covers the tips. Free fingers need full hands. */
    mp_texts take_off; /* Pieces to take off. */
    mp_integer triangles; /* A limit for all clothes together. If it is too small, the reply names the smallest that works. */
    const char *trim; /* The color of collars, cuffs, soles and hat bands. */
} mp_tool_character_dress_settings;
/* Dress a character in clothes that fit its body, bend with it and go out to games with it. Call it again to change them. Replies where skin shows in its clips. One undo step. */
static inline mp_tool_reply mp_tool_character_dress(mp_scene *scene, mp_tool_character_dress_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "character", settings.character);
    mp_set_text(&w, "bootShape", settings.boot_shape);
    mp_set_text(&w, "color", settings.color);
    mp_set_number(&w, "length", settings.length);
    mp_set_number(&w, "looseness", settings.looseness);
    mp_set_text(&w, "outfit", settings.outfit);
    mp_set_texts(&w, "pieces", settings.pieces);
    mp_set_flag(&w, "replace", settings.replace);
    mp_set_text(&w, "shirtShape", settings.shirt_shape);
    mp_set_number(&w, "sleeves", settings.sleeves);
    mp_set_texts(&w, "takeOff", settings.take_off);
    mp_set_integer(&w, "triangles", settings.triangles);
    mp_set_text(&w, "trim", settings.trim);
    return mp_tool(scene, "character_dress", mp_end(&w));
}

typedef struct {
    const char *game; /* The game in a sentence, such as "a cozy pirate island with barrels". */
    mp_texts pieces; /* Exactly these ready pieces, repeats allowed. Default: five that suit the place. */
    const char *theme; /* The kind of place. Default: what the sentence says. One of: forest, desert, pirate, snow, spooky, castle, farm, magic, space, sea. */
    mp_integer width; /* Width of each picture, 160 to 1024. Default 480. */
} mp_tool_game_set_looks_settings;
/* Start here for a whole set of matching game assets. Give the game in one sentence and get the same five pieces drawn in three looks, to show to the person and let them choose. Changes nothing. Then build with game_set_build. */
static inline mp_tool_reply mp_tool_game_set_looks(mp_scene *scene, mp_tool_game_set_looks_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "game", settings.game);
    mp_set_texts(&w, "pieces", settings.pieces);
    mp_set_text(&w, "theme", settings.theme);
    mp_set_integer(&w, "width", settings.width);
    return mp_tool(scene, "game_set_looks", mp_end(&w));
}

typedef struct {
    const char *game; /* The game in a sentence, such as "a cozy pirate island with barrels". */
    mp_flag island; /* Stand a new set on a small island with a camera, for a good picture, and at sea with water and sky. It has a collection of its own. Default false. */
    const char *look; /* storybook: round and chunky. clean: few crisp faces. tale: tall, thin and crooked. Default storybook, or the look the set has. One of: storybook, clean, tale. */
    mp_texts pieces; /* Exactly these ready pieces, repeats allowed. Default: five that suit the place. */
    mp_integer seed; /* Another number gives other variants of the same pieces. Default 1. */
    const char *style; /* JSON. Your own changes to the look. What you leave out stays. */
    const char *theme; /* The kind of place. Default: what the sentence says. One of: forest, desert, pirate, snow, spooky, castle, farm, magic, space, sea. */
} mp_tool_game_set_build_settings;
/* Build a matching set in the chosen look: separate objects that share materials and a palette, with detail levels and collision. Replies with the game check and the rules of the look, so that you can build more pieces that fit. With only look or style, the set that is there changes. Works for any theme: give style your own colors and proportions, and add pieces of your own with the set's materials. One undo step. */
static inline mp_tool_reply mp_tool_game_set_build(mp_scene *scene, mp_tool_game_set_build_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "game", settings.game);
    mp_set_flag(&w, "island", settings.island);
    mp_set_text(&w, "look", settings.look);
    mp_set_texts(&w, "pieces", settings.pieces);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_json(&w, "style", settings.style);
    mp_set_text(&w, "theme", settings.theme);
    return mp_tool(scene, "game_set_build", mp_end(&w));
}

typedef struct {
    mp_texts objects; /* Default: the set and everything in its collection. */
} mp_tool_game_set_check_settings;
/* Read the look of the set as rules (materials, colors, thickness, edge widths, triangle budget) and see which pieces don't fit it and why. Call it before you build a piece of your own, and again afterwards. */
static inline mp_tool_reply mp_tool_game_set_check(mp_scene *scene, mp_tool_game_set_check_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "objects", settings.objects);
    return mp_tool(scene, "game_set_check", mp_end(&w));
}

typedef struct {
    const char *character; /* Required. Name or UUID of a character with an anime face, or of its armature. Make one with character_add and faceStyle anime. */
    mp_number amount; /* How strong the look is, 0 to 1. Default 1. */
    mp_number blush; /* -1 to 1, 0 is the plain style. No blush, or strong, warm cheeks. */
    mp_number brow_arch; /* -1 to 1, 0 is the plain style. Straight strokes, or brows with a high arch. */
    mp_number brow_height; /* -1 to 1, 0 is the plain style. Brows closer to the eyes, or higher. */
    mp_number brow_thickness; /* -1 to 1, 0 is the plain style. Thinner or stronger brows. */
    mp_number brow_tilt; /* -1 to 1, 0 is the plain style. Inner ends up and worried, or down and stern. */
    mp_number cheeks; /* -1 to 1, 0 is the plain style. Flatter or fuller cheeks. */
    mp_number chin; /* -1 to 1, 0 is the plain style. A chin that steps back, or one that comes forward. */
    mp_number definition; /* -1 to 1, 0 is the plain style. Soften the face or bring out the cheekbones, eyelids, irises, nose and lip contours. */
    mp_number eye_height; /* -1 to 1, 0 is the plain style. Eyes nearly closed, or wide open. */
    mp_number eye_level; /* -1 to 1, 0 is the plain style. Eyes lower or higher in the face. */
    mp_number eye_spacing; /* -1 to 1, 0 is the plain style. Eyes closer together, or farther apart. */
    mp_number eye_tilt; /* -1 to 1, 0 is the plain style. Outer corners lower and gentle, or higher and sharp. */
    mp_number eye_width; /* -1 to 1, 0 is the plain style. Narrower or wider eyes. */
    mp_number face_length; /* -1 to 1, 0 is the plain style. Shorter and younger, or longer and more grown-up. */
    mp_number face_width; /* -1 to 1, 0 is the plain style. Narrower or wider at the cheekbones. */
    mp_number highlight; /* -1 to 1, 0 is the plain style. No lights in the eyes, or large ones and a shining iris. */
    mp_number iris; /* -1 to 1, 0 is the plain style. A smaller or larger iris. */
    mp_number jaw; /* -1 to 1, 0 is the plain style. A slim jaw, or a broad, strong one. */
    mp_number lash_tips; /* -1 to 1, 0 is the plain style. One clean line, or single pointed lashes at its end. */
    mp_number lashes; /* -1 to 1, 0 is the plain style. No lashes, or long and thick ones. */
    mp_number lip_color; /* -1 to 1, 0 is the plain style. Lips in the color of the skin, or painted ones. */
    mp_number lips; /* -1 to 1, 0 is the plain style. A thin line, or full lips. */
    const char *look; /* An expression, set with the face sliders. calm puts every slider back to its middle. One of: calm, smirk, fierce. */
    mp_number lower_lashes; /* -1 to 1, 0 is the plain style. Nothing under the eye, or a strong line with small lashes. */
    mp_number mouth_level; /* -1 to 1, 0 is the plain style. The mouth lower or higher. */
    mp_number mouth_width; /* -1 to 1, 0 is the plain style. A smaller or wider mouth. */
    mp_number nose_level; /* -1 to 1, 0 is the plain style. The nose lower or higher. */
    mp_number nose_shade; /* -1 to 1, 0 is the plain style. Only a small mark, or a whole shaded side. */
    mp_number nose_size; /* -1 to 1, 0 is the plain style. A smaller or larger nose. */
    const char *preset; /* A face to start from. classic: calm. fighter: bold lids, strong brows, confident. gentle: open, soft eyes. resolute: focused gaze and defined lips. defiant: narrow eyes, low brows and wide red lips. atelier: defined cheeks, a shaded nose and low angled brows. The settings below change it further. One of: classic, fighter, gentle, resolute, defiant, atelier. */
    mp_flag reset; /* True starts from the plain style before the settings below are used. Default false: what is not named stays. */
    mp_number upper_lid; /* -1 to 1, 0 is the plain style. A light, round upper lid, or a heavy, flat one. */
} mp_tool_character_face_settings;
/* Pass only character to read its face settings, matching preset, look and amount without editing. Shape an anime face, jaw, eyes, lashes, brows, nose and mouth or give it a look. Changes made by hand stay. One undo step per edit. */
static inline mp_tool_reply mp_tool_character_face(mp_scene *scene, mp_tool_character_face_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "character", settings.character);
    mp_set_number(&w, "amount", settings.amount);
    mp_set_number(&w, "blush", settings.blush);
    mp_set_number(&w, "browArch", settings.brow_arch);
    mp_set_number(&w, "browHeight", settings.brow_height);
    mp_set_number(&w, "browThickness", settings.brow_thickness);
    mp_set_number(&w, "browTilt", settings.brow_tilt);
    mp_set_number(&w, "cheeks", settings.cheeks);
    mp_set_number(&w, "chin", settings.chin);
    mp_set_number(&w, "definition", settings.definition);
    mp_set_number(&w, "eyeHeight", settings.eye_height);
    mp_set_number(&w, "eyeLevel", settings.eye_level);
    mp_set_number(&w, "eyeSpacing", settings.eye_spacing);
    mp_set_number(&w, "eyeTilt", settings.eye_tilt);
    mp_set_number(&w, "eyeWidth", settings.eye_width);
    mp_set_number(&w, "faceLength", settings.face_length);
    mp_set_number(&w, "faceWidth", settings.face_width);
    mp_set_number(&w, "highlight", settings.highlight);
    mp_set_number(&w, "iris", settings.iris);
    mp_set_number(&w, "jaw", settings.jaw);
    mp_set_number(&w, "lashTips", settings.lash_tips);
    mp_set_number(&w, "lashes", settings.lashes);
    mp_set_number(&w, "lipColor", settings.lip_color);
    mp_set_number(&w, "lips", settings.lips);
    mp_set_text(&w, "look", settings.look);
    mp_set_number(&w, "lowerLashes", settings.lower_lashes);
    mp_set_number(&w, "mouthLevel", settings.mouth_level);
    mp_set_number(&w, "mouthWidth", settings.mouth_width);
    mp_set_number(&w, "noseLevel", settings.nose_level);
    mp_set_number(&w, "noseShade", settings.nose_shade);
    mp_set_number(&w, "noseSize", settings.nose_size);
    mp_set_text(&w, "preset", settings.preset);
    mp_set_flag(&w, "reset", settings.reset);
    mp_set_number(&w, "upperLid", settings.upper_lid);
    return mp_tool(scene, "character_face", mp_end(&w));
}

typedef struct {
    const char *to; /* Required. Name or UUID of the armature that gets the move, or of the mesh that follows it. */
    const char *clip; /* Name or UUID of the move. Needed when the source has more than one. */
    mp_flag dry_run; /* Only tell how the bones match and what the result would be. Default false. */
    mp_integer end_frame; /* Last frame of the source to use. Default its last. */
    mp_flag faces_forward; /* Turn the move so that it begins the way the character faces. Default true. */
    mp_integer fps; /* Frames per second of the new clip. Default as in the source, up to 60. */
    const char *from_; /* Name or UUID of the armature that has the move, or of its mesh. Can be left out when only one armature is moved by 'clip'. */
    mp_flag loops; /* Whether the move starts again. By default the clip or its poses tell. */
    const char *matches; /* JSON. Corrections. All other bones are matched by name and by the shape of the skeleton. */
    const char *name; /* Name of the new clip. Default the character and the move, such as 'Friend Walk'. */
    const char *path; /* Motion file to use instead of 'from': .bvh, .fbx, .glb, .gltf, .usd, .usda, .usdc or .usdz. Its figure is not added to the project. Or a video: .mp4, .mov or .m4v of up to 60 seconds, with one person, the whole body in view and a camera that stands still. It is read on this Mac only, about as long as a few times its length. Video is a trial: look at the result. */
    mp_flag plant_feet; /* Hold standing feet to the floor. Default true. */
    mp_flag replace; /* Make a clip anew that already has this name. Default false. */
    mp_integer start_frame; /* First frame of the source to use, or first picture of a video, from 0. Default its first. */
    const char *tempo; /* natural lets short legs take quicker steps, as gravity has it. recorded keeps every moment at its time. Default natural. One of: natural, recorded. */
    const char *travel; /* keep leaves the way over the ground as in the source. onTheSpot is for games that move the character themselves. overGround really walks. Default keep. One of: keep, onTheSpot, overGround. */
} mp_tool_move_transfer_settings;
/* Bring a move from one armature to another, or from a motion file (BVH, FBX, GLB, USD) or a video of one person (MP4, MOV), in one call and one undo step. Works across other proportions, other bone names and another rest pose. Planted feet stay planted, hands and head keep their direction, a two-handed grip holds, and the pace suits the new legs. The reply lists which bone follows which, the speed in meters per second at which the game has to move the character, and what a motion check finds. If a bone was matched wrongly, call again with 'matches' and 'replace'. Set 'dryRun' to see the matches without changing anything. */
static inline mp_tool_reply mp_tool_move_transfer(mp_scene *scene, mp_tool_move_transfer_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "to", settings.to);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_flag(&w, "dryRun", settings.dry_run);
    mp_set_integer(&w, "endFrame", settings.end_frame);
    mp_set_flag(&w, "facesForward", settings.faces_forward);
    mp_set_integer(&w, "fps", settings.fps);
    mp_set_text(&w, "from", settings.from_);
    mp_set_flag(&w, "loops", settings.loops);
    mp_set_json(&w, "matches", settings.matches);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "path", settings.path);
    mp_set_flag(&w, "plantFeet", settings.plant_feet);
    mp_set_flag(&w, "replace", settings.replace);
    mp_set_integer(&w, "startFrame", settings.start_frame);
    mp_set_text(&w, "tempo", settings.tempo);
    mp_set_text(&w, "travel", settings.travel);
    return mp_tool(scene, "move_transfer", mp_end(&w));
}

typedef struct {
    const char *clip; /* Required. Clip name, such as Walk. */
    const char *keys; /* Required. JSON. The poses, 1 to 200. */
    const char *skeleton; /* Required. Armature name or UUID. */
    mp_integer fps; /* Frames per second of a new clip. Default 24. */
    mp_integer loop_frame; /* The clip starts again at this frame, where the first pose returns. */
    mp_flag smooth; /* Curve through the keys. Default true. False moves evenly from key to key. */
} mp_tool_rig_animate_settings;
/* Animate an armature with a whole list of poses in one undo step, such as an idle, a walk cycle, a run or an attack. Every key is a full pose measured from rest, so keys never add up. A key without moves stands at rest. Moves apply in order, and a turned bone takes its children along. The clip is added if the project has none by that name. In one that exists, the new keys replace those of the same bones between your first and last frame. In a walk, mark the foot flat in every key where it stands. For a cycle give loopFrame, and use mirrorOf for the opposite step. Example keys: [{"frame":0,"moves":[{"bone":"Thigh.L","axis":[1,0,0],"degrees":-25},{"bone":"Thigh.R","axis":[1,0,0],"degrees":25}]},{"frame":12,"mirrorOf":0}] with loopFrame 24. */
static inline mp_tool_reply mp_tool_rig_animate(mp_scene *scene, mp_tool_rig_animate_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_json(&w, "keys", settings.keys);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_integer(&w, "fps", settings.fps);
    mp_set_integer(&w, "loopFrame", settings.loop_frame);
    mp_set_flag(&w, "smooth", settings.smooth);
    return mp_tool(scene, "rig_animate", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. list says what moves the objects. preview works out the keys and changes nothing. apply does it in one undo step. One of: list, preview, apply. */
    mp_texts objects; /* Required. Objects to free. A character includes its bones. */
    const char *afterwards; /* What happens to constraints, goals and physics. Drivers are always removed. Default switch_off. One of: switch_off, remove. */
    const char *clip; /* Animation name or ID. Default the active one. Without any animation, one is made. */
    mp_integer end_frame; /* Last frame. Default the end of the animation. */
    mp_flag every_frame; /* true sets a key on every frame and ignores toleranceMM. */
    mp_flag other_clips; /* Also write keys into the other animations that would change. Default true. */
    mp_texts sources; /* Only these kinds: rules are constraints and attachments, bones are goals and bone rules. Default all that list shows, except blinking, which becomes keys only when named here. */
    mp_integer start_frame; /* First frame. Default the start of the animation. Outside the frames only the objects' own keys play. */
    mp_number tolerance_mm; /* How far anything may be from where it was, in mm. At least 0.01. Default 1. Larger means fewer keys. */
} mp_tool_motion_to_keys_settings;
/* Turn what moves objects and bones (constraints, attachments, drivers, goals, physics) into plain keys that look the same on every frame. */
static inline mp_tool_reply mp_tool_motion_to_keys(mp_scene *scene, mp_tool_motion_to_keys_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_text(&w, "afterwards", settings.afterwards);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_integer(&w, "endFrame", settings.end_frame);
    mp_set_flag(&w, "everyFrame", settings.every_frame);
    mp_set_flag(&w, "otherClips", settings.other_clips);
    mp_set_texts(&w, "sources", settings.sources);
    mp_set_integer(&w, "startFrame", settings.start_frame);
    mp_set_number(&w, "toleranceMM", settings.tolerance_mm);
    return mp_tool(scene, "motion_to_keys", mp_end(&w));
}

typedef struct {
    const char *clip; /* Clip name or UUID, defaults to active. */
    mp_flag keys; /* List every key. Default true. At most 5000 keys are listed. */
    const char *object; /* Only curves of this object, skeleton or material (name or UUID). */
} mp_tool_animation_curves_settings;
/* List the animation curves of a clip: position, rotation, scale, bones, shape weights, light, camera, and property curves of materials, modifiers and more. Reports each curve's keys, handles, eases, modifiers and what follows the keys. Use the returned UUIDs with animation_edit. */
static inline mp_tool_reply mp_tool_animation_curves(mp_scene *scene, mp_tool_animation_curves_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_flag(&w, "keys", settings.keys);
    mp_set_text(&w, "object", settings.object);
    return mp_tool(scene, "animation_curves", mp_end(&w));
}

typedef struct {
    const char *operation; /* Required. Operation One of: move, scaleTime, handle, interpolation, ease, delete, copy, duplicate, cut, modifiers, extrapolation, insert, editableCopy. */
    mp_flag aligned; /* handle: turn the other handle too. Default true. */
    mp_integers axes; /* move: axes the value applies to, 0 to 2. Default all. */
    mp_integer axis; /* handle: 0 for X or a single value, 1 for Y, 2 for Z. */
    const char *bone; /* insert with channel: bone name or UUID. object then names the skeleton. */
    const char *channel; /* insert without curves: position, rotation or scale of the object or of bone, or a single value of the object, skeleton or material. One of: position, rotation, scale, constraintInfluence, locationX, locationY, locationZ, scaleX, scaleY, scaleZ, lightIntensity, lightRed, lightGreen, lightBlue, cameraFocalLength, cameraSensorWidth, cameraSensorHeight, cameraShiftX, cameraShiftY, cameraFocusDistance, cameraFStop, baseRed, baseGreen, baseBlue, opacity, roughness, metallic, emissionRed, emissionGreen, emissionBlue, jointX, jointY, jointZ, shapeWeight, faceControlX, faceControlY, bevelWidth, thickness, deformFactor, modifierNumber, geometryInput, shaderInput, custom. */
    const char *clip; /* Clip name or UUID, defaults to active. */
    mp_texts curves; /* Curve UUIDs, or labels such as Position. */
    const char *direction; /* ease: where it acts. Default easeInOut. One of: easeIn, easeOut, easeInOut. */
    const char *ease; /* ease: shape. none makes the speed even. back and elastic overshoot. One of: none, sine, cubic, back, bounce, elastic. */
    const char *element; /* insert with channel: UUID of the constraint, shape key, modifier or node graph that holds the value. */
    const char *extrapolation; /* What the curve does outside its keys. Rotation takes constant, cycle and pingPong. One of: constant, cycle, pingPong, continueSlope, cycleOffset. */
    mp_number factor; /* scaleTime: above 0. 2 is half the speed. */
    mp_number frame; /* insert: frame of the key. */
    mp_number frames; /* move, duplicate: frames to shift by, may be a fraction. */
    mp_number from_frame; /* First frame of the chosen keys. */
    const char *interpolation; /* insert (default linear), interpolation One of: step, linear, cubicHermite. */
    const char *key; /* insert with channel geometryInput, shaderInput or custom: name of the input or property. */
    mp_texts keys; /* Key UUIDs from animation_curves. */
    const char *modifiers; /* JSON. The curve's modifiers, applied top to bottom. {type: affine, scale, offset}, {type: limit, minimum, maximum}, {type: wave, amplitude, hertz}, {type: noise, amplitude, hertz, seed} or {type: stepped, frames}. Rotation takes stepped only. */
    const char *new_value; /* JSON. insert: a number, or [x, y, z]. Rotation takes three angles in degrees. */
    const char *object; /* Choose keys of this object, skeleton or material (name or UUID). */
    mp_number pivot_frame; /* scaleTime: frame that stays in place. */
    const char *side; /* handle: side of the key One of: incoming, outgoing. */
    mp_number slope; /* handle: units a second. */
    const char *to_clip; /* copy, cut: another clip name or UUID. */
    mp_number to_frame; /* Last frame of the chosen keys. */
    const char *to_object; /* copy, cut: another object name or UUID. Bones and shapes match by name. */
    mp_number to_time_frame; /* copy, cut: frame of the first pasted key. */
    mp_number value; /* move: amount added to the value. Degrees for rotation. */
    mp_number weight; /* handle: share of the segment it spans, 0 to 1. Default a third. */
} mp_tool_animation_edit_settings;
/* Edit keys and curves as one undo step. Choose keys with keys, or with any of object, curves, fromFrame and toFrame. move shifts time and value, scaleTime stretches time about pivotFrame, handle turns one curve handle, interpolation sets step, linear or cubicHermite, ease shapes the segments that start at the keys, delete removes keys. copy places the keys at toTimeFrame, also on another object or clip. duplicate shifts copies by frames. cut is copy and removes the originals. modifiers and extrapolation set one curve as a whole. Moved and pasted keys replace other keys at the same time. insert sets the exact value at a frame, either on one curve named in curves, or on object with channel, which starts the curve when there is none. editableCopy makes and activates a copy of the whole clip, for clips that animation_curves reports as readOnly because physics made them. Their markers can be edited and are shared with sourceClip. */
static inline mp_tool_reply mp_tool_animation_edit(mp_scene *scene, mp_tool_animation_edit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "operation", settings.operation);
    mp_set_flag(&w, "aligned", settings.aligned);
    mp_set_integers(&w, "axes", settings.axes);
    mp_set_integer(&w, "axis", settings.axis);
    mp_set_text(&w, "bone", settings.bone);
    mp_set_text(&w, "channel", settings.channel);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_texts(&w, "curves", settings.curves);
    mp_set_text(&w, "direction", settings.direction);
    mp_set_text(&w, "ease", settings.ease);
    mp_set_text(&w, "element", settings.element);
    mp_set_text(&w, "extrapolation", settings.extrapolation);
    mp_set_number(&w, "factor", settings.factor);
    mp_set_number(&w, "frame", settings.frame);
    mp_set_number(&w, "frames", settings.frames);
    mp_set_number(&w, "fromFrame", settings.from_frame);
    mp_set_text(&w, "interpolation", settings.interpolation);
    mp_set_text(&w, "key", settings.key);
    mp_set_texts(&w, "keys", settings.keys);
    mp_set_json(&w, "modifiers", settings.modifiers);
    mp_set_json(&w, "newValue", settings.new_value);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "pivotFrame", settings.pivot_frame);
    mp_set_text(&w, "side", settings.side);
    mp_set_number(&w, "slope", settings.slope);
    mp_set_text(&w, "toClip", settings.to_clip);
    mp_set_number(&w, "toFrame", settings.to_frame);
    mp_set_text(&w, "toObject", settings.to_object);
    mp_set_number(&w, "toTimeFrame", settings.to_time_frame);
    mp_set_number(&w, "value", settings.value);
    mp_set_number(&w, "weight", settings.weight);
    return mp_tool(scene, "animation_edit", mp_end(&w));
}

typedef struct {
    const char *operation; /* Required. Operation One of: inspect, add, update, remove. */
    const char *camera; /* Camera name or UUID to bind. An empty string removes the camera. */
    const char *clip; /* Clip name or UUID, defaults to active. */
    mp_number frame; /* Frame of the marker, or for inspect the frame whose shot camera to report. */
    const char *marker; /* update, remove: marker UUID or name. */
    const char *name; /* Marker name. */
} mp_tool_animation_markers_settings;
/* List, add, change or remove timeline markers. A marker may bind a camera: from its frame on, the shot uses that camera. Every answer lists all markers, and the shot camera when frame is given. */
static inline mp_tool_reply mp_tool_animation_markers(mp_scene *scene, mp_tool_animation_markers_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "operation", settings.operation);
    mp_set_text(&w, "camera", settings.camera);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_number(&w, "frame", settings.frame);
    mp_set_text(&w, "marker", settings.marker);
    mp_set_text(&w, "name", settings.name);
    return mp_tool(scene, "animation_markers", mp_end(&w));
}

typedef struct {
    const char *operation; /* Required. Operation One of: inspect, add, set, move, trim, fade, split, duplicate, delete, mute, muteLayer, soloLayer, renameLayer, editKeys. */
    mp_flag backwards; /* set: play the source backwards. */
    const char *blend; /* set: how it meets the layers below. One of: replace, add, subtract, multiply. */
    const char *clip; /* Clip name or UUID, defaults to active. */
    const char *edge; /* trim, fade: which end of the strip. One of: start, end. */
    mp_number end; /* set: last frame. The motion is stretched to fit. */
    mp_number fade_in; /* set: frames. */
    mp_number fade_out; /* set: frames. */
    mp_number frame; /* add: first frame. trim: new frame of the edge. split: where to cut. */
    mp_number frames; /* move, duplicate: frames to shift by. duplicate defaults to right after the originals. fade: length. */
    const char *from_object; /* set: object in the source whose motion is moved to toObject. An empty string plays everything again. */
    const char *layer; /* add, muteLayer, soloLayer, renameLayer: layer name or UUID. */
    mp_integer layers; /* move: layers up, or down when negative. One past the top makes a new layer. */
    mp_flag muted; /* set: leave the strip out. */
    const char *name; /* renameLayer: new name. */
    mp_flag on; /* mute, muteLayer, soloLayer: default true. */
    mp_integer repeats; /* set: 1 to 4096. Without speed the strip keeps its length, so more repeats play faster. */
    mp_flag rises; /* set: strength grows from nothing to full over the whole strip. */
    const char *source; /* add: name or UUID of the clip to play. A clip may play itself on top of its own keys. */
    mp_number source_end; /* set: last frame of the source to play. */
    mp_number source_start; /* set: first frame of the source to play. */
    mp_number speed; /* set: 1 plays the source at its own speed, 2 twice as fast. Changes the end. Not together with end. */
    mp_number start; /* set: first frame. The strip keeps its length. */
    mp_number strength; /* set: 0 to 1. */
    mp_texts strips; /* Strip UUIDs from inspect. set, trim, fade and editKeys take one. */
    const char *to_object; /* set: object that takes the motion of fromObject. */
} mp_tool_animation_strips_settings;
/* Edit the strips and layers of a clip, each call as one undo step. A strip plays a clip inside this one. Layers are listed from the bottom up, and higher ones cover or blend with lower ones. inspect lists everything. add plays source on a layer, or on a new top layer. set changes exact values. For a crossfade let two strips on one layer overlap with move, then give the later one a fade at its start. editKeys isolates one strip so that its source clip can be edited, and without strips ends that. */
static inline mp_tool_reply mp_tool_animation_strips(mp_scene *scene, mp_tool_animation_strips_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "operation", settings.operation);
    mp_set_flag(&w, "backwards", settings.backwards);
    mp_set_text(&w, "blend", settings.blend);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_text(&w, "edge", settings.edge);
    mp_set_number(&w, "end", settings.end);
    mp_set_number(&w, "fadeIn", settings.fade_in);
    mp_set_number(&w, "fadeOut", settings.fade_out);
    mp_set_number(&w, "frame", settings.frame);
    mp_set_number(&w, "frames", settings.frames);
    mp_set_text(&w, "fromObject", settings.from_object);
    mp_set_text(&w, "layer", settings.layer);
    mp_set_integer(&w, "layers", settings.layers);
    mp_set_flag(&w, "muted", settings.muted);
    mp_set_text(&w, "name", settings.name);
    mp_set_flag(&w, "on", settings.on);
    mp_set_integer(&w, "repeats", settings.repeats);
    mp_set_flag(&w, "rises", settings.rises);
    mp_set_text(&w, "source", settings.source);
    mp_set_number(&w, "sourceEnd", settings.source_end);
    mp_set_number(&w, "sourceStart", settings.source_start);
    mp_set_number(&w, "speed", settings.speed);
    mp_set_number(&w, "start", settings.start);
    mp_set_number(&w, "strength", settings.strength);
    mp_set_texts(&w, "strips", settings.strips);
    mp_set_text(&w, "toObject", settings.to_object);
    return mp_tool(scene, "animation_strips", mp_end(&w));
}

typedef struct {
    mp_flag activate; /* Make this the clip that plays and that other tools use by default. */
    const char *clip; /* Clip name or UUID, defaults to active. */
    mp_integer end_frame; /* Last frame. */
    mp_integer frame_rate; /* Frames a second. Keys keep their times in seconds. */
    mp_integer frame_rate_denominator; /* For rates such as 30000/1001. Default 1. */
    const char *name; /* New name. */
    mp_integer start_frame; /* First frame. */
} mp_tool_animation_clip_settings;
/* Show, rename or retime a clip and make it the one that plays, as one undo step. Without settings it only reports. Every answer lists all clips. */
static inline mp_tool_reply mp_tool_animation_clip(mp_scene *scene, mp_tool_animation_clip_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_flag(&w, "activate", settings.activate);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_integer(&w, "endFrame", settings.end_frame);
    mp_set_integer(&w, "frameRate", settings.frame_rate);
    mp_set_integer(&w, "frameRateDenominator", settings.frame_rate_denominator);
    mp_set_text(&w, "name", settings.name);
    mp_set_integer(&w, "startFrame", settings.start_frame);
    return mp_tool(scene, "animation_clip", mp_end(&w));
}

typedef struct {
    mp_integer cell_size; /* Pixels per color, 1 to 256. Default 16. */
    const char *colors; /* JSON. Rows of colors from top to bottom, all of the same length, instead of a file. */
    const char *name; /* Name of the image. A file keeps its own name by default. */
    const char *path; /* Absolute path of a PNG or JPEG file, at most 16 MB and 8192 pixels a side. */
} mp_tool_image_add_settings;
/* Add an image to the project for use as a texture, from a PNG or JPEG file or as a color palette. To move finished objects with plain colors to one palette, use game_asset_palette. The reply gives the UV of the middle of every color. Then use build_steps: {"op":"material.texture","materialID":"Hero","channel":"baseColor","imageID":"Palette"}, and mesh.add with uvs. Example colors: [["#6b4a2f","#d9b38c"],["#2f5d3a","#e8e2d0"]]. */
static inline mp_tool_reply mp_tool_image_add(mp_scene *scene, mp_tool_image_add_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_integer(&w, "cellSize", settings.cell_size);
    mp_set_json(&w, "colors", settings.colors);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "path", settings.path);
    return mp_tool(scene, "image_add", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: apply, remove, inspect. */
    mp_number air_drag; /* How strongly wind and air catch the surface, 0 to 10. */
    mp_number angular_damping; /* Share of spin lost per second, 0 to 1. */
    mp_vector angular_velocity; /* Starting spin about the world axes, degrees per second. */
    mp_number bend; /* Resistance to bending, 0 to 1. */
    mp_number bounce; /* 0 does not bounce, 1 keeps all its speed. */
    mp_flag enabled; /* False keeps the settings but leaves the object out of the run. */
    const char *fabric; /* Cloth and soft bodies: starting stiffness, damping and air drag. Keeps pins, thickness and volume. One of: cotton, silk, denim, leather, rubber, jelly. */
    mp_number fabric_damping; /* Share of inner motion lost per second, 0 to 1. */
    mp_number friction; /* 0 is slippery, 1 grips. Up to 10. */
    mp_integers groups; /* Collision groups. Two objects collide when they share one. Default [1]. An empty list collides with nothing. */
    const char *kind; /* rigid falls and collides. obstacle pushes others, follows its own animation and is never pushed. cloth is a sheet. soft needs a closed mesh. Default rigid. One of: rigid, obstacle, cloth, soft. */
    mp_number linear_damping; /* Share of speed lost per second, 0 to 1. */
    mp_number mass; /* Kilograms, for the whole object. Ignored for obstacles. */
    mp_texts objects; /* Mesh object names or UUIDs. Required for apply and remove. */
    const char *pin_rule; /* Pin points by place, seen in the world at the first physics frame: one side (left is -X, front is +Z), the two ends of the top edge, the four corners of a sheet, its open edges, or none. One of: none, top, bottom, left, right, front, back, topCorners, corners, openEdges. */
    const char *pin_target; /* JSON. Object that carries the pinned points. null keeps them on the cloth's own animation. null clears it. */
    mp_integers pins; /* Vertex IDs that hold their place. Replaces the present pins. For one object. Use this or pinRule. */
    const char *release_frame; /* JSON. Follow the object's own keys until this frame, then fall with the speed it has. null releases it at the first frame. null clears it. */
    mp_flag self_collision; /* Keep the surface from passing through itself. */
    const char *shape; /* Collision shape. automatic uses a hull for moving bodies and the exact surface for obstacles. mesh is for obstacles only. gameAsset uses the collision shapes of the object's Game Asset settings. One of: automatic, box, sphere, capsule, cylinder, hull, mesh, gameAsset. */
    mp_number shear; /* Resistance to skewing, 0 to 1. */
    mp_flag starts_asleep; /* Stay still until something touches it or a force is strong enough to move it. */
    mp_number stretch; /* Resistance to stretching, 0 to 1. */
    mp_number thickness; /* Gap in meters kept between the surface and anything it touches. */
    mp_vector velocity; /* Starting speed in world space, meters per second. */
    mp_number volume; /* Soft bodies: 1 keeps the starting volume, above 1 inflates. */
} mp_tool_object_physics_settings;
/* Make mesh objects fall and collide (rigid), stay as something to hit (obstacle), or behave as cloth or as a soft body that keeps its volume. apply starts from each object's present settings and changes only what you pass. remove takes objects out of physics. inspect reports settings, by default for every object with physics. Nothing moves until physics_simulate runs. Several objects change in one undo step. */
static inline mp_tool_reply mp_tool_object_physics(mp_scene *scene, mp_tool_object_physics_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_number(&w, "airDrag", settings.air_drag);
    mp_set_number(&w, "angularDamping", settings.angular_damping);
    mp_set_vector(&w, "angularVelocity", settings.angular_velocity);
    mp_set_number(&w, "bend", settings.bend);
    mp_set_number(&w, "bounce", settings.bounce);
    mp_set_flag(&w, "enabled", settings.enabled);
    mp_set_text(&w, "fabric", settings.fabric);
    mp_set_number(&w, "fabricDamping", settings.fabric_damping);
    mp_set_number(&w, "friction", settings.friction);
    mp_set_integers(&w, "groups", settings.groups);
    mp_set_text(&w, "kind", settings.kind);
    mp_set_number(&w, "linearDamping", settings.linear_damping);
    mp_set_number(&w, "mass", settings.mass);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_text(&w, "pinRule", settings.pin_rule);
    mp_set_json(&w, "pinTarget", settings.pin_target);
    mp_set_integers(&w, "pins", settings.pins);
    mp_set_json(&w, "releaseFrame", settings.release_frame);
    mp_set_flag(&w, "selfCollision", settings.self_collision);
    mp_set_text(&w, "shape", settings.shape);
    mp_set_number(&w, "shear", settings.shear);
    mp_set_flag(&w, "startsAsleep", settings.starts_asleep);
    mp_set_number(&w, "stretch", settings.stretch);
    mp_set_number(&w, "thickness", settings.thickness);
    mp_set_vector(&w, "velocity", settings.velocity);
    mp_set_number(&w, "volume", settings.volume);
    return mp_tool(scene, "object_physics", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: add, update, remove, list. */
    mp_vector axis; /* World direction of the joint axis. By default a hinge stands upright, or lies along X between objects above each other. Others run from the first object to the second. */
    const char *break_force; /* JSON. Newtons. The joint is gone for the rest of the run once the force on it passes this. null never breaks. null clears it. */
    mp_flag connected_collide; /* Let the two joined objects collide with each other. Default false. */
    mp_flag enabled; /* False leaves the joint out of the run. */
    const char *first; /* Mesh object name or UUID. Required for add. */
    const char *joint; /* Joint name or UUID. Required for update and remove. */
    const char *kind; /* Required for add. One of: fixed, hinge, ball, slider, spring, distance. */
    const char *lower_limit; /* JSON. Hinge: degrees, -180 to 180. Slider and distance: meters. null is free. null clears it. */
    const char *motor_speed; /* JSON. Hinge: degrees per second. Slider: meters per second. null has no motor. null clears it. */
    mp_number motor_strength; /* The most the motor may use: newton meters for a hinge, newtons for a slider. */
    const char *name; /* New name. By default the kind, numbered when taken. */
    mp_vector position; /* World position. By default the place where the two objects touch or the middle of the gap between them, or the origin of a single object. Spring and distance joints start at the center of the first object. */
    const char *second; /* JSON. The other mesh object. Leave it out of add, or pass null, to attach the first object to the world. null clears it. */
    const char *second_position; /* JSON. Spring and distance joints: world position where they hold the second object, or the fixed point in the world without one. null, the default, is the second object's center of mass, or in the world the place where position starts. Giving first or second another object puts that end back to its default unless you pass its point. null clears it. */
    mp_number spring_damping; /* Spring joints: newton seconds per meter. */
    mp_number spring_stiffness; /* Spring joints: newtons per meter. */
    const char *upper_limit; /* JSON. Hinge: degrees, -180 to 180. Ball: how far it swings from the axis, 0 to 180 degrees. Slider and distance: meters. null is free, and keeps the starting length of a distance joint. null clears it. */
} mp_tool_physics_joint_settings;
/* Join two mesh objects, or one object and the world. Kinds: fixed, hinge (turns about the axis), ball, slider (moves along the axis), spring, distance. add, update, remove or list. update changes only what you pass. Position and axis are in world space at the first physics frame, and the joint then follows the first object. */
static inline mp_tool_reply mp_tool_physics_joint(mp_scene *scene, mp_tool_physics_joint_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_vector(&w, "axis", settings.axis);
    mp_set_json(&w, "breakForce", settings.break_force);
    mp_set_flag(&w, "connectedCollide", settings.connected_collide);
    mp_set_flag(&w, "enabled", settings.enabled);
    mp_set_text(&w, "first", settings.first);
    mp_set_text(&w, "joint", settings.joint);
    mp_set_text(&w, "kind", settings.kind);
    mp_set_json(&w, "lowerLimit", settings.lower_limit);
    mp_set_json(&w, "motorSpeed", settings.motor_speed);
    mp_set_number(&w, "motorStrength", settings.motor_strength);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "position", settings.position);
    mp_set_json(&w, "second", settings.second);
    mp_set_json(&w, "secondPosition", settings.second_position);
    mp_set_number(&w, "springDamping", settings.spring_damping);
    mp_set_number(&w, "springStiffness", settings.spring_stiffness);
    mp_set_json(&w, "upperLimit", settings.upper_limit);
    return mp_tool(scene, "physics_joint", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: set, inspect. */
    mp_integer end_frame; /* Last frame to solve. Default 119. */
    const char *floor_height; /* JSON. World height of an endless floor in meters. null has no floor. Default 0. null clears it. */
    mp_vector gravity; /* Meters per second squared. Default [0, -9.81, 0]. */
    mp_integer iterations; /* Solver passes per step, 1 to 64. More makes stacks and joints firmer. */
    const char *quality; /* Steps and iterations together: draft 4, normal 8, high 16, best 32. One of: draft, normal, high, best. */
    mp_integer start_frame; /* Frame the run starts from. Default 0. */
    mp_integer substeps; /* Steps per frame, 1 to 64. More keeps fast and small things from slipping through. */
    mp_number time_scale; /* 1 is real time, 0.5 is slow motion. */
    mp_vector wind; /* Speed of the air, meters per second. */
} mp_tool_physics_scene_settings;
/* Gravity, wind, floor, frames and quality for the physics of the whole scene. set changes only what you pass. inspect reports the settings, how many objects and joints take part, the state of the result and any problems. */
static inline mp_tool_reply mp_tool_physics_scene(mp_scene *scene, mp_tool_physics_scene_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_integer(&w, "endFrame", settings.end_frame);
    mp_set_json(&w, "floorHeight", settings.floor_height);
    mp_set_vector(&w, "gravity", settings.gravity);
    mp_set_integer(&w, "iterations", settings.iterations);
    mp_set_text(&w, "quality", settings.quality);
    mp_set_integer(&w, "startFrame", settings.start_frame);
    mp_set_integer(&w, "substeps", settings.substeps);
    mp_set_number(&w, "timeScale", settings.time_scale);
    mp_set_vector(&w, "wind", settings.wind);
    return mp_tool(scene, "physics_scene", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: run, remove, status. */
    const char *source_clip; /* run: name or UUID of the clip that animates obstacles and held bodies. By default the clip the last run started from, or the active clip. */
} mp_tool_physics_simulate_settings;
/* Solve the physics set up with object_physics, physics_joint and physics_scene. run stores the motion as a clip, makes it the active clip and replaces the last result, in one undo step. remove takes the result out and brings the authored animation back. status tells whether the result is current. Problems name their object. On failure nothing changes. */
static inline mp_tool_reply mp_tool_physics_simulate(mp_scene *scene, mp_tool_physics_simulate_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "sourceClip", settings.source_clip);
    return mp_tool(scene, "physics_simulate", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: add, apply, remove, inspect, solve. */
    mp_number bounce; /* Speed kept by a bounce, 0 to 1. */
    mp_integer burst; /* Particles born at once at the start of the first frame. */
    const char *color_over_life; /* JSON. [life, red, green, blue, alpha] in ascending order, linear color from 0 to 1. Alpha may be left out. Empty keeps the material. */
    mp_number drag; /* How quickly particles take on the speed of the air, per second. At 0 wind does not move them. */
    mp_flag enabled; /* False keeps the settings and makes no particles. */
    mp_integer end_frame; /* Last frame in which particles are born. */
    mp_integer frame; /* solve: the frame to solve up to. Default: the last frame in which particles are born. */
    mp_number friction; /* 0 to 10. */
    mp_number gravity; /* Share of the scene's gravity. Negative rises. */
    const char *hit; /* What happens at physics obstacles, falling bodies and the floor. One of: ignore, bounce, stick, die. */
    mp_number inherit; /* How much of the emitter's own motion particles keep. */
    mp_number life; /* Seconds. */
    mp_number life_variation; /* How much life differs between particles, 0 to 1. */
    const char *look; /* ball: round balls in the emitter's first material. Or use lookObjects or lookCollection. One of: ball. */
    const char *look_collection; /* Name or UUID of a collection whose meshes the particles are copies of. */
    mp_texts look_objects; /* Mesh objects that the particles are copies of, 1 to 64. */
    const char *name; /* add: name of the new object. By default the starter. */
    mp_texts objects; /* Mesh object names or UUIDs. Required for apply, remove and solve. */
    const char *origin; /* faces: anywhere on the surface. points: at the vertices. volume: inside, needs a closed mesh. One of: faces, points, volume. */
    mp_vector position; /* add: world position of the new object. By default just above the ground, and snow high up. */
    mp_number rate; /* Particles per second. */
    mp_integer seed; /* Another seed gives another pattern. */
    mp_flag show_emitter; /* Draw the emitting mesh as well. */
    mp_number size; /* Meters across. */
    const char *size_over_life; /* JSON. [life, factor] pairs in ascending order. Life runs from 0 to 1. Empty keeps the size. */
    mp_number size_variation; /* How much size differs between particles, 0 to 1. */
    mp_number speed; /* Meters per second along the surface normal. */
    mp_number speed_variation; /* How much speed differs between particles, 0 to 1. */
    mp_number spread_degrees; /* 0 leaves straight out of the surface, 180 in every direction. */
    mp_integer start_frame; /* First frame in which particles are born. May lie before the clip, to have some in the air already. */
    const char *starter; /* Settings that look right at once, scaled to each object. Other fields change them further. One of: sparks, droplets, snow, bubbles, embers, burst. */
    mp_integer substeps; /* Steps per frame, 1 to 64. */
    mp_number turn; /* Degrees per second about an axis of each particle's own. */
    mp_number turn_variation; /* How much turn differs between particles, 0 to 1. */
} mp_tool_object_particles_settings;
/* Particles that mesh objects give off, which react to forces, wind, obstacles and falling bodies. add makes a small object that already gives off the particles of a starter. apply starts from each object's present settings, or from a starter, and changes only what you pass. remove takes them out. inspect reports settings, by default for every emitter. solve works them out up to a frame and reports how many are alive, without changing the document. Several objects change in one undo step. Forces come from force_field. */
static inline mp_tool_reply mp_tool_object_particles(mp_scene *scene, mp_tool_object_particles_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_number(&w, "bounce", settings.bounce);
    mp_set_integer(&w, "burst", settings.burst);
    mp_set_json(&w, "colorOverLife", settings.color_over_life);
    mp_set_number(&w, "drag", settings.drag);
    mp_set_flag(&w, "enabled", settings.enabled);
    mp_set_integer(&w, "endFrame", settings.end_frame);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_number(&w, "friction", settings.friction);
    mp_set_number(&w, "gravity", settings.gravity);
    mp_set_text(&w, "hit", settings.hit);
    mp_set_number(&w, "inherit", settings.inherit);
    mp_set_number(&w, "life", settings.life);
    mp_set_number(&w, "lifeVariation", settings.life_variation);
    mp_set_text(&w, "look", settings.look);
    mp_set_text(&w, "lookCollection", settings.look_collection);
    mp_set_texts(&w, "lookObjects", settings.look_objects);
    mp_set_text(&w, "name", settings.name);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_text(&w, "origin", settings.origin);
    mp_set_vector(&w, "position", settings.position);
    mp_set_number(&w, "rate", settings.rate);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_flag(&w, "showEmitter", settings.show_emitter);
    mp_set_number(&w, "size", settings.size);
    mp_set_json(&w, "sizeOverLife", settings.size_over_life);
    mp_set_number(&w, "sizeVariation", settings.size_variation);
    mp_set_number(&w, "speed", settings.speed);
    mp_set_number(&w, "speedVariation", settings.speed_variation);
    mp_set_number(&w, "spreadDegrees", settings.spread_degrees);
    mp_set_integer(&w, "startFrame", settings.start_frame);
    mp_set_text(&w, "starter", settings.starter);
    mp_set_integer(&w, "substeps", settings.substeps);
    mp_set_number(&w, "turn", settings.turn);
    mp_set_number(&w, "turnVariation", settings.turn_variation);
    return mp_tool(scene, "object_particles", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: add, update, remove, list. */
    mp_texts affects; /* What it moves. Default all of them. */
    mp_vector direction; /* add: the way wind blows, or the axis that a vortex turns about, counterclockwise seen from its tip. By default wind blows along -Z and a vortex stands upright. */
    mp_number falloff; /* How it fades toward the radius, 0 to 10. 0 is even all the way. */
    const char *force; /* Name or UUID of the force object. Required for update and remove. */
    mp_flag keep_object; /* remove: true leaves a plain empty object. Default false. */
    const char *kind; /* Required for add. One of: wind, vortex, attraction, turbulence. */
    const char *name; /* add: name of the new object. By default the kind. */
    const char *near; /* add: name or UUID of a mesh object to place the force beside, instead of position. Wind then blows toward it along +X. */
    mp_vector position; /* add: world position. Default [0, 1, 0]. */
    const char *radius; /* JSON. Meters. Nothing is felt further away. null or 0 has no end. null clears it. */
    mp_integer seed; /* Turbulence: another seed gives other swirls. */
    mp_number strength; /* Meters per second of moving air. For attraction, meters per second squared. */
    mp_number swirl_size; /* Turbulence: meters across one swirl. */
} mp_tool_force_field_settings;
/* Forces that move particles, falling bodies, cloth and soft bodies. wind blows one way. vortex spins the air about its axis. attraction pulls toward it, or pushes away with a negative strength. turbulence swirls. Each force is an empty object, so move or turn it with the ordinary object tools. add, update, remove or list. update changes only what you pass, and with a kind it also turns a plain empty object into a force. */
static inline mp_tool_reply mp_tool_force_field(mp_scene *scene, mp_tool_force_field_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_texts(&w, "affects", settings.affects);
    mp_set_vector(&w, "direction", settings.direction);
    mp_set_number(&w, "falloff", settings.falloff);
    mp_set_text(&w, "force", settings.force);
    mp_set_flag(&w, "keepObject", settings.keep_object);
    mp_set_text(&w, "kind", settings.kind);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "near", settings.near);
    mp_set_vector(&w, "position", settings.position);
    mp_set_json(&w, "radius", settings.radius);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_number(&w, "strength", settings.strength);
    mp_set_number(&w, "swirlSize", settings.swirl_size);
    return mp_tool(scene, "force_field", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: run, strength, mass, restore, select, inspect. */
    mp_vector focus; /* World position that gets the smallest pieces. By default they are all about the same size. */
    mp_number focus_strength; /* 0 is even, 1 puts most pieces at the focus. Default 0.7. */
    mp_flag hold; /* Pieces stay together until something hits them or a strong force breaks them apart. Default true. */
    const char *inside_material; /* Material name or UUID for the broken faces. By default a new one. */
    mp_number mass; /* Kilograms of all pieces together. By default the mass of the object, or its volume times 2400 kg per cubic meter when that is the usual 1 kg or it has no physics. A heavier object does not break sooner, because its bonds grow along. */
    const char *object; /* Name or UUID. For run the mesh to break. For strength, mass, restore and select one of the pieces, or the hidden original. */
    mp_integer pieces; /* 2 to 500. Default 20. */
    mp_integer seed; /* Another seed breaks along other lines. */
    mp_number strength; /* How much pull holds, in newtons per square meter. 10000 is like dry sand, 100000 (the default, or more if the object needs more to stand) breaks when it lands, 1000000 is like weak mortar, and 100000000 hardly breaks at all. It is adjusted to the size of the object, so that the same number feels the same on a cup and on a statue. */
} mp_tool_object_shatter_settings;
/* Break a closed mesh object into solid pieces that are ready for physics_simulate. run adds the pieces, hides the original and selects the pieces, in one undo step. strength changes how firmly the pieces of a shattered object hold together. mass changes what all pieces weigh together. restore puts them back together: it deletes the pieces and brings the original back as it was, in one undo step. select selects the pieces. inspect lists the shattered objects. Without a strength, run picks one with which the object can stand. When a strength is too low to carry the object's own weight, the reply has a warning, and neededStrength with a strength that is enough. On failure nothing changes. */
static inline mp_tool_reply mp_tool_object_shatter(mp_scene *scene, mp_tool_object_shatter_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_vector(&w, "focus", settings.focus);
    mp_set_number(&w, "focusStrength", settings.focus_strength);
    mp_set_flag(&w, "hold", settings.hold);
    mp_set_text(&w, "insideMaterial", settings.inside_material);
    mp_set_number(&w, "mass", settings.mass);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "pieces", settings.pieces);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_number(&w, "strength", settings.strength);
    return mp_tool(scene, "object_shatter", mp_end(&w));
}

typedef struct {
    const char *kind; /* Required. rain, snow, or storm for heavy rain in strong wind. stop brings back fair weather. inspect only reports it. One of: rain, snow, storm, stop, inspect. */
    const char *amount; /* JSON. How much falls: light, medium, heavy, or a number from 0 to 1. The default is medium. */
    mp_number scene_scale; /* How large the scene is built. 1 is real size, 0.1 a model a tenth as large. Chosen from the scene when left out. */
    mp_flag wet_ground; /* Darker, shinier ground with puddles wherever rain gets to. On for rain. No material is changed. */
    const char *wind; /* JSON. How strong the wind is: none, light, fresh, strong, or meters per second from 0 to 40. The default is light. */
    const char *wind_direction; /* JSON. Where the wind blows to, as the camera sees it, or degrees clockwise from -Z seen from above, 0 to 360. The default is right. */
} mp_tool_weather_settings;
/* Make it rain or snow over the whole scene, in the live view, pictures and movies. Only kind is needed. It stays outside of roofs and windows, follows the camera, and rain leaves the street wet and shiny. Call it again to change the weather, or with stop to end it. Nothing has to be simulated. */
static inline mp_tool_reply mp_tool_weather(mp_scene *scene, mp_tool_weather_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "kind", settings.kind);
    mp_set_json(&w, "amount", settings.amount);
    mp_set_number(&w, "sceneScale", settings.scene_scale);
    mp_set_flag(&w, "wetGround", settings.wet_ground);
    mp_set_json(&w, "wind", settings.wind);
    mp_set_json(&w, "windDirection", settings.wind_direction);
    return mp_tool(scene, "weather", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. set changes the light. inspect only reports it. One of: set, inspect. */
    const char *light; /* Required. Light name or UUID. */
    mp_flag casts_shadows; /* Whether objects block this light. */
    mp_vector color; /* Linear RGB color. The temperature multiplies it. */
    mp_texts except_objects; /* The light falls on everything but these. An empty list means everything. */
    mp_number exposure; /* Stops, -20 to 20. Each step up doubles the light. */
    const char *group; /* JSON. Name shared by lights that are mixed together after rendering. null leaves the group. null clears it. */
    mp_number height; /* Height of an area light in meters. */
    mp_number inner_cone; /* Half angle in degrees where a spot light starts to fade. */
    mp_number intensity; /* Strength before exposure. 0 or more. */
    mp_texts only_objects; /* The light falls on these objects only. An empty list means none. */
    mp_number outer_cone; /* Half angle in degrees where a spot light ends, up to 90. */
    const char *outline; /* Outline of an area light. One of: rectangle, ellipse. */
    const char *picture_path; /* Path to a PNG, JPEG, HEIC or TIFF file. A spot light projects it and an area light glows with it. */
    const char *profile; /* JSON. How a real lamp spreads its light: Pin Spot, Downlight, Scalloped, Wide Batwing, Up and Down, Wall Washer. For point, spot and area lights. null shines evenly again. null clears it. */
    const char *profile_path; /* Path to an .ies file from a lamp maker, instead of profile. */
    mp_number size; /* Diameter of a point or spot light in meters. Larger gives softer shadows. A bulb is 0.06, a paper lantern 0.4. 0 is hard. */
    mp_number sun_angle; /* Width of a sun in the sky in degrees, 0 to 90. The real sun is 0.53. Haze is about 5. 0 is hard. */
    const char *temperature; /* JSON. Color temperature, 1700 to 20000 K. Candle 1900, bulb 2700, daylight 6500, shade 8000. null uses the color alone. null clears it. */
    mp_number width; /* Width of an area light in meters. */
} mp_tool_light_edit_settings;
/* Shape one light, or inspect it: soft or hard shadows, warm or cool color, brightness, and which objects it falls on. Only what you pass changes. */
static inline mp_tool_reply mp_tool_light_edit(mp_scene *scene, mp_tool_light_edit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "light", settings.light);
    mp_set_flag(&w, "castsShadows", settings.casts_shadows);
    mp_set_vector(&w, "color", settings.color);
    mp_set_texts(&w, "exceptObjects", settings.except_objects);
    mp_set_number(&w, "exposure", settings.exposure);
    mp_set_json(&w, "group", settings.group);
    mp_set_number(&w, "height", settings.height);
    mp_set_number(&w, "innerCone", settings.inner_cone);
    mp_set_number(&w, "intensity", settings.intensity);
    mp_set_texts(&w, "onlyObjects", settings.only_objects);
    mp_set_number(&w, "outerCone", settings.outer_cone);
    mp_set_text(&w, "outline", settings.outline);
    mp_set_text(&w, "picturePath", settings.picture_path);
    mp_set_json(&w, "profile", settings.profile);
    mp_set_text(&w, "profilePath", settings.profile_path);
    mp_set_number(&w, "size", settings.size);
    mp_set_number(&w, "sunAngle", settings.sun_angle);
    mp_set_json(&w, "temperature", settings.temperature);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "light_edit", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. set uses this sky. remove goes back to the preset sky. inspect only reports it. One of: set, remove, inspect. */
    mp_number azimuth; /* Direction of the sun in degrees clockwise from north. 90 is east, 270 is west. */
    const char *date; /* Date there, as YYYY-MM-DD. */
    mp_number elevation; /* Sun height in degrees above the horizon, -90 to 90. Golden hour is about 5, dusk -4. Use with or without azimuth. */
    mp_number haze; /* 0 is mountain air, 1 a milky summer day. The default is 0.25. */
    mp_number latitude; /* Place in degrees, positive to the north. Use with longitude, utcOffset, date and time. */
    mp_number longitude; /* Place in degrees, positive to the east. */
    mp_number north; /* Turns north clockwise from -Z, in degrees. East is +X at 0. */
    mp_flag stars; /* Stars, a full moon across from the sun, and blue moonlight at night. Comes on by itself when the sun goes from day to below -4 degrees. */
    const char *sun_light; /* JSON. Sun light that follows the sky. Without it, one is chosen or added the first time. null lets the light go. null clears it. */
    const char *time; /* Time on clocks there, as HH:MM from 00:00 to 23:59. */
    mp_number utc_offset; /* Hours that clocks there are ahead of UTC, with daylight saving time. */
} mp_tool_sky_edit_settings;
/* Light the scene with a real sun and clear sky, set by angle or by place, date and time. Use it for sunsets, noon or a real location. The sun light and the sky move together. */
static inline mp_tool_reply mp_tool_sky_edit(mp_scene *scene, mp_tool_sky_edit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_number(&w, "azimuth", settings.azimuth);
    mp_set_text(&w, "date", settings.date);
    mp_set_number(&w, "elevation", settings.elevation);
    mp_set_number(&w, "haze", settings.haze);
    mp_set_number(&w, "latitude", settings.latitude);
    mp_set_number(&w, "longitude", settings.longitude);
    mp_set_number(&w, "north", settings.north);
    mp_set_flag(&w, "stars", settings.stars);
    mp_set_json(&w, "sunLight", settings.sun_light);
    mp_set_text(&w, "time", settings.time);
    mp_set_number(&w, "utcOffset", settings.utc_offset);
    return mp_tool(scene, "sky_edit", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. inspect lists groups. groupEach gives each ungrouped visible light its own group. picture renders the mix. apply gives the lights in the scene the strength and color of the mix, as one undo step. One of: inspect, groupEach, picture, apply. */
    const char *camera; /* Camera name or UUID. The shot camera by default. */
    mp_integer frame; /* Frame. The first by default. */
    mp_integer height; /* Height in pixels. */
    mp_flag include_image; /* Return the picture in the reply too. */
    const char *mixes; /* JSON. Changes, one for each group. Groups that are left out stay as they are. */
    const char *output_path; /* Path of a .png or .exr file for the picture. An .exr also holds each light group. */
    mp_integer samples; /* Samples for each pixel, 1 to 4096. More gives less grain. */
    mp_integer width; /* Width in pixels. */
} mp_tool_light_mix_settings;
/* Change the strength and color of light groups in a finished ray traced picture without rendering it again. Use groupEach to set up individual controls. The next mix of the same picture is quick. */
static inline mp_tool_reply mp_tool_light_mix(mp_scene *scene, mp_tool_light_mix_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "camera", settings.camera);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_integer(&w, "height", settings.height);
    mp_set_flag(&w, "includeImage", settings.include_image);
    mp_set_json(&w, "mixes", settings.mixes);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_integer(&w, "samples", settings.samples);
    mp_set_integer(&w, "width", settings.width);
    return mp_tool(scene, "light_mix", mp_end(&w));
}

typedef struct {
    const char *camera; /* Camera name or UUID. The shot camera by default. */
    mp_integer frame; /* Frame. The first by default. */
    mp_integer height; /* Height in pixels. */
    mp_flag include_images; /* Return the layers as pictures in the reply too, in the order of the reply. Name a few layers to keep it short. */
    mp_texts layers; /* Layers to save or return. All by default. matte, reflections, throughGlass, glow and fog add up to the picture. */
    const char *output_directory; /* Folder for the picture and each layer as PNG files, to look at. Layers without light are left out. */
    const char *output_path; /* Path of an .exr file that holds the picture and the layers in full range, for compositing. */
    mp_integer samples; /* Samples for each pixel, 1 to 4096. More gives less grain. */
    mp_integer width; /* Width in pixels. The layers fit up to 4096 by 2160. */
} mp_tool_light_layers_settings;
/* Render a ray traced picture and split its light into layers for compositing: matte light, reflections, light through glass, glow, fog, direct light, bounced light and shadow. The reply says how much light each one holds. */
static inline mp_tool_reply mp_tool_light_layers(mp_scene *scene, mp_tool_light_layers_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "camera", settings.camera);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_integer(&w, "height", settings.height);
    mp_set_flag(&w, "includeImages", settings.include_images);
    mp_set_texts(&w, "layers", settings.layers);
    mp_set_text(&w, "outputDirectory", settings.output_directory);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_integer(&w, "samples", settings.samples);
    mp_set_integer(&w, "width", settings.width);
    return mp_tool(scene, "light_layers", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: add, update, remove, inspect. */
    mp_number anisotropy; /* Where light scatters to: 1 straight on, 0 everywhere, -1 back. -0.95 to 0.95. */
    mp_number buoyancy; /* How fast the hottest gas speeds up, meters per second squared. */
    mp_number burn; /* Fuel burnt per second. */
    mp_integer cells; /* Cells along the longest side, 8 to 256, with at most 2097152 cells in all. Default 64. Use this or detail. inspect tells the largestCells of the box. */
    mp_vector color; /* Linear red, green and blue from 0 to 1. The share of light that scatters on. */
    mp_number cooling; /* Share of heat lost per second. */
    mp_number density; /* Light removed per meter where the baked density is 1, or everywhere in fog. 0 to 1000. */
    const char *detail; /* Smoke and fire: chooses the cells. draft 32, normal 64, fine 128 or fewer if the box cannot hold them. finest is as many as the box can hold. One of: draft, normal, fine, finest. */
    mp_vector drift; /* Fog: how the noise moves, meters per second. */
    mp_number edge; /* Fog: share of the box over which it fades in from its sides, 0 to 1. */
    const char *emitters; /* JSON. Smoke and fire: up to 16 mesh objects that give off gas, as names or as objects with settings. Replaces the present list. A listed object keeps the settings you leave out. */
    mp_integer end_frame; /* Last baked frame. Default 119. At most 2000 frames. */
    mp_number fade; /* Share of smoke that disappears per second. */
    const char *falloff; /* Fog: the same everywhere, or thinner higher up. One of: uniform, height. */
    mp_number firelight; /* Fire: how strongly the flames light what is around them, 0 to 3. New fires have 1, which looks natural. The flames themselves look the same at any value. At 0 only Realistic rendering lights the surroundings, and faintly. */
    mp_flag fit; /* add: true places and sizes the box as Add does in the app. Smoke and fire fit around the emitters, or get a small source that pictures do not show when you name none. Fog fills the scene. Leave out position and size. */
    mp_number flame_detail; /* Fire: fine tongues of flame that are added when it is drawn, 0 to 1. Default 0.55. They are not part of the simulation. 0 shows only the simulation. */
    mp_number glow; /* Brightness of flames. 0 is dark. */
    mp_number height; /* Fog with height falloff: meters over which it thins to about a third. */
    mp_texts keep; /* update with size: sides that stay where they are, such as [bottom], as when a dot on the box is dragged. Objects parented to the box keep their place too. Without it the box grows around its middle. */
    const char *kind; /* Required for add. Changing it on update keeps the box, and between smoke and fire also the emitters, obstacles, frames and cells. One of: smoke, fire, fog. */
    const char *name; /* add: name of the new object. By default the kind, numbered when taken. */
    mp_number noise; /* Fog: how much noise thins it, 0 to 1. */
    mp_number noise_size; /* Fog: size of its patches in meters. */
    const char *object; /* Volume object name or UUID. Required for update and remove. */
    const char *obstacles; /* JSON. Smoke and fire: up to 16 mesh objects that gas flows around, as names or as objects with settings. Replaces the present list. A listed object keeps the settings you leave out. */
    mp_texts open_sides; /* Sides of the box that gas leaves through. */
    mp_vector position; /* Middle of the box, relative to its parent. By default add stands the box on the ground at the origin. */
    mp_integer seed; /* Another number gives other whirls or patches. */
    mp_vector size; /* Sides of the box in meters, each 0.1 to 100. Default [2.5, 3, 2.5], or [2, 3, 2] for fog. A box that would hold too many cells gets fewer, unless you pass cells. */
    mp_integer start_frame; /* First baked frame. Default 0. */
    mp_number swirl; /* Keeps small whirls alive, 0 to 10. */
    mp_number temperature; /* Color of the hottest flames in kelvin, 500 to 20000. */
    mp_number turbulence; /* Strength of random pushes, meters per second squared. */
    mp_number weight; /* How fast smoke of density 1 pulls itself down, meters per second squared. */
} mp_tool_scene_volume_settings;
/* Smoke, fire and fog in a box. add makes a new object. update changes only what you pass. remove deletes the object. inspect reports settings, bake status, size estimate and problems, by default for every volume. Fog shows at once. Smoke and fire need at least one mesh emitter and volume_bake. density, color, anisotropy, glow, temperature, flameDetail and firelight never need a new bake. A new fire lights its surroundings by itself, so it needs no lamp. */
static inline mp_tool_reply mp_tool_scene_volume(mp_scene *scene, mp_tool_scene_volume_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_number(&w, "anisotropy", settings.anisotropy);
    mp_set_number(&w, "buoyancy", settings.buoyancy);
    mp_set_number(&w, "burn", settings.burn);
    mp_set_integer(&w, "cells", settings.cells);
    mp_set_vector(&w, "color", settings.color);
    mp_set_number(&w, "cooling", settings.cooling);
    mp_set_number(&w, "density", settings.density);
    mp_set_text(&w, "detail", settings.detail);
    mp_set_vector(&w, "drift", settings.drift);
    mp_set_number(&w, "edge", settings.edge);
    mp_set_json(&w, "emitters", settings.emitters);
    mp_set_integer(&w, "endFrame", settings.end_frame);
    mp_set_number(&w, "fade", settings.fade);
    mp_set_text(&w, "falloff", settings.falloff);
    mp_set_number(&w, "firelight", settings.firelight);
    mp_set_flag(&w, "fit", settings.fit);
    mp_set_number(&w, "flameDetail", settings.flame_detail);
    mp_set_number(&w, "glow", settings.glow);
    mp_set_number(&w, "height", settings.height);
    mp_set_texts(&w, "keep", settings.keep);
    mp_set_text(&w, "kind", settings.kind);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "noise", settings.noise);
    mp_set_number(&w, "noiseSize", settings.noise_size);
    mp_set_text(&w, "object", settings.object);
    mp_set_json(&w, "obstacles", settings.obstacles);
    mp_set_texts(&w, "openSides", settings.open_sides);
    mp_set_vector(&w, "position", settings.position);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_vector(&w, "size", settings.size);
    mp_set_integer(&w, "startFrame", settings.start_frame);
    mp_set_number(&w, "swirl", settings.swirl);
    mp_set_number(&w, "temperature", settings.temperature);
    mp_set_number(&w, "turbulence", settings.turbulence);
    mp_set_number(&w, "weight", settings.weight);
    return mp_tool(scene, "scene_volume", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: run, cancel, clear, status. */
    const char *object; /* Required. Smoke or fire object, by name or UUID. */
    mp_flag wait; /* run: false answers at once and bakes in the background. If the document changes meanwhile, the bake is kept and shows as outOfDate. Default true. */
} mp_tool_volume_bake_settings;
/* Bake smoke or fire made with scene_volume. run solves every frame and stores the result in the project in one undo step. By default run answers when the bake is stored. With wait false it answers at once and bakes on: status then shows running with its progress, and failure if it stored nothing. cancel stops a bake that you started and changes nothing. The person sees a running bake and can cancel it too. If they pause you, a finished bake waits with waitsForPerson true and is stored when you may build again. One bake runs at a time. clear takes the baked frames out. status tells whether the bake is current and what a new one may take. One bake may take 480 MB and all bakes of a project 1 GB. estimate names the limit that applies: limitedBy is bake or project. On failure nothing changes. */
static inline mp_tool_reply mp_tool_volume_bake(mp_scene *scene, mp_tool_volume_bake_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "wait", settings.wait);
    return mp_tool(scene, "volume_bake", mp_end(&w));
}

typedef struct {
    mp_texts objects; /* Required. One smoke or fire object, or one or more meshes that become a single fog. */
    mp_integer detail; /* Cells along the longest side, 16 to 160. Default 80 for a mesh and 96 for fog. */
    mp_integer frame; /* Scene frame to use. Default 0, or the last baked frame of smoke and fire. */
    mp_flag hide_source; /* Hide the original (default true). */
    mp_number keep; /* Smoke and fire: share that ends up inside the mesh, 0.05 to 0.995. Default 0.85. More takes in thin wisps. */
    mp_integer smoothing; /* Smoke and fire: how often it is softened first, 0 to 12. Default 2. */
    mp_number softness; /* Meshes: 0 is a crisp outline and 1 a soft cloud. Default 0.3. */
} mp_tool_volume_convert_settings;
/* Turn baked smoke or fire at one frame into a closed mesh, or meshes into fog of the same shape. The original stays, hidden. Change the look of the fog with scene_volume. */
static inline mp_tool_reply mp_tool_volume_convert(mp_scene *scene, mp_tool_volume_convert_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_integer(&w, "detail", settings.detail);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_flag(&w, "hideSource", settings.hide_source);
    mp_set_number(&w, "keep", settings.keep);
    mp_set_integer(&w, "smoothing", settings.smoothing);
    mp_set_number(&w, "softness", settings.softness);
    return mp_tool(scene, "volume_convert", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. set changes the camera. inspect only reports it. One of: set, inspect. */
    const char *camera; /* Required. Camera name or UUID. */
    mp_flag blur; /* Blur what is out of focus. Shows in Realistic pictures. */
    mp_number f_stop; /* 0.1 to 1024. Smaller blurs more. Portraits use about 1.8. */
    mp_number focal_length; /* Lens in millimeters. Switches a camera without perspective to one with perspective. */
    mp_number focus_distance; /* Meters in front of the camera, at least 0.05. Do not combine with focusObject or focusPoint. */
    const char *focus_object; /* JSON. Object name or UUID that stays sharp as it moves. null keeps the present distance. null clears it. */
    mp_vector focus_point; /* A world position to keep sharp. With focusObject the point moves with that object. */
    mp_texts guides; /* Lines in the camera view. Replaces the present ones. They never show in renders. */
    mp_flag move_with_view; /* The camera follows orbiting and panning while the app looks through it. */
    const char *sensor_fit; /* The side of the picture that the sensor spans. automatic is the longer side. One of: automatic, horizontal, vertical. */
    mp_number sensor_height; /* Sensor height in millimeters, 1 to 1000. Full frame is 24. */
    mp_number sensor_width; /* Sensor width in millimeters, 1 to 1000. Full frame is 36. */
    mp_number shift_right; /* Lens shift, as a part of the side that the sensor spans. -10 to 10. */
    mp_number shift_up; /* Lens shift upward. Keeps tall buildings upright. -10 to 10. */
    mp_number squeeze; /* Squeeze of a wide-screen (anamorphic) lens, 0.1 to 10. 2 shows twice the width of the sensor. 1 is an ordinary lens. */
} mp_tool_camera_edit_settings;
/* Change one camera's lens, sensor, focus or guides, or inspect it. Use it to frame a shot or blur a background. Only what you pass changes. */
static inline mp_tool_reply mp_tool_camera_edit(mp_scene *scene, mp_tool_camera_edit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "camera", settings.camera);
    mp_set_flag(&w, "blur", settings.blur);
    mp_set_number(&w, "fStop", settings.f_stop);
    mp_set_number(&w, "focalLength", settings.focal_length);
    mp_set_number(&w, "focusDistance", settings.focus_distance);
    mp_set_json(&w, "focusObject", settings.focus_object);
    mp_set_vector(&w, "focusPoint", settings.focus_point);
    mp_set_texts(&w, "guides", settings.guides);
    mp_set_flag(&w, "moveWithView", settings.move_with_view);
    mp_set_text(&w, "sensorFit", settings.sensor_fit);
    mp_set_number(&w, "sensorHeight", settings.sensor_height);
    mp_set_number(&w, "sensorWidth", settings.sensor_width);
    mp_set_number(&w, "shiftRight", settings.shift_right);
    mp_set_number(&w, "shiftUp", settings.shift_up);
    mp_set_number(&w, "squeeze", settings.squeeze);
    return mp_tool(scene, "camera_edit", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. move_points shapes the key. mirror makes the other side, as Smile Right from Smile Left. build_on makes it add only its difference from another key. solo shows it alone. limit lets it work in one area only. One of: move_points, rename, reorder, duplicate, mute, solo, range, mirror, blend, build_on, limit, copy, clear, remove. */
    const char *object; /* Required. Mesh object name or UUID. */
    const char *shape_key; /* Required. Shape key name or UUID. */
    mp_number amount; /* Share to blend. Default 1. */
    mp_vector center; /* For move_points without points, or limit without group: middle of the area, in the object's space. */
    const char *group; /* For limit: name or UUID of the vertex group where the key works. Its weights set the soft edge. */
    mp_flag inverted; /* For limit: true to work everywhere but in the area. Default false. */
    mp_number maximum; /* Highest weight for range, up to 10. Default: as it is. */
    mp_number minimum; /* Lowest weight for range, from -10. Default: as it is. */
    const char *name; /* New name for rename. */
    mp_vector offset; /* How far the middle of the area moves. */
    mp_flag on; /* For mute, solo and limit. Default true. With limit, false lets the key work everywhere again. */
    const char *other; /* Other shape key for build_on and blend. Leave out for the base shape. */
    mp_integer place; /* Position in the list for reorder, from 0. */
    const char *points; /* JSON. For move_points: offsets by vertex ID, as {"12": [0, 0.1, 0]}. */
    mp_number radius; /* Size of that area. It fades out toward its edge. limit makes a vertex group from it. */
    mp_texts targets; /* Objects that get the key with copy. They need the same points. */
} mp_tool_shape_key_edit_settings;
/* Change one shape key of a mesh, such as a smile. The base shape stays as it is, except when you blend into it. Make keys with shape_key_add. */
static inline mp_tool_reply mp_tool_shape_key_edit(mp_scene *scene, mp_tool_shape_key_edit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "shapeKey", settings.shape_key);
    mp_set_number(&w, "amount", settings.amount);
    mp_set_vector(&w, "center", settings.center);
    mp_set_text(&w, "group", settings.group);
    mp_set_flag(&w, "inverted", settings.inverted);
    mp_set_number(&w, "maximum", settings.maximum);
    mp_set_number(&w, "minimum", settings.minimum);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "offset", settings.offset);
    mp_set_flag(&w, "on", settings.on);
    mp_set_text(&w, "other", settings.other);
    mp_set_integer(&w, "place", settings.place);
    mp_set_json(&w, "points", settings.points);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_texts(&w, "targets", settings.targets);
    return mp_tool(scene, "shape_key_edit", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. add makes sliders for keys that have none. blink turns automatic blinking on or off. glance keys approach, hold and return on a two-axis slider with no keys in this clip. Give clip, arrival frame, x and y. One of: add, move, glance, rename, place, remove, blink. */
    const char *object; /* Required. Mesh object name or UUID. */
    const char *clip; /* With move: write a keyframe into this clip. */
    mp_integer frame; /* Frame of the keyframe. Needs clip. */
    mp_flag key_only; /* With move, clip and frame, write face keys without changing the rest expression. Requires an unlayered clip and undriven slider. */
    const char *name; /* New name for rename. */
    mp_flag on; /* With blink: true to blink by itself, false to stop. */
    mp_vector position; /* New place in the object's space for place. */
    mp_texts shape_keys; /* Shape keys for add. Default all. A left and a right key share one pad. */
    const char *slider; /* Slider name or UUID. Needed for every action but add and blink. */
    mp_number x; /* Knob from -1 (left) to 1 (right) for move. Default: as it is. */
    mp_number y; /* Knob from -1 (down) to 1 (up) for move. Default: as it is. */
} mp_tool_face_slider_edit_settings;
/* Add, move, keyframe or remove the sliders beside a face, or let it blink by itself. One slider moves several shape keys. Use it to animate expressions. */
static inline mp_tool_reply mp_tool_face_slider_edit(mp_scene *scene, mp_tool_face_slider_edit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_flag(&w, "keyOnly", settings.key_only);
    mp_set_text(&w, "name", settings.name);
    mp_set_flag(&w, "on", settings.on);
    mp_set_vector(&w, "position", settings.position);
    mp_set_texts(&w, "shapeKeys", settings.shape_keys);
    mp_set_text(&w, "slider", settings.slider);
    mp_set_number(&w, "x", settings.x);
    mp_set_number(&w, "y", settings.y);
    return mp_tool(scene, "face_slider_edit", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. fill colors whole meshes or the given faces. stroke paints along points on the surface. inspect reports the layers and the most common colors. One of: fill, stroke, inspect. */
    mp_texts objects; /* Required. The meshes to color, in one undo step. */
    mp_vector color; /* sRGB color, each 0 to 1. Needed for fill, and for stroke unless it erases or smooths. */
    mp_integers face_i_ds; /* Color only these faces. Works with one object. */
    mp_number hardness; /* For stroke: the part of the radius at full strength, 0 to 1 (default 0.5). */
    mp_number line_weight; /* 0 to 1. Paints how heavy the ink lines of an anime look are, in place of a color: 1 leaves them alone, 0 takes them away. The surface keeps its color. */
    mp_flag mirror; /* For stroke: paint the other side too, across the object's X axis (default false). */
    const char *mode; /* For stroke: paint puts down color, erase brings the plain material back, smooth blends neighbors (default paint). One of: paint, erase, smooth. */
    const char *palette_color; /* Name of a color of the project palette, in place of color. The paint then follows the palette and its looks. */
    mp_vectors points; /* For stroke: 1 to 4096 points in meters, in order. */
    mp_number radius; /* For stroke: brush radius in meters. */
    mp_number strength; /* For stroke: 0 to 1 (default 1). */
    mp_flag whole_faces; /* For stroke: give each face one flat color, the usual low-poly look (default false). */
} mp_tool_mesh_paint_colors_settings;
/* Color meshes on their points or faces, without images or UV maps. Use it for low-poly game models. The first paint moves the plain color of the material into the mesh and turns the material white, so the shape looks the same and new paint has exactly the given color. Shapes that share the material keep theirs. A picture or pattern on the material goes on tinting the paint, and the answer says so. Colors export to GLB and FBX. For detail finer than the faces, paint images with the paint tools. */
static inline mp_tool_reply mp_tool_mesh_paint_colors(mp_scene *scene, mp_tool_mesh_paint_colors_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_vector(&w, "color", settings.color);
    mp_set_integers(&w, "faceIDs", settings.face_i_ds);
    mp_set_number(&w, "hardness", settings.hardness);
    mp_set_number(&w, "lineWeight", settings.line_weight);
    mp_set_flag(&w, "mirror", settings.mirror);
    mp_set_text(&w, "mode", settings.mode);
    mp_set_text(&w, "paletteColor", settings.palette_color);
    mp_set_vectors(&w, "points", settings.points);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_number(&w, "strength", settings.strength);
    mp_set_flag(&w, "wholeFaces", settings.whole_faces);
    return mp_tool(scene, "mesh_paint_colors", mp_end(&w));
}

typedef struct {
    const char *path; /* Required. Path to the local .blend file to inspect. */
} mp_tool_inspect_blend_settings;
/* Inspect a local Blender project. Returns its sourceSHA256, resources, editable controls and conversionLosses. Leaves the open scene unchanged. Embedded code stays inert and linked libraries stay closed. */
static inline mp_tool_reply mp_tool_inspect_blend(mp_scene *scene, mp_tool_inspect_blend_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "path", settings.path);
    return mp_tool(scene, "inspect_blend", mp_end(&w));
}

typedef struct {
    const char *destination; /* Required. Path for a new .macpoly project. Existing files are refused. */
    const char *path; /* Required. Path to the local .blend file. */
    mp_flag accept_losses; /* Accept reviewed conversion losses (default false). Required for library access. */
    const char *library_root; /* Optional authorized folder containing the project and direct linked Blender libraries. Omit to leave libraries closed. */
} mp_tool_convert_blend_settings;
/* Convert a local Blender project to a new .macpoly copy. Review conversionLosses with inspect_blend first. Returns the source inventory and leaves the open scene unchanged. Embedded code stays inert. */
static inline mp_tool_reply mp_tool_convert_blend(mp_scene *scene, mp_tool_convert_blend_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "destination", settings.destination);
    mp_set_text(&w, "path", settings.path);
    mp_set_flag(&w, "acceptLosses", settings.accept_losses);
    mp_set_text(&w, "libraryRoot", settings.library_root);
    return mp_tool(scene, "convert_blend", mp_end(&w));
}

typedef struct {
    mp_texts paths; /* Required. Files to read, at most 64. */
    const char *action; /* Default import. inspect reads the files and changes nothing. One of: import, inspect. */
    mp_flag add_new; /* With earlier replace, also add objects that only the file has now (default true). */
    const char *alembic_unit; /* What one unit of an Alembic file is (default meters). One of: meters, centimeters, millimeters. */
    const char *earlier; /* What to do when a file was imported before: add another copy (default), or replace the earlier import. replace fails when there is none. Characters keep moves made in the scene, fitted to the new body. Shape keys keep their sliders, and clothes and hair from MacPoly are fitted again. One of: add, replace. */
    const char *edited_here; /* With earlier replace, for shapes that were changed in the scene since the import: ask fails and names them (default), keep leaves them, replace takes the shape from the file. One of: ask, keep, replace. */
    mp_flag replace_scene; /* Replace the current document instead of adding to it (default false). */
    const char *root; /* Folder that linked images and layers may be read from. */
    mp_flag static_only; /* Leave out skeletons, shape keys and all motion (default false). */
    const char *versions; /* JSON. Versions to use, by the id that inspect reports, such as {"/Car{color}": "red"}. */
} mp_tool_import_scene_settings;
/* Import one or more scene files of any supported kind (.fbx, .usdz, .usd, .usda, .usdc, .glb, .gltf, .abc, .obj, .stl, .ply) the way the app's import window does: characters, animation, moving points, cameras, lights and materials. All files join the scene in one undo step. An animated file sets the timeline when the scene had no animation. Use action inspect first to see in plain words what comes in, what changes or stays behind, and which versions (USD variants) a file offers. inspect also says when the scene has an earlier import of the file. With earlier set to replace, the changed file takes its place: shapes come from the file, while names, places, materials, modifiers, collision and motion stay as they are in the scene. */
static inline mp_tool_reply mp_tool_import_scene(mp_scene *scene, mp_tool_import_scene_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "paths", settings.paths);
    mp_set_text(&w, "action", settings.action);
    mp_set_flag(&w, "addNew", settings.add_new);
    mp_set_text(&w, "alembicUnit", settings.alembic_unit);
    mp_set_text(&w, "earlier", settings.earlier);
    mp_set_text(&w, "editedHere", settings.edited_here);
    mp_set_flag(&w, "replaceScene", settings.replace_scene);
    mp_set_text(&w, "root", settings.root);
    mp_set_flag(&w, "staticOnly", settings.static_only);
    mp_set_json(&w, "versions", settings.versions);
    return mp_tool(scene, "import_scene", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation One of: record, open, save, set, remove, inspect. */
    const char *object; /* Required. Mesh object name or UUID. */
    mp_number delay; /* Seconds before the motion starts. */
    mp_integer end_frame; /* Last frame to record or save. Default: end of the active clip. */
    const char *path; /* The .pc2 or .mdd file for open and save. save does not replace a file. */
    mp_flag playing; /* Whether the motion plays. */
    mp_flag repeats; /* Start again at the end. */
    mp_number speed; /* 0.001 to 1000. */
    mp_integer start_frame; /* First frame to record or save. Default: start of the active clip. */
    const char *up_axis; /* Which way is up in the file (default automatic for open, y for save). One of: automatic, y, z. */
} mp_tool_motion_cache_settings;
/* Motion stored point by point on a mesh object. record stores how bones, shape keys and physics move it. open plays a PC2 or MDD file made from the same mesh. save writes its motion to a PC2 or MDD file. set changes speed, start, repeating or whether it plays. remove takes it off. inspect reports it. While it plays, it takes the place of bones and shape keys. */
static inline mp_tool_reply mp_tool_motion_cache(mp_scene *scene, mp_tool_motion_cache_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "delay", settings.delay);
    mp_set_integer(&w, "endFrame", settings.end_frame);
    mp_set_text(&w, "path", settings.path);
    mp_set_flag(&w, "playing", settings.playing);
    mp_set_flag(&w, "repeats", settings.repeats);
    mp_set_number(&w, "speed", settings.speed);
    mp_set_integer(&w, "startFrame", settings.start_frame);
    mp_set_text(&w, "upAxis", settings.up_axis);
    return mp_tool(scene, "motion_cache", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. list and use local assets, mark or unmark project assets, onlineSearch catalogs, onlineUse downloaded assets, credits for imported models, discover across providers, planScene and buildScene. One of: list, use, mark, unmark, onlineSearch, onlineUse, credits, discover, planScene, buildScene. */
    const char *asset; /* use: name or ID from list. onlineUse: exact asset ID from onlineSearch. */
    const char *asset_type; /* onlineSearch: filter by the asset type reported by the catalog. One of: model, material, environment, character, animation, pack. */
    const char *author; /* mark: who made it. */
    const char *catalog; /* list: only this catalog and those inside it. mark: where to file it, such as Furniture/Chairs. */
    const char *category; /* onlineSearch: exact category from the catalog. */
    const char *collection; /* mark and unmark: name or ID of a collection. */
    const char *cursor; /* onlineSearch: nextCursor from the previous live Sketchfab page. */
    mp_flag download; /* onlineUse: allow downloading missing assets after checking size and license. Default false. */
    mp_flag downloaded_only; /* onlineSearch: list only models already on this Mac. */
    mp_flag frame_scene; /* buildScene: frame placed models with a new active camera. Default true. */
    const char *group; /* mark and unmark: name or ID of a node group, from geo_group_list. It then stays in the project when no object uses it. */
    const char *library; /* Project or folder on disk to look in. Leave it out for this project and the artist's own libraries. */
    const char *license; /* Filter or restrict use by license. Commercial includes CC0 and CC BY. One of: all, commercial, cc0, attribution. */
    mp_integer limit; /* onlineSearch: 1 to 50 results, default 20. */
    mp_flag live; /* onlineSearch: send search and category to Sketchfab. Default false searches local metadata only. */
    const char *material; /* mark and unmark: name or ID of a material. */
    mp_number max_size; /* onlineSearch: maximum length in meters of the model’s longest side. */
    const char *method; /* use: reuse shares what is already here, append copies everything, link keeps it connected to its project. Default reuse. One of: reuse, append, link. */
    const char *nodes; /* mark and unmark: object whose geometry nodes are meant. */
    mp_vector normal; /* use or onlineUse: direction the surface there faces. Default is up. */
    const char *object; /* use or onlineUse: mesh object that gets a material, geometry nodes, a node group or a pose. mark and unmark: the object. */
    mp_integer offset; /* onlineSearch: skip this many matches, default 0. */
    const char *pack; /* onlineSearch: exact game pack name from the packs list. */
    mp_flag picture; /* mark: true draws the picture again, also over one that the artist chose. The first mark always draws one. */
    const char *placements; /* JSON. onlineUse: place 1–16 models together instead of giving a single asset. At most 512 MiB of distinct source assets. */
    const char *plan_id; /* buildScene: reviewed plan ID from planScene with the same text and license. */
    const char *pose; /* mark and unmark: name or ID of a saved pose of an armature. */
    mp_vector position; /* use or onlineUse: point in world meters that a model stands on. Default is the middle of the ground. */
    const char *provider; /* Provider ID. Defaults to the first provider. onlineSearch lists all providers. */
    mp_integer resolution_k; /* Online texture resolution in K. Omit to use the recommended size. Only applies to assets with resolution choices. */
    const char *search; /* list or onlineSearch: match words. discover: semantic query. planScene and buildScene: same scene description in English. */
    const char *skeleton; /* onlineUse: retarget an animation to this armature. use: armature that gets a pose, by name or ID. Otherwise the one that moves object. */
    mp_integer slot; /* use or onlineUse: material slot of the object, from 0. Default 0. */
    const char *summary; /* mark: a short description. */
    mp_texts tags; /* mark: words to find it by. */
    mp_flag world; /* mark and unmark: true for the sky, light and finish of the scene. */
} mp_tool_asset_library_settings;
/* Find and place assets. Search SimReady, Poly Haven and more with discover. Preview with planScene and apply a reviewed layout with buildScene in one edit. */
static inline mp_tool_reply mp_tool_asset_library(mp_scene *scene, mp_tool_asset_library_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "asset", settings.asset);
    mp_set_text(&w, "assetType", settings.asset_type);
    mp_set_text(&w, "author", settings.author);
    mp_set_text(&w, "catalog", settings.catalog);
    mp_set_text(&w, "category", settings.category);
    mp_set_text(&w, "collection", settings.collection);
    mp_set_text(&w, "cursor", settings.cursor);
    mp_set_flag(&w, "download", settings.download);
    mp_set_flag(&w, "downloadedOnly", settings.downloaded_only);
    mp_set_flag(&w, "frameScene", settings.frame_scene);
    mp_set_text(&w, "group", settings.group);
    mp_set_text(&w, "library", settings.library);
    mp_set_text(&w, "license", settings.license);
    mp_set_integer(&w, "limit", settings.limit);
    mp_set_flag(&w, "live", settings.live);
    mp_set_text(&w, "material", settings.material);
    mp_set_number(&w, "maxSize", settings.max_size);
    mp_set_text(&w, "method", settings.method);
    mp_set_text(&w, "nodes", settings.nodes);
    mp_set_vector(&w, "normal", settings.normal);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "offset", settings.offset);
    mp_set_text(&w, "pack", settings.pack);
    mp_set_flag(&w, "picture", settings.picture);
    mp_set_json(&w, "placements", settings.placements);
    mp_set_text(&w, "planID", settings.plan_id);
    mp_set_text(&w, "pose", settings.pose);
    mp_set_vector(&w, "position", settings.position);
    mp_set_text(&w, "provider", settings.provider);
    mp_set_integer(&w, "resolutionK", settings.resolution_k);
    mp_set_text(&w, "search", settings.search);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_integer(&w, "slot", settings.slot);
    mp_set_text(&w, "summary", settings.summary);
    mp_set_texts(&w, "tags", settings.tags);
    mp_set_flag(&w, "world", settings.world);
    return mp_tool(scene, "asset_library", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. attach holds it always, detach frees it for good, pick_up and let_go add keys at 'frame', list changes nothing. Each change is one undo step. One of: attach, detach, pick_up, let_go, list. */
    const char *bone; /* attach and pick_up: name or ID of the bone, such as Hand.R. */
    const char *character; /* Name or ID of the skinned character or its armature. Needed for attach and pick_up when more than one has such a bone. list: only this one. */
    const char *clip; /* Animation name or ID. Default the active one. pick_up and let_go create one if there is none, and add a layer called Props to one made of strips. */
    mp_integer frame; /* pick_up and let_go: the frame it happens at. attach, detach and list: the pose to go by. Default 0. */
    const char *object; /* Name or ID of the object to attach. Required except for list. */
    const char *place; /* attach and pick_up: keep leaves the object where it is, bone puts its origin on the bone's head with its Y axis along the bone, hand lays its handle into the closed hand with the blade up, whatever pose shows. For hand, the object's origin should be the middle of its handle. Default keep. One of: keep, bone, hand. */
} mp_tool_object_attach_to_bone_settings;
/* Attach an object to a character's bone (sword, hat), detach it, or pick it up and let it go at a frame. Its parent rests while a bone holds it. list shows bones and what they hold. */
static inline mp_tool_reply mp_tool_object_attach_to_bone(mp_scene *scene, mp_tool_object_attach_to_bone_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "bone", settings.bone);
    mp_set_text(&w, "character", settings.character);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "place", settings.place);
    return mp_tool(scene, "object_attach_to_bone", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Name or ID of the object that the rule moves. */
    const char *bone; /* keepDistance, matchObject and moveInStepWith: name or ID of a bone of the character 'target'. */
    const char *clip; /* Animation name or ID for the pose to go by. Default the active one. */
    const char *constraint_id; /* Edit this rule instead of adding one. Settings that are left out stay. See constraint_list. */
    mp_flag enabled; /* Whether the rule is on. Default true. */
    mp_integer frame; /* The pose to go by for the distance, for followMix and for the result. Default 0. */
    mp_number gap; /* stayOnSurface: meters between the underside of the object and the surface. 0 touches (default). Things without a mesh, such as empties, are measured from their pivot. For the goal of a foot, the default lets its sole touch. */
    mp_flag goes_on; /* moveInStepWith: go on in proportion before the start and after the end. Default false, so it stops there. */
    mp_number headroom; /* stayOnSurface: surfaces higher than this above the object are passed by, such as a roof. 0 or less always takes the highest surface (default). */
    mp_number influence; /* Strength from 0 to 1. Default 1. It can have keys. */
    mp_vector largest; /* limitScale: largest scale [x, y, z]. */
    mp_flag leans; /* stayOnSurface: turn the object to the slope. Default false, but true for the goal of a foot, which then tilts with it. */
    mp_number length; /* keepDistance: meters between the two origins. Default the distance at 'frame'. */
    mp_number level; /* stayOnSurface: height of the floor without a target. For ride, also the height that its ups and downs count from. Default 0, or the height of the ankle when the goal of a foot rides. Switching the way of a foot fits 'gap' and 'level', so that it stays as high as it was. */
    const char *members; /* JSON. followMix: up to 8 things to follow together. They take the place of the parent, and the object stays where it is at 'frame'. */
    const char *result; /* JSON. moveInStepWith: what the object does in answer. */
    const char *rule; /* The kind of rule. Required for a new one. One of: keepDistance, stayOnSurface, matchObject, limitScale, followMix, moveInStepWith. */
    const char *slide; /* keepDistance: the only axis of its parent it slides along, as a piston does. none lets it move freely (default). One of: none, x, y, z. */
    mp_vector smallest; /* limitScale: smallest scale [x, y, z]. */
    const char *source; /* JSON. moveInStepWith: the movement of the target that drives it. */
    const char *target; /* What it follows: name or ID of an object, or of a character when 'bone' is given. For stayOnSurface the ground; without one it is a level floor. */
    const char *way; /* keepDistance: rod keeps it exactly (default), rope at most, bumper at least. stayOnSurface: rest stands on it (default), neverThrough is free above it, ride keeps its own ups and downs, such as steps. One of: rod, rope, bumper, rest, neverThrough, ride. */
    mp_number width; /* stayOnSurface: how wide it stands in meters. The slope is taken over this width. Default 0.1, or the length of a foot. */
} mp_tool_object_rule_set_settings;
/* Add or edit a rule that moves an object without keys: keep a distance (rod, rope, piston), stay on a surface (as the goal of a leg, it makes the foot follow the height of the ground and its slope), match another object, limit size, follow a mix, or move along with another movement (a lid opens a latch). */
static inline mp_tool_reply mp_tool_object_rule_set(mp_scene *scene, mp_tool_object_rule_set_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "bone", settings.bone);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_text(&w, "constraintID", settings.constraint_id);
    mp_set_flag(&w, "enabled", settings.enabled);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_number(&w, "gap", settings.gap);
    mp_set_flag(&w, "goesOn", settings.goes_on);
    mp_set_number(&w, "headroom", settings.headroom);
    mp_set_number(&w, "influence", settings.influence);
    mp_set_vector(&w, "largest", settings.largest);
    mp_set_flag(&w, "leans", settings.leans);
    mp_set_number(&w, "length", settings.length);
    mp_set_number(&w, "level", settings.level);
    mp_set_json(&w, "members", settings.members);
    mp_set_json(&w, "result", settings.result);
    mp_set_text(&w, "rule", settings.rule);
    mp_set_text(&w, "slide", settings.slide);
    mp_set_vector(&w, "smallest", settings.smallest);
    mp_set_json(&w, "source", settings.source);
    mp_set_text(&w, "target", settings.target);
    mp_set_text(&w, "way", settings.way);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_rule_set", mp_end(&w));
}

typedef struct {
    mp_texts objects; /* Required. Mesh objects to set up alike. */
    const char *collision; /* JSON. Collision shapes, up to 64. A box, sphere or capsule without any sizes fits the mesh and follows it when the mesh changes later. With a size, center or turn it stays as given. Replaces the present shapes, and [] removes them. For an arch, a hut or a chair use game_asset_hollow. */
    mp_number hide_below; /* Share of the screen height below which nothing is drawn. 0 never hides. Needs a level. */
    const char *levels; /* JSON. LOD1 onwards, most detailed first, up to 7. LOD0 is the object itself. Replaces the present levels, and [] removes them. A good start is [{"triangles":0.5},{"triangles":0.25},{"triangles":0.125}]. */
    mp_integer screen_pixels; /* How many pixels the longest side of the object covers on screen when it is closest, 16 to 8192. Decides how large its images need to be, see game_asset_textures. 0 goes back to the default of 1080. */
} mp_tool_game_asset_set_settings;
/* Set up detail levels (LODs) and collision shapes (colliders) of mesh objects for a game engine such as Unreal, Unity or Godot. Changes only what you pass, for all named objects in one undo step. The scene looks the same. Replies with the triangles of every level. */
static inline mp_tool_reply mp_tool_game_asset_set(mp_scene *scene, mp_tool_game_asset_set_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_json(&w, "collision", settings.collision);
    mp_set_number(&w, "hideBelow", settings.hide_below);
    mp_set_json(&w, "levels", settings.levels);
    mp_set_integer(&w, "screenPixels", settings.screen_pixels);
    return mp_tool(scene, "game_asset_set", mp_end(&w));
}

typedef struct {
    mp_texts objects; /* Required. Mesh objects whose images to bring down, each with everything below it. */
} mp_tool_game_asset_textures_settings;
/* Bring down images (textures) that are too big for the size of a game asset on screen. Halves them until they have just enough points for screenPixels of game_asset_set, so the asset looks the same at its closest and takes less graphics memory. Looks at every object that shows an image and keeps it as large as the one that needs most. Leaves painted layers, shader nodes, baked light, linked libraries and images in several tiles alone. game_asset_check lists what is too big first. One undo step. */
static inline mp_tool_reply mp_tool_game_asset_textures(mp_scene *scene, mp_tool_game_asset_textures_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "objects", settings.objects);
    return mp_tool(scene, "game_asset_textures", mp_end(&w));
}

typedef struct {
    mp_texts clips; /* Animation clips to include, such as ["Idle", "Walk"]. The first one becomes the main clip. By default all clips, and [] includes none. */
    const char *engine; /* The engine that will read the file. gltf keeps to the open glTF extensions. One of: gltf, unreal, unity, godot. */
    const char *format; /* File format. By default fbx for unreal and unity, glb for godot and gltf. One of: fbx, glb, gltf. */
    mp_texts objects; /* Objects to check, each with everything below it. By default all objects with detail levels, collision, or textures or light that were baked. */
} mp_tool_game_asset_check_settings;
/* Check game assets before export: triangles of every detail level (LOD), collision shapes, what the chosen engine will not read, what the file format would lose, whether collision, baked textures or baked light are older than the mesh (outOfDate, with the call that renews them in warnings), how much graphics memory the images take and which are too big for the size on screen (tooBig), and with an engine or format how many materials joinColors would save. Changes and writes nothing. */
static inline mp_tool_reply mp_tool_game_asset_check(mp_scene *scene, mp_tool_game_asset_check_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "clips", settings.clips);
    mp_set_text(&w, "engine", settings.engine);
    mp_set_text(&w, "format", settings.format);
    mp_set_texts(&w, "objects", settings.objects);
    return mp_tool(scene, "game_asset_check", mp_end(&w));
}

typedef struct {
    const char *engine; /* Required. The engine that will read the file. gltf keeps to the open glTF extensions. One of: gltf, unreal, unity, godot. */
    mp_texts objects; /* Required. Objects to export, each with everything below it. An empty that holds the parts makes one asset. */
    mp_flag all_or_nothing; /* Write no file when one object is refused. Default false. */
    mp_texts allow_loss; /* Losses you accept, by the codes that game_asset_check reports. */
    mp_flag at_origin; /* Put each object's pivot at the origin of its file, wherever it stands in the scene. Needs outputDirectory. Default false. */
    mp_flag blinking; /* Write the automatic blinking of characters into the clips. Use false when the game blinks the eyes itself. Default true. */
    mp_texts clips; /* Animation clips to include, such as ["Idle", "Walk"]. The first one becomes the main clip. By default all clips, and [] includes none. */
    mp_flag eight_bones; /* Write up to eight bones for each point instead of the four strongest. For GLB, glTF and FBX, and only for engines that read eight. An engine that reads four bends those points differently. Default false. */
    const char *format; /* File format. By default fbx for unreal and unity, glb for godot and gltf. One of: fbx, glb, gltf. */
    mp_integer frame; /* Freeze this frame instead of including the clips. */
    mp_flag join_colors; /* Put all plain colors into one small picture, so that they share one material and a game draws an object with fewer calls. The scene stays as it is. Glass, glow, textures and painted parts keep their own material, and FBX only joins equal roughness and metal. Objects stay separate. Default false. */
    const char *output_directory; /* Folder for one file per object. Made when it is not there. */
    const char *output_path; /* One file for all objects, ending in the format's own extension. */
    mp_flag overwrite; /* Replace files that are already there. Default false. */
    mp_flag unlit; /* Give objects with light in their points (light_bake) unlit materials, so that lamps in the engine do not light them twice. GLB and glTF only. Glowing and glass materials stay as they are. Default false. */
} mp_tool_game_asset_export_settings;
/* Export props and characters for a game engine such as Unreal, Unity or Godot, with materials, detail levels (LODs), collision, bones and clips, as FBX, GLB or glTF. Give outputDirectory for one file per object, named after it, which engines like best, or outputPath for everything in one file. An object that cannot be exported is listed in 'refused' with its reason, and the others are still written. Lights and cameras stay out unless they are below a named object. */
static inline mp_tool_reply mp_tool_game_asset_export(mp_scene *scene, mp_tool_game_asset_export_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "engine", settings.engine);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_flag(&w, "allOrNothing", settings.all_or_nothing);
    mp_set_texts(&w, "allowLoss", settings.allow_loss);
    mp_set_flag(&w, "atOrigin", settings.at_origin);
    mp_set_flag(&w, "blinking", settings.blinking);
    mp_set_texts(&w, "clips", settings.clips);
    mp_set_flag(&w, "eightBones", settings.eight_bones);
    mp_set_text(&w, "format", settings.format);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_flag(&w, "joinColors", settings.join_colors);
    mp_set_text(&w, "outputDirectory", settings.output_directory);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_flag(&w, "overwrite", settings.overwrite);
    mp_set_flag(&w, "unlit", settings.unlit);
    return mp_tool(scene, "game_asset_export", mp_end(&w));
}

typedef struct {
    mp_texts objects; /* Required. Mesh objects, each drawn on its own. */
    mp_number below; /* Share of the screen height below which the cards are shown, above 0 and below 1. Default 0.1, or less when the level before needs it. Larger values make larger images. */
    mp_integer cards; /* Upright cards, 1 to 3, each seen from both sides. Default 2. Use 1 for something flat and 3 for something round. */
    mp_flag from_above; /* Add a card for a camera that looks down. Default false. */
} mp_tool_game_asset_far_picture_settings;
/* Draw props from several sides onto a few flat cards that replace them far away (impostors, billboards). Suits trees, rocks, houses and other props that stay still. The cards become the last detail level and go into every game engine export that has detail levels. Their images hold color, outline, roughness, metal, bumps and glow but no light, so the game lights them. Run it again after the prop changes, and the same cards are drawn anew with the settings they had. Parts that are separate objects are not drawn, so join them first. Replies with triangles and image sizes. One undo step. */
static inline mp_tool_reply mp_tool_game_asset_far_picture(mp_scene *scene, mp_tool_game_asset_far_picture_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_number(&w, "below", settings.below);
    mp_set_integer(&w, "cards", settings.cards);
    mp_set_flag(&w, "fromAbove", settings.from_above);
    return mp_tool(scene, "game_asset_far_picture", mp_end(&w));
}

typedef struct {
    mp_texts objects; /* Required. Mesh objects, each fitted on its own. */
    mp_flag keep_others; /* Keep boxes and other collision shapes that are already there, and replace only earlier fitted hulls. Default false replaces all. */
    mp_integer limit; /* Most hulls per object, 1 to 64. Default 16. Fewer are used when they are enough. */
} mp_tool_game_asset_hollow_settings;
/* Give hollow props collision that keeps their openings free, so that a character can walk through an arch, into a hut, or sit on a chair. Splits each mesh into a few convex hulls by itself. They go into every game engine export and into physics that uses Game Asset shapes. The hulls keep their form when the mesh changes. game_asset_check then says so, and running this again fits them anew. Replies with the number of hulls and how much of the free space they still block. One undo step. */
static inline mp_tool_reply mp_tool_game_asset_hollow(mp_scene *scene, mp_tool_game_asset_hollow_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_flag(&w, "keepOthers", settings.keep_others);
    mp_set_integer(&w, "limit", settings.limit);
    return mp_tool(scene, "game_asset_hollow", mp_end(&w));
}

typedef struct {
    const char *colors; /* JSON. Swatches to change. */
    mp_texts objects; /* Mesh objects to move to the palette. Leave out to only change colors. */
    const char *palette; /* Name of the shared material. Default Palette. Use the same name to add to it. */
} mp_tool_game_asset_palette_settings;
/* Give a set of objects one shared material with a color palette, which game engines draw fastest. Changing a swatch then recolors every asset that uses it. Each plain material becomes a swatch with its color, roughness and metal. Run it again with new objects to add swatches: old ones never move. Replaces the UVs of those faces. Swatches made from materials that follow a color of project_palette keep following it. Materials with textures, patterns, glow or transparency stay as they are, and the reply names them. The original materials stay in the project. One undo step. */
static inline mp_tool_reply mp_tool_game_asset_palette(mp_scene *scene, mp_tool_game_asset_palette_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_json(&w, "colors", settings.colors);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_text(&w, "palette", settings.palette);
    return mp_tool(scene, "game_asset_palette", mp_end(&w));
}

typedef struct {
    mp_flag collect; /* Gather the plain materials and painted colors of the project into the palette. They keep their look and follow the palette from then on. */
    const char *colors; /* JSON. Colors to add or change. */
    const char *fills; /* JSON. Meshes or faces to paint with a palette color, on their points. */
    const char *links; /* JSON. Materials that follow a color. They take its color, roughness and metal. */
    const char *look; /* The look that the project shows from now on. */
    const char *looks; /* JSON. Looks to add or change. They are handled before the colors. */
    mp_flag remove; /* Remove the whole palette. Everything keeps the colors it has. */
} mp_tool_project_palette_settings;
/* Named colors that a whole project shares, with looks such as Summer, Winter and Night. Choosing a look changes every material and painted point that follows the palette, in one undo step, and going back is exact. Call it without settings to read the palette. One call can make the palette, add looks and colors, link materials, paint objects and choose the look. collect makes a palette from what the project shows now. New figures from character_add take the colors named Skin, Hair, Top, Bottom, Shoes and Eyes. mesh_paint_colors can paint with a color by name. */
static inline mp_tool_reply mp_tool_project_palette(mp_scene *scene, mp_tool_project_palette_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_flag(&w, "collect", settings.collect);
    mp_set_json(&w, "colors", settings.colors);
    mp_set_json(&w, "fills", settings.fills);
    mp_set_json(&w, "links", settings.links);
    mp_set_text(&w, "look", settings.look);
    mp_set_json(&w, "looks", settings.looks);
    mp_set_flag(&w, "remove", settings.remove);
    return mp_tool(scene, "project_palette", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_number width; /* Required. Bevel width in meters. */
    mp_number angle_tolerance_degrees; /* Tolerance for faceDirection (default 35). */
    const char *corner; /* How strips meet at a corner (default smooth). One of: smooth, flat, point. */
    mp_integers edge_i_ds; /* Explicit edge IDs to bevel. */
    const char *face_direction; /* Select edges of faces matching direction (+X,-X,+Y,-Y,+Z,-Z) or 'all' for all edges. */
    const char *part; /* The part in words, such as "top rim" or "vertical edges". See mesh_select_faces. */
    mp_number profile; /* Shape of the curve: 0 hollow, 0.25 straight, 0.5 round, 1 square (default 0.5). */
    mp_integer segments; /* Number of bevel profile segments, 1 to 32 (default 1). */
} mp_tool_mesh_bevel_settings;
/* Bevel mesh edges (by part, edgeIDs, faceDirection, 'all' or the current edge selection). */
static inline mp_tool_reply mp_tool_mesh_bevel(mp_scene *scene, mp_tool_mesh_bevel_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "width", settings.width);
    mp_set_number(&w, "angleToleranceDegrees", settings.angle_tolerance_degrees);
    mp_set_text(&w, "corner", settings.corner);
    mp_set_integers(&w, "edgeIDs", settings.edge_i_ds);
    mp_set_text(&w, "faceDirection", settings.face_direction);
    mp_set_text(&w, "part", settings.part);
    mp_set_number(&w, "profile", settings.profile);
    mp_set_integer(&w, "segments", settings.segments);
    return mp_tool(scene, "mesh_bevel", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. push_pull: Move the selection the same distance away from its center, or toward it. shear: Slant the selection along one axis. solidify_faces: Turn the selected faces into a panel with thickness. wireframe_faces: Turn the selected faces into bars along their edges. bevel_vertices: Cut the selected points off, or round them. One of: push_pull, shear, solidify_faces, wireframe_faces, bevel_vertices. */
    const char *object; /* Required. Mesh object name or UUID. */
    const char *across; /* shear: World axis along which the movement grows. Default y. One of: x, y, z. */
    mp_number angle; /* shear: How far the selection leans. Degrees from -89 to 89, default 15.0. */
    const char *axis; /* shear: World axis along which the points move. Default x. One of: x, y, z. */
    const char *corner; /* bevel_vertices: Fill the corner with a rounded patch or with one face. Default smooth. One of: smooth, flat. */
    mp_number distance; /* push_pull: Away from the center, or toward it with a negative value. Meters, default 0.1. */
    mp_integers edge_i_ds; /* Edges for push_pull, shear. Without IDs the current selection is used. */
    mp_integers face_i_ds; /* Faces for push_pull, shear, solidify_faces, wireframe_faces. Without IDs the current selection is used. */
    const char *part; /* The part in words, such as "top", "top rim" or "points of top". See mesh_select_faces. */
    mp_number profile; /* bevel_vertices: 0 is hollow, 0.25 straight, 0.5 round and 1 square. Default 0.5. */
    mp_integer segments; /* bevel_vertices: Faces across the curve. From 1 to 32, default 1. */
    mp_number thickness; /* solidify_faces: Inward, or outward with a negative value. Meters, default 0.05. wireframe_faces: Inward, or outward with a negative value. Meters, default 0.05. */
    mp_integers vertex_i_ds; /* Vertices for push_pull, shear, bevel_vertices. Without IDs the current selection is used. */
    mp_number width; /* wireframe_faces: Width of the bars along each edge. Meters, default 0.05. bevel_vertices: Distance along each edge from the point. Meters, default 0.08. */
} mp_tool_mesh_reshape_settings;
/* Move, slant, thicken or round selected parts of a mesh, or turn faces into bars. Use it to change form without redrawing faces. */
static inline mp_tool_reply mp_tool_mesh_reshape(mp_scene *scene, mp_tool_mesh_reshape_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "across", settings.across);
    mp_set_number(&w, "angle", settings.angle);
    mp_set_text(&w, "axis", settings.axis);
    mp_set_text(&w, "corner", settings.corner);
    mp_set_number(&w, "distance", settings.distance);
    mp_set_integers(&w, "edgeIDs", settings.edge_i_ds);
    mp_set_integers(&w, "faceIDs", settings.face_i_ds);
    mp_set_text(&w, "part", settings.part);
    mp_set_number(&w, "profile", settings.profile);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_number(&w, "thickness", settings.thickness);
    mp_set_integers(&w, "vertexIDs", settings.vertex_i_ds);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "mesh_reshape", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. rip: Tear the surface open along the selected edges, or at the selected points. intersect: Cut the selected faces where they cross the rest of the mesh, or join the two. offset_edge_loops: Add an edge loop on both sides of the selected edges. One of: rip, intersect, offset_edge_loops. */
    const char *object; /* Required. Mesh object name or UUID. */
    mp_integer direction; /* rip: Choose another pair of edges to open at the point. From 0 to 63, default 0. */
    mp_number distance; /* rip: How far one side moves. A negative value moves the other side. Meters, default 0.05. */
    mp_integers edge_i_ds; /* Edges for rip, offset_edge_loops. Without IDs the current selection is used. */
    mp_integers face_i_ds; /* Faces for intersect. Without IDs the current selection is used. */
    mp_flag fill; /* rip: Close the gap with new faces. Default false. */
    const char *keep; /* intersect: Only cut edges, join both parts, take the selected part away, or keep what lies in both. All but Cut need closed parts. Default cut. One of: cut, combine, subtract, keep overlap. */
    const char *part; /* The part in words, such as "top", "top rim" or "points of top". See mesh_select_faces. */
    mp_flag separate; /* intersect: Also open the surface along the cut. Works with Cut. Default false. */
    mp_integers vertex_i_ds; /* Vertices for rip. Without IDs the current selection is used. */
    mp_number width; /* offset_edge_loops: Distance from the selected edges to the new loops. Meters, default 0.05. */
    mp_flag within; /* intersect: Cut the selected faces with each other instead of with the rest. Works with Cut. Default false. */
} mp_tool_mesh_open_settings;
/* Tear a mesh open, cut or join it where its own parts cross, or add edge loops beside selected edges. */
static inline mp_tool_reply mp_tool_mesh_open(mp_scene *scene, mp_tool_mesh_open_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "direction", settings.direction);
    mp_set_number(&w, "distance", settings.distance);
    mp_set_integers(&w, "edgeIDs", settings.edge_i_ds);
    mp_set_integers(&w, "faceIDs", settings.face_i_ds);
    mp_set_flag(&w, "fill", settings.fill);
    mp_set_text(&w, "keep", settings.keep);
    mp_set_text(&w, "part", settings.part);
    mp_set_flag(&w, "separate", settings.separate);
    mp_set_integers(&w, "vertexIDs", settings.vertex_i_ds);
    mp_set_number(&w, "width", settings.width);
    mp_set_flag(&w, "within", settings.within);
    return mp_tool(scene, "mesh_open", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. collapse: Shrink each connected group of selected edges or faces to one point. delete_loop: Remove edge loops and join the faces on both sides. dissolve_flat: Remove edges and points where the surface is nearly flat. triangles_to_quads: Pair adjoining triangles into quads. reduce_subdivision: Undo even subdivision to get a coarser mesh. One of: collapse, delete_loop, dissolve_flat, triangles_to_quads, reduce_subdivision. */
    const char *object; /* Required. Mesh object name or UUID. */
    mp_number angle; /* dissolve_flat: Largest bend that still counts as flat. Degrees from 0 to 180, default 5.0. */
    mp_flag compare_colors; /* triangles_to_quads: Keep edges where the vertex colors do not meet. Default true. */
    mp_flag compare_materials; /* triangles_to_quads: Keep edges between materials. Default true. */
    mp_flag compare_seams; /* triangles_to_quads: Keep seam edges. Default true. */
    mp_flag compare_sharp; /* triangles_to_quads: Keep sharp edges. Default true. */
    mp_flag compare_uvs; /* triangles_to_quads: Keep edges where the UVs do not meet. Default true. */
    mp_integers edge_i_ds; /* Edges for collapse, delete_loop, dissolve_flat, reduce_subdivision. Without IDs the current selection is used, or else the whole mesh for dissolve_flat, reduce_subdivision. */
    mp_number face_angle; /* triangles_to_quads: Largest bend between two triangles. Degrees from 0 to 180, default 40.0. */
    mp_integers face_i_ds; /* Faces for collapse, dissolve_flat, triangles_to_quads, reduce_subdivision. Without IDs the current selection is used, or else the whole mesh for dissolve_flat, triangles_to_quads, reduce_subdivision. */
    mp_flag keep_borders; /* dissolve_flat: Keep edges between materials and UV islands, and seams, sharp and creased edges. Default true. */
    mp_integer levels; /* reduce_subdivision: How many subdivision steps to undo. From 1 to 8, default 1. */
    const char *part; /* The part in words, such as "top", "top rim" or "points of top". See mesh_select_faces. */
    mp_number shape_angle; /* triangles_to_quads: How far a quad corner may be from square. Degrees from 0 to 180, default 40.0. */
    mp_integers vertex_i_ds; /* Vertices for collapse, dissolve_flat, reduce_subdivision. Without IDs the current selection is used, or else the whole mesh for dissolve_flat, reduce_subdivision. */
    mp_flag whole; /* delete_loop: Follow each selected edge around its loop. Default true. */
} mp_tool_mesh_simplify_settings;
/* Remove detail from a mesh: collapse parts, delete loops, clear flat areas, join triangles into quads or undo subdivision. */
static inline mp_tool_reply mp_tool_mesh_simplify(mp_scene *scene, mp_tool_mesh_simplify_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "angle", settings.angle);
    mp_set_flag(&w, "compareColors", settings.compare_colors);
    mp_set_flag(&w, "compareMaterials", settings.compare_materials);
    mp_set_flag(&w, "compareSeams", settings.compare_seams);
    mp_set_flag(&w, "compareSharp", settings.compare_sharp);
    mp_set_flag(&w, "compareUVs", settings.compare_uvs);
    mp_set_integers(&w, "edgeIDs", settings.edge_i_ds);
    mp_set_number(&w, "faceAngle", settings.face_angle);
    mp_set_integers(&w, "faceIDs", settings.face_i_ds);
    mp_set_flag(&w, "keepBorders", settings.keep_borders);
    mp_set_integer(&w, "levels", settings.levels);
    mp_set_text(&w, "part", settings.part);
    mp_set_number(&w, "shapeAngle", settings.shape_angle);
    mp_set_integers(&w, "vertexIDs", settings.vertex_i_ds);
    mp_set_flag(&w, "whole", settings.whole);
    return mp_tool(scene, "mesh_simplify", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_number bevel_weight; /* From 0 to 1. Share of the width of a Bevel modifier whose filter is weight. */
    mp_number crease; /* From 0 to 1. How sharp the edges stay under Subdivide. */
    mp_integers edge_i_ds; /* Edges to change. Without IDs the current edge selection is used. */
    mp_number length; /* Length of every edge in meters. Connected edges stay centered. */
    const char *part; /* The part in words, such as "top rim" or "vertical edges". See mesh_select_faces. */
} mp_tool_edge_set_values_settings;
/* Set the exact length, crease or bevel weight of several mesh edges at once. Use it for precise sizes and for edges that stay sharp or round. */
static inline mp_tool_reply mp_tool_edge_set_values(mp_scene *scene, mp_tool_edge_set_values_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "bevelWeight", settings.bevel_weight);
    mp_set_number(&w, "crease", settings.crease);
    mp_set_integers(&w, "edgeIDs", settings.edge_i_ds);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "part", settings.part);
    return mp_tool(scene, "edge_set_values", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_flag cap_ends; /* Closed Ends (cylinder, cone). */
    mp_number depth; /* Depth in meters (cube, plane). */
    mp_integer divisions; /* Detail, 1 to 64 (geoSphere). */
    mp_flag fan; /* Triangles from Center (circle). */
    mp_number height; /* Height in meters (cube, cylinder, cone). */
    const char *kind; /* Turns it into another basic shape, which starts from its usual settings. One of: cube, plane, circle, uvSphere, geoSphere, cylinder, cone, torus. */
    mp_number major_radius; /* Radius in meters (torus). */
    mp_number minor_radius; /* Thickness in meters (torus). */
    mp_integer minor_segments; /* Sides, 3 to 256 (torus). */
    mp_number radius; /* Radius in meters (circle, uvSphere, geoSphere, cylinder). */
    mp_number radius_bottom; /* Bottom Radius in meters (cone). */
    mp_number radius_top; /* Top Radius in meters (cone). */
    mp_integer rings; /* Rings, 2 to 256 (uvSphere). */
    mp_integer seg_x; /* Columns, 1 to 512 (plane). */
    mp_integer seg_z; /* Rows, 1 to 512 (plane). */
    mp_integer segments; /* Segments, 3 to 512 (circle, uvSphere, cylinder, cone, torus). */
    mp_number width; /* Width in meters (cube, plane). */
} mp_tool_object_set_shape_settings;
/* Change the size, segments or kind of a basic shape after it was added. Use it until the surface itself is edited. Settings you leave out stay. */
static inline mp_tool_reply mp_tool_object_set_shape(mp_scene *scene, mp_tool_object_set_shape_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "capEnds", settings.cap_ends);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_integer(&w, "divisions", settings.divisions);
    mp_set_flag(&w, "fan", settings.fan);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "kind", settings.kind);
    mp_set_number(&w, "majorRadius", settings.major_radius);
    mp_set_number(&w, "minorRadius", settings.minor_radius);
    mp_set_integer(&w, "minorSegments", settings.minor_segments);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_number(&w, "radiusBottom", settings.radius_bottom);
    mp_set_number(&w, "radiusTop", settings.radius_top);
    mp_set_integer(&w, "rings", settings.rings);
    mp_set_integer(&w, "segX", settings.seg_x);
    mp_set_integer(&w, "segZ", settings.seg_z);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_set_shape", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. add: a new surface from a shape or positions. read: its points. set_points: move points or set weights. add_row: more points, same shape. remove_row: fewer points. adjust: smoothness, detail or front side. convert: turn it into an ordinary mesh. One of: add, read, set_points, add_row, remove_row, adjust, convert. */
    mp_integer across_count; /* add with positions: points in each row. */
    mp_integer across_smoothness; /* 1 to 8 across, below the number of points. 1 is straight, 3 is usual. */
    mp_integer along_smoothness; /* 1 to 8 along, below the number of rows. 1 is straight, 3 is usual. */
    mp_integer detail; /* Mesh faces between two rows of points, 1 to 64, default 8. */
    const char *direction; /* add_row and remove_row: which way the rows are counted. One of: across, along. */
    mp_flag flipped; /* adjust: turn the front to the other side. */
    const char *material; /* add: material name or UUID. */
    const char *name; /* add: object name. */
    const char *object; /* Surface name or UUID. Needed for every action except add. */
    mp_integers points; /* set_points: point numbers from 0, counted across first, as read returns them. */
    mp_vectors positions; /* add: all points of an open surface, row by row, instead of a shape. set_points: one position for each of points. */
    mp_integer row; /* add_row: the row before the new one, from 0. remove_row: the row to take out. */
    const char *shape; /* add: starting shape, default patch. One of: patch, cylinder, sphere, torus. */
    mp_vector translation; /* add: object position [x,y,z] in meters. */
    mp_doubles weights; /* One weight per position or point. Above 1 pulls the surface closer. */
} mp_tool_surface_edit_settings;
/* Add or change a smooth surface shaped by a grid of control points (NURBS). Use it for car bodies, shells and other flowing forms. */
static inline mp_tool_reply mp_tool_surface_edit(mp_scene *scene, mp_tool_surface_edit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_integer(&w, "acrossCount", settings.across_count);
    mp_set_integer(&w, "acrossSmoothness", settings.across_smoothness);
    mp_set_integer(&w, "alongSmoothness", settings.along_smoothness);
    mp_set_integer(&w, "detail", settings.detail);
    mp_set_text(&w, "direction", settings.direction);
    mp_set_flag(&w, "flipped", settings.flipped);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "object", settings.object);
    mp_set_integers(&w, "points", settings.points);
    mp_set_vectors(&w, "positions", settings.positions);
    mp_set_integer(&w, "row", settings.row);
    mp_set_text(&w, "shape", settings.shape);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_numbers(&w, "weights", settings.weights);
    return mp_tool(scene, "surface_edit", mp_end(&w));
}

typedef struct {
    const char *kind; /* Required. What to add. With 'modifier', the kind it already has. One of: body, build, follow, hide, project, relief, span, triangulate, waves. */
    const char *object; /* Required. Mesh object name or UUID. */
    const char *modifier; /* Name or UUID of an existing modifier to change instead of adding one. */
    const char *settings; /* JSON. Settings by kind, in meters, degrees and seconds. relief: image, height, level 0-1, direction outward/x/y/z, repeats, uvLayer. waves: shape rows/rings, height, length, speed, shift, angle, fade, up, center. span: from, to, axis, leaving, arriving (+X, -X, +Y...), bend, sag, roll, stretch. build: order rise/scatter/asMade, axis, reversed, wholeParts, seed, seconds (0 uses progress), start, progress 0-1. follow: targetObject, manner surface/cage/object, strength, reach, smoothing. body: radius, detail, smoothing. project: source, width, aspect, roll, uvLayer. hide and triangulate have none. Objects and pictures are given by UUID. */
} mp_tool_modifier_shape_settings;
/* Add picture relief, waves, a bend between two objects, build up, follow, body from edges, a projected picture, hide part or triangulate, or change one that is there. */
static inline mp_tool_reply mp_tool_modifier_shape(mp_scene *scene, mp_tool_modifier_shape_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "kind", settings.kind);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "modifier", settings.modifier);
    mp_set_json(&w, "settings", settings.settings);
    return mp_tool(scene, "modifier_shape", mp_end(&w));
}

typedef struct {
    const char *modifier; /* Required. Name or UUID of the modifier. */
    const char *object; /* Required. Mesh object name or UUID. */
    const char *area; /* Where it works. Omit to leave that as it is. One of: whole, group, bone, mask, height, near, picture. */
    const char *axis; /* height: the object axis that points up (default y). One of: x, y, z. */
    const char *bone; /* bone: name or UUID of a bone that moves this mesh. */
    mp_number end; /* near: the area ends at this distance in meters (default 1). */
    mp_number from_; /* height: meters in object space where the area begins. */
    mp_number full; /* near: the area is full within this distance in meters (default 0.2). */
    const char *group; /* group: name or UUID of the vertex group. */
    mp_texts hidden_in; /* Places that leave the modifier out. An empty list shows it everywhere. */
    const char *image; /* picture: name or UUID of a picture in the project. Bright parts are inside. */
    mp_flag inverted; /* Work everywhere outside the area instead (default false). */
    const char *near; /* near: name or UUID of the object to measure the distance from. */
    mp_number to; /* height: meters where the area is full. */
    mp_integer uv_layer; /* picture: UV map ID. Omit for the main map. */
} mp_tool_modifier_limit_settings;
/* Limit a modifier to part of the mesh by a vertex group, bone, sculpt mask, height, distance or picture, and choose where it is shown. */
static inline mp_tool_reply mp_tool_modifier_limit(mp_scene *scene, mp_tool_modifier_limit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "modifier", settings.modifier);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "area", settings.area);
    mp_set_text(&w, "axis", settings.axis);
    mp_set_text(&w, "bone", settings.bone);
    mp_set_number(&w, "end", settings.end);
    mp_set_number(&w, "from", settings.from_);
    mp_set_number(&w, "full", settings.full);
    mp_set_text(&w, "group", settings.group);
    mp_set_texts(&w, "hiddenIn", settings.hidden_in);
    mp_set_text(&w, "image", settings.image);
    mp_set_flag(&w, "inverted", settings.inverted);
    mp_set_text(&w, "near", settings.near);
    mp_set_number(&w, "to", settings.to);
    mp_set_integer(&w, "uvLayer", settings.uv_layer);
    return mp_tool(scene, "modifier_limit", mp_end(&w));
}

typedef struct {
    const char *from_; /* Required. Object that has the modifiers. */
    mp_texts to; /* Required. Objects that receive them, by name or UUID. */
    mp_texts modifiers; /* Names or UUIDs of the modifiers to copy. Omit for all of them. */
    mp_flag replace; /* Remove the modifiers that the other objects have (default false). */
} mp_tool_modifier_copy_settings;
/* Copy modifiers from one mesh object to others in one undo step. Reports what could not come along. */
static inline mp_tool_reply mp_tool_modifier_copy(mp_scene *scene, mp_tool_modifier_copy_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "from", settings.from_);
    mp_set_texts(&w, "to", settings.to);
    mp_set_texts(&w, "modifiers", settings.modifiers);
    mp_set_flag(&w, "replace", settings.replace);
    return mp_tool(scene, "modifier_copy", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. assign gives vertexIDs a weight and makes the group if needed. fill measures the area by height, near or picture. soften gives it a soft edge. One of: list, assign, fill, soften, rename, remove. */
    const char *object; /* Required. Mesh object name or UUID. */
    const char *area; /* fill: what to measure. One of: height, near, picture. */
    const char *axis; /* height: the object axis that points up (default y). One of: x, y, z. */
    mp_number end; /* near: the area ends at this distance in meters (default 1). */
    mp_number from_; /* height: meters in object space where the area begins. */
    mp_number full; /* near: the area is full within this distance in meters (default 0.2). */
    const char *group; /* Name or UUID of the group. */
    const char *image; /* picture: name or UUID of a picture in the project. Bright parts are inside. */
    const char *name; /* rename: the new name. */
    const char *near; /* near: name or UUID of the object to measure the distance from. */
    mp_number to; /* height: meters where the area is full. */
    mp_integer uv_layer; /* picture: UV map ID. Omit for the main map. */
    mp_integers vertex_i_ds; /* assign: the vertices. Without IDs the current selection is used. */
    mp_number weight; /* assign: from 0 to 1 (default 1). 0 takes vertices out. */
    mp_number width; /* soften: how far the edge fades out, in the object's space. Leave out for a fitting width. Repeat to widen it. */
} mp_tool_group_edit_settings;
/* List, make, fill, soften, rename or remove the vertex groups of a mesh. A group is a named area with a weight for each vertex. */
static inline mp_tool_reply mp_tool_group_edit(mp_scene *scene, mp_tool_group_edit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "area", settings.area);
    mp_set_text(&w, "axis", settings.axis);
    mp_set_number(&w, "end", settings.end);
    mp_set_number(&w, "from", settings.from_);
    mp_set_number(&w, "full", settings.full);
    mp_set_text(&w, "group", settings.group);
    mp_set_text(&w, "image", settings.image);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "near", settings.near);
    mp_set_number(&w, "to", settings.to);
    mp_set_integer(&w, "uvLayer", settings.uv_layer);
    mp_set_integers(&w, "vertexIDs", settings.vertex_i_ds);
    mp_set_number(&w, "weight", settings.weight);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "group_edit", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. What to do One of: operations, inspect, look, build, add, insert, set, pick, connect, disconnect, remove, duplicate, mute, output, source, tidy, activate, render, clear. */
    mp_number aperture_f_stop; /* Depth-of-field f-stop (0 = sharp). Defaults to the camera's own, then the project's. */
    mp_integer bounces; /* Path tracer maximum bounces for render (1-16, default 6). */
    const char *camera; /* For source: camera object name or UUID. */
    const char *colors; /* For output, with or without node: scene gives the finished picture the exposure and tone mapping of the scene, file leaves the colors of images as they are. Default is file when nothing in the graph is a render. One of: scene, file. */
    mp_flag denoise; /* Remove path tracer noise for render (default true). */
    mp_number distance; /* For looks with distance: meters from the camera to the subject. Default is measured to objects, or to the middle of the picture. */
    mp_flag draft; /* For render: coarser surfaces, as the canvas shows while something is dragged. Default false. */
    const char *engine; /* For render: raster is Quick, pathtracer is Realistic. Default pathtracer. One of: raster, pathtracer. */
    mp_number focus_distance; /* Focus distance in meters. Defaults to the camera's own, then the project's. */
    mp_integer frame; /* For render, pick and look. Default 0. */
    const char *from_; /* Node whose result goes in, for connect. For insert: connect only this node to the new one. */
    mp_integer height; /* For render. Default follows the width. */
    mp_flag include_image; /* Put the picture in the reply. For look the default is true, for render only without path. */
    const char *input; /* Input name, for connect and disconnect. connect takes the first one that fits by default, disconnect without it frees all inputs. */
    const char *inputs; /* JSON. */
    const char *layer; /* For source: view layer name or UUID. */
    const char *look; /* Ready look One of: studio, softGlow, cinema, crisp, noir, dreamy, depthHaze, shallowFocus, objectInColor. */
    mp_texts materials; /* Materials of a materialMask. */
    const char *name; /* Name of a new node, a new name for set, or the name of a source. */
    mp_texts names; /* Several nodes for remove, duplicate and mute, instead of node. */
    const char *node; /* Node name or UUID. */
    const char *nodes; /* JSON. For build: all nodes. Inputs may stay open: effects pass their picture on and a missing mask means everywhere. */
    mp_texts objects; /* Objects of an objectMask, or what the look objectInColor keeps. */
    mp_flag on; /* For activate and mute, default true. For look: whether renders use it. Default is yes, unless activate switched the graph off. */
    const char *operation; /* Operation type from the operations action, such as glare or colorBalance. */
    const char *path; /* PNG file to write, for render. Without it the picture comes back in the reply. */
    const char *picture; /* For source: project image name or UUID, instead of a render. With node, that node reads the source; without it, the source called name changes for every node that reads it. */
    const char *quality; /* Path tracer quality. spp, bounces and denoise still win. One of: draft, good, final. */
    mp_doubles region; /* Only a part of the picture: left, top, width, height, each 0 to 1. Exported passes stay whole. */
    mp_integer samples; /* For render. Path tracing samples, 1 to 1024, default 32. For raster 1 or 4, default 4. */
    const char *scene; /* For source: scene name or UUID. */
    mp_flag scene_glow; /* Path tracer: the scene's glow. Default from the project, or true. */
    const char *settings; /* JSON. */
    mp_number shutter; /* Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project. */
    mp_integer spp; /* For the pathtracer, the same as samples, which wins. */
    mp_number tame_dots; /* Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting. */
    mp_flag transparent; /* For render: see-through background. Default false. */
    mp_integer width; /* For render. Default is the render width of the project. */
    mp_number x; /* Place of the card. For pick: place in the picture, 0 at the left to 1. */
    mp_number y; /* Place of the card. For pick: place in the picture, 0 at the top to 1. */
} mp_tool_composite_graph_settings;
/* Edit the project's compositing graph, which finishes renders after the image is made: color, glow, blur by distance, masks, blending and more. operations lists every operation with inputs and settings. look finishes the shot in a ready look, such as cinema, noir or dreamy, uses it in renders and returns a quick picture; light and objects stay as they are. It replaces the graph. build replaces it with your own nodes. add, set, connect, disconnect, remove, duplicate, mute, output, source and tidy change it. activate uses it in renders or not. render returns the picture of any node, or writes it to a PNG file. clear removes the graph. Every change is one undo step. insert puts an operation into the chain after a node and wires what it needs. pick adds the object or material at a place in the picture to a mask, or takes it out. */
static inline mp_tool_reply mp_tool_composite_graph(mp_scene *scene, mp_tool_composite_graph_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_number(&w, "apertureFStop", settings.aperture_f_stop);
    mp_set_integer(&w, "bounces", settings.bounces);
    mp_set_text(&w, "camera", settings.camera);
    mp_set_text(&w, "colors", settings.colors);
    mp_set_flag(&w, "denoise", settings.denoise);
    mp_set_number(&w, "distance", settings.distance);
    mp_set_flag(&w, "draft", settings.draft);
    mp_set_text(&w, "engine", settings.engine);
    mp_set_number(&w, "focusDistance", settings.focus_distance);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_text(&w, "from", settings.from_);
    mp_set_integer(&w, "height", settings.height);
    mp_set_flag(&w, "includeImage", settings.include_image);
    mp_set_text(&w, "input", settings.input);
    mp_set_json(&w, "inputs", settings.inputs);
    mp_set_text(&w, "layer", settings.layer);
    mp_set_text(&w, "look", settings.look);
    mp_set_texts(&w, "materials", settings.materials);
    mp_set_text(&w, "name", settings.name);
    mp_set_texts(&w, "names", settings.names);
    mp_set_text(&w, "node", settings.node);
    mp_set_json(&w, "nodes", settings.nodes);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_flag(&w, "on", settings.on);
    mp_set_text(&w, "operation", settings.operation);
    mp_set_text(&w, "path", settings.path);
    mp_set_text(&w, "picture", settings.picture);
    mp_set_text(&w, "quality", settings.quality);
    mp_set_numbers(&w, "region", settings.region);
    mp_set_integer(&w, "samples", settings.samples);
    mp_set_text(&w, "scene", settings.scene);
    mp_set_flag(&w, "sceneGlow", settings.scene_glow);
    mp_set_json(&w, "settings", settings.settings);
    mp_set_number(&w, "shutter", settings.shutter);
    mp_set_integer(&w, "spp", settings.spp);
    mp_set_number(&w, "tameDots", settings.tame_dots);
    mp_set_flag(&w, "transparent", settings.transparent);
    mp_set_integer(&w, "width", settings.width);
    mp_set_number(&w, "x", settings.x);
    mp_set_number(&w, "y", settings.y);
    return mp_tool(scene, "composite_graph", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. What to do One of: create, run. */
    mp_number aperture_f_stop; /* Depth-of-field f-stop (0 = sharp). Defaults to the camera's own, then the project's. */
    mp_integer bounces; /* Path tracer maximum bounces (1-16, default 6). */
    mp_flag compositing; /* false leaves the compositing graph out. true also applies it to EXR files. */
    mp_flag denoise; /* Remove path tracer noise (default true). */
    const char *engine; /* Render engine (default raster). One of: raster, pathtracer. */
    const char *filename; /* File names with {shot} and {frame}. Default {shot}-{frame}. */
    mp_number focus_distance; /* Focus distance in meters. Defaults to the camera's own, then the project's. */
    mp_integer fps; /* Frames per second, or its numerator. Default 24. */
    mp_integer fps_denominator; /* Such as 1001. Default 1. */
    mp_integer height; /* Default is the render height of the project. */
    const char *output_directory; /* For create: the folder in which the new folder is made. */
    const char *path; /* For run: path to the job.json file. */
    const char *quality; /* Path tracer quality. spp, bounces and denoise still win. One of: draft, good, final. */
    mp_flag resume; /* For run: continue earlier work. Default false. */
    mp_integer samples; /* Raster samples: 1 or 4. */
    mp_flag scene_glow; /* Path tracer: the scene's glow, as in the live view. Default from the project, or true. */
    const char *shots; /* JSON. For create. */
    mp_number shutter; /* Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project. */
    mp_integer spp; /* Path tracer samples per pixel (1-4096). Defaults to the project's Realistic settings, or 32. */
    mp_number tame_dots; /* Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting. */
    mp_flag transparent; /* Transparent background. Default is the setting of the project. */
    const char *version; /* Name of the output folder. Default Review-01. */
    mp_integer width; /* Default is the render width of the project. */
} mp_tool_deliver_shots_settings;
/* Collect shots in a list and render them all. create saves the list with a copy of the project in a new folder and returns its job file. run renders a job file; resume continues an interrupted one. Pictures and movies go through the project's compositing graph when it is used in renders. */
static inline mp_tool_reply mp_tool_deliver_shots(mp_scene *scene, mp_tool_deliver_shots_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_number(&w, "apertureFStop", settings.aperture_f_stop);
    mp_set_integer(&w, "bounces", settings.bounces);
    mp_set_flag(&w, "compositing", settings.compositing);
    mp_set_flag(&w, "denoise", settings.denoise);
    mp_set_text(&w, "engine", settings.engine);
    mp_set_text(&w, "filename", settings.filename);
    mp_set_number(&w, "focusDistance", settings.focus_distance);
    mp_set_integer(&w, "fps", settings.fps);
    mp_set_integer(&w, "fpsDenominator", settings.fps_denominator);
    mp_set_integer(&w, "height", settings.height);
    mp_set_text(&w, "outputDirectory", settings.output_directory);
    mp_set_text(&w, "path", settings.path);
    mp_set_text(&w, "quality", settings.quality);
    mp_set_flag(&w, "resume", settings.resume);
    mp_set_integer(&w, "samples", settings.samples);
    mp_set_flag(&w, "sceneGlow", settings.scene_glow);
    mp_set_json(&w, "shots", settings.shots);
    mp_set_number(&w, "shutter", settings.shutter);
    mp_set_integer(&w, "spp", settings.spp);
    mp_set_number(&w, "tameDots", settings.tame_dots);
    mp_set_flag(&w, "transparent", settings.transparent);
    mp_set_text(&w, "version", settings.version);
    mp_set_integer(&w, "width", settings.width);
    return mp_tool(scene, "deliver_shots", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. List paired workers. One of: list. */
} mp_tool_render_workers_settings;
/* List paired render workers available to this client. Pairing and trust changes require MacPoly. */
static inline mp_tool_reply mp_tool_render_workers(mp_scene *scene, mp_tool_render_workers_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    return mp_tool(scene, "render_workers", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Check the job or submit a reviewed job. One of: check, submit. */
    const char *backend; /* Required. Match the selected devices. Mixed assigns separate shots to paired Metal and CUDA/OptiX workers in order. One of: metal, cudaOptix, mixed. */
    const char *mode; /* Required. Single requires one worker. Pool assigns whole shots in worker order. One of: single, pool. */
    const char *path; /* Required. Path to the authorized job.json from deliver_shots. */
    mp_texts worker_ids; /* Required. Workers selected from render_workers. */
    mp_flag include_local; /* Local tracing is unavailable. Omit or use false. */
    const char *review_id; /* Required for submit. Use the review ID returned by check. */
    const char *submission_id; /* Optional submission ID. Reuse it when retrying the same submission. */
} mp_tool_render_dispatch_settings;
/* Check an authorized shot list for distributed rendering. Review the result before submitting with the same job and workers. Use a clean script session with folder access. */
static inline mp_tool_reply mp_tool_render_dispatch(mp_scene *scene, mp_tool_render_dispatch_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "backend", settings.backend);
    mp_set_text(&w, "mode", settings.mode);
    mp_set_text(&w, "path", settings.path);
    mp_set_texts(&w, "workerIDs", settings.worker_ids);
    mp_set_flag(&w, "includeLocal", settings.include_local);
    mp_set_text(&w, "reviewID", settings.review_id);
    mp_set_text(&w, "submissionID", settings.submission_id);
    return mp_tool(scene, "render_dispatch", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. Operation on the render queue. One of: list, status, pause, resume, cancel. */
    const char *job_id; /* Required for all actions except list. */
    const char *path; /* Path to the authorized job.json. Required for scripts except when listing jobs. */
} mp_tool_render_jobs_settings;
/* List authorized distributed render jobs or inspect, pause, resume or cancel one. Scripts require a clean session and folder access for individual jobs. */
static inline mp_tool_reply mp_tool_render_jobs(mp_scene *scene, mp_tool_render_jobs_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "jobID", settings.job_id);
    mp_set_text(&w, "path", settings.path);
    return mp_tool(scene, "render_jobs", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_integer triangles; /* Required. Triangles to end with. The result has this many or up to a few fewer. */
    mp_flag only_tell; /* Answer with the counts and change nothing (default false). */
    mp_texts protect; /* Parts that keep more detail, such as head and hands. A bone brings the bones below it. mask uses the sculpt mask. */
    mp_number protection; /* From 0 to 1 (default 0.8). 1 leaves the protected parts exactly as they are. */
    mp_flag symmetric; /* Keep left and right alike when they are (default true). */
} mp_tool_mesh_budget_settings;
/* Bring a mesh down to a number of triangles, such as 800 for a game. Keeps outline, UV maps, materials, bone weights and shape keys. Says the smallest count when it cannot. */
static inline mp_tool_reply mp_tool_mesh_budget(mp_scene *scene, mp_tool_mesh_budget_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "triangles", settings.triangles);
    mp_set_flag(&w, "onlyTell", settings.only_tell);
    mp_set_texts(&w, "protect", settings.protect);
    mp_set_number(&w, "protection", settings.protection);
    mp_set_flag(&w, "symmetric", settings.symmetric);
    return mp_tool(scene, "mesh_budget", mp_end(&w));
}

typedef struct {
    const char *character; /* Required. Name or UUID of the character or its armature. */
    mp_number amount; /* How far to go toward it, 0 to 1. Default 0.5. */
    const char *clip; /* Animation name or UUID. Without it the pose holds everywhere: in the still pose and in every clip that moves these fingers. */
    mp_number curl; /* On top of the pose: -1 opens the fingers, 1 closes them to a fist. Default 0. */
    mp_integer frame; /* With clip: set a key only at this frame, to open or close the hand over time. Without it the pose holds for the whole clip. */
    const char *grasp; /* With grip: how to hold it. pinch takes it between the tips of thumb and index finger, for cards, letters, flowers, needles, keys or a cup by its handle. between takes it between index and middle finger. around closes the whole hand. The free fingers stay loose, and curl and spread move only them. Default auto: pinch for what is thinner than about a centimeter, otherwise around. One of: auto, around, pinch, between. */
    const char *grip; /* Name or UUID of the object to close around, such as a hammer. In a clip each finger stays on it while it moves. */
    const char *pose; /* The pose to begin with. hip lays the palm on the side of the waist, on the body or the clothes there, with the elbow out and the fingers forward, hold a hand around a handle, pinch the tips of thumb and index finger together, rest the flat hand as built. Default relaxed, or hold with grip. One of: rest, relaxed, open, fist, point, hip, hold, pinch. */
    const char *side; /* Which hand. Default both. With grip, a hand that is not near the object only takes the pose. One of: left, right, both. */
    mp_number spread; /* -1 presses the fingers together, 1 fans them out. Default 0. */
    mp_number thumb; /* -1 moves the thumb out to the side, 1 in over the palm. Default 0. */
    const char *toward; /* A second pose to blend with. One of: rest, relaxed, open, fist, point, hip, hold, pinch. */
    mp_flag wrist; /* With grip: bring palm and object together first. What the hand carries settles into its palm and keeps its direction: the hand turns to it. To anything else within reach the hand moves and turns with its arm, such as the second hand on a hammer. With pose hip: move the arm so that the hand rests there, in the clip, or in the still pose without one. Default true. false moves only the fingers. */
} mp_tool_character_hands_settings;
/* Pose the fingers of a character, or close its hands around an object until every finger touches it. Needs a bone for every finger joint: characters from character_add with detail medium or more, and most imported ones. With grip the palm goes to the object first, so attaching the object to one hand and gripping it with side both is enough for a hold with two hands. One undo step. */
static inline mp_tool_reply mp_tool_character_hands(mp_scene *scene, mp_tool_character_hands_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "character", settings.character);
    mp_set_number(&w, "amount", settings.amount);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_number(&w, "curl", settings.curl);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_text(&w, "grasp", settings.grasp);
    mp_set_text(&w, "grip", settings.grip);
    mp_set_text(&w, "pose", settings.pose);
    mp_set_text(&w, "side", settings.side);
    mp_set_number(&w, "spread", settings.spread);
    mp_set_number(&w, "thumb", settings.thumb);
    mp_set_text(&w, "toward", settings.toward);
    mp_set_flag(&w, "wrist", settings.wrist);
    return mp_tool(scene, "character_hands", mp_end(&w));
}

typedef struct {
    const char *action; /* Required. add makes a new one. change needs ruffle, and without settings it fits it again. remove needs ruffle. list shows all with their settings. One of: add, change, remove, list. */
    const char *character; /* Required. Name or UUID of the character, its armature or something it wears. */
    mp_flag bloomers; /* Short bloomers under a skirt. They keep hips and upper thighs covered in every pose. On unless turned off. */
    mp_number bloomers_length; /* How far down the thighs the bloomers under a skirt reach, where 1 is usual. Longer ones cover more when a skirt flies up. 0.8 to 1.9. */
    mp_number border; /* How wide a border in the second color runs along the hem, and along the open edges of a coat or an overskirt. 0 leaves it out. 0.0 to 1.0. */
    const char *color; /* The cloth, such as #f0e6d2. */
    mp_number creases; /* Turns a puffed sleeve into one smooth puff with a few slanted folds that start at the shoulder and the elbow. 0 lets all folds run along the arm. 0.0 to 1.0. */
    mp_number depth; /* How deep each fold is. Deeper folds are also wider and fewer. 0.0 to 1.0. */
    const char *edge; /* plain, a folded hem, or lace with holes. One of: plain, folded, lace. */
    mp_number evenness; /* 0 lets folds differ in width, depth and height. 1 makes them all alike. 0.0 to 1.0. */
    mp_number facing; /* Which way the short or open side faces, in degrees. 0 is in front, positive goes to the left of the wearer. -180.0 to 180.0. */
    mp_number flare; /* 0 hangs straight down, 1 stands far out. 0.0 to 1.0. */
    mp_number fullness; /* How many times longer the cloth is than the edge it is gathered to. More gives more folds. 1.1 to 4.0. */
    mp_number gathers; /* Fine folds that run down from the seam of a skirt or overskirt, and into a puffed sleeve from both its seams. 0 leaves the cloth smooth there. 0.0 to 1.0. */
    mp_number lace_depth; /* How deep the lace hangs below the hem, where 1 is usual. Its pattern gets finer or coarser with it. For no lace, choose another edge. 0.2 to 1.5. */
    mp_integer layers; /* Tiers above each other, 1 to 8. */
    mp_number length; /* How long it is, where 1 is usual for the place. 0.3 to 2.0. */
    mp_number lift; /* Lets the hems fly up, as in a turn. 0.0 to 1.0. */
    mp_number opening; /* How much of the way around stays open in front, for an overskirt. Near the end only a ribbon is left, opposite to the open side. 0.0 to 0.92. */
    mp_number over; /* Of two ruffles at one place, the one with the higher number lies over the other. With equal numbers the newer one does. 0.0 to 9.0. */
    const char *place; /* For add: a skirt at the waist, a collar at the neck, puffed sleeves on both upper arms, or cuffs at both wrists. One of: waist, neck, sleeves, wrists. */
    mp_number points; /* How far the cloth runs out into points at its open ends and behind. 0.0 to 1.0. */
    const char *print; /* A picture on the cloth: card suits with gold trim, only the trim, dots, stripes or checks. One of: none, cardSuits, trim, dots, stripes, checks. */
    mp_number rise; /* How much shorter it is in front than behind. 0.0 to 0.8. */
    const char *ruffle; /* Name or UUID of the ruffle to change or remove. */
    mp_integer seed; /* Another number gives other folds, 0 to 1000000. */
    mp_number slit; /* Where a narrow opening begins on its way down, as a share of the length. Layers above it are closed. An opening from 0.3 on is open from the top. 0.0 to 0.9. */
    mp_number spread; /* How much of the way around the short part reaches. Small values make a slit. 0.15 to 1.0. */
    mp_number start; /* How far up it starts, in lengths of a cuff for cuffs. 0 is the usual place. Below 0 a collar sits lower, on the collar of the blouse. -0.5 to 3.0. */
    mp_number stiffness; /* For skirts that swing: from loose and slow to springy and quick. 0.0 to 1.0. */
    mp_flag stitches; /* A line of stitches above the edge. */
    const char *style; /* Begin with a finished look, at its own place. Other settings here change it. heavyCloth is an overskirt with broad, uneven folds, coatTails has a split behind. One of: layeredSkirt, cardSkirt, overskirt, heavyCloth, coatTails, collar, sleeves, cuffs. */
    mp_number swing; /* For skirts: how far they swing behind the hips in moves and settle afterwards. The front stays down. What lies over a skirt goes with it. At 0 they only follow the legs. 0.0 to 1.0. */
    mp_number swirl; /* How far the hems lag behind in a turn. Positive goes to the left of the wearer. -1.0 to 1.0. */
    mp_number symbol_rows; /* 0 prints hearts, clubs and diamonds at one height. Higher values alternate them between two rows and set them closer together. 0.0 to 1.0. */
    mp_number symbol_size; /* How large printed hearts, clubs and diamonds are. 1 is the usual size. 0.5 to 1.4. */
    mp_texts symbols; /* Printed symbols with places of their own instead of the even ones, up to 60. Each is a text: heart, club, diamond or spade, then tier (1 is the uppermost), angle (0 in front, positive to the wearer's left, -180 to 180), height (0 to 1), size (0.3 to 2) and, if you like, width (0.4 to 1.5, 1 is usual), such as heart 1 -20 0.5 0.8. They always stay whole. An empty list brings back the even ones. */
    mp_number tails; /* Splits a single layer behind into two tails, like those of a coat: how far up the split goes. Points then gives each tail one tip. 0.0 to 0.9. */
    mp_number top; /* How much of the length the smooth top layer covers, when there are several layers. 0.15 to 0.8. */
    mp_integer triangles; /* The most triangles it may have. 0 takes the limit away. If it is too small, the reply names the smallest that works. */
    const char *trim; /* Lace and stitches, such as #fff8e8. */
    mp_number waves; /* Large, uneven waves in the hems of a skirt or overskirt, with edges that curl up and show the inside. 0.0 to 1.0. */
} mp_tool_character_ruffle_settings;
/* Gather cloth into folds on a character: layered skirts, overskirts, collars, puffed sleeves and cuffs, with lace. It fits the body and its clothes and bends with it. Put clothes on first. One undo step. */
static inline mp_tool_reply mp_tool_character_ruffle(mp_scene *scene, mp_tool_character_ruffle_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "action", settings.action);
    mp_set_text(&w, "character", settings.character);
    mp_set_flag(&w, "bloomers", settings.bloomers);
    mp_set_number(&w, "bloomersLength", settings.bloomers_length);
    mp_set_number(&w, "border", settings.border);
    mp_set_text(&w, "color", settings.color);
    mp_set_number(&w, "creases", settings.creases);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_text(&w, "edge", settings.edge);
    mp_set_number(&w, "evenness", settings.evenness);
    mp_set_number(&w, "facing", settings.facing);
    mp_set_number(&w, "flare", settings.flare);
    mp_set_number(&w, "fullness", settings.fullness);
    mp_set_number(&w, "gathers", settings.gathers);
    mp_set_number(&w, "laceDepth", settings.lace_depth);
    mp_set_integer(&w, "layers", settings.layers);
    mp_set_number(&w, "length", settings.length);
    mp_set_number(&w, "lift", settings.lift);
    mp_set_number(&w, "opening", settings.opening);
    mp_set_number(&w, "over", settings.over);
    mp_set_text(&w, "place", settings.place);
    mp_set_number(&w, "points", settings.points);
    mp_set_text(&w, "print", settings.print);
    mp_set_number(&w, "rise", settings.rise);
    mp_set_text(&w, "ruffle", settings.ruffle);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_number(&w, "slit", settings.slit);
    mp_set_number(&w, "spread", settings.spread);
    mp_set_number(&w, "start", settings.start);
    mp_set_number(&w, "stiffness", settings.stiffness);
    mp_set_flag(&w, "stitches", settings.stitches);
    mp_set_text(&w, "style", settings.style);
    mp_set_number(&w, "swing", settings.swing);
    mp_set_number(&w, "swirl", settings.swirl);
    mp_set_number(&w, "symbolRows", settings.symbol_rows);
    mp_set_number(&w, "symbolSize", settings.symbol_size);
    mp_set_texts(&w, "symbols", settings.symbols);
    mp_set_number(&w, "tails", settings.tails);
    mp_set_number(&w, "top", settings.top);
    mp_set_integer(&w, "triangles", settings.triangles);
    mp_set_text(&w, "trim", settings.trim);
    mp_set_number(&w, "waves", settings.waves);
    return mp_tool(scene, "character_ruffle", mp_end(&w));
}

typedef struct {
    const char *character; /* Required. Name or UUID of the character, its armature or something it wears. Dress it first. */
    mp_flag bow; /* For a lacing: ends in a bow. */
    mp_flag closed; /* For points: true goes back to the first point. */
    mp_number detail; /* 0.5 is light for games, 1 is usual, 2 is for close-ups. */
    mp_number dip; /* For a corset: how far its lower edge comes to a point in front, in meters. */
    mp_number edge; /* 0 square to 1 round. */
    mp_integer eyelets; /* For a lacing: 2 to 40 pairs. */
    const char *fittings; /* JSON. Everything on the strap. This list takes the place of the old one. */
    const char *form; /* Default strap. lacing is a cord between two rows of eyelets, corset a bodice with boning, sole a thick sole with a heel for a boot. One of: strap, lacing, corset, sole. */
    mp_number height; /* How far up the part: 0 at its lower end to 1 at its upper end. */
    mp_integer holes; /* 0 to 24. */
    mp_number lean; /* Degrees that it leans to the front, -60 to 60. */
    const char *leather; /* Such as #6b4a2f. */
    const char *metal; /* The color of buckles and hooks. */
    const char *name; /* Name of a new strap. */
    mp_number overlap; /* How far the end goes on beyond the buckle, in meters. */
    mp_integer panels; /* For a corset: 4 to 32. */
    const char *part; /* The part of the body it goes around, or up along with span. One of: neck, chest, waist, hips, corset, left_upper_arm, right_upper_arm, left_forearm, right_forearm, left_shoulder, right_shoulder, left_foot, right_foot, left_thigh, right_thigh, left_shin, right_shin. */
    const char *points; /* JSON. Instead of a part: places on the surface that it runs along, in the space of the character. */
    mp_flag remove; /* True takes off the named strap, or all of them when none is named. */
    const char *set; /* A ready set. corset is the bodice with three buckled straps. belt is a tool belt with a pouch, vial, key, watch and a long strap with a ring. bracers are wide cuffs with two straps each. boots has soles, lacing and four straps. One of: corset, shoulders, belt, thigh, cuffs, bracers, boots. */
    mp_number span; /* 0 goes around the part. More goes up along it, over this share of the part. A lacing needs it. Over a shoulder: how far down both ends reach. */
    mp_flag stitched; /* A line of stitches along both edges. */
    const char *strap; /* Name or UUID of a strap it wears, to change or remove that one. Without it, a new strap is added. */
    mp_number sweep; /* Degrees that it goes around: 360 closes, less leaves both ends open. turn is then its middle. */
    mp_number thickness; /* Meters. For a lacing, of the cord. */
    const char *thread; /* The color of stitches and cords. */
    mp_number tilt; /* Degrees that it leans to the side, -60 to 60. */
    mp_number turn; /* Where it closes: degrees from the front of the body toward its left. 0 is the front. */
    mp_number width; /* Meters. For a lacing, from one row of eyelets to the other. For a corset or a sole, its height. */
} mp_tool_character_strap_settings;
/* Put belts, straps, cuffs, boot lacing, buckles and hanging pouches on a character, or change them. They lie on its clothes and move with it. One undo step. */
static inline mp_tool_reply mp_tool_character_strap(mp_scene *scene, mp_tool_character_strap_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "character", settings.character);
    mp_set_flag(&w, "bow", settings.bow);
    mp_set_flag(&w, "closed", settings.closed);
    mp_set_number(&w, "detail", settings.detail);
    mp_set_number(&w, "dip", settings.dip);
    mp_set_number(&w, "edge", settings.edge);
    mp_set_integer(&w, "eyelets", settings.eyelets);
    mp_set_json(&w, "fittings", settings.fittings);
    mp_set_text(&w, "form", settings.form);
    mp_set_number(&w, "height", settings.height);
    mp_set_integer(&w, "holes", settings.holes);
    mp_set_number(&w, "lean", settings.lean);
    mp_set_text(&w, "leather", settings.leather);
    mp_set_text(&w, "metal", settings.metal);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "overlap", settings.overlap);
    mp_set_integer(&w, "panels", settings.panels);
    mp_set_text(&w, "part", settings.part);
    mp_set_json(&w, "points", settings.points);
    mp_set_flag(&w, "remove", settings.remove);
    mp_set_text(&w, "set", settings.set);
    mp_set_number(&w, "span", settings.span);
    mp_set_flag(&w, "stitched", settings.stitched);
    mp_set_text(&w, "strap", settings.strap);
    mp_set_number(&w, "sweep", settings.sweep);
    mp_set_number(&w, "thickness", settings.thickness);
    mp_set_text(&w, "thread", settings.thread);
    mp_set_number(&w, "tilt", settings.tilt);
    mp_set_number(&w, "turn", settings.turn);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "character_strap", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh name or UUID. Its children are not included. */
    mp_integer after; /* Go on behind this vertex ID, for long lists. */
    mp_integer frame; /* Points as they show at this frame, with pose, shape keys and modifiers. Leave out for the mesh as you edit it. */
    mp_integer limit; /* 1 to 5000 points, default 500. */
    const char *space; /* world (default), or object for its own coordinates. One of: world, object. */
    mp_integers vertex_i_ds; /* Only these. Default all. */
} mp_tool_mesh_points_settings;
/* Read where the points of one mesh object are, such as one part of a character. Changes nothing. Vertex IDs are the ones other mesh tools use. */
static inline mp_tool_reply mp_tool_mesh_points(mp_scene *scene, mp_tool_mesh_points_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "after", settings.after);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_integer(&w, "limit", settings.limit);
    mp_set_text(&w, "space", settings.space);
    mp_set_integers(&w, "vertexIDs", settings.vertex_i_ds);
    return mp_tool(scene, "mesh_points", mp_end(&w));
}

typedef struct {
    const char *recipe; /* Required. JSON. */
    mp_texts allow_loss; /* Explicit approvals for this publish only. */
    const char *output_directory; /* New directory under an existing parent. Never overwrites. */
} mp_tool_collection_export_all_settings;
/* Preflight a version 1 collection batch or publish all jobs to one fresh directory. Omit outputDirectory to review without writing. */
static inline mp_tool_reply mp_tool_collection_export_all(mp_scene *scene, mp_tool_collection_export_all_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_json(&w, "recipe", settings.recipe);
    mp_set_texts(&w, "allowLoss", settings.allow_loss);
    mp_set_text(&w, "outputDirectory", settings.output_directory);
    return mp_tool(scene, "collection_export_all", mp_end(&w));
}

typedef struct {
    const char *collection; /* Limit results to one collection. One of: featured, learn, studies. */
    const char *query; /* Words in a title or description. */
} mp_tool_scene_examples_settings;
/* Browse installed gallery projects. Open a title with scene_open. */
static inline mp_tool_reply mp_tool_scene_examples(mp_scene *scene, mp_tool_scene_examples_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "collection", settings.collection);
    mp_set_text(&w, "query", settings.query);
    return mp_tool(scene, "scene_examples", mp_end(&w));
}

typedef struct {
    mp_integer limit; /* Most objects to return (1-200, default 40). */
    const char *match; /* Only objects with this text in their name, or this id or kind (mesh, light, camera, empty). */
    mp_integer offset; /* Objects to skip, to read on (default 0). */
} mp_tool_scene_inspect_settings;
/* See what is in the scene: counts, bounds, objects, materials, cameras, lights, clips, environment and selection. Large scenes come as an overview. Use match to see chosen objects in full. */
static inline mp_tool_reply mp_tool_scene_inspect(mp_scene *scene, mp_tool_scene_inspect_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_integer(&w, "limit", settings.limit);
    mp_set_text(&w, "match", settings.match);
    mp_set_integer(&w, "offset", settings.offset);
    return mp_tool(scene, "scene_inspect", mp_end(&w));
}

/* Run full topology, modifier stack, material/image resource, and animation validation on the scene. */
static inline mp_tool_reply mp_tool_scene_validate(mp_scene *scene) {
    return mp_tool(scene, "scene_validate", NULL);
}

typedef struct {
    const char *baseline_hash; /* Previously captured semanticHash to compare against. */
    mp_texts baseline_objects; /* Optional list of object names or UUIDs to diff against. */
} mp_tool_scene_diff_settings;
/* Compare the current scene's semanticHash and object summary against an optional baselineHash or baselineObjects list. */
static inline mp_tool_reply mp_tool_scene_diff(mp_scene *scene, mp_tool_scene_diff_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "baselineHash", settings.baseline_hash);
    mp_set_texts(&w, "baselineObjects", settings.baseline_objects);
    return mp_tool(scene, "scene_diff", mp_end(&w));
}

typedef struct {
    const char *kind; /* Required. Shape. One of: cube, plane, uvSphere, geoSphere, circle, cylinder, cone, torus. */
    mp_flag cap_ends; /* Cap cylinder/cone ends (default true). */
    mp_number depth; /* Plane, in meters. */
    mp_integer divisions; /* Geo sphere: pieces along each side of its 20 triangles, 1 to 256 (default 4). */
    mp_flag fan; /* Circle: triangles around the center instead of one face (default false). */
    mp_number height; /* Cylinder or cone, in meters. */
    mp_number major_radius; /* Torus ring, in meters. */
    const char *material; /* Material name or UUID. */
    mp_number minor_radius; /* Torus tube, in meters. */
    mp_integer minor_segments; /* Around the torus tube. */
    const char *name; /* Object name. */
    mp_number radius; /* Meters: sphere, cylinder, cone bottom, torus major. */
    mp_number radius_bottom; /* Cone, in meters. */
    mp_number radius_top; /* Cone, in meters. */
    mp_integer rings; /* Sphere ring count. */
    mp_vector rotation_degrees; /* Euler XYZ [rx,ry,rz]. */
    const char *scale; /* JSON. [sx,sy,sz] or one number. */
    mp_integer seg_x; /* Plane, along X. */
    mp_integer seg_z; /* Plane, along Z. */
    mp_integer segments; /* Segments around. */
    const char *size; /* JSON. Cube size [x,y,z] or one number, or plane size. */
    mp_vector translation; /* [x,y,z] in meters. */
    mp_number width; /* Plane, in meters. */
} mp_tool_object_add_primitive_settings;
/* Add a simple shape: cube, plane, uvSphere, geoSphere, circle, cylinder, cone or torus. */
static inline mp_tool_reply mp_tool_object_add_primitive(mp_scene *scene, mp_tool_object_add_primitive_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "kind", settings.kind);
    mp_set_flag(&w, "capEnds", settings.cap_ends);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_integer(&w, "divisions", settings.divisions);
    mp_set_flag(&w, "fan", settings.fan);
    mp_set_number(&w, "height", settings.height);
    mp_set_number(&w, "majorRadius", settings.major_radius);
    mp_set_text(&w, "material", settings.material);
    mp_set_number(&w, "minorRadius", settings.minor_radius);
    mp_set_integer(&w, "minorSegments", settings.minor_segments);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_number(&w, "radiusBottom", settings.radius_bottom);
    mp_set_number(&w, "radiusTop", settings.radius_top);
    mp_set_integer(&w, "rings", settings.rings);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_json(&w, "scale", settings.scale);
    mp_set_integer(&w, "segX", settings.seg_x);
    mp_set_integer(&w, "segZ", settings.seg_z);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_json(&w, "size", settings.size);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_primitive", mp_end(&w));
}

typedef struct {
    mp_number far_clip; /* Meters (default 1000). */
    mp_number focal_length_mm; /* As for 35 mm film (default 36). */
    const char *name; /* Camera name. */
    mp_number near_clip; /* Meters (default 0.05). */
    mp_number orthographic_width; /* Makes an orthographic camera this many meters wide. */
    mp_vector position; /* Place [x,y,z]. */
    mp_flag set_active; /* Render through it (default true). */
    mp_vector target; /* Point [x,y,z] to look at (default [0,0,0]). */
} mp_tool_object_add_camera_settings;
/* Add a camera at `position` that looks at `target`. */
static inline mp_tool_reply mp_tool_object_add_camera(mp_scene *scene, mp_tool_object_add_camera_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "farClip", settings.far_clip);
    mp_set_number(&w, "focalLengthMM", settings.focal_length_mm);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "nearClip", settings.near_clip);
    mp_set_number(&w, "orthographicWidth", settings.orthographic_width);
    mp_set_vector(&w, "position", settings.position);
    mp_set_flag(&w, "setActive", settings.set_active);
    mp_set_vector(&w, "target", settings.target);
    return mp_tool(scene, "object_add_camera", mp_end(&w));
}

typedef struct {
    mp_flag casts_shadows; /* Cast shadows. */
    mp_vector color; /* Linear [r,g,b] (default [1,1,1]). */
    mp_number height; /* Area: meters (default 1.5). */
    mp_number inner_cone_degrees; /* Spot (default 20). */
    mp_number intensity; /* Not watts: lux for directional (default 5), candela for point (50) and spot (80); area defaults to 18. Hundreds burn out a small scene. */
    const char *kind; /* Light kind. One of: directional, point, spot, area. */
    const char *name; /* Light name. */
    mp_number outer_cone_degrees; /* Spot (default 35). */
    mp_vector position; /* Place [x,y,z]. */
    mp_number range; /* Point and spot: how far the light reaches in meters. */
    mp_vector target; /* Point [x,y,z] to aim at (default [0,0,0]). */
    mp_number width; /* Area: meters (default 2). */
} mp_tool_object_add_light_settings;
/* Add a directional, point, spot or area light aimed at `target`. */
static inline mp_tool_reply mp_tool_object_add_light(mp_scene *scene, mp_tool_object_add_light_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_flag(&w, "castsShadows", settings.casts_shadows);
    mp_set_vector(&w, "color", settings.color);
    mp_set_number(&w, "height", settings.height);
    mp_set_number(&w, "innerConeDegrees", settings.inner_cone_degrees);
    mp_set_number(&w, "intensity", settings.intensity);
    mp_set_text(&w, "kind", settings.kind);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "outerConeDegrees", settings.outer_cone_degrees);
    mp_set_vector(&w, "position", settings.position);
    mp_set_number(&w, "range", settings.range);
    mp_set_vector(&w, "target", settings.target);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_light", mp_end(&w));
}

typedef struct {
    const char *name; /* Optional empty name. */
    mp_vector rotation_degrees; /* Euler XYZ [rx,ry,rz]. */
    const char *scale; /* JSON. [sx,sy,sz] or one number. */
    mp_vector translation; /* Translation [x,y,z] in meters. */
} mp_tool_object_add_empty_settings;
/* Add an empty, a null object as pivot or parent. */
static inline mp_tool_reply mp_tool_object_add_empty(mp_scene *scene, mp_tool_object_add_empty_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_json(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_empty", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Object name or UUID. */
    mp_flag relative; /* Add to the current values (default false). */
    mp_vector rotation_degrees; /* Euler XYZ [rx,ry,rz]. */
    const char *scale; /* JSON. [sx,sy,sz] or one number. */
    mp_vector translation; /* Translation [x,y,z] in meters. */
} mp_tool_object_transform_settings;
/* Set or offset an object's translation, rotationDegrees or scale. */
static inline mp_tool_reply mp_tool_object_transform(mp_scene *scene, mp_tool_object_transform_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "relative", settings.relative);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_json(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_transform", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Object name or UUID. */
    mp_texts alongside; /* More objects to copy along, such as a horse with its rider, so the copies stay together. */
    mp_flag linked; /* Share the mesh with the original (default false). */
    const char *new_name; /* Name of the copy. */
    mp_vector offset; /* Move the copy by [dx,dy,dz] meters (default 0). */
} mp_tool_object_duplicate_settings;
/* Duplicate an object. Without offset the copy stands on the original. A character gets bones and moves of its own and brings hair, clothes and what is attached, such as a sword. */
static inline mp_tool_reply mp_tool_object_duplicate(mp_scene *scene, mp_tool_object_duplicate_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_texts(&w, "alongside", settings.alongside);
    mp_set_flag(&w, "linked", settings.linked);
    mp_set_text(&w, "newName", settings.new_name);
    mp_set_vector(&w, "offset", settings.offset);
    return mp_tool(scene, "object_duplicate", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Child object name or UUID. */
    const char *parent; /* JSON. Name or UUID of the new parent, or null for the root. null clears it. */
    mp_flag preserve_world; /* Keep its place in the world (default true). */
} mp_tool_object_reparent_settings;
/* Put an object under a new parent, or at the root of the scene. */
static inline mp_tool_reply mp_tool_object_reparent(mp_scene *scene, mp_tool_object_reparent_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_json(&w, "parent", settings.parent);
    mp_set_flag(&w, "preserveWorld", settings.preserve_world);
    return mp_tool(scene, "object_reparent", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Object name or UUID to delete. */
    mp_flag keep_children; /* Keep the children and move them up (default false). */
} mp_tool_object_delete_settings;
/* Delete an object, with its children or without. */
static inline mp_tool_reply mp_tool_object_delete(mp_scene *scene, mp_tool_object_delete_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "keepChildren", settings.keep_children);
    return mp_tool(scene, "object_delete", mp_end(&w));
}

typedef struct {
    const char *new_name; /* Required. New non-empty name. */
    const char *object; /* Required. Object name or UUID. */
} mp_tool_object_rename_settings;
/* Rename an object. */
static inline mp_tool_reply mp_tool_object_rename(mp_scene *scene, mp_tool_object_rename_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "newName", settings.new_name);
    mp_set_text(&w, "object", settings.object);
    return mp_tool(scene, "object_rename", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
} mp_tool_object_make_unique_settings;
/* Clone a shared mesh into an independent unique mesh owned by this object. */
static inline mp_tool_reply mp_tool_object_make_unique(mp_scene *scene, mp_tool_object_make_unique_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    return mp_tool(scene, "object_make_unique", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_flag rotation; /* Apply rotation into vertices (default true). */
    mp_flag scale; /* Apply scale into vertices (default true). */
} mp_tool_object_apply_transform_settings;
/* Bake object rotation and/or scale directly into the base mesh geometry. */
static inline mp_tool_reply mp_tool_object_apply_transform(mp_scene *scene, mp_tool_object_apply_transform_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "rotation", settings.rotation);
    mp_set_flag(&w, "scale", settings.scale);
    return mp_tool(scene, "object_apply_transform", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_number angle_tolerance_degrees; /* Max angle from target direction in degrees (default 35). */
    const char *direction; /* Instead of words, all faces that look this way. One of: +X, -X, +Y, -Y, +Z, -Z, all. */
    const char *kind; /* What to select. By default what the words name. One of: faces, edges, points. */
    const char *part; /* The part in words. */
} mp_tool_mesh_select_faces_settings;
/* Find a part of a mesh by what it is, tell its IDs and light it up for the person. The other mesh tools and build_steps take the same words in 'part'. Which part, in words: top, bottom, left, right, front, back or sides, also with rim, as in "top rim". "vertical edges", "sharp edges", "open edges", "edges between top and sides", "faces facing up", "upper half", "above 80%", "material Oak", "group Lip", "bone Head", "near Handle within 0.02". Join with and, narrow with on, leave out with except. Front is +Z in the object's own axes. */
static inline mp_tool_reply mp_tool_mesh_select_faces(mp_scene *scene, mp_tool_mesh_select_faces_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "angleToleranceDegrees", settings.angle_tolerance_degrees);
    mp_set_text(&w, "direction", settings.direction);
    mp_set_text(&w, "kind", settings.kind);
    mp_set_text(&w, "part", settings.part);
    return mp_tool(scene, "mesh_select_faces", mp_end(&w));
}

typedef struct {
    mp_number distance; /* Required. Extrusion distance in meters. */
    const char *object; /* Required. Mesh object name or UUID. */
    mp_number angle_tolerance_degrees; /* Tolerance for faceDirection (default 35). */
    mp_vector custom_direction; /* Direction [dx,dy,dz] instead of the normals. */
    const char *face_direction; /* Faces that look this way: +X, -X, +Y, -Y, +Z, -Z or all. */
    mp_integers face_i_ds; /* Explicit face IDs to extrude. */
    mp_flag individual; /* Each face along its own normal, without customDirection (default false). */
    const char *part; /* The part in words, such as "top" or "front and left". See mesh_select_faces. */
} mp_tool_mesh_extrude_settings;
/* Extrude faces (by part, faceIDs, faceDirection or the current selection) by `distance`. */
static inline mp_tool_reply mp_tool_mesh_extrude(mp_scene *scene, mp_tool_mesh_extrude_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "distance", settings.distance);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "angleToleranceDegrees", settings.angle_tolerance_degrees);
    mp_set_vector(&w, "customDirection", settings.custom_direction);
    mp_set_text(&w, "faceDirection", settings.face_direction);
    mp_set_integers(&w, "faceIDs", settings.face_i_ds);
    mp_set_flag(&w, "individual", settings.individual);
    mp_set_text(&w, "part", settings.part);
    return mp_tool(scene, "mesh_extrude", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_number thickness; /* Required. Inset border thickness in meters. */
    mp_number angle_tolerance_degrees; /* Tolerance for faceDirection (default 35). */
    mp_number depth; /* Optional depth offset along face normal (default 0). */
    const char *face_direction; /* AI-ergonomic face selector (+X,-X,+Y,-Y,+Z,-Z,all). */
    mp_integers face_i_ds; /* Explicit face IDs to inset. */
    mp_flag individual; /* Give each face its own border, so the faces need not lie in one plane. Default false. */
    const char *part; /* The part in words, such as "top" or "front and left". See mesh_select_faces. */
} mp_tool_mesh_inset_settings;
/* Inset faces (by part, faceIDs, faceDirection or the current selection) by `thickness` and optional `depth`. */
static inline mp_tool_reply mp_tool_mesh_inset(mp_scene *scene, mp_tool_mesh_inset_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "thickness", settings.thickness);
    mp_set_number(&w, "angleToleranceDegrees", settings.angle_tolerance_degrees);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_text(&w, "faceDirection", settings.face_direction);
    mp_set_integers(&w, "faceIDs", settings.face_i_ds);
    mp_set_flag(&w, "individual", settings.individual);
    mp_set_text(&w, "part", settings.part);
    return mp_tool(scene, "mesh_inset", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_integer cuts; /* Number of cuts (default 1). */
    mp_integer edge_id; /* Starting edge ID (defaults to active edge or first mesh edge). */
    mp_number slide; /* Slide factor in [-1, 1] (default 0). */
} mp_tool_mesh_loop_cut_settings;
/* Insert one or more edge loop cuts across a quad ring starting at `edgeID`. */
static inline mp_tool_reply mp_tool_mesh_loop_cut(mp_scene *scene, mp_tool_mesh_loop_cut_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "cuts", settings.cuts);
    mp_set_integer(&w, "edgeID", settings.edge_id);
    mp_set_number(&w, "slide", settings.slide);
    return mp_tool(scene, "mesh_loop_cut", mp_end(&w));
}

typedef struct {
    const char *brush; /* Required. Sculpt brush kind. One of: draw, smooth, grab, inflate, mask, crease, pinch, clayStrips, flatten, snakeHook, twist, elasticGrab, scrape, clothFold, layer, blob, fill, nudge, slideRelax, multiplaneScrape, pose, faceSet, remesh. */
    const char *object; /* Required. Mesh object name or UUID. */
    mp_vectors points; /* Required. Ordered array of [x,y,z] stroke points. */
    mp_flag auto_triangulate; /* Automatically commit triangulation before sculpting if mesh has quads/ngons (default true). */
    mp_number detail_size; /* Enable dynamic topology with this target edge length. Required for remesh. */
    mp_integer face_set; /* Set that the faceSet brush paints. A new set by default. Invert erases. */
    mp_flag invert; /* Invert brush effect (default false). */
    mp_number layer_height; /* Height of the layer brush in object units. 0 follows the brush size. */
    mp_number plane_angle; /* Degrees between the planes of multiplaneScrape, 1 to 170 (default 60). */
    mp_doubles pressures; /* One value in 0 to 1 per point. */
    mp_texts protect; /* Leave parts alone automatically. faceSet and connected keep the stroke on the face set or connected part where it starts. openBorders, cavities and edges stay as they are. Pose uses only faceSet and connected. */
    mp_number protect_amount; /* How strongly cavities and edges are protected, 0 to 1 (default 1). */
    const char *radial_symmetry_axis; /* Axis for radialSymmetryCount (default y). One of: x, y, z. */
    mp_integer radial_symmetry_count; /* Repeat the stroke this many times around an axis (1-16, default 1). */
    mp_number radius; /* Brush radius in meters (default 0.5). */
    mp_number spacing; /* Distance between dabs relative to the radius, 0.05 to 4. */
    const char *stamp; /* Built-in grayscale stamp. One of: pores, cracks, scales, fabric, rock, skin. */
    mp_number stamp_angle; /* Turn of the stamp in degrees. */
    const char *stamp_path; /* Picture on disk to use as the stamp instead. White is high. Read at up to 1024 pixels a side. */
    const char *stamp_placement; /* upright repeats the stamp, along turns it with the stroke, rolled prints it like a paint roller, drag places one stamp from the first point with the size and turn of the last (default upright). One of: upright, along, rolled, drag. */
    mp_number stamp_random_turn; /* Random turn per dab, 0 to 1. */
    mp_number stamp_scale; /* Stamp size relative to the brush, 0.05 to 20 (default 1). */
    mp_number strength; /* Brush strength (default 0.5). */
    mp_flag symmetry_x; /* Enable X-axis mirror symmetry (default false). */
    mp_vector view_direction; /* World direction that the viewer looks in. Follows the surface by default. */
} mp_tool_mesh_sculpt_stroke_settings;
/* Apply a sculpt brush stroke across 3D points on a mesh (auto-triangulates if needed). Brushes can use a stamp and can protect face sets, connected parts, open borders, cavities or edges. */
static inline mp_tool_reply mp_tool_mesh_sculpt_stroke(mp_scene *scene, mp_tool_mesh_sculpt_stroke_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "brush", settings.brush);
    mp_set_text(&w, "object", settings.object);
    mp_set_vectors(&w, "points", settings.points);
    mp_set_flag(&w, "autoTriangulate", settings.auto_triangulate);
    mp_set_number(&w, "detailSize", settings.detail_size);
    mp_set_integer(&w, "faceSet", settings.face_set);
    mp_set_flag(&w, "invert", settings.invert);
    mp_set_number(&w, "layerHeight", settings.layer_height);
    mp_set_number(&w, "planeAngle", settings.plane_angle);
    mp_set_numbers(&w, "pressures", settings.pressures);
    mp_set_texts(&w, "protect", settings.protect);
    mp_set_number(&w, "protectAmount", settings.protect_amount);
    mp_set_text(&w, "radialSymmetryAxis", settings.radial_symmetry_axis);
    mp_set_integer(&w, "radialSymmetryCount", settings.radial_symmetry_count);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_number(&w, "spacing", settings.spacing);
    mp_set_text(&w, "stamp", settings.stamp);
    mp_set_number(&w, "stampAngle", settings.stamp_angle);
    mp_set_text(&w, "stampPath", settings.stamp_path);
    mp_set_text(&w, "stampPlacement", settings.stamp_placement);
    mp_set_number(&w, "stampRandomTurn", settings.stamp_random_turn);
    mp_set_number(&w, "stampScale", settings.stamp_scale);
    mp_set_number(&w, "strength", settings.strength);
    mp_set_flag(&w, "symmetryX", settings.symmetry_x);
    mp_set_vector(&w, "viewDirection", settings.view_direction);
    return mp_tool(scene, "mesh_sculpt_stroke", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
} mp_tool_mesh_inspect_settings;
/* Inspect detailed mesh topology and metrics: vertex/edge/face/triangle counts, bounds, signed volume, surface area, watertightness, and issues. */
static inline mp_tool_reply mp_tool_mesh_inspect(mp_scene *scene, mp_tool_mesh_inspect_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    return mp_tool(scene, "mesh_inspect", mp_end(&w));
}

typedef struct {
    const char *kind; /* Required. Modifier kind. One of: mirror, array, bevel, solidify, subdivide, simpleDeform, displace, shrinkwrap, transfer, lattice, weightedNormal, weld, boolean, remesh, decimate, smooth, wireframe, screw, curve, curveArray. */
    const char *object; /* Required. Mesh object name or UUID. */
    mp_number angle_degrees; /* Bevel: smallest angle (default 30). */
    const char *axis; /* Axis of mirror, simpleDeform, screw or shrinkwrap (without it, the nearest surface). curve, curveArray: object axis along the curve (default x). One of: x, y, z. */
    mp_flag bidirectional; /* Project both ways (default true). */
    mp_flag bisect; /* Mirror: cut off the negative side first (default true). */
    const char *boolean_op; /* Boolean operation. One of: union, difference, intersect. */
    mp_flag connected_only; /* Weld only connected vertices. */
    const char *corner; /* Bevel: how strips meet at a corner (default smooth). One of: smooth, flat, point. */
    mp_integer count; /* Array: copies in all (default 3). curveArray: with count spacing (default 8). */
    mp_flag create_rim; /* Solidify: close the rim (default true). */
    mp_number curve_offset; /* curve, curveArray: meters before the start (default 0). */
    const char *deform_mode; /* simpleDeform mode. One of: twist, bend, taper. */
    mp_number distance; /* curveArray: meters, with distance spacing (default 1). */
    mp_flag enabled; /* Turned on (default true). */
    mp_number factor; /* simpleDeform taper or smooth strength, 0 to 1. */
    const char *filter; /* Bevel: edge filter. One of: all, angle, sharp, weight. */
    mp_number gap; /* curveArray: meters between fitted copies (default 0). Negative overlaps them. */
    mp_integer iterations; /* Smooth: passes, 1 to 50 (default 3). */
    mp_flag keep_sharp; /* Preserve sharp edges. */
    mp_integer lattice_index; /* Lattice: corner of the 2 by 2 by 2 cage, 0 to 7. */
    mp_vector lattice_offset; /* Lattice: how far that corner moves. */
    mp_integer levels; /* Subdivide: levels (0-32, default 1), within the mesh budget. */
    mp_number max_distance; /* Longest search distance. 0 is unlimited. */
    mp_integer max_resolution; /* Remesh: largest grid, 16 to 192 (default 96). */
    const char *name; /* Modifier name. */
    mp_flag negative_direction; /* Project along the negative axis. */
    mp_number noise_scale; /* Displace: noise frequency (default 2.5). */
    const char *normal_mode; /* Normal weighting. One of: faceArea, cornerAngle, faceAreaAndAngle. */
    mp_number normal_threshold; /* Merge nearly equal weights. */
    mp_number normal_weight; /* Weight from 1 to 100. */
    mp_integer octaves; /* Displace: octaves, 1 to 8 (default 4). */
    mp_vector offset; /* Array: fixed step per copy [dx,dy,dz]. */
    const char *operation; /* Same as booleanOp. One of: union, difference, intersection. */
    mp_flag pin_boundary_corners; /* Subdivide: hold corner vertices on open boundaries. */
    mp_flag points; /* Bevel: cut corners instead of edges (default false). */
    mp_flag preserve_boundaries; /* Subdivide: keep open boundaries sharp (default true). */
    mp_number profile; /* Bevel: 0 hollow, 0.25 straight, 0.5 round (default), 1 square. */
    mp_number ratio; /* Decimate: share of faces to keep, 0.02 to 1 (default 0.5). */
    mp_vector relative_offset; /* Array: add multiples of the mesh dimensions. Fixed step defaults to zero when supplied. */
    mp_flag replace_original; /* Wireframe: struts replace the faces (default true). */
    mp_number roll_degrees; /* curve, curveArray: turn around the curve (default 0). */
    mp_vector rotation_degrees; /* Array: turn per copy [rx,ry,rz]. */
    mp_vector scale; /* Array: scale per copy [sx,sy,sz]. */
    mp_number screw_offset; /* Spin (screw): rise in meters (default 0). */
    mp_integer seed; /* Displace: seed (default 421). */
    mp_integer segments; /* Bevel: default 2. */
    mp_number solidify_offset; /* Solidify: offset in [-1, 1] (default 0). */
    const char *spacing; /* curveArray: count spreads copies evenly, distance keeps that distance, fit fills the curve. One of: count, distance, fit. */
    mp_integer steps; /* Spin (screw): steps, 3 to 128 (default 24). */
    mp_number strength; /* Displace: meters. Shrinkwrap and lattice: 0 to 1. */
    mp_flag stretch; /* curve: scale the mesh to the whole length of the curve (default false). */
    mp_number surface_offset; /* Shrinkwrap: distance from the surface. */
    const char *target; /* Same as targetObject. */
    const char *target_object; /* Target mesh of boolean, shrinkwrap or transfer, or the curve to follow. Name or UUID. */
    mp_number thickness; /* Solidify: meters (default 0.05). */
    const char *transfer_channel; /* Surface attribute. One of: uv, normal, mask, materialSlot. */
    mp_integer viewport_levels; /* Subdivide: levels in the viewport. */
    mp_number voxel_size; /* Remesh: meters (default 0.08). */
    mp_flag weld_center; /* Mirror: join the seam (default true). */
    mp_number weld_tolerance; /* Mirror: joins points this near, in meters (default 0.001). */
    mp_number width; /* Bevel: meters (default 0.05). */
} mp_tool_modifier_add_settings;
/* Add a non-destructive modifier to a mesh object. See kind. */
static inline mp_tool_reply mp_tool_modifier_add(mp_scene *scene, mp_tool_modifier_add_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "kind", settings.kind);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "angleDegrees", settings.angle_degrees);
    mp_set_text(&w, "axis", settings.axis);
    mp_set_flag(&w, "bidirectional", settings.bidirectional);
    mp_set_flag(&w, "bisect", settings.bisect);
    mp_set_text(&w, "booleanOp", settings.boolean_op);
    mp_set_flag(&w, "connectedOnly", settings.connected_only);
    mp_set_text(&w, "corner", settings.corner);
    mp_set_integer(&w, "count", settings.count);
    mp_set_flag(&w, "createRim", settings.create_rim);
    mp_set_number(&w, "curveOffset", settings.curve_offset);
    mp_set_text(&w, "deformMode", settings.deform_mode);
    mp_set_number(&w, "distance", settings.distance);
    mp_set_flag(&w, "enabled", settings.enabled);
    mp_set_number(&w, "factor", settings.factor);
    mp_set_text(&w, "filter", settings.filter);
    mp_set_number(&w, "gap", settings.gap);
    mp_set_integer(&w, "iterations", settings.iterations);
    mp_set_flag(&w, "keepSharp", settings.keep_sharp);
    mp_set_integer(&w, "latticeIndex", settings.lattice_index);
    mp_set_vector(&w, "latticeOffset", settings.lattice_offset);
    mp_set_integer(&w, "levels", settings.levels);
    mp_set_number(&w, "maxDistance", settings.max_distance);
    mp_set_integer(&w, "maxResolution", settings.max_resolution);
    mp_set_text(&w, "name", settings.name);
    mp_set_flag(&w, "negativeDirection", settings.negative_direction);
    mp_set_number(&w, "noiseScale", settings.noise_scale);
    mp_set_text(&w, "normalMode", settings.normal_mode);
    mp_set_number(&w, "normalThreshold", settings.normal_threshold);
    mp_set_number(&w, "normalWeight", settings.normal_weight);
    mp_set_integer(&w, "octaves", settings.octaves);
    mp_set_vector(&w, "offset", settings.offset);
    mp_set_text(&w, "operation", settings.operation);
    mp_set_flag(&w, "pinBoundaryCorners", settings.pin_boundary_corners);
    mp_set_flag(&w, "points", settings.points);
    mp_set_flag(&w, "preserveBoundaries", settings.preserve_boundaries);
    mp_set_number(&w, "profile", settings.profile);
    mp_set_number(&w, "ratio", settings.ratio);
    mp_set_vector(&w, "relativeOffset", settings.relative_offset);
    mp_set_flag(&w, "replaceOriginal", settings.replace_original);
    mp_set_number(&w, "rollDegrees", settings.roll_degrees);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_number(&w, "screwOffset", settings.screw_offset);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_number(&w, "solidifyOffset", settings.solidify_offset);
    mp_set_text(&w, "spacing", settings.spacing);
    mp_set_integer(&w, "steps", settings.steps);
    mp_set_number(&w, "strength", settings.strength);
    mp_set_flag(&w, "stretch", settings.stretch);
    mp_set_number(&w, "surfaceOffset", settings.surface_offset);
    mp_set_text(&w, "target", settings.target);
    mp_set_text(&w, "targetObject", settings.target_object);
    mp_set_number(&w, "thickness", settings.thickness);
    mp_set_text(&w, "transferChannel", settings.transfer_channel);
    mp_set_integer(&w, "viewportLevels", settings.viewport_levels);
    mp_set_number(&w, "voxelSize", settings.voxel_size);
    mp_set_flag(&w, "weldCenter", settings.weld_center);
    mp_set_number(&w, "weldTolerance", settings.weld_tolerance);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "modifier_add", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    const char *modifier_id; /* Modifier UUID. */
    const char *modifier_name; /* Modifier name (used if modifierID omitted). */
} mp_tool_modifier_remove_settings;
/* Remove a modifier from a mesh object by modifierID or modifierName. */
static inline mp_tool_reply mp_tool_modifier_remove(mp_scene *scene, mp_tool_modifier_remove_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "modifierID", settings.modifier_id);
    mp_set_text(&w, "modifierName", settings.modifier_name);
    return mp_tool(scene, "modifier_remove", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    const char *modifier_id; /* Target modifier UUID. */
    const char *modifier_name; /* Target modifier name (if both omitted, applies all modifiers). */
} mp_tool_modifier_apply_through_settings;
/* Bake the modifier stack up to and including the specified modifier into a unique base mesh. */
static inline mp_tool_reply mp_tool_modifier_apply_through(mp_scene *scene, mp_tool_modifier_apply_through_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "modifierID", settings.modifier_id);
    mp_set_text(&w, "modifierName", settings.modifier_name);
    return mp_tool(scene, "modifier_apply_through", mp_end(&w));
}

typedef struct {
    const char *method; /* Required. Projection method. One of: planar, box, cylindrical. */
    const char *object; /* Required. Mesh object name or UUID. */
    const char *axis; /* Projection axis for planar/cylindrical. One of: x, y, z. */
    mp_number scale; /* UV scale factor (default 1.0). */
} mp_tool_uv_project_settings;
/* Project UV coordinates onto a mesh using planar, box, or cylindrical projection. */
static inline mp_tool_reply mp_tool_uv_project(mp_scene *scene, mp_tool_uv_project_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "method", settings.method);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "axis", settings.axis);
    mp_set_number(&w, "scale", settings.scale);
    return mp_tool(scene, "uv_project", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_flag auto_mark_seams; /* Mark seams if none exist, and add cuts where a piece would fold over itself (default true). With false, only the present seams count and pieces may overlap. */
    mp_integer padding_pixels; /* Island gutter padding in pixels (default 4). */
    mp_integer texture_size; /* Target texture resolution for packing padding (default 2048). */
} mp_tool_uv_unwrap_and_pack_settings;
/* Unwrap mesh UVs via LSCM (with optional automatic seam marking) and pack UV islands cleanly. With automatic seams, no face ends up on top of another: whatever would fold gets further cuts. */
static inline mp_tool_reply mp_tool_uv_unwrap_and_pack(mp_scene *scene, mp_tool_uv_unwrap_and_pack_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "autoMarkSeams", settings.auto_mark_seams);
    mp_set_integer(&w, "paddingPixels", settings.padding_pixels);
    mp_set_integer(&w, "textureSize", settings.texture_size);
    return mp_tool(scene, "uv_unwrap_and_pack", mp_end(&w));
}

typedef struct {
    mp_doubles base_color; /* Linear [r,g,b] or [r,g,b,a]. */
    mp_number clearcoat; /* Clearcoat, 0 to 1. */
    mp_number clearcoat_roughness; /* Clearcoat roughness, 0 to 1. */
    mp_number dispersion; /* Rainbow fire, as in a diamond, 0 to 1 (default 0). */
    mp_flag double_sided; /* Default false. */
    mp_vector emissive; /* Linear [r,g,b]. */
    mp_number ior; /* Index of refraction (default 1.5). */
    mp_number iridescence; /* Thin-film color shift, as on a soap bubble, 0 to 1 (default 0). */
    mp_number iridescence_thickness_nm; /* Film thickness in nanometers, 100 to 1200 (default 420). */
    mp_number metallic; /* Metallic, 0 to 1. */
    const char *name; /* Material name. */
    mp_number pattern_scale; /* Pattern frequency, 0.05 to 100 (default 2.5). */
    const char *preset; /* Material preset. One of: brushedAluminum, clearcoatRed, frostedGlass, matteCeramic, warmOak, darkStone, gold, chrome. */
    mp_number roughness; /* Roughness, 0 to 1. */
    mp_number skin_detail; /* Normal detail multiplier from 0 to 2. Enables skin. */
    mp_flag skin_mask; /* Use packed roughness texture red as a strength mask. Enables skin. */
    mp_vector skin_radius_mm; /* Opt in to skin with RGB distances in mm, each 0.05 to 10. Use subsurface for strength. Edit via automation_run material.set, [0,0,0] resets. */
    mp_number soft_edges; /* How wide hard edges look rounded, in scene units, without more triangles: 0.004 for a sword, 0.012 for a crate. texture_set bakes it into the normal map (default 0). */
    mp_number subsurface; /* Light through skin, wax or leaves, 0 to 1 (default 0). */
    mp_vector subsurface_color; /* Linear [r,g,b] (default [1, 0.42, 0.22]). */
    const char *surface_pattern; /* Pattern that needs no texture (default none). One of: none, marble, woodGrain, checker, brushedMetal, terrazzo, brick, carbonWeave, waterRipples, hammeredMetal, hexMosaic, stainedGlass, damascusSteel, circuitTrace, scales, herringbone, goldFiligree, crackedIce, knittedFabric, cobblestone, moroccanZellige, obsidianLava, aztecCarving, bioluminescentCircuit, artDecoChevron, holographicPrism, crackedEarth, wovenRattan, emeraldMoss, celticKnot, motherOfPearl, porcelainKintsugi, bioluminescentRunes, terracottaRoofTile, bioluminescentCoral, venetianPlaster, starryOpal, quiltedLeather, stainedOakPlanks, cloisonneEnamel, celestialStarfield. */
    mp_number tint_depth; /* How far light travels in clear material to get the base color, in scene units: thin honey pale, deep honey dark. 0 tints only the surface (default). */
    mp_number transmission; /* Light through glass, 0 to 1. */
} mp_tool_material_create_settings;
/* Create a material, from a preset or your own values. */
static inline mp_tool_reply mp_tool_material_create(mp_scene *scene, mp_tool_material_create_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_numbers(&w, "baseColor", settings.base_color);
    mp_set_number(&w, "clearcoat", settings.clearcoat);
    mp_set_number(&w, "clearcoatRoughness", settings.clearcoat_roughness);
    mp_set_number(&w, "dispersion", settings.dispersion);
    mp_set_flag(&w, "doubleSided", settings.double_sided);
    mp_set_vector(&w, "emissive", settings.emissive);
    mp_set_number(&w, "ior", settings.ior);
    mp_set_number(&w, "iridescence", settings.iridescence);
    mp_set_number(&w, "iridescenceThicknessNM", settings.iridescence_thickness_nm);
    mp_set_number(&w, "metallic", settings.metallic);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "patternScale", settings.pattern_scale);
    mp_set_text(&w, "preset", settings.preset);
    mp_set_number(&w, "roughness", settings.roughness);
    mp_set_number(&w, "skinDetail", settings.skin_detail);
    mp_set_flag(&w, "skinMask", settings.skin_mask);
    mp_set_vector(&w, "skinRadiusMM", settings.skin_radius_mm);
    mp_set_number(&w, "softEdges", settings.soft_edges);
    mp_set_number(&w, "subsurface", settings.subsurface);
    mp_set_vector(&w, "subsurfaceColor", settings.subsurface_color);
    mp_set_text(&w, "surfacePattern", settings.surface_pattern);
    mp_set_number(&w, "tintDepth", settings.tint_depth);
    mp_set_number(&w, "transmission", settings.transmission);
    return mp_tool(scene, "material_create", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    const char *material; /* JSON. Material name or UUID, or null for none. null clears it. */
    mp_integer slot; /* Slot index (default 0). */
} mp_tool_material_assign_settings;
/* Give a slot of an object a material. */
static inline mp_tool_reply mp_tool_material_assign(mp_scene *scene, mp_tool_material_assign_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_json(&w, "material", settings.material);
    mp_set_integer(&w, "slot", settings.slot);
    return mp_tool(scene, "material_assign", mp_end(&w));
}

typedef struct {
    mp_number ambient_intensity; /* Ambient/IBL intensity (>= 0). */
    mp_vector background_color; /* Background, linear [r,g,b]. */
    mp_number exposure_stops; /* Exposure in EV stops. */
    mp_flag full_sky_light; /* Final pictures get all the light of a sun in the sky. On in new scenes, off in older projects, which look darker under sunny skies. */
    mp_number hdri_background_blur; /* HDRI blur, 0 to 1. */
    mp_number hdri_rotation_degrees; /* HDRI turn in degrees. */
    mp_flag hdri_visible_in_background; /* Show the HDRI in the background. */
    const char *preset; /* Lighting preset. One of: studio, daylight, keyFillRim, sunset, courtyard, auroraNight, cosmicNebula, marsDustSky, emeraldForest, alpineDawn, imperialTwilight, tropicalLagoon, cyberRainStorm, andeanCloudSea, goldenSaharaDunes, bioluminescentTwilight, sunlitCoralAtoll, snowyMountainPeak, enchantedBiolumForest, transparent. */
    mp_flag soft_aurora; /* Gentle northern lights for auroraNight (default there). False gives the bright ones of older projects, about ten times the light. */
    mp_number sun_shafts; /* Sunbeams in haze and fog, 0 to 1. Needs fog and a sun that casts shadows. */
    mp_number water_light; /* Lines of sunlight under water, 0 to 1. New scenes have 1, older projects 0. Needs a sun and a clear material with an IOR near 1.33. */
} mp_tool_environment_set_settings;
/* Set the sky and its light: preset, exposure, ambient light and HDRI. A preset with a sky shows it, and a new project's untouched key light becomes its sun. */
static inline mp_tool_reply mp_tool_environment_set(mp_scene *scene, mp_tool_environment_set_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "ambientIntensity", settings.ambient_intensity);
    mp_set_vector(&w, "backgroundColor", settings.background_color);
    mp_set_number(&w, "exposureStops", settings.exposure_stops);
    mp_set_flag(&w, "fullSkyLight", settings.full_sky_light);
    mp_set_number(&w, "hdriBackgroundBlur", settings.hdri_background_blur);
    mp_set_number(&w, "hdriRotationDegrees", settings.hdri_rotation_degrees);
    mp_set_flag(&w, "hdriVisibleInBackground", settings.hdri_visible_in_background);
    mp_set_text(&w, "preset", settings.preset);
    mp_set_flag(&w, "softAurora", settings.soft_aurora);
    mp_set_number(&w, "sunShafts", settings.sun_shafts);
    mp_set_number(&w, "waterLight", settings.water_light);
    return mp_tool(scene, "environment_set", mp_end(&w));
}

typedef struct {
    const char *operation; /* Required. Operation One of: inspect, migrate, set, clear, bake. */
    const char *clip; /* Clip name or UUID, defaults to active. */
    const char *settings; /* JSON. */
} mp_tool_clip_action_settings;
/* Inspect, layer, edit or sample an action. Migrate builds an equivalent strip. Bake creates a separate motion clip and preserves the editable source. For keys, curve modifiers and camera markers use animation_edit and animation_markers. */
static inline mp_tool_reply mp_tool_clip_action(mp_scene *scene, mp_tool_clip_action_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "operation", settings.operation);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_json(&w, "settings", settings.settings);
    return mp_tool(scene, "clip_action", mp_end(&w));
}

typedef struct {
    const char *name; /* Required. Clip name. */
    mp_integer end_frame; /* End frame inclusive. By default 47, or the last frame of smoke and fire that goes on longer. */
    mp_integer fps; /* Frames per second (1-120, default 24). */
    mp_integer start_frame; /* Start frame (default 0). */
    mp_integer terminal_key_frame; /* Optional seamless loop terminal key frame (e.g. endFrame + 1). */
} mp_tool_clip_create_settings;
/* Create a new rational-tick animation clip. */
static inline mp_tool_reply mp_tool_clip_create(mp_scene *scene, mp_tool_clip_create_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "name", settings.name);
    mp_set_integer(&w, "endFrame", settings.end_frame);
    mp_set_integer(&w, "fps", settings.fps);
    mp_set_integer(&w, "startFrame", settings.start_frame);
    mp_set_integer(&w, "terminalKeyFrame", settings.terminal_key_frame);
    return mp_tool(scene, "clip_create", mp_end(&w));
}

typedef struct {
    const char *channel; /* Required. Track channel. One of: translation, rotation, scale, lightIntensity, cameraFocalLength. */
    mp_integer frame; /* Required. Integer frame index. */
    const char *object; /* Required. Target object name or UUID. */
    const char *value; /* Required. JSON. Value: [x,y,z] for translation/scale, [rx,ry,rz] Euler degrees or [x,y,z,w] quat for rotation, or scalar for lightIntensity/cameraFocalLength. */
    const char *clip; /* Clip name or UUID (defaults to active clip). */
    const char *interpolation; /* Interpolation mode (default linear). One of: step, linear, cubicHermite. */
} mp_tool_keyframe_insert_settings;
/* Insert or replace an animation keyframe on an object's translation, rotation, scale, lightIntensity, or cameraFocalLength track. */
static inline mp_tool_reply mp_tool_keyframe_insert(mp_scene *scene, mp_tool_keyframe_insert_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "channel", settings.channel);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_text(&w, "object", settings.object);
    mp_set_json(&w, "value", settings.value);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_text(&w, "interpolation", settings.interpolation);
    return mp_tool(scene, "keyframe_insert", mp_end(&w));
}

typedef struct {
    const char *clip; /* Clip name or UUID (defaults to active clip). */
    mp_integer frame; /* Frame index to evaluate (default 0). */
    const char *object; /* Optional object name or UUID to inspect in detail. */
} mp_tool_pose_evaluate_settings;
/* Return evaluated world position, matrix and bounds at a clip frame. rawWorldPosition is the pre-constraint origin. */
static inline mp_tool_reply mp_tool_pose_evaluate(mp_scene *scene, mp_tool_pose_evaluate_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_text(&w, "object", settings.object);
    return mp_tool(scene, "pose_evaluate", mp_end(&w));
}

typedef struct {
    const char *aov_dir; /* Folder for path tracer passes: albedo, normal and depth (PNG), beauty-linear.tiff. */
    mp_number aperture_f_stop; /* Depth of field (0 = all sharp). Default from the camera, then the project. */
    mp_integer bounces; /* Path tracer: 1-16, default 6. */
    const char *camera; /* Camera name or UUID. */
    const char *clip; /* Clip name or UUID. */
    mp_flag denoise; /* Denoise traces (default true). */
    const char *engine; /* Default raster. One of: raster, pathtracer. */
    mp_flag estimate_only; /* Estimate time and memory above 4096 px. Ask first. */
    mp_number focus_distance; /* Meters. Default as for apertureFStop. */
    mp_integer frame; /* Default 0. */
    mp_integer height; /* Pixels, like width. */
    mp_flag include_base64_image; /* Include image (default true). */
    const char *output_path; /* PNG path. */
    const char *portrait_character; /* Fitted portrait body name or UUID for portraitMode, portraitLighting or orbit. Film and traced also accept a standalone Head II name or portraitID. Preview only. */
    const char *portrait_finish; /* Optional pathtracer PNG finish using local Blender 5.3 libraries. oidn replaces native denoising, agx replaces tone mapping, oidnAgx does both. Opaque full stills up to 2.5 MP, denoise on, at least 2 spp. No AOVs, motion blur or compositor. One of: oidn, agx, oidnAgx. */
    const char *portrait_lighting; /* With portraitCharacter and clip, audition the fitted rig’s static lamp intensities on the requested take. Preview only. Omit viewLight. One of: studio, sun, side. */
    const char *portrait_mode; /* For standalone or fitted Head II, use portraitCharacter, camera and clip. Film uses sceneLit raster. Traced matches the native 512 × 640 preview with eight samples, four bounces and native denoising. Omit engine, size, sample, shading, finish and lighting overrides. Other fitted portraits support bare, clay or both. One of: bare, clay, bareClay, film, traced. */
    mp_number portrait_pitch; /* Orbit elevation in degrees from –50 to 50. Positive looks down from above. */
    mp_number portrait_yaw; /* Orbit Front or Gaze front around the fitted head, –180 to 180 degrees. Give portraitCharacter, camera and clip. Preview only. */
    mp_number portrait_zoom; /* Dolly magnification for Front or Gaze front from 0.65 to 2.5. Default 1. */
    const char *quality; /* Tracing preset. Explicit settings win. One of: draft, good, final. */
    mp_doubles region; /* Only a part of the picture: left, top, width, height, each 0 to 1. Exported passes stay whole. */
    mp_integer samples; /* For raster: 1 or 4 (default 1). */
    mp_flag scene_glow; /* Traced glow. Project default or true. */
    const char *shading_mode; /* Default sceneLit. One of: wireframe, solid, materialPreview, sceneLit, pathTraced. */
    mp_number shutter; /* Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project. */
    const char *size; /* Instead of width and height. One of: HD, 4K, 8K, 16K. */
    mp_integer spp; /* Tracing samples/pixel, 1–4096. Project default or 32. */
    mp_number tame_dots; /* Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting. */
    mp_flag transparent; /* Transparent background. */
    const char *view_light; /* Preview light for scenes without lights or sky. One of: gallery, galleryNight, goldenHour, goldenHourNight, showroom, showroomNight. */
    mp_integer width; /* Pixels, 16-4096 (default 512). Up to 16384 with pathtracer and outputPath. */
} mp_tool_render_frame_settings;
/* Render locally. Use render_dispatch for remote shots. */
static inline mp_tool_reply mp_tool_render_frame(mp_scene *scene, mp_tool_render_frame_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "aovDir", settings.aov_dir);
    mp_set_number(&w, "apertureFStop", settings.aperture_f_stop);
    mp_set_integer(&w, "bounces", settings.bounces);
    mp_set_text(&w, "camera", settings.camera);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_flag(&w, "denoise", settings.denoise);
    mp_set_text(&w, "engine", settings.engine);
    mp_set_flag(&w, "estimateOnly", settings.estimate_only);
    mp_set_number(&w, "focusDistance", settings.focus_distance);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_integer(&w, "height", settings.height);
    mp_set_flag(&w, "includeBase64Image", settings.include_base64_image);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_text(&w, "portraitCharacter", settings.portrait_character);
    mp_set_text(&w, "portraitFinish", settings.portrait_finish);
    mp_set_text(&w, "portraitLighting", settings.portrait_lighting);
    mp_set_text(&w, "portraitMode", settings.portrait_mode);
    mp_set_number(&w, "portraitPitch", settings.portrait_pitch);
    mp_set_number(&w, "portraitYaw", settings.portrait_yaw);
    mp_set_number(&w, "portraitZoom", settings.portrait_zoom);
    mp_set_text(&w, "quality", settings.quality);
    mp_set_numbers(&w, "region", settings.region);
    mp_set_integer(&w, "samples", settings.samples);
    mp_set_flag(&w, "sceneGlow", settings.scene_glow);
    mp_set_text(&w, "shadingMode", settings.shading_mode);
    mp_set_number(&w, "shutter", settings.shutter);
    mp_set_text(&w, "size", settings.size);
    mp_set_integer(&w, "spp", settings.spp);
    mp_set_number(&w, "tameDots", settings.tame_dots);
    mp_set_flag(&w, "transparent", settings.transparent);
    mp_set_text(&w, "viewLight", settings.view_light);
    mp_set_integer(&w, "width", settings.width);
    return mp_tool(scene, "render_frame", mp_end(&w));
}

typedef struct {
    const char *clip; /* Clip name or UUID. */
    mp_integer frame; /* Default 0. */
    mp_integer height; /* Pixels (default 1024). */
    mp_flag include_base64_image; /* Include image (default true). */
    const char *output_path; /* PNG path. */
    mp_integer samples; /* Samples per pixel: 1 or 4 (default 1). */
    const char *shading_mode; /* Default sceneLit. One of: wireframe, solid, materialPreview, sceneLit. */
    mp_integer width; /* Pixels (default 1024). */
} mp_tool_render_multiview_contact_sheet_settings;
/* Render labeled front (+Z), right (+X), top (+Y) and perspective views. */
static inline mp_tool_reply mp_tool_render_multiview_contact_sheet(mp_scene *scene, mp_tool_render_multiview_contact_sheet_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_integer(&w, "height", settings.height);
    mp_set_flag(&w, "includeBase64Image", settings.include_base64_image);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_integer(&w, "samples", settings.samples);
    mp_set_text(&w, "shadingMode", settings.shading_mode);
    mp_set_integer(&w, "width", settings.width);
    return mp_tool(scene, "render_multiview_contact_sheet", mp_end(&w));
}

typedef struct {
    const char *output_path; /* Required. Destination movie file path (.mp4 or .mov). */
    mp_number aperture_f_stop; /* Depth-of-field f-stop (0 = sharp). Defaults to the camera's own, then the project's. */
    const char *background_video; /* Optional original local movie path from match_video. Composite it behind the rendered objects at the matched clip rate. Use the movie's aspect ratio. No audio. */
    mp_integer bounces; /* Path tracer maximum bounces (1-16, default 6). */
    const char *camera; /* Optional camera object name or UUID. */
    const char *clip; /* Clip name or UUID (defaults to active clip). */
    mp_flag denoise; /* Remove path tracer noise (default true). */
    mp_integer end_frame; /* End frame inclusive (defaults to clip endFrame or 23). */
    const char *engine; /* Render engine (default raster). One of: raster, pathtracer. */
    mp_number focus_distance; /* Focus distance in meters. Defaults to the camera's own, then the project's. */
    const char *foreground_mask; /* JSON. A polygon in the original video that stays in front of objects and shadows. Ordered keys blend between frames and hold at each end. Requires backgroundVideo. */
    const char *format; /* Output movie format. Without it the ending of outputPath decides: .mp4 is mp4H264, .mov is proRes422. One of: mp4H264, mp4HEVC, proRes422, proRes4444. */
    mp_integer height; /* Movie height in pixels (default 360, even for H.264/HEVC). */
    mp_flag overwrite; /* Overwrite existing output file (default true). */
    const char *quality; /* Path tracer quality. spp, bounces and denoise still win. One of: draft, good, final. */
    mp_integer samples; /* Samples per pixel: 1 or 4 (default 1). */
    mp_flag scene_glow; /* Path tracer: the scene's glow, as in the live view. Default from the project, or true. */
    const char *shading_mode; /* Default sceneLit. One of: wireframe, solid, materialPreview, sceneLit. */
    mp_flag shadow_catcher; /* Cast soft shadows from visible meshes onto the matched video's floor (Y = 0). Requires backgroundVideo. */
    mp_vector shadow_direction; /* Optional world direction of the light rays [x, negative y, z]. Otherwise uses the brightest downward sun or a studio angle. Requires shadowCatcher. */
    mp_number shadow_strength; /* Shadow darkness in linear light, 0–1 (default 0.6). Requires shadowCatcher. */
    mp_number shutter; /* Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project. */
    mp_integer spp; /* Path tracer samples per pixel (1-4096). Defaults to the project's Realistic settings, or 32. */
    mp_integer start_frame; /* Start frame (defaults to clip startFrame or 0). */
    mp_number tame_dots; /* Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting. */
    mp_integer width; /* Movie width in pixels (default 640, even for H.264/HEVC/ProRes422). */
} mp_tool_render_movie_settings;
/* Render an animated frame range and encode it natively into MP4 (H.264/HEVC) or QuickTime ProRes (.mov). */
static inline mp_tool_reply mp_tool_render_movie(mp_scene *scene, mp_tool_render_movie_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_number(&w, "apertureFStop", settings.aperture_f_stop);
    mp_set_text(&w, "backgroundVideo", settings.background_video);
    mp_set_integer(&w, "bounces", settings.bounces);
    mp_set_text(&w, "camera", settings.camera);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_flag(&w, "denoise", settings.denoise);
    mp_set_integer(&w, "endFrame", settings.end_frame);
    mp_set_text(&w, "engine", settings.engine);
    mp_set_number(&w, "focusDistance", settings.focus_distance);
    mp_set_json(&w, "foregroundMask", settings.foreground_mask);
    mp_set_text(&w, "format", settings.format);
    mp_set_integer(&w, "height", settings.height);
    mp_set_flag(&w, "overwrite", settings.overwrite);
    mp_set_text(&w, "quality", settings.quality);
    mp_set_integer(&w, "samples", settings.samples);
    mp_set_flag(&w, "sceneGlow", settings.scene_glow);
    mp_set_text(&w, "shadingMode", settings.shading_mode);
    mp_set_flag(&w, "shadowCatcher", settings.shadow_catcher);
    mp_set_vector(&w, "shadowDirection", settings.shadow_direction);
    mp_set_number(&w, "shadowStrength", settings.shadow_strength);
    mp_set_number(&w, "shutter", settings.shutter);
    mp_set_integer(&w, "spp", settings.spp);
    mp_set_integer(&w, "startFrame", settings.start_frame);
    mp_set_number(&w, "tameDots", settings.tame_dots);
    mp_set_integer(&w, "width", settings.width);
    return mp_tool(scene, "render_movie", mp_end(&w));
}

typedef struct {
    mp_flag accept_losses; /* Approve the reported losses for this copy. Default false. Errors still block saving. */
    mp_flag editable_motion; /* Keep supported IK controls and animation strips editable. Default false for solved poses. */
    const char *output_path; /* New local .blend file in an existing folder. Omit for preflight. */
} mp_tool_export_blend_settings;
/* Review or save a Blender scene copy. Omit outputPath to inspect errors, losses and notes. Only accept reviewed losses. Never overwrites a file. */
static inline mp_tool_reply mp_tool_export_blend(mp_scene *scene, mp_tool_export_blend_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_flag(&w, "acceptLosses", settings.accept_losses);
    mp_set_flag(&w, "editableMotion", settings.editable_motion);
    mp_set_text(&w, "outputPath", settings.output_path);
    return mp_tool(scene, "export_blend", mp_end(&w));
}

typedef struct {
    const char *output_path; /* Required. Path of the .glb file. */
    mp_texts allow_loss; /* Approved losses: lighting, optics, materials, animation, hierarchy or all. */
    mp_flag blinking; /* Write automatic blinking into the clips (default true). False when the game blinks the eyes itself. */
    const char *clip; /* Clip name or UUID. Export just this animation, or use it for poseFrame. Omit for all animations or the active pose. */
    mp_flag motion_pivots; /* Add rigid parents for root motion in a single clip (default false). Returns changed node paths in motionPathChanges. */
    mp_flag overwrite; /* Default true. */
    mp_integer pose_frame; /* Export the finished shape at this frame, without animation or skins. */
} mp_tool_export_glb_settings;
/* Export the scene as binary glTF 2.0 (.glb). For a game engine, with detail levels, collision or FBX, use game_asset_export. */
static inline mp_tool_reply mp_tool_export_glb(mp_scene *scene, mp_tool_export_glb_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_texts(&w, "allowLoss", settings.allow_loss);
    mp_set_flag(&w, "blinking", settings.blinking);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_flag(&w, "motionPivots", settings.motion_pivots);
    mp_set_flag(&w, "overwrite", settings.overwrite);
    mp_set_integer(&w, "poseFrame", settings.pose_frame);
    return mp_tool(scene, "export_glb", mp_end(&w));
}

typedef struct {
    const char *output_path; /* Required. Destination .obj file path. */
    mp_texts allow_loss; /* Approved losses: lighting, optics, materials, animation, hierarchy or all. */
    mp_flag children; /* false writes the named object alone. Default true. */
    const char *object; /* Name or UUID of the object to export, with its children. Default the whole scene. */
    mp_flag overwrite; /* Default true. */
} mp_tool_export_obj_settings;
/* Export the scene (or a specific object) to Wavefront .obj with explicit loss approval. */
static inline mp_tool_reply mp_tool_export_obj(mp_scene *scene, mp_tool_export_obj_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_texts(&w, "allowLoss", settings.allow_loss);
    mp_set_flag(&w, "children", settings.children);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "overwrite", settings.overwrite);
    return mp_tool(scene, "export_obj", mp_end(&w));
}

typedef struct {
    const char *output_path; /* Required. Destination .usdz file path. */
    mp_texts allow_loss; /* Approved losses, such as optics, animation or all. */
    mp_flag include_animation; /* With the active clip (default true). */
    mp_flag overwrite; /* Default true. */
} mp_tool_export_usdz_settings;
/* Export the scene with PBR materials, textures, cameras, lights, characters with skeletons and animation to a .usdz package for Apple Quick Look and RealityKit. */
static inline mp_tool_reply mp_tool_export_usdz(mp_scene *scene, mp_tool_export_usdz_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_texts(&w, "allowLoss", settings.allow_loss);
    mp_set_flag(&w, "includeAnimation", settings.include_animation);
    mp_set_flag(&w, "overwrite", settings.overwrite);
    return mp_tool(scene, "export_usdz", mp_end(&w));
}

typedef struct {
    const char *object_a; /* Required. Mesh to change, by name or UUID. */
    const char *object_b; /* Required. Second mesh or cutter, by name or UUID. */
    const char *operation; /* Required. Boolean operation to perform. One of: union, difference, intersection. */
    mp_flag delete_b; /* Delete objectB afterwards (default false). */
} mp_tool_mesh_boolean_settings;
/* Join two meshes, cut one out of the other, or keep what they share (union, difference, intersection). objectA becomes the result. */
static inline mp_tool_reply mp_tool_mesh_boolean(mp_scene *scene, mp_tool_mesh_boolean_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "objectA", settings.object_a);
    mp_set_text(&w, "objectB", settings.object_b);
    mp_set_text(&w, "operation", settings.operation);
    mp_set_flag(&w, "deleteB", settings.delete_b);
    return mp_tool(scene, "mesh_boolean", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_flag clear_inner; /* Remove geometry on the negative normal side (default false). */
    mp_flag clear_outer; /* Remove geometry on the positive normal side (default false). */
    mp_flag fill_cap; /* Cap the planar cut cross-section when clearing a half-space (default true). */
    mp_vector plane_normal; /* Cutting plane normal [nx,ny,nz] (default [0,1,0]). */
    mp_vector plane_origin; /* Point on cutting plane [x,y,z] (default [0,0,0]). */
    const char *space; /* Coordinate space of planeOrigin/planeNormal: 'world' (default) or 'local'. One of: world, local. */
} mp_tool_mesh_bisect_settings;
/* Slice a mesh along a 3D plane (dot(p - planeOrigin, planeNormal) == 0), optionally clearing inner/outer half-space and capping the cut. */
static inline mp_tool_reply mp_tool_mesh_bisect(mp_scene *scene, mp_tool_mesh_bisect_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "clearInner", settings.clear_inner);
    mp_set_flag(&w, "clearOuter", settings.clear_outer);
    mp_set_flag(&w, "fillCap", settings.fill_cap);
    mp_set_vector(&w, "planeNormal", settings.plane_normal);
    mp_set_vector(&w, "planeOrigin", settings.plane_origin);
    mp_set_text(&w, "space", settings.space);
    return mp_tool(scene, "mesh_bisect", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_integer max_resolution; /* Maximum grid resolution per axis safety cap (default 128, range 16...256). */
    mp_number voxel_size; /* Voxel edge size in meters (default 0.1). */
} mp_tool_mesh_voxel_remesh_settings;
/* Rebuild a mesh into a clean watertight manifold using SDF Surface Nets voxel remeshing. */
static inline mp_tool_reply mp_tool_mesh_voxel_remesh(mp_scene *scene, mp_tool_mesh_voxel_remesh_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "maxResolution", settings.max_resolution);
    mp_set_number(&w, "voxelSize", settings.voxel_size);
    return mp_tool(scene, "mesh_voxel_remesh", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_number curvature_alignment; /* 0 smoothest flow, 1 strongest pull toward curvature (default 0.25). */
    const char *faces; /* 'pure' (default) gives quads only. 'dominant' gives fewer irregular vertices and a few percent triangles. One of: pure, dominant. */
    const char *flow_guide; /* Editable curve object name or UUID to steer nearby edges along its path. */
    mp_integer inspect_frame; /* Clip frame for the transferred skin gap check (-1000000...1000000, default 0). */
    mp_number mask_strength; /* Use the painted sculpt mask to concentrate faces (0...1, default 0, up to four times the density). */
    mp_flag replace; /* Replace the source mesh in place of creating a new object. Refused for skinned meshes, shape keys and multires (default false). */
    mp_number sharp_angle_degrees; /* Folds steeper than this become edge lines (0...180, default 40, 0 turns it off). */
    const char *symmetry; /* Local axes to mirror from the positive side, such as 'x' or 'xz'. Default none. */
    mp_integer target_faces; /* Approximate face count of the whole result (4...2000000, default 5000). */
    mp_flag transfer_rig; /* On a skinned mesh, remesh the rest surface before modifiers and carry skin, shape keys and corrective bends onto the new object (default true). False bakes a static copy. */
    mp_flag transfer_uvs; /* Resample all UV maps and keep their seams as edge lines (default false). */
} mp_tool_mesh_quad_remesh_settings;
/* Retopologize a dense mesh into quads that follow curvature, sharp edges and open borders. Creates a new object and hides the source unless replace is true. Works in local space, so apply non-uniform scale first. Skinned meshes keep their rig by default. UV maps come out unmapped unless transferUVs is true. */
static inline mp_tool_reply mp_tool_mesh_quad_remesh(mp_scene *scene, mp_tool_mesh_quad_remesh_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "curvatureAlignment", settings.curvature_alignment);
    mp_set_text(&w, "faces", settings.faces);
    mp_set_text(&w, "flowGuide", settings.flow_guide);
    mp_set_integer(&w, "inspectFrame", settings.inspect_frame);
    mp_set_number(&w, "maskStrength", settings.mask_strength);
    mp_set_flag(&w, "replace", settings.replace);
    mp_set_number(&w, "sharpAngleDegrees", settings.sharp_angle_degrees);
    mp_set_text(&w, "symmetry", settings.symmetry);
    mp_set_integer(&w, "targetFaces", settings.target_faces);
    mp_set_flag(&w, "transferRig", settings.transfer_rig);
    mp_set_flag(&w, "transferUVs", settings.transfer_uvs);
    return mp_tool(scene, "mesh_quad_remesh", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_number target_ratio; /* Required. Target face retention ratio strictly in (0.01, 1.0), e.g. 0.5 keeps ~50%. */
    mp_flag preserve_boundaries; /* Preserve open mesh boundary edges during collapse (default true). */
} mp_tool_mesh_decimate_settings;
/* Reduce triangle/face count using topology-preserving Garland-Heckbert Quadric Error Metrics (QEM) decimation. */
static inline mp_tool_reply mp_tool_mesh_decimate(mp_scene *scene, mp_tool_mesh_decimate_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "targetRatio", settings.target_ratio);
    mp_set_flag(&w, "preserveBoundaries", settings.preserve_boundaries);
    return mp_tool(scene, "mesh_decimate", mp_end(&w));
}

typedef struct {
    mp_vectors points; /* Required. Ordered 3D path vertices [[x,y,z], ...] (minimum 2 points). */
    const char *basis; /* Interpolation, default poly. One of: poly, bezier, nurbs. */
    mp_flag cap_ends; /* Cap open start/end faces (default true). */
    mp_flag closed; /* Close path into a loop (default false). */
    mp_integer degree; /* NURBS degree (1–8, less than point count). */
    mp_flag editable; /* Keep editable sources in the package (default true). Set false for direct mesh edits. */
    const char *material; /* Optional material name or UUID to assign to slot 0. */
    const char *name; /* Optional object name. */
    mp_number radius; /* Tube cross-section radius in meters (default 0.1). */
    mp_integer resolution; /* Samples per span for Bézier or NURBS (1–128). */
    mp_vector rotation_degrees; /* Optional Euler XYZ rotation [rx,ry,rz] in degrees. */
    const char *scale; /* JSON. Optional scale [sx,sy,sz] or uniform scalar. */
    mp_integer segments; /* Radial profile segments (default 16, min 3). */
    mp_vector translation; /* Optional object translation [x,y,z]. */
} mp_tool_object_add_curve_sweep_settings;
/* Create a 3D mesh by sweeping a circular profile along a 3D polyline/curve path (pipes, handles, moldings). */
static inline mp_tool_reply mp_tool_object_add_curve_sweep(mp_scene *scene, mp_tool_object_add_curve_sweep_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_vectors(&w, "points", settings.points);
    mp_set_text(&w, "basis", settings.basis);
    mp_set_flag(&w, "capEnds", settings.cap_ends);
    mp_set_flag(&w, "closed", settings.closed);
    mp_set_integer(&w, "degree", settings.degree);
    mp_set_flag(&w, "editable", settings.editable);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_integer(&w, "resolution", settings.resolution);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_json(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_curve_sweep", mp_end(&w));
}

typedef struct {
    const char *profile; /* Required. JSON. 2D profile points [[radius, y], ...] (minimum 2 points, radius >= 0). */
    mp_flag cap_ends; /* Cap open ends (default true). */
    const char *material; /* Optional material name or UUID to assign to slot 0. */
    const char *name; /* Optional object name. */
    mp_integer radial_segments; /* Number of rotational segments around +Y (default 32, min 3). */
    mp_vector rotation_degrees; /* Optional Euler XYZ rotation [rx,ry,rz] in degrees. */
    const char *scale; /* JSON. Optional scale [sx,sy,sz] or uniform scalar. */
    mp_number sweep_degrees; /* Sweep angle in degrees (default 360 for full closed revolution). */
    mp_vector translation; /* Optional object translation [x,y,z]. */
} mp_tool_object_add_lathe_settings;
/* Create a rotationally symmetric 3D mesh by revolving a 2D [radius, heightY] profile around the +Y axis (vases, cups, spindles). */
static inline mp_tool_reply mp_tool_object_add_lathe(mp_scene *scene, mp_tool_object_add_lathe_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_json(&w, "profile", settings.profile);
    mp_set_flag(&w, "capEnds", settings.cap_ends);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_integer(&w, "radialSegments", settings.radial_segments);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_json(&w, "scale", settings.scale);
    mp_set_number(&w, "sweepDegrees", settings.sweep_degrees);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_lathe", mp_end(&w));
}

typedef struct {
    const char *text; /* Required. Text string to extrude into 3D geometry. */
    const char *alignment; /* Text alignment on the path, default center. One of: start, center, end. */
    const char *baseline_object; /* Copy the local path of an editable curve by object name or UUID. */
    mp_number bevel_size; /* Front/back bevel size in meters (default 0.02). */
    mp_number depth; /* Extrusion thickness along Z in meters (default 0.2). */
    mp_flag editable; /* Keep editable sources in the package (default true). Set false for direct mesh edits. */
    const char *font_name; /* PostScript or display font name (default 'Helvetica Neue Bold'). */
    mp_number height_meters; /* Normalized overall text height in meters (default 1.0). */
    const char *material; /* Optional material name or UUID to assign to slot 0. */
    const char *name; /* Optional object name. */
    mp_number offset_meters; /* Offset along the baseline in local meters. */
    mp_vector rotation_degrees; /* Optional Euler XYZ rotation [rx,ry,rz] in degrees. */
    const char *scale; /* JSON. Optional scale [sx,sy,sz] or uniform scalar. */
    mp_vector translation; /* Optional object translation [x,y,z]. */
} mp_tool_object_add_3d_text_settings;
/* Generate an extruded, optionally beveled 3D typography mesh from text using CoreText glyph outlines. */
static inline mp_tool_reply mp_tool_object_add_3d_text(mp_scene *scene, mp_tool_object_add_3d_text_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "text", settings.text);
    mp_set_text(&w, "alignment", settings.alignment);
    mp_set_text(&w, "baselineObject", settings.baseline_object);
    mp_set_number(&w, "bevelSize", settings.bevel_size);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_flag(&w, "editable", settings.editable);
    mp_set_text(&w, "fontName", settings.font_name);
    mp_set_number(&w, "heightMeters", settings.height_meters);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "offsetMeters", settings.offset_meters);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_json(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_3d_text", mp_end(&w));
}

typedef struct {
    const char *high_poly_object; /* Required. Source high-poly mesh object name or UUID. */
    const char *low_poly_object; /* Required. Target low-poly mesh object name or UUID (must have UVs). */
    const char *map_type; /* Required. Baked map type. One of: tangentNormal, ambientOcclusion, curvature, height. */
    mp_integer ao_samples; /* Cosine-hemisphere ray count for ambientOcclusion (default 32). */
    mp_flag assign_to_material; /* Embed and assign baked PNG to lowPolyObject's slot 0 material (default true for tangentNormal and ambientOcclusion). Curvature and height are data, not a color: by default they join the project's images and the material stays as it is. Pass true to show one as the base color, or false to keep it out of the project. */
    mp_number cage_distance; /* Ray projection cage offset distance in meters (default 0.15). */
    mp_integer height; /* Texture height in pixels (default 1024, range 16...8192). */
    mp_flag include_base64_image; /* Include inline MCP image content block (default false). */
    mp_integer margin_pixels; /* UV seam bleed dilation margin in pixels (default 8). */
    const char *output_path; /* Optional file path to save the baked PNG on disk. */
    mp_integer width; /* Texture width in pixels (default 1024, range 16...8192). */
} mp_tool_bake_maps_settings;
/* Bake high-poly surface detail onto a low-poly mesh's UV layout (tangentNormal, ambientOcclusion, curvature, or height), optionally assigning the PNG to the low-poly material and/or saving to disk. For color, roughness, metal and glow, or for several objects at once, use detail_bake. */
static inline mp_tool_reply mp_tool_bake_maps(mp_scene *scene, mp_tool_bake_maps_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "highPolyObject", settings.high_poly_object);
    mp_set_text(&w, "lowPolyObject", settings.low_poly_object);
    mp_set_text(&w, "mapType", settings.map_type);
    mp_set_integer(&w, "aoSamples", settings.ao_samples);
    mp_set_flag(&w, "assignToMaterial", settings.assign_to_material);
    mp_set_number(&w, "cageDistance", settings.cage_distance);
    mp_set_integer(&w, "height", settings.height);
    mp_set_flag(&w, "includeBase64Image", settings.include_base64_image);
    mp_set_integer(&w, "marginPixels", settings.margin_pixels);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_integer(&w, "width", settings.width);
    return mp_tool(scene, "bake_maps", mp_end(&w));
}

typedef struct {
    const char *material; /* Required. Material name or UUID. */
    mp_doubles direction; /* Exit direction XYZ. Defaults to zero to keep the incoming ray. */
    mp_doubles offset; /* World offset XYZ. Defaults to zero. */
    mp_flag replace; /* Explicitly replace a different shader graph. */
    mp_doubles scale; /* Hit multiplier XYZ. Defaults to ones. Use zeros for a fixed exit. */
    mp_doubles tint; /* Linear RGB. Defaults to white. */
} mp_tool_material_ray_portal_settings;
/* Set one bounded path-tracing Ray Portal material. Exit = hit × scale + offset in world space. Set all controls together. Omitted inputs reset to defaults. */
static inline mp_tool_reply mp_tool_material_ray_portal(mp_scene *scene, mp_tool_material_ray_portal_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "material", settings.material);
    mp_set_numbers(&w, "direction", settings.direction);
    mp_set_numbers(&w, "offset", settings.offset);
    mp_set_flag(&w, "replace", settings.replace);
    mp_set_numbers(&w, "scale", settings.scale);
    mp_set_numbers(&w, "tint", settings.tint);
    return mp_tool(scene, "material_ray_portal", mp_end(&w));
}

typedef struct {
    const char *outputs; /* JSON. Up to four shader passes. */
} mp_tool_scene_shader_aovs_settings;
/* List shader passes or atomically replace them for tiled EXR rendering. Use an empty array to clear. Omit outputs to inspect. */
static inline mp_tool_reply mp_tool_scene_shader_aovs(mp_scene *scene, mp_tool_scene_shader_aovs_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_json(&w, "outputs", settings.outputs);
    return mp_tool(scene, "scene_shader_aovs", mp_end(&w));
}

typedef struct {
    const char *joints; /* JSON. Explicit ordered joint chain (parent before child). */
    mp_number lower_length; /* Lower bone length in meters for 'twoBone' preset (default 1.0). */
    const char *name; /* Optional armature name (default 'ArmRig' for twoBone or 'Armature'). */
    mp_vector origin; /* Root joint world origin [x,y,z] in meters (default [0,0,0]). */
    const char *preset; /* Skeleton preset ('twoBone' when joints omitted, or 'custom'). One of: twoBone, custom. */
    mp_number upper_length; /* Upper bone length in meters for 'twoBone' preset (default 1.0). */
} mp_tool_rig_create_skeleton_settings;
/* Create a skeletal armature with either a 2-bone arm/leg preset ('twoBone') or an explicit parent-before-child joint chain, returning the skeleton UUID and joint UUIDs. */
static inline mp_tool_reply mp_tool_rig_create_skeleton(mp_scene *scene, mp_tool_rig_create_skeleton_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_json(&w, "joints", settings.joints);
    mp_set_number(&w, "lowerLength", settings.lower_length);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "origin", settings.origin);
    mp_set_text(&w, "preset", settings.preset);
    mp_set_number(&w, "upperLength", settings.upper_length);
    return mp_tool(scene, "rig_create_skeleton", mp_end(&w));
}

typedef struct {
    mp_vector delta; /* Required. Tail offset from the endpoint in armature rest coordinates, meters. */
    const char *endpoint; /* Required. Selected endpoint One of: head, tail. */
    const char *joint; /* Required. Selected source bone name or UUID. */
    const char *skeleton; /* Required. Armature name or UUID. */
    const char *name; /* Optional unique name. Omit to auto-number. */
    mp_number roll_degrees; /* Additional twist around the new local Y axis, default 0. */
} mp_tool_rig_extrude_bone_settings;
/* Extrude a bone from a selected rest endpoint, preserving existing skin indices. A tail creates a connected child. A head creates a sibling or a root. */
static inline mp_tool_reply mp_tool_rig_extrude_bone(mp_scene *scene, mp_tool_rig_extrude_bone_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_vector(&w, "delta", settings.delta);
    mp_set_text(&w, "endpoint", settings.endpoint);
    mp_set_text(&w, "joint", settings.joint);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "rollDegrees", settings.roll_degrees);
    return mp_tool(scene, "rig_extrude_bone", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    const char *skeleton; /* Required. Target skeleton name or UUID. */
    mp_flag use_dual_quaternion; /* Use volume-preserving Dual-Quaternion Skinning (DQS) instead of Linear Blend Skinning (LBS) (default false). */
} mp_tool_rig_bind_automatic_weights_settings;
/* Bind a mesh object to a skeleton with automatic smooth distance-envelope skin weights (Linear Blend Skinning or Dual-Quaternion Skinning). */
static inline mp_tool_reply mp_tool_rig_bind_automatic_weights(mp_scene *scene, mp_tool_rig_bind_automatic_weights_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_flag(&w, "useDualQuaternion", settings.use_dual_quaternion);
    return mp_tool(scene, "rig_bind_automatic_weights", mp_end(&w));
}

typedef struct {
    const char *joint; /* Required. Joint name or UUID. */
    const char *skeleton; /* Required. Skeleton name or UUID. */
    mp_flag reset_to_rest; /* Reset unspecified transform components to rest pose before applying overrides (default false). */
    mp_vector rotation_degrees; /* Local joint Euler XYZ rotation [rx,ry,rz] in degrees. */
    const char *scale; /* JSON. Optional local joint scale [sx,sy,sz] or uniform scalar. */
    mp_vector translation; /* Local joint translation [x,y,z] in meters. */
} mp_tool_rig_pose_joint_settings;
/* Set local pose translation, Euler XYZ rotationDegrees, and/or scale on a named joint in a skeleton. */
static inline mp_tool_reply mp_tool_rig_pose_joint(mp_scene *scene, mp_tool_rig_pose_joint_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "joint", settings.joint);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_flag(&w, "resetToRest", settings.reset_to_rest);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_json(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "rig_pose_joint", mp_end(&w));
}

typedef struct {
    const char *end_effector_joint; /* Required. End-effector joint name or UUID. */
    const char *skeleton; /* Required. Skeleton name or UUID. */
    mp_integer chain_length; /* Number of bones in the IK chain (2 = analytic 2-bone IK, >= 3 = FABRIK; default 2). */
    mp_integer max_iterations; /* Maximum FABRIK iterations for chains >= 3 (default 12). */
    const char *name; /* Optional IK constraint name. */
    mp_vector pole_position; /* Optional pole vector target position [x,y,z] controlling elbow/knee bend plane. */
    const char *target_object; /* Optional scene object name or UUID to follow as IK target. */
    mp_vector target_position; /* World-space IK target position [x,y,z]. */
    mp_flag tilts_with_target; /* With 'targetObject': the foot turns along with that object, so that heel and toes stay on a slope. It stands flat as the object is turned at the first frame, not counting the slope below it. Left out, an existing constraint keeps its setting. Default false. */
    mp_number weight; /* IK blend weight in [0, 1] (default 1.0). */
} mp_tool_rig_add_ik_settings;
/* Add or update an Inverse Kinematics (IK) constraint (2-bone analytic or multi-bone FABRIK) targeting a world position or scene object. */
static inline mp_tool_reply mp_tool_rig_add_ik(mp_scene *scene, mp_tool_rig_add_ik_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "endEffectorJoint", settings.end_effector_joint);
    mp_set_text(&w, "skeleton", settings.skeleton);
    mp_set_integer(&w, "chainLength", settings.chain_length);
    mp_set_integer(&w, "maxIterations", settings.max_iterations);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "polePosition", settings.pole_position);
    mp_set_text(&w, "targetObject", settings.target_object);
    mp_set_vector(&w, "targetPosition", settings.target_position);
    mp_set_flag(&w, "tiltsWithTarget", settings.tilts_with_target);
    mp_set_number(&w, "weight", settings.weight);
    return mp_tool(scene, "rig_add_ik", mp_end(&w));
}

typedef struct {
    const char *name; /* Required. Shape key name (e.g. 'Smile', 'Inflate', 'Taper'). */
    const char *object; /* Required. Mesh object name or UUID. */
    mp_number inflate_amount; /* Optional ergonomic smooth-normal outward inflation distance in meters. */
    mp_vector offset_delta; /* Optional ergonomic uniform translation delta [dx,dy,dz] in meters. */
    const char *scale_delta; /* JSON. Optional ergonomic scale morph [sx,sy,sz] or uniform scalar around mesh bounds center (e.g. [1.3, 0.8, 1.3]). */
    mp_number taper_amount; /* Optional ergonomic vertical Y-taper factor narrowing top X/Z (e.g. 0.5 narrows top by 50%). */
    const char *vertex_deltas; /* JSON. Optional explicit per-vertex deltas: map {"<vertexID>": [dx,dy,dz]} or array [{"vertexID": 1, "delta": [dx,dy,dz]}]. */
    mp_number weight; /* Initial blend weight in [0, 1] (default 0.0). */
} mp_tool_shape_key_add_settings;
/* Add a morph target / shape key to a mesh object using explicit vertexDeltas and/or ergonomic procedural morphs (inflateAmount, taperAmount, scaleDelta, offsetDelta). */
static inline mp_tool_reply mp_tool_shape_key_add(mp_scene *scene, mp_tool_shape_key_add_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "inflateAmount", settings.inflate_amount);
    mp_set_vector(&w, "offsetDelta", settings.offset_delta);
    mp_set_json(&w, "scaleDelta", settings.scale_delta);
    mp_set_number(&w, "taperAmount", settings.taper_amount);
    mp_set_json(&w, "vertexDeltas", settings.vertex_deltas);
    mp_set_number(&w, "weight", settings.weight);
    return mp_tool(scene, "shape_key_add", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    const char *shape_key; /* Required. Shape key name or UUID. */
    mp_number weight; /* Required. Weight inside the range of the key. */
} mp_tool_shape_key_set_weight_settings;
/* Set the weight of a shape key of a mesh object. Use the range from scene_inspect. On fitted Head II portraits, available Brow finesse, Eye • rest, Surface • volume, Surface • contour and Scan relief keys take 0 to 1. For custom unbound Scene portrait sculpts include the full Portrait • prefix, for example Portrait • Jaw width. */
static inline mp_tool_reply mp_tool_shape_key_set_weight(mp_scene *scene, mp_tool_shape_key_set_weight_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "shapeKey", settings.shape_key);
    mp_set_number(&w, "weight", settings.weight);
    return mp_tool(scene, "shape_key_set_weight", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Target mesh object name or UUID. */
    mp_integer count; /* Number of points/instances to scatter across mesh faces (default 24, range 1...10000). */
    const char *instance_kind; /* Primitive shape to instance at each scattered point (default 'cone'). One of: cone, cube, sphere, cylinder. */
    mp_number max_scale; /* Maximum uniform instance scale (>= minScale, default 0.35). */
    mp_number min_scale; /* Minimum uniform instance scale (> 0, default 0.15). */
    mp_integer seed; /* Deterministic PRNG seed for point distribution and instance variation (default 421). */
} mp_tool_geo_nodes_create_scatter_settings;
/* Attach a deterministic procedural scatter GeometryNodeGraph preset to a mesh object, evaluating it to verify and return placementHashHex, instanceCount, and evaluatedTriangleCount. */
static inline mp_tool_reply mp_tool_geo_nodes_create_scatter(mp_scene *scene, mp_tool_geo_nodes_create_scatter_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "count", settings.count);
    mp_set_text(&w, "instanceKind", settings.instance_kind);
    mp_set_number(&w, "maxScale", settings.max_scale);
    mp_set_number(&w, "minScale", settings.min_scale);
    mp_set_integer(&w, "seed", settings.seed);
    return mp_tool(scene, "geo_nodes_create_scatter", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Target mesh object name or UUID. */
    mp_number amplitude; /* Surface displacement amplitude in meters (default 0.25). */
    mp_integer detail; /* Fractal octave detail level (1...8, default 3). */
    mp_number scale; /* Noise frequency scale (> 0, default 1.5). */
    mp_integer seed; /* Deterministic PRNG seed for 3D noise (default 42). */
} mp_tool_geo_nodes_create_noise_displace_settings;
/* Attach a deterministic 3D procedural noise displacement GeometryNodeGraph preset to a mesh object. */
static inline mp_tool_reply mp_tool_geo_nodes_create_noise_displace(mp_scene *scene, mp_tool_geo_nodes_create_noise_displace_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "amplitude", settings.amplitude);
    mp_set_integer(&w, "detail", settings.detail);
    mp_set_number(&w, "scale", settings.scale);
    mp_set_integer(&w, "seed", settings.seed);
    return mp_tool(scene, "geo_nodes_create_noise_displace", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID. */
    mp_flag remove_keys; /* Also remove keys and drivers of the graph's values. Without it a keyed graph is not removed. */
} mp_tool_geo_nodes_clear_settings;
/* Remove any attached GeometryNodeGraph from a mesh object. */
static inline mp_tool_reply mp_tool_geo_nodes_clear(mp_scene *scene, mp_tool_geo_nodes_clear_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "removeKeys", settings.remove_keys);
    return mp_tool(scene, "geo_nodes_clear", mp_end(&w));
}

typedef struct {
    const char *preset; /* Required. Procedural shader graph preset. One of: marble, voronoi, wood, brushedMetal, checker. */
    const char *material; /* Optional existing material name or UUID to update (or new material name if not a UUID). */
    const char *name; /* Optional material name when creating a new material. */
    const char *object; /* Optional mesh object name or UUID to assign this material to. */
    mp_integer resolution; /* Square texture bake resolution in pixels (16...2048, default 256). */
    mp_integer slot; /* Material slot index when assigning to 'object' (default 0). */
} mp_tool_shader_nodes_create_preset_settings;
/* Create or update a material with a procedural ShaderNodeGraph preset (marble, voronoi, wood, brushedMetal, checker), compile it to Metal Shading Language (MSL), bake baseColor + metallicRoughness PNG textures, embed them in the material, and optionally assign the material to an object. */
static inline mp_tool_reply mp_tool_shader_nodes_create_preset(mp_scene *scene, mp_tool_shader_nodes_create_preset_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "preset", settings.preset);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "resolution", settings.resolution);
    mp_set_integer(&w, "slot", settings.slot);
    return mp_tool(scene, "shader_nodes_create_preset", mp_end(&w));
}

typedef struct {
    const char *graph; /* JSON. */
    const char *links; /* JSON. Top-level custom graph links array (alternative to 'graph.links'). */
    const char *material; /* Optional material name or UUID whose shaderGraph should be validated. */
    const char *nodes; /* JSON. Top-level custom graph nodes array (alternative to 'graph.nodes'). */
    const char *object; /* Optional mesh object name or UUID whose geometryGraph should be validated. */
} mp_tool_node_graph_validate_settings;
/* Validate either an object's geometryGraph, a material's shaderGraph, or a custom JSON node graph ({nodes, links}) for cycles, returning isValid, topologicalOrder, or exact cyclePorts. */
static inline mp_tool_reply mp_tool_node_graph_validate(mp_scene *scene, mp_tool_node_graph_validate_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_json(&w, "graph", settings.graph);
    mp_set_json(&w, "links", settings.links);
    mp_set_text(&w, "material", settings.material);
    mp_set_json(&w, "nodes", settings.nodes);
    mp_set_text(&w, "object", settings.object);
    return mp_tool(scene, "node_graph_validate", mp_end(&w));
}

typedef struct {
    const char *material; /* Required. Material name or UUID with an attached shaderGraph. */
} mp_tool_shader_nodes_inspect_msl_settings;
/* Inspect the compiled Metal Shading Language (MSL) source generated for a material's ShaderNodeGraph. */
static inline mp_tool_reply mp_tool_shader_nodes_inspect_msl(mp_scene *scene, mp_tool_shader_nodes_inspect_msl_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "material", settings.material);
    return mp_tool(scene, "shader_nodes_inspect_msl", mp_end(&w));
}

typedef struct {
    mp_flag casts_shadows; /* Whether the area light casts soft shadows (default true). */
    mp_vector color; /* Linear RGB color [r, g, b] (default [1, 0.98, 0.95]). */
    mp_number height; /* Emitter height in meters (default 1.5). */
    mp_number intensity; /* Light intensity (default 18.0). */
    const char *name; /* Optional light name (default 'Area Softbox'). */
    mp_vector position; /* World position [x, y, z] in meters. */
    mp_number range; /* Optional finite falloff range in meters. */
    mp_vector target; /* World point [x, y, z] the softbox aims at (default [0, 0, 0]). */
    mp_number width; /* Emitter width in meters (default 2.0). */
} mp_tool_add_area_light_settings;
/* Add a physical rectangular softbox area light aimed at a target point, casting soft penumbra shadows in Hardware Path Tracing and smooth softbox highlights in Real-Time Metal. */
static inline mp_tool_reply mp_tool_add_area_light(mp_scene *scene, mp_tool_add_area_light_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_flag(&w, "castsShadows", settings.casts_shadows);
    mp_set_vector(&w, "color", settings.color);
    mp_set_number(&w, "height", settings.height);
    mp_set_number(&w, "intensity", settings.intensity);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "position", settings.position);
    mp_set_number(&w, "range", settings.range);
    mp_set_vector(&w, "target", settings.target);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "add_area_light", mp_end(&w));
}

typedef struct {
    mp_number anamorphic_glare; /* Panavision horizontal anamorphic streak glare strength [0..1] (default 0.0). */
    mp_flag bloom_enabled; /* Enable linear HDR physically-based bloom. */
    mp_number bloom_intensity; /* Bloom blend strength [0..2]. */
    mp_number bloom_spread; /* How far the glow reaches, as a share of the picture height [0..0.5]. 0 is a narrow glow, 0.1 a soft halo around a lantern. */
    mp_number bloom_threshold; /* Linear HDR luminance threshold for bloom [0.1..10]. */
    mp_number chromatic_aberration; /* Radial edge lateral chromatic aberration strength [0..1] (default 0.0). */
    const char *color_look; /* V5.1–V6.0 Cinema Color Grading Look LUT applied in real-time & Path Tracer resolve (default 'neutral'). One of: neutral, kodak2383, bleachBypass, cyberNoir, vintageSepia, fujiVelvia, moonlightTeal, goldenHour, storybook. */
    mp_number exposure_stops; /* Optional camera exposure compensation in EV stops [-6..6]. */
    mp_number film_grain; /* Subtle 35mm photographic emulsion luminance grain [0..1] (default 0.0). */
    mp_flag fxaa_enabled; /* Enable FXAA 3.11 post-tonemap edge anti-aliasing. */
    const char *preset; /* Optional quick preset: 'cinema' (enables SSAO + HDR Bloom + FXAA + subtle vignette) or 'off' (disables all post-FX). */
    mp_flag realistic_surfaces; /* Physically right reflections in final pictures. New scenes have it on. */
    mp_flag ssao_enabled; /* Enable real-time depth-based Screen-Space Ambient Occlusion. */
    mp_number ssao_intensity; /* SSAO strength [0..2]. */
    mp_number ssao_radius; /* SSAO world-space hemisphere radius in meters [0.05..4]. */
    mp_flag ssao_surroundings_only; /* Darkened corners take only light of the surroundings, so that sun, lamps and glow stay bright (on in new scenes). Off darkens all light alike, as projects saved earlier with the effect on do. */
    const char *tone_mapper; /* View transform / filmic tone mapper (default 'aces'). One of: aces, agx, neutral. */
    mp_number vignette_intensity; /* Subtle radial studio vignette [0..1]. */
} mp_tool_configure_post_process_settings;
/* Configure MacPoly's real-time Metal post-processing stack (SSAO, HDR Bloom, FXAA 3.11, Vignette) and scene exposure EV. */
static inline mp_tool_reply mp_tool_configure_post_process(mp_scene *scene, mp_tool_configure_post_process_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "anamorphicGlare", settings.anamorphic_glare);
    mp_set_flag(&w, "bloomEnabled", settings.bloom_enabled);
    mp_set_number(&w, "bloomIntensity", settings.bloom_intensity);
    mp_set_number(&w, "bloomSpread", settings.bloom_spread);
    mp_set_number(&w, "bloomThreshold", settings.bloom_threshold);
    mp_set_number(&w, "chromaticAberration", settings.chromatic_aberration);
    mp_set_text(&w, "colorLook", settings.color_look);
    mp_set_number(&w, "exposureStops", settings.exposure_stops);
    mp_set_number(&w, "filmGrain", settings.film_grain);
    mp_set_flag(&w, "fxaaEnabled", settings.fxaa_enabled);
    mp_set_text(&w, "preset", settings.preset);
    mp_set_flag(&w, "realisticSurfaces", settings.realistic_surfaces);
    mp_set_flag(&w, "ssaoEnabled", settings.ssao_enabled);
    mp_set_number(&w, "ssaoIntensity", settings.ssao_intensity);
    mp_set_number(&w, "ssaoRadius", settings.ssao_radius);
    mp_set_flag(&w, "ssaoSurroundingsOnly", settings.ssao_surroundings_only);
    mp_set_text(&w, "toneMapper", settings.tone_mapper);
    mp_set_number(&w, "vignetteIntensity", settings.vignette_intensity);
    return mp_tool(scene, "configure_post_process", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID to repair. */
    mp_flag fill_holes; /* Whether to cap open boundary loops (default true). */
    mp_integer max_hole_edges; /* Maximum boundary loop edge count to cap (default 32). */
    mp_flag recalculate_normals; /* Whether to orient consistent outward normals (default true). */
    mp_number weld_tolerance; /* Vertex welding distance tolerance in meters (default 0.00001). */
} mp_tool_mesh_auto_repair_settings;
/* One-click deterministic C++20 mesh auto-repair: welds coincident vertices, removes degenerate/duplicate faces, caps open boundary holes, and orients consistent outward normals. */
static inline mp_tool_reply mp_tool_mesh_auto_repair(mp_scene *scene, mp_tool_mesh_auto_repair_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "fillHoles", settings.fill_holes);
    mp_set_integer(&w, "maxHoleEdges", settings.max_hole_edges);
    mp_set_flag(&w, "recalculateNormals", settings.recalculate_normals);
    mp_set_number(&w, "weldTolerance", settings.weld_tolerance);
    return mp_tool(scene, "mesh_auto_repair", mp_end(&w));
}

typedef struct {
    mp_vector center; /* Required. World-space 3D brush center [x, y, z] in meters. */
    const char *joint; /* Required. Joint name or 0-based joint index string (e.g. 'Lower' or '1'). */
    const char *object; /* Required. Skinned mesh object name or UUID. */
    const char *mode; /* Weight paint brush mode. One of: add, subtract, smooth, set. */
    mp_number radius; /* Spherical brush radius in meters (default 0.5). */
    mp_number strength; /* Brush strength in [0, 1] (default 0.8). */
} mp_tool_rig_paint_weights_settings;
/* Paint normalized 3D vertex bone weights onto a skinned mesh with spherical cubic falloff (add, subtract, smooth, or set), preserving normalized top-4 influences. */
static inline mp_tool_reply mp_tool_rig_paint_weights(mp_scene *scene, mp_tool_rig_paint_weights_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_vector(&w, "center", settings.center);
    mp_set_text(&w, "joint", settings.joint);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "mode", settings.mode);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_number(&w, "strength", settings.strength);
    return mp_tool(scene, "rig_paint_weights", mp_end(&w));
}

typedef struct {
    const char *clip_name; /* Name of the baked animation clip (default 'PhysicsSim'). */
    mp_integer fps; /* Clip frame rate (default 24). */
    mp_integer frame_count; /* Number of frames to simulate & bake (default 60). */
    mp_number friction; /* Coulomb surface friction in [0, 1] (default 0.55). */
    mp_vector gravity; /* Gravity vector [x, y, z] in m/s² (default [0, -9.81, 0]). */
    mp_number ground_y; /* Ground collision plane Y height in meters (default 0.0). */
    mp_texts objects; /* Optional array of mesh object names or UUIDs (defaults to all visible mesh objects). */
    mp_number restitution; /* Bounciness in [0, 1] (default 0.35). */
    mp_texts static_objects; /* Optional object names or UUIDs that remain fixed colliders. */
} mp_tool_physics_simulate_rigid_bodies_settings;
/* Run deterministic fixed-step rigid-body dynamics (gravity, ground plane bounce/friction, pairwise collisions) on selected or all mesh objects and bake the resulting motion into an undoable AnimationClip. */
static inline mp_tool_reply mp_tool_physics_simulate_rigid_bodies(mp_scene *scene, mp_tool_physics_simulate_rigid_bodies_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "clipName", settings.clip_name);
    mp_set_integer(&w, "fps", settings.fps);
    mp_set_integer(&w, "frameCount", settings.frame_count);
    mp_set_number(&w, "friction", settings.friction);
    mp_set_vector(&w, "gravity", settings.gravity);
    mp_set_number(&w, "groundY", settings.ground_y);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_number(&w, "restitution", settings.restitution);
    mp_set_texts(&w, "staticObjects", settings.static_objects);
    return mp_tool(scene, "physics_simulate_rigid_bodies", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID to drape as cloth. */
    mp_vector gravity; /* Gravity vector [x, y, z] in m/s² (default [0, -9.81, 0]). */
    mp_number ground_y; /* Optional ground plane Y height in meters (default 0.0). */
    mp_number pin_top_fraction; /* Fraction [0, 0.5] of top-Y vertices to pin automatically (default 0.05). */
    mp_integer steps; /* Simulation substeps (default 90). */
    mp_number stiffness; /* Cloth structural stiffness in [0.05, 1.0] (default 0.92). */
    mp_vector wind; /* Wind acceleration vector [x, y, z] in m/s² (default [0, 0, 0]). */
} mp_tool_physics_simulate_cloth_settings;
/* Run deterministic XPBD cloth/soft-body draping (gravity, wind, pinned top edge, ground & scene obstacle collisions) on a mesh object. */
static inline mp_tool_reply mp_tool_physics_simulate_cloth(mp_scene *scene, mp_tool_physics_simulate_cloth_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_vector(&w, "gravity", settings.gravity);
    mp_set_number(&w, "groundY", settings.ground_y);
    mp_set_number(&w, "pinTopFraction", settings.pin_top_fraction);
    mp_set_integer(&w, "steps", settings.steps);
    mp_set_number(&w, "stiffness", settings.stiffness);
    mp_set_vector(&w, "wind", settings.wind);
    return mp_tool(scene, "physics_simulate_cloth", mp_end(&w));
}

typedef struct {
    const char *path; /* Required. Path to a .usdz, .usda, .usdc or .usd file on disk. */
    mp_flag replace_scene; /* If true, replaces the current document (default true). If false, adds to the scene in one undo step. */
    const char *root; /* Directory that linked layers and images may be read from. A .usdz file does not need it. */
    mp_flag static_only; /* Leave out skeletons, blend shapes and all motion (default false). */
} mp_tool_import_usdz_settings;
/* Import a USD scene (.usdz, .usda, .usdc or .usd, text or binary): hierarchy, meshes, normals, texture maps, preview materials with textures, cameras, lights, skeletons, blend shapes and animation. Warnings name everything left out. */
static inline mp_tool_reply mp_tool_import_usdz(mp_scene *scene, mp_tool_import_usdz_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "path", settings.path);
    mp_set_flag(&w, "replaceScene", settings.replace_scene);
    mp_set_text(&w, "root", settings.root);
    mp_set_flag(&w, "staticOnly", settings.static_only);
    return mp_tool(scene, "import_usdz", mp_end(&w));
}

typedef struct {
    const char *path; /* Required. Path to an .fbx file on disk. */
    mp_flag replace_scene; /* Replace the current document instead of adding to it (default false). */
    const char *root; /* Directory that linked images may be read from. Without it only embedded images are used. */
    mp_flag static_only; /* Leave out skeletons, shape keys and clips (default false). */
} mp_tool_import_fbx_settings;
/* Import a binary FBX file, versions 7.3 to 7.7: hierarchy, meshes, materials, textures, skeletons, skin weights, shape keys and clips. Adds to the scene in one undo step unless replaceScene is true. Warnings name everything left out. */
static inline mp_tool_reply mp_tool_import_fbx(mp_scene *scene, mp_tool_import_fbx_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "path", settings.path);
    mp_set_flag(&w, "replaceScene", settings.replace_scene);
    mp_set_text(&w, "root", settings.root);
    mp_set_flag(&w, "staticOnly", settings.static_only);
    return mp_tool(scene, "import_fbx", mp_end(&w));
}

typedef struct {
    const char *output_directory; /* Required. Destination directory path where the delivery package files will be written. */
    mp_texts allow_loss; /* Approved conversion losses. Review before passing all. */
    const char *asset_name; /* Base filename stem for exported artifacts (defaults to document name). */
    mp_flag include_base64_preview; /* Include inline PNG preview image block in the MCP response (default true). */
    mp_integer preview_size; /* Square resolution of the 2x2 multiview preview contact sheet (default 512). */
} mp_tool_deliver_asset_package_settings;
/* One-click multi-platform Asset Delivery Pipeline: validates the scene and atomically produces validated .glb, 64-byte-aligned .usdz, meter-scale .obj, a 2x2 multiview contact sheet PNG preview, and a SHA-256 checksummed delivery-manifest.json. */
static inline mp_tool_reply mp_tool_deliver_asset_package(mp_scene *scene, mp_tool_deliver_asset_package_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputDirectory", settings.output_directory);
    mp_set_texts(&w, "allowLoss", settings.allow_loss);
    mp_set_text(&w, "assetName", settings.asset_name);
    mp_set_flag(&w, "includeBase64Preview", settings.include_base64_preview);
    mp_set_integer(&w, "previewSize", settings.preview_size);
    return mp_tool(scene, "deliver_asset_package", mp_end(&w));
}

typedef struct {
    mp_number bevel_radius; /* Meters (default 0.22). */
    mp_number depth; /* Along Z in meters (default 1.6). */
    mp_number height; /* Along Y in meters (default 1.2). */
    const char *material; /* Material name or UUID. */
    const char *name; /* Object name (default 'RoundedBox'). */
    mp_vector rotation_degrees; /* Euler XYZ [rx,ry,rz]. */
    mp_vector scale; /* [sx,sy,sz]. */
    mp_integer segments; /* Segments across each rounded edge, 1 to 6 (default 3). */
    mp_vector translation; /* [x,y,z] in meters. */
    mp_number width; /* Along X in meters (default 2). */
} mp_tool_object_add_rounded_box_settings;
/* Add a closed box with rounded edges and a UV map. */
static inline mp_tool_reply mp_tool_object_add_rounded_box(mp_scene *scene, mp_tool_object_add_rounded_box_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "bevelRadius", settings.bevel_radius);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_rounded_box", mp_end(&w));
}

typedef struct {
    mp_number bore_radius; /* Center shaft hole radius in meters; 0 for solid hub (default 0.25). */
    mp_number inner_radius; /* Root radius in meters (default 0.78). */
    const char *material; /* Optional material name or UUID to assign. */
    const char *name; /* Optional object name (default 'Gear'). */
    mp_number outer_radius; /* Outer tip radius in meters (default 1.0). */
    mp_vector rotation_degrees; /* Euler XYZ rotation [rx, ry, rz] in degrees. */
    mp_vector scale; /* Scale [sx, sy, sz]. */
    mp_integer teeth; /* Number of gear teeth 6..64 (default 16). */
    mp_number thickness; /* Gear axial thickness in meters (default 0.28). */
    mp_vector translation; /* World translation [x, y, z] in meters. */
} mp_tool_object_add_gear_settings;
/* Add a watertight, manifold parametric mechanical spur gear (with optional center shaft bore) oriented around the +Y axis. */
static inline mp_tool_reply mp_tool_object_add_gear(mp_scene *scene, mp_tool_object_add_gear_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "boreRadius", settings.bore_radius);
    mp_set_number(&w, "innerRadius", settings.inner_radius);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "outerRadius", settings.outer_radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "teeth", settings.teeth);
    mp_set_number(&w, "thickness", settings.thickness);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_gear", mp_end(&w));
}

typedef struct {
    const char *material; /* Optional material name or UUID to assign. */
    const char *name; /* Optional object name (default 'HelixSpring'). */
    mp_number pitch; /* Vertical pitch per turn in meters (default 0.45). */
    mp_integer profile_segments; /* Wire radial segments 6..32 (default 12). */
    mp_number radius; /* Coil radius in meters (default 0.65). */
    mp_vector rotation_degrees; /* Euler XYZ rotation [rx, ry, rz] in degrees. */
    mp_vector scale; /* Scale [sx, sy, sz]. */
    mp_integer steps_per_turn; /* Path segments per turn 8..48 (default 24). */
    mp_vector translation; /* World translation [x, y, z] in meters. */
    mp_number turns; /* Number of full turns 0.5..20 (default 4.0). */
    mp_number wire_radius; /* Wire cross-section radius in meters (default 0.08). */
} mp_tool_object_add_helix_settings;
/* Add a parametric 3D helical spring/coil mesh swept with parallel-transport framing and capped ends. */
static inline mp_tool_reply mp_tool_object_add_helix(mp_scene *scene, mp_tool_object_add_helix_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "pitch", settings.pitch);
    mp_set_integer(&w, "profileSegments", settings.profile_segments);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "stepsPerTurn", settings.steps_per_turn);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "turns", settings.turns);
    mp_set_number(&w, "wireRadius", settings.wire_radius);
    return mp_tool(scene, "object_add_helix", mp_end(&w));
}

typedef struct {
    mp_flag include_cyclorama; /* Show seamless curved cyclorama infinity backdrop (default true). */
    const char *left_eye; /* Left eye focus object name or UUID. Use the iris origin. */
    mp_flag mute_other_lights; /* Exclude other visible lights from portrait renders. Defaults to false. */
    const char *right_eye; /* Right eye focus object name or UUID. Use the iris origin. */
    const char *style; /* Lighting preset. Defaults to brightProduct. One of: brightProduct, darkDramatic, warmGallery, portraitNeutral, portraitRim. */
    const char *subject; /* Portrait head mesh name or UUID. Local +Y is up and +Z faces forward. */
    const char *view; /* Portrait view. Defaults to threeQuarter. One of: front, threeQuarter, profile. */
} mp_tool_studio_stage_scene_settings;
/* Set up a photo studio in one undo step. Product styles frame the visible scene. Portrait styles require a head mesh and two eye targets, frame its hair and focus an 85 mm f/5.6 camera on the nearer eye at 1600 by 2000. */
static inline mp_tool_reply mp_tool_studio_stage_scene(mp_scene *scene, mp_tool_studio_stage_scene_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_flag(&w, "includeCyclorama", settings.include_cyclorama);
    mp_set_text(&w, "leftEye", settings.left_eye);
    mp_set_flag(&w, "muteOtherLights", settings.mute_other_lights);
    mp_set_text(&w, "rightEye", settings.right_eye);
    mp_set_text(&w, "style", settings.style);
    mp_set_text(&w, "subject", settings.subject);
    mp_set_text(&w, "view", settings.view);
    return mp_tool(scene, "studio_stage_scene", mp_end(&w));
}

typedef struct {
    const char *clip_name; /* Animation clip name (default 'Turntable360'). */
    mp_number elevation_degrees; /* Camera orbit elevation angle in degrees (default 18). */
    mp_number focal_length_mm; /* Orbital camera focal length in mm (default 50). */
    mp_integer fps; /* Clip frame rate (default 24). */
    mp_integer frame_count; /* Total loop frames 12..600 (default 72). */
    const char *mode; /* Turntable mode (default 'orbitCamera'). One of: orbitCamera, spinObject. */
    const char *object; /* Target mesh object name or UUID when mode is 'spinObject'. */
} mp_tool_animation_create_turntable_settings;
/* One-click 360° seamless looping turntable animation generator: creates an auto-framed orbital 50mm camera clip or object spin clip ready for MP4/HEVC/ProRes export. */
static inline mp_tool_reply mp_tool_animation_create_turntable(mp_scene *scene, mp_tool_animation_create_turntable_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "clipName", settings.clip_name);
    mp_set_number(&w, "elevationDegrees", settings.elevation_degrees);
    mp_set_number(&w, "focalLengthMM", settings.focal_length_mm);
    mp_set_integer(&w, "fps", settings.fps);
    mp_set_integer(&w, "frameCount", settings.frame_count);
    mp_set_text(&w, "mode", settings.mode);
    mp_set_text(&w, "object", settings.object);
    return mp_tool(scene, "animation_create_turntable", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Mesh object name or UUID to unwrap. */
    mp_number angle_threshold_degrees; /* Dihedral angle threshold in degrees for automatic seam marking (default 45). */
    mp_flag clear_existing_seams; /* Replace any existing seam flags before auto-seam detection (default true). */
    mp_flag equalize_texel_density; /* Normalize uniform texel density across all islands before packing (default true). */
    mp_integer padding_pixels; /* Island gutter padding in pixels (default 4). */
    mp_number target_texels_per_meter; /* Target texel density in px/m (default 512). */
    mp_integer texture_size; /* Target texture resolution in pixels (default 2048). */
} mp_tool_uv_smart_unwrap_settings;
/* One-click Smart UV Auto-Seam, LSCM Unwrap, Texel Density Equalizer, and Island Packer: automatically detects dihedral angle seams, unwraps all islands, cuts further wherever a piece would fold over itself so that no faces overlap, normalizes texel density, and packs with clean pixel padding. */
static inline mp_tool_reply mp_tool_uv_smart_unwrap(mp_scene *scene, mp_tool_uv_smart_unwrap_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "angleThresholdDegrees", settings.angle_threshold_degrees);
    mp_set_flag(&w, "clearExistingSeams", settings.clear_existing_seams);
    mp_set_flag(&w, "equalizeTexelDensity", settings.equalize_texel_density);
    mp_set_integer(&w, "paddingPixels", settings.padding_pixels);
    mp_set_number(&w, "targetTexelsPerMeter", settings.target_texels_per_meter);
    mp_set_integer(&w, "textureSize", settings.texture_size);
    return mp_tool(scene, "uv_smart_unwrap", mp_end(&w));
}

typedef struct {
    mp_integer flute_count; /* Number of vertical flutes 8..36 (default 20). */
    mp_number flute_depth; /* Flute carve depth in meters (default 0.022). */
    mp_number height; /* Total column height in meters (default 3.2). */
    const char *material; /* Optional material name or UUID to assign. */
    const char *name; /* Optional object name (default 'FlutedColumn'). */
    mp_number radius; /* Column shaft radius in meters (default 0.28). */
    mp_vector rotation_degrees; /* Euler XYZ rotation [rx, ry, rz] in degrees. */
    mp_vector scale; /* Scale [sx, sy, sz]. */
    mp_vector translation; /* World translation [x, y, z] in meters. */
} mp_tool_object_add_fluted_column_settings;
/* Add a classical fluted architectural column (square plinth + molded base + sinusoidally fluted shaft with entasis + square abacus capital) resting on Y = 0. */
static inline mp_tool_reply mp_tool_object_add_fluted_column(mp_scene *scene, mp_tool_object_add_fluted_column_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_integer(&w, "fluteCount", settings.flute_count);
    mp_set_number(&w, "fluteDepth", settings.flute_depth);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_fluted_column", mp_end(&w));
}

typedef struct {
    mp_flag include_handrail; /* Include outer balusters and swept spiral handrail (default true). */
    mp_number inner_radius; /* Central column radius in meters (default 0.24). */
    const char *material; /* Optional material name or UUID to assign. */
    const char *name; /* Optional object name (default 'SpiralStaircase'). */
    mp_number outer_radius; /* Outer stair radius in meters (default 1.35). */
    mp_vector rotation_degrees; /* Euler XYZ rotation [rx, ry, rz] in degrees. */
    mp_vector scale; /* Scale [sx, sy, sz]. */
    mp_integer step_count; /* Number of steps 4..64 (default 16). */
    mp_number total_height; /* Total vertical rise in meters (default 3.2). */
    mp_number total_turns; /* Number of helical turns 0.25..4.0 (default 1.0). */
    mp_vector translation; /* World translation [x, y, z] in meters. */
} mp_tool_object_add_spiral_staircase_settings;
/* Add an architectural helical spiral staircase (central structural column + radial treads + outer balusters and swept spiral handrail) resting on Y = 0. */
static inline mp_tool_reply mp_tool_object_add_spiral_staircase(mp_scene *scene, mp_tool_object_add_spiral_staircase_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_flag(&w, "includeHandrail", settings.include_handrail);
    mp_set_number(&w, "innerRadius", settings.inner_radius);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "outerRadius", settings.outer_radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "stepCount", settings.step_count);
    mp_set_number(&w, "totalHeight", settings.total_height);
    mp_set_number(&w, "totalTurns", settings.total_turns);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_spiral_staircase", mp_end(&w));
}

typedef struct {
    const char *bark_material; /* Optional bark material name or UUID (slot 0). */
    mp_integer branch_depth; /* Recursive branching levels 1..3 (default 2). */
    const char *foliage_material; /* Optional foliage material name or UUID (slot 1). */
    mp_number height; /* Approximate tree height in meters (default 3.6). */
    const char *name; /* Optional object name (default 'ProceduralTree'). */
    mp_vector rotation_degrees; /* Euler XYZ rotation [rx, ry, rz] in degrees. */
    mp_vector scale; /* Scale [sx, sy, sz]. */
    mp_integer seed; /* Deterministic PRNG seed (default 421). */
    mp_vector translation; /* World translation [x, y, z] in meters. */
    mp_number trunk_radius; /* Base trunk radius in meters (default 0.16). */
} mp_tool_object_add_procedural_tree_settings;
/* Add a deterministic branching 3D courtyard tree (material slot 0 = bark trunk & limbs, material slot 1 = organic foliage canopy clusters) resting on Y = 0. */
static inline mp_tool_reply mp_tool_object_add_procedural_tree(mp_scene *scene, mp_tool_object_add_procedural_tree_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "barkMaterial", settings.bark_material);
    mp_set_integer(&w, "branchDepth", settings.branch_depth);
    mp_set_text(&w, "foliageMaterial", settings.foliage_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "trunkRadius", settings.trunk_radius);
    return mp_tool(scene, "object_add_procedural_tree", mp_end(&w));
}

typedef struct {
    mp_number depth; /* Terrain depth along Z in meters (default 14.0). */
    mp_number max_height; /* Peak elevation in meters (default 3.2). */
    const char *name; /* Optional object name (default 'Terrain'). */
    mp_integer resolution; /* Grid resolution per axis 8..160 (default 64). */
    const char *rock_material; /* Optional cliff/rock material name or UUID (slot 1). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer seed; /* Deterministic PRNG seed (default 421). */
    mp_flag skirt_base; /* Add architectural diorama side skirts (default true). */
    const char *snow_material; /* Optional snow/summit material name or UUID (slot 2). */
    const char *style; /* Terrain preset style (default 'alpinePeaks'). One of: alpinePeaks, canyonMesa, rollingHills, volcanicCrater. */
    mp_vector translation; /* World translation [x, y, z] in meters. */
    const char *valley_material; /* Optional valley material name or UUID (slot 0). */
    mp_number width; /* Terrain width along X in meters (default 14.0). */
} mp_tool_object_add_terrain_settings;
/* Add a deterministic multi-biome procedural 3D landscape mesh (slot 0 = valley meadow, slot 1 = cliff rock, slot 2 = summit snow) with optional diorama base skirt. */
static inline mp_tool_reply mp_tool_object_add_terrain(mp_scene *scene, mp_tool_object_add_terrain_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_number(&w, "maxHeight", settings.max_height);
    mp_set_text(&w, "name", settings.name);
    mp_set_integer(&w, "resolution", settings.resolution);
    mp_set_text(&w, "rockMaterial", settings.rock_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_flag(&w, "skirtBase", settings.skirt_base);
    mp_set_text(&w, "snowMaterial", settings.snow_material);
    mp_set_text(&w, "style", settings.style);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "valleyMaterial", settings.valley_material);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_terrain", mp_end(&w));
}

typedef struct {
    const char *accent_material; /* Optional joint accent material name or UUID (slot 1). */
    const char *body_material; /* Optional armor body material name or UUID (slot 0). */
    mp_number height; /* Character standing height in meters (default 1.85). */
    const char *name; /* Character object name (default 'StudioRobot'). */
    const char *pose; /* Initial IK pose preset (default 'heroWave'). One of: neutral, heroWave, stride. */
    mp_vector translation; /* World translation [x, y, z] in meters. */
    const char *visor_material; /* Optional emissive visor material name or UUID (slot 2). */
} mp_tool_rig_add_articulated_character_settings;
/* One-click Articulated IK Character / Studio Robot Rig: atomically creates a sculpted 3-slot PBR character mesh, 15-joint hierarchical SkeletonResource, Dual-Quaternion automatic skin binding, 2-Bone Analytic IK pose constraints, and idle animation clip. */
static inline mp_tool_reply mp_tool_rig_add_articulated_character(mp_scene *scene, mp_tool_rig_add_articulated_character_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "accentMaterial", settings.accent_material);
    mp_set_text(&w, "bodyMaterial", settings.body_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "pose", settings.pose);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "visorMaterial", settings.visor_material);
    return mp_tool(scene, "rig_add_articulated_character", mp_end(&w));
}

typedef struct {
    mp_texts objects; /* Required. Ordered array of object names or UUIDs to align or distribute. */
    const char *operation; /* Required. Layout operation. One of: groundOnY0, alignCenterX, alignCenterZ, distributeX, distributeZ, stackY. */
    mp_number spacing; /* Gap spacing in meters between adjacent bounding boxes for distribute/stack operations (default 0.25). */
} mp_tool_scene_align_and_distribute_settings;
/* Precision multi-object alignment and distribution using evaluated world bounding boxes (groundOnY0, alignCenterX, alignCenterZ, distributeX, distributeZ, stackY) in one atomic undoable transaction. */
static inline mp_tool_reply mp_tool_scene_align_and_distribute(mp_scene *scene, mp_tool_scene_align_and_distribute_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_text(&w, "operation", settings.operation);
    mp_set_number(&w, "spacing", settings.spacing);
    return mp_tool(scene, "scene_align_and_distribute", mp_end(&w));
}

typedef struct {
    mp_number azimuth_degrees; /* Angle around +Y (0 = front, +Z; 35 = front right; default 32). */
    const char *camera; /* Camera name or UUID. Without it, a new one. */
    mp_number distance_scale; /* Distance in sizes of the subject. Default shows all of it, at least 3.1. Smaller may cut parts off, which the reply then says. */
    mp_number elevation_degrees; /* Angle above the ground (-60 to 85, default 24). */
    mp_number focal_length_mm; /* Default 50. */
    const char *name; /* Name of a new camera (default 'HeroCamera'). */
    mp_texts objects; /* Object names or UUIDs (default: all visible meshes except a studio backdrop). */
    mp_flag set_active; /* Render through it (default true). */
} mp_tool_camera_frame_subject_settings;
/* Point a camera at chosen objects, or all visible meshes, so that everything is inside the picture. Returns the focusDistance for depth of field. */
static inline mp_tool_reply mp_tool_camera_frame_subject(mp_scene *scene, mp_tool_camera_frame_subject_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "azimuthDegrees", settings.azimuth_degrees);
    mp_set_text(&w, "camera", settings.camera);
    mp_set_number(&w, "distanceScale", settings.distance_scale);
    mp_set_number(&w, "elevationDegrees", settings.elevation_degrees);
    mp_set_number(&w, "focalLengthMM", settings.focal_length_mm);
    mp_set_text(&w, "name", settings.name);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_flag(&w, "setActive", settings.set_active);
    return mp_tool(scene, "camera_frame_subject", mp_end(&w));
}

typedef struct {
    const char *output_path; /* Required. Destination .stl file path. */
    mp_texts allow_loss; /* Approved lighting, optics, materials, animation and hierarchy losses, or all. */
    mp_flag ascii; /* Write ASCII STL instead of compact Binary STL (default false). */
    mp_flag overwrite; /* Replace an existing destination (default false). */
    mp_number unit_scale; /* Output coordinate scale multiplier (1000.0 = meters to mm, 1.0 = meters; default 1000.0). */
} mp_tool_export_stl_settings;
/* Export evaluated visible scene geometry to a Binary or ASCII .stl file for 3D printing slicers (default unitScale = 1000.0 for millimeters). */
static inline mp_tool_reply mp_tool_export_stl(mp_scene *scene, mp_tool_export_stl_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_texts(&w, "allowLoss", settings.allow_loss);
    mp_set_flag(&w, "ascii", settings.ascii);
    mp_set_flag(&w, "overwrite", settings.overwrite);
    mp_set_number(&w, "unitScale", settings.unit_scale);
    return mp_tool(scene, "export_stl", mp_end(&w));
}

typedef struct {
    const char *path; /* Required. Path to an .stl file on disk. */
    const char *name; /* Optional custom object name. */
    mp_number unit_scale; /* Input scale multiplier to meters (0.001 = mm to meters; default 0.001). */
} mp_tool_import_stl_settings;
/* Import a Binary or ASCII .stl file (auto-detected) with spatial vertex welding into a clean manifold mesh object. */
static inline mp_tool_reply mp_tool_import_stl(mp_scene *scene, mp_tool_import_stl_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "path", settings.path);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "unitScale", settings.unit_scale);
    return mp_tool(scene, "import_stl", mp_end(&w));
}

typedef struct {
    mp_vector build_volume_mm; /* Printer build volume [X, Y, Z] in millimeters (default [256, 256, 256]). */
    mp_number infill_fraction; /* Infill fraction in [0, 1] for filament mass estimate (default 0.20). */
} mp_tool_scene_print_prep_check_settings;
/* One-click 3D-Printing Readiness Validator: checks every visible mesh for watertightness, non-manifold/open boundary edges, build-plate fit in mm, exact volume in cm³, and estimated PLA filament weight in grams. */
static inline mp_tool_reply mp_tool_scene_print_prep_check(mp_scene *scene, mp_tool_scene_print_prep_check_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_vector(&w, "buildVolumeMM", settings.build_volume_mm);
    mp_set_number(&w, "infillFraction", settings.infill_fraction);
    return mp_tool(scene, "scene_print_prep_check", mp_end(&w));
}

typedef struct {
    mp_number fog_base_height; /* World-space Y altitude in meters of peak mist density (default 0.0). */
    mp_vector fog_color; /* Linear RGB in-scattering haze color [r, g, b]. */
    mp_number fog_density; /* Linear volumetric extinction density in m⁻¹ (0 disables fog; typical 0.01..0.15). */
    mp_number fog_height_falloff; /* Vertical exponential falloff rate in m⁻¹ (higher hugs ground/water; default 0.30). */
    mp_number fog_max_opacity; /* Upper cap on fog opacity in [0, 1] (default 0.88). */
    mp_number fog_start_distance; /* Camera distance in meters before fog begins accumulating (default 0.5). */
    const char *preset; /* Optional one-click atmospheric fog preset. One of: clear, goldenMist, blueHourHaze, alpineFog. */
} mp_tool_configure_atmosphere_settings;
/* Configure physically-based analytical exponential height fog and atmospheric haze shared identically across both Real-Time Metal and Hardware Metal Path Tracer 2.0. */
static inline mp_tool_reply mp_tool_configure_atmosphere(mp_scene *scene, mp_tool_configure_atmosphere_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "fogBaseHeight", settings.fog_base_height);
    mp_set_vector(&w, "fogColor", settings.fog_color);
    mp_set_number(&w, "fogDensity", settings.fog_density);
    mp_set_number(&w, "fogHeightFalloff", settings.fog_height_falloff);
    mp_set_number(&w, "fogMaxOpacity", settings.fog_max_opacity);
    mp_set_number(&w, "fogStartDistance", settings.fog_start_distance);
    mp_set_text(&w, "preset", settings.preset);
    return mp_tool(scene, "configure_atmosphere", mp_end(&w));
}

typedef struct {
    mp_number crown_height; /* Crown height above girdle in meters (default 0.16). */
    const char *cut; /* Gemstone cut style. One of: brilliant, emerald. */
    mp_integer facets; /* Radial facet count for brilliant cut (8..32, default 16). */
    const char *material; /* Optional material name or UUID. */
    const char *name; /* Optional object name. */
    mp_number pavilion_depth; /* Pavilion depth below girdle in meters (default 0.36). */
    mp_number radius; /* Girdle radius in meters (default 0.4). */
    mp_flag rest_on_y_0; /* Shift gemstone vertically so culet/base rests on Y = 0 (default false). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_gemstone_settings;
/* Add a watertight, razor-faceted Round Brilliant Diamond or Emerald Step-Cut Gemstone engineered for physical dielectric Path Tracing (IOR 1.77–2.42). */
static inline mp_tool_reply mp_tool_object_add_gemstone(mp_scene *scene, mp_tool_object_add_gemstone_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "crownHeight", settings.crown_height);
    mp_set_text(&w, "cut", settings.cut);
    mp_set_integer(&w, "facets", settings.facets);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "pavilionDepth", settings.pavilion_depth);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_flag(&w, "restOnY0", settings.rest_on_y_0);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_gemstone", mp_end(&w));
}

typedef struct {
    mp_number arch_thickness; /* Masonry ring/pier width in meters (default 0.42). */
    mp_number depth; /* Arch depth/thickness along Z in meters (default 0.65). */
    mp_number height; /* Total archway height in meters (default 3.2). */
    const char *material; /* Optional material name or UUID. */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Arch curve segments (6..64, default 20). */
    mp_number span; /* Inner arch clear span width in meters (default 2.4). */
    const char *style; /* Archway architectural style. One of: semicircular, gothic. */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_archway_settings;
/* Add a watertight classical semicircular or pointed Gothic stone archway resting cleanly on Y = 0. */
static inline mp_tool_reply mp_tool_object_add_archway(mp_scene *scene, mp_tool_object_add_archway_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "archThickness", settings.arch_thickness);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_number(&w, "span", settings.span);
    mp_set_text(&w, "style", settings.style);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_archway", mp_end(&w));
}

typedef struct {
    mp_flag hemisphere; /* True for thin-walled hemisphere dome on Y = 0; false for full geodesic sphere (default true). */
    const char *material; /* Optional material name or UUID. */
    const char *name; /* Optional object name. */
    mp_number radius; /* Outer dome radius in meters (default 1.2). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer subdivisions; /* Icosahedral subdivision frequency (0..3, default 2). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number wall_thickness; /* Glass shell wall thickness in meters when hemisphere=true (default 0.035). */
} mp_tool_object_add_geodesic_dome_settings;
/* Add a watertight icosahedral Geodesic Sphere or thin-walled crystal Geodesic Hemisphere Cloche Dome resting on Y = 0. */
static inline mp_tool_reply mp_tool_object_add_geodesic_dome(mp_scene *scene, mp_tool_object_add_geodesic_dome_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_flag(&w, "hemisphere", settings.hemisphere);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "subdivisions", settings.subdivisions);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "wallThickness", settings.wall_thickness);
    return mp_tool(scene, "object_add_geodesic_dome", mp_end(&w));
}

typedef struct {
    mp_number arch_rise; /* Arch rise height at mid-span in meters (default 1.45). */
    mp_number deck_thickness; /* Structural stone arch deck thickness in meters (default 0.34). */
    const char *material; /* Optional material name or UUID. */
    const char *name; /* Optional object name. */
    mp_number parapet_height; /* Side stone parapet wall height in meters (default 0.68). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Arch curve segments (8..64, default 24). */
    mp_number span; /* Total bridge span along X in meters (default 6.2). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Walkway width along Z in meters (default 2.2). */
} mp_tool_object_add_arched_bridge_settings;
/* Add a watertight Venetian arched stone footbridge with curved deck arch, open canal soffit, and twin stone parapets resting on Y = 0. */
static inline mp_tool_reply mp_tool_object_add_arched_bridge(mp_scene *scene, mp_tool_object_add_arched_bridge_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "archRise", settings.arch_rise);
    mp_set_number(&w, "deckThickness", settings.deck_thickness);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "parapetHeight", settings.parapet_height);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_number(&w, "span", settings.span);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_arched_bridge", mp_end(&w));
}

typedef struct {
    mp_number beam; /* Maximum beam width along X in meters (default 0.88). */
    mp_number height; /* Midship hull depth in meters (default 0.44). */
    mp_number length; /* Hull length along Z in meters (default 3.8). */
    const char *material; /* Optional material name or UUID. */
    const char *name; /* Optional object name. */
    mp_number prow_curve; /* Upward sheer curve lift at prow and stern in meters (default 0.52). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Longitudinal loft stations (8..48, default 20). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_boat_hull_settings;
/* Add a watertight, smooth-shaded double-ended Venetian Gondola boat hull with gracefully swept prow and stern sheer. */
static inline mp_tool_reply mp_tool_object_add_boat_hull(mp_scene *scene, mp_tool_object_add_boat_hull_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "beam", settings.beam);
    mp_set_number(&w, "height", settings.height);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "prowCurve", settings.prow_curve);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_boat_hull", mp_end(&w));
}

typedef struct {
    mp_number arm_reach; /* Horizontal bracket arm overhang along +X in meters (default 0.42). */
    mp_number base_radius; /* Octagonal base pedestal radius in meters (default 0.18). */
    const char *glass_material; /* Optional material name or UUID for slot 1 (glowing lantern glass). */
    mp_number height; /* Total lamppost height in meters (default 3.2). */
    const char *iron_material; /* Optional material name or UUID for slot 0 (wrought iron). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_lantern_post_settings;
/* Add a watertight ornate Venetian canal streetlamp post resting on Y = 0 with two material slots (slot 0 = wrought iron shaft/arm/cap, slot 1 = glowing hexagonal lantern glass). */
static inline mp_tool_reply mp_tool_object_add_lantern_post(mp_scene *scene, mp_tool_object_add_lantern_post_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "armReach", settings.arm_reach);
    mp_set_number(&w, "baseRadius", settings.base_radius);
    mp_set_text(&w, "glassMaterial", settings.glass_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "ironMaterial", settings.iron_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_lantern_post", mp_end(&w));
}

typedef struct {
    mp_number bowl_radius; /* Outer bowl radius in meters (default 0.048). */
    mp_number foot_radius; /* Base foot radius in meters (default 0.042). */
    mp_number height; /* Total glass height in meters (default 0.24). */
    const char *material; /* Optional material name or UUID. */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Radial revolution segments (16..64, default 32). */
    mp_number stem_height; /* Stem height in meters (default 0.105). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number wall_thickness; /* Glass wall thickness in meters (default 0.0028). */
} mp_tool_object_add_wine_glass_settings;
/* Add a watertight thin-walled crystal wine goblet resting on Y = 0 with hollow interior bowl engineered for physical dielectric Path Tracing. */
static inline mp_tool_reply mp_tool_object_add_wine_glass(mp_scene *scene, mp_tool_object_add_wine_glass_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "bowlRadius", settings.bowl_radius);
    mp_set_number(&w, "footRadius", settings.foot_radius);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_number(&w, "stemHeight", settings.stem_height);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "wallThickness", settings.wall_thickness);
    return mp_tool(scene, "object_add_wine_glass", mp_end(&w));
}

typedef struct {
    mp_number back_height; /* Total backrest height in meters (default 0.84). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_number seat_depth; /* Seat depth along Z in meters (default 0.68). */
    mp_number seat_height; /* Seat height from floor in meters (default 0.42). */
    mp_number seat_width; /* Seat width along X in meters (default 0.72). */
    mp_vector translation; /* World translation [x, y, z]. */
    const char *upholstery_material; /* Optional material name or UUID for slot 1 (seat & back cushions). */
    const char *wood_material; /* Optional material name or UUID for slot 0 (wood frame & legs). */
} mp_tool_object_add_midcentury_chair_settings;
/* Add a watertight Mid-Century Modern lounge chair resting on Y = 0 with splayed tapered wood legs, sculpted armrests (slot 0), and contoured upholstery cushions (slot 1). */
static inline mp_tool_reply mp_tool_object_add_midcentury_chair(mp_scene *scene, mp_tool_object_add_midcentury_chair_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "backHeight", settings.back_height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_number(&w, "seatDepth", settings.seat_depth);
    mp_set_number(&w, "seatHeight", settings.seat_height);
    mp_set_number(&w, "seatWidth", settings.seat_width);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "upholsteryMaterial", settings.upholstery_material);
    mp_set_text(&w, "woodMaterial", settings.wood_material);
    return mp_tool(scene, "object_add_midcentury_chair", mp_end(&w));
}

typedef struct {
    const char *bulb_material; /* Optional material name or UUID for slot 1 (glowing bulb). */
    mp_number cord_length; /* Suspension rod length above shade in meters (default 0.95). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Radial revolution segments (16..64, default 32). */
    mp_number shade_height; /* Dome shade height in meters (default 0.22). */
    const char *shade_material; /* Optional material name or UUID for slot 0 (metal shade & rod). */
    mp_number shade_radius; /* Outer dome shade radius in meters (default 0.28). */
    mp_vector translation; /* World translation [x, y, z] of shade bottom rim. */
} mp_tool_object_add_pendant_lamp_settings;
/* Add a watertight designer spun-metal dome pendant light fixture with ceiling canopy, suspension rod, thin-walled dome shade (slot 0), and glowing Edison bulb (slot 1). */
static inline mp_tool_reply mp_tool_object_add_pendant_lamp(mp_scene *scene, mp_tool_object_add_pendant_lamp_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "bulbMaterial", settings.bulb_material);
    mp_set_number(&w, "cordLength", settings.cord_length);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_number(&w, "shadeHeight", settings.shade_height);
    mp_set_text(&w, "shadeMaterial", settings.shade_material);
    mp_set_number(&w, "shadeRadius", settings.shade_radius);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_pendant_lamp", mp_end(&w));
}

typedef struct {
    const char *source_object; /* Required. Name or UUID of the mesh object to instance. */
    mp_vector center; /* Scatter center [x, y, z] when surfaceObject is omitted (default [0, 0, 0]). */
    mp_integer count; /* Number of scattered instances (1..128, default 12). */
    mp_number max_scale; /* Maximum uniform random scale (default 1.25). */
    mp_number min_scale; /* Minimum uniform random scale (default 0.75). */
    mp_number radius; /* Scatter radius in meters when surfaceObject is omitted (default 2.0). */
    mp_flag random_yaw; /* Randomize Y-axis rotation across [0..360°] (default true). */
    mp_integer seed; /* Deterministic PRNG seed (default 421). */
    const char *surface_object; /* Optional name or UUID of a surface object whose top bounds define the scatter region and resting Y height. */
} mp_tool_scene_scatter_objects_settings;
/* Deterministically scatter linked instances of a source mesh object over a rectangular or circular footprint (or the top surface of a target surface object) in a single atomic undoable batch transaction. */
static inline mp_tool_reply mp_tool_scene_scatter_objects(mp_scene *scene, mp_tool_scene_scatter_objects_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "sourceObject", settings.source_object);
    mp_set_vector(&w, "center", settings.center);
    mp_set_integer(&w, "count", settings.count);
    mp_set_number(&w, "maxScale", settings.max_scale);
    mp_set_number(&w, "minScale", settings.min_scale);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_flag(&w, "randomYaw", settings.random_yaw);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_text(&w, "surfaceObject", settings.surface_object);
    return mp_tool(scene, "scene_scatter_objects", mp_end(&w));
}

typedef struct {
    const char *from_material; /* Required. Source material name or UUID to replace. */
    const char *to_material; /* Required. Replacement material name or UUID. */
} mp_tool_scene_batch_material_replace_settings;
/* Atomically replace every material slot reference to `fromMaterial` with `toMaterial` across all mesh objects in the scene in one undoable batch transaction. */
static inline mp_tool_reply mp_tool_scene_batch_material_replace(mp_scene *scene, mp_tool_scene_batch_material_replace_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "fromMaterial", settings.from_material);
    mp_set_text(&w, "toMaterial", settings.to_material);
    return mp_tool(scene, "scene_batch_material_replace", mp_end(&w));
}

typedef struct {
    const char *piece; /* Required. Staunton piece kind. One of: king, queen, rook, bishop, knight, pawn. */
    mp_number height; /* Optional piece height in meters (defaults to tournament Staunton proportions). */
    const char *material; /* Optional material name or UUID. */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Radial lathe segments (12..48, default 28). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_chess_piece_settings;
/* Add a watertight, 3D-printable turned Staunton chess piece (king, queen, rook, bishop, knight, or pawn) resting cleanly on Y = 0. */
static inline mp_tool_reply mp_tool_object_add_chess_piece(mp_scene *scene, mp_tool_object_add_chess_piece_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "piece", settings.piece);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_chess_piece", mp_end(&w));
}

typedef struct {
    mp_number board_size; /* Playing surface width in meters (default 0.56). */
    mp_flag mid_game_pose; /* True for dramatic mid-game center duel; false for opening rank setup (default true). */
    const char *style; /* Material theme for board and pieces. One of: classicMarbleWalnut, luxuryGoldObsidian, crystalIridescent. */
} mp_tool_scene_add_chess_set_settings;
/* Add a complete inlaid 8×8 luxury chessboard and all 32 instanced Staunton chess pieces in a single atomic undoable transaction. */
static inline mp_tool_reply mp_tool_scene_add_chess_set(mp_scene *scene, mp_tool_scene_add_chess_set_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "boardSize", settings.board_size);
    mp_set_flag(&w, "midGamePose", settings.mid_game_pose);
    mp_set_text(&w, "style", settings.style);
    return mp_tool(scene, "scene_add_chess_set", mp_end(&w));
}

typedef struct {
    const char *body_material; /* Optional material name or UUID for slot 0 (ebony lacquer body & sharp keys). */
    const char *brass_material; /* Optional material name or UUID for slot 1 (cast-gold harp, lid stick, pedals & casters). */
    const char *keys_material; /* Optional material name or UUID for slot 2 (ivory white natural keys). */
    mp_number length; /* Grand piano rim length in meters (default 2.25). */
    mp_number lid_angle_degrees; /* Open lid elevation angle in degrees [0..55] (default 36). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Keyboard width in meters (default 1.52). */
} mp_tool_object_add_grand_piano_settings;
/* Add a watertight Steinway-style Concert Grand Piano resting on Y = 0 with S-curved bentwood rim, open angled lid, brass prop stick, cast-gold acoustic harp, 5-octave ivory/ebony keyboard, fluted legs with brass casters, and 3-pedal lyre (slot 0 = lacquer body, slot 1 = cast gold harp & brass, slot 2 = ivory keys). */
static inline mp_tool_reply mp_tool_object_add_grand_piano(mp_scene *scene, mp_tool_object_add_grand_piano_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "bodyMaterial", settings.body_material);
    mp_set_text(&w, "brassMaterial", settings.brass_material);
    mp_set_text(&w, "keysMaterial", settings.keys_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_number(&w, "lidAngleDegrees", settings.lid_angle_degrees);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_grand_piano", mp_end(&w));
}

typedef struct {
    mp_number depth; /* Bench depth in meters (default 0.38). */
    mp_number height; /* Seat height in meters (default 0.49). */
    const char *leather_material; /* Optional material name or UUID for slot 1 (tufted leather cushion). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Bench width in meters (default 0.86). */
    const char *wood_material; /* Optional material name or UUID for slot 0 (wood frame & legs). */
} mp_tool_object_add_piano_bench_settings;
/* Add a watertight tufted concert piano bench resting on Y = 0 with 4 tapered legs (slot 0 = wood frame, slot 1 = leather seat cushion). */
static inline mp_tool_reply mp_tool_object_add_piano_bench(mp_scene *scene, mp_tool_object_add_piano_bench_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "leatherMaterial", settings.leather_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    mp_set_text(&w, "woodMaterial", settings.wood_material);
    return mp_tool(scene, "object_add_piano_bench", mp_end(&w));
}

typedef struct {
    mp_number base_radius; /* Tower base radius in meters (default 1.45). */
    const char *beacon_material; /* Optional material for slot 2 (glowing Fresnel beacon). */
    mp_number height; /* Total lighthouse height in meters (default 9.5). */
    const char *name; /* Optional object name. */
    const char *red_material; /* Optional material for slot 1 (crimson stripes & cupola). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Radial segments (12..48, default 28). */
    mp_integer stripes; /* Number of alternating masonry stripes (2..9, default 5). */
    mp_number top_radius; /* Tower neck radius under gallery in meters (default 0.88). */
    mp_vector translation; /* World translation [x, y, z]. */
    const char *white_material; /* Optional material for slot 0 (white masonry). */
} mp_tool_object_add_lighthouse_settings;
/* Add a watertight striped coastal lighthouse tower resting on Y = 0 with cantilevered gallery deck, glowing Fresnel lantern room, and cupola spire (slot 0 = white masonry, slot 1 = crimson stripes & cupola, slot 2 = glowing beacon glass). */
static inline mp_tool_reply mp_tool_object_add_lighthouse(mp_scene *scene, mp_tool_object_add_lighthouse_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "baseRadius", settings.base_radius);
    mp_set_text(&w, "beaconMaterial", settings.beacon_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "redMaterial", settings.red_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_integer(&w, "stripes", settings.stripes);
    mp_set_number(&w, "topRadius", settings.top_radius);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "whiteMaterial", settings.white_material);
    return mp_tool(scene, "object_add_lighthouse", mp_end(&w));
}

typedef struct {
    mp_number height; /* Cliff plateau height in meters (default 3.2). */
    const char *material; /* Optional material name or UUID. */
    const char *name; /* Optional object name. */
    mp_number plateau_radius; /* Flat summit plateau radius in meters (default 2.6). */
    mp_number radius; /* Seafloor base radius in meters (default 6.5). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer seed; /* Deterministic noise seed (default 421). */
    mp_integer segments; /* Radial cliff segments (12..64, default 36). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_cliff_island_settings;
/* Add a watertight rugged basalt coastal sea-cliff island with a flat lighthouse summit plateau at Y = height and base at Y = 0. */
static inline mp_tool_reply mp_tool_object_add_cliff_island(mp_scene *scene, mp_tool_object_add_cliff_island_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "plateauRadius", settings.plateau_radius);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_cliff_island", mp_end(&w));
}

typedef struct {
    mp_number basin_radius; /* Lower stone basin radius in meters (default 1.65). */
    mp_number height; /* Total stone fountain height in meters (default 2.35). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Radial segments (12..64, default 36). */
    const char *stone_material; /* Optional material for slot 0 (carved marble/stone). */
    mp_integer tiers; /* Number of upper water bowl tiers (1..3, default 2). */
    mp_vector translation; /* World translation [x, y, z]. */
    const char *water_material; /* Optional material for slot 1 (reflective/refractive water). */
} mp_tool_object_add_fountain_settings;
/* Add a watertight 2-slot Classical Tiered Courtyard Fountain resting on Y = 0 (slot 0 = carved stone basin, baluster stem, tiered bowls & finial; slot 1 = still water pools & rising plume). */
static inline mp_tool_reply mp_tool_object_add_fountain(mp_scene *scene, mp_tool_object_add_fountain_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "basinRadius", settings.basin_radius);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_integer(&w, "tiers", settings.tiers);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "waterMaterial", settings.water_material);
    return mp_tool(scene, "object_add_fountain", mp_end(&w));
}

typedef struct {
    mp_number height; /* Planter height in meters (default 0.78). */
    const char *name; /* Optional object name. */
    const char *pot_material; /* Optional material for slot 0 (terracotta/marble/stone urn). */
    mp_number radius; /* Outer rim radius in meters (default 0.52). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Radial segments (12..64, default 32). */
    const char *soil_material; /* Optional material for slot 1 (potting soil). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_planter_settings;
/* Add a watertight 2-slot Neoclassical Botanical Planter Urn resting on Y = 0 (slot 0 = sculpted vessel & rolled lip; slot 1 = rich potting soil mound). */
static inline mp_tool_reply mp_tool_object_add_planter(mp_scene *scene, mp_tool_object_add_planter_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "potMaterial", settings.pot_material);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_text(&w, "soilMaterial", settings.soil_material);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_planter", mp_end(&w));
}

typedef struct {
    mp_number depth; /* Roof eave depth along Z in meters (default 4.6). */
    mp_number eave_flare; /* Corner upward sweep strength [0..0.85] (default 0.34). */
    mp_number height; /* Roof slope rise in meters (default 1.45). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Grid subdivision per axis (4..24, default 12). */
    const char *soffit_material; /* Optional material for slot 1 (cedar timber underside). */
    const char *tile_material; /* Optional material for slot 0 (slate/ceramic roof tiles). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Roof eave width along X in meters (default 4.6). */
} mp_tool_object_add_pagoda_roof_settings;
/* Add a watertight 2-slot curved swept-eave Japanese Pagoda Roof (`Irimoya` upturned corners + ridge beam & finials) resting on Y = 0 (slot 0 = roof tiles & ridge, slot 1 = timber soffit underside). */
static inline mp_tool_reply mp_tool_object_add_pagoda_roof(mp_scene *scene, mp_tool_object_add_pagoda_roof_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_number(&w, "eaveFlare", settings.eave_flare);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_text(&w, "soffitMaterial", settings.soffit_material);
    mp_set_text(&w, "tileMaterial", settings.tile_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_pagoda_roof", mp_end(&w));
}

typedef struct {
    const char *cap_material; /* Optional material for slot 1 (black kasagi cap, plaque & stone bases). */
    mp_number height; /* Total gate height in meters (default 4.2). */
    const char *name; /* Optional object name. */
    mp_number pillar_radius; /* Main pillar radius in meters (default 0.18). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Pillar radial segments (10..36, default 20). */
    mp_number span; /* Center-to-center pillar span in meters (default 3.2). */
    mp_vector translation; /* World translation [x, y, z]. */
    const char *vermilion_material; /* Optional material for slot 0 (vermilion lacquer pillars & beams). */
} mp_tool_object_add_torii_gate_settings;
/* Add a watertight 2-slot Traditional Japanese Shinto Torii Gate resting on Y = 0 with inward-leaning pillars, curved upturned kasagi lintel, tie-beam, plaque & granite bases (slot 0 = vermilion lacquer, slot 1 = obsidian cap & granite bases). */
static inline mp_tool_reply mp_tool_object_add_torii_gate(mp_scene *scene, mp_tool_object_add_torii_gate_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "capMaterial", settings.cap_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "pillarRadius", settings.pillar_radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_number(&w, "span", settings.span);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "vermilionMaterial", settings.vermilion_material);
    return mp_tool(scene, "object_add_torii_gate", mp_end(&w));
}

typedef struct {
    const char *body_material; /* Optional material for slot 0 (vessel body, spout & handle). */
    mp_number body_radius; /* Teapot belly radius in meters (default 0.52). */
    mp_number height; /* Teapot vessel height in meters (default 0.72). */
    const char *lid_material; /* Optional material for slot 1 (domed lid & finial knob). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Radial segments (14..64, default 36). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_ceramic_teapot_settings;
/* Add a watertight 2-slot Artisanal Ceramic / Jade Teapot resting on Y = 0 with bulbous body, S-curved spout, arched handle (slot 0), and domed lid with pearl finial knob (slot 1). */
static inline mp_tool_reply mp_tool_object_add_ceramic_teapot(mp_scene *scene, mp_tool_object_add_ceramic_teapot_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "bodyMaterial", settings.body_material);
    mp_set_number(&w, "bodyRadius", settings.body_radius);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "lidMaterial", settings.lid_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_ceramic_teapot", mp_end(&w));
}

typedef struct {
    const char *flame_material; /* Optional material for slot 2 (emissive teardrop flame). */
    mp_number height; /* Wax pillar height in meters (default 0.52). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Wax pillar radius in meters (default 0.16). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Radial segments (12..48, default 28). */
    mp_vector translation; /* World translation [x, y, z]. */
    const char *wax_material; /* Optional material for slot 0 (subsurface-scattering beeswax). */
    const char *wick_material; /* Optional material for slot 1 (braided cotton wick). */
} mp_tool_object_add_pillar_candle_settings;
/* Add a watertight 3-slot Sculpted Melted-Top Pillar Candle resting on Y = 0 (slot 0 = beeswax body, slot 1 = braided wick, slot 2 = teardrop glowing candle flame). */
static inline mp_tool_reply mp_tool_object_add_pillar_candle(mp_scene *scene, mp_tool_object_add_pillar_candle_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "flameMaterial", settings.flame_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "waxMaterial", settings.wax_material);
    mp_set_text(&w, "wickMaterial", settings.wick_material);
    return mp_tool(scene, "object_add_pillar_candle", mp_end(&w));
}

typedef struct {
    const char *body_material; /* Optional material for slot 0 (metallic clearcoat car paint). */
    const char *carbon_material; /* Optional material for slot 3 (carbon-fiber aero trim). */
    const char *glass_material; /* Optional material for slot 1 (tinted panoramic glass canopy). */
    mp_number height; /* Overall roofline height in meters (default 1.16). */
    const char *led_material; /* Optional material for slot 2 (emissive LED signature lightbars). */
    mp_number length; /* Overall vehicle length along Z in meters (default 4.65). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Longitudinal loft stations (14..40, default 26). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Overall vehicle width along X in meters (default 2.04). */
} mp_tool_object_add_concept_supercar_settings;
/* Add a watertight 4-slot Concept Electric Hypercar Coupe body aligned along +Z (slot 0 = clearcoat bodywork & GT wing, slot 1 = panoramic cockpit glass canopy, slot 2 = emissive front & rear LED lightbar blades, slot 3 = carbon-fiber aero splitter, skirts & diffuser). */
static inline mp_tool_reply mp_tool_object_add_concept_supercar(mp_scene *scene, mp_tool_object_add_concept_supercar_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "bodyMaterial", settings.body_material);
    mp_set_text(&w, "carbonMaterial", settings.carbon_material);
    mp_set_text(&w, "glassMaterial", settings.glass_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "ledMaterial", settings.led_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_concept_supercar", mp_end(&w));
}

typedef struct {
    const char *brake_material; /* Optional material for slot 2 (brake rotor & painted caliper). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Outer tire radius in meters (default 0.36). */
    const char *rim_material; /* Optional material for slot 1 (forged brushed alloy rim). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Radial segments (16..48, default 32). */
    mp_integer spokes; /* Number of forged split-spoke pairs (5..12, default 5). */
    const char *tire_material; /* Optional material for slot 0 (radial rubber tire). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Tire tread width along X in meters (default 0.28). */
} mp_tool_object_add_alloy_wheel_settings;
/* Add a watertight 3-slot Forged Performance Alloy Wheel & Tire resting on Y = 0 with axle along X (slot 0 = performance rubber tire, slot 1 = forged split-spoke alloy rim & hub, slot 2 = ventilated brake rotor & caliper). */
static inline mp_tool_reply mp_tool_object_add_alloy_wheel(mp_scene *scene, mp_tool_object_add_alloy_wheel_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "brakeMaterial", settings.brake_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_text(&w, "rimMaterial", settings.rim_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_integer(&w, "spokes", settings.spokes);
    mp_set_text(&w, "tireMaterial", settings.tire_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_alloy_wheel", mp_end(&w));
}

typedef struct {
    mp_flag has_spire_roof; /* Include conical slate spire roof & finial (default true). */
    mp_number height; /* Stone masonry height in meters (default 8.4). */
    mp_integer merlons; /* Number of crenelated merlon battlements (6..20, default 10). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Tower shaft radius in meters (default 2.1). */
    const char *roof_material; /* Optional material for slot 1 (conical slate roof). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Radial segments (14..48, default 28). */
    const char *stone_material; /* Optional material for slot 0 (ashlar stone masonry). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_castle_tower_settings;
/* Add a watertight 2-slot Medieval Cylindrical Castle Keep / Turret Tower resting on Y = 0 (slot 0 = battered masonry shaft, corbel collar & crenelated merlons; slot 1 = steep conical slate roof & finial). */
static inline mp_tool_reply mp_tool_object_add_castle_tower(mp_scene *scene, mp_tool_object_add_castle_tower_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_flag(&w, "hasSpireRoof", settings.has_spire_roof);
    mp_set_number(&w, "height", settings.height);
    mp_set_integer(&w, "merlons", settings.merlons);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_text(&w, "roofMaterial", settings.roof_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_castle_tower", mp_end(&w));
}

typedef struct {
    mp_number height; /* Wall height in meters (default 4.6). */
    mp_number length; /* Wall span along X in meters (default 7.5). */
    const char *material; /* Optional material name or UUID. */
    mp_integer merlons; /* Number of merlon pairs along the parapet (2..18, default 6). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_number thickness; /* Wall thickness along Z in meters (default 1.15). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_battlement_wall_settings;
/* Add a watertight Crenelated Stone Castle Curtain Wall Segment resting on Y = 0 aligned along X with battered foundation plinth, corbel cornice, and dual rows of merlons. */
static inline mp_tool_reply mp_tool_object_add_battlement_wall(mp_scene *scene, mp_tool_object_add_battlement_wall_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "height", settings.height);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "material", settings.material);
    mp_set_integer(&w, "merlons", settings.merlons);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_number(&w, "thickness", settings.thickness);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_battlement_wall", mp_end(&w));
}

typedef struct {
    mp_number depth; /* Camera body depth along Z in meters (default 0.36). */
    const char *glass_material; /* Optional material for slot 2 (viewfinder optical glass). */
    const char *grip_material; /* Optional material for slot 1 (vulcanite/carbon-fiber chassis wrap). */
    mp_number height; /* Camera body height along Y in meters (default 0.80). */
    const char *metal_material; /* Optional material for slot 0 (satin titanium/chrome plates & dials). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Radial segments (12..40, default 24). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Camera body width along X in meters (default 1.42). */
} mp_tool_object_add_vintage_camera_settings;
/* Add a watertight 3-slot Leica-style Classic Rangefinder Camera Body resting on Y = 0 facing +Z (slot 0 = machined titanium/chrome top & base plates, dials & lens mount; slot 1 = textured vulcanite/carbon-fiber body grip; slot 2 = optical viewfinder glass windows). */
static inline mp_tool_reply mp_tool_object_add_vintage_camera(mp_scene *scene, mp_tool_object_add_vintage_camera_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_text(&w, "glassMaterial", settings.glass_material);
    mp_set_text(&w, "gripMaterial", settings.grip_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "metalMaterial", settings.metal_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_vintage_camera", mp_end(&w));
}

typedef struct {
    const char *barrel_material; /* Optional material for slot 0 (anodized black optical barrel). */
    const char *glass_material; /* Optional material for slot 2 (iridescent coated optical front element). */
    mp_number length; /* Lens barrel length along Y in meters (default 0.64). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Lens barrel radius in meters (default 0.28). */
    const char *ring_material; /* Optional material for slot 1 (chrome/brass bayonet & accent collar). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Radial segments (16..64, default 36). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_camera_lens_settings;
/* Add a watertight 3-slot Multi-Ring Prime Cinema Camera Lens Barrel resting vertically on Y = 0 (rotate X +90° to mount horizontally onto a camera facing +Z; slot 0 = anodized black barrel & focus rings; slot 1 = machined chrome/brass bayonet & accent collar; slot 2 = curved multi-coated front optical glass element). */
static inline mp_tool_reply mp_tool_object_add_camera_lens(mp_scene *scene, mp_tool_object_add_camera_lens_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "barrelMaterial", settings.barrel_material);
    mp_set_text(&w, "glassMaterial", settings.glass_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_text(&w, "ringMaterial", settings.ring_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_camera_lens", mp_end(&w));
}

typedef struct {
    const char *accent_material; /* Optional material for slot 2 (bridge, metallic strings & fine-tuner bar). */
    mp_number body_depth; /* Arched soundbox depth along Z in meters (default 0.095). */
    const char *ebony_material; /* Optional material for slot 1 (ebony fingerboard, chinrest, pegs & F-holes). */
    mp_number length; /* Total violin length along Y in meters (default 1.24). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Loft contour segments (16..48, default 36). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Lower bout width along X in meters (default 0.44). */
    const char *wood_material; /* Optional material for slot 0 (varnished flamed maple/spruce body & scroll). */
} mp_tool_object_add_violin_settings;
/* Add a watertight 3-slot Stradivarius-style Classical Concert Violin standing upright on Y = 0 facing +Z (slot 0 = flamed amber arched soundbox, neck & spiral scroll; slot 1 = African ebony fingerboard, chinrest, tailpiece, pegs & F-holes; slot 2 = carved bridge, 4 taut metallic strings & fine-tuner bar). */
static inline mp_tool_reply mp_tool_object_add_violin(mp_scene *scene, mp_tool_object_add_violin_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "accentMaterial", settings.accent_material);
    mp_set_number(&w, "bodyDepth", settings.body_depth);
    mp_set_text(&w, "ebonyMaterial", settings.ebony_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    mp_set_text(&w, "woodMaterial", settings.wood_material);
    return mp_tool(scene, "object_add_violin", mp_end(&w));
}

typedef struct {
    const char *hair_material; /* Optional material for slot 1 (white horsehair ribbon & silver hardware). */
    mp_number length; /* Bow length along Y in meters (default 1.48). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Camber loft segments (10..32, default 18). */
    mp_vector translation; /* World translation [x, y, z]. */
    const char *wood_material; /* Optional material for slot 0 (Pernambuco stick & frog). */
} mp_tool_object_add_violin_bow_settings;
/* Add a watertight 2-slot Pernambuco Concert Violin Bow resting along +Y (slot 0 = cambered wood stick, swan-head tip & frog; slot 1 = taut horsehair ribbon, silver thumb winding & pearl adjuster). */
static inline mp_tool_reply mp_tool_object_add_violin_bow(mp_scene *scene, mp_tool_object_add_violin_bow_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "hairMaterial", settings.hair_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "woodMaterial", settings.wood_material);
    return mp_tool(scene, "object_add_violin_bow", mp_end(&w));
}

typedef struct {
    mp_number beam; /* Maximum hull beam along X in meters (default 2.05). */
    const char *hull_material; /* Optional material for slot 0 (hull & cabin coachroof). */
    mp_number length; /* Hull overall length along Z in meters (default 7.4). */
    mp_number mast_height; /* Mast height above deck in meters (default 8.2). */
    const char *mast_material; /* Optional material for slot 1 (carbon mast, boom & standing rigging). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    const char *sail_material; /* Optional material for slot 2 (billowing 3D mainsail & jib). */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Hull longitudinal loft slices (12..40, default 24). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_sailing_yacht_settings;
/* Add a watertight 3-slot Luxury Sailing Yacht resting on waterline Y = 0 facing +Z (slot 0 = sculpted hull & cabin coachroof; slot 1 = carbon mast, boom, spreaders & rigging; slot 2 = billowing aerodynamic 3D mainsail & jib headsail). */
static inline mp_tool_reply mp_tool_object_add_sailing_yacht(mp_scene *scene, mp_tool_object_add_sailing_yacht_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "beam", settings.beam);
    mp_set_text(&w, "hullMaterial", settings.hull_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_number(&w, "mastHeight", settings.mast_height);
    mp_set_text(&w, "mastMaterial", settings.mast_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_text(&w, "sailMaterial", settings.sail_material);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_sailing_yacht", mp_end(&w));
}

typedef struct {
    mp_number deck_height; /* Deck top elevation above waterline Y = 0 in meters (default 0.72). */
    const char *iron_material; /* Optional material for slot 1 (cast-iron bollards & cap rings). */
    mp_number length; /* Pier length along Z in meters (default 8.0). */
    const char *name; /* Optional object name. */
    mp_integer pilings; /* Number of piling pairs along the pier (2..12, default 5). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Pier width along X in meters (default 2.6). */
    const char *wood_material; /* Optional material for slot 0 (timber deck planks & pilings). */
} mp_tool_object_add_harbor_pier_settings;
/* Add a watertight 2-slot Weathered Timber Harbor Pier / Jetty resting on pilings with deck at Y = deckHeight (slot 0 = planked timber deck, stringer beams & pilings; slot 1 = cast-iron mooring bollards & piling caps). */
static inline mp_tool_reply mp_tool_object_add_harbor_pier(mp_scene *scene, mp_tool_object_add_harbor_pier_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "deckHeight", settings.deck_height);
    mp_set_text(&w, "ironMaterial", settings.iron_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_integer(&w, "pilings", settings.pilings);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    mp_set_text(&w, "woodMaterial", settings.wood_material);
    return mp_tool(scene, "object_add_harbor_pier", mp_end(&w));
}

/* Inspect the entire active scene in milliseconds for rendering, lighting, material, camera, scale, and geometry health issues, returning actionable recommendations for AI agents and studio artists. */
static inline mp_tool_reply mp_tool_scene_health_audit(mp_scene *scene) {
    return mp_tool(scene, "scene_health_audit", NULL);
}

typedef struct {
    const char *mood; /* Cinema lighting mood preset (default 'dramaticNoir'). One of: dramaticNoir, goldenCinema, arcticAurora, productStudio, neonCyberpunk. */
    mp_flag replace_existing_lights; /* Remove existing scene lights before adding the calibrated 3-point rig (default false). */
} mp_tool_scene_auto_light_settings;
/* One-click bounds-calibrated 3-point cinema lighting director: measures visible scene bounds and atomically places mathematically scaled Key, Rim, and Fill Rect Area Lights + matching HDRI dome & AgX/Anamorphic Post-FX. */
static inline mp_tool_reply mp_tool_scene_auto_light(mp_scene *scene, mp_tool_scene_auto_light_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "mood", settings.mood);
    mp_set_flag(&w, "replaceExistingLights", settings.replace_existing_lights);
    return mp_tool(scene, "scene_auto_light", mp_end(&w));
}

typedef struct {
    mp_number depth; /* Base podium depth along Z in meters (default 4.6). */
    mp_number height; /* Total skyscraper height to spire tip in meters (default 18.0). */
    const char *masonry_material; /* Optional material for slot 0 (stone/granite facade). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *spire_material; /* Optional material for slot 2 (chrome/gold sunburst crown & needle spire). */
    mp_integer tiers; /* Number of stepped Art-Deco setback tiers (2..6, default 4). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Base podium width along X in meters (default 4.6). */
    const char *window_material; /* Optional material for slot 1 (glowing Art-Deco window ribbons). */
} mp_tool_object_add_art_deco_skyscraper_settings;
/* Add a watertight 3-slot Stepped Art-Deco Skyscraper resting on Y = 0 (slot 0 = stepped limestone/granite tiers & corner piers; slot 1 = glowing vertical Art-Deco window strips; slot 2 = brushed chrome/gold sunburst crown & soaring needle spire). */
static inline mp_tool_reply mp_tool_object_add_art_deco_skyscraper(mp_scene *scene, mp_tool_object_add_art_deco_skyscraper_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "masonryMaterial", settings.masonry_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "spireMaterial", settings.spire_material);
    mp_set_integer(&w, "tiers", settings.tiers);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    mp_set_text(&w, "windowMaterial", settings.window_material);
    return mp_tool(scene, "object_add_art_deco_skyscraper", mp_end(&w));
}

typedef struct {
    const char *glow_material; /* Optional material for slot 2 (illuminated portholes & plasma engine core). */
    mp_number height; /* Total rocket height to nose spire tip in meters (default 6.2). */
    const char *hull_material; /* Optional material for slot 0 (chrome/titanium fuselage & swept fins). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Maximum fuselage radius in meters (default 0.92). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Radial segments (16..48, default 36). */
    mp_vector translation; /* World translation [x, y, z]. */
    const char *trim_material; /* Optional material for slot 1 (crimson/brass bands, nose needle & landing pods). */
} mp_tool_object_add_retro_rocket_settings;
/* Add a watertight 3-slot 1930s Art-Deco Chrome Streamliner Rocket Ship standing upright on 3 swept tail fins resting on Y = 0 (slot 0 = sculpted ogive fuselage & 3 swept delta fins; slot 1 = brass/crimson racing bands, nose spire, porthole bezel & nozzle bell; slot 2 = glowing porthole glass & plasma thruster core). */
static inline mp_tool_reply mp_tool_object_add_retro_rocket(mp_scene *scene, mp_tool_object_add_retro_rocket_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "glowMaterial", settings.glow_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "hullMaterial", settings.hull_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "trimMaterial", settings.trim_material);
    return mp_tool(scene, "object_add_retro_rocket", mp_end(&w));
}

typedef struct {
    const char *brass_material; /* Optional material for slot 1 (brass domes, boiler bands & driving wheels). */
    mp_number height; /* Height to chimney lip in meters (default 3.75). */
    const char *iron_material; /* Optional material for slot 0 (midnight iron boiler & cab). */
    const char *lamp_material; /* Optional material for slot 2 (blazing headlamp & firebox windows). */
    mp_number length; /* Locomotive length along Z in meters (default 9.2). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Boiler radial segments (16..40, default 28). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Locomotive width along X in meters (default 2.45). */
} mp_tool_object_add_steam_locomotive_settings;
/* Add a watertight 3-slot 19th-Century 4-6-0 Express Steam Locomotive resting on rail top Y = 0 facing +Z (slot 0 = iron boiler, chimney stack, cab & cowcatcher; slot 1 = brass bands, steam domes, coupling rods & 10 wheels; slot 2 = glowing golden headlamp & firebox cab windows). */
static inline mp_tool_reply mp_tool_object_add_steam_locomotive(mp_scene *scene, mp_tool_object_add_steam_locomotive_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "brassMaterial", settings.brass_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "ironMaterial", settings.iron_material);
    mp_set_text(&w, "lampMaterial", settings.lamp_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_steam_locomotive", mp_end(&w));
}

typedef struct {
    mp_integer arches; /* Number of semicircular stone arches (1..12, default 5). */
    mp_number height; /* Deck rail elevation above Y = 0 in meters (default 9.5). */
    const char *name; /* Optional object name. */
    const char *rail_material; /* Optional material for slot 1 (steel railway tracks & sleepers). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Arch ring segments per bay (8..28, default 18). */
    mp_number span; /* Total viaduct span along X in meters (default 30.0). */
    const char *stone_material; /* Optional material for slot 0 (ashlar stone masonry piers & arches). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Viaduct width along Z in meters (default 3.8). */
} mp_tool_object_add_stone_viaduct_settings;
/* Add a watertight 2-slot Multi-Arch Alpine Stone Railway Viaduct resting on Y = 0 aligned along X (slot 0 = battered masonry piers, semicircular arches & parapet; slot 1 = twin steel railway rails & timber sleepers atop Y = height). */
static inline mp_tool_reply mp_tool_object_add_stone_viaduct(mp_scene *scene, mp_tool_object_add_stone_viaduct_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_integer(&w, "arches", settings.arches);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "railMaterial", settings.rail_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_number(&w, "span", settings.span);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_stone_viaduct", mp_end(&w));
}

typedef struct {
    mp_number base_width; /* Base square width in meters (default 14.0). */
    const char *gold_material; /* Optional material for slot 1 (24k gold pyramidion capstone & portal lintel). */
    mp_number height; /* Total pyramid height to apex in meters (default 10.5). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer steps; /* Number of terraced limestone courses (3..16, default 7). */
    const char *stone_material; /* Optional material for slot 0 (terraced limestone masonry). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_pyramid_settings;
/* Add a watertight 2-slot Monumental Stepped Pyramid resting on Y = 0 (slot 0 = terraced limestone masonry courses & front ceremonial stairway; slot 1 = gleaming 24k gold pyramidion capstone & gilded sanctuary lintel). */
static inline mp_tool_reply mp_tool_object_add_pyramid(mp_scene *scene, mp_tool_object_add_pyramid_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "baseWidth", settings.base_width);
    mp_set_text(&w, "goldMaterial", settings.gold_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "steps", settings.steps);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_pyramid", mp_end(&w));
}

typedef struct {
    mp_number base_width; /* Pedestal base width in meters (default 1.15). */
    const char *gold_material; /* Optional material for slot 1 (24k gold pyramidion apex & trim). */
    mp_number height; /* Total obelisk height to gold apex in meters (default 7.8). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *stone_material; /* Optional material for slot 0 (granite pedestal & shaft). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_obelisk_settings;
/* Add a watertight 2-slot Classical Egyptian / Roman Monolithic Tapered Obelisk resting on Y = 0 (slot 0 = stepped granite pedestal & tapered monolithic shaft; slot 1 = 24k gold pyramidion apex cap & gilded relief collar). */
static inline mp_tool_reply mp_tool_object_add_obelisk(mp_scene *scene, mp_tool_object_add_obelisk_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "baseWidth", settings.base_width);
    mp_set_text(&w, "goldMaterial", settings.gold_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_obelisk", mp_end(&w));
}

typedef struct {
    const char *basket_material; /* Optional material for slot 1 (wicker basket, cables & equatorial trim). */
    mp_number envelope_radius; /* Maximum balloon envelope radius in meters (default 2.4). */
    const char *flame_material; /* Optional material for slot 2 (blazing propane burner jet). */
    mp_number height; /* Total height from gondola base to crown in meters (default 7.4). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Azimuthal segments (24..64, default 48). */
    const char *silk_material; /* Optional material for slot 0 (scalloped SSS silk envelope). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_hot_air_balloon_settings;
/* Add a watertight 3-slot Montgolfier / Cappadocia Grand Hot-Air Balloon resting on gondola base Y = 0 (slot 0 = 16-gore scalloped silk envelope engineered for backlit SSS; slot 1 = woven wicker basket, cables, burner ring & equatorial trim band; slot 2 = blazing propane burner flame). */
static inline mp_tool_reply mp_tool_object_add_hot_air_balloon(mp_scene *scene, mp_tool_object_add_hot_air_balloon_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "basketMaterial", settings.basket_material);
    mp_set_number(&w, "envelopeRadius", settings.envelope_radius);
    mp_set_text(&w, "flameMaterial", settings.flame_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_text(&w, "silkMaterial", settings.silk_material);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_hot_air_balloon", mp_end(&w));
}

typedef struct {
    mp_integer arms; /* Number of curved brass candle arms (4..16, default 8). */
    const char *brass_material; /* Optional material for slot 0 (gilt-brass column & arms). */
    const char *crystal_material; /* Optional material for slot 1 (spectral-dispersion crystal drops). */
    const char *flame_material; /* Optional material for slot 2 (warm glowing candle flames). */
    mp_number height; /* Total drop height in meters (default 1.65). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Outer candle-arm radius in meters (default 1.15). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Radial segments (12..32, default 20). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_chandelier_settings;
/* Add a watertight 3-slot Versailles Grand Ballroom Crystal & Brass Chandelier with finial at Y = 0 and ceiling canopy at Y = height (slot 0 = gilt-brass baluster column & curved candle arms; slot 1 = faceted crystal prism drops & finial; slot 2 = warm taper candle flames). */
static inline mp_tool_reply mp_tool_object_add_chandelier(mp_scene *scene, mp_tool_object_add_chandelier_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_integer(&w, "arms", settings.arms);
    mp_set_text(&w, "brassMaterial", settings.brass_material);
    mp_set_text(&w, "crystalMaterial", settings.crystal_material);
    mp_set_text(&w, "flameMaterial", settings.flame_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_chandelier", mp_end(&w));
}

typedef struct {
    const char *book_material; /* Optional material for slot 1 (leather-bound book volumes). */
    const char *brass_material; /* Optional material for slot 2 (rolling brass ladder, rail & bookends). */
    mp_number depth; /* Cabinet depth along Z in meters (default 0.54). */
    mp_number height; /* Total height to cornice top in meters (default 3.2). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer tiers; /* Number of book shelf tiers (3..8, default 5). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Bookshelf width along X in meters (default 2.6). */
    const char *wood_material; /* Optional material for slot 0 (carved walnut cabinet frame). */
} mp_tool_object_add_bookshelf_settings;
/* Add a watertight 3-slot Versailles / Victorian Grand Library Bookshelf resting on Y = 0, facing +Z (slot 0 = carved walnut cabinet frame, fluted pilasters, plinth, shelves & overhanging crown cornice; slot 1 = varied leather-bound book volumes; slot 2 = gilded brass rolling library ladder, rail & bookends). */
static inline mp_tool_reply mp_tool_object_add_bookshelf(mp_scene *scene, mp_tool_object_add_bookshelf_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "bookMaterial", settings.book_material);
    mp_set_text(&w, "brassMaterial", settings.brass_material);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "tiers", settings.tiers);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    mp_set_text(&w, "woodMaterial", settings.wood_material);
    return mp_tool(scene, "object_add_bookshelf", mp_end(&w));
}

typedef struct {
    mp_number depth; /* Hearth & surround depth along Z in meters (default 0.72). */
    const char *fire_material; /* Optional material for slot 2 (blazing emissive embers & fire tongues). */
    mp_number height; /* Total height including overmantel in meters (default 2.6). */
    const char *iron_material; /* Optional material for slot 1 (cast-iron firebox, grate, andirons & logs). */
    const char *marble_material; /* Optional material for slot 0 (sculpted marble surround & overmantel). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Mantel surround width along X in meters (default 2.4). */
} mp_tool_object_add_fireplace_settings;
/* Add a watertight 3-slot Carved Carrara Marble Palace Fireplace & Blazing Hearth resting on Y = 0, facing +Z (slot 0 = marble hearth slab, fluted Ionic jambs, keystone lintel, mantelshelf & overmantel frame; slot 1 = cast-iron fireback, forged grate, finial andirons & firewood logs; slot 2 = glowing ember bed & sculpted fire tongues). */
static inline mp_tool_reply mp_tool_object_add_fireplace(mp_scene *scene, mp_tool_object_add_fireplace_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_text(&w, "fireMaterial", settings.fire_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "ironMaterial", settings.iron_material);
    mp_set_text(&w, "marbleMaterial", settings.marble_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_fireplace", mp_end(&w));
}

typedef struct {
    const char *hull_material; /* Optional material for slot 0 (pressure hull, nacelle, skids & articulated claw arms). */
    mp_number length; /* Total nose-to-propeller hull length in meters (default 4.2). */
    const char *light_material; /* Optional material for slot 2 (bow halogen searchlights & interior cabin glow). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Pressure-hull sphere radius in meters (default 1.15). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer segments; /* Radial segments (16..48, default 28). */
    mp_vector translation; /* World translation [x, y, z]. */
    const char *viewport_material; /* Optional material for slot 1 (hemispherical acrylic viewport dome & porthole glass). */
} mp_tool_object_add_submersible_settings;
/* Add a watertight 3-slot Deep-Sea Research Submersible (Alvin / Nautilus style) resting on landing skids at Y = 0, facing +Z (slot 0 = riveted pressure-hull sphere, aft hydro nacelle, propeller, conning tower, diving planes, skids & articulated robotic claw arms; slot 1 = hemispherical acrylic viewport dome & flank portholes; slot 2 = dual bow halogen floodlights & warm cabin console glow). */
static inline mp_tool_reply mp_tool_object_add_submersible(mp_scene *scene, mp_tool_object_add_submersible_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "hullMaterial", settings.hull_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "lightMaterial", settings.light_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "segments", settings.segments);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "viewportMaterial", settings.viewport_material);
    return mp_tool(scene, "object_add_submersible", mp_end(&w));
}

typedef struct {
    const char *coral_material; /* Optional material for slot 0 (calcareous reef rock & staghorn branches). */
    mp_number height; /* Reef cluster crown height in meters (default 1.8). */
    const char *name; /* Optional object name. */
    const char *polyp_material; /* Optional material for slot 1 (bioluminescent sea-anemone polyps & tubes). */
    mp_number radius; /* Reef cluster footprint radius in meters (default 1.6). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_integer seed; /* Deterministic procedural branching seed (default 421). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_coral_reef_settings;
/* Add a watertight 2-slot Sculptural Staghorn Coral Reef & Bioluminescent Anemone Cluster resting on Y = 0 (slot 0 = porous reef mound & organically bifurcating staghorn coral branches; slot 1 = glowing bioluminescent sea-anemone & tube-coral polyps). */
static inline mp_tool_reply mp_tool_object_add_coral_reef(mp_scene *scene, mp_tool_object_add_coral_reef_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "coralMaterial", settings.coral_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "polypMaterial", settings.polyp_material);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_coral_reef", mp_end(&w));
}

typedef struct {
    mp_number blade_length; /* Blade length in meters (0.45..2.5, default 0.78). */
    const char *blade_material; /* Optional material for slot 0 (forged Damascus steel blade). */
    const char *fittings_material; /* Optional material for slot 1 (gilt-bronze tsuba, habaki & hilt fittings). */
    const char *lacquer_material; /* Optional material for slot 2 (lacquered katana-kake stand & saya scabbard). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_flag stand_included; /* Include the two-tier lacquered katana-kake display stand & resting saya scabbard (default true). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_katana_settings;
/* Add a watertight 3-slot Master-Forged Japanese Katana resting on a two-tier lacquered Kake display stand at Y = 0 (slot 0 = curved shinogi-zukuri blade with razor kissaki tip engineered for V5.3 `damascusSteel`; slot 1 = gilt-bronze tsuba handguard, habaki collar & wrapped hilt fittings; slot 2 = glossy black-lacquered katana-kake stand & resting curved saya scabbard). */
static inline mp_tool_reply mp_tool_object_add_katana(mp_scene *scene, mp_tool_object_add_katana_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "bladeLength", settings.blade_length);
    mp_set_text(&w, "bladeMaterial", settings.blade_material);
    mp_set_text(&w, "fittingsMaterial", settings.fittings_material);
    mp_set_text(&w, "lacquerMaterial", settings.lacquer_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_flag(&w, "standIncluded", settings.stand_included);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_katana", mp_end(&w));
}

typedef struct {
    const char *brass_material; /* Optional material for slot 1 (graduated brass meridian arc & polar hardware). */
    const char *globe_material; /* Optional material for slot 2 (23.5° tilted terrestrial globe sphere). */
    mp_number height; /* Total stand + globe height in meters (default 1.15). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Globe sphere radius in meters (0.16..2.0, default 0.34). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    const char *wood_material; /* Optional material for slot 0 (turned walnut pedestal & zodiac horizon ring). */
} mp_tool_object_add_antique_globe_settings;
/* Add a watertight 3-slot Renaissance Brass Armillary & Library Terrestrial Globe resting on Y = 0 (slot 0 = turned walnut tripod pedestal, baluster column & horizontal zodiac horizon ring; slot 1 = graduated brass meridian arc, polar axis rod & compass medallion; slot 2 = 23.5° tilted terrestrial globe sphere). */
static inline mp_tool_reply mp_tool_object_add_antique_globe(mp_scene *scene, mp_tool_object_add_antique_globe_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "brassMaterial", settings.brass_material);
    mp_set_text(&w, "globeMaterial", settings.globe_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "woodMaterial", settings.wood_material);
    return mp_tool(scene, "object_add_antique_globe", mp_end(&w));
}

typedef struct {
    const char *output_path; /* Required. Destination .mp4 file path. */
    mp_number elevation_degrees; /* Camera elevation angle above scene horizon in degrees (default 18.0). */
    mp_integer fps; /* Frames per second (12..60, default 24). */
    mp_integer frames; /* Number of orbit frames around 360° (8..120, default 24). */
    mp_integer height; /* Video height in pixels (120..1080, default 360). */
    mp_integer spp; /* Path tracer samples per pixel per frame (2..64, default 12). */
    mp_integer width; /* Video width in pixels (160..1920, default 640). */
} mp_tool_render_turntable_mp4_settings;
/* One-click hardware ray-traced 360° turntable MP4 export (zero keyframe setup required): automatically measures scene bounds, orbits a camera 360° around the hero, ray-traces every frame on Apple Silicon Metal with cached BLASes, and encodes an atomic H.264/HEVC MP4. */
static inline mp_tool_reply mp_tool_render_turntable_mp4(mp_scene *scene, mp_tool_render_turntable_mp4_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_number(&w, "elevationDegrees", settings.elevation_degrees);
    mp_set_integer(&w, "fps", settings.fps);
    mp_set_integer(&w, "frames", settings.frames);
    mp_set_integer(&w, "height", settings.height);
    mp_set_integer(&w, "spp", settings.spp);
    mp_set_integer(&w, "width", settings.width);
    return mp_tool(scene, "render_turntable_mp4", mp_end(&w));
}

typedef struct {
    const char *palette; /* Target cinema palette harmony (default 'warmMuseum'). One of: warmMuseum, cyberpunkNeon, nordicMinimal, royalBaroque, noirMonochrome. */
    mp_number strength; /* Blend strength toward target palette [0..1] (default 0.45). */
} mp_tool_scene_palette_harmonize_settings;
/* One-click intelligent scene material palette & cinema color-grade harmonizer: atomically harmonizes scene material albedos, roughness coherence, and matching Cinema Color Look LUT in a single undoable transaction. */
static inline mp_tool_reply mp_tool_scene_palette_harmonize(mp_scene *scene, mp_tool_scene_palette_harmonize_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "palette", settings.palette);
    mp_set_number(&w, "strength", settings.strength);
    return mp_tool(scene, "scene_palette_harmonize", mp_end(&w));
}

typedef struct {
    mp_number body_length; /* Spacecraft bus height along Y in meters (0.8..8, default 1.9). */
    const char *foil_material; /* Optional material for slot 0 (gold Kapton MLI bus & parabolic dish). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *sensor_material; /* Optional material for slot 2 (star-tracker lens, RF emitter & ion glow). */
    const char *solar_material; /* Optional material for slot 1 (photovoltaic solar array wings). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number wing_span; /* Total tip-to-tip solar array wingspan along X in meters (2.4..24, default 7.4). */
} mp_tool_object_add_satellite_settings;
/* Add a watertight 3-slot Deep-Space Telecommunications & Science Satellite with thruster base at Y = 0 (slot 0 = octagonal gold-Kapton MLI bus, parabolic high-gain dish & solar yokes; slot 1 = twin giant articulated photovoltaic solar array wings engineered for V5.4 `circuitTrace`; slot 2 = star-tracker optical lens, RF feed & telemetry beacon). */
static inline mp_tool_reply mp_tool_object_add_satellite(mp_scene *scene, mp_tool_object_add_satellite_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "bodyLength", settings.body_length);
    mp_set_text(&w, "foilMaterial", settings.foil_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "sensorMaterial", settings.sensor_material);
    mp_set_text(&w, "solarMaterial", settings.solar_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "wingSpan", settings.wing_span);
    return mp_tool(scene, "object_add_satellite", mp_end(&w));
}

typedef struct {
    const char *chassis_material; /* Optional material for slot 0 (titanium chassis, seats, gold foil & high-gain dish). */
    mp_number length; /* Rover chassis length along Z in meters (1.6..8, default 3.1). */
    const char *light_material; /* Optional material for slot 2 (forward LED floodlights & telemetry lenses). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    const char *wheel_material; /* Optional material for slot 1 (4 wide lunar mesh wheels). */
    mp_number width; /* Rover track width along X in meters (1.1..5, default 2.05). */
} mp_tool_object_add_lunar_rover_settings;
/* Add a watertight 3-slot Apollo / Artemis Lunar Exploration Rover resting on 4 wide lunar wire-mesh wheels at Y = 0, facing +Z (slot 0 = tubular titanium chassis, twin crew seats, gold-foil battery bay, steering console & deployed umbrella high-gain dish; slot 1 = 4 wide lunar mesh wheels; slot 2 = twin LED floodlights, stereo nav-cam lenses & glowing telemetry console). */
static inline mp_tool_reply mp_tool_object_add_lunar_rover(mp_scene *scene, mp_tool_object_add_lunar_rover_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "chassisMaterial", settings.chassis_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "lightMaterial", settings.light_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "wheelMaterial", settings.wheel_material);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_lunar_rover", mp_end(&w));
}

typedef struct {
    const char *bronze_material; /* Optional material for slot 1 (gilded clock bezels, hour markers, hands & finials). */
    const char *dial_material; /* Optional material for slot 2 (luminous backlit frosted-opal clock dials). */
    mp_number height; /* Total tower height to spire finial in meters (6..60, default 22.0). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *stone_material; /* Optional material for slot 0 (stone masonry shaft & spire). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Tower shaft width along X and Z in meters (1.6..16, default 4.2). */
} mp_tool_object_add_clock_tower_settings;
/* Add a watertight 3-slot Big Ben / Gothic Grand Clock Tower resting on Y = 0 (slot 0 = buttressed masonry shaft, clock gallery, belfry & pyramidal spire engineered for `brick`/`scales`; slot 1 = 4 gilded-bronze circular clock bezels, 12 hour markers, 10:10 clock hands & spire finial; slot 2 = 4 luminous backlit opal clock dials). */
static inline mp_tool_reply mp_tool_object_add_clock_tower(mp_scene *scene, mp_tool_object_add_clock_tower_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "bronzeMaterial", settings.bronze_material);
    mp_set_text(&w, "dialMaterial", settings.dial_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_clock_tower", mp_end(&w));
}

typedef struct {
    const char *body_material; /* Optional material for slot 0 (painted steel apron, roof & wheels). */
    const char *glow_material; /* Optional material for slot 2 (warm Edison cabin windows & cyclops headlamps). */
    mp_number height; /* Clerestory roof height in meters (2.2..6, default 3.25). */
    mp_number length; /* Tram body length along Z in meters (3.5..18, default 7.6). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    const char *trim_material; /* Optional material for slot 1 (teak mullions, brass rails & trolley pole). */
    mp_number width; /* Tram width along X in meters (1.4..4.5, default 2.25). */
} mp_tool_object_add_streetcar_settings;
/* Add a watertight 3-slot 1920s Heritage Electric Streetcar / Tram resting on steel rail wheels at Y = 0, facing +Z (slot 0 = painted lower body apron, clerestory roof, cowcatcher & bogie rail wheels; slot 1 = teak window mullions, brass grab rails & trolley pantograph pole; slot 2 = warm vintage Edison cabin windows & blazing cyclops headlamps). */
static inline mp_tool_reply mp_tool_object_add_streetcar(mp_scene *scene, mp_tool_object_add_streetcar_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "bodyMaterial", settings.body_material);
    mp_set_text(&w, "glowMaterial", settings.glow_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "trimMaterial", settings.trim_material);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_streetcar", mp_end(&w));
}

typedef struct {
    const char *body_material; /* Optional material for slot 0 (painted fuselage & twin biplane wings). */
    mp_number length; /* Fuselage nose-to-tail length in meters (2..20, default 6.2). */
    const char *light_material; /* Optional material for slot 2 (wingtip navigation beacons & wing landing spotlight). */
    const char *metal_material; /* Optional material for slot 1 (brushed-aluminum radial cowling, propeller, struts & wheels). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number wing_span; /* Upper wingspan along X in meters (2.5..24, default 7.8). */
} mp_tool_object_add_biplane_settings;
/* Add a watertight 3-slot 1920s Barnstormer / Aerobatic Biplane resting on landing wheels at Y = 0, facing +Z (slot 0 = sculpted tapered fuselage, twin stacked wings, tail fin & stabilizer; slot 1 = brushed-aluminum radial engine cowling, 7 radial cylinders, 2-blade propeller, interplane struts & tires; slot 2 = wingtip navigation beacons & cockpit gauge glow). */
static inline mp_tool_reply mp_tool_object_add_biplane(mp_scene *scene, mp_tool_object_add_biplane_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "bodyMaterial", settings.body_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "lightMaterial", settings.light_material);
    mp_set_text(&w, "metalMaterial", settings.metal_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "wingSpan", settings.wing_span);
    return mp_tool(scene, "object_add_biplane", mp_end(&w));
}

typedef struct {
    const char *bronze_material; /* Optional material for slot 0 (patinated bronze lily-pad base, stem & finial). */
    const char *bulb_material; /* Optional material for slot 2 (warm glowing Edison tungsten bulb). */
    mp_number height; /* Total lamp height to crown finial in meters (0.28..4, default 0.68). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *shade_material; /* Optional material for slot 1 (leaded stained-glass dome shade). */
    mp_number shade_radius; /* Stained-glass dome shade outer radius in meters (0.10..2, default 0.26). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_tiffany_lamp_settings;
/* Add a watertight 3-slot Art-Nouveau Louis Comfort Tiffany Leaded Stained-Glass Table Lamp resting on Y = 0 (slot 0 = cast antique bronze lily-pad base, fluted stem, top crown finial & pull chains; slot 1 = scalloped domed stained-glass shade engineered for V5.2 `stainedGlass`; slot 2 = warm glowing Edison filament bulb core). */
static inline mp_tool_reply mp_tool_object_add_tiffany_lamp(mp_scene *scene, mp_tool_object_add_tiffany_lamp_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "bronzeMaterial", settings.bronze_material);
    mp_set_text(&w, "bulbMaterial", settings.bulb_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "shadeMaterial", settings.shade_material);
    mp_set_number(&w, "shadeRadius", settings.shade_radius);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_tiffany_lamp", mp_end(&w));
}

typedef struct {
    const char *frame_material; /* Optional material for slot 0 (gilded column, scroll crown, neck arch & pedestal). */
    mp_number height; /* Total harp height to crown scroll in meters (0.8..5, default 1.88). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *soundboard_material; /* Optional material for slot 1 (tapered spruce soundboard resonator). */
    const char *string_material; /* Optional material for slot 2 (24 taut shimmering gold concert strings). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Harp front-to-back span along Z in meters (0.45..3, default 0.98). */
} mp_tool_object_add_concert_harp_settings;
/* Add a watertight 3-slot Gilded Lyon & Healy Concert Grand Harp resting on lion-paw feet at Y = 0 (slot 0 = fluted classical pillar column, baroque scroll crown, S-curved harmonic neck arch, base pedestal & 7 pedals; slot 1 = tapered acoustic spruce soundboard body; slot 2 = 24 taut shimmering gold concert harp strings). */
static inline mp_tool_reply mp_tool_object_add_concert_harp(mp_scene *scene, mp_tool_object_add_concert_harp_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "frameMaterial", settings.frame_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "soundboardMaterial", settings.soundboard_material);
    mp_set_text(&w, "stringMaterial", settings.string_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_concert_harp", mp_end(&w));
}

typedef struct {
    const char *dome_material; /* Optional material for slot 1 (ribbed copper/bronze observatory dome). */
    mp_number height; /* Total observatory height to dome apex in meters (default 6.4). */
    const char *masonry_material; /* Optional material for slot 0 (neoclassical masonry drum & portico). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Rotunda drum radius in meters (1.2..14, default 3.2). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *telescope_material; /* Optional material for slot 2 (tilted brass equatorial refractor barrel). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_observatory_dome_settings;
/* Add a watertight 3-slot Grand Astronomical Observatory Rotunda & Split-Slit Telescope Dome resting on Y = 0, facing +Z (slot 0 = circular neoclassical masonry drum, pilasters, cornice & portico; slot 1 = ribbed copper/bronze hemispherical observatory dome & shutter track arch ribs; slot 2 = tilted brass equatorial refracting telescope emerging through the dome slit). */
static inline mp_tool_reply mp_tool_object_add_observatory_dome(mp_scene *scene, mp_tool_object_add_observatory_dome_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "domeMaterial", settings.dome_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "masonryMaterial", settings.masonry_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "telescopeMaterial", settings.telescope_material);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_observatory_dome", mp_end(&w));
}

typedef struct {
    mp_number distance_scale; /* Distance multiplier relative to scene diagonal (0.6..4.0, default 1.45). */
    mp_number focal_length_mm; /* Cinema lens focal length in millimeters (18..135, default 35.0). */
    const char *prefix; /* Optional camera name prefix (default 'Orbit'). */
} mp_tool_camera_create_orbit_ring_settings;
/* Atomically create a bounds-calibrated 5-angle studio camera rig (OrbitFront, OrbitThreeQuarter, OrbitProfile, OrbitRear, OrbitTop) aimed precisely at the visible scene center, activating the hero three-quarter camera. */
static inline mp_tool_reply mp_tool_camera_create_orbit_ring(mp_scene *scene, mp_tool_camera_create_orbit_ring_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "distanceScale", settings.distance_scale);
    mp_set_number(&w, "focalLengthMM", settings.focal_length_mm);
    mp_set_text(&w, "prefix", settings.prefix);
    return mp_tool(scene, "camera_create_orbit_ring", mp_end(&w));
}

typedef struct {
    const char *output_directory; /* Required. Destination directory path for the showcase bundle. */
    mp_texts allow_loss; /* Approved conversion losses. Review before passing all. */
    mp_integer bounces; /* Path tracer max ray bounces (2..12, default 6). */
    const char *bundle_name; /* Base filename stem (defaults to document name). */
    mp_integer height; /* Beauty PNG height in pixels (120..2048, default 600). */
    mp_integer spp; /* Path tracer samples per pixel (4..128, default 32). */
    mp_integer width; /* Beauty PNG width in pixels (160..2048, default 960). */
} mp_tool_scene_export_showcase_bundle_settings;
/* One-click client-ready showcase delivery bundle: atomically writes native .macpoly source, Apple Quick Look .usdz, Khronos .glb, Hardware Metal Path-Traced Beauty .png, and bundle-manifest.json with SHA-256 checksums into a target directory. */
static inline mp_tool_reply mp_tool_scene_export_showcase_bundle(mp_scene *scene, mp_tool_scene_export_showcase_bundle_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputDirectory", settings.output_directory);
    mp_set_texts(&w, "allowLoss", settings.allow_loss);
    mp_set_integer(&w, "bounces", settings.bounces);
    mp_set_text(&w, "bundleName", settings.bundle_name);
    mp_set_integer(&w, "height", settings.height);
    mp_set_integer(&w, "spp", settings.spp);
    mp_set_integer(&w, "width", settings.width);
    return mp_tool(scene, "scene_export_showcase_bundle", mp_end(&w));
}

typedef struct {
    const char *brass_material; /* Optional material for slot 1 (brass nose cone, rings, struts & propellers). */
    const char *envelope_material; /* Optional material for slot 0 (ribbed airship envelope, fins & gondola hull). */
    const char *glow_material; /* Optional material for slot 2 (glowing cabin portholes & searchlight). */
    mp_number length; /* Total envelope length in meters (4..32, default 10.5). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Maximum envelope radius in meters (0.8..8, default 2.05). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_airship_settings;
/* Add a watertight 3-slot Victorian Steampunk Dirigible Airship resting with gondola keel on Y = 0, nose facing +Z (slot 0 = fluted rigid envelope hull, 4 tail stabilizer fins & passenger gondola; slot 1 = brass nose cone, girth bands, cupola, diagonal suspension struts & twin rear engine nacelles with 4-blade brass propellers; slot 2 = glowing cabin portholes, bow searchlight & stern beacon). */
static inline mp_tool_reply mp_tool_object_add_airship(mp_scene *scene, mp_tool_object_add_airship_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "brassMaterial", settings.brass_material);
    mp_set_text(&w, "envelopeMaterial", settings.envelope_material);
    mp_set_text(&w, "glowMaterial", settings.glow_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_airship", mp_end(&w));
}

typedef struct {
    const char *gold_material; /* Optional material for slot 2 (gilded bow figurehead, stern gallery & captain's lantern). */
    mp_number height; /* Mainmast total height in meters (4.5..26, default 9.5). */
    const char *hull_material; /* Optional material for slot 0 (flared timber hull, masts & yardarms). */
    mp_number length; /* Hull length in meters (5..32, default 11.0). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    const char *sail_material; /* Optional material for slot 1 (billowing curved canvas sails). */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Hull beam width in meters (1.6..10, default 3.2). */
} mp_tool_object_add_galleon_settings;
/* Add a watertight 3-slot 3-Masted Renaissance Treasure Galleon resting on Y = 0, bow facing +Z (slot 0 = flared timber hull, tiered stern castle, bowsprit, 3 tapered masts, crow's nests & yardarms; slot 1 = 6 billowing curved square-rigged canvas sails & spritsail; slot 2 = gilded bow figurehead, stern gallery trim, captain's lantern & masthead pennants). */
static inline mp_tool_reply mp_tool_object_add_galleon(mp_scene *scene, mp_tool_object_add_galleon_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "goldMaterial", settings.gold_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "hullMaterial", settings.hull_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_text(&w, "sailMaterial", settings.sail_material);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_galleon", mp_end(&w));
}

typedef struct {
    const char *case_material; /* Optional material for slot 0 (carved Gothic organ casework & bench). */
    mp_number depth; /* Organ case depth in meters (0.9..6, default 2.0). */
    mp_number height; /* Total organ tower height in meters (3.2..22, default 7.2). */
    const char *keys_material; /* Optional material for slot 2 (3-manual keyboards, stop knobs & gilded finials). */
    const char *name; /* Optional object name. */
    const char *pipe_material; /* Optional material for slot 1 (35 graduated metal organ pipes). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Total organ case width in meters (2.4..16, default 5.4). */
} mp_tool_object_add_pipe_organ_settings;
/* Add a watertight 3-slot Grand Cathedral Pipe Organ resting on Y = 0, facing +Z (slot 0 = carved Gothic oak casework, twin flanking pedal pipe towers with pinnacle spires, central crowned prospect bay & organist bench; slot 1 = 35 graduated gleaming cylindrical organ pipes with conical feet across 5 symmetrical cathedral bays; slot 2 = 3-manual tiered ivory/ebony keyboards, draw-knob stop jambs, gilded finials & music desk). */
static inline mp_tool_reply mp_tool_object_add_pipe_organ(mp_scene *scene, mp_tool_object_add_pipe_organ_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "caseMaterial", settings.case_material);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "keysMaterial", settings.keys_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "pipeMaterial", settings.pipe_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_pipe_organ", mp_end(&w));
}

typedef struct {
    mp_number depth; /* Stone masonry frame depth in meters (0.12..2.5, default 0.42). */
    const char *glass_material; /* Optional material for slot 2 (stained-glass pane disc). */
    const char *gold_trim_material; /* Optional material for slot 1 (gilded collar & outer rosette medallions). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Outer wheel radius in meters (0.6..12, default 2.6). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *stone_material; /* Optional material for slot 0 (molded Gothic stone tracery & spokes). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_rose_window_settings;
/* Add a watertight 3-slot Monumental Gothic Tracery Rose Window resting on Y = 0, facing +Z (slot 0 = deep molded ashlar stone wheel frame, concentric tracery rings & 12 radiating mullions; slot 1 = gilded inner filigree collar & 12 outer rosette medallions; slot 2 = watertight solid stained-glass disc that casts colored stained-glass caustic shadows in Path Tracer 2.0 when given a transmissive stainedGlass material). */
static inline mp_tool_reply mp_tool_object_add_rose_window(mp_scene *scene, mp_tool_object_add_rose_window_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_text(&w, "glassMaterial", settings.glass_material);
    mp_set_text(&w, "goldTrimMaterial", settings.gold_trim_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_rose_window", mp_end(&w));
}

typedef struct {
    mp_number ground_y; /* Height of the ground in meters (default 0). */
    mp_texts objects; /* Objects to set down. Without it, all mesh objects except flat ones. */
} mp_tool_scene_auto_place_on_ground_settings;
/* Set mesh objects on the ground, so that nothing floats or sinks in. One undo step. */
static inline mp_tool_reply mp_tool_scene_auto_place_on_ground(mp_scene *scene, mp_tool_scene_auto_place_on_ground_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "groundY", settings.ground_y);
    mp_set_texts(&w, "objects", settings.objects);
    return mp_tool(scene, "scene_auto_place_on_ground", mp_end(&w));
}

typedef struct {
    mp_integer bounces; /* Path tracer max ray bounces (2..10, default 6). */
    mp_integer height; /* Total contact sheet height in pixels (240..2048, default 600). */
    mp_flag include_base64_image; /* Whether to attach inline base64 PNG image (default true). */
    const char *output_path; /* Optional destination PNG file path. */
    mp_integer spp; /* Path tracer samples per pixel per quadrant (4..64, default 16). */
    mp_integer width; /* Total contact sheet width in pixels (320..2048, default 800). */
} mp_tool_render_pathtraced_contact_sheet_settings;
/* Render a 2×2 Hardware Metal Path-Traced 4-angle Studio Contact Sheet (Front, Three-Quarter, Profile, Elevated) composed into one crisp PNG, with optional file save and inline base64 preview. */
static inline mp_tool_reply mp_tool_render_pathtraced_contact_sheet(mp_scene *scene, mp_tool_render_pathtraced_contact_sheet_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_integer(&w, "bounces", settings.bounces);
    mp_set_integer(&w, "height", settings.height);
    mp_set_flag(&w, "includeBase64Image", settings.include_base64_image);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_integer(&w, "spp", settings.spp);
    mp_set_integer(&w, "width", settings.width);
    return mp_tool(scene, "render_pathtraced_contact_sheet", mp_end(&w));
}

typedef struct {
    mp_number height; /* Total height to cupola spire tip in meters (2.2..18, default 4.8). */
    const char *iron_material; /* Optional material for slot 1 (columns, scroll arches & finial). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Pavilion dais radius in meters (1.0..12, default 2.6). */
    const char *roof_material; /* Optional material for slot 2 (ribbed cupola dome roof). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *stone_material; /* Optional material for slot 0 (stepped marble dais & balustrades). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_gazebo_settings;
/* Add a watertight 3-slot Belle-Époque / Alhambra Octagonal Pavilion Gazebo resting on Y = 0 (slot 0 = two-tier stepped octagonal stone dais, column plinths & 6 carved parapet balustrades with open ±Z entrances; slot 1 = 8 slender pavilion columns, octagonal frieze, arched scroll ribs & spire finial; slot 2 = curved ribbed cupola dome roof). */
static inline mp_tool_reply mp_tool_object_add_gazebo(mp_scene *scene, mp_tool_object_add_gazebo_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "ironMaterial", settings.iron_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_text(&w, "roofMaterial", settings.roof_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_gazebo", mp_end(&w));
}

typedef struct {
    mp_number arch_height; /* Moon-arch rise height in meters (0.35..8, default 1.45). */
    const char *gold_material; /* Optional material for slot 2 (gilded Giboshi onion finials & crest). */
    const char *lacquer_material; /* Optional material for slot 1 (curved lacquered handrails & posts). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_number span; /* Total horizontal bridge span in meters (2.5..24, default 6.8). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Bridge deck width in meters (0.9..8, default 2.0). */
    const char *wood_material; /* Optional material for slot 0 (arched timber deck & abutments). */
} mp_tool_object_add_pagoda_bridge_settings;
/* Add a watertight 3-slot Imperial Japanese Moon-Arch Timber Footbridge (Taiko-bashi) resting on Y = 0, spanning along X (slot 0 = curved planked wooden arch deck, underside stringers & bank abutments; slot 1 = sweeping lacquered curved handrails & 14 carved balustrade posts; slot 2 = 14 gilded bronze Giboshi onion finials & center crest medallions). */
static inline mp_tool_reply mp_tool_object_add_pagoda_bridge(mp_scene *scene, mp_tool_object_add_pagoda_bridge_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "archHeight", settings.arch_height);
    mp_set_text(&w, "goldMaterial", settings.gold_material);
    mp_set_text(&w, "lacquerMaterial", settings.lacquer_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_number(&w, "span", settings.span);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    mp_set_text(&w, "woodMaterial", settings.wood_material);
    return mp_tool(scene, "object_add_pagoda_bridge", mp_end(&w));
}

typedef struct {
    mp_vector color; /* Linear RGB studio cyclorama color (default soft charcoal [0.10, 0.11, 0.13]). */
    mp_number depth; /* Optional backdrop floor depth in meters (auto-sized if omitted). */
    mp_number height; /* Optional backdrop wall height in meters (auto-sized if omitted). */
    const char *name; /* Optional object name (default 'StudioCyclorama'). */
    mp_number roughness; /* Backdrop surface roughness (0.05..0.98, default 0.72). */
    mp_number width; /* Optional backdrop width in meters (auto-sized from scene bounds if omitted). */
} mp_tool_scene_create_studio_backdrop_settings;
/* Atomically generate a seamless curved L-cove photography cyclorama studio backdrop resting on Y = 0 (sized automatically to existing scene bounds or explicit dimensions) with a clean studio material. */
static inline mp_tool_reply mp_tool_scene_create_studio_backdrop(mp_scene *scene, mp_tool_scene_create_studio_backdrop_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_vector(&w, "color", settings.color);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "roughness", settings.roughness);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "scene_create_studio_backdrop", mp_end(&w));
}

/* Intelligent Material & PBR Quality Audit: inspects every material in the document, reporting PBR parameters, procedural shader counts, transmissive/SSS/emissive counts, unused materials, and actionable studio warnings. */
static inline mp_tool_reply mp_tool_scene_audit_materials(mp_scene *scene) {
    return mp_tool(scene, "scene_audit_materials", NULL);
}

typedef struct {
    mp_number base_width; /* Base footprint width in meters (4..40, default 11.0). */
    const char *carving_material; /* Optional material for slot 1 (carved balustrade ramps, serpent heads & roof comb). */
    const char *fire_material; /* Optional material for slot 2 (blazing temple fire altar & corner braziers). */
    mp_number height; /* Total height to temple roof comb in meters (2.8..28, default 7.4). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *stone_material; /* Optional material for slot 0 (stepped limestone tiers, stairs & temple walls). */
    mp_integer tiers; /* Number of stepped pyramid terraces (4..10, default 7). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_mayan_pyramid_settings;
/* Add a watertight 3-slot Chichen Itza El Castillo Mesoamerican Stepped Temple Pyramid resting on Y = 0 (slot 0 = tapered limestone pyramid terraces, 4 cardinal monumental staircases & upper sanctuary temple walls; slot 1 = carved balustrade ramp parapets, 8 feathered-serpent Kukulkan head pedestals & stepped temple roof comb; slot 2 = blazing ceremonial fire inside the upper temple doorway & 4 corner terrace braziers). */
static inline mp_tool_reply mp_tool_object_add_mayan_pyramid(mp_scene *scene, mp_tool_object_add_mayan_pyramid_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "baseWidth", settings.base_width);
    mp_set_text(&w, "carvingMaterial", settings.carving_material);
    mp_set_text(&w, "fireMaterial", settings.fire_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_integer(&w, "tiers", settings.tiers);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_mayan_pyramid", mp_end(&w));
}

typedef struct {
    const char *brass_material; /* Optional material for slot 1 (fluted morning-glory brass horn & crank). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_number scale; /* Uniform scale multiplier (0.3..8.0, default 1.0). */
    mp_vector translation; /* World translation [x, y, z]. */
    const char *vinyl_material; /* Optional material for slot 2 (78-RPM shellac record platter). */
    const char *wood_material; /* Optional material for slot 0 (carved mahogany plinth box). */
} mp_tool_object_add_gramophone_settings;
/* Add a watertight 3-slot 1910s Victor Talking Machine Brass-Horn Phonograph / Gramophone resting on Y = 0, horn facing +Z (slot 0 = molded stepped mahogany plinth cabinet & pilasters; slot 1 = sweeping 12-petal fluted morning-glory double-walled curved brass acoustic horn, goose-neck tone arm, soundbox & winding crank; slot 2 = 78-RPM dark shellac vinyl record platter). */
static inline mp_tool_reply mp_tool_object_add_gramophone(mp_scene *scene, mp_tool_object_add_gramophone_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "brassMaterial", settings.brass_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_number(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "vinylMaterial", settings.vinyl_material);
    mp_set_text(&w, "woodMaterial", settings.wood_material);
    return mp_tool(scene, "object_add_gramophone", mp_end(&w));
}

typedef struct {
    const char *chrome_material; /* Optional material for slot 1 (chrome speaker grille & pilasters). */
    mp_number height; /* Total jukebox height in meters (0.8..4.0, default 1.56). */
    const char *name; /* Optional object name. */
    const char *neon_material; /* Optional material for slot 2 (glowing cathedral-arch neon tubes & display). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Cabinet width in meters (0.42..2.2, default 0.84). */
    const char *wood_material; /* Optional material for slot 0 (mahogany/walnut cabinet). */
} mp_tool_object_add_jukebox_settings;
/* Add a watertight 3-slot 1946 Wurlitzer 1015 Cathedral-Arch Bubbler Jukebox resting on Y = 0, facing +Z (slot 0 = walnut/mahogany cabinet & curved dome housing; slot 1 = Art-Deco chrome speaker grille ribs, waist trim & selector strip; slot 2 = glowing cathedral-arch neon bubbler pilasters & illuminated turntable showcase window). */
static inline mp_tool_reply mp_tool_object_add_jukebox(mp_scene *scene, mp_tool_object_add_jukebox_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "chromeMaterial", settings.chrome_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "neonMaterial", settings.neon_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    mp_set_text(&w, "woodMaterial", settings.wood_material);
    return mp_tool(scene, "object_add_jukebox", mp_end(&w));
}

typedef struct {
    const char *accent_material; /* Optional material for slot 2 (bakelite handles & gauge dial). */
    const char *brass_material; /* Optional material for slot 1 (brass levers, cup rail & crown finial). */
    const char *chrome_material; /* Optional material for slot 0 (mirror-chrome boiler & brew groups). */
    mp_number height; /* Machine height in meters (0.28..1.8, default 0.56). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Machine width in meters (0.32..2.0, default 0.64). */
} mp_tool_object_add_espresso_machine_settings;
/* Add a watertight 3-slot 1950s Italian Chrome Lever Café Espresso Machine resting on Y = 0, facing +Z (slot 0 = stainless drip tray, mirror-chrome boiler dome, twin E61 brew groups, portafilter baskets & steam wand; slot 1 = polished brass dome finial crown, twin spring levers, gauge bezel & cup-warmer rail; slot 2 = turned bakelite/walnut lever grips, portafilter handles & ivory pressure dial). */
static inline mp_tool_reply mp_tool_object_add_espresso_machine(mp_scene *scene, mp_tool_object_add_espresso_machine_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "accentMaterial", settings.accent_material);
    mp_set_text(&w, "brassMaterial", settings.brass_material);
    mp_set_text(&w, "chromeMaterial", settings.chrome_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_espresso_machine", mp_end(&w));
}

typedef struct {
    const char *body_material; /* Optional material for slot 0 (aerodynamic cowling & fairing). */
    const char *frame_material; /* Optional material for slot 1 (chassis spine, saddle & thrusters). */
    const char *glow_material; /* Optional material for slot 2 (repulsor rings, headlight & plasma exhaust). */
    mp_number length; /* Total bike length in meters (1.2..8.0, default 2.65). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Cowling width in meters (0.42..3.0, default 0.86). */
} mp_tool_object_add_hover_bike_settings;
/* Add a watertight 3-slot Akira / Blade-Runner Cyberpunk Anti-Gravity Hover-Bike resting with repulsor housings at Y = 0, nose facing +Z (slot 0 = swept twin-prong nose cowling, side intake pods & tail fairing; slot 1 = titanium chassis spine, saddle, handlebars & rear thruster nozzles; slot 2 = underside anti-grav repulsor rings, LED headlight blade, side light strips & plasma exhaust cores). */
static inline mp_tool_reply mp_tool_object_add_hover_bike(mp_scene *scene, mp_tool_object_add_hover_bike_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "bodyMaterial", settings.body_material);
    mp_set_text(&w, "frameMaterial", settings.frame_material);
    mp_set_text(&w, "glowMaterial", settings.glow_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_hover_bike", mp_end(&w));
}

typedef struct {
    mp_number depth; /* Stall depth in meters (1.2..5.0, default 2.0). */
    mp_number height; /* Awning height in meters (2.2..8.0, default 3.2). */
    const char *metal_material; /* Optional material for slot 1 (corrugated awning, vent & bar stools). */
    const char *name; /* Optional object name. */
    const char *neon_material; /* Optional material for slot 2 (glowing neon signage & hanging lanterns). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *structure_material; /* Optional material for slot 0 (composite stall body & counter). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Kiosk width in meters (2.0..10.0, default 3.8). */
} mp_tool_object_add_cyber_kiosk_settings;
/* Add a watertight 3-slot Neo-Tokyo Cyberpunk Street Ramen & Neon Kiosk Stall resting on Y = 0, facing +Z (slot 0 = composite stall enclosure & serving counter; slot 1 = cantilevered corrugated metal rain awning, exhaust chimney & 3 chrome bar stools; slot 2 = glowing overhead neon street signs, counter LED lip & 4 hanging street lanterns). */
static inline mp_tool_reply mp_tool_object_add_cyber_kiosk(mp_scene *scene, mp_tool_object_add_cyber_kiosk_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "metalMaterial", settings.metal_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "neonMaterial", settings.neon_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "structureMaterial", settings.structure_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_cyber_kiosk", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Source object name or UUID. */
    mp_vector center; /* World circle center [x, y, z] (default [0, 0, 0]). */
    mp_integer count; /* Number of copies around the full 360° circle (2..64, default 8). */
    mp_flag face_center; /* Rotate each copy around Y to face the center (default true). */
    const char *name_prefix; /* Optional name prefix for generated copies. */
    mp_number radius; /* Orbit circle radius in meters (0.1..100, default 4.0). */
} mp_tool_scene_duplicate_radial_settings;
/* Atomically create an N-instance circular radial array of an existing object around a world pivot (sharing mesh data for zero memory bloat), ideal for colonnade rings, stone circles, pylons & ornamental crowns. */
static inline mp_tool_reply mp_tool_scene_duplicate_radial(mp_scene *scene, mp_tool_scene_duplicate_radial_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_vector(&w, "center", settings.center);
    mp_set_integer(&w, "count", settings.count);
    mp_set_flag(&w, "faceCenter", settings.face_center);
    mp_set_text(&w, "namePrefix", settings.name_prefix);
    mp_set_number(&w, "radius", settings.radius);
    return mp_tool(scene, "scene_duplicate_radial", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Source object name or UUID. */
    const char *axis; /* Mirror plane axis: 'x', 'y', or 'z' (default 'x'). One of: x, y, z. */
    const char *name; /* Optional name for the mirrored copy. */
    mp_number pivot; /* World coordinate of the mirror plane along the chosen axis (default 0.0). */
} mp_tool_scene_mirror_object_settings;
/* Atomically duplicate an existing object mirrored symmetrically across the X, Y, or Z plane about an optional world pivot coordinate. */
static inline mp_tool_reply mp_tool_scene_mirror_object(mp_scene *scene, mp_tool_scene_mirror_object_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "axis", settings.axis);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "pivot", settings.pivot);
    return mp_tool(scene, "scene_mirror_object", mp_end(&w));
}

typedef struct {
    const char *frame_material; /* Optional material for slot 1 (titanium plinth, ribs, hatch & comms dish). */
    const char *glass_material; /* Optional material for slot 2 (glowing panoramic observation windows & beacons). */
    mp_number height; /* Total dome height in meters (1.4..12.0, default 3.6). */
    const char *hull_material; /* Optional material for slot 0 (thermal composite dome & airlock shell). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Dome base radius in meters (1.2..12.0, default 3.2). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_mars_habitat_settings;
/* Add a watertight 3-slot Pressurized Martian Colony Geodesic Habitat Base resting on Y = 0 (slot 0 = ceramic thermal pressure dome & airlock; slot 1 = titanium foundation plinth, meridian ribs, hatch & roof telemetry comms dish; slot 2 = glowing panoramic observation bay windows & strobe beacons). */
static inline mp_tool_reply mp_tool_object_add_mars_habitat(mp_scene *scene, mp_tool_object_add_mars_habitat_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "frameMaterial", settings.frame_material);
    mp_set_text(&w, "glassMaterial", settings.glass_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "hullMaterial", settings.hull_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_mars_habitat", mp_end(&w));
}

typedef struct {
    const char *armor_material; /* Optional material for slot 0 (armored command cockpit & limb plating). */
    const char *frame_material; /* Optional material for slot 1 (titanium hydraulics, joints & autocannon barrels). */
    mp_number height; /* Walker height in meters (1.6..12.0, default 3.8). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    const char *visor_material; /* Optional material for slot 2 (glowing panoramic optic visor & thruster vents). */
    mp_number width; /* Shoulder span width in meters (1.0..8.0, default 2.4). */
} mp_tool_object_add_mech_walker_settings;
/* Add a watertight 3-slot Articulated Sci-Fi Heavy Bipedal Exo-Mech Walker planted on Y = 0, facing +Z (slot 0 = sloped armored command torso, shoulder weapon pods & leg armor plating; slot 1 = gunmetal titanium reverse-joint hydraulics, waist turret & twin barrels; slot 2 = glowing panoramic optic visor & rear thruster vents). */
static inline mp_tool_reply mp_tool_object_add_mech_walker(mp_scene *scene, mp_tool_object_add_mech_walker_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "armorMaterial", settings.armor_material);
    mp_set_text(&w, "frameMaterial", settings.frame_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "visorMaterial", settings.visor_material);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_mech_walker", mp_end(&w));
}

typedef struct {
    mp_number grid_size; /* Grid step increment in meters (0.05..50.0, default 1.0). */
    mp_texts objects; /* Objects to snap (defaults to all visible mesh objects). */
    mp_flag snap_y; /* Whether to also snap vertical Y coordinate (default false, preserving ground contact). */
} mp_tool_scene_align_to_grid_settings;
/* Atomically snap one or multiple objects' world translations onto a clean modular architectural grid spacing (e.g. 0.5m, 1.0m, 2.0m). */
static inline mp_tool_reply mp_tool_scene_align_to_grid(mp_scene *scene, mp_tool_scene_align_to_grid_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "gridSize", settings.grid_size);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_flag(&w, "snapY", settings.snap_y);
    return mp_tool(scene, "scene_align_to_grid", mp_end(&w));
}

typedef struct {
    mp_number intensity_scale; /* Overall intensity multiplier (0.1..10.0, default 1.0). */
    const char *style; /* Lighting palette preset (default 'warmHero'). One of: sciFi, warmHero, noir, martian. */
    const char *target_object; /* Optional hero object name or UUID to frame (defaults to all visible meshes). */
} mp_tool_scene_create_rim_backdrop_lights_settings;
/* Atomically add a bounds-calibrated 3-point cinema Key + Rim + Fill area-light rig targeted precisely around a named hero object (or whole scene) with style presets ('sciFi', 'warmHero', 'noir', 'martian'). */
static inline mp_tool_reply mp_tool_scene_create_rim_backdrop_lights(mp_scene *scene, mp_tool_scene_create_rim_backdrop_lights_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "intensityScale", settings.intensity_scale);
    mp_set_text(&w, "style", settings.style);
    mp_set_text(&w, "targetObject", settings.target_object);
    return mp_tool(scene, "scene_create_rim_backdrop_lights", mp_end(&w));
}

typedef struct {
    mp_number beam; /* Midship beam width in meters (0.9..6.0, default 1.85). */
    const char *bronze_material; /* Optional material for slot 1 (gilded dragon head, gunwale trim, shield bosses & stripe). */
    mp_number length; /* Hull length in meters (3.5..20.0, default 7.8). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    const char *sail_material; /* Optional material for slot 2 (billowing square sail & round shields). */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *timber_material; /* Optional material for slot 0 (oak clinker hull, deck, oars & mast). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_viking_longship_settings;
/* Add a watertight 3-slot Norse Clinker-Built Dragon-Prow Viking Longship (Drakkar) resting at waterline Y = 0, facing +Z (slot 0 = tarred oak clinker hull, oars & mast; slot 1 = gilded bronze dragon crest, shield bosses & sail accent stripes; slot 2 = billowing striped square Viking sail & painted round shields). */
static inline mp_tool_reply mp_tool_object_add_viking_longship(mp_scene *scene, mp_tool_object_add_viking_longship_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "beam", settings.beam);
    mp_set_text(&w, "bronzeMaterial", settings.bronze_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_text(&w, "sailMaterial", settings.sail_material);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "timberMaterial", settings.timber_material);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_viking_longship", mp_end(&w));
}

typedef struct {
    mp_number depth; /* Hall depth in meters (4.5..24.0, default 9.2). */
    mp_number height; /* Roof ridge height in meters (4.0..18.0, default 7.4). */
    const char *name; /* Optional object name. */
    const char *roof_material; /* Optional material for slot 1 (steep shingled roofs & plinth). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Hall width in meters (3.2..16.0, default 6.2). */
    const char *window_material; /* Optional material for slot 2 (warm glowing hearth windows). */
    const char *wood_material; /* Optional material for slot 0 (carved Norse timber & dragon finials). */
} mp_tool_object_add_nordic_hall_settings;
/* Add a watertight 3-slot multi-tiered Norse Stave-Church / Viking Great Mead Hall resting on Y = 0, facing +Z (slot 0 = carved timber walls, stave columns & crossed dragon ridge finials; slot 1 = steep scalloped shingled roofs & stone foundation plinth; slot 2 = warm glowing hearth windows & portal doorway). */
static inline mp_tool_reply mp_tool_object_add_nordic_hall(mp_scene *scene, mp_tool_object_add_nordic_hall_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "roofMaterial", settings.roof_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    mp_set_text(&w, "windowMaterial", settings.window_material);
    mp_set_text(&w, "woodMaterial", settings.wood_material);
    return mp_tool(scene, "object_add_nordic_hall", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Source object name or UUID. */
    mp_vector center; /* Ring center [x, y, z] (default [0, 0, 0]). */
    mp_integer count; /* Number of scattered instances (1..128, default 12). */
    mp_number inner_radius; /* Inner exclusion radius in meters (default 3.0). */
    mp_number max_scale; /* Maximum uniform scale multiplier (default 1.35). */
    mp_number min_scale; /* Minimum uniform scale multiplier (default 0.75). */
    mp_number outer_radius; /* Outer scatter radius in meters (default 10.0). */
    mp_integer seed; /* Deterministic RNG seed (default 650). */
} mp_tool_scene_scatter_circle_settings;
/* Atomically scatter N deterministic mesh-sharing instances of an existing object organically within an annular ring [innerRadius..outerRadius] around a world center with random yaw & scale variation. */
static inline mp_tool_reply mp_tool_scene_scatter_circle(mp_scene *scene, mp_tool_scene_scatter_circle_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_vector(&w, "center", settings.center);
    mp_set_integer(&w, "count", settings.count);
    mp_set_number(&w, "innerRadius", settings.inner_radius);
    mp_set_number(&w, "maxScale", settings.max_scale);
    mp_set_number(&w, "minScale", settings.min_scale);
    mp_set_number(&w, "outerRadius", settings.outer_radius);
    mp_set_integer(&w, "seed", settings.seed);
    return mp_tool(scene, "scene_scatter_circle", mp_end(&w));
}

typedef struct {
    const char *clip_name; /* Animation clip name (default 'CinemaPushIn'). */
    mp_number end_distance_scale; /* Ending distance multiplier (default 1.9). */
    mp_integer fps; /* Frame rate (24/30/60, default 24). */
    mp_integer frame_count; /* Total clip frames (12..480, default 72). */
    mp_number start_distance_scale; /* Starting distance multiplier (default 3.6). */
    const char *target_object; /* Optional hero object name or UUID (defaults to visible scene bounds). */
} mp_tool_camera_create_dolly_zoom_clip_settings;
/* Atomically create a smooth cinematic Cinema Push-In / Crane-In animation clip targeting a named hero object (or scene bounds) with cubic Hermite motion easing. */
static inline mp_tool_reply mp_tool_camera_create_dolly_zoom_clip(mp_scene *scene, mp_tool_camera_create_dolly_zoom_clip_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "clipName", settings.clip_name);
    mp_set_number(&w, "endDistanceScale", settings.end_distance_scale);
    mp_set_integer(&w, "fps", settings.fps);
    mp_set_integer(&w, "frameCount", settings.frame_count);
    mp_set_number(&w, "startDistanceScale", settings.start_distance_scale);
    mp_set_text(&w, "targetObject", settings.target_object);
    return mp_tool(scene, "camera_create_dolly_zoom_clip", mp_end(&w));
}

typedef struct {
    const char *brass_material; /* Optional material for slot 1 (graduated brass armillary rings & spire). */
    const char *core_material; /* Optional material for slot 2 (radiant solar core & planetary orbs). */
    mp_number height; /* Total monument height in meters (1.4..10.0, default 3.4). */
    const char *name; /* Optional object name. */
    const char *pedestal_material; /* Optional material for slot 0 (stepped pedestal base & ringed planet). */
    mp_number radius; /* Outer meridian ring radius in meters (0.5..5.0, default 1.35). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_celestial_astrolabe_settings;
/* Add a watertight 3-slot Monumental Renaissance Brass Celestial Astrolabe & Planetary Orrery resting on Y = 0 (slot 0 = stepped marble/Kintsugi pedestal plinth & ringed planet; slot 1 = 4 nested graduated brass ecliptic/meridian armillary rings, orbital arms & apex finial; slot 2 = radiant glowing solar core & luminous planetary orbs). */
static inline mp_tool_reply mp_tool_object_add_celestial_astrolabe(mp_scene *scene, mp_tool_object_add_celestial_astrolabe_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "brassMaterial", settings.brass_material);
    mp_set_text(&w, "coreMaterial", settings.core_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "pedestalMaterial", settings.pedestal_material);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_celestial_astrolabe", mp_end(&w));
}

typedef struct {
    const char *canopy_material; /* Optional material for slot 0 (canopy roof, deck & carousel horses). */
    const char *glow_material; /* Optional material for slot 2 (24 carnival marquee bulbs & organ mirrors). */
    const char *gold_material; /* Optional material for slot 1 (gilded brass poles, cornice & spire). */
    mp_number height; /* Pavilion height in meters (2.4..12.0, default 4.8). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Pavilion radius in meters (1.5..9.0, default 3.2). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_victorian_carousel_settings;
/* Add a watertight 3-slot Ornate Belle-Époque / Parisian Grand Carousel Pavilion resting on Y = 0 (slot 0 = conical tent canopy, turntable deck & 8 prancing carousel steeds; slot 1 = gilded brass poles, cornice crown, central organ column & roof spire; slot 2 = 24 glowing carnival marquee bulbs & illuminated organ mirrors). */
static inline mp_tool_reply mp_tool_object_add_victorian_carousel(mp_scene *scene, mp_tool_object_add_victorian_carousel_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "canopyMaterial", settings.canopy_material);
    mp_set_text(&w, "glowMaterial", settings.glow_material);
    mp_set_text(&w, "goldMaterial", settings.gold_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_victorian_carousel", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Target mesh object name or UUID. */
    mp_texts slots; /* Required. Ordered list of materials to assign to slots 0..N-1. */
} mp_tool_scene_replace_object_materials_settings;
/* Atomically update one or more material slots on an existing mesh object without rebuilding geometry. */
static inline mp_tool_reply mp_tool_scene_replace_object_materials(mp_scene *scene, mp_tool_scene_replace_object_materials_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_texts(&w, "slots", settings.slots);
    return mp_tool(scene, "scene_replace_object_materials", mp_end(&w));
}

typedef struct {
    const char *target_object; /* Required. Hero object name or UUID to elevate onto the pedestal. */
    mp_number height; /* Pedestal height in meters (0.2..3.0, default 0.72). */
    mp_number margin_scale; /* Radial margin multiplier around hero footprint (1.1..3.0, default 1.35). */
    const char *material; /* Optional pedestal material name or UUID. */
    const char *name; /* Optional pedestal object name. */
} mp_tool_scene_create_showcase_pedestal_settings;
/* Atomically generate a bounds-calibrated tiered museum exhibition pedestal directly beneath a named hero object and lift the hero object cleanly onto the top of the pedestal. */
static inline mp_tool_reply mp_tool_scene_create_showcase_pedestal(mp_scene *scene, mp_tool_scene_create_showcase_pedestal_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "targetObject", settings.target_object);
    mp_set_number(&w, "height", settings.height);
    mp_set_number(&w, "marginScale", settings.margin_scale);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    return mp_tool(scene, "scene_create_showcase_pedestal", mp_end(&w));
}

typedef struct {
    mp_number depth; /* Villa depth in meters (3.5..16.0, default 6.2). */
    const char *dome_roof_material; /* Optional material for slot 1 (Aegean dome, barrel-tile roof & shutters). */
    mp_number height; /* Total dome height in meters (3.6..16.0, default 6.8). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *stucco_material; /* Optional material for slot 0 (whitewashed Cycladic plaster & arches). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Villa width in meters (4.0..20.0, default 8.4). */
    const char *window_material; /* Optional material for slot 2 (warm glowing evening interior windows). */
} mp_tool_object_add_mediterranean_villa_settings;
/* Add a watertight 3-slot Sun-Drenched Santorini / Amalfi Mediterranean Domed Villa resting on Y = 0, facing +Z (slot 0 = whitewashed Cycladic stucco walls, arches, colonnade & bell-gable; slot 1 = Aegean cobalt dome, sloped terracotta barrel-tile roof & shutters; slot 2 = warm glowing evening interior windows & doorway). */
static inline mp_tool_reply mp_tool_object_add_mediterranean_villa(mp_scene *scene, mp_tool_object_add_mediterranean_villa_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_text(&w, "domeRoofMaterial", settings.dome_roof_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "stuccoMaterial", settings.stucco_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    mp_set_text(&w, "windowMaterial", settings.window_material);
    return mp_tool(scene, "object_add_mediterranean_villa", mp_end(&w));
}

typedef struct {
    const char *cabin_material; /* Optional material for slot 0 (lacquered royal coach cabin & roof). */
    const char *gold_material; /* Optional material for slot 1 (24k gilded wheels, C-springs & roof crown). */
    mp_number height; /* Total crown height in meters (1.6..6.0, default 2.65). */
    const char *lantern_material; /* Optional material for slot 2 (glowing cabin windows & twin coach lanterns). */
    mp_number length; /* Coach chassis length in meters (2.4..10.0, default 4.4). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_baroque_carriage_settings;
/* Add a watertight 3-slot Royal Gilded Baroque / Versailles Horse-Drawn State Coach resting on Y = 0, facing +Z (slot 0 = royal crimson/navy lacquered coach cabin & roof; slot 1 = 24k gilded spoked wheels, C-springs, axles, hitch shafts & roof crown; slot 2 = glowing arched cabin windows & twin brass side coach lanterns). */
static inline mp_tool_reply mp_tool_object_add_baroque_carriage(mp_scene *scene, mp_tool_object_add_baroque_carriage_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "cabinMaterial", settings.cabin_material);
    mp_set_text(&w, "goldMaterial", settings.gold_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "lanternMaterial", settings.lantern_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_baroque_carriage", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Source object name or UUID. */
    mp_flag centered; /* Center the grid around the source object's position (default true). */
    mp_integer columns; /* Number of columns along X (1..16, default 3). */
    mp_integer rows; /* Number of rows along Z (1..16, default 3). */
    mp_number spacing_x; /* Column spacing along X in meters (default 3.0). */
    mp_number spacing_z; /* Row spacing along Z in meters (default 3.0). */
} mp_tool_scene_clone_object_grid_settings;
/* Atomically generate a rows × columns architectural grid of mesh-sharing instances of an existing object (zero mesh memory duplication), ideal for colonnades, amphitheaters, lamp avenues & tiled facades. */
static inline mp_tool_reply mp_tool_scene_clone_object_grid(mp_scene *scene, mp_tool_scene_clone_object_grid_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "centered", settings.centered);
    mp_set_integer(&w, "columns", settings.columns);
    mp_set_integer(&w, "rows", settings.rows);
    mp_set_number(&w, "spacingX", settings.spacing_x);
    mp_set_number(&w, "spacingZ", settings.spacing_z);
    return mp_tool(scene, "scene_clone_object_grid", mp_end(&w));
}

typedef struct {
    const char *look; /* Required. Curated studio mood preset. One of: mediterraneanSunset, cyberNoir, nordicForest, marsFrontier, palaceCandlelight, studioClean. */
} mp_tool_scene_apply_studio_look_settings;
/* Replaces the scene's sky, light and haze, and its tone mapping, film colors, glare and grain, with one ready mood ('mediterraneanSunset', 'cyberNoir', 'nordicForest', 'marsFrontier', 'palaceCandlelight', 'studioClean'). To finish the picture and keep the light, use composite_graph. */
static inline mp_tool_reply mp_tool_scene_apply_studio_look(mp_scene *scene, mp_tool_scene_apply_studio_look_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "look", settings.look);
    return mp_tool(scene, "scene_apply_studio_look", mp_end(&w));
}

typedef struct {
    const char *crystal_material; /* Optional material for slot 2 (glowing power crystal & dome oculus). */
    const char *gold_material; /* Optional material for slot 1 (gilded bronze dome ribs, capitals & trident). */
    mp_number height; /* Dome crown height in meters (3.6..18.0, default 7.2). */
    const char *marble_material; /* Optional material for slot 0 (marble stylobate, columns & entablature). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Tholos stylobate radius in meters (2.0..12.0, default 4.2). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_atlantis_temple_settings;
/* Add a watertight 3-slot Monumental Sunken Greco-Atlantean Classical Tholos Temple & Glowing Crystal Trident Altar resting on Y = 0 (slot 0 = stepped marble stylobate, 10 perimeter columns & circular entablature; slot 1 = gilded bronze dome ribs, Doric capitals & towering trident; slot 2 = radiant glowing crystal relic & dome oculus). */
static inline mp_tool_reply mp_tool_object_add_atlantis_temple(mp_scene *scene, mp_tool_object_add_atlantis_temple_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "crystalMaterial", settings.crystal_material);
    mp_set_text(&w, "goldMaterial", settings.gold_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "marbleMaterial", settings.marble_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_atlantis_temple", mp_end(&w));
}

typedef struct {
    const char *accent_material; /* Optional material for slot 1 (gilded horns, wing bones & plinth trim). */
    const char *body_material; /* Optional material for slot 0 (sculpted dragon body & wings). */
    const char *eye_material; /* Optional material for slot 2 (glowing dragon eyes & heart crystal). */
    mp_number height; /* Monument height in meters (1.8..12.0, default 3.8). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number wingspan; /* Outstretched wingspan in meters (2.0..14.0, default 4.6). */
} mp_tool_object_add_guardian_dragon_settings;
/* Add a watertight 3-slot Majestic Winged Sculpted Guardian Dragon Monument perched on a stepped octagonal plinth resting on Y = 0, facing +Z (slot 0 = fire-opal/jade/bronze sculpted dragon body, serpentine tail & outstretched spread wings; slot 1 = gilded horns, wing spars, dorsal spines & plinth trim; slot 2 = glowing dragon eyes & chest heart crystal). */
static inline mp_tool_reply mp_tool_object_add_guardian_dragon(mp_scene *scene, mp_tool_object_add_guardian_dragon_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "accentMaterial", settings.accent_material);
    mp_set_text(&w, "bodyMaterial", settings.body_material);
    mp_set_text(&w, "eyeMaterial", settings.eye_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "wingspan", settings.wingspan);
    return mp_tool(scene, "object_add_guardian_dragon", mp_end(&w));
}

/* Return the complete catalog of MacPoly's built-in zero-texture infinite-resolution 3D procedural Metal PBR surface shaders (code, rawName, displayName, and whether self-illuminated). */
static inline mp_tool_reply mp_tool_material_list_patterns(mp_scene *scene) {
    return mp_tool(scene, "material_list_patterns", NULL);
}

typedef struct {
    const char *output_directory; /* Required. Destination folder path. */
    mp_texts allow_loss; /* Approved conversion losses. Review before passing all. */
    const char *base_name; /* Optional output filename stem (defaults to scene name). */
} mp_tool_scene_export_glb_and_usdz_settings;
/* Atomically export the active scene simultaneously to BOTH Khronos glTF 2.0 (.glb) and Apple Quick Look / RealityKit (.usdz) inside a target directory with SHA-256 digests. */
static inline mp_tool_reply mp_tool_scene_export_glb_and_usdz(mp_scene *scene, mp_tool_scene_export_glb_and_usdz_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputDirectory", settings.output_directory);
    mp_set_texts(&w, "allowLoss", settings.allow_loss);
    mp_set_text(&w, "baseName", settings.base_name);
    return mp_tool(scene, "scene_export_glb_and_usdz", mp_end(&w));
}

typedef struct {
    const char *body_material; /* Optional material for slot 0 (teardrop tank, mudguard & quilted saddle). */
    const char *chrome_material; /* Optional material for slot 1 (chrome forks, engine, twin exhausts & spoked wheels). */
    mp_number height; /* Handlebar height in meters (0.75..3.0, default 1.15). */
    const char *lamp_material; /* Optional material for slot 2 (glowing vintage headlamp & tail lamp). */
    mp_number length; /* Motorcycle wheelbase length in meters (1.4..5.0, default 2.25). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_vintage_motorcycle_settings;
/* Add a watertight 3-slot 1950s Classic Café Racer Chrome Motorcycle resting on Y = 0, facing +Z (slot 0 = sculpted teardrop fuel tank, mudguard & quilted café saddle; slot 1 = mirror-chrome telescopic forks, finned V-twin engine, twin megaphone exhausts, handlebars & spoked wheels; slot 2 = glowing vintage round headlamp & tail lamp). */
static inline mp_tool_reply mp_tool_object_add_vintage_motorcycle(mp_scene *scene, mp_tool_object_add_vintage_motorcycle_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "bodyMaterial", settings.body_material);
    mp_set_text(&w, "chromeMaterial", settings.chrome_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "lampMaterial", settings.lamp_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_vintage_motorcycle", mp_end(&w));
}

typedef struct {
    mp_number depth; /* Chalet depth in meters (4.0..18.0, default 7.4). */
    mp_number height; /* Roof ridge height in meters (4.0..16.0, default 6.8). */
    const char *name; /* Optional object name. */
    const char *roof_stone_material; /* Optional material for slot 1 (alpine stone base, chimney & snow-capped roof). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *timber_material; /* Optional material for slot 0 (carved timber walls, balcony & rafters). */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Chalet width in meters (4.2..20.0, default 8.4). */
    const char *window_material; /* Optional material for slot 2 (warm glowing hearth windows). */
} mp_tool_object_add_swiss_chalet_settings;
/* Add a watertight 3-slot Cozy Carved-Timber Swiss Alpine Mountain Chalet resting on Y = 0, facing +Z (slot 0 = carved wide-plank timber upper story, wraparound balcony & ridge purlins; slot 1 = alpine stone masonry base, chimney & overhanging snow-mantled gable roof; slot 2 = warm glowing hearth mullioned windows). */
static inline mp_tool_reply mp_tool_object_add_swiss_chalet(mp_scene *scene, mp_tool_object_add_swiss_chalet_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "roofStoneMaterial", settings.roof_stone_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "timberMaterial", settings.timber_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    mp_set_text(&w, "windowMaterial", settings.window_material);
    return mp_tool(scene, "object_add_swiss_chalet", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Target object name or UUID. */
    mp_number target_height_meters; /* Required. Desired world-space vertical height in meters (0.01..500.0). */
    mp_flag keep_grounded; /* Snap object base back to its original Y minimum after scaling (default true). */
} mp_tool_scene_normalize_scale_settings;
/* Atomically rescale an existing object uniformly so its world-space height (Y extent) matches an exact real-world target height in meters while keeping its base grounded cleanly. */
static inline mp_tool_reply mp_tool_scene_normalize_scale(mp_scene *scene, mp_tool_scene_normalize_scale_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "targetHeightMeters", settings.target_height_meters);
    mp_set_flag(&w, "keepGrounded", settings.keep_grounded);
    return mp_tool(scene, "scene_normalize_scale", mp_end(&w));
}

typedef struct {
    const char *renames; /* Required. JSON. List of {object, newName} rename pairs. */
} mp_tool_scene_rename_objects_batch_settings;
/* Atomically rename multiple objects in a single undoable transaction (great for organizing large procedural scenes and kitbashes). */
static inline mp_tool_reply mp_tool_scene_rename_objects_batch(mp_scene *scene, mp_tool_scene_rename_objects_batch_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_json(&w, "renames", settings.renames);
    return mp_tool(scene, "scene_rename_objects_batch", mp_end(&w));
}

typedef struct {
    const char *gold_material; /* Optional material for slot 1 (gilded lotus finials & inlaid frieze trims). */
    mp_number height; /* Central onion dome apex height in meters (5.5..26.0, default 11.5). */
    const char *marble_material; /* Optional material for slot 0 (marble mausoleum, onion dome & minarets). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Terrace width in meters (6.0..32.0, default 14.0). */
    const char *window_material; /* Optional material for slot 2 (warm glowing recessed iwan archways). */
} mp_tool_object_add_taj_mahal_settings;
/* Add a watertight 3-slot Monumental Mughal White-Marble Taj Mahal Mausoleum Pavilion resting on Y = 0 (slot 0 = elevated marble terrace, 4 flanking minarets, 4 corner chhatri cupolas & central bulbous onion dome; slot 1 = 24k gilded lotus finials & inlaid frieze trims; slot 2 = warm glowing recessed iwan archways). */
static inline mp_tool_reply mp_tool_object_add_taj_mahal(mp_scene *scene, mp_tool_object_add_taj_mahal_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "goldMaterial", settings.gold_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "marbleMaterial", settings.marble_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    mp_set_text(&w, "windowMaterial", settings.window_material);
    return mp_tool(scene, "object_add_taj_mahal", mp_end(&w));
}

typedef struct {
    const char *deck_material; /* Optional material for slot 1 (piers, roadway deck & suspenders). */
    const char *lamp_material; /* Optional material for slot 2 (glowing roadway beacons & tower strobes). */
    const char *name; /* Optional object name. */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_number span; /* Total bridge span length along X in meters (10.0..60.0, default 24.0). */
    const char *steel_material; /* Optional material for slot 0 (Art-Deco steel towers & catenary main cables). */
    mp_number tower_height; /* Stepped portal tower height in meters (4.5..24.0, default 9.5). */
    mp_vector translation; /* World translation [x, y, z]. */
} mp_tool_object_add_suspension_bridge_settings;
/* Add a watertight 3-slot Iconic Art-Deco Twin-Tower Suspension Bridge span (Golden Gate style) along X, resting on Y = 0 (slot 0 = stepped Art-Deco steel portal towers, cross-braces & catenary main cables; slot 1 = piers, roadway deck & vertical suspender rods; slot 2 = glowing roadway deck beacons & tower aviation strobes). */
static inline mp_tool_reply mp_tool_object_add_suspension_bridge(mp_scene *scene, mp_tool_object_add_suspension_bridge_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "deckMaterial", settings.deck_material);
    mp_set_text(&w, "lampMaterial", settings.lamp_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_number(&w, "span", settings.span);
    mp_set_text(&w, "steelMaterial", settings.steel_material);
    mp_set_number(&w, "towerHeight", settings.tower_height);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_suspension_bridge", mp_end(&w));
}

typedef struct {
    mp_number height; /* Central roof peak height in meters (2.8..12.0, default 5.6). */
    const char *lantern_material; /* Optional material for slot 2 (suspended glowing silk lanterns). */
    const char *name; /* Optional object name. */
    const char *pillar_material; /* Optional material for slot 0 (vermilion columns & carved plinths). */
    const char *roof_material; /* Optional material for slot 1 (glazed upturned roofs & gilded brackets). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    mp_number width; /* Gate span width in meters (3.6..16.0, default 7.4). */
} mp_tool_object_add_imperial_gate_settings;
/* Add a watertight 3-slot Ornate Imperial Ceremonial Archway Gate (Paifang) resting on Y = 0, facing +Z (slot 0 = vermilion columns, carved drum plinths & beams; slot 1 = triple upturned glazed-tile curved roofs & gilded brackets; slot 2 = 3 suspended glowing silk palace lanterns). */
static inline mp_tool_reply mp_tool_object_add_imperial_gate(mp_scene *scene, mp_tool_object_add_imperial_gate_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "lanternMaterial", settings.lantern_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "pillarMaterial", settings.pillar_material);
    mp_set_text(&w, "roofMaterial", settings.roof_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_imperial_gate", mp_end(&w));
}

typedef struct {
    const char *gold_material; /* Optional material for slot 1 (24k sovereign gold circlet, arches & cross). */
    mp_number height; /* Total cushion-to-cross height in meters (0.28..4.0, default 0.78). */
    const char *jewel_material; /* Optional material for slot 2 (crown jewels & crowning orb). */
    const char *name; /* Optional object name. */
    mp_number radius; /* Circlet radius in meters (0.20..3.0, default 0.55). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World translation [x, y, z]. */
    const char *velvet_material; /* Optional material for slot 0 (tufted velvet cushion & cap). */
} mp_tool_object_add_royal_crown_settings;
/* Add a watertight 3-slot Museum-Grade Imperial Coronation Crown resting on a tufted royal velvet cushion (Y = 0) (slot 0 = royal velvet cushion & inner cap; slot 1 = 24k sovereign gold circlet, fleur-de-lis spires, overarching arches & imperial cross; slot 2 = precious mounted jewels & crowning diamond orb). */
static inline mp_tool_reply mp_tool_object_add_royal_crown(mp_scene *scene, mp_tool_object_add_royal_crown_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "goldMaterial", settings.gold_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "jewelMaterial", settings.jewel_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "velvetMaterial", settings.velvet_material);
    return mp_tool(scene, "object_add_royal_crown", mp_end(&w));
}

/* Return rich structured analytics for the active scene: object/mesh/material/light/camera/clip counts, total vertices, faces, estimated triangles, world bounding box, and procedural shader breakdown. */
static inline mp_tool_reply mp_tool_scene_summary_stats(mp_scene *scene) {
    return mp_tool(scene, "scene_summary_stats", NULL);
}

typedef struct {
    const char *object; /* Required. Hero object name or UUID. */
    mp_number azimuth_degrees; /* Horizontal orbit angle in degrees (default 28). */
    const char *camera_name; /* Optional camera name. */
    mp_number distance_scale; /* Distance multiplier relative to hero radius (default 3.0). */
    mp_number elevation_degrees; /* Vertical elevation angle in degrees (default 18). */
    mp_number focal_length_mm; /* Lens focal length in mm (18..200, default 50). */
} mp_tool_scene_focus_camera_on_object_settings;
/* Atomically position & activate a cinema camera framed cleanly onto a single named hero object with computed shallow-DoF focusDistance. */
static inline mp_tool_reply mp_tool_scene_focus_camera_on_object(mp_scene *scene, mp_tool_scene_focus_camera_on_object_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "azimuthDegrees", settings.azimuth_degrees);
    mp_set_text(&w, "cameraName", settings.camera_name);
    mp_set_number(&w, "distanceScale", settings.distance_scale);
    mp_set_number(&w, "elevationDegrees", settings.elevation_degrees);
    mp_set_number(&w, "focalLengthMM", settings.focal_length_mm);
    return mp_tool(scene, "scene_focus_camera_on_object", mp_end(&w));
}

typedef struct {
    mp_number length; /* Pool length along Z in meters (default 10.0). */
    const char *rim_material; /* Optional custom marble rim material. */
    const char *target_object; /* Optional monument object name or UUID to place the reflecting pool in front of (+Z). */
    const char *water_material; /* Optional custom water material. */
    mp_number width; /* Pool width in meters (default 5.5). */
} mp_tool_scene_create_reflection_pool_settings;
/* Atomically generate a marble-rimmed rippled architectural reflecting pool (`waterRipples`) positioned cleanly in front of a named monument or at a given world center. */
static inline mp_tool_reply mp_tool_scene_create_reflection_pool(mp_scene *scene, mp_tool_scene_create_reflection_pool_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "rimMaterial", settings.rim_material);
    mp_set_text(&w, "targetObject", settings.target_object);
    mp_set_text(&w, "waterMaterial", settings.water_material);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "scene_create_reflection_pool", mp_end(&w));
}

/* MacPoly V7.0+ Grand Milestone Capability & Showcase Readiness Certificate: reports exact installed native MCP tool count, built-in 3D Metal shader count, procedural HDRI dome count, cinema LUT count, and active scene readiness diagnostics. */
static inline mp_tool_reply mp_tool_scene_v7_grand_showcase_audit(mp_scene *scene) {
    return mp_tool(scene, "scene_v7_grand_showcase_audit", NULL);
}

typedef struct {
    const char *canvas_material; /* Material for slot 2 (sail cloth & stone plinth). */
    mp_number height; /* Total tower height in meters (default 6.4). */
    const char *name; /* Object name (default DutchWindmill). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_number sail_span; /* Tip-to-tip wind-sail span in meters (default 4.6). */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *timber_material; /* Material for slot 1 (gallery, beams & sail spars). */
    const char *tower_material; /* Material for slot 0 (tower & thatched cap). */
    mp_vector translation; /* World position [x, y, z]. */
} mp_tool_object_add_dutch_windmill_settings;
/* Create a tapered octagonal Dutch smock windmill with stone plinth, timber gallery stage, thatched cap, tailpole & 4 sweeping lattice wind-sails (3 material slots: 0=tower/thatch, 1=timber/sails, 2=canvas/stone trim). */
static inline mp_tool_reply mp_tool_object_add_dutch_windmill(mp_scene *scene, mp_tool_object_add_dutch_windmill_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "canvasMaterial", settings.canvas_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_number(&w, "sailSpan", settings.sail_span);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "timberMaterial", settings.timber_material);
    mp_set_text(&w, "towerMaterial", settings.tower_material);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_dutch_windmill", mp_end(&w));
}

typedef struct {
    const char *brass_material; /* Material for slot 1 (brass coping & spire). */
    mp_number height; /* Total height in meters (default 3.6). */
    const char *name; /* Object name (default CrystalFountain). */
    mp_number radius; /* Basin radius in meters (default 2.6). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *stone_material; /* Material for slot 0 (stone basin & bowls). */
    mp_vector translation; /* World position [x, y, z]. */
    const char *water_material; /* Material for slot 2 (crystal water & glowing arcs). */
} mp_tool_object_add_crystal_fountain_settings;
/* Create a tiered Art-Deco/fantasy illuminated cascading crystal fountain with octagonal stone basin, brass rims, 2 fluted bowls, water plume & 24 parabolic water arcs (3 material slots: 0=stone, 1=brass trim, 2=crystal water/glow). */
static inline mp_tool_reply mp_tool_object_add_crystal_fountain(mp_scene *scene, mp_tool_object_add_crystal_fountain_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "brassMaterial", settings.brass_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "waterMaterial", settings.water_material);
    return mp_tool(scene, "object_add_crystal_fountain", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Source object name or UUID. */
    mp_integer count; /* Number of duplicates to create (1..64, default 5). */
    mp_vector end; /* Optional end position [x, y, z]. If omitted, uses `step` offset per copy. */
    const char *name_prefix; /* Optional name prefix for duplicates. */
    mp_vector start; /* Optional start position [x, y, z] (defaults to source object's translation). */
    mp_vector step; /* Per-copy offset [dx, dy, dz] when `end` is not provided (default [2.0, 0, 0]). */
    mp_number yaw_step_degrees; /* Optional incremental Y rotation in degrees per duplicate (default 0). */
} mp_tool_scene_duplicate_along_line_settings;
/* Duplicate a source scene object `count` times evenly spaced along a 3D line from `start` to `end` (or offset by `step` vector) with optional incremental Y yaw & scale — ideal for bridge lampposts, promenade lanterns, colonnades, or avenue trees. */
static inline mp_tool_reply mp_tool_scene_duplicate_along_line(mp_scene *scene, mp_tool_scene_duplicate_along_line_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "count", settings.count);
    mp_set_vector(&w, "end", settings.end);
    mp_set_text(&w, "namePrefix", settings.name_prefix);
    mp_set_vector(&w, "start", settings.start);
    mp_set_vector(&w, "step", settings.step);
    mp_set_number(&w, "yawStepDegrees", settings.yaw_step_degrees);
    return mp_tool(scene, "scene_duplicate_along_line", mp_end(&w));
}

typedef struct {
    mp_flag visible; /* Required. Target visibility state (true = show, false = hide). */
    mp_texts objects; /* Optional explicit list of object names or UUIDs. */
    const char *prefix; /* Optional case-insensitive name prefix to match objects (e.g. 'Lamp_'). */
} mp_tool_scene_batch_set_visibility_settings;
/* Show or hide multiple objects at once by explicit names list or name prefix match in a single undoable transaction. */
static inline mp_tool_reply mp_tool_scene_batch_set_visibility(mp_scene *scene, mp_tool_scene_batch_set_visibility_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_flag(&w, "visible", settings.visible);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_text(&w, "prefix", settings.prefix);
    return mp_tool(scene, "scene_batch_set_visibility", mp_end(&w));
}

typedef struct {
    mp_number depth; /* Bed depth in meters (default 1.6). */
    const char *name; /* Object name (default TulipFlowerBed). */
    const char *petal_material; /* Material for slot 2 (tulip petals). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_integer rows; /* Number of flower rows (2..6, default 3). */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *soil_material; /* Material for slot 0 (garden soil & edging). */
    const char *stem_material; /* Material for slot 1 (emerald stems & leaves). */
    mp_vector translation; /* World position [x, y, z]. */
    mp_number width; /* Bed width in meters (default 3.2). */
} mp_tool_object_add_tulip_bed_settings;
/* Create a raised multi-row Dutch tulip flower bed with loamy garden soil border, arching emerald leaves, slender stems & cup-shaped tulip blooms (3 material slots: 0=soil/border, 1=stems/leaves, 2=tulip petals). */
static inline mp_tool_reply mp_tool_object_add_tulip_bed(mp_scene *scene, mp_tool_object_add_tulip_bed_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "petalMaterial", settings.petal_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_integer(&w, "rows", settings.rows);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "soilMaterial", settings.soil_material);
    mp_set_text(&w, "stemMaterial", settings.stem_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_tulip_bed", mp_end(&w));
}

typedef struct {
    mp_integer arches; /* Number of lower-tier grand arches (2..10, default 4). */
    mp_number height; /* Total height in meters (default 6.2). */
    mp_number length; /* Total span length in meters (default 16.0). */
    const char *name; /* Object name (default RomanAqueduct). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *stone_material; /* Material for slot 0 (carved stone piers & spandrels). */
    mp_vector translation; /* World position [x, y, z]. */
    const char *trim_material; /* Material for slot 1 (keystones & cornice ledges). */
    const char *water_material; /* Material for slot 2 (top water channel). */
} mp_tool_object_add_roman_aqueduct_settings;
/* Create a monumental two-tier Roman Pont-du-Gard arched stone aqueduct with piers, voussoir arch rings, mid-cornice walkway & upper specus water channel (3 material slots: 0=carved sandstone, 1=keystones/cornice, 2=flowing water). */
static inline mp_tool_reply mp_tool_object_add_roman_aqueduct(mp_scene *scene, mp_tool_object_add_roman_aqueduct_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_integer(&w, "arches", settings.arches);
    mp_set_number(&w, "height", settings.height);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "trimMaterial", settings.trim_material);
    mp_set_text(&w, "waterMaterial", settings.water_material);
    return mp_tool(scene, "object_add_roman_aqueduct", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Source object name or UUID. */
    mp_number center_x; /* Optional center axis X coordinate (default 0.0). */
    mp_flag face_inward; /* Rotate left/right copies by +/-90 deg to face the boulevard axis (default false). */
    mp_number half_width; /* Lateral X offset from center axis in meters (default 4.5). */
    const char *name_prefix; /* Optional prefix for created boulevard instances. */
    mp_integer pairs; /* Number of left/right pairs to generate (1..24, default 4). */
    mp_number start_z; /* Starting Z coordinate (default 2.0). */
    mp_number step_z; /* Z spacing step between pairs (default -3.2). */
    mp_number y; /* Optional Y elevation override. */
} mp_tool_scene_create_boulevard_settings;
/* Duplicate a source object symmetrically along BOTH sides of a central Z-axis promenade/boulevard (creating `pairs` left + right pairs with customizable spacing & mirror yaw) in a single atomic transaction. */
static inline mp_tool_reply mp_tool_scene_create_boulevard(mp_scene *scene, mp_tool_scene_create_boulevard_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "centerX", settings.center_x);
    mp_set_flag(&w, "faceInward", settings.face_inward);
    mp_set_number(&w, "halfWidth", settings.half_width);
    mp_set_text(&w, "namePrefix", settings.name_prefix);
    mp_set_integer(&w, "pairs", settings.pairs);
    mp_set_number(&w, "startZ", settings.start_z);
    mp_set_number(&w, "stepZ", settings.step_z);
    mp_set_number(&w, "y", settings.y);
    return mp_tool(scene, "scene_create_boulevard", mp_end(&w));
}

typedef struct {
    const char *output_directory; /* Required. Directory path where raster.png and pathtracer.png will be saved. */
    const char *camera; /* Optional camera name or UUID. */
    mp_integer height; /* Image height in pixels (default 300). */
    mp_integer spp; /* Path tracer samples per pixel (default 16). */
    mp_integer width; /* Image width in pixels (default 480). */
} mp_tool_scene_compare_render_modes_settings;
/* Render the active camera in both Real-Time Metal Raster AND Hardware Ray-Traced Path Tracer 2.0 to an output directory, returning side-by-side PNG paths and wall-clock millisecond timings. */
static inline mp_tool_reply mp_tool_scene_compare_render_modes(mp_scene *scene, mp_tool_scene_compare_render_modes_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputDirectory", settings.output_directory);
    mp_set_text(&w, "camera", settings.camera);
    mp_set_integer(&w, "height", settings.height);
    mp_set_integer(&w, "spp", settings.spp);
    mp_set_integer(&w, "width", settings.width);
    return mp_tool(scene, "scene_compare_render_modes", mp_end(&w));
}

typedef struct {
    const char *glass_material; /* Material for slot 1 (tinted panoramic windows & nose glass). */
    const char *hull_material; /* Material for slot 0 (aerospace titanium hull & guideway). */
    mp_number length; /* Train length in meters (default 16.0). */
    const char *name; /* Object name (default CyberMonorail). */
    const char *neon_material; /* Material for slot 2 (glowing maglev rail & headlight strips). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World position [x, y, z]. */
} mp_tool_object_add_cyber_monorail_settings;
/* Create an aerodynamic elevated maglev cyber monorail bullet train hovering above its twin-neon guideway track & support pylons (3 material slots: 0=aerospace hull/track, 1=panoramic glass, 2=neon maglev strips). */
static inline mp_tool_reply mp_tool_object_add_cyber_monorail(mp_scene *scene, mp_tool_object_add_cyber_monorail_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "glassMaterial", settings.glass_material);
    mp_set_text(&w, "hullMaterial", settings.hull_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "neonMaterial", settings.neon_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_cyber_monorail", mp_end(&w));
}

typedef struct {
    mp_number height; /* Total tower height in meters (default 12.0). */
    const char *name; /* Object name (default HoloBillboardTower). */
    const char *neon_material; /* Material for slot 2 (neon bezel & summit beacon). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *screen_material; /* Material for slot 1 (holographic display screens). */
    const char *steel_material; /* Material for slot 0 (dark steel truss frame). */
    mp_vector translation; /* World position [x, y, z]. */
} mp_tool_object_add_holo_billboard_tower_settings;
/* Create a towering cyberpunk steel-truss communications pylon with cantilevered neon holographic billboard displays, vertical signage fins & summit aviation beacon (3 material slots: 0=dark truss steel, 1=holographic billboard screen, 2=neon trim/beacon). */
static inline mp_tool_reply mp_tool_object_add_holo_billboard_tower(mp_scene *scene, mp_tool_object_add_holo_billboard_tower_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "neonMaterial", settings.neon_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "screenMaterial", settings.screen_material);
    mp_set_text(&w, "steelMaterial", settings.steel_material);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_holo_billboard_tower", mp_end(&w));
}

typedef struct {
    mp_texts objects; /* Optional explicit list of object names or UUIDs. */
    mp_vector position_jitter; /* Max +/- [dx, dy, dz] meters jitter (default [0.25, 0.0, 0.25]). */
    const char *prefix; /* Optional case-insensitive name prefix to match objects. */
    mp_number scale_jitter; /* Max +/- proportional uniform scale factor (default 0.12). */
    mp_integer seed; /* Deterministic RNG seed (default 42). */
    mp_number yaw_jitter_degrees; /* Max +/- yaw rotation jitter in degrees (default 15.0). */
} mp_tool_scene_randomize_transforms_settings;
/* Apply deterministic seeded organic micro-variation (position jitter, Y-axis yaw jitter, and uniform scale variation) to a list or name-prefix of objects in a single undoable batch. */
static inline mp_tool_reply mp_tool_scene_randomize_transforms(mp_scene *scene, mp_tool_scene_randomize_transforms_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_vector(&w, "positionJitter", settings.position_jitter);
    mp_set_text(&w, "prefix", settings.prefix);
    mp_set_number(&w, "scaleJitter", settings.scale_jitter);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_number(&w, "yawJitterDegrees", settings.yaw_jitter_degrees);
    return mp_tool(scene, "scene_randomize_transforms", mp_end(&w));
}

typedef struct {
    const char *beacon_material; /* Optional custom rooftop beacon material. */
    mp_integer count; /* Number of skyline towers (3..24, default 9). */
    const char *facade_material; /* Optional custom facade material (defaults to auto-created NeonRainSkylineGlass). */
    mp_number max_height; /* Maximum tower height in meters (default 24.0). */
    mp_number min_height; /* Minimum tower height in meters (default 11.0). */
    const char *name_prefix; /* Optional name prefix (default SkylineTower). */
    mp_integer seed; /* Deterministic layout seed (default 73). */
    mp_number span_width; /* Total horizontal skyline span along X in meters (default 46.0). */
    mp_number z_position; /* Base Z depth for the skyline backdrop (default -28.0). */
} mp_tool_scene_create_neon_skyline_settings;
/* One-click procedural cyberpunk/metropolis city skyline generator: spawns `count` varied stepped megatowers with illuminated `neonRainStreaks` glass curtain facades & rooftop aviation beacons in a single atomic transaction. */
static inline mp_tool_reply mp_tool_scene_create_neon_skyline(mp_scene *scene, mp_tool_scene_create_neon_skyline_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "beaconMaterial", settings.beacon_material);
    mp_set_integer(&w, "count", settings.count);
    mp_set_text(&w, "facadeMaterial", settings.facade_material);
    mp_set_number(&w, "maxHeight", settings.max_height);
    mp_set_number(&w, "minHeight", settings.min_height);
    mp_set_text(&w, "namePrefix", settings.name_prefix);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_number(&w, "spanWidth", settings.span_width);
    mp_set_number(&w, "zPosition", settings.z_position);
    return mp_tool(scene, "scene_create_neon_skyline", mp_end(&w));
}

typedef struct {
    mp_number height; /* Total palazzo height in meters (default 7.8). */
    const char *marble_material; /* Material for slot 1 (Istrian marble columns, balcony & cornices). */
    const char *name; /* Object name (default VenetianPalazzo). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World position [x, y, z]. */
    const char *wall_material; /* Material for slot 0 (fresco stucco walls & roof). */
    mp_number width; /* Facade width in meters (default 8.4). */
    const char *window_material; /* Material for slot 2 (glowing warm salon windows). */
} mp_tool_object_add_venetian_palazzo_settings;
/* Create an ornate Venetian Gothic Grand Canal palazzo facade with Istrian limestone plinth, 4-bay central marble loggia arcades, carved balustrade balcony, rooftop merlons & glowing salon windows (3 material slots: 0=fresco stucco, 1=marble arches/trim, 2=glowing windows). */
static inline mp_tool_reply mp_tool_object_add_venetian_palazzo(mp_scene *scene, mp_tool_object_add_venetian_palazzo_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "marbleMaterial", settings.marble_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "wallMaterial", settings.wall_material);
    mp_set_number(&w, "width", settings.width);
    mp_set_text(&w, "windowMaterial", settings.window_material);
    return mp_tool(scene, "object_add_venetian_palazzo", mp_end(&w));
}

typedef struct {
    const char *brick_material; /* Material for slot 0 (terracotta brick shaft). */
    mp_number height; /* Total tower height in meters (default 14.8). */
    const char *marble_material; /* Material for slot 1 (marble plinth, belfry & attic). */
    const char *name; /* Object name (default BellCampanile). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *spire_material; /* Material for slot 2 (patina copper spire & bronze bell). */
    mp_vector translation; /* World position [x, y, z]. */
} mp_tool_object_add_bell_campanile_settings;
/* Create a monumental Piazza San Marco Venetian brick bell tower (Campanile) with fluted brick pilasters, open 4-arch marble belfry loggia, bronze bell & pyramidal patinated-copper spire (3 material slots: 0=terracotta brick shaft, 1=marble belfry, 2=copper spire & bronze bell). */
static inline mp_tool_reply mp_tool_object_add_bell_campanile(mp_scene *scene, mp_tool_object_add_bell_campanile_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "brickMaterial", settings.brick_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "marbleMaterial", settings.marble_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "spireMaterial", settings.spire_material);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_bell_campanile", mp_end(&w));
}

typedef struct {
    const char *axis; /* Row axis: 'x' or 'z' (default 'x'). One of: x, z. */
    mp_number gap; /* Gap in meters between adjacent object bounding boxes (default 0.5). */
    mp_texts objects; /* Optional explicit ordered list of object names or UUIDs. */
    const char *prefix; /* Optional case-insensitive name prefix to match objects. */
    mp_number start_coordinate; /* Optional starting coordinate along the chosen axis (default centered around 0). */
} mp_tool_scene_align_objects_row_settings;
/* Place a list or name-prefix of objects cleanly shoulder-to-shoulder along the X or Z axis using their exact world bounding boxes with configurable `gap` spacing — eliminates overlaps automatically. */
static inline mp_tool_reply mp_tool_scene_align_objects_row(mp_scene *scene, mp_tool_scene_align_objects_row_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "axis", settings.axis);
    mp_set_number(&w, "gap", settings.gap);
    mp_set_texts(&w, "objects", settings.objects);
    mp_set_text(&w, "prefix", settings.prefix);
    mp_set_number(&w, "startCoordinate", settings.start_coordinate);
    return mp_tool(scene, "scene_align_objects_row", mp_end(&w));
}

typedef struct {
    mp_number canal_width; /* Water channel width between quays in meters (default 8.4). */
    mp_number length; /* Corridor length along Z in meters (default 44.0). */
    const char *post_material; /* Optional custom mooring post material. */
    const char *quay_material; /* Optional custom quay stone material. */
    mp_number quay_width; /* Sidewalk quay width on each side in meters (default 10.0). */
    const char *water_material; /* Optional custom canal water material. */
} mp_tool_scene_create_canal_corridor_settings;
/* One-click Venetian/Amsterdam waterfront corridor builder: creates a shimmering rippled canal water plane, left & right carved stone quays, and striped wooden mooring posts in a single atomic transaction. */
static inline mp_tool_reply mp_tool_scene_create_canal_corridor(mp_scene *scene, mp_tool_scene_create_canal_corridor_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "canalWidth", settings.canal_width);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "postMaterial", settings.post_material);
    mp_set_text(&w, "quayMaterial", settings.quay_material);
    mp_set_number(&w, "quayWidth", settings.quay_width);
    mp_set_text(&w, "waterMaterial", settings.water_material);
    return mp_tool(scene, "scene_create_canal_corridor", mp_end(&w));
}

typedef struct {
    const char *beacon_material; /* Material for slot 2 (champagne deck lights & summit lighthouse beacon). */
    mp_number height; /* Total tower height in meters (default 17.5). */
    const char *iron_material; /* Material for slot 0 (wrought iron lattice & spire). */
    const char *name; /* Object name (default EiffelIronTower). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World position [x, y, z]. */
    const char *trim_material; /* Material for slot 1 (base footings, decorative arches & deck railings). */
} mp_tool_object_add_eiffel_tower_settings;
/* Create an iconic Parisian wrought-iron Eiffel Tower with 4 sweeping exponential lattice piers, grand arches, 2 champagne-lit observation decks, summit lighthouse crown & broadcast spire (3 material slots: 0=wrought iron lattice, 1=gilded arches/trim, 2=glowing champagne lights & beacon). */
static inline mp_tool_reply mp_tool_object_add_eiffel_tower(mp_scene *scene, mp_tool_object_add_eiffel_tower_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "beaconMaterial", settings.beacon_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "ironMaterial", settings.iron_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "trimMaterial", settings.trim_material);
    return mp_tool(scene, "object_add_eiffel_tower", mp_end(&w));
}

typedef struct {
    const char *chevron_material; /* Material for slot 1 (gilded chevron housings & step trim). */
    const char *name; /* Object name (default AstralPortal). */
    mp_number radius; /* Portal ring radius in meters (default 3.2). */
    const char *ring_material; /* Material for slot 0 (carved portal ring & dais). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World position [x, y, z]. */
    const char *vortex_material; /* Material for slot 2 (quantum aurora plasma event horizon). */
} mp_tool_object_add_astral_portal_settings;
/* Create a monumental carved Stargate/astral ring portal atop a stepped ceremonial dais with 9 gilded chevron housings & a shimmering double-sided quantum aurora energy vortex disc (3 material slots: 0=carved portal ring & dais, 1=gilded chevron housings, 2=quantum aurora plasma vortex). */
static inline mp_tool_reply mp_tool_object_add_astral_portal(mp_scene *scene, mp_tool_object_add_astral_portal_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "chevronMaterial", settings.chevron_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_text(&w, "ringMaterial", settings.ring_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "vortexMaterial", settings.vortex_material);
    return mp_tool(scene, "object_add_astral_portal", mp_end(&w));
}

typedef struct {
    mp_number azimuth_degrees; /* Horizontal camera angle around Y in degrees (default 28.0). */
    const char *camera_name; /* Name for the composed hero camera (default AutoHeroCam). */
    const char *color_look; /* Optional Cinema Color Grading LUT (default kodak2383). */
    mp_number elevation_degrees; /* Vertical elevation angle in degrees (default 18.0). */
    mp_number focal_length_mm; /* Cinema lens focal length in mm (default 35.0). */
} mp_tool_scene_auto_compose_hero_shot_settings;
/* Intelligent AI Cinematographer: computes the visible scene's exact world bounding box, places and activates a golden-ratio 3/4 establishing hero camera with calibrated focal length & focus distance, and enables Cinema AgX post-processing in one call. */
static inline mp_tool_reply mp_tool_scene_auto_compose_hero_shot(mp_scene *scene, mp_tool_scene_auto_compose_hero_shot_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "azimuthDegrees", settings.azimuth_degrees);
    mp_set_text(&w, "cameraName", settings.camera_name);
    mp_set_text(&w, "colorLook", settings.color_look);
    mp_set_number(&w, "elevationDegrees", settings.elevation_degrees);
    mp_set_number(&w, "focalLengthMM", settings.focal_length_mm);
    return mp_tool(scene, "scene_auto_compose_hero_shot", mp_end(&w));
}

typedef struct {
    const char *output_directory; /* Required. Destination directory where all 5 master deliverables will be written. */
    mp_texts allow_loss; /* Approved conversion losses. Review before passing all. */
    const char *base_name; /* Base filename stem (defaults to active document name). */
    mp_integer height; /* Preview PNG height (default 400). */
    mp_integer spp; /* Preview PNG path tracer samples per pixel (default 24). */
    mp_integer width; /* Preview PNG width (default 640). */
} mp_tool_scene_export_all_formats_settings;
/* One-click Master Publisher: exports the active scene simultaneously to .macpoly, .glb, .usdz, .obj, and a hardware path-traced .png preview inside the specified output directory. */
static inline mp_tool_reply mp_tool_scene_export_all_formats(mp_scene *scene, mp_tool_scene_export_all_formats_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputDirectory", settings.output_directory);
    mp_set_texts(&w, "allowLoss", settings.allow_loss);
    mp_set_text(&w, "baseName", settings.base_name);
    mp_set_integer(&w, "height", settings.height);
    mp_set_integer(&w, "spp", settings.spp);
    mp_set_integer(&w, "width", settings.width);
    return mp_tool(scene, "scene_export_all_formats", mp_end(&w));
}

typedef struct {
    const char *gold_material; /* Material for slot 2 (beaten 24k sun disc & golden solstice trim). */
    mp_number height; /* Total sanctuary height in meters (default 5.6). */
    const char *name; /* Object name (default IncaSunTemple). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *stone_material; /* Material for slot 0 (curved Inca polygonal granite walls). */
    const char *terrace_material; /* Material for slot 1 (stepped terraces, steps & Intihuatana stone). */
    mp_vector translation; /* World position [x, y, z]. */
    mp_number width; /* Base width in meters (default 9.2). */
} mp_tool_object_add_inca_sun_temple_settings;
/* Create an iconic Machu Picchu curved Torreon Temple of the Sun atop 3 stepped Inca terraces with solstice windows, trapezoidal portal, Intihuatana sundial & beaten 24k gold Inti sun disc (3 material slots: 0=Inca polygonal masonry, 1=terrace/altar stone, 2=beaten sun gold). */
static inline mp_tool_reply mp_tool_object_add_inca_sun_temple(mp_scene *scene, mp_tool_object_add_inca_sun_temple_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "goldMaterial", settings.gold_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_text(&w, "terraceMaterial", settings.terrace_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_inca_sun_temple", mp_end(&w));
}

typedef struct {
    const char *name; /* Object name (default SuspensionRopeBridge). */
    const char *plank_material; /* Material for slot 1 (weathered timber walkway planks). */
    const char *rope_material; /* Material for slot 2 (braided golden fiber cables & suspenders). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_number span; /* Bridge span in meters (default 14.0). */
    const char *stone_material; /* Material for slot 0 (carved stone anchor towers). */
    mp_vector translation; /* World position [x, y, z]. */
} mp_tool_object_add_rope_bridge_settings;
/* Create an authentic Andean/Himalayan catenary woven-fiber suspension footbridge with twin carved stone anchor towers, sagging handrail ropes, vertical suspenders & weathered timber deck slats (3 material slots: 0=stone towers, 1=timber planks, 2=braided suspension ropes). */
static inline mp_tool_reply mp_tool_object_add_rope_bridge(mp_scene *scene, mp_tool_object_add_rope_bridge_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "plankMaterial", settings.plank_material);
    mp_set_text(&w, "ropeMaterial", settings.rope_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_number(&w, "span", settings.span);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_rope_bridge", mp_end(&w));
}

typedef struct {
    mp_number base_width; /* Width of the widest bottom terrace in meters (default 22.0). */
    const char *grass_material; /* Optional top meadow grass material. */
    const char *name_prefix; /* Optional name prefix (default IncaTerrace). */
    mp_number start_z; /* Front Z position of the bottom terrace (default 2.0). */
    mp_number tier_depth; /* Depth of each step along Z in meters (default 3.2). */
    mp_number tier_height; /* Vertical rise per tier in meters (default 0.95). */
    mp_integer tiers; /* Number of ascending terrace tiers (2..10, default 4). */
    const char *wall_material; /* Optional retaining stone masonry material. */
} mp_tool_scene_create_terrace_steps_settings;
/* Parametric mountain/garden agricultural terrace builder: spawns `tiers` stacked retaining masonry terraces with emerald grass tops ascending smoothly along -Z in a single atomic transaction. */
static inline mp_tool_reply mp_tool_scene_create_terrace_steps(mp_scene *scene, mp_tool_scene_create_terrace_steps_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "baseWidth", settings.base_width);
    mp_set_text(&w, "grassMaterial", settings.grass_material);
    mp_set_text(&w, "namePrefix", settings.name_prefix);
    mp_set_number(&w, "startZ", settings.start_z);
    mp_set_number(&w, "tierDepth", settings.tier_depth);
    mp_set_number(&w, "tierHeight", settings.tier_height);
    mp_set_integer(&w, "tiers", settings.tiers);
    mp_set_text(&w, "wallMaterial", settings.wall_material);
    return mp_tool(scene, "scene_create_terrace_steps", mp_end(&w));
}

typedef struct {
    mp_integer limit; /* Most materials to list (1-200, default 100). */
    const char *match; /* Only materials whose name contains this text. */
    const char *object; /* Name or UUID. Only materials of this object and its children. */
    mp_integer offset; /* Materials to skip, to read on (default 0). */
} mp_tool_scene_inspect_material_usage_settings;
/* List the materials of the scene, or of one object, with their IDs, main values and the objects that use them. Also names materials that nothing uses. */
static inline mp_tool_reply mp_tool_scene_inspect_material_usage(mp_scene *scene, mp_tool_scene_inspect_material_usage_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_integer(&w, "limit", settings.limit);
    mp_set_text(&w, "match", settings.match);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "offset", settings.offset);
    return mp_tool(scene, "scene_inspect_material_usage", mp_end(&w));
}

typedef struct {
    mp_number height; /* Total facade height in meters (default 11.8). */
    const char *name; /* Object name (default PetraTreasury). */
    const char *portal_material; /* Material for slot 2 (glowing recessed sanctuary chamber). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *stone_material; /* Material for slot 0 (rose sandstone cliff & columns). */
    mp_vector translation; /* World position [x, y, z]. */
    const char *trim_material; /* Material for slot 1 (carved capitals, pediments & urn). */
    mp_number width; /* Facade width in meters (default 11.4). */
} mp_tool_object_add_petra_treasury_settings;
/* Create the iconic Al-Khazneh Petra rose-red rock-cut Nabataean Treasury facade with 6 Corinthian columns, triangular pediment, broken upper pediment & circular tholos urn finial (3 material slots: 0=rose Petra sandstone, 1=carved frieze/capitals, 2=glowing sanctuary portal). */
static inline mp_tool_reply mp_tool_object_add_petra_treasury(mp_scene *scene, mp_tool_object_add_petra_treasury_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "portalMaterial", settings.portal_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "trimMaterial", settings.trim_material);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_petra_treasury", mp_end(&w));
}

typedef struct {
    const char *fabric_material; /* Material for slot 0 (woven tapestry canopy & floor carpet). */
    mp_number height; /* Center mast height in meters (default 3.2). */
    const char *lantern_material; /* Material for slot 2 (glowing hanging oasis lantern). */
    const char *name; /* Object name (default DesertCaravanTent). */
    const char *pole_material; /* Material for slot 1 (cedar poles & brass finials). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World position [x, y, z]. */
    mp_number width; /* Tent width in meters (default 4.6). */
} mp_tool_object_add_caravan_tent_settings;
/* Create a royal Silk-Road Bedouin oasis pavilion tent with scalloped tapestry canopy, carved cedar poles, brass finials & glowing hanging lantern (3 material slots: 0=woven tapestry canopy & carpet, 1=cedar poles & brass finials, 2=glowing hanging lantern). */
static inline mp_tool_reply mp_tool_object_add_caravan_tent(mp_scene *scene, mp_tool_object_add_caravan_tent_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "fabricMaterial", settings.fabric_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "lanternMaterial", settings.lantern_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "poleMaterial", settings.pole_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_caravan_tent", mp_end(&w));
}

/* Remove all unreferenced orphan materials from the active scene in a single undoable transaction, returning the exact count and names purged. */
static inline mp_tool_reply mp_tool_scene_purge_unused_materials(mp_scene *scene) {
    return mp_tool(scene, "scene_purge_unused_materials", NULL);
}

typedef struct {
    const char *cliff_material; /* Optional sandstone canyon cliff material. */
    mp_number corridor_width; /* Open width between canyon walls in meters (default 14.0). */
    mp_number length; /* Corridor length along Z in meters (default 36.0). */
    const char *sand_material; /* Optional desert sand floor material. */
    mp_number wall_height; /* Cliff wall height in meters (default 16.0). */
} mp_tool_scene_create_canyon_corridor_settings;
/* One-click Siq / sandstone gorge builder: spawns towering layered left & right canyon cliff walls flanking a wind-rippled desert sand corridor in a single atomic transaction. */
static inline mp_tool_reply mp_tool_scene_create_canyon_corridor(mp_scene *scene, mp_tool_scene_create_canyon_corridor_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "cliffMaterial", settings.cliff_material);
    mp_set_number(&w, "corridorWidth", settings.corridor_width);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "sandMaterial", settings.sand_material);
    mp_set_number(&w, "wallHeight", settings.wall_height);
    return mp_tool(scene, "scene_create_canyon_corridor", mp_end(&w));
}

typedef struct {
    mp_number height; /* Total roof ridge height in meters (default 4.6). */
    const char *name; /* Object name (default JapaneseTeaHouse). */
    const char *roof_material; /* Material for slot 1 (swept slate pagoda roof). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *shoji_material; /* Material for slot 2 (backlit shoji paper lattice walls). */
    const char *timber_material; /* Material for slot 0 (cedar pilings, veranda & beams). */
    mp_vector translation; /* World position [x, y, z]. */
    mp_number width; /* Teahouse width in meters (default 6.2). */
} mp_tool_object_add_japanese_teahouse_settings;
/* Create a lakeside Kyoto Zen Chashitsu teahouse raised on cedar pilings with wrap-around engawa veranda, backlit shoji lattice walls & upturned swept irimoya roof (3 material slots: 0=hinoki cedar timber, 1=swept slate roof, 2=backlit shoji lattice screens). */
static inline mp_tool_reply mp_tool_object_add_japanese_teahouse(mp_scene *scene, mp_tool_object_add_japanese_teahouse_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "roofMaterial", settings.roof_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "shojiMaterial", settings.shoji_material);
    mp_set_text(&w, "timberMaterial", settings.timber_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_japanese_teahouse", mp_end(&w));
}

typedef struct {
    const char *accent_material; /* Material for slot 2 (blush blossom puff highlights). */
    const char *bark_material; /* Material for slot 0 (gnarled dark cherry bark). */
    const char *blossom_material; /* Material for slot 1 (primary sakura canopy clusters). */
    mp_number height; /* Tree height in meters (default 4.8). */
    const char *name; /* Object name (default SakuraCherryTree). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World position [x, y, z]. */
} mp_tool_object_add_sakura_tree_settings;
/* Create a sculptural gnarled Japanese weeping Sakura cherry blossom tree with spreading boughs & lush cloud-like pink blossom clusters (3 material slots: 0=gnarled cherry bark, 1=soft sakura canopy, 2=blush blossom highlights). */
static inline mp_tool_reply mp_tool_object_add_sakura_tree(mp_scene *scene, mp_tool_object_add_sakura_tree_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "accentMaterial", settings.accent_material);
    mp_set_text(&w, "barkMaterial", settings.bark_material);
    mp_set_text(&w, "blossomMaterial", settings.blossom_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_sakura_tree", mp_end(&w));
}

typedef struct {
    mp_integer count; /* Number of stepping stones (3..32, default 9). */
    mp_number curve_amplitude; /* Lateral S-curve meander amplitude in meters (default 1.1). */
    mp_vector end; /* Ending world position [x, y, z] (default [0, 0.05, -6]). */
    const char *material; /* Optional stone material name or UUID. */
    const char *name_prefix; /* Optional name prefix (default SteppingStone). */
    mp_vector start; /* Starting world position [x, y, z] (default [0, 0.05, 6]). */
    mp_number stone_radius; /* Average stone radius in meters (default 0.48). */
} mp_tool_scene_create_stepping_stone_path_settings;
/* Create an organic S-curved Zen garden stepping-stone walkway from `start` to `end` with natural seeded stone scale & yaw variation in a single atomic transaction. */
static inline mp_tool_reply mp_tool_scene_create_stepping_stone_path(mp_scene *scene, mp_tool_scene_create_stepping_stone_path_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_integer(&w, "count", settings.count);
    mp_set_number(&w, "curveAmplitude", settings.curve_amplitude);
    mp_set_vector(&w, "end", settings.end);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "namePrefix", settings.name_prefix);
    mp_set_vector(&w, "start", settings.start);
    mp_set_number(&w, "stoneRadius", settings.stone_radius);
    return mp_tool(scene, "scene_create_stepping_stone_path", mp_end(&w));
}

typedef struct {
    mp_number multiplier; /* Required. Scalar multiplier applied to all lights' intensity (e.g. 1.25 or 0.75). */
} mp_tool_scene_set_all_lights_intensity_scale_settings;
/* Multiply the intensity of every scene light by a scalar factor (0.05..10.0) in a single undoable batch — instant master lighting balance without touching individual lights. */
static inline mp_tool_reply mp_tool_scene_set_all_lights_intensity_scale(mp_scene *scene, mp_tool_scene_set_all_lights_intensity_scale_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "multiplier", settings.multiplier);
    return mp_tool(scene, "scene_set_all_lights_intensity_scale", mp_end(&w));
}

typedef struct {
    const char *gold_material; /* Material for slot 2 (gilded ridge cresting & finials). */
    const char *name; /* Object name (default FairytaleCastle). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_number scale_factor; /* Architectural scale multiplier (0.35..4.0, default 1.0). */
    const char *slate_roof_material; /* Material for slot 1 (conical slate spires & gable roof). */
    const char *stone_material; /* Material for slot 0 (castle limestone & bastion walls). */
    mp_vector translation; /* World position [x, y, z]. */
    const char *window_glow_material; /* Material for slot 3 (glowing Romanesque palace windows & lantern gallery). */
} mp_tool_object_add_fairytale_castle_settings;
/* Create a Neuschwanstein-inspired Bavarian Alpine fairytale palace with fortified stone bastion, gabled banquet Palas wing, Romanesque glowing windows, soaring conical slate needle-spire watchtowers & gilded finials (4 material slots: 0=limestone walls, 1=cobalt slate roof spires, 2=gilded finials, 3=warm glowing windows). */
static inline mp_tool_reply mp_tool_object_add_fairytale_castle(mp_scene *scene, mp_tool_object_add_fairytale_castle_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "goldMaterial", settings.gold_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_number(&w, "scaleFactor", settings.scale_factor);
    mp_set_text(&w, "slateRoofMaterial", settings.slate_roof_material);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_text(&w, "windowGlowMaterial", settings.window_glow_material);
    return mp_tool(scene, "object_add_fairytale_castle", mp_end(&w));
}

typedef struct {
    const char *bark_material; /* Material for slot 0 (cedar trunk bark). */
    const char *foliage_material; /* Material for slot 1 (evergreen spruce needles). */
    mp_number height; /* Tree height in meters (1.8..18.0, default 5.5). */
    const char *name; /* Object name (default SnowyPine). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *snow_material; /* Material for slot 2 (frosted snow drift caps). */
    mp_integer tiers; /* Number of scalloped bough tiers (4..8, default 6). */
    mp_vector translation; /* World position [x, y, z]. */
} mp_tool_object_add_snowy_pine_settings;
/* Create a snow-laden Alpine conifer spruce pine with tapered cedar trunk, scalloped evergreen needle skirts & glistening snow caps (3 material slots: 0=cedar bark, 1=evergreen needles, 2=frosted snow caps). */
static inline mp_tool_reply mp_tool_object_add_snowy_pine(mp_scene *scene, mp_tool_object_add_snowy_pine_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "barkMaterial", settings.bark_material);
    mp_set_text(&w, "foliageMaterial", settings.foliage_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "snowMaterial", settings.snow_material);
    mp_set_integer(&w, "tiers", settings.tiers);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_snowy_pine", mp_end(&w));
}

typedef struct {
    const char *bark_material; /* Optional bark material name or UUID. */
    mp_vector center; /* Forest center [x, y, z] (default [0, 0, 0]). */
    mp_integer count; /* Number of pine trees (3..64, default 18). */
    const char *foliage_material; /* Optional foliage material name or UUID. */
    mp_number inner_radius; /* Central clearing radius kept clear in meters (default 8.0). */
    mp_number max_height; /* Maximum tree height in meters (default 7.6). */
    mp_number min_height; /* Minimum tree height in meters (default 3.8). */
    const char *name_prefix; /* Optional tree name prefix (default AlpinePine). */
    mp_number outer_radius; /* Outer forest radius in meters (default 24.0). */
    mp_integer seed; /* Deterministic PRNG seed (default 79). */
    const char *snow_material; /* Optional snow cap material name or UUID. */
} mp_tool_scene_create_pine_forest_settings;
/* Scatter a deterministic seeded ring/grove of snow-laden Alpine conifer pines around a central clearing (avoiding `innerRadius`) with organic height, yaw & spacing variation in a single atomic transaction (shares instanced mesh for fast GPU path tracing!). */
static inline mp_tool_reply mp_tool_scene_create_pine_forest(mp_scene *scene, mp_tool_scene_create_pine_forest_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "barkMaterial", settings.bark_material);
    mp_set_vector(&w, "center", settings.center);
    mp_set_integer(&w, "count", settings.count);
    mp_set_text(&w, "foliageMaterial", settings.foliage_material);
    mp_set_number(&w, "innerRadius", settings.inner_radius);
    mp_set_number(&w, "maxHeight", settings.max_height);
    mp_set_number(&w, "minHeight", settings.min_height);
    mp_set_text(&w, "namePrefix", settings.name_prefix);
    mp_set_number(&w, "outerRadius", settings.outer_radius);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_text(&w, "snowMaterial", settings.snow_material);
    return mp_tool(scene, "scene_create_pine_forest", mp_end(&w));
}

typedef struct {
    const char *output_path; /* Optional destination JSON file path on disk. */
} mp_tool_scene_export_camera_presets_json_settings;
/* Export all scene cameras (names, active flag, world translation/rotation, focal length, sensor width, f-stop, focus distance) to a deterministic JSON storyboard manifest on disk and return the full camera array inline. */
static inline mp_tool_reply mp_tool_scene_export_camera_presets_json(mp_scene *scene, mp_tool_scene_export_camera_presets_json_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputPath", settings.output_path);
    return mp_tool(scene, "scene_export_camera_presets_json", mp_end(&w));
}

typedef struct {
    const char *bronze_material; /* Material for slot 1 (imperial bronze medallions & braziers). */
    const char *flame_material; /* Material for slot 2 (glowing arena brazier fire). */
    const char *name; /* Object name (default ColosseumArena). */
    mp_number radius; /* Amphitheatre outer radius in meters (4.0..24.0, default 8.5). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *stone_material; /* Material for slot 0 (Roman travertine colonnade). */
    mp_integer tiers; /* Number of stacked arched arcade stories (2..4, default 3). */
    mp_vector translation; /* World position [x, y, z]. */
} mp_tool_object_add_colosseum_arena_settings;
/* Create a monumental Roman Flavian Colosseum Amphitheatre curved travertine colonnade with 2-4 stacked arched arcade stories, bronze medallions & glowing arena braziers (3 material slots: 0=travertine stone, 1=bronze accents, 2=brazier flames). */
static inline mp_tool_reply mp_tool_object_add_colosseum_arena(mp_scene *scene, mp_tool_object_add_colosseum_arena_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "bronzeMaterial", settings.bronze_material);
    mp_set_text(&w, "flameMaterial", settings.flame_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_integer(&w, "tiers", settings.tiers);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_colosseum_arena", mp_end(&w));
}

typedef struct {
    const char *crystal_material; /* Material for slot 2 (soaring cosmic crystal spires). */
    const char *gold_material; /* Material for slot 3 (levitating gilded astral halo rings). */
    const char *marble_material; /* Material for slot 1 (marble rotunda plinth & pillars). */
    const char *name; /* Object name (default FloatingCrystalCitadel). */
    const char *rock_material; /* Material for slot 0 (faceted floating island rock). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_number scale_factor; /* Citadel scale multiplier (0.35..4.0, default 1.0). */
    mp_vector translation; /* World position [x, y, z]. */
} mp_tool_object_add_floating_citadel_settings;
/* Create a levitating fantasy Crystal Spire Citadel perched atop a jagged inverted-pyramid floating sky-island rock mass with marble rotunda colonnade, soaring hexagonal crystal spires & gilded orbital halo rings (4 material slots: 0=floating crag rock, 1=marble rotunda, 2=luminous crystal spires, 3=gilded astral rings). */
static inline mp_tool_reply mp_tool_object_add_floating_citadel(mp_scene *scene, mp_tool_object_add_floating_citadel_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "crystalMaterial", settings.crystal_material);
    mp_set_text(&w, "goldMaterial", settings.gold_material);
    mp_set_text(&w, "marbleMaterial", settings.marble_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_text(&w, "rockMaterial", settings.rock_material);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_number(&w, "scaleFactor", settings.scale_factor);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_floating_citadel", mp_end(&w));
}

typedef struct {
    mp_vector center; /* Archipelago center [x, y, z] (default [0, 6, -12]). */
    mp_integer count; /* Number of floating islands (3..32, default 9). */
    const char *crystal_material; /* Optional crystal spire material name or UUID. */
    mp_number inner_radius; /* Minimum horizontal orbit radius in meters (default 9.0). */
    mp_number max_elevation; /* Maximum vertical offset from center.y in meters (default 5.5). */
    mp_number min_elevation; /* Minimum vertical offset from center.y in meters (default -2.5). */
    const char *name_prefix; /* Optional name prefix (default SkyIsland). */
    mp_number outer_radius; /* Maximum horizontal orbit radius in meters (default 24.0). */
    const char *rock_material; /* Optional rock material name or UUID. */
    mp_integer seed; /* Deterministic PRNG seed (default 80). */
} mp_tool_scene_create_floating_islands_settings;
/* Spawn a deterministic seeded archipelago of levitating faceted sky-island rocks crowned with glowing crystal shards orbiting a central point at varied elevations in a single atomic transaction (shares instanced mesh for fast GPU path tracing!). */
static inline mp_tool_reply mp_tool_scene_create_floating_islands(mp_scene *scene, mp_tool_scene_create_floating_islands_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_vector(&w, "center", settings.center);
    mp_set_integer(&w, "count", settings.count);
    mp_set_text(&w, "crystalMaterial", settings.crystal_material);
    mp_set_number(&w, "innerRadius", settings.inner_radius);
    mp_set_number(&w, "maxElevation", settings.max_elevation);
    mp_set_number(&w, "minElevation", settings.min_elevation);
    mp_set_text(&w, "namePrefix", settings.name_prefix);
    mp_set_number(&w, "outerRadius", settings.outer_radius);
    mp_set_text(&w, "rockMaterial", settings.rock_material);
    mp_set_integer(&w, "seed", settings.seed);
    return mp_tool(scene, "scene_create_floating_islands", mp_end(&w));
}

/* Return the live MacPoly V8.0 Grand Milestone capability telemetry & scene readiness report (native MCP tool count, 60 built-in 3D Metal shaders, 18 procedural HDRI domes, self-illuminated shader list, live object/material/light/camera counts & bounds). */
static inline mp_tool_reply mp_tool_scene_v8_milestone_report(mp_scene *scene) {
    return mp_tool(scene, "scene_v8_milestone_report", NULL);
}

typedef struct {
    const char *gold_material; /* Material for slot 1 (gilded bronze plaque, medallions & quadriga). */
    mp_number height; /* Total arch height in meters (5.0..22.0, default 9.2). */
    const char *lantern_material; /* Material for slot 2 (warm central portal sconces). */
    const char *name; /* Object name (default TriumphalArch). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *stone_material; /* Material for slot 0 (marble/travertine piers & attic). */
    mp_vector translation; /* World position [x, y, z]. */
    mp_number width; /* Total arch width in meters (6.0..28.0, default 11.5). */
} mp_tool_object_add_triumphal_arch_settings;
/* Create a monumental triple-bay Roman Triumphal Arch (Arch of Constantine / Arc de Triomphe) with engaged Corinthian columns, carved attic inscription & gilded quadriga chariot crown (3 material slots: 0=marble masonry, 1=gilded gold-leaf accents, 2=warm portal sconces). */
static inline mp_tool_reply mp_tool_object_add_triumphal_arch(mp_scene *scene, mp_tool_object_add_triumphal_arch_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "goldMaterial", settings.gold_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "lanternMaterial", settings.lantern_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_triumphal_arch", mp_end(&w));
}

typedef struct {
    mp_number depth; /* Bungalow deck depth in meters (3.8..14.0, default 6.2). */
    const char *glow_material; /* Material for slot 2 (glowing panoramic villa windows). */
    const char *name; /* Object name (default OverwaterBungalow). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *thatch_material; /* Material for slot 1 (woven palm-thatch roof & sun loungers). */
    const char *timber_material; /* Material for slot 0 (teak pilings, deck & cabin walls). */
    mp_vector translation; /* World position [x, y, z]. */
    mp_number width; /* Bungalow deck width in meters (3.4..12.0, default 5.4). */
} mp_tool_object_add_overwater_bungalow_settings;
/* Create a Bora Bora / Maldives crystal-lagoon Overwater Bungalow villa raised on hardwood pilings with cantilevered sun deck, loungers, steep woven palm-thatch hipped roof & glowing warm interior (3 material slots: 0=teak timber, 1=woven palm thatch, 2=warm interior glass). */
static inline mp_tool_reply mp_tool_object_add_overwater_bungalow(mp_scene *scene, mp_tool_object_add_overwater_bungalow_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_text(&w, "glowMaterial", settings.glow_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "thatchMaterial", settings.thatch_material);
    mp_set_text(&w, "timberMaterial", settings.timber_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_overwater_bungalow", mp_end(&w));
}

typedef struct {
    const char *glow_material; /* Optional warm villa window material. */
    mp_integer pairs; /* Number of left/right bungalow pairs along the pier (1..6, default 3). */
    mp_number pier_half_offset; /* Lateral offset of bungalows from pier centerline in meters (default 5.6). */
    mp_number spacing_z; /* Distance along -Z between bungalow pairs in meters (default 8.8). */
    mp_number start_z; /* Starting Z coordinate of the pier (default 6.0). */
    const char *thatch_material; /* Optional woven palm-thatch material. */
    const char *timber_material; /* Optional teak timber material. */
} mp_tool_scene_create_lagoon_resort_pier_settings;
/* Build a Bora Bora crystal-lagoon timber boardwalk pier flanked symmetrically on left and right by instanced Overwater Bungalows facing the turquoise lagoon in a single atomic transaction. */
static inline mp_tool_reply mp_tool_scene_create_lagoon_resort_pier(mp_scene *scene, mp_tool_scene_create_lagoon_resort_pier_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "glowMaterial", settings.glow_material);
    mp_set_integer(&w, "pairs", settings.pairs);
    mp_set_number(&w, "pierHalfOffset", settings.pier_half_offset);
    mp_set_number(&w, "spacingZ", settings.spacing_z);
    mp_set_number(&w, "startZ", settings.start_z);
    mp_set_text(&w, "thatchMaterial", settings.thatch_material);
    mp_set_text(&w, "timberMaterial", settings.timber_material);
    return mp_tool(scene, "scene_create_lagoon_resort_pier", mp_end(&w));
}

/* Audit scene lighting energy, key-to-ambient contrast ratio, shadow-casting light count, emissive surface count, HDRI exposure & tone-mapping configuration, returning actionable cinema lighting recommendations. */
static inline mp_tool_reply mp_tool_scene_analyze_lighting_contrast(mp_scene *scene) {
    return mp_tool(scene, "scene_analyze_lighting_contrast", NULL);
}

typedef struct {
    mp_number depth; /* Palace depth in meters (5.5..20.0, default 9.5). */
    const char *dome_material; /* Material for slot 1 (ribbed turquoise melon dome & glazed friezes). */
    const char *glow_material; /* Material for slot 3 (warm sanctuary arched portals & lantern windows). */
    const char *gold_material; /* Material for slot 2 (24k gilded finials, balconies & crests). */
    mp_number height; /* Palace overall height in meters (7.5..24.0, default 12.5). */
    const char *masonry_material; /* Material for slot 0 (stone masonry, plinth & minarets). */
    const char *name; /* Object name (default OrientalPalace). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World position [x, y, z]. */
    mp_number width; /* Palace width in meters (8.0..28.0, default 14.0). */
} mp_tool_object_add_oriental_palace_settings;
/* Create a monumental Samarkand / Isfahan Timurid Oriental Iwan Palace Pavilion with soaring pishtaq archway, ribbed turquoise melon dome, twin corner tiled minarets & glowing sanctuary alcoves (4 material slots: 0=limestone masonry, 1=turquoise dome & tile, 2=gilded finials/trim, 3=warm glowing arch interiors). */
static inline mp_tool_reply mp_tool_object_add_oriental_palace(mp_scene *scene, mp_tool_object_add_oriental_palace_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_text(&w, "domeMaterial", settings.dome_material);
    mp_set_text(&w, "glowMaterial", settings.glow_material);
    mp_set_text(&w, "goldMaterial", settings.gold_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "masonryMaterial", settings.masonry_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_oriental_palace", mp_end(&w));
}

typedef struct {
    const char *cap_material; /* Material for slot 1 (domed canopy cap). */
    mp_number cap_radius; /* Canopy umbrella cap radius in meters (0.8..7.5, default 2.4). */
    const char *glow_material; /* Material for slot 2 (luminous gills & glowing spore nodules). */
    mp_number height; /* Tree height in meters (1.6..16.0, default 5.4). */
    const char *name; /* Object name (default BiolumMushroomTree). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *stalk_material; /* Material for slot 0 (flared organic stalk & roots). */
    mp_vector translation; /* World position [x, y, z]. */
} mp_tool_object_add_fantasy_mushroom_tree_settings;
/* Create a sculpted giant bioluminescent canopy mushroom tree with flared buttress roots, organic S-curved stalk, domed umbrella cap, luminous gills, glowing spore studs & companion baby mushrooms (3 material slots: 0=stalk/roots, 1=canopy cap, 2=luminous gills & spore beads). */
static inline mp_tool_reply mp_tool_object_add_fantasy_mushroom_tree(mp_scene *scene, mp_tool_object_add_fantasy_mushroom_tree_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "capMaterial", settings.cap_material);
    mp_set_number(&w, "capRadius", settings.cap_radius);
    mp_set_text(&w, "glowMaterial", settings.glow_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "stalkMaterial", settings.stalk_material);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_fantasy_mushroom_tree", mp_end(&w));
}

typedef struct {
    mp_vector end; /* Required. End anchor [x, y, z] in meters (required). */
    mp_vector start; /* Required. Start anchor [x, y, z] in meters (required). */
    mp_flag add_point_lights; /* Add subtle warm point lights along the garland (default true). */
    mp_integer lantern_count; /* Number of glowing hanging lanterns along the catenary (2..24, default 9). */
    const char *lantern_material; /* Optional glowing emissive lantern material. */
    mp_number lantern_radius; /* Lantern globe radius in meters (0.06..0.6, default 0.18). */
    const char *name_prefix; /* Prefix for garland objects (default LanternGarland). */
    mp_number sag; /* Midpoint catenary drop sag in meters (0.0..6.0, default 1.1). */
} mp_tool_scene_create_lantern_garland_settings;
/* String a catenary festoon lantern garland between two 3D world anchor points with configurable sag, glowing lantern count, optional warm point lights & shared instanced lantern geometry in a single atomic transaction. */
static inline mp_tool_reply mp_tool_scene_create_lantern_garland(mp_scene *scene, mp_tool_scene_create_lantern_garland_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_vector(&w, "end", settings.end);
    mp_set_vector(&w, "start", settings.start);
    mp_set_flag(&w, "addPointLights", settings.add_point_lights);
    mp_set_integer(&w, "lanternCount", settings.lantern_count);
    mp_set_text(&w, "lanternMaterial", settings.lantern_material);
    mp_set_number(&w, "lanternRadius", settings.lantern_radius);
    mp_set_text(&w, "namePrefix", settings.name_prefix);
    mp_set_number(&w, "sag", settings.sag);
    return mp_tool(scene, "scene_create_lantern_garland", mp_end(&w));
}

typedef struct {
    const char *path; /* Required. Absolute or workspace-relative output JSON path (required). */
    mp_number elevation_degrees; /* Camera elevation angle in degrees above horizon (5..70, default 22). */
    mp_integer frame_count; /* Number of evenly spaced orbit angles (4..72, default 24). */
} mp_tool_scene_export_turntable_frames_manifest_settings;
/* Export a deterministic multi-angle 360-degree turntable orbit camera manifest JSON (positions, targets, lens FOV, bounds & studio metadata) for WebGL, VisionOS, or automated batch rendering pipelines. */
static inline mp_tool_reply mp_tool_scene_export_turntable_frames_manifest(mp_scene *scene, mp_tool_scene_export_turntable_frames_manifest_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "path", settings.path);
    mp_set_number(&w, "elevationDegrees", settings.elevation_degrees);
    mp_set_integer(&w, "frameCount", settings.frame_count);
    return mp_tool(scene, "scene_export_turntable_frames_manifest", mp_end(&w));
}

typedef struct {
    const char *accent_material; /* Material for slot 2 (crimson/turquoise frieze accents). */
    mp_number base_width; /* Mandala base width in meters (4.5..24.0, default 9.5). */
    const char *glow_material; /* Material for slot 3 (warm butter-lamp niches). */
    const char *gold_material; /* Material for slot 1 (gilded Harmika, 13-step spire & finial). */
    mp_number height; /* Overall stupa height in meters (5.5..26.0, default 11.8). */
    const char *masonry_material; /* Material for slot 0 (whitewashed mandala & Anda dome). */
    const char *name; /* Object name (default HimalayanStupa). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_vector translation; /* World position [x, y, z]. */
} mp_tool_object_add_himalayan_stupa_settings;
/* Create a monumental Nepalese / Tibetan Boudhanath Himalayan Stupa with 3-tier mandala plinth, smooth hemispherical Anda dome, gilded square Harmika tower, 13-stepped golden spire & butter-lamp niches (4 material slots: 0=whitewashed dome/plinth, 1=gilded mandala gold, 2=crimson/turquoise trim, 3=warm butter-lamp glow). */
static inline mp_tool_reply mp_tool_object_add_himalayan_stupa(mp_scene *scene, mp_tool_object_add_himalayan_stupa_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "accentMaterial", settings.accent_material);
    mp_set_number(&w, "baseWidth", settings.base_width);
    mp_set_text(&w, "glowMaterial", settings.glow_material);
    mp_set_text(&w, "goldMaterial", settings.gold_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "masonryMaterial", settings.masonry_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_himalayan_stupa", mp_end(&w));
}

typedef struct {
    const char *glass_material; /* Material for slot 2 (panoramic bay window glass). */
    const char *glow_material; /* Material for slot 3 (warm cabin interior glow). */
    mp_number height; /* Cabin body height in meters (1.8..4.5, default 2.5). */
    const char *hull_material; /* Material for slot 0 (painted alpine aluminum hull). */
    mp_number length; /* Cabin length in meters (2.2..8.0, default 3.6). */
    const char *name; /* Object name (default AlpineCableCar). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *steel_material; /* Material for slot 1 (brushed steel hanger arm & pulleys). */
    mp_vector translation; /* World position [x, y, z]. */
    mp_number width; /* Cabin width in meters (1.6..5.0, default 2.4). */
} mp_tool_object_add_alpine_cable_car_settings;
/* Create an iconic Swiss / Matterhorn Panoramic Aerial Gondola Cable Car cabin with curved aluminum hull, panoramic bay windows, steel swan-neck hanger mast, twin cable pulley carriage & warm glowing cabin interior (4 material slots: 0=painted hull, 1=brushed steel hanger/carriage, 2=panoramic glass, 3=warm cabin interior). */
static inline mp_tool_reply mp_tool_object_add_alpine_cable_car(mp_scene *scene, mp_tool_object_add_alpine_cable_car_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "glassMaterial", settings.glass_material);
    mp_set_text(&w, "glowMaterial", settings.glow_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "hullMaterial", settings.hull_material);
    mp_set_number(&w, "length", settings.length);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "steelMaterial", settings.steel_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_alpine_cable_car", mp_end(&w));
}

typedef struct {
    mp_vector apex; /* Required. Central high spire anchor [x, y, z] in meters (required). */
    mp_number anchor_y; /* Height of outer anchor points in meters (default 1.8). */
    mp_integer flags_per_strand; /* Number of prayer flags per strand (4..18, default 10). */
    const char *name_prefix; /* Prefix for prayer flag objects (default PrayerFlags). */
    mp_number radius; /* Horizontal radial span to outer anchors in meters (3.0..28.0, default 10.5). */
    mp_number sag; /* Catenary drop sag per strand in meters (default 1.2). */
    mp_integer strand_count; /* Number of radiating flag strands (3..12, default 6). */
} mp_tool_scene_create_prayer_flag_canopy_settings;
/* String a radiating multi-strand Tibetan / Himalayan 5-element Prayer Flag Canopy (Blue, White, Red, Green, Yellow) fanning gracefully from a central high apex down to surrounding radial anchors in a single atomic transaction. */
static inline mp_tool_reply mp_tool_scene_create_prayer_flag_canopy(mp_scene *scene, mp_tool_scene_create_prayer_flag_canopy_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_vector(&w, "apex", settings.apex);
    mp_set_number(&w, "anchorY", settings.anchor_y);
    mp_set_integer(&w, "flagsPerStrand", settings.flags_per_strand);
    mp_set_text(&w, "namePrefix", settings.name_prefix);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_number(&w, "sag", settings.sag);
    mp_set_integer(&w, "strandCount", settings.strand_count);
    return mp_tool(scene, "scene_create_prayer_flag_canopy", mp_end(&w));
}

typedef struct {
    const char *output_path; /* Required. Destination .html file path (required). */
    mp_integer height; /* Embedded render height in px (240..1080, default 720). */
    mp_integer spp; /* Path tracer samples per pixel (4..128, default 48). */
    const char *title; /* Optional hero title displayed on the portfolio page. */
    const char *usdz_filename; /* Optional companion .usdz filename for Apple Quick Look AR button. */
    mp_integer width; /* Embedded render width in px (320..1920, default 1280). */
} mp_tool_scene_export_studio_portfolio_html_settings;
/* Export a self-contained Apple-styled interactive HTML5 Studio Portfolio Page (.html) with an embedded base64 Hardware Path-Traced beauty render, scene geometry/material/shader/HDRI telemetry cards, and optional Apple Quick Look USDZ AR link. */
static inline mp_tool_reply mp_tool_scene_export_studio_portfolio_html(mp_scene *scene, mp_tool_scene_export_studio_portfolio_html_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_integer(&w, "height", settings.height);
    mp_set_integer(&w, "spp", settings.spp);
    mp_set_text(&w, "title", settings.title);
    mp_set_text(&w, "usdzFilename", settings.usdz_filename);
    mp_set_integer(&w, "width", settings.width);
    return mp_tool(scene, "scene_export_studio_portfolio_html", mp_end(&w));
}

typedef struct {
    mp_number depth; /* Conservatory depth in meters (6.0..18.0, default 9.0). */
    const char *glass_material; /* Material for slot 2 (crystal skylight glazing). */
    const char *glow_material; /* Material for slot 3 (warm glowing botanical interior). */
    mp_number height; /* Overall height in meters (7.0..20.0, default 11.5). */
    const char *iron_material; /* Material for slot 1 (blackened Victorian wrought iron). */
    const char *name; /* Object name (default VictorianConservatory). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    const char *stone_material; /* Material for slot 0 (limestone plinth & dwarf walls). */
    mp_vector translation; /* World position [x, y, z]. */
    mp_number width; /* Conservatory width in meters (10.0..32.0, default 18.0). */
} mp_tool_object_add_victorian_conservatory_settings;
/* Create a monumental Kew Gardens / Crystal Palace Victorian Iron-and-Glass Botanical Conservatory Pavilion with carved limestone dwarf walls, arched wrought-iron rib trusses, central glazed cupola dome, portico & glowing warm botanical interior (4 material slots: 0=stone walls/plinth, 1=wrought iron trusses, 2=crystal conservatory glass, 3=warm interior glow). */
static inline mp_tool_reply mp_tool_object_add_victorian_conservatory(mp_scene *scene, mp_tool_object_add_victorian_conservatory_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "depth", settings.depth);
    mp_set_text(&w, "glassMaterial", settings.glass_material);
    mp_set_text(&w, "glowMaterial", settings.glow_material);
    mp_set_number(&w, "height", settings.height);
    mp_set_text(&w, "ironMaterial", settings.iron_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_text(&w, "stoneMaterial", settings.stone_material);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_number(&w, "width", settings.width);
    return mp_tool(scene, "object_add_victorian_conservatory", mp_end(&w));
}

typedef struct {
    const char *bell_material; /* Material for slot 0 (bioluminescent translucent bell). */
    mp_number bell_radius; /* Bell dome radius in meters (0.35..4.0, default 1.15). */
    const char *margin_material; /* Material for slot 1 (glowing margin ring & oral hood). */
    const char *name; /* Object name (default BiolumJellyfish). */
    mp_vector rotation_degrees; /* Euler XYZ rotation in degrees. */
    mp_vector scale; /* Scale [x, y, z]. */
    mp_number tentacle_length; /* Trailing tentacle length in meters (0.8..9.0, default 3.2). */
    const char *tentacle_material; /* Material for slot 2 (waving trailing tentacles). */
    mp_vector translation; /* World position [x, y, z]. */
} mp_tool_object_add_deep_sea_jellyfish_settings;
/* Create a sculpted Bioluminescent Abyssal Moon-Jellyfish with scalloped translucent bell dome, luminous radial margin ring, 4 billowing oral arms & 8 waving S-curved trailing tentacles (3 material slots: 0=bell dome, 1=luminous margin & oral arms, 2=trailing tentacles). */
static inline mp_tool_reply mp_tool_object_add_deep_sea_jellyfish(mp_scene *scene, mp_tool_object_add_deep_sea_jellyfish_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "bellMaterial", settings.bell_material);
    mp_set_number(&w, "bellRadius", settings.bell_radius);
    mp_set_text(&w, "marginMaterial", settings.margin_material);
    mp_set_text(&w, "name", settings.name);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_number(&w, "tentacleLength", settings.tentacle_length);
    mp_set_text(&w, "tentacleMaterial", settings.tentacle_material);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_deep_sea_jellyfish", mp_end(&w));
}

typedef struct {
    mp_number ceiling_y; /* Ceiling anchor Y height in meters (default 6.8). */
    mp_integer count; /* Number of hanging planters in the row (2..12, default 6). */
    const char *foliage_material; /* Optional lush moss/foliage material. */
    const char *iron_material; /* Optional wrought-iron basket/rod material. */
    const char *name_prefix; /* Prefix for planter objects (default HangingPlanter). */
    mp_number span_x; /* Total horizontal X span in meters (default 14.0). */
    mp_number z_position; /* World Z coordinate of the row (default -5.0). */
} mp_tool_scene_create_hanging_botanical_planters_settings;
/* Create a symmetrical row of Victorian wrought-iron hanging botanical planters with suspension rods, sculptural foliage canopies & warm Edison glow bulbs in a single atomic transaction. */
static inline mp_tool_reply mp_tool_scene_create_hanging_botanical_planters(mp_scene *scene, mp_tool_scene_create_hanging_botanical_planters_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "ceilingY", settings.ceiling_y);
    mp_set_integer(&w, "count", settings.count);
    mp_set_text(&w, "foliageMaterial", settings.foliage_material);
    mp_set_text(&w, "ironMaterial", settings.iron_material);
    mp_set_text(&w, "namePrefix", settings.name_prefix);
    mp_set_number(&w, "spanX", settings.span_x);
    mp_set_number(&w, "zPosition", settings.z_position);
    return mp_tool(scene, "scene_create_hanging_botanical_planters", mp_end(&w));
}

typedef struct {
    const char *output_path; /* Required. Destination 2x2 PNG file path (required). */
    mp_integer spp; /* Path tracer samples per pixel per tile (4..64, default 24). */
    mp_integer tile_height; /* Height per quadrant tile in px (90..540, default 270). */
    mp_integer tile_width; /* Width per quadrant tile in px (160..960, default 480). */
} mp_tool_scene_export_lookboard_contact_sheet_settings;
/* Render a 2x2 Cinema Film Look A/B/C/D Contact Sheet PNG comparing Kodak 2383 (TL), Fuji Velvia 50 (TR), Golden Hour (BL), and Moonlight Teal (BR) under AgX tone mapping in a single call. */
static inline mp_tool_reply mp_tool_scene_export_lookboard_contact_sheet(mp_scene *scene, mp_tool_scene_export_lookboard_contact_sheet_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_integer(&w, "spp", settings.spp);
    mp_set_integer(&w, "tileHeight", settings.tile_height);
    mp_set_integer(&w, "tileWidth", settings.tile_width);
    return mp_tool(scene, "scene_export_lookboard_contact_sheet", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Target mesh object name or UUID. */
    mp_integers face_i_ds; /* Optional list of face IDs; omit or empty to poke all faces. */
    mp_number offset; /* Normal spike offset in meters (default 0.0). */
} mp_tool_mesh_poke_faces_settings;
/* Blender-parity Poke Faces: inserts a center vertex at each target face centroid (optionally offset along face normal) and fans triangles to boundary edges. */
static inline mp_tool_reply mp_tool_mesh_poke_faces(mp_scene *scene, mp_tool_mesh_poke_faces_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_integers(&w, "faceIDs", settings.face_i_ds);
    mp_set_number(&w, "offset", settings.offset);
    return mp_tool(scene, "mesh_poke_faces", mp_end(&w));
}

typedef struct {
    mp_number distance; /* Required. Displacement distance along vertex normals in meters (+ fattens, - shrinks). */
    const char *object; /* Required. Target mesh object name or UUID. */
    mp_integers vertex_i_ds; /* Optional list of vertex IDs; omit to affect all vertices. */
} mp_tool_mesh_shrink_fatten_settings;
/* Blender-parity Shrink/Fatten (Alt+S): displaces target vertices along their smooth vertex normals. */
static inline mp_tool_reply mp_tool_mesh_shrink_fatten(mp_scene *scene, mp_tool_mesh_shrink_fatten_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_number(&w, "distance", settings.distance);
    mp_set_text(&w, "object", settings.object);
    mp_set_integers(&w, "vertexIDs", settings.vertex_i_ds);
    return mp_tool(scene, "mesh_shrink_fatten", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Target mesh object name or UUID. */
    mp_number factor; /* Smoothing blend factor 0..1 (default 0.5). */
    mp_integer iterations; /* Iteration count 1..64 (default 4). */
    mp_integers vertex_i_ds; /* Optional list of vertex IDs; omit to smooth all vertices. */
} mp_tool_mesh_smooth_vertices_settings;
/* Blender-parity Laplacian Smooth Vertices: relaxes target vertices toward neighbor averages. */
static inline mp_tool_reply mp_tool_mesh_smooth_vertices(mp_scene *scene, mp_tool_mesh_smooth_vertices_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_number(&w, "factor", settings.factor);
    mp_set_integer(&w, "iterations", settings.iterations);
    mp_set_integers(&w, "vertexIDs", settings.vertex_i_ds);
    return mp_tool(scene, "mesh_smooth_vertices", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Target mesh object name or UUID. */
    mp_vector center; /* Optional sphere center in local coordinates. */
    mp_number factor; /* Blend factor 0..1 (default 1.0). */
    mp_number radius; /* Optional explicit sphere radius in meters. */
    mp_integers vertex_i_ds; /* Optional list of vertex IDs; omit to morph all vertices. */
} mp_tool_mesh_to_sphere_settings;
/* Blender-parity To Sphere / Circularize (Shift+Alt+S): morphs target vertices smoothly toward a sphere of best-fit or explicit radius. */
static inline mp_tool_reply mp_tool_mesh_to_sphere(mp_scene *scene, mp_tool_mesh_to_sphere_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_vector(&w, "center", settings.center);
    mp_set_number(&w, "factor", settings.factor);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_integers(&w, "vertexIDs", settings.vertex_i_ds);
    return mp_tool(scene, "mesh_to_sphere", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Target mesh object name or UUID. */
    const char *axis; /* Symmetry axis: 'x', 'y', or 'z' (default 'x'). One of: x, y, z. */
    mp_flag positive_to_negative; /* If true copies +axis to -axis; if false copies -axis to +axis (default true). */
    mp_number weld_tolerance; /* Center seam weld tolerance in meters (default 0.0001). */
} mp_tool_mesh_symmetrize_settings;
/* Blender-parity Symmetrize: bisects along an axis plane, keeps the chosen half, mirrors it, and welds center seam vertices. */
static inline mp_tool_reply mp_tool_mesh_symmetrize(mp_scene *scene, mp_tool_mesh_symmetrize_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "axis", settings.axis);
    mp_set_flag(&w, "positiveToNegative", settings.positive_to_negative);
    mp_set_number(&w, "weldTolerance", settings.weld_tolerance);
    return mp_tool(scene, "mesh_symmetrize", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Target mesh object name or UUID. */
    mp_integer cuts; /* Number of interior edge cuts 1..4 (default 1). */
    mp_integers face_i_ds; /* Optional list of face IDs; omit to subdivide all faces. */
} mp_tool_mesh_subdivide_faces_settings;
/* Blender-parity Local Subdivide Faces: splits target quad/tri/ngon faces into finer grids while preserving UVs and material slots. */
static inline mp_tool_reply mp_tool_mesh_subdivide_faces(mp_scene *scene, mp_tool_mesh_subdivide_faces_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "cuts", settings.cuts);
    mp_set_integers(&w, "faceIDs", settings.face_i_ds);
    return mp_tool(scene, "mesh_subdivide_faces", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Target mesh object name or UUID. */
    mp_vector center; /* Local-space center point used to find seed vertex if vertexIDs is omitted (default [0,0,0]). */
    const char *falloff; /* Falloff curve: smooth, linear, sphere, sharp (default smooth). One of: smooth, linear, sphere, sharp. */
    mp_number radius; /* Proportional falloff radius in meters (default 1.0). */
    mp_vector rotation_degrees; /* Local-space Euler rotation delta [rx, ry, rz] in degrees. */
    mp_vector scale; /* Local-space scale multiplier [sx, sy, sz]. */
    mp_vector translation; /* Local-space translation delta [dx, dy, dz]. */
    mp_integers vertex_i_ds; /* Optional seed vertex IDs; if omitted uses nearest vertex to 'center'. */
} mp_tool_mesh_proportional_transform_settings;
/* Blender-parity Proportional Editing (O): transforms selected or spatially matched vertices with smooth/sphere/linear/sharp soft-selection falloff. */
static inline mp_tool_reply mp_tool_mesh_proportional_transform(mp_scene *scene, mp_tool_mesh_proportional_transform_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_vector(&w, "center", settings.center);
    mp_set_text(&w, "falloff", settings.falloff);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_vector(&w, "rotationDegrees", settings.rotation_degrees);
    mp_set_vector(&w, "scale", settings.scale);
    mp_set_vector(&w, "translation", settings.translation);
    mp_set_integers(&w, "vertexIDs", settings.vertex_i_ds);
    return mp_tool(scene, "mesh_proportional_transform", mp_end(&w));
}

typedef struct {
    const char *kind; /* Required. Constraint kind. One of: childOf, trackTo, copyLocation, copyRotation, copyScale, limitLocation, limitRotation, orbitAround. */
    const char *object; /* Required. Constrained object name or UUID. */
    const char *constraint_id; /* Edit the specified Child Of instead of adding one. */
    mp_flag enabled; /* Enable or mute Child Of. */
    mp_integer frame; /* Set Inverse at this frame of the active clip (default 0). */
    mp_number influence; /* Constraint blend influence 0..1 (default 1.0). */
    const char *inverse; /* Child Of inverse operation. Defaults to set on creation and keep on edit. One of: set, keep, clear. */
    mp_vector max; /* Maximum [x,y,z] clamp for limitLocation/limitRotation. */
    mp_vector min; /* Minimum [x,y,z] clamp for limitLocation/limitRotation. */
    mp_vector offset; /* World offset [x,y,z] for copyLocation. */
    mp_number phase_degrees; /* Initial orbit angle phase in degrees (default 0.0). */
    mp_number radius; /* Orbit radius in meters for orbitAround (default 3.0). */
    mp_number speed_degrees_per_second; /* Angular velocity in deg/s for orbitAround (default 45.0). */
    const char *target_bone; /* Bone name or UUID. trackTo, orbitAround and the copy kinds follow this bone of the character targetObject, instead of the object itself. To hold an object with a bone, use object_attach_to_bone. */
    const char *target_object; /* Target name or UUID, required for a new Child Of. */
    const char *track_axis; /* Aim axis for trackTo: -Z (default for cameras/lights), +Z, +X, -X, +Y, -Y. One of: -Z, +Z, +X, -X, +Y, -Y. */
    const char *up_axis; /* Up axis for trackTo or orbit axis for orbitAround: x, y, z (default y). One of: x, y, z. */
    mp_flag use_x; /* Follow the target on X (default true). */
    mp_flag use_y; /* Follow the target on Y (default true). */
    mp_flag use_z; /* Follow the target on Z (default true). */
} mp_tool_constraint_add_settings;
/* Add an object constraint, or edit an existing Child Of by constraintID. Names in the app: trackTo is Aim At, copyLocation is Match Position, copyRotation is Match Rotation, copyScale is Match Scale, childOf is Carried By, limitLocation is Limit Position. For distances, ground and linked movements use object_rule_set. */
static inline mp_tool_reply mp_tool_constraint_add(mp_scene *scene, mp_tool_constraint_add_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "kind", settings.kind);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "constraintID", settings.constraint_id);
    mp_set_flag(&w, "enabled", settings.enabled);
    mp_set_integer(&w, "frame", settings.frame);
    mp_set_number(&w, "influence", settings.influence);
    mp_set_text(&w, "inverse", settings.inverse);
    mp_set_vector(&w, "max", settings.max);
    mp_set_vector(&w, "min", settings.min);
    mp_set_vector(&w, "offset", settings.offset);
    mp_set_number(&w, "phaseDegrees", settings.phase_degrees);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_number(&w, "speedDegreesPerSecond", settings.speed_degrees_per_second);
    mp_set_text(&w, "targetBone", settings.target_bone);
    mp_set_text(&w, "targetObject", settings.target_object);
    mp_set_text(&w, "trackAxis", settings.track_axis);
    mp_set_text(&w, "upAxis", settings.up_axis);
    mp_set_flag(&w, "useX", settings.use_x);
    mp_set_flag(&w, "useY", settings.use_y);
    mp_set_flag(&w, "useZ", settings.use_z);
    return mp_tool(scene, "constraint_add", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Object name or UUID. */
} mp_tool_constraint_list_settings;
/* List the constraints and rules of an object, with their settings. */
static inline mp_tool_reply mp_tool_constraint_list(mp_scene *scene, mp_tool_constraint_list_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    return mp_tool(scene, "constraint_list", mp_end(&w));
}

typedef struct {
    const char *constraint_id; /* Required. Constraint UUID to remove. */
    const char *object; /* Required. Object name or UUID. */
} mp_tool_constraint_remove_settings;
/* Remove an Object Constraint from an object by constraint UUID. */
static inline mp_tool_reply mp_tool_constraint_remove(mp_scene *scene, mp_tool_constraint_remove_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "constraintID", settings.constraint_id);
    mp_set_text(&w, "object", settings.object);
    return mp_tool(scene, "constraint_remove", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Animated object name or UUID. */
    const char *preset; /* Required. Easing preset. One of: step, linear, easeInOut, easeIn, easeOut, overshoot. */
    const char *clip; /* Optional clip name or UUID (defaults to active clip). */
    const char *property; /* Channel property: translation, rotation, scale, lightIntensity, cameraFocalLength (default translation). */
} mp_tool_fcurve_apply_easing_settings;
/* Apply a Blender-parity F-Curve easing preset (step, linear, easeInOut, easeIn, easeOut, overshoot) across keyframes of an animation track. */
static inline mp_tool_reply mp_tool_fcurve_apply_easing(mp_scene *scene, mp_tool_fcurve_apply_easing_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "preset", settings.preset);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_text(&w, "property", settings.property);
    return mp_tool(scene, "fcurve_apply_easing", mp_end(&w));
}

typedef struct {
    const char *extrapolation; /* Required. Extrapolation mode. One of: constant, cycle, pingPong. */
    const char *object; /* Required. Animated object name or UUID. */
    const char *clip; /* Optional clip name or UUID (defaults to active clip). */
    const char *property; /* Channel property: translation, rotation, scale, lightIntensity, cameraFocalLength (default translation). */
} mp_tool_fcurve_set_extrapolation_settings;
/* Set F-Curve extrapolation mode (constant, cycle, pingPong) on an animation track. */
static inline mp_tool_reply mp_tool_fcurve_set_extrapolation(mp_scene *scene, mp_tool_fcurve_set_extrapolation_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "extrapolation", settings.extrapolation);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_text(&w, "property", settings.property);
    return mp_tool(scene, "fcurve_set_extrapolation", mp_end(&w));
}

typedef struct {
    mp_vectors control_points; /* Required. Array of at least 2 3D control points [[x,y,z], ...]. */
    mp_number bevel_radius; /* Tube bevel radius in meters (default 0.08). */
    mp_flag cyclic; /* Close spline into a smooth continuous loop (default false). */
    const char *material; /* Optional material name or UUID. */
    const char *name; /* Object name (default SplineCurve). */
    mp_integer profile_sides; /* Cross-section sides 3..32 (default 12). */
    mp_integer subdivisions_per_segment; /* Smoothness subdivisions per control segment 2..32 (default 10). */
    mp_number taper_end; /* End radius scale factor (default 1.0). */
    mp_number taper_start; /* Start radius scale factor (default 1.0). */
    mp_vector translation; /* Optional world position [x,y,z]. */
} mp_tool_object_add_spline_curve_settings;
/* Create a smooth 3D Catmull-Rom / Bezier spline tube object with watertight Bishop frames, bevel radius, cyclic closed loop, and optional start/end taper. */
static inline mp_tool_reply mp_tool_object_add_spline_curve(mp_scene *scene, mp_tool_object_add_spline_curve_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_vectors(&w, "controlPoints", settings.control_points);
    mp_set_number(&w, "bevelRadius", settings.bevel_radius);
    mp_set_flag(&w, "cyclic", settings.cyclic);
    mp_set_text(&w, "material", settings.material);
    mp_set_text(&w, "name", settings.name);
    mp_set_integer(&w, "profileSides", settings.profile_sides);
    mp_set_integer(&w, "subdivisionsPerSegment", settings.subdivisions_per_segment);
    mp_set_number(&w, "taperEnd", settings.taper_end);
    mp_set_number(&w, "taperStart", settings.taper_start);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "object_add_spline_curve", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Host mesh object name or UUID. */
    mp_integer count; /* Strand count 4..2500 (default 320). */
    mp_number curl; /* Organic wave/curl amplitude (default 0.14). */
    mp_number gravity; /* Downward gravity droop strength (default 0.28). */
    mp_flag keep_base; /* Keep host emitter surface visible underneath strands (default true). */
    mp_number length; /* Strand length in meters (default 0.45). */
    mp_number root_radius; /* Base radius of each strand in meters (default 0.025). */
    mp_integer seed; /* Deterministic random seed (default 42). */
    mp_integer segments; /* Segments per strand 2..8 (default 4). */
} mp_tool_object_add_hair_fur_settings;
/* Attach a live non-destructive Procedural Hair / Fur / Grass Strand Grooming modifier (#14) to any mesh object. */
static inline mp_tool_reply mp_tool_object_add_hair_fur(mp_scene *scene, mp_tool_object_add_hair_fur_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "count", settings.count);
    mp_set_number(&w, "curl", settings.curl);
    mp_set_number(&w, "gravity", settings.gravity);
    mp_set_flag(&w, "keepBase", settings.keep_base);
    mp_set_number(&w, "length", settings.length);
    mp_set_number(&w, "rootRadius", settings.root_radius);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_integer(&w, "segments", settings.segments);
    return mp_tool(scene, "object_add_hair_fur", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Emitter mesh object name or UUID. */
    mp_integer count; /* Particle count 4..1200 (default 180). */
    mp_number gravity; /* Vertical gravity acceleration m/s^2 (default -9.8). */
    mp_flag keep_base; /* Keep emitter base geometry visible (default false). */
    mp_number lifetime; /* Particle lifetime in seconds (default 2.4). */
    mp_number particle_size; /* Particle radius in meters (default 0.09). */
    const char *preset; /* Particle physics preset. One of: fountain, sparks, snow, embers, fireflies. */
    mp_integer seed; /* Deterministic random seed (default 101). */
    mp_number speed; /* Initial emission velocity in m/s (default 3.4). */
    mp_number spread_degrees; /* Emission cone half-angle in degrees (default 28). */
} mp_tool_object_add_particle_emitter_settings;
/* Attach a Particle Loop modifier: a ready-made loop (fountain, sparks, snow, embers, fireflies) that ignores forces, wind and obstacles. For particles that react to the scene use object_particles. */
static inline mp_tool_reply mp_tool_object_add_particle_emitter(mp_scene *scene, mp_tool_object_add_particle_emitter_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "count", settings.count);
    mp_set_number(&w, "gravity", settings.gravity);
    mp_set_flag(&w, "keepBase", settings.keep_base);
    mp_set_number(&w, "lifetime", settings.lifetime);
    mp_set_number(&w, "particleSize", settings.particle_size);
    mp_set_text(&w, "preset", settings.preset);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_number(&w, "speed", settings.speed);
    mp_set_number(&w, "spreadDegrees", settings.spread_degrees);
    return mp_tool(scene, "object_add_particle_emitter", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Object or camera name or UUID. */
    mp_flag align_to_tangent; /* Align object -Z forward along spline tangent (default true). */
    mp_vectors control_points; /* Array of 3D path control points. */
    const char *curve_object; /* Follow a live editable curve by name or UUID. Supply either this or controlPoints. */
    mp_flag cyclic; /* Loop path continuously (default true). */
    mp_number phase; /* Starting normalized path offset 0..1 (default 0.0). */
    mp_number speed; /* Normalized path speed in loops per second (default 0.25). */
} mp_tool_constraint_add_follow_path_settings;
/* Attach a live editable curve or Catmull-Rom spline constraint to any camera, light, or mesh object. */
static inline mp_tool_reply mp_tool_constraint_add_follow_path(mp_scene *scene, mp_tool_constraint_add_follow_path_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_flag(&w, "alignToTangent", settings.align_to_tangent);
    mp_set_vectors(&w, "controlPoints", settings.control_points);
    mp_set_text(&w, "curveObject", settings.curve_object);
    mp_set_flag(&w, "cyclic", settings.cyclic);
    mp_set_number(&w, "phase", settings.phase);
    mp_set_number(&w, "speed", settings.speed);
    return mp_tool(scene, "constraint_add_follow_path", mp_end(&w));
}

typedef struct {
    const char *filter; /* Required. Sculpt filter kind. One of: smooth, inflate, sharpen, relax, surfaceNoise. */
    const char *object; /* Required. Target mesh object name or UUID. */
    mp_integer iterations; /* Filter iterations 1..24 (default 2). */
    mp_integer seed; /* Noise seed for surfaceNoise (default 17). */
    mp_number strength; /* Filter strength (default 0.25; negative deflates for inflate). */
} mp_tool_mesh_sculpt_filter_settings;
/* Apply a Blender-parity Global Sculpt Mesh Filter (smooth, inflate, sharpen, relax, surfaceNoise) respecting per-vertex masks. */
static inline mp_tool_reply mp_tool_mesh_sculpt_filter(mp_scene *scene, mp_tool_mesh_sculpt_filter_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "filter", settings.filter);
    mp_set_text(&w, "object", settings.object);
    mp_set_integer(&w, "iterations", settings.iterations);
    mp_set_integer(&w, "seed", settings.seed);
    mp_set_number(&w, "strength", settings.strength);
    return mp_tool(scene, "mesh_sculpt_filter", mp_end(&w));
}

typedef struct {
    const char *brush; /* Required. One of 14 Pro Sculpt Brushes. One of: draw, smooth, grab, inflate, mask, crease, pinch, clayStrips, flatten, snakeHook, twist, elasticGrab, scrape, clothFold. */
    const char *object; /* Required. Target mesh object name or UUID. */
    mp_vectors points; /* Required. Stroke path points in world space. */
    mp_flag invert; /* Invert brush direction (default false). */
    const char *radial_axis; /* Radial symmetry axis: x, y, z (default y). One of: x, y, z. */
    mp_integer radial_count; /* N-fold radial symmetry copies 1..16 (default 8). */
    mp_number radius; /* Brush radius in meters (default 0.35). */
    mp_number strength; /* Brush strength 0.05..1.0 (default 0.65). */
} mp_tool_sculpt_radial_mandala_settings;
/* Apply an N-fold Radial Symmetry sculpted stroke pattern using the earlier 14 sculpt brushes (draw, smooth, grab, inflate, mask, crease, pinch, clayStrips, flatten, snakeHook, twist, elasticGrab, scrape, clothFold). */
static inline mp_tool_reply mp_tool_sculpt_radial_mandala(mp_scene *scene, mp_tool_sculpt_radial_mandala_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "brush", settings.brush);
    mp_set_text(&w, "object", settings.object);
    mp_set_vectors(&w, "points", settings.points);
    mp_set_flag(&w, "invert", settings.invert);
    mp_set_text(&w, "radialAxis", settings.radial_axis);
    mp_set_integer(&w, "radialCount", settings.radial_count);
    mp_set_number(&w, "radius", settings.radius);
    mp_set_number(&w, "strength", settings.strength);
    return mp_tool(scene, "sculpt_radial_mandala", mp_end(&w));
}

typedef struct {
    const char *output_directory; /* Required. Directory path to write beauty.png, albedo.png, normal.png, depth.png, and composited.png. */
    const char *compositor_preset; /* Optional compositor preset: default, tealorange, crisp, dreamy, noir. */
    mp_integer height; /* Render height px (default 540). */
    mp_integer spp; /* Path tracer samples per pixel (default 32). */
    mp_integer width; /* Render width px (default 960). */
} mp_tool_render_aov_passes_settings;
/* Hardware ray-trace the current scene and export Beauty, Albedo AOV, Normal AOV, Depth AOV, and an optional Composited PNG into an output directory in one call. The preset here grades files only. For the finished look of the project itself, with changeable steps, use composite_graph. */
static inline mp_tool_reply mp_tool_render_aov_passes(mp_scene *scene, mp_tool_render_aov_passes_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "outputDirectory", settings.output_directory);
    mp_set_text(&w, "compositorPreset", settings.compositor_preset);
    mp_set_integer(&w, "height", settings.height);
    mp_set_integer(&w, "spp", settings.spp);
    mp_set_integer(&w, "width", settings.width);
    return mp_tool(scene, "render_aov_passes", mp_end(&w));
}

typedef struct {
    const char *input_path; /* Required. Source PNG file path. */
    const char *output_path; /* Required. Destination composited PNG file path. */
    const char *preset; /* Preset name: default, tealorange, crisp, dreamy, noir (default tealorange). */
} mp_tool_compositor_apply_graph_settings;
/* Apply a Post-Render Node Compositor preset or custom node chain (colorBalance, hueSaturation, glareBloom, sharpen, lensDistortion, vignette, exposureContrast) to an input PNG and write the composited PNG. It changes a file, not the project. For the finished look of the project itself, with changeable steps, use composite_graph. */
static inline mp_tool_reply mp_tool_compositor_apply_graph(mp_scene *scene, mp_tool_compositor_apply_graph_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "inputPath", settings.input_path);
    mp_set_text(&w, "outputPath", settings.output_path);
    mp_set_text(&w, "preset", settings.preset);
    return mp_tool(scene, "compositor_apply_graph", mp_end(&w));
}

typedef struct {
    const char *object; /* Required. Target mesh object name or UUID. */
    const char *preset; /* Required. Preset graph: helixSpline, spikedTorus, or grassyGrid. One of: helixSpline, spikedTorus, grassyGrid. */
} mp_tool_geonodes_add_v95_preset_settings;
/* Attach a V9.5 Blender-parity procedural Geometry Node graph using new V9.5 nodes (helixSpline, spikedTorus, grassyGrid) onto an object. */
static inline mp_tool_reply mp_tool_geonodes_add_v95_preset(mp_scene *scene, mp_tool_geonodes_add_v95_preset_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "object", settings.object);
    mp_set_text(&w, "preset", settings.preset);
    return mp_tool(scene, "geonodes_add_v95_preset", mp_end(&w));
}

/* List MacPoly capability counts for modifiers, sculpt brushes, constraints, geometry/shader/compositor nodes, AOVs, shaders, HDRI domes, and MCP tool count. */
static inline mp_tool_reply mp_tool_scene_blender_parity_report(mp_scene *scene) {
    return mp_tool(scene, "scene_blender_parity_report", NULL);
}

typedef struct {
    const char *clip; /* Required. Source clip name or UUID. The original stays unchanged. */
    const char *controls; /* Required. JSON. */
    const char *joint; /* Required. Free leaf joint name or UUID. */
    const char *skeleton; /* Required. Armature name or UUID. */
} mp_tool_character_studio_bake_settings;
/* Bake one free dynamic bone into a separate take on the script's copy. Supply partial controls or {} for existing settings or defaults. */
static inline mp_tool_reply mp_tool_character_studio_bake(mp_scene *scene, mp_tool_character_studio_bake_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "clip", settings.clip);
    mp_set_json(&w, "controls", settings.controls);
    mp_set_text(&w, "joint", settings.joint);
    mp_set_text(&w, "skeleton", settings.skeleton);
    return mp_tool(scene, "character_studio_bake", mp_end(&w));
}

typedef struct {
    const char *portrait; /* Unbound portrait mesh name or UUID, such as Head II. Omit the recipe for a fitted walking body. Without a portrait, a recipe is required. */
    const char *recipe; /* JSON. Complete editable draft returned by character_studio_recipe or character_studio_open. */
    mp_vector translation; /* Floor position in meters. Defaults to the origin for a portrait and open floor space for a new figure. */
} mp_tool_character_studio_add_settings;
/* Insert a Studio recipe or fit a body to an editable portrait on the script's scene copy. */
static inline mp_tool_reply mp_tool_character_studio_add(mp_scene *scene, mp_tool_character_studio_add_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "portrait", settings.portrait);
    mp_set_json(&w, "recipe", settings.recipe);
    mp_set_vector(&w, "translation", settings.translation);
    return mp_tool(scene, "character_studio_add", mp_end(&w));
}

typedef struct {
    const char *character; /* Required. Body or armature name or UUID. Inspection, paired photo fitting and skin relighting also accept a Head II mesh name or portraitID from character_studio_inspect. */
    mp_number age; /* Iona scene portrait only. Relative aging from -1 (younger) to 1 (older). Zero restores the fitted look. Omit to preserve. */
    mp_number cranial_depth_mm; /* Iona scene portrait only. Bare head depth at the brow, 184–210 mm. Moves fitted hair with the skull. Review separately from procedural face edits. */
    const char *face; /* JSON. */
    const char *front_photo; /* Front scene_reference_picture name or UUID. Pair with profilePhoto to fit four editable shapes on a standalone or attached Head II portrait, or on Iona. Review fitting alone. */
    const char *groom; /* JSON. Style all hair layers on a fitted Head II character together. Omit values to preserve them. Review separately from other edits. */
    mp_integer hair_children; /* Iona strand portrait only. Added fibers per combed guide, from 0 to the strand budget in face.hairMaxChildren. */
    mp_number hair_clump; /* Iona strand portrait only. Group ends together from 0 (open) to 1 (tight). */
    mp_number hair_flyaways; /* Iona strand portrait only. Variation along the loose fibers from 0 to 1. */
    mp_number hair_luster; /* Iona strand portrait only. Relative finish from -1 (matte) to 1 (silky). */
    const char *hair_roots; /* Fitted strand hair. Multiply the current palette at the roots by this sRGB #RRGGBB tint, white for unchanged. Omit to keep. */
    const char *hair_tips; /* Fitted strand hair. Multiply the current palette at the tips by this sRGB #RRGGBB tint, white for unchanged. Omit to keep. */
    mp_number height_meters; /* Target height of the base mesh from 0.1 to 20 meters. Uniformly scales the body and its rig about the body origin. */
    mp_vector iris_color; /* Iona scene portrait with optical eyes only. Linear RGB components from 0 to 1. Preserves the iris texture, pupil and cornea. Omit to keep. */
    mp_number lip_gloss; /* Fitted Iona lips. Relative gloss from -1 (matte) to 1 (glossy). Zero restores the original finish. Omit to preserve. */
    mp_number lip_tint; /* Fitted Iona lips. Relative pigment from -1 (pale) to 1 (rose). Zero restores the underlying color. Omit to preserve. */
    const char *performance; /* JSON. Create and select an editable copy of the fitted portrait’s active performance. Request separately from other edits. Give a nonzero control or speech cues. */
    const char *portrait; /* JSON. Fitted Head II character. Change any available state.portrait sliders from -1 to 1. Zero restores that slider's starting appearance. Omit to preserve. */
    const char *profile_photo; /* Side reference picture name or UUID for frontPhoto. Use a full left or right profile. Fitting replaces four photo shapes. Adjust each with shape_key_set_weight on the portrait mesh. */
    mp_flag relight_skin; /* Legacy toggle. True selects even from source, false restores source. Review separately with character only. */
    const char *skin_light_mode; /* Head II skin. Review separately with character only. Source restores original color, even softens baked shadows, detail preserves freckles and eyelid contrast, softLids softens lid shadows on the Detail texture. Inspect state.skinLightMode first. One of: source, even, detail, softLids. */
    mp_number skin_tone; /* Iona scene portrait only. Relative pigmentation from -1 (deeper) to 1 (lighter). Zero restores the fitted color. Omit to preserve. */
    const char *weights; /* JSON. Shape key weights by exact name or UUID. For Iona, inspect state.face.sculpt for available regional names and ranges. Example {"jawOpen":0.25}. */
} mp_tool_character_studio_edit_settings;
/* Edit a scene character, relight Head II skin or fit a pair of reference pictures to a Head II portrait or Iona on the script's copy. Returns before and after values. */
static inline mp_tool_reply mp_tool_character_studio_edit(mp_scene *scene, mp_tool_character_studio_edit_settings settings) {
    mp_writer w = mp_begin(scene);
    mp_set_text(&w, "character", settings.character);
    mp_set_number(&w, "age", settings.age);
    mp_set_number(&w, "cranialDepthMM", settings.cranial_depth_mm);
    mp_set_json(&w, "face", settings.face);
    mp_set_text(&w, "frontPhoto", settings.front_photo);
    mp_set_json(&w, "groom", settings.groom);
    mp_set_integer(&w, "hairChildren", settings.hair_children);
    mp_set_number(&w, "hairClump", settings.hair_clump);
    mp_set_number(&w, "hairFlyaways", settings.hair_flyaways);
    mp_set_number(&w, "hairLuster", settings.hair_luster);
    mp_set_text(&w, "hairRoots", settings.hair_roots);
    mp_set_text(&w, "hairTips", settings.hair_tips);
    mp_set_number(&w, "heightMeters", settings.height_meters);
    mp_set_vector(&w, "irisColor", settings.iris_color);
    mp_set_number(&w, "lipGloss", settings.lip_gloss);
    mp_set_number(&w, "lipTint", settings.lip_tint);
    mp_set_json(&w, "performance", settings.performance);
    mp_set_json(&w, "portrait", settings.portrait);
    mp_set_text(&w, "profilePhoto", settings.profile_photo);
    mp_set_flag(&w, "relightSkin", settings.relight_skin);
    mp_set_text(&w, "skinLightMode", settings.skin_light_mode);
    mp_set_number(&w, "skinTone", settings.skin_tone);
    mp_set_json(&w, "weights", settings.weights);
    return mp_tool(scene, "character_studio_edit", mp_end(&w));
}

#endif
