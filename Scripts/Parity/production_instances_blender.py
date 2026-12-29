"""Check a mirrored solar field against MacPoly and the designed rack dimensions."""
import json
import math
from pathlib import Path
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: E402,F401
import bpy  # noqa: E402


def capture(phase):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    obj = bpy.data.objects.new("Array", bpy.data.meshes.new("Host"))
    bpy.context.scene.collection.objects.link(obj)
    tree = bpy.data.node_groups.new("Solar field", "GeometryNodeTree")
    tree.interface.new_socket(name="Geometry", in_out="OUTPUT", socket_type="NodeSocketGeometry")
    obj.modifiers.new("Field", type="NODES").node_group = tree
    new, link = tree.nodes.new, tree.links.new

    def line(count, offset):
        node = new("GeometryNodeMeshLine")
        node.inputs["Count"].default_value = count
        node.inputs["Offset"].default_value = offset
        return node.outputs["Mesh"]

    def place(source, points):
        node = new("GeometryNodeInstanceOnPoints")
        link(source, node.inputs["Instance"])
        link(points, node.inputs["Points"])
        return node.outputs["Instances"]

    def tag(source, name, value=None, domain="INSTANCE"):
        node = new("GeometryNodeStoreNamedAttribute")
        node.data_type = "INT" if value is None else "FLOAT"
        node.domain = domain
        node.inputs["Name"].default_value = name
        link(source, node.inputs["Geometry"])
        if value is None:
            link(new("GeometryNodeInputIndex").outputs["Index"], node.inputs["Value"])
        else:
            node.inputs["Value"].default_value = value
        return node.outputs["Geometry"]

    cube = new("GeometryNodeMeshCube")
    cube.inputs["Size"].default_value = (1, 1, 1)
    wing = tag(place(cube.outputs["Mesh"], line(32, (2, 0, 0))), "Slot")
    both = new("GeometryNodeJoinGeometry")
    for side in (1, -1):
        transform = new("GeometryNodeTransform")
        transform.inputs["Scale"].default_value = (2 * side, 0.125, 1)
        transform.inputs["Rotation"].default_value = (math.pi / 6, 0, 0)
        transform.inputs["Translation"].default_value = (2 * side, 1, 0)
        link(wing, transform.inputs["Geometry"])
        panels = tag(transform.outputs["Geometry"], "Side", side)
        if side > 0:
            panels = tag(panels, "Gain", 0.875)
        link(panels, both.inputs["Geometry"])
    racks = tag(line(64, (0, 0, 3)), "Rack", domain="POINT")
    source = place(both.outputs["Geometry"], racks)
    if phase != "direct":
        xyz = new("ShaderNodeSeparateXYZ")
        link(new("GeometryNodeInputPosition").outputs["Position"], xyz.inputs[0])
        test = new("ShaderNodeMath")
        test.operation = "GREATER_THAN"
        link(xyz.outputs["Z"], test.inputs[0])
        test.inputs[1].default_value = 72
        first = new("GeometryNodeRealizeInstances")
        link(source, first.inputs["Geometry"])
        link(test.outputs[0], first.inputs["Selection"])
        source = first.outputs["Geometry"]
    if phase != "subset":
        last = new("GeometryNodeRealizeInstances")
        link(source, last.inputs["Geometry"])
        source = last.outputs["Geometry"]
    link(source, new("NodeGroupOutput").inputs["Geometry"])
    bpy.context.view_layer.update()
    mesh = obj.evaluated_get(bpy.context.evaluated_depsgraph_get()).data
    count = 2496 if phase == "subset" else 4096
    if (len(mesh.edges), len(mesh.polygons)) != (count * 12, count * 6):
        raise ValueError(f"{phase}: incorrect mesh size {len(mesh.edges)} edges, {len(mesh.polygons)} faces")
    layers = [mesh.attributes[key] for key in ("Side", "Rack", "Slot", "Gain")]
    if any(a.domain != "POINT" for a in layers) or [a.data_type for a in layers] != ["FLOAT", "INT", "INT", "FLOAT"]:
        raise ValueError(f"{phase}: incorrect attribute domain or type")
    return [list(v.co) + [a.data[v.index].value for a in layers] for v in mesh.vertices]


def check(phase, native):
    # Tags and positions define a corner independently of either program's vertex order.
    expected = []
    for side in (-1, 1):
        for rack in range(25 if phase == "subset" else 0, 64):
            for slot in range(32):
                for x in (-1, 1):
                    for y in (-1/16, 1/16):
                        for z in (-0.5, 0.5):
                            expected.append([side * (2 + 4 * slot) + x, 1 + y * math.sqrt(3)/2 - z/2,
                                             3 * rack + y/2 + z * math.sqrt(3)/2, side, rack, slot, 0.875 if side > 0 else 0])
    blender = capture(phase)
    if len(blender) != len(expected) or len(native) != len(expected):
        raise ValueError(f"{phase}: expected {len(expected)} vertices, got {len(blender)} Blender and {len(native)} MacPoly")
    errors = [0.0, 0.0, 0.0]
    for ref, a, b in zip(sorted(expected), sorted(native), sorted(blender)):
        if a[3:] != ref[3:] or b[3:] != ref[3:] or not all(map(math.isfinite, a + b)):
            raise ValueError(f"{phase}: invalid values for {ref}: {a}, {b}")
        for i, (p, q) in enumerate(((a, ref), (b, ref), (a, b))):
            errors[i] = max(errors[i], max(abs(p[j] - q[j]) for j in range(3)))
    print(phase, len(expected), "vertices, max coordinate errors (MacPoly, Blender, pair)", errors)
    if max(errors) > 1e-5:
        raise ValueError(f"{phase}: coordinate tolerance exceeded")


print("Blender", bpy.app.version_string, bpy.app.build_hash.decode())
data = json.loads(Path(sys.argv[-1]).read_text())
for stage in ("direct", "subset", "staged"):
    check(stage, data[stage])
