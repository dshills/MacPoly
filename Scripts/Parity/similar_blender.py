"""Measure Blender Select Similar on a mixed polygon strip and on a tiled grid."""
import json
import statistics
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: F401,E402
import bpy  # noqa: E402
import bmesh  # noqa: E402


def run(width, height, mixed, queries):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    xs = [0]
    for i in range(width):
        xs.append(xs[-1] + [0.5, 1, 1.125, 1.5, 2, 4][i % 6])
    points = [(x, y, 0) for y in range(height+1) for x in xs]
    faces = []
    for y in range(height):
        for x in range(width):
            i = x+y*(width+1)
            a, b, c, d = i, i+1, i+width+2, i+width+1
            if mixed and x == 4:
                faces.extend([(a, b, c), (a, c, d)])
            elif mixed and x == 5:
                faces.append((a, b, c, len(points), d))
                points.append((xs[x]+2, y+2, 0))
            else:
                faces.append((a, b, c, d))
    mesh = bpy.data.meshes.new("Study")
    mesh.from_pydata(points, [], faces)
    obj = bpy.data.objects.new("Study", mesh)
    bpy.context.scene.collection.objects.link(obj)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.mode_set(mode='EDIT')
    bm = bmesh.from_edit_mesh(mesh)
    rows = []
    for kind, compare, indices, threshold in queries:
        mode = kind.split('_')[0]
        bpy.ops.mesh.select_mode(type=mode)
        group = {'VERT': bm.verts, 'EDGE': bm.edges, 'FACE': bm.faces}[mode]

        def key(element):
            if mode != 'EDGE':
                return element.index
            a, b = sorted(v.index for v in element.verts)
            return a * len(points) + b

        seeds = [a*len(points)+b for a, b in indices] if mode == 'EDGE' else indices
        refs = [e for e in group if key(e) in seeds]
        assert len(refs) == len(seeds)
        elapsed = []
        for _ in range(12):
            bpy.ops.mesh.select_all(action='DESELECT')
            for e in refs:
                e.select_set(True)
            bmesh.update_edit_mesh(mesh)
            start = time.perf_counter_ns()
            bpy.ops.mesh.select_similar(type=kind, compare=compare, threshold=threshold)
            elapsed.append((time.perf_counter_ns()-start)/1e6)
        result = sorted(key(e) for e in group if e.select)
        label = f"{kind} {compare} {threshold} {'+'.join(map(str, seeds))} {width}×{height}"
        # Keep the operator result separately. Some builds fail to extend
        # LESS selections for lengths and areas. Measure those independently.
        expected = result
        if compare == 'LESS' and kind in {'FACE_AREA', 'FACE_PERIMETER', 'EDGE_LENGTH'}:
            def measure(element):
                if kind == 'FACE_AREA':
                    return element.calc_area()
                if kind == 'FACE_PERIMETER':
                    return element.calc_perimeter()
                return element.calc_length() ** 2
            limit = max(map(measure, refs)) + threshold
            expected = sorted(key(e) for e in group if measure(e) <= limit)
        print(label, len(result), len(expected), statistics.median(elapsed[1:]))
        rows.append(dict(label=label, kind=kind, compare=compare, tolerance=threshold,
                         seeds=seeds, result=result, expected=expected, ms=elapsed[1:]))
    return dict(points=points, faces=faces, rows=rows)


small = run(6, 1, True, [
    ("FACE_AREA", "GREATER", [1], 0), ("FACE_AREA", "LESS", [1], 0.125),
    ("FACE_AREA", "GREATER", [2], 0.125), ("FACE_AREA", "EQUAL", [1], 0.125),
    ("FACE_AREA", "GREATER", [1, 3], 0), ("FACE_AREA", "LESS", [1, 3], 0),
    ("FACE_PERIMETER", "LESS", [1], 0.25), ("FACE_PERIMETER", "GREATER", [3], 0),
    ("FACE_SIDES", "GREATER", [1], 0), ("FACE_SIDES", "LESS", [1], 0),
    ("EDGE_LENGTH", "GREATER", [(2, 3)], 0.125), ("EDGE_LENGTH", "LESS", [(1, 2)], 0),
    ("EDGE_FACES", "EQUAL", [(1, 8)], 0), ("EDGE_FACES", "LESS", [(0, 1)], 0),
    ("VERT_FACES", "EQUAL", [0], 0), ("VERT_FACES", "GREATER", [1], 0),
    ("VERT_EDGES", "LESS", [1], 0)])
large = run(128, 128, False, [("FACE_AREA", "GREATER", [3], 0)])
Path(sys.argv[-1]).write_text(json.dumps(dict(version=bpy.app.version_string, cases=[small, large])))
