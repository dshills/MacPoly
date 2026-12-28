"""Blender-side capture of raw polygons. The independent checks run outside Blender."""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: F401,E402
import bpy  # noqa: E402


def capture(boxes, dropFirst, copies=False, loose=None, copyLoose=False):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    obj = bpy.data.objects.new("Host", bpy.data.meshes.new("Empty"))
    bpy.context.scene.collection.objects.link(obj)
    tree = bpy.data.node_groups.new("Boxes", "GeometryNodeTree")
    tree.interface.new_socket(name="Geometry", in_out="OUTPUT", socket_type="NodeSocketGeometry")
    obj.modifiers.new("Boxes", type="NODES").node_group = tree
    new, link = tree.nodes.new, tree.links.new
    output = new("NodeGroupOutput").inputs["Geometry"]
    if dropFirst:
        cut = new("GeometryNodeDeleteGeometry")
        cut.domain, cut.mode = "FACE", "ALL"
        less = new("FunctionNodeCompare")
        less.data_type, less.operation = "INT", "LESS_THAN"
        # Socket identifiers depend on the data type. Select the enabled pair.
        a, b = [port for port in less.inputs if port.enabled and port.name in ("A", "B")]
        b.default_value = 6
        link(new("GeometryNodeInputIndex").outputs["Index"], a)
        link(less.outputs["Result"], cut.inputs["Selection"])
        link(cut.outputs["Geometry"], output)
        output = cut.inputs["Geometry"]
    if copies or copyLoose:
        realize = new("GeometryNodeRealizeInstances")
        link(realize.outputs["Geometry"], output)
        output = realize.inputs["Geometry"]
        line = new("GeometryNodeCurvePrimitiveLine")
        line.inputs["End"].default_value = (1, 0, 0)
        origin = new("GeometryNodeCurveToPoints")
        origin.mode = "COUNT"
        origin.inputs["Count"].default_value = 1
        link(line.outputs["Curve"], origin.inputs["Curve"])
    if loose is not None:
        obj.data.from_pydata([(-4, 0, 0), (-5, 2, 1), (-6, -1, 3)], [], [])
        tree.interface.new_socket(name="Geometry", in_out="INPUT", socket_type="NodeSocketGeometry")
        boxes = boxes[:loose] + [None] + boxes[loose:]
    if len(boxes) == 2:
        join = new("GeometryNodeJoinGeometry")
        link(join.outputs["Geometry"], output)
        output = join.inputs["Geometry"]
    # Blender inserts each new link above the last on a multi-input socket.
    for box in reversed(boxes):
        if box is None:
            socket = new("NodeGroupInput").outputs["Geometry"]
        else:
            cube = new("GeometryNodeMeshCube")
            size = box["size"]
            cube.inputs["Size"].default_value = size if isinstance(size, list) else (size,) * 3
            for axis in "XYZ":
                cube.inputs["Vertices " + axis].default_value = 2
            socket = cube.outputs["Mesh"]
            if box["x"]:
                move = new("GeometryNodeTransform")
                move.inputs["Translation"].default_value = (box["x"], 0, 0)
                link(socket, move.inputs["Geometry"])
                socket = move.outputs["Geometry"]
        if (copyLoose if box is None else copies):
            copy = new("GeometryNodeInstanceOnPoints")
            link(origin.outputs["Points"], copy.inputs["Points"])
            link(socket, copy.inputs["Instance"])
            socket = copy.outputs["Instances"]
        link(socket, output)
    bpy.context.view_layer.update()
    evaluated = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
    mesh = evaluated.data
    return dict(edges=len(mesh.edges), vertices=[list(v.co) for v in mesh.vertices], faces=[list(p.vertices) for p in mesh.polygons])


root = Path(sys.argv[-1])
rows = [capture(**case) for case in json.loads((root / "blender_cases.json").read_text())]
with (root / "blender.json").open("x") as out:
    json.dump(dict(version=bpy.app.version_string, build=bpy.app.build_hash.decode(), rows=rows), out)
