"""Two banked shelving runs using one shared emitter in Blender."""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: E402,F401
import bpy  # noqa: E402


def capture(reverse, staged):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    obj = bpy.data.objects.new("Shelves", bpy.data.meshes.new("Host"))
    bpy.context.scene.collection.objects.link(obj)
    tree = bpy.data.node_groups.new("Shelves", "GeometryNodeTree")
    tree.interface.new_socket(name="Geometry", in_out="OUTPUT", socket_type="NodeSocketGeometry")
    obj.modifiers.new("Shelves", type="NODES").node_group = tree
    new, link = tree.nodes.new, tree.links.new

    def line(step):
        points = new("GeometryNodeMeshLine")
        points.inputs["Count"].default_value = 2
        points.inputs["Offset"].default_value = (step, 0, 0)
        return points.outputs["Mesh"]

    def place(source, points):
        inst = new("GeometryNodeInstanceOnPoints")
        link(source, inst.inputs["Instance"])
        link(points, inst.inputs["Points"])
        return inst.outputs["Instances"]

    def store(source, name, value=None, domain="INSTANCE"):
        tag = new("GeometryNodeStoreNamedAttribute")
        tag.domain = domain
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
    pair = store(place(cube.outputs["Mesh"], line(3)), "Slot")
    join = new("GeometryNodeJoinGeometry")
    # Newly connected links go above previous links in the Blender editor.
    branches = [(-6, 2), (6, 5)]
    for x, value in branches if reverse else reversed(branches):
        move = new("GeometryNodeTransform")
        move.inputs["Translation"].default_value = (x, 0, 0)
        link(pair, move.inputs["Geometry"])
        link(store(move.outputs["Geometry"], "Side", value), join.inputs["Geometry"])
    source = place(join.outputs["Geometry"], store(line(24), "Bank", domain="POINT"))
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
    labels = [mesh.attributes[k] for k in ("Slot", "Side", "Bank")]
    if any(attr.domain != "POINT" for attr in labels):
        raise ValueError("Expected vertex tags")
    return dict(edges=len(mesh.edges), faces=len(mesh.polygons),
                rows=[[*v.co, *(attr.data[v.index].value for attr in labels)] for v in mesh.vertices])


root = Path(sys.argv[-1])
data = [capture(reverse, staged) for reverse in (False, True) for staged in (False, True)]
(root / "blender.json").write_text(json.dumps(dict(version=bpy.app.version_string, build=bpy.app.build_hash.decode(), cases=data)))
