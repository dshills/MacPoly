"""Blender half of Scripts/geometry_bridge.py. Run under factory settings without auto-exec."""
import json
import math
from pathlib import Path
import re
import struct
import sys

import bpy
from mathutils import Vector


class Modifier:
    def __init__(self, host, row):
        self.host = host
        self.tree = bpy.data.node_groups.new("MacPoly • " + host.name, "GeometryNodeTree")
        self.tree.is_modifier = True
        self.mod = host.modifiers.new("MacPoly • " + row["kind"].title(), "NODES")
        interface = self.tree.interface
        interface.new_socket(name="Geometry", in_out="OUTPUT", socket_type="NodeSocketGeometry")
        interface.new_socket(name="Geometry", in_out="INPUT", socket_type="NodeSocketGeometry")
        sockets = {}
        for key, c in row["controls"].items():
            socket = {"int": "NodeSocketInt", "float": "NodeSocketFloat", "bool": "NodeSocketBool"}[c["kind"]]
            s = interface.new_socket(name=c["name"], in_out="INPUT",
                                     socket_type=socket)
            s.force_non_field = True
            s.description = f"MacPoly • {key}"
            if c["kind"] != "bool":
                s.min_value, s.max_value = c["minimum"], c["maximum"]
            s.default_value = c["value"]
            sockets[key] = s.identifier
        self.mod.node_group = self.tree
        self.tree["mp_interface"] = json.dumps(sockets)
        self.tree["mp_graph"] = row["graph"]
        self.group = self.tree.nodes.new("NodeGroupInput")
        self.base = self.group.outputs["Geometry"]
        outputs = {socket.identifier: socket for socket in self.group.outputs}
        self.inputs = {k: outputs[identifier] for k, identifier in sockets.items()}

    def plug(self, socket, value):
        if isinstance(value, bpy.types.NodeSocket):
            self.tree.links.new(value, socket)
        else:
            socket.default_value = value

    def node(self, kind, args, output=0, **props):
        n = self.tree.nodes.new(kind if kind.startswith("Shader") else "GeometryNode" + kind)
        for key, value in props.items():
            setattr(n, key, value)
        for key, value in args.items():
            self.plug(n.inputs[key], value)
        return n.outputs[output]

    def join(self, *items):
        result = self.node("JoinGeometry", {})
        for item in items:
            self.plug(result.node.inputs[0], item)
        return result

    def move(self, shape, translation, rotation=(0, 0, 0)):
        return self.node("Transform", {"Geometry": shape, "Translation": translation, "Rotation": rotation})

    def xyz(self, x=0, y=0, z=0):
        return self.node("ShaderNodeCombineXYZ", {0: x, 1: y, 2: z})

    def calc(self, op, a, b=0):
        return self.node("ShaderNodeMath", {0: a, 1: b}, operation=op)

    def mul(self, a, b):
        return self.calc("MULTIPLY", a, b)

    def paint(self, geom, title, color):
        mat = bpy.data.materials.new(title)
        mat.diffuse_color = color
        return self.node("SetMaterial", {"Geometry": geom, "Material": mat})

    def finish(self, geometry):
        end = self.tree.nodes.new("NodeGroupOutput")
        self.plug(end.inputs[0], geometry)
        # Align connected nodes in columns, reserving room for the visible sockets.
        depth = {self.group: 0}
        def column(n):
            if n not in depth:
                previous = [column(link.from_node) for s in n.inputs for link in s.links]
                depth[n] = 1 + max(previous, default=0)
            return depth[n]
        offsets = {}
        for n in self.tree.nodes:
            x = column(n)
            y = offsets.get(x, 0)
            n.location = (240 * x, y)
            n.width = 176
            for s in n.inputs:
                if not s.is_linked and not s.is_multi_input:
                    s.hide = True
            offsets[x] = y - 160 - 24 * (sum(s.is_linked for s in n.inputs) + len(n.outputs))
        self.host.update_tag()


def radial(g, *, realize=False):
    """Keep the source mesh in the group input so edits and materials follow every copy."""
    v = g.inputs
    index = g.node("InputIndex", {})
    step = g.calc("DIVIDE", v["sweep"], v["count"])
    degrees = g.calc("ADD", v["start"], g.mul(index, step))
    theta = g.mul(degrees, math.pi / 180)
    radius = g.calc("ADD", v["radius"], g.mul(index, v["spread"]))
    # MacPoly (x, y, z) becomes (x, -z, y) in Blender.
    position = g.xyz(g.mul(radius, g.calc("COSINE", theta)), g.mul(radius, g.calc("SINE", theta)),
                     g.mul(index, v["rise"]))
    points = g.node("MeshLine", {"Count": v["count"]})
    places = g.node("SetPosition", {"Geometry": points, "Position": position})
    angle = g.node("Switch", {"Switch": v["facing"], "True": theta, "False": 0.}, input_type="FLOAT")
    scale = g.xyz(v["size"], v["size"], v["size"])
    instances = g.node("InstanceOnPoints", {"Points": places, "Instance": g.base,
                                            "Rotation": g.xyz(z=angle), "Scale": scale})
    g.finish(g.node("RealizeInstances", {"Geometry": instances}) if realize else instances)


