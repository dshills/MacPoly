"""Select from Blender's own folded strips. Emit all face IDs and baseline timings."""
import json
from math import sin, cos, radians
from pathlib import Path
import sys
from time import perf_counter_ns

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: F401,E402
import bpy  # noqa: E402
import bmesh  # noqa: E402


def measure(turns, height, angles):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    path = [(0, 0)]
    for a in turns:
        x, z = path[-1]
        path.append((x + cos(radians(a)), z + sin(radians(a))))
    points = [[x, y, z] for y in range(height + 1) for x, z in path]
    stride = len(path)
    faces = [[i, i + 1, i + stride + 1, i + stride]
             for y in range(height) for i in range(y * stride, (y + 1) * stride - 1)]
    mesh = bpy.data.meshes.new("Folds")
    mesh.from_pydata(points, [], faces)
    obj = bpy.data.objects.new("Folds", mesh)
    bpy.context.scene.collection.objects.link(obj)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_mode(type='FACE')
    bm = bmesh.from_edit_mesh(mesh)
    bm.faces.ensure_lookup_table()
    rows = []
    for angle, seeds in angles:
        elapsed = []
        for _ in range(12):
            bpy.ops.mesh.select_all(action='DESELECT')
            for i in seeds:
                bm.faces[i].select_set(True)
            bmesh.update_edit_mesh(mesh)
            start = perf_counter_ns()
            bpy.ops.mesh.faces_select_linked_flat(sharpness=radians(angle))
            elapsed.append((perf_counter_ns() - start) / 1e6)
        selected = sorted(f.index for f in bm.faces if f.select)
        print(len(faces), angle, seeds, len(selected), selected[:16])
        rows.append(dict(angle=angle, seeds=seeds, selected=selected, ms=elapsed[1:]))
    return dict(points=points, faces=faces, rows=rows)


if __name__ == '__main__':
    fan = measure([0, 0, 6, 12, 18, 24, 65, 65, 30, -10, -15, -20], 5,
                  [(1, [0]), (10, [0]), (10, [6]), (10, [0, 10]), (37, [10]), (45, [0])])
    box = measure([0, 0, 90, 90, 0], 2, [(0, [0]), (89, [0]), (90, [0]), (91, [0]), (180, [0])])
    grid = measure([0] * 40 + [12] * 48 + [0] * 40, 128, [(5, [64])])
    Path(sys.argv[-1]).write_text(json.dumps(dict(version=bpy.app.version_string, cases=[fan, box, grid])))
