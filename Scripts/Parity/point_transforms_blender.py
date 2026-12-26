"""Fresh Geometry Nodes evaluations for the matching MacPoly point transform probe."""
import bpy
import math
import statistics
import time

host = bpy.context.object
tree = bpy.data.node_groups.new("Twisting blades", "GeometryNodeTree")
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
twist = new("ShaderNodeMath")
twist.operation = 'MULTIPLY'
link(new("GeometryNodeInputIndex").outputs[0], twist.inputs[0])
twist.inputs[1].default_value = math.pi / 12
combine = new("ShaderNodeCombineXYZ")
link(twist.outputs[0], combine.inputs["X"])
link(combine.outputs[0], copies.inputs["Rotation"])
copies.inputs["Scale"].default_value = (0.35, 0.6, 2)
link(copies.outputs[0], new("NodeGroupOutput").inputs[0])
times = []
max_error = 0.0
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
        angle = index * math.pi / 12
        c, s = math.cos(angle), math.sin(angle)
        expected = ((0.35, 0, 0, index * 2), (0, 0.6 * c, -2 * s, 0), (0, 0.6 * s, 2 * c, 0), (0, 0, 0, 1))
        error = max(abs(m[i][j] - expected[i][j]) for i in range(4) for j in range(4))
        max_error = max(max_error, error)
        assert error < 0.0002
print(bpy.app.version_string, times, "median ms", statistics.median(times))
print("Max matrix error", max_error)