def vine(g):
    # All host-specific geometry lives on the object. Sharing the modifier
    # tree lets artists edit the field network once and vary each instance.
    v = g.inputs
    path = g.node("MeshToCurve", {"Mesh": g.base})
    length = g.node("CurveLength", {"Curve": path})
    def count(spacing):
        steps = g.calc("ROUND", g.calc("DIVIDE", length, spacing))
        return g.calc("MAXIMUM", 2, g.calc("ADD", steps, 1))
    even = g.node("ResampleCurve", {"Curve": path, "Count": count(.1)})
    t = g.node("SplineParameter", {}, "Factor")
    smooth = g.mul(g.mul(t, t), g.calc("SUBTRACT", 3, g.mul(2, t)))
    radius = g.mul(v["thickness"], g.calc("SUBTRACT", 1, g.mul(v["taper"], smooth)))
    profile = g.node("CurvePrimitiveCircle", {"Resolution": 10, "Radius": 1.})
    tube = g.node("CurveToMesh", {"Curve": even, "Profile Curve": profile, "Scale": radius, "Fill Caps": True})
    tube = g.paint(tube, "Stem", (.105, .235, .067, 1))
    points = g.node("CurveToPoints", {"Curve": path, "Count": count(v["leaf-spacing"])})
    ball = g.node("MeshUVSphere", {"Segments": 8, "Rings": 6})
    leaf = g.node("Transform", {"Geometry": ball, "Translation": (0, .95, 0), "Scale": (.42, 1, .08)})
    leaf = g.paint(leaf, "Leaves", (.27, .53, .073, 1))
    def random(low, high, channel):
        n = g.tree.nodes.new("FunctionNodeRandomValue")
        n.data_type = 'FLOAT'
        for key, value in [("Min", low), ("Max", high), ("Seed", v["seed"])]:
            g.plug(next(s for s in n.inputs if s.enabled and s.name == key), value)
        # Keep random size independent of the azimuth.
        g.plug(n.inputs["ID"], g.calc("ADD", g.node("InputIndex", {}), channel))
        return next(s for s in n.outputs if s.enabled)
    size = random(.08, .14, 0)
    leaves = g.node("InstanceOnPoints", {"Points": points, "Instance": leaf,
                  "Rotation": points.node.outputs["Rotation"], "Scale": g.xyz(size, size, size)})
    angle = random(0, math.tau, 941)
    if "leaf-spiral" in v:
        step = v["leaf-spiral"]
        ordered = g.mul(g.node("InputIndex", {}), g.mul(step, math.pi / 180))
        angle = g.node("Switch", {"Switch": g.calc("GREATER_THAN", step, 0),
                                  "False": angle, "True": ordered}, input_type="FLOAT")
    rotation = g.xyz(g.mul(v["leaf-lean"], math.pi / 180), 0, angle)
    leaves = g.node("RotateInstances", {"Instances": leaves, "Rotation": rotation, "Local Space": True})
    g.finish(g.node("Switch", {"Switch": v["leaves"], "False": tube, "True": g.join(tube, leaves)},
                    input_type="GEOMETRY"))


def fence(g, posts):
    if len(posts) < 2:
        raise ValueError("Fence needs one open path with at least two points")
    # Follow the actual source curve sampled by MacPoly, in local metres.
    mesh = bpy.data.meshes.new("Fence path")
    mesh.from_pydata([p.location[:] for p in posts], [(i, i+1) for i in range(len(posts)-1)], [])
    original = g.host.active_material
    g.host.data = mesh
    v = g.inputs
    path = g.node("MeshToCurve", {"Mesh": g.base})
    length = g.node("CurveLength", {"Curve": path})
    steps = g.calc("ROUND", g.calc("DIVIDE", length, v["spacing"]))
    count = g.calc("MAXIMUM", 2, g.calc("ADD", steps, 1))
    points = g.node("CurveToPoints", {"Curve": path, "Count": count})
    post = g.node("MeshCylinder", {"Vertices": 10, "Radius": v["post"], "Depth": v["height"]})
    upright = g.move(post, g.xyz(z=g.mul(v["height"], .5)))
    def timber(geometry, title, color):
        if original:
            return g.node("SetMaterial", {"Geometry": geometry, "Material": original})
        return g.paint(geometry, title, color)

    row = g.node("InstanceOnPoints", {"Points": points,
                                      "Instance": timber(upright, "Posts", (.27, .12, .047, 1))})
    profile = g.node("CurvePrimitiveCircle", {"Resolution": 8, "Radius": v["rail"]})
    bar = g.node("CurveToMesh", {"Curve": path, "Profile Curve": profile, "Fill Caps": True})
    rails = [g.move(bar, g.xyz(z=g.mul(v["height"], share))) for share in (.45, .9)]
    g.finish(g.join(row, timber(g.join(*rails), "Rails", (.56, .30, .12, 1))))


