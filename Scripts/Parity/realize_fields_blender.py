"""Fresh Geometry Nodes evaluations for the matching MacPoly realization probe."""
import bpy
import statistics
import time

host = bpy.context.object
tree = bpy.data.node_groups.new("Field realization", "GeometryNodeTree")
tree.interface.new_socket(name="Geometry", in_out="OUTPUT", socket_type="NodeSocketGeometry")
host.modifiers.new("Probe", type="NODES").node_group = tree
new = tree.nodes.new
link = tree.links.new
line = new("GeometryNodeCurvePrimitiveLine")
line.inputs["End"].default_value = (510, 0, 0)
points = new("GeometryNodeCurveToPoints")
points.mode = 'COUNT'
points.inputs["Count"].default_value = 256
link(line.outputs[0], points.inputs["Curve"])
copies = new("GeometryNodeInstanceOnPoints")
link(points.outputs["Points"], copies.inputs["Points"])
link(new("GeometryNodeMeshCube").outputs[0], copies.inputs["Instance"])
mod = new("ShaderNodeMath")
mod.operation = 'MODULO'
link(new("GeometryNodeInputIndex").outputs[0], mod.inputs[0])
mod.inputs[1].default_value = 4
compare = new("ShaderNodeMath")
compare.operation = 'LESS_THAN'
link(mod.outputs[0], compare.inputs[0])
compare.inputs[1].default_value = 1
realize = new("GeometryNodeRealizeInstances")
link(copies.outputs[0], realize.inputs["Geometry"])
link(compare.outputs[0], realize.inputs["Selection"])
link(realize.outputs[0], new("NodeGroupOutput").inputs[0])

times = []
for iteration in range(12):
    host.update_tag(refresh={'DATA'})
    start = time.perf_counter_ns()
    bpy.context.view_layer.update()
    dg = bpy.context.evaluated_depsgraph_get()
    mesh = host.evaluated_get(dg).data
    elapsed = (time.perf_counter_ns() - start) / 1e6
    if iteration:
        times.append(elapsed)
    assert len(mesh.polygons) == 384 and len(mesh.vertices) == 512
    xs = sorted(v.co.x for v in mesh.vertices)
    for i in range(64):
        assert abs(sum(xs[i * 8:(i + 1) * 8]) / 8 - i * 8) < 0.001
    shared = sorted(item.matrix_world.translation.x for item in dg.object_instances if item.is_instance)
    assert len(shared) == 192
    for index, x in enumerate(shared):
        assert abs(x - 2 * (1 + index + index // 3)) < 0.001
print(bpy.app.version_string, times, "median ms", statistics.median(times))
