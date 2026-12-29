"""Two banked shelving runs using one shared emitter in Blender."""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: E402,F401
import bpy  # noqa: E402


def capture(layout, reverse, staged):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    obj = bpy.data.objects.new("Shelves", bpy.data.meshes.new("Host"))
    bpy.context.scene.collection.objects.link(obj)
    tree = bpy.data.node_groups.new("Shelves", "GeometryNodeTree")
    tree.interface.new_socket(name="Geometry", in_out="OUTPUT", socket_type="NodeSocketGeometry")
    obj.modifiers.new("Shelves", type="NODES").node_group = tree
    new, link = tree.nodes.new, tree.links.new

    def line(step, count=2):
        points = new("GeometryNodeMeshLine")
        points.inputs["Count"].default_value = count
        points.inputs["Offset"].default_value = (step, 0, 0)
        return points.outputs["Mesh"]

    def place(source, points, selected=True):
        inst = new("GeometryNodeInstanceOnPoints")
        if isinstance(selected, bool):
            inst.inputs["Selection"].default_value = selected
        else:
            link(selected, inst.inputs["Selection"])
        link(source, inst.inputs["Instance"])
        link(points, inst.inputs["Points"])
        return inst.outputs["Instances"]

    def store(source, name, value=None, domain="INSTANCE"):
        tag = new("GeometryNodeStoreNamedAttribute")
        tag.domain = domain
        if isinstance(value, bool):
            tag.data_type = "BOOLEAN"
        elif isinstance(value, tuple):
            tag.data_type = "FLOAT_VECTOR" if len(value) == 3 else "FLOAT_COLOR"
        else:
            tag.data_type = "INT" if value is None else "FLOAT"
        tag.inputs["Name"].default_value = name
        link(source, tag.inputs["Geometry"])
        if value is None:
            link(new("GeometryNodeInputIndex").outputs["Index"], tag.inputs["Value"])
        else:
            tag.inputs["Value"].default_value = value
        return tag.outputs["Geometry"]

    cube = new("GeometryNodeMeshCube")
    cube.inputs["Size"].default_value = (1, 1, 1)
    sites = line(3)
    pair = place(cube.outputs["Mesh"], sites)
    if layout in ("paired", "sparse"):
        pair = store(pair, "Slot")
    elif layout == "empty":
        filtered = store(sites, "Level", (0.25, 0.5, 0.75, 0.625), domain="POINT")
        filtered = store(filtered, "Orphan", True, domain="POINT")
        empty = place(cube.outputs["Mesh"], filtered, selected=False)
        live = new("GeometryNodeJoinGeometry")
        for source in ((empty, pair) if reverse else (pair, empty)):
            link(source, live.inputs["Geometry"])
        pair = live.outputs["Geometry"]
    join = new("GeometryNodeJoinGeometry")
    # Newly connected links go above previous links in the Blender editor.
    branches = [(-6, 2), (6, 5)]
    for x, value in branches if reverse else reversed(branches):
        if layout == "nested" and x > 0:
            direct = new("GeometryNodeJoinGeometry")
            for i in (1, 0):
                box = new("GeometryNodeTransform")
                box.inputs["Translation"].default_value = (x + 3*i, 0, 0)
                link(cube.outputs["Mesh"], box.inputs["Geometry"])
                link(box.outputs["Geometry"], direct.inputs["Geometry"])
            link(direct.outputs["Geometry"], join.inputs["Geometry"])
            continue
        move = new("GeometryNodeTransform")
        move.inputs["Translation"].default_value = (x, 0, 0)
        link(pair, move.inputs["Geometry"])
        branch = move.outputs["Geometry"]
        if layout in ("paired", "sparse"):
            branch = store(branch, "Side", value)
        elif layout == "nested":
            branch = store(branch, "Level")
            branch = store(branch, "Axis", (0.25, 0.5, 0.75))
            branch = store(branch, "Coat", (0.25, 0.5, 0.75))
            branch = store(branch, "Tint", (0.25, 0.5, 0.75, 0.625))
        elif layout == "mixed":
            branch = store(branch, "Level", None if x < 0 else 5.25)
        elif layout == "scalarVector":
            branch = store(branch, "Axis", None if x < 0 else (0.25, 0.5, 0.75))
        elif layout == "vectorColor":
            branch = store(branch, "Coat", (0.25, 0.5, 0.75) if x < 0 else (0.875, 0.25, 0.5, 0.625))
        elif layout == "color":
            if x < 0:
                branch = store(branch, "Tint", (0.25, 0.5, 0.75, 0.625))
        elif layout != "empty" and (x < 0 or layout == "disjoint"):
            branch = store(branch, "Left" if x < 0 else "Right", value)
        link(branch, join.inputs["Geometry"])
    outer = store(line(24, 65 if layout == "sparse" else 2), "Bank", domain="POINT")
    if layout == "nested":
        outer = store(outer, "Level", 5.25, domain="POINT")
        outer = store(outer, "Axis", 2.5, domain="POINT")
        outer = store(outer, "Coat", (0.875, 0.25, 0.5, 0.625), domain="POINT")
    elif layout == "empty":
        outer = store(outer, "Level", -5.625, domain="POINT")
    elif layout == "color":
        outer = store(outer, "Tint", (1, 1, 1, 1), domain="POINT")
    elif layout in ("single", "disjoint"):
        outer = store(outer, "Left", 99.5, domain="POINT")
        outer = store(outer, "Right", 44.5, domain="POINT")
    selection = True
    if layout == "sparse":
        compare = new("FunctionNodeCompare")
        compare.data_type = "INT"
        compare.operation = "GREATER_THAN"
        a, b = (socket for socket in compare.inputs if socket.enabled and socket.name in ("A", "B"))
        link(new("GeometryNodeInputIndex").outputs["Index"], a)
        b.default_value = 62
        selection = compare.outputs["Result"]
    source = place(join.outputs["Geometry"], outer, selected=selection)
    for full in ([False, True] if staged else [True]):
        realize = new("GeometryNodeRealizeInstances")
        if not full:
            realize.inputs["Realize All"].default_value = False
            realize.inputs["Depth"].default_value = 1
        link(source, realize.inputs["Geometry"])
        source = realize.outputs["Geometry"]
    link(source, new("NodeGroupOutput").inputs["Geometry"])
    bpy.context.view_layer.update()
    mesh = obj.evaluated_get(bpy.context.evaluated_depsgraph_get()).data
    names = ("Slot", "Side", "Bank") if layout in ("paired", "sparse") else ("Left", "Right", "Bank")
    if layout == "nested":
        names = ("Level", "Axis", "Coat", "Tint", "Bank")
        if [mesh.attributes[k].data_type for k in names] != ["FLOAT", "FLOAT_VECTOR", "FLOAT_COLOR", "FLOAT_COLOR", "INT"]:
            raise ValueError("Unexpected nested shelf attribute types")
    elif layout == "color":
        names = ("Tint", "Bank")
    elif layout in ("mixed", "empty"):
        if "Orphan" in mesh.attributes:
            raise ValueError("Empty branch contributed an attribute")
        names = ("Level", "Bank")
        if mesh.attributes["Level"].data_type != "FLOAT":
            raise ValueError("Expected a floating-point Level attribute")
    elif layout == "scalarVector":
        names = ("Axis", "Bank")
        if mesh.attributes["Axis"].data_type != "FLOAT_VECTOR":
            raise ValueError("Expected a vector Axis attribute")
    elif layout == "vectorColor":
        names = ("Coat", "Bank")
        if mesh.attributes["Coat"].data_type != "FLOAT_COLOR":
            raise ValueError("Expected a color Coat attribute")
    labels = [mesh.attributes[k] for k in names]
    if any(attr.domain != "POINT" for attr in labels):
        raise ValueError("Expected vertex tags")
    rows = []
    for v in mesh.vertices:
        row = list(v.co)
        for attr in labels:
            item = attr.data[v.index]
            if attr.data_type == "FLOAT_COLOR":
                row.extend(item.color)
            elif attr.data_type == "FLOAT_VECTOR":
                row.extend(item.vector)
            else:
                row.append(item.value)
        rows.append(row)
    return dict(edges=len(mesh.edges), faces=len(mesh.polygons), rows=rows)


root = Path(sys.argv[-1])
data = [capture(layout, reverse, staged) for layout in ("paired", "single", "disjoint", "color", "mixed", "scalarVector", "vectorColor", "nested", "empty", "sparse")
        for reverse in (False, True) for staged in (False, True)]
(root / "blender.json").write_text(json.dumps(dict(version=bpy.app.version_string, build=bpy.app.build_hash.decode(), cases=data)))