def scatter(g, stones, row):
    if len(stones) != row["controls"]["count"]["maximum"]:
        raise ValueError("Scatter requires a surface separated from its obstacle at zero clearance")
    carrier = bpy.data.meshes.new("Ordered scatter points")
    carrier.from_pydata([s.location[:] for s in stones], [], [])
    rotation = carrier.attributes.new("mp_rotation", "FLOAT_VECTOR", "POINT")
    for r, s in zip(rotation.data, stones):
        r.vector = s.matrix_local.to_euler()
    scale = carrier.attributes.new("mp_variation", "FLOAT", "POINT")
    for r, s in zip(scale.data, stones):
        r.value = min(1, max(0, s.scale.x - 1))

    def source(name, mesh):
        obj = bpy.data.objects.new(name, mesh)
        bpy.context.collection.objects.link(obj)
        obj.hide_render = True
        obj.hide_set(True)
        return g.node("ObjectInfo", {"Object": obj}, "Geometry")

    candidates = source("Stone sites", carrier)
    pebble = source("Stone", stones[0].data)
    obstacle = bpy.data.objects[row["avoid"]]
    avoid = g.node("ObjectInfo", {"Object": obstacle}, "Geometry", transform_space="RELATIVE")
    distance = g.node("Proximity", {"Geometry": avoid}, "Distance")
    v = g.inputs
    clear = g.calc("GREATER_THAN", distance, v["clearance"])
    within = g.calc("LESS_THAN", g.node("InputIndex", {}), v["count"])
    turn = g.node("InputNamedAttribute", {"Name": "mp_rotation"}, data_type="FLOAT_VECTOR")
    variation = g.node("InputNamedAttribute", {"Name": "mp_variation"}, data_type="FLOAT")
    delta = g.calc("MAXIMUM", 0, g.calc("SUBTRACT", v["largest"], v["smallest"]))
    radius = g.calc("ADD", v["smallest"], g.mul(variation, delta))
    placed = g.node("InstanceOnPoints", {"Points": candidates, "Selection": g.mul(clear, within),
                                          "Instance": pebble, "Scale": radius, "Rotation": turn})
    g.finish(g.join(g.base, placed))


def building(g, row):
    v = g.inputs
    colors = row["colors"]
    def block(dimensions, title, color):
        return g.paint(g.node("MeshCube", {"Size": g.xyz(*dimensions)}), title, colors[color])
    tall = g.mul(v["floors"], v["height"])
    center = g.mul(tall, .5)
    shell = block((v["width"], v["depth"], tall), "Masonry", "wallColor")
    roof = block((g.calc("ADD", v["width"], .36), g.calc("ADD", v["depth"], .36), .28),
                 "Roof", "roofColor")
    sill = block((g.calc("ADD", v["windowWidth"], .18), .16, g.calc("ADD", v["windowHeight"], .18)),
                 "Trim", "trimColor")
    pane = block((v["windowWidth"], .20, v["windowHeight"]), "Glass", "glassColor")
    window = g.join(sill, pane)
    walls = [g.move(shell, g.xyz(z=center)), g.move(roof, g.xyz(z=tall))]
    # One point per cell, including when there is just one floor or bay.
    for side in (False, True):
        width, depth, bays = ((v["depth"], v["width"], v["side"]) if side
                              else (v["width"], v["depth"], v["front"]))
        grid = g.node("MeshGrid", {"Size X": width, "Size Y": tall,
                                   "Vertices X": g.calc("ADD", bays, 1),
                                   "Vertices Y": g.calc("ADD", v["floors"], 1)})
        cells = g.node("MeshToPoints", {"Mesh": grid}, mode="FACES")
        upright = g.move(cells, g.xyz(z=center), (math.pi/2, 0, 0))
        windows = g.node("InstanceOnPoints", {"Points": upright, "Instance": window})
        for direction in (-.5, .5):
            offset = g.mul(depth, direction)
            origin = g.xyz(x=offset) if side else g.xyz(y=offset)
            walls.append(g.move(windows, origin, (0, 0, math.pi/2 if side else 0)))
    g.finish(g.join(*walls))


def connections(tree):
    # Track endpoints independently of node labels, positions and link order.
    # A disconnected new input has no links and cannot change these bindings.
    return sorted([link.from_node.get("mp_node", -1), link.from_socket.identifier,
                   link.to_node.get("mp_node", -1), link.to_socket.identifier, link.is_muted]
                  for link in tree.links)


