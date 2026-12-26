"""Fresh Geometry Nodes evaluations for the matching MacPoly space probe."""
import bpy
import statistics
import time

host = bpy.context.object
tree = bpy.data.node_groups.new("Alternate local space", "GeometryNodeTree")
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

mod.inputs[1].default_value = 2
even = new("ShaderNodeMath")
even.operation = 'LESS_THAN'
link(mod.outputs[0], even.inputs[0])
even.inputs[1].default_value = 1
rotate = new("GeometryNodeRotateInstances")
link(copies.outputs[0], rotate.inputs["Instances"])
rotate.inputs["Rotation"].default_value = (0, 0.5235987756, 0)
rotate.inputs["Local Space"].default_value = True
scale = new("GeometryNodeScaleInstances")
link(rotate.outputs[0], scale.inputs["Instances"])
scale.inputs["Scale"].default_value = (1, 1, 2)
scale.inputs["Local Space"].default_value = True
step = new("GeometryNodeTranslateInstances")
link(scale.outputs[0], step.inputs["Instances"])
step.inputs["Translation"].default_value = (0, 0, 0.625)
link(even.outputs[0], step.inputs["Local Space"])
link(step.outputs[0], new("NodeGroupOutput").inputs[0])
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

        x = index * 2 + (0 if index % 2 else 0.625)
        z = 0.625 if index % 2 else 3**0.5 * 0.625
        assert abs(m.translation.x - x) < 0.001 and abs(m.translation.z - z) < 0.001
        assert abs(m[2][2] - 3**0.5) < 0.001 and abs(m[0][2] - 1) < 0.001
print(bpy.app.version_string, times, "median ms", statistics.median(times))

# Match testSpaceFieldOverridesTheNodeSwitchPerCopy on a short tilted row.
# The application uses Y up. Blender uses Z up.
line.inputs["Start"].default_value = (1, 0, 0)
line.inputs["End"].default_value = (3, 0, 0)
points.inputs["Count"].default_value = 3
rotate.inputs["Rotation"].default_value = (0, -1.57079632679, 0)
for operation, port, value, expected in [
        ("Translate", "Translation", (0, 0, 1), [(-1, 0), (1, 0), (2, 1)]),
        ("Rotate", "Rotation", (0, -1.57079632679, 0), [(0, 2), (1, 0), (3, 0)]),
        ("Scale", "Scale", (3, 1, 1), [(1, 0), (3, 0), (6, 0)])]:
    change = new("GeometryNode" + operation + "Instances")
    link(scale.outputs[0], change.inputs["Instances"])
    change.inputs[port].default_value = value
    link(even.outputs[0], change.inputs["Local Space"])
    link(change.outputs[0], tree.nodes.get("Group Output").inputs[0])
    host.update_tag(refresh={'DATA'})
    bpy.context.view_layer.update()
    dg = bpy.context.evaluated_depsgraph_get()
    actual = sorted((item.matrix_world.translation.x, item.matrix_world.translation.z)
                    for item in dg.object_instances if item.is_instance)
    assert len(actual) == 3 and all(abs(x - u) < 1e-5 and abs(z - v) < 1e-5
                                    for (x, z), (u, v) in zip(actual, expected)), (operation, actual)
