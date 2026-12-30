"""Record Blender Geometry Nodes Object Info geometry in host coordinates."""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: F401,E402
import bpy  # noqa: E402

VERTICES = [(0, 0, 0), (1, 0, 0), (0, 2, 0), (0.25, 0.25, 3)]
FACES = [(0, 2, 1), (0, 1, 3), (0, 3, 2), (1, 2, 3)]
CASES = [
    ("nonuniform", (2, 1, 0.75), (0.5, 1.25, 1.5)),
    ("mirrored source", (-1.5, 0.75, 2), (1.5, 0.5, 2)),
    ("mirrored host", (1, 1.75, 1.5), (1, -1.5, 0.75)),
]


def mesh_object(name, vertices, faces, position, rotation, scale):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    obj.location, obj.rotation_euler, obj.scale = position, rotation, scale
    return obj


def measure(label, source_scale, host_scale, faces, space, shared):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    source = mesh_object("Source", VERTICES, faces, (3, -2, 4), (0.4, -0.6, 1.1), source_scale)
    host = mesh_object("Host", [], [], (-1, 3, 2), (-0.1, 0.55, 0.25), host_scale)
    tree = bpy.data.node_groups.new("Object Info", "GeometryNodeTree")
    tree.interface.new_socket(name="Geometry", in_out="OUTPUT", socket_type="NodeSocketGeometry")
    host.modifiers.new("Probe", type="NODES").node_group = tree
    read = tree.nodes.new("GeometryNodeObjectInfo")
    read.inputs["Object"].default_value = source
    read.inputs["As Instance"].default_value = shared
    read.transform_space = space
    port = read.outputs["Geometry"]
    if shared:
        realize = tree.nodes.new("GeometryNodeRealizeInstances")
        tree.links.new(port, realize.inputs["Geometry"])
        port = realize.outputs["Geometry"]
    tree.links.new(port, tree.nodes.new("NodeGroupOutput").inputs[0])
    bpy.context.view_layer.update()
    mesh = host.evaluated_get(bpy.context.evaluated_depsgraph_get()).data
    assert len(mesh.vertices) == len(VERTICES) and len(mesh.polygons) == len(faces)
    return dict(label=label, vertices=VERTICES, faces=faces, shared=shared, space=space.lower(),
                host=[list(col) for col in host.matrix_world.col],
                source=[list(col) for col in source.matrix_world.col],
                output=[list(v.co) for v in mesh.vertices],
                outputFaces=[list(face.vertices) for face in mesh.polygons],
                edges=len(mesh.edges), corners=len(mesh.loops))


rows = [measure(*case, faces, space, shared)
        for case in CASES for faces in [FACES, []]
        for space in ["RELATIVE", "ORIGINAL"] for shared in [False, True]]
Path(sys.argv[-1]).write_text(json.dumps(rows))
