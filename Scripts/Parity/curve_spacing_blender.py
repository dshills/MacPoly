"""Evaluate the same poly splines in Blender 5.3 Geometry Nodes."""
import json
from pathlib import Path
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: F401,E402
import bpy  # noqa: E402

fixtures = [
    ("Straight", [(0, 0), (5.8, 0)], False, 1),
    ("Bend", [(0, 0), (1, 0), (1, 3), (4, 3), (4, 2)], False, 1.4),
    ("Loop", [(0, 0), (3, 0), (3, 2), (0, 2)], True, 1),
    ("Facets", [(0, 1), (1, 0), (4, 0), (5, 1), (4, 2), (1, 2)], True, 1.25),
    ("Climb", [(0, 0, 0), (0, 0, 3), (1, 0, 3), (1, 2, 2), (-1, 3, 2)], False, 0.8),
    ("Links", [(i + (i % 3) * 0.125, i % 2) for i in range(1024)], False, 1.4),
]


def measure(label, coords, closed, spacing, resample, mode):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    source = bpy.data.curves.new('Source', 'CURVE')
    source.dimensions = '3D'
    spline = source.splines.new('POLY')
    spline.points.add(len(coords)-1)
    spline.use_cyclic_u = closed
    coords = [(*p, 0) if len(p) == 2 else p for p in coords]
    for point, (x, y, z) in zip(spline.points, coords):
        point.co = (x, y, z, 1)
    host = bpy.data.objects.new('Host', source)
    bpy.context.scene.collection.objects.link(host)
    tree = bpy.data.node_groups.new('Samples', 'GeometryNodeTree')
    for side in ('INPUT', 'OUTPUT'):
        tree.interface.new_socket(name='Geometry', in_out=side, socket_type='NodeSocketGeometry')
    host.modifiers.new('Probe', type='NODES').node_group = tree
    new, link = tree.nodes.new, tree.links.new
    feed = new('NodeGroupInput').outputs[0]
    points = new('GeometryNodeCurveToPoints')
    sampler = points
    if resample:
        sampler = new('GeometryNodeResampleCurve')
        points.mode = 'EVALUATED'
        link(sampler.outputs[0], points.inputs[0])
    if resample:
        sampler.inputs["Mode"].default_value = mode.title()
    else:
        sampler.mode = mode
    if mode == 'LENGTH':
        sampler.inputs['Length'].default_value = spacing
    link(feed, sampler.inputs[0])
    copies = new('GeometryNodeInstanceOnPoints')
    link(points.outputs[0], copies.inputs['Points'])
    link(points.outputs['Rotation'], copies.inputs['Rotation'])
    link(new('GeometryNodeMeshCube').outputs[0], copies.inputs['Instance'])
    link(copies.outputs[0], new('NodeGroupOutput').inputs[0])
    times = []
    for i in range(12):
        host.update_tag(refresh={'DATA'})
        start = time.perf_counter_ns()
        bpy.context.view_layer.update()
        dg = bpy.context.evaluated_depsgraph_get()
        _ = host.evaluated_get(dg).data
        if i:
            times.append((time.perf_counter_ns()-start)/1e6)
    places = [list(item.matrix_world.translation) for item in dg.object_instances if item.is_instance]
    # Blender places its local Z along the tangent.
    directions = [list(item.matrix_world.col[2])[:3] for item in dg.object_instances if item.is_instance]
    print(label, mode, resample, len(places), places[:3])
    assert places
    return dict(label=label, source=coords, cyclic=closed, spacing=spacing, resample=resample,
                mode=mode, positions=places, directions=directions, ms=times)


output = [measure(*fixture, resample, mode) for fixture in fixtures
          for resample in (False, True) for mode in ('LENGTH', 'EVALUATED')]
Path(sys.argv[-1]).write_text(json.dumps(output))
