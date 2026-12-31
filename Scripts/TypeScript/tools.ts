// Written by Scripts/scripting/generate.py from Schemas/tools-v1.json. Do not edit.
import type { Json, Session, ToolReply, Vector } from "./connection.ts";

export interface RigPoseShapeTool {
  /** relax settles the pose, push makes it stronger, carry gives later keys the pose of this frame. */
  readonly action: "relax" | "push" | "carry";
  /** Frame of the pose. */
  readonly frame: number;
  /** Armature name or ID. */
  readonly skeleton: string;
  /** relax and push: 0 changes nothing. 1 is the blend of the keys around it, or as far beyond the pose. Default 0.5. */
  readonly amount?: number;
  /** Bones to work on. Default all. */
  readonly bones?: readonly string[];
  /** Animation name or ID. Default the active one. */
  readonly clip?: string;
  /** carry to frame: the last frame whose keys change. */
  readonly lastFrame?: number;
  /** Say how many keys would change and change nothing. Default false. */
  readonly preview?: boolean;
  /** carry: which later keys change. Default next_key. */
  readonly to?: "next_key" | "all_later" | "frame";
}

export interface KeySetTool {
  /** list shows the sets. key records one at a frame. save keeps an own set. remove deletes one. */
  readonly action: "list" | "key" | "save" | "remove";
  /** Bones of the armature. Default all. */
  readonly bones?: readonly string[];
  /** Animation name or ID. Default the active one. */
  readonly clip?: string;
  /** key: the frame. */
  readonly frame?: number;
  /** save: the name of the own set. A set of that name is replaced. */
  readonly name?: string;
  /** Objects that the set is about. */
  readonly objects?: readonly string[];
  /** selection, position, rotation, scale, whole_pose, face, only_keyed, or the name of an own set. save: what the new set holds. Default selection. */
  readonly set?: string;
  /** Armature name or ID, to work on bones instead of objects. */
  readonly skeleton?: string;
}

export interface MeshTurnRightSideOutTool {
  /** Mesh objects to look at. Without it, all of them. */
  readonly objects?: readonly string[];
}

export interface MatchVideoTool {
  /** The video: .mp4, .mov or .m4v, up to 1800 pictures. */
  readonly path: string;
  /** Only measure and change nothing. Default false. */
  readonly dryRun?: boolean;
  /** A place on the ground, which becomes the middle of the scene. [x, y] in pixels of the video, from its top left. */
  readonly floor?: readonly number[];
  /** Picture in which 'floor' was chosen, from 0. Default the middle one. */
  readonly floorFrame?: number;
  /** First second of the video to use. Default its start. */
  readonly from?: number;
  readonly known?: { readonly end: readonly number[]; readonly meters: number; readonly start: readonly number[]; readonly frame?: number; };
  /** Focal length in millimeters for a 36 mm wide picture, when you know it. Otherwise it is found. */
  readonly lens?: number;
  /** Last second to use. Default its end. */
  readonly to?: number;
}

export interface RigReduceBonesTool {
  /** Armature name or UUID. */
  readonly skeleton: string;
  /** MacPoly picks the bones that show the least until each group is small enough. */
  readonly limits?: readonly ({ readonly atMost: number; readonly bones: readonly string[]; })[];
  /** Only say what would happen. Default false. */
  readonly preview?: boolean;
  /** Exactly these bones go. */
  readonly remove?: readonly string[];
}

export interface CadLinkLoadTool {
  /** Local .cadlink file from MacCad. */
  readonly path: string;
}

export interface CadLinkRefreshTool {
  /** Local .cadlink file from MacCad. */
  readonly path: string;
}

export interface CadLinkFinishTool {
  /** MacCad part UUID from cad_link_status. */
  readonly id: string;
  /** sRGB [red, green, blue], each from 0 to 1. */
  readonly color?: Vector;
  /** Metallic factor from 0 to 1. */
  readonly metallic?: number;
  /** Opacity from 0 to 1. */
  readonly opacity?: number;
  /** Roughness from 0 to 1. */
  readonly roughness?: number;
}

export interface CadLinkStudioTool {
  /** Composition. Defaults to hero. */
  readonly view?: "hero" | "square" | "profile";
}

export interface CadLinkSculptTool {
  /** MacCad part UUID from cad_link_status. */
  readonly id: string;
  /** Signed millimeters along the specified axis, within ±limitMM. Zero restores the original shape. */
  readonly amountMM?: number;
  /** Lower left, lower right, upper left, upper right in mm, each within ±limitMM. */
  readonly controlsMM?: readonly [number, number, number, number];
}

export interface CadLinkReturnTool {
  /** New local file ending in .cadreturn. Existing files are protected. */
  readonly path: string;
}

export interface GeoNodesCreateForestTool {
  /** Host mesh object name or UUID. */
  readonly object: string;
  /** Requested point count, 1 to 1000000. */
  readonly count?: number;
  /** Coverage threshold from 0 to 1. */
  readonly coverage?: number;
  /** Nonnegative distribution density. */
  readonly density?: number;
  /** Minimum spacing in local meters for Poisson disk sampling. Zero disables. */
  readonly distanceMin?: number;
  /** Include vertex mask capture and repeat and simulation zones. */
  readonly growth?: boolean;
  /** Stable seed, default 421. */
  readonly seed?: number;
}

export interface GeoNodesEditFieldsTool {
  /** Host mesh object name or UUID. */
  readonly object: string;
  /** Minimum local spacing on a distribution. Zero clears the setting. */
  readonly distanceMin?: number;
  /** Optional stable group ID, otherwise the root interface. */
  readonly group?: string;
  /** Display name for the socket. Links keep the original ID. */
  readonly label?: string;
  /** Bypass or enable the geometry node. */
  readonly muted?: boolean;
  /** Geometry node name or UUID. Defaults to the first distribution node. */
  readonly node?: string;
  /** Complete GeometryFieldProgram JSON, as returned by geo_nodes_spreadsheet. */
  readonly programJSON?: string;
  /** Stable socket ID to update. */
  readonly socket?: string;
  /** Typed socket value. Number, boolean, XYZ array or RGBA array. */
  readonly value?: unknown;
}

export interface GeoNodesSpreadsheetTool {
  /** Host mesh object name or UUID. */
  readonly object: string;
  /** Earlier compatible field checkpoint. */
  readonly checkpointJSON?: string;
  /** Domain, default face. */
  readonly domain?: "vertex" | "edge" | "face" | "corner" | "point" | "instance";
  /** Nonnegative frame for active clip inputs and simulation, default zero. */
  readonly frame?: number;
  /** Include a resumable checkpoint for the field domain. */
  readonly includeCheckpoint?: boolean;
  /** Page size, 1 through 256. */
  readonly limit?: number;
  /** Geometry node name or UUID. Defaults to the first distribution node. */
  readonly node?: string;
  /** Nonnegative row offset. */
  readonly offset?: number;
  /** Optional decimal UInt64 to inspect a single element. */
  readonly stableID?: string;
}

export interface GeoNodesRealizeTool {
  /** Host mesh object name or UUID. */
  readonly object: string;
  /** Number to realize, default all remaining. Zero keeps all shared. */
  readonly count?: number;
  /** Levels to realize, 0 through 16384. Omit for all. Zero preserves nesting. */
  readonly depth?: number;
  /** First placement index, default zero. */
  readonly start?: number;
}

export interface GeoNodesCatalogTool {
  /** Words that the node's name, purpose or group must contain. */
  readonly search?: string;
}

export interface GeoNodesGetTool {
  /** Mesh object name or UUID. */
  readonly object: string;
}

export interface GeoNodesApplyStarterTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Starter graph */
  readonly starter: "vine" | "fence" | "scatterAvoiding" | "building" | "radial";
  /** Also remove keys and drivers of values that this edit takes away. Without it such an edit is refused. */
  readonly removeKeys?: boolean;
  /** Curve to follow or object to avoid, by name or UUID. By default the object's own curve, or the first match in the scene. */
  readonly source?: string;
}

export interface GeoNodesEditGraphTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Up to 256 steps. Name nodes by name or UUID. {do:add, kind, name?, settings?} where kind group also needs group, {do:remove, node}, {do:set, node, settings}, {do:mute, node, muted}, {do:forEach, node, part, name?, placed?, settings?} runs a group node once for every copy, face, piece, or stored value called name; part null runs it once. Its settings map a group setting to {from:number|count|random|stored|width|height|depth|place|turn, name?, low?, high?, seed?}, and placed sets results built at the origin onto each face. {do:addForEach} adds such a group before the result. {do:connect, from, fromSocket?, to, toSocket?}, {do:disconnect, to, toSocket?}, {do:showOnObject, node, setting?|fieldSocket?|lookup?, name?, minimum?, maximum?, heading?}, {do:hideFromObject, input}, {do:editInput, input, name?, minimum?, maximum?, heading?} where a null limit or heading removes it. Inputs with the same heading are shown together. Settings are numbers, booleans, text, or [x,y,z]. Object, curve and collection settings take a name or UUID. */
  readonly steps: readonly Json[];
  /** Also remove keys and drivers of values that this edit takes away. Without it such an edit is refused. */
  readonly removeKeys?: boolean;
}

export interface GeoNodesSetInputsTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Input ID or name to value. A color input also takes the name of a palette color and follows it from then on. Null returns to the default. */
  readonly values: Json;
}

export interface GeoNodesShareTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Also remove keys and drivers of values that this edit takes away. Without it such an edit is refused. */
  readonly removeKeys?: boolean;
  /** Names or UUIDs. Leave out to update every object that already uses this graph. */
  readonly targets?: readonly string[];
}

export interface GeoNodesKeyInputTool {
  /** Frame of the clip. */
  readonly frame: number;
  /** Input ID or name. */
  readonly input: string;
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Animation clip name or UUID. By default the active clip. */
  readonly clip?: string;
  /** Number, boolean, [x,y,z] or [r,g,b,a]. By default the current value. */
  readonly value?: unknown;
}

export interface GeoGroupGetTool {
  /** Group name or UUID, from geo_group_list. */
  readonly group: string;
}

export interface GeoGroupCreateTool {
  /** Name of the group. */
  readonly name: string;
  /** The nodes to put in the group. The input and output of the graph stay outside. */
  readonly nodes: readonly string[];
  /** Mesh object name or UUID. */
  readonly object: string;
}

export interface GeoGroupEditTool {
  /** Group name or UUID, from geo_group_list. */
  readonly group: string;
  /** New name for the group. */
  readonly name?: string;
  /** Also remove keys and drivers of settings that this edit takes away. Without it such an edit is refused. */
  readonly removeKeys?: boolean;
  /** Up to 256 steps on the nodes inside, as in geo_nodes_edit_graph. There showOnObject offers a setting on the group, and editInput and hideFromObject change it. Also {do:setDefault, input, value}, {do:addPort, side:in|out, name, type:geometry|points|curve}, {do:renamePort, side, port, name} and {do:removePort, side, port}. */
  readonly steps?: readonly Json[];
}

export interface GeoGroupUseTool {
  /** Group name or UUID, from geo_group_list. */
  readonly group: string;
  /** The objects that get the group. */
  readonly objects: readonly string[];
  /** through sends what the object shows through the group, add shows both, replace shows only the group. By default through when geometry goes in, otherwise add, or replace on a plain curve. */
  readonly placement?: "through" | "add" | "replace";
  /** Setting ID or name to value, the same for every object listed. */
  readonly values?: Json;
}

export interface GeoGroupUngroupTool {
  /** Name or UUID of the group's node in the graph. */
  readonly node: string;
  /** Mesh object name or UUID. */
  readonly object: string;
}

export interface DrawPieceTool {
  /** rope, vine, wooden fence, or a group from geo_group_list that takes one curve. */
  readonly piece: string;
  /** 2 to 1000 places in order. Each moves to the nearest surface, and so does the line between them. */
  readonly points: readonly Vector[];
  /** 0 goes through the places closely (default 0.2), 1 draws long, quiet bends. */
  readonly calm?: number;
  /** Triangle budget. Parts get simpler to stay below it, and the answer says when that is not enough. */
  readonly maxTriangles?: number;
  /** Name of the new object. Default: the name of the piece. */
  readonly name?: string;
  /** Objects to draw on. Default: everything visible. Name the ground for a fence beside a wall. */
  readonly on?: readonly string[];
  /** 1 is the real size (default), 2 is twice as large in every part. */
  readonly size?: number;
  /** Setting ID or name of the group to value, such as {"leafSize": 0.2}. */
  readonly values?: Json;
}

export interface BuildingAddTool {
  /** Share of the upper windows with a balcony, 0 to 1. By default 0.3. */
  readonly balconies?: number;
  /** Depth in meters. By default 8. */
  readonly depth?: number;
  /** Color of the front door, [r,g,b,a] from 0 to 1. By default [0.02, 0.12, 0.1, 1]. */
  readonly doorColor?: readonly [number, number, number, number];
  /** Number of floors. By default 5. */
  readonly floors?: number;
  /** Windows in a row on the front and back. By default 5. */
  readonly front?: number;
  /** Color of windows without light, [r,g,b,a] from 0 to 1. By default [0.03, 0.055, 0.09, 1]. */
  readonly glassColor?: readonly [number, number, number, number];
  /** Color of the ground floor, [r,g,b,a] from 0 to 1. By default [0.33, 0.29, 0.23, 1]. */
  readonly groundColor?: readonly [number, number, number, number];
  /** Height of one floor in meters. By default 3.2. */
  readonly height?: number;
  /** Share of the windows that are lit, 0 to 1. By default 0.35. */
  readonly lights?: number;
  /** Color of lit windows, [r,g,b,a] from 0 to 1. By default [1, 0.62, 0.2, 1]. */
  readonly litColor?: readonly [number, number, number, number];
  /** Name of the new object. By default Building. */
  readonly name?: string;
  /** Panes of glass side by side in a window. By default 2. */
  readonly panesAcross?: number;
  /** Panes of glass above each other in a window. By default 1. */
  readonly panesDown?: number;
  /** Where the middle of its ground floor stands, [x,y,z] in meters. By default the origin. */
  readonly position?: Vector;
  /** Color of the roof, [r,g,b,a] from 0 to 1. By default [0.07, 0.07, 0.08, 1]. */
  readonly roofColor?: readonly [number, number, number, number];
  /** Another number puts balconies and lights elsewhere. By default 4. */
  readonly seed?: number;
  /** Windows in a row on each side. By default 3. */
  readonly side?: number;
  /** True makes flat windows and plain balconies, about 1,000 triangles for the whole building instead of 12,000. For games and buildings far away. By default false. */
  readonly simple?: boolean;
  /** Color of frames, ledges and balcony floors, [r,g,b,a] from 0 to 1. By default [0.75, 0.7, 0.6, 1]. */
  readonly trimColor?: readonly [number, number, number, number];
  /** Color of the walls, [r,g,b,a] from 0 to 1. By default [0.5, 0.21, 0.12, 1]. */
  readonly wallColor?: readonly [number, number, number, number];
  /** Width of the front in meters. By default 12. */
  readonly width?: number;
  /** Height of a window in meters. By default 1.7. */
  readonly windowHeight?: number;
  /** Width of a window in meters. By default 1.2. */
  readonly windowWidth?: number;
}

export interface MeshGroomTool {
  /** Operation */
  readonly action: "empty" | "bind" | "append" | "plant" | "inspect" | "stroke" | "configure" | "rebind" | "remove";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** 0 open. Up to 1 plaits the hairs of each guide into three strands. Use 6 or more children and few long guides. */
  readonly braid?: number;
  /** What the stroke does. comb lays hair along the stroke, grab pulls only what is under it, slide moves roots, pinch gathers, puff raises. Hair keeps its length unless you grow or trim it. */
  readonly brush?: "comb" | "grab" | "slide" | "pinch" | "puff" | "smooth" | "grow" | "trim" | "density" | "radius";
  /** Interpolated children per guide, 0 to 16. */
  readonly children?: number;
  /** Child attraction to parent tips, 0 to 1. */
  readonly clump?: number;
  /** Guide count, 1 to 100000. */
  readonly count?: number;
  /** 0 straight to 1 ringlets. For empty, bind and configure, and always adjustable later. */
  readonly curl?: number;
  /** 0 smooth to 1 wild single hairs. */
  readonly frizz?: number;
  /** Do the opposite: spread, lay flat, thin out, shorten or comb against the stroke. */
  readonly invert?: boolean;
  /** Initial guide length. */
  readonly length?: number;
  /** Zero-based emitter material slot. */
  readonly materialSlot?: number;
  /** Maximum local projection distance. Required for rebind and plant. */
  readonly maxDistance?: number;
  /** Ordered world-space stroke samples or root locations for plant. */
  readonly points?: readonly Vector[];
  /** One pressure per point. */
  readonly pressures?: readonly number[];
  /** Brush radius. */
  readonly radius?: number;
  /** Initial strand radius. */
  readonly rootRadius?: number;
  /** Distribution seed. */
  readonly seed?: number;
  /** Segments per guide, 1 to 32. */
  readonly segments?: number;
  /** Brush strength from 0 to 1. */
  readonly strength?: number;
  /** Mirror dabs on local X. */
  readonly symmetryX?: boolean;
}

export interface MeshMultiresTool {
  /** Operation */
  readonly action: "create" | "subdivide" | "switch" | "reshape" | "reproject" | "inspect" | "remove";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Level to edit. */
  readonly level?: number;
  /** Subdivision levels to initialize. */
  readonly levels?: number;
  /** Local-space mesh providing new positions or a replacement cage. */
  readonly target?: string;
  /** Maximum reprojection distance. */
  readonly tolerance?: number;
}

export interface CurveDrawTool {
  /** World positions in drawing order, at least 2 (1 when continuing). */
  readonly points: readonly Vector[];
  /** Close the curve. Default false. */
  readonly closed?: boolean;
  /** End to continue. Default end. */
  readonly continueEnd?: "start" | "end";
  /** Curve object to continue instead of making a new one. */
  readonly continueObject?: string;
  /** Freehand: sharper turns stay corners. Default 45. */
  readonly cornerDegrees?: number;
  /** Points mode. Default smooth. */
  readonly handles?: "smooth" | "straight";
  /** Material name or UUID for the new object. */
  readonly material?: string;
  /** Default points. */
  readonly mode?: "points" | "freehand";
  /** Name of the new object. */
  readonly name?: string;
  /** Thickness factor for each position, for example pen pressure. Above 0. */
  readonly pressures?: readonly number[];
  /** Curve object whose shape is swept. The tube follows later edits of it. */
  readonly profileObject?: string;
  /** Leave profilePoints open, for a ribbon. Default false. */
  readonly profileOpen?: boolean;
  /** Own profile as [x,y] corners. 1 is the tube radius, x points right and y up along the curve. */
  readonly profilePoints?: readonly (readonly number[])[];
  /** Size of the profile. For profileObject the default keeps its real size, otherwise 1. */
  readonly profileScale?: number;
  /** Tube radius in meters. Default 0.05. Not used when continuing. */
  readonly radius?: number;
  /** Samples per segment, 1 to 128. Default 12. */
  readonly resolution?: number;
  /** Ready-made profile. round is the plain tube. */
  readonly shape?: "round" | "square" | "rounded" | "triangle" | "hexagon" | "halfRound" | "ribbon" | "channel" | "beam" | "star";
  /** Sides of a round tube, 3 to 128. Default 12. */
  readonly sides?: number;
  /** Freehand: largest distance from the stroke in meters. Default 0.01. */
  readonly tolerance?: number;
}

export interface CurveEditTool {
  /** Operation */
  readonly action: "inspect" | "move" | "rotate" | "scale" | "set" | "extrude" | "insert" | "delete" | "split" | "join" | "close" | "open" | "reverse" | "handles" | "radius" | "tilt" | "profile" | "taper" | "type" | "follow";
  /** Curve object name or UUID. For follow, the text object. */
  readonly object: string;
  /** insert: place along the segment between 0 and 1. Default 0.5. */
  readonly at?: number;
  /** rotate: world axis. */
  readonly axis?: Vector;
  /** type: kind of curve. */
  readonly basis?: "poly" | "bezier" | "nurbs";
  /** rotate and tilt: angle. */
  readonly degrees?: number;
  /** join: end of this curve. Default end. */
  readonly end?: "start" | "end";
  /** scale and radius: factor. */
  readonly factor?: number;
  /** handles: type. */
  readonly handle?: "free" | "aligned" | "smooth" | "straight";
  /** set: world position of the handle before the point. */
  readonly incoming?: Vector;
  /** move and extrude: world offset in meters. */
  readonly offset?: Vector;
  /** join: end of the other curve. Default start. */
  readonly otherEnd?: "start" | "end";
  /** join: the other curve object, which is removed. follow: the curve to run along; leave out to unlink and keep the shape. */
  readonly otherObject?: string;
  /** set: world position of the handle after the point. */
  readonly outgoing?: Vector;
  /** What moves with move, rotate, scale and handles. Default point, which takes its handles along. */
  readonly part?: "point" | "incoming" | "outgoing";
  /** rotate and scale: world position. Default the middle of the chosen points. */
  readonly pivot?: Vector;
  /** Points to act on. Default all, except for extrude, delete, set and split. */
  readonly points?: readonly number[];
  /** set: world position of the point. */
  readonly position?: Vector;
  /** Curve object whose shape is swept. The tube follows later edits of it. */
  readonly profileObject?: string;
  /** Leave profilePoints open, for a ribbon. Default false. */
  readonly profileOpen?: boolean;
  /** Own profile as [x,y] corners. 1 is the tube radius, x points right and y up along the curve. */
  readonly profilePoints?: readonly (readonly number[])[];
  /** Size of the profile. For profileObject the default keeps its real size, otherwise 1. */
  readonly profileScale?: number;
  /** scale: factors for the world axes, instead of factor. */
  readonly scale?: Vector;
  /** insert: the segment that starts at this point. */
  readonly segment?: number;
  /** Ready-made profile. round is the plain tube. */
  readonly shape?: "round" | "square" | "rounded" | "triangle" | "hexagon" | "halfRound" | "ribbon" | "channel" | "beam" | "star";
  /** move, rotate and scale: neighbours within this distance in meters follow with a smooth falloff. */
  readonly softRadius?: number;
  /** taper: thickness factor at the end. */
  readonly taperEnd?: number;
  /** taper: thickness factor at the start. */
  readonly taperStart?: number;
  /** set: thickness factor of the point, above 0. */
  readonly thickness?: number;
  /** set: tilt of the point. */
  readonly tiltDegrees?: number;
  /** taper: radius of the whole tube in meters. */
  readonly tubeRadius?: number;
}

export interface ObjectWearTool {
  /** Operation */
  readonly action: "apply" | "remove" | "inspect";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Show dirt in enclosed places. */
  readonly dirt?: boolean;
  /** Opacity of dirt, 0 to 1. */
  readonly dirtAmount?: number;
  /** 0 is even, 1 is blotchy. */
  readonly dirtBreakup?: number;
  /** Linear RGB of dirt. */
  readonly dirtColor?: Vector;
  /** Reach of dirt in meters, before the object's scale. */
  readonly dirtWidth?: number;
  /** Streaks that run down from ledges and round tops, 0 to 1. They take the dirt's color when dirt is on. 0 turns them off. */
  readonly drips?: number;
  /** Dust that settles on top where nothing is above it, 0 to 1. 0 turns it off. */
  readonly dust?: number;
  /** Opacity of worn edges, 0 to 1. */
  readonly edgeAmount?: number;
  /** 0 is an even band, 1 leaves scattered chips. */
  readonly edgeBreakup?: number;
  /** Linear RGB of worn edges. */
  readonly edgeColor?: Vector;
  /** Reach of worn edges in meters, before the object's scale. */
  readonly edgeWidth?: number;
  /** Show worn edges. */
  readonly edges?: boolean;
  /** Finger-size marks that dull the shine, 0 to 1. 0 turns them off. */
  readonly fingerprints?: number;
  /** Also apply to or remove from the other unlocked objects with the same original material. Default false. */
  readonly includeSharing?: boolean;
  /** Starting point. Widths follow the object's size. */
  readonly preset?: "paintedMetal" | "bareMetal" | "wood" | "stone" | "plastic";
  /** Width and height of each image: 256, 512, 1024, 2048 or 4096. */
  readonly resolution?: number;
  /** Variation, 0 to 4294967295. */
  readonly seed?: number;
  /** Allow a new UV layout when the object has none that works. Default false. */
  readonly unwrap?: boolean;
  /** Water that pools on top first, then covers everything rain can reach, 0 to 1. 0 turns it off. */
  readonly wetness?: number;
  /** Metalness of worn edges, 0 to 1. */
  readonly wornMetalness?: number;
  /** Roughness of worn edges, 0 to 1. */
  readonly wornRoughness?: number;
}

export interface MakeRealisticTool {
  /** Parts to leave out: grain in the color, relief, uneven shine, light inside skin and leaves, or worn edges, which up to 24 shapes get. Default none. */
  readonly leaveOut?: readonly ("grain" | "relief" | "shine" | "inside" | "edges")[];
  /** Objects to improve. Leave it out for the whole scene. Materials shared with other objects are copied first. */
  readonly objects?: readonly string[];
  /** Only report what would change. Default false. */
  readonly preview?: boolean;
  /** One surface for everything, instead of what the names say. */
  readonly surface?: "oak-natural" | "oak-planks-worn" | "walnut" | "pine-knotty" | "cherry" | "maple" | "mahogany" | "ebony" | "teak-deck" | "barn-wood" | "bark-oak" | "bark-pine" | "bark-birch" | "leaf-green" | "leaf-autumn" | "fallen-leaves" | "moss" | "grass-short" | "soil" | "mud-cracked" | "sand-beach" | "sand-rippled" | "snow" | "marble-white" | "marble-black" | "marble-green" | "granite-gray" | "terrazzo" | "travertine" | "limestone" | "sandstone" | "slate" | "granite-rough" | "cobblestone" | "pebbles" | "gravel" | "brick-red" | "brick-old" | "brick-whitewashed" | "tile-subway" | "tile-zellige" | "tile-terracotta" | "plaster-smooth" | "plaster-venetian" | "plaster-old" | "stucco" | "concrete-smooth" | "concrete-rough" | "asphalt" | "paint-wall" | "paint-peeling" | "paint-rusted" | "car-paint-red" | "car-paint-blue" | "lacquer-black" | "steel-brushed" | "steel-galvanized" | "chrome" | "iron-cast" | "iron-rusty" | "aluminum-blasted" | "titanium" | "gold-polished" | "silver-worn" | "brass-satin" | "copper-hammered" | "copper-verdigris" | "linen" | "denim" | "tweed" | "burlap" | "silk" | "wool-knit" | "velvet" | "suede" | "leather-brown" | "leather-black" | "leather-old" | "porcelain" | "celadon" | "stoneware" | "plastic-gloss" | "plastic-textured" | "rubber" | "carbon-fiber" | "glass-clear" | "glass-frosted" | "glass-reeded" | "glass-bottle" | "water-calm" | "water-sea" | "ice" | "honey" | "honey-creamy" | "syrup" | "caramel" | "wax" | "skin-light" | "skin-tan" | "skin-dark" | "paper" | "cardboard" | "cork";
  /** Optional weather for the whole scene. Leave out to keep the existing weather. */
  readonly weather?: "rain" | "snow";
}

export interface MaterialRealSizeTool {
  /** Operation */
  readonly action: "set" | "remove" | "inspect";
  /** Material name or UUID. */
  readonly material: string;
  /** Bricks in one row of the picture, for rows, 1 to 4000. */
  readonly along?: number;
  /** Boards across the picture for boards, or rows up the picture for rows, 1 to 4000. Rows need an even number. */
  readonly count?: number;
  /** Run the pattern along the longer side of the object, for wood. */
  readonly followsLength?: boolean;
  /** Width in meters that one picture covers, 0.0001 to 1000. 1 when a material gets its first real size. */
  readonly meters?: number;
  /** Lay the pictures by the UV map at their real size, for characters and other shapes that bend. */
  readonly movesWithShape?: boolean;
  /** How repeats are hidden. repeat lines pictures up, for weaves and grids. scatter blends patches from random places, for stone, soil and rust. boards lays count boards side by side. rows lays rows of bricks. */
  readonly spread?: "repeat" | "scatter" | "boards" | "rows";
  /** Turn of the pattern in degrees, clockwise, -360 to 360. */
  readonly turn?: number;
  /** Width in meters that the whole UV map covers, 0.0001 to 1000. Turns movesWithShape on. */
  readonly uvMeters?: number;
}

export interface MaterialVaryCopiesTool {
  /** Operation */
  readonly action: "set" | "remove" | "inspect";
  /** The materials to change or look at. */
  readonly materials: readonly string[];
  /** Show another part of the pictures or of the pattern on each copy. Needs an opaque material with pictures that repeat. */
  readonly shift?: boolean;
  /** How far copies differ in roughness, 0 to 1. 0.35 is gentle. */
  readonly shine?: number;
  /** How far copies differ in brightness, and a little in warmth, 0 to 1. 0.35 is gentle. */
  readonly tone?: number;
}

export interface MaterialReliefTool {
  /** Leave out to check every material with bumps. Required with turn. */
  readonly materials?: readonly string[];
  /** Turn the bumps of these materials around, whatever their pictures show. */
  readonly turn?: boolean;
}

export interface MaterialAnimeTool {
  /** Operation */
  readonly action: "set" | "remove" | "inspect";
  /** The color is multiplied by this in the deepest places. Linear red, green and blue, 0 to 1. */
  readonly accentColor?: readonly number[];
  /** Where the shadow turns into the deeper accent. Used with three tones. From -1.0 to 1.0. */
  readonly accentEdge?: number;
  /** With figures and set: start afresh on parts that are drawn already. */
  readonly again?: boolean;
  /** A sun or lamp behind the figure gives the rim its own color, side and strength. Off, the rim takes the color of the main light. */
  readonly backLight?: boolean;
  /** Draw a line where this material meets another one on the same object. Both materials have to allow it. */
  readonly borders?: boolean;
  /** Warm light from the ground on the shadow side. From 0.0 to 1.0. */
  readonly bounce?: number;
  /** Shades the part as one smooth egg, so that a nose or cheek throws no hard shadow. For faces. From 0.0 to 1.0. */
  readonly calm?: number;
  /** Soft dark where parts meet or one lies over another, such as under a chin or a tier of cloth. Above 1 it gathers in narrow grooves and goes on to the accent color there, as between strands of hair. From 0.0 to 2.0. */
  readonly contact?: number;
  /** How far the soft shade reaches, in meters. From 0.001 to 10.0. */
  readonly contactSize?: number;
  /** Lines get thinner beyond this distance from the camera in meters. 0 keeps them the same. From 0.0 to 1000.0. */
  readonly fade?: number;
  /** Draw whole characters in place of materials. Everything that is parented to them, moves with their bones or is attached to a bone comes along, and skin, eyes, hair, clothes, leather, wood and metal each get the preset that fits. Clear glass stays clear, and parts that are drawn already keep their settings. */
  readonly figures?: readonly string[];
  /** Narrow, pointed shadows where cloth folds inward. From 0.0 to 1.0. */
  readonly foldShade?: number;
  /** How wide a fold is, in meters. Wider values find broad folds, small ones find fine pleats. From 0.001 to 10.0. */
  readonly foldSize?: number;
  /** How easily folds and creases get a line. 0 draws none. From 0.0 to 1.0. */
  readonly folds?: number;
  /** How firmly lines hold where something lies on this surface or hangs over it, such as hair, brows and mouth on a face. Keeps a face readable when the figure is small. From 0.0 to 1.0. */
  readonly frame?: number;
  /** Makes the drawn color brighter than its paint, for lamp panes, embers and magic. With bloom switched on, a halo spreads around it. From 0.0 to 4.0. */
  readonly glow?: number;
  /** A quiet change of brightness inside each tone. 0 keeps every tone flat. From 0.0 to 1.0. */
  readonly gradient?: number;
  /** Blend tones like painted washes, with richer shadows, broken highlights and warm lines that taper toward the light. */
  readonly illustrated?: boolean;
  /** The color of the lines. Linear red, green and blue, 0 to 1. */
  readonly inkColor?: readonly number[];
  /** Thickness of lines inside the shape, compared with the outer one. From 0.0 to 1.0. */
  readonly innerLine?: number;
  /** 0 draws lines in ink, 1 in a darker shade of the surface they lie on. The outer line takes only a hint of it. From 0.0 to 1.0. */
  readonly innerTint?: number;
  /** How strongly lamps color the surface. 1 is quiet, 3 a warm glow. From 0.0 to 4.0. */
  readonly lampLight?: number;
  /** Thickness of the outer ink line. 0 draws no lines. From 0.0 to 4.0. */
  readonly line?: number;
  /** The materials to change or look at. */
  readonly materials?: readonly string[];
  /** How far shadows deepen the color they fall on: blue hair gets a deeper blue, red hair a deeper red. The shadow and accent colors tint them on top. 0 uses only those two, and tools start there when they set one of them. From 0.0 to 1.0. */
  readonly ownHue?: number;
  /** A quiet, uneven pigment as on paper. From 0.0 to 1.0. */
  readonly paper?: number;
  /** Start from the settings for this kind of surface. face is skin that stays calm, without a shadow from the nose. leather and wood start with lighter worn edges and darker creases, stone with flecks. flat shows the plain color without lines, for clouds, glow and painted highlights. */
  readonly preset?: "cloth" | "skin" | "face" | "eyes" | "hair" | "leather" | "wood" | "metal" | "scenery" | "stone" | "flat";
  /** How strongly the shadows of other shapes fall on this one. From 0.0 to 1.0. */
  readonly receivedShadow?: number;
  /** A bright edge on the side away from the main light. From 0.0 to 1.0. */
  readonly rim?: number;
  /** How far the rim light reaches in. From 0.0 to 1.0. */
  readonly rimWidth?: number;
  /** Large flat faces of a low-poly shape take shadow as one round shape instead of tile by tile. Steep and sharp edges stay hard, and the model itself stays as it is. */
  readonly roundFaces?: boolean;
  /** Draw an inner line along every edge that is marked as a seam. */
  readonly seamLines?: boolean;
  /** The color is multiplied by this in the shadow. Linear red, green and blue, 0 to 1. */
  readonly shadowColor?: readonly number[];
  /** Where light turns into shadow. Higher values give more shadow. From -1.0 to 1.0. */
  readonly shadowEdge?: number;
  /** Draw an inner line along every edge that is marked as sharp. */
  readonly sharpLines?: boolean;
  /** Stepped shine: spot for leather and lacquer, band for hair, metal for brass and steel. */
  readonly shine?: "none" | "spot" | "band" | "metal";
  /** How large the spot or how wide the band is. From 0.0 to 1.0. */
  readonly shineSize?: number;
  /** How bright the stepped shine is. From 0.0 to 1.0. */
  readonly shineStrength?: number;
  /** 0 is a crisp edge between tones, 1 a wide blend. From 0.0 to 1.0. */
  readonly softness?: number;
  /** Darker and lighter flecks as in stone, bark and rough plaster. From 0.0 to 1.0. */
  readonly speckle?: number;
  /** How large one fleck is, in meters. From 0.0001 to 10.0. */
  readonly speckleSize?: number;
  /** 1 shows the plain color, 2 adds a shadow tone, 3 adds a deeper accent. */
  readonly tones?: number;
  /** Lighter, worn places along edges and ridges, found from the shape and broken up like brushwork. For leather, wood and painted things. 0 shows none. From 0.0 to 1.0. */
  readonly wear?: number;
  /** How wide the worn edge is, in meters. From 0.0001 to 10.0. */
  readonly wearSize?: number;
}

export interface MaterialNodesCatalogTool {
  /** Words that the node's name, purpose or group must contain. */
  readonly search?: string;
}

export interface MaterialNodesGetTool {
  /** Material name or UUID. */
  readonly material: string;
}

export interface MaterialNodesSetTool {
  /** Material name or UUID. */
  readonly material: string;
  /** Up to 512 of {id, kind, name?} plus settings by key, image (name or UUID) and wrap (repeat, clampToEdge, mirroredRepeat) for imageTexture, ramp [{position, color}] for colorRamp, curves {all, red, green, blue: [[x, y]]} for colorCurves, position [x, y] on the canvas. Colors are linear. One node has the kind principledOutput. */
  readonly nodes: readonly Json[];
  /** Mesh object whose real shape the patterns follow, by name or UUID. Empty text follows the flat UV map. By default as before. */
  readonly followObject?: string;
  /** Connections as {from: "id.Socket", to: "id.Socket"}. */
  readonly links?: readonly Json[];
  /** Width and height of each image: 256, 512, 1024, 2048 or 4096. By default as before, or 1024. */
  readonly resolution?: number;
  /** Allow a new UV map on the followed object when it has none that works. Default false. */
  readonly unwrap?: boolean;
}

export interface MaterialNodesEditTool {
  /** Material name or UUID. */
  readonly material: string;
  /** Mesh object whose real shape the patterns follow, by name or UUID. Empty text follows the flat UV map. By default as before. */
  readonly followObject?: string;
  /** Width and height of each image: 256, 512, 1024, 2048 or 4096. By default as before, or 1024. */
  readonly resolution?: number;
  /** Up to 512 steps. Name nodes by name, UUID, or the id given in an earlier add. {do:add, id?, kind, name?, ...}, {do:set, node, name?, ...}, {do:remove, node}, {do:connect, from, to}, {do:disconnect, to}. from and to are "node.Socket". add and set take settings by key, image (name or UUID) and wrap (repeat, clampToEdge, mirroredRepeat) for imageTexture, ramp [{position, color}] for colorRamp, curves {all, red, green, blue: [[x, y]]} for colorCurves, position [x, y] on the canvas. Colors are linear. */
  readonly steps?: readonly Json[];
  /** Allow a new UV map on the followed object when it has none that works. Default false. */
  readonly unwrap?: boolean;
}

export interface MaterialNodesApplyReadyTool {
  /** Material name or UUID. */
  readonly material: string;
  /** Ready material */
  readonly ready: "marble" | "oak" | "bricks" | "tiles" | "concrete" | "rust" | "hammeredCopper" | "leather" | "fabric" | "lava" | "ice" | "camouflage" | "rippleEnamel" | "lapisMosaic";
  /** Mesh object whose real shape the patterns follow, by name or UUID. Empty text follows the flat UV map. By default as before. */
  readonly followObject?: string;
  /** Width and height of each image: 256, 512, 1024, 2048 or 4096. By default as before, or 1024. */
  readonly resolution?: number;
  /** Allow a new UV map on the followed object when it has none that works. Default false. */
  readonly unwrap?: boolean;
}

export interface MaterialNodesUpdateTool {
  /** Material name or UUID. */
  readonly material: string;
  /** Allow a new UV map on the followed object when it has none that works. Default false. */
  readonly unwrap?: boolean;
}

export interface MaterialNodesRemoveTool {
  /** Material name or UUID. */
  readonly material: string;
}

export interface ObjectPaintTool {
  /** Operation */
  readonly action: "inspect" | "setup" | "stroke" | "fill" | "gradient" | "add_layer" | "change_layer" | "duplicate_layer" | "move_layer" | "merge_down" | "remove_layer" | "clear_layer" | "mask" | "bump" | "flatten" | "remove";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Tip angle in degrees. */
  readonly angle?: number;
  /** Layer blending */
  readonly blend?: "normal" | "multiply" | "screen" | "overlay" | "add" | "subtract" | "color";
  /** Passing a place again in the same stroke adds paint. Default false. */
  readonly buildUp?: boolean;
  /** How strongly painted height shows, 0 to 0.2. */
  readonly bump?: number;
  /** Canvas place that clone copies from. */
  readonly cloneFrom?: readonly number[];
  /** sRGB color, each 0 to 1. */
  readonly color?: Vector;
  /** sRGB color at the end of a gradient. Without it the gradient fades out. */
  readonly endColor?: Vector;
  /** Faces for region faces, named on the shape as it is edited. Everything that sculpt levels and modifiers make of them is painted. */
  readonly faces?: readonly number[];
  /** Turn the tip along the stroke. */
  readonly followStroke?: boolean;
  /** 0 to 1. */
  readonly hardness?: number;
  /** 0 to 1. 0.5 is level. */
  readonly height?: number;
  /** Layer name or UUID. Default is the top layer. */
  readonly layer?: string;
  /** Mask change for the mask action */
  readonly mask?: "reveal" | "hide" | "invert" | "remove";
  /** Paint the layer's mask with this value instead of the channels. 0 hides, 1 shows. */
  readonly maskValue?: number;
  /** 0 to 1. */
  readonly metalness?: number;
  /** Also paint the other side across the object's X axis. */
  readonly mirror?: boolean;
  /** New layer name, for add_layer and change_layer. */
  readonly name?: string;
  /** Layer opacity, 0 to 1. */
  readonly opacity?: number;
  /** Project image to use as color. */
  readonly picture?: string;
  /** Places on the canvas from 0 at the left and top to 1 at the right and bottom. A stroke takes 1 to 4096, a gradient takes 2, and island or similar fills take 1. */
  readonly points?: readonly (readonly number[])[];
  /** Place for move_layer, counted from 0 at the bottom. */
  readonly position?: number;
  /** Light pressure paints narrower. Default true. */
  readonly pressureSize?: boolean;
  /** Light pressure paints fainter. Default false. */
  readonly pressureStrength?: boolean;
  /** Round gradient. */
  readonly radial?: boolean;
  /** Brush radius in meters. Default is a twentieth of the object's size. */
  readonly radius?: number;
  /** Turn every dab at random. */
  readonly randomAngle?: boolean;
  /** Part for fill and gradient. Default object, or faces when faces are given. */
  readonly region?: "object" | "faces" | "island" | "similar";
  /** 0 to 1. */
  readonly roughness?: number;
  /** How far dabs stray as a share of the brush width. */
  readonly scatter?: number;
  /** Variation of scatter and random turns. */
  readonly seed?: number;
  /** For setup: one image for each UV square (UDIM). Fixed once there are paint layers. */
  readonly separateTiles?: boolean;
  /** Side of new maps: 256, 512, 1024, 2048 or 4096. Materials with images keep their size. Fixed once there are paint layers. */
  readonly size?: number;
  /** Material slot. Default 0. */
  readonly slot?: number;
  /** Distance between dabs as a share of the brush width. */
  readonly spacing?: number;
  /** Project image placed over the canvas and painted through. */
  readonly stencil?: string;
  /** Degrees. */
  readonly stencilAngle?: number;
  /** Center of the stencil on the canvas. Default 0.5, 0.5. */
  readonly stencilCenter?: readonly number[];
  /** Width of the stencil as a share of the canvas. Default 1. */
  readonly stencilWidth?: number;
  /** 0 to 1. Default 1. */
  readonly strength?: number;
  /** round, square, chalk, bristle, sponge, speckle, splatter, scratches, or a project image by name or UUID. */
  readonly tip?: string;
  /** Color difference for region similar, 0 to 1. Default 0.1. */
  readonly tolerance?: number;
  /** For stroke. Default paint. */
  readonly tool?: "paint" | "erase" | "smear" | "blur" | "clone";
  /** For setup: give the object a new UV layout first. */
  readonly unwrap?: boolean;
  /** Direction the canvas looks from. Default front. camera uses the active camera. */
  readonly view?: "front" | "back" | "left" | "right" | "top" | "bottom" | "camera";
  /** For change_layer. */
  readonly visible?: boolean;
}

export interface MeshFaceSetsTool {
  /** Operation */
  readonly action: "list" | "fromMask" | "fromParts" | "fromUVs" | "fromSharpEdges" | "fromMaterials" | "grow" | "shrink" | "hide" | "show" | "isolate" | "remove" | "showAll" | "clear";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Degrees that count as a sharp edge for fromSharpEdges, 1 to 180 (default 30). */
  readonly angle?: number;
  /** Set number from list. Needed for grow, shrink, hide, show, isolate and remove. */
  readonly set?: number;
}

export interface MeshSculptMaskTool {
  /** Operation */
  readonly action: "grow" | "shrink" | "blur" | "sharpen" | "cavities" | "edges" | "clear" | "invert" | "outline" | "extract";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** For outline: remove the mask there (default false). */
  readonly erase?: boolean;
  /** World position to look from, with perspective. */
  readonly eye?: Vector;
  /** For outline: leave the far side alone (default false). */
  readonly frontOnly?: boolean;
  /** 3 to 512 points around the outline. */
  readonly points?: readonly Vector[];
  /** Repeats of grow, shrink, blur or sharpen, 1 to 64 (default 1). */
  readonly steps?: number;
  /** Mirror the outline across the object's X axis (default false). */
  readonly symmetryX?: boolean;
  /** For extract: thickness in object units. */
  readonly thickness?: number;
  /** World direction to look in, without perspective. Give this or eye. */
  readonly viewDirection?: Vector;
}

export interface MeshSculptTrimTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** 3 to 512 points around the outline. */
  readonly points: readonly Vector[];
  /** Turn quads into triangles first (default true). */
  readonly autoTriangulate?: boolean;
  /** World position to look from, with perspective. */
  readonly eye?: Vector;
  /** cut or fill (default cut). */
  readonly mode?: "cut" | "fill";
  /** Mirror the outline across the object's X axis (default false). */
  readonly symmetryX?: boolean;
  /** World direction to look in, without perspective. Give this or eye. */
  readonly viewDirection?: Vector;
}

export interface MeshCutTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** 2 to 1000 points in order. Give each a vertexID, an edgeID, a faceID with position, or a position alone. */
  readonly points: readonly ({ readonly edgeID?: number; readonly faceID?: number; readonly fraction?: number; readonly position?: Vector; readonly vertexID?: number; })[];
  /** Join the last point to the first (default false). Needs three points. */
  readonly closed?: boolean;
  /** Local-space direction of sight, without perspective. Use either eye or direction. */
  readonly direction?: Vector;
  /** Local-space position to cut from, with perspective. */
  readonly eye?: Vector;
  /** Also cut the hidden side (default false). */
  readonly through?: boolean;
}

export interface VisibilityChangeTool {
  /** What to do. 'isolate' shows only the given objects, 'endIsolation' shows everything again. */
  readonly action: "hide" | "hideOthers" | "reveal" | "isolate" | "endIsolation";
  /** Act on mesh parts of this kind. Needs exactly one mesh object. */
  readonly domain?: "vertex" | "edge" | "face";
  /** Parts to hide, or to keep with 'hideOthers'. Hiding a vertex or edge hides every face that uses it. */
  readonly ids?: readonly number[];
  /** Objects to act on. Default: the current selection. Not used by 'reveal' for objects, which reveals all, or by 'endIsolation'. */
  readonly objects?: readonly string[];
}

export interface ClipboardUseTool {
  /** What to do. */
  readonly action: "copy" | "cut" | "paste";
  /** Copy and cut: the objects. Default: the current selection. */
  readonly objects?: readonly string[];
  /** Paste: how far to move the copy, as x, y and z. Default: none. */
  readonly offset?: readonly number[];
}

export interface ObjectsJoinTool {
  /** Two or more mesh objects. The others go into the first one. */
  readonly objects: readonly string[];
  /** Name for the joined object. Default: the name of the first one. */
  readonly newName?: string;
}

export interface SelectionTransformTool {
  /** What to do. */
  readonly action: "move" | "turn" | "resize";
  /** Along the three directions. Move: meters. Turn: degrees for one direction, zero for the others. Resize: factors, 1 keeps the size. */
  readonly amount: readonly number[];
  /** Puts the anchor at this x, y and z first. Default: where it is. */
  readonly anchor?: readonly number[];
  /** The point that turn and resize work around. Default: middle. */
  readonly around?: "middle" | "box" | "each" | "last" | "anchor";
  /** Which directions X, Y and Z follow. Default: world. */
  readonly directions?: "world" | "object" | "parent" | "surface" | "anchor";
  /** Whole objects to change. Default: the selection. */
  readonly objects?: readonly string[];
}

export interface SelectionRegionTool {
  /** At least three points. */
  readonly outline: readonly (readonly number[])[];
  /** What happens to the selection. Default: replace. */
  readonly combine?: "replace" | "add" | "subtract";
  /** Also select what other surfaces cover. Default: false. */
  readonly covered?: boolean;
  /** Which parts. Default: face. */
  readonly domain?: "vertex" | "edge" | "face";
  /** Mesh object whose parts to select, by name or UUID. Leave out to select whole objects. */
  readonly object?: string;
}

export interface ObjectsEditTool {
  /** For cameras. Lens and sensor in millimeters. */
  readonly camera?: { readonly blur?: boolean; readonly fStop?: number; readonly focalLength?: number; readonly orthographicWidth?: number; readonly sensorHeight?: number; readonly sensorWidth?: number; readonly shiftRight?: number; readonly shiftUp?: number; readonly squeeze?: number; };
  /** For lights. Color from 0 to 1. Range in meters, 0 for no limit. Cones are for spot lights, width and height for area lights. */
  readonly light?: { readonly castsShadows?: boolean; readonly color?: readonly number[]; readonly height?: number; readonly innerCone?: number; readonly intensity?: number; readonly outerCone?: number; readonly range?: number; readonly width?: number; };
  /** Lock them against changes. */
  readonly locked?: boolean;
  /** Material of one slot. A material changes on every object that uses it. */
  readonly material?: { readonly settings?: { readonly alphaCutoff?: number; readonly alphaMode?: "opaque" | "mask" | "blend"; readonly baseColor?: readonly number[]; readonly clearcoat?: number; readonly clearcoatRoughness?: number; readonly dispersion?: number; readonly doubleSided?: boolean; readonly emissive?: readonly number[]; readonly ior?: number; readonly iridescence?: number; readonly iridescenceThicknessNM?: number; readonly metallic?: number; readonly normalScale?: number; readonly occlusionStrength?: number; readonly patternScale?: number; readonly roughness?: number; readonly sheenColor?: readonly number[]; readonly sheenRoughness?: number; readonly skinDetail?: number; readonly skinMask?: boolean; readonly skinRadiusMM?: readonly number[]; readonly softEdges?: number; readonly subsurface?: number; readonly subsurfaceColor?: readonly number[]; readonly surfacePattern?: "none" | "marble" | "woodGrain" | "checker" | "brushedMetal" | "terrazzo" | "brick" | "carbonWeave" | "waterRipples" | "hammeredMetal" | "hexMosaic" | "stainedGlass" | "damascusSteel" | "circuitTrace" | "scales" | "herringbone" | "goldFiligree" | "crackedIce" | "knittedFabric" | "cobblestone" | "moroccanZellige" | "obsidianLava" | "aztecCarving" | "bioluminescentCircuit" | "artDecoChevron" | "holographicPrism" | "crackedEarth" | "wovenRattan" | "emeraldMoss" | "celticKnot" | "motherOfPearl" | "porcelainKintsugi" | "bioluminescentRunes" | "terracottaRoofTile" | "bioluminescentCoral" | "venetianPlaster" | "starryOpal" | "quiltedLeather" | "stainedOakPlanks" | "cloisonneEnamel" | "celestialStarfield" | "patinaCopper" | "japaneseSeigaiha" | "sandstoneCarving" | "crystalWaterCaustics" | "neonRainStreaks" | "brushedTitaniumHex" | "muranoSwirlGlass" | "renaissanceFresco" | "gildedArtNouveau" | "auroraPlasmaCore" | "incaPolygonalStone" | "wovenAndeanTextile" | "egyptianHieroglyphs" | "desertSandRipples" | "cherryBlossomPetals" | "shojiPaperLattice" | "frostedSnowSparkle" | "stainedTudorTimber" | "damaskRoyalSilk" | "galaxyNebulaCrystal" | "basaltHexColumns" | "solarGoldLeaf" | "bioluminescentMycelium" | "persianCarpetWeave" | "glacierBlueIce" | "tibetanMandalaGold" | "bioluminescentJellyfish" | "wroughtIronScrollwork"; readonly tintDepth?: number; readonly transmission?: number; }; readonly slot?: number; readonly use?: string; };
  /** One modifier that they already have. */
  readonly modifier?: { readonly kind: string; readonly enabled?: boolean; readonly index?: number; readonly settings?: Json; };
  /** Objects to change. Default: the selection. */
  readonly objects?: readonly string[];
  /** Position in meters, rotation in degrees and scale, one axis at a time. With 'world' true from the world, otherwise from the parent. */
  readonly place?: { readonly positionX?: number; readonly positionY?: number; readonly positionZ?: number; readonly rotationX?: number; readonly rotationY?: number; readonly rotationZ?: number; readonly scaleX?: number; readonly scaleY?: number; readonly scaleZ?: number; readonly world?: boolean; };
  /** Include them in renders. */
  readonly renderVisible?: boolean;
  /** Show them in the view. */
  readonly visible?: boolean;
}

export interface SceneArrangeTool {
  /** What to move, in the order wanted. Children come along. */
  readonly items: readonly string[];
  /** Where it goes, seen from 'target'. */
  readonly place: "before" | "after" | "inside";
  /** Object or collection, by name or UUID. */
  readonly target: string;
}

export interface UVEditTool {
  /** inspect reports pieces. transform moves, turns and scales. set places single corners. split cuts faces loose. rip opens edges inside a piece. stitch moves the partner piece here and joins it, weld joins both halfway. relax evens out stretch, relaxBrush does so along a path. pin and unpin hold and release corners. movePins drags pinned corners and unfolds the rest. straighten makes a grid of quads even. turnToEdge levels the longest outline edge, turnUpright points world up to the top. stack lays matching pieces on the first one. copy takes the map of another object with the same faces. */
  readonly action: "inspect" | "transform" | "set" | "split" | "rip" | "stitch" | "weld" | "relax" | "relaxBrush" | "pin" | "unpin" | "movePins" | "straighten" | "align" | "distribute" | "turnToEdge" | "turnUpright" | "pack" | "stack" | "copy";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Several objects can use one mesh. Allow the edit to change all of them (default false). */
  readonly allowShared?: boolean;
  /** For distribute. */
  readonly axis?: "u" | "v";
  /** Two numbers, U then V. V points down. */
  readonly boxMax?: readonly number[];
  /** Two numbers, U then V. V points down. */
  readonly boxMin?: readonly number[];
  /** Face corners to work on. Every corner at the same UV point follows. */
  readonly corners?: readonly number[];
  /** Turn in degrees, clockwise on screen. */
  readonly degrees?: number;
  /** Edges for rip, stitch and weld, or both ends of each edge for other actions. */
  readonly edges?: readonly number[];
  /** For pack. Give every piece the same image detail. */
  readonly equalizeScale?: boolean;
  /** Faces to work on. The first is the active one. Without faces, edges or corners, relax and pack take the whole map. */
  readonly faces?: readonly number[];
  /** For straighten. Go on through connected quads (default false). */
  readonly follow?: boolean;
  /** For relax and relaxBrush. Keep outlines in place (default true). */
  readonly keepBorders?: boolean;
  /** For pack. Keep every piece at its size. */
  readonly keepScale?: boolean;
  /** For pack. Pieces on top of each other stay together. */
  readonly keepStacks?: boolean;
  /** Two numbers, U then V. V points down. */
  readonly move?: readonly number[];
  /** For pack. Pixels between pieces (default 4). */
  readonly padding?: number;
  /** For relaxBrush. Places in UV space, one dab each. */
  readonly path?: readonly (readonly number[])[];
  /** Center of the turn and scale. Default is the middle of the selection. */
  readonly pivot?: readonly number[];
  /** For set and movePins. */
  readonly positions?: readonly (readonly number[])[];
  /** For relaxBrush. Radius in UV units (default 0.1). */
  readonly radius?: number;
  /** For pack. Default any. */
  readonly rotation?: "none" | "quarter" | "any";
  /** Two numbers, U then V. V points down. */
  readonly scale?: readonly number[];
  /** For align. */
  readonly side?: "left" | "right" | "top" | "bottom" | "centerU" | "centerV";
  /** For copy. The object to take UVs from. */
  readonly source?: string;
  /** For relaxBrush. 0 to 1 (default 0.5). */
  readonly strength?: number;
  /** For pack. Image size in pixels that padding refers to (default 2048). */
  readonly textureSize?: number;
  /** For pack. UDIM tile to fill, 1001 to 2000 (default 1001). */
  readonly tile?: number;
}

export interface UVLayoutImageTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Destination .png file path. */
  readonly outputPath: string;
  /** Line color, 0 to 1 for red, green and blue (default black). */
  readonly color?: Vector;
  /** Tint the faces (default true). */
  readonly filled?: boolean;
  /** Width and height in pixels, 64 to 8192 (default 2048). */
  readonly size?: number;
  /** UDIM tile, 1001 to 2000 (default 1001). */
  readonly tile?: number;
}

export interface TextureSetTool {
  /** 1 to 256 objects. Include every object that uses the same mesh. */
  readonly objects: readonly string[];
  /** Give rings, frames and curved pieces extra seams in the new UV map when that leaves much less of the images empty (default true). The mesh stays as it is. */
  readonly cut?: boolean;
  /** even gives every surface the same image detail. asBefore gives more room to pieces that had finer images (default even). */
  readonly detail?: "even" | "asBefore";
  /** Keep the earlier UV maps beside the new one (default true). */
  readonly keepMaps?: boolean;
  /** Name of the material and the UV map (default Texture Set). Using it again on the same objects updates that material. */
  readonly name?: string;
  /** Pixels kept free around each piece, 1 to 64 (default 8). */
  readonly padding?: number;
  /** How pieces may turn to fit (default any). */
  readonly rotation?: "none" | "quarter" | "any";
  /** Equal pieces with the same material that lie on top of each other keep sharing one place (default true). Pass false when every surface needs its own place, such as for baked light. */
  readonly sharePlaces?: boolean;
  /** Width of every shared image, and its height unless trim makes it flatter, 64 to 4096 (default 2048). */
  readonly size?: number;
  /** Make the images flatter, such as 2048 by 256, when their lower part would stay empty. Detail stays the same (default true). Pass false for square images. */
  readonly trim?: boolean;
}

export interface DetailBakeTool {
  /** Instead of pairs: a low-poly object whose bake should be made again with the same detailed models and settings, such as after its mesh changed. All objects of that bake are renewed. Takes no other settings. */
  readonly again?: string;
  /** Give rings, frames and curved pieces extra seams in the new UV map when that leaves much less of the images empty (default true). The mesh stays as it is. */
  readonly cut?: boolean;
  /** How far from the low-poly surface to look for detail, in meters before the object's scale. By default it follows each object's size. */
  readonly distance?: number;
  /** What to bake. Default: color, roughness, metal, glow, normal, occlusion. */
  readonly maps?: readonly ("color" | "roughness" | "metal" | "glow" | "normal" | "occlusion" | "curvature" | "height")[];
  /** Instead of pairs: objects to pair by name, such as Barrel_low with Barrel_high and Barrel_high_bolts. An empty list pairs the whole scene. */
  readonly matchNames?: readonly string[];
  /** Name of the material (default Baked Textures). */
  readonly name?: string;
  /** Rays for each occlusion pixel, 4 to 256 (default 32). */
  readonly occlusionSamples?: number;
  /** Give all low-poly objects a new shared UV map first. By default true for several objects and false for one. Also takes apart faces that lie on each other in a UV map, which overlappingObjects in the result names. */
  readonly pack?: boolean;
  /** Pixels kept free around each piece, 1 to 64 (default 8). */
  readonly padding?: number;
  /** Which detailed models belong to which low-poly object. */
  readonly pairs?: readonly ({ readonly high: readonly string[]; readonly low: string; })[];
  /** Width of every shared image, and its height unless trim makes it flatter, 64 to 4096 (default 2048). */
  readonly size?: number;
  /** Make the images flatter, such as 2048 by 256, when their lower part would stay empty. Detail stays the same (default true). Pass false for square images. */
  readonly trim?: boolean;
}

export interface LightBakeTool {
  /** 1 to 256 mesh objects that share the image. Everything else in the scene still casts shadows on them. */
  readonly objects: readonly string[];
  /** Trace light that these objects already have again with the same settings, such as after a model or a lamp changed. All objects of that bake are renewed. Takes no other settings (default false). */
  readonly again?: boolean;
  /** How often light passes on from surface to surface, 0 to 16 (default 3). */
  readonly bounces?: number;
  /** Where the light goes (default image). Points take only samples and bounces. */
  readonly into?: "image" | "points";
  /** Name of the image and the UV map (default Light). */
  readonly name?: string;
  /** Pixels kept free around each piece (default 4). */
  readonly padding?: number;
  /** Take baked light away from the objects instead (default false). */
  readonly remove?: boolean;
  /** Rays for each image point, 1 to 4096 (default 64). More give less noise and take longer. */
  readonly samples?: number;
  /** Width of the image, 64 to 2048 (default 512). Light is soft, so small images are enough. */
  readonly size?: number;
  /** Even out noise without crossing edges (default true). */
  readonly smooth?: boolean;
}

export interface SceneReferencePictureTool {
  /** Operation */
  readonly action: "list" | "add" | "update" | "calibrate" | "duplicate" | "remove";
  /** Stay behind the model or stand in the scene. */
  readonly depth?: "behind" | "inScene";
  /** Calibrate: real distance between the two points. */
  readonly distance?: number;
  /** Side of the model the picture faces. */
  readonly facing?: "front" | "back" | "left" | "right" | "top" | "bottom";
  /** Mirror left to right. */
  readonly flipHorizontal?: boolean;
  /** Mirror top to bottom. */
  readonly flipVertical?: boolean;
  /** Calibrate: first point as [x, y] from the top left of the picture. It stays in place. */
  readonly from?: readonly number[];
  /** Height. The width follows unless it is given too. */
  readonly height?: number;
  /** Keep it from being picked or changed. */
  readonly locked?: boolean;
  /** New name. */
  readonly name?: string;
  /** Show it only when the view looks straight at it. */
  readonly onlyStraightOn?: boolean;
  /** 0 to 1. */
  readonly opacity?: number;
  /** PNG, JPEG, HEIC or TIFF file on disk. Required for add. */
  readonly path?: string;
  /** Name or UUID. Required for update, calibrate, duplicate and remove. */
  readonly picture?: string;
  /** World position of the center. */
  readonly position?: Vector;
  /** XYZ rotation in degrees. Use this or facing. */
  readonly rotationEuler?: Vector;
  /** Calibrate: second point. */
  readonly to?: readonly number[];
  /** Show it in the editor. */
  readonly visible?: boolean;
  /** Width. The height follows unless it is given too. */
  readonly width?: number;
}

export interface RigShapeWeightsTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Armature name or UUID. */
  readonly skeleton: string;
  /** Keep volume in twists. Default: as the present binding, else false. */
  readonly useDualQuaternion?: boolean;
}

export interface RigWeightToolTool {
  /** Bound mesh name or UUID. */
  readonly object: string;
  /** Operation */
  readonly tool: "smooth" | "sharpen" | "limit" | "clean" | "mirror" | "gradient";
  /** gradient: bone name or UUID. */
  readonly bone?: string;
  /** limit: most bones per vertex, 1 to 4, default 4. */
  readonly bones?: number;
  /** gradient: world position without weight. */
  readonly end?: Vector;
  /** mirror: the side to copy from. Default: the left side of the armature. */
  readonly from?: "+X" | "-X";
  /** gradient: around start instead of along the line. */
  readonly radial?: boolean;
  /** smooth and sharpen: 1 to 200, default 3. */
  readonly repeats?: number;
  /** gradient: world position with full weight. */
  readonly start?: Vector;
  /** smooth and sharpen: 0 to 1, default 0.5. */
  readonly strength?: number;
  /** clean: remove weights below this, default 0.01. */
  readonly threshold?: number;
  /** Only these vertices. IDs start at 1. Default all. */
  readonly vertexIDs?: readonly number[];
}

export interface RigWeightStrokeTool {
  /** Bone name or UUID. */
  readonly bone: string;
  /** Bound mesh name or UUID. */
  readonly object: string;
  /** Brush centers, 1 to 10000. */
  readonly points: readonly Vector[];
  /** Paint the other side as well. */
  readonly mirrored?: boolean;
  /** Default add. */
  readonly mode?: "add" | "subtract" | "smooth" | "set";
  /** Meters, default 0.1. */
  readonly radius?: number;
  /** 0 to 1, default 0.5. */
  readonly strength?: number;
}

export interface RigPoseEditTool {
  /** Operation */
  readonly action: "rotate" | "move" | "scale" | "reset" | "mirror" | "save" | "blend" | "inBetween";
  /** Armature name or UUID. */
  readonly skeleton: string;
  /** blend and inBetween: 0 to 1, default 0.5. */
  readonly amount?: number;
  /** rotate: world axis. */
  readonly axis?: Vector;
  /** Bone names or UUIDs. reset, mirror, save, blend and inBetween use all bones when omitted. */
  readonly bones?: readonly string[];
  /** Write keys into this clip. */
  readonly clip?: string;
  /** rotate: angle about each bone's own head. */
  readonly degrees?: number;
  /** scale: factors along each bone's own axes. */
  readonly factor?: Vector;
  /** move: turn this many bones above, 1 to 32, when the bone has no IK. */
  readonly followChain?: number;
  /** Frame of the keys. Needs clip. */
  readonly frame?: number;
  /** rotate, move and scale: measure from the rest pose instead of adding to the present one. Default false. */
  readonly fromRest?: boolean;
  /** move: world offset in meters. */
  readonly offset?: Vector;
  /** blend: name or UUID of a saved pose. save: a new name. */
  readonly pose?: string;
}

export interface RigBoneRelationTool {
  /** Operation */
  readonly action: "set" | "remove" | "list";
  /** Armature name or UUID. */
  readonly skeleton: string;
  /** dampedTrack: bone axis, default +Y. */
  readonly aimAxis?: "-Z" | "+Z" | "+X" | "-X" | "+Y" | "-Y";
  /** Bone name or UUID. */
  readonly bone?: string;
  /** splineIK: number of bones, 1 to 128. */
  readonly chainLength?: number;
  /** UUID or name of an existing constraint, to change or remove it. */
  readonly constraint?: string;
  /** splineIK: curve object name or UUID. */
  readonly curve?: string;
  /** Default true. */
  readonly enabled?: boolean;
  /** copyRotation: copy the turn from rest instead of the world direction. Default true. */
  readonly fromRest?: boolean;
  /** 0 to 1, default 1. */
  readonly influence?: number;
  /** stretchTo: get thinner when longer. Default true. */
  readonly keepVolume?: boolean;
  /** Constraint */
  readonly kind?: "dampedTrack" | "limitRotation" | "copyRotation" | "stretchTo" | "splineIK";
  /** limitRotation: largest angles from rest. */
  readonly maxDegrees?: Vector;
  /** limitRotation: smallest angles from rest. */
  readonly minDegrees?: Vector;
  /** Name shown in the app. */
  readonly name?: string;
  /** splineIK: fill the whole curve. Default false. */
  readonly stretch?: boolean;
  /** dampedTrack, stretchTo and copyRotation: bone name or UUID. */
  readonly targetBone?: string;
  /** dampedTrack and stretchTo: object name or UUID. */
  readonly targetObject?: string;
  /** dampedTrack and stretchTo: world position. */
  readonly targetPosition?: Vector;
  /** splineIK: twist from start to end. */
  readonly twistDegrees?: number;
}

export interface RigAddHumanTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  readonly markers?: { readonly ankle?: Vector; readonly elbow?: Vector; readonly hips?: Vector; readonly knee?: Vector; readonly neck?: Vector; readonly shoulder?: Vector; readonly spine?: Vector; readonly wrist?: Vector; };
  /** Armature name. */
  readonly name?: string;
  /** Return the markers without changing the document. */
  readonly preview?: boolean;
}

export interface MotionTrailsTool {
  /** Bone names or UUIDs. The path follows the tail. */
  readonly bones?: readonly string[];
  /** Clip name or UUID. Default the active clip. */
  readonly clip?: string;
  /** Default the clip end. */
  readonly endFrame?: number;
  /** Object names or UUIDs. */
  readonly objects?: readonly string[];
  /** Armature of the bones. */
  readonly skeleton?: string;
  /** Default the clip start. */
  readonly startFrame?: number;
}

export interface RigGetWeightsTool {
  /** Bound mesh name or UUID. */
  readonly object: string;
  /** Go on behind this vertex ID, for long lists. */
  readonly after?: number;
  /** Only points that this bone moves. Name or UUID. */
  readonly bone?: string;
  /** 1 to 5000 points, default 500. */
  readonly limit?: number;
  /** Only these. Default all. */
  readonly vertexIDs?: readonly number[];
}

export interface RigSetWeightsTool {
  /** Mesh name or UUID. */
  readonly object: string;
  /** Groups of points. A later group wins. */
  readonly weights: readonly ({ readonly bones: Json; readonly vertexIDs?: readonly number[]; })[];
  /** Armature name or UUID. Default: the one the mesh follows. */
  readonly skeleton?: string;
}

export interface CharacterAddTool {
  /** Name of the character. The armature is called '<name> Rig' and the clips '<name> Walk' and so on. */
  readonly name: string;
  readonly armMarks?: { readonly leftElbow?: readonly number[]; readonly leftWrist?: readonly number[]; readonly rightElbow?: readonly number[]; readonly rightWrist?: readonly number[]; };
  /** Shape exposed knees and calves between shorts and ankle shoes. Requires medium or higher detail. Default false. */
  readonly bareLegs?: boolean;
  /** Blinks by itself, about every four seconds in clips of two seconds or more. Needs expressions. Change it later with face_slider_edit. Default true. */
  readonly blinks?: boolean;
  /** Proportions to begin with. Default hero. */
  readonly build?: "hero" | "tall" | "small" | "stocky" | "realistic";
  readonly colors?: { readonly belt?: string; readonly bottom?: string; readonly brows?: string; readonly eyeWhites?: string; readonly eyes?: string; readonly glints?: string; readonly hair?: string; readonly irisRims?: string; readonly lashes?: string; readonly lines?: string; readonly lips?: string; readonly mouth?: string; readonly nails?: string; readonly pupils?: string; readonly shoes?: string; readonly skin?: string; readonly top?: string; };
  /** lowPoly has about 820 triangles, a simple face and a simple hand. medium, high and highest have a face, folds in the clothes and separate fingers, with about 17,000, 65,000 and 250,000 triangles. All take the same moves. Default lowPoly. */
  readonly detail?: "lowPoly" | "medium" | "high" | "highest";
  /** Gives the face shape keys with the names of ARKit: eyeBlinkLeft, eyeBlinkRight, jawOpen, mouthSmileLeft, mouthSmileRight, browInnerUp, browOuterUpLeft, browOuterUpRight, browDownLeft, browDownRight. Left and right are the character's own. Move them with face_slider_edit or shape_key_edit; GLB, FBX and USD keep them. Default true. */
  readonly expressions?: boolean;
  /** Start with an editable anime face. Use resolute for focused eyes, defiant for narrow eyes and red lips, or atelier for shaded cheeks and a more angular gaze. Requires medium detail or above. Omit faceStyle or choose anime. */
  readonly facePreset?: "classic" | "fighter" | "gentle" | "resolute" | "defiant" | "atelier";
  /** natural, or anime: a drawn face with large eyes and lashes on a grown-up body, which character_face can shape. anime needs medium detail or more. Default natural. */
  readonly faceStyle?: "natural" | "anime";
  /** Frames per second of the clips. Default 30. */
  readonly fps?: number;
  /** Hair that an anime figure starts with. Change it later with character_hair. Default layered; none leaves it out. */
  readonly hair?: "twinBraids" | "flowing" | "layered" | "highPonytail" | "ribbonBraids" | "none";
  readonly hands?: { readonly fingerLength?: number; readonly fingerThickness?: number; readonly kind?: "full" | "simple"; readonly knuckles?: number; readonly nailLength?: number; readonly size?: number; };
  /** Head as a share of the height, 0.10 to 0.42. Bigger looks younger and cuter. Default from the build. */
  readonly head?: number;
  /** Meters from the soles to the crown, 0.1 to 20. Defaults to 1.72 with a picture, otherwise from the build, such as 1.5 for hero. */
  readonly height?: number;
  /** Floor to hip joint as a share of the height, 0.25 to 0.60. Default from the build. */
  readonly legs?: number;
  /** Make an editable mallet and two fitted motions, shoulderCarry and carryWalk. Requires individual fingers. Default false. */
  readonly mallet?: boolean;
  /** With picture, also key the estimated arms, head tilt and stance in a separate editable Picture Pose clip. Needs both elbows and wrists visible. Default false. Does not infer props or grips. */
  readonly matchPose?: boolean;
  /** Ready moves, one clip for each. Default idle, walk, run, jump and attack. Try wave, nod, shakeHead, point, cheer, sitDown, talk or dance for unarmed gestures. Flips fall at real gravity. shoulderCarry and carryWalk hold a long tool over the right shoulder. Attach the tool to Hand.R with object_attach_to_bone and place hand. Weapon moves close the hands: swordReady and swordSlash hold a one-handed weapon on the right, twoHandReady and twoHandChop hold one handle in both hands, bowReady and bowShot hold a bow on the left and draw it to the chin with the right hand, staffReady and staffStrike hold a staff with the hands apart. rifleReady, rifleAim, rifleFire, rifleReload and rifleRun hold a rifle in both hands, and pistolReady, pistolAim, pistolFire, pistolReload and pistolRun a pistol. The left hand takes out the magazine, brings a full one from the belt and loads. */
  readonly moves?: readonly ("idle" | "walk" | "run" | "jump" | "attack" | "frontFlip" | "backFlip" | "sideFlip" | "wave" | "nod" | "shakeHead" | "point" | "cheer" | "sitDown" | "talk" | "dance" | "swordReady" | "swordSlash" | "twoHandReady" | "twoHandChop" | "bowReady" | "bowShot" | "staffReady" | "staffStrike" | "shoulderCarry" | "carryWalk" | "rifleReady" | "rifleAim" | "rifleFire" | "rifleReload" | "rifleRun" | "pistolReady" | "pistolAim" | "pistolFire" | "pistolReload" | "pistolRun")[];
  /** Existing reference picture name or UUID. One front-facing person, head to boots. Creates a fitted starter rig with a preset wardrobe. Defaults to medium detail and anime. Explicit proportions and colors override the estimates. */
  readonly picture?: string;
  readonly pictureHands?: { readonly left?: "rest" | "relaxed" | "open" | "fist" | "point" | "hip" | "hold" | "pinch"; readonly right?: "rest" | "relaxed" | "open" | "fist" | "point" | "hip" | "hold" | "pinch"; };
  /** Add a skirt with editable swing in every move. storybook includes a buttoned blouse, puff sleeves, gloves, a bodice, belt, overskirt and laced boots. For storybook, top tints the train, bottom the dress and shoes the leather. Requires full hands. */
  readonly skirt?: "layeredSkirt" | "cardSkirt" | "storybook";
  /** Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs. */
  readonly speed?: number;
  /** How the moves feel. Default natural. */
  readonly style?: "natural" | "bouncy" | "heavy";
  /** Where the soles stand, in meters. Omit to find open floor space near the origin. Pass [0, 0, 0] to force the origin. */
  readonly translation?: Vector;
  /** Turn to the left, seen from above. Default 0, facing +Z. */
  readonly turnDegrees?: number;
  /** 0.6 is thin, 1 ordinary, 1.8 very broad. Default from the build. */
  readonly width?: number;
}

export interface CharacterMovesTool {
  /** Name or UUID of the armature, or of the mesh that follows it. */
  readonly skeleton: string;
  /** Optional loose mesh name or UUID. shoulderCarry and carryWalk pick it up in the right hand. Model the handle along its longest local axis with the origin at the grip. Full hands close on the mesh. Other clips leave it alone. */
  readonly carryObject?: string;
  /** Frames per second of the clips. Default 30. */
  readonly fps?: number;
  /** Ready moves, one clip for each. Default idle, walk, run, jump and attack. Try wave, nod, shakeHead, point, cheer, sitDown, talk or dance for unarmed gestures. Flips fall at real gravity. shoulderCarry and carryWalk hold a long tool over the right shoulder. Attach the tool to Hand.R with object_attach_to_bone and place hand. Weapon moves close the hands: swordReady and swordSlash hold a one-handed weapon on the right, twoHandReady and twoHandChop hold one handle in both hands, bowReady and bowShot hold a bow on the left and draw it to the chin with the right hand, staffReady and staffStrike hold a staff with the hands apart. rifleReady, rifleAim, rifleFire, rifleReload and rifleRun hold a rifle in both hands, and pistolReady, pistolAim, pistolFire, pistolReload and pistolRun a pistol. The left hand takes out the magazine, brings a full one from the belt and loads. */
  readonly moves?: readonly ("idle" | "walk" | "run" | "jump" | "attack" | "frontFlip" | "backFlip" | "sideFlip" | "wave" | "nod" | "shakeHead" | "point" | "cheer" | "sitDown" | "talk" | "dance" | "swordReady" | "swordSlash" | "twoHandReady" | "twoHandChop" | "bowReady" | "bowShot" | "staffReady" | "staffStrike" | "shoulderCarry" | "carryWalk" | "rifleReady" | "rifleAim" | "rifleFire" | "rifleReload" | "rifleRun" | "pistolReady" | "pistolAim" | "pistolFire" | "pistolReload" | "pistolRun")[];
  /** First word of the clip names. Default the name of the character. */
  readonly name?: string;
  /** Make clips anew that already have these names. Default false. */
  readonly replace?: boolean;
  /** Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs. */
  readonly speed?: number;
  /** How the moves feel. Default natural. */
  readonly style?: "natural" | "bouncy" | "heavy";
}

export interface CharacterGunTool {
  /** Which gun. The other kind is hidden if the hand holds it already. */
  readonly gun: "rifle" | "pistol";
  /** Name or UUID of the armature, or of the mesh that follows it. */
  readonly skeleton: string;
  /** Frames per second of the clips. Default 30. */
  readonly fps?: number;
  /** Default all five moves of this gun. */
  readonly moves?: readonly ("rifleReady" | "rifleAim" | "rifleFire" | "rifleReload" | "rifleRun" | "pistolReady" | "pistolAim" | "pistolFire" | "pistolReload" | "pistolRun")[];
  /** Make clips anew that already have these names. Default false. */
  readonly replace?: boolean;
  /** Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs. */
  readonly speed?: number;
  /** How the moves feel. Default natural. */
  readonly style?: "natural" | "bouncy" | "heavy";
}

export interface MotionCheckTool {
  /** Default all clips that move the armature. */
  readonly clips?: readonly string[];
  /** Name or UUID of the armature, or of the mesh that follows it. Leave out to check every armature. */
  readonly skeleton?: string;
  /** Meters per second at which your game moves the character in these clips. By default the speed that suits the feet best is found and given. */
  readonly speed?: number;
}

export interface CharacterStudioRecipeTool {
  /** Native recipe settings. Objects merge, arrays replace, null clears optional fields. Configure breastDynamics, lowerBodyDynamics and upperBodyDynamics separately. */
  readonly changes?: Json;
  /** Replace the face style and sliders before merging changes.face.settings. Omit to keep the current face. */
  readonly facePreset?: "natural" | "classic" | "fighter" | "gentle" | "resolute" | "defiant" | "atelier";
  /** Read the retained motion fraction on chest (default), glutes, thighs, abdomen, waist or upperArms after edits. Use rig_get_weights for actual skin weights. */
  readonly maskSamples?: readonly ({ readonly side: "left" | "right"; readonly x: number; readonly y: number; readonly region?: "chest" | "glutes" | "thighs" | "abdomen" | "waist" | "upperArms"; })[];
  /** Starting design. */
  readonly preset?: "Mira" | "Theo" | "Aya" | "Kai";
  /** Complete editable draft returned by character_studio_recipe or character_studio_open. */
  readonly recipe?: Json;
}

export interface CharacterStudioOpenTool {
  /** Existing .mpcharacter file. */
  readonly inputPath: string;
}

export interface CharacterStudioSaveTool {
  /** New .mpcharacter file. */
  readonly outputPath: string;
  /** Complete editable draft returned by character_studio_recipe or character_studio_open. */
  readonly recipe: Json;
}

export interface CharacterStudioKeysTool {
  /** Complete editable draft returned by character_studio_recipe or character_studio_open. */
  readonly recipe: Json;
  /** Face, eye, hand or joint region. */
  readonly track: "face" | "eye" | "hand" | "leftArm" | "rightArm" | "spine" | "leftWrist" | "rightWrist" | "head" | "leftLeg" | "rightLeg" | "leftFoot" | "rightFoot";
  /** Default list. Replace moves a key when given fromFrame. */
  readonly action?: "list" | "add" | "replace" | "delete" | "clear";
  /** Patch to a sampled or existing pose. Face uses smileL/R, lidL/R, browL/R, jaw. Eye takes gaze [x,y] and squint. Hand takes gesture, fingers and optional only. An explicit gesture resets the fingers before applying overrides. Use source to follow the original motion. Pose takes degrees and centimeters dictionaries. */
  readonly cue?: Json;
  /** Destination or sampled frame. Required for add, replace and delete. */
  readonly frame?: number;
  /** Original frame to move from, only with replace. */
  readonly fromFrame?: number;
  /** Wearer's side, required only for eye and hand. */
  readonly side?: "left" | "right";
}

export interface CharacterStudioShapeTool {
  /** Complete editable draft returned by character_studio_recipe or character_studio_open. */
  readonly recipe: Json;
  /** Protected controls, skipped on reset. */
  readonly locked?: readonly ("Shoulders" | "Chest" | "Waist" | "Hips" | "Upper arm" | "Forearm" | "Knee" | "Chest depth" | "Waist depth" | "Hip depth")[];
  /** Reset these unlocked controls to neutral. */
  readonly reset?: readonly ("Shoulders" | "Chest" | "Waist" | "Hips" | "Upper arm" | "Forearm" | "Knee" | "Chest depth" | "Waist depth" | "Hip depth")[];
  readonly values?: Json;
}

export interface CharacterStudioGroomTool {
  /** Complete editable draft returned by character_studio_recipe or character_studio_open. */
  readonly recipe: Json;
  /** Set bend offset on guides having at least three points, each component -0.5 to 0.5. */
  readonly bend?: Vector;
  /** Remove selected strokes without moving handles. */
  readonly clearComb?: boolean;
  /** One or more distinct guide indices for handle, comb or lock edits. */
  readonly guides?: readonly number[];
  /** Omit for the layer list. Use an exact layer name to inspect or edit. */
  readonly layer?: string;
  /** Add to the current comb length. Native length is limited to 0.65 through 1.45. */
  readonly lengthDelta?: number;
  /** Set protection for these guides on both sides in a separate call. Unlock before editing or resetting. Locks require recipe version 6. */
  readonly locked?: boolean;
  /** Reflect the new comb stroke or reset on the opposite side. */
  readonly mirror?: boolean;
  /** Layer control names to numbers. Null restores one control. */
  readonly numbers?: Json;
  /** Restore all settings and handles of this layer. */
  readonly reset?: boolean;
  /** Wearer's side. Default linked. Select one side to comb a mirrored lock. */
  readonly side?: "left" | "right" | "linked";
  /** Add this comb stroke across the selected guides, each component -1 to 1. */
  readonly sweep?: Vector;
  /** Set tip offset in head heights, each component -0.5 to 0.5. */
  readonly tip?: Vector;
}

export interface CharacterStudioFitTool {
  /** Complete editable draft returned by character_studio_recipe or character_studio_open. */
  readonly recipe: Json;
  /** Default pose. Measure one frame, check clearance or review a native correction. */
  readonly action?: "pose" | "measure" | "ease" | "motion" | "refine" | "wear" | "arm" | "hem" | "reset" | "strength";
  /** For measure and wear, check all frames instead of training frames. */
  readonly allFrames?: boolean;
  /** For strength, scale an existing fit from 0 to 1. */
  readonly amount?: number;
  /** Wrist bend adjustment in degrees. */
  readonly bend?: number;
  /** Pose adjustment budget, 1 to 10 mm. Default 6. */
  readonly budgetMM?: number;
  /** Compare the chosen piece across playable frames. Default frame. */
  readonly coverage?: "frame" | "keys" | "sample" | "all";
  /** Playable frame for pose or hem, default zero. */
  readonly frame?: number;
  /** For pose, request a local adjustment of one piece. Required for reset and strength. */
  readonly garment?: "shirt" | "jacket" | "boots" | "gloves";
  /** For hem, compare against this much opening in mm, 0 through 6. */
  readonly hemRoomMM?: number;
  /** Arm lift adjustment in degrees. */
  readonly lift?: number;
  /** Motion or wear offset limit, 2 to 16 mm. Default 14. */
  readonly limitMM?: number;
  /** Target one contact region of the chosen garment. */
  readonly region?: "Left sleeve" | "Right sleeve" | "Torso" | "Hip / hem";
  /** For arm, wearer’s side. */
  readonly side?: "left" | "right";
}

export interface CharacterStudioPreviewTool {
  /** Complete editable draft returned by character_studio_recipe or character_studio_open. */
  readonly recipe: Json;
  /** Degrees around the wearer. Default 0. Use -90 for editProfile, 0 for editFigure or 0 and ±35 for editPortrait. */
  readonly azimuth?: number;
  /** Include the inline PNG. False reports only measurements and timing. */
  readonly capture?: boolean;
  /** In editPortrait or editProfile, inspect the form in neutral clay without changing the materials. */
  readonly clay?: boolean;
  /** Playable frame starting at zero. Omit for the standing pose. */
  readonly frame?: number;
  /** In editPortrait or editProfile, omit hair from the image and depth test. The recipe is unchanged. */
  readonly hideHair?: boolean;
  /** Override portrait materials for this preview only. Omit to follow the recipe. False temporarily shows the plain materials. */
  readonly portraitMaterials?: boolean;
  /** Square image side from 64 to 1024 pixels. Default 384. */
  readonly size?: number;
  /** Camera crop. Default body. Editor views ignore standing posture and lock the camera. Omit frame for those views. */
  readonly view?: "body" | "portrait" | "leftHand" | "rightHand" | "editFigure" | "editPortrait" | "editProfile";
  /** Crop magnification from 0.5 to 3. Default 1.45 for editPortrait and editProfile, otherwise 1. Hands use fixed magnification. */
  readonly zoom?: number;
}

export interface CharacterStudioExportTool {
  /** Only after approval, return the exact review ID for this character and delivery report. */
  readonly acceptReview?: string;
  /** Body or armature name or UUID from character_studio_inspect. */
  readonly character?: string;
  /** New .glb file. Omit for in-memory verification and loss review. */
  readonly outputPath?: string;
  /** Complete editable draft returned by character_studio_recipe or character_studio_open. */
  readonly recipe?: Json;
}

export interface CharacterStudioInspectTool {
  /** Body or armature name or UUID. Inspection, paired photo fitting and skin relighting also accept a Head II mesh name or portraitID from character_studio_inspect. */
  readonly character?: string;
}

export interface AnimalAddTool {
  /** Name of the animal. The armature is called '<name> Rig' and the clips '<name> Walk' and so on. */
  readonly name: string;
  /** The animal to begin with. Default dog. */
  readonly animal?: "dog" | "horse" | "deer";
  /** Antlers on the head. */
  readonly antlers?: boolean;
  /** How high the wrists and heels are, as a share of the leg, 0.3 to 0.65. Higher looks more like a runner. Default from the animal. */
  readonly cannon?: number;
  readonly colors?: { readonly belly?: string; readonly coat?: string; readonly earFur?: string; readonly eyes?: string; readonly feet?: string; readonly hair?: string; readonly horn?: string; readonly nose?: string; };
  /** Length of the ears, 0.03 to 0.45. As a share of the shoulder height. Default from the animal. */
  readonly ears?: number;
  /** Frames per second of the clips. Default 30. */
  readonly fps?: number;
  /** Length of the head, 0.18 to 0.6. As a share of the shoulder height. Default from the animal. */
  readonly head?: number;
  /** How far the nose points down, -20 to 75. In degrees. Default from the animal. */
  readonly headAngle?: number;
  /** Meters from the floor to the top of the shoulders, 0.12 to 20. Default 0.6 for a dog, 1.6 for a horse and 1.05 for a deer. */
  readonly height?: number;
  /** Hooves in place of paws. It also changes how the animal walks and gallops. */
  readonly hooves?: boolean;
  /** Floor to elbow, 0.32 to 0.68. As a share of the shoulder height. Default from the animal. */
  readonly legs?: number;
  /** Hip joint to shoulder joint, 0.5 to 1.4. As a share of the shoulder height. Default from the animal. */
  readonly length?: number;
  /** A mane and a long tail of hair. */
  readonly mane?: boolean;
  /** One clip for each. Default all of them. idle, walk, trot and run loop. run is a gallop. turnLeft and turnRight are a quarter turn on the spot. */
  readonly moves?: readonly ("idle" | "walk" | "trot" | "run" | "turnLeft" | "turnRight")[];
  /** Length of the neck, 0.12 to 0.9. As a share of the shoulder height. Default from the animal. */
  readonly neck?: number;
  /** How steeply the neck stands, 0 to 80. In degrees. Default from the animal. */
  readonly neckAngle?: number;
  /** The part of the head in front of the eyes, 0.25 to 0.7. Default from the animal. */
  readonly snout?: number;
  /** Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs. */
  readonly speed?: number;
  /** Length of the tail, 0.05 to 1. As a share of the shoulder height. Default from the animal. */
  readonly tail?: number;
  /** How far the tail points down, -80 to 85. In degrees. Default from the animal. */
  readonly tailAngle?: number;
  /** 0.3 is thin, 1 ordinary, 3 very bushy. Default from the animal. */
  readonly tailWidth?: number;
  /** Where it stands, in meters. Omit to find open floor space near the origin. Pass [0, 0, 0] to force the origin. */
  readonly translation?: Vector;
  /** Turn to the left, seen from above. Default 0, facing +Z. */
  readonly turnDegrees?: number;
  /** 0.6 is thin, 1 ordinary, 1.8 very broad. Default from the animal. */
  readonly width?: number;
}

export interface AnimalShapeTool {
  /** Name or UUID of the animal or its armature. */
  readonly skeleton: string;
  /** Start again from the usual shape, size and colors of this animal. */
  readonly animal?: "dog" | "horse" | "deer";
  /** Antlers on the head. */
  readonly antlers?: boolean;
  /** How high the wrists and heels are, as a share of the leg, 0.3 to 0.65. Higher looks more like a runner. Default from the animal. */
  readonly cannon?: number;
  readonly colors?: { readonly belly?: string; readonly coat?: string; readonly earFur?: string; readonly eyes?: string; readonly feet?: string; readonly hair?: string; readonly horn?: string; readonly nose?: string; };
  /** Length of the ears, 0.03 to 0.45. As a share of the shoulder height. Default from the animal. */
  readonly ears?: number;
  /** Length of the head, 0.18 to 0.6. As a share of the shoulder height. Default from the animal. */
  readonly head?: number;
  /** How far the nose points down, -20 to 75. In degrees. Default from the animal. */
  readonly headAngle?: number;
  /** Meters from the floor to the top of the shoulders, 0.12 to 20. Default 0.6 for a dog, 1.6 for a horse and 1.05 for a deer. */
  readonly height?: number;
  /** Hooves in place of paws. It also changes how the animal walks and gallops. */
  readonly hooves?: boolean;
  /** Floor to elbow, 0.32 to 0.68. As a share of the shoulder height. Default from the animal. */
  readonly legs?: number;
  /** Hip joint to shoulder joint, 0.5 to 1.4. As a share of the shoulder height. Default from the animal. */
  readonly length?: number;
  /** A mane and a long tail of hair. */
  readonly mane?: boolean;
  /** Length of the neck, 0.12 to 0.9. As a share of the shoulder height. Default from the animal. */
  readonly neck?: number;
  /** How steeply the neck stands, 0 to 80. In degrees. Default from the animal. */
  readonly neckAngle?: number;
  /** The part of the head in front of the eyes, 0.25 to 0.7. Default from the animal. */
  readonly snout?: number;
  /** Length of the tail, 0.05 to 1. As a share of the shoulder height. Default from the animal. */
  readonly tail?: number;
  /** How far the tail points down, -80 to 85. In degrees. Default from the animal. */
  readonly tailAngle?: number;
  /** 0.3 is thin, 1 ordinary, 3 very bushy. Default from the animal. */
  readonly tailWidth?: number;
  /** 0.6 is thin, 1 ordinary, 1.8 very broad. Default from the animal. */
  readonly width?: number;
}

export interface AnimalMovesTool {
  /** Name or UUID of the animal or its armature. */
  readonly skeleton: string;
  /** Frames per second of the clips. Default 30. */
  readonly fps?: number;
  /** One clip for each. Default all of them. idle, walk, trot and run loop. run is a gallop. turnLeft and turnRight are a quarter turn on the spot. */
  readonly moves?: readonly ("idle" | "walk" | "trot" | "run" | "turnLeft" | "turnRight")[];
  /** First word of the clip names. Default the name of the animal. */
  readonly name?: string;
  /** Make clips anew that already have these names. Default false. */
  readonly replace?: boolean;
  /** Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs. */
  readonly speed?: number;
}

export interface CharacterHairTool {
  /** Name or UUID of the character, its armature or its hair. */
  readonly character: string;
  /** Such as #6b3a1e. It also colors the painted scalp and, unless they have a color of their own, the brows. Default: the hair color of the character. */
  readonly color?: string;
  /** 0 straight to 1 curly. */
  readonly curl?: number;
  /** For drawn styles: how dark the gaps between locks, roots and undersides are, from 0 like the hair to 1 black. A new drawn style has 0.55. */
  readonly darkness?: number;
  /** 0.3 to 4, where 1 is usual. More locks need more triangles. */
  readonly density?: number;
  /** Default locks: solid forms of 900 to 2,600 triangles for low-poly characters. cards: strips with a picture of strands, for detailed game characters. strands: fine hairs for close-ups, which game files do not contain. */
  readonly finish?: "locks" | "cards" | "strands";
  /** Changes the layers of a drawn style, in this order. What you leave out stays. Call the tool with only character to list all layers with their guides. */
  readonly layers?: readonly ({ readonly name: string; readonly bend?: number; readonly bunch?: number; readonly curl?: number; readonly depth?: number; readonly fold?: number; readonly gaps?: number; readonly guides?: readonly (readonly Vector[])[]; readonly kind?: "locks" | "braid" | "bow"; readonly length?: number; readonly like?: string; readonly lines?: number; readonly locks?: number; readonly mess?: number; readonly mirrored?: boolean; readonly plaits?: number; readonly remove?: boolean; readonly rename?: string; readonly ribbon?: boolean; readonly roundness?: number; readonly seed?: number; readonly shine?: number; readonly smoothing?: number; readonly split?: number; readonly spread?: number; readonly strays?: number; readonly taper?: number; readonly thickness?: number; readonly traced?: readonly (readonly (readonly number[])[])[]; readonly tuft?: number; readonly twist?: number; readonly width?: number; })[];
  /** 0.3 to 3, where 1 is usual for the style. */
  readonly length?: number;
  /** 0 tidy to 1 wild. */
  readonly mess?: number;
  /** For drawn styles: how much of the eyes the hair may cover. 0 ends every lock above them or bends it around them, 1 lets it fall as drawn. Default 0.3. */
  readonly overEyes?: number;
  /** Where the hair parts: -1 at the character's right, 0 in the middle, 1 at the left. */
  readonly part?: number;
  readonly picture?: { readonly center: readonly [number, number]; readonly size: number; readonly lean?: number; readonly nod?: number; readonly turn?: number; };
  /** For drawn styles: the color of the ribbons, such as #8c0f1e. */
  readonly ribbonColor?: string;
  /** Another number lays the locks a little differently. */
  readonly seed?: number;
  /** For drawn styles: how high the band of light runs, from 0 over the fringe to 1 near the top of the head. A new drawn style has 0.25. Each layer says with shine how wide it is there. */
  readonly shineHeight?: number;
  /** For drawn styles: how bright the band of light is, from 0 like the hair to 1 white. A new drawn style has 0.65. */
  readonly shineStrength?: number;
  /** For drawn styles: 0 is loose and slow, 1 springy and quick. Default 0.35. */
  readonly stiffness?: number;
  /** The cut. Default short. Another style brings its own curl, mess and part. twin_braids, flowing, layered, high_ponytail, ribbon_braids are drawn in layers of pointed locks and braids, for anime and game characters. */
  readonly style?: "short" | "swept" | "spiky" | "curly" | "bob" | "long" | "ponytail" | "bun" | "braid" | "twin_braids" | "flowing" | "layered" | "high_ponytail" | "ribbon_braids";
  /** For drawn styles: how far braids and long locks swing behind the head. 0 keeps them fixed to it and gives them no bones, 1 swings freely. Default 0.7. */
  readonly swing?: number;
  /** 0.3 to 2.5, where 1 is usual for the style. */
  readonly volume?: number;
}

export interface CharacterDressTool {
  /** Name or UUID of the character, its armature or a piece of its clothing. */
  readonly character: string;
  /** For boots. soft follows the foot on a flat sole. heeled has a block heel, a slim ankle and a worn toe. */
  readonly bootShape?: "soft" | "heeled";
  /** Such as #6b3a1e. Default: the colors of the outfit, or of the project palette. */
  readonly color?: string;
  /** 0.3 to 1.2, where 1 is usual: the hem of a shirt or jacket, the legs of trousers, the height of boots, the brim of a hat, how far gloves reach up the arm. */
  readonly length?: number;
  /** 0 close to the body to 1 wide. */
  readonly looseness?: number;
  /** Clothes that go together. everyday: T-shirt, trousers, low boots. explorer: trousers, shirt, boots, jacket, hat. rider and winter: a jacket and boots, no hat. */
  readonly outfit?: "everyday" | "explorer" | "rider" | "winter";
  /** Pieces to put on, or to change when they are worn. The settings below go to these, or to all it wears when none is named. */
  readonly pieces?: readonly ("trousers" | "shirt" | "boots" | "jacket" | "hat" | "gloves")[];
  /** True takes off everything that is not named here. Default false. */
  readonly replace?: boolean;
  /** For a shirt. plain hangs at the hips. blouse tucks the hem into a bodice and adds a gathered button front. */
  readonly shirtShape?: "plain" | "blouse";
  /** For a shirt or jacket: 0 to 1. 0.25 is a T-shirt, 1 ends at the wrist. For gloves, how much of the fingers they cover: 0 ends at the knuckles, 0.2 below the first joint, 1 covers the tips. Free fingers need full hands. */
  readonly sleeves?: number;
  /** Pieces to take off. */
  readonly takeOff?: readonly ("trousers" | "shirt" | "boots" | "jacket" | "hat" | "gloves")[];
  /** A limit for all clothes together. If it is too small, the reply names the smallest that works. */
  readonly triangles?: number;
  /** The color of collars, cuffs, soles and hat bands. */
  readonly trim?: string;
}

export interface GameSetLooksTool {
  /** The game in a sentence, such as "a cozy pirate island with barrels". */
  readonly game?: string;
  /** Exactly these ready pieces, repeats allowed. Default: five that suit the place. */
  readonly pieces?: readonly ("tree" | "pine" | "palm" | "cactus" | "bareTree" | "rock" | "crystal" | "chest" | "lantern" | "barrel" | "crate" | "mushroom" | "signpost" | "fence" | "hut" | "dome" | "antenna" | "coral" | "column")[];
  /** The kind of place. Default: what the sentence says. */
  readonly theme?: "forest" | "desert" | "pirate" | "snow" | "spooky" | "castle" | "farm" | "magic" | "space" | "sea";
  /** Width of each picture, 160 to 1024. Default 480. */
  readonly width?: number;
}

export interface GameSetBuildTool {
  /** The game in a sentence, such as "a cozy pirate island with barrels". */
  readonly game?: string;
  /** Stand a new set on a small island with a camera, for a good picture, and at sea with water and sky. It has a collection of its own. Default false. */
  readonly island?: boolean;
  /** storybook: round and chunky. clean: few crisp faces. tale: tall, thin and crooked. Default storybook, or the look the set has. */
  readonly look?: "storybook" | "clean" | "tale";
  /** Exactly these ready pieces, repeats allowed. Default: five that suit the place. */
  readonly pieces?: readonly ("tree" | "pine" | "palm" | "cactus" | "bareTree" | "rock" | "crystal" | "chest" | "lantern" | "barrel" | "crate" | "mushroom" | "signpost" | "fence" | "hut" | "dome" | "antenna" | "coral" | "column")[];
  /** Another number gives other variants of the same pieces. Default 1. */
  readonly seed?: number;
  /** Your own changes to the look. What you leave out stays. */
  readonly style?: { readonly chunk?: number; readonly colors?: { readonly accent?: string; readonly bark?: string; readonly darkWood?: string; readonly glow?: string; readonly ground?: string; readonly leaves?: string; readonly light?: string; readonly lightLeaves?: string; readonly lightStone?: string; readonly metal?: string; readonly snow?: string; readonly stone?: string; readonly wood?: string; }; readonly crooked?: number; readonly glow?: number; readonly name?: string; readonly pointed?: number; readonly sides?: number; readonly soft?: number; readonly tall?: number; };
  /** The kind of place. Default: what the sentence says. */
  readonly theme?: "forest" | "desert" | "pirate" | "snow" | "spooky" | "castle" | "farm" | "magic" | "space" | "sea";
}

export interface GameSetCheckTool {
  /** Default: the set and everything in its collection. */
  readonly objects?: readonly string[];
}

export interface CharacterFaceTool {
  /** Name or UUID of a character with an anime face, or of its armature. Make one with character_add and faceStyle anime. */
  readonly character: string;
  /** How strong the look is, 0 to 1. Default 1. */
  readonly amount?: number;
  /** -1 to 1, 0 is the plain style. No blush, or strong, warm cheeks. */
  readonly blush?: number;
  /** -1 to 1, 0 is the plain style. Straight strokes, or brows with a high arch. */
  readonly browArch?: number;
  /** -1 to 1, 0 is the plain style. Brows closer to the eyes, or higher. */
  readonly browHeight?: number;
  /** -1 to 1, 0 is the plain style. Thinner or stronger brows. */
  readonly browThickness?: number;
  /** -1 to 1, 0 is the plain style. Inner ends up and worried, or down and stern. */
  readonly browTilt?: number;
  /** -1 to 1, 0 is the plain style. Flatter or fuller cheeks. */
  readonly cheeks?: number;
  /** -1 to 1, 0 is the plain style. A chin that steps back, or one that comes forward. */
  readonly chin?: number;
  /** -1 to 1, 0 is the plain style. Soften the face or bring out the cheekbones, eyelids, irises, nose and lip contours. */
  readonly definition?: number;
  /** -1 to 1, 0 is the plain style. Eyes nearly closed, or wide open. */
  readonly eyeHeight?: number;
  /** -1 to 1, 0 is the plain style. Eyes lower or higher in the face. */
  readonly eyeLevel?: number;
  /** -1 to 1, 0 is the plain style. Eyes closer together, or farther apart. */
  readonly eyeSpacing?: number;
  /** -1 to 1, 0 is the plain style. Outer corners lower and gentle, or higher and sharp. */
  readonly eyeTilt?: number;
  /** -1 to 1, 0 is the plain style. Narrower or wider eyes. */
  readonly eyeWidth?: number;
  /** -1 to 1, 0 is the plain style. Shorter and younger, or longer and more grown-up. */
  readonly faceLength?: number;
  /** -1 to 1, 0 is the plain style. Narrower or wider at the cheekbones. */
  readonly faceWidth?: number;
  /** -1 to 1, 0 is the plain style. No lights in the eyes, or large ones and a shining iris. */
  readonly highlight?: number;
  /** -1 to 1, 0 is the plain style. A smaller or larger iris. */
  readonly iris?: number;
  /** -1 to 1, 0 is the plain style. A slim jaw, or a broad, strong one. */
  readonly jaw?: number;
  /** -1 to 1, 0 is the plain style. One clean line, or single pointed lashes at its end. */
  readonly lashTips?: number;
  /** -1 to 1, 0 is the plain style. No lashes, or long and thick ones. */
  readonly lashes?: number;
  /** -1 to 1, 0 is the plain style. Lips in the color of the skin, or painted ones. */
  readonly lipColor?: number;
  /** -1 to 1, 0 is the plain style. A thin line, or full lips. */
  readonly lips?: number;
  /** An expression, set with the face sliders. calm puts every slider back to its middle. */
  readonly look?: "calm" | "smirk" | "fierce";
  /** -1 to 1, 0 is the plain style. Nothing under the eye, or a strong line with small lashes. */
  readonly lowerLashes?: number;
  /** -1 to 1, 0 is the plain style. The mouth lower or higher. */
  readonly mouthLevel?: number;
  /** -1 to 1, 0 is the plain style. A smaller or wider mouth. */
  readonly mouthWidth?: number;
  /** -1 to 1, 0 is the plain style. The nose lower or higher. */
  readonly noseLevel?: number;
  /** -1 to 1, 0 is the plain style. Only a small mark, or a whole shaded side. */
  readonly noseShade?: number;
  /** -1 to 1, 0 is the plain style. A smaller or larger nose. */
  readonly noseSize?: number;
  /** A face to start from. classic: calm. fighter: bold lids, strong brows, confident. gentle: open, soft eyes. resolute: focused gaze and defined lips. defiant: narrow eyes, low brows and wide red lips. atelier: defined cheeks, a shaded nose and low angled brows. The settings below change it further. */
  readonly preset?: "classic" | "fighter" | "gentle" | "resolute" | "defiant" | "atelier";
  /** True starts from the plain style before the settings below are used. Default false: what is not named stays. */
  readonly reset?: boolean;
  /** -1 to 1, 0 is the plain style. A light, round upper lid, or a heavy, flat one. */
  readonly upperLid?: number;
}

export interface MoveTransferTool {
  /** Name or UUID of the armature that gets the move, or of the mesh that follows it. */
  readonly to: string;
  /** Name or UUID of the move. Needed when the source has more than one. */
  readonly clip?: string;
  /** Only tell how the bones match and what the result would be. Default false. */
  readonly dryRun?: boolean;
  /** Last frame of the source to use. Default its last. */
  readonly endFrame?: number;
  /** Turn the move so that it begins the way the character faces. Default true. */
  readonly facesForward?: boolean;
  /** Frames per second of the new clip. Default as in the source, up to 60. */
  readonly fps?: number;
  /** Name or UUID of the armature that has the move, or of its mesh. Can be left out when only one armature is moved by 'clip'. */
  readonly from?: string;
  /** Whether the move starts again. By default the clip or its poses tell. */
  readonly loops?: boolean;
  /** Corrections. All other bones are matched by name and by the shape of the skeleton. */
  readonly matches?: readonly ({ readonly bone: string; readonly follows?: string; })[];
  /** Name of the new clip. Default the character and the move, such as 'Friend Walk'. */
  readonly name?: string;
  /** Motion file to use instead of 'from': .bvh, .fbx, .glb, .gltf, .usd, .usda, .usdc or .usdz. Its figure is not added to the project. Or a video: .mp4, .mov or .m4v of up to 60 seconds, with one person, the whole body in view and a camera that stands still. It is read on this Mac only, about as long as a few times its length. Video is a trial: look at the result. */
  readonly path?: string;
  /** Hold standing feet to the floor. Default true. */
  readonly plantFeet?: boolean;
  /** Make a clip anew that already has this name. Default false. */
  readonly replace?: boolean;
  /** First frame of the source to use, or first picture of a video, from 0. Default its first. */
  readonly startFrame?: number;
  /** natural lets short legs take quicker steps, as gravity has it. recorded keeps every moment at its time. Default natural. */
  readonly tempo?: "natural" | "recorded";
  /** keep leaves the way over the ground as in the source. onTheSpot is for games that move the character themselves. overGround really walks. Default keep. */
  readonly travel?: "keep" | "onTheSpot" | "overGround";
}

export interface RigAnimateTool {
  /** Clip name, such as Walk. */
  readonly clip: string;
  /** The poses, 1 to 200. */
  readonly keys: readonly ({ readonly frame: number; readonly copyOf?: number; readonly mirrorOf?: number; readonly moves?: readonly ({ readonly bone: string; readonly axis?: Vector; readonly degrees?: number; readonly factor?: Vector; readonly flat?: boolean; readonly offset?: Vector; })[]; })[];
  /** Armature name or UUID. */
  readonly skeleton: string;
  /** Frames per second of a new clip. Default 24. */
  readonly fps?: number;
  /** The clip starts again at this frame, where the first pose returns. */
  readonly loopFrame?: number;
  /** Curve through the keys. Default true. False moves evenly from key to key. */
  readonly smooth?: boolean;
}

export interface MotionToKeysTool {
  /** list says what moves the objects. preview works out the keys and changes nothing. apply does it in one undo step. */
  readonly action: "list" | "preview" | "apply";
  /** Objects to free. A character includes its bones. */
  readonly objects: readonly string[];
  /** What happens to constraints, goals and physics. Drivers are always removed. Default switch_off. */
  readonly afterwards?: "switch_off" | "remove";
  /** Animation name or ID. Default the active one. Without any animation, one is made. */
  readonly clip?: string;
  /** Last frame. Default the end of the animation. */
  readonly endFrame?: number;
  /** true sets a key on every frame and ignores toleranceMM. */
  readonly everyFrame?: boolean;
  /** Also write keys into the other animations that would change. Default true. */
  readonly otherClips?: boolean;
  /** Only these kinds: rules are constraints and attachments, bones are goals and bone rules. Default all that list shows, except blinking, which becomes keys only when named here. */
  readonly sources?: readonly ("rules" | "bones" | "drivers" | "blinking" | "physics")[];
  /** First frame. Default the start of the animation. Outside the frames only the objects' own keys play. */
  readonly startFrame?: number;
  /** How far anything may be from where it was, in mm. At least 0.01. Default 1. Larger means fewer keys. */
  readonly toleranceMM?: number;
}

export interface AnimationCurvesTool {
  /** Clip name or UUID, defaults to active. */
  readonly clip?: string;
  /** List every key. Default true. At most 5000 keys are listed. */
  readonly keys?: boolean;
  /** Only curves of this object, skeleton or material (name or UUID). */
  readonly object?: string;
}

export interface AnimationEditTool {
  /** Operation */
  readonly operation: "move" | "scaleTime" | "handle" | "interpolation" | "ease" | "delete" | "copy" | "duplicate" | "cut" | "modifiers" | "extrapolation" | "insert" | "editableCopy";
  /** handle: turn the other handle too. Default true. */
  readonly aligned?: boolean;
  /** move: axes the value applies to, 0 to 2. Default all. */
  readonly axes?: readonly number[];
  /** handle: 0 for X or a single value, 1 for Y, 2 for Z. */
  readonly axis?: number;
  /** insert with channel: bone name or UUID. object then names the skeleton. */
  readonly bone?: string;
  /** insert without curves: position, rotation or scale of the object or of bone, or a single value of the object, skeleton or material. */
  readonly channel?: "position" | "rotation" | "scale" | "constraintInfluence" | "locationX" | "locationY" | "locationZ" | "scaleX" | "scaleY" | "scaleZ" | "lightIntensity" | "lightRed" | "lightGreen" | "lightBlue" | "cameraFocalLength" | "cameraSensorWidth" | "cameraSensorHeight" | "cameraShiftX" | "cameraShiftY" | "cameraFocusDistance" | "cameraFStop" | "baseRed" | "baseGreen" | "baseBlue" | "opacity" | "roughness" | "metallic" | "emissionRed" | "emissionGreen" | "emissionBlue" | "jointX" | "jointY" | "jointZ" | "shapeWeight" | "faceControlX" | "faceControlY" | "bevelWidth" | "thickness" | "deformFactor" | "modifierNumber" | "geometryInput" | "shaderInput" | "custom";
  /** Clip name or UUID, defaults to active. */
  readonly clip?: string;
  /** Curve UUIDs, or labels such as Position. */
  readonly curves?: readonly string[];
  /** ease: where it acts. Default easeInOut. */
  readonly direction?: "easeIn" | "easeOut" | "easeInOut";
  /** ease: shape. none makes the speed even. back and elastic overshoot. */
  readonly ease?: "none" | "sine" | "cubic" | "back" | "bounce" | "elastic";
  /** insert with channel: UUID of the constraint, shape key, modifier or node graph that holds the value. */
  readonly element?: string;
  /** What the curve does outside its keys. Rotation takes constant, cycle and pingPong. */
  readonly extrapolation?: "constant" | "cycle" | "pingPong" | "continueSlope" | "cycleOffset";
  /** scaleTime: above 0. 2 is half the speed. */
  readonly factor?: number;
  /** insert: frame of the key. */
  readonly frame?: number;
  /** move, duplicate: frames to shift by, may be a fraction. */
  readonly frames?: number;
  /** First frame of the chosen keys. */
  readonly fromFrame?: number;
  /** insert (default linear), interpolation */
  readonly interpolation?: "step" | "linear" | "cubicHermite";
  /** insert with channel geometryInput, shaderInput or custom: name of the input or property. */
  readonly key?: string;
  /** Key UUIDs from animation_curves. */
  readonly keys?: readonly string[];
  /** The curve's modifiers, applied top to bottom. {type: affine, scale, offset}, {type: limit, minimum, maximum}, {type: wave, amplitude, hertz}, {type: noise, amplitude, hertz, seed} or {type: stepped, frames}. Rotation takes stepped only. */
  readonly modifiers?: readonly ({ readonly type: "affine" | "limit" | "wave" | "noise" | "stepped"; readonly amplitude?: number; readonly frames?: number; readonly hertz?: number; readonly maximum?: number; readonly minimum?: number; readonly offset?: number; readonly scale?: number; readonly seed?: number; })[];
  /** insert: a number, or [x, y, z]. Rotation takes three angles in degrees. */
  readonly newValue?: unknown;
  /** Choose keys of this object, skeleton or material (name or UUID). */
  readonly object?: string;
  /** scaleTime: frame that stays in place. */
  readonly pivotFrame?: number;
  /** handle: side of the key */
  readonly side?: "incoming" | "outgoing";
  /** handle: units a second. */
  readonly slope?: number;
  /** copy, cut: another clip name or UUID. */
  readonly toClip?: string;
  /** Last frame of the chosen keys. */
  readonly toFrame?: number;
  /** copy, cut: another object name or UUID. Bones and shapes match by name. */
  readonly toObject?: string;
  /** copy, cut: frame of the first pasted key. */
  readonly toTimeFrame?: number;
  /** move: amount added to the value. Degrees for rotation. */
  readonly value?: number;
  /** handle: share of the segment it spans, 0 to 1. Default a third. */
  readonly weight?: number;
}

export interface AnimationMarkersTool {
  /** Operation */
  readonly operation: "inspect" | "add" | "update" | "remove";
  /** Camera name or UUID to bind. An empty string removes the camera. */
  readonly camera?: string;
  /** Clip name or UUID, defaults to active. */
  readonly clip?: string;
  /** Frame of the marker, or for inspect the frame whose shot camera to report. */
  readonly frame?: number;
  /** update, remove: marker UUID or name. */
  readonly marker?: string;
  /** Marker name. */
  readonly name?: string;
}

export interface AnimationStripsTool {
  /** Operation */
  readonly operation: "inspect" | "add" | "set" | "move" | "trim" | "fade" | "split" | "duplicate" | "delete" | "mute" | "muteLayer" | "soloLayer" | "renameLayer" | "editKeys";
  /** set: play the source backwards. */
  readonly backwards?: boolean;
  /** set: how it meets the layers below. */
  readonly blend?: "replace" | "add" | "subtract" | "multiply";
  /** Clip name or UUID, defaults to active. */
  readonly clip?: string;
  /** trim, fade: which end of the strip. */
  readonly edge?: "start" | "end";
  /** set: last frame. The motion is stretched to fit. */
  readonly end?: number;
  /** set: frames. */
  readonly fadeIn?: number;
  /** set: frames. */
  readonly fadeOut?: number;
  /** add: first frame. trim: new frame of the edge. split: where to cut. */
  readonly frame?: number;
  /** move, duplicate: frames to shift by. duplicate defaults to right after the originals. fade: length. */
  readonly frames?: number;
  /** set: object in the source whose motion is moved to toObject. An empty string plays everything again. */
  readonly fromObject?: string;
  /** add, muteLayer, soloLayer, renameLayer: layer name or UUID. */
  readonly layer?: string;
  /** move: layers up, or down when negative. One past the top makes a new layer. */
  readonly layers?: number;
  /** set: leave the strip out. */
  readonly muted?: boolean;
  /** renameLayer: new name. */
  readonly name?: string;
  /** mute, muteLayer, soloLayer: default true. */
  readonly on?: boolean;
  /** set: 1 to 4096. Without speed the strip keeps its length, so more repeats play faster. */
  readonly repeats?: number;
  /** set: strength grows from nothing to full over the whole strip. */
  readonly rises?: boolean;
  /** add: name or UUID of the clip to play. A clip may play itself on top of its own keys. */
  readonly source?: string;
  /** set: last frame of the source to play. */
  readonly sourceEnd?: number;
  /** set: first frame of the source to play. */
  readonly sourceStart?: number;
  /** set: 1 plays the source at its own speed, 2 twice as fast. Changes the end. Not together with end. */
  readonly speed?: number;
  /** set: first frame. The strip keeps its length. */
  readonly start?: number;
  /** set: 0 to 1. */
  readonly strength?: number;
  /** Strip UUIDs from inspect. set, trim, fade and editKeys take one. */
  readonly strips?: readonly string[];
  /** set: object that takes the motion of fromObject. */
  readonly toObject?: string;
}

export interface AnimationClipTool {
  /** Make this the clip that plays and that other tools use by default. */
  readonly activate?: boolean;
  /** Clip name or UUID, defaults to active. */
  readonly clip?: string;
  /** Last frame. */
  readonly endFrame?: number;
  /** Frames a second. Keys keep their times in seconds. */
  readonly frameRate?: number;
  /** For rates such as 30000/1001. Default 1. */
  readonly frameRateDenominator?: number;
  /** New name. */
  readonly name?: string;
  /** First frame. */
  readonly startFrame?: number;
}

export interface ImageAddTool {
  /** Pixels per color, 1 to 256. Default 16. */
  readonly cellSize?: number;
  /** Rows of colors from top to bottom, all of the same length, instead of a file. */
  readonly colors?: readonly (readonly string[])[];
  /** Name of the image. A file keeps its own name by default. */
  readonly name?: string;
  /** Absolute path of a PNG or JPEG file, at most 16 MB and 8192 pixels a side. */
  readonly path?: string;
}

export interface ObjectPhysicsTool {
  /** Operation */
  readonly action: "apply" | "remove" | "inspect";
  /** How strongly wind and air catch the surface, 0 to 10. */
  readonly airDrag?: number;
  /** Share of spin lost per second, 0 to 1. */
  readonly angularDamping?: number;
  /** Starting spin about the world axes, degrees per second. */
  readonly angularVelocity?: Vector;
  /** Resistance to bending, 0 to 1. */
  readonly bend?: number;
  /** 0 does not bounce, 1 keeps all its speed. */
  readonly bounce?: number;
  /** False keeps the settings but leaves the object out of the run. */
  readonly enabled?: boolean;
  /** Cloth and soft bodies: starting stiffness, damping and air drag. Keeps pins, thickness and volume. */
  readonly fabric?: "cotton" | "silk" | "denim" | "leather" | "rubber" | "jelly";
  /** Share of inner motion lost per second, 0 to 1. */
  readonly fabricDamping?: number;
  /** 0 is slippery, 1 grips. Up to 10. */
  readonly friction?: number;
  /** Collision groups. Two objects collide when they share one. Default [1]. An empty list collides with nothing. */
  readonly groups?: readonly number[];
  /** rigid falls and collides. obstacle pushes others, follows its own animation and is never pushed. cloth is a sheet. soft needs a closed mesh. Default rigid. */
  readonly kind?: "rigid" | "obstacle" | "cloth" | "soft";
  /** Share of speed lost per second, 0 to 1. */
  readonly linearDamping?: number;
  /** Kilograms, for the whole object. Ignored for obstacles. */
  readonly mass?: number;
  /** Mesh object names or UUIDs. Required for apply and remove. */
  readonly objects?: readonly string[];
  /** Pin points by place, seen in the world at the first physics frame: one side (left is -X, front is +Z), the two ends of the top edge, the four corners of a sheet, its open edges, or none. */
  readonly pinRule?: "none" | "top" | "bottom" | "left" | "right" | "front" | "back" | "topCorners" | "corners" | "openEdges";
  /** Object that carries the pinned points. null keeps them on the cloth's own animation. */
  readonly pinTarget?: string | null;
  /** Vertex IDs that hold their place. Replaces the present pins. For one object. Use this or pinRule. */
  readonly pins?: readonly number[];
  /** Follow the object's own keys until this frame, then fall with the speed it has. null releases it at the first frame. */
  readonly releaseFrame?: number | null;
  /** Keep the surface from passing through itself. */
  readonly selfCollision?: boolean;
  /** Collision shape. automatic uses a hull for moving bodies and the exact surface for obstacles. mesh is for obstacles only. gameAsset uses the collision shapes of the object's Game Asset settings. */
  readonly shape?: "automatic" | "box" | "sphere" | "capsule" | "cylinder" | "hull" | "mesh" | "gameAsset";
  /** Resistance to skewing, 0 to 1. */
  readonly shear?: number;
  /** Stay still until something touches it or a force is strong enough to move it. */
  readonly startsAsleep?: boolean;
  /** Resistance to stretching, 0 to 1. */
  readonly stretch?: number;
  /** Gap in meters kept between the surface and anything it touches. */
  readonly thickness?: number;
  /** Starting speed in world space, meters per second. */
  readonly velocity?: Vector;
  /** Soft bodies: 1 keeps the starting volume, above 1 inflates. */
  readonly volume?: number;
}

export interface PhysicsJointTool {
  /** Operation */
  readonly action: "add" | "update" | "remove" | "list";
  /** World direction of the joint axis. By default a hinge stands upright, or lies along X between objects above each other. Others run from the first object to the second. */
  readonly axis?: Vector;
  /** Newtons. The joint is gone for the rest of the run once the force on it passes this. null never breaks. */
  readonly breakForce?: number | null;
  /** Let the two joined objects collide with each other. Default false. */
  readonly connectedCollide?: boolean;
  /** False leaves the joint out of the run. */
  readonly enabled?: boolean;
  /** Mesh object name or UUID. Required for add. */
  readonly first?: string;
  /** Joint name or UUID. Required for update and remove. */
  readonly joint?: string;
  /** Required for add. */
  readonly kind?: "fixed" | "hinge" | "ball" | "slider" | "spring" | "distance";
  /** Hinge: degrees, -180 to 180. Slider and distance: meters. null is free. */
  readonly lowerLimit?: number | null;
  /** Hinge: degrees per second. Slider: meters per second. null has no motor. */
  readonly motorSpeed?: number | null;
  /** The most the motor may use: newton meters for a hinge, newtons for a slider. */
  readonly motorStrength?: number;
  /** New name. By default the kind, numbered when taken. */
  readonly name?: string;
  /** World position. By default the place where the two objects touch or the middle of the gap between them, or the origin of a single object. Spring and distance joints start at the center of the first object. */
  readonly position?: Vector;
  /** The other mesh object. Leave it out of add, or pass null, to attach the first object to the world. */
  readonly second?: string | null;
  /** Spring and distance joints: world position where they hold the second object, or the fixed point in the world without one. null, the default, is the second object's center of mass, or in the world the place where position starts. Giving first or second another object puts that end back to its default unless you pass its point. */
  readonly secondPosition?: Vector | null;
  /** Spring joints: newton seconds per meter. */
  readonly springDamping?: number;
  /** Spring joints: newtons per meter. */
  readonly springStiffness?: number;
  /** Hinge: degrees, -180 to 180. Ball: how far it swings from the axis, 0 to 180 degrees. Slider and distance: meters. null is free, and keeps the starting length of a distance joint. */
  readonly upperLimit?: number | null;
}

export interface PhysicsSceneTool {
  /** Operation */
  readonly action: "set" | "inspect";
  /** Last frame to solve. Default 119. */
  readonly endFrame?: number;
  /** World height of an endless floor in meters. null has no floor. Default 0. */
  readonly floorHeight?: number | null;
  /** Meters per second squared. Default [0, -9.81, 0]. */
  readonly gravity?: Vector;
  /** Solver passes per step, 1 to 64. More makes stacks and joints firmer. */
  readonly iterations?: number;
  /** Steps and iterations together: draft 4, normal 8, high 16, best 32. */
  readonly quality?: "draft" | "normal" | "high" | "best";
  /** Frame the run starts from. Default 0. */
  readonly startFrame?: number;
  /** Steps per frame, 1 to 64. More keeps fast and small things from slipping through. */
  readonly substeps?: number;
  /** 1 is real time, 0.5 is slow motion. */
  readonly timeScale?: number;
  /** Speed of the air, meters per second. */
  readonly wind?: Vector;
}

export interface PhysicsSimulateTool {
  /** Operation */
  readonly action: "run" | "remove" | "status";
  /** run: name or UUID of the clip that animates obstacles and held bodies. By default the clip the last run started from, or the active clip. */
  readonly sourceClip?: string;
}

export interface ObjectParticlesTool {
  /** Operation */
  readonly action: "add" | "apply" | "remove" | "inspect" | "solve";
  /** Speed kept by a bounce, 0 to 1. */
  readonly bounce?: number;
  /** Particles born at once at the start of the first frame. */
  readonly burst?: number;
  /** [life, red, green, blue, alpha] in ascending order, linear color from 0 to 1. Alpha may be left out. Empty keeps the material. */
  readonly colorOverLife?: readonly (readonly number[])[];
  /** How quickly particles take on the speed of the air, per second. At 0 wind does not move them. */
  readonly drag?: number;
  /** False keeps the settings and makes no particles. */
  readonly enabled?: boolean;
  /** Last frame in which particles are born. */
  readonly endFrame?: number;
  /** solve: the frame to solve up to. Default: the last frame in which particles are born. */
  readonly frame?: number;
  /** 0 to 10. */
  readonly friction?: number;
  /** Share of the scene's gravity. Negative rises. */
  readonly gravity?: number;
  /** What happens at physics obstacles, falling bodies and the floor. */
  readonly hit?: "ignore" | "bounce" | "stick" | "die";
  /** How much of the emitter's own motion particles keep. */
  readonly inherit?: number;
  /** Seconds. */
  readonly life?: number;
  /** How much life differs between particles, 0 to 1. */
  readonly lifeVariation?: number;
  /** ball: round balls in the emitter's first material. Or use lookObjects or lookCollection. */
  readonly look?: "ball";
  /** Name or UUID of a collection whose meshes the particles are copies of. */
  readonly lookCollection?: string;
  /** Mesh objects that the particles are copies of, 1 to 64. */
  readonly lookObjects?: readonly string[];
  /** add: name of the new object. By default the starter. */
  readonly name?: string;
  /** Mesh object names or UUIDs. Required for apply, remove and solve. */
  readonly objects?: readonly string[];
  /** faces: anywhere on the surface. points: at the vertices. volume: inside, needs a closed mesh. */
  readonly origin?: "faces" | "points" | "volume";
  /** add: world position of the new object. By default just above the ground, and snow high up. */
  readonly position?: Vector;
  /** Particles per second. */
  readonly rate?: number;
  /** Another seed gives another pattern. */
  readonly seed?: number;
  /** Draw the emitting mesh as well. */
  readonly showEmitter?: boolean;
  /** Meters across. */
  readonly size?: number;
  /** [life, factor] pairs in ascending order. Life runs from 0 to 1. Empty keeps the size. */
  readonly sizeOverLife?: readonly (readonly [number, number])[];
  /** How much size differs between particles, 0 to 1. */
  readonly sizeVariation?: number;
  /** Meters per second along the surface normal. */
  readonly speed?: number;
  /** How much speed differs between particles, 0 to 1. */
  readonly speedVariation?: number;
  /** 0 leaves straight out of the surface, 180 in every direction. */
  readonly spreadDegrees?: number;
  /** First frame in which particles are born. May lie before the clip, to have some in the air already. */
  readonly startFrame?: number;
  /** Settings that look right at once, scaled to each object. Other fields change them further. */
  readonly starter?: "sparks" | "droplets" | "snow" | "bubbles" | "embers" | "burst";
  /** Steps per frame, 1 to 64. */
  readonly substeps?: number;
  /** Degrees per second about an axis of each particle's own. */
  readonly turn?: number;
  /** How much turn differs between particles, 0 to 1. */
  readonly turnVariation?: number;
}

export interface ForceFieldTool {
  /** Operation */
  readonly action: "add" | "update" | "remove" | "list";
  /** What it moves. Default all of them. */
  readonly affects?: readonly ("particles" | "rigid" | "cloth" | "soft")[];
  /** add: the way wind blows, or the axis that a vortex turns about, counterclockwise seen from its tip. By default wind blows along -Z and a vortex stands upright. */
  readonly direction?: Vector;
  /** How it fades toward the radius, 0 to 10. 0 is even all the way. */
  readonly falloff?: number;
  /** Name or UUID of the force object. Required for update and remove. */
  readonly force?: string;
  /** remove: true leaves a plain empty object. Default false. */
  readonly keepObject?: boolean;
  /** Required for add. */
  readonly kind?: "wind" | "vortex" | "attraction" | "turbulence";
  /** add: name of the new object. By default the kind. */
  readonly name?: string;
  /** add: name or UUID of a mesh object to place the force beside, instead of position. Wind then blows toward it along +X. */
  readonly near?: string;
  /** add: world position. Default [0, 1, 0]. */
  readonly position?: Vector;
  /** Meters. Nothing is felt further away. null or 0 has no end. */
  readonly radius?: number | null;
  /** Turbulence: another seed gives other swirls. */
  readonly seed?: number;
  /** Meters per second of moving air. For attraction, meters per second squared. */
  readonly strength?: number;
  /** Turbulence: meters across one swirl. */
  readonly swirlSize?: number;
}

export interface ObjectShatterTool {
  /** Operation */
  readonly action: "run" | "strength" | "mass" | "restore" | "select" | "inspect";
  /** World position that gets the smallest pieces. By default they are all about the same size. */
  readonly focus?: Vector;
  /** 0 is even, 1 puts most pieces at the focus. Default 0.7. */
  readonly focusStrength?: number;
  /** Pieces stay together until something hits them or a strong force breaks them apart. Default true. */
  readonly hold?: boolean;
  /** Material name or UUID for the broken faces. By default a new one. */
  readonly insideMaterial?: string;
  /** Kilograms of all pieces together. By default the mass of the object, or its volume times 2400 kg per cubic meter when that is the usual 1 kg or it has no physics. A heavier object does not break sooner, because its bonds grow along. */
  readonly mass?: number;
  /** Name or UUID. For run the mesh to break. For strength, mass, restore and select one of the pieces, or the hidden original. */
  readonly object?: string;
  /** 2 to 500. Default 20. */
  readonly pieces?: number;
  /** Another seed breaks along other lines. */
  readonly seed?: number;
  /** How much pull holds, in newtons per square meter. 10000 is like dry sand, 100000 (the default, or more if the object needs more to stand) breaks when it lands, 1000000 is like weak mortar, and 100000000 hardly breaks at all. It is adjusted to the size of the object, so that the same number feels the same on a cup and on a statue. */
  readonly strength?: number;
}

export interface WeatherTool {
  /** rain, snow, or storm for heavy rain in strong wind. stop brings back fair weather. inspect only reports it. */
  readonly kind: "rain" | "snow" | "storm" | "stop" | "inspect";
  /** How much falls: light, medium, heavy, or a number from 0 to 1. The default is medium. */
  readonly amount?: unknown;
  /** How large the scene is built. 1 is real size, 0.1 a model a tenth as large. Chosen from the scene when left out. */
  readonly sceneScale?: number;
  /** Darker, shinier ground with puddles wherever rain gets to. On for rain. No material is changed. */
  readonly wetGround?: boolean;
  /** How strong the wind is: none, light, fresh, strong, or meters per second from 0 to 40. The default is light. */
  readonly wind?: unknown;
  /** Where the wind blows to, as the camera sees it, or degrees clockwise from -Z seen from above, 0 to 360. The default is right. */
  readonly windDirection?: unknown;
}

export interface LightEditTool {
  /** set changes the light. inspect only reports it. */
  readonly action: "set" | "inspect";
  /** Light name or UUID. */
  readonly light: string;
  /** Whether objects block this light. */
  readonly castsShadows?: boolean;
  /** Linear RGB color. The temperature multiplies it. */
  readonly color?: Vector;
  /** The light falls on everything but these. An empty list means everything. */
  readonly exceptObjects?: readonly string[];
  /** Stops, -20 to 20. Each step up doubles the light. */
  readonly exposure?: number;
  /** Name shared by lights that are mixed together after rendering. null leaves the group. */
  readonly group?: string | null;
  /** Height of an area light in meters. */
  readonly height?: number;
  /** Half angle in degrees where a spot light starts to fade. */
  readonly innerCone?: number;
  /** Strength before exposure. 0 or more. */
  readonly intensity?: number;
  /** The light falls on these objects only. An empty list means none. */
  readonly onlyObjects?: readonly string[];
  /** Half angle in degrees where a spot light ends, up to 90. */
  readonly outerCone?: number;
  /** Outline of an area light. */
  readonly outline?: "rectangle" | "ellipse";
  /** Path to a PNG, JPEG, HEIC or TIFF file. A spot light projects it and an area light glows with it. */
  readonly picturePath?: string;
  /** How a real lamp spreads its light: Pin Spot, Downlight, Scalloped, Wide Batwing, Up and Down, Wall Washer. For point, spot and area lights. null shines evenly again. */
  readonly profile?: string | null;
  /** Path to an .ies file from a lamp maker, instead of profile. */
  readonly profilePath?: string;
  /** Diameter of a point or spot light in meters. Larger gives softer shadows. A bulb is 0.06, a paper lantern 0.4. 0 is hard. */
  readonly size?: number;
  /** Width of a sun in the sky in degrees, 0 to 90. The real sun is 0.53. Haze is about 5. 0 is hard. */
  readonly sunAngle?: number;
  /** Color temperature, 1700 to 20000 K. Candle 1900, bulb 2700, daylight 6500, shade 8000. null uses the color alone. */
  readonly temperature?: number | null;
  /** Width of an area light in meters. */
  readonly width?: number;
}

export interface SkyEditTool {
  /** set uses this sky. remove goes back to the preset sky. inspect only reports it. */
  readonly action: "set" | "remove" | "inspect";
  /** Direction of the sun in degrees clockwise from north. 90 is east, 270 is west. */
  readonly azimuth?: number;
  /** Date there, as YYYY-MM-DD. */
  readonly date?: string;
  /** Sun height in degrees above the horizon, -90 to 90. Golden hour is about 5, dusk -4. Use with or without azimuth. */
  readonly elevation?: number;
  /** 0 is mountain air, 1 a milky summer day. The default is 0.25. */
  readonly haze?: number;
  /** Place in degrees, positive to the north. Use with longitude, utcOffset, date and time. */
  readonly latitude?: number;
  /** Place in degrees, positive to the east. */
  readonly longitude?: number;
  /** Turns north clockwise from -Z, in degrees. East is +X at 0. */
  readonly north?: number;
  /** Stars, a full moon across from the sun, and blue moonlight at night. Comes on by itself when the sun goes from day to below -4 degrees. */
  readonly stars?: boolean;
  /** Sun light that follows the sky. Without it, one is chosen or added the first time. null lets the light go. */
  readonly sunLight?: string | null;
  /** Time on clocks there, as HH:MM from 00:00 to 23:59. */
  readonly time?: string;
  /** Hours that clocks there are ahead of UTC, with daylight saving time. */
  readonly utcOffset?: number;
}

export interface LightMixTool {
  /** inspect lists groups. groupEach gives each ungrouped visible light its own group. picture renders the mix. apply gives the lights in the scene the strength and color of the mix, as one undo step. */
  readonly action: "inspect" | "groupEach" | "picture" | "apply";
  /** Camera name or UUID. The shot camera by default. */
  readonly camera?: string;
  /** Frame. The first by default. */
  readonly frame?: number;
  /** Height in pixels. */
  readonly height?: number;
  /** Return the picture in the reply too. */
  readonly includeImage?: boolean;
  /** Changes, one for each group. Groups that are left out stay as they are. */
  readonly mixes?: readonly ({ readonly group: string; readonly on?: boolean; readonly stops?: number; readonly tint?: Vector; })[];
  /** Path of a .png or .exr file for the picture. An .exr also holds each light group. */
  readonly outputPath?: string;
  /** Samples for each pixel, 1 to 4096. More gives less grain. */
  readonly samples?: number;
  /** Width in pixels. */
  readonly width?: number;
}

export interface LightLayersTool {
  /** Camera name or UUID. The shot camera by default. */
  readonly camera?: string;
  /** Frame. The first by default. */
  readonly frame?: number;
  /** Height in pixels. */
  readonly height?: number;
  /** Return the layers as pictures in the reply too, in the order of the reply. Name a few layers to keep it short. */
  readonly includeImages?: boolean;
  /** Layers to save or return. All by default. matte, reflections, throughGlass, glow and fog add up to the picture. */
  readonly layers?: readonly ("matte" | "reflections" | "throughGlass" | "glow" | "fog" | "direct" | "bounced" | "shadow")[];
  /** Folder for the picture and each layer as PNG files, to look at. Layers without light are left out. */
  readonly outputDirectory?: string;
  /** Path of an .exr file that holds the picture and the layers in full range, for compositing. */
  readonly outputPath?: string;
  /** Samples for each pixel, 1 to 4096. More gives less grain. */
  readonly samples?: number;
  /** Width in pixels. The layers fit up to 4096 by 2160. */
  readonly width?: number;
}

export interface SceneVolumeTool {
  /** Operation */
  readonly action: "add" | "update" | "remove" | "inspect";
  /** Where light scatters to: 1 straight on, 0 everywhere, -1 back. -0.95 to 0.95. */
  readonly anisotropy?: number;
  /** How fast the hottest gas speeds up, meters per second squared. */
  readonly buoyancy?: number;
  /** Fuel burnt per second. */
  readonly burn?: number;
  /** Cells along the longest side, 8 to 256, with at most 2097152 cells in all. Default 64. Use this or detail. inspect tells the largestCells of the box. */
  readonly cells?: number;
  /** Linear red, green and blue from 0 to 1. The share of light that scatters on. */
  readonly color?: Vector;
  /** Share of heat lost per second. */
  readonly cooling?: number;
  /** Light removed per meter where the baked density is 1, or everywhere in fog. 0 to 1000. */
  readonly density?: number;
  /** Smoke and fire: chooses the cells. draft 32, normal 64, fine 128 or fewer if the box cannot hold them. finest is as many as the box can hold. */
  readonly detail?: "draft" | "normal" | "fine" | "finest";
  /** Fog: how the noise moves, meters per second. */
  readonly drift?: Vector;
  /** Fog: share of the box over which it fades in from its sides, 0 to 1. */
  readonly edge?: number;
  /** Smoke and fire: up to 16 mesh objects that give off gas, as names or as objects with settings. Replaces the present list. A listed object keeps the settings you leave out. */
  readonly emitters?: readonly unknown[];
  /** Last baked frame. Default 119. At most 2000 frames. */
  readonly endFrame?: number;
  /** Share of smoke that disappears per second. */
  readonly fade?: number;
  /** Fog: the same everywhere, or thinner higher up. */
  readonly falloff?: "uniform" | "height";
  /** Fire: how strongly the flames light what is around them, 0 to 3. New fires have 1, which looks natural. The flames themselves look the same at any value. At 0 only Realistic rendering lights the surroundings, and faintly. */
  readonly firelight?: number;
  /** add: true places and sizes the box as Add does in the app. Smoke and fire fit around the emitters, or get a small source that pictures do not show when you name none. Fog fills the scene. Leave out position and size. */
  readonly fit?: boolean;
  /** Fire: fine tongues of flame that are added when it is drawn, 0 to 1. Default 0.55. They are not part of the simulation. 0 shows only the simulation. */
  readonly flameDetail?: number;
  /** Brightness of flames. 0 is dark. */
  readonly glow?: number;
  /** Fog with height falloff: meters over which it thins to about a third. */
  readonly height?: number;
  /** update with size: sides that stay where they are, such as [bottom], as when a dot on the box is dragged. Objects parented to the box keep their place too. Without it the box grows around its middle. */
  readonly keep?: readonly ("left" | "right" | "bottom" | "top" | "back" | "front")[];
  /** Required for add. Changing it on update keeps the box, and between smoke and fire also the emitters, obstacles, frames and cells. */
  readonly kind?: "smoke" | "fire" | "fog";
  /** add: name of the new object. By default the kind, numbered when taken. */
  readonly name?: string;
  /** Fog: how much noise thins it, 0 to 1. */
  readonly noise?: number;
  /** Fog: size of its patches in meters. */
  readonly noiseSize?: number;
  /** Volume object name or UUID. Required for update and remove. */
  readonly object?: string;
  /** Smoke and fire: up to 16 mesh objects that gas flows around, as names or as objects with settings. Replaces the present list. A listed object keeps the settings you leave out. */
  readonly obstacles?: readonly unknown[];
  /** Sides of the box that gas leaves through. */
  readonly openSides?: readonly ("left" | "right" | "bottom" | "top" | "back" | "front")[];
  /** Middle of the box, relative to its parent. By default add stands the box on the ground at the origin. */
  readonly position?: Vector;
  /** Another number gives other whirls or patches. */
  readonly seed?: number;
  /** Sides of the box in meters, each 0.1 to 100. Default [2.5, 3, 2.5], or [2, 3, 2] for fog. A box that would hold too many cells gets fewer, unless you pass cells. */
  readonly size?: Vector;
  /** First baked frame. Default 0. */
  readonly startFrame?: number;
  /** Keeps small whirls alive, 0 to 10. */
  readonly swirl?: number;
  /** Color of the hottest flames in kelvin, 500 to 20000. */
  readonly temperature?: number;
  /** Strength of random pushes, meters per second squared. */
  readonly turbulence?: number;
  /** How fast smoke of density 1 pulls itself down, meters per second squared. */
  readonly weight?: number;
}

export interface VolumeBakeTool {
  /** Operation */
  readonly action: "run" | "cancel" | "clear" | "status";
  /** Smoke or fire object, by name or UUID. */
  readonly object: string;
  /** run: false answers at once and bakes in the background. If the document changes meanwhile, the bake is kept and shows as outOfDate. Default true. */
  readonly wait?: boolean;
}

export interface VolumeConvertTool {
  /** One smoke or fire object, or one or more meshes that become a single fog. */
  readonly objects: readonly string[];
  /** Cells along the longest side, 16 to 160. Default 80 for a mesh and 96 for fog. */
  readonly detail?: number;
  /** Scene frame to use. Default 0, or the last baked frame of smoke and fire. */
  readonly frame?: number;
  /** Hide the original (default true). */
  readonly hideSource?: boolean;
  /** Smoke and fire: share that ends up inside the mesh, 0.05 to 0.995. Default 0.85. More takes in thin wisps. */
  readonly keep?: number;
  /** Smoke and fire: how often it is softened first, 0 to 12. Default 2. */
  readonly smoothing?: number;
  /** Meshes: 0 is a crisp outline and 1 a soft cloud. Default 0.3. */
  readonly softness?: number;
}

export interface CameraEditTool {
  /** set changes the camera. inspect only reports it. */
  readonly action: "set" | "inspect";
  /** Camera name or UUID. */
  readonly camera: string;
  /** Blur what is out of focus. Shows in Realistic pictures. */
  readonly blur?: boolean;
  /** 0.1 to 1024. Smaller blurs more. Portraits use about 1.8. */
  readonly fStop?: number;
  /** Lens in millimeters. Switches a camera without perspective to one with perspective. */
  readonly focalLength?: number;
  /** Meters in front of the camera, at least 0.05. Do not combine with focusObject or focusPoint. */
  readonly focusDistance?: number;
  /** Object name or UUID that stays sharp as it moves. null keeps the present distance. */
  readonly focusObject?: string | null;
  /** A world position to keep sharp. With focusObject the point moves with that object. */
  readonly focusPoint?: Vector;
  /** Lines in the camera view. Replaces the present ones. They never show in renders. */
  readonly guides?: readonly ("thirds" | "center" | "diagonals" | "actionSafe" | "titleSafe")[];
  /** The camera follows orbiting and panning while the app looks through it. */
  readonly moveWithView?: boolean;
  /** The side of the picture that the sensor spans. automatic is the longer side. */
  readonly sensorFit?: "automatic" | "horizontal" | "vertical";
  /** Sensor height in millimeters, 1 to 1000. Full frame is 24. */
  readonly sensorHeight?: number;
  /** Sensor width in millimeters, 1 to 1000. Full frame is 36. */
  readonly sensorWidth?: number;
  /** Lens shift, as a part of the side that the sensor spans. -10 to 10. */
  readonly shiftRight?: number;
  /** Lens shift upward. Keeps tall buildings upright. -10 to 10. */
  readonly shiftUp?: number;
  /** Squeeze of a wide-screen (anamorphic) lens, 0.1 to 10. 2 shows twice the width of the sensor. 1 is an ordinary lens. */
  readonly squeeze?: number;
}

export interface ShapeKeyEditTool {
  /** move_points shapes the key. mirror makes the other side, as Smile Right from Smile Left. build_on makes it add only its difference from another key. solo shows it alone. limit lets it work in one area only. */
  readonly action: "move_points" | "rename" | "reorder" | "duplicate" | "mute" | "solo" | "range" | "mirror" | "blend" | "build_on" | "limit" | "copy" | "clear" | "remove";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Shape key name or UUID. */
  readonly shapeKey: string;
  /** Share to blend. Default 1. */
  readonly amount?: number;
  /** For move_points without points, or limit without group: middle of the area, in the object's space. */
  readonly center?: Vector;
  /** For limit: name or UUID of the vertex group where the key works. Its weights set the soft edge. */
  readonly group?: string;
  /** For limit: true to work everywhere but in the area. Default false. */
  readonly inverted?: boolean;
  /** Highest weight for range, up to 10. Default: as it is. */
  readonly maximum?: number;
  /** Lowest weight for range, from -10. Default: as it is. */
  readonly minimum?: number;
  /** New name for rename. */
  readonly name?: string;
  /** How far the middle of the area moves. */
  readonly offset?: Vector;
  /** For mute, solo and limit. Default true. With limit, false lets the key work everywhere again. */
  readonly on?: boolean;
  /** Other shape key for build_on and blend. Leave out for the base shape. */
  readonly other?: string;
  /** Position in the list for reorder, from 0. */
  readonly place?: number;
  /** For move_points: offsets by vertex ID, as {"12": [0, 0.1, 0]}. */
  readonly points?: Json;
  /** Size of that area. It fades out toward its edge. limit makes a vertex group from it. */
  readonly radius?: number;
  /** Objects that get the key with copy. They need the same points. */
  readonly targets?: readonly string[];
}

export interface FaceSliderEditTool {
  /** add makes sliders for keys that have none. blink turns automatic blinking on or off. glance keys approach, hold and return on a two-axis slider with no keys in this clip. Give clip, arrival frame, x and y. */
  readonly action: "add" | "move" | "glance" | "rename" | "place" | "remove" | "blink";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** With move: write a keyframe into this clip. */
  readonly clip?: string;
  /** Frame of the keyframe. Needs clip. */
  readonly frame?: number;
  /** With move, clip and frame, write face keys without changing the rest expression. Requires an unlayered clip and undriven slider. */
  readonly keyOnly?: boolean;
  /** New name for rename. */
  readonly name?: string;
  /** With blink: true to blink by itself, false to stop. */
  readonly on?: boolean;
  /** New place in the object's space for place. */
  readonly position?: Vector;
  /** Shape keys for add. Default all. A left and a right key share one pad. */
  readonly shapeKeys?: readonly string[];
  /** Slider name or UUID. Needed for every action but add and blink. */
  readonly slider?: string;
  /** Knob from -1 (left) to 1 (right) for move. Default: as it is. */
  readonly x?: number;
  /** Knob from -1 (down) to 1 (up) for move. Default: as it is. */
  readonly y?: number;
}

export interface MeshPaintColorsTool {
  /** fill colors whole meshes or the given faces. stroke paints along points on the surface. inspect reports the layers and the most common colors. */
  readonly action: "fill" | "stroke" | "inspect";
  /** The meshes to color, in one undo step. */
  readonly objects: readonly string[];
  /** sRGB color, each 0 to 1. Needed for fill, and for stroke unless it erases or smooths. */
  readonly color?: Vector;
  /** Color only these faces. Works with one object. */
  readonly faceIDs?: readonly number[];
  /** For stroke: the part of the radius at full strength, 0 to 1 (default 0.5). */
  readonly hardness?: number;
  /** 0 to 1. Paints how heavy the ink lines of an anime look are, in place of a color: 1 leaves them alone, 0 takes them away. The surface keeps its color. */
  readonly lineWeight?: number;
  /** For stroke: paint the other side too, across the object's X axis (default false). */
  readonly mirror?: boolean;
  /** For stroke: paint puts down color, erase brings the plain material back, smooth blends neighbors (default paint). */
  readonly mode?: "paint" | "erase" | "smooth";
  /** Name of a color of the project palette, in place of color. The paint then follows the palette and its looks. */
  readonly paletteColor?: string;
  /** For stroke: 1 to 4096 points in meters, in order. */
  readonly points?: readonly Vector[];
  /** For stroke: brush radius in meters. */
  readonly radius?: number;
  /** For stroke: 0 to 1 (default 1). */
  readonly strength?: number;
  /** For stroke: give each face one flat color, the usual low-poly look (default false). */
  readonly wholeFaces?: boolean;
}

export interface InspectBlendTool {
  /** Path to the local .blend file to inspect. */
  readonly path: string;
}

export interface ConvertBlendTool {
  /** Path for a new .macpoly project. Existing files are refused. */
  readonly destination: string;
  /** Path to the local .blend file. */
  readonly path: string;
  /** Accept reviewed conversion losses (default false). Required for library access. */
  readonly acceptLosses?: boolean;
  /** Optional authorized folder containing the project and direct linked Blender libraries. Omit to leave libraries closed. */
  readonly libraryRoot?: string;
}

export interface ImportSceneTool {
  /** Files to read, at most 64. */
  readonly paths: readonly string[];
  /** Default import. inspect reads the files and changes nothing. */
  readonly action?: "import" | "inspect";
  /** With earlier replace, also add objects that only the file has now (default true). */
  readonly addNew?: boolean;
  /** What one unit of an Alembic file is (default meters). */
  readonly alembicUnit?: "meters" | "centimeters" | "millimeters";
  /** What to do when a file was imported before: add another copy (default), or replace the earlier import. replace fails when there is none. Characters keep moves made in the scene, fitted to the new body. Shape keys keep their sliders, and clothes and hair from MacPoly are fitted again. */
  readonly earlier?: "add" | "replace";
  /** With earlier replace, for shapes that were changed in the scene since the import: ask fails and names them (default), keep leaves them, replace takes the shape from the file. */
  readonly editedHere?: "ask" | "keep" | "replace";
  /** Replace the current document instead of adding to it (default false). */
  readonly replaceScene?: boolean;
  /** Folder that linked images and layers may be read from. */
  readonly root?: string;
  /** Leave out skeletons, shape keys and all motion (default false). */
  readonly staticOnly?: boolean;
  /** Versions to use, by the id that inspect reports, such as {"/Car{color}": "red"}. */
  readonly versions?: Json;
}

export interface MotionCacheTool {
  /** Operation */
  readonly action: "record" | "open" | "save" | "set" | "remove" | "inspect";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Seconds before the motion starts. */
  readonly delay?: number;
  /** Last frame to record or save. Default: end of the active clip. */
  readonly endFrame?: number;
  /** The .pc2 or .mdd file for open and save. save does not replace a file. */
  readonly path?: string;
  /** Whether the motion plays. */
  readonly playing?: boolean;
  /** Start again at the end. */
  readonly repeats?: boolean;
  /** 0.001 to 1000. */
  readonly speed?: number;
  /** First frame to record or save. Default: start of the active clip. */
  readonly startFrame?: number;
  /** Which way is up in the file (default automatic for open, y for save). */
  readonly upAxis?: "automatic" | "y" | "z";
}

export interface AssetLibraryTool {
  /** list and use local assets, mark or unmark project assets, onlineSearch catalogs, onlineUse downloaded assets, credits for imported models, discover across providers, planScene and buildScene. */
  readonly action: "list" | "use" | "mark" | "unmark" | "onlineSearch" | "onlineUse" | "credits" | "discover" | "planScene" | "buildScene";
  /** use: name or ID from list. onlineUse: exact asset ID from onlineSearch. */
  readonly asset?: string;
  /** onlineSearch: filter by the asset type reported by the catalog. */
  readonly assetType?: "model" | "material" | "environment" | "character" | "animation" | "pack";
  /** mark: who made it. */
  readonly author?: string;
  /** list: only this catalog and those inside it. mark: where to file it, such as Furniture/Chairs. */
  readonly catalog?: string;
  /** onlineSearch: exact category from the catalog. */
  readonly category?: string;
  /** mark and unmark: name or ID of a collection. */
  readonly collection?: string;
  /** onlineSearch: nextCursor from the previous live Sketchfab page. */
  readonly cursor?: string;
  /** onlineUse: allow downloading missing assets after checking size and license. Default false. */
  readonly download?: boolean;
  /** onlineSearch: list only models already on this Mac. */
  readonly downloadedOnly?: boolean;
  /** buildScene: frame placed models with a new active camera. Default true. */
  readonly frameScene?: boolean;
  /** mark and unmark: name or ID of a node group, from geo_group_list. It then stays in the project when no object uses it. */
  readonly group?: string;
  /** Project or folder on disk to look in. Leave it out for this project and the artist's own libraries. */
  readonly library?: string;
  /** Filter or restrict use by license. Commercial includes CC0 and CC BY. */
  readonly license?: "all" | "commercial" | "cc0" | "attribution";
  /** onlineSearch: 1 to 50 results, default 20. */
  readonly limit?: number;
  /** onlineSearch: send search and category to Sketchfab. Default false searches local metadata only. */
  readonly live?: boolean;
  /** mark and unmark: name or ID of a material. */
  readonly material?: string;
  /** onlineSearch: maximum length in meters of the model’s longest side. */
  readonly maxSize?: number;
  /** use: reuse shares what is already here, append copies everything, link keeps it connected to its project. Default reuse. */
  readonly method?: "reuse" | "append" | "link";
  /** mark and unmark: object whose geometry nodes are meant. */
  readonly nodes?: string;
  /** use or onlineUse: direction the surface there faces. Default is up. */
  readonly normal?: Vector;
  /** use or onlineUse: mesh object that gets a material, geometry nodes, a node group or a pose. mark and unmark: the object. */
  readonly object?: string;
  /** onlineSearch: skip this many matches, default 0. */
  readonly offset?: number;
  /** onlineSearch: exact game pack name from the packs list. */
  readonly pack?: string;
  /** mark: true draws the picture again, also over one that the artist chose. The first mark always draws one. */
  readonly picture?: boolean;
  /** onlineUse: place 1–16 models together instead of giving a single asset. At most 512 MiB of distinct source assets. */
  readonly placements?: readonly ({ readonly asset: string; readonly normal?: Vector; readonly position?: Vector; })[];
  /** buildScene: reviewed plan ID from planScene with the same text and license. */
  readonly planID?: string;
  /** mark and unmark: name or ID of a saved pose of an armature. */
  readonly pose?: string;
  /** use or onlineUse: point in world meters that a model stands on. Default is the middle of the ground. */
  readonly position?: Vector;
  /** Provider ID. Defaults to the first provider. onlineSearch lists all providers. */
  readonly provider?: string;
  /** Online texture resolution in K. Omit to use the recommended size. Only applies to assets with resolution choices. */
  readonly resolutionK?: number;
  /** list or onlineSearch: match words. discover: semantic query. planScene and buildScene: same scene description in English. */
  readonly search?: string;
  /** onlineUse: retarget an animation to this armature. use: armature that gets a pose, by name or ID. Otherwise the one that moves object. */
  readonly skeleton?: string;
  /** use or onlineUse: material slot of the object, from 0. Default 0. */
  readonly slot?: number;
  /** mark: a short description. */
  readonly summary?: string;
  /** mark: words to find it by. */
  readonly tags?: readonly string[];
  /** mark and unmark: true for the sky, light and finish of the scene. */
  readonly world?: boolean;
}

export interface ObjectAttachToBoneTool {
  /** attach holds it always, detach frees it for good, pick_up and let_go add keys at 'frame', list changes nothing. Each change is one undo step. */
  readonly action: "attach" | "detach" | "pick_up" | "let_go" | "list";
  /** attach and pick_up: name or ID of the bone, such as Hand.R. */
  readonly bone?: string;
  /** Name or ID of the skinned character or its armature. Needed for attach and pick_up when more than one has such a bone. list: only this one. */
  readonly character?: string;
  /** Animation name or ID. Default the active one. pick_up and let_go create one if there is none, and add a layer called Props to one made of strips. */
  readonly clip?: string;
  /** pick_up and let_go: the frame it happens at. attach, detach and list: the pose to go by. Default 0. */
  readonly frame?: number;
  /** Name or ID of the object to attach. Required except for list. */
  readonly object?: string;
  /** attach and pick_up: keep leaves the object where it is, bone puts its origin on the bone's head with its Y axis along the bone, hand lays its handle into the closed hand with the blade up, whatever pose shows. For hand, the object's origin should be the middle of its handle. Default keep. */
  readonly place?: "keep" | "bone" | "hand";
}

export interface ObjectRuleSetTool {
  /** Name or ID of the object that the rule moves. */
  readonly object: string;
  /** keepDistance, matchObject and moveInStepWith: name or ID of a bone of the character 'target'. */
  readonly bone?: string;
  /** Animation name or ID for the pose to go by. Default the active one. */
  readonly clip?: string;
  /** Edit this rule instead of adding one. Settings that are left out stay. See constraint_list. */
  readonly constraintID?: string;
  /** Whether the rule is on. Default true. */
  readonly enabled?: boolean;
  /** The pose to go by for the distance, for followMix and for the result. Default 0. */
  readonly frame?: number;
  /** stayOnSurface: meters between the underside of the object and the surface. 0 touches (default). Things without a mesh, such as empties, are measured from their pivot. For the goal of a foot, the default lets its sole touch. */
  readonly gap?: number;
  /** moveInStepWith: go on in proportion before the start and after the end. Default false, so it stops there. */
  readonly goesOn?: boolean;
  /** stayOnSurface: surfaces higher than this above the object are passed by, such as a roof. 0 or less always takes the highest surface (default). */
  readonly headroom?: number;
  /** Strength from 0 to 1. Default 1. It can have keys. */
  readonly influence?: number;
  /** limitScale: largest scale [x, y, z]. */
  readonly largest?: Vector;
  /** stayOnSurface: turn the object to the slope. Default false, but true for the goal of a foot, which then tilts with it. */
  readonly leans?: boolean;
  /** keepDistance: meters between the two origins. Default the distance at 'frame'. */
  readonly length?: number;
  /** stayOnSurface: height of the floor without a target. For ride, also the height that its ups and downs count from. Default 0, or the height of the ankle when the goal of a foot rides. Switching the way of a foot fits 'gap' and 'level', so that it stays as high as it was. */
  readonly level?: number;
  /** followMix: up to 8 things to follow together. They take the place of the parent, and the object stays where it is at 'frame'. */
  readonly members?: readonly ({ readonly target: string; readonly bone?: string; readonly share?: number; })[];
  /** moveInStepWith: what the object does in answer. */
  readonly result?: { readonly axis?: "x" | "y" | "z"; readonly end?: number; readonly kind?: "move" | "turn" | "size"; readonly start?: number; };
  /** The kind of rule. Required for a new one. */
  readonly rule?: "keepDistance" | "stayOnSurface" | "matchObject" | "limitScale" | "followMix" | "moveInStepWith";
  /** keepDistance: the only axis of its parent it slides along, as a piston does. none lets it move freely (default). */
  readonly slide?: "none" | "x" | "y" | "z";
  /** limitScale: smallest scale [x, y, z]. */
  readonly smallest?: Vector;
  /** moveInStepWith: the movement of the target that drives it. */
  readonly source?: { readonly axis?: "x" | "y" | "z"; readonly end?: number; readonly kind?: "move" | "turn" | "size"; readonly start?: number; };
  /** What it follows: name or ID of an object, or of a character when 'bone' is given. For stayOnSurface the ground; without one it is a level floor. */
  readonly target?: string;
  /** keepDistance: rod keeps it exactly (default), rope at most, bumper at least. stayOnSurface: rest stands on it (default), neverThrough is free above it, ride keeps its own ups and downs, such as steps. */
  readonly way?: "rod" | "rope" | "bumper" | "rest" | "neverThrough" | "ride";
  /** stayOnSurface: how wide it stands in meters. The slope is taken over this width. Default 0.1, or the length of a foot. */
  readonly width?: number;
}

export interface GameAssetSetTool {
  /** Mesh objects to set up alike. */
  readonly objects: readonly string[];
  /** Collision shapes, up to 64. A box, sphere or capsule without any sizes fits the mesh and follows it when the mesh changes later. With a size, center or turn it stays as given. Replaces the present shapes, and [] removes them. For an arch, a hut or a chair use game_asset_hollow. */
  readonly collision?: readonly ({ readonly shape: "box" | "sphere" | "capsule" | "convex" | "mesh"; readonly center?: Vector; readonly height?: number; readonly object?: string; readonly radius?: number; readonly rotationDegrees?: Vector; readonly size?: Vector; })[];
  /** Share of the screen height below which nothing is drawn. 0 never hides. Needs a level. */
  readonly hideBelow?: number;
  /** LOD1 onwards, most detailed first, up to 7. LOD0 is the object itself. Replaces the present levels, and [] removes them. A good start is [{"triangles":0.5},{"triangles":0.25},{"triangles":0.125}]. */
  readonly levels?: readonly ({ readonly below?: number; readonly keepBorders?: boolean; readonly object?: string; readonly triangles?: number; })[];
  /** How many pixels the longest side of the object covers on screen when it is closest, 16 to 8192. Decides how large its images need to be, see game_asset_textures. 0 goes back to the default of 1080. */
  readonly screenPixels?: number;
}

export interface GameAssetTexturesTool {
  /** Mesh objects whose images to bring down, each with everything below it. */
  readonly objects: readonly string[];
}

export interface GameAssetCheckTool {
  /** Animation clips to include, such as ["Idle", "Walk"]. The first one becomes the main clip. By default all clips, and [] includes none. */
  readonly clips?: readonly string[];
  /** The engine that will read the file. gltf keeps to the open glTF extensions. */
  readonly engine?: "gltf" | "unreal" | "unity" | "godot";
  /** File format. By default fbx for unreal and unity, glb for godot and gltf. */
  readonly format?: "fbx" | "glb" | "gltf";
  /** Objects to check, each with everything below it. By default all objects with detail levels, collision, or textures or light that were baked. */
  readonly objects?: readonly string[];
}

export interface GameAssetExportTool {
  /** The engine that will read the file. gltf keeps to the open glTF extensions. */
  readonly engine: "gltf" | "unreal" | "unity" | "godot";
  /** Objects to export, each with everything below it. An empty that holds the parts makes one asset. */
  readonly objects: readonly string[];
  /** Write no file when one object is refused. Default false. */
  readonly allOrNothing?: boolean;
  /** Losses you accept, by the codes that game_asset_check reports. */
  readonly allowLoss?: readonly ("lighting" | "optics" | "materials" | "animation" | "hierarchy")[];
  /** Put each object's pivot at the origin of its file, wherever it stands in the scene. Needs outputDirectory. Default false. */
  readonly atOrigin?: boolean;
  /** Write the automatic blinking of characters into the clips. Use false when the game blinks the eyes itself. Default true. */
  readonly blinking?: boolean;
  /** Animation clips to include, such as ["Idle", "Walk"]. The first one becomes the main clip. By default all clips, and [] includes none. */
  readonly clips?: readonly string[];
  /** Write up to eight bones for each point instead of the four strongest. For GLB, glTF and FBX, and only for engines that read eight. An engine that reads four bends those points differently. Default false. */
  readonly eightBones?: boolean;
  /** File format. By default fbx for unreal and unity, glb for godot and gltf. */
  readonly format?: "fbx" | "glb" | "gltf";
  /** Freeze this frame instead of including the clips. */
  readonly frame?: number;
  /** Put all plain colors into one small picture, so that they share one material and a game draws an object with fewer calls. The scene stays as it is. Glass, glow, textures and painted parts keep their own material, and FBX only joins equal roughness and metal. Objects stay separate. Default false. */
  readonly joinColors?: boolean;
  /** Folder for one file per object. Made when it is not there. */
  readonly outputDirectory?: string;
  /** One file for all objects, ending in the format's own extension. */
  readonly outputPath?: string;
  /** Replace files that are already there. Default false. */
  readonly overwrite?: boolean;
  /** Give objects with light in their points (light_bake) unlit materials, so that lamps in the engine do not light them twice. GLB and glTF only. Glowing and glass materials stay as they are. Default false. */
  readonly unlit?: boolean;
}

export interface GameAssetFarPictureTool {
  /** Mesh objects, each drawn on its own. */
  readonly objects: readonly string[];
  /** Share of the screen height below which the cards are shown, above 0 and below 1. Default 0.1, or less when the level before needs it. Larger values make larger images. */
  readonly below?: number;
  /** Upright cards, 1 to 3, each seen from both sides. Default 2. Use 1 for something flat and 3 for something round. */
  readonly cards?: number;
  /** Add a card for a camera that looks down. Default false. */
  readonly fromAbove?: boolean;
}

export interface GameAssetHollowTool {
  /** Mesh objects, each fitted on its own. */
  readonly objects: readonly string[];
  /** Keep boxes and other collision shapes that are already there, and replace only earlier fitted hulls. Default false replaces all. */
  readonly keepOthers?: boolean;
  /** Most hulls per object, 1 to 64. Default 16. Fewer are used when they are enough. */
  readonly limit?: number;
}

export interface GameAssetPaletteTool {
  /** Swatches to change. */
  readonly colors?: readonly ({ readonly swatch: number; readonly color?: string; readonly metallic?: number; readonly roughness?: number; })[];
  /** Mesh objects to move to the palette. Leave out to only change colors. */
  readonly objects?: readonly string[];
  /** Name of the shared material. Default Palette. Use the same name to add to it. */
  readonly palette?: string;
}

export interface ProjectPaletteTool {
  /** Gather the plain materials and painted colors of the project into the palette. They keep their look and follow the palette from then on. */
  readonly collect?: boolean;
  /** Colors to add or change. */
  readonly colors?: readonly ({ readonly name: string; readonly color?: string; readonly looks?: readonly ({ readonly look: string; readonly color?: string; readonly metallic?: number; readonly roughness?: number; })[]; readonly metallic?: number; readonly remove?: boolean; readonly rename?: string; readonly roughness?: number; })[];
  /** Meshes or faces to paint with a palette color, on their points. */
  readonly fills?: readonly ({ readonly color: string; readonly object: string; readonly faces?: readonly number[]; })[];
  /** Materials that follow a color. They take its color, roughness and metal. */
  readonly links?: readonly ({ readonly material: string; readonly color?: string; })[];
  /** The look that the project shows from now on. */
  readonly look?: string;
  /** Looks to add or change. They are handled before the colors. */
  readonly looks?: readonly ({ readonly name: string; readonly like?: string; readonly remove?: boolean; readonly rename?: string; })[];
  /** Remove the whole palette. Everything keeps the colors it has. */
  readonly remove?: boolean;
}

export interface MeshBevelTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Bevel width in meters. */
  readonly width: number;
  /** Tolerance for faceDirection (default 35). */
  readonly angleToleranceDegrees?: number;
  /** How strips meet at a corner (default smooth). */
  readonly corner?: "smooth" | "flat" | "point";
  /** Explicit edge IDs to bevel. */
  readonly edgeIDs?: readonly number[];
  /** Select edges of faces matching direction (+X,-X,+Y,-Y,+Z,-Z) or 'all' for all edges. */
  readonly faceDirection?: string;
  /** The part in words, such as "top rim" or "vertical edges". See mesh_select_faces. */
  readonly part?: string;
  /** Shape of the curve: 0 hollow, 0.25 straight, 0.5 round, 1 square (default 0.5). */
  readonly profile?: number;
  /** Number of bevel profile segments, 1 to 32 (default 1). */
  readonly segments?: number;
}

export interface MeshReshapeTool {
  /** push_pull: Move the selection the same distance away from its center, or toward it. shear: Slant the selection along one axis. solidify_faces: Turn the selected faces into a panel with thickness. wireframe_faces: Turn the selected faces into bars along their edges. bevel_vertices: Cut the selected points off, or round them. */
  readonly action: "push_pull" | "shear" | "solidify_faces" | "wireframe_faces" | "bevel_vertices";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** shear: World axis along which the movement grows. Default y. */
  readonly across?: "x" | "y" | "z";
  /** shear: How far the selection leans. Degrees from -89 to 89, default 15.0. */
  readonly angle?: number;
  /** shear: World axis along which the points move. Default x. */
  readonly axis?: "x" | "y" | "z";
  /** bevel_vertices: Fill the corner with a rounded patch or with one face. Default smooth. */
  readonly corner?: "smooth" | "flat";
  /** push_pull: Away from the center, or toward it with a negative value. Meters, default 0.1. */
  readonly distance?: number;
  /** Edges for push_pull, shear. Without IDs the current selection is used. */
  readonly edgeIDs?: readonly number[];
  /** Faces for push_pull, shear, solidify_faces, wireframe_faces. Without IDs the current selection is used. */
  readonly faceIDs?: readonly number[];
  /** The part in words, such as "top", "top rim" or "points of top". See mesh_select_faces. */
  readonly part?: string;
  /** bevel_vertices: 0 is hollow, 0.25 straight, 0.5 round and 1 square. Default 0.5. */
  readonly profile?: number;
  /** bevel_vertices: Faces across the curve. From 1 to 32, default 1. */
  readonly segments?: number;
  /** solidify_faces: Inward, or outward with a negative value. Meters, default 0.05. wireframe_faces: Inward, or outward with a negative value. Meters, default 0.05. */
  readonly thickness?: number;
  /** Vertices for push_pull, shear, bevel_vertices. Without IDs the current selection is used. */
  readonly vertexIDs?: readonly number[];
  /** wireframe_faces: Width of the bars along each edge. Meters, default 0.05. bevel_vertices: Distance along each edge from the point. Meters, default 0.08. */
  readonly width?: number;
}

export interface MeshOpenTool {
  /** rip: Tear the surface open along the selected edges, or at the selected points. intersect: Cut the selected faces where they cross the rest of the mesh, or join the two. offset_edge_loops: Add an edge loop on both sides of the selected edges. */
  readonly action: "rip" | "intersect" | "offset_edge_loops";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** rip: Choose another pair of edges to open at the point. From 0 to 63, default 0. */
  readonly direction?: number;
  /** rip: How far one side moves. A negative value moves the other side. Meters, default 0.05. */
  readonly distance?: number;
  /** Edges for rip, offset_edge_loops. Without IDs the current selection is used. */
  readonly edgeIDs?: readonly number[];
  /** Faces for intersect. Without IDs the current selection is used. */
  readonly faceIDs?: readonly number[];
  /** rip: Close the gap with new faces. Default false. */
  readonly fill?: boolean;
  /** intersect: Only cut edges, join both parts, take the selected part away, or keep what lies in both. All but Cut need closed parts. Default cut. */
  readonly keep?: "cut" | "combine" | "subtract" | "keep overlap";
  /** The part in words, such as "top", "top rim" or "points of top". See mesh_select_faces. */
  readonly part?: string;
  /** intersect: Also open the surface along the cut. Works with Cut. Default false. */
  readonly separate?: boolean;
  /** Vertices for rip. Without IDs the current selection is used. */
  readonly vertexIDs?: readonly number[];
  /** offset_edge_loops: Distance from the selected edges to the new loops. Meters, default 0.05. */
  readonly width?: number;
  /** intersect: Cut the selected faces with each other instead of with the rest. Works with Cut. Default false. */
  readonly within?: boolean;
}

export interface MeshSimplifyTool {
  /** collapse: Shrink each connected group of selected edges or faces to one point. delete_loop: Remove edge loops and join the faces on both sides. dissolve_flat: Remove edges and points where the surface is nearly flat. triangles_to_quads: Pair adjoining triangles into quads. reduce_subdivision: Undo even subdivision to get a coarser mesh. */
  readonly action: "collapse" | "delete_loop" | "dissolve_flat" | "triangles_to_quads" | "reduce_subdivision";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** dissolve_flat: Largest bend that still counts as flat. Degrees from 0 to 180, default 5.0. */
  readonly angle?: number;
  /** triangles_to_quads: Keep edges where the vertex colors do not meet. Default true. */
  readonly compareColors?: boolean;
  /** triangles_to_quads: Keep edges between materials. Default true. */
  readonly compareMaterials?: boolean;
  /** triangles_to_quads: Keep seam edges. Default true. */
  readonly compareSeams?: boolean;
  /** triangles_to_quads: Keep sharp edges. Default true. */
  readonly compareSharp?: boolean;
  /** triangles_to_quads: Keep edges where the UVs do not meet. Default true. */
  readonly compareUVs?: boolean;
  /** Edges for collapse, delete_loop, dissolve_flat, reduce_subdivision. Without IDs the current selection is used, or else the whole mesh for dissolve_flat, reduce_subdivision. */
  readonly edgeIDs?: readonly number[];
  /** triangles_to_quads: Largest bend between two triangles. Degrees from 0 to 180, default 40.0. */
  readonly faceAngle?: number;
  /** Faces for collapse, dissolve_flat, triangles_to_quads, reduce_subdivision. Without IDs the current selection is used, or else the whole mesh for dissolve_flat, triangles_to_quads, reduce_subdivision. */
  readonly faceIDs?: readonly number[];
  /** dissolve_flat: Keep edges between materials and UV islands, and seams, sharp and creased edges. Default true. */
  readonly keepBorders?: boolean;
  /** reduce_subdivision: How many subdivision steps to undo. From 1 to 8, default 1. */
  readonly levels?: number;
  /** The part in words, such as "top", "top rim" or "points of top". See mesh_select_faces. */
  readonly part?: string;
  /** triangles_to_quads: How far a quad corner may be from square. Degrees from 0 to 180, default 40.0. */
  readonly shapeAngle?: number;
  /** Vertices for collapse, dissolve_flat, reduce_subdivision. Without IDs the current selection is used, or else the whole mesh for dissolve_flat, reduce_subdivision. */
  readonly vertexIDs?: readonly number[];
  /** delete_loop: Follow each selected edge around its loop. Default true. */
  readonly whole?: boolean;
}

export interface EdgeSetValuesTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** From 0 to 1. Share of the width of a Bevel modifier whose filter is weight. */
  readonly bevelWeight?: number;
  /** From 0 to 1. How sharp the edges stay under Subdivide. */
  readonly crease?: number;
  /** Edges to change. Without IDs the current edge selection is used. */
  readonly edgeIDs?: readonly number[];
  /** Length of every edge in meters. Connected edges stay centered. */
  readonly length?: number;
  /** The part in words, such as "top rim" or "vertical edges". See mesh_select_faces. */
  readonly part?: string;
}

export interface ObjectSetShapeTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Closed Ends (cylinder, cone). */
  readonly capEnds?: boolean;
  /** Depth in meters (cube, plane). */
  readonly depth?: number;
  /** Detail, 1 to 64 (geoSphere). */
  readonly divisions?: number;
  /** Triangles from Center (circle). */
  readonly fan?: boolean;
  /** Height in meters (cube, cylinder, cone). */
  readonly height?: number;
  /** Turns it into another basic shape, which starts from its usual settings. */
  readonly kind?: "cube" | "plane" | "circle" | "uvSphere" | "geoSphere" | "cylinder" | "cone" | "torus";
  /** Radius in meters (torus). */
  readonly majorRadius?: number;
  /** Thickness in meters (torus). */
  readonly minorRadius?: number;
  /** Sides, 3 to 256 (torus). */
  readonly minorSegments?: number;
  /** Radius in meters (circle, uvSphere, geoSphere, cylinder). */
  readonly radius?: number;
  /** Bottom Radius in meters (cone). */
  readonly radiusBottom?: number;
  /** Top Radius in meters (cone). */
  readonly radiusTop?: number;
  /** Rings, 2 to 256 (uvSphere). */
  readonly rings?: number;
  /** Columns, 1 to 512 (plane). */
  readonly segX?: number;
  /** Rows, 1 to 512 (plane). */
  readonly segZ?: number;
  /** Segments, 3 to 512 (circle, uvSphere, cylinder, cone, torus). */
  readonly segments?: number;
  /** Width in meters (cube, plane). */
  readonly width?: number;
}

export interface SurfaceEditTool {
  /** add: a new surface from a shape or positions. read: its points. set_points: move points or set weights. add_row: more points, same shape. remove_row: fewer points. adjust: smoothness, detail or front side. convert: turn it into an ordinary mesh. */
  readonly action: "add" | "read" | "set_points" | "add_row" | "remove_row" | "adjust" | "convert";
  /** add with positions: points in each row. */
  readonly acrossCount?: number;
  /** 1 to 8 across, below the number of points. 1 is straight, 3 is usual. */
  readonly acrossSmoothness?: number;
  /** 1 to 8 along, below the number of rows. 1 is straight, 3 is usual. */
  readonly alongSmoothness?: number;
  /** Mesh faces between two rows of points, 1 to 64, default 8. */
  readonly detail?: number;
  /** add_row and remove_row: which way the rows are counted. */
  readonly direction?: "across" | "along";
  /** adjust: turn the front to the other side. */
  readonly flipped?: boolean;
  /** add: material name or UUID. */
  readonly material?: string;
  /** add: object name. */
  readonly name?: string;
  /** Surface name or UUID. Needed for every action except add. */
  readonly object?: string;
  /** set_points: point numbers from 0, counted across first, as read returns them. */
  readonly points?: readonly number[];
  /** add: all points of an open surface, row by row, instead of a shape. set_points: one position for each of points. */
  readonly positions?: readonly Vector[];
  /** add_row: the row before the new one, from 0. remove_row: the row to take out. */
  readonly row?: number;
  /** add: starting shape, default patch. */
  readonly shape?: "patch" | "cylinder" | "sphere" | "torus";
  /** add: object position [x,y,z] in meters. */
  readonly translation?: Vector;
  /** One weight per position or point. Above 1 pulls the surface closer. */
  readonly weights?: readonly number[];
}

export interface ModifierShapeTool {
  /** What to add. With 'modifier', the kind it already has. */
  readonly kind: "body" | "build" | "follow" | "hide" | "project" | "relief" | "span" | "triangulate" | "waves";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Name or UUID of an existing modifier to change instead of adding one. */
  readonly modifier?: string;
  /** Settings by kind, in meters, degrees and seconds. relief: image, height, level 0-1, direction outward/x/y/z, repeats, uvLayer. waves: shape rows/rings, height, length, speed, shift, angle, fade, up, center. span: from, to, axis, leaving, arriving (+X, -X, +Y...), bend, sag, roll, stretch. build: order rise/scatter/asMade, axis, reversed, wholeParts, seed, seconds (0 uses progress), start, progress 0-1. follow: targetObject, manner surface/cage/object, strength, reach, smoothing. body: radius, detail, smoothing. project: source, width, aspect, roll, uvLayer. hide and triangulate have none. Objects and pictures are given by UUID. */
  readonly settings?: Json;
}

export interface ModifierLimitTool {
  /** Name or UUID of the modifier. */
  readonly modifier: string;
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Where it works. Omit to leave that as it is. */
  readonly area?: "whole" | "group" | "bone" | "mask" | "height" | "near" | "picture";
  /** height: the object axis that points up (default y). */
  readonly axis?: "x" | "y" | "z";
  /** bone: name or UUID of a bone that moves this mesh. */
  readonly bone?: string;
  /** near: the area ends at this distance in meters (default 1). */
  readonly end?: number;
  /** height: meters in object space where the area begins. */
  readonly from?: number;
  /** near: the area is full within this distance in meters (default 0.2). */
  readonly full?: number;
  /** group: name or UUID of the vertex group. */
  readonly group?: string;
  /** Places that leave the modifier out. An empty list shows it everywhere. */
  readonly hiddenIn?: readonly ("canvas" | "editMode" | "finalRender")[];
  /** picture: name or UUID of a picture in the project. Bright parts are inside. */
  readonly image?: string;
  /** Work everywhere outside the area instead (default false). */
  readonly inverted?: boolean;
  /** near: name or UUID of the object to measure the distance from. */
  readonly near?: string;
  /** height: meters where the area is full. */
  readonly to?: number;
  /** picture: UV map ID. Omit for the main map. */
  readonly uvLayer?: number;
}

export interface ModifierCopyTool {
  /** Object that has the modifiers. */
  readonly from: string;
  /** Objects that receive them, by name or UUID. */
  readonly to: readonly string[];
  /** Names or UUIDs of the modifiers to copy. Omit for all of them. */
  readonly modifiers?: readonly string[];
  /** Remove the modifiers that the other objects have (default false). */
  readonly replace?: boolean;
}

export interface GroupEditTool {
  /** assign gives vertexIDs a weight and makes the group if needed. fill measures the area by height, near or picture. soften gives it a soft edge. */
  readonly action: "list" | "assign" | "fill" | "soften" | "rename" | "remove";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** fill: what to measure. */
  readonly area?: "height" | "near" | "picture";
  /** height: the object axis that points up (default y). */
  readonly axis?: "x" | "y" | "z";
  /** near: the area ends at this distance in meters (default 1). */
  readonly end?: number;
  /** height: meters in object space where the area begins. */
  readonly from?: number;
  /** near: the area is full within this distance in meters (default 0.2). */
  readonly full?: number;
  /** Name or UUID of the group. */
  readonly group?: string;
  /** picture: name or UUID of a picture in the project. Bright parts are inside. */
  readonly image?: string;
  /** rename: the new name. */
  readonly name?: string;
  /** near: name or UUID of the object to measure the distance from. */
  readonly near?: string;
  /** height: meters where the area is full. */
  readonly to?: number;
  /** picture: UV map ID. Omit for the main map. */
  readonly uvLayer?: number;
  /** assign: the vertices. Without IDs the current selection is used. */
  readonly vertexIDs?: readonly number[];
  /** assign: from 0 to 1 (default 1). 0 takes vertices out. */
  readonly weight?: number;
  /** soften: how far the edge fades out, in the object's space. Leave out for a fitting width. Repeat to widen it. */
  readonly width?: number;
}

export interface CompositeGraphTool {
  /** What to do */
  readonly action: "operations" | "inspect" | "look" | "build" | "add" | "insert" | "set" | "pick" | "connect" | "disconnect" | "remove" | "duplicate" | "mute" | "output" | "source" | "tidy" | "activate" | "render" | "clear";
  /** Depth-of-field f-stop (0 = sharp). Defaults to the camera's own, then the project's. */
  readonly apertureFStop?: number;
  /** Path tracer maximum bounces for render (1-16, default 6). */
  readonly bounces?: number;
  /** For source: camera object name or UUID. */
  readonly camera?: string;
  /** For output, with or without node: scene gives the finished picture the exposure and tone mapping of the scene, file leaves the colors of images as they are. Default is file when nothing in the graph is a render. */
  readonly colors?: "scene" | "file";
  /** Remove path tracer noise for render (default true). */
  readonly denoise?: boolean;
  /** For looks with distance: meters from the camera to the subject. Default is measured to objects, or to the middle of the picture. */
  readonly distance?: number;
  /** For render: coarser surfaces, as the canvas shows while something is dragged. Default false. */
  readonly draft?: boolean;
  /** For render: raster is Quick, pathtracer is Realistic. Default pathtracer. */
  readonly engine?: "raster" | "pathtracer";
  /** Focus distance in meters. Defaults to the camera's own, then the project's. */
  readonly focusDistance?: number;
  /** For render, pick and look. Default 0. */
  readonly frame?: number;
  /** Node whose result goes in, for connect. For insert: connect only this node to the new one. */
  readonly from?: string;
  /** For render. Default follows the width. */
  readonly height?: number;
  /** Put the picture in the reply. For look the default is true, for render only without path. */
  readonly includeImage?: boolean;
  /** Input name, for connect and disconnect. connect takes the first one that fits by default, disconnect without it frees all inputs. */
  readonly input?: string;
  readonly inputs?: Json;
  /** For source: view layer name or UUID. */
  readonly layer?: string;
  /** Ready look */
  readonly look?: "studio" | "softGlow" | "cinema" | "crisp" | "noir" | "dreamy" | "depthHaze" | "shallowFocus" | "objectInColor";
  /** Materials of a materialMask. */
  readonly materials?: readonly string[];
  /** Name of a new node, a new name for set, or the name of a source. */
  readonly name?: string;
  /** Several nodes for remove, duplicate and mute, instead of node. */
  readonly names?: readonly string[];
  /** Node name or UUID. */
  readonly node?: string;
  /** For build: all nodes. Inputs may stay open: effects pass their picture on and a missing mask means everywhere. */
  readonly nodes?: readonly ({ readonly name: string; readonly operation: string; readonly inputs?: Json; readonly materials?: readonly string[]; readonly muted?: boolean; readonly objects?: readonly string[]; readonly settings?: Json; })[];
  /** Objects of an objectMask, or what the look objectInColor keeps. */
  readonly objects?: readonly string[];
  /** For activate and mute, default true. For look: whether renders use it. Default is yes, unless activate switched the graph off. */
  readonly on?: boolean;
  /** Operation type from the operations action, such as glare or colorBalance. */
  readonly operation?: string;
  /** PNG file to write, for render. Without it the picture comes back in the reply. */
  readonly path?: string;
  /** For source: project image name or UUID, instead of a render. With node, that node reads the source; without it, the source called name changes for every node that reads it. */
  readonly picture?: string;
  /** Path tracer quality. spp, bounces and denoise still win. */
  readonly quality?: "draft" | "good" | "final";
  /** Only a part of the picture: left, top, width, height, each 0 to 1. Exported passes stay whole. */
  readonly region?: readonly number[];
  /** For render. Path tracing samples, 1 to 1024, default 32. For raster 1 or 4, default 4. */
  readonly samples?: number;
  /** For source: scene name or UUID. */
  readonly scene?: string;
  /** Path tracer: the scene's glow. Default from the project, or true. */
  readonly sceneGlow?: boolean;
  readonly settings?: Json;
  /** Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project. */
  readonly shutter?: number;
  /** For the pathtracer, the same as samples, which wins. */
  readonly spp?: number;
  /** Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting. */
  readonly tameDots?: number;
  /** For render: see-through background. Default false. */
  readonly transparent?: boolean;
  /** For render. Default is the render width of the project. */
  readonly width?: number;
  /** Place of the card. For pick: place in the picture, 0 at the left to 1. */
  readonly x?: number;
  /** Place of the card. For pick: place in the picture, 0 at the top to 1. */
  readonly y?: number;
}

export interface DeliverShotsTool {
  /** What to do */
  readonly action: "create" | "run";
  /** Depth-of-field f-stop (0 = sharp). Defaults to the camera's own, then the project's. */
  readonly apertureFStop?: number;
  /** Path tracer maximum bounces (1-16, default 6). */
  readonly bounces?: number;
  /** false leaves the compositing graph out. true also applies it to EXR files. */
  readonly compositing?: boolean;
  /** Remove path tracer noise (default true). */
  readonly denoise?: boolean;
  /** Render engine (default raster). */
  readonly engine?: "raster" | "pathtracer";
  /** File names with {shot} and {frame}. Default {shot}-{frame}. */
  readonly filename?: string;
  /** Focus distance in meters. Defaults to the camera's own, then the project's. */
  readonly focusDistance?: number;
  /** Frames per second, or its numerator. Default 24. */
  readonly fps?: number;
  /** Such as 1001. Default 1. */
  readonly fpsDenominator?: number;
  /** Default is the render height of the project. */
  readonly height?: number;
  /** For create: the folder in which the new folder is made. */
  readonly outputDirectory?: string;
  /** For run: path to the job.json file. */
  readonly path?: string;
  /** Path tracer quality. spp, bounces and denoise still win. */
  readonly quality?: "draft" | "good" | "final";
  /** For run: continue earlier work. Default false. */
  readonly resume?: boolean;
  /** Raster samples: 1 or 4. */
  readonly samples?: number;
  /** Path tracer: the scene's glow, as in the live view. Default from the project, or true. */
  readonly sceneGlow?: boolean;
  /** For create. */
  readonly shots?: readonly ({ readonly end: number; readonly start: number; readonly camera?: string; readonly clip?: string; readonly cuts?: readonly ({ readonly camera: string; readonly frame: number; })[]; readonly drawing?: boolean; readonly image?: "png" | "exr"; readonly layer?: string; readonly movie?: "mp4H264" | "mp4HEVC" | "proRes422" | "proRes4444"; readonly name?: string; readonly passes?: boolean; readonly scene?: string; })[];
  /** Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project. */
  readonly shutter?: number;
  /** Path tracer samples per pixel (1-4096). Defaults to the project's Realistic settings, or 32. */
  readonly spp?: number;
  /** Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting. */
  readonly tameDots?: number;
  /** Transparent background. Default is the setting of the project. */
  readonly transparent?: boolean;
  /** Name of the output folder. Default Review-01. */
  readonly version?: string;
  /** Default is the render width of the project. */
  readonly width?: number;
}

export interface RenderWorkersTool {
  /** List paired workers. */
  readonly action: "list";
}

export interface RenderDispatchTool {
  /** Check the job or submit a reviewed job. */
  readonly action: "check" | "submit";
  /** Match the selected devices. Mixed assigns separate shots to paired Metal and CUDA/OptiX workers in order. */
  readonly backend: "metal" | "cudaOptix" | "mixed";
  /** Single requires one worker. Pool assigns whole shots in worker order. */
  readonly mode: "single" | "pool";
  /** Path to the authorized job.json from deliver_shots. */
  readonly path: string;
  /** Workers selected from render_workers. */
  readonly workerIDs: readonly string[];
  /** Local tracing is unavailable. Omit or use false. */
  readonly includeLocal?: boolean;
  /** Required for submit. Use the review ID returned by check. */
  readonly reviewID?: string;
  /** Optional submission ID. Reuse it when retrying the same submission. */
  readonly submissionID?: string;
}

export interface RenderJobsTool {
  /** Operation on the render queue. */
  readonly action: "list" | "status" | "pause" | "resume" | "cancel";
  /** Required for all actions except list. */
  readonly jobID?: string;
  /** Path to the authorized job.json. Required for scripts except when listing jobs. */
  readonly path?: string;
}

export interface MeshBudgetTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Triangles to end with. The result has this many or up to a few fewer. */
  readonly triangles: number;
  /** Answer with the counts and change nothing (default false). */
  readonly onlyTell?: boolean;
  /** Parts that keep more detail, such as head and hands. A bone brings the bones below it. mask uses the sculpt mask. */
  readonly protect?: readonly string[];
  /** From 0 to 1 (default 0.8). 1 leaves the protected parts exactly as they are. */
  readonly protection?: number;
  /** Keep left and right alike when they are (default true). */
  readonly symmetric?: boolean;
}

export interface CharacterHandsTool {
  /** Name or UUID of the character or its armature. */
  readonly character: string;
  /** How far to go toward it, 0 to 1. Default 0.5. */
  readonly amount?: number;
  /** Animation name or UUID. Without it the pose holds everywhere: in the still pose and in every clip that moves these fingers. */
  readonly clip?: string;
  /** On top of the pose: -1 opens the fingers, 1 closes them to a fist. Default 0. */
  readonly curl?: number;
  /** With clip: set a key only at this frame, to open or close the hand over time. Without it the pose holds for the whole clip. */
  readonly frame?: number;
  /** With grip: how to hold it. pinch takes it between the tips of thumb and index finger, for cards, letters, flowers, needles, keys or a cup by its handle. between takes it between index and middle finger. around closes the whole hand. The free fingers stay loose, and curl and spread move only them. Default auto: pinch for what is thinner than about a centimeter, otherwise around. */
  readonly grasp?: "auto" | "around" | "pinch" | "between";
  /** Name or UUID of the object to close around, such as a hammer. In a clip each finger stays on it while it moves. */
  readonly grip?: string;
  /** The pose to begin with. hip lays the palm on the side of the waist, on the body or the clothes there, with the elbow out and the fingers forward, hold a hand around a handle, pinch the tips of thumb and index finger together, rest the flat hand as built. Default relaxed, or hold with grip. */
  readonly pose?: "rest" | "relaxed" | "open" | "fist" | "point" | "hip" | "hold" | "pinch";
  /** Which hand. Default both. With grip, a hand that is not near the object only takes the pose. */
  readonly side?: "left" | "right" | "both";
  /** -1 presses the fingers together, 1 fans them out. Default 0. */
  readonly spread?: number;
  /** -1 moves the thumb out to the side, 1 in over the palm. Default 0. */
  readonly thumb?: number;
  /** A second pose to blend with. */
  readonly toward?: "rest" | "relaxed" | "open" | "fist" | "point" | "hip" | "hold" | "pinch";
  /** With grip: bring palm and object together first. What the hand carries settles into its palm and keeps its direction: the hand turns to it. To anything else within reach the hand moves and turns with its arm, such as the second hand on a hammer. With pose hip: move the arm so that the hand rests there, in the clip, or in the still pose without one. Default true. false moves only the fingers. */
  readonly wrist?: boolean;
}

export interface CharacterRuffleTool {
  /** add makes a new one. change needs ruffle, and without settings it fits it again. remove needs ruffle. list shows all with their settings. */
  readonly action: "add" | "change" | "remove" | "list";
  /** Name or UUID of the character, its armature or something it wears. */
  readonly character: string;
  /** Short bloomers under a skirt. They keep hips and upper thighs covered in every pose. On unless turned off. */
  readonly bloomers?: boolean;
  /** How far down the thighs the bloomers under a skirt reach, where 1 is usual. Longer ones cover more when a skirt flies up. 0.8 to 1.9. */
  readonly bloomersLength?: number;
  /** How wide a border in the second color runs along the hem, and along the open edges of a coat or an overskirt. 0 leaves it out. 0.0 to 1.0. */
  readonly border?: number;
  /** The cloth, such as #f0e6d2. */
  readonly color?: string;
  /** Turns a puffed sleeve into one smooth puff with a few slanted folds that start at the shoulder and the elbow. 0 lets all folds run along the arm. 0.0 to 1.0. */
  readonly creases?: number;
  /** How deep each fold is. Deeper folds are also wider and fewer. 0.0 to 1.0. */
  readonly depth?: number;
  /** plain, a folded hem, or lace with holes. */
  readonly edge?: "plain" | "folded" | "lace";
  /** 0 lets folds differ in width, depth and height. 1 makes them all alike. 0.0 to 1.0. */
  readonly evenness?: number;
  /** Which way the short or open side faces, in degrees. 0 is in front, positive goes to the left of the wearer. -180.0 to 180.0. */
  readonly facing?: number;
  /** 0 hangs straight down, 1 stands far out. 0.0 to 1.0. */
  readonly flare?: number;
  /** How many times longer the cloth is than the edge it is gathered to. More gives more folds. 1.1 to 4.0. */
  readonly fullness?: number;
  /** Fine folds that run down from the seam of a skirt or overskirt, and into a puffed sleeve from both its seams. 0 leaves the cloth smooth there. 0.0 to 1.0. */
  readonly gathers?: number;
  /** How deep the lace hangs below the hem, where 1 is usual. Its pattern gets finer or coarser with it. For no lace, choose another edge. 0.2 to 1.5. */
  readonly laceDepth?: number;
  /** Tiers above each other, 1 to 8. */
  readonly layers?: number;
  /** How long it is, where 1 is usual for the place. 0.3 to 2.0. */
  readonly length?: number;
  /** Lets the hems fly up, as in a turn. 0.0 to 1.0. */
  readonly lift?: number;
  /** How much of the way around stays open in front, for an overskirt. Near the end only a ribbon is left, opposite to the open side. 0.0 to 0.92. */
  readonly opening?: number;
  /** Of two ruffles at one place, the one with the higher number lies over the other. With equal numbers the newer one does. 0.0 to 9.0. */
  readonly over?: number;
  /** For add: a skirt at the waist, a collar at the neck, puffed sleeves on both upper arms, or cuffs at both wrists. */
  readonly place?: "waist" | "neck" | "sleeves" | "wrists";
  /** How far the cloth runs out into points at its open ends and behind. 0.0 to 1.0. */
  readonly points?: number;
  /** A picture on the cloth: card suits with gold trim, only the trim, dots, stripes or checks. */
  readonly print?: "none" | "cardSuits" | "trim" | "dots" | "stripes" | "checks";
  /** How much shorter it is in front than behind. 0.0 to 0.8. */
  readonly rise?: number;
  /** Name or UUID of the ruffle to change or remove. */
  readonly ruffle?: string;
  /** Another number gives other folds, 0 to 1000000. */
  readonly seed?: number;
  /** Where a narrow opening begins on its way down, as a share of the length. Layers above it are closed. An opening from 0.3 on is open from the top. 0.0 to 0.9. */
  readonly slit?: number;
  /** How much of the way around the short part reaches. Small values make a slit. 0.15 to 1.0. */
  readonly spread?: number;
  /** How far up it starts, in lengths of a cuff for cuffs. 0 is the usual place. Below 0 a collar sits lower, on the collar of the blouse. -0.5 to 3.0. */
  readonly start?: number;
  /** For skirts that swing: from loose and slow to springy and quick. 0.0 to 1.0. */
  readonly stiffness?: number;
  /** A line of stitches above the edge. */
  readonly stitches?: boolean;
  /** Begin with a finished look, at its own place. Other settings here change it. heavyCloth is an overskirt with broad, uneven folds, coatTails has a split behind. */
  readonly style?: "layeredSkirt" | "cardSkirt" | "overskirt" | "heavyCloth" | "coatTails" | "collar" | "sleeves" | "cuffs";
  /** For skirts: how far they swing behind the hips in moves and settle afterwards. The front stays down. What lies over a skirt goes with it. At 0 they only follow the legs. 0.0 to 1.0. */
  readonly swing?: number;
  /** How far the hems lag behind in a turn. Positive goes to the left of the wearer. -1.0 to 1.0. */
  readonly swirl?: number;
  /** 0 prints hearts, clubs and diamonds at one height. Higher values alternate them between two rows and set them closer together. 0.0 to 1.0. */
  readonly symbolRows?: number;
  /** How large printed hearts, clubs and diamonds are. 1 is the usual size. 0.5 to 1.4. */
  readonly symbolSize?: number;
  /** Printed symbols with places of their own instead of the even ones, up to 60. Each is a text: heart, club, diamond or spade, then tier (1 is the uppermost), angle (0 in front, positive to the wearer's left, -180 to 180), height (0 to 1), size (0.3 to 2) and, if you like, width (0.4 to 1.5, 1 is usual), such as heart 1 -20 0.5 0.8. They always stay whole. An empty list brings back the even ones. */
  readonly symbols?: readonly string[];
  /** Splits a single layer behind into two tails, like those of a coat: how far up the split goes. Points then gives each tail one tip. 0.0 to 0.9. */
  readonly tails?: number;
  /** How much of the length the smooth top layer covers, when there are several layers. 0.15 to 0.8. */
  readonly top?: number;
  /** The most triangles it may have. 0 takes the limit away. If it is too small, the reply names the smallest that works. */
  readonly triangles?: number;
  /** Lace and stitches, such as #fff8e8. */
  readonly trim?: string;
  /** Large, uneven waves in the hems of a skirt or overskirt, with edges that curl up and show the inside. 0.0 to 1.0. */
  readonly waves?: number;
}

export interface CharacterStrapTool {
  /** Name or UUID of the character, its armature or something it wears. Dress it first. */
  readonly character: string;
  /** For a lacing: ends in a bow. */
  readonly bow?: boolean;
  /** For points: true goes back to the first point. */
  readonly closed?: boolean;
  /** 0.5 is light for games, 1 is usual, 2 is for close-ups. */
  readonly detail?: number;
  /** For a corset: how far its lower edge comes to a point in front, in meters. */
  readonly dip?: number;
  /** 0 square to 1 round. */
  readonly edge?: number;
  /** For a lacing: 2 to 40 pairs. */
  readonly eyelets?: number;
  /** Everything on the strap. This list takes the place of the old one. */
  readonly fittings?: readonly ({ readonly kind: "buckle" | "loop" | "rivet" | "ring" | "pouch" | "vial" | "key" | "watch" | "tail"; readonly count?: number; readonly place?: number; readonly size?: number; readonly spacing?: number; })[];
  /** Default strap. lacing is a cord between two rows of eyelets, corset a bodice with boning, sole a thick sole with a heel for a boot. */
  readonly form?: "strap" | "lacing" | "corset" | "sole";
  /** How far up the part: 0 at its lower end to 1 at its upper end. */
  readonly height?: number;
  /** 0 to 24. */
  readonly holes?: number;
  /** Degrees that it leans to the front, -60 to 60. */
  readonly lean?: number;
  /** Such as #6b4a2f. */
  readonly leather?: string;
  /** The color of buckles and hooks. */
  readonly metal?: string;
  /** Name of a new strap. */
  readonly name?: string;
  /** How far the end goes on beyond the buckle, in meters. */
  readonly overlap?: number;
  /** For a corset: 4 to 32. */
  readonly panels?: number;
  /** The part of the body it goes around, or up along with span. */
  readonly part?: "neck" | "chest" | "waist" | "hips" | "corset" | "left_upper_arm" | "right_upper_arm" | "left_forearm" | "right_forearm" | "left_shoulder" | "right_shoulder" | "left_foot" | "right_foot" | "left_thigh" | "right_thigh" | "left_shin" | "right_shin";
  /** Instead of a part: places on the surface that it runs along, in the space of the character. */
  readonly points?: readonly (readonly number[])[];
  /** True takes off the named strap, or all of them when none is named. */
  readonly remove?: boolean;
  /** A ready set. corset is the bodice with three buckled straps. belt is a tool belt with a pouch, vial, key, watch and a long strap with a ring. bracers are wide cuffs with two straps each. boots has soles, lacing and four straps. */
  readonly set?: "corset" | "shoulders" | "belt" | "thigh" | "cuffs" | "bracers" | "boots";
  /** 0 goes around the part. More goes up along it, over this share of the part. A lacing needs it. Over a shoulder: how far down both ends reach. */
  readonly span?: number;
  /** A line of stitches along both edges. */
  readonly stitched?: boolean;
  /** Name or UUID of a strap it wears, to change or remove that one. Without it, a new strap is added. */
  readonly strap?: string;
  /** Degrees that it goes around: 360 closes, less leaves both ends open. turn is then its middle. */
  readonly sweep?: number;
  /** Meters. For a lacing, of the cord. */
  readonly thickness?: number;
  /** The color of stitches and cords. */
  readonly thread?: string;
  /** Degrees that it leans to the side, -60 to 60. */
  readonly tilt?: number;
  /** Where it closes: degrees from the front of the body toward its left. 0 is the front. */
  readonly turn?: number;
  /** Meters. For a lacing, from one row of eyelets to the other. For a corset or a sole, its height. */
  readonly width?: number;
}

export interface MeshPointsTool {
  /** Mesh name or UUID. Its children are not included. */
  readonly object: string;
  /** Go on behind this vertex ID, for long lists. */
  readonly after?: number;
  /** Points as they show at this frame, with pose, shape keys and modifiers. Leave out for the mesh as you edit it. */
  readonly frame?: number;
  /** 1 to 5000 points, default 500. */
  readonly limit?: number;
  /** world (default), or object for its own coordinates. */
  readonly space?: "world" | "object";
  /** Only these. Default all. */
  readonly vertexIDs?: readonly number[];
}

export interface CollectionExportAllTool {
  readonly recipe: { readonly jobs: readonly ({ readonly collection: string; readonly descendants: boolean; readonly format: "glb" | "gltf" | "fbx" | "obj" | "usda" | "usdz"; readonly stem: string; readonly frame?: number; readonly only?: readonly string[]; readonly sidecars?: boolean; })[]; readonly version: number; };
  /** Explicit approvals for this publish only. */
  readonly allowLoss?: readonly ("lighting" | "optics" | "materials" | "animation" | "hierarchy")[];
  /** New directory under an existing parent. Never overwrites. */
  readonly outputDirectory?: string;
}

export interface SceneExamplesTool {
  /** Limit results to one collection. */
  readonly collection?: "featured" | "learn" | "studies";
  /** Words in a title or description. */
  readonly query?: string;
}

export interface SceneInspectTool {
  /** Most objects to return (1-200, default 40). */
  readonly limit?: number;
  /** Only objects with this text in their name, or this id or kind (mesh, light, camera, empty). */
  readonly match?: string;
  /** Objects to skip, to read on (default 0). */
  readonly offset?: number;
}

export interface SceneDiffTool {
  /** Previously captured semanticHash to compare against. */
  readonly baselineHash?: string;
  /** Optional list of object names or UUIDs to diff against. */
  readonly baselineObjects?: readonly string[];
}

export interface ObjectAddPrimitiveTool {
  /** Shape. */
  readonly kind: "cube" | "plane" | "uvSphere" | "geoSphere" | "circle" | "cylinder" | "cone" | "torus";
  /** Cap cylinder/cone ends (default true). */
  readonly capEnds?: boolean;
  /** Plane, in meters. */
  readonly depth?: number;
  /** Geo sphere: pieces along each side of its 20 triangles, 1 to 256 (default 4). */
  readonly divisions?: number;
  /** Circle: triangles around the center instead of one face (default false). */
  readonly fan?: boolean;
  /** Cylinder or cone, in meters. */
  readonly height?: number;
  /** Torus ring, in meters. */
  readonly majorRadius?: number;
  /** Material name or UUID. */
  readonly material?: string;
  /** Torus tube, in meters. */
  readonly minorRadius?: number;
  /** Around the torus tube. */
  readonly minorSegments?: number;
  /** Object name. */
  readonly name?: string;
  /** Meters: sphere, cylinder, cone bottom, torus major. */
  readonly radius?: number;
  /** Cone, in meters. */
  readonly radiusBottom?: number;
  /** Cone, in meters. */
  readonly radiusTop?: number;
  /** Sphere ring count. */
  readonly rings?: number;
  /** Euler XYZ [rx,ry,rz]. */
  readonly rotationDegrees?: Vector;
  /** [sx,sy,sz] or one number. */
  readonly scale?: unknown;
  /** Plane, along X. */
  readonly segX?: number;
  /** Plane, along Z. */
  readonly segZ?: number;
  /** Segments around. */
  readonly segments?: number;
  /** Cube size [x,y,z] or one number, or plane size. */
  readonly size?: unknown;
  /** [x,y,z] in meters. */
  readonly translation?: Vector;
  /** Plane, in meters. */
  readonly width?: number;
}

export interface ObjectAddCameraTool {
  /** Meters (default 1000). */
  readonly farClip?: number;
  /** As for 35 mm film (default 36). */
  readonly focalLengthMM?: number;
  /** Camera name. */
  readonly name?: string;
  /** Meters (default 0.05). */
  readonly nearClip?: number;
  /** Makes an orthographic camera this many meters wide. */
  readonly orthographicWidth?: number;
  /** Place [x,y,z]. */
  readonly position?: Vector;
  /** Render through it (default true). */
  readonly setActive?: boolean;
  /** Point [x,y,z] to look at (default [0,0,0]). */
  readonly target?: Vector;
}

export interface ObjectAddLightTool {
  /** Cast shadows. */
  readonly castsShadows?: boolean;
  /** Linear [r,g,b] (default [1,1,1]). */
  readonly color?: Vector;
  /** Area: meters (default 1.5). */
  readonly height?: number;
  /** Spot (default 20). */
  readonly innerConeDegrees?: number;
  /** Not watts: lux for directional (default 5), candela for point (50) and spot (80); area defaults to 18. Hundreds burn out a small scene. */
  readonly intensity?: number;
  /** Light kind. */
  readonly kind?: "directional" | "point" | "spot" | "area";
  /** Light name. */
  readonly name?: string;
  /** Spot (default 35). */
  readonly outerConeDegrees?: number;
  /** Place [x,y,z]. */
  readonly position?: Vector;
  /** Point and spot: how far the light reaches in meters. */
  readonly range?: number;
  /** Point [x,y,z] to aim at (default [0,0,0]). */
  readonly target?: Vector;
  /** Area: meters (default 2). */
  readonly width?: number;
}

export interface ObjectAddEmptyTool {
  /** Optional empty name. */
  readonly name?: string;
  /** Euler XYZ [rx,ry,rz]. */
  readonly rotationDegrees?: Vector;
  /** [sx,sy,sz] or one number. */
  readonly scale?: unknown;
  /** Translation [x,y,z] in meters. */
  readonly translation?: Vector;
}

export interface ObjectTransformTool {
  /** Object name or UUID. */
  readonly object: string;
  /** Add to the current values (default false). */
  readonly relative?: boolean;
  /** Euler XYZ [rx,ry,rz]. */
  readonly rotationDegrees?: Vector;
  /** [sx,sy,sz] or one number. */
  readonly scale?: unknown;
  /** Translation [x,y,z] in meters. */
  readonly translation?: Vector;
}

export interface ObjectDuplicateTool {
  /** Object name or UUID. */
  readonly object: string;
  /** More objects to copy along, such as a horse with its rider, so the copies stay together. */
  readonly alongside?: readonly string[];
  /** Share the mesh with the original (default false). */
  readonly linked?: boolean;
  /** Name of the copy. */
  readonly newName?: string;
  /** Move the copy by [dx,dy,dz] meters (default 0). */
  readonly offset?: Vector;
}

export interface ObjectReparentTool {
  /** Child object name or UUID. */
  readonly object: string;
  /** Name or UUID of the new parent, or null for the root. */
  readonly parent?: string | null;
  /** Keep its place in the world (default true). */
  readonly preserveWorld?: boolean;
}

export interface ObjectDeleteTool {
  /** Object name or UUID to delete. */
  readonly object: string;
  /** Keep the children and move them up (default false). */
  readonly keepChildren?: boolean;
}

export interface ObjectRenameTool {
  /** New non-empty name. */
  readonly newName: string;
  /** Object name or UUID. */
  readonly object: string;
}

export interface ObjectMakeUniqueTool {
  /** Mesh object name or UUID. */
  readonly object: string;
}

export interface ObjectApplyTransformTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Apply rotation into vertices (default true). */
  readonly rotation?: boolean;
  /** Apply scale into vertices (default true). */
  readonly scale?: boolean;
}

export interface MeshSelectFacesTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Max angle from target direction in degrees (default 35). */
  readonly angleToleranceDegrees?: number;
  /** Instead of words, all faces that look this way. */
  readonly direction?: "+X" | "-X" | "+Y" | "-Y" | "+Z" | "-Z" | "all";
  /** What to select. By default what the words name. */
  readonly kind?: "faces" | "edges" | "points";
  /** The part in words. */
  readonly part?: string;
}

export interface MeshExtrudeTool {
  /** Extrusion distance in meters. */
  readonly distance: number;
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Tolerance for faceDirection (default 35). */
  readonly angleToleranceDegrees?: number;
  /** Direction [dx,dy,dz] instead of the normals. */
  readonly customDirection?: Vector;
  /** Faces that look this way: +X, -X, +Y, -Y, +Z, -Z or all. */
  readonly faceDirection?: string;
  /** Explicit face IDs to extrude. */
  readonly faceIDs?: readonly number[];
  /** Each face along its own normal, without customDirection (default false). */
  readonly individual?: boolean;
  /** The part in words, such as "top" or "front and left". See mesh_select_faces. */
  readonly part?: string;
}

export interface MeshInsetTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Inset border thickness in meters. */
  readonly thickness: number;
  /** Tolerance for faceDirection (default 35). */
  readonly angleToleranceDegrees?: number;
  /** Optional depth offset along face normal (default 0). */
  readonly depth?: number;
  /** AI-ergonomic face selector (+X,-X,+Y,-Y,+Z,-Z,all). */
  readonly faceDirection?: string;
  /** Explicit face IDs to inset. */
  readonly faceIDs?: readonly number[];
  /** Give each face its own border, so the faces need not lie in one plane. Default false. */
  readonly individual?: boolean;
  /** The part in words, such as "top" or "front and left". See mesh_select_faces. */
  readonly part?: string;
}

export interface MeshLoopCutTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Number of cuts (default 1). */
  readonly cuts?: number;
  /** Starting edge ID (defaults to active edge or first mesh edge). */
  readonly edgeID?: number;
  /** Slide factor in [-1, 1] (default 0). */
  readonly slide?: number;
}

export interface MeshSculptStrokeTool {
  /** Sculpt brush kind. */
  readonly brush: "draw" | "smooth" | "grab" | "inflate" | "mask" | "crease" | "pinch" | "clayStrips" | "flatten" | "snakeHook" | "twist" | "elasticGrab" | "scrape" | "clothFold" | "layer" | "blob" | "fill" | "nudge" | "slideRelax" | "multiplaneScrape" | "pose" | "faceSet" | "remesh";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Ordered array of [x,y,z] stroke points. */
  readonly points: readonly Vector[];
  /** Automatically commit triangulation before sculpting if mesh has quads/ngons (default true). */
  readonly autoTriangulate?: boolean;
  /** Enable dynamic topology with this target edge length. Required for remesh. */
  readonly detailSize?: number;
  /** Set that the faceSet brush paints. A new set by default. Invert erases. */
  readonly faceSet?: number;
  /** Invert brush effect (default false). */
  readonly invert?: boolean;
  /** Height of the layer brush in object units. 0 follows the brush size. */
  readonly layerHeight?: number;
  /** Degrees between the planes of multiplaneScrape, 1 to 170 (default 60). */
  readonly planeAngle?: number;
  /** One value in 0 to 1 per point. */
  readonly pressures?: readonly number[];
  /** Leave parts alone automatically. faceSet and connected keep the stroke on the face set or connected part where it starts. openBorders, cavities and edges stay as they are. Pose uses only faceSet and connected. */
  readonly protect?: readonly ("faceSet" | "connected" | "openBorders" | "cavities" | "edges")[];
  /** How strongly cavities and edges are protected, 0 to 1 (default 1). */
  readonly protectAmount?: number;
  /** Axis for radialSymmetryCount (default y). */
  readonly radialSymmetryAxis?: "x" | "y" | "z";
  /** Repeat the stroke this many times around an axis (1-16, default 1). */
  readonly radialSymmetryCount?: number;
  /** Brush radius in meters (default 0.5). */
  readonly radius?: number;
  /** Distance between dabs relative to the radius, 0.05 to 4. */
  readonly spacing?: number;
  /** Built-in grayscale stamp. */
  readonly stamp?: "pores" | "cracks" | "scales" | "fabric" | "rock" | "skin";
  /** Turn of the stamp in degrees. */
  readonly stampAngle?: number;
  /** Picture on disk to use as the stamp instead. White is high. Read at up to 1024 pixels a side. */
  readonly stampPath?: string;
  /** upright repeats the stamp, along turns it with the stroke, rolled prints it like a paint roller, drag places one stamp from the first point with the size and turn of the last (default upright). */
  readonly stampPlacement?: "upright" | "along" | "rolled" | "drag";
  /** Random turn per dab, 0 to 1. */
  readonly stampRandomTurn?: number;
  /** Stamp size relative to the brush, 0.05 to 20 (default 1). */
  readonly stampScale?: number;
  /** Brush strength (default 0.5). */
  readonly strength?: number;
  /** Enable X-axis mirror symmetry (default false). */
  readonly symmetryX?: boolean;
  /** World direction that the viewer looks in. Follows the surface by default. */
  readonly viewDirection?: Vector;
}

export interface MeshInspectTool {
  /** Mesh object name or UUID. */
  readonly object: string;
}

export interface ModifierAddTool {
  /** Modifier kind. */
  readonly kind: "mirror" | "array" | "bevel" | "solidify" | "subdivide" | "simpleDeform" | "displace" | "shrinkwrap" | "transfer" | "lattice" | "weightedNormal" | "weld" | "boolean" | "remesh" | "decimate" | "smooth" | "wireframe" | "screw" | "curve" | "curveArray";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Bevel: smallest angle (default 30). */
  readonly angleDegrees?: number;
  /** Axis of mirror, simpleDeform, screw or shrinkwrap (without it, the nearest surface). curve, curveArray: object axis along the curve (default x). */
  readonly axis?: "x" | "y" | "z";
  /** Project both ways (default true). */
  readonly bidirectional?: boolean;
  /** Mirror: cut off the negative side first (default true). */
  readonly bisect?: boolean;
  /** Boolean operation. */
  readonly booleanOp?: "union" | "difference" | "intersect";
  /** Weld only connected vertices. */
  readonly connectedOnly?: boolean;
  /** Bevel: how strips meet at a corner (default smooth). */
  readonly corner?: "smooth" | "flat" | "point";
  /** Array: copies in all (default 3). curveArray: with count spacing (default 8). */
  readonly count?: number;
  /** Solidify: close the rim (default true). */
  readonly createRim?: boolean;
  /** curve, curveArray: meters before the start (default 0). */
  readonly curveOffset?: number;
  /** simpleDeform mode. */
  readonly deformMode?: "twist" | "bend" | "taper";
  /** curveArray: meters, with distance spacing (default 1). */
  readonly distance?: number;
  /** Turned on (default true). */
  readonly enabled?: boolean;
  /** simpleDeform taper or smooth strength, 0 to 1. */
  readonly factor?: number;
  /** Bevel: edge filter. */
  readonly filter?: "all" | "angle" | "sharp" | "weight";
  /** curveArray: meters between fitted copies (default 0). Negative overlaps them. */
  readonly gap?: number;
  /** Smooth: passes, 1 to 50 (default 3). */
  readonly iterations?: number;
  /** Preserve sharp edges. */
  readonly keepSharp?: boolean;
  /** Lattice: corner of the 2 by 2 by 2 cage, 0 to 7. */
  readonly latticeIndex?: number;
  /** Lattice: how far that corner moves. */
  readonly latticeOffset?: Vector;
  /** Subdivide: levels (0-32, default 1), within the mesh budget. */
  readonly levels?: number;
  /** Longest search distance. 0 is unlimited. */
  readonly maxDistance?: number;
  /** Remesh: largest grid, 16 to 192 (default 96). */
  readonly maxResolution?: number;
  /** Modifier name. */
  readonly name?: string;
  /** Project along the negative axis. */
  readonly negativeDirection?: boolean;
  /** Displace: noise frequency (default 2.5). */
  readonly noiseScale?: number;
  /** Normal weighting. */
  readonly normalMode?: "faceArea" | "cornerAngle" | "faceAreaAndAngle";
  /** Merge nearly equal weights. */
  readonly normalThreshold?: number;
  /** Weight from 1 to 100. */
  readonly normalWeight?: number;
  /** Displace: octaves, 1 to 8 (default 4). */
  readonly octaves?: number;
  /** Array: fixed step per copy [dx,dy,dz]. */
  readonly offset?: Vector;
  /** Same as booleanOp. */
  readonly operation?: "union" | "difference" | "intersection";
  /** Subdivide: hold corner vertices on open boundaries. */
  readonly pinBoundaryCorners?: boolean;
  /** Bevel: cut corners instead of edges (default false). */
  readonly points?: boolean;
  /** Subdivide: keep open boundaries sharp (default true). */
  readonly preserveBoundaries?: boolean;
  /** Bevel: 0 hollow, 0.25 straight, 0.5 round (default), 1 square. */
  readonly profile?: number;
  /** Decimate: share of faces to keep, 0.02 to 1 (default 0.5). */
  readonly ratio?: number;
  /** Array: add multiples of the mesh dimensions. Fixed step defaults to zero when supplied. */
  readonly relativeOffset?: Vector;
  /** Wireframe: struts replace the faces (default true). */
  readonly replaceOriginal?: boolean;
  /** curve, curveArray: turn around the curve (default 0). */
  readonly rollDegrees?: number;
  /** Array: turn per copy [rx,ry,rz]. */
  readonly rotationDegrees?: Vector;
  /** Array: scale per copy [sx,sy,sz]. */
  readonly scale?: Vector;
  /** Spin (screw): rise in meters (default 0). */
  readonly screwOffset?: number;
  /** Displace: seed (default 421). */
  readonly seed?: number;
  /** Bevel: default 2. */
  readonly segments?: number;
  /** Solidify: offset in [-1, 1] (default 0). */
  readonly solidifyOffset?: number;
  /** curveArray: count spreads copies evenly, distance keeps that distance, fit fills the curve. */
  readonly spacing?: "count" | "distance" | "fit";
  /** Spin (screw): steps, 3 to 128 (default 24). */
  readonly steps?: number;
  /** Displace: meters. Shrinkwrap and lattice: 0 to 1. */
  readonly strength?: number;
  /** curve: scale the mesh to the whole length of the curve (default false). */
  readonly stretch?: boolean;
  /** Shrinkwrap: distance from the surface. */
  readonly surfaceOffset?: number;
  /** Same as targetObject. */
  readonly target?: string;
  /** Target mesh of boolean, shrinkwrap or transfer, or the curve to follow. Name or UUID. */
  readonly targetObject?: string;
  /** Solidify: meters (default 0.05). */
  readonly thickness?: number;
  /** Surface attribute. */
  readonly transferChannel?: "uv" | "normal" | "mask" | "materialSlot";
  /** Subdivide: levels in the viewport. */
  readonly viewportLevels?: number;
  /** Remesh: meters (default 0.08). */
  readonly voxelSize?: number;
  /** Mirror: join the seam (default true). */
  readonly weldCenter?: boolean;
  /** Mirror: joins points this near, in meters (default 0.001). */
  readonly weldTolerance?: number;
  /** Bevel: meters (default 0.05). */
  readonly width?: number;
}

export interface ModifierRemoveTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Modifier UUID. */
  readonly modifierID?: string;
  /** Modifier name (used if modifierID omitted). */
  readonly modifierName?: string;
}

export interface ModifierApplyThroughTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Target modifier UUID. */
  readonly modifierID?: string;
  /** Target modifier name (if both omitted, applies all modifiers). */
  readonly modifierName?: string;
}

export interface UVProjectTool {
  /** Projection method. */
  readonly method: "planar" | "box" | "cylindrical";
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Projection axis for planar/cylindrical. */
  readonly axis?: "x" | "y" | "z";
  /** UV scale factor (default 1.0). */
  readonly scale?: number;
}

export interface UVUnwrapAndPackTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Mark seams if none exist, and add cuts where a piece would fold over itself (default true). With false, only the present seams count and pieces may overlap. */
  readonly autoMarkSeams?: boolean;
  /** Island gutter padding in pixels (default 4). */
  readonly paddingPixels?: number;
  /** Target texture resolution for packing padding (default 2048). */
  readonly textureSize?: number;
}

export interface MaterialCreateTool {
  /** Linear [r,g,b] or [r,g,b,a]. */
  readonly baseColor?: readonly number[];
  /** Clearcoat, 0 to 1. */
  readonly clearcoat?: number;
  /** Clearcoat roughness, 0 to 1. */
  readonly clearcoatRoughness?: number;
  /** Rainbow fire, as in a diamond, 0 to 1 (default 0). */
  readonly dispersion?: number;
  /** Default false. */
  readonly doubleSided?: boolean;
  /** Linear [r,g,b]. */
  readonly emissive?: Vector;
  /** Index of refraction (default 1.5). */
  readonly ior?: number;
  /** Thin-film color shift, as on a soap bubble, 0 to 1 (default 0). */
  readonly iridescence?: number;
  /** Film thickness in nanometers, 100 to 1200 (default 420). */
  readonly iridescenceThicknessNM?: number;
  /** Metallic, 0 to 1. */
  readonly metallic?: number;
  /** Material name. */
  readonly name?: string;
  /** Pattern frequency, 0.05 to 100 (default 2.5). */
  readonly patternScale?: number;
  /** Material preset. */
  readonly preset?: "brushedAluminum" | "clearcoatRed" | "frostedGlass" | "matteCeramic" | "warmOak" | "darkStone" | "gold" | "chrome";
  /** Roughness, 0 to 1. */
  readonly roughness?: number;
  /** Normal detail multiplier from 0 to 2. Enables skin. */
  readonly skinDetail?: number;
  /** Use packed roughness texture red as a strength mask. Enables skin. */
  readonly skinMask?: boolean;
  /** Opt in to skin with RGB distances in mm, each 0.05 to 10. Use subsurface for strength. Edit via automation_run material.set, [0,0,0] resets. */
  readonly skinRadiusMM?: Vector;
  /** How wide hard edges look rounded, in scene units, without more triangles: 0.004 for a sword, 0.012 for a crate. texture_set bakes it into the normal map (default 0). */
  readonly softEdges?: number;
  /** Light through skin, wax or leaves, 0 to 1 (default 0). */
  readonly subsurface?: number;
  /** Linear [r,g,b] (default [1, 0.42, 0.22]). */
  readonly subsurfaceColor?: Vector;
  /** Pattern that needs no texture (default none). */
  readonly surfacePattern?: "none" | "marble" | "woodGrain" | "checker" | "brushedMetal" | "terrazzo" | "brick" | "carbonWeave" | "waterRipples" | "hammeredMetal" | "hexMosaic" | "stainedGlass" | "damascusSteel" | "circuitTrace" | "scales" | "herringbone" | "goldFiligree" | "crackedIce" | "knittedFabric" | "cobblestone" | "moroccanZellige" | "obsidianLava" | "aztecCarving" | "bioluminescentCircuit" | "artDecoChevron" | "holographicPrism" | "crackedEarth" | "wovenRattan" | "emeraldMoss" | "celticKnot" | "motherOfPearl" | "porcelainKintsugi" | "bioluminescentRunes" | "terracottaRoofTile" | "bioluminescentCoral" | "venetianPlaster" | "starryOpal" | "quiltedLeather" | "stainedOakPlanks" | "cloisonneEnamel" | "celestialStarfield";
  /** How far light travels in clear material to get the base color, in scene units: thin honey pale, deep honey dark. 0 tints only the surface (default). */
  readonly tintDepth?: number;
  /** Light through glass, 0 to 1. */
  readonly transmission?: number;
}

export interface MaterialAssignTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Material name or UUID, or null for none. */
  readonly material?: string | null;
  /** Slot index (default 0). */
  readonly slot?: number;
}

export interface EnvironmentSetTool {
  /** Ambient/IBL intensity (>= 0). */
  readonly ambientIntensity?: number;
  /** Background, linear [r,g,b]. */
  readonly backgroundColor?: Vector;
  /** Exposure in EV stops. */
  readonly exposureStops?: number;
  /** Final pictures get all the light of a sun in the sky. On in new scenes, off in older projects, which look darker under sunny skies. */
  readonly fullSkyLight?: boolean;
  /** HDRI blur, 0 to 1. */
  readonly hdriBackgroundBlur?: number;
  /** HDRI turn in degrees. */
  readonly hdriRotationDegrees?: number;
  /** Show the HDRI in the background. */
  readonly hdriVisibleInBackground?: boolean;
  /** Lighting preset. */
  readonly preset?: "studio" | "daylight" | "keyFillRim" | "sunset" | "courtyard" | "auroraNight" | "cosmicNebula" | "marsDustSky" | "emeraldForest" | "alpineDawn" | "imperialTwilight" | "tropicalLagoon" | "cyberRainStorm" | "andeanCloudSea" | "goldenSaharaDunes" | "bioluminescentTwilight" | "sunlitCoralAtoll" | "snowyMountainPeak" | "enchantedBiolumForest" | "transparent";
  /** Gentle northern lights for auroraNight (default there). False gives the bright ones of older projects, about ten times the light. */
  readonly softAurora?: boolean;
  /** Sunbeams in haze and fog, 0 to 1. Needs fog and a sun that casts shadows. */
  readonly sunShafts?: number;
  /** Lines of sunlight under water, 0 to 1. New scenes have 1, older projects 0. Needs a sun and a clear material with an IOR near 1.33. */
  readonly waterLight?: number;
}

export interface ClipActionTool {
  /** Operation */
  readonly operation: "inspect" | "migrate" | "set" | "clear" | "bake";
  /** Clip name or UUID, defaults to active. */
  readonly clip?: string;
  readonly settings?: { readonly channels: readonly ({ readonly group: string; readonly handles: readonly ({ readonly incoming: number; readonly keyID: string; readonly outgoing: number; })[]; readonly modifiers: readonly ({ readonly affine?: { readonly offset?: number; readonly scale?: number; }; readonly limit?: { readonly maximum?: number; readonly minimum?: number; }; readonly noise?: { readonly amplitude?: number; readonly hertz?: number; readonly seed?: number; }; readonly stepped?: { readonly ticks?: number; }; readonly wave?: { readonly amplitude?: number; readonly hertz?: number; }; })[]; readonly trackID: string; readonly eases?: readonly ({ readonly curve: { readonly direction: "easeIn" | "easeOut" | "easeInOut"; readonly shape: "sine" | "cubic" | "back" | "bounce" | "elastic"; }; readonly keyID: string; })[]; })[]; readonly layers: readonly ({ readonly id: string; readonly muted: boolean; readonly name: string; readonly solo: boolean; readonly strips: readonly ({ readonly blendIn: number; readonly blendOut: number; readonly clipID: string; readonly end: number; readonly id: string; readonly influence: number; readonly influenceKeys: readonly ({ readonly offset: number; readonly value: number; })[]; readonly mix: "replace" | "add" | "subtract" | "multiply"; readonly muted: boolean; readonly repeats: number; readonly reversed: boolean; readonly sourceEnd: number; readonly sourceStart: number; readonly start: number; readonly slot?: { readonly source: string; readonly target: string; }; })[]; })[]; readonly markers: readonly ({ readonly id: string; readonly name: string; readonly tick: number; readonly camera?: string; })[]; readonly frameRate?: { readonly denominator?: number; readonly numerator?: number; }; readonly tweakStripID?: string; };
}

export interface ClipCreateTool {
  /** Clip name. */
  readonly name: string;
  /** End frame inclusive. By default 47, or the last frame of smoke and fire that goes on longer. */
  readonly endFrame?: number;
  /** Frames per second (1-120, default 24). */
  readonly fps?: number;
  /** Start frame (default 0). */
  readonly startFrame?: number;
  /** Optional seamless loop terminal key frame (e.g. endFrame + 1). */
  readonly terminalKeyFrame?: number;
}

export interface KeyframeInsertTool {
  /** Track channel. */
  readonly channel: "translation" | "rotation" | "scale" | "lightIntensity" | "cameraFocalLength";
  /** Integer frame index. */
  readonly frame: number;
  /** Target object name or UUID. */
  readonly object: string;
  /** Value: [x,y,z] for translation/scale, [rx,ry,rz] Euler degrees or [x,y,z,w] quat for rotation, or scalar for lightIntensity/cameraFocalLength. */
  readonly value: unknown;
  /** Clip name or UUID (defaults to active clip). */
  readonly clip?: string;
  /** Interpolation mode (default linear). */
  readonly interpolation?: "step" | "linear" | "cubicHermite";
}

export interface PoseEvaluateTool {
  /** Clip name or UUID (defaults to active clip). */
  readonly clip?: string;
  /** Frame index to evaluate (default 0). */
  readonly frame?: number;
  /** Optional object name or UUID to inspect in detail. */
  readonly object?: string;
}

export interface RenderFrameTool {
  /** Folder for path tracer passes: albedo, normal and depth (PNG), beauty-linear.tiff. */
  readonly aovDir?: string;
  /** Depth of field (0 = all sharp). Default from the camera, then the project. */
  readonly apertureFStop?: number;
  /** Path tracer: 1-16, default 6. */
  readonly bounces?: number;
  /** Camera name or UUID. */
  readonly camera?: string;
  /** Clip name or UUID. */
  readonly clip?: string;
  /** Denoise traces (default true). */
  readonly denoise?: boolean;
  /** Default raster. */
  readonly engine?: "raster" | "pathtracer";
  /** Estimate time and memory above 4096 px. Ask first. */
  readonly estimateOnly?: boolean;
  /** Meters. Default as for apertureFStop. */
  readonly focusDistance?: number;
  /** Default 0. */
  readonly frame?: number;
  /** Pixels, like width. */
  readonly height?: number;
  /** Include image (default true). */
  readonly includeBase64Image?: boolean;
  /** PNG path. */
  readonly outputPath?: string;
  /** Fitted portrait body name or UUID for portraitMode, portraitLighting or orbit. Film and traced also accept a standalone Head II name or portraitID. Preview only. */
  readonly portraitCharacter?: string;
  /** Optional pathtracer PNG finish using local Blender 5.3 libraries. oidn replaces native denoising, agx replaces tone mapping, oidnAgx does both. Opaque full stills up to 2.5 MP, denoise on, at least 2 spp. No AOVs, motion blur or compositor. */
  readonly portraitFinish?: "oidn" | "agx" | "oidnAgx";
  /** With portraitCharacter and clip, audition the fitted rig’s static lamp intensities on the requested take. Preview only. Omit viewLight. */
  readonly portraitLighting?: "studio" | "sun" | "side";
  /** For standalone or fitted Head II, use portraitCharacter, camera and clip. Film uses sceneLit raster. Traced matches the native 512 × 640 preview with eight samples, four bounces and native denoising. Omit engine, size, sample, shading, finish and lighting overrides. Other fitted portraits support bare, clay or both. */
  readonly portraitMode?: "bare" | "clay" | "bareClay" | "film" | "traced";
  /** Orbit elevation in degrees from –50 to 50. Positive looks down from above. */
  readonly portraitPitch?: number;
  /** Orbit Front or Gaze front around the fitted head, –180 to 180 degrees. Give portraitCharacter, camera and clip. Preview only. */
  readonly portraitYaw?: number;
  /** Dolly magnification for Front or Gaze front from 0.65 to 2.5. Default 1. */
  readonly portraitZoom?: number;
  /** Tracing preset. Explicit settings win. */
  readonly quality?: "draft" | "good" | "final";
  /** Only a part of the picture: left, top, width, height, each 0 to 1. Exported passes stay whole. */
  readonly region?: readonly number[];
  /** For raster: 1 or 4 (default 1). */
  readonly samples?: number;
  /** Traced glow. Project default or true. */
  readonly sceneGlow?: boolean;
  /** Default sceneLit. */
  readonly shadingMode?: "wireframe" | "solid" | "materialPreview" | "sceneLit" | "pathTraced";
  /** Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project. */
  readonly shutter?: number;
  /** Instead of width and height. */
  readonly size?: "HD" | "4K" | "8K" | "16K";
  /** Tracing samples/pixel, 1–4096. Project default or 32. */
  readonly spp?: number;
  /** Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting. */
  readonly tameDots?: number;
  /** Transparent background. */
  readonly transparent?: boolean;
  /** Preview light for scenes without lights or sky. */
  readonly viewLight?: "gallery" | "galleryNight" | "goldenHour" | "goldenHourNight" | "showroom" | "showroomNight";
  /** Pixels, 16-4096 (default 512). Up to 16384 with pathtracer and outputPath. */
  readonly width?: number;
}

export interface RenderMultiviewContactSheetTool {
  /** Clip name or UUID. */
  readonly clip?: string;
  /** Default 0. */
  readonly frame?: number;
  /** Pixels (default 1024). */
  readonly height?: number;
  /** Include image (default true). */
  readonly includeBase64Image?: boolean;
  /** PNG path. */
  readonly outputPath?: string;
  /** Samples per pixel: 1 or 4 (default 1). */
  readonly samples?: number;
  /** Default sceneLit. */
  readonly shadingMode?: "wireframe" | "solid" | "materialPreview" | "sceneLit";
  /** Pixels (default 1024). */
  readonly width?: number;
}

export interface RenderMovieTool {
  /** Destination movie file path (.mp4 or .mov). */
  readonly outputPath: string;
  /** Depth-of-field f-stop (0 = sharp). Defaults to the camera's own, then the project's. */
  readonly apertureFStop?: number;
  /** Optional original local movie path from match_video. Composite it behind the rendered objects at the matched clip rate. Use the movie's aspect ratio. No audio. */
  readonly backgroundVideo?: string;
  /** Path tracer maximum bounces (1-16, default 6). */
  readonly bounces?: number;
  /** Optional camera object name or UUID. */
  readonly camera?: string;
  /** Clip name or UUID (defaults to active clip). */
  readonly clip?: string;
  /** Remove path tracer noise (default true). */
  readonly denoise?: boolean;
  /** End frame inclusive (defaults to clip endFrame or 23). */
  readonly endFrame?: number;
  /** Render engine (default raster). */
  readonly engine?: "raster" | "pathtracer";
  /** Focus distance in meters. Defaults to the camera's own, then the project's. */
  readonly focusDistance?: number;
  /** A polygon in the original video that stays in front of objects and shadows. Ordered keys blend between frames and hold at each end. Requires backgroundVideo. */
  readonly foregroundMask?: readonly ({ readonly frame: number; readonly vertices: readonly number[]; readonly feather?: number; readonly opacity?: number; })[];
  /** Output movie format. Without it the ending of outputPath decides: .mp4 is mp4H264, .mov is proRes422. */
  readonly format?: "mp4H264" | "mp4HEVC" | "proRes422" | "proRes4444";
  /** Movie height in pixels (default 360, even for H.264/HEVC). */
  readonly height?: number;
  /** Overwrite existing output file (default true). */
  readonly overwrite?: boolean;
  /** Path tracer quality. spp, bounces and denoise still win. */
  readonly quality?: "draft" | "good" | "final";
  /** Samples per pixel: 1 or 4 (default 1). */
  readonly samples?: number;
  /** Path tracer: the scene's glow, as in the live view. Default from the project, or true. */
  readonly sceneGlow?: boolean;
  /** Default sceneLit. */
  readonly shadingMode?: "wireframe" | "solid" | "materialPreview" | "sceneLit";
  /** Cast soft shadows from visible meshes onto the matched video's floor (Y = 0). Requires backgroundVideo. */
  readonly shadowCatcher?: boolean;
  /** Optional world direction of the light rays [x, negative y, z]. Otherwise uses the brightest downward sun or a studio angle. Requires shadowCatcher. */
  readonly shadowDirection?: Vector;
  /** Shadow darkness in linear light, 0–1 (default 0.6). Requires shadowCatcher. */
  readonly shadowStrength?: number;
  /** Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project. */
  readonly shutter?: number;
  /** Path tracer samples per pixel (1-4096). Defaults to the project's Realistic settings, or 32. */
  readonly spp?: number;
  /** Start frame (defaults to clip startFrame or 0). */
  readonly startFrame?: number;
  /** Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting. */
  readonly tameDots?: number;
  /** Movie width in pixels (default 640, even for H.264/HEVC/ProRes422). */
  readonly width?: number;
}

export interface ExportBlendTool {
  /** Approve the reported losses for this copy. Default false. Errors still block saving. */
  readonly acceptLosses?: boolean;
  /** Keep supported IK controls and animation strips editable. Default false for solved poses. */
  readonly editableMotion?: boolean;
  /** New local .blend file in an existing folder. Omit for preflight. */
  readonly outputPath?: string;
}

export interface ExportGlbTool {
  /** Path of the .glb file. */
  readonly outputPath: string;
  /** Approved losses: lighting, optics, materials, animation, hierarchy or all. */
  readonly allowLoss?: readonly string[];
  /** Write automatic blinking into the clips (default true). False when the game blinks the eyes itself. */
  readonly blinking?: boolean;
  /** Clip name or UUID. Export just this animation, or use it for poseFrame. Omit for all animations or the active pose. */
  readonly clip?: string;
  /** Add rigid parents for root motion in a single clip (default false). Returns changed node paths in motionPathChanges. */
  readonly motionPivots?: boolean;
  /** Default true. */
  readonly overwrite?: boolean;
  /** Export the finished shape at this frame, without animation or skins. */
  readonly poseFrame?: number;
}

export interface ExportObjTool {
  /** Destination .obj file path. */
  readonly outputPath: string;
  /** Approved losses: lighting, optics, materials, animation, hierarchy or all. */
  readonly allowLoss?: readonly string[];
  /** false writes the named object alone. Default true. */
  readonly children?: boolean;
  /** Name or UUID of the object to export, with its children. Default the whole scene. */
  readonly object?: string;
  /** Default true. */
  readonly overwrite?: boolean;
}

export interface ExportUsdzTool {
  /** Destination .usdz file path. */
  readonly outputPath: string;
  /** Approved losses, such as optics, animation or all. */
  readonly allowLoss?: readonly string[];
  /** With the active clip (default true). */
  readonly includeAnimation?: boolean;
  /** Default true. */
  readonly overwrite?: boolean;
}

export interface MeshBooleanTool {
  /** Mesh to change, by name or UUID. */
  readonly objectA: string;
  /** Second mesh or cutter, by name or UUID. */
  readonly objectB: string;
  /** Boolean operation to perform. */
  readonly operation: "union" | "difference" | "intersection";
  /** Delete objectB afterwards (default false). */
  readonly deleteB?: boolean;
}

export interface MeshBisectTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Remove geometry on the negative normal side (default false). */
  readonly clearInner?: boolean;
  /** Remove geometry on the positive normal side (default false). */
  readonly clearOuter?: boolean;
  /** Cap the planar cut cross-section when clearing a half-space (default true). */
  readonly fillCap?: boolean;
  /** Cutting plane normal [nx,ny,nz] (default [0,1,0]). */
  readonly planeNormal?: Vector;
  /** Point on cutting plane [x,y,z] (default [0,0,0]). */
  readonly planeOrigin?: Vector;
  /** Coordinate space of planeOrigin/planeNormal: 'world' (default) or 'local'. */
  readonly space?: "world" | "local";
}

export interface MeshVoxelRemeshTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Maximum grid resolution per axis safety cap (default 128, range 16...256). */
  readonly maxResolution?: number;
  /** Voxel edge size in meters (default 0.1). */
  readonly voxelSize?: number;
}

export interface MeshQuadRemeshTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** 0 smoothest flow, 1 strongest pull toward curvature (default 0.25). */
  readonly curvatureAlignment?: number;
  /** 'pure' (default) gives quads only. 'dominant' gives fewer irregular vertices and a few percent triangles. */
  readonly faces?: "pure" | "dominant";
  /** Editable curve object name or UUID to steer nearby edges along its path. */
  readonly flowGuide?: string;
  /** Clip frame for the transferred skin gap check (-1000000...1000000, default 0). */
  readonly inspectFrame?: number;
  /** Use the painted sculpt mask to concentrate faces (0...1, default 0, up to four times the density). */
  readonly maskStrength?: number;
  /** Replace the source mesh in place of creating a new object. Refused for skinned meshes, shape keys and multires (default false). */
  readonly replace?: boolean;
  /** Folds steeper than this become edge lines (0...180, default 40, 0 turns it off). */
  readonly sharpAngleDegrees?: number;
  /** Local axes to mirror from the positive side, such as 'x' or 'xz'. Default none. */
  readonly symmetry?: string;
  /** Approximate face count of the whole result (4...2000000, default 5000). */
  readonly targetFaces?: number;
  /** On a skinned mesh, remesh the rest surface before modifiers and carry skin, shape keys and corrective bends onto the new object (default true). False bakes a static copy. */
  readonly transferRig?: boolean;
  /** Resample all UV maps and keep their seams as edge lines (default false). */
  readonly transferUVs?: boolean;
}

export interface MeshDecimateTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Target face retention ratio strictly in (0.01, 1.0), e.g. 0.5 keeps ~50%. */
  readonly targetRatio: number;
  /** Preserve open mesh boundary edges during collapse (default true). */
  readonly preserveBoundaries?: boolean;
}

export interface ObjectAddCurveSweepTool {
  /** Ordered 3D path vertices [[x,y,z], ...] (minimum 2 points). */
  readonly points: readonly Vector[];
  /** Interpolation, default poly. */
  readonly basis?: "poly" | "bezier" | "nurbs";
  /** Cap open start/end faces (default true). */
  readonly capEnds?: boolean;
  /** Close path into a loop (default false). */
  readonly closed?: boolean;
  /** NURBS degree (1–8, less than point count). */
  readonly degree?: number;
  /** Keep editable sources in the package (default true). Set false for direct mesh edits. */
  readonly editable?: boolean;
  /** Optional material name or UUID to assign to slot 0. */
  readonly material?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Tube cross-section radius in meters (default 0.1). */
  readonly radius?: number;
  /** Samples per span for Bézier or NURBS (1–128). */
  readonly resolution?: number;
  /** Optional Euler XYZ rotation [rx,ry,rz] in degrees. */
  readonly rotationDegrees?: Vector;
  /** Optional scale [sx,sy,sz] or uniform scalar. */
  readonly scale?: unknown;
  /** Radial profile segments (default 16, min 3). */
  readonly segments?: number;
  /** Optional object translation [x,y,z]. */
  readonly translation?: Vector;
}

export interface ObjectAddLatheTool {
  /** 2D profile points [[radius, y], ...] (minimum 2 points, radius >= 0). */
  readonly profile: readonly (readonly [number, number])[];
  /** Cap open ends (default true). */
  readonly capEnds?: boolean;
  /** Optional material name or UUID to assign to slot 0. */
  readonly material?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Number of rotational segments around +Y (default 32, min 3). */
  readonly radialSegments?: number;
  /** Optional Euler XYZ rotation [rx,ry,rz] in degrees. */
  readonly rotationDegrees?: Vector;
  /** Optional scale [sx,sy,sz] or uniform scalar. */
  readonly scale?: unknown;
  /** Sweep angle in degrees (default 360 for full closed revolution). */
  readonly sweepDegrees?: number;
  /** Optional object translation [x,y,z]. */
  readonly translation?: Vector;
}

export interface ObjectAdd3dTextTool {
  /** Text string to extrude into 3D geometry. */
  readonly text: string;
  /** Text alignment on the path, default center. */
  readonly alignment?: "start" | "center" | "end";
  /** Copy the local path of an editable curve by object name or UUID. */
  readonly baselineObject?: string;
  /** Front/back bevel size in meters (default 0.02). */
  readonly bevelSize?: number;
  /** Extrusion thickness along Z in meters (default 0.2). */
  readonly depth?: number;
  /** Keep editable sources in the package (default true). Set false for direct mesh edits. */
  readonly editable?: boolean;
  /** PostScript or display font name (default 'Helvetica Neue Bold'). */
  readonly fontName?: string;
  /** Normalized overall text height in meters (default 1.0). */
  readonly heightMeters?: number;
  /** Optional material name or UUID to assign to slot 0. */
  readonly material?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Offset along the baseline in local meters. */
  readonly offsetMeters?: number;
  /** Optional Euler XYZ rotation [rx,ry,rz] in degrees. */
  readonly rotationDegrees?: Vector;
  /** Optional scale [sx,sy,sz] or uniform scalar. */
  readonly scale?: unknown;
  /** Optional object translation [x,y,z]. */
  readonly translation?: Vector;
}

export interface BakeMapsTool {
  /** Source high-poly mesh object name or UUID. */
  readonly highPolyObject: string;
  /** Target low-poly mesh object name or UUID (must have UVs). */
  readonly lowPolyObject: string;
  /** Baked map type. */
  readonly mapType: "tangentNormal" | "ambientOcclusion" | "curvature" | "height";
  /** Cosine-hemisphere ray count for ambientOcclusion (default 32). */
  readonly aoSamples?: number;
  /** Embed and assign baked PNG to lowPolyObject's slot 0 material (default true for tangentNormal and ambientOcclusion). Curvature and height are data, not a color: by default they join the project's images and the material stays as it is. Pass true to show one as the base color, or false to keep it out of the project. */
  readonly assignToMaterial?: boolean;
  /** Ray projection cage offset distance in meters (default 0.15). */
  readonly cageDistance?: number;
  /** Texture height in pixels (default 1024, range 16...8192). */
  readonly height?: number;
  /** Include inline MCP image content block (default false). */
  readonly includeBase64Image?: boolean;
  /** UV seam bleed dilation margin in pixels (default 8). */
  readonly marginPixels?: number;
  /** Optional file path to save the baked PNG on disk. */
  readonly outputPath?: string;
  /** Texture width in pixels (default 1024, range 16...8192). */
  readonly width?: number;
}

export interface MaterialRayPortalTool {
  /** Material name or UUID. */
  readonly material: string;
  /** Exit direction XYZ. Defaults to zero to keep the incoming ray. */
  readonly direction?: readonly number[];
  /** World offset XYZ. Defaults to zero. */
  readonly offset?: readonly number[];
  /** Explicitly replace a different shader graph. */
  readonly replace?: boolean;
  /** Hit multiplier XYZ. Defaults to ones. Use zeros for a fixed exit. */
  readonly scale?: readonly number[];
  /** Linear RGB. Defaults to white. */
  readonly tint?: readonly number[];
}

export interface SceneShaderAovsTool {
  /** Up to four shader passes. */
  readonly outputs?: readonly ({ readonly kind: "color" | "value"; readonly name: string; readonly source: "baseColor" | "emission" | "roughness" | "metallic" | "shaderNode"; readonly material?: string; readonly nodeID?: string; })[];
}

export interface RigCreateSkeletonTool {
  /** Explicit ordered joint chain (parent before child). */
  readonly joints?: readonly ({ readonly name: string; readonly boneLength?: number; readonly parentName?: string; readonly rotationDegrees?: Vector; readonly translation?: Vector; })[];
  /** Lower bone length in meters for 'twoBone' preset (default 1.0). */
  readonly lowerLength?: number;
  /** Optional armature name (default 'ArmRig' for twoBone or 'Armature'). */
  readonly name?: string;
  /** Root joint world origin [x,y,z] in meters (default [0,0,0]). */
  readonly origin?: Vector;
  /** Skeleton preset ('twoBone' when joints omitted, or 'custom'). */
  readonly preset?: "twoBone" | "custom";
  /** Upper bone length in meters for 'twoBone' preset (default 1.0). */
  readonly upperLength?: number;
}

export interface RigExtrudeBoneTool {
  /** Tail offset from the endpoint in armature rest coordinates, meters. */
  readonly delta: Vector;
  /** Selected endpoint */
  readonly endpoint: "head" | "tail";
  /** Selected source bone name or UUID. */
  readonly joint: string;
  /** Armature name or UUID. */
  readonly skeleton: string;
  /** Optional unique name. Omit to auto-number. */
  readonly name?: string;
  /** Additional twist around the new local Y axis, default 0. */
  readonly rollDegrees?: number;
}

export interface RigBindAutomaticWeightsTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Target skeleton name or UUID. */
  readonly skeleton: string;
  /** Use volume-preserving Dual-Quaternion Skinning (DQS) instead of Linear Blend Skinning (LBS) (default false). */
  readonly useDualQuaternion?: boolean;
}

export interface RigPoseJointTool {
  /** Joint name or UUID. */
  readonly joint: string;
  /** Skeleton name or UUID. */
  readonly skeleton: string;
  /** Reset unspecified transform components to rest pose before applying overrides (default false). */
  readonly resetToRest?: boolean;
  /** Local joint Euler XYZ rotation [rx,ry,rz] in degrees. */
  readonly rotationDegrees?: Vector;
  /** Optional local joint scale [sx,sy,sz] or uniform scalar. */
  readonly scale?: unknown;
  /** Local joint translation [x,y,z] in meters. */
  readonly translation?: Vector;
}

export interface RigAddIkTool {
  /** End-effector joint name or UUID. */
  readonly endEffectorJoint: string;
  /** Skeleton name or UUID. */
  readonly skeleton: string;
  /** Number of bones in the IK chain (2 = analytic 2-bone IK, >= 3 = FABRIK; default 2). */
  readonly chainLength?: number;
  /** Maximum FABRIK iterations for chains >= 3 (default 12). */
  readonly maxIterations?: number;
  /** Optional IK constraint name. */
  readonly name?: string;
  /** Optional pole vector target position [x,y,z] controlling elbow/knee bend plane. */
  readonly polePosition?: Vector;
  /** Optional scene object name or UUID to follow as IK target. */
  readonly targetObject?: string;
  /** World-space IK target position [x,y,z]. */
  readonly targetPosition?: Vector;
  /** With 'targetObject': the foot turns along with that object, so that heel and toes stay on a slope. It stands flat as the object is turned at the first frame, not counting the slope below it. Left out, an existing constraint keeps its setting. Default false. */
  readonly tiltsWithTarget?: boolean;
  /** IK blend weight in [0, 1] (default 1.0). */
  readonly weight?: number;
}

export interface ShapeKeyAddTool {
  /** Shape key name (e.g. 'Smile', 'Inflate', 'Taper'). */
  readonly name: string;
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Optional ergonomic smooth-normal outward inflation distance in meters. */
  readonly inflateAmount?: number;
  /** Optional ergonomic uniform translation delta [dx,dy,dz] in meters. */
  readonly offsetDelta?: Vector;
  /** Optional ergonomic scale morph [sx,sy,sz] or uniform scalar around mesh bounds center (e.g. [1.3, 0.8, 1.3]). */
  readonly scaleDelta?: unknown;
  /** Optional ergonomic vertical Y-taper factor narrowing top X/Z (e.g. 0.5 narrows top by 50%). */
  readonly taperAmount?: number;
  /** Optional explicit per-vertex deltas: map {"<vertexID>": [dx,dy,dz]} or array [{"vertexID": 1, "delta": [dx,dy,dz]}]. */
  readonly vertexDeltas?: unknown;
  /** Initial blend weight in [0, 1] (default 0.0). */
  readonly weight?: number;
}

export interface ShapeKeySetWeightTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Shape key name or UUID. */
  readonly shapeKey: string;
  /** Weight inside the range of the key. */
  readonly weight: number;
}

export interface GeoNodesCreateScatterTool {
  /** Target mesh object name or UUID. */
  readonly object: string;
  /** Number of points/instances to scatter across mesh faces (default 24, range 1...10000). */
  readonly count?: number;
  /** Primitive shape to instance at each scattered point (default 'cone'). */
  readonly instanceKind?: "cone" | "cube" | "sphere" | "cylinder";
  /** Maximum uniform instance scale (>= minScale, default 0.35). */
  readonly maxScale?: number;
  /** Minimum uniform instance scale (> 0, default 0.15). */
  readonly minScale?: number;
  /** Deterministic PRNG seed for point distribution and instance variation (default 421). */
  readonly seed?: number;
}

export interface GeoNodesCreateNoiseDisplaceTool {
  /** Target mesh object name or UUID. */
  readonly object: string;
  /** Surface displacement amplitude in meters (default 0.25). */
  readonly amplitude?: number;
  /** Fractal octave detail level (1...8, default 3). */
  readonly detail?: number;
  /** Noise frequency scale (> 0, default 1.5). */
  readonly scale?: number;
  /** Deterministic PRNG seed for 3D noise (default 42). */
  readonly seed?: number;
}

export interface GeoNodesClearTool {
  /** Mesh object name or UUID. */
  readonly object: string;
  /** Also remove keys and drivers of the graph's values. Without it a keyed graph is not removed. */
  readonly removeKeys?: boolean;
}

export interface ShaderNodesCreatePresetTool {
  /** Procedural shader graph preset. */
  readonly preset: "marble" | "voronoi" | "wood" | "brushedMetal" | "checker";
  /** Optional existing material name or UUID to update (or new material name if not a UUID). */
  readonly material?: string;
  /** Optional material name when creating a new material. */
  readonly name?: string;
  /** Optional mesh object name or UUID to assign this material to. */
  readonly object?: string;
  /** Square texture bake resolution in pixels (16...2048, default 256). */
  readonly resolution?: number;
  /** Material slot index when assigning to 'object' (default 0). */
  readonly slot?: number;
}

export interface NodeGraphValidateTool {
  readonly graph?: { readonly links?: readonly ({ readonly from?: string; readonly fromNodeID?: string; readonly fromSocket?: string; readonly to?: string; readonly toNodeID?: string; readonly toSocket?: string; })[]; readonly nodes?: readonly unknown[]; };
  /** Top-level custom graph links array (alternative to 'graph.links'). */
  readonly links?: readonly ({ readonly from?: string; readonly fromNodeID?: string; readonly fromSocket?: string; readonly to?: string; readonly toNodeID?: string; readonly toSocket?: string; })[];
  /** Optional material name or UUID whose shaderGraph should be validated. */
  readonly material?: string;
  /** Top-level custom graph nodes array (alternative to 'graph.nodes'). */
  readonly nodes?: readonly unknown[];
  /** Optional mesh object name or UUID whose geometryGraph should be validated. */
  readonly object?: string;
}

export interface ShaderNodesInspectMslTool {
  /** Material name or UUID with an attached shaderGraph. */
  readonly material: string;
}

export interface AddAreaLightTool {
  /** Whether the area light casts soft shadows (default true). */
  readonly castsShadows?: boolean;
  /** Linear RGB color [r, g, b] (default [1, 0.98, 0.95]). */
  readonly color?: Vector;
  /** Emitter height in meters (default 1.5). */
  readonly height?: number;
  /** Light intensity (default 18.0). */
  readonly intensity?: number;
  /** Optional light name (default 'Area Softbox'). */
  readonly name?: string;
  /** World position [x, y, z] in meters. */
  readonly position?: Vector;
  /** Optional finite falloff range in meters. */
  readonly range?: number;
  /** World point [x, y, z] the softbox aims at (default [0, 0, 0]). */
  readonly target?: Vector;
  /** Emitter width in meters (default 2.0). */
  readonly width?: number;
}

export interface ConfigurePostProcessTool {
  /** Panavision horizontal anamorphic streak glare strength [0..1] (default 0.0). */
  readonly anamorphicGlare?: number;
  /** Enable linear HDR physically-based bloom. */
  readonly bloomEnabled?: boolean;
  /** Bloom blend strength [0..2]. */
  readonly bloomIntensity?: number;
  /** How far the glow reaches, as a share of the picture height [0..0.5]. 0 is a narrow glow, 0.1 a soft halo around a lantern. */
  readonly bloomSpread?: number;
  /** Linear HDR luminance threshold for bloom [0.1..10]. */
  readonly bloomThreshold?: number;
  /** Radial edge lateral chromatic aberration strength [0..1] (default 0.0). */
  readonly chromaticAberration?: number;
  /** V5.1–V6.0 Cinema Color Grading Look LUT applied in real-time & Path Tracer resolve (default 'neutral'). */
  readonly colorLook?: "neutral" | "kodak2383" | "bleachBypass" | "cyberNoir" | "vintageSepia" | "fujiVelvia" | "moonlightTeal" | "goldenHour" | "storybook";
  /** Optional camera exposure compensation in EV stops [-6..6]. */
  readonly exposureStops?: number;
  /** Subtle 35mm photographic emulsion luminance grain [0..1] (default 0.0). */
  readonly filmGrain?: number;
  /** Enable FXAA 3.11 post-tonemap edge anti-aliasing. */
  readonly fxaaEnabled?: boolean;
  /** Optional quick preset: 'cinema' (enables SSAO + HDR Bloom + FXAA + subtle vignette) or 'off' (disables all post-FX). */
  readonly preset?: string;
  /** Physically right reflections in final pictures. New scenes have it on. */
  readonly realisticSurfaces?: boolean;
  /** Enable real-time depth-based Screen-Space Ambient Occlusion. */
  readonly ssaoEnabled?: boolean;
  /** SSAO strength [0..2]. */
  readonly ssaoIntensity?: number;
  /** SSAO world-space hemisphere radius in meters [0.05..4]. */
  readonly ssaoRadius?: number;
  /** Darkened corners take only light of the surroundings, so that sun, lamps and glow stay bright (on in new scenes). Off darkens all light alike, as projects saved earlier with the effect on do. */
  readonly ssaoSurroundingsOnly?: boolean;
  /** View transform / filmic tone mapper (default 'aces'). */
  readonly toneMapper?: "aces" | "agx" | "neutral";
  /** Subtle radial studio vignette [0..1]. */
  readonly vignetteIntensity?: number;
}

export interface MeshAutoRepairTool {
  /** Mesh object name or UUID to repair. */
  readonly object: string;
  /** Whether to cap open boundary loops (default true). */
  readonly fillHoles?: boolean;
  /** Maximum boundary loop edge count to cap (default 32). */
  readonly maxHoleEdges?: number;
  /** Whether to orient consistent outward normals (default true). */
  readonly recalculateNormals?: boolean;
  /** Vertex welding distance tolerance in meters (default 0.00001). */
  readonly weldTolerance?: number;
}

export interface RigPaintWeightsTool {
  /** World-space 3D brush center [x, y, z] in meters. */
  readonly center: Vector;
  /** Joint name or 0-based joint index string (e.g. 'Lower' or '1'). */
  readonly joint: string;
  /** Skinned mesh object name or UUID. */
  readonly object: string;
  /** Weight paint brush mode. */
  readonly mode?: "add" | "subtract" | "smooth" | "set";
  /** Spherical brush radius in meters (default 0.5). */
  readonly radius?: number;
  /** Brush strength in [0, 1] (default 0.8). */
  readonly strength?: number;
}

export interface PhysicsSimulateRigidBodiesTool {
  /** Name of the baked animation clip (default 'PhysicsSim'). */
  readonly clipName?: string;
  /** Clip frame rate (default 24). */
  readonly fps?: number;
  /** Number of frames to simulate & bake (default 60). */
  readonly frameCount?: number;
  /** Coulomb surface friction in [0, 1] (default 0.55). */
  readonly friction?: number;
  /** Gravity vector [x, y, z] in m/s² (default [0, -9.81, 0]). */
  readonly gravity?: Vector;
  /** Ground collision plane Y height in meters (default 0.0). */
  readonly groundY?: number;
  /** Optional array of mesh object names or UUIDs (defaults to all visible mesh objects). */
  readonly objects?: readonly string[];
  /** Bounciness in [0, 1] (default 0.35). */
  readonly restitution?: number;
  /** Optional object names or UUIDs that remain fixed colliders. */
  readonly staticObjects?: readonly string[];
}

export interface PhysicsSimulateClothTool {
  /** Mesh object name or UUID to drape as cloth. */
  readonly object: string;
  /** Gravity vector [x, y, z] in m/s² (default [0, -9.81, 0]). */
  readonly gravity?: Vector;
  /** Optional ground plane Y height in meters (default 0.0). */
  readonly groundY?: number;
  /** Fraction [0, 0.5] of top-Y vertices to pin automatically (default 0.05). */
  readonly pinTopFraction?: number;
  /** Simulation substeps (default 90). */
  readonly steps?: number;
  /** Cloth structural stiffness in [0.05, 1.0] (default 0.92). */
  readonly stiffness?: number;
  /** Wind acceleration vector [x, y, z] in m/s² (default [0, 0, 0]). */
  readonly wind?: Vector;
}

export interface ImportUsdzTool {
  /** Path to a .usdz, .usda, .usdc or .usd file on disk. */
  readonly path: string;
  /** If true, replaces the current document (default true). If false, adds to the scene in one undo step. */
  readonly replaceScene?: boolean;
  /** Directory that linked layers and images may be read from. A .usdz file does not need it. */
  readonly root?: string;
  /** Leave out skeletons, blend shapes and all motion (default false). */
  readonly staticOnly?: boolean;
}

export interface ImportFbxTool {
  /** Path to an .fbx file on disk. */
  readonly path: string;
  /** Replace the current document instead of adding to it (default false). */
  readonly replaceScene?: boolean;
  /** Directory that linked images may be read from. Without it only embedded images are used. */
  readonly root?: string;
  /** Leave out skeletons, shape keys and clips (default false). */
  readonly staticOnly?: boolean;
}

export interface DeliverAssetPackageTool {
  /** Destination directory path where the delivery package files will be written. */
  readonly outputDirectory: string;
  /** Approved conversion losses. Review before passing all. */
  readonly allowLoss?: readonly string[];
  /** Base filename stem for exported artifacts (defaults to document name). */
  readonly assetName?: string;
  /** Include inline PNG preview image block in the MCP response (default true). */
  readonly includeBase64Preview?: boolean;
  /** Square resolution of the 2x2 multiview preview contact sheet (default 512). */
  readonly previewSize?: number;
}

export interface ObjectAddRoundedBoxTool {
  /** Meters (default 0.22). */
  readonly bevelRadius?: number;
  /** Along Z in meters (default 1.6). */
  readonly depth?: number;
  /** Along Y in meters (default 1.2). */
  readonly height?: number;
  /** Material name or UUID. */
  readonly material?: string;
  /** Object name (default 'RoundedBox'). */
  readonly name?: string;
  /** Euler XYZ [rx,ry,rz]. */
  readonly rotationDegrees?: Vector;
  /** [sx,sy,sz]. */
  readonly scale?: Vector;
  /** Segments across each rounded edge, 1 to 6 (default 3). */
  readonly segments?: number;
  /** [x,y,z] in meters. */
  readonly translation?: Vector;
  /** Along X in meters (default 2). */
  readonly width?: number;
}

export interface ObjectAddGearTool {
  /** Center shaft hole radius in meters; 0 for solid hub (default 0.25). */
  readonly boreRadius?: number;
  /** Root radius in meters (default 0.78). */
  readonly innerRadius?: number;
  /** Optional material name or UUID to assign. */
  readonly material?: string;
  /** Optional object name (default 'Gear'). */
  readonly name?: string;
  /** Outer tip radius in meters (default 1.0). */
  readonly outerRadius?: number;
  /** Euler XYZ rotation [rx, ry, rz] in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [sx, sy, sz]. */
  readonly scale?: Vector;
  /** Number of gear teeth 6..64 (default 16). */
  readonly teeth?: number;
  /** Gear axial thickness in meters (default 0.28). */
  readonly thickness?: number;
  /** World translation [x, y, z] in meters. */
  readonly translation?: Vector;
}

export interface ObjectAddHelixTool {
  /** Optional material name or UUID to assign. */
  readonly material?: string;
  /** Optional object name (default 'HelixSpring'). */
  readonly name?: string;
  /** Vertical pitch per turn in meters (default 0.45). */
  readonly pitch?: number;
  /** Wire radial segments 6..32 (default 12). */
  readonly profileSegments?: number;
  /** Coil radius in meters (default 0.65). */
  readonly radius?: number;
  /** Euler XYZ rotation [rx, ry, rz] in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [sx, sy, sz]. */
  readonly scale?: Vector;
  /** Path segments per turn 8..48 (default 24). */
  readonly stepsPerTurn?: number;
  /** World translation [x, y, z] in meters. */
  readonly translation?: Vector;
  /** Number of full turns 0.5..20 (default 4.0). */
  readonly turns?: number;
  /** Wire cross-section radius in meters (default 0.08). */
  readonly wireRadius?: number;
}

export interface StudioStageSceneTool {
  /** Show seamless curved cyclorama infinity backdrop (default true). */
  readonly includeCyclorama?: boolean;
  /** Left eye focus object name or UUID. Use the iris origin. */
  readonly leftEye?: string;
  /** Exclude other visible lights from portrait renders. Defaults to false. */
  readonly muteOtherLights?: boolean;
  /** Right eye focus object name or UUID. Use the iris origin. */
  readonly rightEye?: string;
  /** Lighting preset. Defaults to brightProduct. */
  readonly style?: "brightProduct" | "darkDramatic" | "warmGallery" | "portraitNeutral" | "portraitRim";
  /** Portrait head mesh name or UUID. Local +Y is up and +Z faces forward. */
  readonly subject?: string;
  /** Portrait view. Defaults to threeQuarter. */
  readonly view?: "front" | "threeQuarter" | "profile";
}

export interface AnimationCreateTurntableTool {
  /** Animation clip name (default 'Turntable360'). */
  readonly clipName?: string;
  /** Camera orbit elevation angle in degrees (default 18). */
  readonly elevationDegrees?: number;
  /** Orbital camera focal length in mm (default 50). */
  readonly focalLengthMM?: number;
  /** Clip frame rate (default 24). */
  readonly fps?: number;
  /** Total loop frames 12..600 (default 72). */
  readonly frameCount?: number;
  /** Turntable mode (default 'orbitCamera'). */
  readonly mode?: "orbitCamera" | "spinObject";
  /** Target mesh object name or UUID when mode is 'spinObject'. */
  readonly object?: string;
}

export interface UVSmartUnwrapTool {
  /** Mesh object name or UUID to unwrap. */
  readonly object: string;
  /** Dihedral angle threshold in degrees for automatic seam marking (default 45). */
  readonly angleThresholdDegrees?: number;
  /** Replace any existing seam flags before auto-seam detection (default true). */
  readonly clearExistingSeams?: boolean;
  /** Normalize uniform texel density across all islands before packing (default true). */
  readonly equalizeTexelDensity?: boolean;
  /** Island gutter padding in pixels (default 4). */
  readonly paddingPixels?: number;
  /** Target texel density in px/m (default 512). */
  readonly targetTexelsPerMeter?: number;
  /** Target texture resolution in pixels (default 2048). */
  readonly textureSize?: number;
}

export interface ObjectAddFlutedColumnTool {
  /** Number of vertical flutes 8..36 (default 20). */
  readonly fluteCount?: number;
  /** Flute carve depth in meters (default 0.022). */
  readonly fluteDepth?: number;
  /** Total column height in meters (default 3.2). */
  readonly height?: number;
  /** Optional material name or UUID to assign. */
  readonly material?: string;
  /** Optional object name (default 'FlutedColumn'). */
  readonly name?: string;
  /** Column shaft radius in meters (default 0.28). */
  readonly radius?: number;
  /** Euler XYZ rotation [rx, ry, rz] in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [sx, sy, sz]. */
  readonly scale?: Vector;
  /** World translation [x, y, z] in meters. */
  readonly translation?: Vector;
}

export interface ObjectAddSpiralStaircaseTool {
  /** Include outer balusters and swept spiral handrail (default true). */
  readonly includeHandrail?: boolean;
  /** Central column radius in meters (default 0.24). */
  readonly innerRadius?: number;
  /** Optional material name or UUID to assign. */
  readonly material?: string;
  /** Optional object name (default 'SpiralStaircase'). */
  readonly name?: string;
  /** Outer stair radius in meters (default 1.35). */
  readonly outerRadius?: number;
  /** Euler XYZ rotation [rx, ry, rz] in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [sx, sy, sz]. */
  readonly scale?: Vector;
  /** Number of steps 4..64 (default 16). */
  readonly stepCount?: number;
  /** Total vertical rise in meters (default 3.2). */
  readonly totalHeight?: number;
  /** Number of helical turns 0.25..4.0 (default 1.0). */
  readonly totalTurns?: number;
  /** World translation [x, y, z] in meters. */
  readonly translation?: Vector;
}

export interface ObjectAddProceduralTreeTool {
  /** Optional bark material name or UUID (slot 0). */
  readonly barkMaterial?: string;
  /** Recursive branching levels 1..3 (default 2). */
  readonly branchDepth?: number;
  /** Optional foliage material name or UUID (slot 1). */
  readonly foliageMaterial?: string;
  /** Approximate tree height in meters (default 3.6). */
  readonly height?: number;
  /** Optional object name (default 'ProceduralTree'). */
  readonly name?: string;
  /** Euler XYZ rotation [rx, ry, rz] in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [sx, sy, sz]. */
  readonly scale?: Vector;
  /** Deterministic PRNG seed (default 421). */
  readonly seed?: number;
  /** World translation [x, y, z] in meters. */
  readonly translation?: Vector;
  /** Base trunk radius in meters (default 0.16). */
  readonly trunkRadius?: number;
}

export interface ObjectAddTerrainTool {
  /** Terrain depth along Z in meters (default 14.0). */
  readonly depth?: number;
  /** Peak elevation in meters (default 3.2). */
  readonly maxHeight?: number;
  /** Optional object name (default 'Terrain'). */
  readonly name?: string;
  /** Grid resolution per axis 8..160 (default 64). */
  readonly resolution?: number;
  /** Optional cliff/rock material name or UUID (slot 1). */
  readonly rockMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Deterministic PRNG seed (default 421). */
  readonly seed?: number;
  /** Add architectural diorama side skirts (default true). */
  readonly skirtBase?: boolean;
  /** Optional snow/summit material name or UUID (slot 2). */
  readonly snowMaterial?: string;
  /** Terrain preset style (default 'alpinePeaks'). */
  readonly style?: "alpinePeaks" | "canyonMesa" | "rollingHills" | "volcanicCrater";
  /** World translation [x, y, z] in meters. */
  readonly translation?: Vector;
  /** Optional valley material name or UUID (slot 0). */
  readonly valleyMaterial?: string;
  /** Terrain width along X in meters (default 14.0). */
  readonly width?: number;
}

export interface RigAddArticulatedCharacterTool {
  /** Optional joint accent material name or UUID (slot 1). */
  readonly accentMaterial?: string;
  /** Optional armor body material name or UUID (slot 0). */
  readonly bodyMaterial?: string;
  /** Character standing height in meters (default 1.85). */
  readonly height?: number;
  /** Character object name (default 'StudioRobot'). */
  readonly name?: string;
  /** Initial IK pose preset (default 'heroWave'). */
  readonly pose?: "neutral" | "heroWave" | "stride";
  /** World translation [x, y, z] in meters. */
  readonly translation?: Vector;
  /** Optional emissive visor material name or UUID (slot 2). */
  readonly visorMaterial?: string;
}

export interface SceneAlignAndDistributeTool {
  /** Ordered array of object names or UUIDs to align or distribute. */
  readonly objects: readonly string[];
  /** Layout operation. */
  readonly operation: "groundOnY0" | "alignCenterX" | "alignCenterZ" | "distributeX" | "distributeZ" | "stackY";
  /** Gap spacing in meters between adjacent bounding boxes for distribute/stack operations (default 0.25). */
  readonly spacing?: number;
}

export interface CameraFrameSubjectTool {
  /** Angle around +Y (0 = front, +Z; 35 = front right; default 32). */
  readonly azimuthDegrees?: number;
  /** Camera name or UUID. Without it, a new one. */
  readonly camera?: string;
  /** Distance in sizes of the subject. Default shows all of it, at least 3.1. Smaller may cut parts off, which the reply then says. */
  readonly distanceScale?: number;
  /** Angle above the ground (-60 to 85, default 24). */
  readonly elevationDegrees?: number;
  /** Default 50. */
  readonly focalLengthMM?: number;
  /** Name of a new camera (default 'HeroCamera'). */
  readonly name?: string;
  /** Object names or UUIDs (default: all visible meshes except a studio backdrop). */
  readonly objects?: readonly string[];
  /** Render through it (default true). */
  readonly setActive?: boolean;
}

export interface ExportStlTool {
  /** Destination .stl file path. */
  readonly outputPath: string;
  /** Approved lighting, optics, materials, animation and hierarchy losses, or all. */
  readonly allowLoss?: readonly string[];
  /** Write ASCII STL instead of compact Binary STL (default false). */
  readonly ascii?: boolean;
  /** Replace an existing destination (default false). */
  readonly overwrite?: boolean;
  /** Output coordinate scale multiplier (1000.0 = meters to mm, 1.0 = meters; default 1000.0). */
  readonly unitScale?: number;
}

export interface ImportStlTool {
  /** Path to an .stl file on disk. */
  readonly path: string;
  /** Optional custom object name. */
  readonly name?: string;
  /** Input scale multiplier to meters (0.001 = mm to meters; default 0.001). */
  readonly unitScale?: number;
}

export interface ScenePrintPrepCheckTool {
  /** Printer build volume [X, Y, Z] in millimeters (default [256, 256, 256]). */
  readonly buildVolumeMM?: Vector;
  /** Infill fraction in [0, 1] for filament mass estimate (default 0.20). */
  readonly infillFraction?: number;
}

export interface ConfigureAtmosphereTool {
  /** World-space Y altitude in meters of peak mist density (default 0.0). */
  readonly fogBaseHeight?: number;
  /** Linear RGB in-scattering haze color [r, g, b]. */
  readonly fogColor?: Vector;
  /** Linear volumetric extinction density in m⁻¹ (0 disables fog; typical 0.01..0.15). */
  readonly fogDensity?: number;
  /** Vertical exponential falloff rate in m⁻¹ (higher hugs ground/water; default 0.30). */
  readonly fogHeightFalloff?: number;
  /** Upper cap on fog opacity in [0, 1] (default 0.88). */
  readonly fogMaxOpacity?: number;
  /** Camera distance in meters before fog begins accumulating (default 0.5). */
  readonly fogStartDistance?: number;
  /** Optional one-click atmospheric fog preset. */
  readonly preset?: "clear" | "goldenMist" | "blueHourHaze" | "alpineFog";
}

export interface ObjectAddGemstoneTool {
  /** Crown height above girdle in meters (default 0.16). */
  readonly crownHeight?: number;
  /** Gemstone cut style. */
  readonly cut?: "brilliant" | "emerald";
  /** Radial facet count for brilliant cut (8..32, default 16). */
  readonly facets?: number;
  /** Optional material name or UUID. */
  readonly material?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Pavilion depth below girdle in meters (default 0.36). */
  readonly pavilionDepth?: number;
  /** Girdle radius in meters (default 0.4). */
  readonly radius?: number;
  /** Shift gemstone vertically so culet/base rests on Y = 0 (default false). */
  readonly restOnY0?: boolean;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddArchwayTool {
  /** Masonry ring/pier width in meters (default 0.42). */
  readonly archThickness?: number;
  /** Arch depth/thickness along Z in meters (default 0.65). */
  readonly depth?: number;
  /** Total archway height in meters (default 3.2). */
  readonly height?: number;
  /** Optional material name or UUID. */
  readonly material?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Arch curve segments (6..64, default 20). */
  readonly segments?: number;
  /** Inner arch clear span width in meters (default 2.4). */
  readonly span?: number;
  /** Archway architectural style. */
  readonly style?: "semicircular" | "gothic";
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddGeodesicDomeTool {
  /** True for thin-walled hemisphere dome on Y = 0; false for full geodesic sphere (default true). */
  readonly hemisphere?: boolean;
  /** Optional material name or UUID. */
  readonly material?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Outer dome radius in meters (default 1.2). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Icosahedral subdivision frequency (0..3, default 2). */
  readonly subdivisions?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Glass shell wall thickness in meters when hemisphere=true (default 0.035). */
  readonly wallThickness?: number;
}

export interface ObjectAddArchedBridgeTool {
  /** Arch rise height at mid-span in meters (default 1.45). */
  readonly archRise?: number;
  /** Structural stone arch deck thickness in meters (default 0.34). */
  readonly deckThickness?: number;
  /** Optional material name or UUID. */
  readonly material?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Side stone parapet wall height in meters (default 0.68). */
  readonly parapetHeight?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Arch curve segments (8..64, default 24). */
  readonly segments?: number;
  /** Total bridge span along X in meters (default 6.2). */
  readonly span?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Walkway width along Z in meters (default 2.2). */
  readonly width?: number;
}

export interface ObjectAddBoatHullTool {
  /** Maximum beam width along X in meters (default 0.88). */
  readonly beam?: number;
  /** Midship hull depth in meters (default 0.44). */
  readonly height?: number;
  /** Hull length along Z in meters (default 3.8). */
  readonly length?: number;
  /** Optional material name or UUID. */
  readonly material?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Upward sheer curve lift at prow and stern in meters (default 0.52). */
  readonly prowCurve?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Longitudinal loft stations (8..48, default 20). */
  readonly segments?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddLanternPostTool {
  /** Horizontal bracket arm overhang along +X in meters (default 0.42). */
  readonly armReach?: number;
  /** Octagonal base pedestal radius in meters (default 0.18). */
  readonly baseRadius?: number;
  /** Optional material name or UUID for slot 1 (glowing lantern glass). */
  readonly glassMaterial?: string;
  /** Total lamppost height in meters (default 3.2). */
  readonly height?: number;
  /** Optional material name or UUID for slot 0 (wrought iron). */
  readonly ironMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddWineGlassTool {
  /** Outer bowl radius in meters (default 0.048). */
  readonly bowlRadius?: number;
  /** Base foot radius in meters (default 0.042). */
  readonly footRadius?: number;
  /** Total glass height in meters (default 0.24). */
  readonly height?: number;
  /** Optional material name or UUID. */
  readonly material?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Radial revolution segments (16..64, default 32). */
  readonly segments?: number;
  /** Stem height in meters (default 0.105). */
  readonly stemHeight?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Glass wall thickness in meters (default 0.0028). */
  readonly wallThickness?: number;
}

export interface ObjectAddMidcenturyChairTool {
  /** Total backrest height in meters (default 0.84). */
  readonly backHeight?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Seat depth along Z in meters (default 0.68). */
  readonly seatDepth?: number;
  /** Seat height from floor in meters (default 0.42). */
  readonly seatHeight?: number;
  /** Seat width along X in meters (default 0.72). */
  readonly seatWidth?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Optional material name or UUID for slot 1 (seat & back cushions). */
  readonly upholsteryMaterial?: string;
  /** Optional material name or UUID for slot 0 (wood frame & legs). */
  readonly woodMaterial?: string;
}

export interface ObjectAddPendantLampTool {
  /** Optional material name or UUID for slot 1 (glowing bulb). */
  readonly bulbMaterial?: string;
  /** Suspension rod length above shade in meters (default 0.95). */
  readonly cordLength?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Radial revolution segments (16..64, default 32). */
  readonly segments?: number;
  /** Dome shade height in meters (default 0.22). */
  readonly shadeHeight?: number;
  /** Optional material name or UUID for slot 0 (metal shade & rod). */
  readonly shadeMaterial?: string;
  /** Outer dome shade radius in meters (default 0.28). */
  readonly shadeRadius?: number;
  /** World translation [x, y, z] of shade bottom rim. */
  readonly translation?: Vector;
}

export interface SceneScatterObjectsTool {
  /** Name or UUID of the mesh object to instance. */
  readonly sourceObject: string;
  /** Scatter center [x, y, z] when surfaceObject is omitted (default [0, 0, 0]). */
  readonly center?: Vector;
  /** Number of scattered instances (1..128, default 12). */
  readonly count?: number;
  /** Maximum uniform random scale (default 1.25). */
  readonly maxScale?: number;
  /** Minimum uniform random scale (default 0.75). */
  readonly minScale?: number;
  /** Scatter radius in meters when surfaceObject is omitted (default 2.0). */
  readonly radius?: number;
  /** Randomize Y-axis rotation across [0..360°] (default true). */
  readonly randomYaw?: boolean;
  /** Deterministic PRNG seed (default 421). */
  readonly seed?: number;
  /** Optional name or UUID of a surface object whose top bounds define the scatter region and resting Y height. */
  readonly surfaceObject?: string;
}

export interface SceneBatchMaterialReplaceTool {
  /** Source material name or UUID to replace. */
  readonly fromMaterial: string;
  /** Replacement material name or UUID. */
  readonly toMaterial: string;
}

export interface ObjectAddChessPieceTool {
  /** Staunton piece kind. */
  readonly piece: "king" | "queen" | "rook" | "bishop" | "knight" | "pawn";
  /** Optional piece height in meters (defaults to tournament Staunton proportions). */
  readonly height?: number;
  /** Optional material name or UUID. */
  readonly material?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Radial lathe segments (12..48, default 28). */
  readonly segments?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface SceneAddChessSetTool {
  /** Playing surface width in meters (default 0.56). */
  readonly boardSize?: number;
  /** True for dramatic mid-game center duel; false for opening rank setup (default true). */
  readonly midGamePose?: boolean;
  /** Material theme for board and pieces. */
  readonly style?: "classicMarbleWalnut" | "luxuryGoldObsidian" | "crystalIridescent";
}

export interface ObjectAddGrandPianoTool {
  /** Optional material name or UUID for slot 0 (ebony lacquer body & sharp keys). */
  readonly bodyMaterial?: string;
  /** Optional material name or UUID for slot 1 (cast-gold harp, lid stick, pedals & casters). */
  readonly brassMaterial?: string;
  /** Optional material name or UUID for slot 2 (ivory white natural keys). */
  readonly keysMaterial?: string;
  /** Grand piano rim length in meters (default 2.25). */
  readonly length?: number;
  /** Open lid elevation angle in degrees [0..55] (default 36). */
  readonly lidAngleDegrees?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Keyboard width in meters (default 1.52). */
  readonly width?: number;
}

export interface ObjectAddPianoBenchTool {
  /** Bench depth in meters (default 0.38). */
  readonly depth?: number;
  /** Seat height in meters (default 0.49). */
  readonly height?: number;
  /** Optional material name or UUID for slot 1 (tufted leather cushion). */
  readonly leatherMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Bench width in meters (default 0.86). */
  readonly width?: number;
  /** Optional material name or UUID for slot 0 (wood frame & legs). */
  readonly woodMaterial?: string;
}

export interface ObjectAddLighthouseTool {
  /** Tower base radius in meters (default 1.45). */
  readonly baseRadius?: number;
  /** Optional material for slot 2 (glowing Fresnel beacon). */
  readonly beaconMaterial?: string;
  /** Total lighthouse height in meters (default 9.5). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Optional material for slot 1 (crimson stripes & cupola). */
  readonly redMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Radial segments (12..48, default 28). */
  readonly segments?: number;
  /** Number of alternating masonry stripes (2..9, default 5). */
  readonly stripes?: number;
  /** Tower neck radius under gallery in meters (default 0.88). */
  readonly topRadius?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Optional material for slot 0 (white masonry). */
  readonly whiteMaterial?: string;
}

export interface ObjectAddCliffIslandTool {
  /** Cliff plateau height in meters (default 3.2). */
  readonly height?: number;
  /** Optional material name or UUID. */
  readonly material?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Flat summit plateau radius in meters (default 2.6). */
  readonly plateauRadius?: number;
  /** Seafloor base radius in meters (default 6.5). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Deterministic noise seed (default 421). */
  readonly seed?: number;
  /** Radial cliff segments (12..64, default 36). */
  readonly segments?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddFountainTool {
  /** Lower stone basin radius in meters (default 1.65). */
  readonly basinRadius?: number;
  /** Total stone fountain height in meters (default 2.35). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Radial segments (12..64, default 36). */
  readonly segments?: number;
  /** Optional material for slot 0 (carved marble/stone). */
  readonly stoneMaterial?: string;
  /** Number of upper water bowl tiers (1..3, default 2). */
  readonly tiers?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Optional material for slot 1 (reflective/refractive water). */
  readonly waterMaterial?: string;
}

export interface ObjectAddPlanterTool {
  /** Planter height in meters (default 0.78). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Optional material for slot 0 (terracotta/marble/stone urn). */
  readonly potMaterial?: string;
  /** Outer rim radius in meters (default 0.52). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Radial segments (12..64, default 32). */
  readonly segments?: number;
  /** Optional material for slot 1 (potting soil). */
  readonly soilMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddPagodaRoofTool {
  /** Roof eave depth along Z in meters (default 4.6). */
  readonly depth?: number;
  /** Corner upward sweep strength [0..0.85] (default 0.34). */
  readonly eaveFlare?: number;
  /** Roof slope rise in meters (default 1.45). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Grid subdivision per axis (4..24, default 12). */
  readonly segments?: number;
  /** Optional material for slot 1 (cedar timber underside). */
  readonly soffitMaterial?: string;
  /** Optional material for slot 0 (slate/ceramic roof tiles). */
  readonly tileMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Roof eave width along X in meters (default 4.6). */
  readonly width?: number;
}

export interface ObjectAddToriiGateTool {
  /** Optional material for slot 1 (black kasagi cap, plaque & stone bases). */
  readonly capMaterial?: string;
  /** Total gate height in meters (default 4.2). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Main pillar radius in meters (default 0.18). */
  readonly pillarRadius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Pillar radial segments (10..36, default 20). */
  readonly segments?: number;
  /** Center-to-center pillar span in meters (default 3.2). */
  readonly span?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Optional material for slot 0 (vermilion lacquer pillars & beams). */
  readonly vermilionMaterial?: string;
}

export interface ObjectAddCeramicTeapotTool {
  /** Optional material for slot 0 (vessel body, spout & handle). */
  readonly bodyMaterial?: string;
  /** Teapot belly radius in meters (default 0.52). */
  readonly bodyRadius?: number;
  /** Teapot vessel height in meters (default 0.72). */
  readonly height?: number;
  /** Optional material for slot 1 (domed lid & finial knob). */
  readonly lidMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Radial segments (14..64, default 36). */
  readonly segments?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddPillarCandleTool {
  /** Optional material for slot 2 (emissive teardrop flame). */
  readonly flameMaterial?: string;
  /** Wax pillar height in meters (default 0.52). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Wax pillar radius in meters (default 0.16). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Radial segments (12..48, default 28). */
  readonly segments?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Optional material for slot 0 (subsurface-scattering beeswax). */
  readonly waxMaterial?: string;
  /** Optional material for slot 1 (braided cotton wick). */
  readonly wickMaterial?: string;
}

export interface ObjectAddConceptSupercarTool {
  /** Optional material for slot 0 (metallic clearcoat car paint). */
  readonly bodyMaterial?: string;
  /** Optional material for slot 3 (carbon-fiber aero trim). */
  readonly carbonMaterial?: string;
  /** Optional material for slot 1 (tinted panoramic glass canopy). */
  readonly glassMaterial?: string;
  /** Overall roofline height in meters (default 1.16). */
  readonly height?: number;
  /** Optional material for slot 2 (emissive LED signature lightbars). */
  readonly ledMaterial?: string;
  /** Overall vehicle length along Z in meters (default 4.65). */
  readonly length?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Longitudinal loft stations (14..40, default 26). */
  readonly segments?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Overall vehicle width along X in meters (default 2.04). */
  readonly width?: number;
}

export interface ObjectAddAlloyWheelTool {
  /** Optional material for slot 2 (brake rotor & painted caliper). */
  readonly brakeMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Outer tire radius in meters (default 0.36). */
  readonly radius?: number;
  /** Optional material for slot 1 (forged brushed alloy rim). */
  readonly rimMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Radial segments (16..48, default 32). */
  readonly segments?: number;
  /** Number of forged split-spoke pairs (5..12, default 5). */
  readonly spokes?: number;
  /** Optional material for slot 0 (radial rubber tire). */
  readonly tireMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Tire tread width along X in meters (default 0.28). */
  readonly width?: number;
}

export interface ObjectAddCastleTowerTool {
  /** Include conical slate spire roof & finial (default true). */
  readonly hasSpireRoof?: boolean;
  /** Stone masonry height in meters (default 8.4). */
  readonly height?: number;
  /** Number of crenelated merlon battlements (6..20, default 10). */
  readonly merlons?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Tower shaft radius in meters (default 2.1). */
  readonly radius?: number;
  /** Optional material for slot 1 (conical slate roof). */
  readonly roofMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Radial segments (14..48, default 28). */
  readonly segments?: number;
  /** Optional material for slot 0 (ashlar stone masonry). */
  readonly stoneMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddBattlementWallTool {
  /** Wall height in meters (default 4.6). */
  readonly height?: number;
  /** Wall span along X in meters (default 7.5). */
  readonly length?: number;
  /** Optional material name or UUID. */
  readonly material?: string;
  /** Number of merlon pairs along the parapet (2..18, default 6). */
  readonly merlons?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Wall thickness along Z in meters (default 1.15). */
  readonly thickness?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddVintageCameraTool {
  /** Camera body depth along Z in meters (default 0.36). */
  readonly depth?: number;
  /** Optional material for slot 2 (viewfinder optical glass). */
  readonly glassMaterial?: string;
  /** Optional material for slot 1 (vulcanite/carbon-fiber chassis wrap). */
  readonly gripMaterial?: string;
  /** Camera body height along Y in meters (default 0.80). */
  readonly height?: number;
  /** Optional material for slot 0 (satin titanium/chrome plates & dials). */
  readonly metalMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Radial segments (12..40, default 24). */
  readonly segments?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Camera body width along X in meters (default 1.42). */
  readonly width?: number;
}

export interface ObjectAddCameraLensTool {
  /** Optional material for slot 0 (anodized black optical barrel). */
  readonly barrelMaterial?: string;
  /** Optional material for slot 2 (iridescent coated optical front element). */
  readonly glassMaterial?: string;
  /** Lens barrel length along Y in meters (default 0.64). */
  readonly length?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Lens barrel radius in meters (default 0.28). */
  readonly radius?: number;
  /** Optional material for slot 1 (chrome/brass bayonet & accent collar). */
  readonly ringMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Radial segments (16..64, default 36). */
  readonly segments?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddViolinTool {
  /** Optional material for slot 2 (bridge, metallic strings & fine-tuner bar). */
  readonly accentMaterial?: string;
  /** Arched soundbox depth along Z in meters (default 0.095). */
  readonly bodyDepth?: number;
  /** Optional material for slot 1 (ebony fingerboard, chinrest, pegs & F-holes). */
  readonly ebonyMaterial?: string;
  /** Total violin length along Y in meters (default 1.24). */
  readonly length?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Loft contour segments (16..48, default 36). */
  readonly segments?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Lower bout width along X in meters (default 0.44). */
  readonly width?: number;
  /** Optional material for slot 0 (varnished flamed maple/spruce body & scroll). */
  readonly woodMaterial?: string;
}

export interface ObjectAddViolinBowTool {
  /** Optional material for slot 1 (white horsehair ribbon & silver hardware). */
  readonly hairMaterial?: string;
  /** Bow length along Y in meters (default 1.48). */
  readonly length?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Camber loft segments (10..32, default 18). */
  readonly segments?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Optional material for slot 0 (Pernambuco stick & frog). */
  readonly woodMaterial?: string;
}

export interface ObjectAddSailingYachtTool {
  /** Maximum hull beam along X in meters (default 2.05). */
  readonly beam?: number;
  /** Optional material for slot 0 (hull & cabin coachroof). */
  readonly hullMaterial?: string;
  /** Hull overall length along Z in meters (default 7.4). */
  readonly length?: number;
  /** Mast height above deck in meters (default 8.2). */
  readonly mastHeight?: number;
  /** Optional material for slot 1 (carbon mast, boom & standing rigging). */
  readonly mastMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Optional material for slot 2 (billowing 3D mainsail & jib). */
  readonly sailMaterial?: string;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Hull longitudinal loft slices (12..40, default 24). */
  readonly segments?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddHarborPierTool {
  /** Deck top elevation above waterline Y = 0 in meters (default 0.72). */
  readonly deckHeight?: number;
  /** Optional material for slot 1 (cast-iron bollards & cap rings). */
  readonly ironMaterial?: string;
  /** Pier length along Z in meters (default 8.0). */
  readonly length?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Number of piling pairs along the pier (2..12, default 5). */
  readonly pilings?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Pier width along X in meters (default 2.6). */
  readonly width?: number;
  /** Optional material for slot 0 (timber deck planks & pilings). */
  readonly woodMaterial?: string;
}

export interface SceneAutoLightTool {
  /** Cinema lighting mood preset (default 'dramaticNoir'). */
  readonly mood?: "dramaticNoir" | "goldenCinema" | "arcticAurora" | "productStudio" | "neonCyberpunk";
  /** Remove existing scene lights before adding the calibrated 3-point rig (default false). */
  readonly replaceExistingLights?: boolean;
}

export interface ObjectAddArtDecoSkyscraperTool {
  /** Base podium depth along Z in meters (default 4.6). */
  readonly depth?: number;
  /** Total skyscraper height to spire tip in meters (default 18.0). */
  readonly height?: number;
  /** Optional material for slot 0 (stone/granite facade). */
  readonly masonryMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Optional material for slot 2 (chrome/gold sunburst crown & needle spire). */
  readonly spireMaterial?: string;
  /** Number of stepped Art-Deco setback tiers (2..6, default 4). */
  readonly tiers?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Base podium width along X in meters (default 4.6). */
  readonly width?: number;
  /** Optional material for slot 1 (glowing Art-Deco window ribbons). */
  readonly windowMaterial?: string;
}

export interface ObjectAddRetroRocketTool {
  /** Optional material for slot 2 (illuminated portholes & plasma engine core). */
  readonly glowMaterial?: string;
  /** Total rocket height to nose spire tip in meters (default 6.2). */
  readonly height?: number;
  /** Optional material for slot 0 (chrome/titanium fuselage & swept fins). */
  readonly hullMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Maximum fuselage radius in meters (default 0.92). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Radial segments (16..48, default 36). */
  readonly segments?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Optional material for slot 1 (crimson/brass bands, nose needle & landing pods). */
  readonly trimMaterial?: string;
}

export interface ObjectAddSteamLocomotiveTool {
  /** Optional material for slot 1 (brass domes, boiler bands & driving wheels). */
  readonly brassMaterial?: string;
  /** Height to chimney lip in meters (default 3.75). */
  readonly height?: number;
  /** Optional material for slot 0 (midnight iron boiler & cab). */
  readonly ironMaterial?: string;
  /** Optional material for slot 2 (blazing headlamp & firebox windows). */
  readonly lampMaterial?: string;
  /** Locomotive length along Z in meters (default 9.2). */
  readonly length?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Boiler radial segments (16..40, default 28). */
  readonly segments?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Locomotive width along X in meters (default 2.45). */
  readonly width?: number;
}

export interface ObjectAddStoneViaductTool {
  /** Number of semicircular stone arches (1..12, default 5). */
  readonly arches?: number;
  /** Deck rail elevation above Y = 0 in meters (default 9.5). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Optional material for slot 1 (steel railway tracks & sleepers). */
  readonly railMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Arch ring segments per bay (8..28, default 18). */
  readonly segments?: number;
  /** Total viaduct span along X in meters (default 30.0). */
  readonly span?: number;
  /** Optional material for slot 0 (ashlar stone masonry piers & arches). */
  readonly stoneMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Viaduct width along Z in meters (default 3.8). */
  readonly width?: number;
}

export interface ObjectAddPyramidTool {
  /** Base square width in meters (default 14.0). */
  readonly baseWidth?: number;
  /** Optional material for slot 1 (24k gold pyramidion capstone & portal lintel). */
  readonly goldMaterial?: string;
  /** Total pyramid height to apex in meters (default 10.5). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Number of terraced limestone courses (3..16, default 7). */
  readonly steps?: number;
  /** Optional material for slot 0 (terraced limestone masonry). */
  readonly stoneMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddObeliskTool {
  /** Pedestal base width in meters (default 1.15). */
  readonly baseWidth?: number;
  /** Optional material for slot 1 (24k gold pyramidion apex & trim). */
  readonly goldMaterial?: string;
  /** Total obelisk height to gold apex in meters (default 7.8). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Optional material for slot 0 (granite pedestal & shaft). */
  readonly stoneMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddHotAirBalloonTool {
  /** Optional material for slot 1 (wicker basket, cables & equatorial trim). */
  readonly basketMaterial?: string;
  /** Maximum balloon envelope radius in meters (default 2.4). */
  readonly envelopeRadius?: number;
  /** Optional material for slot 2 (blazing propane burner jet). */
  readonly flameMaterial?: string;
  /** Total height from gondola base to crown in meters (default 7.4). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Azimuthal segments (24..64, default 48). */
  readonly segments?: number;
  /** Optional material for slot 0 (scalloped SSS silk envelope). */
  readonly silkMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddChandelierTool {
  /** Number of curved brass candle arms (4..16, default 8). */
  readonly arms?: number;
  /** Optional material for slot 0 (gilt-brass column & arms). */
  readonly brassMaterial?: string;
  /** Optional material for slot 1 (spectral-dispersion crystal drops). */
  readonly crystalMaterial?: string;
  /** Optional material for slot 2 (warm glowing candle flames). */
  readonly flameMaterial?: string;
  /** Total drop height in meters (default 1.65). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Outer candle-arm radius in meters (default 1.15). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Radial segments (12..32, default 20). */
  readonly segments?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddBookshelfTool {
  /** Optional material for slot 1 (leather-bound book volumes). */
  readonly bookMaterial?: string;
  /** Optional material for slot 2 (rolling brass ladder, rail & bookends). */
  readonly brassMaterial?: string;
  /** Cabinet depth along Z in meters (default 0.54). */
  readonly depth?: number;
  /** Total height to cornice top in meters (default 3.2). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Number of book shelf tiers (3..8, default 5). */
  readonly tiers?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Bookshelf width along X in meters (default 2.6). */
  readonly width?: number;
  /** Optional material for slot 0 (carved walnut cabinet frame). */
  readonly woodMaterial?: string;
}

export interface ObjectAddFireplaceTool {
  /** Hearth & surround depth along Z in meters (default 0.72). */
  readonly depth?: number;
  /** Optional material for slot 2 (blazing emissive embers & fire tongues). */
  readonly fireMaterial?: string;
  /** Total height including overmantel in meters (default 2.6). */
  readonly height?: number;
  /** Optional material for slot 1 (cast-iron firebox, grate, andirons & logs). */
  readonly ironMaterial?: string;
  /** Optional material for slot 0 (sculpted marble surround & overmantel). */
  readonly marbleMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Mantel surround width along X in meters (default 2.4). */
  readonly width?: number;
}

export interface ObjectAddSubmersibleTool {
  /** Optional material for slot 0 (pressure hull, nacelle, skids & articulated claw arms). */
  readonly hullMaterial?: string;
  /** Total nose-to-propeller hull length in meters (default 4.2). */
  readonly length?: number;
  /** Optional material for slot 2 (bow halogen searchlights & interior cabin glow). */
  readonly lightMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Pressure-hull sphere radius in meters (default 1.15). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Radial segments (16..48, default 28). */
  readonly segments?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Optional material for slot 1 (hemispherical acrylic viewport dome & porthole glass). */
  readonly viewportMaterial?: string;
}

export interface ObjectAddCoralReefTool {
  /** Optional material for slot 0 (calcareous reef rock & staghorn branches). */
  readonly coralMaterial?: string;
  /** Reef cluster crown height in meters (default 1.8). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Optional material for slot 1 (bioluminescent sea-anemone polyps & tubes). */
  readonly polypMaterial?: string;
  /** Reef cluster footprint radius in meters (default 1.6). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Deterministic procedural branching seed (default 421). */
  readonly seed?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddKatanaTool {
  /** Blade length in meters (0.45..2.5, default 0.78). */
  readonly bladeLength?: number;
  /** Optional material for slot 0 (forged Damascus steel blade). */
  readonly bladeMaterial?: string;
  /** Optional material for slot 1 (gilt-bronze tsuba, habaki & hilt fittings). */
  readonly fittingsMaterial?: string;
  /** Optional material for slot 2 (lacquered katana-kake stand & saya scabbard). */
  readonly lacquerMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Include the two-tier lacquered katana-kake display stand & resting saya scabbard (default true). */
  readonly standIncluded?: boolean;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddAntiqueGlobeTool {
  /** Optional material for slot 1 (graduated brass meridian arc & polar hardware). */
  readonly brassMaterial?: string;
  /** Optional material for slot 2 (23.5° tilted terrestrial globe sphere). */
  readonly globeMaterial?: string;
  /** Total stand + globe height in meters (default 1.15). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Globe sphere radius in meters (0.16..2.0, default 0.34). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Optional material for slot 0 (turned walnut pedestal & zodiac horizon ring). */
  readonly woodMaterial?: string;
}

export interface RenderTurntableMp4Tool {
  /** Destination .mp4 file path. */
  readonly outputPath: string;
  /** Camera elevation angle above scene horizon in degrees (default 18.0). */
  readonly elevationDegrees?: number;
  /** Frames per second (12..60, default 24). */
  readonly fps?: number;
  /** Number of orbit frames around 360° (8..120, default 24). */
  readonly frames?: number;
  /** Video height in pixels (120..1080, default 360). */
  readonly height?: number;
  /** Path tracer samples per pixel per frame (2..64, default 12). */
  readonly spp?: number;
  /** Video width in pixels (160..1920, default 640). */
  readonly width?: number;
}

export interface ScenePaletteHarmonizeTool {
  /** Target cinema palette harmony (default 'warmMuseum'). */
  readonly palette?: "warmMuseum" | "cyberpunkNeon" | "nordicMinimal" | "royalBaroque" | "noirMonochrome";
  /** Blend strength toward target palette [0..1] (default 0.45). */
  readonly strength?: number;
}

export interface ObjectAddSatelliteTool {
  /** Spacecraft bus height along Y in meters (0.8..8, default 1.9). */
  readonly bodyLength?: number;
  /** Optional material for slot 0 (gold Kapton MLI bus & parabolic dish). */
  readonly foilMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Optional material for slot 2 (star-tracker lens, RF emitter & ion glow). */
  readonly sensorMaterial?: string;
  /** Optional material for slot 1 (photovoltaic solar array wings). */
  readonly solarMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Total tip-to-tip solar array wingspan along X in meters (2.4..24, default 7.4). */
  readonly wingSpan?: number;
}

export interface ObjectAddLunarRoverTool {
  /** Optional material for slot 0 (titanium chassis, seats, gold foil & high-gain dish). */
  readonly chassisMaterial?: string;
  /** Rover chassis length along Z in meters (1.6..8, default 3.1). */
  readonly length?: number;
  /** Optional material for slot 2 (forward LED floodlights & telemetry lenses). */
  readonly lightMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Optional material for slot 1 (4 wide lunar mesh wheels). */
  readonly wheelMaterial?: string;
  /** Rover track width along X in meters (1.1..5, default 2.05). */
  readonly width?: number;
}

export interface ObjectAddClockTowerTool {
  /** Optional material for slot 1 (gilded clock bezels, hour markers, hands & finials). */
  readonly bronzeMaterial?: string;
  /** Optional material for slot 2 (luminous backlit frosted-opal clock dials). */
  readonly dialMaterial?: string;
  /** Total tower height to spire finial in meters (6..60, default 22.0). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Optional material for slot 0 (stone masonry shaft & spire). */
  readonly stoneMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Tower shaft width along X and Z in meters (1.6..16, default 4.2). */
  readonly width?: number;
}

export interface ObjectAddStreetcarTool {
  /** Optional material for slot 0 (painted steel apron, roof & wheels). */
  readonly bodyMaterial?: string;
  /** Optional material for slot 2 (warm Edison cabin windows & cyclops headlamps). */
  readonly glowMaterial?: string;
  /** Clerestory roof height in meters (2.2..6, default 3.25). */
  readonly height?: number;
  /** Tram body length along Z in meters (3.5..18, default 7.6). */
  readonly length?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Optional material for slot 1 (teak mullions, brass rails & trolley pole). */
  readonly trimMaterial?: string;
  /** Tram width along X in meters (1.4..4.5, default 2.25). */
  readonly width?: number;
}

export interface ObjectAddBiplaneTool {
  /** Optional material for slot 0 (painted fuselage & twin biplane wings). */
  readonly bodyMaterial?: string;
  /** Fuselage nose-to-tail length in meters (2..20, default 6.2). */
  readonly length?: number;
  /** Optional material for slot 2 (wingtip navigation beacons & wing landing spotlight). */
  readonly lightMaterial?: string;
  /** Optional material for slot 1 (brushed-aluminum radial cowling, propeller, struts & wheels). */
  readonly metalMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Upper wingspan along X in meters (2.5..24, default 7.8). */
  readonly wingSpan?: number;
}

export interface ObjectAddTiffanyLampTool {
  /** Optional material for slot 0 (patinated bronze lily-pad base, stem & finial). */
  readonly bronzeMaterial?: string;
  /** Optional material for slot 2 (warm glowing Edison tungsten bulb). */
  readonly bulbMaterial?: string;
  /** Total lamp height to crown finial in meters (0.28..4, default 0.68). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Optional material for slot 1 (leaded stained-glass dome shade). */
  readonly shadeMaterial?: string;
  /** Stained-glass dome shade outer radius in meters (0.10..2, default 0.26). */
  readonly shadeRadius?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddConcertHarpTool {
  /** Optional material for slot 0 (gilded column, scroll crown, neck arch & pedestal). */
  readonly frameMaterial?: string;
  /** Total harp height to crown scroll in meters (0.8..5, default 1.88). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Optional material for slot 1 (tapered spruce soundboard resonator). */
  readonly soundboardMaterial?: string;
  /** Optional material for slot 2 (24 taut shimmering gold concert strings). */
  readonly stringMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Harp front-to-back span along Z in meters (0.45..3, default 0.98). */
  readonly width?: number;
}

export interface ObjectAddObservatoryDomeTool {
  /** Optional material for slot 1 (ribbed copper/bronze observatory dome). */
  readonly domeMaterial?: string;
  /** Total observatory height to dome apex in meters (default 6.4). */
  readonly height?: number;
  /** Optional material for slot 0 (neoclassical masonry drum & portico). */
  readonly masonryMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Rotunda drum radius in meters (1.2..14, default 3.2). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Optional material for slot 2 (tilted brass equatorial refractor barrel). */
  readonly telescopeMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface CameraCreateOrbitRingTool {
  /** Distance multiplier relative to scene diagonal (0.6..4.0, default 1.45). */
  readonly distanceScale?: number;
  /** Cinema lens focal length in millimeters (18..135, default 35.0). */
  readonly focalLengthMM?: number;
  /** Optional camera name prefix (default 'Orbit'). */
  readonly prefix?: string;
}

export interface SceneExportShowcaseBundleTool {
  /** Destination directory path for the showcase bundle. */
  readonly outputDirectory: string;
  /** Approved conversion losses. Review before passing all. */
  readonly allowLoss?: readonly string[];
  /** Path tracer max ray bounces (2..12, default 6). */
  readonly bounces?: number;
  /** Base filename stem (defaults to document name). */
  readonly bundleName?: string;
  /** Beauty PNG height in pixels (120..2048, default 600). */
  readonly height?: number;
  /** Path tracer samples per pixel (4..128, default 32). */
  readonly spp?: number;
  /** Beauty PNG width in pixels (160..2048, default 960). */
  readonly width?: number;
}

export interface ObjectAddAirshipTool {
  /** Optional material for slot 1 (brass nose cone, rings, struts & propellers). */
  readonly brassMaterial?: string;
  /** Optional material for slot 0 (ribbed airship envelope, fins & gondola hull). */
  readonly envelopeMaterial?: string;
  /** Optional material for slot 2 (glowing cabin portholes & searchlight). */
  readonly glowMaterial?: string;
  /** Total envelope length in meters (4..32, default 10.5). */
  readonly length?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Maximum envelope radius in meters (0.8..8, default 2.05). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddGalleonTool {
  /** Optional material for slot 2 (gilded bow figurehead, stern gallery & captain's lantern). */
  readonly goldMaterial?: string;
  /** Mainmast total height in meters (4.5..26, default 9.5). */
  readonly height?: number;
  /** Optional material for slot 0 (flared timber hull, masts & yardarms). */
  readonly hullMaterial?: string;
  /** Hull length in meters (5..32, default 11.0). */
  readonly length?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Optional material for slot 1 (billowing curved canvas sails). */
  readonly sailMaterial?: string;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Hull beam width in meters (1.6..10, default 3.2). */
  readonly width?: number;
}

export interface ObjectAddPipeOrganTool {
  /** Optional material for slot 0 (carved Gothic organ casework & bench). */
  readonly caseMaterial?: string;
  /** Organ case depth in meters (0.9..6, default 2.0). */
  readonly depth?: number;
  /** Total organ tower height in meters (3.2..22, default 7.2). */
  readonly height?: number;
  /** Optional material for slot 2 (3-manual keyboards, stop knobs & gilded finials). */
  readonly keysMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Optional material for slot 1 (35 graduated metal organ pipes). */
  readonly pipeMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Total organ case width in meters (2.4..16, default 5.4). */
  readonly width?: number;
}

export interface ObjectAddRoseWindowTool {
  /** Stone masonry frame depth in meters (0.12..2.5, default 0.42). */
  readonly depth?: number;
  /** Optional material for slot 2 (stained-glass pane disc). */
  readonly glassMaterial?: string;
  /** Optional material for slot 1 (gilded collar & outer rosette medallions). */
  readonly goldTrimMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Outer wheel radius in meters (0.6..12, default 2.6). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Optional material for slot 0 (molded Gothic stone tracery & spokes). */
  readonly stoneMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface SceneAutoPlaceOnGroundTool {
  /** Height of the ground in meters (default 0). */
  readonly groundY?: number;
  /** Objects to set down. Without it, all mesh objects except flat ones. */
  readonly objects?: readonly string[];
}

export interface RenderPathtracedContactSheetTool {
  /** Path tracer max ray bounces (2..10, default 6). */
  readonly bounces?: number;
  /** Total contact sheet height in pixels (240..2048, default 600). */
  readonly height?: number;
  /** Whether to attach inline base64 PNG image (default true). */
  readonly includeBase64Image?: boolean;
  /** Optional destination PNG file path. */
  readonly outputPath?: string;
  /** Path tracer samples per pixel per quadrant (4..64, default 16). */
  readonly spp?: number;
  /** Total contact sheet width in pixels (320..2048, default 800). */
  readonly width?: number;
}

export interface ObjectAddGazeboTool {
  /** Total height to cupola spire tip in meters (2.2..18, default 4.8). */
  readonly height?: number;
  /** Optional material for slot 1 (columns, scroll arches & finial). */
  readonly ironMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Pavilion dais radius in meters (1.0..12, default 2.6). */
  readonly radius?: number;
  /** Optional material for slot 2 (ribbed cupola dome roof). */
  readonly roofMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Optional material for slot 0 (stepped marble dais & balustrades). */
  readonly stoneMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddPagodaBridgeTool {
  /** Moon-arch rise height in meters (0.35..8, default 1.45). */
  readonly archHeight?: number;
  /** Optional material for slot 2 (gilded Giboshi onion finials & crest). */
  readonly goldMaterial?: string;
  /** Optional material for slot 1 (curved lacquered handrails & posts). */
  readonly lacquerMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Total horizontal bridge span in meters (2.5..24, default 6.8). */
  readonly span?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Bridge deck width in meters (0.9..8, default 2.0). */
  readonly width?: number;
  /** Optional material for slot 0 (arched timber deck & abutments). */
  readonly woodMaterial?: string;
}

export interface SceneCreateStudioBackdropTool {
  /** Linear RGB studio cyclorama color (default soft charcoal [0.10, 0.11, 0.13]). */
  readonly color?: Vector;
  /** Optional backdrop floor depth in meters (auto-sized if omitted). */
  readonly depth?: number;
  /** Optional backdrop wall height in meters (auto-sized if omitted). */
  readonly height?: number;
  /** Optional object name (default 'StudioCyclorama'). */
  readonly name?: string;
  /** Backdrop surface roughness (0.05..0.98, default 0.72). */
  readonly roughness?: number;
  /** Optional backdrop width in meters (auto-sized from scene bounds if omitted). */
  readonly width?: number;
}

export interface ObjectAddMayanPyramidTool {
  /** Base footprint width in meters (4..40, default 11.0). */
  readonly baseWidth?: number;
  /** Optional material for slot 1 (carved balustrade ramps, serpent heads & roof comb). */
  readonly carvingMaterial?: string;
  /** Optional material for slot 2 (blazing temple fire altar & corner braziers). */
  readonly fireMaterial?: string;
  /** Total height to temple roof comb in meters (2.8..28, default 7.4). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Optional material for slot 0 (stepped limestone tiers, stairs & temple walls). */
  readonly stoneMaterial?: string;
  /** Number of stepped pyramid terraces (4..10, default 7). */
  readonly tiers?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddGramophoneTool {
  /** Optional material for slot 1 (fluted morning-glory brass horn & crank). */
  readonly brassMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Uniform scale multiplier (0.3..8.0, default 1.0). */
  readonly scale?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Optional material for slot 2 (78-RPM shellac record platter). */
  readonly vinylMaterial?: string;
  /** Optional material for slot 0 (carved mahogany plinth box). */
  readonly woodMaterial?: string;
}

export interface ObjectAddJukeboxTool {
  /** Optional material for slot 1 (chrome speaker grille & pilasters). */
  readonly chromeMaterial?: string;
  /** Total jukebox height in meters (0.8..4.0, default 1.56). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Optional material for slot 2 (glowing cathedral-arch neon tubes & display). */
  readonly neonMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Cabinet width in meters (0.42..2.2, default 0.84). */
  readonly width?: number;
  /** Optional material for slot 0 (mahogany/walnut cabinet). */
  readonly woodMaterial?: string;
}

export interface ObjectAddEspressoMachineTool {
  /** Optional material for slot 2 (bakelite handles & gauge dial). */
  readonly accentMaterial?: string;
  /** Optional material for slot 1 (brass levers, cup rail & crown finial). */
  readonly brassMaterial?: string;
  /** Optional material for slot 0 (mirror-chrome boiler & brew groups). */
  readonly chromeMaterial?: string;
  /** Machine height in meters (0.28..1.8, default 0.56). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Machine width in meters (0.32..2.0, default 0.64). */
  readonly width?: number;
}

export interface ObjectAddHoverBikeTool {
  /** Optional material for slot 0 (aerodynamic cowling & fairing). */
  readonly bodyMaterial?: string;
  /** Optional material for slot 1 (chassis spine, saddle & thrusters). */
  readonly frameMaterial?: string;
  /** Optional material for slot 2 (repulsor rings, headlight & plasma exhaust). */
  readonly glowMaterial?: string;
  /** Total bike length in meters (1.2..8.0, default 2.65). */
  readonly length?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Cowling width in meters (0.42..3.0, default 0.86). */
  readonly width?: number;
}

export interface ObjectAddCyberKioskTool {
  /** Stall depth in meters (1.2..5.0, default 2.0). */
  readonly depth?: number;
  /** Awning height in meters (2.2..8.0, default 3.2). */
  readonly height?: number;
  /** Optional material for slot 1 (corrugated awning, vent & bar stools). */
  readonly metalMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Optional material for slot 2 (glowing neon signage & hanging lanterns). */
  readonly neonMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Optional material for slot 0 (composite stall body & counter). */
  readonly structureMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Kiosk width in meters (2.0..10.0, default 3.8). */
  readonly width?: number;
}

export interface SceneDuplicateRadialTool {
  /** Source object name or UUID. */
  readonly object: string;
  /** World circle center [x, y, z] (default [0, 0, 0]). */
  readonly center?: Vector;
  /** Number of copies around the full 360° circle (2..64, default 8). */
  readonly count?: number;
  /** Rotate each copy around Y to face the center (default true). */
  readonly faceCenter?: boolean;
  /** Optional name prefix for generated copies. */
  readonly namePrefix?: string;
  /** Orbit circle radius in meters (0.1..100, default 4.0). */
  readonly radius?: number;
}

export interface SceneMirrorObjectTool {
  /** Source object name or UUID. */
  readonly object: string;
  /** Mirror plane axis: 'x', 'y', or 'z' (default 'x'). */
  readonly axis?: "x" | "y" | "z";
  /** Optional name for the mirrored copy. */
  readonly name?: string;
  /** World coordinate of the mirror plane along the chosen axis (default 0.0). */
  readonly pivot?: number;
}

export interface ObjectAddMarsHabitatTool {
  /** Optional material for slot 1 (titanium plinth, ribs, hatch & comms dish). */
  readonly frameMaterial?: string;
  /** Optional material for slot 2 (glowing panoramic observation windows & beacons). */
  readonly glassMaterial?: string;
  /** Total dome height in meters (1.4..12.0, default 3.6). */
  readonly height?: number;
  /** Optional material for slot 0 (thermal composite dome & airlock shell). */
  readonly hullMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Dome base radius in meters (1.2..12.0, default 3.2). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddMechWalkerTool {
  /** Optional material for slot 0 (armored command cockpit & limb plating). */
  readonly armorMaterial?: string;
  /** Optional material for slot 1 (titanium hydraulics, joints & autocannon barrels). */
  readonly frameMaterial?: string;
  /** Walker height in meters (1.6..12.0, default 3.8). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Optional material for slot 2 (glowing panoramic optic visor & thruster vents). */
  readonly visorMaterial?: string;
  /** Shoulder span width in meters (1.0..8.0, default 2.4). */
  readonly width?: number;
}

export interface SceneAlignToGridTool {
  /** Grid step increment in meters (0.05..50.0, default 1.0). */
  readonly gridSize?: number;
  /** Objects to snap (defaults to all visible mesh objects). */
  readonly objects?: readonly string[];
  /** Whether to also snap vertical Y coordinate (default false, preserving ground contact). */
  readonly snapY?: boolean;
}

export interface SceneCreateRimBackdropLightsTool {
  /** Overall intensity multiplier (0.1..10.0, default 1.0). */
  readonly intensityScale?: number;
  /** Lighting palette preset (default 'warmHero'). */
  readonly style?: "sciFi" | "warmHero" | "noir" | "martian";
  /** Optional hero object name or UUID to frame (defaults to all visible meshes). */
  readonly targetObject?: string;
}

export interface ObjectAddVikingLongshipTool {
  /** Midship beam width in meters (0.9..6.0, default 1.85). */
  readonly beam?: number;
  /** Optional material for slot 1 (gilded dragon head, gunwale trim, shield bosses & stripe). */
  readonly bronzeMaterial?: string;
  /** Hull length in meters (3.5..20.0, default 7.8). */
  readonly length?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Optional material for slot 2 (billowing square sail & round shields). */
  readonly sailMaterial?: string;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Optional material for slot 0 (oak clinker hull, deck, oars & mast). */
  readonly timberMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddNordicHallTool {
  /** Hall depth in meters (4.5..24.0, default 9.2). */
  readonly depth?: number;
  /** Roof ridge height in meters (4.0..18.0, default 7.4). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Optional material for slot 1 (steep shingled roofs & plinth). */
  readonly roofMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Hall width in meters (3.2..16.0, default 6.2). */
  readonly width?: number;
  /** Optional material for slot 2 (warm glowing hearth windows). */
  readonly windowMaterial?: string;
  /** Optional material for slot 0 (carved Norse timber & dragon finials). */
  readonly woodMaterial?: string;
}

export interface SceneScatterCircleTool {
  /** Source object name or UUID. */
  readonly object: string;
  /** Ring center [x, y, z] (default [0, 0, 0]). */
  readonly center?: Vector;
  /** Number of scattered instances (1..128, default 12). */
  readonly count?: number;
  /** Inner exclusion radius in meters (default 3.0). */
  readonly innerRadius?: number;
  /** Maximum uniform scale multiplier (default 1.35). */
  readonly maxScale?: number;
  /** Minimum uniform scale multiplier (default 0.75). */
  readonly minScale?: number;
  /** Outer scatter radius in meters (default 10.0). */
  readonly outerRadius?: number;
  /** Deterministic RNG seed (default 650). */
  readonly seed?: number;
}

export interface CameraCreateDollyZoomClipTool {
  /** Animation clip name (default 'CinemaPushIn'). */
  readonly clipName?: string;
  /** Ending distance multiplier (default 1.9). */
  readonly endDistanceScale?: number;
  /** Frame rate (24/30/60, default 24). */
  readonly fps?: number;
  /** Total clip frames (12..480, default 72). */
  readonly frameCount?: number;
  /** Starting distance multiplier (default 3.6). */
  readonly startDistanceScale?: number;
  /** Optional hero object name or UUID (defaults to visible scene bounds). */
  readonly targetObject?: string;
}

export interface ObjectAddCelestialAstrolabeTool {
  /** Optional material for slot 1 (graduated brass armillary rings & spire). */
  readonly brassMaterial?: string;
  /** Optional material for slot 2 (radiant solar core & planetary orbs). */
  readonly coreMaterial?: string;
  /** Total monument height in meters (1.4..10.0, default 3.4). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Optional material for slot 0 (stepped pedestal base & ringed planet). */
  readonly pedestalMaterial?: string;
  /** Outer meridian ring radius in meters (0.5..5.0, default 1.35). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddVictorianCarouselTool {
  /** Optional material for slot 0 (canopy roof, deck & carousel horses). */
  readonly canopyMaterial?: string;
  /** Optional material for slot 2 (24 carnival marquee bulbs & organ mirrors). */
  readonly glowMaterial?: string;
  /** Optional material for slot 1 (gilded brass poles, cornice & spire). */
  readonly goldMaterial?: string;
  /** Pavilion height in meters (2.4..12.0, default 4.8). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Pavilion radius in meters (1.5..9.0, default 3.2). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface SceneReplaceObjectMaterialsTool {
  /** Target mesh object name or UUID. */
  readonly object: string;
  /** Ordered list of materials to assign to slots 0..N-1. */
  readonly slots: readonly string[];
}

export interface SceneCreateShowcasePedestalTool {
  /** Hero object name or UUID to elevate onto the pedestal. */
  readonly targetObject: string;
  /** Pedestal height in meters (0.2..3.0, default 0.72). */
  readonly height?: number;
  /** Radial margin multiplier around hero footprint (1.1..3.0, default 1.35). */
  readonly marginScale?: number;
  /** Optional pedestal material name or UUID. */
  readonly material?: string;
  /** Optional pedestal object name. */
  readonly name?: string;
}

export interface ObjectAddMediterraneanVillaTool {
  /** Villa depth in meters (3.5..16.0, default 6.2). */
  readonly depth?: number;
  /** Optional material for slot 1 (Aegean dome, barrel-tile roof & shutters). */
  readonly domeRoofMaterial?: string;
  /** Total dome height in meters (3.6..16.0, default 6.8). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Optional material for slot 0 (whitewashed Cycladic plaster & arches). */
  readonly stuccoMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Villa width in meters (4.0..20.0, default 8.4). */
  readonly width?: number;
  /** Optional material for slot 2 (warm glowing evening interior windows). */
  readonly windowMaterial?: string;
}

export interface ObjectAddBaroqueCarriageTool {
  /** Optional material for slot 0 (lacquered royal coach cabin & roof). */
  readonly cabinMaterial?: string;
  /** Optional material for slot 1 (24k gilded wheels, C-springs & roof crown). */
  readonly goldMaterial?: string;
  /** Total crown height in meters (1.6..6.0, default 2.65). */
  readonly height?: number;
  /** Optional material for slot 2 (glowing cabin windows & twin coach lanterns). */
  readonly lanternMaterial?: string;
  /** Coach chassis length in meters (2.4..10.0, default 4.4). */
  readonly length?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface SceneCloneObjectGridTool {
  /** Source object name or UUID. */
  readonly object: string;
  /** Center the grid around the source object's position (default true). */
  readonly centered?: boolean;
  /** Number of columns along X (1..16, default 3). */
  readonly columns?: number;
  /** Number of rows along Z (1..16, default 3). */
  readonly rows?: number;
  /** Column spacing along X in meters (default 3.0). */
  readonly spacingX?: number;
  /** Row spacing along Z in meters (default 3.0). */
  readonly spacingZ?: number;
}

export interface SceneApplyStudioLookTool {
  /** Curated studio mood preset. */
  readonly look: "mediterraneanSunset" | "cyberNoir" | "nordicForest" | "marsFrontier" | "palaceCandlelight" | "studioClean";
}

export interface ObjectAddAtlantisTempleTool {
  /** Optional material for slot 2 (glowing power crystal & dome oculus). */
  readonly crystalMaterial?: string;
  /** Optional material for slot 1 (gilded bronze dome ribs, capitals & trident). */
  readonly goldMaterial?: string;
  /** Dome crown height in meters (3.6..18.0, default 7.2). */
  readonly height?: number;
  /** Optional material for slot 0 (marble stylobate, columns & entablature). */
  readonly marbleMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Tholos stylobate radius in meters (2.0..12.0, default 4.2). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddGuardianDragonTool {
  /** Optional material for slot 1 (gilded horns, wing bones & plinth trim). */
  readonly accentMaterial?: string;
  /** Optional material for slot 0 (sculpted dragon body & wings). */
  readonly bodyMaterial?: string;
  /** Optional material for slot 2 (glowing dragon eyes & heart crystal). */
  readonly eyeMaterial?: string;
  /** Monument height in meters (1.8..12.0, default 3.8). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Outstretched wingspan in meters (2.0..14.0, default 4.6). */
  readonly wingspan?: number;
}

export interface SceneExportGlbAndUsdzTool {
  /** Destination folder path. */
  readonly outputDirectory: string;
  /** Approved conversion losses. Review before passing all. */
  readonly allowLoss?: readonly string[];
  /** Optional output filename stem (defaults to scene name). */
  readonly baseName?: string;
}

export interface ObjectAddVintageMotorcycleTool {
  /** Optional material for slot 0 (teardrop tank, mudguard & quilted saddle). */
  readonly bodyMaterial?: string;
  /** Optional material for slot 1 (chrome forks, engine, twin exhausts & spoked wheels). */
  readonly chromeMaterial?: string;
  /** Handlebar height in meters (0.75..3.0, default 1.15). */
  readonly height?: number;
  /** Optional material for slot 2 (glowing vintage headlamp & tail lamp). */
  readonly lampMaterial?: string;
  /** Motorcycle wheelbase length in meters (1.4..5.0, default 2.25). */
  readonly length?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddSwissChaletTool {
  /** Chalet depth in meters (4.0..18.0, default 7.4). */
  readonly depth?: number;
  /** Roof ridge height in meters (4.0..16.0, default 6.8). */
  readonly height?: number;
  /** Optional object name. */
  readonly name?: string;
  /** Optional material for slot 1 (alpine stone base, chimney & snow-capped roof). */
  readonly roofStoneMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Optional material for slot 0 (carved timber walls, balcony & rafters). */
  readonly timberMaterial?: string;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Chalet width in meters (4.2..20.0, default 8.4). */
  readonly width?: number;
  /** Optional material for slot 2 (warm glowing hearth windows). */
  readonly windowMaterial?: string;
}

export interface SceneNormalizeScaleTool {
  /** Target object name or UUID. */
  readonly object: string;
  /** Desired world-space vertical height in meters (0.01..500.0). */
  readonly targetHeightMeters: number;
  /** Snap object base back to its original Y minimum after scaling (default true). */
  readonly keepGrounded?: boolean;
}

export interface SceneRenameObjectsBatchTool {
  /** List of {object, newName} rename pairs. */
  readonly renames: readonly ({ readonly newName: string; readonly object: string; })[];
}

export interface ObjectAddTajMahalTool {
  /** Optional material for slot 1 (gilded lotus finials & inlaid frieze trims). */
  readonly goldMaterial?: string;
  /** Central onion dome apex height in meters (5.5..26.0, default 11.5). */
  readonly height?: number;
  /** Optional material for slot 0 (marble mausoleum, onion dome & minarets). */
  readonly marbleMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Terrace width in meters (6.0..32.0, default 14.0). */
  readonly width?: number;
  /** Optional material for slot 2 (warm glowing recessed iwan archways). */
  readonly windowMaterial?: string;
}

export interface ObjectAddSuspensionBridgeTool {
  /** Optional material for slot 1 (piers, roadway deck & suspenders). */
  readonly deckMaterial?: string;
  /** Optional material for slot 2 (glowing roadway beacons & tower strobes). */
  readonly lampMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Total bridge span length along X in meters (10.0..60.0, default 24.0). */
  readonly span?: number;
  /** Optional material for slot 0 (Art-Deco steel towers & catenary main cables). */
  readonly steelMaterial?: string;
  /** Stepped portal tower height in meters (4.5..24.0, default 9.5). */
  readonly towerHeight?: number;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddImperialGateTool {
  /** Central roof peak height in meters (2.8..12.0, default 5.6). */
  readonly height?: number;
  /** Optional material for slot 2 (suspended glowing silk lanterns). */
  readonly lanternMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Optional material for slot 0 (vermilion columns & carved plinths). */
  readonly pillarMaterial?: string;
  /** Optional material for slot 1 (glazed upturned roofs & gilded brackets). */
  readonly roofMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Gate span width in meters (3.6..16.0, default 7.4). */
  readonly width?: number;
}

export interface ObjectAddRoyalCrownTool {
  /** Optional material for slot 1 (24k sovereign gold circlet, arches & cross). */
  readonly goldMaterial?: string;
  /** Total cushion-to-cross height in meters (0.28..4.0, default 0.78). */
  readonly height?: number;
  /** Optional material for slot 2 (crown jewels & crowning orb). */
  readonly jewelMaterial?: string;
  /** Optional object name. */
  readonly name?: string;
  /** Circlet radius in meters (0.20..3.0, default 0.55). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World translation [x, y, z]. */
  readonly translation?: Vector;
  /** Optional material for slot 0 (tufted velvet cushion & cap). */
  readonly velvetMaterial?: string;
}

export interface SceneFocusCameraOnObjectTool {
  /** Hero object name or UUID. */
  readonly object: string;
  /** Horizontal orbit angle in degrees (default 28). */
  readonly azimuthDegrees?: number;
  /** Optional camera name. */
  readonly cameraName?: string;
  /** Distance multiplier relative to hero radius (default 3.0). */
  readonly distanceScale?: number;
  /** Vertical elevation angle in degrees (default 18). */
  readonly elevationDegrees?: number;
  /** Lens focal length in mm (18..200, default 50). */
  readonly focalLengthMM?: number;
}

export interface SceneCreateReflectionPoolTool {
  /** Pool length along Z in meters (default 10.0). */
  readonly length?: number;
  /** Optional custom marble rim material. */
  readonly rimMaterial?: string;
  /** Optional monument object name or UUID to place the reflecting pool in front of (+Z). */
  readonly targetObject?: string;
  /** Optional custom water material. */
  readonly waterMaterial?: string;
  /** Pool width in meters (default 5.5). */
  readonly width?: number;
}

export interface ObjectAddDutchWindmillTool {
  /** Material for slot 2 (sail cloth & stone plinth). */
  readonly canvasMaterial?: string;
  /** Total tower height in meters (default 6.4). */
  readonly height?: number;
  /** Object name (default DutchWindmill). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Tip-to-tip wind-sail span in meters (default 4.6). */
  readonly sailSpan?: number;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 1 (gallery, beams & sail spars). */
  readonly timberMaterial?: string;
  /** Material for slot 0 (tower & thatched cap). */
  readonly towerMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddCrystalFountainTool {
  /** Material for slot 1 (brass coping & spire). */
  readonly brassMaterial?: string;
  /** Total height in meters (default 3.6). */
  readonly height?: number;
  /** Object name (default CrystalFountain). */
  readonly name?: string;
  /** Basin radius in meters (default 2.6). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 0 (stone basin & bowls). */
  readonly stoneMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Material for slot 2 (crystal water & glowing arcs). */
  readonly waterMaterial?: string;
}

export interface SceneDuplicateAlongLineTool {
  /** Source object name or UUID. */
  readonly object: string;
  /** Number of duplicates to create (1..64, default 5). */
  readonly count?: number;
  /** Optional end position [x, y, z]. If omitted, uses `step` offset per copy. */
  readonly end?: Vector;
  /** Optional name prefix for duplicates. */
  readonly namePrefix?: string;
  /** Optional start position [x, y, z] (defaults to source object's translation). */
  readonly start?: Vector;
  /** Per-copy offset [dx, dy, dz] when `end` is not provided (default [2.0, 0, 0]). */
  readonly step?: Vector;
  /** Optional incremental Y rotation in degrees per duplicate (default 0). */
  readonly yawStepDegrees?: number;
}

export interface SceneBatchSetVisibilityTool {
  /** Target visibility state (true = show, false = hide). */
  readonly visible: boolean;
  /** Optional explicit list of object names or UUIDs. */
  readonly objects?: readonly string[];
  /** Optional case-insensitive name prefix to match objects (e.g. 'Lamp_'). */
  readonly prefix?: string;
}

export interface ObjectAddTulipBedTool {
  /** Bed depth in meters (default 1.6). */
  readonly depth?: number;
  /** Object name (default TulipFlowerBed). */
  readonly name?: string;
  /** Material for slot 2 (tulip petals). */
  readonly petalMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Number of flower rows (2..6, default 3). */
  readonly rows?: number;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 0 (garden soil & edging). */
  readonly soilMaterial?: string;
  /** Material for slot 1 (emerald stems & leaves). */
  readonly stemMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Bed width in meters (default 3.2). */
  readonly width?: number;
}

export interface ObjectAddRomanAqueductTool {
  /** Number of lower-tier grand arches (2..10, default 4). */
  readonly arches?: number;
  /** Total height in meters (default 6.2). */
  readonly height?: number;
  /** Total span length in meters (default 16.0). */
  readonly length?: number;
  /** Object name (default RomanAqueduct). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 0 (carved stone piers & spandrels). */
  readonly stoneMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Material for slot 1 (keystones & cornice ledges). */
  readonly trimMaterial?: string;
  /** Material for slot 2 (top water channel). */
  readonly waterMaterial?: string;
}

export interface SceneCreateBoulevardTool {
  /** Source object name or UUID. */
  readonly object: string;
  /** Optional center axis X coordinate (default 0.0). */
  readonly centerX?: number;
  /** Rotate left/right copies by +/-90 deg to face the boulevard axis (default false). */
  readonly faceInward?: boolean;
  /** Lateral X offset from center axis in meters (default 4.5). */
  readonly halfWidth?: number;
  /** Optional prefix for created boulevard instances. */
  readonly namePrefix?: string;
  /** Number of left/right pairs to generate (1..24, default 4). */
  readonly pairs?: number;
  /** Starting Z coordinate (default 2.0). */
  readonly startZ?: number;
  /** Z spacing step between pairs (default -3.2). */
  readonly stepZ?: number;
  /** Optional Y elevation override. */
  readonly y?: number;
}

export interface SceneCompareRenderModesTool {
  /** Directory path where raster.png and pathtracer.png will be saved. */
  readonly outputDirectory: string;
  /** Optional camera name or UUID. */
  readonly camera?: string;
  /** Image height in pixels (default 300). */
  readonly height?: number;
  /** Path tracer samples per pixel (default 16). */
  readonly spp?: number;
  /** Image width in pixels (default 480). */
  readonly width?: number;
}

export interface ObjectAddCyberMonorailTool {
  /** Material for slot 1 (tinted panoramic windows & nose glass). */
  readonly glassMaterial?: string;
  /** Material for slot 0 (aerospace titanium hull & guideway). */
  readonly hullMaterial?: string;
  /** Train length in meters (default 16.0). */
  readonly length?: number;
  /** Object name (default CyberMonorail). */
  readonly name?: string;
  /** Material for slot 2 (glowing maglev rail & headlight strips). */
  readonly neonMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddHoloBillboardTowerTool {
  /** Total tower height in meters (default 12.0). */
  readonly height?: number;
  /** Object name (default HoloBillboardTower). */
  readonly name?: string;
  /** Material for slot 2 (neon bezel & summit beacon). */
  readonly neonMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 1 (holographic display screens). */
  readonly screenMaterial?: string;
  /** Material for slot 0 (dark steel truss frame). */
  readonly steelMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
}

export interface SceneRandomizeTransformsTool {
  /** Optional explicit list of object names or UUIDs. */
  readonly objects?: readonly string[];
  /** Max +/- [dx, dy, dz] meters jitter (default [0.25, 0.0, 0.25]). */
  readonly positionJitter?: Vector;
  /** Optional case-insensitive name prefix to match objects. */
  readonly prefix?: string;
  /** Max +/- proportional uniform scale factor (default 0.12). */
  readonly scaleJitter?: number;
  /** Deterministic RNG seed (default 42). */
  readonly seed?: number;
  /** Max +/- yaw rotation jitter in degrees (default 15.0). */
  readonly yawJitterDegrees?: number;
}

export interface SceneCreateNeonSkylineTool {
  /** Optional custom rooftop beacon material. */
  readonly beaconMaterial?: string;
  /** Number of skyline towers (3..24, default 9). */
  readonly count?: number;
  /** Optional custom facade material (defaults to auto-created NeonRainSkylineGlass). */
  readonly facadeMaterial?: string;
  /** Maximum tower height in meters (default 24.0). */
  readonly maxHeight?: number;
  /** Minimum tower height in meters (default 11.0). */
  readonly minHeight?: number;
  /** Optional name prefix (default SkylineTower). */
  readonly namePrefix?: string;
  /** Deterministic layout seed (default 73). */
  readonly seed?: number;
  /** Total horizontal skyline span along X in meters (default 46.0). */
  readonly spanWidth?: number;
  /** Base Z depth for the skyline backdrop (default -28.0). */
  readonly zPosition?: number;
}

export interface ObjectAddVenetianPalazzoTool {
  /** Total palazzo height in meters (default 7.8). */
  readonly height?: number;
  /** Material for slot 1 (Istrian marble columns, balcony & cornices). */
  readonly marbleMaterial?: string;
  /** Object name (default VenetianPalazzo). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Material for slot 0 (fresco stucco walls & roof). */
  readonly wallMaterial?: string;
  /** Facade width in meters (default 8.4). */
  readonly width?: number;
  /** Material for slot 2 (glowing warm salon windows). */
  readonly windowMaterial?: string;
}

export interface ObjectAddBellCampanileTool {
  /** Material for slot 0 (terracotta brick shaft). */
  readonly brickMaterial?: string;
  /** Total tower height in meters (default 14.8). */
  readonly height?: number;
  /** Material for slot 1 (marble plinth, belfry & attic). */
  readonly marbleMaterial?: string;
  /** Object name (default BellCampanile). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 2 (patina copper spire & bronze bell). */
  readonly spireMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
}

export interface SceneAlignObjectsRowTool {
  /** Row axis: 'x' or 'z' (default 'x'). */
  readonly axis?: "x" | "z";
  /** Gap in meters between adjacent object bounding boxes (default 0.5). */
  readonly gap?: number;
  /** Optional explicit ordered list of object names or UUIDs. */
  readonly objects?: readonly string[];
  /** Optional case-insensitive name prefix to match objects. */
  readonly prefix?: string;
  /** Optional starting coordinate along the chosen axis (default centered around 0). */
  readonly startCoordinate?: number;
}

export interface SceneCreateCanalCorridorTool {
  /** Water channel width between quays in meters (default 8.4). */
  readonly canalWidth?: number;
  /** Corridor length along Z in meters (default 44.0). */
  readonly length?: number;
  /** Optional custom mooring post material. */
  readonly postMaterial?: string;
  /** Optional custom quay stone material. */
  readonly quayMaterial?: string;
  /** Sidewalk quay width on each side in meters (default 10.0). */
  readonly quayWidth?: number;
  /** Optional custom canal water material. */
  readonly waterMaterial?: string;
}

export interface ObjectAddEiffelTowerTool {
  /** Material for slot 2 (champagne deck lights & summit lighthouse beacon). */
  readonly beaconMaterial?: string;
  /** Total tower height in meters (default 17.5). */
  readonly height?: number;
  /** Material for slot 0 (wrought iron lattice & spire). */
  readonly ironMaterial?: string;
  /** Object name (default EiffelIronTower). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Material for slot 1 (base footings, decorative arches & deck railings). */
  readonly trimMaterial?: string;
}

export interface ObjectAddAstralPortalTool {
  /** Material for slot 1 (gilded chevron housings & step trim). */
  readonly chevronMaterial?: string;
  /** Object name (default AstralPortal). */
  readonly name?: string;
  /** Portal ring radius in meters (default 3.2). */
  readonly radius?: number;
  /** Material for slot 0 (carved portal ring & dais). */
  readonly ringMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Material for slot 2 (quantum aurora plasma event horizon). */
  readonly vortexMaterial?: string;
}

export interface SceneAutoComposeHeroShotTool {
  /** Horizontal camera angle around Y in degrees (default 28.0). */
  readonly azimuthDegrees?: number;
  /** Name for the composed hero camera (default AutoHeroCam). */
  readonly cameraName?: string;
  /** Optional Cinema Color Grading LUT (default kodak2383). */
  readonly colorLook?: string;
  /** Vertical elevation angle in degrees (default 18.0). */
  readonly elevationDegrees?: number;
  /** Cinema lens focal length in mm (default 35.0). */
  readonly focalLengthMM?: number;
}

export interface SceneExportAllFormatsTool {
  /** Destination directory where all 5 master deliverables will be written. */
  readonly outputDirectory: string;
  /** Approved conversion losses. Review before passing all. */
  readonly allowLoss?: readonly string[];
  /** Base filename stem (defaults to active document name). */
  readonly baseName?: string;
  /** Preview PNG height (default 400). */
  readonly height?: number;
  /** Preview PNG path tracer samples per pixel (default 24). */
  readonly spp?: number;
  /** Preview PNG width (default 640). */
  readonly width?: number;
}

export interface ObjectAddIncaSunTempleTool {
  /** Material for slot 2 (beaten 24k sun disc & golden solstice trim). */
  readonly goldMaterial?: string;
  /** Total sanctuary height in meters (default 5.6). */
  readonly height?: number;
  /** Object name (default IncaSunTemple). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 0 (curved Inca polygonal granite walls). */
  readonly stoneMaterial?: string;
  /** Material for slot 1 (stepped terraces, steps & Intihuatana stone). */
  readonly terraceMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Base width in meters (default 9.2). */
  readonly width?: number;
}

export interface ObjectAddRopeBridgeTool {
  /** Object name (default SuspensionRopeBridge). */
  readonly name?: string;
  /** Material for slot 1 (weathered timber walkway planks). */
  readonly plankMaterial?: string;
  /** Material for slot 2 (braided golden fiber cables & suspenders). */
  readonly ropeMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Bridge span in meters (default 14.0). */
  readonly span?: number;
  /** Material for slot 0 (carved stone anchor towers). */
  readonly stoneMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
}

export interface SceneCreateTerraceStepsTool {
  /** Width of the widest bottom terrace in meters (default 22.0). */
  readonly baseWidth?: number;
  /** Optional top meadow grass material. */
  readonly grassMaterial?: string;
  /** Optional name prefix (default IncaTerrace). */
  readonly namePrefix?: string;
  /** Front Z position of the bottom terrace (default 2.0). */
  readonly startZ?: number;
  /** Depth of each step along Z in meters (default 3.2). */
  readonly tierDepth?: number;
  /** Vertical rise per tier in meters (default 0.95). */
  readonly tierHeight?: number;
  /** Number of ascending terrace tiers (2..10, default 4). */
  readonly tiers?: number;
  /** Optional retaining stone masonry material. */
  readonly wallMaterial?: string;
}

export interface SceneInspectMaterialUsageTool {
  /** Most materials to list (1-200, default 100). */
  readonly limit?: number;
  /** Only materials whose name contains this text. */
  readonly match?: string;
  /** Name or UUID. Only materials of this object and its children. */
  readonly object?: string;
  /** Materials to skip, to read on (default 0). */
  readonly offset?: number;
}

export interface ObjectAddPetraTreasuryTool {
  /** Total facade height in meters (default 11.8). */
  readonly height?: number;
  /** Object name (default PetraTreasury). */
  readonly name?: string;
  /** Material for slot 2 (glowing recessed sanctuary chamber). */
  readonly portalMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 0 (rose sandstone cliff & columns). */
  readonly stoneMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Material for slot 1 (carved capitals, pediments & urn). */
  readonly trimMaterial?: string;
  /** Facade width in meters (default 11.4). */
  readonly width?: number;
}

export interface ObjectAddCaravanTentTool {
  /** Material for slot 0 (woven tapestry canopy & floor carpet). */
  readonly fabricMaterial?: string;
  /** Center mast height in meters (default 3.2). */
  readonly height?: number;
  /** Material for slot 2 (glowing hanging oasis lantern). */
  readonly lanternMaterial?: string;
  /** Object name (default DesertCaravanTent). */
  readonly name?: string;
  /** Material for slot 1 (cedar poles & brass finials). */
  readonly poleMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Tent width in meters (default 4.6). */
  readonly width?: number;
}

export interface SceneCreateCanyonCorridorTool {
  /** Optional sandstone canyon cliff material. */
  readonly cliffMaterial?: string;
  /** Open width between canyon walls in meters (default 14.0). */
  readonly corridorWidth?: number;
  /** Corridor length along Z in meters (default 36.0). */
  readonly length?: number;
  /** Optional desert sand floor material. */
  readonly sandMaterial?: string;
  /** Cliff wall height in meters (default 16.0). */
  readonly wallHeight?: number;
}

export interface ObjectAddJapaneseTeahouseTool {
  /** Total roof ridge height in meters (default 4.6). */
  readonly height?: number;
  /** Object name (default JapaneseTeaHouse). */
  readonly name?: string;
  /** Material for slot 1 (swept slate pagoda roof). */
  readonly roofMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 2 (backlit shoji paper lattice walls). */
  readonly shojiMaterial?: string;
  /** Material for slot 0 (cedar pilings, veranda & beams). */
  readonly timberMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Teahouse width in meters (default 6.2). */
  readonly width?: number;
}

export interface ObjectAddSakuraTreeTool {
  /** Material for slot 2 (blush blossom puff highlights). */
  readonly accentMaterial?: string;
  /** Material for slot 0 (gnarled dark cherry bark). */
  readonly barkMaterial?: string;
  /** Material for slot 1 (primary sakura canopy clusters). */
  readonly blossomMaterial?: string;
  /** Tree height in meters (default 4.8). */
  readonly height?: number;
  /** Object name (default SakuraCherryTree). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
}

export interface SceneCreateSteppingStonePathTool {
  /** Number of stepping stones (3..32, default 9). */
  readonly count?: number;
  /** Lateral S-curve meander amplitude in meters (default 1.1). */
  readonly curveAmplitude?: number;
  /** Ending world position [x, y, z] (default [0, 0.05, -6]). */
  readonly end?: Vector;
  /** Optional stone material name or UUID. */
  readonly material?: string;
  /** Optional name prefix (default SteppingStone). */
  readonly namePrefix?: string;
  /** Starting world position [x, y, z] (default [0, 0.05, 6]). */
  readonly start?: Vector;
  /** Average stone radius in meters (default 0.48). */
  readonly stoneRadius?: number;
}

export interface SceneSetAllLightsIntensityScaleTool {
  /** Scalar multiplier applied to all lights' intensity (e.g. 1.25 or 0.75). */
  readonly multiplier: number;
}

export interface ObjectAddFairytaleCastleTool {
  /** Material for slot 2 (gilded ridge cresting & finials). */
  readonly goldMaterial?: string;
  /** Object name (default FairytaleCastle). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Architectural scale multiplier (0.35..4.0, default 1.0). */
  readonly scaleFactor?: number;
  /** Material for slot 1 (conical slate spires & gable roof). */
  readonly slateRoofMaterial?: string;
  /** Material for slot 0 (castle limestone & bastion walls). */
  readonly stoneMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Material for slot 3 (glowing Romanesque palace windows & lantern gallery). */
  readonly windowGlowMaterial?: string;
}

export interface ObjectAddSnowyPineTool {
  /** Material for slot 0 (cedar trunk bark). */
  readonly barkMaterial?: string;
  /** Material for slot 1 (evergreen spruce needles). */
  readonly foliageMaterial?: string;
  /** Tree height in meters (1.8..18.0, default 5.5). */
  readonly height?: number;
  /** Object name (default SnowyPine). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 2 (frosted snow drift caps). */
  readonly snowMaterial?: string;
  /** Number of scalloped bough tiers (4..8, default 6). */
  readonly tiers?: number;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
}

export interface SceneCreatePineForestTool {
  /** Optional bark material name or UUID. */
  readonly barkMaterial?: string;
  /** Forest center [x, y, z] (default [0, 0, 0]). */
  readonly center?: Vector;
  /** Number of pine trees (3..64, default 18). */
  readonly count?: number;
  /** Optional foliage material name or UUID. */
  readonly foliageMaterial?: string;
  /** Central clearing radius kept clear in meters (default 8.0). */
  readonly innerRadius?: number;
  /** Maximum tree height in meters (default 7.6). */
  readonly maxHeight?: number;
  /** Minimum tree height in meters (default 3.8). */
  readonly minHeight?: number;
  /** Optional tree name prefix (default AlpinePine). */
  readonly namePrefix?: string;
  /** Outer forest radius in meters (default 24.0). */
  readonly outerRadius?: number;
  /** Deterministic PRNG seed (default 79). */
  readonly seed?: number;
  /** Optional snow cap material name or UUID. */
  readonly snowMaterial?: string;
}

export interface SceneExportCameraPresetsJsonTool {
  /** Optional destination JSON file path on disk. */
  readonly outputPath?: string;
}

export interface ObjectAddColosseumArenaTool {
  /** Material for slot 1 (imperial bronze medallions & braziers). */
  readonly bronzeMaterial?: string;
  /** Material for slot 2 (glowing arena brazier fire). */
  readonly flameMaterial?: string;
  /** Object name (default ColosseumArena). */
  readonly name?: string;
  /** Amphitheatre outer radius in meters (4.0..24.0, default 8.5). */
  readonly radius?: number;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 0 (Roman travertine colonnade). */
  readonly stoneMaterial?: string;
  /** Number of stacked arched arcade stories (2..4, default 3). */
  readonly tiers?: number;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddFloatingCitadelTool {
  /** Material for slot 2 (soaring cosmic crystal spires). */
  readonly crystalMaterial?: string;
  /** Material for slot 3 (levitating gilded astral halo rings). */
  readonly goldMaterial?: string;
  /** Material for slot 1 (marble rotunda plinth & pillars). */
  readonly marbleMaterial?: string;
  /** Object name (default FloatingCrystalCitadel). */
  readonly name?: string;
  /** Material for slot 0 (faceted floating island rock). */
  readonly rockMaterial?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Citadel scale multiplier (0.35..4.0, default 1.0). */
  readonly scaleFactor?: number;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
}

export interface SceneCreateFloatingIslandsTool {
  /** Archipelago center [x, y, z] (default [0, 6, -12]). */
  readonly center?: Vector;
  /** Number of floating islands (3..32, default 9). */
  readonly count?: number;
  /** Optional crystal spire material name or UUID. */
  readonly crystalMaterial?: string;
  /** Minimum horizontal orbit radius in meters (default 9.0). */
  readonly innerRadius?: number;
  /** Maximum vertical offset from center.y in meters (default 5.5). */
  readonly maxElevation?: number;
  /** Minimum vertical offset from center.y in meters (default -2.5). */
  readonly minElevation?: number;
  /** Optional name prefix (default SkyIsland). */
  readonly namePrefix?: string;
  /** Maximum horizontal orbit radius in meters (default 24.0). */
  readonly outerRadius?: number;
  /** Optional rock material name or UUID. */
  readonly rockMaterial?: string;
  /** Deterministic PRNG seed (default 80). */
  readonly seed?: number;
}

export interface ObjectAddTriumphalArchTool {
  /** Material for slot 1 (gilded bronze plaque, medallions & quadriga). */
  readonly goldMaterial?: string;
  /** Total arch height in meters (5.0..22.0, default 9.2). */
  readonly height?: number;
  /** Material for slot 2 (warm central portal sconces). */
  readonly lanternMaterial?: string;
  /** Object name (default TriumphalArch). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 0 (marble/travertine piers & attic). */
  readonly stoneMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Total arch width in meters (6.0..28.0, default 11.5). */
  readonly width?: number;
}

export interface ObjectAddOverwaterBungalowTool {
  /** Bungalow deck depth in meters (3.8..14.0, default 6.2). */
  readonly depth?: number;
  /** Material for slot 2 (glowing panoramic villa windows). */
  readonly glowMaterial?: string;
  /** Object name (default OverwaterBungalow). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 1 (woven palm-thatch roof & sun loungers). */
  readonly thatchMaterial?: string;
  /** Material for slot 0 (teak pilings, deck & cabin walls). */
  readonly timberMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Bungalow deck width in meters (3.4..12.0, default 5.4). */
  readonly width?: number;
}

export interface SceneCreateLagoonResortPierTool {
  /** Optional warm villa window material. */
  readonly glowMaterial?: string;
  /** Number of left/right bungalow pairs along the pier (1..6, default 3). */
  readonly pairs?: number;
  /** Lateral offset of bungalows from pier centerline in meters (default 5.6). */
  readonly pierHalfOffset?: number;
  /** Distance along -Z between bungalow pairs in meters (default 8.8). */
  readonly spacingZ?: number;
  /** Starting Z coordinate of the pier (default 6.0). */
  readonly startZ?: number;
  /** Optional woven palm-thatch material. */
  readonly thatchMaterial?: string;
  /** Optional teak timber material. */
  readonly timberMaterial?: string;
}

export interface ObjectAddOrientalPalaceTool {
  /** Palace depth in meters (5.5..20.0, default 9.5). */
  readonly depth?: number;
  /** Material for slot 1 (ribbed turquoise melon dome & glazed friezes). */
  readonly domeMaterial?: string;
  /** Material for slot 3 (warm sanctuary arched portals & lantern windows). */
  readonly glowMaterial?: string;
  /** Material for slot 2 (24k gilded finials, balconies & crests). */
  readonly goldMaterial?: string;
  /** Palace overall height in meters (7.5..24.0, default 12.5). */
  readonly height?: number;
  /** Material for slot 0 (stone masonry, plinth & minarets). */
  readonly masonryMaterial?: string;
  /** Object name (default OrientalPalace). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Palace width in meters (8.0..28.0, default 14.0). */
  readonly width?: number;
}

export interface ObjectAddFantasyMushroomTreeTool {
  /** Material for slot 1 (domed canopy cap). */
  readonly capMaterial?: string;
  /** Canopy umbrella cap radius in meters (0.8..7.5, default 2.4). */
  readonly capRadius?: number;
  /** Material for slot 2 (luminous gills & glowing spore nodules). */
  readonly glowMaterial?: string;
  /** Tree height in meters (1.6..16.0, default 5.4). */
  readonly height?: number;
  /** Object name (default BiolumMushroomTree). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 0 (flared organic stalk & roots). */
  readonly stalkMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
}

export interface SceneCreateLanternGarlandTool {
  /** End anchor [x, y, z] in meters (required). */
  readonly end: Vector;
  /** Start anchor [x, y, z] in meters (required). */
  readonly start: Vector;
  /** Add subtle warm point lights along the garland (default true). */
  readonly addPointLights?: boolean;
  /** Number of glowing hanging lanterns along the catenary (2..24, default 9). */
  readonly lanternCount?: number;
  /** Optional glowing emissive lantern material. */
  readonly lanternMaterial?: string;
  /** Lantern globe radius in meters (0.06..0.6, default 0.18). */
  readonly lanternRadius?: number;
  /** Prefix for garland objects (default LanternGarland). */
  readonly namePrefix?: string;
  /** Midpoint catenary drop sag in meters (0.0..6.0, default 1.1). */
  readonly sag?: number;
}

export interface SceneExportTurntableFramesManifestTool {
  /** Absolute or workspace-relative output JSON path (required). */
  readonly path: string;
  /** Camera elevation angle in degrees above horizon (5..70, default 22). */
  readonly elevationDegrees?: number;
  /** Number of evenly spaced orbit angles (4..72, default 24). */
  readonly frameCount?: number;
}

export interface ObjectAddHimalayanStupaTool {
  /** Material for slot 2 (crimson/turquoise frieze accents). */
  readonly accentMaterial?: string;
  /** Mandala base width in meters (4.5..24.0, default 9.5). */
  readonly baseWidth?: number;
  /** Material for slot 3 (warm butter-lamp niches). */
  readonly glowMaterial?: string;
  /** Material for slot 1 (gilded Harmika, 13-step spire & finial). */
  readonly goldMaterial?: string;
  /** Overall stupa height in meters (5.5..26.0, default 11.8). */
  readonly height?: number;
  /** Material for slot 0 (whitewashed mandala & Anda dome). */
  readonly masonryMaterial?: string;
  /** Object name (default HimalayanStupa). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
}

export interface ObjectAddAlpineCableCarTool {
  /** Material for slot 2 (panoramic bay window glass). */
  readonly glassMaterial?: string;
  /** Material for slot 3 (warm cabin interior glow). */
  readonly glowMaterial?: string;
  /** Cabin body height in meters (1.8..4.5, default 2.5). */
  readonly height?: number;
  /** Material for slot 0 (painted alpine aluminum hull). */
  readonly hullMaterial?: string;
  /** Cabin length in meters (2.2..8.0, default 3.6). */
  readonly length?: number;
  /** Object name (default AlpineCableCar). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 1 (brushed steel hanger arm & pulleys). */
  readonly steelMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Cabin width in meters (1.6..5.0, default 2.4). */
  readonly width?: number;
}

export interface SceneCreatePrayerFlagCanopyTool {
  /** Central high spire anchor [x, y, z] in meters (required). */
  readonly apex: Vector;
  /** Height of outer anchor points in meters (default 1.8). */
  readonly anchorY?: number;
  /** Number of prayer flags per strand (4..18, default 10). */
  readonly flagsPerStrand?: number;
  /** Prefix for prayer flag objects (default PrayerFlags). */
  readonly namePrefix?: string;
  /** Horizontal radial span to outer anchors in meters (3.0..28.0, default 10.5). */
  readonly radius?: number;
  /** Catenary drop sag per strand in meters (default 1.2). */
  readonly sag?: number;
  /** Number of radiating flag strands (3..12, default 6). */
  readonly strandCount?: number;
}

export interface SceneExportStudioPortfolioHtmlTool {
  /** Destination .html file path (required). */
  readonly outputPath: string;
  /** Embedded render height in px (240..1080, default 720). */
  readonly height?: number;
  /** Path tracer samples per pixel (4..128, default 48). */
  readonly spp?: number;
  /** Optional hero title displayed on the portfolio page. */
  readonly title?: string;
  /** Optional companion .usdz filename for Apple Quick Look AR button. */
  readonly usdzFilename?: string;
  /** Embedded render width in px (320..1920, default 1280). */
  readonly width?: number;
}

export interface ObjectAddVictorianConservatoryTool {
  /** Conservatory depth in meters (6.0..18.0, default 9.0). */
  readonly depth?: number;
  /** Material for slot 2 (crystal skylight glazing). */
  readonly glassMaterial?: string;
  /** Material for slot 3 (warm glowing botanical interior). */
  readonly glowMaterial?: string;
  /** Overall height in meters (7.0..20.0, default 11.5). */
  readonly height?: number;
  /** Material for slot 1 (blackened Victorian wrought iron). */
  readonly ironMaterial?: string;
  /** Object name (default VictorianConservatory). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Material for slot 0 (limestone plinth & dwarf walls). */
  readonly stoneMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
  /** Conservatory width in meters (10.0..32.0, default 18.0). */
  readonly width?: number;
}

export interface ObjectAddDeepSeaJellyfishTool {
  /** Material for slot 0 (bioluminescent translucent bell). */
  readonly bellMaterial?: string;
  /** Bell dome radius in meters (0.35..4.0, default 1.15). */
  readonly bellRadius?: number;
  /** Material for slot 1 (glowing margin ring & oral hood). */
  readonly marginMaterial?: string;
  /** Object name (default BiolumJellyfish). */
  readonly name?: string;
  /** Euler XYZ rotation in degrees. */
  readonly rotationDegrees?: Vector;
  /** Scale [x, y, z]. */
  readonly scale?: Vector;
  /** Trailing tentacle length in meters (0.8..9.0, default 3.2). */
  readonly tentacleLength?: number;
  /** Material for slot 2 (waving trailing tentacles). */
  readonly tentacleMaterial?: string;
  /** World position [x, y, z]. */
  readonly translation?: Vector;
}

export interface SceneCreateHangingBotanicalPlantersTool {
  /** Ceiling anchor Y height in meters (default 6.8). */
  readonly ceilingY?: number;
  /** Number of hanging planters in the row (2..12, default 6). */
  readonly count?: number;
  /** Optional lush moss/foliage material. */
  readonly foliageMaterial?: string;
  /** Optional wrought-iron basket/rod material. */
  readonly ironMaterial?: string;
  /** Prefix for planter objects (default HangingPlanter). */
  readonly namePrefix?: string;
  /** Total horizontal X span in meters (default 14.0). */
  readonly spanX?: number;
  /** World Z coordinate of the row (default -5.0). */
  readonly zPosition?: number;
}

export interface SceneExportLookboardContactSheetTool {
  /** Destination 2x2 PNG file path (required). */
  readonly outputPath: string;
  /** Path tracer samples per pixel per tile (4..64, default 24). */
  readonly spp?: number;
  /** Height per quadrant tile in px (90..540, default 270). */
  readonly tileHeight?: number;
  /** Width per quadrant tile in px (160..960, default 480). */
  readonly tileWidth?: number;
}

export interface MeshPokeFacesTool {
  /** Target mesh object name or UUID. */
  readonly object: string;
  /** Optional list of face IDs; omit or empty to poke all faces. */
  readonly faceIDs?: readonly number[];
  /** Normal spike offset in meters (default 0.0). */
  readonly offset?: number;
}

export interface MeshShrinkFattenTool {
  /** Displacement distance along vertex normals in meters (+ fattens, - shrinks). */
  readonly distance: number;
  /** Target mesh object name or UUID. */
  readonly object: string;
  /** Optional list of vertex IDs; omit to affect all vertices. */
  readonly vertexIDs?: readonly number[];
}

export interface MeshSmoothVerticesTool {
  /** Target mesh object name or UUID. */
  readonly object: string;
  /** Smoothing blend factor 0..1 (default 0.5). */
  readonly factor?: number;
  /** Iteration count 1..64 (default 4). */
  readonly iterations?: number;
  /** Optional list of vertex IDs; omit to smooth all vertices. */
  readonly vertexIDs?: readonly number[];
}

export interface MeshToSphereTool {
  /** Target mesh object name or UUID. */
  readonly object: string;
  /** Optional sphere center in local coordinates. */
  readonly center?: Vector;
  /** Blend factor 0..1 (default 1.0). */
  readonly factor?: number;
  /** Optional explicit sphere radius in meters. */
  readonly radius?: number;
  /** Optional list of vertex IDs; omit to morph all vertices. */
  readonly vertexIDs?: readonly number[];
}

export interface MeshSymmetrizeTool {
  /** Target mesh object name or UUID. */
  readonly object: string;
  /** Symmetry axis: 'x', 'y', or 'z' (default 'x'). */
  readonly axis?: "x" | "y" | "z";
  /** If true copies +axis to -axis; if false copies -axis to +axis (default true). */
  readonly positiveToNegative?: boolean;
  /** Center seam weld tolerance in meters (default 0.0001). */
  readonly weldTolerance?: number;
}

export interface MeshSubdivideFacesTool {
  /** Target mesh object name or UUID. */
  readonly object: string;
  /** Number of interior edge cuts 1..4 (default 1). */
  readonly cuts?: number;
  /** Optional list of face IDs; omit to subdivide all faces. */
  readonly faceIDs?: readonly number[];
}

export interface MeshProportionalTransformTool {
  /** Target mesh object name or UUID. */
  readonly object: string;
  /** Local-space center point used to find seed vertex if vertexIDs is omitted (default [0,0,0]). */
  readonly center?: Vector;
  /** Falloff curve: smooth, linear, sphere, sharp (default smooth). */
  readonly falloff?: "smooth" | "linear" | "sphere" | "sharp";
  /** Proportional falloff radius in meters (default 1.0). */
  readonly radius?: number;
  /** Local-space Euler rotation delta [rx, ry, rz] in degrees. */
  readonly rotationDegrees?: Vector;
  /** Local-space scale multiplier [sx, sy, sz]. */
  readonly scale?: Vector;
  /** Local-space translation delta [dx, dy, dz]. */
  readonly translation?: Vector;
  /** Optional seed vertex IDs; if omitted uses nearest vertex to 'center'. */
  readonly vertexIDs?: readonly number[];
}

export interface ConstraintAddTool {
  /** Constraint kind. */
  readonly kind: "childOf" | "trackTo" | "copyLocation" | "copyRotation" | "copyScale" | "limitLocation" | "limitRotation" | "orbitAround";
  /** Constrained object name or UUID. */
  readonly object: string;
  /** Edit the specified Child Of instead of adding one. */
  readonly constraintID?: string;
  /** Enable or mute Child Of. */
  readonly enabled?: boolean;
  /** Set Inverse at this frame of the active clip (default 0). */
  readonly frame?: number;
  /** Constraint blend influence 0..1 (default 1.0). */
  readonly influence?: number;
  /** Child Of inverse operation. Defaults to set on creation and keep on edit. */
  readonly inverse?: "set" | "keep" | "clear";
  /** Maximum [x,y,z] clamp for limitLocation/limitRotation. */
  readonly max?: Vector;
  /** Minimum [x,y,z] clamp for limitLocation/limitRotation. */
  readonly min?: Vector;
  /** World offset [x,y,z] for copyLocation. */
  readonly offset?: Vector;
  /** Initial orbit angle phase in degrees (default 0.0). */
  readonly phaseDegrees?: number;
  /** Orbit radius in meters for orbitAround (default 3.0). */
  readonly radius?: number;
  /** Angular velocity in deg/s for orbitAround (default 45.0). */
  readonly speedDegreesPerSecond?: number;
  /** Bone name or UUID. trackTo, orbitAround and the copy kinds follow this bone of the character targetObject, instead of the object itself. To hold an object with a bone, use object_attach_to_bone. */
  readonly targetBone?: string;
  /** Target name or UUID, required for a new Child Of. */
  readonly targetObject?: string;
  /** Aim axis for trackTo: -Z (default for cameras/lights), +Z, +X, -X, +Y, -Y. */
  readonly trackAxis?: "-Z" | "+Z" | "+X" | "-X" | "+Y" | "-Y";
  /** Up axis for trackTo or orbit axis for orbitAround: x, y, z (default y). */
  readonly upAxis?: "x" | "y" | "z";
  /** Follow the target on X (default true). */
  readonly useX?: boolean;
  /** Follow the target on Y (default true). */
  readonly useY?: boolean;
  /** Follow the target on Z (default true). */
  readonly useZ?: boolean;
}

export interface ConstraintListTool {
  /** Object name or UUID. */
  readonly object: string;
}

export interface ConstraintRemoveTool {
  /** Constraint UUID to remove. */
  readonly constraintID: string;
  /** Object name or UUID. */
  readonly object: string;
}

export interface FcurveApplyEasingTool {
  /** Animated object name or UUID. */
  readonly object: string;
  /** Easing preset. */
  readonly preset: "step" | "linear" | "easeInOut" | "easeIn" | "easeOut" | "overshoot";
  /** Optional clip name or UUID (defaults to active clip). */
  readonly clip?: string;
  /** Channel property: translation, rotation, scale, lightIntensity, cameraFocalLength (default translation). */
  readonly property?: string;
}

export interface FcurveSetExtrapolationTool {
  /** Extrapolation mode. */
  readonly extrapolation: "constant" | "cycle" | "pingPong";
  /** Animated object name or UUID. */
  readonly object: string;
  /** Optional clip name or UUID (defaults to active clip). */
  readonly clip?: string;
  /** Channel property: translation, rotation, scale, lightIntensity, cameraFocalLength (default translation). */
  readonly property?: string;
}

export interface ObjectAddSplineCurveTool {
  /** Array of at least 2 3D control points [[x,y,z], ...]. */
  readonly controlPoints: readonly Vector[];
  /** Tube bevel radius in meters (default 0.08). */
  readonly bevelRadius?: number;
  /** Close spline into a smooth continuous loop (default false). */
  readonly cyclic?: boolean;
  /** Optional material name or UUID. */
  readonly material?: string;
  /** Object name (default SplineCurve). */
  readonly name?: string;
  /** Cross-section sides 3..32 (default 12). */
  readonly profileSides?: number;
  /** Smoothness subdivisions per control segment 2..32 (default 10). */
  readonly subdivisionsPerSegment?: number;
  /** End radius scale factor (default 1.0). */
  readonly taperEnd?: number;
  /** Start radius scale factor (default 1.0). */
  readonly taperStart?: number;
  /** Optional world position [x,y,z]. */
  readonly translation?: Vector;
}

export interface ObjectAddHairFurTool {
  /** Host mesh object name or UUID. */
  readonly object: string;
  /** Strand count 4..2500 (default 320). */
  readonly count?: number;
  /** Organic wave/curl amplitude (default 0.14). */
  readonly curl?: number;
  /** Downward gravity droop strength (default 0.28). */
  readonly gravity?: number;
  /** Keep host emitter surface visible underneath strands (default true). */
  readonly keepBase?: boolean;
  /** Strand length in meters (default 0.45). */
  readonly length?: number;
  /** Base radius of each strand in meters (default 0.025). */
  readonly rootRadius?: number;
  /** Deterministic random seed (default 42). */
  readonly seed?: number;
  /** Segments per strand 2..8 (default 4). */
  readonly segments?: number;
}

export interface ObjectAddParticleEmitterTool {
  /** Emitter mesh object name or UUID. */
  readonly object: string;
  /** Particle count 4..1200 (default 180). */
  readonly count?: number;
  /** Vertical gravity acceleration m/s^2 (default -9.8). */
  readonly gravity?: number;
  /** Keep emitter base geometry visible (default false). */
  readonly keepBase?: boolean;
  /** Particle lifetime in seconds (default 2.4). */
  readonly lifetime?: number;
  /** Particle radius in meters (default 0.09). */
  readonly particleSize?: number;
  /** Particle physics preset. */
  readonly preset?: "fountain" | "sparks" | "snow" | "embers" | "fireflies";
  /** Deterministic random seed (default 101). */
  readonly seed?: number;
  /** Initial emission velocity in m/s (default 3.4). */
  readonly speed?: number;
  /** Emission cone half-angle in degrees (default 28). */
  readonly spreadDegrees?: number;
}

export interface ConstraintAddFollowPathTool {
  /** Object or camera name or UUID. */
  readonly object: string;
  /** Align object -Z forward along spline tangent (default true). */
  readonly alignToTangent?: boolean;
  /** Array of 3D path control points. */
  readonly controlPoints?: readonly Vector[];
  /** Follow a live editable curve by name or UUID. Supply either this or controlPoints. */
  readonly curveObject?: string;
  /** Loop path continuously (default true). */
  readonly cyclic?: boolean;
  /** Starting normalized path offset 0..1 (default 0.0). */
  readonly phase?: number;
  /** Normalized path speed in loops per second (default 0.25). */
  readonly speed?: number;
}

export interface MeshSculptFilterTool {
  /** Sculpt filter kind. */
  readonly filter: "smooth" | "inflate" | "sharpen" | "relax" | "surfaceNoise";
  /** Target mesh object name or UUID. */
  readonly object: string;
  /** Filter iterations 1..24 (default 2). */
  readonly iterations?: number;
  /** Noise seed for surfaceNoise (default 17). */
  readonly seed?: number;
  /** Filter strength (default 0.25; negative deflates for inflate). */
  readonly strength?: number;
}

export interface SculptRadialMandalaTool {
  /** One of 14 Pro Sculpt Brushes. */
  readonly brush: "draw" | "smooth" | "grab" | "inflate" | "mask" | "crease" | "pinch" | "clayStrips" | "flatten" | "snakeHook" | "twist" | "elasticGrab" | "scrape" | "clothFold";
  /** Target mesh object name or UUID. */
  readonly object: string;
  /** Stroke path points in world space. */
  readonly points: readonly Vector[];
  /** Invert brush direction (default false). */
  readonly invert?: boolean;
  /** Radial symmetry axis: x, y, z (default y). */
  readonly radialAxis?: "x" | "y" | "z";
  /** N-fold radial symmetry copies 1..16 (default 8). */
  readonly radialCount?: number;
  /** Brush radius in meters (default 0.35). */
  readonly radius?: number;
  /** Brush strength 0.05..1.0 (default 0.65). */
  readonly strength?: number;
}

export interface RenderAovPassesTool {
  /** Directory path to write beauty.png, albedo.png, normal.png, depth.png, and composited.png. */
  readonly outputDirectory: string;
  /** Optional compositor preset: default, tealorange, crisp, dreamy, noir. */
  readonly compositorPreset?: string;
  /** Render height px (default 540). */
  readonly height?: number;
  /** Path tracer samples per pixel (default 32). */
  readonly spp?: number;
  /** Render width px (default 960). */
  readonly width?: number;
}

export interface CompositorApplyGraphTool {
  /** Source PNG file path. */
  readonly inputPath: string;
  /** Destination composited PNG file path. */
  readonly outputPath: string;
  /** Preset name: default, tealorange, crisp, dreamy, noir (default tealorange). */
  readonly preset?: string;
}

export interface GeonodesAddV95PresetTool {
  /** Target mesh object name or UUID. */
  readonly object: string;
  /** Preset graph: helixSpline, spikedTorus, or grassyGrid. */
  readonly preset: "helixSpline" | "spikedTorus" | "grassyGrid";
}

export interface CharacterStudioBakeTool {
  /** Source clip name or UUID. The original stays unchanged. */
  readonly clip: string;
  readonly controls: { readonly damping?: number; readonly frequency?: number; readonly gravityResponse?: number; readonly inertia?: number; readonly support?: number; readonly tiltDegrees?: number; readonly travel?: Vector; };
  /** Free leaf joint name or UUID. */
  readonly joint: string;
  /** Armature name or UUID. */
  readonly skeleton: string;
}

export interface CharacterStudioAddTool {
  /** Unbound portrait mesh name or UUID, such as Head II. Omit the recipe for a fitted walking body. Without a portrait, a recipe is required. */
  readonly portrait?: string;
  /** Complete editable draft returned by character_studio_recipe or character_studio_open. */
  readonly recipe?: Json;
  /** Floor position in meters. Defaults to the origin for a portrait and open floor space for a new figure. */
  readonly translation?: Vector;
}

export interface CharacterStudioEditTool {
  /** Body or armature name or UUID. Inspection, paired photo fitting and skin relighting also accept a Head II mesh name or portraitID from character_studio_inspect. */
  readonly character: string;
  /** Iona scene portrait only. Relative aging from -1 (younger) to 1 (older). Zero restores the fitted look. Omit to preserve. */
  readonly age?: number;
  /** Iona scene portrait only. Bare head depth at the brow, 184–210 mm. Moves fitted hair with the skull. Review separately from procedural face edits. */
  readonly cranialDepthMM?: number;
  readonly face?: { readonly amount?: number; readonly blush?: number; readonly browArch?: number; readonly browHeight?: number; readonly browThickness?: number; readonly browTilt?: number; readonly cheeks?: number; readonly chin?: number; readonly definition?: number; readonly eyeHeight?: number; readonly eyeLevel?: number; readonly eyeSpacing?: number; readonly eyeTilt?: number; readonly eyeWidth?: number; readonly faceLength?: number; readonly faceWidth?: number; readonly highlight?: number; readonly iris?: number; readonly jaw?: number; readonly lashTips?: number; readonly lashes?: number; readonly lipColor?: number; readonly lips?: number; readonly look?: "calm" | "smirk" | "fierce"; readonly lowerLashes?: number; readonly mouthLevel?: number; readonly mouthWidth?: number; readonly noseLevel?: number; readonly noseShade?: number; readonly noseSize?: number; readonly preset?: "classic" | "fighter" | "gentle" | "resolute" | "defiant" | "atelier"; readonly reset?: boolean; readonly upperLid?: number; };
  /** Front scene_reference_picture name or UUID. Pair with profilePhoto to fit four editable shapes on a standalone or attached Head II portrait, or on Iona. Review fitting alone. */
  readonly frontPhoto?: string;
  /** Style all hair layers on a fitted Head II character together. Omit values to preserve them. Review separately from other edits. */
  readonly groom?: { readonly breeze?: number; readonly children?: number; readonly clump?: number; readonly frizz?: number; readonly luster?: number; };
  /** Iona strand portrait only. Added fibers per combed guide, from 0 to the strand budget in face.hairMaxChildren. */
  readonly hairChildren?: number;
  /** Iona strand portrait only. Group ends together from 0 (open) to 1 (tight). */
  readonly hairClump?: number;
  /** Iona strand portrait only. Variation along the loose fibers from 0 to 1. */
  readonly hairFlyaways?: number;
  /** Iona strand portrait only. Relative finish from -1 (matte) to 1 (silky). */
  readonly hairLuster?: number;
  /** Fitted strand hair. Multiply the current palette at the roots by this sRGB #RRGGBB tint, white for unchanged. Omit to keep. */
  readonly hairRoots?: string;
  /** Fitted strand hair. Multiply the current palette at the tips by this sRGB #RRGGBB tint, white for unchanged. Omit to keep. */
  readonly hairTips?: string;
  /** Target height of the base mesh from 0.1 to 20 meters. Uniformly scales the body and its rig about the body origin. */
  readonly heightMeters?: number;
  /** Iona scene portrait with optical eyes only. Linear RGB components from 0 to 1. Preserves the iris texture, pupil and cornea. Omit to keep. */
  readonly irisColor?: Vector;
  /** Fitted Iona lips. Relative gloss from -1 (matte) to 1 (glossy). Zero restores the original finish. Omit to preserve. */
  readonly lipGloss?: number;
  /** Fitted Iona lips. Relative pigment from -1 (pale) to 1 (rose). Zero restores the underlying color. Omit to preserve. */
  readonly lipTint?: number;
  /** Create and select an editable copy of the fitted portrait’s active performance. Request separately from other edits. Give a nonzero control or speech cues. */
  readonly performance?: { readonly blink?: number; readonly breath?: number; readonly glance?: number; readonly smile?: number; readonly speech?: string; };
  /** Fitted Head II character. Change any available state.portrait sliders from -1 to 1. Zero restores that slider's starting appearance. Omit to preserve. */
  readonly portrait?: { readonly age?: number; readonly chest?: number; readonly hips?: number; readonly shoulders?: number; readonly skinTone?: number; readonly waist?: number; };
  /** Side reference picture name or UUID for frontPhoto. Use a full left or right profile. Fitting replaces four photo shapes. Adjust each with shape_key_set_weight on the portrait mesh. */
  readonly profilePhoto?: string;
  /** Legacy toggle. True selects even from source, false restores source. Review separately with character only. */
  readonly relightSkin?: boolean;
  /** Head II skin. Review separately with character only. Source restores original color, even softens baked shadows, detail preserves freckles and eyelid contrast, softLids softens lid shadows on the Detail texture. Inspect state.skinLightMode first. */
  readonly skinLightMode?: "source" | "even" | "detail" | "softLids";
  /** Iona scene portrait only. Relative pigmentation from -1 (deeper) to 1 (lighter). Zero restores the fitted color. Omit to preserve. */
  readonly skinTone?: number;
  /** Shape key weights by exact name or UUID. For Iona, inspect state.face.sculpt for available regional names and ranges. Example {"jawOpen":0.25}. */
  readonly weights?: Json;
}

/** Every tool that agents have. Scripts need the permission "tools.run". Objects are named by their ID or their name. */
export class Tools {
  private readonly session: Session;
  constructor(session: Session) {
    this.session = session;
  }

  /** Relax a keyed pose toward the keys around it, push it to exaggerate it, or carry it forward to later keys. One undo step. */
  rigPoseShape(settings: RigPoseShapeTool): Promise<ToolReply> {
    return this.session.tool("rig_pose_shape", settings);
  }

  /** Key a chosen set of values at once, such as position only, a whole pose or a face, and keep own sets in the project. One undo step. */
  keySet(settings: KeySetTool): Promise<ToolReply> {
    return this.session.tool("key_set", settings);
  }

  /** Turn parts that are inside out, closed or open only at a small end, so that lamps light them in final pictures and games draw them. Only those parts change, together with the object's detail levels, and the shape stays the same. Open surfaces such as cloth and leaves, the inner walls of hollow shapes, and rooms around the camera are left alone. One undo step. */
  meshTurnRightSideOut(settings: MeshTurnRightSideOutTool = {}): Promise<ToolReply> {
    return this.session.tool("mesh_turn_right_side_out", settings);
  }

  /** Find out how the camera of a video moved, so that 3D objects stand firmly in it. In one call and one undo step it adds a camera that moves as in the video, shows the video behind the scene, and puts the floor of the video at height 0 with the middle of the scene on it. Works for a clip where nothing moves but the camera, filmed while walking a step or two. Look at 'quality' in the reply: good, fair or poor, with advice for a better clip. If the floor is wrong, pass 'floor'. The size is a guess until you pass 'known'. Set 'dryRun' to only measure. Takes about as long as the video lasts. */
  matchVideo(settings: MatchVideoTool): Promise<ToolReply> {
    return this.session.tool("match_video", settings);
  }

  /** Take bones away for a game, in one undo step. What they pulled on goes to the bones that move most alike, and every clip keeps its look. The answer says how far the surface moves at most, in mm. Bones that a goal, a grip or an attached object needs are refused, with the reason. Call it without remove and limits to list the groups of bones. */
  rigReduceBones(settings: RigReduceBonesTool): Promise<ToolReply> {
    return this.session.tool("rig_reduce_bones", settings);
  }

  /** Add a MacCad Live Link assembly and its motion to this document. Use cad_link_refresh for an existing link. */
  cadLinkLoad(settings: CadLinkLoadTool): Promise<ToolReply> {
    return this.session.tool("cad_link_load", settings);
  }

  /** Read a new snapshot of the same MacCad assembly, keeping local finishes and compatible sculpt work. */
  cadLinkRefresh(settings: CadLinkRefreshTool): Promise<ToolReply> {
    return this.session.tool("cad_link_refresh", settings);
  }

  /** Read the MacCad link, revision, parts, local finishes, motion count and permitted sculpt limits in millimeters. */
  cadLinkStatus(): Promise<ToolReply> {
    return this.session.tool("cad_link_status");
  }

  /** Change a linked MacCad part's finish, including on fixed parts. Supply one or more values. Omitted values stay unchanged. */
  cadLinkFinish(settings: CadLinkFinishTool): Promise<ToolReply> {
    return this.session.tool("cad_link_finish", settings);
  }

  /** Stage a linked product with a camera, area lights, tabletop and fine material detail. Undo as one edit. Does not change CAD return values. */
  cadLinkStudio(settings: CadLinkStudioTool = {}): Promise<ToolReply> {
    return this.session.tool("cad_link_studio", settings);
  }

  /** Set the absolute offset of the region authorized by MacCad. Supply either amountMM or four controlsMM on supported parts. Fixed parts cannot be reshaped. */
  cadLinkSculpt(settings: CadLinkSculptTool): Promise<ToolReply> {
    return this.session.tool("cad_link_sculpt", settings);
  }

  /** Write the local finish and sculpt edits for review in MacCad. Leaves the source and current document unchanged. */
  cadLinkReturn(settings: CadLinkReturnTool): Promise<ToolReply> {
    return this.session.tool("cad_link_return", settings);
  }

  /** Attach a seeded tree prototype with editable density and coverage fields. */
  geoNodesCreateForest(settings: GeoNodesCreateForestTool): Promise<ToolReply> {
    return this.session.tool("geo_nodes_create_forest", settings);
  }

  /** Update a socket, mute a geometry node, or install a typed field program on any node that reads fields, as one undoable edit. */
  geoNodesEditFields(settings: GeoNodesEditFieldsTool): Promise<ToolReply> {
    return this.session.tool("geo_nodes_edit_fields", settings);
  }

  /** Read a sorted page of mesh fields, scattered points or shared instances by stable element ID. */
  geoNodesSpreadsheet(settings: GeoNodesSpreadsheetTool): Promise<ToolReply> {
    return this.session.tool("geo_nodes_spreadsheet", settings);
  }

  /** Insert a non-destructive Realize Instances node before output. */
  geoNodesRealize(settings: GeoNodesRealizeTool): Promise<ToolReply> {
    return this.session.tool("geo_nodes_realize", settings);
  }

  /** List every geometry node with its purpose, sockets, settings and the fields it reads, and every field operation. */
  geoNodesCatalog(settings: GeoNodesCatalogTool = {}): Promise<ToolReply> {
    return this.session.tool("geo_nodes_catalog", settings);
  }

  /** Read an object's geometry node graph: nodes, settings, links, and the inputs it shows on the object with their values. */
  geoNodesGet(settings: GeoNodesGetTool): Promise<ToolReply> {
    return this.session.tool("geo_nodes_get", settings);
  }

  /** Give an object a ready graph. vine runs a tube with leaves along a curve, fence sets posts and rails along a curve, scatterAvoiding scatters stones that keep clear of another object, building makes a house whose windows differ, radial repeats this shape in a ring or spiral. */
  geoNodesApplyStarter(settings: GeoNodesApplyStarterTool): Promise<ToolReply> {
    return this.session.tool("geo_nodes_apply_starter", settings);
  }

  /** Change a geometry node graph as one undoable edit. Steps run in order and nothing changes if one fails. The graph is created when the object has none. */
  geoNodesEditGraph(settings: GeoNodesEditGraphTool): Promise<ToolReply> {
    return this.session.tool("geo_nodes_edit_graph", settings);
  }

  /** Set the values one object uses for the inputs its graph shows. Other objects with the same graph keep theirs. */
  geoNodesSetInputs(settings: GeoNodesSetInputsTool): Promise<ToolReply> {
    return this.session.tool("geo_nodes_set_inputs", settings);
  }

  /** Give other mesh objects the same graph as one undoable edit. Each keeps its own input values that still fit. */
  geoNodesShare(settings: GeoNodesShareTool): Promise<ToolReply> {
    return this.session.tool("geo_nodes_share", settings);
  }

  /** Key one input of an object's graph at a frame, as one undoable edit. Keying an existing frame changes that key. */
  geoNodesKeyInput(settings: GeoNodesKeyInputTool): Promise<ToolReply> {
    return this.session.tool("geo_nodes_key_input", settings);
  }

  /** List reusable geometry node groups with settings, users and whether the library keeps them, and ready groups such as a fence and a gable roof. */
  geoGroupList(): Promise<ToolReply> {
    return this.session.tool("geo_group_list");
  }

  /** Read the inside of a geometry node group: its nodes, links, settings, and what goes in and comes out. */
  geoGroupGet(settings: GeoGroupGetTool): Promise<ToolReply> {
    return this.session.tool("geo_group_get", settings);
  }

  /** Turn nodes of an object's geometry graph into one reusable group. The result stays the same, and shown, keyed or driven settings become settings of the group. */
  geoGroupCreate(settings: GeoGroupCreateTool): Promise<ToolReply> {
    return this.session.tool("geo_group_create", settings);
  }

  /** Change a geometry node group once for every object that uses it, as one undoable edit. Each object keeps its own values that still fit. */
  geoGroupEdit(settings: GeoGroupEditTool): Promise<ToolReply> {
    return this.session.tool("geo_group_edit", settings);
  }

  /** Put a geometry node group on one or more objects, each with its own values, as one undoable edit. Ready groups work too, and a roof takes the size of its object. */
  geoGroupUse(settings: GeoGroupUseTool): Promise<ToolReply> {
    return this.session.tool("geo_group_use", settings);
  }

  /** Take a group in an object's geometry graph apart into its nodes. The result stays the same, and other objects keep the group. */
  geoGroupUngroup(settings: GeoGroupUngroupTool): Promise<ToolReply> {
    return this.session.tool("geo_group_ungroup", settings);
  }

  /** Draw a finished rope, vine or wooden fence along a few places on a model. It lies on the surface and stays an editable curve. */
  drawPiece(settings: DrawPieceTool): Promise<ToolReply> {
    return this.session.tool("draw_piece", settings);
  }

  /** Add a house or city building with floors, a front door, balconies and lit windows that differ. Its size, windows, variety and colors stay adjustable. */
  buildingAdd(settings: BuildingAddTool = {}): Promise<ToolReply> {
    return this.session.tool("building_add", settings);
  }

  /** Create an empty groom, bind or append distributed guides, plant individual roots, style or inspect guides on the evaluated mesh. Stroke points are world coordinates. Distances and radii use local meters. Rebinding is atomic. */
  meshGroom(settings: MeshGroomTool): Promise<ToolReply> {
    return this.session.tool("mesh_groom", settings);
  }

  /** Create, subdivide the highest detail level, switch, reshape, reproject, inspect or remove a multiresolution sculpt. Use mesh_sculpt_stroke on the active level. */
  meshMultires(settings: MeshMultiresTool): Promise<ToolReply> {
    return this.session.tool("mesh_multires", settings);
  }

  /** Draw an editable curve object through world positions, or continue an end of an existing curve. mode points places a point at every position. mode freehand fits few smooth points to a dense stroke and keeps its corners. All or nothing, one undo step. */
  curveDraw(settings: CurveDrawTool): Promise<ToolReply> {
    return this.session.tool("curve_draw", settings);
  }

  /** Edit the points of an editable curve object. Start with inspect: it lists points with world positions. Point numbers start at 0 and change after insert, delete, extrude, split, join and reverse; every result lists the current selection. follow makes text run along a curve and keeps it linked. Each call is one undo step, and a refusal changes nothing. */
  curveEdit(settings: CurveEditTool): Promise<ToolReply> {
    return this.session.tool("curve_edit", settings);
  }

  /** Age a mesh object along its own shape: worn edges, crevice dirt, dust, drips, fingerprints and wetness, baked into image maps on a material of its own. Materials with a real size keep their full detail below the wear. The original material stays untouched. apply starts from the object's present wear settings, or from a preset, and changes only what you pass. It also brings outdated wear up to date. remove restores the original. inspect reports settings, readiness and whether the wear is current. */
  objectWear(settings: ObjectWearTool): Promise<ToolReply> {
    return this.session.tool("object_wear", settings);
  }

  /** Make it look realistic. For the whole scene, keep the lighting layout, soften shadows, shade corners and use ACES. Add sunlit haze, glow, Fresnel reflections, water caustics and a denoised render where applicable. Name plain water Water and shiny floors Polished Floor. Give plain materials the surface of what they are made of, in one undo step: grain, relief, uneven shine, light inside skin and leaves, and worn edges on wood, metal and stone. Shapes and colors stay recognizable. Names of materials and objects decide the surface, so name things for what they are, such as Oak Door or Copper Pot. Materials that already have pictures, nodes, a pattern or glow are left alone. preview changes nothing and reports what would happen. */
  makeRealistic(settings: MakeRealisticTool = {}): Promise<ToolReply> {
    return this.session.tool("make_realistic", settings);
  }

  /** Say how large a material's pictures are in the real world, so that wood grain, bricks or weave keep their true size on every object. set starts from the present values and changes only what you pass. remove lets the pictures follow the UV map again. inspect reports the values. The materials that come with MacPoly already have their real size. Works for opaque materials with ordinary pictures. */
  materialRealSize(settings: MaterialRealSizeTool): Promise<ToolReply> {
    return this.session.tool("material_real_size", settings);
  }

  /** Make objects and scattered pieces that share a material each look a little different, so that a brick wall or a wooden floor does not look stamped. Every copy keeps its look when it moves or is saved. set starts from the present values, or from a gentle setting, and changes only what you pass. remove makes all copies alike again. inspect reports the values. A wall that is one single mesh counts as one copy. */
  materialVaryCopies(settings: MaterialVaryCopiesTool): Promise<ToolReply> {
    return this.session.tool("material_vary_copies", settings);
  }

  /** Check whether bumps are inside out, and turn them around. MacPoly reads the green of a normal map as pointing down the picture (DirectX), while most downloads point it up (OpenGL), which makes bumps look like dents. Imported GLB, USD and FBX files are converted already. Use this for pictures you add yourself. Without turn it only reports the direction that each picture shows: down is right, up is inside out, and unclear means flat or too faint to tell. With turn it turns the bumps of the named materials, also where other materials share the picture, as one undoable edit. */
  materialRelief(settings: MaterialReliefTool = {}): Promise<ToolReply> {
    return this.session.tool("material_relief", settings);
  }

  /** Draw materials as in a hand-drawn film: clean tones with a shadow color of their own, stepped shine, rim light and ink lines, the same in the working view and in final pictures. set starts from the present look, or from preset, and changes only what you pass. remove goes back to realistic light. inspect reports the values. The base color and its pictures stay as they are. Lace and stitches of a ruffle are drawn along with its cloth when they have no look yet, and alsoDrawn names them. Pass figures instead of materials to draw a whole character in one step. */
  materialAnime(settings: MaterialAnimeTool): Promise<ToolReply> {
    return this.session.tool("material_anime", settings);
  }

  /** List every material node with its purpose, sockets, settings, ranges and choices. */
  materialNodesCatalog(settings: MaterialNodesCatalogTool = {}): Promise<ToolReply> {
    return this.session.tool("material_nodes_catalog", settings);
  }

  /** Read a material's nodes, connections, image size, followed object and problems, and whether its images are up to date. */
  materialNodesGet(settings: MaterialNodesGetTool): Promise<ToolReply> {
    return this.session.tool("material_nodes_get", settings);
  }

  /** Build a material from nodes, replacing the nodes it has. MacPoly makes its color, metal, roughness, bump and glow images as one undoable edit. */
  materialNodesSet(settings: MaterialNodesSetTool): Promise<ToolReply> {
    return this.session.tool("material_nodes_set", settings);
  }

  /** Change a material's nodes, image size or followed object as one undoable edit. Steps run in order and nothing changes if one fails. */
  materialNodesEdit(settings: MaterialNodesEditTool): Promise<ToolReply> {
    return this.session.tool("material_nodes_edit", settings);
  }

  /** Give a material a ready set of nodes, replacing the nodes it has. marble: Polished white stone with soft gray veins. oak: Warm planks with fine grain and a satin finish. bricks: Rough red bricks set back by pale mortar. tiles: Shiny blue tiles, each a little different. concrete: Matte gray with stains and small pores. rust: Bare steel eaten by rough orange rust. hammeredCopper: Bright copper with round hammer marks. leather: Dark brown hide with fine creases. fabric: Threads that cross over and under. lava: Dark crust over glowing cracks. ice: Pale blue ice with white fractures. camouflage: Flat patches in four forest colors. rippleEnamel: Raised gold rings on polished teal enamel. lapisMosaic: Cobalt tiles with raised golden borders and deep blue centers. */
  materialNodesApplyReady(settings: MaterialNodesApplyReadyTool): Promise<ToolReply> {
    return this.session.tool("material_nodes_apply_ready", settings);
  }

  /** Make a material's images again after the followed shape or a source picture changed. */
  materialNodesUpdate(settings: MaterialNodesUpdateTool): Promise<ToolReply> {
    return this.session.tool("material_nodes_update", settings);
  }

  /** Remove a material's nodes and keep its look as ordinary images. */
  materialNodesRemove(settings: MaterialNodesRemoveTool): Promise<ToolReply> {
    return this.session.tool("material_nodes_remove", settings);
  }

  /** Paint a mesh object in layers above its original material. Strokes follow the surface across UV seams. The flattened result is ordinary image maps. inspect reports layers and what is in the way. setup unwraps or turns nodes into images. stroke, fill and gradient paint on a layer and make one when there is none. flatten keeps the look and drops the layers. remove restores the original material exactly. */
  objectPaint(settings: ObjectPaintTool): Promise<ToolReply> {
    return this.session.tool("object_paint", settings);
  }

  /** List, make, change, hide or remove the face sets of a sculpt. Works on triangle, dynamic and detail-level sculpts. Paint sets with mesh_sculpt_stroke and the faceSet brush. */
  meshFaceSets(settings: MeshFaceSetsTool): Promise<ToolReply> {
    return this.session.tool("mesh_face_sets", settings);
  }

  /** Change the sculpt mask: grow, shrink, blur, sharpen, add cavities or edges, clear, invert, or mask inside an outline. extract makes a new closed object from the masked faces. */
  meshSculptMask(settings: MeshSculptMaskTool): Promise<ToolReply> {
    return this.session.tool("mesh_sculpt_mask", settings);
  }

  /** Cut away or fill the part of a closed triangle sculpt inside an outline, straight through in the viewing direction. The result is closed. Refuses detail levels, open meshes and hidden faces without changing anything. */
  meshSculptTrim(settings: MeshSculptTrimTool): Promise<ToolReply> {
    return this.session.tool("mesh_sculpt_trim", settings);
  }

  /** Knife: cut a mesh along explicit points on vertices, edges or inside faces, across every face between them. Points on one face are joined there. Others are joined as seen from 'eye' or along 'direction', by default looking straight at the surface between them. A cut that ends inside a face is joined to its nearest reachable corner, and a loop inside a face gets two joining edges. One undo step. Nothing changes on failure. */
  meshCut(settings: MeshCutTool): Promise<ToolReply> {
    return this.session.tool("mesh_cut", settings);
  }

  /** Hide, reveal or isolate objects or parts of one mesh, to work without clutter. Hidden objects still render, and hidden parts stay in renders and exports. One undo step. */
  visibilityChange(settings: VisibilityChangeTool): Promise<ToolReply> {
    return this.session.tool("visibility_change", settings);
  }

  /** Copy, cut or paste objects with children, materials, modifiers, rigs and motion, also from one open project to another. Leaves the person's own clipboard alone. */
  clipboardUse(settings: ClipboardUseTool): Promise<ToolReply> {
    return this.session.tool("clipboard_use", settings);
  }

  /** Join two or more mesh objects into one. Every part keeps its place and materials. The first keeps its name, pivot and modifiers, the others are gone. Touching parts are not fused; use mesh_boolean. */
  objectsJoin(settings: ObjectsJoinTool): Promise<ToolReply> {
    return this.session.tool("objects_join", settings);
  }

  /** Move, turn or resize the selected objects or mesh parts along chosen directions and around a chosen point, as one undo step. */
  selectionTransform(settings: SelectionTransformTool): Promise<ToolReply> {
    return this.session.tool("selection_transform", settings);
  }

  /** Select objects or mesh parts inside an outline drawn on the active camera's picture, like the lasso. Covered parts stay out by default. */
  selectionRegion(settings: SelectionRegionTool): Promise<ToolReply> {
    return this.session.tool("selection_region", settings);
  }

  /** Set the same values on many objects: visibility, place, light, camera, material or modifier. What you leave out stays as it is on each. One undo step. */
  objectsEdit(settings: ObjectsEditTool = {}): Promise<ToolReply> {
    return this.session.tool("objects_edit", settings);
  }

  /** Tidy the scene list: order objects and collections, put them into a collection, or under a parent object. Nothing moves in the scene. One undo step. */
  sceneArrange(settings: SceneArrangeTool): Promise<ToolReply> {
    return this.session.tool("scene_arrange", settings);
  }

  /** Edit the active UV map of a mesh in place: move, split, stitch, relax, unfold around pins, straighten, line up, pack, stack or copy. Other maps, pins, cut marks and materials stay. One undo step. Use action inspect for pieces, bounds and stretch. */
  uvEdit(settings: UVEditTool): Promise<ToolReply> {
    return this.session.tool("uv_edit", settings);
  }

  /** Save the active UV map of a mesh as a PNG with a clear background, to paint over in another app. */
  uvLayoutImage(settings: UVLayoutImageTool): Promise<ToolReply> {
    return this.session.tool("uv_layout_image", settings);
  }

  /** Give several textured objects one material with one shared set of images, looking the same as before, so a game draws them with one material. Packs their UV maps into a new shared one and draws color, opacity, roughness, metal, normal, occlusion and glow into it. Objects whose materials cannot be one, such as with another clear coat or transparency, get a set of their own in the same step, listed in sets. One object can be in several sets, such as a lantern whose glass and metal differ: it stays one mesh with one material slot for each set. The old materials stay in the project. One undo step. */
  textureSet(settings: TextureSetTool): Promise<ToolReply> {
    return this.session.tool("texture_set", settings);
  }

  /** Draw what detailed models show into one set of images for their low-poly copies: color, roughness, metal, glow, normal, occlusion, curvature and height, for one or many objects at once. Maps that are not baked keep the present look. Low-poly materials that cannot be one, such as the glass and the metal of a lantern, get a set of images each, listed in sets. Curvature and height become project images and never change the material. One undo step. */
  detailBake(settings: DetailBakeTool = {}): Promise<ToolReply> {
    return this.session.tool("detail_bake", settings);
  }

  /** Trace the light and shadow of the scene once and draw them into one image with a second UV map, so that a low-poly game model looks lit at almost no cost. With into points, the light goes into the points of the meshes instead, which needs neither an image nor a UV map and suits small props with enough points. Lamps, sky, glowing surfaces and light that bounces all count. Colors and their UV map stay as they are, other objects keep their look, and GLB and FBX carry the second UV map, or the light in the vertex colors. Baking again replaces the earlier light. Renders in MacPoly go on using the real lamps. One undo step. */
  lightBake(settings: LightBakeTool): Promise<ToolReply> {
    return this.session.tool("light_bake", settings);
  }

  /** List, add, change, scale, duplicate or remove pictures to model against. They show only in the editor viewport and never in renders, exports, print checks or scene bounds. Lengths are in meters. A picture faces local +Z. */
  sceneReferencePicture(settings: SceneReferencePictureTool): Promise<ToolReply> {
    return this.session.tool("scene_reference_picture", settings);
  }

  /** Bind a mesh to an armature with weights that follow the shape of the mesh, so that one leg does not pull the other. Small loose parts follow what they sit on. Vertices it could not solve are named. */
  rigShapeWeights(settings: RigShapeWeightsTool): Promise<ToolReply> {
    return this.session.tool("rig_shape_weights", settings);
  }

  /** Edit the weights of a bound mesh in one step. mirror copies one side to the other by bone name and position. Locked bones keep their weights. */
  rigWeightTool(settings: RigWeightToolTool): Promise<ToolReply> {
    return this.session.tool("rig_weight_tool", settings);
  }

  /** Paint the weight of one bone along a path of world positions on the resting mesh, as one undo step. */
  rigWeightStroke(settings: RigWeightStrokeTool): Promise<ToolReply> {
    return this.session.tool("rig_weight_stroke", settings);
  }

  /** Pose bones without changing their rest place or weights. rotate and scale take several bones. move drags the goal of an IK chain, or turns the bones above with followChain. mirror copies the pose of the bones to the other side. rotate, move and scale add to the pose that is already there, at a frame of a clip as well, unless you pass fromRest. For a whole animation use rig_animate. save keeps the pose in the armature, and blend with amount 1 puts it back. All of these carry IK goals. Give clip and frame to write keys. */
  rigPoseEdit(settings: RigPoseEditTool): Promise<ToolReply> {
    return this.session.tool("rig_pose_edit", settings);
  }

  /** Add, change, remove or list constraints that make bones follow curves, objects or other bones. splineIK lays a chain ending at the bone along a curve object. Names in the app: dampedTrack is Aim At, copyRotation is Match Rotation, splineIK is Follow a Curve. */
  rigBoneRelation(settings: RigBoneRelationTool): Promise<ToolReply> {
    return this.session.tool("rig_bone_relation", settings);
  }

  /** Create bones, IK and weights inside a mesh of a standing person who faces +Z, in one undo step. Markers are guessed from the mesh when omitted. With preview, only the markers are returned. */
  rigAddHuman(settings: RigAddHumanTool): Promise<ToolReply> {
    return this.session.tool("rig_add_human", settings);
  }

  /** Report the path of objects and bones through a clip with key positions. Nothing is added to the document. */
  motionTrails(settings: MotionTrailsTool = {}): Promise<ToolReply> {
    return this.session.tool("motion_trails", settings);
  }

  /** Read which bones move each point of a mesh, and how much. Vertex IDs start at 1, as in the other mesh tools. */
  rigGetWeights(settings: RigGetWeightsTool): Promise<ToolReply> {
    return this.session.tool("rig_get_weights", settings);
  }

  /** Set exact bone weights on points of a mesh, in one undo step. Other points keep theirs. To bind a mesh by hand, name the skeleton and cover all points. */
  rigSetWeights(settings: RigSetWeightsTool): Promise<ToolReply> {
    return this.session.tool("rig_set_weights", settings);
  }

  /** Add a game character that is ready to move, low-poly or with a face, clothes and separate fingers: bones, weights, colors and clips for idle, walk, run, jump and attack, in one undo step. The moves are worked out for the legs and shoes of this body, so feet stay flat and do not slide. The reply gives the speed in meters per second at which the game has to move the character in each clip. For a standing illustration, add it with scene_reference_picture and pass its pictureID as picture to estimate proportions and colors on this Mac. It faces +Z and stands on the floor. Give it hair with character_hair and clothes with character_dress. Add props as objects of their own, and give them bones with rig_bind_automatic_weights. */
  characterAdd(settings: CharacterAddTool): Promise<ToolReply> {
    return this.session.tool("character_add", settings);
  }

  /** Give any armature of a person ready moves in one undo step: idle, walk, run, jump, attack, friendly gestures such as wave, nod, point, cheer, sit down, talk and dance, flips, or stances and blows with a weapon, as clips named '<character> Walk' and so on. Works on armatures from character_add and rig_add_human, and on imported ones with common bone names, tall or short. Each move is worked out for this body, so feet stay flat and do not slide. For weapon moves the reply says where in the right hand a handle goes, and for sitDown how high the seat has to be. For a move of your own, use rig_animate. */
  characterMoves(settings: CharacterMovesTool): Promise<ToolReply> {
    return this.session.tool("character_moves", settings);
  }

  /** Give a character a rifle or a pistol in one undo step: a simple gun that fits its hands and arms, held by the right hand, with clips for ready, aim, fire, reload and run. The slide or bolt moves when it fires, and the magazine leaves the gun and comes back when it reloads. Both hands stay on the gun. Call it again to change the moves of a gun that is there. For your own gun model, use character_moves, whose reply gives the grip and the size. */
  characterGun(settings: CharacterGunTool): Promise<ToolReply> {
    return this.session.tool("character_gun", settings);
  }

  /** Check whether clips of an armature look right in a game, without changing anything: how fast the game has to move the character, whether feet slide or sink into the floor, whether loops start again without a jump, whether a flight falls the way gravity makes it fall, and whether the mesh comes apart at a joint. Each finding names the frame, the size and what helps. */
  motionCheck(settings: MotionCheckTool = {}): Promise<ToolReply> {
    return this.session.tool("motion_check", settings);
  }

  /** Create or inspect a Studio draft. Start with a preset (default Mira) or complete recipe. Merge native fields, for example {"height":1.8,"motion":"wave"}. Set changes.strandHair to an object for windblown strands or null to restore the prior cut. Returns the full validated recipe without changing the scene. */
  characterStudioRecipe(settings: CharacterStudioRecipeTool = {}): Promise<ToolReply> {
    return this.session.tool("character_studio_recipe", settings);
  }

  /** Read and validate a .mpcharacter recipe. The current scene and Studio window are unchanged. */
  characterStudioOpen(settings: CharacterStudioOpenTool): Promise<ToolReply> {
    return this.session.tool("character_studio_open", settings);
  }

  /** Save a validated Studio recipe to a new .mpcharacter file. Existing files are preserved. */
  characterStudioSave(settings: CharacterStudioSaveTool): Promise<ToolReply> {
    return this.session.tool("character_studio_save", settings);
  }

  /** Inspect, add, edit, move or remove native motion keys in a Studio recipe. Returns a new draft, current keys and limits. Times are playable frames of the selected motion. */
  characterStudioKeys(settings: CharacterStudioKeysTool): Promise<ToolReply> {
    return this.session.tool("character_studio_keys", settings);
  }

  /** Read or adjust the Studio diagram's ten body controls. Returns settings and limits. Locks are separate from the draft and apply to this request. */
  characterStudioShape(settings: CharacterStudioShapeTool): Promise<ToolReply> {
    return this.session.tool("character_studio_shape", settings);
  }

  /** List the draft's fitted hair layers, then inspect one layer or edit its controls and guides. Returns an updated recipe and the actual fitted guide lines. For layered hair only. Clear strandHair before editing the underlying guides. */
  characterStudioGroom(settings: CharacterStudioGroomTool): Promise<ToolReply> {
    return this.session.tool("character_studio_groom", settings);
  }

  /** Inspect fitted clothing and compare native corrections on a draft. A proposed recipe is separate. Review the measurements and preview before keeping it. Nothing in the project changes. */
  characterStudioFit(settings: CharacterStudioFitTool): Promise<ToolReply> {
    return this.session.tool("character_studio_fit", settings);
  }

  /** Measure a draft and preview its standing pose or exact motion frame. Returns a square PNG and numeric controls without changing the scene. */
  characterStudioPreview(settings: CharacterStudioPreviewTool): Promise<ToolReply> {
    return this.session.tool("character_studio_preview", settings);
  }

  /** Build and verify a rigged GLB for exactly one draft or scene character. Review the returned report with the person before calling again with approval and a new .glb destination. */
  characterStudioExport(settings: CharacterStudioExportTool = {}): Promise<ToolReply> {
    return this.session.tool("character_studio_export", settings);
  }

  /** List human characters and Head II portraits. Give a characterID for body and joint measurements in meters, rig, face, clothing and clips. Give a portraitID for shape keys and photo fit. Supported portraits and their bodies report state.relightSkin. Changes nothing. */
  characterStudioInspect(settings: CharacterStudioInspectTool = {}): Promise<ToolReply> {
    return this.session.tool("character_studio_inspect", settings);
  }

  /** Add a four-legged game animal that is ready to move: a low-poly body of about 860 triangles with bones, weights, colors and clips for standing, walking, trotting, galloping and turning, in one undo step. Dog, horse and deer are the same body with other numbers. Start from the closest one and set a few more to get a fox, a wolf, a cow, a donkey or a pig. Feet stay where they step. The reply gives the speed in meters per second at which the game has to move the animal in each clip. It faces +Z and stands on the floor. */
  animalAdd(settings: AnimalAddTool): Promise<ToolReply> {
    return this.session.tool("animal_add", settings);
  }

  /** Change the shape, size or colors of an animal from animal_add in one undo step. What you leave out stays as it is. Naming an animal starts again from its usual numbers. The animal keeps its place, bones, materials and clips, and its moves are made again for the new legs, so read the new speeds in the reply. Edits by hand on its mesh are lost. */
  animalShape(settings: AnimalShapeTool): Promise<ToolReply> {
    return this.session.tool("animal_shape", settings);
  }

  /** Make the moves of an animal from animal_add again, at another pace or frame rate, or add ones it does not have yet, in one undo step. Check any clip with motion_check. For people, use character_moves. */
  animalMoves(settings: AnimalMovesTool): Promise<ToolReply> {
    return this.session.tool("animal_moves", settings);
  }

  /** Give a character hair that fits its head, follows it in every clip and goes out to games with it. Call it again to change that hair. One undo step. */
  characterHair(settings: CharacterHairTool): Promise<ToolReply> {
    return this.session.tool("character_hair", settings);
  }

  /** Dress a character in clothes that fit its body, bend with it and go out to games with it. Call it again to change them. Replies where skin shows in its clips. One undo step. */
  characterDress(settings: CharacterDressTool): Promise<ToolReply> {
    return this.session.tool("character_dress", settings);
  }

  /** Start here for a whole set of matching game assets. Give the game in one sentence and get the same five pieces drawn in three looks, to show to the person and let them choose. Changes nothing. Then build with game_set_build. */
  gameSetLooks(settings: GameSetLooksTool = {}): Promise<ToolReply> {
    return this.session.tool("game_set_looks", settings);
  }

  /** Build a matching set in the chosen look: separate objects that share materials and a palette, with detail levels and collision. Replies with the game check and the rules of the look, so that you can build more pieces that fit. With only look or style, the set that is there changes. Works for any theme: give style your own colors and proportions, and add pieces of your own with the set's materials. One undo step. */
  gameSetBuild(settings: GameSetBuildTool = {}): Promise<ToolReply> {
    return this.session.tool("game_set_build", settings);
  }

  /** Read the look of the set as rules (materials, colors, thickness, edge widths, triangle budget) and see which pieces don't fit it and why. Call it before you build a piece of your own, and again afterwards. */
  gameSetCheck(settings: GameSetCheckTool = {}): Promise<ToolReply> {
    return this.session.tool("game_set_check", settings);
  }

  /** Pass only character to read its face settings, matching preset, look and amount without editing. Shape an anime face, jaw, eyes, lashes, brows, nose and mouth or give it a look. Changes made by hand stay. One undo step per edit. */
  characterFace(settings: CharacterFaceTool): Promise<ToolReply> {
    return this.session.tool("character_face", settings);
  }

  /** Bring a move from one armature to another, or from a motion file (BVH, FBX, GLB, USD) or a video of one person (MP4, MOV), in one call and one undo step. Works across other proportions, other bone names and another rest pose. Planted feet stay planted, hands and head keep their direction, a two-handed grip holds, and the pace suits the new legs. The reply lists which bone follows which, the speed in meters per second at which the game has to move the character, and what a motion check finds. If a bone was matched wrongly, call again with 'matches' and 'replace'. Set 'dryRun' to see the matches without changing anything. */
  moveTransfer(settings: MoveTransferTool): Promise<ToolReply> {
    return this.session.tool("move_transfer", settings);
  }

  /** Animate an armature with a whole list of poses in one undo step, such as an idle, a walk cycle, a run or an attack. Every key is a full pose measured from rest, so keys never add up. A key without moves stands at rest. Moves apply in order, and a turned bone takes its children along. The clip is added if the project has none by that name. In one that exists, the new keys replace those of the same bones between your first and last frame. In a walk, mark the foot flat in every key where it stands. For a cycle give loopFrame, and use mirrorOf for the opposite step. Example keys: [{"frame":0,"moves":[{"bone":"Thigh.L","axis":[1,0,0],"degrees":-25},{"bone":"Thigh.R","axis":[1,0,0],"degrees":25}]},{"frame":12,"mirrorOf":0}] with loopFrame 24. */
  rigAnimate(settings: RigAnimateTool): Promise<ToolReply> {
    return this.session.tool("rig_animate", settings);
  }

  /** Turn what moves objects and bones (constraints, attachments, drivers, goals, physics) into plain keys that look the same on every frame. */
  motionToKeys(settings: MotionToKeysTool): Promise<ToolReply> {
    return this.session.tool("motion_to_keys", settings);
  }

  /** List the animation curves of a clip: position, rotation, scale, bones, shape weights, light, camera, and property curves of materials, modifiers and more. Reports each curve's keys, handles, eases, modifiers and what follows the keys. Use the returned UUIDs with animation_edit. */
  animationCurves(settings: AnimationCurvesTool = {}): Promise<ToolReply> {
    return this.session.tool("animation_curves", settings);
  }

  /** Edit keys and curves as one undo step. Choose keys with keys, or with any of object, curves, fromFrame and toFrame. move shifts time and value, scaleTime stretches time about pivotFrame, handle turns one curve handle, interpolation sets step, linear or cubicHermite, ease shapes the segments that start at the keys, delete removes keys. copy places the keys at toTimeFrame, also on another object or clip. duplicate shifts copies by frames. cut is copy and removes the originals. modifiers and extrapolation set one curve as a whole. Moved and pasted keys replace other keys at the same time. insert sets the exact value at a frame, either on one curve named in curves, or on object with channel, which starts the curve when there is none. editableCopy makes and activates a copy of the whole clip, for clips that animation_curves reports as readOnly because physics made them. Their markers can be edited and are shared with sourceClip. */
  animationEdit(settings: AnimationEditTool): Promise<ToolReply> {
    return this.session.tool("animation_edit", settings);
  }

  /** List, add, change or remove timeline markers. A marker may bind a camera: from its frame on, the shot uses that camera. Every answer lists all markers, and the shot camera when frame is given. */
  animationMarkers(settings: AnimationMarkersTool): Promise<ToolReply> {
    return this.session.tool("animation_markers", settings);
  }

  /** Edit the strips and layers of a clip, each call as one undo step. A strip plays a clip inside this one. Layers are listed from the bottom up, and higher ones cover or blend with lower ones. inspect lists everything. add plays source on a layer, or on a new top layer. set changes exact values. For a crossfade let two strips on one layer overlap with move, then give the later one a fade at its start. editKeys isolates one strip so that its source clip can be edited, and without strips ends that. */
  animationStrips(settings: AnimationStripsTool): Promise<ToolReply> {
    return this.session.tool("animation_strips", settings);
  }

  /** Show, rename or retime a clip and make it the one that plays, as one undo step. Without settings it only reports. Every answer lists all clips. */
  animationClip(settings: AnimationClipTool = {}): Promise<ToolReply> {
    return this.session.tool("animation_clip", settings);
  }

  /** Add an image to the project for use as a texture, from a PNG or JPEG file or as a color palette. To move finished objects with plain colors to one palette, use game_asset_palette. The reply gives the UV of the middle of every color. Then use build_steps: {"op":"material.texture","materialID":"Hero","channel":"baseColor","imageID":"Palette"}, and mesh.add with uvs. Example colors: [["#6b4a2f","#d9b38c"],["#2f5d3a","#e8e2d0"]]. */
  imageAdd(settings: ImageAddTool = {}): Promise<ToolReply> {
    return this.session.tool("image_add", settings);
  }

  /** Make mesh objects fall and collide (rigid), stay as something to hit (obstacle), or behave as cloth or as a soft body that keeps its volume. apply starts from each object's present settings and changes only what you pass. remove takes objects out of physics. inspect reports settings, by default for every object with physics. Nothing moves until physics_simulate runs. Several objects change in one undo step. */
  objectPhysics(settings: ObjectPhysicsTool): Promise<ToolReply> {
    return this.session.tool("object_physics", settings);
  }

  /** Join two mesh objects, or one object and the world. Kinds: fixed, hinge (turns about the axis), ball, slider (moves along the axis), spring, distance. add, update, remove or list. update changes only what you pass. Position and axis are in world space at the first physics frame, and the joint then follows the first object. */
  physicsJoint(settings: PhysicsJointTool): Promise<ToolReply> {
    return this.session.tool("physics_joint", settings);
  }

  /** Gravity, wind, floor, frames and quality for the physics of the whole scene. set changes only what you pass. inspect reports the settings, how many objects and joints take part, the state of the result and any problems. */
  physicsScene(settings: PhysicsSceneTool): Promise<ToolReply> {
    return this.session.tool("physics_scene", settings);
  }

  /** Solve the physics set up with object_physics, physics_joint and physics_scene. run stores the motion as a clip, makes it the active clip and replaces the last result, in one undo step. remove takes the result out and brings the authored animation back. status tells whether the result is current. Problems name their object. On failure nothing changes. */
  physicsSimulate(settings: PhysicsSimulateTool): Promise<ToolReply> {
    return this.session.tool("physics_simulate", settings);
  }

  /** Particles that mesh objects give off, which react to forces, wind, obstacles and falling bodies. add makes a small object that already gives off the particles of a starter. apply starts from each object's present settings, or from a starter, and changes only what you pass. remove takes them out. inspect reports settings, by default for every emitter. solve works them out up to a frame and reports how many are alive, without changing the document. Several objects change in one undo step. Forces come from force_field. */
  objectParticles(settings: ObjectParticlesTool): Promise<ToolReply> {
    return this.session.tool("object_particles", settings);
  }

  /** Forces that move particles, falling bodies, cloth and soft bodies. wind blows one way. vortex spins the air about its axis. attraction pulls toward it, or pushes away with a negative strength. turbulence swirls. Each force is an empty object, so move or turn it with the ordinary object tools. add, update, remove or list. update changes only what you pass, and with a kind it also turns a plain empty object into a force. */
  forceField(settings: ForceFieldTool): Promise<ToolReply> {
    return this.session.tool("force_field", settings);
  }

  /** Break a closed mesh object into solid pieces that are ready for physics_simulate. run adds the pieces, hides the original and selects the pieces, in one undo step. strength changes how firmly the pieces of a shattered object hold together. mass changes what all pieces weigh together. restore puts them back together: it deletes the pieces and brings the original back as it was, in one undo step. select selects the pieces. inspect lists the shattered objects. Without a strength, run picks one with which the object can stand. When a strength is too low to carry the object's own weight, the reply has a warning, and neededStrength with a strength that is enough. On failure nothing changes. */
  objectShatter(settings: ObjectShatterTool): Promise<ToolReply> {
    return this.session.tool("object_shatter", settings);
  }

  /** Make it rain or snow over the whole scene, in the live view, pictures and movies. Only kind is needed. It stays outside of roofs and windows, follows the camera, and rain leaves the street wet and shiny. Call it again to change the weather, or with stop to end it. Nothing has to be simulated. */
  weather(settings: WeatherTool): Promise<ToolReply> {
    return this.session.tool("weather", settings);
  }

  /** Shape one light, or inspect it: soft or hard shadows, warm or cool color, brightness, and which objects it falls on. Only what you pass changes. */
  lightEdit(settings: LightEditTool): Promise<ToolReply> {
    return this.session.tool("light_edit", settings);
  }

  /** Light the scene with a real sun and clear sky, set by angle or by place, date and time. Use it for sunsets, noon or a real location. The sun light and the sky move together. */
  skyEdit(settings: SkyEditTool): Promise<ToolReply> {
    return this.session.tool("sky_edit", settings);
  }

  /** Change the strength and color of light groups in a finished ray traced picture without rendering it again. Use groupEach to set up individual controls. The next mix of the same picture is quick. */
  lightMix(settings: LightMixTool): Promise<ToolReply> {
    return this.session.tool("light_mix", settings);
  }

  /** Render a ray traced picture and split its light into layers for compositing: matte light, reflections, light through glass, glow, fog, direct light, bounced light and shadow. The reply says how much light each one holds. */
  lightLayers(settings: LightLayersTool = {}): Promise<ToolReply> {
    return this.session.tool("light_layers", settings);
  }

  /** Smoke, fire and fog in a box. add makes a new object. update changes only what you pass. remove deletes the object. inspect reports settings, bake status, size estimate and problems, by default for every volume. Fog shows at once. Smoke and fire need at least one mesh emitter and volume_bake. density, color, anisotropy, glow, temperature, flameDetail and firelight never need a new bake. A new fire lights its surroundings by itself, so it needs no lamp. */
  sceneVolume(settings: SceneVolumeTool): Promise<ToolReply> {
    return this.session.tool("scene_volume", settings);
  }

  /** Bake smoke or fire made with scene_volume. run solves every frame and stores the result in the project in one undo step. By default run answers when the bake is stored. With wait false it answers at once and bakes on: status then shows running with its progress, and failure if it stored nothing. cancel stops a bake that you started and changes nothing. The person sees a running bake and can cancel it too. If they pause you, a finished bake waits with waitsForPerson true and is stored when you may build again. One bake runs at a time. clear takes the baked frames out. status tells whether the bake is current and what a new one may take. One bake may take 480 MB and all bakes of a project 1 GB. estimate names the limit that applies: limitedBy is bake or project. On failure nothing changes. */
  volumeBake(settings: VolumeBakeTool): Promise<ToolReply> {
    return this.session.tool("volume_bake", settings);
  }

  /** Turn baked smoke or fire at one frame into a closed mesh, or meshes into fog of the same shape. The original stays, hidden. Change the look of the fog with scene_volume. */
  volumeConvert(settings: VolumeConvertTool): Promise<ToolReply> {
    return this.session.tool("volume_convert", settings);
  }

  /** Change one camera's lens, sensor, focus or guides, or inspect it. Use it to frame a shot or blur a background. Only what you pass changes. */
  cameraEdit(settings: CameraEditTool): Promise<ToolReply> {
    return this.session.tool("camera_edit", settings);
  }

  /** Change one shape key of a mesh, such as a smile. The base shape stays as it is, except when you blend into it. Make keys with shape_key_add. */
  shapeKeyEdit(settings: ShapeKeyEditTool): Promise<ToolReply> {
    return this.session.tool("shape_key_edit", settings);
  }

  /** Add, move, keyframe or remove the sliders beside a face, or let it blink by itself. One slider moves several shape keys. Use it to animate expressions. */
  faceSliderEdit(settings: FaceSliderEditTool): Promise<ToolReply> {
    return this.session.tool("face_slider_edit", settings);
  }

  /** Color meshes on their points or faces, without images or UV maps. Use it for low-poly game models. The first paint moves the plain color of the material into the mesh and turns the material white, so the shape looks the same and new paint has exactly the given color. Shapes that share the material keep theirs. A picture or pattern on the material goes on tinting the paint, and the answer says so. Colors export to GLB and FBX. For detail finer than the faces, paint images with the paint tools. */
  meshPaintColors(settings: MeshPaintColorsTool): Promise<ToolReply> {
    return this.session.tool("mesh_paint_colors", settings);
  }

  /** Inspect a local Blender project. Returns its sourceSHA256, resources, editable controls and conversionLosses. Leaves the open scene unchanged. Embedded code stays inert and linked libraries stay closed. */
  inspectBlend(settings: InspectBlendTool): Promise<ToolReply> {
    return this.session.tool("inspect_blend", settings);
  }

  /** Convert a local Blender project to a new .macpoly copy. Review conversionLosses with inspect_blend first. Returns the source inventory and leaves the open scene unchanged. Embedded code stays inert. */
  convertBlend(settings: ConvertBlendTool): Promise<ToolReply> {
    return this.session.tool("convert_blend", settings);
  }

  /** Import one or more scene files of any supported kind (.fbx, .usdz, .usd, .usda, .usdc, .glb, .gltf, .abc, .obj, .stl, .ply) the way the app's import window does: characters, animation, moving points, cameras, lights and materials. All files join the scene in one undo step. An animated file sets the timeline when the scene had no animation. Use action inspect first to see in plain words what comes in, what changes or stays behind, and which versions (USD variants) a file offers. inspect also says when the scene has an earlier import of the file. With earlier set to replace, the changed file takes its place: shapes come from the file, while names, places, materials, modifiers, collision and motion stay as they are in the scene. */
  importScene(settings: ImportSceneTool): Promise<ToolReply> {
    return this.session.tool("import_scene", settings);
  }

  /** Motion stored point by point on a mesh object. record stores how bones, shape keys and physics move it. open plays a PC2 or MDD file made from the same mesh. save writes its motion to a PC2 or MDD file. set changes speed, start, repeating or whether it plays. remove takes it off. inspect reports it. While it plays, it takes the place of bones and shape keys. */
  motionCache(settings: MotionCacheTool): Promise<ToolReply> {
    return this.session.tool("motion_cache", settings);
  }

  /** Find and place assets. Search SimReady, Poly Haven and more with discover. Preview with planScene and apply a reviewed layout with buildScene in one edit. */
  assetLibrary(settings: AssetLibraryTool): Promise<ToolReply> {
    return this.session.tool("asset_library", settings);
  }

  /** Attach an object to a character's bone (sword, hat), detach it, or pick it up and let it go at a frame. Its parent rests while a bone holds it. list shows bones and what they hold. */
  objectAttachToBone(settings: ObjectAttachToBoneTool): Promise<ToolReply> {
    return this.session.tool("object_attach_to_bone", settings);
  }

  /** Add or edit a rule that moves an object without keys: keep a distance (rod, rope, piston), stay on a surface (as the goal of a leg, it makes the foot follow the height of the ground and its slope), match another object, limit size, follow a mix, or move along with another movement (a lid opens a latch). */
  objectRuleSet(settings: ObjectRuleSetTool): Promise<ToolReply> {
    return this.session.tool("object_rule_set", settings);
  }

  /** Set up detail levels (LODs) and collision shapes (colliders) of mesh objects for a game engine such as Unreal, Unity or Godot. Changes only what you pass, for all named objects in one undo step. The scene looks the same. Replies with the triangles of every level. */
  gameAssetSet(settings: GameAssetSetTool): Promise<ToolReply> {
    return this.session.tool("game_asset_set", settings);
  }

  /** Bring down images (textures) that are too big for the size of a game asset on screen. Halves them until they have just enough points for screenPixels of game_asset_set, so the asset looks the same at its closest and takes less graphics memory. Looks at every object that shows an image and keeps it as large as the one that needs most. Leaves painted layers, shader nodes, baked light, linked libraries and images in several tiles alone. game_asset_check lists what is too big first. One undo step. */
  gameAssetTextures(settings: GameAssetTexturesTool): Promise<ToolReply> {
    return this.session.tool("game_asset_textures", settings);
  }

  /** Check game assets before export: triangles of every detail level (LOD), collision shapes, what the chosen engine will not read, what the file format would lose, whether collision, baked textures or baked light are older than the mesh (outOfDate, with the call that renews them in warnings), how much graphics memory the images take and which are too big for the size on screen (tooBig), and with an engine or format how many materials joinColors would save. Changes and writes nothing. */
  gameAssetCheck(settings: GameAssetCheckTool = {}): Promise<ToolReply> {
    return this.session.tool("game_asset_check", settings);
  }

  /** Export props and characters for a game engine such as Unreal, Unity or Godot, with materials, detail levels (LODs), collision, bones and clips, as FBX, GLB or glTF. Give outputDirectory for one file per object, named after it, which engines like best, or outputPath for everything in one file. An object that cannot be exported is listed in 'refused' with its reason, and the others are still written. Lights and cameras stay out unless they are below a named object. */
  gameAssetExport(settings: GameAssetExportTool): Promise<ToolReply> {
    return this.session.tool("game_asset_export", settings);
  }

  /** Draw props from several sides onto a few flat cards that replace them far away (impostors, billboards). Suits trees, rocks, houses and other props that stay still. The cards become the last detail level and go into every game engine export that has detail levels. Their images hold color, outline, roughness, metal, bumps and glow but no light, so the game lights them. Run it again after the prop changes, and the same cards are drawn anew with the settings they had. Parts that are separate objects are not drawn, so join them first. Replies with triangles and image sizes. One undo step. */
  gameAssetFarPicture(settings: GameAssetFarPictureTool): Promise<ToolReply> {
    return this.session.tool("game_asset_far_picture", settings);
  }

  /** Give hollow props collision that keeps their openings free, so that a character can walk through an arch, into a hut, or sit on a chair. Splits each mesh into a few convex hulls by itself. They go into every game engine export and into physics that uses Game Asset shapes. The hulls keep their form when the mesh changes. game_asset_check then says so, and running this again fits them anew. Replies with the number of hulls and how much of the free space they still block. One undo step. */
  gameAssetHollow(settings: GameAssetHollowTool): Promise<ToolReply> {
    return this.session.tool("game_asset_hollow", settings);
  }

  /** Give a set of objects one shared material with a color palette, which game engines draw fastest. Changing a swatch then recolors every asset that uses it. Each plain material becomes a swatch with its color, roughness and metal. Run it again with new objects to add swatches: old ones never move. Replaces the UVs of those faces. Swatches made from materials that follow a color of project_palette keep following it. Materials with textures, patterns, glow or transparency stay as they are, and the reply names them. The original materials stay in the project. One undo step. */
  gameAssetPalette(settings: GameAssetPaletteTool = {}): Promise<ToolReply> {
    return this.session.tool("game_asset_palette", settings);
  }

  /** Named colors that a whole project shares, with looks such as Summer, Winter and Night. Choosing a look changes every material and painted point that follows the palette, in one undo step, and going back is exact. Call it without settings to read the palette. One call can make the palette, add looks and colors, link materials, paint objects and choose the look. collect makes a palette from what the project shows now. New figures from character_add take the colors named Skin, Hair, Top, Bottom, Shoes and Eyes. mesh_paint_colors can paint with a color by name. */
  projectPalette(settings: ProjectPaletteTool = {}): Promise<ToolReply> {
    return this.session.tool("project_palette", settings);
  }

  /** Bevel mesh edges (by part, edgeIDs, faceDirection, 'all' or the current edge selection). */
  meshBevel(settings: MeshBevelTool): Promise<ToolReply> {
    return this.session.tool("mesh_bevel", settings);
  }

  /** Move, slant, thicken or round selected parts of a mesh, or turn faces into bars. Use it to change form without redrawing faces. */
  meshReshape(settings: MeshReshapeTool): Promise<ToolReply> {
    return this.session.tool("mesh_reshape", settings);
  }

  /** Tear a mesh open, cut or join it where its own parts cross, or add edge loops beside selected edges. */
  meshOpen(settings: MeshOpenTool): Promise<ToolReply> {
    return this.session.tool("mesh_open", settings);
  }

  /** Remove detail from a mesh: collapse parts, delete loops, clear flat areas, join triangles into quads or undo subdivision. */
  meshSimplify(settings: MeshSimplifyTool): Promise<ToolReply> {
    return this.session.tool("mesh_simplify", settings);
  }

  /** Set the exact length, crease or bevel weight of several mesh edges at once. Use it for precise sizes and for edges that stay sharp or round. */
  edgeSetValues(settings: EdgeSetValuesTool): Promise<ToolReply> {
    return this.session.tool("edge_set_values", settings);
  }

  /** Change the size, segments or kind of a basic shape after it was added. Use it until the surface itself is edited. Settings you leave out stay. */
  objectSetShape(settings: ObjectSetShapeTool): Promise<ToolReply> {
    return this.session.tool("object_set_shape", settings);
  }

  /** Add or change a smooth surface shaped by a grid of control points (NURBS). Use it for car bodies, shells and other flowing forms. */
  surfaceEdit(settings: SurfaceEditTool): Promise<ToolReply> {
    return this.session.tool("surface_edit", settings);
  }

  /** Add picture relief, waves, a bend between two objects, build up, follow, body from edges, a projected picture, hide part or triangulate, or change one that is there. */
  modifierShape(settings: ModifierShapeTool): Promise<ToolReply> {
    return this.session.tool("modifier_shape", settings);
  }

  /** Limit a modifier to part of the mesh by a vertex group, bone, sculpt mask, height, distance or picture, and choose where it is shown. */
  modifierLimit(settings: ModifierLimitTool): Promise<ToolReply> {
    return this.session.tool("modifier_limit", settings);
  }

  /** Copy modifiers from one mesh object to others in one undo step. Reports what could not come along. */
  modifierCopy(settings: ModifierCopyTool): Promise<ToolReply> {
    return this.session.tool("modifier_copy", settings);
  }

  /** List, make, fill, soften, rename or remove the vertex groups of a mesh. A group is a named area with a weight for each vertex. */
  groupEdit(settings: GroupEditTool): Promise<ToolReply> {
    return this.session.tool("group_edit", settings);
  }

  /** Edit the project's compositing graph, which finishes renders after the image is made: color, glow, blur by distance, masks, blending and more. operations lists every operation with inputs and settings. look finishes the shot in a ready look, such as cinema, noir or dreamy, uses it in renders and returns a quick picture; light and objects stay as they are. It replaces the graph. build replaces it with your own nodes. add, set, connect, disconnect, remove, duplicate, mute, output, source and tidy change it. activate uses it in renders or not. render returns the picture of any node, or writes it to a PNG file. clear removes the graph. Every change is one undo step. insert puts an operation into the chain after a node and wires what it needs. pick adds the object or material at a place in the picture to a mask, or takes it out. */
  compositeGraph(settings: CompositeGraphTool): Promise<ToolReply> {
    return this.session.tool("composite_graph", settings);
  }

  /** Collect shots in a list and render them all. create saves the list with a copy of the project in a new folder and returns its job file. run renders a job file; resume continues an interrupted one. Pictures and movies go through the project's compositing graph when it is used in renders. */
  deliverShots(settings: DeliverShotsTool): Promise<ToolReply> {
    return this.session.tool("deliver_shots", settings);
  }

  /** List paired render workers available to this client. Pairing and trust changes require MacPoly. */
  renderWorkers(settings: RenderWorkersTool): Promise<ToolReply> {
    return this.session.tool("render_workers", settings);
  }

  /** Check an authorized shot list for distributed rendering. Review the result before submitting with the same job and workers. Use a clean script session with folder access. */
  renderDispatch(settings: RenderDispatchTool): Promise<ToolReply> {
    return this.session.tool("render_dispatch", settings);
  }

  /** List authorized distributed render jobs or inspect, pause, resume or cancel one. Scripts require a clean session and folder access for individual jobs. */
  renderJobs(settings: RenderJobsTool): Promise<ToolReply> {
    return this.session.tool("render_jobs", settings);
  }

  /** Bring a mesh down to a number of triangles, such as 800 for a game. Keeps outline, UV maps, materials, bone weights and shape keys. Says the smallest count when it cannot. */
  meshBudget(settings: MeshBudgetTool): Promise<ToolReply> {
    return this.session.tool("mesh_budget", settings);
  }

  /** Pose the fingers of a character, or close its hands around an object until every finger touches it. Needs a bone for every finger joint: characters from character_add with detail medium or more, and most imported ones. With grip the palm goes to the object first, so attaching the object to one hand and gripping it with side both is enough for a hold with two hands. One undo step. */
  characterHands(settings: CharacterHandsTool): Promise<ToolReply> {
    return this.session.tool("character_hands", settings);
  }

  /** Gather cloth into folds on a character: layered skirts, overskirts, collars, puffed sleeves and cuffs, with lace. It fits the body and its clothes and bends with it. Put clothes on first. One undo step. */
  characterRuffle(settings: CharacterRuffleTool): Promise<ToolReply> {
    return this.session.tool("character_ruffle", settings);
  }

  /** Put belts, straps, cuffs, boot lacing, buckles and hanging pouches on a character, or change them. They lie on its clothes and move with it. One undo step. */
  characterStrap(settings: CharacterStrapTool): Promise<ToolReply> {
    return this.session.tool("character_strap", settings);
  }

  /** Read where the points of one mesh object are, such as one part of a character. Changes nothing. Vertex IDs are the ones other mesh tools use. */
  meshPoints(settings: MeshPointsTool): Promise<ToolReply> {
    return this.session.tool("mesh_points", settings);
  }

  /** Preflight a version 1 collection batch or publish all jobs to one fresh directory. Omit outputDirectory to review without writing. */
  collectionExportAll(settings: CollectionExportAllTool): Promise<ToolReply> {
    return this.session.tool("collection_export_all", settings);
  }

  /** Browse installed gallery projects. Open a title with scene_open. */
  sceneExamples(settings: SceneExamplesTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_examples", settings);
  }

  /** See what is in the scene: counts, bounds, objects, materials, cameras, lights, clips, environment and selection. Large scenes come as an overview. Use match to see chosen objects in full. */
  sceneInspect(settings: SceneInspectTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_inspect", settings);
  }

  /** Run full topology, modifier stack, material/image resource, and animation validation on the scene. */
  sceneValidate(): Promise<ToolReply> {
    return this.session.tool("scene_validate");
  }

  /** Compare the current scene's semanticHash and object summary against an optional baselineHash or baselineObjects list. */
  sceneDiff(settings: SceneDiffTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_diff", settings);
  }

  /** Add a simple shape: cube, plane, uvSphere, geoSphere, circle, cylinder, cone or torus. */
  objectAddPrimitive(settings: ObjectAddPrimitiveTool): Promise<ToolReply> {
    return this.session.tool("object_add_primitive", settings);
  }

  /** Add a camera at `position` that looks at `target`. */
  objectAddCamera(settings: ObjectAddCameraTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_camera", settings);
  }

  /** Add a directional, point, spot or area light aimed at `target`. */
  objectAddLight(settings: ObjectAddLightTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_light", settings);
  }

  /** Add an empty, a null object as pivot or parent. */
  objectAddEmpty(settings: ObjectAddEmptyTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_empty", settings);
  }

  /** Set or offset an object's translation, rotationDegrees or scale. */
  objectTransform(settings: ObjectTransformTool): Promise<ToolReply> {
    return this.session.tool("object_transform", settings);
  }

  /** Duplicate an object. Without offset the copy stands on the original. A character gets bones and moves of its own and brings hair, clothes and what is attached, such as a sword. */
  objectDuplicate(settings: ObjectDuplicateTool): Promise<ToolReply> {
    return this.session.tool("object_duplicate", settings);
  }

  /** Put an object under a new parent, or at the root of the scene. */
  objectReparent(settings: ObjectReparentTool): Promise<ToolReply> {
    return this.session.tool("object_reparent", settings);
  }

  /** Delete an object, with its children or without. */
  objectDelete(settings: ObjectDeleteTool): Promise<ToolReply> {
    return this.session.tool("object_delete", settings);
  }

  /** Rename an object. */
  objectRename(settings: ObjectRenameTool): Promise<ToolReply> {
    return this.session.tool("object_rename", settings);
  }

  /** Clone a shared mesh into an independent unique mesh owned by this object. */
  objectMakeUnique(settings: ObjectMakeUniqueTool): Promise<ToolReply> {
    return this.session.tool("object_make_unique", settings);
  }

  /** Bake object rotation and/or scale directly into the base mesh geometry. */
  objectApplyTransform(settings: ObjectApplyTransformTool): Promise<ToolReply> {
    return this.session.tool("object_apply_transform", settings);
  }

  /** Find a part of a mesh by what it is, tell its IDs and light it up for the person. The other mesh tools and build_steps take the same words in 'part'. Which part, in words: top, bottom, left, right, front, back or sides, also with rim, as in "top rim". "vertical edges", "sharp edges", "open edges", "edges between top and sides", "faces facing up", "upper half", "above 80%", "material Oak", "group Lip", "bone Head", "near Handle within 0.02". Join with and, narrow with on, leave out with except. Front is +Z in the object's own axes. */
  meshSelectFaces(settings: MeshSelectFacesTool): Promise<ToolReply> {
    return this.session.tool("mesh_select_faces", settings);
  }

  /** Extrude faces (by part, faceIDs, faceDirection or the current selection) by `distance`. */
  meshExtrude(settings: MeshExtrudeTool): Promise<ToolReply> {
    return this.session.tool("mesh_extrude", settings);
  }

  /** Inset faces (by part, faceIDs, faceDirection or the current selection) by `thickness` and optional `depth`. */
  meshInset(settings: MeshInsetTool): Promise<ToolReply> {
    return this.session.tool("mesh_inset", settings);
  }

  /** Insert one or more edge loop cuts across a quad ring starting at `edgeID`. */
  meshLoopCut(settings: MeshLoopCutTool): Promise<ToolReply> {
    return this.session.tool("mesh_loop_cut", settings);
  }

  /** Apply a sculpt brush stroke across 3D points on a mesh (auto-triangulates if needed). Brushes can use a stamp and can protect face sets, connected parts, open borders, cavities or edges. */
  meshSculptStroke(settings: MeshSculptStrokeTool): Promise<ToolReply> {
    return this.session.tool("mesh_sculpt_stroke", settings);
  }

  /** Inspect detailed mesh topology and metrics: vertex/edge/face/triangle counts, bounds, signed volume, surface area, watertightness, and issues. */
  meshInspect(settings: MeshInspectTool): Promise<ToolReply> {
    return this.session.tool("mesh_inspect", settings);
  }

  /** Add a non-destructive modifier to a mesh object. See kind. */
  modifierAdd(settings: ModifierAddTool): Promise<ToolReply> {
    return this.session.tool("modifier_add", settings);
  }

  /** Remove a modifier from a mesh object by modifierID or modifierName. */
  modifierRemove(settings: ModifierRemoveTool): Promise<ToolReply> {
    return this.session.tool("modifier_remove", settings);
  }

  /** Bake the modifier stack up to and including the specified modifier into a unique base mesh. */
  modifierApplyThrough(settings: ModifierApplyThroughTool): Promise<ToolReply> {
    return this.session.tool("modifier_apply_through", settings);
  }

  /** Project UV coordinates onto a mesh using planar, box, or cylindrical projection. */
  uvProject(settings: UVProjectTool): Promise<ToolReply> {
    return this.session.tool("uv_project", settings);
  }

  /** Unwrap mesh UVs via LSCM (with optional automatic seam marking) and pack UV islands cleanly. With automatic seams, no face ends up on top of another: whatever would fold gets further cuts. */
  uvUnwrapAndPack(settings: UVUnwrapAndPackTool): Promise<ToolReply> {
    return this.session.tool("uv_unwrap_and_pack", settings);
  }

  /** Create a material, from a preset or your own values. */
  materialCreate(settings: MaterialCreateTool = {}): Promise<ToolReply> {
    return this.session.tool("material_create", settings);
  }

  /** Give a slot of an object a material. */
  materialAssign(settings: MaterialAssignTool): Promise<ToolReply> {
    return this.session.tool("material_assign", settings);
  }

  /** Set the sky and its light: preset, exposure, ambient light and HDRI. A preset with a sky shows it, and a new project's untouched key light becomes its sun. */
  environmentSet(settings: EnvironmentSetTool = {}): Promise<ToolReply> {
    return this.session.tool("environment_set", settings);
  }

  /** Inspect, layer, edit or sample an action. Migrate builds an equivalent strip. Bake creates a separate motion clip and preserves the editable source. For keys, curve modifiers and camera markers use animation_edit and animation_markers. */
  clipAction(settings: ClipActionTool): Promise<ToolReply> {
    return this.session.tool("clip_action", settings);
  }

  /** Create a new rational-tick animation clip. */
  clipCreate(settings: ClipCreateTool): Promise<ToolReply> {
    return this.session.tool("clip_create", settings);
  }

  /** Insert or replace an animation keyframe on an object's translation, rotation, scale, lightIntensity, or cameraFocalLength track. */
  keyframeInsert(settings: KeyframeInsertTool): Promise<ToolReply> {
    return this.session.tool("keyframe_insert", settings);
  }

  /** Return evaluated world position, matrix and bounds at a clip frame. rawWorldPosition is the pre-constraint origin. */
  poseEvaluate(settings: PoseEvaluateTool = {}): Promise<ToolReply> {
    return this.session.tool("pose_evaluate", settings);
  }

  /** Render locally. Use render_dispatch for remote shots. */
  renderFrame(settings: RenderFrameTool = {}): Promise<ToolReply> {
    return this.session.tool("render_frame", settings);
  }

  /** Render labeled front (+Z), right (+X), top (+Y) and perspective views. */
  renderMultiviewContactSheet(settings: RenderMultiviewContactSheetTool = {}): Promise<ToolReply> {
    return this.session.tool("render_multiview_contact_sheet", settings);
  }

  /** Render an animated frame range and encode it natively into MP4 (H.264/HEVC) or QuickTime ProRes (.mov). */
  renderMovie(settings: RenderMovieTool): Promise<ToolReply> {
    return this.session.tool("render_movie", settings);
  }

  /** Review or save a Blender scene copy. Omit outputPath to inspect errors, losses and notes. Only accept reviewed losses. Never overwrites a file. */
  exportBlend(settings: ExportBlendTool = {}): Promise<ToolReply> {
    return this.session.tool("export_blend", settings);
  }

  /** Export the scene as binary glTF 2.0 (.glb). For a game engine, with detail levels, collision or FBX, use game_asset_export. */
  exportGlb(settings: ExportGlbTool): Promise<ToolReply> {
    return this.session.tool("export_glb", settings);
  }

  /** Export the scene (or a specific object) to Wavefront .obj with explicit loss approval. */
  exportObj(settings: ExportObjTool): Promise<ToolReply> {
    return this.session.tool("export_obj", settings);
  }

  /** Export the scene with PBR materials, textures, cameras, lights, characters with skeletons and animation to a .usdz package for Apple Quick Look and RealityKit. */
  exportUsdz(settings: ExportUsdzTool): Promise<ToolReply> {
    return this.session.tool("export_usdz", settings);
  }

  /** Join two meshes, cut one out of the other, or keep what they share (union, difference, intersection). objectA becomes the result. */
  meshBoolean(settings: MeshBooleanTool): Promise<ToolReply> {
    return this.session.tool("mesh_boolean", settings);
  }

  /** Slice a mesh along a 3D plane (dot(p - planeOrigin, planeNormal) == 0), optionally clearing inner/outer half-space and capping the cut. */
  meshBisect(settings: MeshBisectTool): Promise<ToolReply> {
    return this.session.tool("mesh_bisect", settings);
  }

  /** Rebuild a mesh into a clean watertight manifold using SDF Surface Nets voxel remeshing. */
  meshVoxelRemesh(settings: MeshVoxelRemeshTool): Promise<ToolReply> {
    return this.session.tool("mesh_voxel_remesh", settings);
  }

  /** Retopologize a dense mesh into quads that follow curvature, sharp edges and open borders. Creates a new object and hides the source unless replace is true. Works in local space, so apply non-uniform scale first. Skinned meshes keep their rig by default. UV maps come out unmapped unless transferUVs is true. */
  meshQuadRemesh(settings: MeshQuadRemeshTool): Promise<ToolReply> {
    return this.session.tool("mesh_quad_remesh", settings);
  }

  /** Reduce triangle/face count using topology-preserving Garland-Heckbert Quadric Error Metrics (QEM) decimation. */
  meshDecimate(settings: MeshDecimateTool): Promise<ToolReply> {
    return this.session.tool("mesh_decimate", settings);
  }

  /** Create a 3D mesh by sweeping a circular profile along a 3D polyline/curve path (pipes, handles, moldings). */
  objectAddCurveSweep(settings: ObjectAddCurveSweepTool): Promise<ToolReply> {
    return this.session.tool("object_add_curve_sweep", settings);
  }

  /** Create a rotationally symmetric 3D mesh by revolving a 2D [radius, heightY] profile around the +Y axis (vases, cups, spindles). */
  objectAddLathe(settings: ObjectAddLatheTool): Promise<ToolReply> {
    return this.session.tool("object_add_lathe", settings);
  }

  /** Generate an extruded, optionally beveled 3D typography mesh from text using CoreText glyph outlines. */
  objectAdd3dText(settings: ObjectAdd3dTextTool): Promise<ToolReply> {
    return this.session.tool("object_add_3d_text", settings);
  }

  /** Bake high-poly surface detail onto a low-poly mesh's UV layout (tangentNormal, ambientOcclusion, curvature, or height), optionally assigning the PNG to the low-poly material and/or saving to disk. For color, roughness, metal and glow, or for several objects at once, use detail_bake. */
  bakeMaps(settings: BakeMapsTool): Promise<ToolReply> {
    return this.session.tool("bake_maps", settings);
  }

  /** Set one bounded path-tracing Ray Portal material. Exit = hit × scale + offset in world space. Set all controls together. Omitted inputs reset to defaults. */
  materialRayPortal(settings: MaterialRayPortalTool): Promise<ToolReply> {
    return this.session.tool("material_ray_portal", settings);
  }

  /** List shader passes or atomically replace them for tiled EXR rendering. Use an empty array to clear. Omit outputs to inspect. */
  sceneShaderAovs(settings: SceneShaderAovsTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_shader_aovs", settings);
  }

  /** Create a skeletal armature with either a 2-bone arm/leg preset ('twoBone') or an explicit parent-before-child joint chain, returning the skeleton UUID and joint UUIDs. */
  rigCreateSkeleton(settings: RigCreateSkeletonTool = {}): Promise<ToolReply> {
    return this.session.tool("rig_create_skeleton", settings);
  }

  /** Extrude a bone from a selected rest endpoint, preserving existing skin indices. A tail creates a connected child. A head creates a sibling or a root. */
  rigExtrudeBone(settings: RigExtrudeBoneTool): Promise<ToolReply> {
    return this.session.tool("rig_extrude_bone", settings);
  }

  /** Bind a mesh object to a skeleton with automatic smooth distance-envelope skin weights (Linear Blend Skinning or Dual-Quaternion Skinning). */
  rigBindAutomaticWeights(settings: RigBindAutomaticWeightsTool): Promise<ToolReply> {
    return this.session.tool("rig_bind_automatic_weights", settings);
  }

  /** Set local pose translation, Euler XYZ rotationDegrees, and/or scale on a named joint in a skeleton. */
  rigPoseJoint(settings: RigPoseJointTool): Promise<ToolReply> {
    return this.session.tool("rig_pose_joint", settings);
  }

  /** Add or update an Inverse Kinematics (IK) constraint (2-bone analytic or multi-bone FABRIK) targeting a world position or scene object. */
  rigAddIk(settings: RigAddIkTool): Promise<ToolReply> {
    return this.session.tool("rig_add_ik", settings);
  }

  /** Add a morph target / shape key to a mesh object using explicit vertexDeltas and/or ergonomic procedural morphs (inflateAmount, taperAmount, scaleDelta, offsetDelta). */
  shapeKeyAdd(settings: ShapeKeyAddTool): Promise<ToolReply> {
    return this.session.tool("shape_key_add", settings);
  }

  /** Set the weight of a shape key of a mesh object. Use the range from scene_inspect. On fitted Head II portraits, available Brow finesse, Eye • rest, Surface • volume, Surface • contour and Scan relief keys take 0 to 1. For custom unbound Scene portrait sculpts include the full Portrait • prefix, for example Portrait • Jaw width. */
  shapeKeySetWeight(settings: ShapeKeySetWeightTool): Promise<ToolReply> {
    return this.session.tool("shape_key_set_weight", settings);
  }

  /** Attach a deterministic procedural scatter GeometryNodeGraph preset to a mesh object, evaluating it to verify and return placementHashHex, instanceCount, and evaluatedTriangleCount. */
  geoNodesCreateScatter(settings: GeoNodesCreateScatterTool): Promise<ToolReply> {
    return this.session.tool("geo_nodes_create_scatter", settings);
  }

  /** Attach a deterministic 3D procedural noise displacement GeometryNodeGraph preset to a mesh object. */
  geoNodesCreateNoiseDisplace(settings: GeoNodesCreateNoiseDisplaceTool): Promise<ToolReply> {
    return this.session.tool("geo_nodes_create_noise_displace", settings);
  }

  /** Remove any attached GeometryNodeGraph from a mesh object. */
  geoNodesClear(settings: GeoNodesClearTool): Promise<ToolReply> {
    return this.session.tool("geo_nodes_clear", settings);
  }

  /** Create or update a material with a procedural ShaderNodeGraph preset (marble, voronoi, wood, brushedMetal, checker), compile it to Metal Shading Language (MSL), bake baseColor + metallicRoughness PNG textures, embed them in the material, and optionally assign the material to an object. */
  shaderNodesCreatePreset(settings: ShaderNodesCreatePresetTool): Promise<ToolReply> {
    return this.session.tool("shader_nodes_create_preset", settings);
  }

  /** Validate either an object's geometryGraph, a material's shaderGraph, or a custom JSON node graph ({nodes, links}) for cycles, returning isValid, topologicalOrder, or exact cyclePorts. */
  nodeGraphValidate(settings: NodeGraphValidateTool = {}): Promise<ToolReply> {
    return this.session.tool("node_graph_validate", settings);
  }

  /** Inspect the compiled Metal Shading Language (MSL) source generated for a material's ShaderNodeGraph. */
  shaderNodesInspectMsl(settings: ShaderNodesInspectMslTool): Promise<ToolReply> {
    return this.session.tool("shader_nodes_inspect_msl", settings);
  }

  /** Add a physical rectangular softbox area light aimed at a target point, casting soft penumbra shadows in Hardware Path Tracing and smooth softbox highlights in Real-Time Metal. */
  addAreaLight(settings: AddAreaLightTool = {}): Promise<ToolReply> {
    return this.session.tool("add_area_light", settings);
  }

  /** Configure MacPoly's real-time Metal post-processing stack (SSAO, HDR Bloom, FXAA 3.11, Vignette) and scene exposure EV. */
  configurePostProcess(settings: ConfigurePostProcessTool = {}): Promise<ToolReply> {
    return this.session.tool("configure_post_process", settings);
  }

  /** One-click deterministic C++20 mesh auto-repair: welds coincident vertices, removes degenerate/duplicate faces, caps open boundary holes, and orients consistent outward normals. */
  meshAutoRepair(settings: MeshAutoRepairTool): Promise<ToolReply> {
    return this.session.tool("mesh_auto_repair", settings);
  }

  /** Paint normalized 3D vertex bone weights onto a skinned mesh with spherical cubic falloff (add, subtract, smooth, or set), preserving normalized top-4 influences. */
  rigPaintWeights(settings: RigPaintWeightsTool): Promise<ToolReply> {
    return this.session.tool("rig_paint_weights", settings);
  }

  /** Run deterministic fixed-step rigid-body dynamics (gravity, ground plane bounce/friction, pairwise collisions) on selected or all mesh objects and bake the resulting motion into an undoable AnimationClip. */
  physicsSimulateRigidBodies(settings: PhysicsSimulateRigidBodiesTool = {}): Promise<ToolReply> {
    return this.session.tool("physics_simulate_rigid_bodies", settings);
  }

  /** Run deterministic XPBD cloth/soft-body draping (gravity, wind, pinned top edge, ground & scene obstacle collisions) on a mesh object. */
  physicsSimulateCloth(settings: PhysicsSimulateClothTool): Promise<ToolReply> {
    return this.session.tool("physics_simulate_cloth", settings);
  }

  /** Import a USD scene (.usdz, .usda, .usdc or .usd, text or binary): hierarchy, meshes, normals, texture maps, preview materials with textures, cameras, lights, skeletons, blend shapes and animation. Warnings name everything left out. */
  importUsdz(settings: ImportUsdzTool): Promise<ToolReply> {
    return this.session.tool("import_usdz", settings);
  }

  /** Import a binary FBX file, versions 7.3 to 7.7: hierarchy, meshes, materials, textures, skeletons, skin weights, shape keys and clips. Adds to the scene in one undo step unless replaceScene is true. Warnings name everything left out. */
  importFbx(settings: ImportFbxTool): Promise<ToolReply> {
    return this.session.tool("import_fbx", settings);
  }

  /** One-click multi-platform Asset Delivery Pipeline: validates the scene and atomically produces validated .glb, 64-byte-aligned .usdz, meter-scale .obj, a 2x2 multiview contact sheet PNG preview, and a SHA-256 checksummed delivery-manifest.json. */
  deliverAssetPackage(settings: DeliverAssetPackageTool): Promise<ToolReply> {
    return this.session.tool("deliver_asset_package", settings);
  }

  /** Add a closed box with rounded edges and a UV map. */
  objectAddRoundedBox(settings: ObjectAddRoundedBoxTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_rounded_box", settings);
  }

  /** Add a watertight, manifold parametric mechanical spur gear (with optional center shaft bore) oriented around the +Y axis. */
  objectAddGear(settings: ObjectAddGearTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_gear", settings);
  }

  /** Add a parametric 3D helical spring/coil mesh swept with parallel-transport framing and capped ends. */
  objectAddHelix(settings: ObjectAddHelixTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_helix", settings);
  }

  /** Set up a photo studio in one undo step. Product styles frame the visible scene. Portrait styles require a head mesh and two eye targets, frame its hair and focus an 85 mm f/5.6 camera on the nearer eye at 1600 by 2000. */
  studioStageScene(settings: StudioStageSceneTool = {}): Promise<ToolReply> {
    return this.session.tool("studio_stage_scene", settings);
  }

  /** One-click 360° seamless looping turntable animation generator: creates an auto-framed orbital 50mm camera clip or object spin clip ready for MP4/HEVC/ProRes export. */
  animationCreateTurntable(settings: AnimationCreateTurntableTool = {}): Promise<ToolReply> {
    return this.session.tool("animation_create_turntable", settings);
  }

  /** One-click Smart UV Auto-Seam, LSCM Unwrap, Texel Density Equalizer, and Island Packer: automatically detects dihedral angle seams, unwraps all islands, cuts further wherever a piece would fold over itself so that no faces overlap, normalizes texel density, and packs with clean pixel padding. */
  uvSmartUnwrap(settings: UVSmartUnwrapTool): Promise<ToolReply> {
    return this.session.tool("uv_smart_unwrap", settings);
  }

  /** Add a classical fluted architectural column (square plinth + molded base + sinusoidally fluted shaft with entasis + square abacus capital) resting on Y = 0. */
  objectAddFlutedColumn(settings: ObjectAddFlutedColumnTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_fluted_column", settings);
  }

  /** Add an architectural helical spiral staircase (central structural column + radial treads + outer balusters and swept spiral handrail) resting on Y = 0. */
  objectAddSpiralStaircase(settings: ObjectAddSpiralStaircaseTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_spiral_staircase", settings);
  }

  /** Add a deterministic branching 3D courtyard tree (material slot 0 = bark trunk & limbs, material slot 1 = organic foliage canopy clusters) resting on Y = 0. */
  objectAddProceduralTree(settings: ObjectAddProceduralTreeTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_procedural_tree", settings);
  }

  /** Add a deterministic multi-biome procedural 3D landscape mesh (slot 0 = valley meadow, slot 1 = cliff rock, slot 2 = summit snow) with optional diorama base skirt. */
  objectAddTerrain(settings: ObjectAddTerrainTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_terrain", settings);
  }

  /** One-click Articulated IK Character / Studio Robot Rig: atomically creates a sculpted 3-slot PBR character mesh, 15-joint hierarchical SkeletonResource, Dual-Quaternion automatic skin binding, 2-Bone Analytic IK pose constraints, and idle animation clip. */
  rigAddArticulatedCharacter(settings: RigAddArticulatedCharacterTool = {}): Promise<ToolReply> {
    return this.session.tool("rig_add_articulated_character", settings);
  }

  /** Precision multi-object alignment and distribution using evaluated world bounding boxes (groundOnY0, alignCenterX, alignCenterZ, distributeX, distributeZ, stackY) in one atomic undoable transaction. */
  sceneAlignAndDistribute(settings: SceneAlignAndDistributeTool): Promise<ToolReply> {
    return this.session.tool("scene_align_and_distribute", settings);
  }

  /** Point a camera at chosen objects, or all visible meshes, so that everything is inside the picture. Returns the focusDistance for depth of field. */
  cameraFrameSubject(settings: CameraFrameSubjectTool = {}): Promise<ToolReply> {
    return this.session.tool("camera_frame_subject", settings);
  }

  /** Export evaluated visible scene geometry to a Binary or ASCII .stl file for 3D printing slicers (default unitScale = 1000.0 for millimeters). */
  exportStl(settings: ExportStlTool): Promise<ToolReply> {
    return this.session.tool("export_stl", settings);
  }

  /** Import a Binary or ASCII .stl file (auto-detected) with spatial vertex welding into a clean manifold mesh object. */
  importStl(settings: ImportStlTool): Promise<ToolReply> {
    return this.session.tool("import_stl", settings);
  }

  /** One-click 3D-Printing Readiness Validator: checks every visible mesh for watertightness, non-manifold/open boundary edges, build-plate fit in mm, exact volume in cm³, and estimated PLA filament weight in grams. */
  scenePrintPrepCheck(settings: ScenePrintPrepCheckTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_print_prep_check", settings);
  }

  /** Configure physically-based analytical exponential height fog and atmospheric haze shared identically across both Real-Time Metal and Hardware Metal Path Tracer 2.0. */
  configureAtmosphere(settings: ConfigureAtmosphereTool = {}): Promise<ToolReply> {
    return this.session.tool("configure_atmosphere", settings);
  }

  /** Add a watertight, razor-faceted Round Brilliant Diamond or Emerald Step-Cut Gemstone engineered for physical dielectric Path Tracing (IOR 1.77–2.42). */
  objectAddGemstone(settings: ObjectAddGemstoneTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_gemstone", settings);
  }

  /** Add a watertight classical semicircular or pointed Gothic stone archway resting cleanly on Y = 0. */
  objectAddArchway(settings: ObjectAddArchwayTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_archway", settings);
  }

  /** Add a watertight icosahedral Geodesic Sphere or thin-walled crystal Geodesic Hemisphere Cloche Dome resting on Y = 0. */
  objectAddGeodesicDome(settings: ObjectAddGeodesicDomeTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_geodesic_dome", settings);
  }

  /** Add a watertight Venetian arched stone footbridge with curved deck arch, open canal soffit, and twin stone parapets resting on Y = 0. */
  objectAddArchedBridge(settings: ObjectAddArchedBridgeTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_arched_bridge", settings);
  }

  /** Add a watertight, smooth-shaded double-ended Venetian Gondola boat hull with gracefully swept prow and stern sheer. */
  objectAddBoatHull(settings: ObjectAddBoatHullTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_boat_hull", settings);
  }

  /** Add a watertight ornate Venetian canal streetlamp post resting on Y = 0 with two material slots (slot 0 = wrought iron shaft/arm/cap, slot 1 = glowing hexagonal lantern glass). */
  objectAddLanternPost(settings: ObjectAddLanternPostTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_lantern_post", settings);
  }

  /** Add a watertight thin-walled crystal wine goblet resting on Y = 0 with hollow interior bowl engineered for physical dielectric Path Tracing. */
  objectAddWineGlass(settings: ObjectAddWineGlassTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_wine_glass", settings);
  }

  /** Add a watertight Mid-Century Modern lounge chair resting on Y = 0 with splayed tapered wood legs, sculpted armrests (slot 0), and contoured upholstery cushions (slot 1). */
  objectAddMidcenturyChair(settings: ObjectAddMidcenturyChairTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_midcentury_chair", settings);
  }

  /** Add a watertight designer spun-metal dome pendant light fixture with ceiling canopy, suspension rod, thin-walled dome shade (slot 0), and glowing Edison bulb (slot 1). */
  objectAddPendantLamp(settings: ObjectAddPendantLampTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_pendant_lamp", settings);
  }

  /** Deterministically scatter linked instances of a source mesh object over a rectangular or circular footprint (or the top surface of a target surface object) in a single atomic undoable batch transaction. */
  sceneScatterObjects(settings: SceneScatterObjectsTool): Promise<ToolReply> {
    return this.session.tool("scene_scatter_objects", settings);
  }

  /** Atomically replace every material slot reference to `fromMaterial` with `toMaterial` across all mesh objects in the scene in one undoable batch transaction. */
  sceneBatchMaterialReplace(settings: SceneBatchMaterialReplaceTool): Promise<ToolReply> {
    return this.session.tool("scene_batch_material_replace", settings);
  }

  /** Add a watertight, 3D-printable turned Staunton chess piece (king, queen, rook, bishop, knight, or pawn) resting cleanly on Y = 0. */
  objectAddChessPiece(settings: ObjectAddChessPieceTool): Promise<ToolReply> {
    return this.session.tool("object_add_chess_piece", settings);
  }

  /** Add a complete inlaid 8×8 luxury chessboard and all 32 instanced Staunton chess pieces in a single atomic undoable transaction. */
  sceneAddChessSet(settings: SceneAddChessSetTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_add_chess_set", settings);
  }

  /** Add a watertight Steinway-style Concert Grand Piano resting on Y = 0 with S-curved bentwood rim, open angled lid, brass prop stick, cast-gold acoustic harp, 5-octave ivory/ebony keyboard, fluted legs with brass casters, and 3-pedal lyre (slot 0 = lacquer body, slot 1 = cast gold harp & brass, slot 2 = ivory keys). */
  objectAddGrandPiano(settings: ObjectAddGrandPianoTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_grand_piano", settings);
  }

  /** Add a watertight tufted concert piano bench resting on Y = 0 with 4 tapered legs (slot 0 = wood frame, slot 1 = leather seat cushion). */
  objectAddPianoBench(settings: ObjectAddPianoBenchTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_piano_bench", settings);
  }

  /** Add a watertight striped coastal lighthouse tower resting on Y = 0 with cantilevered gallery deck, glowing Fresnel lantern room, and cupola spire (slot 0 = white masonry, slot 1 = crimson stripes & cupola, slot 2 = glowing beacon glass). */
  objectAddLighthouse(settings: ObjectAddLighthouseTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_lighthouse", settings);
  }

  /** Add a watertight rugged basalt coastal sea-cliff island with a flat lighthouse summit plateau at Y = height and base at Y = 0. */
  objectAddCliffIsland(settings: ObjectAddCliffIslandTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_cliff_island", settings);
  }

  /** Add a watertight 2-slot Classical Tiered Courtyard Fountain resting on Y = 0 (slot 0 = carved stone basin, baluster stem, tiered bowls & finial; slot 1 = still water pools & rising plume). */
  objectAddFountain(settings: ObjectAddFountainTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_fountain", settings);
  }

  /** Add a watertight 2-slot Neoclassical Botanical Planter Urn resting on Y = 0 (slot 0 = sculpted vessel & rolled lip; slot 1 = rich potting soil mound). */
  objectAddPlanter(settings: ObjectAddPlanterTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_planter", settings);
  }

  /** Add a watertight 2-slot curved swept-eave Japanese Pagoda Roof (`Irimoya` upturned corners + ridge beam & finials) resting on Y = 0 (slot 0 = roof tiles & ridge, slot 1 = timber soffit underside). */
  objectAddPagodaRoof(settings: ObjectAddPagodaRoofTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_pagoda_roof", settings);
  }

  /** Add a watertight 2-slot Traditional Japanese Shinto Torii Gate resting on Y = 0 with inward-leaning pillars, curved upturned kasagi lintel, tie-beam, plaque & granite bases (slot 0 = vermilion lacquer, slot 1 = obsidian cap & granite bases). */
  objectAddToriiGate(settings: ObjectAddToriiGateTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_torii_gate", settings);
  }

  /** Add a watertight 2-slot Artisanal Ceramic / Jade Teapot resting on Y = 0 with bulbous body, S-curved spout, arched handle (slot 0), and domed lid with pearl finial knob (slot 1). */
  objectAddCeramicTeapot(settings: ObjectAddCeramicTeapotTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_ceramic_teapot", settings);
  }

  /** Add a watertight 3-slot Sculpted Melted-Top Pillar Candle resting on Y = 0 (slot 0 = beeswax body, slot 1 = braided wick, slot 2 = teardrop glowing candle flame). */
  objectAddPillarCandle(settings: ObjectAddPillarCandleTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_pillar_candle", settings);
  }

  /** Add a watertight 4-slot Concept Electric Hypercar Coupe body aligned along +Z (slot 0 = clearcoat bodywork & GT wing, slot 1 = panoramic cockpit glass canopy, slot 2 = emissive front & rear LED lightbar blades, slot 3 = carbon-fiber aero splitter, skirts & diffuser). */
  objectAddConceptSupercar(settings: ObjectAddConceptSupercarTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_concept_supercar", settings);
  }

  /** Add a watertight 3-slot Forged Performance Alloy Wheel & Tire resting on Y = 0 with axle along X (slot 0 = performance rubber tire, slot 1 = forged split-spoke alloy rim & hub, slot 2 = ventilated brake rotor & caliper). */
  objectAddAlloyWheel(settings: ObjectAddAlloyWheelTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_alloy_wheel", settings);
  }

  /** Add a watertight 2-slot Medieval Cylindrical Castle Keep / Turret Tower resting on Y = 0 (slot 0 = battered masonry shaft, corbel collar & crenelated merlons; slot 1 = steep conical slate roof & finial). */
  objectAddCastleTower(settings: ObjectAddCastleTowerTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_castle_tower", settings);
  }

  /** Add a watertight Crenelated Stone Castle Curtain Wall Segment resting on Y = 0 aligned along X with battered foundation plinth, corbel cornice, and dual rows of merlons. */
  objectAddBattlementWall(settings: ObjectAddBattlementWallTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_battlement_wall", settings);
  }

  /** Add a watertight 3-slot Leica-style Classic Rangefinder Camera Body resting on Y = 0 facing +Z (slot 0 = machined titanium/chrome top & base plates, dials & lens mount; slot 1 = textured vulcanite/carbon-fiber body grip; slot 2 = optical viewfinder glass windows). */
  objectAddVintageCamera(settings: ObjectAddVintageCameraTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_vintage_camera", settings);
  }

  /** Add a watertight 3-slot Multi-Ring Prime Cinema Camera Lens Barrel resting vertically on Y = 0 (rotate X +90° to mount horizontally onto a camera facing +Z; slot 0 = anodized black barrel & focus rings; slot 1 = machined chrome/brass bayonet & accent collar; slot 2 = curved multi-coated front optical glass element). */
  objectAddCameraLens(settings: ObjectAddCameraLensTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_camera_lens", settings);
  }

  /** Add a watertight 3-slot Stradivarius-style Classical Concert Violin standing upright on Y = 0 facing +Z (slot 0 = flamed amber arched soundbox, neck & spiral scroll; slot 1 = African ebony fingerboard, chinrest, tailpiece, pegs & F-holes; slot 2 = carved bridge, 4 taut metallic strings & fine-tuner bar). */
  objectAddViolin(settings: ObjectAddViolinTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_violin", settings);
  }

  /** Add a watertight 2-slot Pernambuco Concert Violin Bow resting along +Y (slot 0 = cambered wood stick, swan-head tip & frog; slot 1 = taut horsehair ribbon, silver thumb winding & pearl adjuster). */
  objectAddViolinBow(settings: ObjectAddViolinBowTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_violin_bow", settings);
  }

  /** Add a watertight 3-slot Luxury Sailing Yacht resting on waterline Y = 0 facing +Z (slot 0 = sculpted hull & cabin coachroof; slot 1 = carbon mast, boom, spreaders & rigging; slot 2 = billowing aerodynamic 3D mainsail & jib headsail). */
  objectAddSailingYacht(settings: ObjectAddSailingYachtTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_sailing_yacht", settings);
  }

  /** Add a watertight 2-slot Weathered Timber Harbor Pier / Jetty resting on pilings with deck at Y = deckHeight (slot 0 = planked timber deck, stringer beams & pilings; slot 1 = cast-iron mooring bollards & piling caps). */
  objectAddHarborPier(settings: ObjectAddHarborPierTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_harbor_pier", settings);
  }

  /** Inspect the entire active scene in milliseconds for rendering, lighting, material, camera, scale, and geometry health issues, returning actionable recommendations for AI agents and studio artists. */
  sceneHealthAudit(): Promise<ToolReply> {
    return this.session.tool("scene_health_audit");
  }

  /** One-click bounds-calibrated 3-point cinema lighting director: measures visible scene bounds and atomically places mathematically scaled Key, Rim, and Fill Rect Area Lights + matching HDRI dome & AgX/Anamorphic Post-FX. */
  sceneAutoLight(settings: SceneAutoLightTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_auto_light", settings);
  }

  /** Add a watertight 3-slot Stepped Art-Deco Skyscraper resting on Y = 0 (slot 0 = stepped limestone/granite tiers & corner piers; slot 1 = glowing vertical Art-Deco window strips; slot 2 = brushed chrome/gold sunburst crown & soaring needle spire). */
  objectAddArtDecoSkyscraper(settings: ObjectAddArtDecoSkyscraperTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_art_deco_skyscraper", settings);
  }

  /** Add a watertight 3-slot 1930s Art-Deco Chrome Streamliner Rocket Ship standing upright on 3 swept tail fins resting on Y = 0 (slot 0 = sculpted ogive fuselage & 3 swept delta fins; slot 1 = brass/crimson racing bands, nose spire, porthole bezel & nozzle bell; slot 2 = glowing porthole glass & plasma thruster core). */
  objectAddRetroRocket(settings: ObjectAddRetroRocketTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_retro_rocket", settings);
  }

  /** Add a watertight 3-slot 19th-Century 4-6-0 Express Steam Locomotive resting on rail top Y = 0 facing +Z (slot 0 = iron boiler, chimney stack, cab & cowcatcher; slot 1 = brass bands, steam domes, coupling rods & 10 wheels; slot 2 = glowing golden headlamp & firebox cab windows). */
  objectAddSteamLocomotive(settings: ObjectAddSteamLocomotiveTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_steam_locomotive", settings);
  }

  /** Add a watertight 2-slot Multi-Arch Alpine Stone Railway Viaduct resting on Y = 0 aligned along X (slot 0 = battered masonry piers, semicircular arches & parapet; slot 1 = twin steel railway rails & timber sleepers atop Y = height). */
  objectAddStoneViaduct(settings: ObjectAddStoneViaductTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_stone_viaduct", settings);
  }

  /** Add a watertight 2-slot Monumental Stepped Pyramid resting on Y = 0 (slot 0 = terraced limestone masonry courses & front ceremonial stairway; slot 1 = gleaming 24k gold pyramidion capstone & gilded sanctuary lintel). */
  objectAddPyramid(settings: ObjectAddPyramidTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_pyramid", settings);
  }

  /** Add a watertight 2-slot Classical Egyptian / Roman Monolithic Tapered Obelisk resting on Y = 0 (slot 0 = stepped granite pedestal & tapered monolithic shaft; slot 1 = 24k gold pyramidion apex cap & gilded relief collar). */
  objectAddObelisk(settings: ObjectAddObeliskTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_obelisk", settings);
  }

  /** Add a watertight 3-slot Montgolfier / Cappadocia Grand Hot-Air Balloon resting on gondola base Y = 0 (slot 0 = 16-gore scalloped silk envelope engineered for backlit SSS; slot 1 = woven wicker basket, cables, burner ring & equatorial trim band; slot 2 = blazing propane burner flame). */
  objectAddHotAirBalloon(settings: ObjectAddHotAirBalloonTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_hot_air_balloon", settings);
  }

  /** Add a watertight 3-slot Versailles Grand Ballroom Crystal & Brass Chandelier with finial at Y = 0 and ceiling canopy at Y = height (slot 0 = gilt-brass baluster column & curved candle arms; slot 1 = faceted crystal prism drops & finial; slot 2 = warm taper candle flames). */
  objectAddChandelier(settings: ObjectAddChandelierTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_chandelier", settings);
  }

  /** Add a watertight 3-slot Versailles / Victorian Grand Library Bookshelf resting on Y = 0, facing +Z (slot 0 = carved walnut cabinet frame, fluted pilasters, plinth, shelves & overhanging crown cornice; slot 1 = varied leather-bound book volumes; slot 2 = gilded brass rolling library ladder, rail & bookends). */
  objectAddBookshelf(settings: ObjectAddBookshelfTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_bookshelf", settings);
  }

  /** Add a watertight 3-slot Carved Carrara Marble Palace Fireplace & Blazing Hearth resting on Y = 0, facing +Z (slot 0 = marble hearth slab, fluted Ionic jambs, keystone lintel, mantelshelf & overmantel frame; slot 1 = cast-iron fireback, forged grate, finial andirons & firewood logs; slot 2 = glowing ember bed & sculpted fire tongues). */
  objectAddFireplace(settings: ObjectAddFireplaceTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_fireplace", settings);
  }

  /** Add a watertight 3-slot Deep-Sea Research Submersible (Alvin / Nautilus style) resting on landing skids at Y = 0, facing +Z (slot 0 = riveted pressure-hull sphere, aft hydro nacelle, propeller, conning tower, diving planes, skids & articulated robotic claw arms; slot 1 = hemispherical acrylic viewport dome & flank portholes; slot 2 = dual bow halogen floodlights & warm cabin console glow). */
  objectAddSubmersible(settings: ObjectAddSubmersibleTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_submersible", settings);
  }

  /** Add a watertight 2-slot Sculptural Staghorn Coral Reef & Bioluminescent Anemone Cluster resting on Y = 0 (slot 0 = porous reef mound & organically bifurcating staghorn coral branches; slot 1 = glowing bioluminescent sea-anemone & tube-coral polyps). */
  objectAddCoralReef(settings: ObjectAddCoralReefTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_coral_reef", settings);
  }

  /** Add a watertight 3-slot Master-Forged Japanese Katana resting on a two-tier lacquered Kake display stand at Y = 0 (slot 0 = curved shinogi-zukuri blade with razor kissaki tip engineered for V5.3 `damascusSteel`; slot 1 = gilt-bronze tsuba handguard, habaki collar & wrapped hilt fittings; slot 2 = glossy black-lacquered katana-kake stand & resting curved saya scabbard). */
  objectAddKatana(settings: ObjectAddKatanaTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_katana", settings);
  }

  /** Add a watertight 3-slot Renaissance Brass Armillary & Library Terrestrial Globe resting on Y = 0 (slot 0 = turned walnut tripod pedestal, baluster column & horizontal zodiac horizon ring; slot 1 = graduated brass meridian arc, polar axis rod & compass medallion; slot 2 = 23.5° tilted terrestrial globe sphere). */
  objectAddAntiqueGlobe(settings: ObjectAddAntiqueGlobeTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_antique_globe", settings);
  }

  /** One-click hardware ray-traced 360° turntable MP4 export (zero keyframe setup required): automatically measures scene bounds, orbits a camera 360° around the hero, ray-traces every frame on Apple Silicon Metal with cached BLASes, and encodes an atomic H.264/HEVC MP4. */
  renderTurntableMp4(settings: RenderTurntableMp4Tool): Promise<ToolReply> {
    return this.session.tool("render_turntable_mp4", settings);
  }

  /** One-click intelligent scene material palette & cinema color-grade harmonizer: atomically harmonizes scene material albedos, roughness coherence, and matching Cinema Color Look LUT in a single undoable transaction. */
  scenePaletteHarmonize(settings: ScenePaletteHarmonizeTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_palette_harmonize", settings);
  }

  /** Add a watertight 3-slot Deep-Space Telecommunications & Science Satellite with thruster base at Y = 0 (slot 0 = octagonal gold-Kapton MLI bus, parabolic high-gain dish & solar yokes; slot 1 = twin giant articulated photovoltaic solar array wings engineered for V5.4 `circuitTrace`; slot 2 = star-tracker optical lens, RF feed & telemetry beacon). */
  objectAddSatellite(settings: ObjectAddSatelliteTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_satellite", settings);
  }

  /** Add a watertight 3-slot Apollo / Artemis Lunar Exploration Rover resting on 4 wide lunar wire-mesh wheels at Y = 0, facing +Z (slot 0 = tubular titanium chassis, twin crew seats, gold-foil battery bay, steering console & deployed umbrella high-gain dish; slot 1 = 4 wide lunar mesh wheels; slot 2 = twin LED floodlights, stereo nav-cam lenses & glowing telemetry console). */
  objectAddLunarRover(settings: ObjectAddLunarRoverTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_lunar_rover", settings);
  }

  /** Add a watertight 3-slot Big Ben / Gothic Grand Clock Tower resting on Y = 0 (slot 0 = buttressed masonry shaft, clock gallery, belfry & pyramidal spire engineered for `brick`/`scales`; slot 1 = 4 gilded-bronze circular clock bezels, 12 hour markers, 10:10 clock hands & spire finial; slot 2 = 4 luminous backlit opal clock dials). */
  objectAddClockTower(settings: ObjectAddClockTowerTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_clock_tower", settings);
  }

  /** Add a watertight 3-slot 1920s Heritage Electric Streetcar / Tram resting on steel rail wheels at Y = 0, facing +Z (slot 0 = painted lower body apron, clerestory roof, cowcatcher & bogie rail wheels; slot 1 = teak window mullions, brass grab rails & trolley pantograph pole; slot 2 = warm vintage Edison cabin windows & blazing cyclops headlamps). */
  objectAddStreetcar(settings: ObjectAddStreetcarTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_streetcar", settings);
  }

  /** Add a watertight 3-slot 1920s Barnstormer / Aerobatic Biplane resting on landing wheels at Y = 0, facing +Z (slot 0 = sculpted tapered fuselage, twin stacked wings, tail fin & stabilizer; slot 1 = brushed-aluminum radial engine cowling, 7 radial cylinders, 2-blade propeller, interplane struts & tires; slot 2 = wingtip navigation beacons & cockpit gauge glow). */
  objectAddBiplane(settings: ObjectAddBiplaneTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_biplane", settings);
  }

  /** Add a watertight 3-slot Art-Nouveau Louis Comfort Tiffany Leaded Stained-Glass Table Lamp resting on Y = 0 (slot 0 = cast antique bronze lily-pad base, fluted stem, top crown finial & pull chains; slot 1 = scalloped domed stained-glass shade engineered for V5.2 `stainedGlass`; slot 2 = warm glowing Edison filament bulb core). */
  objectAddTiffanyLamp(settings: ObjectAddTiffanyLampTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_tiffany_lamp", settings);
  }

  /** Add a watertight 3-slot Gilded Lyon & Healy Concert Grand Harp resting on lion-paw feet at Y = 0 (slot 0 = fluted classical pillar column, baroque scroll crown, S-curved harmonic neck arch, base pedestal & 7 pedals; slot 1 = tapered acoustic spruce soundboard body; slot 2 = 24 taut shimmering gold concert harp strings). */
  objectAddConcertHarp(settings: ObjectAddConcertHarpTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_concert_harp", settings);
  }

  /** Add a watertight 3-slot Grand Astronomical Observatory Rotunda & Split-Slit Telescope Dome resting on Y = 0, facing +Z (slot 0 = circular neoclassical masonry drum, pilasters, cornice & portico; slot 1 = ribbed copper/bronze hemispherical observatory dome & shutter track arch ribs; slot 2 = tilted brass equatorial refracting telescope emerging through the dome slit). */
  objectAddObservatoryDome(settings: ObjectAddObservatoryDomeTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_observatory_dome", settings);
  }

  /** Atomically create a bounds-calibrated 5-angle studio camera rig (OrbitFront, OrbitThreeQuarter, OrbitProfile, OrbitRear, OrbitTop) aimed precisely at the visible scene center, activating the hero three-quarter camera. */
  cameraCreateOrbitRing(settings: CameraCreateOrbitRingTool = {}): Promise<ToolReply> {
    return this.session.tool("camera_create_orbit_ring", settings);
  }

  /** One-click client-ready showcase delivery bundle: atomically writes native .macpoly source, Apple Quick Look .usdz, Khronos .glb, Hardware Metal Path-Traced Beauty .png, and bundle-manifest.json with SHA-256 checksums into a target directory. */
  sceneExportShowcaseBundle(settings: SceneExportShowcaseBundleTool): Promise<ToolReply> {
    return this.session.tool("scene_export_showcase_bundle", settings);
  }

  /** Add a watertight 3-slot Victorian Steampunk Dirigible Airship resting with gondola keel on Y = 0, nose facing +Z (slot 0 = fluted rigid envelope hull, 4 tail stabilizer fins & passenger gondola; slot 1 = brass nose cone, girth bands, cupola, diagonal suspension struts & twin rear engine nacelles with 4-blade brass propellers; slot 2 = glowing cabin portholes, bow searchlight & stern beacon). */
  objectAddAirship(settings: ObjectAddAirshipTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_airship", settings);
  }

  /** Add a watertight 3-slot 3-Masted Renaissance Treasure Galleon resting on Y = 0, bow facing +Z (slot 0 = flared timber hull, tiered stern castle, bowsprit, 3 tapered masts, crow's nests & yardarms; slot 1 = 6 billowing curved square-rigged canvas sails & spritsail; slot 2 = gilded bow figurehead, stern gallery trim, captain's lantern & masthead pennants). */
  objectAddGalleon(settings: ObjectAddGalleonTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_galleon", settings);
  }

  /** Add a watertight 3-slot Grand Cathedral Pipe Organ resting on Y = 0, facing +Z (slot 0 = carved Gothic oak casework, twin flanking pedal pipe towers with pinnacle spires, central crowned prospect bay & organist bench; slot 1 = 35 graduated gleaming cylindrical organ pipes with conical feet across 5 symmetrical cathedral bays; slot 2 = 3-manual tiered ivory/ebony keyboards, draw-knob stop jambs, gilded finials & music desk). */
  objectAddPipeOrgan(settings: ObjectAddPipeOrganTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_pipe_organ", settings);
  }

  /** Add a watertight 3-slot Monumental Gothic Tracery Rose Window resting on Y = 0, facing +Z (slot 0 = deep molded ashlar stone wheel frame, concentric tracery rings & 12 radiating mullions; slot 1 = gilded inner filigree collar & 12 outer rosette medallions; slot 2 = watertight solid stained-glass disc that casts colored stained-glass caustic shadows in Path Tracer 2.0 when given a transmissive stainedGlass material). */
  objectAddRoseWindow(settings: ObjectAddRoseWindowTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_rose_window", settings);
  }

  /** Set mesh objects on the ground, so that nothing floats or sinks in. One undo step. */
  sceneAutoPlaceOnGround(settings: SceneAutoPlaceOnGroundTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_auto_place_on_ground", settings);
  }

  /** Render a 2×2 Hardware Metal Path-Traced 4-angle Studio Contact Sheet (Front, Three-Quarter, Profile, Elevated) composed into one crisp PNG, with optional file save and inline base64 preview. */
  renderPathtracedContactSheet(settings: RenderPathtracedContactSheetTool = {}): Promise<ToolReply> {
    return this.session.tool("render_pathtraced_contact_sheet", settings);
  }

  /** Add a watertight 3-slot Belle-Époque / Alhambra Octagonal Pavilion Gazebo resting on Y = 0 (slot 0 = two-tier stepped octagonal stone dais, column plinths & 6 carved parapet balustrades with open ±Z entrances; slot 1 = 8 slender pavilion columns, octagonal frieze, arched scroll ribs & spire finial; slot 2 = curved ribbed cupola dome roof). */
  objectAddGazebo(settings: ObjectAddGazeboTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_gazebo", settings);
  }

  /** Add a watertight 3-slot Imperial Japanese Moon-Arch Timber Footbridge (Taiko-bashi) resting on Y = 0, spanning along X (slot 0 = curved planked wooden arch deck, underside stringers & bank abutments; slot 1 = sweeping lacquered curved handrails & 14 carved balustrade posts; slot 2 = 14 gilded bronze Giboshi onion finials & center crest medallions). */
  objectAddPagodaBridge(settings: ObjectAddPagodaBridgeTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_pagoda_bridge", settings);
  }

  /** Atomically generate a seamless curved L-cove photography cyclorama studio backdrop resting on Y = 0 (sized automatically to existing scene bounds or explicit dimensions) with a clean studio material. */
  sceneCreateStudioBackdrop(settings: SceneCreateStudioBackdropTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_create_studio_backdrop", settings);
  }

  /** Intelligent Material & PBR Quality Audit: inspects every material in the document, reporting PBR parameters, procedural shader counts, transmissive/SSS/emissive counts, unused materials, and actionable studio warnings. */
  sceneAuditMaterials(): Promise<ToolReply> {
    return this.session.tool("scene_audit_materials");
  }

  /** Add a watertight 3-slot Chichen Itza El Castillo Mesoamerican Stepped Temple Pyramid resting on Y = 0 (slot 0 = tapered limestone pyramid terraces, 4 cardinal monumental staircases & upper sanctuary temple walls; slot 1 = carved balustrade ramp parapets, 8 feathered-serpent Kukulkan head pedestals & stepped temple roof comb; slot 2 = blazing ceremonial fire inside the upper temple doorway & 4 corner terrace braziers). */
  objectAddMayanPyramid(settings: ObjectAddMayanPyramidTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_mayan_pyramid", settings);
  }

  /** Add a watertight 3-slot 1910s Victor Talking Machine Brass-Horn Phonograph / Gramophone resting on Y = 0, horn facing +Z (slot 0 = molded stepped mahogany plinth cabinet & pilasters; slot 1 = sweeping 12-petal fluted morning-glory double-walled curved brass acoustic horn, goose-neck tone arm, soundbox & winding crank; slot 2 = 78-RPM dark shellac vinyl record platter). */
  objectAddGramophone(settings: ObjectAddGramophoneTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_gramophone", settings);
  }

  /** Add a watertight 3-slot 1946 Wurlitzer 1015 Cathedral-Arch Bubbler Jukebox resting on Y = 0, facing +Z (slot 0 = walnut/mahogany cabinet & curved dome housing; slot 1 = Art-Deco chrome speaker grille ribs, waist trim & selector strip; slot 2 = glowing cathedral-arch neon bubbler pilasters & illuminated turntable showcase window). */
  objectAddJukebox(settings: ObjectAddJukeboxTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_jukebox", settings);
  }

  /** Add a watertight 3-slot 1950s Italian Chrome Lever Café Espresso Machine resting on Y = 0, facing +Z (slot 0 = stainless drip tray, mirror-chrome boiler dome, twin E61 brew groups, portafilter baskets & steam wand; slot 1 = polished brass dome finial crown, twin spring levers, gauge bezel & cup-warmer rail; slot 2 = turned bakelite/walnut lever grips, portafilter handles & ivory pressure dial). */
  objectAddEspressoMachine(settings: ObjectAddEspressoMachineTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_espresso_machine", settings);
  }

  /** Add a watertight 3-slot Akira / Blade-Runner Cyberpunk Anti-Gravity Hover-Bike resting with repulsor housings at Y = 0, nose facing +Z (slot 0 = swept twin-prong nose cowling, side intake pods & tail fairing; slot 1 = titanium chassis spine, saddle, handlebars & rear thruster nozzles; slot 2 = underside anti-grav repulsor rings, LED headlight blade, side light strips & plasma exhaust cores). */
  objectAddHoverBike(settings: ObjectAddHoverBikeTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_hover_bike", settings);
  }

  /** Add a watertight 3-slot Neo-Tokyo Cyberpunk Street Ramen & Neon Kiosk Stall resting on Y = 0, facing +Z (slot 0 = composite stall enclosure & serving counter; slot 1 = cantilevered corrugated metal rain awning, exhaust chimney & 3 chrome bar stools; slot 2 = glowing overhead neon street signs, counter LED lip & 4 hanging street lanterns). */
  objectAddCyberKiosk(settings: ObjectAddCyberKioskTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_cyber_kiosk", settings);
  }

  /** Atomically create an N-instance circular radial array of an existing object around a world pivot (sharing mesh data for zero memory bloat), ideal for colonnade rings, stone circles, pylons & ornamental crowns. */
  sceneDuplicateRadial(settings: SceneDuplicateRadialTool): Promise<ToolReply> {
    return this.session.tool("scene_duplicate_radial", settings);
  }

  /** Atomically duplicate an existing object mirrored symmetrically across the X, Y, or Z plane about an optional world pivot coordinate. */
  sceneMirrorObject(settings: SceneMirrorObjectTool): Promise<ToolReply> {
    return this.session.tool("scene_mirror_object", settings);
  }

  /** Add a watertight 3-slot Pressurized Martian Colony Geodesic Habitat Base resting on Y = 0 (slot 0 = ceramic thermal pressure dome & airlock; slot 1 = titanium foundation plinth, meridian ribs, hatch & roof telemetry comms dish; slot 2 = glowing panoramic observation bay windows & strobe beacons). */
  objectAddMarsHabitat(settings: ObjectAddMarsHabitatTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_mars_habitat", settings);
  }

  /** Add a watertight 3-slot Articulated Sci-Fi Heavy Bipedal Exo-Mech Walker planted on Y = 0, facing +Z (slot 0 = sloped armored command torso, shoulder weapon pods & leg armor plating; slot 1 = gunmetal titanium reverse-joint hydraulics, waist turret & twin barrels; slot 2 = glowing panoramic optic visor & rear thruster vents). */
  objectAddMechWalker(settings: ObjectAddMechWalkerTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_mech_walker", settings);
  }

  /** Atomically snap one or multiple objects' world translations onto a clean modular architectural grid spacing (e.g. 0.5m, 1.0m, 2.0m). */
  sceneAlignToGrid(settings: SceneAlignToGridTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_align_to_grid", settings);
  }

  /** Atomically add a bounds-calibrated 3-point cinema Key + Rim + Fill area-light rig targeted precisely around a named hero object (or whole scene) with style presets ('sciFi', 'warmHero', 'noir', 'martian'). */
  sceneCreateRimBackdropLights(settings: SceneCreateRimBackdropLightsTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_create_rim_backdrop_lights", settings);
  }

  /** Add a watertight 3-slot Norse Clinker-Built Dragon-Prow Viking Longship (Drakkar) resting at waterline Y = 0, facing +Z (slot 0 = tarred oak clinker hull, oars & mast; slot 1 = gilded bronze dragon crest, shield bosses & sail accent stripes; slot 2 = billowing striped square Viking sail & painted round shields). */
  objectAddVikingLongship(settings: ObjectAddVikingLongshipTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_viking_longship", settings);
  }

  /** Add a watertight 3-slot multi-tiered Norse Stave-Church / Viking Great Mead Hall resting on Y = 0, facing +Z (slot 0 = carved timber walls, stave columns & crossed dragon ridge finials; slot 1 = steep scalloped shingled roofs & stone foundation plinth; slot 2 = warm glowing hearth windows & portal doorway). */
  objectAddNordicHall(settings: ObjectAddNordicHallTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_nordic_hall", settings);
  }

  /** Atomically scatter N deterministic mesh-sharing instances of an existing object organically within an annular ring [innerRadius..outerRadius] around a world center with random yaw & scale variation. */
  sceneScatterCircle(settings: SceneScatterCircleTool): Promise<ToolReply> {
    return this.session.tool("scene_scatter_circle", settings);
  }

  /** Atomically create a smooth cinematic Cinema Push-In / Crane-In animation clip targeting a named hero object (or scene bounds) with cubic Hermite motion easing. */
  cameraCreateDollyZoomClip(settings: CameraCreateDollyZoomClipTool = {}): Promise<ToolReply> {
    return this.session.tool("camera_create_dolly_zoom_clip", settings);
  }

  /** Add a watertight 3-slot Monumental Renaissance Brass Celestial Astrolabe & Planetary Orrery resting on Y = 0 (slot 0 = stepped marble/Kintsugi pedestal plinth & ringed planet; slot 1 = 4 nested graduated brass ecliptic/meridian armillary rings, orbital arms & apex finial; slot 2 = radiant glowing solar core & luminous planetary orbs). */
  objectAddCelestialAstrolabe(settings: ObjectAddCelestialAstrolabeTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_celestial_astrolabe", settings);
  }

  /** Add a watertight 3-slot Ornate Belle-Époque / Parisian Grand Carousel Pavilion resting on Y = 0 (slot 0 = conical tent canopy, turntable deck & 8 prancing carousel steeds; slot 1 = gilded brass poles, cornice crown, central organ column & roof spire; slot 2 = 24 glowing carnival marquee bulbs & illuminated organ mirrors). */
  objectAddVictorianCarousel(settings: ObjectAddVictorianCarouselTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_victorian_carousel", settings);
  }

  /** Atomically update one or more material slots on an existing mesh object without rebuilding geometry. */
  sceneReplaceObjectMaterials(settings: SceneReplaceObjectMaterialsTool): Promise<ToolReply> {
    return this.session.tool("scene_replace_object_materials", settings);
  }

  /** Atomically generate a bounds-calibrated tiered museum exhibition pedestal directly beneath a named hero object and lift the hero object cleanly onto the top of the pedestal. */
  sceneCreateShowcasePedestal(settings: SceneCreateShowcasePedestalTool): Promise<ToolReply> {
    return this.session.tool("scene_create_showcase_pedestal", settings);
  }

  /** Add a watertight 3-slot Sun-Drenched Santorini / Amalfi Mediterranean Domed Villa resting on Y = 0, facing +Z (slot 0 = whitewashed Cycladic stucco walls, arches, colonnade & bell-gable; slot 1 = Aegean cobalt dome, sloped terracotta barrel-tile roof & shutters; slot 2 = warm glowing evening interior windows & doorway). */
  objectAddMediterraneanVilla(settings: ObjectAddMediterraneanVillaTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_mediterranean_villa", settings);
  }

  /** Add a watertight 3-slot Royal Gilded Baroque / Versailles Horse-Drawn State Coach resting on Y = 0, facing +Z (slot 0 = royal crimson/navy lacquered coach cabin & roof; slot 1 = 24k gilded spoked wheels, C-springs, axles, hitch shafts & roof crown; slot 2 = glowing arched cabin windows & twin brass side coach lanterns). */
  objectAddBaroqueCarriage(settings: ObjectAddBaroqueCarriageTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_baroque_carriage", settings);
  }

  /** Atomically generate a rows × columns architectural grid of mesh-sharing instances of an existing object (zero mesh memory duplication), ideal for colonnades, amphitheaters, lamp avenues & tiled facades. */
  sceneCloneObjectGrid(settings: SceneCloneObjectGridTool): Promise<ToolReply> {
    return this.session.tool("scene_clone_object_grid", settings);
  }

  /** Replaces the scene's sky, light and haze, and its tone mapping, film colors, glare and grain, with one ready mood ('mediterraneanSunset', 'cyberNoir', 'nordicForest', 'marsFrontier', 'palaceCandlelight', 'studioClean'). To finish the picture and keep the light, use composite_graph. */
  sceneApplyStudioLook(settings: SceneApplyStudioLookTool): Promise<ToolReply> {
    return this.session.tool("scene_apply_studio_look", settings);
  }

  /** Add a watertight 3-slot Monumental Sunken Greco-Atlantean Classical Tholos Temple & Glowing Crystal Trident Altar resting on Y = 0 (slot 0 = stepped marble stylobate, 10 perimeter columns & circular entablature; slot 1 = gilded bronze dome ribs, Doric capitals & towering trident; slot 2 = radiant glowing crystal relic & dome oculus). */
  objectAddAtlantisTemple(settings: ObjectAddAtlantisTempleTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_atlantis_temple", settings);
  }

  /** Add a watertight 3-slot Majestic Winged Sculpted Guardian Dragon Monument perched on a stepped octagonal plinth resting on Y = 0, facing +Z (slot 0 = fire-opal/jade/bronze sculpted dragon body, serpentine tail & outstretched spread wings; slot 1 = gilded horns, wing spars, dorsal spines & plinth trim; slot 2 = glowing dragon eyes & chest heart crystal). */
  objectAddGuardianDragon(settings: ObjectAddGuardianDragonTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_guardian_dragon", settings);
  }

  /** Return the complete catalog of MacPoly's built-in zero-texture infinite-resolution 3D procedural Metal PBR surface shaders (code, rawName, displayName, and whether self-illuminated). */
  materialListPatterns(): Promise<ToolReply> {
    return this.session.tool("material_list_patterns");
  }

  /** Atomically export the active scene simultaneously to BOTH Khronos glTF 2.0 (.glb) and Apple Quick Look / RealityKit (.usdz) inside a target directory with SHA-256 digests. */
  sceneExportGlbAndUsdz(settings: SceneExportGlbAndUsdzTool): Promise<ToolReply> {
    return this.session.tool("scene_export_glb_and_usdz", settings);
  }

  /** Add a watertight 3-slot 1950s Classic Café Racer Chrome Motorcycle resting on Y = 0, facing +Z (slot 0 = sculpted teardrop fuel tank, mudguard & quilted café saddle; slot 1 = mirror-chrome telescopic forks, finned V-twin engine, twin megaphone exhausts, handlebars & spoked wheels; slot 2 = glowing vintage round headlamp & tail lamp). */
  objectAddVintageMotorcycle(settings: ObjectAddVintageMotorcycleTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_vintage_motorcycle", settings);
  }

  /** Add a watertight 3-slot Cozy Carved-Timber Swiss Alpine Mountain Chalet resting on Y = 0, facing +Z (slot 0 = carved wide-plank timber upper story, wraparound balcony & ridge purlins; slot 1 = alpine stone masonry base, chimney & overhanging snow-mantled gable roof; slot 2 = warm glowing hearth mullioned windows). */
  objectAddSwissChalet(settings: ObjectAddSwissChaletTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_swiss_chalet", settings);
  }

  /** Atomically rescale an existing object uniformly so its world-space height (Y extent) matches an exact real-world target height in meters while keeping its base grounded cleanly. */
  sceneNormalizeScale(settings: SceneNormalizeScaleTool): Promise<ToolReply> {
    return this.session.tool("scene_normalize_scale", settings);
  }

  /** Atomically rename multiple objects in a single undoable transaction (great for organizing large procedural scenes and kitbashes). */
  sceneRenameObjectsBatch(settings: SceneRenameObjectsBatchTool): Promise<ToolReply> {
    return this.session.tool("scene_rename_objects_batch", settings);
  }

  /** Add a watertight 3-slot Monumental Mughal White-Marble Taj Mahal Mausoleum Pavilion resting on Y = 0 (slot 0 = elevated marble terrace, 4 flanking minarets, 4 corner chhatri cupolas & central bulbous onion dome; slot 1 = 24k gilded lotus finials & inlaid frieze trims; slot 2 = warm glowing recessed iwan archways). */
  objectAddTajMahal(settings: ObjectAddTajMahalTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_taj_mahal", settings);
  }

  /** Add a watertight 3-slot Iconic Art-Deco Twin-Tower Suspension Bridge span (Golden Gate style) along X, resting on Y = 0 (slot 0 = stepped Art-Deco steel portal towers, cross-braces & catenary main cables; slot 1 = piers, roadway deck & vertical suspender rods; slot 2 = glowing roadway deck beacons & tower aviation strobes). */
  objectAddSuspensionBridge(settings: ObjectAddSuspensionBridgeTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_suspension_bridge", settings);
  }

  /** Add a watertight 3-slot Ornate Imperial Ceremonial Archway Gate (Paifang) resting on Y = 0, facing +Z (slot 0 = vermilion columns, carved drum plinths & beams; slot 1 = triple upturned glazed-tile curved roofs & gilded brackets; slot 2 = 3 suspended glowing silk palace lanterns). */
  objectAddImperialGate(settings: ObjectAddImperialGateTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_imperial_gate", settings);
  }

  /** Add a watertight 3-slot Museum-Grade Imperial Coronation Crown resting on a tufted royal velvet cushion (Y = 0) (slot 0 = royal velvet cushion & inner cap; slot 1 = 24k sovereign gold circlet, fleur-de-lis spires, overarching arches & imperial cross; slot 2 = precious mounted jewels & crowning diamond orb). */
  objectAddRoyalCrown(settings: ObjectAddRoyalCrownTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_royal_crown", settings);
  }

  /** Return rich structured analytics for the active scene: object/mesh/material/light/camera/clip counts, total vertices, faces, estimated triangles, world bounding box, and procedural shader breakdown. */
  sceneSummaryStats(): Promise<ToolReply> {
    return this.session.tool("scene_summary_stats");
  }

  /** Atomically position & activate a cinema camera framed cleanly onto a single named hero object with computed shallow-DoF focusDistance. */
  sceneFocusCameraOnObject(settings: SceneFocusCameraOnObjectTool): Promise<ToolReply> {
    return this.session.tool("scene_focus_camera_on_object", settings);
  }

  /** Atomically generate a marble-rimmed rippled architectural reflecting pool (`waterRipples`) positioned cleanly in front of a named monument or at a given world center. */
  sceneCreateReflectionPool(settings: SceneCreateReflectionPoolTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_create_reflection_pool", settings);
  }

  /** MacPoly V7.0+ Grand Milestone Capability & Showcase Readiness Certificate: reports exact installed native MCP tool count, built-in 3D Metal shader count, procedural HDRI dome count, cinema LUT count, and active scene readiness diagnostics. */
  sceneV7GrandShowcaseAudit(): Promise<ToolReply> {
    return this.session.tool("scene_v7_grand_showcase_audit");
  }

  /** Create a tapered octagonal Dutch smock windmill with stone plinth, timber gallery stage, thatched cap, tailpole & 4 sweeping lattice wind-sails (3 material slots: 0=tower/thatch, 1=timber/sails, 2=canvas/stone trim). */
  objectAddDutchWindmill(settings: ObjectAddDutchWindmillTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_dutch_windmill", settings);
  }

  /** Create a tiered Art-Deco/fantasy illuminated cascading crystal fountain with octagonal stone basin, brass rims, 2 fluted bowls, water plume & 24 parabolic water arcs (3 material slots: 0=stone, 1=brass trim, 2=crystal water/glow). */
  objectAddCrystalFountain(settings: ObjectAddCrystalFountainTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_crystal_fountain", settings);
  }

  /** Duplicate a source scene object `count` times evenly spaced along a 3D line from `start` to `end` (or offset by `step` vector) with optional incremental Y yaw & scale — ideal for bridge lampposts, promenade lanterns, colonnades, or avenue trees. */
  sceneDuplicateAlongLine(settings: SceneDuplicateAlongLineTool): Promise<ToolReply> {
    return this.session.tool("scene_duplicate_along_line", settings);
  }

  /** Show or hide multiple objects at once by explicit names list or name prefix match in a single undoable transaction. */
  sceneBatchSetVisibility(settings: SceneBatchSetVisibilityTool): Promise<ToolReply> {
    return this.session.tool("scene_batch_set_visibility", settings);
  }

  /** Create a raised multi-row Dutch tulip flower bed with loamy garden soil border, arching emerald leaves, slender stems & cup-shaped tulip blooms (3 material slots: 0=soil/border, 1=stems/leaves, 2=tulip petals). */
  objectAddTulipBed(settings: ObjectAddTulipBedTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_tulip_bed", settings);
  }

  /** Create a monumental two-tier Roman Pont-du-Gard arched stone aqueduct with piers, voussoir arch rings, mid-cornice walkway & upper specus water channel (3 material slots: 0=carved sandstone, 1=keystones/cornice, 2=flowing water). */
  objectAddRomanAqueduct(settings: ObjectAddRomanAqueductTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_roman_aqueduct", settings);
  }

  /** Duplicate a source object symmetrically along BOTH sides of a central Z-axis promenade/boulevard (creating `pairs` left + right pairs with customizable spacing & mirror yaw) in a single atomic transaction. */
  sceneCreateBoulevard(settings: SceneCreateBoulevardTool): Promise<ToolReply> {
    return this.session.tool("scene_create_boulevard", settings);
  }

  /** Render the active camera in both Real-Time Metal Raster AND Hardware Ray-Traced Path Tracer 2.0 to an output directory, returning side-by-side PNG paths and wall-clock millisecond timings. */
  sceneCompareRenderModes(settings: SceneCompareRenderModesTool): Promise<ToolReply> {
    return this.session.tool("scene_compare_render_modes", settings);
  }

  /** Create an aerodynamic elevated maglev cyber monorail bullet train hovering above its twin-neon guideway track & support pylons (3 material slots: 0=aerospace hull/track, 1=panoramic glass, 2=neon maglev strips). */
  objectAddCyberMonorail(settings: ObjectAddCyberMonorailTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_cyber_monorail", settings);
  }

  /** Create a towering cyberpunk steel-truss communications pylon with cantilevered neon holographic billboard displays, vertical signage fins & summit aviation beacon (3 material slots: 0=dark truss steel, 1=holographic billboard screen, 2=neon trim/beacon). */
  objectAddHoloBillboardTower(settings: ObjectAddHoloBillboardTowerTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_holo_billboard_tower", settings);
  }

  /** Apply deterministic seeded organic micro-variation (position jitter, Y-axis yaw jitter, and uniform scale variation) to a list or name-prefix of objects in a single undoable batch. */
  sceneRandomizeTransforms(settings: SceneRandomizeTransformsTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_randomize_transforms", settings);
  }

  /** One-click procedural cyberpunk/metropolis city skyline generator: spawns `count` varied stepped megatowers with illuminated `neonRainStreaks` glass curtain facades & rooftop aviation beacons in a single atomic transaction. */
  sceneCreateNeonSkyline(settings: SceneCreateNeonSkylineTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_create_neon_skyline", settings);
  }

  /** Create an ornate Venetian Gothic Grand Canal palazzo facade with Istrian limestone plinth, 4-bay central marble loggia arcades, carved balustrade balcony, rooftop merlons & glowing salon windows (3 material slots: 0=fresco stucco, 1=marble arches/trim, 2=glowing windows). */
  objectAddVenetianPalazzo(settings: ObjectAddVenetianPalazzoTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_venetian_palazzo", settings);
  }

  /** Create a monumental Piazza San Marco Venetian brick bell tower (Campanile) with fluted brick pilasters, open 4-arch marble belfry loggia, bronze bell & pyramidal patinated-copper spire (3 material slots: 0=terracotta brick shaft, 1=marble belfry, 2=copper spire & bronze bell). */
  objectAddBellCampanile(settings: ObjectAddBellCampanileTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_bell_campanile", settings);
  }

  /** Place a list or name-prefix of objects cleanly shoulder-to-shoulder along the X or Z axis using their exact world bounding boxes with configurable `gap` spacing — eliminates overlaps automatically. */
  sceneAlignObjectsRow(settings: SceneAlignObjectsRowTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_align_objects_row", settings);
  }

  /** One-click Venetian/Amsterdam waterfront corridor builder: creates a shimmering rippled canal water plane, left & right carved stone quays, and striped wooden mooring posts in a single atomic transaction. */
  sceneCreateCanalCorridor(settings: SceneCreateCanalCorridorTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_create_canal_corridor", settings);
  }

  /** Create an iconic Parisian wrought-iron Eiffel Tower with 4 sweeping exponential lattice piers, grand arches, 2 champagne-lit observation decks, summit lighthouse crown & broadcast spire (3 material slots: 0=wrought iron lattice, 1=gilded arches/trim, 2=glowing champagne lights & beacon). */
  objectAddEiffelTower(settings: ObjectAddEiffelTowerTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_eiffel_tower", settings);
  }

  /** Create a monumental carved Stargate/astral ring portal atop a stepped ceremonial dais with 9 gilded chevron housings & a shimmering double-sided quantum aurora energy vortex disc (3 material slots: 0=carved portal ring & dais, 1=gilded chevron housings, 2=quantum aurora plasma vortex). */
  objectAddAstralPortal(settings: ObjectAddAstralPortalTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_astral_portal", settings);
  }

  /** Intelligent AI Cinematographer: computes the visible scene's exact world bounding box, places and activates a golden-ratio 3/4 establishing hero camera with calibrated focal length & focus distance, and enables Cinema AgX post-processing in one call. */
  sceneAutoComposeHeroShot(settings: SceneAutoComposeHeroShotTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_auto_compose_hero_shot", settings);
  }

  /** One-click Master Publisher: exports the active scene simultaneously to .macpoly, .glb, .usdz, .obj, and a hardware path-traced .png preview inside the specified output directory. */
  sceneExportAllFormats(settings: SceneExportAllFormatsTool): Promise<ToolReply> {
    return this.session.tool("scene_export_all_formats", settings);
  }

  /** Create an iconic Machu Picchu curved Torreon Temple of the Sun atop 3 stepped Inca terraces with solstice windows, trapezoidal portal, Intihuatana sundial & beaten 24k gold Inti sun disc (3 material slots: 0=Inca polygonal masonry, 1=terrace/altar stone, 2=beaten sun gold). */
  objectAddIncaSunTemple(settings: ObjectAddIncaSunTempleTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_inca_sun_temple", settings);
  }

  /** Create an authentic Andean/Himalayan catenary woven-fiber suspension footbridge with twin carved stone anchor towers, sagging handrail ropes, vertical suspenders & weathered timber deck slats (3 material slots: 0=stone towers, 1=timber planks, 2=braided suspension ropes). */
  objectAddRopeBridge(settings: ObjectAddRopeBridgeTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_rope_bridge", settings);
  }

  /** Parametric mountain/garden agricultural terrace builder: spawns `tiers` stacked retaining masonry terraces with emerald grass tops ascending smoothly along -Z in a single atomic transaction. */
  sceneCreateTerraceSteps(settings: SceneCreateTerraceStepsTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_create_terrace_steps", settings);
  }

  /** List the materials of the scene, or of one object, with their IDs, main values and the objects that use them. Also names materials that nothing uses. */
  sceneInspectMaterialUsage(settings: SceneInspectMaterialUsageTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_inspect_material_usage", settings);
  }

  /** Create the iconic Al-Khazneh Petra rose-red rock-cut Nabataean Treasury facade with 6 Corinthian columns, triangular pediment, broken upper pediment & circular tholos urn finial (3 material slots: 0=rose Petra sandstone, 1=carved frieze/capitals, 2=glowing sanctuary portal). */
  objectAddPetraTreasury(settings: ObjectAddPetraTreasuryTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_petra_treasury", settings);
  }

  /** Create a royal Silk-Road Bedouin oasis pavilion tent with scalloped tapestry canopy, carved cedar poles, brass finials & glowing hanging lantern (3 material slots: 0=woven tapestry canopy & carpet, 1=cedar poles & brass finials, 2=glowing hanging lantern). */
  objectAddCaravanTent(settings: ObjectAddCaravanTentTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_caravan_tent", settings);
  }

  /** Remove all unreferenced orphan materials from the active scene in a single undoable transaction, returning the exact count and names purged. */
  scenePurgeUnusedMaterials(): Promise<ToolReply> {
    return this.session.tool("scene_purge_unused_materials");
  }

  /** One-click Siq / sandstone gorge builder: spawns towering layered left & right canyon cliff walls flanking a wind-rippled desert sand corridor in a single atomic transaction. */
  sceneCreateCanyonCorridor(settings: SceneCreateCanyonCorridorTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_create_canyon_corridor", settings);
  }

  /** Create a lakeside Kyoto Zen Chashitsu teahouse raised on cedar pilings with wrap-around engawa veranda, backlit shoji lattice walls & upturned swept irimoya roof (3 material slots: 0=hinoki cedar timber, 1=swept slate roof, 2=backlit shoji lattice screens). */
  objectAddJapaneseTeahouse(settings: ObjectAddJapaneseTeahouseTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_japanese_teahouse", settings);
  }

  /** Create a sculptural gnarled Japanese weeping Sakura cherry blossom tree with spreading boughs & lush cloud-like pink blossom clusters (3 material slots: 0=gnarled cherry bark, 1=soft sakura canopy, 2=blush blossom highlights). */
  objectAddSakuraTree(settings: ObjectAddSakuraTreeTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_sakura_tree", settings);
  }

  /** Create an organic S-curved Zen garden stepping-stone walkway from `start` to `end` with natural seeded stone scale & yaw variation in a single atomic transaction. */
  sceneCreateSteppingStonePath(settings: SceneCreateSteppingStonePathTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_create_stepping_stone_path", settings);
  }

  /** Multiply the intensity of every scene light by a scalar factor (0.05..10.0) in a single undoable batch — instant master lighting balance without touching individual lights. */
  sceneSetAllLightsIntensityScale(settings: SceneSetAllLightsIntensityScaleTool): Promise<ToolReply> {
    return this.session.tool("scene_set_all_lights_intensity_scale", settings);
  }

  /** Create a Neuschwanstein-inspired Bavarian Alpine fairytale palace with fortified stone bastion, gabled banquet Palas wing, Romanesque glowing windows, soaring conical slate needle-spire watchtowers & gilded finials (4 material slots: 0=limestone walls, 1=cobalt slate roof spires, 2=gilded finials, 3=warm glowing windows). */
  objectAddFairytaleCastle(settings: ObjectAddFairytaleCastleTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_fairytale_castle", settings);
  }

  /** Create a snow-laden Alpine conifer spruce pine with tapered cedar trunk, scalloped evergreen needle skirts & glistening snow caps (3 material slots: 0=cedar bark, 1=evergreen needles, 2=frosted snow caps). */
  objectAddSnowyPine(settings: ObjectAddSnowyPineTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_snowy_pine", settings);
  }

  /** Scatter a deterministic seeded ring/grove of snow-laden Alpine conifer pines around a central clearing (avoiding `innerRadius`) with organic height, yaw & spacing variation in a single atomic transaction (shares instanced mesh for fast GPU path tracing!). */
  sceneCreatePineForest(settings: SceneCreatePineForestTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_create_pine_forest", settings);
  }

  /** Export all scene cameras (names, active flag, world translation/rotation, focal length, sensor width, f-stop, focus distance) to a deterministic JSON storyboard manifest on disk and return the full camera array inline. */
  sceneExportCameraPresetsJson(settings: SceneExportCameraPresetsJsonTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_export_camera_presets_json", settings);
  }

  /** Create a monumental Roman Flavian Colosseum Amphitheatre curved travertine colonnade with 2-4 stacked arched arcade stories, bronze medallions & glowing arena braziers (3 material slots: 0=travertine stone, 1=bronze accents, 2=brazier flames). */
  objectAddColosseumArena(settings: ObjectAddColosseumArenaTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_colosseum_arena", settings);
  }

  /** Create a levitating fantasy Crystal Spire Citadel perched atop a jagged inverted-pyramid floating sky-island rock mass with marble rotunda colonnade, soaring hexagonal crystal spires & gilded orbital halo rings (4 material slots: 0=floating crag rock, 1=marble rotunda, 2=luminous crystal spires, 3=gilded astral rings). */
  objectAddFloatingCitadel(settings: ObjectAddFloatingCitadelTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_floating_citadel", settings);
  }

  /** Spawn a deterministic seeded archipelago of levitating faceted sky-island rocks crowned with glowing crystal shards orbiting a central point at varied elevations in a single atomic transaction (shares instanced mesh for fast GPU path tracing!). */
  sceneCreateFloatingIslands(settings: SceneCreateFloatingIslandsTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_create_floating_islands", settings);
  }

  /** Return the live MacPoly V8.0 Grand Milestone capability telemetry & scene readiness report (native MCP tool count, 60 built-in 3D Metal shaders, 18 procedural HDRI domes, self-illuminated shader list, live object/material/light/camera counts & bounds). */
  sceneV8MilestoneReport(): Promise<ToolReply> {
    return this.session.tool("scene_v8_milestone_report");
  }

  /** Create a monumental triple-bay Roman Triumphal Arch (Arch of Constantine / Arc de Triomphe) with engaged Corinthian columns, carved attic inscription & gilded quadriga chariot crown (3 material slots: 0=marble masonry, 1=gilded gold-leaf accents, 2=warm portal sconces). */
  objectAddTriumphalArch(settings: ObjectAddTriumphalArchTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_triumphal_arch", settings);
  }

  /** Create a Bora Bora / Maldives crystal-lagoon Overwater Bungalow villa raised on hardwood pilings with cantilevered sun deck, loungers, steep woven palm-thatch hipped roof & glowing warm interior (3 material slots: 0=teak timber, 1=woven palm thatch, 2=warm interior glass). */
  objectAddOverwaterBungalow(settings: ObjectAddOverwaterBungalowTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_overwater_bungalow", settings);
  }

  /** Build a Bora Bora crystal-lagoon timber boardwalk pier flanked symmetrically on left and right by instanced Overwater Bungalows facing the turquoise lagoon in a single atomic transaction. */
  sceneCreateLagoonResortPier(settings: SceneCreateLagoonResortPierTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_create_lagoon_resort_pier", settings);
  }

  /** Audit scene lighting energy, key-to-ambient contrast ratio, shadow-casting light count, emissive surface count, HDRI exposure & tone-mapping configuration, returning actionable cinema lighting recommendations. */
  sceneAnalyzeLightingContrast(): Promise<ToolReply> {
    return this.session.tool("scene_analyze_lighting_contrast");
  }

  /** Create a monumental Samarkand / Isfahan Timurid Oriental Iwan Palace Pavilion with soaring pishtaq archway, ribbed turquoise melon dome, twin corner tiled minarets & glowing sanctuary alcoves (4 material slots: 0=limestone masonry, 1=turquoise dome & tile, 2=gilded finials/trim, 3=warm glowing arch interiors). */
  objectAddOrientalPalace(settings: ObjectAddOrientalPalaceTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_oriental_palace", settings);
  }

  /** Create a sculpted giant bioluminescent canopy mushroom tree with flared buttress roots, organic S-curved stalk, domed umbrella cap, luminous gills, glowing spore studs & companion baby mushrooms (3 material slots: 0=stalk/roots, 1=canopy cap, 2=luminous gills & spore beads). */
  objectAddFantasyMushroomTree(settings: ObjectAddFantasyMushroomTreeTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_fantasy_mushroom_tree", settings);
  }

  /** String a catenary festoon lantern garland between two 3D world anchor points with configurable sag, glowing lantern count, optional warm point lights & shared instanced lantern geometry in a single atomic transaction. */
  sceneCreateLanternGarland(settings: SceneCreateLanternGarlandTool): Promise<ToolReply> {
    return this.session.tool("scene_create_lantern_garland", settings);
  }

  /** Export a deterministic multi-angle 360-degree turntable orbit camera manifest JSON (positions, targets, lens FOV, bounds & studio metadata) for WebGL, VisionOS, or automated batch rendering pipelines. */
  sceneExportTurntableFramesManifest(settings: SceneExportTurntableFramesManifestTool): Promise<ToolReply> {
    return this.session.tool("scene_export_turntable_frames_manifest", settings);
  }

  /** Create a monumental Nepalese / Tibetan Boudhanath Himalayan Stupa with 3-tier mandala plinth, smooth hemispherical Anda dome, gilded square Harmika tower, 13-stepped golden spire & butter-lamp niches (4 material slots: 0=whitewashed dome/plinth, 1=gilded mandala gold, 2=crimson/turquoise trim, 3=warm butter-lamp glow). */
  objectAddHimalayanStupa(settings: ObjectAddHimalayanStupaTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_himalayan_stupa", settings);
  }

  /** Create an iconic Swiss / Matterhorn Panoramic Aerial Gondola Cable Car cabin with curved aluminum hull, panoramic bay windows, steel swan-neck hanger mast, twin cable pulley carriage & warm glowing cabin interior (4 material slots: 0=painted hull, 1=brushed steel hanger/carriage, 2=panoramic glass, 3=warm cabin interior). */
  objectAddAlpineCableCar(settings: ObjectAddAlpineCableCarTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_alpine_cable_car", settings);
  }

  /** String a radiating multi-strand Tibetan / Himalayan 5-element Prayer Flag Canopy (Blue, White, Red, Green, Yellow) fanning gracefully from a central high apex down to surrounding radial anchors in a single atomic transaction. */
  sceneCreatePrayerFlagCanopy(settings: SceneCreatePrayerFlagCanopyTool): Promise<ToolReply> {
    return this.session.tool("scene_create_prayer_flag_canopy", settings);
  }

  /** Export a self-contained Apple-styled interactive HTML5 Studio Portfolio Page (.html) with an embedded base64 Hardware Path-Traced beauty render, scene geometry/material/shader/HDRI telemetry cards, and optional Apple Quick Look USDZ AR link. */
  sceneExportStudioPortfolioHtml(settings: SceneExportStudioPortfolioHtmlTool): Promise<ToolReply> {
    return this.session.tool("scene_export_studio_portfolio_html", settings);
  }

  /** Create a monumental Kew Gardens / Crystal Palace Victorian Iron-and-Glass Botanical Conservatory Pavilion with carved limestone dwarf walls, arched wrought-iron rib trusses, central glazed cupola dome, portico & glowing warm botanical interior (4 material slots: 0=stone walls/plinth, 1=wrought iron trusses, 2=crystal conservatory glass, 3=warm interior glow). */
  objectAddVictorianConservatory(settings: ObjectAddVictorianConservatoryTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_victorian_conservatory", settings);
  }

  /** Create a sculpted Bioluminescent Abyssal Moon-Jellyfish with scalloped translucent bell dome, luminous radial margin ring, 4 billowing oral arms & 8 waving S-curved trailing tentacles (3 material slots: 0=bell dome, 1=luminous margin & oral arms, 2=trailing tentacles). */
  objectAddDeepSeaJellyfish(settings: ObjectAddDeepSeaJellyfishTool = {}): Promise<ToolReply> {
    return this.session.tool("object_add_deep_sea_jellyfish", settings);
  }

  /** Create a symmetrical row of Victorian wrought-iron hanging botanical planters with suspension rods, sculptural foliage canopies & warm Edison glow bulbs in a single atomic transaction. */
  sceneCreateHangingBotanicalPlanters(settings: SceneCreateHangingBotanicalPlantersTool = {}): Promise<ToolReply> {
    return this.session.tool("scene_create_hanging_botanical_planters", settings);
  }

  /** Render a 2x2 Cinema Film Look A/B/C/D Contact Sheet PNG comparing Kodak 2383 (TL), Fuji Velvia 50 (TR), Golden Hour (BL), and Moonlight Teal (BR) under AgX tone mapping in a single call. */
  sceneExportLookboardContactSheet(settings: SceneExportLookboardContactSheetTool): Promise<ToolReply> {
    return this.session.tool("scene_export_lookboard_contact_sheet", settings);
  }

  /** Blender-parity Poke Faces: inserts a center vertex at each target face centroid (optionally offset along face normal) and fans triangles to boundary edges. */
  meshPokeFaces(settings: MeshPokeFacesTool): Promise<ToolReply> {
    return this.session.tool("mesh_poke_faces", settings);
  }

  /** Blender-parity Shrink/Fatten (Alt+S): displaces target vertices along their smooth vertex normals. */
  meshShrinkFatten(settings: MeshShrinkFattenTool): Promise<ToolReply> {
    return this.session.tool("mesh_shrink_fatten", settings);
  }

  /** Blender-parity Laplacian Smooth Vertices: relaxes target vertices toward neighbor averages. */
  meshSmoothVertices(settings: MeshSmoothVerticesTool): Promise<ToolReply> {
    return this.session.tool("mesh_smooth_vertices", settings);
  }

  /** Blender-parity To Sphere / Circularize (Shift+Alt+S): morphs target vertices smoothly toward a sphere of best-fit or explicit radius. */
  meshToSphere(settings: MeshToSphereTool): Promise<ToolReply> {
    return this.session.tool("mesh_to_sphere", settings);
  }

  /** Blender-parity Symmetrize: bisects along an axis plane, keeps the chosen half, mirrors it, and welds center seam vertices. */
  meshSymmetrize(settings: MeshSymmetrizeTool): Promise<ToolReply> {
    return this.session.tool("mesh_symmetrize", settings);
  }

  /** Blender-parity Local Subdivide Faces: splits target quad/tri/ngon faces into finer grids while preserving UVs and material slots. */
  meshSubdivideFaces(settings: MeshSubdivideFacesTool): Promise<ToolReply> {
    return this.session.tool("mesh_subdivide_faces", settings);
  }

  /** Blender-parity Proportional Editing (O): transforms selected or spatially matched vertices with smooth/sphere/linear/sharp soft-selection falloff. */
  meshProportionalTransform(settings: MeshProportionalTransformTool): Promise<ToolReply> {
    return this.session.tool("mesh_proportional_transform", settings);
  }

  /** Add an object constraint, or edit an existing Child Of by constraintID. Names in the app: trackTo is Aim At, copyLocation is Match Position, copyRotation is Match Rotation, copyScale is Match Scale, childOf is Carried By, limitLocation is Limit Position. For distances, ground and linked movements use object_rule_set. */
  constraintAdd(settings: ConstraintAddTool): Promise<ToolReply> {
    return this.session.tool("constraint_add", settings);
  }

  /** List the constraints and rules of an object, with their settings. */
  constraintList(settings: ConstraintListTool): Promise<ToolReply> {
    return this.session.tool("constraint_list", settings);
  }

  /** Remove an Object Constraint from an object by constraint UUID. */
  constraintRemove(settings: ConstraintRemoveTool): Promise<ToolReply> {
    return this.session.tool("constraint_remove", settings);
  }

  /** Apply a Blender-parity F-Curve easing preset (step, linear, easeInOut, easeIn, easeOut, overshoot) across keyframes of an animation track. */
  fcurveApplyEasing(settings: FcurveApplyEasingTool): Promise<ToolReply> {
    return this.session.tool("fcurve_apply_easing", settings);
  }

  /** Set F-Curve extrapolation mode (constant, cycle, pingPong) on an animation track. */
  fcurveSetExtrapolation(settings: FcurveSetExtrapolationTool): Promise<ToolReply> {
    return this.session.tool("fcurve_set_extrapolation", settings);
  }

  /** Create a smooth 3D Catmull-Rom / Bezier spline tube object with watertight Bishop frames, bevel radius, cyclic closed loop, and optional start/end taper. */
  objectAddSplineCurve(settings: ObjectAddSplineCurveTool): Promise<ToolReply> {
    return this.session.tool("object_add_spline_curve", settings);
  }

  /** Attach a live non-destructive Procedural Hair / Fur / Grass Strand Grooming modifier (#14) to any mesh object. */
  objectAddHairFur(settings: ObjectAddHairFurTool): Promise<ToolReply> {
    return this.session.tool("object_add_hair_fur", settings);
  }

  /** Attach a Particle Loop modifier: a ready-made loop (fountain, sparks, snow, embers, fireflies) that ignores forces, wind and obstacles. For particles that react to the scene use object_particles. */
  objectAddParticleEmitter(settings: ObjectAddParticleEmitterTool): Promise<ToolReply> {
    return this.session.tool("object_add_particle_emitter", settings);
  }

  /** Attach a live editable curve or Catmull-Rom spline constraint to any camera, light, or mesh object. */
  constraintAddFollowPath(settings: ConstraintAddFollowPathTool): Promise<ToolReply> {
    return this.session.tool("constraint_add_follow_path", settings);
  }

  /** Apply a Blender-parity Global Sculpt Mesh Filter (smooth, inflate, sharpen, relax, surfaceNoise) respecting per-vertex masks. */
  meshSculptFilter(settings: MeshSculptFilterTool): Promise<ToolReply> {
    return this.session.tool("mesh_sculpt_filter", settings);
  }

  /** Apply an N-fold Radial Symmetry sculpted stroke pattern using the earlier 14 sculpt brushes (draw, smooth, grab, inflate, mask, crease, pinch, clayStrips, flatten, snakeHook, twist, elasticGrab, scrape, clothFold). */
  sculptRadialMandala(settings: SculptRadialMandalaTool): Promise<ToolReply> {
    return this.session.tool("sculpt_radial_mandala", settings);
  }

  /** Hardware ray-trace the current scene and export Beauty, Albedo AOV, Normal AOV, Depth AOV, and an optional Composited PNG into an output directory in one call. The preset here grades files only. For the finished look of the project itself, with changeable steps, use composite_graph. */
  renderAovPasses(settings: RenderAovPassesTool): Promise<ToolReply> {
    return this.session.tool("render_aov_passes", settings);
  }

  /** Apply a Post-Render Node Compositor preset or custom node chain (colorBalance, hueSaturation, glareBloom, sharpen, lensDistortion, vignette, exposureContrast) to an input PNG and write the composited PNG. It changes a file, not the project. For the finished look of the project itself, with changeable steps, use composite_graph. */
  compositorApplyGraph(settings: CompositorApplyGraphTool): Promise<ToolReply> {
    return this.session.tool("compositor_apply_graph", settings);
  }

  /** Attach a V9.5 Blender-parity procedural Geometry Node graph using new V9.5 nodes (helixSpline, spikedTorus, grassyGrid) onto an object. */
  geonodesAddV95Preset(settings: GeonodesAddV95PresetTool): Promise<ToolReply> {
    return this.session.tool("geonodes_add_v95_preset", settings);
  }

  /** List MacPoly capability counts for modifiers, sculpt brushes, constraints, geometry/shader/compositor nodes, AOVs, shaders, HDRI domes, and MCP tool count. */
  sceneBlenderParityReport(): Promise<ToolReply> {
    return this.session.tool("scene_blender_parity_report");
  }

  /** Bake one free dynamic bone into a separate take on the script's copy. Supply partial controls or {} for existing settings or defaults. */
  characterStudioBake(settings: CharacterStudioBakeTool): Promise<ToolReply> {
    return this.session.tool("character_studio_bake", settings);
  }

  /** Insert a Studio recipe or fit a body to an editable portrait on the script's scene copy. */
  characterStudioAdd(settings: CharacterStudioAddTool = {}): Promise<ToolReply> {
    return this.session.tool("character_studio_add", settings);
  }

  /** Edit a scene character, relight Head II skin or fit a pair of reference pictures to a Head II portrait or Iona on the script's copy. Returns before and after values. */
  characterStudioEdit(settings: CharacterStudioEditTool): Promise<ToolReply> {
    return this.session.tool("character_studio_edit", settings);
  }
}
