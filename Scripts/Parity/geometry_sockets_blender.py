"""Build the Q13/Q14 cases independently in a factory-startup Blender process."""
import bpy
from pathlib import Path
import json
import sys

bpy.ops.mesh.primitive_plane_add(size=6)
host = bpy.context.object
tree = bpy.data.node_groups.new("Socket probe", "GeometryNodeTree")
tree.interface.new_socket(name="Geometry", in_out="INPUT", socket_type="NodeSocketGeometry")
tree.interface.new_socket(name="Geometry", in_out="OUTPUT", socket_type="NodeSocketGeometry")
host.modifiers.new("Probe", type="NODES").node_group = tree
new = tree.nodes.new
connect = tree.links.new
surface = new("NodeGroupInput").outputs[0]
output = new("NodeGroupOutput").inputs[0]

def mesh():
    bpy.context.view_layer.update()
    return host.evaluated_get(bpy.context.evaluated_depsgraph_get()).data

def instances(prototype, count, direction):
    domain = new("GeometryNodeMeshLine")
    domain.inputs["Count"].default_value = count
    domain.inputs["Offset"].default_value = direction
    node = new("GeometryNodeInstanceOnPoints")
    connect(domain.outputs[0], node.inputs["Points"])
    connect(prototype, node.inputs["Instance"])
    return node.outputs[0]

def join(a, b):
    node = new("GeometryNodeJoinGeometry")
    connect(a, node.inputs[0])
    connect(b, node.inputs[0])
    return node.outputs[0]

cube = new("GeometryNodeMeshCube").outputs[0]
inner = instances(cube, 3, (2, 0, 0))
outer = instances(join(cube, inner), 2, (0, 2, 0))
faces = {}
for depths in [[0], [1], [2], [3], [1, 0], [1, 1], [None]]:
    result = outer
    for depth in depths:
        realize = new("GeometryNodeRealizeInstances")
        connect(result, realize.inputs["Geometry"])
        realize.inputs["Realize All"].default_value = depth is None
        realize.inputs["Depth"].default_value = 0 if depth is None else depth
        result = realize.outputs[0]
    connect(join(surface, result), output)
    faces[",".join(str(d) if d is not None else "all" for d in depths)] = len(mesh().polygons)

node = new("GeometryNodeDistributePointsOnFaces")
node.distribute_method = "POISSON"
node.inputs["Density Max"].default_value = 50
connect(surface, node.inputs["Mesh"])
points = new("GeometryNodePointsToVertices")
connect(node.outputs["Points"], points.inputs[0])
connect(points.outputs[0], output)
samples = {}
for seed, spacing in [(421, 0.0), (421, 0.35), (422, 0.35), (421, 0.35)]:
    node.inputs["Seed"].default_value = seed
    node.inputs["Distance Min"].default_value = spacing
    positions = [list(v.co) for v in mesh().vertices]
    key = str(seed) + "/" + str(spacing)
    if key in samples and samples[key] != positions:
        raise RuntimeError("Blender distribution did not replay")
    samples[key] = positions
result = {"version": bpy.app.version_string, "build": bpy.app.build_hash.decode(),
          "faces": faces, "samples": samples}
print("Depth faces", faces, "Poisson counts", {k: len(v) for k, v in samples.items()})
Path(sys.argv[-1]).write_text(json.dumps(result, sort_keys=True) + "\n")
