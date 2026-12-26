"""Measure edited symmetry in a Blender-authored file and its returned scene."""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: E402,F401
import bpy  # noqa: E402

folder = Path(sys.argv[-1])
if not bpy.data.filepath:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    for i, axes in enumerate(['XY', 'XZ', 'YZ', 'XYZ', 'Seam', 'Disabled']):
        # One faceted octant and a cube with three faces on the merge planes.
        if axes == 'Seam':
            bpy.ops.mesh.primitive_cube_add(size=1)
        else:
            bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=0.8)
        obj = bpy.context.object
        obj.name = axes
        obj.location.x = 6 * i
        for v in obj.data.vertices:
            v.co += type(v.co)((0.5,)*3 if axes == 'Seam' else (1.2, 1.05, 1))
        mirror = obj.modifiers.new('Symmetry', 'MIRROR')
        mirror.use_axis = [a in axes or axes in ('Seam', 'Disabled') for a in 'XYZ']
        mirror.use_mirror_merge = axes == 'Seam'
        if axes == 'Disabled':
            mirror.show_viewport = mirror.show_render = False
        if axes == 'XZ':
            array = obj.modifiers.new('Row', 'ARRAY')
            array.count = 3
            array.relative_offset_displace = (1.2, 0, 0)
    bpy.ops.wm.save_as_mainfile(filepath=str(folder / 'Input.blend'), compress=False)
    label = 'reference'
else:
    label = Path(bpy.data.filepath).stem

results = {}
for stage in ['original', 'edited']:
    if stage == 'edited':
        for item in bpy.context.scene.objects:
            for v in item.data.vertices:
                v.co.x *= 1.25
                v.co.z *= 0.8
            item.data.update()
    bpy.context.view_layer.update()
    deps = bpy.context.evaluated_depsgraph_get()
    results[stage] = {}
    for item in bpy.context.scene.objects:
        mesh = item.evaluated_get(deps).data
        results[stage][item.name] = dict(points=sorted([round(x, 4) for x in v.co] for v in mesh.vertices),
                                         edges=len(mesh.edges), faces=len(mesh.polygons))
results['axes'] = {o.name: [a for m in o.modifiers if m.type == 'MIRROR'
                            for a, active in zip('XYZ', m.use_axis) if active] for o in bpy.context.scene.objects}
(folder / (label + '.json')).write_text(json.dumps(results))
