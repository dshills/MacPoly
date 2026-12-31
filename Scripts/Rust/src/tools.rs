// Written by Scripts/scripting/generate.py from Schemas/tools-v1.json. Do not edit.

use crate::*;

/// Every tool that agents have. Scripts need `Permission::RunTools`.
/// Objects are named by their ID or their name.
pub struct Tools<'s>(pub(crate) &'s Scene);

/// The settings of `Tools::rig_pose_shape`.
#[derive(Clone, Copy, Default)]
pub struct RigPoseShapeTool<'a> {
    /// relax settles the pose, push makes it stronger, carry gives later keys the pose of this frame. One of: relax, push, carry.
    pub action: &'a str,
    /// Frame of the pose.
    pub frame: i64,
    /// Armature name or ID.
    pub skeleton: &'a str,
    /// relax and push: 0 changes nothing. 1 is the blend of the keys around it, or as far beyond the pose. Default 0.5.
    pub amount: Option<f64>,
    /// Bones to work on. Default all.
    pub bones: Option<&'a [&'a str]>,
    /// Animation name or ID. Default the active one.
    pub clip: Option<&'a str>,
    /// carry to frame: the last frame whose keys change.
    pub last_frame: Option<i64>,
    /// Say how many keys would change and change nothing. Default false.
    pub preview: Option<bool>,
    /// carry: which later keys change. Default next_key. One of: next_key, all_later, frame.
    pub to: Option<&'a str>,
}
impl Fields for RigPoseShapeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("frame", &self.frame);
        out.field("skeleton", &self.skeleton);
        out.optional("amount", &self.amount);
        out.optional("bones", &self.bones);
        out.optional("clip", &self.clip);
        out.optional("lastFrame", &self.last_frame);
        out.optional("preview", &self.preview);
        out.optional("to", &self.to);
    }
}

/// The settings of `Tools::key_set`.
#[derive(Clone, Copy, Default)]
pub struct KeySetTool<'a> {
    /// list shows the sets. key records one at a frame. save keeps an own set. remove deletes one. One of: list, key, save, remove.
    pub action: &'a str,
    /// Bones of the armature. Default all.
    pub bones: Option<&'a [&'a str]>,
    /// Animation name or ID. Default the active one.
    pub clip: Option<&'a str>,
    /// key: the frame.
    pub frame: Option<i64>,
    /// save: the name of the own set. A set of that name is replaced.
    pub name: Option<&'a str>,
    /// Objects that the set is about.
    pub objects: Option<&'a [&'a str]>,
    /// selection, position, rotation, scale, whole_pose, face, only_keyed, or the name of an own set. save: what the new set holds. Default selection.
    pub set: Option<&'a str>,
    /// Armature name or ID, to work on bones instead of objects.
    pub skeleton: Option<&'a str>,
}
impl Fields for KeySetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("bones", &self.bones);
        out.optional("clip", &self.clip);
        out.optional("frame", &self.frame);
        out.optional("name", &self.name);
        out.optional("objects", &self.objects);
        out.optional("set", &self.set);
        out.optional("skeleton", &self.skeleton);
    }
}

/// The settings of `Tools::mesh_turn_right_side_out`.
#[derive(Clone, Copy, Default)]
pub struct MeshTurnRightSideOutTool<'a> {
    /// Mesh objects to look at. Without it, all of them.
    pub objects: Option<&'a [&'a str]>,
}
impl Fields for MeshTurnRightSideOutTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("objects", &self.objects);
    }
}

/// The settings of `Tools::match_video`.
#[derive(Clone, Copy, Default)]
pub struct MatchVideoTool<'a> {
    /// The video: .mp4, .mov or .m4v, up to 1800 pictures.
    pub path: &'a str,
    /// Only measure and change nothing. Default false.
    pub dry_run: Option<bool>,
    /// A place on the ground, which becomes the middle of the scene. \[x, y\] in pixels of the video, from its top left.
    pub floor: Option<&'a [f64]>,
    /// Picture in which 'floor' was chosen, from 0. Default the middle one.
    pub floor_frame: Option<i64>,
    /// First second of the video to use. Default its start.
    pub from_: Option<f64>,
    pub known: Option<&'a Json>,
    /// Focal length in millimeters for a 36 mm wide picture, when you know it. Otherwise it is found.
    pub lens: Option<f64>,
    /// Last second to use. Default its end.
    pub to: Option<f64>,
}
impl Fields for MatchVideoTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("path", &self.path);
        out.optional("dryRun", &self.dry_run);
        out.optional("floor", &self.floor);
        out.optional("floorFrame", &self.floor_frame);
        out.optional("from", &self.from_);
        out.optional("known", &self.known);
        out.optional("lens", &self.lens);
        out.optional("to", &self.to);
    }
}

/// The settings of `Tools::rig_reduce_bones`.
#[derive(Clone, Copy, Default)]
pub struct RigReduceBonesTool<'a> {
    /// Armature name or UUID.
    pub skeleton: &'a str,
    /// MacPoly picks the bones that show the least until each group is small enough.
    pub limits: Option<&'a Json>,
    /// Only say what would happen. Default false.
    pub preview: Option<bool>,
    /// Exactly these bones go.
    pub remove: Option<&'a [&'a str]>,
}
impl Fields for RigReduceBonesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeleton", &self.skeleton);
        out.optional("limits", &self.limits);
        out.optional("preview", &self.preview);
        out.optional("remove", &self.remove);
    }
}

/// The settings of `Tools::cad_link_load`.
#[derive(Clone, Copy, Default)]
pub struct CadLinkLoadTool<'a> {
    /// Local .cadlink file from MacCad.
    pub path: &'a str,
}
impl Fields for CadLinkLoadTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("path", &self.path);
    }
}

/// The settings of `Tools::cad_link_refresh`.
#[derive(Clone, Copy, Default)]
pub struct CadLinkRefreshTool<'a> {
    /// Local .cadlink file from MacCad.
    pub path: &'a str,
}
impl Fields for CadLinkRefreshTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("path", &self.path);
    }
}

/// The settings of `Tools::cad_link_finish`.
#[derive(Clone, Copy, Default)]
pub struct CadLinkFinishTool<'a> {
    /// MacCad part UUID from cad_link_status.
    pub id: &'a str,
    /// sRGB \[red, green, blue\], each from 0 to 1.
    pub color: Option<Vector>,
    /// Metallic factor from 0 to 1.
    pub metallic: Option<f64>,
    /// Opacity from 0 to 1.
    pub opacity: Option<f64>,
    /// Roughness from 0 to 1.
    pub roughness: Option<f64>,
}
impl Fields for CadLinkFinishTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.optional("color", &self.color);
        out.optional("metallic", &self.metallic);
        out.optional("opacity", &self.opacity);
        out.optional("roughness", &self.roughness);
    }
}

/// The settings of `Tools::cad_link_studio`.
#[derive(Clone, Copy, Default)]
pub struct CadLinkStudioTool<'a> {
    /// Composition. Defaults to hero. One of: hero, square, profile.
    pub view: Option<&'a str>,
}
impl Fields for CadLinkStudioTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("view", &self.view);
    }
}

/// The settings of `Tools::cad_link_sculpt`.
#[derive(Clone, Copy, Default)]
pub struct CadLinkSculptTool<'a> {
    /// MacCad part UUID from cad_link_status.
    pub id: &'a str,
    /// Signed millimeters along the specified axis, within ±limitMM. Zero restores the original shape.
    pub amount_mm: Option<f64>,
    /// Lower left, lower right, upper left, upper right in mm, each within ±limitMM.
    pub controls_mm: Option<&'a [f64]>,
}
impl Fields for CadLinkSculptTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.optional("amountMM", &self.amount_mm);
        out.optional("controlsMM", &self.controls_mm);
    }
}

/// The settings of `Tools::cad_link_return`.
#[derive(Clone, Copy, Default)]
pub struct CadLinkReturnTool<'a> {
    /// New local file ending in .cadreturn. Existing files are protected.
    pub path: &'a str,
}
impl Fields for CadLinkReturnTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("path", &self.path);
    }
}

/// The settings of `Tools::geo_nodes_create_forest`.
#[derive(Clone, Copy, Default)]
pub struct GeoNodesCreateForestTool<'a> {
    /// Host mesh object name or UUID.
    pub object: &'a str,
    /// Requested point count, 1 to 1000000.
    pub count: Option<i64>,
    /// Coverage threshold from 0 to 1.
    pub coverage: Option<f64>,
    /// Nonnegative distribution density.
    pub density: Option<f64>,
    /// Minimum spacing in local meters for Poisson disk sampling. Zero disables.
    pub distance_min: Option<f64>,
    /// Include vertex mask capture and repeat and simulation zones.
    pub growth: Option<bool>,
    /// Stable seed, default 421.
    pub seed: Option<i64>,
}
impl Fields for GeoNodesCreateForestTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("count", &self.count);
        out.optional("coverage", &self.coverage);
        out.optional("density", &self.density);
        out.optional("distanceMin", &self.distance_min);
        out.optional("growth", &self.growth);
        out.optional("seed", &self.seed);
    }
}

/// The settings of `Tools::geo_nodes_edit_fields`.
#[derive(Clone, Copy, Default)]
pub struct GeoNodesEditFieldsTool<'a> {
    /// Host mesh object name or UUID.
    pub object: &'a str,
    /// Minimum local spacing on a distribution. Zero clears the setting.
    pub distance_min: Option<f64>,
    /// Optional stable group ID, otherwise the root interface.
    pub group: Option<&'a str>,
    /// Display name for the socket. Links keep the original ID.
    pub label: Option<&'a str>,
    /// Bypass or enable the geometry node.
    pub muted: Option<bool>,
    /// Geometry node name or UUID. Defaults to the first distribution node.
    pub node: Option<&'a str>,
    /// Complete GeometryFieldProgram JSON, as returned by geo_nodes_spreadsheet.
    pub program_json: Option<&'a str>,
    /// Stable socket ID to update.
    pub socket: Option<&'a str>,
    /// Typed socket value. Number, boolean, XYZ array or RGBA array.
    pub value: Option<&'a Json>,
}
impl Fields for GeoNodesEditFieldsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("distanceMin", &self.distance_min);
        out.optional("group", &self.group);
        out.optional("label", &self.label);
        out.optional("muted", &self.muted);
        out.optional("node", &self.node);
        out.optional("programJSON", &self.program_json);
        out.optional("socket", &self.socket);
        out.optional("value", &self.value);
    }
}

/// The settings of `Tools::geo_nodes_spreadsheet`.
#[derive(Clone, Copy, Default)]
pub struct GeoNodesSpreadsheetTool<'a> {
    /// Host mesh object name or UUID.
    pub object: &'a str,
    /// Earlier compatible field checkpoint.
    pub checkpoint_json: Option<&'a str>,
    /// Domain, default face. One of: vertex, edge, face, corner, point, instance.
    pub domain: Option<&'a str>,
    /// Nonnegative frame for active clip inputs and simulation, default zero.
    pub frame: Option<i64>,
    /// Include a resumable checkpoint for the field domain.
    pub include_checkpoint: Option<bool>,
    /// Page size, 1 through 256.
    pub limit: Option<i64>,
    /// Geometry node name or UUID. Defaults to the first distribution node.
    pub node: Option<&'a str>,
    /// Nonnegative row offset.
    pub offset: Option<i64>,
    /// Optional decimal UInt64 to inspect a single element.
    pub stable_id: Option<&'a str>,
}
impl Fields for GeoNodesSpreadsheetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("checkpointJSON", &self.checkpoint_json);
        out.optional("domain", &self.domain);
        out.optional("frame", &self.frame);
        out.optional("includeCheckpoint", &self.include_checkpoint);
        out.optional("limit", &self.limit);
        out.optional("node", &self.node);
        out.optional("offset", &self.offset);
        out.optional("stableID", &self.stable_id);
    }
}

/// The settings of `Tools::geo_nodes_realize`.
#[derive(Clone, Copy, Default)]
pub struct GeoNodesRealizeTool<'a> {
    /// Host mesh object name or UUID.
    pub object: &'a str,
    /// Number to realize, default all remaining. Zero keeps all shared.
    pub count: Option<i64>,
    /// Levels to realize, 0 through 16384. Omit for all. Zero preserves nesting.
    pub depth: Option<i64>,
    /// First placement index, default zero.
    pub start: Option<i64>,
}
impl Fields for GeoNodesRealizeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("count", &self.count);
        out.optional("depth", &self.depth);
        out.optional("start", &self.start);
    }
}

/// The settings of `Tools::geo_nodes_catalog`.
#[derive(Clone, Copy, Default)]
pub struct GeoNodesCatalogTool<'a> {
    /// Words that the node's name, purpose or group must contain.
    pub search: Option<&'a str>,
}
impl Fields for GeoNodesCatalogTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("search", &self.search);
    }
}

/// The settings of `Tools::geo_nodes_get`.
#[derive(Clone, Copy, Default)]
pub struct GeoNodesGetTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
}
impl Fields for GeoNodesGetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
    }
}

/// The settings of `Tools::geo_nodes_apply_starter`.
#[derive(Clone, Copy, Default)]
pub struct GeoNodesApplyStarterTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Starter graph One of: vine, fence, scatterAvoiding, building, radial.
    pub starter: &'a str,
    /// Also remove keys and drivers of values that this edit takes away. Without it such an edit is refused.
    pub remove_keys: Option<bool>,
    /// Curve to follow or object to avoid, by name or UUID. By default the object's own curve, or the first match in the scene.
    pub source: Option<&'a str>,
}
impl Fields for GeoNodesApplyStarterTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("starter", &self.starter);
        out.optional("removeKeys", &self.remove_keys);
        out.optional("source", &self.source);
    }
}

/// The settings of `Tools::geo_nodes_edit_graph`.
#[derive(Clone, Copy)]
pub struct GeoNodesEditGraphTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Up to 256 steps. Name nodes by name or UUID. {do:add, kind, name?, settings?} where kind group also needs group, {do:remove, node}, {do:set, node, settings}, {do:mute, node, muted}, {do:forEach, node, part, name?, placed?, settings?} runs a group node once for every copy, face, piece, or stored value called name; part null runs it once. Its settings map a group setting to {from:number|count|random|stored|width|height|depth|place|turn, name?, low?, high?, seed?}, and placed sets results built at the origin onto each face. {do:addForEach} adds such a group before the result. {do:connect, from, fromSocket?, to, toSocket?}, {do:disconnect, to, toSocket?}, {do:showOnObject, node, setting?|fieldSocket?|lookup?, name?, minimum?, maximum?, heading?}, {do:hideFromObject, input}, {do:editInput, input, name?, minimum?, maximum?, heading?} where a null limit or heading removes it. Inputs with the same heading are shown together. Settings are numbers, booleans, text, or \[x,y,z\]. Object, curve and collection settings take a name or UUID.
    pub steps: &'a Json,
    /// Also remove keys and drivers of values that this edit takes away. Without it such an edit is refused.
    pub remove_keys: Option<bool>,
}
impl Fields for GeoNodesEditGraphTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("steps", &self.steps);
        out.optional("removeKeys", &self.remove_keys);
    }
}

/// The settings of `Tools::geo_nodes_set_inputs`.
#[derive(Clone, Copy)]
pub struct GeoNodesSetInputsTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Input ID or name to value. A color input also takes the name of a palette color and follows it from then on. Null returns to the default.
    pub values: &'a Json,
}
impl Fields for GeoNodesSetInputsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("values", &self.values);
    }
}

/// The settings of `Tools::geo_nodes_share`.
#[derive(Clone, Copy, Default)]
pub struct GeoNodesShareTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Also remove keys and drivers of values that this edit takes away. Without it such an edit is refused.
    pub remove_keys: Option<bool>,
    /// Names or UUIDs. Leave out to update every object that already uses this graph.
    pub targets: Option<&'a [&'a str]>,
}
impl Fields for GeoNodesShareTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("removeKeys", &self.remove_keys);
        out.optional("targets", &self.targets);
    }
}

/// The settings of `Tools::geo_nodes_key_input`.
#[derive(Clone, Copy, Default)]
pub struct GeoNodesKeyInputTool<'a> {
    /// Frame of the clip.
    pub frame: i64,
    /// Input ID or name.
    pub input: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Animation clip name or UUID. By default the active clip.
    pub clip: Option<&'a str>,
    /// Number, boolean, \[x,y,z\] or \[r,g,b,a\]. By default the current value.
    pub value: Option<&'a Json>,
}
impl Fields for GeoNodesKeyInputTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("frame", &self.frame);
        out.field("input", &self.input);
        out.field("object", &self.object);
        out.optional("clip", &self.clip);
        out.optional("value", &self.value);
    }
}

/// The settings of `Tools::geo_group_get`.
#[derive(Clone, Copy, Default)]
pub struct GeoGroupGetTool<'a> {
    /// Group name or UUID, from geo_group_list.
    pub group: &'a str,
}
impl Fields for GeoGroupGetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("group", &self.group);
    }
}

/// The settings of `Tools::geo_group_create`.
#[derive(Clone, Copy, Default)]
pub struct GeoGroupCreateTool<'a> {
    /// Name of the group.
    pub name: &'a str,
    /// The nodes to put in the group. The input and output of the graph stay outside.
    pub nodes: &'a [&'a str],
    /// Mesh object name or UUID.
    pub object: &'a str,
}
impl Fields for GeoGroupCreateTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("name", &self.name);
        out.field("nodes", &self.nodes);
        out.field("object", &self.object);
    }
}

/// The settings of `Tools::geo_group_edit`.
#[derive(Clone, Copy, Default)]
pub struct GeoGroupEditTool<'a> {
    /// Group name or UUID, from geo_group_list.
    pub group: &'a str,
    /// New name for the group.
    pub name: Option<&'a str>,
    /// Also remove keys and drivers of settings that this edit takes away. Without it such an edit is refused.
    pub remove_keys: Option<bool>,
    /// Up to 256 steps on the nodes inside, as in geo_nodes_edit_graph. There showOnObject offers a setting on the group, and editInput and hideFromObject change it. Also {do:setDefault, input, value}, {do:addPort, side:in|out, name, type:geometry|points|curve}, {do:renamePort, side, port, name} and {do:removePort, side, port}.
    pub steps: Option<&'a Json>,
}
impl Fields for GeoGroupEditTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("group", &self.group);
        out.optional("name", &self.name);
        out.optional("removeKeys", &self.remove_keys);
        out.optional("steps", &self.steps);
    }
}

/// The settings of `Tools::geo_group_use`.
#[derive(Clone, Copy, Default)]
pub struct GeoGroupUseTool<'a> {
    /// Group name or UUID, from geo_group_list.
    pub group: &'a str,
    /// The objects that get the group.
    pub objects: &'a [&'a str],
    /// through sends what the object shows through the group, add shows both, replace shows only the group. By default through when geometry goes in, otherwise add, or replace on a plain curve. One of: through, add, replace.
    pub placement: Option<&'a str>,
    /// Setting ID or name to value, the same for every object listed.
    pub values: Option<&'a Json>,
}
impl Fields for GeoGroupUseTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("group", &self.group);
        out.field("objects", &self.objects);
        out.optional("placement", &self.placement);
        out.optional("values", &self.values);
    }
}

/// The settings of `Tools::geo_group_ungroup`.
#[derive(Clone, Copy, Default)]
pub struct GeoGroupUngroupTool<'a> {
    /// Name or UUID of the group's node in the graph.
    pub node: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
}
impl Fields for GeoGroupUngroupTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("node", &self.node);
        out.field("object", &self.object);
    }
}

/// The settings of `Tools::draw_piece`.
#[derive(Clone, Copy, Default)]
pub struct DrawPieceTool<'a> {
    /// rope, vine, wooden fence, or a group from geo_group_list that takes one curve.
    pub piece: &'a str,
    /// 2 to 1000 places in order. Each moves to the nearest surface, and so does the line between them.
    pub points: &'a [Vector],
    /// 0 goes through the places closely (default 0.2), 1 draws long, quiet bends.
    pub calm: Option<f64>,
    /// Triangle budget. Parts get simpler to stay below it, and the answer says when that is not enough.
    pub max_triangles: Option<i64>,
    /// Name of the new object. Default: the name of the piece.
    pub name: Option<&'a str>,
    /// Objects to draw on. Default: everything visible. Name the ground for a fence beside a wall.
    pub on: Option<&'a [&'a str]>,
    /// 1 is the real size (default), 2 is twice as large in every part.
    pub size: Option<f64>,
    /// Setting ID or name of the group to value, such as {"leafSize": 0.2}.
    pub values: Option<&'a Json>,
}
impl Fields for DrawPieceTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("piece", &self.piece);
        out.field("points", &self.points);
        out.optional("calm", &self.calm);
        out.optional("maxTriangles", &self.max_triangles);
        out.optional("name", &self.name);
        out.optional("on", &self.on);
        out.optional("size", &self.size);
        out.optional("values", &self.values);
    }
}

/// The settings of `Tools::building_add`.
#[derive(Clone, Copy, Default)]
pub struct BuildingAddTool<'a> {
    /// Share of the upper windows with a balcony, 0 to 1. By default 0.3.
    pub balconies: Option<f64>,
    /// Depth in meters. By default 8.
    pub depth: Option<f64>,
    /// Color of the front door, \[r,g,b,a\] from 0 to 1. By default \[0.02, 0.12, 0.1, 1\].
    pub door_color: Option<&'a [f64]>,
    /// Number of floors. By default 5.
    pub floors: Option<i64>,
    /// Windows in a row on the front and back. By default 5.
    pub front: Option<i64>,
    /// Color of windows without light, \[r,g,b,a\] from 0 to 1. By default \[0.03, 0.055, 0.09, 1\].
    pub glass_color: Option<&'a [f64]>,
    /// Color of the ground floor, \[r,g,b,a\] from 0 to 1. By default \[0.33, 0.29, 0.23, 1\].
    pub ground_color: Option<&'a [f64]>,
    /// Height of one floor in meters. By default 3.2.
    pub height: Option<f64>,
    /// Share of the windows that are lit, 0 to 1. By default 0.35.
    pub lights: Option<f64>,
    /// Color of lit windows, \[r,g,b,a\] from 0 to 1. By default \[1, 0.62, 0.2, 1\].
    pub lit_color: Option<&'a [f64]>,
    /// Name of the new object. By default Building.
    pub name: Option<&'a str>,
    /// Panes of glass side by side in a window. By default 2.
    pub panes_across: Option<i64>,
    /// Panes of glass above each other in a window. By default 1.
    pub panes_down: Option<i64>,
    /// Where the middle of its ground floor stands, \[x,y,z\] in meters. By default the origin.
    pub position: Option<Vector>,
    /// Color of the roof, \[r,g,b,a\] from 0 to 1. By default \[0.07, 0.07, 0.08, 1\].
    pub roof_color: Option<&'a [f64]>,
    /// Another number puts balconies and lights elsewhere. By default 4.
    pub seed: Option<i64>,
    /// Windows in a row on each side. By default 3.
    pub side: Option<i64>,
    /// True makes flat windows and plain balconies, about 1,000 triangles for the whole building instead of 12,000. For games and buildings far away. By default false.
    pub simple: Option<bool>,
    /// Color of frames, ledges and balcony floors, \[r,g,b,a\] from 0 to 1. By default \[0.75, 0.7, 0.6, 1\].
    pub trim_color: Option<&'a [f64]>,
    /// Color of the walls, \[r,g,b,a\] from 0 to 1. By default \[0.5, 0.21, 0.12, 1\].
    pub wall_color: Option<&'a [f64]>,
    /// Width of the front in meters. By default 12.
    pub width: Option<f64>,
    /// Height of a window in meters. By default 1.7.
    pub window_height: Option<f64>,
    /// Width of a window in meters. By default 1.2.
    pub window_width: Option<f64>,
}
impl Fields for BuildingAddTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("balconies", &self.balconies);
        out.optional("depth", &self.depth);
        out.optional("doorColor", &self.door_color);
        out.optional("floors", &self.floors);
        out.optional("front", &self.front);
        out.optional("glassColor", &self.glass_color);
        out.optional("groundColor", &self.ground_color);
        out.optional("height", &self.height);
        out.optional("lights", &self.lights);
        out.optional("litColor", &self.lit_color);
        out.optional("name", &self.name);
        out.optional("panesAcross", &self.panes_across);
        out.optional("panesDown", &self.panes_down);
        out.optional("position", &self.position);
        out.optional("roofColor", &self.roof_color);
        out.optional("seed", &self.seed);
        out.optional("side", &self.side);
        out.optional("simple", &self.simple);
        out.optional("trimColor", &self.trim_color);
        out.optional("wallColor", &self.wall_color);
        out.optional("width", &self.width);
        out.optional("windowHeight", &self.window_height);
        out.optional("windowWidth", &self.window_width);
    }
}

/// The settings of `Tools::mesh_groom`.
#[derive(Clone, Copy, Default)]
pub struct MeshGroomTool<'a> {
    /// Operation One of: empty, bind, append, plant, inspect, stroke, configure, rebind, remove.
    pub action: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// 0 open. Up to 1 plaits the hairs of each guide into three strands. Use 6 or more children and few long guides.
    pub braid: Option<f64>,
    /// What the stroke does. comb lays hair along the stroke, grab pulls only what is under it, slide moves roots, pinch gathers, puff raises. Hair keeps its length unless you grow or trim it. One of: comb, grab, slide, pinch, puff, smooth, grow, trim, density, radius.
    pub brush: Option<&'a str>,
    /// Interpolated children per guide, 0 to 16.
    pub children: Option<i64>,
    /// Child attraction to parent tips, 0 to 1.
    pub clump: Option<f64>,
    /// Guide count, 1 to 100000.
    pub count: Option<i64>,
    /// 0 straight to 1 ringlets. For empty, bind and configure, and always adjustable later.
    pub curl: Option<f64>,
    /// 0 smooth to 1 wild single hairs.
    pub frizz: Option<f64>,
    /// Do the opposite: spread, lay flat, thin out, shorten or comb against the stroke.
    pub invert: Option<bool>,
    /// Initial guide length.
    pub length: Option<f64>,
    /// Zero-based emitter material slot.
    pub material_slot: Option<i64>,
    /// Maximum local projection distance. Required for rebind and plant.
    pub max_distance: Option<f64>,
    /// Ordered world-space stroke samples or root locations for plant.
    pub points: Option<&'a [Vector]>,
    /// One pressure per point.
    pub pressures: Option<&'a [f64]>,
    /// Brush radius.
    pub radius: Option<f64>,
    /// Initial strand radius.
    pub root_radius: Option<f64>,
    /// Distribution seed.
    pub seed: Option<i64>,
    /// Segments per guide, 1 to 32.
    pub segments: Option<i64>,
    /// Brush strength from 0 to 1.
    pub strength: Option<f64>,
    /// Mirror dabs on local X.
    pub symmetry_x: Option<bool>,
}
impl Fields for MeshGroomTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.optional("braid", &self.braid);
        out.optional("brush", &self.brush);
        out.optional("children", &self.children);
        out.optional("clump", &self.clump);
        out.optional("count", &self.count);
        out.optional("curl", &self.curl);
        out.optional("frizz", &self.frizz);
        out.optional("invert", &self.invert);
        out.optional("length", &self.length);
        out.optional("materialSlot", &self.material_slot);
        out.optional("maxDistance", &self.max_distance);
        out.optional("points", &self.points);
        out.optional("pressures", &self.pressures);
        out.optional("radius", &self.radius);
        out.optional("rootRadius", &self.root_radius);
        out.optional("seed", &self.seed);
        out.optional("segments", &self.segments);
        out.optional("strength", &self.strength);
        out.optional("symmetryX", &self.symmetry_x);
    }
}

/// The settings of `Tools::mesh_multires`.
#[derive(Clone, Copy, Default)]
pub struct MeshMultiresTool<'a> {
    /// Operation One of: create, subdivide, switch, reshape, reproject, inspect, remove.
    pub action: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Level to edit.
    pub level: Option<i64>,
    /// Subdivision levels to initialize.
    pub levels: Option<i64>,
    /// Local-space mesh providing new positions or a replacement cage.
    pub target: Option<&'a str>,
    /// Maximum reprojection distance.
    pub tolerance: Option<f64>,
}
impl Fields for MeshMultiresTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.optional("level", &self.level);
        out.optional("levels", &self.levels);
        out.optional("target", &self.target);
        out.optional("tolerance", &self.tolerance);
    }
}

/// The settings of `Tools::curve_draw`.
#[derive(Clone, Copy, Default)]
pub struct CurveDrawTool<'a> {
    /// World positions in drawing order, at least 2 (1 when continuing).
    pub points: &'a [Vector],
    /// Close the curve. Default false.
    pub closed: Option<bool>,
    /// End to continue. Default end. One of: start, end.
    pub continue_end: Option<&'a str>,
    /// Curve object to continue instead of making a new one.
    pub continue_object: Option<&'a str>,
    /// Freehand: sharper turns stay corners. Default 45.
    pub corner_degrees: Option<f64>,
    /// Points mode. Default smooth. One of: smooth, straight.
    pub handles: Option<&'a str>,
    /// Material name or UUID for the new object.
    pub material: Option<&'a str>,
    /// Default points. One of: points, freehand.
    pub mode: Option<&'a str>,
    /// Name of the new object.
    pub name: Option<&'a str>,
    /// Thickness factor for each position, for example pen pressure. Above 0.
    pub pressures: Option<&'a [f64]>,
    /// Curve object whose shape is swept. The tube follows later edits of it.
    pub profile_object: Option<&'a str>,
    /// Leave profilePoints open, for a ribbon. Default false.
    pub profile_open: Option<bool>,
    /// Own profile as \[x,y\] corners. 1 is the tube radius, x points right and y up along the curve.
    pub profile_points: Option<&'a Json>,
    /// Size of the profile. For profileObject the default keeps its real size, otherwise 1.
    pub profile_scale: Option<f64>,
    /// Tube radius in meters. Default 0.05. Not used when continuing.
    pub radius: Option<f64>,
    /// Samples per segment, 1 to 128. Default 12.
    pub resolution: Option<i64>,
    /// Ready-made profile. round is the plain tube. One of: round, square, rounded, triangle, hexagon, halfRound, ribbon, channel, beam, star.
    pub shape: Option<&'a str>,
    /// Sides of a round tube, 3 to 128. Default 12.
    pub sides: Option<i64>,
    /// Freehand: largest distance from the stroke in meters. Default 0.01.
    pub tolerance: Option<f64>,
}
impl Fields for CurveDrawTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("points", &self.points);
        out.optional("closed", &self.closed);
        out.optional("continueEnd", &self.continue_end);
        out.optional("continueObject", &self.continue_object);
        out.optional("cornerDegrees", &self.corner_degrees);
        out.optional("handles", &self.handles);
        out.optional("material", &self.material);
        out.optional("mode", &self.mode);
        out.optional("name", &self.name);
        out.optional("pressures", &self.pressures);
        out.optional("profileObject", &self.profile_object);
        out.optional("profileOpen", &self.profile_open);
        out.optional("profilePoints", &self.profile_points);
        out.optional("profileScale", &self.profile_scale);
        out.optional("radius", &self.radius);
        out.optional("resolution", &self.resolution);
        out.optional("shape", &self.shape);
        out.optional("sides", &self.sides);
        out.optional("tolerance", &self.tolerance);
    }
}

/// The settings of `Tools::curve_edit`.
#[derive(Clone, Copy, Default)]
pub struct CurveEditTool<'a> {
    /// Operation One of: inspect, move, rotate, scale, set, extrude, insert, delete, split, join, close, open, reverse, handles, radius, tilt, profile, taper, type, follow.
    pub action: &'a str,
    /// Curve object name or UUID. For follow, the text object.
    pub object: &'a str,
    /// insert: place along the segment between 0 and 1. Default 0.5.
    pub at: Option<f64>,
    /// rotate: world axis.
    pub axis: Option<Vector>,
    /// type: kind of curve. One of: poly, bezier, nurbs.
    pub basis: Option<&'a str>,
    /// rotate and tilt: angle.
    pub degrees: Option<f64>,
    /// join: end of this curve. Default end. One of: start, end.
    pub end: Option<&'a str>,
    /// scale and radius: factor.
    pub factor: Option<f64>,
    /// handles: type. One of: free, aligned, smooth, straight.
    pub handle: Option<&'a str>,
    /// set: world position of the handle before the point.
    pub incoming: Option<Vector>,
    /// move and extrude: world offset in meters.
    pub offset: Option<Vector>,
    /// join: end of the other curve. Default start. One of: start, end.
    pub other_end: Option<&'a str>,
    /// join: the other curve object, which is removed. follow: the curve to run along; leave out to unlink and keep the shape.
    pub other_object: Option<&'a str>,
    /// set: world position of the handle after the point.
    pub outgoing: Option<Vector>,
    /// What moves with move, rotate, scale and handles. Default point, which takes its handles along. One of: point, incoming, outgoing.
    pub part: Option<&'a str>,
    /// rotate and scale: world position. Default the middle of the chosen points.
    pub pivot: Option<Vector>,
    /// Points to act on. Default all, except for extrude, delete, set and split.
    pub points: Option<&'a [usize]>,
    /// set: world position of the point.
    pub position: Option<Vector>,
    /// Curve object whose shape is swept. The tube follows later edits of it.
    pub profile_object: Option<&'a str>,
    /// Leave profilePoints open, for a ribbon. Default false.
    pub profile_open: Option<bool>,
    /// Own profile as \[x,y\] corners. 1 is the tube radius, x points right and y up along the curve.
    pub profile_points: Option<&'a Json>,
    /// Size of the profile. For profileObject the default keeps its real size, otherwise 1.
    pub profile_scale: Option<f64>,
    /// scale: factors for the world axes, instead of factor.
    pub scale: Option<Vector>,
    /// insert: the segment that starts at this point.
    pub segment: Option<i64>,
    /// Ready-made profile. round is the plain tube. One of: round, square, rounded, triangle, hexagon, halfRound, ribbon, channel, beam, star.
    pub shape: Option<&'a str>,
    /// move, rotate and scale: neighbours within this distance in meters follow with a smooth falloff.
    pub soft_radius: Option<f64>,
    /// taper: thickness factor at the end.
    pub taper_end: Option<f64>,
    /// taper: thickness factor at the start.
    pub taper_start: Option<f64>,
    /// set: thickness factor of the point, above 0.
    pub thickness: Option<f64>,
    /// set: tilt of the point.
    pub tilt_degrees: Option<f64>,
    /// taper: radius of the whole tube in meters.
    pub tube_radius: Option<f64>,
}
impl Fields for CurveEditTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.optional("at", &self.at);
        out.optional("axis", &self.axis);
        out.optional("basis", &self.basis);
        out.optional("degrees", &self.degrees);
        out.optional("end", &self.end);
        out.optional("factor", &self.factor);
        out.optional("handle", &self.handle);
        out.optional("incoming", &self.incoming);
        out.optional("offset", &self.offset);
        out.optional("otherEnd", &self.other_end);
        out.optional("otherObject", &self.other_object);
        out.optional("outgoing", &self.outgoing);
        out.optional("part", &self.part);
        out.optional("pivot", &self.pivot);
        out.optional("points", &self.points);
        out.optional("position", &self.position);
        out.optional("profileObject", &self.profile_object);
        out.optional("profileOpen", &self.profile_open);
        out.optional("profilePoints", &self.profile_points);
        out.optional("profileScale", &self.profile_scale);
        out.optional("scale", &self.scale);
        out.optional("segment", &self.segment);
        out.optional("shape", &self.shape);
        out.optional("softRadius", &self.soft_radius);
        out.optional("taperEnd", &self.taper_end);
        out.optional("taperStart", &self.taper_start);
        out.optional("thickness", &self.thickness);
        out.optional("tiltDegrees", &self.tilt_degrees);
        out.optional("tubeRadius", &self.tube_radius);
    }
}

/// The settings of `Tools::object_wear`.
#[derive(Clone, Copy, Default)]
pub struct ObjectWearTool<'a> {
    /// Operation One of: apply, remove, inspect.
    pub action: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Show dirt in enclosed places.
    pub dirt: Option<bool>,
    /// Opacity of dirt, 0 to 1.
    pub dirt_amount: Option<f64>,
    /// 0 is even, 1 is blotchy.
    pub dirt_breakup: Option<f64>,
    /// Linear RGB of dirt.
    pub dirt_color: Option<Vector>,
    /// Reach of dirt in meters, before the object's scale.
    pub dirt_width: Option<f64>,
    /// Streaks that run down from ledges and round tops, 0 to 1. They take the dirt's color when dirt is on. 0 turns them off.
    pub drips: Option<f64>,
    /// Dust that settles on top where nothing is above it, 0 to 1. 0 turns it off.
    pub dust: Option<f64>,
    /// Opacity of worn edges, 0 to 1.
    pub edge_amount: Option<f64>,
    /// 0 is an even band, 1 leaves scattered chips.
    pub edge_breakup: Option<f64>,
    /// Linear RGB of worn edges.
    pub edge_color: Option<Vector>,
    /// Reach of worn edges in meters, before the object's scale.
    pub edge_width: Option<f64>,
    /// Show worn edges.
    pub edges: Option<bool>,
    /// Finger-size marks that dull the shine, 0 to 1. 0 turns them off.
    pub fingerprints: Option<f64>,
    /// Also apply to or remove from the other unlocked objects with the same original material. Default false.
    pub include_sharing: Option<bool>,
    /// Starting point. Widths follow the object's size. One of: paintedMetal, bareMetal, wood, stone, plastic.
    pub preset: Option<&'a str>,
    /// Width and height of each image: 256, 512, 1024, 2048 or 4096.
    pub resolution: Option<i64>,
    /// Variation, 0 to 4294967295.
    pub seed: Option<i64>,
    /// Allow a new UV layout when the object has none that works. Default false.
    pub unwrap: Option<bool>,
    /// Water that pools on top first, then covers everything rain can reach, 0 to 1. 0 turns it off.
    pub wetness: Option<f64>,
    /// Metalness of worn edges, 0 to 1.
    pub worn_metalness: Option<f64>,
    /// Roughness of worn edges, 0 to 1.
    pub worn_roughness: Option<f64>,
}
impl Fields for ObjectWearTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.optional("dirt", &self.dirt);
        out.optional("dirtAmount", &self.dirt_amount);
        out.optional("dirtBreakup", &self.dirt_breakup);
        out.optional("dirtColor", &self.dirt_color);
        out.optional("dirtWidth", &self.dirt_width);
        out.optional("drips", &self.drips);
        out.optional("dust", &self.dust);
        out.optional("edgeAmount", &self.edge_amount);
        out.optional("edgeBreakup", &self.edge_breakup);
        out.optional("edgeColor", &self.edge_color);
        out.optional("edgeWidth", &self.edge_width);
        out.optional("edges", &self.edges);
        out.optional("fingerprints", &self.fingerprints);
        out.optional("includeSharing", &self.include_sharing);
        out.optional("preset", &self.preset);
        out.optional("resolution", &self.resolution);
        out.optional("seed", &self.seed);
        out.optional("unwrap", &self.unwrap);
        out.optional("wetness", &self.wetness);
        out.optional("wornMetalness", &self.worn_metalness);
        out.optional("wornRoughness", &self.worn_roughness);
    }
}

/// The settings of `Tools::make_realistic`.
#[derive(Clone, Copy, Default)]
pub struct MakeRealisticTool<'a> {
    /// Parts to leave out: grain in the color, relief, uneven shine, light inside skin and leaves, or worn edges, which up to 24 shapes get. Default none.
    pub leave_out: Option<&'a [&'a str]>,
    /// Objects to improve. Leave it out for the whole scene. Materials shared with other objects are copied first.
    pub objects: Option<&'a [&'a str]>,
    /// Only report what would change. Default false.
    pub preview: Option<bool>,
    /// One surface for everything, instead of what the names say. One of: oak-natural, oak-planks-worn, walnut, pine-knotty, cherry, maple, mahogany, ebony, teak-deck, barn-wood, bark-oak, bark-pine, bark-birch, leaf-green, leaf-autumn, fallen-leaves, moss, grass-short, soil, mud-cracked, sand-beach, sand-rippled, snow, marble-white, marble-black, marble-green, granite-gray, terrazzo, travertine, limestone, sandstone, slate, granite-rough, cobblestone, pebbles, gravel, brick-red, brick-old, brick-whitewashed, tile-subway, tile-zellige, tile-terracotta, plaster-smooth, plaster-venetian, plaster-old, stucco, concrete-smooth, concrete-rough, asphalt, paint-wall, paint-peeling, paint-rusted, car-paint-red, car-paint-blue, lacquer-black, steel-brushed, steel-galvanized, chrome, iron-cast, iron-rusty, aluminum-blasted, titanium, gold-polished, silver-worn, brass-satin, copper-hammered, copper-verdigris, linen, denim, tweed, burlap, silk, wool-knit, velvet, suede, leather-brown, leather-black, leather-old, porcelain, celadon, stoneware, plastic-gloss, plastic-textured, rubber, carbon-fiber, glass-clear, glass-frosted, glass-reeded, glass-bottle, water-calm, water-sea, ice, honey, honey-creamy, syrup, caramel, wax, skin-light, skin-tan, skin-dark, paper, cardboard, cork.
    pub surface: Option<&'a str>,
    /// Optional weather for the whole scene. Leave out to keep the existing weather. One of: rain, snow.
    pub weather: Option<&'a str>,
}
impl Fields for MakeRealisticTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("leaveOut", &self.leave_out);
        out.optional("objects", &self.objects);
        out.optional("preview", &self.preview);
        out.optional("surface", &self.surface);
        out.optional("weather", &self.weather);
    }
}

/// The settings of `Tools::material_real_size`.
#[derive(Clone, Copy, Default)]
pub struct MaterialRealSizeTool<'a> {
    /// Operation One of: set, remove, inspect.
    pub action: &'a str,
    /// Material name or UUID.
    pub material: &'a str,
    /// Bricks in one row of the picture, for rows, 1 to 4000.
    pub along: Option<i64>,
    /// Boards across the picture for boards, or rows up the picture for rows, 1 to 4000. Rows need an even number.
    pub count: Option<i64>,
    /// Run the pattern along the longer side of the object, for wood.
    pub follows_length: Option<bool>,
    /// Width in meters that one picture covers, 0.0001 to 1000. 1 when a material gets its first real size.
    pub meters: Option<f64>,
    /// Lay the pictures by the UV map at their real size, for characters and other shapes that bend.
    pub moves_with_shape: Option<bool>,
    /// How repeats are hidden. repeat lines pictures up, for weaves and grids. scatter blends patches from random places, for stone, soil and rust. boards lays count boards side by side. rows lays rows of bricks. One of: repeat, scatter, boards, rows.
    pub spread: Option<&'a str>,
    /// Turn of the pattern in degrees, clockwise, -360 to 360.
    pub turn: Option<f64>,
    /// Width in meters that the whole UV map covers, 0.0001 to 1000. Turns movesWithShape on.
    pub uv_meters: Option<f64>,
}
impl Fields for MaterialRealSizeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("material", &self.material);
        out.optional("along", &self.along);
        out.optional("count", &self.count);
        out.optional("followsLength", &self.follows_length);
        out.optional("meters", &self.meters);
        out.optional("movesWithShape", &self.moves_with_shape);
        out.optional("spread", &self.spread);
        out.optional("turn", &self.turn);
        out.optional("uvMeters", &self.uv_meters);
    }
}

/// The settings of `Tools::material_vary_copies`.
#[derive(Clone, Copy, Default)]
pub struct MaterialVaryCopiesTool<'a> {
    /// Operation One of: set, remove, inspect.
    pub action: &'a str,
    /// The materials to change or look at.
    pub materials: &'a [&'a str],
    /// Show another part of the pictures or of the pattern on each copy. Needs an opaque material with pictures that repeat.
    pub shift: Option<bool>,
    /// How far copies differ in roughness, 0 to 1. 0.35 is gentle.
    pub shine: Option<f64>,
    /// How far copies differ in brightness, and a little in warmth, 0 to 1. 0.35 is gentle.
    pub tone: Option<f64>,
}
impl Fields for MaterialVaryCopiesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("materials", &self.materials);
        out.optional("shift", &self.shift);
        out.optional("shine", &self.shine);
        out.optional("tone", &self.tone);
    }
}

/// The settings of `Tools::material_relief`.
#[derive(Clone, Copy, Default)]
pub struct MaterialReliefTool<'a> {
    /// Leave out to check every material with bumps. Required with turn.
    pub materials: Option<&'a [&'a str]>,
    /// Turn the bumps of these materials around, whatever their pictures show.
    pub turn: Option<bool>,
}
impl Fields for MaterialReliefTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("materials", &self.materials);
        out.optional("turn", &self.turn);
    }
}

/// The settings of `Tools::material_anime`.
#[derive(Clone, Copy, Default)]
pub struct MaterialAnimeTool<'a> {
    /// Operation One of: set, remove, inspect.
    pub action: &'a str,
    /// The color is multiplied by this in the deepest places. Linear red, green and blue, 0 to 1.
    pub accent_color: Option<&'a [f64]>,
    /// Where the shadow turns into the deeper accent. Used with three tones. From -1.0 to 1.0.
    pub accent_edge: Option<f64>,
    /// With figures and set: start afresh on parts that are drawn already.
    pub again: Option<bool>,
    /// A sun or lamp behind the figure gives the rim its own color, side and strength. Off, the rim takes the color of the main light.
    pub back_light: Option<bool>,
    /// Draw a line where this material meets another one on the same object. Both materials have to allow it.
    pub borders: Option<bool>,
    /// Warm light from the ground on the shadow side. From 0.0 to 1.0.
    pub bounce: Option<f64>,
    /// Shades the part as one smooth egg, so that a nose or cheek throws no hard shadow. For faces. From 0.0 to 1.0.
    pub calm: Option<f64>,
    /// Soft dark where parts meet or one lies over another, such as under a chin or a tier of cloth. Above 1 it gathers in narrow grooves and goes on to the accent color there, as between strands of hair. From 0.0 to 2.0.
    pub contact: Option<f64>,
    /// How far the soft shade reaches, in meters. From 0.001 to 10.0.
    pub contact_size: Option<f64>,
    /// Lines get thinner beyond this distance from the camera in meters. 0 keeps them the same. From 0.0 to 1000.0.
    pub fade: Option<f64>,
    /// Draw whole characters in place of materials. Everything that is parented to them, moves with their bones or is attached to a bone comes along, and skin, eyes, hair, clothes, leather, wood and metal each get the preset that fits. Clear glass stays clear, and parts that are drawn already keep their settings.
    pub figures: Option<&'a [&'a str]>,
    /// Narrow, pointed shadows where cloth folds inward. From 0.0 to 1.0.
    pub fold_shade: Option<f64>,
    /// How wide a fold is, in meters. Wider values find broad folds, small ones find fine pleats. From 0.001 to 10.0.
    pub fold_size: Option<f64>,
    /// How easily folds and creases get a line. 0 draws none. From 0.0 to 1.0.
    pub folds: Option<f64>,
    /// How firmly lines hold where something lies on this surface or hangs over it, such as hair, brows and mouth on a face. Keeps a face readable when the figure is small. From 0.0 to 1.0.
    pub frame: Option<f64>,
    /// Makes the drawn color brighter than its paint, for lamp panes, embers and magic. With bloom switched on, a halo spreads around it. From 0.0 to 4.0.
    pub glow: Option<f64>,
    /// A quiet change of brightness inside each tone. 0 keeps every tone flat. From 0.0 to 1.0.
    pub gradient: Option<f64>,
    /// Blend tones like painted washes, with richer shadows, broken highlights and warm lines that taper toward the light.
    pub illustrated: Option<bool>,
    /// The color of the lines. Linear red, green and blue, 0 to 1.
    pub ink_color: Option<&'a [f64]>,
    /// Thickness of lines inside the shape, compared with the outer one. From 0.0 to 1.0.
    pub inner_line: Option<f64>,
    /// 0 draws lines in ink, 1 in a darker shade of the surface they lie on. The outer line takes only a hint of it. From 0.0 to 1.0.
    pub inner_tint: Option<f64>,
    /// How strongly lamps color the surface. 1 is quiet, 3 a warm glow. From 0.0 to 4.0.
    pub lamp_light: Option<f64>,
    /// Thickness of the outer ink line. 0 draws no lines. From 0.0 to 4.0.
    pub line: Option<f64>,
    /// The materials to change or look at.
    pub materials: Option<&'a [&'a str]>,
    /// How far shadows deepen the color they fall on: blue hair gets a deeper blue, red hair a deeper red. The shadow and accent colors tint them on top. 0 uses only those two, and tools start there when they set one of them. From 0.0 to 1.0.
    pub own_hue: Option<f64>,
    /// A quiet, uneven pigment as on paper. From 0.0 to 1.0.
    pub paper: Option<f64>,
    /// Start from the settings for this kind of surface. face is skin that stays calm, without a shadow from the nose. leather and wood start with lighter worn edges and darker creases, stone with flecks. flat shows the plain color without lines, for clouds, glow and painted highlights. One of: cloth, skin, face, eyes, hair, leather, wood, metal, scenery, stone, flat.
    pub preset: Option<&'a str>,
    /// How strongly the shadows of other shapes fall on this one. From 0.0 to 1.0.
    pub received_shadow: Option<f64>,
    /// A bright edge on the side away from the main light. From 0.0 to 1.0.
    pub rim: Option<f64>,
    /// How far the rim light reaches in. From 0.0 to 1.0.
    pub rim_width: Option<f64>,
    /// Large flat faces of a low-poly shape take shadow as one round shape instead of tile by tile. Steep and sharp edges stay hard, and the model itself stays as it is.
    pub round_faces: Option<bool>,
    /// Draw an inner line along every edge that is marked as a seam.
    pub seam_lines: Option<bool>,
    /// The color is multiplied by this in the shadow. Linear red, green and blue, 0 to 1.
    pub shadow_color: Option<&'a [f64]>,
    /// Where light turns into shadow. Higher values give more shadow. From -1.0 to 1.0.
    pub shadow_edge: Option<f64>,
    /// Draw an inner line along every edge that is marked as sharp.
    pub sharp_lines: Option<bool>,
    /// Stepped shine: spot for leather and lacquer, band for hair, metal for brass and steel. One of: none, spot, band, metal.
    pub shine: Option<&'a str>,
    /// How large the spot or how wide the band is. From 0.0 to 1.0.
    pub shine_size: Option<f64>,
    /// How bright the stepped shine is. From 0.0 to 1.0.
    pub shine_strength: Option<f64>,
    /// 0 is a crisp edge between tones, 1 a wide blend. From 0.0 to 1.0.
    pub softness: Option<f64>,
    /// Darker and lighter flecks as in stone, bark and rough plaster. From 0.0 to 1.0.
    pub speckle: Option<f64>,
    /// How large one fleck is, in meters. From 0.0001 to 10.0.
    pub speckle_size: Option<f64>,
    /// 1 shows the plain color, 2 adds a shadow tone, 3 adds a deeper accent.
    pub tones: Option<i64>,
    /// Lighter, worn places along edges and ridges, found from the shape and broken up like brushwork. For leather, wood and painted things. 0 shows none. From 0.0 to 1.0.
    pub wear: Option<f64>,
    /// How wide the worn edge is, in meters. From 0.0001 to 10.0.
    pub wear_size: Option<f64>,
}
impl Fields for MaterialAnimeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("accentColor", &self.accent_color);
        out.optional("accentEdge", &self.accent_edge);
        out.optional("again", &self.again);
        out.optional("backLight", &self.back_light);
        out.optional("borders", &self.borders);
        out.optional("bounce", &self.bounce);
        out.optional("calm", &self.calm);
        out.optional("contact", &self.contact);
        out.optional("contactSize", &self.contact_size);
        out.optional("fade", &self.fade);
        out.optional("figures", &self.figures);
        out.optional("foldShade", &self.fold_shade);
        out.optional("foldSize", &self.fold_size);
        out.optional("folds", &self.folds);
        out.optional("frame", &self.frame);
        out.optional("glow", &self.glow);
        out.optional("gradient", &self.gradient);
        out.optional("illustrated", &self.illustrated);
        out.optional("inkColor", &self.ink_color);
        out.optional("innerLine", &self.inner_line);
        out.optional("innerTint", &self.inner_tint);
        out.optional("lampLight", &self.lamp_light);
        out.optional("line", &self.line);
        out.optional("materials", &self.materials);
        out.optional("ownHue", &self.own_hue);
        out.optional("paper", &self.paper);
        out.optional("preset", &self.preset);
        out.optional("receivedShadow", &self.received_shadow);
        out.optional("rim", &self.rim);
        out.optional("rimWidth", &self.rim_width);
        out.optional("roundFaces", &self.round_faces);
        out.optional("seamLines", &self.seam_lines);
        out.optional("shadowColor", &self.shadow_color);
        out.optional("shadowEdge", &self.shadow_edge);
        out.optional("sharpLines", &self.sharp_lines);
        out.optional("shine", &self.shine);
        out.optional("shineSize", &self.shine_size);
        out.optional("shineStrength", &self.shine_strength);
        out.optional("softness", &self.softness);
        out.optional("speckle", &self.speckle);
        out.optional("speckleSize", &self.speckle_size);
        out.optional("tones", &self.tones);
        out.optional("wear", &self.wear);
        out.optional("wearSize", &self.wear_size);
    }
}

/// The settings of `Tools::material_nodes_catalog`.
#[derive(Clone, Copy, Default)]
pub struct MaterialNodesCatalogTool<'a> {
    /// Words that the node's name, purpose or group must contain.
    pub search: Option<&'a str>,
}
impl Fields for MaterialNodesCatalogTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("search", &self.search);
    }
}

/// The settings of `Tools::material_nodes_get`.
#[derive(Clone, Copy, Default)]
pub struct MaterialNodesGetTool<'a> {
    /// Material name or UUID.
    pub material: &'a str,
}
impl Fields for MaterialNodesGetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("material", &self.material);
    }
}

/// The settings of `Tools::material_nodes_set`.
#[derive(Clone, Copy)]
pub struct MaterialNodesSetTool<'a> {
    /// Material name or UUID.
    pub material: &'a str,
    /// Up to 512 of {id, kind, name?} plus settings by key, image (name or UUID) and wrap (repeat, clampToEdge, mirroredRepeat) for imageTexture, ramp \[{position, color}\] for colorRamp, curves {all, red, green, blue: \[\[x, y\]\]} for colorCurves, position \[x, y\] on the canvas. Colors are linear. One node has the kind principledOutput.
    pub nodes: &'a Json,
    /// Mesh object whose real shape the patterns follow, by name or UUID. Empty text follows the flat UV map. By default as before.
    pub follow_object: Option<&'a str>,
    /// Connections as {from: "id.Socket", to: "id.Socket"}.
    pub links: Option<&'a Json>,
    /// Width and height of each image: 256, 512, 1024, 2048 or 4096. By default as before, or 1024.
    pub resolution: Option<i64>,
    /// Allow a new UV map on the followed object when it has none that works. Default false.
    pub unwrap: Option<bool>,
}
impl Fields for MaterialNodesSetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("material", &self.material);
        out.field("nodes", &self.nodes);
        out.optional("followObject", &self.follow_object);
        out.optional("links", &self.links);
        out.optional("resolution", &self.resolution);
        out.optional("unwrap", &self.unwrap);
    }
}

/// The settings of `Tools::material_nodes_edit`.
#[derive(Clone, Copy, Default)]
pub struct MaterialNodesEditTool<'a> {
    /// Material name or UUID.
    pub material: &'a str,
    /// Mesh object whose real shape the patterns follow, by name or UUID. Empty text follows the flat UV map. By default as before.
    pub follow_object: Option<&'a str>,
    /// Width and height of each image: 256, 512, 1024, 2048 or 4096. By default as before, or 1024.
    pub resolution: Option<i64>,
    /// Up to 512 steps. Name nodes by name, UUID, or the id given in an earlier add. {do:add, id?, kind, name?, ...}, {do:set, node, name?, ...}, {do:remove, node}, {do:connect, from, to}, {do:disconnect, to}. from and to are "node.Socket". add and set take settings by key, image (name or UUID) and wrap (repeat, clampToEdge, mirroredRepeat) for imageTexture, ramp \[{position, color}\] for colorRamp, curves {all, red, green, blue: \[\[x, y\]\]} for colorCurves, position \[x, y\] on the canvas. Colors are linear.
    pub steps: Option<&'a Json>,
    /// Allow a new UV map on the followed object when it has none that works. Default false.
    pub unwrap: Option<bool>,
}
impl Fields for MaterialNodesEditTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("material", &self.material);
        out.optional("followObject", &self.follow_object);
        out.optional("resolution", &self.resolution);
        out.optional("steps", &self.steps);
        out.optional("unwrap", &self.unwrap);
    }
}

/// The settings of `Tools::material_nodes_apply_ready`.
#[derive(Clone, Copy, Default)]
pub struct MaterialNodesApplyReadyTool<'a> {
    /// Material name or UUID.
    pub material: &'a str,
    /// Ready material One of: marble, oak, bricks, tiles, concrete, rust, hammeredCopper, leather, fabric, lava, ice, camouflage, rippleEnamel, lapisMosaic.
    pub ready: &'a str,
    /// Mesh object whose real shape the patterns follow, by name or UUID. Empty text follows the flat UV map. By default as before.
    pub follow_object: Option<&'a str>,
    /// Width and height of each image: 256, 512, 1024, 2048 or 4096. By default as before, or 1024.
    pub resolution: Option<i64>,
    /// Allow a new UV map on the followed object when it has none that works. Default false.
    pub unwrap: Option<bool>,
}
impl Fields for MaterialNodesApplyReadyTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("material", &self.material);
        out.field("ready", &self.ready);
        out.optional("followObject", &self.follow_object);
        out.optional("resolution", &self.resolution);
        out.optional("unwrap", &self.unwrap);
    }
}

/// The settings of `Tools::material_nodes_update`.
#[derive(Clone, Copy, Default)]
pub struct MaterialNodesUpdateTool<'a> {
    /// Material name or UUID.
    pub material: &'a str,
    /// Allow a new UV map on the followed object when it has none that works. Default false.
    pub unwrap: Option<bool>,
}
impl Fields for MaterialNodesUpdateTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("material", &self.material);
        out.optional("unwrap", &self.unwrap);
    }
}

/// The settings of `Tools::material_nodes_remove`.
#[derive(Clone, Copy, Default)]
pub struct MaterialNodesRemoveTool<'a> {
    /// Material name or UUID.
    pub material: &'a str,
}
impl Fields for MaterialNodesRemoveTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("material", &self.material);
    }
}

/// The settings of `Tools::object_paint`.
#[derive(Clone, Copy, Default)]
pub struct ObjectPaintTool<'a> {
    /// Operation One of: inspect, setup, stroke, fill, gradient, add_layer, change_layer, duplicate_layer, move_layer, merge_down, remove_layer, clear_layer, mask, bump, flatten, remove.
    pub action: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Tip angle in degrees.
    pub angle: Option<f64>,
    /// Layer blending One of: normal, multiply, screen, overlay, add, subtract, color.
    pub blend: Option<&'a str>,
    /// Passing a place again in the same stroke adds paint. Default false.
    pub build_up: Option<bool>,
    /// How strongly painted height shows, 0 to 0.2.
    pub bump: Option<f64>,
    /// Canvas place that clone copies from.
    pub clone_from: Option<&'a [f64]>,
    /// sRGB color, each 0 to 1.
    pub color: Option<Vector>,
    /// sRGB color at the end of a gradient. Without it the gradient fades out.
    pub end_color: Option<Vector>,
    /// Faces for region faces, named on the shape as it is edited. Everything that sculpt levels and modifiers make of them is painted.
    pub faces: Option<&'a [usize]>,
    /// Turn the tip along the stroke.
    pub follow_stroke: Option<bool>,
    /// 0 to 1.
    pub hardness: Option<f64>,
    /// 0 to 1. 0.5 is level.
    pub height: Option<f64>,
    /// Layer name or UUID. Default is the top layer.
    pub layer: Option<&'a str>,
    /// Mask change for the mask action One of: reveal, hide, invert, remove.
    pub mask: Option<&'a str>,
    /// Paint the layer's mask with this value instead of the channels. 0 hides, 1 shows.
    pub mask_value: Option<f64>,
    /// 0 to 1.
    pub metalness: Option<f64>,
    /// Also paint the other side across the object's X axis.
    pub mirror: Option<bool>,
    /// New layer name, for add_layer and change_layer.
    pub name: Option<&'a str>,
    /// Layer opacity, 0 to 1.
    pub opacity: Option<f64>,
    /// Project image to use as color.
    pub picture: Option<&'a str>,
    /// Places on the canvas from 0 at the left and top to 1 at the right and bottom. A stroke takes 1 to 4096, a gradient takes 2, and island or similar fills take 1.
    pub points: Option<&'a Json>,
    /// Place for move_layer, counted from 0 at the bottom.
    pub position: Option<i64>,
    /// Light pressure paints narrower. Default true.
    pub pressure_size: Option<bool>,
    /// Light pressure paints fainter. Default false.
    pub pressure_strength: Option<bool>,
    /// Round gradient.
    pub radial: Option<bool>,
    /// Brush radius in meters. Default is a twentieth of the object's size.
    pub radius: Option<f64>,
    /// Turn every dab at random.
    pub random_angle: Option<bool>,
    /// Part for fill and gradient. Default object, or faces when faces are given. One of: object, faces, island, similar.
    pub region: Option<&'a str>,
    /// 0 to 1.
    pub roughness: Option<f64>,
    /// How far dabs stray as a share of the brush width.
    pub scatter: Option<f64>,
    /// Variation of scatter and random turns.
    pub seed: Option<i64>,
    /// For setup: one image for each UV square (UDIM). Fixed once there are paint layers.
    pub separate_tiles: Option<bool>,
    /// Side of new maps: 256, 512, 1024, 2048 or 4096. Materials with images keep their size. Fixed once there are paint layers.
    pub size: Option<i64>,
    /// Material slot. Default 0.
    pub slot: Option<i64>,
    /// Distance between dabs as a share of the brush width.
    pub spacing: Option<f64>,
    /// Project image placed over the canvas and painted through.
    pub stencil: Option<&'a str>,
    /// Degrees.
    pub stencil_angle: Option<f64>,
    /// Center of the stencil on the canvas. Default 0.5, 0.5.
    pub stencil_center: Option<&'a [f64]>,
    /// Width of the stencil as a share of the canvas. Default 1.
    pub stencil_width: Option<f64>,
    /// 0 to 1. Default 1.
    pub strength: Option<f64>,
    /// round, square, chalk, bristle, sponge, speckle, splatter, scratches, or a project image by name or UUID.
    pub tip: Option<&'a str>,
    /// Color difference for region similar, 0 to 1. Default 0.1.
    pub tolerance: Option<f64>,
    /// For stroke. Default paint. One of: paint, erase, smear, blur, clone.
    pub tool: Option<&'a str>,
    /// For setup: give the object a new UV layout first.
    pub unwrap: Option<bool>,
    /// Direction the canvas looks from. Default front. camera uses the active camera. One of: front, back, left, right, top, bottom, camera.
    pub view: Option<&'a str>,
    /// For change_layer.
    pub visible: Option<bool>,
}
impl Fields for ObjectPaintTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.optional("angle", &self.angle);
        out.optional("blend", &self.blend);
        out.optional("buildUp", &self.build_up);
        out.optional("bump", &self.bump);
        out.optional("cloneFrom", &self.clone_from);
        out.optional("color", &self.color);
        out.optional("endColor", &self.end_color);
        out.optional("faces", &self.faces);
        out.optional("followStroke", &self.follow_stroke);
        out.optional("hardness", &self.hardness);
        out.optional("height", &self.height);
        out.optional("layer", &self.layer);
        out.optional("mask", &self.mask);
        out.optional("maskValue", &self.mask_value);
        out.optional("metalness", &self.metalness);
        out.optional("mirror", &self.mirror);
        out.optional("name", &self.name);
        out.optional("opacity", &self.opacity);
        out.optional("picture", &self.picture);
        out.optional("points", &self.points);
        out.optional("position", &self.position);
        out.optional("pressureSize", &self.pressure_size);
        out.optional("pressureStrength", &self.pressure_strength);
        out.optional("radial", &self.radial);
        out.optional("radius", &self.radius);
        out.optional("randomAngle", &self.random_angle);
        out.optional("region", &self.region);
        out.optional("roughness", &self.roughness);
        out.optional("scatter", &self.scatter);
        out.optional("seed", &self.seed);
        out.optional("separateTiles", &self.separate_tiles);
        out.optional("size", &self.size);
        out.optional("slot", &self.slot);
        out.optional("spacing", &self.spacing);
        out.optional("stencil", &self.stencil);
        out.optional("stencilAngle", &self.stencil_angle);
        out.optional("stencilCenter", &self.stencil_center);
        out.optional("stencilWidth", &self.stencil_width);
        out.optional("strength", &self.strength);
        out.optional("tip", &self.tip);
        out.optional("tolerance", &self.tolerance);
        out.optional("tool", &self.tool);
        out.optional("unwrap", &self.unwrap);
        out.optional("view", &self.view);
        out.optional("visible", &self.visible);
    }
}

/// The settings of `Tools::mesh_face_sets`.
#[derive(Clone, Copy, Default)]
pub struct MeshFaceSetsTool<'a> {
    /// Operation One of: list, fromMask, fromParts, fromUVs, fromSharpEdges, fromMaterials, grow, shrink, hide, show, isolate, remove, showAll, clear.
    pub action: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Degrees that count as a sharp edge for fromSharpEdges, 1 to 180 (default 30).
    pub angle: Option<f64>,
    /// Set number from list. Needed for grow, shrink, hide, show, isolate and remove.
    pub set: Option<i64>,
}
impl Fields for MeshFaceSetsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.optional("angle", &self.angle);
        out.optional("set", &self.set);
    }
}

/// The settings of `Tools::mesh_sculpt_mask`.
#[derive(Clone, Copy, Default)]
pub struct MeshSculptMaskTool<'a> {
    /// Operation One of: grow, shrink, blur, sharpen, cavities, edges, clear, invert, outline, extract.
    pub action: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// For outline: remove the mask there (default false).
    pub erase: Option<bool>,
    /// World position to look from, with perspective.
    pub eye: Option<Vector>,
    /// For outline: leave the far side alone (default false).
    pub front_only: Option<bool>,
    /// 3 to 512 points around the outline.
    pub points: Option<&'a [Vector]>,
    /// Repeats of grow, shrink, blur or sharpen, 1 to 64 (default 1).
    pub steps: Option<i64>,
    /// Mirror the outline across the object's X axis (default false).
    pub symmetry_x: Option<bool>,
    /// For extract: thickness in object units.
    pub thickness: Option<f64>,
    /// World direction to look in, without perspective. Give this or eye.
    pub view_direction: Option<Vector>,
}
impl Fields for MeshSculptMaskTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.optional("erase", &self.erase);
        out.optional("eye", &self.eye);
        out.optional("frontOnly", &self.front_only);
        out.optional("points", &self.points);
        out.optional("steps", &self.steps);
        out.optional("symmetryX", &self.symmetry_x);
        out.optional("thickness", &self.thickness);
        out.optional("viewDirection", &self.view_direction);
    }
}

/// The settings of `Tools::mesh_sculpt_trim`.
#[derive(Clone, Copy, Default)]
pub struct MeshSculptTrimTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// 3 to 512 points around the outline.
    pub points: &'a [Vector],
    /// Turn quads into triangles first (default true).
    pub auto_triangulate: Option<bool>,
    /// World position to look from, with perspective.
    pub eye: Option<Vector>,
    /// cut or fill (default cut). One of: cut, fill.
    pub mode: Option<&'a str>,
    /// Mirror the outline across the object's X axis (default false).
    pub symmetry_x: Option<bool>,
    /// World direction to look in, without perspective. Give this or eye.
    pub view_direction: Option<Vector>,
}
impl Fields for MeshSculptTrimTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("points", &self.points);
        out.optional("autoTriangulate", &self.auto_triangulate);
        out.optional("eye", &self.eye);
        out.optional("mode", &self.mode);
        out.optional("symmetryX", &self.symmetry_x);
        out.optional("viewDirection", &self.view_direction);
    }
}

/// The settings of `Tools::mesh_cut`.
#[derive(Clone, Copy)]
pub struct MeshCutTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// 2 to 1000 points in order. Give each a vertexID, an edgeID, a faceID with position, or a position alone.
    pub points: &'a Json,
    /// Join the last point to the first (default false). Needs three points.
    pub closed: Option<bool>,
    /// Local-space direction of sight, without perspective. Use either eye or direction.
    pub direction: Option<Vector>,
    /// Local-space position to cut from, with perspective.
    pub eye: Option<Vector>,
    /// Also cut the hidden side (default false).
    pub through: Option<bool>,
}
impl Fields for MeshCutTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("points", &self.points);
        out.optional("closed", &self.closed);
        out.optional("direction", &self.direction);
        out.optional("eye", &self.eye);
        out.optional("through", &self.through);
    }
}

/// The settings of `Tools::visibility_change`.
#[derive(Clone, Copy, Default)]
pub struct VisibilityChangeTool<'a> {
    /// What to do. 'isolate' shows only the given objects, 'endIsolation' shows everything again. One of: hide, hideOthers, reveal, isolate, endIsolation.
    pub action: &'a str,
    /// Act on mesh parts of this kind. Needs exactly one mesh object. One of: vertex, edge, face.
    pub domain: Option<&'a str>,
    /// Parts to hide, or to keep with 'hideOthers'. Hiding a vertex or edge hides every face that uses it.
    pub ids: Option<&'a [usize]>,
    /// Objects to act on. Default: the current selection. Not used by 'reveal' for objects, which reveals all, or by 'endIsolation'.
    pub objects: Option<&'a [&'a str]>,
}
impl Fields for VisibilityChangeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("domain", &self.domain);
        out.optional("ids", &self.ids);
        out.optional("objects", &self.objects);
    }
}

/// The settings of `Tools::clipboard_use`.
#[derive(Clone, Copy, Default)]
pub struct ClipboardUseTool<'a> {
    /// What to do. One of: copy, cut, paste.
    pub action: &'a str,
    /// Copy and cut: the objects. Default: the current selection.
    pub objects: Option<&'a [&'a str]>,
    /// Paste: how far to move the copy, as x, y and z. Default: none.
    pub offset: Option<&'a [f64]>,
}
impl Fields for ClipboardUseTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("objects", &self.objects);
        out.optional("offset", &self.offset);
    }
}

/// The settings of `Tools::objects_join`.
#[derive(Clone, Copy, Default)]
pub struct ObjectsJoinTool<'a> {
    /// Two or more mesh objects. The others go into the first one.
    pub objects: &'a [&'a str],
    /// Name for the joined object. Default: the name of the first one.
    pub new_name: Option<&'a str>,
}
impl Fields for ObjectsJoinTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("objects", &self.objects);
        out.optional("newName", &self.new_name);
    }
}

/// The settings of `Tools::selection_transform`.
#[derive(Clone, Copy, Default)]
pub struct SelectionTransformTool<'a> {
    /// What to do. One of: move, turn, resize.
    pub action: &'a str,
    /// Along the three directions. Move: meters. Turn: degrees for one direction, zero for the others. Resize: factors, 1 keeps the size.
    pub amount: &'a [f64],
    /// Puts the anchor at this x, y and z first. Default: where it is.
    pub anchor: Option<&'a [f64]>,
    /// The point that turn and resize work around. Default: middle. One of: middle, box, each, last, anchor.
    pub around: Option<&'a str>,
    /// Which directions X, Y and Z follow. Default: world. One of: world, object, parent, surface, anchor.
    pub directions: Option<&'a str>,
    /// Whole objects to change. Default: the selection.
    pub objects: Option<&'a [&'a str]>,
}
impl Fields for SelectionTransformTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("amount", &self.amount);
        out.optional("anchor", &self.anchor);
        out.optional("around", &self.around);
        out.optional("directions", &self.directions);
        out.optional("objects", &self.objects);
    }
}

/// The settings of `Tools::selection_region`.
#[derive(Clone, Copy)]
pub struct SelectionRegionTool<'a> {
    /// At least three points.
    pub outline: &'a Json,
    /// What happens to the selection. Default: replace. One of: replace, add, subtract.
    pub combine: Option<&'a str>,
    /// Also select what other surfaces cover. Default: false.
    pub covered: Option<bool>,
    /// Which parts. Default: face. One of: vertex, edge, face.
    pub domain: Option<&'a str>,
    /// Mesh object whose parts to select, by name or UUID. Leave out to select whole objects.
    pub object: Option<&'a str>,
}
impl Fields for SelectionRegionTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outline", &self.outline);
        out.optional("combine", &self.combine);
        out.optional("covered", &self.covered);
        out.optional("domain", &self.domain);
        out.optional("object", &self.object);
    }
}

/// The settings of `Tools::objects_edit`.
#[derive(Clone, Copy, Default)]
pub struct ObjectsEditTool<'a> {
    /// For cameras. Lens and sensor in millimeters.
    pub camera: Option<&'a Json>,
    /// For lights. Color from 0 to 1. Range in meters, 0 for no limit. Cones are for spot lights, width and height for area lights.
    pub light: Option<&'a Json>,
    /// Lock them against changes.
    pub locked: Option<bool>,
    /// Material of one slot. A material changes on every object that uses it.
    pub material: Option<&'a Json>,
    /// One modifier that they already have.
    pub modifier: Option<&'a Json>,
    /// Objects to change. Default: the selection.
    pub objects: Option<&'a [&'a str]>,
    /// Position in meters, rotation in degrees and scale, one axis at a time. With 'world' true from the world, otherwise from the parent.
    pub place: Option<&'a Json>,
    /// Include them in renders.
    pub render_visible: Option<bool>,
    /// Show them in the view.
    pub visible: Option<bool>,
}
impl Fields for ObjectsEditTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("camera", &self.camera);
        out.optional("light", &self.light);
        out.optional("locked", &self.locked);
        out.optional("material", &self.material);
        out.optional("modifier", &self.modifier);
        out.optional("objects", &self.objects);
        out.optional("place", &self.place);
        out.optional("renderVisible", &self.render_visible);
        out.optional("visible", &self.visible);
    }
}

/// The settings of `Tools::scene_arrange`.
#[derive(Clone, Copy, Default)]
pub struct SceneArrangeTool<'a> {
    /// What to move, in the order wanted. Children come along.
    pub items: &'a [&'a str],
    /// Where it goes, seen from 'target'. One of: before, after, inside.
    pub place: &'a str,
    /// Object or collection, by name or UUID.
    pub target: &'a str,
}
impl Fields for SceneArrangeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("items", &self.items);
        out.field("place", &self.place);
        out.field("target", &self.target);
    }
}

/// The settings of `Tools::uv_edit`.
#[derive(Clone, Copy, Default)]
pub struct UVEditTool<'a> {
    /// inspect reports pieces. transform moves, turns and scales. set places single corners. split cuts faces loose. rip opens edges inside a piece. stitch moves the partner piece here and joins it, weld joins both halfway. relax evens out stretch, relaxBrush does so along a path. pin and unpin hold and release corners. movePins drags pinned corners and unfolds the rest. straighten makes a grid of quads even. turnToEdge levels the longest outline edge, turnUpright points world up to the top. stack lays matching pieces on the first one. copy takes the map of another object with the same faces. One of: inspect, transform, set, split, rip, stitch, weld, relax, relaxBrush, pin, unpin, movePins, straighten, align, distribute, turnToEdge, turnUpright, pack, stack, copy.
    pub action: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Several objects can use one mesh. Allow the edit to change all of them (default false).
    pub allow_shared: Option<bool>,
    /// For distribute. One of: u, v.
    pub axis: Option<&'a str>,
    /// Two numbers, U then V. V points down.
    pub box_max: Option<&'a [f64]>,
    /// Two numbers, U then V. V points down.
    pub box_min: Option<&'a [f64]>,
    /// Face corners to work on. Every corner at the same UV point follows.
    pub corners: Option<&'a [usize]>,
    /// Turn in degrees, clockwise on screen.
    pub degrees: Option<f64>,
    /// Edges for rip, stitch and weld, or both ends of each edge for other actions.
    pub edges: Option<&'a [usize]>,
    /// For pack. Give every piece the same image detail.
    pub equalize_scale: Option<bool>,
    /// Faces to work on. The first is the active one. Without faces, edges or corners, relax and pack take the whole map.
    pub faces: Option<&'a [usize]>,
    /// For straighten. Go on through connected quads (default false).
    pub follow: Option<bool>,
    /// For relax and relaxBrush. Keep outlines in place (default true).
    pub keep_borders: Option<bool>,
    /// For pack. Keep every piece at its size.
    pub keep_scale: Option<bool>,
    /// For pack. Pieces on top of each other stay together.
    pub keep_stacks: Option<bool>,
    /// Two numbers, U then V. V points down.
    pub r#move: Option<&'a [f64]>,
    /// For pack. Pixels between pieces (default 4).
    pub padding: Option<i64>,
    /// For relaxBrush. Places in UV space, one dab each.
    pub path: Option<&'a Json>,
    /// Center of the turn and scale. Default is the middle of the selection.
    pub pivot: Option<&'a [f64]>,
    /// For set and movePins.
    pub positions: Option<&'a Json>,
    /// For relaxBrush. Radius in UV units (default 0.1).
    pub radius: Option<f64>,
    /// For pack. Default any. One of: none, quarter, any.
    pub rotation: Option<&'a str>,
    /// Two numbers, U then V. V points down.
    pub scale: Option<&'a [f64]>,
    /// For align. One of: left, right, top, bottom, centerU, centerV.
    pub side: Option<&'a str>,
    /// For copy. The object to take UVs from.
    pub source: Option<&'a str>,
    /// For relaxBrush. 0 to 1 (default 0.5).
    pub strength: Option<f64>,
    /// For pack. Image size in pixels that padding refers to (default 2048).
    pub texture_size: Option<i64>,
    /// For pack. UDIM tile to fill, 1001 to 2000 (default 1001).
    pub tile: Option<i64>,
}
impl Fields for UVEditTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.optional("allowShared", &self.allow_shared);
        out.optional("axis", &self.axis);
        out.optional("boxMax", &self.box_max);
        out.optional("boxMin", &self.box_min);
        out.optional("corners", &self.corners);
        out.optional("degrees", &self.degrees);
        out.optional("edges", &self.edges);
        out.optional("equalizeScale", &self.equalize_scale);
        out.optional("faces", &self.faces);
        out.optional("follow", &self.follow);
        out.optional("keepBorders", &self.keep_borders);
        out.optional("keepScale", &self.keep_scale);
        out.optional("keepStacks", &self.keep_stacks);
        out.optional("move", &self.r#move);
        out.optional("padding", &self.padding);
        out.optional("path", &self.path);
        out.optional("pivot", &self.pivot);
        out.optional("positions", &self.positions);
        out.optional("radius", &self.radius);
        out.optional("rotation", &self.rotation);
        out.optional("scale", &self.scale);
        out.optional("side", &self.side);
        out.optional("source", &self.source);
        out.optional("strength", &self.strength);
        out.optional("textureSize", &self.texture_size);
        out.optional("tile", &self.tile);
    }
}

/// The settings of `Tools::uv_layout_image`.
#[derive(Clone, Copy, Default)]
pub struct UVLayoutImageTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Destination .png file path.
    pub output_path: &'a str,
    /// Line color, 0 to 1 for red, green and blue (default black).
    pub color: Option<Vector>,
    /// Tint the faces (default true).
    pub filled: Option<bool>,
    /// Width and height in pixels, 64 to 8192 (default 2048).
    pub size: Option<i64>,
    /// UDIM tile, 1001 to 2000 (default 1001).
    pub tile: Option<i64>,
}
impl Fields for UVLayoutImageTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("outputPath", &self.output_path);
        out.optional("color", &self.color);
        out.optional("filled", &self.filled);
        out.optional("size", &self.size);
        out.optional("tile", &self.tile);
    }
}

/// The settings of `Tools::texture_set`.
#[derive(Clone, Copy, Default)]
pub struct TextureSetTool<'a> {
    /// 1 to 256 objects. Include every object that uses the same mesh.
    pub objects: &'a [&'a str],
    /// Give rings, frames and curved pieces extra seams in the new UV map when that leaves much less of the images empty (default true). The mesh stays as it is.
    pub cut: Option<bool>,
    /// even gives every surface the same image detail. asBefore gives more room to pieces that had finer images (default even). One of: even, asBefore.
    pub detail: Option<&'a str>,
    /// Keep the earlier UV maps beside the new one (default true).
    pub keep_maps: Option<bool>,
    /// Name of the material and the UV map (default Texture Set). Using it again on the same objects updates that material.
    pub name: Option<&'a str>,
    /// Pixels kept free around each piece, 1 to 64 (default 8).
    pub padding: Option<i64>,
    /// How pieces may turn to fit (default any). One of: none, quarter, any.
    pub rotation: Option<&'a str>,
    /// Equal pieces with the same material that lie on top of each other keep sharing one place (default true). Pass false when every surface needs its own place, such as for baked light.
    pub share_places: Option<bool>,
    /// Width of every shared image, and its height unless trim makes it flatter, 64 to 4096 (default 2048).
    pub size: Option<i64>,
    /// Make the images flatter, such as 2048 by 256, when their lower part would stay empty. Detail stays the same (default true). Pass false for square images.
    pub trim: Option<bool>,
}
impl Fields for TextureSetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("objects", &self.objects);
        out.optional("cut", &self.cut);
        out.optional("detail", &self.detail);
        out.optional("keepMaps", &self.keep_maps);
        out.optional("name", &self.name);
        out.optional("padding", &self.padding);
        out.optional("rotation", &self.rotation);
        out.optional("sharePlaces", &self.share_places);
        out.optional("size", &self.size);
        out.optional("trim", &self.trim);
    }
}

/// The settings of `Tools::detail_bake`.
#[derive(Clone, Copy, Default)]
pub struct DetailBakeTool<'a> {
    /// Instead of pairs: a low-poly object whose bake should be made again with the same detailed models and settings, such as after its mesh changed. All objects of that bake are renewed. Takes no other settings.
    pub again: Option<&'a str>,
    /// Give rings, frames and curved pieces extra seams in the new UV map when that leaves much less of the images empty (default true). The mesh stays as it is.
    pub cut: Option<bool>,
    /// How far from the low-poly surface to look for detail, in meters before the object's scale. By default it follows each object's size.
    pub distance: Option<f64>,
    /// What to bake. Default: color, roughness, metal, glow, normal, occlusion.
    pub maps: Option<&'a [&'a str]>,
    /// Instead of pairs: objects to pair by name, such as Barrel_low with Barrel_high and Barrel_high_bolts. An empty list pairs the whole scene.
    pub match_names: Option<&'a [&'a str]>,
    /// Name of the material (default Baked Textures).
    pub name: Option<&'a str>,
    /// Rays for each occlusion pixel, 4 to 256 (default 32).
    pub occlusion_samples: Option<i64>,
    /// Give all low-poly objects a new shared UV map first. By default true for several objects and false for one. Also takes apart faces that lie on each other in a UV map, which overlappingObjects in the result names.
    pub pack: Option<bool>,
    /// Pixels kept free around each piece, 1 to 64 (default 8).
    pub padding: Option<i64>,
    /// Which detailed models belong to which low-poly object.
    pub pairs: Option<&'a Json>,
    /// Width of every shared image, and its height unless trim makes it flatter, 64 to 4096 (default 2048).
    pub size: Option<i64>,
    /// Make the images flatter, such as 2048 by 256, when their lower part would stay empty. Detail stays the same (default true). Pass false for square images.
    pub trim: Option<bool>,
}
impl Fields for DetailBakeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("again", &self.again);
        out.optional("cut", &self.cut);
        out.optional("distance", &self.distance);
        out.optional("maps", &self.maps);
        out.optional("matchNames", &self.match_names);
        out.optional("name", &self.name);
        out.optional("occlusionSamples", &self.occlusion_samples);
        out.optional("pack", &self.pack);
        out.optional("padding", &self.padding);
        out.optional("pairs", &self.pairs);
        out.optional("size", &self.size);
        out.optional("trim", &self.trim);
    }
}

/// The settings of `Tools::light_bake`.
#[derive(Clone, Copy, Default)]
pub struct LightBakeTool<'a> {
    /// 1 to 256 mesh objects that share the image. Everything else in the scene still casts shadows on them.
    pub objects: &'a [&'a str],
    /// Trace light that these objects already have again with the same settings, such as after a model or a lamp changed. All objects of that bake are renewed. Takes no other settings (default false).
    pub again: Option<bool>,
    /// How often light passes on from surface to surface, 0 to 16 (default 3).
    pub bounces: Option<i64>,
    /// Where the light goes (default image). Points take only samples and bounces. One of: image, points.
    pub into: Option<&'a str>,
    /// Name of the image and the UV map (default Light).
    pub name: Option<&'a str>,
    /// Pixels kept free around each piece (default 4).
    pub padding: Option<i64>,
    /// Take baked light away from the objects instead (default false).
    pub remove: Option<bool>,
    /// Rays for each image point, 1 to 4096 (default 64). More give less noise and take longer.
    pub samples: Option<i64>,
    /// Width of the image, 64 to 2048 (default 512). Light is soft, so small images are enough.
    pub size: Option<i64>,
    /// Even out noise without crossing edges (default true).
    pub smooth: Option<bool>,
}
impl Fields for LightBakeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("objects", &self.objects);
        out.optional("again", &self.again);
        out.optional("bounces", &self.bounces);
        out.optional("into", &self.into);
        out.optional("name", &self.name);
        out.optional("padding", &self.padding);
        out.optional("remove", &self.remove);
        out.optional("samples", &self.samples);
        out.optional("size", &self.size);
        out.optional("smooth", &self.smooth);
    }
}

/// The settings of `Tools::scene_reference_picture`.
#[derive(Clone, Copy, Default)]
pub struct SceneReferencePictureTool<'a> {
    /// Operation One of: list, add, update, calibrate, duplicate, remove.
    pub action: &'a str,
    /// Stay behind the model or stand in the scene. One of: behind, inScene.
    pub depth: Option<&'a str>,
    /// Calibrate: real distance between the two points.
    pub distance: Option<f64>,
    /// Side of the model the picture faces. One of: front, back, left, right, top, bottom.
    pub facing: Option<&'a str>,
    /// Mirror left to right.
    pub flip_horizontal: Option<bool>,
    /// Mirror top to bottom.
    pub flip_vertical: Option<bool>,
    /// Calibrate: first point as \[x, y\] from the top left of the picture. It stays in place.
    pub from_: Option<&'a [f64]>,
    /// Height. The width follows unless it is given too.
    pub height: Option<f64>,
    /// Keep it from being picked or changed.
    pub locked: Option<bool>,
    /// New name.
    pub name: Option<&'a str>,
    /// Show it only when the view looks straight at it.
    pub only_straight_on: Option<bool>,
    /// 0 to 1.
    pub opacity: Option<f64>,
    /// PNG, JPEG, HEIC or TIFF file on disk. Required for add.
    pub path: Option<&'a str>,
    /// Name or UUID. Required for update, calibrate, duplicate and remove.
    pub picture: Option<&'a str>,
    /// World position of the center.
    pub position: Option<Vector>,
    /// XYZ rotation in degrees. Use this or facing.
    pub rotation_euler: Option<Vector>,
    /// Calibrate: second point.
    pub to: Option<&'a [f64]>,
    /// Show it in the editor.
    pub visible: Option<bool>,
    /// Width. The height follows unless it is given too.
    pub width: Option<f64>,
}
impl Fields for SceneReferencePictureTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("depth", &self.depth);
        out.optional("distance", &self.distance);
        out.optional("facing", &self.facing);
        out.optional("flipHorizontal", &self.flip_horizontal);
        out.optional("flipVertical", &self.flip_vertical);
        out.optional("from", &self.from_);
        out.optional("height", &self.height);
        out.optional("locked", &self.locked);
        out.optional("name", &self.name);
        out.optional("onlyStraightOn", &self.only_straight_on);
        out.optional("opacity", &self.opacity);
        out.optional("path", &self.path);
        out.optional("picture", &self.picture);
        out.optional("position", &self.position);
        out.optional("rotationEuler", &self.rotation_euler);
        out.optional("to", &self.to);
        out.optional("visible", &self.visible);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::rig_shape_weights`.
#[derive(Clone, Copy, Default)]
pub struct RigShapeWeightsTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Armature name or UUID.
    pub skeleton: &'a str,
    /// Keep volume in twists. Default: as the present binding, else false.
    pub use_dual_quaternion: Option<bool>,
}
impl Fields for RigShapeWeightsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("skeleton", &self.skeleton);
        out.optional("useDualQuaternion", &self.use_dual_quaternion);
    }
}

/// The settings of `Tools::rig_weight_tool`.
#[derive(Clone, Copy, Default)]
pub struct RigWeightToolTool<'a> {
    /// Bound mesh name or UUID.
    pub object: &'a str,
    /// Operation One of: smooth, sharpen, limit, clean, mirror, gradient.
    pub tool: &'a str,
    /// gradient: bone name or UUID.
    pub bone: Option<&'a str>,
    /// limit: most bones per vertex, 1 to 4, default 4.
    pub bones: Option<i64>,
    /// gradient: world position without weight.
    pub end: Option<Vector>,
    /// mirror: the side to copy from. Default: the left side of the armature. One of: +X, -X.
    pub from_: Option<&'a str>,
    /// gradient: around start instead of along the line.
    pub radial: Option<bool>,
    /// smooth and sharpen: 1 to 200, default 3.
    pub repeats: Option<i64>,
    /// gradient: world position with full weight.
    pub start: Option<Vector>,
    /// smooth and sharpen: 0 to 1, default 0.5.
    pub strength: Option<f64>,
    /// clean: remove weights below this, default 0.01.
    pub threshold: Option<f64>,
    /// Only these vertices. IDs start at 1. Default all.
    pub vertex_i_ds: Option<&'a [usize]>,
}
impl Fields for RigWeightToolTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("tool", &self.tool);
        out.optional("bone", &self.bone);
        out.optional("bones", &self.bones);
        out.optional("end", &self.end);
        out.optional("from", &self.from_);
        out.optional("radial", &self.radial);
        out.optional("repeats", &self.repeats);
        out.optional("start", &self.start);
        out.optional("strength", &self.strength);
        out.optional("threshold", &self.threshold);
        out.optional("vertexIDs", &self.vertex_i_ds);
    }
}

/// The settings of `Tools::rig_weight_stroke`.
#[derive(Clone, Copy, Default)]
pub struct RigWeightStrokeTool<'a> {
    /// Bone name or UUID.
    pub bone: &'a str,
    /// Bound mesh name or UUID.
    pub object: &'a str,
    /// Brush centers, 1 to 10000.
    pub points: &'a [Vector],
    /// Paint the other side as well.
    pub mirrored: Option<bool>,
    /// Default add. One of: add, subtract, smooth, set.
    pub mode: Option<&'a str>,
    /// Meters, default 0.1.
    pub radius: Option<f64>,
    /// 0 to 1, default 0.5.
    pub strength: Option<f64>,
}
impl Fields for RigWeightStrokeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("bone", &self.bone);
        out.field("object", &self.object);
        out.field("points", &self.points);
        out.optional("mirrored", &self.mirrored);
        out.optional("mode", &self.mode);
        out.optional("radius", &self.radius);
        out.optional("strength", &self.strength);
    }
}

/// The settings of `Tools::rig_pose_edit`.
#[derive(Clone, Copy, Default)]
pub struct RigPoseEditTool<'a> {
    /// Operation One of: rotate, move, scale, reset, mirror, save, blend, inBetween.
    pub action: &'a str,
    /// Armature name or UUID.
    pub skeleton: &'a str,
    /// blend and inBetween: 0 to 1, default 0.5.
    pub amount: Option<f64>,
    /// rotate: world axis.
    pub axis: Option<Vector>,
    /// Bone names or UUIDs. reset, mirror, save, blend and inBetween use all bones when omitted.
    pub bones: Option<&'a [&'a str]>,
    /// Write keys into this clip.
    pub clip: Option<&'a str>,
    /// rotate: angle about each bone's own head.
    pub degrees: Option<f64>,
    /// scale: factors along each bone's own axes.
    pub factor: Option<Vector>,
    /// move: turn this many bones above, 1 to 32, when the bone has no IK.
    pub follow_chain: Option<i64>,
    /// Frame of the keys. Needs clip.
    pub frame: Option<i64>,
    /// rotate, move and scale: measure from the rest pose instead of adding to the present one. Default false.
    pub from_rest: Option<bool>,
    /// move: world offset in meters.
    pub offset: Option<Vector>,
    /// blend: name or UUID of a saved pose. save: a new name.
    pub pose: Option<&'a str>,
}
impl Fields for RigPoseEditTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("skeleton", &self.skeleton);
        out.optional("amount", &self.amount);
        out.optional("axis", &self.axis);
        out.optional("bones", &self.bones);
        out.optional("clip", &self.clip);
        out.optional("degrees", &self.degrees);
        out.optional("factor", &self.factor);
        out.optional("followChain", &self.follow_chain);
        out.optional("frame", &self.frame);
        out.optional("fromRest", &self.from_rest);
        out.optional("offset", &self.offset);
        out.optional("pose", &self.pose);
    }
}

/// The settings of `Tools::rig_bone_relation`.
#[derive(Clone, Copy, Default)]
pub struct RigBoneRelationTool<'a> {
    /// Operation One of: set, remove, list.
    pub action: &'a str,
    /// Armature name or UUID.
    pub skeleton: &'a str,
    /// dampedTrack: bone axis, default +Y. One of: -Z, +Z, +X, -X, +Y, -Y.
    pub aim_axis: Option<&'a str>,
    /// Bone name or UUID.
    pub bone: Option<&'a str>,
    /// splineIK: number of bones, 1 to 128.
    pub chain_length: Option<i64>,
    /// UUID or name of an existing constraint, to change or remove it.
    pub constraint: Option<&'a str>,
    /// splineIK: curve object name or UUID.
    pub curve: Option<&'a str>,
    /// Default true.
    pub enabled: Option<bool>,
    /// copyRotation: copy the turn from rest instead of the world direction. Default true.
    pub from_rest: Option<bool>,
    /// 0 to 1, default 1.
    pub influence: Option<f64>,
    /// stretchTo: get thinner when longer. Default true.
    pub keep_volume: Option<bool>,
    /// Constraint One of: dampedTrack, limitRotation, copyRotation, stretchTo, splineIK.
    pub kind: Option<&'a str>,
    /// limitRotation: largest angles from rest.
    pub max_degrees: Option<Vector>,
    /// limitRotation: smallest angles from rest.
    pub min_degrees: Option<Vector>,
    /// Name shown in the app.
    pub name: Option<&'a str>,
    /// splineIK: fill the whole curve. Default false.
    pub stretch: Option<bool>,
    /// dampedTrack, stretchTo and copyRotation: bone name or UUID.
    pub target_bone: Option<&'a str>,
    /// dampedTrack and stretchTo: object name or UUID.
    pub target_object: Option<&'a str>,
    /// dampedTrack and stretchTo: world position.
    pub target_position: Option<Vector>,
    /// splineIK: twist from start to end.
    pub twist_degrees: Option<f64>,
}
impl Fields for RigBoneRelationTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("skeleton", &self.skeleton);
        out.optional("aimAxis", &self.aim_axis);
        out.optional("bone", &self.bone);
        out.optional("chainLength", &self.chain_length);
        out.optional("constraint", &self.constraint);
        out.optional("curve", &self.curve);
        out.optional("enabled", &self.enabled);
        out.optional("fromRest", &self.from_rest);
        out.optional("influence", &self.influence);
        out.optional("keepVolume", &self.keep_volume);
        out.optional("kind", &self.kind);
        out.optional("maxDegrees", &self.max_degrees);
        out.optional("minDegrees", &self.min_degrees);
        out.optional("name", &self.name);
        out.optional("stretch", &self.stretch);
        out.optional("targetBone", &self.target_bone);
        out.optional("targetObject", &self.target_object);
        out.optional("targetPosition", &self.target_position);
        out.optional("twistDegrees", &self.twist_degrees);
    }
}

/// The settings of `Tools::rig_add_human`.
#[derive(Clone, Copy, Default)]
pub struct RigAddHumanTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    pub markers: Option<&'a Json>,
    /// Armature name.
    pub name: Option<&'a str>,
    /// Return the markers without changing the document.
    pub preview: Option<bool>,
}
impl Fields for RigAddHumanTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("markers", &self.markers);
        out.optional("name", &self.name);
        out.optional("preview", &self.preview);
    }
}

/// The settings of `Tools::motion_trails`.
#[derive(Clone, Copy, Default)]
pub struct MotionTrailsTool<'a> {
    /// Bone names or UUIDs. The path follows the tail.
    pub bones: Option<&'a [&'a str]>,
    /// Clip name or UUID. Default the active clip.
    pub clip: Option<&'a str>,
    /// Default the clip end.
    pub end_frame: Option<i64>,
    /// Object names or UUIDs.
    pub objects: Option<&'a [&'a str]>,
    /// Armature of the bones.
    pub skeleton: Option<&'a str>,
    /// Default the clip start.
    pub start_frame: Option<i64>,
}
impl Fields for MotionTrailsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bones", &self.bones);
        out.optional("clip", &self.clip);
        out.optional("endFrame", &self.end_frame);
        out.optional("objects", &self.objects);
        out.optional("skeleton", &self.skeleton);
        out.optional("startFrame", &self.start_frame);
    }
}

/// The settings of `Tools::rig_get_weights`.
#[derive(Clone, Copy, Default)]
pub struct RigGetWeightsTool<'a> {
    /// Bound mesh name or UUID.
    pub object: &'a str,
    /// Go on behind this vertex ID, for long lists.
    pub after: Option<i64>,
    /// Only points that this bone moves. Name or UUID.
    pub bone: Option<&'a str>,
    /// 1 to 5000 points, default 500.
    pub limit: Option<i64>,
    /// Only these. Default all.
    pub vertex_i_ds: Option<&'a [usize]>,
}
impl Fields for RigGetWeightsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("after", &self.after);
        out.optional("bone", &self.bone);
        out.optional("limit", &self.limit);
        out.optional("vertexIDs", &self.vertex_i_ds);
    }
}

/// The settings of `Tools::rig_set_weights`.
#[derive(Clone, Copy)]
pub struct RigSetWeightsTool<'a> {
    /// Mesh name or UUID.
    pub object: &'a str,
    /// Groups of points. A later group wins.
    pub weights: &'a Json,
    /// Armature name or UUID. Default: the one the mesh follows.
    pub skeleton: Option<&'a str>,
}
impl Fields for RigSetWeightsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("weights", &self.weights);
        out.optional("skeleton", &self.skeleton);
    }
}

/// The settings of `Tools::character_add`.
#[derive(Clone, Copy, Default)]
pub struct CharacterAddTool<'a> {
    /// Name of the character. The armature is called '\<name> Rig' and the clips '\<name> Walk' and so on.
    pub name: &'a str,
    pub arm_marks: Option<&'a Json>,
    /// Shape exposed knees and calves between shorts and ankle shoes. Requires medium or higher detail. Default false.
    pub bare_legs: Option<bool>,
    /// Blinks by itself, about every four seconds in clips of two seconds or more. Needs expressions. Change it later with face_slider_edit. Default true.
    pub blinks: Option<bool>,
    /// Proportions to begin with. Default hero. One of: hero, tall, small, stocky, realistic.
    pub build: Option<&'a str>,
    pub colors: Option<&'a Json>,
    /// lowPoly has about 820 triangles, a simple face and a simple hand. medium, high and highest have a face, folds in the clothes and separate fingers, with about 17,000, 65,000 and 250,000 triangles. All take the same moves. Default lowPoly. One of: lowPoly, medium, high, highest.
    pub detail: Option<&'a str>,
    /// Gives the face shape keys with the names of ARKit: eyeBlinkLeft, eyeBlinkRight, jawOpen, mouthSmileLeft, mouthSmileRight, browInnerUp, browOuterUpLeft, browOuterUpRight, browDownLeft, browDownRight. Left and right are the character's own. Move them with face_slider_edit or shape_key_edit; GLB, FBX and USD keep them. Default true.
    pub expressions: Option<bool>,
    /// Start with an editable anime face. Use resolute for focused eyes, defiant for narrow eyes and red lips, or atelier for shaded cheeks and a more angular gaze. Requires medium detail or above. Omit faceStyle or choose anime. One of: classic, fighter, gentle, resolute, defiant, atelier.
    pub face_preset: Option<&'a str>,
    /// natural, or anime: a drawn face with large eyes and lashes on a grown-up body, which character_face can shape. anime needs medium detail or more. Default natural. One of: natural, anime.
    pub face_style: Option<&'a str>,
    /// Frames per second of the clips. Default 30.
    pub fps: Option<i64>,
    /// Hair that an anime figure starts with. Change it later with character_hair. Default layered; none leaves it out. One of: twinBraids, flowing, layered, highPonytail, ribbonBraids, none.
    pub hair: Option<&'a str>,
    pub hands: Option<&'a Json>,
    /// Head as a share of the height, 0.10 to 0.42. Bigger looks younger and cuter. Default from the build.
    pub head: Option<f64>,
    /// Meters from the soles to the crown, 0.1 to 20. Defaults to 1.72 with a picture, otherwise from the build, such as 1.5 for hero.
    pub height: Option<f64>,
    /// Floor to hip joint as a share of the height, 0.25 to 0.60. Default from the build.
    pub legs: Option<f64>,
    /// Make an editable mallet and two fitted motions, shoulderCarry and carryWalk. Requires individual fingers. Default false.
    pub mallet: Option<bool>,
    /// With picture, also key the estimated arms, head tilt and stance in a separate editable Picture Pose clip. Needs both elbows and wrists visible. Default false. Does not infer props or grips.
    pub match_pose: Option<bool>,
    /// Ready moves, one clip for each. Default idle, walk, run, jump and attack. Try wave, nod, shakeHead, point, cheer, sitDown, talk or dance for unarmed gestures. Flips fall at real gravity. shoulderCarry and carryWalk hold a long tool over the right shoulder. Attach the tool to Hand.R with object_attach_to_bone and place hand. Weapon moves close the hands: swordReady and swordSlash hold a one-handed weapon on the right, twoHandReady and twoHandChop hold one handle in both hands, bowReady and bowShot hold a bow on the left and draw it to the chin with the right hand, staffReady and staffStrike hold a staff with the hands apart. rifleReady, rifleAim, rifleFire, rifleReload and rifleRun hold a rifle in both hands, and pistolReady, pistolAim, pistolFire, pistolReload and pistolRun a pistol. The left hand takes out the magazine, brings a full one from the belt and loads.
    pub moves: Option<&'a [&'a str]>,
    /// Existing reference picture name or UUID. One front-facing person, head to boots. Creates a fitted starter rig with a preset wardrobe. Defaults to medium detail and anime. Explicit proportions and colors override the estimates.
    pub picture: Option<&'a str>,
    pub picture_hands: Option<&'a Json>,
    /// Add a skirt with editable swing in every move. storybook includes a buttoned blouse, puff sleeves, gloves, a bodice, belt, overskirt and laced boots. For storybook, top tints the train, bottom the dress and shoes the leather. Requires full hands. One of: layeredSkirt, cardSkirt, storybook.
    pub skirt: Option<&'a str>,
    /// Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs.
    pub speed: Option<f64>,
    /// How the moves feel. Default natural. One of: natural, bouncy, heavy.
    pub style: Option<&'a str>,
    /// Where the soles stand, in meters. Omit to find open floor space near the origin. Pass \[0, 0, 0\] to force the origin.
    pub translation: Option<Vector>,
    /// Turn to the left, seen from above. Default 0, facing +Z.
    pub turn_degrees: Option<f64>,
    /// 0.6 is thin, 1 ordinary, 1.8 very broad. Default from the build.
    pub width: Option<f64>,
}
impl Fields for CharacterAddTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("name", &self.name);
        out.optional("armMarks", &self.arm_marks);
        out.optional("bareLegs", &self.bare_legs);
        out.optional("blinks", &self.blinks);
        out.optional("build", &self.build);
        out.optional("colors", &self.colors);
        out.optional("detail", &self.detail);
        out.optional("expressions", &self.expressions);
        out.optional("facePreset", &self.face_preset);
        out.optional("faceStyle", &self.face_style);
        out.optional("fps", &self.fps);
        out.optional("hair", &self.hair);
        out.optional("hands", &self.hands);
        out.optional("head", &self.head);
        out.optional("height", &self.height);
        out.optional("legs", &self.legs);
        out.optional("mallet", &self.mallet);
        out.optional("matchPose", &self.match_pose);
        out.optional("moves", &self.moves);
        out.optional("picture", &self.picture);
        out.optional("pictureHands", &self.picture_hands);
        out.optional("skirt", &self.skirt);
        out.optional("speed", &self.speed);
        out.optional("style", &self.style);
        out.optional("translation", &self.translation);
        out.optional("turnDegrees", &self.turn_degrees);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::character_moves`.
#[derive(Clone, Copy, Default)]
pub struct CharacterMovesTool<'a> {
    /// Name or UUID of the armature, or of the mesh that follows it.
    pub skeleton: &'a str,
    /// Optional loose mesh name or UUID. shoulderCarry and carryWalk pick it up in the right hand. Model the handle along its longest local axis with the origin at the grip. Full hands close on the mesh. Other clips leave it alone.
    pub carry_object: Option<&'a str>,
    /// Frames per second of the clips. Default 30.
    pub fps: Option<i64>,
    /// Ready moves, one clip for each. Default idle, walk, run, jump and attack. Try wave, nod, shakeHead, point, cheer, sitDown, talk or dance for unarmed gestures. Flips fall at real gravity. shoulderCarry and carryWalk hold a long tool over the right shoulder. Attach the tool to Hand.R with object_attach_to_bone and place hand. Weapon moves close the hands: swordReady and swordSlash hold a one-handed weapon on the right, twoHandReady and twoHandChop hold one handle in both hands, bowReady and bowShot hold a bow on the left and draw it to the chin with the right hand, staffReady and staffStrike hold a staff with the hands apart. rifleReady, rifleAim, rifleFire, rifleReload and rifleRun hold a rifle in both hands, and pistolReady, pistolAim, pistolFire, pistolReload and pistolRun a pistol. The left hand takes out the magazine, brings a full one from the belt and loads.
    pub moves: Option<&'a [&'a str]>,
    /// First word of the clip names. Default the name of the character.
    pub name: Option<&'a str>,
    /// Make clips anew that already have these names. Default false.
    pub replace: Option<bool>,
    /// Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs.
    pub speed: Option<f64>,
    /// How the moves feel. Default natural. One of: natural, bouncy, heavy.
    pub style: Option<&'a str>,
}
impl Fields for CharacterMovesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeleton", &self.skeleton);
        out.optional("carryObject", &self.carry_object);
        out.optional("fps", &self.fps);
        out.optional("moves", &self.moves);
        out.optional("name", &self.name);
        out.optional("replace", &self.replace);
        out.optional("speed", &self.speed);
        out.optional("style", &self.style);
    }
}

/// The settings of `Tools::character_gun`.
#[derive(Clone, Copy, Default)]
pub struct CharacterGunTool<'a> {
    /// Which gun. The other kind is hidden if the hand holds it already. One of: rifle, pistol.
    pub gun: &'a str,
    /// Name or UUID of the armature, or of the mesh that follows it.
    pub skeleton: &'a str,
    /// Frames per second of the clips. Default 30.
    pub fps: Option<i64>,
    /// Default all five moves of this gun.
    pub moves: Option<&'a [&'a str]>,
    /// Make clips anew that already have these names. Default false.
    pub replace: Option<bool>,
    /// Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs.
    pub speed: Option<f64>,
    /// How the moves feel. Default natural. One of: natural, bouncy, heavy.
    pub style: Option<&'a str>,
}
impl Fields for CharacterGunTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("gun", &self.gun);
        out.field("skeleton", &self.skeleton);
        out.optional("fps", &self.fps);
        out.optional("moves", &self.moves);
        out.optional("replace", &self.replace);
        out.optional("speed", &self.speed);
        out.optional("style", &self.style);
    }
}

/// The settings of `Tools::motion_check`.
#[derive(Clone, Copy, Default)]
pub struct MotionCheckTool<'a> {
    /// Default all clips that move the armature.
    pub clips: Option<&'a [&'a str]>,
    /// Name or UUID of the armature, or of the mesh that follows it. Leave out to check every armature.
    pub skeleton: Option<&'a str>,
    /// Meters per second at which your game moves the character in these clips. By default the speed that suits the feet best is found and given.
    pub speed: Option<f64>,
}
impl Fields for MotionCheckTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("clips", &self.clips);
        out.optional("skeleton", &self.skeleton);
        out.optional("speed", &self.speed);
    }
}

/// The settings of `Tools::character_studio_recipe`.
#[derive(Clone, Copy, Default)]
pub struct CharacterStudioRecipeTool<'a> {
    /// Native recipe settings. Objects merge, arrays replace, null clears optional fields. Configure breastDynamics, lowerBodyDynamics and upperBodyDynamics separately.
    pub changes: Option<&'a Json>,
    /// Replace the face style and sliders before merging changes.face.settings. Omit to keep the current face. One of: natural, classic, fighter, gentle, resolute, defiant, atelier.
    pub face_preset: Option<&'a str>,
    /// Read the retained motion fraction on chest (default), glutes, thighs, abdomen, waist or upperArms after edits. Use rig_get_weights for actual skin weights.
    pub mask_samples: Option<&'a Json>,
    /// Starting design. One of: Mira, Theo, Aya, Kai.
    pub preset: Option<&'a str>,
    /// Complete editable draft returned by character_studio_recipe or character_studio_open.
    pub recipe: Option<&'a Json>,
}
impl Fields for CharacterStudioRecipeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("changes", &self.changes);
        out.optional("facePreset", &self.face_preset);
        out.optional("maskSamples", &self.mask_samples);
        out.optional("preset", &self.preset);
        out.optional("recipe", &self.recipe);
    }
}

/// The settings of `Tools::character_studio_open`.
#[derive(Clone, Copy, Default)]
pub struct CharacterStudioOpenTool<'a> {
    /// Existing .mpcharacter file.
    pub input_path: &'a str,
}
impl Fields for CharacterStudioOpenTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("inputPath", &self.input_path);
    }
}

/// The settings of `Tools::character_studio_save`.
#[derive(Clone, Copy)]
pub struct CharacterStudioSaveTool<'a> {
    /// New .mpcharacter file.
    pub output_path: &'a str,
    /// Complete editable draft returned by character_studio_recipe or character_studio_open.
    pub recipe: &'a Json,
}
impl Fields for CharacterStudioSaveTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outputPath", &self.output_path);
        out.field("recipe", &self.recipe);
    }
}

/// The settings of `Tools::character_studio_keys`.
#[derive(Clone, Copy)]
pub struct CharacterStudioKeysTool<'a> {
    /// Complete editable draft returned by character_studio_recipe or character_studio_open.
    pub recipe: &'a Json,
    /// Face, eye, hand or joint region. One of: face, eye, hand, leftArm, rightArm, spine, leftWrist, rightWrist, head, leftLeg, rightLeg, leftFoot, rightFoot.
    pub track: &'a str,
    /// Default list. Replace moves a key when given fromFrame. One of: list, add, replace, delete, clear.
    pub action: Option<&'a str>,
    /// Patch to a sampled or existing pose. Face uses smileL/R, lidL/R, browL/R, jaw. Eye takes gaze \[x,y\] and squint. Hand takes gesture, fingers and optional only. An explicit gesture resets the fingers before applying overrides. Use source to follow the original motion. Pose takes degrees and centimeters dictionaries.
    pub cue: Option<&'a Json>,
    /// Destination or sampled frame. Required for add, replace and delete.
    pub frame: Option<i64>,
    /// Original frame to move from, only with replace.
    pub from_frame: Option<i64>,
    /// Wearer's side, required only for eye and hand. One of: left, right.
    pub side: Option<&'a str>,
}
impl Fields for CharacterStudioKeysTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("recipe", &self.recipe);
        out.field("track", &self.track);
        out.optional("action", &self.action);
        out.optional("cue", &self.cue);
        out.optional("frame", &self.frame);
        out.optional("fromFrame", &self.from_frame);
        out.optional("side", &self.side);
    }
}

/// The settings of `Tools::character_studio_shape`.
#[derive(Clone, Copy)]
pub struct CharacterStudioShapeTool<'a> {
    /// Complete editable draft returned by character_studio_recipe or character_studio_open.
    pub recipe: &'a Json,
    /// Protected controls, skipped on reset.
    pub locked: Option<&'a [&'a str]>,
    /// Reset these unlocked controls to neutral.
    pub reset: Option<&'a [&'a str]>,
    pub values: Option<&'a Json>,
}
impl Fields for CharacterStudioShapeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("recipe", &self.recipe);
        out.optional("locked", &self.locked);
        out.optional("reset", &self.reset);
        out.optional("values", &self.values);
    }
}

/// The settings of `Tools::character_studio_groom`.
#[derive(Clone, Copy)]
pub struct CharacterStudioGroomTool<'a> {
    /// Complete editable draft returned by character_studio_recipe or character_studio_open.
    pub recipe: &'a Json,
    /// Set bend offset on guides having at least three points, each component -0.5 to 0.5.
    pub bend: Option<Vector>,
    /// Remove selected strokes without moving handles.
    pub clear_comb: Option<bool>,
    /// One or more distinct guide indices for handle, comb or lock edits.
    pub guides: Option<&'a [usize]>,
    /// Omit for the layer list. Use an exact layer name to inspect or edit.
    pub layer: Option<&'a str>,
    /// Add to the current comb length. Native length is limited to 0.65 through 1.45.
    pub length_delta: Option<f64>,
    /// Set protection for these guides on both sides in a separate call. Unlock before editing or resetting. Locks require recipe version 6.
    pub locked: Option<bool>,
    /// Reflect the new comb stroke or reset on the opposite side.
    pub mirror: Option<bool>,
    /// Layer control names to numbers. Null restores one control.
    pub numbers: Option<&'a Json>,
    /// Restore all settings and handles of this layer.
    pub reset: Option<bool>,
    /// Wearer's side. Default linked. Select one side to comb a mirrored lock. One of: left, right, linked.
    pub side: Option<&'a str>,
    /// Add this comb stroke across the selected guides, each component -1 to 1.
    pub sweep: Option<Vector>,
    /// Set tip offset in head heights, each component -0.5 to 0.5.
    pub tip: Option<Vector>,
}
impl Fields for CharacterStudioGroomTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("recipe", &self.recipe);
        out.optional("bend", &self.bend);
        out.optional("clearComb", &self.clear_comb);
        out.optional("guides", &self.guides);
        out.optional("layer", &self.layer);
        out.optional("lengthDelta", &self.length_delta);
        out.optional("locked", &self.locked);
        out.optional("mirror", &self.mirror);
        out.optional("numbers", &self.numbers);
        out.optional("reset", &self.reset);
        out.optional("side", &self.side);
        out.optional("sweep", &self.sweep);
        out.optional("tip", &self.tip);
    }
}

/// The settings of `Tools::character_studio_fit`.
#[derive(Clone, Copy)]
pub struct CharacterStudioFitTool<'a> {
    /// Complete editable draft returned by character_studio_recipe or character_studio_open.
    pub recipe: &'a Json,
    /// Default pose. Measure one frame, check clearance or review a native correction. One of: pose, measure, ease, motion, refine, wear, arm, hem, reset, strength.
    pub action: Option<&'a str>,
    /// For measure and wear, check all frames instead of training frames.
    pub all_frames: Option<bool>,
    /// For strength, scale an existing fit from 0 to 1.
    pub amount: Option<f64>,
    /// Wrist bend adjustment in degrees.
    pub bend: Option<f64>,
    /// Pose adjustment budget, 1 to 10 mm. Default 6.
    pub budget_mm: Option<f64>,
    /// Compare the chosen piece across playable frames. Default frame. One of: frame, keys, sample, all.
    pub coverage: Option<&'a str>,
    /// Playable frame for pose or hem, default zero.
    pub frame: Option<i64>,
    /// For pose, request a local adjustment of one piece. Required for reset and strength. One of: shirt, jacket, boots, gloves.
    pub garment: Option<&'a str>,
    /// For hem, compare against this much opening in mm, 0 through 6.
    pub hem_room_mm: Option<i64>,
    /// Arm lift adjustment in degrees.
    pub lift: Option<f64>,
    /// Motion or wear offset limit, 2 to 16 mm. Default 14.
    pub limit_mm: Option<f64>,
    /// Target one contact region of the chosen garment. One of: Left sleeve, Right sleeve, Torso, Hip / hem.
    pub region: Option<&'a str>,
    /// For arm, wearer’s side. One of: left, right.
    pub side: Option<&'a str>,
}
impl Fields for CharacterStudioFitTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("recipe", &self.recipe);
        out.optional("action", &self.action);
        out.optional("allFrames", &self.all_frames);
        out.optional("amount", &self.amount);
        out.optional("bend", &self.bend);
        out.optional("budgetMM", &self.budget_mm);
        out.optional("coverage", &self.coverage);
        out.optional("frame", &self.frame);
        out.optional("garment", &self.garment);
        out.optional("hemRoomMM", &self.hem_room_mm);
        out.optional("lift", &self.lift);
        out.optional("limitMM", &self.limit_mm);
        out.optional("region", &self.region);
        out.optional("side", &self.side);
    }
}

/// The settings of `Tools::character_studio_preview`.
#[derive(Clone, Copy)]
pub struct CharacterStudioPreviewTool<'a> {
    /// Complete editable draft returned by character_studio_recipe or character_studio_open.
    pub recipe: &'a Json,
    /// Degrees around the wearer. Default 0. Use -90 for editProfile, 0 for editFigure or 0 and ±35 for editPortrait.
    pub azimuth: Option<f64>,
    /// Include the inline PNG. False reports only measurements and timing.
    pub capture: Option<bool>,
    /// In editPortrait or editProfile, inspect the form in neutral clay without changing the materials.
    pub clay: Option<bool>,
    /// Playable frame starting at zero. Omit for the standing pose.
    pub frame: Option<i64>,
    /// In editPortrait or editProfile, omit hair from the image and depth test. The recipe is unchanged.
    pub hide_hair: Option<bool>,
    /// Override portrait materials for this preview only. Omit to follow the recipe. False temporarily shows the plain materials.
    pub portrait_materials: Option<bool>,
    /// Square image side from 64 to 1024 pixels. Default 384.
    pub size: Option<i64>,
    /// Camera crop. Default body. Editor views ignore standing posture and lock the camera. Omit frame for those views. One of: body, portrait, leftHand, rightHand, editFigure, editPortrait, editProfile.
    pub view: Option<&'a str>,
    /// Crop magnification from 0.5 to 3. Default 1.45 for editPortrait and editProfile, otherwise 1. Hands use fixed magnification.
    pub zoom: Option<f64>,
}
impl Fields for CharacterStudioPreviewTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("recipe", &self.recipe);
        out.optional("azimuth", &self.azimuth);
        out.optional("capture", &self.capture);
        out.optional("clay", &self.clay);
        out.optional("frame", &self.frame);
        out.optional("hideHair", &self.hide_hair);
        out.optional("portraitMaterials", &self.portrait_materials);
        out.optional("size", &self.size);
        out.optional("view", &self.view);
        out.optional("zoom", &self.zoom);
    }
}

/// The settings of `Tools::character_studio_export`.
#[derive(Clone, Copy, Default)]
pub struct CharacterStudioExportTool<'a> {
    /// Only after approval, return the exact review ID for this character and delivery report.
    pub accept_review: Option<&'a str>,
    /// Body or armature name or UUID from character_studio_inspect.
    pub character: Option<&'a str>,
    /// New .glb file. Omit for in-memory verification and loss review.
    pub output_path: Option<&'a str>,
    /// Complete editable draft returned by character_studio_recipe or character_studio_open.
    pub recipe: Option<&'a Json>,
}
impl Fields for CharacterStudioExportTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("acceptReview", &self.accept_review);
        out.optional("character", &self.character);
        out.optional("outputPath", &self.output_path);
        out.optional("recipe", &self.recipe);
    }
}

/// The settings of `Tools::character_studio_inspect`.
#[derive(Clone, Copy, Default)]
pub struct CharacterStudioInspectTool<'a> {
    /// Body or armature name or UUID. Inspection, paired photo fitting and skin relighting also accept a Head II mesh name or portraitID from character_studio_inspect.
    pub character: Option<&'a str>,
}
impl Fields for CharacterStudioInspectTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("character", &self.character);
    }
}

/// The settings of `Tools::animal_add`.
#[derive(Clone, Copy, Default)]
pub struct AnimalAddTool<'a> {
    /// Name of the animal. The armature is called '\<name> Rig' and the clips '\<name> Walk' and so on.
    pub name: &'a str,
    /// The animal to begin with. Default dog. One of: dog, horse, deer.
    pub animal: Option<&'a str>,
    /// Antlers on the head.
    pub antlers: Option<bool>,
    /// How high the wrists and heels are, as a share of the leg, 0.3 to 0.65. Higher looks more like a runner. Default from the animal.
    pub cannon: Option<f64>,
    pub colors: Option<&'a Json>,
    /// Length of the ears, 0.03 to 0.45. As a share of the shoulder height. Default from the animal.
    pub ears: Option<f64>,
    /// Frames per second of the clips. Default 30.
    pub fps: Option<i64>,
    /// Length of the head, 0.18 to 0.6. As a share of the shoulder height. Default from the animal.
    pub head: Option<f64>,
    /// How far the nose points down, -20 to 75. In degrees. Default from the animal.
    pub head_angle: Option<f64>,
    /// Meters from the floor to the top of the shoulders, 0.12 to 20. Default 0.6 for a dog, 1.6 for a horse and 1.05 for a deer.
    pub height: Option<f64>,
    /// Hooves in place of paws. It also changes how the animal walks and gallops.
    pub hooves: Option<bool>,
    /// Floor to elbow, 0.32 to 0.68. As a share of the shoulder height. Default from the animal.
    pub legs: Option<f64>,
    /// Hip joint to shoulder joint, 0.5 to 1.4. As a share of the shoulder height. Default from the animal.
    pub length: Option<f64>,
    /// A mane and a long tail of hair.
    pub mane: Option<bool>,
    /// One clip for each. Default all of them. idle, walk, trot and run loop. run is a gallop. turnLeft and turnRight are a quarter turn on the spot.
    pub moves: Option<&'a [&'a str]>,
    /// Length of the neck, 0.12 to 0.9. As a share of the shoulder height. Default from the animal.
    pub neck: Option<f64>,
    /// How steeply the neck stands, 0 to 80. In degrees. Default from the animal.
    pub neck_angle: Option<f64>,
    /// The part of the head in front of the eyes, 0.25 to 0.7. Default from the animal.
    pub snout: Option<f64>,
    /// Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs.
    pub speed: Option<f64>,
    /// Length of the tail, 0.05 to 1. As a share of the shoulder height. Default from the animal.
    pub tail: Option<f64>,
    /// How far the tail points down, -80 to 85. In degrees. Default from the animal.
    pub tail_angle: Option<f64>,
    /// 0.3 is thin, 1 ordinary, 3 very bushy. Default from the animal.
    pub tail_width: Option<f64>,
    /// Where it stands, in meters. Omit to find open floor space near the origin. Pass \[0, 0, 0\] to force the origin.
    pub translation: Option<Vector>,
    /// Turn to the left, seen from above. Default 0, facing +Z.
    pub turn_degrees: Option<f64>,
    /// 0.6 is thin, 1 ordinary, 1.8 very broad. Default from the animal.
    pub width: Option<f64>,
}
impl Fields for AnimalAddTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("name", &self.name);
        out.optional("animal", &self.animal);
        out.optional("antlers", &self.antlers);
        out.optional("cannon", &self.cannon);
        out.optional("colors", &self.colors);
        out.optional("ears", &self.ears);
        out.optional("fps", &self.fps);
        out.optional("head", &self.head);
        out.optional("headAngle", &self.head_angle);
        out.optional("height", &self.height);
        out.optional("hooves", &self.hooves);
        out.optional("legs", &self.legs);
        out.optional("length", &self.length);
        out.optional("mane", &self.mane);
        out.optional("moves", &self.moves);
        out.optional("neck", &self.neck);
        out.optional("neckAngle", &self.neck_angle);
        out.optional("snout", &self.snout);
        out.optional("speed", &self.speed);
        out.optional("tail", &self.tail);
        out.optional("tailAngle", &self.tail_angle);
        out.optional("tailWidth", &self.tail_width);
        out.optional("translation", &self.translation);
        out.optional("turnDegrees", &self.turn_degrees);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::animal_shape`.
#[derive(Clone, Copy, Default)]
pub struct AnimalShapeTool<'a> {
    /// Name or UUID of the animal or its armature.
    pub skeleton: &'a str,
    /// Start again from the usual shape, size and colors of this animal. One of: dog, horse, deer.
    pub animal: Option<&'a str>,
    /// Antlers on the head.
    pub antlers: Option<bool>,
    /// How high the wrists and heels are, as a share of the leg, 0.3 to 0.65. Higher looks more like a runner. Default from the animal.
    pub cannon: Option<f64>,
    pub colors: Option<&'a Json>,
    /// Length of the ears, 0.03 to 0.45. As a share of the shoulder height. Default from the animal.
    pub ears: Option<f64>,
    /// Length of the head, 0.18 to 0.6. As a share of the shoulder height. Default from the animal.
    pub head: Option<f64>,
    /// How far the nose points down, -20 to 75. In degrees. Default from the animal.
    pub head_angle: Option<f64>,
    /// Meters from the floor to the top of the shoulders, 0.12 to 20. Default 0.6 for a dog, 1.6 for a horse and 1.05 for a deer.
    pub height: Option<f64>,
    /// Hooves in place of paws. It also changes how the animal walks and gallops.
    pub hooves: Option<bool>,
    /// Floor to elbow, 0.32 to 0.68. As a share of the shoulder height. Default from the animal.
    pub legs: Option<f64>,
    /// Hip joint to shoulder joint, 0.5 to 1.4. As a share of the shoulder height. Default from the animal.
    pub length: Option<f64>,
    /// A mane and a long tail of hair.
    pub mane: Option<bool>,
    /// Length of the neck, 0.12 to 0.9. As a share of the shoulder height. Default from the animal.
    pub neck: Option<f64>,
    /// How steeply the neck stands, 0 to 80. In degrees. Default from the animal.
    pub neck_angle: Option<f64>,
    /// The part of the head in front of the eyes, 0.25 to 0.7. Default from the animal.
    pub snout: Option<f64>,
    /// Length of the tail, 0.05 to 1. As a share of the shoulder height. Default from the animal.
    pub tail: Option<f64>,
    /// How far the tail points down, -80 to 85. In degrees. Default from the animal.
    pub tail_angle: Option<f64>,
    /// 0.3 is thin, 1 ordinary, 3 very bushy. Default from the animal.
    pub tail_width: Option<f64>,
    /// 0.6 is thin, 1 ordinary, 1.8 very broad. Default from the animal.
    pub width: Option<f64>,
}
impl Fields for AnimalShapeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeleton", &self.skeleton);
        out.optional("animal", &self.animal);
        out.optional("antlers", &self.antlers);
        out.optional("cannon", &self.cannon);
        out.optional("colors", &self.colors);
        out.optional("ears", &self.ears);
        out.optional("head", &self.head);
        out.optional("headAngle", &self.head_angle);
        out.optional("height", &self.height);
        out.optional("hooves", &self.hooves);
        out.optional("legs", &self.legs);
        out.optional("length", &self.length);
        out.optional("mane", &self.mane);
        out.optional("neck", &self.neck);
        out.optional("neckAngle", &self.neck_angle);
        out.optional("snout", &self.snout);
        out.optional("tail", &self.tail);
        out.optional("tailAngle", &self.tail_angle);
        out.optional("tailWidth", &self.tail_width);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::animal_moves`.
#[derive(Clone, Copy, Default)]
pub struct AnimalMovesTool<'a> {
    /// Name or UUID of the animal or its armature.
    pub skeleton: &'a str,
    /// Frames per second of the clips. Default 30.
    pub fps: Option<i64>,
    /// One clip for each. Default all of them. idle, walk, trot and run loop. run is a gallop. turnLeft and turnRight are a quarter turn on the spot.
    pub moves: Option<&'a [&'a str]>,
    /// First word of the clip names. Default the name of the animal.
    pub name: Option<&'a str>,
    /// Make clips anew that already have these names. Default false.
    pub replace: Option<bool>,
    /// Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs.
    pub speed: Option<f64>,
}
impl Fields for AnimalMovesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeleton", &self.skeleton);
        out.optional("fps", &self.fps);
        out.optional("moves", &self.moves);
        out.optional("name", &self.name);
        out.optional("replace", &self.replace);
        out.optional("speed", &self.speed);
    }
}

/// The settings of `Tools::character_hair`.
#[derive(Clone, Copy, Default)]
pub struct CharacterHairTool<'a> {
    /// Name or UUID of the character, its armature or its hair.
    pub character: &'a str,
    /// Such as #6b3a1e. It also colors the painted scalp and, unless they have a color of their own, the brows. Default: the hair color of the character.
    pub color: Option<&'a str>,
    /// 0 straight to 1 curly.
    pub curl: Option<f64>,
    /// For drawn styles: how dark the gaps between locks, roots and undersides are, from 0 like the hair to 1 black. A new drawn style has 0.55.
    pub darkness: Option<f64>,
    /// 0.3 to 4, where 1 is usual. More locks need more triangles.
    pub density: Option<f64>,
    /// Default locks: solid forms of 900 to 2,600 triangles for low-poly characters. cards: strips with a picture of strands, for detailed game characters. strands: fine hairs for close-ups, which game files do not contain. One of: locks, cards, strands.
    pub finish: Option<&'a str>,
    /// Changes the layers of a drawn style, in this order. What you leave out stays. Call the tool with only character to list all layers with their guides.
    pub layers: Option<&'a Json>,
    /// 0.3 to 3, where 1 is usual for the style.
    pub length: Option<f64>,
    /// 0 tidy to 1 wild.
    pub mess: Option<f64>,
    /// For drawn styles: how much of the eyes the hair may cover. 0 ends every lock above them or bends it around them, 1 lets it fall as drawn. Default 0.3.
    pub over_eyes: Option<f64>,
    /// Where the hair parts: -1 at the character's right, 0 in the middle, 1 at the left.
    pub part: Option<f64>,
    pub picture: Option<&'a Json>,
    /// For drawn styles: the color of the ribbons, such as #8c0f1e.
    pub ribbon_color: Option<&'a str>,
    /// Another number lays the locks a little differently.
    pub seed: Option<i64>,
    /// For drawn styles: how high the band of light runs, from 0 over the fringe to 1 near the top of the head. A new drawn style has 0.25. Each layer says with shine how wide it is there.
    pub shine_height: Option<f64>,
    /// For drawn styles: how bright the band of light is, from 0 like the hair to 1 white. A new drawn style has 0.65.
    pub shine_strength: Option<f64>,
    /// For drawn styles: 0 is loose and slow, 1 springy and quick. Default 0.35.
    pub stiffness: Option<f64>,
    /// The cut. Default short. Another style brings its own curl, mess and part. twin_braids, flowing, layered, high_ponytail, ribbon_braids are drawn in layers of pointed locks and braids, for anime and game characters. One of: short, swept, spiky, curly, bob, long, ponytail, bun, braid, twin_braids, flowing, layered, high_ponytail, ribbon_braids.
    pub style: Option<&'a str>,
    /// For drawn styles: how far braids and long locks swing behind the head. 0 keeps them fixed to it and gives them no bones, 1 swings freely. Default 0.7.
    pub swing: Option<f64>,
    /// 0.3 to 2.5, where 1 is usual for the style.
    pub volume: Option<f64>,
}
impl Fields for CharacterHairTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("character", &self.character);
        out.optional("color", &self.color);
        out.optional("curl", &self.curl);
        out.optional("darkness", &self.darkness);
        out.optional("density", &self.density);
        out.optional("finish", &self.finish);
        out.optional("layers", &self.layers);
        out.optional("length", &self.length);
        out.optional("mess", &self.mess);
        out.optional("overEyes", &self.over_eyes);
        out.optional("part", &self.part);
        out.optional("picture", &self.picture);
        out.optional("ribbonColor", &self.ribbon_color);
        out.optional("seed", &self.seed);
        out.optional("shineHeight", &self.shine_height);
        out.optional("shineStrength", &self.shine_strength);
        out.optional("stiffness", &self.stiffness);
        out.optional("style", &self.style);
        out.optional("swing", &self.swing);
        out.optional("volume", &self.volume);
    }
}

/// The settings of `Tools::character_dress`.
#[derive(Clone, Copy, Default)]
pub struct CharacterDressTool<'a> {
    /// Name or UUID of the character, its armature or a piece of its clothing.
    pub character: &'a str,
    /// For boots. soft follows the foot on a flat sole. heeled has a block heel, a slim ankle and a worn toe. One of: soft, heeled.
    pub boot_shape: Option<&'a str>,
    /// Such as #6b3a1e. Default: the colors of the outfit, or of the project palette.
    pub color: Option<&'a str>,
    /// 0.3 to 1.2, where 1 is usual: the hem of a shirt or jacket, the legs of trousers, the height of boots, the brim of a hat, how far gloves reach up the arm.
    pub length: Option<f64>,
    /// 0 close to the body to 1 wide.
    pub looseness: Option<f64>,
    /// Clothes that go together. everyday: T-shirt, trousers, low boots. explorer: trousers, shirt, boots, jacket, hat. rider and winter: a jacket and boots, no hat. One of: everyday, explorer, rider, winter.
    pub outfit: Option<&'a str>,
    /// Pieces to put on, or to change when they are worn. The settings below go to these, or to all it wears when none is named.
    pub pieces: Option<&'a [&'a str]>,
    /// True takes off everything that is not named here. Default false.
    pub replace: Option<bool>,
    /// For a shirt. plain hangs at the hips. blouse tucks the hem into a bodice and adds a gathered button front. One of: plain, blouse.
    pub shirt_shape: Option<&'a str>,
    /// For a shirt or jacket: 0 to 1. 0.25 is a T-shirt, 1 ends at the wrist. For gloves, how much of the fingers they cover: 0 ends at the knuckles, 0.2 below the first joint, 1 covers the tips. Free fingers need full hands.
    pub sleeves: Option<f64>,
    /// Pieces to take off.
    pub take_off: Option<&'a [&'a str]>,
    /// A limit for all clothes together. If it is too small, the reply names the smallest that works.
    pub triangles: Option<i64>,
    /// The color of collars, cuffs, soles and hat bands.
    pub trim: Option<&'a str>,
}
impl Fields for CharacterDressTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("character", &self.character);
        out.optional("bootShape", &self.boot_shape);
        out.optional("color", &self.color);
        out.optional("length", &self.length);
        out.optional("looseness", &self.looseness);
        out.optional("outfit", &self.outfit);
        out.optional("pieces", &self.pieces);
        out.optional("replace", &self.replace);
        out.optional("shirtShape", &self.shirt_shape);
        out.optional("sleeves", &self.sleeves);
        out.optional("takeOff", &self.take_off);
        out.optional("triangles", &self.triangles);
        out.optional("trim", &self.trim);
    }
}

/// The settings of `Tools::game_set_looks`.
#[derive(Clone, Copy, Default)]
pub struct GameSetLooksTool<'a> {
    /// The game in a sentence, such as "a cozy pirate island with barrels".
    pub game: Option<&'a str>,
    /// Exactly these ready pieces, repeats allowed. Default: five that suit the place.
    pub pieces: Option<&'a [&'a str]>,
    /// The kind of place. Default: what the sentence says. One of: forest, desert, pirate, snow, spooky, castle, farm, magic, space, sea.
    pub theme: Option<&'a str>,
    /// Width of each picture, 160 to 1024. Default 480.
    pub width: Option<i64>,
}
impl Fields for GameSetLooksTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("game", &self.game);
        out.optional("pieces", &self.pieces);
        out.optional("theme", &self.theme);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::game_set_build`.
#[derive(Clone, Copy, Default)]
pub struct GameSetBuildTool<'a> {
    /// The game in a sentence, such as "a cozy pirate island with barrels".
    pub game: Option<&'a str>,
    /// Stand a new set on a small island with a camera, for a good picture, and at sea with water and sky. It has a collection of its own. Default false.
    pub island: Option<bool>,
    /// storybook: round and chunky. clean: few crisp faces. tale: tall, thin and crooked. Default storybook, or the look the set has. One of: storybook, clean, tale.
    pub look: Option<&'a str>,
    /// Exactly these ready pieces, repeats allowed. Default: five that suit the place.
    pub pieces: Option<&'a [&'a str]>,
    /// Another number gives other variants of the same pieces. Default 1.
    pub seed: Option<i64>,
    /// Your own changes to the look. What you leave out stays.
    pub style: Option<&'a Json>,
    /// The kind of place. Default: what the sentence says. One of: forest, desert, pirate, snow, spooky, castle, farm, magic, space, sea.
    pub theme: Option<&'a str>,
}
impl Fields for GameSetBuildTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("game", &self.game);
        out.optional("island", &self.island);
        out.optional("look", &self.look);
        out.optional("pieces", &self.pieces);
        out.optional("seed", &self.seed);
        out.optional("style", &self.style);
        out.optional("theme", &self.theme);
    }
}

/// The settings of `Tools::game_set_check`.
#[derive(Clone, Copy, Default)]
pub struct GameSetCheckTool<'a> {
    /// Default: the set and everything in its collection.
    pub objects: Option<&'a [&'a str]>,
}
impl Fields for GameSetCheckTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("objects", &self.objects);
    }
}

/// The settings of `Tools::character_face`.
#[derive(Clone, Copy, Default)]
pub struct CharacterFaceTool<'a> {
    /// Name or UUID of a character with an anime face, or of its armature. Make one with character_add and faceStyle anime.
    pub character: &'a str,
    /// How strong the look is, 0 to 1. Default 1.
    pub amount: Option<f64>,
    /// -1 to 1, 0 is the plain style. No blush, or strong, warm cheeks.
    pub blush: Option<f64>,
    /// -1 to 1, 0 is the plain style. Straight strokes, or brows with a high arch.
    pub brow_arch: Option<f64>,
    /// -1 to 1, 0 is the plain style. Brows closer to the eyes, or higher.
    pub brow_height: Option<f64>,
    /// -1 to 1, 0 is the plain style. Thinner or stronger brows.
    pub brow_thickness: Option<f64>,
    /// -1 to 1, 0 is the plain style. Inner ends up and worried, or down and stern.
    pub brow_tilt: Option<f64>,
    /// -1 to 1, 0 is the plain style. Flatter or fuller cheeks.
    pub cheeks: Option<f64>,
    /// -1 to 1, 0 is the plain style. A chin that steps back, or one that comes forward.
    pub chin: Option<f64>,
    /// -1 to 1, 0 is the plain style. Soften the face or bring out the cheekbones, eyelids, irises, nose and lip contours.
    pub definition: Option<f64>,
    /// -1 to 1, 0 is the plain style. Eyes nearly closed, or wide open.
    pub eye_height: Option<f64>,
    /// -1 to 1, 0 is the plain style. Eyes lower or higher in the face.
    pub eye_level: Option<f64>,
    /// -1 to 1, 0 is the plain style. Eyes closer together, or farther apart.
    pub eye_spacing: Option<f64>,
    /// -1 to 1, 0 is the plain style. Outer corners lower and gentle, or higher and sharp.
    pub eye_tilt: Option<f64>,
    /// -1 to 1, 0 is the plain style. Narrower or wider eyes.
    pub eye_width: Option<f64>,
    /// -1 to 1, 0 is the plain style. Shorter and younger, or longer and more grown-up.
    pub face_length: Option<f64>,
    /// -1 to 1, 0 is the plain style. Narrower or wider at the cheekbones.
    pub face_width: Option<f64>,
    /// -1 to 1, 0 is the plain style. No lights in the eyes, or large ones and a shining iris.
    pub highlight: Option<f64>,
    /// -1 to 1, 0 is the plain style. A smaller or larger iris.
    pub iris: Option<f64>,
    /// -1 to 1, 0 is the plain style. A slim jaw, or a broad, strong one.
    pub jaw: Option<f64>,
    /// -1 to 1, 0 is the plain style. One clean line, or single pointed lashes at its end.
    pub lash_tips: Option<f64>,
    /// -1 to 1, 0 is the plain style. No lashes, or long and thick ones.
    pub lashes: Option<f64>,
    /// -1 to 1, 0 is the plain style. Lips in the color of the skin, or painted ones.
    pub lip_color: Option<f64>,
    /// -1 to 1, 0 is the plain style. A thin line, or full lips.
    pub lips: Option<f64>,
    /// An expression, set with the face sliders. calm puts every slider back to its middle. One of: calm, smirk, fierce.
    pub look: Option<&'a str>,
    /// -1 to 1, 0 is the plain style. Nothing under the eye, or a strong line with small lashes.
    pub lower_lashes: Option<f64>,
    /// -1 to 1, 0 is the plain style. The mouth lower or higher.
    pub mouth_level: Option<f64>,
    /// -1 to 1, 0 is the plain style. A smaller or wider mouth.
    pub mouth_width: Option<f64>,
    /// -1 to 1, 0 is the plain style. The nose lower or higher.
    pub nose_level: Option<f64>,
    /// -1 to 1, 0 is the plain style. Only a small mark, or a whole shaded side.
    pub nose_shade: Option<f64>,
    /// -1 to 1, 0 is the plain style. A smaller or larger nose.
    pub nose_size: Option<f64>,
    /// A face to start from. classic: calm. fighter: bold lids, strong brows, confident. gentle: open, soft eyes. resolute: focused gaze and defined lips. defiant: narrow eyes, low brows and wide red lips. atelier: defined cheeks, a shaded nose and low angled brows. The settings below change it further. One of: classic, fighter, gentle, resolute, defiant, atelier.
    pub preset: Option<&'a str>,
    /// True starts from the plain style before the settings below are used. Default false: what is not named stays.
    pub reset: Option<bool>,
    /// -1 to 1, 0 is the plain style. A light, round upper lid, or a heavy, flat one.
    pub upper_lid: Option<f64>,
}
impl Fields for CharacterFaceTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("character", &self.character);
        out.optional("amount", &self.amount);
        out.optional("blush", &self.blush);
        out.optional("browArch", &self.brow_arch);
        out.optional("browHeight", &self.brow_height);
        out.optional("browThickness", &self.brow_thickness);
        out.optional("browTilt", &self.brow_tilt);
        out.optional("cheeks", &self.cheeks);
        out.optional("chin", &self.chin);
        out.optional("definition", &self.definition);
        out.optional("eyeHeight", &self.eye_height);
        out.optional("eyeLevel", &self.eye_level);
        out.optional("eyeSpacing", &self.eye_spacing);
        out.optional("eyeTilt", &self.eye_tilt);
        out.optional("eyeWidth", &self.eye_width);
        out.optional("faceLength", &self.face_length);
        out.optional("faceWidth", &self.face_width);
        out.optional("highlight", &self.highlight);
        out.optional("iris", &self.iris);
        out.optional("jaw", &self.jaw);
        out.optional("lashTips", &self.lash_tips);
        out.optional("lashes", &self.lashes);
        out.optional("lipColor", &self.lip_color);
        out.optional("lips", &self.lips);
        out.optional("look", &self.look);
        out.optional("lowerLashes", &self.lower_lashes);
        out.optional("mouthLevel", &self.mouth_level);
        out.optional("mouthWidth", &self.mouth_width);
        out.optional("noseLevel", &self.nose_level);
        out.optional("noseShade", &self.nose_shade);
        out.optional("noseSize", &self.nose_size);
        out.optional("preset", &self.preset);
        out.optional("reset", &self.reset);
        out.optional("upperLid", &self.upper_lid);
    }
}

/// The settings of `Tools::move_transfer`.
#[derive(Clone, Copy, Default)]
pub struct MoveTransferTool<'a> {
    /// Name or UUID of the armature that gets the move, or of the mesh that follows it.
    pub to: &'a str,
    /// Name or UUID of the move. Needed when the source has more than one.
    pub clip: Option<&'a str>,
    /// Only tell how the bones match and what the result would be. Default false.
    pub dry_run: Option<bool>,
    /// Last frame of the source to use. Default its last.
    pub end_frame: Option<i64>,
    /// Turn the move so that it begins the way the character faces. Default true.
    pub faces_forward: Option<bool>,
    /// Frames per second of the new clip. Default as in the source, up to 60.
    pub fps: Option<i64>,
    /// Name or UUID of the armature that has the move, or of its mesh. Can be left out when only one armature is moved by 'clip'.
    pub from_: Option<&'a str>,
    /// Whether the move starts again. By default the clip or its poses tell.
    pub loops: Option<bool>,
    /// Corrections. All other bones are matched by name and by the shape of the skeleton.
    pub matches: Option<&'a Json>,
    /// Name of the new clip. Default the character and the move, such as 'Friend Walk'.
    pub name: Option<&'a str>,
    /// Motion file to use instead of 'from': .bvh, .fbx, .glb, .gltf, .usd, .usda, .usdc or .usdz. Its figure is not added to the project. Or a video: .mp4, .mov or .m4v of up to 60 seconds, with one person, the whole body in view and a camera that stands still. It is read on this Mac only, about as long as a few times its length. Video is a trial: look at the result.
    pub path: Option<&'a str>,
    /// Hold standing feet to the floor. Default true.
    pub plant_feet: Option<bool>,
    /// Make a clip anew that already has this name. Default false.
    pub replace: Option<bool>,
    /// First frame of the source to use, or first picture of a video, from 0. Default its first.
    pub start_frame: Option<i64>,
    /// natural lets short legs take quicker steps, as gravity has it. recorded keeps every moment at its time. Default natural. One of: natural, recorded.
    pub tempo: Option<&'a str>,
    /// keep leaves the way over the ground as in the source. onTheSpot is for games that move the character themselves. overGround really walks. Default keep. One of: keep, onTheSpot, overGround.
    pub travel: Option<&'a str>,
}
impl Fields for MoveTransferTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("to", &self.to);
        out.optional("clip", &self.clip);
        out.optional("dryRun", &self.dry_run);
        out.optional("endFrame", &self.end_frame);
        out.optional("facesForward", &self.faces_forward);
        out.optional("fps", &self.fps);
        out.optional("from", &self.from_);
        out.optional("loops", &self.loops);
        out.optional("matches", &self.matches);
        out.optional("name", &self.name);
        out.optional("path", &self.path);
        out.optional("plantFeet", &self.plant_feet);
        out.optional("replace", &self.replace);
        out.optional("startFrame", &self.start_frame);
        out.optional("tempo", &self.tempo);
        out.optional("travel", &self.travel);
    }
}

/// The settings of `Tools::rig_animate`.
#[derive(Clone, Copy)]
pub struct RigAnimateTool<'a> {
    /// Clip name, such as Walk.
    pub clip: &'a str,
    /// The poses, 1 to 200.
    pub keys: &'a Json,
    /// Armature name or UUID.
    pub skeleton: &'a str,
    /// Frames per second of a new clip. Default 24.
    pub fps: Option<i64>,
    /// The clip starts again at this frame, where the first pose returns.
    pub loop_frame: Option<i64>,
    /// Curve through the keys. Default true. False moves evenly from key to key.
    pub smooth: Option<bool>,
}
impl Fields for RigAnimateTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("clip", &self.clip);
        out.field("keys", &self.keys);
        out.field("skeleton", &self.skeleton);
        out.optional("fps", &self.fps);
        out.optional("loopFrame", &self.loop_frame);
        out.optional("smooth", &self.smooth);
    }
}

/// The settings of `Tools::motion_to_keys`.
#[derive(Clone, Copy, Default)]
pub struct MotionToKeysTool<'a> {
    /// list says what moves the objects. preview works out the keys and changes nothing. apply does it in one undo step. One of: list, preview, apply.
    pub action: &'a str,
    /// Objects to free. A character includes its bones.
    pub objects: &'a [&'a str],
    /// What happens to constraints, goals and physics. Drivers are always removed. Default switch_off. One of: switch_off, remove.
    pub afterwards: Option<&'a str>,
    /// Animation name or ID. Default the active one. Without any animation, one is made.
    pub clip: Option<&'a str>,
    /// Last frame. Default the end of the animation.
    pub end_frame: Option<i64>,
    /// true sets a key on every frame and ignores toleranceMM.
    pub every_frame: Option<bool>,
    /// Also write keys into the other animations that would change. Default true.
    pub other_clips: Option<bool>,
    /// Only these kinds: rules are constraints and attachments, bones are goals and bone rules. Default all that list shows, except blinking, which becomes keys only when named here.
    pub sources: Option<&'a [&'a str]>,
    /// First frame. Default the start of the animation. Outside the frames only the objects' own keys play.
    pub start_frame: Option<i64>,
    /// How far anything may be from where it was, in mm. At least 0.01. Default 1. Larger means fewer keys.
    pub tolerance_mm: Option<f64>,
}
impl Fields for MotionToKeysTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("objects", &self.objects);
        out.optional("afterwards", &self.afterwards);
        out.optional("clip", &self.clip);
        out.optional("endFrame", &self.end_frame);
        out.optional("everyFrame", &self.every_frame);
        out.optional("otherClips", &self.other_clips);
        out.optional("sources", &self.sources);
        out.optional("startFrame", &self.start_frame);
        out.optional("toleranceMM", &self.tolerance_mm);
    }
}

/// The settings of `Tools::animation_curves`.
#[derive(Clone, Copy, Default)]
pub struct AnimationCurvesTool<'a> {
    /// Clip name or UUID, defaults to active.
    pub clip: Option<&'a str>,
    /// List every key. Default true. At most 5000 keys are listed.
    pub keys: Option<bool>,
    /// Only curves of this object, skeleton or material (name or UUID).
    pub object: Option<&'a str>,
}
impl Fields for AnimationCurvesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("clip", &self.clip);
        out.optional("keys", &self.keys);
        out.optional("object", &self.object);
    }
}

/// The settings of `Tools::animation_edit`.
#[derive(Clone, Copy, Default)]
pub struct AnimationEditTool<'a> {
    /// Operation One of: move, scaleTime, handle, interpolation, ease, delete, copy, duplicate, cut, modifiers, extrapolation, insert, editableCopy.
    pub operation: &'a str,
    /// handle: turn the other handle too. Default true.
    pub aligned: Option<bool>,
    /// move: axes the value applies to, 0 to 2. Default all.
    pub axes: Option<&'a [usize]>,
    /// handle: 0 for X or a single value, 1 for Y, 2 for Z.
    pub axis: Option<i64>,
    /// insert with channel: bone name or UUID. object then names the skeleton.
    pub bone: Option<&'a str>,
    /// insert without curves: position, rotation or scale of the object or of bone, or a single value of the object, skeleton or material. One of: position, rotation, scale, constraintInfluence, locationX, locationY, locationZ, scaleX, scaleY, scaleZ, lightIntensity, lightRed, lightGreen, lightBlue, cameraFocalLength, cameraSensorWidth, cameraSensorHeight, cameraShiftX, cameraShiftY, cameraFocusDistance, cameraFStop, baseRed, baseGreen, baseBlue, opacity, roughness, metallic, emissionRed, emissionGreen, emissionBlue, jointX, jointY, jointZ, shapeWeight, faceControlX, faceControlY, bevelWidth, thickness, deformFactor, modifierNumber, geometryInput, shaderInput, custom.
    pub channel: Option<&'a str>,
    /// Clip name or UUID, defaults to active.
    pub clip: Option<&'a str>,
    /// Curve UUIDs, or labels such as Position.
    pub curves: Option<&'a [&'a str]>,
    /// ease: where it acts. Default easeInOut. One of: easeIn, easeOut, easeInOut.
    pub direction: Option<&'a str>,
    /// ease: shape. none makes the speed even. back and elastic overshoot. One of: none, sine, cubic, back, bounce, elastic.
    pub ease: Option<&'a str>,
    /// insert with channel: UUID of the constraint, shape key, modifier or node graph that holds the value.
    pub element: Option<&'a str>,
    /// What the curve does outside its keys. Rotation takes constant, cycle and pingPong. One of: constant, cycle, pingPong, continueSlope, cycleOffset.
    pub extrapolation: Option<&'a str>,
    /// scaleTime: above 0. 2 is half the speed.
    pub factor: Option<f64>,
    /// insert: frame of the key.
    pub frame: Option<f64>,
    /// move, duplicate: frames to shift by, may be a fraction.
    pub frames: Option<f64>,
    /// First frame of the chosen keys.
    pub from_frame: Option<f64>,
    /// insert (default linear), interpolation One of: step, linear, cubicHermite.
    pub interpolation: Option<&'a str>,
    /// insert with channel geometryInput, shaderInput or custom: name of the input or property.
    pub key: Option<&'a str>,
    /// Key UUIDs from animation_curves.
    pub keys: Option<&'a [&'a str]>,
    /// The curve's modifiers, applied top to bottom. {type: affine, scale, offset}, {type: limit, minimum, maximum}, {type: wave, amplitude, hertz}, {type: noise, amplitude, hertz, seed} or {type: stepped, frames}. Rotation takes stepped only.
    pub modifiers: Option<&'a Json>,
    /// insert: a number, or \[x, y, z\]. Rotation takes three angles in degrees.
    pub new_value: Option<&'a Json>,
    /// Choose keys of this object, skeleton or material (name or UUID).
    pub object: Option<&'a str>,
    /// scaleTime: frame that stays in place.
    pub pivot_frame: Option<f64>,
    /// handle: side of the key One of: incoming, outgoing.
    pub side: Option<&'a str>,
    /// handle: units a second.
    pub slope: Option<f64>,
    /// copy, cut: another clip name or UUID.
    pub to_clip: Option<&'a str>,
    /// Last frame of the chosen keys.
    pub to_frame: Option<f64>,
    /// copy, cut: another object name or UUID. Bones and shapes match by name.
    pub to_object: Option<&'a str>,
    /// copy, cut: frame of the first pasted key.
    pub to_time_frame: Option<f64>,
    /// move: amount added to the value. Degrees for rotation.
    pub value: Option<f64>,
    /// handle: share of the segment it spans, 0 to 1. Default a third.
    pub weight: Option<f64>,
}
impl Fields for AnimationEditTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("operation", &self.operation);
        out.optional("aligned", &self.aligned);
        out.optional("axes", &self.axes);
        out.optional("axis", &self.axis);
        out.optional("bone", &self.bone);
        out.optional("channel", &self.channel);
        out.optional("clip", &self.clip);
        out.optional("curves", &self.curves);
        out.optional("direction", &self.direction);
        out.optional("ease", &self.ease);
        out.optional("element", &self.element);
        out.optional("extrapolation", &self.extrapolation);
        out.optional("factor", &self.factor);
        out.optional("frame", &self.frame);
        out.optional("frames", &self.frames);
        out.optional("fromFrame", &self.from_frame);
        out.optional("interpolation", &self.interpolation);
        out.optional("key", &self.key);
        out.optional("keys", &self.keys);
        out.optional("modifiers", &self.modifiers);
        out.optional("newValue", &self.new_value);
        out.optional("object", &self.object);
        out.optional("pivotFrame", &self.pivot_frame);
        out.optional("side", &self.side);
        out.optional("slope", &self.slope);
        out.optional("toClip", &self.to_clip);
        out.optional("toFrame", &self.to_frame);
        out.optional("toObject", &self.to_object);
        out.optional("toTimeFrame", &self.to_time_frame);
        out.optional("value", &self.value);
        out.optional("weight", &self.weight);
    }
}

/// The settings of `Tools::animation_markers`.
#[derive(Clone, Copy, Default)]
pub struct AnimationMarkersTool<'a> {
    /// Operation One of: inspect, add, update, remove.
    pub operation: &'a str,
    /// Camera name or UUID to bind. An empty string removes the camera.
    pub camera: Option<&'a str>,
    /// Clip name or UUID, defaults to active.
    pub clip: Option<&'a str>,
    /// Frame of the marker, or for inspect the frame whose shot camera to report.
    pub frame: Option<f64>,
    /// update, remove: marker UUID or name.
    pub marker: Option<&'a str>,
    /// Marker name.
    pub name: Option<&'a str>,
}
impl Fields for AnimationMarkersTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("operation", &self.operation);
        out.optional("camera", &self.camera);
        out.optional("clip", &self.clip);
        out.optional("frame", &self.frame);
        out.optional("marker", &self.marker);
        out.optional("name", &self.name);
    }
}

/// The settings of `Tools::animation_strips`.
#[derive(Clone, Copy, Default)]
pub struct AnimationStripsTool<'a> {
    /// Operation One of: inspect, add, set, move, trim, fade, split, duplicate, delete, mute, muteLayer, soloLayer, renameLayer, editKeys.
    pub operation: &'a str,
    /// set: play the source backwards.
    pub backwards: Option<bool>,
    /// set: how it meets the layers below. One of: replace, add, subtract, multiply.
    pub blend: Option<&'a str>,
    /// Clip name or UUID, defaults to active.
    pub clip: Option<&'a str>,
    /// trim, fade: which end of the strip. One of: start, end.
    pub edge: Option<&'a str>,
    /// set: last frame. The motion is stretched to fit.
    pub end: Option<f64>,
    /// set: frames.
    pub fade_in: Option<f64>,
    /// set: frames.
    pub fade_out: Option<f64>,
    /// add: first frame. trim: new frame of the edge. split: where to cut.
    pub frame: Option<f64>,
    /// move, duplicate: frames to shift by. duplicate defaults to right after the originals. fade: length.
    pub frames: Option<f64>,
    /// set: object in the source whose motion is moved to toObject. An empty string plays everything again.
    pub from_object: Option<&'a str>,
    /// add, muteLayer, soloLayer, renameLayer: layer name or UUID.
    pub layer: Option<&'a str>,
    /// move: layers up, or down when negative. One past the top makes a new layer.
    pub layers: Option<i64>,
    /// set: leave the strip out.
    pub muted: Option<bool>,
    /// renameLayer: new name.
    pub name: Option<&'a str>,
    /// mute, muteLayer, soloLayer: default true.
    pub on: Option<bool>,
    /// set: 1 to 4096. Without speed the strip keeps its length, so more repeats play faster.
    pub repeats: Option<i64>,
    /// set: strength grows from nothing to full over the whole strip.
    pub rises: Option<bool>,
    /// add: name or UUID of the clip to play. A clip may play itself on top of its own keys.
    pub source: Option<&'a str>,
    /// set: last frame of the source to play.
    pub source_end: Option<f64>,
    /// set: first frame of the source to play.
    pub source_start: Option<f64>,
    /// set: 1 plays the source at its own speed, 2 twice as fast. Changes the end. Not together with end.
    pub speed: Option<f64>,
    /// set: first frame. The strip keeps its length.
    pub start: Option<f64>,
    /// set: 0 to 1.
    pub strength: Option<f64>,
    /// Strip UUIDs from inspect. set, trim, fade and editKeys take one.
    pub strips: Option<&'a [&'a str]>,
    /// set: object that takes the motion of fromObject.
    pub to_object: Option<&'a str>,
}
impl Fields for AnimationStripsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("operation", &self.operation);
        out.optional("backwards", &self.backwards);
        out.optional("blend", &self.blend);
        out.optional("clip", &self.clip);
        out.optional("edge", &self.edge);
        out.optional("end", &self.end);
        out.optional("fadeIn", &self.fade_in);
        out.optional("fadeOut", &self.fade_out);
        out.optional("frame", &self.frame);
        out.optional("frames", &self.frames);
        out.optional("fromObject", &self.from_object);
        out.optional("layer", &self.layer);
        out.optional("layers", &self.layers);
        out.optional("muted", &self.muted);
        out.optional("name", &self.name);
        out.optional("on", &self.on);
        out.optional("repeats", &self.repeats);
        out.optional("rises", &self.rises);
        out.optional("source", &self.source);
        out.optional("sourceEnd", &self.source_end);
        out.optional("sourceStart", &self.source_start);
        out.optional("speed", &self.speed);
        out.optional("start", &self.start);
        out.optional("strength", &self.strength);
        out.optional("strips", &self.strips);
        out.optional("toObject", &self.to_object);
    }
}

/// The settings of `Tools::animation_clip`.
#[derive(Clone, Copy, Default)]
pub struct AnimationClipTool<'a> {
    /// Make this the clip that plays and that other tools use by default.
    pub activate: Option<bool>,
    /// Clip name or UUID, defaults to active.
    pub clip: Option<&'a str>,
    /// Last frame.
    pub end_frame: Option<i64>,
    /// Frames a second. Keys keep their times in seconds.
    pub frame_rate: Option<i64>,
    /// For rates such as 30000/1001. Default 1.
    pub frame_rate_denominator: Option<i64>,
    /// New name.
    pub name: Option<&'a str>,
    /// First frame.
    pub start_frame: Option<i64>,
}
impl Fields for AnimationClipTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("activate", &self.activate);
        out.optional("clip", &self.clip);
        out.optional("endFrame", &self.end_frame);
        out.optional("frameRate", &self.frame_rate);
        out.optional("frameRateDenominator", &self.frame_rate_denominator);
        out.optional("name", &self.name);
        out.optional("startFrame", &self.start_frame);
    }
}

/// The settings of `Tools::image_add`.
#[derive(Clone, Copy, Default)]
pub struct ImageAddTool<'a> {
    /// Pixels per color, 1 to 256. Default 16.
    pub cell_size: Option<i64>,
    /// Rows of colors from top to bottom, all of the same length, instead of a file.
    pub colors: Option<&'a Json>,
    /// Name of the image. A file keeps its own name by default.
    pub name: Option<&'a str>,
    /// Absolute path of a PNG or JPEG file, at most 16 MB and 8192 pixels a side.
    pub path: Option<&'a str>,
}
impl Fields for ImageAddTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("cellSize", &self.cell_size);
        out.optional("colors", &self.colors);
        out.optional("name", &self.name);
        out.optional("path", &self.path);
    }
}

/// The settings of `Tools::object_physics`.
#[derive(Clone, Copy, Default)]
pub struct ObjectPhysicsTool<'a> {
    /// Operation One of: apply, remove, inspect.
    pub action: &'a str,
    /// How strongly wind and air catch the surface, 0 to 10.
    pub air_drag: Option<f64>,
    /// Share of spin lost per second, 0 to 1.
    pub angular_damping: Option<f64>,
    /// Starting spin about the world axes, degrees per second.
    pub angular_velocity: Option<Vector>,
    /// Resistance to bending, 0 to 1.
    pub bend: Option<f64>,
    /// 0 does not bounce, 1 keeps all its speed.
    pub bounce: Option<f64>,
    /// False keeps the settings but leaves the object out of the run.
    pub enabled: Option<bool>,
    /// Cloth and soft bodies: starting stiffness, damping and air drag. Keeps pins, thickness and volume. One of: cotton, silk, denim, leather, rubber, jelly.
    pub fabric: Option<&'a str>,
    /// Share of inner motion lost per second, 0 to 1.
    pub fabric_damping: Option<f64>,
    /// 0 is slippery, 1 grips. Up to 10.
    pub friction: Option<f64>,
    /// Collision groups. Two objects collide when they share one. Default \[1\]. An empty list collides with nothing.
    pub groups: Option<&'a [usize]>,
    /// rigid falls and collides. obstacle pushes others, follows its own animation and is never pushed. cloth is a sheet. soft needs a closed mesh. Default rigid. One of: rigid, obstacle, cloth, soft.
    pub kind: Option<&'a str>,
    /// Share of speed lost per second, 0 to 1.
    pub linear_damping: Option<f64>,
    /// Kilograms, for the whole object. Ignored for obstacles.
    pub mass: Option<f64>,
    /// Mesh object names or UUIDs. Required for apply and remove.
    pub objects: Option<&'a [&'a str]>,
    /// Pin points by place, seen in the world at the first physics frame: one side (left is -X, front is +Z), the two ends of the top edge, the four corners of a sheet, its open edges, or none. One of: none, top, bottom, left, right, front, back, topCorners, corners, openEdges.
    pub pin_rule: Option<&'a str>,
    /// Object that carries the pinned points. null keeps them on the cloth's own animation. `Json::Null` clears it.
    pub pin_target: Option<&'a Json>,
    /// Vertex IDs that hold their place. Replaces the present pins. For one object. Use this or pinRule.
    pub pins: Option<&'a [usize]>,
    /// Follow the object's own keys until this frame, then fall with the speed it has. null releases it at the first frame. `Json::Null` clears it.
    pub release_frame: Option<&'a Json>,
    /// Keep the surface from passing through itself.
    pub self_collision: Option<bool>,
    /// Collision shape. automatic uses a hull for moving bodies and the exact surface for obstacles. mesh is for obstacles only. gameAsset uses the collision shapes of the object's Game Asset settings. One of: automatic, box, sphere, capsule, cylinder, hull, mesh, gameAsset.
    pub shape: Option<&'a str>,
    /// Resistance to skewing, 0 to 1.
    pub shear: Option<f64>,
    /// Stay still until something touches it or a force is strong enough to move it.
    pub starts_asleep: Option<bool>,
    /// Resistance to stretching, 0 to 1.
    pub stretch: Option<f64>,
    /// Gap in meters kept between the surface and anything it touches.
    pub thickness: Option<f64>,
    /// Starting speed in world space, meters per second.
    pub velocity: Option<Vector>,
    /// Soft bodies: 1 keeps the starting volume, above 1 inflates.
    pub volume: Option<f64>,
}
impl Fields for ObjectPhysicsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("airDrag", &self.air_drag);
        out.optional("angularDamping", &self.angular_damping);
        out.optional("angularVelocity", &self.angular_velocity);
        out.optional("bend", &self.bend);
        out.optional("bounce", &self.bounce);
        out.optional("enabled", &self.enabled);
        out.optional("fabric", &self.fabric);
        out.optional("fabricDamping", &self.fabric_damping);
        out.optional("friction", &self.friction);
        out.optional("groups", &self.groups);
        out.optional("kind", &self.kind);
        out.optional("linearDamping", &self.linear_damping);
        out.optional("mass", &self.mass);
        out.optional("objects", &self.objects);
        out.optional("pinRule", &self.pin_rule);
        out.optional("pinTarget", &self.pin_target);
        out.optional("pins", &self.pins);
        out.optional("releaseFrame", &self.release_frame);
        out.optional("selfCollision", &self.self_collision);
        out.optional("shape", &self.shape);
        out.optional("shear", &self.shear);
        out.optional("startsAsleep", &self.starts_asleep);
        out.optional("stretch", &self.stretch);
        out.optional("thickness", &self.thickness);
        out.optional("velocity", &self.velocity);
        out.optional("volume", &self.volume);
    }
}

/// The settings of `Tools::physics_joint`.
#[derive(Clone, Copy, Default)]
pub struct PhysicsJointTool<'a> {
    /// Operation One of: add, update, remove, list.
    pub action: &'a str,
    /// World direction of the joint axis. By default a hinge stands upright, or lies along X between objects above each other. Others run from the first object to the second.
    pub axis: Option<Vector>,
    /// Newtons. The joint is gone for the rest of the run once the force on it passes this. null never breaks. `Json::Null` clears it.
    pub break_force: Option<&'a Json>,
    /// Let the two joined objects collide with each other. Default false.
    pub connected_collide: Option<bool>,
    /// False leaves the joint out of the run.
    pub enabled: Option<bool>,
    /// Mesh object name or UUID. Required for add.
    pub first: Option<&'a str>,
    /// Joint name or UUID. Required for update and remove.
    pub joint: Option<&'a str>,
    /// Required for add. One of: fixed, hinge, ball, slider, spring, distance.
    pub kind: Option<&'a str>,
    /// Hinge: degrees, -180 to 180. Slider and distance: meters. null is free. `Json::Null` clears it.
    pub lower_limit: Option<&'a Json>,
    /// Hinge: degrees per second. Slider: meters per second. null has no motor. `Json::Null` clears it.
    pub motor_speed: Option<&'a Json>,
    /// The most the motor may use: newton meters for a hinge, newtons for a slider.
    pub motor_strength: Option<f64>,
    /// New name. By default the kind, numbered when taken.
    pub name: Option<&'a str>,
    /// World position. By default the place where the two objects touch or the middle of the gap between them, or the origin of a single object. Spring and distance joints start at the center of the first object.
    pub position: Option<Vector>,
    /// The other mesh object. Leave it out of add, or pass null, to attach the first object to the world. `Json::Null` clears it.
    pub second: Option<&'a Json>,
    /// Spring and distance joints: world position where they hold the second object, or the fixed point in the world without one. null, the default, is the second object's center of mass, or in the world the place where position starts. Giving first or second another object puts that end back to its default unless you pass its point. `Json::Null` clears it.
    pub second_position: Option<&'a Json>,
    /// Spring joints: newton seconds per meter.
    pub spring_damping: Option<f64>,
    /// Spring joints: newtons per meter.
    pub spring_stiffness: Option<f64>,
    /// Hinge: degrees, -180 to 180. Ball: how far it swings from the axis, 0 to 180 degrees. Slider and distance: meters. null is free, and keeps the starting length of a distance joint. `Json::Null` clears it.
    pub upper_limit: Option<&'a Json>,
}
impl Fields for PhysicsJointTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("axis", &self.axis);
        out.optional("breakForce", &self.break_force);
        out.optional("connectedCollide", &self.connected_collide);
        out.optional("enabled", &self.enabled);
        out.optional("first", &self.first);
        out.optional("joint", &self.joint);
        out.optional("kind", &self.kind);
        out.optional("lowerLimit", &self.lower_limit);
        out.optional("motorSpeed", &self.motor_speed);
        out.optional("motorStrength", &self.motor_strength);
        out.optional("name", &self.name);
        out.optional("position", &self.position);
        out.optional("second", &self.second);
        out.optional("secondPosition", &self.second_position);
        out.optional("springDamping", &self.spring_damping);
        out.optional("springStiffness", &self.spring_stiffness);
        out.optional("upperLimit", &self.upper_limit);
    }
}

/// The settings of `Tools::physics_scene`.
#[derive(Clone, Copy, Default)]
pub struct PhysicsSceneTool<'a> {
    /// Operation One of: set, inspect.
    pub action: &'a str,
    /// Last frame to solve. Default 119.
    pub end_frame: Option<i64>,
    /// World height of an endless floor in meters. null has no floor. Default 0. `Json::Null` clears it.
    pub floor_height: Option<&'a Json>,
    /// Meters per second squared. Default \[0, -9.81, 0\].
    pub gravity: Option<Vector>,
    /// Solver passes per step, 1 to 64. More makes stacks and joints firmer.
    pub iterations: Option<i64>,
    /// Steps and iterations together: draft 4, normal 8, high 16, best 32. One of: draft, normal, high, best.
    pub quality: Option<&'a str>,
    /// Frame the run starts from. Default 0.
    pub start_frame: Option<i64>,
    /// Steps per frame, 1 to 64. More keeps fast and small things from slipping through.
    pub substeps: Option<i64>,
    /// 1 is real time, 0.5 is slow motion.
    pub time_scale: Option<f64>,
    /// Speed of the air, meters per second.
    pub wind: Option<Vector>,
}
impl Fields for PhysicsSceneTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("endFrame", &self.end_frame);
        out.optional("floorHeight", &self.floor_height);
        out.optional("gravity", &self.gravity);
        out.optional("iterations", &self.iterations);
        out.optional("quality", &self.quality);
        out.optional("startFrame", &self.start_frame);
        out.optional("substeps", &self.substeps);
        out.optional("timeScale", &self.time_scale);
        out.optional("wind", &self.wind);
    }
}

/// The settings of `Tools::physics_simulate`.
#[derive(Clone, Copy, Default)]
pub struct PhysicsSimulateTool<'a> {
    /// Operation One of: run, remove, status.
    pub action: &'a str,
    /// run: name or UUID of the clip that animates obstacles and held bodies. By default the clip the last run started from, or the active clip.
    pub source_clip: Option<&'a str>,
}
impl Fields for PhysicsSimulateTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("sourceClip", &self.source_clip);
    }
}

/// The settings of `Tools::object_particles`.
#[derive(Clone, Copy, Default)]
pub struct ObjectParticlesTool<'a> {
    /// Operation One of: add, apply, remove, inspect, solve.
    pub action: &'a str,
    /// Speed kept by a bounce, 0 to 1.
    pub bounce: Option<f64>,
    /// Particles born at once at the start of the first frame.
    pub burst: Option<i64>,
    /// \[life, red, green, blue, alpha\] in ascending order, linear color from 0 to 1. Alpha may be left out. Empty keeps the material.
    pub color_over_life: Option<&'a Json>,
    /// How quickly particles take on the speed of the air, per second. At 0 wind does not move them.
    pub drag: Option<f64>,
    /// False keeps the settings and makes no particles.
    pub enabled: Option<bool>,
    /// Last frame in which particles are born.
    pub end_frame: Option<i64>,
    /// solve: the frame to solve up to. Default: the last frame in which particles are born.
    pub frame: Option<i64>,
    /// 0 to 10.
    pub friction: Option<f64>,
    /// Share of the scene's gravity. Negative rises.
    pub gravity: Option<f64>,
    /// What happens at physics obstacles, falling bodies and the floor. One of: ignore, bounce, stick, die.
    pub hit: Option<&'a str>,
    /// How much of the emitter's own motion particles keep.
    pub inherit: Option<f64>,
    /// Seconds.
    pub life: Option<f64>,
    /// How much life differs between particles, 0 to 1.
    pub life_variation: Option<f64>,
    /// ball: round balls in the emitter's first material. Or use lookObjects or lookCollection. One of: ball.
    pub look: Option<&'a str>,
    /// Name or UUID of a collection whose meshes the particles are copies of.
    pub look_collection: Option<&'a str>,
    /// Mesh objects that the particles are copies of, 1 to 64.
    pub look_objects: Option<&'a [&'a str]>,
    /// add: name of the new object. By default the starter.
    pub name: Option<&'a str>,
    /// Mesh object names or UUIDs. Required for apply, remove and solve.
    pub objects: Option<&'a [&'a str]>,
    /// faces: anywhere on the surface. points: at the vertices. volume: inside, needs a closed mesh. One of: faces, points, volume.
    pub origin: Option<&'a str>,
    /// add: world position of the new object. By default just above the ground, and snow high up.
    pub position: Option<Vector>,
    /// Particles per second.
    pub rate: Option<f64>,
    /// Another seed gives another pattern.
    pub seed: Option<i64>,
    /// Draw the emitting mesh as well.
    pub show_emitter: Option<bool>,
    /// Meters across.
    pub size: Option<f64>,
    /// \[life, factor\] pairs in ascending order. Life runs from 0 to 1. Empty keeps the size.
    pub size_over_life: Option<&'a Json>,
    /// How much size differs between particles, 0 to 1.
    pub size_variation: Option<f64>,
    /// Meters per second along the surface normal.
    pub speed: Option<f64>,
    /// How much speed differs between particles, 0 to 1.
    pub speed_variation: Option<f64>,
    /// 0 leaves straight out of the surface, 180 in every direction.
    pub spread_degrees: Option<f64>,
    /// First frame in which particles are born. May lie before the clip, to have some in the air already.
    pub start_frame: Option<i64>,
    /// Settings that look right at once, scaled to each object. Other fields change them further. One of: sparks, droplets, snow, bubbles, embers, burst.
    pub starter: Option<&'a str>,
    /// Steps per frame, 1 to 64.
    pub substeps: Option<i64>,
    /// Degrees per second about an axis of each particle's own.
    pub turn: Option<f64>,
    /// How much turn differs between particles, 0 to 1.
    pub turn_variation: Option<f64>,
}
impl Fields for ObjectParticlesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("bounce", &self.bounce);
        out.optional("burst", &self.burst);
        out.optional("colorOverLife", &self.color_over_life);
        out.optional("drag", &self.drag);
        out.optional("enabled", &self.enabled);
        out.optional("endFrame", &self.end_frame);
        out.optional("frame", &self.frame);
        out.optional("friction", &self.friction);
        out.optional("gravity", &self.gravity);
        out.optional("hit", &self.hit);
        out.optional("inherit", &self.inherit);
        out.optional("life", &self.life);
        out.optional("lifeVariation", &self.life_variation);
        out.optional("look", &self.look);
        out.optional("lookCollection", &self.look_collection);
        out.optional("lookObjects", &self.look_objects);
        out.optional("name", &self.name);
        out.optional("objects", &self.objects);
        out.optional("origin", &self.origin);
        out.optional("position", &self.position);
        out.optional("rate", &self.rate);
        out.optional("seed", &self.seed);
        out.optional("showEmitter", &self.show_emitter);
        out.optional("size", &self.size);
        out.optional("sizeOverLife", &self.size_over_life);
        out.optional("sizeVariation", &self.size_variation);
        out.optional("speed", &self.speed);
        out.optional("speedVariation", &self.speed_variation);
        out.optional("spreadDegrees", &self.spread_degrees);
        out.optional("startFrame", &self.start_frame);
        out.optional("starter", &self.starter);
        out.optional("substeps", &self.substeps);
        out.optional("turn", &self.turn);
        out.optional("turnVariation", &self.turn_variation);
    }
}

/// The settings of `Tools::force_field`.
#[derive(Clone, Copy, Default)]
pub struct ForceFieldTool<'a> {
    /// Operation One of: add, update, remove, list.
    pub action: &'a str,
    /// What it moves. Default all of them.
    pub affects: Option<&'a [&'a str]>,
    /// add: the way wind blows, or the axis that a vortex turns about, counterclockwise seen from its tip. By default wind blows along -Z and a vortex stands upright.
    pub direction: Option<Vector>,
    /// How it fades toward the radius, 0 to 10. 0 is even all the way.
    pub falloff: Option<f64>,
    /// Name or UUID of the force object. Required for update and remove.
    pub force: Option<&'a str>,
    /// remove: true leaves a plain empty object. Default false.
    pub keep_object: Option<bool>,
    /// Required for add. One of: wind, vortex, attraction, turbulence.
    pub kind: Option<&'a str>,
    /// add: name of the new object. By default the kind.
    pub name: Option<&'a str>,
    /// add: name or UUID of a mesh object to place the force beside, instead of position. Wind then blows toward it along +X.
    pub near: Option<&'a str>,
    /// add: world position. Default \[0, 1, 0\].
    pub position: Option<Vector>,
    /// Meters. Nothing is felt further away. null or 0 has no end. `Json::Null` clears it.
    pub radius: Option<&'a Json>,
    /// Turbulence: another seed gives other swirls.
    pub seed: Option<i64>,
    /// Meters per second of moving air. For attraction, meters per second squared.
    pub strength: Option<f64>,
    /// Turbulence: meters across one swirl.
    pub swirl_size: Option<f64>,
}
impl Fields for ForceFieldTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("affects", &self.affects);
        out.optional("direction", &self.direction);
        out.optional("falloff", &self.falloff);
        out.optional("force", &self.force);
        out.optional("keepObject", &self.keep_object);
        out.optional("kind", &self.kind);
        out.optional("name", &self.name);
        out.optional("near", &self.near);
        out.optional("position", &self.position);
        out.optional("radius", &self.radius);
        out.optional("seed", &self.seed);
        out.optional("strength", &self.strength);
        out.optional("swirlSize", &self.swirl_size);
    }
}

/// The settings of `Tools::object_shatter`.
#[derive(Clone, Copy, Default)]
pub struct ObjectShatterTool<'a> {
    /// Operation One of: run, strength, mass, restore, select, inspect.
    pub action: &'a str,
    /// World position that gets the smallest pieces. By default they are all about the same size.
    pub focus: Option<Vector>,
    /// 0 is even, 1 puts most pieces at the focus. Default 0.7.
    pub focus_strength: Option<f64>,
    /// Pieces stay together until something hits them or a strong force breaks them apart. Default true.
    pub hold: Option<bool>,
    /// Material name or UUID for the broken faces. By default a new one.
    pub inside_material: Option<&'a str>,
    /// Kilograms of all pieces together. By default the mass of the object, or its volume times 2400 kg per cubic meter when that is the usual 1 kg or it has no physics. A heavier object does not break sooner, because its bonds grow along.
    pub mass: Option<f64>,
    /// Name or UUID. For run the mesh to break. For strength, mass, restore and select one of the pieces, or the hidden original.
    pub object: Option<&'a str>,
    /// 2 to 500. Default 20.
    pub pieces: Option<i64>,
    /// Another seed breaks along other lines.
    pub seed: Option<i64>,
    /// How much pull holds, in newtons per square meter. 10000 is like dry sand, 100000 (the default, or more if the object needs more to stand) breaks when it lands, 1000000 is like weak mortar, and 100000000 hardly breaks at all. It is adjusted to the size of the object, so that the same number feels the same on a cup and on a statue.
    pub strength: Option<f64>,
}
impl Fields for ObjectShatterTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("focus", &self.focus);
        out.optional("focusStrength", &self.focus_strength);
        out.optional("hold", &self.hold);
        out.optional("insideMaterial", &self.inside_material);
        out.optional("mass", &self.mass);
        out.optional("object", &self.object);
        out.optional("pieces", &self.pieces);
        out.optional("seed", &self.seed);
        out.optional("strength", &self.strength);
    }
}

/// The settings of `Tools::weather`.
#[derive(Clone, Copy, Default)]
pub struct WeatherTool<'a> {
    /// rain, snow, or storm for heavy rain in strong wind. stop brings back fair weather. inspect only reports it. One of: rain, snow, storm, stop, inspect.
    pub kind: &'a str,
    /// How much falls: light, medium, heavy, or a number from 0 to 1. The default is medium.
    pub amount: Option<&'a Json>,
    /// How large the scene is built. 1 is real size, 0.1 a model a tenth as large. Chosen from the scene when left out.
    pub scene_scale: Option<f64>,
    /// Darker, shinier ground with puddles wherever rain gets to. On for rain. No material is changed.
    pub wet_ground: Option<bool>,
    /// How strong the wind is: none, light, fresh, strong, or meters per second from 0 to 40. The default is light.
    pub wind: Option<&'a Json>,
    /// Where the wind blows to, as the camera sees it, or degrees clockwise from -Z seen from above, 0 to 360. The default is right.
    pub wind_direction: Option<&'a Json>,
}
impl Fields for WeatherTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("kind", &self.kind);
        out.optional("amount", &self.amount);
        out.optional("sceneScale", &self.scene_scale);
        out.optional("wetGround", &self.wet_ground);
        out.optional("wind", &self.wind);
        out.optional("windDirection", &self.wind_direction);
    }
}

/// The settings of `Tools::light_edit`.
#[derive(Clone, Copy, Default)]
pub struct LightEditTool<'a> {
    /// set changes the light. inspect only reports it. One of: set, inspect.
    pub action: &'a str,
    /// Light name or UUID.
    pub light: &'a str,
    /// Whether objects block this light.
    pub casts_shadows: Option<bool>,
    /// Linear RGB color. The temperature multiplies it.
    pub color: Option<Vector>,
    /// The light falls on everything but these. An empty list means everything.
    pub except_objects: Option<&'a [&'a str]>,
    /// Stops, -20 to 20. Each step up doubles the light.
    pub exposure: Option<f64>,
    /// Name shared by lights that are mixed together after rendering. null leaves the group. `Json::Null` clears it.
    pub group: Option<&'a Json>,
    /// Height of an area light in meters.
    pub height: Option<f64>,
    /// Half angle in degrees where a spot light starts to fade.
    pub inner_cone: Option<f64>,
    /// Strength before exposure. 0 or more.
    pub intensity: Option<f64>,
    /// The light falls on these objects only. An empty list means none.
    pub only_objects: Option<&'a [&'a str]>,
    /// Half angle in degrees where a spot light ends, up to 90.
    pub outer_cone: Option<f64>,
    /// Outline of an area light. One of: rectangle, ellipse.
    pub outline: Option<&'a str>,
    /// Path to a PNG, JPEG, HEIC or TIFF file. A spot light projects it and an area light glows with it.
    pub picture_path: Option<&'a str>,
    /// How a real lamp spreads its light: Pin Spot, Downlight, Scalloped, Wide Batwing, Up and Down, Wall Washer. For point, spot and area lights. null shines evenly again. `Json::Null` clears it.
    pub profile: Option<&'a Json>,
    /// Path to an .ies file from a lamp maker, instead of profile.
    pub profile_path: Option<&'a str>,
    /// Diameter of a point or spot light in meters. Larger gives softer shadows. A bulb is 0.06, a paper lantern 0.4. 0 is hard.
    pub size: Option<f64>,
    /// Width of a sun in the sky in degrees, 0 to 90. The real sun is 0.53. Haze is about 5. 0 is hard.
    pub sun_angle: Option<f64>,
    /// Color temperature, 1700 to 20000 K. Candle 1900, bulb 2700, daylight 6500, shade 8000. null uses the color alone. `Json::Null` clears it.
    pub temperature: Option<&'a Json>,
    /// Width of an area light in meters.
    pub width: Option<f64>,
}
impl Fields for LightEditTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("light", &self.light);
        out.optional("castsShadows", &self.casts_shadows);
        out.optional("color", &self.color);
        out.optional("exceptObjects", &self.except_objects);
        out.optional("exposure", &self.exposure);
        out.optional("group", &self.group);
        out.optional("height", &self.height);
        out.optional("innerCone", &self.inner_cone);
        out.optional("intensity", &self.intensity);
        out.optional("onlyObjects", &self.only_objects);
        out.optional("outerCone", &self.outer_cone);
        out.optional("outline", &self.outline);
        out.optional("picturePath", &self.picture_path);
        out.optional("profile", &self.profile);
        out.optional("profilePath", &self.profile_path);
        out.optional("size", &self.size);
        out.optional("sunAngle", &self.sun_angle);
        out.optional("temperature", &self.temperature);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::sky_edit`.
#[derive(Clone, Copy, Default)]
pub struct SkyEditTool<'a> {
    /// set uses this sky. remove goes back to the preset sky. inspect only reports it. One of: set, remove, inspect.
    pub action: &'a str,
    /// Direction of the sun in degrees clockwise from north. 90 is east, 270 is west.
    pub azimuth: Option<f64>,
    /// Date there, as YYYY-MM-DD.
    pub date: Option<&'a str>,
    /// Sun height in degrees above the horizon, -90 to 90. Golden hour is about 5, dusk -4. Use with or without azimuth.
    pub elevation: Option<f64>,
    /// 0 is mountain air, 1 a milky summer day. The default is 0.25.
    pub haze: Option<f64>,
    /// Place in degrees, positive to the north. Use with longitude, utcOffset, date and time.
    pub latitude: Option<f64>,
    /// Place in degrees, positive to the east.
    pub longitude: Option<f64>,
    /// Turns north clockwise from -Z, in degrees. East is +X at 0.
    pub north: Option<f64>,
    /// Stars, a full moon across from the sun, and blue moonlight at night. Comes on by itself when the sun goes from day to below -4 degrees.
    pub stars: Option<bool>,
    /// Sun light that follows the sky. Without it, one is chosen or added the first time. null lets the light go. `Json::Null` clears it.
    pub sun_light: Option<&'a Json>,
    /// Time on clocks there, as HH:MM from 00:00 to 23:59.
    pub time: Option<&'a str>,
    /// Hours that clocks there are ahead of UTC, with daylight saving time.
    pub utc_offset: Option<f64>,
}
impl Fields for SkyEditTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("azimuth", &self.azimuth);
        out.optional("date", &self.date);
        out.optional("elevation", &self.elevation);
        out.optional("haze", &self.haze);
        out.optional("latitude", &self.latitude);
        out.optional("longitude", &self.longitude);
        out.optional("north", &self.north);
        out.optional("stars", &self.stars);
        out.optional("sunLight", &self.sun_light);
        out.optional("time", &self.time);
        out.optional("utcOffset", &self.utc_offset);
    }
}

/// The settings of `Tools::light_mix`.
#[derive(Clone, Copy, Default)]
pub struct LightMixTool<'a> {
    /// inspect lists groups. groupEach gives each ungrouped visible light its own group. picture renders the mix. apply gives the lights in the scene the strength and color of the mix, as one undo step. One of: inspect, groupEach, picture, apply.
    pub action: &'a str,
    /// Camera name or UUID. The shot camera by default.
    pub camera: Option<&'a str>,
    /// Frame. The first by default.
    pub frame: Option<i64>,
    /// Height in pixels.
    pub height: Option<i64>,
    /// Return the picture in the reply too.
    pub include_image: Option<bool>,
    /// Changes, one for each group. Groups that are left out stay as they are.
    pub mixes: Option<&'a Json>,
    /// Path of a .png or .exr file for the picture. An .exr also holds each light group.
    pub output_path: Option<&'a str>,
    /// Samples for each pixel, 1 to 4096. More gives less grain.
    pub samples: Option<i64>,
    /// Width in pixels.
    pub width: Option<i64>,
}
impl Fields for LightMixTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("camera", &self.camera);
        out.optional("frame", &self.frame);
        out.optional("height", &self.height);
        out.optional("includeImage", &self.include_image);
        out.optional("mixes", &self.mixes);
        out.optional("outputPath", &self.output_path);
        out.optional("samples", &self.samples);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::light_layers`.
#[derive(Clone, Copy, Default)]
pub struct LightLayersTool<'a> {
    /// Camera name or UUID. The shot camera by default.
    pub camera: Option<&'a str>,
    /// Frame. The first by default.
    pub frame: Option<i64>,
    /// Height in pixels.
    pub height: Option<i64>,
    /// Return the layers as pictures in the reply too, in the order of the reply. Name a few layers to keep it short.
    pub include_images: Option<bool>,
    /// Layers to save or return. All by default. matte, reflections, throughGlass, glow and fog add up to the picture.
    pub layers: Option<&'a [&'a str]>,
    /// Folder for the picture and each layer as PNG files, to look at. Layers without light are left out.
    pub output_directory: Option<&'a str>,
    /// Path of an .exr file that holds the picture and the layers in full range, for compositing.
    pub output_path: Option<&'a str>,
    /// Samples for each pixel, 1 to 4096. More gives less grain.
    pub samples: Option<i64>,
    /// Width in pixels. The layers fit up to 4096 by 2160.
    pub width: Option<i64>,
}
impl Fields for LightLayersTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("camera", &self.camera);
        out.optional("frame", &self.frame);
        out.optional("height", &self.height);
        out.optional("includeImages", &self.include_images);
        out.optional("layers", &self.layers);
        out.optional("outputDirectory", &self.output_directory);
        out.optional("outputPath", &self.output_path);
        out.optional("samples", &self.samples);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::scene_volume`.
#[derive(Clone, Copy, Default)]
pub struct SceneVolumeTool<'a> {
    /// Operation One of: add, update, remove, inspect.
    pub action: &'a str,
    /// Where light scatters to: 1 straight on, 0 everywhere, -1 back. -0.95 to 0.95.
    pub anisotropy: Option<f64>,
    /// How fast the hottest gas speeds up, meters per second squared.
    pub buoyancy: Option<f64>,
    /// Fuel burnt per second.
    pub burn: Option<f64>,
    /// Cells along the longest side, 8 to 256, with at most 2097152 cells in all. Default 64. Use this or detail. inspect tells the largestCells of the box.
    pub cells: Option<i64>,
    /// Linear red, green and blue from 0 to 1. The share of light that scatters on.
    pub color: Option<Vector>,
    /// Share of heat lost per second.
    pub cooling: Option<f64>,
    /// Light removed per meter where the baked density is 1, or everywhere in fog. 0 to 1000.
    pub density: Option<f64>,
    /// Smoke and fire: chooses the cells. draft 32, normal 64, fine 128 or fewer if the box cannot hold them. finest is as many as the box can hold. One of: draft, normal, fine, finest.
    pub detail: Option<&'a str>,
    /// Fog: how the noise moves, meters per second.
    pub drift: Option<Vector>,
    /// Fog: share of the box over which it fades in from its sides, 0 to 1.
    pub edge: Option<f64>,
    /// Smoke and fire: up to 16 mesh objects that give off gas, as names or as objects with settings. Replaces the present list. A listed object keeps the settings you leave out.
    pub emitters: Option<&'a Json>,
    /// Last baked frame. Default 119. At most 2000 frames.
    pub end_frame: Option<i64>,
    /// Share of smoke that disappears per second.
    pub fade: Option<f64>,
    /// Fog: the same everywhere, or thinner higher up. One of: uniform, height.
    pub falloff: Option<&'a str>,
    /// Fire: how strongly the flames light what is around them, 0 to 3. New fires have 1, which looks natural. The flames themselves look the same at any value. At 0 only Realistic rendering lights the surroundings, and faintly.
    pub firelight: Option<f64>,
    /// add: true places and sizes the box as Add does in the app. Smoke and fire fit around the emitters, or get a small source that pictures do not show when you name none. Fog fills the scene. Leave out position and size.
    pub fit: Option<bool>,
    /// Fire: fine tongues of flame that are added when it is drawn, 0 to 1. Default 0.55. They are not part of the simulation. 0 shows only the simulation.
    pub flame_detail: Option<f64>,
    /// Brightness of flames. 0 is dark.
    pub glow: Option<f64>,
    /// Fog with height falloff: meters over which it thins to about a third.
    pub height: Option<f64>,
    /// update with size: sides that stay where they are, such as \[bottom\], as when a dot on the box is dragged. Objects parented to the box keep their place too. Without it the box grows around its middle.
    pub keep: Option<&'a [&'a str]>,
    /// Required for add. Changing it on update keeps the box, and between smoke and fire also the emitters, obstacles, frames and cells. One of: smoke, fire, fog.
    pub kind: Option<&'a str>,
    /// add: name of the new object. By default the kind, numbered when taken.
    pub name: Option<&'a str>,
    /// Fog: how much noise thins it, 0 to 1.
    pub noise: Option<f64>,
    /// Fog: size of its patches in meters.
    pub noise_size: Option<f64>,
    /// Volume object name or UUID. Required for update and remove.
    pub object: Option<&'a str>,
    /// Smoke and fire: up to 16 mesh objects that gas flows around, as names or as objects with settings. Replaces the present list. A listed object keeps the settings you leave out.
    pub obstacles: Option<&'a Json>,
    /// Sides of the box that gas leaves through.
    pub open_sides: Option<&'a [&'a str]>,
    /// Middle of the box, relative to its parent. By default add stands the box on the ground at the origin.
    pub position: Option<Vector>,
    /// Another number gives other whirls or patches.
    pub seed: Option<i64>,
    /// Sides of the box in meters, each 0.1 to 100. Default \[2.5, 3, 2.5\], or \[2, 3, 2\] for fog. A box that would hold too many cells gets fewer, unless you pass cells.
    pub size: Option<Vector>,
    /// First baked frame. Default 0.
    pub start_frame: Option<i64>,
    /// Keeps small whirls alive, 0 to 10.
    pub swirl: Option<f64>,
    /// Color of the hottest flames in kelvin, 500 to 20000.
    pub temperature: Option<f64>,
    /// Strength of random pushes, meters per second squared.
    pub turbulence: Option<f64>,
    /// How fast smoke of density 1 pulls itself down, meters per second squared.
    pub weight: Option<f64>,
}
impl Fields for SceneVolumeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("anisotropy", &self.anisotropy);
        out.optional("buoyancy", &self.buoyancy);
        out.optional("burn", &self.burn);
        out.optional("cells", &self.cells);
        out.optional("color", &self.color);
        out.optional("cooling", &self.cooling);
        out.optional("density", &self.density);
        out.optional("detail", &self.detail);
        out.optional("drift", &self.drift);
        out.optional("edge", &self.edge);
        out.optional("emitters", &self.emitters);
        out.optional("endFrame", &self.end_frame);
        out.optional("fade", &self.fade);
        out.optional("falloff", &self.falloff);
        out.optional("firelight", &self.firelight);
        out.optional("fit", &self.fit);
        out.optional("flameDetail", &self.flame_detail);
        out.optional("glow", &self.glow);
        out.optional("height", &self.height);
        out.optional("keep", &self.keep);
        out.optional("kind", &self.kind);
        out.optional("name", &self.name);
        out.optional("noise", &self.noise);
        out.optional("noiseSize", &self.noise_size);
        out.optional("object", &self.object);
        out.optional("obstacles", &self.obstacles);
        out.optional("openSides", &self.open_sides);
        out.optional("position", &self.position);
        out.optional("seed", &self.seed);
        out.optional("size", &self.size);
        out.optional("startFrame", &self.start_frame);
        out.optional("swirl", &self.swirl);
        out.optional("temperature", &self.temperature);
        out.optional("turbulence", &self.turbulence);
        out.optional("weight", &self.weight);
    }
}

/// The settings of `Tools::volume_bake`.
#[derive(Clone, Copy, Default)]
pub struct VolumeBakeTool<'a> {
    /// Operation One of: run, cancel, clear, status.
    pub action: &'a str,
    /// Smoke or fire object, by name or UUID.
    pub object: &'a str,
    /// run: false answers at once and bakes in the background. If the document changes meanwhile, the bake is kept and shows as outOfDate. Default true.
    pub wait: Option<bool>,
}
impl Fields for VolumeBakeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.optional("wait", &self.wait);
    }
}

/// The settings of `Tools::volume_convert`.
#[derive(Clone, Copy, Default)]
pub struct VolumeConvertTool<'a> {
    /// One smoke or fire object, or one or more meshes that become a single fog.
    pub objects: &'a [&'a str],
    /// Cells along the longest side, 16 to 160. Default 80 for a mesh and 96 for fog.
    pub detail: Option<i64>,
    /// Scene frame to use. Default 0, or the last baked frame of smoke and fire.
    pub frame: Option<i64>,
    /// Hide the original (default true).
    pub hide_source: Option<bool>,
    /// Smoke and fire: share that ends up inside the mesh, 0.05 to 0.995. Default 0.85. More takes in thin wisps.
    pub keep: Option<f64>,
    /// Smoke and fire: how often it is softened first, 0 to 12. Default 2.
    pub smoothing: Option<i64>,
    /// Meshes: 0 is a crisp outline and 1 a soft cloud. Default 0.3.
    pub softness: Option<f64>,
}
impl Fields for VolumeConvertTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("objects", &self.objects);
        out.optional("detail", &self.detail);
        out.optional("frame", &self.frame);
        out.optional("hideSource", &self.hide_source);
        out.optional("keep", &self.keep);
        out.optional("smoothing", &self.smoothing);
        out.optional("softness", &self.softness);
    }
}

/// The settings of `Tools::camera_edit`.
#[derive(Clone, Copy, Default)]
pub struct CameraEditTool<'a> {
    /// set changes the camera. inspect only reports it. One of: set, inspect.
    pub action: &'a str,
    /// Camera name or UUID.
    pub camera: &'a str,
    /// Blur what is out of focus. Shows in Realistic pictures.
    pub blur: Option<bool>,
    /// 0.1 to 1024. Smaller blurs more. Portraits use about 1.8.
    pub f_stop: Option<f64>,
    /// Lens in millimeters. Switches a camera without perspective to one with perspective.
    pub focal_length: Option<f64>,
    /// Meters in front of the camera, at least 0.05. Do not combine with focusObject or focusPoint.
    pub focus_distance: Option<f64>,
    /// Object name or UUID that stays sharp as it moves. null keeps the present distance. `Json::Null` clears it.
    pub focus_object: Option<&'a Json>,
    /// A world position to keep sharp. With focusObject the point moves with that object.
    pub focus_point: Option<Vector>,
    /// Lines in the camera view. Replaces the present ones. They never show in renders.
    pub guides: Option<&'a [&'a str]>,
    /// The camera follows orbiting and panning while the app looks through it.
    pub move_with_view: Option<bool>,
    /// The side of the picture that the sensor spans. automatic is the longer side. One of: automatic, horizontal, vertical.
    pub sensor_fit: Option<&'a str>,
    /// Sensor height in millimeters, 1 to 1000. Full frame is 24.
    pub sensor_height: Option<f64>,
    /// Sensor width in millimeters, 1 to 1000. Full frame is 36.
    pub sensor_width: Option<f64>,
    /// Lens shift, as a part of the side that the sensor spans. -10 to 10.
    pub shift_right: Option<f64>,
    /// Lens shift upward. Keeps tall buildings upright. -10 to 10.
    pub shift_up: Option<f64>,
    /// Squeeze of a wide-screen (anamorphic) lens, 0.1 to 10. 2 shows twice the width of the sensor. 1 is an ordinary lens.
    pub squeeze: Option<f64>,
}
impl Fields for CameraEditTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("camera", &self.camera);
        out.optional("blur", &self.blur);
        out.optional("fStop", &self.f_stop);
        out.optional("focalLength", &self.focal_length);
        out.optional("focusDistance", &self.focus_distance);
        out.optional("focusObject", &self.focus_object);
        out.optional("focusPoint", &self.focus_point);
        out.optional("guides", &self.guides);
        out.optional("moveWithView", &self.move_with_view);
        out.optional("sensorFit", &self.sensor_fit);
        out.optional("sensorHeight", &self.sensor_height);
        out.optional("sensorWidth", &self.sensor_width);
        out.optional("shiftRight", &self.shift_right);
        out.optional("shiftUp", &self.shift_up);
        out.optional("squeeze", &self.squeeze);
    }
}

/// The settings of `Tools::shape_key_edit`.
#[derive(Clone, Copy, Default)]
pub struct ShapeKeyEditTool<'a> {
    /// move_points shapes the key. mirror makes the other side, as Smile Right from Smile Left. build_on makes it add only its difference from another key. solo shows it alone. limit lets it work in one area only. One of: move_points, rename, reorder, duplicate, mute, solo, range, mirror, blend, build_on, limit, copy, clear, remove.
    pub action: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Shape key name or UUID.
    pub shape_key: &'a str,
    /// Share to blend. Default 1.
    pub amount: Option<f64>,
    /// For move_points without points, or limit without group: middle of the area, in the object's space.
    pub center: Option<Vector>,
    /// For limit: name or UUID of the vertex group where the key works. Its weights set the soft edge.
    pub group: Option<&'a str>,
    /// For limit: true to work everywhere but in the area. Default false.
    pub inverted: Option<bool>,
    /// Highest weight for range, up to 10. Default: as it is.
    pub maximum: Option<f64>,
    /// Lowest weight for range, from -10. Default: as it is.
    pub minimum: Option<f64>,
    /// New name for rename.
    pub name: Option<&'a str>,
    /// How far the middle of the area moves.
    pub offset: Option<Vector>,
    /// For mute, solo and limit. Default true. With limit, false lets the key work everywhere again.
    pub on: Option<bool>,
    /// Other shape key for build_on and blend. Leave out for the base shape.
    pub other: Option<&'a str>,
    /// Position in the list for reorder, from 0.
    pub place: Option<i64>,
    /// For move_points: offsets by vertex ID, as {"12": \[0, 0.1, 0\]}.
    pub points: Option<&'a Json>,
    /// Size of that area. It fades out toward its edge. limit makes a vertex group from it.
    pub radius: Option<f64>,
    /// Objects that get the key with copy. They need the same points.
    pub targets: Option<&'a [&'a str]>,
}
impl Fields for ShapeKeyEditTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.field("shapeKey", &self.shape_key);
        out.optional("amount", &self.amount);
        out.optional("center", &self.center);
        out.optional("group", &self.group);
        out.optional("inverted", &self.inverted);
        out.optional("maximum", &self.maximum);
        out.optional("minimum", &self.minimum);
        out.optional("name", &self.name);
        out.optional("offset", &self.offset);
        out.optional("on", &self.on);
        out.optional("other", &self.other);
        out.optional("place", &self.place);
        out.optional("points", &self.points);
        out.optional("radius", &self.radius);
        out.optional("targets", &self.targets);
    }
}

/// The settings of `Tools::face_slider_edit`.
#[derive(Clone, Copy, Default)]
pub struct FaceSliderEditTool<'a> {
    /// add makes sliders for keys that have none. blink turns automatic blinking on or off. glance keys approach, hold and return on a two-axis slider with no keys in this clip. Give clip, arrival frame, x and y. One of: add, move, glance, rename, place, remove, blink.
    pub action: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// With move: write a keyframe into this clip.
    pub clip: Option<&'a str>,
    /// Frame of the keyframe. Needs clip.
    pub frame: Option<i64>,
    /// With move, clip and frame, write face keys without changing the rest expression. Requires an unlayered clip and undriven slider.
    pub key_only: Option<bool>,
    /// New name for rename.
    pub name: Option<&'a str>,
    /// With blink: true to blink by itself, false to stop.
    pub on: Option<bool>,
    /// New place in the object's space for place.
    pub position: Option<Vector>,
    /// Shape keys for add. Default all. A left and a right key share one pad.
    pub shape_keys: Option<&'a [&'a str]>,
    /// Slider name or UUID. Needed for every action but add and blink.
    pub slider: Option<&'a str>,
    /// Knob from -1 (left) to 1 (right) for move. Default: as it is.
    pub x: Option<f64>,
    /// Knob from -1 (down) to 1 (up) for move. Default: as it is.
    pub y: Option<f64>,
}
impl Fields for FaceSliderEditTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.optional("clip", &self.clip);
        out.optional("frame", &self.frame);
        out.optional("keyOnly", &self.key_only);
        out.optional("name", &self.name);
        out.optional("on", &self.on);
        out.optional("position", &self.position);
        out.optional("shapeKeys", &self.shape_keys);
        out.optional("slider", &self.slider);
        out.optional("x", &self.x);
        out.optional("y", &self.y);
    }
}

/// The settings of `Tools::mesh_paint_colors`.
#[derive(Clone, Copy, Default)]
pub struct MeshPaintColorsTool<'a> {
    /// fill colors whole meshes or the given faces. stroke paints along points on the surface. inspect reports the layers and the most common colors. One of: fill, stroke, inspect.
    pub action: &'a str,
    /// The meshes to color, in one undo step.
    pub objects: &'a [&'a str],
    /// sRGB color, each 0 to 1. Needed for fill, and for stroke unless it erases or smooths.
    pub color: Option<Vector>,
    /// Color only these faces. Works with one object.
    pub face_i_ds: Option<&'a [usize]>,
    /// For stroke: the part of the radius at full strength, 0 to 1 (default 0.5).
    pub hardness: Option<f64>,
    /// 0 to 1. Paints how heavy the ink lines of an anime look are, in place of a color: 1 leaves them alone, 0 takes them away. The surface keeps its color.
    pub line_weight: Option<f64>,
    /// For stroke: paint the other side too, across the object's X axis (default false).
    pub mirror: Option<bool>,
    /// For stroke: paint puts down color, erase brings the plain material back, smooth blends neighbors (default paint). One of: paint, erase, smooth.
    pub mode: Option<&'a str>,
    /// Name of a color of the project palette, in place of color. The paint then follows the palette and its looks.
    pub palette_color: Option<&'a str>,
    /// For stroke: 1 to 4096 points in meters, in order.
    pub points: Option<&'a [Vector]>,
    /// For stroke: brush radius in meters.
    pub radius: Option<f64>,
    /// For stroke: 0 to 1 (default 1).
    pub strength: Option<f64>,
    /// For stroke: give each face one flat color, the usual low-poly look (default false).
    pub whole_faces: Option<bool>,
}
impl Fields for MeshPaintColorsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("objects", &self.objects);
        out.optional("color", &self.color);
        out.optional("faceIDs", &self.face_i_ds);
        out.optional("hardness", &self.hardness);
        out.optional("lineWeight", &self.line_weight);
        out.optional("mirror", &self.mirror);
        out.optional("mode", &self.mode);
        out.optional("paletteColor", &self.palette_color);
        out.optional("points", &self.points);
        out.optional("radius", &self.radius);
        out.optional("strength", &self.strength);
        out.optional("wholeFaces", &self.whole_faces);
    }
}

/// The settings of `Tools::inspect_blend`.
#[derive(Clone, Copy, Default)]
pub struct InspectBlendTool<'a> {
    /// Path to the local .blend file to inspect.
    pub path: &'a str,
}
impl Fields for InspectBlendTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("path", &self.path);
    }
}

/// The settings of `Tools::convert_blend`.
#[derive(Clone, Copy, Default)]
pub struct ConvertBlendTool<'a> {
    /// Path for a new .macpoly project. Existing files are refused.
    pub destination: &'a str,
    /// Path to the local .blend file.
    pub path: &'a str,
    /// Accept reviewed conversion losses (default false). Required for library access.
    pub accept_losses: Option<bool>,
    /// Optional authorized folder containing the project and direct linked Blender libraries. Omit to leave libraries closed.
    pub library_root: Option<&'a str>,
}
impl Fields for ConvertBlendTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("destination", &self.destination);
        out.field("path", &self.path);
        out.optional("acceptLosses", &self.accept_losses);
        out.optional("libraryRoot", &self.library_root);
    }
}

/// The settings of `Tools::import_scene`.
#[derive(Clone, Copy, Default)]
pub struct ImportSceneTool<'a> {
    /// Files to read, at most 64.
    pub paths: &'a [&'a str],
    /// Default import. inspect reads the files and changes nothing. One of: import, inspect.
    pub action: Option<&'a str>,
    /// With earlier replace, also add objects that only the file has now (default true).
    pub add_new: Option<bool>,
    /// What one unit of an Alembic file is (default meters). One of: meters, centimeters, millimeters.
    pub alembic_unit: Option<&'a str>,
    /// What to do when a file was imported before: add another copy (default), or replace the earlier import. replace fails when there is none. Characters keep moves made in the scene, fitted to the new body. Shape keys keep their sliders, and clothes and hair from MacPoly are fitted again. One of: add, replace.
    pub earlier: Option<&'a str>,
    /// With earlier replace, for shapes that were changed in the scene since the import: ask fails and names them (default), keep leaves them, replace takes the shape from the file. One of: ask, keep, replace.
    pub edited_here: Option<&'a str>,
    /// Replace the current document instead of adding to it (default false).
    pub replace_scene: Option<bool>,
    /// Folder that linked images and layers may be read from.
    pub root: Option<&'a str>,
    /// Leave out skeletons, shape keys and all motion (default false).
    pub static_only: Option<bool>,
    /// Versions to use, by the id that inspect reports, such as {"/Car{color}": "red"}.
    pub versions: Option<&'a Json>,
}
impl Fields for ImportSceneTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("paths", &self.paths);
        out.optional("action", &self.action);
        out.optional("addNew", &self.add_new);
        out.optional("alembicUnit", &self.alembic_unit);
        out.optional("earlier", &self.earlier);
        out.optional("editedHere", &self.edited_here);
        out.optional("replaceScene", &self.replace_scene);
        out.optional("root", &self.root);
        out.optional("staticOnly", &self.static_only);
        out.optional("versions", &self.versions);
    }
}

/// The settings of `Tools::motion_cache`.
#[derive(Clone, Copy, Default)]
pub struct MotionCacheTool<'a> {
    /// Operation One of: record, open, save, set, remove, inspect.
    pub action: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Seconds before the motion starts.
    pub delay: Option<f64>,
    /// Last frame to record or save. Default: end of the active clip.
    pub end_frame: Option<i64>,
    /// The .pc2 or .mdd file for open and save. save does not replace a file.
    pub path: Option<&'a str>,
    /// Whether the motion plays.
    pub playing: Option<bool>,
    /// Start again at the end.
    pub repeats: Option<bool>,
    /// 0.001 to 1000.
    pub speed: Option<f64>,
    /// First frame to record or save. Default: start of the active clip.
    pub start_frame: Option<i64>,
    /// Which way is up in the file (default automatic for open, y for save). One of: automatic, y, z.
    pub up_axis: Option<&'a str>,
}
impl Fields for MotionCacheTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.optional("delay", &self.delay);
        out.optional("endFrame", &self.end_frame);
        out.optional("path", &self.path);
        out.optional("playing", &self.playing);
        out.optional("repeats", &self.repeats);
        out.optional("speed", &self.speed);
        out.optional("startFrame", &self.start_frame);
        out.optional("upAxis", &self.up_axis);
    }
}

/// The settings of `Tools::asset_library`.
#[derive(Clone, Copy, Default)]
pub struct AssetLibraryTool<'a> {
    /// list and use local assets, mark or unmark project assets, onlineSearch catalogs, onlineUse downloaded assets, credits for imported models, discover across providers, planScene and buildScene. One of: list, use, mark, unmark, onlineSearch, onlineUse, credits, discover, planScene, buildScene.
    pub action: &'a str,
    /// use: name or ID from list. onlineUse: exact asset ID from onlineSearch.
    pub asset: Option<&'a str>,
    /// onlineSearch: filter by the asset type reported by the catalog. One of: model, material, environment, character, animation, pack.
    pub asset_type: Option<&'a str>,
    /// mark: who made it.
    pub author: Option<&'a str>,
    /// list: only this catalog and those inside it. mark: where to file it, such as Furniture/Chairs.
    pub catalog: Option<&'a str>,
    /// onlineSearch: exact category from the catalog.
    pub category: Option<&'a str>,
    /// mark and unmark: name or ID of a collection.
    pub collection: Option<&'a str>,
    /// onlineSearch: nextCursor from the previous live Sketchfab page.
    pub cursor: Option<&'a str>,
    /// onlineUse: allow downloading missing assets after checking size and license. Default false.
    pub download: Option<bool>,
    /// onlineSearch: list only models already on this Mac.
    pub downloaded_only: Option<bool>,
    /// buildScene: frame placed models with a new active camera. Default true.
    pub frame_scene: Option<bool>,
    /// mark and unmark: name or ID of a node group, from geo_group_list. It then stays in the project when no object uses it.
    pub group: Option<&'a str>,
    /// Project or folder on disk to look in. Leave it out for this project and the artist's own libraries.
    pub library: Option<&'a str>,
    /// Filter or restrict use by license. Commercial includes CC0 and CC BY. One of: all, commercial, cc0, attribution.
    pub license: Option<&'a str>,
    /// onlineSearch: 1 to 50 results, default 20.
    pub limit: Option<i64>,
    /// onlineSearch: send search and category to Sketchfab. Default false searches local metadata only.
    pub live: Option<bool>,
    /// mark and unmark: name or ID of a material.
    pub material: Option<&'a str>,
    /// onlineSearch: maximum length in meters of the model’s longest side.
    pub max_size: Option<f64>,
    /// use: reuse shares what is already here, append copies everything, link keeps it connected to its project. Default reuse. One of: reuse, append, link.
    pub method: Option<&'a str>,
    /// mark and unmark: object whose geometry nodes are meant.
    pub nodes: Option<&'a str>,
    /// use or onlineUse: direction the surface there faces. Default is up.
    pub normal: Option<Vector>,
    /// use or onlineUse: mesh object that gets a material, geometry nodes, a node group or a pose. mark and unmark: the object.
    pub object: Option<&'a str>,
    /// onlineSearch: skip this many matches, default 0.
    pub offset: Option<i64>,
    /// onlineSearch: exact game pack name from the packs list.
    pub pack: Option<&'a str>,
    /// mark: true draws the picture again, also over one that the artist chose. The first mark always draws one.
    pub picture: Option<bool>,
    /// onlineUse: place 1–16 models together instead of giving a single asset. At most 512 MiB of distinct source assets.
    pub placements: Option<&'a Json>,
    /// buildScene: reviewed plan ID from planScene with the same text and license.
    pub plan_id: Option<&'a str>,
    /// mark and unmark: name or ID of a saved pose of an armature.
    pub pose: Option<&'a str>,
    /// use or onlineUse: point in world meters that a model stands on. Default is the middle of the ground.
    pub position: Option<Vector>,
    /// Provider ID. Defaults to the first provider. onlineSearch lists all providers.
    pub provider: Option<&'a str>,
    /// Online texture resolution in K. Omit to use the recommended size. Only applies to assets with resolution choices.
    pub resolution_k: Option<i64>,
    /// list or onlineSearch: match words. discover: semantic query. planScene and buildScene: same scene description in English.
    pub search: Option<&'a str>,
    /// onlineUse: retarget an animation to this armature. use: armature that gets a pose, by name or ID. Otherwise the one that moves object.
    pub skeleton: Option<&'a str>,
    /// use or onlineUse: material slot of the object, from 0. Default 0.
    pub slot: Option<i64>,
    /// mark: a short description.
    pub summary: Option<&'a str>,
    /// mark: words to find it by.
    pub tags: Option<&'a [&'a str]>,
    /// mark and unmark: true for the sky, light and finish of the scene.
    pub world: Option<bool>,
}
impl Fields for AssetLibraryTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("asset", &self.asset);
        out.optional("assetType", &self.asset_type);
        out.optional("author", &self.author);
        out.optional("catalog", &self.catalog);
        out.optional("category", &self.category);
        out.optional("collection", &self.collection);
        out.optional("cursor", &self.cursor);
        out.optional("download", &self.download);
        out.optional("downloadedOnly", &self.downloaded_only);
        out.optional("frameScene", &self.frame_scene);
        out.optional("group", &self.group);
        out.optional("library", &self.library);
        out.optional("license", &self.license);
        out.optional("limit", &self.limit);
        out.optional("live", &self.live);
        out.optional("material", &self.material);
        out.optional("maxSize", &self.max_size);
        out.optional("method", &self.method);
        out.optional("nodes", &self.nodes);
        out.optional("normal", &self.normal);
        out.optional("object", &self.object);
        out.optional("offset", &self.offset);
        out.optional("pack", &self.pack);
        out.optional("picture", &self.picture);
        out.optional("placements", &self.placements);
        out.optional("planID", &self.plan_id);
        out.optional("pose", &self.pose);
        out.optional("position", &self.position);
        out.optional("provider", &self.provider);
        out.optional("resolutionK", &self.resolution_k);
        out.optional("search", &self.search);
        out.optional("skeleton", &self.skeleton);
        out.optional("slot", &self.slot);
        out.optional("summary", &self.summary);
        out.optional("tags", &self.tags);
        out.optional("world", &self.world);
    }
}

/// The settings of `Tools::object_attach_to_bone`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAttachToBoneTool<'a> {
    /// attach holds it always, detach frees it for good, pick_up and let_go add keys at 'frame', list changes nothing. Each change is one undo step. One of: attach, detach, pick_up, let_go, list.
    pub action: &'a str,
    /// attach and pick_up: name or ID of the bone, such as Hand.R.
    pub bone: Option<&'a str>,
    /// Name or ID of the skinned character or its armature. Needed for attach and pick_up when more than one has such a bone. list: only this one.
    pub character: Option<&'a str>,
    /// Animation name or ID. Default the active one. pick_up and let_go create one if there is none, and add a layer called Props to one made of strips.
    pub clip: Option<&'a str>,
    /// pick_up and let_go: the frame it happens at. attach, detach and list: the pose to go by. Default 0.
    pub frame: Option<i64>,
    /// Name or ID of the object to attach. Required except for list.
    pub object: Option<&'a str>,
    /// attach and pick_up: keep leaves the object where it is, bone puts its origin on the bone's head with its Y axis along the bone, hand lays its handle into the closed hand with the blade up, whatever pose shows. For hand, the object's origin should be the middle of its handle. Default keep. One of: keep, bone, hand.
    pub place: Option<&'a str>,
}
impl Fields for ObjectAttachToBoneTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("bone", &self.bone);
        out.optional("character", &self.character);
        out.optional("clip", &self.clip);
        out.optional("frame", &self.frame);
        out.optional("object", &self.object);
        out.optional("place", &self.place);
    }
}

/// The settings of `Tools::object_rule_set`.
#[derive(Clone, Copy, Default)]
pub struct ObjectRuleSetTool<'a> {
    /// Name or ID of the object that the rule moves.
    pub object: &'a str,
    /// keepDistance, matchObject and moveInStepWith: name or ID of a bone of the character 'target'.
    pub bone: Option<&'a str>,
    /// Animation name or ID for the pose to go by. Default the active one.
    pub clip: Option<&'a str>,
    /// Edit this rule instead of adding one. Settings that are left out stay. See constraint_list.
    pub constraint_id: Option<&'a str>,
    /// Whether the rule is on. Default true.
    pub enabled: Option<bool>,
    /// The pose to go by for the distance, for followMix and for the result. Default 0.
    pub frame: Option<i64>,
    /// stayOnSurface: meters between the underside of the object and the surface. 0 touches (default). Things without a mesh, such as empties, are measured from their pivot. For the goal of a foot, the default lets its sole touch.
    pub gap: Option<f64>,
    /// moveInStepWith: go on in proportion before the start and after the end. Default false, so it stops there.
    pub goes_on: Option<bool>,
    /// stayOnSurface: surfaces higher than this above the object are passed by, such as a roof. 0 or less always takes the highest surface (default).
    pub headroom: Option<f64>,
    /// Strength from 0 to 1. Default 1. It can have keys.
    pub influence: Option<f64>,
    /// limitScale: largest scale \[x, y, z\].
    pub largest: Option<Vector>,
    /// stayOnSurface: turn the object to the slope. Default false, but true for the goal of a foot, which then tilts with it.
    pub leans: Option<bool>,
    /// keepDistance: meters between the two origins. Default the distance at 'frame'.
    pub length: Option<f64>,
    /// stayOnSurface: height of the floor without a target. For ride, also the height that its ups and downs count from. Default 0, or the height of the ankle when the goal of a foot rides. Switching the way of a foot fits 'gap' and 'level', so that it stays as high as it was.
    pub level: Option<f64>,
    /// followMix: up to 8 things to follow together. They take the place of the parent, and the object stays where it is at 'frame'.
    pub members: Option<&'a Json>,
    /// moveInStepWith: what the object does in answer.
    pub result: Option<&'a Json>,
    /// The kind of rule. Required for a new one. One of: keepDistance, stayOnSurface, matchObject, limitScale, followMix, moveInStepWith.
    pub rule: Option<&'a str>,
    /// keepDistance: the only axis of its parent it slides along, as a piston does. none lets it move freely (default). One of: none, x, y, z.
    pub slide: Option<&'a str>,
    /// limitScale: smallest scale \[x, y, z\].
    pub smallest: Option<Vector>,
    /// moveInStepWith: the movement of the target that drives it.
    pub source: Option<&'a Json>,
    /// What it follows: name or ID of an object, or of a character when 'bone' is given. For stayOnSurface the ground; without one it is a level floor.
    pub target: Option<&'a str>,
    /// keepDistance: rod keeps it exactly (default), rope at most, bumper at least. stayOnSurface: rest stands on it (default), neverThrough is free above it, ride keeps its own ups and downs, such as steps. One of: rod, rope, bumper, rest, neverThrough, ride.
    pub way: Option<&'a str>,
    /// stayOnSurface: how wide it stands in meters. The slope is taken over this width. Default 0.1, or the length of a foot.
    pub width: Option<f64>,
}
impl Fields for ObjectRuleSetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("bone", &self.bone);
        out.optional("clip", &self.clip);
        out.optional("constraintID", &self.constraint_id);
        out.optional("enabled", &self.enabled);
        out.optional("frame", &self.frame);
        out.optional("gap", &self.gap);
        out.optional("goesOn", &self.goes_on);
        out.optional("headroom", &self.headroom);
        out.optional("influence", &self.influence);
        out.optional("largest", &self.largest);
        out.optional("leans", &self.leans);
        out.optional("length", &self.length);
        out.optional("level", &self.level);
        out.optional("members", &self.members);
        out.optional("result", &self.result);
        out.optional("rule", &self.rule);
        out.optional("slide", &self.slide);
        out.optional("smallest", &self.smallest);
        out.optional("source", &self.source);
        out.optional("target", &self.target);
        out.optional("way", &self.way);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::game_asset_set`.
#[derive(Clone, Copy, Default)]
pub struct GameAssetSetTool<'a> {
    /// Mesh objects to set up alike.
    pub objects: &'a [&'a str],
    /// Collision shapes, up to 64. A box, sphere or capsule without any sizes fits the mesh and follows it when the mesh changes later. With a size, center or turn it stays as given. Replaces the present shapes, and \[\] removes them. For an arch, a hut or a chair use game_asset_hollow.
    pub collision: Option<&'a Json>,
    /// Share of the screen height below which nothing is drawn. 0 never hides. Needs a level.
    pub hide_below: Option<f64>,
    /// LOD1 onwards, most detailed first, up to 7. LOD0 is the object itself. Replaces the present levels, and \[\] removes them. A good start is \[{"triangles":0.5},{"triangles":0.25},{"triangles":0.125}\].
    pub levels: Option<&'a Json>,
    /// How many pixels the longest side of the object covers on screen when it is closest, 16 to 8192. Decides how large its images need to be, see game_asset_textures. 0 goes back to the default of 1080.
    pub screen_pixels: Option<i64>,
}
impl Fields for GameAssetSetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("objects", &self.objects);
        out.optional("collision", &self.collision);
        out.optional("hideBelow", &self.hide_below);
        out.optional("levels", &self.levels);
        out.optional("screenPixels", &self.screen_pixels);
    }
}

/// The settings of `Tools::game_asset_textures`.
#[derive(Clone, Copy, Default)]
pub struct GameAssetTexturesTool<'a> {
    /// Mesh objects whose images to bring down, each with everything below it.
    pub objects: &'a [&'a str],
}
impl Fields for GameAssetTexturesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("objects", &self.objects);
    }
}

/// The settings of `Tools::game_asset_check`.
#[derive(Clone, Copy, Default)]
pub struct GameAssetCheckTool<'a> {
    /// Animation clips to include, such as \["Idle", "Walk"\]. The first one becomes the main clip. By default all clips, and \[\] includes none.
    pub clips: Option<&'a [&'a str]>,
    /// The engine that will read the file. gltf keeps to the open glTF extensions. One of: gltf, unreal, unity, godot.
    pub engine: Option<&'a str>,
    /// File format. By default fbx for unreal and unity, glb for godot and gltf. One of: fbx, glb, gltf.
    pub format: Option<&'a str>,
    /// Objects to check, each with everything below it. By default all objects with detail levels, collision, or textures or light that were baked.
    pub objects: Option<&'a [&'a str]>,
}
impl Fields for GameAssetCheckTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("clips", &self.clips);
        out.optional("engine", &self.engine);
        out.optional("format", &self.format);
        out.optional("objects", &self.objects);
    }
}

/// The settings of `Tools::game_asset_export`.
#[derive(Clone, Copy, Default)]
pub struct GameAssetExportTool<'a> {
    /// The engine that will read the file. gltf keeps to the open glTF extensions. One of: gltf, unreal, unity, godot.
    pub engine: &'a str,
    /// Objects to export, each with everything below it. An empty that holds the parts makes one asset.
    pub objects: &'a [&'a str],
    /// Write no file when one object is refused. Default false.
    pub all_or_nothing: Option<bool>,
    /// Losses you accept, by the codes that game_asset_check reports.
    pub allow_loss: Option<&'a [&'a str]>,
    /// Put each object's pivot at the origin of its file, wherever it stands in the scene. Needs outputDirectory. Default false.
    pub at_origin: Option<bool>,
    /// Write the automatic blinking of characters into the clips. Use false when the game blinks the eyes itself. Default true.
    pub blinking: Option<bool>,
    /// Animation clips to include, such as \["Idle", "Walk"\]. The first one becomes the main clip. By default all clips, and \[\] includes none.
    pub clips: Option<&'a [&'a str]>,
    /// Write up to eight bones for each point instead of the four strongest. For GLB, glTF and FBX, and only for engines that read eight. An engine that reads four bends those points differently. Default false.
    pub eight_bones: Option<bool>,
    /// File format. By default fbx for unreal and unity, glb for godot and gltf. One of: fbx, glb, gltf.
    pub format: Option<&'a str>,
    /// Freeze this frame instead of including the clips.
    pub frame: Option<i64>,
    /// Put all plain colors into one small picture, so that they share one material and a game draws an object with fewer calls. The scene stays as it is. Glass, glow, textures and painted parts keep their own material, and FBX only joins equal roughness and metal. Objects stay separate. Default false.
    pub join_colors: Option<bool>,
    /// Folder for one file per object. Made when it is not there.
    pub output_directory: Option<&'a str>,
    /// One file for all objects, ending in the format's own extension.
    pub output_path: Option<&'a str>,
    /// Replace files that are already there. Default false.
    pub overwrite: Option<bool>,
    /// Give objects with light in their points (light_bake) unlit materials, so that lamps in the engine do not light them twice. GLB and glTF only. Glowing and glass materials stay as they are. Default false.
    pub unlit: Option<bool>,
}
impl Fields for GameAssetExportTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("engine", &self.engine);
        out.field("objects", &self.objects);
        out.optional("allOrNothing", &self.all_or_nothing);
        out.optional("allowLoss", &self.allow_loss);
        out.optional("atOrigin", &self.at_origin);
        out.optional("blinking", &self.blinking);
        out.optional("clips", &self.clips);
        out.optional("eightBones", &self.eight_bones);
        out.optional("format", &self.format);
        out.optional("frame", &self.frame);
        out.optional("joinColors", &self.join_colors);
        out.optional("outputDirectory", &self.output_directory);
        out.optional("outputPath", &self.output_path);
        out.optional("overwrite", &self.overwrite);
        out.optional("unlit", &self.unlit);
    }
}

/// The settings of `Tools::game_asset_far_picture`.
#[derive(Clone, Copy, Default)]
pub struct GameAssetFarPictureTool<'a> {
    /// Mesh objects, each drawn on its own.
    pub objects: &'a [&'a str],
    /// Share of the screen height below which the cards are shown, above 0 and below 1. Default 0.1, or less when the level before needs it. Larger values make larger images.
    pub below: Option<f64>,
    /// Upright cards, 1 to 3, each seen from both sides. Default 2. Use 1 for something flat and 3 for something round.
    pub cards: Option<i64>,
    /// Add a card for a camera that looks down. Default false.
    pub from_above: Option<bool>,
}
impl Fields for GameAssetFarPictureTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("objects", &self.objects);
        out.optional("below", &self.below);
        out.optional("cards", &self.cards);
        out.optional("fromAbove", &self.from_above);
    }
}

/// The settings of `Tools::game_asset_hollow`.
#[derive(Clone, Copy, Default)]
pub struct GameAssetHollowTool<'a> {
    /// Mesh objects, each fitted on its own.
    pub objects: &'a [&'a str],
    /// Keep boxes and other collision shapes that are already there, and replace only earlier fitted hulls. Default false replaces all.
    pub keep_others: Option<bool>,
    /// Most hulls per object, 1 to 64. Default 16. Fewer are used when they are enough.
    pub limit: Option<i64>,
}
impl Fields for GameAssetHollowTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("objects", &self.objects);
        out.optional("keepOthers", &self.keep_others);
        out.optional("limit", &self.limit);
    }
}

/// The settings of `Tools::game_asset_palette`.
#[derive(Clone, Copy, Default)]
pub struct GameAssetPaletteTool<'a> {
    /// Swatches to change.
    pub colors: Option<&'a Json>,
    /// Mesh objects to move to the palette. Leave out to only change colors.
    pub objects: Option<&'a [&'a str]>,
    /// Name of the shared material. Default Palette. Use the same name to add to it.
    pub palette: Option<&'a str>,
}
impl Fields for GameAssetPaletteTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("colors", &self.colors);
        out.optional("objects", &self.objects);
        out.optional("palette", &self.palette);
    }
}

/// The settings of `Tools::project_palette`.
#[derive(Clone, Copy, Default)]
pub struct ProjectPaletteTool<'a> {
    /// Gather the plain materials and painted colors of the project into the palette. They keep their look and follow the palette from then on.
    pub collect: Option<bool>,
    /// Colors to add or change.
    pub colors: Option<&'a Json>,
    /// Meshes or faces to paint with a palette color, on their points.
    pub fills: Option<&'a Json>,
    /// Materials that follow a color. They take its color, roughness and metal.
    pub links: Option<&'a Json>,
    /// The look that the project shows from now on.
    pub look: Option<&'a str>,
    /// Looks to add or change. They are handled before the colors.
    pub looks: Option<&'a Json>,
    /// Remove the whole palette. Everything keeps the colors it has.
    pub remove: Option<bool>,
}
impl Fields for ProjectPaletteTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("collect", &self.collect);
        out.optional("colors", &self.colors);
        out.optional("fills", &self.fills);
        out.optional("links", &self.links);
        out.optional("look", &self.look);
        out.optional("looks", &self.looks);
        out.optional("remove", &self.remove);
    }
}

/// The settings of `Tools::mesh_bevel`.
#[derive(Clone, Copy, Default)]
pub struct MeshBevelTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Bevel width in meters.
    pub width: f64,
    /// Tolerance for faceDirection (default 35).
    pub angle_tolerance_degrees: Option<f64>,
    /// How strips meet at a corner (default smooth). One of: smooth, flat, point.
    pub corner: Option<&'a str>,
    /// Explicit edge IDs to bevel.
    pub edge_i_ds: Option<&'a [usize]>,
    /// Select edges of faces matching direction (+X,-X,+Y,-Y,+Z,-Z) or 'all' for all edges.
    pub face_direction: Option<&'a str>,
    /// The part in words, such as "top rim" or "vertical edges". See mesh_select_faces.
    pub part: Option<&'a str>,
    /// Shape of the curve: 0 hollow, 0.25 straight, 0.5 round, 1 square (default 0.5).
    pub profile: Option<f64>,
    /// Number of bevel profile segments, 1 to 32 (default 1).
    pub segments: Option<i64>,
}
impl Fields for MeshBevelTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("width", &self.width);
        out.optional("angleToleranceDegrees", &self.angle_tolerance_degrees);
        out.optional("corner", &self.corner);
        out.optional("edgeIDs", &self.edge_i_ds);
        out.optional("faceDirection", &self.face_direction);
        out.optional("part", &self.part);
        out.optional("profile", &self.profile);
        out.optional("segments", &self.segments);
    }
}

/// The settings of `Tools::mesh_reshape`.
#[derive(Clone, Copy, Default)]
pub struct MeshReshapeTool<'a> {
    /// push_pull: Move the selection the same distance away from its center, or toward it. shear: Slant the selection along one axis. solidify_faces: Turn the selected faces into a panel with thickness. wireframe_faces: Turn the selected faces into bars along their edges. bevel_vertices: Cut the selected points off, or round them. One of: push_pull, shear, solidify_faces, wireframe_faces, bevel_vertices.
    pub action: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// shear: World axis along which the movement grows. Default y. One of: x, y, z.
    pub across: Option<&'a str>,
    /// shear: How far the selection leans. Degrees from -89 to 89, default 15.0.
    pub angle: Option<f64>,
    /// shear: World axis along which the points move. Default x. One of: x, y, z.
    pub axis: Option<&'a str>,
    /// bevel_vertices: Fill the corner with a rounded patch or with one face. Default smooth. One of: smooth, flat.
    pub corner: Option<&'a str>,
    /// push_pull: Away from the center, or toward it with a negative value. Meters, default 0.1.
    pub distance: Option<f64>,
    /// Edges for push_pull, shear. Without IDs the current selection is used.
    pub edge_i_ds: Option<&'a [usize]>,
    /// Faces for push_pull, shear, solidify_faces, wireframe_faces. Without IDs the current selection is used.
    pub face_i_ds: Option<&'a [usize]>,
    /// The part in words, such as "top", "top rim" or "points of top". See mesh_select_faces.
    pub part: Option<&'a str>,
    /// bevel_vertices: 0 is hollow, 0.25 straight, 0.5 round and 1 square. Default 0.5.
    pub profile: Option<f64>,
    /// bevel_vertices: Faces across the curve. From 1 to 32, default 1.
    pub segments: Option<i64>,
    /// solidify_faces: Inward, or outward with a negative value. Meters, default 0.05. wireframe_faces: Inward, or outward with a negative value. Meters, default 0.05.
    pub thickness: Option<f64>,
    /// Vertices for push_pull, shear, bevel_vertices. Without IDs the current selection is used.
    pub vertex_i_ds: Option<&'a [usize]>,
    /// wireframe_faces: Width of the bars along each edge. Meters, default 0.05. bevel_vertices: Distance along each edge from the point. Meters, default 0.08.
    pub width: Option<f64>,
}
impl Fields for MeshReshapeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.optional("across", &self.across);
        out.optional("angle", &self.angle);
        out.optional("axis", &self.axis);
        out.optional("corner", &self.corner);
        out.optional("distance", &self.distance);
        out.optional("edgeIDs", &self.edge_i_ds);
        out.optional("faceIDs", &self.face_i_ds);
        out.optional("part", &self.part);
        out.optional("profile", &self.profile);
        out.optional("segments", &self.segments);
        out.optional("thickness", &self.thickness);
        out.optional("vertexIDs", &self.vertex_i_ds);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::mesh_open`.
#[derive(Clone, Copy, Default)]
pub struct MeshOpenTool<'a> {
    /// rip: Tear the surface open along the selected edges, or at the selected points. intersect: Cut the selected faces where they cross the rest of the mesh, or join the two. offset_edge_loops: Add an edge loop on both sides of the selected edges. One of: rip, intersect, offset_edge_loops.
    pub action: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// rip: Choose another pair of edges to open at the point. From 0 to 63, default 0.
    pub direction: Option<i64>,
    /// rip: How far one side moves. A negative value moves the other side. Meters, default 0.05.
    pub distance: Option<f64>,
    /// Edges for rip, offset_edge_loops. Without IDs the current selection is used.
    pub edge_i_ds: Option<&'a [usize]>,
    /// Faces for intersect. Without IDs the current selection is used.
    pub face_i_ds: Option<&'a [usize]>,
    /// rip: Close the gap with new faces. Default false.
    pub fill: Option<bool>,
    /// intersect: Only cut edges, join both parts, take the selected part away, or keep what lies in both. All but Cut need closed parts. Default cut. One of: cut, combine, subtract, keep overlap.
    pub keep: Option<&'a str>,
    /// The part in words, such as "top", "top rim" or "points of top". See mesh_select_faces.
    pub part: Option<&'a str>,
    /// intersect: Also open the surface along the cut. Works with Cut. Default false.
    pub separate: Option<bool>,
    /// Vertices for rip. Without IDs the current selection is used.
    pub vertex_i_ds: Option<&'a [usize]>,
    /// offset_edge_loops: Distance from the selected edges to the new loops. Meters, default 0.05.
    pub width: Option<f64>,
    /// intersect: Cut the selected faces with each other instead of with the rest. Works with Cut. Default false.
    pub within: Option<bool>,
}
impl Fields for MeshOpenTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.optional("direction", &self.direction);
        out.optional("distance", &self.distance);
        out.optional("edgeIDs", &self.edge_i_ds);
        out.optional("faceIDs", &self.face_i_ds);
        out.optional("fill", &self.fill);
        out.optional("keep", &self.keep);
        out.optional("part", &self.part);
        out.optional("separate", &self.separate);
        out.optional("vertexIDs", &self.vertex_i_ds);
        out.optional("width", &self.width);
        out.optional("within", &self.within);
    }
}

/// The settings of `Tools::mesh_simplify`.
#[derive(Clone, Copy, Default)]
pub struct MeshSimplifyTool<'a> {
    /// collapse: Shrink each connected group of selected edges or faces to one point. delete_loop: Remove edge loops and join the faces on both sides. dissolve_flat: Remove edges and points where the surface is nearly flat. triangles_to_quads: Pair adjoining triangles into quads. reduce_subdivision: Undo even subdivision to get a coarser mesh. One of: collapse, delete_loop, dissolve_flat, triangles_to_quads, reduce_subdivision.
    pub action: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// dissolve_flat: Largest bend that still counts as flat. Degrees from 0 to 180, default 5.0.
    pub angle: Option<f64>,
    /// triangles_to_quads: Keep edges where the vertex colors do not meet. Default true.
    pub compare_colors: Option<bool>,
    /// triangles_to_quads: Keep edges between materials. Default true.
    pub compare_materials: Option<bool>,
    /// triangles_to_quads: Keep seam edges. Default true.
    pub compare_seams: Option<bool>,
    /// triangles_to_quads: Keep sharp edges. Default true.
    pub compare_sharp: Option<bool>,
    /// triangles_to_quads: Keep edges where the UVs do not meet. Default true.
    pub compare_uvs: Option<bool>,
    /// Edges for collapse, delete_loop, dissolve_flat, reduce_subdivision. Without IDs the current selection is used, or else the whole mesh for dissolve_flat, reduce_subdivision.
    pub edge_i_ds: Option<&'a [usize]>,
    /// triangles_to_quads: Largest bend between two triangles. Degrees from 0 to 180, default 40.0.
    pub face_angle: Option<f64>,
    /// Faces for collapse, dissolve_flat, triangles_to_quads, reduce_subdivision. Without IDs the current selection is used, or else the whole mesh for dissolve_flat, triangles_to_quads, reduce_subdivision.
    pub face_i_ds: Option<&'a [usize]>,
    /// dissolve_flat: Keep edges between materials and UV islands, and seams, sharp and creased edges. Default true.
    pub keep_borders: Option<bool>,
    /// reduce_subdivision: How many subdivision steps to undo. From 1 to 8, default 1.
    pub levels: Option<i64>,
    /// The part in words, such as "top", "top rim" or "points of top". See mesh_select_faces.
    pub part: Option<&'a str>,
    /// triangles_to_quads: How far a quad corner may be from square. Degrees from 0 to 180, default 40.0.
    pub shape_angle: Option<f64>,
    /// Vertices for collapse, dissolve_flat, reduce_subdivision. Without IDs the current selection is used, or else the whole mesh for dissolve_flat, reduce_subdivision.
    pub vertex_i_ds: Option<&'a [usize]>,
    /// delete_loop: Follow each selected edge around its loop. Default true.
    pub whole: Option<bool>,
}
impl Fields for MeshSimplifyTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.optional("angle", &self.angle);
        out.optional("compareColors", &self.compare_colors);
        out.optional("compareMaterials", &self.compare_materials);
        out.optional("compareSeams", &self.compare_seams);
        out.optional("compareSharp", &self.compare_sharp);
        out.optional("compareUVs", &self.compare_uvs);
        out.optional("edgeIDs", &self.edge_i_ds);
        out.optional("faceAngle", &self.face_angle);
        out.optional("faceIDs", &self.face_i_ds);
        out.optional("keepBorders", &self.keep_borders);
        out.optional("levels", &self.levels);
        out.optional("part", &self.part);
        out.optional("shapeAngle", &self.shape_angle);
        out.optional("vertexIDs", &self.vertex_i_ds);
        out.optional("whole", &self.whole);
    }
}

/// The settings of `Tools::edge_set_values`.
#[derive(Clone, Copy, Default)]
pub struct EdgeSetValuesTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// From 0 to 1. Share of the width of a Bevel modifier whose filter is weight.
    pub bevel_weight: Option<f64>,
    /// From 0 to 1. How sharp the edges stay under Subdivide.
    pub crease: Option<f64>,
    /// Edges to change. Without IDs the current edge selection is used.
    pub edge_i_ds: Option<&'a [usize]>,
    /// Length of every edge in meters. Connected edges stay centered.
    pub length: Option<f64>,
    /// The part in words, such as "top rim" or "vertical edges". See mesh_select_faces.
    pub part: Option<&'a str>,
}
impl Fields for EdgeSetValuesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("bevelWeight", &self.bevel_weight);
        out.optional("crease", &self.crease);
        out.optional("edgeIDs", &self.edge_i_ds);
        out.optional("length", &self.length);
        out.optional("part", &self.part);
    }
}

/// The settings of `Tools::object_set_shape`.
#[derive(Clone, Copy, Default)]
pub struct ObjectSetShapeTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Closed Ends (cylinder, cone).
    pub cap_ends: Option<bool>,
    /// Depth in meters (cube, plane).
    pub depth: Option<f64>,
    /// Detail, 1 to 64 (geoSphere).
    pub divisions: Option<i64>,
    /// Triangles from Center (circle).
    pub fan: Option<bool>,
    /// Height in meters (cube, cylinder, cone).
    pub height: Option<f64>,
    /// Turns it into another basic shape, which starts from its usual settings. One of: cube, plane, circle, uvSphere, geoSphere, cylinder, cone, torus.
    pub kind: Option<&'a str>,
    /// Radius in meters (torus).
    pub major_radius: Option<f64>,
    /// Thickness in meters (torus).
    pub minor_radius: Option<f64>,
    /// Sides, 3 to 256 (torus).
    pub minor_segments: Option<i64>,
    /// Radius in meters (circle, uvSphere, geoSphere, cylinder).
    pub radius: Option<f64>,
    /// Bottom Radius in meters (cone).
    pub radius_bottom: Option<f64>,
    /// Top Radius in meters (cone).
    pub radius_top: Option<f64>,
    /// Rings, 2 to 256 (uvSphere).
    pub rings: Option<i64>,
    /// Columns, 1 to 512 (plane).
    pub seg_x: Option<i64>,
    /// Rows, 1 to 512 (plane).
    pub seg_z: Option<i64>,
    /// Segments, 3 to 512 (circle, uvSphere, cylinder, cone, torus).
    pub segments: Option<i64>,
    /// Width in meters (cube, plane).
    pub width: Option<f64>,
}
impl Fields for ObjectSetShapeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("capEnds", &self.cap_ends);
        out.optional("depth", &self.depth);
        out.optional("divisions", &self.divisions);
        out.optional("fan", &self.fan);
        out.optional("height", &self.height);
        out.optional("kind", &self.kind);
        out.optional("majorRadius", &self.major_radius);
        out.optional("minorRadius", &self.minor_radius);
        out.optional("minorSegments", &self.minor_segments);
        out.optional("radius", &self.radius);
        out.optional("radiusBottom", &self.radius_bottom);
        out.optional("radiusTop", &self.radius_top);
        out.optional("rings", &self.rings);
        out.optional("segX", &self.seg_x);
        out.optional("segZ", &self.seg_z);
        out.optional("segments", &self.segments);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::surface_edit`.
#[derive(Clone, Copy, Default)]
pub struct SurfaceEditTool<'a> {
    /// add: a new surface from a shape or positions. read: its points. set_points: move points or set weights. add_row: more points, same shape. remove_row: fewer points. adjust: smoothness, detail or front side. convert: turn it into an ordinary mesh. One of: add, read, set_points, add_row, remove_row, adjust, convert.
    pub action: &'a str,
    /// add with positions: points in each row.
    pub across_count: Option<i64>,
    /// 1 to 8 across, below the number of points. 1 is straight, 3 is usual.
    pub across_smoothness: Option<i64>,
    /// 1 to 8 along, below the number of rows. 1 is straight, 3 is usual.
    pub along_smoothness: Option<i64>,
    /// Mesh faces between two rows of points, 1 to 64, default 8.
    pub detail: Option<i64>,
    /// add_row and remove_row: which way the rows are counted. One of: across, along.
    pub direction: Option<&'a str>,
    /// adjust: turn the front to the other side.
    pub flipped: Option<bool>,
    /// add: material name or UUID.
    pub material: Option<&'a str>,
    /// add: object name.
    pub name: Option<&'a str>,
    /// Surface name or UUID. Needed for every action except add.
    pub object: Option<&'a str>,
    /// set_points: point numbers from 0, counted across first, as read returns them.
    pub points: Option<&'a [usize]>,
    /// add: all points of an open surface, row by row, instead of a shape. set_points: one position for each of points.
    pub positions: Option<&'a [Vector]>,
    /// add_row: the row before the new one, from 0. remove_row: the row to take out.
    pub row: Option<i64>,
    /// add: starting shape, default patch. One of: patch, cylinder, sphere, torus.
    pub shape: Option<&'a str>,
    /// add: object position \[x,y,z\] in meters.
    pub translation: Option<Vector>,
    /// One weight per position or point. Above 1 pulls the surface closer.
    pub weights: Option<&'a [f64]>,
}
impl Fields for SurfaceEditTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("acrossCount", &self.across_count);
        out.optional("acrossSmoothness", &self.across_smoothness);
        out.optional("alongSmoothness", &self.along_smoothness);
        out.optional("detail", &self.detail);
        out.optional("direction", &self.direction);
        out.optional("flipped", &self.flipped);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("object", &self.object);
        out.optional("points", &self.points);
        out.optional("positions", &self.positions);
        out.optional("row", &self.row);
        out.optional("shape", &self.shape);
        out.optional("translation", &self.translation);
        out.optional("weights", &self.weights);
    }
}

/// The settings of `Tools::modifier_shape`.
#[derive(Clone, Copy, Default)]
pub struct ModifierShapeTool<'a> {
    /// What to add. With 'modifier', the kind it already has. One of: body, build, follow, hide, project, relief, span, triangulate, waves.
    pub kind: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Name or UUID of an existing modifier to change instead of adding one.
    pub modifier: Option<&'a str>,
    /// Settings by kind, in meters, degrees and seconds. relief: image, height, level 0-1, direction outward/x/y/z, repeats, uvLayer. waves: shape rows/rings, height, length, speed, shift, angle, fade, up, center. span: from, to, axis, leaving, arriving (+X, -X, +Y...), bend, sag, roll, stretch. build: order rise/scatter/asMade, axis, reversed, wholeParts, seed, seconds (0 uses progress), start, progress 0-1. follow: targetObject, manner surface/cage/object, strength, reach, smoothing. body: radius, detail, smoothing. project: source, width, aspect, roll, uvLayer. hide and triangulate have none. Objects and pictures are given by UUID.
    pub settings: Option<&'a Json>,
}
impl Fields for ModifierShapeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("kind", &self.kind);
        out.field("object", &self.object);
        out.optional("modifier", &self.modifier);
        out.optional("settings", &self.settings);
    }
}

/// The settings of `Tools::modifier_limit`.
#[derive(Clone, Copy, Default)]
pub struct ModifierLimitTool<'a> {
    /// Name or UUID of the modifier.
    pub modifier: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Where it works. Omit to leave that as it is. One of: whole, group, bone, mask, height, near, picture.
    pub area: Option<&'a str>,
    /// height: the object axis that points up (default y). One of: x, y, z.
    pub axis: Option<&'a str>,
    /// bone: name or UUID of a bone that moves this mesh.
    pub bone: Option<&'a str>,
    /// near: the area ends at this distance in meters (default 1).
    pub end: Option<f64>,
    /// height: meters in object space where the area begins.
    pub from_: Option<f64>,
    /// near: the area is full within this distance in meters (default 0.2).
    pub full: Option<f64>,
    /// group: name or UUID of the vertex group.
    pub group: Option<&'a str>,
    /// Places that leave the modifier out. An empty list shows it everywhere.
    pub hidden_in: Option<&'a [&'a str]>,
    /// picture: name or UUID of a picture in the project. Bright parts are inside.
    pub image: Option<&'a str>,
    /// Work everywhere outside the area instead (default false).
    pub inverted: Option<bool>,
    /// near: name or UUID of the object to measure the distance from.
    pub near: Option<&'a str>,
    /// height: meters where the area is full.
    pub to: Option<f64>,
    /// picture: UV map ID. Omit for the main map.
    pub uv_layer: Option<i64>,
}
impl Fields for ModifierLimitTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("modifier", &self.modifier);
        out.field("object", &self.object);
        out.optional("area", &self.area);
        out.optional("axis", &self.axis);
        out.optional("bone", &self.bone);
        out.optional("end", &self.end);
        out.optional("from", &self.from_);
        out.optional("full", &self.full);
        out.optional("group", &self.group);
        out.optional("hiddenIn", &self.hidden_in);
        out.optional("image", &self.image);
        out.optional("inverted", &self.inverted);
        out.optional("near", &self.near);
        out.optional("to", &self.to);
        out.optional("uvLayer", &self.uv_layer);
    }
}

/// The settings of `Tools::modifier_copy`.
#[derive(Clone, Copy, Default)]
pub struct ModifierCopyTool<'a> {
    /// Object that has the modifiers.
    pub from_: &'a str,
    /// Objects that receive them, by name or UUID.
    pub to: &'a [&'a str],
    /// Names or UUIDs of the modifiers to copy. Omit for all of them.
    pub modifiers: Option<&'a [&'a str]>,
    /// Remove the modifiers that the other objects have (default false).
    pub replace: Option<bool>,
}
impl Fields for ModifierCopyTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("from", &self.from_);
        out.field("to", &self.to);
        out.optional("modifiers", &self.modifiers);
        out.optional("replace", &self.replace);
    }
}

/// The settings of `Tools::group_edit`.
#[derive(Clone, Copy, Default)]
pub struct GroupEditTool<'a> {
    /// assign gives vertexIDs a weight and makes the group if needed. fill measures the area by height, near or picture. soften gives it a soft edge. One of: list, assign, fill, soften, rename, remove.
    pub action: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// fill: what to measure. One of: height, near, picture.
    pub area: Option<&'a str>,
    /// height: the object axis that points up (default y). One of: x, y, z.
    pub axis: Option<&'a str>,
    /// near: the area ends at this distance in meters (default 1).
    pub end: Option<f64>,
    /// height: meters in object space where the area begins.
    pub from_: Option<f64>,
    /// near: the area is full within this distance in meters (default 0.2).
    pub full: Option<f64>,
    /// Name or UUID of the group.
    pub group: Option<&'a str>,
    /// picture: name or UUID of a picture in the project. Bright parts are inside.
    pub image: Option<&'a str>,
    /// rename: the new name.
    pub name: Option<&'a str>,
    /// near: name or UUID of the object to measure the distance from.
    pub near: Option<&'a str>,
    /// height: meters where the area is full.
    pub to: Option<f64>,
    /// picture: UV map ID. Omit for the main map.
    pub uv_layer: Option<i64>,
    /// assign: the vertices. Without IDs the current selection is used.
    pub vertex_i_ds: Option<&'a [usize]>,
    /// assign: from 0 to 1 (default 1). 0 takes vertices out.
    pub weight: Option<f64>,
    /// soften: how far the edge fades out, in the object's space. Leave out for a fitting width. Repeat to widen it.
    pub width: Option<f64>,
}
impl Fields for GroupEditTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("object", &self.object);
        out.optional("area", &self.area);
        out.optional("axis", &self.axis);
        out.optional("end", &self.end);
        out.optional("from", &self.from_);
        out.optional("full", &self.full);
        out.optional("group", &self.group);
        out.optional("image", &self.image);
        out.optional("name", &self.name);
        out.optional("near", &self.near);
        out.optional("to", &self.to);
        out.optional("uvLayer", &self.uv_layer);
        out.optional("vertexIDs", &self.vertex_i_ds);
        out.optional("weight", &self.weight);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::composite_graph`.
#[derive(Clone, Copy, Default)]
pub struct CompositeGraphTool<'a> {
    /// What to do One of: operations, inspect, look, build, add, insert, set, pick, connect, disconnect, remove, duplicate, mute, output, source, tidy, activate, render, clear.
    pub action: &'a str,
    /// Depth-of-field f-stop (0 = sharp). Defaults to the camera's own, then the project's.
    pub aperture_f_stop: Option<f64>,
    /// Path tracer maximum bounces for render (1-16, default 6).
    pub bounces: Option<i64>,
    /// For source: camera object name or UUID.
    pub camera: Option<&'a str>,
    /// For output, with or without node: scene gives the finished picture the exposure and tone mapping of the scene, file leaves the colors of images as they are. Default is file when nothing in the graph is a render. One of: scene, file.
    pub colors: Option<&'a str>,
    /// Remove path tracer noise for render (default true).
    pub denoise: Option<bool>,
    /// For looks with distance: meters from the camera to the subject. Default is measured to objects, or to the middle of the picture.
    pub distance: Option<f64>,
    /// For render: coarser surfaces, as the canvas shows while something is dragged. Default false.
    pub draft: Option<bool>,
    /// For render: raster is Quick, pathtracer is Realistic. Default pathtracer. One of: raster, pathtracer.
    pub engine: Option<&'a str>,
    /// Focus distance in meters. Defaults to the camera's own, then the project's.
    pub focus_distance: Option<f64>,
    /// For render, pick and look. Default 0.
    pub frame: Option<i64>,
    /// Node whose result goes in, for connect. For insert: connect only this node to the new one.
    pub from_: Option<&'a str>,
    /// For render. Default follows the width.
    pub height: Option<i64>,
    /// Put the picture in the reply. For look the default is true, for render only without path.
    pub include_image: Option<bool>,
    /// Input name, for connect and disconnect. connect takes the first one that fits by default, disconnect without it frees all inputs.
    pub input: Option<&'a str>,
    pub inputs: Option<&'a Json>,
    /// For source: view layer name or UUID.
    pub layer: Option<&'a str>,
    /// Ready look One of: studio, softGlow, cinema, crisp, noir, dreamy, depthHaze, shallowFocus, objectInColor.
    pub look: Option<&'a str>,
    /// Materials of a materialMask.
    pub materials: Option<&'a [&'a str]>,
    /// Name of a new node, a new name for set, or the name of a source.
    pub name: Option<&'a str>,
    /// Several nodes for remove, duplicate and mute, instead of node.
    pub names: Option<&'a [&'a str]>,
    /// Node name or UUID.
    pub node: Option<&'a str>,
    /// For build: all nodes. Inputs may stay open: effects pass their picture on and a missing mask means everywhere.
    pub nodes: Option<&'a Json>,
    /// Objects of an objectMask, or what the look objectInColor keeps.
    pub objects: Option<&'a [&'a str]>,
    /// For activate and mute, default true. For look: whether renders use it. Default is yes, unless activate switched the graph off.
    pub on: Option<bool>,
    /// Operation type from the operations action, such as glare or colorBalance.
    pub operation: Option<&'a str>,
    /// PNG file to write, for render. Without it the picture comes back in the reply.
    pub path: Option<&'a str>,
    /// For source: project image name or UUID, instead of a render. With node, that node reads the source; without it, the source called name changes for every node that reads it.
    pub picture: Option<&'a str>,
    /// Path tracer quality. spp, bounces and denoise still win. One of: draft, good, final.
    pub quality: Option<&'a str>,
    /// Only a part of the picture: left, top, width, height, each 0 to 1. Exported passes stay whole.
    pub region: Option<&'a [f64]>,
    /// For render. Path tracing samples, 1 to 1024, default 32. For raster 1 or 4, default 4.
    pub samples: Option<i64>,
    /// For source: scene name or UUID.
    pub scene: Option<&'a str>,
    /// Path tracer: the scene's glow. Default from the project, or true.
    pub scene_glow: Option<bool>,
    pub settings: Option<&'a Json>,
    /// Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project.
    pub shutter: Option<f64>,
    /// For the pathtracer, the same as samples, which wins.
    pub spp: Option<i64>,
    /// Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting.
    pub tame_dots: Option<f64>,
    /// For render: see-through background. Default false.
    pub transparent: Option<bool>,
    /// For render. Default is the render width of the project.
    pub width: Option<i64>,
    /// Place of the card. For pick: place in the picture, 0 at the left to 1.
    pub x: Option<f64>,
    /// Place of the card. For pick: place in the picture, 0 at the top to 1.
    pub y: Option<f64>,
}
impl Fields for CompositeGraphTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("apertureFStop", &self.aperture_f_stop);
        out.optional("bounces", &self.bounces);
        out.optional("camera", &self.camera);
        out.optional("colors", &self.colors);
        out.optional("denoise", &self.denoise);
        out.optional("distance", &self.distance);
        out.optional("draft", &self.draft);
        out.optional("engine", &self.engine);
        out.optional("focusDistance", &self.focus_distance);
        out.optional("frame", &self.frame);
        out.optional("from", &self.from_);
        out.optional("height", &self.height);
        out.optional("includeImage", &self.include_image);
        out.optional("input", &self.input);
        out.optional("inputs", &self.inputs);
        out.optional("layer", &self.layer);
        out.optional("look", &self.look);
        out.optional("materials", &self.materials);
        out.optional("name", &self.name);
        out.optional("names", &self.names);
        out.optional("node", &self.node);
        out.optional("nodes", &self.nodes);
        out.optional("objects", &self.objects);
        out.optional("on", &self.on);
        out.optional("operation", &self.operation);
        out.optional("path", &self.path);
        out.optional("picture", &self.picture);
        out.optional("quality", &self.quality);
        out.optional("region", &self.region);
        out.optional("samples", &self.samples);
        out.optional("scene", &self.scene);
        out.optional("sceneGlow", &self.scene_glow);
        out.optional("settings", &self.settings);
        out.optional("shutter", &self.shutter);
        out.optional("spp", &self.spp);
        out.optional("tameDots", &self.tame_dots);
        out.optional("transparent", &self.transparent);
        out.optional("width", &self.width);
        out.optional("x", &self.x);
        out.optional("y", &self.y);
    }
}

/// The settings of `Tools::deliver_shots`.
#[derive(Clone, Copy, Default)]
pub struct DeliverShotsTool<'a> {
    /// What to do One of: create, run.
    pub action: &'a str,
    /// Depth-of-field f-stop (0 = sharp). Defaults to the camera's own, then the project's.
    pub aperture_f_stop: Option<f64>,
    /// Path tracer maximum bounces (1-16, default 6).
    pub bounces: Option<i64>,
    /// false leaves the compositing graph out. true also applies it to EXR files.
    pub compositing: Option<bool>,
    /// Remove path tracer noise (default true).
    pub denoise: Option<bool>,
    /// Render engine (default raster). One of: raster, pathtracer.
    pub engine: Option<&'a str>,
    /// File names with {shot} and {frame}. Default {shot}-{frame}.
    pub filename: Option<&'a str>,
    /// Focus distance in meters. Defaults to the camera's own, then the project's.
    pub focus_distance: Option<f64>,
    /// Frames per second, or its numerator. Default 24.
    pub fps: Option<i64>,
    /// Such as 1001. Default 1.
    pub fps_denominator: Option<i64>,
    /// Default is the render height of the project.
    pub height: Option<i64>,
    /// For create: the folder in which the new folder is made.
    pub output_directory: Option<&'a str>,
    /// For run: path to the job.json file.
    pub path: Option<&'a str>,
    /// Path tracer quality. spp, bounces and denoise still win. One of: draft, good, final.
    pub quality: Option<&'a str>,
    /// For run: continue earlier work. Default false.
    pub resume: Option<bool>,
    /// Raster samples: 1 or 4.
    pub samples: Option<i64>,
    /// Path tracer: the scene's glow, as in the live view. Default from the project, or true.
    pub scene_glow: Option<bool>,
    /// For create.
    pub shots: Option<&'a Json>,
    /// Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project.
    pub shutter: Option<f64>,
    /// Path tracer samples per pixel (1-4096). Defaults to the project's Realistic settings, or 32.
    pub spp: Option<i64>,
    /// Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting.
    pub tame_dots: Option<f64>,
    /// Transparent background. Default is the setting of the project.
    pub transparent: Option<bool>,
    /// Name of the output folder. Default Review-01.
    pub version: Option<&'a str>,
    /// Default is the render width of the project.
    pub width: Option<i64>,
}
impl Fields for DeliverShotsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("apertureFStop", &self.aperture_f_stop);
        out.optional("bounces", &self.bounces);
        out.optional("compositing", &self.compositing);
        out.optional("denoise", &self.denoise);
        out.optional("engine", &self.engine);
        out.optional("filename", &self.filename);
        out.optional("focusDistance", &self.focus_distance);
        out.optional("fps", &self.fps);
        out.optional("fpsDenominator", &self.fps_denominator);
        out.optional("height", &self.height);
        out.optional("outputDirectory", &self.output_directory);
        out.optional("path", &self.path);
        out.optional("quality", &self.quality);
        out.optional("resume", &self.resume);
        out.optional("samples", &self.samples);
        out.optional("sceneGlow", &self.scene_glow);
        out.optional("shots", &self.shots);
        out.optional("shutter", &self.shutter);
        out.optional("spp", &self.spp);
        out.optional("tameDots", &self.tame_dots);
        out.optional("transparent", &self.transparent);
        out.optional("version", &self.version);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::render_workers`.
#[derive(Clone, Copy, Default)]
pub struct RenderWorkersTool<'a> {
    /// List paired workers. One of: list.
    pub action: &'a str,
}
impl Fields for RenderWorkersTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
    }
}

/// The settings of `Tools::render_dispatch`.
#[derive(Clone, Copy, Default)]
pub struct RenderDispatchTool<'a> {
    /// Check the job or submit a reviewed job. One of: check, submit.
    pub action: &'a str,
    /// Match the selected devices. Mixed assigns separate shots to paired Metal and CUDA/OptiX workers in order. One of: metal, cudaOptix, mixed.
    pub backend: &'a str,
    /// Single requires one worker. Pool assigns whole shots in worker order. One of: single, pool.
    pub mode: &'a str,
    /// Path to the authorized job.json from deliver_shots.
    pub path: &'a str,
    /// Workers selected from render_workers.
    pub worker_ids: &'a [&'a str],
    /// Local tracing is unavailable. Omit or use false.
    pub include_local: Option<bool>,
    /// Required for submit. Use the review ID returned by check.
    pub review_id: Option<&'a str>,
    /// Optional submission ID. Reuse it when retrying the same submission.
    pub submission_id: Option<&'a str>,
}
impl Fields for RenderDispatchTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("backend", &self.backend);
        out.field("mode", &self.mode);
        out.field("path", &self.path);
        out.field("workerIDs", &self.worker_ids);
        out.optional("includeLocal", &self.include_local);
        out.optional("reviewID", &self.review_id);
        out.optional("submissionID", &self.submission_id);
    }
}

/// The settings of `Tools::render_jobs`.
#[derive(Clone, Copy, Default)]
pub struct RenderJobsTool<'a> {
    /// Operation on the render queue. One of: list, status, pause, resume, cancel.
    pub action: &'a str,
    /// Required for all actions except list.
    pub job_id: Option<&'a str>,
    /// Path to the authorized job.json. Required for scripts except when listing jobs.
    pub path: Option<&'a str>,
}
impl Fields for RenderJobsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.optional("jobID", &self.job_id);
        out.optional("path", &self.path);
    }
}

/// The settings of `Tools::mesh_budget`.
#[derive(Clone, Copy, Default)]
pub struct MeshBudgetTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Triangles to end with. The result has this many or up to a few fewer.
    pub triangles: i64,
    /// Answer with the counts and change nothing (default false).
    pub only_tell: Option<bool>,
    /// Parts that keep more detail, such as head and hands. A bone brings the bones below it. mask uses the sculpt mask.
    pub protect: Option<&'a [&'a str]>,
    /// From 0 to 1 (default 0.8). 1 leaves the protected parts exactly as they are.
    pub protection: Option<f64>,
    /// Keep left and right alike when they are (default true).
    pub symmetric: Option<bool>,
}
impl Fields for MeshBudgetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("triangles", &self.triangles);
        out.optional("onlyTell", &self.only_tell);
        out.optional("protect", &self.protect);
        out.optional("protection", &self.protection);
        out.optional("symmetric", &self.symmetric);
    }
}

/// The settings of `Tools::character_hands`.
#[derive(Clone, Copy, Default)]
pub struct CharacterHandsTool<'a> {
    /// Name or UUID of the character or its armature.
    pub character: &'a str,
    /// How far to go toward it, 0 to 1. Default 0.5.
    pub amount: Option<f64>,
    /// Animation name or UUID. Without it the pose holds everywhere: in the still pose and in every clip that moves these fingers.
    pub clip: Option<&'a str>,
    /// On top of the pose: -1 opens the fingers, 1 closes them to a fist. Default 0.
    pub curl: Option<f64>,
    /// With clip: set a key only at this frame, to open or close the hand over time. Without it the pose holds for the whole clip.
    pub frame: Option<i64>,
    /// With grip: how to hold it. pinch takes it between the tips of thumb and index finger, for cards, letters, flowers, needles, keys or a cup by its handle. between takes it between index and middle finger. around closes the whole hand. The free fingers stay loose, and curl and spread move only them. Default auto: pinch for what is thinner than about a centimeter, otherwise around. One of: auto, around, pinch, between.
    pub grasp: Option<&'a str>,
    /// Name or UUID of the object to close around, such as a hammer. In a clip each finger stays on it while it moves.
    pub grip: Option<&'a str>,
    /// The pose to begin with. hip lays the palm on the side of the waist, on the body or the clothes there, with the elbow out and the fingers forward, hold a hand around a handle, pinch the tips of thumb and index finger together, rest the flat hand as built. Default relaxed, or hold with grip. One of: rest, relaxed, open, fist, point, hip, hold, pinch.
    pub pose: Option<&'a str>,
    /// Which hand. Default both. With grip, a hand that is not near the object only takes the pose. One of: left, right, both.
    pub side: Option<&'a str>,
    /// -1 presses the fingers together, 1 fans them out. Default 0.
    pub spread: Option<f64>,
    /// -1 moves the thumb out to the side, 1 in over the palm. Default 0.
    pub thumb: Option<f64>,
    /// A second pose to blend with. One of: rest, relaxed, open, fist, point, hip, hold, pinch.
    pub toward: Option<&'a str>,
    /// With grip: bring palm and object together first. What the hand carries settles into its palm and keeps its direction: the hand turns to it. To anything else within reach the hand moves and turns with its arm, such as the second hand on a hammer. With pose hip: move the arm so that the hand rests there, in the clip, or in the still pose without one. Default true. false moves only the fingers.
    pub wrist: Option<bool>,
}
impl Fields for CharacterHandsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("character", &self.character);
        out.optional("amount", &self.amount);
        out.optional("clip", &self.clip);
        out.optional("curl", &self.curl);
        out.optional("frame", &self.frame);
        out.optional("grasp", &self.grasp);
        out.optional("grip", &self.grip);
        out.optional("pose", &self.pose);
        out.optional("side", &self.side);
        out.optional("spread", &self.spread);
        out.optional("thumb", &self.thumb);
        out.optional("toward", &self.toward);
        out.optional("wrist", &self.wrist);
    }
}

/// The settings of `Tools::character_ruffle`.
#[derive(Clone, Copy, Default)]
pub struct CharacterRuffleTool<'a> {
    /// add makes a new one. change needs ruffle, and without settings it fits it again. remove needs ruffle. list shows all with their settings. One of: add, change, remove, list.
    pub action: &'a str,
    /// Name or UUID of the character, its armature or something it wears.
    pub character: &'a str,
    /// Short bloomers under a skirt. They keep hips and upper thighs covered in every pose. On unless turned off.
    pub bloomers: Option<bool>,
    /// How far down the thighs the bloomers under a skirt reach, where 1 is usual. Longer ones cover more when a skirt flies up. 0.8 to 1.9.
    pub bloomers_length: Option<f64>,
    /// How wide a border in the second color runs along the hem, and along the open edges of a coat or an overskirt. 0 leaves it out. 0.0 to 1.0.
    pub border: Option<f64>,
    /// The cloth, such as #f0e6d2.
    pub color: Option<&'a str>,
    /// Turns a puffed sleeve into one smooth puff with a few slanted folds that start at the shoulder and the elbow. 0 lets all folds run along the arm. 0.0 to 1.0.
    pub creases: Option<f64>,
    /// How deep each fold is. Deeper folds are also wider and fewer. 0.0 to 1.0.
    pub depth: Option<f64>,
    /// plain, a folded hem, or lace with holes. One of: plain, folded, lace.
    pub edge: Option<&'a str>,
    /// 0 lets folds differ in width, depth and height. 1 makes them all alike. 0.0 to 1.0.
    pub evenness: Option<f64>,
    /// Which way the short or open side faces, in degrees. 0 is in front, positive goes to the left of the wearer. -180.0 to 180.0.
    pub facing: Option<f64>,
    /// 0 hangs straight down, 1 stands far out. 0.0 to 1.0.
    pub flare: Option<f64>,
    /// How many times longer the cloth is than the edge it is gathered to. More gives more folds. 1.1 to 4.0.
    pub fullness: Option<f64>,
    /// Fine folds that run down from the seam of a skirt or overskirt, and into a puffed sleeve from both its seams. 0 leaves the cloth smooth there. 0.0 to 1.0.
    pub gathers: Option<f64>,
    /// How deep the lace hangs below the hem, where 1 is usual. Its pattern gets finer or coarser with it. For no lace, choose another edge. 0.2 to 1.5.
    pub lace_depth: Option<f64>,
    /// Tiers above each other, 1 to 8.
    pub layers: Option<i64>,
    /// How long it is, where 1 is usual for the place. 0.3 to 2.0.
    pub length: Option<f64>,
    /// Lets the hems fly up, as in a turn. 0.0 to 1.0.
    pub lift: Option<f64>,
    /// How much of the way around stays open in front, for an overskirt. Near the end only a ribbon is left, opposite to the open side. 0.0 to 0.92.
    pub opening: Option<f64>,
    /// Of two ruffles at one place, the one with the higher number lies over the other. With equal numbers the newer one does. 0.0 to 9.0.
    pub over: Option<f64>,
    /// For add: a skirt at the waist, a collar at the neck, puffed sleeves on both upper arms, or cuffs at both wrists. One of: waist, neck, sleeves, wrists.
    pub place: Option<&'a str>,
    /// How far the cloth runs out into points at its open ends and behind. 0.0 to 1.0.
    pub points: Option<f64>,
    /// A picture on the cloth: card suits with gold trim, only the trim, dots, stripes or checks. One of: none, cardSuits, trim, dots, stripes, checks.
    pub print: Option<&'a str>,
    /// How much shorter it is in front than behind. 0.0 to 0.8.
    pub rise: Option<f64>,
    /// Name or UUID of the ruffle to change or remove.
    pub ruffle: Option<&'a str>,
    /// Another number gives other folds, 0 to 1000000.
    pub seed: Option<i64>,
    /// Where a narrow opening begins on its way down, as a share of the length. Layers above it are closed. An opening from 0.3 on is open from the top. 0.0 to 0.9.
    pub slit: Option<f64>,
    /// How much of the way around the short part reaches. Small values make a slit. 0.15 to 1.0.
    pub spread: Option<f64>,
    /// How far up it starts, in lengths of a cuff for cuffs. 0 is the usual place. Below 0 a collar sits lower, on the collar of the blouse. -0.5 to 3.0.
    pub start: Option<f64>,
    /// For skirts that swing: from loose and slow to springy and quick. 0.0 to 1.0.
    pub stiffness: Option<f64>,
    /// A line of stitches above the edge.
    pub stitches: Option<bool>,
    /// Begin with a finished look, at its own place. Other settings here change it. heavyCloth is an overskirt with broad, uneven folds, coatTails has a split behind. One of: layeredSkirt, cardSkirt, overskirt, heavyCloth, coatTails, collar, sleeves, cuffs.
    pub style: Option<&'a str>,
    /// For skirts: how far they swing behind the hips in moves and settle afterwards. The front stays down. What lies over a skirt goes with it. At 0 they only follow the legs. 0.0 to 1.0.
    pub swing: Option<f64>,
    /// How far the hems lag behind in a turn. Positive goes to the left of the wearer. -1.0 to 1.0.
    pub swirl: Option<f64>,
    /// 0 prints hearts, clubs and diamonds at one height. Higher values alternate them between two rows and set them closer together. 0.0 to 1.0.
    pub symbol_rows: Option<f64>,
    /// How large printed hearts, clubs and diamonds are. 1 is the usual size. 0.5 to 1.4.
    pub symbol_size: Option<f64>,
    /// Printed symbols with places of their own instead of the even ones, up to 60. Each is a text: heart, club, diamond or spade, then tier (1 is the uppermost), angle (0 in front, positive to the wearer's left, -180 to 180), height (0 to 1), size (0.3 to 2) and, if you like, width (0.4 to 1.5, 1 is usual), such as heart 1 -20 0.5 0.8. They always stay whole. An empty list brings back the even ones.
    pub symbols: Option<&'a [&'a str]>,
    /// Splits a single layer behind into two tails, like those of a coat: how far up the split goes. Points then gives each tail one tip. 0.0 to 0.9.
    pub tails: Option<f64>,
    /// How much of the length the smooth top layer covers, when there are several layers. 0.15 to 0.8.
    pub top: Option<f64>,
    /// The most triangles it may have. 0 takes the limit away. If it is too small, the reply names the smallest that works.
    pub triangles: Option<i64>,
    /// Lace and stitches, such as #fff8e8.
    pub trim: Option<&'a str>,
    /// Large, uneven waves in the hems of a skirt or overskirt, with edges that curl up and show the inside. 0.0 to 1.0.
    pub waves: Option<f64>,
}
impl Fields for CharacterRuffleTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("action", &self.action);
        out.field("character", &self.character);
        out.optional("bloomers", &self.bloomers);
        out.optional("bloomersLength", &self.bloomers_length);
        out.optional("border", &self.border);
        out.optional("color", &self.color);
        out.optional("creases", &self.creases);
        out.optional("depth", &self.depth);
        out.optional("edge", &self.edge);
        out.optional("evenness", &self.evenness);
        out.optional("facing", &self.facing);
        out.optional("flare", &self.flare);
        out.optional("fullness", &self.fullness);
        out.optional("gathers", &self.gathers);
        out.optional("laceDepth", &self.lace_depth);
        out.optional("layers", &self.layers);
        out.optional("length", &self.length);
        out.optional("lift", &self.lift);
        out.optional("opening", &self.opening);
        out.optional("over", &self.over);
        out.optional("place", &self.place);
        out.optional("points", &self.points);
        out.optional("print", &self.print);
        out.optional("rise", &self.rise);
        out.optional("ruffle", &self.ruffle);
        out.optional("seed", &self.seed);
        out.optional("slit", &self.slit);
        out.optional("spread", &self.spread);
        out.optional("start", &self.start);
        out.optional("stiffness", &self.stiffness);
        out.optional("stitches", &self.stitches);
        out.optional("style", &self.style);
        out.optional("swing", &self.swing);
        out.optional("swirl", &self.swirl);
        out.optional("symbolRows", &self.symbol_rows);
        out.optional("symbolSize", &self.symbol_size);
        out.optional("symbols", &self.symbols);
        out.optional("tails", &self.tails);
        out.optional("top", &self.top);
        out.optional("triangles", &self.triangles);
        out.optional("trim", &self.trim);
        out.optional("waves", &self.waves);
    }
}

/// The settings of `Tools::character_strap`.
#[derive(Clone, Copy, Default)]
pub struct CharacterStrapTool<'a> {
    /// Name or UUID of the character, its armature or something it wears. Dress it first.
    pub character: &'a str,
    /// For a lacing: ends in a bow.
    pub bow: Option<bool>,
    /// For points: true goes back to the first point.
    pub closed: Option<bool>,
    /// 0.5 is light for games, 1 is usual, 2 is for close-ups.
    pub detail: Option<f64>,
    /// For a corset: how far its lower edge comes to a point in front, in meters.
    pub dip: Option<f64>,
    /// 0 square to 1 round.
    pub edge: Option<f64>,
    /// For a lacing: 2 to 40 pairs.
    pub eyelets: Option<i64>,
    /// Everything on the strap. This list takes the place of the old one.
    pub fittings: Option<&'a Json>,
    /// Default strap. lacing is a cord between two rows of eyelets, corset a bodice with boning, sole a thick sole with a heel for a boot. One of: strap, lacing, corset, sole.
    pub form: Option<&'a str>,
    /// How far up the part: 0 at its lower end to 1 at its upper end.
    pub height: Option<f64>,
    /// 0 to 24.
    pub holes: Option<i64>,
    /// Degrees that it leans to the front, -60 to 60.
    pub lean: Option<f64>,
    /// Such as #6b4a2f.
    pub leather: Option<&'a str>,
    /// The color of buckles and hooks.
    pub metal: Option<&'a str>,
    /// Name of a new strap.
    pub name: Option<&'a str>,
    /// How far the end goes on beyond the buckle, in meters.
    pub overlap: Option<f64>,
    /// For a corset: 4 to 32.
    pub panels: Option<i64>,
    /// The part of the body it goes around, or up along with span. One of: neck, chest, waist, hips, corset, left_upper_arm, right_upper_arm, left_forearm, right_forearm, left_shoulder, right_shoulder, left_foot, right_foot, left_thigh, right_thigh, left_shin, right_shin.
    pub part: Option<&'a str>,
    /// Instead of a part: places on the surface that it runs along, in the space of the character.
    pub points: Option<&'a Json>,
    /// True takes off the named strap, or all of them when none is named.
    pub remove: Option<bool>,
    /// A ready set. corset is the bodice with three buckled straps. belt is a tool belt with a pouch, vial, key, watch and a long strap with a ring. bracers are wide cuffs with two straps each. boots has soles, lacing and four straps. One of: corset, shoulders, belt, thigh, cuffs, bracers, boots.
    pub set: Option<&'a str>,
    /// 0 goes around the part. More goes up along it, over this share of the part. A lacing needs it. Over a shoulder: how far down both ends reach.
    pub span: Option<f64>,
    /// A line of stitches along both edges.
    pub stitched: Option<bool>,
    /// Name or UUID of a strap it wears, to change or remove that one. Without it, a new strap is added.
    pub strap: Option<&'a str>,
    /// Degrees that it goes around: 360 closes, less leaves both ends open. turn is then its middle.
    pub sweep: Option<f64>,
    /// Meters. For a lacing, of the cord.
    pub thickness: Option<f64>,
    /// The color of stitches and cords.
    pub thread: Option<&'a str>,
    /// Degrees that it leans to the side, -60 to 60.
    pub tilt: Option<f64>,
    /// Where it closes: degrees from the front of the body toward its left. 0 is the front.
    pub turn: Option<f64>,
    /// Meters. For a lacing, from one row of eyelets to the other. For a corset or a sole, its height.
    pub width: Option<f64>,
}
impl Fields for CharacterStrapTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("character", &self.character);
        out.optional("bow", &self.bow);
        out.optional("closed", &self.closed);
        out.optional("detail", &self.detail);
        out.optional("dip", &self.dip);
        out.optional("edge", &self.edge);
        out.optional("eyelets", &self.eyelets);
        out.optional("fittings", &self.fittings);
        out.optional("form", &self.form);
        out.optional("height", &self.height);
        out.optional("holes", &self.holes);
        out.optional("lean", &self.lean);
        out.optional("leather", &self.leather);
        out.optional("metal", &self.metal);
        out.optional("name", &self.name);
        out.optional("overlap", &self.overlap);
        out.optional("panels", &self.panels);
        out.optional("part", &self.part);
        out.optional("points", &self.points);
        out.optional("remove", &self.remove);
        out.optional("set", &self.set);
        out.optional("span", &self.span);
        out.optional("stitched", &self.stitched);
        out.optional("strap", &self.strap);
        out.optional("sweep", &self.sweep);
        out.optional("thickness", &self.thickness);
        out.optional("thread", &self.thread);
        out.optional("tilt", &self.tilt);
        out.optional("turn", &self.turn);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::mesh_points`.
#[derive(Clone, Copy, Default)]
pub struct MeshPointsTool<'a> {
    /// Mesh name or UUID. Its children are not included.
    pub object: &'a str,
    /// Go on behind this vertex ID, for long lists.
    pub after: Option<i64>,
    /// Points as they show at this frame, with pose, shape keys and modifiers. Leave out for the mesh as you edit it.
    pub frame: Option<i64>,
    /// 1 to 5000 points, default 500.
    pub limit: Option<i64>,
    /// world (default), or object for its own coordinates. One of: world, object.
    pub space: Option<&'a str>,
    /// Only these. Default all.
    pub vertex_i_ds: Option<&'a [usize]>,
}
impl Fields for MeshPointsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("after", &self.after);
        out.optional("frame", &self.frame);
        out.optional("limit", &self.limit);
        out.optional("space", &self.space);
        out.optional("vertexIDs", &self.vertex_i_ds);
    }
}

/// The settings of `Tools::collection_export_all`.
#[derive(Clone, Copy)]
pub struct CollectionExportAllTool<'a> {
    pub recipe: &'a Json,
    /// Explicit approvals for this publish only.
    pub allow_loss: Option<&'a [&'a str]>,
    /// New directory under an existing parent. Never overwrites.
    pub output_directory: Option<&'a str>,
}
impl Fields for CollectionExportAllTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("recipe", &self.recipe);
        out.optional("allowLoss", &self.allow_loss);
        out.optional("outputDirectory", &self.output_directory);
    }
}

/// The settings of `Tools::scene_examples`.
#[derive(Clone, Copy, Default)]
pub struct SceneExamplesTool<'a> {
    /// Limit results to one collection. One of: featured, learn, studies.
    pub collection: Option<&'a str>,
    /// Words in a title or description.
    pub query: Option<&'a str>,
}
impl Fields for SceneExamplesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("collection", &self.collection);
        out.optional("query", &self.query);
    }
}

/// The settings of `Tools::scene_inspect`.
#[derive(Clone, Copy, Default)]
pub struct SceneInspectTool<'a> {
    /// Most objects to return (1-200, default 40).
    pub limit: Option<i64>,
    /// Only objects with this text in their name, or this id or kind (mesh, light, camera, empty).
    pub r#match: Option<&'a str>,
    /// Objects to skip, to read on (default 0).
    pub offset: Option<i64>,
}
impl Fields for SceneInspectTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("limit", &self.limit);
        out.optional("match", &self.r#match);
        out.optional("offset", &self.offset);
    }
}

/// The settings of `Tools::scene_diff`.
#[derive(Clone, Copy, Default)]
pub struct SceneDiffTool<'a> {
    /// Previously captured semanticHash to compare against.
    pub baseline_hash: Option<&'a str>,
    /// Optional list of object names or UUIDs to diff against.
    pub baseline_objects: Option<&'a [&'a str]>,
}
impl Fields for SceneDiffTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("baselineHash", &self.baseline_hash);
        out.optional("baselineObjects", &self.baseline_objects);
    }
}

/// The settings of `Tools::object_add_primitive`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddPrimitiveTool<'a> {
    /// Shape. One of: cube, plane, uvSphere, geoSphere, circle, cylinder, cone, torus.
    pub kind: &'a str,
    /// Cap cylinder/cone ends (default true).
    pub cap_ends: Option<bool>,
    /// Plane, in meters.
    pub depth: Option<f64>,
    /// Geo sphere: pieces along each side of its 20 triangles, 1 to 256 (default 4).
    pub divisions: Option<i64>,
    /// Circle: triangles around the center instead of one face (default false).
    pub fan: Option<bool>,
    /// Cylinder or cone, in meters.
    pub height: Option<f64>,
    /// Torus ring, in meters.
    pub major_radius: Option<f64>,
    /// Material name or UUID.
    pub material: Option<&'a str>,
    /// Torus tube, in meters.
    pub minor_radius: Option<f64>,
    /// Around the torus tube.
    pub minor_segments: Option<i64>,
    /// Object name.
    pub name: Option<&'a str>,
    /// Meters: sphere, cylinder, cone bottom, torus major.
    pub radius: Option<f64>,
    /// Cone, in meters.
    pub radius_bottom: Option<f64>,
    /// Cone, in meters.
    pub radius_top: Option<f64>,
    /// Sphere ring count.
    pub rings: Option<i64>,
    /// Euler XYZ \[rx,ry,rz\].
    pub rotation_degrees: Option<Vector>,
    /// \[sx,sy,sz\] or one number.
    pub scale: Option<&'a Json>,
    /// Plane, along X.
    pub seg_x: Option<i64>,
    /// Plane, along Z.
    pub seg_z: Option<i64>,
    /// Segments around.
    pub segments: Option<i64>,
    /// Cube size \[x,y,z\] or one number, or plane size.
    pub size: Option<&'a Json>,
    /// \[x,y,z\] in meters.
    pub translation: Option<Vector>,
    /// Plane, in meters.
    pub width: Option<f64>,
}
impl Fields for ObjectAddPrimitiveTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("kind", &self.kind);
        out.optional("capEnds", &self.cap_ends);
        out.optional("depth", &self.depth);
        out.optional("divisions", &self.divisions);
        out.optional("fan", &self.fan);
        out.optional("height", &self.height);
        out.optional("majorRadius", &self.major_radius);
        out.optional("material", &self.material);
        out.optional("minorRadius", &self.minor_radius);
        out.optional("minorSegments", &self.minor_segments);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("radiusBottom", &self.radius_bottom);
        out.optional("radiusTop", &self.radius_top);
        out.optional("rings", &self.rings);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segX", &self.seg_x);
        out.optional("segZ", &self.seg_z);
        out.optional("segments", &self.segments);
        out.optional("size", &self.size);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_camera`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddCameraTool<'a> {
    /// Meters (default 1000).
    pub far_clip: Option<f64>,
    /// As for 35 mm film (default 36).
    pub focal_length_mm: Option<f64>,
    /// Camera name.
    pub name: Option<&'a str>,
    /// Meters (default 0.05).
    pub near_clip: Option<f64>,
    /// Makes an orthographic camera this many meters wide.
    pub orthographic_width: Option<f64>,
    /// Place \[x,y,z\].
    pub position: Option<Vector>,
    /// Render through it (default true).
    pub set_active: Option<bool>,
    /// Point \[x,y,z\] to look at (default \[0,0,0\]).
    pub target: Option<Vector>,
}
impl Fields for ObjectAddCameraTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("farClip", &self.far_clip);
        out.optional("focalLengthMM", &self.focal_length_mm);
        out.optional("name", &self.name);
        out.optional("nearClip", &self.near_clip);
        out.optional("orthographicWidth", &self.orthographic_width);
        out.optional("position", &self.position);
        out.optional("setActive", &self.set_active);
        out.optional("target", &self.target);
    }
}

/// The settings of `Tools::object_add_light`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddLightTool<'a> {
    /// Cast shadows.
    pub casts_shadows: Option<bool>,
    /// Linear \[r,g,b\] (default \[1,1,1\]).
    pub color: Option<Vector>,
    /// Area: meters (default 1.5).
    pub height: Option<f64>,
    /// Spot (default 20).
    pub inner_cone_degrees: Option<f64>,
    /// Not watts: lux for directional (default 5), candela for point (50) and spot (80); area defaults to 18. Hundreds burn out a small scene.
    pub intensity: Option<f64>,
    /// Light kind. One of: directional, point, spot, area.
    pub kind: Option<&'a str>,
    /// Light name.
    pub name: Option<&'a str>,
    /// Spot (default 35).
    pub outer_cone_degrees: Option<f64>,
    /// Place \[x,y,z\].
    pub position: Option<Vector>,
    /// Point and spot: how far the light reaches in meters.
    pub range: Option<f64>,
    /// Point \[x,y,z\] to aim at (default \[0,0,0\]).
    pub target: Option<Vector>,
    /// Area: meters (default 2).
    pub width: Option<f64>,
}
impl Fields for ObjectAddLightTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("castsShadows", &self.casts_shadows);
        out.optional("color", &self.color);
        out.optional("height", &self.height);
        out.optional("innerConeDegrees", &self.inner_cone_degrees);
        out.optional("intensity", &self.intensity);
        out.optional("kind", &self.kind);
        out.optional("name", &self.name);
        out.optional("outerConeDegrees", &self.outer_cone_degrees);
        out.optional("position", &self.position);
        out.optional("range", &self.range);
        out.optional("target", &self.target);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_empty`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddEmptyTool<'a> {
    /// Optional empty name.
    pub name: Option<&'a str>,
    /// Euler XYZ \[rx,ry,rz\].
    pub rotation_degrees: Option<Vector>,
    /// \[sx,sy,sz\] or one number.
    pub scale: Option<&'a Json>,
    /// Translation \[x,y,z\] in meters.
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddEmptyTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_transform`.
#[derive(Clone, Copy, Default)]
pub struct ObjectTransformTool<'a> {
    /// Object name or UUID.
    pub object: &'a str,
    /// Add to the current values (default false).
    pub relative: Option<bool>,
    /// Euler XYZ \[rx,ry,rz\].
    pub rotation_degrees: Option<Vector>,
    /// \[sx,sy,sz\] or one number.
    pub scale: Option<&'a Json>,
    /// Translation \[x,y,z\] in meters.
    pub translation: Option<Vector>,
}
impl Fields for ObjectTransformTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("relative", &self.relative);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_duplicate`.
#[derive(Clone, Copy, Default)]
pub struct ObjectDuplicateTool<'a> {
    /// Object name or UUID.
    pub object: &'a str,
    /// More objects to copy along, such as a horse with its rider, so the copies stay together.
    pub alongside: Option<&'a [&'a str]>,
    /// Share the mesh with the original (default false).
    pub linked: Option<bool>,
    /// Name of the copy.
    pub new_name: Option<&'a str>,
    /// Move the copy by \[dx,dy,dz\] meters (default 0).
    pub offset: Option<Vector>,
}
impl Fields for ObjectDuplicateTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("alongside", &self.alongside);
        out.optional("linked", &self.linked);
        out.optional("newName", &self.new_name);
        out.optional("offset", &self.offset);
    }
}

/// The settings of `Tools::object_reparent`.
#[derive(Clone, Copy, Default)]
pub struct ObjectReparentTool<'a> {
    /// Child object name or UUID.
    pub object: &'a str,
    /// Name or UUID of the new parent, or null for the root. `Json::Null` clears it.
    pub parent: Option<&'a Json>,
    /// Keep its place in the world (default true).
    pub preserve_world: Option<bool>,
}
impl Fields for ObjectReparentTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("parent", &self.parent);
        out.optional("preserveWorld", &self.preserve_world);
    }
}

/// The settings of `Tools::object_delete`.
#[derive(Clone, Copy, Default)]
pub struct ObjectDeleteTool<'a> {
    /// Object name or UUID to delete.
    pub object: &'a str,
    /// Keep the children and move them up (default false).
    pub keep_children: Option<bool>,
}
impl Fields for ObjectDeleteTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("keepChildren", &self.keep_children);
    }
}

/// The settings of `Tools::object_rename`.
#[derive(Clone, Copy, Default)]
pub struct ObjectRenameTool<'a> {
    /// New non-empty name.
    pub new_name: &'a str,
    /// Object name or UUID.
    pub object: &'a str,
}
impl Fields for ObjectRenameTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("newName", &self.new_name);
        out.field("object", &self.object);
    }
}

/// The settings of `Tools::object_make_unique`.
#[derive(Clone, Copy, Default)]
pub struct ObjectMakeUniqueTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
}
impl Fields for ObjectMakeUniqueTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
    }
}

/// The settings of `Tools::object_apply_transform`.
#[derive(Clone, Copy, Default)]
pub struct ObjectApplyTransformTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Apply rotation into vertices (default true).
    pub rotation: Option<bool>,
    /// Apply scale into vertices (default true).
    pub scale: Option<bool>,
}
impl Fields for ObjectApplyTransformTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("rotation", &self.rotation);
        out.optional("scale", &self.scale);
    }
}

/// The settings of `Tools::mesh_select_faces`.
#[derive(Clone, Copy, Default)]
pub struct MeshSelectFacesTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Max angle from target direction in degrees (default 35).
    pub angle_tolerance_degrees: Option<f64>,
    /// Instead of words, all faces that look this way. One of: +X, -X, +Y, -Y, +Z, -Z, all.
    pub direction: Option<&'a str>,
    /// What to select. By default what the words name. One of: faces, edges, points.
    pub kind: Option<&'a str>,
    /// The part in words.
    pub part: Option<&'a str>,
}
impl Fields for MeshSelectFacesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("angleToleranceDegrees", &self.angle_tolerance_degrees);
        out.optional("direction", &self.direction);
        out.optional("kind", &self.kind);
        out.optional("part", &self.part);
    }
}

/// The settings of `Tools::mesh_extrude`.
#[derive(Clone, Copy, Default)]
pub struct MeshExtrudeTool<'a> {
    /// Extrusion distance in meters.
    pub distance: f64,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Tolerance for faceDirection (default 35).
    pub angle_tolerance_degrees: Option<f64>,
    /// Direction \[dx,dy,dz\] instead of the normals.
    pub custom_direction: Option<Vector>,
    /// Faces that look this way: +X, -X, +Y, -Y, +Z, -Z or all.
    pub face_direction: Option<&'a str>,
    /// Explicit face IDs to extrude.
    pub face_i_ds: Option<&'a [usize]>,
    /// Each face along its own normal, without customDirection (default false).
    pub individual: Option<bool>,
    /// The part in words, such as "top" or "front and left". See mesh_select_faces.
    pub part: Option<&'a str>,
}
impl Fields for MeshExtrudeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("distance", &self.distance);
        out.field("object", &self.object);
        out.optional("angleToleranceDegrees", &self.angle_tolerance_degrees);
        out.optional("customDirection", &self.custom_direction);
        out.optional("faceDirection", &self.face_direction);
        out.optional("faceIDs", &self.face_i_ds);
        out.optional("individual", &self.individual);
        out.optional("part", &self.part);
    }
}

/// The settings of `Tools::mesh_inset`.
#[derive(Clone, Copy, Default)]
pub struct MeshInsetTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Inset border thickness in meters.
    pub thickness: f64,
    /// Tolerance for faceDirection (default 35).
    pub angle_tolerance_degrees: Option<f64>,
    /// Optional depth offset along face normal (default 0).
    pub depth: Option<f64>,
    /// AI-ergonomic face selector (+X,-X,+Y,-Y,+Z,-Z,all).
    pub face_direction: Option<&'a str>,
    /// Explicit face IDs to inset.
    pub face_i_ds: Option<&'a [usize]>,
    /// Give each face its own border, so the faces need not lie in one plane. Default false.
    pub individual: Option<bool>,
    /// The part in words, such as "top" or "front and left". See mesh_select_faces.
    pub part: Option<&'a str>,
}
impl Fields for MeshInsetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("thickness", &self.thickness);
        out.optional("angleToleranceDegrees", &self.angle_tolerance_degrees);
        out.optional("depth", &self.depth);
        out.optional("faceDirection", &self.face_direction);
        out.optional("faceIDs", &self.face_i_ds);
        out.optional("individual", &self.individual);
        out.optional("part", &self.part);
    }
}

/// The settings of `Tools::mesh_loop_cut`.
#[derive(Clone, Copy, Default)]
pub struct MeshLoopCutTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Number of cuts (default 1).
    pub cuts: Option<i64>,
    /// Starting edge ID (defaults to active edge or first mesh edge).
    pub edge_id: Option<i64>,
    /// Slide factor in \[-1, 1\] (default 0).
    pub slide: Option<f64>,
}
impl Fields for MeshLoopCutTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("cuts", &self.cuts);
        out.optional("edgeID", &self.edge_id);
        out.optional("slide", &self.slide);
    }
}

/// The settings of `Tools::mesh_sculpt_stroke`.
#[derive(Clone, Copy, Default)]
pub struct MeshSculptStrokeTool<'a> {
    /// Sculpt brush kind. One of: draw, smooth, grab, inflate, mask, crease, pinch, clayStrips, flatten, snakeHook, twist, elasticGrab, scrape, clothFold, layer, blob, fill, nudge, slideRelax, multiplaneScrape, pose, faceSet, remesh.
    pub brush: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Ordered array of \[x,y,z\] stroke points.
    pub points: &'a [Vector],
    /// Automatically commit triangulation before sculpting if mesh has quads/ngons (default true).
    pub auto_triangulate: Option<bool>,
    /// Enable dynamic topology with this target edge length. Required for remesh.
    pub detail_size: Option<f64>,
    /// Set that the faceSet brush paints. A new set by default. Invert erases.
    pub face_set: Option<i64>,
    /// Invert brush effect (default false).
    pub invert: Option<bool>,
    /// Height of the layer brush in object units. 0 follows the brush size.
    pub layer_height: Option<f64>,
    /// Degrees between the planes of multiplaneScrape, 1 to 170 (default 60).
    pub plane_angle: Option<f64>,
    /// One value in 0 to 1 per point.
    pub pressures: Option<&'a [f64]>,
    /// Leave parts alone automatically. faceSet and connected keep the stroke on the face set or connected part where it starts. openBorders, cavities and edges stay as they are. Pose uses only faceSet and connected.
    pub protect: Option<&'a [&'a str]>,
    /// How strongly cavities and edges are protected, 0 to 1 (default 1).
    pub protect_amount: Option<f64>,
    /// Axis for radialSymmetryCount (default y). One of: x, y, z.
    pub radial_symmetry_axis: Option<&'a str>,
    /// Repeat the stroke this many times around an axis (1-16, default 1).
    pub radial_symmetry_count: Option<i64>,
    /// Brush radius in meters (default 0.5).
    pub radius: Option<f64>,
    /// Distance between dabs relative to the radius, 0.05 to 4.
    pub spacing: Option<f64>,
    /// Built-in grayscale stamp. One of: pores, cracks, scales, fabric, rock, skin.
    pub stamp: Option<&'a str>,
    /// Turn of the stamp in degrees.
    pub stamp_angle: Option<f64>,
    /// Picture on disk to use as the stamp instead. White is high. Read at up to 1024 pixels a side.
    pub stamp_path: Option<&'a str>,
    /// upright repeats the stamp, along turns it with the stroke, rolled prints it like a paint roller, drag places one stamp from the first point with the size and turn of the last (default upright). One of: upright, along, rolled, drag.
    pub stamp_placement: Option<&'a str>,
    /// Random turn per dab, 0 to 1.
    pub stamp_random_turn: Option<f64>,
    /// Stamp size relative to the brush, 0.05 to 20 (default 1).
    pub stamp_scale: Option<f64>,
    /// Brush strength (default 0.5).
    pub strength: Option<f64>,
    /// Enable X-axis mirror symmetry (default false).
    pub symmetry_x: Option<bool>,
    /// World direction that the viewer looks in. Follows the surface by default.
    pub view_direction: Option<Vector>,
}
impl Fields for MeshSculptStrokeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("brush", &self.brush);
        out.field("object", &self.object);
        out.field("points", &self.points);
        out.optional("autoTriangulate", &self.auto_triangulate);
        out.optional("detailSize", &self.detail_size);
        out.optional("faceSet", &self.face_set);
        out.optional("invert", &self.invert);
        out.optional("layerHeight", &self.layer_height);
        out.optional("planeAngle", &self.plane_angle);
        out.optional("pressures", &self.pressures);
        out.optional("protect", &self.protect);
        out.optional("protectAmount", &self.protect_amount);
        out.optional("radialSymmetryAxis", &self.radial_symmetry_axis);
        out.optional("radialSymmetryCount", &self.radial_symmetry_count);
        out.optional("radius", &self.radius);
        out.optional("spacing", &self.spacing);
        out.optional("stamp", &self.stamp);
        out.optional("stampAngle", &self.stamp_angle);
        out.optional("stampPath", &self.stamp_path);
        out.optional("stampPlacement", &self.stamp_placement);
        out.optional("stampRandomTurn", &self.stamp_random_turn);
        out.optional("stampScale", &self.stamp_scale);
        out.optional("strength", &self.strength);
        out.optional("symmetryX", &self.symmetry_x);
        out.optional("viewDirection", &self.view_direction);
    }
}

/// The settings of `Tools::mesh_inspect`.
#[derive(Clone, Copy, Default)]
pub struct MeshInspectTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
}
impl Fields for MeshInspectTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
    }
}

/// The settings of `Tools::modifier_add`.
#[derive(Clone, Copy, Default)]
pub struct ModifierAddTool<'a> {
    /// Modifier kind. One of: mirror, array, bevel, solidify, subdivide, simpleDeform, displace, shrinkwrap, transfer, lattice, weightedNormal, weld, boolean, remesh, decimate, smooth, wireframe, screw, curve, curveArray.
    pub kind: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Bevel: smallest angle (default 30).
    pub angle_degrees: Option<f64>,
    /// Axis of mirror, simpleDeform, screw or shrinkwrap (without it, the nearest surface). curve, curveArray: object axis along the curve (default x). One of: x, y, z.
    pub axis: Option<&'a str>,
    /// Project both ways (default true).
    pub bidirectional: Option<bool>,
    /// Mirror: cut off the negative side first (default true).
    pub bisect: Option<bool>,
    /// Boolean operation. One of: union, difference, intersect.
    pub boolean_op: Option<&'a str>,
    /// Weld only connected vertices.
    pub connected_only: Option<bool>,
    /// Bevel: how strips meet at a corner (default smooth). One of: smooth, flat, point.
    pub corner: Option<&'a str>,
    /// Array: copies in all (default 3). curveArray: with count spacing (default 8).
    pub count: Option<i64>,
    /// Solidify: close the rim (default true).
    pub create_rim: Option<bool>,
    /// curve, curveArray: meters before the start (default 0).
    pub curve_offset: Option<f64>,
    /// simpleDeform mode. One of: twist, bend, taper.
    pub deform_mode: Option<&'a str>,
    /// curveArray: meters, with distance spacing (default 1).
    pub distance: Option<f64>,
    /// Turned on (default true).
    pub enabled: Option<bool>,
    /// simpleDeform taper or smooth strength, 0 to 1.
    pub factor: Option<f64>,
    /// Bevel: edge filter. One of: all, angle, sharp, weight.
    pub filter: Option<&'a str>,
    /// curveArray: meters between fitted copies (default 0). Negative overlaps them.
    pub gap: Option<f64>,
    /// Smooth: passes, 1 to 50 (default 3).
    pub iterations: Option<i64>,
    /// Preserve sharp edges.
    pub keep_sharp: Option<bool>,
    /// Lattice: corner of the 2 by 2 by 2 cage, 0 to 7.
    pub lattice_index: Option<i64>,
    /// Lattice: how far that corner moves.
    pub lattice_offset: Option<Vector>,
    /// Subdivide: levels (0-32, default 1), within the mesh budget.
    pub levels: Option<i64>,
    /// Longest search distance. 0 is unlimited.
    pub max_distance: Option<f64>,
    /// Remesh: largest grid, 16 to 192 (default 96).
    pub max_resolution: Option<i64>,
    /// Modifier name.
    pub name: Option<&'a str>,
    /// Project along the negative axis.
    pub negative_direction: Option<bool>,
    /// Displace: noise frequency (default 2.5).
    pub noise_scale: Option<f64>,
    /// Normal weighting. One of: faceArea, cornerAngle, faceAreaAndAngle.
    pub normal_mode: Option<&'a str>,
    /// Merge nearly equal weights.
    pub normal_threshold: Option<f64>,
    /// Weight from 1 to 100.
    pub normal_weight: Option<f64>,
    /// Displace: octaves, 1 to 8 (default 4).
    pub octaves: Option<i64>,
    /// Array: fixed step per copy \[dx,dy,dz\].
    pub offset: Option<Vector>,
    /// Same as booleanOp. One of: union, difference, intersection.
    pub operation: Option<&'a str>,
    /// Subdivide: hold corner vertices on open boundaries.
    pub pin_boundary_corners: Option<bool>,
    /// Bevel: cut corners instead of edges (default false).
    pub points: Option<bool>,
    /// Subdivide: keep open boundaries sharp (default true).
    pub preserve_boundaries: Option<bool>,
    /// Bevel: 0 hollow, 0.25 straight, 0.5 round (default), 1 square.
    pub profile: Option<f64>,
    /// Decimate: share of faces to keep, 0.02 to 1 (default 0.5).
    pub ratio: Option<f64>,
    /// Array: add multiples of the mesh dimensions. Fixed step defaults to zero when supplied.
    pub relative_offset: Option<Vector>,
    /// Wireframe: struts replace the faces (default true).
    pub replace_original: Option<bool>,
    /// curve, curveArray: turn around the curve (default 0).
    pub roll_degrees: Option<f64>,
    /// Array: turn per copy \[rx,ry,rz\].
    pub rotation_degrees: Option<Vector>,
    /// Array: scale per copy \[sx,sy,sz\].
    pub scale: Option<Vector>,
    /// Spin (screw): rise in meters (default 0).
    pub screw_offset: Option<f64>,
    /// Displace: seed (default 421).
    pub seed: Option<i64>,
    /// Bevel: default 2.
    pub segments: Option<i64>,
    /// Solidify: offset in \[-1, 1\] (default 0).
    pub solidify_offset: Option<f64>,
    /// curveArray: count spreads copies evenly, distance keeps that distance, fit fills the curve. One of: count, distance, fit.
    pub spacing: Option<&'a str>,
    /// Spin (screw): steps, 3 to 128 (default 24).
    pub steps: Option<i64>,
    /// Displace: meters. Shrinkwrap and lattice: 0 to 1.
    pub strength: Option<f64>,
    /// curve: scale the mesh to the whole length of the curve (default false).
    pub stretch: Option<bool>,
    /// Shrinkwrap: distance from the surface.
    pub surface_offset: Option<f64>,
    /// Same as targetObject.
    pub target: Option<&'a str>,
    /// Target mesh of boolean, shrinkwrap or transfer, or the curve to follow. Name or UUID.
    pub target_object: Option<&'a str>,
    /// Solidify: meters (default 0.05).
    pub thickness: Option<f64>,
    /// Surface attribute. One of: uv, normal, mask, materialSlot.
    pub transfer_channel: Option<&'a str>,
    /// Subdivide: levels in the viewport.
    pub viewport_levels: Option<i64>,
    /// Remesh: meters (default 0.08).
    pub voxel_size: Option<f64>,
    /// Mirror: join the seam (default true).
    pub weld_center: Option<bool>,
    /// Mirror: joins points this near, in meters (default 0.001).
    pub weld_tolerance: Option<f64>,
    /// Bevel: meters (default 0.05).
    pub width: Option<f64>,
}
impl Fields for ModifierAddTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("kind", &self.kind);
        out.field("object", &self.object);
        out.optional("angleDegrees", &self.angle_degrees);
        out.optional("axis", &self.axis);
        out.optional("bidirectional", &self.bidirectional);
        out.optional("bisect", &self.bisect);
        out.optional("booleanOp", &self.boolean_op);
        out.optional("connectedOnly", &self.connected_only);
        out.optional("corner", &self.corner);
        out.optional("count", &self.count);
        out.optional("createRim", &self.create_rim);
        out.optional("curveOffset", &self.curve_offset);
        out.optional("deformMode", &self.deform_mode);
        out.optional("distance", &self.distance);
        out.optional("enabled", &self.enabled);
        out.optional("factor", &self.factor);
        out.optional("filter", &self.filter);
        out.optional("gap", &self.gap);
        out.optional("iterations", &self.iterations);
        out.optional("keepSharp", &self.keep_sharp);
        out.optional("latticeIndex", &self.lattice_index);
        out.optional("latticeOffset", &self.lattice_offset);
        out.optional("levels", &self.levels);
        out.optional("maxDistance", &self.max_distance);
        out.optional("maxResolution", &self.max_resolution);
        out.optional("name", &self.name);
        out.optional("negativeDirection", &self.negative_direction);
        out.optional("noiseScale", &self.noise_scale);
        out.optional("normalMode", &self.normal_mode);
        out.optional("normalThreshold", &self.normal_threshold);
        out.optional("normalWeight", &self.normal_weight);
        out.optional("octaves", &self.octaves);
        out.optional("offset", &self.offset);
        out.optional("operation", &self.operation);
        out.optional("pinBoundaryCorners", &self.pin_boundary_corners);
        out.optional("points", &self.points);
        out.optional("preserveBoundaries", &self.preserve_boundaries);
        out.optional("profile", &self.profile);
        out.optional("ratio", &self.ratio);
        out.optional("relativeOffset", &self.relative_offset);
        out.optional("replaceOriginal", &self.replace_original);
        out.optional("rollDegrees", &self.roll_degrees);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("screwOffset", &self.screw_offset);
        out.optional("seed", &self.seed);
        out.optional("segments", &self.segments);
        out.optional("solidifyOffset", &self.solidify_offset);
        out.optional("spacing", &self.spacing);
        out.optional("steps", &self.steps);
        out.optional("strength", &self.strength);
        out.optional("stretch", &self.stretch);
        out.optional("surfaceOffset", &self.surface_offset);
        out.optional("target", &self.target);
        out.optional("targetObject", &self.target_object);
        out.optional("thickness", &self.thickness);
        out.optional("transferChannel", &self.transfer_channel);
        out.optional("viewportLevels", &self.viewport_levels);
        out.optional("voxelSize", &self.voxel_size);
        out.optional("weldCenter", &self.weld_center);
        out.optional("weldTolerance", &self.weld_tolerance);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::modifier_remove`.
#[derive(Clone, Copy, Default)]
pub struct ModifierRemoveTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Modifier UUID.
    pub modifier_id: Option<&'a str>,
    /// Modifier name (used if modifierID omitted).
    pub modifier_name: Option<&'a str>,
}
impl Fields for ModifierRemoveTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("modifierID", &self.modifier_id);
        out.optional("modifierName", &self.modifier_name);
    }
}

/// The settings of `Tools::modifier_apply_through`.
#[derive(Clone, Copy, Default)]
pub struct ModifierApplyThroughTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Target modifier UUID.
    pub modifier_id: Option<&'a str>,
    /// Target modifier name (if both omitted, applies all modifiers).
    pub modifier_name: Option<&'a str>,
}
impl Fields for ModifierApplyThroughTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("modifierID", &self.modifier_id);
        out.optional("modifierName", &self.modifier_name);
    }
}

/// The settings of `Tools::uv_project`.
#[derive(Clone, Copy, Default)]
pub struct UVProjectTool<'a> {
    /// Projection method. One of: planar, box, cylindrical.
    pub method: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Projection axis for planar/cylindrical. One of: x, y, z.
    pub axis: Option<&'a str>,
    /// UV scale factor (default 1.0).
    pub scale: Option<f64>,
}
impl Fields for UVProjectTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("method", &self.method);
        out.field("object", &self.object);
        out.optional("axis", &self.axis);
        out.optional("scale", &self.scale);
    }
}

/// The settings of `Tools::uv_unwrap_and_pack`.
#[derive(Clone, Copy, Default)]
pub struct UVUnwrapAndPackTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Mark seams if none exist, and add cuts where a piece would fold over itself (default true). With false, only the present seams count and pieces may overlap.
    pub auto_mark_seams: Option<bool>,
    /// Island gutter padding in pixels (default 4).
    pub padding_pixels: Option<i64>,
    /// Target texture resolution for packing padding (default 2048).
    pub texture_size: Option<i64>,
}
impl Fields for UVUnwrapAndPackTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("autoMarkSeams", &self.auto_mark_seams);
        out.optional("paddingPixels", &self.padding_pixels);
        out.optional("textureSize", &self.texture_size);
    }
}

/// The settings of `Tools::material_create`.
#[derive(Clone, Copy, Default)]
pub struct MaterialCreateTool<'a> {
    /// Linear \[r,g,b\] or \[r,g,b,a\].
    pub base_color: Option<&'a [f64]>,
    /// Clearcoat, 0 to 1.
    pub clearcoat: Option<f64>,
    /// Clearcoat roughness, 0 to 1.
    pub clearcoat_roughness: Option<f64>,
    /// Rainbow fire, as in a diamond, 0 to 1 (default 0).
    pub dispersion: Option<f64>,
    /// Default false.
    pub double_sided: Option<bool>,
    /// Linear \[r,g,b\].
    pub emissive: Option<Vector>,
    /// Index of refraction (default 1.5).
    pub ior: Option<f64>,
    /// Thin-film color shift, as on a soap bubble, 0 to 1 (default 0).
    pub iridescence: Option<f64>,
    /// Film thickness in nanometers, 100 to 1200 (default 420).
    pub iridescence_thickness_nm: Option<f64>,
    /// Metallic, 0 to 1.
    pub metallic: Option<f64>,
    /// Material name.
    pub name: Option<&'a str>,
    /// Pattern frequency, 0.05 to 100 (default 2.5).
    pub pattern_scale: Option<f64>,
    /// Material preset. One of: brushedAluminum, clearcoatRed, frostedGlass, matteCeramic, warmOak, darkStone, gold, chrome.
    pub preset: Option<&'a str>,
    /// Roughness, 0 to 1.
    pub roughness: Option<f64>,
    /// Normal detail multiplier from 0 to 2. Enables skin.
    pub skin_detail: Option<f64>,
    /// Use packed roughness texture red as a strength mask. Enables skin.
    pub skin_mask: Option<bool>,
    /// Opt in to skin with RGB distances in mm, each 0.05 to 10. Use subsurface for strength. Edit via automation_run material.set, \[0,0,0\] resets.
    pub skin_radius_mm: Option<Vector>,
    /// How wide hard edges look rounded, in scene units, without more triangles: 0.004 for a sword, 0.012 for a crate. texture_set bakes it into the normal map (default 0).
    pub soft_edges: Option<f64>,
    /// Light through skin, wax or leaves, 0 to 1 (default 0).
    pub subsurface: Option<f64>,
    /// Linear \[r,g,b\] (default \[1, 0.42, 0.22\]).
    pub subsurface_color: Option<Vector>,
    /// Pattern that needs no texture (default none). One of: none, marble, woodGrain, checker, brushedMetal, terrazzo, brick, carbonWeave, waterRipples, hammeredMetal, hexMosaic, stainedGlass, damascusSteel, circuitTrace, scales, herringbone, goldFiligree, crackedIce, knittedFabric, cobblestone, moroccanZellige, obsidianLava, aztecCarving, bioluminescentCircuit, artDecoChevron, holographicPrism, crackedEarth, wovenRattan, emeraldMoss, celticKnot, motherOfPearl, porcelainKintsugi, bioluminescentRunes, terracottaRoofTile, bioluminescentCoral, venetianPlaster, starryOpal, quiltedLeather, stainedOakPlanks, cloisonneEnamel, celestialStarfield.
    pub surface_pattern: Option<&'a str>,
    /// How far light travels in clear material to get the base color, in scene units: thin honey pale, deep honey dark. 0 tints only the surface (default).
    pub tint_depth: Option<f64>,
    /// Light through glass, 0 to 1.
    pub transmission: Option<f64>,
}
impl Fields for MaterialCreateTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("baseColor", &self.base_color);
        out.optional("clearcoat", &self.clearcoat);
        out.optional("clearcoatRoughness", &self.clearcoat_roughness);
        out.optional("dispersion", &self.dispersion);
        out.optional("doubleSided", &self.double_sided);
        out.optional("emissive", &self.emissive);
        out.optional("ior", &self.ior);
        out.optional("iridescence", &self.iridescence);
        out.optional("iridescenceThicknessNM", &self.iridescence_thickness_nm);
        out.optional("metallic", &self.metallic);
        out.optional("name", &self.name);
        out.optional("patternScale", &self.pattern_scale);
        out.optional("preset", &self.preset);
        out.optional("roughness", &self.roughness);
        out.optional("skinDetail", &self.skin_detail);
        out.optional("skinMask", &self.skin_mask);
        out.optional("skinRadiusMM", &self.skin_radius_mm);
        out.optional("softEdges", &self.soft_edges);
        out.optional("subsurface", &self.subsurface);
        out.optional("subsurfaceColor", &self.subsurface_color);
        out.optional("surfacePattern", &self.surface_pattern);
        out.optional("tintDepth", &self.tint_depth);
        out.optional("transmission", &self.transmission);
    }
}

/// The settings of `Tools::material_assign`.
#[derive(Clone, Copy, Default)]
pub struct MaterialAssignTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Material name or UUID, or null for none. `Json::Null` clears it.
    pub material: Option<&'a Json>,
    /// Slot index (default 0).
    pub slot: Option<i64>,
}
impl Fields for MaterialAssignTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("material", &self.material);
        out.optional("slot", &self.slot);
    }
}

/// The settings of `Tools::environment_set`.
#[derive(Clone, Copy, Default)]
pub struct EnvironmentSetTool<'a> {
    /// Ambient/IBL intensity (>= 0).
    pub ambient_intensity: Option<f64>,
    /// Background, linear \[r,g,b\].
    pub background_color: Option<Vector>,
    /// Exposure in EV stops.
    pub exposure_stops: Option<f64>,
    /// Final pictures get all the light of a sun in the sky. On in new scenes, off in older projects, which look darker under sunny skies.
    pub full_sky_light: Option<bool>,
    /// HDRI blur, 0 to 1.
    pub hdri_background_blur: Option<f64>,
    /// HDRI turn in degrees.
    pub hdri_rotation_degrees: Option<f64>,
    /// Show the HDRI in the background.
    pub hdri_visible_in_background: Option<bool>,
    /// Lighting preset. One of: studio, daylight, keyFillRim, sunset, courtyard, auroraNight, cosmicNebula, marsDustSky, emeraldForest, alpineDawn, imperialTwilight, tropicalLagoon, cyberRainStorm, andeanCloudSea, goldenSaharaDunes, bioluminescentTwilight, sunlitCoralAtoll, snowyMountainPeak, enchantedBiolumForest, transparent.
    pub preset: Option<&'a str>,
    /// Gentle northern lights for auroraNight (default there). False gives the bright ones of older projects, about ten times the light.
    pub soft_aurora: Option<bool>,
    /// Sunbeams in haze and fog, 0 to 1. Needs fog and a sun that casts shadows.
    pub sun_shafts: Option<f64>,
    /// Lines of sunlight under water, 0 to 1. New scenes have 1, older projects 0. Needs a sun and a clear material with an IOR near 1.33.
    pub water_light: Option<f64>,
}
impl Fields for EnvironmentSetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("ambientIntensity", &self.ambient_intensity);
        out.optional("backgroundColor", &self.background_color);
        out.optional("exposureStops", &self.exposure_stops);
        out.optional("fullSkyLight", &self.full_sky_light);
        out.optional("hdriBackgroundBlur", &self.hdri_background_blur);
        out.optional("hdriRotationDegrees", &self.hdri_rotation_degrees);
        out.optional("hdriVisibleInBackground", &self.hdri_visible_in_background);
        out.optional("preset", &self.preset);
        out.optional("softAurora", &self.soft_aurora);
        out.optional("sunShafts", &self.sun_shafts);
        out.optional("waterLight", &self.water_light);
    }
}

/// The settings of `Tools::clip_action`.
#[derive(Clone, Copy, Default)]
pub struct ClipActionTool<'a> {
    /// Operation One of: inspect, migrate, set, clear, bake.
    pub operation: &'a str,
    /// Clip name or UUID, defaults to active.
    pub clip: Option<&'a str>,
    pub settings: Option<&'a Json>,
}
impl Fields for ClipActionTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("operation", &self.operation);
        out.optional("clip", &self.clip);
        out.optional("settings", &self.settings);
    }
}

/// The settings of `Tools::clip_create`.
#[derive(Clone, Copy, Default)]
pub struct ClipCreateTool<'a> {
    /// Clip name.
    pub name: &'a str,
    /// End frame inclusive. By default 47, or the last frame of smoke and fire that goes on longer.
    pub end_frame: Option<i64>,
    /// Frames per second (1-120, default 24).
    pub fps: Option<i64>,
    /// Start frame (default 0).
    pub start_frame: Option<i64>,
    /// Optional seamless loop terminal key frame (e.g. endFrame + 1).
    pub terminal_key_frame: Option<i64>,
}
impl Fields for ClipCreateTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("name", &self.name);
        out.optional("endFrame", &self.end_frame);
        out.optional("fps", &self.fps);
        out.optional("startFrame", &self.start_frame);
        out.optional("terminalKeyFrame", &self.terminal_key_frame);
    }
}

/// The settings of `Tools::keyframe_insert`.
#[derive(Clone, Copy)]
pub struct KeyframeInsertTool<'a> {
    /// Track channel. One of: translation, rotation, scale, lightIntensity, cameraFocalLength.
    pub channel: &'a str,
    /// Integer frame index.
    pub frame: i64,
    /// Target object name or UUID.
    pub object: &'a str,
    /// Value: \[x,y,z\] for translation/scale, \[rx,ry,rz\] Euler degrees or \[x,y,z,w\] quat for rotation, or scalar for lightIntensity/cameraFocalLength.
    pub value: &'a Json,
    /// Clip name or UUID (defaults to active clip).
    pub clip: Option<&'a str>,
    /// Interpolation mode (default linear). One of: step, linear, cubicHermite.
    pub interpolation: Option<&'a str>,
}
impl Fields for KeyframeInsertTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("channel", &self.channel);
        out.field("frame", &self.frame);
        out.field("object", &self.object);
        out.field("value", &self.value);
        out.optional("clip", &self.clip);
        out.optional("interpolation", &self.interpolation);
    }
}

/// The settings of `Tools::pose_evaluate`.
#[derive(Clone, Copy, Default)]
pub struct PoseEvaluateTool<'a> {
    /// Clip name or UUID (defaults to active clip).
    pub clip: Option<&'a str>,
    /// Frame index to evaluate (default 0).
    pub frame: Option<i64>,
    /// Optional object name or UUID to inspect in detail.
    pub object: Option<&'a str>,
}
impl Fields for PoseEvaluateTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("clip", &self.clip);
        out.optional("frame", &self.frame);
        out.optional("object", &self.object);
    }
}

/// The settings of `Tools::render_frame`.
#[derive(Clone, Copy, Default)]
pub struct RenderFrameTool<'a> {
    /// Folder for path tracer passes: albedo, normal and depth (PNG), beauty-linear.tiff.
    pub aov_dir: Option<&'a str>,
    /// Depth of field (0 = all sharp). Default from the camera, then the project.
    pub aperture_f_stop: Option<f64>,
    /// Path tracer: 1-16, default 6.
    pub bounces: Option<i64>,
    /// Camera name or UUID.
    pub camera: Option<&'a str>,
    /// Clip name or UUID.
    pub clip: Option<&'a str>,
    /// Denoise traces (default true).
    pub denoise: Option<bool>,
    /// Default raster. One of: raster, pathtracer.
    pub engine: Option<&'a str>,
    /// Estimate time and memory above 4096 px. Ask first.
    pub estimate_only: Option<bool>,
    /// Meters. Default as for apertureFStop.
    pub focus_distance: Option<f64>,
    /// Default 0.
    pub frame: Option<i64>,
    /// Pixels, like width.
    pub height: Option<i64>,
    /// Include image (default true).
    pub include_base64_image: Option<bool>,
    /// PNG path.
    pub output_path: Option<&'a str>,
    /// Fitted portrait body name or UUID for portraitMode, portraitLighting or orbit. Film and traced also accept a standalone Head II name or portraitID. Preview only.
    pub portrait_character: Option<&'a str>,
    /// Optional pathtracer PNG finish using local Blender 5.3 libraries. oidn replaces native denoising, agx replaces tone mapping, oidnAgx does both. Opaque full stills up to 2.5 MP, denoise on, at least 2 spp. No AOVs, motion blur or compositor. One of: oidn, agx, oidnAgx.
    pub portrait_finish: Option<&'a str>,
    /// With portraitCharacter and clip, audition the fitted rig’s static lamp intensities on the requested take. Preview only. Omit viewLight. One of: studio, sun, side.
    pub portrait_lighting: Option<&'a str>,
    /// For standalone or fitted Head II, use portraitCharacter, camera and clip. Film uses sceneLit raster. Traced matches the native 512 × 640 preview with eight samples, four bounces and native denoising. Omit engine, size, sample, shading, finish and lighting overrides. Other fitted portraits support bare, clay or both. One of: bare, clay, bareClay, film, traced.
    pub portrait_mode: Option<&'a str>,
    /// Orbit elevation in degrees from –50 to 50. Positive looks down from above.
    pub portrait_pitch: Option<f64>,
    /// Orbit Front or Gaze front around the fitted head, –180 to 180 degrees. Give portraitCharacter, camera and clip. Preview only.
    pub portrait_yaw: Option<f64>,
    /// Dolly magnification for Front or Gaze front from 0.65 to 2.5. Default 1.
    pub portrait_zoom: Option<f64>,
    /// Tracing preset. Explicit settings win. One of: draft, good, final.
    pub quality: Option<&'a str>,
    /// Only a part of the picture: left, top, width, height, each 0 to 1. Exported passes stay whole.
    pub region: Option<&'a [f64]>,
    /// For raster: 1 or 4 (default 1).
    pub samples: Option<i64>,
    /// Traced glow. Project default or true.
    pub scene_glow: Option<bool>,
    /// Default sceneLit. One of: wireframe, solid, materialPreview, sceneLit, pathTraced.
    pub shading_mode: Option<&'a str>,
    /// Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project.
    pub shutter: Option<f64>,
    /// Instead of width and height. One of: HD, 4K, 8K, 16K.
    pub size: Option<&'a str>,
    /// Tracing samples/pixel, 1–4096. Project default or 32.
    pub spp: Option<i64>,
    /// Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting.
    pub tame_dots: Option<f64>,
    /// Transparent background.
    pub transparent: Option<bool>,
    /// Preview light for scenes without lights or sky. One of: gallery, galleryNight, goldenHour, goldenHourNight, showroom, showroomNight.
    pub view_light: Option<&'a str>,
    /// Pixels, 16-4096 (default 512). Up to 16384 with pathtracer and outputPath.
    pub width: Option<i64>,
}
impl Fields for RenderFrameTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("aovDir", &self.aov_dir);
        out.optional("apertureFStop", &self.aperture_f_stop);
        out.optional("bounces", &self.bounces);
        out.optional("camera", &self.camera);
        out.optional("clip", &self.clip);
        out.optional("denoise", &self.denoise);
        out.optional("engine", &self.engine);
        out.optional("estimateOnly", &self.estimate_only);
        out.optional("focusDistance", &self.focus_distance);
        out.optional("frame", &self.frame);
        out.optional("height", &self.height);
        out.optional("includeBase64Image", &self.include_base64_image);
        out.optional("outputPath", &self.output_path);
        out.optional("portraitCharacter", &self.portrait_character);
        out.optional("portraitFinish", &self.portrait_finish);
        out.optional("portraitLighting", &self.portrait_lighting);
        out.optional("portraitMode", &self.portrait_mode);
        out.optional("portraitPitch", &self.portrait_pitch);
        out.optional("portraitYaw", &self.portrait_yaw);
        out.optional("portraitZoom", &self.portrait_zoom);
        out.optional("quality", &self.quality);
        out.optional("region", &self.region);
        out.optional("samples", &self.samples);
        out.optional("sceneGlow", &self.scene_glow);
        out.optional("shadingMode", &self.shading_mode);
        out.optional("shutter", &self.shutter);
        out.optional("size", &self.size);
        out.optional("spp", &self.spp);
        out.optional("tameDots", &self.tame_dots);
        out.optional("transparent", &self.transparent);
        out.optional("viewLight", &self.view_light);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::render_multiview_contact_sheet`.
#[derive(Clone, Copy, Default)]
pub struct RenderMultiviewContactSheetTool<'a> {
    /// Clip name or UUID.
    pub clip: Option<&'a str>,
    /// Default 0.
    pub frame: Option<i64>,
    /// Pixels (default 1024).
    pub height: Option<i64>,
    /// Include image (default true).
    pub include_base64_image: Option<bool>,
    /// PNG path.
    pub output_path: Option<&'a str>,
    /// Samples per pixel: 1 or 4 (default 1).
    pub samples: Option<i64>,
    /// Default sceneLit. One of: wireframe, solid, materialPreview, sceneLit.
    pub shading_mode: Option<&'a str>,
    /// Pixels (default 1024).
    pub width: Option<i64>,
}
impl Fields for RenderMultiviewContactSheetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("clip", &self.clip);
        out.optional("frame", &self.frame);
        out.optional("height", &self.height);
        out.optional("includeBase64Image", &self.include_base64_image);
        out.optional("outputPath", &self.output_path);
        out.optional("samples", &self.samples);
        out.optional("shadingMode", &self.shading_mode);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::render_movie`.
#[derive(Clone, Copy, Default)]
pub struct RenderMovieTool<'a> {
    /// Destination movie file path (.mp4 or .mov).
    pub output_path: &'a str,
    /// Depth-of-field f-stop (0 = sharp). Defaults to the camera's own, then the project's.
    pub aperture_f_stop: Option<f64>,
    /// Optional original local movie path from match_video. Composite it behind the rendered objects at the matched clip rate. Use the movie's aspect ratio. No audio.
    pub background_video: Option<&'a str>,
    /// Path tracer maximum bounces (1-16, default 6).
    pub bounces: Option<i64>,
    /// Optional camera object name or UUID.
    pub camera: Option<&'a str>,
    /// Clip name or UUID (defaults to active clip).
    pub clip: Option<&'a str>,
    /// Remove path tracer noise (default true).
    pub denoise: Option<bool>,
    /// End frame inclusive (defaults to clip endFrame or 23).
    pub end_frame: Option<i64>,
    /// Render engine (default raster). One of: raster, pathtracer.
    pub engine: Option<&'a str>,
    /// Focus distance in meters. Defaults to the camera's own, then the project's.
    pub focus_distance: Option<f64>,
    /// A polygon in the original video that stays in front of objects and shadows. Ordered keys blend between frames and hold at each end. Requires backgroundVideo.
    pub foreground_mask: Option<&'a Json>,
    /// Output movie format. Without it the ending of outputPath decides: .mp4 is mp4H264, .mov is proRes422. One of: mp4H264, mp4HEVC, proRes422, proRes4444.
    pub format: Option<&'a str>,
    /// Movie height in pixels (default 360, even for H.264/HEVC).
    pub height: Option<i64>,
    /// Overwrite existing output file (default true).
    pub overwrite: Option<bool>,
    /// Path tracer quality. spp, bounces and denoise still win. One of: draft, good, final.
    pub quality: Option<&'a str>,
    /// Samples per pixel: 1 or 4 (default 1).
    pub samples: Option<i64>,
    /// Path tracer: the scene's glow, as in the live view. Default from the project, or true.
    pub scene_glow: Option<bool>,
    /// Default sceneLit. One of: wireframe, solid, materialPreview, sceneLit.
    pub shading_mode: Option<&'a str>,
    /// Cast soft shadows from visible meshes onto the matched video's floor (Y = 0). Requires backgroundVideo.
    pub shadow_catcher: Option<bool>,
    /// Optional world direction of the light rays \[x, negative y, z\]. Otherwise uses the brightest downward sun or a studio angle. Requires shadowCatcher.
    pub shadow_direction: Option<Vector>,
    /// Shadow darkness in linear light, 0–1 (default 0.6). Requires shadowCatcher.
    pub shadow_strength: Option<f64>,
    /// Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project.
    pub shutter: Option<f64>,
    /// Path tracer samples per pixel (1-4096). Defaults to the project's Realistic settings, or 32.
    pub spp: Option<i64>,
    /// Start frame (defaults to clip startFrame or 0).
    pub start_frame: Option<i64>,
    /// Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting.
    pub tame_dots: Option<f64>,
    /// Movie width in pixels (default 640, even for H.264/HEVC/ProRes422).
    pub width: Option<i64>,
}
impl Fields for RenderMovieTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outputPath", &self.output_path);
        out.optional("apertureFStop", &self.aperture_f_stop);
        out.optional("backgroundVideo", &self.background_video);
        out.optional("bounces", &self.bounces);
        out.optional("camera", &self.camera);
        out.optional("clip", &self.clip);
        out.optional("denoise", &self.denoise);
        out.optional("endFrame", &self.end_frame);
        out.optional("engine", &self.engine);
        out.optional("focusDistance", &self.focus_distance);
        out.optional("foregroundMask", &self.foreground_mask);
        out.optional("format", &self.format);
        out.optional("height", &self.height);
        out.optional("overwrite", &self.overwrite);
        out.optional("quality", &self.quality);
        out.optional("samples", &self.samples);
        out.optional("sceneGlow", &self.scene_glow);
        out.optional("shadingMode", &self.shading_mode);
        out.optional("shadowCatcher", &self.shadow_catcher);
        out.optional("shadowDirection", &self.shadow_direction);
        out.optional("shadowStrength", &self.shadow_strength);
        out.optional("shutter", &self.shutter);
        out.optional("spp", &self.spp);
        out.optional("startFrame", &self.start_frame);
        out.optional("tameDots", &self.tame_dots);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::export_blend`.
#[derive(Clone, Copy, Default)]
pub struct ExportBlendTool<'a> {
    /// Approve the reported losses for this copy. Default false. Errors still block saving.
    pub accept_losses: Option<bool>,
    /// Keep supported IK controls and animation strips editable. Default false for solved poses.
    pub editable_motion: Option<bool>,
    /// New local .blend file in an existing folder. Omit for preflight.
    pub output_path: Option<&'a str>,
}
impl Fields for ExportBlendTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("acceptLosses", &self.accept_losses);
        out.optional("editableMotion", &self.editable_motion);
        out.optional("outputPath", &self.output_path);
    }
}

/// The settings of `Tools::export_glb`.
#[derive(Clone, Copy, Default)]
pub struct ExportGlbTool<'a> {
    /// Path of the .glb file.
    pub output_path: &'a str,
    /// Approved losses: lighting, optics, materials, animation, hierarchy or all.
    pub allow_loss: Option<&'a [&'a str]>,
    /// Write automatic blinking into the clips (default true). False when the game blinks the eyes itself.
    pub blinking: Option<bool>,
    /// Clip name or UUID. Export just this animation, or use it for poseFrame. Omit for all animations or the active pose.
    pub clip: Option<&'a str>,
    /// Add rigid parents for root motion in a single clip (default false). Returns changed node paths in motionPathChanges.
    pub motion_pivots: Option<bool>,
    /// Default true.
    pub overwrite: Option<bool>,
    /// Export the finished shape at this frame, without animation or skins.
    pub pose_frame: Option<i64>,
}
impl Fields for ExportGlbTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outputPath", &self.output_path);
        out.optional("allowLoss", &self.allow_loss);
        out.optional("blinking", &self.blinking);
        out.optional("clip", &self.clip);
        out.optional("motionPivots", &self.motion_pivots);
        out.optional("overwrite", &self.overwrite);
        out.optional("poseFrame", &self.pose_frame);
    }
}

/// The settings of `Tools::export_obj`.
#[derive(Clone, Copy, Default)]
pub struct ExportObjTool<'a> {
    /// Destination .obj file path.
    pub output_path: &'a str,
    /// Approved losses: lighting, optics, materials, animation, hierarchy or all.
    pub allow_loss: Option<&'a [&'a str]>,
    /// false writes the named object alone. Default true.
    pub children: Option<bool>,
    /// Name or UUID of the object to export, with its children. Default the whole scene.
    pub object: Option<&'a str>,
    /// Default true.
    pub overwrite: Option<bool>,
}
impl Fields for ExportObjTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outputPath", &self.output_path);
        out.optional("allowLoss", &self.allow_loss);
        out.optional("children", &self.children);
        out.optional("object", &self.object);
        out.optional("overwrite", &self.overwrite);
    }
}

/// The settings of `Tools::export_usdz`.
#[derive(Clone, Copy, Default)]
pub struct ExportUsdzTool<'a> {
    /// Destination .usdz file path.
    pub output_path: &'a str,
    /// Approved losses, such as optics, animation or all.
    pub allow_loss: Option<&'a [&'a str]>,
    /// With the active clip (default true).
    pub include_animation: Option<bool>,
    /// Default true.
    pub overwrite: Option<bool>,
}
impl Fields for ExportUsdzTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outputPath", &self.output_path);
        out.optional("allowLoss", &self.allow_loss);
        out.optional("includeAnimation", &self.include_animation);
        out.optional("overwrite", &self.overwrite);
    }
}

/// The settings of `Tools::mesh_boolean`.
#[derive(Clone, Copy, Default)]
pub struct MeshBooleanTool<'a> {
    /// Mesh to change, by name or UUID.
    pub object_a: &'a str,
    /// Second mesh or cutter, by name or UUID.
    pub object_b: &'a str,
    /// Boolean operation to perform. One of: union, difference, intersection.
    pub operation: &'a str,
    /// Delete objectB afterwards (default false).
    pub delete_b: Option<bool>,
}
impl Fields for MeshBooleanTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("objectA", &self.object_a);
        out.field("objectB", &self.object_b);
        out.field("operation", &self.operation);
        out.optional("deleteB", &self.delete_b);
    }
}

/// The settings of `Tools::mesh_bisect`.
#[derive(Clone, Copy, Default)]
pub struct MeshBisectTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Remove geometry on the negative normal side (default false).
    pub clear_inner: Option<bool>,
    /// Remove geometry on the positive normal side (default false).
    pub clear_outer: Option<bool>,
    /// Cap the planar cut cross-section when clearing a half-space (default true).
    pub fill_cap: Option<bool>,
    /// Cutting plane normal \[nx,ny,nz\] (default \[0,1,0\]).
    pub plane_normal: Option<Vector>,
    /// Point on cutting plane \[x,y,z\] (default \[0,0,0\]).
    pub plane_origin: Option<Vector>,
    /// Coordinate space of planeOrigin/planeNormal: 'world' (default) or 'local'. One of: world, local.
    pub space: Option<&'a str>,
}
impl Fields for MeshBisectTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("clearInner", &self.clear_inner);
        out.optional("clearOuter", &self.clear_outer);
        out.optional("fillCap", &self.fill_cap);
        out.optional("planeNormal", &self.plane_normal);
        out.optional("planeOrigin", &self.plane_origin);
        out.optional("space", &self.space);
    }
}

/// The settings of `Tools::mesh_voxel_remesh`.
#[derive(Clone, Copy, Default)]
pub struct MeshVoxelRemeshTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Maximum grid resolution per axis safety cap (default 128, range 16...256).
    pub max_resolution: Option<i64>,
    /// Voxel edge size in meters (default 0.1).
    pub voxel_size: Option<f64>,
}
impl Fields for MeshVoxelRemeshTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("maxResolution", &self.max_resolution);
        out.optional("voxelSize", &self.voxel_size);
    }
}

/// The settings of `Tools::mesh_quad_remesh`.
#[derive(Clone, Copy, Default)]
pub struct MeshQuadRemeshTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// 0 smoothest flow, 1 strongest pull toward curvature (default 0.25).
    pub curvature_alignment: Option<f64>,
    /// 'pure' (default) gives quads only. 'dominant' gives fewer irregular vertices and a few percent triangles. One of: pure, dominant.
    pub faces: Option<&'a str>,
    /// Editable curve object name or UUID to steer nearby edges along its path.
    pub flow_guide: Option<&'a str>,
    /// Clip frame for the transferred skin gap check (-1000000...1000000, default 0).
    pub inspect_frame: Option<i64>,
    /// Use the painted sculpt mask to concentrate faces (0...1, default 0, up to four times the density).
    pub mask_strength: Option<f64>,
    /// Replace the source mesh in place of creating a new object. Refused for skinned meshes, shape keys and multires (default false).
    pub replace: Option<bool>,
    /// Folds steeper than this become edge lines (0...180, default 40, 0 turns it off).
    pub sharp_angle_degrees: Option<f64>,
    /// Local axes to mirror from the positive side, such as 'x' or 'xz'. Default none.
    pub symmetry: Option<&'a str>,
    /// Approximate face count of the whole result (4...2000000, default 5000).
    pub target_faces: Option<i64>,
    /// On a skinned mesh, remesh the rest surface before modifiers and carry skin, shape keys and corrective bends onto the new object (default true). False bakes a static copy.
    pub transfer_rig: Option<bool>,
    /// Resample all UV maps and keep their seams as edge lines (default false).
    pub transfer_uvs: Option<bool>,
}
impl Fields for MeshQuadRemeshTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("curvatureAlignment", &self.curvature_alignment);
        out.optional("faces", &self.faces);
        out.optional("flowGuide", &self.flow_guide);
        out.optional("inspectFrame", &self.inspect_frame);
        out.optional("maskStrength", &self.mask_strength);
        out.optional("replace", &self.replace);
        out.optional("sharpAngleDegrees", &self.sharp_angle_degrees);
        out.optional("symmetry", &self.symmetry);
        out.optional("targetFaces", &self.target_faces);
        out.optional("transferRig", &self.transfer_rig);
        out.optional("transferUVs", &self.transfer_uvs);
    }
}

/// The settings of `Tools::mesh_decimate`.
#[derive(Clone, Copy, Default)]
pub struct MeshDecimateTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Target face retention ratio strictly in (0.01, 1.0), e.g. 0.5 keeps ~50%.
    pub target_ratio: f64,
    /// Preserve open mesh boundary edges during collapse (default true).
    pub preserve_boundaries: Option<bool>,
}
impl Fields for MeshDecimateTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("targetRatio", &self.target_ratio);
        out.optional("preserveBoundaries", &self.preserve_boundaries);
    }
}

/// The settings of `Tools::object_add_curve_sweep`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddCurveSweepTool<'a> {
    /// Ordered 3D path vertices \[\[x,y,z\], ...\] (minimum 2 points).
    pub points: &'a [Vector],
    /// Interpolation, default poly. One of: poly, bezier, nurbs.
    pub basis: Option<&'a str>,
    /// Cap open start/end faces (default true).
    pub cap_ends: Option<bool>,
    /// Close path into a loop (default false).
    pub closed: Option<bool>,
    /// NURBS degree (1–8, less than point count).
    pub degree: Option<i64>,
    /// Keep editable sources in the package (default true). Set false for direct mesh edits.
    pub editable: Option<bool>,
    /// Optional material name or UUID to assign to slot 0.
    pub material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Tube cross-section radius in meters (default 0.1).
    pub radius: Option<f64>,
    /// Samples per span for Bézier or NURBS (1–128).
    pub resolution: Option<i64>,
    /// Optional Euler XYZ rotation \[rx,ry,rz\] in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Optional scale \[sx,sy,sz\] or uniform scalar.
    pub scale: Option<&'a Json>,
    /// Radial profile segments (default 16, min 3).
    pub segments: Option<i64>,
    /// Optional object translation \[x,y,z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddCurveSweepTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("points", &self.points);
        out.optional("basis", &self.basis);
        out.optional("capEnds", &self.cap_ends);
        out.optional("closed", &self.closed);
        out.optional("degree", &self.degree);
        out.optional("editable", &self.editable);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("resolution", &self.resolution);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_lathe`.
#[derive(Clone, Copy)]
pub struct ObjectAddLatheTool<'a> {
    /// 2D profile points \[\[radius, y\], ...\] (minimum 2 points, radius >= 0).
    pub profile: &'a Json,
    /// Cap open ends (default true).
    pub cap_ends: Option<bool>,
    /// Optional material name or UUID to assign to slot 0.
    pub material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Number of rotational segments around +Y (default 32, min 3).
    pub radial_segments: Option<i64>,
    /// Optional Euler XYZ rotation \[rx,ry,rz\] in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Optional scale \[sx,sy,sz\] or uniform scalar.
    pub scale: Option<&'a Json>,
    /// Sweep angle in degrees (default 360 for full closed revolution).
    pub sweep_degrees: Option<f64>,
    /// Optional object translation \[x,y,z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddLatheTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("profile", &self.profile);
        out.optional("capEnds", &self.cap_ends);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("radialSegments", &self.radial_segments);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("sweepDegrees", &self.sweep_degrees);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_3d_text`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAdd3dTextTool<'a> {
    /// Text string to extrude into 3D geometry.
    pub text: &'a str,
    /// Text alignment on the path, default center. One of: start, center, end.
    pub alignment: Option<&'a str>,
    /// Copy the local path of an editable curve by object name or UUID.
    pub baseline_object: Option<&'a str>,
    /// Front/back bevel size in meters (default 0.02).
    pub bevel_size: Option<f64>,
    /// Extrusion thickness along Z in meters (default 0.2).
    pub depth: Option<f64>,
    /// Keep editable sources in the package (default true). Set false for direct mesh edits.
    pub editable: Option<bool>,
    /// PostScript or display font name (default 'Helvetica Neue Bold').
    pub font_name: Option<&'a str>,
    /// Normalized overall text height in meters (default 1.0).
    pub height_meters: Option<f64>,
    /// Optional material name or UUID to assign to slot 0.
    pub material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Offset along the baseline in local meters.
    pub offset_meters: Option<f64>,
    /// Optional Euler XYZ rotation \[rx,ry,rz\] in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Optional scale \[sx,sy,sz\] or uniform scalar.
    pub scale: Option<&'a Json>,
    /// Optional object translation \[x,y,z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAdd3dTextTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("text", &self.text);
        out.optional("alignment", &self.alignment);
        out.optional("baselineObject", &self.baseline_object);
        out.optional("bevelSize", &self.bevel_size);
        out.optional("depth", &self.depth);
        out.optional("editable", &self.editable);
        out.optional("fontName", &self.font_name);
        out.optional("heightMeters", &self.height_meters);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("offsetMeters", &self.offset_meters);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::bake_maps`.
#[derive(Clone, Copy, Default)]
pub struct BakeMapsTool<'a> {
    /// Source high-poly mesh object name or UUID.
    pub high_poly_object: &'a str,
    /// Target low-poly mesh object name or UUID (must have UVs).
    pub low_poly_object: &'a str,
    /// Baked map type. One of: tangentNormal, ambientOcclusion, curvature, height.
    pub map_type: &'a str,
    /// Cosine-hemisphere ray count for ambientOcclusion (default 32).
    pub ao_samples: Option<i64>,
    /// Embed and assign baked PNG to lowPolyObject's slot 0 material (default true for tangentNormal and ambientOcclusion). Curvature and height are data, not a color: by default they join the project's images and the material stays as it is. Pass true to show one as the base color, or false to keep it out of the project.
    pub assign_to_material: Option<bool>,
    /// Ray projection cage offset distance in meters (default 0.15).
    pub cage_distance: Option<f64>,
    /// Texture height in pixels (default 1024, range 16...8192).
    pub height: Option<i64>,
    /// Include inline MCP image content block (default false).
    pub include_base64_image: Option<bool>,
    /// UV seam bleed dilation margin in pixels (default 8).
    pub margin_pixels: Option<i64>,
    /// Optional file path to save the baked PNG on disk.
    pub output_path: Option<&'a str>,
    /// Texture width in pixels (default 1024, range 16...8192).
    pub width: Option<i64>,
}
impl Fields for BakeMapsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("highPolyObject", &self.high_poly_object);
        out.field("lowPolyObject", &self.low_poly_object);
        out.field("mapType", &self.map_type);
        out.optional("aoSamples", &self.ao_samples);
        out.optional("assignToMaterial", &self.assign_to_material);
        out.optional("cageDistance", &self.cage_distance);
        out.optional("height", &self.height);
        out.optional("includeBase64Image", &self.include_base64_image);
        out.optional("marginPixels", &self.margin_pixels);
        out.optional("outputPath", &self.output_path);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::material_ray_portal`.
#[derive(Clone, Copy, Default)]
pub struct MaterialRayPortalTool<'a> {
    /// Material name or UUID.
    pub material: &'a str,
    /// Exit direction XYZ. Defaults to zero to keep the incoming ray.
    pub direction: Option<&'a [f64]>,
    /// World offset XYZ. Defaults to zero.
    pub offset: Option<&'a [f64]>,
    /// Explicitly replace a different shader graph.
    pub replace: Option<bool>,
    /// Hit multiplier XYZ. Defaults to ones. Use zeros for a fixed exit.
    pub scale: Option<&'a [f64]>,
    /// Linear RGB. Defaults to white.
    pub tint: Option<&'a [f64]>,
}
impl Fields for MaterialRayPortalTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("material", &self.material);
        out.optional("direction", &self.direction);
        out.optional("offset", &self.offset);
        out.optional("replace", &self.replace);
        out.optional("scale", &self.scale);
        out.optional("tint", &self.tint);
    }
}

/// The settings of `Tools::scene_shader_aovs`.
#[derive(Clone, Copy, Default)]
pub struct SceneShaderAovsTool<'a> {
    /// Up to four shader passes.
    pub outputs: Option<&'a Json>,
}
impl Fields for SceneShaderAovsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("outputs", &self.outputs);
    }
}

/// The settings of `Tools::rig_create_skeleton`.
#[derive(Clone, Copy, Default)]
pub struct RigCreateSkeletonTool<'a> {
    /// Explicit ordered joint chain (parent before child).
    pub joints: Option<&'a Json>,
    /// Lower bone length in meters for 'twoBone' preset (default 1.0).
    pub lower_length: Option<f64>,
    /// Optional armature name (default 'ArmRig' for twoBone or 'Armature').
    pub name: Option<&'a str>,
    /// Root joint world origin \[x,y,z\] in meters (default \[0,0,0\]).
    pub origin: Option<Vector>,
    /// Skeleton preset ('twoBone' when joints omitted, or 'custom'). One of: twoBone, custom.
    pub preset: Option<&'a str>,
    /// Upper bone length in meters for 'twoBone' preset (default 1.0).
    pub upper_length: Option<f64>,
}
impl Fields for RigCreateSkeletonTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("joints", &self.joints);
        out.optional("lowerLength", &self.lower_length);
        out.optional("name", &self.name);
        out.optional("origin", &self.origin);
        out.optional("preset", &self.preset);
        out.optional("upperLength", &self.upper_length);
    }
}

/// The settings of `Tools::rig_extrude_bone`.
#[derive(Clone, Copy, Default)]
pub struct RigExtrudeBoneTool<'a> {
    /// Tail offset from the endpoint in armature rest coordinates, meters.
    pub delta: Vector,
    /// Selected endpoint One of: head, tail.
    pub endpoint: &'a str,
    /// Selected source bone name or UUID.
    pub joint: &'a str,
    /// Armature name or UUID.
    pub skeleton: &'a str,
    /// Optional unique name. Omit to auto-number.
    pub name: Option<&'a str>,
    /// Additional twist around the new local Y axis, default 0.
    pub roll_degrees: Option<f64>,
}
impl Fields for RigExtrudeBoneTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("delta", &self.delta);
        out.field("endpoint", &self.endpoint);
        out.field("joint", &self.joint);
        out.field("skeleton", &self.skeleton);
        out.optional("name", &self.name);
        out.optional("rollDegrees", &self.roll_degrees);
    }
}

/// The settings of `Tools::rig_bind_automatic_weights`.
#[derive(Clone, Copy, Default)]
pub struct RigBindAutomaticWeightsTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Target skeleton name or UUID.
    pub skeleton: &'a str,
    /// Use volume-preserving Dual-Quaternion Skinning (DQS) instead of Linear Blend Skinning (LBS) (default false).
    pub use_dual_quaternion: Option<bool>,
}
impl Fields for RigBindAutomaticWeightsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("skeleton", &self.skeleton);
        out.optional("useDualQuaternion", &self.use_dual_quaternion);
    }
}

/// The settings of `Tools::rig_pose_joint`.
#[derive(Clone, Copy, Default)]
pub struct RigPoseJointTool<'a> {
    /// Joint name or UUID.
    pub joint: &'a str,
    /// Skeleton name or UUID.
    pub skeleton: &'a str,
    /// Reset unspecified transform components to rest pose before applying overrides (default false).
    pub reset_to_rest: Option<bool>,
    /// Local joint Euler XYZ rotation \[rx,ry,rz\] in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Optional local joint scale \[sx,sy,sz\] or uniform scalar.
    pub scale: Option<&'a Json>,
    /// Local joint translation \[x,y,z\] in meters.
    pub translation: Option<Vector>,
}
impl Fields for RigPoseJointTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("joint", &self.joint);
        out.field("skeleton", &self.skeleton);
        out.optional("resetToRest", &self.reset_to_rest);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::rig_add_ik`.
#[derive(Clone, Copy, Default)]
pub struct RigAddIkTool<'a> {
    /// End-effector joint name or UUID.
    pub end_effector_joint: &'a str,
    /// Skeleton name or UUID.
    pub skeleton: &'a str,
    /// Number of bones in the IK chain (2 = analytic 2-bone IK, >= 3 = FABRIK; default 2).
    pub chain_length: Option<i64>,
    /// Maximum FABRIK iterations for chains >= 3 (default 12).
    pub max_iterations: Option<i64>,
    /// Optional IK constraint name.
    pub name: Option<&'a str>,
    /// Optional pole vector target position \[x,y,z\] controlling elbow/knee bend plane.
    pub pole_position: Option<Vector>,
    /// Optional scene object name or UUID to follow as IK target.
    pub target_object: Option<&'a str>,
    /// World-space IK target position \[x,y,z\].
    pub target_position: Option<Vector>,
    /// With 'targetObject': the foot turns along with that object, so that heel and toes stay on a slope. It stands flat as the object is turned at the first frame, not counting the slope below it. Left out, an existing constraint keeps its setting. Default false.
    pub tilts_with_target: Option<bool>,
    /// IK blend weight in \[0, 1\] (default 1.0).
    pub weight: Option<f64>,
}
impl Fields for RigAddIkTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("endEffectorJoint", &self.end_effector_joint);
        out.field("skeleton", &self.skeleton);
        out.optional("chainLength", &self.chain_length);
        out.optional("maxIterations", &self.max_iterations);
        out.optional("name", &self.name);
        out.optional("polePosition", &self.pole_position);
        out.optional("targetObject", &self.target_object);
        out.optional("targetPosition", &self.target_position);
        out.optional("tiltsWithTarget", &self.tilts_with_target);
        out.optional("weight", &self.weight);
    }
}

/// The settings of `Tools::shape_key_add`.
#[derive(Clone, Copy, Default)]
pub struct ShapeKeyAddTool<'a> {
    /// Shape key name (e.g. 'Smile', 'Inflate', 'Taper').
    pub name: &'a str,
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Optional ergonomic smooth-normal outward inflation distance in meters.
    pub inflate_amount: Option<f64>,
    /// Optional ergonomic uniform translation delta \[dx,dy,dz\] in meters.
    pub offset_delta: Option<Vector>,
    /// Optional ergonomic scale morph \[sx,sy,sz\] or uniform scalar around mesh bounds center (e.g. \[1.3, 0.8, 1.3\]).
    pub scale_delta: Option<&'a Json>,
    /// Optional ergonomic vertical Y-taper factor narrowing top X/Z (e.g. 0.5 narrows top by 50%).
    pub taper_amount: Option<f64>,
    /// Optional explicit per-vertex deltas: map {"\<vertexID>": \[dx,dy,dz\]} or array \[{"vertexID": 1, "delta": \[dx,dy,dz\]}\].
    pub vertex_deltas: Option<&'a Json>,
    /// Initial blend weight in \[0, 1\] (default 0.0).
    pub weight: Option<f64>,
}
impl Fields for ShapeKeyAddTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("name", &self.name);
        out.field("object", &self.object);
        out.optional("inflateAmount", &self.inflate_amount);
        out.optional("offsetDelta", &self.offset_delta);
        out.optional("scaleDelta", &self.scale_delta);
        out.optional("taperAmount", &self.taper_amount);
        out.optional("vertexDeltas", &self.vertex_deltas);
        out.optional("weight", &self.weight);
    }
}

/// The settings of `Tools::shape_key_set_weight`.
#[derive(Clone, Copy, Default)]
pub struct ShapeKeySetWeightTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Shape key name or UUID.
    pub shape_key: &'a str,
    /// Weight inside the range of the key.
    pub weight: f64,
}
impl Fields for ShapeKeySetWeightTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("shapeKey", &self.shape_key);
        out.field("weight", &self.weight);
    }
}

/// The settings of `Tools::geo_nodes_create_scatter`.
#[derive(Clone, Copy, Default)]
pub struct GeoNodesCreateScatterTool<'a> {
    /// Target mesh object name or UUID.
    pub object: &'a str,
    /// Number of points/instances to scatter across mesh faces (default 24, range 1...10000).
    pub count: Option<i64>,
    /// Primitive shape to instance at each scattered point (default 'cone'). One of: cone, cube, sphere, cylinder.
    pub instance_kind: Option<&'a str>,
    /// Maximum uniform instance scale (>= minScale, default 0.35).
    pub max_scale: Option<f64>,
    /// Minimum uniform instance scale (> 0, default 0.15).
    pub min_scale: Option<f64>,
    /// Deterministic PRNG seed for point distribution and instance variation (default 421).
    pub seed: Option<i64>,
}
impl Fields for GeoNodesCreateScatterTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("count", &self.count);
        out.optional("instanceKind", &self.instance_kind);
        out.optional("maxScale", &self.max_scale);
        out.optional("minScale", &self.min_scale);
        out.optional("seed", &self.seed);
    }
}

/// The settings of `Tools::geo_nodes_create_noise_displace`.
#[derive(Clone, Copy, Default)]
pub struct GeoNodesCreateNoiseDisplaceTool<'a> {
    /// Target mesh object name or UUID.
    pub object: &'a str,
    /// Surface displacement amplitude in meters (default 0.25).
    pub amplitude: Option<f64>,
    /// Fractal octave detail level (1...8, default 3).
    pub detail: Option<i64>,
    /// Noise frequency scale (> 0, default 1.5).
    pub scale: Option<f64>,
    /// Deterministic PRNG seed for 3D noise (default 42).
    pub seed: Option<i64>,
}
impl Fields for GeoNodesCreateNoiseDisplaceTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("amplitude", &self.amplitude);
        out.optional("detail", &self.detail);
        out.optional("scale", &self.scale);
        out.optional("seed", &self.seed);
    }
}

/// The settings of `Tools::geo_nodes_clear`.
#[derive(Clone, Copy, Default)]
pub struct GeoNodesClearTool<'a> {
    /// Mesh object name or UUID.
    pub object: &'a str,
    /// Also remove keys and drivers of the graph's values. Without it a keyed graph is not removed.
    pub remove_keys: Option<bool>,
}
impl Fields for GeoNodesClearTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("removeKeys", &self.remove_keys);
    }
}

/// The settings of `Tools::shader_nodes_create_preset`.
#[derive(Clone, Copy, Default)]
pub struct ShaderNodesCreatePresetTool<'a> {
    /// Procedural shader graph preset. One of: marble, voronoi, wood, brushedMetal, checker.
    pub preset: &'a str,
    /// Optional existing material name or UUID to update (or new material name if not a UUID).
    pub material: Option<&'a str>,
    /// Optional material name when creating a new material.
    pub name: Option<&'a str>,
    /// Optional mesh object name or UUID to assign this material to.
    pub object: Option<&'a str>,
    /// Square texture bake resolution in pixels (16...2048, default 256).
    pub resolution: Option<i64>,
    /// Material slot index when assigning to 'object' (default 0).
    pub slot: Option<i64>,
}
impl Fields for ShaderNodesCreatePresetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("preset", &self.preset);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("object", &self.object);
        out.optional("resolution", &self.resolution);
        out.optional("slot", &self.slot);
    }
}

/// The settings of `Tools::node_graph_validate`.
#[derive(Clone, Copy, Default)]
pub struct NodeGraphValidateTool<'a> {
    pub graph: Option<&'a Json>,
    /// Top-level custom graph links array (alternative to 'graph.links').
    pub links: Option<&'a Json>,
    /// Optional material name or UUID whose shaderGraph should be validated.
    pub material: Option<&'a str>,
    /// Top-level custom graph nodes array (alternative to 'graph.nodes').
    pub nodes: Option<&'a Json>,
    /// Optional mesh object name or UUID whose geometryGraph should be validated.
    pub object: Option<&'a str>,
}
impl Fields for NodeGraphValidateTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("graph", &self.graph);
        out.optional("links", &self.links);
        out.optional("material", &self.material);
        out.optional("nodes", &self.nodes);
        out.optional("object", &self.object);
    }
}

/// The settings of `Tools::shader_nodes_inspect_msl`.
#[derive(Clone, Copy, Default)]
pub struct ShaderNodesInspectMslTool<'a> {
    /// Material name or UUID with an attached shaderGraph.
    pub material: &'a str,
}
impl Fields for ShaderNodesInspectMslTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("material", &self.material);
    }
}

/// The settings of `Tools::add_area_light`.
#[derive(Clone, Copy, Default)]
pub struct AddAreaLightTool<'a> {
    /// Whether the area light casts soft shadows (default true).
    pub casts_shadows: Option<bool>,
    /// Linear RGB color \[r, g, b\] (default \[1, 0.98, 0.95\]).
    pub color: Option<Vector>,
    /// Emitter height in meters (default 1.5).
    pub height: Option<f64>,
    /// Light intensity (default 18.0).
    pub intensity: Option<f64>,
    /// Optional light name (default 'Area Softbox').
    pub name: Option<&'a str>,
    /// World position \[x, y, z\] in meters.
    pub position: Option<Vector>,
    /// Optional finite falloff range in meters.
    pub range: Option<f64>,
    /// World point \[x, y, z\] the softbox aims at (default \[0, 0, 0\]).
    pub target: Option<Vector>,
    /// Emitter width in meters (default 2.0).
    pub width: Option<f64>,
}
impl Fields for AddAreaLightTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("castsShadows", &self.casts_shadows);
        out.optional("color", &self.color);
        out.optional("height", &self.height);
        out.optional("intensity", &self.intensity);
        out.optional("name", &self.name);
        out.optional("position", &self.position);
        out.optional("range", &self.range);
        out.optional("target", &self.target);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::configure_post_process`.
#[derive(Clone, Copy, Default)]
pub struct ConfigurePostProcessTool<'a> {
    /// Panavision horizontal anamorphic streak glare strength \[0..1\] (default 0.0).
    pub anamorphic_glare: Option<f64>,
    /// Enable linear HDR physically-based bloom.
    pub bloom_enabled: Option<bool>,
    /// Bloom blend strength \[0..2\].
    pub bloom_intensity: Option<f64>,
    /// How far the glow reaches, as a share of the picture height \[0..0.5\]. 0 is a narrow glow, 0.1 a soft halo around a lantern.
    pub bloom_spread: Option<f64>,
    /// Linear HDR luminance threshold for bloom \[0.1..10\].
    pub bloom_threshold: Option<f64>,
    /// Radial edge lateral chromatic aberration strength \[0..1\] (default 0.0).
    pub chromatic_aberration: Option<f64>,
    /// V5.1–V6.0 Cinema Color Grading Look LUT applied in real-time & Path Tracer resolve (default 'neutral'). One of: neutral, kodak2383, bleachBypass, cyberNoir, vintageSepia, fujiVelvia, moonlightTeal, goldenHour, storybook.
    pub color_look: Option<&'a str>,
    /// Optional camera exposure compensation in EV stops \[-6..6\].
    pub exposure_stops: Option<f64>,
    /// Subtle 35mm photographic emulsion luminance grain \[0..1\] (default 0.0).
    pub film_grain: Option<f64>,
    /// Enable FXAA 3.11 post-tonemap edge anti-aliasing.
    pub fxaa_enabled: Option<bool>,
    /// Optional quick preset: 'cinema' (enables SSAO + HDR Bloom + FXAA + subtle vignette) or 'off' (disables all post-FX).
    pub preset: Option<&'a str>,
    /// Physically right reflections in final pictures. New scenes have it on.
    pub realistic_surfaces: Option<bool>,
    /// Enable real-time depth-based Screen-Space Ambient Occlusion.
    pub ssao_enabled: Option<bool>,
    /// SSAO strength \[0..2\].
    pub ssao_intensity: Option<f64>,
    /// SSAO world-space hemisphere radius in meters \[0.05..4\].
    pub ssao_radius: Option<f64>,
    /// Darkened corners take only light of the surroundings, so that sun, lamps and glow stay bright (on in new scenes). Off darkens all light alike, as projects saved earlier with the effect on do.
    pub ssao_surroundings_only: Option<bool>,
    /// View transform / filmic tone mapper (default 'aces'). One of: aces, agx, neutral.
    pub tone_mapper: Option<&'a str>,
    /// Subtle radial studio vignette \[0..1\].
    pub vignette_intensity: Option<f64>,
}
impl Fields for ConfigurePostProcessTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("anamorphicGlare", &self.anamorphic_glare);
        out.optional("bloomEnabled", &self.bloom_enabled);
        out.optional("bloomIntensity", &self.bloom_intensity);
        out.optional("bloomSpread", &self.bloom_spread);
        out.optional("bloomThreshold", &self.bloom_threshold);
        out.optional("chromaticAberration", &self.chromatic_aberration);
        out.optional("colorLook", &self.color_look);
        out.optional("exposureStops", &self.exposure_stops);
        out.optional("filmGrain", &self.film_grain);
        out.optional("fxaaEnabled", &self.fxaa_enabled);
        out.optional("preset", &self.preset);
        out.optional("realisticSurfaces", &self.realistic_surfaces);
        out.optional("ssaoEnabled", &self.ssao_enabled);
        out.optional("ssaoIntensity", &self.ssao_intensity);
        out.optional("ssaoRadius", &self.ssao_radius);
        out.optional("ssaoSurroundingsOnly", &self.ssao_surroundings_only);
        out.optional("toneMapper", &self.tone_mapper);
        out.optional("vignetteIntensity", &self.vignette_intensity);
    }
}

/// The settings of `Tools::mesh_auto_repair`.
#[derive(Clone, Copy, Default)]
pub struct MeshAutoRepairTool<'a> {
    /// Mesh object name or UUID to repair.
    pub object: &'a str,
    /// Whether to cap open boundary loops (default true).
    pub fill_holes: Option<bool>,
    /// Maximum boundary loop edge count to cap (default 32).
    pub max_hole_edges: Option<i64>,
    /// Whether to orient consistent outward normals (default true).
    pub recalculate_normals: Option<bool>,
    /// Vertex welding distance tolerance in meters (default 0.00001).
    pub weld_tolerance: Option<f64>,
}
impl Fields for MeshAutoRepairTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("fillHoles", &self.fill_holes);
        out.optional("maxHoleEdges", &self.max_hole_edges);
        out.optional("recalculateNormals", &self.recalculate_normals);
        out.optional("weldTolerance", &self.weld_tolerance);
    }
}

/// The settings of `Tools::rig_paint_weights`.
#[derive(Clone, Copy, Default)]
pub struct RigPaintWeightsTool<'a> {
    /// World-space 3D brush center \[x, y, z\] in meters.
    pub center: Vector,
    /// Joint name or 0-based joint index string (e.g. 'Lower' or '1').
    pub joint: &'a str,
    /// Skinned mesh object name or UUID.
    pub object: &'a str,
    /// Weight paint brush mode. One of: add, subtract, smooth, set.
    pub mode: Option<&'a str>,
    /// Spherical brush radius in meters (default 0.5).
    pub radius: Option<f64>,
    /// Brush strength in \[0, 1\] (default 0.8).
    pub strength: Option<f64>,
}
impl Fields for RigPaintWeightsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("center", &self.center);
        out.field("joint", &self.joint);
        out.field("object", &self.object);
        out.optional("mode", &self.mode);
        out.optional("radius", &self.radius);
        out.optional("strength", &self.strength);
    }
}

/// The settings of `Tools::physics_simulate_rigid_bodies`.
#[derive(Clone, Copy, Default)]
pub struct PhysicsSimulateRigidBodiesTool<'a> {
    /// Name of the baked animation clip (default 'PhysicsSim').
    pub clip_name: Option<&'a str>,
    /// Clip frame rate (default 24).
    pub fps: Option<i64>,
    /// Number of frames to simulate & bake (default 60).
    pub frame_count: Option<i64>,
    /// Coulomb surface friction in \[0, 1\] (default 0.55).
    pub friction: Option<f64>,
    /// Gravity vector \[x, y, z\] in m/s² (default \[0, -9.81, 0\]).
    pub gravity: Option<Vector>,
    /// Ground collision plane Y height in meters (default 0.0).
    pub ground_y: Option<f64>,
    /// Optional array of mesh object names or UUIDs (defaults to all visible mesh objects).
    pub objects: Option<&'a [&'a str]>,
    /// Bounciness in \[0, 1\] (default 0.35).
    pub restitution: Option<f64>,
    /// Optional object names or UUIDs that remain fixed colliders.
    pub static_objects: Option<&'a [&'a str]>,
}
impl Fields for PhysicsSimulateRigidBodiesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("clipName", &self.clip_name);
        out.optional("fps", &self.fps);
        out.optional("frameCount", &self.frame_count);
        out.optional("friction", &self.friction);
        out.optional("gravity", &self.gravity);
        out.optional("groundY", &self.ground_y);
        out.optional("objects", &self.objects);
        out.optional("restitution", &self.restitution);
        out.optional("staticObjects", &self.static_objects);
    }
}

/// The settings of `Tools::physics_simulate_cloth`.
#[derive(Clone, Copy, Default)]
pub struct PhysicsSimulateClothTool<'a> {
    /// Mesh object name or UUID to drape as cloth.
    pub object: &'a str,
    /// Gravity vector \[x, y, z\] in m/s² (default \[0, -9.81, 0\]).
    pub gravity: Option<Vector>,
    /// Optional ground plane Y height in meters (default 0.0).
    pub ground_y: Option<f64>,
    /// Fraction \[0, 0.5\] of top-Y vertices to pin automatically (default 0.05).
    pub pin_top_fraction: Option<f64>,
    /// Simulation substeps (default 90).
    pub steps: Option<i64>,
    /// Cloth structural stiffness in \[0.05, 1.0\] (default 0.92).
    pub stiffness: Option<f64>,
    /// Wind acceleration vector \[x, y, z\] in m/s² (default \[0, 0, 0\]).
    pub wind: Option<Vector>,
}
impl Fields for PhysicsSimulateClothTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("gravity", &self.gravity);
        out.optional("groundY", &self.ground_y);
        out.optional("pinTopFraction", &self.pin_top_fraction);
        out.optional("steps", &self.steps);
        out.optional("stiffness", &self.stiffness);
        out.optional("wind", &self.wind);
    }
}

/// The settings of `Tools::import_usdz`.
#[derive(Clone, Copy, Default)]
pub struct ImportUsdzTool<'a> {
    /// Path to a .usdz, .usda, .usdc or .usd file on disk.
    pub path: &'a str,
    /// If true, replaces the current document (default true). If false, adds to the scene in one undo step.
    pub replace_scene: Option<bool>,
    /// Directory that linked layers and images may be read from. A .usdz file does not need it.
    pub root: Option<&'a str>,
    /// Leave out skeletons, blend shapes and all motion (default false).
    pub static_only: Option<bool>,
}
impl Fields for ImportUsdzTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("path", &self.path);
        out.optional("replaceScene", &self.replace_scene);
        out.optional("root", &self.root);
        out.optional("staticOnly", &self.static_only);
    }
}

/// The settings of `Tools::import_fbx`.
#[derive(Clone, Copy, Default)]
pub struct ImportFbxTool<'a> {
    /// Path to an .fbx file on disk.
    pub path: &'a str,
    /// Replace the current document instead of adding to it (default false).
    pub replace_scene: Option<bool>,
    /// Directory that linked images may be read from. Without it only embedded images are used.
    pub root: Option<&'a str>,
    /// Leave out skeletons, shape keys and clips (default false).
    pub static_only: Option<bool>,
}
impl Fields for ImportFbxTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("path", &self.path);
        out.optional("replaceScene", &self.replace_scene);
        out.optional("root", &self.root);
        out.optional("staticOnly", &self.static_only);
    }
}

/// The settings of `Tools::deliver_asset_package`.
#[derive(Clone, Copy, Default)]
pub struct DeliverAssetPackageTool<'a> {
    /// Destination directory path where the delivery package files will be written.
    pub output_directory: &'a str,
    /// Approved conversion losses. Review before passing all.
    pub allow_loss: Option<&'a [&'a str]>,
    /// Base filename stem for exported artifacts (defaults to document name).
    pub asset_name: Option<&'a str>,
    /// Include inline PNG preview image block in the MCP response (default true).
    pub include_base64_preview: Option<bool>,
    /// Square resolution of the 2x2 multiview preview contact sheet (default 512).
    pub preview_size: Option<i64>,
}
impl Fields for DeliverAssetPackageTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outputDirectory", &self.output_directory);
        out.optional("allowLoss", &self.allow_loss);
        out.optional("assetName", &self.asset_name);
        out.optional("includeBase64Preview", &self.include_base64_preview);
        out.optional("previewSize", &self.preview_size);
    }
}

/// The settings of `Tools::object_add_rounded_box`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddRoundedBoxTool<'a> {
    /// Meters (default 0.22).
    pub bevel_radius: Option<f64>,
    /// Along Z in meters (default 1.6).
    pub depth: Option<f64>,
    /// Along Y in meters (default 1.2).
    pub height: Option<f64>,
    /// Material name or UUID.
    pub material: Option<&'a str>,
    /// Object name (default 'RoundedBox').
    pub name: Option<&'a str>,
    /// Euler XYZ \[rx,ry,rz\].
    pub rotation_degrees: Option<Vector>,
    /// \[sx,sy,sz\].
    pub scale: Option<Vector>,
    /// Segments across each rounded edge, 1 to 6 (default 3).
    pub segments: Option<i64>,
    /// \[x,y,z\] in meters.
    pub translation: Option<Vector>,
    /// Along X in meters (default 2).
    pub width: Option<f64>,
}
impl Fields for ObjectAddRoundedBoxTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bevelRadius", &self.bevel_radius);
        out.optional("depth", &self.depth);
        out.optional("height", &self.height);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_gear`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddGearTool<'a> {
    /// Center shaft hole radius in meters; 0 for solid hub (default 0.25).
    pub bore_radius: Option<f64>,
    /// Root radius in meters (default 0.78).
    pub inner_radius: Option<f64>,
    /// Optional material name or UUID to assign.
    pub material: Option<&'a str>,
    /// Optional object name (default 'Gear').
    pub name: Option<&'a str>,
    /// Outer tip radius in meters (default 1.0).
    pub outer_radius: Option<f64>,
    /// Euler XYZ rotation \[rx, ry, rz\] in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[sx, sy, sz\].
    pub scale: Option<Vector>,
    /// Number of gear teeth 6..64 (default 16).
    pub teeth: Option<i64>,
    /// Gear axial thickness in meters (default 0.28).
    pub thickness: Option<f64>,
    /// World translation \[x, y, z\] in meters.
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddGearTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("boreRadius", &self.bore_radius);
        out.optional("innerRadius", &self.inner_radius);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("outerRadius", &self.outer_radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("teeth", &self.teeth);
        out.optional("thickness", &self.thickness);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_helix`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddHelixTool<'a> {
    /// Optional material name or UUID to assign.
    pub material: Option<&'a str>,
    /// Optional object name (default 'HelixSpring').
    pub name: Option<&'a str>,
    /// Vertical pitch per turn in meters (default 0.45).
    pub pitch: Option<f64>,
    /// Wire radial segments 6..32 (default 12).
    pub profile_segments: Option<i64>,
    /// Coil radius in meters (default 0.65).
    pub radius: Option<f64>,
    /// Euler XYZ rotation \[rx, ry, rz\] in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[sx, sy, sz\].
    pub scale: Option<Vector>,
    /// Path segments per turn 8..48 (default 24).
    pub steps_per_turn: Option<i64>,
    /// World translation \[x, y, z\] in meters.
    pub translation: Option<Vector>,
    /// Number of full turns 0.5..20 (default 4.0).
    pub turns: Option<f64>,
    /// Wire cross-section radius in meters (default 0.08).
    pub wire_radius: Option<f64>,
}
impl Fields for ObjectAddHelixTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("pitch", &self.pitch);
        out.optional("profileSegments", &self.profile_segments);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stepsPerTurn", &self.steps_per_turn);
        out.optional("translation", &self.translation);
        out.optional("turns", &self.turns);
        out.optional("wireRadius", &self.wire_radius);
    }
}

/// The settings of `Tools::studio_stage_scene`.
#[derive(Clone, Copy, Default)]
pub struct StudioStageSceneTool<'a> {
    /// Show seamless curved cyclorama infinity backdrop (default true).
    pub include_cyclorama: Option<bool>,
    /// Left eye focus object name or UUID. Use the iris origin.
    pub left_eye: Option<&'a str>,
    /// Exclude other visible lights from portrait renders. Defaults to false.
    pub mute_other_lights: Option<bool>,
    /// Right eye focus object name or UUID. Use the iris origin.
    pub right_eye: Option<&'a str>,
    /// Lighting preset. Defaults to brightProduct. One of: brightProduct, darkDramatic, warmGallery, portraitNeutral, portraitRim.
    pub style: Option<&'a str>,
    /// Portrait head mesh name or UUID. Local +Y is up and +Z faces forward.
    pub subject: Option<&'a str>,
    /// Portrait view. Defaults to threeQuarter. One of: front, threeQuarter, profile.
    pub view: Option<&'a str>,
}
impl Fields for StudioStageSceneTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("includeCyclorama", &self.include_cyclorama);
        out.optional("leftEye", &self.left_eye);
        out.optional("muteOtherLights", &self.mute_other_lights);
        out.optional("rightEye", &self.right_eye);
        out.optional("style", &self.style);
        out.optional("subject", &self.subject);
        out.optional("view", &self.view);
    }
}

/// The settings of `Tools::animation_create_turntable`.
#[derive(Clone, Copy, Default)]
pub struct AnimationCreateTurntableTool<'a> {
    /// Animation clip name (default 'Turntable360').
    pub clip_name: Option<&'a str>,
    /// Camera orbit elevation angle in degrees (default 18).
    pub elevation_degrees: Option<f64>,
    /// Orbital camera focal length in mm (default 50).
    pub focal_length_mm: Option<f64>,
    /// Clip frame rate (default 24).
    pub fps: Option<i64>,
    /// Total loop frames 12..600 (default 72).
    pub frame_count: Option<i64>,
    /// Turntable mode (default 'orbitCamera'). One of: orbitCamera, spinObject.
    pub mode: Option<&'a str>,
    /// Target mesh object name or UUID when mode is 'spinObject'.
    pub object: Option<&'a str>,
}
impl Fields for AnimationCreateTurntableTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("clipName", &self.clip_name);
        out.optional("elevationDegrees", &self.elevation_degrees);
        out.optional("focalLengthMM", &self.focal_length_mm);
        out.optional("fps", &self.fps);
        out.optional("frameCount", &self.frame_count);
        out.optional("mode", &self.mode);
        out.optional("object", &self.object);
    }
}

/// The settings of `Tools::uv_smart_unwrap`.
#[derive(Clone, Copy, Default)]
pub struct UVSmartUnwrapTool<'a> {
    /// Mesh object name or UUID to unwrap.
    pub object: &'a str,
    /// Dihedral angle threshold in degrees for automatic seam marking (default 45).
    pub angle_threshold_degrees: Option<f64>,
    /// Replace any existing seam flags before auto-seam detection (default true).
    pub clear_existing_seams: Option<bool>,
    /// Normalize uniform texel density across all islands before packing (default true).
    pub equalize_texel_density: Option<bool>,
    /// Island gutter padding in pixels (default 4).
    pub padding_pixels: Option<i64>,
    /// Target texel density in px/m (default 512).
    pub target_texels_per_meter: Option<f64>,
    /// Target texture resolution in pixels (default 2048).
    pub texture_size: Option<i64>,
}
impl Fields for UVSmartUnwrapTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("angleThresholdDegrees", &self.angle_threshold_degrees);
        out.optional("clearExistingSeams", &self.clear_existing_seams);
        out.optional("equalizeTexelDensity", &self.equalize_texel_density);
        out.optional("paddingPixels", &self.padding_pixels);
        out.optional("targetTexelsPerMeter", &self.target_texels_per_meter);
        out.optional("textureSize", &self.texture_size);
    }
}

/// The settings of `Tools::object_add_fluted_column`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddFlutedColumnTool<'a> {
    /// Number of vertical flutes 8..36 (default 20).
    pub flute_count: Option<i64>,
    /// Flute carve depth in meters (default 0.022).
    pub flute_depth: Option<f64>,
    /// Total column height in meters (default 3.2).
    pub height: Option<f64>,
    /// Optional material name or UUID to assign.
    pub material: Option<&'a str>,
    /// Optional object name (default 'FlutedColumn').
    pub name: Option<&'a str>,
    /// Column shaft radius in meters (default 0.28).
    pub radius: Option<f64>,
    /// Euler XYZ rotation \[rx, ry, rz\] in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[sx, sy, sz\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\] in meters.
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddFlutedColumnTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("fluteCount", &self.flute_count);
        out.optional("fluteDepth", &self.flute_depth);
        out.optional("height", &self.height);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_spiral_staircase`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddSpiralStaircaseTool<'a> {
    /// Include outer balusters and swept spiral handrail (default true).
    pub include_handrail: Option<bool>,
    /// Central column radius in meters (default 0.24).
    pub inner_radius: Option<f64>,
    /// Optional material name or UUID to assign.
    pub material: Option<&'a str>,
    /// Optional object name (default 'SpiralStaircase').
    pub name: Option<&'a str>,
    /// Outer stair radius in meters (default 1.35).
    pub outer_radius: Option<f64>,
    /// Euler XYZ rotation \[rx, ry, rz\] in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[sx, sy, sz\].
    pub scale: Option<Vector>,
    /// Number of steps 4..64 (default 16).
    pub step_count: Option<i64>,
    /// Total vertical rise in meters (default 3.2).
    pub total_height: Option<f64>,
    /// Number of helical turns 0.25..4.0 (default 1.0).
    pub total_turns: Option<f64>,
    /// World translation \[x, y, z\] in meters.
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddSpiralStaircaseTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("includeHandrail", &self.include_handrail);
        out.optional("innerRadius", &self.inner_radius);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("outerRadius", &self.outer_radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stepCount", &self.step_count);
        out.optional("totalHeight", &self.total_height);
        out.optional("totalTurns", &self.total_turns);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_procedural_tree`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddProceduralTreeTool<'a> {
    /// Optional bark material name or UUID (slot 0).
    pub bark_material: Option<&'a str>,
    /// Recursive branching levels 1..3 (default 2).
    pub branch_depth: Option<i64>,
    /// Optional foliage material name or UUID (slot 1).
    pub foliage_material: Option<&'a str>,
    /// Approximate tree height in meters (default 3.6).
    pub height: Option<f64>,
    /// Optional object name (default 'ProceduralTree').
    pub name: Option<&'a str>,
    /// Euler XYZ rotation \[rx, ry, rz\] in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[sx, sy, sz\].
    pub scale: Option<Vector>,
    /// Deterministic PRNG seed (default 421).
    pub seed: Option<i64>,
    /// World translation \[x, y, z\] in meters.
    pub translation: Option<Vector>,
    /// Base trunk radius in meters (default 0.16).
    pub trunk_radius: Option<f64>,
}
impl Fields for ObjectAddProceduralTreeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("barkMaterial", &self.bark_material);
        out.optional("branchDepth", &self.branch_depth);
        out.optional("foliageMaterial", &self.foliage_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("seed", &self.seed);
        out.optional("translation", &self.translation);
        out.optional("trunkRadius", &self.trunk_radius);
    }
}

/// The settings of `Tools::object_add_terrain`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddTerrainTool<'a> {
    /// Terrain depth along Z in meters (default 14.0).
    pub depth: Option<f64>,
    /// Peak elevation in meters (default 3.2).
    pub max_height: Option<f64>,
    /// Optional object name (default 'Terrain').
    pub name: Option<&'a str>,
    /// Grid resolution per axis 8..160 (default 64).
    pub resolution: Option<i64>,
    /// Optional cliff/rock material name or UUID (slot 1).
    pub rock_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Deterministic PRNG seed (default 421).
    pub seed: Option<i64>,
    /// Add architectural diorama side skirts (default true).
    pub skirt_base: Option<bool>,
    /// Optional snow/summit material name or UUID (slot 2).
    pub snow_material: Option<&'a str>,
    /// Terrain preset style (default 'alpinePeaks'). One of: alpinePeaks, canyonMesa, rollingHills, volcanicCrater.
    pub style: Option<&'a str>,
    /// World translation \[x, y, z\] in meters.
    pub translation: Option<Vector>,
    /// Optional valley material name or UUID (slot 0).
    pub valley_material: Option<&'a str>,
    /// Terrain width along X in meters (default 14.0).
    pub width: Option<f64>,
}
impl Fields for ObjectAddTerrainTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("depth", &self.depth);
        out.optional("maxHeight", &self.max_height);
        out.optional("name", &self.name);
        out.optional("resolution", &self.resolution);
        out.optional("rockMaterial", &self.rock_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("seed", &self.seed);
        out.optional("skirtBase", &self.skirt_base);
        out.optional("snowMaterial", &self.snow_material);
        out.optional("style", &self.style);
        out.optional("translation", &self.translation);
        out.optional("valleyMaterial", &self.valley_material);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::rig_add_articulated_character`.
#[derive(Clone, Copy, Default)]
pub struct RigAddArticulatedCharacterTool<'a> {
    /// Optional joint accent material name or UUID (slot 1).
    pub accent_material: Option<&'a str>,
    /// Optional armor body material name or UUID (slot 0).
    pub body_material: Option<&'a str>,
    /// Character standing height in meters (default 1.85).
    pub height: Option<f64>,
    /// Character object name (default 'StudioRobot').
    pub name: Option<&'a str>,
    /// Initial IK pose preset (default 'heroWave'). One of: neutral, heroWave, stride.
    pub pose: Option<&'a str>,
    /// World translation \[x, y, z\] in meters.
    pub translation: Option<Vector>,
    /// Optional emissive visor material name or UUID (slot 2).
    pub visor_material: Option<&'a str>,
}
impl Fields for RigAddArticulatedCharacterTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("accentMaterial", &self.accent_material);
        out.optional("bodyMaterial", &self.body_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("pose", &self.pose);
        out.optional("translation", &self.translation);
        out.optional("visorMaterial", &self.visor_material);
    }
}

/// The settings of `Tools::scene_align_and_distribute`.
#[derive(Clone, Copy, Default)]
pub struct SceneAlignAndDistributeTool<'a> {
    /// Ordered array of object names or UUIDs to align or distribute.
    pub objects: &'a [&'a str],
    /// Layout operation. One of: groundOnY0, alignCenterX, alignCenterZ, distributeX, distributeZ, stackY.
    pub operation: &'a str,
    /// Gap spacing in meters between adjacent bounding boxes for distribute/stack operations (default 0.25).
    pub spacing: Option<f64>,
}
impl Fields for SceneAlignAndDistributeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("objects", &self.objects);
        out.field("operation", &self.operation);
        out.optional("spacing", &self.spacing);
    }
}

/// The settings of `Tools::camera_frame_subject`.
#[derive(Clone, Copy, Default)]
pub struct CameraFrameSubjectTool<'a> {
    /// Angle around +Y (0 = front, +Z; 35 = front right; default 32).
    pub azimuth_degrees: Option<f64>,
    /// Camera name or UUID. Without it, a new one.
    pub camera: Option<&'a str>,
    /// Distance in sizes of the subject. Default shows all of it, at least 3.1. Smaller may cut parts off, which the reply then says.
    pub distance_scale: Option<f64>,
    /// Angle above the ground (-60 to 85, default 24).
    pub elevation_degrees: Option<f64>,
    /// Default 50.
    pub focal_length_mm: Option<f64>,
    /// Name of a new camera (default 'HeroCamera').
    pub name: Option<&'a str>,
    /// Object names or UUIDs (default: all visible meshes except a studio backdrop).
    pub objects: Option<&'a [&'a str]>,
    /// Render through it (default true).
    pub set_active: Option<bool>,
}
impl Fields for CameraFrameSubjectTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("azimuthDegrees", &self.azimuth_degrees);
        out.optional("camera", &self.camera);
        out.optional("distanceScale", &self.distance_scale);
        out.optional("elevationDegrees", &self.elevation_degrees);
        out.optional("focalLengthMM", &self.focal_length_mm);
        out.optional("name", &self.name);
        out.optional("objects", &self.objects);
        out.optional("setActive", &self.set_active);
    }
}

/// The settings of `Tools::export_stl`.
#[derive(Clone, Copy, Default)]
pub struct ExportStlTool<'a> {
    /// Destination .stl file path.
    pub output_path: &'a str,
    /// Approved lighting, optics, materials, animation and hierarchy losses, or all.
    pub allow_loss: Option<&'a [&'a str]>,
    /// Write ASCII STL instead of compact Binary STL (default false).
    pub ascii: Option<bool>,
    /// Replace an existing destination (default false).
    pub overwrite: Option<bool>,
    /// Output coordinate scale multiplier (1000.0 = meters to mm, 1.0 = meters; default 1000.0).
    pub unit_scale: Option<f64>,
}
impl Fields for ExportStlTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outputPath", &self.output_path);
        out.optional("allowLoss", &self.allow_loss);
        out.optional("ascii", &self.ascii);
        out.optional("overwrite", &self.overwrite);
        out.optional("unitScale", &self.unit_scale);
    }
}

/// The settings of `Tools::import_stl`.
#[derive(Clone, Copy, Default)]
pub struct ImportStlTool<'a> {
    /// Path to an .stl file on disk.
    pub path: &'a str,
    /// Optional custom object name.
    pub name: Option<&'a str>,
    /// Input scale multiplier to meters (0.001 = mm to meters; default 0.001).
    pub unit_scale: Option<f64>,
}
impl Fields for ImportStlTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("path", &self.path);
        out.optional("name", &self.name);
        out.optional("unitScale", &self.unit_scale);
    }
}

/// The settings of `Tools::scene_print_prep_check`.
#[derive(Clone, Copy, Default)]
pub struct ScenePrintPrepCheckTool {
    /// Printer build volume \[X, Y, Z\] in millimeters (default \[256, 256, 256\]).
    pub build_volume_mm: Option<Vector>,
    /// Infill fraction in \[0, 1\] for filament mass estimate (default 0.20).
    pub infill_fraction: Option<f64>,
}
impl Fields for ScenePrintPrepCheckTool {
    fn write(&self, out: &mut Writer) {
        out.optional("buildVolumeMM", &self.build_volume_mm);
        out.optional("infillFraction", &self.infill_fraction);
    }
}

/// The settings of `Tools::configure_atmosphere`.
#[derive(Clone, Copy, Default)]
pub struct ConfigureAtmosphereTool<'a> {
    /// World-space Y altitude in meters of peak mist density (default 0.0).
    pub fog_base_height: Option<f64>,
    /// Linear RGB in-scattering haze color \[r, g, b\].
    pub fog_color: Option<Vector>,
    /// Linear volumetric extinction density in m⁻¹ (0 disables fog; typical 0.01..0.15).
    pub fog_density: Option<f64>,
    /// Vertical exponential falloff rate in m⁻¹ (higher hugs ground/water; default 0.30).
    pub fog_height_falloff: Option<f64>,
    /// Upper cap on fog opacity in \[0, 1\] (default 0.88).
    pub fog_max_opacity: Option<f64>,
    /// Camera distance in meters before fog begins accumulating (default 0.5).
    pub fog_start_distance: Option<f64>,
    /// Optional one-click atmospheric fog preset. One of: clear, goldenMist, blueHourHaze, alpineFog.
    pub preset: Option<&'a str>,
}
impl Fields for ConfigureAtmosphereTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("fogBaseHeight", &self.fog_base_height);
        out.optional("fogColor", &self.fog_color);
        out.optional("fogDensity", &self.fog_density);
        out.optional("fogHeightFalloff", &self.fog_height_falloff);
        out.optional("fogMaxOpacity", &self.fog_max_opacity);
        out.optional("fogStartDistance", &self.fog_start_distance);
        out.optional("preset", &self.preset);
    }
}

/// The settings of `Tools::object_add_gemstone`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddGemstoneTool<'a> {
    /// Crown height above girdle in meters (default 0.16).
    pub crown_height: Option<f64>,
    /// Gemstone cut style. One of: brilliant, emerald.
    pub cut: Option<&'a str>,
    /// Radial facet count for brilliant cut (8..32, default 16).
    pub facets: Option<i64>,
    /// Optional material name or UUID.
    pub material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Pavilion depth below girdle in meters (default 0.36).
    pub pavilion_depth: Option<f64>,
    /// Girdle radius in meters (default 0.4).
    pub radius: Option<f64>,
    /// Shift gemstone vertically so culet/base rests on Y = 0 (default false).
    pub rest_on_y_0: Option<bool>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddGemstoneTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("crownHeight", &self.crown_height);
        out.optional("cut", &self.cut);
        out.optional("facets", &self.facets);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("pavilionDepth", &self.pavilion_depth);
        out.optional("radius", &self.radius);
        out.optional("restOnY0", &self.rest_on_y_0);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_archway`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddArchwayTool<'a> {
    /// Masonry ring/pier width in meters (default 0.42).
    pub arch_thickness: Option<f64>,
    /// Arch depth/thickness along Z in meters (default 0.65).
    pub depth: Option<f64>,
    /// Total archway height in meters (default 3.2).
    pub height: Option<f64>,
    /// Optional material name or UUID.
    pub material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Arch curve segments (6..64, default 20).
    pub segments: Option<i64>,
    /// Inner arch clear span width in meters (default 2.4).
    pub span: Option<f64>,
    /// Archway architectural style. One of: semicircular, gothic.
    pub style: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddArchwayTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("archThickness", &self.arch_thickness);
        out.optional("depth", &self.depth);
        out.optional("height", &self.height);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("span", &self.span);
        out.optional("style", &self.style);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_geodesic_dome`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddGeodesicDomeTool<'a> {
    /// True for thin-walled hemisphere dome on Y = 0; false for full geodesic sphere (default true).
    pub hemisphere: Option<bool>,
    /// Optional material name or UUID.
    pub material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Outer dome radius in meters (default 1.2).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Icosahedral subdivision frequency (0..3, default 2).
    pub subdivisions: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Glass shell wall thickness in meters when hemisphere=true (default 0.035).
    pub wall_thickness: Option<f64>,
}
impl Fields for ObjectAddGeodesicDomeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("hemisphere", &self.hemisphere);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("subdivisions", &self.subdivisions);
        out.optional("translation", &self.translation);
        out.optional("wallThickness", &self.wall_thickness);
    }
}

/// The settings of `Tools::object_add_arched_bridge`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddArchedBridgeTool<'a> {
    /// Arch rise height at mid-span in meters (default 1.45).
    pub arch_rise: Option<f64>,
    /// Structural stone arch deck thickness in meters (default 0.34).
    pub deck_thickness: Option<f64>,
    /// Optional material name or UUID.
    pub material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Side stone parapet wall height in meters (default 0.68).
    pub parapet_height: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Arch curve segments (8..64, default 24).
    pub segments: Option<i64>,
    /// Total bridge span along X in meters (default 6.2).
    pub span: Option<f64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Walkway width along Z in meters (default 2.2).
    pub width: Option<f64>,
}
impl Fields for ObjectAddArchedBridgeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("archRise", &self.arch_rise);
        out.optional("deckThickness", &self.deck_thickness);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("parapetHeight", &self.parapet_height);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("span", &self.span);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_boat_hull`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddBoatHullTool<'a> {
    /// Maximum beam width along X in meters (default 0.88).
    pub beam: Option<f64>,
    /// Midship hull depth in meters (default 0.44).
    pub height: Option<f64>,
    /// Hull length along Z in meters (default 3.8).
    pub length: Option<f64>,
    /// Optional material name or UUID.
    pub material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Upward sheer curve lift at prow and stern in meters (default 0.52).
    pub prow_curve: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Longitudinal loft stations (8..48, default 20).
    pub segments: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddBoatHullTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("beam", &self.beam);
        out.optional("height", &self.height);
        out.optional("length", &self.length);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("prowCurve", &self.prow_curve);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_lantern_post`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddLanternPostTool<'a> {
    /// Horizontal bracket arm overhang along +X in meters (default 0.42).
    pub arm_reach: Option<f64>,
    /// Octagonal base pedestal radius in meters (default 0.18).
    pub base_radius: Option<f64>,
    /// Optional material name or UUID for slot 1 (glowing lantern glass).
    pub glass_material: Option<&'a str>,
    /// Total lamppost height in meters (default 3.2).
    pub height: Option<f64>,
    /// Optional material name or UUID for slot 0 (wrought iron).
    pub iron_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddLanternPostTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("armReach", &self.arm_reach);
        out.optional("baseRadius", &self.base_radius);
        out.optional("glassMaterial", &self.glass_material);
        out.optional("height", &self.height);
        out.optional("ironMaterial", &self.iron_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_wine_glass`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddWineGlassTool<'a> {
    /// Outer bowl radius in meters (default 0.048).
    pub bowl_radius: Option<f64>,
    /// Base foot radius in meters (default 0.042).
    pub foot_radius: Option<f64>,
    /// Total glass height in meters (default 0.24).
    pub height: Option<f64>,
    /// Optional material name or UUID.
    pub material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Radial revolution segments (16..64, default 32).
    pub segments: Option<i64>,
    /// Stem height in meters (default 0.105).
    pub stem_height: Option<f64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Glass wall thickness in meters (default 0.0028).
    pub wall_thickness: Option<f64>,
}
impl Fields for ObjectAddWineGlassTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bowlRadius", &self.bowl_radius);
        out.optional("footRadius", &self.foot_radius);
        out.optional("height", &self.height);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("stemHeight", &self.stem_height);
        out.optional("translation", &self.translation);
        out.optional("wallThickness", &self.wall_thickness);
    }
}

/// The settings of `Tools::object_add_midcentury_chair`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddMidcenturyChairTool<'a> {
    /// Total backrest height in meters (default 0.84).
    pub back_height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Seat depth along Z in meters (default 0.68).
    pub seat_depth: Option<f64>,
    /// Seat height from floor in meters (default 0.42).
    pub seat_height: Option<f64>,
    /// Seat width along X in meters (default 0.72).
    pub seat_width: Option<f64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Optional material name or UUID for slot 1 (seat & back cushions).
    pub upholstery_material: Option<&'a str>,
    /// Optional material name or UUID for slot 0 (wood frame & legs).
    pub wood_material: Option<&'a str>,
}
impl Fields for ObjectAddMidcenturyChairTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("backHeight", &self.back_height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("seatDepth", &self.seat_depth);
        out.optional("seatHeight", &self.seat_height);
        out.optional("seatWidth", &self.seat_width);
        out.optional("translation", &self.translation);
        out.optional("upholsteryMaterial", &self.upholstery_material);
        out.optional("woodMaterial", &self.wood_material);
    }
}

/// The settings of `Tools::object_add_pendant_lamp`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddPendantLampTool<'a> {
    /// Optional material name or UUID for slot 1 (glowing bulb).
    pub bulb_material: Option<&'a str>,
    /// Suspension rod length above shade in meters (default 0.95).
    pub cord_length: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Radial revolution segments (16..64, default 32).
    pub segments: Option<i64>,
    /// Dome shade height in meters (default 0.22).
    pub shade_height: Option<f64>,
    /// Optional material name or UUID for slot 0 (metal shade & rod).
    pub shade_material: Option<&'a str>,
    /// Outer dome shade radius in meters (default 0.28).
    pub shade_radius: Option<f64>,
    /// World translation \[x, y, z\] of shade bottom rim.
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddPendantLampTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bulbMaterial", &self.bulb_material);
        out.optional("cordLength", &self.cord_length);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("shadeHeight", &self.shade_height);
        out.optional("shadeMaterial", &self.shade_material);
        out.optional("shadeRadius", &self.shade_radius);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::scene_scatter_objects`.
#[derive(Clone, Copy, Default)]
pub struct SceneScatterObjectsTool<'a> {
    /// Name or UUID of the mesh object to instance.
    pub source_object: &'a str,
    /// Scatter center \[x, y, z\] when surfaceObject is omitted (default \[0, 0, 0\]).
    pub center: Option<Vector>,
    /// Number of scattered instances (1..128, default 12).
    pub count: Option<i64>,
    /// Maximum uniform random scale (default 1.25).
    pub max_scale: Option<f64>,
    /// Minimum uniform random scale (default 0.75).
    pub min_scale: Option<f64>,
    /// Scatter radius in meters when surfaceObject is omitted (default 2.0).
    pub radius: Option<f64>,
    /// Randomize Y-axis rotation across \[0..360°\] (default true).
    pub random_yaw: Option<bool>,
    /// Deterministic PRNG seed (default 421).
    pub seed: Option<i64>,
    /// Optional name or UUID of a surface object whose top bounds define the scatter region and resting Y height.
    pub surface_object: Option<&'a str>,
}
impl Fields for SceneScatterObjectsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("sourceObject", &self.source_object);
        out.optional("center", &self.center);
        out.optional("count", &self.count);
        out.optional("maxScale", &self.max_scale);
        out.optional("minScale", &self.min_scale);
        out.optional("radius", &self.radius);
        out.optional("randomYaw", &self.random_yaw);
        out.optional("seed", &self.seed);
        out.optional("surfaceObject", &self.surface_object);
    }
}

/// The settings of `Tools::scene_batch_material_replace`.
#[derive(Clone, Copy, Default)]
pub struct SceneBatchMaterialReplaceTool<'a> {
    /// Source material name or UUID to replace.
    pub from_material: &'a str,
    /// Replacement material name or UUID.
    pub to_material: &'a str,
}
impl Fields for SceneBatchMaterialReplaceTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("fromMaterial", &self.from_material);
        out.field("toMaterial", &self.to_material);
    }
}

/// The settings of `Tools::object_add_chess_piece`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddChessPieceTool<'a> {
    /// Staunton piece kind. One of: king, queen, rook, bishop, knight, pawn.
    pub piece: &'a str,
    /// Optional piece height in meters (defaults to tournament Staunton proportions).
    pub height: Option<f64>,
    /// Optional material name or UUID.
    pub material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Radial lathe segments (12..48, default 28).
    pub segments: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddChessPieceTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("piece", &self.piece);
        out.optional("height", &self.height);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::scene_add_chess_set`.
#[derive(Clone, Copy, Default)]
pub struct SceneAddChessSetTool<'a> {
    /// Playing surface width in meters (default 0.56).
    pub board_size: Option<f64>,
    /// True for dramatic mid-game center duel; false for opening rank setup (default true).
    pub mid_game_pose: Option<bool>,
    /// Material theme for board and pieces. One of: classicMarbleWalnut, luxuryGoldObsidian, crystalIridescent.
    pub style: Option<&'a str>,
}
impl Fields for SceneAddChessSetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("boardSize", &self.board_size);
        out.optional("midGamePose", &self.mid_game_pose);
        out.optional("style", &self.style);
    }
}

/// The settings of `Tools::object_add_grand_piano`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddGrandPianoTool<'a> {
    /// Optional material name or UUID for slot 0 (ebony lacquer body & sharp keys).
    pub body_material: Option<&'a str>,
    /// Optional material name or UUID for slot 1 (cast-gold harp, lid stick, pedals & casters).
    pub brass_material: Option<&'a str>,
    /// Optional material name or UUID for slot 2 (ivory white natural keys).
    pub keys_material: Option<&'a str>,
    /// Grand piano rim length in meters (default 2.25).
    pub length: Option<f64>,
    /// Open lid elevation angle in degrees \[0..55\] (default 36).
    pub lid_angle_degrees: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Keyboard width in meters (default 1.52).
    pub width: Option<f64>,
}
impl Fields for ObjectAddGrandPianoTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bodyMaterial", &self.body_material);
        out.optional("brassMaterial", &self.brass_material);
        out.optional("keysMaterial", &self.keys_material);
        out.optional("length", &self.length);
        out.optional("lidAngleDegrees", &self.lid_angle_degrees);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_piano_bench`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddPianoBenchTool<'a> {
    /// Bench depth in meters (default 0.38).
    pub depth: Option<f64>,
    /// Seat height in meters (default 0.49).
    pub height: Option<f64>,
    /// Optional material name or UUID for slot 1 (tufted leather cushion).
    pub leather_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Bench width in meters (default 0.86).
    pub width: Option<f64>,
    /// Optional material name or UUID for slot 0 (wood frame & legs).
    pub wood_material: Option<&'a str>,
}
impl Fields for ObjectAddPianoBenchTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("depth", &self.depth);
        out.optional("height", &self.height);
        out.optional("leatherMaterial", &self.leather_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
        out.optional("woodMaterial", &self.wood_material);
    }
}

/// The settings of `Tools::object_add_lighthouse`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddLighthouseTool<'a> {
    /// Tower base radius in meters (default 1.45).
    pub base_radius: Option<f64>,
    /// Optional material for slot 2 (glowing Fresnel beacon).
    pub beacon_material: Option<&'a str>,
    /// Total lighthouse height in meters (default 9.5).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Optional material for slot 1 (crimson stripes & cupola).
    pub red_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Radial segments (12..48, default 28).
    pub segments: Option<i64>,
    /// Number of alternating masonry stripes (2..9, default 5).
    pub stripes: Option<i64>,
    /// Tower neck radius under gallery in meters (default 0.88).
    pub top_radius: Option<f64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Optional material for slot 0 (white masonry).
    pub white_material: Option<&'a str>,
}
impl Fields for ObjectAddLighthouseTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("baseRadius", &self.base_radius);
        out.optional("beaconMaterial", &self.beacon_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("redMaterial", &self.red_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("stripes", &self.stripes);
        out.optional("topRadius", &self.top_radius);
        out.optional("translation", &self.translation);
        out.optional("whiteMaterial", &self.white_material);
    }
}

/// The settings of `Tools::object_add_cliff_island`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddCliffIslandTool<'a> {
    /// Cliff plateau height in meters (default 3.2).
    pub height: Option<f64>,
    /// Optional material name or UUID.
    pub material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Flat summit plateau radius in meters (default 2.6).
    pub plateau_radius: Option<f64>,
    /// Seafloor base radius in meters (default 6.5).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Deterministic noise seed (default 421).
    pub seed: Option<i64>,
    /// Radial cliff segments (12..64, default 36).
    pub segments: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddCliffIslandTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("height", &self.height);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("plateauRadius", &self.plateau_radius);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("seed", &self.seed);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_fountain`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddFountainTool<'a> {
    /// Lower stone basin radius in meters (default 1.65).
    pub basin_radius: Option<f64>,
    /// Total stone fountain height in meters (default 2.35).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Radial segments (12..64, default 36).
    pub segments: Option<i64>,
    /// Optional material for slot 0 (carved marble/stone).
    pub stone_material: Option<&'a str>,
    /// Number of upper water bowl tiers (1..3, default 2).
    pub tiers: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Optional material for slot 1 (reflective/refractive water).
    pub water_material: Option<&'a str>,
}
impl Fields for ObjectAddFountainTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("basinRadius", &self.basin_radius);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("tiers", &self.tiers);
        out.optional("translation", &self.translation);
        out.optional("waterMaterial", &self.water_material);
    }
}

/// The settings of `Tools::object_add_planter`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddPlanterTool<'a> {
    /// Planter height in meters (default 0.78).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Optional material for slot 0 (terracotta/marble/stone urn).
    pub pot_material: Option<&'a str>,
    /// Outer rim radius in meters (default 0.52).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Radial segments (12..64, default 32).
    pub segments: Option<i64>,
    /// Optional material for slot 1 (potting soil).
    pub soil_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddPlanterTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("potMaterial", &self.pot_material);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("soilMaterial", &self.soil_material);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_pagoda_roof`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddPagodaRoofTool<'a> {
    /// Roof eave depth along Z in meters (default 4.6).
    pub depth: Option<f64>,
    /// Corner upward sweep strength \[0..0.85\] (default 0.34).
    pub eave_flare: Option<f64>,
    /// Roof slope rise in meters (default 1.45).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Grid subdivision per axis (4..24, default 12).
    pub segments: Option<i64>,
    /// Optional material for slot 1 (cedar timber underside).
    pub soffit_material: Option<&'a str>,
    /// Optional material for slot 0 (slate/ceramic roof tiles).
    pub tile_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Roof eave width along X in meters (default 4.6).
    pub width: Option<f64>,
}
impl Fields for ObjectAddPagodaRoofTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("depth", &self.depth);
        out.optional("eaveFlare", &self.eave_flare);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("soffitMaterial", &self.soffit_material);
        out.optional("tileMaterial", &self.tile_material);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_torii_gate`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddToriiGateTool<'a> {
    /// Optional material for slot 1 (black kasagi cap, plaque & stone bases).
    pub cap_material: Option<&'a str>,
    /// Total gate height in meters (default 4.2).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Main pillar radius in meters (default 0.18).
    pub pillar_radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Pillar radial segments (10..36, default 20).
    pub segments: Option<i64>,
    /// Center-to-center pillar span in meters (default 3.2).
    pub span: Option<f64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Optional material for slot 0 (vermilion lacquer pillars & beams).
    pub vermilion_material: Option<&'a str>,
}
impl Fields for ObjectAddToriiGateTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("capMaterial", &self.cap_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("pillarRadius", &self.pillar_radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("span", &self.span);
        out.optional("translation", &self.translation);
        out.optional("vermilionMaterial", &self.vermilion_material);
    }
}

/// The settings of `Tools::object_add_ceramic_teapot`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddCeramicTeapotTool<'a> {
    /// Optional material for slot 0 (vessel body, spout & handle).
    pub body_material: Option<&'a str>,
    /// Teapot belly radius in meters (default 0.52).
    pub body_radius: Option<f64>,
    /// Teapot vessel height in meters (default 0.72).
    pub height: Option<f64>,
    /// Optional material for slot 1 (domed lid & finial knob).
    pub lid_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Radial segments (14..64, default 36).
    pub segments: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddCeramicTeapotTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bodyMaterial", &self.body_material);
        out.optional("bodyRadius", &self.body_radius);
        out.optional("height", &self.height);
        out.optional("lidMaterial", &self.lid_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_pillar_candle`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddPillarCandleTool<'a> {
    /// Optional material for slot 2 (emissive teardrop flame).
    pub flame_material: Option<&'a str>,
    /// Wax pillar height in meters (default 0.52).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Wax pillar radius in meters (default 0.16).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Radial segments (12..48, default 28).
    pub segments: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Optional material for slot 0 (subsurface-scattering beeswax).
    pub wax_material: Option<&'a str>,
    /// Optional material for slot 1 (braided cotton wick).
    pub wick_material: Option<&'a str>,
}
impl Fields for ObjectAddPillarCandleTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("flameMaterial", &self.flame_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
        out.optional("waxMaterial", &self.wax_material);
        out.optional("wickMaterial", &self.wick_material);
    }
}

/// The settings of `Tools::object_add_concept_supercar`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddConceptSupercarTool<'a> {
    /// Optional material for slot 0 (metallic clearcoat car paint).
    pub body_material: Option<&'a str>,
    /// Optional material for slot 3 (carbon-fiber aero trim).
    pub carbon_material: Option<&'a str>,
    /// Optional material for slot 1 (tinted panoramic glass canopy).
    pub glass_material: Option<&'a str>,
    /// Overall roofline height in meters (default 1.16).
    pub height: Option<f64>,
    /// Optional material for slot 2 (emissive LED signature lightbars).
    pub led_material: Option<&'a str>,
    /// Overall vehicle length along Z in meters (default 4.65).
    pub length: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Longitudinal loft stations (14..40, default 26).
    pub segments: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Overall vehicle width along X in meters (default 2.04).
    pub width: Option<f64>,
}
impl Fields for ObjectAddConceptSupercarTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bodyMaterial", &self.body_material);
        out.optional("carbonMaterial", &self.carbon_material);
        out.optional("glassMaterial", &self.glass_material);
        out.optional("height", &self.height);
        out.optional("ledMaterial", &self.led_material);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_alloy_wheel`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddAlloyWheelTool<'a> {
    /// Optional material for slot 2 (brake rotor & painted caliper).
    pub brake_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Outer tire radius in meters (default 0.36).
    pub radius: Option<f64>,
    /// Optional material for slot 1 (forged brushed alloy rim).
    pub rim_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Radial segments (16..48, default 32).
    pub segments: Option<i64>,
    /// Number of forged split-spoke pairs (5..12, default 5).
    pub spokes: Option<i64>,
    /// Optional material for slot 0 (radial rubber tire).
    pub tire_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Tire tread width along X in meters (default 0.28).
    pub width: Option<f64>,
}
impl Fields for ObjectAddAlloyWheelTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("brakeMaterial", &self.brake_material);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rimMaterial", &self.rim_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("spokes", &self.spokes);
        out.optional("tireMaterial", &self.tire_material);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_castle_tower`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddCastleTowerTool<'a> {
    /// Include conical slate spire roof & finial (default true).
    pub has_spire_roof: Option<bool>,
    /// Stone masonry height in meters (default 8.4).
    pub height: Option<f64>,
    /// Number of crenelated merlon battlements (6..20, default 10).
    pub merlons: Option<i64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Tower shaft radius in meters (default 2.1).
    pub radius: Option<f64>,
    /// Optional material for slot 1 (conical slate roof).
    pub roof_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Radial segments (14..48, default 28).
    pub segments: Option<i64>,
    /// Optional material for slot 0 (ashlar stone masonry).
    pub stone_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddCastleTowerTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("hasSpireRoof", &self.has_spire_roof);
        out.optional("height", &self.height);
        out.optional("merlons", &self.merlons);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("roofMaterial", &self.roof_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_battlement_wall`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddBattlementWallTool<'a> {
    /// Wall height in meters (default 4.6).
    pub height: Option<f64>,
    /// Wall span along X in meters (default 7.5).
    pub length: Option<f64>,
    /// Optional material name or UUID.
    pub material: Option<&'a str>,
    /// Number of merlon pairs along the parapet (2..18, default 6).
    pub merlons: Option<i64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Wall thickness along Z in meters (default 1.15).
    pub thickness: Option<f64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddBattlementWallTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("height", &self.height);
        out.optional("length", &self.length);
        out.optional("material", &self.material);
        out.optional("merlons", &self.merlons);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("thickness", &self.thickness);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_vintage_camera`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddVintageCameraTool<'a> {
    /// Camera body depth along Z in meters (default 0.36).
    pub depth: Option<f64>,
    /// Optional material for slot 2 (viewfinder optical glass).
    pub glass_material: Option<&'a str>,
    /// Optional material for slot 1 (vulcanite/carbon-fiber chassis wrap).
    pub grip_material: Option<&'a str>,
    /// Camera body height along Y in meters (default 0.80).
    pub height: Option<f64>,
    /// Optional material for slot 0 (satin titanium/chrome plates & dials).
    pub metal_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Radial segments (12..40, default 24).
    pub segments: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Camera body width along X in meters (default 1.42).
    pub width: Option<f64>,
}
impl Fields for ObjectAddVintageCameraTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("depth", &self.depth);
        out.optional("glassMaterial", &self.glass_material);
        out.optional("gripMaterial", &self.grip_material);
        out.optional("height", &self.height);
        out.optional("metalMaterial", &self.metal_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_camera_lens`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddCameraLensTool<'a> {
    /// Optional material for slot 0 (anodized black optical barrel).
    pub barrel_material: Option<&'a str>,
    /// Optional material for slot 2 (iridescent coated optical front element).
    pub glass_material: Option<&'a str>,
    /// Lens barrel length along Y in meters (default 0.64).
    pub length: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Lens barrel radius in meters (default 0.28).
    pub radius: Option<f64>,
    /// Optional material for slot 1 (chrome/brass bayonet & accent collar).
    pub ring_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Radial segments (16..64, default 36).
    pub segments: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddCameraLensTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("barrelMaterial", &self.barrel_material);
        out.optional("glassMaterial", &self.glass_material);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("ringMaterial", &self.ring_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_violin`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddViolinTool<'a> {
    /// Optional material for slot 2 (bridge, metallic strings & fine-tuner bar).
    pub accent_material: Option<&'a str>,
    /// Arched soundbox depth along Z in meters (default 0.095).
    pub body_depth: Option<f64>,
    /// Optional material for slot 1 (ebony fingerboard, chinrest, pegs & F-holes).
    pub ebony_material: Option<&'a str>,
    /// Total violin length along Y in meters (default 1.24).
    pub length: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Loft contour segments (16..48, default 36).
    pub segments: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Lower bout width along X in meters (default 0.44).
    pub width: Option<f64>,
    /// Optional material for slot 0 (varnished flamed maple/spruce body & scroll).
    pub wood_material: Option<&'a str>,
}
impl Fields for ObjectAddViolinTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("accentMaterial", &self.accent_material);
        out.optional("bodyDepth", &self.body_depth);
        out.optional("ebonyMaterial", &self.ebony_material);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
        out.optional("woodMaterial", &self.wood_material);
    }
}

/// The settings of `Tools::object_add_violin_bow`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddViolinBowTool<'a> {
    /// Optional material for slot 1 (white horsehair ribbon & silver hardware).
    pub hair_material: Option<&'a str>,
    /// Bow length along Y in meters (default 1.48).
    pub length: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Camber loft segments (10..32, default 18).
    pub segments: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Optional material for slot 0 (Pernambuco stick & frog).
    pub wood_material: Option<&'a str>,
}
impl Fields for ObjectAddViolinBowTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("hairMaterial", &self.hair_material);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
        out.optional("woodMaterial", &self.wood_material);
    }
}

/// The settings of `Tools::object_add_sailing_yacht`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddSailingYachtTool<'a> {
    /// Maximum hull beam along X in meters (default 2.05).
    pub beam: Option<f64>,
    /// Optional material for slot 0 (hull & cabin coachroof).
    pub hull_material: Option<&'a str>,
    /// Hull overall length along Z in meters (default 7.4).
    pub length: Option<f64>,
    /// Mast height above deck in meters (default 8.2).
    pub mast_height: Option<f64>,
    /// Optional material for slot 1 (carbon mast, boom & standing rigging).
    pub mast_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Optional material for slot 2 (billowing 3D mainsail & jib).
    pub sail_material: Option<&'a str>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Hull longitudinal loft slices (12..40, default 24).
    pub segments: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddSailingYachtTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("beam", &self.beam);
        out.optional("hullMaterial", &self.hull_material);
        out.optional("length", &self.length);
        out.optional("mastHeight", &self.mast_height);
        out.optional("mastMaterial", &self.mast_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("sailMaterial", &self.sail_material);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_harbor_pier`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddHarborPierTool<'a> {
    /// Deck top elevation above waterline Y = 0 in meters (default 0.72).
    pub deck_height: Option<f64>,
    /// Optional material for slot 1 (cast-iron bollards & cap rings).
    pub iron_material: Option<&'a str>,
    /// Pier length along Z in meters (default 8.0).
    pub length: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Number of piling pairs along the pier (2..12, default 5).
    pub pilings: Option<i64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Pier width along X in meters (default 2.6).
    pub width: Option<f64>,
    /// Optional material for slot 0 (timber deck planks & pilings).
    pub wood_material: Option<&'a str>,
}
impl Fields for ObjectAddHarborPierTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("deckHeight", &self.deck_height);
        out.optional("ironMaterial", &self.iron_material);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("pilings", &self.pilings);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
        out.optional("woodMaterial", &self.wood_material);
    }
}

/// The settings of `Tools::scene_auto_light`.
#[derive(Clone, Copy, Default)]
pub struct SceneAutoLightTool<'a> {
    /// Cinema lighting mood preset (default 'dramaticNoir'). One of: dramaticNoir, goldenCinema, arcticAurora, productStudio, neonCyberpunk.
    pub mood: Option<&'a str>,
    /// Remove existing scene lights before adding the calibrated 3-point rig (default false).
    pub replace_existing_lights: Option<bool>,
}
impl Fields for SceneAutoLightTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("mood", &self.mood);
        out.optional("replaceExistingLights", &self.replace_existing_lights);
    }
}

/// The settings of `Tools::object_add_art_deco_skyscraper`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddArtDecoSkyscraperTool<'a> {
    /// Base podium depth along Z in meters (default 4.6).
    pub depth: Option<f64>,
    /// Total skyscraper height to spire tip in meters (default 18.0).
    pub height: Option<f64>,
    /// Optional material for slot 0 (stone/granite facade).
    pub masonry_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Optional material for slot 2 (chrome/gold sunburst crown & needle spire).
    pub spire_material: Option<&'a str>,
    /// Number of stepped Art-Deco setback tiers (2..6, default 4).
    pub tiers: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Base podium width along X in meters (default 4.6).
    pub width: Option<f64>,
    /// Optional material for slot 1 (glowing Art-Deco window ribbons).
    pub window_material: Option<&'a str>,
}
impl Fields for ObjectAddArtDecoSkyscraperTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("depth", &self.depth);
        out.optional("height", &self.height);
        out.optional("masonryMaterial", &self.masonry_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("spireMaterial", &self.spire_material);
        out.optional("tiers", &self.tiers);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
        out.optional("windowMaterial", &self.window_material);
    }
}

/// The settings of `Tools::object_add_retro_rocket`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddRetroRocketTool<'a> {
    /// Optional material for slot 2 (illuminated portholes & plasma engine core).
    pub glow_material: Option<&'a str>,
    /// Total rocket height to nose spire tip in meters (default 6.2).
    pub height: Option<f64>,
    /// Optional material for slot 0 (chrome/titanium fuselage & swept fins).
    pub hull_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Maximum fuselage radius in meters (default 0.92).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Radial segments (16..48, default 36).
    pub segments: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Optional material for slot 1 (crimson/brass bands, nose needle & landing pods).
    pub trim_material: Option<&'a str>,
}
impl Fields for ObjectAddRetroRocketTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("glowMaterial", &self.glow_material);
        out.optional("height", &self.height);
        out.optional("hullMaterial", &self.hull_material);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
        out.optional("trimMaterial", &self.trim_material);
    }
}

/// The settings of `Tools::object_add_steam_locomotive`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddSteamLocomotiveTool<'a> {
    /// Optional material for slot 1 (brass domes, boiler bands & driving wheels).
    pub brass_material: Option<&'a str>,
    /// Height to chimney lip in meters (default 3.75).
    pub height: Option<f64>,
    /// Optional material for slot 0 (midnight iron boiler & cab).
    pub iron_material: Option<&'a str>,
    /// Optional material for slot 2 (blazing headlamp & firebox windows).
    pub lamp_material: Option<&'a str>,
    /// Locomotive length along Z in meters (default 9.2).
    pub length: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Boiler radial segments (16..40, default 28).
    pub segments: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Locomotive width along X in meters (default 2.45).
    pub width: Option<f64>,
}
impl Fields for ObjectAddSteamLocomotiveTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("brassMaterial", &self.brass_material);
        out.optional("height", &self.height);
        out.optional("ironMaterial", &self.iron_material);
        out.optional("lampMaterial", &self.lamp_material);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_stone_viaduct`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddStoneViaductTool<'a> {
    /// Number of semicircular stone arches (1..12, default 5).
    pub arches: Option<i64>,
    /// Deck rail elevation above Y = 0 in meters (default 9.5).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Optional material for slot 1 (steel railway tracks & sleepers).
    pub rail_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Arch ring segments per bay (8..28, default 18).
    pub segments: Option<i64>,
    /// Total viaduct span along X in meters (default 30.0).
    pub span: Option<f64>,
    /// Optional material for slot 0 (ashlar stone masonry piers & arches).
    pub stone_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Viaduct width along Z in meters (default 3.8).
    pub width: Option<f64>,
}
impl Fields for ObjectAddStoneViaductTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("arches", &self.arches);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("railMaterial", &self.rail_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("span", &self.span);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_pyramid`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddPyramidTool<'a> {
    /// Base square width in meters (default 14.0).
    pub base_width: Option<f64>,
    /// Optional material for slot 1 (24k gold pyramidion capstone & portal lintel).
    pub gold_material: Option<&'a str>,
    /// Total pyramid height to apex in meters (default 10.5).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Number of terraced limestone courses (3..16, default 7).
    pub steps: Option<i64>,
    /// Optional material for slot 0 (terraced limestone masonry).
    pub stone_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddPyramidTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("baseWidth", &self.base_width);
        out.optional("goldMaterial", &self.gold_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("steps", &self.steps);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_obelisk`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddObeliskTool<'a> {
    /// Pedestal base width in meters (default 1.15).
    pub base_width: Option<f64>,
    /// Optional material for slot 1 (24k gold pyramidion apex & trim).
    pub gold_material: Option<&'a str>,
    /// Total obelisk height to gold apex in meters (default 7.8).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Optional material for slot 0 (granite pedestal & shaft).
    pub stone_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddObeliskTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("baseWidth", &self.base_width);
        out.optional("goldMaterial", &self.gold_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_hot_air_balloon`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddHotAirBalloonTool<'a> {
    /// Optional material for slot 1 (wicker basket, cables & equatorial trim).
    pub basket_material: Option<&'a str>,
    /// Maximum balloon envelope radius in meters (default 2.4).
    pub envelope_radius: Option<f64>,
    /// Optional material for slot 2 (blazing propane burner jet).
    pub flame_material: Option<&'a str>,
    /// Total height from gondola base to crown in meters (default 7.4).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Azimuthal segments (24..64, default 48).
    pub segments: Option<i64>,
    /// Optional material for slot 0 (scalloped SSS silk envelope).
    pub silk_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddHotAirBalloonTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("basketMaterial", &self.basket_material);
        out.optional("envelopeRadius", &self.envelope_radius);
        out.optional("flameMaterial", &self.flame_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("silkMaterial", &self.silk_material);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_chandelier`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddChandelierTool<'a> {
    /// Number of curved brass candle arms (4..16, default 8).
    pub arms: Option<i64>,
    /// Optional material for slot 0 (gilt-brass column & arms).
    pub brass_material: Option<&'a str>,
    /// Optional material for slot 1 (spectral-dispersion crystal drops).
    pub crystal_material: Option<&'a str>,
    /// Optional material for slot 2 (warm glowing candle flames).
    pub flame_material: Option<&'a str>,
    /// Total drop height in meters (default 1.65).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Outer candle-arm radius in meters (default 1.15).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Radial segments (12..32, default 20).
    pub segments: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddChandelierTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("arms", &self.arms);
        out.optional("brassMaterial", &self.brass_material);
        out.optional("crystalMaterial", &self.crystal_material);
        out.optional("flameMaterial", &self.flame_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_bookshelf`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddBookshelfTool<'a> {
    /// Optional material for slot 1 (leather-bound book volumes).
    pub book_material: Option<&'a str>,
    /// Optional material for slot 2 (rolling brass ladder, rail & bookends).
    pub brass_material: Option<&'a str>,
    /// Cabinet depth along Z in meters (default 0.54).
    pub depth: Option<f64>,
    /// Total height to cornice top in meters (default 3.2).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Number of book shelf tiers (3..8, default 5).
    pub tiers: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Bookshelf width along X in meters (default 2.6).
    pub width: Option<f64>,
    /// Optional material for slot 0 (carved walnut cabinet frame).
    pub wood_material: Option<&'a str>,
}
impl Fields for ObjectAddBookshelfTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bookMaterial", &self.book_material);
        out.optional("brassMaterial", &self.brass_material);
        out.optional("depth", &self.depth);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("tiers", &self.tiers);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
        out.optional("woodMaterial", &self.wood_material);
    }
}

/// The settings of `Tools::object_add_fireplace`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddFireplaceTool<'a> {
    /// Hearth & surround depth along Z in meters (default 0.72).
    pub depth: Option<f64>,
    /// Optional material for slot 2 (blazing emissive embers & fire tongues).
    pub fire_material: Option<&'a str>,
    /// Total height including overmantel in meters (default 2.6).
    pub height: Option<f64>,
    /// Optional material for slot 1 (cast-iron firebox, grate, andirons & logs).
    pub iron_material: Option<&'a str>,
    /// Optional material for slot 0 (sculpted marble surround & overmantel).
    pub marble_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Mantel surround width along X in meters (default 2.4).
    pub width: Option<f64>,
}
impl Fields for ObjectAddFireplaceTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("depth", &self.depth);
        out.optional("fireMaterial", &self.fire_material);
        out.optional("height", &self.height);
        out.optional("ironMaterial", &self.iron_material);
        out.optional("marbleMaterial", &self.marble_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_submersible`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddSubmersibleTool<'a> {
    /// Optional material for slot 0 (pressure hull, nacelle, skids & articulated claw arms).
    pub hull_material: Option<&'a str>,
    /// Total nose-to-propeller hull length in meters (default 4.2).
    pub length: Option<f64>,
    /// Optional material for slot 2 (bow halogen searchlights & interior cabin glow).
    pub light_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Pressure-hull sphere radius in meters (default 1.15).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Radial segments (16..48, default 28).
    pub segments: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Optional material for slot 1 (hemispherical acrylic viewport dome & porthole glass).
    pub viewport_material: Option<&'a str>,
}
impl Fields for ObjectAddSubmersibleTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("hullMaterial", &self.hull_material);
        out.optional("length", &self.length);
        out.optional("lightMaterial", &self.light_material);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("segments", &self.segments);
        out.optional("translation", &self.translation);
        out.optional("viewportMaterial", &self.viewport_material);
    }
}

/// The settings of `Tools::object_add_coral_reef`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddCoralReefTool<'a> {
    /// Optional material for slot 0 (calcareous reef rock & staghorn branches).
    pub coral_material: Option<&'a str>,
    /// Reef cluster crown height in meters (default 1.8).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Optional material for slot 1 (bioluminescent sea-anemone polyps & tubes).
    pub polyp_material: Option<&'a str>,
    /// Reef cluster footprint radius in meters (default 1.6).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Deterministic procedural branching seed (default 421).
    pub seed: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddCoralReefTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("coralMaterial", &self.coral_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("polypMaterial", &self.polyp_material);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("seed", &self.seed);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_katana`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddKatanaTool<'a> {
    /// Blade length in meters (0.45..2.5, default 0.78).
    pub blade_length: Option<f64>,
    /// Optional material for slot 0 (forged Damascus steel blade).
    pub blade_material: Option<&'a str>,
    /// Optional material for slot 1 (gilt-bronze tsuba, habaki & hilt fittings).
    pub fittings_material: Option<&'a str>,
    /// Optional material for slot 2 (lacquered katana-kake stand & saya scabbard).
    pub lacquer_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Include the two-tier lacquered katana-kake display stand & resting saya scabbard (default true).
    pub stand_included: Option<bool>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddKatanaTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bladeLength", &self.blade_length);
        out.optional("bladeMaterial", &self.blade_material);
        out.optional("fittingsMaterial", &self.fittings_material);
        out.optional("lacquerMaterial", &self.lacquer_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("standIncluded", &self.stand_included);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_antique_globe`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddAntiqueGlobeTool<'a> {
    /// Optional material for slot 1 (graduated brass meridian arc & polar hardware).
    pub brass_material: Option<&'a str>,
    /// Optional material for slot 2 (23.5° tilted terrestrial globe sphere).
    pub globe_material: Option<&'a str>,
    /// Total stand + globe height in meters (default 1.15).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Globe sphere radius in meters (0.16..2.0, default 0.34).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Optional material for slot 0 (turned walnut pedestal & zodiac horizon ring).
    pub wood_material: Option<&'a str>,
}
impl Fields for ObjectAddAntiqueGlobeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("brassMaterial", &self.brass_material);
        out.optional("globeMaterial", &self.globe_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("woodMaterial", &self.wood_material);
    }
}

/// The settings of `Tools::render_turntable_mp4`.
#[derive(Clone, Copy, Default)]
pub struct RenderTurntableMp4Tool<'a> {
    /// Destination .mp4 file path.
    pub output_path: &'a str,
    /// Camera elevation angle above scene horizon in degrees (default 18.0).
    pub elevation_degrees: Option<f64>,
    /// Frames per second (12..60, default 24).
    pub fps: Option<i64>,
    /// Number of orbit frames around 360° (8..120, default 24).
    pub frames: Option<i64>,
    /// Video height in pixels (120..1080, default 360).
    pub height: Option<i64>,
    /// Path tracer samples per pixel per frame (2..64, default 12).
    pub spp: Option<i64>,
    /// Video width in pixels (160..1920, default 640).
    pub width: Option<i64>,
}
impl Fields for RenderTurntableMp4Tool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outputPath", &self.output_path);
        out.optional("elevationDegrees", &self.elevation_degrees);
        out.optional("fps", &self.fps);
        out.optional("frames", &self.frames);
        out.optional("height", &self.height);
        out.optional("spp", &self.spp);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::scene_palette_harmonize`.
#[derive(Clone, Copy, Default)]
pub struct ScenePaletteHarmonizeTool<'a> {
    /// Target cinema palette harmony (default 'warmMuseum'). One of: warmMuseum, cyberpunkNeon, nordicMinimal, royalBaroque, noirMonochrome.
    pub palette: Option<&'a str>,
    /// Blend strength toward target palette \[0..1\] (default 0.45).
    pub strength: Option<f64>,
}
impl Fields for ScenePaletteHarmonizeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("palette", &self.palette);
        out.optional("strength", &self.strength);
    }
}

/// The settings of `Tools::object_add_satellite`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddSatelliteTool<'a> {
    /// Spacecraft bus height along Y in meters (0.8..8, default 1.9).
    pub body_length: Option<f64>,
    /// Optional material for slot 0 (gold Kapton MLI bus & parabolic dish).
    pub foil_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Optional material for slot 2 (star-tracker lens, RF emitter & ion glow).
    pub sensor_material: Option<&'a str>,
    /// Optional material for slot 1 (photovoltaic solar array wings).
    pub solar_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Total tip-to-tip solar array wingspan along X in meters (2.4..24, default 7.4).
    pub wing_span: Option<f64>,
}
impl Fields for ObjectAddSatelliteTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bodyLength", &self.body_length);
        out.optional("foilMaterial", &self.foil_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("sensorMaterial", &self.sensor_material);
        out.optional("solarMaterial", &self.solar_material);
        out.optional("translation", &self.translation);
        out.optional("wingSpan", &self.wing_span);
    }
}

/// The settings of `Tools::object_add_lunar_rover`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddLunarRoverTool<'a> {
    /// Optional material for slot 0 (titanium chassis, seats, gold foil & high-gain dish).
    pub chassis_material: Option<&'a str>,
    /// Rover chassis length along Z in meters (1.6..8, default 3.1).
    pub length: Option<f64>,
    /// Optional material for slot 2 (forward LED floodlights & telemetry lenses).
    pub light_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Optional material for slot 1 (4 wide lunar mesh wheels).
    pub wheel_material: Option<&'a str>,
    /// Rover track width along X in meters (1.1..5, default 2.05).
    pub width: Option<f64>,
}
impl Fields for ObjectAddLunarRoverTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("chassisMaterial", &self.chassis_material);
        out.optional("length", &self.length);
        out.optional("lightMaterial", &self.light_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("wheelMaterial", &self.wheel_material);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_clock_tower`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddClockTowerTool<'a> {
    /// Optional material for slot 1 (gilded clock bezels, hour markers, hands & finials).
    pub bronze_material: Option<&'a str>,
    /// Optional material for slot 2 (luminous backlit frosted-opal clock dials).
    pub dial_material: Option<&'a str>,
    /// Total tower height to spire finial in meters (6..60, default 22.0).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Optional material for slot 0 (stone masonry shaft & spire).
    pub stone_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Tower shaft width along X and Z in meters (1.6..16, default 4.2).
    pub width: Option<f64>,
}
impl Fields for ObjectAddClockTowerTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bronzeMaterial", &self.bronze_material);
        out.optional("dialMaterial", &self.dial_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_streetcar`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddStreetcarTool<'a> {
    /// Optional material for slot 0 (painted steel apron, roof & wheels).
    pub body_material: Option<&'a str>,
    /// Optional material for slot 2 (warm Edison cabin windows & cyclops headlamps).
    pub glow_material: Option<&'a str>,
    /// Clerestory roof height in meters (2.2..6, default 3.25).
    pub height: Option<f64>,
    /// Tram body length along Z in meters (3.5..18, default 7.6).
    pub length: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Optional material for slot 1 (teak mullions, brass rails & trolley pole).
    pub trim_material: Option<&'a str>,
    /// Tram width along X in meters (1.4..4.5, default 2.25).
    pub width: Option<f64>,
}
impl Fields for ObjectAddStreetcarTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bodyMaterial", &self.body_material);
        out.optional("glowMaterial", &self.glow_material);
        out.optional("height", &self.height);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("trimMaterial", &self.trim_material);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_biplane`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddBiplaneTool<'a> {
    /// Optional material for slot 0 (painted fuselage & twin biplane wings).
    pub body_material: Option<&'a str>,
    /// Fuselage nose-to-tail length in meters (2..20, default 6.2).
    pub length: Option<f64>,
    /// Optional material for slot 2 (wingtip navigation beacons & wing landing spotlight).
    pub light_material: Option<&'a str>,
    /// Optional material for slot 1 (brushed-aluminum radial cowling, propeller, struts & wheels).
    pub metal_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Upper wingspan along X in meters (2.5..24, default 7.8).
    pub wing_span: Option<f64>,
}
impl Fields for ObjectAddBiplaneTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bodyMaterial", &self.body_material);
        out.optional("length", &self.length);
        out.optional("lightMaterial", &self.light_material);
        out.optional("metalMaterial", &self.metal_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("wingSpan", &self.wing_span);
    }
}

/// The settings of `Tools::object_add_tiffany_lamp`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddTiffanyLampTool<'a> {
    /// Optional material for slot 0 (patinated bronze lily-pad base, stem & finial).
    pub bronze_material: Option<&'a str>,
    /// Optional material for slot 2 (warm glowing Edison tungsten bulb).
    pub bulb_material: Option<&'a str>,
    /// Total lamp height to crown finial in meters (0.28..4, default 0.68).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Optional material for slot 1 (leaded stained-glass dome shade).
    pub shade_material: Option<&'a str>,
    /// Stained-glass dome shade outer radius in meters (0.10..2, default 0.26).
    pub shade_radius: Option<f64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddTiffanyLampTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bronzeMaterial", &self.bronze_material);
        out.optional("bulbMaterial", &self.bulb_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("shadeMaterial", &self.shade_material);
        out.optional("shadeRadius", &self.shade_radius);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_concert_harp`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddConcertHarpTool<'a> {
    /// Optional material for slot 0 (gilded column, scroll crown, neck arch & pedestal).
    pub frame_material: Option<&'a str>,
    /// Total harp height to crown scroll in meters (0.8..5, default 1.88).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Optional material for slot 1 (tapered spruce soundboard resonator).
    pub soundboard_material: Option<&'a str>,
    /// Optional material for slot 2 (24 taut shimmering gold concert strings).
    pub string_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Harp front-to-back span along Z in meters (0.45..3, default 0.98).
    pub width: Option<f64>,
}
impl Fields for ObjectAddConcertHarpTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("frameMaterial", &self.frame_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("soundboardMaterial", &self.soundboard_material);
        out.optional("stringMaterial", &self.string_material);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_observatory_dome`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddObservatoryDomeTool<'a> {
    /// Optional material for slot 1 (ribbed copper/bronze observatory dome).
    pub dome_material: Option<&'a str>,
    /// Total observatory height to dome apex in meters (default 6.4).
    pub height: Option<f64>,
    /// Optional material for slot 0 (neoclassical masonry drum & portico).
    pub masonry_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Rotunda drum radius in meters (1.2..14, default 3.2).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Optional material for slot 2 (tilted brass equatorial refractor barrel).
    pub telescope_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddObservatoryDomeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("domeMaterial", &self.dome_material);
        out.optional("height", &self.height);
        out.optional("masonryMaterial", &self.masonry_material);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("telescopeMaterial", &self.telescope_material);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::camera_create_orbit_ring`.
#[derive(Clone, Copy, Default)]
pub struct CameraCreateOrbitRingTool<'a> {
    /// Distance multiplier relative to scene diagonal (0.6..4.0, default 1.45).
    pub distance_scale: Option<f64>,
    /// Cinema lens focal length in millimeters (18..135, default 35.0).
    pub focal_length_mm: Option<f64>,
    /// Optional camera name prefix (default 'Orbit').
    pub prefix: Option<&'a str>,
}
impl Fields for CameraCreateOrbitRingTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("distanceScale", &self.distance_scale);
        out.optional("focalLengthMM", &self.focal_length_mm);
        out.optional("prefix", &self.prefix);
    }
}

/// The settings of `Tools::scene_export_showcase_bundle`.
#[derive(Clone, Copy, Default)]
pub struct SceneExportShowcaseBundleTool<'a> {
    /// Destination directory path for the showcase bundle.
    pub output_directory: &'a str,
    /// Approved conversion losses. Review before passing all.
    pub allow_loss: Option<&'a [&'a str]>,
    /// Path tracer max ray bounces (2..12, default 6).
    pub bounces: Option<i64>,
    /// Base filename stem (defaults to document name).
    pub bundle_name: Option<&'a str>,
    /// Beauty PNG height in pixels (120..2048, default 600).
    pub height: Option<i64>,
    /// Path tracer samples per pixel (4..128, default 32).
    pub spp: Option<i64>,
    /// Beauty PNG width in pixels (160..2048, default 960).
    pub width: Option<i64>,
}
impl Fields for SceneExportShowcaseBundleTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outputDirectory", &self.output_directory);
        out.optional("allowLoss", &self.allow_loss);
        out.optional("bounces", &self.bounces);
        out.optional("bundleName", &self.bundle_name);
        out.optional("height", &self.height);
        out.optional("spp", &self.spp);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_airship`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddAirshipTool<'a> {
    /// Optional material for slot 1 (brass nose cone, rings, struts & propellers).
    pub brass_material: Option<&'a str>,
    /// Optional material for slot 0 (ribbed airship envelope, fins & gondola hull).
    pub envelope_material: Option<&'a str>,
    /// Optional material for slot 2 (glowing cabin portholes & searchlight).
    pub glow_material: Option<&'a str>,
    /// Total envelope length in meters (4..32, default 10.5).
    pub length: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Maximum envelope radius in meters (0.8..8, default 2.05).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddAirshipTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("brassMaterial", &self.brass_material);
        out.optional("envelopeMaterial", &self.envelope_material);
        out.optional("glowMaterial", &self.glow_material);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_galleon`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddGalleonTool<'a> {
    /// Optional material for slot 2 (gilded bow figurehead, stern gallery & captain's lantern).
    pub gold_material: Option<&'a str>,
    /// Mainmast total height in meters (4.5..26, default 9.5).
    pub height: Option<f64>,
    /// Optional material for slot 0 (flared timber hull, masts & yardarms).
    pub hull_material: Option<&'a str>,
    /// Hull length in meters (5..32, default 11.0).
    pub length: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Optional material for slot 1 (billowing curved canvas sails).
    pub sail_material: Option<&'a str>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Hull beam width in meters (1.6..10, default 3.2).
    pub width: Option<f64>,
}
impl Fields for ObjectAddGalleonTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("goldMaterial", &self.gold_material);
        out.optional("height", &self.height);
        out.optional("hullMaterial", &self.hull_material);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("sailMaterial", &self.sail_material);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_pipe_organ`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddPipeOrganTool<'a> {
    /// Optional material for slot 0 (carved Gothic organ casework & bench).
    pub case_material: Option<&'a str>,
    /// Organ case depth in meters (0.9..6, default 2.0).
    pub depth: Option<f64>,
    /// Total organ tower height in meters (3.2..22, default 7.2).
    pub height: Option<f64>,
    /// Optional material for slot 2 (3-manual keyboards, stop knobs & gilded finials).
    pub keys_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Optional material for slot 1 (35 graduated metal organ pipes).
    pub pipe_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Total organ case width in meters (2.4..16, default 5.4).
    pub width: Option<f64>,
}
impl Fields for ObjectAddPipeOrganTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("caseMaterial", &self.case_material);
        out.optional("depth", &self.depth);
        out.optional("height", &self.height);
        out.optional("keysMaterial", &self.keys_material);
        out.optional("name", &self.name);
        out.optional("pipeMaterial", &self.pipe_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_rose_window`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddRoseWindowTool<'a> {
    /// Stone masonry frame depth in meters (0.12..2.5, default 0.42).
    pub depth: Option<f64>,
    /// Optional material for slot 2 (stained-glass pane disc).
    pub glass_material: Option<&'a str>,
    /// Optional material for slot 1 (gilded collar & outer rosette medallions).
    pub gold_trim_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Outer wheel radius in meters (0.6..12, default 2.6).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Optional material for slot 0 (molded Gothic stone tracery & spokes).
    pub stone_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddRoseWindowTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("depth", &self.depth);
        out.optional("glassMaterial", &self.glass_material);
        out.optional("goldTrimMaterial", &self.gold_trim_material);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::scene_auto_place_on_ground`.
#[derive(Clone, Copy, Default)]
pub struct SceneAutoPlaceOnGroundTool<'a> {
    /// Height of the ground in meters (default 0).
    pub ground_y: Option<f64>,
    /// Objects to set down. Without it, all mesh objects except flat ones.
    pub objects: Option<&'a [&'a str]>,
}
impl Fields for SceneAutoPlaceOnGroundTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("groundY", &self.ground_y);
        out.optional("objects", &self.objects);
    }
}

/// The settings of `Tools::render_pathtraced_contact_sheet`.
#[derive(Clone, Copy, Default)]
pub struct RenderPathtracedContactSheetTool<'a> {
    /// Path tracer max ray bounces (2..10, default 6).
    pub bounces: Option<i64>,
    /// Total contact sheet height in pixels (240..2048, default 600).
    pub height: Option<i64>,
    /// Whether to attach inline base64 PNG image (default true).
    pub include_base64_image: Option<bool>,
    /// Optional destination PNG file path.
    pub output_path: Option<&'a str>,
    /// Path tracer samples per pixel per quadrant (4..64, default 16).
    pub spp: Option<i64>,
    /// Total contact sheet width in pixels (320..2048, default 800).
    pub width: Option<i64>,
}
impl Fields for RenderPathtracedContactSheetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bounces", &self.bounces);
        out.optional("height", &self.height);
        out.optional("includeBase64Image", &self.include_base64_image);
        out.optional("outputPath", &self.output_path);
        out.optional("spp", &self.spp);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_gazebo`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddGazeboTool<'a> {
    /// Total height to cupola spire tip in meters (2.2..18, default 4.8).
    pub height: Option<f64>,
    /// Optional material for slot 1 (columns, scroll arches & finial).
    pub iron_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Pavilion dais radius in meters (1.0..12, default 2.6).
    pub radius: Option<f64>,
    /// Optional material for slot 2 (ribbed cupola dome roof).
    pub roof_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Optional material for slot 0 (stepped marble dais & balustrades).
    pub stone_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddGazeboTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("height", &self.height);
        out.optional("ironMaterial", &self.iron_material);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("roofMaterial", &self.roof_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_pagoda_bridge`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddPagodaBridgeTool<'a> {
    /// Moon-arch rise height in meters (0.35..8, default 1.45).
    pub arch_height: Option<f64>,
    /// Optional material for slot 2 (gilded Giboshi onion finials & crest).
    pub gold_material: Option<&'a str>,
    /// Optional material for slot 1 (curved lacquered handrails & posts).
    pub lacquer_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Total horizontal bridge span in meters (2.5..24, default 6.8).
    pub span: Option<f64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Bridge deck width in meters (0.9..8, default 2.0).
    pub width: Option<f64>,
    /// Optional material for slot 0 (arched timber deck & abutments).
    pub wood_material: Option<&'a str>,
}
impl Fields for ObjectAddPagodaBridgeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("archHeight", &self.arch_height);
        out.optional("goldMaterial", &self.gold_material);
        out.optional("lacquerMaterial", &self.lacquer_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("span", &self.span);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
        out.optional("woodMaterial", &self.wood_material);
    }
}

/// The settings of `Tools::scene_create_studio_backdrop`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreateStudioBackdropTool<'a> {
    /// Linear RGB studio cyclorama color (default soft charcoal \[0.10, 0.11, 0.13\]).
    pub color: Option<Vector>,
    /// Optional backdrop floor depth in meters (auto-sized if omitted).
    pub depth: Option<f64>,
    /// Optional backdrop wall height in meters (auto-sized if omitted).
    pub height: Option<f64>,
    /// Optional object name (default 'StudioCyclorama').
    pub name: Option<&'a str>,
    /// Backdrop surface roughness (0.05..0.98, default 0.72).
    pub roughness: Option<f64>,
    /// Optional backdrop width in meters (auto-sized from scene bounds if omitted).
    pub width: Option<f64>,
}
impl Fields for SceneCreateStudioBackdropTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("color", &self.color);
        out.optional("depth", &self.depth);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("roughness", &self.roughness);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_mayan_pyramid`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddMayanPyramidTool<'a> {
    /// Base footprint width in meters (4..40, default 11.0).
    pub base_width: Option<f64>,
    /// Optional material for slot 1 (carved balustrade ramps, serpent heads & roof comb).
    pub carving_material: Option<&'a str>,
    /// Optional material for slot 2 (blazing temple fire altar & corner braziers).
    pub fire_material: Option<&'a str>,
    /// Total height to temple roof comb in meters (2.8..28, default 7.4).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Optional material for slot 0 (stepped limestone tiers, stairs & temple walls).
    pub stone_material: Option<&'a str>,
    /// Number of stepped pyramid terraces (4..10, default 7).
    pub tiers: Option<i64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddMayanPyramidTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("baseWidth", &self.base_width);
        out.optional("carvingMaterial", &self.carving_material);
        out.optional("fireMaterial", &self.fire_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("tiers", &self.tiers);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_gramophone`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddGramophoneTool<'a> {
    /// Optional material for slot 1 (fluted morning-glory brass horn & crank).
    pub brass_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Uniform scale multiplier (0.3..8.0, default 1.0).
    pub scale: Option<f64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Optional material for slot 2 (78-RPM shellac record platter).
    pub vinyl_material: Option<&'a str>,
    /// Optional material for slot 0 (carved mahogany plinth box).
    pub wood_material: Option<&'a str>,
}
impl Fields for ObjectAddGramophoneTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("brassMaterial", &self.brass_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("vinylMaterial", &self.vinyl_material);
        out.optional("woodMaterial", &self.wood_material);
    }
}

/// The settings of `Tools::object_add_jukebox`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddJukeboxTool<'a> {
    /// Optional material for slot 1 (chrome speaker grille & pilasters).
    pub chrome_material: Option<&'a str>,
    /// Total jukebox height in meters (0.8..4.0, default 1.56).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Optional material for slot 2 (glowing cathedral-arch neon tubes & display).
    pub neon_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Cabinet width in meters (0.42..2.2, default 0.84).
    pub width: Option<f64>,
    /// Optional material for slot 0 (mahogany/walnut cabinet).
    pub wood_material: Option<&'a str>,
}
impl Fields for ObjectAddJukeboxTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("chromeMaterial", &self.chrome_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("neonMaterial", &self.neon_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
        out.optional("woodMaterial", &self.wood_material);
    }
}

/// The settings of `Tools::object_add_espresso_machine`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddEspressoMachineTool<'a> {
    /// Optional material for slot 2 (bakelite handles & gauge dial).
    pub accent_material: Option<&'a str>,
    /// Optional material for slot 1 (brass levers, cup rail & crown finial).
    pub brass_material: Option<&'a str>,
    /// Optional material for slot 0 (mirror-chrome boiler & brew groups).
    pub chrome_material: Option<&'a str>,
    /// Machine height in meters (0.28..1.8, default 0.56).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Machine width in meters (0.32..2.0, default 0.64).
    pub width: Option<f64>,
}
impl Fields for ObjectAddEspressoMachineTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("accentMaterial", &self.accent_material);
        out.optional("brassMaterial", &self.brass_material);
        out.optional("chromeMaterial", &self.chrome_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_hover_bike`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddHoverBikeTool<'a> {
    /// Optional material for slot 0 (aerodynamic cowling & fairing).
    pub body_material: Option<&'a str>,
    /// Optional material for slot 1 (chassis spine, saddle & thrusters).
    pub frame_material: Option<&'a str>,
    /// Optional material for slot 2 (repulsor rings, headlight & plasma exhaust).
    pub glow_material: Option<&'a str>,
    /// Total bike length in meters (1.2..8.0, default 2.65).
    pub length: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Cowling width in meters (0.42..3.0, default 0.86).
    pub width: Option<f64>,
}
impl Fields for ObjectAddHoverBikeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bodyMaterial", &self.body_material);
        out.optional("frameMaterial", &self.frame_material);
        out.optional("glowMaterial", &self.glow_material);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_cyber_kiosk`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddCyberKioskTool<'a> {
    /// Stall depth in meters (1.2..5.0, default 2.0).
    pub depth: Option<f64>,
    /// Awning height in meters (2.2..8.0, default 3.2).
    pub height: Option<f64>,
    /// Optional material for slot 1 (corrugated awning, vent & bar stools).
    pub metal_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Optional material for slot 2 (glowing neon signage & hanging lanterns).
    pub neon_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Optional material for slot 0 (composite stall body & counter).
    pub structure_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Kiosk width in meters (2.0..10.0, default 3.8).
    pub width: Option<f64>,
}
impl Fields for ObjectAddCyberKioskTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("depth", &self.depth);
        out.optional("height", &self.height);
        out.optional("metalMaterial", &self.metal_material);
        out.optional("name", &self.name);
        out.optional("neonMaterial", &self.neon_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("structureMaterial", &self.structure_material);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::scene_duplicate_radial`.
#[derive(Clone, Copy, Default)]
pub struct SceneDuplicateRadialTool<'a> {
    /// Source object name or UUID.
    pub object: &'a str,
    /// World circle center \[x, y, z\] (default \[0, 0, 0\]).
    pub center: Option<Vector>,
    /// Number of copies around the full 360° circle (2..64, default 8).
    pub count: Option<i64>,
    /// Rotate each copy around Y to face the center (default true).
    pub face_center: Option<bool>,
    /// Optional name prefix for generated copies.
    pub name_prefix: Option<&'a str>,
    /// Orbit circle radius in meters (0.1..100, default 4.0).
    pub radius: Option<f64>,
}
impl Fields for SceneDuplicateRadialTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("center", &self.center);
        out.optional("count", &self.count);
        out.optional("faceCenter", &self.face_center);
        out.optional("namePrefix", &self.name_prefix);
        out.optional("radius", &self.radius);
    }
}

/// The settings of `Tools::scene_mirror_object`.
#[derive(Clone, Copy, Default)]
pub struct SceneMirrorObjectTool<'a> {
    /// Source object name or UUID.
    pub object: &'a str,
    /// Mirror plane axis: 'x', 'y', or 'z' (default 'x'). One of: x, y, z.
    pub axis: Option<&'a str>,
    /// Optional name for the mirrored copy.
    pub name: Option<&'a str>,
    /// World coordinate of the mirror plane along the chosen axis (default 0.0).
    pub pivot: Option<f64>,
}
impl Fields for SceneMirrorObjectTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("axis", &self.axis);
        out.optional("name", &self.name);
        out.optional("pivot", &self.pivot);
    }
}

/// The settings of `Tools::object_add_mars_habitat`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddMarsHabitatTool<'a> {
    /// Optional material for slot 1 (titanium plinth, ribs, hatch & comms dish).
    pub frame_material: Option<&'a str>,
    /// Optional material for slot 2 (glowing panoramic observation windows & beacons).
    pub glass_material: Option<&'a str>,
    /// Total dome height in meters (1.4..12.0, default 3.6).
    pub height: Option<f64>,
    /// Optional material for slot 0 (thermal composite dome & airlock shell).
    pub hull_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Dome base radius in meters (1.2..12.0, default 3.2).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddMarsHabitatTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("frameMaterial", &self.frame_material);
        out.optional("glassMaterial", &self.glass_material);
        out.optional("height", &self.height);
        out.optional("hullMaterial", &self.hull_material);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_mech_walker`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddMechWalkerTool<'a> {
    /// Optional material for slot 0 (armored command cockpit & limb plating).
    pub armor_material: Option<&'a str>,
    /// Optional material for slot 1 (titanium hydraulics, joints & autocannon barrels).
    pub frame_material: Option<&'a str>,
    /// Walker height in meters (1.6..12.0, default 3.8).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Optional material for slot 2 (glowing panoramic optic visor & thruster vents).
    pub visor_material: Option<&'a str>,
    /// Shoulder span width in meters (1.0..8.0, default 2.4).
    pub width: Option<f64>,
}
impl Fields for ObjectAddMechWalkerTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("armorMaterial", &self.armor_material);
        out.optional("frameMaterial", &self.frame_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("visorMaterial", &self.visor_material);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::scene_align_to_grid`.
#[derive(Clone, Copy, Default)]
pub struct SceneAlignToGridTool<'a> {
    /// Grid step increment in meters (0.05..50.0, default 1.0).
    pub grid_size: Option<f64>,
    /// Objects to snap (defaults to all visible mesh objects).
    pub objects: Option<&'a [&'a str]>,
    /// Whether to also snap vertical Y coordinate (default false, preserving ground contact).
    pub snap_y: Option<bool>,
}
impl Fields for SceneAlignToGridTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("gridSize", &self.grid_size);
        out.optional("objects", &self.objects);
        out.optional("snapY", &self.snap_y);
    }
}

/// The settings of `Tools::scene_create_rim_backdrop_lights`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreateRimBackdropLightsTool<'a> {
    /// Overall intensity multiplier (0.1..10.0, default 1.0).
    pub intensity_scale: Option<f64>,
    /// Lighting palette preset (default 'warmHero'). One of: sciFi, warmHero, noir, martian.
    pub style: Option<&'a str>,
    /// Optional hero object name or UUID to frame (defaults to all visible meshes).
    pub target_object: Option<&'a str>,
}
impl Fields for SceneCreateRimBackdropLightsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("intensityScale", &self.intensity_scale);
        out.optional("style", &self.style);
        out.optional("targetObject", &self.target_object);
    }
}

/// The settings of `Tools::object_add_viking_longship`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddVikingLongshipTool<'a> {
    /// Midship beam width in meters (0.9..6.0, default 1.85).
    pub beam: Option<f64>,
    /// Optional material for slot 1 (gilded dragon head, gunwale trim, shield bosses & stripe).
    pub bronze_material: Option<&'a str>,
    /// Hull length in meters (3.5..20.0, default 7.8).
    pub length: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Optional material for slot 2 (billowing square sail & round shields).
    pub sail_material: Option<&'a str>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Optional material for slot 0 (oak clinker hull, deck, oars & mast).
    pub timber_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddVikingLongshipTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("beam", &self.beam);
        out.optional("bronzeMaterial", &self.bronze_material);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("sailMaterial", &self.sail_material);
        out.optional("scale", &self.scale);
        out.optional("timberMaterial", &self.timber_material);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_nordic_hall`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddNordicHallTool<'a> {
    /// Hall depth in meters (4.5..24.0, default 9.2).
    pub depth: Option<f64>,
    /// Roof ridge height in meters (4.0..18.0, default 7.4).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Optional material for slot 1 (steep shingled roofs & plinth).
    pub roof_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Hall width in meters (3.2..16.0, default 6.2).
    pub width: Option<f64>,
    /// Optional material for slot 2 (warm glowing hearth windows).
    pub window_material: Option<&'a str>,
    /// Optional material for slot 0 (carved Norse timber & dragon finials).
    pub wood_material: Option<&'a str>,
}
impl Fields for ObjectAddNordicHallTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("depth", &self.depth);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("roofMaterial", &self.roof_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
        out.optional("windowMaterial", &self.window_material);
        out.optional("woodMaterial", &self.wood_material);
    }
}

/// The settings of `Tools::scene_scatter_circle`.
#[derive(Clone, Copy, Default)]
pub struct SceneScatterCircleTool<'a> {
    /// Source object name or UUID.
    pub object: &'a str,
    /// Ring center \[x, y, z\] (default \[0, 0, 0\]).
    pub center: Option<Vector>,
    /// Number of scattered instances (1..128, default 12).
    pub count: Option<i64>,
    /// Inner exclusion radius in meters (default 3.0).
    pub inner_radius: Option<f64>,
    /// Maximum uniform scale multiplier (default 1.35).
    pub max_scale: Option<f64>,
    /// Minimum uniform scale multiplier (default 0.75).
    pub min_scale: Option<f64>,
    /// Outer scatter radius in meters (default 10.0).
    pub outer_radius: Option<f64>,
    /// Deterministic RNG seed (default 650).
    pub seed: Option<i64>,
}
impl Fields for SceneScatterCircleTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("center", &self.center);
        out.optional("count", &self.count);
        out.optional("innerRadius", &self.inner_radius);
        out.optional("maxScale", &self.max_scale);
        out.optional("minScale", &self.min_scale);
        out.optional("outerRadius", &self.outer_radius);
        out.optional("seed", &self.seed);
    }
}

/// The settings of `Tools::camera_create_dolly_zoom_clip`.
#[derive(Clone, Copy, Default)]
pub struct CameraCreateDollyZoomClipTool<'a> {
    /// Animation clip name (default 'CinemaPushIn').
    pub clip_name: Option<&'a str>,
    /// Ending distance multiplier (default 1.9).
    pub end_distance_scale: Option<f64>,
    /// Frame rate (24/30/60, default 24).
    pub fps: Option<i64>,
    /// Total clip frames (12..480, default 72).
    pub frame_count: Option<i64>,
    /// Starting distance multiplier (default 3.6).
    pub start_distance_scale: Option<f64>,
    /// Optional hero object name or UUID (defaults to visible scene bounds).
    pub target_object: Option<&'a str>,
}
impl Fields for CameraCreateDollyZoomClipTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("clipName", &self.clip_name);
        out.optional("endDistanceScale", &self.end_distance_scale);
        out.optional("fps", &self.fps);
        out.optional("frameCount", &self.frame_count);
        out.optional("startDistanceScale", &self.start_distance_scale);
        out.optional("targetObject", &self.target_object);
    }
}

/// The settings of `Tools::object_add_celestial_astrolabe`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddCelestialAstrolabeTool<'a> {
    /// Optional material for slot 1 (graduated brass armillary rings & spire).
    pub brass_material: Option<&'a str>,
    /// Optional material for slot 2 (radiant solar core & planetary orbs).
    pub core_material: Option<&'a str>,
    /// Total monument height in meters (1.4..10.0, default 3.4).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Optional material for slot 0 (stepped pedestal base & ringed planet).
    pub pedestal_material: Option<&'a str>,
    /// Outer meridian ring radius in meters (0.5..5.0, default 1.35).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddCelestialAstrolabeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("brassMaterial", &self.brass_material);
        out.optional("coreMaterial", &self.core_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("pedestalMaterial", &self.pedestal_material);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_victorian_carousel`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddVictorianCarouselTool<'a> {
    /// Optional material for slot 0 (canopy roof, deck & carousel horses).
    pub canopy_material: Option<&'a str>,
    /// Optional material for slot 2 (24 carnival marquee bulbs & organ mirrors).
    pub glow_material: Option<&'a str>,
    /// Optional material for slot 1 (gilded brass poles, cornice & spire).
    pub gold_material: Option<&'a str>,
    /// Pavilion height in meters (2.4..12.0, default 4.8).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Pavilion radius in meters (1.5..9.0, default 3.2).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddVictorianCarouselTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("canopyMaterial", &self.canopy_material);
        out.optional("glowMaterial", &self.glow_material);
        out.optional("goldMaterial", &self.gold_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::scene_replace_object_materials`.
#[derive(Clone, Copy, Default)]
pub struct SceneReplaceObjectMaterialsTool<'a> {
    /// Target mesh object name or UUID.
    pub object: &'a str,
    /// Ordered list of materials to assign to slots 0..N-1.
    pub slots: &'a [&'a str],
}
impl Fields for SceneReplaceObjectMaterialsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("slots", &self.slots);
    }
}

/// The settings of `Tools::scene_create_showcase_pedestal`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreateShowcasePedestalTool<'a> {
    /// Hero object name or UUID to elevate onto the pedestal.
    pub target_object: &'a str,
    /// Pedestal height in meters (0.2..3.0, default 0.72).
    pub height: Option<f64>,
    /// Radial margin multiplier around hero footprint (1.1..3.0, default 1.35).
    pub margin_scale: Option<f64>,
    /// Optional pedestal material name or UUID.
    pub material: Option<&'a str>,
    /// Optional pedestal object name.
    pub name: Option<&'a str>,
}
impl Fields for SceneCreateShowcasePedestalTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("targetObject", &self.target_object);
        out.optional("height", &self.height);
        out.optional("marginScale", &self.margin_scale);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
    }
}

/// The settings of `Tools::object_add_mediterranean_villa`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddMediterraneanVillaTool<'a> {
    /// Villa depth in meters (3.5..16.0, default 6.2).
    pub depth: Option<f64>,
    /// Optional material for slot 1 (Aegean dome, barrel-tile roof & shutters).
    pub dome_roof_material: Option<&'a str>,
    /// Total dome height in meters (3.6..16.0, default 6.8).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Optional material for slot 0 (whitewashed Cycladic plaster & arches).
    pub stucco_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Villa width in meters (4.0..20.0, default 8.4).
    pub width: Option<f64>,
    /// Optional material for slot 2 (warm glowing evening interior windows).
    pub window_material: Option<&'a str>,
}
impl Fields for ObjectAddMediterraneanVillaTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("depth", &self.depth);
        out.optional("domeRoofMaterial", &self.dome_roof_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stuccoMaterial", &self.stucco_material);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
        out.optional("windowMaterial", &self.window_material);
    }
}

/// The settings of `Tools::object_add_baroque_carriage`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddBaroqueCarriageTool<'a> {
    /// Optional material for slot 0 (lacquered royal coach cabin & roof).
    pub cabin_material: Option<&'a str>,
    /// Optional material for slot 1 (24k gilded wheels, C-springs & roof crown).
    pub gold_material: Option<&'a str>,
    /// Total crown height in meters (1.6..6.0, default 2.65).
    pub height: Option<f64>,
    /// Optional material for slot 2 (glowing cabin windows & twin coach lanterns).
    pub lantern_material: Option<&'a str>,
    /// Coach chassis length in meters (2.4..10.0, default 4.4).
    pub length: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddBaroqueCarriageTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("cabinMaterial", &self.cabin_material);
        out.optional("goldMaterial", &self.gold_material);
        out.optional("height", &self.height);
        out.optional("lanternMaterial", &self.lantern_material);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::scene_clone_object_grid`.
#[derive(Clone, Copy, Default)]
pub struct SceneCloneObjectGridTool<'a> {
    /// Source object name or UUID.
    pub object: &'a str,
    /// Center the grid around the source object's position (default true).
    pub centered: Option<bool>,
    /// Number of columns along X (1..16, default 3).
    pub columns: Option<i64>,
    /// Number of rows along Z (1..16, default 3).
    pub rows: Option<i64>,
    /// Column spacing along X in meters (default 3.0).
    pub spacing_x: Option<f64>,
    /// Row spacing along Z in meters (default 3.0).
    pub spacing_z: Option<f64>,
}
impl Fields for SceneCloneObjectGridTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("centered", &self.centered);
        out.optional("columns", &self.columns);
        out.optional("rows", &self.rows);
        out.optional("spacingX", &self.spacing_x);
        out.optional("spacingZ", &self.spacing_z);
    }
}

/// The settings of `Tools::scene_apply_studio_look`.
#[derive(Clone, Copy, Default)]
pub struct SceneApplyStudioLookTool<'a> {
    /// Curated studio mood preset. One of: mediterraneanSunset, cyberNoir, nordicForest, marsFrontier, palaceCandlelight, studioClean.
    pub look: &'a str,
}
impl Fields for SceneApplyStudioLookTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("look", &self.look);
    }
}

/// The settings of `Tools::object_add_atlantis_temple`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddAtlantisTempleTool<'a> {
    /// Optional material for slot 2 (glowing power crystal & dome oculus).
    pub crystal_material: Option<&'a str>,
    /// Optional material for slot 1 (gilded bronze dome ribs, capitals & trident).
    pub gold_material: Option<&'a str>,
    /// Dome crown height in meters (3.6..18.0, default 7.2).
    pub height: Option<f64>,
    /// Optional material for slot 0 (marble stylobate, columns & entablature).
    pub marble_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Tholos stylobate radius in meters (2.0..12.0, default 4.2).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddAtlantisTempleTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("crystalMaterial", &self.crystal_material);
        out.optional("goldMaterial", &self.gold_material);
        out.optional("height", &self.height);
        out.optional("marbleMaterial", &self.marble_material);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_guardian_dragon`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddGuardianDragonTool<'a> {
    /// Optional material for slot 1 (gilded horns, wing bones & plinth trim).
    pub accent_material: Option<&'a str>,
    /// Optional material for slot 0 (sculpted dragon body & wings).
    pub body_material: Option<&'a str>,
    /// Optional material for slot 2 (glowing dragon eyes & heart crystal).
    pub eye_material: Option<&'a str>,
    /// Monument height in meters (1.8..12.0, default 3.8).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Outstretched wingspan in meters (2.0..14.0, default 4.6).
    pub wingspan: Option<f64>,
}
impl Fields for ObjectAddGuardianDragonTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("accentMaterial", &self.accent_material);
        out.optional("bodyMaterial", &self.body_material);
        out.optional("eyeMaterial", &self.eye_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("wingspan", &self.wingspan);
    }
}

/// The settings of `Tools::scene_export_glb_and_usdz`.
#[derive(Clone, Copy, Default)]
pub struct SceneExportGlbAndUsdzTool<'a> {
    /// Destination folder path.
    pub output_directory: &'a str,
    /// Approved conversion losses. Review before passing all.
    pub allow_loss: Option<&'a [&'a str]>,
    /// Optional output filename stem (defaults to scene name).
    pub base_name: Option<&'a str>,
}
impl Fields for SceneExportGlbAndUsdzTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outputDirectory", &self.output_directory);
        out.optional("allowLoss", &self.allow_loss);
        out.optional("baseName", &self.base_name);
    }
}

/// The settings of `Tools::object_add_vintage_motorcycle`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddVintageMotorcycleTool<'a> {
    /// Optional material for slot 0 (teardrop tank, mudguard & quilted saddle).
    pub body_material: Option<&'a str>,
    /// Optional material for slot 1 (chrome forks, engine, twin exhausts & spoked wheels).
    pub chrome_material: Option<&'a str>,
    /// Handlebar height in meters (0.75..3.0, default 1.15).
    pub height: Option<f64>,
    /// Optional material for slot 2 (glowing vintage headlamp & tail lamp).
    pub lamp_material: Option<&'a str>,
    /// Motorcycle wheelbase length in meters (1.4..5.0, default 2.25).
    pub length: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddVintageMotorcycleTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bodyMaterial", &self.body_material);
        out.optional("chromeMaterial", &self.chrome_material);
        out.optional("height", &self.height);
        out.optional("lampMaterial", &self.lamp_material);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_swiss_chalet`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddSwissChaletTool<'a> {
    /// Chalet depth in meters (4.0..18.0, default 7.4).
    pub depth: Option<f64>,
    /// Roof ridge height in meters (4.0..16.0, default 6.8).
    pub height: Option<f64>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Optional material for slot 1 (alpine stone base, chimney & snow-capped roof).
    pub roof_stone_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Optional material for slot 0 (carved timber walls, balcony & rafters).
    pub timber_material: Option<&'a str>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Chalet width in meters (4.2..20.0, default 8.4).
    pub width: Option<f64>,
    /// Optional material for slot 2 (warm glowing hearth windows).
    pub window_material: Option<&'a str>,
}
impl Fields for ObjectAddSwissChaletTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("depth", &self.depth);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("roofStoneMaterial", &self.roof_stone_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("timberMaterial", &self.timber_material);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
        out.optional("windowMaterial", &self.window_material);
    }
}

/// The settings of `Tools::scene_normalize_scale`.
#[derive(Clone, Copy, Default)]
pub struct SceneNormalizeScaleTool<'a> {
    /// Target object name or UUID.
    pub object: &'a str,
    /// Desired world-space vertical height in meters (0.01..500.0).
    pub target_height_meters: f64,
    /// Snap object base back to its original Y minimum after scaling (default true).
    pub keep_grounded: Option<bool>,
}
impl Fields for SceneNormalizeScaleTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("targetHeightMeters", &self.target_height_meters);
        out.optional("keepGrounded", &self.keep_grounded);
    }
}

/// The settings of `Tools::scene_rename_objects_batch`.
#[derive(Clone, Copy)]
pub struct SceneRenameObjectsBatchTool<'a> {
    /// List of {object, newName} rename pairs.
    pub renames: &'a Json,
}
impl Fields for SceneRenameObjectsBatchTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("renames", &self.renames);
    }
}

/// The settings of `Tools::object_add_taj_mahal`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddTajMahalTool<'a> {
    /// Optional material for slot 1 (gilded lotus finials & inlaid frieze trims).
    pub gold_material: Option<&'a str>,
    /// Central onion dome apex height in meters (5.5..26.0, default 11.5).
    pub height: Option<f64>,
    /// Optional material for slot 0 (marble mausoleum, onion dome & minarets).
    pub marble_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Terrace width in meters (6.0..32.0, default 14.0).
    pub width: Option<f64>,
    /// Optional material for slot 2 (warm glowing recessed iwan archways).
    pub window_material: Option<&'a str>,
}
impl Fields for ObjectAddTajMahalTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("goldMaterial", &self.gold_material);
        out.optional("height", &self.height);
        out.optional("marbleMaterial", &self.marble_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
        out.optional("windowMaterial", &self.window_material);
    }
}

/// The settings of `Tools::object_add_suspension_bridge`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddSuspensionBridgeTool<'a> {
    /// Optional material for slot 1 (piers, roadway deck & suspenders).
    pub deck_material: Option<&'a str>,
    /// Optional material for slot 2 (glowing roadway beacons & tower strobes).
    pub lamp_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Total bridge span length along X in meters (10.0..60.0, default 24.0).
    pub span: Option<f64>,
    /// Optional material for slot 0 (Art-Deco steel towers & catenary main cables).
    pub steel_material: Option<&'a str>,
    /// Stepped portal tower height in meters (4.5..24.0, default 9.5).
    pub tower_height: Option<f64>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddSuspensionBridgeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("deckMaterial", &self.deck_material);
        out.optional("lampMaterial", &self.lamp_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("span", &self.span);
        out.optional("steelMaterial", &self.steel_material);
        out.optional("towerHeight", &self.tower_height);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_imperial_gate`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddImperialGateTool<'a> {
    /// Central roof peak height in meters (2.8..12.0, default 5.6).
    pub height: Option<f64>,
    /// Optional material for slot 2 (suspended glowing silk lanterns).
    pub lantern_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Optional material for slot 0 (vermilion columns & carved plinths).
    pub pillar_material: Option<&'a str>,
    /// Optional material for slot 1 (glazed upturned roofs & gilded brackets).
    pub roof_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Gate span width in meters (3.6..16.0, default 7.4).
    pub width: Option<f64>,
}
impl Fields for ObjectAddImperialGateTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("height", &self.height);
        out.optional("lanternMaterial", &self.lantern_material);
        out.optional("name", &self.name);
        out.optional("pillarMaterial", &self.pillar_material);
        out.optional("roofMaterial", &self.roof_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_royal_crown`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddRoyalCrownTool<'a> {
    /// Optional material for slot 1 (24k sovereign gold circlet, arches & cross).
    pub gold_material: Option<&'a str>,
    /// Total cushion-to-cross height in meters (0.28..4.0, default 0.78).
    pub height: Option<f64>,
    /// Optional material for slot 2 (crown jewels & crowning orb).
    pub jewel_material: Option<&'a str>,
    /// Optional object name.
    pub name: Option<&'a str>,
    /// Circlet radius in meters (0.20..3.0, default 0.55).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World translation \[x, y, z\].
    pub translation: Option<Vector>,
    /// Optional material for slot 0 (tufted velvet cushion & cap).
    pub velvet_material: Option<&'a str>,
}
impl Fields for ObjectAddRoyalCrownTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("goldMaterial", &self.gold_material);
        out.optional("height", &self.height);
        out.optional("jewelMaterial", &self.jewel_material);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("velvetMaterial", &self.velvet_material);
    }
}

/// The settings of `Tools::scene_focus_camera_on_object`.
#[derive(Clone, Copy, Default)]
pub struct SceneFocusCameraOnObjectTool<'a> {
    /// Hero object name or UUID.
    pub object: &'a str,
    /// Horizontal orbit angle in degrees (default 28).
    pub azimuth_degrees: Option<f64>,
    /// Optional camera name.
    pub camera_name: Option<&'a str>,
    /// Distance multiplier relative to hero radius (default 3.0).
    pub distance_scale: Option<f64>,
    /// Vertical elevation angle in degrees (default 18).
    pub elevation_degrees: Option<f64>,
    /// Lens focal length in mm (18..200, default 50).
    pub focal_length_mm: Option<f64>,
}
impl Fields for SceneFocusCameraOnObjectTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("azimuthDegrees", &self.azimuth_degrees);
        out.optional("cameraName", &self.camera_name);
        out.optional("distanceScale", &self.distance_scale);
        out.optional("elevationDegrees", &self.elevation_degrees);
        out.optional("focalLengthMM", &self.focal_length_mm);
    }
}

/// The settings of `Tools::scene_create_reflection_pool`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreateReflectionPoolTool<'a> {
    /// Pool length along Z in meters (default 10.0).
    pub length: Option<f64>,
    /// Optional custom marble rim material.
    pub rim_material: Option<&'a str>,
    /// Optional monument object name or UUID to place the reflecting pool in front of (+Z).
    pub target_object: Option<&'a str>,
    /// Optional custom water material.
    pub water_material: Option<&'a str>,
    /// Pool width in meters (default 5.5).
    pub width: Option<f64>,
}
impl Fields for SceneCreateReflectionPoolTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("length", &self.length);
        out.optional("rimMaterial", &self.rim_material);
        out.optional("targetObject", &self.target_object);
        out.optional("waterMaterial", &self.water_material);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_dutch_windmill`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddDutchWindmillTool<'a> {
    /// Material for slot 2 (sail cloth & stone plinth).
    pub canvas_material: Option<&'a str>,
    /// Total tower height in meters (default 6.4).
    pub height: Option<f64>,
    /// Object name (default DutchWindmill).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Tip-to-tip wind-sail span in meters (default 4.6).
    pub sail_span: Option<f64>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 1 (gallery, beams & sail spars).
    pub timber_material: Option<&'a str>,
    /// Material for slot 0 (tower & thatched cap).
    pub tower_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddDutchWindmillTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("canvasMaterial", &self.canvas_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("sailSpan", &self.sail_span);
        out.optional("scale", &self.scale);
        out.optional("timberMaterial", &self.timber_material);
        out.optional("towerMaterial", &self.tower_material);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_crystal_fountain`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddCrystalFountainTool<'a> {
    /// Material for slot 1 (brass coping & spire).
    pub brass_material: Option<&'a str>,
    /// Total height in meters (default 3.6).
    pub height: Option<f64>,
    /// Object name (default CrystalFountain).
    pub name: Option<&'a str>,
    /// Basin radius in meters (default 2.6).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 0 (stone basin & bowls).
    pub stone_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Material for slot 2 (crystal water & glowing arcs).
    pub water_material: Option<&'a str>,
}
impl Fields for ObjectAddCrystalFountainTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("brassMaterial", &self.brass_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("translation", &self.translation);
        out.optional("waterMaterial", &self.water_material);
    }
}

/// The settings of `Tools::scene_duplicate_along_line`.
#[derive(Clone, Copy, Default)]
pub struct SceneDuplicateAlongLineTool<'a> {
    /// Source object name or UUID.
    pub object: &'a str,
    /// Number of duplicates to create (1..64, default 5).
    pub count: Option<i64>,
    /// Optional end position \[x, y, z\]. If omitted, uses `step` offset per copy.
    pub end: Option<Vector>,
    /// Optional name prefix for duplicates.
    pub name_prefix: Option<&'a str>,
    /// Optional start position \[x, y, z\] (defaults to source object's translation).
    pub start: Option<Vector>,
    /// Per-copy offset \[dx, dy, dz\] when `end` is not provided (default \[2.0, 0, 0\]).
    pub step: Option<Vector>,
    /// Optional incremental Y rotation in degrees per duplicate (default 0).
    pub yaw_step_degrees: Option<f64>,
}
impl Fields for SceneDuplicateAlongLineTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("count", &self.count);
        out.optional("end", &self.end);
        out.optional("namePrefix", &self.name_prefix);
        out.optional("start", &self.start);
        out.optional("step", &self.step);
        out.optional("yawStepDegrees", &self.yaw_step_degrees);
    }
}

/// The settings of `Tools::scene_batch_set_visibility`.
#[derive(Clone, Copy, Default)]
pub struct SceneBatchSetVisibilityTool<'a> {
    /// Target visibility state (true = show, false = hide).
    pub visible: bool,
    /// Optional explicit list of object names or UUIDs.
    pub objects: Option<&'a [&'a str]>,
    /// Optional case-insensitive name prefix to match objects (e.g. 'Lamp_').
    pub prefix: Option<&'a str>,
}
impl Fields for SceneBatchSetVisibilityTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("visible", &self.visible);
        out.optional("objects", &self.objects);
        out.optional("prefix", &self.prefix);
    }
}

/// The settings of `Tools::object_add_tulip_bed`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddTulipBedTool<'a> {
    /// Bed depth in meters (default 1.6).
    pub depth: Option<f64>,
    /// Object name (default TulipFlowerBed).
    pub name: Option<&'a str>,
    /// Material for slot 2 (tulip petals).
    pub petal_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Number of flower rows (2..6, default 3).
    pub rows: Option<i64>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 0 (garden soil & edging).
    pub soil_material: Option<&'a str>,
    /// Material for slot 1 (emerald stems & leaves).
    pub stem_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Bed width in meters (default 3.2).
    pub width: Option<f64>,
}
impl Fields for ObjectAddTulipBedTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("depth", &self.depth);
        out.optional("name", &self.name);
        out.optional("petalMaterial", &self.petal_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("rows", &self.rows);
        out.optional("scale", &self.scale);
        out.optional("soilMaterial", &self.soil_material);
        out.optional("stemMaterial", &self.stem_material);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_roman_aqueduct`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddRomanAqueductTool<'a> {
    /// Number of lower-tier grand arches (2..10, default 4).
    pub arches: Option<i64>,
    /// Total height in meters (default 6.2).
    pub height: Option<f64>,
    /// Total span length in meters (default 16.0).
    pub length: Option<f64>,
    /// Object name (default RomanAqueduct).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 0 (carved stone piers & spandrels).
    pub stone_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Material for slot 1 (keystones & cornice ledges).
    pub trim_material: Option<&'a str>,
    /// Material for slot 2 (top water channel).
    pub water_material: Option<&'a str>,
}
impl Fields for ObjectAddRomanAqueductTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("arches", &self.arches);
        out.optional("height", &self.height);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("translation", &self.translation);
        out.optional("trimMaterial", &self.trim_material);
        out.optional("waterMaterial", &self.water_material);
    }
}

/// The settings of `Tools::scene_create_boulevard`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreateBoulevardTool<'a> {
    /// Source object name or UUID.
    pub object: &'a str,
    /// Optional center axis X coordinate (default 0.0).
    pub center_x: Option<f64>,
    /// Rotate left/right copies by +/-90 deg to face the boulevard axis (default false).
    pub face_inward: Option<bool>,
    /// Lateral X offset from center axis in meters (default 4.5).
    pub half_width: Option<f64>,
    /// Optional prefix for created boulevard instances.
    pub name_prefix: Option<&'a str>,
    /// Number of left/right pairs to generate (1..24, default 4).
    pub pairs: Option<i64>,
    /// Starting Z coordinate (default 2.0).
    pub start_z: Option<f64>,
    /// Z spacing step between pairs (default -3.2).
    pub step_z: Option<f64>,
    /// Optional Y elevation override.
    pub y: Option<f64>,
}
impl Fields for SceneCreateBoulevardTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("centerX", &self.center_x);
        out.optional("faceInward", &self.face_inward);
        out.optional("halfWidth", &self.half_width);
        out.optional("namePrefix", &self.name_prefix);
        out.optional("pairs", &self.pairs);
        out.optional("startZ", &self.start_z);
        out.optional("stepZ", &self.step_z);
        out.optional("y", &self.y);
    }
}

/// The settings of `Tools::scene_compare_render_modes`.
#[derive(Clone, Copy, Default)]
pub struct SceneCompareRenderModesTool<'a> {
    /// Directory path where raster.png and pathtracer.png will be saved.
    pub output_directory: &'a str,
    /// Optional camera name or UUID.
    pub camera: Option<&'a str>,
    /// Image height in pixels (default 300).
    pub height: Option<i64>,
    /// Path tracer samples per pixel (default 16).
    pub spp: Option<i64>,
    /// Image width in pixels (default 480).
    pub width: Option<i64>,
}
impl Fields for SceneCompareRenderModesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outputDirectory", &self.output_directory);
        out.optional("camera", &self.camera);
        out.optional("height", &self.height);
        out.optional("spp", &self.spp);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_cyber_monorail`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddCyberMonorailTool<'a> {
    /// Material for slot 1 (tinted panoramic windows & nose glass).
    pub glass_material: Option<&'a str>,
    /// Material for slot 0 (aerospace titanium hull & guideway).
    pub hull_material: Option<&'a str>,
    /// Train length in meters (default 16.0).
    pub length: Option<f64>,
    /// Object name (default CyberMonorail).
    pub name: Option<&'a str>,
    /// Material for slot 2 (glowing maglev rail & headlight strips).
    pub neon_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddCyberMonorailTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("glassMaterial", &self.glass_material);
        out.optional("hullMaterial", &self.hull_material);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("neonMaterial", &self.neon_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_holo_billboard_tower`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddHoloBillboardTowerTool<'a> {
    /// Total tower height in meters (default 12.0).
    pub height: Option<f64>,
    /// Object name (default HoloBillboardTower).
    pub name: Option<&'a str>,
    /// Material for slot 2 (neon bezel & summit beacon).
    pub neon_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 1 (holographic display screens).
    pub screen_material: Option<&'a str>,
    /// Material for slot 0 (dark steel truss frame).
    pub steel_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddHoloBillboardTowerTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("neonMaterial", &self.neon_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("screenMaterial", &self.screen_material);
        out.optional("steelMaterial", &self.steel_material);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::scene_randomize_transforms`.
#[derive(Clone, Copy, Default)]
pub struct SceneRandomizeTransformsTool<'a> {
    /// Optional explicit list of object names or UUIDs.
    pub objects: Option<&'a [&'a str]>,
    /// Max +/- \[dx, dy, dz\] meters jitter (default \[0.25, 0.0, 0.25\]).
    pub position_jitter: Option<Vector>,
    /// Optional case-insensitive name prefix to match objects.
    pub prefix: Option<&'a str>,
    /// Max +/- proportional uniform scale factor (default 0.12).
    pub scale_jitter: Option<f64>,
    /// Deterministic RNG seed (default 42).
    pub seed: Option<i64>,
    /// Max +/- yaw rotation jitter in degrees (default 15.0).
    pub yaw_jitter_degrees: Option<f64>,
}
impl Fields for SceneRandomizeTransformsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("objects", &self.objects);
        out.optional("positionJitter", &self.position_jitter);
        out.optional("prefix", &self.prefix);
        out.optional("scaleJitter", &self.scale_jitter);
        out.optional("seed", &self.seed);
        out.optional("yawJitterDegrees", &self.yaw_jitter_degrees);
    }
}

/// The settings of `Tools::scene_create_neon_skyline`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreateNeonSkylineTool<'a> {
    /// Optional custom rooftop beacon material.
    pub beacon_material: Option<&'a str>,
    /// Number of skyline towers (3..24, default 9).
    pub count: Option<i64>,
    /// Optional custom facade material (defaults to auto-created NeonRainSkylineGlass).
    pub facade_material: Option<&'a str>,
    /// Maximum tower height in meters (default 24.0).
    pub max_height: Option<f64>,
    /// Minimum tower height in meters (default 11.0).
    pub min_height: Option<f64>,
    /// Optional name prefix (default SkylineTower).
    pub name_prefix: Option<&'a str>,
    /// Deterministic layout seed (default 73).
    pub seed: Option<i64>,
    /// Total horizontal skyline span along X in meters (default 46.0).
    pub span_width: Option<f64>,
    /// Base Z depth for the skyline backdrop (default -28.0).
    pub z_position: Option<f64>,
}
impl Fields for SceneCreateNeonSkylineTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("beaconMaterial", &self.beacon_material);
        out.optional("count", &self.count);
        out.optional("facadeMaterial", &self.facade_material);
        out.optional("maxHeight", &self.max_height);
        out.optional("minHeight", &self.min_height);
        out.optional("namePrefix", &self.name_prefix);
        out.optional("seed", &self.seed);
        out.optional("spanWidth", &self.span_width);
        out.optional("zPosition", &self.z_position);
    }
}

/// The settings of `Tools::object_add_venetian_palazzo`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddVenetianPalazzoTool<'a> {
    /// Total palazzo height in meters (default 7.8).
    pub height: Option<f64>,
    /// Material for slot 1 (Istrian marble columns, balcony & cornices).
    pub marble_material: Option<&'a str>,
    /// Object name (default VenetianPalazzo).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Material for slot 0 (fresco stucco walls & roof).
    pub wall_material: Option<&'a str>,
    /// Facade width in meters (default 8.4).
    pub width: Option<f64>,
    /// Material for slot 2 (glowing warm salon windows).
    pub window_material: Option<&'a str>,
}
impl Fields for ObjectAddVenetianPalazzoTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("height", &self.height);
        out.optional("marbleMaterial", &self.marble_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("wallMaterial", &self.wall_material);
        out.optional("width", &self.width);
        out.optional("windowMaterial", &self.window_material);
    }
}

/// The settings of `Tools::object_add_bell_campanile`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddBellCampanileTool<'a> {
    /// Material for slot 0 (terracotta brick shaft).
    pub brick_material: Option<&'a str>,
    /// Total tower height in meters (default 14.8).
    pub height: Option<f64>,
    /// Material for slot 1 (marble plinth, belfry & attic).
    pub marble_material: Option<&'a str>,
    /// Object name (default BellCampanile).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 2 (patina copper spire & bronze bell).
    pub spire_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddBellCampanileTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("brickMaterial", &self.brick_material);
        out.optional("height", &self.height);
        out.optional("marbleMaterial", &self.marble_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("spireMaterial", &self.spire_material);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::scene_align_objects_row`.
#[derive(Clone, Copy, Default)]
pub struct SceneAlignObjectsRowTool<'a> {
    /// Row axis: 'x' or 'z' (default 'x'). One of: x, z.
    pub axis: Option<&'a str>,
    /// Gap in meters between adjacent object bounding boxes (default 0.5).
    pub gap: Option<f64>,
    /// Optional explicit ordered list of object names or UUIDs.
    pub objects: Option<&'a [&'a str]>,
    /// Optional case-insensitive name prefix to match objects.
    pub prefix: Option<&'a str>,
    /// Optional starting coordinate along the chosen axis (default centered around 0).
    pub start_coordinate: Option<f64>,
}
impl Fields for SceneAlignObjectsRowTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("axis", &self.axis);
        out.optional("gap", &self.gap);
        out.optional("objects", &self.objects);
        out.optional("prefix", &self.prefix);
        out.optional("startCoordinate", &self.start_coordinate);
    }
}

/// The settings of `Tools::scene_create_canal_corridor`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreateCanalCorridorTool<'a> {
    /// Water channel width between quays in meters (default 8.4).
    pub canal_width: Option<f64>,
    /// Corridor length along Z in meters (default 44.0).
    pub length: Option<f64>,
    /// Optional custom mooring post material.
    pub post_material: Option<&'a str>,
    /// Optional custom quay stone material.
    pub quay_material: Option<&'a str>,
    /// Sidewalk quay width on each side in meters (default 10.0).
    pub quay_width: Option<f64>,
    /// Optional custom canal water material.
    pub water_material: Option<&'a str>,
}
impl Fields for SceneCreateCanalCorridorTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("canalWidth", &self.canal_width);
        out.optional("length", &self.length);
        out.optional("postMaterial", &self.post_material);
        out.optional("quayMaterial", &self.quay_material);
        out.optional("quayWidth", &self.quay_width);
        out.optional("waterMaterial", &self.water_material);
    }
}

/// The settings of `Tools::object_add_eiffel_tower`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddEiffelTowerTool<'a> {
    /// Material for slot 2 (champagne deck lights & summit lighthouse beacon).
    pub beacon_material: Option<&'a str>,
    /// Total tower height in meters (default 17.5).
    pub height: Option<f64>,
    /// Material for slot 0 (wrought iron lattice & spire).
    pub iron_material: Option<&'a str>,
    /// Object name (default EiffelIronTower).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Material for slot 1 (base footings, decorative arches & deck railings).
    pub trim_material: Option<&'a str>,
}
impl Fields for ObjectAddEiffelTowerTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("beaconMaterial", &self.beacon_material);
        out.optional("height", &self.height);
        out.optional("ironMaterial", &self.iron_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("trimMaterial", &self.trim_material);
    }
}

/// The settings of `Tools::object_add_astral_portal`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddAstralPortalTool<'a> {
    /// Material for slot 1 (gilded chevron housings & step trim).
    pub chevron_material: Option<&'a str>,
    /// Object name (default AstralPortal).
    pub name: Option<&'a str>,
    /// Portal ring radius in meters (default 3.2).
    pub radius: Option<f64>,
    /// Material for slot 0 (carved portal ring & dais).
    pub ring_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Material for slot 2 (quantum aurora plasma event horizon).
    pub vortex_material: Option<&'a str>,
}
impl Fields for ObjectAddAstralPortalTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("chevronMaterial", &self.chevron_material);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("ringMaterial", &self.ring_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("vortexMaterial", &self.vortex_material);
    }
}

/// The settings of `Tools::scene_auto_compose_hero_shot`.
#[derive(Clone, Copy, Default)]
pub struct SceneAutoComposeHeroShotTool<'a> {
    /// Horizontal camera angle around Y in degrees (default 28.0).
    pub azimuth_degrees: Option<f64>,
    /// Name for the composed hero camera (default AutoHeroCam).
    pub camera_name: Option<&'a str>,
    /// Optional Cinema Color Grading LUT (default kodak2383).
    pub color_look: Option<&'a str>,
    /// Vertical elevation angle in degrees (default 18.0).
    pub elevation_degrees: Option<f64>,
    /// Cinema lens focal length in mm (default 35.0).
    pub focal_length_mm: Option<f64>,
}
impl Fields for SceneAutoComposeHeroShotTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("azimuthDegrees", &self.azimuth_degrees);
        out.optional("cameraName", &self.camera_name);
        out.optional("colorLook", &self.color_look);
        out.optional("elevationDegrees", &self.elevation_degrees);
        out.optional("focalLengthMM", &self.focal_length_mm);
    }
}

/// The settings of `Tools::scene_export_all_formats`.
#[derive(Clone, Copy, Default)]
pub struct SceneExportAllFormatsTool<'a> {
    /// Destination directory where all 5 master deliverables will be written.
    pub output_directory: &'a str,
    /// Approved conversion losses. Review before passing all.
    pub allow_loss: Option<&'a [&'a str]>,
    /// Base filename stem (defaults to active document name).
    pub base_name: Option<&'a str>,
    /// Preview PNG height (default 400).
    pub height: Option<i64>,
    /// Preview PNG path tracer samples per pixel (default 24).
    pub spp: Option<i64>,
    /// Preview PNG width (default 640).
    pub width: Option<i64>,
}
impl Fields for SceneExportAllFormatsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outputDirectory", &self.output_directory);
        out.optional("allowLoss", &self.allow_loss);
        out.optional("baseName", &self.base_name);
        out.optional("height", &self.height);
        out.optional("spp", &self.spp);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_inca_sun_temple`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddIncaSunTempleTool<'a> {
    /// Material for slot 2 (beaten 24k sun disc & golden solstice trim).
    pub gold_material: Option<&'a str>,
    /// Total sanctuary height in meters (default 5.6).
    pub height: Option<f64>,
    /// Object name (default IncaSunTemple).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 0 (curved Inca polygonal granite walls).
    pub stone_material: Option<&'a str>,
    /// Material for slot 1 (stepped terraces, steps & Intihuatana stone).
    pub terrace_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Base width in meters (default 9.2).
    pub width: Option<f64>,
}
impl Fields for ObjectAddIncaSunTempleTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("goldMaterial", &self.gold_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("terraceMaterial", &self.terrace_material);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_rope_bridge`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddRopeBridgeTool<'a> {
    /// Object name (default SuspensionRopeBridge).
    pub name: Option<&'a str>,
    /// Material for slot 1 (weathered timber walkway planks).
    pub plank_material: Option<&'a str>,
    /// Material for slot 2 (braided golden fiber cables & suspenders).
    pub rope_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Bridge span in meters (default 14.0).
    pub span: Option<f64>,
    /// Material for slot 0 (carved stone anchor towers).
    pub stone_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddRopeBridgeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("name", &self.name);
        out.optional("plankMaterial", &self.plank_material);
        out.optional("ropeMaterial", &self.rope_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("span", &self.span);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::scene_create_terrace_steps`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreateTerraceStepsTool<'a> {
    /// Width of the widest bottom terrace in meters (default 22.0).
    pub base_width: Option<f64>,
    /// Optional top meadow grass material.
    pub grass_material: Option<&'a str>,
    /// Optional name prefix (default IncaTerrace).
    pub name_prefix: Option<&'a str>,
    /// Front Z position of the bottom terrace (default 2.0).
    pub start_z: Option<f64>,
    /// Depth of each step along Z in meters (default 3.2).
    pub tier_depth: Option<f64>,
    /// Vertical rise per tier in meters (default 0.95).
    pub tier_height: Option<f64>,
    /// Number of ascending terrace tiers (2..10, default 4).
    pub tiers: Option<i64>,
    /// Optional retaining stone masonry material.
    pub wall_material: Option<&'a str>,
}
impl Fields for SceneCreateTerraceStepsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("baseWidth", &self.base_width);
        out.optional("grassMaterial", &self.grass_material);
        out.optional("namePrefix", &self.name_prefix);
        out.optional("startZ", &self.start_z);
        out.optional("tierDepth", &self.tier_depth);
        out.optional("tierHeight", &self.tier_height);
        out.optional("tiers", &self.tiers);
        out.optional("wallMaterial", &self.wall_material);
    }
}

/// The settings of `Tools::scene_inspect_material_usage`.
#[derive(Clone, Copy, Default)]
pub struct SceneInspectMaterialUsageTool<'a> {
    /// Most materials to list (1-200, default 100).
    pub limit: Option<i64>,
    /// Only materials whose name contains this text.
    pub r#match: Option<&'a str>,
    /// Name or UUID. Only materials of this object and its children.
    pub object: Option<&'a str>,
    /// Materials to skip, to read on (default 0).
    pub offset: Option<i64>,
}
impl Fields for SceneInspectMaterialUsageTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("limit", &self.limit);
        out.optional("match", &self.r#match);
        out.optional("object", &self.object);
        out.optional("offset", &self.offset);
    }
}

/// The settings of `Tools::object_add_petra_treasury`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddPetraTreasuryTool<'a> {
    /// Total facade height in meters (default 11.8).
    pub height: Option<f64>,
    /// Object name (default PetraTreasury).
    pub name: Option<&'a str>,
    /// Material for slot 2 (glowing recessed sanctuary chamber).
    pub portal_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 0 (rose sandstone cliff & columns).
    pub stone_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Material for slot 1 (carved capitals, pediments & urn).
    pub trim_material: Option<&'a str>,
    /// Facade width in meters (default 11.4).
    pub width: Option<f64>,
}
impl Fields for ObjectAddPetraTreasuryTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("portalMaterial", &self.portal_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("translation", &self.translation);
        out.optional("trimMaterial", &self.trim_material);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_caravan_tent`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddCaravanTentTool<'a> {
    /// Material for slot 0 (woven tapestry canopy & floor carpet).
    pub fabric_material: Option<&'a str>,
    /// Center mast height in meters (default 3.2).
    pub height: Option<f64>,
    /// Material for slot 2 (glowing hanging oasis lantern).
    pub lantern_material: Option<&'a str>,
    /// Object name (default DesertCaravanTent).
    pub name: Option<&'a str>,
    /// Material for slot 1 (cedar poles & brass finials).
    pub pole_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Tent width in meters (default 4.6).
    pub width: Option<f64>,
}
impl Fields for ObjectAddCaravanTentTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("fabricMaterial", &self.fabric_material);
        out.optional("height", &self.height);
        out.optional("lanternMaterial", &self.lantern_material);
        out.optional("name", &self.name);
        out.optional("poleMaterial", &self.pole_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::scene_create_canyon_corridor`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreateCanyonCorridorTool<'a> {
    /// Optional sandstone canyon cliff material.
    pub cliff_material: Option<&'a str>,
    /// Open width between canyon walls in meters (default 14.0).
    pub corridor_width: Option<f64>,
    /// Corridor length along Z in meters (default 36.0).
    pub length: Option<f64>,
    /// Optional desert sand floor material.
    pub sand_material: Option<&'a str>,
    /// Cliff wall height in meters (default 16.0).
    pub wall_height: Option<f64>,
}
impl Fields for SceneCreateCanyonCorridorTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("cliffMaterial", &self.cliff_material);
        out.optional("corridorWidth", &self.corridor_width);
        out.optional("length", &self.length);
        out.optional("sandMaterial", &self.sand_material);
        out.optional("wallHeight", &self.wall_height);
    }
}

/// The settings of `Tools::object_add_japanese_teahouse`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddJapaneseTeahouseTool<'a> {
    /// Total roof ridge height in meters (default 4.6).
    pub height: Option<f64>,
    /// Object name (default JapaneseTeaHouse).
    pub name: Option<&'a str>,
    /// Material for slot 1 (swept slate pagoda roof).
    pub roof_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 2 (backlit shoji paper lattice walls).
    pub shoji_material: Option<&'a str>,
    /// Material for slot 0 (cedar pilings, veranda & beams).
    pub timber_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Teahouse width in meters (default 6.2).
    pub width: Option<f64>,
}
impl Fields for ObjectAddJapaneseTeahouseTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("roofMaterial", &self.roof_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("shojiMaterial", &self.shoji_material);
        out.optional("timberMaterial", &self.timber_material);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_sakura_tree`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddSakuraTreeTool<'a> {
    /// Material for slot 2 (blush blossom puff highlights).
    pub accent_material: Option<&'a str>,
    /// Material for slot 0 (gnarled dark cherry bark).
    pub bark_material: Option<&'a str>,
    /// Material for slot 1 (primary sakura canopy clusters).
    pub blossom_material: Option<&'a str>,
    /// Tree height in meters (default 4.8).
    pub height: Option<f64>,
    /// Object name (default SakuraCherryTree).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddSakuraTreeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("accentMaterial", &self.accent_material);
        out.optional("barkMaterial", &self.bark_material);
        out.optional("blossomMaterial", &self.blossom_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::scene_create_stepping_stone_path`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreateSteppingStonePathTool<'a> {
    /// Number of stepping stones (3..32, default 9).
    pub count: Option<i64>,
    /// Lateral S-curve meander amplitude in meters (default 1.1).
    pub curve_amplitude: Option<f64>,
    /// Ending world position \[x, y, z\] (default \[0, 0.05, -6\]).
    pub end: Option<Vector>,
    /// Optional stone material name or UUID.
    pub material: Option<&'a str>,
    /// Optional name prefix (default SteppingStone).
    pub name_prefix: Option<&'a str>,
    /// Starting world position \[x, y, z\] (default \[0, 0.05, 6\]).
    pub start: Option<Vector>,
    /// Average stone radius in meters (default 0.48).
    pub stone_radius: Option<f64>,
}
impl Fields for SceneCreateSteppingStonePathTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("count", &self.count);
        out.optional("curveAmplitude", &self.curve_amplitude);
        out.optional("end", &self.end);
        out.optional("material", &self.material);
        out.optional("namePrefix", &self.name_prefix);
        out.optional("start", &self.start);
        out.optional("stoneRadius", &self.stone_radius);
    }
}

/// The settings of `Tools::scene_set_all_lights_intensity_scale`.
#[derive(Clone, Copy, Default)]
pub struct SceneSetAllLightsIntensityScaleTool {
    /// Scalar multiplier applied to all lights' intensity (e.g. 1.25 or 0.75).
    pub multiplier: f64,
}
impl Fields for SceneSetAllLightsIntensityScaleTool {
    fn write(&self, out: &mut Writer) {
        out.field("multiplier", &self.multiplier);
    }
}

/// The settings of `Tools::object_add_fairytale_castle`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddFairytaleCastleTool<'a> {
    /// Material for slot 2 (gilded ridge cresting & finials).
    pub gold_material: Option<&'a str>,
    /// Object name (default FairytaleCastle).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Architectural scale multiplier (0.35..4.0, default 1.0).
    pub scale_factor: Option<f64>,
    /// Material for slot 1 (conical slate spires & gable roof).
    pub slate_roof_material: Option<&'a str>,
    /// Material for slot 0 (castle limestone & bastion walls).
    pub stone_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Material for slot 3 (glowing Romanesque palace windows & lantern gallery).
    pub window_glow_material: Option<&'a str>,
}
impl Fields for ObjectAddFairytaleCastleTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("goldMaterial", &self.gold_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("scaleFactor", &self.scale_factor);
        out.optional("slateRoofMaterial", &self.slate_roof_material);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("translation", &self.translation);
        out.optional("windowGlowMaterial", &self.window_glow_material);
    }
}

/// The settings of `Tools::object_add_snowy_pine`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddSnowyPineTool<'a> {
    /// Material for slot 0 (cedar trunk bark).
    pub bark_material: Option<&'a str>,
    /// Material for slot 1 (evergreen spruce needles).
    pub foliage_material: Option<&'a str>,
    /// Tree height in meters (1.8..18.0, default 5.5).
    pub height: Option<f64>,
    /// Object name (default SnowyPine).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 2 (frosted snow drift caps).
    pub snow_material: Option<&'a str>,
    /// Number of scalloped bough tiers (4..8, default 6).
    pub tiers: Option<i64>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddSnowyPineTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("barkMaterial", &self.bark_material);
        out.optional("foliageMaterial", &self.foliage_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("snowMaterial", &self.snow_material);
        out.optional("tiers", &self.tiers);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::scene_create_pine_forest`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreatePineForestTool<'a> {
    /// Optional bark material name or UUID.
    pub bark_material: Option<&'a str>,
    /// Forest center \[x, y, z\] (default \[0, 0, 0\]).
    pub center: Option<Vector>,
    /// Number of pine trees (3..64, default 18).
    pub count: Option<i64>,
    /// Optional foliage material name or UUID.
    pub foliage_material: Option<&'a str>,
    /// Central clearing radius kept clear in meters (default 8.0).
    pub inner_radius: Option<f64>,
    /// Maximum tree height in meters (default 7.6).
    pub max_height: Option<f64>,
    /// Minimum tree height in meters (default 3.8).
    pub min_height: Option<f64>,
    /// Optional tree name prefix (default AlpinePine).
    pub name_prefix: Option<&'a str>,
    /// Outer forest radius in meters (default 24.0).
    pub outer_radius: Option<f64>,
    /// Deterministic PRNG seed (default 79).
    pub seed: Option<i64>,
    /// Optional snow cap material name or UUID.
    pub snow_material: Option<&'a str>,
}
impl Fields for SceneCreatePineForestTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("barkMaterial", &self.bark_material);
        out.optional("center", &self.center);
        out.optional("count", &self.count);
        out.optional("foliageMaterial", &self.foliage_material);
        out.optional("innerRadius", &self.inner_radius);
        out.optional("maxHeight", &self.max_height);
        out.optional("minHeight", &self.min_height);
        out.optional("namePrefix", &self.name_prefix);
        out.optional("outerRadius", &self.outer_radius);
        out.optional("seed", &self.seed);
        out.optional("snowMaterial", &self.snow_material);
    }
}

/// The settings of `Tools::scene_export_camera_presets_json`.
#[derive(Clone, Copy, Default)]
pub struct SceneExportCameraPresetsJsonTool<'a> {
    /// Optional destination JSON file path on disk.
    pub output_path: Option<&'a str>,
}
impl Fields for SceneExportCameraPresetsJsonTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("outputPath", &self.output_path);
    }
}

/// The settings of `Tools::object_add_colosseum_arena`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddColosseumArenaTool<'a> {
    /// Material for slot 1 (imperial bronze medallions & braziers).
    pub bronze_material: Option<&'a str>,
    /// Material for slot 2 (glowing arena brazier fire).
    pub flame_material: Option<&'a str>,
    /// Object name (default ColosseumArena).
    pub name: Option<&'a str>,
    /// Amphitheatre outer radius in meters (4.0..24.0, default 8.5).
    pub radius: Option<f64>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 0 (Roman travertine colonnade).
    pub stone_material: Option<&'a str>,
    /// Number of stacked arched arcade stories (2..4, default 3).
    pub tiers: Option<i64>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddColosseumArenaTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bronzeMaterial", &self.bronze_material);
        out.optional("flameMaterial", &self.flame_material);
        out.optional("name", &self.name);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("tiers", &self.tiers);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_floating_citadel`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddFloatingCitadelTool<'a> {
    /// Material for slot 2 (soaring cosmic crystal spires).
    pub crystal_material: Option<&'a str>,
    /// Material for slot 3 (levitating gilded astral halo rings).
    pub gold_material: Option<&'a str>,
    /// Material for slot 1 (marble rotunda plinth & pillars).
    pub marble_material: Option<&'a str>,
    /// Object name (default FloatingCrystalCitadel).
    pub name: Option<&'a str>,
    /// Material for slot 0 (faceted floating island rock).
    pub rock_material: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Citadel scale multiplier (0.35..4.0, default 1.0).
    pub scale_factor: Option<f64>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddFloatingCitadelTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("crystalMaterial", &self.crystal_material);
        out.optional("goldMaterial", &self.gold_material);
        out.optional("marbleMaterial", &self.marble_material);
        out.optional("name", &self.name);
        out.optional("rockMaterial", &self.rock_material);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("scaleFactor", &self.scale_factor);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::scene_create_floating_islands`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreateFloatingIslandsTool<'a> {
    /// Archipelago center \[x, y, z\] (default \[0, 6, -12\]).
    pub center: Option<Vector>,
    /// Number of floating islands (3..32, default 9).
    pub count: Option<i64>,
    /// Optional crystal spire material name or UUID.
    pub crystal_material: Option<&'a str>,
    /// Minimum horizontal orbit radius in meters (default 9.0).
    pub inner_radius: Option<f64>,
    /// Maximum vertical offset from center.y in meters (default 5.5).
    pub max_elevation: Option<f64>,
    /// Minimum vertical offset from center.y in meters (default -2.5).
    pub min_elevation: Option<f64>,
    /// Optional name prefix (default SkyIsland).
    pub name_prefix: Option<&'a str>,
    /// Maximum horizontal orbit radius in meters (default 24.0).
    pub outer_radius: Option<f64>,
    /// Optional rock material name or UUID.
    pub rock_material: Option<&'a str>,
    /// Deterministic PRNG seed (default 80).
    pub seed: Option<i64>,
}
impl Fields for SceneCreateFloatingIslandsTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("center", &self.center);
        out.optional("count", &self.count);
        out.optional("crystalMaterial", &self.crystal_material);
        out.optional("innerRadius", &self.inner_radius);
        out.optional("maxElevation", &self.max_elevation);
        out.optional("minElevation", &self.min_elevation);
        out.optional("namePrefix", &self.name_prefix);
        out.optional("outerRadius", &self.outer_radius);
        out.optional("rockMaterial", &self.rock_material);
        out.optional("seed", &self.seed);
    }
}

/// The settings of `Tools::object_add_triumphal_arch`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddTriumphalArchTool<'a> {
    /// Material for slot 1 (gilded bronze plaque, medallions & quadriga).
    pub gold_material: Option<&'a str>,
    /// Total arch height in meters (5.0..22.0, default 9.2).
    pub height: Option<f64>,
    /// Material for slot 2 (warm central portal sconces).
    pub lantern_material: Option<&'a str>,
    /// Object name (default TriumphalArch).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 0 (marble/travertine piers & attic).
    pub stone_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Total arch width in meters (6.0..28.0, default 11.5).
    pub width: Option<f64>,
}
impl Fields for ObjectAddTriumphalArchTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("goldMaterial", &self.gold_material);
        out.optional("height", &self.height);
        out.optional("lanternMaterial", &self.lantern_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_overwater_bungalow`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddOverwaterBungalowTool<'a> {
    /// Bungalow deck depth in meters (3.8..14.0, default 6.2).
    pub depth: Option<f64>,
    /// Material for slot 2 (glowing panoramic villa windows).
    pub glow_material: Option<&'a str>,
    /// Object name (default OverwaterBungalow).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 1 (woven palm-thatch roof & sun loungers).
    pub thatch_material: Option<&'a str>,
    /// Material for slot 0 (teak pilings, deck & cabin walls).
    pub timber_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Bungalow deck width in meters (3.4..12.0, default 5.4).
    pub width: Option<f64>,
}
impl Fields for ObjectAddOverwaterBungalowTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("depth", &self.depth);
        out.optional("glowMaterial", &self.glow_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("thatchMaterial", &self.thatch_material);
        out.optional("timberMaterial", &self.timber_material);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::scene_create_lagoon_resort_pier`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreateLagoonResortPierTool<'a> {
    /// Optional warm villa window material.
    pub glow_material: Option<&'a str>,
    /// Number of left/right bungalow pairs along the pier (1..6, default 3).
    pub pairs: Option<i64>,
    /// Lateral offset of bungalows from pier centerline in meters (default 5.6).
    pub pier_half_offset: Option<f64>,
    /// Distance along -Z between bungalow pairs in meters (default 8.8).
    pub spacing_z: Option<f64>,
    /// Starting Z coordinate of the pier (default 6.0).
    pub start_z: Option<f64>,
    /// Optional woven palm-thatch material.
    pub thatch_material: Option<&'a str>,
    /// Optional teak timber material.
    pub timber_material: Option<&'a str>,
}
impl Fields for SceneCreateLagoonResortPierTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("glowMaterial", &self.glow_material);
        out.optional("pairs", &self.pairs);
        out.optional("pierHalfOffset", &self.pier_half_offset);
        out.optional("spacingZ", &self.spacing_z);
        out.optional("startZ", &self.start_z);
        out.optional("thatchMaterial", &self.thatch_material);
        out.optional("timberMaterial", &self.timber_material);
    }
}

/// The settings of `Tools::object_add_oriental_palace`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddOrientalPalaceTool<'a> {
    /// Palace depth in meters (5.5..20.0, default 9.5).
    pub depth: Option<f64>,
    /// Material for slot 1 (ribbed turquoise melon dome & glazed friezes).
    pub dome_material: Option<&'a str>,
    /// Material for slot 3 (warm sanctuary arched portals & lantern windows).
    pub glow_material: Option<&'a str>,
    /// Material for slot 2 (24k gilded finials, balconies & crests).
    pub gold_material: Option<&'a str>,
    /// Palace overall height in meters (7.5..24.0, default 12.5).
    pub height: Option<f64>,
    /// Material for slot 0 (stone masonry, plinth & minarets).
    pub masonry_material: Option<&'a str>,
    /// Object name (default OrientalPalace).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Palace width in meters (8.0..28.0, default 14.0).
    pub width: Option<f64>,
}
impl Fields for ObjectAddOrientalPalaceTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("depth", &self.depth);
        out.optional("domeMaterial", &self.dome_material);
        out.optional("glowMaterial", &self.glow_material);
        out.optional("goldMaterial", &self.gold_material);
        out.optional("height", &self.height);
        out.optional("masonryMaterial", &self.masonry_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_fantasy_mushroom_tree`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddFantasyMushroomTreeTool<'a> {
    /// Material for slot 1 (domed canopy cap).
    pub cap_material: Option<&'a str>,
    /// Canopy umbrella cap radius in meters (0.8..7.5, default 2.4).
    pub cap_radius: Option<f64>,
    /// Material for slot 2 (luminous gills & glowing spore nodules).
    pub glow_material: Option<&'a str>,
    /// Tree height in meters (1.6..16.0, default 5.4).
    pub height: Option<f64>,
    /// Object name (default BiolumMushroomTree).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 0 (flared organic stalk & roots).
    pub stalk_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddFantasyMushroomTreeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("capMaterial", &self.cap_material);
        out.optional("capRadius", &self.cap_radius);
        out.optional("glowMaterial", &self.glow_material);
        out.optional("height", &self.height);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stalkMaterial", &self.stalk_material);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::scene_create_lantern_garland`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreateLanternGarlandTool<'a> {
    /// End anchor \[x, y, z\] in meters (required).
    pub end: Vector,
    /// Start anchor \[x, y, z\] in meters (required).
    pub start: Vector,
    /// Add subtle warm point lights along the garland (default true).
    pub add_point_lights: Option<bool>,
    /// Number of glowing hanging lanterns along the catenary (2..24, default 9).
    pub lantern_count: Option<i64>,
    /// Optional glowing emissive lantern material.
    pub lantern_material: Option<&'a str>,
    /// Lantern globe radius in meters (0.06..0.6, default 0.18).
    pub lantern_radius: Option<f64>,
    /// Prefix for garland objects (default LanternGarland).
    pub name_prefix: Option<&'a str>,
    /// Midpoint catenary drop sag in meters (0.0..6.0, default 1.1).
    pub sag: Option<f64>,
}
impl Fields for SceneCreateLanternGarlandTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("end", &self.end);
        out.field("start", &self.start);
        out.optional("addPointLights", &self.add_point_lights);
        out.optional("lanternCount", &self.lantern_count);
        out.optional("lanternMaterial", &self.lantern_material);
        out.optional("lanternRadius", &self.lantern_radius);
        out.optional("namePrefix", &self.name_prefix);
        out.optional("sag", &self.sag);
    }
}

/// The settings of `Tools::scene_export_turntable_frames_manifest`.
#[derive(Clone, Copy, Default)]
pub struct SceneExportTurntableFramesManifestTool<'a> {
    /// Absolute or workspace-relative output JSON path (required).
    pub path: &'a str,
    /// Camera elevation angle in degrees above horizon (5..70, default 22).
    pub elevation_degrees: Option<f64>,
    /// Number of evenly spaced orbit angles (4..72, default 24).
    pub frame_count: Option<i64>,
}
impl Fields for SceneExportTurntableFramesManifestTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("path", &self.path);
        out.optional("elevationDegrees", &self.elevation_degrees);
        out.optional("frameCount", &self.frame_count);
    }
}

/// The settings of `Tools::object_add_himalayan_stupa`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddHimalayanStupaTool<'a> {
    /// Material for slot 2 (crimson/turquoise frieze accents).
    pub accent_material: Option<&'a str>,
    /// Mandala base width in meters (4.5..24.0, default 9.5).
    pub base_width: Option<f64>,
    /// Material for slot 3 (warm butter-lamp niches).
    pub glow_material: Option<&'a str>,
    /// Material for slot 1 (gilded Harmika, 13-step spire & finial).
    pub gold_material: Option<&'a str>,
    /// Overall stupa height in meters (5.5..26.0, default 11.8).
    pub height: Option<f64>,
    /// Material for slot 0 (whitewashed mandala & Anda dome).
    pub masonry_material: Option<&'a str>,
    /// Object name (default HimalayanStupa).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddHimalayanStupaTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("accentMaterial", &self.accent_material);
        out.optional("baseWidth", &self.base_width);
        out.optional("glowMaterial", &self.glow_material);
        out.optional("goldMaterial", &self.gold_material);
        out.optional("height", &self.height);
        out.optional("masonryMaterial", &self.masonry_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_alpine_cable_car`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddAlpineCableCarTool<'a> {
    /// Material for slot 2 (panoramic bay window glass).
    pub glass_material: Option<&'a str>,
    /// Material for slot 3 (warm cabin interior glow).
    pub glow_material: Option<&'a str>,
    /// Cabin body height in meters (1.8..4.5, default 2.5).
    pub height: Option<f64>,
    /// Material for slot 0 (painted alpine aluminum hull).
    pub hull_material: Option<&'a str>,
    /// Cabin length in meters (2.2..8.0, default 3.6).
    pub length: Option<f64>,
    /// Object name (default AlpineCableCar).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 1 (brushed steel hanger arm & pulleys).
    pub steel_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Cabin width in meters (1.6..5.0, default 2.4).
    pub width: Option<f64>,
}
impl Fields for ObjectAddAlpineCableCarTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("glassMaterial", &self.glass_material);
        out.optional("glowMaterial", &self.glow_material);
        out.optional("height", &self.height);
        out.optional("hullMaterial", &self.hull_material);
        out.optional("length", &self.length);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("steelMaterial", &self.steel_material);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::scene_create_prayer_flag_canopy`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreatePrayerFlagCanopyTool<'a> {
    /// Central high spire anchor \[x, y, z\] in meters (required).
    pub apex: Vector,
    /// Height of outer anchor points in meters (default 1.8).
    pub anchor_y: Option<f64>,
    /// Number of prayer flags per strand (4..18, default 10).
    pub flags_per_strand: Option<i64>,
    /// Prefix for prayer flag objects (default PrayerFlags).
    pub name_prefix: Option<&'a str>,
    /// Horizontal radial span to outer anchors in meters (3.0..28.0, default 10.5).
    pub radius: Option<f64>,
    /// Catenary drop sag per strand in meters (default 1.2).
    pub sag: Option<f64>,
    /// Number of radiating flag strands (3..12, default 6).
    pub strand_count: Option<i64>,
}
impl Fields for SceneCreatePrayerFlagCanopyTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("apex", &self.apex);
        out.optional("anchorY", &self.anchor_y);
        out.optional("flagsPerStrand", &self.flags_per_strand);
        out.optional("namePrefix", &self.name_prefix);
        out.optional("radius", &self.radius);
        out.optional("sag", &self.sag);
        out.optional("strandCount", &self.strand_count);
    }
}

/// The settings of `Tools::scene_export_studio_portfolio_html`.
#[derive(Clone, Copy, Default)]
pub struct SceneExportStudioPortfolioHtmlTool<'a> {
    /// Destination .html file path (required).
    pub output_path: &'a str,
    /// Embedded render height in px (240..1080, default 720).
    pub height: Option<i64>,
    /// Path tracer samples per pixel (4..128, default 48).
    pub spp: Option<i64>,
    /// Optional hero title displayed on the portfolio page.
    pub title: Option<&'a str>,
    /// Optional companion .usdz filename for Apple Quick Look AR button.
    pub usdz_filename: Option<&'a str>,
    /// Embedded render width in px (320..1920, default 1280).
    pub width: Option<i64>,
}
impl Fields for SceneExportStudioPortfolioHtmlTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outputPath", &self.output_path);
        out.optional("height", &self.height);
        out.optional("spp", &self.spp);
        out.optional("title", &self.title);
        out.optional("usdzFilename", &self.usdz_filename);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_victorian_conservatory`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddVictorianConservatoryTool<'a> {
    /// Conservatory depth in meters (6.0..18.0, default 9.0).
    pub depth: Option<f64>,
    /// Material for slot 2 (crystal skylight glazing).
    pub glass_material: Option<&'a str>,
    /// Material for slot 3 (warm glowing botanical interior).
    pub glow_material: Option<&'a str>,
    /// Overall height in meters (7.0..20.0, default 11.5).
    pub height: Option<f64>,
    /// Material for slot 1 (blackened Victorian wrought iron).
    pub iron_material: Option<&'a str>,
    /// Object name (default VictorianConservatory).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Material for slot 0 (limestone plinth & dwarf walls).
    pub stone_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
    /// Conservatory width in meters (10.0..32.0, default 18.0).
    pub width: Option<f64>,
}
impl Fields for ObjectAddVictorianConservatoryTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("depth", &self.depth);
        out.optional("glassMaterial", &self.glass_material);
        out.optional("glowMaterial", &self.glow_material);
        out.optional("height", &self.height);
        out.optional("ironMaterial", &self.iron_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("stoneMaterial", &self.stone_material);
        out.optional("translation", &self.translation);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::object_add_deep_sea_jellyfish`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddDeepSeaJellyfishTool<'a> {
    /// Material for slot 0 (bioluminescent translucent bell).
    pub bell_material: Option<&'a str>,
    /// Bell dome radius in meters (0.35..4.0, default 1.15).
    pub bell_radius: Option<f64>,
    /// Material for slot 1 (glowing margin ring & oral hood).
    pub margin_material: Option<&'a str>,
    /// Object name (default BiolumJellyfish).
    pub name: Option<&'a str>,
    /// Euler XYZ rotation in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Scale \[x, y, z\].
    pub scale: Option<Vector>,
    /// Trailing tentacle length in meters (0.8..9.0, default 3.2).
    pub tentacle_length: Option<f64>,
    /// Material for slot 2 (waving trailing tentacles).
    pub tentacle_material: Option<&'a str>,
    /// World position \[x, y, z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddDeepSeaJellyfishTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("bellMaterial", &self.bell_material);
        out.optional("bellRadius", &self.bell_radius);
        out.optional("marginMaterial", &self.margin_material);
        out.optional("name", &self.name);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("tentacleLength", &self.tentacle_length);
        out.optional("tentacleMaterial", &self.tentacle_material);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::scene_create_hanging_botanical_planters`.
#[derive(Clone, Copy, Default)]
pub struct SceneCreateHangingBotanicalPlantersTool<'a> {
    /// Ceiling anchor Y height in meters (default 6.8).
    pub ceiling_y: Option<f64>,
    /// Number of hanging planters in the row (2..12, default 6).
    pub count: Option<i64>,
    /// Optional lush moss/foliage material.
    pub foliage_material: Option<&'a str>,
    /// Optional wrought-iron basket/rod material.
    pub iron_material: Option<&'a str>,
    /// Prefix for planter objects (default HangingPlanter).
    pub name_prefix: Option<&'a str>,
    /// Total horizontal X span in meters (default 14.0).
    pub span_x: Option<f64>,
    /// World Z coordinate of the row (default -5.0).
    pub z_position: Option<f64>,
}
impl Fields for SceneCreateHangingBotanicalPlantersTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("ceilingY", &self.ceiling_y);
        out.optional("count", &self.count);
        out.optional("foliageMaterial", &self.foliage_material);
        out.optional("ironMaterial", &self.iron_material);
        out.optional("namePrefix", &self.name_prefix);
        out.optional("spanX", &self.span_x);
        out.optional("zPosition", &self.z_position);
    }
}

/// The settings of `Tools::scene_export_lookboard_contact_sheet`.
#[derive(Clone, Copy, Default)]
pub struct SceneExportLookboardContactSheetTool<'a> {
    /// Destination 2x2 PNG file path (required).
    pub output_path: &'a str,
    /// Path tracer samples per pixel per tile (4..64, default 24).
    pub spp: Option<i64>,
    /// Height per quadrant tile in px (90..540, default 270).
    pub tile_height: Option<i64>,
    /// Width per quadrant tile in px (160..960, default 480).
    pub tile_width: Option<i64>,
}
impl Fields for SceneExportLookboardContactSheetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outputPath", &self.output_path);
        out.optional("spp", &self.spp);
        out.optional("tileHeight", &self.tile_height);
        out.optional("tileWidth", &self.tile_width);
    }
}

/// The settings of `Tools::mesh_poke_faces`.
#[derive(Clone, Copy, Default)]
pub struct MeshPokeFacesTool<'a> {
    /// Target mesh object name or UUID.
    pub object: &'a str,
    /// Optional list of face IDs; omit or empty to poke all faces.
    pub face_i_ds: Option<&'a [usize]>,
    /// Normal spike offset in meters (default 0.0).
    pub offset: Option<f64>,
}
impl Fields for MeshPokeFacesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("faceIDs", &self.face_i_ds);
        out.optional("offset", &self.offset);
    }
}

/// The settings of `Tools::mesh_shrink_fatten`.
#[derive(Clone, Copy, Default)]
pub struct MeshShrinkFattenTool<'a> {
    /// Displacement distance along vertex normals in meters (+ fattens, - shrinks).
    pub distance: f64,
    /// Target mesh object name or UUID.
    pub object: &'a str,
    /// Optional list of vertex IDs; omit to affect all vertices.
    pub vertex_i_ds: Option<&'a [usize]>,
}
impl Fields for MeshShrinkFattenTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("distance", &self.distance);
        out.field("object", &self.object);
        out.optional("vertexIDs", &self.vertex_i_ds);
    }
}

/// The settings of `Tools::mesh_smooth_vertices`.
#[derive(Clone, Copy, Default)]
pub struct MeshSmoothVerticesTool<'a> {
    /// Target mesh object name or UUID.
    pub object: &'a str,
    /// Smoothing blend factor 0..1 (default 0.5).
    pub factor: Option<f64>,
    /// Iteration count 1..64 (default 4).
    pub iterations: Option<i64>,
    /// Optional list of vertex IDs; omit to smooth all vertices.
    pub vertex_i_ds: Option<&'a [usize]>,
}
impl Fields for MeshSmoothVerticesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("factor", &self.factor);
        out.optional("iterations", &self.iterations);
        out.optional("vertexIDs", &self.vertex_i_ds);
    }
}

/// The settings of `Tools::mesh_to_sphere`.
#[derive(Clone, Copy, Default)]
pub struct MeshToSphereTool<'a> {
    /// Target mesh object name or UUID.
    pub object: &'a str,
    /// Optional sphere center in local coordinates.
    pub center: Option<Vector>,
    /// Blend factor 0..1 (default 1.0).
    pub factor: Option<f64>,
    /// Optional explicit sphere radius in meters.
    pub radius: Option<f64>,
    /// Optional list of vertex IDs; omit to morph all vertices.
    pub vertex_i_ds: Option<&'a [usize]>,
}
impl Fields for MeshToSphereTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("center", &self.center);
        out.optional("factor", &self.factor);
        out.optional("radius", &self.radius);
        out.optional("vertexIDs", &self.vertex_i_ds);
    }
}

/// The settings of `Tools::mesh_symmetrize`.
#[derive(Clone, Copy, Default)]
pub struct MeshSymmetrizeTool<'a> {
    /// Target mesh object name or UUID.
    pub object: &'a str,
    /// Symmetry axis: 'x', 'y', or 'z' (default 'x'). One of: x, y, z.
    pub axis: Option<&'a str>,
    /// If true copies +axis to -axis; if false copies -axis to +axis (default true).
    pub positive_to_negative: Option<bool>,
    /// Center seam weld tolerance in meters (default 0.0001).
    pub weld_tolerance: Option<f64>,
}
impl Fields for MeshSymmetrizeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("axis", &self.axis);
        out.optional("positiveToNegative", &self.positive_to_negative);
        out.optional("weldTolerance", &self.weld_tolerance);
    }
}

/// The settings of `Tools::mesh_subdivide_faces`.
#[derive(Clone, Copy, Default)]
pub struct MeshSubdivideFacesTool<'a> {
    /// Target mesh object name or UUID.
    pub object: &'a str,
    /// Number of interior edge cuts 1..4 (default 1).
    pub cuts: Option<i64>,
    /// Optional list of face IDs; omit to subdivide all faces.
    pub face_i_ds: Option<&'a [usize]>,
}
impl Fields for MeshSubdivideFacesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("cuts", &self.cuts);
        out.optional("faceIDs", &self.face_i_ds);
    }
}

/// The settings of `Tools::mesh_proportional_transform`.
#[derive(Clone, Copy, Default)]
pub struct MeshProportionalTransformTool<'a> {
    /// Target mesh object name or UUID.
    pub object: &'a str,
    /// Local-space center point used to find seed vertex if vertexIDs is omitted (default \[0,0,0\]).
    pub center: Option<Vector>,
    /// Falloff curve: smooth, linear, sphere, sharp (default smooth). One of: smooth, linear, sphere, sharp.
    pub falloff: Option<&'a str>,
    /// Proportional falloff radius in meters (default 1.0).
    pub radius: Option<f64>,
    /// Local-space Euler rotation delta \[rx, ry, rz\] in degrees.
    pub rotation_degrees: Option<Vector>,
    /// Local-space scale multiplier \[sx, sy, sz\].
    pub scale: Option<Vector>,
    /// Local-space translation delta \[dx, dy, dz\].
    pub translation: Option<Vector>,
    /// Optional seed vertex IDs; if omitted uses nearest vertex to 'center'.
    pub vertex_i_ds: Option<&'a [usize]>,
}
impl Fields for MeshProportionalTransformTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("center", &self.center);
        out.optional("falloff", &self.falloff);
        out.optional("radius", &self.radius);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
        out.optional("translation", &self.translation);
        out.optional("vertexIDs", &self.vertex_i_ds);
    }
}

/// The settings of `Tools::constraint_add`.
#[derive(Clone, Copy, Default)]
pub struct ConstraintAddTool<'a> {
    /// Constraint kind. One of: childOf, trackTo, copyLocation, copyRotation, copyScale, limitLocation, limitRotation, orbitAround.
    pub kind: &'a str,
    /// Constrained object name or UUID.
    pub object: &'a str,
    /// Edit the specified Child Of instead of adding one.
    pub constraint_id: Option<&'a str>,
    /// Enable or mute Child Of.
    pub enabled: Option<bool>,
    /// Set Inverse at this frame of the active clip (default 0).
    pub frame: Option<i64>,
    /// Constraint blend influence 0..1 (default 1.0).
    pub influence: Option<f64>,
    /// Child Of inverse operation. Defaults to set on creation and keep on edit. One of: set, keep, clear.
    pub inverse: Option<&'a str>,
    /// Maximum \[x,y,z\] clamp for limitLocation/limitRotation.
    pub max: Option<Vector>,
    /// Minimum \[x,y,z\] clamp for limitLocation/limitRotation.
    pub min: Option<Vector>,
    /// World offset \[x,y,z\] for copyLocation.
    pub offset: Option<Vector>,
    /// Initial orbit angle phase in degrees (default 0.0).
    pub phase_degrees: Option<f64>,
    /// Orbit radius in meters for orbitAround (default 3.0).
    pub radius: Option<f64>,
    /// Angular velocity in deg/s for orbitAround (default 45.0).
    pub speed_degrees_per_second: Option<f64>,
    /// Bone name or UUID. trackTo, orbitAround and the copy kinds follow this bone of the character targetObject, instead of the object itself. To hold an object with a bone, use object_attach_to_bone.
    pub target_bone: Option<&'a str>,
    /// Target name or UUID, required for a new Child Of.
    pub target_object: Option<&'a str>,
    /// Aim axis for trackTo: -Z (default for cameras/lights), +Z, +X, -X, +Y, -Y. One of: -Z, +Z, +X, -X, +Y, -Y.
    pub track_axis: Option<&'a str>,
    /// Up axis for trackTo or orbit axis for orbitAround: x, y, z (default y). One of: x, y, z.
    pub up_axis: Option<&'a str>,
    /// Follow the target on X (default true).
    pub use_x: Option<bool>,
    /// Follow the target on Y (default true).
    pub use_y: Option<bool>,
    /// Follow the target on Z (default true).
    pub use_z: Option<bool>,
}
impl Fields for ConstraintAddTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("kind", &self.kind);
        out.field("object", &self.object);
        out.optional("constraintID", &self.constraint_id);
        out.optional("enabled", &self.enabled);
        out.optional("frame", &self.frame);
        out.optional("influence", &self.influence);
        out.optional("inverse", &self.inverse);
        out.optional("max", &self.max);
        out.optional("min", &self.min);
        out.optional("offset", &self.offset);
        out.optional("phaseDegrees", &self.phase_degrees);
        out.optional("radius", &self.radius);
        out.optional("speedDegreesPerSecond", &self.speed_degrees_per_second);
        out.optional("targetBone", &self.target_bone);
        out.optional("targetObject", &self.target_object);
        out.optional("trackAxis", &self.track_axis);
        out.optional("upAxis", &self.up_axis);
        out.optional("useX", &self.use_x);
        out.optional("useY", &self.use_y);
        out.optional("useZ", &self.use_z);
    }
}

/// The settings of `Tools::constraint_list`.
#[derive(Clone, Copy, Default)]
pub struct ConstraintListTool<'a> {
    /// Object name or UUID.
    pub object: &'a str,
}
impl Fields for ConstraintListTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
    }
}

/// The settings of `Tools::constraint_remove`.
#[derive(Clone, Copy, Default)]
pub struct ConstraintRemoveTool<'a> {
    /// Constraint UUID to remove.
    pub constraint_id: &'a str,
    /// Object name or UUID.
    pub object: &'a str,
}
impl Fields for ConstraintRemoveTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("constraintID", &self.constraint_id);
        out.field("object", &self.object);
    }
}

/// The settings of `Tools::fcurve_apply_easing`.
#[derive(Clone, Copy, Default)]
pub struct FcurveApplyEasingTool<'a> {
    /// Animated object name or UUID.
    pub object: &'a str,
    /// Easing preset. One of: step, linear, easeInOut, easeIn, easeOut, overshoot.
    pub preset: &'a str,
    /// Optional clip name or UUID (defaults to active clip).
    pub clip: Option<&'a str>,
    /// Channel property: translation, rotation, scale, lightIntensity, cameraFocalLength (default translation).
    pub property: Option<&'a str>,
}
impl Fields for FcurveApplyEasingTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("preset", &self.preset);
        out.optional("clip", &self.clip);
        out.optional("property", &self.property);
    }
}

/// The settings of `Tools::fcurve_set_extrapolation`.
#[derive(Clone, Copy, Default)]
pub struct FcurveSetExtrapolationTool<'a> {
    /// Extrapolation mode. One of: constant, cycle, pingPong.
    pub extrapolation: &'a str,
    /// Animated object name or UUID.
    pub object: &'a str,
    /// Optional clip name or UUID (defaults to active clip).
    pub clip: Option<&'a str>,
    /// Channel property: translation, rotation, scale, lightIntensity, cameraFocalLength (default translation).
    pub property: Option<&'a str>,
}
impl Fields for FcurveSetExtrapolationTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("extrapolation", &self.extrapolation);
        out.field("object", &self.object);
        out.optional("clip", &self.clip);
        out.optional("property", &self.property);
    }
}

/// The settings of `Tools::object_add_spline_curve`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddSplineCurveTool<'a> {
    /// Array of at least 2 3D control points \[\[x,y,z\], ...\].
    pub control_points: &'a [Vector],
    /// Tube bevel radius in meters (default 0.08).
    pub bevel_radius: Option<f64>,
    /// Close spline into a smooth continuous loop (default false).
    pub cyclic: Option<bool>,
    /// Optional material name or UUID.
    pub material: Option<&'a str>,
    /// Object name (default SplineCurve).
    pub name: Option<&'a str>,
    /// Cross-section sides 3..32 (default 12).
    pub profile_sides: Option<i64>,
    /// Smoothness subdivisions per control segment 2..32 (default 10).
    pub subdivisions_per_segment: Option<i64>,
    /// End radius scale factor (default 1.0).
    pub taper_end: Option<f64>,
    /// Start radius scale factor (default 1.0).
    pub taper_start: Option<f64>,
    /// Optional world position \[x,y,z\].
    pub translation: Option<Vector>,
}
impl Fields for ObjectAddSplineCurveTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("controlPoints", &self.control_points);
        out.optional("bevelRadius", &self.bevel_radius);
        out.optional("cyclic", &self.cyclic);
        out.optional("material", &self.material);
        out.optional("name", &self.name);
        out.optional("profileSides", &self.profile_sides);
        out.optional("subdivisionsPerSegment", &self.subdivisions_per_segment);
        out.optional("taperEnd", &self.taper_end);
        out.optional("taperStart", &self.taper_start);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::object_add_hair_fur`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddHairFurTool<'a> {
    /// Host mesh object name or UUID.
    pub object: &'a str,
    /// Strand count 4..2500 (default 320).
    pub count: Option<i64>,
    /// Organic wave/curl amplitude (default 0.14).
    pub curl: Option<f64>,
    /// Downward gravity droop strength (default 0.28).
    pub gravity: Option<f64>,
    /// Keep host emitter surface visible underneath strands (default true).
    pub keep_base: Option<bool>,
    /// Strand length in meters (default 0.45).
    pub length: Option<f64>,
    /// Base radius of each strand in meters (default 0.025).
    pub root_radius: Option<f64>,
    /// Deterministic random seed (default 42).
    pub seed: Option<i64>,
    /// Segments per strand 2..8 (default 4).
    pub segments: Option<i64>,
}
impl Fields for ObjectAddHairFurTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("count", &self.count);
        out.optional("curl", &self.curl);
        out.optional("gravity", &self.gravity);
        out.optional("keepBase", &self.keep_base);
        out.optional("length", &self.length);
        out.optional("rootRadius", &self.root_radius);
        out.optional("seed", &self.seed);
        out.optional("segments", &self.segments);
    }
}

/// The settings of `Tools::object_add_particle_emitter`.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddParticleEmitterTool<'a> {
    /// Emitter mesh object name or UUID.
    pub object: &'a str,
    /// Particle count 4..1200 (default 180).
    pub count: Option<i64>,
    /// Vertical gravity acceleration m/s^2 (default -9.8).
    pub gravity: Option<f64>,
    /// Keep emitter base geometry visible (default false).
    pub keep_base: Option<bool>,
    /// Particle lifetime in seconds (default 2.4).
    pub lifetime: Option<f64>,
    /// Particle radius in meters (default 0.09).
    pub particle_size: Option<f64>,
    /// Particle physics preset. One of: fountain, sparks, snow, embers, fireflies.
    pub preset: Option<&'a str>,
    /// Deterministic random seed (default 101).
    pub seed: Option<i64>,
    /// Initial emission velocity in m/s (default 3.4).
    pub speed: Option<f64>,
    /// Emission cone half-angle in degrees (default 28).
    pub spread_degrees: Option<f64>,
}
impl Fields for ObjectAddParticleEmitterTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("count", &self.count);
        out.optional("gravity", &self.gravity);
        out.optional("keepBase", &self.keep_base);
        out.optional("lifetime", &self.lifetime);
        out.optional("particleSize", &self.particle_size);
        out.optional("preset", &self.preset);
        out.optional("seed", &self.seed);
        out.optional("speed", &self.speed);
        out.optional("spreadDegrees", &self.spread_degrees);
    }
}

/// The settings of `Tools::constraint_add_follow_path`.
#[derive(Clone, Copy, Default)]
pub struct ConstraintAddFollowPathTool<'a> {
    /// Object or camera name or UUID.
    pub object: &'a str,
    /// Align object -Z forward along spline tangent (default true).
    pub align_to_tangent: Option<bool>,
    /// Array of 3D path control points.
    pub control_points: Option<&'a [Vector]>,
    /// Follow a live editable curve by name or UUID. Supply either this or controlPoints.
    pub curve_object: Option<&'a str>,
    /// Loop path continuously (default true).
    pub cyclic: Option<bool>,
    /// Starting normalized path offset 0..1 (default 0.0).
    pub phase: Option<f64>,
    /// Normalized path speed in loops per second (default 0.25).
    pub speed: Option<f64>,
}
impl Fields for ConstraintAddFollowPathTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.optional("alignToTangent", &self.align_to_tangent);
        out.optional("controlPoints", &self.control_points);
        out.optional("curveObject", &self.curve_object);
        out.optional("cyclic", &self.cyclic);
        out.optional("phase", &self.phase);
        out.optional("speed", &self.speed);
    }
}

/// The settings of `Tools::mesh_sculpt_filter`.
#[derive(Clone, Copy, Default)]
pub struct MeshSculptFilterTool<'a> {
    /// Sculpt filter kind. One of: smooth, inflate, sharpen, relax, surfaceNoise.
    pub filter: &'a str,
    /// Target mesh object name or UUID.
    pub object: &'a str,
    /// Filter iterations 1..24 (default 2).
    pub iterations: Option<i64>,
    /// Noise seed for surfaceNoise (default 17).
    pub seed: Option<i64>,
    /// Filter strength (default 0.25; negative deflates for inflate).
    pub strength: Option<f64>,
}
impl Fields for MeshSculptFilterTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("filter", &self.filter);
        out.field("object", &self.object);
        out.optional("iterations", &self.iterations);
        out.optional("seed", &self.seed);
        out.optional("strength", &self.strength);
    }
}

/// The settings of `Tools::sculpt_radial_mandala`.
#[derive(Clone, Copy, Default)]
pub struct SculptRadialMandalaTool<'a> {
    /// One of 14 Pro Sculpt Brushes. One of: draw, smooth, grab, inflate, mask, crease, pinch, clayStrips, flatten, snakeHook, twist, elasticGrab, scrape, clothFold.
    pub brush: &'a str,
    /// Target mesh object name or UUID.
    pub object: &'a str,
    /// Stroke path points in world space.
    pub points: &'a [Vector],
    /// Invert brush direction (default false).
    pub invert: Option<bool>,
    /// Radial symmetry axis: x, y, z (default y). One of: x, y, z.
    pub radial_axis: Option<&'a str>,
    /// N-fold radial symmetry copies 1..16 (default 8).
    pub radial_count: Option<i64>,
    /// Brush radius in meters (default 0.35).
    pub radius: Option<f64>,
    /// Brush strength 0.05..1.0 (default 0.65).
    pub strength: Option<f64>,
}
impl Fields for SculptRadialMandalaTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("brush", &self.brush);
        out.field("object", &self.object);
        out.field("points", &self.points);
        out.optional("invert", &self.invert);
        out.optional("radialAxis", &self.radial_axis);
        out.optional("radialCount", &self.radial_count);
        out.optional("radius", &self.radius);
        out.optional("strength", &self.strength);
    }
}

/// The settings of `Tools::render_aov_passes`.
#[derive(Clone, Copy, Default)]
pub struct RenderAovPassesTool<'a> {
    /// Directory path to write beauty.png, albedo.png, normal.png, depth.png, and composited.png.
    pub output_directory: &'a str,
    /// Optional compositor preset: default, tealorange, crisp, dreamy, noir.
    pub compositor_preset: Option<&'a str>,
    /// Render height px (default 540).
    pub height: Option<i64>,
    /// Path tracer samples per pixel (default 32).
    pub spp: Option<i64>,
    /// Render width px (default 960).
    pub width: Option<i64>,
}
impl Fields for RenderAovPassesTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("outputDirectory", &self.output_directory);
        out.optional("compositorPreset", &self.compositor_preset);
        out.optional("height", &self.height);
        out.optional("spp", &self.spp);
        out.optional("width", &self.width);
    }
}

/// The settings of `Tools::compositor_apply_graph`.
#[derive(Clone, Copy, Default)]
pub struct CompositorApplyGraphTool<'a> {
    /// Source PNG file path.
    pub input_path: &'a str,
    /// Destination composited PNG file path.
    pub output_path: &'a str,
    /// Preset name: default, tealorange, crisp, dreamy, noir (default tealorange).
    pub preset: Option<&'a str>,
}
impl Fields for CompositorApplyGraphTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("inputPath", &self.input_path);
        out.field("outputPath", &self.output_path);
        out.optional("preset", &self.preset);
    }
}

/// The settings of `Tools::geonodes_add_v95_preset`.
#[derive(Clone, Copy, Default)]
pub struct GeonodesAddV95PresetTool<'a> {
    /// Target mesh object name or UUID.
    pub object: &'a str,
    /// Preset graph: helixSpline, spikedTorus, or grassyGrid. One of: helixSpline, spikedTorus, grassyGrid.
    pub preset: &'a str,
}
impl Fields for GeonodesAddV95PresetTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("object", &self.object);
        out.field("preset", &self.preset);
    }
}

/// The settings of `Tools::character_studio_bake`.
#[derive(Clone, Copy)]
pub struct CharacterStudioBakeTool<'a> {
    /// Source clip name or UUID. The original stays unchanged.
    pub clip: &'a str,
    pub controls: &'a Json,
    /// Free leaf joint name or UUID.
    pub joint: &'a str,
    /// Armature name or UUID.
    pub skeleton: &'a str,
}
impl Fields for CharacterStudioBakeTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("clip", &self.clip);
        out.field("controls", &self.controls);
        out.field("joint", &self.joint);
        out.field("skeleton", &self.skeleton);
    }
}

/// The settings of `Tools::character_studio_add`.
#[derive(Clone, Copy, Default)]
pub struct CharacterStudioAddTool<'a> {
    /// Unbound portrait mesh name or UUID, such as Head II. Omit the recipe for a fitted walking body. Without a portrait, a recipe is required.
    pub portrait: Option<&'a str>,
    /// Complete editable draft returned by character_studio_recipe or character_studio_open.
    pub recipe: Option<&'a Json>,
    /// Floor position in meters. Defaults to the origin for a portrait and open floor space for a new figure.
    pub translation: Option<Vector>,
}
impl Fields for CharacterStudioAddTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("portrait", &self.portrait);
        out.optional("recipe", &self.recipe);
        out.optional("translation", &self.translation);
    }
}

/// The settings of `Tools::character_studio_edit`.
#[derive(Clone, Copy, Default)]
pub struct CharacterStudioEditTool<'a> {
    /// Body or armature name or UUID. Inspection, paired photo fitting and skin relighting also accept a Head II mesh name or portraitID from character_studio_inspect.
    pub character: &'a str,
    /// Iona scene portrait only. Relative aging from -1 (younger) to 1 (older). Zero restores the fitted look. Omit to preserve.
    pub age: Option<f64>,
    /// Iona scene portrait only. Bare head depth at the brow, 184–210 mm. Moves fitted hair with the skull. Review separately from procedural face edits.
    pub cranial_depth_mm: Option<f64>,
    pub face: Option<&'a Json>,
    /// Front scene_reference_picture name or UUID. Pair with profilePhoto to fit four editable shapes on a standalone or attached Head II portrait, or on Iona. Review fitting alone.
    pub front_photo: Option<&'a str>,
    /// Style all hair layers on a fitted Head II character together. Omit values to preserve them. Review separately from other edits.
    pub groom: Option<&'a Json>,
    /// Iona strand portrait only. Added fibers per combed guide, from 0 to the strand budget in face.hairMaxChildren.
    pub hair_children: Option<i64>,
    /// Iona strand portrait only. Group ends together from 0 (open) to 1 (tight).
    pub hair_clump: Option<f64>,
    /// Iona strand portrait only. Variation along the loose fibers from 0 to 1.
    pub hair_flyaways: Option<f64>,
    /// Iona strand portrait only. Relative finish from -1 (matte) to 1 (silky).
    pub hair_luster: Option<f64>,
    /// Fitted strand hair. Multiply the current palette at the roots by this sRGB #RRGGBB tint, white for unchanged. Omit to keep.
    pub hair_roots: Option<&'a str>,
    /// Fitted strand hair. Multiply the current palette at the tips by this sRGB #RRGGBB tint, white for unchanged. Omit to keep.
    pub hair_tips: Option<&'a str>,
    /// Target height of the base mesh from 0.1 to 20 meters. Uniformly scales the body and its rig about the body origin.
    pub height_meters: Option<f64>,
    /// Iona scene portrait with optical eyes only. Linear RGB components from 0 to 1. Preserves the iris texture, pupil and cornea. Omit to keep.
    pub iris_color: Option<Vector>,
    /// Fitted Iona lips. Relative gloss from -1 (matte) to 1 (glossy). Zero restores the original finish. Omit to preserve.
    pub lip_gloss: Option<f64>,
    /// Fitted Iona lips. Relative pigment from -1 (pale) to 1 (rose). Zero restores the underlying color. Omit to preserve.
    pub lip_tint: Option<f64>,
    /// Create and select an editable copy of the fitted portrait’s active performance. Request separately from other edits. Give a nonzero control or speech cues.
    pub performance: Option<&'a Json>,
    /// Fitted Head II character. Change any available state.portrait sliders from -1 to 1. Zero restores that slider's starting appearance. Omit to preserve.
    pub portrait: Option<&'a Json>,
    /// Side reference picture name or UUID for frontPhoto. Use a full left or right profile. Fitting replaces four photo shapes. Adjust each with shape_key_set_weight on the portrait mesh.
    pub profile_photo: Option<&'a str>,
    /// Legacy toggle. True selects even from source, false restores source. Review separately with character only.
    pub relight_skin: Option<bool>,
    /// Head II skin. Review separately with character only. Source restores original color, even softens baked shadows, detail preserves freckles and eyelid contrast, softLids softens lid shadows on the Detail texture. Inspect state.skinLightMode first. One of: source, even, detail, softLids.
    pub skin_light_mode: Option<&'a str>,
    /// Iona scene portrait only. Relative pigmentation from -1 (deeper) to 1 (lighter). Zero restores the fitted color. Omit to preserve.
    pub skin_tone: Option<f64>,
    /// Shape key weights by exact name or UUID. For Iona, inspect state.face.sculpt for available regional names and ranges. Example {"jawOpen":0.25}.
    pub weights: Option<&'a Json>,
}
impl Fields for CharacterStudioEditTool<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("character", &self.character);
        out.optional("age", &self.age);
        out.optional("cranialDepthMM", &self.cranial_depth_mm);
        out.optional("face", &self.face);
        out.optional("frontPhoto", &self.front_photo);
        out.optional("groom", &self.groom);
        out.optional("hairChildren", &self.hair_children);
        out.optional("hairClump", &self.hair_clump);
        out.optional("hairFlyaways", &self.hair_flyaways);
        out.optional("hairLuster", &self.hair_luster);
        out.optional("hairRoots", &self.hair_roots);
        out.optional("hairTips", &self.hair_tips);
        out.optional("heightMeters", &self.height_meters);
        out.optional("irisColor", &self.iris_color);
        out.optional("lipGloss", &self.lip_gloss);
        out.optional("lipTint", &self.lip_tint);
        out.optional("performance", &self.performance);
        out.optional("portrait", &self.portrait);
        out.optional("profilePhoto", &self.profile_photo);
        out.optional("relightSkin", &self.relight_skin);
        out.optional("skinLightMode", &self.skin_light_mode);
        out.optional("skinTone", &self.skin_tone);
        out.optional("weights", &self.weights);
    }
}

impl Tools<'_> {
    /// Relax a keyed pose toward the keys around it, push it to exaggerate it, or carry it forward to later keys. One undo step.
    pub fn rig_pose_shape(&self, settings: RigPoseShapeTool) -> Result<ToolReply> {
        self.0.tool("rig_pose_shape", &settings)
    }

    /// Key a chosen set of values at once, such as position only, a whole pose or a face, and keep own sets in the project. One undo step.
    pub fn key_set(&self, settings: KeySetTool) -> Result<ToolReply> {
        self.0.tool("key_set", &settings)
    }

    /// Turn parts that are inside out, closed or open only at a small end, so that lamps light them in final pictures and games draw them. Only those parts change, together with the object's detail levels, and the shape stays the same. Open surfaces such as cloth and leaves, the inner walls of hollow shapes, and rooms around the camera are left alone. One undo step.
    pub fn mesh_turn_right_side_out(&self, settings: MeshTurnRightSideOutTool) -> Result<ToolReply> {
        self.0.tool("mesh_turn_right_side_out", &settings)
    }

    /// Find out how the camera of a video moved, so that 3D objects stand firmly in it. In one call and one undo step it adds a camera that moves as in the video, shows the video behind the scene, and puts the floor of the video at height 0 with the middle of the scene on it. Works for a clip where nothing moves but the camera, filmed while walking a step or two. Look at 'quality' in the reply: good, fair or poor, with advice for a better clip. If the floor is wrong, pass 'floor'. The size is a guess until you pass 'known'. Set 'dryRun' to only measure. Takes about as long as the video lasts.
    pub fn match_video(&self, settings: MatchVideoTool) -> Result<ToolReply> {
        self.0.tool("match_video", &settings)
    }

    /// Take bones away for a game, in one undo step. What they pulled on goes to the bones that move most alike, and every clip keeps its look. The answer says how far the surface moves at most, in mm. Bones that a goal, a grip or an attached object needs are refused, with the reason. Call it without remove and limits to list the groups of bones.
    pub fn rig_reduce_bones(&self, settings: RigReduceBonesTool) -> Result<ToolReply> {
        self.0.tool("rig_reduce_bones", &settings)
    }

    /// Add a MacCad Live Link assembly and its motion to this document. Use cad_link_refresh for an existing link.
    pub fn cad_link_load(&self, settings: CadLinkLoadTool) -> Result<ToolReply> {
        self.0.tool("cad_link_load", &settings)
    }

    /// Read a new snapshot of the same MacCad assembly, keeping local finishes and compatible sculpt work.
    pub fn cad_link_refresh(&self, settings: CadLinkRefreshTool) -> Result<ToolReply> {
        self.0.tool("cad_link_refresh", &settings)
    }

    /// Read the MacCad link, revision, parts, local finishes, motion count and permitted sculpt limits in millimeters.
    pub fn cad_link_status(&self) -> Result<ToolReply> {
        self.0.tool("cad_link_status", &NoFields)
    }

    /// Change a linked MacCad part's finish, including on fixed parts. Supply one or more values. Omitted values stay unchanged.
    pub fn cad_link_finish(&self, settings: CadLinkFinishTool) -> Result<ToolReply> {
        self.0.tool("cad_link_finish", &settings)
    }

    /// Stage a linked product with a camera, area lights, tabletop and fine material detail. Undo as one edit. Does not change CAD return values.
    pub fn cad_link_studio(&self, settings: CadLinkStudioTool) -> Result<ToolReply> {
        self.0.tool("cad_link_studio", &settings)
    }

    /// Set the absolute offset of the region authorized by MacCad. Supply either amountMM or four controlsMM on supported parts. Fixed parts cannot be reshaped.
    pub fn cad_link_sculpt(&self, settings: CadLinkSculptTool) -> Result<ToolReply> {
        self.0.tool("cad_link_sculpt", &settings)
    }

    /// Write the local finish and sculpt edits for review in MacCad. Leaves the source and current document unchanged.
    pub fn cad_link_return(&self, settings: CadLinkReturnTool) -> Result<ToolReply> {
        self.0.tool("cad_link_return", &settings)
    }

    /// Attach a seeded tree prototype with editable density and coverage fields.
    pub fn geo_nodes_create_forest(&self, settings: GeoNodesCreateForestTool) -> Result<ToolReply> {
        self.0.tool("geo_nodes_create_forest", &settings)
    }

    /// Update a socket, mute a geometry node, or install a typed field program on any node that reads fields, as one undoable edit.
    pub fn geo_nodes_edit_fields(&self, settings: GeoNodesEditFieldsTool) -> Result<ToolReply> {
        self.0.tool("geo_nodes_edit_fields", &settings)
    }

    /// Read a sorted page of mesh fields, scattered points or shared instances by stable element ID.
    pub fn geo_nodes_spreadsheet(&self, settings: GeoNodesSpreadsheetTool) -> Result<ToolReply> {
        self.0.tool("geo_nodes_spreadsheet", &settings)
    }

    /// Insert a non-destructive Realize Instances node before output.
    pub fn geo_nodes_realize(&self, settings: GeoNodesRealizeTool) -> Result<ToolReply> {
        self.0.tool("geo_nodes_realize", &settings)
    }

    /// List every geometry node with its purpose, sockets, settings and the fields it reads, and every field operation.
    pub fn geo_nodes_catalog(&self, settings: GeoNodesCatalogTool) -> Result<ToolReply> {
        self.0.tool("geo_nodes_catalog", &settings)
    }

    /// Read an object's geometry node graph: nodes, settings, links, and the inputs it shows on the object with their values.
    pub fn geo_nodes_get(&self, settings: GeoNodesGetTool) -> Result<ToolReply> {
        self.0.tool("geo_nodes_get", &settings)
    }

    /// Give an object a ready graph. vine runs a tube with leaves along a curve, fence sets posts and rails along a curve, scatterAvoiding scatters stones that keep clear of another object, building makes a house whose windows differ, radial repeats this shape in a ring or spiral.
    pub fn geo_nodes_apply_starter(&self, settings: GeoNodesApplyStarterTool) -> Result<ToolReply> {
        self.0.tool("geo_nodes_apply_starter", &settings)
    }

    /// Change a geometry node graph as one undoable edit. Steps run in order and nothing changes if one fails. The graph is created when the object has none.
    pub fn geo_nodes_edit_graph(&self, settings: GeoNodesEditGraphTool) -> Result<ToolReply> {
        self.0.tool("geo_nodes_edit_graph", &settings)
    }

    /// Set the values one object uses for the inputs its graph shows. Other objects with the same graph keep theirs.
    pub fn geo_nodes_set_inputs(&self, settings: GeoNodesSetInputsTool) -> Result<ToolReply> {
        self.0.tool("geo_nodes_set_inputs", &settings)
    }

    /// Give other mesh objects the same graph as one undoable edit. Each keeps its own input values that still fit.
    pub fn geo_nodes_share(&self, settings: GeoNodesShareTool) -> Result<ToolReply> {
        self.0.tool("geo_nodes_share", &settings)
    }

    /// Key one input of an object's graph at a frame, as one undoable edit. Keying an existing frame changes that key.
    pub fn geo_nodes_key_input(&self, settings: GeoNodesKeyInputTool) -> Result<ToolReply> {
        self.0.tool("geo_nodes_key_input", &settings)
    }

    /// List reusable geometry node groups with settings, users and whether the library keeps them, and ready groups such as a fence and a gable roof.
    pub fn geo_group_list(&self) -> Result<ToolReply> {
        self.0.tool("geo_group_list", &NoFields)
    }

    /// Read the inside of a geometry node group: its nodes, links, settings, and what goes in and comes out.
    pub fn geo_group_get(&self, settings: GeoGroupGetTool) -> Result<ToolReply> {
        self.0.tool("geo_group_get", &settings)
    }

    /// Turn nodes of an object's geometry graph into one reusable group. The result stays the same, and shown, keyed or driven settings become settings of the group.
    pub fn geo_group_create(&self, settings: GeoGroupCreateTool) -> Result<ToolReply> {
        self.0.tool("geo_group_create", &settings)
    }

    /// Change a geometry node group once for every object that uses it, as one undoable edit. Each object keeps its own values that still fit.
    pub fn geo_group_edit(&self, settings: GeoGroupEditTool) -> Result<ToolReply> {
        self.0.tool("geo_group_edit", &settings)
    }

    /// Put a geometry node group on one or more objects, each with its own values, as one undoable edit. Ready groups work too, and a roof takes the size of its object.
    pub fn geo_group_use(&self, settings: GeoGroupUseTool) -> Result<ToolReply> {
        self.0.tool("geo_group_use", &settings)
    }

    /// Take a group in an object's geometry graph apart into its nodes. The result stays the same, and other objects keep the group.
    pub fn geo_group_ungroup(&self, settings: GeoGroupUngroupTool) -> Result<ToolReply> {
        self.0.tool("geo_group_ungroup", &settings)
    }

    /// Draw a finished rope, vine or wooden fence along a few places on a model. It lies on the surface and stays an editable curve.
    pub fn draw_piece(&self, settings: DrawPieceTool) -> Result<ToolReply> {
        self.0.tool("draw_piece", &settings)
    }

    /// Add a house or city building with floors, a front door, balconies and lit windows that differ. Its size, windows, variety and colors stay adjustable.
    pub fn building_add(&self, settings: BuildingAddTool) -> Result<ToolReply> {
        self.0.tool("building_add", &settings)
    }

    /// Create an empty groom, bind or append distributed guides, plant individual roots, style or inspect guides on the evaluated mesh. Stroke points are world coordinates. Distances and radii use local meters. Rebinding is atomic.
    pub fn mesh_groom(&self, settings: MeshGroomTool) -> Result<ToolReply> {
        self.0.tool("mesh_groom", &settings)
    }

    /// Create, subdivide the highest detail level, switch, reshape, reproject, inspect or remove a multiresolution sculpt. Use mesh_sculpt_stroke on the active level.
    pub fn mesh_multires(&self, settings: MeshMultiresTool) -> Result<ToolReply> {
        self.0.tool("mesh_multires", &settings)
    }

    /// Draw an editable curve object through world positions, or continue an end of an existing curve. mode points places a point at every position. mode freehand fits few smooth points to a dense stroke and keeps its corners. All or nothing, one undo step.
    pub fn curve_draw(&self, settings: CurveDrawTool) -> Result<ToolReply> {
        self.0.tool("curve_draw", &settings)
    }

    /// Edit the points of an editable curve object. Start with inspect: it lists points with world positions. Point numbers start at 0 and change after insert, delete, extrude, split, join and reverse; every result lists the current selection. follow makes text run along a curve and keeps it linked. Each call is one undo step, and a refusal changes nothing.
    pub fn curve_edit(&self, settings: CurveEditTool) -> Result<ToolReply> {
        self.0.tool("curve_edit", &settings)
    }

    /// Age a mesh object along its own shape: worn edges, crevice dirt, dust, drips, fingerprints and wetness, baked into image maps on a material of its own. Materials with a real size keep their full detail below the wear. The original material stays untouched. apply starts from the object's present wear settings, or from a preset, and changes only what you pass. It also brings outdated wear up to date. remove restores the original. inspect reports settings, readiness and whether the wear is current.
    pub fn object_wear(&self, settings: ObjectWearTool) -> Result<ToolReply> {
        self.0.tool("object_wear", &settings)
    }

    /// Make it look realistic. For the whole scene, keep the lighting layout, soften shadows, shade corners and use ACES. Add sunlit haze, glow, Fresnel reflections, water caustics and a denoised render where applicable. Name plain water Water and shiny floors Polished Floor. Give plain materials the surface of what they are made of, in one undo step: grain, relief, uneven shine, light inside skin and leaves, and worn edges on wood, metal and stone. Shapes and colors stay recognizable. Names of materials and objects decide the surface, so name things for what they are, such as Oak Door or Copper Pot. Materials that already have pictures, nodes, a pattern or glow are left alone. preview changes nothing and reports what would happen.
    pub fn make_realistic(&self, settings: MakeRealisticTool) -> Result<ToolReply> {
        self.0.tool("make_realistic", &settings)
    }

    /// Say how large a material's pictures are in the real world, so that wood grain, bricks or weave keep their true size on every object. set starts from the present values and changes only what you pass. remove lets the pictures follow the UV map again. inspect reports the values. The materials that come with MacPoly already have their real size. Works for opaque materials with ordinary pictures.
    pub fn material_real_size(&self, settings: MaterialRealSizeTool) -> Result<ToolReply> {
        self.0.tool("material_real_size", &settings)
    }

    /// Make objects and scattered pieces that share a material each look a little different, so that a brick wall or a wooden floor does not look stamped. Every copy keeps its look when it moves or is saved. set starts from the present values, or from a gentle setting, and changes only what you pass. remove makes all copies alike again. inspect reports the values. A wall that is one single mesh counts as one copy.
    pub fn material_vary_copies(&self, settings: MaterialVaryCopiesTool) -> Result<ToolReply> {
        self.0.tool("material_vary_copies", &settings)
    }

    /// Check whether bumps are inside out, and turn them around. MacPoly reads the green of a normal map as pointing down the picture (DirectX), while most downloads point it up (OpenGL), which makes bumps look like dents. Imported GLB, USD and FBX files are converted already. Use this for pictures you add yourself. Without turn it only reports the direction that each picture shows: down is right, up is inside out, and unclear means flat or too faint to tell. With turn it turns the bumps of the named materials, also where other materials share the picture, as one undoable edit.
    pub fn material_relief(&self, settings: MaterialReliefTool) -> Result<ToolReply> {
        self.0.tool("material_relief", &settings)
    }

    /// Draw materials as in a hand-drawn film: clean tones with a shadow color of their own, stepped shine, rim light and ink lines, the same in the working view and in final pictures. set starts from the present look, or from preset, and changes only what you pass. remove goes back to realistic light. inspect reports the values. The base color and its pictures stay as they are. Lace and stitches of a ruffle are drawn along with its cloth when they have no look yet, and alsoDrawn names them. Pass figures instead of materials to draw a whole character in one step.
    pub fn material_anime(&self, settings: MaterialAnimeTool) -> Result<ToolReply> {
        self.0.tool("material_anime", &settings)
    }

    /// List every material node with its purpose, sockets, settings, ranges and choices.
    pub fn material_nodes_catalog(&self, settings: MaterialNodesCatalogTool) -> Result<ToolReply> {
        self.0.tool("material_nodes_catalog", &settings)
    }

    /// Read a material's nodes, connections, image size, followed object and problems, and whether its images are up to date.
    pub fn material_nodes_get(&self, settings: MaterialNodesGetTool) -> Result<ToolReply> {
        self.0.tool("material_nodes_get", &settings)
    }

    /// Build a material from nodes, replacing the nodes it has. MacPoly makes its color, metal, roughness, bump and glow images as one undoable edit.
    pub fn material_nodes_set(&self, settings: MaterialNodesSetTool) -> Result<ToolReply> {
        self.0.tool("material_nodes_set", &settings)
    }

    /// Change a material's nodes, image size or followed object as one undoable edit. Steps run in order and nothing changes if one fails.
    pub fn material_nodes_edit(&self, settings: MaterialNodesEditTool) -> Result<ToolReply> {
        self.0.tool("material_nodes_edit", &settings)
    }

    /// Give a material a ready set of nodes, replacing the nodes it has. marble: Polished white stone with soft gray veins. oak: Warm planks with fine grain and a satin finish. bricks: Rough red bricks set back by pale mortar. tiles: Shiny blue tiles, each a little different. concrete: Matte gray with stains and small pores. rust: Bare steel eaten by rough orange rust. hammeredCopper: Bright copper with round hammer marks. leather: Dark brown hide with fine creases. fabric: Threads that cross over and under. lava: Dark crust over glowing cracks. ice: Pale blue ice with white fractures. camouflage: Flat patches in four forest colors. rippleEnamel: Raised gold rings on polished teal enamel. lapisMosaic: Cobalt tiles with raised golden borders and deep blue centers.
    pub fn material_nodes_apply_ready(&self, settings: MaterialNodesApplyReadyTool) -> Result<ToolReply> {
        self.0.tool("material_nodes_apply_ready", &settings)
    }

    /// Make a material's images again after the followed shape or a source picture changed.
    pub fn material_nodes_update(&self, settings: MaterialNodesUpdateTool) -> Result<ToolReply> {
        self.0.tool("material_nodes_update", &settings)
    }

    /// Remove a material's nodes and keep its look as ordinary images.
    pub fn material_nodes_remove(&self, settings: MaterialNodesRemoveTool) -> Result<ToolReply> {
        self.0.tool("material_nodes_remove", &settings)
    }

    /// Paint a mesh object in layers above its original material. Strokes follow the surface across UV seams. The flattened result is ordinary image maps. inspect reports layers and what is in the way. setup unwraps or turns nodes into images. stroke, fill and gradient paint on a layer and make one when there is none. flatten keeps the look and drops the layers. remove restores the original material exactly.
    pub fn object_paint(&self, settings: ObjectPaintTool) -> Result<ToolReply> {
        self.0.tool("object_paint", &settings)
    }

    /// List, make, change, hide or remove the face sets of a sculpt. Works on triangle, dynamic and detail-level sculpts. Paint sets with mesh_sculpt_stroke and the faceSet brush.
    pub fn mesh_face_sets(&self, settings: MeshFaceSetsTool) -> Result<ToolReply> {
        self.0.tool("mesh_face_sets", &settings)
    }

    /// Change the sculpt mask: grow, shrink, blur, sharpen, add cavities or edges, clear, invert, or mask inside an outline. extract makes a new closed object from the masked faces.
    pub fn mesh_sculpt_mask(&self, settings: MeshSculptMaskTool) -> Result<ToolReply> {
        self.0.tool("mesh_sculpt_mask", &settings)
    }

    /// Cut away or fill the part of a closed triangle sculpt inside an outline, straight through in the viewing direction. The result is closed. Refuses detail levels, open meshes and hidden faces without changing anything.
    pub fn mesh_sculpt_trim(&self, settings: MeshSculptTrimTool) -> Result<ToolReply> {
        self.0.tool("mesh_sculpt_trim", &settings)
    }

    /// Knife: cut a mesh along explicit points on vertices, edges or inside faces, across every face between them. Points on one face are joined there. Others are joined as seen from 'eye' or along 'direction', by default looking straight at the surface between them. A cut that ends inside a face is joined to its nearest reachable corner, and a loop inside a face gets two joining edges. One undo step. Nothing changes on failure.
    pub fn mesh_cut(&self, settings: MeshCutTool) -> Result<ToolReply> {
        self.0.tool("mesh_cut", &settings)
    }

    /// Hide, reveal or isolate objects or parts of one mesh, to work without clutter. Hidden objects still render, and hidden parts stay in renders and exports. One undo step.
    pub fn visibility_change(&self, settings: VisibilityChangeTool) -> Result<ToolReply> {
        self.0.tool("visibility_change", &settings)
    }

    /// Copy, cut or paste objects with children, materials, modifiers, rigs and motion, also from one open project to another. Leaves the person's own clipboard alone.
    pub fn clipboard_use(&self, settings: ClipboardUseTool) -> Result<ToolReply> {
        self.0.tool("clipboard_use", &settings)
    }

    /// Join two or more mesh objects into one. Every part keeps its place and materials. The first keeps its name, pivot and modifiers, the others are gone. Touching parts are not fused; use mesh_boolean.
    pub fn objects_join(&self, settings: ObjectsJoinTool) -> Result<ToolReply> {
        self.0.tool("objects_join", &settings)
    }

    /// Move, turn or resize the selected objects or mesh parts along chosen directions and around a chosen point, as one undo step.
    pub fn selection_transform(&self, settings: SelectionTransformTool) -> Result<ToolReply> {
        self.0.tool("selection_transform", &settings)
    }

    /// Select objects or mesh parts inside an outline drawn on the active camera's picture, like the lasso. Covered parts stay out by default.
    pub fn selection_region(&self, settings: SelectionRegionTool) -> Result<ToolReply> {
        self.0.tool("selection_region", &settings)
    }

    /// Set the same values on many objects: visibility, place, light, camera, material or modifier. What you leave out stays as it is on each. One undo step.
    pub fn objects_edit(&self, settings: ObjectsEditTool) -> Result<ToolReply> {
        self.0.tool("objects_edit", &settings)
    }

    /// Tidy the scene list: order objects and collections, put them into a collection, or under a parent object. Nothing moves in the scene. One undo step.
    pub fn scene_arrange(&self, settings: SceneArrangeTool) -> Result<ToolReply> {
        self.0.tool("scene_arrange", &settings)
    }

    /// Edit the active UV map of a mesh in place: move, split, stitch, relax, unfold around pins, straighten, line up, pack, stack or copy. Other maps, pins, cut marks and materials stay. One undo step. Use action inspect for pieces, bounds and stretch.
    pub fn uv_edit(&self, settings: UVEditTool) -> Result<ToolReply> {
        self.0.tool("uv_edit", &settings)
    }

    /// Save the active UV map of a mesh as a PNG with a clear background, to paint over in another app.
    pub fn uv_layout_image(&self, settings: UVLayoutImageTool) -> Result<ToolReply> {
        self.0.tool("uv_layout_image", &settings)
    }

    /// Give several textured objects one material with one shared set of images, looking the same as before, so a game draws them with one material. Packs their UV maps into a new shared one and draws color, opacity, roughness, metal, normal, occlusion and glow into it. Objects whose materials cannot be one, such as with another clear coat or transparency, get a set of their own in the same step, listed in sets. One object can be in several sets, such as a lantern whose glass and metal differ: it stays one mesh with one material slot for each set. The old materials stay in the project. One undo step.
    pub fn texture_set(&self, settings: TextureSetTool) -> Result<ToolReply> {
        self.0.tool("texture_set", &settings)
    }

    /// Draw what detailed models show into one set of images for their low-poly copies: color, roughness, metal, glow, normal, occlusion, curvature and height, for one or many objects at once. Maps that are not baked keep the present look. Low-poly materials that cannot be one, such as the glass and the metal of a lantern, get a set of images each, listed in sets. Curvature and height become project images and never change the material. One undo step.
    pub fn detail_bake(&self, settings: DetailBakeTool) -> Result<ToolReply> {
        self.0.tool("detail_bake", &settings)
    }

    /// Trace the light and shadow of the scene once and draw them into one image with a second UV map, so that a low-poly game model looks lit at almost no cost. With into points, the light goes into the points of the meshes instead, which needs neither an image nor a UV map and suits small props with enough points. Lamps, sky, glowing surfaces and light that bounces all count. Colors and their UV map stay as they are, other objects keep their look, and GLB and FBX carry the second UV map, or the light in the vertex colors. Baking again replaces the earlier light. Renders in MacPoly go on using the real lamps. One undo step.
    pub fn light_bake(&self, settings: LightBakeTool) -> Result<ToolReply> {
        self.0.tool("light_bake", &settings)
    }

    /// List, add, change, scale, duplicate or remove pictures to model against. They show only in the editor viewport and never in renders, exports, print checks or scene bounds. Lengths are in meters. A picture faces local +Z.
    pub fn scene_reference_picture(&self, settings: SceneReferencePictureTool) -> Result<ToolReply> {
        self.0.tool("scene_reference_picture", &settings)
    }

    /// Bind a mesh to an armature with weights that follow the shape of the mesh, so that one leg does not pull the other. Small loose parts follow what they sit on. Vertices it could not solve are named.
    pub fn rig_shape_weights(&self, settings: RigShapeWeightsTool) -> Result<ToolReply> {
        self.0.tool("rig_shape_weights", &settings)
    }

    /// Edit the weights of a bound mesh in one step. mirror copies one side to the other by bone name and position. Locked bones keep their weights.
    pub fn rig_weight_tool(&self, settings: RigWeightToolTool) -> Result<ToolReply> {
        self.0.tool("rig_weight_tool", &settings)
    }

    /// Paint the weight of one bone along a path of world positions on the resting mesh, as one undo step.
    pub fn rig_weight_stroke(&self, settings: RigWeightStrokeTool) -> Result<ToolReply> {
        self.0.tool("rig_weight_stroke", &settings)
    }

    /// Pose bones without changing their rest place or weights. rotate and scale take several bones. move drags the goal of an IK chain, or turns the bones above with followChain. mirror copies the pose of the bones to the other side. rotate, move and scale add to the pose that is already there, at a frame of a clip as well, unless you pass fromRest. For a whole animation use rig_animate. save keeps the pose in the armature, and blend with amount 1 puts it back. All of these carry IK goals. Give clip and frame to write keys.
    pub fn rig_pose_edit(&self, settings: RigPoseEditTool) -> Result<ToolReply> {
        self.0.tool("rig_pose_edit", &settings)
    }

    /// Add, change, remove or list constraints that make bones follow curves, objects or other bones. splineIK lays a chain ending at the bone along a curve object. Names in the app: dampedTrack is Aim At, copyRotation is Match Rotation, splineIK is Follow a Curve.
    pub fn rig_bone_relation(&self, settings: RigBoneRelationTool) -> Result<ToolReply> {
        self.0.tool("rig_bone_relation", &settings)
    }

    /// Create bones, IK and weights inside a mesh of a standing person who faces +Z, in one undo step. Markers are guessed from the mesh when omitted. With preview, only the markers are returned.
    pub fn rig_add_human(&self, settings: RigAddHumanTool) -> Result<ToolReply> {
        self.0.tool("rig_add_human", &settings)
    }

    /// Report the path of objects and bones through a clip with key positions. Nothing is added to the document.
    pub fn motion_trails(&self, settings: MotionTrailsTool) -> Result<ToolReply> {
        self.0.tool("motion_trails", &settings)
    }

    /// Read which bones move each point of a mesh, and how much. Vertex IDs start at 1, as in the other mesh tools.
    pub fn rig_get_weights(&self, settings: RigGetWeightsTool) -> Result<ToolReply> {
        self.0.tool("rig_get_weights", &settings)
    }

    /// Set exact bone weights on points of a mesh, in one undo step. Other points keep theirs. To bind a mesh by hand, name the skeleton and cover all points.
    pub fn rig_set_weights(&self, settings: RigSetWeightsTool) -> Result<ToolReply> {
        self.0.tool("rig_set_weights", &settings)
    }

    /// Add a game character that is ready to move, low-poly or with a face, clothes and separate fingers: bones, weights, colors and clips for idle, walk, run, jump and attack, in one undo step. The moves are worked out for the legs and shoes of this body, so feet stay flat and do not slide. The reply gives the speed in meters per second at which the game has to move the character in each clip. For a standing illustration, add it with scene_reference_picture and pass its pictureID as picture to estimate proportions and colors on this Mac. It faces +Z and stands on the floor. Give it hair with character_hair and clothes with character_dress. Add props as objects of their own, and give them bones with rig_bind_automatic_weights.
    pub fn character_add(&self, settings: CharacterAddTool) -> Result<ToolReply> {
        self.0.tool("character_add", &settings)
    }

    /// Give any armature of a person ready moves in one undo step: idle, walk, run, jump, attack, friendly gestures such as wave, nod, point, cheer, sit down, talk and dance, flips, or stances and blows with a weapon, as clips named '\<character> Walk' and so on. Works on armatures from character_add and rig_add_human, and on imported ones with common bone names, tall or short. Each move is worked out for this body, so feet stay flat and do not slide. For weapon moves the reply says where in the right hand a handle goes, and for sitDown how high the seat has to be. For a move of your own, use rig_animate.
    pub fn character_moves(&self, settings: CharacterMovesTool) -> Result<ToolReply> {
        self.0.tool("character_moves", &settings)
    }

    /// Give a character a rifle or a pistol in one undo step: a simple gun that fits its hands and arms, held by the right hand, with clips for ready, aim, fire, reload and run. The slide or bolt moves when it fires, and the magazine leaves the gun and comes back when it reloads. Both hands stay on the gun. Call it again to change the moves of a gun that is there. For your own gun model, use character_moves, whose reply gives the grip and the size.
    pub fn character_gun(&self, settings: CharacterGunTool) -> Result<ToolReply> {
        self.0.tool("character_gun", &settings)
    }

    /// Check whether clips of an armature look right in a game, without changing anything: how fast the game has to move the character, whether feet slide or sink into the floor, whether loops start again without a jump, whether a flight falls the way gravity makes it fall, and whether the mesh comes apart at a joint. Each finding names the frame, the size and what helps.
    pub fn motion_check(&self, settings: MotionCheckTool) -> Result<ToolReply> {
        self.0.tool("motion_check", &settings)
    }

    /// Create or inspect a Studio draft. Start with a preset (default Mira) or complete recipe. Merge native fields, for example {"height":1.8,"motion":"wave"}. Set changes.strandHair to an object for windblown strands or null to restore the prior cut. Returns the full validated recipe without changing the scene.
    pub fn character_studio_recipe(&self, settings: CharacterStudioRecipeTool) -> Result<ToolReply> {
        self.0.tool("character_studio_recipe", &settings)
    }

    /// Read and validate a .mpcharacter recipe. The current scene and Studio window are unchanged.
    pub fn character_studio_open(&self, settings: CharacterStudioOpenTool) -> Result<ToolReply> {
        self.0.tool("character_studio_open", &settings)
    }

    /// Save a validated Studio recipe to a new .mpcharacter file. Existing files are preserved.
    pub fn character_studio_save(&self, settings: CharacterStudioSaveTool) -> Result<ToolReply> {
        self.0.tool("character_studio_save", &settings)
    }

    /// Inspect, add, edit, move or remove native motion keys in a Studio recipe. Returns a new draft, current keys and limits. Times are playable frames of the selected motion.
    pub fn character_studio_keys(&self, settings: CharacterStudioKeysTool) -> Result<ToolReply> {
        self.0.tool("character_studio_keys", &settings)
    }

    /// Read or adjust the Studio diagram's ten body controls. Returns settings and limits. Locks are separate from the draft and apply to this request.
    pub fn character_studio_shape(&self, settings: CharacterStudioShapeTool) -> Result<ToolReply> {
        self.0.tool("character_studio_shape", &settings)
    }

    /// List the draft's fitted hair layers, then inspect one layer or edit its controls and guides. Returns an updated recipe and the actual fitted guide lines. For layered hair only. Clear strandHair before editing the underlying guides.
    pub fn character_studio_groom(&self, settings: CharacterStudioGroomTool) -> Result<ToolReply> {
        self.0.tool("character_studio_groom", &settings)
    }

    /// Inspect fitted clothing and compare native corrections on a draft. A proposed recipe is separate. Review the measurements and preview before keeping it. Nothing in the project changes.
    pub fn character_studio_fit(&self, settings: CharacterStudioFitTool) -> Result<ToolReply> {
        self.0.tool("character_studio_fit", &settings)
    }

    /// Measure a draft and preview its standing pose or exact motion frame. Returns a square PNG and numeric controls without changing the scene.
    pub fn character_studio_preview(&self, settings: CharacterStudioPreviewTool) -> Result<ToolReply> {
        self.0.tool("character_studio_preview", &settings)
    }

    /// Build and verify a rigged GLB for exactly one draft or scene character. Review the returned report with the person before calling again with approval and a new .glb destination.
    pub fn character_studio_export(&self, settings: CharacterStudioExportTool) -> Result<ToolReply> {
        self.0.tool("character_studio_export", &settings)
    }

    /// List human characters and Head II portraits. Give a characterID for body and joint measurements in meters, rig, face, clothing and clips. Give a portraitID for shape keys and photo fit. Supported portraits and their bodies report state.relightSkin. Changes nothing.
    pub fn character_studio_inspect(&self, settings: CharacterStudioInspectTool) -> Result<ToolReply> {
        self.0.tool("character_studio_inspect", &settings)
    }

    /// Add a four-legged game animal that is ready to move: a low-poly body of about 860 triangles with bones, weights, colors and clips for standing, walking, trotting, galloping and turning, in one undo step. Dog, horse and deer are the same body with other numbers. Start from the closest one and set a few more to get a fox, a wolf, a cow, a donkey or a pig. Feet stay where they step. The reply gives the speed in meters per second at which the game has to move the animal in each clip. It faces +Z and stands on the floor.
    pub fn animal_add(&self, settings: AnimalAddTool) -> Result<ToolReply> {
        self.0.tool("animal_add", &settings)
    }

    /// Change the shape, size or colors of an animal from animal_add in one undo step. What you leave out stays as it is. Naming an animal starts again from its usual numbers. The animal keeps its place, bones, materials and clips, and its moves are made again for the new legs, so read the new speeds in the reply. Edits by hand on its mesh are lost.
    pub fn animal_shape(&self, settings: AnimalShapeTool) -> Result<ToolReply> {
        self.0.tool("animal_shape", &settings)
    }

    /// Make the moves of an animal from animal_add again, at another pace or frame rate, or add ones it does not have yet, in one undo step. Check any clip with motion_check. For people, use character_moves.
    pub fn animal_moves(&self, settings: AnimalMovesTool) -> Result<ToolReply> {
        self.0.tool("animal_moves", &settings)
    }

    /// Give a character hair that fits its head, follows it in every clip and goes out to games with it. Call it again to change that hair. One undo step.
    pub fn character_hair(&self, settings: CharacterHairTool) -> Result<ToolReply> {
        self.0.tool("character_hair", &settings)
    }

    /// Dress a character in clothes that fit its body, bend with it and go out to games with it. Call it again to change them. Replies where skin shows in its clips. One undo step.
    pub fn character_dress(&self, settings: CharacterDressTool) -> Result<ToolReply> {
        self.0.tool("character_dress", &settings)
    }

    /// Start here for a whole set of matching game assets. Give the game in one sentence and get the same five pieces drawn in three looks, to show to the person and let them choose. Changes nothing. Then build with game_set_build.
    pub fn game_set_looks(&self, settings: GameSetLooksTool) -> Result<ToolReply> {
        self.0.tool("game_set_looks", &settings)
    }

    /// Build a matching set in the chosen look: separate objects that share materials and a palette, with detail levels and collision. Replies with the game check and the rules of the look, so that you can build more pieces that fit. With only look or style, the set that is there changes. Works for any theme: give style your own colors and proportions, and add pieces of your own with the set's materials. One undo step.
    pub fn game_set_build(&self, settings: GameSetBuildTool) -> Result<ToolReply> {
        self.0.tool("game_set_build", &settings)
    }

    /// Read the look of the set as rules (materials, colors, thickness, edge widths, triangle budget) and see which pieces don't fit it and why. Call it before you build a piece of your own, and again afterwards.
    pub fn game_set_check(&self, settings: GameSetCheckTool) -> Result<ToolReply> {
        self.0.tool("game_set_check", &settings)
    }

    /// Pass only character to read its face settings, matching preset, look and amount without editing. Shape an anime face, jaw, eyes, lashes, brows, nose and mouth or give it a look. Changes made by hand stay. One undo step per edit.
    pub fn character_face(&self, settings: CharacterFaceTool) -> Result<ToolReply> {
        self.0.tool("character_face", &settings)
    }

    /// Bring a move from one armature to another, or from a motion file (BVH, FBX, GLB, USD) or a video of one person (MP4, MOV), in one call and one undo step. Works across other proportions, other bone names and another rest pose. Planted feet stay planted, hands and head keep their direction, a two-handed grip holds, and the pace suits the new legs. The reply lists which bone follows which, the speed in meters per second at which the game has to move the character, and what a motion check finds. If a bone was matched wrongly, call again with 'matches' and 'replace'. Set 'dryRun' to see the matches without changing anything.
    pub fn move_transfer(&self, settings: MoveTransferTool) -> Result<ToolReply> {
        self.0.tool("move_transfer", &settings)
    }

    /// Animate an armature with a whole list of poses in one undo step, such as an idle, a walk cycle, a run or an attack. Every key is a full pose measured from rest, so keys never add up. A key without moves stands at rest. Moves apply in order, and a turned bone takes its children along. The clip is added if the project has none by that name. In one that exists, the new keys replace those of the same bones between your first and last frame. In a walk, mark the foot flat in every key where it stands. For a cycle give loopFrame, and use mirrorOf for the opposite step. Example keys: \[{"frame":0,"moves":\[{"bone":"Thigh.L","axis":\[1,0,0\],"degrees":-25},{"bone":"Thigh.R","axis":\[1,0,0\],"degrees":25}\]},{"frame":12,"mirrorOf":0}\] with loopFrame 24.
    pub fn rig_animate(&self, settings: RigAnimateTool) -> Result<ToolReply> {
        self.0.tool("rig_animate", &settings)
    }

    /// Turn what moves objects and bones (constraints, attachments, drivers, goals, physics) into plain keys that look the same on every frame.
    pub fn motion_to_keys(&self, settings: MotionToKeysTool) -> Result<ToolReply> {
        self.0.tool("motion_to_keys", &settings)
    }

    /// List the animation curves of a clip: position, rotation, scale, bones, shape weights, light, camera, and property curves of materials, modifiers and more. Reports each curve's keys, handles, eases, modifiers and what follows the keys. Use the returned UUIDs with animation_edit.
    pub fn animation_curves(&self, settings: AnimationCurvesTool) -> Result<ToolReply> {
        self.0.tool("animation_curves", &settings)
    }

    /// Edit keys and curves as one undo step. Choose keys with keys, or with any of object, curves, fromFrame and toFrame. move shifts time and value, scaleTime stretches time about pivotFrame, handle turns one curve handle, interpolation sets step, linear or cubicHermite, ease shapes the segments that start at the keys, delete removes keys. copy places the keys at toTimeFrame, also on another object or clip. duplicate shifts copies by frames. cut is copy and removes the originals. modifiers and extrapolation set one curve as a whole. Moved and pasted keys replace other keys at the same time. insert sets the exact value at a frame, either on one curve named in curves, or on object with channel, which starts the curve when there is none. editableCopy makes and activates a copy of the whole clip, for clips that animation_curves reports as readOnly because physics made them. Their markers can be edited and are shared with sourceClip.
    pub fn animation_edit(&self, settings: AnimationEditTool) -> Result<ToolReply> {
        self.0.tool("animation_edit", &settings)
    }

    /// List, add, change or remove timeline markers. A marker may bind a camera: from its frame on, the shot uses that camera. Every answer lists all markers, and the shot camera when frame is given.
    pub fn animation_markers(&self, settings: AnimationMarkersTool) -> Result<ToolReply> {
        self.0.tool("animation_markers", &settings)
    }

    /// Edit the strips and layers of a clip, each call as one undo step. A strip plays a clip inside this one. Layers are listed from the bottom up, and higher ones cover or blend with lower ones. inspect lists everything. add plays source on a layer, or on a new top layer. set changes exact values. For a crossfade let two strips on one layer overlap with move, then give the later one a fade at its start. editKeys isolates one strip so that its source clip can be edited, and without strips ends that.
    pub fn animation_strips(&self, settings: AnimationStripsTool) -> Result<ToolReply> {
        self.0.tool("animation_strips", &settings)
    }

    /// Show, rename or retime a clip and make it the one that plays, as one undo step. Without settings it only reports. Every answer lists all clips.
    pub fn animation_clip(&self, settings: AnimationClipTool) -> Result<ToolReply> {
        self.0.tool("animation_clip", &settings)
    }

    /// Add an image to the project for use as a texture, from a PNG or JPEG file or as a color palette. To move finished objects with plain colors to one palette, use game_asset_palette. The reply gives the UV of the middle of every color. Then use build_steps: {"op":"material.texture","materialID":"Hero","channel":"baseColor","imageID":"Palette"}, and mesh.add with uvs. Example colors: \[\["#6b4a2f","#d9b38c"\],\["#2f5d3a","#e8e2d0"\]\].
    pub fn image_add(&self, settings: ImageAddTool) -> Result<ToolReply> {
        self.0.tool("image_add", &settings)
    }

    /// Make mesh objects fall and collide (rigid), stay as something to hit (obstacle), or behave as cloth or as a soft body that keeps its volume. apply starts from each object's present settings and changes only what you pass. remove takes objects out of physics. inspect reports settings, by default for every object with physics. Nothing moves until physics_simulate runs. Several objects change in one undo step.
    pub fn object_physics(&self, settings: ObjectPhysicsTool) -> Result<ToolReply> {
        self.0.tool("object_physics", &settings)
    }

    /// Join two mesh objects, or one object and the world. Kinds: fixed, hinge (turns about the axis), ball, slider (moves along the axis), spring, distance. add, update, remove or list. update changes only what you pass. Position and axis are in world space at the first physics frame, and the joint then follows the first object.
    pub fn physics_joint(&self, settings: PhysicsJointTool) -> Result<ToolReply> {
        self.0.tool("physics_joint", &settings)
    }

    /// Gravity, wind, floor, frames and quality for the physics of the whole scene. set changes only what you pass. inspect reports the settings, how many objects and joints take part, the state of the result and any problems.
    pub fn physics_scene(&self, settings: PhysicsSceneTool) -> Result<ToolReply> {
        self.0.tool("physics_scene", &settings)
    }

    /// Solve the physics set up with object_physics, physics_joint and physics_scene. run stores the motion as a clip, makes it the active clip and replaces the last result, in one undo step. remove takes the result out and brings the authored animation back. status tells whether the result is current. Problems name their object. On failure nothing changes.
    pub fn physics_simulate(&self, settings: PhysicsSimulateTool) -> Result<ToolReply> {
        self.0.tool("physics_simulate", &settings)
    }

    /// Particles that mesh objects give off, which react to forces, wind, obstacles and falling bodies. add makes a small object that already gives off the particles of a starter. apply starts from each object's present settings, or from a starter, and changes only what you pass. remove takes them out. inspect reports settings, by default for every emitter. solve works them out up to a frame and reports how many are alive, without changing the document. Several objects change in one undo step. Forces come from force_field.
    pub fn object_particles(&self, settings: ObjectParticlesTool) -> Result<ToolReply> {
        self.0.tool("object_particles", &settings)
    }

    /// Forces that move particles, falling bodies, cloth and soft bodies. wind blows one way. vortex spins the air about its axis. attraction pulls toward it, or pushes away with a negative strength. turbulence swirls. Each force is an empty object, so move or turn it with the ordinary object tools. add, update, remove or list. update changes only what you pass, and with a kind it also turns a plain empty object into a force.
    pub fn force_field(&self, settings: ForceFieldTool) -> Result<ToolReply> {
        self.0.tool("force_field", &settings)
    }

    /// Break a closed mesh object into solid pieces that are ready for physics_simulate. run adds the pieces, hides the original and selects the pieces, in one undo step. strength changes how firmly the pieces of a shattered object hold together. mass changes what all pieces weigh together. restore puts them back together: it deletes the pieces and brings the original back as it was, in one undo step. select selects the pieces. inspect lists the shattered objects. Without a strength, run picks one with which the object can stand. When a strength is too low to carry the object's own weight, the reply has a warning, and neededStrength with a strength that is enough. On failure nothing changes.
    pub fn object_shatter(&self, settings: ObjectShatterTool) -> Result<ToolReply> {
        self.0.tool("object_shatter", &settings)
    }

    /// Make it rain or snow over the whole scene, in the live view, pictures and movies. Only kind is needed. It stays outside of roofs and windows, follows the camera, and rain leaves the street wet and shiny. Call it again to change the weather, or with stop to end it. Nothing has to be simulated.
    pub fn weather(&self, settings: WeatherTool) -> Result<ToolReply> {
        self.0.tool("weather", &settings)
    }

    /// Shape one light, or inspect it: soft or hard shadows, warm or cool color, brightness, and which objects it falls on. Only what you pass changes.
    pub fn light_edit(&self, settings: LightEditTool) -> Result<ToolReply> {
        self.0.tool("light_edit", &settings)
    }

    /// Light the scene with a real sun and clear sky, set by angle or by place, date and time. Use it for sunsets, noon or a real location. The sun light and the sky move together.
    pub fn sky_edit(&self, settings: SkyEditTool) -> Result<ToolReply> {
        self.0.tool("sky_edit", &settings)
    }

    /// Change the strength and color of light groups in a finished ray traced picture without rendering it again. Use groupEach to set up individual controls. The next mix of the same picture is quick.
    pub fn light_mix(&self, settings: LightMixTool) -> Result<ToolReply> {
        self.0.tool("light_mix", &settings)
    }

    /// Render a ray traced picture and split its light into layers for compositing: matte light, reflections, light through glass, glow, fog, direct light, bounced light and shadow. The reply says how much light each one holds.
    pub fn light_layers(&self, settings: LightLayersTool) -> Result<ToolReply> {
        self.0.tool("light_layers", &settings)
    }

    /// Smoke, fire and fog in a box. add makes a new object. update changes only what you pass. remove deletes the object. inspect reports settings, bake status, size estimate and problems, by default for every volume. Fog shows at once. Smoke and fire need at least one mesh emitter and volume_bake. density, color, anisotropy, glow, temperature, flameDetail and firelight never need a new bake. A new fire lights its surroundings by itself, so it needs no lamp.
    pub fn scene_volume(&self, settings: SceneVolumeTool) -> Result<ToolReply> {
        self.0.tool("scene_volume", &settings)
    }

    /// Bake smoke or fire made with scene_volume. run solves every frame and stores the result in the project in one undo step. By default run answers when the bake is stored. With wait false it answers at once and bakes on: status then shows running with its progress, and failure if it stored nothing. cancel stops a bake that you started and changes nothing. The person sees a running bake and can cancel it too. If they pause you, a finished bake waits with waitsForPerson true and is stored when you may build again. One bake runs at a time. clear takes the baked frames out. status tells whether the bake is current and what a new one may take. One bake may take 480 MB and all bakes of a project 1 GB. estimate names the limit that applies: limitedBy is bake or project. On failure nothing changes.
    pub fn volume_bake(&self, settings: VolumeBakeTool) -> Result<ToolReply> {
        self.0.tool("volume_bake", &settings)
    }

    /// Turn baked smoke or fire at one frame into a closed mesh, or meshes into fog of the same shape. The original stays, hidden. Change the look of the fog with scene_volume.
    pub fn volume_convert(&self, settings: VolumeConvertTool) -> Result<ToolReply> {
        self.0.tool("volume_convert", &settings)
    }

    /// Change one camera's lens, sensor, focus or guides, or inspect it. Use it to frame a shot or blur a background. Only what you pass changes.
    pub fn camera_edit(&self, settings: CameraEditTool) -> Result<ToolReply> {
        self.0.tool("camera_edit", &settings)
    }

    /// Change one shape key of a mesh, such as a smile. The base shape stays as it is, except when you blend into it. Make keys with shape_key_add.
    pub fn shape_key_edit(&self, settings: ShapeKeyEditTool) -> Result<ToolReply> {
        self.0.tool("shape_key_edit", &settings)
    }

    /// Add, move, keyframe or remove the sliders beside a face, or let it blink by itself. One slider moves several shape keys. Use it to animate expressions.
    pub fn face_slider_edit(&self, settings: FaceSliderEditTool) -> Result<ToolReply> {
        self.0.tool("face_slider_edit", &settings)
    }

    /// Color meshes on their points or faces, without images or UV maps. Use it for low-poly game models. The first paint moves the plain color of the material into the mesh and turns the material white, so the shape looks the same and new paint has exactly the given color. Shapes that share the material keep theirs. A picture or pattern on the material goes on tinting the paint, and the answer says so. Colors export to GLB and FBX. For detail finer than the faces, paint images with the paint tools.
    pub fn mesh_paint_colors(&self, settings: MeshPaintColorsTool) -> Result<ToolReply> {
        self.0.tool("mesh_paint_colors", &settings)
    }

    /// Inspect a local Blender project. Returns its sourceSHA256, resources, editable controls and conversionLosses. Leaves the open scene unchanged. Embedded code stays inert and linked libraries stay closed.
    pub fn inspect_blend(&self, settings: InspectBlendTool) -> Result<ToolReply> {
        self.0.tool("inspect_blend", &settings)
    }

    /// Convert a local Blender project to a new .macpoly copy. Review conversionLosses with inspect_blend first. Returns the source inventory and leaves the open scene unchanged. Embedded code stays inert.
    pub fn convert_blend(&self, settings: ConvertBlendTool) -> Result<ToolReply> {
        self.0.tool("convert_blend", &settings)
    }

    /// Import one or more scene files of any supported kind (.fbx, .usdz, .usd, .usda, .usdc, .glb, .gltf, .abc, .obj, .stl, .ply) the way the app's import window does: characters, animation, moving points, cameras, lights and materials. All files join the scene in one undo step. An animated file sets the timeline when the scene had no animation. Use action inspect first to see in plain words what comes in, what changes or stays behind, and which versions (USD variants) a file offers. inspect also says when the scene has an earlier import of the file. With earlier set to replace, the changed file takes its place: shapes come from the file, while names, places, materials, modifiers, collision and motion stay as they are in the scene.
    pub fn import_scene(&self, settings: ImportSceneTool) -> Result<ToolReply> {
        self.0.tool("import_scene", &settings)
    }

    /// Motion stored point by point on a mesh object. record stores how bones, shape keys and physics move it. open plays a PC2 or MDD file made from the same mesh. save writes its motion to a PC2 or MDD file. set changes speed, start, repeating or whether it plays. remove takes it off. inspect reports it. While it plays, it takes the place of bones and shape keys.
    pub fn motion_cache(&self, settings: MotionCacheTool) -> Result<ToolReply> {
        self.0.tool("motion_cache", &settings)
    }

    /// Find and place assets. Search SimReady, Poly Haven and more with discover. Preview with planScene and apply a reviewed layout with buildScene in one edit.
    pub fn asset_library(&self, settings: AssetLibraryTool) -> Result<ToolReply> {
        self.0.tool("asset_library", &settings)
    }

    /// Attach an object to a character's bone (sword, hat), detach it, or pick it up and let it go at a frame. Its parent rests while a bone holds it. list shows bones and what they hold.
    pub fn object_attach_to_bone(&self, settings: ObjectAttachToBoneTool) -> Result<ToolReply> {
        self.0.tool("object_attach_to_bone", &settings)
    }

    /// Add or edit a rule that moves an object without keys: keep a distance (rod, rope, piston), stay on a surface (as the goal of a leg, it makes the foot follow the height of the ground and its slope), match another object, limit size, follow a mix, or move along with another movement (a lid opens a latch).
    pub fn object_rule_set(&self, settings: ObjectRuleSetTool) -> Result<ToolReply> {
        self.0.tool("object_rule_set", &settings)
    }

    /// Set up detail levels (LODs) and collision shapes (colliders) of mesh objects for a game engine such as Unreal, Unity or Godot. Changes only what you pass, for all named objects in one undo step. The scene looks the same. Replies with the triangles of every level.
    pub fn game_asset_set(&self, settings: GameAssetSetTool) -> Result<ToolReply> {
        self.0.tool("game_asset_set", &settings)
    }

    /// Bring down images (textures) that are too big for the size of a game asset on screen. Halves them until they have just enough points for screenPixels of game_asset_set, so the asset looks the same at its closest and takes less graphics memory. Looks at every object that shows an image and keeps it as large as the one that needs most. Leaves painted layers, shader nodes, baked light, linked libraries and images in several tiles alone. game_asset_check lists what is too big first. One undo step.
    pub fn game_asset_textures(&self, settings: GameAssetTexturesTool) -> Result<ToolReply> {
        self.0.tool("game_asset_textures", &settings)
    }

    /// Check game assets before export: triangles of every detail level (LOD), collision shapes, what the chosen engine will not read, what the file format would lose, whether collision, baked textures or baked light are older than the mesh (outOfDate, with the call that renews them in warnings), how much graphics memory the images take and which are too big for the size on screen (tooBig), and with an engine or format how many materials joinColors would save. Changes and writes nothing.
    pub fn game_asset_check(&self, settings: GameAssetCheckTool) -> Result<ToolReply> {
        self.0.tool("game_asset_check", &settings)
    }

    /// Export props and characters for a game engine such as Unreal, Unity or Godot, with materials, detail levels (LODs), collision, bones and clips, as FBX, GLB or glTF. Give outputDirectory for one file per object, named after it, which engines like best, or outputPath for everything in one file. An object that cannot be exported is listed in 'refused' with its reason, and the others are still written. Lights and cameras stay out unless they are below a named object.
    pub fn game_asset_export(&self, settings: GameAssetExportTool) -> Result<ToolReply> {
        self.0.tool("game_asset_export", &settings)
    }

    /// Draw props from several sides onto a few flat cards that replace them far away (impostors, billboards). Suits trees, rocks, houses and other props that stay still. The cards become the last detail level and go into every game engine export that has detail levels. Their images hold color, outline, roughness, metal, bumps and glow but no light, so the game lights them. Run it again after the prop changes, and the same cards are drawn anew with the settings they had. Parts that are separate objects are not drawn, so join them first. Replies with triangles and image sizes. One undo step.
    pub fn game_asset_far_picture(&self, settings: GameAssetFarPictureTool) -> Result<ToolReply> {
        self.0.tool("game_asset_far_picture", &settings)
    }

    /// Give hollow props collision that keeps their openings free, so that a character can walk through an arch, into a hut, or sit on a chair. Splits each mesh into a few convex hulls by itself. They go into every game engine export and into physics that uses Game Asset shapes. The hulls keep their form when the mesh changes. game_asset_check then says so, and running this again fits them anew. Replies with the number of hulls and how much of the free space they still block. One undo step.
    pub fn game_asset_hollow(&self, settings: GameAssetHollowTool) -> Result<ToolReply> {
        self.0.tool("game_asset_hollow", &settings)
    }

    /// Give a set of objects one shared material with a color palette, which game engines draw fastest. Changing a swatch then recolors every asset that uses it. Each plain material becomes a swatch with its color, roughness and metal. Run it again with new objects to add swatches: old ones never move. Replaces the UVs of those faces. Swatches made from materials that follow a color of project_palette keep following it. Materials with textures, patterns, glow or transparency stay as they are, and the reply names them. The original materials stay in the project. One undo step.
    pub fn game_asset_palette(&self, settings: GameAssetPaletteTool) -> Result<ToolReply> {
        self.0.tool("game_asset_palette", &settings)
    }

    /// Named colors that a whole project shares, with looks such as Summer, Winter and Night. Choosing a look changes every material and painted point that follows the palette, in one undo step, and going back is exact. Call it without settings to read the palette. One call can make the palette, add looks and colors, link materials, paint objects and choose the look. collect makes a palette from what the project shows now. New figures from character_add take the colors named Skin, Hair, Top, Bottom, Shoes and Eyes. mesh_paint_colors can paint with a color by name.
    pub fn project_palette(&self, settings: ProjectPaletteTool) -> Result<ToolReply> {
        self.0.tool("project_palette", &settings)
    }

    /// Bevel mesh edges (by part, edgeIDs, faceDirection, 'all' or the current edge selection).
    pub fn mesh_bevel(&self, settings: MeshBevelTool) -> Result<ToolReply> {
        self.0.tool("mesh_bevel", &settings)
    }

    /// Move, slant, thicken or round selected parts of a mesh, or turn faces into bars. Use it to change form without redrawing faces.
    pub fn mesh_reshape(&self, settings: MeshReshapeTool) -> Result<ToolReply> {
        self.0.tool("mesh_reshape", &settings)
    }

    /// Tear a mesh open, cut or join it where its own parts cross, or add edge loops beside selected edges.
    pub fn mesh_open(&self, settings: MeshOpenTool) -> Result<ToolReply> {
        self.0.tool("mesh_open", &settings)
    }

    /// Remove detail from a mesh: collapse parts, delete loops, clear flat areas, join triangles into quads or undo subdivision.
    pub fn mesh_simplify(&self, settings: MeshSimplifyTool) -> Result<ToolReply> {
        self.0.tool("mesh_simplify", &settings)
    }

    /// Set the exact length, crease or bevel weight of several mesh edges at once. Use it for precise sizes and for edges that stay sharp or round.
    pub fn edge_set_values(&self, settings: EdgeSetValuesTool) -> Result<ToolReply> {
        self.0.tool("edge_set_values", &settings)
    }

    /// Change the size, segments or kind of a basic shape after it was added. Use it until the surface itself is edited. Settings you leave out stay.
    pub fn object_set_shape(&self, settings: ObjectSetShapeTool) -> Result<ToolReply> {
        self.0.tool("object_set_shape", &settings)
    }

    /// Add or change a smooth surface shaped by a grid of control points (NURBS). Use it for car bodies, shells and other flowing forms.
    pub fn surface_edit(&self, settings: SurfaceEditTool) -> Result<ToolReply> {
        self.0.tool("surface_edit", &settings)
    }

    /// Add picture relief, waves, a bend between two objects, build up, follow, body from edges, a projected picture, hide part or triangulate, or change one that is there.
    pub fn modifier_shape(&self, settings: ModifierShapeTool) -> Result<ToolReply> {
        self.0.tool("modifier_shape", &settings)
    }

    /// Limit a modifier to part of the mesh by a vertex group, bone, sculpt mask, height, distance or picture, and choose where it is shown.
    pub fn modifier_limit(&self, settings: ModifierLimitTool) -> Result<ToolReply> {
        self.0.tool("modifier_limit", &settings)
    }

    /// Copy modifiers from one mesh object to others in one undo step. Reports what could not come along.
    pub fn modifier_copy(&self, settings: ModifierCopyTool) -> Result<ToolReply> {
        self.0.tool("modifier_copy", &settings)
    }

    /// List, make, fill, soften, rename or remove the vertex groups of a mesh. A group is a named area with a weight for each vertex.
    pub fn group_edit(&self, settings: GroupEditTool) -> Result<ToolReply> {
        self.0.tool("group_edit", &settings)
    }

    /// Edit the project's compositing graph, which finishes renders after the image is made: color, glow, blur by distance, masks, blending and more. operations lists every operation with inputs and settings. look finishes the shot in a ready look, such as cinema, noir or dreamy, uses it in renders and returns a quick picture; light and objects stay as they are. It replaces the graph. build replaces it with your own nodes. add, set, connect, disconnect, remove, duplicate, mute, output, source and tidy change it. activate uses it in renders or not. render returns the picture of any node, or writes it to a PNG file. clear removes the graph. Every change is one undo step. insert puts an operation into the chain after a node and wires what it needs. pick adds the object or material at a place in the picture to a mask, or takes it out.
    pub fn composite_graph(&self, settings: CompositeGraphTool) -> Result<ToolReply> {
        self.0.tool("composite_graph", &settings)
    }

    /// Collect shots in a list and render them all. create saves the list with a copy of the project in a new folder and returns its job file. run renders a job file; resume continues an interrupted one. Pictures and movies go through the project's compositing graph when it is used in renders.
    pub fn deliver_shots(&self, settings: DeliverShotsTool) -> Result<ToolReply> {
        self.0.tool("deliver_shots", &settings)
    }

    /// List paired render workers available to this client. Pairing and trust changes require MacPoly.
    pub fn render_workers(&self, settings: RenderWorkersTool) -> Result<ToolReply> {
        self.0.tool("render_workers", &settings)
    }

    /// Check an authorized shot list for distributed rendering. Review the result before submitting with the same job and workers. Use a clean script session with folder access.
    pub fn render_dispatch(&self, settings: RenderDispatchTool) -> Result<ToolReply> {
        self.0.tool("render_dispatch", &settings)
    }

    /// List authorized distributed render jobs or inspect, pause, resume or cancel one. Scripts require a clean session and folder access for individual jobs.
    pub fn render_jobs(&self, settings: RenderJobsTool) -> Result<ToolReply> {
        self.0.tool("render_jobs", &settings)
    }

    /// Bring a mesh down to a number of triangles, such as 800 for a game. Keeps outline, UV maps, materials, bone weights and shape keys. Says the smallest count when it cannot.
    pub fn mesh_budget(&self, settings: MeshBudgetTool) -> Result<ToolReply> {
        self.0.tool("mesh_budget", &settings)
    }

    /// Pose the fingers of a character, or close its hands around an object until every finger touches it. Needs a bone for every finger joint: characters from character_add with detail medium or more, and most imported ones. With grip the palm goes to the object first, so attaching the object to one hand and gripping it with side both is enough for a hold with two hands. One undo step.
    pub fn character_hands(&self, settings: CharacterHandsTool) -> Result<ToolReply> {
        self.0.tool("character_hands", &settings)
    }

    /// Gather cloth into folds on a character: layered skirts, overskirts, collars, puffed sleeves and cuffs, with lace. It fits the body and its clothes and bends with it. Put clothes on first. One undo step.
    pub fn character_ruffle(&self, settings: CharacterRuffleTool) -> Result<ToolReply> {
        self.0.tool("character_ruffle", &settings)
    }

    /// Put belts, straps, cuffs, boot lacing, buckles and hanging pouches on a character, or change them. They lie on its clothes and move with it. One undo step.
    pub fn character_strap(&self, settings: CharacterStrapTool) -> Result<ToolReply> {
        self.0.tool("character_strap", &settings)
    }

    /// Read where the points of one mesh object are, such as one part of a character. Changes nothing. Vertex IDs are the ones other mesh tools use.
    pub fn mesh_points(&self, settings: MeshPointsTool) -> Result<ToolReply> {
        self.0.tool("mesh_points", &settings)
    }

    /// Preflight a version 1 collection batch or publish all jobs to one fresh directory. Omit outputDirectory to review without writing.
    pub fn collection_export_all(&self, settings: CollectionExportAllTool) -> Result<ToolReply> {
        self.0.tool("collection_export_all", &settings)
    }

    /// Browse installed gallery projects. Open a title with scene_open.
    pub fn scene_examples(&self, settings: SceneExamplesTool) -> Result<ToolReply> {
        self.0.tool("scene_examples", &settings)
    }

    /// See what is in the scene: counts, bounds, objects, materials, cameras, lights, clips, environment and selection. Large scenes come as an overview. Use match to see chosen objects in full.
    pub fn scene_inspect(&self, settings: SceneInspectTool) -> Result<ToolReply> {
        self.0.tool("scene_inspect", &settings)
    }

    /// Run full topology, modifier stack, material/image resource, and animation validation on the scene.
    pub fn scene_validate(&self) -> Result<ToolReply> {
        self.0.tool("scene_validate", &NoFields)
    }

    /// Compare the current scene's semanticHash and object summary against an optional baselineHash or baselineObjects list.
    pub fn scene_diff(&self, settings: SceneDiffTool) -> Result<ToolReply> {
        self.0.tool("scene_diff", &settings)
    }

    /// Add a simple shape: cube, plane, uvSphere, geoSphere, circle, cylinder, cone or torus.
    pub fn object_add_primitive(&self, settings: ObjectAddPrimitiveTool) -> Result<ToolReply> {
        self.0.tool("object_add_primitive", &settings)
    }

    /// Add a camera at `position` that looks at `target`.
    pub fn object_add_camera(&self, settings: ObjectAddCameraTool) -> Result<ToolReply> {
        self.0.tool("object_add_camera", &settings)
    }

    /// Add a directional, point, spot or area light aimed at `target`.
    pub fn object_add_light(&self, settings: ObjectAddLightTool) -> Result<ToolReply> {
        self.0.tool("object_add_light", &settings)
    }

    /// Add an empty, a null object as pivot or parent.
    pub fn object_add_empty(&self, settings: ObjectAddEmptyTool) -> Result<ToolReply> {
        self.0.tool("object_add_empty", &settings)
    }

    /// Set or offset an object's translation, rotationDegrees or scale.
    pub fn object_transform(&self, settings: ObjectTransformTool) -> Result<ToolReply> {
        self.0.tool("object_transform", &settings)
    }

    /// Duplicate an object. Without offset the copy stands on the original. A character gets bones and moves of its own and brings hair, clothes and what is attached, such as a sword.
    pub fn object_duplicate(&self, settings: ObjectDuplicateTool) -> Result<ToolReply> {
        self.0.tool("object_duplicate", &settings)
    }

    /// Put an object under a new parent, or at the root of the scene.
    pub fn object_reparent(&self, settings: ObjectReparentTool) -> Result<ToolReply> {
        self.0.tool("object_reparent", &settings)
    }

    /// Delete an object, with its children or without.
    pub fn object_delete(&self, settings: ObjectDeleteTool) -> Result<ToolReply> {
        self.0.tool("object_delete", &settings)
    }

    /// Rename an object.
    pub fn object_rename(&self, settings: ObjectRenameTool) -> Result<ToolReply> {
        self.0.tool("object_rename", &settings)
    }

    /// Clone a shared mesh into an independent unique mesh owned by this object.
    pub fn object_make_unique(&self, settings: ObjectMakeUniqueTool) -> Result<ToolReply> {
        self.0.tool("object_make_unique", &settings)
    }

    /// Bake object rotation and/or scale directly into the base mesh geometry.
    pub fn object_apply_transform(&self, settings: ObjectApplyTransformTool) -> Result<ToolReply> {
        self.0.tool("object_apply_transform", &settings)
    }

    /// Find a part of a mesh by what it is, tell its IDs and light it up for the person. The other mesh tools and build_steps take the same words in 'part'. Which part, in words: top, bottom, left, right, front, back or sides, also with rim, as in "top rim". "vertical edges", "sharp edges", "open edges", "edges between top and sides", "faces facing up", "upper half", "above 80%", "material Oak", "group Lip", "bone Head", "near Handle within 0.02". Join with and, narrow with on, leave out with except. Front is +Z in the object's own axes.
    pub fn mesh_select_faces(&self, settings: MeshSelectFacesTool) -> Result<ToolReply> {
        self.0.tool("mesh_select_faces", &settings)
    }

    /// Extrude faces (by part, faceIDs, faceDirection or the current selection) by `distance`.
    pub fn mesh_extrude(&self, settings: MeshExtrudeTool) -> Result<ToolReply> {
        self.0.tool("mesh_extrude", &settings)
    }

    /// Inset faces (by part, faceIDs, faceDirection or the current selection) by `thickness` and optional `depth`.
    pub fn mesh_inset(&self, settings: MeshInsetTool) -> Result<ToolReply> {
        self.0.tool("mesh_inset", &settings)
    }

    /// Insert one or more edge loop cuts across a quad ring starting at `edgeID`.
    pub fn mesh_loop_cut(&self, settings: MeshLoopCutTool) -> Result<ToolReply> {
        self.0.tool("mesh_loop_cut", &settings)
    }

    /// Apply a sculpt brush stroke across 3D points on a mesh (auto-triangulates if needed). Brushes can use a stamp and can protect face sets, connected parts, open borders, cavities or edges.
    pub fn mesh_sculpt_stroke(&self, settings: MeshSculptStrokeTool) -> Result<ToolReply> {
        self.0.tool("mesh_sculpt_stroke", &settings)
    }

    /// Inspect detailed mesh topology and metrics: vertex/edge/face/triangle counts, bounds, signed volume, surface area, watertightness, and issues.
    pub fn mesh_inspect(&self, settings: MeshInspectTool) -> Result<ToolReply> {
        self.0.tool("mesh_inspect", &settings)
    }

    /// Add a non-destructive modifier to a mesh object. See kind.
    pub fn modifier_add(&self, settings: ModifierAddTool) -> Result<ToolReply> {
        self.0.tool("modifier_add", &settings)
    }

    /// Remove a modifier from a mesh object by modifierID or modifierName.
    pub fn modifier_remove(&self, settings: ModifierRemoveTool) -> Result<ToolReply> {
        self.0.tool("modifier_remove", &settings)
    }

    /// Bake the modifier stack up to and including the specified modifier into a unique base mesh.
    pub fn modifier_apply_through(&self, settings: ModifierApplyThroughTool) -> Result<ToolReply> {
        self.0.tool("modifier_apply_through", &settings)
    }

    /// Project UV coordinates onto a mesh using planar, box, or cylindrical projection.
    pub fn uv_project(&self, settings: UVProjectTool) -> Result<ToolReply> {
        self.0.tool("uv_project", &settings)
    }

    /// Unwrap mesh UVs via LSCM (with optional automatic seam marking) and pack UV islands cleanly. With automatic seams, no face ends up on top of another: whatever would fold gets further cuts.
    pub fn uv_unwrap_and_pack(&self, settings: UVUnwrapAndPackTool) -> Result<ToolReply> {
        self.0.tool("uv_unwrap_and_pack", &settings)
    }

    /// Create a material, from a preset or your own values.
    pub fn material_create(&self, settings: MaterialCreateTool) -> Result<ToolReply> {
        self.0.tool("material_create", &settings)
    }

    /// Give a slot of an object a material.
    pub fn material_assign(&self, settings: MaterialAssignTool) -> Result<ToolReply> {
        self.0.tool("material_assign", &settings)
    }

    /// Set the sky and its light: preset, exposure, ambient light and HDRI. A preset with a sky shows it, and a new project's untouched key light becomes its sun.
    pub fn environment_set(&self, settings: EnvironmentSetTool) -> Result<ToolReply> {
        self.0.tool("environment_set", &settings)
    }

    /// Inspect, layer, edit or sample an action. Migrate builds an equivalent strip. Bake creates a separate motion clip and preserves the editable source. For keys, curve modifiers and camera markers use animation_edit and animation_markers.
    pub fn clip_action(&self, settings: ClipActionTool) -> Result<ToolReply> {
        self.0.tool("clip_action", &settings)
    }

    /// Create a new rational-tick animation clip.
    pub fn clip_create(&self, settings: ClipCreateTool) -> Result<ToolReply> {
        self.0.tool("clip_create", &settings)
    }

    /// Insert or replace an animation keyframe on an object's translation, rotation, scale, lightIntensity, or cameraFocalLength track.
    pub fn keyframe_insert(&self, settings: KeyframeInsertTool) -> Result<ToolReply> {
        self.0.tool("keyframe_insert", &settings)
    }

    /// Return evaluated world position, matrix and bounds at a clip frame. rawWorldPosition is the pre-constraint origin.
    pub fn pose_evaluate(&self, settings: PoseEvaluateTool) -> Result<ToolReply> {
        self.0.tool("pose_evaluate", &settings)
    }

    /// Render locally. Use render_dispatch for remote shots.
    pub fn render_frame(&self, settings: RenderFrameTool) -> Result<ToolReply> {
        self.0.tool("render_frame", &settings)
    }

    /// Render labeled front (+Z), right (+X), top (+Y) and perspective views.
    pub fn render_multiview_contact_sheet(&self, settings: RenderMultiviewContactSheetTool) -> Result<ToolReply> {
        self.0.tool("render_multiview_contact_sheet", &settings)
    }

    /// Render an animated frame range and encode it natively into MP4 (H.264/HEVC) or QuickTime ProRes (.mov).
    pub fn render_movie(&self, settings: RenderMovieTool) -> Result<ToolReply> {
        self.0.tool("render_movie", &settings)
    }

    /// Review or save a Blender scene copy. Omit outputPath to inspect errors, losses and notes. Only accept reviewed losses. Never overwrites a file.
    pub fn export_blend(&self, settings: ExportBlendTool) -> Result<ToolReply> {
        self.0.tool("export_blend", &settings)
    }

    /// Export the scene as binary glTF 2.0 (.glb). For a game engine, with detail levels, collision or FBX, use game_asset_export.
    pub fn export_glb(&self, settings: ExportGlbTool) -> Result<ToolReply> {
        self.0.tool("export_glb", &settings)
    }

    /// Export the scene (or a specific object) to Wavefront .obj with explicit loss approval.
    pub fn export_obj(&self, settings: ExportObjTool) -> Result<ToolReply> {
        self.0.tool("export_obj", &settings)
    }

    /// Export the scene with PBR materials, textures, cameras, lights, characters with skeletons and animation to a .usdz package for Apple Quick Look and RealityKit.
    pub fn export_usdz(&self, settings: ExportUsdzTool) -> Result<ToolReply> {
        self.0.tool("export_usdz", &settings)
    }

    /// Join two meshes, cut one out of the other, or keep what they share (union, difference, intersection). objectA becomes the result.
    pub fn mesh_boolean(&self, settings: MeshBooleanTool) -> Result<ToolReply> {
        self.0.tool("mesh_boolean", &settings)
    }

    /// Slice a mesh along a 3D plane (dot(p - planeOrigin, planeNormal) == 0), optionally clearing inner/outer half-space and capping the cut.
    pub fn mesh_bisect(&self, settings: MeshBisectTool) -> Result<ToolReply> {
        self.0.tool("mesh_bisect", &settings)
    }

    /// Rebuild a mesh into a clean watertight manifold using SDF Surface Nets voxel remeshing.
    pub fn mesh_voxel_remesh(&self, settings: MeshVoxelRemeshTool) -> Result<ToolReply> {
        self.0.tool("mesh_voxel_remesh", &settings)
    }

    /// Retopologize a dense mesh into quads that follow curvature, sharp edges and open borders. Creates a new object and hides the source unless replace is true. Works in local space, so apply non-uniform scale first. Skinned meshes keep their rig by default. UV maps come out unmapped unless transferUVs is true.
    pub fn mesh_quad_remesh(&self, settings: MeshQuadRemeshTool) -> Result<ToolReply> {
        self.0.tool("mesh_quad_remesh", &settings)
    }

    /// Reduce triangle/face count using topology-preserving Garland-Heckbert Quadric Error Metrics (QEM) decimation.
    pub fn mesh_decimate(&self, settings: MeshDecimateTool) -> Result<ToolReply> {
        self.0.tool("mesh_decimate", &settings)
    }

    /// Create a 3D mesh by sweeping a circular profile along a 3D polyline/curve path (pipes, handles, moldings).
    pub fn object_add_curve_sweep(&self, settings: ObjectAddCurveSweepTool) -> Result<ToolReply> {
        self.0.tool("object_add_curve_sweep", &settings)
    }

    /// Create a rotationally symmetric 3D mesh by revolving a 2D \[radius, heightY\] profile around the +Y axis (vases, cups, spindles).
    pub fn object_add_lathe(&self, settings: ObjectAddLatheTool) -> Result<ToolReply> {
        self.0.tool("object_add_lathe", &settings)
    }

    /// Generate an extruded, optionally beveled 3D typography mesh from text using CoreText glyph outlines.
    pub fn object_add_3d_text(&self, settings: ObjectAdd3dTextTool) -> Result<ToolReply> {
        self.0.tool("object_add_3d_text", &settings)
    }

    /// Bake high-poly surface detail onto a low-poly mesh's UV layout (tangentNormal, ambientOcclusion, curvature, or height), optionally assigning the PNG to the low-poly material and/or saving to disk. For color, roughness, metal and glow, or for several objects at once, use detail_bake.
    pub fn bake_maps(&self, settings: BakeMapsTool) -> Result<ToolReply> {
        self.0.tool("bake_maps", &settings)
    }

    /// Set one bounded path-tracing Ray Portal material. Exit = hit × scale + offset in world space. Set all controls together. Omitted inputs reset to defaults.
    pub fn material_ray_portal(&self, settings: MaterialRayPortalTool) -> Result<ToolReply> {
        self.0.tool("material_ray_portal", &settings)
    }

    /// List shader passes or atomically replace them for tiled EXR rendering. Use an empty array to clear. Omit outputs to inspect.
    pub fn scene_shader_aovs(&self, settings: SceneShaderAovsTool) -> Result<ToolReply> {
        self.0.tool("scene_shader_aovs", &settings)
    }

    /// Create a skeletal armature with either a 2-bone arm/leg preset ('twoBone') or an explicit parent-before-child joint chain, returning the skeleton UUID and joint UUIDs.
    pub fn rig_create_skeleton(&self, settings: RigCreateSkeletonTool) -> Result<ToolReply> {
        self.0.tool("rig_create_skeleton", &settings)
    }

    /// Extrude a bone from a selected rest endpoint, preserving existing skin indices. A tail creates a connected child. A head creates a sibling or a root.
    pub fn rig_extrude_bone(&self, settings: RigExtrudeBoneTool) -> Result<ToolReply> {
        self.0.tool("rig_extrude_bone", &settings)
    }

    /// Bind a mesh object to a skeleton with automatic smooth distance-envelope skin weights (Linear Blend Skinning or Dual-Quaternion Skinning).
    pub fn rig_bind_automatic_weights(&self, settings: RigBindAutomaticWeightsTool) -> Result<ToolReply> {
        self.0.tool("rig_bind_automatic_weights", &settings)
    }

    /// Set local pose translation, Euler XYZ rotationDegrees, and/or scale on a named joint in a skeleton.
    pub fn rig_pose_joint(&self, settings: RigPoseJointTool) -> Result<ToolReply> {
        self.0.tool("rig_pose_joint", &settings)
    }

    /// Add or update an Inverse Kinematics (IK) constraint (2-bone analytic or multi-bone FABRIK) targeting a world position or scene object.
    pub fn rig_add_ik(&self, settings: RigAddIkTool) -> Result<ToolReply> {
        self.0.tool("rig_add_ik", &settings)
    }

    /// Add a morph target / shape key to a mesh object using explicit vertexDeltas and/or ergonomic procedural morphs (inflateAmount, taperAmount, scaleDelta, offsetDelta).
    pub fn shape_key_add(&self, settings: ShapeKeyAddTool) -> Result<ToolReply> {
        self.0.tool("shape_key_add", &settings)
    }

    /// Set the weight of a shape key of a mesh object. Use the range from scene_inspect. On fitted Head II portraits, available Brow finesse, Eye • rest, Surface • volume, Surface • contour and Scan relief keys take 0 to 1. For custom unbound Scene portrait sculpts include the full Portrait • prefix, for example Portrait • Jaw width.
    pub fn shape_key_set_weight(&self, settings: ShapeKeySetWeightTool) -> Result<ToolReply> {
        self.0.tool("shape_key_set_weight", &settings)
    }

    /// Attach a deterministic procedural scatter GeometryNodeGraph preset to a mesh object, evaluating it to verify and return placementHashHex, instanceCount, and evaluatedTriangleCount.
    pub fn geo_nodes_create_scatter(&self, settings: GeoNodesCreateScatterTool) -> Result<ToolReply> {
        self.0.tool("geo_nodes_create_scatter", &settings)
    }

    /// Attach a deterministic 3D procedural noise displacement GeometryNodeGraph preset to a mesh object.
    pub fn geo_nodes_create_noise_displace(&self, settings: GeoNodesCreateNoiseDisplaceTool) -> Result<ToolReply> {
        self.0.tool("geo_nodes_create_noise_displace", &settings)
    }

    /// Remove any attached GeometryNodeGraph from a mesh object.
    pub fn geo_nodes_clear(&self, settings: GeoNodesClearTool) -> Result<ToolReply> {
        self.0.tool("geo_nodes_clear", &settings)
    }

    /// Create or update a material with a procedural ShaderNodeGraph preset (marble, voronoi, wood, brushedMetal, checker), compile it to Metal Shading Language (MSL), bake baseColor + metallicRoughness PNG textures, embed them in the material, and optionally assign the material to an object.
    pub fn shader_nodes_create_preset(&self, settings: ShaderNodesCreatePresetTool) -> Result<ToolReply> {
        self.0.tool("shader_nodes_create_preset", &settings)
    }

    /// Validate either an object's geometryGraph, a material's shaderGraph, or a custom JSON node graph ({nodes, links}) for cycles, returning isValid, topologicalOrder, or exact cyclePorts.
    pub fn node_graph_validate(&self, settings: NodeGraphValidateTool) -> Result<ToolReply> {
        self.0.tool("node_graph_validate", &settings)
    }

    /// Inspect the compiled Metal Shading Language (MSL) source generated for a material's ShaderNodeGraph.
    pub fn shader_nodes_inspect_msl(&self, settings: ShaderNodesInspectMslTool) -> Result<ToolReply> {
        self.0.tool("shader_nodes_inspect_msl", &settings)
    }

    /// Add a physical rectangular softbox area light aimed at a target point, casting soft penumbra shadows in Hardware Path Tracing and smooth softbox highlights in Real-Time Metal.
    pub fn add_area_light(&self, settings: AddAreaLightTool) -> Result<ToolReply> {
        self.0.tool("add_area_light", &settings)
    }

    /// Configure MacPoly's real-time Metal post-processing stack (SSAO, HDR Bloom, FXAA 3.11, Vignette) and scene exposure EV.
    pub fn configure_post_process(&self, settings: ConfigurePostProcessTool) -> Result<ToolReply> {
        self.0.tool("configure_post_process", &settings)
    }

    /// One-click deterministic C++20 mesh auto-repair: welds coincident vertices, removes degenerate/duplicate faces, caps open boundary holes, and orients consistent outward normals.
    pub fn mesh_auto_repair(&self, settings: MeshAutoRepairTool) -> Result<ToolReply> {
        self.0.tool("mesh_auto_repair", &settings)
    }

    /// Paint normalized 3D vertex bone weights onto a skinned mesh with spherical cubic falloff (add, subtract, smooth, or set), preserving normalized top-4 influences.
    pub fn rig_paint_weights(&self, settings: RigPaintWeightsTool) -> Result<ToolReply> {
        self.0.tool("rig_paint_weights", &settings)
    }

    /// Run deterministic fixed-step rigid-body dynamics (gravity, ground plane bounce/friction, pairwise collisions) on selected or all mesh objects and bake the resulting motion into an undoable AnimationClip.
    pub fn physics_simulate_rigid_bodies(&self, settings: PhysicsSimulateRigidBodiesTool) -> Result<ToolReply> {
        self.0.tool("physics_simulate_rigid_bodies", &settings)
    }

    /// Run deterministic XPBD cloth/soft-body draping (gravity, wind, pinned top edge, ground & scene obstacle collisions) on a mesh object.
    pub fn physics_simulate_cloth(&self, settings: PhysicsSimulateClothTool) -> Result<ToolReply> {
        self.0.tool("physics_simulate_cloth", &settings)
    }

    /// Import a USD scene (.usdz, .usda, .usdc or .usd, text or binary): hierarchy, meshes, normals, texture maps, preview materials with textures, cameras, lights, skeletons, blend shapes and animation. Warnings name everything left out.
    pub fn import_usdz(&self, settings: ImportUsdzTool) -> Result<ToolReply> {
        self.0.tool("import_usdz", &settings)
    }

    /// Import a binary FBX file, versions 7.3 to 7.7: hierarchy, meshes, materials, textures, skeletons, skin weights, shape keys and clips. Adds to the scene in one undo step unless replaceScene is true. Warnings name everything left out.
    pub fn import_fbx(&self, settings: ImportFbxTool) -> Result<ToolReply> {
        self.0.tool("import_fbx", &settings)
    }

    /// One-click multi-platform Asset Delivery Pipeline: validates the scene and atomically produces validated .glb, 64-byte-aligned .usdz, meter-scale .obj, a 2x2 multiview contact sheet PNG preview, and a SHA-256 checksummed delivery-manifest.json.
    pub fn deliver_asset_package(&self, settings: DeliverAssetPackageTool) -> Result<ToolReply> {
        self.0.tool("deliver_asset_package", &settings)
    }

    /// Add a closed box with rounded edges and a UV map.
    pub fn object_add_rounded_box(&self, settings: ObjectAddRoundedBoxTool) -> Result<ToolReply> {
        self.0.tool("object_add_rounded_box", &settings)
    }

    /// Add a watertight, manifold parametric mechanical spur gear (with optional center shaft bore) oriented around the +Y axis.
    pub fn object_add_gear(&self, settings: ObjectAddGearTool) -> Result<ToolReply> {
        self.0.tool("object_add_gear", &settings)
    }

    /// Add a parametric 3D helical spring/coil mesh swept with parallel-transport framing and capped ends.
    pub fn object_add_helix(&self, settings: ObjectAddHelixTool) -> Result<ToolReply> {
        self.0.tool("object_add_helix", &settings)
    }

    /// Set up a photo studio in one undo step. Product styles frame the visible scene. Portrait styles require a head mesh and two eye targets, frame its hair and focus an 85 mm f/5.6 camera on the nearer eye at 1600 by 2000.
    pub fn studio_stage_scene(&self, settings: StudioStageSceneTool) -> Result<ToolReply> {
        self.0.tool("studio_stage_scene", &settings)
    }

    /// One-click 360° seamless looping turntable animation generator: creates an auto-framed orbital 50mm camera clip or object spin clip ready for MP4/HEVC/ProRes export.
    pub fn animation_create_turntable(&self, settings: AnimationCreateTurntableTool) -> Result<ToolReply> {
        self.0.tool("animation_create_turntable", &settings)
    }

    /// One-click Smart UV Auto-Seam, LSCM Unwrap, Texel Density Equalizer, and Island Packer: automatically detects dihedral angle seams, unwraps all islands, cuts further wherever a piece would fold over itself so that no faces overlap, normalizes texel density, and packs with clean pixel padding.
    pub fn uv_smart_unwrap(&self, settings: UVSmartUnwrapTool) -> Result<ToolReply> {
        self.0.tool("uv_smart_unwrap", &settings)
    }

    /// Add a classical fluted architectural column (square plinth + molded base + sinusoidally fluted shaft with entasis + square abacus capital) resting on Y = 0.
    pub fn object_add_fluted_column(&self, settings: ObjectAddFlutedColumnTool) -> Result<ToolReply> {
        self.0.tool("object_add_fluted_column", &settings)
    }

    /// Add an architectural helical spiral staircase (central structural column + radial treads + outer balusters and swept spiral handrail) resting on Y = 0.
    pub fn object_add_spiral_staircase(&self, settings: ObjectAddSpiralStaircaseTool) -> Result<ToolReply> {
        self.0.tool("object_add_spiral_staircase", &settings)
    }

    /// Add a deterministic branching 3D courtyard tree (material slot 0 = bark trunk & limbs, material slot 1 = organic foliage canopy clusters) resting on Y = 0.
    pub fn object_add_procedural_tree(&self, settings: ObjectAddProceduralTreeTool) -> Result<ToolReply> {
        self.0.tool("object_add_procedural_tree", &settings)
    }

    /// Add a deterministic multi-biome procedural 3D landscape mesh (slot 0 = valley meadow, slot 1 = cliff rock, slot 2 = summit snow) with optional diorama base skirt.
    pub fn object_add_terrain(&self, settings: ObjectAddTerrainTool) -> Result<ToolReply> {
        self.0.tool("object_add_terrain", &settings)
    }

    /// One-click Articulated IK Character / Studio Robot Rig: atomically creates a sculpted 3-slot PBR character mesh, 15-joint hierarchical SkeletonResource, Dual-Quaternion automatic skin binding, 2-Bone Analytic IK pose constraints, and idle animation clip.
    pub fn rig_add_articulated_character(&self, settings: RigAddArticulatedCharacterTool) -> Result<ToolReply> {
        self.0.tool("rig_add_articulated_character", &settings)
    }

    /// Precision multi-object alignment and distribution using evaluated world bounding boxes (groundOnY0, alignCenterX, alignCenterZ, distributeX, distributeZ, stackY) in one atomic undoable transaction.
    pub fn scene_align_and_distribute(&self, settings: SceneAlignAndDistributeTool) -> Result<ToolReply> {
        self.0.tool("scene_align_and_distribute", &settings)
    }

    /// Point a camera at chosen objects, or all visible meshes, so that everything is inside the picture. Returns the focusDistance for depth of field.
    pub fn camera_frame_subject(&self, settings: CameraFrameSubjectTool) -> Result<ToolReply> {
        self.0.tool("camera_frame_subject", &settings)
    }

    /// Export evaluated visible scene geometry to a Binary or ASCII .stl file for 3D printing slicers (default unitScale = 1000.0 for millimeters).
    pub fn export_stl(&self, settings: ExportStlTool) -> Result<ToolReply> {
        self.0.tool("export_stl", &settings)
    }

    /// Import a Binary or ASCII .stl file (auto-detected) with spatial vertex welding into a clean manifold mesh object.
    pub fn import_stl(&self, settings: ImportStlTool) -> Result<ToolReply> {
        self.0.tool("import_stl", &settings)
    }

    /// One-click 3D-Printing Readiness Validator: checks every visible mesh for watertightness, non-manifold/open boundary edges, build-plate fit in mm, exact volume in cm³, and estimated PLA filament weight in grams.
    pub fn scene_print_prep_check(&self, settings: ScenePrintPrepCheckTool) -> Result<ToolReply> {
        self.0.tool("scene_print_prep_check", &settings)
    }

    /// Configure physically-based analytical exponential height fog and atmospheric haze shared identically across both Real-Time Metal and Hardware Metal Path Tracer 2.0.
    pub fn configure_atmosphere(&self, settings: ConfigureAtmosphereTool) -> Result<ToolReply> {
        self.0.tool("configure_atmosphere", &settings)
    }

    /// Add a watertight, razor-faceted Round Brilliant Diamond or Emerald Step-Cut Gemstone engineered for physical dielectric Path Tracing (IOR 1.77–2.42).
    pub fn object_add_gemstone(&self, settings: ObjectAddGemstoneTool) -> Result<ToolReply> {
        self.0.tool("object_add_gemstone", &settings)
    }

    /// Add a watertight classical semicircular or pointed Gothic stone archway resting cleanly on Y = 0.
    pub fn object_add_archway(&self, settings: ObjectAddArchwayTool) -> Result<ToolReply> {
        self.0.tool("object_add_archway", &settings)
    }

    /// Add a watertight icosahedral Geodesic Sphere or thin-walled crystal Geodesic Hemisphere Cloche Dome resting on Y = 0.
    pub fn object_add_geodesic_dome(&self, settings: ObjectAddGeodesicDomeTool) -> Result<ToolReply> {
        self.0.tool("object_add_geodesic_dome", &settings)
    }

    /// Add a watertight Venetian arched stone footbridge with curved deck arch, open canal soffit, and twin stone parapets resting on Y = 0.
    pub fn object_add_arched_bridge(&self, settings: ObjectAddArchedBridgeTool) -> Result<ToolReply> {
        self.0.tool("object_add_arched_bridge", &settings)
    }

    /// Add a watertight, smooth-shaded double-ended Venetian Gondola boat hull with gracefully swept prow and stern sheer.
    pub fn object_add_boat_hull(&self, settings: ObjectAddBoatHullTool) -> Result<ToolReply> {
        self.0.tool("object_add_boat_hull", &settings)
    }

    /// Add a watertight ornate Venetian canal streetlamp post resting on Y = 0 with two material slots (slot 0 = wrought iron shaft/arm/cap, slot 1 = glowing hexagonal lantern glass).
    pub fn object_add_lantern_post(&self, settings: ObjectAddLanternPostTool) -> Result<ToolReply> {
        self.0.tool("object_add_lantern_post", &settings)
    }

    /// Add a watertight thin-walled crystal wine goblet resting on Y = 0 with hollow interior bowl engineered for physical dielectric Path Tracing.
    pub fn object_add_wine_glass(&self, settings: ObjectAddWineGlassTool) -> Result<ToolReply> {
        self.0.tool("object_add_wine_glass", &settings)
    }

    /// Add a watertight Mid-Century Modern lounge chair resting on Y = 0 with splayed tapered wood legs, sculpted armrests (slot 0), and contoured upholstery cushions (slot 1).
    pub fn object_add_midcentury_chair(&self, settings: ObjectAddMidcenturyChairTool) -> Result<ToolReply> {
        self.0.tool("object_add_midcentury_chair", &settings)
    }

    /// Add a watertight designer spun-metal dome pendant light fixture with ceiling canopy, suspension rod, thin-walled dome shade (slot 0), and glowing Edison bulb (slot 1).
    pub fn object_add_pendant_lamp(&self, settings: ObjectAddPendantLampTool) -> Result<ToolReply> {
        self.0.tool("object_add_pendant_lamp", &settings)
    }

    /// Deterministically scatter linked instances of a source mesh object over a rectangular or circular footprint (or the top surface of a target surface object) in a single atomic undoable batch transaction.
    pub fn scene_scatter_objects(&self, settings: SceneScatterObjectsTool) -> Result<ToolReply> {
        self.0.tool("scene_scatter_objects", &settings)
    }

    /// Atomically replace every material slot reference to `fromMaterial` with `toMaterial` across all mesh objects in the scene in one undoable batch transaction.
    pub fn scene_batch_material_replace(&self, settings: SceneBatchMaterialReplaceTool) -> Result<ToolReply> {
        self.0.tool("scene_batch_material_replace", &settings)
    }

    /// Add a watertight, 3D-printable turned Staunton chess piece (king, queen, rook, bishop, knight, or pawn) resting cleanly on Y = 0.
    pub fn object_add_chess_piece(&self, settings: ObjectAddChessPieceTool) -> Result<ToolReply> {
        self.0.tool("object_add_chess_piece", &settings)
    }

    /// Add a complete inlaid 8×8 luxury chessboard and all 32 instanced Staunton chess pieces in a single atomic undoable transaction.
    pub fn scene_add_chess_set(&self, settings: SceneAddChessSetTool) -> Result<ToolReply> {
        self.0.tool("scene_add_chess_set", &settings)
    }

    /// Add a watertight Steinway-style Concert Grand Piano resting on Y = 0 with S-curved bentwood rim, open angled lid, brass prop stick, cast-gold acoustic harp, 5-octave ivory/ebony keyboard, fluted legs with brass casters, and 3-pedal lyre (slot 0 = lacquer body, slot 1 = cast gold harp & brass, slot 2 = ivory keys).
    pub fn object_add_grand_piano(&self, settings: ObjectAddGrandPianoTool) -> Result<ToolReply> {
        self.0.tool("object_add_grand_piano", &settings)
    }

    /// Add a watertight tufted concert piano bench resting on Y = 0 with 4 tapered legs (slot 0 = wood frame, slot 1 = leather seat cushion).
    pub fn object_add_piano_bench(&self, settings: ObjectAddPianoBenchTool) -> Result<ToolReply> {
        self.0.tool("object_add_piano_bench", &settings)
    }

    /// Add a watertight striped coastal lighthouse tower resting on Y = 0 with cantilevered gallery deck, glowing Fresnel lantern room, and cupola spire (slot 0 = white masonry, slot 1 = crimson stripes & cupola, slot 2 = glowing beacon glass).
    pub fn object_add_lighthouse(&self, settings: ObjectAddLighthouseTool) -> Result<ToolReply> {
        self.0.tool("object_add_lighthouse", &settings)
    }

    /// Add a watertight rugged basalt coastal sea-cliff island with a flat lighthouse summit plateau at Y = height and base at Y = 0.
    pub fn object_add_cliff_island(&self, settings: ObjectAddCliffIslandTool) -> Result<ToolReply> {
        self.0.tool("object_add_cliff_island", &settings)
    }

    /// Add a watertight 2-slot Classical Tiered Courtyard Fountain resting on Y = 0 (slot 0 = carved stone basin, baluster stem, tiered bowls & finial; slot 1 = still water pools & rising plume).
    pub fn object_add_fountain(&self, settings: ObjectAddFountainTool) -> Result<ToolReply> {
        self.0.tool("object_add_fountain", &settings)
    }

    /// Add a watertight 2-slot Neoclassical Botanical Planter Urn resting on Y = 0 (slot 0 = sculpted vessel & rolled lip; slot 1 = rich potting soil mound).
    pub fn object_add_planter(&self, settings: ObjectAddPlanterTool) -> Result<ToolReply> {
        self.0.tool("object_add_planter", &settings)
    }

    /// Add a watertight 2-slot curved swept-eave Japanese Pagoda Roof (`Irimoya` upturned corners + ridge beam & finials) resting on Y = 0 (slot 0 = roof tiles & ridge, slot 1 = timber soffit underside).
    pub fn object_add_pagoda_roof(&self, settings: ObjectAddPagodaRoofTool) -> Result<ToolReply> {
        self.0.tool("object_add_pagoda_roof", &settings)
    }

    /// Add a watertight 2-slot Traditional Japanese Shinto Torii Gate resting on Y = 0 with inward-leaning pillars, curved upturned kasagi lintel, tie-beam, plaque & granite bases (slot 0 = vermilion lacquer, slot 1 = obsidian cap & granite bases).
    pub fn object_add_torii_gate(&self, settings: ObjectAddToriiGateTool) -> Result<ToolReply> {
        self.0.tool("object_add_torii_gate", &settings)
    }

    /// Add a watertight 2-slot Artisanal Ceramic / Jade Teapot resting on Y = 0 with bulbous body, S-curved spout, arched handle (slot 0), and domed lid with pearl finial knob (slot 1).
    pub fn object_add_ceramic_teapot(&self, settings: ObjectAddCeramicTeapotTool) -> Result<ToolReply> {
        self.0.tool("object_add_ceramic_teapot", &settings)
    }

    /// Add a watertight 3-slot Sculpted Melted-Top Pillar Candle resting on Y = 0 (slot 0 = beeswax body, slot 1 = braided wick, slot 2 = teardrop glowing candle flame).
    pub fn object_add_pillar_candle(&self, settings: ObjectAddPillarCandleTool) -> Result<ToolReply> {
        self.0.tool("object_add_pillar_candle", &settings)
    }

    /// Add a watertight 4-slot Concept Electric Hypercar Coupe body aligned along +Z (slot 0 = clearcoat bodywork & GT wing, slot 1 = panoramic cockpit glass canopy, slot 2 = emissive front & rear LED lightbar blades, slot 3 = carbon-fiber aero splitter, skirts & diffuser).
    pub fn object_add_concept_supercar(&self, settings: ObjectAddConceptSupercarTool) -> Result<ToolReply> {
        self.0.tool("object_add_concept_supercar", &settings)
    }

    /// Add a watertight 3-slot Forged Performance Alloy Wheel & Tire resting on Y = 0 with axle along X (slot 0 = performance rubber tire, slot 1 = forged split-spoke alloy rim & hub, slot 2 = ventilated brake rotor & caliper).
    pub fn object_add_alloy_wheel(&self, settings: ObjectAddAlloyWheelTool) -> Result<ToolReply> {
        self.0.tool("object_add_alloy_wheel", &settings)
    }

    /// Add a watertight 2-slot Medieval Cylindrical Castle Keep / Turret Tower resting on Y = 0 (slot 0 = battered masonry shaft, corbel collar & crenelated merlons; slot 1 = steep conical slate roof & finial).
    pub fn object_add_castle_tower(&self, settings: ObjectAddCastleTowerTool) -> Result<ToolReply> {
        self.0.tool("object_add_castle_tower", &settings)
    }

    /// Add a watertight Crenelated Stone Castle Curtain Wall Segment resting on Y = 0 aligned along X with battered foundation plinth, corbel cornice, and dual rows of merlons.
    pub fn object_add_battlement_wall(&self, settings: ObjectAddBattlementWallTool) -> Result<ToolReply> {
        self.0.tool("object_add_battlement_wall", &settings)
    }

    /// Add a watertight 3-slot Leica-style Classic Rangefinder Camera Body resting on Y = 0 facing +Z (slot 0 = machined titanium/chrome top & base plates, dials & lens mount; slot 1 = textured vulcanite/carbon-fiber body grip; slot 2 = optical viewfinder glass windows).
    pub fn object_add_vintage_camera(&self, settings: ObjectAddVintageCameraTool) -> Result<ToolReply> {
        self.0.tool("object_add_vintage_camera", &settings)
    }

    /// Add a watertight 3-slot Multi-Ring Prime Cinema Camera Lens Barrel resting vertically on Y = 0 (rotate X +90° to mount horizontally onto a camera facing +Z; slot 0 = anodized black barrel & focus rings; slot 1 = machined chrome/brass bayonet & accent collar; slot 2 = curved multi-coated front optical glass element).
    pub fn object_add_camera_lens(&self, settings: ObjectAddCameraLensTool) -> Result<ToolReply> {
        self.0.tool("object_add_camera_lens", &settings)
    }

    /// Add a watertight 3-slot Stradivarius-style Classical Concert Violin standing upright on Y = 0 facing +Z (slot 0 = flamed amber arched soundbox, neck & spiral scroll; slot 1 = African ebony fingerboard, chinrest, tailpiece, pegs & F-holes; slot 2 = carved bridge, 4 taut metallic strings & fine-tuner bar).
    pub fn object_add_violin(&self, settings: ObjectAddViolinTool) -> Result<ToolReply> {
        self.0.tool("object_add_violin", &settings)
    }

    /// Add a watertight 2-slot Pernambuco Concert Violin Bow resting along +Y (slot 0 = cambered wood stick, swan-head tip & frog; slot 1 = taut horsehair ribbon, silver thumb winding & pearl adjuster).
    pub fn object_add_violin_bow(&self, settings: ObjectAddViolinBowTool) -> Result<ToolReply> {
        self.0.tool("object_add_violin_bow", &settings)
    }

    /// Add a watertight 3-slot Luxury Sailing Yacht resting on waterline Y = 0 facing +Z (slot 0 = sculpted hull & cabin coachroof; slot 1 = carbon mast, boom, spreaders & rigging; slot 2 = billowing aerodynamic 3D mainsail & jib headsail).
    pub fn object_add_sailing_yacht(&self, settings: ObjectAddSailingYachtTool) -> Result<ToolReply> {
        self.0.tool("object_add_sailing_yacht", &settings)
    }

    /// Add a watertight 2-slot Weathered Timber Harbor Pier / Jetty resting on pilings with deck at Y = deckHeight (slot 0 = planked timber deck, stringer beams & pilings; slot 1 = cast-iron mooring bollards & piling caps).
    pub fn object_add_harbor_pier(&self, settings: ObjectAddHarborPierTool) -> Result<ToolReply> {
        self.0.tool("object_add_harbor_pier", &settings)
    }

    /// Inspect the entire active scene in milliseconds for rendering, lighting, material, camera, scale, and geometry health issues, returning actionable recommendations for AI agents and studio artists.
    pub fn scene_health_audit(&self) -> Result<ToolReply> {
        self.0.tool("scene_health_audit", &NoFields)
    }

    /// One-click bounds-calibrated 3-point cinema lighting director: measures visible scene bounds and atomically places mathematically scaled Key, Rim, and Fill Rect Area Lights + matching HDRI dome & AgX/Anamorphic Post-FX.
    pub fn scene_auto_light(&self, settings: SceneAutoLightTool) -> Result<ToolReply> {
        self.0.tool("scene_auto_light", &settings)
    }

    /// Add a watertight 3-slot Stepped Art-Deco Skyscraper resting on Y = 0 (slot 0 = stepped limestone/granite tiers & corner piers; slot 1 = glowing vertical Art-Deco window strips; slot 2 = brushed chrome/gold sunburst crown & soaring needle spire).
    pub fn object_add_art_deco_skyscraper(&self, settings: ObjectAddArtDecoSkyscraperTool) -> Result<ToolReply> {
        self.0.tool("object_add_art_deco_skyscraper", &settings)
    }

    /// Add a watertight 3-slot 1930s Art-Deco Chrome Streamliner Rocket Ship standing upright on 3 swept tail fins resting on Y = 0 (slot 0 = sculpted ogive fuselage & 3 swept delta fins; slot 1 = brass/crimson racing bands, nose spire, porthole bezel & nozzle bell; slot 2 = glowing porthole glass & plasma thruster core).
    pub fn object_add_retro_rocket(&self, settings: ObjectAddRetroRocketTool) -> Result<ToolReply> {
        self.0.tool("object_add_retro_rocket", &settings)
    }

    /// Add a watertight 3-slot 19th-Century 4-6-0 Express Steam Locomotive resting on rail top Y = 0 facing +Z (slot 0 = iron boiler, chimney stack, cab & cowcatcher; slot 1 = brass bands, steam domes, coupling rods & 10 wheels; slot 2 = glowing golden headlamp & firebox cab windows).
    pub fn object_add_steam_locomotive(&self, settings: ObjectAddSteamLocomotiveTool) -> Result<ToolReply> {
        self.0.tool("object_add_steam_locomotive", &settings)
    }

    /// Add a watertight 2-slot Multi-Arch Alpine Stone Railway Viaduct resting on Y = 0 aligned along X (slot 0 = battered masonry piers, semicircular arches & parapet; slot 1 = twin steel railway rails & timber sleepers atop Y = height).
    pub fn object_add_stone_viaduct(&self, settings: ObjectAddStoneViaductTool) -> Result<ToolReply> {
        self.0.tool("object_add_stone_viaduct", &settings)
    }

    /// Add a watertight 2-slot Monumental Stepped Pyramid resting on Y = 0 (slot 0 = terraced limestone masonry courses & front ceremonial stairway; slot 1 = gleaming 24k gold pyramidion capstone & gilded sanctuary lintel).
    pub fn object_add_pyramid(&self, settings: ObjectAddPyramidTool) -> Result<ToolReply> {
        self.0.tool("object_add_pyramid", &settings)
    }

    /// Add a watertight 2-slot Classical Egyptian / Roman Monolithic Tapered Obelisk resting on Y = 0 (slot 0 = stepped granite pedestal & tapered monolithic shaft; slot 1 = 24k gold pyramidion apex cap & gilded relief collar).
    pub fn object_add_obelisk(&self, settings: ObjectAddObeliskTool) -> Result<ToolReply> {
        self.0.tool("object_add_obelisk", &settings)
    }

    /// Add a watertight 3-slot Montgolfier / Cappadocia Grand Hot-Air Balloon resting on gondola base Y = 0 (slot 0 = 16-gore scalloped silk envelope engineered for backlit SSS; slot 1 = woven wicker basket, cables, burner ring & equatorial trim band; slot 2 = blazing propane burner flame).
    pub fn object_add_hot_air_balloon(&self, settings: ObjectAddHotAirBalloonTool) -> Result<ToolReply> {
        self.0.tool("object_add_hot_air_balloon", &settings)
    }

    /// Add a watertight 3-slot Versailles Grand Ballroom Crystal & Brass Chandelier with finial at Y = 0 and ceiling canopy at Y = height (slot 0 = gilt-brass baluster column & curved candle arms; slot 1 = faceted crystal prism drops & finial; slot 2 = warm taper candle flames).
    pub fn object_add_chandelier(&self, settings: ObjectAddChandelierTool) -> Result<ToolReply> {
        self.0.tool("object_add_chandelier", &settings)
    }

    /// Add a watertight 3-slot Versailles / Victorian Grand Library Bookshelf resting on Y = 0, facing +Z (slot 0 = carved walnut cabinet frame, fluted pilasters, plinth, shelves & overhanging crown cornice; slot 1 = varied leather-bound book volumes; slot 2 = gilded brass rolling library ladder, rail & bookends).
    pub fn object_add_bookshelf(&self, settings: ObjectAddBookshelfTool) -> Result<ToolReply> {
        self.0.tool("object_add_bookshelf", &settings)
    }

    /// Add a watertight 3-slot Carved Carrara Marble Palace Fireplace & Blazing Hearth resting on Y = 0, facing +Z (slot 0 = marble hearth slab, fluted Ionic jambs, keystone lintel, mantelshelf & overmantel frame; slot 1 = cast-iron fireback, forged grate, finial andirons & firewood logs; slot 2 = glowing ember bed & sculpted fire tongues).
    pub fn object_add_fireplace(&self, settings: ObjectAddFireplaceTool) -> Result<ToolReply> {
        self.0.tool("object_add_fireplace", &settings)
    }

    /// Add a watertight 3-slot Deep-Sea Research Submersible (Alvin / Nautilus style) resting on landing skids at Y = 0, facing +Z (slot 0 = riveted pressure-hull sphere, aft hydro nacelle, propeller, conning tower, diving planes, skids & articulated robotic claw arms; slot 1 = hemispherical acrylic viewport dome & flank portholes; slot 2 = dual bow halogen floodlights & warm cabin console glow).
    pub fn object_add_submersible(&self, settings: ObjectAddSubmersibleTool) -> Result<ToolReply> {
        self.0.tool("object_add_submersible", &settings)
    }

    /// Add a watertight 2-slot Sculptural Staghorn Coral Reef & Bioluminescent Anemone Cluster resting on Y = 0 (slot 0 = porous reef mound & organically bifurcating staghorn coral branches; slot 1 = glowing bioluminescent sea-anemone & tube-coral polyps).
    pub fn object_add_coral_reef(&self, settings: ObjectAddCoralReefTool) -> Result<ToolReply> {
        self.0.tool("object_add_coral_reef", &settings)
    }

    /// Add a watertight 3-slot Master-Forged Japanese Katana resting on a two-tier lacquered Kake display stand at Y = 0 (slot 0 = curved shinogi-zukuri blade with razor kissaki tip engineered for V5.3 `damascusSteel`; slot 1 = gilt-bronze tsuba handguard, habaki collar & wrapped hilt fittings; slot 2 = glossy black-lacquered katana-kake stand & resting curved saya scabbard).
    pub fn object_add_katana(&self, settings: ObjectAddKatanaTool) -> Result<ToolReply> {
        self.0.tool("object_add_katana", &settings)
    }

    /// Add a watertight 3-slot Renaissance Brass Armillary & Library Terrestrial Globe resting on Y = 0 (slot 0 = turned walnut tripod pedestal, baluster column & horizontal zodiac horizon ring; slot 1 = graduated brass meridian arc, polar axis rod & compass medallion; slot 2 = 23.5° tilted terrestrial globe sphere).
    pub fn object_add_antique_globe(&self, settings: ObjectAddAntiqueGlobeTool) -> Result<ToolReply> {
        self.0.tool("object_add_antique_globe", &settings)
    }

    /// One-click hardware ray-traced 360° turntable MP4 export (zero keyframe setup required): automatically measures scene bounds, orbits a camera 360° around the hero, ray-traces every frame on Apple Silicon Metal with cached BLASes, and encodes an atomic H.264/HEVC MP4.
    pub fn render_turntable_mp4(&self, settings: RenderTurntableMp4Tool) -> Result<ToolReply> {
        self.0.tool("render_turntable_mp4", &settings)
    }

    /// One-click intelligent scene material palette & cinema color-grade harmonizer: atomically harmonizes scene material albedos, roughness coherence, and matching Cinema Color Look LUT in a single undoable transaction.
    pub fn scene_palette_harmonize(&self, settings: ScenePaletteHarmonizeTool) -> Result<ToolReply> {
        self.0.tool("scene_palette_harmonize", &settings)
    }

    /// Add a watertight 3-slot Deep-Space Telecommunications & Science Satellite with thruster base at Y = 0 (slot 0 = octagonal gold-Kapton MLI bus, parabolic high-gain dish & solar yokes; slot 1 = twin giant articulated photovoltaic solar array wings engineered for V5.4 `circuitTrace`; slot 2 = star-tracker optical lens, RF feed & telemetry beacon).
    pub fn object_add_satellite(&self, settings: ObjectAddSatelliteTool) -> Result<ToolReply> {
        self.0.tool("object_add_satellite", &settings)
    }

    /// Add a watertight 3-slot Apollo / Artemis Lunar Exploration Rover resting on 4 wide lunar wire-mesh wheels at Y = 0, facing +Z (slot 0 = tubular titanium chassis, twin crew seats, gold-foil battery bay, steering console & deployed umbrella high-gain dish; slot 1 = 4 wide lunar mesh wheels; slot 2 = twin LED floodlights, stereo nav-cam lenses & glowing telemetry console).
    pub fn object_add_lunar_rover(&self, settings: ObjectAddLunarRoverTool) -> Result<ToolReply> {
        self.0.tool("object_add_lunar_rover", &settings)
    }

    /// Add a watertight 3-slot Big Ben / Gothic Grand Clock Tower resting on Y = 0 (slot 0 = buttressed masonry shaft, clock gallery, belfry & pyramidal spire engineered for `brick`/`scales`; slot 1 = 4 gilded-bronze circular clock bezels, 12 hour markers, 10:10 clock hands & spire finial; slot 2 = 4 luminous backlit opal clock dials).
    pub fn object_add_clock_tower(&self, settings: ObjectAddClockTowerTool) -> Result<ToolReply> {
        self.0.tool("object_add_clock_tower", &settings)
    }

    /// Add a watertight 3-slot 1920s Heritage Electric Streetcar / Tram resting on steel rail wheels at Y = 0, facing +Z (slot 0 = painted lower body apron, clerestory roof, cowcatcher & bogie rail wheels; slot 1 = teak window mullions, brass grab rails & trolley pantograph pole; slot 2 = warm vintage Edison cabin windows & blazing cyclops headlamps).
    pub fn object_add_streetcar(&self, settings: ObjectAddStreetcarTool) -> Result<ToolReply> {
        self.0.tool("object_add_streetcar", &settings)
    }

    /// Add a watertight 3-slot 1920s Barnstormer / Aerobatic Biplane resting on landing wheels at Y = 0, facing +Z (slot 0 = sculpted tapered fuselage, twin stacked wings, tail fin & stabilizer; slot 1 = brushed-aluminum radial engine cowling, 7 radial cylinders, 2-blade propeller, interplane struts & tires; slot 2 = wingtip navigation beacons & cockpit gauge glow).
    pub fn object_add_biplane(&self, settings: ObjectAddBiplaneTool) -> Result<ToolReply> {
        self.0.tool("object_add_biplane", &settings)
    }

    /// Add a watertight 3-slot Art-Nouveau Louis Comfort Tiffany Leaded Stained-Glass Table Lamp resting on Y = 0 (slot 0 = cast antique bronze lily-pad base, fluted stem, top crown finial & pull chains; slot 1 = scalloped domed stained-glass shade engineered for V5.2 `stainedGlass`; slot 2 = warm glowing Edison filament bulb core).
    pub fn object_add_tiffany_lamp(&self, settings: ObjectAddTiffanyLampTool) -> Result<ToolReply> {
        self.0.tool("object_add_tiffany_lamp", &settings)
    }

    /// Add a watertight 3-slot Gilded Lyon & Healy Concert Grand Harp resting on lion-paw feet at Y = 0 (slot 0 = fluted classical pillar column, baroque scroll crown, S-curved harmonic neck arch, base pedestal & 7 pedals; slot 1 = tapered acoustic spruce soundboard body; slot 2 = 24 taut shimmering gold concert harp strings).
    pub fn object_add_concert_harp(&self, settings: ObjectAddConcertHarpTool) -> Result<ToolReply> {
        self.0.tool("object_add_concert_harp", &settings)
    }

    /// Add a watertight 3-slot Grand Astronomical Observatory Rotunda & Split-Slit Telescope Dome resting on Y = 0, facing +Z (slot 0 = circular neoclassical masonry drum, pilasters, cornice & portico; slot 1 = ribbed copper/bronze hemispherical observatory dome & shutter track arch ribs; slot 2 = tilted brass equatorial refracting telescope emerging through the dome slit).
    pub fn object_add_observatory_dome(&self, settings: ObjectAddObservatoryDomeTool) -> Result<ToolReply> {
        self.0.tool("object_add_observatory_dome", &settings)
    }

    /// Atomically create a bounds-calibrated 5-angle studio camera rig (OrbitFront, OrbitThreeQuarter, OrbitProfile, OrbitRear, OrbitTop) aimed precisely at the visible scene center, activating the hero three-quarter camera.
    pub fn camera_create_orbit_ring(&self, settings: CameraCreateOrbitRingTool) -> Result<ToolReply> {
        self.0.tool("camera_create_orbit_ring", &settings)
    }

    /// One-click client-ready showcase delivery bundle: atomically writes native .macpoly source, Apple Quick Look .usdz, Khronos .glb, Hardware Metal Path-Traced Beauty .png, and bundle-manifest.json with SHA-256 checksums into a target directory.
    pub fn scene_export_showcase_bundle(&self, settings: SceneExportShowcaseBundleTool) -> Result<ToolReply> {
        self.0.tool("scene_export_showcase_bundle", &settings)
    }

    /// Add a watertight 3-slot Victorian Steampunk Dirigible Airship resting with gondola keel on Y = 0, nose facing +Z (slot 0 = fluted rigid envelope hull, 4 tail stabilizer fins & passenger gondola; slot 1 = brass nose cone, girth bands, cupola, diagonal suspension struts & twin rear engine nacelles with 4-blade brass propellers; slot 2 = glowing cabin portholes, bow searchlight & stern beacon).
    pub fn object_add_airship(&self, settings: ObjectAddAirshipTool) -> Result<ToolReply> {
        self.0.tool("object_add_airship", &settings)
    }

    /// Add a watertight 3-slot 3-Masted Renaissance Treasure Galleon resting on Y = 0, bow facing +Z (slot 0 = flared timber hull, tiered stern castle, bowsprit, 3 tapered masts, crow's nests & yardarms; slot 1 = 6 billowing curved square-rigged canvas sails & spritsail; slot 2 = gilded bow figurehead, stern gallery trim, captain's lantern & masthead pennants).
    pub fn object_add_galleon(&self, settings: ObjectAddGalleonTool) -> Result<ToolReply> {
        self.0.tool("object_add_galleon", &settings)
    }

    /// Add a watertight 3-slot Grand Cathedral Pipe Organ resting on Y = 0, facing +Z (slot 0 = carved Gothic oak casework, twin flanking pedal pipe towers with pinnacle spires, central crowned prospect bay & organist bench; slot 1 = 35 graduated gleaming cylindrical organ pipes with conical feet across 5 symmetrical cathedral bays; slot 2 = 3-manual tiered ivory/ebony keyboards, draw-knob stop jambs, gilded finials & music desk).
    pub fn object_add_pipe_organ(&self, settings: ObjectAddPipeOrganTool) -> Result<ToolReply> {
        self.0.tool("object_add_pipe_organ", &settings)
    }

    /// Add a watertight 3-slot Monumental Gothic Tracery Rose Window resting on Y = 0, facing +Z (slot 0 = deep molded ashlar stone wheel frame, concentric tracery rings & 12 radiating mullions; slot 1 = gilded inner filigree collar & 12 outer rosette medallions; slot 2 = watertight solid stained-glass disc that casts colored stained-glass caustic shadows in Path Tracer 2.0 when given a transmissive stainedGlass material).
    pub fn object_add_rose_window(&self, settings: ObjectAddRoseWindowTool) -> Result<ToolReply> {
        self.0.tool("object_add_rose_window", &settings)
    }

    /// Set mesh objects on the ground, so that nothing floats or sinks in. One undo step.
    pub fn scene_auto_place_on_ground(&self, settings: SceneAutoPlaceOnGroundTool) -> Result<ToolReply> {
        self.0.tool("scene_auto_place_on_ground", &settings)
    }

    /// Render a 2×2 Hardware Metal Path-Traced 4-angle Studio Contact Sheet (Front, Three-Quarter, Profile, Elevated) composed into one crisp PNG, with optional file save and inline base64 preview.
    pub fn render_pathtraced_contact_sheet(&self, settings: RenderPathtracedContactSheetTool) -> Result<ToolReply> {
        self.0.tool("render_pathtraced_contact_sheet", &settings)
    }

    /// Add a watertight 3-slot Belle-Époque / Alhambra Octagonal Pavilion Gazebo resting on Y = 0 (slot 0 = two-tier stepped octagonal stone dais, column plinths & 6 carved parapet balustrades with open ±Z entrances; slot 1 = 8 slender pavilion columns, octagonal frieze, arched scroll ribs & spire finial; slot 2 = curved ribbed cupola dome roof).
    pub fn object_add_gazebo(&self, settings: ObjectAddGazeboTool) -> Result<ToolReply> {
        self.0.tool("object_add_gazebo", &settings)
    }

    /// Add a watertight 3-slot Imperial Japanese Moon-Arch Timber Footbridge (Taiko-bashi) resting on Y = 0, spanning along X (slot 0 = curved planked wooden arch deck, underside stringers & bank abutments; slot 1 = sweeping lacquered curved handrails & 14 carved balustrade posts; slot 2 = 14 gilded bronze Giboshi onion finials & center crest medallions).
    pub fn object_add_pagoda_bridge(&self, settings: ObjectAddPagodaBridgeTool) -> Result<ToolReply> {
        self.0.tool("object_add_pagoda_bridge", &settings)
    }

    /// Atomically generate a seamless curved L-cove photography cyclorama studio backdrop resting on Y = 0 (sized automatically to existing scene bounds or explicit dimensions) with a clean studio material.
    pub fn scene_create_studio_backdrop(&self, settings: SceneCreateStudioBackdropTool) -> Result<ToolReply> {
        self.0.tool("scene_create_studio_backdrop", &settings)
    }

    /// Intelligent Material & PBR Quality Audit: inspects every material in the document, reporting PBR parameters, procedural shader counts, transmissive/SSS/emissive counts, unused materials, and actionable studio warnings.
    pub fn scene_audit_materials(&self) -> Result<ToolReply> {
        self.0.tool("scene_audit_materials", &NoFields)
    }

    /// Add a watertight 3-slot Chichen Itza El Castillo Mesoamerican Stepped Temple Pyramid resting on Y = 0 (slot 0 = tapered limestone pyramid terraces, 4 cardinal monumental staircases & upper sanctuary temple walls; slot 1 = carved balustrade ramp parapets, 8 feathered-serpent Kukulkan head pedestals & stepped temple roof comb; slot 2 = blazing ceremonial fire inside the upper temple doorway & 4 corner terrace braziers).
    pub fn object_add_mayan_pyramid(&self, settings: ObjectAddMayanPyramidTool) -> Result<ToolReply> {
        self.0.tool("object_add_mayan_pyramid", &settings)
    }

    /// Add a watertight 3-slot 1910s Victor Talking Machine Brass-Horn Phonograph / Gramophone resting on Y = 0, horn facing +Z (slot 0 = molded stepped mahogany plinth cabinet & pilasters; slot 1 = sweeping 12-petal fluted morning-glory double-walled curved brass acoustic horn, goose-neck tone arm, soundbox & winding crank; slot 2 = 78-RPM dark shellac vinyl record platter).
    pub fn object_add_gramophone(&self, settings: ObjectAddGramophoneTool) -> Result<ToolReply> {
        self.0.tool("object_add_gramophone", &settings)
    }

    /// Add a watertight 3-slot 1946 Wurlitzer 1015 Cathedral-Arch Bubbler Jukebox resting on Y = 0, facing +Z (slot 0 = walnut/mahogany cabinet & curved dome housing; slot 1 = Art-Deco chrome speaker grille ribs, waist trim & selector strip; slot 2 = glowing cathedral-arch neon bubbler pilasters & illuminated turntable showcase window).
    pub fn object_add_jukebox(&self, settings: ObjectAddJukeboxTool) -> Result<ToolReply> {
        self.0.tool("object_add_jukebox", &settings)
    }

    /// Add a watertight 3-slot 1950s Italian Chrome Lever Café Espresso Machine resting on Y = 0, facing +Z (slot 0 = stainless drip tray, mirror-chrome boiler dome, twin E61 brew groups, portafilter baskets & steam wand; slot 1 = polished brass dome finial crown, twin spring levers, gauge bezel & cup-warmer rail; slot 2 = turned bakelite/walnut lever grips, portafilter handles & ivory pressure dial).
    pub fn object_add_espresso_machine(&self, settings: ObjectAddEspressoMachineTool) -> Result<ToolReply> {
        self.0.tool("object_add_espresso_machine", &settings)
    }

    /// Add a watertight 3-slot Akira / Blade-Runner Cyberpunk Anti-Gravity Hover-Bike resting with repulsor housings at Y = 0, nose facing +Z (slot 0 = swept twin-prong nose cowling, side intake pods & tail fairing; slot 1 = titanium chassis spine, saddle, handlebars & rear thruster nozzles; slot 2 = underside anti-grav repulsor rings, LED headlight blade, side light strips & plasma exhaust cores).
    pub fn object_add_hover_bike(&self, settings: ObjectAddHoverBikeTool) -> Result<ToolReply> {
        self.0.tool("object_add_hover_bike", &settings)
    }

    /// Add a watertight 3-slot Neo-Tokyo Cyberpunk Street Ramen & Neon Kiosk Stall resting on Y = 0, facing +Z (slot 0 = composite stall enclosure & serving counter; slot 1 = cantilevered corrugated metal rain awning, exhaust chimney & 3 chrome bar stools; slot 2 = glowing overhead neon street signs, counter LED lip & 4 hanging street lanterns).
    pub fn object_add_cyber_kiosk(&self, settings: ObjectAddCyberKioskTool) -> Result<ToolReply> {
        self.0.tool("object_add_cyber_kiosk", &settings)
    }

    /// Atomically create an N-instance circular radial array of an existing object around a world pivot (sharing mesh data for zero memory bloat), ideal for colonnade rings, stone circles, pylons & ornamental crowns.
    pub fn scene_duplicate_radial(&self, settings: SceneDuplicateRadialTool) -> Result<ToolReply> {
        self.0.tool("scene_duplicate_radial", &settings)
    }

    /// Atomically duplicate an existing object mirrored symmetrically across the X, Y, or Z plane about an optional world pivot coordinate.
    pub fn scene_mirror_object(&self, settings: SceneMirrorObjectTool) -> Result<ToolReply> {
        self.0.tool("scene_mirror_object", &settings)
    }

    /// Add a watertight 3-slot Pressurized Martian Colony Geodesic Habitat Base resting on Y = 0 (slot 0 = ceramic thermal pressure dome & airlock; slot 1 = titanium foundation plinth, meridian ribs, hatch & roof telemetry comms dish; slot 2 = glowing panoramic observation bay windows & strobe beacons).
    pub fn object_add_mars_habitat(&self, settings: ObjectAddMarsHabitatTool) -> Result<ToolReply> {
        self.0.tool("object_add_mars_habitat", &settings)
    }

    /// Add a watertight 3-slot Articulated Sci-Fi Heavy Bipedal Exo-Mech Walker planted on Y = 0, facing +Z (slot 0 = sloped armored command torso, shoulder weapon pods & leg armor plating; slot 1 = gunmetal titanium reverse-joint hydraulics, waist turret & twin barrels; slot 2 = glowing panoramic optic visor & rear thruster vents).
    pub fn object_add_mech_walker(&self, settings: ObjectAddMechWalkerTool) -> Result<ToolReply> {
        self.0.tool("object_add_mech_walker", &settings)
    }

    /// Atomically snap one or multiple objects' world translations onto a clean modular architectural grid spacing (e.g. 0.5m, 1.0m, 2.0m).
    pub fn scene_align_to_grid(&self, settings: SceneAlignToGridTool) -> Result<ToolReply> {
        self.0.tool("scene_align_to_grid", &settings)
    }

    /// Atomically add a bounds-calibrated 3-point cinema Key + Rim + Fill area-light rig targeted precisely around a named hero object (or whole scene) with style presets ('sciFi', 'warmHero', 'noir', 'martian').
    pub fn scene_create_rim_backdrop_lights(&self, settings: SceneCreateRimBackdropLightsTool) -> Result<ToolReply> {
        self.0.tool("scene_create_rim_backdrop_lights", &settings)
    }

    /// Add a watertight 3-slot Norse Clinker-Built Dragon-Prow Viking Longship (Drakkar) resting at waterline Y = 0, facing +Z (slot 0 = tarred oak clinker hull, oars & mast; slot 1 = gilded bronze dragon crest, shield bosses & sail accent stripes; slot 2 = billowing striped square Viking sail & painted round shields).
    pub fn object_add_viking_longship(&self, settings: ObjectAddVikingLongshipTool) -> Result<ToolReply> {
        self.0.tool("object_add_viking_longship", &settings)
    }

    /// Add a watertight 3-slot multi-tiered Norse Stave-Church / Viking Great Mead Hall resting on Y = 0, facing +Z (slot 0 = carved timber walls, stave columns & crossed dragon ridge finials; slot 1 = steep scalloped shingled roofs & stone foundation plinth; slot 2 = warm glowing hearth windows & portal doorway).
    pub fn object_add_nordic_hall(&self, settings: ObjectAddNordicHallTool) -> Result<ToolReply> {
        self.0.tool("object_add_nordic_hall", &settings)
    }

    /// Atomically scatter N deterministic mesh-sharing instances of an existing object organically within an annular ring \[innerRadius..outerRadius\] around a world center with random yaw & scale variation.
    pub fn scene_scatter_circle(&self, settings: SceneScatterCircleTool) -> Result<ToolReply> {
        self.0.tool("scene_scatter_circle", &settings)
    }

    /// Atomically create a smooth cinematic Cinema Push-In / Crane-In animation clip targeting a named hero object (or scene bounds) with cubic Hermite motion easing.
    pub fn camera_create_dolly_zoom_clip(&self, settings: CameraCreateDollyZoomClipTool) -> Result<ToolReply> {
        self.0.tool("camera_create_dolly_zoom_clip", &settings)
    }

    /// Add a watertight 3-slot Monumental Renaissance Brass Celestial Astrolabe & Planetary Orrery resting on Y = 0 (slot 0 = stepped marble/Kintsugi pedestal plinth & ringed planet; slot 1 = 4 nested graduated brass ecliptic/meridian armillary rings, orbital arms & apex finial; slot 2 = radiant glowing solar core & luminous planetary orbs).
    pub fn object_add_celestial_astrolabe(&self, settings: ObjectAddCelestialAstrolabeTool) -> Result<ToolReply> {
        self.0.tool("object_add_celestial_astrolabe", &settings)
    }

    /// Add a watertight 3-slot Ornate Belle-Époque / Parisian Grand Carousel Pavilion resting on Y = 0 (slot 0 = conical tent canopy, turntable deck & 8 prancing carousel steeds; slot 1 = gilded brass poles, cornice crown, central organ column & roof spire; slot 2 = 24 glowing carnival marquee bulbs & illuminated organ mirrors).
    pub fn object_add_victorian_carousel(&self, settings: ObjectAddVictorianCarouselTool) -> Result<ToolReply> {
        self.0.tool("object_add_victorian_carousel", &settings)
    }

    /// Atomically update one or more material slots on an existing mesh object without rebuilding geometry.
    pub fn scene_replace_object_materials(&self, settings: SceneReplaceObjectMaterialsTool) -> Result<ToolReply> {
        self.0.tool("scene_replace_object_materials", &settings)
    }

    /// Atomically generate a bounds-calibrated tiered museum exhibition pedestal directly beneath a named hero object and lift the hero object cleanly onto the top of the pedestal.
    pub fn scene_create_showcase_pedestal(&self, settings: SceneCreateShowcasePedestalTool) -> Result<ToolReply> {
        self.0.tool("scene_create_showcase_pedestal", &settings)
    }

    /// Add a watertight 3-slot Sun-Drenched Santorini / Amalfi Mediterranean Domed Villa resting on Y = 0, facing +Z (slot 0 = whitewashed Cycladic stucco walls, arches, colonnade & bell-gable; slot 1 = Aegean cobalt dome, sloped terracotta barrel-tile roof & shutters; slot 2 = warm glowing evening interior windows & doorway).
    pub fn object_add_mediterranean_villa(&self, settings: ObjectAddMediterraneanVillaTool) -> Result<ToolReply> {
        self.0.tool("object_add_mediterranean_villa", &settings)
    }

    /// Add a watertight 3-slot Royal Gilded Baroque / Versailles Horse-Drawn State Coach resting on Y = 0, facing +Z (slot 0 = royal crimson/navy lacquered coach cabin & roof; slot 1 = 24k gilded spoked wheels, C-springs, axles, hitch shafts & roof crown; slot 2 = glowing arched cabin windows & twin brass side coach lanterns).
    pub fn object_add_baroque_carriage(&self, settings: ObjectAddBaroqueCarriageTool) -> Result<ToolReply> {
        self.0.tool("object_add_baroque_carriage", &settings)
    }

    /// Atomically generate a rows × columns architectural grid of mesh-sharing instances of an existing object (zero mesh memory duplication), ideal for colonnades, amphitheaters, lamp avenues & tiled facades.
    pub fn scene_clone_object_grid(&self, settings: SceneCloneObjectGridTool) -> Result<ToolReply> {
        self.0.tool("scene_clone_object_grid", &settings)
    }

    /// Replaces the scene's sky, light and haze, and its tone mapping, film colors, glare and grain, with one ready mood ('mediterraneanSunset', 'cyberNoir', 'nordicForest', 'marsFrontier', 'palaceCandlelight', 'studioClean'). To finish the picture and keep the light, use composite_graph.
    pub fn scene_apply_studio_look(&self, settings: SceneApplyStudioLookTool) -> Result<ToolReply> {
        self.0.tool("scene_apply_studio_look", &settings)
    }

    /// Add a watertight 3-slot Monumental Sunken Greco-Atlantean Classical Tholos Temple & Glowing Crystal Trident Altar resting on Y = 0 (slot 0 = stepped marble stylobate, 10 perimeter columns & circular entablature; slot 1 = gilded bronze dome ribs, Doric capitals & towering trident; slot 2 = radiant glowing crystal relic & dome oculus).
    pub fn object_add_atlantis_temple(&self, settings: ObjectAddAtlantisTempleTool) -> Result<ToolReply> {
        self.0.tool("object_add_atlantis_temple", &settings)
    }

    /// Add a watertight 3-slot Majestic Winged Sculpted Guardian Dragon Monument perched on a stepped octagonal plinth resting on Y = 0, facing +Z (slot 0 = fire-opal/jade/bronze sculpted dragon body, serpentine tail & outstretched spread wings; slot 1 = gilded horns, wing spars, dorsal spines & plinth trim; slot 2 = glowing dragon eyes & chest heart crystal).
    pub fn object_add_guardian_dragon(&self, settings: ObjectAddGuardianDragonTool) -> Result<ToolReply> {
        self.0.tool("object_add_guardian_dragon", &settings)
    }

    /// Return the complete catalog of MacPoly's built-in zero-texture infinite-resolution 3D procedural Metal PBR surface shaders (code, rawName, displayName, and whether self-illuminated).
    pub fn material_list_patterns(&self) -> Result<ToolReply> {
        self.0.tool("material_list_patterns", &NoFields)
    }

    /// Atomically export the active scene simultaneously to BOTH Khronos glTF 2.0 (.glb) and Apple Quick Look / RealityKit (.usdz) inside a target directory with SHA-256 digests.
    pub fn scene_export_glb_and_usdz(&self, settings: SceneExportGlbAndUsdzTool) -> Result<ToolReply> {
        self.0.tool("scene_export_glb_and_usdz", &settings)
    }

    /// Add a watertight 3-slot 1950s Classic Café Racer Chrome Motorcycle resting on Y = 0, facing +Z (slot 0 = sculpted teardrop fuel tank, mudguard & quilted café saddle; slot 1 = mirror-chrome telescopic forks, finned V-twin engine, twin megaphone exhausts, handlebars & spoked wheels; slot 2 = glowing vintage round headlamp & tail lamp).
    pub fn object_add_vintage_motorcycle(&self, settings: ObjectAddVintageMotorcycleTool) -> Result<ToolReply> {
        self.0.tool("object_add_vintage_motorcycle", &settings)
    }

    /// Add a watertight 3-slot Cozy Carved-Timber Swiss Alpine Mountain Chalet resting on Y = 0, facing +Z (slot 0 = carved wide-plank timber upper story, wraparound balcony & ridge purlins; slot 1 = alpine stone masonry base, chimney & overhanging snow-mantled gable roof; slot 2 = warm glowing hearth mullioned windows).
    pub fn object_add_swiss_chalet(&self, settings: ObjectAddSwissChaletTool) -> Result<ToolReply> {
        self.0.tool("object_add_swiss_chalet", &settings)
    }

    /// Atomically rescale an existing object uniformly so its world-space height (Y extent) matches an exact real-world target height in meters while keeping its base grounded cleanly.
    pub fn scene_normalize_scale(&self, settings: SceneNormalizeScaleTool) -> Result<ToolReply> {
        self.0.tool("scene_normalize_scale", &settings)
    }

    /// Atomically rename multiple objects in a single undoable transaction (great for organizing large procedural scenes and kitbashes).
    pub fn scene_rename_objects_batch(&self, settings: SceneRenameObjectsBatchTool) -> Result<ToolReply> {
        self.0.tool("scene_rename_objects_batch", &settings)
    }

    /// Add a watertight 3-slot Monumental Mughal White-Marble Taj Mahal Mausoleum Pavilion resting on Y = 0 (slot 0 = elevated marble terrace, 4 flanking minarets, 4 corner chhatri cupolas & central bulbous onion dome; slot 1 = 24k gilded lotus finials & inlaid frieze trims; slot 2 = warm glowing recessed iwan archways).
    pub fn object_add_taj_mahal(&self, settings: ObjectAddTajMahalTool) -> Result<ToolReply> {
        self.0.tool("object_add_taj_mahal", &settings)
    }

    /// Add a watertight 3-slot Iconic Art-Deco Twin-Tower Suspension Bridge span (Golden Gate style) along X, resting on Y = 0 (slot 0 = stepped Art-Deco steel portal towers, cross-braces & catenary main cables; slot 1 = piers, roadway deck & vertical suspender rods; slot 2 = glowing roadway deck beacons & tower aviation strobes).
    pub fn object_add_suspension_bridge(&self, settings: ObjectAddSuspensionBridgeTool) -> Result<ToolReply> {
        self.0.tool("object_add_suspension_bridge", &settings)
    }

    /// Add a watertight 3-slot Ornate Imperial Ceremonial Archway Gate (Paifang) resting on Y = 0, facing +Z (slot 0 = vermilion columns, carved drum plinths & beams; slot 1 = triple upturned glazed-tile curved roofs & gilded brackets; slot 2 = 3 suspended glowing silk palace lanterns).
    pub fn object_add_imperial_gate(&self, settings: ObjectAddImperialGateTool) -> Result<ToolReply> {
        self.0.tool("object_add_imperial_gate", &settings)
    }

    /// Add a watertight 3-slot Museum-Grade Imperial Coronation Crown resting on a tufted royal velvet cushion (Y = 0) (slot 0 = royal velvet cushion & inner cap; slot 1 = 24k sovereign gold circlet, fleur-de-lis spires, overarching arches & imperial cross; slot 2 = precious mounted jewels & crowning diamond orb).
    pub fn object_add_royal_crown(&self, settings: ObjectAddRoyalCrownTool) -> Result<ToolReply> {
        self.0.tool("object_add_royal_crown", &settings)
    }

    /// Return rich structured analytics for the active scene: object/mesh/material/light/camera/clip counts, total vertices, faces, estimated triangles, world bounding box, and procedural shader breakdown.
    pub fn scene_summary_stats(&self) -> Result<ToolReply> {
        self.0.tool("scene_summary_stats", &NoFields)
    }

    /// Atomically position & activate a cinema camera framed cleanly onto a single named hero object with computed shallow-DoF focusDistance.
    pub fn scene_focus_camera_on_object(&self, settings: SceneFocusCameraOnObjectTool) -> Result<ToolReply> {
        self.0.tool("scene_focus_camera_on_object", &settings)
    }

    /// Atomically generate a marble-rimmed rippled architectural reflecting pool (`waterRipples`) positioned cleanly in front of a named monument or at a given world center.
    pub fn scene_create_reflection_pool(&self, settings: SceneCreateReflectionPoolTool) -> Result<ToolReply> {
        self.0.tool("scene_create_reflection_pool", &settings)
    }

    /// MacPoly V7.0+ Grand Milestone Capability & Showcase Readiness Certificate: reports exact installed native MCP tool count, built-in 3D Metal shader count, procedural HDRI dome count, cinema LUT count, and active scene readiness diagnostics.
    pub fn scene_v7_grand_showcase_audit(&self) -> Result<ToolReply> {
        self.0.tool("scene_v7_grand_showcase_audit", &NoFields)
    }

    /// Create a tapered octagonal Dutch smock windmill with stone plinth, timber gallery stage, thatched cap, tailpole & 4 sweeping lattice wind-sails (3 material slots: 0=tower/thatch, 1=timber/sails, 2=canvas/stone trim).
    pub fn object_add_dutch_windmill(&self, settings: ObjectAddDutchWindmillTool) -> Result<ToolReply> {
        self.0.tool("object_add_dutch_windmill", &settings)
    }

    /// Create a tiered Art-Deco/fantasy illuminated cascading crystal fountain with octagonal stone basin, brass rims, 2 fluted bowls, water plume & 24 parabolic water arcs (3 material slots: 0=stone, 1=brass trim, 2=crystal water/glow).
    pub fn object_add_crystal_fountain(&self, settings: ObjectAddCrystalFountainTool) -> Result<ToolReply> {
        self.0.tool("object_add_crystal_fountain", &settings)
    }

    /// Duplicate a source scene object `count` times evenly spaced along a 3D line from `start` to `end` (or offset by `step` vector) with optional incremental Y yaw & scale — ideal for bridge lampposts, promenade lanterns, colonnades, or avenue trees.
    pub fn scene_duplicate_along_line(&self, settings: SceneDuplicateAlongLineTool) -> Result<ToolReply> {
        self.0.tool("scene_duplicate_along_line", &settings)
    }

    /// Show or hide multiple objects at once by explicit names list or name prefix match in a single undoable transaction.
    pub fn scene_batch_set_visibility(&self, settings: SceneBatchSetVisibilityTool) -> Result<ToolReply> {
        self.0.tool("scene_batch_set_visibility", &settings)
    }

    /// Create a raised multi-row Dutch tulip flower bed with loamy garden soil border, arching emerald leaves, slender stems & cup-shaped tulip blooms (3 material slots: 0=soil/border, 1=stems/leaves, 2=tulip petals).
    pub fn object_add_tulip_bed(&self, settings: ObjectAddTulipBedTool) -> Result<ToolReply> {
        self.0.tool("object_add_tulip_bed", &settings)
    }

    /// Create a monumental two-tier Roman Pont-du-Gard arched stone aqueduct with piers, voussoir arch rings, mid-cornice walkway & upper specus water channel (3 material slots: 0=carved sandstone, 1=keystones/cornice, 2=flowing water).
    pub fn object_add_roman_aqueduct(&self, settings: ObjectAddRomanAqueductTool) -> Result<ToolReply> {
        self.0.tool("object_add_roman_aqueduct", &settings)
    }

    /// Duplicate a source object symmetrically along BOTH sides of a central Z-axis promenade/boulevard (creating `pairs` left + right pairs with customizable spacing & mirror yaw) in a single atomic transaction.
    pub fn scene_create_boulevard(&self, settings: SceneCreateBoulevardTool) -> Result<ToolReply> {
        self.0.tool("scene_create_boulevard", &settings)
    }

    /// Render the active camera in both Real-Time Metal Raster AND Hardware Ray-Traced Path Tracer 2.0 to an output directory, returning side-by-side PNG paths and wall-clock millisecond timings.
    pub fn scene_compare_render_modes(&self, settings: SceneCompareRenderModesTool) -> Result<ToolReply> {
        self.0.tool("scene_compare_render_modes", &settings)
    }

    /// Create an aerodynamic elevated maglev cyber monorail bullet train hovering above its twin-neon guideway track & support pylons (3 material slots: 0=aerospace hull/track, 1=panoramic glass, 2=neon maglev strips).
    pub fn object_add_cyber_monorail(&self, settings: ObjectAddCyberMonorailTool) -> Result<ToolReply> {
        self.0.tool("object_add_cyber_monorail", &settings)
    }

    /// Create a towering cyberpunk steel-truss communications pylon with cantilevered neon holographic billboard displays, vertical signage fins & summit aviation beacon (3 material slots: 0=dark truss steel, 1=holographic billboard screen, 2=neon trim/beacon).
    pub fn object_add_holo_billboard_tower(&self, settings: ObjectAddHoloBillboardTowerTool) -> Result<ToolReply> {
        self.0.tool("object_add_holo_billboard_tower", &settings)
    }

    /// Apply deterministic seeded organic micro-variation (position jitter, Y-axis yaw jitter, and uniform scale variation) to a list or name-prefix of objects in a single undoable batch.
    pub fn scene_randomize_transforms(&self, settings: SceneRandomizeTransformsTool) -> Result<ToolReply> {
        self.0.tool("scene_randomize_transforms", &settings)
    }

    /// One-click procedural cyberpunk/metropolis city skyline generator: spawns `count` varied stepped megatowers with illuminated `neonRainStreaks` glass curtain facades & rooftop aviation beacons in a single atomic transaction.
    pub fn scene_create_neon_skyline(&self, settings: SceneCreateNeonSkylineTool) -> Result<ToolReply> {
        self.0.tool("scene_create_neon_skyline", &settings)
    }

    /// Create an ornate Venetian Gothic Grand Canal palazzo facade with Istrian limestone plinth, 4-bay central marble loggia arcades, carved balustrade balcony, rooftop merlons & glowing salon windows (3 material slots: 0=fresco stucco, 1=marble arches/trim, 2=glowing windows).
    pub fn object_add_venetian_palazzo(&self, settings: ObjectAddVenetianPalazzoTool) -> Result<ToolReply> {
        self.0.tool("object_add_venetian_palazzo", &settings)
    }

    /// Create a monumental Piazza San Marco Venetian brick bell tower (Campanile) with fluted brick pilasters, open 4-arch marble belfry loggia, bronze bell & pyramidal patinated-copper spire (3 material slots: 0=terracotta brick shaft, 1=marble belfry, 2=copper spire & bronze bell).
    pub fn object_add_bell_campanile(&self, settings: ObjectAddBellCampanileTool) -> Result<ToolReply> {
        self.0.tool("object_add_bell_campanile", &settings)
    }

    /// Place a list or name-prefix of objects cleanly shoulder-to-shoulder along the X or Z axis using their exact world bounding boxes with configurable `gap` spacing — eliminates overlaps automatically.
    pub fn scene_align_objects_row(&self, settings: SceneAlignObjectsRowTool) -> Result<ToolReply> {
        self.0.tool("scene_align_objects_row", &settings)
    }

    /// One-click Venetian/Amsterdam waterfront corridor builder: creates a shimmering rippled canal water plane, left & right carved stone quays, and striped wooden mooring posts in a single atomic transaction.
    pub fn scene_create_canal_corridor(&self, settings: SceneCreateCanalCorridorTool) -> Result<ToolReply> {
        self.0.tool("scene_create_canal_corridor", &settings)
    }

    /// Create an iconic Parisian wrought-iron Eiffel Tower with 4 sweeping exponential lattice piers, grand arches, 2 champagne-lit observation decks, summit lighthouse crown & broadcast spire (3 material slots: 0=wrought iron lattice, 1=gilded arches/trim, 2=glowing champagne lights & beacon).
    pub fn object_add_eiffel_tower(&self, settings: ObjectAddEiffelTowerTool) -> Result<ToolReply> {
        self.0.tool("object_add_eiffel_tower", &settings)
    }

    /// Create a monumental carved Stargate/astral ring portal atop a stepped ceremonial dais with 9 gilded chevron housings & a shimmering double-sided quantum aurora energy vortex disc (3 material slots: 0=carved portal ring & dais, 1=gilded chevron housings, 2=quantum aurora plasma vortex).
    pub fn object_add_astral_portal(&self, settings: ObjectAddAstralPortalTool) -> Result<ToolReply> {
        self.0.tool("object_add_astral_portal", &settings)
    }

    /// Intelligent AI Cinematographer: computes the visible scene's exact world bounding box, places and activates a golden-ratio 3/4 establishing hero camera with calibrated focal length & focus distance, and enables Cinema AgX post-processing in one call.
    pub fn scene_auto_compose_hero_shot(&self, settings: SceneAutoComposeHeroShotTool) -> Result<ToolReply> {
        self.0.tool("scene_auto_compose_hero_shot", &settings)
    }

    /// One-click Master Publisher: exports the active scene simultaneously to .macpoly, .glb, .usdz, .obj, and a hardware path-traced .png preview inside the specified output directory.
    pub fn scene_export_all_formats(&self, settings: SceneExportAllFormatsTool) -> Result<ToolReply> {
        self.0.tool("scene_export_all_formats", &settings)
    }

    /// Create an iconic Machu Picchu curved Torreon Temple of the Sun atop 3 stepped Inca terraces with solstice windows, trapezoidal portal, Intihuatana sundial & beaten 24k gold Inti sun disc (3 material slots: 0=Inca polygonal masonry, 1=terrace/altar stone, 2=beaten sun gold).
    pub fn object_add_inca_sun_temple(&self, settings: ObjectAddIncaSunTempleTool) -> Result<ToolReply> {
        self.0.tool("object_add_inca_sun_temple", &settings)
    }

    /// Create an authentic Andean/Himalayan catenary woven-fiber suspension footbridge with twin carved stone anchor towers, sagging handrail ropes, vertical suspenders & weathered timber deck slats (3 material slots: 0=stone towers, 1=timber planks, 2=braided suspension ropes).
    pub fn object_add_rope_bridge(&self, settings: ObjectAddRopeBridgeTool) -> Result<ToolReply> {
        self.0.tool("object_add_rope_bridge", &settings)
    }

    /// Parametric mountain/garden agricultural terrace builder: spawns `tiers` stacked retaining masonry terraces with emerald grass tops ascending smoothly along -Z in a single atomic transaction.
    pub fn scene_create_terrace_steps(&self, settings: SceneCreateTerraceStepsTool) -> Result<ToolReply> {
        self.0.tool("scene_create_terrace_steps", &settings)
    }

    /// List the materials of the scene, or of one object, with their IDs, main values and the objects that use them. Also names materials that nothing uses.
    pub fn scene_inspect_material_usage(&self, settings: SceneInspectMaterialUsageTool) -> Result<ToolReply> {
        self.0.tool("scene_inspect_material_usage", &settings)
    }

    /// Create the iconic Al-Khazneh Petra rose-red rock-cut Nabataean Treasury facade with 6 Corinthian columns, triangular pediment, broken upper pediment & circular tholos urn finial (3 material slots: 0=rose Petra sandstone, 1=carved frieze/capitals, 2=glowing sanctuary portal).
    pub fn object_add_petra_treasury(&self, settings: ObjectAddPetraTreasuryTool) -> Result<ToolReply> {
        self.0.tool("object_add_petra_treasury", &settings)
    }

    /// Create a royal Silk-Road Bedouin oasis pavilion tent with scalloped tapestry canopy, carved cedar poles, brass finials & glowing hanging lantern (3 material slots: 0=woven tapestry canopy & carpet, 1=cedar poles & brass finials, 2=glowing hanging lantern).
    pub fn object_add_caravan_tent(&self, settings: ObjectAddCaravanTentTool) -> Result<ToolReply> {
        self.0.tool("object_add_caravan_tent", &settings)
    }

    /// Remove all unreferenced orphan materials from the active scene in a single undoable transaction, returning the exact count and names purged.
    pub fn scene_purge_unused_materials(&self) -> Result<ToolReply> {
        self.0.tool("scene_purge_unused_materials", &NoFields)
    }

    /// One-click Siq / sandstone gorge builder: spawns towering layered left & right canyon cliff walls flanking a wind-rippled desert sand corridor in a single atomic transaction.
    pub fn scene_create_canyon_corridor(&self, settings: SceneCreateCanyonCorridorTool) -> Result<ToolReply> {
        self.0.tool("scene_create_canyon_corridor", &settings)
    }

    /// Create a lakeside Kyoto Zen Chashitsu teahouse raised on cedar pilings with wrap-around engawa veranda, backlit shoji lattice walls & upturned swept irimoya roof (3 material slots: 0=hinoki cedar timber, 1=swept slate roof, 2=backlit shoji lattice screens).
    pub fn object_add_japanese_teahouse(&self, settings: ObjectAddJapaneseTeahouseTool) -> Result<ToolReply> {
        self.0.tool("object_add_japanese_teahouse", &settings)
    }

    /// Create a sculptural gnarled Japanese weeping Sakura cherry blossom tree with spreading boughs & lush cloud-like pink blossom clusters (3 material slots: 0=gnarled cherry bark, 1=soft sakura canopy, 2=blush blossom highlights).
    pub fn object_add_sakura_tree(&self, settings: ObjectAddSakuraTreeTool) -> Result<ToolReply> {
        self.0.tool("object_add_sakura_tree", &settings)
    }

    /// Create an organic S-curved Zen garden stepping-stone walkway from `start` to `end` with natural seeded stone scale & yaw variation in a single atomic transaction.
    pub fn scene_create_stepping_stone_path(&self, settings: SceneCreateSteppingStonePathTool) -> Result<ToolReply> {
        self.0.tool("scene_create_stepping_stone_path", &settings)
    }

    /// Multiply the intensity of every scene light by a scalar factor (0.05..10.0) in a single undoable batch — instant master lighting balance without touching individual lights.
    pub fn scene_set_all_lights_intensity_scale(&self, settings: SceneSetAllLightsIntensityScaleTool) -> Result<ToolReply> {
        self.0.tool("scene_set_all_lights_intensity_scale", &settings)
    }

    /// Create a Neuschwanstein-inspired Bavarian Alpine fairytale palace with fortified stone bastion, gabled banquet Palas wing, Romanesque glowing windows, soaring conical slate needle-spire watchtowers & gilded finials (4 material slots: 0=limestone walls, 1=cobalt slate roof spires, 2=gilded finials, 3=warm glowing windows).
    pub fn object_add_fairytale_castle(&self, settings: ObjectAddFairytaleCastleTool) -> Result<ToolReply> {
        self.0.tool("object_add_fairytale_castle", &settings)
    }

    /// Create a snow-laden Alpine conifer spruce pine with tapered cedar trunk, scalloped evergreen needle skirts & glistening snow caps (3 material slots: 0=cedar bark, 1=evergreen needles, 2=frosted snow caps).
    pub fn object_add_snowy_pine(&self, settings: ObjectAddSnowyPineTool) -> Result<ToolReply> {
        self.0.tool("object_add_snowy_pine", &settings)
    }

    /// Scatter a deterministic seeded ring/grove of snow-laden Alpine conifer pines around a central clearing (avoiding `innerRadius`) with organic height, yaw & spacing variation in a single atomic transaction (shares instanced mesh for fast GPU path tracing!).
    pub fn scene_create_pine_forest(&self, settings: SceneCreatePineForestTool) -> Result<ToolReply> {
        self.0.tool("scene_create_pine_forest", &settings)
    }

    /// Export all scene cameras (names, active flag, world translation/rotation, focal length, sensor width, f-stop, focus distance) to a deterministic JSON storyboard manifest on disk and return the full camera array inline.
    pub fn scene_export_camera_presets_json(&self, settings: SceneExportCameraPresetsJsonTool) -> Result<ToolReply> {
        self.0.tool("scene_export_camera_presets_json", &settings)
    }

    /// Create a monumental Roman Flavian Colosseum Amphitheatre curved travertine colonnade with 2-4 stacked arched arcade stories, bronze medallions & glowing arena braziers (3 material slots: 0=travertine stone, 1=bronze accents, 2=brazier flames).
    pub fn object_add_colosseum_arena(&self, settings: ObjectAddColosseumArenaTool) -> Result<ToolReply> {
        self.0.tool("object_add_colosseum_arena", &settings)
    }

    /// Create a levitating fantasy Crystal Spire Citadel perched atop a jagged inverted-pyramid floating sky-island rock mass with marble rotunda colonnade, soaring hexagonal crystal spires & gilded orbital halo rings (4 material slots: 0=floating crag rock, 1=marble rotunda, 2=luminous crystal spires, 3=gilded astral rings).
    pub fn object_add_floating_citadel(&self, settings: ObjectAddFloatingCitadelTool) -> Result<ToolReply> {
        self.0.tool("object_add_floating_citadel", &settings)
    }

    /// Spawn a deterministic seeded archipelago of levitating faceted sky-island rocks crowned with glowing crystal shards orbiting a central point at varied elevations in a single atomic transaction (shares instanced mesh for fast GPU path tracing!).
    pub fn scene_create_floating_islands(&self, settings: SceneCreateFloatingIslandsTool) -> Result<ToolReply> {
        self.0.tool("scene_create_floating_islands", &settings)
    }

    /// Return the live MacPoly V8.0 Grand Milestone capability telemetry & scene readiness report (native MCP tool count, 60 built-in 3D Metal shaders, 18 procedural HDRI domes, self-illuminated shader list, live object/material/light/camera counts & bounds).
    pub fn scene_v8_milestone_report(&self) -> Result<ToolReply> {
        self.0.tool("scene_v8_milestone_report", &NoFields)
    }

    /// Create a monumental triple-bay Roman Triumphal Arch (Arch of Constantine / Arc de Triomphe) with engaged Corinthian columns, carved attic inscription & gilded quadriga chariot crown (3 material slots: 0=marble masonry, 1=gilded gold-leaf accents, 2=warm portal sconces).
    pub fn object_add_triumphal_arch(&self, settings: ObjectAddTriumphalArchTool) -> Result<ToolReply> {
        self.0.tool("object_add_triumphal_arch", &settings)
    }

    /// Create a Bora Bora / Maldives crystal-lagoon Overwater Bungalow villa raised on hardwood pilings with cantilevered sun deck, loungers, steep woven palm-thatch hipped roof & glowing warm interior (3 material slots: 0=teak timber, 1=woven palm thatch, 2=warm interior glass).
    pub fn object_add_overwater_bungalow(&self, settings: ObjectAddOverwaterBungalowTool) -> Result<ToolReply> {
        self.0.tool("object_add_overwater_bungalow", &settings)
    }

    /// Build a Bora Bora crystal-lagoon timber boardwalk pier flanked symmetrically on left and right by instanced Overwater Bungalows facing the turquoise lagoon in a single atomic transaction.
    pub fn scene_create_lagoon_resort_pier(&self, settings: SceneCreateLagoonResortPierTool) -> Result<ToolReply> {
        self.0.tool("scene_create_lagoon_resort_pier", &settings)
    }

    /// Audit scene lighting energy, key-to-ambient contrast ratio, shadow-casting light count, emissive surface count, HDRI exposure & tone-mapping configuration, returning actionable cinema lighting recommendations.
    pub fn scene_analyze_lighting_contrast(&self) -> Result<ToolReply> {
        self.0.tool("scene_analyze_lighting_contrast", &NoFields)
    }

    /// Create a monumental Samarkand / Isfahan Timurid Oriental Iwan Palace Pavilion with soaring pishtaq archway, ribbed turquoise melon dome, twin corner tiled minarets & glowing sanctuary alcoves (4 material slots: 0=limestone masonry, 1=turquoise dome & tile, 2=gilded finials/trim, 3=warm glowing arch interiors).
    pub fn object_add_oriental_palace(&self, settings: ObjectAddOrientalPalaceTool) -> Result<ToolReply> {
        self.0.tool("object_add_oriental_palace", &settings)
    }

    /// Create a sculpted giant bioluminescent canopy mushroom tree with flared buttress roots, organic S-curved stalk, domed umbrella cap, luminous gills, glowing spore studs & companion baby mushrooms (3 material slots: 0=stalk/roots, 1=canopy cap, 2=luminous gills & spore beads).
    pub fn object_add_fantasy_mushroom_tree(&self, settings: ObjectAddFantasyMushroomTreeTool) -> Result<ToolReply> {
        self.0.tool("object_add_fantasy_mushroom_tree", &settings)
    }

    /// String a catenary festoon lantern garland between two 3D world anchor points with configurable sag, glowing lantern count, optional warm point lights & shared instanced lantern geometry in a single atomic transaction.
    pub fn scene_create_lantern_garland(&self, settings: SceneCreateLanternGarlandTool) -> Result<ToolReply> {
        self.0.tool("scene_create_lantern_garland", &settings)
    }

    /// Export a deterministic multi-angle 360-degree turntable orbit camera manifest JSON (positions, targets, lens FOV, bounds & studio metadata) for WebGL, VisionOS, or automated batch rendering pipelines.
    pub fn scene_export_turntable_frames_manifest(&self, settings: SceneExportTurntableFramesManifestTool) -> Result<ToolReply> {
        self.0.tool("scene_export_turntable_frames_manifest", &settings)
    }

    /// Create a monumental Nepalese / Tibetan Boudhanath Himalayan Stupa with 3-tier mandala plinth, smooth hemispherical Anda dome, gilded square Harmika tower, 13-stepped golden spire & butter-lamp niches (4 material slots: 0=whitewashed dome/plinth, 1=gilded mandala gold, 2=crimson/turquoise trim, 3=warm butter-lamp glow).
    pub fn object_add_himalayan_stupa(&self, settings: ObjectAddHimalayanStupaTool) -> Result<ToolReply> {
        self.0.tool("object_add_himalayan_stupa", &settings)
    }

    /// Create an iconic Swiss / Matterhorn Panoramic Aerial Gondola Cable Car cabin with curved aluminum hull, panoramic bay windows, steel swan-neck hanger mast, twin cable pulley carriage & warm glowing cabin interior (4 material slots: 0=painted hull, 1=brushed steel hanger/carriage, 2=panoramic glass, 3=warm cabin interior).
    pub fn object_add_alpine_cable_car(&self, settings: ObjectAddAlpineCableCarTool) -> Result<ToolReply> {
        self.0.tool("object_add_alpine_cable_car", &settings)
    }

    /// String a radiating multi-strand Tibetan / Himalayan 5-element Prayer Flag Canopy (Blue, White, Red, Green, Yellow) fanning gracefully from a central high apex down to surrounding radial anchors in a single atomic transaction.
    pub fn scene_create_prayer_flag_canopy(&self, settings: SceneCreatePrayerFlagCanopyTool) -> Result<ToolReply> {
        self.0.tool("scene_create_prayer_flag_canopy", &settings)
    }

    /// Export a self-contained Apple-styled interactive HTML5 Studio Portfolio Page (.html) with an embedded base64 Hardware Path-Traced beauty render, scene geometry/material/shader/HDRI telemetry cards, and optional Apple Quick Look USDZ AR link.
    pub fn scene_export_studio_portfolio_html(&self, settings: SceneExportStudioPortfolioHtmlTool) -> Result<ToolReply> {
        self.0.tool("scene_export_studio_portfolio_html", &settings)
    }

    /// Create a monumental Kew Gardens / Crystal Palace Victorian Iron-and-Glass Botanical Conservatory Pavilion with carved limestone dwarf walls, arched wrought-iron rib trusses, central glazed cupola dome, portico & glowing warm botanical interior (4 material slots: 0=stone walls/plinth, 1=wrought iron trusses, 2=crystal conservatory glass, 3=warm interior glow).
    pub fn object_add_victorian_conservatory(&self, settings: ObjectAddVictorianConservatoryTool) -> Result<ToolReply> {
        self.0.tool("object_add_victorian_conservatory", &settings)
    }

    /// Create a sculpted Bioluminescent Abyssal Moon-Jellyfish with scalloped translucent bell dome, luminous radial margin ring, 4 billowing oral arms & 8 waving S-curved trailing tentacles (3 material slots: 0=bell dome, 1=luminous margin & oral arms, 2=trailing tentacles).
    pub fn object_add_deep_sea_jellyfish(&self, settings: ObjectAddDeepSeaJellyfishTool) -> Result<ToolReply> {
        self.0.tool("object_add_deep_sea_jellyfish", &settings)
    }

    /// Create a symmetrical row of Victorian wrought-iron hanging botanical planters with suspension rods, sculptural foliage canopies & warm Edison glow bulbs in a single atomic transaction.
    pub fn scene_create_hanging_botanical_planters(&self, settings: SceneCreateHangingBotanicalPlantersTool) -> Result<ToolReply> {
        self.0.tool("scene_create_hanging_botanical_planters", &settings)
    }

    /// Render a 2x2 Cinema Film Look A/B/C/D Contact Sheet PNG comparing Kodak 2383 (TL), Fuji Velvia 50 (TR), Golden Hour (BL), and Moonlight Teal (BR) under AgX tone mapping in a single call.
    pub fn scene_export_lookboard_contact_sheet(&self, settings: SceneExportLookboardContactSheetTool) -> Result<ToolReply> {
        self.0.tool("scene_export_lookboard_contact_sheet", &settings)
    }

    /// Blender-parity Poke Faces: inserts a center vertex at each target face centroid (optionally offset along face normal) and fans triangles to boundary edges.
    pub fn mesh_poke_faces(&self, settings: MeshPokeFacesTool) -> Result<ToolReply> {
        self.0.tool("mesh_poke_faces", &settings)
    }

    /// Blender-parity Shrink/Fatten (Alt+S): displaces target vertices along their smooth vertex normals.
    pub fn mesh_shrink_fatten(&self, settings: MeshShrinkFattenTool) -> Result<ToolReply> {
        self.0.tool("mesh_shrink_fatten", &settings)
    }

    /// Blender-parity Laplacian Smooth Vertices: relaxes target vertices toward neighbor averages.
    pub fn mesh_smooth_vertices(&self, settings: MeshSmoothVerticesTool) -> Result<ToolReply> {
        self.0.tool("mesh_smooth_vertices", &settings)
    }

    /// Blender-parity To Sphere / Circularize (Shift+Alt+S): morphs target vertices smoothly toward a sphere of best-fit or explicit radius.
    pub fn mesh_to_sphere(&self, settings: MeshToSphereTool) -> Result<ToolReply> {
        self.0.tool("mesh_to_sphere", &settings)
    }

    /// Blender-parity Symmetrize: bisects along an axis plane, keeps the chosen half, mirrors it, and welds center seam vertices.
    pub fn mesh_symmetrize(&self, settings: MeshSymmetrizeTool) -> Result<ToolReply> {
        self.0.tool("mesh_symmetrize", &settings)
    }

    /// Blender-parity Local Subdivide Faces: splits target quad/tri/ngon faces into finer grids while preserving UVs and material slots.
    pub fn mesh_subdivide_faces(&self, settings: MeshSubdivideFacesTool) -> Result<ToolReply> {
        self.0.tool("mesh_subdivide_faces", &settings)
    }

    /// Blender-parity Proportional Editing (O): transforms selected or spatially matched vertices with smooth/sphere/linear/sharp soft-selection falloff.
    pub fn mesh_proportional_transform(&self, settings: MeshProportionalTransformTool) -> Result<ToolReply> {
        self.0.tool("mesh_proportional_transform", &settings)
    }

    /// Add an object constraint, or edit an existing Child Of by constraintID. Names in the app: trackTo is Aim At, copyLocation is Match Position, copyRotation is Match Rotation, copyScale is Match Scale, childOf is Carried By, limitLocation is Limit Position. For distances, ground and linked movements use object_rule_set.
    pub fn constraint_add(&self, settings: ConstraintAddTool) -> Result<ToolReply> {
        self.0.tool("constraint_add", &settings)
    }

    /// List the constraints and rules of an object, with their settings.
    pub fn constraint_list(&self, settings: ConstraintListTool) -> Result<ToolReply> {
        self.0.tool("constraint_list", &settings)
    }

    /// Remove an Object Constraint from an object by constraint UUID.
    pub fn constraint_remove(&self, settings: ConstraintRemoveTool) -> Result<ToolReply> {
        self.0.tool("constraint_remove", &settings)
    }

    /// Apply a Blender-parity F-Curve easing preset (step, linear, easeInOut, easeIn, easeOut, overshoot) across keyframes of an animation track.
    pub fn fcurve_apply_easing(&self, settings: FcurveApplyEasingTool) -> Result<ToolReply> {
        self.0.tool("fcurve_apply_easing", &settings)
    }

    /// Set F-Curve extrapolation mode (constant, cycle, pingPong) on an animation track.
    pub fn fcurve_set_extrapolation(&self, settings: FcurveSetExtrapolationTool) -> Result<ToolReply> {
        self.0.tool("fcurve_set_extrapolation", &settings)
    }

    /// Create a smooth 3D Catmull-Rom / Bezier spline tube object with watertight Bishop frames, bevel radius, cyclic closed loop, and optional start/end taper.
    pub fn object_add_spline_curve(&self, settings: ObjectAddSplineCurveTool) -> Result<ToolReply> {
        self.0.tool("object_add_spline_curve", &settings)
    }

    /// Attach a live non-destructive Procedural Hair / Fur / Grass Strand Grooming modifier (#14) to any mesh object.
    pub fn object_add_hair_fur(&self, settings: ObjectAddHairFurTool) -> Result<ToolReply> {
        self.0.tool("object_add_hair_fur", &settings)
    }

    /// Attach a Particle Loop modifier: a ready-made loop (fountain, sparks, snow, embers, fireflies) that ignores forces, wind and obstacles. For particles that react to the scene use object_particles.
    pub fn object_add_particle_emitter(&self, settings: ObjectAddParticleEmitterTool) -> Result<ToolReply> {
        self.0.tool("object_add_particle_emitter", &settings)
    }

    /// Attach a live editable curve or Catmull-Rom spline constraint to any camera, light, or mesh object.
    pub fn constraint_add_follow_path(&self, settings: ConstraintAddFollowPathTool) -> Result<ToolReply> {
        self.0.tool("constraint_add_follow_path", &settings)
    }

    /// Apply a Blender-parity Global Sculpt Mesh Filter (smooth, inflate, sharpen, relax, surfaceNoise) respecting per-vertex masks.
    pub fn mesh_sculpt_filter(&self, settings: MeshSculptFilterTool) -> Result<ToolReply> {
        self.0.tool("mesh_sculpt_filter", &settings)
    }

    /// Apply an N-fold Radial Symmetry sculpted stroke pattern using the earlier 14 sculpt brushes (draw, smooth, grab, inflate, mask, crease, pinch, clayStrips, flatten, snakeHook, twist, elasticGrab, scrape, clothFold).
    pub fn sculpt_radial_mandala(&self, settings: SculptRadialMandalaTool) -> Result<ToolReply> {
        self.0.tool("sculpt_radial_mandala", &settings)
    }

    /// Hardware ray-trace the current scene and export Beauty, Albedo AOV, Normal AOV, Depth AOV, and an optional Composited PNG into an output directory in one call. The preset here grades files only. For the finished look of the project itself, with changeable steps, use composite_graph.
    pub fn render_aov_passes(&self, settings: RenderAovPassesTool) -> Result<ToolReply> {
        self.0.tool("render_aov_passes", &settings)
    }

    /// Apply a Post-Render Node Compositor preset or custom node chain (colorBalance, hueSaturation, glareBloom, sharpen, lensDistortion, vignette, exposureContrast) to an input PNG and write the composited PNG. It changes a file, not the project. For the finished look of the project itself, with changeable steps, use composite_graph.
    pub fn compositor_apply_graph(&self, settings: CompositorApplyGraphTool) -> Result<ToolReply> {
        self.0.tool("compositor_apply_graph", &settings)
    }

    /// Attach a V9.5 Blender-parity procedural Geometry Node graph using new V9.5 nodes (helixSpline, spikedTorus, grassyGrid) onto an object.
    pub fn geonodes_add_v95_preset(&self, settings: GeonodesAddV95PresetTool) -> Result<ToolReply> {
        self.0.tool("geonodes_add_v95_preset", &settings)
    }

    /// List MacPoly capability counts for modifiers, sculpt brushes, constraints, geometry/shader/compositor nodes, AOVs, shaders, HDRI domes, and MCP tool count.
    pub fn scene_blender_parity_report(&self) -> Result<ToolReply> {
        self.0.tool("scene_blender_parity_report", &NoFields)
    }

    /// Bake one free dynamic bone into a separate take on the script's copy. Supply partial controls or {} for existing settings or defaults.
    pub fn character_studio_bake(&self, settings: CharacterStudioBakeTool) -> Result<ToolReply> {
        self.0.tool("character_studio_bake", &settings)
    }

    /// Insert a Studio recipe or fit a body to an editable portrait on the script's scene copy.
    pub fn character_studio_add(&self, settings: CharacterStudioAddTool) -> Result<ToolReply> {
        self.0.tool("character_studio_add", &settings)
    }

    /// Edit a scene character, relight Head II skin or fit a pair of reference pictures to a Head II portrait or Iona on the script's copy. Returns before and after values.
    pub fn character_studio_edit(&self, settings: CharacterStudioEditTool) -> Result<ToolReply> {
        self.0.tool("character_studio_edit", &settings)
    }
}