def make_ring(key, row):
    """Rebuild from the verified native profile for both export and return."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.mesh.primitive_cube_add(size=2, calc_uvs=False)
    obj = bpy.context.object
    obj.name = row["name"]
    obj["mp_object"] = key

    def group(name):
        g = Modifier(obj, row)
        g.tree.name = name
        g.tree["mp_group"] = row["groups"].get(name, row["graph"])
        return g

    def embed(parent, child):
        node = parent.tree.nodes.new("GeometryNodeGroup")
        node.node_tree = child.tree
        parent.plug(node.inputs["Geometry"], parent.base)
        sockets = {s.identifier: s for s in node.inputs}
        for k, identifier in json.loads(child.tree["mp_interface"]).items():
            parent.plug(sockets[identifier], parent.inputs[k])
        obj.modifiers.remove(child.mod)
        return node.outputs[0]

    ring = group("Ring")
    radial(ring, realize=True)
    outer = group("Marked Ring")
    placed = embed(outer, ring)
    height = outer.node("ShaderNodeSeparateXYZ", {0: outer.node("InputPosition", {})}, output="Z")
    outer.finish(outer.node("StoreNamedAttribute", {"Geometry": placed, "Name": "height_m", "Value": height},
                            domain="FACE", data_type="FLOAT"))
    root = group("Radial Array")
    root.finish(embed(root, outer))
    for g in (root, outer, ring):
        for index, node in enumerate(g.tree.nodes):
            node["mp_node"] = index
    bpy.context.view_layer.update()
    return obj


def ring_tree(tree):
    # mp_node only indexes endpoints. Check the full node list and every link
    # against a new tree from MacPoly, never against a hash stored in the blend.
    sockets = [(s.identifier, s.name, s.in_out, s.socket_type,
                getattr(s, "force_non_field", None), getattr(s, "default_value", None),
                getattr(s, "min_value", None), getattr(s, "max_value", None))
               for s in tree.interface.items_tree if s.item_type == "SOCKET"]
    nodes = {}
    for node in tree.nodes:
        index = node.get("mp_node")
        if type(index) is not int or index in nodes:
            raise ValueError("Missing or duplicate nested ring node identity.")
        settings = {k: getattr(node, k) for k in ("operation", "mode", "input_type", "data_type", "domain",
                                                  "use_clamp", "count_mode", "is_active_output") if hasattr(node, k)}
        defaults = {}
        for s in node.inputs:
            if not s.is_linked and hasattr(s, "default_value"):
                value = s.default_value
                # Opening the edited file invalidates Blender-backed vectors.
                if value is not None and not isinstance(value, (str, int, float)):
                    try:
                        value = tuple(value)
                    except TypeError as exc:
                        raise ValueError("Unsupported nested ring socket type.") from exc
                defaults[s.identifier] = value
        nodes[index] = (node.bl_idname, node.mute, settings, defaults)
    return {"interface": (tree.get("mp_interface"), sockets), "wiring": connections(tree), "nodes": nodes}


def ring_snapshot(obj, row):
    if obj.type != "MESH" or len(obj.modifiers) != 1 or obj.modifiers[0].type != "NODES":
        raise ValueError("Keep one mesh and one nested ring modifier.")
    mod = obj.modifiers[0]
    if not mod.show_viewport or not mod.show_render or obj.hide_render or not obj.visible_get():
        raise ValueError("Keep the nested ring and modifier visible.")
    # Only --animated-scale may supply an object action, checked by read_scale.
    owners = (bpy.context.scene, obj.data, *bpy.data.node_groups)
    if "scale" not in row:
        owners += (obj,)
    if any(owner.animation_data for owner in owners):
        raise ValueError("Nested ring animation or drivers cannot transfer. Keep the modifier and groups static.")
    if not obj.matrix_world.is_identity or obj.parent or obj.constraints:
        raise ValueError("Nested ring object transforms cannot transfer.")
    mesh = obj.data
    if mesh.materials or mesh.shape_keys or obj.vertex_groups:
        raise ValueError("Keep the original nested ring mesh data and materials.")
    base = ([tuple(v.co) for v in mesh.vertices], [tuple(e.vertices) for e in mesh.edges],
            [(tuple(p.vertices), p.use_smooth, p.material_index) for p in mesh.polygons],
            sorted(a.name for a in mesh.attributes if not a.name.startswith(".select")))
    tree, trees = mod.node_group, {}
    for name in ("Radial Array", "Marked Ring", "Ring"):
        if (not tree or tree.get("mp_graph") != row["graph"]
                or tree.get("mp_group") != row["groups"].get(name, row["graph"])):
            raise ValueError(f"Missing or changed nested ring group identity for {name}.")
        children = [n.node_tree for n in tree.nodes if n.type == "GROUP"]
        if len(children) != (0 if name == "Ring" else 1):
            raise ValueError(f"Keep the original nested groups in {name}.")
        if name == "Marked Ring":
            stores = [n for n in tree.nodes if n.type == "STORE_NAMED_ATTRIBUTE"]
            if len(stores) != 1:
                raise ValueError("Keep the height_m Store Named Attribute node.")
            store, = stores
            if store.inputs["Name"].is_linked or store.inputs["Name"].default_value != "height_m":
                raise ValueError("Keep the attribute name height_m.")
            if (store.domain, store.data_type) != ("FACE", "FLOAT"):
                raise ValueError("Keep height_m on the Face domain with Float type.")
        trees[name] = ring_tree(tree)
        if children:
            tree = children[0]
    return base, trees


def check_ring_output(obj, row, scale=None):
    mesh = obj.evaluated_get(bpy.context.evaluated_depsgraph_get()).data
    count = row["controls"]["count"]["value"]
    height = mesh.attributes.get("height_m")
    if (len(mesh.vertices) != 8 * count or len(mesh.polygons) != 6 * count or not height
            or height.domain != "FACE" or height.data_type != "FLOAT" or len(height.data) != len(mesh.polygons)):
        raise ValueError("Nested ring did not produce the expected cubes with Float face attribute height_m.")
    if scale is not None:
        # Copy zero is centered on Z=0. All later copies rise in the
        # same direction, so the opposite extreme measures the actual scale.
        z = (v.co.z for v in mesh.vertices)
        measured = -min(z) if row["controls"]["rise"]["value"] >= 0 else max(z)
        if not math.isclose(measured, scale, rel_tol=0, abs_tol=1.e-6):
            raise ValueError(f"Evaluated Copy Scale {measured:g} differs from the curve value {scale:g}.")
    for face in mesh.polygons:
        if not math.isclose(height.data[face.index].value, face.center.z, rel_tol=1.e-5, abs_tol=1.e-5):
            raise ValueError("Nested ring height_m differs from evaluated face height.")


def scale_binding(obj, interface, row):
    """Build the action from native IDs and sockets, even when preparing a return."""
    spec = row["scale"]
    scene = bpy.context.scene
    scene.frame_start, scene.frame_end = spec["start"], spec["end"]
    scene.render.fps, scene.render.fps_base = 24, 1
    mod = obj.modifiers[0]
    path = f'{mod.path_from_id()}.properties.inputs.{interface["size"]}.value'
    for frame, value in spec["keys"]:
        # Native whole-valued floats may arrive as JSON integers. This socket
        # must stay continuous, unlike the Copies count.
        mod.properties.inputs[interface["size"]]["value"] = float(value)
        if not obj.keyframe_insert(data_path=path, frame=frame):
            raise ValueError(f"Could not insert Copy Scale at frame {frame}.")
    data = obj.animation_data
    action = data.action
    bag = action.layers[0].strips[0].channelbag(data.action_slot)
    curve, = bag.fcurves
    for point in curve.keyframe_points:
        point.interpolation = "LINEAR"
    curve.extrapolation = "CONSTANT"
    curve.update()
    binding = json.dumps([obj["mp_object"], row["graph"], spec["clip"], spec["curve"], spec["ids"]])
    action["mp_scale"] = binding
    return path, data.action_slot.identifier, binding


def check_scale_playback(obj, row, curve, keys):
    # Evaluate the scalar F-curve alone, including quarter frames and both
    # constant tails. No scene or mesh evaluation in this loop.
    spec = row["scale"]
    right = 1
    for quarter in range(spec["start"] * 4, spec["end"] * 4 + 1):
        frame = quarter / 4
        if frame <= keys[0][0]:
            expected = keys[0][1]
        elif frame >= keys[-1][0]:
            expected = keys[-1][1]
        else:
            while frame > keys[right][0]:
                right += 1
            start, a = keys[right - 1]
            end, b = keys[right]
            expected = a + (b - a) * ((frame - start) / (end - start))
        if not math.isclose(curve.evaluate(frame), expected, rel_tol=0, abs_tol=1.e-6):
            raise ValueError(f"Copy Scale playback differs at frame {frame}. Choose representable linear values.")

    # Check every span, sharing the subframe between adjacent keys (at most 20 samples).
    samples = {frame for frame, _ in keys}
    for frame, _ in keys[1:-1]:
        samples.update((frame - .5, frame + .5))
    for frame in sorted(samples):
        bpy.context.scene.frame_set(int(frame), subframe=frame - int(frame))
        check_ring_output(obj, row, curve.evaluate(frame))


def read_scale(obj, row, binding):
    path, slot, identity = binding
    spec = row["scale"]
    scene = bpy.context.scene
    render = scene.render
    if (scene.frame_start != spec["start"] or scene.frame_end != spec["end"] or render.fps != 24
            or render.fps_base != 1 or render.frame_map_old != render.frame_map_new):
        raise ValueError("Keep the original Copy Scale range, 24 fps rate and frame mapping.")
    data = obj.animation_data
    if (not data or not data.action or not data.action_slot or data.nla_tracks or data.drivers
            or data.use_tweak_mode or data.action_tweak_storage or data.action_influence != 1
            or data.action_blend_type != "REPLACE" or data.action_extrapolation != "HOLD"):
        raise ValueError("Copy Scale needs one active, full-weight action without drivers or NLA tracks.")
    action = data.action
    if (len(bpy.data.scenes) != 1 or len(bpy.data.actions) != 1 or action.get("mp_scale") != identity
            or data.action_slot.identifier != slot or len(action.slots) != 1 or len(action.layers) != 1
            or len(action.layers[0].strips) != 1 or action.use_cyclic or action.use_frame_range):
        raise ValueError("Keep the original Copy Scale action, slot and timing.")
    bag = action.layers[0].strips[0].channelbag(data.action_slot)
    if (not bag or len(bag.fcurves) != 1 or bag.fcurves[0].data_path != path or bag.fcurves[0].array_index != 0
            or not path.startswith(obj.modifiers[0].path_from_id() + ".")):
        raise ValueError("Keep just one curve on the original Copy Scale modifier socket.")
    curve, = bag.fcurves
    if (not curve.is_valid or curve.mute or (curve.group and curve.group.mute)
            or curve.modifiers or curve.sampled_points or curve.extrapolation != "CONSTANT"):
        raise ValueError("Copy Scale must be active and unmodified with constant extrapolation.")
    if len(curve.keyframe_points) != len(spec["keys"]):
        raise ValueError("Keep the original Copy Scale key count.")
    control = row["controls"]["size"]
    keys = []
    for index, (point, (frame, original)) in enumerate(zip(curve.keyframe_points, spec["keys"])):
        time, value = point.co
        if point.interpolation != "LINEAR" or time != frame:
            raise ValueError("Keep the original Copy Scale key times and linear interpolation.")
        if not control["minimum"] <= value <= control["maximum"]:
            raise ValueError(f"Copy Scale at frame {frame} is outside the starter range.")
        if index in (0, len(spec["keys"]) - 1) and value != original:
            raise ValueError("Keep the Copy Scale endpoints. Edit only interior key values.")
        keys.append([frame, value])
    return curve, keys


def nested_ring(folder, request, edited):
    key, = request["objects"]
    row = request["objects"][key]
    obj = make_ring(key, row)
    bpy.context.scene["mp_source"] = request["source"]
    interface = json.loads(obj.modifiers[0].node_group["mp_interface"])
    spec = row.get("scale")
    if spec:
        binding = scale_binding(obj, interface, row)
    if not edited:
        if spec:
            curve, keys = read_scale(obj, row, binding)
            if keys != spec["keys"]:
                raise ValueError("Blender changed the original Copy Scale keys.")
            check_scale_playback(obj, row, curve, keys)
            bpy.context.scene.frame_set(spec["start"])
        else:
            check_ring_output(obj, row)
        for area in bpy.context.screen.areas:
            if area.type == "PROPERTIES":
                area.spaces.active.context = "MODIFIER"
        bpy.ops.wm.save_as_mainfile(filepath=str(folder / "result.blend"), compress=True)
        return

    base, expected = ring_snapshot(obj, row)
    bpy.ops.wm.open_mainfile(filepath=edited, load_ui=False, use_scripts=False)
    if bpy.context.scene.get("mp_source") != request["source"]:
        raise ValueError("Source revision differs. Choose the unchanged original .macpoly package.")
    if len(bpy.data.objects) != 1 or len(bpy.context.scene.objects) != 1 or bpy.data.objects[0].get("mp_object") != key:
        raise ValueError("Keep exactly the original nested ring object. Added or duplicate objects cannot transfer.")
    obj = bpy.data.objects[0]
    actual_base, actual = ring_snapshot(obj, row)
    if base != actual_base:
        raise ValueError("Nested ring base mesh edits cannot transfer.")
    for part in ("interface", "wiring", "nodes"):
        for name in expected:
            if actual[name][part] != expected[name][part]:
                raise ValueError(f"{name} {part} changed. Keep the original nested ring graph.")
    if spec:
        curve, keys = read_scale(obj, row, binding)
    settings = obj.modifiers[0].properties.inputs
    for name, identifier in interface.items():
        item = settings[identifier]
        if item["type"] != 1:
            raise ValueError(f"{name} needs a constant modifier value.")
        if name != "size":
            control = row["controls"][name]
            original = control["value"]
            if control["kind"] == "float":
                original, = struct.unpack("f", struct.pack("f", original))
            if item["value"] != original:
                raise ValueError(f"Only Copy Scale can return. Changed input: {name}.")
    if spec:
        check_scale_playback(obj, row, curve, keys)
        # The current modifier value is evaluated at the saved frame. Never
        # copy it to the native base slider or substitute it for a key.
        reply = {key: {"graph": row["graph"], "curve": spec["curve"], "keys": keys}}
    else:
        size = settings[interface["size"]]["value"]
        if type(size) is not float or not math.isfinite(size):
            raise ValueError("Copy Scale must be a finite float.")
        check_ring_output(obj, row)
        reply = {key: {"graph": row["graph"], "values": {"size": size}}}
    (folder / "changes.json").write_text(json.dumps(reply, allow_nan=False))


def copies_path(modifier, interface):
    return f'{modifier.path_from_id()}.properties.inputs.{interface["count"]}.value'


def copies_channel(host, path):
    data = host.animation_data
    if (not data or not data.action or not data.action_slot or data.use_tweak_mode or data.action_tweak_storage
            or data.action_influence != 1 or data.action_blend_type != "REPLACE"
            or any(not track.mute for track in data.nla_tracks)):
        raise ValueError(f"{host.name} Copies requires one active, full-weight action without NLA playback.")
    action = data.action
    if len(action.layers) != 1 or len(action.layers[0].strips) != 1 or action.use_cyclic:
        raise ValueError("Keep the single Copies action layer and strip.")
    bag = action.layers[0].strips[0].channelbag(data.action_slot)
    curves = [f for f in bag.fcurves if f.data_path == path] if bag else []
    if len(curves) != 1 or curves[0].array_index != 0:
        raise ValueError(f"Keep exactly one Copies curve on {host.name}'s original modifier input.")
    return curves[0], bag


def copies_binding(host, spec, bag):
    data = host.animation_data
    # Catch retargeted or additional channels without relying on display names.
    paths = sorted((f.data_path, f.array_index) for f in bag.fcurves)
    return json.dumps([host["mp_object"], spec["clip"], spec["curve"], data.action_slot.identifier,
                       data.action_extrapolation, paths])


def add_copies_keys(host, modifier, spec):
    scene = bpy.context.scene
    scene.frame_start, scene.frame_end = spec["start"], spec["end"]
    scene.render.fps, scene.render.fps_base = 24, 1
    data = host.animation_data
    if data and data.action:
        # The GLB importer also references its action from a muted NLA strip.
        # Isolate the active slot before adding keys. Leave all TRS keys alone.
        if not data.action_slot:
            raise ValueError("Missing active action slot for Copies.")
        slot = data.action_slot.identifier
        data.action = data.action.copy()
        data.action_slot = data.action.slots[slot]
    interface = json.loads(modifier.node_group["mp_interface"])
    path = copies_path(modifier, interface)
    for frame, value in spec["keys"]:
        modifier.properties.inputs[interface["count"]]["value"] = value
        if not host.keyframe_insert(data_path=path, frame=frame):
            raise ValueError(f"Could not insert Copies key at frame {frame}.")
    curve, bag = copies_channel(host, path)
    for point in curve.keyframe_points:
        point.interpolation = "LINEAR"
    curve.extrapolation = "CONSTANT"
    curve.update()
    host.animation_data.action["mp_copies"] = copies_binding(host, spec, bag)
    scene.frame_set(spec["start"])
    if read_copies_keys(host, path, spec) != spec["keys"]:
        raise ValueError("Blender could not represent the original Copies keys exactly.")


def check_copies_playback(host, curve, keys, spec):
    # The native profile bounds the clip to 0...1048574. Walk the keys once
    # and evaluate only the F-curve, never the scene or geometry per frame.
    right = 1
    for frame in range(spec["start"], spec["end"] + 1):
        if frame <= keys[0][0]:
            native = keys[0][1]
        elif frame >= keys[-1][0]:
            native = keys[-1][1]
        else:
            while frame > keys[right][0]:
                right += 1
            start, a = keys[right - 1]
            end, b = keys[right]
            # Match AnimationEvaluator.rawScalar's Double operation order.
            # For whole frames at 24 fps the common tick factor cancels.
            # GeometryNodeGraph.animate rounds positive ties up, unlike round().
            share = (frame - start) / (end - start)
            value = a + (b - a) * share
            native = math.floor(value + 0.5)
        blender = curve.evaluate(frame)
        if blender != native:
            raise ValueError(f"{host.name} Copies differs at frame {frame}: "
                             f"MacPoly {native}, Blender {blender:g}. "
                             "Choose key values that play the same in both applications.")


def read_copies_keys(host, path, spec):
    scene = bpy.context.scene
    render = scene.render
    if (scene.frame_start != spec["start"] or scene.frame_end != spec["end"] or render.fps != 24
            or render.fps_base != 1 or render.frame_map_old != render.frame_map_new):
        raise ValueError("Keep the original Copies clip range, frame rate and timing.")
    curve, bag = copies_channel(host, path)
    if host.animation_data.action.get("mp_copies") != copies_binding(host, spec, bag):
        raise ValueError("The Copies action, slot or curve targets changed. Use the original animated export.")
    if (curve.mute or (curve.group and curve.group.mute) or curve.modifiers or curve.sampled_points
            or curve.extrapolation != "CONSTANT" or not curve.is_valid):
        raise ValueError("Copies must be an active unmodified curve with constant extrapolation.")
    if len(curve.keyframe_points) != len(spec["keys"]):
        raise ValueError("Keep the original Copies key count.")
    keys = []
    for point, (original_frame, _) in zip(curve.keyframe_points, spec["keys"]):
        frame, value = point.co
        if point.interpolation != "LINEAR" or not frame.is_integer() or not value.is_integer():
            raise ValueError("Copies requires linear integer keys at whole frames.")
        if frame != original_frame:
            raise ValueError("Keep the original Copies frame numbers.")
        keys.append([int(frame), int(value)])
    check_copies_playback(host, curve, keys, spec)
    return keys


def build(folder, request):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    stage = folder / "stage.glb"
    # Blender lists children alphabetically. The GLB stores native placement order.
    with stage.open("rb") as stream:
        stream.seek(12)
        size, kind = struct.unpack("<I4s", stream.read(8))
        if kind != b"JSON":
            raise ValueError("Missing GLB node order")
        nodes = json.loads(stream.read(size))["nodes"]
    bpy.ops.import_scene.gltf(filepath=str(stage))
    bpy.context.scene["mp_source"] = request["source"]
    bpy.ops.object.select_all(action="DESELECT")
    vine_trees = {}
    for key, row in request["objects"].items():
        obj = bpy.data.objects[row["name"]]
        if obj.type != "MESH":
            raise ValueError(f"{obj.name} needs a visible mesh")
        parent, = [n for n in nodes if n.get("name") == obj.name]
        by_id = {c["macpolyStableID"]: c for c in obj.children if "macpolyStableID" in c}
        copies = [by_id[n["extras"]["macpolyStableID"]] for i in parent.get("children", [])
                  if "macpolyStableID" in (n := nodes[i]).get("extras", {})]
        obj["mp_object"] = key
        if row["kind"] == "vine":
            if len(copies) < 2:
                raise ValueError("Cable or Vine needs an open path with at least two samples")
            mesh = bpy.data.meshes.new(obj.name + " path")
            mesh.from_pydata([p.location[:] for p in copies], [(i, i+1) for i in range(len(copies)-1)], [])
            obj.data = mesh
            obj["mp_graph"] = row["graph"]
            interface = tuple(row["controls"])
            vine_tree = vine_trees.get(interface)
            if vine_tree is None:
                g = Modifier(obj, row)
                vine(g)
                vine_trees[interface] = vine_tree = g.tree
                vine_tree.name = "MacPoly • Cable or Vine"
            else:
                mod = obj.modifiers.new("MacPoly • Vine", "NODES")
                mod.node_group = vine_tree
                for name, slot in json.loads(vine_tree["mp_interface"]).items():
                    mod.properties.inputs[slot]["value"] = row["controls"][name]["value"]
                obj.update_tag()
        else:
            g = Modifier(obj, row)
        if row["kind"] == "fence":
            fence(g, copies)
        elif row["kind"] == "scatter":
            scatter(g, copies, row)
        elif row["kind"] == "radial":
            radial(g)
            if "copies" in row:
                add_copies_keys(obj, g.mod, row["copies"])
        elif row["kind"] == "building":
            building(g, row)
        tree = next(m.node_group for m in obj.modifiers if m.type == "NODES" and m.node_group
                    and "mp_interface" in m.node_group)
        for index, node in enumerate(tree.nodes):
            node["mp_node"] = index
        tree["mp_connections"] = json.dumps([json.loads(tree["mp_interface"]), connections(tree)])
        for child in copies:
            bpy.data.objects.remove(child, do_unlink=True)
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
    bpy.context.view_layer.update()
    # Start on the editable controls and frame the transferred shapes.
    scene = bpy.context.evaluated_depsgraph_get()
    bounds = []
    for obj in bpy.context.selected_objects:
        result = obj.evaluated_get(scene)
        bounds.extend(result.matrix_world @ Vector(point) for point in result.bound_box)
    low = Vector([min(axis) for axis in zip(*bounds)])
    high = Vector([max(axis) for axis in zip(*bounds)])
    for area in bpy.context.screen.areas:
        if area.type == "VIEW_3D":
            space = area.spaces.active
            space.region_3d.view_location = (low + high) * .5
            space.region_3d.view_distance = max(3.0, (high - low).length)
            space.shading.color_type = "MATERIAL"
            space.shading.show_cavity = True
        elif area.type == "PROPERTIES":
            area.spaces.active.context = "MODIFIER"
    bpy.ops.wm.save_as_mainfile(filepath=str(folder / "result.blend"), compress=True)


def animation_paths(owner):
    """Yield (source, data path) for this data-block's own action slots, NLA strips and drivers."""
    data = owner.animation_data
    if data is None:
        return

    def keys(action, slot):
        if action and slot:
            for layer in action.layers:
                for strip in layer.strips:
                    channels = strip.channelbag(slot)
                    for curve in channels.fcurves if channels else ():
                        yield curve.data_path

    def clips(strips):
        for strip in strips:
            yield from keys(strip.action, strip.action_slot)
            yield from clips(strip.strips)

    yield from (("keyframes", path) for path in keys(data.action, data.action_slot))
    # While an NLA strip is tweaked, the object's own action waits here.
    stored = data.action_tweak_storage
    if stored:
        slot = next((s for s in stored.slots if s.handle == data.action_slot_handle_tweak_storage), None)
        yield from (("keyframes", path) for path in keys(stored, slot))
    for track in data.nla_tracks:
        yield from (("NLA strip", path) for path in clips(track.strips))
    yield from (("driver", curve.data_path) for curve in data.drivers)


