"""Fresh Geometry Nodes evaluations for the matching MacPoly scale probe."""
import bpy
import statistics
import time

host = bpy.context.object
tree = bpy.data.node_groups.new("Stepped heights", "GeometryNodeTree")
tree.interface.new_socket(name="Geometry", in_out="OUTPUT", socket_type="NodeSocketGeometry")
host.modifiers.new("Probe", type="NODES").node_group = tree
new = tree.nodes.new
link = tree.links.new
line = new("GeometryNodeCurvePrimitiveLine")
line.inputs["End"].default_value = (2046, 0, 0)
points = new("GeometryNodeCurveToPoints")
points.mode = 'COUNT'
points.inputs["Count"].default_value = 1024
link(line.outputs[0], points.inputs["Curve"])
copies = new("GeometryNodeInstanceOnPoints")
link(points.outputs["Points"], copies.inputs["Points"])
link(new("GeometryNodeMeshCube").outputs[0], copies.inputs["Instance"])
mod = new("ShaderNodeMath")
mod.operation = 'MODULO'
link(new("GeometryNodeInputIndex").outputs[0], mod.inputs[0])
mod.inputs[1].default_value = 8
height = new("ShaderNodeMath")
height.operation = 'MULTIPLY_ADD'
link(mod.outputs[0], height.inputs[0])
height.inputs[1].default_value = 0.5
height.inputs[2].default_value = 1.0
axes = new("ShaderNodeCombineXYZ")
axes.inputs[0].default_value = axes.inputs[1].default_value = 1.0
link(height.outputs[0], axes.inputs[2])
scale = new("GeometryNodeScaleInstances")
link(copies.outputs[0], scale.inputs["Instances"])
link(axes.outputs[0], scale.inputs["Scale"])
scale.inputs["Center"].default_value = (0, 0, -0.5)
scale.inputs["Local Space"].default_value = True
link(scale.outputs[0], new("NodeGroupOutput").inputs[0])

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
    assert len(mesh.polygons) == 0
    placements = sorted((item.matrix_world.copy() for item in dg.object_instances if item.is_instance),
                        key=lambda m: m.translation.x)
    assert len(placements) == 1024
    for index, m in enumerate(placements):
        expected = index % 8 * 0.5 + 1
        assert abs(m.translation.x - index * 2) < 0.001
        assert abs(m.translation.z - (expected - 1) * 0.5) < 0.001
        assert abs(m[2][2] - expected) < 0.001 and m[0][0] == m[1][1] == 1
print(bpy.app.version_string, times, "median ms", statistics.median(times))
