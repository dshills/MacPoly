"""Written by Scripts/scripting/generate.py from Schemas/tools-v1.json. Do not edit."""
from __future__ import annotations
from typing import Any, Literal, Mapping, Sequence, Tuple

Vector = Tuple[float, float, float]


class Tools:
    """Every tool that agents have. Scripts need the permission "tools.run".

    Objects are named by their ID or their name. Use macpoly.NULL to clear a setting that can be empty.
    """

    def __init__(self, run: Any):
        self._run = run

    def rig_pose_shape(self, *, action: Literal["relax", "push", "carry"], frame: int, skeleton: str, amount: float | None = None, bones: Sequence[str] | None = None, clip: str | None = None, last_frame: int | None = None, preview: bool | None = None, to: Literal["next_key", "all_later", "frame"] | None = None) -> Any:
        """Relax a keyed pose toward the keys around it, push it to exaggerate it, or carry it forward to later keys. One undo step.

        action: relax settles the pose, push makes it stronger, carry gives later keys the pose of this frame.
        frame: Frame of the pose.
        skeleton: Armature name or ID.
        amount: relax and push: 0 changes nothing. 1 is the blend of the keys around it, or as far beyond the pose. Default 0.5.
        bones: Bones to work on. Default all.
        clip: Animation name or ID. Default the active one.
        last_frame: carry to frame: the last frame whose keys change.
        preview: Say how many keys would change and change nothing. Default false.
        to: carry: which later keys change. Default next_key.
        """
        return self._run('rig_pose_shape', {"action": action, "frame": frame, "skeleton": skeleton, "amount": amount, "bones": bones, "clip": clip, "lastFrame": last_frame, "preview": preview, "to": to})

    def key_set(self, *, action: Literal["list", "key", "save", "remove"], bones: Sequence[str] | None = None, clip: str | None = None, frame: int | None = None, name: str | None = None, objects: Sequence[str] | None = None, set: str | None = None, skeleton: str | None = None) -> Any:
        """Key a chosen set of values at once, such as position only, a whole pose or a face, and keep own sets in the project. One undo step.

        action: list shows the sets. key records one at a frame. save keeps an own set. remove deletes one.
        bones: Bones of the armature. Default all.
        clip: Animation name or ID. Default the active one.
        frame: key: the frame.
        name: save: the name of the own set. A set of that name is replaced.
        objects: Objects that the set is about.
        set: selection, position, rotation, scale, whole_pose, face, only_keyed, or the name of an own set. save: what the new set holds. Default selection.
        skeleton: Armature name or ID, to work on bones instead of objects.
        """
        return self._run('key_set', {"action": action, "bones": bones, "clip": clip, "frame": frame, "name": name, "objects": objects, "set": set, "skeleton": skeleton})

    def mesh_turn_right_side_out(self, *, objects: Sequence[str] | None = None) -> Any:
        """Turn parts that are inside out, closed or open only at a small end, so that lamps light them in final pictures and games draw them. Only those parts change, together with the object's detail levels, and the shape stays the same. Open surfaces such as cloth and leaves, the inner walls of hollow shapes, and rooms around the camera are left alone. One undo step.

        objects: Mesh objects to look at. Without it, all of them.
        """
        return self._run('mesh_turn_right_side_out', {"objects": objects})

    def match_video(self, *, path: str, dry_run: bool | None = None, floor: Sequence[float] | None = None, floor_frame: int | None = None, from_: float | None = None, known: Mapping[str, Any] | None = None, lens: float | None = None, to: float | None = None) -> Any:
        """Find out how the camera of a video moved, so that 3D objects stand firmly in it. In one call and one undo step it adds a camera that moves as in the video, shows the video behind the scene, and puts the floor of the video at height 0 with the middle of the scene on it. Works for a clip where nothing moves but the camera, filmed while walking a step or two. Look at 'quality' in the reply: good, fair or poor, with advice for a better clip. If the floor is wrong, pass 'floor'. The size is a guess until you pass 'known'. Set 'dryRun' to only measure. Takes about as long as the video lasts.

        path: The video: .mp4, .mov or .m4v, up to 1800 pictures.
        dry_run: Only measure and change nothing. Default false.
        floor: A place on the ground, which becomes the middle of the scene. [x, y] in pixels of the video, from its top left.
        floor_frame: Picture in which 'floor' was chosen, from 0. Default the middle one.
        from_: First second of the video to use. Default its start.
        lens: Focal length in millimeters for a 36 mm wide picture, when you know it. Otherwise it is found.
        to: Last second to use. Default its end.
        """
        return self._run('match_video', {"path": path, "dryRun": dry_run, "floor": floor, "floorFrame": floor_frame, "from": from_, "known": known, "lens": lens, "to": to})

    def rig_reduce_bones(self, *, skeleton: str, limits: Sequence[Mapping[str, Any]] | None = None, preview: bool | None = None, remove: Sequence[str] | None = None) -> Any:
        """Take bones away for a game, in one undo step. What they pulled on goes to the bones that move most alike, and every clip keeps its look. The answer says how far the surface moves at most, in mm. Bones that a goal, a grip or an attached object needs are refused, with the reason. Call it without remove and limits to list the groups of bones.

        skeleton: Armature name or UUID.
        limits: MacPoly picks the bones that show the least until each group is small enough.
        preview: Only say what would happen. Default false.
        remove: Exactly these bones go.
        """
        return self._run('rig_reduce_bones', {"skeleton": skeleton, "limits": limits, "preview": preview, "remove": remove})

    def cad_link_load(self, *, path: str) -> Any:
        """Add a MacCad Live Link assembly and its motion to this document. Use cad_link_refresh for an existing link.

        path: Local .cadlink file from MacCad.
        """
        return self._run('cad_link_load', {"path": path})

    def cad_link_refresh(self, *, path: str) -> Any:
        """Read a new snapshot of the same MacCad assembly, keeping local finishes and compatible sculpt work.

        path: Local .cadlink file from MacCad.
        """
        return self._run('cad_link_refresh', {"path": path})

    def cad_link_status(self) -> Any:
        """Read the MacCad link, revision, parts, local finishes, motion count and permitted sculpt limits in millimeters.

        """
        return self._run('cad_link_status', {})

    def cad_link_finish(self, *, id: str, color: Vector | None = None, metallic: float | None = None, opacity: float | None = None, roughness: float | None = None) -> Any:
        """Change a linked MacCad part's finish, including on fixed parts. Supply one or more values. Omitted values stay unchanged.

        id: MacCad part UUID from cad_link_status.
        color: sRGB [red, green, blue], each from 0 to 1.
        metallic: Metallic factor from 0 to 1.
        opacity: Opacity from 0 to 1.
        roughness: Roughness from 0 to 1.
        """
        return self._run('cad_link_finish', {"id": id, "color": color, "metallic": metallic, "opacity": opacity, "roughness": roughness})

    def cad_link_studio(self, *, view: Literal["hero", "square", "profile"] | None = None) -> Any:
        """Stage a linked product with a camera, area lights, tabletop and fine material detail. Undo as one edit. Does not change CAD return values.

        view: Composition. Defaults to hero.
        """
        return self._run('cad_link_studio', {"view": view})

    def cad_link_sculpt(self, *, id: str, amount_mm: float | None = None, controls_mm: Sequence[float] | None = None) -> Any:
        """Set the absolute offset of the region authorized by MacCad. Supply either amountMM or four controlsMM on supported parts. Fixed parts cannot be reshaped.

        id: MacCad part UUID from cad_link_status.
        amount_mm: Signed millimeters along the specified axis, within ±limitMM. Zero restores the original shape.
        controls_mm: Lower left, lower right, upper left, upper right in mm, each within ±limitMM.
        """
        return self._run('cad_link_sculpt', {"id": id, "amountMM": amount_mm, "controlsMM": controls_mm})

    def cad_link_return(self, *, path: str) -> Any:
        """Write the local finish and sculpt edits for review in MacCad. Leaves the source and current document unchanged.

        path: New local file ending in .cadreturn. Existing files are protected.
        """
        return self._run('cad_link_return', {"path": path})

    def geo_nodes_create_forest(self, *, object: str, count: int | None = None, coverage: float | None = None, density: float | None = None, distance_min: float | None = None, growth: bool | None = None, seed: int | None = None) -> Any:
        """Attach a seeded tree prototype with editable density and coverage fields.

        object: Host mesh object name or UUID.
        count: Requested point count, 1 to 1000000.
        coverage: Coverage threshold from 0 to 1.
        density: Nonnegative distribution density.
        distance_min: Minimum spacing in local meters for Poisson disk sampling. Zero disables.
        growth: Include vertex mask capture and repeat and simulation zones.
        seed: Stable seed, default 421.
        """
        return self._run('geo_nodes_create_forest', {"object": object, "count": count, "coverage": coverage, "density": density, "distanceMin": distance_min, "growth": growth, "seed": seed})

    def geo_nodes_edit_fields(self, *, object: str, distance_min: float | None = None, group: str | None = None, label: str | None = None, muted: bool | None = None, node: str | None = None, program_json: str | None = None, socket: str | None = None, value: Any | None = None) -> Any:
        """Update a socket, mute a geometry node, or install a typed field program on any node that reads fields, as one undoable edit.

        object: Host mesh object name or UUID.
        distance_min: Minimum local spacing on a distribution. Zero clears the setting.
        group: Optional stable group ID, otherwise the root interface.
        label: Display name for the socket. Links keep the original ID.
        muted: Bypass or enable the geometry node.
        node: Geometry node name or UUID. Defaults to the first distribution node.
        program_json: Complete GeometryFieldProgram JSON, as returned by geo_nodes_spreadsheet.
        socket: Stable socket ID to update.
        value: Typed socket value. Number, boolean, XYZ array or RGBA array.
        """
        return self._run('geo_nodes_edit_fields', {"object": object, "distanceMin": distance_min, "group": group, "label": label, "muted": muted, "node": node, "programJSON": program_json, "socket": socket, "value": value})

    def geo_nodes_spreadsheet(self, *, object: str, checkpoint_json: str | None = None, domain: Literal["vertex", "edge", "face", "corner", "point", "instance"] | None = None, frame: int | None = None, include_checkpoint: bool | None = None, limit: int | None = None, node: str | None = None, offset: int | None = None, stable_id: str | None = None) -> Any:
        """Read a sorted page of mesh fields, scattered points or shared instances by stable element ID.

        object: Host mesh object name or UUID.
        checkpoint_json: Earlier compatible field checkpoint.
        domain: Domain, default face.
        frame: Nonnegative frame for active clip inputs and simulation, default zero.
        include_checkpoint: Include a resumable checkpoint for the field domain.
        limit: Page size, 1 through 256.
        node: Geometry node name or UUID. Defaults to the first distribution node.
        offset: Nonnegative row offset.
        stable_id: Optional decimal UInt64 to inspect a single element.
        """
        return self._run('geo_nodes_spreadsheet', {"object": object, "checkpointJSON": checkpoint_json, "domain": domain, "frame": frame, "includeCheckpoint": include_checkpoint, "limit": limit, "node": node, "offset": offset, "stableID": stable_id})

    def geo_nodes_realize(self, *, object: str, count: int | None = None, depth: int | None = None, start: int | None = None) -> Any:
        """Insert a non-destructive Realize Instances node before output.

        object: Host mesh object name or UUID.
        count: Number to realize, default all remaining. Zero keeps all shared.
        depth: Levels to realize, 0 through 16384. Omit for all. Zero preserves nesting.
        start: First placement index, default zero.
        """
        return self._run('geo_nodes_realize', {"object": object, "count": count, "depth": depth, "start": start})

    def geo_nodes_catalog(self, *, search: str | None = None) -> Any:
        """List every geometry node with its purpose, sockets, settings and the fields it reads, and every field operation.

        search: Words that the node's name, purpose or group must contain.
        """
        return self._run('geo_nodes_catalog', {"search": search})

    def geo_nodes_get(self, *, object: str) -> Any:
        """Read an object's geometry node graph: nodes, settings, links, and the inputs it shows on the object with their values.

        object: Mesh object name or UUID.
        """
        return self._run('geo_nodes_get', {"object": object})

    def geo_nodes_apply_starter(self, *, object: str, starter: Literal["vine", "fence", "scatterAvoiding", "building", "radial"], remove_keys: bool | None = None, source: str | None = None) -> Any:
        """Give an object a ready graph. vine runs a tube with leaves along a curve, fence sets posts and rails along a curve, scatterAvoiding scatters stones that keep clear of another object, building makes a house whose windows differ, radial repeats this shape in a ring or spiral.

        object: Mesh object name or UUID.
        starter: Starter graph
        remove_keys: Also remove keys and drivers of values that this edit takes away. Without it such an edit is refused.
        source: Curve to follow or object to avoid, by name or UUID. By default the object's own curve, or the first match in the scene.
        """
        return self._run('geo_nodes_apply_starter', {"object": object, "starter": starter, "removeKeys": remove_keys, "source": source})

    def geo_nodes_edit_graph(self, *, object: str, steps: Sequence[Mapping[str, Any]], remove_keys: bool | None = None) -> Any:
        """Change a geometry node graph as one undoable edit. Steps run in order and nothing changes if one fails. The graph is created when the object has none.

        object: Mesh object name or UUID.
        steps: Up to 256 steps. Name nodes by name or UUID. {do:add, kind, name?, settings?} where kind group also needs group, {do:remove, node}, {do:set, node, settings}, {do:mute, node, muted}, {do:forEach, node, part, name?, placed?, settings?} runs a group node once for every copy, face, piece, or stored value called name; part null runs it once. Its settings map a group setting to {from:number|count|random|stored|width|height|depth|place|turn, name?, low?, high?, seed?}, and placed sets results built at the origin onto each face. {do:addForEach} adds such a group before the result. {do:connect, from, fromSocket?, to, toSocket?}, {do:disconnect, to, toSocket?}, {do:showOnObject, node, setting?|fieldSocket?|lookup?, name?, minimum?, maximum?, heading?}, {do:hideFromObject, input}, {do:editInput, input, name?, minimum?, maximum?, heading?} where a null limit or heading removes it. Inputs with the same heading are shown together. Settings are numbers, booleans, text, or [x,y,z]. Object, curve and collection settings take a name or UUID.
        remove_keys: Also remove keys and drivers of values that this edit takes away. Without it such an edit is refused.
        """
        return self._run('geo_nodes_edit_graph', {"object": object, "steps": steps, "removeKeys": remove_keys})

    def geo_nodes_set_inputs(self, *, object: str, values: Mapping[str, Any]) -> Any:
        """Set the values one object uses for the inputs its graph shows. Other objects with the same graph keep theirs.

        object: Mesh object name or UUID.
        values: Input ID or name to value. A color input also takes the name of a palette color and follows it from then on. Null returns to the default.
        """
        return self._run('geo_nodes_set_inputs', {"object": object, "values": values})

    def geo_nodes_share(self, *, object: str, remove_keys: bool | None = None, targets: Sequence[str] | None = None) -> Any:
        """Give other mesh objects the same graph as one undoable edit. Each keeps its own input values that still fit.

        object: Mesh object name or UUID.
        remove_keys: Also remove keys and drivers of values that this edit takes away. Without it such an edit is refused.
        targets: Names or UUIDs. Leave out to update every object that already uses this graph.
        """
        return self._run('geo_nodes_share', {"object": object, "removeKeys": remove_keys, "targets": targets})

    def geo_nodes_key_input(self, *, frame: int, input: str, object: str, clip: str | None = None, value: Any | None = None) -> Any:
        """Key one input of an object's graph at a frame, as one undoable edit. Keying an existing frame changes that key.

        frame: Frame of the clip.
        input: Input ID or name.
        object: Mesh object name or UUID.
        clip: Animation clip name or UUID. By default the active clip.
        value: Number, boolean, [x,y,z] or [r,g,b,a]. By default the current value.
        """
        return self._run('geo_nodes_key_input', {"frame": frame, "input": input, "object": object, "clip": clip, "value": value})

    def geo_group_list(self) -> Any:
        """List reusable geometry node groups with settings, users and whether the library keeps them, and ready groups such as a fence and a gable roof.

        """
        return self._run('geo_group_list', {})

    def geo_group_get(self, *, group: str) -> Any:
        """Read the inside of a geometry node group: its nodes, links, settings, and what goes in and comes out.

        group: Group name or UUID, from geo_group_list.
        """
        return self._run('geo_group_get', {"group": group})

    def geo_group_create(self, *, name: str, nodes: Sequence[str], object: str) -> Any:
        """Turn nodes of an object's geometry graph into one reusable group. The result stays the same, and shown, keyed or driven settings become settings of the group.

        name: Name of the group.
        nodes: The nodes to put in the group. The input and output of the graph stay outside.
        object: Mesh object name or UUID.
        """
        return self._run('geo_group_create', {"name": name, "nodes": nodes, "object": object})

    def geo_group_edit(self, *, group: str, name: str | None = None, remove_keys: bool | None = None, steps: Sequence[Mapping[str, Any]] | None = None) -> Any:
        """Change a geometry node group once for every object that uses it, as one undoable edit. Each object keeps its own values that still fit.

        group: Group name or UUID, from geo_group_list.
        name: New name for the group.
        remove_keys: Also remove keys and drivers of settings that this edit takes away. Without it such an edit is refused.
        steps: Up to 256 steps on the nodes inside, as in geo_nodes_edit_graph. There showOnObject offers a setting on the group, and editInput and hideFromObject change it. Also {do:setDefault, input, value}, {do:addPort, side:in|out, name, type:geometry|points|curve}, {do:renamePort, side, port, name} and {do:removePort, side, port}.
        """
        return self._run('geo_group_edit', {"group": group, "name": name, "removeKeys": remove_keys, "steps": steps})

    def geo_group_use(self, *, group: str, objects: Sequence[str], placement: Literal["through", "add", "replace"] | None = None, values: Mapping[str, Any] | None = None) -> Any:
        """Put a geometry node group on one or more objects, each with its own values, as one undoable edit. Ready groups work too, and a roof takes the size of its object.

        group: Group name or UUID, from geo_group_list.
        objects: The objects that get the group.
        placement: through sends what the object shows through the group, add shows both, replace shows only the group. By default through when geometry goes in, otherwise add, or replace on a plain curve.
        values: Setting ID or name to value, the same for every object listed.
        """
        return self._run('geo_group_use', {"group": group, "objects": objects, "placement": placement, "values": values})

    def geo_group_ungroup(self, *, node: str, object: str) -> Any:
        """Take a group in an object's geometry graph apart into its nodes. The result stays the same, and other objects keep the group.

        node: Name or UUID of the group's node in the graph.
        object: Mesh object name or UUID.
        """
        return self._run('geo_group_ungroup', {"node": node, "object": object})

    def draw_piece(self, *, piece: str, points: Sequence[Vector], calm: float | None = None, max_triangles: int | None = None, name: str | None = None, on: Sequence[str] | None = None, size: float | None = None, values: Mapping[str, Any] | None = None) -> Any:
        """Draw a finished rope, vine or wooden fence along a few places on a model. It lies on the surface and stays an editable curve.

        piece: rope, vine, wooden fence, or a group from geo_group_list that takes one curve.
        points: 2 to 1000 places in order. Each moves to the nearest surface, and so does the line between them.
        calm: 0 goes through the places closely (default 0.2), 1 draws long, quiet bends.
        max_triangles: Triangle budget. Parts get simpler to stay below it, and the answer says when that is not enough.
        name: Name of the new object. Default: the name of the piece.
        on: Objects to draw on. Default: everything visible. Name the ground for a fence beside a wall.
        size: 1 is the real size (default), 2 is twice as large in every part.
        values: Setting ID or name of the group to value, such as {"leafSize": 0.2}.
        """
        return self._run('draw_piece', {"piece": piece, "points": points, "calm": calm, "maxTriangles": max_triangles, "name": name, "on": on, "size": size, "values": values})

    def building_add(self, *, balconies: float | None = None, depth: float | None = None, door_color: Sequence[float] | None = None, floors: int | None = None, front: int | None = None, glass_color: Sequence[float] | None = None, ground_color: Sequence[float] | None = None, height: float | None = None, lights: float | None = None, lit_color: Sequence[float] | None = None, name: str | None = None, panes_across: int | None = None, panes_down: int | None = None, position: Vector | None = None, roof_color: Sequence[float] | None = None, seed: int | None = None, side: int | None = None, simple: bool | None = None, trim_color: Sequence[float] | None = None, wall_color: Sequence[float] | None = None, width: float | None = None, window_height: float | None = None, window_width: float | None = None) -> Any:
        """Add a house or city building with floors, a front door, balconies and lit windows that differ. Its size, windows, variety and colors stay adjustable.

        balconies: Share of the upper windows with a balcony, 0 to 1. By default 0.3.
        depth: Depth in meters. By default 8.
        door_color: Color of the front door, [r,g,b,a] from 0 to 1. By default [0.02, 0.12, 0.1, 1].
        floors: Number of floors. By default 5.
        front: Windows in a row on the front and back. By default 5.
        glass_color: Color of windows without light, [r,g,b,a] from 0 to 1. By default [0.03, 0.055, 0.09, 1].
        ground_color: Color of the ground floor, [r,g,b,a] from 0 to 1. By default [0.33, 0.29, 0.23, 1].
        height: Height of one floor in meters. By default 3.2.
        lights: Share of the windows that are lit, 0 to 1. By default 0.35.
        lit_color: Color of lit windows, [r,g,b,a] from 0 to 1. By default [1, 0.62, 0.2, 1].
        name: Name of the new object. By default Building.
        panes_across: Panes of glass side by side in a window. By default 2.
        panes_down: Panes of glass above each other in a window. By default 1.
        position: Where the middle of its ground floor stands, [x,y,z] in meters. By default the origin.
        roof_color: Color of the roof, [r,g,b,a] from 0 to 1. By default [0.07, 0.07, 0.08, 1].
        seed: Another number puts balconies and lights elsewhere. By default 4.
        side: Windows in a row on each side. By default 3.
        simple: True makes flat windows and plain balconies, about 1,000 triangles for the whole building instead of 12,000. For games and buildings far away. By default false.
        trim_color: Color of frames, ledges and balcony floors, [r,g,b,a] from 0 to 1. By default [0.75, 0.7, 0.6, 1].
        wall_color: Color of the walls, [r,g,b,a] from 0 to 1. By default [0.5, 0.21, 0.12, 1].
        width: Width of the front in meters. By default 12.
        window_height: Height of a window in meters. By default 1.7.
        window_width: Width of a window in meters. By default 1.2.
        """
        return self._run('building_add', {"balconies": balconies, "depth": depth, "doorColor": door_color, "floors": floors, "front": front, "glassColor": glass_color, "groundColor": ground_color, "height": height, "lights": lights, "litColor": lit_color, "name": name, "panesAcross": panes_across, "panesDown": panes_down, "position": position, "roofColor": roof_color, "seed": seed, "side": side, "simple": simple, "trimColor": trim_color, "wallColor": wall_color, "width": width, "windowHeight": window_height, "windowWidth": window_width})

    def mesh_groom(self, *, action: Literal["empty", "bind", "append", "plant", "inspect", "stroke", "configure", "rebind", "remove"], object: str, braid: float | None = None, brush: Literal["comb", "grab", "slide", "pinch", "puff", "smooth", "grow", "trim", "density", "radius"] | None = None, children: int | None = None, clump: float | None = None, count: int | None = None, curl: float | None = None, frizz: float | None = None, invert: bool | None = None, length: float | None = None, material_slot: int | None = None, max_distance: float | None = None, points: Sequence[Vector] | None = None, pressures: Sequence[float] | None = None, radius: float | None = None, root_radius: float | None = None, seed: int | None = None, segments: int | None = None, strength: float | None = None, symmetry_x: bool | None = None) -> Any:
        """Create an empty groom, bind or append distributed guides, plant individual roots, style or inspect guides on the evaluated mesh. Stroke points are world coordinates. Distances and radii use local meters. Rebinding is atomic.

        action: Operation
        object: Mesh object name or UUID.
        braid: 0 open. Up to 1 plaits the hairs of each guide into three strands. Use 6 or more children and few long guides.
        brush: What the stroke does. comb lays hair along the stroke, grab pulls only what is under it, slide moves roots, pinch gathers, puff raises. Hair keeps its length unless you grow or trim it.
        children: Interpolated children per guide, 0 to 16.
        clump: Child attraction to parent tips, 0 to 1.
        count: Guide count, 1 to 100000.
        curl: 0 straight to 1 ringlets. For empty, bind and configure, and always adjustable later.
        frizz: 0 smooth to 1 wild single hairs.
        invert: Do the opposite: spread, lay flat, thin out, shorten or comb against the stroke.
        length: Initial guide length.
        material_slot: Zero-based emitter material slot.
        max_distance: Maximum local projection distance. Required for rebind and plant.
        points: Ordered world-space stroke samples or root locations for plant.
        pressures: One pressure per point.
        radius: Brush radius.
        root_radius: Initial strand radius.
        seed: Distribution seed.
        segments: Segments per guide, 1 to 32.
        strength: Brush strength from 0 to 1.
        symmetry_x: Mirror dabs on local X.
        """
        return self._run('mesh_groom', {"action": action, "object": object, "braid": braid, "brush": brush, "children": children, "clump": clump, "count": count, "curl": curl, "frizz": frizz, "invert": invert, "length": length, "materialSlot": material_slot, "maxDistance": max_distance, "points": points, "pressures": pressures, "radius": radius, "rootRadius": root_radius, "seed": seed, "segments": segments, "strength": strength, "symmetryX": symmetry_x})

    def mesh_multires(self, *, action: Literal["create", "subdivide", "switch", "reshape", "reproject", "inspect", "remove"], object: str, level: int | None = None, levels: int | None = None, target: str | None = None, tolerance: float | None = None) -> Any:
        """Create, subdivide the highest detail level, switch, reshape, reproject, inspect or remove a multiresolution sculpt. Use mesh_sculpt_stroke on the active level.

        action: Operation
        object: Mesh object name or UUID.
        level: Level to edit.
        levels: Subdivision levels to initialize.
        target: Local-space mesh providing new positions or a replacement cage.
        tolerance: Maximum reprojection distance.
        """
        return self._run('mesh_multires', {"action": action, "object": object, "level": level, "levels": levels, "target": target, "tolerance": tolerance})

    def curve_draw(self, *, points: Sequence[Vector], closed: bool | None = None, continue_end: Literal["start", "end"] | None = None, continue_object: str | None = None, corner_degrees: float | None = None, handles: Literal["smooth", "straight"] | None = None, material: str | None = None, mode: Literal["points", "freehand"] | None = None, name: str | None = None, pressures: Sequence[float] | None = None, profile_object: str | None = None, profile_open: bool | None = None, profile_points: Sequence[Sequence[float]] | None = None, profile_scale: float | None = None, radius: float | None = None, resolution: int | None = None, shape: Literal["round", "square", "rounded", "triangle", "hexagon", "halfRound", "ribbon", "channel", "beam", "star"] | None = None, sides: int | None = None, tolerance: float | None = None) -> Any:
        """Draw an editable curve object through world positions, or continue an end of an existing curve. mode points places a point at every position. mode freehand fits few smooth points to a dense stroke and keeps its corners. All or nothing, one undo step.

        points: World positions in drawing order, at least 2 (1 when continuing).
        closed: Close the curve. Default false.
        continue_end: End to continue. Default end.
        continue_object: Curve object to continue instead of making a new one.
        corner_degrees: Freehand: sharper turns stay corners. Default 45.
        handles: Points mode. Default smooth.
        material: Material name or UUID for the new object.
        mode: Default points.
        name: Name of the new object.
        pressures: Thickness factor for each position, for example pen pressure. Above 0.
        profile_object: Curve object whose shape is swept. The tube follows later edits of it.
        profile_open: Leave profilePoints open, for a ribbon. Default false.
        profile_points: Own profile as [x,y] corners. 1 is the tube radius, x points right and y up along the curve.
        profile_scale: Size of the profile. For profileObject the default keeps its real size, otherwise 1.
        radius: Tube radius in meters. Default 0.05. Not used when continuing.
        resolution: Samples per segment, 1 to 128. Default 12.
        shape: Ready-made profile. round is the plain tube.
        sides: Sides of a round tube, 3 to 128. Default 12.
        tolerance: Freehand: largest distance from the stroke in meters. Default 0.01.
        """
        return self._run('curve_draw', {"points": points, "closed": closed, "continueEnd": continue_end, "continueObject": continue_object, "cornerDegrees": corner_degrees, "handles": handles, "material": material, "mode": mode, "name": name, "pressures": pressures, "profileObject": profile_object, "profileOpen": profile_open, "profilePoints": profile_points, "profileScale": profile_scale, "radius": radius, "resolution": resolution, "shape": shape, "sides": sides, "tolerance": tolerance})

    def curve_edit(self, *, action: Literal["inspect", "move", "rotate", "scale", "set", "extrude", "insert", "delete", "split", "join", "close", "open", "reverse", "handles", "radius", "tilt", "profile", "taper", "type", "follow"], object: str, at: float | None = None, axis: Vector | None = None, basis: Literal["poly", "bezier", "nurbs"] | None = None, degrees: float | None = None, end: Literal["start", "end"] | None = None, factor: float | None = None, handle: Literal["free", "aligned", "smooth", "straight"] | None = None, incoming: Vector | None = None, offset: Vector | None = None, other_end: Literal["start", "end"] | None = None, other_object: str | None = None, outgoing: Vector | None = None, part: Literal["point", "incoming", "outgoing"] | None = None, pivot: Vector | None = None, points: Sequence[int] | None = None, position: Vector | None = None, profile_object: str | None = None, profile_open: bool | None = None, profile_points: Sequence[Sequence[float]] | None = None, profile_scale: float | None = None, scale: Vector | None = None, segment: int | None = None, shape: Literal["round", "square", "rounded", "triangle", "hexagon", "halfRound", "ribbon", "channel", "beam", "star"] | None = None, soft_radius: float | None = None, taper_end: float | None = None, taper_start: float | None = None, thickness: float | None = None, tilt_degrees: float | None = None, tube_radius: float | None = None) -> Any:
        """Edit the points of an editable curve object. Start with inspect: it lists points with world positions. Point numbers start at 0 and change after insert, delete, extrude, split, join and reverse; every result lists the current selection. follow makes text run along a curve and keeps it linked. Each call is one undo step, and a refusal changes nothing.

        action: Operation
        object: Curve object name or UUID. For follow, the text object.
        at: insert: place along the segment between 0 and 1. Default 0.5.
        axis: rotate: world axis.
        basis: type: kind of curve.
        degrees: rotate and tilt: angle.
        end: join: end of this curve. Default end.
        factor: scale and radius: factor.
        handle: handles: type.
        incoming: set: world position of the handle before the point.
        offset: move and extrude: world offset in meters.
        other_end: join: end of the other curve. Default start.
        other_object: join: the other curve object, which is removed. follow: the curve to run along; leave out to unlink and keep the shape.
        outgoing: set: world position of the handle after the point.
        part: What moves with move, rotate, scale and handles. Default point, which takes its handles along.
        pivot: rotate and scale: world position. Default the middle of the chosen points.
        points: Points to act on. Default all, except for extrude, delete, set and split.
        position: set: world position of the point.
        profile_object: Curve object whose shape is swept. The tube follows later edits of it.
        profile_open: Leave profilePoints open, for a ribbon. Default false.
        profile_points: Own profile as [x,y] corners. 1 is the tube radius, x points right and y up along the curve.
        profile_scale: Size of the profile. For profileObject the default keeps its real size, otherwise 1.
        scale: scale: factors for the world axes, instead of factor.
        segment: insert: the segment that starts at this point.
        shape: Ready-made profile. round is the plain tube.
        soft_radius: move, rotate and scale: neighbours within this distance in meters follow with a smooth falloff.
        taper_end: taper: thickness factor at the end.
        taper_start: taper: thickness factor at the start.
        thickness: set: thickness factor of the point, above 0.
        tilt_degrees: set: tilt of the point.
        tube_radius: taper: radius of the whole tube in meters.
        """
        return self._run('curve_edit', {"action": action, "object": object, "at": at, "axis": axis, "basis": basis, "degrees": degrees, "end": end, "factor": factor, "handle": handle, "incoming": incoming, "offset": offset, "otherEnd": other_end, "otherObject": other_object, "outgoing": outgoing, "part": part, "pivot": pivot, "points": points, "position": position, "profileObject": profile_object, "profileOpen": profile_open, "profilePoints": profile_points, "profileScale": profile_scale, "scale": scale, "segment": segment, "shape": shape, "softRadius": soft_radius, "taperEnd": taper_end, "taperStart": taper_start, "thickness": thickness, "tiltDegrees": tilt_degrees, "tubeRadius": tube_radius})

    def object_wear(self, *, action: Literal["apply", "remove", "inspect"], object: str, dirt: bool | None = None, dirt_amount: float | None = None, dirt_breakup: float | None = None, dirt_color: Vector | None = None, dirt_width: float | None = None, drips: float | None = None, dust: float | None = None, edge_amount: float | None = None, edge_breakup: float | None = None, edge_color: Vector | None = None, edge_width: float | None = None, edges: bool | None = None, fingerprints: float | None = None, include_sharing: bool | None = None, preset: Literal["paintedMetal", "bareMetal", "wood", "stone", "plastic"] | None = None, resolution: int | None = None, seed: int | None = None, unwrap: bool | None = None, wetness: float | None = None, worn_metalness: float | None = None, worn_roughness: float | None = None) -> Any:
        """Age a mesh object along its own shape: worn edges, crevice dirt, dust, drips, fingerprints and wetness, baked into image maps on a material of its own. Materials with a real size keep their full detail below the wear. The original material stays untouched. apply starts from the object's present wear settings, or from a preset, and changes only what you pass. It also brings outdated wear up to date. remove restores the original. inspect reports settings, readiness and whether the wear is current.

        action: Operation
        object: Mesh object name or UUID.
        dirt: Show dirt in enclosed places.
        dirt_amount: Opacity of dirt, 0 to 1.
        dirt_breakup: 0 is even, 1 is blotchy.
        dirt_color: Linear RGB of dirt.
        dirt_width: Reach of dirt in meters, before the object's scale.
        drips: Streaks that run down from ledges and round tops, 0 to 1. They take the dirt's color when dirt is on. 0 turns them off.
        dust: Dust that settles on top where nothing is above it, 0 to 1. 0 turns it off.
        edge_amount: Opacity of worn edges, 0 to 1.
        edge_breakup: 0 is an even band, 1 leaves scattered chips.
        edge_color: Linear RGB of worn edges.
        edge_width: Reach of worn edges in meters, before the object's scale.
        edges: Show worn edges.
        fingerprints: Finger-size marks that dull the shine, 0 to 1. 0 turns them off.
        include_sharing: Also apply to or remove from the other unlocked objects with the same original material. Default false.
        preset: Starting point. Widths follow the object's size.
        resolution: Width and height of each image: 256, 512, 1024, 2048 or 4096.
        seed: Variation, 0 to 4294967295.
        unwrap: Allow a new UV layout when the object has none that works. Default false.
        wetness: Water that pools on top first, then covers everything rain can reach, 0 to 1. 0 turns it off.
        worn_metalness: Metalness of worn edges, 0 to 1.
        worn_roughness: Roughness of worn edges, 0 to 1.
        """
        return self._run('object_wear', {"action": action, "object": object, "dirt": dirt, "dirtAmount": dirt_amount, "dirtBreakup": dirt_breakup, "dirtColor": dirt_color, "dirtWidth": dirt_width, "drips": drips, "dust": dust, "edgeAmount": edge_amount, "edgeBreakup": edge_breakup, "edgeColor": edge_color, "edgeWidth": edge_width, "edges": edges, "fingerprints": fingerprints, "includeSharing": include_sharing, "preset": preset, "resolution": resolution, "seed": seed, "unwrap": unwrap, "wetness": wetness, "wornMetalness": worn_metalness, "wornRoughness": worn_roughness})

    def make_realistic(self, *, leave_out: Sequence[Literal["grain", "relief", "shine", "inside", "edges"]] | None = None, objects: Sequence[str] | None = None, preview: bool | None = None, surface: Literal["oak-natural", "oak-planks-worn", "walnut", "pine-knotty", "cherry", "maple", "mahogany", "ebony", "teak-deck", "barn-wood", "bark-oak", "bark-pine", "bark-birch", "leaf-green", "leaf-autumn", "fallen-leaves", "moss", "grass-short", "soil", "mud-cracked", "sand-beach", "sand-rippled", "snow", "marble-white", "marble-black", "marble-green", "granite-gray", "terrazzo", "travertine", "limestone", "sandstone", "slate", "granite-rough", "cobblestone", "pebbles", "gravel", "brick-red", "brick-old", "brick-whitewashed", "tile-subway", "tile-zellige", "tile-terracotta", "plaster-smooth", "plaster-venetian", "plaster-old", "stucco", "concrete-smooth", "concrete-rough", "asphalt", "paint-wall", "paint-peeling", "paint-rusted", "car-paint-red", "car-paint-blue", "lacquer-black", "steel-brushed", "steel-galvanized", "chrome", "iron-cast", "iron-rusty", "aluminum-blasted", "titanium", "gold-polished", "silver-worn", "brass-satin", "copper-hammered", "copper-verdigris", "linen", "denim", "tweed", "burlap", "silk", "wool-knit", "velvet", "suede", "leather-brown", "leather-black", "leather-old", "porcelain", "celadon", "stoneware", "plastic-gloss", "plastic-textured", "rubber", "carbon-fiber", "glass-clear", "glass-frosted", "glass-reeded", "glass-bottle", "water-calm", "water-sea", "ice", "honey", "honey-creamy", "syrup", "caramel", "wax", "skin-light", "skin-tan", "skin-dark", "paper", "cardboard", "cork"] | None = None, weather: Literal["rain", "snow"] | None = None) -> Any:
        """Make it look realistic. For the whole scene, keep the lighting layout, soften shadows, shade corners and use ACES. Add sunlit haze, glow, Fresnel reflections, water caustics and a denoised render where applicable. Name plain water Water and shiny floors Polished Floor. Give plain materials the surface of what they are made of, in one undo step: grain, relief, uneven shine, light inside skin and leaves, and worn edges on wood, metal and stone. Shapes and colors stay recognizable. Names of materials and objects decide the surface, so name things for what they are, such as Oak Door or Copper Pot. Materials that already have pictures, nodes, a pattern or glow are left alone. preview changes nothing and reports what would happen.

        leave_out: Parts to leave out: grain in the color, relief, uneven shine, light inside skin and leaves, or worn edges, which up to 24 shapes get. Default none.
        objects: Objects to improve. Leave it out for the whole scene. Materials shared with other objects are copied first.
        preview: Only report what would change. Default false.
        surface: One surface for everything, instead of what the names say.
        weather: Optional weather for the whole scene. Leave out to keep the existing weather.
        """
        return self._run('make_realistic', {"leaveOut": leave_out, "objects": objects, "preview": preview, "surface": surface, "weather": weather})

    def material_real_size(self, *, action: Literal["set", "remove", "inspect"], material: str, along: int | None = None, count: int | None = None, follows_length: bool | None = None, meters: float | None = None, moves_with_shape: bool | None = None, spread: Literal["repeat", "scatter", "boards", "rows"] | None = None, turn: float | None = None, uv_meters: float | None = None) -> Any:
        """Say how large a material's pictures are in the real world, so that wood grain, bricks or weave keep their true size on every object. set starts from the present values and changes only what you pass. remove lets the pictures follow the UV map again. inspect reports the values. The materials that come with MacPoly already have their real size. Works for opaque materials with ordinary pictures.

        action: Operation
        material: Material name or UUID.
        along: Bricks in one row of the picture, for rows, 1 to 4000.
        count: Boards across the picture for boards, or rows up the picture for rows, 1 to 4000. Rows need an even number.
        follows_length: Run the pattern along the longer side of the object, for wood.
        meters: Width in meters that one picture covers, 0.0001 to 1000. 1 when a material gets its first real size.
        moves_with_shape: Lay the pictures by the UV map at their real size, for characters and other shapes that bend.
        spread: How repeats are hidden. repeat lines pictures up, for weaves and grids. scatter blends patches from random places, for stone, soil and rust. boards lays count boards side by side. rows lays rows of bricks.
        turn: Turn of the pattern in degrees, clockwise, -360 to 360.
        uv_meters: Width in meters that the whole UV map covers, 0.0001 to 1000. Turns movesWithShape on.
        """
        return self._run('material_real_size', {"action": action, "material": material, "along": along, "count": count, "followsLength": follows_length, "meters": meters, "movesWithShape": moves_with_shape, "spread": spread, "turn": turn, "uvMeters": uv_meters})

    def material_vary_copies(self, *, action: Literal["set", "remove", "inspect"], materials: Sequence[str], shift: bool | None = None, shine: float | None = None, tone: float | None = None) -> Any:
        """Make objects and scattered pieces that share a material each look a little different, so that a brick wall or a wooden floor does not look stamped. Every copy keeps its look when it moves or is saved. set starts from the present values, or from a gentle setting, and changes only what you pass. remove makes all copies alike again. inspect reports the values. A wall that is one single mesh counts as one copy.

        action: Operation
        materials: The materials to change or look at.
        shift: Show another part of the pictures or of the pattern on each copy. Needs an opaque material with pictures that repeat.
        shine: How far copies differ in roughness, 0 to 1. 0.35 is gentle.
        tone: How far copies differ in brightness, and a little in warmth, 0 to 1. 0.35 is gentle.
        """
        return self._run('material_vary_copies', {"action": action, "materials": materials, "shift": shift, "shine": shine, "tone": tone})

    def material_relief(self, *, materials: Sequence[str] | None = None, turn: bool | None = None) -> Any:
        """Check whether bumps are inside out, and turn them around. MacPoly reads the green of a normal map as pointing down the picture (DirectX), while most downloads point it up (OpenGL), which makes bumps look like dents. Imported GLB, USD and FBX files are converted already. Use this for pictures you add yourself. Without turn it only reports the direction that each picture shows: down is right, up is inside out, and unclear means flat or too faint to tell. With turn it turns the bumps of the named materials, also where other materials share the picture, as one undoable edit.

        materials: Leave out to check every material with bumps. Required with turn.
        turn: Turn the bumps of these materials around, whatever their pictures show.
        """
        return self._run('material_relief', {"materials": materials, "turn": turn})

    def material_anime(self, *, action: Literal["set", "remove", "inspect"], accent_color: Sequence[float] | None = None, accent_edge: float | None = None, again: bool | None = None, back_light: bool | None = None, borders: bool | None = None, bounce: float | None = None, calm: float | None = None, contact: float | None = None, contact_size: float | None = None, fade: float | None = None, figures: Sequence[str] | None = None, fold_shade: float | None = None, fold_size: float | None = None, folds: float | None = None, frame: float | None = None, glow: float | None = None, gradient: float | None = None, illustrated: bool | None = None, ink_color: Sequence[float] | None = None, inner_line: float | None = None, inner_tint: float | None = None, lamp_light: float | None = None, line: float | None = None, materials: Sequence[str] | None = None, own_hue: float | None = None, paper: float | None = None, preset: Literal["cloth", "skin", "face", "eyes", "hair", "leather", "wood", "metal", "scenery", "stone", "flat"] | None = None, received_shadow: float | None = None, rim: float | None = None, rim_width: float | None = None, round_faces: bool | None = None, seam_lines: bool | None = None, shadow_color: Sequence[float] | None = None, shadow_edge: float | None = None, sharp_lines: bool | None = None, shine: Literal["none", "spot", "band", "metal"] | None = None, shine_size: float | None = None, shine_strength: float | None = None, softness: float | None = None, speckle: float | None = None, speckle_size: float | None = None, tones: int | None = None, wear: float | None = None, wear_size: float | None = None) -> Any:
        """Draw materials as in a hand-drawn film: clean tones with a shadow color of their own, stepped shine, rim light and ink lines, the same in the working view and in final pictures. set starts from the present look, or from preset, and changes only what you pass. remove goes back to realistic light. inspect reports the values. The base color and its pictures stay as they are. Lace and stitches of a ruffle are drawn along with its cloth when they have no look yet, and alsoDrawn names them. Pass figures instead of materials to draw a whole character in one step.

        action: Operation
        accent_color: The color is multiplied by this in the deepest places. Linear red, green and blue, 0 to 1.
        accent_edge: Where the shadow turns into the deeper accent. Used with three tones. From -1.0 to 1.0.
        again: With figures and set: start afresh on parts that are drawn already.
        back_light: A sun or lamp behind the figure gives the rim its own color, side and strength. Off, the rim takes the color of the main light.
        borders: Draw a line where this material meets another one on the same object. Both materials have to allow it.
        bounce: Warm light from the ground on the shadow side. From 0.0 to 1.0.
        calm: Shades the part as one smooth egg, so that a nose or cheek throws no hard shadow. For faces. From 0.0 to 1.0.
        contact: Soft dark where parts meet or one lies over another, such as under a chin or a tier of cloth. Above 1 it gathers in narrow grooves and goes on to the accent color there, as between strands of hair. From 0.0 to 2.0.
        contact_size: How far the soft shade reaches, in meters. From 0.001 to 10.0.
        fade: Lines get thinner beyond this distance from the camera in meters. 0 keeps them the same. From 0.0 to 1000.0.
        figures: Draw whole characters in place of materials. Everything that is parented to them, moves with their bones or is attached to a bone comes along, and skin, eyes, hair, clothes, leather, wood and metal each get the preset that fits. Clear glass stays clear, and parts that are drawn already keep their settings.
        fold_shade: Narrow, pointed shadows where cloth folds inward. From 0.0 to 1.0.
        fold_size: How wide a fold is, in meters. Wider values find broad folds, small ones find fine pleats. From 0.001 to 10.0.
        folds: How easily folds and creases get a line. 0 draws none. From 0.0 to 1.0.
        frame: How firmly lines hold where something lies on this surface or hangs over it, such as hair, brows and mouth on a face. Keeps a face readable when the figure is small. From 0.0 to 1.0.
        glow: Makes the drawn color brighter than its paint, for lamp panes, embers and magic. With bloom switched on, a halo spreads around it. From 0.0 to 4.0.
        gradient: A quiet change of brightness inside each tone. 0 keeps every tone flat. From 0.0 to 1.0.
        illustrated: Blend tones like painted washes, with richer shadows, broken highlights and warm lines that taper toward the light.
        ink_color: The color of the lines. Linear red, green and blue, 0 to 1.
        inner_line: Thickness of lines inside the shape, compared with the outer one. From 0.0 to 1.0.
        inner_tint: 0 draws lines in ink, 1 in a darker shade of the surface they lie on. The outer line takes only a hint of it. From 0.0 to 1.0.
        lamp_light: How strongly lamps color the surface. 1 is quiet, 3 a warm glow. From 0.0 to 4.0.
        line: Thickness of the outer ink line. 0 draws no lines. From 0.0 to 4.0.
        materials: The materials to change or look at.
        own_hue: How far shadows deepen the color they fall on: blue hair gets a deeper blue, red hair a deeper red. The shadow and accent colors tint them on top. 0 uses only those two, and tools start there when they set one of them. From 0.0 to 1.0.
        paper: A quiet, uneven pigment as on paper. From 0.0 to 1.0.
        preset: Start from the settings for this kind of surface. face is skin that stays calm, without a shadow from the nose. leather and wood start with lighter worn edges and darker creases, stone with flecks. flat shows the plain color without lines, for clouds, glow and painted highlights.
        received_shadow: How strongly the shadows of other shapes fall on this one. From 0.0 to 1.0.
        rim: A bright edge on the side away from the main light. From 0.0 to 1.0.
        rim_width: How far the rim light reaches in. From 0.0 to 1.0.
        round_faces: Large flat faces of a low-poly shape take shadow as one round shape instead of tile by tile. Steep and sharp edges stay hard, and the model itself stays as it is.
        seam_lines: Draw an inner line along every edge that is marked as a seam.
        shadow_color: The color is multiplied by this in the shadow. Linear red, green and blue, 0 to 1.
        shadow_edge: Where light turns into shadow. Higher values give more shadow. From -1.0 to 1.0.
        sharp_lines: Draw an inner line along every edge that is marked as sharp.
        shine: Stepped shine: spot for leather and lacquer, band for hair, metal for brass and steel.
        shine_size: How large the spot or how wide the band is. From 0.0 to 1.0.
        shine_strength: How bright the stepped shine is. From 0.0 to 1.0.
        softness: 0 is a crisp edge between tones, 1 a wide blend. From 0.0 to 1.0.
        speckle: Darker and lighter flecks as in stone, bark and rough plaster. From 0.0 to 1.0.
        speckle_size: How large one fleck is, in meters. From 0.0001 to 10.0.
        tones: 1 shows the plain color, 2 adds a shadow tone, 3 adds a deeper accent.
        wear: Lighter, worn places along edges and ridges, found from the shape and broken up like brushwork. For leather, wood and painted things. 0 shows none. From 0.0 to 1.0.
        wear_size: How wide the worn edge is, in meters. From 0.0001 to 10.0.
        """
        return self._run('material_anime', {"action": action, "accentColor": accent_color, "accentEdge": accent_edge, "again": again, "backLight": back_light, "borders": borders, "bounce": bounce, "calm": calm, "contact": contact, "contactSize": contact_size, "fade": fade, "figures": figures, "foldShade": fold_shade, "foldSize": fold_size, "folds": folds, "frame": frame, "glow": glow, "gradient": gradient, "illustrated": illustrated, "inkColor": ink_color, "innerLine": inner_line, "innerTint": inner_tint, "lampLight": lamp_light, "line": line, "materials": materials, "ownHue": own_hue, "paper": paper, "preset": preset, "receivedShadow": received_shadow, "rim": rim, "rimWidth": rim_width, "roundFaces": round_faces, "seamLines": seam_lines, "shadowColor": shadow_color, "shadowEdge": shadow_edge, "sharpLines": sharp_lines, "shine": shine, "shineSize": shine_size, "shineStrength": shine_strength, "softness": softness, "speckle": speckle, "speckleSize": speckle_size, "tones": tones, "wear": wear, "wearSize": wear_size})

    def material_nodes_catalog(self, *, search: str | None = None) -> Any:
        """List every material node with its purpose, sockets, settings, ranges and choices.

        search: Words that the node's name, purpose or group must contain.
        """
        return self._run('material_nodes_catalog', {"search": search})

    def material_nodes_get(self, *, material: str) -> Any:
        """Read a material's nodes, connections, image size, followed object and problems, and whether its images are up to date.

        material: Material name or UUID.
        """
        return self._run('material_nodes_get', {"material": material})

    def material_nodes_set(self, *, material: str, nodes: Sequence[Mapping[str, Any]], follow_object: str | None = None, links: Sequence[Mapping[str, Any]] | None = None, resolution: int | None = None, unwrap: bool | None = None) -> Any:
        """Build a material from nodes, replacing the nodes it has. MacPoly makes its color, metal, roughness, bump and glow images as one undoable edit.

        material: Material name or UUID.
        nodes: Up to 512 of {id, kind, name?} plus settings by key, image (name or UUID) and wrap (repeat, clampToEdge, mirroredRepeat) for imageTexture, ramp [{position, color}] for colorRamp, curves {all, red, green, blue: [[x, y]]} for colorCurves, position [x, y] on the canvas. Colors are linear. One node has the kind principledOutput.
        follow_object: Mesh object whose real shape the patterns follow, by name or UUID. Empty text follows the flat UV map. By default as before.
        links: Connections as {from: "id.Socket", to: "id.Socket"}.
        resolution: Width and height of each image: 256, 512, 1024, 2048 or 4096. By default as before, or 1024.
        unwrap: Allow a new UV map on the followed object when it has none that works. Default false.
        """
        return self._run('material_nodes_set', {"material": material, "nodes": nodes, "followObject": follow_object, "links": links, "resolution": resolution, "unwrap": unwrap})

    def material_nodes_edit(self, *, material: str, follow_object: str | None = None, resolution: int | None = None, steps: Sequence[Mapping[str, Any]] | None = None, unwrap: bool | None = None) -> Any:
        """Change a material's nodes, image size or followed object as one undoable edit. Steps run in order and nothing changes if one fails.

        material: Material name or UUID.
        follow_object: Mesh object whose real shape the patterns follow, by name or UUID. Empty text follows the flat UV map. By default as before.
        resolution: Width and height of each image: 256, 512, 1024, 2048 or 4096. By default as before, or 1024.
        steps: Up to 512 steps. Name nodes by name, UUID, or the id given in an earlier add. {do:add, id?, kind, name?, ...}, {do:set, node, name?, ...}, {do:remove, node}, {do:connect, from, to}, {do:disconnect, to}. from and to are "node.Socket". add and set take settings by key, image (name or UUID) and wrap (repeat, clampToEdge, mirroredRepeat) for imageTexture, ramp [{position, color}] for colorRamp, curves {all, red, green, blue: [[x, y]]} for colorCurves, position [x, y] on the canvas. Colors are linear.
        unwrap: Allow a new UV map on the followed object when it has none that works. Default false.
        """
        return self._run('material_nodes_edit', {"material": material, "followObject": follow_object, "resolution": resolution, "steps": steps, "unwrap": unwrap})

    def material_nodes_apply_ready(self, *, material: str, ready: Literal["marble", "oak", "bricks", "tiles", "concrete", "rust", "hammeredCopper", "leather", "fabric", "lava", "ice", "camouflage", "rippleEnamel", "lapisMosaic"], follow_object: str | None = None, resolution: int | None = None, unwrap: bool | None = None) -> Any:
        """Give a material a ready set of nodes, replacing the nodes it has. marble: Polished white stone with soft gray veins. oak: Warm planks with fine grain and a satin finish. bricks: Rough red bricks set back by pale mortar. tiles: Shiny blue tiles, each a little different. concrete: Matte gray with stains and small pores. rust: Bare steel eaten by rough orange rust. hammeredCopper: Bright copper with round hammer marks. leather: Dark brown hide with fine creases. fabric: Threads that cross over and under. lava: Dark crust over glowing cracks. ice: Pale blue ice with white fractures. camouflage: Flat patches in four forest colors. rippleEnamel: Raised gold rings on polished teal enamel. lapisMosaic: Cobalt tiles with raised golden borders and deep blue centers.

        material: Material name or UUID.
        ready: Ready material
        follow_object: Mesh object whose real shape the patterns follow, by name or UUID. Empty text follows the flat UV map. By default as before.
        resolution: Width and height of each image: 256, 512, 1024, 2048 or 4096. By default as before, or 1024.
        unwrap: Allow a new UV map on the followed object when it has none that works. Default false.
        """
        return self._run('material_nodes_apply_ready', {"material": material, "ready": ready, "followObject": follow_object, "resolution": resolution, "unwrap": unwrap})

    def material_nodes_update(self, *, material: str, unwrap: bool | None = None) -> Any:
        """Make a material's images again after the followed shape or a source picture changed.

        material: Material name or UUID.
        unwrap: Allow a new UV map on the followed object when it has none that works. Default false.
        """
        return self._run('material_nodes_update', {"material": material, "unwrap": unwrap})

    def material_nodes_remove(self, *, material: str) -> Any:
        """Remove a material's nodes and keep its look as ordinary images.

        material: Material name or UUID.
        """
        return self._run('material_nodes_remove', {"material": material})

    def object_paint(self, *, action: Literal["inspect", "setup", "stroke", "fill", "gradient", "add_layer", "change_layer", "duplicate_layer", "move_layer", "merge_down", "remove_layer", "clear_layer", "mask", "bump", "flatten", "remove"], object: str, angle: float | None = None, blend: Literal["normal", "multiply", "screen", "overlay", "add", "subtract", "color"] | None = None, build_up: bool | None = None, bump: float | None = None, clone_from: Sequence[float] | None = None, color: Vector | None = None, end_color: Vector | None = None, faces: Sequence[int] | None = None, follow_stroke: bool | None = None, hardness: float | None = None, height: float | None = None, layer: str | None = None, mask: Literal["reveal", "hide", "invert", "remove"] | None = None, mask_value: float | None = None, metalness: float | None = None, mirror: bool | None = None, name: str | None = None, opacity: float | None = None, picture: str | None = None, points: Sequence[Sequence[float]] | None = None, position: int | None = None, pressure_size: bool | None = None, pressure_strength: bool | None = None, radial: bool | None = None, radius: float | None = None, random_angle: bool | None = None, region: Literal["object", "faces", "island", "similar"] | None = None, roughness: float | None = None, scatter: float | None = None, seed: int | None = None, separate_tiles: bool | None = None, size: int | None = None, slot: int | None = None, spacing: float | None = None, stencil: str | None = None, stencil_angle: float | None = None, stencil_center: Sequence[float] | None = None, stencil_width: float | None = None, strength: float | None = None, tip: str | None = None, tolerance: float | None = None, tool: Literal["paint", "erase", "smear", "blur", "clone"] | None = None, unwrap: bool | None = None, view: Literal["front", "back", "left", "right", "top", "bottom", "camera"] | None = None, visible: bool | None = None) -> Any:
        """Paint a mesh object in layers above its original material. Strokes follow the surface across UV seams. The flattened result is ordinary image maps. inspect reports layers and what is in the way. setup unwraps or turns nodes into images. stroke, fill and gradient paint on a layer and make one when there is none. flatten keeps the look and drops the layers. remove restores the original material exactly.

        action: Operation
        object: Mesh object name or UUID.
        angle: Tip angle in degrees.
        blend: Layer blending
        build_up: Passing a place again in the same stroke adds paint. Default false.
        bump: How strongly painted height shows, 0 to 0.2.
        clone_from: Canvas place that clone copies from.
        color: sRGB color, each 0 to 1.
        end_color: sRGB color at the end of a gradient. Without it the gradient fades out.
        faces: Faces for region faces, named on the shape as it is edited. Everything that sculpt levels and modifiers make of them is painted.
        follow_stroke: Turn the tip along the stroke.
        hardness: 0 to 1.
        height: 0 to 1. 0.5 is level.
        layer: Layer name or UUID. Default is the top layer.
        mask: Mask change for the mask action
        mask_value: Paint the layer's mask with this value instead of the channels. 0 hides, 1 shows.
        metalness: 0 to 1.
        mirror: Also paint the other side across the object's X axis.
        name: New layer name, for add_layer and change_layer.
        opacity: Layer opacity, 0 to 1.
        picture: Project image to use as color.
        points: Places on the canvas from 0 at the left and top to 1 at the right and bottom. A stroke takes 1 to 4096, a gradient takes 2, and island or similar fills take 1.
        position: Place for move_layer, counted from 0 at the bottom.
        pressure_size: Light pressure paints narrower. Default true.
        pressure_strength: Light pressure paints fainter. Default false.
        radial: Round gradient.
        radius: Brush radius in meters. Default is a twentieth of the object's size.
        random_angle: Turn every dab at random.
        region: Part for fill and gradient. Default object, or faces when faces are given.
        roughness: 0 to 1.
        scatter: How far dabs stray as a share of the brush width.
        seed: Variation of scatter and random turns.
        separate_tiles: For setup: one image for each UV square (UDIM). Fixed once there are paint layers.
        size: Side of new maps: 256, 512, 1024, 2048 or 4096. Materials with images keep their size. Fixed once there are paint layers.
        slot: Material slot. Default 0.
        spacing: Distance between dabs as a share of the brush width.
        stencil: Project image placed over the canvas and painted through.
        stencil_angle: Degrees.
        stencil_center: Center of the stencil on the canvas. Default 0.5, 0.5.
        stencil_width: Width of the stencil as a share of the canvas. Default 1.
        strength: 0 to 1. Default 1.
        tip: round, square, chalk, bristle, sponge, speckle, splatter, scratches, or a project image by name or UUID.
        tolerance: Color difference for region similar, 0 to 1. Default 0.1.
        tool: For stroke. Default paint.
        unwrap: For setup: give the object a new UV layout first.
        view: Direction the canvas looks from. Default front. camera uses the active camera.
        visible: For change_layer.
        """
        return self._run('object_paint', {"action": action, "object": object, "angle": angle, "blend": blend, "buildUp": build_up, "bump": bump, "cloneFrom": clone_from, "color": color, "endColor": end_color, "faces": faces, "followStroke": follow_stroke, "hardness": hardness, "height": height, "layer": layer, "mask": mask, "maskValue": mask_value, "metalness": metalness, "mirror": mirror, "name": name, "opacity": opacity, "picture": picture, "points": points, "position": position, "pressureSize": pressure_size, "pressureStrength": pressure_strength, "radial": radial, "radius": radius, "randomAngle": random_angle, "region": region, "roughness": roughness, "scatter": scatter, "seed": seed, "separateTiles": separate_tiles, "size": size, "slot": slot, "spacing": spacing, "stencil": stencil, "stencilAngle": stencil_angle, "stencilCenter": stencil_center, "stencilWidth": stencil_width, "strength": strength, "tip": tip, "tolerance": tolerance, "tool": tool, "unwrap": unwrap, "view": view, "visible": visible})

    def mesh_face_sets(self, *, action: Literal["list", "fromMask", "fromParts", "fromUVs", "fromSharpEdges", "fromMaterials", "grow", "shrink", "hide", "show", "isolate", "remove", "showAll", "clear"], object: str, angle: float | None = None, set: int | None = None) -> Any:
        """List, make, change, hide or remove the face sets of a sculpt. Works on triangle, dynamic and detail-level sculpts. Paint sets with mesh_sculpt_stroke and the faceSet brush.

        action: Operation
        object: Mesh object name or UUID.
        angle: Degrees that count as a sharp edge for fromSharpEdges, 1 to 180 (default 30).
        set: Set number from list. Needed for grow, shrink, hide, show, isolate and remove.
        """
        return self._run('mesh_face_sets', {"action": action, "object": object, "angle": angle, "set": set})

    def mesh_sculpt_mask(self, *, action: Literal["grow", "shrink", "blur", "sharpen", "cavities", "edges", "clear", "invert", "outline", "extract"], object: str, erase: bool | None = None, eye: Vector | None = None, front_only: bool | None = None, points: Sequence[Vector] | None = None, steps: int | None = None, symmetry_x: bool | None = None, thickness: float | None = None, view_direction: Vector | None = None) -> Any:
        """Change the sculpt mask: grow, shrink, blur, sharpen, add cavities or edges, clear, invert, or mask inside an outline. extract makes a new closed object from the masked faces.

        action: Operation
        object: Mesh object name or UUID.
        erase: For outline: remove the mask there (default false).
        eye: World position to look from, with perspective.
        front_only: For outline: leave the far side alone (default false).
        points: 3 to 512 points around the outline.
        steps: Repeats of grow, shrink, blur or sharpen, 1 to 64 (default 1).
        symmetry_x: Mirror the outline across the object's X axis (default false).
        thickness: For extract: thickness in object units.
        view_direction: World direction to look in, without perspective. Give this or eye.
        """
        return self._run('mesh_sculpt_mask', {"action": action, "object": object, "erase": erase, "eye": eye, "frontOnly": front_only, "points": points, "steps": steps, "symmetryX": symmetry_x, "thickness": thickness, "viewDirection": view_direction})

    def mesh_sculpt_trim(self, *, object: str, points: Sequence[Vector], auto_triangulate: bool | None = None, eye: Vector | None = None, mode: Literal["cut", "fill"] | None = None, symmetry_x: bool | None = None, view_direction: Vector | None = None) -> Any:
        """Cut away or fill the part of a closed triangle sculpt inside an outline, straight through in the viewing direction. The result is closed. Refuses detail levels, open meshes and hidden faces without changing anything.

        object: Mesh object name or UUID.
        points: 3 to 512 points around the outline.
        auto_triangulate: Turn quads into triangles first (default true).
        eye: World position to look from, with perspective.
        mode: cut or fill (default cut).
        symmetry_x: Mirror the outline across the object's X axis (default false).
        view_direction: World direction to look in, without perspective. Give this or eye.
        """
        return self._run('mesh_sculpt_trim', {"object": object, "points": points, "autoTriangulate": auto_triangulate, "eye": eye, "mode": mode, "symmetryX": symmetry_x, "viewDirection": view_direction})

    def mesh_cut(self, *, object: str, points: Sequence[Mapping[str, Any]], closed: bool | None = None, direction: Vector | None = None, eye: Vector | None = None, through: bool | None = None) -> Any:
        """Knife: cut a mesh along explicit points on vertices, edges or inside faces, across every face between them. Points on one face are joined there. Others are joined as seen from 'eye' or along 'direction', by default looking straight at the surface between them. A cut that ends inside a face is joined to its nearest reachable corner, and a loop inside a face gets two joining edges. One undo step. Nothing changes on failure.

        object: Mesh object name or UUID.
        points: 2 to 1000 points in order. Give each a vertexID, an edgeID, a faceID with position, or a position alone.
        closed: Join the last point to the first (default false). Needs three points.
        direction: Local-space direction of sight, without perspective. Use either eye or direction.
        eye: Local-space position to cut from, with perspective.
        through: Also cut the hidden side (default false).
        """
        return self._run('mesh_cut', {"object": object, "points": points, "closed": closed, "direction": direction, "eye": eye, "through": through})

    def visibility_change(self, *, action: Literal["hide", "hideOthers", "reveal", "isolate", "endIsolation"], domain: Literal["vertex", "edge", "face"] | None = None, ids: Sequence[int] | None = None, objects: Sequence[str] | None = None) -> Any:
        """Hide, reveal or isolate objects or parts of one mesh, to work without clutter. Hidden objects still render, and hidden parts stay in renders and exports. One undo step.

        action: What to do. 'isolate' shows only the given objects, 'endIsolation' shows everything again.
        domain: Act on mesh parts of this kind. Needs exactly one mesh object.
        ids: Parts to hide, or to keep with 'hideOthers'. Hiding a vertex or edge hides every face that uses it.
        objects: Objects to act on. Default: the current selection. Not used by 'reveal' for objects, which reveals all, or by 'endIsolation'.
        """
        return self._run('visibility_change', {"action": action, "domain": domain, "ids": ids, "objects": objects})

    def clipboard_use(self, *, action: Literal["copy", "cut", "paste"], objects: Sequence[str] | None = None, offset: Sequence[float] | None = None) -> Any:
        """Copy, cut or paste objects with children, materials, modifiers, rigs and motion, also from one open project to another. Leaves the person's own clipboard alone.

        action: What to do.
        objects: Copy and cut: the objects. Default: the current selection.
        offset: Paste: how far to move the copy, as x, y and z. Default: none.
        """
        return self._run('clipboard_use', {"action": action, "objects": objects, "offset": offset})

    def objects_join(self, *, objects: Sequence[str], new_name: str | None = None) -> Any:
        """Join two or more mesh objects into one. Every part keeps its place and materials. The first keeps its name, pivot and modifiers, the others are gone. Touching parts are not fused; use mesh_boolean.

        objects: Two or more mesh objects. The others go into the first one.
        new_name: Name for the joined object. Default: the name of the first one.
        """
        return self._run('objects_join', {"objects": objects, "newName": new_name})

    def selection_transform(self, *, action: Literal["move", "turn", "resize"], amount: Sequence[float], anchor: Sequence[float] | None = None, around: Literal["middle", "box", "each", "last", "anchor"] | None = None, directions: Literal["world", "object", "parent", "surface", "anchor"] | None = None, objects: Sequence[str] | None = None) -> Any:
        """Move, turn or resize the selected objects or mesh parts along chosen directions and around a chosen point, as one undo step.

        action: What to do.
        amount: Along the three directions. Move: meters. Turn: degrees for one direction, zero for the others. Resize: factors, 1 keeps the size.
        anchor: Puts the anchor at this x, y and z first. Default: where it is.
        around: The point that turn and resize work around. Default: middle.
        directions: Which directions X, Y and Z follow. Default: world.
        objects: Whole objects to change. Default: the selection.
        """
        return self._run('selection_transform', {"action": action, "amount": amount, "anchor": anchor, "around": around, "directions": directions, "objects": objects})

    def selection_region(self, *, outline: Sequence[Sequence[float]], combine: Literal["replace", "add", "subtract"] | None = None, covered: bool | None = None, domain: Literal["vertex", "edge", "face"] | None = None, object: str | None = None) -> Any:
        """Select objects or mesh parts inside an outline drawn on the active camera's picture, like the lasso. Covered parts stay out by default.

        outline: At least three points.
        combine: What happens to the selection. Default: replace.
        covered: Also select what other surfaces cover. Default: false.
        domain: Which parts. Default: face.
        object: Mesh object whose parts to select, by name or UUID. Leave out to select whole objects.
        """
        return self._run('selection_region', {"outline": outline, "combine": combine, "covered": covered, "domain": domain, "object": object})

    def objects_edit(self, *, camera: Mapping[str, Any] | None = None, light: Mapping[str, Any] | None = None, locked: bool | None = None, material: Mapping[str, Any] | None = None, modifier: Mapping[str, Any] | None = None, objects: Sequence[str] | None = None, place: Mapping[str, Any] | None = None, render_visible: bool | None = None, visible: bool | None = None) -> Any:
        """Set the same values on many objects: visibility, place, light, camera, material or modifier. What you leave out stays as it is on each. One undo step.

        camera: For cameras. Lens and sensor in millimeters.
        light: For lights. Color from 0 to 1. Range in meters, 0 for no limit. Cones are for spot lights, width and height for area lights.
        locked: Lock them against changes.
        material: Material of one slot. A material changes on every object that uses it.
        modifier: One modifier that they already have.
        objects: Objects to change. Default: the selection.
        place: Position in meters, rotation in degrees and scale, one axis at a time. With 'world' true from the world, otherwise from the parent.
        render_visible: Include them in renders.
        visible: Show them in the view.
        """
        return self._run('objects_edit', {"camera": camera, "light": light, "locked": locked, "material": material, "modifier": modifier, "objects": objects, "place": place, "renderVisible": render_visible, "visible": visible})

    def scene_arrange(self, *, items: Sequence[str], place: Literal["before", "after", "inside"], target: str) -> Any:
        """Tidy the scene list: order objects and collections, put them into a collection, or under a parent object. Nothing moves in the scene. One undo step.

        items: What to move, in the order wanted. Children come along.
        place: Where it goes, seen from 'target'.
        target: Object or collection, by name or UUID.
        """
        return self._run('scene_arrange', {"items": items, "place": place, "target": target})

    def uv_edit(self, *, action: Literal["inspect", "transform", "set", "split", "rip", "stitch", "weld", "relax", "relaxBrush", "pin", "unpin", "movePins", "straighten", "align", "distribute", "turnToEdge", "turnUpright", "pack", "stack", "copy"], object: str, allow_shared: bool | None = None, axis: Literal["u", "v"] | None = None, box_max: Sequence[float] | None = None, box_min: Sequence[float] | None = None, corners: Sequence[int] | None = None, degrees: float | None = None, edges: Sequence[int] | None = None, equalize_scale: bool | None = None, faces: Sequence[int] | None = None, follow: bool | None = None, keep_borders: bool | None = None, keep_scale: bool | None = None, keep_stacks: bool | None = None, move: Sequence[float] | None = None, padding: int | None = None, path: Sequence[Sequence[float]] | None = None, pivot: Sequence[float] | None = None, positions: Sequence[Sequence[float]] | None = None, radius: float | None = None, rotation: Literal["none", "quarter", "any"] | None = None, scale: Sequence[float] | None = None, side: Literal["left", "right", "top", "bottom", "centerU", "centerV"] | None = None, source: str | None = None, strength: float | None = None, texture_size: int | None = None, tile: int | None = None) -> Any:
        """Edit the active UV map of a mesh in place: move, split, stitch, relax, unfold around pins, straighten, line up, pack, stack or copy. Other maps, pins, cut marks and materials stay. One undo step. Use action inspect for pieces, bounds and stretch.

        action: inspect reports pieces. transform moves, turns and scales. set places single corners. split cuts faces loose. rip opens edges inside a piece. stitch moves the partner piece here and joins it, weld joins both halfway. relax evens out stretch, relaxBrush does so along a path. pin and unpin hold and release corners. movePins drags pinned corners and unfolds the rest. straighten makes a grid of quads even. turnToEdge levels the longest outline edge, turnUpright points world up to the top. stack lays matching pieces on the first one. copy takes the map of another object with the same faces.
        object: Mesh object name or UUID.
        allow_shared: Several objects can use one mesh. Allow the edit to change all of them (default false).
        axis: For distribute.
        box_max: Two numbers, U then V. V points down.
        box_min: Two numbers, U then V. V points down.
        corners: Face corners to work on. Every corner at the same UV point follows.
        degrees: Turn in degrees, clockwise on screen.
        edges: Edges for rip, stitch and weld, or both ends of each edge for other actions.
        equalize_scale: For pack. Give every piece the same image detail.
        faces: Faces to work on. The first is the active one. Without faces, edges or corners, relax and pack take the whole map.
        follow: For straighten. Go on through connected quads (default false).
        keep_borders: For relax and relaxBrush. Keep outlines in place (default true).
        keep_scale: For pack. Keep every piece at its size.
        keep_stacks: For pack. Pieces on top of each other stay together.
        move: Two numbers, U then V. V points down.
        padding: For pack. Pixels between pieces (default 4).
        path: For relaxBrush. Places in UV space, one dab each.
        pivot: Center of the turn and scale. Default is the middle of the selection.
        positions: For set and movePins.
        radius: For relaxBrush. Radius in UV units (default 0.1).
        rotation: For pack. Default any.
        scale: Two numbers, U then V. V points down.
        side: For align.
        source: For copy. The object to take UVs from.
        strength: For relaxBrush. 0 to 1 (default 0.5).
        texture_size: For pack. Image size in pixels that padding refers to (default 2048).
        tile: For pack. UDIM tile to fill, 1001 to 2000 (default 1001).
        """
        return self._run('uv_edit', {"action": action, "object": object, "allowShared": allow_shared, "axis": axis, "boxMax": box_max, "boxMin": box_min, "corners": corners, "degrees": degrees, "edges": edges, "equalizeScale": equalize_scale, "faces": faces, "follow": follow, "keepBorders": keep_borders, "keepScale": keep_scale, "keepStacks": keep_stacks, "move": move, "padding": padding, "path": path, "pivot": pivot, "positions": positions, "radius": radius, "rotation": rotation, "scale": scale, "side": side, "source": source, "strength": strength, "textureSize": texture_size, "tile": tile})

    def uv_layout_image(self, *, object: str, output_path: str, color: Vector | None = None, filled: bool | None = None, size: int | None = None, tile: int | None = None) -> Any:
        """Save the active UV map of a mesh as a PNG with a clear background, to paint over in another app.

        object: Mesh object name or UUID.
        output_path: Destination .png file path.
        color: Line color, 0 to 1 for red, green and blue (default black).
        filled: Tint the faces (default true).
        size: Width and height in pixels, 64 to 8192 (default 2048).
        tile: UDIM tile, 1001 to 2000 (default 1001).
        """
        return self._run('uv_layout_image', {"object": object, "outputPath": output_path, "color": color, "filled": filled, "size": size, "tile": tile})

    def texture_set(self, *, objects: Sequence[str], cut: bool | None = None, detail: Literal["even", "asBefore"] | None = None, keep_maps: bool | None = None, name: str | None = None, padding: int | None = None, rotation: Literal["none", "quarter", "any"] | None = None, share_places: bool | None = None, size: int | None = None, trim: bool | None = None) -> Any:
        """Give several textured objects one material with one shared set of images, looking the same as before, so a game draws them with one material. Packs their UV maps into a new shared one and draws color, opacity, roughness, metal, normal, occlusion and glow into it. Objects whose materials cannot be one, such as with another clear coat or transparency, get a set of their own in the same step, listed in sets. One object can be in several sets, such as a lantern whose glass and metal differ: it stays one mesh with one material slot for each set. The old materials stay in the project. One undo step.

        objects: 1 to 256 objects. Include every object that uses the same mesh.
        cut: Give rings, frames and curved pieces extra seams in the new UV map when that leaves much less of the images empty (default true). The mesh stays as it is.
        detail: even gives every surface the same image detail. asBefore gives more room to pieces that had finer images (default even).
        keep_maps: Keep the earlier UV maps beside the new one (default true).
        name: Name of the material and the UV map (default Texture Set). Using it again on the same objects updates that material.
        padding: Pixels kept free around each piece, 1 to 64 (default 8).
        rotation: How pieces may turn to fit (default any).
        share_places: Equal pieces with the same material that lie on top of each other keep sharing one place (default true). Pass false when every surface needs its own place, such as for baked light.
        size: Width of every shared image, and its height unless trim makes it flatter, 64 to 4096 (default 2048).
        trim: Make the images flatter, such as 2048 by 256, when their lower part would stay empty. Detail stays the same (default true). Pass false for square images.
        """
        return self._run('texture_set', {"objects": objects, "cut": cut, "detail": detail, "keepMaps": keep_maps, "name": name, "padding": padding, "rotation": rotation, "sharePlaces": share_places, "size": size, "trim": trim})

    def detail_bake(self, *, again: str | None = None, cut: bool | None = None, distance: float | None = None, maps: Sequence[Literal["color", "roughness", "metal", "glow", "normal", "occlusion", "curvature", "height"]] | None = None, match_names: Sequence[str] | None = None, name: str | None = None, occlusion_samples: int | None = None, pack: bool | None = None, padding: int | None = None, pairs: Sequence[Mapping[str, Any]] | None = None, size: int | None = None, trim: bool | None = None) -> Any:
        """Draw what detailed models show into one set of images for their low-poly copies: color, roughness, metal, glow, normal, occlusion, curvature and height, for one or many objects at once. Maps that are not baked keep the present look. Low-poly materials that cannot be one, such as the glass and the metal of a lantern, get a set of images each, listed in sets. Curvature and height become project images and never change the material. One undo step.

        again: Instead of pairs: a low-poly object whose bake should be made again with the same detailed models and settings, such as after its mesh changed. All objects of that bake are renewed. Takes no other settings.
        cut: Give rings, frames and curved pieces extra seams in the new UV map when that leaves much less of the images empty (default true). The mesh stays as it is.
        distance: How far from the low-poly surface to look for detail, in meters before the object's scale. By default it follows each object's size.
        maps: What to bake. Default: color, roughness, metal, glow, normal, occlusion.
        match_names: Instead of pairs: objects to pair by name, such as Barrel_low with Barrel_high and Barrel_high_bolts. An empty list pairs the whole scene.
        name: Name of the material (default Baked Textures).
        occlusion_samples: Rays for each occlusion pixel, 4 to 256 (default 32).
        pack: Give all low-poly objects a new shared UV map first. By default true for several objects and false for one. Also takes apart faces that lie on each other in a UV map, which overlappingObjects in the result names.
        padding: Pixels kept free around each piece, 1 to 64 (default 8).
        pairs: Which detailed models belong to which low-poly object.
        size: Width of every shared image, and its height unless trim makes it flatter, 64 to 4096 (default 2048).
        trim: Make the images flatter, such as 2048 by 256, when their lower part would stay empty. Detail stays the same (default true). Pass false for square images.
        """
        return self._run('detail_bake', {"again": again, "cut": cut, "distance": distance, "maps": maps, "matchNames": match_names, "name": name, "occlusionSamples": occlusion_samples, "pack": pack, "padding": padding, "pairs": pairs, "size": size, "trim": trim})

    def light_bake(self, *, objects: Sequence[str], again: bool | None = None, bounces: int | None = None, into: Literal["image", "points"] | None = None, name: str | None = None, padding: int | None = None, remove: bool | None = None, samples: int | None = None, size: int | None = None, smooth: bool | None = None) -> Any:
        """Trace the light and shadow of the scene once and draw them into one image with a second UV map, so that a low-poly game model looks lit at almost no cost. With into points, the light goes into the points of the meshes instead, which needs neither an image nor a UV map and suits small props with enough points. Lamps, sky, glowing surfaces and light that bounces all count. Colors and their UV map stay as they are, other objects keep their look, and GLB and FBX carry the second UV map, or the light in the vertex colors. Baking again replaces the earlier light. Renders in MacPoly go on using the real lamps. One undo step.

        objects: 1 to 256 mesh objects that share the image. Everything else in the scene still casts shadows on them.
        again: Trace light that these objects already have again with the same settings, such as after a model or a lamp changed. All objects of that bake are renewed. Takes no other settings (default false).
        bounces: How often light passes on from surface to surface, 0 to 16 (default 3).
        into: Where the light goes (default image). Points take only samples and bounces.
        name: Name of the image and the UV map (default Light).
        padding: Pixels kept free around each piece (default 4).
        remove: Take baked light away from the objects instead (default false).
        samples: Rays for each image point, 1 to 4096 (default 64). More give less noise and take longer.
        size: Width of the image, 64 to 2048 (default 512). Light is soft, so small images are enough.
        smooth: Even out noise without crossing edges (default true).
        """
        return self._run('light_bake', {"objects": objects, "again": again, "bounces": bounces, "into": into, "name": name, "padding": padding, "remove": remove, "samples": samples, "size": size, "smooth": smooth})

    def scene_reference_picture(self, *, action: Literal["list", "add", "update", "calibrate", "duplicate", "remove"], depth: Literal["behind", "inScene"] | None = None, distance: float | None = None, facing: Literal["front", "back", "left", "right", "top", "bottom"] | None = None, flip_horizontal: bool | None = None, flip_vertical: bool | None = None, from_: Sequence[float] | None = None, height: float | None = None, locked: bool | None = None, name: str | None = None, only_straight_on: bool | None = None, opacity: float | None = None, path: str | None = None, picture: str | None = None, position: Vector | None = None, rotation_euler: Vector | None = None, to: Sequence[float] | None = None, visible: bool | None = None, width: float | None = None) -> Any:
        """List, add, change, scale, duplicate or remove pictures to model against. They show only in the editor viewport and never in renders, exports, print checks or scene bounds. Lengths are in meters. A picture faces local +Z.

        action: Operation
        depth: Stay behind the model or stand in the scene.
        distance: Calibrate: real distance between the two points.
        facing: Side of the model the picture faces.
        flip_horizontal: Mirror left to right.
        flip_vertical: Mirror top to bottom.
        from_: Calibrate: first point as [x, y] from the top left of the picture. It stays in place.
        height: Height. The width follows unless it is given too.
        locked: Keep it from being picked or changed.
        name: New name.
        only_straight_on: Show it only when the view looks straight at it.
        opacity: 0 to 1.
        path: PNG, JPEG, HEIC or TIFF file on disk. Required for add.
        picture: Name or UUID. Required for update, calibrate, duplicate and remove.
        position: World position of the center.
        rotation_euler: XYZ rotation in degrees. Use this or facing.
        to: Calibrate: second point.
        visible: Show it in the editor.
        width: Width. The height follows unless it is given too.
        """
        return self._run('scene_reference_picture', {"action": action, "depth": depth, "distance": distance, "facing": facing, "flipHorizontal": flip_horizontal, "flipVertical": flip_vertical, "from": from_, "height": height, "locked": locked, "name": name, "onlyStraightOn": only_straight_on, "opacity": opacity, "path": path, "picture": picture, "position": position, "rotationEuler": rotation_euler, "to": to, "visible": visible, "width": width})

    def rig_shape_weights(self, *, object: str, skeleton: str, use_dual_quaternion: bool | None = None) -> Any:
        """Bind a mesh to an armature with weights that follow the shape of the mesh, so that one leg does not pull the other. Small loose parts follow what they sit on. Vertices it could not solve are named.

        object: Mesh object name or UUID.
        skeleton: Armature name or UUID.
        use_dual_quaternion: Keep volume in twists. Default: as the present binding, else false.
        """
        return self._run('rig_shape_weights', {"object": object, "skeleton": skeleton, "useDualQuaternion": use_dual_quaternion})

    def rig_weight_tool(self, *, object: str, tool: Literal["smooth", "sharpen", "limit", "clean", "mirror", "gradient"], bone: str | None = None, bones: int | None = None, end: Vector | None = None, from_: Literal["+X", "-X"] | None = None, radial: bool | None = None, repeats: int | None = None, start: Vector | None = None, strength: float | None = None, threshold: float | None = None, vertex_i_ds: Sequence[int] | None = None) -> Any:
        """Edit the weights of a bound mesh in one step. mirror copies one side to the other by bone name and position. Locked bones keep their weights.

        object: Bound mesh name or UUID.
        tool: Operation
        bone: gradient: bone name or UUID.
        bones: limit: most bones per vertex, 1 to 4, default 4.
        end: gradient: world position without weight.
        from_: mirror: the side to copy from. Default: the left side of the armature.
        radial: gradient: around start instead of along the line.
        repeats: smooth and sharpen: 1 to 200, default 3.
        start: gradient: world position with full weight.
        strength: smooth and sharpen: 0 to 1, default 0.5.
        threshold: clean: remove weights below this, default 0.01.
        vertex_i_ds: Only these vertices. IDs start at 1. Default all.
        """
        return self._run('rig_weight_tool', {"object": object, "tool": tool, "bone": bone, "bones": bones, "end": end, "from": from_, "radial": radial, "repeats": repeats, "start": start, "strength": strength, "threshold": threshold, "vertexIDs": vertex_i_ds})

    def rig_weight_stroke(self, *, bone: str, object: str, points: Sequence[Vector], mirrored: bool | None = None, mode: Literal["add", "subtract", "smooth", "set"] | None = None, radius: float | None = None, strength: float | None = None) -> Any:
        """Paint the weight of one bone along a path of world positions on the resting mesh, as one undo step.

        bone: Bone name or UUID.
        object: Bound mesh name or UUID.
        points: Brush centers, 1 to 10000.
        mirrored: Paint the other side as well.
        mode: Default add.
        radius: Meters, default 0.1.
        strength: 0 to 1, default 0.5.
        """
        return self._run('rig_weight_stroke', {"bone": bone, "object": object, "points": points, "mirrored": mirrored, "mode": mode, "radius": radius, "strength": strength})

    def rig_pose_edit(self, *, action: Literal["rotate", "move", "scale", "reset", "mirror", "save", "blend", "inBetween"], skeleton: str, amount: float | None = None, axis: Vector | None = None, bones: Sequence[str] | None = None, clip: str | None = None, degrees: float | None = None, factor: Vector | None = None, follow_chain: int | None = None, frame: int | None = None, from_rest: bool | None = None, offset: Vector | None = None, pose: str | None = None) -> Any:
        """Pose bones without changing their rest place or weights. rotate and scale take several bones. move drags the goal of an IK chain, or turns the bones above with followChain. mirror copies the pose of the bones to the other side. rotate, move and scale add to the pose that is already there, at a frame of a clip as well, unless you pass fromRest. For a whole animation use rig_animate. save keeps the pose in the armature, and blend with amount 1 puts it back. All of these carry IK goals. Give clip and frame to write keys.

        action: Operation
        skeleton: Armature name or UUID.
        amount: blend and inBetween: 0 to 1, default 0.5.
        axis: rotate: world axis.
        bones: Bone names or UUIDs. reset, mirror, save, blend and inBetween use all bones when omitted.
        clip: Write keys into this clip.
        degrees: rotate: angle about each bone's own head.
        factor: scale: factors along each bone's own axes.
        follow_chain: move: turn this many bones above, 1 to 32, when the bone has no IK.
        frame: Frame of the keys. Needs clip.
        from_rest: rotate, move and scale: measure from the rest pose instead of adding to the present one. Default false.
        offset: move: world offset in meters.
        pose: blend: name or UUID of a saved pose. save: a new name.
        """
        return self._run('rig_pose_edit', {"action": action, "skeleton": skeleton, "amount": amount, "axis": axis, "bones": bones, "clip": clip, "degrees": degrees, "factor": factor, "followChain": follow_chain, "frame": frame, "fromRest": from_rest, "offset": offset, "pose": pose})

    def rig_bone_relation(self, *, action: Literal["set", "remove", "list"], skeleton: str, aim_axis: Literal["-Z", "+Z", "+X", "-X", "+Y", "-Y"] | None = None, bone: str | None = None, chain_length: int | None = None, constraint: str | None = None, curve: str | None = None, enabled: bool | None = None, from_rest: bool | None = None, influence: float | None = None, keep_volume: bool | None = None, kind: Literal["dampedTrack", "limitRotation", "copyRotation", "stretchTo", "splineIK"] | None = None, max_degrees: Vector | None = None, min_degrees: Vector | None = None, name: str | None = None, stretch: bool | None = None, target_bone: str | None = None, target_object: str | None = None, target_position: Vector | None = None, twist_degrees: float | None = None) -> Any:
        """Add, change, remove or list constraints that make bones follow curves, objects or other bones. splineIK lays a chain ending at the bone along a curve object. Names in the app: dampedTrack is Aim At, copyRotation is Match Rotation, splineIK is Follow a Curve.

        action: Operation
        skeleton: Armature name or UUID.
        aim_axis: dampedTrack: bone axis, default +Y.
        bone: Bone name or UUID.
        chain_length: splineIK: number of bones, 1 to 128.
        constraint: UUID or name of an existing constraint, to change or remove it.
        curve: splineIK: curve object name or UUID.
        enabled: Default true.
        from_rest: copyRotation: copy the turn from rest instead of the world direction. Default true.
        influence: 0 to 1, default 1.
        keep_volume: stretchTo: get thinner when longer. Default true.
        kind: Constraint
        max_degrees: limitRotation: largest angles from rest.
        min_degrees: limitRotation: smallest angles from rest.
        name: Name shown in the app.
        stretch: splineIK: fill the whole curve. Default false.
        target_bone: dampedTrack, stretchTo and copyRotation: bone name or UUID.
        target_object: dampedTrack and stretchTo: object name or UUID.
        target_position: dampedTrack and stretchTo: world position.
        twist_degrees: splineIK: twist from start to end.
        """
        return self._run('rig_bone_relation', {"action": action, "skeleton": skeleton, "aimAxis": aim_axis, "bone": bone, "chainLength": chain_length, "constraint": constraint, "curve": curve, "enabled": enabled, "fromRest": from_rest, "influence": influence, "keepVolume": keep_volume, "kind": kind, "maxDegrees": max_degrees, "minDegrees": min_degrees, "name": name, "stretch": stretch, "targetBone": target_bone, "targetObject": target_object, "targetPosition": target_position, "twistDegrees": twist_degrees})

    def rig_add_human(self, *, object: str, markers: Mapping[str, Any] | None = None, name: str | None = None, preview: bool | None = None) -> Any:
        """Create bones, IK and weights inside a mesh of a standing person who faces +Z, in one undo step. Markers are guessed from the mesh when omitted. With preview, only the markers are returned.

        object: Mesh object name or UUID.
        name: Armature name.
        preview: Return the markers without changing the document.
        """
        return self._run('rig_add_human', {"object": object, "markers": markers, "name": name, "preview": preview})

    def motion_trails(self, *, bones: Sequence[str] | None = None, clip: str | None = None, end_frame: int | None = None, objects: Sequence[str] | None = None, skeleton: str | None = None, start_frame: int | None = None) -> Any:
        """Report the path of objects and bones through a clip with key positions. Nothing is added to the document.

        bones: Bone names or UUIDs. The path follows the tail.
        clip: Clip name or UUID. Default the active clip.
        end_frame: Default the clip end.
        objects: Object names or UUIDs.
        skeleton: Armature of the bones.
        start_frame: Default the clip start.
        """
        return self._run('motion_trails', {"bones": bones, "clip": clip, "endFrame": end_frame, "objects": objects, "skeleton": skeleton, "startFrame": start_frame})

    def rig_get_weights(self, *, object: str, after: int | None = None, bone: str | None = None, limit: int | None = None, vertex_i_ds: Sequence[int] | None = None) -> Any:
        """Read which bones move each point of a mesh, and how much. Vertex IDs start at 1, as in the other mesh tools.

        object: Bound mesh name or UUID.
        after: Go on behind this vertex ID, for long lists.
        bone: Only points that this bone moves. Name or UUID.
        limit: 1 to 5000 points, default 500.
        vertex_i_ds: Only these. Default all.
        """
        return self._run('rig_get_weights', {"object": object, "after": after, "bone": bone, "limit": limit, "vertexIDs": vertex_i_ds})

    def rig_set_weights(self, *, object: str, weights: Sequence[Mapping[str, Any]], skeleton: str | None = None) -> Any:
        """Set exact bone weights on points of a mesh, in one undo step. Other points keep theirs. To bind a mesh by hand, name the skeleton and cover all points.

        object: Mesh name or UUID.
        weights: Groups of points. A later group wins.
        skeleton: Armature name or UUID. Default: the one the mesh follows.
        """
        return self._run('rig_set_weights', {"object": object, "weights": weights, "skeleton": skeleton})

    def character_add(self, *, name: str, arm_marks: Mapping[str, Any] | None = None, bare_legs: bool | None = None, blinks: bool | None = None, build: Literal["hero", "tall", "small", "stocky", "realistic"] | None = None, colors: Mapping[str, Any] | None = None, detail: Literal["lowPoly", "medium", "high", "highest"] | None = None, expressions: bool | None = None, face_preset: Literal["classic", "fighter", "gentle", "resolute", "defiant", "atelier"] | None = None, face_style: Literal["natural", "anime"] | None = None, fps: int | None = None, hair: Literal["twinBraids", "flowing", "layered", "highPonytail", "ribbonBraids", "none"] | None = None, hands: Mapping[str, Any] | None = None, head: float | None = None, height: float | None = None, legs: float | None = None, mallet: bool | None = None, match_pose: bool | None = None, moves: Sequence[Literal["idle", "walk", "run", "jump", "attack", "frontFlip", "backFlip", "sideFlip", "wave", "nod", "shakeHead", "point", "cheer", "sitDown", "talk", "dance", "swordReady", "swordSlash", "twoHandReady", "twoHandChop", "bowReady", "bowShot", "staffReady", "staffStrike", "shoulderCarry", "carryWalk", "rifleReady", "rifleAim", "rifleFire", "rifleReload", "rifleRun", "pistolReady", "pistolAim", "pistolFire", "pistolReload", "pistolRun"]] | None = None, picture: str | None = None, picture_hands: Mapping[str, Any] | None = None, skirt: Literal["layeredSkirt", "cardSkirt", "storybook"] | None = None, speed: float | None = None, style: Literal["natural", "bouncy", "heavy"] | None = None, translation: Vector | None = None, turn_degrees: float | None = None, width: float | None = None) -> Any:
        """Add a game character that is ready to move, low-poly or with a face, clothes and separate fingers: bones, weights, colors and clips for idle, walk, run, jump and attack, in one undo step. The moves are worked out for the legs and shoes of this body, so feet stay flat and do not slide. The reply gives the speed in meters per second at which the game has to move the character in each clip. For a standing illustration, add it with scene_reference_picture and pass its pictureID as picture to estimate proportions and colors on this Mac. It faces +Z and stands on the floor. Give it hair with character_hair and clothes with character_dress. Add props as objects of their own, and give them bones with rig_bind_automatic_weights.

        name: Name of the character. The armature is called '<name> Rig' and the clips '<name> Walk' and so on.
        bare_legs: Shape exposed knees and calves between shorts and ankle shoes. Requires medium or higher detail. Default false.
        blinks: Blinks by itself, about every four seconds in clips of two seconds or more. Needs expressions. Change it later with face_slider_edit. Default true.
        build: Proportions to begin with. Default hero.
        detail: lowPoly has about 820 triangles, a simple face and a simple hand. medium, high and highest have a face, folds in the clothes and separate fingers, with about 17,000, 65,000 and 250,000 triangles. All take the same moves. Default lowPoly.
        expressions: Gives the face shape keys with the names of ARKit: eyeBlinkLeft, eyeBlinkRight, jawOpen, mouthSmileLeft, mouthSmileRight, browInnerUp, browOuterUpLeft, browOuterUpRight, browDownLeft, browDownRight. Left and right are the character's own. Move them with face_slider_edit or shape_key_edit; GLB, FBX and USD keep them. Default true.
        face_preset: Start with an editable anime face. Use resolute for focused eyes, defiant for narrow eyes and red lips, or atelier for shaded cheeks and a more angular gaze. Requires medium detail or above. Omit faceStyle or choose anime.
        face_style: natural, or anime: a drawn face with large eyes and lashes on a grown-up body, which character_face can shape. anime needs medium detail or more. Default natural.
        fps: Frames per second of the clips. Default 30.
        hair: Hair that an anime figure starts with. Change it later with character_hair. Default layered; none leaves it out.
        head: Head as a share of the height, 0.10 to 0.42. Bigger looks younger and cuter. Default from the build.
        height: Meters from the soles to the crown, 0.1 to 20. Defaults to 1.72 with a picture, otherwise from the build, such as 1.5 for hero.
        legs: Floor to hip joint as a share of the height, 0.25 to 0.60. Default from the build.
        mallet: Make an editable mallet and two fitted motions, shoulderCarry and carryWalk. Requires individual fingers. Default false.
        match_pose: With picture, also key the estimated arms, head tilt and stance in a separate editable Picture Pose clip. Needs both elbows and wrists visible. Default false. Does not infer props or grips.
        moves: Ready moves, one clip for each. Default idle, walk, run, jump and attack. Try wave, nod, shakeHead, point, cheer, sitDown, talk or dance for unarmed gestures. Flips fall at real gravity. shoulderCarry and carryWalk hold a long tool over the right shoulder. Attach the tool to Hand.R with object_attach_to_bone and place hand. Weapon moves close the hands: swordReady and swordSlash hold a one-handed weapon on the right, twoHandReady and twoHandChop hold one handle in both hands, bowReady and bowShot hold a bow on the left and draw it to the chin with the right hand, staffReady and staffStrike hold a staff with the hands apart. rifleReady, rifleAim, rifleFire, rifleReload and rifleRun hold a rifle in both hands, and pistolReady, pistolAim, pistolFire, pistolReload and pistolRun a pistol. The left hand takes out the magazine, brings a full one from the belt and loads.
        picture: Existing reference picture name or UUID. One front-facing person, head to boots. Creates a fitted starter rig with a preset wardrobe. Defaults to medium detail and anime. Explicit proportions and colors override the estimates.
        skirt: Add a skirt with editable swing in every move. storybook includes a buttoned blouse, puff sleeves, gloves, a bodice, belt, overskirt and laced boots. For storybook, top tints the train, bottom the dress and shoes the leather. Requires full hands.
        speed: Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs.
        style: How the moves feel. Default natural.
        translation: Where the soles stand, in meters. Omit to find open floor space near the origin. Pass [0, 0, 0] to force the origin.
        turn_degrees: Turn to the left, seen from above. Default 0, facing +Z.
        width: 0.6 is thin, 1 ordinary, 1.8 very broad. Default from the build.
        """
        return self._run('character_add', {"name": name, "armMarks": arm_marks, "bareLegs": bare_legs, "blinks": blinks, "build": build, "colors": colors, "detail": detail, "expressions": expressions, "facePreset": face_preset, "faceStyle": face_style, "fps": fps, "hair": hair, "hands": hands, "head": head, "height": height, "legs": legs, "mallet": mallet, "matchPose": match_pose, "moves": moves, "picture": picture, "pictureHands": picture_hands, "skirt": skirt, "speed": speed, "style": style, "translation": translation, "turnDegrees": turn_degrees, "width": width})

    def character_moves(self, *, skeleton: str, carry_object: str | None = None, fps: int | None = None, moves: Sequence[Literal["idle", "walk", "run", "jump", "attack", "frontFlip", "backFlip", "sideFlip", "wave", "nod", "shakeHead", "point", "cheer", "sitDown", "talk", "dance", "swordReady", "swordSlash", "twoHandReady", "twoHandChop", "bowReady", "bowShot", "staffReady", "staffStrike", "shoulderCarry", "carryWalk", "rifleReady", "rifleAim", "rifleFire", "rifleReload", "rifleRun", "pistolReady", "pistolAim", "pistolFire", "pistolReload", "pistolRun"]] | None = None, name: str | None = None, replace: bool | None = None, speed: float | None = None, style: Literal["natural", "bouncy", "heavy"] | None = None) -> Any:
        """Give any armature of a person ready moves in one undo step: idle, walk, run, jump, attack, friendly gestures such as wave, nod, point, cheer, sit down, talk and dance, flips, or stances and blows with a weapon, as clips named '<character> Walk' and so on. Works on armatures from character_add and rig_add_human, and on imported ones with common bone names, tall or short. Each move is worked out for this body, so feet stay flat and do not slide. For weapon moves the reply says where in the right hand a handle goes, and for sitDown how high the seat has to be. For a move of your own, use rig_animate.

        skeleton: Name or UUID of the armature, or of the mesh that follows it.
        carry_object: Optional loose mesh name or UUID. shoulderCarry and carryWalk pick it up in the right hand. Model the handle along its longest local axis with the origin at the grip. Full hands close on the mesh. Other clips leave it alone.
        fps: Frames per second of the clips. Default 30.
        moves: Ready moves, one clip for each. Default idle, walk, run, jump and attack. Try wave, nod, shakeHead, point, cheer, sitDown, talk or dance for unarmed gestures. Flips fall at real gravity. shoulderCarry and carryWalk hold a long tool over the right shoulder. Attach the tool to Hand.R with object_attach_to_bone and place hand. Weapon moves close the hands: swordReady and swordSlash hold a one-handed weapon on the right, twoHandReady and twoHandChop hold one handle in both hands, bowReady and bowShot hold a bow on the left and draw it to the chin with the right hand, staffReady and staffStrike hold a staff with the hands apart. rifleReady, rifleAim, rifleFire, rifleReload and rifleRun hold a rifle in both hands, and pistolReady, pistolAim, pistolFire, pistolReload and pistolRun a pistol. The left hand takes out the magazine, brings a full one from the belt and loads.
        name: First word of the clip names. Default the name of the character.
        replace: Make clips anew that already have these names. Default false.
        speed: Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs.
        style: How the moves feel. Default natural.
        """
        return self._run('character_moves', {"skeleton": skeleton, "carryObject": carry_object, "fps": fps, "moves": moves, "name": name, "replace": replace, "speed": speed, "style": style})

    def character_gun(self, *, gun: Literal["rifle", "pistol"], skeleton: str, fps: int | None = None, moves: Sequence[Literal["rifleReady", "rifleAim", "rifleFire", "rifleReload", "rifleRun", "pistolReady", "pistolAim", "pistolFire", "pistolReload", "pistolRun"]] | None = None, replace: bool | None = None, speed: float | None = None, style: Literal["natural", "bouncy", "heavy"] | None = None) -> Any:
        """Give a character a rifle or a pistol in one undo step: a simple gun that fits its hands and arms, held by the right hand, with clips for ready, aim, fire, reload and run. The slide or bolt moves when it fires, and the magazine leaves the gun and comes back when it reloads. Both hands stay on the gun. Call it again to change the moves of a gun that is there. For your own gun model, use character_moves, whose reply gives the grip and the size.

        gun: Which gun. The other kind is hidden if the hand holds it already.
        skeleton: Name or UUID of the armature, or of the mesh that follows it.
        fps: Frames per second of the clips. Default 30.
        moves: Default all five moves of this gun.
        replace: Make clips anew that already have these names. Default false.
        speed: Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs.
        style: How the moves feel. Default natural.
        """
        return self._run('character_gun', {"gun": gun, "skeleton": skeleton, "fps": fps, "moves": moves, "replace": replace, "speed": speed, "style": style})

    def motion_check(self, *, clips: Sequence[str] | None = None, skeleton: str | None = None, speed: float | None = None) -> Any:
        """Check whether clips of an armature look right in a game, without changing anything: how fast the game has to move the character, whether feet slide or sink into the floor, whether loops start again without a jump, whether a flight falls the way gravity makes it fall, and whether the mesh comes apart at a joint. Each finding names the frame, the size and what helps.

        clips: Default all clips that move the armature.
        skeleton: Name or UUID of the armature, or of the mesh that follows it. Leave out to check every armature.
        speed: Meters per second at which your game moves the character in these clips. By default the speed that suits the feet best is found and given.
        """
        return self._run('motion_check', {"clips": clips, "skeleton": skeleton, "speed": speed})

    def character_studio_recipe(self, *, changes: Mapping[str, Any] | None = None, face_preset: Literal["natural", "classic", "fighter", "gentle", "resolute", "defiant", "atelier"] | None = None, mask_samples: Sequence[Mapping[str, Any]] | None = None, preset: Literal["Mira", "Theo", "Aya", "Kai"] | None = None, recipe: Mapping[str, Any] | None = None) -> Any:
        """Create or inspect a Studio draft. Start with a preset (default Mira) or complete recipe. Merge native fields, for example {"height":1.8,"motion":"wave"}. Set changes.strandHair to an object for windblown strands or null to restore the prior cut. Returns the full validated recipe without changing the scene.

        changes: Native recipe settings. Objects merge, arrays replace, null clears optional fields. Configure breastDynamics, lowerBodyDynamics and upperBodyDynamics separately.
        face_preset: Replace the face style and sliders before merging changes.face.settings. Omit to keep the current face.
        mask_samples: Read the retained motion fraction on chest (default), glutes, thighs, abdomen, waist or upperArms after edits. Use rig_get_weights for actual skin weights.
        preset: Starting design.
        recipe: Complete editable draft returned by character_studio_recipe or character_studio_open.
        """
        return self._run('character_studio_recipe', {"changes": changes, "facePreset": face_preset, "maskSamples": mask_samples, "preset": preset, "recipe": recipe})

    def character_studio_open(self, *, input_path: str) -> Any:
        """Read and validate a .mpcharacter recipe. The current scene and Studio window are unchanged.

        input_path: Existing .mpcharacter file.
        """
        return self._run('character_studio_open', {"inputPath": input_path})

    def character_studio_save(self, *, output_path: str, recipe: Mapping[str, Any]) -> Any:
        """Save a validated Studio recipe to a new .mpcharacter file. Existing files are preserved.

        output_path: New .mpcharacter file.
        recipe: Complete editable draft returned by character_studio_recipe or character_studio_open.
        """
        return self._run('character_studio_save', {"outputPath": output_path, "recipe": recipe})

    def character_studio_keys(self, *, recipe: Mapping[str, Any], track: Literal["face", "eye", "hand", "leftArm", "rightArm", "spine", "leftWrist", "rightWrist", "head", "leftLeg", "rightLeg", "leftFoot", "rightFoot"], action: Literal["list", "add", "replace", "delete", "clear"] | None = None, cue: Mapping[str, Any] | None = None, frame: int | None = None, from_frame: int | None = None, side: Literal["left", "right"] | None = None) -> Any:
        """Inspect, add, edit, move or remove native motion keys in a Studio recipe. Returns a new draft, current keys and limits. Times are playable frames of the selected motion.

        recipe: Complete editable draft returned by character_studio_recipe or character_studio_open.
        track: Face, eye, hand or joint region.
        action: Default list. Replace moves a key when given fromFrame.
        cue: Patch to a sampled or existing pose. Face uses smileL/R, lidL/R, browL/R, jaw. Eye takes gaze [x,y] and squint. Hand takes gesture, fingers and optional only. An explicit gesture resets the fingers before applying overrides. Use source to follow the original motion. Pose takes degrees and centimeters dictionaries.
        frame: Destination or sampled frame. Required for add, replace and delete.
        from_frame: Original frame to move from, only with replace.
        side: Wearer's side, required only for eye and hand.
        """
        return self._run('character_studio_keys', {"recipe": recipe, "track": track, "action": action, "cue": cue, "frame": frame, "fromFrame": from_frame, "side": side})

    def character_studio_shape(self, *, recipe: Mapping[str, Any], locked: Sequence[Literal["Shoulders", "Chest", "Waist", "Hips", "Upper arm", "Forearm", "Knee", "Chest depth", "Waist depth", "Hip depth"]] | None = None, reset: Sequence[Literal["Shoulders", "Chest", "Waist", "Hips", "Upper arm", "Forearm", "Knee", "Chest depth", "Waist depth", "Hip depth"]] | None = None, values: Mapping[str, Any] | None = None) -> Any:
        """Read or adjust the Studio diagram's ten body controls. Returns settings and limits. Locks are separate from the draft and apply to this request.

        recipe: Complete editable draft returned by character_studio_recipe or character_studio_open.
        locked: Protected controls, skipped on reset.
        reset: Reset these unlocked controls to neutral.
        """
        return self._run('character_studio_shape', {"recipe": recipe, "locked": locked, "reset": reset, "values": values})

    def character_studio_groom(self, *, recipe: Mapping[str, Any], bend: Vector | None = None, clear_comb: bool | None = None, guides: Sequence[int] | None = None, layer: str | None = None, length_delta: float | None = None, locked: bool | None = None, mirror: bool | None = None, numbers: Mapping[str, Any] | None = None, reset: bool | None = None, side: Literal["left", "right", "linked"] | None = None, sweep: Vector | None = None, tip: Vector | None = None) -> Any:
        """List the draft's fitted hair layers, then inspect one layer or edit its controls and guides. Returns an updated recipe and the actual fitted guide lines. For layered hair only. Clear strandHair before editing the underlying guides.

        recipe: Complete editable draft returned by character_studio_recipe or character_studio_open.
        bend: Set bend offset on guides having at least three points, each component -0.5 to 0.5.
        clear_comb: Remove selected strokes without moving handles.
        guides: One or more distinct guide indices for handle, comb or lock edits.
        layer: Omit for the layer list. Use an exact layer name to inspect or edit.
        length_delta: Add to the current comb length. Native length is limited to 0.65 through 1.45.
        locked: Set protection for these guides on both sides in a separate call. Unlock before editing or resetting. Locks require recipe version 6.
        mirror: Reflect the new comb stroke or reset on the opposite side.
        numbers: Layer control names to numbers. Null restores one control.
        reset: Restore all settings and handles of this layer.
        side: Wearer's side. Default linked. Select one side to comb a mirrored lock.
        sweep: Add this comb stroke across the selected guides, each component -1 to 1.
        tip: Set tip offset in head heights, each component -0.5 to 0.5.
        """
        return self._run('character_studio_groom', {"recipe": recipe, "bend": bend, "clearComb": clear_comb, "guides": guides, "layer": layer, "lengthDelta": length_delta, "locked": locked, "mirror": mirror, "numbers": numbers, "reset": reset, "side": side, "sweep": sweep, "tip": tip})

    def character_studio_fit(self, *, recipe: Mapping[str, Any], action: Literal["pose", "measure", "ease", "motion", "refine", "wear", "arm", "hem", "reset", "strength"] | None = None, all_frames: bool | None = None, amount: float | None = None, bend: float | None = None, budget_mm: float | None = None, coverage: Literal["frame", "keys", "sample", "all"] | None = None, frame: int | None = None, garment: Literal["shirt", "jacket", "boots", "gloves"] | None = None, hem_room_mm: int | None = None, lift: float | None = None, limit_mm: float | None = None, region: Literal["Left sleeve", "Right sleeve", "Torso", "Hip / hem"] | None = None, side: Literal["left", "right"] | None = None) -> Any:
        """Inspect fitted clothing and compare native corrections on a draft. A proposed recipe is separate. Review the measurements and preview before keeping it. Nothing in the project changes.

        recipe: Complete editable draft returned by character_studio_recipe or character_studio_open.
        action: Default pose. Measure one frame, check clearance or review a native correction.
        all_frames: For measure and wear, check all frames instead of training frames.
        amount: For strength, scale an existing fit from 0 to 1.
        bend: Wrist bend adjustment in degrees.
        budget_mm: Pose adjustment budget, 1 to 10 mm. Default 6.
        coverage: Compare the chosen piece across playable frames. Default frame.
        frame: Playable frame for pose or hem, default zero.
        garment: For pose, request a local adjustment of one piece. Required for reset and strength.
        hem_room_mm: For hem, compare against this much opening in mm, 0 through 6.
        lift: Arm lift adjustment in degrees.
        limit_mm: Motion or wear offset limit, 2 to 16 mm. Default 14.
        region: Target one contact region of the chosen garment.
        side: For arm, wearer’s side.
        """
        return self._run('character_studio_fit', {"recipe": recipe, "action": action, "allFrames": all_frames, "amount": amount, "bend": bend, "budgetMM": budget_mm, "coverage": coverage, "frame": frame, "garment": garment, "hemRoomMM": hem_room_mm, "lift": lift, "limitMM": limit_mm, "region": region, "side": side})

    def character_studio_preview(self, *, recipe: Mapping[str, Any], azimuth: float | None = None, capture: bool | None = None, clay: bool | None = None, frame: int | None = None, hide_hair: bool | None = None, portrait_materials: bool | None = None, size: int | None = None, view: Literal["body", "portrait", "leftHand", "rightHand", "editFigure", "editPortrait", "editProfile"] | None = None, zoom: float | None = None) -> Any:
        """Measure a draft and preview its standing pose or exact motion frame. Returns a square PNG and numeric controls without changing the scene.

        recipe: Complete editable draft returned by character_studio_recipe or character_studio_open.
        azimuth: Degrees around the wearer. Default 0. Use -90 for editProfile, 0 for editFigure or 0 and ±35 for editPortrait.
        capture: Include the inline PNG. False reports only measurements and timing.
        clay: In editPortrait or editProfile, inspect the form in neutral clay without changing the materials.
        frame: Playable frame starting at zero. Omit for the standing pose.
        hide_hair: In editPortrait or editProfile, omit hair from the image and depth test. The recipe is unchanged.
        portrait_materials: Override portrait materials for this preview only. Omit to follow the recipe. False temporarily shows the plain materials.
        size: Square image side from 64 to 1024 pixels. Default 384.
        view: Camera crop. Default body. Editor views ignore standing posture and lock the camera. Omit frame for those views.
        zoom: Crop magnification from 0.5 to 3. Default 1.45 for editPortrait and editProfile, otherwise 1. Hands use fixed magnification.
        """
        return self._run('character_studio_preview', {"recipe": recipe, "azimuth": azimuth, "capture": capture, "clay": clay, "frame": frame, "hideHair": hide_hair, "portraitMaterials": portrait_materials, "size": size, "view": view, "zoom": zoom})

    def character_studio_export(self, *, accept_review: str | None = None, character: str | None = None, output_path: str | None = None, recipe: Mapping[str, Any] | None = None) -> Any:
        """Build and verify a rigged GLB for exactly one draft or scene character. Review the returned report with the person before calling again with approval and a new .glb destination.

        accept_review: Only after approval, return the exact review ID for this character and delivery report.
        character: Body or armature name or UUID from character_studio_inspect.
        output_path: New .glb file. Omit for in-memory verification and loss review.
        recipe: Complete editable draft returned by character_studio_recipe or character_studio_open.
        """
        return self._run('character_studio_export', {"acceptReview": accept_review, "character": character, "outputPath": output_path, "recipe": recipe})

    def character_studio_inspect(self, *, character: str | None = None) -> Any:
        """List human characters and Head II portraits. Give a characterID for body and joint measurements in meters, rig, face, clothing and clips. Give a portraitID for shape keys and photo fit. Supported portraits and their bodies report state.relightSkin. Changes nothing.

        character: Body or armature name or UUID. Inspection, paired photo fitting and skin relighting also accept a Head II mesh name or portraitID from character_studio_inspect.
        """
        return self._run('character_studio_inspect', {"character": character})

    def animal_add(self, *, name: str, animal: Literal["dog", "horse", "deer"] | None = None, antlers: bool | None = None, cannon: float | None = None, colors: Mapping[str, Any] | None = None, ears: float | None = None, fps: int | None = None, head: float | None = None, head_angle: float | None = None, height: float | None = None, hooves: bool | None = None, legs: float | None = None, length: float | None = None, mane: bool | None = None, moves: Sequence[Literal["idle", "walk", "trot", "run", "turnLeft", "turnRight"]] | None = None, neck: float | None = None, neck_angle: float | None = None, snout: float | None = None, speed: float | None = None, tail: float | None = None, tail_angle: float | None = None, tail_width: float | None = None, translation: Vector | None = None, turn_degrees: float | None = None, width: float | None = None) -> Any:
        """Add a four-legged game animal that is ready to move: a low-poly body of about 860 triangles with bones, weights, colors and clips for standing, walking, trotting, galloping and turning, in one undo step. Dog, horse and deer are the same body with other numbers. Start from the closest one and set a few more to get a fox, a wolf, a cow, a donkey or a pig. Feet stay where they step. The reply gives the speed in meters per second at which the game has to move the animal in each clip. It faces +Z and stands on the floor.

        name: Name of the animal. The armature is called '<name> Rig' and the clips '<name> Walk' and so on.
        animal: The animal to begin with. Default dog.
        antlers: Antlers on the head.
        cannon: How high the wrists and heels are, as a share of the leg, 0.3 to 0.65. Higher looks more like a runner. Default from the animal.
        ears: Length of the ears, 0.03 to 0.45. As a share of the shoulder height. Default from the animal.
        fps: Frames per second of the clips. Default 30.
        head: Length of the head, 0.18 to 0.6. As a share of the shoulder height. Default from the animal.
        head_angle: How far the nose points down, -20 to 75. In degrees. Default from the animal.
        height: Meters from the floor to the top of the shoulders, 0.12 to 20. Default 0.6 for a dog, 1.6 for a horse and 1.05 for a deer.
        hooves: Hooves in place of paws. It also changes how the animal walks and gallops.
        legs: Floor to elbow, 0.32 to 0.68. As a share of the shoulder height. Default from the animal.
        length: Hip joint to shoulder joint, 0.5 to 1.4. As a share of the shoulder height. Default from the animal.
        mane: A mane and a long tail of hair.
        moves: One clip for each. Default all of them. idle, walk, trot and run loop. run is a gallop. turnLeft and turnRight are a quarter turn on the spot.
        neck: Length of the neck, 0.12 to 0.9. As a share of the shoulder height. Default from the animal.
        neck_angle: How steeply the neck stands, 0 to 80. In degrees. Default from the animal.
        snout: The part of the head in front of the eyes, 0.25 to 0.7. Default from the animal.
        speed: Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs.
        tail: Length of the tail, 0.05 to 1. As a share of the shoulder height. Default from the animal.
        tail_angle: How far the tail points down, -80 to 85. In degrees. Default from the animal.
        tail_width: 0.3 is thin, 1 ordinary, 3 very bushy. Default from the animal.
        translation: Where it stands, in meters. Omit to find open floor space near the origin. Pass [0, 0, 0] to force the origin.
        turn_degrees: Turn to the left, seen from above. Default 0, facing +Z.
        width: 0.6 is thin, 1 ordinary, 1.8 very broad. Default from the animal.
        """
        return self._run('animal_add', {"name": name, "animal": animal, "antlers": antlers, "cannon": cannon, "colors": colors, "ears": ears, "fps": fps, "head": head, "headAngle": head_angle, "height": height, "hooves": hooves, "legs": legs, "length": length, "mane": mane, "moves": moves, "neck": neck, "neckAngle": neck_angle, "snout": snout, "speed": speed, "tail": tail, "tailAngle": tail_angle, "tailWidth": tail_width, "translation": translation, "turnDegrees": turn_degrees, "width": width})

    def animal_shape(self, *, skeleton: str, animal: Literal["dog", "horse", "deer"] | None = None, antlers: bool | None = None, cannon: float | None = None, colors: Mapping[str, Any] | None = None, ears: float | None = None, head: float | None = None, head_angle: float | None = None, height: float | None = None, hooves: bool | None = None, legs: float | None = None, length: float | None = None, mane: bool | None = None, neck: float | None = None, neck_angle: float | None = None, snout: float | None = None, tail: float | None = None, tail_angle: float | None = None, tail_width: float | None = None, width: float | None = None) -> Any:
        """Change the shape, size or colors of an animal from animal_add in one undo step. What you leave out stays as it is. Naming an animal starts again from its usual numbers. The animal keeps its place, bones, materials and clips, and its moves are made again for the new legs, so read the new speeds in the reply. Edits by hand on its mesh are lost.

        skeleton: Name or UUID of the animal or its armature.
        animal: Start again from the usual shape, size and colors of this animal.
        antlers: Antlers on the head.
        cannon: How high the wrists and heels are, as a share of the leg, 0.3 to 0.65. Higher looks more like a runner. Default from the animal.
        ears: Length of the ears, 0.03 to 0.45. As a share of the shoulder height. Default from the animal.
        head: Length of the head, 0.18 to 0.6. As a share of the shoulder height. Default from the animal.
        head_angle: How far the nose points down, -20 to 75. In degrees. Default from the animal.
        height: Meters from the floor to the top of the shoulders, 0.12 to 20. Default 0.6 for a dog, 1.6 for a horse and 1.05 for a deer.
        hooves: Hooves in place of paws. It also changes how the animal walks and gallops.
        legs: Floor to elbow, 0.32 to 0.68. As a share of the shoulder height. Default from the animal.
        length: Hip joint to shoulder joint, 0.5 to 1.4. As a share of the shoulder height. Default from the animal.
        mane: A mane and a long tail of hair.
        neck: Length of the neck, 0.12 to 0.9. As a share of the shoulder height. Default from the animal.
        neck_angle: How steeply the neck stands, 0 to 80. In degrees. Default from the animal.
        snout: The part of the head in front of the eyes, 0.25 to 0.7. Default from the animal.
        tail: Length of the tail, 0.05 to 1. As a share of the shoulder height. Default from the animal.
        tail_angle: How far the tail points down, -80 to 85. In degrees. Default from the animal.
        tail_width: 0.3 is thin, 1 ordinary, 3 very bushy. Default from the animal.
        width: 0.6 is thin, 1 ordinary, 1.8 very broad. Default from the animal.
        """
        return self._run('animal_shape', {"skeleton": skeleton, "animal": animal, "antlers": antlers, "cannon": cannon, "colors": colors, "ears": ears, "head": head, "headAngle": head_angle, "height": height, "hooves": hooves, "legs": legs, "length": length, "mane": mane, "neck": neck, "neckAngle": neck_angle, "snout": snout, "tail": tail, "tailAngle": tail_angle, "tailWidth": tail_width, "width": width})

    def animal_moves(self, *, skeleton: str, fps: int | None = None, moves: Sequence[Literal["idle", "walk", "trot", "run", "turnLeft", "turnRight"]] | None = None, name: str | None = None, replace: bool | None = None, speed: float | None = None) -> Any:
        """Make the moves of an animal from animal_add again, at another pace or frame rate, or add ones it does not have yet, in one undo step. Check any clip with motion_check. For people, use character_moves.

        skeleton: Name or UUID of the animal or its armature.
        fps: Frames per second of the clips. Default 30.
        moves: One clip for each. Default all of them. idle, walk, trot and run loop. run is a gallop. turnLeft and turnRight are a quarter turn on the spot.
        name: First word of the clip names. Default the name of the animal.
        replace: Make clips anew that already have these names. Default false.
        speed: Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs.
        """
        return self._run('animal_moves', {"skeleton": skeleton, "fps": fps, "moves": moves, "name": name, "replace": replace, "speed": speed})

    def character_hair(self, *, character: str, color: str | None = None, curl: float | None = None, darkness: float | None = None, density: float | None = None, finish: Literal["locks", "cards", "strands"] | None = None, layers: Sequence[Mapping[str, Any]] | None = None, length: float | None = None, mess: float | None = None, over_eyes: float | None = None, part: float | None = None, picture: Mapping[str, Any] | None = None, ribbon_color: str | None = None, seed: int | None = None, shine_height: float | None = None, shine_strength: float | None = None, stiffness: float | None = None, style: Literal["short", "swept", "spiky", "curly", "bob", "long", "ponytail", "bun", "braid", "twin_braids", "flowing", "layered", "high_ponytail", "ribbon_braids"] | None = None, swing: float | None = None, volume: float | None = None) -> Any:
        """Give a character hair that fits its head, follows it in every clip and goes out to games with it. Call it again to change that hair. One undo step.

        character: Name or UUID of the character, its armature or its hair.
        color: Such as #6b3a1e. It also colors the painted scalp and, unless they have a color of their own, the brows. Default: the hair color of the character.
        curl: 0 straight to 1 curly.
        darkness: For drawn styles: how dark the gaps between locks, roots and undersides are, from 0 like the hair to 1 black. A new drawn style has 0.55.
        density: 0.3 to 4, where 1 is usual. More locks need more triangles.
        finish: Default locks: solid forms of 900 to 2,600 triangles for low-poly characters. cards: strips with a picture of strands, for detailed game characters. strands: fine hairs for close-ups, which game files do not contain.
        layers: Changes the layers of a drawn style, in this order. What you leave out stays. Call the tool with only character to list all layers with their guides.
        length: 0.3 to 3, where 1 is usual for the style.
        mess: 0 tidy to 1 wild.
        over_eyes: For drawn styles: how much of the eyes the hair may cover. 0 ends every lock above them or bends it around them, 1 lets it fall as drawn. Default 0.3.
        part: Where the hair parts: -1 at the character's right, 0 in the middle, 1 at the left.
        ribbon_color: For drawn styles: the color of the ribbons, such as #8c0f1e.
        seed: Another number lays the locks a little differently.
        shine_height: For drawn styles: how high the band of light runs, from 0 over the fringe to 1 near the top of the head. A new drawn style has 0.25. Each layer says with shine how wide it is there.
        shine_strength: For drawn styles: how bright the band of light is, from 0 like the hair to 1 white. A new drawn style has 0.65.
        stiffness: For drawn styles: 0 is loose and slow, 1 springy and quick. Default 0.35.
        style: The cut. Default short. Another style brings its own curl, mess and part. twin_braids, flowing, layered, high_ponytail, ribbon_braids are drawn in layers of pointed locks and braids, for anime and game characters.
        swing: For drawn styles: how far braids and long locks swing behind the head. 0 keeps them fixed to it and gives them no bones, 1 swings freely. Default 0.7.
        volume: 0.3 to 2.5, where 1 is usual for the style.
        """
        return self._run('character_hair', {"character": character, "color": color, "curl": curl, "darkness": darkness, "density": density, "finish": finish, "layers": layers, "length": length, "mess": mess, "overEyes": over_eyes, "part": part, "picture": picture, "ribbonColor": ribbon_color, "seed": seed, "shineHeight": shine_height, "shineStrength": shine_strength, "stiffness": stiffness, "style": style, "swing": swing, "volume": volume})

    def character_dress(self, *, character: str, boot_shape: Literal["soft", "heeled"] | None = None, color: str | None = None, length: float | None = None, looseness: float | None = None, outfit: Literal["everyday", "explorer", "rider", "winter"] | None = None, pieces: Sequence[Literal["trousers", "shirt", "boots", "jacket", "hat", "gloves"]] | None = None, replace: bool | None = None, shirt_shape: Literal["plain", "blouse"] | None = None, sleeves: float | None = None, take_off: Sequence[Literal["trousers", "shirt", "boots", "jacket", "hat", "gloves"]] | None = None, triangles: int | None = None, trim: str | None = None) -> Any:
        """Dress a character in clothes that fit its body, bend with it and go out to games with it. Call it again to change them. Replies where skin shows in its clips. One undo step.

        character: Name or UUID of the character, its armature or a piece of its clothing.
        boot_shape: For boots. soft follows the foot on a flat sole. heeled has a block heel, a slim ankle and a worn toe.
        color: Such as #6b3a1e. Default: the colors of the outfit, or of the project palette.
        length: 0.3 to 1.2, where 1 is usual: the hem of a shirt or jacket, the legs of trousers, the height of boots, the brim of a hat, how far gloves reach up the arm.
        looseness: 0 close to the body to 1 wide.
        outfit: Clothes that go together. everyday: T-shirt, trousers, low boots. explorer: trousers, shirt, boots, jacket, hat. rider and winter: a jacket and boots, no hat.
        pieces: Pieces to put on, or to change when they are worn. The settings below go to these, or to all it wears when none is named.
        replace: True takes off everything that is not named here. Default false.
        shirt_shape: For a shirt. plain hangs at the hips. blouse tucks the hem into a bodice and adds a gathered button front.
        sleeves: For a shirt or jacket: 0 to 1. 0.25 is a T-shirt, 1 ends at the wrist. For gloves, how much of the fingers they cover: 0 ends at the knuckles, 0.2 below the first joint, 1 covers the tips. Free fingers need full hands.
        take_off: Pieces to take off.
        triangles: A limit for all clothes together. If it is too small, the reply names the smallest that works.
        trim: The color of collars, cuffs, soles and hat bands.
        """
        return self._run('character_dress', {"character": character, "bootShape": boot_shape, "color": color, "length": length, "looseness": looseness, "outfit": outfit, "pieces": pieces, "replace": replace, "shirtShape": shirt_shape, "sleeves": sleeves, "takeOff": take_off, "triangles": triangles, "trim": trim})

    def game_set_looks(self, *, game: str | None = None, pieces: Sequence[Literal["tree", "pine", "palm", "cactus", "bareTree", "rock", "crystal", "chest", "lantern", "barrel", "crate", "mushroom", "signpost", "fence", "hut", "dome", "antenna", "coral", "column"]] | None = None, theme: Literal["forest", "desert", "pirate", "snow", "spooky", "castle", "farm", "magic", "space", "sea"] | None = None, width: int | None = None) -> Any:
        """Start here for a whole set of matching game assets. Give the game in one sentence and get the same five pieces drawn in three looks, to show to the person and let them choose. Changes nothing. Then build with game_set_build.

        game: The game in a sentence, such as "a cozy pirate island with barrels".
        pieces: Exactly these ready pieces, repeats allowed. Default: five that suit the place.
        theme: The kind of place. Default: what the sentence says.
        width: Width of each picture, 160 to 1024. Default 480.
        """
        return self._run('game_set_looks', {"game": game, "pieces": pieces, "theme": theme, "width": width})

    def game_set_build(self, *, game: str | None = None, island: bool | None = None, look: Literal["storybook", "clean", "tale"] | None = None, pieces: Sequence[Literal["tree", "pine", "palm", "cactus", "bareTree", "rock", "crystal", "chest", "lantern", "barrel", "crate", "mushroom", "signpost", "fence", "hut", "dome", "antenna", "coral", "column"]] | None = None, seed: int | None = None, style: Mapping[str, Any] | None = None, theme: Literal["forest", "desert", "pirate", "snow", "spooky", "castle", "farm", "magic", "space", "sea"] | None = None) -> Any:
        """Build a matching set in the chosen look: separate objects that share materials and a palette, with detail levels and collision. Replies with the game check and the rules of the look, so that you can build more pieces that fit. With only look or style, the set that is there changes. Works for any theme: give style your own colors and proportions, and add pieces of your own with the set's materials. One undo step.

        game: The game in a sentence, such as "a cozy pirate island with barrels".
        island: Stand a new set on a small island with a camera, for a good picture, and at sea with water and sky. It has a collection of its own. Default false.
        look: storybook: round and chunky. clean: few crisp faces. tale: tall, thin and crooked. Default storybook, or the look the set has.
        pieces: Exactly these ready pieces, repeats allowed. Default: five that suit the place.
        seed: Another number gives other variants of the same pieces. Default 1.
        style: Your own changes to the look. What you leave out stays.
        theme: The kind of place. Default: what the sentence says.
        """
        return self._run('game_set_build', {"game": game, "island": island, "look": look, "pieces": pieces, "seed": seed, "style": style, "theme": theme})

    def game_set_check(self, *, objects: Sequence[str] | None = None) -> Any:
        """Read the look of the set as rules (materials, colors, thickness, edge widths, triangle budget) and see which pieces don't fit it and why. Call it before you build a piece of your own, and again afterwards.

        objects: Default: the set and everything in its collection.
        """
        return self._run('game_set_check', {"objects": objects})

    def character_face(self, *, character: str, amount: float | None = None, blush: float | None = None, brow_arch: float | None = None, brow_height: float | None = None, brow_thickness: float | None = None, brow_tilt: float | None = None, cheeks: float | None = None, chin: float | None = None, definition: float | None = None, eye_height: float | None = None, eye_level: float | None = None, eye_spacing: float | None = None, eye_tilt: float | None = None, eye_width: float | None = None, face_length: float | None = None, face_width: float | None = None, highlight: float | None = None, iris: float | None = None, jaw: float | None = None, lash_tips: float | None = None, lashes: float | None = None, lip_color: float | None = None, lips: float | None = None, look: Literal["calm", "smirk", "fierce"] | None = None, lower_lashes: float | None = None, mouth_level: float | None = None, mouth_width: float | None = None, nose_level: float | None = None, nose_shade: float | None = None, nose_size: float | None = None, preset: Literal["classic", "fighter", "gentle", "resolute", "defiant", "atelier"] | None = None, reset: bool | None = None, upper_lid: float | None = None) -> Any:
        """Pass only character to read its face settings, matching preset, look and amount without editing. Shape an anime face, jaw, eyes, lashes, brows, nose and mouth or give it a look. Changes made by hand stay. One undo step per edit.

        character: Name or UUID of a character with an anime face, or of its armature. Make one with character_add and faceStyle anime.
        amount: How strong the look is, 0 to 1. Default 1.
        blush: -1 to 1, 0 is the plain style. No blush, or strong, warm cheeks.
        brow_arch: -1 to 1, 0 is the plain style. Straight strokes, or brows with a high arch.
        brow_height: -1 to 1, 0 is the plain style. Brows closer to the eyes, or higher.
        brow_thickness: -1 to 1, 0 is the plain style. Thinner or stronger brows.
        brow_tilt: -1 to 1, 0 is the plain style. Inner ends up and worried, or down and stern.
        cheeks: -1 to 1, 0 is the plain style. Flatter or fuller cheeks.
        chin: -1 to 1, 0 is the plain style. A chin that steps back, or one that comes forward.
        definition: -1 to 1, 0 is the plain style. Soften the face or bring out the cheekbones, eyelids, irises, nose and lip contours.
        eye_height: -1 to 1, 0 is the plain style. Eyes nearly closed, or wide open.
        eye_level: -1 to 1, 0 is the plain style. Eyes lower or higher in the face.
        eye_spacing: -1 to 1, 0 is the plain style. Eyes closer together, or farther apart.
        eye_tilt: -1 to 1, 0 is the plain style. Outer corners lower and gentle, or higher and sharp.
        eye_width: -1 to 1, 0 is the plain style. Narrower or wider eyes.
        face_length: -1 to 1, 0 is the plain style. Shorter and younger, or longer and more grown-up.
        face_width: -1 to 1, 0 is the plain style. Narrower or wider at the cheekbones.
        highlight: -1 to 1, 0 is the plain style. No lights in the eyes, or large ones and a shining iris.
        iris: -1 to 1, 0 is the plain style. A smaller or larger iris.
        jaw: -1 to 1, 0 is the plain style. A slim jaw, or a broad, strong one.
        lash_tips: -1 to 1, 0 is the plain style. One clean line, or single pointed lashes at its end.
        lashes: -1 to 1, 0 is the plain style. No lashes, or long and thick ones.
        lip_color: -1 to 1, 0 is the plain style. Lips in the color of the skin, or painted ones.
        lips: -1 to 1, 0 is the plain style. A thin line, or full lips.
        look: An expression, set with the face sliders. calm puts every slider back to its middle.
        lower_lashes: -1 to 1, 0 is the plain style. Nothing under the eye, or a strong line with small lashes.
        mouth_level: -1 to 1, 0 is the plain style. The mouth lower or higher.
        mouth_width: -1 to 1, 0 is the plain style. A smaller or wider mouth.
        nose_level: -1 to 1, 0 is the plain style. The nose lower or higher.
        nose_shade: -1 to 1, 0 is the plain style. Only a small mark, or a whole shaded side.
        nose_size: -1 to 1, 0 is the plain style. A smaller or larger nose.
        preset: A face to start from. classic: calm. fighter: bold lids, strong brows, confident. gentle: open, soft eyes. resolute: focused gaze and defined lips. defiant: narrow eyes, low brows and wide red lips. atelier: defined cheeks, a shaded nose and low angled brows. The settings below change it further.
        reset: True starts from the plain style before the settings below are used. Default false: what is not named stays.
        upper_lid: -1 to 1, 0 is the plain style. A light, round upper lid, or a heavy, flat one.
        """
        return self._run('character_face', {"character": character, "amount": amount, "blush": blush, "browArch": brow_arch, "browHeight": brow_height, "browThickness": brow_thickness, "browTilt": brow_tilt, "cheeks": cheeks, "chin": chin, "definition": definition, "eyeHeight": eye_height, "eyeLevel": eye_level, "eyeSpacing": eye_spacing, "eyeTilt": eye_tilt, "eyeWidth": eye_width, "faceLength": face_length, "faceWidth": face_width, "highlight": highlight, "iris": iris, "jaw": jaw, "lashTips": lash_tips, "lashes": lashes, "lipColor": lip_color, "lips": lips, "look": look, "lowerLashes": lower_lashes, "mouthLevel": mouth_level, "mouthWidth": mouth_width, "noseLevel": nose_level, "noseShade": nose_shade, "noseSize": nose_size, "preset": preset, "reset": reset, "upperLid": upper_lid})

    def move_transfer(self, *, to: str, clip: str | None = None, dry_run: bool | None = None, end_frame: int | None = None, faces_forward: bool | None = None, fps: int | None = None, from_: str | None = None, loops: bool | None = None, matches: Sequence[Mapping[str, Any]] | None = None, name: str | None = None, path: str | None = None, plant_feet: bool | None = None, replace: bool | None = None, start_frame: int | None = None, tempo: Literal["natural", "recorded"] | None = None, travel: Literal["keep", "onTheSpot", "overGround"] | None = None) -> Any:
        """Bring a move from one armature to another, or from a motion file (BVH, FBX, GLB, USD) or a video of one person (MP4, MOV), in one call and one undo step. Works across other proportions, other bone names and another rest pose. Planted feet stay planted, hands and head keep their direction, a two-handed grip holds, and the pace suits the new legs. The reply lists which bone follows which, the speed in meters per second at which the game has to move the character, and what a motion check finds. If a bone was matched wrongly, call again with 'matches' and 'replace'. Set 'dryRun' to see the matches without changing anything.

        to: Name or UUID of the armature that gets the move, or of the mesh that follows it.
        clip: Name or UUID of the move. Needed when the source has more than one.
        dry_run: Only tell how the bones match and what the result would be. Default false.
        end_frame: Last frame of the source to use. Default its last.
        faces_forward: Turn the move so that it begins the way the character faces. Default true.
        fps: Frames per second of the new clip. Default as in the source, up to 60.
        from_: Name or UUID of the armature that has the move, or of its mesh. Can be left out when only one armature is moved by 'clip'.
        loops: Whether the move starts again. By default the clip or its poses tell.
        matches: Corrections. All other bones are matched by name and by the shape of the skeleton.
        name: Name of the new clip. Default the character and the move, such as 'Friend Walk'.
        path: Motion file to use instead of 'from': .bvh, .fbx, .glb, .gltf, .usd, .usda, .usdc or .usdz. Its figure is not added to the project. Or a video: .mp4, .mov or .m4v of up to 60 seconds, with one person, the whole body in view and a camera that stands still. It is read on this Mac only, about as long as a few times its length. Video is a trial: look at the result.
        plant_feet: Hold standing feet to the floor. Default true.
        replace: Make a clip anew that already has this name. Default false.
        start_frame: First frame of the source to use, or first picture of a video, from 0. Default its first.
        tempo: natural lets short legs take quicker steps, as gravity has it. recorded keeps every moment at its time. Default natural.
        travel: keep leaves the way over the ground as in the source. onTheSpot is for games that move the character themselves. overGround really walks. Default keep.
        """
        return self._run('move_transfer', {"to": to, "clip": clip, "dryRun": dry_run, "endFrame": end_frame, "facesForward": faces_forward, "fps": fps, "from": from_, "loops": loops, "matches": matches, "name": name, "path": path, "plantFeet": plant_feet, "replace": replace, "startFrame": start_frame, "tempo": tempo, "travel": travel})

    def rig_animate(self, *, clip: str, keys: Sequence[Mapping[str, Any]], skeleton: str, fps: int | None = None, loop_frame: int | None = None, smooth: bool | None = None) -> Any:
        """Animate an armature with a whole list of poses in one undo step, such as an idle, a walk cycle, a run or an attack. Every key is a full pose measured from rest, so keys never add up. A key without moves stands at rest. Moves apply in order, and a turned bone takes its children along. The clip is added if the project has none by that name. In one that exists, the new keys replace those of the same bones between your first and last frame. In a walk, mark the foot flat in every key where it stands. For a cycle give loopFrame, and use mirrorOf for the opposite step. Example keys: [{"frame":0,"moves":[{"bone":"Thigh.L","axis":[1,0,0],"degrees":-25},{"bone":"Thigh.R","axis":[1,0,0],"degrees":25}]},{"frame":12,"mirrorOf":0}] with loopFrame 24.

        clip: Clip name, such as Walk.
        keys: The poses, 1 to 200.
        skeleton: Armature name or UUID.
        fps: Frames per second of a new clip. Default 24.
        loop_frame: The clip starts again at this frame, where the first pose returns.
        smooth: Curve through the keys. Default true. False moves evenly from key to key.
        """
        return self._run('rig_animate', {"clip": clip, "keys": keys, "skeleton": skeleton, "fps": fps, "loopFrame": loop_frame, "smooth": smooth})

    def motion_to_keys(self, *, action: Literal["list", "preview", "apply"], objects: Sequence[str], afterwards: Literal["switch_off", "remove"] | None = None, clip: str | None = None, end_frame: int | None = None, every_frame: bool | None = None, other_clips: bool | None = None, sources: Sequence[Literal["rules", "bones", "drivers", "blinking", "physics"]] | None = None, start_frame: int | None = None, tolerance_mm: float | None = None) -> Any:
        """Turn what moves objects and bones (constraints, attachments, drivers, goals, physics) into plain keys that look the same on every frame.

        action: list says what moves the objects. preview works out the keys and changes nothing. apply does it in one undo step.
        objects: Objects to free. A character includes its bones.
        afterwards: What happens to constraints, goals and physics. Drivers are always removed. Default switch_off.
        clip: Animation name or ID. Default the active one. Without any animation, one is made.
        end_frame: Last frame. Default the end of the animation.
        every_frame: true sets a key on every frame and ignores toleranceMM.
        other_clips: Also write keys into the other animations that would change. Default true.
        sources: Only these kinds: rules are constraints and attachments, bones are goals and bone rules. Default all that list shows, except blinking, which becomes keys only when named here.
        start_frame: First frame. Default the start of the animation. Outside the frames only the objects' own keys play.
        tolerance_mm: How far anything may be from where it was, in mm. At least 0.01. Default 1. Larger means fewer keys.
        """
        return self._run('motion_to_keys', {"action": action, "objects": objects, "afterwards": afterwards, "clip": clip, "endFrame": end_frame, "everyFrame": every_frame, "otherClips": other_clips, "sources": sources, "startFrame": start_frame, "toleranceMM": tolerance_mm})

    def animation_curves(self, *, clip: str | None = None, keys: bool | None = None, object: str | None = None) -> Any:
        """List the animation curves of a clip: position, rotation, scale, bones, shape weights, light, camera, and property curves of materials, modifiers and more. Reports each curve's keys, handles, eases, modifiers and what follows the keys. Use the returned UUIDs with animation_edit.

        clip: Clip name or UUID, defaults to active.
        keys: List every key. Default true. At most 5000 keys are listed.
        object: Only curves of this object, skeleton or material (name or UUID).
        """
        return self._run('animation_curves', {"clip": clip, "keys": keys, "object": object})

    def animation_edit(self, *, operation: Literal["move", "scaleTime", "handle", "interpolation", "ease", "delete", "copy", "duplicate", "cut", "modifiers", "extrapolation", "insert", "editableCopy"], aligned: bool | None = None, axes: Sequence[int] | None = None, axis: int | None = None, bone: str | None = None, channel: Literal["position", "rotation", "scale", "constraintInfluence", "locationX", "locationY", "locationZ", "scaleX", "scaleY", "scaleZ", "lightIntensity", "lightRed", "lightGreen", "lightBlue", "cameraFocalLength", "cameraSensorWidth", "cameraSensorHeight", "cameraShiftX", "cameraShiftY", "cameraFocusDistance", "cameraFStop", "baseRed", "baseGreen", "baseBlue", "opacity", "roughness", "metallic", "emissionRed", "emissionGreen", "emissionBlue", "jointX", "jointY", "jointZ", "shapeWeight", "faceControlX", "faceControlY", "bevelWidth", "thickness", "deformFactor", "modifierNumber", "geometryInput", "shaderInput", "custom"] | None = None, clip: str | None = None, curves: Sequence[str] | None = None, direction: Literal["easeIn", "easeOut", "easeInOut"] | None = None, ease: Literal["none", "sine", "cubic", "back", "bounce", "elastic"] | None = None, element: str | None = None, extrapolation: Literal["constant", "cycle", "pingPong", "continueSlope", "cycleOffset"] | None = None, factor: float | None = None, frame: float | None = None, frames: float | None = None, from_frame: float | None = None, interpolation: Literal["step", "linear", "cubicHermite"] | None = None, key: str | None = None, keys: Sequence[str] | None = None, modifiers: Sequence[Mapping[str, Any]] | None = None, new_value: Any | None = None, object: str | None = None, pivot_frame: float | None = None, side: Literal["incoming", "outgoing"] | None = None, slope: float | None = None, to_clip: str | None = None, to_frame: float | None = None, to_object: str | None = None, to_time_frame: float | None = None, value: float | None = None, weight: float | None = None) -> Any:
        """Edit keys and curves as one undo step. Choose keys with keys, or with any of object, curves, fromFrame and toFrame. move shifts time and value, scaleTime stretches time about pivotFrame, handle turns one curve handle, interpolation sets step, linear or cubicHermite, ease shapes the segments that start at the keys, delete removes keys. copy places the keys at toTimeFrame, also on another object or clip. duplicate shifts copies by frames. cut is copy and removes the originals. modifiers and extrapolation set one curve as a whole. Moved and pasted keys replace other keys at the same time. insert sets the exact value at a frame, either on one curve named in curves, or on object with channel, which starts the curve when there is none. editableCopy makes and activates a copy of the whole clip, for clips that animation_curves reports as readOnly because physics made them. Their markers can be edited and are shared with sourceClip.

        operation: Operation
        aligned: handle: turn the other handle too. Default true.
        axes: move: axes the value applies to, 0 to 2. Default all.
        axis: handle: 0 for X or a single value, 1 for Y, 2 for Z.
        bone: insert with channel: bone name or UUID. object then names the skeleton.
        channel: insert without curves: position, rotation or scale of the object or of bone, or a single value of the object, skeleton or material.
        clip: Clip name or UUID, defaults to active.
        curves: Curve UUIDs, or labels such as Position.
        direction: ease: where it acts. Default easeInOut.
        ease: ease: shape. none makes the speed even. back and elastic overshoot.
        element: insert with channel: UUID of the constraint, shape key, modifier or node graph that holds the value.
        extrapolation: What the curve does outside its keys. Rotation takes constant, cycle and pingPong.
        factor: scaleTime: above 0. 2 is half the speed.
        frame: insert: frame of the key.
        frames: move, duplicate: frames to shift by, may be a fraction.
        from_frame: First frame of the chosen keys.
        interpolation: insert (default linear), interpolation
        key: insert with channel geometryInput, shaderInput or custom: name of the input or property.
        keys: Key UUIDs from animation_curves.
        modifiers: The curve's modifiers, applied top to bottom. {type: affine, scale, offset}, {type: limit, minimum, maximum}, {type: wave, amplitude, hertz}, {type: noise, amplitude, hertz, seed} or {type: stepped, frames}. Rotation takes stepped only.
        new_value: insert: a number, or [x, y, z]. Rotation takes three angles in degrees.
        object: Choose keys of this object, skeleton or material (name or UUID).
        pivot_frame: scaleTime: frame that stays in place.
        side: handle: side of the key
        slope: handle: units a second.
        to_clip: copy, cut: another clip name or UUID.
        to_frame: Last frame of the chosen keys.
        to_object: copy, cut: another object name or UUID. Bones and shapes match by name.
        to_time_frame: copy, cut: frame of the first pasted key.
        value: move: amount added to the value. Degrees for rotation.
        weight: handle: share of the segment it spans, 0 to 1. Default a third.
        """
        return self._run('animation_edit', {"operation": operation, "aligned": aligned, "axes": axes, "axis": axis, "bone": bone, "channel": channel, "clip": clip, "curves": curves, "direction": direction, "ease": ease, "element": element, "extrapolation": extrapolation, "factor": factor, "frame": frame, "frames": frames, "fromFrame": from_frame, "interpolation": interpolation, "key": key, "keys": keys, "modifiers": modifiers, "newValue": new_value, "object": object, "pivotFrame": pivot_frame, "side": side, "slope": slope, "toClip": to_clip, "toFrame": to_frame, "toObject": to_object, "toTimeFrame": to_time_frame, "value": value, "weight": weight})

    def animation_markers(self, *, operation: Literal["inspect", "add", "update", "remove"], camera: str | None = None, clip: str | None = None, frame: float | None = None, marker: str | None = None, name: str | None = None) -> Any:
        """List, add, change or remove timeline markers. A marker may bind a camera: from its frame on, the shot uses that camera. Every answer lists all markers, and the shot camera when frame is given.

        operation: Operation
        camera: Camera name or UUID to bind. An empty string removes the camera.
        clip: Clip name or UUID, defaults to active.
        frame: Frame of the marker, or for inspect the frame whose shot camera to report.
        marker: update, remove: marker UUID or name.
        name: Marker name.
        """
        return self._run('animation_markers', {"operation": operation, "camera": camera, "clip": clip, "frame": frame, "marker": marker, "name": name})

    def animation_strips(self, *, operation: Literal["inspect", "add", "set", "move", "trim", "fade", "split", "duplicate", "delete", "mute", "muteLayer", "soloLayer", "renameLayer", "editKeys"], backwards: bool | None = None, blend: Literal["replace", "add", "subtract", "multiply"] | None = None, clip: str | None = None, edge: Literal["start", "end"] | None = None, end: float | None = None, fade_in: float | None = None, fade_out: float | None = None, frame: float | None = None, frames: float | None = None, from_object: str | None = None, layer: str | None = None, layers: int | None = None, muted: bool | None = None, name: str | None = None, on: bool | None = None, repeats: int | None = None, rises: bool | None = None, source: str | None = None, source_end: float | None = None, source_start: float | None = None, speed: float | None = None, start: float | None = None, strength: float | None = None, strips: Sequence[str] | None = None, to_object: str | None = None) -> Any:
        """Edit the strips and layers of a clip, each call as one undo step. A strip plays a clip inside this one. Layers are listed from the bottom up, and higher ones cover or blend with lower ones. inspect lists everything. add plays source on a layer, or on a new top layer. set changes exact values. For a crossfade let two strips on one layer overlap with move, then give the later one a fade at its start. editKeys isolates one strip so that its source clip can be edited, and without strips ends that.

        operation: Operation
        backwards: set: play the source backwards.
        blend: set: how it meets the layers below.
        clip: Clip name or UUID, defaults to active.
        edge: trim, fade: which end of the strip.
        end: set: last frame. The motion is stretched to fit.
        fade_in: set: frames.
        fade_out: set: frames.
        frame: add: first frame. trim: new frame of the edge. split: where to cut.
        frames: move, duplicate: frames to shift by. duplicate defaults to right after the originals. fade: length.
        from_object: set: object in the source whose motion is moved to toObject. An empty string plays everything again.
        layer: add, muteLayer, soloLayer, renameLayer: layer name or UUID.
        layers: move: layers up, or down when negative. One past the top makes a new layer.
        muted: set: leave the strip out.
        name: renameLayer: new name.
        on: mute, muteLayer, soloLayer: default true.
        repeats: set: 1 to 4096. Without speed the strip keeps its length, so more repeats play faster.
        rises: set: strength grows from nothing to full over the whole strip.
        source: add: name or UUID of the clip to play. A clip may play itself on top of its own keys.
        source_end: set: last frame of the source to play.
        source_start: set: first frame of the source to play.
        speed: set: 1 plays the source at its own speed, 2 twice as fast. Changes the end. Not together with end.
        start: set: first frame. The strip keeps its length.
        strength: set: 0 to 1.
        strips: Strip UUIDs from inspect. set, trim, fade and editKeys take one.
        to_object: set: object that takes the motion of fromObject.
        """
        return self._run('animation_strips', {"operation": operation, "backwards": backwards, "blend": blend, "clip": clip, "edge": edge, "end": end, "fadeIn": fade_in, "fadeOut": fade_out, "frame": frame, "frames": frames, "fromObject": from_object, "layer": layer, "layers": layers, "muted": muted, "name": name, "on": on, "repeats": repeats, "rises": rises, "source": source, "sourceEnd": source_end, "sourceStart": source_start, "speed": speed, "start": start, "strength": strength, "strips": strips, "toObject": to_object})

    def animation_clip(self, *, activate: bool | None = None, clip: str | None = None, end_frame: int | None = None, frame_rate: int | None = None, frame_rate_denominator: int | None = None, name: str | None = None, start_frame: int | None = None) -> Any:
        """Show, rename or retime a clip and make it the one that plays, as one undo step. Without settings it only reports. Every answer lists all clips.

        activate: Make this the clip that plays and that other tools use by default.
        clip: Clip name or UUID, defaults to active.
        end_frame: Last frame.
        frame_rate: Frames a second. Keys keep their times in seconds.
        frame_rate_denominator: For rates such as 30000/1001. Default 1.
        name: New name.
        start_frame: First frame.
        """
        return self._run('animation_clip', {"activate": activate, "clip": clip, "endFrame": end_frame, "frameRate": frame_rate, "frameRateDenominator": frame_rate_denominator, "name": name, "startFrame": start_frame})

    def image_add(self, *, cell_size: int | None = None, colors: Sequence[Sequence[str]] | None = None, name: str | None = None, path: str | None = None) -> Any:
        """Add an image to the project for use as a texture, from a PNG or JPEG file or as a color palette. To move finished objects with plain colors to one palette, use game_asset_palette. The reply gives the UV of the middle of every color. Then use build_steps: {"op":"material.texture","materialID":"Hero","channel":"baseColor","imageID":"Palette"}, and mesh.add with uvs. Example colors: [["#6b4a2f","#d9b38c"],["#2f5d3a","#e8e2d0"]].

        cell_size: Pixels per color, 1 to 256. Default 16.
        colors: Rows of colors from top to bottom, all of the same length, instead of a file.
        name: Name of the image. A file keeps its own name by default.
        path: Absolute path of a PNG or JPEG file, at most 16 MB and 8192 pixels a side.
        """
        return self._run('image_add', {"cellSize": cell_size, "colors": colors, "name": name, "path": path})

    def object_physics(self, *, action: Literal["apply", "remove", "inspect"], air_drag: float | None = None, angular_damping: float | None = None, angular_velocity: Vector | None = None, bend: float | None = None, bounce: float | None = None, enabled: bool | None = None, fabric: Literal["cotton", "silk", "denim", "leather", "rubber", "jelly"] | None = None, fabric_damping: float | None = None, friction: float | None = None, groups: Sequence[int] | None = None, kind: Literal["rigid", "obstacle", "cloth", "soft"] | None = None, linear_damping: float | None = None, mass: float | None = None, objects: Sequence[str] | None = None, pin_rule: Literal["none", "top", "bottom", "left", "right", "front", "back", "topCorners", "corners", "openEdges"] | None = None, pin_target: str | None = None, pins: Sequence[int] | None = None, release_frame: float | None = None, self_collision: bool | None = None, shape: Literal["automatic", "box", "sphere", "capsule", "cylinder", "hull", "mesh", "gameAsset"] | None = None, shear: float | None = None, starts_asleep: bool | None = None, stretch: float | None = None, thickness: float | None = None, velocity: Vector | None = None, volume: float | None = None) -> Any:
        """Make mesh objects fall and collide (rigid), stay as something to hit (obstacle), or behave as cloth or as a soft body that keeps its volume. apply starts from each object's present settings and changes only what you pass. remove takes objects out of physics. inspect reports settings, by default for every object with physics. Nothing moves until physics_simulate runs. Several objects change in one undo step.

        action: Operation
        air_drag: How strongly wind and air catch the surface, 0 to 10.
        angular_damping: Share of spin lost per second, 0 to 1.
        angular_velocity: Starting spin about the world axes, degrees per second.
        bend: Resistance to bending, 0 to 1.
        bounce: 0 does not bounce, 1 keeps all its speed.
        enabled: False keeps the settings but leaves the object out of the run.
        fabric: Cloth and soft bodies: starting stiffness, damping and air drag. Keeps pins, thickness and volume.
        fabric_damping: Share of inner motion lost per second, 0 to 1.
        friction: 0 is slippery, 1 grips. Up to 10.
        groups: Collision groups. Two objects collide when they share one. Default [1]. An empty list collides with nothing.
        kind: rigid falls and collides. obstacle pushes others, follows its own animation and is never pushed. cloth is a sheet. soft needs a closed mesh. Default rigid.
        linear_damping: Share of speed lost per second, 0 to 1.
        mass: Kilograms, for the whole object. Ignored for obstacles.
        objects: Mesh object names or UUIDs. Required for apply and remove.
        pin_rule: Pin points by place, seen in the world at the first physics frame: one side (left is -X, front is +Z), the two ends of the top edge, the four corners of a sheet, its open edges, or none.
        pin_target: Object that carries the pinned points. null keeps them on the cloth's own animation.
        pins: Vertex IDs that hold their place. Replaces the present pins. For one object. Use this or pinRule.
        release_frame: Follow the object's own keys until this frame, then fall with the speed it has. null releases it at the first frame.
        self_collision: Keep the surface from passing through itself.
        shape: Collision shape. automatic uses a hull for moving bodies and the exact surface for obstacles. mesh is for obstacles only. gameAsset uses the collision shapes of the object's Game Asset settings.
        shear: Resistance to skewing, 0 to 1.
        starts_asleep: Stay still until something touches it or a force is strong enough to move it.
        stretch: Resistance to stretching, 0 to 1.
        thickness: Gap in meters kept between the surface and anything it touches.
        velocity: Starting speed in world space, meters per second.
        volume: Soft bodies: 1 keeps the starting volume, above 1 inflates.
        """
        return self._run('object_physics', {"action": action, "airDrag": air_drag, "angularDamping": angular_damping, "angularVelocity": angular_velocity, "bend": bend, "bounce": bounce, "enabled": enabled, "fabric": fabric, "fabricDamping": fabric_damping, "friction": friction, "groups": groups, "kind": kind, "linearDamping": linear_damping, "mass": mass, "objects": objects, "pinRule": pin_rule, "pinTarget": pin_target, "pins": pins, "releaseFrame": release_frame, "selfCollision": self_collision, "shape": shape, "shear": shear, "startsAsleep": starts_asleep, "stretch": stretch, "thickness": thickness, "velocity": velocity, "volume": volume})

    def physics_joint(self, *, action: Literal["add", "update", "remove", "list"], axis: Vector | None = None, break_force: float | None = None, connected_collide: bool | None = None, enabled: bool | None = None, first: str | None = None, joint: str | None = None, kind: Literal["fixed", "hinge", "ball", "slider", "spring", "distance"] | None = None, lower_limit: float | None = None, motor_speed: float | None = None, motor_strength: float | None = None, name: str | None = None, position: Vector | None = None, second: str | None = None, second_position: Vector | None = None, spring_damping: float | None = None, spring_stiffness: float | None = None, upper_limit: float | None = None) -> Any:
        """Join two mesh objects, or one object and the world. Kinds: fixed, hinge (turns about the axis), ball, slider (moves along the axis), spring, distance. add, update, remove or list. update changes only what you pass. Position and axis are in world space at the first physics frame, and the joint then follows the first object.

        action: Operation
        axis: World direction of the joint axis. By default a hinge stands upright, or lies along X between objects above each other. Others run from the first object to the second.
        break_force: Newtons. The joint is gone for the rest of the run once the force on it passes this. null never breaks.
        connected_collide: Let the two joined objects collide with each other. Default false.
        enabled: False leaves the joint out of the run.
        first: Mesh object name or UUID. Required for add.
        joint: Joint name or UUID. Required for update and remove.
        kind: Required for add.
        lower_limit: Hinge: degrees, -180 to 180. Slider and distance: meters. null is free.
        motor_speed: Hinge: degrees per second. Slider: meters per second. null has no motor.
        motor_strength: The most the motor may use: newton meters for a hinge, newtons for a slider.
        name: New name. By default the kind, numbered when taken.
        position: World position. By default the place where the two objects touch or the middle of the gap between them, or the origin of a single object. Spring and distance joints start at the center of the first object.
        second: The other mesh object. Leave it out of add, or pass null, to attach the first object to the world.
        second_position: Spring and distance joints: world position where they hold the second object, or the fixed point in the world without one. null, the default, is the second object's center of mass, or in the world the place where position starts. Giving first or second another object puts that end back to its default unless you pass its point.
        spring_damping: Spring joints: newton seconds per meter.
        spring_stiffness: Spring joints: newtons per meter.
        upper_limit: Hinge: degrees, -180 to 180. Ball: how far it swings from the axis, 0 to 180 degrees. Slider and distance: meters. null is free, and keeps the starting length of a distance joint.
        """
        return self._run('physics_joint', {"action": action, "axis": axis, "breakForce": break_force, "connectedCollide": connected_collide, "enabled": enabled, "first": first, "joint": joint, "kind": kind, "lowerLimit": lower_limit, "motorSpeed": motor_speed, "motorStrength": motor_strength, "name": name, "position": position, "second": second, "secondPosition": second_position, "springDamping": spring_damping, "springStiffness": spring_stiffness, "upperLimit": upper_limit})

    def physics_scene(self, *, action: Literal["set", "inspect"], end_frame: int | None = None, floor_height: float | None = None, gravity: Vector | None = None, iterations: int | None = None, quality: Literal["draft", "normal", "high", "best"] | None = None, start_frame: int | None = None, substeps: int | None = None, time_scale: float | None = None, wind: Vector | None = None) -> Any:
        """Gravity, wind, floor, frames and quality for the physics of the whole scene. set changes only what you pass. inspect reports the settings, how many objects and joints take part, the state of the result and any problems.

        action: Operation
        end_frame: Last frame to solve. Default 119.
        floor_height: World height of an endless floor in meters. null has no floor. Default 0.
        gravity: Meters per second squared. Default [0, -9.81, 0].
        iterations: Solver passes per step, 1 to 64. More makes stacks and joints firmer.
        quality: Steps and iterations together: draft 4, normal 8, high 16, best 32.
        start_frame: Frame the run starts from. Default 0.
        substeps: Steps per frame, 1 to 64. More keeps fast and small things from slipping through.
        time_scale: 1 is real time, 0.5 is slow motion.
        wind: Speed of the air, meters per second.
        """
        return self._run('physics_scene', {"action": action, "endFrame": end_frame, "floorHeight": floor_height, "gravity": gravity, "iterations": iterations, "quality": quality, "startFrame": start_frame, "substeps": substeps, "timeScale": time_scale, "wind": wind})

    def physics_simulate(self, *, action: Literal["run", "remove", "status"], source_clip: str | None = None) -> Any:
        """Solve the physics set up with object_physics, physics_joint and physics_scene. run stores the motion as a clip, makes it the active clip and replaces the last result, in one undo step. remove takes the result out and brings the authored animation back. status tells whether the result is current. Problems name their object. On failure nothing changes.

        action: Operation
        source_clip: run: name or UUID of the clip that animates obstacles and held bodies. By default the clip the last run started from, or the active clip.
        """
        return self._run('physics_simulate', {"action": action, "sourceClip": source_clip})

    def object_particles(self, *, action: Literal["add", "apply", "remove", "inspect", "solve"], bounce: float | None = None, burst: int | None = None, color_over_life: Sequence[Sequence[float]] | None = None, drag: float | None = None, enabled: bool | None = None, end_frame: int | None = None, frame: int | None = None, friction: float | None = None, gravity: float | None = None, hit: Literal["ignore", "bounce", "stick", "die"] | None = None, inherit: float | None = None, life: float | None = None, life_variation: float | None = None, look: Literal["ball"] | None = None, look_collection: str | None = None, look_objects: Sequence[str] | None = None, name: str | None = None, objects: Sequence[str] | None = None, origin: Literal["faces", "points", "volume"] | None = None, position: Vector | None = None, rate: float | None = None, seed: int | None = None, show_emitter: bool | None = None, size: float | None = None, size_over_life: Sequence[Sequence[float]] | None = None, size_variation: float | None = None, speed: float | None = None, speed_variation: float | None = None, spread_degrees: float | None = None, start_frame: int | None = None, starter: Literal["sparks", "droplets", "snow", "bubbles", "embers", "burst"] | None = None, substeps: int | None = None, turn: float | None = None, turn_variation: float | None = None) -> Any:
        """Particles that mesh objects give off, which react to forces, wind, obstacles and falling bodies. add makes a small object that already gives off the particles of a starter. apply starts from each object's present settings, or from a starter, and changes only what you pass. remove takes them out. inspect reports settings, by default for every emitter. solve works them out up to a frame and reports how many are alive, without changing the document. Several objects change in one undo step. Forces come from force_field.

        action: Operation
        bounce: Speed kept by a bounce, 0 to 1.
        burst: Particles born at once at the start of the first frame.
        color_over_life: [life, red, green, blue, alpha] in ascending order, linear color from 0 to 1. Alpha may be left out. Empty keeps the material.
        drag: How quickly particles take on the speed of the air, per second. At 0 wind does not move them.
        enabled: False keeps the settings and makes no particles.
        end_frame: Last frame in which particles are born.
        frame: solve: the frame to solve up to. Default: the last frame in which particles are born.
        friction: 0 to 10.
        gravity: Share of the scene's gravity. Negative rises.
        hit: What happens at physics obstacles, falling bodies and the floor.
        inherit: How much of the emitter's own motion particles keep.
        life: Seconds.
        life_variation: How much life differs between particles, 0 to 1.
        look: ball: round balls in the emitter's first material. Or use lookObjects or lookCollection.
        look_collection: Name or UUID of a collection whose meshes the particles are copies of.
        look_objects: Mesh objects that the particles are copies of, 1 to 64.
        name: add: name of the new object. By default the starter.
        objects: Mesh object names or UUIDs. Required for apply, remove and solve.
        origin: faces: anywhere on the surface. points: at the vertices. volume: inside, needs a closed mesh.
        position: add: world position of the new object. By default just above the ground, and snow high up.
        rate: Particles per second.
        seed: Another seed gives another pattern.
        show_emitter: Draw the emitting mesh as well.
        size: Meters across.
        size_over_life: [life, factor] pairs in ascending order. Life runs from 0 to 1. Empty keeps the size.
        size_variation: How much size differs between particles, 0 to 1.
        speed: Meters per second along the surface normal.
        speed_variation: How much speed differs between particles, 0 to 1.
        spread_degrees: 0 leaves straight out of the surface, 180 in every direction.
        start_frame: First frame in which particles are born. May lie before the clip, to have some in the air already.
        starter: Settings that look right at once, scaled to each object. Other fields change them further.
        substeps: Steps per frame, 1 to 64.
        turn: Degrees per second about an axis of each particle's own.
        turn_variation: How much turn differs between particles, 0 to 1.
        """
        return self._run('object_particles', {"action": action, "bounce": bounce, "burst": burst, "colorOverLife": color_over_life, "drag": drag, "enabled": enabled, "endFrame": end_frame, "frame": frame, "friction": friction, "gravity": gravity, "hit": hit, "inherit": inherit, "life": life, "lifeVariation": life_variation, "look": look, "lookCollection": look_collection, "lookObjects": look_objects, "name": name, "objects": objects, "origin": origin, "position": position, "rate": rate, "seed": seed, "showEmitter": show_emitter, "size": size, "sizeOverLife": size_over_life, "sizeVariation": size_variation, "speed": speed, "speedVariation": speed_variation, "spreadDegrees": spread_degrees, "startFrame": start_frame, "starter": starter, "substeps": substeps, "turn": turn, "turnVariation": turn_variation})

    def force_field(self, *, action: Literal["add", "update", "remove", "list"], affects: Sequence[Literal["particles", "rigid", "cloth", "soft"]] | None = None, direction: Vector | None = None, falloff: float | None = None, force: str | None = None, keep_object: bool | None = None, kind: Literal["wind", "vortex", "attraction", "turbulence"] | None = None, name: str | None = None, near: str | None = None, position: Vector | None = None, radius: float | None = None, seed: int | None = None, strength: float | None = None, swirl_size: float | None = None) -> Any:
        """Forces that move particles, falling bodies, cloth and soft bodies. wind blows one way. vortex spins the air about its axis. attraction pulls toward it, or pushes away with a negative strength. turbulence swirls. Each force is an empty object, so move or turn it with the ordinary object tools. add, update, remove or list. update changes only what you pass, and with a kind it also turns a plain empty object into a force.

        action: Operation
        affects: What it moves. Default all of them.
        direction: add: the way wind blows, or the axis that a vortex turns about, counterclockwise seen from its tip. By default wind blows along -Z and a vortex stands upright.
        falloff: How it fades toward the radius, 0 to 10. 0 is even all the way.
        force: Name or UUID of the force object. Required for update and remove.
        keep_object: remove: true leaves a plain empty object. Default false.
        kind: Required for add.
        name: add: name of the new object. By default the kind.
        near: add: name or UUID of a mesh object to place the force beside, instead of position. Wind then blows toward it along +X.
        position: add: world position. Default [0, 1, 0].
        radius: Meters. Nothing is felt further away. null or 0 has no end.
        seed: Turbulence: another seed gives other swirls.
        strength: Meters per second of moving air. For attraction, meters per second squared.
        swirl_size: Turbulence: meters across one swirl.
        """
        return self._run('force_field', {"action": action, "affects": affects, "direction": direction, "falloff": falloff, "force": force, "keepObject": keep_object, "kind": kind, "name": name, "near": near, "position": position, "radius": radius, "seed": seed, "strength": strength, "swirlSize": swirl_size})

    def object_shatter(self, *, action: Literal["run", "strength", "mass", "restore", "select", "inspect"], focus: Vector | None = None, focus_strength: float | None = None, hold: bool | None = None, inside_material: str | None = None, mass: float | None = None, object: str | None = None, pieces: int | None = None, seed: int | None = None, strength: float | None = None) -> Any:
        """Break a closed mesh object into solid pieces that are ready for physics_simulate. run adds the pieces, hides the original and selects the pieces, in one undo step. strength changes how firmly the pieces of a shattered object hold together. mass changes what all pieces weigh together. restore puts them back together: it deletes the pieces and brings the original back as it was, in one undo step. select selects the pieces. inspect lists the shattered objects. Without a strength, run picks one with which the object can stand. When a strength is too low to carry the object's own weight, the reply has a warning, and neededStrength with a strength that is enough. On failure nothing changes.

        action: Operation
        focus: World position that gets the smallest pieces. By default they are all about the same size.
        focus_strength: 0 is even, 1 puts most pieces at the focus. Default 0.7.
        hold: Pieces stay together until something hits them or a strong force breaks them apart. Default true.
        inside_material: Material name or UUID for the broken faces. By default a new one.
        mass: Kilograms of all pieces together. By default the mass of the object, or its volume times 2400 kg per cubic meter when that is the usual 1 kg or it has no physics. A heavier object does not break sooner, because its bonds grow along.
        object: Name or UUID. For run the mesh to break. For strength, mass, restore and select one of the pieces, or the hidden original.
        pieces: 2 to 500. Default 20.
        seed: Another seed breaks along other lines.
        strength: How much pull holds, in newtons per square meter. 10000 is like dry sand, 100000 (the default, or more if the object needs more to stand) breaks when it lands, 1000000 is like weak mortar, and 100000000 hardly breaks at all. It is adjusted to the size of the object, so that the same number feels the same on a cup and on a statue.
        """
        return self._run('object_shatter', {"action": action, "focus": focus, "focusStrength": focus_strength, "hold": hold, "insideMaterial": inside_material, "mass": mass, "object": object, "pieces": pieces, "seed": seed, "strength": strength})

    def weather(self, *, kind: Literal["rain", "snow", "storm", "stop", "inspect"], amount: Any | None = None, scene_scale: float | None = None, wet_ground: bool | None = None, wind: Any | None = None, wind_direction: Any | None = None) -> Any:
        """Make it rain or snow over the whole scene, in the live view, pictures and movies. Only kind is needed. It stays outside of roofs and windows, follows the camera, and rain leaves the street wet and shiny. Call it again to change the weather, or with stop to end it. Nothing has to be simulated.

        kind: rain, snow, or storm for heavy rain in strong wind. stop brings back fair weather. inspect only reports it.
        amount: How much falls: light, medium, heavy, or a number from 0 to 1. The default is medium.
        scene_scale: How large the scene is built. 1 is real size, 0.1 a model a tenth as large. Chosen from the scene when left out.
        wet_ground: Darker, shinier ground with puddles wherever rain gets to. On for rain. No material is changed.
        wind: How strong the wind is: none, light, fresh, strong, or meters per second from 0 to 40. The default is light.
        wind_direction: Where the wind blows to, as the camera sees it, or degrees clockwise from -Z seen from above, 0 to 360. The default is right.
        """
        return self._run('weather', {"kind": kind, "amount": amount, "sceneScale": scene_scale, "wetGround": wet_ground, "wind": wind, "windDirection": wind_direction})

    def light_edit(self, *, action: Literal["set", "inspect"], light: str, casts_shadows: bool | None = None, color: Vector | None = None, except_objects: Sequence[str] | None = None, exposure: float | None = None, group: str | None = None, height: float | None = None, inner_cone: float | None = None, intensity: float | None = None, only_objects: Sequence[str] | None = None, outer_cone: float | None = None, outline: Literal["rectangle", "ellipse"] | None = None, picture_path: str | None = None, profile: str | None = None, profile_path: str | None = None, size: float | None = None, sun_angle: float | None = None, temperature: float | None = None, width: float | None = None) -> Any:
        """Shape one light, or inspect it: soft or hard shadows, warm or cool color, brightness, and which objects it falls on. Only what you pass changes.

        action: set changes the light. inspect only reports it.
        light: Light name or UUID.
        casts_shadows: Whether objects block this light.
        color: Linear RGB color. The temperature multiplies it.
        except_objects: The light falls on everything but these. An empty list means everything.
        exposure: Stops, -20 to 20. Each step up doubles the light.
        group: Name shared by lights that are mixed together after rendering. null leaves the group.
        height: Height of an area light in meters.
        inner_cone: Half angle in degrees where a spot light starts to fade.
        intensity: Strength before exposure. 0 or more.
        only_objects: The light falls on these objects only. An empty list means none.
        outer_cone: Half angle in degrees where a spot light ends, up to 90.
        outline: Outline of an area light.
        picture_path: Path to a PNG, JPEG, HEIC or TIFF file. A spot light projects it and an area light glows with it.
        profile: How a real lamp spreads its light: Pin Spot, Downlight, Scalloped, Wide Batwing, Up and Down, Wall Washer. For point, spot and area lights. null shines evenly again.
        profile_path: Path to an .ies file from a lamp maker, instead of profile.
        size: Diameter of a point or spot light in meters. Larger gives softer shadows. A bulb is 0.06, a paper lantern 0.4. 0 is hard.
        sun_angle: Width of a sun in the sky in degrees, 0 to 90. The real sun is 0.53. Haze is about 5. 0 is hard.
        temperature: Color temperature, 1700 to 20000 K. Candle 1900, bulb 2700, daylight 6500, shade 8000. null uses the color alone.
        width: Width of an area light in meters.
        """
        return self._run('light_edit', {"action": action, "light": light, "castsShadows": casts_shadows, "color": color, "exceptObjects": except_objects, "exposure": exposure, "group": group, "height": height, "innerCone": inner_cone, "intensity": intensity, "onlyObjects": only_objects, "outerCone": outer_cone, "outline": outline, "picturePath": picture_path, "profile": profile, "profilePath": profile_path, "size": size, "sunAngle": sun_angle, "temperature": temperature, "width": width})

    def sky_edit(self, *, action: Literal["set", "remove", "inspect"], azimuth: float | None = None, date: str | None = None, elevation: float | None = None, haze: float | None = None, latitude: float | None = None, longitude: float | None = None, north: float | None = None, stars: bool | None = None, sun_light: str | None = None, time: str | None = None, utc_offset: float | None = None) -> Any:
        """Light the scene with a real sun and clear sky, set by angle or by place, date and time. Use it for sunsets, noon or a real location. The sun light and the sky move together.

        action: set uses this sky. remove goes back to the preset sky. inspect only reports it.
        azimuth: Direction of the sun in degrees clockwise from north. 90 is east, 270 is west.
        date: Date there, as YYYY-MM-DD.
        elevation: Sun height in degrees above the horizon, -90 to 90. Golden hour is about 5, dusk -4. Use with or without azimuth.
        haze: 0 is mountain air, 1 a milky summer day. The default is 0.25.
        latitude: Place in degrees, positive to the north. Use with longitude, utcOffset, date and time.
        longitude: Place in degrees, positive to the east.
        north: Turns north clockwise from -Z, in degrees. East is +X at 0.
        stars: Stars, a full moon across from the sun, and blue moonlight at night. Comes on by itself when the sun goes from day to below -4 degrees.
        sun_light: Sun light that follows the sky. Without it, one is chosen or added the first time. null lets the light go.
        time: Time on clocks there, as HH:MM from 00:00 to 23:59.
        utc_offset: Hours that clocks there are ahead of UTC, with daylight saving time.
        """
        return self._run('sky_edit', {"action": action, "azimuth": azimuth, "date": date, "elevation": elevation, "haze": haze, "latitude": latitude, "longitude": longitude, "north": north, "stars": stars, "sunLight": sun_light, "time": time, "utcOffset": utc_offset})

    def light_mix(self, *, action: Literal["inspect", "groupEach", "picture", "apply"], camera: str | None = None, frame: int | None = None, height: int | None = None, include_image: bool | None = None, mixes: Sequence[Mapping[str, Any]] | None = None, output_path: str | None = None, samples: int | None = None, width: int | None = None) -> Any:
        """Change the strength and color of light groups in a finished ray traced picture without rendering it again. Use groupEach to set up individual controls. The next mix of the same picture is quick.

        action: inspect lists groups. groupEach gives each ungrouped visible light its own group. picture renders the mix. apply gives the lights in the scene the strength and color of the mix, as one undo step.
        camera: Camera name or UUID. The shot camera by default.
        frame: Frame. The first by default.
        height: Height in pixels.
        include_image: Return the picture in the reply too.
        mixes: Changes, one for each group. Groups that are left out stay as they are.
        output_path: Path of a .png or .exr file for the picture. An .exr also holds each light group.
        samples: Samples for each pixel, 1 to 4096. More gives less grain.
        width: Width in pixels.
        """
        return self._run('light_mix', {"action": action, "camera": camera, "frame": frame, "height": height, "includeImage": include_image, "mixes": mixes, "outputPath": output_path, "samples": samples, "width": width})

    def light_layers(self, *, camera: str | None = None, frame: int | None = None, height: int | None = None, include_images: bool | None = None, layers: Sequence[Literal["matte", "reflections", "throughGlass", "glow", "fog", "direct", "bounced", "shadow"]] | None = None, output_directory: str | None = None, output_path: str | None = None, samples: int | None = None, width: int | None = None) -> Any:
        """Render a ray traced picture and split its light into layers for compositing: matte light, reflections, light through glass, glow, fog, direct light, bounced light and shadow. The reply says how much light each one holds.

        camera: Camera name or UUID. The shot camera by default.
        frame: Frame. The first by default.
        height: Height in pixels.
        include_images: Return the layers as pictures in the reply too, in the order of the reply. Name a few layers to keep it short.
        layers: Layers to save or return. All by default. matte, reflections, throughGlass, glow and fog add up to the picture.
        output_directory: Folder for the picture and each layer as PNG files, to look at. Layers without light are left out.
        output_path: Path of an .exr file that holds the picture and the layers in full range, for compositing.
        samples: Samples for each pixel, 1 to 4096. More gives less grain.
        width: Width in pixels. The layers fit up to 4096 by 2160.
        """
        return self._run('light_layers', {"camera": camera, "frame": frame, "height": height, "includeImages": include_images, "layers": layers, "outputDirectory": output_directory, "outputPath": output_path, "samples": samples, "width": width})

    def scene_volume(self, *, action: Literal["add", "update", "remove", "inspect"], anisotropy: float | None = None, buoyancy: float | None = None, burn: float | None = None, cells: int | None = None, color: Vector | None = None, cooling: float | None = None, density: float | None = None, detail: Literal["draft", "normal", "fine", "finest"] | None = None, drift: Vector | None = None, edge: float | None = None, emitters: Sequence[Any] | None = None, end_frame: int | None = None, fade: float | None = None, falloff: Literal["uniform", "height"] | None = None, firelight: float | None = None, fit: bool | None = None, flame_detail: float | None = None, glow: float | None = None, height: float | None = None, keep: Sequence[Literal["left", "right", "bottom", "top", "back", "front"]] | None = None, kind: Literal["smoke", "fire", "fog"] | None = None, name: str | None = None, noise: float | None = None, noise_size: float | None = None, object: str | None = None, obstacles: Sequence[Any] | None = None, open_sides: Sequence[Literal["left", "right", "bottom", "top", "back", "front"]] | None = None, position: Vector | None = None, seed: int | None = None, size: Vector | None = None, start_frame: int | None = None, swirl: float | None = None, temperature: float | None = None, turbulence: float | None = None, weight: float | None = None) -> Any:
        """Smoke, fire and fog in a box. add makes a new object. update changes only what you pass. remove deletes the object. inspect reports settings, bake status, size estimate and problems, by default for every volume. Fog shows at once. Smoke and fire need at least one mesh emitter and volume_bake. density, color, anisotropy, glow, temperature, flameDetail and firelight never need a new bake. A new fire lights its surroundings by itself, so it needs no lamp.

        action: Operation
        anisotropy: Where light scatters to: 1 straight on, 0 everywhere, -1 back. -0.95 to 0.95.
        buoyancy: How fast the hottest gas speeds up, meters per second squared.
        burn: Fuel burnt per second.
        cells: Cells along the longest side, 8 to 256, with at most 2097152 cells in all. Default 64. Use this or detail. inspect tells the largestCells of the box.
        color: Linear red, green and blue from 0 to 1. The share of light that scatters on.
        cooling: Share of heat lost per second.
        density: Light removed per meter where the baked density is 1, or everywhere in fog. 0 to 1000.
        detail: Smoke and fire: chooses the cells. draft 32, normal 64, fine 128 or fewer if the box cannot hold them. finest is as many as the box can hold.
        drift: Fog: how the noise moves, meters per second.
        edge: Fog: share of the box over which it fades in from its sides, 0 to 1.
        emitters: Smoke and fire: up to 16 mesh objects that give off gas, as names or as objects with settings. Replaces the present list. A listed object keeps the settings you leave out.
        end_frame: Last baked frame. Default 119. At most 2000 frames.
        fade: Share of smoke that disappears per second.
        falloff: Fog: the same everywhere, or thinner higher up.
        firelight: Fire: how strongly the flames light what is around them, 0 to 3. New fires have 1, which looks natural. The flames themselves look the same at any value. At 0 only Realistic rendering lights the surroundings, and faintly.
        fit: add: true places and sizes the box as Add does in the app. Smoke and fire fit around the emitters, or get a small source that pictures do not show when you name none. Fog fills the scene. Leave out position and size.
        flame_detail: Fire: fine tongues of flame that are added when it is drawn, 0 to 1. Default 0.55. They are not part of the simulation. 0 shows only the simulation.
        glow: Brightness of flames. 0 is dark.
        height: Fog with height falloff: meters over which it thins to about a third.
        keep: update with size: sides that stay where they are, such as [bottom], as when a dot on the box is dragged. Objects parented to the box keep their place too. Without it the box grows around its middle.
        kind: Required for add. Changing it on update keeps the box, and between smoke and fire also the emitters, obstacles, frames and cells.
        name: add: name of the new object. By default the kind, numbered when taken.
        noise: Fog: how much noise thins it, 0 to 1.
        noise_size: Fog: size of its patches in meters.
        object: Volume object name or UUID. Required for update and remove.
        obstacles: Smoke and fire: up to 16 mesh objects that gas flows around, as names or as objects with settings. Replaces the present list. A listed object keeps the settings you leave out.
        open_sides: Sides of the box that gas leaves through.
        position: Middle of the box, relative to its parent. By default add stands the box on the ground at the origin.
        seed: Another number gives other whirls or patches.
        size: Sides of the box in meters, each 0.1 to 100. Default [2.5, 3, 2.5], or [2, 3, 2] for fog. A box that would hold too many cells gets fewer, unless you pass cells.
        start_frame: First baked frame. Default 0.
        swirl: Keeps small whirls alive, 0 to 10.
        temperature: Color of the hottest flames in kelvin, 500 to 20000.
        turbulence: Strength of random pushes, meters per second squared.
        weight: How fast smoke of density 1 pulls itself down, meters per second squared.
        """
        return self._run('scene_volume', {"action": action, "anisotropy": anisotropy, "buoyancy": buoyancy, "burn": burn, "cells": cells, "color": color, "cooling": cooling, "density": density, "detail": detail, "drift": drift, "edge": edge, "emitters": emitters, "endFrame": end_frame, "fade": fade, "falloff": falloff, "firelight": firelight, "fit": fit, "flameDetail": flame_detail, "glow": glow, "height": height, "keep": keep, "kind": kind, "name": name, "noise": noise, "noiseSize": noise_size, "object": object, "obstacles": obstacles, "openSides": open_sides, "position": position, "seed": seed, "size": size, "startFrame": start_frame, "swirl": swirl, "temperature": temperature, "turbulence": turbulence, "weight": weight})

    def volume_bake(self, *, action: Literal["run", "cancel", "clear", "status"], object: str, wait: bool | None = None) -> Any:
        """Bake smoke or fire made with scene_volume. run solves every frame and stores the result in the project in one undo step. By default run answers when the bake is stored. With wait false it answers at once and bakes on: status then shows running with its progress, and failure if it stored nothing. cancel stops a bake that you started and changes nothing. The person sees a running bake and can cancel it too. If they pause you, a finished bake waits with waitsForPerson true and is stored when you may build again. One bake runs at a time. clear takes the baked frames out. status tells whether the bake is current and what a new one may take. One bake may take 480 MB and all bakes of a project 1 GB. estimate names the limit that applies: limitedBy is bake or project. On failure nothing changes.

        action: Operation
        object: Smoke or fire object, by name or UUID.
        wait: run: false answers at once and bakes in the background. If the document changes meanwhile, the bake is kept and shows as outOfDate. Default true.
        """
        return self._run('volume_bake', {"action": action, "object": object, "wait": wait})

    def volume_convert(self, *, objects: Sequence[str], detail: int | None = None, frame: int | None = None, hide_source: bool | None = None, keep: float | None = None, smoothing: int | None = None, softness: float | None = None) -> Any:
        """Turn baked smoke or fire at one frame into a closed mesh, or meshes into fog of the same shape. The original stays, hidden. Change the look of the fog with scene_volume.

        objects: One smoke or fire object, or one or more meshes that become a single fog.
        detail: Cells along the longest side, 16 to 160. Default 80 for a mesh and 96 for fog.
        frame: Scene frame to use. Default 0, or the last baked frame of smoke and fire.
        hide_source: Hide the original (default true).
        keep: Smoke and fire: share that ends up inside the mesh, 0.05 to 0.995. Default 0.85. More takes in thin wisps.
        smoothing: Smoke and fire: how often it is softened first, 0 to 12. Default 2.
        softness: Meshes: 0 is a crisp outline and 1 a soft cloud. Default 0.3.
        """
        return self._run('volume_convert', {"objects": objects, "detail": detail, "frame": frame, "hideSource": hide_source, "keep": keep, "smoothing": smoothing, "softness": softness})

    def camera_edit(self, *, action: Literal["set", "inspect"], camera: str, blur: bool | None = None, f_stop: float | None = None, focal_length: float | None = None, focus_distance: float | None = None, focus_object: str | None = None, focus_point: Vector | None = None, guides: Sequence[Literal["thirds", "center", "diagonals", "actionSafe", "titleSafe"]] | None = None, move_with_view: bool | None = None, sensor_fit: Literal["automatic", "horizontal", "vertical"] | None = None, sensor_height: float | None = None, sensor_width: float | None = None, shift_right: float | None = None, shift_up: float | None = None, squeeze: float | None = None) -> Any:
        """Change one camera's lens, sensor, focus or guides, or inspect it. Use it to frame a shot or blur a background. Only what you pass changes.

        action: set changes the camera. inspect only reports it.
        camera: Camera name or UUID.
        blur: Blur what is out of focus. Shows in Realistic pictures.
        f_stop: 0.1 to 1024. Smaller blurs more. Portraits use about 1.8.
        focal_length: Lens in millimeters. Switches a camera without perspective to one with perspective.
        focus_distance: Meters in front of the camera, at least 0.05. Do not combine with focusObject or focusPoint.
        focus_object: Object name or UUID that stays sharp as it moves. null keeps the present distance.
        focus_point: A world position to keep sharp. With focusObject the point moves with that object.
        guides: Lines in the camera view. Replaces the present ones. They never show in renders.
        move_with_view: The camera follows orbiting and panning while the app looks through it.
        sensor_fit: The side of the picture that the sensor spans. automatic is the longer side.
        sensor_height: Sensor height in millimeters, 1 to 1000. Full frame is 24.
        sensor_width: Sensor width in millimeters, 1 to 1000. Full frame is 36.
        shift_right: Lens shift, as a part of the side that the sensor spans. -10 to 10.
        shift_up: Lens shift upward. Keeps tall buildings upright. -10 to 10.
        squeeze: Squeeze of a wide-screen (anamorphic) lens, 0.1 to 10. 2 shows twice the width of the sensor. 1 is an ordinary lens.
        """
        return self._run('camera_edit', {"action": action, "camera": camera, "blur": blur, "fStop": f_stop, "focalLength": focal_length, "focusDistance": focus_distance, "focusObject": focus_object, "focusPoint": focus_point, "guides": guides, "moveWithView": move_with_view, "sensorFit": sensor_fit, "sensorHeight": sensor_height, "sensorWidth": sensor_width, "shiftRight": shift_right, "shiftUp": shift_up, "squeeze": squeeze})

    def shape_key_edit(self, *, action: Literal["move_points", "rename", "reorder", "duplicate", "mute", "solo", "range", "mirror", "blend", "build_on", "limit", "copy", "clear", "remove"], object: str, shape_key: str, amount: float | None = None, center: Vector | None = None, group: str | None = None, inverted: bool | None = None, maximum: float | None = None, minimum: float | None = None, name: str | None = None, offset: Vector | None = None, on: bool | None = None, other: str | None = None, place: int | None = None, points: Mapping[str, Any] | None = None, radius: float | None = None, targets: Sequence[str] | None = None) -> Any:
        """Change one shape key of a mesh, such as a smile. The base shape stays as it is, except when you blend into it. Make keys with shape_key_add.

        action: move_points shapes the key. mirror makes the other side, as Smile Right from Smile Left. build_on makes it add only its difference from another key. solo shows it alone. limit lets it work in one area only.
        object: Mesh object name or UUID.
        shape_key: Shape key name or UUID.
        amount: Share to blend. Default 1.
        center: For move_points without points, or limit without group: middle of the area, in the object's space.
        group: For limit: name or UUID of the vertex group where the key works. Its weights set the soft edge.
        inverted: For limit: true to work everywhere but in the area. Default false.
        maximum: Highest weight for range, up to 10. Default: as it is.
        minimum: Lowest weight for range, from -10. Default: as it is.
        name: New name for rename.
        offset: How far the middle of the area moves.
        on: For mute, solo and limit. Default true. With limit, false lets the key work everywhere again.
        other: Other shape key for build_on and blend. Leave out for the base shape.
        place: Position in the list for reorder, from 0.
        points: For move_points: offsets by vertex ID, as {"12": [0, 0.1, 0]}.
        radius: Size of that area. It fades out toward its edge. limit makes a vertex group from it.
        targets: Objects that get the key with copy. They need the same points.
        """
        return self._run('shape_key_edit', {"action": action, "object": object, "shapeKey": shape_key, "amount": amount, "center": center, "group": group, "inverted": inverted, "maximum": maximum, "minimum": minimum, "name": name, "offset": offset, "on": on, "other": other, "place": place, "points": points, "radius": radius, "targets": targets})

    def face_slider_edit(self, *, action: Literal["add", "move", "glance", "rename", "place", "remove", "blink"], object: str, clip: str | None = None, frame: int | None = None, key_only: bool | None = None, name: str | None = None, on: bool | None = None, position: Vector | None = None, shape_keys: Sequence[str] | None = None, slider: str | None = None, x: float | None = None, y: float | None = None) -> Any:
        """Add, move, keyframe or remove the sliders beside a face, or let it blink by itself. One slider moves several shape keys. Use it to animate expressions.

        action: add makes sliders for keys that have none. blink turns automatic blinking on or off. glance keys approach, hold and return on a two-axis slider with no keys in this clip. Give clip, arrival frame, x and y.
        object: Mesh object name or UUID.
        clip: With move: write a keyframe into this clip.
        frame: Frame of the keyframe. Needs clip.
        key_only: With move, clip and frame, write face keys without changing the rest expression. Requires an unlayered clip and undriven slider.
        name: New name for rename.
        on: With blink: true to blink by itself, false to stop.
        position: New place in the object's space for place.
        shape_keys: Shape keys for add. Default all. A left and a right key share one pad.
        slider: Slider name or UUID. Needed for every action but add and blink.
        x: Knob from -1 (left) to 1 (right) for move. Default: as it is.
        y: Knob from -1 (down) to 1 (up) for move. Default: as it is.
        """
        return self._run('face_slider_edit', {"action": action, "object": object, "clip": clip, "frame": frame, "keyOnly": key_only, "name": name, "on": on, "position": position, "shapeKeys": shape_keys, "slider": slider, "x": x, "y": y})

    def mesh_paint_colors(self, *, action: Literal["fill", "stroke", "inspect"], objects: Sequence[str], color: Vector | None = None, face_i_ds: Sequence[int] | None = None, hardness: float | None = None, line_weight: float | None = None, mirror: bool | None = None, mode: Literal["paint", "erase", "smooth"] | None = None, palette_color: str | None = None, points: Sequence[Vector] | None = None, radius: float | None = None, strength: float | None = None, whole_faces: bool | None = None) -> Any:
        """Color meshes on their points or faces, without images or UV maps. Use it for low-poly game models. The first paint moves the plain color of the material into the mesh and turns the material white, so the shape looks the same and new paint has exactly the given color. Shapes that share the material keep theirs. A picture or pattern on the material goes on tinting the paint, and the answer says so. Colors export to GLB and FBX. For detail finer than the faces, paint images with the paint tools.

        action: fill colors whole meshes or the given faces. stroke paints along points on the surface. inspect reports the layers and the most common colors.
        objects: The meshes to color, in one undo step.
        color: sRGB color, each 0 to 1. Needed for fill, and for stroke unless it erases or smooths.
        face_i_ds: Color only these faces. Works with one object.
        hardness: For stroke: the part of the radius at full strength, 0 to 1 (default 0.5).
        line_weight: 0 to 1. Paints how heavy the ink lines of an anime look are, in place of a color: 1 leaves them alone, 0 takes them away. The surface keeps its color.
        mirror: For stroke: paint the other side too, across the object's X axis (default false).
        mode: For stroke: paint puts down color, erase brings the plain material back, smooth blends neighbors (default paint).
        palette_color: Name of a color of the project palette, in place of color. The paint then follows the palette and its looks.
        points: For stroke: 1 to 4096 points in meters, in order.
        radius: For stroke: brush radius in meters.
        strength: For stroke: 0 to 1 (default 1).
        whole_faces: For stroke: give each face one flat color, the usual low-poly look (default false).
        """
        return self._run('mesh_paint_colors', {"action": action, "objects": objects, "color": color, "faceIDs": face_i_ds, "hardness": hardness, "lineWeight": line_weight, "mirror": mirror, "mode": mode, "paletteColor": palette_color, "points": points, "radius": radius, "strength": strength, "wholeFaces": whole_faces})

    def inspect_blend(self, *, path: str) -> Any:
        """Inspect a local Blender project. Returns its sourceSHA256, resources, editable controls and conversionLosses. Leaves the open scene unchanged. Embedded code stays inert and linked libraries stay closed.

        path: Path to the local .blend file to inspect.
        """
        return self._run('inspect_blend', {"path": path})

    def convert_blend(self, *, destination: str, path: str, accept_losses: bool | None = None, library_root: str | None = None) -> Any:
        """Convert a local Blender project to a new .macpoly copy. Review conversionLosses with inspect_blend first. Returns the source inventory and leaves the open scene unchanged. Embedded code stays inert.

        destination: Path for a new .macpoly project. Existing files are refused.
        path: Path to the local .blend file.
        accept_losses: Accept reviewed conversion losses (default false). Required for library access.
        library_root: Optional authorized folder containing the project and direct linked Blender libraries. Omit to leave libraries closed.
        """
        return self._run('convert_blend', {"destination": destination, "path": path, "acceptLosses": accept_losses, "libraryRoot": library_root})

    def import_scene(self, *, paths: Sequence[str], action: Literal["import", "inspect"] | None = None, add_new: bool | None = None, alembic_unit: Literal["meters", "centimeters", "millimeters"] | None = None, earlier: Literal["add", "replace"] | None = None, edited_here: Literal["ask", "keep", "replace"] | None = None, replace_scene: bool | None = None, root: str | None = None, static_only: bool | None = None, versions: Mapping[str, Any] | None = None) -> Any:
        """Import one or more scene files of any supported kind (.fbx, .usdz, .usd, .usda, .usdc, .glb, .gltf, .abc, .obj, .stl, .ply) the way the app's import window does: characters, animation, moving points, cameras, lights and materials. All files join the scene in one undo step. An animated file sets the timeline when the scene had no animation. Use action inspect first to see in plain words what comes in, what changes or stays behind, and which versions (USD variants) a file offers. inspect also says when the scene has an earlier import of the file. With earlier set to replace, the changed file takes its place: shapes come from the file, while names, places, materials, modifiers, collision and motion stay as they are in the scene.

        paths: Files to read, at most 64.
        action: Default import. inspect reads the files and changes nothing.
        add_new: With earlier replace, also add objects that only the file has now (default true).
        alembic_unit: What one unit of an Alembic file is (default meters).
        earlier: What to do when a file was imported before: add another copy (default), or replace the earlier import. replace fails when there is none. Characters keep moves made in the scene, fitted to the new body. Shape keys keep their sliders, and clothes and hair from MacPoly are fitted again.
        edited_here: With earlier replace, for shapes that were changed in the scene since the import: ask fails and names them (default), keep leaves them, replace takes the shape from the file.
        replace_scene: Replace the current document instead of adding to it (default false).
        root: Folder that linked images and layers may be read from.
        static_only: Leave out skeletons, shape keys and all motion (default false).
        versions: Versions to use, by the id that inspect reports, such as {"/Car{color}": "red"}.
        """
        return self._run('import_scene', {"paths": paths, "action": action, "addNew": add_new, "alembicUnit": alembic_unit, "earlier": earlier, "editedHere": edited_here, "replaceScene": replace_scene, "root": root, "staticOnly": static_only, "versions": versions})

    def motion_cache(self, *, action: Literal["record", "open", "save", "set", "remove", "inspect"], object: str, delay: float | None = None, end_frame: int | None = None, path: str | None = None, playing: bool | None = None, repeats: bool | None = None, speed: float | None = None, start_frame: int | None = None, up_axis: Literal["automatic", "y", "z"] | None = None) -> Any:
        """Motion stored point by point on a mesh object. record stores how bones, shape keys and physics move it. open plays a PC2 or MDD file made from the same mesh. save writes its motion to a PC2 or MDD file. set changes speed, start, repeating or whether it plays. remove takes it off. inspect reports it. While it plays, it takes the place of bones and shape keys.

        action: Operation
        object: Mesh object name or UUID.
        delay: Seconds before the motion starts.
        end_frame: Last frame to record or save. Default: end of the active clip.
        path: The .pc2 or .mdd file for open and save. save does not replace a file.
        playing: Whether the motion plays.
        repeats: Start again at the end.
        speed: 0.001 to 1000.
        start_frame: First frame to record or save. Default: start of the active clip.
        up_axis: Which way is up in the file (default automatic for open, y for save).
        """
        return self._run('motion_cache', {"action": action, "object": object, "delay": delay, "endFrame": end_frame, "path": path, "playing": playing, "repeats": repeats, "speed": speed, "startFrame": start_frame, "upAxis": up_axis})

    def asset_library(self, *, action: Literal["list", "use", "mark", "unmark", "onlineSearch", "onlineUse", "credits", "discover", "planScene", "buildScene"], asset: str | None = None, asset_type: Literal["model", "material", "environment", "character", "animation", "pack"] | None = None, author: str | None = None, catalog: str | None = None, category: str | None = None, collection: str | None = None, cursor: str | None = None, download: bool | None = None, downloaded_only: bool | None = None, frame_scene: bool | None = None, group: str | None = None, library: str | None = None, license: Literal["all", "commercial", "cc0", "attribution"] | None = None, limit: int | None = None, live: bool | None = None, material: str | None = None, max_size: float | None = None, method: Literal["reuse", "append", "link"] | None = None, nodes: str | None = None, normal: Vector | None = None, object: str | None = None, offset: int | None = None, pack: str | None = None, picture: bool | None = None, placements: Sequence[Mapping[str, Any]] | None = None, plan_id: str | None = None, pose: str | None = None, position: Vector | None = None, provider: str | None = None, resolution_k: int | None = None, search: str | None = None, skeleton: str | None = None, slot: int | None = None, summary: str | None = None, tags: Sequence[str] | None = None, world: bool | None = None) -> Any:
        """Find and place assets. Search SimReady, Poly Haven and more with discover. Preview with planScene and apply a reviewed layout with buildScene in one edit.

        action: list and use local assets, mark or unmark project assets, onlineSearch catalogs, onlineUse downloaded assets, credits for imported models, discover across providers, planScene and buildScene.
        asset: use: name or ID from list. onlineUse: exact asset ID from onlineSearch.
        asset_type: onlineSearch: filter by the asset type reported by the catalog.
        author: mark: who made it.
        catalog: list: only this catalog and those inside it. mark: where to file it, such as Furniture/Chairs.
        category: onlineSearch: exact category from the catalog.
        collection: mark and unmark: name or ID of a collection.
        cursor: onlineSearch: nextCursor from the previous live Sketchfab page.
        download: onlineUse: allow downloading missing assets after checking size and license. Default false.
        downloaded_only: onlineSearch: list only models already on this Mac.
        frame_scene: buildScene: frame placed models with a new active camera. Default true.
        group: mark and unmark: name or ID of a node group, from geo_group_list. It then stays in the project when no object uses it.
        library: Project or folder on disk to look in. Leave it out for this project and the artist's own libraries.
        license: Filter or restrict use by license. Commercial includes CC0 and CC BY.
        limit: onlineSearch: 1 to 50 results, default 20.
        live: onlineSearch: send search and category to Sketchfab. Default false searches local metadata only.
        material: mark and unmark: name or ID of a material.
        max_size: onlineSearch: maximum length in meters of the model’s longest side.
        method: use: reuse shares what is already here, append copies everything, link keeps it connected to its project. Default reuse.
        nodes: mark and unmark: object whose geometry nodes are meant.
        normal: use or onlineUse: direction the surface there faces. Default is up.
        object: use or onlineUse: mesh object that gets a material, geometry nodes, a node group or a pose. mark and unmark: the object.
        offset: onlineSearch: skip this many matches, default 0.
        pack: onlineSearch: exact game pack name from the packs list.
        picture: mark: true draws the picture again, also over one that the artist chose. The first mark always draws one.
        placements: onlineUse: place 1–16 models together instead of giving a single asset. At most 512 MiB of distinct source assets.
        plan_id: buildScene: reviewed plan ID from planScene with the same text and license.
        pose: mark and unmark: name or ID of a saved pose of an armature.
        position: use or onlineUse: point in world meters that a model stands on. Default is the middle of the ground.
        provider: Provider ID. Defaults to the first provider. onlineSearch lists all providers.
        resolution_k: Online texture resolution in K. Omit to use the recommended size. Only applies to assets with resolution choices.
        search: list or onlineSearch: match words. discover: semantic query. planScene and buildScene: same scene description in English.
        skeleton: onlineUse: retarget an animation to this armature. use: armature that gets a pose, by name or ID. Otherwise the one that moves object.
        slot: use or onlineUse: material slot of the object, from 0. Default 0.
        summary: mark: a short description.
        tags: mark: words to find it by.
        world: mark and unmark: true for the sky, light and finish of the scene.
        """
        return self._run('asset_library', {"action": action, "asset": asset, "assetType": asset_type, "author": author, "catalog": catalog, "category": category, "collection": collection, "cursor": cursor, "download": download, "downloadedOnly": downloaded_only, "frameScene": frame_scene, "group": group, "library": library, "license": license, "limit": limit, "live": live, "material": material, "maxSize": max_size, "method": method, "nodes": nodes, "normal": normal, "object": object, "offset": offset, "pack": pack, "picture": picture, "placements": placements, "planID": plan_id, "pose": pose, "position": position, "provider": provider, "resolutionK": resolution_k, "search": search, "skeleton": skeleton, "slot": slot, "summary": summary, "tags": tags, "world": world})

    def object_attach_to_bone(self, *, action: Literal["attach", "detach", "pick_up", "let_go", "list"], bone: str | None = None, character: str | None = None, clip: str | None = None, frame: int | None = None, object: str | None = None, place: Literal["keep", "bone", "hand"] | None = None) -> Any:
        """Attach an object to a character's bone (sword, hat), detach it, or pick it up and let it go at a frame. Its parent rests while a bone holds it. list shows bones and what they hold.

        action: attach holds it always, detach frees it for good, pick_up and let_go add keys at 'frame', list changes nothing. Each change is one undo step.
        bone: attach and pick_up: name or ID of the bone, such as Hand.R.
        character: Name or ID of the skinned character or its armature. Needed for attach and pick_up when more than one has such a bone. list: only this one.
        clip: Animation name or ID. Default the active one. pick_up and let_go create one if there is none, and add a layer called Props to one made of strips.
        frame: pick_up and let_go: the frame it happens at. attach, detach and list: the pose to go by. Default 0.
        object: Name or ID of the object to attach. Required except for list.
        place: attach and pick_up: keep leaves the object where it is, bone puts its origin on the bone's head with its Y axis along the bone, hand lays its handle into the closed hand with the blade up, whatever pose shows. For hand, the object's origin should be the middle of its handle. Default keep.
        """
        return self._run('object_attach_to_bone', {"action": action, "bone": bone, "character": character, "clip": clip, "frame": frame, "object": object, "place": place})

    def object_rule_set(self, *, object: str, bone: str | None = None, clip: str | None = None, constraint_id: str | None = None, enabled: bool | None = None, frame: int | None = None, gap: float | None = None, goes_on: bool | None = None, headroom: float | None = None, influence: float | None = None, largest: Vector | None = None, leans: bool | None = None, length: float | None = None, level: float | None = None, members: Sequence[Mapping[str, Any]] | None = None, result: Mapping[str, Any] | None = None, rule: Literal["keepDistance", "stayOnSurface", "matchObject", "limitScale", "followMix", "moveInStepWith"] | None = None, slide: Literal["none", "x", "y", "z"] | None = None, smallest: Vector | None = None, source: Mapping[str, Any] | None = None, target: str | None = None, way: Literal["rod", "rope", "bumper", "rest", "neverThrough", "ride"] | None = None, width: float | None = None) -> Any:
        """Add or edit a rule that moves an object without keys: keep a distance (rod, rope, piston), stay on a surface (as the goal of a leg, it makes the foot follow the height of the ground and its slope), match another object, limit size, follow a mix, or move along with another movement (a lid opens a latch).

        object: Name or ID of the object that the rule moves.
        bone: keepDistance, matchObject and moveInStepWith: name or ID of a bone of the character 'target'.
        clip: Animation name or ID for the pose to go by. Default the active one.
        constraint_id: Edit this rule instead of adding one. Settings that are left out stay. See constraint_list.
        enabled: Whether the rule is on. Default true.
        frame: The pose to go by for the distance, for followMix and for the result. Default 0.
        gap: stayOnSurface: meters between the underside of the object and the surface. 0 touches (default). Things without a mesh, such as empties, are measured from their pivot. For the goal of a foot, the default lets its sole touch.
        goes_on: moveInStepWith: go on in proportion before the start and after the end. Default false, so it stops there.
        headroom: stayOnSurface: surfaces higher than this above the object are passed by, such as a roof. 0 or less always takes the highest surface (default).
        influence: Strength from 0 to 1. Default 1. It can have keys.
        largest: limitScale: largest scale [x, y, z].
        leans: stayOnSurface: turn the object to the slope. Default false, but true for the goal of a foot, which then tilts with it.
        length: keepDistance: meters between the two origins. Default the distance at 'frame'.
        level: stayOnSurface: height of the floor without a target. For ride, also the height that its ups and downs count from. Default 0, or the height of the ankle when the goal of a foot rides. Switching the way of a foot fits 'gap' and 'level', so that it stays as high as it was.
        members: followMix: up to 8 things to follow together. They take the place of the parent, and the object stays where it is at 'frame'.
        result: moveInStepWith: what the object does in answer.
        rule: The kind of rule. Required for a new one.
        slide: keepDistance: the only axis of its parent it slides along, as a piston does. none lets it move freely (default).
        smallest: limitScale: smallest scale [x, y, z].
        source: moveInStepWith: the movement of the target that drives it.
        target: What it follows: name or ID of an object, or of a character when 'bone' is given. For stayOnSurface the ground; without one it is a level floor.
        way: keepDistance: rod keeps it exactly (default), rope at most, bumper at least. stayOnSurface: rest stands on it (default), neverThrough is free above it, ride keeps its own ups and downs, such as steps.
        width: stayOnSurface: how wide it stands in meters. The slope is taken over this width. Default 0.1, or the length of a foot.
        """
        return self._run('object_rule_set', {"object": object, "bone": bone, "clip": clip, "constraintID": constraint_id, "enabled": enabled, "frame": frame, "gap": gap, "goesOn": goes_on, "headroom": headroom, "influence": influence, "largest": largest, "leans": leans, "length": length, "level": level, "members": members, "result": result, "rule": rule, "slide": slide, "smallest": smallest, "source": source, "target": target, "way": way, "width": width})

    def game_asset_set(self, *, objects: Sequence[str], collision: Sequence[Mapping[str, Any]] | None = None, hide_below: float | None = None, levels: Sequence[Mapping[str, Any]] | None = None, screen_pixels: int | None = None) -> Any:
        """Set up detail levels (LODs) and collision shapes (colliders) of mesh objects for a game engine such as Unreal, Unity or Godot. Changes only what you pass, for all named objects in one undo step. The scene looks the same. Replies with the triangles of every level.

        objects: Mesh objects to set up alike.
        collision: Collision shapes, up to 64. A box, sphere or capsule without any sizes fits the mesh and follows it when the mesh changes later. With a size, center or turn it stays as given. Replaces the present shapes, and [] removes them. For an arch, a hut or a chair use game_asset_hollow.
        hide_below: Share of the screen height below which nothing is drawn. 0 never hides. Needs a level.
        levels: LOD1 onwards, most detailed first, up to 7. LOD0 is the object itself. Replaces the present levels, and [] removes them. A good start is [{"triangles":0.5},{"triangles":0.25},{"triangles":0.125}].
        screen_pixels: How many pixels the longest side of the object covers on screen when it is closest, 16 to 8192. Decides how large its images need to be, see game_asset_textures. 0 goes back to the default of 1080.
        """
        return self._run('game_asset_set', {"objects": objects, "collision": collision, "hideBelow": hide_below, "levels": levels, "screenPixels": screen_pixels})

    def game_asset_textures(self, *, objects: Sequence[str]) -> Any:
        """Bring down images (textures) that are too big for the size of a game asset on screen. Halves them until they have just enough points for screenPixels of game_asset_set, so the asset looks the same at its closest and takes less graphics memory. Looks at every object that shows an image and keeps it as large as the one that needs most. Leaves painted layers, shader nodes, baked light, linked libraries and images in several tiles alone. game_asset_check lists what is too big first. One undo step.

        objects: Mesh objects whose images to bring down, each with everything below it.
        """
        return self._run('game_asset_textures', {"objects": objects})

    def game_asset_check(self, *, clips: Sequence[str] | None = None, engine: Literal["gltf", "unreal", "unity", "godot"] | None = None, format: Literal["fbx", "glb", "gltf"] | None = None, objects: Sequence[str] | None = None) -> Any:
        """Check game assets before export: triangles of every detail level (LOD), collision shapes, what the chosen engine will not read, what the file format would lose, whether collision, baked textures or baked light are older than the mesh (outOfDate, with the call that renews them in warnings), how much graphics memory the images take and which are too big for the size on screen (tooBig), and with an engine or format how many materials joinColors would save. Changes and writes nothing.

        clips: Animation clips to include, such as ["Idle", "Walk"]. The first one becomes the main clip. By default all clips, and [] includes none.
        engine: The engine that will read the file. gltf keeps to the open glTF extensions.
        format: File format. By default fbx for unreal and unity, glb for godot and gltf.
        objects: Objects to check, each with everything below it. By default all objects with detail levels, collision, or textures or light that were baked.
        """
        return self._run('game_asset_check', {"clips": clips, "engine": engine, "format": format, "objects": objects})

    def game_asset_export(self, *, engine: Literal["gltf", "unreal", "unity", "godot"], objects: Sequence[str], all_or_nothing: bool | None = None, allow_loss: Sequence[Literal["lighting", "optics", "materials", "animation", "hierarchy"]] | None = None, at_origin: bool | None = None, blinking: bool | None = None, clips: Sequence[str] | None = None, eight_bones: bool | None = None, format: Literal["fbx", "glb", "gltf"] | None = None, frame: int | None = None, join_colors: bool | None = None, output_directory: str | None = None, output_path: str | None = None, overwrite: bool | None = None, unlit: bool | None = None) -> Any:
        """Export props and characters for a game engine such as Unreal, Unity or Godot, with materials, detail levels (LODs), collision, bones and clips, as FBX, GLB or glTF. Give outputDirectory for one file per object, named after it, which engines like best, or outputPath for everything in one file. An object that cannot be exported is listed in 'refused' with its reason, and the others are still written. Lights and cameras stay out unless they are below a named object.

        engine: The engine that will read the file. gltf keeps to the open glTF extensions.
        objects: Objects to export, each with everything below it. An empty that holds the parts makes one asset.
        all_or_nothing: Write no file when one object is refused. Default false.
        allow_loss: Losses you accept, by the codes that game_asset_check reports.
        at_origin: Put each object's pivot at the origin of its file, wherever it stands in the scene. Needs outputDirectory. Default false.
        blinking: Write the automatic blinking of characters into the clips. Use false when the game blinks the eyes itself. Default true.
        clips: Animation clips to include, such as ["Idle", "Walk"]. The first one becomes the main clip. By default all clips, and [] includes none.
        eight_bones: Write up to eight bones for each point instead of the four strongest. For GLB, glTF and FBX, and only for engines that read eight. An engine that reads four bends those points differently. Default false.
        format: File format. By default fbx for unreal and unity, glb for godot and gltf.
        frame: Freeze this frame instead of including the clips.
        join_colors: Put all plain colors into one small picture, so that they share one material and a game draws an object with fewer calls. The scene stays as it is. Glass, glow, textures and painted parts keep their own material, and FBX only joins equal roughness and metal. Objects stay separate. Default false.
        output_directory: Folder for one file per object. Made when it is not there.
        output_path: One file for all objects, ending in the format's own extension.
        overwrite: Replace files that are already there. Default false.
        unlit: Give objects with light in their points (light_bake) unlit materials, so that lamps in the engine do not light them twice. GLB and glTF only. Glowing and glass materials stay as they are. Default false.
        """
        return self._run('game_asset_export', {"engine": engine, "objects": objects, "allOrNothing": all_or_nothing, "allowLoss": allow_loss, "atOrigin": at_origin, "blinking": blinking, "clips": clips, "eightBones": eight_bones, "format": format, "frame": frame, "joinColors": join_colors, "outputDirectory": output_directory, "outputPath": output_path, "overwrite": overwrite, "unlit": unlit})

    def game_asset_far_picture(self, *, objects: Sequence[str], below: float | None = None, cards: int | None = None, from_above: bool | None = None) -> Any:
        """Draw props from several sides onto a few flat cards that replace them far away (impostors, billboards). Suits trees, rocks, houses and other props that stay still. The cards become the last detail level and go into every game engine export that has detail levels. Their images hold color, outline, roughness, metal, bumps and glow but no light, so the game lights them. Run it again after the prop changes, and the same cards are drawn anew with the settings they had. Parts that are separate objects are not drawn, so join them first. Replies with triangles and image sizes. One undo step.

        objects: Mesh objects, each drawn on its own.
        below: Share of the screen height below which the cards are shown, above 0 and below 1. Default 0.1, or less when the level before needs it. Larger values make larger images.
        cards: Upright cards, 1 to 3, each seen from both sides. Default 2. Use 1 for something flat and 3 for something round.
        from_above: Add a card for a camera that looks down. Default false.
        """
        return self._run('game_asset_far_picture', {"objects": objects, "below": below, "cards": cards, "fromAbove": from_above})

    def game_asset_hollow(self, *, objects: Sequence[str], keep_others: bool | None = None, limit: int | None = None) -> Any:
        """Give hollow props collision that keeps their openings free, so that a character can walk through an arch, into a hut, or sit on a chair. Splits each mesh into a few convex hulls by itself. They go into every game engine export and into physics that uses Game Asset shapes. The hulls keep their form when the mesh changes. game_asset_check then says so, and running this again fits them anew. Replies with the number of hulls and how much of the free space they still block. One undo step.

        objects: Mesh objects, each fitted on its own.
        keep_others: Keep boxes and other collision shapes that are already there, and replace only earlier fitted hulls. Default false replaces all.
        limit: Most hulls per object, 1 to 64. Default 16. Fewer are used when they are enough.
        """
        return self._run('game_asset_hollow', {"objects": objects, "keepOthers": keep_others, "limit": limit})

    def game_asset_palette(self, *, colors: Sequence[Mapping[str, Any]] | None = None, objects: Sequence[str] | None = None, palette: str | None = None) -> Any:
        """Give a set of objects one shared material with a color palette, which game engines draw fastest. Changing a swatch then recolors every asset that uses it. Each plain material becomes a swatch with its color, roughness and metal. Run it again with new objects to add swatches: old ones never move. Replaces the UVs of those faces. Swatches made from materials that follow a color of project_palette keep following it. Materials with textures, patterns, glow or transparency stay as they are, and the reply names them. The original materials stay in the project. One undo step.

        colors: Swatches to change.
        objects: Mesh objects to move to the palette. Leave out to only change colors.
        palette: Name of the shared material. Default Palette. Use the same name to add to it.
        """
        return self._run('game_asset_palette', {"colors": colors, "objects": objects, "palette": palette})

    def project_palette(self, *, collect: bool | None = None, colors: Sequence[Mapping[str, Any]] | None = None, fills: Sequence[Mapping[str, Any]] | None = None, links: Sequence[Mapping[str, Any]] | None = None, look: str | None = None, looks: Sequence[Mapping[str, Any]] | None = None, remove: bool | None = None) -> Any:
        """Named colors that a whole project shares, with looks such as Summer, Winter and Night. Choosing a look changes every material and painted point that follows the palette, in one undo step, and going back is exact. Call it without settings to read the palette. One call can make the palette, add looks and colors, link materials, paint objects and choose the look. collect makes a palette from what the project shows now. New figures from character_add take the colors named Skin, Hair, Top, Bottom, Shoes and Eyes. mesh_paint_colors can paint with a color by name.

        collect: Gather the plain materials and painted colors of the project into the palette. They keep their look and follow the palette from then on.
        colors: Colors to add or change.
        fills: Meshes or faces to paint with a palette color, on their points.
        links: Materials that follow a color. They take its color, roughness and metal.
        look: The look that the project shows from now on.
        looks: Looks to add or change. They are handled before the colors.
        remove: Remove the whole palette. Everything keeps the colors it has.
        """
        return self._run('project_palette', {"collect": collect, "colors": colors, "fills": fills, "links": links, "look": look, "looks": looks, "remove": remove})

    def mesh_bevel(self, *, object: str, width: float, angle_tolerance_degrees: float | None = None, corner: Literal["smooth", "flat", "point"] | None = None, edge_i_ds: Sequence[int] | None = None, face_direction: str | None = None, part: str | None = None, profile: float | None = None, segments: int | None = None) -> Any:
        """Bevel mesh edges (by part, edgeIDs, faceDirection, 'all' or the current edge selection).

        object: Mesh object name or UUID.
        width: Bevel width in meters.
        angle_tolerance_degrees: Tolerance for faceDirection (default 35).
        corner: How strips meet at a corner (default smooth).
        edge_i_ds: Explicit edge IDs to bevel.
        face_direction: Select edges of faces matching direction (+X,-X,+Y,-Y,+Z,-Z) or 'all' for all edges.
        part: The part in words, such as "top rim" or "vertical edges". See mesh_select_faces.
        profile: Shape of the curve: 0 hollow, 0.25 straight, 0.5 round, 1 square (default 0.5).
        segments: Number of bevel profile segments, 1 to 32 (default 1).
        """
        return self._run('mesh_bevel', {"object": object, "width": width, "angleToleranceDegrees": angle_tolerance_degrees, "corner": corner, "edgeIDs": edge_i_ds, "faceDirection": face_direction, "part": part, "profile": profile, "segments": segments})

    def mesh_reshape(self, *, action: Literal["push_pull", "shear", "solidify_faces", "wireframe_faces", "bevel_vertices"], object: str, across: Literal["x", "y", "z"] | None = None, angle: float | None = None, axis: Literal["x", "y", "z"] | None = None, corner: Literal["smooth", "flat"] | None = None, distance: float | None = None, edge_i_ds: Sequence[int] | None = None, face_i_ds: Sequence[int] | None = None, part: str | None = None, profile: float | None = None, segments: int | None = None, thickness: float | None = None, vertex_i_ds: Sequence[int] | None = None, width: float | None = None) -> Any:
        """Move, slant, thicken or round selected parts of a mesh, or turn faces into bars. Use it to change form without redrawing faces.

        action: push_pull: Move the selection the same distance away from its center, or toward it. shear: Slant the selection along one axis. solidify_faces: Turn the selected faces into a panel with thickness. wireframe_faces: Turn the selected faces into bars along their edges. bevel_vertices: Cut the selected points off, or round them.
        object: Mesh object name or UUID.
        across: shear: World axis along which the movement grows. Default y.
        angle: shear: How far the selection leans. Degrees from -89 to 89, default 15.0.
        axis: shear: World axis along which the points move. Default x.
        corner: bevel_vertices: Fill the corner with a rounded patch or with one face. Default smooth.
        distance: push_pull: Away from the center, or toward it with a negative value. Meters, default 0.1.
        edge_i_ds: Edges for push_pull, shear. Without IDs the current selection is used.
        face_i_ds: Faces for push_pull, shear, solidify_faces, wireframe_faces. Without IDs the current selection is used.
        part: The part in words, such as "top", "top rim" or "points of top". See mesh_select_faces.
        profile: bevel_vertices: 0 is hollow, 0.25 straight, 0.5 round and 1 square. Default 0.5.
        segments: bevel_vertices: Faces across the curve. From 1 to 32, default 1.
        thickness: solidify_faces: Inward, or outward with a negative value. Meters, default 0.05. wireframe_faces: Inward, or outward with a negative value. Meters, default 0.05.
        vertex_i_ds: Vertices for push_pull, shear, bevel_vertices. Without IDs the current selection is used.
        width: wireframe_faces: Width of the bars along each edge. Meters, default 0.05. bevel_vertices: Distance along each edge from the point. Meters, default 0.08.
        """
        return self._run('mesh_reshape', {"action": action, "object": object, "across": across, "angle": angle, "axis": axis, "corner": corner, "distance": distance, "edgeIDs": edge_i_ds, "faceIDs": face_i_ds, "part": part, "profile": profile, "segments": segments, "thickness": thickness, "vertexIDs": vertex_i_ds, "width": width})

    def mesh_open(self, *, action: Literal["rip", "intersect", "offset_edge_loops"], object: str, direction: int | None = None, distance: float | None = None, edge_i_ds: Sequence[int] | None = None, face_i_ds: Sequence[int] | None = None, fill: bool | None = None, keep: Literal["cut", "combine", "subtract", "keep overlap"] | None = None, part: str | None = None, separate: bool | None = None, vertex_i_ds: Sequence[int] | None = None, width: float | None = None, within: bool | None = None) -> Any:
        """Tear a mesh open, cut or join it where its own parts cross, or add edge loops beside selected edges.

        action: rip: Tear the surface open along the selected edges, or at the selected points. intersect: Cut the selected faces where they cross the rest of the mesh, or join the two. offset_edge_loops: Add an edge loop on both sides of the selected edges.
        object: Mesh object name or UUID.
        direction: rip: Choose another pair of edges to open at the point. From 0 to 63, default 0.
        distance: rip: How far one side moves. A negative value moves the other side. Meters, default 0.05.
        edge_i_ds: Edges for rip, offset_edge_loops. Without IDs the current selection is used.
        face_i_ds: Faces for intersect. Without IDs the current selection is used.
        fill: rip: Close the gap with new faces. Default false.
        keep: intersect: Only cut edges, join both parts, take the selected part away, or keep what lies in both. All but Cut need closed parts. Default cut.
        part: The part in words, such as "top", "top rim" or "points of top". See mesh_select_faces.
        separate: intersect: Also open the surface along the cut. Works with Cut. Default false.
        vertex_i_ds: Vertices for rip. Without IDs the current selection is used.
        width: offset_edge_loops: Distance from the selected edges to the new loops. Meters, default 0.05.
        within: intersect: Cut the selected faces with each other instead of with the rest. Works with Cut. Default false.
        """
        return self._run('mesh_open', {"action": action, "object": object, "direction": direction, "distance": distance, "edgeIDs": edge_i_ds, "faceIDs": face_i_ds, "fill": fill, "keep": keep, "part": part, "separate": separate, "vertexIDs": vertex_i_ds, "width": width, "within": within})

    def mesh_simplify(self, *, action: Literal["collapse", "delete_loop", "dissolve_flat", "triangles_to_quads", "reduce_subdivision"], object: str, angle: float | None = None, compare_colors: bool | None = None, compare_materials: bool | None = None, compare_seams: bool | None = None, compare_sharp: bool | None = None, compare_uvs: bool | None = None, edge_i_ds: Sequence[int] | None = None, face_angle: float | None = None, face_i_ds: Sequence[int] | None = None, keep_borders: bool | None = None, levels: int | None = None, part: str | None = None, shape_angle: float | None = None, vertex_i_ds: Sequence[int] | None = None, whole: bool | None = None) -> Any:
        """Remove detail from a mesh: collapse parts, delete loops, clear flat areas, join triangles into quads or undo subdivision.

        action: collapse: Shrink each connected group of selected edges or faces to one point. delete_loop: Remove edge loops and join the faces on both sides. dissolve_flat: Remove edges and points where the surface is nearly flat. triangles_to_quads: Pair adjoining triangles into quads. reduce_subdivision: Undo even subdivision to get a coarser mesh.
        object: Mesh object name or UUID.
        angle: dissolve_flat: Largest bend that still counts as flat. Degrees from 0 to 180, default 5.0.
        compare_colors: triangles_to_quads: Keep edges where the vertex colors do not meet. Default true.
        compare_materials: triangles_to_quads: Keep edges between materials. Default true.
        compare_seams: triangles_to_quads: Keep seam edges. Default true.
        compare_sharp: triangles_to_quads: Keep sharp edges. Default true.
        compare_uvs: triangles_to_quads: Keep edges where the UVs do not meet. Default true.
        edge_i_ds: Edges for collapse, delete_loop, dissolve_flat, reduce_subdivision. Without IDs the current selection is used, or else the whole mesh for dissolve_flat, reduce_subdivision.
        face_angle: triangles_to_quads: Largest bend between two triangles. Degrees from 0 to 180, default 40.0.
        face_i_ds: Faces for collapse, dissolve_flat, triangles_to_quads, reduce_subdivision. Without IDs the current selection is used, or else the whole mesh for dissolve_flat, triangles_to_quads, reduce_subdivision.
        keep_borders: dissolve_flat: Keep edges between materials and UV islands, and seams, sharp and creased edges. Default true.
        levels: reduce_subdivision: How many subdivision steps to undo. From 1 to 8, default 1.
        part: The part in words, such as "top", "top rim" or "points of top". See mesh_select_faces.
        shape_angle: triangles_to_quads: How far a quad corner may be from square. Degrees from 0 to 180, default 40.0.
        vertex_i_ds: Vertices for collapse, dissolve_flat, reduce_subdivision. Without IDs the current selection is used, or else the whole mesh for dissolve_flat, reduce_subdivision.
        whole: delete_loop: Follow each selected edge around its loop. Default true.
        """
        return self._run('mesh_simplify', {"action": action, "object": object, "angle": angle, "compareColors": compare_colors, "compareMaterials": compare_materials, "compareSeams": compare_seams, "compareSharp": compare_sharp, "compareUVs": compare_uvs, "edgeIDs": edge_i_ds, "faceAngle": face_angle, "faceIDs": face_i_ds, "keepBorders": keep_borders, "levels": levels, "part": part, "shapeAngle": shape_angle, "vertexIDs": vertex_i_ds, "whole": whole})

    def edge_set_values(self, *, object: str, bevel_weight: float | None = None, crease: float | None = None, edge_i_ds: Sequence[int] | None = None, length: float | None = None, part: str | None = None) -> Any:
        """Set the exact length, crease or bevel weight of several mesh edges at once. Use it for precise sizes and for edges that stay sharp or round.

        object: Mesh object name or UUID.
        bevel_weight: From 0 to 1. Share of the width of a Bevel modifier whose filter is weight.
        crease: From 0 to 1. How sharp the edges stay under Subdivide.
        edge_i_ds: Edges to change. Without IDs the current edge selection is used.
        length: Length of every edge in meters. Connected edges stay centered.
        part: The part in words, such as "top rim" or "vertical edges". See mesh_select_faces.
        """
        return self._run('edge_set_values', {"object": object, "bevelWeight": bevel_weight, "crease": crease, "edgeIDs": edge_i_ds, "length": length, "part": part})

    def object_set_shape(self, *, object: str, cap_ends: bool | None = None, depth: float | None = None, divisions: int | None = None, fan: bool | None = None, height: float | None = None, kind: Literal["cube", "plane", "circle", "uvSphere", "geoSphere", "cylinder", "cone", "torus"] | None = None, major_radius: float | None = None, minor_radius: float | None = None, minor_segments: int | None = None, radius: float | None = None, radius_bottom: float | None = None, radius_top: float | None = None, rings: int | None = None, seg_x: int | None = None, seg_z: int | None = None, segments: int | None = None, width: float | None = None) -> Any:
        """Change the size, segments or kind of a basic shape after it was added. Use it until the surface itself is edited. Settings you leave out stay.

        object: Mesh object name or UUID.
        cap_ends: Closed Ends (cylinder, cone).
        depth: Depth in meters (cube, plane).
        divisions: Detail, 1 to 64 (geoSphere).
        fan: Triangles from Center (circle).
        height: Height in meters (cube, cylinder, cone).
        kind: Turns it into another basic shape, which starts from its usual settings.
        major_radius: Radius in meters (torus).
        minor_radius: Thickness in meters (torus).
        minor_segments: Sides, 3 to 256 (torus).
        radius: Radius in meters (circle, uvSphere, geoSphere, cylinder).
        radius_bottom: Bottom Radius in meters (cone).
        radius_top: Top Radius in meters (cone).
        rings: Rings, 2 to 256 (uvSphere).
        seg_x: Columns, 1 to 512 (plane).
        seg_z: Rows, 1 to 512 (plane).
        segments: Segments, 3 to 512 (circle, uvSphere, cylinder, cone, torus).
        width: Width in meters (cube, plane).
        """
        return self._run('object_set_shape', {"object": object, "capEnds": cap_ends, "depth": depth, "divisions": divisions, "fan": fan, "height": height, "kind": kind, "majorRadius": major_radius, "minorRadius": minor_radius, "minorSegments": minor_segments, "radius": radius, "radiusBottom": radius_bottom, "radiusTop": radius_top, "rings": rings, "segX": seg_x, "segZ": seg_z, "segments": segments, "width": width})

    def surface_edit(self, *, action: Literal["add", "read", "set_points", "add_row", "remove_row", "adjust", "convert"], across_count: int | None = None, across_smoothness: int | None = None, along_smoothness: int | None = None, detail: int | None = None, direction: Literal["across", "along"] | None = None, flipped: bool | None = None, material: str | None = None, name: str | None = None, object: str | None = None, points: Sequence[int] | None = None, positions: Sequence[Vector] | None = None, row: int | None = None, shape: Literal["patch", "cylinder", "sphere", "torus"] | None = None, translation: Vector | None = None, weights: Sequence[float] | None = None) -> Any:
        """Add or change a smooth surface shaped by a grid of control points (NURBS). Use it for car bodies, shells and other flowing forms.

        action: add: a new surface from a shape or positions. read: its points. set_points: move points or set weights. add_row: more points, same shape. remove_row: fewer points. adjust: smoothness, detail or front side. convert: turn it into an ordinary mesh.
        across_count: add with positions: points in each row.
        across_smoothness: 1 to 8 across, below the number of points. 1 is straight, 3 is usual.
        along_smoothness: 1 to 8 along, below the number of rows. 1 is straight, 3 is usual.
        detail: Mesh faces between two rows of points, 1 to 64, default 8.
        direction: add_row and remove_row: which way the rows are counted.
        flipped: adjust: turn the front to the other side.
        material: add: material name or UUID.
        name: add: object name.
        object: Surface name or UUID. Needed for every action except add.
        points: set_points: point numbers from 0, counted across first, as read returns them.
        positions: add: all points of an open surface, row by row, instead of a shape. set_points: one position for each of points.
        row: add_row: the row before the new one, from 0. remove_row: the row to take out.
        shape: add: starting shape, default patch.
        translation: add: object position [x,y,z] in meters.
        weights: One weight per position or point. Above 1 pulls the surface closer.
        """
        return self._run('surface_edit', {"action": action, "acrossCount": across_count, "acrossSmoothness": across_smoothness, "alongSmoothness": along_smoothness, "detail": detail, "direction": direction, "flipped": flipped, "material": material, "name": name, "object": object, "points": points, "positions": positions, "row": row, "shape": shape, "translation": translation, "weights": weights})

    def modifier_shape(self, *, kind: Literal["body", "build", "follow", "hide", "project", "relief", "span", "triangulate", "waves"], object: str, modifier: str | None = None, settings: Mapping[str, Any] | None = None) -> Any:
        """Add picture relief, waves, a bend between two objects, build up, follow, body from edges, a projected picture, hide part or triangulate, or change one that is there.

        kind: What to add. With 'modifier', the kind it already has.
        object: Mesh object name or UUID.
        modifier: Name or UUID of an existing modifier to change instead of adding one.
        settings: Settings by kind, in meters, degrees and seconds. relief: image, height, level 0-1, direction outward/x/y/z, repeats, uvLayer. waves: shape rows/rings, height, length, speed, shift, angle, fade, up, center. span: from, to, axis, leaving, arriving (+X, -X, +Y...), bend, sag, roll, stretch. build: order rise/scatter/asMade, axis, reversed, wholeParts, seed, seconds (0 uses progress), start, progress 0-1. follow: targetObject, manner surface/cage/object, strength, reach, smoothing. body: radius, detail, smoothing. project: source, width, aspect, roll, uvLayer. hide and triangulate have none. Objects and pictures are given by UUID.
        """
        return self._run('modifier_shape', {"kind": kind, "object": object, "modifier": modifier, "settings": settings})

    def modifier_limit(self, *, modifier: str, object: str, area: Literal["whole", "group", "bone", "mask", "height", "near", "picture"] | None = None, axis: Literal["x", "y", "z"] | None = None, bone: str | None = None, end: float | None = None, from_: float | None = None, full: float | None = None, group: str | None = None, hidden_in: Sequence[Literal["canvas", "editMode", "finalRender"]] | None = None, image: str | None = None, inverted: bool | None = None, near: str | None = None, to: float | None = None, uv_layer: int | None = None) -> Any:
        """Limit a modifier to part of the mesh by a vertex group, bone, sculpt mask, height, distance or picture, and choose where it is shown.

        modifier: Name or UUID of the modifier.
        object: Mesh object name or UUID.
        area: Where it works. Omit to leave that as it is.
        axis: height: the object axis that points up (default y).
        bone: bone: name or UUID of a bone that moves this mesh.
        end: near: the area ends at this distance in meters (default 1).
        from_: height: meters in object space where the area begins.
        full: near: the area is full within this distance in meters (default 0.2).
        group: group: name or UUID of the vertex group.
        hidden_in: Places that leave the modifier out. An empty list shows it everywhere.
        image: picture: name or UUID of a picture in the project. Bright parts are inside.
        inverted: Work everywhere outside the area instead (default false).
        near: near: name or UUID of the object to measure the distance from.
        to: height: meters where the area is full.
        uv_layer: picture: UV map ID. Omit for the main map.
        """
        return self._run('modifier_limit', {"modifier": modifier, "object": object, "area": area, "axis": axis, "bone": bone, "end": end, "from": from_, "full": full, "group": group, "hiddenIn": hidden_in, "image": image, "inverted": inverted, "near": near, "to": to, "uvLayer": uv_layer})

    def modifier_copy(self, *, from_: str, to: Sequence[str], modifiers: Sequence[str] | None = None, replace: bool | None = None) -> Any:
        """Copy modifiers from one mesh object to others in one undo step. Reports what could not come along.

        from_: Object that has the modifiers.
        to: Objects that receive them, by name or UUID.
        modifiers: Names or UUIDs of the modifiers to copy. Omit for all of them.
        replace: Remove the modifiers that the other objects have (default false).
        """
        return self._run('modifier_copy', {"from": from_, "to": to, "modifiers": modifiers, "replace": replace})

    def group_edit(self, *, action: Literal["list", "assign", "fill", "soften", "rename", "remove"], object: str, area: Literal["height", "near", "picture"] | None = None, axis: Literal["x", "y", "z"] | None = None, end: float | None = None, from_: float | None = None, full: float | None = None, group: str | None = None, image: str | None = None, name: str | None = None, near: str | None = None, to: float | None = None, uv_layer: int | None = None, vertex_i_ds: Sequence[int] | None = None, weight: float | None = None, width: float | None = None) -> Any:
        """List, make, fill, soften, rename or remove the vertex groups of a mesh. A group is a named area with a weight for each vertex.

        action: assign gives vertexIDs a weight and makes the group if needed. fill measures the area by height, near or picture. soften gives it a soft edge.
        object: Mesh object name or UUID.
        area: fill: what to measure.
        axis: height: the object axis that points up (default y).
        end: near: the area ends at this distance in meters (default 1).
        from_: height: meters in object space where the area begins.
        full: near: the area is full within this distance in meters (default 0.2).
        group: Name or UUID of the group.
        image: picture: name or UUID of a picture in the project. Bright parts are inside.
        name: rename: the new name.
        near: near: name or UUID of the object to measure the distance from.
        to: height: meters where the area is full.
        uv_layer: picture: UV map ID. Omit for the main map.
        vertex_i_ds: assign: the vertices. Without IDs the current selection is used.
        weight: assign: from 0 to 1 (default 1). 0 takes vertices out.
        width: soften: how far the edge fades out, in the object's space. Leave out for a fitting width. Repeat to widen it.
        """
        return self._run('group_edit', {"action": action, "object": object, "area": area, "axis": axis, "end": end, "from": from_, "full": full, "group": group, "image": image, "name": name, "near": near, "to": to, "uvLayer": uv_layer, "vertexIDs": vertex_i_ds, "weight": weight, "width": width})

    def composite_graph(self, *, action: Literal["operations", "inspect", "look", "build", "add", "insert", "set", "pick", "connect", "disconnect", "remove", "duplicate", "mute", "output", "source", "tidy", "activate", "render", "clear"], aperture_f_stop: float | None = None, bounces: int | None = None, camera: str | None = None, colors: Literal["scene", "file"] | None = None, denoise: bool | None = None, distance: float | None = None, draft: bool | None = None, engine: Literal["raster", "pathtracer"] | None = None, focus_distance: float | None = None, frame: int | None = None, from_: str | None = None, height: int | None = None, include_image: bool | None = None, input: str | None = None, inputs: Mapping[str, Any] | None = None, layer: str | None = None, look: Literal["studio", "softGlow", "cinema", "crisp", "noir", "dreamy", "depthHaze", "shallowFocus", "objectInColor"] | None = None, materials: Sequence[str] | None = None, name: str | None = None, names: Sequence[str] | None = None, node: str | None = None, nodes: Sequence[Mapping[str, Any]] | None = None, objects: Sequence[str] | None = None, on: bool | None = None, operation: str | None = None, path: str | None = None, picture: str | None = None, quality: Literal["draft", "good", "final"] | None = None, region: Sequence[float] | None = None, samples: int | None = None, scene: str | None = None, scene_glow: bool | None = None, settings: Mapping[str, Any] | None = None, shutter: float | None = None, spp: int | None = None, tame_dots: float | None = None, transparent: bool | None = None, width: int | None = None, x: float | None = None, y: float | None = None) -> Any:
        """Edit the project's compositing graph, which finishes renders after the image is made: color, glow, blur by distance, masks, blending and more. operations lists every operation with inputs and settings. look finishes the shot in a ready look, such as cinema, noir or dreamy, uses it in renders and returns a quick picture; light and objects stay as they are. It replaces the graph. build replaces it with your own nodes. add, set, connect, disconnect, remove, duplicate, mute, output, source and tidy change it. activate uses it in renders or not. render returns the picture of any node, or writes it to a PNG file. clear removes the graph. Every change is one undo step. insert puts an operation into the chain after a node and wires what it needs. pick adds the object or material at a place in the picture to a mask, or takes it out.

        action: What to do
        aperture_f_stop: Depth-of-field f-stop (0 = sharp). Defaults to the camera's own, then the project's.
        bounces: Path tracer maximum bounces for render (1-16, default 6).
        camera: For source: camera object name or UUID.
        colors: For output, with or without node: scene gives the finished picture the exposure and tone mapping of the scene, file leaves the colors of images as they are. Default is file when nothing in the graph is a render.
        denoise: Remove path tracer noise for render (default true).
        distance: For looks with distance: meters from the camera to the subject. Default is measured to objects, or to the middle of the picture.
        draft: For render: coarser surfaces, as the canvas shows while something is dragged. Default false.
        engine: For render: raster is Quick, pathtracer is Realistic. Default pathtracer.
        focus_distance: Focus distance in meters. Defaults to the camera's own, then the project's.
        frame: For render, pick and look. Default 0.
        from_: Node whose result goes in, for connect. For insert: connect only this node to the new one.
        height: For render. Default follows the width.
        include_image: Put the picture in the reply. For look the default is true, for render only without path.
        input: Input name, for connect and disconnect. connect takes the first one that fits by default, disconnect without it frees all inputs.
        layer: For source: view layer name or UUID.
        look: Ready look
        materials: Materials of a materialMask.
        name: Name of a new node, a new name for set, or the name of a source.
        names: Several nodes for remove, duplicate and mute, instead of node.
        node: Node name or UUID.
        nodes: For build: all nodes. Inputs may stay open: effects pass their picture on and a missing mask means everywhere.
        objects: Objects of an objectMask, or what the look objectInColor keeps.
        on: For activate and mute, default true. For look: whether renders use it. Default is yes, unless activate switched the graph off.
        operation: Operation type from the operations action, such as glare or colorBalance.
        path: PNG file to write, for render. Without it the picture comes back in the reply.
        picture: For source: project image name or UUID, instead of a render. With node, that node reads the source; without it, the source called name changes for every node that reads it.
        quality: Path tracer quality. spp, bounces and denoise still win.
        region: Only a part of the picture: left, top, width, height, each 0 to 1. Exported passes stay whole.
        samples: For render. Path tracing samples, 1 to 1024, default 32. For raster 1 or 4, default 4.
        scene: For source: scene name or UUID.
        scene_glow: Path tracer: the scene's glow. Default from the project, or true.
        shutter: Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project.
        spp: For the pathtracer, the same as samples, which wins.
        tame_dots: Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting.
        transparent: For render: see-through background. Default false.
        width: For render. Default is the render width of the project.
        x: Place of the card. For pick: place in the picture, 0 at the left to 1.
        y: Place of the card. For pick: place in the picture, 0 at the top to 1.
        """
        return self._run('composite_graph', {"action": action, "apertureFStop": aperture_f_stop, "bounces": bounces, "camera": camera, "colors": colors, "denoise": denoise, "distance": distance, "draft": draft, "engine": engine, "focusDistance": focus_distance, "frame": frame, "from": from_, "height": height, "includeImage": include_image, "input": input, "inputs": inputs, "layer": layer, "look": look, "materials": materials, "name": name, "names": names, "node": node, "nodes": nodes, "objects": objects, "on": on, "operation": operation, "path": path, "picture": picture, "quality": quality, "region": region, "samples": samples, "scene": scene, "sceneGlow": scene_glow, "settings": settings, "shutter": shutter, "spp": spp, "tameDots": tame_dots, "transparent": transparent, "width": width, "x": x, "y": y})

    def deliver_shots(self, *, action: Literal["create", "run"], aperture_f_stop: float | None = None, bounces: int | None = None, compositing: bool | None = None, denoise: bool | None = None, engine: Literal["raster", "pathtracer"] | None = None, filename: str | None = None, focus_distance: float | None = None, fps: int | None = None, fps_denominator: int | None = None, height: int | None = None, output_directory: str | None = None, path: str | None = None, quality: Literal["draft", "good", "final"] | None = None, resume: bool | None = None, samples: int | None = None, scene_glow: bool | None = None, shots: Sequence[Mapping[str, Any]] | None = None, shutter: float | None = None, spp: int | None = None, tame_dots: float | None = None, transparent: bool | None = None, version: str | None = None, width: int | None = None) -> Any:
        """Collect shots in a list and render them all. create saves the list with a copy of the project in a new folder and returns its job file. run renders a job file; resume continues an interrupted one. Pictures and movies go through the project's compositing graph when it is used in renders.

        action: What to do
        aperture_f_stop: Depth-of-field f-stop (0 = sharp). Defaults to the camera's own, then the project's.
        bounces: Path tracer maximum bounces (1-16, default 6).
        compositing: false leaves the compositing graph out. true also applies it to EXR files.
        denoise: Remove path tracer noise (default true).
        engine: Render engine (default raster).
        filename: File names with {shot} and {frame}. Default {shot}-{frame}.
        focus_distance: Focus distance in meters. Defaults to the camera's own, then the project's.
        fps: Frames per second, or its numerator. Default 24.
        fps_denominator: Such as 1001. Default 1.
        height: Default is the render height of the project.
        output_directory: For create: the folder in which the new folder is made.
        path: For run: path to the job.json file.
        quality: Path tracer quality. spp, bounces and denoise still win.
        resume: For run: continue earlier work. Default false.
        samples: Raster samples: 1 or 4.
        scene_glow: Path tracer: the scene's glow, as in the live view. Default from the project, or true.
        shots: For create.
        shutter: Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project.
        spp: Path tracer samples per pixel (1-4096). Defaults to the project's Realistic settings, or 32.
        tame_dots: Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting.
        transparent: Transparent background. Default is the setting of the project.
        version: Name of the output folder. Default Review-01.
        width: Default is the render width of the project.
        """
        return self._run('deliver_shots', {"action": action, "apertureFStop": aperture_f_stop, "bounces": bounces, "compositing": compositing, "denoise": denoise, "engine": engine, "filename": filename, "focusDistance": focus_distance, "fps": fps, "fpsDenominator": fps_denominator, "height": height, "outputDirectory": output_directory, "path": path, "quality": quality, "resume": resume, "samples": samples, "sceneGlow": scene_glow, "shots": shots, "shutter": shutter, "spp": spp, "tameDots": tame_dots, "transparent": transparent, "version": version, "width": width})

    def render_workers(self, *, action: Literal["list"]) -> Any:
        """List paired render workers available to this client. Pairing and trust changes require MacPoly.

        action: List paired workers.
        """
        return self._run('render_workers', {"action": action})

    def render_dispatch(self, *, action: Literal["check", "submit"], backend: Literal["metal", "cudaOptix", "mixed"], mode: Literal["single", "pool"], path: str, worker_ids: Sequence[str], include_local: bool | None = None, review_id: str | None = None, submission_id: str | None = None) -> Any:
        """Check an authorized shot list for distributed rendering. Review the result before submitting with the same job and workers. Use a clean script session with folder access.

        action: Check the job or submit a reviewed job.
        backend: Match the selected devices. Mixed assigns separate shots to paired Metal and CUDA/OptiX workers in order.
        mode: Single requires one worker. Pool assigns whole shots in worker order.
        path: Path to the authorized job.json from deliver_shots.
        worker_ids: Workers selected from render_workers.
        include_local: Local tracing is unavailable. Omit or use false.
        review_id: Required for submit. Use the review ID returned by check.
        submission_id: Optional submission ID. Reuse it when retrying the same submission.
        """
        return self._run('render_dispatch', {"action": action, "backend": backend, "mode": mode, "path": path, "workerIDs": worker_ids, "includeLocal": include_local, "reviewID": review_id, "submissionID": submission_id})

    def render_jobs(self, *, action: Literal["list", "status", "pause", "resume", "cancel"], job_id: str | None = None, path: str | None = None) -> Any:
        """List authorized distributed render jobs or inspect, pause, resume or cancel one. Scripts require a clean session and folder access for individual jobs.

        action: Operation on the render queue.
        job_id: Required for all actions except list.
        path: Path to the authorized job.json. Required for scripts except when listing jobs.
        """
        return self._run('render_jobs', {"action": action, "jobID": job_id, "path": path})

    def mesh_budget(self, *, object: str, triangles: int, only_tell: bool | None = None, protect: Sequence[str] | None = None, protection: float | None = None, symmetric: bool | None = None) -> Any:
        """Bring a mesh down to a number of triangles, such as 800 for a game. Keeps outline, UV maps, materials, bone weights and shape keys. Says the smallest count when it cannot.

        object: Mesh object name or UUID.
        triangles: Triangles to end with. The result has this many or up to a few fewer.
        only_tell: Answer with the counts and change nothing (default false).
        protect: Parts that keep more detail, such as head and hands. A bone brings the bones below it. mask uses the sculpt mask.
        protection: From 0 to 1 (default 0.8). 1 leaves the protected parts exactly as they are.
        symmetric: Keep left and right alike when they are (default true).
        """
        return self._run('mesh_budget', {"object": object, "triangles": triangles, "onlyTell": only_tell, "protect": protect, "protection": protection, "symmetric": symmetric})

    def character_hands(self, *, character: str, amount: float | None = None, clip: str | None = None, curl: float | None = None, frame: int | None = None, grasp: Literal["auto", "around", "pinch", "between"] | None = None, grip: str | None = None, pose: Literal["rest", "relaxed", "open", "fist", "point", "hip", "hold", "pinch"] | None = None, side: Literal["left", "right", "both"] | None = None, spread: float | None = None, thumb: float | None = None, toward: Literal["rest", "relaxed", "open", "fist", "point", "hip", "hold", "pinch"] | None = None, wrist: bool | None = None) -> Any:
        """Pose the fingers of a character, or close its hands around an object until every finger touches it. Needs a bone for every finger joint: characters from character_add with detail medium or more, and most imported ones. With grip the palm goes to the object first, so attaching the object to one hand and gripping it with side both is enough for a hold with two hands. One undo step.

        character: Name or UUID of the character or its armature.
        amount: How far to go toward it, 0 to 1. Default 0.5.
        clip: Animation name or UUID. Without it the pose holds everywhere: in the still pose and in every clip that moves these fingers.
        curl: On top of the pose: -1 opens the fingers, 1 closes them to a fist. Default 0.
        frame: With clip: set a key only at this frame, to open or close the hand over time. Without it the pose holds for the whole clip.
        grasp: With grip: how to hold it. pinch takes it between the tips of thumb and index finger, for cards, letters, flowers, needles, keys or a cup by its handle. between takes it between index and middle finger. around closes the whole hand. The free fingers stay loose, and curl and spread move only them. Default auto: pinch for what is thinner than about a centimeter, otherwise around.
        grip: Name or UUID of the object to close around, such as a hammer. In a clip each finger stays on it while it moves.
        pose: The pose to begin with. hip lays the palm on the side of the waist, on the body or the clothes there, with the elbow out and the fingers forward, hold a hand around a handle, pinch the tips of thumb and index finger together, rest the flat hand as built. Default relaxed, or hold with grip.
        side: Which hand. Default both. With grip, a hand that is not near the object only takes the pose.
        spread: -1 presses the fingers together, 1 fans them out. Default 0.
        thumb: -1 moves the thumb out to the side, 1 in over the palm. Default 0.
        toward: A second pose to blend with.
        wrist: With grip: bring palm and object together first. What the hand carries settles into its palm and keeps its direction: the hand turns to it. To anything else within reach the hand moves and turns with its arm, such as the second hand on a hammer. With pose hip: move the arm so that the hand rests there, in the clip, or in the still pose without one. Default true. false moves only the fingers.
        """
        return self._run('character_hands', {"character": character, "amount": amount, "clip": clip, "curl": curl, "frame": frame, "grasp": grasp, "grip": grip, "pose": pose, "side": side, "spread": spread, "thumb": thumb, "toward": toward, "wrist": wrist})

    def character_ruffle(self, *, action: Literal["add", "change", "remove", "list"], character: str, bloomers: bool | None = None, bloomers_length: float | None = None, border: float | None = None, color: str | None = None, creases: float | None = None, depth: float | None = None, edge: Literal["plain", "folded", "lace"] | None = None, evenness: float | None = None, facing: float | None = None, flare: float | None = None, fullness: float | None = None, gathers: float | None = None, lace_depth: float | None = None, layers: int | None = None, length: float | None = None, lift: float | None = None, opening: float | None = None, over: float | None = None, place: Literal["waist", "neck", "sleeves", "wrists"] | None = None, points: float | None = None, print: Literal["none", "cardSuits", "trim", "dots", "stripes", "checks"] | None = None, rise: float | None = None, ruffle: str | None = None, seed: int | None = None, slit: float | None = None, spread: float | None = None, start: float | None = None, stiffness: float | None = None, stitches: bool | None = None, style: Literal["layeredSkirt", "cardSkirt", "overskirt", "heavyCloth", "coatTails", "collar", "sleeves", "cuffs"] | None = None, swing: float | None = None, swirl: float | None = None, symbol_rows: float | None = None, symbol_size: float | None = None, symbols: Sequence[str] | None = None, tails: float | None = None, top: float | None = None, triangles: int | None = None, trim: str | None = None, waves: float | None = None) -> Any:
        """Gather cloth into folds on a character: layered skirts, overskirts, collars, puffed sleeves and cuffs, with lace. It fits the body and its clothes and bends with it. Put clothes on first. One undo step.

        action: add makes a new one. change needs ruffle, and without settings it fits it again. remove needs ruffle. list shows all with their settings.
        character: Name or UUID of the character, its armature or something it wears.
        bloomers: Short bloomers under a skirt. They keep hips and upper thighs covered in every pose. On unless turned off.
        bloomers_length: How far down the thighs the bloomers under a skirt reach, where 1 is usual. Longer ones cover more when a skirt flies up. 0.8 to 1.9.
        border: How wide a border in the second color runs along the hem, and along the open edges of a coat or an overskirt. 0 leaves it out. 0.0 to 1.0.
        color: The cloth, such as #f0e6d2.
        creases: Turns a puffed sleeve into one smooth puff with a few slanted folds that start at the shoulder and the elbow. 0 lets all folds run along the arm. 0.0 to 1.0.
        depth: How deep each fold is. Deeper folds are also wider and fewer. 0.0 to 1.0.
        edge: plain, a folded hem, or lace with holes.
        evenness: 0 lets folds differ in width, depth and height. 1 makes them all alike. 0.0 to 1.0.
        facing: Which way the short or open side faces, in degrees. 0 is in front, positive goes to the left of the wearer. -180.0 to 180.0.
        flare: 0 hangs straight down, 1 stands far out. 0.0 to 1.0.
        fullness: How many times longer the cloth is than the edge it is gathered to. More gives more folds. 1.1 to 4.0.
        gathers: Fine folds that run down from the seam of a skirt or overskirt, and into a puffed sleeve from both its seams. 0 leaves the cloth smooth there. 0.0 to 1.0.
        lace_depth: How deep the lace hangs below the hem, where 1 is usual. Its pattern gets finer or coarser with it. For no lace, choose another edge. 0.2 to 1.5.
        layers: Tiers above each other, 1 to 8.
        length: How long it is, where 1 is usual for the place. 0.3 to 2.0.
        lift: Lets the hems fly up, as in a turn. 0.0 to 1.0.
        opening: How much of the way around stays open in front, for an overskirt. Near the end only a ribbon is left, opposite to the open side. 0.0 to 0.92.
        over: Of two ruffles at one place, the one with the higher number lies over the other. With equal numbers the newer one does. 0.0 to 9.0.
        place: For add: a skirt at the waist, a collar at the neck, puffed sleeves on both upper arms, or cuffs at both wrists.
        points: How far the cloth runs out into points at its open ends and behind. 0.0 to 1.0.
        print: A picture on the cloth: card suits with gold trim, only the trim, dots, stripes or checks.
        rise: How much shorter it is in front than behind. 0.0 to 0.8.
        ruffle: Name or UUID of the ruffle to change or remove.
        seed: Another number gives other folds, 0 to 1000000.
        slit: Where a narrow opening begins on its way down, as a share of the length. Layers above it are closed. An opening from 0.3 on is open from the top. 0.0 to 0.9.
        spread: How much of the way around the short part reaches. Small values make a slit. 0.15 to 1.0.
        start: How far up it starts, in lengths of a cuff for cuffs. 0 is the usual place. Below 0 a collar sits lower, on the collar of the blouse. -0.5 to 3.0.
        stiffness: For skirts that swing: from loose and slow to springy and quick. 0.0 to 1.0.
        stitches: A line of stitches above the edge.
        style: Begin with a finished look, at its own place. Other settings here change it. heavyCloth is an overskirt with broad, uneven folds, coatTails has a split behind.
        swing: For skirts: how far they swing behind the hips in moves and settle afterwards. The front stays down. What lies over a skirt goes with it. At 0 they only follow the legs. 0.0 to 1.0.
        swirl: How far the hems lag behind in a turn. Positive goes to the left of the wearer. -1.0 to 1.0.
        symbol_rows: 0 prints hearts, clubs and diamonds at one height. Higher values alternate them between two rows and set them closer together. 0.0 to 1.0.
        symbol_size: How large printed hearts, clubs and diamonds are. 1 is the usual size. 0.5 to 1.4.
        symbols: Printed symbols with places of their own instead of the even ones, up to 60. Each is a text: heart, club, diamond or spade, then tier (1 is the uppermost), angle (0 in front, positive to the wearer's left, -180 to 180), height (0 to 1), size (0.3 to 2) and, if you like, width (0.4 to 1.5, 1 is usual), such as heart 1 -20 0.5 0.8. They always stay whole. An empty list brings back the even ones.
        tails: Splits a single layer behind into two tails, like those of a coat: how far up the split goes. Points then gives each tail one tip. 0.0 to 0.9.
        top: How much of the length the smooth top layer covers, when there are several layers. 0.15 to 0.8.
        triangles: The most triangles it may have. 0 takes the limit away. If it is too small, the reply names the smallest that works.
        trim: Lace and stitches, such as #fff8e8.
        waves: Large, uneven waves in the hems of a skirt or overskirt, with edges that curl up and show the inside. 0.0 to 1.0.
        """
        return self._run('character_ruffle', {"action": action, "character": character, "bloomers": bloomers, "bloomersLength": bloomers_length, "border": border, "color": color, "creases": creases, "depth": depth, "edge": edge, "evenness": evenness, "facing": facing, "flare": flare, "fullness": fullness, "gathers": gathers, "laceDepth": lace_depth, "layers": layers, "length": length, "lift": lift, "opening": opening, "over": over, "place": place, "points": points, "print": print, "rise": rise, "ruffle": ruffle, "seed": seed, "slit": slit, "spread": spread, "start": start, "stiffness": stiffness, "stitches": stitches, "style": style, "swing": swing, "swirl": swirl, "symbolRows": symbol_rows, "symbolSize": symbol_size, "symbols": symbols, "tails": tails, "top": top, "triangles": triangles, "trim": trim, "waves": waves})

    def character_strap(self, *, character: str, bow: bool | None = None, closed: bool | None = None, detail: float | None = None, dip: float | None = None, edge: float | None = None, eyelets: int | None = None, fittings: Sequence[Mapping[str, Any]] | None = None, form: Literal["strap", "lacing", "corset", "sole"] | None = None, height: float | None = None, holes: int | None = None, lean: float | None = None, leather: str | None = None, metal: str | None = None, name: str | None = None, overlap: float | None = None, panels: int | None = None, part: Literal["neck", "chest", "waist", "hips", "corset", "left_upper_arm", "right_upper_arm", "left_forearm", "right_forearm", "left_shoulder", "right_shoulder", "left_foot", "right_foot", "left_thigh", "right_thigh", "left_shin", "right_shin"] | None = None, points: Sequence[Sequence[float]] | None = None, remove: bool | None = None, set: Literal["corset", "shoulders", "belt", "thigh", "cuffs", "bracers", "boots"] | None = None, span: float | None = None, stitched: bool | None = None, strap: str | None = None, sweep: float | None = None, thickness: float | None = None, thread: str | None = None, tilt: float | None = None, turn: float | None = None, width: float | None = None) -> Any:
        """Put belts, straps, cuffs, boot lacing, buckles and hanging pouches on a character, or change them. They lie on its clothes and move with it. One undo step.

        character: Name or UUID of the character, its armature or something it wears. Dress it first.
        bow: For a lacing: ends in a bow.
        closed: For points: true goes back to the first point.
        detail: 0.5 is light for games, 1 is usual, 2 is for close-ups.
        dip: For a corset: how far its lower edge comes to a point in front, in meters.
        edge: 0 square to 1 round.
        eyelets: For a lacing: 2 to 40 pairs.
        fittings: Everything on the strap. This list takes the place of the old one.
        form: Default strap. lacing is a cord between two rows of eyelets, corset a bodice with boning, sole a thick sole with a heel for a boot.
        height: How far up the part: 0 at its lower end to 1 at its upper end.
        holes: 0 to 24.
        lean: Degrees that it leans to the front, -60 to 60.
        leather: Such as #6b4a2f.
        metal: The color of buckles and hooks.
        name: Name of a new strap.
        overlap: How far the end goes on beyond the buckle, in meters.
        panels: For a corset: 4 to 32.
        part: The part of the body it goes around, or up along with span.
        points: Instead of a part: places on the surface that it runs along, in the space of the character.
        remove: True takes off the named strap, or all of them when none is named.
        set: A ready set. corset is the bodice with three buckled straps. belt is a tool belt with a pouch, vial, key, watch and a long strap with a ring. bracers are wide cuffs with two straps each. boots has soles, lacing and four straps.
        span: 0 goes around the part. More goes up along it, over this share of the part. A lacing needs it. Over a shoulder: how far down both ends reach.
        stitched: A line of stitches along both edges.
        strap: Name or UUID of a strap it wears, to change or remove that one. Without it, a new strap is added.
        sweep: Degrees that it goes around: 360 closes, less leaves both ends open. turn is then its middle.
        thickness: Meters. For a lacing, of the cord.
        thread: The color of stitches and cords.
        tilt: Degrees that it leans to the side, -60 to 60.
        turn: Where it closes: degrees from the front of the body toward its left. 0 is the front.
        width: Meters. For a lacing, from one row of eyelets to the other. For a corset or a sole, its height.
        """
        return self._run('character_strap', {"character": character, "bow": bow, "closed": closed, "detail": detail, "dip": dip, "edge": edge, "eyelets": eyelets, "fittings": fittings, "form": form, "height": height, "holes": holes, "lean": lean, "leather": leather, "metal": metal, "name": name, "overlap": overlap, "panels": panels, "part": part, "points": points, "remove": remove, "set": set, "span": span, "stitched": stitched, "strap": strap, "sweep": sweep, "thickness": thickness, "thread": thread, "tilt": tilt, "turn": turn, "width": width})

    def mesh_points(self, *, object: str, after: int | None = None, frame: int | None = None, limit: int | None = None, space: Literal["world", "object"] | None = None, vertex_i_ds: Sequence[int] | None = None) -> Any:
        """Read where the points of one mesh object are, such as one part of a character. Changes nothing. Vertex IDs are the ones other mesh tools use.

        object: Mesh name or UUID. Its children are not included.
        after: Go on behind this vertex ID, for long lists.
        frame: Points as they show at this frame, with pose, shape keys and modifiers. Leave out for the mesh as you edit it.
        limit: 1 to 5000 points, default 500.
        space: world (default), or object for its own coordinates.
        vertex_i_ds: Only these. Default all.
        """
        return self._run('mesh_points', {"object": object, "after": after, "frame": frame, "limit": limit, "space": space, "vertexIDs": vertex_i_ds})

    def collection_export_all(self, *, recipe: Mapping[str, Any], allow_loss: Sequence[Literal["lighting", "optics", "materials", "animation", "hierarchy"]] | None = None, output_directory: str | None = None) -> Any:
        """Preflight a version 1 collection batch or publish all jobs to one fresh directory. Omit outputDirectory to review without writing.

        allow_loss: Explicit approvals for this publish only.
        output_directory: New directory under an existing parent. Never overwrites.
        """
        return self._run('collection_export_all', {"recipe": recipe, "allowLoss": allow_loss, "outputDirectory": output_directory})

    def scene_examples(self, *, collection: Literal["featured", "learn", "studies"] | None = None, query: str | None = None) -> Any:
        """Browse installed gallery projects. Open a title with scene_open.

        collection: Limit results to one collection.
        query: Words in a title or description.
        """
        return self._run('scene_examples', {"collection": collection, "query": query})

    def scene_inspect(self, *, limit: int | None = None, match: str | None = None, offset: int | None = None) -> Any:
        """See what is in the scene: counts, bounds, objects, materials, cameras, lights, clips, environment and selection. Large scenes come as an overview. Use match to see chosen objects in full.

        limit: Most objects to return (1-200, default 40).
        match: Only objects with this text in their name, or this id or kind (mesh, light, camera, empty).
        offset: Objects to skip, to read on (default 0).
        """
        return self._run('scene_inspect', {"limit": limit, "match": match, "offset": offset})

    def scene_validate(self) -> Any:
        """Run full topology, modifier stack, material/image resource, and animation validation on the scene.

        """
        return self._run('scene_validate', {})

    def scene_diff(self, *, baseline_hash: str | None = None, baseline_objects: Sequence[str] | None = None) -> Any:
        """Compare the current scene's semanticHash and object summary against an optional baselineHash or baselineObjects list.

        baseline_hash: Previously captured semanticHash to compare against.
        baseline_objects: Optional list of object names or UUIDs to diff against.
        """
        return self._run('scene_diff', {"baselineHash": baseline_hash, "baselineObjects": baseline_objects})

    def object_add_primitive(self, *, kind: Literal["cube", "plane", "uvSphere", "geoSphere", "circle", "cylinder", "cone", "torus"], cap_ends: bool | None = None, depth: float | None = None, divisions: int | None = None, fan: bool | None = None, height: float | None = None, major_radius: float | None = None, material: str | None = None, minor_radius: float | None = None, minor_segments: int | None = None, name: str | None = None, radius: float | None = None, radius_bottom: float | None = None, radius_top: float | None = None, rings: int | None = None, rotation_degrees: Vector | None = None, scale: Any | None = None, seg_x: int | None = None, seg_z: int | None = None, segments: int | None = None, size: Any | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a simple shape: cube, plane, uvSphere, geoSphere, circle, cylinder, cone or torus.

        kind: Shape.
        cap_ends: Cap cylinder/cone ends (default true).
        depth: Plane, in meters.
        divisions: Geo sphere: pieces along each side of its 20 triangles, 1 to 256 (default 4).
        fan: Circle: triangles around the center instead of one face (default false).
        height: Cylinder or cone, in meters.
        major_radius: Torus ring, in meters.
        material: Material name or UUID.
        minor_radius: Torus tube, in meters.
        minor_segments: Around the torus tube.
        name: Object name.
        radius: Meters: sphere, cylinder, cone bottom, torus major.
        radius_bottom: Cone, in meters.
        radius_top: Cone, in meters.
        rings: Sphere ring count.
        rotation_degrees: Euler XYZ [rx,ry,rz].
        scale: [sx,sy,sz] or one number.
        seg_x: Plane, along X.
        seg_z: Plane, along Z.
        segments: Segments around.
        size: Cube size [x,y,z] or one number, or plane size.
        translation: [x,y,z] in meters.
        width: Plane, in meters.
        """
        return self._run('object_add_primitive', {"kind": kind, "capEnds": cap_ends, "depth": depth, "divisions": divisions, "fan": fan, "height": height, "majorRadius": major_radius, "material": material, "minorRadius": minor_radius, "minorSegments": minor_segments, "name": name, "radius": radius, "radiusBottom": radius_bottom, "radiusTop": radius_top, "rings": rings, "rotationDegrees": rotation_degrees, "scale": scale, "segX": seg_x, "segZ": seg_z, "segments": segments, "size": size, "translation": translation, "width": width})

    def object_add_camera(self, *, far_clip: float | None = None, focal_length_mm: float | None = None, name: str | None = None, near_clip: float | None = None, orthographic_width: float | None = None, position: Vector | None = None, set_active: bool | None = None, target: Vector | None = None) -> Any:
        """Add a camera at `position` that looks at `target`.

        far_clip: Meters (default 1000).
        focal_length_mm: As for 35 mm film (default 36).
        name: Camera name.
        near_clip: Meters (default 0.05).
        orthographic_width: Makes an orthographic camera this many meters wide.
        position: Place [x,y,z].
        set_active: Render through it (default true).
        target: Point [x,y,z] to look at (default [0,0,0]).
        """
        return self._run('object_add_camera', {"farClip": far_clip, "focalLengthMM": focal_length_mm, "name": name, "nearClip": near_clip, "orthographicWidth": orthographic_width, "position": position, "setActive": set_active, "target": target})

    def object_add_light(self, *, casts_shadows: bool | None = None, color: Vector | None = None, height: float | None = None, inner_cone_degrees: float | None = None, intensity: float | None = None, kind: Literal["directional", "point", "spot", "area"] | None = None, name: str | None = None, outer_cone_degrees: float | None = None, position: Vector | None = None, range: float | None = None, target: Vector | None = None, width: float | None = None) -> Any:
        """Add a directional, point, spot or area light aimed at `target`.

        casts_shadows: Cast shadows.
        color: Linear [r,g,b] (default [1,1,1]).
        height: Area: meters (default 1.5).
        inner_cone_degrees: Spot (default 20).
        intensity: Not watts: lux for directional (default 5), candela for point (50) and spot (80); area defaults to 18. Hundreds burn out a small scene.
        kind: Light kind.
        name: Light name.
        outer_cone_degrees: Spot (default 35).
        position: Place [x,y,z].
        range: Point and spot: how far the light reaches in meters.
        target: Point [x,y,z] to aim at (default [0,0,0]).
        width: Area: meters (default 2).
        """
        return self._run('object_add_light', {"castsShadows": casts_shadows, "color": color, "height": height, "innerConeDegrees": inner_cone_degrees, "intensity": intensity, "kind": kind, "name": name, "outerConeDegrees": outer_cone_degrees, "position": position, "range": range, "target": target, "width": width})

    def object_add_empty(self, *, name: str | None = None, rotation_degrees: Vector | None = None, scale: Any | None = None, translation: Vector | None = None) -> Any:
        """Add an empty, a null object as pivot or parent.

        name: Optional empty name.
        rotation_degrees: Euler XYZ [rx,ry,rz].
        scale: [sx,sy,sz] or one number.
        translation: Translation [x,y,z] in meters.
        """
        return self._run('object_add_empty', {"name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def object_transform(self, *, object: str, relative: bool | None = None, rotation_degrees: Vector | None = None, scale: Any | None = None, translation: Vector | None = None) -> Any:
        """Set or offset an object's translation, rotationDegrees or scale.

        object: Object name or UUID.
        relative: Add to the current values (default false).
        rotation_degrees: Euler XYZ [rx,ry,rz].
        scale: [sx,sy,sz] or one number.
        translation: Translation [x,y,z] in meters.
        """
        return self._run('object_transform', {"object": object, "relative": relative, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def object_duplicate(self, *, object: str, alongside: Sequence[str] | None = None, linked: bool | None = None, new_name: str | None = None, offset: Vector | None = None) -> Any:
        """Duplicate an object. Without offset the copy stands on the original. A character gets bones and moves of its own and brings hair, clothes and what is attached, such as a sword.

        object: Object name or UUID.
        alongside: More objects to copy along, such as a horse with its rider, so the copies stay together.
        linked: Share the mesh with the original (default false).
        new_name: Name of the copy.
        offset: Move the copy by [dx,dy,dz] meters (default 0).
        """
        return self._run('object_duplicate', {"object": object, "alongside": alongside, "linked": linked, "newName": new_name, "offset": offset})

    def object_reparent(self, *, object: str, parent: str | None = None, preserve_world: bool | None = None) -> Any:
        """Put an object under a new parent, or at the root of the scene.

        object: Child object name or UUID.
        parent: Name or UUID of the new parent, or null for the root.
        preserve_world: Keep its place in the world (default true).
        """
        return self._run('object_reparent', {"object": object, "parent": parent, "preserveWorld": preserve_world})

    def object_delete(self, *, object: str, keep_children: bool | None = None) -> Any:
        """Delete an object, with its children or without.

        object: Object name or UUID to delete.
        keep_children: Keep the children and move them up (default false).
        """
        return self._run('object_delete', {"object": object, "keepChildren": keep_children})

    def object_rename(self, *, new_name: str, object: str) -> Any:
        """Rename an object.

        new_name: New non-empty name.
        object: Object name or UUID.
        """
        return self._run('object_rename', {"newName": new_name, "object": object})

    def object_make_unique(self, *, object: str) -> Any:
        """Clone a shared mesh into an independent unique mesh owned by this object.

        object: Mesh object name or UUID.
        """
        return self._run('object_make_unique', {"object": object})

    def object_apply_transform(self, *, object: str, rotation: bool | None = None, scale: bool | None = None) -> Any:
        """Bake object rotation and/or scale directly into the base mesh geometry.

        object: Mesh object name or UUID.
        rotation: Apply rotation into vertices (default true).
        scale: Apply scale into vertices (default true).
        """
        return self._run('object_apply_transform', {"object": object, "rotation": rotation, "scale": scale})

    def mesh_select_faces(self, *, object: str, angle_tolerance_degrees: float | None = None, direction: Literal["+X", "-X", "+Y", "-Y", "+Z", "-Z", "all"] | None = None, kind: Literal["faces", "edges", "points"] | None = None, part: str | None = None) -> Any:
        """Find a part of a mesh by what it is, tell its IDs and light it up for the person. The other mesh tools and build_steps take the same words in 'part'. Which part, in words: top, bottom, left, right, front, back or sides, also with rim, as in "top rim". "vertical edges", "sharp edges", "open edges", "edges between top and sides", "faces facing up", "upper half", "above 80%", "material Oak", "group Lip", "bone Head", "near Handle within 0.02". Join with and, narrow with on, leave out with except. Front is +Z in the object's own axes.

        object: Mesh object name or UUID.
        angle_tolerance_degrees: Max angle from target direction in degrees (default 35).
        direction: Instead of words, all faces that look this way.
        kind: What to select. By default what the words name.
        part: The part in words.
        """
        return self._run('mesh_select_faces', {"object": object, "angleToleranceDegrees": angle_tolerance_degrees, "direction": direction, "kind": kind, "part": part})

    def mesh_extrude(self, *, distance: float, object: str, angle_tolerance_degrees: float | None = None, custom_direction: Vector | None = None, face_direction: str | None = None, face_i_ds: Sequence[int] | None = None, individual: bool | None = None, part: str | None = None) -> Any:
        """Extrude faces (by part, faceIDs, faceDirection or the current selection) by `distance`.

        distance: Extrusion distance in meters.
        object: Mesh object name or UUID.
        angle_tolerance_degrees: Tolerance for faceDirection (default 35).
        custom_direction: Direction [dx,dy,dz] instead of the normals.
        face_direction: Faces that look this way: +X, -X, +Y, -Y, +Z, -Z or all.
        face_i_ds: Explicit face IDs to extrude.
        individual: Each face along its own normal, without customDirection (default false).
        part: The part in words, such as "top" or "front and left". See mesh_select_faces.
        """
        return self._run('mesh_extrude', {"distance": distance, "object": object, "angleToleranceDegrees": angle_tolerance_degrees, "customDirection": custom_direction, "faceDirection": face_direction, "faceIDs": face_i_ds, "individual": individual, "part": part})

    def mesh_inset(self, *, object: str, thickness: float, angle_tolerance_degrees: float | None = None, depth: float | None = None, face_direction: str | None = None, face_i_ds: Sequence[int] | None = None, individual: bool | None = None, part: str | None = None) -> Any:
        """Inset faces (by part, faceIDs, faceDirection or the current selection) by `thickness` and optional `depth`.

        object: Mesh object name or UUID.
        thickness: Inset border thickness in meters.
        angle_tolerance_degrees: Tolerance for faceDirection (default 35).
        depth: Optional depth offset along face normal (default 0).
        face_direction: AI-ergonomic face selector (+X,-X,+Y,-Y,+Z,-Z,all).
        face_i_ds: Explicit face IDs to inset.
        individual: Give each face its own border, so the faces need not lie in one plane. Default false.
        part: The part in words, such as "top" or "front and left". See mesh_select_faces.
        """
        return self._run('mesh_inset', {"object": object, "thickness": thickness, "angleToleranceDegrees": angle_tolerance_degrees, "depth": depth, "faceDirection": face_direction, "faceIDs": face_i_ds, "individual": individual, "part": part})

    def mesh_loop_cut(self, *, object: str, cuts: int | None = None, edge_id: int | None = None, slide: float | None = None) -> Any:
        """Insert one or more edge loop cuts across a quad ring starting at `edgeID`.

        object: Mesh object name or UUID.
        cuts: Number of cuts (default 1).
        edge_id: Starting edge ID (defaults to active edge or first mesh edge).
        slide: Slide factor in [-1, 1] (default 0).
        """
        return self._run('mesh_loop_cut', {"object": object, "cuts": cuts, "edgeID": edge_id, "slide": slide})

    def mesh_sculpt_stroke(self, *, brush: Literal["draw", "smooth", "grab", "inflate", "mask", "crease", "pinch", "clayStrips", "flatten", "snakeHook", "twist", "elasticGrab", "scrape", "clothFold", "layer", "blob", "fill", "nudge", "slideRelax", "multiplaneScrape", "pose", "faceSet", "remesh"], object: str, points: Sequence[Vector], auto_triangulate: bool | None = None, detail_size: float | None = None, face_set: int | None = None, invert: bool | None = None, layer_height: float | None = None, plane_angle: float | None = None, pressures: Sequence[float] | None = None, protect: Sequence[Literal["faceSet", "connected", "openBorders", "cavities", "edges"]] | None = None, protect_amount: float | None = None, radial_symmetry_axis: Literal["x", "y", "z"] | None = None, radial_symmetry_count: int | None = None, radius: float | None = None, spacing: float | None = None, stamp: Literal["pores", "cracks", "scales", "fabric", "rock", "skin"] | None = None, stamp_angle: float | None = None, stamp_path: str | None = None, stamp_placement: Literal["upright", "along", "rolled", "drag"] | None = None, stamp_random_turn: float | None = None, stamp_scale: float | None = None, strength: float | None = None, symmetry_x: bool | None = None, view_direction: Vector | None = None) -> Any:
        """Apply a sculpt brush stroke across 3D points on a mesh (auto-triangulates if needed). Brushes can use a stamp and can protect face sets, connected parts, open borders, cavities or edges.

        brush: Sculpt brush kind.
        object: Mesh object name or UUID.
        points: Ordered array of [x,y,z] stroke points.
        auto_triangulate: Automatically commit triangulation before sculpting if mesh has quads/ngons (default true).
        detail_size: Enable dynamic topology with this target edge length. Required for remesh.
        face_set: Set that the faceSet brush paints. A new set by default. Invert erases.
        invert: Invert brush effect (default false).
        layer_height: Height of the layer brush in object units. 0 follows the brush size.
        plane_angle: Degrees between the planes of multiplaneScrape, 1 to 170 (default 60).
        pressures: One value in 0 to 1 per point.
        protect: Leave parts alone automatically. faceSet and connected keep the stroke on the face set or connected part where it starts. openBorders, cavities and edges stay as they are. Pose uses only faceSet and connected.
        protect_amount: How strongly cavities and edges are protected, 0 to 1 (default 1).
        radial_symmetry_axis: Axis for radialSymmetryCount (default y).
        radial_symmetry_count: Repeat the stroke this many times around an axis (1-16, default 1).
        radius: Brush radius in meters (default 0.5).
        spacing: Distance between dabs relative to the radius, 0.05 to 4.
        stamp: Built-in grayscale stamp.
        stamp_angle: Turn of the stamp in degrees.
        stamp_path: Picture on disk to use as the stamp instead. White is high. Read at up to 1024 pixels a side.
        stamp_placement: upright repeats the stamp, along turns it with the stroke, rolled prints it like a paint roller, drag places one stamp from the first point with the size and turn of the last (default upright).
        stamp_random_turn: Random turn per dab, 0 to 1.
        stamp_scale: Stamp size relative to the brush, 0.05 to 20 (default 1).
        strength: Brush strength (default 0.5).
        symmetry_x: Enable X-axis mirror symmetry (default false).
        view_direction: World direction that the viewer looks in. Follows the surface by default.
        """
        return self._run('mesh_sculpt_stroke', {"brush": brush, "object": object, "points": points, "autoTriangulate": auto_triangulate, "detailSize": detail_size, "faceSet": face_set, "invert": invert, "layerHeight": layer_height, "planeAngle": plane_angle, "pressures": pressures, "protect": protect, "protectAmount": protect_amount, "radialSymmetryAxis": radial_symmetry_axis, "radialSymmetryCount": radial_symmetry_count, "radius": radius, "spacing": spacing, "stamp": stamp, "stampAngle": stamp_angle, "stampPath": stamp_path, "stampPlacement": stamp_placement, "stampRandomTurn": stamp_random_turn, "stampScale": stamp_scale, "strength": strength, "symmetryX": symmetry_x, "viewDirection": view_direction})

    def mesh_inspect(self, *, object: str) -> Any:
        """Inspect detailed mesh topology and metrics: vertex/edge/face/triangle counts, bounds, signed volume, surface area, watertightness, and issues.

        object: Mesh object name or UUID.
        """
        return self._run('mesh_inspect', {"object": object})

    def modifier_add(self, *, kind: Literal["mirror", "array", "bevel", "solidify", "subdivide", "simpleDeform", "displace", "shrinkwrap", "transfer", "lattice", "weightedNormal", "weld", "boolean", "remesh", "decimate", "smooth", "wireframe", "screw", "curve", "curveArray"], object: str, angle_degrees: float | None = None, axis: Literal["x", "y", "z"] | None = None, bidirectional: bool | None = None, bisect: bool | None = None, boolean_op: Literal["union", "difference", "intersect"] | None = None, connected_only: bool | None = None, corner: Literal["smooth", "flat", "point"] | None = None, count: int | None = None, create_rim: bool | None = None, curve_offset: float | None = None, deform_mode: Literal["twist", "bend", "taper"] | None = None, distance: float | None = None, enabled: bool | None = None, factor: float | None = None, filter: Literal["all", "angle", "sharp", "weight"] | None = None, gap: float | None = None, iterations: int | None = None, keep_sharp: bool | None = None, lattice_index: int | None = None, lattice_offset: Vector | None = None, levels: int | None = None, max_distance: float | None = None, max_resolution: int | None = None, name: str | None = None, negative_direction: bool | None = None, noise_scale: float | None = None, normal_mode: Literal["faceArea", "cornerAngle", "faceAreaAndAngle"] | None = None, normal_threshold: float | None = None, normal_weight: float | None = None, octaves: int | None = None, offset: Vector | None = None, operation: Literal["union", "difference", "intersection"] | None = None, pin_boundary_corners: bool | None = None, points: bool | None = None, preserve_boundaries: bool | None = None, profile: float | None = None, ratio: float | None = None, relative_offset: Vector | None = None, replace_original: bool | None = None, roll_degrees: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, screw_offset: float | None = None, seed: int | None = None, segments: int | None = None, solidify_offset: float | None = None, spacing: Literal["count", "distance", "fit"] | None = None, steps: int | None = None, strength: float | None = None, stretch: bool | None = None, surface_offset: float | None = None, target: str | None = None, target_object: str | None = None, thickness: float | None = None, transfer_channel: Literal["uv", "normal", "mask", "materialSlot"] | None = None, viewport_levels: int | None = None, voxel_size: float | None = None, weld_center: bool | None = None, weld_tolerance: float | None = None, width: float | None = None) -> Any:
        """Add a non-destructive modifier to a mesh object. See kind.

        kind: Modifier kind.
        object: Mesh object name or UUID.
        angle_degrees: Bevel: smallest angle (default 30).
        axis: Axis of mirror, simpleDeform, screw or shrinkwrap (without it, the nearest surface). curve, curveArray: object axis along the curve (default x).
        bidirectional: Project both ways (default true).
        bisect: Mirror: cut off the negative side first (default true).
        boolean_op: Boolean operation.
        connected_only: Weld only connected vertices.
        corner: Bevel: how strips meet at a corner (default smooth).
        count: Array: copies in all (default 3). curveArray: with count spacing (default 8).
        create_rim: Solidify: close the rim (default true).
        curve_offset: curve, curveArray: meters before the start (default 0).
        deform_mode: simpleDeform mode.
        distance: curveArray: meters, with distance spacing (default 1).
        enabled: Turned on (default true).
        factor: simpleDeform taper or smooth strength, 0 to 1.
        filter: Bevel: edge filter.
        gap: curveArray: meters between fitted copies (default 0). Negative overlaps them.
        iterations: Smooth: passes, 1 to 50 (default 3).
        keep_sharp: Preserve sharp edges.
        lattice_index: Lattice: corner of the 2 by 2 by 2 cage, 0 to 7.
        lattice_offset: Lattice: how far that corner moves.
        levels: Subdivide: levels (0-32, default 1), within the mesh budget.
        max_distance: Longest search distance. 0 is unlimited.
        max_resolution: Remesh: largest grid, 16 to 192 (default 96).
        name: Modifier name.
        negative_direction: Project along the negative axis.
        noise_scale: Displace: noise frequency (default 2.5).
        normal_mode: Normal weighting.
        normal_threshold: Merge nearly equal weights.
        normal_weight: Weight from 1 to 100.
        octaves: Displace: octaves, 1 to 8 (default 4).
        offset: Array: fixed step per copy [dx,dy,dz].
        operation: Same as booleanOp.
        pin_boundary_corners: Subdivide: hold corner vertices on open boundaries.
        points: Bevel: cut corners instead of edges (default false).
        preserve_boundaries: Subdivide: keep open boundaries sharp (default true).
        profile: Bevel: 0 hollow, 0.25 straight, 0.5 round (default), 1 square.
        ratio: Decimate: share of faces to keep, 0.02 to 1 (default 0.5).
        relative_offset: Array: add multiples of the mesh dimensions. Fixed step defaults to zero when supplied.
        replace_original: Wireframe: struts replace the faces (default true).
        roll_degrees: curve, curveArray: turn around the curve (default 0).
        rotation_degrees: Array: turn per copy [rx,ry,rz].
        scale: Array: scale per copy [sx,sy,sz].
        screw_offset: Spin (screw): rise in meters (default 0).
        seed: Displace: seed (default 421).
        segments: Bevel: default 2.
        solidify_offset: Solidify: offset in [-1, 1] (default 0).
        spacing: curveArray: count spreads copies evenly, distance keeps that distance, fit fills the curve.
        steps: Spin (screw): steps, 3 to 128 (default 24).
        strength: Displace: meters. Shrinkwrap and lattice: 0 to 1.
        stretch: curve: scale the mesh to the whole length of the curve (default false).
        surface_offset: Shrinkwrap: distance from the surface.
        target: Same as targetObject.
        target_object: Target mesh of boolean, shrinkwrap or transfer, or the curve to follow. Name or UUID.
        thickness: Solidify: meters (default 0.05).
        transfer_channel: Surface attribute.
        viewport_levels: Subdivide: levels in the viewport.
        voxel_size: Remesh: meters (default 0.08).
        weld_center: Mirror: join the seam (default true).
        weld_tolerance: Mirror: joins points this near, in meters (default 0.001).
        width: Bevel: meters (default 0.05).
        """
        return self._run('modifier_add', {"kind": kind, "object": object, "angleDegrees": angle_degrees, "axis": axis, "bidirectional": bidirectional, "bisect": bisect, "booleanOp": boolean_op, "connectedOnly": connected_only, "corner": corner, "count": count, "createRim": create_rim, "curveOffset": curve_offset, "deformMode": deform_mode, "distance": distance, "enabled": enabled, "factor": factor, "filter": filter, "gap": gap, "iterations": iterations, "keepSharp": keep_sharp, "latticeIndex": lattice_index, "latticeOffset": lattice_offset, "levels": levels, "maxDistance": max_distance, "maxResolution": max_resolution, "name": name, "negativeDirection": negative_direction, "noiseScale": noise_scale, "normalMode": normal_mode, "normalThreshold": normal_threshold, "normalWeight": normal_weight, "octaves": octaves, "offset": offset, "operation": operation, "pinBoundaryCorners": pin_boundary_corners, "points": points, "preserveBoundaries": preserve_boundaries, "profile": profile, "ratio": ratio, "relativeOffset": relative_offset, "replaceOriginal": replace_original, "rollDegrees": roll_degrees, "rotationDegrees": rotation_degrees, "scale": scale, "screwOffset": screw_offset, "seed": seed, "segments": segments, "solidifyOffset": solidify_offset, "spacing": spacing, "steps": steps, "strength": strength, "stretch": stretch, "surfaceOffset": surface_offset, "target": target, "targetObject": target_object, "thickness": thickness, "transferChannel": transfer_channel, "viewportLevels": viewport_levels, "voxelSize": voxel_size, "weldCenter": weld_center, "weldTolerance": weld_tolerance, "width": width})

    def modifier_remove(self, *, object: str, modifier_id: str | None = None, modifier_name: str | None = None) -> Any:
        """Remove a modifier from a mesh object by modifierID or modifierName.

        object: Mesh object name or UUID.
        modifier_id: Modifier UUID.
        modifier_name: Modifier name (used if modifierID omitted).
        """
        return self._run('modifier_remove', {"object": object, "modifierID": modifier_id, "modifierName": modifier_name})

    def modifier_apply_through(self, *, object: str, modifier_id: str | None = None, modifier_name: str | None = None) -> Any:
        """Bake the modifier stack up to and including the specified modifier into a unique base mesh.

        object: Mesh object name or UUID.
        modifier_id: Target modifier UUID.
        modifier_name: Target modifier name (if both omitted, applies all modifiers).
        """
        return self._run('modifier_apply_through', {"object": object, "modifierID": modifier_id, "modifierName": modifier_name})

    def uv_project(self, *, method: Literal["planar", "box", "cylindrical"], object: str, axis: Literal["x", "y", "z"] | None = None, scale: float | None = None) -> Any:
        """Project UV coordinates onto a mesh using planar, box, or cylindrical projection.

        method: Projection method.
        object: Mesh object name or UUID.
        axis: Projection axis for planar/cylindrical.
        scale: UV scale factor (default 1.0).
        """
        return self._run('uv_project', {"method": method, "object": object, "axis": axis, "scale": scale})

    def uv_unwrap_and_pack(self, *, object: str, auto_mark_seams: bool | None = None, padding_pixels: int | None = None, texture_size: int | None = None) -> Any:
        """Unwrap mesh UVs via LSCM (with optional automatic seam marking) and pack UV islands cleanly. With automatic seams, no face ends up on top of another: whatever would fold gets further cuts.

        object: Mesh object name or UUID.
        auto_mark_seams: Mark seams if none exist, and add cuts where a piece would fold over itself (default true). With false, only the present seams count and pieces may overlap.
        padding_pixels: Island gutter padding in pixels (default 4).
        texture_size: Target texture resolution for packing padding (default 2048).
        """
        return self._run('uv_unwrap_and_pack', {"object": object, "autoMarkSeams": auto_mark_seams, "paddingPixels": padding_pixels, "textureSize": texture_size})

    def material_create(self, *, base_color: Sequence[float] | None = None, clearcoat: float | None = None, clearcoat_roughness: float | None = None, dispersion: float | None = None, double_sided: bool | None = None, emissive: Vector | None = None, ior: float | None = None, iridescence: float | None = None, iridescence_thickness_nm: float | None = None, metallic: float | None = None, name: str | None = None, pattern_scale: float | None = None, preset: Literal["brushedAluminum", "clearcoatRed", "frostedGlass", "matteCeramic", "warmOak", "darkStone", "gold", "chrome"] | None = None, roughness: float | None = None, skin_detail: float | None = None, skin_mask: bool | None = None, skin_radius_mm: Vector | None = None, soft_edges: float | None = None, subsurface: float | None = None, subsurface_color: Vector | None = None, surface_pattern: Literal["none", "marble", "woodGrain", "checker", "brushedMetal", "terrazzo", "brick", "carbonWeave", "waterRipples", "hammeredMetal", "hexMosaic", "stainedGlass", "damascusSteel", "circuitTrace", "scales", "herringbone", "goldFiligree", "crackedIce", "knittedFabric", "cobblestone", "moroccanZellige", "obsidianLava", "aztecCarving", "bioluminescentCircuit", "artDecoChevron", "holographicPrism", "crackedEarth", "wovenRattan", "emeraldMoss", "celticKnot", "motherOfPearl", "porcelainKintsugi", "bioluminescentRunes", "terracottaRoofTile", "bioluminescentCoral", "venetianPlaster", "starryOpal", "quiltedLeather", "stainedOakPlanks", "cloisonneEnamel", "celestialStarfield"] | None = None, tint_depth: float | None = None, transmission: float | None = None) -> Any:
        """Create a material, from a preset or your own values.

        base_color: Linear [r,g,b] or [r,g,b,a].
        clearcoat: Clearcoat, 0 to 1.
        clearcoat_roughness: Clearcoat roughness, 0 to 1.
        dispersion: Rainbow fire, as in a diamond, 0 to 1 (default 0).
        double_sided: Default false.
        emissive: Linear [r,g,b].
        ior: Index of refraction (default 1.5).
        iridescence: Thin-film color shift, as on a soap bubble, 0 to 1 (default 0).
        iridescence_thickness_nm: Film thickness in nanometers, 100 to 1200 (default 420).
        metallic: Metallic, 0 to 1.
        name: Material name.
        pattern_scale: Pattern frequency, 0.05 to 100 (default 2.5).
        preset: Material preset.
        roughness: Roughness, 0 to 1.
        skin_detail: Normal detail multiplier from 0 to 2. Enables skin.
        skin_mask: Use packed roughness texture red as a strength mask. Enables skin.
        skin_radius_mm: Opt in to skin with RGB distances in mm, each 0.05 to 10. Use subsurface for strength. Edit via automation_run material.set, [0,0,0] resets.
        soft_edges: How wide hard edges look rounded, in scene units, without more triangles: 0.004 for a sword, 0.012 for a crate. texture_set bakes it into the normal map (default 0).
        subsurface: Light through skin, wax or leaves, 0 to 1 (default 0).
        subsurface_color: Linear [r,g,b] (default [1, 0.42, 0.22]).
        surface_pattern: Pattern that needs no texture (default none).
        tint_depth: How far light travels in clear material to get the base color, in scene units: thin honey pale, deep honey dark. 0 tints only the surface (default).
        transmission: Light through glass, 0 to 1.
        """
        return self._run('material_create', {"baseColor": base_color, "clearcoat": clearcoat, "clearcoatRoughness": clearcoat_roughness, "dispersion": dispersion, "doubleSided": double_sided, "emissive": emissive, "ior": ior, "iridescence": iridescence, "iridescenceThicknessNM": iridescence_thickness_nm, "metallic": metallic, "name": name, "patternScale": pattern_scale, "preset": preset, "roughness": roughness, "skinDetail": skin_detail, "skinMask": skin_mask, "skinRadiusMM": skin_radius_mm, "softEdges": soft_edges, "subsurface": subsurface, "subsurfaceColor": subsurface_color, "surfacePattern": surface_pattern, "tintDepth": tint_depth, "transmission": transmission})

    def material_assign(self, *, object: str, material: str | None = None, slot: int | None = None) -> Any:
        """Give a slot of an object a material.

        object: Mesh object name or UUID.
        material: Material name or UUID, or null for none.
        slot: Slot index (default 0).
        """
        return self._run('material_assign', {"object": object, "material": material, "slot": slot})

    def environment_set(self, *, ambient_intensity: float | None = None, background_color: Vector | None = None, exposure_stops: float | None = None, full_sky_light: bool | None = None, hdri_background_blur: float | None = None, hdri_rotation_degrees: float | None = None, hdri_visible_in_background: bool | None = None, preset: Literal["studio", "daylight", "keyFillRim", "sunset", "courtyard", "auroraNight", "cosmicNebula", "marsDustSky", "emeraldForest", "alpineDawn", "imperialTwilight", "tropicalLagoon", "cyberRainStorm", "andeanCloudSea", "goldenSaharaDunes", "bioluminescentTwilight", "sunlitCoralAtoll", "snowyMountainPeak", "enchantedBiolumForest", "transparent"] | None = None, soft_aurora: bool | None = None, sun_shafts: float | None = None, water_light: float | None = None) -> Any:
        """Set the sky and its light: preset, exposure, ambient light and HDRI. A preset with a sky shows it, and a new project's untouched key light becomes its sun.

        ambient_intensity: Ambient/IBL intensity (>= 0).
        background_color: Background, linear [r,g,b].
        exposure_stops: Exposure in EV stops.
        full_sky_light: Final pictures get all the light of a sun in the sky. On in new scenes, off in older projects, which look darker under sunny skies.
        hdri_background_blur: HDRI blur, 0 to 1.
        hdri_rotation_degrees: HDRI turn in degrees.
        hdri_visible_in_background: Show the HDRI in the background.
        preset: Lighting preset.
        soft_aurora: Gentle northern lights for auroraNight (default there). False gives the bright ones of older projects, about ten times the light.
        sun_shafts: Sunbeams in haze and fog, 0 to 1. Needs fog and a sun that casts shadows.
        water_light: Lines of sunlight under water, 0 to 1. New scenes have 1, older projects 0. Needs a sun and a clear material with an IOR near 1.33.
        """
        return self._run('environment_set', {"ambientIntensity": ambient_intensity, "backgroundColor": background_color, "exposureStops": exposure_stops, "fullSkyLight": full_sky_light, "hdriBackgroundBlur": hdri_background_blur, "hdriRotationDegrees": hdri_rotation_degrees, "hdriVisibleInBackground": hdri_visible_in_background, "preset": preset, "softAurora": soft_aurora, "sunShafts": sun_shafts, "waterLight": water_light})

    def clip_action(self, *, operation: Literal["inspect", "migrate", "set", "clear", "bake"], clip: str | None = None, settings: Mapping[str, Any] | None = None) -> Any:
        """Inspect, layer, edit or sample an action. Migrate builds an equivalent strip. Bake creates a separate motion clip and preserves the editable source. For keys, curve modifiers and camera markers use animation_edit and animation_markers.

        operation: Operation
        clip: Clip name or UUID, defaults to active.
        """
        return self._run('clip_action', {"operation": operation, "clip": clip, "settings": settings})

    def clip_create(self, *, name: str, end_frame: int | None = None, fps: int | None = None, start_frame: int | None = None, terminal_key_frame: int | None = None) -> Any:
        """Create a new rational-tick animation clip.

        name: Clip name.
        end_frame: End frame inclusive. By default 47, or the last frame of smoke and fire that goes on longer.
        fps: Frames per second (1-120, default 24).
        start_frame: Start frame (default 0).
        terminal_key_frame: Optional seamless loop terminal key frame (e.g. endFrame + 1).
        """
        return self._run('clip_create', {"name": name, "endFrame": end_frame, "fps": fps, "startFrame": start_frame, "terminalKeyFrame": terminal_key_frame})

    def keyframe_insert(self, *, channel: Literal["translation", "rotation", "scale", "lightIntensity", "cameraFocalLength"], frame: int, object: str, value: Any, clip: str | None = None, interpolation: Literal["step", "linear", "cubicHermite"] | None = None) -> Any:
        """Insert or replace an animation keyframe on an object's translation, rotation, scale, lightIntensity, or cameraFocalLength track.

        channel: Track channel.
        frame: Integer frame index.
        object: Target object name or UUID.
        value: Value: [x,y,z] for translation/scale, [rx,ry,rz] Euler degrees or [x,y,z,w] quat for rotation, or scalar for lightIntensity/cameraFocalLength.
        clip: Clip name or UUID (defaults to active clip).
        interpolation: Interpolation mode (default linear).
        """
        return self._run('keyframe_insert', {"channel": channel, "frame": frame, "object": object, "value": value, "clip": clip, "interpolation": interpolation})

    def pose_evaluate(self, *, clip: str | None = None, frame: int | None = None, object: str | None = None) -> Any:
        """Return evaluated world position, matrix and bounds at a clip frame. rawWorldPosition is the pre-constraint origin.

        clip: Clip name or UUID (defaults to active clip).
        frame: Frame index to evaluate (default 0).
        object: Optional object name or UUID to inspect in detail.
        """
        return self._run('pose_evaluate', {"clip": clip, "frame": frame, "object": object})

    def render_frame(self, *, aov_dir: str | None = None, aperture_f_stop: float | None = None, bounces: int | None = None, camera: str | None = None, clip: str | None = None, denoise: bool | None = None, engine: Literal["raster", "pathtracer"] | None = None, estimate_only: bool | None = None, focus_distance: float | None = None, frame: int | None = None, height: int | None = None, include_base64_image: bool | None = None, output_path: str | None = None, portrait_character: str | None = None, portrait_finish: Literal["oidn", "agx", "oidnAgx"] | None = None, portrait_lighting: Literal["studio", "sun", "side"] | None = None, portrait_mode: Literal["bare", "clay", "bareClay", "film", "traced"] | None = None, portrait_pitch: float | None = None, portrait_yaw: float | None = None, portrait_zoom: float | None = None, quality: Literal["draft", "good", "final"] | None = None, region: Sequence[float] | None = None, samples: int | None = None, scene_glow: bool | None = None, shading_mode: Literal["wireframe", "solid", "materialPreview", "sceneLit", "pathTraced"] | None = None, shutter: float | None = None, size: Literal["HD", "4K", "8K", "16K"] | None = None, spp: int | None = None, tame_dots: float | None = None, transparent: bool | None = None, view_light: Literal["gallery", "galleryNight", "goldenHour", "goldenHourNight", "showroom", "showroomNight"] | None = None, width: int | None = None) -> Any:
        """Render locally. Use render_dispatch for remote shots.

        aov_dir: Folder for path tracer passes: albedo, normal and depth (PNG), beauty-linear.tiff.
        aperture_f_stop: Depth of field (0 = all sharp). Default from the camera, then the project.
        bounces: Path tracer: 1-16, default 6.
        camera: Camera name or UUID.
        clip: Clip name or UUID.
        denoise: Denoise traces (default true).
        engine: Default raster.
        estimate_only: Estimate time and memory above 4096 px. Ask first.
        focus_distance: Meters. Default as for apertureFStop.
        frame: Default 0.
        height: Pixels, like width.
        include_base64_image: Include image (default true).
        output_path: PNG path.
        portrait_character: Fitted portrait body name or UUID for portraitMode, portraitLighting or orbit. Film and traced also accept a standalone Head II name or portraitID. Preview only.
        portrait_finish: Optional pathtracer PNG finish using local Blender 5.3 libraries. oidn replaces native denoising, agx replaces tone mapping, oidnAgx does both. Opaque full stills up to 2.5 MP, denoise on, at least 2 spp. No AOVs, motion blur or compositor.
        portrait_lighting: With portraitCharacter and clip, audition the fitted rig’s static lamp intensities on the requested take. Preview only. Omit viewLight.
        portrait_mode: For standalone or fitted Head II, use portraitCharacter, camera and clip. Film uses sceneLit raster. Traced matches the native 512 × 640 preview with eight samples, four bounces and native denoising. Omit engine, size, sample, shading, finish and lighting overrides. Other fitted portraits support bare, clay or both.
        portrait_pitch: Orbit elevation in degrees from –50 to 50. Positive looks down from above.
        portrait_yaw: Orbit Front or Gaze front around the fitted head, –180 to 180 degrees. Give portraitCharacter, camera and clip. Preview only.
        portrait_zoom: Dolly magnification for Front or Gaze front from 0.65 to 2.5. Default 1.
        quality: Tracing preset. Explicit settings win.
        region: Only a part of the picture: left, top, width, height, each 0 to 1. Exported passes stay whole.
        samples: For raster: 1 or 4 (default 1).
        scene_glow: Traced glow. Project default or true.
        shading_mode: Default sceneLit.
        shutter: Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project.
        size: Instead of width and height.
        spp: Tracing samples/pixel, 1–4096. Project default or 32.
        tame_dots: Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting.
        transparent: Transparent background.
        view_light: Preview light for scenes without lights or sky.
        width: Pixels, 16-4096 (default 512). Up to 16384 with pathtracer and outputPath.
        """
        return self._run('render_frame', {"aovDir": aov_dir, "apertureFStop": aperture_f_stop, "bounces": bounces, "camera": camera, "clip": clip, "denoise": denoise, "engine": engine, "estimateOnly": estimate_only, "focusDistance": focus_distance, "frame": frame, "height": height, "includeBase64Image": include_base64_image, "outputPath": output_path, "portraitCharacter": portrait_character, "portraitFinish": portrait_finish, "portraitLighting": portrait_lighting, "portraitMode": portrait_mode, "portraitPitch": portrait_pitch, "portraitYaw": portrait_yaw, "portraitZoom": portrait_zoom, "quality": quality, "region": region, "samples": samples, "sceneGlow": scene_glow, "shadingMode": shading_mode, "shutter": shutter, "size": size, "spp": spp, "tameDots": tame_dots, "transparent": transparent, "viewLight": view_light, "width": width})

    def render_multiview_contact_sheet(self, *, clip: str | None = None, frame: int | None = None, height: int | None = None, include_base64_image: bool | None = None, output_path: str | None = None, samples: int | None = None, shading_mode: Literal["wireframe", "solid", "materialPreview", "sceneLit"] | None = None, width: int | None = None) -> Any:
        """Render labeled front (+Z), right (+X), top (+Y) and perspective views.

        clip: Clip name or UUID.
        frame: Default 0.
        height: Pixels (default 1024).
        include_base64_image: Include image (default true).
        output_path: PNG path.
        samples: Samples per pixel: 1 or 4 (default 1).
        shading_mode: Default sceneLit.
        width: Pixels (default 1024).
        """
        return self._run('render_multiview_contact_sheet', {"clip": clip, "frame": frame, "height": height, "includeBase64Image": include_base64_image, "outputPath": output_path, "samples": samples, "shadingMode": shading_mode, "width": width})

    def render_movie(self, *, output_path: str, aperture_f_stop: float | None = None, background_video: str | None = None, bounces: int | None = None, camera: str | None = None, clip: str | None = None, denoise: bool | None = None, end_frame: int | None = None, engine: Literal["raster", "pathtracer"] | None = None, focus_distance: float | None = None, foreground_mask: Sequence[Mapping[str, Any]] | None = None, format: Literal["mp4H264", "mp4HEVC", "proRes422", "proRes4444"] | None = None, height: int | None = None, overwrite: bool | None = None, quality: Literal["draft", "good", "final"] | None = None, samples: int | None = None, scene_glow: bool | None = None, shading_mode: Literal["wireframe", "solid", "materialPreview", "sceneLit"] | None = None, shadow_catcher: bool | None = None, shadow_direction: Vector | None = None, shadow_strength: float | None = None, shutter: float | None = None, spp: int | None = None, start_frame: int | None = None, tame_dots: float | None = None, width: int | None = None) -> Any:
        """Render an animated frame range and encode it natively into MP4 (H.264/HEVC) or QuickTime ProRes (.mov).

        output_path: Destination movie file path (.mp4 or .mov).
        aperture_f_stop: Depth-of-field f-stop (0 = sharp). Defaults to the camera's own, then the project's.
        background_video: Optional original local movie path from match_video. Composite it behind the rendered objects at the matched clip rate. Use the movie's aspect ratio. No audio.
        bounces: Path tracer maximum bounces (1-16, default 6).
        camera: Optional camera object name or UUID.
        clip: Clip name or UUID (defaults to active clip).
        denoise: Remove path tracer noise (default true).
        end_frame: End frame inclusive (defaults to clip endFrame or 23).
        engine: Render engine (default raster).
        focus_distance: Focus distance in meters. Defaults to the camera's own, then the project's.
        foreground_mask: A polygon in the original video that stays in front of objects and shadows. Ordered keys blend between frames and hold at each end. Requires backgroundVideo.
        format: Output movie format. Without it the ending of outputPath decides: .mp4 is mp4H264, .mov is proRes422.
        height: Movie height in pixels (default 360, even for H.264/HEVC).
        overwrite: Overwrite existing output file (default true).
        quality: Path tracer quality. spp, bounces and denoise still win.
        samples: Samples per pixel: 1 or 4 (default 1).
        scene_glow: Path tracer: the scene's glow, as in the live view. Default from the project, or true.
        shading_mode: Default sceneLit.
        shadow_catcher: Cast soft shadows from visible meshes onto the matched video's floor (Y = 0). Requires backgroundVideo.
        shadow_direction: Optional world direction of the light rays [x, negative y, z]. Otherwise uses the brightest downward sun or a studio angle. Requires shadowCatcher.
        shadow_strength: Shadow darkness in linear light, 0–1 (default 0.6). Requires shadowCatcher.
        shutter: Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project.
        spp: Path tracer samples per pixel (1-4096). Defaults to the project's Realistic settings, or 32.
        start_frame: Start frame (defaults to clip startFrame or 0).
        tame_dots: Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting.
        width: Movie width in pixels (default 640, even for H.264/HEVC/ProRes422).
        """
        return self._run('render_movie', {"outputPath": output_path, "apertureFStop": aperture_f_stop, "backgroundVideo": background_video, "bounces": bounces, "camera": camera, "clip": clip, "denoise": denoise, "endFrame": end_frame, "engine": engine, "focusDistance": focus_distance, "foregroundMask": foreground_mask, "format": format, "height": height, "overwrite": overwrite, "quality": quality, "samples": samples, "sceneGlow": scene_glow, "shadingMode": shading_mode, "shadowCatcher": shadow_catcher, "shadowDirection": shadow_direction, "shadowStrength": shadow_strength, "shutter": shutter, "spp": spp, "startFrame": start_frame, "tameDots": tame_dots, "width": width})

    def export_blend(self, *, accept_losses: bool | None = None, editable_motion: bool | None = None, output_path: str | None = None) -> Any:
        """Review or save a Blender scene copy. Omit outputPath to inspect errors, losses and notes. Only accept reviewed losses. Never overwrites a file.

        accept_losses: Approve the reported losses for this copy. Default false. Errors still block saving.
        editable_motion: Keep supported IK controls and animation strips editable. Default false for solved poses.
        output_path: New local .blend file in an existing folder. Omit for preflight.
        """
        return self._run('export_blend', {"acceptLosses": accept_losses, "editableMotion": editable_motion, "outputPath": output_path})

    def export_glb(self, *, output_path: str, allow_loss: Sequence[str] | None = None, blinking: bool | None = None, clip: str | None = None, motion_pivots: bool | None = None, overwrite: bool | None = None, pose_frame: int | None = None) -> Any:
        """Export the scene as binary glTF 2.0 (.glb). For a game engine, with detail levels, collision or FBX, use game_asset_export.

        output_path: Path of the .glb file.
        allow_loss: Approved losses: lighting, optics, materials, animation, hierarchy or all.
        blinking: Write automatic blinking into the clips (default true). False when the game blinks the eyes itself.
        clip: Clip name or UUID. Export just this animation, or use it for poseFrame. Omit for all animations or the active pose.
        motion_pivots: Add rigid parents for root motion in a single clip (default false). Returns changed node paths in motionPathChanges.
        overwrite: Default true.
        pose_frame: Export the finished shape at this frame, without animation or skins.
        """
        return self._run('export_glb', {"outputPath": output_path, "allowLoss": allow_loss, "blinking": blinking, "clip": clip, "motionPivots": motion_pivots, "overwrite": overwrite, "poseFrame": pose_frame})

    def export_obj(self, *, output_path: str, allow_loss: Sequence[str] | None = None, children: bool | None = None, object: str | None = None, overwrite: bool | None = None) -> Any:
        """Export the scene (or a specific object) to Wavefront .obj with explicit loss approval.

        output_path: Destination .obj file path.
        allow_loss: Approved losses: lighting, optics, materials, animation, hierarchy or all.
        children: false writes the named object alone. Default true.
        object: Name or UUID of the object to export, with its children. Default the whole scene.
        overwrite: Default true.
        """
        return self._run('export_obj', {"outputPath": output_path, "allowLoss": allow_loss, "children": children, "object": object, "overwrite": overwrite})

    def export_usdz(self, *, output_path: str, allow_loss: Sequence[str] | None = None, include_animation: bool | None = None, overwrite: bool | None = None) -> Any:
        """Export the scene with PBR materials, textures, cameras, lights, characters with skeletons and animation to a .usdz package for Apple Quick Look and RealityKit.

        output_path: Destination .usdz file path.
        allow_loss: Approved losses, such as optics, animation or all.
        include_animation: With the active clip (default true).
        overwrite: Default true.
        """
        return self._run('export_usdz', {"outputPath": output_path, "allowLoss": allow_loss, "includeAnimation": include_animation, "overwrite": overwrite})

    def mesh_boolean(self, *, object_a: str, object_b: str, operation: Literal["union", "difference", "intersection"], delete_b: bool | None = None) -> Any:
        """Join two meshes, cut one out of the other, or keep what they share (union, difference, intersection). objectA becomes the result.

        object_a: Mesh to change, by name or UUID.
        object_b: Second mesh or cutter, by name or UUID.
        operation: Boolean operation to perform.
        delete_b: Delete objectB afterwards (default false).
        """
        return self._run('mesh_boolean', {"objectA": object_a, "objectB": object_b, "operation": operation, "deleteB": delete_b})

    def mesh_bisect(self, *, object: str, clear_inner: bool | None = None, clear_outer: bool | None = None, fill_cap: bool | None = None, plane_normal: Vector | None = None, plane_origin: Vector | None = None, space: Literal["world", "local"] | None = None) -> Any:
        """Slice a mesh along a 3D plane (dot(p - planeOrigin, planeNormal) == 0), optionally clearing inner/outer half-space and capping the cut.

        object: Mesh object name or UUID.
        clear_inner: Remove geometry on the negative normal side (default false).
        clear_outer: Remove geometry on the positive normal side (default false).
        fill_cap: Cap the planar cut cross-section when clearing a half-space (default true).
        plane_normal: Cutting plane normal [nx,ny,nz] (default [0,1,0]).
        plane_origin: Point on cutting plane [x,y,z] (default [0,0,0]).
        space: Coordinate space of planeOrigin/planeNormal: 'world' (default) or 'local'.
        """
        return self._run('mesh_bisect', {"object": object, "clearInner": clear_inner, "clearOuter": clear_outer, "fillCap": fill_cap, "planeNormal": plane_normal, "planeOrigin": plane_origin, "space": space})

    def mesh_voxel_remesh(self, *, object: str, max_resolution: int | None = None, voxel_size: float | None = None) -> Any:
        """Rebuild a mesh into a clean watertight manifold using SDF Surface Nets voxel remeshing.

        object: Mesh object name or UUID.
        max_resolution: Maximum grid resolution per axis safety cap (default 128, range 16...256).
        voxel_size: Voxel edge size in meters (default 0.1).
        """
        return self._run('mesh_voxel_remesh', {"object": object, "maxResolution": max_resolution, "voxelSize": voxel_size})

    def mesh_quad_remesh(self, *, object: str, curvature_alignment: float | None = None, faces: Literal["pure", "dominant"] | None = None, flow_guide: str | None = None, inspect_frame: int | None = None, mask_strength: float | None = None, replace: bool | None = None, sharp_angle_degrees: float | None = None, symmetry: str | None = None, target_faces: int | None = None, transfer_rig: bool | None = None, transfer_uvs: bool | None = None) -> Any:
        """Retopologize a dense mesh into quads that follow curvature, sharp edges and open borders. Creates a new object and hides the source unless replace is true. Works in local space, so apply non-uniform scale first. Skinned meshes keep their rig by default. UV maps come out unmapped unless transferUVs is true.

        object: Mesh object name or UUID.
        curvature_alignment: 0 smoothest flow, 1 strongest pull toward curvature (default 0.25).
        faces: 'pure' (default) gives quads only. 'dominant' gives fewer irregular vertices and a few percent triangles.
        flow_guide: Editable curve object name or UUID to steer nearby edges along its path.
        inspect_frame: Clip frame for the transferred skin gap check (-1000000...1000000, default 0).
        mask_strength: Use the painted sculpt mask to concentrate faces (0...1, default 0, up to four times the density).
        replace: Replace the source mesh in place of creating a new object. Refused for skinned meshes, shape keys and multires (default false).
        sharp_angle_degrees: Folds steeper than this become edge lines (0...180, default 40, 0 turns it off).
        symmetry: Local axes to mirror from the positive side, such as 'x' or 'xz'. Default none.
        target_faces: Approximate face count of the whole result (4...2000000, default 5000).
        transfer_rig: On a skinned mesh, remesh the rest surface before modifiers and carry skin, shape keys and corrective bends onto the new object (default true). False bakes a static copy.
        transfer_uvs: Resample all UV maps and keep their seams as edge lines (default false).
        """
        return self._run('mesh_quad_remesh', {"object": object, "curvatureAlignment": curvature_alignment, "faces": faces, "flowGuide": flow_guide, "inspectFrame": inspect_frame, "maskStrength": mask_strength, "replace": replace, "sharpAngleDegrees": sharp_angle_degrees, "symmetry": symmetry, "targetFaces": target_faces, "transferRig": transfer_rig, "transferUVs": transfer_uvs})

    def mesh_decimate(self, *, object: str, target_ratio: float, preserve_boundaries: bool | None = None) -> Any:
        """Reduce triangle/face count using topology-preserving Garland-Heckbert Quadric Error Metrics (QEM) decimation.

        object: Mesh object name or UUID.
        target_ratio: Target face retention ratio strictly in (0.01, 1.0), e.g. 0.5 keeps ~50%.
        preserve_boundaries: Preserve open mesh boundary edges during collapse (default true).
        """
        return self._run('mesh_decimate', {"object": object, "targetRatio": target_ratio, "preserveBoundaries": preserve_boundaries})

    def object_add_curve_sweep(self, *, points: Sequence[Vector], basis: Literal["poly", "bezier", "nurbs"] | None = None, cap_ends: bool | None = None, closed: bool | None = None, degree: int | None = None, editable: bool | None = None, material: str | None = None, name: str | None = None, radius: float | None = None, resolution: int | None = None, rotation_degrees: Vector | None = None, scale: Any | None = None, segments: int | None = None, translation: Vector | None = None) -> Any:
        """Create a 3D mesh by sweeping a circular profile along a 3D polyline/curve path (pipes, handles, moldings).

        points: Ordered 3D path vertices [[x,y,z], ...] (minimum 2 points).
        basis: Interpolation, default poly.
        cap_ends: Cap open start/end faces (default true).
        closed: Close path into a loop (default false).
        degree: NURBS degree (1–8, less than point count).
        editable: Keep editable sources in the package (default true). Set false for direct mesh edits.
        material: Optional material name or UUID to assign to slot 0.
        name: Optional object name.
        radius: Tube cross-section radius in meters (default 0.1).
        resolution: Samples per span for Bézier or NURBS (1–128).
        rotation_degrees: Optional Euler XYZ rotation [rx,ry,rz] in degrees.
        scale: Optional scale [sx,sy,sz] or uniform scalar.
        segments: Radial profile segments (default 16, min 3).
        translation: Optional object translation [x,y,z].
        """
        return self._run('object_add_curve_sweep', {"points": points, "basis": basis, "capEnds": cap_ends, "closed": closed, "degree": degree, "editable": editable, "material": material, "name": name, "radius": radius, "resolution": resolution, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "translation": translation})

    def object_add_lathe(self, *, profile: Sequence[Sequence[float]], cap_ends: bool | None = None, material: str | None = None, name: str | None = None, radial_segments: int | None = None, rotation_degrees: Vector | None = None, scale: Any | None = None, sweep_degrees: float | None = None, translation: Vector | None = None) -> Any:
        """Create a rotationally symmetric 3D mesh by revolving a 2D [radius, heightY] profile around the +Y axis (vases, cups, spindles).

        profile: 2D profile points [[radius, y], ...] (minimum 2 points, radius >= 0).
        cap_ends: Cap open ends (default true).
        material: Optional material name or UUID to assign to slot 0.
        name: Optional object name.
        radial_segments: Number of rotational segments around +Y (default 32, min 3).
        rotation_degrees: Optional Euler XYZ rotation [rx,ry,rz] in degrees.
        scale: Optional scale [sx,sy,sz] or uniform scalar.
        sweep_degrees: Sweep angle in degrees (default 360 for full closed revolution).
        translation: Optional object translation [x,y,z].
        """
        return self._run('object_add_lathe', {"profile": profile, "capEnds": cap_ends, "material": material, "name": name, "radialSegments": radial_segments, "rotationDegrees": rotation_degrees, "scale": scale, "sweepDegrees": sweep_degrees, "translation": translation})

    def object_add_3d_text(self, *, text: str, alignment: Literal["start", "center", "end"] | None = None, baseline_object: str | None = None, bevel_size: float | None = None, depth: float | None = None, editable: bool | None = None, font_name: str | None = None, height_meters: float | None = None, material: str | None = None, name: str | None = None, offset_meters: float | None = None, rotation_degrees: Vector | None = None, scale: Any | None = None, translation: Vector | None = None) -> Any:
        """Generate an extruded, optionally beveled 3D typography mesh from text using CoreText glyph outlines.

        text: Text string to extrude into 3D geometry.
        alignment: Text alignment on the path, default center.
        baseline_object: Copy the local path of an editable curve by object name or UUID.
        bevel_size: Front/back bevel size in meters (default 0.02).
        depth: Extrusion thickness along Z in meters (default 0.2).
        editable: Keep editable sources in the package (default true). Set false for direct mesh edits.
        font_name: PostScript or display font name (default 'Helvetica Neue Bold').
        height_meters: Normalized overall text height in meters (default 1.0).
        material: Optional material name or UUID to assign to slot 0.
        name: Optional object name.
        offset_meters: Offset along the baseline in local meters.
        rotation_degrees: Optional Euler XYZ rotation [rx,ry,rz] in degrees.
        scale: Optional scale [sx,sy,sz] or uniform scalar.
        translation: Optional object translation [x,y,z].
        """
        return self._run('object_add_3d_text', {"text": text, "alignment": alignment, "baselineObject": baseline_object, "bevelSize": bevel_size, "depth": depth, "editable": editable, "fontName": font_name, "heightMeters": height_meters, "material": material, "name": name, "offsetMeters": offset_meters, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def bake_maps(self, *, high_poly_object: str, low_poly_object: str, map_type: Literal["tangentNormal", "ambientOcclusion", "curvature", "height"], ao_samples: int | None = None, assign_to_material: bool | None = None, cage_distance: float | None = None, height: int | None = None, include_base64_image: bool | None = None, margin_pixels: int | None = None, output_path: str | None = None, width: int | None = None) -> Any:
        """Bake high-poly surface detail onto a low-poly mesh's UV layout (tangentNormal, ambientOcclusion, curvature, or height), optionally assigning the PNG to the low-poly material and/or saving to disk. For color, roughness, metal and glow, or for several objects at once, use detail_bake.

        high_poly_object: Source high-poly mesh object name or UUID.
        low_poly_object: Target low-poly mesh object name or UUID (must have UVs).
        map_type: Baked map type.
        ao_samples: Cosine-hemisphere ray count for ambientOcclusion (default 32).
        assign_to_material: Embed and assign baked PNG to lowPolyObject's slot 0 material (default true for tangentNormal and ambientOcclusion). Curvature and height are data, not a color: by default they join the project's images and the material stays as it is. Pass true to show one as the base color, or false to keep it out of the project.
        cage_distance: Ray projection cage offset distance in meters (default 0.15).
        height: Texture height in pixels (default 1024, range 16...8192).
        include_base64_image: Include inline MCP image content block (default false).
        margin_pixels: UV seam bleed dilation margin in pixels (default 8).
        output_path: Optional file path to save the baked PNG on disk.
        width: Texture width in pixels (default 1024, range 16...8192).
        """
        return self._run('bake_maps', {"highPolyObject": high_poly_object, "lowPolyObject": low_poly_object, "mapType": map_type, "aoSamples": ao_samples, "assignToMaterial": assign_to_material, "cageDistance": cage_distance, "height": height, "includeBase64Image": include_base64_image, "marginPixels": margin_pixels, "outputPath": output_path, "width": width})

    def material_ray_portal(self, *, material: str, direction: Sequence[float] | None = None, offset: Sequence[float] | None = None, replace: bool | None = None, scale: Sequence[float] | None = None, tint: Sequence[float] | None = None) -> Any:
        """Set one bounded path-tracing Ray Portal material. Exit = hit × scale + offset in world space. Set all controls together. Omitted inputs reset to defaults.

        material: Material name or UUID.
        direction: Exit direction XYZ. Defaults to zero to keep the incoming ray.
        offset: World offset XYZ. Defaults to zero.
        replace: Explicitly replace a different shader graph.
        scale: Hit multiplier XYZ. Defaults to ones. Use zeros for a fixed exit.
        tint: Linear RGB. Defaults to white.
        """
        return self._run('material_ray_portal', {"material": material, "direction": direction, "offset": offset, "replace": replace, "scale": scale, "tint": tint})

    def scene_shader_aovs(self, *, outputs: Sequence[Mapping[str, Any]] | None = None) -> Any:
        """List shader passes or atomically replace them for tiled EXR rendering. Use an empty array to clear. Omit outputs to inspect.

        outputs: Up to four shader passes.
        """
        return self._run('scene_shader_aovs', {"outputs": outputs})

    def rig_create_skeleton(self, *, joints: Sequence[Mapping[str, Any]] | None = None, lower_length: float | None = None, name: str | None = None, origin: Vector | None = None, preset: Literal["twoBone", "custom"] | None = None, upper_length: float | None = None) -> Any:
        """Create a skeletal armature with either a 2-bone arm/leg preset ('twoBone') or an explicit parent-before-child joint chain, returning the skeleton UUID and joint UUIDs.

        joints: Explicit ordered joint chain (parent before child).
        lower_length: Lower bone length in meters for 'twoBone' preset (default 1.0).
        name: Optional armature name (default 'ArmRig' for twoBone or 'Armature').
        origin: Root joint world origin [x,y,z] in meters (default [0,0,0]).
        preset: Skeleton preset ('twoBone' when joints omitted, or 'custom').
        upper_length: Upper bone length in meters for 'twoBone' preset (default 1.0).
        """
        return self._run('rig_create_skeleton', {"joints": joints, "lowerLength": lower_length, "name": name, "origin": origin, "preset": preset, "upperLength": upper_length})

    def rig_extrude_bone(self, *, delta: Vector, endpoint: Literal["head", "tail"], joint: str, skeleton: str, name: str | None = None, roll_degrees: float | None = None) -> Any:
        """Extrude a bone from a selected rest endpoint, preserving existing skin indices. A tail creates a connected child. A head creates a sibling or a root.

        delta: Tail offset from the endpoint in armature rest coordinates, meters.
        endpoint: Selected endpoint
        joint: Selected source bone name or UUID.
        skeleton: Armature name or UUID.
        name: Optional unique name. Omit to auto-number.
        roll_degrees: Additional twist around the new local Y axis, default 0.
        """
        return self._run('rig_extrude_bone', {"delta": delta, "endpoint": endpoint, "joint": joint, "skeleton": skeleton, "name": name, "rollDegrees": roll_degrees})

    def rig_bind_automatic_weights(self, *, object: str, skeleton: str, use_dual_quaternion: bool | None = None) -> Any:
        """Bind a mesh object to a skeleton with automatic smooth distance-envelope skin weights (Linear Blend Skinning or Dual-Quaternion Skinning).

        object: Mesh object name or UUID.
        skeleton: Target skeleton name or UUID.
        use_dual_quaternion: Use volume-preserving Dual-Quaternion Skinning (DQS) instead of Linear Blend Skinning (LBS) (default false).
        """
        return self._run('rig_bind_automatic_weights', {"object": object, "skeleton": skeleton, "useDualQuaternion": use_dual_quaternion})

    def rig_pose_joint(self, *, joint: str, skeleton: str, reset_to_rest: bool | None = None, rotation_degrees: Vector | None = None, scale: Any | None = None, translation: Vector | None = None) -> Any:
        """Set local pose translation, Euler XYZ rotationDegrees, and/or scale on a named joint in a skeleton.

        joint: Joint name or UUID.
        skeleton: Skeleton name or UUID.
        reset_to_rest: Reset unspecified transform components to rest pose before applying overrides (default false).
        rotation_degrees: Local joint Euler XYZ rotation [rx,ry,rz] in degrees.
        scale: Optional local joint scale [sx,sy,sz] or uniform scalar.
        translation: Local joint translation [x,y,z] in meters.
        """
        return self._run('rig_pose_joint', {"joint": joint, "skeleton": skeleton, "resetToRest": reset_to_rest, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def rig_add_ik(self, *, end_effector_joint: str, skeleton: str, chain_length: int | None = None, max_iterations: int | None = None, name: str | None = None, pole_position: Vector | None = None, target_object: str | None = None, target_position: Vector | None = None, tilts_with_target: bool | None = None, weight: float | None = None) -> Any:
        """Add or update an Inverse Kinematics (IK) constraint (2-bone analytic or multi-bone FABRIK) targeting a world position or scene object.

        end_effector_joint: End-effector joint name or UUID.
        skeleton: Skeleton name or UUID.
        chain_length: Number of bones in the IK chain (2 = analytic 2-bone IK, >= 3 = FABRIK; default 2).
        max_iterations: Maximum FABRIK iterations for chains >= 3 (default 12).
        name: Optional IK constraint name.
        pole_position: Optional pole vector target position [x,y,z] controlling elbow/knee bend plane.
        target_object: Optional scene object name or UUID to follow as IK target.
        target_position: World-space IK target position [x,y,z].
        tilts_with_target: With 'targetObject': the foot turns along with that object, so that heel and toes stay on a slope. It stands flat as the object is turned at the first frame, not counting the slope below it. Left out, an existing constraint keeps its setting. Default false.
        weight: IK blend weight in [0, 1] (default 1.0).
        """
        return self._run('rig_add_ik', {"endEffectorJoint": end_effector_joint, "skeleton": skeleton, "chainLength": chain_length, "maxIterations": max_iterations, "name": name, "polePosition": pole_position, "targetObject": target_object, "targetPosition": target_position, "tiltsWithTarget": tilts_with_target, "weight": weight})

    def shape_key_add(self, *, name: str, object: str, inflate_amount: float | None = None, offset_delta: Vector | None = None, scale_delta: Any | None = None, taper_amount: float | None = None, vertex_deltas: Any | None = None, weight: float | None = None) -> Any:
        """Add a morph target / shape key to a mesh object using explicit vertexDeltas and/or ergonomic procedural morphs (inflateAmount, taperAmount, scaleDelta, offsetDelta).

        name: Shape key name (e.g. 'Smile', 'Inflate', 'Taper').
        object: Mesh object name or UUID.
        inflate_amount: Optional ergonomic smooth-normal outward inflation distance in meters.
        offset_delta: Optional ergonomic uniform translation delta [dx,dy,dz] in meters.
        scale_delta: Optional ergonomic scale morph [sx,sy,sz] or uniform scalar around mesh bounds center (e.g. [1.3, 0.8, 1.3]).
        taper_amount: Optional ergonomic vertical Y-taper factor narrowing top X/Z (e.g. 0.5 narrows top by 50%).
        vertex_deltas: Optional explicit per-vertex deltas: map {"<vertexID>": [dx,dy,dz]} or array [{"vertexID": 1, "delta": [dx,dy,dz]}].
        weight: Initial blend weight in [0, 1] (default 0.0).
        """
        return self._run('shape_key_add', {"name": name, "object": object, "inflateAmount": inflate_amount, "offsetDelta": offset_delta, "scaleDelta": scale_delta, "taperAmount": taper_amount, "vertexDeltas": vertex_deltas, "weight": weight})

    def shape_key_set_weight(self, *, object: str, shape_key: str, weight: float) -> Any:
        """Set the weight of a shape key of a mesh object. Use the range from scene_inspect. On fitted Head II portraits, available Brow finesse, Eye • rest, Surface • volume, Surface • contour and Scan relief keys take 0 to 1. For custom unbound Scene portrait sculpts include the full Portrait • prefix, for example Portrait • Jaw width.

        object: Mesh object name or UUID.
        shape_key: Shape key name or UUID.
        weight: Weight inside the range of the key.
        """
        return self._run('shape_key_set_weight', {"object": object, "shapeKey": shape_key, "weight": weight})

    def geo_nodes_create_scatter(self, *, object: str, count: int | None = None, instance_kind: Literal["cone", "cube", "sphere", "cylinder"] | None = None, max_scale: float | None = None, min_scale: float | None = None, seed: int | None = None) -> Any:
        """Attach a deterministic procedural scatter GeometryNodeGraph preset to a mesh object, evaluating it to verify and return placementHashHex, instanceCount, and evaluatedTriangleCount.

        object: Target mesh object name or UUID.
        count: Number of points/instances to scatter across mesh faces (default 24, range 1...10000).
        instance_kind: Primitive shape to instance at each scattered point (default 'cone').
        max_scale: Maximum uniform instance scale (>= minScale, default 0.35).
        min_scale: Minimum uniform instance scale (> 0, default 0.15).
        seed: Deterministic PRNG seed for point distribution and instance variation (default 421).
        """
        return self._run('geo_nodes_create_scatter', {"object": object, "count": count, "instanceKind": instance_kind, "maxScale": max_scale, "minScale": min_scale, "seed": seed})

    def geo_nodes_create_noise_displace(self, *, object: str, amplitude: float | None = None, detail: int | None = None, scale: float | None = None, seed: int | None = None) -> Any:
        """Attach a deterministic 3D procedural noise displacement GeometryNodeGraph preset to a mesh object.

        object: Target mesh object name or UUID.
        amplitude: Surface displacement amplitude in meters (default 0.25).
        detail: Fractal octave detail level (1...8, default 3).
        scale: Noise frequency scale (> 0, default 1.5).
        seed: Deterministic PRNG seed for 3D noise (default 42).
        """
        return self._run('geo_nodes_create_noise_displace', {"object": object, "amplitude": amplitude, "detail": detail, "scale": scale, "seed": seed})

    def geo_nodes_clear(self, *, object: str, remove_keys: bool | None = None) -> Any:
        """Remove any attached GeometryNodeGraph from a mesh object.

        object: Mesh object name or UUID.
        remove_keys: Also remove keys and drivers of the graph's values. Without it a keyed graph is not removed.
        """
        return self._run('geo_nodes_clear', {"object": object, "removeKeys": remove_keys})

    def shader_nodes_create_preset(self, *, preset: Literal["marble", "voronoi", "wood", "brushedMetal", "checker"], material: str | None = None, name: str | None = None, object: str | None = None, resolution: int | None = None, slot: int | None = None) -> Any:
        """Create or update a material with a procedural ShaderNodeGraph preset (marble, voronoi, wood, brushedMetal, checker), compile it to Metal Shading Language (MSL), bake baseColor + metallicRoughness PNG textures, embed them in the material, and optionally assign the material to an object.

        preset: Procedural shader graph preset.
        material: Optional existing material name or UUID to update (or new material name if not a UUID).
        name: Optional material name when creating a new material.
        object: Optional mesh object name or UUID to assign this material to.
        resolution: Square texture bake resolution in pixels (16...2048, default 256).
        slot: Material slot index when assigning to 'object' (default 0).
        """
        return self._run('shader_nodes_create_preset', {"preset": preset, "material": material, "name": name, "object": object, "resolution": resolution, "slot": slot})

    def node_graph_validate(self, *, graph: Mapping[str, Any] | None = None, links: Sequence[Mapping[str, Any]] | None = None, material: str | None = None, nodes: Sequence[Any] | None = None, object: str | None = None) -> Any:
        """Validate either an object's geometryGraph, a material's shaderGraph, or a custom JSON node graph ({nodes, links}) for cycles, returning isValid, topologicalOrder, or exact cyclePorts.

        links: Top-level custom graph links array (alternative to 'graph.links').
        material: Optional material name or UUID whose shaderGraph should be validated.
        nodes: Top-level custom graph nodes array (alternative to 'graph.nodes').
        object: Optional mesh object name or UUID whose geometryGraph should be validated.
        """
        return self._run('node_graph_validate', {"graph": graph, "links": links, "material": material, "nodes": nodes, "object": object})

    def shader_nodes_inspect_msl(self, *, material: str) -> Any:
        """Inspect the compiled Metal Shading Language (MSL) source generated for a material's ShaderNodeGraph.

        material: Material name or UUID with an attached shaderGraph.
        """
        return self._run('shader_nodes_inspect_msl', {"material": material})

    def add_area_light(self, *, casts_shadows: bool | None = None, color: Vector | None = None, height: float | None = None, intensity: float | None = None, name: str | None = None, position: Vector | None = None, range: float | None = None, target: Vector | None = None, width: float | None = None) -> Any:
        """Add a physical rectangular softbox area light aimed at a target point, casting soft penumbra shadows in Hardware Path Tracing and smooth softbox highlights in Real-Time Metal.

        casts_shadows: Whether the area light casts soft shadows (default true).
        color: Linear RGB color [r, g, b] (default [1, 0.98, 0.95]).
        height: Emitter height in meters (default 1.5).
        intensity: Light intensity (default 18.0).
        name: Optional light name (default 'Area Softbox').
        position: World position [x, y, z] in meters.
        range: Optional finite falloff range in meters.
        target: World point [x, y, z] the softbox aims at (default [0, 0, 0]).
        width: Emitter width in meters (default 2.0).
        """
        return self._run('add_area_light', {"castsShadows": casts_shadows, "color": color, "height": height, "intensity": intensity, "name": name, "position": position, "range": range, "target": target, "width": width})

    def configure_post_process(self, *, anamorphic_glare: float | None = None, bloom_enabled: bool | None = None, bloom_intensity: float | None = None, bloom_spread: float | None = None, bloom_threshold: float | None = None, chromatic_aberration: float | None = None, color_look: Literal["neutral", "kodak2383", "bleachBypass", "cyberNoir", "vintageSepia", "fujiVelvia", "moonlightTeal", "goldenHour", "storybook"] | None = None, exposure_stops: float | None = None, film_grain: float | None = None, fxaa_enabled: bool | None = None, preset: str | None = None, realistic_surfaces: bool | None = None, ssao_enabled: bool | None = None, ssao_intensity: float | None = None, ssao_radius: float | None = None, ssao_surroundings_only: bool | None = None, tone_mapper: Literal["aces", "agx", "neutral"] | None = None, vignette_intensity: float | None = None) -> Any:
        """Configure MacPoly's real-time Metal post-processing stack (SSAO, HDR Bloom, FXAA 3.11, Vignette) and scene exposure EV.

        anamorphic_glare: Panavision horizontal anamorphic streak glare strength [0..1] (default 0.0).
        bloom_enabled: Enable linear HDR physically-based bloom.
        bloom_intensity: Bloom blend strength [0..2].
        bloom_spread: How far the glow reaches, as a share of the picture height [0..0.5]. 0 is a narrow glow, 0.1 a soft halo around a lantern.
        bloom_threshold: Linear HDR luminance threshold for bloom [0.1..10].
        chromatic_aberration: Radial edge lateral chromatic aberration strength [0..1] (default 0.0).
        color_look: V5.1–V6.0 Cinema Color Grading Look LUT applied in real-time & Path Tracer resolve (default 'neutral').
        exposure_stops: Optional camera exposure compensation in EV stops [-6..6].
        film_grain: Subtle 35mm photographic emulsion luminance grain [0..1] (default 0.0).
        fxaa_enabled: Enable FXAA 3.11 post-tonemap edge anti-aliasing.
        preset: Optional quick preset: 'cinema' (enables SSAO + HDR Bloom + FXAA + subtle vignette) or 'off' (disables all post-FX).
        realistic_surfaces: Physically right reflections in final pictures. New scenes have it on.
        ssao_enabled: Enable real-time depth-based Screen-Space Ambient Occlusion.
        ssao_intensity: SSAO strength [0..2].
        ssao_radius: SSAO world-space hemisphere radius in meters [0.05..4].
        ssao_surroundings_only: Darkened corners take only light of the surroundings, so that sun, lamps and glow stay bright (on in new scenes). Off darkens all light alike, as projects saved earlier with the effect on do.
        tone_mapper: View transform / filmic tone mapper (default 'aces').
        vignette_intensity: Subtle radial studio vignette [0..1].
        """
        return self._run('configure_post_process', {"anamorphicGlare": anamorphic_glare, "bloomEnabled": bloom_enabled, "bloomIntensity": bloom_intensity, "bloomSpread": bloom_spread, "bloomThreshold": bloom_threshold, "chromaticAberration": chromatic_aberration, "colorLook": color_look, "exposureStops": exposure_stops, "filmGrain": film_grain, "fxaaEnabled": fxaa_enabled, "preset": preset, "realisticSurfaces": realistic_surfaces, "ssaoEnabled": ssao_enabled, "ssaoIntensity": ssao_intensity, "ssaoRadius": ssao_radius, "ssaoSurroundingsOnly": ssao_surroundings_only, "toneMapper": tone_mapper, "vignetteIntensity": vignette_intensity})

    def mesh_auto_repair(self, *, object: str, fill_holes: bool | None = None, max_hole_edges: int | None = None, recalculate_normals: bool | None = None, weld_tolerance: float | None = None) -> Any:
        """One-click deterministic C++20 mesh auto-repair: welds coincident vertices, removes degenerate/duplicate faces, caps open boundary holes, and orients consistent outward normals.

        object: Mesh object name or UUID to repair.
        fill_holes: Whether to cap open boundary loops (default true).
        max_hole_edges: Maximum boundary loop edge count to cap (default 32).
        recalculate_normals: Whether to orient consistent outward normals (default true).
        weld_tolerance: Vertex welding distance tolerance in meters (default 0.00001).
        """
        return self._run('mesh_auto_repair', {"object": object, "fillHoles": fill_holes, "maxHoleEdges": max_hole_edges, "recalculateNormals": recalculate_normals, "weldTolerance": weld_tolerance})

    def rig_paint_weights(self, *, center: Vector, joint: str, object: str, mode: Literal["add", "subtract", "smooth", "set"] | None = None, radius: float | None = None, strength: float | None = None) -> Any:
        """Paint normalized 3D vertex bone weights onto a skinned mesh with spherical cubic falloff (add, subtract, smooth, or set), preserving normalized top-4 influences.

        center: World-space 3D brush center [x, y, z] in meters.
        joint: Joint name or 0-based joint index string (e.g. 'Lower' or '1').
        object: Skinned mesh object name or UUID.
        mode: Weight paint brush mode.
        radius: Spherical brush radius in meters (default 0.5).
        strength: Brush strength in [0, 1] (default 0.8).
        """
        return self._run('rig_paint_weights', {"center": center, "joint": joint, "object": object, "mode": mode, "radius": radius, "strength": strength})

    def physics_simulate_rigid_bodies(self, *, clip_name: str | None = None, fps: int | None = None, frame_count: int | None = None, friction: float | None = None, gravity: Vector | None = None, ground_y: float | None = None, objects: Sequence[str] | None = None, restitution: float | None = None, static_objects: Sequence[str] | None = None) -> Any:
        """Run deterministic fixed-step rigid-body dynamics (gravity, ground plane bounce/friction, pairwise collisions) on selected or all mesh objects and bake the resulting motion into an undoable AnimationClip.

        clip_name: Name of the baked animation clip (default 'PhysicsSim').
        fps: Clip frame rate (default 24).
        frame_count: Number of frames to simulate & bake (default 60).
        friction: Coulomb surface friction in [0, 1] (default 0.55).
        gravity: Gravity vector [x, y, z] in m/s² (default [0, -9.81, 0]).
        ground_y: Ground collision plane Y height in meters (default 0.0).
        objects: Optional array of mesh object names or UUIDs (defaults to all visible mesh objects).
        restitution: Bounciness in [0, 1] (default 0.35).
        static_objects: Optional object names or UUIDs that remain fixed colliders.
        """
        return self._run('physics_simulate_rigid_bodies', {"clipName": clip_name, "fps": fps, "frameCount": frame_count, "friction": friction, "gravity": gravity, "groundY": ground_y, "objects": objects, "restitution": restitution, "staticObjects": static_objects})

    def physics_simulate_cloth(self, *, object: str, gravity: Vector | None = None, ground_y: float | None = None, pin_top_fraction: float | None = None, steps: int | None = None, stiffness: float | None = None, wind: Vector | None = None) -> Any:
        """Run deterministic XPBD cloth/soft-body draping (gravity, wind, pinned top edge, ground & scene obstacle collisions) on a mesh object.

        object: Mesh object name or UUID to drape as cloth.
        gravity: Gravity vector [x, y, z] in m/s² (default [0, -9.81, 0]).
        ground_y: Optional ground plane Y height in meters (default 0.0).
        pin_top_fraction: Fraction [0, 0.5] of top-Y vertices to pin automatically (default 0.05).
        steps: Simulation substeps (default 90).
        stiffness: Cloth structural stiffness in [0.05, 1.0] (default 0.92).
        wind: Wind acceleration vector [x, y, z] in m/s² (default [0, 0, 0]).
        """
        return self._run('physics_simulate_cloth', {"object": object, "gravity": gravity, "groundY": ground_y, "pinTopFraction": pin_top_fraction, "steps": steps, "stiffness": stiffness, "wind": wind})

    def import_usdz(self, *, path: str, replace_scene: bool | None = None, root: str | None = None, static_only: bool | None = None) -> Any:
        """Import a USD scene (.usdz, .usda, .usdc or .usd, text or binary): hierarchy, meshes, normals, texture maps, preview materials with textures, cameras, lights, skeletons, blend shapes and animation. Warnings name everything left out.

        path: Path to a .usdz, .usda, .usdc or .usd file on disk.
        replace_scene: If true, replaces the current document (default true). If false, adds to the scene in one undo step.
        root: Directory that linked layers and images may be read from. A .usdz file does not need it.
        static_only: Leave out skeletons, blend shapes and all motion (default false).
        """
        return self._run('import_usdz', {"path": path, "replaceScene": replace_scene, "root": root, "staticOnly": static_only})

    def import_fbx(self, *, path: str, replace_scene: bool | None = None, root: str | None = None, static_only: bool | None = None) -> Any:
        """Import a binary FBX file, versions 7.3 to 7.7: hierarchy, meshes, materials, textures, skeletons, skin weights, shape keys and clips. Adds to the scene in one undo step unless replaceScene is true. Warnings name everything left out.

        path: Path to an .fbx file on disk.
        replace_scene: Replace the current document instead of adding to it (default false).
        root: Directory that linked images may be read from. Without it only embedded images are used.
        static_only: Leave out skeletons, shape keys and clips (default false).
        """
        return self._run('import_fbx', {"path": path, "replaceScene": replace_scene, "root": root, "staticOnly": static_only})

    def deliver_asset_package(self, *, output_directory: str, allow_loss: Sequence[str] | None = None, asset_name: str | None = None, include_base64_preview: bool | None = None, preview_size: int | None = None) -> Any:
        """One-click multi-platform Asset Delivery Pipeline: validates the scene and atomically produces validated .glb, 64-byte-aligned .usdz, meter-scale .obj, a 2x2 multiview contact sheet PNG preview, and a SHA-256 checksummed delivery-manifest.json.

        output_directory: Destination directory path where the delivery package files will be written.
        allow_loss: Approved conversion losses. Review before passing all.
        asset_name: Base filename stem for exported artifacts (defaults to document name).
        include_base64_preview: Include inline PNG preview image block in the MCP response (default true).
        preview_size: Square resolution of the 2x2 multiview preview contact sheet (default 512).
        """
        return self._run('deliver_asset_package', {"outputDirectory": output_directory, "allowLoss": allow_loss, "assetName": asset_name, "includeBase64Preview": include_base64_preview, "previewSize": preview_size})

    def object_add_rounded_box(self, *, bevel_radius: float | None = None, depth: float | None = None, height: float | None = None, material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a closed box with rounded edges and a UV map.

        bevel_radius: Meters (default 0.22).
        depth: Along Z in meters (default 1.6).
        height: Along Y in meters (default 1.2).
        material: Material name or UUID.
        name: Object name (default 'RoundedBox').
        rotation_degrees: Euler XYZ [rx,ry,rz].
        scale: [sx,sy,sz].
        segments: Segments across each rounded edge, 1 to 6 (default 3).
        translation: [x,y,z] in meters.
        width: Along X in meters (default 2).
        """
        return self._run('object_add_rounded_box', {"bevelRadius": bevel_radius, "depth": depth, "height": height, "material": material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "translation": translation, "width": width})

    def object_add_gear(self, *, bore_radius: float | None = None, inner_radius: float | None = None, material: str | None = None, name: str | None = None, outer_radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, teeth: int | None = None, thickness: float | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight, manifold parametric mechanical spur gear (with optional center shaft bore) oriented around the +Y axis.

        bore_radius: Center shaft hole radius in meters; 0 for solid hub (default 0.25).
        inner_radius: Root radius in meters (default 0.78).
        material: Optional material name or UUID to assign.
        name: Optional object name (default 'Gear').
        outer_radius: Outer tip radius in meters (default 1.0).
        rotation_degrees: Euler XYZ rotation [rx, ry, rz] in degrees.
        scale: Scale [sx, sy, sz].
        teeth: Number of gear teeth 6..64 (default 16).
        thickness: Gear axial thickness in meters (default 0.28).
        translation: World translation [x, y, z] in meters.
        """
        return self._run('object_add_gear', {"boreRadius": bore_radius, "innerRadius": inner_radius, "material": material, "name": name, "outerRadius": outer_radius, "rotationDegrees": rotation_degrees, "scale": scale, "teeth": teeth, "thickness": thickness, "translation": translation})

    def object_add_helix(self, *, material: str | None = None, name: str | None = None, pitch: float | None = None, profile_segments: int | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, steps_per_turn: int | None = None, translation: Vector | None = None, turns: float | None = None, wire_radius: float | None = None) -> Any:
        """Add a parametric 3D helical spring/coil mesh swept with parallel-transport framing and capped ends.

        material: Optional material name or UUID to assign.
        name: Optional object name (default 'HelixSpring').
        pitch: Vertical pitch per turn in meters (default 0.45).
        profile_segments: Wire radial segments 6..32 (default 12).
        radius: Coil radius in meters (default 0.65).
        rotation_degrees: Euler XYZ rotation [rx, ry, rz] in degrees.
        scale: Scale [sx, sy, sz].
        steps_per_turn: Path segments per turn 8..48 (default 24).
        translation: World translation [x, y, z] in meters.
        turns: Number of full turns 0.5..20 (default 4.0).
        wire_radius: Wire cross-section radius in meters (default 0.08).
        """
        return self._run('object_add_helix', {"material": material, "name": name, "pitch": pitch, "profileSegments": profile_segments, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "stepsPerTurn": steps_per_turn, "translation": translation, "turns": turns, "wireRadius": wire_radius})

    def studio_stage_scene(self, *, include_cyclorama: bool | None = None, left_eye: str | None = None, mute_other_lights: bool | None = None, right_eye: str | None = None, style: Literal["brightProduct", "darkDramatic", "warmGallery", "portraitNeutral", "portraitRim"] | None = None, subject: str | None = None, view: Literal["front", "threeQuarter", "profile"] | None = None) -> Any:
        """Set up a photo studio in one undo step. Product styles frame the visible scene. Portrait styles require a head mesh and two eye targets, frame its hair and focus an 85 mm f/5.6 camera on the nearer eye at 1600 by 2000.

        include_cyclorama: Show seamless curved cyclorama infinity backdrop (default true).
        left_eye: Left eye focus object name or UUID. Use the iris origin.
        mute_other_lights: Exclude other visible lights from portrait renders. Defaults to false.
        right_eye: Right eye focus object name or UUID. Use the iris origin.
        style: Lighting preset. Defaults to brightProduct.
        subject: Portrait head mesh name or UUID. Local +Y is up and +Z faces forward.
        view: Portrait view. Defaults to threeQuarter.
        """
        return self._run('studio_stage_scene', {"includeCyclorama": include_cyclorama, "leftEye": left_eye, "muteOtherLights": mute_other_lights, "rightEye": right_eye, "style": style, "subject": subject, "view": view})

    def animation_create_turntable(self, *, clip_name: str | None = None, elevation_degrees: float | None = None, focal_length_mm: float | None = None, fps: int | None = None, frame_count: int | None = None, mode: Literal["orbitCamera", "spinObject"] | None = None, object: str | None = None) -> Any:
        """One-click 360° seamless looping turntable animation generator: creates an auto-framed orbital 50mm camera clip or object spin clip ready for MP4/HEVC/ProRes export.

        clip_name: Animation clip name (default 'Turntable360').
        elevation_degrees: Camera orbit elevation angle in degrees (default 18).
        focal_length_mm: Orbital camera focal length in mm (default 50).
        fps: Clip frame rate (default 24).
        frame_count: Total loop frames 12..600 (default 72).
        mode: Turntable mode (default 'orbitCamera').
        object: Target mesh object name or UUID when mode is 'spinObject'.
        """
        return self._run('animation_create_turntable', {"clipName": clip_name, "elevationDegrees": elevation_degrees, "focalLengthMM": focal_length_mm, "fps": fps, "frameCount": frame_count, "mode": mode, "object": object})

    def uv_smart_unwrap(self, *, object: str, angle_threshold_degrees: float | None = None, clear_existing_seams: bool | None = None, equalize_texel_density: bool | None = None, padding_pixels: int | None = None, target_texels_per_meter: float | None = None, texture_size: int | None = None) -> Any:
        """One-click Smart UV Auto-Seam, LSCM Unwrap, Texel Density Equalizer, and Island Packer: automatically detects dihedral angle seams, unwraps all islands, cuts further wherever a piece would fold over itself so that no faces overlap, normalizes texel density, and packs with clean pixel padding.

        object: Mesh object name or UUID to unwrap.
        angle_threshold_degrees: Dihedral angle threshold in degrees for automatic seam marking (default 45).
        clear_existing_seams: Replace any existing seam flags before auto-seam detection (default true).
        equalize_texel_density: Normalize uniform texel density across all islands before packing (default true).
        padding_pixels: Island gutter padding in pixels (default 4).
        target_texels_per_meter: Target texel density in px/m (default 512).
        texture_size: Target texture resolution in pixels (default 2048).
        """
        return self._run('uv_smart_unwrap', {"object": object, "angleThresholdDegrees": angle_threshold_degrees, "clearExistingSeams": clear_existing_seams, "equalizeTexelDensity": equalize_texel_density, "paddingPixels": padding_pixels, "targetTexelsPerMeter": target_texels_per_meter, "textureSize": texture_size})

    def object_add_fluted_column(self, *, flute_count: int | None = None, flute_depth: float | None = None, height: float | None = None, material: str | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None) -> Any:
        """Add a classical fluted architectural column (square plinth + molded base + sinusoidally fluted shaft with entasis + square abacus capital) resting on Y = 0.

        flute_count: Number of vertical flutes 8..36 (default 20).
        flute_depth: Flute carve depth in meters (default 0.022).
        height: Total column height in meters (default 3.2).
        material: Optional material name or UUID to assign.
        name: Optional object name (default 'FlutedColumn').
        radius: Column shaft radius in meters (default 0.28).
        rotation_degrees: Euler XYZ rotation [rx, ry, rz] in degrees.
        scale: Scale [sx, sy, sz].
        translation: World translation [x, y, z] in meters.
        """
        return self._run('object_add_fluted_column', {"fluteCount": flute_count, "fluteDepth": flute_depth, "height": height, "material": material, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def object_add_spiral_staircase(self, *, include_handrail: bool | None = None, inner_radius: float | None = None, material: str | None = None, name: str | None = None, outer_radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, step_count: int | None = None, total_height: float | None = None, total_turns: float | None = None, translation: Vector | None = None) -> Any:
        """Add an architectural helical spiral staircase (central structural column + radial treads + outer balusters and swept spiral handrail) resting on Y = 0.

        include_handrail: Include outer balusters and swept spiral handrail (default true).
        inner_radius: Central column radius in meters (default 0.24).
        material: Optional material name or UUID to assign.
        name: Optional object name (default 'SpiralStaircase').
        outer_radius: Outer stair radius in meters (default 1.35).
        rotation_degrees: Euler XYZ rotation [rx, ry, rz] in degrees.
        scale: Scale [sx, sy, sz].
        step_count: Number of steps 4..64 (default 16).
        total_height: Total vertical rise in meters (default 3.2).
        total_turns: Number of helical turns 0.25..4.0 (default 1.0).
        translation: World translation [x, y, z] in meters.
        """
        return self._run('object_add_spiral_staircase', {"includeHandrail": include_handrail, "innerRadius": inner_radius, "material": material, "name": name, "outerRadius": outer_radius, "rotationDegrees": rotation_degrees, "scale": scale, "stepCount": step_count, "totalHeight": total_height, "totalTurns": total_turns, "translation": translation})

    def object_add_procedural_tree(self, *, bark_material: str | None = None, branch_depth: int | None = None, foliage_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, seed: int | None = None, translation: Vector | None = None, trunk_radius: float | None = None) -> Any:
        """Add a deterministic branching 3D courtyard tree (material slot 0 = bark trunk & limbs, material slot 1 = organic foliage canopy clusters) resting on Y = 0.

        bark_material: Optional bark material name or UUID (slot 0).
        branch_depth: Recursive branching levels 1..3 (default 2).
        foliage_material: Optional foliage material name or UUID (slot 1).
        height: Approximate tree height in meters (default 3.6).
        name: Optional object name (default 'ProceduralTree').
        rotation_degrees: Euler XYZ rotation [rx, ry, rz] in degrees.
        scale: Scale [sx, sy, sz].
        seed: Deterministic PRNG seed (default 421).
        translation: World translation [x, y, z] in meters.
        trunk_radius: Base trunk radius in meters (default 0.16).
        """
        return self._run('object_add_procedural_tree', {"barkMaterial": bark_material, "branchDepth": branch_depth, "foliageMaterial": foliage_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "seed": seed, "translation": translation, "trunkRadius": trunk_radius})

    def object_add_terrain(self, *, depth: float | None = None, max_height: float | None = None, name: str | None = None, resolution: int | None = None, rock_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, seed: int | None = None, skirt_base: bool | None = None, snow_material: str | None = None, style: Literal["alpinePeaks", "canyonMesa", "rollingHills", "volcanicCrater"] | None = None, translation: Vector | None = None, valley_material: str | None = None, width: float | None = None) -> Any:
        """Add a deterministic multi-biome procedural 3D landscape mesh (slot 0 = valley meadow, slot 1 = cliff rock, slot 2 = summit snow) with optional diorama base skirt.

        depth: Terrain depth along Z in meters (default 14.0).
        max_height: Peak elevation in meters (default 3.2).
        name: Optional object name (default 'Terrain').
        resolution: Grid resolution per axis 8..160 (default 64).
        rock_material: Optional cliff/rock material name or UUID (slot 1).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        seed: Deterministic PRNG seed (default 421).
        skirt_base: Add architectural diorama side skirts (default true).
        snow_material: Optional snow/summit material name or UUID (slot 2).
        style: Terrain preset style (default 'alpinePeaks').
        translation: World translation [x, y, z] in meters.
        valley_material: Optional valley material name or UUID (slot 0).
        width: Terrain width along X in meters (default 14.0).
        """
        return self._run('object_add_terrain', {"depth": depth, "maxHeight": max_height, "name": name, "resolution": resolution, "rockMaterial": rock_material, "rotationDegrees": rotation_degrees, "scale": scale, "seed": seed, "skirtBase": skirt_base, "snowMaterial": snow_material, "style": style, "translation": translation, "valleyMaterial": valley_material, "width": width})

    def rig_add_articulated_character(self, *, accent_material: str | None = None, body_material: str | None = None, height: float | None = None, name: str | None = None, pose: Literal["neutral", "heroWave", "stride"] | None = None, translation: Vector | None = None, visor_material: str | None = None) -> Any:
        """One-click Articulated IK Character / Studio Robot Rig: atomically creates a sculpted 3-slot PBR character mesh, 15-joint hierarchical SkeletonResource, Dual-Quaternion automatic skin binding, 2-Bone Analytic IK pose constraints, and idle animation clip.

        accent_material: Optional joint accent material name or UUID (slot 1).
        body_material: Optional armor body material name or UUID (slot 0).
        height: Character standing height in meters (default 1.85).
        name: Character object name (default 'StudioRobot').
        pose: Initial IK pose preset (default 'heroWave').
        translation: World translation [x, y, z] in meters.
        visor_material: Optional emissive visor material name or UUID (slot 2).
        """
        return self._run('rig_add_articulated_character', {"accentMaterial": accent_material, "bodyMaterial": body_material, "height": height, "name": name, "pose": pose, "translation": translation, "visorMaterial": visor_material})

    def scene_align_and_distribute(self, *, objects: Sequence[str], operation: Literal["groundOnY0", "alignCenterX", "alignCenterZ", "distributeX", "distributeZ", "stackY"], spacing: float | None = None) -> Any:
        """Precision multi-object alignment and distribution using evaluated world bounding boxes (groundOnY0, alignCenterX, alignCenterZ, distributeX, distributeZ, stackY) in one atomic undoable transaction.

        objects: Ordered array of object names or UUIDs to align or distribute.
        operation: Layout operation.
        spacing: Gap spacing in meters between adjacent bounding boxes for distribute/stack operations (default 0.25).
        """
        return self._run('scene_align_and_distribute', {"objects": objects, "operation": operation, "spacing": spacing})

    def camera_frame_subject(self, *, azimuth_degrees: float | None = None, camera: str | None = None, distance_scale: float | None = None, elevation_degrees: float | None = None, focal_length_mm: float | None = None, name: str | None = None, objects: Sequence[str] | None = None, set_active: bool | None = None) -> Any:
        """Point a camera at chosen objects, or all visible meshes, so that everything is inside the picture. Returns the focusDistance for depth of field.

        azimuth_degrees: Angle around +Y (0 = front, +Z; 35 = front right; default 32).
        camera: Camera name or UUID. Without it, a new one.
        distance_scale: Distance in sizes of the subject. Default shows all of it, at least 3.1. Smaller may cut parts off, which the reply then says.
        elevation_degrees: Angle above the ground (-60 to 85, default 24).
        focal_length_mm: Default 50.
        name: Name of a new camera (default 'HeroCamera').
        objects: Object names or UUIDs (default: all visible meshes except a studio backdrop).
        set_active: Render through it (default true).
        """
        return self._run('camera_frame_subject', {"azimuthDegrees": azimuth_degrees, "camera": camera, "distanceScale": distance_scale, "elevationDegrees": elevation_degrees, "focalLengthMM": focal_length_mm, "name": name, "objects": objects, "setActive": set_active})

    def export_stl(self, *, output_path: str, allow_loss: Sequence[str] | None = None, ascii: bool | None = None, overwrite: bool | None = None, unit_scale: float | None = None) -> Any:
        """Export evaluated visible scene geometry to a Binary or ASCII .stl file for 3D printing slicers (default unitScale = 1000.0 for millimeters).

        output_path: Destination .stl file path.
        allow_loss: Approved lighting, optics, materials, animation and hierarchy losses, or all.
        ascii: Write ASCII STL instead of compact Binary STL (default false).
        overwrite: Replace an existing destination (default false).
        unit_scale: Output coordinate scale multiplier (1000.0 = meters to mm, 1.0 = meters; default 1000.0).
        """
        return self._run('export_stl', {"outputPath": output_path, "allowLoss": allow_loss, "ascii": ascii, "overwrite": overwrite, "unitScale": unit_scale})

    def import_stl(self, *, path: str, name: str | None = None, unit_scale: float | None = None) -> Any:
        """Import a Binary or ASCII .stl file (auto-detected) with spatial vertex welding into a clean manifold mesh object.

        path: Path to an .stl file on disk.
        name: Optional custom object name.
        unit_scale: Input scale multiplier to meters (0.001 = mm to meters; default 0.001).
        """
        return self._run('import_stl', {"path": path, "name": name, "unitScale": unit_scale})

    def scene_print_prep_check(self, *, build_volume_mm: Vector | None = None, infill_fraction: float | None = None) -> Any:
        """One-click 3D-Printing Readiness Validator: checks every visible mesh for watertightness, non-manifold/open boundary edges, build-plate fit in mm, exact volume in cm³, and estimated PLA filament weight in grams.

        build_volume_mm: Printer build volume [X, Y, Z] in millimeters (default [256, 256, 256]).
        infill_fraction: Infill fraction in [0, 1] for filament mass estimate (default 0.20).
        """
        return self._run('scene_print_prep_check', {"buildVolumeMM": build_volume_mm, "infillFraction": infill_fraction})

    def configure_atmosphere(self, *, fog_base_height: float | None = None, fog_color: Vector | None = None, fog_density: float | None = None, fog_height_falloff: float | None = None, fog_max_opacity: float | None = None, fog_start_distance: float | None = None, preset: Literal["clear", "goldenMist", "blueHourHaze", "alpineFog"] | None = None) -> Any:
        """Configure physically-based analytical exponential height fog and atmospheric haze shared identically across both Real-Time Metal and Hardware Metal Path Tracer 2.0.

        fog_base_height: World-space Y altitude in meters of peak mist density (default 0.0).
        fog_color: Linear RGB in-scattering haze color [r, g, b].
        fog_density: Linear volumetric extinction density in m⁻¹ (0 disables fog; typical 0.01..0.15).
        fog_height_falloff: Vertical exponential falloff rate in m⁻¹ (higher hugs ground/water; default 0.30).
        fog_max_opacity: Upper cap on fog opacity in [0, 1] (default 0.88).
        fog_start_distance: Camera distance in meters before fog begins accumulating (default 0.5).
        preset: Optional one-click atmospheric fog preset.
        """
        return self._run('configure_atmosphere', {"fogBaseHeight": fog_base_height, "fogColor": fog_color, "fogDensity": fog_density, "fogHeightFalloff": fog_height_falloff, "fogMaxOpacity": fog_max_opacity, "fogStartDistance": fog_start_distance, "preset": preset})

    def object_add_gemstone(self, *, crown_height: float | None = None, cut: Literal["brilliant", "emerald"] | None = None, facets: int | None = None, material: str | None = None, name: str | None = None, pavilion_depth: float | None = None, radius: float | None = None, rest_on_y_0: bool | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight, razor-faceted Round Brilliant Diamond or Emerald Step-Cut Gemstone engineered for physical dielectric Path Tracing (IOR 1.77–2.42).

        crown_height: Crown height above girdle in meters (default 0.16).
        cut: Gemstone cut style.
        facets: Radial facet count for brilliant cut (8..32, default 16).
        material: Optional material name or UUID.
        name: Optional object name.
        pavilion_depth: Pavilion depth below girdle in meters (default 0.36).
        radius: Girdle radius in meters (default 0.4).
        rest_on_y_0: Shift gemstone vertically so culet/base rests on Y = 0 (default false).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        """
        return self._run('object_add_gemstone', {"crownHeight": crown_height, "cut": cut, "facets": facets, "material": material, "name": name, "pavilionDepth": pavilion_depth, "radius": radius, "restOnY0": rest_on_y_0, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def object_add_archway(self, *, arch_thickness: float | None = None, depth: float | None = None, height: float | None = None, material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, span: float | None = None, style: Literal["semicircular", "gothic"] | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight classical semicircular or pointed Gothic stone archway resting cleanly on Y = 0.

        arch_thickness: Masonry ring/pier width in meters (default 0.42).
        depth: Arch depth/thickness along Z in meters (default 0.65).
        height: Total archway height in meters (default 3.2).
        material: Optional material name or UUID.
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Arch curve segments (6..64, default 20).
        span: Inner arch clear span width in meters (default 2.4).
        style: Archway architectural style.
        translation: World translation [x, y, z].
        """
        return self._run('object_add_archway', {"archThickness": arch_thickness, "depth": depth, "height": height, "material": material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "span": span, "style": style, "translation": translation})

    def object_add_geodesic_dome(self, *, hemisphere: bool | None = None, material: str | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, subdivisions: int | None = None, translation: Vector | None = None, wall_thickness: float | None = None) -> Any:
        """Add a watertight icosahedral Geodesic Sphere or thin-walled crystal Geodesic Hemisphere Cloche Dome resting on Y = 0.

        hemisphere: True for thin-walled hemisphere dome on Y = 0; false for full geodesic sphere (default true).
        material: Optional material name or UUID.
        name: Optional object name.
        radius: Outer dome radius in meters (default 1.2).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        subdivisions: Icosahedral subdivision frequency (0..3, default 2).
        translation: World translation [x, y, z].
        wall_thickness: Glass shell wall thickness in meters when hemisphere=true (default 0.035).
        """
        return self._run('object_add_geodesic_dome', {"hemisphere": hemisphere, "material": material, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "subdivisions": subdivisions, "translation": translation, "wallThickness": wall_thickness})

    def object_add_arched_bridge(self, *, arch_rise: float | None = None, deck_thickness: float | None = None, material: str | None = None, name: str | None = None, parapet_height: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, span: float | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight Venetian arched stone footbridge with curved deck arch, open canal soffit, and twin stone parapets resting on Y = 0.

        arch_rise: Arch rise height at mid-span in meters (default 1.45).
        deck_thickness: Structural stone arch deck thickness in meters (default 0.34).
        material: Optional material name or UUID.
        name: Optional object name.
        parapet_height: Side stone parapet wall height in meters (default 0.68).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Arch curve segments (8..64, default 24).
        span: Total bridge span along X in meters (default 6.2).
        translation: World translation [x, y, z].
        width: Walkway width along Z in meters (default 2.2).
        """
        return self._run('object_add_arched_bridge', {"archRise": arch_rise, "deckThickness": deck_thickness, "material": material, "name": name, "parapetHeight": parapet_height, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "span": span, "translation": translation, "width": width})

    def object_add_boat_hull(self, *, beam: float | None = None, height: float | None = None, length: float | None = None, material: str | None = None, name: str | None = None, prow_curve: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight, smooth-shaded double-ended Venetian Gondola boat hull with gracefully swept prow and stern sheer.

        beam: Maximum beam width along X in meters (default 0.88).
        height: Midship hull depth in meters (default 0.44).
        length: Hull length along Z in meters (default 3.8).
        material: Optional material name or UUID.
        name: Optional object name.
        prow_curve: Upward sheer curve lift at prow and stern in meters (default 0.52).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Longitudinal loft stations (8..48, default 20).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_boat_hull', {"beam": beam, "height": height, "length": length, "material": material, "name": name, "prowCurve": prow_curve, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "translation": translation})

    def object_add_lantern_post(self, *, arm_reach: float | None = None, base_radius: float | None = None, glass_material: str | None = None, height: float | None = None, iron_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight ornate Venetian canal streetlamp post resting on Y = 0 with two material slots (slot 0 = wrought iron shaft/arm/cap, slot 1 = glowing hexagonal lantern glass).

        arm_reach: Horizontal bracket arm overhang along +X in meters (default 0.42).
        base_radius: Octagonal base pedestal radius in meters (default 0.18).
        glass_material: Optional material name or UUID for slot 1 (glowing lantern glass).
        height: Total lamppost height in meters (default 3.2).
        iron_material: Optional material name or UUID for slot 0 (wrought iron).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        """
        return self._run('object_add_lantern_post', {"armReach": arm_reach, "baseRadius": base_radius, "glassMaterial": glass_material, "height": height, "ironMaterial": iron_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def object_add_wine_glass(self, *, bowl_radius: float | None = None, foot_radius: float | None = None, height: float | None = None, material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, stem_height: float | None = None, translation: Vector | None = None, wall_thickness: float | None = None) -> Any:
        """Add a watertight thin-walled crystal wine goblet resting on Y = 0 with hollow interior bowl engineered for physical dielectric Path Tracing.

        bowl_radius: Outer bowl radius in meters (default 0.048).
        foot_radius: Base foot radius in meters (default 0.042).
        height: Total glass height in meters (default 0.24).
        material: Optional material name or UUID.
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Radial revolution segments (16..64, default 32).
        stem_height: Stem height in meters (default 0.105).
        translation: World translation [x, y, z].
        wall_thickness: Glass wall thickness in meters (default 0.0028).
        """
        return self._run('object_add_wine_glass', {"bowlRadius": bowl_radius, "footRadius": foot_radius, "height": height, "material": material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "stemHeight": stem_height, "translation": translation, "wallThickness": wall_thickness})

    def object_add_midcentury_chair(self, *, back_height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, seat_depth: float | None = None, seat_height: float | None = None, seat_width: float | None = None, translation: Vector | None = None, upholstery_material: str | None = None, wood_material: str | None = None) -> Any:
        """Add a watertight Mid-Century Modern lounge chair resting on Y = 0 with splayed tapered wood legs, sculpted armrests (slot 0), and contoured upholstery cushions (slot 1).

        back_height: Total backrest height in meters (default 0.84).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        seat_depth: Seat depth along Z in meters (default 0.68).
        seat_height: Seat height from floor in meters (default 0.42).
        seat_width: Seat width along X in meters (default 0.72).
        translation: World translation [x, y, z].
        upholstery_material: Optional material name or UUID for slot 1 (seat & back cushions).
        wood_material: Optional material name or UUID for slot 0 (wood frame & legs).
        """
        return self._run('object_add_midcentury_chair', {"backHeight": back_height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "seatDepth": seat_depth, "seatHeight": seat_height, "seatWidth": seat_width, "translation": translation, "upholsteryMaterial": upholstery_material, "woodMaterial": wood_material})

    def object_add_pendant_lamp(self, *, bulb_material: str | None = None, cord_length: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, shade_height: float | None = None, shade_material: str | None = None, shade_radius: float | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight designer spun-metal dome pendant light fixture with ceiling canopy, suspension rod, thin-walled dome shade (slot 0), and glowing Edison bulb (slot 1).

        bulb_material: Optional material name or UUID for slot 1 (glowing bulb).
        cord_length: Suspension rod length above shade in meters (default 0.95).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Radial revolution segments (16..64, default 32).
        shade_height: Dome shade height in meters (default 0.22).
        shade_material: Optional material name or UUID for slot 0 (metal shade & rod).
        shade_radius: Outer dome shade radius in meters (default 0.28).
        translation: World translation [x, y, z] of shade bottom rim.
        """
        return self._run('object_add_pendant_lamp', {"bulbMaterial": bulb_material, "cordLength": cord_length, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "shadeHeight": shade_height, "shadeMaterial": shade_material, "shadeRadius": shade_radius, "translation": translation})

    def scene_scatter_objects(self, *, source_object: str, center: Vector | None = None, count: int | None = None, max_scale: float | None = None, min_scale: float | None = None, radius: float | None = None, random_yaw: bool | None = None, seed: int | None = None, surface_object: str | None = None) -> Any:
        """Deterministically scatter linked instances of a source mesh object over a rectangular or circular footprint (or the top surface of a target surface object) in a single atomic undoable batch transaction.

        source_object: Name or UUID of the mesh object to instance.
        center: Scatter center [x, y, z] when surfaceObject is omitted (default [0, 0, 0]).
        count: Number of scattered instances (1..128, default 12).
        max_scale: Maximum uniform random scale (default 1.25).
        min_scale: Minimum uniform random scale (default 0.75).
        radius: Scatter radius in meters when surfaceObject is omitted (default 2.0).
        random_yaw: Randomize Y-axis rotation across [0..360°] (default true).
        seed: Deterministic PRNG seed (default 421).
        surface_object: Optional name or UUID of a surface object whose top bounds define the scatter region and resting Y height.
        """
        return self._run('scene_scatter_objects', {"sourceObject": source_object, "center": center, "count": count, "maxScale": max_scale, "minScale": min_scale, "radius": radius, "randomYaw": random_yaw, "seed": seed, "surfaceObject": surface_object})

    def scene_batch_material_replace(self, *, from_material: str, to_material: str) -> Any:
        """Atomically replace every material slot reference to `fromMaterial` with `toMaterial` across all mesh objects in the scene in one undoable batch transaction.

        from_material: Source material name or UUID to replace.
        to_material: Replacement material name or UUID.
        """
        return self._run('scene_batch_material_replace', {"fromMaterial": from_material, "toMaterial": to_material})

    def object_add_chess_piece(self, *, piece: Literal["king", "queen", "rook", "bishop", "knight", "pawn"], height: float | None = None, material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight, 3D-printable turned Staunton chess piece (king, queen, rook, bishop, knight, or pawn) resting cleanly on Y = 0.

        piece: Staunton piece kind.
        height: Optional piece height in meters (defaults to tournament Staunton proportions).
        material: Optional material name or UUID.
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Radial lathe segments (12..48, default 28).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_chess_piece', {"piece": piece, "height": height, "material": material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "translation": translation})

    def scene_add_chess_set(self, *, board_size: float | None = None, mid_game_pose: bool | None = None, style: Literal["classicMarbleWalnut", "luxuryGoldObsidian", "crystalIridescent"] | None = None) -> Any:
        """Add a complete inlaid 8×8 luxury chessboard and all 32 instanced Staunton chess pieces in a single atomic undoable transaction.

        board_size: Playing surface width in meters (default 0.56).
        mid_game_pose: True for dramatic mid-game center duel; false for opening rank setup (default true).
        style: Material theme for board and pieces.
        """
        return self._run('scene_add_chess_set', {"boardSize": board_size, "midGamePose": mid_game_pose, "style": style})

    def object_add_grand_piano(self, *, body_material: str | None = None, brass_material: str | None = None, keys_material: str | None = None, length: float | None = None, lid_angle_degrees: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight Steinway-style Concert Grand Piano resting on Y = 0 with S-curved bentwood rim, open angled lid, brass prop stick, cast-gold acoustic harp, 5-octave ivory/ebony keyboard, fluted legs with brass casters, and 3-pedal lyre (slot 0 = lacquer body, slot 1 = cast gold harp & brass, slot 2 = ivory keys).

        body_material: Optional material name or UUID for slot 0 (ebony lacquer body & sharp keys).
        brass_material: Optional material name or UUID for slot 1 (cast-gold harp, lid stick, pedals & casters).
        keys_material: Optional material name or UUID for slot 2 (ivory white natural keys).
        length: Grand piano rim length in meters (default 2.25).
        lid_angle_degrees: Open lid elevation angle in degrees [0..55] (default 36).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        width: Keyboard width in meters (default 1.52).
        """
        return self._run('object_add_grand_piano', {"bodyMaterial": body_material, "brassMaterial": brass_material, "keysMaterial": keys_material, "length": length, "lidAngleDegrees": lid_angle_degrees, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "width": width})

    def object_add_piano_bench(self, *, depth: float | None = None, height: float | None = None, leather_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, width: float | None = None, wood_material: str | None = None) -> Any:
        """Add a watertight tufted concert piano bench resting on Y = 0 with 4 tapered legs (slot 0 = wood frame, slot 1 = leather seat cushion).

        depth: Bench depth in meters (default 0.38).
        height: Seat height in meters (default 0.49).
        leather_material: Optional material name or UUID for slot 1 (tufted leather cushion).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        width: Bench width in meters (default 0.86).
        wood_material: Optional material name or UUID for slot 0 (wood frame & legs).
        """
        return self._run('object_add_piano_bench', {"depth": depth, "height": height, "leatherMaterial": leather_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "width": width, "woodMaterial": wood_material})

    def object_add_lighthouse(self, *, base_radius: float | None = None, beacon_material: str | None = None, height: float | None = None, name: str | None = None, red_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, stripes: int | None = None, top_radius: float | None = None, translation: Vector | None = None, white_material: str | None = None) -> Any:
        """Add a watertight striped coastal lighthouse tower resting on Y = 0 with cantilevered gallery deck, glowing Fresnel lantern room, and cupola spire (slot 0 = white masonry, slot 1 = crimson stripes & cupola, slot 2 = glowing beacon glass).

        base_radius: Tower base radius in meters (default 1.45).
        beacon_material: Optional material for slot 2 (glowing Fresnel beacon).
        height: Total lighthouse height in meters (default 9.5).
        name: Optional object name.
        red_material: Optional material for slot 1 (crimson stripes & cupola).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Radial segments (12..48, default 28).
        stripes: Number of alternating masonry stripes (2..9, default 5).
        top_radius: Tower neck radius under gallery in meters (default 0.88).
        translation: World translation [x, y, z].
        white_material: Optional material for slot 0 (white masonry).
        """
        return self._run('object_add_lighthouse', {"baseRadius": base_radius, "beaconMaterial": beacon_material, "height": height, "name": name, "redMaterial": red_material, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "stripes": stripes, "topRadius": top_radius, "translation": translation, "whiteMaterial": white_material})

    def object_add_cliff_island(self, *, height: float | None = None, material: str | None = None, name: str | None = None, plateau_radius: float | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, seed: int | None = None, segments: int | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight rugged basalt coastal sea-cliff island with a flat lighthouse summit plateau at Y = height and base at Y = 0.

        height: Cliff plateau height in meters (default 3.2).
        material: Optional material name or UUID.
        name: Optional object name.
        plateau_radius: Flat summit plateau radius in meters (default 2.6).
        radius: Seafloor base radius in meters (default 6.5).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        seed: Deterministic noise seed (default 421).
        segments: Radial cliff segments (12..64, default 36).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_cliff_island', {"height": height, "material": material, "name": name, "plateauRadius": plateau_radius, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "seed": seed, "segments": segments, "translation": translation})

    def object_add_fountain(self, *, basin_radius: float | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, stone_material: str | None = None, tiers: int | None = None, translation: Vector | None = None, water_material: str | None = None) -> Any:
        """Add a watertight 2-slot Classical Tiered Courtyard Fountain resting on Y = 0 (slot 0 = carved stone basin, baluster stem, tiered bowls & finial; slot 1 = still water pools & rising plume).

        basin_radius: Lower stone basin radius in meters (default 1.65).
        height: Total stone fountain height in meters (default 2.35).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Radial segments (12..64, default 36).
        stone_material: Optional material for slot 0 (carved marble/stone).
        tiers: Number of upper water bowl tiers (1..3, default 2).
        translation: World translation [x, y, z].
        water_material: Optional material for slot 1 (reflective/refractive water).
        """
        return self._run('object_add_fountain', {"basinRadius": basin_radius, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "stoneMaterial": stone_material, "tiers": tiers, "translation": translation, "waterMaterial": water_material})

    def object_add_planter(self, *, height: float | None = None, name: str | None = None, pot_material: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, soil_material: str | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 2-slot Neoclassical Botanical Planter Urn resting on Y = 0 (slot 0 = sculpted vessel & rolled lip; slot 1 = rich potting soil mound).

        height: Planter height in meters (default 0.78).
        name: Optional object name.
        pot_material: Optional material for slot 0 (terracotta/marble/stone urn).
        radius: Outer rim radius in meters (default 0.52).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Radial segments (12..64, default 32).
        soil_material: Optional material for slot 1 (potting soil).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_planter', {"height": height, "name": name, "potMaterial": pot_material, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "soilMaterial": soil_material, "translation": translation})

    def object_add_pagoda_roof(self, *, depth: float | None = None, eave_flare: float | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, soffit_material: str | None = None, tile_material: str | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight 2-slot curved swept-eave Japanese Pagoda Roof (`Irimoya` upturned corners + ridge beam & finials) resting on Y = 0 (slot 0 = roof tiles & ridge, slot 1 = timber soffit underside).

        depth: Roof eave depth along Z in meters (default 4.6).
        eave_flare: Corner upward sweep strength [0..0.85] (default 0.34).
        height: Roof slope rise in meters (default 1.45).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Grid subdivision per axis (4..24, default 12).
        soffit_material: Optional material for slot 1 (cedar timber underside).
        tile_material: Optional material for slot 0 (slate/ceramic roof tiles).
        translation: World translation [x, y, z].
        width: Roof eave width along X in meters (default 4.6).
        """
        return self._run('object_add_pagoda_roof', {"depth": depth, "eaveFlare": eave_flare, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "soffitMaterial": soffit_material, "tileMaterial": tile_material, "translation": translation, "width": width})

    def object_add_torii_gate(self, *, cap_material: str | None = None, height: float | None = None, name: str | None = None, pillar_radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, span: float | None = None, translation: Vector | None = None, vermilion_material: str | None = None) -> Any:
        """Add a watertight 2-slot Traditional Japanese Shinto Torii Gate resting on Y = 0 with inward-leaning pillars, curved upturned kasagi lintel, tie-beam, plaque & granite bases (slot 0 = vermilion lacquer, slot 1 = obsidian cap & granite bases).

        cap_material: Optional material for slot 1 (black kasagi cap, plaque & stone bases).
        height: Total gate height in meters (default 4.2).
        name: Optional object name.
        pillar_radius: Main pillar radius in meters (default 0.18).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Pillar radial segments (10..36, default 20).
        span: Center-to-center pillar span in meters (default 3.2).
        translation: World translation [x, y, z].
        vermilion_material: Optional material for slot 0 (vermilion lacquer pillars & beams).
        """
        return self._run('object_add_torii_gate', {"capMaterial": cap_material, "height": height, "name": name, "pillarRadius": pillar_radius, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "span": span, "translation": translation, "vermilionMaterial": vermilion_material})

    def object_add_ceramic_teapot(self, *, body_material: str | None = None, body_radius: float | None = None, height: float | None = None, lid_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 2-slot Artisanal Ceramic / Jade Teapot resting on Y = 0 with bulbous body, S-curved spout, arched handle (slot 0), and domed lid with pearl finial knob (slot 1).

        body_material: Optional material for slot 0 (vessel body, spout & handle).
        body_radius: Teapot belly radius in meters (default 0.52).
        height: Teapot vessel height in meters (default 0.72).
        lid_material: Optional material for slot 1 (domed lid & finial knob).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Radial segments (14..64, default 36).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_ceramic_teapot', {"bodyMaterial": body_material, "bodyRadius": body_radius, "height": height, "lidMaterial": lid_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "translation": translation})

    def object_add_pillar_candle(self, *, flame_material: str | None = None, height: float | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, translation: Vector | None = None, wax_material: str | None = None, wick_material: str | None = None) -> Any:
        """Add a watertight 3-slot Sculpted Melted-Top Pillar Candle resting on Y = 0 (slot 0 = beeswax body, slot 1 = braided wick, slot 2 = teardrop glowing candle flame).

        flame_material: Optional material for slot 2 (emissive teardrop flame).
        height: Wax pillar height in meters (default 0.52).
        name: Optional object name.
        radius: Wax pillar radius in meters (default 0.16).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Radial segments (12..48, default 28).
        translation: World translation [x, y, z].
        wax_material: Optional material for slot 0 (subsurface-scattering beeswax).
        wick_material: Optional material for slot 1 (braided cotton wick).
        """
        return self._run('object_add_pillar_candle', {"flameMaterial": flame_material, "height": height, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "translation": translation, "waxMaterial": wax_material, "wickMaterial": wick_material})

    def object_add_concept_supercar(self, *, body_material: str | None = None, carbon_material: str | None = None, glass_material: str | None = None, height: float | None = None, led_material: str | None = None, length: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight 4-slot Concept Electric Hypercar Coupe body aligned along +Z (slot 0 = clearcoat bodywork & GT wing, slot 1 = panoramic cockpit glass canopy, slot 2 = emissive front & rear LED lightbar blades, slot 3 = carbon-fiber aero splitter, skirts & diffuser).

        body_material: Optional material for slot 0 (metallic clearcoat car paint).
        carbon_material: Optional material for slot 3 (carbon-fiber aero trim).
        glass_material: Optional material for slot 1 (tinted panoramic glass canopy).
        height: Overall roofline height in meters (default 1.16).
        led_material: Optional material for slot 2 (emissive LED signature lightbars).
        length: Overall vehicle length along Z in meters (default 4.65).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Longitudinal loft stations (14..40, default 26).
        translation: World translation [x, y, z].
        width: Overall vehicle width along X in meters (default 2.04).
        """
        return self._run('object_add_concept_supercar', {"bodyMaterial": body_material, "carbonMaterial": carbon_material, "glassMaterial": glass_material, "height": height, "ledMaterial": led_material, "length": length, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "translation": translation, "width": width})

    def object_add_alloy_wheel(self, *, brake_material: str | None = None, name: str | None = None, radius: float | None = None, rim_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, spokes: int | None = None, tire_material: str | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight 3-slot Forged Performance Alloy Wheel & Tire resting on Y = 0 with axle along X (slot 0 = performance rubber tire, slot 1 = forged split-spoke alloy rim & hub, slot 2 = ventilated brake rotor & caliper).

        brake_material: Optional material for slot 2 (brake rotor & painted caliper).
        name: Optional object name.
        radius: Outer tire radius in meters (default 0.36).
        rim_material: Optional material for slot 1 (forged brushed alloy rim).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Radial segments (16..48, default 32).
        spokes: Number of forged split-spoke pairs (5..12, default 5).
        tire_material: Optional material for slot 0 (radial rubber tire).
        translation: World translation [x, y, z].
        width: Tire tread width along X in meters (default 0.28).
        """
        return self._run('object_add_alloy_wheel', {"brakeMaterial": brake_material, "name": name, "radius": radius, "rimMaterial": rim_material, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "spokes": spokes, "tireMaterial": tire_material, "translation": translation, "width": width})

    def object_add_castle_tower(self, *, has_spire_roof: bool | None = None, height: float | None = None, merlons: int | None = None, name: str | None = None, radius: float | None = None, roof_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, stone_material: str | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 2-slot Medieval Cylindrical Castle Keep / Turret Tower resting on Y = 0 (slot 0 = battered masonry shaft, corbel collar & crenelated merlons; slot 1 = steep conical slate roof & finial).

        has_spire_roof: Include conical slate spire roof & finial (default true).
        height: Stone masonry height in meters (default 8.4).
        merlons: Number of crenelated merlon battlements (6..20, default 10).
        name: Optional object name.
        radius: Tower shaft radius in meters (default 2.1).
        roof_material: Optional material for slot 1 (conical slate roof).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Radial segments (14..48, default 28).
        stone_material: Optional material for slot 0 (ashlar stone masonry).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_castle_tower', {"hasSpireRoof": has_spire_roof, "height": height, "merlons": merlons, "name": name, "radius": radius, "roofMaterial": roof_material, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "stoneMaterial": stone_material, "translation": translation})

    def object_add_battlement_wall(self, *, height: float | None = None, length: float | None = None, material: str | None = None, merlons: int | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, thickness: float | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight Crenelated Stone Castle Curtain Wall Segment resting on Y = 0 aligned along X with battered foundation plinth, corbel cornice, and dual rows of merlons.

        height: Wall height in meters (default 4.6).
        length: Wall span along X in meters (default 7.5).
        material: Optional material name or UUID.
        merlons: Number of merlon pairs along the parapet (2..18, default 6).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        thickness: Wall thickness along Z in meters (default 1.15).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_battlement_wall', {"height": height, "length": length, "material": material, "merlons": merlons, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "thickness": thickness, "translation": translation})

    def object_add_vintage_camera(self, *, depth: float | None = None, glass_material: str | None = None, grip_material: str | None = None, height: float | None = None, metal_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight 3-slot Leica-style Classic Rangefinder Camera Body resting on Y = 0 facing +Z (slot 0 = machined titanium/chrome top & base plates, dials & lens mount; slot 1 = textured vulcanite/carbon-fiber body grip; slot 2 = optical viewfinder glass windows).

        depth: Camera body depth along Z in meters (default 0.36).
        glass_material: Optional material for slot 2 (viewfinder optical glass).
        grip_material: Optional material for slot 1 (vulcanite/carbon-fiber chassis wrap).
        height: Camera body height along Y in meters (default 0.80).
        metal_material: Optional material for slot 0 (satin titanium/chrome plates & dials).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Radial segments (12..40, default 24).
        translation: World translation [x, y, z].
        width: Camera body width along X in meters (default 1.42).
        """
        return self._run('object_add_vintage_camera', {"depth": depth, "glassMaterial": glass_material, "gripMaterial": grip_material, "height": height, "metalMaterial": metal_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "translation": translation, "width": width})

    def object_add_camera_lens(self, *, barrel_material: str | None = None, glass_material: str | None = None, length: float | None = None, name: str | None = None, radius: float | None = None, ring_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Multi-Ring Prime Cinema Camera Lens Barrel resting vertically on Y = 0 (rotate X +90° to mount horizontally onto a camera facing +Z; slot 0 = anodized black barrel & focus rings; slot 1 = machined chrome/brass bayonet & accent collar; slot 2 = curved multi-coated front optical glass element).

        barrel_material: Optional material for slot 0 (anodized black optical barrel).
        glass_material: Optional material for slot 2 (iridescent coated optical front element).
        length: Lens barrel length along Y in meters (default 0.64).
        name: Optional object name.
        radius: Lens barrel radius in meters (default 0.28).
        ring_material: Optional material for slot 1 (chrome/brass bayonet & accent collar).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Radial segments (16..64, default 36).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_camera_lens', {"barrelMaterial": barrel_material, "glassMaterial": glass_material, "length": length, "name": name, "radius": radius, "ringMaterial": ring_material, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "translation": translation})

    def object_add_violin(self, *, accent_material: str | None = None, body_depth: float | None = None, ebony_material: str | None = None, length: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, translation: Vector | None = None, width: float | None = None, wood_material: str | None = None) -> Any:
        """Add a watertight 3-slot Stradivarius-style Classical Concert Violin standing upright on Y = 0 facing +Z (slot 0 = flamed amber arched soundbox, neck & spiral scroll; slot 1 = African ebony fingerboard, chinrest, tailpiece, pegs & F-holes; slot 2 = carved bridge, 4 taut metallic strings & fine-tuner bar).

        accent_material: Optional material for slot 2 (bridge, metallic strings & fine-tuner bar).
        body_depth: Arched soundbox depth along Z in meters (default 0.095).
        ebony_material: Optional material for slot 1 (ebony fingerboard, chinrest, pegs & F-holes).
        length: Total violin length along Y in meters (default 1.24).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Loft contour segments (16..48, default 36).
        translation: World translation [x, y, z].
        width: Lower bout width along X in meters (default 0.44).
        wood_material: Optional material for slot 0 (varnished flamed maple/spruce body & scroll).
        """
        return self._run('object_add_violin', {"accentMaterial": accent_material, "bodyDepth": body_depth, "ebonyMaterial": ebony_material, "length": length, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "translation": translation, "width": width, "woodMaterial": wood_material})

    def object_add_violin_bow(self, *, hair_material: str | None = None, length: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, translation: Vector | None = None, wood_material: str | None = None) -> Any:
        """Add a watertight 2-slot Pernambuco Concert Violin Bow resting along +Y (slot 0 = cambered wood stick, swan-head tip & frog; slot 1 = taut horsehair ribbon, silver thumb winding & pearl adjuster).

        hair_material: Optional material for slot 1 (white horsehair ribbon & silver hardware).
        length: Bow length along Y in meters (default 1.48).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Camber loft segments (10..32, default 18).
        translation: World translation [x, y, z].
        wood_material: Optional material for slot 0 (Pernambuco stick & frog).
        """
        return self._run('object_add_violin_bow', {"hairMaterial": hair_material, "length": length, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "translation": translation, "woodMaterial": wood_material})

    def object_add_sailing_yacht(self, *, beam: float | None = None, hull_material: str | None = None, length: float | None = None, mast_height: float | None = None, mast_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, sail_material: str | None = None, scale: Vector | None = None, segments: int | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Luxury Sailing Yacht resting on waterline Y = 0 facing +Z (slot 0 = sculpted hull & cabin coachroof; slot 1 = carbon mast, boom, spreaders & rigging; slot 2 = billowing aerodynamic 3D mainsail & jib headsail).

        beam: Maximum hull beam along X in meters (default 2.05).
        hull_material: Optional material for slot 0 (hull & cabin coachroof).
        length: Hull overall length along Z in meters (default 7.4).
        mast_height: Mast height above deck in meters (default 8.2).
        mast_material: Optional material for slot 1 (carbon mast, boom & standing rigging).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        sail_material: Optional material for slot 2 (billowing 3D mainsail & jib).
        scale: Scale [x, y, z].
        segments: Hull longitudinal loft slices (12..40, default 24).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_sailing_yacht', {"beam": beam, "hullMaterial": hull_material, "length": length, "mastHeight": mast_height, "mastMaterial": mast_material, "name": name, "rotationDegrees": rotation_degrees, "sailMaterial": sail_material, "scale": scale, "segments": segments, "translation": translation})

    def object_add_harbor_pier(self, *, deck_height: float | None = None, iron_material: str | None = None, length: float | None = None, name: str | None = None, pilings: int | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, width: float | None = None, wood_material: str | None = None) -> Any:
        """Add a watertight 2-slot Weathered Timber Harbor Pier / Jetty resting on pilings with deck at Y = deckHeight (slot 0 = planked timber deck, stringer beams & pilings; slot 1 = cast-iron mooring bollards & piling caps).

        deck_height: Deck top elevation above waterline Y = 0 in meters (default 0.72).
        iron_material: Optional material for slot 1 (cast-iron bollards & cap rings).
        length: Pier length along Z in meters (default 8.0).
        name: Optional object name.
        pilings: Number of piling pairs along the pier (2..12, default 5).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        width: Pier width along X in meters (default 2.6).
        wood_material: Optional material for slot 0 (timber deck planks & pilings).
        """
        return self._run('object_add_harbor_pier', {"deckHeight": deck_height, "ironMaterial": iron_material, "length": length, "name": name, "pilings": pilings, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "width": width, "woodMaterial": wood_material})

    def scene_health_audit(self) -> Any:
        """Inspect the entire active scene in milliseconds for rendering, lighting, material, camera, scale, and geometry health issues, returning actionable recommendations for AI agents and studio artists.

        """
        return self._run('scene_health_audit', {})

    def scene_auto_light(self, *, mood: Literal["dramaticNoir", "goldenCinema", "arcticAurora", "productStudio", "neonCyberpunk"] | None = None, replace_existing_lights: bool | None = None) -> Any:
        """One-click bounds-calibrated 3-point cinema lighting director: measures visible scene bounds and atomically places mathematically scaled Key, Rim, and Fill Rect Area Lights + matching HDRI dome & AgX/Anamorphic Post-FX.

        mood: Cinema lighting mood preset (default 'dramaticNoir').
        replace_existing_lights: Remove existing scene lights before adding the calibrated 3-point rig (default false).
        """
        return self._run('scene_auto_light', {"mood": mood, "replaceExistingLights": replace_existing_lights})

    def object_add_art_deco_skyscraper(self, *, depth: float | None = None, height: float | None = None, masonry_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, spire_material: str | None = None, tiers: int | None = None, translation: Vector | None = None, width: float | None = None, window_material: str | None = None) -> Any:
        """Add a watertight 3-slot Stepped Art-Deco Skyscraper resting on Y = 0 (slot 0 = stepped limestone/granite tiers & corner piers; slot 1 = glowing vertical Art-Deco window strips; slot 2 = brushed chrome/gold sunburst crown & soaring needle spire).

        depth: Base podium depth along Z in meters (default 4.6).
        height: Total skyscraper height to spire tip in meters (default 18.0).
        masonry_material: Optional material for slot 0 (stone/granite facade).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        spire_material: Optional material for slot 2 (chrome/gold sunburst crown & needle spire).
        tiers: Number of stepped Art-Deco setback tiers (2..6, default 4).
        translation: World translation [x, y, z].
        width: Base podium width along X in meters (default 4.6).
        window_material: Optional material for slot 1 (glowing Art-Deco window ribbons).
        """
        return self._run('object_add_art_deco_skyscraper', {"depth": depth, "height": height, "masonryMaterial": masonry_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "spireMaterial": spire_material, "tiers": tiers, "translation": translation, "width": width, "windowMaterial": window_material})

    def object_add_retro_rocket(self, *, glow_material: str | None = None, height: float | None = None, hull_material: str | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, translation: Vector | None = None, trim_material: str | None = None) -> Any:
        """Add a watertight 3-slot 1930s Art-Deco Chrome Streamliner Rocket Ship standing upright on 3 swept tail fins resting on Y = 0 (slot 0 = sculpted ogive fuselage & 3 swept delta fins; slot 1 = brass/crimson racing bands, nose spire, porthole bezel & nozzle bell; slot 2 = glowing porthole glass & plasma thruster core).

        glow_material: Optional material for slot 2 (illuminated portholes & plasma engine core).
        height: Total rocket height to nose spire tip in meters (default 6.2).
        hull_material: Optional material for slot 0 (chrome/titanium fuselage & swept fins).
        name: Optional object name.
        radius: Maximum fuselage radius in meters (default 0.92).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Radial segments (16..48, default 36).
        translation: World translation [x, y, z].
        trim_material: Optional material for slot 1 (crimson/brass bands, nose needle & landing pods).
        """
        return self._run('object_add_retro_rocket', {"glowMaterial": glow_material, "height": height, "hullMaterial": hull_material, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "translation": translation, "trimMaterial": trim_material})

    def object_add_steam_locomotive(self, *, brass_material: str | None = None, height: float | None = None, iron_material: str | None = None, lamp_material: str | None = None, length: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight 3-slot 19th-Century 4-6-0 Express Steam Locomotive resting on rail top Y = 0 facing +Z (slot 0 = iron boiler, chimney stack, cab & cowcatcher; slot 1 = brass bands, steam domes, coupling rods & 10 wheels; slot 2 = glowing golden headlamp & firebox cab windows).

        brass_material: Optional material for slot 1 (brass domes, boiler bands & driving wheels).
        height: Height to chimney lip in meters (default 3.75).
        iron_material: Optional material for slot 0 (midnight iron boiler & cab).
        lamp_material: Optional material for slot 2 (blazing headlamp & firebox windows).
        length: Locomotive length along Z in meters (default 9.2).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Boiler radial segments (16..40, default 28).
        translation: World translation [x, y, z].
        width: Locomotive width along X in meters (default 2.45).
        """
        return self._run('object_add_steam_locomotive', {"brassMaterial": brass_material, "height": height, "ironMaterial": iron_material, "lampMaterial": lamp_material, "length": length, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "translation": translation, "width": width})

    def object_add_stone_viaduct(self, *, arches: int | None = None, height: float | None = None, name: str | None = None, rail_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, span: float | None = None, stone_material: str | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight 2-slot Multi-Arch Alpine Stone Railway Viaduct resting on Y = 0 aligned along X (slot 0 = battered masonry piers, semicircular arches & parapet; slot 1 = twin steel railway rails & timber sleepers atop Y = height).

        arches: Number of semicircular stone arches (1..12, default 5).
        height: Deck rail elevation above Y = 0 in meters (default 9.5).
        name: Optional object name.
        rail_material: Optional material for slot 1 (steel railway tracks & sleepers).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Arch ring segments per bay (8..28, default 18).
        span: Total viaduct span along X in meters (default 30.0).
        stone_material: Optional material for slot 0 (ashlar stone masonry piers & arches).
        translation: World translation [x, y, z].
        width: Viaduct width along Z in meters (default 3.8).
        """
        return self._run('object_add_stone_viaduct', {"arches": arches, "height": height, "name": name, "railMaterial": rail_material, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "span": span, "stoneMaterial": stone_material, "translation": translation, "width": width})

    def object_add_pyramid(self, *, base_width: float | None = None, gold_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, steps: int | None = None, stone_material: str | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 2-slot Monumental Stepped Pyramid resting on Y = 0 (slot 0 = terraced limestone masonry courses & front ceremonial stairway; slot 1 = gleaming 24k gold pyramidion capstone & gilded sanctuary lintel).

        base_width: Base square width in meters (default 14.0).
        gold_material: Optional material for slot 1 (24k gold pyramidion capstone & portal lintel).
        height: Total pyramid height to apex in meters (default 10.5).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        steps: Number of terraced limestone courses (3..16, default 7).
        stone_material: Optional material for slot 0 (terraced limestone masonry).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_pyramid', {"baseWidth": base_width, "goldMaterial": gold_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "steps": steps, "stoneMaterial": stone_material, "translation": translation})

    def object_add_obelisk(self, *, base_width: float | None = None, gold_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, stone_material: str | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 2-slot Classical Egyptian / Roman Monolithic Tapered Obelisk resting on Y = 0 (slot 0 = stepped granite pedestal & tapered monolithic shaft; slot 1 = 24k gold pyramidion apex cap & gilded relief collar).

        base_width: Pedestal base width in meters (default 1.15).
        gold_material: Optional material for slot 1 (24k gold pyramidion apex & trim).
        height: Total obelisk height to gold apex in meters (default 7.8).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        stone_material: Optional material for slot 0 (granite pedestal & shaft).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_obelisk', {"baseWidth": base_width, "goldMaterial": gold_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "stoneMaterial": stone_material, "translation": translation})

    def object_add_hot_air_balloon(self, *, basket_material: str | None = None, envelope_radius: float | None = None, flame_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, silk_material: str | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Montgolfier / Cappadocia Grand Hot-Air Balloon resting on gondola base Y = 0 (slot 0 = 16-gore scalloped silk envelope engineered for backlit SSS; slot 1 = woven wicker basket, cables, burner ring & equatorial trim band; slot 2 = blazing propane burner flame).

        basket_material: Optional material for slot 1 (wicker basket, cables & equatorial trim).
        envelope_radius: Maximum balloon envelope radius in meters (default 2.4).
        flame_material: Optional material for slot 2 (blazing propane burner jet).
        height: Total height from gondola base to crown in meters (default 7.4).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Azimuthal segments (24..64, default 48).
        silk_material: Optional material for slot 0 (scalloped SSS silk envelope).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_hot_air_balloon', {"basketMaterial": basket_material, "envelopeRadius": envelope_radius, "flameMaterial": flame_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "silkMaterial": silk_material, "translation": translation})

    def object_add_chandelier(self, *, arms: int | None = None, brass_material: str | None = None, crystal_material: str | None = None, flame_material: str | None = None, height: float | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Versailles Grand Ballroom Crystal & Brass Chandelier with finial at Y = 0 and ceiling canopy at Y = height (slot 0 = gilt-brass baluster column & curved candle arms; slot 1 = faceted crystal prism drops & finial; slot 2 = warm taper candle flames).

        arms: Number of curved brass candle arms (4..16, default 8).
        brass_material: Optional material for slot 0 (gilt-brass column & arms).
        crystal_material: Optional material for slot 1 (spectral-dispersion crystal drops).
        flame_material: Optional material for slot 2 (warm glowing candle flames).
        height: Total drop height in meters (default 1.65).
        name: Optional object name.
        radius: Outer candle-arm radius in meters (default 1.15).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Radial segments (12..32, default 20).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_chandelier', {"arms": arms, "brassMaterial": brass_material, "crystalMaterial": crystal_material, "flameMaterial": flame_material, "height": height, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "translation": translation})

    def object_add_bookshelf(self, *, book_material: str | None = None, brass_material: str | None = None, depth: float | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, tiers: int | None = None, translation: Vector | None = None, width: float | None = None, wood_material: str | None = None) -> Any:
        """Add a watertight 3-slot Versailles / Victorian Grand Library Bookshelf resting on Y = 0, facing +Z (slot 0 = carved walnut cabinet frame, fluted pilasters, plinth, shelves & overhanging crown cornice; slot 1 = varied leather-bound book volumes; slot 2 = gilded brass rolling library ladder, rail & bookends).

        book_material: Optional material for slot 1 (leather-bound book volumes).
        brass_material: Optional material for slot 2 (rolling brass ladder, rail & bookends).
        depth: Cabinet depth along Z in meters (default 0.54).
        height: Total height to cornice top in meters (default 3.2).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        tiers: Number of book shelf tiers (3..8, default 5).
        translation: World translation [x, y, z].
        width: Bookshelf width along X in meters (default 2.6).
        wood_material: Optional material for slot 0 (carved walnut cabinet frame).
        """
        return self._run('object_add_bookshelf', {"bookMaterial": book_material, "brassMaterial": brass_material, "depth": depth, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "tiers": tiers, "translation": translation, "width": width, "woodMaterial": wood_material})

    def object_add_fireplace(self, *, depth: float | None = None, fire_material: str | None = None, height: float | None = None, iron_material: str | None = None, marble_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight 3-slot Carved Carrara Marble Palace Fireplace & Blazing Hearth resting on Y = 0, facing +Z (slot 0 = marble hearth slab, fluted Ionic jambs, keystone lintel, mantelshelf & overmantel frame; slot 1 = cast-iron fireback, forged grate, finial andirons & firewood logs; slot 2 = glowing ember bed & sculpted fire tongues).

        depth: Hearth & surround depth along Z in meters (default 0.72).
        fire_material: Optional material for slot 2 (blazing emissive embers & fire tongues).
        height: Total height including overmantel in meters (default 2.6).
        iron_material: Optional material for slot 1 (cast-iron firebox, grate, andirons & logs).
        marble_material: Optional material for slot 0 (sculpted marble surround & overmantel).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        width: Mantel surround width along X in meters (default 2.4).
        """
        return self._run('object_add_fireplace', {"depth": depth, "fireMaterial": fire_material, "height": height, "ironMaterial": iron_material, "marbleMaterial": marble_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "width": width})

    def object_add_submersible(self, *, hull_material: str | None = None, length: float | None = None, light_material: str | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, segments: int | None = None, translation: Vector | None = None, viewport_material: str | None = None) -> Any:
        """Add a watertight 3-slot Deep-Sea Research Submersible (Alvin / Nautilus style) resting on landing skids at Y = 0, facing +Z (slot 0 = riveted pressure-hull sphere, aft hydro nacelle, propeller, conning tower, diving planes, skids & articulated robotic claw arms; slot 1 = hemispherical acrylic viewport dome & flank portholes; slot 2 = dual bow halogen floodlights & warm cabin console glow).

        hull_material: Optional material for slot 0 (pressure hull, nacelle, skids & articulated claw arms).
        length: Total nose-to-propeller hull length in meters (default 4.2).
        light_material: Optional material for slot 2 (bow halogen searchlights & interior cabin glow).
        name: Optional object name.
        radius: Pressure-hull sphere radius in meters (default 1.15).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        segments: Radial segments (16..48, default 28).
        translation: World translation [x, y, z].
        viewport_material: Optional material for slot 1 (hemispherical acrylic viewport dome & porthole glass).
        """
        return self._run('object_add_submersible', {"hullMaterial": hull_material, "length": length, "lightMaterial": light_material, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "segments": segments, "translation": translation, "viewportMaterial": viewport_material})

    def object_add_coral_reef(self, *, coral_material: str | None = None, height: float | None = None, name: str | None = None, polyp_material: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, seed: int | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 2-slot Sculptural Staghorn Coral Reef & Bioluminescent Anemone Cluster resting on Y = 0 (slot 0 = porous reef mound & organically bifurcating staghorn coral branches; slot 1 = glowing bioluminescent sea-anemone & tube-coral polyps).

        coral_material: Optional material for slot 0 (calcareous reef rock & staghorn branches).
        height: Reef cluster crown height in meters (default 1.8).
        name: Optional object name.
        polyp_material: Optional material for slot 1 (bioluminescent sea-anemone polyps & tubes).
        radius: Reef cluster footprint radius in meters (default 1.6).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        seed: Deterministic procedural branching seed (default 421).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_coral_reef', {"coralMaterial": coral_material, "height": height, "name": name, "polypMaterial": polyp_material, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "seed": seed, "translation": translation})

    def object_add_katana(self, *, blade_length: float | None = None, blade_material: str | None = None, fittings_material: str | None = None, lacquer_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, stand_included: bool | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Master-Forged Japanese Katana resting on a two-tier lacquered Kake display stand at Y = 0 (slot 0 = curved shinogi-zukuri blade with razor kissaki tip engineered for V5.3 `damascusSteel`; slot 1 = gilt-bronze tsuba handguard, habaki collar & wrapped hilt fittings; slot 2 = glossy black-lacquered katana-kake stand & resting curved saya scabbard).

        blade_length: Blade length in meters (0.45..2.5, default 0.78).
        blade_material: Optional material for slot 0 (forged Damascus steel blade).
        fittings_material: Optional material for slot 1 (gilt-bronze tsuba, habaki & hilt fittings).
        lacquer_material: Optional material for slot 2 (lacquered katana-kake stand & saya scabbard).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        stand_included: Include the two-tier lacquered katana-kake display stand & resting saya scabbard (default true).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_katana', {"bladeLength": blade_length, "bladeMaterial": blade_material, "fittingsMaterial": fittings_material, "lacquerMaterial": lacquer_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "standIncluded": stand_included, "translation": translation})

    def object_add_antique_globe(self, *, brass_material: str | None = None, globe_material: str | None = None, height: float | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, wood_material: str | None = None) -> Any:
        """Add a watertight 3-slot Renaissance Brass Armillary & Library Terrestrial Globe resting on Y = 0 (slot 0 = turned walnut tripod pedestal, baluster column & horizontal zodiac horizon ring; slot 1 = graduated brass meridian arc, polar axis rod & compass medallion; slot 2 = 23.5° tilted terrestrial globe sphere).

        brass_material: Optional material for slot 1 (graduated brass meridian arc & polar hardware).
        globe_material: Optional material for slot 2 (23.5° tilted terrestrial globe sphere).
        height: Total stand + globe height in meters (default 1.15).
        name: Optional object name.
        radius: Globe sphere radius in meters (0.16..2.0, default 0.34).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        wood_material: Optional material for slot 0 (turned walnut pedestal & zodiac horizon ring).
        """
        return self._run('object_add_antique_globe', {"brassMaterial": brass_material, "globeMaterial": globe_material, "height": height, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "woodMaterial": wood_material})

    def render_turntable_mp4(self, *, output_path: str, elevation_degrees: float | None = None, fps: int | None = None, frames: int | None = None, height: int | None = None, spp: int | None = None, width: int | None = None) -> Any:
        """One-click hardware ray-traced 360° turntable MP4 export (zero keyframe setup required): automatically measures scene bounds, orbits a camera 360° around the hero, ray-traces every frame on Apple Silicon Metal with cached BLASes, and encodes an atomic H.264/HEVC MP4.

        output_path: Destination .mp4 file path.
        elevation_degrees: Camera elevation angle above scene horizon in degrees (default 18.0).
        fps: Frames per second (12..60, default 24).
        frames: Number of orbit frames around 360° (8..120, default 24).
        height: Video height in pixels (120..1080, default 360).
        spp: Path tracer samples per pixel per frame (2..64, default 12).
        width: Video width in pixels (160..1920, default 640).
        """
        return self._run('render_turntable_mp4', {"outputPath": output_path, "elevationDegrees": elevation_degrees, "fps": fps, "frames": frames, "height": height, "spp": spp, "width": width})

    def scene_palette_harmonize(self, *, palette: Literal["warmMuseum", "cyberpunkNeon", "nordicMinimal", "royalBaroque", "noirMonochrome"] | None = None, strength: float | None = None) -> Any:
        """One-click intelligent scene material palette & cinema color-grade harmonizer: atomically harmonizes scene material albedos, roughness coherence, and matching Cinema Color Look LUT in a single undoable transaction.

        palette: Target cinema palette harmony (default 'warmMuseum').
        strength: Blend strength toward target palette [0..1] (default 0.45).
        """
        return self._run('scene_palette_harmonize', {"palette": palette, "strength": strength})

    def object_add_satellite(self, *, body_length: float | None = None, foil_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, sensor_material: str | None = None, solar_material: str | None = None, translation: Vector | None = None, wing_span: float | None = None) -> Any:
        """Add a watertight 3-slot Deep-Space Telecommunications & Science Satellite with thruster base at Y = 0 (slot 0 = octagonal gold-Kapton MLI bus, parabolic high-gain dish & solar yokes; slot 1 = twin giant articulated photovoltaic solar array wings engineered for V5.4 `circuitTrace`; slot 2 = star-tracker optical lens, RF feed & telemetry beacon).

        body_length: Spacecraft bus height along Y in meters (0.8..8, default 1.9).
        foil_material: Optional material for slot 0 (gold Kapton MLI bus & parabolic dish).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        sensor_material: Optional material for slot 2 (star-tracker lens, RF emitter & ion glow).
        solar_material: Optional material for slot 1 (photovoltaic solar array wings).
        translation: World translation [x, y, z].
        wing_span: Total tip-to-tip solar array wingspan along X in meters (2.4..24, default 7.4).
        """
        return self._run('object_add_satellite', {"bodyLength": body_length, "foilMaterial": foil_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "sensorMaterial": sensor_material, "solarMaterial": solar_material, "translation": translation, "wingSpan": wing_span})

    def object_add_lunar_rover(self, *, chassis_material: str | None = None, length: float | None = None, light_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, wheel_material: str | None = None, width: float | None = None) -> Any:
        """Add a watertight 3-slot Apollo / Artemis Lunar Exploration Rover resting on 4 wide lunar wire-mesh wheels at Y = 0, facing +Z (slot 0 = tubular titanium chassis, twin crew seats, gold-foil battery bay, steering console & deployed umbrella high-gain dish; slot 1 = 4 wide lunar mesh wheels; slot 2 = twin LED floodlights, stereo nav-cam lenses & glowing telemetry console).

        chassis_material: Optional material for slot 0 (titanium chassis, seats, gold foil & high-gain dish).
        length: Rover chassis length along Z in meters (1.6..8, default 3.1).
        light_material: Optional material for slot 2 (forward LED floodlights & telemetry lenses).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        wheel_material: Optional material for slot 1 (4 wide lunar mesh wheels).
        width: Rover track width along X in meters (1.1..5, default 2.05).
        """
        return self._run('object_add_lunar_rover', {"chassisMaterial": chassis_material, "length": length, "lightMaterial": light_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "wheelMaterial": wheel_material, "width": width})

    def object_add_clock_tower(self, *, bronze_material: str | None = None, dial_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, stone_material: str | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight 3-slot Big Ben / Gothic Grand Clock Tower resting on Y = 0 (slot 0 = buttressed masonry shaft, clock gallery, belfry & pyramidal spire engineered for `brick`/`scales`; slot 1 = 4 gilded-bronze circular clock bezels, 12 hour markers, 10:10 clock hands & spire finial; slot 2 = 4 luminous backlit opal clock dials).

        bronze_material: Optional material for slot 1 (gilded clock bezels, hour markers, hands & finials).
        dial_material: Optional material for slot 2 (luminous backlit frosted-opal clock dials).
        height: Total tower height to spire finial in meters (6..60, default 22.0).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        stone_material: Optional material for slot 0 (stone masonry shaft & spire).
        translation: World translation [x, y, z].
        width: Tower shaft width along X and Z in meters (1.6..16, default 4.2).
        """
        return self._run('object_add_clock_tower', {"bronzeMaterial": bronze_material, "dialMaterial": dial_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "stoneMaterial": stone_material, "translation": translation, "width": width})

    def object_add_streetcar(self, *, body_material: str | None = None, glow_material: str | None = None, height: float | None = None, length: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, trim_material: str | None = None, width: float | None = None) -> Any:
        """Add a watertight 3-slot 1920s Heritage Electric Streetcar / Tram resting on steel rail wheels at Y = 0, facing +Z (slot 0 = painted lower body apron, clerestory roof, cowcatcher & bogie rail wheels; slot 1 = teak window mullions, brass grab rails & trolley pantograph pole; slot 2 = warm vintage Edison cabin windows & blazing cyclops headlamps).

        body_material: Optional material for slot 0 (painted steel apron, roof & wheels).
        glow_material: Optional material for slot 2 (warm Edison cabin windows & cyclops headlamps).
        height: Clerestory roof height in meters (2.2..6, default 3.25).
        length: Tram body length along Z in meters (3.5..18, default 7.6).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        trim_material: Optional material for slot 1 (teak mullions, brass rails & trolley pole).
        width: Tram width along X in meters (1.4..4.5, default 2.25).
        """
        return self._run('object_add_streetcar', {"bodyMaterial": body_material, "glowMaterial": glow_material, "height": height, "length": length, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "trimMaterial": trim_material, "width": width})

    def object_add_biplane(self, *, body_material: str | None = None, length: float | None = None, light_material: str | None = None, metal_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, wing_span: float | None = None) -> Any:
        """Add a watertight 3-slot 1920s Barnstormer / Aerobatic Biplane resting on landing wheels at Y = 0, facing +Z (slot 0 = sculpted tapered fuselage, twin stacked wings, tail fin & stabilizer; slot 1 = brushed-aluminum radial engine cowling, 7 radial cylinders, 2-blade propeller, interplane struts & tires; slot 2 = wingtip navigation beacons & cockpit gauge glow).

        body_material: Optional material for slot 0 (painted fuselage & twin biplane wings).
        length: Fuselage nose-to-tail length in meters (2..20, default 6.2).
        light_material: Optional material for slot 2 (wingtip navigation beacons & wing landing spotlight).
        metal_material: Optional material for slot 1 (brushed-aluminum radial cowling, propeller, struts & wheels).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        wing_span: Upper wingspan along X in meters (2.5..24, default 7.8).
        """
        return self._run('object_add_biplane', {"bodyMaterial": body_material, "length": length, "lightMaterial": light_material, "metalMaterial": metal_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "wingSpan": wing_span})

    def object_add_tiffany_lamp(self, *, bronze_material: str | None = None, bulb_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, shade_material: str | None = None, shade_radius: float | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Art-Nouveau Louis Comfort Tiffany Leaded Stained-Glass Table Lamp resting on Y = 0 (slot 0 = cast antique bronze lily-pad base, fluted stem, top crown finial & pull chains; slot 1 = scalloped domed stained-glass shade engineered for V5.2 `stainedGlass`; slot 2 = warm glowing Edison filament bulb core).

        bronze_material: Optional material for slot 0 (patinated bronze lily-pad base, stem & finial).
        bulb_material: Optional material for slot 2 (warm glowing Edison tungsten bulb).
        height: Total lamp height to crown finial in meters (0.28..4, default 0.68).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        shade_material: Optional material for slot 1 (leaded stained-glass dome shade).
        shade_radius: Stained-glass dome shade outer radius in meters (0.10..2, default 0.26).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_tiffany_lamp', {"bronzeMaterial": bronze_material, "bulbMaterial": bulb_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "shadeMaterial": shade_material, "shadeRadius": shade_radius, "translation": translation})

    def object_add_concert_harp(self, *, frame_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, soundboard_material: str | None = None, string_material: str | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight 3-slot Gilded Lyon & Healy Concert Grand Harp resting on lion-paw feet at Y = 0 (slot 0 = fluted classical pillar column, baroque scroll crown, S-curved harmonic neck arch, base pedestal & 7 pedals; slot 1 = tapered acoustic spruce soundboard body; slot 2 = 24 taut shimmering gold concert harp strings).

        frame_material: Optional material for slot 0 (gilded column, scroll crown, neck arch & pedestal).
        height: Total harp height to crown scroll in meters (0.8..5, default 1.88).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        soundboard_material: Optional material for slot 1 (tapered spruce soundboard resonator).
        string_material: Optional material for slot 2 (24 taut shimmering gold concert strings).
        translation: World translation [x, y, z].
        width: Harp front-to-back span along Z in meters (0.45..3, default 0.98).
        """
        return self._run('object_add_concert_harp', {"frameMaterial": frame_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "soundboardMaterial": soundboard_material, "stringMaterial": string_material, "translation": translation, "width": width})

    def object_add_observatory_dome(self, *, dome_material: str | None = None, height: float | None = None, masonry_material: str | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, telescope_material: str | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Grand Astronomical Observatory Rotunda & Split-Slit Telescope Dome resting on Y = 0, facing +Z (slot 0 = circular neoclassical masonry drum, pilasters, cornice & portico; slot 1 = ribbed copper/bronze hemispherical observatory dome & shutter track arch ribs; slot 2 = tilted brass equatorial refracting telescope emerging through the dome slit).

        dome_material: Optional material for slot 1 (ribbed copper/bronze observatory dome).
        height: Total observatory height to dome apex in meters (default 6.4).
        masonry_material: Optional material for slot 0 (neoclassical masonry drum & portico).
        name: Optional object name.
        radius: Rotunda drum radius in meters (1.2..14, default 3.2).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        telescope_material: Optional material for slot 2 (tilted brass equatorial refractor barrel).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_observatory_dome', {"domeMaterial": dome_material, "height": height, "masonryMaterial": masonry_material, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "telescopeMaterial": telescope_material, "translation": translation})

    def camera_create_orbit_ring(self, *, distance_scale: float | None = None, focal_length_mm: float | None = None, prefix: str | None = None) -> Any:
        """Atomically create a bounds-calibrated 5-angle studio camera rig (OrbitFront, OrbitThreeQuarter, OrbitProfile, OrbitRear, OrbitTop) aimed precisely at the visible scene center, activating the hero three-quarter camera.

        distance_scale: Distance multiplier relative to scene diagonal (0.6..4.0, default 1.45).
        focal_length_mm: Cinema lens focal length in millimeters (18..135, default 35.0).
        prefix: Optional camera name prefix (default 'Orbit').
        """
        return self._run('camera_create_orbit_ring', {"distanceScale": distance_scale, "focalLengthMM": focal_length_mm, "prefix": prefix})

    def scene_export_showcase_bundle(self, *, output_directory: str, allow_loss: Sequence[str] | None = None, bounces: int | None = None, bundle_name: str | None = None, height: int | None = None, spp: int | None = None, width: int | None = None) -> Any:
        """One-click client-ready showcase delivery bundle: atomically writes native .macpoly source, Apple Quick Look .usdz, Khronos .glb, Hardware Metal Path-Traced Beauty .png, and bundle-manifest.json with SHA-256 checksums into a target directory.

        output_directory: Destination directory path for the showcase bundle.
        allow_loss: Approved conversion losses. Review before passing all.
        bounces: Path tracer max ray bounces (2..12, default 6).
        bundle_name: Base filename stem (defaults to document name).
        height: Beauty PNG height in pixels (120..2048, default 600).
        spp: Path tracer samples per pixel (4..128, default 32).
        width: Beauty PNG width in pixels (160..2048, default 960).
        """
        return self._run('scene_export_showcase_bundle', {"outputDirectory": output_directory, "allowLoss": allow_loss, "bounces": bounces, "bundleName": bundle_name, "height": height, "spp": spp, "width": width})

    def object_add_airship(self, *, brass_material: str | None = None, envelope_material: str | None = None, glow_material: str | None = None, length: float | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Victorian Steampunk Dirigible Airship resting with gondola keel on Y = 0, nose facing +Z (slot 0 = fluted rigid envelope hull, 4 tail stabilizer fins & passenger gondola; slot 1 = brass nose cone, girth bands, cupola, diagonal suspension struts & twin rear engine nacelles with 4-blade brass propellers; slot 2 = glowing cabin portholes, bow searchlight & stern beacon).

        brass_material: Optional material for slot 1 (brass nose cone, rings, struts & propellers).
        envelope_material: Optional material for slot 0 (ribbed airship envelope, fins & gondola hull).
        glow_material: Optional material for slot 2 (glowing cabin portholes & searchlight).
        length: Total envelope length in meters (4..32, default 10.5).
        name: Optional object name.
        radius: Maximum envelope radius in meters (0.8..8, default 2.05).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        """
        return self._run('object_add_airship', {"brassMaterial": brass_material, "envelopeMaterial": envelope_material, "glowMaterial": glow_material, "length": length, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def object_add_galleon(self, *, gold_material: str | None = None, height: float | None = None, hull_material: str | None = None, length: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, sail_material: str | None = None, scale: Vector | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight 3-slot 3-Masted Renaissance Treasure Galleon resting on Y = 0, bow facing +Z (slot 0 = flared timber hull, tiered stern castle, bowsprit, 3 tapered masts, crow's nests & yardarms; slot 1 = 6 billowing curved square-rigged canvas sails & spritsail; slot 2 = gilded bow figurehead, stern gallery trim, captain's lantern & masthead pennants).

        gold_material: Optional material for slot 2 (gilded bow figurehead, stern gallery & captain's lantern).
        height: Mainmast total height in meters (4.5..26, default 9.5).
        hull_material: Optional material for slot 0 (flared timber hull, masts & yardarms).
        length: Hull length in meters (5..32, default 11.0).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        sail_material: Optional material for slot 1 (billowing curved canvas sails).
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        width: Hull beam width in meters (1.6..10, default 3.2).
        """
        return self._run('object_add_galleon', {"goldMaterial": gold_material, "height": height, "hullMaterial": hull_material, "length": length, "name": name, "rotationDegrees": rotation_degrees, "sailMaterial": sail_material, "scale": scale, "translation": translation, "width": width})

    def object_add_pipe_organ(self, *, case_material: str | None = None, depth: float | None = None, height: float | None = None, keys_material: str | None = None, name: str | None = None, pipe_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight 3-slot Grand Cathedral Pipe Organ resting on Y = 0, facing +Z (slot 0 = carved Gothic oak casework, twin flanking pedal pipe towers with pinnacle spires, central crowned prospect bay & organist bench; slot 1 = 35 graduated gleaming cylindrical organ pipes with conical feet across 5 symmetrical cathedral bays; slot 2 = 3-manual tiered ivory/ebony keyboards, draw-knob stop jambs, gilded finials & music desk).

        case_material: Optional material for slot 0 (carved Gothic organ casework & bench).
        depth: Organ case depth in meters (0.9..6, default 2.0).
        height: Total organ tower height in meters (3.2..22, default 7.2).
        keys_material: Optional material for slot 2 (3-manual keyboards, stop knobs & gilded finials).
        name: Optional object name.
        pipe_material: Optional material for slot 1 (35 graduated metal organ pipes).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        width: Total organ case width in meters (2.4..16, default 5.4).
        """
        return self._run('object_add_pipe_organ', {"caseMaterial": case_material, "depth": depth, "height": height, "keysMaterial": keys_material, "name": name, "pipeMaterial": pipe_material, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "width": width})

    def object_add_rose_window(self, *, depth: float | None = None, glass_material: str | None = None, gold_trim_material: str | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, stone_material: str | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Monumental Gothic Tracery Rose Window resting on Y = 0, facing +Z (slot 0 = deep molded ashlar stone wheel frame, concentric tracery rings & 12 radiating mullions; slot 1 = gilded inner filigree collar & 12 outer rosette medallions; slot 2 = watertight solid stained-glass disc that casts colored stained-glass caustic shadows in Path Tracer 2.0 when given a transmissive stainedGlass material).

        depth: Stone masonry frame depth in meters (0.12..2.5, default 0.42).
        glass_material: Optional material for slot 2 (stained-glass pane disc).
        gold_trim_material: Optional material for slot 1 (gilded collar & outer rosette medallions).
        name: Optional object name.
        radius: Outer wheel radius in meters (0.6..12, default 2.6).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        stone_material: Optional material for slot 0 (molded Gothic stone tracery & spokes).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_rose_window', {"depth": depth, "glassMaterial": glass_material, "goldTrimMaterial": gold_trim_material, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "stoneMaterial": stone_material, "translation": translation})

    def scene_auto_place_on_ground(self, *, ground_y: float | None = None, objects: Sequence[str] | None = None) -> Any:
        """Set mesh objects on the ground, so that nothing floats or sinks in. One undo step.

        ground_y: Height of the ground in meters (default 0).
        objects: Objects to set down. Without it, all mesh objects except flat ones.
        """
        return self._run('scene_auto_place_on_ground', {"groundY": ground_y, "objects": objects})

    def render_pathtraced_contact_sheet(self, *, bounces: int | None = None, height: int | None = None, include_base64_image: bool | None = None, output_path: str | None = None, spp: int | None = None, width: int | None = None) -> Any:
        """Render a 2×2 Hardware Metal Path-Traced 4-angle Studio Contact Sheet (Front, Three-Quarter, Profile, Elevated) composed into one crisp PNG, with optional file save and inline base64 preview.

        bounces: Path tracer max ray bounces (2..10, default 6).
        height: Total contact sheet height in pixels (240..2048, default 600).
        include_base64_image: Whether to attach inline base64 PNG image (default true).
        output_path: Optional destination PNG file path.
        spp: Path tracer samples per pixel per quadrant (4..64, default 16).
        width: Total contact sheet width in pixels (320..2048, default 800).
        """
        return self._run('render_pathtraced_contact_sheet', {"bounces": bounces, "height": height, "includeBase64Image": include_base64_image, "outputPath": output_path, "spp": spp, "width": width})

    def object_add_gazebo(self, *, height: float | None = None, iron_material: str | None = None, name: str | None = None, radius: float | None = None, roof_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, stone_material: str | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Belle-Époque / Alhambra Octagonal Pavilion Gazebo resting on Y = 0 (slot 0 = two-tier stepped octagonal stone dais, column plinths & 6 carved parapet balustrades with open ±Z entrances; slot 1 = 8 slender pavilion columns, octagonal frieze, arched scroll ribs & spire finial; slot 2 = curved ribbed cupola dome roof).

        height: Total height to cupola spire tip in meters (2.2..18, default 4.8).
        iron_material: Optional material for slot 1 (columns, scroll arches & finial).
        name: Optional object name.
        radius: Pavilion dais radius in meters (1.0..12, default 2.6).
        roof_material: Optional material for slot 2 (ribbed cupola dome roof).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        stone_material: Optional material for slot 0 (stepped marble dais & balustrades).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_gazebo', {"height": height, "ironMaterial": iron_material, "name": name, "radius": radius, "roofMaterial": roof_material, "rotationDegrees": rotation_degrees, "scale": scale, "stoneMaterial": stone_material, "translation": translation})

    def object_add_pagoda_bridge(self, *, arch_height: float | None = None, gold_material: str | None = None, lacquer_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, span: float | None = None, translation: Vector | None = None, width: float | None = None, wood_material: str | None = None) -> Any:
        """Add a watertight 3-slot Imperial Japanese Moon-Arch Timber Footbridge (Taiko-bashi) resting on Y = 0, spanning along X (slot 0 = curved planked wooden arch deck, underside stringers & bank abutments; slot 1 = sweeping lacquered curved handrails & 14 carved balustrade posts; slot 2 = 14 gilded bronze Giboshi onion finials & center crest medallions).

        arch_height: Moon-arch rise height in meters (0.35..8, default 1.45).
        gold_material: Optional material for slot 2 (gilded Giboshi onion finials & crest).
        lacquer_material: Optional material for slot 1 (curved lacquered handrails & posts).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        span: Total horizontal bridge span in meters (2.5..24, default 6.8).
        translation: World translation [x, y, z].
        width: Bridge deck width in meters (0.9..8, default 2.0).
        wood_material: Optional material for slot 0 (arched timber deck & abutments).
        """
        return self._run('object_add_pagoda_bridge', {"archHeight": arch_height, "goldMaterial": gold_material, "lacquerMaterial": lacquer_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "span": span, "translation": translation, "width": width, "woodMaterial": wood_material})

    def scene_create_studio_backdrop(self, *, color: Vector | None = None, depth: float | None = None, height: float | None = None, name: str | None = None, roughness: float | None = None, width: float | None = None) -> Any:
        """Atomically generate a seamless curved L-cove photography cyclorama studio backdrop resting on Y = 0 (sized automatically to existing scene bounds or explicit dimensions) with a clean studio material.

        color: Linear RGB studio cyclorama color (default soft charcoal [0.10, 0.11, 0.13]).
        depth: Optional backdrop floor depth in meters (auto-sized if omitted).
        height: Optional backdrop wall height in meters (auto-sized if omitted).
        name: Optional object name (default 'StudioCyclorama').
        roughness: Backdrop surface roughness (0.05..0.98, default 0.72).
        width: Optional backdrop width in meters (auto-sized from scene bounds if omitted).
        """
        return self._run('scene_create_studio_backdrop', {"color": color, "depth": depth, "height": height, "name": name, "roughness": roughness, "width": width})

    def scene_audit_materials(self) -> Any:
        """Intelligent Material & PBR Quality Audit: inspects every material in the document, reporting PBR parameters, procedural shader counts, transmissive/SSS/emissive counts, unused materials, and actionable studio warnings.

        """
        return self._run('scene_audit_materials', {})

    def object_add_mayan_pyramid(self, *, base_width: float | None = None, carving_material: str | None = None, fire_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, stone_material: str | None = None, tiers: int | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Chichen Itza El Castillo Mesoamerican Stepped Temple Pyramid resting on Y = 0 (slot 0 = tapered limestone pyramid terraces, 4 cardinal monumental staircases & upper sanctuary temple walls; slot 1 = carved balustrade ramp parapets, 8 feathered-serpent Kukulkan head pedestals & stepped temple roof comb; slot 2 = blazing ceremonial fire inside the upper temple doorway & 4 corner terrace braziers).

        base_width: Base footprint width in meters (4..40, default 11.0).
        carving_material: Optional material for slot 1 (carved balustrade ramps, serpent heads & roof comb).
        fire_material: Optional material for slot 2 (blazing temple fire altar & corner braziers).
        height: Total height to temple roof comb in meters (2.8..28, default 7.4).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        stone_material: Optional material for slot 0 (stepped limestone tiers, stairs & temple walls).
        tiers: Number of stepped pyramid terraces (4..10, default 7).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_mayan_pyramid', {"baseWidth": base_width, "carvingMaterial": carving_material, "fireMaterial": fire_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "stoneMaterial": stone_material, "tiers": tiers, "translation": translation})

    def object_add_gramophone(self, *, brass_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: float | None = None, translation: Vector | None = None, vinyl_material: str | None = None, wood_material: str | None = None) -> Any:
        """Add a watertight 3-slot 1910s Victor Talking Machine Brass-Horn Phonograph / Gramophone resting on Y = 0, horn facing +Z (slot 0 = molded stepped mahogany plinth cabinet & pilasters; slot 1 = sweeping 12-petal fluted morning-glory double-walled curved brass acoustic horn, goose-neck tone arm, soundbox & winding crank; slot 2 = 78-RPM dark shellac vinyl record platter).

        brass_material: Optional material for slot 1 (fluted morning-glory brass horn & crank).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Uniform scale multiplier (0.3..8.0, default 1.0).
        translation: World translation [x, y, z].
        vinyl_material: Optional material for slot 2 (78-RPM shellac record platter).
        wood_material: Optional material for slot 0 (carved mahogany plinth box).
        """
        return self._run('object_add_gramophone', {"brassMaterial": brass_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "vinylMaterial": vinyl_material, "woodMaterial": wood_material})

    def object_add_jukebox(self, *, chrome_material: str | None = None, height: float | None = None, name: str | None = None, neon_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, width: float | None = None, wood_material: str | None = None) -> Any:
        """Add a watertight 3-slot 1946 Wurlitzer 1015 Cathedral-Arch Bubbler Jukebox resting on Y = 0, facing +Z (slot 0 = walnut/mahogany cabinet & curved dome housing; slot 1 = Art-Deco chrome speaker grille ribs, waist trim & selector strip; slot 2 = glowing cathedral-arch neon bubbler pilasters & illuminated turntable showcase window).

        chrome_material: Optional material for slot 1 (chrome speaker grille & pilasters).
        height: Total jukebox height in meters (0.8..4.0, default 1.56).
        name: Optional object name.
        neon_material: Optional material for slot 2 (glowing cathedral-arch neon tubes & display).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        width: Cabinet width in meters (0.42..2.2, default 0.84).
        wood_material: Optional material for slot 0 (mahogany/walnut cabinet).
        """
        return self._run('object_add_jukebox', {"chromeMaterial": chrome_material, "height": height, "name": name, "neonMaterial": neon_material, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "width": width, "woodMaterial": wood_material})

    def object_add_espresso_machine(self, *, accent_material: str | None = None, brass_material: str | None = None, chrome_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight 3-slot 1950s Italian Chrome Lever Café Espresso Machine resting on Y = 0, facing +Z (slot 0 = stainless drip tray, mirror-chrome boiler dome, twin E61 brew groups, portafilter baskets & steam wand; slot 1 = polished brass dome finial crown, twin spring levers, gauge bezel & cup-warmer rail; slot 2 = turned bakelite/walnut lever grips, portafilter handles & ivory pressure dial).

        accent_material: Optional material for slot 2 (bakelite handles & gauge dial).
        brass_material: Optional material for slot 1 (brass levers, cup rail & crown finial).
        chrome_material: Optional material for slot 0 (mirror-chrome boiler & brew groups).
        height: Machine height in meters (0.28..1.8, default 0.56).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        width: Machine width in meters (0.32..2.0, default 0.64).
        """
        return self._run('object_add_espresso_machine', {"accentMaterial": accent_material, "brassMaterial": brass_material, "chromeMaterial": chrome_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "width": width})

    def object_add_hover_bike(self, *, body_material: str | None = None, frame_material: str | None = None, glow_material: str | None = None, length: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight 3-slot Akira / Blade-Runner Cyberpunk Anti-Gravity Hover-Bike resting with repulsor housings at Y = 0, nose facing +Z (slot 0 = swept twin-prong nose cowling, side intake pods & tail fairing; slot 1 = titanium chassis spine, saddle, handlebars & rear thruster nozzles; slot 2 = underside anti-grav repulsor rings, LED headlight blade, side light strips & plasma exhaust cores).

        body_material: Optional material for slot 0 (aerodynamic cowling & fairing).
        frame_material: Optional material for slot 1 (chassis spine, saddle & thrusters).
        glow_material: Optional material for slot 2 (repulsor rings, headlight & plasma exhaust).
        length: Total bike length in meters (1.2..8.0, default 2.65).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        width: Cowling width in meters (0.42..3.0, default 0.86).
        """
        return self._run('object_add_hover_bike', {"bodyMaterial": body_material, "frameMaterial": frame_material, "glowMaterial": glow_material, "length": length, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "width": width})

    def object_add_cyber_kiosk(self, *, depth: float | None = None, height: float | None = None, metal_material: str | None = None, name: str | None = None, neon_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, structure_material: str | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight 3-slot Neo-Tokyo Cyberpunk Street Ramen & Neon Kiosk Stall resting on Y = 0, facing +Z (slot 0 = composite stall enclosure & serving counter; slot 1 = cantilevered corrugated metal rain awning, exhaust chimney & 3 chrome bar stools; slot 2 = glowing overhead neon street signs, counter LED lip & 4 hanging street lanterns).

        depth: Stall depth in meters (1.2..5.0, default 2.0).
        height: Awning height in meters (2.2..8.0, default 3.2).
        metal_material: Optional material for slot 1 (corrugated awning, vent & bar stools).
        name: Optional object name.
        neon_material: Optional material for slot 2 (glowing neon signage & hanging lanterns).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        structure_material: Optional material for slot 0 (composite stall body & counter).
        translation: World translation [x, y, z].
        width: Kiosk width in meters (2.0..10.0, default 3.8).
        """
        return self._run('object_add_cyber_kiosk', {"depth": depth, "height": height, "metalMaterial": metal_material, "name": name, "neonMaterial": neon_material, "rotationDegrees": rotation_degrees, "scale": scale, "structureMaterial": structure_material, "translation": translation, "width": width})

    def scene_duplicate_radial(self, *, object: str, center: Vector | None = None, count: int | None = None, face_center: bool | None = None, name_prefix: str | None = None, radius: float | None = None) -> Any:
        """Atomically create an N-instance circular radial array of an existing object around a world pivot (sharing mesh data for zero memory bloat), ideal for colonnade rings, stone circles, pylons & ornamental crowns.

        object: Source object name or UUID.
        center: World circle center [x, y, z] (default [0, 0, 0]).
        count: Number of copies around the full 360° circle (2..64, default 8).
        face_center: Rotate each copy around Y to face the center (default true).
        name_prefix: Optional name prefix for generated copies.
        radius: Orbit circle radius in meters (0.1..100, default 4.0).
        """
        return self._run('scene_duplicate_radial', {"object": object, "center": center, "count": count, "faceCenter": face_center, "namePrefix": name_prefix, "radius": radius})

    def scene_mirror_object(self, *, object: str, axis: Literal["x", "y", "z"] | None = None, name: str | None = None, pivot: float | None = None) -> Any:
        """Atomically duplicate an existing object mirrored symmetrically across the X, Y, or Z plane about an optional world pivot coordinate.

        object: Source object name or UUID.
        axis: Mirror plane axis: 'x', 'y', or 'z' (default 'x').
        name: Optional name for the mirrored copy.
        pivot: World coordinate of the mirror plane along the chosen axis (default 0.0).
        """
        return self._run('scene_mirror_object', {"object": object, "axis": axis, "name": name, "pivot": pivot})

    def object_add_mars_habitat(self, *, frame_material: str | None = None, glass_material: str | None = None, height: float | None = None, hull_material: str | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Pressurized Martian Colony Geodesic Habitat Base resting on Y = 0 (slot 0 = ceramic thermal pressure dome & airlock; slot 1 = titanium foundation plinth, meridian ribs, hatch & roof telemetry comms dish; slot 2 = glowing panoramic observation bay windows & strobe beacons).

        frame_material: Optional material for slot 1 (titanium plinth, ribs, hatch & comms dish).
        glass_material: Optional material for slot 2 (glowing panoramic observation windows & beacons).
        height: Total dome height in meters (1.4..12.0, default 3.6).
        hull_material: Optional material for slot 0 (thermal composite dome & airlock shell).
        name: Optional object name.
        radius: Dome base radius in meters (1.2..12.0, default 3.2).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        """
        return self._run('object_add_mars_habitat', {"frameMaterial": frame_material, "glassMaterial": glass_material, "height": height, "hullMaterial": hull_material, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def object_add_mech_walker(self, *, armor_material: str | None = None, frame_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, visor_material: str | None = None, width: float | None = None) -> Any:
        """Add a watertight 3-slot Articulated Sci-Fi Heavy Bipedal Exo-Mech Walker planted on Y = 0, facing +Z (slot 0 = sloped armored command torso, shoulder weapon pods & leg armor plating; slot 1 = gunmetal titanium reverse-joint hydraulics, waist turret & twin barrels; slot 2 = glowing panoramic optic visor & rear thruster vents).

        armor_material: Optional material for slot 0 (armored command cockpit & limb plating).
        frame_material: Optional material for slot 1 (titanium hydraulics, joints & autocannon barrels).
        height: Walker height in meters (1.6..12.0, default 3.8).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        visor_material: Optional material for slot 2 (glowing panoramic optic visor & thruster vents).
        width: Shoulder span width in meters (1.0..8.0, default 2.4).
        """
        return self._run('object_add_mech_walker', {"armorMaterial": armor_material, "frameMaterial": frame_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "visorMaterial": visor_material, "width": width})

    def scene_align_to_grid(self, *, grid_size: float | None = None, objects: Sequence[str] | None = None, snap_y: bool | None = None) -> Any:
        """Atomically snap one or multiple objects' world translations onto a clean modular architectural grid spacing (e.g. 0.5m, 1.0m, 2.0m).

        grid_size: Grid step increment in meters (0.05..50.0, default 1.0).
        objects: Objects to snap (defaults to all visible mesh objects).
        snap_y: Whether to also snap vertical Y coordinate (default false, preserving ground contact).
        """
        return self._run('scene_align_to_grid', {"gridSize": grid_size, "objects": objects, "snapY": snap_y})

    def scene_create_rim_backdrop_lights(self, *, intensity_scale: float | None = None, style: Literal["sciFi", "warmHero", "noir", "martian"] | None = None, target_object: str | None = None) -> Any:
        """Atomically add a bounds-calibrated 3-point cinema Key + Rim + Fill area-light rig targeted precisely around a named hero object (or whole scene) with style presets ('sciFi', 'warmHero', 'noir', 'martian').

        intensity_scale: Overall intensity multiplier (0.1..10.0, default 1.0).
        style: Lighting palette preset (default 'warmHero').
        target_object: Optional hero object name or UUID to frame (defaults to all visible meshes).
        """
        return self._run('scene_create_rim_backdrop_lights', {"intensityScale": intensity_scale, "style": style, "targetObject": target_object})

    def object_add_viking_longship(self, *, beam: float | None = None, bronze_material: str | None = None, length: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, sail_material: str | None = None, scale: Vector | None = None, timber_material: str | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Norse Clinker-Built Dragon-Prow Viking Longship (Drakkar) resting at waterline Y = 0, facing +Z (slot 0 = tarred oak clinker hull, oars & mast; slot 1 = gilded bronze dragon crest, shield bosses & sail accent stripes; slot 2 = billowing striped square Viking sail & painted round shields).

        beam: Midship beam width in meters (0.9..6.0, default 1.85).
        bronze_material: Optional material for slot 1 (gilded dragon head, gunwale trim, shield bosses & stripe).
        length: Hull length in meters (3.5..20.0, default 7.8).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        sail_material: Optional material for slot 2 (billowing square sail & round shields).
        scale: Scale [x, y, z].
        timber_material: Optional material for slot 0 (oak clinker hull, deck, oars & mast).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_viking_longship', {"beam": beam, "bronzeMaterial": bronze_material, "length": length, "name": name, "rotationDegrees": rotation_degrees, "sailMaterial": sail_material, "scale": scale, "timberMaterial": timber_material, "translation": translation})

    def object_add_nordic_hall(self, *, depth: float | None = None, height: float | None = None, name: str | None = None, roof_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, width: float | None = None, window_material: str | None = None, wood_material: str | None = None) -> Any:
        """Add a watertight 3-slot multi-tiered Norse Stave-Church / Viking Great Mead Hall resting on Y = 0, facing +Z (slot 0 = carved timber walls, stave columns & crossed dragon ridge finials; slot 1 = steep scalloped shingled roofs & stone foundation plinth; slot 2 = warm glowing hearth windows & portal doorway).

        depth: Hall depth in meters (4.5..24.0, default 9.2).
        height: Roof ridge height in meters (4.0..18.0, default 7.4).
        name: Optional object name.
        roof_material: Optional material for slot 1 (steep shingled roofs & plinth).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        width: Hall width in meters (3.2..16.0, default 6.2).
        window_material: Optional material for slot 2 (warm glowing hearth windows).
        wood_material: Optional material for slot 0 (carved Norse timber & dragon finials).
        """
        return self._run('object_add_nordic_hall', {"depth": depth, "height": height, "name": name, "roofMaterial": roof_material, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "width": width, "windowMaterial": window_material, "woodMaterial": wood_material})

    def scene_scatter_circle(self, *, object: str, center: Vector | None = None, count: int | None = None, inner_radius: float | None = None, max_scale: float | None = None, min_scale: float | None = None, outer_radius: float | None = None, seed: int | None = None) -> Any:
        """Atomically scatter N deterministic mesh-sharing instances of an existing object organically within an annular ring [innerRadius..outerRadius] around a world center with random yaw & scale variation.

        object: Source object name or UUID.
        center: Ring center [x, y, z] (default [0, 0, 0]).
        count: Number of scattered instances (1..128, default 12).
        inner_radius: Inner exclusion radius in meters (default 3.0).
        max_scale: Maximum uniform scale multiplier (default 1.35).
        min_scale: Minimum uniform scale multiplier (default 0.75).
        outer_radius: Outer scatter radius in meters (default 10.0).
        seed: Deterministic RNG seed (default 650).
        """
        return self._run('scene_scatter_circle', {"object": object, "center": center, "count": count, "innerRadius": inner_radius, "maxScale": max_scale, "minScale": min_scale, "outerRadius": outer_radius, "seed": seed})

    def camera_create_dolly_zoom_clip(self, *, clip_name: str | None = None, end_distance_scale: float | None = None, fps: int | None = None, frame_count: int | None = None, start_distance_scale: float | None = None, target_object: str | None = None) -> Any:
        """Atomically create a smooth cinematic Cinema Push-In / Crane-In animation clip targeting a named hero object (or scene bounds) with cubic Hermite motion easing.

        clip_name: Animation clip name (default 'CinemaPushIn').
        end_distance_scale: Ending distance multiplier (default 1.9).
        fps: Frame rate (24/30/60, default 24).
        frame_count: Total clip frames (12..480, default 72).
        start_distance_scale: Starting distance multiplier (default 3.6).
        target_object: Optional hero object name or UUID (defaults to visible scene bounds).
        """
        return self._run('camera_create_dolly_zoom_clip', {"clipName": clip_name, "endDistanceScale": end_distance_scale, "fps": fps, "frameCount": frame_count, "startDistanceScale": start_distance_scale, "targetObject": target_object})

    def object_add_celestial_astrolabe(self, *, brass_material: str | None = None, core_material: str | None = None, height: float | None = None, name: str | None = None, pedestal_material: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Monumental Renaissance Brass Celestial Astrolabe & Planetary Orrery resting on Y = 0 (slot 0 = stepped marble/Kintsugi pedestal plinth & ringed planet; slot 1 = 4 nested graduated brass ecliptic/meridian armillary rings, orbital arms & apex finial; slot 2 = radiant glowing solar core & luminous planetary orbs).

        brass_material: Optional material for slot 1 (graduated brass armillary rings & spire).
        core_material: Optional material for slot 2 (radiant solar core & planetary orbs).
        height: Total monument height in meters (1.4..10.0, default 3.4).
        name: Optional object name.
        pedestal_material: Optional material for slot 0 (stepped pedestal base & ringed planet).
        radius: Outer meridian ring radius in meters (0.5..5.0, default 1.35).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        """
        return self._run('object_add_celestial_astrolabe', {"brassMaterial": brass_material, "coreMaterial": core_material, "height": height, "name": name, "pedestalMaterial": pedestal_material, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def object_add_victorian_carousel(self, *, canopy_material: str | None = None, glow_material: str | None = None, gold_material: str | None = None, height: float | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Ornate Belle-Époque / Parisian Grand Carousel Pavilion resting on Y = 0 (slot 0 = conical tent canopy, turntable deck & 8 prancing carousel steeds; slot 1 = gilded brass poles, cornice crown, central organ column & roof spire; slot 2 = 24 glowing carnival marquee bulbs & illuminated organ mirrors).

        canopy_material: Optional material for slot 0 (canopy roof, deck & carousel horses).
        glow_material: Optional material for slot 2 (24 carnival marquee bulbs & organ mirrors).
        gold_material: Optional material for slot 1 (gilded brass poles, cornice & spire).
        height: Pavilion height in meters (2.4..12.0, default 4.8).
        name: Optional object name.
        radius: Pavilion radius in meters (1.5..9.0, default 3.2).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        """
        return self._run('object_add_victorian_carousel', {"canopyMaterial": canopy_material, "glowMaterial": glow_material, "goldMaterial": gold_material, "height": height, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def scene_replace_object_materials(self, *, object: str, slots: Sequence[str]) -> Any:
        """Atomically update one or more material slots on an existing mesh object without rebuilding geometry.

        object: Target mesh object name or UUID.
        slots: Ordered list of materials to assign to slots 0..N-1.
        """
        return self._run('scene_replace_object_materials', {"object": object, "slots": slots})

    def scene_create_showcase_pedestal(self, *, target_object: str, height: float | None = None, margin_scale: float | None = None, material: str | None = None, name: str | None = None) -> Any:
        """Atomically generate a bounds-calibrated tiered museum exhibition pedestal directly beneath a named hero object and lift the hero object cleanly onto the top of the pedestal.

        target_object: Hero object name or UUID to elevate onto the pedestal.
        height: Pedestal height in meters (0.2..3.0, default 0.72).
        margin_scale: Radial margin multiplier around hero footprint (1.1..3.0, default 1.35).
        material: Optional pedestal material name or UUID.
        name: Optional pedestal object name.
        """
        return self._run('scene_create_showcase_pedestal', {"targetObject": target_object, "height": height, "marginScale": margin_scale, "material": material, "name": name})

    def object_add_mediterranean_villa(self, *, depth: float | None = None, dome_roof_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, stucco_material: str | None = None, translation: Vector | None = None, width: float | None = None, window_material: str | None = None) -> Any:
        """Add a watertight 3-slot Sun-Drenched Santorini / Amalfi Mediterranean Domed Villa resting on Y = 0, facing +Z (slot 0 = whitewashed Cycladic stucco walls, arches, colonnade & bell-gable; slot 1 = Aegean cobalt dome, sloped terracotta barrel-tile roof & shutters; slot 2 = warm glowing evening interior windows & doorway).

        depth: Villa depth in meters (3.5..16.0, default 6.2).
        dome_roof_material: Optional material for slot 1 (Aegean dome, barrel-tile roof & shutters).
        height: Total dome height in meters (3.6..16.0, default 6.8).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        stucco_material: Optional material for slot 0 (whitewashed Cycladic plaster & arches).
        translation: World translation [x, y, z].
        width: Villa width in meters (4.0..20.0, default 8.4).
        window_material: Optional material for slot 2 (warm glowing evening interior windows).
        """
        return self._run('object_add_mediterranean_villa', {"depth": depth, "domeRoofMaterial": dome_roof_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "stuccoMaterial": stucco_material, "translation": translation, "width": width, "windowMaterial": window_material})

    def object_add_baroque_carriage(self, *, cabin_material: str | None = None, gold_material: str | None = None, height: float | None = None, lantern_material: str | None = None, length: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Royal Gilded Baroque / Versailles Horse-Drawn State Coach resting on Y = 0, facing +Z (slot 0 = royal crimson/navy lacquered coach cabin & roof; slot 1 = 24k gilded spoked wheels, C-springs, axles, hitch shafts & roof crown; slot 2 = glowing arched cabin windows & twin brass side coach lanterns).

        cabin_material: Optional material for slot 0 (lacquered royal coach cabin & roof).
        gold_material: Optional material for slot 1 (24k gilded wheels, C-springs & roof crown).
        height: Total crown height in meters (1.6..6.0, default 2.65).
        lantern_material: Optional material for slot 2 (glowing cabin windows & twin coach lanterns).
        length: Coach chassis length in meters (2.4..10.0, default 4.4).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        """
        return self._run('object_add_baroque_carriage', {"cabinMaterial": cabin_material, "goldMaterial": gold_material, "height": height, "lanternMaterial": lantern_material, "length": length, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def scene_clone_object_grid(self, *, object: str, centered: bool | None = None, columns: int | None = None, rows: int | None = None, spacing_x: float | None = None, spacing_z: float | None = None) -> Any:
        """Atomically generate a rows × columns architectural grid of mesh-sharing instances of an existing object (zero mesh memory duplication), ideal for colonnades, amphitheaters, lamp avenues & tiled facades.

        object: Source object name or UUID.
        centered: Center the grid around the source object's position (default true).
        columns: Number of columns along X (1..16, default 3).
        rows: Number of rows along Z (1..16, default 3).
        spacing_x: Column spacing along X in meters (default 3.0).
        spacing_z: Row spacing along Z in meters (default 3.0).
        """
        return self._run('scene_clone_object_grid', {"object": object, "centered": centered, "columns": columns, "rows": rows, "spacingX": spacing_x, "spacingZ": spacing_z})

    def scene_apply_studio_look(self, *, look: Literal["mediterraneanSunset", "cyberNoir", "nordicForest", "marsFrontier", "palaceCandlelight", "studioClean"]) -> Any:
        """Replaces the scene's sky, light and haze, and its tone mapping, film colors, glare and grain, with one ready mood ('mediterraneanSunset', 'cyberNoir', 'nordicForest', 'marsFrontier', 'palaceCandlelight', 'studioClean'). To finish the picture and keep the light, use composite_graph.

        look: Curated studio mood preset.
        """
        return self._run('scene_apply_studio_look', {"look": look})

    def object_add_atlantis_temple(self, *, crystal_material: str | None = None, gold_material: str | None = None, height: float | None = None, marble_material: str | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Monumental Sunken Greco-Atlantean Classical Tholos Temple & Glowing Crystal Trident Altar resting on Y = 0 (slot 0 = stepped marble stylobate, 10 perimeter columns & circular entablature; slot 1 = gilded bronze dome ribs, Doric capitals & towering trident; slot 2 = radiant glowing crystal relic & dome oculus).

        crystal_material: Optional material for slot 2 (glowing power crystal & dome oculus).
        gold_material: Optional material for slot 1 (gilded bronze dome ribs, capitals & trident).
        height: Dome crown height in meters (3.6..18.0, default 7.2).
        marble_material: Optional material for slot 0 (marble stylobate, columns & entablature).
        name: Optional object name.
        radius: Tholos stylobate radius in meters (2.0..12.0, default 4.2).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        """
        return self._run('object_add_atlantis_temple', {"crystalMaterial": crystal_material, "goldMaterial": gold_material, "height": height, "marbleMaterial": marble_material, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def object_add_guardian_dragon(self, *, accent_material: str | None = None, body_material: str | None = None, eye_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, wingspan: float | None = None) -> Any:
        """Add a watertight 3-slot Majestic Winged Sculpted Guardian Dragon Monument perched on a stepped octagonal plinth resting on Y = 0, facing +Z (slot 0 = fire-opal/jade/bronze sculpted dragon body, serpentine tail & outstretched spread wings; slot 1 = gilded horns, wing spars, dorsal spines & plinth trim; slot 2 = glowing dragon eyes & chest heart crystal).

        accent_material: Optional material for slot 1 (gilded horns, wing bones & plinth trim).
        body_material: Optional material for slot 0 (sculpted dragon body & wings).
        eye_material: Optional material for slot 2 (glowing dragon eyes & heart crystal).
        height: Monument height in meters (1.8..12.0, default 3.8).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        wingspan: Outstretched wingspan in meters (2.0..14.0, default 4.6).
        """
        return self._run('object_add_guardian_dragon', {"accentMaterial": accent_material, "bodyMaterial": body_material, "eyeMaterial": eye_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "wingspan": wingspan})

    def material_list_patterns(self) -> Any:
        """Return the complete catalog of MacPoly's built-in zero-texture infinite-resolution 3D procedural Metal PBR surface shaders (code, rawName, displayName, and whether self-illuminated).

        """
        return self._run('material_list_patterns', {})

    def scene_export_glb_and_usdz(self, *, output_directory: str, allow_loss: Sequence[str] | None = None, base_name: str | None = None) -> Any:
        """Atomically export the active scene simultaneously to BOTH Khronos glTF 2.0 (.glb) and Apple Quick Look / RealityKit (.usdz) inside a target directory with SHA-256 digests.

        output_directory: Destination folder path.
        allow_loss: Approved conversion losses. Review before passing all.
        base_name: Optional output filename stem (defaults to scene name).
        """
        return self._run('scene_export_glb_and_usdz', {"outputDirectory": output_directory, "allowLoss": allow_loss, "baseName": base_name})

    def object_add_vintage_motorcycle(self, *, body_material: str | None = None, chrome_material: str | None = None, height: float | None = None, lamp_material: str | None = None, length: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot 1950s Classic Café Racer Chrome Motorcycle resting on Y = 0, facing +Z (slot 0 = sculpted teardrop fuel tank, mudguard & quilted café saddle; slot 1 = mirror-chrome telescopic forks, finned V-twin engine, twin megaphone exhausts, handlebars & spoked wheels; slot 2 = glowing vintage round headlamp & tail lamp).

        body_material: Optional material for slot 0 (teardrop tank, mudguard & quilted saddle).
        chrome_material: Optional material for slot 1 (chrome forks, engine, twin exhausts & spoked wheels).
        height: Handlebar height in meters (0.75..3.0, default 1.15).
        lamp_material: Optional material for slot 2 (glowing vintage headlamp & tail lamp).
        length: Motorcycle wheelbase length in meters (1.4..5.0, default 2.25).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        """
        return self._run('object_add_vintage_motorcycle', {"bodyMaterial": body_material, "chromeMaterial": chrome_material, "height": height, "lampMaterial": lamp_material, "length": length, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def object_add_swiss_chalet(self, *, depth: float | None = None, height: float | None = None, name: str | None = None, roof_stone_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, timber_material: str | None = None, translation: Vector | None = None, width: float | None = None, window_material: str | None = None) -> Any:
        """Add a watertight 3-slot Cozy Carved-Timber Swiss Alpine Mountain Chalet resting on Y = 0, facing +Z (slot 0 = carved wide-plank timber upper story, wraparound balcony & ridge purlins; slot 1 = alpine stone masonry base, chimney & overhanging snow-mantled gable roof; slot 2 = warm glowing hearth mullioned windows).

        depth: Chalet depth in meters (4.0..18.0, default 7.4).
        height: Roof ridge height in meters (4.0..16.0, default 6.8).
        name: Optional object name.
        roof_stone_material: Optional material for slot 1 (alpine stone base, chimney & snow-capped roof).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        timber_material: Optional material for slot 0 (carved timber walls, balcony & rafters).
        translation: World translation [x, y, z].
        width: Chalet width in meters (4.2..20.0, default 8.4).
        window_material: Optional material for slot 2 (warm glowing hearth windows).
        """
        return self._run('object_add_swiss_chalet', {"depth": depth, "height": height, "name": name, "roofStoneMaterial": roof_stone_material, "rotationDegrees": rotation_degrees, "scale": scale, "timberMaterial": timber_material, "translation": translation, "width": width, "windowMaterial": window_material})

    def scene_normalize_scale(self, *, object: str, target_height_meters: float, keep_grounded: bool | None = None) -> Any:
        """Atomically rescale an existing object uniformly so its world-space height (Y extent) matches an exact real-world target height in meters while keeping its base grounded cleanly.

        object: Target object name or UUID.
        target_height_meters: Desired world-space vertical height in meters (0.01..500.0).
        keep_grounded: Snap object base back to its original Y minimum after scaling (default true).
        """
        return self._run('scene_normalize_scale', {"object": object, "targetHeightMeters": target_height_meters, "keepGrounded": keep_grounded})

    def scene_rename_objects_batch(self, *, renames: Sequence[Mapping[str, Any]]) -> Any:
        """Atomically rename multiple objects in a single undoable transaction (great for organizing large procedural scenes and kitbashes).

        renames: List of {object, newName} rename pairs.
        """
        return self._run('scene_rename_objects_batch', {"renames": renames})

    def object_add_taj_mahal(self, *, gold_material: str | None = None, height: float | None = None, marble_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, width: float | None = None, window_material: str | None = None) -> Any:
        """Add a watertight 3-slot Monumental Mughal White-Marble Taj Mahal Mausoleum Pavilion resting on Y = 0 (slot 0 = elevated marble terrace, 4 flanking minarets, 4 corner chhatri cupolas & central bulbous onion dome; slot 1 = 24k gilded lotus finials & inlaid frieze trims; slot 2 = warm glowing recessed iwan archways).

        gold_material: Optional material for slot 1 (gilded lotus finials & inlaid frieze trims).
        height: Central onion dome apex height in meters (5.5..26.0, default 11.5).
        marble_material: Optional material for slot 0 (marble mausoleum, onion dome & minarets).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        width: Terrace width in meters (6.0..32.0, default 14.0).
        window_material: Optional material for slot 2 (warm glowing recessed iwan archways).
        """
        return self._run('object_add_taj_mahal', {"goldMaterial": gold_material, "height": height, "marbleMaterial": marble_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "width": width, "windowMaterial": window_material})

    def object_add_suspension_bridge(self, *, deck_material: str | None = None, lamp_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, span: float | None = None, steel_material: str | None = None, tower_height: float | None = None, translation: Vector | None = None) -> Any:
        """Add a watertight 3-slot Iconic Art-Deco Twin-Tower Suspension Bridge span (Golden Gate style) along X, resting on Y = 0 (slot 0 = stepped Art-Deco steel portal towers, cross-braces & catenary main cables; slot 1 = piers, roadway deck & vertical suspender rods; slot 2 = glowing roadway deck beacons & tower aviation strobes).

        deck_material: Optional material for slot 1 (piers, roadway deck & suspenders).
        lamp_material: Optional material for slot 2 (glowing roadway beacons & tower strobes).
        name: Optional object name.
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        span: Total bridge span length along X in meters (10.0..60.0, default 24.0).
        steel_material: Optional material for slot 0 (Art-Deco steel towers & catenary main cables).
        tower_height: Stepped portal tower height in meters (4.5..24.0, default 9.5).
        translation: World translation [x, y, z].
        """
        return self._run('object_add_suspension_bridge', {"deckMaterial": deck_material, "lampMaterial": lamp_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "span": span, "steelMaterial": steel_material, "towerHeight": tower_height, "translation": translation})

    def object_add_imperial_gate(self, *, height: float | None = None, lantern_material: str | None = None, name: str | None = None, pillar_material: str | None = None, roof_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Add a watertight 3-slot Ornate Imperial Ceremonial Archway Gate (Paifang) resting on Y = 0, facing +Z (slot 0 = vermilion columns, carved drum plinths & beams; slot 1 = triple upturned glazed-tile curved roofs & gilded brackets; slot 2 = 3 suspended glowing silk palace lanterns).

        height: Central roof peak height in meters (2.8..12.0, default 5.6).
        lantern_material: Optional material for slot 2 (suspended glowing silk lanterns).
        name: Optional object name.
        pillar_material: Optional material for slot 0 (vermilion columns & carved plinths).
        roof_material: Optional material for slot 1 (glazed upturned roofs & gilded brackets).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        width: Gate span width in meters (3.6..16.0, default 7.4).
        """
        return self._run('object_add_imperial_gate', {"height": height, "lanternMaterial": lantern_material, "name": name, "pillarMaterial": pillar_material, "roofMaterial": roof_material, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "width": width})

    def object_add_royal_crown(self, *, gold_material: str | None = None, height: float | None = None, jewel_material: str | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, velvet_material: str | None = None) -> Any:
        """Add a watertight 3-slot Museum-Grade Imperial Coronation Crown resting on a tufted royal velvet cushion (Y = 0) (slot 0 = royal velvet cushion & inner cap; slot 1 = 24k sovereign gold circlet, fleur-de-lis spires, overarching arches & imperial cross; slot 2 = precious mounted jewels & crowning diamond orb).

        gold_material: Optional material for slot 1 (24k sovereign gold circlet, arches & cross).
        height: Total cushion-to-cross height in meters (0.28..4.0, default 0.78).
        jewel_material: Optional material for slot 2 (crown jewels & crowning orb).
        name: Optional object name.
        radius: Circlet radius in meters (0.20..3.0, default 0.55).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World translation [x, y, z].
        velvet_material: Optional material for slot 0 (tufted velvet cushion & cap).
        """
        return self._run('object_add_royal_crown', {"goldMaterial": gold_material, "height": height, "jewelMaterial": jewel_material, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "velvetMaterial": velvet_material})

    def scene_summary_stats(self) -> Any:
        """Return rich structured analytics for the active scene: object/mesh/material/light/camera/clip counts, total vertices, faces, estimated triangles, world bounding box, and procedural shader breakdown.

        """
        return self._run('scene_summary_stats', {})

    def scene_focus_camera_on_object(self, *, object: str, azimuth_degrees: float | None = None, camera_name: str | None = None, distance_scale: float | None = None, elevation_degrees: float | None = None, focal_length_mm: float | None = None) -> Any:
        """Atomically position & activate a cinema camera framed cleanly onto a single named hero object with computed shallow-DoF focusDistance.

        object: Hero object name or UUID.
        azimuth_degrees: Horizontal orbit angle in degrees (default 28).
        camera_name: Optional camera name.
        distance_scale: Distance multiplier relative to hero radius (default 3.0).
        elevation_degrees: Vertical elevation angle in degrees (default 18).
        focal_length_mm: Lens focal length in mm (18..200, default 50).
        """
        return self._run('scene_focus_camera_on_object', {"object": object, "azimuthDegrees": azimuth_degrees, "cameraName": camera_name, "distanceScale": distance_scale, "elevationDegrees": elevation_degrees, "focalLengthMM": focal_length_mm})

    def scene_create_reflection_pool(self, *, length: float | None = None, rim_material: str | None = None, target_object: str | None = None, water_material: str | None = None, width: float | None = None) -> Any:
        """Atomically generate a marble-rimmed rippled architectural reflecting pool (`waterRipples`) positioned cleanly in front of a named monument or at a given world center.

        length: Pool length along Z in meters (default 10.0).
        rim_material: Optional custom marble rim material.
        target_object: Optional monument object name or UUID to place the reflecting pool in front of (+Z).
        water_material: Optional custom water material.
        width: Pool width in meters (default 5.5).
        """
        return self._run('scene_create_reflection_pool', {"length": length, "rimMaterial": rim_material, "targetObject": target_object, "waterMaterial": water_material, "width": width})

    def scene_v7_grand_showcase_audit(self) -> Any:
        """MacPoly V7.0+ Grand Milestone Capability & Showcase Readiness Certificate: reports exact installed native MCP tool count, built-in 3D Metal shader count, procedural HDRI dome count, cinema LUT count, and active scene readiness diagnostics.

        """
        return self._run('scene_v7_grand_showcase_audit', {})

    def object_add_dutch_windmill(self, *, canvas_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, sail_span: float | None = None, scale: Vector | None = None, timber_material: str | None = None, tower_material: str | None = None, translation: Vector | None = None) -> Any:
        """Create a tapered octagonal Dutch smock windmill with stone plinth, timber gallery stage, thatched cap, tailpole & 4 sweeping lattice wind-sails (3 material slots: 0=tower/thatch, 1=timber/sails, 2=canvas/stone trim).

        canvas_material: Material for slot 2 (sail cloth & stone plinth).
        height: Total tower height in meters (default 6.4).
        name: Object name (default DutchWindmill).
        rotation_degrees: Euler XYZ rotation in degrees.
        sail_span: Tip-to-tip wind-sail span in meters (default 4.6).
        scale: Scale [x, y, z].
        timber_material: Material for slot 1 (gallery, beams & sail spars).
        tower_material: Material for slot 0 (tower & thatched cap).
        translation: World position [x, y, z].
        """
        return self._run('object_add_dutch_windmill', {"canvasMaterial": canvas_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "sailSpan": sail_span, "scale": scale, "timberMaterial": timber_material, "towerMaterial": tower_material, "translation": translation})

    def object_add_crystal_fountain(self, *, brass_material: str | None = None, height: float | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, stone_material: str | None = None, translation: Vector | None = None, water_material: str | None = None) -> Any:
        """Create a tiered Art-Deco/fantasy illuminated cascading crystal fountain with octagonal stone basin, brass rims, 2 fluted bowls, water plume & 24 parabolic water arcs (3 material slots: 0=stone, 1=brass trim, 2=crystal water/glow).

        brass_material: Material for slot 1 (brass coping & spire).
        height: Total height in meters (default 3.6).
        name: Object name (default CrystalFountain).
        radius: Basin radius in meters (default 2.6).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        stone_material: Material for slot 0 (stone basin & bowls).
        translation: World position [x, y, z].
        water_material: Material for slot 2 (crystal water & glowing arcs).
        """
        return self._run('object_add_crystal_fountain', {"brassMaterial": brass_material, "height": height, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "stoneMaterial": stone_material, "translation": translation, "waterMaterial": water_material})

    def scene_duplicate_along_line(self, *, object: str, count: int | None = None, end: Vector | None = None, name_prefix: str | None = None, start: Vector | None = None, step: Vector | None = None, yaw_step_degrees: float | None = None) -> Any:
        """Duplicate a source scene object `count` times evenly spaced along a 3D line from `start` to `end` (or offset by `step` vector) with optional incremental Y yaw & scale — ideal for bridge lampposts, promenade lanterns, colonnades, or avenue trees.

        object: Source object name or UUID.
        count: Number of duplicates to create (1..64, default 5).
        end: Optional end position [x, y, z]. If omitted, uses `step` offset per copy.
        name_prefix: Optional name prefix for duplicates.
        start: Optional start position [x, y, z] (defaults to source object's translation).
        step: Per-copy offset [dx, dy, dz] when `end` is not provided (default [2.0, 0, 0]).
        yaw_step_degrees: Optional incremental Y rotation in degrees per duplicate (default 0).
        """
        return self._run('scene_duplicate_along_line', {"object": object, "count": count, "end": end, "namePrefix": name_prefix, "start": start, "step": step, "yawStepDegrees": yaw_step_degrees})

    def scene_batch_set_visibility(self, *, visible: bool, objects: Sequence[str] | None = None, prefix: str | None = None) -> Any:
        """Show or hide multiple objects at once by explicit names list or name prefix match in a single undoable transaction.

        visible: Target visibility state (true = show, false = hide).
        objects: Optional explicit list of object names or UUIDs.
        prefix: Optional case-insensitive name prefix to match objects (e.g. 'Lamp_').
        """
        return self._run('scene_batch_set_visibility', {"visible": visible, "objects": objects, "prefix": prefix})

    def object_add_tulip_bed(self, *, depth: float | None = None, name: str | None = None, petal_material: str | None = None, rotation_degrees: Vector | None = None, rows: int | None = None, scale: Vector | None = None, soil_material: str | None = None, stem_material: str | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Create a raised multi-row Dutch tulip flower bed with loamy garden soil border, arching emerald leaves, slender stems & cup-shaped tulip blooms (3 material slots: 0=soil/border, 1=stems/leaves, 2=tulip petals).

        depth: Bed depth in meters (default 1.6).
        name: Object name (default TulipFlowerBed).
        petal_material: Material for slot 2 (tulip petals).
        rotation_degrees: Euler XYZ rotation in degrees.
        rows: Number of flower rows (2..6, default 3).
        scale: Scale [x, y, z].
        soil_material: Material for slot 0 (garden soil & edging).
        stem_material: Material for slot 1 (emerald stems & leaves).
        translation: World position [x, y, z].
        width: Bed width in meters (default 3.2).
        """
        return self._run('object_add_tulip_bed', {"depth": depth, "name": name, "petalMaterial": petal_material, "rotationDegrees": rotation_degrees, "rows": rows, "scale": scale, "soilMaterial": soil_material, "stemMaterial": stem_material, "translation": translation, "width": width})

    def object_add_roman_aqueduct(self, *, arches: int | None = None, height: float | None = None, length: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, stone_material: str | None = None, translation: Vector | None = None, trim_material: str | None = None, water_material: str | None = None) -> Any:
        """Create a monumental two-tier Roman Pont-du-Gard arched stone aqueduct with piers, voussoir arch rings, mid-cornice walkway & upper specus water channel (3 material slots: 0=carved sandstone, 1=keystones/cornice, 2=flowing water).

        arches: Number of lower-tier grand arches (2..10, default 4).
        height: Total height in meters (default 6.2).
        length: Total span length in meters (default 16.0).
        name: Object name (default RomanAqueduct).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        stone_material: Material for slot 0 (carved stone piers & spandrels).
        translation: World position [x, y, z].
        trim_material: Material for slot 1 (keystones & cornice ledges).
        water_material: Material for slot 2 (top water channel).
        """
        return self._run('object_add_roman_aqueduct', {"arches": arches, "height": height, "length": length, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "stoneMaterial": stone_material, "translation": translation, "trimMaterial": trim_material, "waterMaterial": water_material})

    def scene_create_boulevard(self, *, object: str, center_x: float | None = None, face_inward: bool | None = None, half_width: float | None = None, name_prefix: str | None = None, pairs: int | None = None, start_z: float | None = None, step_z: float | None = None, y: float | None = None) -> Any:
        """Duplicate a source object symmetrically along BOTH sides of a central Z-axis promenade/boulevard (creating `pairs` left + right pairs with customizable spacing & mirror yaw) in a single atomic transaction.

        object: Source object name or UUID.
        center_x: Optional center axis X coordinate (default 0.0).
        face_inward: Rotate left/right copies by +/-90 deg to face the boulevard axis (default false).
        half_width: Lateral X offset from center axis in meters (default 4.5).
        name_prefix: Optional prefix for created boulevard instances.
        pairs: Number of left/right pairs to generate (1..24, default 4).
        start_z: Starting Z coordinate (default 2.0).
        step_z: Z spacing step between pairs (default -3.2).
        y: Optional Y elevation override.
        """
        return self._run('scene_create_boulevard', {"object": object, "centerX": center_x, "faceInward": face_inward, "halfWidth": half_width, "namePrefix": name_prefix, "pairs": pairs, "startZ": start_z, "stepZ": step_z, "y": y})

    def scene_compare_render_modes(self, *, output_directory: str, camera: str | None = None, height: int | None = None, spp: int | None = None, width: int | None = None) -> Any:
        """Render the active camera in both Real-Time Metal Raster AND Hardware Ray-Traced Path Tracer 2.0 to an output directory, returning side-by-side PNG paths and wall-clock millisecond timings.

        output_directory: Directory path where raster.png and pathtracer.png will be saved.
        camera: Optional camera name or UUID.
        height: Image height in pixels (default 300).
        spp: Path tracer samples per pixel (default 16).
        width: Image width in pixels (default 480).
        """
        return self._run('scene_compare_render_modes', {"outputDirectory": output_directory, "camera": camera, "height": height, "spp": spp, "width": width})

    def object_add_cyber_monorail(self, *, glass_material: str | None = None, hull_material: str | None = None, length: float | None = None, name: str | None = None, neon_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None) -> Any:
        """Create an aerodynamic elevated maglev cyber monorail bullet train hovering above its twin-neon guideway track & support pylons (3 material slots: 0=aerospace hull/track, 1=panoramic glass, 2=neon maglev strips).

        glass_material: Material for slot 1 (tinted panoramic windows & nose glass).
        hull_material: Material for slot 0 (aerospace titanium hull & guideway).
        length: Train length in meters (default 16.0).
        name: Object name (default CyberMonorail).
        neon_material: Material for slot 2 (glowing maglev rail & headlight strips).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World position [x, y, z].
        """
        return self._run('object_add_cyber_monorail', {"glassMaterial": glass_material, "hullMaterial": hull_material, "length": length, "name": name, "neonMaterial": neon_material, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def object_add_holo_billboard_tower(self, *, height: float | None = None, name: str | None = None, neon_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, screen_material: str | None = None, steel_material: str | None = None, translation: Vector | None = None) -> Any:
        """Create a towering cyberpunk steel-truss communications pylon with cantilevered neon holographic billboard displays, vertical signage fins & summit aviation beacon (3 material slots: 0=dark truss steel, 1=holographic billboard screen, 2=neon trim/beacon).

        height: Total tower height in meters (default 12.0).
        name: Object name (default HoloBillboardTower).
        neon_material: Material for slot 2 (neon bezel & summit beacon).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        screen_material: Material for slot 1 (holographic display screens).
        steel_material: Material for slot 0 (dark steel truss frame).
        translation: World position [x, y, z].
        """
        return self._run('object_add_holo_billboard_tower', {"height": height, "name": name, "neonMaterial": neon_material, "rotationDegrees": rotation_degrees, "scale": scale, "screenMaterial": screen_material, "steelMaterial": steel_material, "translation": translation})

    def scene_randomize_transforms(self, *, objects: Sequence[str] | None = None, position_jitter: Vector | None = None, prefix: str | None = None, scale_jitter: float | None = None, seed: int | None = None, yaw_jitter_degrees: float | None = None) -> Any:
        """Apply deterministic seeded organic micro-variation (position jitter, Y-axis yaw jitter, and uniform scale variation) to a list or name-prefix of objects in a single undoable batch.

        objects: Optional explicit list of object names or UUIDs.
        position_jitter: Max +/- [dx, dy, dz] meters jitter (default [0.25, 0.0, 0.25]).
        prefix: Optional case-insensitive name prefix to match objects.
        scale_jitter: Max +/- proportional uniform scale factor (default 0.12).
        seed: Deterministic RNG seed (default 42).
        yaw_jitter_degrees: Max +/- yaw rotation jitter in degrees (default 15.0).
        """
        return self._run('scene_randomize_transforms', {"objects": objects, "positionJitter": position_jitter, "prefix": prefix, "scaleJitter": scale_jitter, "seed": seed, "yawJitterDegrees": yaw_jitter_degrees})

    def scene_create_neon_skyline(self, *, beacon_material: str | None = None, count: int | None = None, facade_material: str | None = None, max_height: float | None = None, min_height: float | None = None, name_prefix: str | None = None, seed: int | None = None, span_width: float | None = None, z_position: float | None = None) -> Any:
        """One-click procedural cyberpunk/metropolis city skyline generator: spawns `count` varied stepped megatowers with illuminated `neonRainStreaks` glass curtain facades & rooftop aviation beacons in a single atomic transaction.

        beacon_material: Optional custom rooftop beacon material.
        count: Number of skyline towers (3..24, default 9).
        facade_material: Optional custom facade material (defaults to auto-created NeonRainSkylineGlass).
        max_height: Maximum tower height in meters (default 24.0).
        min_height: Minimum tower height in meters (default 11.0).
        name_prefix: Optional name prefix (default SkylineTower).
        seed: Deterministic layout seed (default 73).
        span_width: Total horizontal skyline span along X in meters (default 46.0).
        z_position: Base Z depth for the skyline backdrop (default -28.0).
        """
        return self._run('scene_create_neon_skyline', {"beaconMaterial": beacon_material, "count": count, "facadeMaterial": facade_material, "maxHeight": max_height, "minHeight": min_height, "namePrefix": name_prefix, "seed": seed, "spanWidth": span_width, "zPosition": z_position})

    def object_add_venetian_palazzo(self, *, height: float | None = None, marble_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, wall_material: str | None = None, width: float | None = None, window_material: str | None = None) -> Any:
        """Create an ornate Venetian Gothic Grand Canal palazzo facade with Istrian limestone plinth, 4-bay central marble loggia arcades, carved balustrade balcony, rooftop merlons & glowing salon windows (3 material slots: 0=fresco stucco, 1=marble arches/trim, 2=glowing windows).

        height: Total palazzo height in meters (default 7.8).
        marble_material: Material for slot 1 (Istrian marble columns, balcony & cornices).
        name: Object name (default VenetianPalazzo).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World position [x, y, z].
        wall_material: Material for slot 0 (fresco stucco walls & roof).
        width: Facade width in meters (default 8.4).
        window_material: Material for slot 2 (glowing warm salon windows).
        """
        return self._run('object_add_venetian_palazzo', {"height": height, "marbleMaterial": marble_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "wallMaterial": wall_material, "width": width, "windowMaterial": window_material})

    def object_add_bell_campanile(self, *, brick_material: str | None = None, height: float | None = None, marble_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, spire_material: str | None = None, translation: Vector | None = None) -> Any:
        """Create a monumental Piazza San Marco Venetian brick bell tower (Campanile) with fluted brick pilasters, open 4-arch marble belfry loggia, bronze bell & pyramidal patinated-copper spire (3 material slots: 0=terracotta brick shaft, 1=marble belfry, 2=copper spire & bronze bell).

        brick_material: Material for slot 0 (terracotta brick shaft).
        height: Total tower height in meters (default 14.8).
        marble_material: Material for slot 1 (marble plinth, belfry & attic).
        name: Object name (default BellCampanile).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        spire_material: Material for slot 2 (patina copper spire & bronze bell).
        translation: World position [x, y, z].
        """
        return self._run('object_add_bell_campanile', {"brickMaterial": brick_material, "height": height, "marbleMaterial": marble_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "spireMaterial": spire_material, "translation": translation})

    def scene_align_objects_row(self, *, axis: Literal["x", "z"] | None = None, gap: float | None = None, objects: Sequence[str] | None = None, prefix: str | None = None, start_coordinate: float | None = None) -> Any:
        """Place a list or name-prefix of objects cleanly shoulder-to-shoulder along the X or Z axis using their exact world bounding boxes with configurable `gap` spacing — eliminates overlaps automatically.

        axis: Row axis: 'x' or 'z' (default 'x').
        gap: Gap in meters between adjacent object bounding boxes (default 0.5).
        objects: Optional explicit ordered list of object names or UUIDs.
        prefix: Optional case-insensitive name prefix to match objects.
        start_coordinate: Optional starting coordinate along the chosen axis (default centered around 0).
        """
        return self._run('scene_align_objects_row', {"axis": axis, "gap": gap, "objects": objects, "prefix": prefix, "startCoordinate": start_coordinate})

    def scene_create_canal_corridor(self, *, canal_width: float | None = None, length: float | None = None, post_material: str | None = None, quay_material: str | None = None, quay_width: float | None = None, water_material: str | None = None) -> Any:
        """One-click Venetian/Amsterdam waterfront corridor builder: creates a shimmering rippled canal water plane, left & right carved stone quays, and striped wooden mooring posts in a single atomic transaction.

        canal_width: Water channel width between quays in meters (default 8.4).
        length: Corridor length along Z in meters (default 44.0).
        post_material: Optional custom mooring post material.
        quay_material: Optional custom quay stone material.
        quay_width: Sidewalk quay width on each side in meters (default 10.0).
        water_material: Optional custom canal water material.
        """
        return self._run('scene_create_canal_corridor', {"canalWidth": canal_width, "length": length, "postMaterial": post_material, "quayMaterial": quay_material, "quayWidth": quay_width, "waterMaterial": water_material})

    def object_add_eiffel_tower(self, *, beacon_material: str | None = None, height: float | None = None, iron_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, trim_material: str | None = None) -> Any:
        """Create an iconic Parisian wrought-iron Eiffel Tower with 4 sweeping exponential lattice piers, grand arches, 2 champagne-lit observation decks, summit lighthouse crown & broadcast spire (3 material slots: 0=wrought iron lattice, 1=gilded arches/trim, 2=glowing champagne lights & beacon).

        beacon_material: Material for slot 2 (champagne deck lights & summit lighthouse beacon).
        height: Total tower height in meters (default 17.5).
        iron_material: Material for slot 0 (wrought iron lattice & spire).
        name: Object name (default EiffelIronTower).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World position [x, y, z].
        trim_material: Material for slot 1 (base footings, decorative arches & deck railings).
        """
        return self._run('object_add_eiffel_tower', {"beaconMaterial": beacon_material, "height": height, "ironMaterial": iron_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "trimMaterial": trim_material})

    def object_add_astral_portal(self, *, chevron_material: str | None = None, name: str | None = None, radius: float | None = None, ring_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, vortex_material: str | None = None) -> Any:
        """Create a monumental carved Stargate/astral ring portal atop a stepped ceremonial dais with 9 gilded chevron housings & a shimmering double-sided quantum aurora energy vortex disc (3 material slots: 0=carved portal ring & dais, 1=gilded chevron housings, 2=quantum aurora plasma vortex).

        chevron_material: Material for slot 1 (gilded chevron housings & step trim).
        name: Object name (default AstralPortal).
        radius: Portal ring radius in meters (default 3.2).
        ring_material: Material for slot 0 (carved portal ring & dais).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World position [x, y, z].
        vortex_material: Material for slot 2 (quantum aurora plasma event horizon).
        """
        return self._run('object_add_astral_portal', {"chevronMaterial": chevron_material, "name": name, "radius": radius, "ringMaterial": ring_material, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "vortexMaterial": vortex_material})

    def scene_auto_compose_hero_shot(self, *, azimuth_degrees: float | None = None, camera_name: str | None = None, color_look: str | None = None, elevation_degrees: float | None = None, focal_length_mm: float | None = None) -> Any:
        """Intelligent AI Cinematographer: computes the visible scene's exact world bounding box, places and activates a golden-ratio 3/4 establishing hero camera with calibrated focal length & focus distance, and enables Cinema AgX post-processing in one call.

        azimuth_degrees: Horizontal camera angle around Y in degrees (default 28.0).
        camera_name: Name for the composed hero camera (default AutoHeroCam).
        color_look: Optional Cinema Color Grading LUT (default kodak2383).
        elevation_degrees: Vertical elevation angle in degrees (default 18.0).
        focal_length_mm: Cinema lens focal length in mm (default 35.0).
        """
        return self._run('scene_auto_compose_hero_shot', {"azimuthDegrees": azimuth_degrees, "cameraName": camera_name, "colorLook": color_look, "elevationDegrees": elevation_degrees, "focalLengthMM": focal_length_mm})

    def scene_export_all_formats(self, *, output_directory: str, allow_loss: Sequence[str] | None = None, base_name: str | None = None, height: int | None = None, spp: int | None = None, width: int | None = None) -> Any:
        """One-click Master Publisher: exports the active scene simultaneously to .macpoly, .glb, .usdz, .obj, and a hardware path-traced .png preview inside the specified output directory.

        output_directory: Destination directory where all 5 master deliverables will be written.
        allow_loss: Approved conversion losses. Review before passing all.
        base_name: Base filename stem (defaults to active document name).
        height: Preview PNG height (default 400).
        spp: Preview PNG path tracer samples per pixel (default 24).
        width: Preview PNG width (default 640).
        """
        return self._run('scene_export_all_formats', {"outputDirectory": output_directory, "allowLoss": allow_loss, "baseName": base_name, "height": height, "spp": spp, "width": width})

    def object_add_inca_sun_temple(self, *, gold_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, stone_material: str | None = None, terrace_material: str | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Create an iconic Machu Picchu curved Torreon Temple of the Sun atop 3 stepped Inca terraces with solstice windows, trapezoidal portal, Intihuatana sundial & beaten 24k gold Inti sun disc (3 material slots: 0=Inca polygonal masonry, 1=terrace/altar stone, 2=beaten sun gold).

        gold_material: Material for slot 2 (beaten 24k sun disc & golden solstice trim).
        height: Total sanctuary height in meters (default 5.6).
        name: Object name (default IncaSunTemple).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        stone_material: Material for slot 0 (curved Inca polygonal granite walls).
        terrace_material: Material for slot 1 (stepped terraces, steps & Intihuatana stone).
        translation: World position [x, y, z].
        width: Base width in meters (default 9.2).
        """
        return self._run('object_add_inca_sun_temple', {"goldMaterial": gold_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "stoneMaterial": stone_material, "terraceMaterial": terrace_material, "translation": translation, "width": width})

    def object_add_rope_bridge(self, *, name: str | None = None, plank_material: str | None = None, rope_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, span: float | None = None, stone_material: str | None = None, translation: Vector | None = None) -> Any:
        """Create an authentic Andean/Himalayan catenary woven-fiber suspension footbridge with twin carved stone anchor towers, sagging handrail ropes, vertical suspenders & weathered timber deck slats (3 material slots: 0=stone towers, 1=timber planks, 2=braided suspension ropes).

        name: Object name (default SuspensionRopeBridge).
        plank_material: Material for slot 1 (weathered timber walkway planks).
        rope_material: Material for slot 2 (braided golden fiber cables & suspenders).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        span: Bridge span in meters (default 14.0).
        stone_material: Material for slot 0 (carved stone anchor towers).
        translation: World position [x, y, z].
        """
        return self._run('object_add_rope_bridge', {"name": name, "plankMaterial": plank_material, "ropeMaterial": rope_material, "rotationDegrees": rotation_degrees, "scale": scale, "span": span, "stoneMaterial": stone_material, "translation": translation})

    def scene_create_terrace_steps(self, *, base_width: float | None = None, grass_material: str | None = None, name_prefix: str | None = None, start_z: float | None = None, tier_depth: float | None = None, tier_height: float | None = None, tiers: int | None = None, wall_material: str | None = None) -> Any:
        """Parametric mountain/garden agricultural terrace builder: spawns `tiers` stacked retaining masonry terraces with emerald grass tops ascending smoothly along -Z in a single atomic transaction.

        base_width: Width of the widest bottom terrace in meters (default 22.0).
        grass_material: Optional top meadow grass material.
        name_prefix: Optional name prefix (default IncaTerrace).
        start_z: Front Z position of the bottom terrace (default 2.0).
        tier_depth: Depth of each step along Z in meters (default 3.2).
        tier_height: Vertical rise per tier in meters (default 0.95).
        tiers: Number of ascending terrace tiers (2..10, default 4).
        wall_material: Optional retaining stone masonry material.
        """
        return self._run('scene_create_terrace_steps', {"baseWidth": base_width, "grassMaterial": grass_material, "namePrefix": name_prefix, "startZ": start_z, "tierDepth": tier_depth, "tierHeight": tier_height, "tiers": tiers, "wallMaterial": wall_material})

    def scene_inspect_material_usage(self, *, limit: int | None = None, match: str | None = None, object: str | None = None, offset: int | None = None) -> Any:
        """List the materials of the scene, or of one object, with their IDs, main values and the objects that use them. Also names materials that nothing uses.

        limit: Most materials to list (1-200, default 100).
        match: Only materials whose name contains this text.
        object: Name or UUID. Only materials of this object and its children.
        offset: Materials to skip, to read on (default 0).
        """
        return self._run('scene_inspect_material_usage', {"limit": limit, "match": match, "object": object, "offset": offset})

    def object_add_petra_treasury(self, *, height: float | None = None, name: str | None = None, portal_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, stone_material: str | None = None, translation: Vector | None = None, trim_material: str | None = None, width: float | None = None) -> Any:
        """Create the iconic Al-Khazneh Petra rose-red rock-cut Nabataean Treasury facade with 6 Corinthian columns, triangular pediment, broken upper pediment & circular tholos urn finial (3 material slots: 0=rose Petra sandstone, 1=carved frieze/capitals, 2=glowing sanctuary portal).

        height: Total facade height in meters (default 11.8).
        name: Object name (default PetraTreasury).
        portal_material: Material for slot 2 (glowing recessed sanctuary chamber).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        stone_material: Material for slot 0 (rose sandstone cliff & columns).
        translation: World position [x, y, z].
        trim_material: Material for slot 1 (carved capitals, pediments & urn).
        width: Facade width in meters (default 11.4).
        """
        return self._run('object_add_petra_treasury', {"height": height, "name": name, "portalMaterial": portal_material, "rotationDegrees": rotation_degrees, "scale": scale, "stoneMaterial": stone_material, "translation": translation, "trimMaterial": trim_material, "width": width})

    def object_add_caravan_tent(self, *, fabric_material: str | None = None, height: float | None = None, lantern_material: str | None = None, name: str | None = None, pole_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Create a royal Silk-Road Bedouin oasis pavilion tent with scalloped tapestry canopy, carved cedar poles, brass finials & glowing hanging lantern (3 material slots: 0=woven tapestry canopy & carpet, 1=cedar poles & brass finials, 2=glowing hanging lantern).

        fabric_material: Material for slot 0 (woven tapestry canopy & floor carpet).
        height: Center mast height in meters (default 3.2).
        lantern_material: Material for slot 2 (glowing hanging oasis lantern).
        name: Object name (default DesertCaravanTent).
        pole_material: Material for slot 1 (cedar poles & brass finials).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World position [x, y, z].
        width: Tent width in meters (default 4.6).
        """
        return self._run('object_add_caravan_tent', {"fabricMaterial": fabric_material, "height": height, "lanternMaterial": lantern_material, "name": name, "poleMaterial": pole_material, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "width": width})

    def scene_purge_unused_materials(self) -> Any:
        """Remove all unreferenced orphan materials from the active scene in a single undoable transaction, returning the exact count and names purged.

        """
        return self._run('scene_purge_unused_materials', {})

    def scene_create_canyon_corridor(self, *, cliff_material: str | None = None, corridor_width: float | None = None, length: float | None = None, sand_material: str | None = None, wall_height: float | None = None) -> Any:
        """One-click Siq / sandstone gorge builder: spawns towering layered left & right canyon cliff walls flanking a wind-rippled desert sand corridor in a single atomic transaction.

        cliff_material: Optional sandstone canyon cliff material.
        corridor_width: Open width between canyon walls in meters (default 14.0).
        length: Corridor length along Z in meters (default 36.0).
        sand_material: Optional desert sand floor material.
        wall_height: Cliff wall height in meters (default 16.0).
        """
        return self._run('scene_create_canyon_corridor', {"cliffMaterial": cliff_material, "corridorWidth": corridor_width, "length": length, "sandMaterial": sand_material, "wallHeight": wall_height})

    def object_add_japanese_teahouse(self, *, height: float | None = None, name: str | None = None, roof_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, shoji_material: str | None = None, timber_material: str | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Create a lakeside Kyoto Zen Chashitsu teahouse raised on cedar pilings with wrap-around engawa veranda, backlit shoji lattice walls & upturned swept irimoya roof (3 material slots: 0=hinoki cedar timber, 1=swept slate roof, 2=backlit shoji lattice screens).

        height: Total roof ridge height in meters (default 4.6).
        name: Object name (default JapaneseTeaHouse).
        roof_material: Material for slot 1 (swept slate pagoda roof).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        shoji_material: Material for slot 2 (backlit shoji paper lattice walls).
        timber_material: Material for slot 0 (cedar pilings, veranda & beams).
        translation: World position [x, y, z].
        width: Teahouse width in meters (default 6.2).
        """
        return self._run('object_add_japanese_teahouse', {"height": height, "name": name, "roofMaterial": roof_material, "rotationDegrees": rotation_degrees, "scale": scale, "shojiMaterial": shoji_material, "timberMaterial": timber_material, "translation": translation, "width": width})

    def object_add_sakura_tree(self, *, accent_material: str | None = None, bark_material: str | None = None, blossom_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None) -> Any:
        """Create a sculptural gnarled Japanese weeping Sakura cherry blossom tree with spreading boughs & lush cloud-like pink blossom clusters (3 material slots: 0=gnarled cherry bark, 1=soft sakura canopy, 2=blush blossom highlights).

        accent_material: Material for slot 2 (blush blossom puff highlights).
        bark_material: Material for slot 0 (gnarled dark cherry bark).
        blossom_material: Material for slot 1 (primary sakura canopy clusters).
        height: Tree height in meters (default 4.8).
        name: Object name (default SakuraCherryTree).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World position [x, y, z].
        """
        return self._run('object_add_sakura_tree', {"accentMaterial": accent_material, "barkMaterial": bark_material, "blossomMaterial": blossom_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def scene_create_stepping_stone_path(self, *, count: int | None = None, curve_amplitude: float | None = None, end: Vector | None = None, material: str | None = None, name_prefix: str | None = None, start: Vector | None = None, stone_radius: float | None = None) -> Any:
        """Create an organic S-curved Zen garden stepping-stone walkway from `start` to `end` with natural seeded stone scale & yaw variation in a single atomic transaction.

        count: Number of stepping stones (3..32, default 9).
        curve_amplitude: Lateral S-curve meander amplitude in meters (default 1.1).
        end: Ending world position [x, y, z] (default [0, 0.05, -6]).
        material: Optional stone material name or UUID.
        name_prefix: Optional name prefix (default SteppingStone).
        start: Starting world position [x, y, z] (default [0, 0.05, 6]).
        stone_radius: Average stone radius in meters (default 0.48).
        """
        return self._run('scene_create_stepping_stone_path', {"count": count, "curveAmplitude": curve_amplitude, "end": end, "material": material, "namePrefix": name_prefix, "start": start, "stoneRadius": stone_radius})

    def scene_set_all_lights_intensity_scale(self, *, multiplier: float) -> Any:
        """Multiply the intensity of every scene light by a scalar factor (0.05..10.0) in a single undoable batch — instant master lighting balance without touching individual lights.

        multiplier: Scalar multiplier applied to all lights' intensity (e.g. 1.25 or 0.75).
        """
        return self._run('scene_set_all_lights_intensity_scale', {"multiplier": multiplier})

    def object_add_fairytale_castle(self, *, gold_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, scale_factor: float | None = None, slate_roof_material: str | None = None, stone_material: str | None = None, translation: Vector | None = None, window_glow_material: str | None = None) -> Any:
        """Create a Neuschwanstein-inspired Bavarian Alpine fairytale palace with fortified stone bastion, gabled banquet Palas wing, Romanesque glowing windows, soaring conical slate needle-spire watchtowers & gilded finials (4 material slots: 0=limestone walls, 1=cobalt slate roof spires, 2=gilded finials, 3=warm glowing windows).

        gold_material: Material for slot 2 (gilded ridge cresting & finials).
        name: Object name (default FairytaleCastle).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        scale_factor: Architectural scale multiplier (0.35..4.0, default 1.0).
        slate_roof_material: Material for slot 1 (conical slate spires & gable roof).
        stone_material: Material for slot 0 (castle limestone & bastion walls).
        translation: World position [x, y, z].
        window_glow_material: Material for slot 3 (glowing Romanesque palace windows & lantern gallery).
        """
        return self._run('object_add_fairytale_castle', {"goldMaterial": gold_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "scaleFactor": scale_factor, "slateRoofMaterial": slate_roof_material, "stoneMaterial": stone_material, "translation": translation, "windowGlowMaterial": window_glow_material})

    def object_add_snowy_pine(self, *, bark_material: str | None = None, foliage_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, snow_material: str | None = None, tiers: int | None = None, translation: Vector | None = None) -> Any:
        """Create a snow-laden Alpine conifer spruce pine with tapered cedar trunk, scalloped evergreen needle skirts & glistening snow caps (3 material slots: 0=cedar bark, 1=evergreen needles, 2=frosted snow caps).

        bark_material: Material for slot 0 (cedar trunk bark).
        foliage_material: Material for slot 1 (evergreen spruce needles).
        height: Tree height in meters (1.8..18.0, default 5.5).
        name: Object name (default SnowyPine).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        snow_material: Material for slot 2 (frosted snow drift caps).
        tiers: Number of scalloped bough tiers (4..8, default 6).
        translation: World position [x, y, z].
        """
        return self._run('object_add_snowy_pine', {"barkMaterial": bark_material, "foliageMaterial": foliage_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "snowMaterial": snow_material, "tiers": tiers, "translation": translation})

    def scene_create_pine_forest(self, *, bark_material: str | None = None, center: Vector | None = None, count: int | None = None, foliage_material: str | None = None, inner_radius: float | None = None, max_height: float | None = None, min_height: float | None = None, name_prefix: str | None = None, outer_radius: float | None = None, seed: int | None = None, snow_material: str | None = None) -> Any:
        """Scatter a deterministic seeded ring/grove of snow-laden Alpine conifer pines around a central clearing (avoiding `innerRadius`) with organic height, yaw & spacing variation in a single atomic transaction (shares instanced mesh for fast GPU path tracing!).

        bark_material: Optional bark material name or UUID.
        center: Forest center [x, y, z] (default [0, 0, 0]).
        count: Number of pine trees (3..64, default 18).
        foliage_material: Optional foliage material name or UUID.
        inner_radius: Central clearing radius kept clear in meters (default 8.0).
        max_height: Maximum tree height in meters (default 7.6).
        min_height: Minimum tree height in meters (default 3.8).
        name_prefix: Optional tree name prefix (default AlpinePine).
        outer_radius: Outer forest radius in meters (default 24.0).
        seed: Deterministic PRNG seed (default 79).
        snow_material: Optional snow cap material name or UUID.
        """
        return self._run('scene_create_pine_forest', {"barkMaterial": bark_material, "center": center, "count": count, "foliageMaterial": foliage_material, "innerRadius": inner_radius, "maxHeight": max_height, "minHeight": min_height, "namePrefix": name_prefix, "outerRadius": outer_radius, "seed": seed, "snowMaterial": snow_material})

    def scene_export_camera_presets_json(self, *, output_path: str | None = None) -> Any:
        """Export all scene cameras (names, active flag, world translation/rotation, focal length, sensor width, f-stop, focus distance) to a deterministic JSON storyboard manifest on disk and return the full camera array inline.

        output_path: Optional destination JSON file path on disk.
        """
        return self._run('scene_export_camera_presets_json', {"outputPath": output_path})

    def object_add_colosseum_arena(self, *, bronze_material: str | None = None, flame_material: str | None = None, name: str | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, stone_material: str | None = None, tiers: int | None = None, translation: Vector | None = None) -> Any:
        """Create a monumental Roman Flavian Colosseum Amphitheatre curved travertine colonnade with 2-4 stacked arched arcade stories, bronze medallions & glowing arena braziers (3 material slots: 0=travertine stone, 1=bronze accents, 2=brazier flames).

        bronze_material: Material for slot 1 (imperial bronze medallions & braziers).
        flame_material: Material for slot 2 (glowing arena brazier fire).
        name: Object name (default ColosseumArena).
        radius: Amphitheatre outer radius in meters (4.0..24.0, default 8.5).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        stone_material: Material for slot 0 (Roman travertine colonnade).
        tiers: Number of stacked arched arcade stories (2..4, default 3).
        translation: World position [x, y, z].
        """
        return self._run('object_add_colosseum_arena', {"bronzeMaterial": bronze_material, "flameMaterial": flame_material, "name": name, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "stoneMaterial": stone_material, "tiers": tiers, "translation": translation})

    def object_add_floating_citadel(self, *, crystal_material: str | None = None, gold_material: str | None = None, marble_material: str | None = None, name: str | None = None, rock_material: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, scale_factor: float | None = None, translation: Vector | None = None) -> Any:
        """Create a levitating fantasy Crystal Spire Citadel perched atop a jagged inverted-pyramid floating sky-island rock mass with marble rotunda colonnade, soaring hexagonal crystal spires & gilded orbital halo rings (4 material slots: 0=floating crag rock, 1=marble rotunda, 2=luminous crystal spires, 3=gilded astral rings).

        crystal_material: Material for slot 2 (soaring cosmic crystal spires).
        gold_material: Material for slot 3 (levitating gilded astral halo rings).
        marble_material: Material for slot 1 (marble rotunda plinth & pillars).
        name: Object name (default FloatingCrystalCitadel).
        rock_material: Material for slot 0 (faceted floating island rock).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        scale_factor: Citadel scale multiplier (0.35..4.0, default 1.0).
        translation: World position [x, y, z].
        """
        return self._run('object_add_floating_citadel', {"crystalMaterial": crystal_material, "goldMaterial": gold_material, "marbleMaterial": marble_material, "name": name, "rockMaterial": rock_material, "rotationDegrees": rotation_degrees, "scale": scale, "scaleFactor": scale_factor, "translation": translation})

    def scene_create_floating_islands(self, *, center: Vector | None = None, count: int | None = None, crystal_material: str | None = None, inner_radius: float | None = None, max_elevation: float | None = None, min_elevation: float | None = None, name_prefix: str | None = None, outer_radius: float | None = None, rock_material: str | None = None, seed: int | None = None) -> Any:
        """Spawn a deterministic seeded archipelago of levitating faceted sky-island rocks crowned with glowing crystal shards orbiting a central point at varied elevations in a single atomic transaction (shares instanced mesh for fast GPU path tracing!).

        center: Archipelago center [x, y, z] (default [0, 6, -12]).
        count: Number of floating islands (3..32, default 9).
        crystal_material: Optional crystal spire material name or UUID.
        inner_radius: Minimum horizontal orbit radius in meters (default 9.0).
        max_elevation: Maximum vertical offset from center.y in meters (default 5.5).
        min_elevation: Minimum vertical offset from center.y in meters (default -2.5).
        name_prefix: Optional name prefix (default SkyIsland).
        outer_radius: Maximum horizontal orbit radius in meters (default 24.0).
        rock_material: Optional rock material name or UUID.
        seed: Deterministic PRNG seed (default 80).
        """
        return self._run('scene_create_floating_islands', {"center": center, "count": count, "crystalMaterial": crystal_material, "innerRadius": inner_radius, "maxElevation": max_elevation, "minElevation": min_elevation, "namePrefix": name_prefix, "outerRadius": outer_radius, "rockMaterial": rock_material, "seed": seed})

    def scene_v8_milestone_report(self) -> Any:
        """Return the live MacPoly V8.0 Grand Milestone capability telemetry & scene readiness report (native MCP tool count, 60 built-in 3D Metal shaders, 18 procedural HDRI domes, self-illuminated shader list, live object/material/light/camera counts & bounds).

        """
        return self._run('scene_v8_milestone_report', {})

    def object_add_triumphal_arch(self, *, gold_material: str | None = None, height: float | None = None, lantern_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, stone_material: str | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Create a monumental triple-bay Roman Triumphal Arch (Arch of Constantine / Arc de Triomphe) with engaged Corinthian columns, carved attic inscription & gilded quadriga chariot crown (3 material slots: 0=marble masonry, 1=gilded gold-leaf accents, 2=warm portal sconces).

        gold_material: Material for slot 1 (gilded bronze plaque, medallions & quadriga).
        height: Total arch height in meters (5.0..22.0, default 9.2).
        lantern_material: Material for slot 2 (warm central portal sconces).
        name: Object name (default TriumphalArch).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        stone_material: Material for slot 0 (marble/travertine piers & attic).
        translation: World position [x, y, z].
        width: Total arch width in meters (6.0..28.0, default 11.5).
        """
        return self._run('object_add_triumphal_arch', {"goldMaterial": gold_material, "height": height, "lanternMaterial": lantern_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "stoneMaterial": stone_material, "translation": translation, "width": width})

    def object_add_overwater_bungalow(self, *, depth: float | None = None, glow_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, thatch_material: str | None = None, timber_material: str | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Create a Bora Bora / Maldives crystal-lagoon Overwater Bungalow villa raised on hardwood pilings with cantilevered sun deck, loungers, steep woven palm-thatch hipped roof & glowing warm interior (3 material slots: 0=teak timber, 1=woven palm thatch, 2=warm interior glass).

        depth: Bungalow deck depth in meters (3.8..14.0, default 6.2).
        glow_material: Material for slot 2 (glowing panoramic villa windows).
        name: Object name (default OverwaterBungalow).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        thatch_material: Material for slot 1 (woven palm-thatch roof & sun loungers).
        timber_material: Material for slot 0 (teak pilings, deck & cabin walls).
        translation: World position [x, y, z].
        width: Bungalow deck width in meters (3.4..12.0, default 5.4).
        """
        return self._run('object_add_overwater_bungalow', {"depth": depth, "glowMaterial": glow_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "thatchMaterial": thatch_material, "timberMaterial": timber_material, "translation": translation, "width": width})

    def scene_create_lagoon_resort_pier(self, *, glow_material: str | None = None, pairs: int | None = None, pier_half_offset: float | None = None, spacing_z: float | None = None, start_z: float | None = None, thatch_material: str | None = None, timber_material: str | None = None) -> Any:
        """Build a Bora Bora crystal-lagoon timber boardwalk pier flanked symmetrically on left and right by instanced Overwater Bungalows facing the turquoise lagoon in a single atomic transaction.

        glow_material: Optional warm villa window material.
        pairs: Number of left/right bungalow pairs along the pier (1..6, default 3).
        pier_half_offset: Lateral offset of bungalows from pier centerline in meters (default 5.6).
        spacing_z: Distance along -Z between bungalow pairs in meters (default 8.8).
        start_z: Starting Z coordinate of the pier (default 6.0).
        thatch_material: Optional woven palm-thatch material.
        timber_material: Optional teak timber material.
        """
        return self._run('scene_create_lagoon_resort_pier', {"glowMaterial": glow_material, "pairs": pairs, "pierHalfOffset": pier_half_offset, "spacingZ": spacing_z, "startZ": start_z, "thatchMaterial": thatch_material, "timberMaterial": timber_material})

    def scene_analyze_lighting_contrast(self) -> Any:
        """Audit scene lighting energy, key-to-ambient contrast ratio, shadow-casting light count, emissive surface count, HDRI exposure & tone-mapping configuration, returning actionable cinema lighting recommendations.

        """
        return self._run('scene_analyze_lighting_contrast', {})

    def object_add_oriental_palace(self, *, depth: float | None = None, dome_material: str | None = None, glow_material: str | None = None, gold_material: str | None = None, height: float | None = None, masonry_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Create a monumental Samarkand / Isfahan Timurid Oriental Iwan Palace Pavilion with soaring pishtaq archway, ribbed turquoise melon dome, twin corner tiled minarets & glowing sanctuary alcoves (4 material slots: 0=limestone masonry, 1=turquoise dome & tile, 2=gilded finials/trim, 3=warm glowing arch interiors).

        depth: Palace depth in meters (5.5..20.0, default 9.5).
        dome_material: Material for slot 1 (ribbed turquoise melon dome & glazed friezes).
        glow_material: Material for slot 3 (warm sanctuary arched portals & lantern windows).
        gold_material: Material for slot 2 (24k gilded finials, balconies & crests).
        height: Palace overall height in meters (7.5..24.0, default 12.5).
        masonry_material: Material for slot 0 (stone masonry, plinth & minarets).
        name: Object name (default OrientalPalace).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World position [x, y, z].
        width: Palace width in meters (8.0..28.0, default 14.0).
        """
        return self._run('object_add_oriental_palace', {"depth": depth, "domeMaterial": dome_material, "glowMaterial": glow_material, "goldMaterial": gold_material, "height": height, "masonryMaterial": masonry_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "width": width})

    def object_add_fantasy_mushroom_tree(self, *, cap_material: str | None = None, cap_radius: float | None = None, glow_material: str | None = None, height: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, stalk_material: str | None = None, translation: Vector | None = None) -> Any:
        """Create a sculpted giant bioluminescent canopy mushroom tree with flared buttress roots, organic S-curved stalk, domed umbrella cap, luminous gills, glowing spore studs & companion baby mushrooms (3 material slots: 0=stalk/roots, 1=canopy cap, 2=luminous gills & spore beads).

        cap_material: Material for slot 1 (domed canopy cap).
        cap_radius: Canopy umbrella cap radius in meters (0.8..7.5, default 2.4).
        glow_material: Material for slot 2 (luminous gills & glowing spore nodules).
        height: Tree height in meters (1.6..16.0, default 5.4).
        name: Object name (default BiolumMushroomTree).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        stalk_material: Material for slot 0 (flared organic stalk & roots).
        translation: World position [x, y, z].
        """
        return self._run('object_add_fantasy_mushroom_tree', {"capMaterial": cap_material, "capRadius": cap_radius, "glowMaterial": glow_material, "height": height, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "stalkMaterial": stalk_material, "translation": translation})

    def scene_create_lantern_garland(self, *, end: Vector, start: Vector, add_point_lights: bool | None = None, lantern_count: int | None = None, lantern_material: str | None = None, lantern_radius: float | None = None, name_prefix: str | None = None, sag: float | None = None) -> Any:
        """String a catenary festoon lantern garland between two 3D world anchor points with configurable sag, glowing lantern count, optional warm point lights & shared instanced lantern geometry in a single atomic transaction.

        end: End anchor [x, y, z] in meters (required).
        start: Start anchor [x, y, z] in meters (required).
        add_point_lights: Add subtle warm point lights along the garland (default true).
        lantern_count: Number of glowing hanging lanterns along the catenary (2..24, default 9).
        lantern_material: Optional glowing emissive lantern material.
        lantern_radius: Lantern globe radius in meters (0.06..0.6, default 0.18).
        name_prefix: Prefix for garland objects (default LanternGarland).
        sag: Midpoint catenary drop sag in meters (0.0..6.0, default 1.1).
        """
        return self._run('scene_create_lantern_garland', {"end": end, "start": start, "addPointLights": add_point_lights, "lanternCount": lantern_count, "lanternMaterial": lantern_material, "lanternRadius": lantern_radius, "namePrefix": name_prefix, "sag": sag})

    def scene_export_turntable_frames_manifest(self, *, path: str, elevation_degrees: float | None = None, frame_count: int | None = None) -> Any:
        """Export a deterministic multi-angle 360-degree turntable orbit camera manifest JSON (positions, targets, lens FOV, bounds & studio metadata) for WebGL, VisionOS, or automated batch rendering pipelines.

        path: Absolute or workspace-relative output JSON path (required).
        elevation_degrees: Camera elevation angle in degrees above horizon (5..70, default 22).
        frame_count: Number of evenly spaced orbit angles (4..72, default 24).
        """
        return self._run('scene_export_turntable_frames_manifest', {"path": path, "elevationDegrees": elevation_degrees, "frameCount": frame_count})

    def object_add_himalayan_stupa(self, *, accent_material: str | None = None, base_width: float | None = None, glow_material: str | None = None, gold_material: str | None = None, height: float | None = None, masonry_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None) -> Any:
        """Create a monumental Nepalese / Tibetan Boudhanath Himalayan Stupa with 3-tier mandala plinth, smooth hemispherical Anda dome, gilded square Harmika tower, 13-stepped golden spire & butter-lamp niches (4 material slots: 0=whitewashed dome/plinth, 1=gilded mandala gold, 2=crimson/turquoise trim, 3=warm butter-lamp glow).

        accent_material: Material for slot 2 (crimson/turquoise frieze accents).
        base_width: Mandala base width in meters (4.5..24.0, default 9.5).
        glow_material: Material for slot 3 (warm butter-lamp niches).
        gold_material: Material for slot 1 (gilded Harmika, 13-step spire & finial).
        height: Overall stupa height in meters (5.5..26.0, default 11.8).
        masonry_material: Material for slot 0 (whitewashed mandala & Anda dome).
        name: Object name (default HimalayanStupa).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        translation: World position [x, y, z].
        """
        return self._run('object_add_himalayan_stupa', {"accentMaterial": accent_material, "baseWidth": base_width, "glowMaterial": glow_material, "goldMaterial": gold_material, "height": height, "masonryMaterial": masonry_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation})

    def object_add_alpine_cable_car(self, *, glass_material: str | None = None, glow_material: str | None = None, height: float | None = None, hull_material: str | None = None, length: float | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, steel_material: str | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Create an iconic Swiss / Matterhorn Panoramic Aerial Gondola Cable Car cabin with curved aluminum hull, panoramic bay windows, steel swan-neck hanger mast, twin cable pulley carriage & warm glowing cabin interior (4 material slots: 0=painted hull, 1=brushed steel hanger/carriage, 2=panoramic glass, 3=warm cabin interior).

        glass_material: Material for slot 2 (panoramic bay window glass).
        glow_material: Material for slot 3 (warm cabin interior glow).
        height: Cabin body height in meters (1.8..4.5, default 2.5).
        hull_material: Material for slot 0 (painted alpine aluminum hull).
        length: Cabin length in meters (2.2..8.0, default 3.6).
        name: Object name (default AlpineCableCar).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        steel_material: Material for slot 1 (brushed steel hanger arm & pulleys).
        translation: World position [x, y, z].
        width: Cabin width in meters (1.6..5.0, default 2.4).
        """
        return self._run('object_add_alpine_cable_car', {"glassMaterial": glass_material, "glowMaterial": glow_material, "height": height, "hullMaterial": hull_material, "length": length, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "steelMaterial": steel_material, "translation": translation, "width": width})

    def scene_create_prayer_flag_canopy(self, *, apex: Vector, anchor_y: float | None = None, flags_per_strand: int | None = None, name_prefix: str | None = None, radius: float | None = None, sag: float | None = None, strand_count: int | None = None) -> Any:
        """String a radiating multi-strand Tibetan / Himalayan 5-element Prayer Flag Canopy (Blue, White, Red, Green, Yellow) fanning gracefully from a central high apex down to surrounding radial anchors in a single atomic transaction.

        apex: Central high spire anchor [x, y, z] in meters (required).
        anchor_y: Height of outer anchor points in meters (default 1.8).
        flags_per_strand: Number of prayer flags per strand (4..18, default 10).
        name_prefix: Prefix for prayer flag objects (default PrayerFlags).
        radius: Horizontal radial span to outer anchors in meters (3.0..28.0, default 10.5).
        sag: Catenary drop sag per strand in meters (default 1.2).
        strand_count: Number of radiating flag strands (3..12, default 6).
        """
        return self._run('scene_create_prayer_flag_canopy', {"apex": apex, "anchorY": anchor_y, "flagsPerStrand": flags_per_strand, "namePrefix": name_prefix, "radius": radius, "sag": sag, "strandCount": strand_count})

    def scene_export_studio_portfolio_html(self, *, output_path: str, height: int | None = None, spp: int | None = None, title: str | None = None, usdz_filename: str | None = None, width: int | None = None) -> Any:
        """Export a self-contained Apple-styled interactive HTML5 Studio Portfolio Page (.html) with an embedded base64 Hardware Path-Traced beauty render, scene geometry/material/shader/HDRI telemetry cards, and optional Apple Quick Look USDZ AR link.

        output_path: Destination .html file path (required).
        height: Embedded render height in px (240..1080, default 720).
        spp: Path tracer samples per pixel (4..128, default 48).
        title: Optional hero title displayed on the portfolio page.
        usdz_filename: Optional companion .usdz filename for Apple Quick Look AR button.
        width: Embedded render width in px (320..1920, default 1280).
        """
        return self._run('scene_export_studio_portfolio_html', {"outputPath": output_path, "height": height, "spp": spp, "title": title, "usdzFilename": usdz_filename, "width": width})

    def object_add_victorian_conservatory(self, *, depth: float | None = None, glass_material: str | None = None, glow_material: str | None = None, height: float | None = None, iron_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, stone_material: str | None = None, translation: Vector | None = None, width: float | None = None) -> Any:
        """Create a monumental Kew Gardens / Crystal Palace Victorian Iron-and-Glass Botanical Conservatory Pavilion with carved limestone dwarf walls, arched wrought-iron rib trusses, central glazed cupola dome, portico & glowing warm botanical interior (4 material slots: 0=stone walls/plinth, 1=wrought iron trusses, 2=crystal conservatory glass, 3=warm interior glow).

        depth: Conservatory depth in meters (6.0..18.0, default 9.0).
        glass_material: Material for slot 2 (crystal skylight glazing).
        glow_material: Material for slot 3 (warm glowing botanical interior).
        height: Overall height in meters (7.0..20.0, default 11.5).
        iron_material: Material for slot 1 (blackened Victorian wrought iron).
        name: Object name (default VictorianConservatory).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        stone_material: Material for slot 0 (limestone plinth & dwarf walls).
        translation: World position [x, y, z].
        width: Conservatory width in meters (10.0..32.0, default 18.0).
        """
        return self._run('object_add_victorian_conservatory', {"depth": depth, "glassMaterial": glass_material, "glowMaterial": glow_material, "height": height, "ironMaterial": iron_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "stoneMaterial": stone_material, "translation": translation, "width": width})

    def object_add_deep_sea_jellyfish(self, *, bell_material: str | None = None, bell_radius: float | None = None, margin_material: str | None = None, name: str | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, tentacle_length: float | None = None, tentacle_material: str | None = None, translation: Vector | None = None) -> Any:
        """Create a sculpted Bioluminescent Abyssal Moon-Jellyfish with scalloped translucent bell dome, luminous radial margin ring, 4 billowing oral arms & 8 waving S-curved trailing tentacles (3 material slots: 0=bell dome, 1=luminous margin & oral arms, 2=trailing tentacles).

        bell_material: Material for slot 0 (bioluminescent translucent bell).
        bell_radius: Bell dome radius in meters (0.35..4.0, default 1.15).
        margin_material: Material for slot 1 (glowing margin ring & oral hood).
        name: Object name (default BiolumJellyfish).
        rotation_degrees: Euler XYZ rotation in degrees.
        scale: Scale [x, y, z].
        tentacle_length: Trailing tentacle length in meters (0.8..9.0, default 3.2).
        tentacle_material: Material for slot 2 (waving trailing tentacles).
        translation: World position [x, y, z].
        """
        return self._run('object_add_deep_sea_jellyfish', {"bellMaterial": bell_material, "bellRadius": bell_radius, "marginMaterial": margin_material, "name": name, "rotationDegrees": rotation_degrees, "scale": scale, "tentacleLength": tentacle_length, "tentacleMaterial": tentacle_material, "translation": translation})

    def scene_create_hanging_botanical_planters(self, *, ceiling_y: float | None = None, count: int | None = None, foliage_material: str | None = None, iron_material: str | None = None, name_prefix: str | None = None, span_x: float | None = None, z_position: float | None = None) -> Any:
        """Create a symmetrical row of Victorian wrought-iron hanging botanical planters with suspension rods, sculptural foliage canopies & warm Edison glow bulbs in a single atomic transaction.

        ceiling_y: Ceiling anchor Y height in meters (default 6.8).
        count: Number of hanging planters in the row (2..12, default 6).
        foliage_material: Optional lush moss/foliage material.
        iron_material: Optional wrought-iron basket/rod material.
        name_prefix: Prefix for planter objects (default HangingPlanter).
        span_x: Total horizontal X span in meters (default 14.0).
        z_position: World Z coordinate of the row (default -5.0).
        """
        return self._run('scene_create_hanging_botanical_planters', {"ceilingY": ceiling_y, "count": count, "foliageMaterial": foliage_material, "ironMaterial": iron_material, "namePrefix": name_prefix, "spanX": span_x, "zPosition": z_position})

    def scene_export_lookboard_contact_sheet(self, *, output_path: str, spp: int | None = None, tile_height: int | None = None, tile_width: int | None = None) -> Any:
        """Render a 2x2 Cinema Film Look A/B/C/D Contact Sheet PNG comparing Kodak 2383 (TL), Fuji Velvia 50 (TR), Golden Hour (BL), and Moonlight Teal (BR) under AgX tone mapping in a single call.

        output_path: Destination 2x2 PNG file path (required).
        spp: Path tracer samples per pixel per tile (4..64, default 24).
        tile_height: Height per quadrant tile in px (90..540, default 270).
        tile_width: Width per quadrant tile in px (160..960, default 480).
        """
        return self._run('scene_export_lookboard_contact_sheet', {"outputPath": output_path, "spp": spp, "tileHeight": tile_height, "tileWidth": tile_width})

    def mesh_poke_faces(self, *, object: str, face_i_ds: Sequence[int] | None = None, offset: float | None = None) -> Any:
        """Blender-parity Poke Faces: inserts a center vertex at each target face centroid (optionally offset along face normal) and fans triangles to boundary edges.

        object: Target mesh object name or UUID.
        face_i_ds: Optional list of face IDs; omit or empty to poke all faces.
        offset: Normal spike offset in meters (default 0.0).
        """
        return self._run('mesh_poke_faces', {"object": object, "faceIDs": face_i_ds, "offset": offset})

    def mesh_shrink_fatten(self, *, distance: float, object: str, vertex_i_ds: Sequence[int] | None = None) -> Any:
        """Blender-parity Shrink/Fatten (Alt+S): displaces target vertices along their smooth vertex normals.

        distance: Displacement distance along vertex normals in meters (+ fattens, - shrinks).
        object: Target mesh object name or UUID.
        vertex_i_ds: Optional list of vertex IDs; omit to affect all vertices.
        """
        return self._run('mesh_shrink_fatten', {"distance": distance, "object": object, "vertexIDs": vertex_i_ds})

    def mesh_smooth_vertices(self, *, object: str, factor: float | None = None, iterations: int | None = None, vertex_i_ds: Sequence[int] | None = None) -> Any:
        """Blender-parity Laplacian Smooth Vertices: relaxes target vertices toward neighbor averages.

        object: Target mesh object name or UUID.
        factor: Smoothing blend factor 0..1 (default 0.5).
        iterations: Iteration count 1..64 (default 4).
        vertex_i_ds: Optional list of vertex IDs; omit to smooth all vertices.
        """
        return self._run('mesh_smooth_vertices', {"object": object, "factor": factor, "iterations": iterations, "vertexIDs": vertex_i_ds})

    def mesh_to_sphere(self, *, object: str, center: Vector | None = None, factor: float | None = None, radius: float | None = None, vertex_i_ds: Sequence[int] | None = None) -> Any:
        """Blender-parity To Sphere / Circularize (Shift+Alt+S): morphs target vertices smoothly toward a sphere of best-fit or explicit radius.

        object: Target mesh object name or UUID.
        center: Optional sphere center in local coordinates.
        factor: Blend factor 0..1 (default 1.0).
        radius: Optional explicit sphere radius in meters.
        vertex_i_ds: Optional list of vertex IDs; omit to morph all vertices.
        """
        return self._run('mesh_to_sphere', {"object": object, "center": center, "factor": factor, "radius": radius, "vertexIDs": vertex_i_ds})

    def mesh_symmetrize(self, *, object: str, axis: Literal["x", "y", "z"] | None = None, positive_to_negative: bool | None = None, weld_tolerance: float | None = None) -> Any:
        """Blender-parity Symmetrize: bisects along an axis plane, keeps the chosen half, mirrors it, and welds center seam vertices.

        object: Target mesh object name or UUID.
        axis: Symmetry axis: 'x', 'y', or 'z' (default 'x').
        positive_to_negative: If true copies +axis to -axis; if false copies -axis to +axis (default true).
        weld_tolerance: Center seam weld tolerance in meters (default 0.0001).
        """
        return self._run('mesh_symmetrize', {"object": object, "axis": axis, "positiveToNegative": positive_to_negative, "weldTolerance": weld_tolerance})

    def mesh_subdivide_faces(self, *, object: str, cuts: int | None = None, face_i_ds: Sequence[int] | None = None) -> Any:
        """Blender-parity Local Subdivide Faces: splits target quad/tri/ngon faces into finer grids while preserving UVs and material slots.

        object: Target mesh object name or UUID.
        cuts: Number of interior edge cuts 1..4 (default 1).
        face_i_ds: Optional list of face IDs; omit to subdivide all faces.
        """
        return self._run('mesh_subdivide_faces', {"object": object, "cuts": cuts, "faceIDs": face_i_ds})

    def mesh_proportional_transform(self, *, object: str, center: Vector | None = None, falloff: Literal["smooth", "linear", "sphere", "sharp"] | None = None, radius: float | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, translation: Vector | None = None, vertex_i_ds: Sequence[int] | None = None) -> Any:
        """Blender-parity Proportional Editing (O): transforms selected or spatially matched vertices with smooth/sphere/linear/sharp soft-selection falloff.

        object: Target mesh object name or UUID.
        center: Local-space center point used to find seed vertex if vertexIDs is omitted (default [0,0,0]).
        falloff: Falloff curve: smooth, linear, sphere, sharp (default smooth).
        radius: Proportional falloff radius in meters (default 1.0).
        rotation_degrees: Local-space Euler rotation delta [rx, ry, rz] in degrees.
        scale: Local-space scale multiplier [sx, sy, sz].
        translation: Local-space translation delta [dx, dy, dz].
        vertex_i_ds: Optional seed vertex IDs; if omitted uses nearest vertex to 'center'.
        """
        return self._run('mesh_proportional_transform', {"object": object, "center": center, "falloff": falloff, "radius": radius, "rotationDegrees": rotation_degrees, "scale": scale, "translation": translation, "vertexIDs": vertex_i_ds})

    def constraint_add(self, *, kind: Literal["childOf", "trackTo", "copyLocation", "copyRotation", "copyScale", "limitLocation", "limitRotation", "orbitAround"], object: str, constraint_id: str | None = None, enabled: bool | None = None, frame: int | None = None, influence: float | None = None, inverse: Literal["set", "keep", "clear"] | None = None, max: Vector | None = None, min: Vector | None = None, offset: Vector | None = None, phase_degrees: float | None = None, radius: float | None = None, speed_degrees_per_second: float | None = None, target_bone: str | None = None, target_object: str | None = None, track_axis: Literal["-Z", "+Z", "+X", "-X", "+Y", "-Y"] | None = None, up_axis: Literal["x", "y", "z"] | None = None, use_x: bool | None = None, use_y: bool | None = None, use_z: bool | None = None) -> Any:
        """Add an object constraint, or edit an existing Child Of by constraintID. Names in the app: trackTo is Aim At, copyLocation is Match Position, copyRotation is Match Rotation, copyScale is Match Scale, childOf is Carried By, limitLocation is Limit Position. For distances, ground and linked movements use object_rule_set.

        kind: Constraint kind.
        object: Constrained object name or UUID.
        constraint_id: Edit the specified Child Of instead of adding one.
        enabled: Enable or mute Child Of.
        frame: Set Inverse at this frame of the active clip (default 0).
        influence: Constraint blend influence 0..1 (default 1.0).
        inverse: Child Of inverse operation. Defaults to set on creation and keep on edit.
        max: Maximum [x,y,z] clamp for limitLocation/limitRotation.
        min: Minimum [x,y,z] clamp for limitLocation/limitRotation.
        offset: World offset [x,y,z] for copyLocation.
        phase_degrees: Initial orbit angle phase in degrees (default 0.0).
        radius: Orbit radius in meters for orbitAround (default 3.0).
        speed_degrees_per_second: Angular velocity in deg/s for orbitAround (default 45.0).
        target_bone: Bone name or UUID. trackTo, orbitAround and the copy kinds follow this bone of the character targetObject, instead of the object itself. To hold an object with a bone, use object_attach_to_bone.
        target_object: Target name or UUID, required for a new Child Of.
        track_axis: Aim axis for trackTo: -Z (default for cameras/lights), +Z, +X, -X, +Y, -Y.
        up_axis: Up axis for trackTo or orbit axis for orbitAround: x, y, z (default y).
        use_x: Follow the target on X (default true).
        use_y: Follow the target on Y (default true).
        use_z: Follow the target on Z (default true).
        """
        return self._run('constraint_add', {"kind": kind, "object": object, "constraintID": constraint_id, "enabled": enabled, "frame": frame, "influence": influence, "inverse": inverse, "max": max, "min": min, "offset": offset, "phaseDegrees": phase_degrees, "radius": radius, "speedDegreesPerSecond": speed_degrees_per_second, "targetBone": target_bone, "targetObject": target_object, "trackAxis": track_axis, "upAxis": up_axis, "useX": use_x, "useY": use_y, "useZ": use_z})

    def constraint_list(self, *, object: str) -> Any:
        """List the constraints and rules of an object, with their settings.

        object: Object name or UUID.
        """
        return self._run('constraint_list', {"object": object})

    def constraint_remove(self, *, constraint_id: str, object: str) -> Any:
        """Remove an Object Constraint from an object by constraint UUID.

        constraint_id: Constraint UUID to remove.
        object: Object name or UUID.
        """
        return self._run('constraint_remove', {"constraintID": constraint_id, "object": object})

    def fcurve_apply_easing(self, *, object: str, preset: Literal["step", "linear", "easeInOut", "easeIn", "easeOut", "overshoot"], clip: str | None = None, property: str | None = None) -> Any:
        """Apply a Blender-parity F-Curve easing preset (step, linear, easeInOut, easeIn, easeOut, overshoot) across keyframes of an animation track.

        object: Animated object name or UUID.
        preset: Easing preset.
        clip: Optional clip name or UUID (defaults to active clip).
        property: Channel property: translation, rotation, scale, lightIntensity, cameraFocalLength (default translation).
        """
        return self._run('fcurve_apply_easing', {"object": object, "preset": preset, "clip": clip, "property": property})

    def fcurve_set_extrapolation(self, *, extrapolation: Literal["constant", "cycle", "pingPong"], object: str, clip: str | None = None, property: str | None = None) -> Any:
        """Set F-Curve extrapolation mode (constant, cycle, pingPong) on an animation track.

        extrapolation: Extrapolation mode.
        object: Animated object name or UUID.
        clip: Optional clip name or UUID (defaults to active clip).
        property: Channel property: translation, rotation, scale, lightIntensity, cameraFocalLength (default translation).
        """
        return self._run('fcurve_set_extrapolation', {"extrapolation": extrapolation, "object": object, "clip": clip, "property": property})

    def object_add_spline_curve(self, *, control_points: Sequence[Vector], bevel_radius: float | None = None, cyclic: bool | None = None, material: str | None = None, name: str | None = None, profile_sides: int | None = None, subdivisions_per_segment: int | None = None, taper_end: float | None = None, taper_start: float | None = None, translation: Vector | None = None) -> Any:
        """Create a smooth 3D Catmull-Rom / Bezier spline tube object with watertight Bishop frames, bevel radius, cyclic closed loop, and optional start/end taper.

        control_points: Array of at least 2 3D control points [[x,y,z], ...].
        bevel_radius: Tube bevel radius in meters (default 0.08).
        cyclic: Close spline into a smooth continuous loop (default false).
        material: Optional material name or UUID.
        name: Object name (default SplineCurve).
        profile_sides: Cross-section sides 3..32 (default 12).
        subdivisions_per_segment: Smoothness subdivisions per control segment 2..32 (default 10).
        taper_end: End radius scale factor (default 1.0).
        taper_start: Start radius scale factor (default 1.0).
        translation: Optional world position [x,y,z].
        """
        return self._run('object_add_spline_curve', {"controlPoints": control_points, "bevelRadius": bevel_radius, "cyclic": cyclic, "material": material, "name": name, "profileSides": profile_sides, "subdivisionsPerSegment": subdivisions_per_segment, "taperEnd": taper_end, "taperStart": taper_start, "translation": translation})

    def object_add_hair_fur(self, *, object: str, count: int | None = None, curl: float | None = None, gravity: float | None = None, keep_base: bool | None = None, length: float | None = None, root_radius: float | None = None, seed: int | None = None, segments: int | None = None) -> Any:
        """Attach a live non-destructive Procedural Hair / Fur / Grass Strand Grooming modifier (#14) to any mesh object.

        object: Host mesh object name or UUID.
        count: Strand count 4..2500 (default 320).
        curl: Organic wave/curl amplitude (default 0.14).
        gravity: Downward gravity droop strength (default 0.28).
        keep_base: Keep host emitter surface visible underneath strands (default true).
        length: Strand length in meters (default 0.45).
        root_radius: Base radius of each strand in meters (default 0.025).
        seed: Deterministic random seed (default 42).
        segments: Segments per strand 2..8 (default 4).
        """
        return self._run('object_add_hair_fur', {"object": object, "count": count, "curl": curl, "gravity": gravity, "keepBase": keep_base, "length": length, "rootRadius": root_radius, "seed": seed, "segments": segments})

    def object_add_particle_emitter(self, *, object: str, count: int | None = None, gravity: float | None = None, keep_base: bool | None = None, lifetime: float | None = None, particle_size: float | None = None, preset: Literal["fountain", "sparks", "snow", "embers", "fireflies"] | None = None, seed: int | None = None, speed: float | None = None, spread_degrees: float | None = None) -> Any:
        """Attach a Particle Loop modifier: a ready-made loop (fountain, sparks, snow, embers, fireflies) that ignores forces, wind and obstacles. For particles that react to the scene use object_particles.

        object: Emitter mesh object name or UUID.
        count: Particle count 4..1200 (default 180).
        gravity: Vertical gravity acceleration m/s^2 (default -9.8).
        keep_base: Keep emitter base geometry visible (default false).
        lifetime: Particle lifetime in seconds (default 2.4).
        particle_size: Particle radius in meters (default 0.09).
        preset: Particle physics preset.
        seed: Deterministic random seed (default 101).
        speed: Initial emission velocity in m/s (default 3.4).
        spread_degrees: Emission cone half-angle in degrees (default 28).
        """
        return self._run('object_add_particle_emitter', {"object": object, "count": count, "gravity": gravity, "keepBase": keep_base, "lifetime": lifetime, "particleSize": particle_size, "preset": preset, "seed": seed, "speed": speed, "spreadDegrees": spread_degrees})

    def constraint_add_follow_path(self, *, object: str, align_to_tangent: bool | None = None, control_points: Sequence[Vector] | None = None, curve_object: str | None = None, cyclic: bool | None = None, phase: float | None = None, speed: float | None = None) -> Any:
        """Attach a live editable curve or Catmull-Rom spline constraint to any camera, light, or mesh object.

        object: Object or camera name or UUID.
        align_to_tangent: Align object -Z forward along spline tangent (default true).
        control_points: Array of 3D path control points.
        curve_object: Follow a live editable curve by name or UUID. Supply either this or controlPoints.
        cyclic: Loop path continuously (default true).
        phase: Starting normalized path offset 0..1 (default 0.0).
        speed: Normalized path speed in loops per second (default 0.25).
        """
        return self._run('constraint_add_follow_path', {"object": object, "alignToTangent": align_to_tangent, "controlPoints": control_points, "curveObject": curve_object, "cyclic": cyclic, "phase": phase, "speed": speed})

    def mesh_sculpt_filter(self, *, filter: Literal["smooth", "inflate", "sharpen", "relax", "surfaceNoise"], object: str, iterations: int | None = None, seed: int | None = None, strength: float | None = None) -> Any:
        """Apply a Blender-parity Global Sculpt Mesh Filter (smooth, inflate, sharpen, relax, surfaceNoise) respecting per-vertex masks.

        filter: Sculpt filter kind.
        object: Target mesh object name or UUID.
        iterations: Filter iterations 1..24 (default 2).
        seed: Noise seed for surfaceNoise (default 17).
        strength: Filter strength (default 0.25; negative deflates for inflate).
        """
        return self._run('mesh_sculpt_filter', {"filter": filter, "object": object, "iterations": iterations, "seed": seed, "strength": strength})

    def sculpt_radial_mandala(self, *, brush: Literal["draw", "smooth", "grab", "inflate", "mask", "crease", "pinch", "clayStrips", "flatten", "snakeHook", "twist", "elasticGrab", "scrape", "clothFold"], object: str, points: Sequence[Vector], invert: bool | None = None, radial_axis: Literal["x", "y", "z"] | None = None, radial_count: int | None = None, radius: float | None = None, strength: float | None = None) -> Any:
        """Apply an N-fold Radial Symmetry sculpted stroke pattern using the earlier 14 sculpt brushes (draw, smooth, grab, inflate, mask, crease, pinch, clayStrips, flatten, snakeHook, twist, elasticGrab, scrape, clothFold).

        brush: One of 14 Pro Sculpt Brushes.
        object: Target mesh object name or UUID.
        points: Stroke path points in world space.
        invert: Invert brush direction (default false).
        radial_axis: Radial symmetry axis: x, y, z (default y).
        radial_count: N-fold radial symmetry copies 1..16 (default 8).
        radius: Brush radius in meters (default 0.35).
        strength: Brush strength 0.05..1.0 (default 0.65).
        """
        return self._run('sculpt_radial_mandala', {"brush": brush, "object": object, "points": points, "invert": invert, "radialAxis": radial_axis, "radialCount": radial_count, "radius": radius, "strength": strength})

    def render_aov_passes(self, *, output_directory: str, compositor_preset: str | None = None, height: int | None = None, spp: int | None = None, width: int | None = None) -> Any:
        """Hardware ray-trace the current scene and export Beauty, Albedo AOV, Normal AOV, Depth AOV, and an optional Composited PNG into an output directory in one call. The preset here grades files only. For the finished look of the project itself, with changeable steps, use composite_graph.

        output_directory: Directory path to write beauty.png, albedo.png, normal.png, depth.png, and composited.png.
        compositor_preset: Optional compositor preset: default, tealorange, crisp, dreamy, noir.
        height: Render height px (default 540).
        spp: Path tracer samples per pixel (default 32).
        width: Render width px (default 960).
        """
        return self._run('render_aov_passes', {"outputDirectory": output_directory, "compositorPreset": compositor_preset, "height": height, "spp": spp, "width": width})

    def compositor_apply_graph(self, *, input_path: str, output_path: str, preset: str | None = None) -> Any:
        """Apply a Post-Render Node Compositor preset or custom node chain (colorBalance, hueSaturation, glareBloom, sharpen, lensDistortion, vignette, exposureContrast) to an input PNG and write the composited PNG. It changes a file, not the project. For the finished look of the project itself, with changeable steps, use composite_graph.

        input_path: Source PNG file path.
        output_path: Destination composited PNG file path.
        preset: Preset name: default, tealorange, crisp, dreamy, noir (default tealorange).
        """
        return self._run('compositor_apply_graph', {"inputPath": input_path, "outputPath": output_path, "preset": preset})

    def geonodes_add_v95_preset(self, *, object: str, preset: Literal["helixSpline", "spikedTorus", "grassyGrid"]) -> Any:
        """Attach a V9.5 Blender-parity procedural Geometry Node graph using new V9.5 nodes (helixSpline, spikedTorus, grassyGrid) onto an object.

        object: Target mesh object name or UUID.
        preset: Preset graph: helixSpline, spikedTorus, or grassyGrid.
        """
        return self._run('geonodes_add_v95_preset', {"object": object, "preset": preset})

    def scene_blender_parity_report(self) -> Any:
        """List MacPoly capability counts for modifiers, sculpt brushes, constraints, geometry/shader/compositor nodes, AOVs, shaders, HDRI domes, and MCP tool count.

        """
        return self._run('scene_blender_parity_report', {})

    def character_studio_bake(self, *, clip: str, controls: Mapping[str, Any], joint: str, skeleton: str) -> Any:
        """Bake one free dynamic bone into a separate take on the script's copy. Supply partial controls or {} for existing settings or defaults.

        clip: Source clip name or UUID. The original stays unchanged.
        joint: Free leaf joint name or UUID.
        skeleton: Armature name or UUID.
        """
        return self._run('character_studio_bake', {"clip": clip, "controls": controls, "joint": joint, "skeleton": skeleton})

    def character_studio_add(self, *, portrait: str | None = None, recipe: Mapping[str, Any] | None = None, translation: Vector | None = None) -> Any:
        """Insert a Studio recipe or fit a body to an editable portrait on the script's scene copy.

        portrait: Unbound portrait mesh name or UUID, such as Head II. Omit the recipe for a fitted walking body. Without a portrait, a recipe is required.
        recipe: Complete editable draft returned by character_studio_recipe or character_studio_open.
        translation: Floor position in meters. Defaults to the origin for a portrait and open floor space for a new figure.
        """
        return self._run('character_studio_add', {"portrait": portrait, "recipe": recipe, "translation": translation})

    def character_studio_edit(self, *, character: str, age: float | None = None, cranial_depth_mm: float | None = None, face: Mapping[str, Any] | None = None, front_photo: str | None = None, groom: Mapping[str, Any] | None = None, hair_children: int | None = None, hair_clump: float | None = None, hair_flyaways: float | None = None, hair_luster: float | None = None, hair_roots: str | None = None, hair_tips: str | None = None, height_meters: float | None = None, iris_color: Vector | None = None, lip_gloss: float | None = None, lip_tint: float | None = None, performance: Mapping[str, Any] | None = None, portrait: Mapping[str, Any] | None = None, profile_photo: str | None = None, relight_skin: bool | None = None, skin_light_mode: Literal["source", "even", "detail", "softLids"] | None = None, skin_tone: float | None = None, weights: Mapping[str, Any] | None = None) -> Any:
        """Edit a scene character, relight Head II skin or fit a pair of reference pictures to a Head II portrait or Iona on the script's copy. Returns before and after values.

        character: Body or armature name or UUID. Inspection, paired photo fitting and skin relighting also accept a Head II mesh name or portraitID from character_studio_inspect.
        age: Iona scene portrait only. Relative aging from -1 (younger) to 1 (older). Zero restores the fitted look. Omit to preserve.
        cranial_depth_mm: Iona scene portrait only. Bare head depth at the brow, 184–210 mm. Moves fitted hair with the skull. Review separately from procedural face edits.
        front_photo: Front scene_reference_picture name or UUID. Pair with profilePhoto to fit four editable shapes on a standalone or attached Head II portrait, or on Iona. Review fitting alone.
        groom: Style all hair layers on a fitted Head II character together. Omit values to preserve them. Review separately from other edits.
        hair_children: Iona strand portrait only. Added fibers per combed guide, from 0 to the strand budget in face.hairMaxChildren.
        hair_clump: Iona strand portrait only. Group ends together from 0 (open) to 1 (tight).
        hair_flyaways: Iona strand portrait only. Variation along the loose fibers from 0 to 1.
        hair_luster: Iona strand portrait only. Relative finish from -1 (matte) to 1 (silky).
        hair_roots: Fitted strand hair. Multiply the current palette at the roots by this sRGB #RRGGBB tint, white for unchanged. Omit to keep.
        hair_tips: Fitted strand hair. Multiply the current palette at the tips by this sRGB #RRGGBB tint, white for unchanged. Omit to keep.
        height_meters: Target height of the base mesh from 0.1 to 20 meters. Uniformly scales the body and its rig about the body origin.
        iris_color: Iona scene portrait with optical eyes only. Linear RGB components from 0 to 1. Preserves the iris texture, pupil and cornea. Omit to keep.
        lip_gloss: Fitted Iona lips. Relative gloss from -1 (matte) to 1 (glossy). Zero restores the original finish. Omit to preserve.
        lip_tint: Fitted Iona lips. Relative pigment from -1 (pale) to 1 (rose). Zero restores the underlying color. Omit to preserve.
        performance: Create and select an editable copy of the fitted portrait’s active performance. Request separately from other edits. Give a nonzero control or speech cues.
        portrait: Fitted Head II character. Change any available state.portrait sliders from -1 to 1. Zero restores that slider's starting appearance. Omit to preserve.
        profile_photo: Side reference picture name or UUID for frontPhoto. Use a full left or right profile. Fitting replaces four photo shapes. Adjust each with shape_key_set_weight on the portrait mesh.
        relight_skin: Legacy toggle. True selects even from source, false restores source. Review separately with character only.
        skin_light_mode: Head II skin. Review separately with character only. Source restores original color, even softens baked shadows, detail preserves freckles and eyelid contrast, softLids softens lid shadows on the Detail texture. Inspect state.skinLightMode first.
        skin_tone: Iona scene portrait only. Relative pigmentation from -1 (deeper) to 1 (lighter). Zero restores the fitted color. Omit to preserve.
        weights: Shape key weights by exact name or UUID. For Iona, inspect state.face.sculpt for available regional names and ranges. Example {"jawOpen":0.25}.
        """
        return self._run('character_studio_edit', {"character": character, "age": age, "cranialDepthMM": cranial_depth_mm, "face": face, "frontPhoto": front_photo, "groom": groom, "hairChildren": hair_children, "hairClump": hair_clump, "hairFlyaways": hair_flyaways, "hairLuster": hair_luster, "hairRoots": hair_roots, "hairTips": hair_tips, "heightMeters": height_meters, "irisColor": iris_color, "lipGloss": lip_gloss, "lipTint": lip_tint, "performance": performance, "portrait": portrait, "profilePhoto": profile_photo, "relightSkin": relight_skin, "skinLightMode": skin_light_mode, "skinTone": skin_tone, "weights": weights})