def animated_inputs(host, modifier, allowed_path=None):
    """Map socket identifiers of one modifier to the kinds of animation found on them."""
    found = {}
    # A scene action can reach its objects too.
    for owner in (host, bpy.context.scene):
        for source, path in animation_paths(owner):
            # Only this one verified F-curve is editable. Other paths to
            # the same socket (scene, driver, NLA, aliases) still veto it.
            if owner == host and source == "keyframes" and path == allowed_path:
                continue
            # Blender accepts both inputs.Socket_2.value and inputs["Socket_2"]["value"].
            match = re.fullmatch(r'(.+)\.properties\.inputs(?:\.(\w+)|\["(\w+)"\])(?:\.\w+|\["\w+"\])', path)
            if not match:
                continue
            try:
                owner.path_resolve(path)
                target = owner.path_resolve(match[1])
            except ValueError:
                continue  # A stale path has no effect in Blender.
            if target == modifier:
                found.setdefault(match[2] or match[3], set()).add(source)
    return found


def extract(folder, request, edited):
    bpy.ops.wm.open_mainfile(filepath=edited, load_ui=False, use_scripts=False)
    if bpy.context.scene.get("mp_source") != request["source"]:
        raise ValueError("Source revision differs. Choose the unchanged original .macpoly package.")
    # A scene copy can contain a distinct host with the same persistent ID.
    # Sharing one Blender object across scenes is still unambiguous.
    seen = set()
    for obj in bpy.data.objects:
        key = obj.get("mp_object")
        if key in request["objects"]:
            if key in seen:
                raise ValueError(f"More than one object uses the MacPoly ID for {request['objects'][key]['name']}. "
                                 "Keep one copy of the object in the Blender file.")
            seen.add(key)
    edits = {}
    animated = []
    for host in bpy.context.scene.objects:
        if "mp_object" not in host:
            continue
        key = host["mp_object"]
        modifiers = [m for m in host.modifiers if m.type == "NODES" and m.node_group
                     and "mp_interface" in m.node_group]
        if len(modifiers) != 1:
            raise ValueError(f"Keep exactly one MacPoly Geometry Nodes modifier on {host.name}.")
        modifier = modifiers[0]
        tree = modifier.node_group
        interface = json.loads(tree["mp_interface"])
        if "mp_connections" in tree and json.loads(tree["mp_connections"]) != [interface, connections(tree)]:
            raise ValueError(f"The Geometry Nodes connections changed on {host.name}. "
                             "Apply the slider changes to a fresh Blender copy with the original wiring.")
        values = {}
        spec = request["objects"].get(key, {}).get("copies")
        if spec and ("mp_connections" not in tree or "count" not in interface):
            raise ValueError("Missing animated Copies wiring. Send a fresh copy.")
        path = copies_path(modifier, interface) if spec else None
        motion = animated_inputs(host, modifier, path)
        for name, identifier in interface.items():
            if identifier in motion:
                animated.append(f"{host.name} {name} ({', '.join(sorted(motion[identifier]))})")
            setting = modifier.properties.inputs[identifier]
            if setting["type"] != 1:
                raise ValueError(f"{name} requires a constant modifier value")
            if spec and name == "count":
                continue  # The current frame's evaluated socket is never a base slider edit.
            values[name] = setting["value"]
        graph = tree["mp_graph"]
        if request["objects"].get(key, {}).get("kind") == "vine":
            # The same network can serve several original graph identities.
            graph = host["mp_graph"]
        edits[key] = {"graph": graph, "values": values}
        if spec:
            edits[key].update(curve=spec["curve"], keys=read_copies_keys(host, path, spec))
    if animated:
        if any("copies" in row for row in request["objects"].values()):
            raise ValueError("Only the original Copies keys can animate. Additional animation on "
                             + " • ".join(animated))
        raise ValueError("MacPoly cannot import animation on " + " • ".join(animated)
                         + ". Only constant values transfer. In a copy of the Blender file, remove the animation, set the"
                         " values to keep, save and return the file again.")
    (folder / "changes.json").write_text(json.dumps(edits, allow_nan=False))


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:]
    root = Path(args[0])
    job = json.loads((root / "inputs.json").read_bytes())
    try:
        if any(row["kind"] == "nested-ring" for row in job["objects"].values()):
            nested_ring(root, job, args[1] if len(args) > 1 else None)
        elif len(args) == 1:
            build(root, job)
        else:
            extract(root, job, args[1])
    except ValueError as exc:
        (root / "bridge-error.txt").write_text(str(exc)[:600], encoding="utf-8")
        raise
