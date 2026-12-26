"""Blender Checker Deselect oracle. Element keys use original point indices."""
import json
from pathlib import Path
import statistics
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: F401,E402
import bpy  # noqa: E402
import bmesh  # noqa: E402


def run(label, mode, width, height, active, keep=1, skip=1, offset=0, subset=None):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    pitch = width + 1
    points = [(x, y, 0) for y in range(height+1) for x in range(pitch)]
    faces = [(p, p+1, p+1+pitch, p+pitch) for y in range(height) for x in range(width)
             for p in [x+y*pitch]]
    mesh = bpy.data.meshes.new("Study")
    mesh.from_pydata(points, [], faces)
    obj = bpy.data.objects.new("Study", mesh)
    bpy.context.scene.collection.objects.link(obj)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_mode(type=mode)
    bm = bmesh.from_edit_mesh(mesh)
    group = {'VERT': bm.verts, 'EDGE': bm.edges, 'FACE': bm.faces}[mode]

    def key(element):
        if mode != 'EDGE':
            return element.index
        a, b = sorted(v.index for v in element.verts)
        return a * len(points) + b

    selected = sorted(subset if subset is not None else [key(e) for e in group])
    use = set(selected)
    pivot = next(e for e in group if key(e) == active)
    elapsed = []
    for _ in range(12):
        bpy.ops.mesh.select_all(action='DESELECT')
        for e in group:
            if key(e) in use:
                e.select_set(True)
        bm.select_history.add(pivot)
        if mode == 'FACE':
            bm.faces.active = pivot
        bmesh.update_edit_mesh(mesh)
        start = time.perf_counter_ns()
        bpy.ops.mesh.select_nth(nth=keep, skip=skip, offset=offset)
        elapsed.append((time.perf_counter_ns() - start) / 1e6)
    result = sorted(key(e) for e in group if e.select)
    print(label, len(result), statistics.median(elapsed[1:]))
    return dict(label=label, mode=mode, width=width, height=height, active=active,
                keep=keep, skip=skip, offset=offset, selected=selected, result=result, ms=elapsed[1:])


# The edges in the ring are parallel crossbars. The strip follows the bottom row.
ring = [i*26 + i + 13 for i in range(13)]
strip = [i*26 + i + 1 for i in range(12)]
rows = [
    run("Grid", "FACE", 16, 12, 0),
    run("Bands", "FACE", 16, 12, 87, 2, 2, 1),
    run("Islands", "FACE", 12, 1, 0, 1, 2, -1, [0, 1, 2, 3, 4, 7, 8, 9]),
    run("Strip", "EDGE", 12, 1, strip[0], subset=strip),
    run("Ring", "EDGE", 12, 1, ring[4], 1, 2, 1, ring),
    run("Edge grid", "EDGE", 16, 12, 17),
    run("Points", "VERT", 16, 12, 0),
    run("Offset", "VERT", 16, 12, 93, 3, 2, -3),
    run("Dense", "FACE", 128, 128, 0)]
Path(sys.argv[-1]).write_text(json.dumps(dict(version=bpy.app.version_string, rows=rows)))
